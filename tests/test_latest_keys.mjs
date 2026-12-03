// Latest-held keys (spec section H): key(K, G) is G = [K is the cursor's
// latest key], and the clocked kernel attempts each cell at its class's
// bound for its site's key value, rescheduling the cell when that value
// changes. The law is the one of independent keys whenever at most one key
// is active, so each check runs a module of each kind (--keys=independent is
// the reference: every bound with every indicator at 1, thinned) on the same
// masks and compares what the cell does:
//   (a) a key held from the start: steps over a span, latest against
//       independent (uniformized, default clocks, declared clocks, the
//       pusher, hands' runner stepping forward with up);
//   (b) a key pressed mid-run, at a cell whose bound for "a cursor, no key"
//       is 0, so that only the reschedule can make it act: the wait from the
//       press to the step, exponential at the key's rate for default clocks
//       (memoryless), and like the reference's with declared clocks, the
//       press falling in the delay (kept) or after it (armed, redrawn);
//   (c) the key released mid-run: no step after it;
//   (d) idle (no cursor) until a cursor with a key arrives: the wait for the
//       first step the key's way;
//   (e) through the game layer (pusher): holding right then down moves down,
//       releasing down moves right again, a stack of held keys;
//   (g) through the game layer (pusher): a tap that cannot act (d with no
//       block to drop) is dropped once released, and suspends no held
//       arrow; one that can act still acts;
//   (f) Pipeline, when its two builds are given: a runner's steps a second
//       with an arrow held and the wait after an arrow pressed mid-run, the
//       idle runner's class bound for every key value, and its attempts.
// tests/test_latest_keys.mjs IND_L IND_I IND_CLK_L IND_CLK_I CLOCKED_L CLOCKED_I PUSHER_L PUSHER_I HANDS_L HANDS_I [PIPELINE_L PIPELINE_I]
import fs from 'node:fs'; import path from 'node:path';
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';
import { instantiate, decode, encode, latestMask, keyValue } from '../runtime/rd_runtime.mjs';
import { Game } from '../runtime/rd_game.mjs';

const [indL, indI, clkL, clkI, ckL, ckI, pusherDir, pusherI, handsL, handsI, pipeL, pipeI] = process.argv.slice(2);
const load = d => ({ meta: JSON.parse(fs.readFileSync(`${d}/model.json`)), wasm: fs.readFileSync(`${d}/model.wasm`), dir: d });
const N = 32, start = 16 * N + 16;
// a move as a step on the torus (1 right, -1 left, N down, -N up)
const wrap = v => { v = ((v % N) + N) % N; return v <= N / 2 ? v : v - N; };
const norm = (at, w) => { const dx = wrap(w % N - at % N), dy = wrap(Math.floor(w / N) - Math.floor(at / N)); return dy === 0 ? dx : dx === 0 ? N * dy : 999; };
// the mask of a cursor with key k latest (or no key: null), in the build's encoding
const held = (b, k) => {
  const keys = b.meta.indicators.keys, j = k === null ? -1 : keys.indexOf(k);
  if (b.meta.indicators.mode === 'latest') return latestMask(j);
  return j < 0 ? 1 : 1 | (1 << (j + 1));
};
const mean = xs => xs.reduce((a, b) => a + b, 0) / xs.length;
const sd = xs => { const m = mean(xs); return Math.sqrt(xs.reduce((a, b) => a + (b - m) ** 2, 0) / (xs.length - 1)); };
// two samples' means agree: |difference| within 4 standard errors
const agree = (xs, ys) => { const se = Math.sqrt(sd(xs) ** 2 / xs.length + sd(ys) ** 2 / ys.length); return { ok: Math.abs(mean(xs) - mean(ys)) <= 4 * se + 1e-12, d: mean(xs) - mean(ys), se }; };
const fmt = x => x.toFixed(3);

