// Key and idle indicators at the kernel (models/test/indicators.pl), driving
// the per-site masks directly: idle, the cell wanders; with a cursor and no
// key, it stays; with a key held it steps that way at 10 a unit, its mask
// moving with its cursor; a tapped key (latched) gives exactly one step, and
// processing it releases the latch. tests/test_indicators.mjs OUT_INDICATORS
import fs from 'node:fs';
import assert from 'node:assert/strict';
import { instantiate, decode } from '../runtime/rd_runtime.mjs';

const [dir] = process.argv.slice(2);
const meta = JSON.parse(fs.readFileSync(`${dir}/model.json`)), wasm = fs.readFileSync(`${dir}/model.wasm`);
const code = t => { for (let c = 0n; c < 8n; c++) { try { if (decode(meta.cell_type, c) === t) return c; } catch {} } };
const keys = meta.indicators.keys, bit = k => 1 << (keys.indexOf(k) + 1), latch = k => 1 << (keys.indexOf(k) + 16);
const N = 64, ME = code('me'), E = code('empty');
async function board(seed) {
  const sim = await instantiate(wasm, meta);
  sim.configure(N, N); sim.seed(seed);
  const g = sim.grid(); g.fill(E); const at = 32 * N + 32; g[at] = ME;
  for (let i = 0; i < g.length; i++) sim.touch(i);
  return { sim, at };
}
const where = sim => [...sim.grid()].indexOf(ME);

// idle: no cursor, the cell wanders (all four ways, over many runs)
{
  const moves = new Set();
  for (let s = 0; s < 20; s++) {
    const { sim, at } = await board(s); sim.runUntil(2);
    const w = where(sim); if (w !== at) moves.add(Math.sign((w % N) - 32) + 3 * Math.sign(Math.floor(w / N) - 32));
  }
  assert.ok(moves.size >= 4, `idle: it wanders every way (${moves.size} directions seen)`);
}
// a cursor and no key: it stays
{
  const { sim, at } = await board(5);
  sim.setCursor('player', at); sim.setIndicators(at, 1);
  sim.runUntil(10);
  assert.equal(where(sim), at, 'a cursor, no key: it stays');
}
// right held: it steps right at 10 a unit, its cursor and mask with it
{
  let total = 0; const T = 2, R = 8;
  for (let s = 0; s < R; s++) {
    const { sim, at } = await board(100 + s);
    sim.setCursor('player', at); sim.setIndicators(at, 1 | bit('right'));
    sim.runUntil(T);
    const w = where(sim);
    assert.equal(Math.floor(w / N), 32, 'held right: it stays on its row');
    total += (w % N) - 32;
    assert.equal(sim.getCursor('player'), w, 'the cursor followed it');
    assert.equal(sim.indicators(w), 1 | bit('right'), 'and so did its mask');
    assert.equal(sim.indicators(at), 0, 'leaving none behind');
  }
  const mean = total / R;
  assert.ok(Math.abs(mean - 10 * T) < 4 * Math.sqrt(10 * T / R), `held right: mean step count 10t = ${10 * T} (${mean.toFixed(1)})`);
}
// right tapped: exactly one step, the latch released by processing it
{
  for (let s = 0; s < 6; s++) {
    const { sim, at } = await board(200 + s);
    sim.setCursor('player', at); sim.setIndicators(at, 1 | latch('right'));
    sim.runUntil(5);
    const w = where(sim);
    assert.equal(w, at + 1, 'tapped right: one step');
    assert.equal(sim.indicators(w), 1, 'the latch is released; the cursor remains');
  }
}
console.log(`indicators: idle wanders, a cursor without keys stays, a held key steps at 10 a unit with the mask following its cursor, a tap gives one step (keys ${keys.join(', ')})`);

// Through the game layer (models/test/indicators_game.pl): holding right
// moves the player right, releasing stops it, a tap gives one step, and a
// tap nothing processes expires
{
  const gdir = process.argv[3];
  if (gdir) {
    const path = await import('node:path'), { createRequire } = await import('node:module'), { Game } = await import('../runtime/rd_game.mjs');
    const root = path.resolve(path.dirname(new URL(import.meta.url).pathname), '..'), require = createRequire(import.meta.url), cdir = path.join(root, 'viewer/compiler');
    const rdc = await require(path.join(cdir, 'rdc_core.js')).create({ SWIPL: require(path.join(cdir, 'swipl/swipl-web.js')),
      sources: JSON.parse(fs.readFileSync(path.join(cdir, 'sources.json'), 'utf8')), locateFile: f => path.join(cdir, 'swipl', f) });
    rdc.play.load('models/test/indicators_game.pl');
    const gm = JSON.parse(fs.readFileSync(`${gdir}/model.json`)), sim = await instantiate(fs.readFileSync(`${gdir}/model.wasm`), gm);
    assert.deepEqual(gm.indicators.info.map(x => [x.key, x.code, x.latch_ms]),
      [['down', 'ArrowDown', 200], ['left', 'ArrowLeft', 200], ['right', 'ArrowRight', 200], ['up', 'ArrowUp', 200]]);
    sim.configure(64, 64); sim.seed(3);
    const game = new Game(sim, gm, null, rdc.play); game.seed = 3; game.start();
    const me = game.byId.get('player'), x = () => me.site % 64, y = () => Math.floor(me.site / 64);
    for (let k = 0; k < 60; k++) game.tick();
    assert.deepEqual([x(), y()], [32, 32], 'a cursor, no key: the player stays');
    game.keyDown('ArrowRight'); for (let k = 0; k < 60; k++) game.tick();
    const moved = x() - 32;
    assert.ok(moved >= 4 && y() === 32, `holding right for a second moves it right (${moved} cells; 10 a second)`);
    game.keyUp('ArrowRight'); for (let k = 0; k < 2; k++) game.tick();
    const x1 = x(); for (let k = 0; k < 60; k++) game.tick();
    assert.equal(x(), x1, 'released: it stops');
    game.keyDown('ArrowUp'); game.tick(); game.keyUp('ArrowUp');
    for (let k = 0; k < 60; k++) game.tick();
    assert.equal(y(), 31, 'a tap: one step up');
    assert.equal(x(), x1);
    console.log(`indicators (game layer): held right moved the player ${moved} cells in a second, release stops it, a tap is one step`);
  }
}
