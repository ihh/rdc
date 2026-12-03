// The game layer (rate_unification_plan.md): terminals joining as
// characters (spawning writes the character and places the cursor), keys
// read by rates, cursors carried by swap, gain/2 to the terminal at A,
// all_gain/2 to every terminal, death by remove/1 and by unresponsiveness,
// world and terminal timers, per-state views and icons, sight, replay, paint
// tools, two terminals, and the compile-time rejections.
// tests/test_game.mjs OUT_GAME OUT_PUSHER OUT_HEADED OUT_GEMS OUT_ARCADE OUT_HEX
import fs from 'node:fs'; import os from 'node:os'; import path from 'node:path';
import { spawnSync } from 'node:child_process';
import assert from 'node:assert/strict';
import { instantiate, decode, randomState } from '../runtime/rd_runtime.mjs';
import { ToolBox } from '../runtime/rd_tools.mjs';
import { Game, Keyed } from '../runtime/rd_game.mjs';
import { appearance } from '../runtime/rd_appearance.mjs';
import { createRequire } from 'node:module';

// the triggers run on the WebAssembly build of SWI-Prolog, as in the viewer
const require = createRequire(import.meta.url);
const cdir = path.resolve(path.dirname(new URL(import.meta.url).pathname), '../viewer/compiler');
const sources = JSON.parse(fs.readFileSync(path.join(cdir, 'sources.json'), 'utf8'));
const rdc = await require(path.join(cdir, 'rdc_core.js')).create({
  SWIPL: require(path.join(cdir, 'swipl/swipl-web.js')), sources, locateFile: f => path.join(cdir, 'swipl', f) });
const sourceOf = name => {
  const fs_ = Object.keys(sources).filter(f => f.startsWith('models/') && !f.startsWith('models/lib/') && f.endsWith('/' + name));
  if (fs_.length !== 1) throw new Error(`source of ${name}: ${fs_.join(', ') || 'none'}`);
  return fs_[0];
};

const games = [];
async function setup(dir, seed = 1) {
  const meta = JSON.parse(fs.readFileSync(`${dir}/model.json`));
  const sim = await instantiate(fs.readFileSync(`${dir}/model.wasm`), meta);
  rdc.play.load(sourceOf(meta.source));
  const game = new Game(sim, meta, null, rdc.play);
  game.checkFast = true; games.push(game);       // straight-line programs checked against Prolog on every run
  const N = game.levelSize(); sim.configure(N, N); sim.seed(seed);
  game.box = new ToolBox(meta, { decode, randomState });
  game.seed = seed; game.start();
  const code = t => { for (let c = 0n; c < 4096n; c++) { try { if (decode(meta.cell_type, c) === t) return c; } catch {} } throw new Error('no state ' + t); };
  return { sim, game, meta, N, code, term: i => decode(meta.cell_type, sim.grid()[i]) };
}
// join a terminal and let it spawn
const joined = (game, character, kind) => { const id = game.join(character, kind); game.tick(); return game.terminal(id); };
// hold a key until cond holds (at most two seconds), then release it
const holdUntil = (game, id, key, cond) => {
  game.keyDown(key, id);
  for (let k = 0; k < 120 && !cond(); k++) game.tick();
  game.keyUp(key, id); game.tick();
  return cond();
};
const [gameDir, pusherDir, headedDir, gemsDir, arcadeDir, hexDir, memoryDir, routeDir, wideDir, lightsDir, wordsDir] = process.argv.slice(2);
// each character's keys (the viewer's buttons): those its kind's rules read,
// each with its direction (the one it moves the character in, else the one
// it acts in), whether it moves it, and the rules reading it. gems' explorer
// walks with the arrows and drops stones with w, a, s and d (two compasses);
// the hunter crawls with the arrows (its turning rule reads each arrow on
// the other three bonds, but only the crawl moves it)
{
  const chars = JSON.parse(fs.readFileSync(`${gemsDir}/model.json`)).game.characters;
  const keys = c => c.keys.map(k => [k.name, k.step && k.step.join(','), k.moves, k.rules.join(',')]);
  assert.deepEqual(chars.map(c => [c.name, keys(c)]), [
    ['explorer', [['a', '-1,0', false, '6'], ['d', '1,0', false, '6'], ['down', '0,1', true, '5'], ['left', '-1,0', true, '5'],
                  ['right', '1,0', true, '5'], ['s', '0,1', false, '6'], ['up', '0,-1', true, '5'], ['w', '0,-1', false, '6']]],
    ['hunter', [['down', '0,1', true, '1'], ['left', '-1,0', true, '1'], ['right', '1,0', true, '1'], ['up', '0,-1', true, '1']]]],
    'each character\'s keys');
}
// keys relative to where the character faces (the viewer's keypad): the
// tank's icon faces its heading, left and right turn it, r turns it about,
// up drives forward and down backs up; headed.pl's bug has no icons, and its
// one key that moves it in a direction depending on its state (t) is forward
{
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'rdc-tank-'));
  const r = spawnSync('swipl', ['rdc.pl', '--', 'models/test/tank.pl', `${tmp}/m`], { encoding: 'utf8' });
  assert.equal(r.status, 0, r.stderr);
  const roles = c => c.keys.map(k => [k.name, k.step, k.relative]);
  assert.deepEqual(roles(JSON.parse(fs.readFileSync(`${tmp}/m/model.json`)).game.characters[0]),
    [['down', null, 'backward'], ['left', null, 'left'], ['r', null, 'reverse'], ['right', null, 'right'], ['up', null, 'forward']],
    'the tank\'s keys, relative to its heading');
  assert.deepEqual(roles(JSON.parse(fs.readFileSync(`${headedDir}/model.json`)).game.characters[0]), [['t', null, 'forward']],
    'the bug\'s one key drives it forward');
  fs.rmSync(tmp, { recursive: true });
}
const R = 'ArrowRight', U = 'ArrowUp';

// --- a terminal joins, keys move its player, its cursor follows (swap)
{
  const { sim, game, N, term } = await setup(gameDir);
  assert.deepEqual(game.cursors, [], 'no cursors before a terminal joins');
  const me = joined(game, 'player');
  assert.equal(me.site, 2 * N + 4, 'it spawned at the spawn cell');
  assert.equal(term(me.site), 'me', 'and wrote the character there');
  // no key: the player stays
  for (let k = 0; k < 60; k++) game.tick();
  assert.equal(me.site, 2 * N + 4, 'no key, no move');
  // hold right for a second: about ten steps, each one counted
  game.keyDown(R, me.id);
  for (let k = 0; k < 60; k++) game.tick();
  game.keyUp(R, me.id); game.tick();
  const steps = me.meters.get('steps');
  assert.ok(steps >= 4 && steps <= 18, `held right a second: ${steps} steps at 10 a second`);
  assert.equal(me.site, 2 * N + 4 + steps, 'the cursor followed every step');
  assert.equal(term(me.site), 'me');
  assert.equal(term(2 * N + 4), 'empty', 'the cell left behind is empty');
  for (let k = 0; k < 30; k++) game.tick();
  assert.equal(me.meters.get('steps'), steps, 'released: no more steps');
  // a tap: one step up (the latch is released when the cell processes it)
  const x0 = me.site % N;
  game.keyDown(U, me.id); game.tick(); game.keyUp(U, me.id);
  for (let k = 0; k < 60; k++) game.tick();
  assert.equal(me.site, 1 * N + x0, 'a tap: one step up');
  // into the wall: no move, no step counted
  game.keyDown(U, me.id); for (let k = 0; k < 60; k++) game.tick(); game.keyUp(U, me.id); game.tick();
  assert.equal(me.site, 1 * N + x0, 'pressing into the wall does not move');
  assert.equal(me.meters.get('steps'), steps + 1, 'and counts nothing');
}

