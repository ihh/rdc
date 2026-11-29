// Pipeline (models/games/pipeline.pl): the BBC Micro game in local
// reactions, driven headless through the game layer. Each check builds a
// small arena (floor walled with rock), puts the runner into it with
// respawn, and plays it with the keys:
//   (a) the runner steps on its clock, one cell a beat, 6 a second;
//   (b) walking into a straight pipe carries the runner along it to a wall,
//       bounces it back and lets it out where it came in, pushes gone;
//   (c) a junction turns left when it can, else right, else goes ahead,
//       else back; a junction with no way out keeps the runner;
//   (d) g rotates the inventory with the cell in front, and three presses
//       with two slots bring an object back to the floor;
//   (e) a door opens for the runner holding its key (used up), and not
//       without it;
//   (f) a strength potion gives two crate pushes, a third push fails, and
//       a fresh potion's pushes wear off in a pipe;
//   (g) a flame moves forward and turns left at a wall;
//   (h) walking into spikes kills the runner and ends its run;
//   (i) thrown objects: a pick-axe breaks the wall it lands before, a
//       bucket puts out a flame, a wrench turns a pipe; a key just lands;
//   (j) an eye sends a pulse down its wire and shuts the gate;
//   (k) collecting the last gem finishes the level; the level itself
//       starts with seven gems and runs without script errors;
//   (l) the level can be won: a scripted run (with the flame put out first)
//       drinks a potion, breaks into the gem pocket with the pick-axe, pushes
//       the crate, takes the key, opens the door, is shut into the vault by
//       the eye, leaves by the pipe for the chamber, rides the pipe back up
//       to the start room, and turns its top segment with the wrench to ride
//       down again for the last gem;
//   (m) a match lights a wooden wall, the fire spreads along it and burns
//       out, opening the way; fire kills, crates and barrels catch fire and
//       stone blocks do not; a match on floor starts a flame, which goes
//       out in a puddle;
//   (n) a full bucket puts out a fire or a flame and is empty, then fills
//       at a puddle or a drain; a drain's floor neighbors hold a puddle
//       about half the time;
//   (o) an impulse passes between pushable objects with
//       p = min(1, 2 m1/(m1 + m2)) (1 - mu), measured over 400 trials per
//       pair of masses; a push that passes on leaves the runner its pushes;
//   (p) a pick-axe fails 2 times in 10 (kept, the runner fumbles), a wrench
//       1 in 10 (kept), a match 3 in 10 (used up).
// tests/test_pipeline.mjs OUT_PIPELINE
import fs from 'node:fs'; import path from 'node:path';
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';
import { instantiate, decode } from '../runtime/rd_runtime.mjs';
import { Game } from '../runtime/rd_game.mjs';

const require = createRequire(import.meta.url);
const root = path.resolve(path.dirname(new URL(import.meta.url).pathname), '..');
const cdir = path.join(root, 'viewer/compiler');
const sources = JSON.parse(fs.readFileSync(path.join(cdir, 'sources.json'), 'utf8'));
const rdc = await require(path.join(cdir, 'rdc_core.js')).create({
  SWIPL: require(path.join(cdir, 'swipl/swipl-web.js')), sources, locateFile: f => path.join(cdir, 'swipl', f) });
const dir = process.argv[2];
const meta = JSON.parse(fs.readFileSync(`${dir}/model.json`));
const wasm = fs.readFileSync(`${dir}/model.wasm`);
rdc.play.load('models/games/pipeline.pl', fs.readFileSync(path.join(root, 'models/games/pipeline.pl'), 'utf8'));

// every legal code of the cell type, by its text
function codesOf(ct) {
  const out = [];
  ct.alts.forEach((alt, tag) => {
    let partial = [BigInt(tag)];
    for (const f of alt.fields) {
      const shift = BigInt(ct.tag_width + f.offset);
      const vals = f.sub ? codesOf(f.sub).map(([, c]) => c) : f.tuples.map((_, j) => BigInt(j));
      partial = partial.flatMap(c => vals.map(v => c | (v << shift)));
    }
    for (const c of partial) out.push([decode(ct, c), c]);
  });
  return out;
}
const CODES = new Map();
for (const [t, c] of codesOf(meta.cell_type)) if (!t.includes('?') && !CODES.has(t)) CODES.set(t, c);
const code = t => { if (!CODES.has(t)) throw new Error('no state ' + t); return CODES.get(t); };
const ARROWS = ['ArrowRight', 'ArrowDown', 'ArrowLeft', 'ArrowUp'];          // directions 0..3

