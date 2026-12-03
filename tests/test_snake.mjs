// Snake (models/games/snake.pl): a chain of cells joined by local pointers,
// the head stepping on a clock, the tail contracting on a clock of the same
// mean, apples swallowed as a bolus that travels to the tail.
//   (a) the first arrow hatches the egg into a tail (two meals to digest)
//       and a head beside it, with the cursor on the head; the snake grows
//       to four cells;
//   (b) the head steps along its heading at 8 a second with no key held, a
//       side arrow turns it, the arrow behind it is ignored;
//   (c) after every tick of every run here the chain is whole: one tail and
//       one head, every body cell's pointer leads to a body cell or the
//       head, and following the pointers from the tail visits every segment
//       once and ends at the head;
//   (d) an apple put in front of the head is eaten (score 1), the cell left
//       behind holds the bolus, the bolus moves only toward the tail, the
//       tail takes it and digests it for one beat, and over the same span
//       the snake ends one cell longer than snakes that ate nothing
//       (head steps less tail contractions, averaged over seeds);
//   (e) running into the wall, or into the body, turns the head into a
//       skull, takes the cursor off the board and ends the run; the tail
//       then contracts up to the skull;
//   (f) the length drift: a snake looping a rectangle for a minute, with
//       apples cleared, stays between 2 and 9 cells (it starts at 4); the
//       range is reported;
//   (g) ticks time-boxed to tiny real-time budgets, so that each runs in
//       many pieces (Game.tickWithin, as the viewer runs them), give the
//       same game as whole ticks.
// tests/test_snake.mjs OUT_SNAKE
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
rdc.play.load('models/games/snake.pl', fs.readFileSync(path.join(root, 'models/games/snake.pl'), 'utf8'));

const codes = new Map();               // state text -> its smallest code
for (let c = 0n; c < 256n; c++) {
  try { const t = decode(meta.cell_type, c); if (!t.includes('?') && !codes.has(t)) codes.set(t, c); } catch {}
}
const code = t => { if (!codes.has(t)) throw new Error('no state ' + t); return codes.get(t); };
const KEYS = ['ArrowRight', 'ArrowDown', 'ArrowLeft', 'ArrowUp'];      // directions 0..3
const OFF = [[1, 0], [0, 1], [-1, 0], [0, -1]];
const SPAWN = [9, 10];

// --- the chain ------------------------------------------------------------

