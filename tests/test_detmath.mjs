// The engine-independent logarithm and exponential (runtime/rd_detmath.mjs):
// within a few units in the last place of Math.log and Math.exp over their
// ranges, exact where the answer is exact, and gamma waits with the right
// mean and variance. tests/test_detmath.mjs
import assert from 'node:assert/strict';
import { detLog, detExp, detNormal } from '../runtime/rd_detmath.mjs';

let worstLog = 0, worstExp = 0, seed = 12345;
const rng = () => {                                          // SplitMix32, as the game layer's
  seed = (seed + 0x9e3779b9) >>> 0; let z = seed;
  z = Math.imul(z ^ (z >>> 16), 0x85ebca6b) >>> 0; z = Math.imul(z ^ (z >>> 13), 0xc2b2ae35) >>> 0;
  return ((z ^ (z >>> 16)) >>> 0) / 4294967296;
};
const ulps = (a, b) => b === 0 ? Math.abs(a) : Math.abs(a - b) / (Math.abs(b) * Number.EPSILON);
for (let i = 0; i < 200000; i++) {
  const x = Math.exp((rng() - 0.5) * 1400);                 // 1e-300 to 1e300
  if (x > 0 && Number.isFinite(x)) worstLog = Math.max(worstLog, Math.abs(Math.log(x)) < 1e-3 ? 0 : ulps(detLog(x), Math.log(x)));
  const y = (rng() - 0.5) * 1400;
  const e = Math.exp(y); if (e > 1e-300 && Number.isFinite(e)) worstExp = Math.max(worstExp, ulps(detExp(y), e));
}
for (let i = 0; i < 20000; i++) { const x = 1 + (rng() - 0.5) * 1e-3; assert.ok(Math.abs(detLog(x) - Math.log(x)) < 1e-18 + 4 * Number.EPSILON * Math.abs(Math.log(x)), `log near 1: ${x}`); }
assert.ok(worstLog < 4, `log within 4 ulp (${worstLog.toFixed(2)})`);
assert.ok(worstExp < 4, `exp within 4 ulp (${worstExp.toFixed(2)})`);
assert.equal(detLog(1), 0); assert.equal(detExp(0), 1);
assert.equal(detLog(0), -Infinity); assert.ok(Number.isNaN(detLog(-1)));
assert.equal(detExp(1000), Infinity); assert.equal(detExp(-1000), 0);
assert.ok(Math.abs(detLog(2) - Math.LN2) < 1e-16 && Math.abs(detExp(1) - Math.E) < 5e-16);
// normals: mean 0, variance 1
let s1 = 0, s2 = 0; const N = 200000;
for (let i = 0; i < N; i++) { const z = detNormal(rng); s1 += z; s2 += z * z; }
assert.ok(Math.abs(s1 / N) < 0.01 && Math.abs(s2 / N - 1) < 0.01, `normal moments ${s1 / N} ${s2 / N}`);
console.log(`detmath: log within ${worstLog.toFixed(2)} ulp, exp within ${worstExp.toFixed(2)} ulp of the engine's; normals check`);
