// RNA folding as a two-tolerant walk (models/test/rna.pl): a strand that
// can fold back on itself (a hairpin) is laid out straight and left to
// wander, pair and unpair. After every sweep: the strand is one backbone,
// read from its 5' end through the bonds (into a paired cell, the base
// whose in port points back) it spells the sequence it started with; every
// cell obeys the single-cell rules (no base points in and out the same way;
// in a pair the two outs differ, as do the two ins); and every bond joins
// kinds that may meet (par with par, anti with anti, single with either).
// Pairs must form and break along the way.
//   node tests/test_rna.mjs
import fs from 'node:fs'; import os from 'node:os'; import path from 'node:path';
import { spawnSync } from 'node:child_process';
import assert from 'node:assert/strict';
import { instantiate, decode } from '../runtime/rd_runtime.mjs';

const root = path.resolve(path.dirname(new URL(import.meta.url).pathname), '..');
async function build(model) {
  const out = fs.mkdtempSync(path.join(os.tmpdir(), 'rdc-rna-'));
  const t0 = performance.now();
  const r = spawnSync('swipl', ['rdc.pl', '--', model, out], { cwd: root, encoding: 'utf8' });
  assert.equal(r.status, 0, r.stderr || r.stdout);
  const compileS = (performance.now() - t0) / 1000;
  const meta = JSON.parse(fs.readFileSync(`${out}/model.json`));
  const sim = await instantiate(fs.readFileSync(`${out}/model.wasm`), meta);
  fs.rmSync(out, { recursive: true });
  return { meta, sim, compileS };
}
let { meta, sim, compileS } = await build('models/test/rna.pl');

const N = 32, offs = meta.world.neighbours, K = offs.length;
const dirOf = (dx, dy) => offs.findIndex(([x, y]) => x === dx && y === dy);
const opp = d => dirOf(-offs[d][0], -offs[d][1]);
const nbr = (i, d) => ((Math.floor(i / N) + offs[d][1] + N) % N) * N + ((i % N) + offs[d][0] + N) % N;
let cache = new Map();
const parse = c => {                     // a cell: [] (empty) or its bases [{base, in, out, kind}]
  if (cache.has(c)) return cache.get(c);
  const t = decode(meta.cell_type, c), v = x => x === 'null' ? null : +x;
  let m, res;
  if (t === 'empty') res = [];
  else if ((m = /^s\((\w),(\w+),(\w+)\)$/.exec(t))) res = [{ base: m[1], in: v(m[2]), out: v(m[3]), kind: 'single' }];
  else if ((m = /^pr\((\w),(\w),(\w+),(\w+),(\w+),(\w+)\)$/.exec(t)))
    res = [{ base: m[1], in: v(m[3]), out: v(m[4]), kind: 'par' }, { base: m[2], in: v(m[5]), out: v(m[6]), kind: 'anti' }];
  else throw new Error('unexpected state ' + t);
  cache.set(c, res); return res;
};
const meet = (a, b) => a === b || a === 'single' || b === 'single';
let code = t => { for (let c = 0n; c < 1n << BigInt(meta.state_bits); c++) { try { if (decode(meta.cell_type, c) === t) return c; } catch {} } throw new Error(t); };

const seq = 'ggggaaaacccc', L = seq.length;
sim.configure(N, N); sim.seed(3);
const g = sim.grid(); g.fill(code('empty'));
const east = dirOf(1, 0), west = dirOf(-1, 0), y0 = 16, x0 = 10;
for (let i = 0; i < L; i++) g[y0 * N + x0 + i] = code(`s(${seq[i]},${i ? west : 'null'},${i < L - 1 ? east : 'null'})`);

