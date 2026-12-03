// Circuits built from polymers (models/circuits/circuits.pl, spec/circuits.md).
// The demonstration board is built by its own begin/0 and run through the
// game layer, 60 ticks a second:
//   (a) every bond on the board is mutual (an out port points at a cell
//       whose in port points back, and the other way round), and the board's
//       shape never changes: only levels and sums do;
//   (b) every gate, the inverter and both transistors give their truth
//       tables at the lamps, with all four input pairs applied to the whole
//       row at once;
//   (c) the half adder adds;
//   (d) the SR latch settles from its start, sets, holds, resets and holds;
//       the time it takes to settle from the symmetric start is reported;
//   (e) the ring oscillator keeps oscillating, with a mean period close to
//       40 hops (2 x 20 cells) at rate 10, 4 s;
//   (f) the delay line passes rising and falling edges in 30 hops each,
//       Gamma(30, 1/10) in law: mean 3 s, sd 0.55 s;
//   (g) the perceptron computes the majority of its three inputs, and with
//       weights changed by the painting tools other threshold functions;
//   (h) the switches flip by the painting tool and by the engineer's space
//       key, once a press;
//   (i) a falling edge sent hard on the heels of a rising one is swallowed
//       when it catches up (a pulse shorter than the wire's spread).
//   (k) XOR from four NANDs gives its truth table; the share of
//       simultaneous input switchings that flash its lamp (a hazard) is
//       reported, beside the single XOR gate's;
//   (l) a feedforward net of three perceptrons computes XOR, and its
//       latency is reported;
//   (j) the trainable perceptron learns OR, AND, majority, x1 and not x2
//       and NAND by the perceptron rule, and never learns XOR.
// node tests/test_circuits.mjs OUT_DIR   (OUT_DIR from rdc.pl on circuits.pl)
import fs from 'node:fs'; import path from 'node:path';
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';
import { instantiate, decode, typeCodes } from '../runtime/rd_runtime.mjs';
import { Game } from '../runtime/rd_game.mjs';

const require = createRequire(import.meta.url);
const root = path.resolve(path.dirname(new URL(import.meta.url).pathname), '..');
const cdir = path.join(root, 'viewer/compiler');
const sources = JSON.parse(fs.readFileSync(path.join(cdir, 'sources.json'), 'utf8'));
for (const f of ['models/lib/circuit_elements.pl', 'models/circuits/circuits.pl'])
  sources[f] = fs.readFileSync(path.join(root, f), 'utf8');
const rdc = await require(path.join(cdir, 'rdc_core.js')).create({
  SWIPL: require(path.join(cdir, 'swipl/swipl-web.js')), sources, locateFile: f => path.join(cdir, 'swipl', f) });
const dir = process.argv[2] || path.join(root, 'out/circuits');
const meta = JSON.parse(fs.readFileSync(`${dir}/model.json`));
const wasm = fs.readFileSync(`${dir}/model.wasm`);
rdc.play.load('models/circuits/circuits.pl', sources['models/circuits/circuits.pl']);

const codes = new Map(), names = new Map();
for (const c of typeCodes(meta.cell_type)) { const t = decode(meta.cell_type, c); if (!t.includes('?') && !codes.has(t)) codes.set(t, c); }
const code = t => { if (!codes.has(t)) throw new Error('no state ' + t); return codes.get(t); };
const nameOf = c => { let t = names.get(c); if (t === undefined) { t = decode(meta.cell_type, c); names.set(c, t); } return t; };
const OFF = meta.world.neighbours;               // directions 0..7, clockwise from east
const opp = d => (d + 4) % 8;

// a state as { f, args } (numbers where they parse)
function parse(t) {
  const m = /^(\w+)(?:\((.*)\))?$/.exec(t);
  const args = m[2] === undefined ? [] : m[2].split(',').map(a => (a === 'null' ? null : /^-?\d+$/.test(a) ? +a : a));
  return { f: m[1], args };
}
// argument positions of each element's in and out ports
const PORTS = {
  w: { in: [0], out: [1] }, inv: { in: [0], out: [1] }, fan: { in: [0], out: [1, 2] },
  gate: { in: [1, 2], out: [3] }, tr: { in: [1, 2], out: [3] }, switch: { in: [], out: [0] },
  lamp: { in: [0], out: [] }, bias: { in: [], out: [0] }, syn: { in: [0, 1], out: [2] },
  soma: { in: [0], out: [1] }, tsoma: { in: [0, 1], out: [2] }, empty: { in: [], out: [] }, eng: { in: [], out: [] },
};