// The snake on the board: its segments from tail to head, found by following
// the pointers, with every check of (c). Returns { cells, head, heading,
// tail, meals, fed } (fed: the indices along the chain, from the tail, of
// the body cells holding a bolus), or null when the head is gone (a skull).
function chain(sim, N, label) {
  const g = sim.grid(), ts = [...g].map(c => decode(meta.cell_type, c));
  const tails = [], heads = [], bodies = new Set();
  ts.forEach((t, i) => { if (t.startsWith('tail(')) tails.push(i); else if (t.startsWith('head(')) heads.push(i); else if (t.startsWith('body(')) bodies.add(i); });
  const ptr = t => +/\((\d)/.exec(t)[1];
  const next = i => { const [dx, dy] = OFF[ptr(ts[i])]; return ((Math.floor(i / N) + dy + N) % N) * N + (i % N + dx + N) % N; };
  if (heads.length === 0) return null;
  assert.equal(heads.length, 1, `${label}: one head`);
  assert.equal(tails.length, 1, `${label}: one tail`);
  for (const i of bodies) assert.match(ts[next(i)], /^(body|head)\(/, `${label}: the body cell at ${i} points to a segment`);
  const cells = [tails[0]], seen = new Set(cells), fed = [];
  for (let i = tails[0]; !ts[i].startsWith('head(');) {
    i = next(i);
    assert.match(ts[i], /^(body|head)\(/, `${label}: the pointers from the tail lead along segments`);
    assert.ok(!seen.has(i), `${label}: the pointers from the tail do not loop`);
    seen.add(i); cells.push(i);
    if (ts[i] === `body(${ptr(ts[i])},fed)`) fed.push(cells.length - 1);
  }
  assert.equal(cells[cells.length - 1], heads[0], `${label}: the pointers from the tail end at the head`);
  assert.equal(cells.length, bodies.size + 2, `${label}: and pass every body cell`);
  return { cells, head: heads[0], heading: ptr(ts[heads[0]]), tail: tails[0], meals: +/,(\d)\)/.exec(ts[tails[0]])[1], fed, ts };
}

// boxed: each tick time-boxed (Game.tickWithin) to deadlines already
// passed, as the viewer cuts ticks across frames; S.parts counts the pieces
async function setup(seed, boxed = false) {
  const sim = await instantiate(wasm, meta);
  const game = new Game(sim, meta, null, rdc.play);
  const N = game.levelSize(); sim.configure(N, N); sim.seed(seed); game.seed = seed; game.start();
  assert.deepEqual(game.scriptErrors || [], [], 'no script failed');
  const id = game.join('snake'); game.tick();
  const me = game.terminal(id);
  const term = i => decode(meta.cell_type, sim.grid()[i]);
  const at = (x, y) => y * N + x;
  const put = (i, t) => { sim.grid()[i] = code(t); sim.touch(i); };
  let apple = -1;                          // the one apple a test allows
  const clearApples = () => { for (let i = 0; i < N * N; i++) if (i !== apple && term(i) === 'apple') put(i, 'empty'); };
  let ticks = 0, snake = null, parts = 0;
  // one tick, then the chain checks; held: the arrow to hold (or none)
  const tick = (held = null) => {
    clearApples();
    for (const k of KEYS) if (k !== held) game.keyUp(k, id);
    if (held) game.keyDown(held, id);
    if (!boxed) game.tick();
    else while (!game.tickWithin(performance.now())) parts++;
    ticks++;
    snake = chain(sim, N, `seed ${seed} tick ${ticks}`);
    return snake;
  };
  // the right arrow held until the egg hatches
  const hatch = () => { for (let k = 0; k < 30 && !snake; k++) tick('ArrowRight'); assert.ok(snake, 'hatched'); return snake; };
  return { sim, game, N, id, me, term, at, put, tick, hatch, setApple: i => { apple = i; }, get snake() { return snake; }, get parts() { return parts; } };
}

// steering round the rectangle x, y in [3, 16]: the arrow to hold, or null
function loopKey(s, N) {
  const x = s.head % N, y = Math.floor(s.head / N), h = s.heading;
  const want = h === 0 && x >= 16 ? 1 : h === 1 && y >= 16 ? 2 : h === 2 && x <= 3 ? 3 : h === 3 && y <= 3 ? 0 : h;
  return want === h ? null : KEYS[want];
}

// the head in the middle of a side of the rectangle, with room ahead
const midSide = (s, N) => { const c = s.heading % 2 === 0 ? s.head % N : Math.floor(s.head / N); return c >= 6 && c <= 12; };

const t0 = performance.now();

// --- (a) hatching, (b) stepping and turning ---------------------------------
{
  const S = await setup(1), { me, term, at, N } = S;
  assert.equal(me.site, at(...SPAWN), 'the cursor starts on the spawn cell');
  assert.equal(term(me.site), 'egg', 'on an egg');
  for (let k = 0; k < 30; k++) S.tick();
  assert.equal(term(at(...SPAWN)), 'egg', 'the egg waits for an arrow');
  // (hatching is exponential at 20 a second from the press: within 30 ticks
  // but for 5e-5 of runs; with latest-held keys the egg, whose bound with
  // no key is 0, is rescheduled at the press, and seed 1 now waits 8 ticks)
  let s = S.tick('ArrowRight');
  for (let k = 0; k < 29 && !s; k++) s = S.tick('ArrowRight');
  assert.ok(s, 'the right arrow hatches the egg');
  assert.equal(s.tail, at(...SPAWN), 'into a tail on the egg\'s cell');
  assert.equal(s.cells[1], at(SPAWN[0] + 1, SPAWN[1]), 'and a head beside it');
  assert.ok(s.meals >= 1, 'the tail has meals to digest');
  // (b) the arrow behind the head (left, heading right) is ignored
  const steps = [];
  let last = me.site;
  for (let k = 0; k < 30; k++) {
    s = S.tick('ArrowLeft');
    if (me.site !== last) { steps.push(me.site); last = me.site; }
  }
  assert.equal(s.heading, 0, 'holding the arrow behind: still heading right');
  assert.equal(s.head, me.site, 'the cursor is on the head');
  assert.ok(steps.every((i, k) => i === (k ? steps[k - 1] : at(SPAWN[0] + 1, SPAWN[1])) + 1), 'each step one cell to the right');
  assert.ok(steps.length >= 3 && steps.length <= 5, `${steps.length} steps in half a second (8 a second)`);
  // (the head's and the tail's beats agree to 3%, so half a second after
  // hatching the last beat may have stepped the head and not yet the tail:
  // five cells for a moment, four once the tail's beat comes; with
  // latest-held keys seed 1 ends the half second in that moment)
  assert.ok(s.cells.length === 4 || s.cells.length === 5, 'the tail digested its two meals: four cells, or five for a moment');
  for (let k = 0; k < 6 && S.snake.cells.length !== 4; k++) S.tick('ArrowLeft');
  assert.equal(S.snake.cells.length, 4, 'the tail digested its two meals: four cells');
  s = S.snake;
  // a side arrow turns the head on its next beat
  const x0 = me.site % N;
  for (let k = 0; k < 12 && S.snake.heading !== 1; k++) S.tick('ArrowDown');
  assert.equal(S.snake.heading, 1, 'the down arrow turned the head down');
  assert.equal(me.site % N, x0, 'on the next beat, with no step forward first');
  // stepping on with no key held: 8 steps a second along the loop
  let n = 0; last = me.site;
  for (let k = 0; k < 600; k++) { S.tick(loopKey(S.snake, N)); if (me.site !== last) { n++; last = me.site; } }
  assert.ok(n >= 76 && n <= 84, `${n} steps in ten seconds`);
  assert.ok(!me.removed, 'alive after ten seconds round the loop');
  console.log(`snake: hatched; ${n} steps in ten seconds; turning and ignoring the arrow behind work`);
}

// --- (d) eating: the bolus travels to the tail and the snake grows by one ----
// Each run hatches a snake, loops for three seconds, then (in the fed runs)
// puts an apple in front of the head, and loops for five more seconds. The
// growth over those five seconds is head steps less tail contractions.
async function feedRun(seed, feed) {
  const S = await setup(seed), { me, term, N, game } = S;
  S.hatch();
  for (let k = 0; k < 180 || !midSide(S.snake, N); k++) S.tick(loopKey(S.snake, N));
  let s = S.snake, len0 = s.cells.length;
  let headSteps = 0, tailMoves = 0, lastHead = s.head, lastTail = s.tail;
  let ate = false, sawDigest = false, bolusPath = [];
  if (feed) {
    // the cell two ahead, so the apple is there before the next beat
    const [dx, dy] = OFF[s.heading], ahead = s.head + 2 * (dy * N + dx);
    assert.equal(term(ahead), 'empty', `seed ${seed}: room for an apple ahead`);
    S.setApple(ahead); S.put(ahead, 'apple');
  }
  for (let k = 0; k < 300; k++) {
    const before = s;
    s = S.tick(loopKey(s, N));
    if (s.head !== lastHead) { headSteps++; lastHead = s.head; }
    if (s.tail !== lastTail) { tailMoves++; lastTail = s.tail; }
    if (feed && !ate && me.meters.get('apples') === 1) {
      ate = true;
      assert.equal(s.fed.length, 1, `seed ${seed}: one bolus after eating`);
      // (the bolus moves on at 6 a second, so in the rest of the tick in
      // which the head ate, up to 1/60 s, it has taken a step about 5% of
      // the time)
      assert.ok(s.fed[0] === s.cells.length - 2 || s.fed[0] === s.cells.length - 3, `seed ${seed}: the bolus is in the cell just behind the head, or one further`);
    }
    if (ate && s.fed.length) {
      const fromHead = s.cells.length - 1 - s.fed[0];
      if (bolusPath.length) assert.ok(fromHead >= bolusPath[bolusPath.length - 1], `seed ${seed}: the bolus moves only toward the tail`);
      bolusPath.push(fromHead);
    }
    if (ate && s.meals === 1) sawDigest = true;
    if (ate && before.meals === 1 && s.meals === 0) assert.equal(s.tail, before.tail, `seed ${seed}: the tail stays put while it digests`);
  }
  if (feed) {
    assert.ok(ate, `seed ${seed}: the apple was eaten`);
    assert.equal(me.meters.get('apples'), 1, `seed ${seed}: one apple scored`);
    assert.ok(sawDigest, `seed ${seed}: the tail took the bolus`);
    assert.equal(s.fed.length, 0, `seed ${seed}: and digested it`);
  }
  assert.equal(s.cells.length, len0 + headSteps - tailMoves, `seed ${seed}: length = start + head steps - tail contractions`);
  assert.ok(!me.removed, `seed ${seed}: still alive`);
  return headSteps - tailMoves;
}
{
  const fed = [], plain = [];
  for (let seed = 1; seed <= 12; seed++) { fed.push(await feedRun(seed, true)); plain.push(await feedRun(100 + seed, false)); }
  const mean = a => a.reduce((x, y) => x + y, 0) / a.length;
  const diff = mean(fed) - mean(plain);
  console.log(`snake: growth over five seconds: fed ${fed.join(' ')}, unfed ${plain.join(' ')}; difference of means ${diff.toFixed(2)}`);
  assert.ok(diff > 0.6 && diff < 1.4, `an apple grows the snake by one (difference ${diff.toFixed(2)})`);
  // (the window opens just after a head step, before the tail's matching
  // contraction, so a snake that ate nothing averages about half a cell
  // shorter at the end: the comparison is between the two kinds of run)
  assert.ok(fed.every(g => g >= -1 && g <= 2), 'a fed snake changes by -1 to 2 in five seconds');
  assert.ok(plain.every(g => g >= -2 && g <= 1), 'an unfed one by -2 to 1');
}

// --- (e) collisions -----------------------------------------------------------
{
  // into the wall: hatch to the right and keep going
  const S = await setup(2), { me, term, N, game, at } = S;
  S.hatch();
  for (let k = 0; k < 240 && !me.removed; k++) S.tick();
  assert.ok(me.removed, 'running into the wall takes the cursor off the board');
  assert.equal(term(at(18, SPAWN[1])), 'dead', 'the head is a skull beside the wall');
  for (let k = 0; k < 30; k++) game.tick();
  assert.match(me.over?.message || '', /ran into/, 'and the run is over');
  // the tail contracts up to the skull
  for (let k = 0; k < 120; k++) game.tick();
  const ts = [...S.sim.grid()].map(c => decode(meta.cell_type, c));
  assert.equal(ts.filter(t => t.startsWith('body(')).length, 0, 'the tail contracts up to the skull');
  assert.equal(ts.filter(t => t.startsWith('tail(')).length, 1);
  console.log('snake: a wall ends the run, and the tail withers to the skull');
}
{
  // into the body: grow by two apples, then turn down, left and up
  const S = await setup(3), { me, term, N, game } = S;
  S.hatch();
  for (let k = 0; k < 60; k++) S.tick(loopKey(S.snake, N));
  const ahead = () => { const s = S.snake, [dx, dy] = OFF[s.heading]; return s.head + 2 * (dy * N + dx); };
  for (let a = 0; a < 2; a++) {
    for (let k = 0; k < 120 && !(midSide(S.snake, N) && term(ahead()) === 'empty'); k++) S.tick(loopKey(S.snake, N));
    S.setApple(ahead()); S.put(ahead(), 'apple');
    for (let k = 0; k < 120; k++) S.tick(loopKey(S.snake, N));
  }
  assert.equal(me.meters.get('apples'), 2, 'ate two apples before turning');
  // head into open space heading right or left, away from the walls
  for (let k = 0; k < 600; k++) {
    const s = S.snake, x = s.head % N, y = Math.floor(s.head / N);
    if (s.heading === 0 && x >= 6 && x <= 8 && y >= 3 && y <= 8) break;
    S.tick(loopKey(s, N));
  }
  assert.equal(S.snake.heading, 0);
  const len = S.snake.cells.length;
  assert.ok(len >= 5, `long enough to bite itself (${len} cells)`);
  for (const d of [1, 2, 3]) {
    for (let k = 0; k < 12 && S.snake && S.snake.heading !== d; k++) S.tick(KEYS[d]);
    if (S.snake) assert.equal(S.snake.heading, d, `turned to ${d}`);
  }
  for (let k = 0; k < 12 && !me.removed; k++) S.tick();
  assert.ok(me.removed, 'running into the body takes the cursor off the board');
  const ts = [...S.sim.grid()].map(c => decode(meta.cell_type, c));
  assert.equal(ts.filter(t => t === 'dead').length, 1, 'the head is a skull');
  for (let k = 0; k < 30; k++) game.tick();
  assert.match(me.over?.message || '', /ran into/, 'and the run is over');
  console.log(`snake: a ${len}-cell snake that turns back on itself dies`);
}

// --- (f) length drift: a minute round the loop, apples cleared ----------------
{
  const ranges = [];
  for (const seed of [1, 2, 3, 4, 5, 6]) {
    const S = await setup(seed), { me, N } = S;
    S.hatch();
    for (let k = 0; k < 120; k++) S.tick(loopKey(S.snake, N));
    let lo = Infinity, hi = 0;
    for (let k = 0; k < 3600; k++) {
      const s = S.tick(loopKey(S.snake, N));
      lo = Math.min(lo, s.cells.length); hi = Math.max(hi, s.cells.length);
    }
    assert.ok(!me.removed, `seed ${seed}: alive after a minute`);
    assert.ok(lo >= 2 && hi <= 9, `seed ${seed}: length between ${lo} and ${hi}`);
    ranges.push(`${lo}-${hi}`);
  }
  console.log(`snake: length over a minute (starting at 4), by seed: ${ranges.join(', ')}`);
}

// --- (g) time-boxed ticks: the same game ---------------------------------------
{
  const run = async boxed => {
    const S = await setup(7, boxed), { N } = S;
    S.hatch();
    for (let k = 0; k < 240; k++) S.tick(loopKey(S.snake, N));
    return { grid: Array.from(S.sim.grid(), String).join(','), t: S.sim.time(), parts: S.parts, cells: S.snake.cells.length };
  };
  const whole = await run(false), boxed = await run(true);
  assert.ok(boxed.parts > 50, `the boxed ticks ran in pieces (${boxed.parts} extra)`);
  assert.equal(boxed.t, whole.t, 'the same time');
  assert.equal(boxed.grid, whole.grid, 'the same board');
  console.log(`snake: time-boxed ticks (${boxed.parts} pieces beyond one a tick) give the same board as whole ticks`);
}

const secs = (performance.now() - t0) / 1000;
console.log(`snake: all checks passed (${secs.toFixed(1)} s)`);