async function setup(seed = 1) {
  const sim = await instantiate(wasm, meta);
  const game = new Game(sim, meta, null, rdc.play);
  const N = game.levelSize(); sim.configure(N, N); sim.seed(seed); game.seed = seed; game.start();
  assert.deepEqual(game.scriptErrors || [], [], 'no script failed');
  const id = game.join('runner'); game.tick();
  const me = game.terminal(id);
  const W = sim.width ? sim.width : N;
  const at = (x, y) => y * N + x;
  const xy = i => [i % N, Math.floor(i / N)];
  const term = i => decode(meta.cell_type, sim.grid()[i]);
  const put = (x, y, t) => { const i = at(x, y); sim.grid()[i] = code(t); sim.touch(i); };
  // a blank arena: floor, with rock round the edge
  // (with one gem in the far corner, so the level is not won)
  const arena = () => {
    for (let y = 0; y < N; y++) for (let x = 0; x < N; x++) put(x, y, x === 0 || y === 0 || x === N - 1 || y === N - 1 ? 'fixed(rock)' : 'floor');
    put(N - 2, N - 2, 'fixed(gem)');
  };
  // the runner, as state t, at (x, y) (the cell it leaves becomes floor)
  const place = (x, y, t) => {
    if (me.site >= 0 && me.site !== at(x, y) && !me.removed) { sim.grid()[me.site] = code('floor'); sim.touch(me.site); }
    assert.ok(game.applyEffects([['respawn', id, x, y, Number(code(t))]], id), 'placed the runner');
    assert.equal(me.site, at(x, y));
  };
  const ticks = (n, f) => { for (let k = 0; k < n; k++) { game.tick(); if (f) f(); } };
  const tap = (key) => { game.keyDown(key, id); game.tick(); game.keyUp(key, id); ticks(20); };
  const hold = (key, cond, max = 120) => {
    game.keyDown(key, id);
    let k = 0; for (; k < max && !cond(); k++) game.tick();
    game.keyUp(key, id); game.tick();
    return cond();
  };
  return { sim, game, N, id, me, at, xy, term, put, arena, place, ticks, tap, hold, W };
}

const t0 = performance.now();
const pos = S => S.xy(S.me.site).join(',');

// --- (a) stepping on the clock -------------------------------------------------
{
  const S = await setup(1);
  S.arena(); S.place(2, 9, 'me([none,none],0,0)');
  const steps = [];
  let last = S.me.site;
  S.game.keyDown('ArrowRight', S.id);
  S.ticks(120, () => { if (S.me.site !== last) { steps.push(S.me.site); last = S.me.site; } });
  S.game.keyUp('ArrowRight', S.id); S.game.tick();
  assert.ok(steps.every((i, k) => i === (k ? steps[k - 1] : S.at(2, 9)) + 1), 'each step one cell to the right');
  assert.ok(steps.length >= 10 && steps.length <= 14, `${steps.length} steps in two seconds (6 a second)`);
  const x = S.me.site; S.ticks(60);
  assert.equal(S.me.site, x, 'no key, no step');
  // the up arrow against rock turns the runner to face it, without a step
  S.place(5, 1, 'me([none,none],0,0)');
  S.hold('ArrowUp', () => S.term(S.me.site) === 'me([none,none],0,3)');
  assert.equal(S.term(S.at(5, 1)), 'me([none,none],0,3)', 'blocked: the runner turns to face the rock');
  console.log(`pipeline: ${steps.length} steps in two seconds; blocked arrows turn the runner`);
}

// --- (b) a straight pipe: along, bounce, back out ------------------------------
{
  const S = await setup(2);
  S.arena();
  for (let x = 6; x <= 10; x++) S.put(x, 9, 'pipe(h)');
  S.put(11, 9, 'fixed(wall)');
  S.place(5, 9, 'me([key(red),none],2,0)');
  const path = [];
  let last = -1;
  S.game.keyDown('ArrowRight', S.id);
  for (let k = 0; k < 30 && !S.term(S.me.site).startsWith('pp('); k++) S.game.tick();
  S.game.keyUp('ArrowRight', S.id);
  assert.match(S.term(S.me.site), /^pp\(h,entered,\[key\(red\),none\],0\)$/, 'the runner is in the pipe, heading east, with its inventory');
  for (let k = 0; k < 300 && S.term(S.me.site).startsWith('pp('); k++) {
    S.game.tick();
    if (S.me.site !== last) { path.push(S.xy(S.me.site)[0]); last = S.me.site; }
  }
  const expect = [6, 7, 8, 9, 10, 9, 8, 7, 6, 5];
  assert.deepEqual(path.slice(path.indexOf(6)), expect, `the path along the pipe ${path.join(' ')}`);
  assert.equal(S.term(S.me.site), 'me([key(red),none],0,2)', 'out where it came in, facing west, its pushes gone');
  for (let x = 6; x <= 10; x++) assert.equal(S.term(S.at(x, 9)), 'pipe(h)', 'the pipe is whole again');
  console.log('pipeline: a pipe carries the runner to the wall, bounces it, and lets it out');
}

