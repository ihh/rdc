// Polymer systems built from ports and carry/2 (spec/polymer-proposal.md,
// "Planned systems"), each on the Moore world, each checked after every
// sweep that every bond is mutual (an out port points at a cell whose in
// port points back, and the other way round):
//   assemble.pl  monomers bond and unbond at low rates: chains form
//   ends.pl      a polymer grows and shrinks at both ends: still one chain
//   indel.pl     internal insertions and deletions: the ends never change
//   diamond.pl   a builder lays a closed loop of four around one cell
//   node tests/test_polymers.mjs
import fs from 'node:fs'; import os from 'node:os'; import path from 'node:path';
import { spawnSync } from 'node:child_process';
import assert from 'node:assert/strict';
import { instantiate, decode } from '../runtime/rd_runtime.mjs';

const root = path.resolve(path.dirname(new URL(import.meta.url).pathname), '..');
const N = 24;
async function build(model) {
  const out = fs.mkdtempSync(path.join(os.tmpdir(), 'rdc-poly-'));
  const r = spawnSync('swipl', ['rdc.pl', '--', `models/test/${model}.pl`, out], { cwd: root, encoding: 'utf8' });
  assert.equal(r.status, 0, r.stderr || r.stdout);
  const meta = JSON.parse(fs.readFileSync(`${out}/model.json`));
  const sim = await instantiate(fs.readFileSync(`${out}/model.wasm`), meta);
  fs.rmSync(out, { recursive: true });
  const offs = meta.world.neighbours, dirOf = (dx, dy) => offs.findIndex(([x, y]) => x === dx && y === dy);
  const opp = d => dirOf(-offs[d][0], -offs[d][1]);
  const nbr = (i, d) => ((Math.floor(i / N) + offs[d][1] + N) % N) * N + ((i % N) + offs[d][0] + N) % N;
  const names = new Map(), codes = new Map();
  for (let c = 0n; c < 1n << BigInt(meta.state_bits); c++) {
    let t; try { t = decode(meta.cell_type, c); } catch { continue; }
    names.set(c, t); if (!codes.has(t)) codes.set(t, c);
  }
  const v = x => x === 'null' ? null : +x;
  // a cell's ports: {type, in, out} or null (no monomer)
  const portsCache = new Map();
  const ports = c => {
    if (portsCache.has(c)) return portsCache.get(c);
    const t = names.get(c); let m, p = null;
    if ((m = /^m\((\w+),(\w+)\)$/.exec(t))) p = { type: 'm', in: v(m[1]), out: v(m[2]) };
    else if ((m = /^m\((\w),(\w+),(\w+)\)$/.exec(t))) p = { type: m[1], in: v(m[2]), out: v(m[3]) };
    else if ((m = /^parked\((\w+)\)$/.exec(t))) p = { type: 'parked', in: null, out: v(m[1]) };
    else if ((m = /^b\((\w+),(\w+)\)$/.exec(t))) p = { type: 'builder', in: v(m[2]), out: null };
    portsCache.set(c, p); return p;
  };
  const code = t => { if (!codes.has(t)) throw new Error(t); return codes.get(t); };
  // every bond mutual; the chains, each as its list of cells from its 5' end
  function chains(cells, where) {
    const heads = [];
    for (let i = 0; i < N * N; i++) {
      const p = ports(cells[i]); if (!p) continue;
      if (p.out !== null) assert.equal(ports(cells[nbr(i, p.out)])?.in, opp(p.out), `${where}: the out bond of ${i} has no partner`);
      if (p.in !== null) assert.equal(ports(cells[nbr(i, p.in)])?.out, opp(p.in), `${where}: the in bond of ${i} has no partner`);
      if (p.in === null) heads.push(i);
    }
    return heads.map(h => { const cs = [h]; let i = h, n = 0; while (ports(cells[i]).out !== null && n++ < N * N) { i = nbr(i, ports(cells[i]).out); cs.push(i); } return cs; });
  }
  // the rings: monomers on no chain, each loop of out bonds once
  function rings(cells, cs) {
    const seen = new Set(cs.flat()), out = [];
    for (let i = 0; i < N * N; i++) {
      if (!ports(cells[i]) || seen.has(i)) continue;
      const ring = [i]; seen.add(i);
      for (let j = nbr(i, ports(cells[i]).out); j !== i; j = nbr(j, ports(cells[j]).out)) { ring.push(j); seen.add(j); }
      out.push(ring);
    }
    return out;
  }
  return { meta, sim, offs, dirOf, opp, nbr, ports, code, chains, rings, names };
}

