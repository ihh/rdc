// dir/3: (1) each state's direction distribution in the module matches the
// reference weights, per topology; (2) biased walkers drift at the predicted
// velocity, testing the hazard  rate * deg * w(A,k) / sum w  end to end.
import fs from 'node:fs';
import assert from 'node:assert/strict';
import { instantiate } from '../runtime/rd_runtime.mjs';
const load = async d => instantiate(fs.readFileSync(`${d}/model.wasm`), JSON.parse(fs.readFileSync(`${d}/model.json`)));
// Clockwise from east (y down), matching the language's direction indices.
const OFFS = { vn: [[1,0],[0,1],[-1,0],[0,-1]], hex: [[1,0],[0,1],[-1,1],[-1,0],[0,-1],[1,-1]],
               moore: [[1,0],[1,1],[0,1],[-1,1],[-1,0],[-1,-1],[0,-1],[1,-1]] };

for (const d of process.argv.slice(2)) {
  const sim = await load(d), vec = JSON.parse(fs.readFileSync(`${d}/vectors.json`));
  let checked = 0;
  for (const { a, topo, w } of vec.dirs) {
    if (sim.meta.topology && sim.meta.topology !== topo) continue;
    sim.configure(8, 8, topo);
    const K = 1 << 16, freq = new Array(w.length).fill(0); let none = 0;
    for (let i = 0; i < K; i++) {
      const r = Math.floor((i + 0.5) * 2 ** 32 / K) >>> 0;
      const k = sim.x.dir_pick(BigInt(a), r | 0);
      if (k < 0) none++; else freq[k]++;
    }
    const tot = w.reduce((x, y) => x + y, 0);
    if (tot === 0) assert.equal(none, K, `state ${a} ${topo}: zero weights must never pick`);
    else w.forEach((wk, k) => assert.ok(Math.abs(freq[k] / K - wk / tot) <= 2 / K,
                                       `state ${a} ${topo} dir ${k}: ${freq[k] / K} vs ${wk / tot}`));
    checked++;
  }
  let clk = 0;
  if (sim.meta.clocks && vec.clocks) for (const { a, shape, mean } of vec.clocks) {
    const c = sim.meta.clocks.classes[sim.x.clock_class(BigInt(a))];
    assert.equal(c.shape, shape, `clock shape for state ${a}`);
    assert.equal(c.mean, mean, `clock mean for state ${a}`); clk++;
  }
  console.log(`${sim.meta.source}: direction distributions match for ${checked} state/topology pairs` +
              (clk ? `; clock classes match for ${clk} states` : ''));
}

// Drift of a single biased walker (models/test/walker.pl): east weight 3, others 1.
if (!fs.existsSync('out/walker-vn/model.wasm') || process.env.NODRIFT) process.exit(0);
for (const topo of (process.env.TOPOS || 'vn,hex,moore').split(',')) {
  const sim = await load(`out/walker-${topo}`);
  const W = sim.meta.cell_type.alts.findIndex(x => x.skeleton === 'w'), E = 1 - W;
  // t small enough that the displacement never wraps the 64-wide torus
  const N = 64, t = 4, trials = Number(process.env.TRIALS || 400), offs = OFFS[topo], deg = offs.length;
  const wts = offs.map(([dx, dy]) => (dx === 1 && dy === 0) ? 3 : 1), tot = wts.reduce((a, b) => a + b);
  // jump rate per direction = rate(1) * deg * w/tot ; drift = sum rate_k * dx_k
  const vx = offs.reduce((s, [dx], k) => s + deg * wts[k] / tot * dx, 0);
  const vy = offs.reduce((s, [, dy], k) => s + deg * wts[k] / tot * dy, 0);
  const mx = offs.reduce((s, [dx], k) => s + deg * wts[k] / tot * dx * dx, 0);
  let sx = 0, sy = 0;
  for (let tr = 0; tr < trials; tr++) {
    sim.configure(N, N, topo); sim.seed(Number(process.env.SEEDBASE || 1000) + tr);
    const g = sim.grid(); g.fill(BigInt(E)); g[32 * N + 32] = BigInt(W);
    sim.run(Math.round(t * N * N * deg * sim.M));
    const at = sim.grid().findIndex(v => v === BigInt(W));
    let dx = (at % N) - 32, dy = Math.floor(at / N) - 32;
    if (dx < -N / 2) dx += N; if (dx > N / 2) dx -= N; if (dy < -N / 2) dy += N; if (dy > N / 2) dy -= N;
    sx += dx; sy += dy;
  }
  const T = sim.time(), ex = vx * T, ey = vy * T, se = Math.sqrt(mx * T / trials);
  const mxv = sx / trials, myv = sy / trials;
  console.log(`walker ${topo}: mean dx ${mxv.toFixed(2)} (expected ${ex.toFixed(2)}, se ${se.toFixed(2)}), mean dy ${myv.toFixed(2)} (expected ${ey.toFixed(2)})`);
  assert.ok(Math.abs(mxv - ex) < 4 * se, `${topo} drift x`);
  assert.ok(Math.abs(myv - ey) < 4 * se + 0.3, `${topo} drift y`);
}