// --- (c) junctions ---------------------------------------------------------------
// The runner walks east into (6,9) (pipe(h)), reaching the junction at (7,9)
// heading east: left is north (7,8), right is south (7,10), ahead is (8,9).
async function junction(north, south, east, seed) {
  const S = await setup(seed);
  S.arena();
  S.put(6, 9, 'pipe(h)'); S.put(7, 9, 'pipe(j)');
  for (let x = 6; x <= 8; x++) for (let y = 7; y <= 11; y++) if (!(y === 9)) S.put(x, y, 'fixed(wall)');
  S.put(7, 8, north); S.put(7, 10, south); S.put(8, 9, east);
  // pipes beyond, so a turn has somewhere to go
  if (north === 'pipe(v)') S.put(7, 7, 'pipe(v)');
  if (south === 'pipe(v)') S.put(7, 11, 'pipe(v)');
  if (east === 'pipe(h)') S.put(9, 9, 'pipe(h)');
  S.place(5, 9, 'me([none,none],0,0)');
  S.game.keyDown('ArrowRight', S.id);
  for (let k = 0; k < 30 && !S.term(S.me.site).startsWith('pp('); k++) S.game.tick();
  S.game.keyUp('ArrowRight', S.id);
  const seen = [];
  let last = -1, k = 0;
  for (; k < 240 && seen.length < 4; k++) {
    S.game.tick();
    if (S.me.site !== last) { seen.push(pos(S)); last = S.me.site; }
  }
  return { S, seen };
}
{
  let r = await junction('pipe(v)', 'pipe(v)', 'pipe(h)', 3);
  assert.deepEqual(r.seen.slice(0, 3), ['6,9', '7,9', '7,8'], `left first: ${r.seen.join(' ')}`);
  assert.match(r.S.term(r.S.me.site), /^pp\(v,entered,.*,3\)$/, 'heading north');
  r = await junction('fixed(wall)', 'pipe(v)', 'pipe(h)', 4);
  assert.deepEqual(r.seen.slice(0, 3), ['6,9', '7,9', '7,10'], `then right: ${r.seen.join(' ')}`);
  r = await junction('pipe(h)', 'fixed(wall)', 'pipe(h)', 5);            // a misaligned segment to the left does not count
  assert.deepEqual(r.seen.slice(0, 3), ['6,9', '7,9', '8,9'], `then ahead: ${r.seen.join(' ')}`);
  r = await junction('fixed(wall)', 'fixed(wall)', 'fixed(wall)', 6);
  assert.deepEqual(r.seen.slice(0, 4), ['6,9', '7,9', '6,9', '5,9'], `then back: ${r.seen.join(' ')}`);
  assert.equal(r.S.term(r.S.me.site), 'me([none,none],0,2)', 'and out where it came in');
  // trapped: a junction walled on every side keeps the runner
  const S = await setup(7);
  S.arena();
  for (const [x, y] of [[8, 9], [6, 9], [7, 8], [7, 10]]) S.put(x, y, 'fixed(wall)');
  S.put(7, 9, 'floor');
  S.place(7, 9, 'pp(j,entered,[none,none],0)');
  const states = new Set();
  S.ticks(300, () => states.add(S.term(S.me.site)));
  assert.equal(S.me.site, S.at(7, 9), 'a trapped runner stays in its junction');
  assert.ok([...states].every(t => t.startsWith('pp(j,')), 'in the junction throughout');
  assert.ok(states.has('pp(j,both_tried,[none,none],0)') && states.has('pp(j,both_tried,[none,none],2)'), 'turning back and forth');
  console.log('pipeline: junctions take left, right, ahead, back in turn; a walled junction traps');
}

// --- (d) the inventory ------------------------------------------------------------
{
  const S = await setup(8);
  S.arena(); S.put(6, 9, 'fixed(obj(wrench))'); S.place(5, 9, 'me([none,none],0,0)');
  const inv = () => S.term(S.me.site), front = () => S.term(S.at(6, 9));
  S.tap('g'); assert.equal(inv(), 'me([wrench,none],0,0)'); assert.equal(front(), 'floor', 'g picks the wrench up');
  S.tap('g'); assert.equal(inv(), 'me([none,wrench],0,0)'); assert.equal(front(), 'floor', 'g rotates the slots');
  S.tap('g'); assert.equal(inv(), 'me([none,none],0,0)'); assert.equal(front(), 'fixed(obj(wrench))', 'and puts the last slot down');
  S.put(6, 9, 'fixed(obj(potion))'); S.tap('g');
  S.put(6, 9, 'fixed(obj(pickaxe))'); S.tap('g');
  assert.equal(inv(), 'me([pickaxe,potion],0,0)', 'two objects held, the newest first');
  S.put(6, 9, 'fixed(obj(water))'); S.tap('g');
  assert.equal(inv(), 'me([water,pickaxe],0,0)'); assert.equal(front(), 'fixed(obj(potion))', 'a third swaps out the oldest');
  console.log('pipeline: g rotates the inventory with the cell in front');
}

// --- (e) key and door ---------------------------------------------------------------
{
  const S = await setup(9);
  S.arena(); S.put(6, 9, 'fixed(door(red))'); S.place(5, 9, 'me([none,none],0,2)');
  S.hold('ArrowRight', () => false, 40);
  assert.equal(S.term(S.at(6, 9)), 'fixed(door(red))', 'no key: the door stays shut');
  assert.equal(S.term(S.me.site), 'me([none,none],0,0)', 'and the runner only faces it');
  S.place(5, 9, 'me([potion,key(red)],0,0)');
  S.hold('ArrowRight', () => S.me.site === S.at(6, 9));
  assert.equal(S.term(S.me.site), 'me([potion,none],0,0)', 'the key opens the door and is used up');
  console.log('pipeline: a key opens its door');
}