// --- NPC walkers wander; the walker of the player's kind, which no one
// plays and no reaction moves, stays put
{
  const { game, N, term } = await setup(gameDir, 7);
  const others0 = [5 * N + 4, 7 * N + 19];
  for (let k = 0; k < 300 && !game.over; k++) game.tick();
  assert.equal(term(6 * N + 2), 'w(me)', 'the walker without a reaction never moved');
  assert.ok(others0.some(i => term(i) !== 'w(npc)'), 'NPC walkers moved');
}

// --- all_gain/2 in a reaction and a world ending: NPCs eat the coins, 10
// points to every terminal each, then the world ends
{
  const { game } = await setup(gameDir, 3);
  const a = joined(game, 'player'), b = joined(game, 'player');
  assert.ok(b.site < 0 && a.site >= 0, 'a second player finds the only spawn cell taken: it watches');
  let k = 0;
  while (game.tick() && k < 60 * 600) k++;
  assert.ok(game.over, 'the world ended');
  if (game.over.message === 'All coins eaten') {
    assert.equal(game.metersOf(a.id).get('coins'), 0);
    assert.equal(a.meters.get('score'), 20, 'two coins, 10 each, to every terminal');
    assert.equal(b.meters.get('score'), 20);
  } else assert.equal(game.over.message, 'Out of time');
  console.log(`game: "${game.over.message}" after ${k + 1} ticks, score ${a.meters.get('score')}`);
}

// --- the push: an impulse moves the box, and the reaction that brings the
// player after it carries the cursor (swap)
{
  const { sim, game, N, term } = await setup(pusherDir, 11);
  const g = sim.grid(), wall = g[0];
  for (let i = 0; i < g.length; i++) if (term(i).includes('walker')) { g[i] = wall; sim.touch(i); }   // no wanderers
  const me = joined(game, 'pusher');
  assert.equal(me.site, 3 * N + 4);
  assert.equal(term(me.site), 'c(plain,p(3,3))');
  const right = to => assert.ok(holdUntil(game, me.id, R, () => me.site === to), `stepped right to ${to % N}`);
  right(3 * N + 5); right(3 * N + 6);                 // next to the box at (7,3)
  assert.ok(holdUntil(game, me.id, R, () => term(3 * N + 8) === 'c(plain,box)' && me.site === 3 * N + 7), 'push');
  for (let k = 0; k < 10; k++) game.tick();
  assert.equal(term(3 * N + 8), 'c(plain,box)', 'the box moved one cell');
  assert.equal(me.site, 3 * N + 7, 'the cursor followed the player');
  assert.equal(term(me.site), 'c(plain,p(3,3))');
  assert.equal(me.meters.get('moves'), 3);
  assert.equal(game.metersOf(me.id).get('boxes'), 4);
}

// --- blocks carried in the player's state; knocked down twice, and the
// third time caught: the reaction removes the cursor, and the terminal's
// timer ends its session (the world goes on)
{
  const { sim, game, N, term, code } = await setup(pusherDir, 5);
  const g = sim.grid(), wall = g[0];
  for (let i = 0; i < g.length; i++) if (term(i).includes('walker')) { g[i] = wall; sim.touch(i); }
  const me = joined(game, 'pusher'), start = me.site;
  const drop = (key, at) => holdUntil(game, me.id, key, () => term(at) === 'c(plain,block)');
  assert.ok(drop('w', start - N), 'a block dropped above');
  assert.equal(term(start), 'c(plain,p(2,3))', 'from the three carried');
  assert.ok(drop('d', start + 1) && drop('a', start - 1));   // (below is a wall)
  assert.equal(term(start), 'c(plain,p(0,3))');
  g[start - N] = code('c(plain,none)'); sim.touch(start - N);
  game.keyDown('w', me.id);
  for (let k = 0; k < 60 && term(start) === 'c(plain,p(0,3))'; k++) { game.tick(); assert.equal(term(start - N), 'c(plain,none)', 'none carried: nothing dropped'); }
  game.keyUp('w', me.id); game.tick();
  // a wanderer beside the player
  const catchMe = want => {
    for (let k = 0; k < 6000 && !want() && !me.over; k++) {
      if (me.site >= 0) {
        const nb = [0, 1, 2, 3].map(d => game.neighbour(me.site, d));
        if (!nb.some(j => term(j).includes('walker'))) { const j = nb.find(j => /none/.test(term(j))); if (j !== undefined) { g[j] = code('c(plain,walker)'); sim.touch(j); } }
      }
      game.tick();
    }
    for (let i = 0; i < g.length; i++) if (term(i).includes('walker')) { g[i] = code('c(plain,none)'); sim.touch(i); }
  };
  catchMe(() => /down\(\d,2\)/.test(term(me.site)));
  assert.match(term(me.site), /down\(\d,2\)/, 'knocked down: a life lost');
  for (let k = 0; k < 600 && !/p\(\d,2\)/.test(term(me.site)); k++) game.tick();
  assert.match(term(me.site), /p\(\d,2\)/, 'and back up');
  catchMe(() => /down\(\d,1\)/.test(term(me.site)));
  for (let k = 0; k < 600 && !/p\(\d,1\)/.test(term(me.site)); k++) game.tick();
  catchMe(() => me.removed);
  assert.ok(me.removed && me.site === -1, 'the third catch removed the cursor');
  for (let k = 0; k < 4; k++) game.tick();
  assert.deepEqual(me.over, { message: 'Caught by a wanderer, with no lives left' }, 'its terminal timer ended its session');
  assert.equal(game.over, null, 'the world goes on');
}

