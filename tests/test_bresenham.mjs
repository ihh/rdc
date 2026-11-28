// Bresenham line-followers (models/test/bresenham.pl): steppers that
// cycle through a program of one or two single steps and bounce off walls
// by reflecting the program. First each of the 24 programs alone in open
// space, followed move by move: every step is the one its phase names.
// Then single bounces off flat walls, corners and lone cells, in all eight
// orientations of the square: the stepper is placed beside the obstacle and
// run until it leaves, and the program it leaves with is checked against
// the reflection. Then many steppers in a walled box with obstacles:
// conserved, never inside a wall, and every program seen.
//   node tests/test_bresenham.mjs
import fs from 'node:fs'; import os from 'node:os'; import path from 'node:path';
import { spawnSync } from 'node:child_process';
import assert from 'node:assert/strict';
import { instantiate, decode } from '../runtime/rd_runtime.mjs';

const root = path.resolve(path.dirname(new URL(import.meta.url).pathname), '..');
const out = fs.mkdtempSync(path.join(os.tmpdir(), 'rdc-bl-'));
const r = spawnSync('swipl', ['rdc.pl', '--', 'models/test/bresenham.pl', out], { cwd: root, encoding: 'utf8' });
assert.equal(r.status, 0, r.stderr || r.stdout);
const meta = JSON.parse(fs.readFileSync(`${out}/model.json`));
const sim = await instantiate(fs.readFileSync(`${out}/model.wasm`), meta);
fs.rmSync(out, { recursive: true });

const offs = meta.world.neighbours, dir = (dx, dy) => offs.findIndex(([x, y]) => x === dx && y === dy);
const names = new Map(), codes = new Map();
for (let c = 0n; c < 1n << BigInt(meta.state_bits); c++) {
  let t; try { t = decode(meta.cell_type, c); } catch { continue; }
  names.set(c, t); if (!codes.has(t)) codes.set(t, c);
}
const code = t => { assert.ok(codes.has(t), `no state ${t}`); return codes.get(t); };
const E = dir(1, 0), SE = dir(1, 1), S = dir(0, 1), SW = dir(-1, 1), W = dir(-1, 0), NW = dir(-1, -1), N = dir(0, -1), NE = dir(1, -1);
const label = { [E]: 'e', [SE]: 'se', [S]: 's', [SW]: 'sw', [W]: 'w', [NW]: 'nw', [N]: 'n', [NE]: 'ne' };
const prog = (a, b) => a === b ? label[a] : `${label[a]}/${label[b]}`;
const go = /^bl\(go,(\d),(\d)\)$/;
// a program [A, B] as a state bl(Kind, A, T), T the turn from A to B
const state = (kind, a, b) => `bl(${kind},${a},${(b - a + 8) % 8})`;

// the 24 programs: [A, B], the step taken next and the one after
const programs = [];
for (let a = 0; a < 8; a++) for (const k of [0, 1, 7]) programs.push([a, (a + k) % 8]);
assert.equal(programs.length, 24);

// follow the stepper at p for one attempt: its new position (or p)
function follow(g, Wd, H, p) {
  if (names.get(g[p]) !== 'empty') return p;
  const x = p % Wd, y = Math.floor(p / Wd);
  for (const [dx, dy] of offs) {
    const q = ((y + dy + H) % H) * Wd + (x + dx + Wd) % Wd;
    if (names.get(g[q]).startsWith('bl(')) return q;
  }
  throw new Error('the stepper vanished');
}

// --- open space: each program, 2n moves, every step the one its phase names
{
  const Q = 32, n = 12;
  for (const [a, b] of programs) {
    sim.configure(Q, Q); sim.seed(11 + a * 8 + b);
    const g = sim.grid(); g.fill(code('empty'));
    let p = 16 * Q + 16; g[p] = code(state('go', a, b));
    let dx = 0, dy = 0, moves = 0;
    for (let k = 0; moves < 2 * n; k++) {
      assert.ok(k < 1e6, `${prog(a, b)}: too few moves`);
      sim.run(1);
      const q = follow(g, Q, Q, p);
      if (q === p) continue;
      const want = moves % 2 ? b : a;
      const [sx, sy] = [((q % Q) - (p % Q) + Q + 1) % Q - 1, (Math.floor(q / Q) - Math.floor(p / Q) + Q + 1) % Q - 1];
      assert.deepEqual([sx, sy], offs[want], `${prog(a, b)}, move ${moves}: stepped (${sx},${sy}), expected ${label[want]}`);
      assert.equal(names.get(g[q]), moves % 2 ? state('go', a, b) : state('go', b, a), `${prog(a, b)}, move ${moves}: the phase advanced`);
      dx += sx; dy += sy; p = q; moves++;
    }
    assert.deepEqual([dx, dy], [n * (offs[a][0] + offs[b][0]), n * (offs[a][1] + offs[b][1])], `${prog(a, b)}: net displacement`);
  }
  console.log(`bresenham: each of the 24 programs in open space takes 24 moves, each the step its phase names (e/ne ends 24 east, 12 north; n/ne 12 east, 24 north)`);
}