async function setup(seed) {
  const sim = await instantiate(wasm, meta);
  const game = new Game(sim, meta, null, rdc.play);
  sim.configure(40, 40); sim.seed(seed); game.seed = seed; game.start();
  assert.deepEqual(game.scriptErrors || [], [], 'no script failed');
  const N = 40, M = 40;
  const site = (x, y) => y * N + x;
  const at = (x, y) => nameOf(sim.grid()[site(x, y)]);
  const put = (x, y, t) => { sim.grid()[site(x, y)] = code(t); sim.touch(site(x, y)); };
  const nbr = (i, d) => ((Math.floor(i / N) + OFF[d][1] + M) % M) * N + ((i % N) + OFF[d][0] + N) % N;
  const tick = (n = 1) => { for (let k = 0; k < n; k++) game.tick(); };
  const seconds = s => tick(Math.round(s * 60));
  const level = (x, y) => { const p = parse(at(x, y)); return p.args[p.args.length - 1]; };
  const setSwitch = (x, y, L) => { const p = parse(at(x, y)); assert.equal(p.f, 'switch', `a switch at (${x}, ${y})`); put(x, y, `switch(${p.args[0]},${L})`); };
  return { sim, game, N, M, site, at, put, nbr, tick, seconds, level, setSwitch };
}

// (a) the bonds: every port mutual; returns the board's shape (the ports of
// every cell), to compare later
function bonds(B, label) {
  const { sim, N, M, nbr } = B, g = sim.grid(), shape = [];
  for (let i = 0; i < N * M; i++) {
    const p = parse(nameOf(g[i])), P = PORTS[p.f];
    assert.ok(P, `${label}: a known element at ${i} (${nameOf(g[i])})`);
    for (const k of P.out) {
      const d = p.args[k]; if (d === null) continue;
      const q = parse(nameOf(g[nbr(i, d)]));
      assert.ok(PORTS[q.f].in.some(j => q.args[j] === opp(d)), `${label}: the out port of ${nameOf(g[i])} at (${i % N}, ${Math.floor(i / N)}) has no partner`);
    }
    for (const k of P.in) {
      const d = p.args[k]; if (d === null) continue;
      const q = parse(nameOf(g[nbr(i, d)]));
      assert.ok(PORTS[q.f].out.some(j => q.args[j] === opp(d)), `${label}: the in port of ${nameOf(g[i])} at (${i % N}, ${Math.floor(i / N)}) has no partner`);
    }
    shape.push(p.f + ':' + [...P.in, ...P.out].map(k => p.args[k]).join(','));
  }
  return shape.join(' ');
}

const t0 = performance.now();
const B = await setup(1);
const shape0 = bonds(B, 'after begin');
{
  let n = 0; for (const c of B.sim.grid()) if (nameOf(c) !== 'empty') n++;
  console.log(`board: ${n} element cells; every bond mutual`);
}

const logic = {
  nand: (a, b) => 1 - a * b, and: (a, b) => a * b, or: (a, b) => a | b,
  nor: (a, b) => 1 - (a | b), xor: (a, b) => a ^ b, xnor: (a, b) => 1 - (a ^ b),
};
const UNITS = [['nand', 2], ['and', 6], ['or', 10], ['nor', 14], ['xor', 18], ['xnor', 22]];

// --- (b) the row of single elements, (c) the half adder ---------------------
{
  const { setSwitch, level, seconds } = B;
  for (const [a, b] of [[0, 0], [0, 1], [1, 0], [1, 1]]) {
    for (const [, gx] of UNITS) { setSwitch(gx - 1, 1, a); setSwitch(gx + 1, 1, b); }
    setSwitch(26, 1, a);                                   // the inverter's input
    setSwitch(29, 1, a); setSwitch(30, 1, b);              // nmos: signal a, control b
    setSwitch(33, 1, a); setSwitch(34, 1, b);              // pmos
    setSwitch(2, 10, a); setSwitch(12, 10, b);             // half adder
    seconds(5);
    for (const [op, gx] of UNITS) assert.equal(level(gx, 7), logic[op](a, b), `${op}(${a}, ${b})`);
    assert.equal(level(26, 7), 1 - a, `not(${a})`);
    assert.equal(level(31, 7), a & b, `nmos: signal ${a}, control ${b}`);
    assert.equal(level(35, 7), a & (1 - b), `pmos: signal ${a}, control ${b}`);
    assert.equal(level(5, 18), a ^ b, `half adder sum of ${a} and ${b}`);
    assert.equal(level(9, 18), a & b, `half adder carry of ${a} and ${b}`);
  }
  assert.equal(bonds(B, 'after the truth tables'), shape0, 'the board keeps its shape');
  console.log('(b) the six gates, the inverter and both transistors give their truth tables; (c) the half adder adds');
}

