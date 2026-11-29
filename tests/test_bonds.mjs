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

async function build(world, model = 'models/test/chain.pl') {
  const out = fs.mkdtempSync(path.join(os.tmpdir(), 'rdc-bonds-'));
  const r = spawnSync('swipl', ['rdc.pl', '--', model, out, ...(world ? [`--world=${world}`] : [])], { cwd: root, encoding: 'utf8' });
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
    if (!byName.has(t)) byName.set(t, c);       // (the canonical code: the first; others decode alike)
    const m = /^[mw]\((\w+),(\w+)\)$/.exec(t);
    ports.set(c, m ? { in: m[1] === 'null' ? null : +m[1], out: m[2] === 'null' ? null : +m[2] } : null);
  }
  return { byName, ports };
}

async function run(world, mobile, kernel = null, N = 24, L = 8, slices = 400, model = undefined) {
  const { sim, meta } = await build(world, model);
  const offs = meta.world.neighbours.map(o => Array.isArray(o) ? o : [o.dx ?? o[0], o.dy ?? o[1]]);
  const K = offs.length, dirOf = (dx, dy) => offs.findIndex(([x, y]) => x === dx && y === dy);
  const east = dirOf(1, 0), west = dirOf(-1, 0), opp = d => dirOf(-offs[d][0], -offs[d][1]);
  const { byName, ports } = states(meta);
  sim.configure(N, N); sim.seed(7); if (kernel) sim.setKernel(kernel);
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
  const rate = sim.events / sim.time();
  console.log(`bonds (${world}${kernel ? `, ${kernel} kernel` : ''}${model ? `, ${path.basename(model)}` : ''}): a chain of ${L} stayed one doubly linked list over ${slices} slices; it ends at ${span}`
    + (kernel ? `; ${sim.events.toLocaleString()} events in ${sim.time().toFixed(0)} time units (${rate.toFixed(2)} per unit)` : ''));
  return { rate, events: sim.events };
}

await run('vn', false);
await run('moore', true);

// Every kernel keeps the chain whole: a partner fix-up lists the sites it
// writes and the event-driven kernels (clocked, sum tree, direct) refresh
// them after the event; the direct kernel's pair totals count only the
// moves that keep every bond. The kernels agree on the event rate (an
// event changes the grid; a move that would stretch a bond is not one).
{
  const rates = {};
  for (const k of ['uniformized', 'clocked', 'sum', 'direct']) rates[k] = await run('moore', true, k, 24, 8, k === 'uniformized' ? 4000 : 400);
  const ref = rates.clocked;
  for (const k of ['uniformized', 'sum', 'direct']) {
    const sd = ref.rate * Math.sqrt(1 / ref.events + 1 / rates[k].events);
    assert.ok(Math.abs(rates[k].rate - ref.rate) < 5 * sd + 0.02 * ref.rate, `the ${k} kernel's event rate ${rates[k].rate.toFixed(3)} against the clocked kernel's ${ref.rate.toFixed(3)}`);
  }
}

// Bonds on declared clocks (models/test/chain_clocked.pl): each monomer
// waits a delay after it moves, then attempts like the Markov chain's
// thinning, so a refused fix-up is a null event and the chain stays whole.
{
  const r = await run('moore', true, null, 24, 8, 400, 'models/test/chain_clocked.pl');
  assert.ok(r.events > 0, 'the clocked chain moved');
}

