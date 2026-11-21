// time/1: kernel exp/sin/cos accuracy; per-pair rates at several times match
// the reference; time-inhomogeneous decay matches its closed form.
import fs from 'node:fs';
import assert from 'node:assert/strict';
import { instantiate } from '../runtime/rd_runtime.mjs';
const load = async d => instantiate(fs.readFileSync(`${d}/model.wasm`), JSON.parse(fs.readFileSync(`${d}/model.json`)));

// The attempt rate per bond m(t) and its integral from 0, for the harmonic
// (a + b sin + c cos) and piecewise-linear (knot values) time modes, and the
// constant M of thinning and of constant rates
function envelope(tm, bound) {
  if (!tm || tm.kind === 'thinning') return { m: () => bound, I: t => bound * t, mean: bound };
  if (tm.kind === 'harmonic') {
    const { omega: w, attempt_rate: [a, b, c] } = tm;
    return { m: t => a + b * Math.sin(w * t) + c * Math.cos(w * t),
             I: t => a * t + b * (1 - Math.cos(w * t)) / w + c * Math.sin(w * t) / w,
             mean: a };
  }
  const { period: P, knots: X, attempt_rate: M } = tm, K = X.length;
  const xs = [...X, X[0] + P], ms = [...M, M[0]];
  const seg = []; let acc = 0;
  for (let j = 0; j < K; j++) { seg.push(acc); acc += (ms[j] + ms[j + 1]) / 2 * (xs[j + 1] - xs[j]); }
  const per = acc;
  // position relative to the first knot: whole periods n, segment j, tau
  const where = t => { const r0 = t - X[0], n = Math.floor(r0 / P), r = r0 - n * P;
    let j = K - 1; while (j > 0 && r < xs[j] - X[0]) j--; return { n, j, tau: r - (xs[j] - X[0]) }; };
  const m = t => { const { j, tau } = where(t); return ms[j] + (ms[j + 1] - ms[j]) / (xs[j + 1] - xs[j]) * tau; };
  // integral from the first knot of period 0 (an additive constant does not matter)
  const I = t => { const { n, j, tau } = where(t), b = (ms[j + 1] - ms[j]) / (xs[j + 1] - xs[j]);
    return n * per + seg[j] + ms[j] * tau + b * tau * tau / 2; };
  return { m, I, mean: per / P };
}

// 1. math
{
  const sim = await load('out/seasonal'); const worst = { exp: 0, sin: 0, cos: 0 };
  for (let i = 0; i < 200000; i++) {
    const x = (Math.random() - 0.5) * 1400, y = (Math.random() - 0.5) * 200;
    const e = Math.abs(sim.x.exp(x) - Math.exp(x)) / Math.max(Math.exp(x), 1e-300);
    worst.exp = Math.max(worst.exp, e);
    worst.sin = Math.max(worst.sin, Math.abs(sim.x.sin(y) - Math.sin(y)));
    worst.cos = Math.max(worst.cos, Math.abs(sim.x.cos(y) - Math.cos(y)));
  }
  console.log(`exp worst relative error ${worst.exp.toExponential(2)}; sin, cos worst absolute error ${worst.sin.toExponential(2)}, ${worst.cos.toExponential(2)} (|x| < 100)`);
  assert.ok(worst.exp < 1e-14 && worst.sin < 1e-14 && worst.cos < 1e-14);
}