// --- NPC bugs crawl along their heading (r/6); the player's bug crawls
// only while t is held, and only along its heading
{
  const meta = JSON.parse(fs.readFileSync(`${headedDir}/model.json`));
  const code = t => { for (let c = 0n; c < 64n; c++) if (decode(meta.cell_type, c) === t) return c; };
  const E = code('empty'), H = code('h(npc,0)'), N = 64;
  // (rates that read keys keep the module to the uniformized kernel)
  const kernels = meta.kernel.kind === 'switching' ? ['uniformized', 'clocked', 'sum'] : [meta.kernel.kind];
  for (const k of kernels) {
    let east = 0, side = 0; const n = 300;
    for (let s = 0; s < n; s++) {
      const sim = await instantiate(fs.readFileSync(`${headedDir}/model.wasm`), meta);
      sim.configure(N, N); sim.seed(s + 1); if (kernels.length > 1) sim.setKernel(k);
      const g = sim.grid(); g.fill(E); g[32 * N + 10] = H; sim.runUntil(1);
      const i = sim.grid().findIndex(c => c === H);
      east += i % N - 10; side += Math.abs(Math.floor(i / N) - 32);
    }
    assert.ok(Math.abs(east / n - 4) < 0.5, `${k}: a bug crawls 4 per unit time along its heading (${east / n})`);
    assert.equal(side, 0, `${k}: and never sideways`);
  }
  const { game, N: M, term } = await setup(headedDir, 2);
  const me = joined(game, 'bug');
  assert.equal(term(me.site), 'h(me,1)');
  for (let k = 0; k < 120; k++) game.tick();
  assert.equal(me.site, 5 * M + 5, 'the player\'s bug takes no steps of its own');
  assert.notEqual(term(8 * M + 20), 'h(npc,0)', 'the NPC bug crawled');
  assert.ok(holdUntil(game, me.id, 't', () => me.site !== 5 * M + 5));
  assert.equal(me.site % M, 5, 't moved it the way it faces (down)');
  assert.ok(Math.floor(me.site / M) > 5);
}

// --- replay: the seed and the logged joins, keys and paint reproduce the game
{
  const play = async (rec) => {
    const s = await setup(gameDir, 99);
    if (rec) s.game.replay(rec); else s.game.join('player');
    let x = 12345; const rnd = () => (x = (x * 1103515245 + 12345) % 2147483648) / 2147483648;
    const keys = ['ArrowUp', 'ArrowDown', 'ArrowLeft', 'ArrowRight'], held = new Set();
    for (let k = 0; k < 600; k++) {
      if (!rec) {
        if (rnd() < 0.1) { const key = keys[Math.floor(rnd() * 4)]; if (held.has(key)) { s.game.keyUp(key, 0); held.delete(key); } else { s.game.keyDown(key, 0); held.add(key); } }
        if (k === 100) s.game.paint(3 * s.N + 20, s.game.box.particles[0].code);
      }
      if (!s.game.tick()) break;
    }
    return { grid: Array.from(s.sim.grid(), String).join(','), meters: [...s.game.metersOf(0)], rec: s.game.record(), sites: s.game.cursors.map(c => c.site) };
  };
  const a = await play(null), b = await play(a.rec);
  // (with latest-held keys the player walks the latest arrow's way rather
  // than among every arrow held, eats the coins and ends the game early,
  // about tick 130, so fewer keys are logged than in 600 ticks)
  assert.ok(a.rec.events.filter(e => e[1] === 'down').length >= 4 && a.rec.events.some(e => e[1] === 'up'), 'keys were logged');
  assert.ok(a.rec.events.some(e => e[1] === 'join'), 'the join was logged');
  assert.ok(a.rec.events.some(e => e[1] === 'paint'), 'paint was logged');
  assert.equal(b.grid, a.grid, 'replay: the same board');
  assert.deepEqual(b.meters, a.meters); assert.deepEqual(b.sites, a.sites);
}

// --- a generated level, views by state, several icons on a cell
{
  const { game, term, N, meta, code } = await setup(gemsDir, 1);
  assert.equal(N, 40);
  assert.equal(term(0), 'rock');
  const me = joined(game, 'explorer');
  assert.equal(me.site, 2 * N + 2);
  assert.equal(term(me.site), 'player(3,3)', 'spawned as the character');
  assert.equal(game.viewOf(me.id), 7, 'the view of the state under the cursor');
  assert.ok(game.metersOf(me.id).get('left') > 0);
  const ap = appearance(meta), draws = c => ap.drawsOf(code(c)).map(d => [d.src, d.scale]);
  assert.deepEqual(draws('player(3,3)'), [['game-icons:delapouite/person', 1], ['game-icons:lorc/stone-block', 0.35]], 'a player with stones: two icons');
  assert.deepEqual(draws('player(0,3)'), [['game-icons:delapouite/person', 1]], 'without: one');
  assert.ok(Math.abs(ap.drawsOf(code('h(1)'))[0].angle - Math.PI) < 1e-12, 'a hunter faces its heading (down: a half turn)');
  assert.equal(ap.drawsOf(code('stunned(3,2)'))[0].angle, Math.PI / 2, 'turn(90)');
  // unresponsive: a cursor on rock (no key read there) is removed
  const you = joined(game, 'explorer');
  assert.ok(you.site >= 0 && you.site !== me.site, 'a second explorer spawns at the next free cell');
  const g = game.sim.grid(); g[you.site] = code('rock'); game.sim.touch(you.site); game.tick();
  assert.ok(you.removed, 'a cursor on a state that reads no key is removed');
  g[me.site] = code('stunned(3,2)'); game.sim.touch(me.site); game.tick();
  assert.ok(!me.removed, 'unless may_be_unresponsive/1 spares it');
}

// --- a shot from ammunition carried in the state, refilled by a reaction;
// sight through transparent/1 cells
{
  const { sim, game, N, term, code } = await setup(arcadeDir, 4);
  const me = joined(game, 'shooter');
  const vis = game.visible(me, 6);
  assert.ok(vis.has(8 * N + 8) && !vis.has(8 * N + 9), 'sight: the wall is seen, not what is behind it');
  assert.equal(game.sightOf(me.id).visible.size, vis.size, 'sight/2 by the state under the cursor');
  const fire = (key, at) => holdUntil(game, me.id, key, () => term(at) === 'spark');
  assert.ok(fire('f', me.site + 1), 'the shot fires east');
  assert.equal(term(me.site), 'me(1)', 'one shot spent');
  assert.ok(fire('z', me.site - 1), 'and west');
  assert.equal(term(me.site), 'me(0)');
  const empty = code('empty'), g = sim.grid();
  g[me.site - 1] = empty; sim.touch(me.site - 1);
  game.keyDown('z', me.id); for (let k = 0; k < 6 && term(me.site) === 'me(0)'; k++) game.tick(); game.keyUp('z', me.id);
  assert.equal(term(me.site - 1), 'empty', 'no shot left: nothing fires');
  for (let k = 0; k < 600 && term(me.site) === 'me(0)'; k++) game.tick();
  assert.equal(term(me.site), 'me(1)', 'a shot back');
  assert.ok(fire('z', me.site - 1), 'and it fires again');
}

