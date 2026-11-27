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
const out = fs.mkdtempSync(path.join(os.tmpdir(), 'rdc-rna-'));
const t0 = performance.now();
const r = spawnSync('swipl', ['rdc.pl', '--', 'models/test/rna.pl', out], { cwd: root, encoding: 'utf8' });
assert.equal(r.status, 0, r.stderr || r.stdout);
const compileS = (performance.now() - t0) / 1000;
const meta = JSON.parse(fs.readFileSync(`${out}/model.json`));
const sim = await instantiate(fs.readFileSync(`${out}/model.wasm`), meta);
fs.rmSync(out, { recursive: true });

const N = 32, offs = meta.world.neighbours, K = offs.length;
const dirOf = (dx, dy) => offs.findIndex(([x, y]) => x === dx && y === dy);
const opp = d => dirOf(-offs[d][0], -offs[d][1]);
const nbr = (i, d) => ((Math.floor(i / N) + offs[d][1] + N) % N) * N + ((i % N) + offs[d][0] + N) % N;
const cache = new Map();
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
const code = t => { for (let c = 0n; c < 1n << BigInt(meta.state_bits); c++) { try { if (decode(meta.cell_type, c) === t) return c; } catch {} } throw new Error(t); };

const seq = 'ggggaaaacccc', L = seq.length;
sim.configure(N, N); sim.seed(3);
const g = sim.grid(); g.fill(code('empty'));
const east = dirOf(1, 0), west = dirOf(-1, 0), y0 = 16, x0 = 10;
for (let i = 0; i < L; i++) g[y0 * N + x0 + i] = code(`s(${seq[i]},${i ? west : 'null'},${i < L - 1 ? east : 'null'})`);

let sweepsWithPairs = 0, maxPairs = 0, formed = 0, broken = 0, prevPairs = 0;
const SWEEPS = 3000;
for (let s = 0; s < SWEEPS; s++) {
  sim.run(N * N);
  const cells = [...sim.grid()];
  let nBases = 0, pairs = 0, head = null;
  for (let i = 0; i < N * N; i++) {
    const bs = parse(cells[i]);
    nBases += bs.length;
    if (bs.length === 2) {
      pairs++;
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
      if (b.in === null) { assert.equal(head, null, `sweep ${s}: two 5' ends`); head = [i, b]; }
    }
  }
  assert.equal(nBases, L, `sweep ${s}: ${nBases} bases`);
  // read the sequence from the 5' end
  let [i, b] = head, read = b.base;
  for (let n = 1; n < L; n++) {
    const j = nbr(i, b.out), nb = parse(cells[j]).find(q => q.in === opp(b.out));
    i = j; b = nb; read += b.base;
  }
  assert.equal(b.out, null, `sweep ${s}: the strand ends at its 3' end`);
  assert.equal(read, seq, `sweep ${s}: the strand reads ${read}`);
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