// a board of empty cells with the player at the centre (a cursor on it)
async function board(b, seed, playerText = 'me', emptyText = 'empty') {
  const sim = await instantiate(b.wasm, b.meta);
  sim.configure(N, N); sim.seed(seed);
  const g = sim.grid(); g.fill(encode(b.meta.cell_type, emptyText)); g[start] = encode(b.meta.cell_type, playerText);
  for (let i = 0; i < g.length; i++) sim.touch(i);
  return sim;
}
// run with mask(t) at the cursor's site (or none: null) in slices of dt to
// T; the times and directions of the player's moves
async function run(b, seed, mask, T, { dt = 0.002, cursor = true, player = 'me', empty = 'empty' } = {}) {
  const sim = await board(b, seed, player, empty), P = encode(b.meta.cell_type, player);
  let at = start; const ts = [], moves = [];
  for (let t = dt; t < T + 1e-9; t += dt) {
    const m = mask(t - dt);
    if (m !== null) { if (sim.cursorSite(0) < 0) sim.placeCursor(0, at); sim.setIndicators(at, m); }
    else if (cursor && sim.cursorSite(0) >= 0) { sim.setIndicators(at, 0); sim.clearCursor(0); }
    sim.runUntil(t);
    const w = sim.cursorSite(0) >= 0 ? sim.cursorSite(0) : [...sim.grid()].indexOf(P);
    if (w !== at) { ts.push(t); moves.push(norm(at, w)); at = w; }
  }
  return { ts, moves, sim };
}
// (a slice can hold two steps: a move of 1 to 3 is that many steps right)
const isRight = x => x >= 1 && x <= 3, steps = r => r.moves.reduce((a, x) => a + (isRight(x) ? x : 1), 0);
const firstAfter = (r, t0, dir) => { const i = r.ts.findIndex((t, k) => t > t0 && (dir === undefined || (dir === 1 ? isRight(r.moves[k]) : r.moves[k] === dir))); return i < 0 ? Infinity : r.ts[i] - t0; };
const out = [];

// (a) a key held from the start, three kernels: steps over the span agree
const HANDS = 'r(none,none,none,fighter,1,none,3,0)';      // hands' runner, facing east: up steps it forward
for (const [L, I, what, T, S, key, cells] of [[indL, indI, 'uniformized', 2, 40, 'right', {}], [clkL, clkI, 'default clocks', 2, 40, 'right', {}],
                                               [ckL, ckI, 'declared clocks', 2, 40, 'right', {}],
                                               [pusherDir, pusherI, 'pusher', 2, 40, 'right', { player: 'c(plain,p(3,3))', empty: 'c(plain,none)' }],
                                               [handsL, handsI, 'hands', 2, 40, 'up', { player: HANDS, empty: 'empty' }]]) {
  const bL = load(L), bI = load(I);
  assert.equal(bL.meta.indicators.mode, 'latest'); assert.equal(bI.meta.indicators.mode, 'independent');
  const nL = [], nI = [];
  for (let s = 0; s < S; s++) {
    const rl = await run(bL, 100 + s, () => held(bL, key), T, cells), ri = await run(bI, 500 + s, () => held(bI, key), T, cells);
    assert.ok(rl.moves.every(isRight) && ri.moves.every(isRight), `${what}: ${key} held, every step right (${rl.moves} | ${ri.moves})`);
    nL.push(steps(rl)); nI.push(steps(ri));
  }
  const a = agree(nL, nI);
  assert.ok(a.ok && mean(nL) > 4, `${what}: ${key} held, steps in ${T} s: latest ${mean(nL)} against independent ${mean(nI)} (se ${fmt(a.se)})`);
  out.push(`${what} ${fmt(mean(nL))}/${fmt(mean(nI))} steps`);
}