// 1b. Exp(1) sampler (ziggurat, one try, inversion fallback): moments, KS
// distance, the tail beyond r
{
  const sim = await load('out/daily_decay'); sim.seed(5);
  const n = 2_000_000, xs = new Float64Array(n); let s1 = 0, s2 = 0, s3 = 0;
  for (let i = 0; i < n; i++) { const x = sim.x.exp1(); xs[i] = x; s1 += x; s2 += x * x; s3 += x * x * x; }
  xs.sort(); let D = 0;
  for (let i = 0; i < n; i++) { const F = 1 - Math.exp(-xs[i]); D = Math.max(D, Math.abs(F - i / n), Math.abs(F - (i + 1) / n)); }
  const m1 = s1 / n, m2 = s2 / n, m3 = s3 / n, crit = 1.95 / Math.sqrt(n);
  console.log(`exp1: mean ${m1.toFixed(4)}, E x^2 ${m2.toFixed(4)} (2), E x^3 ${m3.toFixed(3)} (6), KS distance ${D.toExponential(2)} (0.1% critical ${crit.toExponential(2)})`);
  assert.ok(Math.abs(m1 - 1) < 5 / Math.sqrt(n) && Math.abs(m2 - 2) < 5 * Math.sqrt(20 / n) && D < crit);
}

// 2. per-pair rates at several times
for (const d of ['out/seasonal', 'out/harmonics', 'out/sinusoidal', 'out/timed_mix', 'out/daily_decay', 'out/daily_rps', 'out/daily_alt', 'out/timed_mix_basis', 'out/daily_rps_basis']) {
  const sim = await load(d), vec = JSON.parse(fs.readFileSync(`${d}/vectors.json`));
  sim.configure(8, 8); let n = 0;
  for (const { t, pairs } of vec.at) {
    sim.setTime(t);
    for (const { a, b, ch } of pairs) {
      const A = BigInt(a), B = BigInt(b), got = new Map();
      for (const [c, e, r] of sim.outcomes(A, B)) {
        if ((c === A && e === B) || r === 0) continue;
        const k = `${c},${e}`; got.set(k, (got.get(k) || 0) + r);
      }
      const want = new Map(ch.map(([c, e, r]) => [`${c},${e}`, r]));
      assert.equal(got.size, want.size, `${d} t=${t} pair ${a},${b}`);
      for (const [k, r] of want) assert.ok(Math.abs(got.get(k) - r) <= 1e-13 * Math.max(1, r), `${d} t=${t} ${k}: ${got.get(k)} vs ${r}`);
      n++;
    }
  }
  console.log(`${sim.meta.source}: rates match the reference for ${n} pair/time combinations`);
}

// 3. decay against closed forms on each kernel path: harmonic (rates stored
// as (A, B, C) vectors), piecewise linear (value and slope per segment),
// thinning (--no-harmonic, and timed_mix-style expressions), and per-cell
// clocks (--clocked)
const seasonal = t => 0.3 * (t + 1 - Math.cos(t));
// 0.05 + 0.4 night(t), day 4: night is 1 - t at t in [0, 1], 0 on [1, 3], t - 3 on [3, 4]
const nightInt = t => { const n = Math.floor(t / 4), r = t - 4 * n;
  const part = r <= 1 ? r - r * r / 2 : r <= 3 ? 0.5 : 0.5 + (r - 3) * (r - 3) / 2; return n * 1 + part; };
const daily = t => 0.05 * t + 0.4 * nightInt(t);
// harmonics.pl: 0.05 + 0.03 (1 + sin t) + 0.02 (1 + cos 2t) + 0.01 (1 - sin(3t + 0.5))
const harmonics = t => 0.05 * t + 0.03 * (t + 1 - Math.cos(t)) + 0.02 * (t + Math.sin(2 * t) / 2)
  + 0.01 * (t + (Math.cos(3 * t + 0.5) - Math.cos(0.5)) / 3);
