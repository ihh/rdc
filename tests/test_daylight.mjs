// Light that follows the game time (models/test/daylight.pl): a light's
// brightness and the ambient level may follow a time function (a declared
// time basis by name, basis/2's value, or sinusoidal(Period, Phase)),
// evaluated at the game time; flicker still applies on top. Each site's
// rays are kept between frames and must give what a fresh computation
// gives after any change to the board. Prints lightMap timings on boards
// with many daylight sources.
// tests/test_daylight.mjs OUT_DAYLIGHT
import fs from 'node:fs';
import assert from 'node:assert/strict';
import { instantiate, decode } from '../runtime/rd_runtime.mjs';
import { Game, timeFn } from '../runtime/rd_game.mjs';

const dir = process.argv[2];
const meta = JSON.parse(fs.readFileSync(`${dir}/model.json`));
const lights = meta.game.lights.values.filter(v => v);
assert.ok(lights.every(v => v.length === 4), 'every light here follows a time function: a fourth item');
assert.deepEqual(lights.map(v => v[2]), [null, null, [0.3, 0.2]], 'the torch keeps its flicker');
assert.ok(meta.game.ambient_fn, 'the ambient level follows a time function');

// the time functions: periodic knots, and the operators
const pf = timeFn(['periodic', 4, [[0, 0], [0.25, 1], [0.75, 1]]]);
assert.deepEqual([0, 0.5, 1, 2, 3, 3.5, 4, 5].map(pf), [0, 0.5, 1, 1, 1, 0.5, 0, 1], 'periodic: linear between knots, wrapping');
assert.equal(timeFn(['-', ['neg', ['**', 't', 2]], ['abs', -3]])(2), -7, 'negation, powers, abs');

const sim = await instantiate(fs.readFileSync(`${dir}/model.wasm`), meta);
const game = new Game(sim, meta, null, null);
const W0 = game.levelSize(), H0 = W0; sim.configure(W0, H0); sim.seed(1); game.seed = 1; game.start();
const code = t => { for (let c = 0n; c < 64n; c++) { try { if (decode(meta.cell_type, c) === t) return c; } catch {} } throw new Error('no state ' + t); };
const site = (x, y) => game.siteAt(x, y);
const all = [...Array(W0 * H0).keys()];
const red = (L, x, y) => +L.get(site(x, y))[0].toFixed(4), blue = (L, x, y) => +L.get(site(x, y))[2].toFixed(4);

// noon (time 0): full daylight, ambient 0.3; the window lights 4 cells
// around (1 - d/5) and the wall below it casts a shadow; the torch is out
let L = game.lightMap(all, null, 0);
assert.equal(blue(L, 0, 6), 0.3, 'noon: ambient 0.3');
assert.equal(blue(L, 8, 1), 1.1, 'beside the window: 0.3 + 0.8');
assert.equal(blue(L, 8, 2), 0.9, 'two cells below: 0.3 + 0.6');
assert.equal(blue(L, 8, 4), 0.3, 'behind the wall: ambient only');
assert.equal(blue(L, 3, 10), 0.8, 'beside the grass: 0.3 + 0.5');
assert.equal(red(L, 13, 8), blue(L, 13, 8), 'the torch gives nothing at noon');
// midnight (time 10): no daylight, ambient 0.1; the torch burns
L = game.lightMap(all, null, 10);
assert.equal(blue(L, 8, 1), 0.1, 'midnight: the window is dark');
assert.equal(red(L, 13, 8), 0.7667, 'midnight: the torch at full strength (no flicker without a real time)');
// a quarter day (time 5): the sun at its mean, daylight half
L = game.lightMap(all, null, 5);
assert.equal(blue(L, 8, 1), 0.6, 'dawn: half daylight, ambient 0.2');
// daylight over a day: full around noon, none around midnight, and a
// smooth ramp between (no step above 0.03 in 0.05 s)
const day = [];
for (let t = 0; t <= 20; t += 0.05) day.push(game.lightMap([site(8, 1)], null, t).get(site(8, 1))[2]);
const steps = day.slice(1).map((v, k) => Math.abs(v - day[k]));
assert.ok(Math.max(...steps) < 0.03, `daylight changes smoothly (largest step ${Math.max(...steps).toFixed(3)})`);
assert.ok(day.filter(v => v > 1.09).length > 0.3 * day.length, 'full daylight for over a third of the day');
assert.ok(day.filter(v => v < 0.101).length > 0.3 * day.length, 'dark for over a third of the day');
// flicker on top of a time function: the torch wavers by midnight
const tv = []; for (let k = 0; k < 100; k++) tv.push(game.lightMap([site(13, 8)], k * 0.013, 10).get(site(13, 8))[0]);
assert.ok(Math.max(...tv) - Math.min(...tv) > 0.1, 'the torch flickers');
// the game time: by default the simulation's clock
for (let k = 0; k < 120; k++) game.tick();
const tg = sim.time();
assert.ok(tg > 1, `the game ran (${tg.toFixed(2)} s)`);
assert.equal(game.ambient, 0.1 + 0.2 * Math.min(1, Math.max(0, 3 * (1 + Math.cos(2 * Math.PI * tg / 20)) / 2 - 1)), 'the ambient level at the game time');
assert.deepEqual(game.lightMap(all).get(site(8, 1)), game.lightMap(all, null, tg).get(site(8, 1)), 'lightMap follows the game time');
console.log(`daylight: window and grass follow daylight, the torch burns by night and flickers, ambient 0.1 to 0.3; smooth ramp (largest step ${Math.max(...steps).toFixed(3)} in 0.05 s)`);

