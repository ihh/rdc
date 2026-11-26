// The game layer: keys and guards, key goals applying actions (keypress/3) at the cursor, NPCs in plain
// Prolog, gain/2 and move/1 (counted and tracked by every kernel), meters, endings, the
// push whose reaction moves the cursor, respawn, and the compile-time
// rejections. tests/test_game.mjs OUT_GAME OUT_PUSHER
import fs from 'node:fs'; import os from 'node:os'; import path from 'node:path';
import { spawnSync } from 'node:child_process';
import assert from 'node:assert/strict';
import { instantiate, decode, randomState } from '../runtime/rd_runtime.mjs';
import { ToolBox } from '../runtime/rd_tools.mjs';
import { Game } from '../runtime/rd_game.mjs';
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
  return { sim, game, meta, N, term: i => decode(meta.cell_type, sim.grid()[i]) };
}
const [gameDir, pusherDir, headedDir, gemsDir, arcadeDir, turnsDir, hexDir, pacedDir] = process.argv.slice(2);
const R = 'ArrowRight', U = 'ArrowUp';

// --- keys, guards and the cursor
{
  const { sim, game, N, term } = await setup(gameDir);
  const me = game.byId.get('player');
  assert.equal(me.site, 2 * N + 4, 'cursor starts on the first me');
  assert.equal(term(me.site), 'me');
  // hold right for 60 ticks: repeat(180, 90) at 60 Hz fires at 0, 11, 16, ..., 56
  game.keyDown(R);
  for (let k = 0; k < 60; k++) game.tick();
  assert.equal(game.meters.get('steps'), 11, 'press, then auto-repeat after 180 ms every 90 ms');
  assert.equal(me.site, 2 * N + 15);
  assert.equal(term(2 * N + 4), 'empty', 'the cell left behind is empty');
  // press up while right is held: only the latest key acts
  const y0 = Math.floor(me.site / N), x0 = me.site % N;
  game.keyDown(U); game.tick();
  assert.equal(me.site, (y0 - 1) * N + x0, 'up moved, right did not');
  for (let k = 0; k < 30; k++) game.tick();
  assert.equal(me.site % N, x0, 'while up is the latest, right does nothing');
  game.keyUp(U); game.keyUp(R);
  for (let k = 0; k < 30; k++) game.tick();
  // blocked: walking into a wall writes nothing and spends the press
  const before = me.site, steps = game.meters.get('steps');
  for (let k = 0; k < 4; k++) { game.keyDown(U); game.tick(); game.keyUp(U); game.tick(); }
  assert.equal(Math.floor(before / N), 1, 'one row below the wall');
  assert.equal(me.site, before, 'pressing into the wall does not move');
  assert.equal(game.meters.get('steps'), steps, 'and gains nothing');
}

// --- NPC walkers, whose rule calls the walking action, wander; the walker of
// the player's kind, with no such rule, stays put
{
  const { sim, game, N, term } = await setup(gameDir, 7);
  const others0 = [5 * N + 4, 7 * N + 19];
  for (let k = 0; k < 300 && !game.over; k++) game.tick();
  assert.equal(term(6 * N + 2), 'w(me)', 'the walker without a random rule never moved');
  assert.ok(others0.some(i => term(i) !== 'w(npc)'), 'NPC walkers moved');
}

// --- gain/2 in a reaction and endings: NPCs eat the coins, 10 points each, then win
{
  const { game } = await setup(gameDir, 3);
  let k = 0;
  while (game.tick() && k < 60 * 600) k++;
  assert.ok(game.over, 'the game ended');
  if (game.over.message === 'All coins eaten') {
    assert.equal(game.meters.get('coins'), 0);
    assert.equal(game.meters.get('score'), 20, 'two coins, 10 each, counted once');
  } else assert.equal(game.over.message, 'Out of time');
  console.log(`game: "${game.over.message}" after ${k + 1} ticks, score ${game.meters.get('score')}`);
}