// --- a hex world: line of sight along hex lines, and icons facing their direction
{
  const { sim, game, code } = await setup(hexDir, 1);
  const me = joined(game, 'looker'), at = (dq, dr) => game.offsetSite(me.site, dq, dr);
  const vis = game.visible(me, 4);
  assert.ok(vis.has(at(2, 0)), 'the wall is seen');
  assert.ok(!vis.has(at(3, 0)) && !vis.has(at(4, 0)), 'what lies behind it along the row is not');
  assert.ok(vis.has(at(0, 4)) && vis.has(at(-4, 4)) && vis.has(at(4, -4)), 'open cells at hex distance 4 are seen');
  assert.ok(!vis.has(at(0, 5)) && !vis.has(at(3, 2)), 'hex distance 5 is out of range');
  // behind the wall: the two along the row, and (4,-1) and (3,1), whose lines
  // pass through the wall's hexagon 0.49 cell widths from its centre (inside its
  // half-height of 0.58)
  assert.ok(!vis.has(at(4, -1)) && !vis.has(at(3, 1)) && vis.has(at(4, -2)) && vis.has(at(2, 2)));
  assert.equal(vis.size, 1 + 6 * (1 + 2 + 3 + 4) - 4, 'every other cell within distance 4 is seen');
  const ap = appearance(sim.meta), ang = d => ap.drawsOf(code(`me(${d})`))[0].angle;
  assert.ok(Math.abs(ang(0) - Math.PI / 2) < 1e-12, 'east: a quarter turn');
  assert.ok(Math.abs(ang(1) - (Math.PI / 3 + Math.PI / 2)) < 1e-12, 'direction 1 (down and right) is 60 degrees below east');
  assert.deepEqual(game.relDelta(me.site, at(-3, 5)), [-3, 5]);
}

// --- an NPC in plain Prolog: a reaction calling a direction-free helper gives
// each bond the step at the clause's rate (set semantics: the directions
// count once), so x has variance t (hops along x at rate 1)
{
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'rdc-walk-'));
  fs.writeFileSync(`${tmp}/walk.pl`, [
    'cell(empty). cell(walker).',
    'step(D, walker, empty, empty, walker) :- direction(D).',
    'r(A, B, C, D, 0.5) :- A = walker, step(_, A, B, C, D).', ''].join('\n'));
  const r = spawnSync('swipl', ['rdc.pl', '--', `${tmp}/walk.pl`, `${tmp}/walk`], { encoding: 'utf8' });
  assert.equal(r.status, 0, r.stderr);
  const meta = JSON.parse(fs.readFileSync(`${tmp}/walk/model.json`));
  const code = t => { for (let c = 0n; c < 8n; c++) if (decode(meta.cell_type, c) === t) return c; };
  const E = code('empty'), Wk = code('walker'), N = 64, n = 1000, T = 4;
  let sx = 0, sxx = 0;
  for (let k = 0; k < n; k++) {
    const sim = await instantiate(fs.readFileSync(`${tmp}/walk/model.wasm`), meta);
    sim.configure(N, N); sim.seed(k + 1);
    const g = sim.grid(); g.fill(E); g[32 * N + 32] = Wk; sim.runUntil(T);
    const x = sim.grid().findIndex(c => c === Wk) % N - 32;
    sx += x; sxx += x * x;
  }
  const v = sxx / n - (sx / n) ** 2;
  assert.ok(Math.abs(v - T) < 0.6, `variance of x ${v.toFixed(2)}, expected ${T}`);
  fs.rmSync(tmp, { recursive: true });
}

// --- all_gain/2 in a reaction is counted exactly by every kernel: when every
// cell of a board has decayed once, the meter holds the number of cells
{
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'rdc-gain-'));
  fs.writeFileSync(`${tmp}/g.pl`, 'cell(a). cell(b).\nr(a, X, b, X, 0.3) :- cell(X), all_gain(decays, 1).\n');
  const r = spawnSync('swipl', ['rdc.pl', '--', `${tmp}/g.pl`, `${tmp}/g`], { encoding: 'utf8' });
  assert.equal(r.status, 0, r.stderr);
  const meta = JSON.parse(fs.readFileSync(`${tmp}/g/model.json`));
  assert.deepEqual(meta.gains.meters, ['decays']);
  const A = BigInt(meta.cell_type.alts.findIndex(x => x.skeleton === 'a'));
  for (const k of ['uniformized', 'clocked', 'sum', 'direct']) {
    const sim = await instantiate(fs.readFileSync(`${tmp}/g/model.wasm`), meta);
    sim.configure(16, 16); sim.seed(5); sim.setKernel(k); sim.grid().fill(A);
    let total = 0;
    for (let t = 1; t <= 40; t++) { sim.runUntil(t); total += sim.takeGains().decays || 0; }
    assert.equal(total, 256, `${k}: one gain per decay, 256 cells`);
    assert.deepEqual(sim.takeGains(), {}, `${k}: the counters were cleared`);
  }
  fs.rmSync(tmp, { recursive: true });
}

// --- all_gain/2 anywhere a goal can go: proofs that reach one outcome with
// different gains are different events (their rates add; a firing takes one,
// with its gains), and a helper predicate can score
{
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'rdc-gain2-'));
  fs.writeFileSync(`${tmp}/g.pl`, [
    'cell(a). cell(b). cell(v(K)) :- member(K, [small, big]).',
    'points(small, 1). points(big, 5).',
    'score_of(V) :- points(V, P), all_gain(score, P).',
    'r(a, X, b, X, 0.15) :- cell(X), ( all_gain(m, 1) ; all_gain(m, 2) ).',
    'r(v(K), X, b, X, 0.3) :- cell(X), score_of(K).', ''].join('\n'));
  const r = spawnSync('swipl', ['rdc.pl', '--', `${tmp}/g.pl`, `${tmp}/g`, '--check'], { encoding: 'utf8' });
  assert.equal(r.status, 0, r.stderr);
  assert.ok(/IR vs reference: \d+ pairs, 0 mismatches/.test(r.stdout), 'the IR matches the reference');
  const meta = JSON.parse(fs.readFileSync(`${tmp}/g/model.json`));
  assert.deepEqual(meta.gains.meters, ['m', 'score']);
  const code = t => { for (let c = 0n; c < 16n; c++) if (decode(meta.cell_type, c) === t) return c; };
  const A = code('a'), VS = code('v(small)'), VB = code('v(big)');
  for (const k of ['uniformized', 'clocked', 'sum', 'direct']) {
    const sim = await instantiate(fs.readFileSync(`${tmp}/g/model.wasm`), meta);
    sim.configure(16, 16); sim.seed(9); sim.setKernel(k);
    const g = sim.grid();
    for (let i = 0; i < 256; i++) g[i] = i < 128 ? A : i < 192 ? VS : VB;
    let m = 0, score = 0, half = null;
    for (let t = 1; t <= 60; t++) {
      sim.runUntil(t * 0.25); const x = sim.takeGains(); m += x.m || 0; score += x.score || 0;
      if (t === 4) half = sim.grid().slice(0, 128).filter(c => c === A).length;
    }
    assert.equal(score, 64 * 1 + 64 * 5, `${k}: each v cell scored its points once (helper predicate)`);
    assert.ok(Math.abs(m - 128 * 1.5) < 30, `${k}: each a cell scored 1 or 2 at random (${m}, expected about 192)`);
    // both events count toward the rate: an a cell decays at 2 x 0.15 per bond, so
    // after t = 1 about exp(-4 * 0.3) = 30% are left
    assert.ok(Math.abs(half / 128 - Math.exp(-1.2)) < 0.12, `${k}: the two events' rates add (${half} of 128 left)`);
  }
  fs.rmSync(tmp, { recursive: true });
}