// --- (f) strength potion ---------------------------------------------------------------
{
  const S = await setup(10);
  S.arena(); S.put(6, 9, 'fixed(crate)'); S.place(5, 9, 'me([none,none],0,0)');
  S.hold('ArrowRight', () => false, 40);
  assert.equal(S.term(S.at(6, 9)), 'fixed(crate)', 'no potion: the crate does not move');
  S.place(5, 9, 'me([potion,none],0,0)');
  S.tap('u');
  assert.equal(S.term(S.me.site), 'me([none,none],2,0)', 'u drinks the potion: two pushes');
  assert.equal(S.me.meters.get('strength'), 2, 'the strength meter shows them');
  for (const [cx, px, p] of [[7, 6, 1], [8, 7, 0]]) {
    S.hold('ArrowRight', () => S.term(S.at(cx, 9)) === 'fixed(crate)' && S.term(S.me.site).startsWith('me('));
    assert.equal(S.term(S.at(cx, 9)), 'fixed(crate)', `the crate moves to ${cx}`);
    assert.equal(S.term(S.at(px, 9)), `me([none,none],${p},0)`, `the runner follows, ${p} pushes left`);
  }
  S.hold('ArrowRight', () => false, 40);
  assert.equal(S.term(S.at(8, 9)), 'fixed(crate)', 'a third push fails');
  assert.equal(S.me.meters.get('strength'), 0);
  // a fresh potion, then a pipe: the pushes wear off
  S.put(10, 12, 'pipe(v)'); S.put(10, 13, 'pipe(v)');
  S.place(10, 11, 'me([potion,none],0,1)');
  S.tap('u');
  assert.equal(S.term(S.me.site), 'me([none,none],2,1)');
  S.hold('ArrowDown', () => S.term(S.me.site).startsWith('pp('));
  S.ticks(120);
  assert.equal(S.me.site, S.at(10, 14), 'through the pipe and out the far end');
  assert.equal(S.term(S.me.site), 'me([none,none],0,1)', 'with no pushes left');
  assert.equal(S.me.meters.get('strength'), 0, 'and the meter agrees');
  console.log('pipeline: a potion gives two pushes, which wear off in a pipe');
}

// --- (g) flames ---------------------------------------------------------------------------
{
  const S = await setup(11);
  S.arena(); S.place(20, 20, 'me([none,none],0,0)');
  for (let y = 5; y <= 12; y++) S.put(9, y, 'fixed(wall)');
  S.put(4, 9, 'm(0)');
  const flame = () => { const g = S.sim.grid(); for (let i = 0; i < g.length; i++) if (decode(meta.cell_type, g[i]).startsWith('m(')) return [i, decode(meta.cell_type, g[i])]; return null; };
  const track = [];
  let last = '';
  S.ticks(60 * 8, () => { const [i, t] = flame(); const s = `${S.xy(i).join(',')}:${t}`; if (s !== last) { track.push(s); last = s; } });
  const want = ['4,9:m(0)', '5,9:m(0)', '6,9:m(0)', '7,9:m(0)', '8,9:m(0)', '8,9:m(3)', '8,8:m(3)', '8,7:m(3)'];
  assert.deepEqual(track.slice(0, want.length), want, `forward, then left at the wall: ${track.slice(0, 10).join(' ')}`);
  console.log(`pipeline: a flame moves forward and turns left at the wall (${track.length} moves in 8 s)`);
}

// --- (h) death -------------------------------------------------------------------------------
{
  const S = await setup(12);
  S.arena(); S.put(6, 9, 'fixed(spikes)'); S.place(5, 9, 'me([none,none],0,0)');
  S.hold('ArrowRight', () => S.me.removed);
  assert.ok(S.me.removed, 'walking into spikes takes the cursor off the board');
  assert.equal(S.term(S.at(5, 9)), 'fixed(dead)');
  S.ticks(30);
  assert.match(S.me.over?.message || '', /died/, 'and ends the run');
  // a flame that walks into the runner kills it too
  const T = await setup(13);
  T.arena(); T.put(3, 9, 'm(0)'); T.place(6, 9, 'me([none,none],0,0)');
  T.ticks(60 * 4);
  assert.ok(T.me.removed, 'a flame kills the runner it walks into');
  console.log('pipeline: spikes and flames kill');
}

