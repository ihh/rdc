// Logarithm and exponential that give the same bits on every JavaScript
// engine. The standard leaves Math.log, Math.exp, Math.pow and the
// trigonometric functions to each engine's approximation, so a game whose
// random waits use them could play differently in two browsers, which
// replays and networked play (web_game_plan.md) cannot allow. These use only
// + - * / and Math.sqrt, which IEEE 754 rounds exactly, and powers of two,
// which are exact; they are accurate to a few units in the last place.

const LN2_HI = 0.6931471803691238, LN2_LO = 1.9082149292705877e-10;   // ln 2, split so k * LN2_HI is exact
const SQRT_HALF = 0.7071067811865476;
const TWO64 = 18446744073709551616, TWO_M64 = 1 / TWO64;            // 2^64 and 2^-64, exact (no ** or Math.pow)

// x = m * 2^e with m in [sqrt(1/2), sqrt(2)), by exact scalings
function split(x) {
  let e = 0;
  while (x >= TWO64) { x *= TWO_M64; e += 64; }
  while (x < TWO_M64) { x *= TWO64; e -= 64; }
  while (x >= 2 * SQRT_HALF) { x /= 2; e++; }
  while (x < SQRT_HALF) { x *= 2; e--; }
  return [x, e];
}

// natural logarithm of x > 0: ln m = 2 atanh(s), s = (m - 1)/(m + 1), |s| < 0.172
export function detLog(x) {
  if (!(x > 0)) return x === 0 ? -Infinity : NaN;
  if (x === Infinity) return Infinity;
  const [m, e] = split(x), s = (m - 1) / (m + 1), z = s * s;
  let p = 1 / 29;
  for (let n = 27; n >= 1; n -= 2) p = 1 / n + z * p;               // 1 + z/3 + z^2/5 + ... + z^14/29
  return e * LN2_HI + (2 * s * p + e * LN2_LO);
}

// e^x: x = k ln 2 + r, |r| <= ln 2 / 2, then a Taylor series scaled by 2^k
export function detExp(x) {
  if (x !== x) return NaN;
  if (x > 709.78) return Infinity;
  if (x < -745.2) return 0;
  const k = Math.round(x / (LN2_HI + LN2_LO)), r = (x - k * LN2_HI) - k * LN2_LO;
  let p = 1;
  for (let n = 20; n >= 1; n--) p = 1 + r * p / n;                  // 1 + r + r^2/2! + ... + r^20/20!
  return scale2(p, k);
}

// p * 2^k for an integer k: exact doublings and halvings (a subnormal result
// may round more than once, but the same way everywhere)
function scale2(p, k) {
  while (k >= 64) { p *= TWO64; k -= 64; }
  while (k <= -64) { p *= TWO_M64; k += 64; }
  for (; k > 0; k--) p *= 2;
  for (; k < 0; k++) p *= 0.5;
  return p;
}

// A standard normal from a uniform generator (Marsaglia's polar method:
// no trigonometric functions).
export function detNormal(rng) {
  for (;;) {
    const u = 2 * rng() - 1, v = 2 * rng() - 1, s = u * u + v * v;
    if (s > 0 && s < 1) return u * Math.sqrt(-2 * detLog(s) / s);
  }
}