// --- a tool written in Prolog (paint/3) beside the built-in ones, run as
// the painting terminal's script: it writes a plus of five cells, spends
// from that terminal's stock, and refuses an occupied spot; painting with no
// terminal stamps nothing (self/1 fails); the built-in tool for block still
// places one cell
{
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'rdc-stamp-'));
  const r = spawnSync('swipl', ['rdc.pl', '--', 'models/test/stamp.pl', `${tmp}/m`], { encoding: 'utf8' });
  assert.equal(r.status, 0, r.stderr);
  const meta = JSON.parse(fs.readFileSync(`${tmp}/m/model.json`));
  assert.deepEqual(meta.game.paint_tools, ['plus']);
  rdc.play.load('models/test/stamp.pl');
  const sim = await instantiate(fs.readFileSync(`${tmp}/m/model.wasm`), meta);
  const game = new Game(sim, meta, null, rdc.play); game.checkFast = true; games.push(game);
  const N = game.levelSize(); sim.configure(N, N); sim.seed(1); game.seed = 1; game.start();
  const term = i => decode(meta.cell_type, sim.grid()[i]), block = [...Array(4).keys()].map(BigInt).find(c => decode(meta.cell_type, c) === 'block');
  const blocks = () => [...sim.grid()].filter(c => c === block).length;
  const me = joined(game, 'painter'), you = joined(game, 'painter');
  assert.ok(me.site < 0, 'a terminal with no character: no cursor, but meters');
  game.paintWith(5 * N + 5, 'plus'); game.tick();
  assert.equal(blocks(), 0, 'no terminal: no stamp');
  game.paintWith(5 * N + 5, 'plus', me.id); game.tick();
  assert.equal(blocks(), 5, 'one stamp: five blocks');
  assert.equal(term(4 * N + 5), 'block'); assert.equal(term(5 * N + 6), 'block');
  assert.equal(me.meters.get('stamps'), 1, 'it spent one of the painter\'s');
  assert.equal(you.meters.get('stamps'), 2, 'and none of anyone else\'s');
  game.paintWith(6 * N + 5, 'plus', me.id); game.tick();
  assert.equal(blocks(), 5, 'an occupied spot: refused');
  game.paintWith(10 * N + 10, 'plus', me.id); game.tick();
  assert.equal(blocks(), 10); assert.equal(me.meters.get('stamps'), 0);
  for (let k = 0; k < 8; k++) game.tick();
  assert.ok(game.modal && game.modal.text === 'full', 'count_type/2 saw ten blocks among 256 sites');
  game.ack(); game.tick();
  game.paintWith(2 * N + 12, 'plus', me.id); game.tick();
  assert.equal(blocks(), 10, 'no stock: nothing stamped');
  game.paintWith(2 * N + 12, 'plus', you.id); game.tick();
  assert.equal(blocks(), 15, 'another painter, with stock of its own');
  game.box = new ToolBox(meta, { decode, randomState });
  game.paint(0, block); game.tick();
  assert.equal(blocks(), 16, 'the built-in tool places one block');
  fs.rmSync(tmp, { recursive: true });
}

// --- spray/6: the built-in tool for a state along a line over a time, at
// the tool's rate and radius, replayed exactly from the seed
{
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'rdc-spray-'));
  fs.writeFileSync(`${tmp}/s.pl`, [
    'cell(empty). cell(block).', 'r(block, block, block, block, 0.0).', 'world_size(16, 16).',
    'palette(block).', 'tool_radius(block, 0, 2, 0).', 'tool_rate(block, 10, 1000, 200).',
    'begin :- spray(block, 2, 8, 13, 8, 0.5).', ''].join('\n'));
  const r = spawnSync('swipl', ['rdc.pl', '--', `${tmp}/s.pl`, `${tmp}/m`], { encoding: 'utf8' });
  assert.equal(r.status, 0, r.stderr);
  const meta = JSON.parse(fs.readFileSync(`${tmp}/m/model.json`));
  rdc.play.load("models/test/spray_inline.pl", fs.readFileSync(`${tmp}/s.pl`, "utf8"));
  const run = async () => {
    const sim = await instantiate(fs.readFileSync(`${tmp}/m/model.wasm`), meta);
    const game = new Game(sim, meta, null, rdc.play); game.checkFast = true; games.push(game);
    const N = game.levelSize(); sim.configure(N, N); sim.seed(3);
    game.box = new ToolBox(meta, { decode, randomState }); game.seed = 3; game.start();
    for (let k = 0; k < 40; k++) game.tick();
    return [...sim.grid()].map((c, i) => decode(meta.cell_type, c) === 'block' ? i : -1).filter(i => i >= 0);
  };
  const a = await run(), b = await run();
  assert.ok(a.length >= 8, `the spray placed blocks along the line (${a.length})`);
  assert.ok(a.every(i => Math.abs(Math.floor(i / 16) - 8) <= 1 && i % 16 >= 1 && i % 16 <= 14), 'and only near it');
  assert.ok(a.some(i => i % 16 <= 4) && a.some(i => i % 16 >= 11), 'from one end to the other');
  assert.deepEqual(b, a, 'the same blocks from the same seed');
  fs.rmSync(tmp, { recursive: true });
}

// --- memories (store/2, recall/2: the world's and each terminal's), a
// script driving its terminal's keys (press/2, release/2), a world
// curriculum (every terminal arrived: the next level, restart), and a
// terminal respawning its dead character (respawn/4)
{
  const { sim, game, N, term, meta } = await setup(memoryDir, 1);
  const me = joined(game, 'runner'), flagAt = () => [...sim.grid()].findIndex(c => decode(meta.cell_type, c) === 'flag');
  assert.equal(flagAt(), 2 * N + 4, 'level 1: the flag two cells right of the start');
  let k = 0;
  while (game.memText(game.worldMem, 'level') === undefined && k++ < 600) game.tick();
  assert.equal(game.memText(game.worldMem, 'level'), '2', 'every terminal arrived: the world stored level 2');
  assert.equal(flagAt(), 2 * N + 6, 'and restarted: begin/0 read the level, the flag farther away');
  assert.equal(me.site, 2 * N + 2, 'the runner respawned at the start');
  assert.equal(me.meters.get('arrived'), 0, 'its meters at their initial values');
  assert.equal(game.memText(me.mem, 'trips'), '1', 'its memory kept');
  while (game.memText(game.worldMem, 'level') === '2' && k++ < 1200) game.tick();
  assert.equal(game.memText(game.worldMem, 'level'), '3'); assert.equal(game.memText(me.mem, 'trips'), '2');
  assert.equal(game.metersOf(me.id).get('level'), 3, 'meter(level, memory(level)) shows it');
  const [d1, d2] = game.memText(game.worldMem, 'draws').split('-');
  assert.notEqual(d1, d2, 'a helper drawing random numbers draws afresh (not tabled)');
  assert.equal(flagAt(), 2 * N + 8, 'level 3');
  // death and respawn by the terminal's own timer
  game.kill(me); assert.ok(me.removed);
  for (let i = 0; i < 60 && me.removed; i++) game.tick();
  assert.ok(!me.removed && me.site === 5 * N + 2 && term(me.site) === 'me', 'its terminal respawned it (place and write as one act)');
  // a terminal script may not restart the world
  rdc.play.load('models/test/memory_bad.pl', 'cell(a).\nr(a, a, a, a, 1.0).\nworld_size(4, 4).\ncharacter(c, a). spawn(c, 0, 0).\nhappen(inf, terminal(t), 10) :- restart.\n');
  assert.throws(() => rdc.play.run('happen', 0, 0), /restart_in_a_terminal_script/);
  rdc.play.load(sourceOf(meta.source));
}