// --- (d) the SR latch ----------------------------------------------------------
{
  // from the symmetric start (both inputs high, every level 0) the loop of
  // two NANDs carries two edges, which meet and cancel after a random time
  const settle = [];
  for (let seed = 1; seed <= 12; seed++) {
    const L = await setup(100 + seed);
    let k = 0, stable = 0;
    while (stable < 120 && k < 60 * 120) {
      L.tick(); k++;
      stable = L.level(22, 14) !== L.level(22, 18) ? stable + 1 : 0;
    }
    assert.ok(stable >= 120, `seed ${seed}: the latch settles`);
    settle.push((k - 120) / 60);
  }
  settle.sort((a, b) => a - b);
  const { setSwitch, level, seconds } = B;
  setSwitch(16, 14, 1); setSwitch(16, 18, 1); seconds(10);
  const held = [level(22, 14), level(22, 18)];
  assert.notEqual(held[0], held[1], 'the latch holds Q and not-Q apart');
  setSwitch(16, 14, 0); seconds(3); setSwitch(16, 14, 1); seconds(5);            // set
  assert.deepEqual([level(22, 14), level(22, 18)], [1, 0], 'set');
  seconds(10); assert.deepEqual([level(22, 14), level(22, 18)], [1, 0], 'holds set');
  setSwitch(16, 18, 0); seconds(3); setSwitch(16, 18, 1); seconds(5);            // reset
  assert.deepEqual([level(22, 14), level(22, 18)], [0, 1], 'reset');
  seconds(10); assert.deepEqual([level(22, 14), level(22, 18)], [0, 1], 'holds reset');
  setSwitch(16, 14, 0); seconds(3); setSwitch(16, 14, 1); seconds(5);
  assert.deepEqual([level(22, 14), level(22, 18)], [1, 0], 'set again');
  console.log(`(d) the SR latch sets, holds, resets and holds; from the symmetric start it settled in ` +
              `${settle[0].toFixed(1)} to ${settle[settle.length - 1].toFixed(1)} s (median ${settle[6].toFixed(1)} s, 12 seeds)`);
}

// --- (e) the ring oscillator -----------------------------------------------------
{
  const R = await setup(7);
  const flips = [];
  let last = R.level(26, 13);
  for (let k = 1; k <= 60 * 400; k++) {
    R.tick();
    const v = R.level(26, 13);
    if (v !== last) { flips.push(k / 60); last = v; }
  }
  // the three edges the start leaves on the loop meet and cancel to one; after
  // that the lamp flips once every 20 hops
  const late = flips.filter(t => t >= 100);
  const halves = late.slice(1).map((t, i) => t - late[i]);
  const mean = halves.reduce((a, b) => a + b, 0) / halves.length;
  const sd = Math.sqrt(halves.reduce((a, b) => a + (b - mean) ** 2, 0) / (halves.length - 1));
  assert.ok(late.length > 100, `the ring keeps oscillating (${late.length} flips after 100 s)`);
  assert.ok(Math.abs(2 * mean - 4) < 0.3, `period ${2 * mean} s, against 4 s`);
  assert.ok(Math.abs(sd - Math.sqrt(20) / 10) < 0.15, `half period sd ${sd} s, against ${Math.sqrt(20) / 10}`);
  const early = flips.filter(t => t < 20).length;
  console.log(`(e) the ring oscillator: period ${(2 * mean).toFixed(2)} s (4 s expected), half period sd ${sd.toFixed(3)} s ` +
              `(0.447 expected), ${halves.length} half periods; ${early} flips in the first 20 s`);
}