// --- (i) thrown objects ------------------------------------------------------------------------
{
  const S = await setup(14);
  S.arena();
  S.put(8, 9, 'fixed(wall)'); S.place(5, 9, 'me([pickaxe,key(red)],0,0)');
  S.tap('t'); S.ticks(20);
  // a pick-axe fails one time in five: it then lies before the wall, to be
  // picked up and thrown again
  for (let k = 0; k < 20 && S.term(S.at(7, 9)) === 'fixed(obj(pickaxe))'; k++) {
    S.put(7, 9, 'floor'); S.place(5, 9, 'me([pickaxe,key(red)],0,0)'); S.tap('t'); S.ticks(20);
  }
  assert.equal(S.term(S.at(8, 9)), 'floor', 'a thrown pick-axe breaks the wall it lands before');
  assert.equal(S.term(S.at(7, 9)), 'floor', 'and is used up');
  assert.equal(S.term(S.me.site), 'me([key(red),none],0,0)', 'the next object moves up');
  S.tap('t'); S.ticks(20);
  assert.equal(S.term(S.at(8, 9)), 'fixed(obj(key(red)))', 'a key flies its three cells and lands');
  S.put(8, 9, 'floor'); S.put(7, 9, 'pipe(v)'); S.place(5, 9, 'me([wrench,none],0,0)');
  S.tap('t'); S.ticks(20);
  for (let k = 0; k < 20 && S.term(S.at(6, 9)) === 'fixed(obj(wrench))'; k++) {      // a slip: try again
    S.put(6, 9, 'floor'); S.place(5, 9, 'me([wrench,none],0,0)'); S.tap('t'); S.ticks(20);
  }
  assert.equal(S.term(S.at(7, 9)), 'pipe(h)', 'a thrown wrench turns the pipe it lands before');
  S.put(7, 9, 'floor'); S.put(8, 9, 'm(1)'); S.put(8, 10, 'fixed(wall)');
  S.place(5, 9, 'me([water,none],0,0)');
  S.tap('t'); S.ticks(20);
  assert.ok(![...S.sim.grid()].some(c => decode(meta.cell_type, c).startsWith('m(')), 'a thrown bucket puts out the flame');
  assert.equal(S.term(S.at(7, 9)), 'fixed(obj(bucket))', 'and lands empty before it');
  console.log('pipeline: thrown pick-axe, key, wrench and bucket');
}

// --- (j) eye, wire and gate ---------------------------------------------------------------------
{
  const S = await setup(15);
  S.arena();
  // the eye at (10,5) looks at (10,6); the wire runs west along row 5 to
  // (6,5), which points south at the gate (6,6)
  for (let x = 5; x <= 11; x++) S.put(x, 4, 'fixed(wall)');
  S.put(10, 5, 'fixed(eye(2,1,armed))');
  for (let x = 7; x <= 9; x++) S.put(x, 5, 'fixed(wire(2,off))');
  S.put(6, 5, 'fixed(wire(1,off))');
  S.put(5, 5, 'fixed(wall)'); S.put(11, 5, 'fixed(wall)');
  S.place(12, 6, 'me([none,none],0,2)');
  S.hold('ArrowLeft', () => S.me.site === S.at(10, 6));
  S.ticks(60);
  assert.equal(S.term(S.at(6, 6)), 'fixed(bars)', 'the eye saw the runner and the gate shut');
  assert.equal(S.term(S.at(10, 5)), 'fixed(eye(2,0,spent))', 'with its one pulse spent');
  console.log('pipeline: an eye shuts a gate down its wire');
}

// --- (k) gems, and the level ------------------------------------------------------------------------
{
  const S = await setup(16);
  const g = [...S.sim.grid()].map(c => decode(meta.cell_type, c));
  assert.equal(g.filter(t => t === 'fixed(gem)').length, 7, 'the level has seven gems');
  assert.equal(S.term(S.me.site), 'me([none,none],0,3)', 'the runner starts with empty hands');
  S.ticks(600);
  assert.deepEqual(S.game.scriptErrors || [], [], 'no script failed in ten seconds of play');
  assert.ok(!S.me.removed, 'standing still at the start is safe');
  S.arena(); S.put(S.N - 2, S.N - 2, 'floor'); S.put(6, 9, 'fixed(gem)'); S.place(5, 9, 'me([none,none],0,0)');
  S.hold('ArrowRight', () => S.me.site === S.at(6, 9));
  assert.equal(S.me.meters.get('gems'), 1, 'a gem scores');
  S.ticks(30);
  assert.match(S.game.over?.message || '', /Every gem/, 'the last gem finishes the level');
  console.log('pipeline: the level starts with seven gems; the last gem finishes it');
}