// sinusoidal.pl: 0.05 + 0.2 (1 + cos(2 pi (t/10 - 0.25))) / 2
const sinusoidal = t => 0.15 * t + 0.1 * (10 / (2 * Math.PI)) * (Math.sin(2 * Math.PI * (t / 10 - 0.25)) - Math.sin(-Math.PI / 2));
const decays = [
  ['out/harmonics', harmonics, 'harmonic'],
  ['out/sinusoidal', sinusoidal, 'harmonic'],
  ['out/seasonal', seasonal, 'harmonic'],
  ['out/seasonal_thin', seasonal, 'thinning'],
  ['out/seasonal_clocked', seasonal, 'thinning'],
  ['out/daily_decay', daily, 'piecewise'],
  ['out/seasonal_exact', seasonal, 'harmonic'],
  ['out/seasonal_thin_exact', seasonal, 'thinning'],
  ['out/daily_decay_exact', daily, 'piecewise'],
];
for (const [d, H, mode] of decays) {
  const sim = await load(d);
  const A = BigInt(sim.meta.cell_type.alts.findIndex(x => x.skeleton === 'a'));
  const N = 160; sim.configure(N, N); sim.seed(21); sim.grid().fill(A);
  assert.equal(sim.clocked, d.endsWith('_clocked'), `${d}: kernel`);
  assert.equal(sim.meta.time_mode.kind, mode, `${d}: time mode`);
  for (const tt of [0.3, 0.8, 1.6, 2.6, 3.9]) {
    while (sim.time() < tt) sim.run(256);
    const t = sim.time(), frac = sim.grid().filter(x => x === A).length / (N * N);
    // every a decayed: nothing can happen again, and time is +inf
    if (t === Infinity) { assert.equal(frac, 0, `${d}: idle board at t = inf`); console.log(`${sim.meta.source} (${sim.clocked ? 'clocked' : mode}) decay: every a gone by t=${tt}, time +inf`); break; }
    const want = Math.exp(-sim.deg * H(t)), sd = Math.sqrt(want * (1 - want) / (N * N));
    console.log(`${sim.meta.source} (${sim.clocked ? 'clocked' : mode}) decay t=${t.toFixed(3)}: fraction ${frac.toFixed(4)} vs ${want.toFixed(4)} (sd ${sd.toFixed(4)})`);
    assert.ok(Math.abs(frac - want) < 5 * sd + 2e-4, `${d} t=${t}`);
  }
}

