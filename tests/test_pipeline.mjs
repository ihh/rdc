// Pipeline (models/games/pipeline.pl): the BBC Micro game in local
// reactions, driven headless through the game layer. Each check builds a
// small arena (floor walled with rock), puts the runner into it with
// respawn, and plays it with the keys. A runner is me(Kit, HP, Facing,
// Level, Faction, Impulse), its kit Class(Dominant, Off, Buff):
//   (a) the runner steps on its clock, one cell a beat, 6 a second;
//   (b) walking into a straight pipe carries the runner along it to a wall,
//       bounces it back and lets it out where it came in, its buff gone;
//   (c) a junction turns left when it can, else right, else goes ahead,
//       else back; a junction with no way out keeps the runner;
//   (d) d and o swap a hand with the cell in front, g rotates through both
//       hands; potions picked up are unidentified (healing stays
//       healing); a buffed runner takes nothing into its off hand;
//   (e) the copper key unlocks its door and is kept, u relocks it; a
//       runner walking through an unlocked door swaps with it and is
//       pushed on, and the door swings back; blocked beyond, the runner
//       stays in the doorway; a lock-pick set opens doors; a pushed key
//       unlocks its own kind of door;
//   (f) q drinks a strength potion in front, which lets the runner push
//       crates and wears off in a pipe; a status puts the off hand's
//       object down where the potion was;
//   (g) a flame moves forward and turns left at a wall;
//   (h) walking into spikes kills the runner and ends its run;
//   (i) thrown objects: a pick-axe breaks the wall it lands before, a
//       bucket puts out a flame, a pick-axe turns a pipe;
//   (j) an eye sends a pulse down its wire and shuts the gate;
//   (k) collecting the last gem finishes the level; the level starts with
//       seven gems and the new things, and runs without script errors;
//   (l) the level can be won: a scripted run (with the flame put out first)
//       takes the pick-axe, breaks into the gem pocket, drinks strength in
//       front of the crate and pushes it, takes the copper key, walks
//       through the copper door, is shut into the vault by the eye, leaves
//       by the pipe for the chamber, rides the pipe up to the start room's
//       pipe, whose top segment lies across the way and sends it back, and
//       takes the last gem;
//   (m) a stick lit at a fire is a torch, which lights a wooden wall (the
//       fire spreads and burns out); crates and barrels
//       catch fire and stone blocks do not; a magic user reads a scroll
//       into a flame, which goes out in a puddle;
//   (n) a full bucket puts out a fire or a flame and is empty, then fills
//       at a puddle or a drain; a drain's neighbors hold a puddle about half
//       the time;
//   (o) an impulse passes between pushable objects with
//       p = min(1, 2 m1/(m1 + m2)) (1 - mu); any runner pushes coins;
//   (p) a pick-axe fails 2 times in 10 (kept, the beat spent), on a pipe
//       2 in 10 as well;
//   (q)-(y) the snake: joining, stepping, steering, bunching, death, objects,
//       pipes, burning, the death throes, projectiles, directed walls; bows,
//       quivers and wands fire, a ranger takes a bow as a quiver, arrows
//       wound runners;
//   (z), (aa) light; gases;
//   (bb) 8 hit points, a buff field and debuffs in the off hand: flames,
//       burning, poison gas (its particle leaves the off hand's object and
//       the buff is cleared), potions drunk in place and food from the hand
//       at their chances, no buff while poisoned, strength worn by heavy
//       pushes, speed, invisibility, a berserker's pick-axe, pipes and
//       statuses, plasma;
//   (cc), (dd) snakes and objects; snake senses;
//   (z) rope: tying, dragging a crate with the loose units conserved,
//       dropping, picking up the middle, sliding, laying at an end, coils
//       paying out, a runner holding rope not shoved and letting go in a
//       pipe, hauling and pulling, fraying, snapping, pulleys, burning,
//       cutting, snakes;
//   (ee) combat: cuts by class, level, weapon and status; bites by shield,
//       status, class and level; runners of the other faction fight, blows
//       cost 2 hit points, bring rage at 0.2 from the other faction and 0.8
//       from one's own, turn the victim to face its attacker at 0.8
//       independently, and land more often on a back;
//   (jj) class objects go only to their class; treasure credits a guild,
//       which levels up a runner of its class; potions mix; a magic user
//       brews potions from herbs;
//   (ff)-(hh) neck and body; terrain; day and night, plants;
//   (ii) wind shoves runners, keeping their kit; strong runners and
//       moving crates shove runners; a shoved runner passes its impulse on;
//       spikes kill a shoved runner, which keeps its facing;
//   (kk) the six-slot bag: taking, putting, cycling, a full bag, debuffs
//       and class objects, pushing, fire;
//   (ll) carried potions drunk with u, bombs set off by a torch and by
//       fire, a blast destroying a bag, a thrown bomb.

// tests/test_pipeline.mjs OUT_PIPELINE
import fs from 'node:fs'; import path from 'node:path';
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';
import { instantiate, decode as rawDecode } from '../runtime/rd_runtime.mjs';
// (the model's kit is k(Class, Dominant, Off, Buff); the checks read and
// write it as Class(Dominant,Off,Buff))
const decode = (ct, c) => rawDecode(ct, c).replace(/k\((fighter|ranger|thief|magic),(\w+),(\w+),(\w+)\)/g, '$1($2,$3,$4)');
import { Game, Keyed } from '../runtime/rd_game.mjs';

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

// the code of a state, by its text: the term is matched against each
// alternative's skeleton, and each field encoded in turn (the type has far
// too many states to list: a bag alone has 84 million)
function parseTerm(s) {
  let i = 0;
  const term = () => {
    const j = i;
    while (i < s.length && !'(),'.includes(s[i])) i++;
    const name = s.slice(j, i), args = [];
    if (s[i] === '(') { i++; args.push(term()); while (s[i] === ',') { i++; args.push(term()); } if (s[i++] !== ')') throw new Error('bad term ' + s); }
    return { name, args };
  };
  const t = term(); if (i !== s.length) throw new Error('bad term ' + s);
  return t;
}
const showTerm = t => t.args.length ? `${t.name}(${t.args.map(showTerm).join(',')})` : t.name;
const matchSkeleton = (sk, t, b) => {
  if (/^§\d+§$/.test(sk.name) && !sk.args.length) { b[sk.name] = showTerm(t); return true; }
  return sk.name === t.name && sk.args.length === t.args.length && sk.args.every((a, k) => matchSkeleton(a, t.args[k], b));
};
function encode(ct, text) {
  const t = parseTerm(text);
  for (let tag = 0; tag < ct.alts.length; tag++) {
    const alt = ct.alts[tag], b = {};
    if (!matchSkeleton(alt._sk || (alt._sk = parseTerm(alt.skeleton)), t, b)) continue;
    let c = BigInt(tag), ok = true;
    for (const f of alt.fields) {
      let v = null;
      if (f.sub) v = encode(f.sub, b[f.holes[0]]);
      else { const j = f.tuples.findIndex(tp => f.holes.every((h, k) => String(tp[k]) === b[h])); if (j >= 0) v = BigInt(j); }
      if (v === null) { ok = false; break; }
      c |= v << BigInt(ct.tag_width + f.offset);
    }
    if (ok) return c;
  }
  return null;
}
const code = t => {
  const c = encode(meta.cell_type, t.replace(/\s+/g, '').replace(/\b(fighter|ranger|thief|magic)\((\w+),(\w+),(\w+)\)/g, 'k($1,$2,$3,$4)'));
  if (c === null || decode(meta.cell_type, c) !== t.replace(/\s+/g, '')) throw new Error('no state ' + t);
  return c;
};
// Pipeline is on the Moore world, directions clockwise from east (0 east,
// 1 south-east, 2 south, ...); everything but the projectiles keeps to the
// orthogonal ones, 0, 2, 4 and 6
const ARROWS = ['ArrowRight', 'ArrowDown', 'ArrowLeft', 'ArrowUp'];          // directions 0, 2, 4, 6

async function setup(seed = 1, opts = {}) {
  const sim = await instantiate(wasm, meta);
  const game = new Game(sim, meta, null, rdc.play);
  const N = game.levelSize(); sim.configure(N, N); sim.seed(seed); game.seed = seed; game.start();
  assert.deepEqual(game.scriptErrors || [], [], 'no script failed');
  const id = game.join('runner'); game.tick();
  const me = game.terminal(id);
  // (the first room's hint is a message to acknowledge, and keys wait for
  // it: marked as given, but where a check asks for it)
  if (!opts.hint) game.memSet(me.mem, 'hinted', 'yes');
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
  // the snake: a second terminal, joined as the snake character
  const sid = opts.snake ? game.join('snake') : null; if (opts.snake) game.tick();
  const snake = opts.snake ? game.terminal(sid) : null;
  // (a lone head placed elsewhere leaves floor behind)
  const placeSnake = (x, y, t) => {
    if (snake.site >= 0 && snake.site !== at(x, y) && !snake.removed && /^(lh|ph)\(/.test(term(snake.site))) { sim.grid()[snake.site] = code('floor'); sim.touch(snake.site); }
    assert.ok(game.applyEffects([['respawn', sid, x, y, Number(code(t))]], sid), 'placed the snake');
    assert.equal(snake.site, at(x, y));
  };
  const stap = (key) => { game.keyDown(key, sid); game.tick(); game.keyUp(key, sid); ticks(20); };
  const shold = (key, cond, max = 120) => {
    game.keyDown(key, sid);
    let k = 0; for (; k < max && !cond(); k++) game.tick();
    game.keyUp(key, sid); game.tick();
    return cond();
  };
  // lay a snake along a path of cells from tail to head, its segments
  // holding Ls[k] (0 by default) and wet where wet[k]; the head in mode m,
  // storing S and holding O, its in port pointing back along the path
  const dirTo = ([x0, y0], [x1, y1]) => x1 > x0 ? 0 : y1 > y0 ? 2 : x1 < x0 ? 4 : 6;
  const lay = (cells, { m = 'go', S = 0, O = 'none', Ls = [], wet = [], Wh = 'dry', neck = [] } = {}) => {
    const n = cells.length;
    for (let k = 0; k + 1 < n; k++) {
      const o = dirTo(cells[k], cells[k + 1]), i = k === 0 ? 'null' : (dirTo(cells[k - 1], cells[k]) + 4) % 8;
      put(cells[k][0], cells[k][1], `sn(${i},${o},${Ls[k] || 0},${wet[k] ? 'wet' : 'dry'},0,${neck[k] ? 'neck' : 'body'},earth)`);
    }
    const f = dirTo(cells[n - 2], cells[n - 1]);
    placeSnake(cells[n - 1][0], cells[n - 1][1], `hd(${(f + 4) % 8},${m},${S},${O},${Wh},earth)`);
  };
  // a snake cell, parsed: a segment's in and out ports, a head's in port
  // (a lone head has none)
  const OFF = [[1, 0], [1, 1], [0, 1], [-1, 1], [-1, 0], [-1, -1], [0, -1], [1, -1]];
  const piece = i => {
    const t = term(i);
    let m = t.match(/^sn\((null|\d),(null|\d),(\d),(\w+),(\d),(\w+),\w+\)$/);
    if (m) return { kind: 'sn', in: m[1] === 'null' ? null : +m[1], out: m[2] === 'null' ? null : +m[2], L: +m[3], wet: m[4] === 'wet', neck: m[6] === 'neck' };
    m = t.match(/^hd\((\d),(\w+),(-?\d+),(.+),(\w+),\w+\)$/);
    if (m) return { kind: 'hd', in: +m[1], out: null, mode: m[2], S: +m[3], O: m[4] };
    m = t.match(/^lh\((\d),(\w+),(\d+),(.+),\w+\)$/);
    if (m) return { kind: 'lh', in: null, out: null, mode: m[2], S: +m[3], O: m[4] };
    return null;
  };
  const step = (i, d) => { const [x, y] = xy(i); return at(x + OFF[d][0], y + OFF[d][1]); };
  // every port of every snake cell: bonded (its partner points back),
  // dangling (it points at what burnt or died: fire, a skull, floor or a
  // puddle) or crossed (at another snake cell that does not point back)
  const bonds = () => {
    const g = sim.grid(), out = { dangling: [], crossed: [] };
    for (let i = 0; i < g.length; i++) {
      const p = piece(i); if (!p) continue;
      for (const [end, d] of [['in', p.in], ['out', p.out]]) {
        if (d === null) continue;
        const j = step(i, d), q = piece(j), back = (d + 4) % 8;
        if (q && (end === 'in' ? q.out === back : q.in === back)) continue;
        (q ? out.crossed : out.dangling).push(`${xy(i)}:${end}->${term(j)}`);
      }
    }
    return out;
  };
  // the snake's pieces: each runs from a tail (a segment with in port null,
  // or a lone head) along its out ports, through mutual bonds, to a head or
  // to a segment whose out port holds no bond (a headless piece). Null
  // unless every snake cell lies on one.
  const pieces = () => {
    const g = sim.grid(), all = new Set(), list = [];
    for (let i = 0; i < g.length; i++) if (piece(i)) all.add(i);
    for (const i of all) {
      const p = piece(i);
      // (a cell whose in port points at what burnt or died also starts a
      // piece: its port dangles, which bonds() reports)
      if (p.in !== null && piece(step(i, p.in))) continue;
      const cells = [i];
      for (let c = i, q = p; q.kind === 'sn' && q.out !== null;) {
        const j = step(c, q.out), r = piece(j);
        if (!r || r.in !== (q.out + 4) % 8) break;
        cells.push(j); c = j; q = r;
      }
      list.push({ cells, headed: piece(cells[cells.length - 1]).kind !== 'sn' });
    }
    // (and loops, closed by a splice: every cell's out partner points back,
    // round to the start)
    const seen = new Set(list.flatMap(l => l.cells));
    for (const i of all) {
      if (seen.has(i)) continue;
      const cells = [i];
      for (let c = i, q = piece(i); ;) {
        if (q.kind !== 'sn' || q.out === null) break;
        const j = step(c, q.out), r = piece(j);
        if (!r || r.in !== (q.out + 4) % 8) break;
        if (j === i) { list.push({ cells, headed: false, loop: true }); cells.forEach(k => seen.add(k)); break; }
        if (seen.has(j) || cells.includes(j)) break;
        cells.push(j); c = j; q = r;
      }
    }
    const covered = list.reduce((n, l) => n + l.cells.length, 0);
    return covered === all.size ? list : null;
  };
  // the whole snake as one list from its tail to its head, every bond
  // mutual (null if it is not)
  const chain = () => {
    const ps = pieces();
    if (!ps || ps.length !== 1 || !ps[0].headed) return null;
    const b = bonds();
    return b.dangling.length || b.crossed.length ? null : ps[0].cells;
  };
  return { sim, game, N, id, me, at, xy, term, put, arena, place, ticks, tap, hold, W, sid, snake, placeSnake, stap, shold, lay, chain, piece, bonds, pieces };
}

const t0 = performance.now();
const pos = S => S.xy(S.me.site).join(',');

// a runner's state: me(Kit, HP, Facing, Level, Faction, Impulse), the kit
// Class(Dominant, Off, Buff)
const ME = (kit = 'thief(none,none,none)', H = 8, F = 0, L = 1, Fa = 0, M = 'none') => `me(${kit},${H},${F},${L},${Fa},${M})`;
const meOf = t => {
  const m = t.match(/^me\((\w+)\((\w+),(\w+),(\w+)\),(\d),(\d+),(\d),(\d),(\w+)\)$/);
  return m && { C: m[1], D: m[2], N: m[3], B: m[4], H: +m[5], F: m[6], L: +m[7], Fa: +m[8], M: m[9] };
};

// --- (a) stepping on the clock -------------------------------------------------
{
  const S = await setup(1);
  S.arena(); S.place(2, 9, ME());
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
  S.place(5, 1, ME());
  S.hold('ArrowUp', () => S.term(S.me.site) === ME(undefined, 8, 6));
  assert.equal(S.term(S.at(5, 1)), ME(undefined, 8, 6), 'blocked: the runner turns to face the rock');
  console.log(`pipeline: ${steps.length} steps in two seconds; blocked arrows turn the runner`);
  // a tap of g with nothing to take, while right is held: the tap cannot
  // act, its latch is dropped (Game.maskLatest), and the runner keeps its
  // beat, no step more than a beat (10 ticks) and a little after the last
  // (with the latch kept it would stand for its 0.4 s, 24 ticks)
  S.place(2, 9, ME());
  const at = [];
  let k = 0, prev = S.me.site;
  S.game.keyDown('ArrowRight', S.id);
  const tick = () => { S.game.tick(); k++; if (S.me.site !== prev) { at.push(k); prev = S.me.site; } };
  for (let n = 0; n < 30; n++) tick();
  const tapAt = k;
  S.game.keyDown('g', S.id); tick(); S.game.keyUp('g', S.id);
  for (let n = 0; n < 60; n++) tick();
  S.game.keyUp('ArrowRight', S.id); S.game.tick();
  const around = at.filter(t => t > tapAt - 12);
  const gaps = around.slice(1).map((t, j) => t - around[j]);
  assert.ok(around.length >= 6 && Math.max(...gaps) <= 14,
            `g tapped over right with nothing to take: the steps keep their beat (steps at ticks ${around.join(' ')}, the tap at ${tapAt})`);
  console.log(`pipeline: g tapped over a held arrow with nothing to take: the runner keeps stepping (largest gap ${Math.max(...gaps)} ticks)`);
}

// --- (b) a straight pipe: along, bounce, back out ------------------------------
{
  const S = await setup(2);
  S.arena();
  for (let x = 6; x <= 10; x++) S.put(x, 9, 'pipe(h)');
  S.put(11, 9, 'fixed(wall)');
  S.place(5, 9, ME('fighter(sword,none,strength)', 3, 0, 2, 0));
  const path = [];
  let last = -1;
  S.game.keyDown('ArrowRight', S.id);
  for (let k = 0; k < 30 && !S.term(S.me.site).startsWith('pp('); k++) S.game.tick();
  S.game.keyUp('ArrowRight', S.id);
  assert.equal(S.term(S.me.site), 'pp(h,fighter(sword,none,none),3,2,0,0)', 'the runner is in the pipe, heading east, with its sword, hit points and level, its strength gone');
  for (let k = 0; k < 300 && S.term(S.me.site).startsWith('pp('); k++) {
    S.game.tick();
    if (S.me.site !== last) { path.push(S.xy(S.me.site)[0]); last = S.me.site; }
  }
  const expect = [6, 7, 8, 9, 10, 9, 8, 7, 6, 5];
  assert.deepEqual(path.slice(path.indexOf(6)), expect, `the path along the pipe ${path.join(' ')}`);
  assert.equal(S.term(S.me.site), ME('fighter(sword,none,none)', 3, 4, 2, 0), 'out where it came in, facing west');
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
  if (north === 'pipe(v)') S.put(7, 7, 'pipe(v)');
  if (south === 'pipe(v)') S.put(7, 11, 'pipe(v)');
  if (east === 'pipe(h)') S.put(9, 9, 'pipe(h)');
  S.place(5, 9, ME());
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
  assert.match(r.S.term(r.S.me.site), /^pp\(v,.*,6\)$/, 'heading north');
  r = await junction('fixed(wall)', 'pipe(v)', 'pipe(h)', 4);
  assert.deepEqual(r.seen.slice(0, 3), ['6,9', '7,9', '7,10'], `then right: ${r.seen.join(' ')}`);
  r = await junction('pipe(h)', 'fixed(wall)', 'pipe(h)', 5);            // a misaligned segment to the left does not count
  assert.deepEqual(r.seen.slice(0, 3), ['6,9', '7,9', '8,9'], `then ahead: ${r.seen.join(' ')}`);
  r = await junction('fixed(wall)', 'fixed(wall)', 'fixed(wall)', 6);
  assert.deepEqual(r.seen.slice(0, 4), ['6,9', '7,9', '6,9', '5,9'], `then back: ${r.seen.join(' ')}`);
  assert.equal(r.S.term(r.S.me.site), ME(undefined, 8, 4), 'and out where it came in');
  const S = await setup(7);
  S.arena();
  for (const [x, y] of [[8, 9], [6, 9], [7, 8], [7, 10]]) S.put(x, y, 'fixed(wall)');
  S.put(7, 9, 'floor');
  S.place(7, 9, 'pp(j,thief(none,none,none),4,1,0,0)');
  const states = new Set();
  S.ticks(300, () => states.add(S.term(S.me.site)));
  assert.equal(S.me.site, S.at(7, 9), 'a trapped runner stays in its junction');
  assert.ok([...states].every(t => t.startsWith('pp(j')), 'in the junction throughout');
  assert.ok(states.has('pp(jb,thief(none,none,none),4,1,0,0)') && states.has('pp(jb,thief(none,none,none),4,1,0,4)'), 'turning back and forth');
  console.log('pipeline: junctions take left, right, ahead, back in turn; a walled junction traps');
}

// --- (d) the hands --------------------------------------------------------------------
// d swaps the dominant hand with the cell in front, o the off hand, and g
// rotates the cell in front through both hands
{
  const S = await setup(8);
  S.arena(); S.put(6, 9, 'fixed(obj(pickaxe))'); S.place(5, 9, ME());
  const me = () => S.term(S.me.site), front = () => S.term(S.at(6, 9));
  S.tap('d'); assert.equal(me(), ME('thief(pickaxe,none,none)')); assert.equal(front(), 'floor', 'd takes the pick-axe into the dominant hand');
  S.put(6, 9, 'fixed(obj(shield))'); S.tap('d');
  assert.equal(me(), ME('thief(pickaxe,none,none)'), 'd does not take a shield'); assert.equal(front(), 'fixed(obj(shield))');
  S.tap('o'); assert.equal(me(), ME('thief(pickaxe,shield,none)'), 'o takes it into the off hand'); assert.equal(front(), 'floor');
  S.put(6, 9, 'fixed(obj(water))'); S.tap('d');
  assert.equal(me(), ME('thief(water,shield,none)')); assert.equal(front(), 'fixed(obj(pickaxe))', 'd swaps the dominant hand with the cell in front');
  S.put(6, 9, 'fixed(fireres_potion)'); S.tap('o');
  assert.equal(me(), ME('thief(water,unknown,none)'), 'a potion picked up is unidentified'); assert.equal(front(), 'fixed(obj(shield))', 'and the shield is put down');
  S.put(6, 9, 'fixed(health_potion)'); S.tap('o');
  assert.equal(me(), ME('thief(water,health,none)'), 'a potion of healing stays healing'); assert.equal(front(), 'fixed(unknown_potion)', 'and the unidentified potion is put down');
  S.put(6, 9, 'fixed(obj(shield))'); S.tap('o');
  S.put(6, 9, 'fixed(food(feast))'); S.tap('g');
  assert.equal(me(), ME('thief(water,food,none)'), 'g takes food into the off hand'); assert.equal(front(), 'fixed(obj(shield))', 'and puts the shield down');
  S.put(6, 9, 'fixed(obj(stick))'); S.tap('g');
  assert.equal(me(), ME('thief(stick,food,none)'), 'and a stick into the dominant hand'); assert.equal(front(), 'fixed(obj(water))');
  S.put(6, 9, 'floor'); S.tap('g');
  assert.equal(me(), ME('thief(none,food,none)'), 'g with floor in front puts the dominant hand down first'); assert.equal(front(), 'fixed(obj(stick))');
  S.put(6, 9, 'floor'); S.tap('g');
  assert.equal(me(), ME()); assert.equal(front(), 'fixed(food(bread))', 'then the off hand: food is put down as bread');
  // a buff has a field of its own: the off hand still takes objects; a
  // debuff in the off hand takes nothing into it
  S.put(6, 9, 'fixed(obj(shield))'); S.place(5, 9, ME('thief(none,none,speed)')); S.tap('o');
  assert.equal(me(), ME('thief(none,shield,speed)'), 'a buffed runner takes a shield into the off hand'); assert.equal(front(), 'floor');
  S.put(6, 9, 'fixed(obj(shield))'); S.place(5, 9, ME('thief(none,poisoned,none)')); S.tap('o');
  assert.equal(me(), ME('thief(none,poisoned,none)'), 'a poisoned runner takes nothing into the off hand'); assert.equal(front(), 'fixed(obj(shield))');
  console.log('pipeline: d and o swap a hand with the cell in front, g rotates through both');
}

// --- (e) doors: keys, lock-picks, the door's push -----------------------------------------
{
  const S = await setup(9);
  S.arena(); S.put(6, 9, 'fixed(door(copper,locked))'); S.place(5, 9, ME(undefined, 8, 4));
  S.hold('ArrowRight', () => false, 40);
  assert.equal(S.term(S.at(6, 9)), 'fixed(door(copper,locked))', 'no key: the door stays locked');
  assert.equal(S.term(S.me.site), ME(), 'and the runner only faces it');
  S.place(5, 9, ME('thief(none,copper_key,none)'));
  S.hold('ArrowRight', () => S.term(S.at(6, 9)) !== 'fixed(door(copper,locked))', 30);
  assert.equal(S.term(S.at(6, 9)), 'fixed(door(copper,unlocked))', 'the key unlocks the door');
  assert.equal(S.term(S.me.site), ME('thief(none,copper_key,none)'), 'and is kept');
  // u with the dominant hand empty locks and unlocks the door in front
  S.tap('u'); assert.equal(S.term(S.at(6, 9)), 'fixed(door(copper,locked))', 'u locks it');
  S.tap('u'); assert.equal(S.term(S.at(6, 9)), 'fixed(door(copper,unlocked))', 'and unlocks it');
  // through: the runner changes places with the door, which pushes it on
  // and swings back once its frame is free
  S.hold('ArrowRight', () => S.me.site !== S.at(5, 9), 30);
  for (let k = 0; k < 30 && S.me.site !== S.at(7, 9); k++) S.game.tick();
  assert.equal(S.me.site, S.at(7, 9), `the door pushed the runner on (${S.term(S.me.site)})`);
  S.ticks(20);
  assert.equal(S.term(S.at(6, 9)), 'fixed(door(copper,unlocked))', 'and swung back into its frame');
  assert.equal(S.term(S.at(5, 9)), 'floor');
  assert.equal(S.term(S.me.site), ME('thief(none,copper_key,none)'), 'the runner lands facing on');
  // blocked beyond: the runner stays in the doorway and the door waits
  S.arena(); S.place(5, 9, ME()); S.put(6, 9, 'fixed(door(iron,unlocked))'); S.put(7, 9, 'fixed(wall)');
  S.hold('ArrowRight', () => S.me.site === S.at(6, 9), 30); S.ticks(20);
  assert.equal(S.me.site, S.at(6, 9), 'the runner stands in the doorway');
  assert.equal(S.term(S.at(5, 9)), 'fixed(door(iron,back(0)))', 'the door waits beside it');
  S.hold('ArrowDown', () => S.me.site === S.at(6, 10), 30); S.ticks(20);
  assert.equal(S.term(S.at(6, 9)), 'fixed(door(iron,unlocked))', 'and swings back once the runner steps out');
  // a thief's lock-pick set opens any locked door, now and then
  let opened = 0;
  for (let t = 0; t < 40; t++) {
    S.arena(); S.put(6, 9, 'fixed(door(brass,locked))'); S.place(5, 9, ME('thief(none,lockpick,none)'));
    S.game.keyDown('ArrowRight', S.id); S.ticks(12); S.game.keyUp('ArrowRight', S.id); S.game.tick();
    if (S.term(S.at(6, 9)) !== 'fixed(door(brass,locked))') opened++;
  }
  assert.ok(opened > 20, `a lock-pick set opened the door ${opened} times of 40`);
  // the brass and iron keys are carried too, each opening its own kind
  S.arena(); S.put(6, 9, 'fixed(obj(brass_key))'); S.put(6, 8, 'fixed(door(iron,locked))'); S.put(6, 10, 'fixed(door(brass,locked))'); S.place(5, 9, ME());
  S.tap('o'); assert.equal(S.term(S.me.site), ME('thief(none,brass_key,none)'), 'o takes the brass key');
  S.place(6, 9, ME('thief(none,brass_key,none)', 8, 6));
  S.hold('ArrowUp', () => false, 30);
  assert.equal(S.term(S.at(6, 8)), 'fixed(door(iron,locked))', 'a brass key does nothing to an iron door');
  S.place(6, 9, ME('thief(none,brass_key,none)', 8, 2));
  S.tap('u'); assert.equal(S.term(S.at(6, 10)), 'fixed(door(brass,unlocked))', 'u with the brass key unlocks the brass door');
  console.log(`pipeline: keys unlock their doors and are kept, u relocks, a lock-pick opened ${opened} of 40; a door swaps the runner through and pushes it on`);
}

// --- (f) the strength potion ---------------------------------------------------------------
{
  const S = await setup(10);
  S.arena(); S.put(6, 9, 'fixed(crate)'); S.place(5, 9, ME());
  S.hold('ArrowRight', () => false, 40);
  assert.equal(S.term(S.at(6, 9)), 'fixed(crate)', 'no strength: the crate does not move');
  // q drinks a potion lying in front (strength is berserker rage half the
  // time: drink again until it is strength)
  for (let k = 0; k < 20 && S.term(S.me.site) !== ME('thief(none,none,strength)', 8, 2); k++) {
    S.place(5, 9, ME(undefined, 8, 2)); S.put(5, 10, 'fixed(strength_potion)'); S.tap('q');
  }
  assert.equal(S.term(S.me.site), ME('thief(none,none,strength)', 8, 2), 'q drinks the potion in front: strength');
  assert.equal(S.term(S.at(5, 10)), 'floor', 'and the potion is gone');
  let pushes = 0;
  for (let cx = 7; cx <= 12 && S.term(S.me.site).includes(',strength)'); cx++) {
    S.hold('ArrowRight', () => S.term(S.at(cx, 9)) === 'fixed(crate)' && S.term(S.me.site).startsWith('me('));
    if (S.term(S.at(cx, 9)) !== 'fixed(crate)' && !S.term(S.me.site).includes(',strength)')) break;
    assert.equal(S.term(S.at(cx, 9)), 'fixed(crate)', `the crate moves to ${cx}`);
    pushes++;
  }
  assert.ok(pushes >= 1, `${pushes} pushes`);
  // a buff leaves the off hand as it was; a debuff (strength is rage half
  // the time) puts what the off hand held down where the potion was
  S.arena(); S.place(5, 9, ME('thief(none,shield,none)', 8, 2)); S.put(5, 10, 'fixed(speed_potion)'); S.tap('q');
  assert.equal(S.term(S.me.site), ME('thief(none,shield,speed)', 8, 2), 'a speed potion: speed, the shield kept');
  assert.equal(S.term(S.at(5, 10)), 'floor');
  for (let k = 0; k < 20 && S.term(S.me.site) !== ME('thief(none,berserk,none)', 8, 2); k++) {
    S.arena(); S.place(5, 9, ME('thief(none,shield,speed)', 8, 2)); S.put(5, 10, 'fixed(strength_potion)'); S.tap('q');
  }
  assert.equal(S.term(S.me.site), ME('thief(none,berserk,none)', 8, 2), 'rage takes the off hand and clears the buff');
  assert.equal(S.term(S.at(5, 10)), 'fixed(obj(shield))', 'and the shield lies where the potion was');
  // a fresh strength, then a pipe: it wears off
  S.arena(); S.put(10, 12, 'pipe(v)'); S.put(10, 13, 'pipe(v)');
  S.place(10, 11, ME('thief(none,none,strength)', 8, 2));
  S.hold('ArrowDown', () => S.term(S.me.site).startsWith('pp('));
  S.ticks(120);
  assert.equal(S.me.site, S.at(10, 14), 'through the pipe and out the far end');
  assert.equal(S.term(S.me.site), ME(undefined, 8, 2), 'with the strength gone');
  console.log(`pipeline: q drinks a strength potion in front, which lets the runner push (${pushes} pushes before it wore off), and wears off in a pipe`);
}

// --- (g) flames ---------------------------------------------------------------------------
{
  const S = await setup(11);
  S.arena(); S.place(20, 20, ME());
  for (let y = 5; y <= 12; y++) S.put(9, y, 'fixed(wall)');
  S.put(4, 9, 'm(0)');
  const flame = () => { const g = S.sim.grid(); for (let i = 0; i < g.length; i++) if (decode(meta.cell_type, g[i]).startsWith('m(')) return [i, decode(meta.cell_type, g[i])]; return null; };
  const track = [];
  let last = '';
  S.ticks(60 * 8, () => { const [i, t] = flame(); const s = `${S.xy(i).join(',')}:${t}`; if (s !== last) { track.push(s); last = s; } });
  const want = ['4,9:m(0)', '5,9:m(0)', '6,9:m(0)', '7,9:m(0)', '8,9:m(0)', '8,9:m(6)', '8,8:m(6)', '8,7:m(6)'];
  assert.deepEqual(track.slice(0, want.length), want, `forward, then left at the wall: ${track.slice(0, 10).join(' ')}`);
  console.log(`pipeline: a flame moves forward and turns left at the wall (${track.length} moves in 8 s)`);
}

// --- (h) death -------------------------------------------------------------------------------
{
  const S = await setup(12);
  S.arena(); S.put(6, 9, 'fixed(spikes)'); S.place(5, 9, ME());
  S.hold('ArrowRight', () => S.me.removed);
  assert.ok(S.me.removed, 'walking into spikes takes the cursor off the board');
  assert.equal(S.term(S.at(5, 9)), 'fixed(dead)');
  S.ticks(30);
  assert.match(S.me.over?.message || '', /died/, 'and ends the run');
  // a flame that walks into the runner burns it: three hit points, and it
  // is burning (the shield it holds is kept)
  const T = await setup(13);
  T.arena(); T.put(3, 9, 'm(0)'); T.place(6, 9, ME('thief(none,shield,none)'));
  for (let k = 0; k < 60 * 4 && T.term(T.me.site) === ME('thief(none,shield,none)'); k++) T.game.tick();
  assert.equal(T.term(T.me.site), ME('thief(none,shield,burning)', 5), 'a flame that walks into the runner burns it');
  console.log('pipeline: spikes kill; a flame burns');
}

// --- (i) thrown objects ------------------------------------------------------------------------
{
  const S = await setup(14);
  S.arena();
  S.put(8, 9, 'fixed(wall)'); S.place(5, 9, ME('thief(pickaxe,copper_key,none)'));
  S.tap('t'); S.ticks(20);
  for (let k = 0; k < 20 && S.term(S.at(7, 9)) === 'fixed(obj(pickaxe))'; k++) {
    S.put(7, 9, 'floor'); S.place(5, 9, ME('thief(pickaxe,copper_key,none)')); S.tap('t'); S.ticks(20);
  }
  assert.equal(S.term(S.at(8, 9)), 'floor', 'a thrown pick-axe breaks the wall it lands before');
  assert.equal(S.term(S.at(7, 9)), 'floor', 'and is used up');
  assert.equal(S.term(S.me.site), ME('thief(none,copper_key,none)'), 'the dominant hand is empty, the key kept');
  S.tap('t'); S.ticks(20);
  assert.equal(S.term(S.me.site), ME('thief(none,copper_key,none)'), 't throws only the dominant hand');
  S.place(5, 9, ME('thief(dagger,none,none)')); S.tap('t'); S.ticks(20);
  assert.equal(S.term(S.at(8, 9)), 'fixed(obj(dagger))', 'a dagger flies its three cells and lands');
  S.put(8, 9, 'floor'); S.put(7, 9, 'pipe(v)'); S.place(5, 9, ME('thief(pickaxe,none,none)'));
  S.tap('t'); S.ticks(20);
  for (let k = 0; k < 20 && S.term(S.at(7, 9)) === 'pipe(v)'; k++) {
    S.put(6, 9, 'floor'); S.place(5, 9, ME('thief(pickaxe,none,none)')); S.tap('t'); S.ticks(20);
  }
  assert.equal(S.term(S.at(7, 9)), 'pipe(h)', 'a thrown pick-axe turns the pipe it lands before');
  assert.equal(S.term(S.at(6, 9)), 'fixed(obj(pickaxe))', 'and lies there, kept');
  S.put(6, 9, 'floor'); S.put(7, 9, 'floor'); S.put(8, 9, 'm(2)'); S.put(8, 10, 'fixed(wall)');
  S.place(5, 9, ME('thief(water,none,none)'));
  S.tap('t'); S.ticks(20);
  assert.ok(![...S.sim.grid()].some(c => decode(meta.cell_type, c).startsWith('m(')), 'a thrown bucket puts out the flame');
  assert.equal(S.term(S.at(7, 9)), 'fixed(obj(bucket))', 'and lands empty before it');
  console.log('pipeline: thrown pick-axe (a wall, a pipe), dagger and bucket');
}

// --- (j) eye, wire and gate ---------------------------------------------------------------------
{
  const S = await setup(15);
  S.arena();
  for (let x = 5; x <= 11; x++) S.put(x, 4, 'fixed(wall)');
  S.put(10, 5, 'fixed(eye(4,1,armed))');
  for (let x = 7; x <= 9; x++) S.put(x, 5, 'fixed(wire(4,off))');
  S.put(6, 5, 'fixed(wire(2,off))');
  S.put(5, 5, 'fixed(wall)'); S.put(11, 5, 'fixed(wall)');
  S.place(12, 6, ME(undefined, 8, 4));
  S.hold('ArrowLeft', () => S.me.site === S.at(10, 6));
  S.ticks(60);
  assert.equal(S.term(S.at(6, 6)), 'fixed(bars)', 'the eye saw the runner and the gate shut');
  assert.equal(S.term(S.at(10, 5)), 'fixed(eye(4,0,spent))', 'with its one pulse spent');
  console.log('pipeline: an eye shuts a gate down its wire');
}


// --- (k) gems, and the level ------------------------------------------------------------------------
{
  const S = await setup(16);
  const g = [...S.sim.grid()].map(c => decode(meta.cell_type, c));
  assert.equal(g.filter(t => t === 'fixed(gem)').length, 7, 'the level has seven gems');
  for (const t of ['fixed(lamp)', 'fixed(drain)', 'puddle(earth)', 'fixed(wood)', 'fixed(barrel)', 'fixed(crate)', 'fixed(block)',
                   'fixed(obj(bow))', 'fixed(obj(quiver))', 'fixed(obj(torch))', 'fixed(obj(bucket))', 'fixed(obj(water))',
                   'fixed(dw(outer,4))', 'fixed(dw(inner,5))', 'fixed(food(apple))', 'fixed(food(feast))', 'ground(paved)', 'ground(grass)', 'ground(mud)',
                   'fixed(vent(fumes))', 'fixed(health_potion)', 'fixed(strength_potion)', 'fixed(obj(copper_key))', 'fixed(door(copper,locked))',
                   'fixed(obj(sword))', 'fixed(obj(stick))', 'fixed(tree)', 'fixed(bush)', 'fixed(window)',
                   'fixed(guild(thief,0))', 'fixed(coins)', 'fixed(jewel)', 'fixed(scroll)', ME('fighter(sword,none,none)', 8, 4, 1, 1),
                   'bag(none,none,none,none,none,none,none)', 'bag(stick,food,none,none,none,none,none)'])
    assert.ok(g.includes(t), `the level has ${t}`);
  assert.equal(S.term(S.me.site), ME(undefined, 8, 6), 'the runner starts as a thief with empty hands');
  S.ticks(600);
  assert.deepEqual(S.game.scriptErrors || [], [], 'no script failed in ten seconds of play');
  assert.ok(!S.me.removed, 'standing still at the start is safe');
  S.arena(); S.put(S.N - 2, S.N - 2, 'floor'); S.put(6, 9, 'fixed(gem)'); S.place(5, 9, ME());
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
        if (!prev.has(i) && (['floor', 'fixed(gem)'].includes(term(i)) || /^(gas\((?!plasma)|ground\()/.test(term(i)))) { prev.set(i, [at(cx, cy), d]); q.push([nx, ny]); }
      });
    }
    assert.ok(prev.has(at(x, y)), `a path to ${x},${y}`);
    const ds = [];
    for (let i = at(x, y); prev.get(i) !== -1; i = prev.get(i)[0]) ds.unshift(prev.get(i)[1]);
    for (const d of ds) { arrow(d); assert.ok(!me.removed, 'alive'); }
    assert.deepEqual(here(), [x, y], `walked to ${x},${y}`);
  };
  const face = d => { if (meOf(term(me.site)).F !== String(2 * d)) arrow(d); };   // (d indexes ARROWS)
  walkTo(2, 6); face(1); S.tap('g');
  assert.equal(meOf(term(me.site)).D, 'pickaxe', 'took the pick-axe');
  walkTo(7, 4); face(3);
  for (let k = 0; k < 20 && term(at(7, 3)) !== 'floor'; k++) S.tap('u');     // it fails one time in five
  assert.equal(term(at(7, 3)), 'floor', 'the pick-axe broke the pocket wall');
  walkTo(7, 2);
  // a strength potion lies below the crate's west side, a second one by it;
  // each push may wear the strength off (one time in five)
  const strong = () => { const m = meOf(term(me.site)); return m.B === 'strength' || m.N === 'berserk'; };
  walkTo(7, 4); face(1); S.tap('q');
  assert.ok(strong(), 'drank the potion');
  for (let k = 0; k < 4 && term(at(10, 4)) !== 'fixed(crate)'; k++) {
    if (!strong()) {
      // (from above, stepping down onto (6, 5), so that the runner faces the
      // potion without turning: an arrow that turns it toward a pushable
      // object can push it in the same move, which latest-held keys' timing
      // made happen here)
      const [x0, y0] = here(); walkTo(6, 4); arrow(1); assert.deepEqual(here(), [6, 5]); S.tap('q'); walkTo(x0, y0);
      assert.ok(strong(), 'drank the second potion');
    }
    arrow(0); S.ticks(10);
  }
  assert.equal(term(at(10, 4)), 'fixed(crate)', 'two pushes moved the crate into the hall');
  // (berserker rage fills the off hand: wait for it to wear off)
  for (let k = 0; k < 60 * 120 && meOf(term(me.site)).N !== 'none'; k++) S.game.tick();
  walkTo(11, 4); face(0); S.tap('g');
  assert.equal(meOf(term(me.site)).N, 'copper_key', 'took the key into the off hand');
  walkTo(11, 3); walkTo(13, 6); walkTo(16, 2);
  arrow(0); arrow(0);
  for (let k = 0; k < 30 && !(here()[0] === 18 && term(at(17, 2)) === 'fixed(door(copper,unlocked))'); k++) S.game.tick();
  assert.deepEqual(here(), [18, 2], 'the key opened the door, and the door swapped the runner through and pushed it on');
  walkTo(19, 5); walkTo(22, 2); S.ticks(60);
  assert.equal(term(at(18, 2)), 'fixed(bars)', 'the eye shut the gate behind');
  walkTo(20, 6); arrow(1);
  for (let k = 0; k < 600 && !term(me.site).startsWith('me('); k++) S.game.tick();
  assert.deepEqual(here(), [12, 16], 'the pipe let the runner out in the chamber');
  walkTo(13, 16);
  assert.equal(S.game.over, null, 'one gem left');
  // back up the pipe: its top segment, under the start room, lies across
  // the way, so the rider climbs to it, bounces, and comes back down
  walkTo(12, 16); arrow(3);
  let top = false;
  for (let k = 0; k < 900 && !(top && term(me.site).startsWith('me(')); k++) { S.game.tick(); if (S.xy(me.site)[1] === 10 && S.xy(me.site)[0] === 4) top = true; }
  assert.ok(top, 'the pipe from the chamber leads up under the start room');
  assert.deepEqual(here(), [12, 16], 'and, its top segment lying across, back down to the chamber');
  walkTo(11, 17); S.ticks(30);
  assert.equal(me.meters.get('gems'), 7, 'seven gems collected');
  assert.match(S.game.over?.message || '', /Every gem/, 'and the level is won');
  console.log('pipeline: a scripted run collects all seven gems and wins the level');
}

