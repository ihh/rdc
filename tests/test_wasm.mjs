// WASM backend vs. reference generator, using vectors written by
//   swipl rdc.pl -- models/X.pl out/X --vectors=all|N
import fs from 'node:fs';
import assert from 'node:assert/strict';
import { instantiate, decode } from '../runtime/rd_runtime.mjs';

const dir = process.argv[2];
const meta = JSON.parse(fs.readFileSync(`${dir}/model.json`));
const sim = await instantiate(fs.readFileSync(`${dir}/model.wasm`), meta);
const vec = JSON.parse(fs.readFileSync(`${dir}/${process.argv[3] || 'vectors.json'}`));
sim.configure(8, 8);

assert.equal(sim.M, meta.bound);
if (vec.bound > sim.M * (1 + 1e-12)) console.log(`(codegen bound ${sim.M} tighter than analyser bound ${vec.bound})`);
// The attempt rate per bond at time t, which must dominate every pair's total
// hazard: the constant M, or in the exact time modes the fitted envelope m(t)
// (docs/language.md, "Harmonic" and "Piecewise linear"), whose constant part is M.
const tm = meta.time_mode;
function envelope(t) {
  if (tm && tm.kind === 'harmonic') { const [a, b, c] = tm.attempt_rate; return a + b * Math.sin(tm.omega * t) + c * Math.cos(tm.omega * t); }
  if (tm && tm.kind === 'piecewise') {
    const X = [...tm.knots, tm.knots[0] + tm.period], Ms = [...tm.attempt_rate, tm.attempt_rate[0]];
    const r = ((t - X[0]) % tm.period + tm.period) % tm.period + X[0];
    let j = 0; while (j < X.length - 2 && r >= X[j + 1]) j++;
    return Ms[j] + (Ms[j + 1] - Ms[j]) * (r - X[j]) / (X[j + 1] - X[j]);
  }
  return sim.M;
}
const totalAt = (A, B) => sim.outcomes(A, B).reduce((s, o) => s + o[2], 0);

// dominance at several times (rates may depend on time)
for (const t of [0, 0.7, 2.5, 9.1, 3.3]) {
  sim.setTime(t);
  const m = envelope(t);
  for (const { a, b } of vec.pairs) {
    const total = totalAt(BigInt(a), BigInt(b));
    assert.ok(total <= m * (1 + 1e-9) + 1e-12, `bound violated at ${a},${b}, t = ${t}: ${total} > ${m}`);
  }
}
sim.setTime(0);

let bad = 0, maxTotal = 0;
const DIRBITS = 7n << 61n;                     // r/6 puts the direction in b's bits 61..63 (of word 0)
for (const { a, b, ch } of vec.pairs) {
  const A = BigInt(a), B = BigInt(b), B0 = B & ~DIRBITS;
  // sum by (C,D), drop identities: the generator's off-diagonal entries
  const got = new Map(); let total = 0;
  for (const [c, d, r] of sim.outcomes(A, B)) {
    total += r;
    if (c === A && d === B0 || r === 0) continue;   // identities, and channels off at this time or input
    const k = `${c},${d}`; got.set(k, (got.get(k) || 0) + r);
  }
  maxTotal = Math.max(maxTotal, total);
  const want = new Map(ch.map(([c, d, r]) => [`${c},${d}`, r]));
  const ok = got.size === want.size && [...want].every(([k, r]) =>
    got.has(k) && Math.abs(got.get(k) - r) <= 1e-12 * Math.max(1, r));
  if (!ok && bad++ < 3)
    console.log('MISMATCH', decode(meta.cell_type, A), decode(meta.cell_type, B),
                [...got], [...want]);
}
assert.equal(bad, 0, `${bad} mismatching pairs`);

// attempt() must realise the same outcome distribution: sweep u across [0,M)
// for one pair with several outcomes and compare frequencies to rates.
// (Not in basis mode, where each time profile is its own channel with its own
// tables and attempt() covers only the constant one; tests/test_time.mjs
// checks that mode's law statistically.)
const multi = vec.pairs.find(p => p.ch.length >= 2) || vec.pairs.find(p => p.ch.length);
if (multi && !(tm && tm.kind === 'basis')) {
  const A = BigInt(multi.a), B = BigInt(multi.b), B0 = B & ~DIRBITS, K = 200000;
  const freq = new Map();
  for (let i = 0; i < K; i++) {
    const r = sim.attempt(A, B, (i + 0.5) / K * envelope(0));
    if (r && !(r[0] === A && r[1] === B0)) { const k = `${r[0]},${r[1]}`; freq.set(k, (freq.get(k) || 0) + 1); }
  }
  for (const [c, d, rate] of multi.ch) {
    const p = (freq.get(`${c},${d}`) || 0) / K, q = rate / envelope(0);
    assert.ok(Math.abs(p - q) < 2e-5, `attempt() frequency ${p} vs ${q}`);
  }
}
console.log(`${meta.source}: ${vec.pairs.length} pairs match the reference; ` +
            `max total hazard seen at t = 0 ${maxTotal.toFixed(4)} <= ${tm && tm.kind !== 'thinning' ? 'm(0) = ' + envelope(0) : 'M = ' + sim.M}` +
            (vec.exact_bound != null ? ` (exact max ${vec.exact_bound})` : ''));