// (b) pressed mid-run where no key means a bound of 0
{
  // default clocks: the wait from the press is Exp(10), whatever came before
  const bL = load(clkL), bI = load(clkI), t0 = 0.3, S = 300, wL = [], wI = [];
  for (let s = 0; s < S; s++) {
    const rl = await run(bL, 1000 + s, t => t < t0 ? held(bL, null) : held(bL, 'right'), t0 + 1.5, { dt: 0.001 });
    assert.equal(rl.ts.filter(t => t <= t0 + 1e-9).length, 0, 'a cursor and no key: no step before the press');
    wL.push(firstAfter(rl, t0, 1));
    if (s < 100) { const ri = await run(bI, 3000 + s, t => t < t0 ? held(bI, null) : held(bI, 'right'), t0 + 1.5, { dt: 0.001 }); wI.push(firstAfter(ri, t0, 1)); }
  }
  assert.ok(wL.every(Number.isFinite), 'every press is answered (the cell was rescheduled)');
  const m = mean(wL), p = wL.filter(w => w <= 0.1).length / S;
  // (slices of 1 ms: the wait is measured up to 1 ms long)
  assert.ok(Math.abs(m - 0.1005) < 4 * 0.1 / Math.sqrt(S), `default clocks: the wait after a press, Exp(10): mean ${fmt(m)} (0.1)`);
  assert.ok(Math.abs(p - (1 - Math.exp(-1))) < 4 * Math.sqrt(0.23 / S), `and within 0.1 s ${fmt(p)} of the time (0.632)`);
  const a = agree(wL, wI);
  assert.ok(a.ok, `default clocks: the wait agrees with independent keys (${fmt(m)} against ${fmt(mean(wI))})`);
  out.push(`press (default clocks) wait ${fmt(m)} s, Exp(10)`);
}
{
  // declared clocks: a press within the delay (t0 = 0.04, the delay 0.1 on
  // average) or after it (t0 = 0.4, armed): the wait agrees with the reference
  const bL = load(ckL), bI = load(ckI), S = 150;
  for (const t0 of [0.04, 0.4]) {
    const wL = [], wI = [];
    for (let s = 0; s < S; s++) {
      const rl = await run(bL, 7000 + s, t => t < t0 ? held(bL, null) : held(bL, 'right'), t0 + 0.5, { dt: 0.001 });
      const ri = await run(bI, 9000 + s, t => t < t0 ? held(bI, null) : held(bI, 'right'), t0 + 0.5, { dt: 0.001 });
      wL.push(firstAfter(rl, t0, 1)); wI.push(firstAfter(ri, t0, 1));
    }
    assert.ok(wL.every(Number.isFinite) && wI.every(Number.isFinite), 'every press is answered');
    const a = agree(wL, wI);
    assert.ok(a.ok, `declared clocks, press at ${t0}: wait ${fmt(mean(wL))} against independent ${fmt(mean(wI))} (se ${fmt(a.se)})`);
    out.push(`press at ${t0} (declared clocks) wait ${fmt(mean(wL))}/${fmt(mean(wI))} s`);
  }
}

// (c) released mid-run: no step after the release
for (const L of [clkL, ckL]) {
  const b = load(L);
  for (let s = 0; s < 10; s++) {
    const r = await run(b, 11000 + s, t => t < 0.5 ? held(b, 'right') : held(b, null), 1.5, { dt: 0.001 });
    assert.ok(r.ts.length > 0, 'steps while held');
    assert.equal(r.ts.filter(t => t > 0.5 + 0.001).length, 0, 'none after the release');
  }
}
out.push('released: no step after');

// (d) idle (no cursor: it wanders at 0.5 a bond) until a cursor with right
// held arrives: the wait for the first right step, against the reference
{
  const bL = load(clkL), bI = load(clkI), t0 = 0.5, S = 200, wL = [], wI = [];
  for (let s = 0; s < S; s++) {
    const rl = await run(bL, 13000 + s, t => t < t0 ? null : held(bL, 'right'), t0 + 1.5, { dt: 0.001 });
    const ri = await run(bI, 15000 + s, t => t < t0 ? null : held(bI, 'right'), t0 + 1.5, { dt: 0.001 });
    wL.push(firstAfter(rl, t0, 1)); wI.push(firstAfter(ri, t0, 1));
  }
  const a = agree(wL, wI);
  assert.ok(a.ok && Math.abs(mean(wL) - 0.1) < 0.03, `idle, then right held: wait ${fmt(mean(wL))} against independent ${fmt(mean(wI))} (0.1)`);
  out.push(`idle then held: wait ${fmt(mean(wL))}/${fmt(mean(wI))} s`);
}

