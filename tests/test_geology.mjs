// The cavern world's geology alone (models/world/geology_alone.pl) against
// its exact predictions (spec, appendix D). The geology is a noisy voter
// model: cave (1) and solid (0) copy a neighbour at rate a per bond and flip
// spontaneously at k eo (to cave) and k ef (to solid) per cell. Means close:
// cave c = eo / (eo + ef); fertile f = ee (1 - c) / (ee + ed + eo), since
// filling (which copies a solid type) and opening cancel pair by pair. The
// two-point covariance closes too: C(x) = c (1 - c) g(x) / g(0), with g the
// lattice Green function of (m^2 - Laplacian), m^2 = k (eo + ef) / a.
import fs from 'node:fs';
import assert from 'node:assert/strict';
import { instantiate, decode } from '../runtime/rd_runtime.mjs';
const dir = 'out/geology_alone', meta = JSON.parse(fs.readFileSync(`${dir}/model.json`));
const sim = await instantiate(fs.readFileSync(`${dir}/model.wasm`), meta);

const a = 0.004, eo = 2e-5, ef = 2.5e-5, ee = 2e-4, ed = 6e-4, k = 4;   // parameters.pl
const c = eo / (eo + ef), f = ee * (1 - c) / (ee + ed + eo), m2 = k * (eo + ef) / a;
const green = r => { let s = 0; const n = 100000;                       // g(r, 0)
  for (let i = 0; i < n; i++) { const q = (i + 0.5) * Math.PI / n, b = m2 + 4 - 2 * Math.cos(q); s += Math.cos(r * q) / Math.sqrt(b * b - 4); }
  return s / n; };
const R = [1, 2, 4, 8, 16], g0 = green(0), rho = R.map(r => green(r) / g0);
const iface = 2 * c * (1 - c) * (1 - rho[0]);

const N = 256, kinds = new Map();
const kind = v => { if (!kinds.has(v)) kinds.set(v, decode(meta.cell_type, v).match(/c\((\w+)/)[1]); return kinds.get(v); };
const enc = {}; for (let v = 0n; v < 3n; v++) enc[kind(v)] = v;
let acc = { c: 0, f: 0, i: 0, n: 0, C: R.map(() => 0) };
for (const s of [1, 2, 3, 4]) {
  sim.configure(N, N); sim.seed(s); sim.setTime(0);
  let x = 12345 + s; const rnd = () => (x = (x * 1103515245 + 12345) % 2147483648) / 2147483648;
  const g = sim.grid();
  for (let i = 0; i < N * N; i++) { const u = rnd(); g[i] = u < 0.45 ? enc.rock : u < 0.6 ? enc.fertile : enc.cave; }
  // relaxation time 1 / (k (eo + ef)) is about 5,600: sample from t = 30,000
  for (let T = 30000; T <= 80000; T += 2000) {
    while (sim.time() < T) sim.run(100000);
    const gr = sim.grid(), cv = new Uint8Array(N * N); let nc = 0, nf = 0, ni = 0;
    for (let i = 0; i < N * N; i++) { const kd = kind(gr[i]); cv[i] = kd === 'cave'; nc += cv[i]; nf += kd === 'fertile'; }
    const cc = nc / (N * N);
    for (let y = 0; y < N; y++) for (let x0 = 0; x0 < N; x0++) {
      const i = y * N + x0; ni += (cv[i] !== cv[y * N + (x0 + 1) % N]) + (cv[i] !== cv[((y + 1) % N) * N + x0]); }
    R.forEach((r, j) => { let s2 = 0;
      for (let y = 0; y < N; y++) for (let x0 = 0; x0 < N; x0++) { const i = y * N + x0;
        s2 += cv[i] * (cv[y * N + (x0 + r) % N] + cv[((y + r) % N) * N + x0]); }
      acc.C[j] += (s2 / (2 * N * N) - cc * cc) / (cc * (1 - cc)); });
    acc.c += cc; acc.f += nf / (N * N); acc.i += ni / (2 * N * N); acc.n++;
  }
}
const n = acc.n, got = { c: acc.c / n, f: acc.f / n, i: acc.i / n, C: acc.C.map(v => v / n) };
console.log(`geology ${N}x${N}, 4 seeds, t = 30,000 to 80,000: cave ${got.c.toFixed(4)} (exact ${c.toFixed(4)}), fertile ${got.f.toFixed(4)} (${f.toFixed(4)}), interface ${got.i.toFixed(4)} (${iface.toFixed(4)})`);
console.log(`  correlation C(r)/C(0) at r = ${R.join(', ')}: ${got.C.map(v => v.toFixed(3)).join(', ')} (exact ${rho.map(v => v.toFixed(3)).join(', ')}; length ${Math.sqrt(1 / m2).toFixed(2)})`);
assert.ok(Math.abs(got.c - c) < 0.01, 'cave');
assert.ok(Math.abs(got.f - f) < 0.005, 'fertile');
assert.ok(Math.abs(got.i - iface) < 0.004, 'interface');
got.C.forEach((v, j) => assert.ok(Math.abs(v - rho[j]) < 0.015, `C(${R[j]})`));
