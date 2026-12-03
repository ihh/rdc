// Key and idle indicators at the kernel (models/test/indicators.pl), driving
// the per-site masks directly: idle, the cell wanders; with a cursor and no
// key, it stays; with a key held it steps that way at 10 a unit, its mask
// moving with its cursor; a tapped key (latched) gives exactly one step, and
// processing it releases the latch. tests/test_indicators.mjs OUT_INDICATORS
import fs from 'node:fs';
import assert from 'node:assert/strict';
import { instantiate, decode, latestMask } from '../runtime/rd_runtime.mjs';

const [dir] = process.argv.slice(2);
const meta = JSON.parse(fs.readFileSync(`${dir}/model.json`)), wasm = fs.readFileSync(`${dir}/model.wasm`);
const code = t => { for (let c = 0n; c < 8n; c++) { try { if (decode(meta.cell_type, c) === t) return c; } catch {} } };
// (latest-held keys, the default: a key held is the latest key L, bit k + 1;
// a tap is L with latches pending, bit 31, and nothing held beneath it)
const keys = meta.indicators.keys, latest = meta.indicators.mode === 'latest', bit = k => 1 << (keys.indexOf(k) + 1),
  latch = k => latest ? latestMask(keys.indexOf(k), -1, true) & ~1 : 1 << (keys.indexOf(k) + 16);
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
  sim.setIndicators(at, 1);
  sim.runUntil(10);
  assert.equal(where(sim), at, 'a cursor, no key: it stays');
}
// right held: it steps right at 10 a unit, its cursor and mask with it
{
  let total = 0; const T = 2, R = 8;
  for (let s = 0; s < R; s++) {
    const { sim, at } = await board(100 + s);
    sim.placeCursor(0, at); sim.setIndicators(at, 1 | bit('right'));
    sim.runUntil(T);
    const w = where(sim);
    assert.equal(Math.floor(w / N), 32, 'held right: it stays on its row');
    total += (w % N) - 32;
    assert.equal(sim.cursorSite(0), w, 'the cursor followed it (swap)');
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
    sim.setIndicators(at, 1 | latch('right'));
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
    const id = game.join('player'); game.tick();
    const me = game.terminal(id), x = () => me.site % 64, y = () => Math.floor(me.site / 64);
    assert.equal(game.sim.grid()[me.site], ME, 'spawning wrote the character');
    for (let k = 0; k < 60; k++) game.tick();
    assert.deepEqual([x(), y()], [32, 32], 'a cursor, no key: the player stays');
    game.keyDown('ArrowRight', id); for (let k = 0; k < 60; k++) game.tick();
    const moved = x() - 32;
    assert.ok(moved >= 4 && y() === 32, `holding right for a second moves it right (${moved} cells; 10 a second)`);
    game.keyUp('ArrowRight', id); for (let k = 0; k < 2; k++) game.tick();
    const x1 = x(); for (let k = 0; k < 60; k++) game.tick();
    assert.equal(x(), x1, 'released: it stops');
    game.keyDown('ArrowUp', id); game.tick(); game.keyUp('ArrowUp', id);
    for (let k = 0; k < 60; k++) game.tick();
    assert.equal(y(), 31, 'a tap: one step up');
    assert.equal(x(), x1);
    // key_repeat/3: left latches on the press, after 300 ms, then every 100
    // ms (at most 1 + 8 steps in a second held: each latch is taken by a
    // step at rate 10, and a repeat that comes before the last latch was
    // taken merges with it); held for 250 ms it steps once. Down never
    // repeats.
    assert.deepEqual(gm.indicators.info.map(x => [x.key, x.delay_ms, x.repeat_ms]),
      [['down', 'inf', 'inf'], ['left', 300, 100], ['right', 0, 0], ['up', 0, 0]]);
    const hold = (code, ticks) => { game.keyDown(code, id); for (let k = 0; k < ticks; k++) game.tick(); game.keyUp(code, id); for (let k = 0; k < 60; k++) game.tick(); };
    let x2 = x(); hold('ArrowLeft', 15);
    assert.equal(x2 - x(), 1, `left held for 250 ms: one step (${x2 - x()})`);
    x2 = x(); hold('ArrowLeft', 60);
    const reps = x2 - x();
    assert.ok(reps >= 3 && reps <= 9, `left held for a second: ${reps} steps (at most 9)`);
    const y2 = y(); hold('ArrowDown', 60);
    assert.equal(y() - y2, 1, 'down held for a second: one step');
    console.log(`indicators (game layer): held right moved the player ${moved} cells in a second, release stops it, a tap is one step; `
      + `left with a 300 ms delay and 100 ms repeat stepped once when held 250 ms and ${reps} times in a second; down, never repeating, once`);
  }
}

