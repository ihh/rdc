// The static drift table (lib/rd_drift.pl) on models/test/drift.pl: the
// 7:24 walker's 24 phases and the Bresenham projectile's 24 programs give
// lines (drift per move, the next period's steps, and an offset that is the
// mean of the cycle's positions about the line), checked exactly against
// their programs; the veering walker gets an expected displacement over the
// horizon, checked against the closed form of its chain (a random walk on
// the 8 headings) and against the compiled module run from each heading;
// the walker on the arrow keys has a line for each key held and none
// without one.
//   node tests/test_drift.mjs
import fs from 'node:fs'; import os from 'node:os'; import path from 'node:path';
import { spawnSync } from 'node:child_process';
import assert from 'node:assert/strict';
import { instantiate, decode } from '../runtime/rd_runtime.mjs';
import { Keyed } from '../runtime/rd_keyed.mjs';

const root = path.resolve(path.dirname(new URL(import.meta.url).pathname), '..');
const out = fs.mkdtempSync(path.join(os.tmpdir(), 'rdc-drift-'));
const r = spawnSync('swipl', ['rdc.pl', '--', 'models/test/drift.pl', out], { cwd: root, encoding: 'utf8' });
assert.equal(r.status, 0, r.stderr || r.stdout);
const meta = JSON.parse(fs.readFileSync(`${out}/model.json`));
const sim = await instantiate(fs.readFileSync(`${out}/model.wasm`), meta);
fs.rmSync(out, { recursive: true });

const D = meta.game.drift, K = new Keyed(D.table), offs = meta.world.neighbours;
const codes = new Map();
for (let c = 0n; c < 1n << BigInt(meta.state_bits); c++) { try { const t = decode(meta.cell_type, c); if (!codes.has(t)) codes.set(t, c); } catch {} }
const entry = (state, sc = 'none') => {
  const row = K.get(codes.get(state)); if (row === undefined) return null;
  const e = D.rows[row][D.scenarios.indexOf(sc)];
  return e === null || e === undefined ? null : D.entries[e];
};
const near = (a, b, tol, what) => assert.ok(Math.abs(a - b) <= tol, `${what}: ${a} against ${b}`);
// a program's line: v, and c = the mean of p_m - v m over its moves
function lineOf(steps) {
  const P = steps.length, v = [0, 1].map(j => steps.reduce((s, d) => s + offs[d][j], 0) / P), c = [0, 0], p = [0, 0];
  steps.forEach((d, m) => { for (const j of [0, 1]) { c[j] += (p[j] - v[j] * m) / P; p[j] += offs[d][j]; } });
  return { v, c };
}
function checkLine(state, steps, what) {
  const e = entry(state);
  assert.ok(e && e.v, `${what}: a line`);
  assert.deepEqual(e.steps, steps, `${what}: the next period's steps`);
  const { v, c } = lineOf(steps);
  for (const j of [0, 1]) { near(e.v[j], v[j], 1e-6, `${what} drift`); near(e.c[j], c[j], 1e-6, `${what} offset`); }
}
assert.equal(D.scenarios[0], 'none', 'the first scenario is no key held');

// the 7:24 walker: phase P steps north-east where floor((P + 1) 7 / 24) > floor(P 7 / 24)
const NE = offs.findIndex(([x, y]) => x === 1 && y === -1), E = offs.findIndex(([x, y]) => x === 1 && y === 0);
const wdir = P => Math.floor((P + 1) * 7 / 24) > Math.floor(P * 7 / 24) ? NE : E;
for (let P = 0; P < 24; P++) checkLine(`w(${P})`, Array.from({ length: 24 }, (_, m) => wdir((P + m) % 24)), `w(${P})`);
assert.deepEqual(entry('w(0)').v, [1, -7 / 24].map(x => Math.round(x * 1e6) / 1e6), 'the walker drifts 24 east for 7 north');

// the projectile: b(A, T) steps A, then A + T, ...
for (let A = 0; A < 8; A++) for (const T of [0, 1, 7])
  checkLine(`b(${A},${T})`, T ? [A, (A + T) % 8] : [A], `b(${A},${T})`);

// the keyed walker: a line for each key, none without one
assert.equal(entry('me'), null, 'no key, no drift');
for (const [k, d] of [['right', 0], ['down', 2], ['left', 4], ['up', 6]]) {
  const e = entry('me', k); assert.ok(e && e.v, `me with ${k}`);
  assert.deepEqual(e.v, offs[d], `me with ${k} held drifts that way`);
}
// (keys change nothing for the others)
for (const k of D.scenarios) assert.deepEqual(entry('w(3)', k), entry('w(3)'), `w with ${k}`);

// the veering walker: ahead at a = 4, turning an eighth either way at b = 1.
// Headings do a random walk on Z8, P_s(k) = (1/8) sum_j cos(2 pi j k / 8)
// exp(-l_j s), l_j = 2 b (1 - cos(2 pi j / 8)), so the displacement over
// tau is sum_k a off[D + k] int_0^tau P_s(k) ds.
const a = 4, b = 1, tau = D.horizon;
const closed = d => {
  const u = [0, 0];
  for (let k = 0; k < 8; k++) {
    let w = 0;
    for (let j = 0; j < 8; j++) { const l = 2 * b * (1 - Math.cos(2 * Math.PI * j / 8)); w += Math.cos(2 * Math.PI * j * k / 8) * (l ? (1 - Math.exp(-l * tau)) / l : tau) / 8; }
    for (const i of [0, 1]) u[i] += a * offs[(d + k) % 8][i] * w;
  }
  return u;
};
const N = 3000, W = 32;
let worst = 0;
for (let d = 0; d < 8; d++) {
  const e = entry(`v(${d})`); assert.ok(e && e.e, `v(${d}): an expected displacement`);
  const u = closed(d);
  for (const i of [0, 1]) near(e.e[i], u[i], 1e-5, `v(${d}) against the closed form`);
  // and the module itself, from that heading, N times
  const s = [0, 0], s2 = [0, 0];
  sim.configure(W, W); sim.seed(1000 + d);
  for (let n = 0; n < N; n++) {
    let g = sim.grid();
    g.fill(codes.get('floor')); const c0 = (W / 2) * W + W / 2; g[c0] = codes.get(`v(${d})`); sim.initClocks();
    const t0 = sim.time(); sim.runUntil(t0 + tau); g = sim.grid();
    const at = g.findIndex(x => x !== codes.get('floor')), dx = at % W - W / 2, dy = Math.floor(at / W) - W / 2;
    [dx, dy].forEach((x, i) => { s[i] += x; s2[i] += x * x; });
  }
  for (const i of [0, 1]) {
    const m = s[i] / N, se = Math.sqrt((s2[i] / N - m * m) / N), z = Math.abs(m - e.e[i]) / se;
    worst = Math.max(worst, z);
    assert.ok(z < 4.5, `v(${d}) component ${i}: simulated ${m.toFixed(3)} +- ${se.toFixed(3)}, table ${e.e[i]}`);
  }
}
console.log(`drift: the 7:24 walker's 24 phases and the projectile's 24 programs give their exact lines (w drifts ${entry('w(0)').v}); the veering walker's expected displacement over ${tau} matches its closed form to 1e-5 and the module (${N} runs a heading, worst ${worst.toFixed(1)} standard errors); the keyed walker drifts by the key held`);