// --- route/6 (lib/rd_route.pl, run natively; with checking on, every call
// also runs the Prolog definition and the two must agree) and tap to go
// (models/lib/goto.pl): a tap stores a target; a terminal timer holds the
// arrow toward the next cell of the route, round a wall when it must
{
  const { sim, game, N, term } = await setup(routeDir, 1);
  const me = joined(game, 'walker'), at = () => [me.site % N, Math.floor(me.site / N)];
  // open ground: the path hugs the straight line (each cell within a cell of it)
  // (the board is a torus: the ends chosen so that no way round the edge is shorter)
  const ds = game.route(2, 2, 9, 11, new Set([sim.grid()[0]]));   // (cell (0, 0) is floor)
  let x = 2, y = 2, worst = 0;
  for (const d of ds) { const [dx, dy] = sim.meta.world.neighbours[d]; x += dx; y += dy; worst = Math.max(worst, Math.abs(7 * (y - 2) - 9 * (x - 2)) / Math.hypot(7, 9)); }
  assert.deepEqual([x, y, ds.length], [9, 11, 16], 'a shortest path, end to end');
  assert.ok(worst <= 1, `it stays within a cell of the line (${worst.toFixed(2)})`);
  // tap to go: along the top, then round the wall
  game.paintWith(2 * N + 17, 'goto', me.id);
  for (let k = 0; k < 600 && at().join() !== '17,2'; k++) game.tick();
  assert.deepEqual(at(), [17, 2], 'a tap walked it to (17, 2)');
  game.paintWith(10 * N + 3, 'goto', me.id);
  let crossed = false;
  for (let k = 0; k < 900 && at().join() !== '3,10'; k++) { game.tick(); if (term(me.site) !== 'me') crossed = true; }
  assert.deepEqual(at(), [3, 10], 'and round the wall to (3, 10)');
  assert.equal(term(10 * N + 10), 'wall'); assert.ok(!crossed);
  // (the next check, at 20 a second, clears the target; a step taken before
  // it, the arrow still held, is walked back first)
  for (let k = 0; k < 120 && game.memText(me.mem, 'target') !== 'none'; k++) game.tick();
  assert.equal(game.memText(me.mem, 'target'), 'none', 'arrived: the target cleared');
  assert.deepEqual(at(), [3, 10], 'at the target');
  assert.ok(me.down.size === 0, 'and every key released');
  // tool_for/2: the tool only while the cursor is on a walker
  assert.deepEqual(game.toolsOf(me.id), ['goto']);
  game.kill(me);
  assert.deepEqual(game.toolsOf(me.id), [], 'no cursor: no tools');
  game.paintWith(2 * N + 5, 'goto', me.id); game.tick();
  assert.equal(game.memText(me.mem, 'target'), 'none', 'a tool the state does not allow does nothing');
}

// --- dynamic spawning: spawn/3 clauses that read the game are run at each
// spawning (here the world's memory, then any empty cell)
{
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'rdc-spawn-'));
  const src = ['cell(empty). cell(me).', 'r(me, empty, empty, me, R, 0) :- key(right, G), R = 10 * G.', 'world_size(8, 8).',
               'character(scout, me).', 'spawn(scout, X, Y) :- recall(start, X-Y).', 'spawn(scout, X, Y) :- read(X, Y, empty).',
               'begin :- store(start, 3-5).', ''].join('\n');
  fs.writeFileSync(`${tmp}/s.pl`, src);
  const r = spawnSync('swipl', ['rdc.pl', '--', `${tmp}/s.pl`, `${tmp}/m`], { encoding: 'utf8' });
  assert.equal(r.status, 0, r.stderr);
  const meta = JSON.parse(fs.readFileSync(`${tmp}/m/model.json`));
  assert.deepEqual(meta.game.characters.map(c => [c.name, c.dynamic, c.spawns]), [['scout', true, []]], 'its spawn cells are found at each spawning');
  rdc.play.load('models/test/spawn_inline.pl', src);
  const sim = await instantiate(fs.readFileSync(`${tmp}/m/model.wasm`), meta);
  const game = new Game(sim, meta, null, rdc.play); games.push(game);
  sim.configure(8, 8); sim.seed(1); game.seed = 1; game.start();
  const a = joined(game, 'scout'), b = joined(game, 'scout');
  assert.equal(a.site, 5 * 8 + 3, 'the first at the start in the world\'s memory');
  assert.equal(b.site, 0, 'the next at the first empty cell (the start is taken)');
  fs.rmSync(tmp, { recursive: true });
}