// --- (l) a run through the level ------------------------------------------------------------------------
{
  const S = await setup(17), { N, at, term, me } = S;
  // the flame is put out (its rules are checked in (g) and (h))
  for (let i = 0; i < N * N; i++) if (term(i).startsWith('m(')) { S.sim.grid()[i] = code('floor'); S.sim.touch(i); }
  const OFF = [[1, 0], [0, 1], [-1, 0], [0, -1]];
  const here = () => S.xy(me.site);
  // one arrow: held until the runner's cell or state changes
  const arrow = d => {
    const s0 = me.site, t0 = term(me.site);
    S.hold(ARROWS[d], () => me.site !== s0 || term(me.site) !== t0 || me.removed, 60);
  };
  // walk to (x, y) over floor and gems, by a shortest path
  const walkTo = (x, y) => {
    const [x0, y0] = here(), prev = new Map([[at(x0, y0), -1]]), q = [[x0, y0]];
    while (q.length) {
      const [cx, cy] = q.shift();
      if (cx === x && cy === y) break;
      OFF.forEach(([dx, dy], d) => {
        const nx = cx + dx, ny = cy + dy, i = at(nx, ny);
        if (!prev.has(i) && ['floor', 'fixed(gem)'].includes(term(i))) { prev.set(i, [at(cx, cy), d]); q.push([nx, ny]); }
      });
    }
    assert.ok(prev.has(at(x, y)), `a path to ${x},${y}`);
    const ds = [];
    for (let i = at(x, y); prev.get(i) !== -1; i = prev.get(i)[0]) ds.unshift(prev.get(i)[1]);
    for (const d of ds) { arrow(d); assert.ok(!me.removed, 'alive'); }
    assert.deepEqual(here(), [x, y], `walked to ${x},${y}`);
  };
  const face = d => { if (!term(me.site).endsWith(`,${d})`)) arrow(d); };
  walkTo(2, 1); face(1); S.tap('g'); S.tap('u');
  assert.equal(term(me.site), 'me([none,none],2,1)', 'drank the potion');
  walkTo(2, 6); face(1); S.tap('g');
  walkTo(7, 4); face(3);
  for (let k = 0; k < 20 && term(at(7, 3)) !== 'floor'; k++) S.tap('u');     // it fails one time in five
  assert.equal(term(at(7, 3)), 'floor', 'the pick-axe broke the pocket wall');
  walkTo(7, 2); walkTo(7, 4); face(0);
  arrow(0); S.ticks(10); arrow(0); S.ticks(10);
  assert.equal(term(at(10, 4)), 'fixed(crate)', 'two pushes moved the crate into the hall');
  walkTo(11, 4); face(0); S.tap('g');
  assert.equal(term(me.site), 'me([key(red),none],0,0)', 'took the key');
  walkTo(11, 3); walkTo(13, 6); walkTo(16, 2);
  arrow(0);
  assert.deepEqual(here(), [17, 2], 'the key opened the door');
  walkTo(19, 5); walkTo(22, 2); S.ticks(60);
  assert.equal(term(at(18, 2)), 'fixed(bars)', 'the eye shut the gate behind');
  walkTo(20, 6); arrow(1);
  for (let k = 0; k < 600 && !term(me.site).startsWith('me('); k++) S.game.tick();
  assert.deepEqual(here(), [12, 16], 'the pipe let the runner out in the chamber');
  walkTo(13, 16);
  assert.equal(S.game.over, null, 'one gem left');
  // back up the pipe, then down again with the wrench, for the last gem
  walkTo(12, 16); arrow(3);
  for (let k = 0; k < 600 && !term(me.site).startsWith('me('); k++) S.game.tick();
  assert.deepEqual(here(), [4, 8], 'the pipe from the chamber leads up into the start room');
  arrow(1);
  assert.deepEqual(here(), [4, 8], 'its top segment lies the wrong way to walk into');
  walkTo(2, 3); face(1); S.tap('g');
  walkTo(4, 8); face(1);
  for (let k = 0; k < 20 && term(at(4, 9)) !== 'pipe(v)'; k++) S.tap('u');   // it slips one time in ten
  assert.equal(term(at(4, 9)), 'pipe(v)', 'the wrench turned it');
  arrow(1);
  for (let k = 0; k < 600 && !term(me.site).startsWith('me('); k++) S.game.tick();
  assert.deepEqual(here(), [12, 16], 'and the pipe leads down to the chamber');
  walkTo(11, 17); S.ticks(30);
  assert.equal(me.meters.get('gems'), 7, 'seven gems collected');
  assert.match(S.game.over?.message || '', /Every gem/, 'and the level is won');
  console.log('pipeline: a scripted run collects all seven gems and wins the level');
}