// A broken bond heals (lib/rd_load.pl carry_end): a monomer in the middle of
// a chain is erased, leaving its two partners pointing at an empty cell. A
// dangling port is no bond: when a partner next moves, carry finds no port
// pointing back and resets its own port to null. Until then the partner
// moves as if still bonded (the stretch test reads only the pair). Under
// every kernel, both ports are reset and the chain is two chains, each a
// doubly linked list.
for (const kernel of ['uniformized', 'clocked', 'direct']) {
  const { sim, meta } = await build('moore');
  const N = 24, L = 8, offs = meta.world.neighbours, dirOf = (dx, dy) => offs.findIndex(([x, y]) => x === dx && y === dy);
  const opp = d => dirOf(-offs[d][0], -offs[d][1]);
  const { byName, ports } = states(meta);
  sim.configure(N, N); sim.seed(13); sim.setKernel(kernel);
  const g = sim.grid(); g.fill(byName.get('empty'));
  for (let i = 0; i < L; i++) g[10 * N + 8 + i] = byName.get(`m(${i ? dirOf(-1, 0) : 'null'},${i < L - 1 ? dirOf(1, 0) : 'null'})`);
  g[10 * N + 11] = byName.get('empty');
  sim.initClocks();
  const nbr = (i, d) => ((Math.floor(i / N) + offs[d][1] + N) % N) * N + ((i % N) + offs[d][0] + N) % N;
  const dangling = cells => {
    let n = 0;
    for (let i = 0; i < N * N; i++) {
      const p = ports.get(cells[i]); if (!p) continue;
      for (const [end, back] of [['out', 'in'], ['in', 'out']])
        if (p[end] !== null && ports.get(cells[nbr(i, p[end])])?.[back] !== opp(p[end])) n++;
    }
    return n;
  };
  assert.equal(dangling([...sim.grid()]), 2, 'two dangling ports after the erasure');
  let healed = -1;
  for (let s = 0; s < 400 && healed < 0; s++) { sim.run(N * N); if (dangling([...sim.grid()]) === 0) healed = s; }
  assert.ok(healed >= 0, `${kernel}: the dangling ports were reset`);
  const cells = [...sim.grid()], mono = cells.map((c, i) => ports.get(c) ? i : -1).filter(i => i >= 0);
  assert.equal(mono.length, L - 1, `${kernel}: ${mono.length} monomers`);
  const heads = mono.filter(i => ports.get(cells[i]).in === null);
  assert.equal(heads.length, 2, `${kernel}: two chains`);
  console.log(`bonds (${kernel} kernel): a chain of ${L} with its fourth monomer erased healed into two chains by slice ${healed}: both dangling ports reset to null`);
}

// Monomers that decay by a site reaction (models/test/decay_chain.pl): the
// site reaction cannot reach the partners, which are left pointing at an
// empty cell. Each such port is reset within a few sweeps, by the partner's
// next move (or the partner decays too), under the kernels that run site
// reactions.
for (const kernel of ['uniformized', 'direct']) {
  const { sim, meta } = await build('moore', 'models/test/decay_chain.pl');
  const N = 32, L = 20, offs = meta.world.neighbours, dirOf = (dx, dy) => offs.findIndex(([x, y]) => x === dx && y === dy);
  const opp = d => dirOf(-offs[d][0], -offs[d][1]);
  const { byName, ports } = states(meta);
  sim.configure(N, N); sim.seed(21); sim.setKernel(kernel);
  const g = sim.grid(); g.fill(byName.get('empty'));
  for (let i = 0; i < L; i++) g[16 * N + 6 + i] = byName.get(`m(${i ? dirOf(-1, 0) : 'null'},${i < L - 1 ? dirOf(1, 0) : 'null'})`);
  sim.initClocks();
  const nbr = (i, d) => ((Math.floor(i / N) + offs[d][1] + N) % N) * N + ((i % N) + offs[d][0] + N) % N;
  // dangling ports, by the monomer's identity along the chain: the cell is
  // not stable (it moves), so a port is followed by count only
  const dangling = cells => {
    let n = 0;
    for (let i = 0; i < N * N; i++) {
      const p = ports.get(cells[i]); if (!p) continue;
      for (const [end, back] of [['out', 'in'], ['in', 'out']])
        if (p[end] !== null && ports.get(cells[nbr(i, p[end])])?.[back] !== opp(p[end])) n++;
    }
    return n;
  };
  // (slices of 1/8 time unit; a spell is a stretch of slices with some port
  // dangling, so overlapping decays join into one)
  let seen = 0, longest = 0, run = 0, decayed = 0;
  for (let s = 1; s <= 400; s++) {
    sim.runUntil(s / 8);
    const cells = [...sim.grid()], d = dangling(cells);
    if (d) { seen++; run++; longest = Math.max(longest, run); } else run = 0;
    decayed = L - cells.filter(c => ports.get(c)).length;
  }
  assert.ok(decayed > 3 && decayed < L, `${kernel}: ${decayed} of ${L} monomers decayed`);
  assert.ok(seen > 0, `${kernel}: decay left dangling ports`);
  assert.ok(longest / 8 < 20, `${kernel}: a spell of dangling ports lasted ${longest / 8} time units`);
  assert.ok(dangling([...sim.grid()]) <= 2, `${kernel}: few dangling ports at the end`);
  console.log(`bonds (${kernel} kernel, site decay): ${decayed} of ${L} monomers decayed; over 50 time units; some port dangled in ${seen} of 400 slices of 1/8, the longest spell ${longest / 8} time units`);
}

