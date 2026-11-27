// Directed bonds (lib/rd_bond.pl, carry/2 in lib/rd_load.pl): polymers as
// doubly linked lists (models/test/chain.pl). A chain of monomers is laid
// out straight and left to wander; after every slice of attempts it must
// still be one doubly linked list: every port that points somewhere points
// at a monomer whose matching port points back, and following the out
// ports from the head (no in) visits every monomer once and ends at the
// tail (no out). On the Moore world it wanders; on the von Neumann world it
// cannot move at all, since every single step would stretch a bond.
//   node tests/test_bonds.mjs
import fs from 'node:fs'; import os from 'node:os'; import path from 'node:path';
import { spawnSync } from 'node:child_process';
import assert from 'node:assert/strict';
import { instantiate, decode } from '../runtime/rd_runtime.mjs';

const root = path.resolve(path.dirname(new URL(import.meta.url).pathname), '..');

async function build(world) {
  const out = fs.mkdtempSync(path.join(os.tmpdir(), 'rdc-bonds-'));
  const r = spawnSync('swipl', ['rdc.pl', '--', 'models/test/chain.pl', out, `--world=${world}`], { cwd: root, encoding: 'utf8' });
  assert.equal(r.status, 0, r.stderr || r.stdout);
  const meta = JSON.parse(fs.readFileSync(`${out}/model.json`));
  const sim = await instantiate(fs.readFileSync(`${out}/model.wasm`), meta);
  fs.rmSync(out, { recursive: true });
  return { sim, meta };
}

// the states by name, and each state's ports
function states(meta) {
  const byName = new Map(), ports = new Map();
  for (let c = 0n; c < 1n << BigInt(meta.state_bits); c++) {
    let t; try { t = decode(meta.cell_type, c); } catch { continue; }
    byName.set(t, c);
    const m = /^m\((\w+),(\w+)\)$/.exec(t);
    ports.set(c, m ? { in: m[1] === 'null' ? null : +m[1], out: m[2] === 'null' ? null : +m[2] } : null);
  }
  return { byName, ports };
}

async function run(world, mobile, N = 24, L = 8, slices = 400) {
  const { sim, meta } = await build(world);
  const offs = meta.world.neighbours.map(o => Array.isArray(o) ? o : [o.dx ?? o[0], o.dy ?? o[1]]);
  const K = offs.length, dirOf = (dx, dy) => offs.findIndex(([x, y]) => x === dx && y === dy);
  const east = dirOf(1, 0), west = dirOf(-1, 0), opp = d => dirOf(-offs[d][0], -offs[d][1]);
  const { byName, ports } = states(meta);
  sim.configure(N, N); sim.seed(7);
  const g = sim.grid(); g.fill(byName.get('empty'));
  const y0 = 10, x0 = 8;
  for (let i = 0; i < L; i++)
    g[y0 * N + x0 + i] = byName.get(`m(${i ? west : 'null'},${i < L - 1 ? east : 'null'})`);
  const nbr = (i, d) => ((Math.floor(i / N) + offs[d][1] + N) % N) * N + ((i % N) + offs[d][0] + N) % N;
  const start = [...g].map((c, i) => ports.get(c) ? i : -1).filter(i => i >= 0).join(',');
  let moved = false;
  for (let s = 0; s < slices; s++) {
    sim.run(N * N);
    const cells = [...sim.grid()], mono = cells.map((c, i) => ports.get(c) ? i : -1).filter(i => i >= 0);
    assert.equal(mono.length, L, `${world}, slice ${s}: ${mono.length} monomers`);
    for (const i of mono) {
      const p = ports.get(cells[i]);
      for (const [end, back] of [['out', 'in'], ['in', 'out']]) {
        if (p[end] === null) continue;
        const j = nbr(i, p[end]), q = ports.get(cells[j]);
        assert.ok(q && q[back] === opp(p[end]), `${world}, slice ${s}: the ${end} port of ${i} points at ${j}, which does not point back`);
      }
    }
    const heads = mono.filter(i => ports.get(cells[i]).in === null);
    assert.equal(heads.length, 1, `${world}, slice ${s}: one head`);
    let i = heads[0], n = 1;
    while (ports.get(cells[i]).out !== null && n <= L) { i = nbr(i, ports.get(cells[i]).out); n++; }
    assert.equal(n, L, `${world}, slice ${s}: the chain from the head has ${n} monomers`);
    if (mono.join(',') !== start) moved = true;
  }
  // (on the von Neumann world no monomer can move alone: a step changes its
  // parity, so a bonded partner would end two cells away; lattice polymers
  // move by diagonal steps, which the Moore world has)
  assert.equal(moved, mobile, `${world}: the chain ${mobile ? 'moved' : 'stayed put'}`);
  const span = (() => {
    const cells = [...sim.grid()], mono = cells.map((c, i) => ports.get(c) ? i : -1).filter(i => i >= 0);
    return mono.map(i => `${i % N},${Math.floor(i / N)}`).join(' ');
  })();
  console.log(`bonds (${world}): a chain of ${L} stayed one doubly linked list over ${slices} sweeps; it ends at ${span}`);
}

await run('vn', false);
await run('moore', true);
console.log('bonds: all checks passed');