// (e) the game layer: a stack of held keys (pusher)
{
  const require = createRequire(import.meta.url), root = path.resolve(path.dirname(new URL(import.meta.url).pathname), '..');
  const cdir = path.join(root, 'viewer/compiler');
  const rdc = await require(path.join(cdir, 'rdc_core.js')).create({ SWIPL: require(path.join(cdir, 'swipl/swipl-web.js')),
    sources: JSON.parse(fs.readFileSync(path.join(cdir, 'sources.json'), 'utf8')), locateFile: f => path.join(cdir, 'swipl', f) });
  const b = load(pusherDir);
  rdc.play.load(b.meta.source.startsWith('models/') ? b.meta.source : 'models/games/pusher.pl');
  const sim = await instantiate(b.wasm, b.meta), game = new Game(sim, b.meta, null, rdc.play);
  const W = game.levelSize(); sim.configure(W, W); sim.seed(5); game.seed = 5; game.start();
  const id = game.join('pusher'); game.tick();
  const me = game.terminal(id), xy = () => [me.site % W, Math.floor(me.site / W)];
  const g = sim.grid(), none = encode(b.meta.cell_type, 'c(plain,none)');
  // (clear the board around the player, so that it walks freely)
  for (let i = 0; i < g.length; i++) if (i !== me.site) { g[i] = none; sim.touch(i); }
  // (one box left, far off, or every box would be on a goal and the game won)
  const far = ((Math.floor(me.site / W) + W / 2) % W) * W + (me.site + W / 2) % W; g[far] = encode(b.meta.cell_type, "c(plain,box)"); sim.touch(far);
  const p0 = xy();
  game.keyDown('ArrowRight', id); for (let k = 0; k < 30; k++) game.tick();
  const p1 = xy();
  assert.ok(p1[0] > p0[0] && p1[1] === p0[1], `right held: it walks right (${p0} to ${p1})`);
  game.keyDown('ArrowDown', id); for (let k = 0; k < 30; k++) game.tick();
  const p2 = xy();
  assert.ok(p2[1] > p1[1] && Math.abs(p2[0] - p1[0]) <= 1, `down pressed over right: it walks down (${p1} to ${p2})`);
  game.keyUp('ArrowDown', id); for (let k = 0; k < 30; k++) game.tick();
  const p3 = xy();
  assert.ok(p3[0] > p2[0] && Math.abs(p3[1] - p2[1]) <= 1, `down released, right still held: right again (${p2} to ${p3})`);
  game.keyUp('ArrowRight', id); for (let k = 0; k < 3; k++) game.tick();
  const p4 = xy(); for (let k = 0; k < 30; k++) game.tick();
  assert.deepEqual(xy(), p4, 'both released: it stays');
  out.push('game layer: right, down over it, right again');

  // (g) a tap that cannot act suspends nothing (Game.maskLatest): the
  // player holds right with no blocks in hand and taps d (drop a block to
  // the right), which no rule of its cell can take; the latch is dropped at
  // the first tick after the release and the steps right over the next
  // quarter second are those of runs without the latch. With blocks in hand
  // the tap drops one.
  const P = B => encode(b.meta.cell_type, `c(plain,p(${B},3))`), block = encode(b.meta.cell_type, 'c(plain,block)');
  const walk = async (seed, tapKey, blocks) => {
    const s2 = await instantiate(b.wasm, b.meta), g2 = new Game(s2, b.meta, null, rdc.play);
    s2.configure(W, W); s2.seed(seed); g2.seed = seed; g2.start();
    const id2 = g2.join('pusher'); g2.tick();
    const t2 = g2.terminal(id2), gr = s2.grid();
    for (let i = 0; i < gr.length; i++) { gr[i] = i === t2.site ? P(blocks) : none; s2.touch(i); }
    const far2 = (t2.site + W / 2) % W + W * ((Math.floor(t2.site / W) + W / 2) % W); gr[far2] = encode(b.meta.cell_type, 'c(plain,box)'); s2.touch(far2);
    g2.keyDown('ArrowRight', id2); for (let k = 0; k < 12; k++) g2.tick();
    // (the tick it is down d is held, and the latest held key, as a held
    // key that cannot act is: the stack of held keys; the runs without the
    // tap hold d too for that tick, so that only the latch differs)
    let dropped = false;
    g2.keyDown('d', id2); g2.tick(); g2.keyUp('d', id2);
    if (!tapKey) t2.latched.delete('d');
    const x0 = t2.site % W;
    g2.tick(); dropped ||= [...s2.grid()].includes(block);
    const latched = t2.latched.has('d'), regained = s2.grid()[t2.site] !== P(blocks);
    for (let k = 0; k < 15; k++) { g2.tick(); dropped ||= [...s2.grid()].includes(block); }
    return { steps: ((t2.site % W) - x0 + W) % W, latched, dropped, regained };
  };
  const tapped = [], plain = [];
  for (let s = 0; s < 80; s++) {
    const r = await walk(20000 + s, 'd', 0); tapped.push(r.steps);
    // (a block comes back to hand at 0.1 a second, 2.5% of runs here: d can then act)
    if (!r.regained) assert.ok(!r.latched && !r.dropped, 'the tap that cannot act is not latched once released, and drops nothing');
    plain.push((await walk(30000 + s, null, 0)).steps);
  }
  const ag = agree(tapped, plain);
  assert.ok(ag.ok && mean(plain) > 1, `right held, d tapped with no block: ${fmt(mean(tapped))} steps in 0.25 s after the tap against ${fmt(mean(plain))} without it (se ${fmt(ag.se)})`);
  // (the drop fires at 10 a second while the tap is latest, so within the
  // 16 ticks watched with probability 0.93)
  let drops = 0;
  for (let s = 0; s < 40; s++) drops += (await walk(40000 + s, 'd', 2)).dropped;
  assert.ok(drops >= 32, `with blocks in hand the tap drops one (${drops} of 40)`);
  out.push(`unusable tap: ${fmt(mean(tapped))}/${fmt(mean(plain))} steps after it; usable tap dropped ${drops}/40`);
}