// Site reactions (models/test/indicators_site.pl): idle lamps light only from
// lit neighbours; a lamp under a cursor lights at 5 a unit while `l` is held
// and not at all without it; a tap lights it once; `s` held lights it surely
// at each spike
{
  const sdir = process.argv[4];
  if (sdir) {
    const sm = JSON.parse(fs.readFileSync(`${sdir}/model.json`)), sw = fs.readFileSync(`${sdir}/model.wasm`);
    const kk = sm.indicators.keys, held = k => 1 << (kk.indexOf(k) + 1),
      tap = k => sm.indicators.mode === 'latest' ? latestMask(kk.indexOf(k), -1, true) & ~1 : 1 << (kk.indexOf(k) + 16);
    const DARK = (() => { for (let c = 0n; c < 2n; c++) if (decode(sm.cell_type, c) === 'dark') return c; })(), LIT = 1n - DARK;
    const mk = async seed => { const s = await instantiate(sw, sm); s.configure(16, 16); s.seed(seed); const g = s.grid(); g.fill(DARK); for (let i = 0; i < g.length; i++) s.touch(i); return s; };
    // idle, all dark: nothing lights (no lit neighbours)
    { const s = await mk(1); s.runUntil(0.9); assert.ok([...s.grid()].every(v => v === DARK), 'idle and all dark: nothing lights'); }
    // a cursor without keys: its lamp stays dark beside lit neighbours
    { const s = await mk(2), i = 8 * 16 + 8, g = s.grid();
      for (const j of [i - 1, i + 1, i - 16, i + 16]) { g[j] = LIT; s.touch(j); }
      s.setIndicators(i, 1); s.runUntil(0.9); assert.equal(s.grid()[i], DARK, 'a cursor, no key: its lamp ignores lit neighbours'); }
    // l held: lit about 5/6 of the time (sampled at intervals)
    { const s = await mk(3), i = 5 * 16 + 5; let lit = 0, n = 0;
      s.setIndicators(i, 1 | held('l'));
      for (let t = 0.05; t < 0.95; t += 0.003) { s.runUntil(t); n++; if (s.grid()[i] === LIT) lit++; }
      assert.ok(Math.abs(lit / n - 5 / 6) < 0.15, `l held: lit about 5/6 of the time (${(lit / n).toFixed(2)})`); }
    // l tapped: lights once, the latch released
    { const s = await mk(4), i = 3 * 16 + 3;
      s.setIndicators(i, 1 | tap('l')); s.runUntil(0.9);
      assert.equal(s.indicators(i), 1, 'l tapped: the latch is released once it lights');
      const g = s.grid(); g[i] = DARK; s.touch(i); s.runUntil(0.95);
      assert.equal(s.grid()[i], DARK, 'and it does not light again'); }
    // s held: lit just after the spike at t = 1; elsewhere no spike lighting
    { const s = await mk(5), i = 10 * 16 + 2;
      s.setIndicators(i, 1 | held('s')); s.runUntil(1.0 + 1e-9);
      assert.equal(s.grid()[i], LIT, 's held: lit at the spike');
      assert.equal([...s.grid()].filter(v => v === LIT).length, 1, 'and only there'); }
    console.log('indicators (site reactions): idle lamps need lit neighbours, a cursor lamp lights while l is held (5/6 of the time), a tap lights it once, s held lights it at the spike');
  }
}
