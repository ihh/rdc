// Photons that travel, stall at a wall to scan it, and bounce
// (models/test/photons.pl). First single bounces off each kind of
// obstacle: the photon is placed beside it and run until it leaves, and the
// direction it leaves in is checked against the reflection. Then many
// photons in a walled box with a diagonal mirror: photons are conserved,
// never enter a wall, and their bounces send them every way.
//   node tests/test_photons.mjs
import fs from 'node:fs'; import os from 'node:os'; import path from 'node:path';
import { spawnSync } from 'node:child_process';
import assert from 'node:assert/strict';
import { instantiate, decode } from '../runtime/rd_runtime.mjs';

const root = path.resolve(path.dirname(new URL(import.meta.url).pathname), '..');
const out = fs.mkdtempSync(path.join(os.tmpdir(), 'rdc-ph-'));
const r = spawnSync('swipl', ['rdc.pl', '--', 'models/test/photons.pl', out], { cwd: root, encoding: 'utf8' });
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
const code = t => codes.get(t);
const E = dir(1, 0), SE = dir(1, 1), S = dir(0, 1), SW = dir(-1, 1), W = dir(-1, 0), NW = dir(-1, -1), N = dir(0, -1), NE = dir(1, -1);
const label = { [E]: 'E', [SE]: 'SE', [S]: 'S', [SW]: 'SW', [W]: 'W', [NW]: 'NW', [N]: 'N', [NE]: 'NE' };

// --- single bounces
const M = 9, c0 = 4 * M + 4;
function bounce(d, walls) {
  sim.configure(M, M); sim.seed(1);
  const g = sim.grid(); g.fill(code('empty'));
  for (const w of walls) g[c0 + offs[w][1] * M + offs[w][0]] = code('wall');
  g[c0] = code(`ph(${d})`);
  let stalled = false;
  for (let k = 0; k < 200000; k++) {
    sim.run(1);
    const t = names.get(sim.grid()[c0]);
    if (t.startsWith('stall') || t.startsWith('st(')) stalled = true;
    else if (stalled) { assert.match(t, /^ph\(\d\)$/, `after the stall: ${t}`); return +t.slice(3, -1); }
    else if (t === 'empty') throw new Error(`the photon heading ${label[d]} left without meeting the wall`);
  }
  throw new Error('no bounce');
}
const cases = [
  ['NE under a ceiling', NE, [N, NE], SE],
  ['NE against a wall to the east', NE, [NE, E], NW],
  ['NE into a corner', NE, [N, NE, E], SW],
  ['NE onto a lone wall cell', NE, [NE], SW],
  ['E onto a flat wall', E, [NE, E, SE], W],
  ['E onto a staircase rising to the north-west', E, [E, N], S],
  ['E onto a staircase rising to the south-west', E, [E, S], N],
];
for (const [what, d, walls, want] of cases) {
  const got = bounce(d, walls);
  assert.equal(label[got], label[want], `${what}: leaves ${label[got]}, expected ${label[want]}`);
}
console.log(`photons: ${cases.length} bounces leave the way reflection says (${cases.map(c => `${c[0]}: ${label[c[3]]}`).join('; ')})`);

// --- many photons in a box with a diagonal mirror
{
  const B = 24;
  sim.configure(B, B); sim.seed(9);
  const g = sim.grid(); g.fill(code('empty'));
  for (let i = 0; i < B; i++) { g[i] = g[(B - 1) * B + i] = g[i * B] = g[i * B + B - 1] = code('wall'); }
  for (let i = 6; i < 14; i++) g[i * B + i] = code('wall');                // a diagonal mirror
  const wallCells = [...g].map((c, i) => names.get(c) === 'wall' ? i : -1).filter(i => i >= 0).join(',');
  let rng = 3; const rand = () => (rng = (rng * 1103515245 + 12345) % 2147483648) / 2147483648;
  let n = 0;
  while (n < 30) { const i = Math.floor(rand() * B * B); if (names.get(g[i]) === 'empty') { g[i] = code(`ph(${Math.floor(rand() * 8)})`); n++; } }
  const seenDirs = new Set(); let stalledMax = 0;
  for (let s = 0; s < 1500; s++) {
    sim.run(B * B);
    const cells = [...sim.grid()].map(c => names.get(c));
    const photons = cells.filter(t => /^(ph|stall|st)\(/.test(t));
    assert.equal(photons.length, 30, `sweep ${s}: ${photons.length} photons`);
    assert.equal(cells.map((t, i) => t === 'wall' ? i : -1).filter(i => i >= 0).join(','), wallCells, `sweep ${s}: the walls are intact`);
    for (const t of photons) if (t.startsWith('ph(')) seenDirs.add(+t.slice(3, -1));
    stalledMax = Math.max(stalledMax, photons.filter(t => !t.startsWith('ph(')).length);
  }
  assert.equal(seenDirs.size, 8, 'photons went every way');
  console.log(`photons: 30 photons in a walled box with a diagonal mirror, 1,500 sweeps: conserved, never inside a wall, every heading seen; at most ${stalledMax} stalled at once`);
}