// the bases of the board, checked: one entry per strand, its sequence from
// the 5' end (a free monomer is a strand of one); every cell obeys the rules
// and every bond has one partner of a kind that meets it
function strands(cells, s) {
  const heads = [];
  for (let i = 0; i < N * N; i++) {
    const bs = parse(cells[i]);
    if (bs.length === 2) {
      const [p, a] = bs;
      assert.ok(p.out === null || p.out !== a.out, `sweep ${s}: parallel stacking at ${i}`);
      assert.ok(p.in === null || p.in !== a.in, `sweep ${s}: parallel stacking at ${i}`);
    }
    for (const b of bs) {
      assert.ok(b.in === null || b.in !== b.out, `sweep ${s}: a base at ${i} points in and out the same way`);
      if (b.out !== null) {
        const j = nbr(i, b.out), back = parse(cells[j]).filter(q => q.in === opp(b.out));
        assert.equal(back.length, 1, `sweep ${s}: the out bond of a base at ${i} has ${back.length} partners`);
        assert.ok(meet(b.kind, back[0].kind), `sweep ${s}: a ${b.kind} bond meets a ${back[0].kind} one`);
      }
      if (b.in !== null) {
        const j = nbr(i, b.in), back = parse(cells[j]).filter(q => q.out === opp(b.in));
        assert.equal(back.length, 1, `sweep ${s}: the in bond of a base at ${i} has ${back.length} partners`);
      }
      if (b.in === null) heads.push([i, b]);
    }
  }
  // (visited bases by cell and place: cells in one state share parse's objects)
  const seen = new Set(), key = (i, b) => `${i}:${parse(cells[i]).indexOf(b)}`;
  const out = heads.map(([i, b]) => {
    let read = b.base, n = 0; seen.add(key(i, b));
    while (b.out !== null && n++ < N * N) { const j = nbr(i, b.out); b = parse(cells[j]).find(q => q.in === opp(b.out)); i = j; read += b.base; seen.add(key(i, b)); }
    return read;
  });
  // (the bases no head reaches are rings: a ligation can close a strand on
  // itself; each is listed with a leading 'o')
  for (let i0 = 0; i0 < N * N; i0++) for (const b0 of parse(cells[i0])) if (!seen.has(key(i0, b0))) {
    let read = 'o', i = i0, b = b0, n = 0;
    while (!seen.has(key(i, b)) && n++ < N * N) { seen.add(key(i, b)); read += b.base; const j = nbr(i, b.out); b = parse(cells[j]).find(q => q.in === opp(b.out)); i = j; }
    out.push(read);
  }
  return out;
}

let sweepsWithPairs = 0, maxPairs = 0, formed = 0, broken = 0, prevPairs = 0;
const SWEEPS = 3000;
for (let s = 0; s < SWEEPS; s++) {
  sim.run(N * N);
  const cells = [...sim.grid()];
  const pairs = cells.filter(c => parse(c).length === 2).length;
  assert.deepEqual(strands(cells, s), [seq], `sweep ${s}: one strand reading ${seq} from its 5' end`);
  if (pairs) sweepsWithPairs++;
  maxPairs = Math.max(maxPairs, pairs);
  if (pairs > prevPairs) formed += pairs - prevPairs; else broken += prevPairs - pairs;
  prevPairs = pairs;
}
assert.ok(formed > 0 && broken > 0, `pairs formed (${formed}) and broke (${broken})`);
console.log(`rna: compiled in ${compileS.toFixed(1)} s (${meta.states.toLocaleString()} states); a strand of ${L} (${seq}) `
  + `stayed one backbone reading its sequence, obeying the two-tolerant rules, over ${SWEEPS} sweeps; `
  + `pairs on ${(100 * sweepsWithPairs / SWEEPS).toFixed(0)}% of sweeps, at most ${maxPairs} at once, `
  + `${formed} formed and ${broken} broken (counted between sweeps)`);