// --- assembly from monomers
{
  const B = await build('assemble'), { sim, code, chains, rings } = B;
  sim.configure(N, N); sim.seed(1);
  const g = sim.grid(); g.fill(code('empty'));
  let rng = 7; const rand = () => (rng = (rng * 1103515245 + 12345) % 2147483648) / 2147483648;
  let nMono = 0; for (let i = 0; i < N * N; i++) if (rand() < 0.25) { g[i] = code('m(null,null)'); nMono++; }
  let longest = 0, bondsSeen = 0, nRings = 0;
  for (let s = 0; s < 600; s++) {
    sim.run(N * N);
    const cells = [...sim.grid()], cs = chains(cells, `assemble, sweep ${s}`), rs = rings(cells, cs);
    assert.equal([...cs, ...rs].reduce((a, c) => a + c.length, 0), nMono, `assemble, sweep ${s}: every monomer is in one chain or ring`);
    longest = Math.max(longest, ...cs.map(c => c.length));
    bondsSeen = Math.max(bondsSeen, nMono - cs.length);
    nRings = Math.max(nRings, rs.length);
  }
  assert.ok(longest >= 4, `assemble: chains formed (the longest ${longest})`);
  console.log(`polymers (assemble): ${nMono} free monomers formed chains of up to ${longest} over 600 sweeps (at most ${bondsSeen} bonds and ${nRings} rings at once), every bond mutual`);
}

// --- growth and shrinkage at the ends
{
  const B = await build('ends'), { sim, code, chains, dirOf } = B;
  sim.configure(N, N); sim.seed(2);
  const g = sim.grid(); g.fill(code('empty'));
  const E = dirOf(1, 0), W = dirOf(-1, 0);
  for (let i = 0; i < 6; i++) g[12 * N + 9 + i] = code(`m(${i ? W : 'null'},${i < 5 ? E : 'null'})`);
  let lo = Infinity, hi = 0;
  for (let s = 0; s < 600; s++) {
    sim.run(N * N);
    const cs = chains([...sim.grid()], `ends, sweep ${s}`);
    assert.equal(cs.length, 1, `ends, sweep ${s}: one chain`);
    lo = Math.min(lo, cs[0].length); hi = Math.max(hi, cs[0].length);
  }
  assert.ok(hi > lo, 'ends: the chain grew and shrank');
  console.log(`polymers (ends): a chain of 6 grew and shrank at both ends, between ${lo} and ${hi} monomers over 600 sweeps, always one chain`);
}

// --- internal insertions and deletions
{
  const B = await build('indel'), { sim, code, chains, dirOf, ports } = B;
  sim.configure(N, N); sim.seed(3);
  const g = sim.grid(); g.fill(code('empty'));
  const E = dirOf(1, 0), W = dirOf(-1, 0);
  for (let i = 0; i < 6; i++) g[12 * N + 9 + i] = code(`m(${i === 0 || i === 5 ? 'e' : 'i'},${i ? W : 'null'},${i < 5 ? E : 'null'})`);
  let lo = Infinity, hi = 0;
  for (let s = 0; s < 600; s++) {
    sim.run(N * N);
    const cells = [...sim.grid()], cs = chains(cells, `indel, sweep ${s}`);
    assert.equal(cs.length, 1, `indel, sweep ${s}: one chain`);
    const c = cs[0], types = c.map(i => ports(cells[i]).type);
    assert.ok(types[0] === 'e' && types[types.length - 1] === 'e' && types.slice(1, -1).every(t => t === 'i'),
      `indel, sweep ${s}: the ends are still the end monomers (${types.join('')})`);
    lo = Math.min(lo, c.length); hi = Math.max(hi, c.length);
  }
  assert.ok(hi > lo, 'indel: monomers were inserted and deleted');
  console.log(`polymers (indel): internal insertions and deletions kept a chain between ${lo} and ${hi} monomers over 600 sweeps, its two ends never changing`);
}

