// runUntil(T) on event-driven kernels stops exactly at T, and where the slices
// fall does not change the trajectory: one slice to T and many short ones
// give the same board from the same seed. tests/test_stop.mjs DIR...
import fs from 'node:fs';
import assert from 'node:assert/strict';
import { instantiate, randomState } from '../runtime/rd_runtime.mjs';

async function board(dir, slices, T) {
  const meta = JSON.parse(fs.readFileSync(`${dir}/model.json`));
  const sim = await instantiate(fs.readFileSync(`${dir}/model.wasm`), meta);
  const N = meta.world.shear ? 32 : 30;
  sim.configure(N, N); sim.seed(12345);
  const g = sim.grid();
  let x = 7;                                         // fixed initial board, independent of the seed
  const rnd = () => (x = (x * 1103515245 + 12345) % 2147483648) / 2147483648;
  const init = meta.init.length ? meta.init : null;
  for (let i = 0; i < g.length; i++) {
    if (init) { let t = 0; for (const p of init) t += p.weight; let u = rnd() * t;
      g[i] = BigInt(init.find(p => (u -= p.weight) < 0)?.code ?? init[0].code); }
    else g[i] = randomState(meta.cell_type, rnd);
  }
  for (let k = 1; k <= slices; k++) {
    const t = T * k / slices;
    sim.runUntil(t);
    assert.ok(sim.time() === t || !Number.isFinite(sim.time()), `${dir}: stopped at ${sim.time()}, asked for ${t}`);
  }
  return { grid: Array.from(sim.grid(), String).join(','), events: sim.events, kind: meta.kernel.kind };
}
const dirs = process.argv.slice(2);
// a model in which nothing can happen: runUntil still reaches T
{
  const inert = dirs.find(d => d.endsWith('inert'));
  if (inert) {
    const meta = JSON.parse(fs.readFileSync(`${inert}/model.json`));
    const sim = await instantiate(fs.readFileSync(`${inert}/model.wasm`), meta);
    sim.configure(8, 8); sim.runUntil(3);
    assert.equal(meta.bound, 0); assert.equal(sim.time(), 3, 'an inert model still keeps time');
    console.log(`${inert}: bound 0, runUntil reaches T`);
  }
}
for (const dir of dirs.filter(d => !d.endsWith('inert'))) {
  const T = 2;
  const one = await board(dir, 1, T), many = await board(dir, 50, T), odd = await board(dir, 7, T);
  assert.equal(one.grid, many.grid, `${dir}: 1 slice and 50 slices differ`);
  assert.equal(one.grid, odd.grid, `${dir}: 1 slice and 7 slices differ`);
  console.log(`${dir} (${one.kind}): stops exactly at each slice end; ${one.events} events, same board for 1, 7 and 50 slices`);
}