// --- two terminals, each with its own keyboard and meters: a coin pays the
// terminal whose player picked it up (gain/2 goes to the terminal at A); the
// replay keeps each event's terminal; drive/3 and
// reward/2 compiled
{
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'rdc-duo-'));
  const r = spawnSync('swipl', ['rdc.pl', '--', 'models/test/duo.pl', `${tmp}/m`], { encoding: 'utf8' });
  assert.equal(r.status, 0, r.stderr);
  const meta = JSON.parse(fs.readFileSync(`${tmp}/m/model.json`));
  assert.deepEqual(meta.game.rewards, [{ policy: 'seeker', meter: 'score' }]);
  assert.equal(meta.game.drive[0].policy, 'seeker');
  { const ds = new Keyed(meta.game.drive_states), pc = [0n, 1n, 2n, 3n, 4n, 5n, 6n, 7n].filter(c => { try { return decode(meta.cell_type, c).startsWith('p('); } catch { return false; } });
    assert.deepEqual(pc.map(c => ds.get(c)?.[0]), ['seeker', 'seeker'], 'drive/3: both players play the seeker (one class: drive/3 reads no field)'); }
  assert.deepEqual(meta.game.characters.map(c => [c.name, c.spawns]), [['one', [[2, 2]]], ['two', [[8, 8]]]]);
  rdc.play.load('models/test/duo.pl');
  const run = async (script, replay) => {
    const sim = await instantiate(fs.readFileSync(`${tmp}/m/model.wasm`), meta);
    const game = new Game(sim, meta, null, rdc.play); game.checkFast = true; games.push(game);
    const N = game.levelSize(); sim.configure(N, N); sim.seed(1); game.seed = 1; game.start();
    if (replay) { game.replay(replay); for (let k = 0; k < replay.ticks; k++) game.tick(); }
    else await script(game, N);
    return { game, sim, N };
  };
  const { game, sim, N } = await run(async (g, N) => {
    const one = joined(g, 'one'), two = joined(g, 'two');
    assert.ok(holdUntil(g, one.id, 'ArrowRight', () => one.site === 2 * N + 3), 'one onto the coin at (3, 2)');
    assert.ok(holdUntil(g, two.id, 'ArrowDown', () => two.site === 9 * N + 8), 'two down');
    for (let k = 0; k < 10; k++) g.tick();
  });
  const term = i => decode(meta.cell_type, sim.grid()[i]);
  assert.equal(game.terminal(0).site, 2 * N + 3, 'one moved right');
  assert.equal(game.terminal(1).site, 9 * N + 8, 'two moved down, on its own keyboard');
  assert.equal(term(2 * N + 3), 'p(1)'); assert.equal(term(9 * N + 8), 'p(2)');
  assert.equal(game.terminal(0).meters.get('score'), 1, 'one picked up the coin and scored it');
  assert.equal(game.terminal(1).meters.get('score'), 0);
  const rec = game.record();
  assert.ok(rec.events.some(e => e[1] === 'down' && e[2] === 1), 'the log keeps the terminal');
  const again = await run(null, rec);
  assert.equal(again.game.terminal(1).site, 9 * N + 8, 'replay: the same moves on the same terminals');
  assert.equal(again.game.terminal(0).meters.get('score'), 1);
  fs.rmSync(tmp, { recursive: true });
}

// --- rejections
{
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'rdc-game-'));
  const reject = (name, src, kind) => {
    const f = path.join(tmp, name + '.pl'); fs.writeFileSync(f, src);
    const r = spawnSync('swipl', ['rdc.pl', '--', f, path.join(tmp, name)], { encoding: 'utf8' });
    assert.ok(r.status !== 0 && r.stderr.includes(kind), `${name}: expected ${kind}, got ${r.stderr.slice(0, 200)}`);
  };
  const base = 'cell(a). cell(b(D)) :- direction(D). r(a, a, a, a, 1.0).\n';
  reject('keybinding', base + 'go :- true.\nkey(x, pressed, go).\n', 'game_predicate_removed');
  reject('rotate', base + 'rotate(b(D), D) :- direction(D).\n', 'game_predicate_removed');
  reject('happen', base + 'happen(inf, x, R) :- R = 1.\n', 'happen_head_not_a_clock');
  reject('rateread', base + 'r(a, b(0), a, a, 1.0) :- measure(t, m, R), R > 1.\n', 'reaction_reads_the_game');
  reject('writedef', base + 'write(1, 2, 3).\n', 'reserved_predicate');
  reject('icon2', base + 'icon(a, \'lorc/ghost\').\n', 'icon_needs_options');
  reject('iconopt', base + 'icon(a, \'lorc/ghost\', [glow]).\n', 'bad_icon_option');
  reject('input', base + 'r(a, b(0), a, a, R) :- input(w, R).\n', 'input_removed');
  reject('gainnum', base + 'r(a, b(0), a, a, 1.0) :- gain(m, lots).\n', 'gain_needs_a_meter_and_a_number');
  reject('gaindef', base + 'gain(x, 1).\n', 'reserved_predicate');
  reject('removearg', base + 'r(a, b(0), a, a, 1.0) :- remove(both).\n', 'remove_needs_source_or_target');
  reject('swapdef', base + 'swap.\n', 'reserved_predicate');
  reject('move', base + 'r(a, b(0), a, a, 1.0) :- move(player).\n', 'predicate_not_allowed');
  reject('spawnless', base + 'character(hero, a).\n', 'character_without_spawn');
  reject('drivefeat', base + 'drive(p, a, [1]). drive(p, b(D), [1, 2]) :- direction(D).\n', 'drive_features_of_different_lengths');
  reject('drivebad', base + 'drive(p, a, x).\n', 'bad_drive');
  reject('rewardmeter', base + 'reward(p, nothing).\n', 'reward_meter_undeclared');
  reject('recalldef', base + 'recall(a, 1).\n', 'reserved_predicate');
  reject('tallypair', base + 'twice(N) :- tally(a, N).\nr(a, b(0), a, a, R) :- twice(N), R is N.\n', 'line(3,r(a,b(0)');   // tally_outside_a_site_reaction, with the line
  fs.rmSync(tmp, { recursive: true });
}
// every script of the bundled games compiles for the interpreter
// (rd_pattern, runtime/rd_vm.mjs), gems' hunter curriculum included (a search
// for a free cell near the explorer, memory, respawn), and begin/0 too
for (const dir of [pusherDir, gemsDir, memoryDir, routeDir]) {
  const g = JSON.parse(fs.readFileSync(`${dir}/model.json`)).game;
  assert.ok(g.triggers.every(t => t.fast) && g.begin_vm.every(Boolean), `${dir}: every script compiled`);
}
// --- no script can stop the game: one that errors, one that never ends (in
// the interpreter and in Prolog), one that makes a cyclic term, and one that
// needs Prolog in a game without it each fail with no effects, are recorded,
// and the scripts after them run
{
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'rdc-robust-'));
  const src = ['cell(empty). cell(me).', 'r(me, empty, empty, me, 1.0).', 'world_size(8, 8).',
               'character(scout, me). spawn(scout, 1, 1).', 'spin(N) :- M is N + 1, spin(M).',
               'begin :- X is 1 // 0, store(bad, X).', 'begin :- spin(0).',
               'begin :- X = f(X), Y = f(Y), ( X == Y -> store(cyclic, yes) ; store(cyclic, no) ).',
               'begin :- store(ok, 1).', ''].join('\n');
  fs.writeFileSync(`${tmp}/s.pl`, src);
  const r = spawnSync('swipl', ['rdc.pl', '--', `${tmp}/s.pl`, `${tmp}/m`], { encoding: 'utf8' });
  assert.equal(r.status, 0, r.stderr);
  const meta = JSON.parse(fs.readFileSync(`${tmp}/m/model.json`)), wasm = fs.readFileSync(`${tmp}/m/model.wasm`);
  assert.ok(meta.game.begin_vm.every(Boolean), 'every begin/0 clause compiled');
  rdc.play.load('models/test/robust_inline.pl', src);
  const play = async (m, prolog, check) => {
    const sim = await instantiate(wasm, m), game = new Game(sim, m, null, prolog); game.checkFast = check;
    sim.configure(8, 8); sim.seed(1); game.seed = 1;
    const t0 = performance.now(); game.start();
    return { game, ms: performance.now() - t0, whats: (game.scriptErrors || []).map(e => e.what) };
  };
  const inProlog = { ...meta, game: { ...meta.game, begin_vm: meta.game.begin_vm.map(() => null) } };
  for (const [label, m, prolog, check] of [['interpreter alone', meta, null, false], ['checked', meta, rdc.play, true], ['Prolog alone', inProlog, rdc.play, false]]) {
    const { game, ms, whats } = await play(m, prolog, check);
    const cyclicFails = !prolog;            // (left to Prolog, which this game lacks)
    assert.deepEqual(whats, ['begin/0 clause 1', 'begin/0 clause 2', ...(cyclicFails ? ['begin/0 clause 3'] : [])], `${label}: the failed scripts recorded`);
    assert.match(game.scriptErrors[1].message, /too.long/, `${label}: the runaway stopped by its budget`);
    assert.equal(game.memText(game.worldMem, 'cyclic'), cyclicFails ? undefined : 'yes', `${label}: the cyclic term`);
    assert.equal(game.memText(game.worldMem, 'ok'), '1', `${label}: the script after them ran`);
    assert.ok(ms < 8000, `${label}: the runaway stopped in ${ms.toFixed(0)} ms`);
    console.log(`robust (${label}): ${whats.length} scripts failed and were recorded, ${ms.toFixed(0)} ms`);
  }
  fs.rmSync(tmp, { recursive: true });
}