// --- the push: an impulse moves the box, and the reaction that brings the
// player after it moves the cursor (move/1)
{
  const { sim, game, N, term } = await setup(pusherDir, 11);
  // keep the wanderers away from this test: walls where they stand
  const g = sim.grid(), wall = g[0];
  for (let i = 0; i < g.length; i++) if (term(i).includes('walker')) { g[i] = wall; sim.touch(i); }
  const me = game.byId.get('player');
  assert.equal(me.site, 3 * N + 4);
  const press = () => { game.keyDown(R); game.tick(); game.keyUp(R); for (let k = 0; k < 20; k++) game.tick(); };
  press(); press();                           // walk to (6,3), next to the box at (7,3)
  assert.equal(me.site, 3 * N + 6);
  press();                                    // push
  assert.equal(term(3 * N + 8), 'c(plain,box)', 'the box moved one cell');
  assert.equal(me.site, 3 * N + 7, 'the cursor followed the player');
  assert.equal(term(me.site), 'c(plain,player)');
  assert.equal(game.meters.get('moves'), 3);
  assert.equal(game.meters.get('boxes'), 4);
  // push the box against the wall-free run until it stops at the walker's old spot (now a wall)
  press(); assert.equal(term(3 * N + 9), 'c(plain,box)');
  press();                                    // (10,3) is a wall now: the impulse fizzles
  assert.equal(term(3 * N + 9), 'c(plain,box)', 'blocked: the box stays');
  assert.equal(me.site, 3 * N + 8, 'and the player stays');
  assert.equal(term(me.site), 'c(plain,player)', 'back from waiting');
}

// --- an action with a cost (gain/2, refill/2); respawn, with lives a meter
// that the catching reaction takes from
{
  const { sim, game, N, term } = await setup(pusherDir, 5);
  const g = sim.grid(), wall = g[0];
  let walker = null;
  for (let i = 0; i < g.length; i++) if (term(i).includes('walker')) { walker = g[i]; g[i] = wall; sim.touch(i); }
  const me = game.byId.get('player'), start = me.site;
  const tap = k => { game.keyDown(k); game.tick(); game.keyUp(k); game.tick(); };
  assert.equal(Math.floor(game.meters.get('blocks')), 3);
  game.keyDown(R); game.tick(); game.keyUp(R); for (let k = 0; k < 10; k++) game.tick();
  game.keyDown(R); game.tick(); game.keyUp(R); for (let k = 0; k < 10; k++) game.tick();
  assert.equal(me.site, start + 2, 'two steps right, next to a box');
  tap('w');                                         // drop a block above the player
  assert.equal(term(me.site - N), 'c(plain,block)');
  assert.equal(Math.floor(game.meters.get('blocks')), 2, 'a drop takes one from the stock (gain/2)');
  tap('w');                                         // occupied now: overwrites/2 refuses
  assert.equal(Math.floor(game.meters.get('blocks')), 2, 'a drop that cannot happen costs nothing');
  tap('s'); tap('a');
  assert.equal(Math.floor(game.meters.get('blocks')), 0);
  const none = g[start - 1];                          // (empty floor, left of the start)
  assert.equal(term(start - 1), 'c(plain,none)');
  g[me.site - N] = none; sim.touch(me.site - N);      // clear it
  tap('w');
  assert.equal(term(me.site - N), 'c(plain,none)', 'no stock: nothing placed');
  // a wanderer beside the player catches them: the reaction takes a life,
  // and the player respawns at the start while lives remain
  const catchMe = () => {
    const lives = game.meters.get('lives');
    for (let k = 0; k < 6000 && game.meters.get('lives') === lives && !game.over; k++) {
      const nb = [0, 1, 2, 3].map(d => game.neighbour(me.site, d));
      if (!nb.some(j => term(j).includes('walker'))) {
        const j = nb.find(j => /none/.test(term(j))); if (j !== undefined) { g[j] = walker; sim.touch(j); }
      }
      game.tick();
    }
  };
  for (let life = 2; life >= 1; life--) {
    game.keyDown(R); game.tick(); game.keyUp(R); for (let k = 0; k < 10; k++) game.tick();   // off the start
    catchMe();
    assert.equal(game.meters.get('lives'), life, 'the catch took one life');
    for (let i = 0; i < g.length; i++) if (term(i).includes('walker')) { g[i] = none; sim.touch(i); }   // no second catch
    for (let k = 0; k < 4; k++) game.tick();          // the respawn clock rings twenty times a second
    assert.equal(me.site, start, 'respawned at the start');
    assert.equal(term(start), 'c(plain,player)');
  }
  catchMe();
  for (let k = 0; k < 4; k++) game.tick();
  assert.equal(game.meters.get('lives'), 0);
  assert.ok(game.over && game.over.message === 'Caught by a wanderer, with no lives left', 'no lives left: the game is over');
  assert.equal(term(me.site), 'c(plain,caught)', 'and no respawn after the end');
}