// --- a builder lays the smallest closed loop
{
  const B = await build('diamond'), { sim, code, ports, names, offs } = B;
  sim.configure(N, N); sim.seed(4);
  const g = sim.grid(); g.fill(code('empty'));
  const seed = 12 * N + 12; g[seed] = code('go');
  for (let s = 0; s < 50; s++) sim.run(N * N);
  const cells = [...sim.grid()], mono = cells.map((c, i) => names.get(c).startsWith('m(') ? i : -1).filter(i => i >= 0);
  assert.equal(mono.length, 4, `diamond: four monomers (${mono.length})`);
  assert.ok(!cells.some(c => /^(go|parked|b\()/.test(names.get(c))), 'diamond: no builder or seed left');
  const xy = i => [i % N, Math.floor(i / N)];
  assert.deepEqual(mono.map(xy).sort().map(String), [[11, 11], [12, 10], [12, 12], [13, 11]].map(String).sort(), 'diamond: around the cell north of the seed');
  // a closed loop: following the out ports from any monomer returns in four steps
  let i = mono[0];
  for (let k = 0; k < 4; k++) { const p = ports(cells[i]); i = ((Math.floor(i / N) + offs[p.out][1] + N) % N) * N + ((i % N) + offs[p.out][0] + N) % N; }
  assert.equal(i, mono[0], 'diamond: the loop closes');
  assert.equal(names.get(cells[11 * N + 12]), 'empty', 'diamond: its inside is one empty cell');
  console.log('polymers (diamond): the builder laid a closed loop of four monomers with diagonal bonds around one empty cell, and left');
}
// --- a growth spurt: the tip runs a Markov chain over phases (spurt.pl),
// leaving a monomer whose type is its phase's (a, b, c) at each step, and
// ending with an end monomer. Every polymer must read as a path of the
// chain (each step an allowed transition, the end only after phase 3);
// since each transition needs the same empty neighbour, crowding slows
// the tip without changing the odds, so a phase's run length is geometric
// (mean: the phase's total rate over its rate of leaving) and the chance
// of going back from phase 3 to phase 1 is 0.2 / 0.5.
{
  const B = await build('spurt'), { sim, code, ports, names, nbr } = B;
  const phaseOf = { a: 1, b: 2, c: 3 }, allowed = new Set(['1-1', '1-2', '2-2', '2-3', '3-3', '3-1']);
  const runs = { a: [], b: [], c: [] };
  let back = 0, leave3 = 0, done = 0, stuck = 0, total = 0;
  const M = 40;
  for (let seed = 1; seed <= 60; seed++) {
    sim.configure(M, M); sim.seed(seed);
    const g = sim.grid(); g.fill(code('empty'));
    const start = 20 * M + 20; g[start] = code('g(1,null)');
    let k = 0;
    for (; k < 400; k++) { sim.run(M * M); if (![...sim.grid()].some(c => names.get(c).startsWith('g('))) break; }
    const cells = [...sim.grid()];
    if (cells.some(c => names.get(c).startsWith('g('))) { stuck++; continue; }
    // read the polymer from its start
    const seq = []; let i = start;
    const typeOf = c => /^m\((\w+),/.exec(names.get(c))[1];
    const outOf = c => { const m = /,(\w+)\)$/.exec(names.get(c)); return m[1] === 'null' ? null : +m[1]; };
    for (;;) { seq.push(typeOf(cells[i])); const o = outOf(cells[i]); if (o === null) break; i = ((Math.floor(i / M) + B.offs[o][1] + M) % M) * M + ((i % M) + B.offs[o][0] + M) % M; }
    assert.equal(seq[seq.length - 1], 'end', `spurt ${seed}: it ends with the end monomer`);
    const body = seq.slice(0, -1);
    assert.equal(phaseOf[body[0]], 1, `spurt ${seed}: it starts in phase 1`);
    assert.equal(phaseOf[body[body.length - 1]], 3, `spurt ${seed}: it stops from phase 3`);
    for (let j = 1; j < body.length; j++) {
      const t = `${phaseOf[body[j - 1]]}-${phaseOf[body[j]]}`;
      assert.ok(allowed.has(t), `spurt ${seed}: the step ${t} is not in the chain (${body.join('')})`);
      if (t === '3-1') back++;
      if (t === '3-1' || (j === body.length - 1)) {}
    }
    // runs of one type, and the ways out of phase 3
    for (let j = 0; j < body.length;) { let e = j; while (e < body.length && body[e] === body[j]) e++; runs[body[j]].push(e - j); if (body[j] === 'c') leave3++; j = e; }
    done++; total += body.length;
  }
  const mean = xs => xs.reduce((a, x) => a + x, 0) / xs.length;
  const [ma, mb, mc] = ['a', 'b', 'c'].map(t => mean(runs[t])), fb = back / leave3;
  assert.ok(done >= 50, `spurt: ${done} of 60 polymers finished (${stuck} tips boxed in)`);
  assert.ok(Math.abs(ma - 6) < 1.5 && Math.abs(mb - 3) < 0.9 && Math.abs(mc - 3) < 0.9, `spurt: run lengths ${ma.toFixed(2)}, ${mb.toFixed(2)}, ${mc.toFixed(2)} (expected 6, 3, 3)`);
  assert.ok(Math.abs(fb - 0.4) < 0.15, `spurt: went back from phase 3 ${(100 * fb).toFixed(0)}% of the time (expected 40%)`);
  console.log(`polymers (spurt): ${done} of 60 growth spurts finished (${stuck} boxed in), mean ${(total / done).toFixed(1)} monomers, each a path of the chain; `
    + `mean runs of a, b, c ${ma.toFixed(2)}, ${mb.toFixed(2)}, ${mc.toFixed(2)} (geometric means 6, 3, 3); back from phase 3 to 1 ${(100 * fb).toFixed(0)}% of the time (40%)`);
}
console.log('polymers: all checks passed');