// --- (m) matches and fire -----------------------------------------------------------------------------
{
  const S = await setup(18);
  S.arena();
  for (let y = 1; y < S.N - 1; y++) S.put(8, y, 'fixed(wood)');            // a wooden wall across the arena
  S.place(7, 9, 'me([match,match],0,0)');
  let uses = 0;
  while (uses < 10 && S.term(S.at(8, 9)) === 'fixed(wood)') { S.tap('u'); uses++; }
  assert.equal(S.term(S.at(8, 9)), 'fixed(fire(wood))', `a match lit the wooden wall (${uses} matches)`);
  assert.ok(S.term(S.me.site).startsWith('me(['), 'the match is used up');
  S.place(5, 9, 'me([none,none],0,0)');
  S.ticks(60 * 12);
  for (let y = 1; y < S.N - 1; y++) assert.equal(S.term(S.at(8, y)), 'floor', `the fire spread along the wall and burned out (${y}: ${Array.from({length: S.N}, (_, k) => S.term(S.at(8, k))).join(' ')})`);
  S.hold('ArrowRight', () => S.me.site === S.at(9, 9));
  assert.equal(S.me.site, S.at(9, 9), `the way through is open (${S.xy(S.me.site)} ${S.term(S.me.site)} ${S.me.removed})`);
  // fire kills the runner who walks in, and lights crates and barrels
  const T = await setup(19);
  T.arena(); T.put(7, 9, 'fixed(fire(wood))'); T.put(7, 10, 'fixed(crate)'); T.put(7, 11, 'fixed(barrel)'); T.put(7, 12, 'fixed(block)');
  T.place(6, 9, 'me([none,none],0,0)');
  T.hold('ArrowRight', () => T.me.removed);
  assert.ok(T.me.removed, 'walking into a fire kills');
  let lit = new Set();
  T.ticks(60 * 6, () => { for (const y of [10, 11, 12]) if (T.term(T.at(7, y)).startsWith('fixed(fire(')) lit.add(y); });
  assert.ok(lit.has(10) && lit.has(11) && !lit.has(12), `a crate and a barrel caught fire, a stone block did not (${[...lit]})`);
  assert.equal(T.term(T.at(7, 12)), 'fixed(block)');
  // a match on bare floor starts a flame, which a puddle puts out
  const U = await setup(20);
  U.arena(); U.place(5, 9, 'me([match,none],0,0)'); U.put(9, 9, 'puddle');
  for (let k = 0; k < 10 && !U.term(U.at(6, 9)).startsWith('m(') && U.term(U.me.site) !== 'me([none,none],0,0)'; k++) U.tap('u');
  if (U.term(U.me.site) === 'me([none,none],0,0)' && !U.term(U.at(6, 9)).startsWith('m(')) { U.place(5, 9, 'me([match,none],0,0)'); U.tap('u'); }
  const flames = () => [...U.sim.grid()].filter(c => decode(meta.cell_type, c).startsWith('m(')).length;
  assert.equal(flames(), 1, 'a match on floor starts a flame');
  U.ticks(60 * 4);
  assert.equal(flames(), 0, 'the flame went out in the puddle');
  assert.equal(U.term(U.at(9, 9)), 'floor', 'soaking it up');
  console.log(`pipeline: a match lights a wooden wall, which burns through; crates and barrels burn, blocks do not; puddles put out flames`);
}

// --- (n) buckets, puddles and drains ----------------------------------------------------------------------
{
  const S = await setup(21);
  S.arena(); S.put(6, 9, 'fixed(fire(crate))'); S.place(5, 9, 'me([water,potion],0,0)');
  S.tap('u');
  assert.equal(S.term(S.at(6, 9)), 'fixed(crate)', 'a full bucket puts out the fire, leaving the crate');
  assert.equal(S.term(S.me.site), 'me([bucket,potion],0,0)', 'and is empty, not used up');
  S.tap('u');
  assert.equal(S.term(S.me.site), 'me([bucket,potion],0,0)', 'an empty bucket does nothing to a crate');
  S.put(6, 9, 'puddle'); S.tap('u');
  assert.equal(S.term(S.me.site), 'me([water,potion],0,0)', 'it fills from a puddle');
  assert.equal(S.term(S.at(6, 9)), 'floor', 'which is gone');
  S.put(6, 9, 'm(1)'); S.put(6, 10, 'fixed(wall)'); S.tap('u');
  assert.equal(S.term(S.at(6, 9)), 'floor', 'a full bucket puts out a flame');
  S.put(6, 9, 'fixed(drain)'); S.tap('u');
  assert.equal(S.term(S.me.site), 'me([water,potion],0,0)', 'and fills again at a drain');
  assert.equal(S.term(S.at(6, 9)), 'fixed(drain)');
  // a drain puts puddles down next to it and soaks them up: about half the
  // time a floor neighbor holds one (fill and soak at 0.1 a second each)
  const T = await setup(22);
  T.arena(); T.place(2, 2, 'me([none,none],0,0)');
  T.put(10, 10, 'fixed(drain)');
  const nb = [[11, 10], [9, 10], [10, 11], [10, 9]];
  let wet = 0, n = 0, changes = 0, last = nb.map(() => 'floor');
  T.ticks(60 * 300, () => { nb.forEach(([x, y], k) => { const t = T.term(T.at(x, y)); if (t === 'puddle') wet++; if (t !== last[k]) changes++; last[k] = t; }); n += 4; });
  assert.ok(Math.abs(wet / n - 0.5) < 0.12, `puddles ${(100 * wet / n).toFixed(0)}% of the time next to a drain`);
  assert.ok(changes > 40, `water comes and goes (${changes} changes in five minutes)`);
  console.log(`pipeline: buckets put out fire and fill at puddles and drains; puddles ${(100 * wet / n).toFixed(0)}% of the time next to a drain`);
}