// --- NPC bugs crawl along their heading (a reaction calling their action, with
// dir/3 weights); the player's bug, with no such reaction, moves by a key
{
  const meta = JSON.parse(fs.readFileSync(`${headedDir}/model.json`));
  const code = t => { for (let c = 0n; c < 64n; c++) if (decode(meta.cell_type, c) === t) return c; };
  const E = code('empty'), H = code('h(npc,0)'), N = 64;
  for (const k of ['uniformized', 'clocked', 'sum']) {
    let east = 0, side = 0; const n = 300;
    for (let s = 0; s < n; s++) {
      const sim = await instantiate(fs.readFileSync(`${headedDir}/model.wasm`), meta);
      sim.configure(N, N); sim.seed(s + 1); sim.setKernel(k);
      const g = sim.grid(); g.fill(E); g[32 * N + 10] = H; sim.runUntil(1);
      const i = sim.grid().findIndex(c => c === H);
      east += i % N - 10; side += Math.abs(Math.floor(i / N) - 32);
    }
    assert.ok(Math.abs(east / n - 4) < 0.5, `${k}: a bug crawls 4 per unit time along its heading (${east / n})`);
    assert.equal(side, 0, `${k}: and never sideways`);
  }
  const { sim, game, N: M, term } = await setup(headedDir, 2);
  const me = game.byId.get('player');
  assert.equal(term(me.site), 'h(me,1)');
  for (let k = 0; k < 120; k++) game.tick();
  assert.equal(me.site, 5 * M + 5, 'the player\'s bug takes no random steps');
  assert.notEqual(term(8 * M + 20), 'h(npc,0)', 'the NPC bug crawled');
  game.keyDown('t'); game.tick(); game.keyUp('t'); game.tick();
  assert.equal(me.site, 6 * M + 5, 'the key moved it the way it faces (down): crawling exists only along its heading');
}

// --- replay: the seed and the logged keys and paint reproduce the game
{
  const play = async (rec) => {
    const s = await setup(gameDir, 99);
    if (rec) s.game.replay(rec);
    let x = 12345; const rnd = () => (x = (x * 1103515245 + 12345) % 2147483648) / 2147483648;
    const keys = ['ArrowUp', 'ArrowDown', 'ArrowLeft', 'ArrowRight'], held = new Set();
    for (let k = 0; k < 600; k++) {
      if (!rec) {
        if (rnd() < 0.1) { const key = keys[Math.floor(rnd() * 4)]; if (held.has(key)) { s.game.keyUp(key); held.delete(key); } else { s.game.keyDown(key); held.add(key); } }
        if (k === 100) s.game.paint(3 * s.N + 20, s.game.box.particles[0].code);
      }
      if (!s.game.tick()) break;
    }
    return { grid: Array.from(s.sim.grid(), String).join(','), meters: [...s.game.meters], rec: s.game.record(), sites: s.game.cursors.map(c => c.site) };
  };
  const a = await play(null), b = await play(a.rec);
  assert.ok(a.rec.events.length > 20, 'keys were logged');
  assert.ok(a.rec.events.some(e => e[1] === 'paint'), 'paint was logged');
  assert.equal(b.grid, a.grid, 'replay: the same board');
  assert.deepEqual(b.meters, a.meters); assert.deepEqual(b.sites, a.sites);
}