// --- template-directed replication (models/test/replicate.pl): free
// monomers pair with a template's bases, and neighbouring pairs ligate
// their new bases antiparallel to the template, so copies grow. Every
// ligation is templated (the rule needs the bond opposite), but strands
// template one another in turn, so a copy can extend the template past its
// end (a staggered duplex): the test counts faithful copies (strands whose
// reverse pairs base by base with a segment of the template) and reports
// the longest strand.
{
  ({ meta, sim, compileS } = await build('models/test/replicate.pl'));
  cache = new Map();
  const tpl = 'gacuggca', pr = new Set(['au', 'ua', 'gc', 'cg', 'gu', 'ug']);
  const pairsWith = (x, y) => [...x].every((c, i) => pr.has(c + y[i]));
  const bases = 'acgu', comp = [...bases].flatMap(x => [...bases].filter(y => pr.has(x + y)).map(y => [x, y]));
  const viaCopy = (x, y) => [...x].every((c, i) => comp.some(([p, q]) => p === c && pr.has(q + y[i])));
  const segs = []; for (let i = 0; i < tpl.length; i++) for (let j = i + 2; j <= tpl.length; j++) segs.push(tpl.slice(i, j));
  const rev = t => [...t].reverse().join('');
  const explained = st => segs.some(g => g.length === st.length && (g === st || pairsWith(g, rev(st)) || viaCopy(g, rev(st)) || viaCopy(g, st)));
  code = t => { for (let c = 0n; c < 1n << BigInt(meta.state_bits); c++) { try { if (decode(meta.cell_type, c) === t) return c; } catch {} } throw new Error(t); };
  const empty = code('empty'), free = Object.fromEntries([...bases].map(b => [b, code(`s(${b},null,null)`)]));
  sim.configure(N, N); sim.seed(5);
  const g2 = sim.grid(); g2.fill(empty);
  for (let i = 0; i < tpl.length; i++) g2[10 * N + 12 + i] = code(`s(${tpl[i]},${i ? west : 'null'},${i < tpl.length - 1 ? east : 'null'})`);
  let rng = 12345; const rand = () => (rng = (rng * 1103515245 + 12345) % 2147483648) / 2147483648;
  let nMono = 0;
  for (let i = 0; i < N * N; i++) if (g2[i] === empty && rand() < 0.12) { g2[i] = free[bases[Math.floor(rand() * 4)]]; nMono++; }
  let longest = '', copies = 0, longestAny = '', rings = 0;
  for (let s = 0; s < 4000; s++) {
    sim.run(N * N);
    if (s % 20) continue;
    const all = strands([...sim.grid()], s), sts = all.filter(t => t[0] !== 'o'), rs = all.filter(t => t[0] === 'o').map(t => t.slice(1));
    rings = Math.max(rings, rs.length);
    const long = sts.filter(t => t.length >= 2);
    assert.equal([...sts, ...rs].reduce((a, t) => a + t.length, 0), tpl.length + nMono, `replication, sweep ${s}: every base is still there`);
    const faithful = long.filter(t => t !== tpl && segs.some(g => g.length === t.length && pairsWith(g, rev(t))));
    copies = Math.max(copies, faithful.length);
    for (const t of faithful) if (t.length > longest.length) longest = t;
    for (const t of long) if (t.length > longestAny.length) longestAny = t;
  }
  assert.ok(longest.length >= 2, 'replication: a faithful copy formed');
  console.log(`rna (replication): compiled in ${compileS.toFixed(1)} s; a template ${tpl} among ${nMono} free monomers over 4,000 sweeps: `
    + `faithful copies formed (the longest ${longest}, ${longest.length} bases; at most ${copies} at once); the longest strand ${longestAny}; at most ${rings} rings at once (a ligation can close a strand)`);
}

// --- decay and mutation in 21-bit states (models/test/rna_decay.pl): site
// reactions keyed on the fields they read, the rest copied. A single base
// decays and releases its bonds; an a mutates to a g, keeping its ports.
// After every sweep the bonds are checked as above (none dangles), and every
// strand reads as a piece of the original sequence, with g for some a's.
for (const kernel of ['uniformized', 'direct']) {
  ({ meta, sim, compileS } = await build('models/test/rna_decay.pl'));
  cache = new Map();
  code = t => { for (let c = 0n; c < 1n << BigInt(meta.state_bits); c++) { try { if (decode(meta.cell_type, c) === t) return c; } catch {} } throw new Error(t); };
  sim.configure(N, N); sim.seed(7); sim.setKernel(kernel);
  const g3 = sim.grid(); g3.fill(code('empty'));
  for (let i = 0; i < L; i++) g3[y0 * N + x0 + i] = code(`s(${seq[i]},${i ? west : 'null'},${i < L - 1 ? east : 'null'})`);
  const piece = t => [...Array(L - t.length + 1).keys()].some(o => [...t].every((c, i) => c === seq[o + i] || (seq[o + i] === 'a' && c === 'g')));
  let left = L, mutated = 0, maxStrands = 1;
  const SW = 400;
  for (let s = 0; s < SW; s++) {
    sim.run(N * N);
    const all = strands([...sim.grid()], s);
    for (const t of all) assert.ok(t[0] !== 'o' && piece(t), `rna decay (${kernel}), sweep ${s}: ${t} is a piece of ${seq}`);
    left = all.reduce((a, t) => a + t.length, 0);
    maxStrands = Math.max(maxStrands, all.length);
    // (a strand that is no exact piece of the sequence holds a mutated a)
    mutated = Math.max(mutated, all.filter(t => !seq.includes(t)).length);
  }
  assert.ok(left < L && maxStrands > 1, `rna decay (${kernel}): bases decayed (${L - left}) and the strand broke`);
  assert.ok(mutated > 0, `rna decay (${kernel}): an a mutated to a g on a strand`);
  console.log(`rna (decay, ${kernel}): compiled in ${compileS.toFixed(1)} s (${meta.state_bits}-bit states); over ${SW} sweeps ${L - left} of ${L} bases decayed, `
    + `up to ${maxStrands} strands at once, up to ${mutated} strands with a mutated a, and no bond dangled`);
}
