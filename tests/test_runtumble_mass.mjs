// Run-and-tumble swimmers with mass (models/runtumble_mass.pl): a heavier
// swimmer moves past a lighter one (A B -> B A when mass(A) > mass(B)). The
// number of swimmers of each mass is conserved. On a board packed solid
// with light swimmers (no empty cell), the light ones cannot move by
// themselves, yet a single heavy swimmer travels through them, and one of
// middle mass travels too (past the light ones only).
//   node tests/test_runtumble_mass.mjs
import fs from 'node:fs'; import os from 'node:os'; import path from 'node:path';
import { spawnSync } from 'node:child_process';
import assert from 'node:assert/strict';
import { instantiate, decode } from '../runtime/rd_runtime.mjs';

const root = path.resolve(path.dirname(new URL(import.meta.url).pathname), '..');
const out = fs.mkdtempSync(path.join(os.tmpdir(), 'rdc-rtm-'));
const r = spawnSync('swipl', ['rdc.pl', '--', 'models/runtumble_mass.pl', out], { cwd: root, encoding: 'utf8' });
assert.equal(r.status, 0, r.stderr || r.stdout);
const meta = JSON.parse(fs.readFileSync(`${out}/model.json`));
const sim = await instantiate(fs.readFileSync(`${out}/model.wasm`), meta);
fs.rmSync(out, { recursive: true });
const names = new Map(), codes = new Map();
for (let c = 0n; c < 1n << BigInt(meta.state_bits); c++) { let t; try { t = decode(meta.cell_type, c); } catch { continue; } names.set(c, t); if (!codes.has(t)) codes.set(t, c); }
const massOf = c => { const m = /^s\((\d),/.exec(names.get(c)); return m ? +m[1] : 0; };

// --- conservation in the ordinary mix
{
  const N = 64; sim.configure(N, N); sim.seed(1);
  const g = sim.grid(); let rng = 9; const rand = () => (rng = (rng * 1103515245 + 12345) % 2147483648) / 2147483648;
  for (let i = 0; i < g.length; i++) g[i] = rand() < 0.4 ? codes.get(`s(${1 + Math.floor(rand() * 3)},${Math.floor(rand() * 4)})`) : codes.get('empty');
  const count = () => { const c = [0, 0, 0, 0]; for (const x of sim.grid()) c[massOf(x)]++; return c.join(','); };
  const c0 = count();
  for (let s = 0; s < 300; s++) { sim.run(N * N); assert.equal(count(), c0, `sweep ${s}: swimmers of each mass conserved`); }
  console.log(`runtumble_mass: 300 sweeps of a 40% mix, swimmers of each mass conserved (empty, 1, 2, 3: ${c0})`);
}

// --- a heavy and a middle swimmer in a solid crowd of light ones
{
  const N = 32; sim.configure(N, N); sim.seed(2);
  const g = sim.grid(); let rng = 4; const rand = () => (rng = (rng * 1103515245 + 12345) % 2147483648) / 2147483648;
  for (let i = 0; i < g.length; i++) g[i] = codes.get(`s(1,${Math.floor(rand() * 4)})`);
  g[5 * N + 5] = codes.get('s(3,0)'); g[20 * N + 20] = codes.get('s(2,0)');
  const where = m => [...sim.grid()].findIndex(c => massOf(c) === m);
  let at3 = where(3), at2 = where(2), steps3 = 0, steps2 = 0;
  for (let s = 0; s < 400; s++) {
    sim.run(64);
    const cur = [...sim.grid()], n3 = where(3), n2 = where(2);
    if (n3 !== at3) steps3++; if (n2 !== at2) steps2++;
    assert.ok(!cur.some(c => massOf(c) === 0), `slice ${s}: the board stays full (no empty cell for a light swimmer to move into)`);
    at3 = n3; at2 = n2;
  }
  assert.ok(steps3 > 50 && steps2 > 50, `the heavy and middle swimmers travel through the crowd (${steps3} and ${steps2} slices with a move)`);
  console.log(`runtumble_mass: in a solid crowd of light swimmers, the mass-3 swimmer moved in ${steps3} of 400 slices and the mass-2 in ${steps2}; the board stayed full, so light swimmers moved only when passed`);
}
