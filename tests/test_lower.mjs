// The code lowering (lib/rd_lower.pl) against the table lowering: a model
// compiled with --lower=code (or auto) and with tables must give the same
// outcomes. For every legal A and B (with r/6, every direction too), or N
// states drawn from each top-level alternative (--per-alt=N), the outcome
// lists of the two modules' enumerate, as (C, D, rate) sorted, are equal,
// and so are the direct kernel's pair totals where both have one. Then the
// attempt of each module is swept over u in [0, M) at K points for the
// live pairs (every --sweep-every'th): each outcome's share of the points
// is its rate / M, within the points two interval ends can take. Random
// words (illegal codes included) never trap the code module.
//   node tests/test_lower.mjs OUT_CODE OUT_TABLE [--per-alt=N] [--sweep-every=S] [--points=K]
import fs from 'node:fs';
import assert from 'node:assert/strict';
import { instantiate, typeCodes, decode } from '../runtime/rd_runtime.mjs';

const args = process.argv.slice(2);
const [cDir, tDir] = args.filter(a => !a.startsWith('--'));
const opt = (n, d) => { const a = args.find(x => x.startsWith(`--${n}=`)); return a ? +a.slice(n.length + 3) : d; };
const PER_ALT = opt('per-alt', 0), EVERY = opt('sweep-every', 1), K = opt('points', 2048);
const DIR_SHIFT = 61n;

const load = async d => {
  const meta = JSON.parse(fs.readFileSync(`${d}/model.json`));
  const sim = await instantiate(fs.readFileSync(`${d}/model.wasm`), meta);
  sim.configure(8, 8);
  return sim;
};
const C = await load(cDir), T = await load(tDir);
const meta = C.meta;
assert.deepEqual(meta.cell_type, T.meta.cell_type, 'the same cell type');

let states = [...typeCodes(meta.cell_type)];
if (PER_ALT) {
  let z = 99; const rnd = () => ((z = (Math.imul(z, 1664525) + 1013904223) >>> 0) / 4294967296);
  const tagMask = (1n << BigInt(meta.cell_type.tag_width)) - 1n, byAlt = new Map();
  for (const s of states) { const t = s & tagMask; if (!byAlt.has(t)) byAlt.set(t, []); byAlt.get(t).push(s); }
  states = [...byAlt.values()].flatMap(ss => ss.length <= PER_ALT ? ss : Array.from({ length: PER_ALT }, () => ss[Math.floor(rnd() * ss.length)]));
}
const dirs = meta.directional ? [...Array(meta.world.degree).keys()] : [null];
// (key, idle and time-dependent rates, which the code lowering leaves to
// tables, are listed at the kernel's current state, which differs with
// the memory layout: there an outcome one module lists with a rate must be
// listed by the other, and attempt is not swept)
const STATEFUL = !!meta.indicators || (meta.time_rates || []).length > 0;
const key = o => `${o[0]},${o[1]},${o[2]}`;
const sorted = os => os.filter(o => o[2] !== 0).map(o => [o[0], o[1], o[2]]).sort((x, y) => key(x) < key(y) ? -1 : key(x) > key(y) ? 1 : 0);
const show = os => JSON.stringify(os.map(o => [decode(meta.cell_type, o[0]), decode(meta.cell_type, o[1]), o[2]]));

// attempt's share of K points of [0, M) for each outcome (state changes only)
function sweep(sim, a, b, b0) {
  const M = sim.M, freq = new Map();
  for (let i = 0; i < K; i++) {
    const r = sim.attempt(a, b, (i + 0.5) / K * M);
    if (r && !(r[0] === a && r[1] === b0)) { const k = `${r[0]},${r[1]}`; freq.set(k, (freq.get(k) || 0) + 1); }
  }
  return freq;
}
function checkSweep(sim, a, b, b0, outs, what) {
  const freq = sweep(sim, a, b, b0), want = new Map();
  for (const o of outs) if (!(o[0] === a && o[1] === b0)) { const k = `${o[0]},${o[1]}`; want.set(k, (want.get(k) || 0) + o[2]); }
  for (const [k, n] of freq) assert.ok(want.has(k), `${what}: attempt gave ${k}, which enumerate does not list`);
  for (const [k, r] of want) {
    const n = freq.get(k) || 0, e = r / sim.M * K;
    assert.ok(Math.abs(n - e) <= 2.01, `${what}: attempt took ${k} at ${n} of ${K} points, ${e.toFixed(2)} expected`);
  }
}