// --- (f) the delay line ----------------------------------------------------------
{
  const { setSwitch, level, tick } = B;
  const rise = [], fall = [];
  for (let n = 0; n < 100; n++) {
    for (const [v, out] of [[1, rise], [0, fall]]) {
      setSwitch(2, 21, v);
      let k = 0; while (level(32, 21) !== v && k < 60 * 30) { tick(); k++; }
      assert.equal(level(32, 21), v, 'the edge arrives');
      out.push(k / 60);
    }
  }
  const stats = xs => { const m = xs.reduce((a, b) => a + b, 0) / xs.length; return [m, Math.sqrt(xs.reduce((a, b) => a + (b - m) ** 2, 0) / (xs.length - 1))]; };
  const [mr, sr] = stats(rise), [mf, sf] = stats(fall), [ma, sa] = stats([...rise, ...fall]);
  // (each wait is counted in whole ticks, so up to 1/60 s long)
  assert.ok(Math.abs(ma - 3 - 1 / 120) < 4 * 0.548 / Math.sqrt(200), `mean delay ${ma} s, against 3 s`);
  assert.ok(Math.abs(sa - 0.548) < 0.1, `delay sd ${sa} s, against 0.548 s`);
  console.log(`(f) the delay line (30 hops): rising edges ${mr.toFixed(2)} s (sd ${sr.toFixed(2)}), falling ${mf.toFixed(2)} s ` +
              `(sd ${sf.toFixed(2)}), 100 of each; Gamma(30, 0.1) gives 3.00 s (sd 0.55)`);
}

// --- (g) the perceptron ------------------------------------------------------------
{
  const { setSwitch, level, seconds, site, game, tick, at } = B;
  const weights = () => [5, 6, 7].map(x => parse(at(x, 28)).args[3]);
  const bias = () => parse(at(4, 28)).args[1];
  // set the weights and the bias with the painting tools, a click at a time
  const setTo = (ws, b) => {
    for (const [x, w] of [[4, b], ...ws.map((w, i) => [5 + i, w])]) {
      const now = () => (x === 4 ? bias() : weights()[x - 5]);
      for (let guard = 0; now() !== w && guard < 20; guard++) { game.paintWith(site(x, 28), now() < w ? 'raise' : 'lower'); tick(); }
      assert.equal(now(), w, `the weight at (${x}, 28) set to ${w}`);
    }
  };
  const check = (ws, b, label) => {
    for (let m = 0; m < 8; m++) {
      const xs = [m & 1, (m >> 1) & 1, (m >> 2) & 1];
      xs.forEach((v, i) => setSwitch(5 + i, 25, v));
      seconds(4);
      const want = b + xs.reduce((a, v, i) => a + v * ws[i], 0) >= 0 ? 1 : 0;
      assert.equal(level(10, 28), want, `${label}: inputs ${xs}`);
    }
  };
  assert.deepEqual([weights(), bias()], [[1, 1, 1], -2], 'the perceptron starts as majority');
  check([1, 1, 1], -2, 'majority');
  const others = [[[1, 1, 1], -3, 'three-way AND'], [[1, 1, 1], -1, 'three-way OR'], [[2, -2, 0], -1, 'x1 and not x2'],
                  [[-1, -1, -1], 0, 'NOR'], [[2, 1, 1], -2, 'x1 or (x2 and x3)']];
  for (const [ws, b, label] of others) { setTo(ws, b); check(ws, b, label); }
  assert.equal(bonds(B, 'after the perceptron'), shape0, 'the board keeps its shape');
  console.log(`(g) the perceptron computes majority, ${others.map(o => o[2]).join(', ')}, its weights set with the painting tools`);
}

