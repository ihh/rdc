// Neighborhood rules (update_hood/6, lib/rd_hood.pl; models/test/hood.pl),
// tabulated by brute force and run on the uniformized kernel. A lone
// particle that hops into each empty neighbor at rate 1 spreads with mean
// squared displacement 4t, as the pair rule would; and an empty cell between
// two b's becomes an a while both b's vanish, which reads three cells and
// writes three: b's are lost exactly two for each a made.
//   node tests/test_hood.mjs
import fs from 'node:fs'; import os from 'node:os'; import path from 'node:path';
import { spawnSync } from 'node:child_process';
import assert from 'node:assert/strict';
import { instantiate, decode } from '../runtime/rd_runtime.mjs';

const root = path.resolve(path.dirname(new URL(import.meta.url).pathname), '..');
const out = fs.mkdtempSync(path.join(os.tmpdir(), 'rdc-hood-'));
const r = spawnSync('swipl', ['rdc.pl', '--', 'models/test/hood.pl', out], { cwd: root, encoding: 'utf8' });
assert.equal(r.status, 0, r.stderr);
assert.match(r.stderr, /update_hood\/6 is tabulated by brute force/, 'the compiler warns');
const meta = JSON.parse(fs.readFileSync(`${out}/model.json`));
const sim = await instantiate(fs.readFileSync(`${out}/model.wasm`), meta);
fs.rmSync(out, { recursive: true });
const code = t => { for (let c = 0n; c < 4n; c++) if (decode(meta.cell_type, c) === t) return c; throw new Error(t); };
const E = code('empty'), A = code('a'), B = code('b');

// diffusion: one particle, many runs, its squared displacement at t = 2
const N = 32, T = 2, RUNS = 400;
sim.configure(N, N); sim.seed(9);
let sum = 0;
for (let k = 0; k < RUNS; k++) {
  const g = sim.grid(); g.fill(E); g[16 * N + 16] = A;
  const t0 = sim.time(); sim.runUntil(t0 + T);
  const i = [...sim.grid()].indexOf(A), x = i % N, y = Math.floor(i / N);
  sum += (x - 16) ** 2 + (y - 16) ** 2;
}
const msd = sum / RUNS, se = Math.sqrt(2 * (4 * T) ** 2 / RUNS);      // (r^2 of a walk: variance about 2 mean^2)
assert.ok(Math.abs(msd - 4 * T) < 4 * se, `mean squared displacement ${msd.toFixed(2)} against ${4 * T}`);

// capture: rows of b _ b, far apart; every a made took two b's
sim.configure(N, N); sim.seed(4);
const g = sim.grid(); g.fill(E); let pairs = 0;
for (let y = 2; y < N; y += 5) for (let x = 2; x < N - 3; x += 6) { g[y * N + x] = B; g[y * N + x + 2] = B; pairs++; }
sim.runUntil(sim.time() + 10);
const cells = [...sim.grid()], nb = cells.filter(c => c === B).length, na = cells.filter(c => c === A).length;
assert.equal(2 * pairs - nb, 2 * na, `two b's lost for each a made (${na} a's, ${nb} b's left of ${2 * pairs})`);
assert.ok(na > pairs * 0.9, `nearly every pair captured by t = 10 (${na} of ${pairs})`);
console.log(`hood: mean squared displacement ${msd.toFixed(2)} at t = ${T} (expected ${4 * T}); ${na} of ${pairs} b pairs captured, two b's for each a`);