// 4. clocks. With mean steps (--epoch-batch=0) in thinning mode n attempts
// advance time by n / (cells deg M) exactly, and in every mode n attempts
// use up exactly n of the integrated attempt rate cells deg int m. With
// --exact-epochs attempts are a Poisson process of rate cells deg m(t), so
// the integrated rate n attempts use up is Gamma(n, 1); by default (batches
// of B, the default for time-varying rates) that holds for n a multiple of
// B, counted from seed(). Constant-rate models default to mean steps.
{
  const sim = await load('out/timed_mix'); sim.configure(64, 64); sim.seed(3);
  assert.equal(sim.meta.time_mode.kind, 'thinning');
  const dt = 1 / (64 * 64 * sim.deg * sim.M);
  for (let i = 0; i < 50; i++) sim.run(1000 + i);
  const want = (50 * 1000 + 49 * 50 / 2) * dt;
  assert.ok(Math.abs(sim.time() - want) < 1e-12 * want, `${sim.time()} vs ${want}`);
  console.log(`thinning clock: ${sim.time().toFixed(6)} after ${sim.attempts} attempts (expected ${want.toFixed(6)})`);
}
{ // defaults: mean steps for constant rates, batches of 64 for time-varying ones
  for (const [d, e] of [['out/decay', 'mean'], ['out/seasonal', 'batch'], ['out/daily_decay', 'batch']])
    assert.equal((await load(d)).meta.epochs, e, d);
}
for (const d of ['out/seasonal_mean', 'out/daily_decay_mean']) {
  const sim = await load(d), N = 32; sim.configure(N, N); sim.seed(17);
  assert.equal(sim.meta.epochs, 'mean');
  const env = envelope(sim.meta.time_mode, sim.M), G = N * N * sim.deg, I = t => G * env.I(t);
  let worst = 0, t0 = sim.time(), n = 0;
  for (let i = 0; i < 100; i++) { const k = 1 + 37 * (i % 11); sim.run(k); n += k;
    worst = Math.max(worst, Math.abs(I(sim.time()) - I(t0) - n) / n); }
  console.log(`${sim.meta.source} (${sim.meta.time_mode.kind}, mean steps): ${n} attempts used up ${n} of the integrated rate to ${worst.toExponential(1)} (relative)`);
  assert.ok(worst < 1e-9, `${d}: ${worst}`);
}
for (const d of ['out/seasonal_exact', 'out/daily_decay_exact', 'out/daily_rps_exact', 'out/daily_alt_exact', 'out/seasonal_thin_exact', 'out/decay_exact',
                 'out/seasonal', 'out/daily_decay', 'out/daily_rps', 'out/daily_alt', 'out/seasonal_thin', 'out/decay_batch']) {
  const sim = await load(d), N = 32; sim.configure(N, N); sim.seed(17);
  const B = sim.meta.epoch_batch;
  assert.equal(sim.meta.epochs, d.endsWith('_exact') ? 'exact' : 'batch');
  const env = envelope(sim.meta.time_mode, sim.M), G = N * N * sim.deg, I = t => G * env.I(t);
  let z2 = 0, k = 0;
  for (let i = 0; i < 400; i++) {
    const t0 = sim.time(), n = B > 1 ? B * (30 + i % 11) : 2000 + 37 * (i % 11);
    sim.run(n);
    // n attempts used up int G m over (t0, t] = Gamma(n, 1): mean n, sd sqrt(n)
    const used = I(sim.time()) - I(t0); z2 += ((used - n) / Math.sqrt(n)) ** 2; k++;
  }
  const chi = z2 / k;
  console.log(`${sim.meta.source} (${(sim.meta.time_mode || { kind: 'constant' }).kind}, ${B > 1 ? `batches of ${B}` : 'exact epochs'}) attempt clock: mean squared z ${chi.toFixed(3)} over ${k} runs (1 expected), t = ${sim.time().toFixed(2)}`);
  assert.ok(Math.abs(chi - 1) < 0.25, `${d}: ${chi}`);
}

