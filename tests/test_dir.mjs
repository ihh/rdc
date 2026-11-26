// Directions on each world: a walker (models/test/walker.pl) moves at 3 a
// unit on its east bond and 1 on each other bond (r/6), so it drifts at
// sum_d rate_d * offset_d; the swimmers of models/runtumble.pl compile on
// each world too (their tables are checked by --check at build time).
// tests/test_dir.mjs out/walker-vn ... out/runtumble-vn ...
import fs from 'node:fs';
import assert from 'node:assert/strict';
import { instantiate } from '../runtime/rd_runtime.mjs';
const load = async d => instantiate(fs.readFileSync(`${d}/model.wasm`), JSON.parse(fs.readFileSync(`${d}/model.json`)));
// clockwise from east (y down), as the language's direction indices
const OFFS = { vn: [[1,0],[0,1],[-1,0],[0,-1]], hex: [[1,0],[0,1],[-1,1],[-1,0],[0,-1],[1,-1]],
               moore: [[1,0],[1,1],[0,1],[-1,1],[-1,0],[-1,-1],[0,-1],[1,-1]] };
for (const d of process.argv.slice(2)) {
  const sim = await load(d);
  assert.equal(sim.meta.directional, true, `${d}: a directional model`);
  if (!d.includes('walker')) continue;
  const topo = sim.meta.world.name, offs = OFFS[topo], rates = offs.map((_, k) => k === 0 ? 3 : 1);
  const W = BigInt(sim.meta.cell_type.alts.findIndex(x => x.skeleton === 'w')), E = 1n - W;
  const N = 64, t = 4, trials = Number(process.env.TRIALS || 400);
  const vx = offs.reduce((s, [dx], k) => s + rates[k] * dx, 0), vy = offs.reduce((s, [, dy], k) => s + rates[k] * dy, 0);
  const mx = offs.reduce((s, [dx], k) => s + rates[k] * dx * dx, 0);
  let sx = 0, sy = 0, sT = 0;
  for (let tr = 0; tr < trials; tr++) {
    sim.configure(N, N); sim.seed(1000 + tr);
    const g = sim.grid(); g.fill(E); g[32 * N + 32] = W;
    sim.runUntil(t); sT += sim.time();
    const at = sim.grid().findIndex(v => v === W);
    let dx = (at % N) - 32, dy = Math.floor(at / N) - 32;
    if (dx < -N / 2) dx += N; if (dx > N / 2) dx -= N; if (dy < -N / 2) dy += N; if (dy > N / 2) dy -= N;
    sx += dx; sy += dy;
  }
  const T = sT / trials, ex = vx * T, ey = vy * T, se = Math.sqrt(mx * T / trials), mxv = sx / trials, myv = sy / trials;
  console.log(`walker ${topo}: mean dx ${mxv.toFixed(2)} (expected ${ex.toFixed(2)}, se ${se.toFixed(2)}), mean dy ${myv.toFixed(2)} (expected ${ey.toFixed(2)})`);
  assert.ok(Math.abs(mxv - ex) < 4 * se, `${topo} drift x`);
  assert.ok(Math.abs(myv - ey) < 4 * se + 0.3, `${topo} drift y`);
}