// --- a generated level, a view and icons
{
  const { game, term, N } = await setup(gemsDir, 1);
  assert.equal(N, 40);
  assert.equal(term(2 * N + 2), 'player', 'begin/0 placed the player and the cursor');
  assert.equal(game.byId.get('player').site, 2 * N + 2);
  assert.equal(term(0), 'rock');
  assert.equal(game.views.get('player'), 7);
  assert.ok(game.meters.get('left') > 0);
  const meta = JSON.parse(fs.readFileSync(`${gemsDir}/model.json`));
  assert.equal(meta.icons.length, 5);
  assert.equal(meta.icons[0].src, 'game-icons:delapouite/person');
}

// --- a gain(ammo, -1) with a refill, sight, and an input key
{
  const { sim, game, N, term } = await setup(arcadeDir, 4);
  const tap = k => { game.keyDown(k); game.tick(); game.keyUp(k); game.tick(); };
  const me = game.byId.get('player');
  const vis = game.visible(me, 6);
  assert.ok(vis.has(8 * N + 8) && !vis.has(8 * N + 9), 'sight: the wall is seen, not what is behind it');
  tap('f');
  assert.equal(term(me.site + 1), 'spark', 'the shot fires');
  assert.equal(game.meters.get('ammo') < 1.1, true, 'the shot cost one round');
  tap('z');                                       // the last round, westward
  assert.equal(term(me.site - 1), 'spark');
  const ammo = game.meters.get('ammo');
  assert.ok(ammo < 1, `out of ammunition (${ammo.toFixed(3)})`);
  sim.grid()[me.site - 1] = sim.grid()[me.site + 2]; sim.touch(me.site - 1);   // clear the west cell
  tap('z');
  assert.equal(term(me.site - 1), 'empty', 'no round: no shot');
  for (let k = 0; k < 120; k++) game.tick();       // two units of time at 0.5 a unit
  assert.ok(game.meters.get('ammo') >= 1, 'the stock refilled');
  tap('z');
  assert.equal(term(me.site - 1), 'spark', 'and the shot fires again');
  // input: the raft moves only while g is held
  const raft = () => sim.grid().findIndex((c, i) => term(i).includes('raft'));
  const r0 = raft();
  for (let k = 0; k < 60; k++) game.tick();
  assert.equal(raft(), r0, 'no wind, no drift');
  const places = new Set([r0]);
  game.keyDown('g'); for (let k = 0; k < 60; k++) { game.tick(); places.add(raft()); } game.keyUp('g');
  assert.ok(places.size > 1, 'the wind drives it (it visited more than one cell)');
}