// 4b. exactness of one attempt's time: replay the kernel's RNG (splitmix64;
// the attempt's first draws make its Exp(1) variate E, by the ziggurat) and check that the
// integrated attempt rate over the step equals E (or 1, with mean steps). 3x3 and 8x8 grids make
// steps long relative to the day: harmonic steps then take substeps and
// Newton steps, piecewise-linear steps cross segments.
{
  const M64 = (1n << 64n) - 1n;
  const mix = st => { let z = st; z = ((z ^ (z >> 30n)) * 0xBF58476D1CE4E5B9n) & M64; z = ((z ^ (z >> 27n)) * 0x94D049BB133111EBn) & M64; return z ^ (z >> 31n); };
  // the kernel's ziggurat, replayed from its tables (see zig_table_bytes)
  const zig = (sim, next) => {
    const f = new Float64Array(sim.x.memory.buffer, sim.meta.exp_sampler.table_offset, 256 * 2 + 257);
    const U = () => (Number(next() >> 11n) + 0.5) * 2 ** -53;
    const r = next(), i = Number(r & 255n), x = Number(r >> 11n) * f[2 * i];
    if (x < f[2 * i + 1]) return [x, 'fast'];
    if (i === 0) return [f[1] - sim.x.ln(U()), 'tail'];
    const F0 = f[512 + i], F1 = f[512 + i + 1], y = F0 + U() * (F1 - F0);
    if (y < sim.x.exp(-x)) return [x, 'wedge'];
    return [-sim.x.ln(U()), 'fallback'];
  };
  for (const [d, N] of [['out/seasonal_exact', 3], ['out/seasonal_exact', 8], ['out/daily_decay_exact', 3], ['out/daily_rps_exact', 3], ['out/daily_decay_exact', 8], ['out/daily_alt_exact', 3],
                        ['out/seasonal_mean', 3], ['out/daily_decay_mean', 3]]) {
    const sim = await load(d); sim.configure(N, N);
    const exact = sim.meta.epochs === 'exact';
    const tm = sim.meta.time_mode, G = N * N * sim.deg, env = envelope(tm, sim.M);
    // int_{t0}^{t0+D} m. Harmonic: without cancellation. Piecewise linear:
    // from the integral (t0 is kept small, so that the f64 time itself
    // carries little absolute rounding)
    const step = tm.kind === 'harmonic'
      ? (t0, D) => { const { omega: w, attempt_rate: [a, b, c] } = tm, h = w * D / 2, mid = w * (t0 + D / 2);
          return G * (a * D + (2 * Math.sin(h) / w) * (b * Math.sin(mid) + c * Math.cos(mid))); }
      : (t0, D) => G * (env.I(t0 + D) - env.I(t0));
    let worst = 0; const paths = {};
    for (let k = 1; k <= 3000; k++) {
      const seed = BigInt(k) * 7919n;
      sim.seed(seed); sim.setTime((k % 97) * 0.0371);
      let st = seed; const next = () => { st = (st + 0x9E3779B97F4A7C15n) & M64; return mix(st); };
      const [E, path] = exact ? zig(sim, next) : [1, 'mean']; paths[path] = (paths[path] || 0) + 1;
      const t0 = sim.time(); sim.run(1);
      worst = Math.max(worst, Math.abs(step(t0, sim.time() - t0) - E));
    }
    console.log(`${sim.meta.source} ${N}x${N} (${tm.kind}, ${sim.meta.epochs} epochs): integrated attempt rate over one step matches E to ${worst.toExponential(1)} (absolute; E has mean 1; 3000 steps; sampler paths ${JSON.stringify(paths)})`);
    if (exact) assert.ok(paths.wedge > 0, 'replay covers the wedge test');
    assert.ok(worst < 1e-12, `${d}: ${worst}`);   // f64 time rounding (4e-16) x attempt rate
  }
}

// 5. long runs: harmonic mode keeps sin and cos of the time by rotation, and
// piecewise-linear mode keeps the segment and the time within it; after
// 10^4 periods in chunks of every size, the rate the kernel reports still
// matches the rate at the kernel's time
for (const [d, rate, P] of [['out/seasonal', t => 0.3 * (1 + Math.sin(t)), 2 * Math.PI],
                            ['out/harmonics', t => 0.05 + 0.03 * (1 + Math.sin(t)) + 0.02 * (1 + Math.cos(2 * t)) + 0.01 * (1 - Math.sin(3 * t + 0.5)), 2 * Math.PI],
                            ['out/daily_decay', t => 0.05 + 0.4 * Math.max(0, 1 - 2 * Math.acos(Math.cos(2 * Math.PI * t / 4)) / Math.PI), 4],
                            ['out/daily_decay_basis', t => 0.05 + 0.4 * Math.max(0, 1 - 2 * Math.acos(Math.cos(2 * Math.PI * t / 4)) / Math.PI), 4]]) {
  const sim = await load(d); sim.configure(64, 64); sim.seed(9);
  const A = BigInt(sim.meta.cell_type.alts.findIndex(x => x.skeleton === 'a'));
  const B = BigInt(sim.meta.cell_type.alts.findIndex(x => x.skeleton === 'b'));
  let k = 1; while (sim.time() < 1e4 * P) { sim.run(Math.min(k, 1 << 22)); k = k * 3 + 7; }
  const t = sim.time(), want = rate(t);
  // enumerate reports the rate at the kernel's clock state; set_now resets it exactly
  const got = sim.outcomes(A, B).filter(([c]) => c === B).reduce((a, o) => a + o[2], 0);
  console.log(`${sim.meta.source} (${sim.meta.time_mode.kind}) clock after ${(t / P).toFixed(0)} periods: rate ${got.toFixed(12)} vs ${want.toFixed(12)}`);
  assert.ok(Math.abs(got - want) < 1e-9, `${got} vs ${want}`);
}