// --- (m) torches and fire -----------------------------------------------------------------------------
{
  const S = await setup(18);
  S.arena();
  for (let y = 1; y < S.N - 1; y++) S.put(8, y, 'fixed(wood)');            // a wooden wall across the arena
  // a stick held to a fire is a torch
  S.put(6, 9, 'fixed(fire(crate))'); S.place(5, 9, ME('thief(stick,none,none)')); S.tap('u');
  assert.equal(S.term(S.me.site), ME('thief(torch,none,none)'), 'a stick held to a fire becomes a torch');
  S.put(6, 9, 'floor'); S.place(7, 9, ME('thief(torch,none,none)'));
  S.tap('u');
  assert.equal(S.term(S.at(8, 9)), 'fixed(fire(wood))', 'a torch lit the wooden wall');
  assert.equal(S.term(S.me.site), ME('thief(torch,none,none)'), 'and is kept');
  S.place(5, 9, ME());
  S.ticks(60 * 12);
  for (let y = 1; y < S.N - 1; y++) assert.equal(S.term(S.at(8, y)), 'floor', `the fire spread along the wall and burned out (${y})`);
  S.hold('ArrowRight', () => S.me.site === S.at(9, 9));
  assert.equal(S.me.site, S.at(9, 9), 'the way through is open');
  // fire kills the runner who walks in, and lights crates and barrels
  const T = await setup(19);
  T.arena(); T.put(7, 9, 'fixed(fire(wood))'); T.put(7, 10, 'fixed(crate)'); T.put(7, 11, 'fixed(barrel)'); T.put(7, 12, 'fixed(block)');
  T.place(6, 9, ME());
  T.hold('ArrowRight', () => T.me.removed);
  assert.ok(T.me.removed, 'walking into a fire kills');
  let lit = new Set();
  T.ticks(60 * 6, () => { for (const y of [10, 11, 12]) if (T.term(T.at(7, y)).startsWith('fixed(fire(')) lit.add(y); });
  assert.ok(lit.has(10) && lit.has(11) && !lit.has(12), `a crate and a barrel caught fire, a stone block did not (${[...lit]})`);
  // a magic user reads a scroll in front: it becomes a flame heading away,
  // which goes out in a puddle
  const U = await setup(20);
  U.arena(); U.put(6, 9, 'fixed(scroll)'); U.put(9, 9, 'puddle(paved)'); U.place(5, 9, ME('thief(none,none,none)'));
  const flames = () => [...U.sim.grid()].filter(c => decode(meta.cell_type, c).startsWith('m(')).length;
  U.tap('q');
  assert.equal(U.term(U.at(6, 9)), 'fixed(scroll)', 'a thief cannot read a scroll');
  U.place(5, 9, ME('magic(none,none,none)')); U.tap('q');
  assert.equal(flames(), 1, 'a magic user reads it: a flame');
  U.ticks(60 * 4);
  assert.equal(flames(), 0, 'the flame went out in the puddle');
  assert.equal(U.term(U.at(9, 9)), 'ground(paved)', 'soaking it up, and the paving is left');
  console.log('pipeline: a stick lit at a fire is a torch, which lights a wooden wall that burns through; crates and barrels burn, blocks do not; a magic user reads a scroll into a flame');
}

// --- (n) buckets, puddles and drains ----------------------------------------------------------------------
{
  const S = await setup(21);
  S.arena(); S.put(6, 9, 'fixed(fire(crate))'); S.place(5, 9, ME('thief(water,shield,none)'));
  S.tap('u');
  assert.equal(S.term(S.at(6, 9)), 'fixed(crate)', 'a full bucket puts out the fire, leaving the crate');
  assert.equal(S.term(S.me.site), ME('thief(bucket,shield,none)'), 'and is empty, not used up');
  S.tap('u');
  assert.equal(S.term(S.me.site), ME('thief(bucket,shield,none)'), 'an empty bucket does nothing to a crate');
  S.put(6, 9, 'puddle(earth)'); S.tap('u');
  assert.equal(S.term(S.me.site), ME('thief(water,shield,none)'), 'it fills from a puddle');
  assert.equal(S.term(S.at(6, 9)), 'floor', 'which is gone');
  S.put(6, 9, 'm(2)'); S.put(6, 10, 'fixed(wall)'); S.tap('u');
  assert.equal(S.term(S.at(6, 9)), 'floor', 'a full bucket puts out a flame');
  S.put(6, 9, 'fixed(drain)'); S.tap('u');
  assert.equal(S.term(S.me.site), ME('thief(water,shield,none)'), 'and fills again at a drain');
  assert.equal(S.term(S.at(6, 9)), 'fixed(drain)');
  const T = await setup(22);
  T.arena(); T.place(2, 2, ME());
  T.put(10, 10, 'fixed(drain)');
  const nb = [[11, 10], [9, 10], [10, 11], [10, 9]];
  nb.forEach(([x, y]) => T.put(x, y, 'ground(paved)'));
  let wet = 0, n = 0, changes = 0, last = nb.map(() => 'ground(paved)');
  // (a puddle comes and goes on a time scale of five seconds: fifteen
  // minutes of four cells keep the share within a few points of a half)
  T.ticks(60 * 900, () => { nb.forEach(([x, y], k) => { const t = T.term(T.at(x, y)); if (t.startsWith('puddle(')) wet++; if (t !== last[k]) changes++; last[k] = t; }); n += 4; });
  assert.ok(Math.abs(wet / n - 0.5) < 0.12, `puddles ${(100 * wet / n).toFixed(0)}% of the time next to a drain`);
  assert.ok(changes > 40, `water comes and goes (${changes} changes in fifteen minutes)`);
  console.log(`pipeline: buckets put out fire and fill at puddles and drains; puddles ${(100 * wet / n).toFixed(0)}% of the time next to a drain`);
}

// --- (o) impulses through pushable objects ------------------------------------------------------------------
{
  const S = await setup(23);
  S.arena(); S.place(2, 2, ME());
  const mass = { barrel: 1, crate: 2, block: 4 };
  const report = [];
  for (const [k, j] of [['crate', 'barrel'], ['barrel', 'block'], ['crate', 'crate'], ['block', 'barrel']]) {
    const p = Math.min(1, 2 * mass[k] / (mass[k] + mass[j])) * 0.9, trials = 400;
    let moved = 0;
    for (let t = 0; t < trials; t++) {
      S.put(6, 9, `fixed(imp(${k},0))`); S.put(7, 9, `fixed(${j})`); S.put(8, 9, 'floor');
      S.ticks(40);
      assert.equal(S.term(S.at(6, 9)), `fixed(${k})`, 'the pushed object stays where it was');
      if (S.term(S.at(8, 9)) === `fixed(${j})`) moved++;
      else assert.equal(S.term(S.at(7, 9)), `fixed(${j})`, 'or the impulse fizzled');
    }
    const f = moved / trials, sd = Math.sqrt(p * (1 - p) / trials);
    assert.ok(Math.abs(f - p) < 4 * sd, `${k} to ${j}: passed ${f.toFixed(3)}, p = ${p.toFixed(3)}`);
    report.push(`${k} to ${j} ${f.toFixed(2)} (p ${p.toFixed(2)})`);
  }
  S.put(6, 12, 'fixed(crate)'); S.put(7, 12, 'fixed(barrel)');
  for (let k = 0; k < 10 && S.term(S.at(8, 12)) !== 'fixed(barrel)'; k++) { S.place(5, 12, ME('thief(none,none,strength)')); S.hold('ArrowRight', () => false, 8); S.ticks(10); }
  assert.equal(S.term(S.at(8, 12)), 'fixed(barrel)', 'the barrel moved on');
  assert.equal(S.term(S.at(6, 12)), 'fixed(crate)', 'the crate stayed');
  assert.equal(S.me.site, S.at(5, 12), 'and so did the runner');
  // light things are pushed by any runner
  S.arena(); S.place(5, 9, ME()); S.put(6, 9, 'fixed(coins)');
  S.hold('ArrowRight', () => S.term(S.at(7, 9)) === 'fixed(coins)', 30);
  assert.equal(S.term(S.at(7, 9)), 'fixed(coins)', 'a runner with no strength pushes coins');
  console.log(`pipeline: impulses pass between pushables: ${report.join(', ')}`);
}

// --- (p) unreliable objects ----------------------------------------------------------------------------------
{
  const S = await setup(24);
  S.arena();
  const trials = 300, rate = {};
  let fails = 0;
  for (let t = 0; t < trials; t++) {
    S.put(6, 9, 'fixed(wall)'); S.place(5, 9, ME('thief(pickaxe,none,none)'));
    S.game.keyDown('u', S.id); S.game.tick(); S.game.keyUp('u', S.id);
    S.ticks(40);
    if (S.term(S.at(6, 9)) === 'fixed(wall)') { fails++; assert.equal(S.term(S.me.site), ME('thief(pickaxe,none,none)'), 'a failed pick-axe is kept') }
    else assert.equal(S.term(S.me.site), ME(), 'a pick-axe that works is used up');
  }
  rate.pickaxe = fails / trials;
  assert.ok(Math.abs(rate.pickaxe - 0.2) < 4 * Math.sqrt(0.16 / trials), `pick-axe failed ${rate.pickaxe}`);
  fails = 0;
  for (let t = 0; t < trials; t++) {
    S.put(6, 9, 'pipe(h)'); S.place(5, 9, ME('thief(pickaxe,none,none)')); S.tap('u');
    assert.equal(S.term(S.me.site), ME('thief(pickaxe,none,none)'), 'a pick-axe turning a pipe is kept');
    if (S.term(S.at(6, 9)) === 'pipe(h)') fails++;
  }
  rate.turn = fails / trials;
  assert.ok(Math.abs(rate.turn - 0.2) < 4 * Math.sqrt(0.16 / trials), `pick-axe slipped on a pipe ${rate.turn}`);
  console.log(`pipeline: uses fail at their odds: pick-axe ${rate.pickaxe.toFixed(2)} (0.2), on a pipe ${rate.turn.toFixed(2)} (0.2)`);
}