// --- turn pacing, a cursor bound to an NPC, rotation
{
  const { sim, game, N, term } = await setup(turnsDir, 3);
  const t0 = sim.time(), free = () => sim.grid().findIndex((c, i) => i !== game.byId.get('bug').site && term(i).startsWith('h('));
  const f0 = free();
  for (let k = 0; k < 120; k++) game.tick();
  assert.equal(sim.time(), t0, 'no action, no time');
  assert.equal(free(), f0, 'and nothing moved');
  game.keyDown('ArrowRight'); game.tick(); game.keyUp('ArrowRight');
  const me = game.byId.get('player');
  assert.equal(me.ready, false, 'after acting, the player waits for its next update');
  const due = me.readyAt;
  assert.ok(due - t0 > 0.25 && due - t0 < 0.8, `the update comes after about the clock's mean, 0.5 (${due - t0})`);
  for (let k = 0; k < 90; k++) game.tick();
  assert.equal(sim.time(), due, 'the world ran exactly to the player\'s update');
  assert.equal(me.ready, true);
  for (let k = 0; k < 30; k++) game.tick();
  assert.equal(sim.time(), due, 'and waits there for a key');
  const turnsT = [];
  for (let n = 0; n < 40; n++) {
    const t = sim.time();
    game.keyDown(n % 2 ? 'ArrowRight' : 'ArrowLeft'); game.tick(); game.keyUp(n % 2 ? 'ArrowRight' : 'ArrowLeft');
    for (let k = 0; k < 90 && !me.ready; k++) game.tick();
    turnsT.push(sim.time() - t);
  }
  const mean = turnsT.reduce((a, b) => a + b) / turnsT.length;
  assert.ok(Math.abs(mean - 0.5) < 0.06, `turns last the clock's mean (${mean.toFixed(3)} over 40)`);
  assert.equal(term(10 * N + 10), 'empty', 'a cursor on an NPC changes nothing: the bug crawled off (NPC moves never move a cursor)');
  const meta = JSON.parse(fs.readFileSync(`${turnsDir}/model.json`));
  const rot = new Map(meta.game.rotations.map(([c, d]) => [decode(meta.cell_type, BigInt(c)), d]));
  assert.equal(rot.get('h(3)'), 3); assert.equal(rot.get('h(0)'), 0);
  assert.ok(Math.abs(game.rotations.get(BigInt(meta.game.rotations.find(([c]) => decode(meta.cell_type, BigInt(c)) === 'h(0)')[0])) - Math.PI / 2) < 1e-12,
            'east is a quarter turn clockwise from up');
}

// --- a hex world: line of sight along hex lines, and rotation angles
{
  const { sim, game } = await setup(hexDir, 1);
  const me = game.byId.get('player'), at = (dq, dr) => game.offsetSite(me.site, dq, dr);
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
  const meta = sim.meta, ang = d => game.rotations.get(BigInt(meta.game.rotations.find(([c, dd]) => dd === d)[0]));
  assert.ok(Math.abs(ang(0) - Math.PI / 2) < 1e-12, 'east: a quarter turn');
  assert.ok(Math.abs(ang(1) - (Math.PI / 3 + Math.PI / 2)) < 1e-12, 'direction 1 (down and right) is 60 degrees below east');
  assert.deepEqual(game.relDelta(me.site, at(-3, 5)), [-3, 5]);
}

// --- turns with exponential waits: a player clock of shape 1, mean 1/4,
// written in Prolog from an NPC's step rate (1.0 a bond over 4 directions)
{
  const { sim, game } = await setup(pacedDir, 2);
  const me = game.byId.get('player');
  for (let k = 0; k < 30; k++) game.tick();
  assert.equal(sim.time(), 0, 'the world waits for the first key');
  const waits = [];
  for (let n = 0; n < 300; n++) {
    const t = sim.time(), key = n % 2 ? 'ArrowRight' : 'ArrowLeft';
    game.keyDown(key); game.tick(); game.keyUp(key);
    for (let k = 0; k < 2000 && !me.ready; k++) game.tick();
    waits.push(sim.time() - t);
  }
  const mean = waits.reduce((a, b) => a + b) / waits.length;
  const sd = Math.sqrt(waits.reduce((a, b) => a + (b - mean) ** 2, 0) / waits.length);
  assert.ok(Math.abs(mean - 0.25) < 0.04, `mean wait 1/4 (${mean.toFixed(3)} over 300 turns)`);
  assert.ok(Math.abs(sd / mean - 1) < 0.2, `exponential: sd about the mean (${(sd / mean).toFixed(2)})`);
}