// a game with 65,539 states (models/test/wide_game.pl): the per-state tables
// are keyed by the fields they read (view/2 none, sight/2 the coin count),
// and the interpreter decodes cells as it meets them: count_type/2 over a
// pattern on a wide state, in the interpreter and checked against Prolog
if (wideDir) {
  const { sim, game, meta, N } = await setup(wideDir, 1);
  assert.ok(meta.states > 65536, `more states than a table of them would hold (${meta.states})`);
  assert.equal(meta.game.views.values.length, 1, 'view/2 keyed on the alternative alone');
  assert.equal(meta.game.sights.values.length, 256, 'sight/2 keyed on the coin count');
  const me = joined(game, 'player');
  const t0 = decode(meta.cell_type, sim.grid()[me.site]);
  assert.equal(t0, 'p(0,0,0)', 'the player spawned');
  holdUntil(game, me.id, R, () => game.over);
  for (let k = 0; k < 60 && !game.over; k++) game.tick();
  assert.ok(game.over && game.over.message === 'Three coins', `the player collected three coins (${game.over && game.over.message})`);
  const t1 = decode(meta.cell_type, sim.grid()[me.site]);
  assert.match(t1, /^p\(0,3,\d+\)$/, `the player's state counts the coins (${t1})`);
  assert.equal(game.viewOf(me.id), 3, 'its view radius');
  console.log(`wide game: ${meta.states.toLocaleString()} states; three coins collected, ending as ${t1}; view 3, sight tables of ${meta.game.sights.values.length} entries`);
}

// the same game with a player of 66 bits in two words
// (models/test/wide_game_words.pl): the spawn state, the per-state tables,
// the interpreter's count_type/2 and the moves all read both words, and
// the fields that only move come through every step
if (wordsDir) {
  const { sim, game, meta } = await setup(wordsDir, 1);
  assert.equal(meta.cell_words, 2, 'two words per cell');
  assert.equal(meta.game.sights.values.length, 256, 'sight/2 keyed on the coin count');
  const me = joined(game, 'player');
  assert.equal(decode(meta.cell_type, sim.grid()[me.site]), 'p(0,0,0,40000,12345,65535)', 'the player spawned');
  holdUntil(game, me.id, R, () => game.over);
  for (let k = 0; k < 60 && !game.over; k++) game.tick();
  assert.ok(game.over && game.over.message === 'Three coins', `the player collected three coins (${game.over && game.over.message})`);
  const t1 = decode(meta.cell_type, sim.grid()[me.site]);
  assert.match(t1, /^p\(0,3,\d+,40000,12345,65535\)$/, `the player's state counts the coins and keeps its other fields (${t1})`);
  console.log(`wide game in two words: three coins collected, ending as ${t1}`);
}

// light/3 and ambient_light/1 (models/test/lights.pl): the light reaching a
// tile is the ambient level plus each emitter's color, falling off with
// distance; a wall blocks it (transparent/1)
if (lightsDir) {
  const { game, N } = await setup(lightsDir, 1);
  assert.equal(game.ambient, 0.2, 'ambient_light/1');
  const site = (x, y) => game.siteAt(x, y), all = [...Array(game.sim.w * game.sim.h).keys()];
  const L = game.lightMap(all), at = (x, y) => L.get(site(x, y)).map(v => +v.toFixed(3));
  assert.deepEqual(at(4, 4), [1.2, 1.2, 1.2], 'the torch\'s own cell: ambient + full white');
  assert.deepEqual(at(5, 4), [0.2 + 2 / 3, 0.2 + 2 / 3, 0.2 + 2 / 3].map(v => +v.toFixed(3)), 'one cell away: 1 - 1/3 of its light');
  assert.deepEqual(at(1, 1), [0.2, 0.2, 0.2], 'far away: ambient only');
  assert.deepEqual(at(9, 5), [0.7, 0.2, 0.2], 'beside the red lamp: tinted red');
  assert.deepEqual(at(7, 4), [0.2, 0.2, 0.2], 'behind the wall from the torch: dark (and out of the lamp\'s reach)');
  // the torch flickers by up to 30% (flicker(0.3, 0.2)); the lamp is steady
  const ts = Array.from({ length: 200 }, (_, k) => k * 0.013), torch = [], lamp = [];
  for (const t of ts) { const M = game.lightMap([site(4, 4), site(9, 4)], t); torch.push(M.get(site(4, 4))[0] - 0.2); lamp.push(M.get(site(9, 4))[0] - 0.2); }
  const lo = Math.min(...torch), hi = Math.max(...torch);
  assert.ok(lo >= 0.7 - 1e-9 && hi <= 1.3 + 1e-9 && hi - lo > 0.2, `the torch's light wavers within 30% (${lo.toFixed(2)} to ${hi.toFixed(2)})`);
  assert.ok(Math.max(...lamp) - Math.min(...lamp) < 1e-12, 'the lamp is steady');
  console.log(`lights: torch, lamp and ambient light combine; a wall casts a shadow (${at(5, 4)} beside the torch, ${at(9, 5)} beside the lamp); the torch flickers between ${lo.toFixed(2)} and ${hi.toFixed(2)}`);
}

const failed = games.flatMap(g => g.scriptErrors || []);
assert.deepEqual(failed, [], 'no script of the bundled games failed');
const checks = games.reduce((n, g) => n + (g.fastChecks || 0), 0);
assert.ok(checks > 500, `straight-line programs checked against Prolog: ${checks}`);
const fallbacks = games.reduce((n, g) => n + (g.vmFallbacks || 0), 0);
console.log(`game layer: all checks passed (${checks} script runs in the interpreter agreed with Prolog; ${fallbacks} fell back to Prolog)`);
