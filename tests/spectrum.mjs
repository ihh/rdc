// Storage vs work: for each build in out/spectrum/<label>{,-prof}, report table
// bytes, certified worst case, measured mean instructions (clumped start), and
// attempts/s.  Builds are made by `make spectrum`.
import fs from 'node:fs';
import { instantiate, randomState, readProfile, resetProfile } from '../runtime/rd_runtime.mjs';
const dir = 'out/spectrum', N = 128;
const labels = fs.readdirSync(dir).filter(l => !l.endsWith('-prof')).sort((a, b) => {
  const k = s => [s.startsWith('noclass') ? 1 : 0, Number(s.split('-').pop())]; const [x, y] = [k(a), k(b)]; return x[0] - y[0] || x[1] - y[1]; });
const load = async d => instantiate(fs.readFileSync(`${d}/model.wasm`), JSON.parse(fs.readFileSync(`${d}/model.json`)));
function lcg(seed) { let z = seed >>> 0; return () => ((z = (Math.imul(z, 1664525) + 1013904223) >>> 0) / 4294967296); }
function init(sim) { const r = lcg(9), g = sim.grid(); const init = sim.meta.init, tot = init.reduce((a, b) => a + b.weight, 0);
  for (let i = 0; i < g.length; i++) { let x = r() * tot; for (const s of init) { x -= s.weight; if (x < 0) { g[i] = BigInt(s.code); break; } } } }
console.log('build            units  table bytes  worst  mean   p99   M attempts/s');
for (const l of labels) {
  const f = await load(`${dir}/${l}`), p = await load(`${dir}/${l}-prof`);
  for (const s of [f, p]) { s.configure(N, N, 'vn'); s.seed(3); init(s); s.run(20 * N * N); }
  resetProfile(p); p.run(30 * N * N); const pr = readProfile(p);
  let best = 0; for (let rep = 0; rep < 3; rep++) { const n = 30 * N * N, t0 = performance.now(); f.run(n); best = Math.max(best, n / ((performance.now() - t0) / 1000)); }
  const m = f.meta;
  console.log(`${l.padEnd(16)} ${String(m.plan.units).padStart(5)} ${m.table_bytes.toLocaleString().padStart(12)} ${String(m.certificate.total_worst_case_per_attempt).padStart(6)} ${pr.mean.toFixed(0).padStart(5)} ${String(pr.p99).padStart(5)} ${(best / 1e6).toFixed(1).padStart(10)}`);
}