// --- an NPC in plain Prolog: a reaction calling a direction-free action gives
// each bond the step at the clause's rate (set semantics: the directions
// count once), so x has variance t (hops along x at rate 1)
{
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'rdc-walk-'));
  fs.writeFileSync(`${tmp}/walk.pl`, [
    'cell(empty). cell(walker).',
    'command(step, D, walker, empty, empty, walker) :- direction(D).',
    'r(A, B, C, D, 0.5) :- A = walker, command(step, _, A, B, C, D).', ''].join('\n'));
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

// --- gain/2 in a reaction is counted exactly by every kernel: when every
// cell of a board has decayed once, the meter holds the number of cells
{
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'rdc-gain-'));
  fs.writeFileSync(`${tmp}/g.pl`, 'cell(a). cell(b).\nr(a, X, b, X, 0.3) :- cell(X), gain(decays, 1).\n');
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

// --- move/1 in a reaction is tracked exactly by every kernel: a cursor set
// on the walker stays on it through every hop, and one on a rock it cannot
// enter stays put
{
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'rdc-move-'));
  fs.writeFileSync(`${tmp}/m.pl`, 'cell(empty). cell(walker). cell(rock).\nr(walker, empty, empty, walker, 1.0) :- move(player), move(other).\n');
  const r = spawnSync('swipl', ['rdc.pl', '--', `${tmp}/m.pl`, `${tmp}/m`], { encoding: 'utf8' });
  assert.equal(r.status, 0, r.stderr);
  const meta = JSON.parse(fs.readFileSync(`${tmp}/m/model.json`));
  assert.deepEqual(meta.moves.cursors, ['other', 'player']);
  const code = t => { for (let c = 0n; c < 4n; c++) if (decode(meta.cell_type, c) === t) return c; };
  const E = code('empty'), Wk = code('walker'), Rk = code('rock');
  for (const k of ['uniformized', 'clocked', 'sum', 'direct']) {
    const sim = await instantiate(fs.readFileSync(`${tmp}/m/model.wasm`), meta);
    sim.configure(16, 16); sim.seed(3); sim.setKernel(k);
    const g = sim.grid(); g.fill(E); g[100] = Wk; g[7] = Rk; sim.touch(100);
    sim.setCursor('player', 100); sim.setCursor('other', 7);
    let hops = 0, last = 100;
    for (let t = 1; t <= 40; t++) {
      sim.runUntil(t * 0.5);
      const at = sim.grid().findIndex(c => c === Wk);
      if (at !== last) hops++; last = at;
      assert.equal(sim.getCursor('player'), at, `${k}: the cursor is on the walker`);
    }
    assert.ok(hops > 20, `${k}: the walker moved in most slices (${hops})`);
    assert.equal(sim.getCursor('other'), 7, `${k}: a cursor on no site the walker fires on never moved`);
  }
  fs.rmSync(tmp, { recursive: true });
}

// --- gain/2 anywhere a goal can go: proofs that reach one outcome with
// different gains are different events (their rates add; a firing takes one,
// with its gains), and a helper predicate can score
{
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'rdc-gain2-'));
  fs.writeFileSync(`${tmp}/g.pl`, [
    'cell(a). cell(b). cell(v(K)) :- member(K, [small, big]).',
    'points(small, 1). points(big, 5).',
    'score_of(V) :- points(V, P), gain(score, P).',
    'r(a, X, b, X, 0.15) :- cell(X), ( gain(m, 1) ; gain(m, 2) ).',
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

// --- a reaction whose rest runs in Prolog when it fires: each event kernel
// stops at the event, the rest reads the meter and writes far away; while it
// fails nothing happens, so exactly five of ten seeds go
{
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'rdc-react-'));
  const r = spawnSync('swipl', ['rdc.pl', '--', 'models/test/react.pl', `${tmp}/m`], { encoding: 'utf8' });
  assert.equal(r.status, 0, r.stderr);
  const meta = JSON.parse(fs.readFileSync(`${tmp}/m/model.json`));
  assert.equal(meta.callbacks.texts.length, 3);
  rdc.play.load('models/test/react.pl');
  for (const k of ['clocked', 'sum', 'direct']) {
    const sim = await instantiate(fs.readFileSync(`${tmp}/m/model.wasm`), meta);
    const game = new Game(sim, meta, null, rdc.play); game.checkFast = true; games.push(game);
    const N = game.levelSize(); sim.configure(N, N); sim.seed(4); game.seed = 4; game.start();
    sim.setKernel(k);
    for (let t = 0; t < 600; t++) game.tick();
    const g = sim.grid(), seeds = [...g].filter(c => decode(meta.cell_type, c) === 'seed').length;
    assert.equal(game.meters.get('score'), 5, `${k}: five scored`);
    assert.equal(seeds, 5, `${k}: five seeds left (the rest failed for them)`);
    assert.equal(decode(meta.cell_type, g[0]), 'flower', `${k}: the rest wrote far away`);
  }
  fs.rmSync(tmp, { recursive: true });
}

