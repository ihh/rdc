// Simulation-loop tests: time calibration, topology handling, reproducibility.
import fs from 'node:fs';
import assert from 'node:assert/strict';
import { instantiate, decode, randomState } from '../runtime/rd_runtime.mjs';

const load = async d => instantiate(fs.readFileSync(`${d}/model.wasm`), JSON.parse(fs.readFileSync(`${d}/model.json`)));
const sim = await load('out/decay');
const code = s => BigInt(sim.meta.cell_type.alts.findIndex(a => a.skeleton === s));
const A = code('a');

for (const topo of ['vn', 'hex', 'moore']) {
  const N = 128; sim.configure(N, N, topo); sim.seed(12345);
  sim.grid().fill(A);
  const target = 0.7;                                  // run to physical time t
  const k = sim.deg, attempts = Math.round(target * N * N * k * sim.M);
  sim.run(attempts);
  const frac = sim.grid().filter(x => x === A).length / (N * N);
  const want = Math.exp(-0.3 * k * sim.time());
  const sd = Math.sqrt(want * (1 - want) / (N * N));
  assert.ok(Math.abs(frac - want) < 5 * sd, `${topo}: fraction ${frac} vs ${want}`);
  console.log(`decay ${topo}: a-fraction ${frac.toFixed(4)} vs exp(-0.3*${k}*t) = ${want.toFixed(4)} (sd ${sd.toFixed(4)})`);
}

// Reproducibility: same seed, same trajectory; different seed, different.
const cav = await load('out/cavern_tiny');
const hash = g => { let h = 1469598103934665603n; for (const x of g) h = BigInt.asUintN(64, (h ^ x) * 1099511628211n); return h; };
const runWith = s => {
  cav.configure(64, 64, 'hex'); cav.seed(s);
  let z = 99; const rnd = () => ((z = (Math.imul(z, 1103515245) + 12345) >>> 0) / 4294967296);
  const g = cav.grid();
  for (let i = 0; i < g.length; i++) g[i] = randomState(cav.meta.cell_type, rnd);
  cav.run(2_000_000);
  return hash(cav.grid());
};
const h1 = runWith(7), h2 = runWith(7), h3 = runWith(8);
assert.equal(h1, h2); assert.notEqual(h1, h3);
console.log(`reproducible: seed 7 -> ${h1.toString(16)} twice; seed 8 -> ${h3.toString(16)}`);

// Memory safety: an illegal code must not trap (semantics are undefined, memory is not).
cav.configure(16, 16, 'vn'); cav.grid().fill((1n << BigInt(cav.meta.state_bits)) - 1n); cav.run(100000);
console.log('illegal state codes: no trap');