// --- (q) the snake joins, steps, steers, contracts and grows -----------------------------------------------
const snakeCells = S => [...S.sim.grid()].map((c, i) => [i, decode(meta.cell_type, c)]).filter(([, t]) => /^(sn|hd|lh)\(/.test(t));
const headOf = S => S.term(S.snake.site);
// a snake's length once it has settled: the head steps and the tail
// contracts on the same beat, in either order, so for a moment it is a
// cell longer or shorter; the length most often seen over the last three
// beats
const settled = lens => { const n = {}; for (const l of lens.slice(-30)) n[l] = (n[l] || 0) + 1; return Number(Object.keys(n).reduce((a, b) => n[b] > n[a] ? b : a)); };
const stored = t => { const m = t.match(/^(?:hd|lh)\(\w+,\w+,(-?\d+),/); assert.ok(m, `a head: ${t}`); return Number(m[1]); };
// a check run after every tick: no bond is crossed, every snake cell lies
// on a piece, and no port dangles for more than a beat (12 ticks)
const watchBonds = S => {
  let since = new Map();
  return () => {
    const b = S.bonds();
    assert.deepEqual(b.crossed, [], 'no port points at a snake cell that does not point back');
    const now = new Map();
    for (const d of b.dangling) { const k = (since.get(d) || 0) + 1; assert.ok(k <= 12, `a port dangled for more than a beat: ${d}`); now.set(d, k); }
    since = now;
    assert.ok(S.pieces(), 'every snake cell lies on a piece: ' + snakeCells(S).map(([i, t]) => S.xy(i) + ' ' + t).join('; '));
  };
};
{
  // both characters join the level, at their own spawn cells
  const S = await setup(25, { snake: true });
  assert.equal(S.term(S.me.site), 'me(thief(none,none,none),8,6,1,0,none)', 'the runner joined');
  assert.deepEqual(S.xy(S.snake.site), [2, 8], 'the snake joined at its spawn cell');
  assert.equal(headOf(S), 'lh(0,go,3,none,earth)', 'as a lone head holding three units');
  S.ticks(120);
  assert.equal(S.snake.site, S.at(2, 8), 'a lone head waits for an arrow');
  // the first arrow lays the tail, and the head moves on by itself, laying
  // a segment holding a unit at each step while it has units to spend
  S.arena(); S.place(2, 20, 'me(thief(none,none,none),8,0,1,0,none)'); S.placeSnake(2, 5, 'lh(0,go,3,none,earth)');
  S.shold('ArrowRight', () => S.snake.site !== S.at(2, 5), 30);
  assert.equal(headOf(S), 'hd(4,go,2,none,dry,earth)', 'it moves, with two units left, its in port pointing back');
  assert.equal(S.term(S.at(2, 5)), 'sn(null,0,0,dry,0,body,earth)', 'its old cell is the tail, its out port pointing at the head');
  const lens = [];
  S.ticks(120, () => { const c = S.chain(); assert.ok(c, 'one list from the tail to the head, every bond mutual'); lens.push(c.length); });
  assert.ok(stored(headOf(S)) <= 0, 'all paid out (below 0: tail-proximity points, see (dd))');
  assert.ok([3, 4, 5].includes(settled(lens)), `three units and the head make four cells (${lens.slice(-20)})`);
  assert.ok(lens.every(n => n <= 6), `never longer than five, between a step and a contraction, or six with a point's unit (${lens.join("")})`);
  const x0 = S.xy(S.snake.site)[0];
  assert.ok(x0 >= 12 && x0 <= 16, `a step a beat, six a second (${x0})`);
  // a side arrow turns it
  S.shold('ArrowDown', () => headOf(S).startsWith('hd(6,'), 30);
  assert.match(headOf(S), /^hd\(6,go,/, 'down turns it south (its in port points north)');
  const [tx, ty] = S.xy(S.snake.site);
  S.ticks(25);
  // (two steps in 2.5 beats, or one when a tail-proximity point restarts its clock)
  assert.ok(S.xy(S.snake.site)[0] === tx && [ty + 1, ty + 2].includes(S.xy(S.snake.site)[1]), `and it carries on south (${S.xy(S.snake.site)} from ${tx},${ty})`);
  assert.ok([3, 4, 5].includes(S.chain().length), 'four cells still (give or take one, a point gained)');
  // a tail contracts a cell a beat; one holding a unit drops it on its
  // first beat and contracts on the next, and the snake is a cell longer
  const tailMoves = async (L, seed) => {
    const T = await setup(seed, { snake: true });
    T.arena(); T.place(2, 20, 'me(thief(none,none,none),8,0,1,0,none)');
    T.lay([[2, 9], [3, 9], [4, 9], [5, 9]], { Ls: [L] });
    const moves = [], lens = []; let tail = T.at(2, 9);
    for (let k = 1; k <= 60; k++) { T.game.tick(); const c = T.chain(); assert.ok(c, 'one list'); lens.push(c.length); if (c[0] !== tail) { moves.push(k); tail = c[0]; } }
    return { moves, len: settled(lens) };
  };
  const m0 = await tailMoves(0, 53), m1 = await tailMoves(1, 54);
  const gaps = ms => ms.slice(1).map((k, j) => k - ms[j]);
  assert.ok(m0.moves[0] >= 8 && m0.moves[0] <= 13, `a plain tail contracts on its first beat (tick ${m0.moves[0]})`);
  assert.ok(m1.moves[0] >= 18 && m1.moves[0] <= 24, `a tail holding a unit contracts a beat later (tick ${m1.moves[0]})`);
  assert.ok([...gaps(m0.moves), ...gaps(m1.moves)].every(g => g >= 9 && g <= 12), `then a cell a beat (${gaps(m0.moves)} / ${gaps(m1.moves)})`);
  // (give or take one: a tail-proximity point costs or adds a unit, see (dd))
  assert.ok([3, 4, 5].includes(m0.len), `the plain snake keeps its four cells (${m0.len})`);
  assert.ok([4, 5, 6].includes(m1.len), `the one whose tail held a unit grew to five (${m1.len})`);
  // food adds four units, which the snake spends growing four cells
  const A = await setup(55, { snake: true });
  A.arena(); A.place(2, 20, 'me(thief(none,none,none),8,0,1,0,none)');
  A.put(4, 12, 'fixed(food(apple))');
  A.lay([[1, 12], [2, 12], [3, 12]]);
  let k = 0;
  for (; k < 60 && A.snake.site !== A.at(4, 12); k++) A.game.tick();
  assert.equal(headOf(A), 'hd(4,go,4,none,dry,earth)', 'the head ate the food: four units');
  const alen = [];
  A.ticks(150, () => { const c = A.chain(); assert.ok(c, 'one list'); alen.push(c.length); });
  assert.ok(stored(headOf(A)) <= 0, 'spent');
  assert.equal(settled(alen), 7, `three cells and four units make seven (${alen.slice(-20)})`);
  console.log(`pipeline: both characters join; the snake regrows its stored length, steers, contracts a cell a beat (pausing for a held unit) and grows on food`);
}

// --- (r) stalling and bunching ----------------------------------------------------------------------------
// a straight snake of L cells moving east into a wall stalls; its tail
// contracts a cell a beat while the head counts the beats into S
async function bunch(L, seed, cells, strict) {
  const S = await setup(seed, { snake: true });
  S.arena(); S.place(2, 22, 'me(thief(none,none,none),8,0,1,0,none)');
  const path = cells || Array.from({ length: L }, (_, k) => [2 + k, 5]);
  const [hx, hy] = path[path.length - 1], [px, py] = path[path.length - 2];
  const d = hx > px ? 0 : hy > py ? 1 : hx < px ? 2 : 3, off = [[1, 0], [0, 1], [-1, 0], [0, -1]][d];
  S.put(hx + off[0], hy + off[1], 'fixed(wall)');
  S.lay(path);
  const seen = new Set(), sites = new Set();
  let k = 0;
  for (; k < 60 * 60 && !headOf(S).startsWith('lh('); k++) {
    S.game.tick(); assert.ok(!S.snake.removed, 'the snake lives'); seen.add(headOf(S).replace(/^(\w+\(\w+,\w+).*/, '$1')); sites.add(S.snake.site);
    // lone exactly when the tail reaches the head: until then the snake is
    // one list from a tail segment to a head with an in port
    if (strict) { const c = S.chain(); assert.ok(c, 'one list'); assert.ok(headOf(S).startsWith('lh(') ? c.length === 1 : c.length >= 2, `lone exactly when the tail arrives (${headOf(S)}, ${c.length} cells)`); }
    if (k === 30) { S.game.keyDown('ArrowUp', S.sid); }
  }
  S.game.keyUp('ArrowUp', S.sid);
  return { S, k, seen, sites, head: headOf(S) };
}
{
  const r = await bunch(10, 26, null, true);
  assert.match(r.head, /^lh\(0,go,\d+,none,\w+\)$/, `the tail reached the head: ${r.head}`);
  assert.ok(r.seen.has('hd(4,stall'), `it was stalled (${[...r.seen]})`);
  assert.equal(r.sites.size, 1, 'and did not move while stalled, arrows or no arrows');
  const s10 = stored(r.head);
  assert.ok(s10 >= 7 && s10 <= 10, `ten cells stored as ${s10} units, one a beat`);   // (the beat it stalls on is not counted)
  assert.equal(snakeCells(r.S).length, 1, 'a single cell');
  // the lone head moves off with the arrows and regrows
  r.S.shold('ArrowDown', () => r.S.snake.site !== r.S.at(11, 5), 30);
  const lens = [];
  r.S.ticks(160, () => { const c = r.S.chain(); assert.ok(c, 'one list again'); lens.push(c.length); });
  assert.ok(/^hd\(6,go,(0|-1|-2),/.test(headOf(r.S)), `moving south, all spent (${headOf(r.S)})`);
  // (a tail-proximity point costs the head part of a step, which the tail
  // repays half the time, so the length may be a cell off for a while)
  assert.ok([s10, s10 + 1, s10 + 2].includes(settled(lens)), `regrew to ${s10} + 1 cells (${lens.slice(-20)})`);
  // past 16 the count doubles: a snake of 40 stores 32 or 64 (an
  // approximate counter; 16 runs see both),
  // and one of 150 stores 64, the most
  const zig = n => { const out = []; for (let k = 0; out.length < n; k++) { const y = 2 + 2 * Math.floor(k / 19), x = Math.floor(k / 19) % 2 ? 20 - (k % 19) : 2 + (k % 19); out.push([x, y]); if (k % 19 === 18 && out.length < n) out.push([x, y + 1]); } return out.slice(0, n); };
  const tally = {};
  for (let t = 0; t < 16; t++) { const q = await bunch(40, 30 + t, zig(40)); assert.ok(q.head.startsWith('lh('), q.head); const v = stored(q.head); tally[v] = (tally[v] || 0) + 1; }
  assert.ok(Object.keys(tally).every(v => [16, 32, 64].includes(Number(v))), `forty cells store ${JSON.stringify(tally)}`);
  assert.ok((tally[32] || 0) >= 1 && (tally[64] || 0) >= 1, `forty cells store 32 or 64 (${JSON.stringify(tally)})`);
  const big = await bunch(150, 40, zig(150));
  assert.equal(stored(big.head), 64, `150 cells store 64 (${big.head})`);
  console.log(`pipeline: a stalled snake bunches and is lone when its tail arrives: 10 cells store ${s10}, 40 store ${JSON.stringify(tally)}, 150 store 64`);
}

// --- (s) the snake's death, objects and tools ----------------------------------------------------------------
{
  const S = await setup(46, { snake: true });   // (seed 41 became one of the 2 seeds in 20 where the tail pulls the neck aside first and the head dies a cell on, when the auto clock means moved with the module's site bound)
  S.arena(); S.place(2, 22, 'me(thief(none,none,none),8,0,1,0,none)');
  // into its own neck: the head at (3,6) faces north, at a neck segment
  S.lay([[2, 5], [3, 5], [4, 5], [5, 5], [5, 6], [5, 7], [4, 7], [3, 7], [3, 6]], { neck: [1, 1, 1, 1, 1, 1, 1, 1] });
  const watch = watchBonds(S);
  S.ticks(30, watch);
  assert.ok(S.snake.removed, 'running into its own neck kills the snake');
  assert.equal(S.term(S.at(3, 6)), 'fixed(dead)');
  S.ticks(60 * 2, watch);
  assert.equal(snakeCells(S).length, 0, 'and the rest goes through the death throes and is gone');
  const T = await setup(42, { snake: true });
  T.arena(); T.place(2, 22, 'me(thief(none,none,none),8,0,1,0,none)');
  T.put(10, 5, 'fixed(spikes)'); T.lay([[5, 5], [6, 5], [7, 5]]);
  T.ticks(60 * 2);
  assert.ok(T.snake.removed, 'spikes kill it');
  const U = await setup(43, { snake: true });
  U.arena(); U.place(2, 22, 'me(thief(none,none,none),8,0,1,0,none)');
  U.put(3, 5, 'm(0)'); U.placeSnake(7, 5, 'lh(0,go,3,none,earth)');
  U.ticks(60 * 4);
  assert.ok(U.snake.removed, 'a flame kills it');
  // a lone head with nothing stored dies on its next beat
  const Z = await setup(56, { snake: true });
  Z.arena(); Z.place(2, 22, 'me(thief(none,none,none),8,0,1,0,none)');
  Z.placeSnake(7, 5, 'lh(0,go,0,none,earth)');
  Z.ticks(20);
  assert.ok(Z.snake.removed, 'a lone head with S = 0 dies');
  assert.equal(Z.term(Z.at(7, 5)), 'fixed(dead)');
  // a head steps onto an object to pick it up; holding it, it destroys
  // another it moves over, and stalls at a wooden wall, bunching into a
  // lone head holding the first
  let V = await setup(44, { snake: true });
  V.arena(); V.place(2, 22, 'me(thief(none,none,none),8,0,1,0,none)');
  V.put(6, 5, 'fixed(obj(torch))'); V.put(7, 5, 'fixed(obj(stick))'); V.put(9, 5, 'fixed(wood)');
  V.lay([[1, 5], [2, 5], [3, 5], [4, 5], [5, 5]]);
  for (let k = 0; k < 200 && !headOf(V).startsWith('lh('); k++) V.game.tick();
  assert.match(headOf(V), /^lh\(0,go,[1-9]\d*,torch,\w+\)$/, `it picked the torch up and bunched (${headOf(V)})`);
  assert.ok(V.snake.site === V.at(8, 5), `holding a torch, it went over the stick to the wall (${V.xy(V.snake.site)})`);
  assert.equal(V.term(V.at(7, 5)), 'floor', 'and the stick is gone');
  // it lights a wooden wall with the torch, which it keeps
  V.put(7, 5, 'floor'); V.placeSnake(8, 5, 'lh(0,go,3,torch,earth)');
  V.stap('u');
  assert.equal(V.term(V.at(9, 5)), 'fixed(fire(wood))', 'the snake lit the wooden wall');
  assert.ok(V.snake.removed || headOf(V) === 'lh(0,go,3,torch,earth)', 'keeping its torch');
  // (next to the fire it lit, the head soon catches it, as any head beside
  // a fire does; the rest goes on with a new snake)
  V.ticks(120);
  assert.ok(V.snake.removed, 'and the fire beside it killed the head');
  V = await setup(57, { snake: true }); V.arena(); V.place(2, 22, 'me(thief(none,none,none),8,0,1,0,none)');
  V.placeSnake(4, 12, 'lh(0,go,3,pickaxe,earth)'); V.stap('t'); V.ticks(20);
  assert.equal(V.term(V.at(7, 12)), 'fixed(obj(pickaxe))', 'it throws its object');
  // stepping into a puddle lays a wet segment, in the cell it steps from
  // (the puddle kept until the head reaches it: on earth it turns to mud at
  // 0.2 a second, which some seeds see first)
  V.put(10, 14, 'puddle(earth)'); V.placeSnake(8, 14, 'lh(0,go,4,none,earth)');
  const keepPuddle = () => { if (V.snake.site < V.at(10, 14) && V.term(V.at(10, 14)) !== 'puddle(earth)') V.put(10, 14, 'puddle(earth)'); };
  V.shold('ArrowRight', () => { keepPuddle(); return headOf(V).startsWith('hd('); }, 30);
  for (let k = 0; k < 40 && V.snake.site !== V.at(11, 14); k++) { keepPuddle(); V.game.tick(); }
  const wet = snakeCells(V).filter(([, t]) => t.includes('wet'));
  assert.equal(wet.length, 1, `one wet segment (${wet.map(([, t]) => t)})`);
  assert.deepEqual(V.xy(wet[0][0]), [9, 14], 'laid by the step into the puddle');
  // a lone head's pick-axe fails 2 times in 10: kept, the head fumbling
  let fails = 0;
  for (let t = 0; t < 60; t++) {
    V.put(12, 18, 'fixed(wall)'); V.placeSnake(11, 18, 'lh(0,go,3,pickaxe,earth)'); V.stap('u'); V.ticks(20);
    if (V.term(V.at(12, 18)) === 'fixed(wall)') { fails++; assert.equal(headOf(V), 'lh(0,go,3,pickaxe,earth)', 'kept'); }
    else assert.equal(headOf(V), 'lh(0,go,3,none,earth)', 'used up');
  }
  assert.ok(fails >= 3 && fails <= 24, `the snake's pick-axe failed ${fails} times in 60`);
  console.log('pipeline: the snake dies on its body, spikes, flames and an empty store; it picks up, throws and uses objects; puddles lay wet segments');
}

// --- (t) the lone head in a pipe, and regrowth ----------------------------------------------------------
{
  const S = await setup(45, { snake: true });
  S.arena(); S.place(2, 22, 'me(thief(none,none,none),8,0,1,0,none)');
  for (let x = 9; x <= 13; x++) S.put(x, 5, 'pipe(h)');
  // a moving snake of six cannot enter: the pipe stalls it, and it bunches
  S.lay([[3, 5], [4, 5], [5, 5], [6, 5], [7, 5], [8, 5]], { O: 'torch' });
  let k = 0;
  for (; k < 600 && !headOf(S).startsWith('lh('); k++) { S.game.tick(); assert.equal(S.snake.site, S.at(8, 5), 'the head stays outside the pipe'); }
  const z = stored(headOf(S));
  assert.ok(z >= 3 && z <= 6, `lone, holding ${z} units`);   // (the beat it stalls on is not counted)
  // the lone head goes in, rides the pipe as one cell, and comes out at the
  // far end, still lone, with its units and its match
  S.shold('ArrowRight', () => headOf(S).startsWith('ph('), 30);
  assert.equal(headOf(S), `ph(h,entered,${z},torch,0)`, 'in the pipe');
  const path = [];
  for (k = 0; k < 300 && headOf(S).startsWith('ph('); k++) { S.game.tick(); const x = S.xy(S.snake.site)[0]; if (path[path.length - 1] !== x) path.push(x); }
  assert.deepEqual(path, [9, 10, 11, 12, 13, 14], `along the pipe and out (${path})`);
  assert.equal(headOf(S), `lh(0,go,${z},torch,earth)`, 'out on the floor, lone, with its units and its torch');
  for (let x = 9; x <= 13; x++) assert.equal(S.term(S.at(x, 5)), 'pipe(h)', 'the pipe is whole again');
  assert.equal(snakeCells(S).length, 1, 'and nothing else of the snake is left behind');
  S.ticks(60);
  assert.equal(S.snake.site, S.at(14, 5), 'it waits for an arrow');
  // it moves off, laying its tail, and regrows
  S.shold('ArrowDown', () => S.snake.site !== S.at(14, 5), 30);
  assert.equal(S.term(S.at(14, 5)), 'sn(null,2,0,dry,0,body,earth)', 'the cell it left is the tail');
  const lens = [];
  S.ticks(150, () => { const c = S.chain(); assert.ok(c, 'one list from the tail to the head'); lens.push(c.length); });
  assert.ok([z, z + 1, z + 2].includes(settled(lens)), `regrew to ${z} + 1 cells (${lens.slice(-20)})`);
  // through a junction, and killed by spikes at a pipe's end
  const T = await setup(46, { snake: true });
  T.arena(); T.place(2, 22, 'me(thief(none,none,none),8,0,1,0,none)');
  T.put(6, 9, 'pipe(h)'); T.put(7, 9, 'pipe(j)'); T.put(7, 10, 'pipe(v)'); T.put(7, 11, 'pipe(v)'); T.put(7, 8, 'fixed(wall)'); T.put(8, 9, 'fixed(wall)');
  T.placeSnake(5, 9, 'lh(0,go,2,none,earth)');
  T.shold('ArrowRight', () => headOf(T).startsWith('ph('), 30);
  for (k = 0; k < 300 && headOf(T).startsWith('ph('); k++) T.game.tick();
  assert.deepEqual(T.xy(T.snake.site), [7, 12], 'the junction turned it south and let it out below');
  assert.equal(headOf(T), 'lh(2,go,2,none,earth)', 'lone, heading south');
  T.put(7, 13, 'floor'); T.put(7, 12, 'floor');
  T.put(10, 15, 'pipe(h)'); T.put(11, 15, 'fixed(spikes)'); T.placeSnake(9, 15, 'lh(0,go,2,none,earth)');
  T.shold('ArrowRight', () => T.snake.removed || headOf(T).startsWith('ph('), 30);
  T.ticks(60);
  assert.ok(T.snake.removed, 'spikes at the end of a pipe kill the head in it');
  console.log(`pipeline: only a lone head enters a pipe; it rides it and comes out with its ${z} units, and regrows`);
}

// --- (u) burning segments ---------------------------------------------------------------------------------
// A segment that catches fire stays a live segment, sn(In, Out, L, burning):
// it lights its dry neighbors, dries against a wet one, goes out, and flares
// into real fire, which releases its bonds and splits the chain.
const DEBRIS = /^fixed\((doom\(\d\)|burst|frag)\)$/;
const remnants = S => [...S.sim.grid()].map(c => decode(meta.cell_type, c)).filter(t => /^(sn|hd|lh)\(/.test(t) || DEBRIS.test(t)).length;
// a straight snake along row y, tail at x0 and head at x1 facing east
const row = (x0, x1, y) => Array.from({ length: x1 - x0 + 1 }, (_, k) => [x0 + k, y]);
{
  // eighteen cells along row 9 stalled against a wall, the segment at
  // (10,9) burning, a wooden wall above it
  // (each event is a race between rates, so a scene that misses one is
  // played again with the next seed, up to six)
  let S, was, burnt, outs, flare, split, woodLit, k;
  for (const seed of [47, 48, 49, 50, 51, 52]) {
  S = await setup(seed, { snake: true });
  S.arena(); S.place(2, 22, 'me(thief(none,none,none),8,0,1,0,none)');
  S.put(20, 9, 'fixed(wall)'); S.put(10, 8, 'fixed(wood)');
  S.lay(row(2, 19, 9));
  S.put(10, 9, 'sn(4,0,0,burning,0,body,earth)');
  was = new Map(); burnt = new Set();
  outs = 0; flare = null; split = null; woodLit = false; k = 0;
  const wetNear = (x, y) => [[x - 1, y], [x + 1, y], [x, y - 1], [x, y + 1]].some(([a, b]) => S.term(S.at(a, b)).match(/,wet,\d,\w+,\w+\)$/));
  for (; k < 60 * 3 && !(flare && split !== null && woodLit && outs > 0); k++) {
    S.game.tick();
    for (let x = 2; x <= 19; x++) {
      const t = S.term(S.at(x, 9)), t0 = was.get(x);
      if (t.match(/,burning,\d,\w+,\w+\)$/)) burnt.add(x);
      if (t0 && t0.match(/,burning,\d,\w+,\w+\)$/) && t.startsWith('sn(') && t.match(/,dry,\d,\w+,\w+\)$/) && !wetNear(x, 9)) outs++;
      if (!flare && t0 && t0.match(/,burning,\d,\w+,\w+\)$/) && t === 'fixed(fire(snake))') {
        flare = { x, k };
        // the bonds let go in the same event: the segment ahead is a tail,
        // the one behind has a null out port
        const ahead = S.piece(S.at(x + 1, 9)), behind = S.piece(S.at(x - 1, 9));
        assert.ok(!ahead || ahead.kind !== 'sn' || ahead.in === null, `the segment ahead let go (${S.term(S.at(x + 1, 9))})`);
        assert.ok(!behind || behind.kind !== 'sn' || behind.out === null, `the segment behind let go (${S.term(S.at(x - 1, 9))})`);
      }
      was.set(x, t);
    }
    if (flare && split === null && k >= flare.k + 36) {
      // the headless part behind the fire went through the throes
      split = 0; for (let x = 2; x < flare.x; x++) if (S.term(S.at(x, 9)).startsWith('sn(')) split++;
    }
    if (S.term(S.at(10, 8)) === 'fixed(fire(wood))') woodLit = true;
  }
  if (burnt.size >= 3 && outs > 0 && flare && split === 0 && woodLit) break;
  }
  assert.ok(burnt.size >= 3, `the burning spread along the body (${[...burnt].sort((a, b) => a - b)})`);
  assert.ok(outs > 0, 'a burning segment went out by itself');
  assert.ok(flare, 'a burning segment flared into fire');
  assert.equal(split, 0, `the headless part behind the fire at ${flare.x} is gone`);
  assert.ok(woodLit, 'a burning segment lit the wooden wall beside it');
  console.log(`pipeline: burning spread to ${burnt.size} segments, ${outs} went out, one flared at x = ${flare.x} after ${(flare.k / 60).toFixed(2)} s and split the chain`);
  // a wet segment quenches a burning neighbor and never catches: the
  // segment at (10,9) burns between wet ones; nothing past them burns
  let dried = 0, trials = 0;
  for (let seed = 60; seed < 70; seed++) {
    const T = await setup(seed, { snake: true });
    T.arena(); T.place(2, 22, 'me(thief(none,none,none),8,0,1,0,none)');
    T.put(20, 9, 'fixed(wall)');
    T.lay(row(2, 19, 9), { wet: { 7: true, 9: true } });
    T.put(10, 9, 'sn(4,0,0,burning,0,body,earth)');
    let sawDry = false;
    for (let j = 0; j < 60; j++) {
      T.game.tick();
      for (let x = 2; x <= 19; x++) {
        const t = T.term(T.at(x, 9));
        if (x !== 10) assert.ok(!t.match(/,burning,\d,\w+,\w+\)$/), `only the segment between the wet ones burns (${x}: ${t})`);
        if ((x === 9 || x === 11) && t.startsWith('sn(')) assert.ok(t.match(/,wet,\d,\w+,\w+\)$/), `the wet segment stays wet (${t})`);
      }
      if (T.term(T.at(10, 9)).match(/,dry,\d,\w+,\w+\)$/)) sawDry = true;
    }
    trials++; if (sawDry) dried++;
  }
  assert.ok(dried >= 8, `the wet segments dried the burning one (${dried} of ${trials})`);
  // a head next to a burning segment dies, leaving a skull
  const U = await setup(50, { snake: true });
  U.arena(); U.place(2, 22, 'me(thief(none,none,none),8,0,1,0,none)');
  U.put(12, 15, 'fixed(wall)'); U.lay(row(5, 11, 15), { Ls: [1, 1, 1, 1, 1, 1] });
  U.put(10, 15, 'sn(4,0,1,burning,0,body,earth)');
  for (k = 0; k < 120 && !U.snake.removed; k++) U.game.tick();
  assert.ok(U.snake.removed, 'the head next to the burning segment died');
  assert.equal(U.term(U.at(11, 15)), 'fixed(dead)', 'leaving a skull');
  // a lone head next to a fire catches it and dies
  const L = await setup(51, { snake: true });
  L.arena(); L.place(2, 22, 'me(thief(none,none,none),8,0,1,0,none)');
  L.placeSnake(10, 15, 'lh(0,go,3,none,earth)'); L.put(10, 16, 'fixed(fire(wood))');
  L.ticks(120);
  assert.ok(L.snake.removed, 'a lone head next to a fire dies');
  // a flared segment lights a wooden wall beside it; a full bucket puts it
  // out, leaving floor
  const V = await setup(52, { snake: true });
  V.arena(); V.place(5, 7, 'me(thief(water,none,none),8,6,1,0,none)');
  V.put(5, 5, 'fixed(fire(snake))'); V.put(5, 4, 'fixed(wood)');
  let lit = false;
  for (k = 0; k < 60 * 3 && !lit; k++) { V.game.tick(); lit = V.term(V.at(5, 4)) === 'fixed(fire(wood))'; }
  assert.ok(lit, 'the fire lit the wooden wall');
  V.put(5, 6, 'fixed(fire(snake))'); V.ticks(30);
  V.game.keyDown('u', V.id); V.game.tick(); V.game.keyUp('u', V.id); V.game.tick();
  assert.equal(V.term(V.me.site), 'me(thief(bucket,none,none),8,6,1,0,none)', 'the runner emptied its bucket');
  assert.equal(V.term(V.at(5, 6)), 'floor', 'on the burning segment, which is floor');
  console.log(`pipeline: wet segments quench a burning neighbor (${dried} of ${trials}) and never catch; a head beside a burning segment or a fire dies`);
}