// --- a tool written in Prolog (paint/3) beside the built-in ones: it writes
// a plus of five cells, spends from a stock, and refuses an occupied spot;
// the built-in tool for block still places one cell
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
  game.paintWith(5 * N + 5, 'plus'); game.tick();
  assert.equal(blocks(), 5, 'one stamp: five blocks');
  assert.equal(term(4 * N + 5), 'block'); assert.equal(term(5 * N + 6), 'block');
  assert.equal(game.meters.get('stamps'), 1, 'it spent one');
  game.paintWith(6 * N + 5, 'plus'); game.tick();
  assert.equal(blocks(), 5, 'an occupied spot: refused');
  game.paintWith(10 * N + 10, 'plus'); game.tick();
  assert.equal(blocks(), 10); assert.equal(game.meters.get('stamps'), 0);
  for (let k = 0; k < 8; k++) game.tick();
  assert.ok(game.modal && game.modal.text === 'full', 'count_type/2 saw ten blocks among 256 sites');
  game.ack(); game.tick();
  game.paintWith(2 * N + 12, 'plus'); game.tick();
  assert.equal(blocks(), 10, 'no stock: nothing stamped');
  game.box = new ToolBox(meta, { decode, randomState });
  game.paint(0, block); game.tick();
  assert.equal(blocks(), 11, 'the built-in tool places one block');
  fs.rmSync(tmp, { recursive: true });
}

