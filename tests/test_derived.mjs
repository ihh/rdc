// Derived keys (lib/rd_derived.pl): a model compiled with them and without
// (--no-derived) must give the same outcomes for every pair of states.
// For every legal A and B (with r/6, every direction too) the outcome
// lists of the two modules' enumerate, as (C, D, rate) sorted, are equal,
// and so are the direct kernel's pair totals where the module has one.
// The modules' tables, bounds and certificates may differ; they are
// printed. With --per-alt=N, N states drawn from each top-level
// alternative stand for all of them (a large model: every pair of
// alternatives meets).
//   node tests/test_derived.mjs OUT_DERIVED OUT_RAW [--per-alt=N]
import fs from 'node:fs';
import assert from 'node:assert/strict';
import { instantiate, typeCodes, decode } from '../runtime/rd_runtime.mjs';

const args = process.argv.slice(2);
const [dDir, rDir] = args.filter(a => !a.startsWith('--'));
const sampleArg = args.find(a => a.startsWith('--per-alt='));
const PER_ALT = sampleArg ? +sampleArg.slice(10) : 0;
const DIR_SHIFT = 61n;                       // rd_analyze dir_shift/1

const load = async d => {
  const meta = JSON.parse(fs.readFileSync(`${d}/model.json`));
  const sim = await instantiate(fs.readFileSync(`${d}/model.wasm`), meta);
  sim.configure(8, 8);
  return sim;
};
const D = await load(dDir), R = await load(rDir);
const meta = D.meta;
assert.deepEqual(meta.cell_type, R.meta.cell_type, 'the same cell type');

let states = [...typeCodes(meta.cell_type)];
if (PER_ALT) {
  let z = 99; const rnd = () => ((z = (Math.imul(z, 1664525) + 1013904223) >>> 0) / 4294967296);
  const tagMask = (1n << BigInt(meta.cell_type.tag_width)) - 1n, byAlt = new Map();
  for (const s of states) { const t = s & tagMask; if (!byAlt.has(t)) byAlt.set(t, []); byAlt.get(t).push(s); }
  states = [...byAlt.values()].flatMap(ss => ss.length <= PER_ALT ? ss : Array.from({ length: PER_ALT }, () => ss[Math.floor(rnd() * ss.length)]));
}
const dirs = meta.directional ? [...Array(meta.world.degree).keys()] : [null];
const key = o => `${o[0]},${o[1]},${o[2]}`;
const sorted = os => os.filter(o => o[2] !== 0).map(o => [o[0], o[1], o[2]]).sort((x, y) => key(x) < key(y) ? -1 : key(x) > key(y) ? 1 : 0);

let pairs = 0, live = 0, outs = 0, totals = 0;
for (const a of states) for (const b0 of states) for (const d of dirs) {
  const b = d === null ? b0 : b0 | (BigInt(d) << DIR_SHIFT);
  const od = sorted(D.outcomes(a, b)), or = sorted(R.outcomes(a, b));
  pairs++;
  if (od.length) live++;
  outs += od.length;
  const same = od.length === or.length && od.every((o, i) => o[0] === or[i][0] && o[1] === or[i][1] && o[2] === or[i][2]);
  assert.ok(same, `${meta.source}: ${decode(meta.cell_type, a)} + ${decode(meta.cell_type, b0)}${d === null ? '' : ` (direction ${d})`}: ` +
                  `derived ${JSON.stringify(od.map(o => o.map(String)))} raw ${JSON.stringify(or.map(o => o.map(String)))}`);
  if (D.x.pair_total && R.x.pair_total) {
    const pd = D.x.pair_total(BigInt.asIntN(64, a), BigInt.asIntN(64, b)), pr = R.x.pair_total(BigInt.asIntN(64, a), BigInt.asIntN(64, b));
    assert.ok(Math.abs(pd - pr) <= 1e-12 * Math.max(1, pr), `${meta.source}: pair_total ${pd} against ${pr}`);
    totals++;
  }
}
assert.ok(live > 0, 'some pair has outcomes');
const c = m => m.certificate.total_worst_case_per_attempt;
console.log(`derived keys (${meta.source}): ${states.length} states, ${pairs} pairs${dirs[0] === null ? '' : ' and directions'}, ` +
            `${live} with outcomes (${outs} outcomes), the same with and without` + (totals ? `, pair totals equal (${totals})` : '') + `; ` +
            `table bytes ${meta.table_bytes} against ${R.meta.table_bytes}, M ${meta.bound} against ${R.meta.bound}, ` +
            `worst case ${c(meta)} against ${c(R.meta)} instructions per attempt`);