// --- single bounces, in each of the 8 symmetries of the square
const M = 9, c0 = 4 * M + 4;
function bounce(a, b, walls) {
  sim.configure(M, M); sim.seed(1 + a * 8 + b + walls.length * 64);
  const g = sim.grid(); g.fill(code('empty'));
  for (const w of walls) g[c0 + offs[w][1] * M + offs[w][0]] = code('wall');
  g[c0] = code(state('go', a, b));
  for (let k = 0; k < 200000; k++) {
    sim.run(1);
    const q = follow(g, M, M, c0);
    if (q === c0) continue;
    const m = go.exec(names.get(g[q]));
    assert.ok(m, `left as ${names.get(g[q])}`);
    const [a2, b2] = [(+m[1] + +m[2]) % 8, +m[1]];        // (it stepped, and its next step is now first)
    assert.equal(q, c0 + offs[a2][1] * M + offs[a2][0], 'it left by the first step of its program');
    return [a2, b2];
  }
  throw new Error('no bounce');
}
// [what, program, walls, the program it leaves with]
const cases = [
  ['ne under a ceiling', [NE, NE], [N, NE], [SE, SE]],
  ['ne against a wall to the east', [NE, NE], [NE, E], [NW, NW]],
  ['ne into a corner', [NE, NE], [N, NE, E], [SW, SW]],
  ['ne onto a lone wall cell', [NE, NE], [NE], [SW, SW]],
  ['e onto a flat wall', [E, E], [NE, E, SE], [W, W]],
  ['e onto a staircase', [E, E], [E, N], [W, W]],
  ['e/ne onto a wall to the east (the e step)', [E, NE], [NE, E, SE], [W, NW]],
  ['ne/e onto a wall to the east (the ne step)', [NE, E], [NE, E, SE], [NW, W]],
  ['ne/e under a ceiling (the ne step)', [NE, E], [NW, N, NE], [SE, E]],
  ['n/ne under a ceiling (the n step)', [N, NE], [NW, N, NE], [S, SE]],
  ['ne/n under a ceiling (the ne step)', [NE, N], [NW, N, NE], [SE, S]],
  ['ne/n onto a wall to the east (the ne step)', [NE, N], [NE, E, SE], [NW, N]],
  ['ne/e into a corner (the ne step)', [NE, E], [NW, N, NE, E, SE], [SW, W]],
  ['e/ne into a corner (the e step)', [E, NE], [NW, N, NE, E, SE], [W, NW]],
  ['ne/e onto a lone wall cell', [NE, E], [NE], [SW, W]],
];
// the symmetries: rotations by 90 degrees, and those followed by negating y
const syms = [0, 2, 4, 6].flatMap(t => [d => (d + t) % 8, d => (8 - d + t) % 8]);
let nb = 0;
for (const [what, [a, b], walls, want] of cases) {
  for (const [si, f] of syms.entries()) {
    const got = bounce(f(a), f(b), walls.map(f));
    assert.equal(prog(...got), prog(f(want[0]), f(want[1])), `${what} (symmetry ${si}): leaves ${prog(...got)}, expected ${prog(f(want[0]), f(want[1]))}`);
    nb++;
  }
}
console.log(`bresenham: ${nb} bounces (${cases.length} cases in 8 orientations) leave with the reflected program (${cases.map(c => `${c[0]}: ${prog(...c[3])}`).join('; ')})`);

// --- many steppers in a box with obstacles
{
  const B = 28, K = 40;
  sim.configure(B, B); sim.seed(9);
  const g = sim.grid(); g.fill(code('empty'));
  for (let i = 0; i < B; i++) { g[i] = g[(B - 1) * B + i] = g[i * B] = g[i * B + B - 1] = code('wall'); }
  for (let i = 6; i < 14; i++) g[i * B + 9] = code('wall');                // a vertical bar
  for (let i = 12; i < 22; i++) g[18 * B + i] = code('wall');              // a horizontal bar
  for (let i = 4; i < 9; i++) g[(22 - i) * B + 14 + i] = code('wall');     // a diagonal staircase
  g[6 * B + 20] = code('wall');                                            // a lone cell
  const wallCells = [...g].map((c, i) => names.get(c) === 'wall' ? i : -1).filter(i => i >= 0).join(',');
  let rng = 3; const rand = () => (rng = (rng * 1103515245 + 12345) % 2147483648) / 2147483648;
  let n = 0;
  while (n < K) {
    const i = Math.floor(rand() * B * B), [a, b] = programs[Math.floor(rand() * 24)];
    if (names.get(g[i]) === 'empty') { g[i] = code(state('go', a, b)); n++; }
  }
  const seen = new Set(); let stalledMax = 0;
  for (let s = 0; s < 1500; s++) {
    sim.run(B * B);
    const cells = [...sim.grid()].map(c => names.get(c));
    const steppers = cells.filter(t => t.startsWith('bl('));
    assert.equal(steppers.length, K, `sweep ${s}: ${steppers.length} steppers`);
    assert.equal(cells.map((t, i) => t === 'wall' ? i : -1).filter(i => i >= 0).join(','), wallCells, `sweep ${s}: the walls are intact`);
    for (const t of steppers) { const m = go.exec(t); if (m) seen.add(`${m[1]},${(+m[1] + +m[2]) % 8}`); }
    stalledMax = Math.max(stalledMax, steppers.filter(t => !go.test(t)).length);
  }
  assert.equal(seen.size, 24, `programs seen: ${[...seen].map(s => prog(...s.split(',').map(Number))).join(' ')}`);
  console.log(`bresenham: ${K} steppers in a walled box with bars, a staircase and a lone cell, 1,500 sweeps: conserved, never inside a wall, all 24 programs seen; at most ${stalledMax} stalled at once`);
}