// 6. the attempt-rate envelope m(t) covers every pair's total rate at all
// times, and its mean is at most the constant bound
for (const d of ['out/seasonal', 'out/harmonics', 'out/daily_decay', 'out/daily_rps', 'out/daily_alt']) {
  const sim = await load(d); sim.configure(8, 8);
  const tm = sim.meta.time_mode, env = envelope(tm);
  const S = sim.meta.cell_type.alts.map((_, i) => BigInt(i));
  let worst = -Infinity;
  for (let i = 0; i < 500; i++) {
    const t = i * 0.0731; sim.setTime(t);
    const m = env.m(t);
    for (const A of S) for (const B of S) {
      const tot = sim.outcomes(A, B).filter(([x, y]) => x !== A || y !== B).reduce((s, o) => s + o[2], 0);
      worst = Math.max(worst, tot - m);
    }
  }
  console.log(`${sim.meta.source} (${tm.kind}): envelope mean ${env.mean.toFixed(4)} vs constant bound ${tm.constant_bound.toFixed(4)}; largest excess of a total over it ${worst.toExponential(1)}`);
  assert.ok(worst <= 1e-12 && env.mean <= tm.constant_bound * (1 + 1e-9));
  assert.ok(Math.abs(env.mean - sim.M) <= 1e-12 * sim.M, `${d}: bound() is the envelope mean`);
}

// 7. daily_alt: the share of a cells follows
// p' = -k night(t) p + k day(t) (1 - p), k = deg; RK4 against the lattice
for (const d of ['out/daily_alt', 'out/daily_alt_basis']) {
  const sim = await load(d), N = 160; sim.configure(N, N); sim.seed(31);
  const A = BigInt(sim.meta.cell_type.alts.findIndex(x => x.skeleton === 'a')), k = sim.deg, w = 2 * Math.PI / 3;
  sim.grid().fill(A);
  const fold = t => Math.acos(Math.cos(w * t)) / Math.PI;
  const night = t => Math.max(0, 1 - 2 * fold(t)), day = t => Math.max(0, 2 * fold(t) - 1);
  const f = (t, p) => -k * night(t) * p + k * day(t) * (1 - p);
  let tp = 0, p = 1;
  for (const tt of [0.4, 1.1, 1.9, 3.2, 4.4]) {
    while (sim.time() < tt) sim.run(256);
    const t = sim.time(), frac = sim.grid().filter(x => x === A).length / (N * N);
    const h = (t - tp) / 2000;
    for (let i = 0; i < 2000; i++) { const s = tp + i * h, k1 = f(s, p), k2 = f(s + h / 2, p + h * k1 / 2), k3 = f(s + h / 2, p + h * k2 / 2), k4 = f(s + h, p + h * k3); p += h * (k1 + 2 * k2 + 2 * k3 + k4) / 6; }
    tp = t;
    const sd = Math.sqrt(p * (1 - p) / (N * N));
    console.log(`${d} (${sim.meta.time_mode.kind}) t=${t.toFixed(3)}: share of a ${frac.toFixed(4)} vs ${p.toFixed(4)} (sd ${sd.toFixed(4)})`);
    assert.ok(Math.abs(frac - p) < 5 * sd + 2e-4, `t=${t}`);
  }
}

