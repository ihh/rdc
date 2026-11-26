// Direction as r's sixth field (models/test/heading.pl): on every kernel a
// walker w(D) moves only toward D, its displacement there Poisson with mean
// 2t, none across; dust (an r/5 clause) still moves every way.
// tests/test_r6.mjs OUT_HEADING
import fs from 'node:fs';
import assert from 'node:assert/strict';
import { instantiate, decode } from '../runtime/rd_runtime.mjs';

const [dir] = process.argv.slice(2);
const meta = JSON.parse(fs.readFileSync(`${dir}/model.json`)), wasm = fs.readFileSync(`${dir}/model.wasm`);
const code = t => { for (let c = 0n; c < 64n; c++) { try { if (decode(meta.cell_type, c) === t) return c; } catch {} } };
const N = 64, T = 3, walkers = 40, steps = [[1, 0], [0, 1], [-1, 0], [0, -1]];
const sim0 = await instantiate(wasm, meta);
const kernels = sim0.switching ? ['uniformized', 'clocked', 'sum', 'direct'] : [sim0.active];
const report = [];
for (const k of kernels) {
  let along = [], across = 0, dust = new Set();
  for (let rep = 0; rep < 4; rep++) {
    const sim = await instantiate(wasm, meta);
    sim.configure(N, N); sim.seed(100 + rep); if (sim.switching) sim.setKernel(k);
    const g = sim.grid(), empty = code('empty');
    g.fill(empty);
    const start = [];
    for (let w = 0; w < walkers; w++) {                        // one walker per row, spread out, heading w mod 4
      const x = (w * 13) % N, y = (w * 29 + 7) % N, i = y * N + x;
      if (g[i] !== empty) continue;
      g[i] = code(`w(${w % 4})`); start.push([i, w % 4]);
    }
    const d0 = 32 * N + 5; g[d0] = code('dust');
    for (let i = 0; i < g.length; i++) sim.touch(i);
    sim.runUntil(T);
    const now = sim.grid();
    for (const [i, h] of start) {                              // find the walker heading h nearest along its line
      const [dx, dy] = steps[h], x0 = i % N, y0 = Math.floor(i / N);
      let found = false;
      for (let s = 0; s < N && !found; s++) {
        const j = ((y0 + dy * s + N) % N) * N + ((x0 + dx * s + N) % N);
        if (now[j] === code(`w(${h})`)) { along.push(s); found = true; }
      }
      if (!found) across++;
    }
    for (let i = 0; i < now.length; i++) if (now[i] === code('dust')) dust.add(i);
  }
  const mean = along.reduce((a, b) => a + b, 0) / along.length;
  const v = along.reduce((a, b) => a + (b - mean) ** 2, 0) / along.length;
  assert.equal(across, 0, `${k}: every walker stayed on its line`);
  assert.ok(Math.abs(mean - 2 * T) < 0.6, `${k}: mean displacement along the heading 2t = ${2 * T} (${mean.toFixed(2)})`);
  assert.ok(Math.abs(v / mean - 1) < 0.35, `${k}: Poisson, variance about the mean (${(v / mean).toFixed(2)})`);
  report.push(`${k} ${mean.toFixed(2)}`);
}
console.log(`r/6: walkers move only toward their heading on every kernel (mean displacement at t = ${T}: ${report.join(', ')}; 2t = ${2 * T})`);