// --- (o) impulses through pushable objects ------------------------------------------------------------------
// imp(K, 0) at (6,9) meets object J at (7,9), with floor beyond at (8,9): J
// moves on with p = min(1, 2 m1 / (m1 + m2)) (1 - mu), masses barrel 1,
// crate 2, block 4, mu = 0.1
{
  const S = await setup(23);
  S.arena(); S.place(2, 2, 'me([none,none],0,0)');
  const mass = { barrel: 1, crate: 2, block: 4 };
  const report = [];
  for (const [k, j] of [['crate', 'barrel'], ['barrel', 'block'], ['crate', 'crate'], ['block', 'barrel']]) {
    const p = Math.min(1, 2 * mass[k] / (mass[k] + mass[j])) * 0.9, trials = 400;
    let moved = 0;
    for (let t = 0; t < trials; t++) {
      S.put(6, 9, `imp(${k},0)`); S.put(7, 9, `fixed(${j})`); S.put(8, 9, 'floor');
      S.ticks(40);
      assert.equal(S.term(S.at(6, 9)), `fixed(${k})`, 'the pushed object stays where it was');
      if (S.term(S.at(8, 9)) === `fixed(${j})`) moved++;
      else assert.equal(S.term(S.at(7, 9)), `fixed(${j})`, `or the impulse fizzled (${S.term(S.at(7, 9))} ${S.term(S.at(8, 9))})`);
    }
    const f = moved / trials, sd = Math.sqrt(p * (1 - p) / trials);
    assert.ok(Math.abs(f - p) < 4 * sd, `${k} to ${j}: passed ${f.toFixed(3)}, p = ${p.toFixed(3)}`);
    report.push(`${k} to ${j} ${f.toFixed(2)} (p ${p.toFixed(2)})`);
  }
  // pushed by the runner: a crate's impulse moves the barrel beyond it, and
  // the runner, who did not move, keeps its pushes
  S.place(5, 12, 'me([none,none],2,0)'); S.put(6, 12, 'fixed(crate)'); S.put(7, 12, 'fixed(barrel)');
  for (let k = 0; k < 10 && S.term(S.at(8, 12)) !== 'fixed(barrel)'; k++) { S.hold('ArrowRight', () => false, 12); S.ticks(10); }
  assert.equal(S.term(S.at(8, 12)), 'fixed(barrel)', 'the barrel moved on');
  assert.equal(S.term(S.at(6, 12)), 'fixed(crate)', 'the crate stayed');
  assert.equal(S.term(S.me.site), 'me([none,none],2,0)', 'and so did the runner, with its pushes');
  console.log(`pipeline: impulses pass between pushables: ${report.join(', ')}`);
}

// --- (p) unreliable objects ----------------------------------------------------------------------------------
{
  const S = await setup(24);
  S.arena();
  const trials = 300, rate = {};
  // a pick-axe fails 2 times in 10 and is kept; the runner fumbles for a moment
  let fails = 0, fumbled = 0;
  for (let t = 0; t < trials; t++) {
    S.put(6, 9, 'fixed(wall)'); S.place(5, 9, 'me([pickaxe,none],0,0)');
    S.game.keyDown('u', S.id); S.game.tick(); S.game.keyUp('u', S.id);
    let saw = false; for (let k = 0; k < 40; k++) { S.game.tick(); if (S.term(S.me.site).startsWith('fumble(')) saw = true; }
    if (S.term(S.at(6, 9)) === 'fixed(wall)') { fails++; assert.equal(S.term(S.me.site), 'me([pickaxe,none],0,0)', `a failed pick-axe is kept (${t} ${S.term(S.me.site)} ${S.xy(S.me.site)})`); if (saw) fumbled++; }
    else assert.equal(S.term(S.me.site), 'me([none,none],0,0)', 'a pick-axe that works is used up');
  }
  rate.pickaxe = fails / trials;
  assert.ok(Math.abs(rate.pickaxe - 0.2) < 4 * Math.sqrt(0.16 / trials), `pick-axe failed ${rate.pickaxe}`);
  assert.ok(fumbled > fails / 4, `failures fumble (${fumbled} of ${fails} seen between ticks)`);
  // a wrench slips 1 time in 10 and is kept
  fails = 0;
  for (let t = 0; t < trials; t++) {
    S.put(6, 9, 'pipe(h)'); S.place(5, 9, 'me([wrench,none],0,0)'); S.tap('u');
    if (S.term(S.at(6, 9)) === 'pipe(h)') { fails++; assert.equal(S.term(S.me.site), 'me([wrench,none],0,0)', 'a slipped wrench is kept'); }
  }
  rate.wrench = fails / trials;
  assert.ok(Math.abs(rate.wrench - 0.1) < 4 * Math.sqrt(0.09 / trials), `wrench slipped ${rate.wrench}`);
  // a match fails 3 times in 10 and is used up all the same
  fails = 0;
  for (let t = 0; t < trials; t++) {
    S.put(6, 9, 'fixed(wood)'); S.place(5, 9, 'me([match,none],0,0)'); S.tap('u');
    assert.equal(S.term(S.me.site), 'me([none,none],0,0)', 'a match is used up either way');
    if (S.term(S.at(6, 9)) === 'fixed(wood)') fails++;
  }
  rate.match = fails / trials;
  assert.ok(Math.abs(rate.match - 0.3) < 4 * Math.sqrt(0.21 / trials), `match failed ${rate.match}`);
  console.log(`pipeline: uses fail at their odds: pick-axe ${rate.pickaxe.toFixed(2)} (0.2), wrench ${rate.wrench.toFixed(2)} (0.1), match ${rate.match.toFixed(2)} (0.3)`);
}

console.log(`pipeline: all checks passed (${((performance.now() - t0) / 1000).toFixed(1)} s)`);