// --- (h) switches flipped by the tool and by the engineer --------------------------
{
  const P = await setup(3);
  const { game, site, level, tick, seconds } = P;
  game.paintWith(site(1, 1), 'flip'); tick();
  assert.equal(level(1, 1), 1, 'the flip tool turns a switch on');
  game.paintWith(site(1, 1), 'flip'); tick();
  assert.equal(level(1, 1), 0, 'and off');
  game.paintWith(site(2, 4), 'flip'); tick();
  assert.match(P.at(2, 4), /^gate\(nand/, 'the flip tool leaves anything but a switch alone');
  const id = game.join('engineer'); tick();
  assert.equal(P.at(2, 1), 'eng(6)', 'the engineer spawns at (2, 1) facing north');
  const tap = key => { game.keyDown(key, id); tick(); game.keyUp(key, id); seconds(0.5); };
  tap('ArrowLeft');
  assert.equal(P.at(2, 1), 'eng(4)', 'the switch to the west blocks the engineer, who turns to face it');
  tap(' ');
  assert.equal(level(1, 1), 1, 'space flips the switch faced');
  assert.equal(level(3, 1), 0, 'and only that one');
  game.keyDown(' ', id); seconds(2); game.keyUp(' ', id); seconds(0.5);
  assert.equal(level(1, 1), 0, 'a held space flips it once');
  tap(' '); seconds(4);
  assert.equal(level(2, 7), 1, 'NAND(1, 0) lights its lamp');
  // (held until it steps, at 8 a second: a tap is latched for 250 ms, and
  // its step misses that one time in seven, as latest-held keys' draws did)
  game.keyDown('ArrowUp', id); for (let k = 0; k < 60 && P.at(2, 0) !== 'eng(6)'; k++) tick(); game.keyUp('ArrowUp', id); tick();
  assert.deepEqual([P.at(2, 0), P.at(2, 1)], ['eng(6)', 'empty'], 'an arrow toward an empty cell steps the engineer');
  console.log('(h) switches flip by the painting tool and by the engineer, once a press');
}

// --- (i) short pulses are swallowed ----------------------------------------------
{
  const { setSwitch, level, tick, seconds } = B;
  const survived = {};
  for (const width of [0.1, 0.5, 2]) {
    let n = 0;
    for (let trial = 0; trial < 60; trial++) {
      setSwitch(2, 21, 1); let seen = false;
      for (let k = 0; k < Math.round(width * 60); k++) { tick(); seen ||= level(32, 21) === 1; }
      setSwitch(2, 21, 0);
      for (let k = 0; k < 60 * 6; k++) { tick(); seen ||= level(32, 21) === 1; }
      for (let x = 3; x <= 32; x++) assert.equal(level(x, 21), 0, 'the line is low again');
      if (seen) n++;
    }
    survived[width] = n / 60;
  }
  assert.ok(survived[0.1] < 0.35, `pulses of 0.1 s mostly swallowed (${survived[0.1]} reach the lamp)`);
  assert.ok(survived[2] >= 0.9, `pulses of 2 s reach the lamp (${survived[2]})`);
  console.log(`(i) pulses reaching the lamp down 30 hops: ${[0.1, 0.5, 2].map(w => `${(100 * survived[w]).toFixed(0)}% of ${w} s pulses`).join(', ')} (60 each)`);
}

// --- (k) XOR from four NANDs, and its hazards ----------------------------------
// Both inputs switched at once, between (0, 0) and (1, 1): the output should
// stay low, but whichever input arrives first opens a window in which the
// output rises. The share of switchings that flash the lamp is measured for
// the four-NAND XOR and for the single XOR gate of the row (whose inputs
// race over equal paths of 4 hops).
{
  const { setSwitch, level, seconds, tick } = B;
  for (const [a, b] of [[0, 0], [0, 1], [1, 0], [1, 1]]) {
    setSwitch(24, 24, a); setSwitch(24, 30, b); seconds(5);
    assert.equal(level(36, 27), a ^ b, `four-NAND XOR(${a}, ${b})`);
  }
  let flashN = 0, flashX = 0;
  const TRIALS = 60;
  for (let n = 0; n < TRIALS; n++) {
    const v = (n + 1) % 2;
    setSwitch(24, 24, v); setSwitch(24, 30, v); setSwitch(17, 1, v); setSwitch(19, 1, v);
    let seenN = false, seenX = false;
    for (let k = 0; k < 60 * 5; k++) { tick(); seenN ||= level(36, 27) === 1; seenX ||= level(18, 7) === 1; }
    assert.equal(level(36, 27), 0, 'four-NAND XOR settles low'); assert.equal(level(18, 7), 0, 'XOR settles low');
    if (seenN) flashN++; if (seenX) flashX++;
  }
  console.log(`(k) XOR from four NANDs gives its truth table; switching both inputs at once flashed its lamp ` +
              `${flashN} times in ${TRIALS}, the single XOR gate's ${flashX} times`);
}

// --- (l) a feedforward net of three perceptrons computes XOR ---------------------
// h1 = OR and h2 = NAND of the inputs, the output AND(h1, h2). The time from
// switching an input to the lamp settling is measured over many switchings.
{
  const { setSwitch, level, seconds, tick } = B;
  for (const [a, b] of [[0, 0], [0, 1], [1, 0], [1, 1]]) {
    setSwitch(2, 33, a); setSwitch(4, 39, b); seconds(6);
    assert.equal(level(25, 36), a ^ b, `the net's XOR(${a}, ${b})`);
  }
  // x2 held high, x1 toggled: the output follows not x1
  setSwitch(4, 39, 1); setSwitch(2, 33, 0); seconds(6);
  const lat = [];
  for (let n = 0; n < 40; n++) {
    const v = (n + 1) % 2; setSwitch(2, 33, v);
    let k = 0; while (level(25, 36) !== 1 - v && k < 60 * 20) { tick(); k++; }
    assert.equal(level(25, 36), 1 - v, 'the net settles');
    lat.push(k / 60); seconds(4);
  }
  lat.sort((a, b) => a - b);
  console.log(`(l) a net of three perceptrons (OR, NAND, then AND) computes XOR; with x2 high, x1 to the lamp takes ` +
              `${lat[20].toFixed(2)} s (median; ${lat[0].toFixed(2)} to ${lat[39].toFixed(2)} s, 40 switchings)`);
}

// --- (j) the trainable perceptron learns -----------------------------------------
// The test is the teacher: an epoch presents the eight input patterns in a
// random order, each with its target, for DWELL seconds. Training stops after
// an epoch in which the output matched every target after each dwell and no
// weight changed at any point. The learning rate is rate(teach, 0.5).
{
  const DWELL = 3, MAX = 40;
  const train = async (f, seed) => {
    const T = await setup(seed);
    const { setSwitch, level, seconds, at } = T;
    const params = () => [16, 17, 18, 19].map(x => { const p = parse(at(x, 28)); return p.f === 'bias' ? p.args[1] : p.args[3]; }).join(',');
    let rng = seed * 7919 + 1; const rand = () => (rng = (rng * 1103515245 + 12345) % 2147483648) / 2147483648;
    for (let epoch = 1; epoch <= MAX; epoch++) {
      const order = [0, 1, 2, 3, 4, 5, 6, 7].sort(() => rand() - 0.5);
      const before = params(); let wrong = 0;
      for (const m of order) {
        const xs = [m & 1, (m >> 1) & 1, (m >> 2) & 1];
        xs.forEach((v, i) => setSwitch(17 + i, 25, v)); setSwitch(20, 31, f(xs));
        seconds(DWELL);
        if (level(22, 28) !== f(xs) || params() !== before) wrong++;
      }
      if (wrong === 0) return { epoch, params: params() };
    }
    return { epoch: null, params: params() };
  };
  const tasks = [['OR', xs => xs[0] | xs[1] | xs[2]], ['AND', xs => xs[0] & xs[1] & xs[2]], ['majority', xs => +(xs[0] + xs[1] + xs[2] >= 2)],
                 ['x1 and not x2', xs => xs[0] & (1 - xs[1])], ['NAND(x1, x2)', xs => 1 - (xs[0] & xs[1])], ['XOR(x1, x2)', xs => xs[0] ^ xs[1]]];
  const report = [];
  for (const [name, f] of tasks) {
    const runs = [];
    for (let seed = 1; seed <= (name.startsWith('XOR') ? 2 : 4); seed++) runs.push(await train(f, 300 + seed));
    report.push(`${name}: ${runs.map(r => r.epoch ?? '-').join(' ')} (${runs[0].params})`);
    if (name.startsWith('XOR')) assert.ok(runs.every(r => r.epoch === null), 'XOR is not learned (not linearly separable)');
    else assert.ok(runs.every(r => r.epoch !== null), `${name} is learned`);
  }
  console.log(`(j) the trainable perceptron, epochs to learn (4 seeds, 2 for XOR, at most 40 epochs; final bias and weights of the first):\n    ${report.join('\n    ')}`);
}

console.log(`test_circuits: all passed (${((performance.now() - t0) / 1000).toFixed(1)} s)`);