// (f) Pipeline
if (pipeL && pipeI) {
  const bL = load(pipeL), bI = load(pipeI), ct = bL.meta.cell_type;
  const RUNNER = 'me(k(thief,none,none,none),8,6,1,0,none)';
  // the idle runner's class: its bound for each key value against the
  // independent build's (every key at once)
  const simL = await instantiate(bL.wasm, bL.meta), simI = await instantiate(bI.wasm, bI.meta);
  simL.configure(8, 8); simI.configure(8, 8);
  const rc = encode(ct, RUNNER), cL = bL.meta.clocks.classes[simL.x.clock_class(rc)], cI = bI.meta.clocks.classes[simI.x.clock_class(rc)];
  const sum = c => c.dir_bounds ? c.dir_bounds.reduce((x, y) => x + y, 0) : 8 * c.alt_bound;
  const perKey = cL.key_bounds.map(sum), keys = bL.meta.indicators.keys;
  assert.ok(perKey[0] < 0.01 * sum(cI), `an idle runner (no cursor) attempts at ${fmt(perKey[0])} a second against ${sum(cI)} with independent keys`);
  assert.ok(Math.max(...perKey) <= sum(cI) + 1e-9, 'no key value above the independent bound');
  out.push(`Pipeline runner bound: no cursor ${fmt(perKey[0])}, cursor ${fmt(perKey[1])}, right ${fmt(perKey[2 + keys.indexOf('right')])}, independent ${sum(cI)} a second`);
  // an arena: floor walled with rock, the runner at the centre
  const arena = async (b, seed) => {
    const sim = await instantiate(b.wasm, b.meta); sim.configure(N, N); sim.seed(seed);
    const g = sim.grid(), floor = encode(ct, 'floor'), rock = encode(ct, 'fixed(rock)');
    for (let y = 0; y < N; y++) for (let x = 0; x < N; x++) g[y * N + x] = (x === 0 || y === 0 || x === N - 1 || y === N - 1) ? rock : floor;
    g[start] = rc; for (let i = 0; i < g.length; i++) sim.touch(i);
    sim.placeCursor(0, start);
    return sim;
  };
  const prun = async (b, seed, mask, T) => {
    const sim = await arena(b, seed); let at = start; const ts = [], moves = [];
    for (let t = 0.005; t < T + 1e-9; t += 0.005) {
      sim.setIndicators(at, mask(t - 0.005)); sim.runUntil(t);
      const w = sim.cursorSite(0); if (w !== at && w >= 0) { ts.push(t); moves.push(norm(at, w)); at = w; }
    }
    return { ts, moves, sim };
  };
  // right held: about 6 steps a second (a beat), the same as independent
  {
    const nL = [], nI = [];
    for (let s = 0; s < 12; s++) {
      const rl = await prun(bL, 200 + s, () => held(bL, 'right'), 2), ri = await prun(bI, 400 + s, () => held(bI, 'right'), 2);
      nL.push(rl.moves.filter(x => x === 1).length); nI.push(ri.moves.filter(x => x === 1).length);
    }
    const a = agree(nL, nI);
    assert.ok(a.ok && mean(nL) > 8, `Pipeline, right held: ${mean(nL)} steps in 2 s against independent ${mean(nI)}`);
    out.push(`Pipeline right held ${fmt(mean(nL))}/${fmt(mean(nI))} steps in 2 s`);
  }
  // pressed mid-run, after a second with a cursor and no key: the wait
  {
    const t0 = 1, wL = [], wI = [];
    for (let s = 0; s < 40; s++) {
      const rl = await prun(bL, 600 + s, t => t < t0 ? held(bL, null) : held(bL, 'right'), t0 + 1);
      const ri = await prun(bI, 800 + s, t => t < t0 ? held(bI, null) : held(bI, 'right'), t0 + 1);
      wL.push(firstAfter(rl, t0, 1)); wI.push(firstAfter(ri, t0, 1));
    }
    assert.ok(wL.every(Number.isFinite), 'Pipeline: every press is answered');
    const a = agree(wL, wI);
    assert.ok(a.ok, `Pipeline, right pressed mid-run: wait ${fmt(mean(wL))} against independent ${fmt(mean(wI))} (se ${fmt(a.se)})`);
    out.push(`Pipeline press wait ${fmt(mean(wL))}/${fmt(mean(wI))} s`);
  }
}
console.log(`latest-held keys: ${out.join('; ')}`);
