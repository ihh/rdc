// WASM backend vs. reference generator, using vectors written by
//   swipl rdc.pl -- models/X.pl out/X --vectors=all|N
import fs from 'node:fs';
import assert from 'node:assert/strict';
import { instantiate, decode } from '../runtime/rd_runtime.mjs';

const dir = process.argv[2];
const meta = JSON.parse(fs.readFileSync(`${dir}/model.json`));
const sim = await instantiate(fs.readFileSync(`${dir}/model.wasm`), meta);
const vec = JSON.parse(fs.readFileSync(`${dir}/${process.argv[3] || 'vectors.json'}`));
sim.configure(8, 8, meta.topology || 'vn');

assert.equal(sim.M, meta.bound);
if (vec.bound > sim.M * (1 + 1e-12)) console.log(`(codegen bound ${sim.M} tighter than analyser bound ${vec.bound})`);
let bad = 0, maxTotal = 0;
for (const { a, b, ch } of vec.pairs) {
  const A = BigInt(a), B = BigInt(b);
  // sum by (C,D), drop identities: the generator's off-diagonal entries
  const got = new Map(); let total = 0;
  for (const [c, d, r] of sim.outcomes(A, B)) {
    total += r;
    if (c === A && d === B) continue;
    const k = `${c},${d}`; got.set(k, (got.get(k) || 0) + r);
  }
  assert.ok(total <= sim.M * (1 + 1e-12), `bound violated at ${a},${b}: ${total} > ${sim.M}`);
  maxTotal = Math.max(maxTotal, total);
  const want = new Map(ch.map(([c, d, r]) => [`${c},${d}`, r]));
  const ok = got.size === want.size && [...want].every(([k, r]) =>
    got.has(k) && Math.abs(got.get(k) - r) <= 1e-12 * Math.max(1, r));
  if (!ok && bad++ < 3)
    console.log('MISMATCH', decode(meta.cell_type, A), decode(meta.cell_type, B),
                [...got], [...want]);
}
assert.equal(bad, 0, `${bad} mismatching pairs`);

// attempt() must realise the same outcome distribution: sweep u across [0,M)
// for one pair with several outcomes and compare frequencies to rates.
const multi = vec.pairs.find(p => p.ch.length >= 2) || vec.pairs.find(p => p.ch.length);
if (multi) {
  const A = BigInt(multi.a), B = BigInt(multi.b), K = 200000;
  const freq = new Map();
  for (let i = 0; i < K; i++) {
    const r = sim.attempt(A, B, (i + 0.5) / K * sim.M);
    if (r && !(r[0] === A && r[1] === B)) { const k = `${r[0]},${r[1]}`; freq.set(k, (freq.get(k) || 0) + 1); }
  }
  for (const [c, d, rate] of multi.ch) {
    const p = (freq.get(`${c},${d}`) || 0) / K, q = rate / sim.M;
    assert.ok(Math.abs(p - q) < 2e-5, `attempt() frequency ${p} vs ${q}`);
  }
}
console.log(`${meta.source}: ${vec.pairs.length} pairs match the reference; ` +
            `max total hazard seen ${maxTotal.toFixed(4)} <= M = ${sim.M}` +
            (vec.exact_bound != null ? ` (exact max ${vec.exact_bound})` : ''));