// Monomers that decay politely (models/test/decay_release.pl): a site
// reaction that removes a monomer and releases its bonds sets its partners'
// ports to null in the same event, so no port ever dangles, under the
// kernels that run site reactions (the site attempt runs the fix-ups).
for (const kernel of ['uniformized', 'direct']) {
  const { sim, meta } = await build('moore', 'models/test/decay_release.pl');
  const N = 32, L = 20, offs = meta.world.neighbours, dirOf = (dx, dy) => offs.findIndex(([x, y]) => x === dx && y === dy);
  const opp = d => dirOf(-offs[d][0], -offs[d][1]);
  const { byName, ports } = states(meta);
  sim.configure(N, N); sim.seed(23); sim.setKernel(kernel);
  const g = sim.grid(); g.fill(byName.get('empty'));
  for (let i = 0; i < L; i++) g[16 * N + 6 + i] = byName.get(`m(${i ? dirOf(-1, 0) : 'null'},${i < L - 1 ? dirOf(1, 0) : 'null'})`);
  sim.initClocks();
  const nbr = (i, d) => ((Math.floor(i / N) + offs[d][1] + N) % N) * N + ((i % N) + offs[d][0] + N) % N;
  let decayed = 0;
  for (let s = 1; s <= 400; s++) {
    sim.runUntil(s / 8);
    const cells = [...sim.grid()];
    for (let i = 0; i < N * N; i++) {
      const p = ports.get(cells[i]); if (!p) continue;
      for (const [end, back] of [['out', 'in'], ['in', 'out']])
        if (p[end] !== null) assert.equal(ports.get(cells[nbr(i, p[end])])?.[back], opp(p[end]), `${kernel}, slice ${s}: a dangling ${end} port at ${i}`);
    }
    decayed = L - cells.filter(c => ports.get(c)).length;
  }
  const want = L * (1 - Math.exp(-0.02 * 50)), sd = Math.sqrt(L * Math.exp(-1) * (1 - Math.exp(-1)));
  assert.ok(Math.abs(decayed - want) < 4 * sd, `${kernel}: ${decayed} of ${L} decayed (${want.toFixed(1)} expected)`);
  console.log(`bonds (${kernel} kernel, polite decay): ${decayed} of ${L} monomers decayed in 50 time units (${want.toFixed(1)} expected); no port dangled in any of 400 slices`);
}

// Zappers that remove the monomer beside them in a pair reaction,
// releasing its bonds (models/test/pair_release.pl, release(neighbor)): the
// partners' ports go null in the same event, under every kernel.
for (const kernel of ['uniformized', 'clocked', 'direct']) {
  const { sim, meta } = await build('moore', 'models/test/pair_release.pl');
  const N = 32, L = 20, offs = meta.world.neighbours, dirOf = (dx, dy) => offs.findIndex(([x, y]) => x === dx && y === dy);
  const opp = d => dirOf(-offs[d][0], -offs[d][1]);
  const { byName, ports } = states(meta);
  sim.configure(N, N); sim.seed(31); sim.setKernel(kernel);
  const g = sim.grid(); g.fill(byName.get('empty'));
  for (let i = 0; i < L; i++) g[16 * N + 6 + i] = byName.get(`m(${i ? dirOf(-1, 0) : 'null'},${i < L - 1 ? dirOf(1, 0) : 'null'})`);
  for (let x = 2; x < N; x += 5) { g[10 * N + x] = byName.get('z'); g[22 * N + x] = byName.get('z'); }
  sim.initClocks();
  const nbr = (i, d) => ((Math.floor(i / N) + offs[d][1] + N) % N) * N + ((i % N) + offs[d][0] + N) % N;
  let left = L;
  for (let s = 1; s <= 200; s++) {
    sim.runUntil(s / 8);
    const cells = [...sim.grid()];
    for (let i = 0; i < N * N; i++) {
      const p = ports.get(cells[i]); if (!p) continue;
      for (const [end, back] of [['out', 'in'], ['in', 'out']])
        if (p[end] !== null) assert.equal(ports.get(cells[nbr(i, p[end])])?.[back], opp(p[end]), `${kernel}, slice ${s}: a dangling ${end} port at ${i}`);
    }
    left = cells.filter(c => ports.get(c)).length;
  }
  assert.ok(left < L, `${kernel}: zappers removed monomers (${left} of ${L} left)`);
  console.log(`bonds (${kernel} kernel, pair release): zappers removed ${L - left} of ${L} monomers; no port dangled in any of 200 slices`);
}