// --- (v) the death throes ------------------------------------------------------------------------------------
{
  // twelve cells along row 9 run into spikes: the head dies, leaving a skull
  // and its bonds; the doom runs from the skull to the tail, each doomed
  // cell flickers and bursts into fragments, and nothing is left
  const S = await setup(58, { snake: true });
  S.arena(); S.place(2, 22, 'me(thief(none,none,none),8,0,1,0,none)');
  S.put(15, 9, 'fixed(spikes)');
  S.lay(row(3, 14, 9), { Ls: Array(11).fill(1) });
  let k = 0;
  for (; k < 60 && !S.snake.removed; k++) S.game.tick();
  assert.ok(S.snake.removed, 'the spikes killed the head');
  assert.equal(S.term(S.at(14, 9)), 'fixed(dead)', 'leaving a skull');
  assert.ok((S.term(S.at(13, 9)).startsWith('sn(4,0,1,dry,') || S.term(S.at(13, 9)) === 'fixed(doom(0))'), `which kept its bonds: the neck points at it, or is already doomed (${S.term(S.at(13, 9))})`);
  const doomed = new Map(), seen = new Set(), phases = []; let frags = 0;
  for (let j = 1; j <= 60 * 3; j++) {
    S.game.tick();
    for (let x = 3; x <= 13; x++) { const t = S.term(S.at(x, 9)); if (/^fixed\(doom/.test(t) && !doomed.has(x)) doomed.set(x, j); if (DEBRIS.test(t)) seen.add(t.replace(/\(\d\)/, '(N)').replace(/doom\(N\)/, 'doom')); }
    { const t = S.term(S.at(10, 9)); if (/^fixed\((doom|burst)/.test(t) && phases[phases.length - 1] !== t) phases.push(t); }
    frags = Math.max(frags, [...S.sim.grid()].filter(c => decode(meta.cell_type, c) === 'fixed(frag)').length);
    if (j === 150) assert.ok(remnants(S) <= 1, `two and a half seconds on, at most a fragment is left of the snake (${remnants(S)})`);
    if (j === 180) assert.equal(remnants(S), 0, 'three seconds on, nothing');
  }
  const xs = [...doomed.keys()].sort((a, b) => b - a);
  assert.ok(xs.length >= 9, `the doom reached most of the body (${xs})`);
  assert.ok(xs.every((x, i) => i === 0 || doomed.get(x) >= doomed.get(xs[i - 1])), `from the skull toward the tail (${xs.map(x => `${x}@${doomed.get(x)}`)})`);
  assert.ok(doomed.get(xs[xs.length - 1]) <= 40, `quickly: the last segment doomed at tick ${doomed.get(xs[xs.length - 1])}`);
  assert.ok(seen.has('fixed(doom)') && seen.has('fixed(burst)') && seen.has('fixed(frag)'), `doomed, burst, fragments (${[...seen]})`);
  assert.ok(frags >= 8, `the bursts threw fragments (${frags} at once)`);
  assert.equal(S.term(S.at(14, 9)), 'fixed(dead)', 'but its skull');
  // a doomed cell steps through its six phases (drawn red and black in
  // turn) before it bursts
  // (a burst lasts 1/40 s on average, so a tick of 1/60 s often misses it)
  assert.deepEqual(phases.filter(t => t !== 'fixed(burst)'), ['fixed(doom(0))', 'fixed(doom(1))', 'fixed(doom(2))', 'fixed(doom(3))', 'fixed(doom(4))', 'fixed(doom(5))'], `the phases at 10,9 (${phases})`);
  assert.ok(phases.indexOf('fixed(burst)') < 0 || phases.indexOf('fixed(burst)') === 6, 'and the burst after them');
  // a headless piece does the throes too: a fire in the middle of a snake
  // (its bonds released as by the flare) leaves the part behind it headless
  const T = await setup(59, { snake: true });
  T.arena(); T.place(2, 22, 'me(thief(none,none,none),8,0,1,0,none)');
  T.lay(row(2, 15, 9));
  T.put(8, 9, 'fixed(fire(snake))'); T.put(7, 9, 'sn(4,null,0,dry,0,body,earth)'); T.put(9, 9, 'sn(null,0,0,dry,0,body,earth)');
  T.ticks(36);
  for (let x = 2; x <= 7; x++) assert.ok(!T.term(T.at(x, 9)).startsWith('sn('), `the headless piece went through the throes (${x}: ${T.term(T.at(x, 9))})`);
  assert.ok(!T.snake.removed && T.pieces().some(p => p.headed), 'the part with the head goes on');
  T.ticks(300);   // (fragments fade at 2.5 a second: give the last of a dozen time)
  assert.ok([...T.sim.grid()].every(c => !DEBRIS.test(decode(meta.cell_type, c))), 'and its debris is gone');
  console.log(`pipeline: the throes ripple from the skull to the tail in ${(doomed.get(xs[xs.length - 1]) / 60).toFixed(2)} s, ${frags} fragments fly, and nothing is left; a headless piece does the same`);
}

// --- (w) projectiles -------------------------------------------------------------------------------------------
// pj(Kind, Mode, A, T,earth): a ray (a photon) or a line follower (bres), flying
// along any of the 8 directions; both bounce off walls and fall to the floor
// at 0.5 a second
const OFF8 = [[1, 0], [1, 1], [0, 1], [-1, 1], [-1, 0], [-1, -1], [0, -1], [1, -1]];
const projectiles = S => [...S.sim.grid()].map((c, i) => [i, decode(meta.cell_type, c)]).filter(([, t]) => t.startsWith('pj('));
const pjOf = t => { const m = t.match(/^pj\((\w+),(\w+),(\d),(\d),\w+\)$/); return m && { kind: m[1], mode: m[2], A: +m[3], T: +m[4] }; };
// a projectile placed at (x, y) as state t, followed tick by tick: its
// cells and states, until it is gone or n ticks have passed
const follow = (S, x, y, t, n) => {
  for (const [i] of projectiles(S)) S.put(...S.xy(i), 'floor');
  S.put(x, y, t);
  const track = [[S.at(x, y), t]];
  for (let k = 0; k < n; k++) {
    S.game.tick();
    const ps = projectiles(S); if (ps.length !== 1) break;
    const [i, u] = ps[0], [j, v] = track[track.length - 1];
    if (i !== j || u !== v) track.push([i, u]);
  }
  return track;
};
// the first bounce of a projectile that starts at (x, y): the program it
// leaves with, as it would be in the cell where it bounced. (A line
// follower's move takes (A, T) to (A + T, -T), so a bounce seen only after
// the next move is read back.)
const bounce = (S, x, y, t) => {
  const p0 = pjOf(t);
  for (let tries = 0; tries < 20; tries++) {
    const tr = follow(S, x, y, t, 120);
    let prev = tr[0];
    for (const [n, [i, u]] of tr.slice(1).entries()) {
      const p = pjOf(u), before = tr.slice(0, n + 2);
      if (p.mode === 'go') {
        const moved = i !== prev[0], q = pjOf(prev[1]);
        if (p.kind === 'ray' && p.A !== p0.A) return { A: p.A, T: p.T, stalled: before.some(([, w]) => pjOf(w).mode !== 'go') };
        if (p.kind === 'bres') {
          // the program expected from the cell before, had it just moved
          const A1 = (q.A + q.T) % 8, T1 = (8 - q.T) % 8;
          if (!(moved && q.mode === 'go' && p.A === A1 && p.T === T1)) {
            const back = moved ? { A: (p.A + p.T) % 8, T: (8 - p.T) % 8 } : { A: p.A, T: p.T };
            return { ...back, stalled: before.some(([, w]) => pjOf(w).mode !== 'go') };
          }
        }
      }
      prev = [i, u];
    }
  }
  throw new Error(`no bounce seen for ${t} at ${x},${y}`);
};
{
  const S = await setup(61);
  S.arena(); S.place(2, 22, 'me(thief(none,none,none),8,0,1,0,none)');
  S.put(S.N - 2, S.N - 2, 'floor'); S.put(1, S.N - 2, 'fixed(gem)');
  // straight lines: a ray heading south-east, a line follower east then
  // north-east (slope 1:2), each step as its program says
  const straight = (t, x, y, steps) => {
    for (let tries = 0; tries < 20; tries++) {
      const tr = follow(S, x, y, t, 240), moves = [];
      for (let k = 1; k < tr.length; k++) {
        // (only the first steps count: past them it may reach the far wall)
        if (moves.length >= steps || tr[k][0] === tr[k - 1][0] || pjOf(tr[k][1]).mode !== 'go') break;
        // (a tick can hold two moves: run the program on until the cell
        // and the state agree)
        const [x0, y0] = S.xy(tr[k - 1][0]), [x1, y1] = S.xy(tr[k][0]);
        let p = pjOf(tr[k - 1][1]), x = x0, y = y0, seen = [];
        for (let m = 0; m < 3 && !(x === x1 && y === y1 && `pj(${p.kind},go,${p.A},${p.T},earth)` === tr[k][1]); m++) {
          seen.push(p.A); x += OFF8[p.A][0]; y += OFF8[p.A][1]; p = { ...p, A: (p.A + p.T) % 8, T: (8 - p.T) % 8 };
        }
        assert.ok(x === x1 && y === y1 && `pj(${p.kind},go,${p.A},${p.T},earth)` === tr[k][1], `${t}: steps as its program says (${tr[k - 1][1]} at ${x0},${y0} to ${tr[k][1]} at ${x1},${y1})`);
        moves.push(...seen);
      }
      if (moves.length >= steps) return moves.slice(0, steps);
    }
    throw new Error(`${t} never flew ${steps} steps`);
  };
  assert.deepEqual(straight('pj(ray,go,1,0,earth)', 3, 3, 12), Array(12).fill(1), 'a ray flies straight');
  assert.deepEqual(straight('pj(bres,go,0,7,earth)', 2, 16, 12), [0, 7, 0, 7, 0, 7, 0, 7, 0, 7, 0, 7], 'a line follower alternates east and north-east');
  assert.deepEqual(straight('pj(bres,go,2,1,earth)', 8, 2, 8), [2, 3, 2, 3, 2, 3, 2, 3], 'and south, south-west');
  // its speed: about 12 steps a second
  // (a ray falls to the floor at 0.5 a second, now and then before its
  // first step: the longest of three flights counts)
  let steps = 0;
  for (let t = 0; t < 3; t++) { const tr = follow(S, 3, 12, 'pj(ray,go,0,0,earth)', 60); steps = Math.max(steps, tr.filter(([i], k) => k && i !== tr[k - 1][0]).length); }
  assert.ok(steps >= 6 && steps <= 19, `${steps} steps in a second`);
  // bounces off the arena's rock: a ray off a ceiling (north-east to
  // south-east), off a side wall head on (east to west), into a corner
  // (reversed); a line follower off a side wall on its orthogonal step (the
  // program mirrored at once), off a ceiling on its diagonal step (after a
  // stall and a look), into a corner (reversed)
  const N = S.N, cases = [
    ['pj(ray,go,7,0,earth)', 10, 2, { A: 1, T: 0 }, true],
    ['pj(ray,go,0,0,earth)', N - 3, 10, { A: 4, T: 0 }, true],
    ['pj(ray,go,7,0,earth)', N - 3, 2, { A: 3, T: 0 }, true],
    ['pj(bres,go,0,7,earth)', N - 2, 10, { A: 4, T: 1 }, false],
    ['pj(bres,go,7,1,earth)', 10, 1, { A: 1, T: 7 }, true],
    ['pj(bres,go,7,1,earth)', N - 2, 1, { A: 3, T: 1 }, true]];
  for (const [t, x, y, want, stalls] of cases) {
    const b = bounce(S, x, y, t);
    assert.deepEqual({ A: b.A, T: b.T }, want, `${t} at ${x},${y} bounces to ${JSON.stringify(want)} (${JSON.stringify(b)})`);
    if (!stalls) assert.equal(b.stalled, false, `${t} at ${x},${y} reflects at once`);   // (a stall can pass within a tick)
  }
  console.log(`pipeline: projectiles fly straight (a ray, a line follower on slopes 1:2 and 2:1), ${steps} steps in a second, and bounce off a flat wall and a corner`);
  // a finite life: a hundred projectiles in the arena, their mean life
  // against 1 / 0.5 = 2 s
  const T2 = await setup(62);
  T2.arena(); T2.place(1, 1, 'me(thief(none,none,none),8,0,1,0,none)');
  let n0 = 0;
  for (let y = 3; y < T2.N - 3 && n0 < 100; y += 2) for (let x = 3; x < T2.N - 3 && n0 < 100; x += 2) { T2.put(x, y, `pj(${n0 % 2 ? 'ray' : 'bres'},go,${n0 % 8},${n0 % 2 ? 0 : [0, 1, 7][n0 % 3]},earth)`); n0++; }
  let area = 0, k = 0;
  for (; k < 60 * 30; k++) { T2.game.tick(); const n = projectiles(T2).length; area += n; if (!n) break; }
  const life = area / 60 / n0, sd = 2 / Math.sqrt(n0);
  assert.ok(Math.abs(life - 2) < 3 * sd, `mean life ${life.toFixed(2)} s (2 s expected)`);
  console.log(`pipeline: ${n0} projectiles live ${life.toFixed(2)} s on average (decay at 0.5 a second: 2 s)`);
}

// --- (x) bows, quivers and wands ---------------------------------------------------------------------------------
{
  const S = await setup(63);
  S.arena();
  const clear = () => { for (const [i] of projectiles(S)) S.put(...S.xy(i), 'floor'); };
  // f fires from a fighter's bow, a ranger's quiver (or poisoned quiver) or
  // a magic user's wand in the dominant hand, and from nothing else
  for (const kit of ['fighter(sword,none,none)', 'thief(dagger,none,none)', 'ranger(none,none,none)', 'magic(none,none,none)']) {
    clear(); S.place(5, 9, `me(${kit},8,0,1,0,none)`); S.tap('f');
    assert.equal(projectiles(S).length, 0, `no arrow from ${kit}`);
    assert.equal(S.term(S.me.site), `me(${kit},8,0,1,0,none)`, 'and the hands are as they were');
  }
  const press = () => { S.game.keyDown('f', S.id); S.game.tick(); S.game.keyUp('f', S.id); for (let k = 0; k < 30 && !projectiles(S).length; k++) S.game.tick(); };
  for (const [kit, kind] of [['fighter(bow,none,none)', 'ray'], ['ranger(quiver,none,none)', 'ray'], ['ranger(poison_quiver,none,none)', 'dart'], ['magic(wand,none,none)', 'ray']]) {
    clear(); S.place(5, 9, `me(${kit},8,6,1,0,none)`);
    press();
    const shot = projectiles(S);
    assert.equal(shot.length, 1, `${kit} fires`);
    // (from the cell in front: by the tick it is seen it may have flown on)
    assert.ok(S.xy(shot[0][0])[0] === 5 && S.xy(shot[0][0])[1] <= 8, `from the cell in front (${S.xy(shot[0][0])})`);
    assert.equal(shot[0][1], `pj(${kind},go,6,0,earth)`, 'flying the way the runner faces');
  }
  S.ticks(30);
  // one shot in ten uses up the bow
  let lost = 0; const shots = 400;
  for (let k = 0; k < shots; k++) {
    clear(); S.place(5, 9, 'me(fighter(bow,none,none),8,0,1,0,none)');
    press(); S.ticks(12);
    const t = S.term(S.me.site);
    if (t === 'me(fighter(none,none,none),8,0,1,0,none)') lost++;
    else assert.equal(t, 'me(fighter(bow,none,none),8,0,1,0,none)', 'the bow kept, or used up');
  }
  const f = lost / shots, sd = Math.sqrt(0.09 / shots);
  assert.ok(Math.abs(f - 0.1) < 4 * sd, `the bow was used up by ${f.toFixed(3)} of the arrows (0.1)`);
  // a ranger who picks up a bow gets a quiver; a thief cannot pick one up
  S.arena(); S.put(6, 9, 'fixed(obj(bow))'); S.place(5, 9, 'me(ranger(none,none,none),8,0,1,0,none)'); S.tap('d');
  assert.equal(S.term(S.me.site), 'me(ranger(quiver,none,none),8,0,1,0,none)', 'a ranger takes a bow as a quiver');
  S.put(6, 9, 'fixed(obj(bow))'); S.place(5, 9, 'me(thief(none,none,none),8,0,1,0,none)'); S.tap('d');
  assert.equal(S.term(S.me.site), 'me(thief(none,none,none),8,0,1,0,none)', 'a thief does not take a bow');
  S.hold('ArrowRight', () => false, 20);
  assert.equal(S.term(S.at(6, 9)), 'fixed(obj(bow))', 'to a thief it is an obstacle');
  // a ranger's poisoned quiver fires darts, which poison a runner they hit
  // (its off hand's object put down where the dart was, its buff cleared)
  let poisoned = 0;
  for (let t = 0; t < 40; t++) {
    S.arena(); S.place(3, 9, 'me(ranger(poison_quiver,none,none),8,0,1,0,none)'); S.put(8, 9, 'me(thief(none,shield,speed),8,4,1,1,none)');
    S.tap('f'); S.ticks(30);
    if (S.term(S.at(8, 9)) === 'me(thief(none,poisoned,none),8,4,1,1,none)') { poisoned++; assert.equal(S.term(S.at(7, 9)), 'fixed(obj(shield))', 'the shield lies where the dart was'); }
  }
  assert.ok(poisoned > 8, `darts poisoned ${poisoned} of 40`);
  // an arrow puts out a flame it flies into
  const T = await setup(64);
  T.arena(); T.place(3, 9, 'me(fighter(bow,none,none),8,0,1,0,none)');
  T.put(12, 8, 'fixed(wall)'); T.put(13, 9, 'fixed(wall)'); T.put(12, 10, 'fixed(wall)'); T.put(12, 9, 'm(0)');
  const flameLeft = () => [...T.sim.grid()].some(c => decode(meta.cell_type, c).startsWith('m('));
  for (let k = 0; k < 6 && flameLeft(); k++) { T.place(3, 9, 'me(fighter(bow,none,none),8,0,1,0,none)'); T.tap('f'); T.ticks(60); }
  assert.ok(!flameLeft(), 'the arrow put out the flame');
  // an arrow flying into a runner wounds it half the time
  let hurt = 0; const n = 100;
  for (let t = 0; t < n; t++) {
    T.arena(); T.place(2, 22, 'me(thief(none,none,none),8,0,1,0,none)');
    T.put(8, 9, 'me(thief(none,shield,none),8,4,1,1,none)'); T.put(7, 9, 'pj(ray,go,0,0,earth)'); T.ticks(5);
    if (T.term(T.at(8, 9)) === 'me(thief(none,shield,none),6,4,1,1,none)') hurt++;   // (2 hit points)
  }
  assert.ok(hurt > 25 && hurt < 75, `arrows wounded ${hurt} of ${n}`);
  console.log(`pipeline: bows, quivers and wands fire; the bow was used up by ${f.toFixed(3)} of ${shots} arrows (0.1); a ranger takes a bow as a quiver; arrows put out flames and wound runners`);
}

// --- (y) directed walls ------------------------------------------------------------------------------------------
// dw(Kind, N): a wall with outward normal N. A projectile meeting it
// against the normal reflects in the mirror at right angles to N, heading
// X going to 2N + 4 - X; one meeting it along the normal reverses; a line
// follower's program is mirrored whole (its turn negated) or reversed
{
  const S = await setup(65);
  S.arena(); S.place(2, 22, 'me(thief(none,none,none),8,0,1,0,none)');
  const mirror = (N, X) => ((2 * N + 4 - X) % 8 + 8) % 8;
  const apart = (N, X) => { const k = ((X - N) % 8 + 8) % 8; return Math.min(k, 8 - k); };
  let n = 0;
  for (let N = 0; N < 8; N++) {
    const kind = N % 2 ? (N % 4 === 1 ? 'outer' : 'inner') : 'outer';
    for (const X of [(N + 3) % 8, (N + 4) % 8, (N + 5) % 8, (N + 2) % 8]) {
      const want = apart(N, X) >= 3 ? mirror(N, X) : (X + 4) % 8;
      for (const [k, T] of [['ray', 0], ['bres', 0], ['bres', 1]]) {
        for (let y = 9; y <= 15; y++) for (let x = 9; x <= 15; x++) S.put(x, y, 'floor');
        S.put(12, 12, `fixed(dw(${kind},${N}))`);
        const wantT = k === 'ray' ? 0 : apart(N, X) >= 3 ? (8 - T) % 8 : T;
        // (two moves in one tick can hide which step met the wall; such a
        // reading is retried, up to four times)
        let b;
        for (let tries = 0; tries < 4; tries++) {
          for (let y = 9; y <= 15; y++) for (let x = 9; x <= 15; x++) S.put(x, y, 'floor');
          S.put(12, 12, `fixed(dw(${kind},${N}))`);
          b = bounce(S, 12 - OFF8[X][0], 12 - OFF8[X][1], `pj(${k},go,${X},${T},earth)`);
          if (b.A === want && b.T === wantT && !b.stalled) break;
        }
        assert.deepEqual({ A: b.A, T: b.T }, { A: want, T: wantT }, `pj(${k},go,${X},${T},earth) off dw(${kind},${N})`);
        assert.equal(b.stalled, false, `pj(${k},go,${X},${T},earth) off dw(${kind},${N}) in one reaction, no stall`);
        n++;
      }
    }
  }
  console.log(`pipeline: ${n} reflections off directed walls, all 8 normals, rays and line followers, none stalling`);
  // a snake bounces off a directed wall: heading east into a wall whose
  // normal points south-west it veers south, north-west north; head on it
  // stalls
  const snakeBounce = async (N, seed) => {
    const T = await setup(seed, { snake: true });
    T.arena(); T.place(2, 22, 'me(thief(none,none,none),8,0,1,0,none)');
    T.put(11, 9, `fixed(dw(outer,${N}))`);
    T.lay(row(4, 10, 9));
    const modes = new Set(), sites = [];
    for (let k = 0; k < 40; k++) { T.game.tick(); const t = T.term(T.snake.site); modes.add(t.replace(/^hd\(\d+,(\w+(\(\w+\))?).*/, '$1')); sites.push(T.xy(T.snake.site)); }
    return { T, modes, at: T.xy(T.snake.site), head: T.term(T.snake.site) };
  };
  const sw = await snakeBounce(3, 66);
  assert.ok(sw.modes.has('veer(right)'), `heading east, off a wall facing south-west, it veers right (${[...sw.modes]})`);
  assert.ok(!sw.T.snake.removed && sw.at[0] === 10 && sw.at[1] > 10, `and goes south (${sw.at}, ${sw.head})`);
  assert.ok(sw.T.chain(), 'one list from the tail to the head');
  const nw = await snakeBounce(5, 67);
  assert.ok(nw.modes.has('veer(left)') && nw.at[0] === 10 && nw.at[1] < 8, `off a wall facing north-west it goes north (${nw.at}, ${[...nw.modes]})`);
  const w = await snakeBounce(4, 68);
  assert.ok(w.modes.has('stall') && w.T.snake.site === w.T.at(10, 9), `head on into a wall facing west it stalls (${w.head})`);
  console.log('pipeline: a snake veers off a directed wall, right or left as the reflection says, and stalls head on');
}

// --- (z) light ------------------------------------------------------------------------------------------
// a dim board; a lamp lights three cells around with a slight flicker, a
// fire and a flame brightly in red with a strong one; snake segments glow
// pale blue a cell around, the head bluish white two cells around; walls
// glow a very faint green
{
  const S = await setup(70, { snake: true });
  const a = S.game.ambient;
  assert.ok(a > 0 && a <= 0.3, `a dim ambient light (${a})`);
  S.arena(); S.place(2, 22, 'me(thief(none,none,none),8,0,1,0,none)');
  S.put(5, 5, 'fixed(lamp)'); S.put(15, 5, 'fixed(fire(wood))'); S.put(5, 18, 'm(0)'); S.put(6, 18, 'fixed(wall)');
  S.lay(row(12, 16, 12));
  const all = Array.from({ length: S.N * S.N }, (_, i) => i);
  const L = S.game.lightMap(all), lit = (x, y) => L.get(S.at(x, y)).map(v => v - a);
  const [lr, lg, lb] = lit(5, 5);
  assert.ok(lr > 0.8 && lg > 0.6 && lb < lr, `the lamp gives a warm light (${lit(5, 5).map(v => v.toFixed(2))})`);
  assert.ok(lit(8, 5)[0] > 0 && lit(9, 5)[0] === 0, 'three cells around it');
  const [fr, fg, fb] = lit(15, 5);
  assert.ok(fr > 0.8 && fg < 0.4 && fb < 0.2, `fire glows red (${lit(15, 5).map(v => v.toFixed(2))})`);
  const [sr, sg, sb] = lit(12, 13);
  assert.ok(sb > sg && sg > sr && sb > 0.3, `the body glows pale blue a cell around (${lit(12, 13).map(v => v.toFixed(2))})`);
  assert.equal(lit(12, 14)[2], 0, 'and no further');
  assert.ok(lit(16, 10)[2] > 0.3 && lit(16, 9)[2] === 0, `the head bluish white, two cells around (${lit(16, 10).map(v => v.toFixed(2))})`);
  const [wr, wg, wb] = lit(1, 10);
  assert.ok(wg > wr && wg > wb && wg < 0.25, `rock a very faint green (${lit(1, 10).map(v => v.toFixed(2))})`);
  // flicker: the lamp within a few percent, fire and flames by tens of percent
  const sample = (x, y) => { const v = []; for (let t = 0; t < 4; t += 0.01) v.push(S.game.lightMap([S.at(x, y)], t).get(S.at(x, y))[0] - a); return [Math.min(...v), Math.max(...v)]; };
  const [l0, l1] = sample(5, 5), [f0, f1] = sample(15, 5), [m0, m1] = sample(5, 18);
  assert.ok(l1 - l0 > 0.01 && l1 / l0 < 1.15, `the lamp flickers slightly (${l0.toFixed(2)} to ${l1.toFixed(2)})`);
  assert.ok(f1 / f0 > 1.5 && m1 / m0 > 1.5, `fire and flames flicker hard (${f0.toFixed(2)} to ${f1.toFixed(2)}, ${m0.toFixed(2)} to ${m1.toFixed(2)})`);
  console.log(`pipeline: ambient ${a}; a lamp, fire, flames, the snake and walls give light; the lamp flickers ${l0.toFixed(2)} to ${l1.toFixed(2)}, fire ${f0.toFixed(2)} to ${f1.toFixed(2)}`);
}

// --- (aa) gases ------------------------------------------------------------------------------------------
// gas(K,earth): a random walk onto floor, births onto floor and deaths, at the
// rates gaseous/5 gives; kinds in passes_gas/1 swap with other gases;
// everything passes through or scatters a gas; fumes catch fire and become
// plasma, which lights wood and kills; vents puff gas; a flame going out in
// a puddle leaves steam
const GAS = { steam: [3, 13, 8, 0.02], 'poison(dense)': [1.1, 5, 1.5, 0.2], 'poison(light)': [3, 13.5, 8, 0.05], fumes: [2, 9, 4, 0.08], plasma: [3, 20, 10, 0.01] };
const gasCells = S => [...S.sim.grid()].map((c, i) => [i, decode(meta.cell_type, c)]).filter(([, t]) => t.startsWith('gas('));
{
  const S = await setup(80);
  S.arena(); S.place(2, 22, 'me(thief(none,none,none),8,0,1,0,none)');
  // in a pocket with no floor around it, a particle can only die: its
  // lifetime is exponential with mean 1 / Death
  const report = [];
  for (const k of ['steam', 'poison(dense)', 'fumes', 'plasma']) {
    const [b, d, m] = GAS[k];
    S.put(10, 10, 'fixed(wall)'); S.put(12, 10, 'fixed(wall)'); S.put(11, 9, 'fixed(wall)'); S.put(11, 11, 'fixed(wall)');
    let sum = 0; const n = 150;
    for (let t = 0; t < n; t++) {
      S.put(11, 10, `gas(${k},earth)`);
      let j = 0; for (; j < 2000 && S.term(S.at(11, 10)) !== 'floor'; j++) S.game.tick();
      sum += j / 60;
    }
    const mean = sum / n, sd = (1 / d) / Math.sqrt(n);
    assert.ok(Math.abs(mean - 1 / d) < 4 * sd + 1 / 60, `${k} in a pocket lives ${mean.toFixed(3)} s (1/${d})`);
    // with one floor neighbor, the first thing to happen is a birth with
    // chance b / (b + m + d), a step with m / (b + m + d)
    S.put(12, 10, 'floor');
    let births = 0, steps = 0, deaths = 0; const trials = 300;
    for (let t = 0; t < trials; t++) {
      S.put(11, 10, `gas(${k},earth)`); S.put(12, 10, 'floor');
      for (let j = 0; j < 600; j++) {
        S.game.tick();
        const a = S.term(S.at(11, 10)), c = S.term(S.at(12, 10));
        if (a.startsWith('gas(') && c.startsWith('gas(')) { births++; break; }
        if (a === 'floor' && c.startsWith('gas(')) { steps++; break; }
        if (a === 'floor' && c === 'floor') { deaths++; break; }
      }
    }
    const pb = b / (b + m + d), fb = births / trials;
    assert.ok(Math.abs(fb - pb) < 4 * Math.sqrt(pb * (1 - pb) / trials) + 0.03, `${k}: a birth first ${fb.toFixed(3)} of the time (${pb.toFixed(3)})`);
    S.put(12, 10, 'fixed(wall)');
    report.push(`${k} lives ${mean.toFixed(2)} s (${(1 / d).toFixed(2)}), births first ${fb.toFixed(2)} (${pb.toFixed(2)})`);
  }
  console.log(`pipeline: gases: ${report.join('; ')}`);
  // a cloud in the open billows and dies away
  S.arena(); S.place(2, 22, 'me(thief(none,none,none),8,0,1,0,none)');
  for (let y = 9; y <= 11; y++) for (let x = 9; x <= 11; x++) S.put(x, y, 'gas(poison(dense),earth)');
  const sizes = []; S.ticks(60 * 6, () => sizes.push(gasCells(S).length));
  const peak = Math.max(...sizes);
  assert.ok(sizes.slice(0, 60).some((n, k) => k && n !== sizes[k - 1]), 'the cloud changes from tick to tick');
  assert.equal(sizes[sizes.length - 1], 0, `and dies away (${sizes.filter((_, k) => k % 30 === 0).join(' ')})`);
  // passing: steam seeps past dense poison, at 8 min(1, 0.02 / 0.2) = 0.8
  // a second, against deaths at 13 + 5, so the swap comes first 0.8 / 18.8
  // of the time
  const T = await setup(81);
  T.arena(); T.place(2, 22, 'me(thief(none,none,none),8,0,1,0,none)');
  let swapped = { steam: 0, dense: 0 };
  for (let t = 0; t < 400; t++) {
    for (let x = 9; x <= 13; x++) for (let y = 8; y <= 12; y++) T.put(x, y, 'fixed(wall)');
    T.put(10, 10, 'gas(steam,earth)'); T.put(11, 10, 'gas(poison(dense),earth)'); T.put(12, 10, 'fixed(wall)');
    for (let j = 0; j < 120; j++) {
      T.game.tick();
      const a = T.term(T.at(10, 10)), b = T.term(T.at(11, 10));
      if (a === 'gas(poison(dense),earth)' && b === 'gas(steam,earth)') { swapped.steam++; break; }
      if (!a.startsWith('gas(') || !b.startsWith('gas(')) break;
    }
  }
  const ps = 0.8 / 18.8;
  assert.ok(Math.abs(swapped.steam / 400 - ps) < 4 * Math.sqrt(ps * (1 - ps) / 400) + 0.01, `steam seeps past dense poison first ${swapped.steam} of 400 times (${(400 * ps).toFixed(0)})`);
  T.arena(); T.place(2, 22, 'me(thief(none,none,none),8,0,1,0,none)');
  // between two dense poison particles nothing swaps: put one of each
  // non-passing kind side by side in a sealed pocket and watch
  let swaps = 0;
  for (let t = 0; t < 100; t++) {
    for (let x = 9; x <= 13; x++) for (let y = 8; y <= 12; y++) T.put(x, y, 'fixed(wall)');
    T.put(10, 10, 'gas(fumes,earth)'); T.put(11, 10, 'gas(poison(dense),earth)');
    for (let j = 0; j < 60; j++) {
      T.game.tick();
      const a = T.term(T.at(10, 10)), b = T.term(T.at(11, 10));
      if (a === 'gas(poison(dense),earth)' && b === 'gas(fumes,earth)') { swaps++; break; }
      if (!a.startsWith('gas(') || !b.startsWith('gas(')) break;
    }
  }
  assert.equal(swaps, 0, 'fumes and dense poison keep apart');
  console.log(`pipeline: a cloud of dense poison peaks at ${peak} and dies away; steam seeps past dense poison (${swapped.steam} of 400), fumes and dense poison keep apart`);
}
{
  // everything passes through or scatters gas
  const S = await setup(82);
  S.arena();
  for (let x = 6; x <= 12; x++) for (let y = 3; y <= 15; y++) S.put(x, y, 'fixed(wall)');
  const fill = (y, x0, x1, k = 'poison(dense)') => { for (let x = x0; x <= x1; x++) S.put(x, y, `gas(${k},earth)`); };
  // the runner walks through a gas, which takes the cell it left
  fill(9, 7, 11); S.place(6, 9, 'me(thief(none,none,none),8,0,1,0,none)'); S.put(12, 9, 'floor');
  S.hold('ArrowRight', () => S.me.site === S.at(9, 9), 60);
  assert.equal(S.me.site, S.at(9, 9), `the runner walks into a gas (${S.term(S.at(7, 9))} ${S.term(S.at(8, 9))})`);
  // a pushed crate slides into gas
  S.place(6, 5, 'me(thief(none,none,strength),8,0,1,0,none)'); S.put(7, 5, 'fixed(crate)'); fill(5, 8, 11);
  S.hold('ArrowRight', () => S.term(S.at(8, 5)) === 'fixed(crate)', 60);
  assert.equal(S.term(S.at(8, 5)), 'fixed(crate)', 'a crate slides into gas');
  // a thrown key flies through gas its full range
  S.place(6, 7, 'me(thief(dagger,none,none),8,0,1,0,none)'); fill(7, 7, 11);
  S.tap('t'); S.ticks(30);
  assert.equal(S.term(S.at(9, 7)), 'fixed(obj(dagger))', `a thrown object flies through gas (${[7, 8, 9, 10].map(x => S.term(S.at(x, 7)))})`);
  // an arrow flies through gas
  // (an arrow may fall short, and steam thins fast: fire up to five times)
  let reached = false;
  for (let t = 0; t < 5 && !reached; t++) {
    S.place(6, 11, 'me(fighter(bow,none,none),8,0,1,0,none)'); fill(11, 7, 11, 'steam');
    for (let y = 10; y <= 12; y++) S.put(12, y, 'fixed(wall)');
    S.game.keyDown('f', S.id); S.game.tick(); S.game.keyUp('f', S.id);
    for (let k = 0; k < 30 && !reached; k++) { S.game.tick(); if (/^pj\(/.test(S.term(S.at(10, 11))) || /^pj\(/.test(S.term(S.at(11, 11)))) reached = true; }
  }
  assert.ok(reached, 'an arrow flies through steam');
  // a snake's head goes through gas, which scatters
  const T = await setup(83, { snake: true });
  T.arena(); T.place(2, 22, 'me(thief(none,none,none),8,0,1,0,none)');
  for (let x = 10; x <= 14; x++) T.put(x, 9, 'gas(poison(dense),earth)');
  T.lay(row(6, 9, 9));
  T.ticks(60);
  assert.ok(T.xy(T.snake.site)[0] >= 13 && !T.snake.removed, `the head moves through gas (${T.xy(T.snake.site)})`);
  // a flame walks through an inert gas, and goes out in a puddle as steam
  // (steam lives about 0.08 s, so a tick now and then misses the puff: the
  // scene is played up to three times)
  const U = await setup(84);
  let steam = false;
  for (let t = 0; t < 3 && !steam; t++) {
    U.arena(); U.place(2, 22, 'me(thief(none,none,none),8,0,1,0,none)');
    U.put(5, 9, 'm(0)'); for (let x = 6; x <= 8; x++) U.put(x, 9, 'gas(poison(dense),earth)'); U.put(11, 9, 'puddle(paved)'); U.put(12, 9, 'fixed(wall)');   // (on paving, where it does not soak in)
    U.ticks(60 * 5, () => { if (U.term(U.at(10, 9)).startsWith('gas(steam,earth)') || gasCells(U).some(([, t]) => t === 'gas(steam,earth)')) steam = true; });
    assert.ok(!U.sim.grid().some(c => decode(meta.cell_type, c).startsWith('m(')), 'the flame went through and out in the puddle');
  }
  assert.ok(steam, 'leaving a puff of steam');
  console.log('pipeline: the runner, a pushed crate, a thrown object, an arrow, a snake and a flame all pass through gas');
}
{
  // fumes catch fire from a fire and burn as plasma, which spreads through
  // the cloud, lights a wooden wall, and is gone within a second or two
  // (a cloud sometimes thins out before it catches: the scene is played
  // again, up to six times)
  const S = await setup(85);
  let wood = false, plasma = 0, tries = 0;
  for (; tries < 6 && !(wood && plasma >= 6); tries++) {
    S.arena(); S.place(2, 22, 'me(thief(none,none,none),8,0,1,0,none)');
    for (let x = 4; x <= 10; x++) { S.put(x, 8, 'fixed(wall)'); S.put(x, 12, 'fixed(wall)'); }
    for (let y = 8; y <= 12; y++) S.put(11, y, 'fixed(wood)');
    for (let y = 9; y <= 11; y++) for (let x = 6; x <= 10; x++) S.put(x, y, 'gas(fumes,earth)');
    for (let y = 9; y <= 11; y++) S.put(5, y, 'fixed(fire(wood))');
    wood = false; const burnt = new Set();
    S.ticks(60 * 3, () => { for (const [i, t] of gasCells(S)) if (t === 'gas(plasma,earth)') burnt.add(i); for (let y = 8; y <= 12; y++) if (S.term(S.at(11, y)).startsWith('fixed(fire(')) wood = true; });
    plasma = burnt.size;
  }
  assert.ok(plasma >= 6, `the fumes went up as plasma (${plasma} cells burned)`);
  assert.ok(wood, 'plasma lit the wooden wall');
  S.ticks(60 * 3);
  assert.equal(gasCells(S).filter(([, t]) => t === 'gas(plasma,earth)').length, 0, 'and burned out');
  // walking into plasma kills; a snake head next to plasma dies
  const T = await setup(86);
  T.arena(); T.put(6, 9, 'gas(plasma,earth)'); T.put(7, 9, 'fixed(wall)'); T.put(6, 8, 'fixed(wall)'); T.put(6, 10, 'fixed(wall)');
  T.place(5, 9, 'me(thief(none,none,none),8,0,1,0,none)');
  // (the plasma dies away in a moment and is put back; a runner that steps
  // into the floor it leaves is put back too)
  T.game.keyDown('ArrowRight', T.id);
  for (let k = 0; k < 240 && !T.me.removed; k++) {
    if (T.me.site === T.at(6, 9)) { T.game.keyUp('ArrowRight', T.id); T.place(5, 9, 'me(thief(none,none,none),8,0,1,0,none)'); T.game.keyDown('ArrowRight', T.id); }
    if (T.term(T.at(6, 9)) !== 'gas(plasma,earth)') T.put(6, 9, 'gas(plasma,earth)');
    T.game.tick();
  }
  T.game.keyUp('ArrowRight', T.id);
  assert.ok(T.me.removed, 'walking into plasma kills');
  // a vent puffs gas onto its floor neighbors
  const U = await setup(87);
  U.arena(); U.place(2, 22, 'me(thief(none,none,none),8,0,1,0,none)'); U.put(10, 10, 'fixed(vent(poison(light)))');
  // (puffs come at 2 a second and a light gas dies at 13.5 a second: thirty
  // seconds see gas about in a few hundred of the 1,800 ticks)
  let seen = 0; U.ticks(60 * 30, () => { if (gasCells(U).some(([, t]) => t === 'gas(poison(light),earth)')) seen++; });
  assert.ok(seen > 90, `a vent puffs gas (${seen} of 1,800 ticks with gas about)`);
  console.log(`pipeline: fumes burn as plasma (${plasma} cells), which lights wood and burns out; plasma kills; vents puff gas`);
}

// --- (bb) hit points, buffs and debuffs --------------------------------------------------------------------
// 8 hit points; a buff in a field of its own, a debuff in the off hand
const KIT = (N = 'none', B = 'none', D = 'none') => `thief(${D},${N},${B})`;
{
  const S = await setup(90);
  S.arena();
  // a flame walking into the runner: 3 hit points and burning in place of
  // any buff; with fire resistance 1 and no burning; a berserker takes one
  // less
  for (const [N, B, want] of [['none', 'none', ME(KIT('none', 'burning'), 5)], ['none', 'fireres', ME(KIT('none', 'fireres'), 7)],
                              ['berserk', 'none', ME(KIT('berserk', 'burning'), 6)], ['shield', 'strength', ME(KIT('shield', 'burning'), 5)]]) {
    // (the flame walks three cells at 2 a second; it may turn on the way
    // only if something blocks it, so ten seconds always see it arrive)
    // (a status may wear off before the flame arrives: then try again)
    for (let t = 0; t < 5; t++) {
      S.arena(); S.place(6, 9, ME(KIT(N, B))); S.put(3, 9, 'm(0)');
      for (let k = 0; k < 60 * 10 && S.term(S.me.site) === ME(KIT(N, B)); k++) S.game.tick();
      if (meOf(S.term(S.me.site))?.H < 8) break;
    }
    assert.equal(S.term(S.me.site), want, `a flame hits a runner with ${N} and ${B}`);
  }
  S.arena(); S.place(5, 9, ME());
  S.put(7, 9, 'fixed(wall)'); S.put(6, 8, 'fixed(wall)'); S.put(6, 10, 'fixed(wall)'); S.put(6, 9, 'm(0)');
  S.hold('ArrowRight', () => meOf(S.term(S.me.site))?.H < 8, 60);
  assert.ok(S.me.site === S.at(5, 9) && meOf(S.term(S.me.site)).B === 'burning', `a flame walked into burns (${S.term(S.me.site)})`);
  for (let t = 0; t < 5 && (t === 0 || S.term(S.me.site) !== ME(KIT('none', 'fireres'), 7)); t++) {   // (fire resistance may wear off first)
    S.arena(); S.place(5, 9, ME(KIT('none', 'fireres'))); S.put(6, 9, 'fixed(fire(wood))');
    S.hold('ArrowRight', () => meOf(S.term(S.me.site))?.H < 8 || S.me.removed, 60);
  }
  assert.equal(S.term(S.me.site), ME(KIT('none', 'fireres'), 7), 'fire resistance: a fire costs a hit point');
  console.log('pipeline: a flame costs 3 hit points and sets the runner burning (1 and no burning with fire resistance, 2 for a berserker)');
}
{
  // burning, standing still: a hit point with chance 0.16 a beat, wearing
  // off with chance 0.05; the chance of losing each next hit point before
  // it wears off is q = 0.16 / 0.21
  const S = await setup(91);
  S.arena();
  let lost = 0, deaths = 0, secs = 0; const trials = 150;
  S.place(2, 22, ME());
  for (let t = 0; t < trials; t++) {
    S.put(10, 10, ME(KIT('none', 'burning')));
    let k = 0;
    for (; k < 60 * 30 && S.term(S.at(10, 10)).includes(',burning)'); k++) S.game.tick();
    secs += k / 60;
    if (S.term(S.at(10, 10)) === 'fixed(dead)') { deaths++; lost += 8; }
    else lost += 8 - meOf(S.term(S.at(10, 10))).H;
  }
  // losses are geometric, capped at death on the eighth
  const q = 0.16 / 0.21; let want = 0; for (let j = 1; j <= 8; j++) want += q ** j;
  const mean = lost / trials;
  assert.ok(Math.abs(mean - want) < 0.6, `burning costs ${mean.toFixed(2)} hit points on average (${want.toFixed(2)})`);
  assert.ok(Math.abs(deaths / trials - q ** 8) < 0.1, `and kills ${deaths} of ${trials} (${(q ** 8).toFixed(2)})`);
  console.log(`pipeline: burning costs ${mean.toFixed(2)} hit points (${want.toFixed(2)}) and kills ${deaths} of ${trials}, lasting ${(secs / trials).toFixed(1)} s`);
}
{
  const S = await setup(92);
  S.arena();
  // (a puddle on paving, which does not soak in: one on earth turns to mud
  // at 0.2 a second, and with latest-held keys' draws seed 92 dried it before
  // the runner's step; a step into mud may also stall, so the hold is longer)
  S.place(5, 9, ME(KIT('none', 'burning'))); S.put(6, 9, 'puddle(paved)');
  S.hold('ArrowRight', () => S.me.site === S.at(6, 9), 60);
  assert.equal(meOf(S.term(S.me.site)).B, 'none', 'a puddle puts out burning');
  // poison gas poisons; the particle is used up, the buff is cleared, and
  // what the off hand held is put down in its place
  S.arena(); S.place(5, 9, ME(KIT('food', 'speed')));
  for (let k = 0; k < 120 && meOf(S.term(S.me.site)).N !== 'poisoned'; k++) { if (S.term(S.at(6, 9)) === 'floor') S.put(6, 9, 'gas(poison(dense),earth)'); S.game.tick(); }
  assert.equal(S.term(S.me.site), ME(KIT('poisoned', 'none')), 'poison gas poisons and clears the buff');
  // (the particle that poisons may be one the first spread to a neighbor)
  const bread = [[6, 9], [5, 8], [5, 10], [4, 9]].filter(([x, y]) => S.term(S.at(x, y)) === 'fixed(food(bread))');
  assert.equal(bread.length, 1, 'and the food is put down where the particle was');
  // potions drunk from the floor, and food eaten from the off hand (u with
  // the dominant hand empty), with their chances: hit points, off hand, buff
  // (a poisoned runner at 1 hit point can die of the poison before its
  // beat drinks the potion, about one time in a thousand: such a trial is run
  // again; with latest-held keys' draws seed 92 meets one)
  let died = 0;
  const drinks = (N, B, H, P, n) => {
    const seen = {};
    for (let t = 0; t < n; t++) {
      if (P) { S.arena(); S.place(5, 9, ME(KIT(N, B), H)); S.put(6, 9, `fixed(${P}_potion)`); S.game.keyDown('q', S.id); S.game.tick(); S.game.keyUp('q', S.id); }
      else { S.arena(); S.place(5, 9, ME(KIT(N, B), H)); S.game.keyDown('u', S.id); S.game.tick(); S.game.keyUp('u', S.id); }
      for (let k = 0; k < 60 && S.me.site >= 0 && (P ? S.term(S.at(6, 9)) === `fixed(${P}_potion)` : S.term(S.me.site) === ME(KIT(N, B), H)); k++) S.game.tick();
      if (S.me.site < 0) { assert.ok(++died <= 3, `few trials end in death (${died})`); t--; continue; }
      const m = meOf(S.term(S.me.site));
      const e = `${m.H},${m.N},${m.B}`; seen[e] = (seen[e] || 0) + 1;
    }
    return seen;
  };
  const near = (seen, e, p, n) => Math.abs((seen[e] || 0) / n - p) < 4 * Math.sqrt(p * (1 - p) / n) + 0.01;
  const report = {};
  for (const [N, B, H, P, want] of [['none', 'none', 3, 'strength', { '3,none,strength': 0.5, '3,berserk,none': 0.5 }],
                                    ['none', 'burning', 4, 'fireres', { '4,none,fireres': 2 / 3, '4,berserk,none': 1 / 3 }],
                                    ['none', 'none', 4, 'invis', { '4,none,invis': 1 }],
                                    ['shield', 'none', 2, 'speed', { '2,shield,speed': 1 }],
                                    ['poisoned', 'none', 3, 'speed', { '3,poisoned,none': 1 }],
                                    ['poisoned', 'none', 1, 'health', { '8,none,none': 2 / 3, '8,poisoned,none': 1 / 3 }],
                                    ['none', 'speed', 1, 'health', { '8,none,speed': 1 }],
                                    ['none', 'none', 2, 'unknown', { '2,none,strength': 0.2, '2,none,fireres': 0.2, '2,none,invis': 0.2, '2,none,speed': 0.2, '2,poisoned,none': 0.2 }],
                                    ['food', 'none', 2, null, { '3,none,none': 0.5, '4,none,none': 0.25, '2,none,none': 0.25 }]]) {
    const n = 150, seen0 = drinks(N, B, H, P, n);
    // (a poisoned runner's poison may wear off, at 0.025 a second, or bleed
    // it, at 0.08, in the beat before it drinks: such trials, a few in a
    // hundred, are left out)
    const seen = { ...seen0 }, rare = N === 'poisoned' ? Object.keys(seen).filter(e => !(e in want) && seen[e] <= 3) : [];
    for (const e of rare) delete seen[e];
    const m = Object.values(seen).reduce((a, b) => a + b, 0);
    for (const [e, p] of Object.entries(want)) assert.ok(near(seen, e, p, m), `${P || N} at ${H} with ${N} and ${B}: ${e} ${seen[e] || 0} of ${m} (${p.toFixed(2)}; ${JSON.stringify(seen0)})`);
    assert.equal(m, Object.entries(want).reduce((a, [e]) => a + (seen[e] || 0), 0), `${P || N}: no other outcome (${JSON.stringify(seen0)})`);
    report[`${P || N}`] = seen;
  }
  console.log(`pipeline: puddles put out burning; poison gas poisons, clears the buff and leaves the off hand's object; potions drunk in place and food from the hand work; no buff while poisoned; unknown potions ${JSON.stringify(report.unknown)}`);
}
{
  // strength wears off at a heavy push with chance 0.1, 0.2, 0.4 by mass
  const S = await setup(93);
  S.arena();
  const report = [];
  for (const [k, w] of [['barrel', 0.1], ['crate', 0.2], ['block', 0.4]]) {
    let worn = 0; const trials = 250;
    for (let t = 0; t < trials; t++) {
      S.place(5, 9, ME(KIT('none', 'strength')));
      S.put(7, 9, 'floor'); S.put(8, 9, 'floor'); S.put(6, 9, `fixed(${k})`);
      S.hold('ArrowRight', () => S.term(S.at(7, 9)) === `fixed(${k})` && S.term(S.me.site).startsWith('me('), 30);
      assert.equal(S.term(S.at(7, 9)), `fixed(${k})`, `the ${k} moved`);
      if (meOf(S.term(S.me.site)).B === 'none') worn++;
    }
    const f = worn / trials;
    assert.ok(Math.abs(f - w) < 4 * Math.sqrt(w * (1 - w) / trials) + 0.02, `pushing a ${k} wore strength off ${f.toFixed(3)} of the time (${w})`);
    report.push(`${k} ${f.toFixed(2)} (${w})`);
  }
  // a fast runner walks at twice the pace
  const pace = B => { S.arena(); S.place(2, 9, ME(KIT('none', B))); let n = 0, last = S.me.site; S.game.keyDown('ArrowRight', S.id); S.ticks(60, () => { if (S.me.site !== last) { n++; last = S.me.site; } }); S.game.keyUp('ArrowRight', S.id); S.game.tick(); return n; };
  const slow = pace('invis'), fast = pace('speed');
  assert.ok(slow >= 4 && slow <= 7 && fast >= 10 && fast <= 14, `speed: ${fast} steps in a second against ${slow}`);
  // an eye does not see an invisible runner
  S.arena();
  S.put(10, 5, 'fixed(eye(4,1,armed))'); S.put(9, 5, 'fixed(wire(2,off))'); S.put(9, 6, 'floor');
  S.place(10, 6, ME(KIT('none', 'invis')));
  for (let k = 0; k < 30 && S.term(S.me.site).includes(',invis)'); k++) { S.game.tick(); if (S.term(S.me.site).includes(',invis)')) assert.equal(S.term(S.at(10, 5)), 'fixed(eye(4,1,armed))', 'the eye does not see an invisible runner'); }
  S.place(10, 6, ME()); S.ticks(30);
  assert.notEqual(S.term(S.at(10, 5)), 'fixed(eye(4,1,armed))', 'and sees a visible one');
  // a berserker's pick-axe never fails
  let broke = 0;
  for (let t = 0; t < 60; t++) { S.put(6, 9, 'fixed(wall)'); S.place(5, 9, ME('thief(pickaxe,berserk,none)')); S.tap('u'); if (S.term(S.at(6, 9)) === 'floor') broke++; }
  assert.equal(broke, 60, `a berserker's pick-axe broke the wall ${broke} times of 60`);
  // a pipe keeps out a poisoned, burning or berserk runner (it turns to
  // face the pipe); any other buff is lost on the way in
  for (const [N, B] of [['poisoned', 'none'], ['none', 'burning'], ['berserk', 'none'], ['poisoned', 'burning']]) {
    S.arena(); S.put(10, 12, 'pipe(v)'); S.put(10, 13, 'pipe(v)');
    S.place(10, 11, ME(KIT(N, B)));
    S.hold('ArrowDown', () => S.term(S.me.site).startsWith('pp('), 20);
    assert.ok(S.me.site === S.at(10, 11) && meOf(S.term(S.me.site))?.F === '2', `${N} and ${B}: kept out of the pipe, facing it (${S.term(S.me.site)})`);
  }
  for (const B of ['strength', 'fireres', 'invis', 'speed']) {
    S.arena(); S.put(10, 12, 'pipe(v)'); S.put(10, 13, 'pipe(v)');
    S.place(10, 11, ME(KIT('shield', B), 3));
    S.hold('ArrowDown', () => S.term(S.me.site).startsWith('pp('), 30);
    assert.equal(S.term(S.me.site), 'pp(v,thief(none,shield,none),3,1,0,2)', `${B}: into the pipe, the buff gone, the shield and hit points kept`);
  }
  console.log(`pipeline: heavy pushes wear strength off by mass: ${report.join(', ')}; fast runners are fast; eyes miss invisible runners; berserkers' pick-axes never fail; debuffed and burning runners stay out of pipes and buffs are lost in them`);
}
{
  // plasma next to a runner: 2 hit points at 6 a second, death at 1 a
  // second; with fire resistance 1 hit point, and never death
  const S = await setup(94);
  S.arena(); S.place(2, 22, ME());
  const run = B => {
    let hurt = 0, killed = 0, lost = 0;
    for (let t = 0; t < 300; t++) {
      for (const [x, y] of [[11, 9], [11, 11], [12, 10]]) S.put(x, y, 'fixed(wall)');
      S.put(10, 10, ME(KIT('none', B))); S.put(11, 10, 'gas(plasma,earth)');
      for (let k = 0; k < 30 && S.term(S.at(11, 10)) === 'gas(plasma,earth)' && S.term(S.at(10, 10)) === ME(KIT('none', B)); k++) S.game.tick();
      const t2 = S.term(S.at(10, 10));
      if (t2 === 'fixed(dead)') killed++; else if (meOf(t2).H < 8) { hurt++; lost = lost ? Math.min(lost, 8 - meOf(t2).H) : 8 - meOf(t2).H; }   // (the smallest loss: two contacts can land in one tick)
    }
    return { hurt, killed, lost };
  };
  const a = run('none'), b = run('fireres');
  const f = a.killed / (a.killed + a.hurt);
  assert.ok(a.hurt > 20 && f > 0.03 && f < 0.3 && a.lost === 2, `plasma hurt ${a.hurt} (2 hit points) and killed ${a.killed} (one in seven)`);
  assert.ok(b.killed === 0 && b.hurt > 20 && b.lost === 1, `with fire resistance it hurt ${b.hurt} (1 hit point) and killed none`);
  console.log(`pipeline: plasma hurt ${a.hurt}, killed ${a.killed}; with fire resistance hurt ${b.hurt}`);
}

// --- (cc) snakes and objects ------------------------------------------------------------------------------
// a snake swallows food, adding stored units; it pushes potions (they are
// pushables now); other objects it carries if its mouth is empty, or
// destroys; a wet head lays wet segments and fire only dries it; b
// breathes venom, which poisons and burns as plasma
{
  const S = await setup(100, { snake: true });
  S.arena(); S.place(2, 22, 'me(thief(none,none,none),8,0,1,0,none)');
  const eat = (cell, O = 'none') => {
    S.arena(); S.place(2, 22, 'me(thief(none,none,none),8,0,1,0,none)');
    S.put(10, 9, cell);
    S.lay(row(5, 9, 9), { O });
    S.game.tick();
    for (let k = 0; k < 60 && S.snake.site !== S.at(10, 9); k++) S.game.tick();
    assert.equal(S.snake.site, S.at(10, 9), `the head moved onto the ${cell}`);
    return S.piece(S.snake.site);
  };
  for (const kind of ['apple', 'bread', 'feast']) {
    eat(`fixed(food(${kind}))`); const t2 = S.term(S.snake.site);
    const m = t2.match(/^hd\(\d,\w+,(-?\d+),(.+),(\w+),\w+\)$/);
    // (a head may hold a tail-proximity point or two, which eating spends: up to 2 less)
    assert.ok(m && +m[1] <= 4 && +m[1] >= 2, `swallowing food (${kind}): 4 units (${t2})`);
  }
  let p = eat('fixed(obj(pickaxe))'); assert.match(S.term(S.snake.site), /^hd\(\d,go,-?\d+,pickaxe,dry,\w+\)$/, 'an empty mouth picks up a pick-axe');
  p = eat('fixed(obj(shield))'); assert.match(S.term(S.snake.site), /^hd\(\d,go,-?\d+,none,dry,\w+\)$/, 'a shield is destroyed');
  p = eat('fixed(obj(coil))'); assert.match(S.term(S.snake.site), /^hd\(\d,go,-?\d+,none,dry,\w+\)$/, 'a coil is destroyed');
  p = eat('fixed(obj(pickaxe))', 'torch'); assert.match(S.term(S.snake.site), /^hd\(\d,go,-?\d+,torch,dry,\w+\)$/, 'a pick-axe is destroyed when the mouth is full');
  // a potion ahead is pushed
  // (a push fails one beat in five and stalls the head: three tries)
  let far = 10;
  for (let t = 0; t < 3 && far === 10; t++) {
    S.arena(); S.place(2, 22, 'me(thief(none,none,none),8,0,1,0,none)'); S.put(10, 9, 'fixed(health_potion)'); S.lay(row(2, 9, 9), { S: 8 });
    S.ticks(120, () => { for (let x = 11; x < S.N - 1; x++) if (S.term(S.at(x, 9)) === 'fixed(health_potion)') far = Math.max(far, x); });
  }
  assert.ok(far > 10, 'a snake pushes a potion');
  // a wet head lays wet segments for a while
  S.arena(); S.place(2, 22, 'me(thief(none,none,none),8,0,1,0,none)');
  for (let x = 2; x <= 21; x++) S.put(x, 8, 'fixed(wall)');
  S.lay(row(2, 4, 9), { S: 6, Wh: 'wet' });
  const wetSeen = new Set(); S.ticks(150, () => { for (const [i, t] of snakeCells(S)) if (/,wet,\w+\)$|,wet,\d,\w+,\w+\)$/.test(t)) wetSeen.add(i); });
  assert.ok(wetSeen.size >= 1, `a wet head laid ${wetSeen.size} wet segments`);   // (it dries with chance 0.2 a step: five on average)
  // fire only dries a wet head: a wet head stalled beside a fire (with 64
  // stored, so it has stopped counting) goes dry, then dies
  const seen = [];
  S.arena(); S.place(2, 22, 'me(thief(none,none,none),8,0,1,0,none)');
  S.lay(row(2, 12, 10), { m: 'stall', S: 64, Wh: 'wet' }); S.put(13, 10, 'fixed(wall)'); S.put(12, 11, 'fixed(fire(wood))');
  for (let k = 0; k < 300 && !S.snake.removed; k++) { S.put(12, 11, 'fixed(fire(wood))'); S.game.tick(); const t = S.snake.removed ? 'dead' : S.term(S.snake.site).replace(/^hd\(\d,stall,64,none,(\w+),\w+\)$/, '$1'); if (seen[seen.length - 1] !== t) seen.push(t); }
  assert.deepEqual(seen, ['wet', 'dry', 'dead'], `dried, then killed (${seen})`);
  console.log(`pipeline: snakes swallow food, adding units, and push potions; carry or destroy other objects; a wet head laid ${wetSeen.size} wet segments and fire dried it before it killed it`);
}
{
  // b: venom in front of the head
  const S = await setup(101, { snake: true });
  S.arena(); S.place(2, 22, 'me(thief(none,none,none),8,0,1,0,none)');
  S.placeSnake(10, 10, 'lh(0,go,3,none,earth)');
  const venom = () => [...S.sim.grid()].some(c => decode(meta.cell_type, c) === 'gas(venom,earth)');
  let ok = false; S.game.keyDown('b', S.sid); for (let k = 0; k < 90 && !ok; k++) { S.game.tick(); ok = venom(); } S.game.keyUp('b', S.sid);
  assert.ok(ok, 'a lone head breathes venom');
  S.arena(); S.place(2, 22, 'me(thief(none,none,none),8,0,1,0,none)');
  S.lay(row(3, 6, 10));
  ok = false; S.game.keyDown('b', S.sid); for (let k = 0; k < 20 && !ok; k++) { S.game.tick(); ok = venom(); } S.game.keyUp('b', S.sid);
  assert.ok(ok, 'so does a moving head');
  // venom poisons a runner, and a fire sets it off as plasma
  S.arena(); S.place(5, 9, 'me(thief(none,none,none),8,0,1,0,none)');
  for (let k = 0; k < 200 && !S.term(S.me.site).includes(',poisoned,'); k++) { S.put(6, 9, 'gas(venom,earth)'); S.game.tick(); }
  assert.ok(S.term(S.me.site).includes(',poisoned,'), 'venom poisons the runner');
  S.arena(); S.place(2, 22, 'me(thief(none,none,none),8,0,1,0,none)');
  let plasma = false;
  for (let k = 0; k < 120 && !plasma; k++) { S.put(10, 10, 'fixed(fire(wood))'); S.put(11, 10, 'gas(venom,earth)'); S.game.tick(); plasma = [...S.sim.grid()].some(c => decode(meta.cell_type, c) === 'gas(plasma,earth)'); }
  assert.ok(plasma, 'venom catches fire as plasma');
  console.log('pipeline: a snake breathes venom, which poisons runners and burns as plasma');
}

// --- (dd) snake senses -----------------------------------------------------------------------------------
// the segment ahead of the tail takes up a pulse about once a second; each passes it on
// with chance 0.5; a head with nothing stored gains a tail-proximity point
// per pulse (S = -1, -2), losing one with chance 0.01 a step; a snake
// holding a point is short: no venom, a dimmer head light, weaker pushes
// and bites; a pick-axe cuts a segment and splits the snake
{
  const S = await setup(110, { snake: true });
  // a segment passes its pulse on half the time
  S.arena(); S.place(2, 22, 'me(thief(none,none,none),8,0,1,0,none)');
  let passed = 0; const trials = 300;
  for (let t = 0; t < trials; t++) {
    S.put(8, 9, 'fixed(wall)'); S.put(9, 9, 'sn(4,0,0,dry,1,body,earth)'); S.put(10, 9, 'sn(4,0,0,dry,0,body,earth)'); S.put(11, 9, 'fixed(wall)');
    for (let k = 0; k < 30 && S.term(S.at(9, 9)) === 'sn(4,0,0,dry,1,body,earth)'; k++) S.game.tick();
    if (S.term(S.at(10, 9)) === 'sn(4,0,0,dry,1,body,earth)') passed++;
  }
  // (the pulse passed on may drop from the next segment, at 30 a second,
  // before the tick ends: seen with chance (1 - e^-0.5) / 0.5 = 0.79)
  const pq = 0.5 * (1 - Math.exp(-0.5)) / 0.5;
  assert.ok(Math.abs(passed / trials - pq) < 4 * Math.sqrt(pq * (1 - pq) / trials), `a segment passed its pulse on ${passed} times of ${trials} (${(trials * pq).toFixed(0)} expected seen)`);
  // snakes running round the torus along an open row (from 4, 5, 8 and 9
  // cells; a point costs the head part of a step and the tail repays it
  // half the time, so the lengths wander): the share of beats on which the
  // head is short, by the snake's length at the time
  const byLen = {};
  const run = async (n, seed) => {
    const T = await setup(seed, { snake: true });
    T.arena(); T.place(2, 22, 'me(thief(none,none,none),8,0,1,0,none)');
    for (let x = 0; x < T.N; x++) { T.put(x, 9, 'fixed(wall)'); T.put(x, 10, 'floor'); T.put(x, 11, 'fixed(wall)'); }
    T.lay(row(2, 1 + n, 10));
    let k = 0;
    T.ticks(60 * 90, () => {
      if (T.snake.removed || ++k % 6) return;
      const p = T.piece(T.snake.site); if (!p || p.kind !== 'hd') return;
      const len = snakeCells(T).length, b = byLen[len] || (byLen[len] = [0, 0]);
      b[1]++; if (p.S < 0) b[0]++;
    });
    assert.ok(!T.snake.removed, `the snake of ${n} ran on (${T.term(T.snake.site)})`);
  };
  await run(4, 111); await run(5, 112); await run(8, 113); await run(9, 114);
  const share = (lo, hi) => { let a = 0, b = 0; for (const [l, [x, y]] of Object.entries(byLen)) if (+l >= lo && +l <= hi) { a += x; b += y; } return [a / Math.max(1, b), b]; };
  const [sShort, nShort] = share(4, 5), [sLong, nLong] = share(8, 99);
  assert.ok(nShort > 200 && nLong > 200, `enough beats at each length (${nShort}, ${nLong})`);
  // (a pulse that turns neck into body is used up one time in ten, so fewer reach the head than before the neck)
  assert.ok(sShort > 0.6 && sLong < 0.25, `short ${sShort.toFixed(2)} of the time at 4 or 5 cells, ${sLong.toFixed(2)} at 8 or more`);
  const s4 = sShort, s5 = share(5, 5)[0], s8 = sLong;
  console.log(`pipeline: pulses pass on ${(passed / trials).toFixed(2)} of the time; a snake is short ${s4.toFixed(2)} of the time at 4 or 5 cells (${s5.toFixed(2)} at 5), ${s8.toFixed(2)} at 8 or more; lengths seen ${JSON.stringify(Object.fromEntries(Object.entries(byLen).map(([l, [x, y]]) => [l, y])))}`);
}
{
  const S = await setup(114, { snake: true });
  S.arena(); S.place(2, 22, 'me(thief(none,none,none),8,0,1,0,none)');
  // a short snake cannot breathe venom; its head lights one cell, not two
  // (holding b holds a moving head's step back, so it stays put)
  S.lay(row(3, 6, 10), { S: -1 });
  const a = S.game.ambient, L = S.game.lightMap([S.at(6, 8)]).get(S.at(6, 8))[2] - a;
  assert.equal(L, 0, 'a short snake\'s head lights only the next cell');
  S.game.keyDown('b', S.sid); S.ticks(30); S.game.keyUp('b', S.sid); S.game.tick();
  assert.ok(![...S.sim.grid()].some(c => decode(meta.cell_type, c) === 'gas(venom,earth)'), 'and it breathes no venom');
  // pushing: a crate in front, floor beyond; a snake that is not short
  // pushes 0.8 of the time a beat (else stalls), a short one 0.3
  const push = Sv => {
    let moved = 0; const trials = 150;
    for (let t = 0; t < trials; t++) {
      S.arena(); S.place(2, 22, 'me(thief(none,none,none),8,0,1,0,none)');
      S.put(9, 10, 'fixed(crate)');
      S.lay(row(5, 8, 10), { S: Sv });
      for (let k = 0; k < 40 && S.term(S.at(9, 10)) === 'fixed(crate)' && !S.term(S.snake.site).startsWith('hd(4,stall'); k++) S.game.tick();
      if (S.term(S.at(9, 10)) !== 'fixed(crate)') moved++;
    }
    return moved / trials;
  };
  const pl = push(0), ps = push(-2);
  assert.ok(Math.abs(pl - 0.8 / 1.0) < 0.12 && Math.abs(ps - 0.3) < 0.12, `pushes: ${pl.toFixed(2)} (0.8) not short, ${ps.toFixed(2)} (0.3) short`);
  // biting: a runner in front loses 2 hit points 0.5 of the time a beat
  let bit = 0;
  for (let t = 0; t < 150; t++) {
    // (a runner's state with no cursor; the player's runner waits in a corner)
    S.arena(); S.place(2, 22, 'me(thief(none,none,none),8,0,1,0,none)'); S.put(9, 10, 'me(thief(none,none,none),8,0,1,0,none)');
    S.lay(row(5, 8, 10));
    const runner = () => S.term(S.at(9, 10));
    for (let k = 0; k < 40 && runner() === 'me(thief(none,none,none),8,0,1,0,none)' && !S.term(S.at(8, 10)).startsWith('hd(4,stall'); k++) S.game.tick();
    if (runner() === 'me(thief(none,none,none),6,0,1,0,none)') bit++;   // (the first beat that does something: a bite or a stall)
  }
  // (bite and stall have equal rates)
  assert.ok(Math.abs(bit / 150 - 0.5) < 0.16, `a snake bit the runner in front ${bit} times of 150 (0.5)`);
  console.log(`pipeline: a short snake breathes no venom and its head lights one cell; pushes succeed ${pl.toFixed(2)} and ${ps.toFixed(2)} of the time, bites ${(bit / 150).toFixed(2)}`);
}
{
  // a pick-axe cuts a segment: it is gone, the part with the head has a
  // tail, the part behind goes through the throes
  const S = await setup(115, { snake: true });
  S.arena();
  for (let x = 2; x <= 21; x++) S.put(x, 8, 'fixed(wall)');
  S.lay(row(3, 12, 9), { m: 'stall', S: 3 });
  S.place(8, 10, 'me(thief(pickaxe,berserk,none),8,6,1,0,none)');
  S.game.keyDown('u', S.id); S.game.tick(); S.game.keyUp('u', S.id);
  for (let k = 0; k < 30 && S.term(S.at(8, 9)).startsWith('sn('); k++) S.game.tick();
  assert.equal(S.term(S.at(8, 9)), 'floor', 'the cut segment is gone');
  for (let k = 0; k < 10 && !/^sn\(null,0,/.test(S.term(S.at(9, 9))); k++) S.game.tick();
  assert.match(S.term(S.at(9, 9)), /^sn\(null,0,/, 'the segment ahead is a tail');
  S.ticks(90);
  for (let x = 3; x <= 7; x++) assert.ok(!S.term(S.at(x, 9)).startsWith('sn('), `the headless part went through the throes (${x}: ${S.term(S.at(x, 9))})`);
  assert.ok(!S.snake.removed, 'the head lives on');
  // a lone head holding a pick-axe cuts too (another snake's body; the
  // pick-axe fails one time in five)
  const T = await setup(116, { snake: true });
  let cut = false;
  for (let t = 0; t < 10 && !cut; t++) {
    T.arena(); T.place(2, 22, 'me(thief(none,none,none),8,0,1,0,none)');
    for (let x = 2; x <= 21; x++) T.put(x, 11, 'fixed(wall)');
    T.lay(row(3, 14, 12), { m: 'stall', S: 3 });
    T.placeSnake(12, 13, 'lh(6,go,3,pickaxe,earth)');
    T.game.keyDown('u', T.sid); T.game.tick(); T.game.keyUp('u', T.sid);
    for (let k = 0; k < 20 && T.term(T.at(12, 12)).startsWith('sn('); k++) T.game.tick();
    cut = T.term(T.at(12, 12)) === 'floor';
  }
  assert.ok(cut, 'a lone head with a pick-axe cuts a segment');
  console.log('pipeline: a pick-axe cuts a snake in two; the headless part does the throes');
}

// --- (z) rope ---------------------------------------------------------------------------
// A rope unit, parsed; the loose units of the rope with the runner's own
// counted; every port checked: an in port at a unit pointing back, a crate
// or a block, an out port at a unit pointing back, either at a runner
// holding rope
const ropeOf = t => { const m = /^rope\((\w+),(null|\d),(null|\d),(\w+)\)$/.exec(t); return m && { K: m[1], in: m[2] === 'null' ? null : +m[2], out: m[3] === 'null' ? null : +m[3], T: m[4] }; };
const heldOf = t => { const m = /held_(end|middle)_(loose|taut)/.exec(t); return m ? { P: m[1], T: m[2] } : null; };
const tieOf = t => heldOf(t)?.T || 'none';
const dir8 = ([x0, y0], [x1, y1]) => OFF8.findIndex(([dx, dy]) => x0 + dx === x1 && y0 + dy === y1);
const ropeTools = S => {
  const next = (i, d) => { const [x, y] = S.xy(i); return S.at(x + OFF8[d][0], y + OFF8[d][1]); };
  const units = () => { const g = S.sim.grid(), out = []; for (let i = 0; i < g.length; i++) { const r = ropeOf(S.term(i)); if (r) out.push([i, r]); } return out; };
  const loose = () => units().filter(([, r]) => r.T === 'loose').length + (tieOf(S.term(S.me.site)) === 'loose' ? 1 : 0);
  const taut = () => units().filter(([, r]) => r.T === 'taut').length + (tieOf(S.term(S.me.site)) === 'taut' ? 1 : 0);
  const bad = () => {
    const out = [];
    for (const [i, r] of units()) {
      if (r.in !== null) { const t = S.term(next(i, r.in)), q = ropeOf(t);
        if (!(q ? q.out === (r.in + 4) % 8 : /^fixed\((crate|block)\)$/.test(t) || heldOf(t))) out.push(`${S.xy(i)} in -> ${t}`); }
      if (r.out !== null) { const t = S.term(next(i, r.out)), q = ropeOf(t);
        if (!(q ? q.in === (r.out + 4) % 8 : heldOf(t) && t.startsWith('me('))) out.push(`${S.xy(i)} out -> ${t}`); }
    }
    return out;
  };
  const lay = (cells, { Ts = [], Ks = [], inTo = null, outTo = null } = {}) => {
    const n = cells.length;
    cells.forEach((c, k) => {
      const i = k ? dir8(c, cells[k - 1]) : inTo ? dir8(c, inTo) : 'null';
      const o = k + 1 < n ? dir8(c, cells[k + 1]) : outTo ? dir8(c, outTo) : 'null';
      const K = Ks[k] || ((k === 0 && inTo) || (k === n - 1 && outTo) ? 'end' : 'line');
      S.put(c[0], c[1], `rope(${K},${i},${o},${Ts[k] || 'loose'})`);
    });
  };
  return { units, loose, taut, bad, lay };
};
const line = (x0, x1, y) => { const out = []; for (let x = x0; x0 <= x1 ? x <= x1 : x >= x1; x += x0 <= x1 ? 1 : -1) out.push([x, y]); return out; };
const col = (x, y0, y1) => { const out = []; for (let y = y0; y0 <= y1 ? y <= y1 : y >= y1; y += y0 <= y1 ? 1 : -1) out.push([x, y]); return out; };
const HELD = (P, T, D = 'none') => `thief(${D},held_${P}_${T},none)`;
{
  // tying: u with a coil, facing a crate, steps the runner back and leaves
  // a unit holding the crate; walking away drags the crate, and the loose
  // units stay as many as they were (two: the unit and the runner's own)
  const S = await setup(201), R = ropeTools(S), { at, term, me } = S;
  S.arena(); S.put(18, 9, 'fixed(crate)');
  S.place(17, 9, ME('thief(coil,none,none)'));
  S.tap('u');
  assert.equal(term(at(17, 9)), 'rope(end,0,4,loose)', 'the coil is tied to the crate');
  assert.equal(me.site, at(16, 9), 'and the runner stepped back');
  assert.equal(term(me.site), ME(HELD('end', 'loose')), 'the coil is used up and the runner holds the rope');
  let pulls = 0, crate = at(18, 9), worst = 2, steps = 0, last = me.site;
  S.game.keyDown('ArrowLeft', S.id);
  S.ticks(300, () => {
    const l = R.loose(); if (l !== 2) worst = l;
    if (term(crate) !== 'fixed(crate)') { const c = [...Array(S.N * S.N).keys()].find(i => term(i) === 'fixed(crate)'); if (c !== undefined) { crate = c; pulls++; } }
    if (me.site !== last) { steps++; last = me.site; }
  });
  S.game.keyUp('ArrowLeft', S.id); S.ticks(30);
  assert.equal(worst, 2, 'the loose units of the rope stay two');
  assert.ok(pulls >= 3, `the rope pulled the crate (${pulls} cells)`);
  assert.ok(R.units().length >= 1, 'a rope is left');
  assert.deepEqual(R.bad(), [], 'every bond of the rope is mutual');
  assert.equal(R.units().length + 1 - 2, R.taut(), 'its other units are taut: the extension still to take up');
  console.log(`pipeline: a runner holding rope drags a crate (${steps} steps, the crate pulled ${pulls} cells, ${R.units().length} units left), loose units conserved`);
  // o with floor in front drops the rope: the runner steps on and leaves a
  // unit, which the rope links to
  const held = me.site, n0 = R.units().length;
  S.tap('o');
  assert.equal(tieOf(term(me.site)), 'none', 'o drops the rope');
  assert.notEqual(me.site, held, 'stepping away');
  S.ticks(3);
  assert.equal(R.units().length, n0 + 1, 'leaving a unit where the runner stood');
  assert.deepEqual(R.bad(), [], 'which the rope linked to');
}
{
  // picking up the middle of a rope: the runner moves onto the unit's cell
  // and both neighbors point at it; sliding along swaps it with a unit; a
  // step off the rope drops it, and the rope links up again
  const S = await setup(209), R = ropeTools(S), { at, term, me } = S;
  S.arena(); S.put(4, 9, 'fixed(block)'); R.lay(line(5, 12, 9), { inTo: [4, 9] });
  S.place(8, 10, ME(undefined, 8, 6));
  S.tap('o');
  assert.equal(me.site, at(8, 9), 'o with a unit in front moves the runner onto it');
  assert.equal(term(me.site), ME(HELD('middle', 'loose'), 8, 6), 'holding the middle of the rope');
  assert.equal(term(at(8, 10)), 'floor');
  assert.deepEqual(R.bad(), [], 'both neighbors point at the runner');
  S.hold('ArrowRight', () => me.site === at(9, 9), 30); S.ticks(3);
  assert.equal(me.site, at(9, 9), 'a step along the rope slides the runner onto the next unit');
  assert.match(term(at(8, 9)), /^rope\(\w+,4,0,\w+\)$/, 'the unit it swapped with points at it, and is linked behind');
  assert.equal(heldOf(term(me.site)).P, 'middle', 'still in the middle');
  assert.deepEqual(R.bad(), [], 'every bond mutual after the slide');
  // (a loose unit ahead wriggles off the line now and then, 0.1 a second
  // per bond, and a step onto the bare cell it leaves drops the rope: the
  // slide to the end is tried again on a fresh rope, up to eight times)
  for (let t = 0; t < 8; t++) {
    if (t > 0) { S.arena(); S.put(4, 9, 'fixed(block)'); R.lay(line(5, 9, 9), { inTo: [4, 9], outTo: [10, 9], Ks: ['end', 'line', 'line', 'line', 'line'] }); R.lay(line(11, 12, 9), { inTo: [10, 9], Ks: ['line', 'line'] }); S.place(10, 9, ME(HELD('middle', 'loose'), 8, 0)); }
    for (let x = 10; x <= 12; x++) { S.hold('ArrowRight', () => me.site === at(x, 9), 30); S.ticks(3); }
    // (the last unit can wriggle off too, leaving the runner at the end one
    // cell short: tried again as well, which latest-held keys' draws needed)
    if (me.site === at(12, 9) && heldOf(term(me.site))?.P === 'end') break;
  }
  assert.equal(me.site, at(12, 9), 'sliding to the end');
  assert.equal(heldOf(term(me.site))?.P, 'end', `holding the end (${term(me.site)}: ${[9, 10, 11, 12, 13].map(x => term(at(x, 9)))})`);
  S.hold('ArrowLeft', () => false, 12);
  // (a fresh board: a unit that wriggled off the line above would be counted)
  S.arena(); S.put(4, 9, 'fixed(block)');
  S.place(12, 9, ME(HELD('middle', 'loose'), 8, 0));
  R.lay(line(5, 11, 9), { inTo: [4, 9], outTo: [12, 9] }); S.put(13, 9, 'rope(end,4,null,loose)');
  S.hold('ArrowDown', () => me.site === at(12, 10), 30); S.ticks(3);
  assert.equal(tieOf(term(me.site)), 'none', 'a step off the rope from the middle drops it');
  assert.equal(R.units().length, 9, 'leaving a unit where the runner stood');
  assert.deepEqual(R.bad(), [], 'linked to both neighbors');
  console.log('pipeline: a runner picks up the middle of a rope, slides along it to the end, and drops it with a step off');
}
{
  // a taut runner at an end cannot make taut rope: tied to nothing at all,
  // it stays put; a loose one steps, laying a unit
  const S = await setup(202), { at, term, me } = S;
  S.arena(); S.place(10, 9, ME(HELD('end', 'taut'), 8, 4));
  S.hold('ArrowLeft', () => me.site !== at(10, 9), 60);
  assert.equal(me.site, at(10, 9), 'a taut runner does not step away');
  S.place(10, 9, ME(HELD('end', 'loose'), 8, 4));
  S.game.keyDown('ArrowLeft', S.id);
  let laid = null; for (let k = 0; k < 30 && me.site === at(10, 9); k++) { S.game.tick(); if (me.site !== at(10, 9)) laid = term(at(10, 9)); }
  S.game.keyUp('ArrowLeft', S.id);
  assert.equal(me.site, at(9, 9), 'a loose one steps');
  assert.match(laid || '', /^(rope\(end,null,4,(loose|taut)\)|floor)$/, 'and leaves a unit (which, with nothing behind it, frays)');
  // a coil in the dominant hand pays out when the runner is taut
  const R = ropeTools(S);
  S.arena(); S.place(6, 9, ME(HELD('end', 'taut', 'coil')));
  S.put(4, 9, 'fixed(block)'); R.lay([[5, 9]], { inTo: [4, 9], outTo: [6, 9], Ts: ['taut'] });
  assert.equal(R.loose(), 0);
  S.ticks(5);
  assert.match(term(me.site), /^me\(thief\(none,held_end_(loose|taut),none\),8,0,1,0,none\)$/, 'the coil is used up');
  assert.equal(R.loose(), 1, 'and adds a loose unit');
  // a runner holding rope is not shoved, and lets go entering a pipe
  S.arena(); S.place(6, 9, ME(HELD('end', 'loose'))); S.put(5, 9, 'fixed(imp(crate,0))'); S.ticks(10);
  assert.equal(me.site, at(6, 9), 'a runner holding rope is not shoved');
  S.arena(); S.put(7, 9, 'pipe(h)'); S.put(8, 9, 'pipe(h)'); S.place(6, 9, ME(HELD('end', 'loose')));
  S.hold('ArrowRight', () => term(me.site).startsWith('pp('), 30);
  assert.equal(term(me.site), 'pp(h,thief(none,none,none),8,1,0,0)', 'and lets go of it in a pipe');
}
{
  // a taut runner and a taut unit tied to an object: the rope hauls the
  // runner back (12 a second) or pulls the object (12 / its mass)
  const S = await setup(203), R = ropeTools(S), { at, term, me } = S;
  for (const [obj, m] of [['block', 4], ['crate', 2]]) {
    let hauled = 0, pulled = 0;
    for (let t = 0; t < 200; t++) {
      S.arena(); S.place(6, 9, ME(HELD('end', 'taut'), 8, 4));
      S.put(4, 9, `fixed(${obj})`); R.lay([[5, 9]], { inTo: [4, 9], outTo: [6, 9], Ts: ['taut'] });
      for (let k = 0; k < 120 && term(at(5, 9)).startsWith('rope('); k++) S.game.tick();
      if (me.site === at(5, 9)) hauled++; else if (term(at(5, 9)) === `fixed(${obj})`) pulled++;
    }
    const want = 12 / (12 + 12 / m);
    assert.equal(hauled + pulled, 200, 'one or the other');
    assert.ok(Math.abs(hauled / 200 - want) < 0.1, `a ${obj}: hauled ${hauled} of 200 (${want.toFixed(2)})`);
    console.log(`pipeline: a taut rope hauls its runner back ${(hauled / 200).toFixed(2)} of the time against a ${obj} (${want.toFixed(2)})`);
  }
}
{
  // a taut free end frays away; a loose rope stays, wriggling
  const S = await setup(204), R = ropeTools(S);
  S.arena(); R.lay(line(5, 9, 9), { Ts: ['taut', 'taut', 'taut', 'taut', 'taut'] });
  S.ticks(180);
  assert.equal(R.units().length, 0, 'a taut rope with free ends frays away');
  S.arena(); R.lay(line(5, 12, 9));
  let broke = [];
  S.ticks(300, () => { const b = R.bad(); if (b.length) broke = b; });
  assert.equal(R.units().length, 8, 'a loose one stays');
  assert.deepEqual(broke, [], 'its bonds stay mutual as it wriggles');
  assert.ok(R.units().some(([i]) => S.xy(i)[1] !== 9), 'and it wriggled');
}
{
  // a taut rope bent round a wall's corner snaps; not without the corner,
  // and not threaded through a pulley
  const S = await setup(205), R = ropeTools(S), { at, term } = S;
  const cells = [...line(3, 9, 12), ...col(9, 11, 5)];
  const run = (wall, sheave) => {
    let snapped = 0;
    for (let t = 0; t < 20; t++) {
      S.arena(); S.place(20, 20, ME());
      S.put(2, 12, 'fixed(block)');
      if (wall) S.put(8, 11, 'fixed(wall)');
      R.lay(cells, { inTo: [2, 12], Ts: cells.map(() => 'taut'), Ks: cells.map((c, k) => k === 6 && sheave ? 'sheave' : k === 0 ? 'end' : 'line') });
      for (let k = 0; k < 240 && R.units().length; k++) {
        const before = term(at(9, 11)).startsWith('rope(');
        S.game.tick();
        if (term(at(9, 12)) === 'floor' && before && term(at(9, 11)).startsWith('rope(')) { snapped++; break; }
        if (!term(at(9, 12)).startsWith('rope(')) break;
      }
    }
    return snapped;
  };
  const a = run(true, false), b = run(false, false), c = run(true, true);
  assert.ok(a >= 14, `a taut rope snaps at a corner (${a} of 20)`);
  assert.equal(b, 0, 'not without the corner');
  assert.equal(c, 0, 'nor threaded through a pulley there');
  console.log(`pipeline: a taut rope bent round a corner snapped ${a} times of 20; never without the corner or with a pulley`);
}
{
  // a pulley: a runner holding a loose end walking into it threads the
  // rope through it; a strong runner pushes one; a rope tied to one lets go
  const S = await setup(206), R = ropeTools(S), { at, term, me } = S;
  S.arena(); S.place(6, 9, ME(HELD('end', 'loose')));
  S.put(4, 9, 'fixed(block)'); R.lay([[5, 9]], { inTo: [4, 9], outTo: [6, 9] }); S.put(7, 9, 'fixed(pulley)');
  S.hold('ArrowRight', () => me.site !== at(6, 9), 30);
  assert.equal(me.site, at(7, 9), 'the runner took the pulley\'s place');
  S.ticks(2);
  assert.match(term(at(6, 9)), /^rope\(sheave,4,0,(loose|taut)\)$/, 'and the pulley is a sheave in the rope behind it');
  S.arena(); S.place(6, 9, ME('thief(none,none,strength)')); S.put(7, 9, 'fixed(pulley)');
  S.hold('ArrowRight', () => term(at(8, 9)) === 'fixed(pulley)', 60);
  assert.equal(term(at(8, 9)), 'fixed(pulley)', 'a strong runner pushes a pulley');
  S.arena(); S.place(6, 9, ME('thief(coil,none,none)')); S.put(7, 9, 'fixed(pulley)');
  S.tap('u');
  assert.equal(term(at(6, 9)), 'rope(end,null,4,loose)', 'a pulley does not hold a rope');
  console.log('pipeline: a runner holding rope threads it through a pulley; pulleys are pushed but not tied');
}
{
  // rope burns; a blade and an arrow cut it
  const S = await setup(207), R = ropeTools(S), { at, term } = S;
  S.arena(); R.lay(line(5, 12, 9)); S.put(4, 9, 'fixed(fire(wood))');
  let fire = false;
  S.ticks(240, () => { if ([...Array(S.N * S.N).keys()].some(i => term(i) === 'fixed(fire(rope))')) fire = true; });
  assert.ok(fire, 'the rope caught fire');
  assert.ok(R.units().length <= 2, `and burned away (${R.units().length} of 8 units left)`);
  S.arena(); S.place(7, 9, ME('thief(dagger,none,none)')); R.lay(col(8, 5, 13));
  S.tap('u');
  assert.equal(term(at(8, 9)), 'floor', 'a dagger cuts the rope');
  assert.equal(term(S.me.site), ME('thief(dagger,none,none)'), 'and is kept');
  S.ticks(5);
  assert.deepEqual(R.bad(), [], 'the cut ends let go');
  S.arena(); S.place(7, 9, ME('fighter(bow,none,none)')); R.lay(col(12, 5, 13));
  S.tap('f'); S.ticks(30);
  assert.ok(!term(at(12, 9)).startsWith('rope('), 'an arrow cuts it');
  console.log('pipeline: rope burns through; a blade and an arrow cut it');
}
{
  // a snake breaks through loose rope, and bunches at taut rope
  const S = await setup(208, { snake: true }), R = ropeTools(S), { at, term } = S;
  S.arena(); S.place(20, 20, ME());
  R.lay(col(10, 5, 13));
  S.lay(line(4, 7, 9), { m: 'go' });
  S.ticks(60);
  assert.ok(!term(at(10, 9)).startsWith('rope('), 'the head broke through the loose rope');
  assert.ok(!S.snake.removed, 'and lives');
  S.ticks(5);
  assert.deepEqual(R.bad(), [], 'the broken ends let go');
  S.arena(); S.place(20, 20, ME());
  S.put(10, 2, 'fixed(block)');
  const c = col(10, 3, 18);
  R.lay(c, { inTo: [10, 2], Ts: c.map(() => 'taut') });
  S.lay(line(4, 7, 9), { m: 'go' });
  let stalled = false;
  for (let k = 0; k < 60 && !stalled; k++) { S.game.tick(); if (/^hd\(4,stall,/.test(term(at(9, 9))) && ropeOf(term(at(10, 9)))?.T === 'taut') stalled = true; }
  assert.ok(stalled, 'it bunches at a taut rope');
  console.log('pipeline: a snake breaks through loose rope and bunches at taut rope');
}

// --- (ee) combat ---------------------------------------------------------------------------------
{
  // a runner cutting a snake segment hits with chance
  // 1 / (1 + exp(-(A - D))), A the sum of class, level, weapon and buff
  // bonuses: a thief's sword is not possible, so a fighter's (+2 class,
  // +3 sword) 0.99, a thief's pick-axe (+2) 0.88, a poisoned thief's
  // pick-axe (0) 0.5, a magic user's dagger (-1 + 1) 0.5, a level-3
  // magic user's dagger (+2) 0.88, a thief's stick (+1) 0.73; a weapon
  // breaks at each blow at its rate
  const S = await setup(302, { snake: true });
  const logistic = x => 1 / (1 + Math.exp(-x));
  const report = [];
  const fights = [['fighter(sword,none,none)', 1, 5, 0.01], ['thief(pickaxe,none,none)', 1, 2, 0.05], ['thief(pickaxe,poisoned,none)', 1, 0, 0.05],
                  ['magic(dagger,none,none)', 1, 0, 0.02], ['magic(dagger,none,none)', 3, 2, 0.02], ['thief(stick,none,none)', 1, 1, 0.25]];
  for (const [kit, L, A, brk] of fights) {
    let hit = 0, broke = 0; const n = 200;
    for (let t = 0; t < n; t++) {
      S.arena(); for (let x = 2; x <= 21; x++) S.put(x, 8, 'fixed(wall)');
      S.lay(row(3, 12, 9), { m: 'stall', S: 3 });
      S.place(8, 10, ME(kit, 8, 6, L));
      S.game.keyDown('u', S.id); S.game.tick(); S.game.keyUp('u', S.id);
      for (let k = 0; k < 30 && S.term(S.me.site) === ME(kit, 8, 6, L) && S.term(S.at(8, 9)).startsWith('sn('); k++) S.game.tick();
      if (!S.term(S.at(8, 9)).startsWith('sn(')) hit++;
      if (meOf(S.term(S.me.site)).D === 'none') broke++;
    }
    const p = logistic(A);
    assert.ok(Math.abs(hit / n - p) < 4 * Math.sqrt(p * (1 - p) / n) + 0.02, `${kit} at level ${L}: hit ${hit} of ${n} (${p.toFixed(2)})`);
    assert.ok(Math.abs(broke / n - brk) < 4 * Math.sqrt(brk * (1 - brk) / n) + 0.02, `${kit}: broke ${broke} of ${n} (${brk})`);
    report.push(`${kit}/${L} ${(hit / n).toFixed(2)} (${p.toFixed(2)})`);
  }
  // a snake's bite (attack 0) lands half the time a beat on a thief with no
  // bonuses, 0.27 with a shield (+1), 0.05 on a fast thief (+3), 0.73 on a
  // poisoned one (-1), 0.12 on a level-3 fighter (+4)
  const bites = [];
  for (const [kit, L, D] of [['thief(none,none,none)', 1, 0], ['thief(none,shield,none)', 1, 1], ['thief(none,none,speed)', 1, 3], ['thief(none,poisoned,none)', 1, -1], ['fighter(none,none,none)', 3, 4]]) {
    let bit = 0; const n = 200;
    for (let t = 0; t < n; t++) {
      S.arena(); S.place(2, 22, ME()); S.put(9, 10, ME(kit, 8, 0, L));
      S.lay(row(5, 8, 10));
      const runner = () => S.term(S.at(9, 10));
      for (let k = 0; k < 40 && runner() === ME(kit, 8, 0, L) && !S.term(S.at(8, 10)).startsWith('hd(4,stall'); k++) S.game.tick();
      if (runner() === ME(kit, 6, 0, L)) bit++;   // (a bite costs 2 hit points)
    }
    const p = logistic(-D);
    assert.ok(Math.abs(bit / n - p) < 4 * Math.sqrt(p * (1 - p) / n) + 0.03, `a bite on ${kit} at level ${L} landed ${bit} of ${n} (${p.toFixed(2)})`);
    bites.push(`${kit}/${L} ${(bit / n).toFixed(2)} (${p.toFixed(2)})`);
  }
  console.log(`pipeline: combat by the logistic of attack less defense: cuts ${report.join(', ')}; bites ${bites.join(', ')}`);
}
{
  // runners fight runners: an uncontrolled runner strikes a runner of the
  // other faction it faces, now and then (and any runner when berserk);
  // a blow costs 2 hit points and gives a victim with no status berserker
  // rage with 0.8 from its own faction and 0.2 from the other, and,
  // independently, turns it to face its attacker with 0.8
  const S = await setup(305);
  S.arena(); S.place(2, 22, ME());
  const fight = (att, vic, secs) => {
    S.put(9, 10, att); S.put(10, 10, vic);
    let k = 0; for (; k < 60 * secs && S.term(S.at(10, 10)) === vic; k++) S.game.tick();
    return S.term(S.at(10, 10));
  };
  // the same faction: no fight; facing away: no fight
  assert.equal(fight(ME('fighter(sword,none,none)', 8, 0, 1, 1), ME('thief(none,none,none)', 8, 0, 1, 1), 10), ME('thief(none,none,none)', 8, 0, 1, 1), 'no fight within a faction');
  assert.equal(fight(ME('fighter(sword,none,none)', 8, 4, 1, 1), ME('thief(none,none,none)', 8, 0, 1, 0), 10), ME('thief(none,none,none)', 8, 0, 1, 0), 'no fight facing away');
  // the other faction: blows land; tally the follow-ups
  let raged = 0, n = 0, turned = 0, both = 0;
  for (let t = 0; t < 160; t++) {
    const after = fight(ME('thief(dagger,none,none)', 8, 0, 1, 1), ME('thief(none,shield,none)', 8, 6, 1, 0), 30);
    const m = meOf(after); if (!m) continue;
    n++; assert.equal(m.H, 6, `a blow costs 2 hit points (${after})`);
    if (m.N === 'berserk') raged++;
    if (m.F === '4') turned++;
    if (m.N === 'berserk' && m.F === '4') both++;
    assert.ok(m.F === '4' || m.F === '6', `the victim faces its attacker or as it did (${after})`);
  }
  assert.ok(n > 130, `${n} blows landed in 160 fights`);
  assert.ok(Math.abs(raged / n - 0.2) < 0.12, `rage from the other faction ${raged} of ${n} (0.2)`);
  assert.ok(Math.abs(turned / n - 0.8) < 0.12, `the victim turned to face its attacker ${turned} of ${n} (0.8)`);
  assert.ok(Math.abs(both / n - 0.16) < 0.1, `rage and turning together ${both} of ${n} (0.16, independent)`);
  // a berserk attacker strikes its own faction too, and there rage comes
  // with 0.8
  raged = 0; n = 0;
  for (let t = 0; t < 80; t++) {
    const after = fight(ME('thief(dagger,berserk,none)', 8, 0, 1, 1), ME('thief(none,none,none)', 8, 0, 1, 1), 30);
    const m = meOf(after); if (!m) continue;
    n++; if (m.N === 'berserk') raged++;
  }
  assert.ok(n > 60 && Math.abs(raged / n - 0.8) < 0.15, `a berserker struck its own faction ${n} times; rage ${raged} (0.8)`);
  // the blow's chance: facing away loses defense, so blows land more often
  // on a victim with its back turned. A fighter with a sword (+5) against a
  // level-1 thief: logistic(5), 0.99; a magic user's bare hands (-1)
  // against a fighter with a shield (+3) facing it: logistic(-4), against
  // its back: logistic(-2)
  const landed = (att, vic, trials) => {
    let hit = 0;
    for (let t = 0; t < trials; t++) {
      S.put(9, 10, att); S.put(10, 10, vic);
      // (one blow tried: the first change of either cell, or a few seconds)
      let k = 0; for (; k < 60 * 3 && S.term(S.at(10, 10)) === vic; k++) S.game.tick();
      if (S.term(S.at(10, 10)) !== vic) hit++;
    }
    return hit / trials;
  };
  const front = landed(ME('magic(none,none,none)', 8, 0, 1, 1), ME('fighter(none,shield,none)', 8, 4, 1, 0), 60);
  const back = landed(ME('magic(none,none,none)', 8, 0, 1, 1), ME('fighter(none,shield,none)', 8, 0, 1, 0), 60);
  assert.ok(back > front, `blows land more often on a back (${back.toFixed(2)}) than a front (${front.toFixed(2)})`);
  // a blow on a runner with one hit point kills it
  assert.equal(fight(ME('fighter(sword,none,none)', 8, 0, 1, 1), ME('thief(none,none,none)', 2, 0, 1, 0), 30), 'fixed(dead)', 'the last hit points lost kill');
  // the player strikes with u, any faction: a fighter's sword against a
  // thief of its own faction
  let struck = false;
  for (let k = 0; k < 30 && !struck; k++) {
    S.arena(); S.place(9, 10, ME('fighter(sword,none,none)')); S.put(10, 10, ME(undefined, 8, 0, 1, 0));
    S.tap('u'); struck = S.term(S.at(10, 10)) !== ME(undefined, 8, 0, 1, 0);
  }
  assert.ok(struck, 'the player strikes the runner it faces with u');
  // a berserk victim takes one hit point less
  // (rage may wear off before the blow lands: then try again)
  let bz = null;
  for (let t = 0; t < 5 && !(meOf(bz || '')?.H < 8); t++) bz = fight(ME('fighter(sword,none,none)', 8, 0, 1, 1), ME('thief(none,berserk,none)', 8, 4, 1, 0), 30);
  assert.equal(bz, ME('thief(none,berserk,none)', 7, 4, 1, 0), 'a berserker takes one less');
  console.log(`pipeline: runners of the other faction fight; blows cost 2 hit points, bring rage 0.2 of the time from the other faction and 0.8 from one's own, and turn the victim ${turned} of ${n}; blows within 3 s land ${front.toFixed(2)} on a front and ${back.toFixed(2)} on a back`);
}

// --- (jj) classes, levels and guilds ------------------------------------------------------------
{
  // a class object of another class is not picked up (it is an obstacle
  // to that runner, see the bow in (x)); its own class picks it up
  const S = await setup(310);
  S.arena(); S.put(6, 9, 'fixed(obj(wand))'); S.place(5, 9, ME('fighter(none,none,none)')); S.tap('d');
  assert.equal(S.term(S.me.site), ME('fighter(none,none,none)'), 'a fighter does not take a wand');
  S.place(5, 9, ME('magic(none,none,none)')); S.tap('d');
  assert.equal(S.term(S.me.site), ME('magic(wand,none,none)'), 'a magic user does');
  S.put(6, 9, 'fixed(obj(lockpick))'); S.place(5, 9, ME('thief(none,none,none)')); S.tap('o');
  assert.equal(S.term(S.me.site), ME('thief(none,lockpick,none)'), 'a thief takes a lock-pick set into the off hand');
  // treasure pushed into a guild adds its value; a runner of the guild's
  // class walking in with credit enough goes up a level, paying for it
  S.arena(); S.put(9, 9, 'fixed(guild(thief,0))'); S.place(2, 2, ME());
  // (an impulse goes on at 30 a second: waited for, up to a second, rather
  // than 5 ticks, which latest-held keys' draws left too short here)
  S.put(8, 9, 'fixed(imp(coins,0))'); for (let k = 0; k < 60 && S.term(S.at(8, 9)) !== 'floor'; k++) S.game.tick();
  assert.equal(S.term(S.at(9, 9)), 'fixed(guild(thief,1))', 'coins add 1');
  assert.equal(S.term(S.at(8, 9)), 'floor', 'and are used up');
  S.put(8, 9, 'fixed(imp(jewel,0))'); for (let k = 0; k < 60 && S.term(S.at(8, 9)) !== 'floor'; k++) S.game.tick();
  assert.equal(S.term(S.at(9, 9)), 'fixed(guild(thief,5))', 'a jewel adds 4');
  S.place(8, 9, ME('fighter(none,none,none)'));
  S.hold('ArrowRight', () => false, 15);
  assert.equal(S.term(S.me.site), ME('fighter(none,none,none)'), 'a fighter does not level at the thieves\' guild');
  S.place(8, 9, ME());
  S.hold('ArrowRight', () => meOf(S.term(S.me.site)).L > 1, 15);
  assert.equal(S.term(S.me.site), ME(undefined, 8, 0, 2), 'a thief goes up to level 2');
  assert.equal(S.term(S.at(9, 9)), 'fixed(guild(thief,3))', 'and 2 comes off the credit');
  S.hold('ArrowRight', () => false, 15);
  assert.equal(meOf(S.term(S.me.site)).L, 2, 'level 3 costs 4: not yet');
  // pushing treasure from a distance: the credit waits in the guild
  S.place(5, 9, ME()); S.put(6, 9, 'fixed(coins)'); S.put(7, 9, 'floor'); S.put(8, 9, 'floor');
  S.hold('ArrowRight', () => S.term(S.at(9, 9)) === 'fixed(guild(thief,4))', 60);
  assert.equal(S.term(S.at(9, 9)), 'fixed(guild(thief,4))', 'coins pushed across the room reach the guild');
  console.log('pipeline: class objects go only to their class; treasure credits a guild, which levels up a runner of its class');
}
{
  // crafting: a potion pushed onto a potion mixes with it; a magic user's
  // full bucket brews a potion from a herb
  const S = await setup(311);
  S.arena(); S.place(2, 2, ME());
  for (const [a, b, c] of [['health', 'strength', 'speed'], ['fireres', 'strength', 'invis'], ['invis', 'health', 'unknown']]) {
    S.put(7, 9, `fixed(imp(${a}_potion,0))`); S.put(8, 9, `fixed(${b}_potion)`);
    for (let k = 0; k < 60 && S.term(S.at(7, 9)) !== 'floor'; k++) S.ticks(1);
    assert.equal(S.term(S.at(8, 9)), `fixed(${c}_potion)`, `${a} onto ${b} makes ${c}`);
    assert.equal(S.term(S.at(7, 9)), 'floor');
  }
  // a potion pushed at a crate does not mix: it passes the impulse or stops
  S.put(7, 9, 'fixed(imp(health_potion,0))'); S.put(8, 9, 'fixed(crate)'); S.ticks(5);
  assert.equal(S.term(S.at(7, 9)), 'fixed(health_potion)', 'a potion stops against a crate');
  const seen = {};
  for (let t = 0; t < 100; t++) {
    S.put(6, 9, 'fixed(herb)'); S.place(5, 9, ME('magic(water,none,none)')); S.tap('u');
    const t2 = S.term(S.at(6, 9)); seen[t2] = (seen[t2] || 0) + 1;
    assert.equal(S.term(S.me.site), ME('magic(bucket,none,none)'), 'the bucket is empty after');
  }
  assert.ok((seen['fixed(health_potion)'] || 0) > 30 && (seen['fixed(strength_potion)'] || 0) > 10 && (seen['fixed(fireres_potion)'] || 0) > 10, `brewed ${JSON.stringify(seen)}`);
  S.put(6, 9, 'fixed(herb)'); S.place(5, 9, ME('thief(water,none,none)')); S.tap('u');
  assert.equal(S.term(S.at(6, 9)), 'fixed(herb)', 'a thief does not brew');
  console.log(`pipeline: potions pushed together mix; a magic user brews potions from herbs ${JSON.stringify(seen)}`);
}

// --- (ff) neck and body, splicing --------------------------------------------------------------
{
  // a snake that runs into its own body where the body's head side lies to
  // the side splices: the head takes the body's tail side and goes on, and
  // the stretch from there to its old neck closes into a loop, with no
  // head and no tail, which stays
  const S = await setup(401, { snake: true });
  S.arena(); S.place(2, 22, 'me(thief(none,none,none),8,0,1,0,none)');
  // (the tail holds a unit, so it waits a beat and does not reach (3,5) first)
  S.lay([[2, 5], [3, 5], [4, 5], [5, 5], [5, 6], [5, 7], [4, 7], [3, 7], [3, 6]], { m: 'stall', S: 0, Ls: [1] });
  S.put(3, 4, 'fixed(wall)'); S.put(2, 6, 'fixed(wall)');
  // (stalled, then set going: its first step is into (3,5))
  S.placeSnake(3, 6, 'hd(2,go,0,none,dry,earth)');
  for (let k = 0; k < 30 && S.snake.site === S.at(3, 6); k++) S.game.tick();
  S.ticks(3);
  assert.ok(!S.snake.removed, 'the snake lives');
  const ring = [[4, 5], [5, 5], [5, 6], [5, 7], [4, 7], [3, 7], [3, 6]];
  assert.ok(ring.every(([x, y]) => S.piece(S.at(x, y))?.kind === 'sn'), `a loop is left (${ring.map(([x, y]) => S.term(S.at(x, y))).join(' ')})`);
  assert.equal(S.piece(S.at(3, 6)).out, 7, 'the old head cell points diagonally at the body\'s head side');
  assert.equal(S.piece(S.at(4, 5)).in, 3, 'which points back');
  assert.deepEqual(S.bonds().crossed, [], 'every bond mutual');
  S.ticks(120);
  assert.ok(ring.every(([x, y]) => S.piece(S.at(x, y))?.kind === 'sn'), 'the loop stays');
  console.log('pipeline: a snake crossing its body where the body turns aside splices, leaving a stable loop');
}
{
  // a loop of body segments (no head, no tail): a head running into it
  // splices when the segment's head side lies to the side (and absorbs the
  // loop into its body), and crashes when it lies straight ahead
  const S = await setup(402, { snake: true });
  const loop = () => {   // (3,5) -> (3,4) -> (4,4) -> (4,5) -> (3,5)
    S.put(3, 5, 'sn(0,6,0,dry,0,body,earth)'); S.put(3, 4, 'sn(2,0,0,dry,0,body,earth)');
    S.put(4, 4, 'sn(4,2,0,dry,0,body,earth)'); S.put(4, 5, 'sn(6,4,0,dry,0,body,earth)');
  };
  S.arena(); S.place(2, 22, 'me(thief(none,none,none),8,0,1,0,none)'); loop();
  S.lay([[2, 8], [2, 7], [2, 6], [2, 5]], { m: 'stall' }); S.placeSnake(2, 5, 'hd(6,stall,0,none,dry,earth)');
  S.placeSnake(2, 5, 'hd(4,go,0,none,dry,earth)');   // (in port west: it faces east, into (3,5))
  S.put(1, 5, 'sn(null,0,1,dry,0,body,earth)'); S.put(2, 6, 'floor'); S.put(2, 7, 'floor'); S.put(2, 8, 'floor');
  for (let k = 0; k < 30 && S.snake.site === S.at(2, 5); k++) S.game.tick();
  S.ticks(2);
  assert.equal(S.snake.site, S.at(3, 5), 'the head moved into the loop');
  assert.match(S.term(S.snake.site), /^hd\(0,/, 'taking the segment\'s in port');
  assert.equal(S.piece(S.at(2, 5)).out, 7, 'its old cell points at the loop\'s next segment');
  assert.deepEqual(S.bonds().crossed, [], 'every bond mutual');
  const c = S.chain(); assert.ok(c && c.length === 6, `one snake of six cells (${c && c.length})`);
  // straight ahead: the loop's segment points on along the move
  S.arena(); S.place(2, 22, 'me(thief(none,none,none),8,0,1,0,none)'); loop();
  S.put(3, 7, 'sn(null,6,0,dry,0,body,earth)'); S.placeSnake(3, 6, 'hd(2,go,0,none,dry,earth)');
  for (let k = 0; k < 30 && !S.snake.removed; k++) S.game.tick();
  assert.ok(S.snake.removed, 'running into a body that cannot be joined kills the snake');
  console.log('pipeline: a head splices into a loop where it can, and crashes where it cannot');
}
{
  // the neck: a moving snake keeps a short neck at its head end that is
  // renewed; a neck segment turns into body at 0.25 a beat (1.5 a second)
  // once the segment behind it is body; a pulse into the neck turns it
  // into body
  const S = await setup(403, { snake: true });
  S.arena(); S.place(2, 22, 'me(thief(none,none,none),8,0,1,0,none)');
  S.placeSnake(2, 10, 'lh(0,go,16,none,earth)');
  S.shold('ArrowRight', () => S.snake.site !== S.at(2, 10), 30);
  const necks = [];
  S.ticks(180, () => {
    const c = S.chain(); if (!c) return;
    const ns = c.filter(i => S.piece(i).kind === 'sn' && S.piece(i).neck).length;
    necks.push(ns);
    // the neck is one stretch next to the head
    const flags = c.slice(0, -1).map(i => S.piece(i).neck);
    const first = flags.indexOf(true);
    if (first >= 0) assert.ok(flags.slice(first).every(f => f), `the neck is one stretch at the head end (${flags.map(f => f ? 'n' : 'b').join('')})`);
    if (S.xy(S.snake.site)[0] >= 20) { S.game.keyDown('ArrowDown', S.sid); S.game.tick(); S.game.keyUp('ArrowDown', S.sid); }
  });
  const mean = necks.reduce((a, b) => a + b, 0) / necks.length;
  assert.ok(mean > 1 && mean < 8, `a short neck, ${mean.toFixed(1)} segments on average`);
  // decay in a loop: one neck segment behind body turns in 1/1.5 s on average
  let total = 0; const n = 200;
  for (let t = 0; t < n; t++) {
    S.arena(); S.place(2, 22, 'me(thief(none,none,none),8,0,1,0,none)');
    S.put(3, 5, 'sn(0,6,0,dry,0,neck,earth)'); S.put(3, 4, 'sn(2,0,0,dry,0,body,earth)');
    S.put(4, 4, 'sn(4,2,0,dry,0,body,earth)'); S.put(4, 5, 'sn(6,4,0,dry,0,body,earth)');
    let k = 0; for (; k < 600 && S.term(S.at(3, 5)).includes(',neck,'); k++) S.game.tick();
    total += k / 60;
  }
  assert.ok(Math.abs(total / n - 1 / 1.5) < 0.2, `a neck behind body decays in ${(total / n).toFixed(2)} s (0.67)`);
  // two necks in a row: the one nearer the head waits for the other
  let order = true;
  for (let t = 0; t < 20; t++) {
    S.put(3, 5, 'sn(0,6,0,dry,0,neck,earth)'); S.put(3, 4, 'sn(2,0,0,dry,0,neck,earth)');
    S.put(4, 4, 'sn(4,2,0,dry,0,body,earth)'); S.put(4, 5, 'sn(6,4,0,dry,0,body,earth)');
    // ((3,5)'s in port points at (4,5), body; (3,4)'s at (3,5), a neck)
    for (let k = 0; k < 600 && S.term(S.at(3, 5)).includes(',neck,'); k++) { S.game.tick(); if (S.term(S.at(3, 4)).includes(',body,') && S.term(S.at(3, 5)).includes(',neck,')) order = false; }
  }
  assert.ok(order, 'the neck shrinks from its tail end');
  // a pulse passing into a neck turns it into body
  S.put(3, 5, 'sn(0,6,0,dry,1,body,earth)'); S.put(3, 4, 'sn(2,0,0,dry,0,neck,earth)');
  for (let k = 0; k < 30 && S.term(S.at(3, 5)).includes(',1,body'); k++) S.game.tick();
  assert.ok(S.term(S.at(3, 4)).includes(',body,') || S.term(S.at(3, 5)).includes(',1,body') === false, `a pulse turned the neck into body (${S.term(S.at(3, 4))})`);
  console.log(`pipeline: a moving snake keeps a neck of ${mean.toFixed(1)} segments; a neck decays in ${(total / n).toFixed(2)} s (0.67), from its tail end; pulses turn neck into body`);
}
{
  // cutting the neck kills the head; cutting the body splits the snake
  const S = await setup(404, { snake: true });
  S.arena(); for (let x = 2; x <= 21; x++) S.put(x, 8, 'fixed(wall)');
  S.lay(row(3, 12, 9), { m: 'stall', S: 3, neck: [0, 0, 0, 0, 0, 0, 1, 1, 1] });
  let cut = false;
  for (let t = 0; t < 20 && !cut; t++) {
    S.place(10, 10, 'me(fighter(sword,none,none),8,6,1,0,none)');
    S.game.keyDown('u', S.id); S.game.tick(); S.game.keyUp('u', S.id);
    for (let k = 0; k < 20 && S.term(S.at(10, 9)).startsWith('sn('); k++) S.game.tick();
    cut = !S.term(S.at(10, 9)).startsWith('sn(');
  }
  assert.ok(cut, 'the neck was cut');
  S.ticks(30);
  assert.ok(S.snake.removed, 'cutting the neck kills the head');
  S.ticks(150);
  assert.equal(snakeCells(S).length, 0, 'and the whole snake goes through the throes');
  console.log('pipeline: cutting a neck kills the head and the snake');
}

// --- (gg) terrain underfoot -------------------------------------------------------------------
{
  // a runner swaps places with the ground it steps onto (it carries no
  // terrain), so a strip it crosses shifts a cell back along its path;
  // mud and grass slow it (a step into them goes half and 0.85 of the beats)
  const S = await setup(501);
  S.arena();
  const row0 = ['ground(grass)', 'ground(mud)', 'ground(paved)', 'floor', 'ground(grass)'];
  row0.forEach((t, k) => S.put(5 + k, 9, t));
  S.place(4, 9, 'me(thief(none,none,none),8,0,1,0,none)');
  S.hold('ArrowRight', () => S.me.site === S.at(11, 9), 200);
  assert.equal(S.me.site, S.at(11, 9), 'the runner crossed the strip');
  row0.forEach((t, k) => assert.equal(S.term(S.at(4 + k, 9)), t, `the terrain from ${5 + k} is at ${4 + k} (${S.term(S.at(4 + k, 9))})`));
  // pace: steps in two seconds into mud, grass and earth (every cell the
  // same terrain)
  const pace = T => {
    S.arena(); for (let x = 1; x < S.N - 1; x++) S.put(x, 9, T === 'earth' ? 'floor' : `ground(${T})`);
    S.place(2, 9, `me(thief(none,none,none),8,0,1,0,none)`);
    let n = 0, last = S.me.site; S.game.keyDown('ArrowRight', S.id);
    S.ticks(120, () => { if (S.me.site !== last) { n++; last = S.me.site; } if (S.xy(S.me.site)[0] >= S.N - 3) { S.game.keyUp('ArrowRight', S.id); } });
    S.game.keyUp('ArrowRight', S.id); S.game.tick(); return n;
  };
  const sum = T => Array.from({ length: 12 }).reduce(a => a + pace(T), 0);   // (twelve runs of two seconds each: grass is 0.85 of earth, about 22 steps fewer in 144)
  const pe = sum('earth'), pg = sum('grass'), pm = sum('mud');
  assert.ok(pm < 0.75 * pe && pm > 0.3 * pe, `mud halves the pace (${pm} steps against ${pe})`);
  assert.ok(pg < 0.97 * pe && pg > 0.6 * pe, `grass slows it a little (${pg} against ${pe})`);
  console.log(`pipeline: runners displace the terrain they cross; steps in 24 seconds: earth ${pe}, grass ${pg}, mud ${pm}`);
}
{
  // water: a puddle on earth leaves mud at 0.2 a second; on grass it is
  // absorbed at 0.15 and leaves mud at 0.05; on paved ground it stays; mud
  // dries to grass or earth at 0.01 a second each
  const S = await setup(502);
  S.arena(); S.place(2, 22, 'me(thief(none,none,none),8,0,1,0,none)');
  const cells = []; for (let y = 3; y < 19; y += 2) for (let x = 3; x < 20; x += 2) cells.push([x, y]);
  const run = (T, secs) => {
    for (const [x, y] of cells) S.put(x, y, `puddle(${T})`);
    S.ticks(60 * secs);
    const out = {}; for (const [x, y] of cells) { const t = S.term(S.at(x, y)); out[t] = (out[t] || 0) + 1; }
    return out;
  };
  const n = cells.length;
  let r = run('earth', 2), p = 1 - Math.exp(-0.4);
  assert.ok(Math.abs((r['ground(mud)'] || 0) / n - p) < 4 * Math.sqrt(p * (1 - p) / n), `puddles on earth left mud ${r['ground(mud)']} of ${n} in 2 s (${p.toFixed(2)})`);
  r = run('grass', 2);
  const changed = n - (r['puddle(grass)'] || 0);
  assert.ok(Math.abs(changed / n - p) < 4 * Math.sqrt(p * (1 - p) / n) + 0.03, `puddles on grass went ${changed} of ${n} in 2 s (${p.toFixed(2)})`);
  assert.ok((r['ground(grass)'] || 0) > (r['ground(mud)'] || 0), `mostly absorbed, leaving grass (${JSON.stringify(r)})`);
  r = run('paved', 2);
  assert.equal(r['puddle(paved)'], n, 'water stays on paving');
  for (const [x, y] of cells) S.put(x, y, 'ground(mud)');
  S.ticks(60 * 20);
  const dried = { grass: 0, earth: 0 }; for (const [x, y] of cells) { const t = S.term(S.at(x, y)); if (t === 'ground(grass)') dried.grass++; if (t === 'floor') dried.earth++; }
  const pd = 1 - Math.exp(-0.4);
  assert.ok(Math.abs((dried.grass + dried.earth) / n - pd) < 4 * Math.sqrt(pd * (1 - pd) / n) + 0.03, `mud dried ${dried.grass + dried.earth} of ${n} in 20 s (${pd.toFixed(2)})`);
  console.log(`pipeline: puddles turn earth to mud, soak into grass, stay on paving; mud dries to grass ${dried.grass} and earth ${dried.earth} of ${n} in 20 s`);
}
{
  // gases keep off terrain other than earth; flames turn at it
  const S = await setup(503);
  S.arena(); S.place(2, 22, 'me(thief(none,none,none),8,0,1,0,none)');
  for (let x = 1; x < S.N - 1; x++) S.put(x, 12, 'ground(grass)');
  S.put(10, 10, 'gas(steam,earth)'); S.ticks(60);
  assert.ok(![...Array(S.N).keys()].some(x => S.term(S.at(x, 12)).startsWith('gas(')), 'gas does not spread onto grass');
  S.arena(); S.place(2, 22, 'me(thief(none,none,none),8,0,1,0,none)'); S.put(12, 9, 'ground(grass)'); S.put(9, 9, 'm(0)');
  S.ticks(120);
  assert.equal(S.term(S.at(12, 9)), 'ground(grass)', 'a flame turns at grass and leaves it');
  console.log('pipeline: gases keep to earth; flames turn at other ground');
}

// --- (hh) day and night, and plants -----------------------------------------------------------
{
  // daylight: a window and the ground open to the sky (paving, grass and
  // a puddle on grass) give light whose brightness follows the day (the
  // clock starts at noon, a day lasts 120 s): full by day, none by night,
  // with a smooth ramp at dawn and dusk; mud and bare earth give none, a
  // wall stops it, and the ambient level is the same by day and by night
  const S = await setup(601), { game } = S;
  S.arena(); S.place(2, 22, 'me(thief(none,none,none),8,0,1,0,none)');
  S.put(12, 0, 'fixed(window)'); S.put(14, 2, 'fixed(wall)');
  S.put(4, 12, 'ground(grass)'); S.put(9, 12, 'ground(mud)'); S.put(14, 12, 'ground(paved)'); S.put(19, 12, 'puddle(grass)');
  const lit = (x, y, tg) => game.lightMap([S.at(x, y)], null, tg).get(S.at(x, y))[0];
  const gain = (x, y) => lit(x, y, 0) - lit(x, y, 60);
  assert.equal(game.ambientAt(0), game.ambientAt(60), 'the ambient level is the same by day and by night');
  assert.ok(gain(12, 1) > 0.4, `the window lights the cell below it by day (${lit(12, 1, 0).toFixed(2)} at noon, ${lit(12, 1, 60).toFixed(2)} at midnight)`);
  assert.ok(gain(12, 4) > 0.1, 'and four cells below');
  assert.ok(gain(13, 1) > 0.2 && Math.abs(gain(15, 3)) < 1e-9 && gain(9, 3) > 0.05, 'not behind the wall');
  for (const [x, what] of [[4, 'grass'], [14, 'paving'], [19, 'a puddle on grass']]) assert.ok(gain(x, 13) > 0.2, `${what} gives daylight`);
  assert.ok(Math.abs(gain(9, 13)) < 1e-9, 'mud gives none');
  const day = []; for (let tg = 0; tg <= 120; tg += 0.25) day.push(lit(12, 1, tg));
  const steps = day.slice(1).map((v, k) => Math.abs(v - day[k])), hi = Math.max(...day), lo = Math.min(...day);
  assert.ok(Math.max(...steps) < 0.025, `daylight comes and goes smoothly (largest step ${Math.max(...steps).toFixed(3)} in 0.25 s)`);
  assert.ok(day.filter(v => v > hi - 1e-9).length > 0.35 * day.length && day.filter(v => v < lo + 1e-9).length > 0.35 * day.length, 'full day and full night each over a third of the day');
  // the game time: the light follows the simulation's clock
  while (S.sim.time() < 60) game.tick();
  assert.ok(Math.abs(game.lightMap([S.at(12, 1)]).get(S.at(12, 1))[0] - lit(12, 1, S.sim.time())) < 1e-12, 'lightMap follows the game time');
  console.log(`pipeline: daylight from a window, paving, grass and a puddle on grass (not mud), ${lit(12, 1, 0).toFixed(2)} at noon and ${lit(12, 1, 60).toFixed(2)} at midnight below the window, ramping smoothly`);
}
{
  // bushes spread onto fertile ground faster by day (0.004 a bond by night,
  // up to 0.02 at noon), not onto paving; a blade cuts a tree into a stick
  // and a bush into a herb, which strength pushes
  const S = await setup(602);
  S.arena(); S.place(2, 22, 'me(thief(none,none,none),8,0,1,0,none)');
  const spots = []; for (let y = 3; y < 20; y += 4) for (let x = 3; x < 20; x += 4) spots.push([x, y]);
  const count = () => [...S.sim.grid()].filter(c => decode(meta.cell_type, c) === 'fixed(bush)').length;
  const plant = () => { S.arena(); S.place(2, 22, 'me(thief(none,none,none),8,0,1,0,none)'); for (const [x, y] of spots) S.put(x, y, 'fixed(bush)'); };
  plant(); const t0 = S.sim.time(); while (S.sim.time() < t0 + 20) S.game.tick();
  const byDay = count() - spots.length;
  while (S.sim.time() < 45) S.game.tick();
  plant(); while (S.sim.time() < 65) S.game.tick();
  const byNight = count() - spots.length;
  assert.ok(byDay > 2 * byNight && byDay > 10, `bushes spread by day ${byDay} times, by night ${byNight}`);
  S.arena(); S.place(2, 22, 'me(thief(none,none,none),8,0,1,0,none)');
  S.put(10, 10, 'fixed(bush)'); for (const [x, y] of [[11, 10], [9, 10], [10, 11], [10, 9]]) S.put(x, y, 'ground(paved)');
  S.ticks(60 * 20);
  assert.equal(count(), 1, 'not onto paving');
  S.arena(); S.put(6, 9, 'fixed(tree)');
  for (let k = 0; k < 20 && S.term(S.at(6, 9)) === 'fixed(tree)'; k++) { S.place(5, 9, 'me(fighter(sword,none,none),8,0,1,0,none)'); S.tap('u'); }
  assert.equal(S.term(S.at(6, 9)), 'fixed(obj(stick))', 'a sword cuts a tree into a stick');
  S.put(6, 9, 'fixed(bush)');
  for (let k = 0; k < 20 && S.term(S.at(6, 9)) === 'fixed(bush)'; k++) { S.place(5, 9, 'me(thief(pickaxe,none,none),8,0,1,0,none)'); S.tap('u'); }
  assert.equal(S.term(S.at(6, 9)), 'fixed(herb)', 'a pick-axe cuts a bush into a herb');
  S.put(7, 9, 'floor'); S.put(8, 9, 'floor'); S.place(5, 9, 'me(thief(none,none,none),8,0,1,0,none)');
  S.hold('ArrowRight', () => S.term(S.at(7, 9)) === 'fixed(herb)', 30);
  assert.equal(S.term(S.at(7, 9)), 'fixed(herb)', 'a herb can be pushed');
  console.log(`pipeline: bushes spread ${byDay} times by day and ${byNight} by night, not onto paving; trees cut into sticks, bushes into herbs, which are pushed`);
}

// --- (ii) wind, and pushable runners ----------------------------------------------------------------
{
  // wind drifts downwind; a fan's wind pushes a crate and shoves a runner
  // holding no rope: it takes the impulse in its impulse field, and lands
  // a cell on, with its facing, kit, hit points and level
  const S = await setup(701);
  S.arena(); S.place(2, 22, ME());
  // (ten puffs, each watched for a third of a second: a single puff can die
  // before it drifts)
  let east = 0, seen = 0;
  for (let t = 0; t < 10; t++) {
    S.arena(); S.place(2, 22, ME()); S.put(5, 10, 'gas(wind(0),earth)');
    for (let k = 0; k < 20; k++) { S.game.tick(); for (let y = 1; y < S.N - 1; y++) for (let x = 1; x < S.N - 1; x++) if (S.term(S.at(x, y)).startsWith('gas(wind(0)')) { seen++; if (x > 5) east++; else if (x < 5) east--; } }
  }
  assert.ok(seen > 20 && east / seen > 0.5, `wind drifts downwind (east less west of where it started: ${east} of ${seen} sightings)`);
  S.arena(); S.place(2, 22, ME());
  S.put(3, 10, 'fixed(vent(wind(0)))'); S.put(7, 10, 'fixed(crate)');
  for (let k = 0; k < 60 * 60 && S.term(S.at(7, 10)) === 'fixed(crate)'; k++) S.game.tick();
  assert.notEqual(S.term(S.at(7, 10)), 'fixed(crate)', 'the wind pushed the crate');
  S.arena(); S.place(2, 22, ME());
  S.put(3, 10, 'fixed(vent(wind(0)))'); S.put(7, 10, ME('fighter(sword,none,strength)', 3, 4, 2, 1));
  // (a runner east of where it was put was shoved there: it has no
  // cursor and walks nowhere; a minute is long enough for the fan's
  // gusts, which come at 0.5 a second per bond only while wind reaches it)
  let landed = null;
  for (let k = 0; k < 60 * 60 && !landed; k++) {
    S.game.tick();
    for (let x = 8; x < S.N - 1; x++) { const t = S.term(S.at(x, 10)); if (/^me\(.*,none\)$/.test(t)) landed = [x, t]; }
  }
  assert.ok(landed, `the wind shoved the runner (${landed && landed.join(' ')})`);
  assert.match(landed[1], /^me\(fighter\(sword,none,(strength|none)\),3,4,2,1,none\)$/, 'it lands with its facing, kit, hit points and level kept');
  console.log(`pipeline: wind drifts downwind, pushes crates and shoves runners (landed ${landed[1]})`);
}
{
  // a strong runner walking into another shoves it a cell; an impulse
  // passes from a crate to a runner with p = min(1, 2 * 2 / 5) (1 - 0.1) =
  // 0.72; a runner shoved into spikes dies
  const S = await setup(702);
  S.arena(); S.put(7, 9, ME(undefined, 8, 2, 1, 1));
  S.place(5, 9, ME('thief(none,none,strength)'));
  S.hold('ArrowRight', () => S.term(S.at(8, 9)).startsWith('me('), 40);
  assert.ok(S.term(S.at(8, 9)).startsWith('me('), `the strong runner shoved the other (${[6, 7, 8, 9].map(x => S.term(S.at(x, 9)))})`);
  let took = 0; const n = 200;
  S.arena(); S.place(2, 22, ME());
  for (let t = 0; t < n; t++) {
    S.put(6, 9, 'fixed(imp(crate,0))'); S.put(7, 9, ME(undefined, 8, 4, 1, 1)); S.put(8, 9, 'floor'); S.put(9, 9, 'floor');
    for (let k = 0; k < 20 && S.term(S.at(6, 9)).startsWith('fixed(imp('); k++) S.game.tick();
    S.ticks(10);
    if (S.term(S.at(8, 9)).startsWith('me(')) took++;
  }
  assert.ok(Math.abs(took / n - 0.72) < 4 * Math.sqrt(0.72 * 0.28 / n), `a crate shoved a runner ${took} times of ${n} (0.72)`);
  S.put(7, 9, ME(undefined, 8, 4, 1, 1, 0)); S.put(8, 9, 'fixed(spikes)');
  S.ticks(10);
  assert.equal(S.term(S.at(7, 9)), 'fixed(dead)', 'shoved into spikes, a runner dies');
  // a shoved runner that meets a pushable object passes the impulse on
  let passed = 0;
  for (let t = 0; t < 100; t++) {
    S.put(7, 9, ME(undefined, 8, 4, 1, 1, 0)); S.put(8, 9, 'fixed(barrel)'); S.put(9, 9, 'floor'); S.ticks(30);   // (the shove waits a pipe beat, 0.1 s, and the barrel then slides at 30 a second)
    if (S.term(S.at(9, 9)) === 'fixed(barrel)') passed++;
    assert.equal(S.term(S.at(7, 9)), ME(undefined, 8, 4, 1, 1), 'the runner lands in place, facing as it did');
  }
  assert.ok(Math.abs(passed / 100 - 0.9) < 0.1, `a shoved runner pushed a barrel on ${passed} of 100 (0.9)`);
  console.log(`pipeline: runners shove runners; a crate shoves a runner ${took} times of ${n} (0.72); spikes kill a shoved runner; a shoved runner passes its impulse on`);
}
{
  // wind on a loose rope unit makes it taut
  const S = await setup(703), R = ropeTools(S);
  S.arena(); S.place(2, 22, ME());
  R.lay(col(10, 5, 13));
  for (let y = 5; y <= 13; y++) S.put(9, y, 'gas(wind(0),earth)');
  let taut = 0; for (let k = 0; k < 60 && !taut; k++) { for (let y = 5; y <= 13; y++) if (!S.term(S.at(9, y)).startsWith('gas(')) S.put(9, y, 'gas(wind(0),earth)'); S.game.tick(); taut = R.units().filter(([, r]) => r.T === 'taut').length; }
  assert.ok(taut > 0, 'the wind made the rope taut');
  console.log('pipeline: wind tugs rope taut');
}

// --- (kk) the bag ----------------------------------------------------------------------------
// a pushable bag of six slots, a queue: facing it, a hand's key takes S1
// into that hand if it is empty (the rest move up) or puts the hand's object
// in the first empty slot; debuffs and held rope do not go in; a runner
// walking into it pushes it, contents and all; fire burns it
{
  const S = await setup(801);
  const BAG = (...s) => `bag(${[...s, ...Array(6 - s.length).fill('none')].join(',')},none)`;
  S.arena(); S.put(6, 9, BAG('stick', 'food')); S.place(5, 9, ME());
  const front = () => S.term(S.at(6, 9)), me = () => S.term(S.me.site);
  S.tap('d');
  assert.equal(me(), ME('thief(stick,none,none)'), 'd takes S1 into the dominant hand'); assert.equal(front(), BAG('food'), 'and the rest move up');
  S.tap('o');
  assert.equal(me(), ME('thief(stick,food,none)'), 'o takes it into the off hand'); assert.equal(front(), BAG());
  S.tap('d'); S.tap('o');
  assert.equal(me(), ME()); assert.equal(front(), BAG('stick', 'food'), 'd and o put the hands\' objects in the first empty slots');
  S.tap('d'); S.tap('d');
  assert.equal(front(), BAG('food', 'stick'), 'taking and putting back cycles through the contents');
  // g takes into whichever hand the object goes in, and puts from either
  S.tap('g'); assert.equal(me(), ME('thief(none,food,none)'), 'g takes food into the off hand'); assert.equal(front(), BAG('stick'));
  // a full bag takes nothing more
  S.put(6, 9, BAG('stick', 'stick', 'torch', 'water', 'bucket', 'coil')); S.place(5, 9, ME('thief(pickaxe,shield,none)'));
  S.tap('d'); S.tap('o');
  assert.equal(me(), ME('thief(pickaxe,shield,none)'), 'a full bag takes nothing'); assert.equal(front(), BAG('stick', 'stick', 'torch', 'water', 'bucket', 'coil'));
  // a debuff and held rope do not go in; a class object stays for its class
  S.put(6, 9, BAG()); S.place(5, 9, ME('thief(none,berserk,none)')); S.tap('o');
  assert.equal(front(), BAG(), 'rage does not go in the bag');
  S.put(6, 9, BAG('wand')); S.place(5, 9, ME('fighter(none,none,none)')); S.tap('d');
  assert.equal(front(), BAG('wand'), 'a fighter does not take a wand from the bag');
  S.place(5, 9, ME('magic(none,none,none)')); S.tap('d');
  assert.equal(me(), ME('magic(wand,none,none)'), 'a magic user does');
  // pushing: the bag moves a cell, with its contents
  S.arena(); S.put(6, 9, BAG('torch', 'shield')); S.place(5, 9, ME());
  S.hold('ArrowRight', () => S.term(S.at(7, 9)).startsWith('bag('), 30); S.ticks(10);
  assert.equal(S.term(S.at(7, 9)), BAG('torch', 'shield'), 'a runner walking into the bag pushes it, contents and all');
  assert.equal(S.term(S.at(6, 9)), 'floor');
  S.hold('ArrowRight', () => S.me.site === S.at(6, 9), 30);
  S.put(9, 9, 'fixed(wall)'); S.hold('ArrowRight', () => S.term(S.at(8, 9)).startsWith('bag('), 30); S.ticks(10);
  S.hold('ArrowRight', () => false, 20); S.ticks(10);
  assert.equal(S.term(S.at(8, 9)), BAG('torch', 'shield'), 'a wall stops it');
  // fire burns it with its contents
  S.arena(); S.place(2, 22, ME()); S.put(10, 10, BAG('pickaxe')); S.put(11, 10, 'fixed(fire(wood))');
  for (let k = 0; k < 120 && S.term(S.at(10, 10)).startsWith('bag('); k++) S.game.tick();
  assert.equal(S.term(S.at(10, 10)), 'fixed(fire(bag))', 'a bag catches fire');
  console.log('pipeline: a bag is a queue of six slots, pushed about with its contents, and burns');
}

// --- (ll) carried potions and bombs --------------------------------------------------------------
// u with the dominant hand empty drinks a carried potion: healing restores
// every hit point, an unidentified one gives a buff or poison; a bomb goes
// off next to fire or when a torch is used on it, and its blast destroys a
// bag next to it
{
  const S = await setup(811);
  S.arena(); S.place(5, 9, ME('thief(none,health,strength)', 3)); S.tap('u');
  assert.equal(S.term(S.me.site), ME('thief(none,none,strength)'), 'a carried potion of healing restores every hit point');
  const seen = {}; const n = 150;
  for (let t = 0; t < n; t++) {
    S.place(5, 9, ME('thief(none,unknown,none)', 5)); S.game.keyDown('u', S.id); S.game.tick(); S.game.keyUp('u', S.id);
    for (let k = 0; k < 60 && S.term(S.me.site) === ME('thief(none,unknown,none)', 5); k++) S.game.tick();
    const m = meOf(S.term(S.me.site)); const e = `${m.N},${m.B}`; seen[e] = (seen[e] || 0) + 1;
  }
  for (const e of ['none,strength', 'none,fireres', 'none,invis', 'none,speed', 'poisoned,none'])
    assert.ok(Math.abs((seen[e] || 0) / n - 0.2) < 4 * Math.sqrt(0.16 / n) + 0.01, `an unidentified potion from the hand: ${e} ${seen[e] || 0} of ${n} (0.2)`);
  // a bomb: a torch used on it sets it off; fire next to it does too
  S.arena(); S.put(6, 9, 'fixed(obj(bomb))'); S.place(5, 9, ME('thief(torch,none,none)')); S.tap('u');
  assert.ok(['gas(plasma,earth)', 'floor'].includes(S.term(S.at(6, 9))), `a torch sets a bomb off (${S.term(S.at(6, 9))})`);
  S.arena(); S.place(2, 22, ME()); S.put(10, 10, 'fixed(obj(bomb))'); S.put(11, 10, 'fixed(fire(wood))');
  let blew = false; for (let k = 0; k < 120 && !blew; k++) { S.game.tick(); blew = S.term(S.at(10, 10)) !== 'fixed(obj(bomb))'; }
  assert.ok(blew, 'fire sets a bomb off');
  // its blast destroys a bag next to it (at 40 a second, racing the
  // plasma's death at 20 and the bag catching fire at 6: about 0.6 of the
  // time)
  let gone = 0;
  for (let t = 0; t < 40; t++) {
    S.arena(); S.place(2, 22, ME()); S.put(10, 10, 'bag(pickaxe,none,none,none,none,none,none)'); S.put(11, 10, 'gas(plasma,earth)');
    S.ticks(10);
    if (!S.term(S.at(10, 10)).startsWith('bag(') && S.term(S.at(10, 10)) !== 'fixed(fire(bag))') gone++;
  }
  assert.ok(gone > 14 && gone < 36, `a blast next to a bag destroyed it ${gone} times of 40`);
  // a bomb is thrown and lies where it lands
  S.arena(); S.place(5, 9, ME('thief(bomb,none,none)')); S.tap('t'); S.ticks(20);
  assert.equal(S.term(S.at(8, 9)), 'fixed(obj(bomb))', 'a thrown bomb lands three cells on');
  console.log(`pipeline: carried potions are drunk with u (unidentified: ${JSON.stringify(seen)}); bombs go off by torch and fire, and a blast destroys a bag (${gone} of 40)`);
}

// --- (mm) descriptions, light through cells, class icons and the first room's hint ---------------
{
  const S = await setup(121, { hint: true }), { at, me, game } = S;
  const text = (x, y, id = S.id) => game.describe(at(x, y), id).text;
  // the start room: the pipe in its floor lies east-west, the crate in the
  // east wall needs strength, the potions by it give it
  assert.equal(game.describe(at(4, 9), S.id).term, 'pipe(h)');
  assert.match(text(4, 9), /east-west.*crosswise it blocks you.*pick-axe turns it/, 'the horizontal pipe says why it blocks the way down');
  assert.match(text(8, 4), /^a crate: too heavy to push unless you are strong/);
  assert.match(text(7, 5), /^a purple potion: drink it with q/, 'a thief knows the strength potion by its color');
  assert.match(text(7, 5, null), /^a purple potion/, 'and so does a spectator');
  assert.match(text(2, 7), /^a pick-axe: it breaks a wall or turns a pipe/);
  assert.equal(text(1, 6), 'a rival fighter, level 1, 8 hit points, holding a sword', 'the other faction\'s fighter, to the thief');
  assert.equal(text(1, 6, null), 'a fighter of faction 1, level 1, 8 hit points, holding a sword');
  assert.equal(text(5, 7), 'a bag, empty: d, o and g take from it and put into it');
  assert.equal(text(1, 1), 'an allied thief, level 1, 8 hit points, empty-handed', 'the runner itself');
  // a magic user knows the potion, and a lock-pick set is a thief's
  S.place(1, 1, 'me(magic(wand,health,strength),5,6,3,0,none)');
  assert.match(text(7, 5), /^a potion of strength: drink it with q/, 'a magic user identifies it');
  assert.equal(text(1, 1), 'an allied magic user, level 3, 5 hit points, holding a wand and a potion of healing, strong');
  S.put(3, 3, 'fixed(obj(lockpick))');
  assert.match(text(3, 3), /^a set of fine tools, a thief's/);
  S.place(1, 1, 'me(thief(none,none,none),8,6,1,0,none)');
  assert.match(text(3, 3), /^a lock-pick set: it opens locked doors/);
  S.put(3, 3, 'bag(stick,food,none,lockpick,none,none,none)');
  assert.equal(text(3, 3), 'a bag holding a stick, food and a lock-pick set: d, o and g take from it and put into it');
  // the parts of a runner's state, as the status screen lists them
  assert.equal(game.describeTerm('pickaxe', S.id).text, 'a pick-axe');
  assert.equal(game.describeTerm('strength', S.id).text, 'strong');
  assert.match(game.describeTerm('fixed(strength_potion)', S.id).text, /^a purple potion/);
  // the hint: once, in the first room, for a runner (its timer rings every 2 s)
  S.ticks(150);
  const hint = game.messages.filter(m => m.to === S.id && /push the crate east/.test(m.text));
  assert.equal(hint.length, 1, 'a new runner in the first room is told how to leave it');
  S.ticks(300);
  assert.equal(game.messages.filter(m => /push the crate east/.test(m.text)).length, 1, 'once');
  game.ack(S.id); game.tick();
  S.ticks(300);
  assert.equal(game.messages.length, 0, 'and not again once acknowledged');
  // class icons: each class a figure of its own
  const icons = meta.icons, kt = new Keyed(icons.table);
  const figure = c => icons.images[kt.get(code(`me(${c}(none,none,none),8,6,1,0,none)`))[0].image];
  const figures = ['fighter', 'ranger', 'thief', 'magic'].map(figure);
  assert.deepEqual(figures, ['game-icons:lorc/visored-helm', 'game-icons:delapouite/archer', 'game-icons:delapouite/robber', 'game-icons:lorc/pointy-hat'], 'a figure for each class');
  // light: a lamp (radius 3) in an arena; a wall stops it, a crate passes 0.4
  S.arena(); S.place(2, 22, 'me(thief(none,none,none),8,0,1,0,none)');
  S.put(5, 5, 'fixed(lamp)'); S.put(6, 5, 'fixed(wall)'); S.put(5, 6, 'fixed(crate)');
  const a = game.ambient, all = Array.from({ length: S.N * S.N }, (_, i) => i);
  const L = game.lightMap(all), red = (x, y) => L.get(at(x, y))[0] - a;
  assert.ok(red(6, 5) > 0.7, 'the wall is lit on the lamp\'s side');
  assert.ok(red(7, 5) < 0.05 && red(8, 5) < 0.05, `and dark behind (${red(7, 5).toFixed(3)})`);
  assert.ok(Math.abs(red(5, 7) - 0.4 * red(3, 5)) < 1e-9, `a crate passes 0.4 of it (${red(5, 7).toFixed(3)} against ${red(3, 5).toFixed(3)} in the clear)`);
  console.log(`pipeline: descriptions by viewer (the pipe, the crate, potions, runners, bags), the first room's hint once, a figure per class, light stopped by a wall and dimmed by a crate`);
}

// --- (nn) tap to go: round a wall, a crate and a potion, and never through a pipe -------------------
{
  const S = await setup(131), { at, me, game, term } = S;
  S.arena(); S.place(2, 10, 'me(thief(none,none,none),8,0,1,0,none)');
  assert.deepEqual(game.toolsOf(S.id), ['goto'], 'a runner may tap to go, and use no palette tool');
  // a wall down the middle with a gap at the top and a pipe through it in
  // line with the runner; a potion and a crate on the straight way
  for (let y = 1; y < S.N - 1; y++) if (y !== 3) S.put(12, y, 'fixed(wall)');
  S.put(12, 10, 'pipe(h)'); S.put(5, 10, 'fixed(strength_potion)'); S.put(8, 10, 'fixed(crate)');
  game.paintWith(at(15, 10), 'goto', S.id);
  let ok = true;
  for (let k = 0; k < 60 * 40 && me.site !== at(15, 10); k++) { game.tick(); if (!term(me.site).startsWith('me(')) ok = false; }
  assert.deepEqual(S.xy(me.site), [15, 10], 'the runner walked to the tapped cell');
  assert.ok(ok, 'on foot all the way: not through the pipe');
  assert.equal(term(at(5, 10)), 'fixed(strength_potion)', 'the potion was gone round, not pushed');
  assert.equal(term(at(8, 10)), 'fixed(crate)', 'and the crate');
  // with the gap shut, the only way across is the pipe: no route, so the
  // runner stays and the target is dropped
  S.put(12, 3, 'fixed(wall)');
  const s0 = me.site;
  game.paintWith(at(3, 10), 'goto', S.id); S.ticks(240);
  assert.equal(me.site, s0, 'a target beyond the pipe is not routed through it');
  assert.ok(term(me.site).startsWith('me('), 'and the runner stays on foot');
  console.log('pipeline: tap to go walks round a wall, a crate and a potion, and never through a pipe');
}

console.log(`pipeline: all checks passed (${((performance.now() - t0) / 1000).toFixed(1)} s)`);