// Rays kept between frames: after random changes to the board the light
// map is the one a fresh computation gives (the kept rays dropped)
const kinds = ['floor', 'floor', 'floor', 'wall', 'window', 'grass', 'torch'].map(code);
let rnd = 12345; const rand = n => { rnd = (rnd * 1103515245 + 12345) & 0x7fffffff; return rnd % n; };
for (let round = 0; round < 300; round++) {
  for (let k = rand(4); k >= 0; k--) { const i = rand(all.length); sim.grid()[i] = kinds[rand(kinds.length)]; sim.touch(i); }
  const view = all.filter(() => rand(3) > 0), tgr = rand(20);
  const kept = game.lightMap(view, null, tgr);
  game.memo.rays.clear();
  const fresh = game.lightMap(view, null, tgr);
  for (const i of view) assert.deepEqual(kept.get(i).map(v => v.toFixed(12)), fresh.get(i).map(v => v.toFixed(12)), `round ${round}: site ${i}`);
}
console.log('daylight: kept rays agree with fresh ones over 300 rounds of random changes');

// Timings: boards with many daylight sources (a third of the cells grass,
// a window every 40 cells, a sixth walls), the whole board and a 32 by 32
// view, with rays kept (an unchanged board, and 5 cells changed a frame)
// and dropped every frame
for (const N of [64, 256]) {
  const s2 = await instantiate(fs.readFileSync(`${dir}/model.wasm`), meta);
  s2.configure(N, N); s2.seed(1);
  const g2 = new Game(s2, meta, null, null), grid = s2.grid();
  for (let i = 0; i < N * N; i++) { const r = rand(120); grid[i] = code(r < 3 ? 'window' : r < 40 ? 'grass' : r < 60 ? 'wall' : 'floor'); }
  const grass = grid.filter(c => c === code('grass')).length, windows = grid.filter(c => c === code('window')).length;
  const views = { whole: [...Array(Math.min(N * N, 64 * 64)).keys()], '32x32': [] };
  for (let y = 0; y < 32; y++) for (let x = 0; x < 32; x++) views['32x32'].push(g2.siteAt(N / 2 - 16 + x, N / 2 - 16 + y));
  if (N > 64) delete views.whole;
  const row = [];
  for (const [name, view] of Object.entries(views)) {
    const time = (frames, each) => { g2.lightMap(view, 0, 0); const t0 = performance.now(); for (let k = 0; k < frames; k++) { each(k); g2.lightMap(view, k * 0.016, k * 0.016); } return (performance.now() - t0) / frames; };
    const kept = time(60, () => {});
    const changing = time(60, () => { for (let j = 0; j < 5; j++) { const i = view[rand(view.length)]; grid[i] = kinds[rand(kinds.length)]; } });
    const dropped = time(20, () => g2.memo.rays.clear());
    row.push(`${name}: ${kept.toFixed(2)} ms kept, ${changing.toFixed(2)} ms with 5 cells changing, ${dropped.toFixed(2)} ms recomputed`);
  }
  console.log(`daylight: ${N}x${N} board, ${grass} grass cells and ${windows} windows; ${row.join('; ')}`);
}