// Monomers that die when crowded, letting go of their bonds
// (models/test/crowded_release.pl): one site reaction both counts the
// neighboring monomers (tally/2) and releases (release/1). A chain folded
// into a dense block sheds monomers, and no port ever dangles.
for (const kernel of ['uniformized', 'direct']) {
  const { sim, meta } = await build('moore', 'models/test/crowded_release.pl');
  const N = 32, offs = meta.world.neighbours, dirOf = (dx, dy) => offs.findIndex(([x, y]) => x === dx && y === dy);
  const opp = d => dirOf(-offs[d][0], -offs[d][1]);
  const { byName, ports } = states(meta);
  sim.configure(N, N); sim.seed(29); sim.setKernel(kernel);
  const g = sim.grid(); g.fill(byName.get('empty'));
  // a serpentine through a 6 by 6 block: row by row, alternating direction
  const path = []; for (let r = 0; r < 6; r++) for (let c = 0; c < 6; c++) path.push([13 + (r % 2 ? 5 - c : c), 13 + r]);
  path.forEach(([x, y], i) => {
    const dirTo = j => j < 0 || j >= path.length ? 'null' : dirOf(path[j][0] - x, path[j][1] - y);
    g[y * N + x] = byName.get(`m(${dirTo(i - 1)},${dirTo(i + 1)})`);
  });
  sim.initClocks();
  const nbr = (i, d) => ((Math.floor(i / N) + offs[d][1] + N) % N) * N + ((i % N) + offs[d][0] + N) % N;
  for (let s = 1; s <= 200; s++) {
    sim.runUntil(s / 16);
    const cells = [...sim.grid()];
    for (let i = 0; i < N * N; i++) {
      const p = ports.get(cells[i]); if (!p) continue;
      for (const [end, back] of [['out', 'in'], ['in', 'out']])
        if (p[end] !== null) assert.equal(ports.get(cells[nbr(i, p[end])])?.[back], opp(p[end]), `${kernel}, slice ${s}: a dangling ${end} port at ${i}`);
    }
  }
  const left = [...sim.grid()].filter(c => ports.get(c)).length;
  assert.ok(left < path.length, `${kernel}: crowded monomers died (${left} of ${path.length} left)`);
  console.log(`bonds (${kernel} kernel, crowded release): a chain folded into a 6 by 6 block shed ${path.length - left} of ${path.length} monomers in 12.5 time units; no port dangled`);
}

