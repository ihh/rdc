// Cell layouts (lib/rd_type.pl, "Layout"): one model compiled under two
// layouts (--layout=packed, the default, and --layout=aligned) must behave
// the same. The two cell types have the same alternatives and fields at
// different bits, so a state of one is carried to the other field by field
// (transcode); for every pair of states (with r/6, every direction too;
// with --per-alt=N, N states drawn from each top-level alternative), the
// outcome lists of the two modules' enumerate, as (C, D, rate) with C and
// D carried over, sorted, are equal, and so are the direct kernel's pair
// totals. The modules' words per cell, tables and certificates are printed.
//   node tests/test_layout.mjs OUT_A OUT_B [--per-alt=N]
import fs from 'node:fs';
import assert from 'node:assert/strict';
import { instantiate, typeCodes, randomState, decode } from '../runtime/rd_runtime.mjs';

const args = process.argv.slice(2);
const [aDir, bDir] = args.filter(a => !a.startsWith('--'));
const sampleArg = args.find(a => a.startsWith('--per-alt='));
const PER_ALT = sampleArg ? +sampleArg.slice(10) : 0;

const load = async d => {
  const meta = JSON.parse(fs.readFileSync(`${d}/model.json`));
  const sim = await instantiate(fs.readFileSync(`${d}/model.wasm`), meta);
  sim.configure(8, 8);
  return sim;
};
const A = await load(aDir), B = await load(bDir);
const ctA = A.meta.cell_type, ctB = B.meta.cell_type;

// a code of type ta as a code of type tb: the same alternative and the
// same field values, each at its place in tb
export function transcode(ta, tb, code) {
  const tag = code & ((1n << BigInt(ta.tag_width)) - 1n), i = Number(tag);
  const fa = ta.alts[i].fields, fb = tb.alts[i].fields;
  let out = tag;
  fa.forEach((f, k) => {
    const g = fb[k], wa = BigInt(f.sub ? f.sub.width : f.width);
    const v = (code >> BigInt(ta.tag_width + f.offset)) & ((1n << wa) - 1n);
    out |= (f.sub ? transcode(f.sub, g.sub, v) : v) << BigInt(tb.tag_width + g.offset);
  });
  return out;
}
const DIRBITS = 7n << 61n;
const carry = c => transcode(ctA, ctB, c & ~DIRBITS) | (c & DIRBITS);

let z = 12345; const rnd = () => ((z = (Math.imul(z, 1664525) + 1013904223) >>> 0) / 4294967296);
let states;
if (PER_ALT) {
  // N random states of each alternative, its fields drawn uniformly (and
  // its smallest code)
  const ofAlt = i => {
    let code = BigInt(i);
    for (const f of ctA.alts[i].fields)
      code |= (f.sub ? randomState(f.sub, rnd) : BigInt(Math.floor(rnd() * f.tuples.length))) << BigInt(ctA.tag_width + f.offset);
    return code;
  };
  states = ctA.alts.flatMap((_, i) => [BigInt(i), ...Array.from({ length: PER_ALT }, () => ofAlt(i))]);
  states = [...new Set(states)];
} else states = [...typeCodes(ctA)];

const dirs = A.meta.directional ? [...Array(A.meta.world.degree).keys()] : [null];
const key = o => `${o[0]},${o[1]},${o[2]}`;
const sorted = os => os.filter(o => o[2] !== 0).sort((x, y) => key(x) < key(y) ? -1 : key(x) > key(y) ? 1 : 0);

let pairs = 0, live = 0, outs = 0, totals = 0;
for (const a of states) for (const b0 of states) for (const d of dirs) {
  const b = d === null ? b0 : b0 | (BigInt(d) << 61n);
  const oa = sorted(A.outcomes(a, b).map(([c, e, r]) => [transcode(ctA, ctB, c), transcode(ctA, ctB, e), r]));
  const ob = sorted(B.outcomes(carry(a), carry(b)));
  pairs++; if (oa.length) live++; outs += oa.length;
  const same = oa.length === ob.length && oa.every((o, i) => o[0] === ob[i][0] && o[1] === ob[i][1] && Math.abs(o[2] - ob[i][2]) <= 1e-12 * Math.max(1, o[2]));
  assert.ok(same, `${A.meta.source}: ${decode(ctA, a)} + ${decode(ctA, b0)}${d === null ? '' : ` (direction ${d})`}: ` +
                  `${JSON.stringify(oa.map(o => o.map(String)))} against ${JSON.stringify(ob.map(o => o.map(String)))}`);
  if (A.x.pair_total && B.x.pair_total) {
    const pa = A.pairTotal(a, b), pb = B.pairTotal(carry(a), carry(b));
    assert.ok(Math.abs(pa - pb) <= 1e-12 * Math.max(1, pa), `${A.meta.source}: pair_total ${pa} against ${pb}`);
    totals++;
  }
}
assert.ok(live > 0, 'some pair has outcomes');
const c = m => m.certificate.total_worst_case_per_attempt, w = m => m.cell_words || 1;
console.log(`layouts (${A.meta.source}): ${states.length} states, ${pairs} pairs${dirs[0] === null ? '' : ' and directions'}, ` +
            `${live} with outcomes (${outs} outcomes), the same under both` + (totals ? `, pair totals equal (${totals})` : '') + `; ` +
            `${ctA.width} bits in ${w(A.meta)} word(s) against ${ctB.width} in ${w(B.meta)}, table bytes ${A.meta.table_bytes} against ${B.meta.table_bytes}, ` +
            `worst case ${c(A.meta)} against ${c(B.meta)} instructions per attempt`);