let pairs = 0, live = 0, outs = 0, totals = 0, swept = 0;
for (const a of states) for (const b0 of states) for (const d of dirs) {
  const b = d === null ? b0 : b0 | (BigInt(d) << DIR_SHIFT);
  const oc = sorted(C.outcomes(a, b)), ot = sorted(T.outcomes(a, b));
  pairs++;
  const what = `${meta.source}: ${decode(meta.cell_type, a)} + ${decode(meta.cell_type, b0)}${d === null ? '' : ` (direction ${d})`}`;
  const cd = os => os.map(o => `${o[0]},${o[1]}`).sort();
  const same = STATEFUL
    ? (() => { const ca = C.outcomes(a, b), ta = T.outcomes(a, b), cAll = new Set(cd(ca)), tAll = new Set(cd(ta));
               // (an outcome listed by one with a rate is listed by the other;
               // a path of code whose rate is 0 for these inputs lists 0)
               return cd(oc).every(k => tAll.has(k)) && cd(ot).every(k => cAll.has(k)); })()
    : oc.length === ot.length && oc.every((o, i) => o[0] === ot[i][0] && o[1] === ot[i][1] && o[2] === ot[i][2]);
  assert.ok(same, `${what}: code ${show(oc)} table ${show(ot)}`);
  if (C.x.pair_total && T.x.pair_total) {
    const pc = C.x.pair_total(BigInt.asIntN(64, a), BigInt.asIntN(64, b)), pt = T.x.pair_total(BigInt.asIntN(64, a), BigInt.asIntN(64, b));
    assert.ok(Math.abs(pc - pt) <= 1e-12 * Math.max(1, pt), `${what}: pair_total ${pc} against ${pt}`);
    totals++;
  }
  if (oc.length) {
    if (!STATEFUL && live % EVERY === 0) { checkSweep(C, a, b, b0, oc, `${what} (code)`); checkSweep(T, a, b, b0, ot, `${what} (table)`); swept++; }
    live++; outs += oc.length;
  }
}
assert.ok(live > 0, 'some pair has outcomes');
// memory safety: random words of the state's width (illegal codes too), and
// direction bits, never trap in the code module
let z = 12345; const r32 = () => (z = (Math.imul(z, 1664525) + 1013904223) >>> 0);
const wmask = (1n << BigInt(meta.cell_type.width)) - 1n, FUZZ = 20000;
for (let i = 0; i < FUZZ; i++) {
  const a = (BigInt(r32()) << 32n | BigInt(r32())) & wmask, b = ((BigInt(r32()) << 32n | BigInt(r32())) & wmask) | (meta.directional ? BigInt(r32() & 7) << DIR_SHIFT : 0n);
  C.outcomes(a, b); C.attempt(a, b, (r32() / 4294967296) * C.M);
  if (C.x.pair_total) C.x.pair_total(BigInt.asIntN(64, a), BigInt.asIntN(64, b));
}
const cert = m => m.certificate.total_worst_case_per_attempt;
console.log(`code lowering (${meta.source}): ${states.length} states, ${pairs} pairs${dirs[0] === null ? '' : ' and directions'}, ` +
            `${live} with outcomes (${outs} outcomes), the same as the tables` + (totals ? `, pair totals equal (${totals})` : '') +
            `, attempt swept at ${K} points for ${swept} pairs, ${FUZZ} random words safe; ` +
            `table bytes ${meta.table_bytes} against ${T.meta.table_bytes}, M ${meta.bound} against ${T.meta.bound}, ` +
            `worst case ${cert(meta)} against ${cert(T.meta)} instructions per attempt`);