// A clause that can never happen is rejected, named (lib/rd_bond.pl
// live_report): on the von Neumann world every step stretches a bond, and
// this cell/1 allows no monomer without one.
{
  const out = fs.mkdtempSync(path.join(os.tmpdir(), 'rdc-bonds-'));
  const r = spawnSync('swipl', ['rdc.pl', '--', 'models/test/reject_bond_never.pl', out], { cwd: root, encoding: 'utf8' });
  fs.rmSync(out, { recursive: true });
  assert.notEqual(r.status, 0, 'the clause that can never happen is rejected');
  assert.match(r.stderr + r.stdout, /clause_never_happens[\s\S]*clause\(2,13,/, r.stderr + r.stdout);
  console.log('bonds: a clause that can never happen (every step stretches a bond) is rejected, with its line');
}

// A flexible wall (models/test/membrane.pl): a closed ring of 16 wall
// monomers whose ports hold only orthogonal directions, on the Moore world,
// around a particle that steps only orthogonally. After every sweep the
// ring is still one closed doubly linked loop, every bond is orthogonal,
// and the particle is still inside: the cells it can reach by orthogonal
// steps through the empty cells are few (the outside is the rest of the
// board).
{
  const N = 24, { sim, meta } = await build(null, 'models/test/membrane.pl');
  const offs = meta.world.neighbours, dirOf = (dx, dy) => offs.findIndex(([x, y]) => x === dx && y === dy);
  const { byName, ports } = states(meta), P = byName.get('p'), Empty = byName.get('empty');
  const isP = c => !ports.get(c) && decode(meta.cell_type, c) === 'p';
  const ring = [];
  for (let x = 10; x <= 14; x++) ring.push([x, 10]);
  for (let y = 11; y <= 14; y++) ring.push([14, y]);
  for (let x = 13; x >= 10; x--) ring.push([x, 14]);
  for (let y = 13; y >= 11; y--) ring.push([10, y]);
  sim.configure(N, N); sim.seed(11);
  const g = sim.grid(); g.fill(Empty); g[12 * N + 12] = P;
  ring.forEach(([x, y], i) => {
    const [px, py] = ring[(i + ring.length - 1) % ring.length], [nx, ny] = ring[(i + 1) % ring.length];
    g[y * N + x] = byName.get(`w(${dirOf(px - x, py - y)},${dirOf(nx - x, ny - y)})`);
  });
  const nbr = (i, d) => ((Math.floor(i / N) + offs[d][1] + N) % N) * N + ((i % N) + offs[d][0] + N) % N;
  const orth = d => offs[d][0] * offs[d][1] === 0;
  const startWall = [...g].map((c, i) => ports.get(c) ? i : -1).filter(i => i >= 0).join(','), startP = 12 * N + 12;
  let wallMoved = false, pMoved = false, maxInside = 0;
  for (let s = 0; s < 400; s++) {
    sim.run(N * N);
    const cells = [...sim.grid()], wall = cells.map((c, i) => ports.get(c) ? i : -1).filter(i => i >= 0);
    assert.equal(wall.length, 16, `membrane, sweep ${s}: 16 wall monomers`);
    for (const i of wall) {
      const q = ports.get(cells[i]);
      assert.ok(q.in !== null && q.out !== null && orth(q.in) && orth(q.out), `membrane, sweep ${s}: wall ${i} has two orthogonal bonds`);
      assert.equal(ports.get(cells[nbr(i, q.out)])?.in, dirOf(-offs[q.out][0], -offs[q.out][1]), `membrane, sweep ${s}: wall ${i}'s out bond has its partner`);
    }
    let i = wall[0], n = 0;
    do { i = nbr(i, ports.get(cells[i]).out); n++; } while (i !== wall[0] && n <= 16);
    assert.equal(n, 16, `membrane, sweep ${s}: the ring is one loop of 16`);
    const p = cells.findIndex(isP), seen = new Set([p]), todo = [p];
    assert.ok(p >= 0, `membrane, sweep ${s}: the particle is on the board`);
    while (todo.length) { const c = todo.pop(); for (let d = 0; d < 8; d++) if (orth(d)) { const j = nbr(c, d); if (!seen.has(j) && !ports.get(cells[j])) { seen.add(j); todo.push(j); } } }
    assert.ok(seen.size < 40, `membrane, sweep ${s}: the particle reaches ${seen.size} cells: it got out`);
    maxInside = Math.max(maxInside, seen.size);
    if (wall.join(',') !== startWall) wallMoved = true;
    if (p !== startP) pMoved = true;
  }
  assert.ok(wallMoved && pMoved, 'membrane: the wall flexed and the particle moved');
  console.log(`bonds (membrane): a ring of 16 with orthogonal bonds flexed for 400 sweeps and held its particle (at most ${maxInside} cells inside)`);
}
console.log('bonds: all checks passed');