// --- channels: two keyboards, each moving the cursor its channel plays
// (playing/1); the default channel plays no cursor here; the stage reaches
// begin/0; replay keeps each event's channel; drive/3 and reward/2 compiled
{
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'rdc-duo-'));
  const r = spawnSync('swipl', ['rdc.pl', '--', 'models/test/duo.pl', `${tmp}/m`], { encoding: 'utf8' });
  assert.equal(r.status, 0, r.stderr);
  const meta = JSON.parse(fs.readFileSync(`${tmp}/m/model.json`));
  assert.deepEqual(meta.game.rewards, [{ channel: 'p1', meter: 'score1' }, { channel: 'p2', meter: 'score2' }]);
  assert.equal(meta.game.drive[0].policy, 'seeker'); assert.equal(meta.game.drive[0].states.length, 2);
  assert.ok(meta.game.keys.every(k => k.fast), 'key goals with playing/1 compile');
  rdc.play.load('models/test/duo.pl');
  const run = async (script, replay) => {
    const sim = await instantiate(fs.readFileSync(`${tmp}/m/model.wasm`), meta);
    const game = new Game(sim, meta, null, rdc.play); game.checkFast = true; games.push(game);
    game.stage = 2;
    const N = game.levelSize(); sim.configure(N, N); sim.seed(1); game.seed = 1; game.start();
    if (replay) game.replay(replay); else script(game);
    for (let k = 0; k < 30; k++) game.tick();
    return { game, sim, N };
  };
  const press = (game, key, ch) => { game.keyDown(key, ch); game.tick(); game.keyUp(key, ch); game.tick(); };
  const { game, sim, N } = await run(g => {
    press(g, 'ArrowRight', 'p1');                   // p1 onto the coin at (3, 2)
    press(g, 'ArrowDown', 'p2');                    // p2 down
    press(g, 'ArrowLeft', 'player');                // the default channel plays no cursor
  });
  const term = i => decode(meta.cell_type, sim.grid()[i]);
  assert.equal(game.byId.get('p1').site, 2 * N + 3, 'p1 moved right');
  assert.equal(game.byId.get('p2').site, 9 * N + 8, 'p2 moved down, on its own channel');
  assert.equal(term(2 * N + 3), 'p(1)'); assert.equal(term(9 * N + 8), 'p(2)');
  assert.equal(game.meters.get('score1'), 1, 'stage 2 put a coin there, and p1 scored it');
  assert.equal(game.meters.get('score2'), 0);
  const rec = game.record();
  assert.ok(rec.events.some(e => e[3] === 'p2'), 'the log keeps the channel');
  const again = await run(null, rec);
  assert.equal(again.game.byId.get('p2').site, 9 * N + 8, 'replay: the same moves on the same channels');
  assert.equal(again.game.meters.get('score1'), 1);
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
  reject('undef', base + 'key(x, pressed, jump(1)).\n', 'key_goal_undefined');
  reject('guard', base + 'go :- true.\nkey(x, soon, go).\n', 'bad_key_guard');
  reject('happen', base + 'happen(inf, x, R) :- R = 1.\n', 'happen_head_not_a_clock');
  reject('rateread', base + 'r(a, b(0), a, a, R) :- measure(m, R).\n', 'rate_not_numeric');
  reject('writedef', base + 'write(1, 2, 3).\n', 'reserved_predicate');
  reject('icon', base + 'icon(a, ghost).\n', 'bad_icon');
  reject('input', base + 'q(X) :- input(w, X).\n', 'input_outside_reaction');
  reject('gainnum', base + 'r(a, b(0), a, a, 1.0) :- gain(m, lots).\n', 'gain_needs_a_meter_and_a_number');
  reject('gaindef', base + 'gain(x, 1).\n', 'reserved_predicate');
  reject('movearg', base + 'r(a, b(0), a, a, 1.0) :- move(3).\n', 'move_needs_a_cursor');
  reject('movedef', base + 'move(x).\n', 'reserved_predicate');
  reject('drivefeat', base + 'drive(p, a, [1]). drive(p, b(D), [1, 2]) :- direction(D).\n', 'drive_features_of_different_lengths');
  reject('drivebad', base + 'drive(p, a, x).\n', 'bad_drive');
  reject('rewardmeter', base + 'reward(player, nothing).\n', 'reward_meter_undeclared');
  reject('stagedef', base + 'stage(1).\n', 'reserved_predicate');
  reject('tallypair', base + 'twice(N) :- tally(a, N).\nr(a, b(0), a, a, R) :- twice(N), R is N.\n', 'line(3,r(a,b(0)');   // tally_outside_a_site_reaction, with the line
  reject('turns', base + 'turns(0.5).\n', 'turns_needs_a_cursor');
  fs.rmSync(tmp, { recursive: true });
}
// every happen/3 clause and key goal of the bundled games compiles (rd_pattern)
for (const dir of [pusherDir, gemsDir]) {
  const g = JSON.parse(fs.readFileSync(`${dir}/model.json`)).game;
  assert.ok(g.triggers.every(t => t.fast) && g.keys.every(k => k.fast), `${dir}: every trigger and key goal compiled`);
}
const checks = games.reduce((n, g) => n + (g.fastChecks || 0), 0);
assert.ok(checks > 1000, `straight-line programs checked against Prolog: ${checks}`);
console.log(`game layer: all checks passed (${checks} trigger runs agreed with Prolog)`);