// 8. board-wide fluctuations: the run-to-run variance of the number of
// surviving cells in pure decay on a 32^2 board. Independent cells (the exact
// process) give N p (1 - p). Batches of B keep it (to within the sampling
// error of the variance, about 4.5% here); mean steps condition on the
// attempt count and lose most of it early on.
{
  const N = 32, T = 0.3, runs = 1000, res = {};
  for (const d of ['out/decay_batch', 'out/decay_exact', 'out/decay_mean']) {
    const sim = await load(d); sim.configure(N, N);
    const A = BigInt(sim.meta.cell_type.alts.findIndex(x => x.skeleton === 'a'));
    const xs = [];
    for (let s = 1; s <= runs; s++) {
      sim.seed(s); sim.setTime(0); sim.attempts = 0; sim.grid().fill(A);
      while (sim.time() < T) sim.run(1);
      xs.push(sim.grid().filter(x => x === A).length);
    }
    const m = xs.reduce((a, b) => a + b) / runs, v = xs.reduce((a, x) => a + (x - m) ** 2, 0) / (runs - 1);
    const p = m / (N * N), ref = N * N * p * (1 - p);
    res[sim.meta.epochs] = v / ref;
    console.log(`decay ${N}x${N} (${sim.meta.epochs}${sim.meta.epochs === 'batch' ? ' of ' + sim.meta.epoch_batch : ''}) t=${T}: surviving ${m.toFixed(1)}, variance ${v.toFixed(1)} (independent cells ${ref.toFixed(1)})`);
  }
  assert.ok(Math.abs(res.exact - 1) < 0.2 && Math.abs(res.batch - 1) < 0.2, JSON.stringify(res));
  assert.ok(res.mean < 0.5, JSON.stringify(res));
}

// 9. basis mode. The mixed decay rate (a constant, an exponential, triangular
// pulses of periods 4 and 30, |sin|) splits into five channels: the
// surviving share must be exp(-k int r) with every kind of epochs. The
// automatic choice takes basis mode only where it proposes at most half as
// often as thinning.
{
  const r = t => 0.005 + 0.03 * Math.exp(-t / 3) + 0.02 * Math.max(0, 1 - 2 * Math.acos(Math.cos(2 * Math.PI * t / 4)) / Math.PI)
    + 0.015 * Math.max(0, 2 * Math.acos(Math.cos(2 * Math.PI * t / 30)) / Math.PI - 1) + 0.01 * Math.abs(Math.sin(t));
  const I = t => { const n = 100000, h = t / n; let s = r(0) + r(t); for (let i = 1; i < n; i++) s += (i % 2 ? 4 : 2) * r(i * h); return s * h / 3; };
  for (const d of ['out/basis_decay', 'out/basis_decay_exact', 'out/basis_decay_mean']) {
    const sim = await load(d), N = 256; sim.configure(N, N); sim.seed(3); sim.setTime(0);
    assert.equal(sim.meta.time_mode.kind, 'basis');
    assert.deepEqual(sim.meta.time_mode.channels.map(c => c.family), ['constant', 'exponential', 'piecewise', 'piecewise', 'thinned']);
    const A = BigInt(sim.meta.cell_type.alts.findIndex(x => x.skeleton === 'a'));
    sim.grid().fill(A);
    let worst = 0;
    for (const T of [1, 3, 7, 12, 20, 28, 36, 45]) {
      while (sim.time() < T) sim.run(1000);
      const t = sim.time(), frac = sim.grid().filter(x => x === A).length / (N * N), want = Math.exp(-sim.deg * I(t));
      const z = (frac - want) / Math.sqrt(want * (1 - want) / (N * N));
      worst = Math.max(worst, Math.abs(z));
    }
    console.log(`${d} (basis, ${sim.meta.epochs} epochs): surviving share matches exp(-k int r) at 8 times to ${worst.toFixed(1)} sd`);
    assert.ok(worst < 5, `${d}: ${worst}`);
  }
  assert.equal((await load('out/basis_pulses')).meta.time_mode.kind, 'basis');
  assert.equal((await load('out/basis_pulses_thin')).meta.time_mode.kind, 'thinning');
  assert.equal((await load('out/timed_mix')).meta.time_mode.kind, 'thinning');
}
