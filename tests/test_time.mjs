// time/1: kernel exp/sin/cos accuracy; per-pair rates at several times match
// the reference; time-inhomogeneous decay matches its closed form.
import fs from 'node:fs';
import assert from 'node:assert/strict';
import { instantiate } from '../runtime/rd_runtime.mjs';
const load = async d => instantiate(fs.readFileSync(`${d}/model.wasm`), JSON.parse(fs.readFileSync(`${d}/model.json`)));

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

// 2. per-pair rates at several times
for (const d of ['out/seasonal', 'out/timed_mix', 'out/daily_decay', 'out/daily_rps', 'out/daily_alt']) {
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
// as (A, B, C) vectors), thinning (--no-harmonic, and timed_mix-style
// expressions), and per-cell clocks (--clocked)
const seasonal = t => 0.3 * (t + 1 - Math.cos(t));
const daily = t => { const w = 2 * Math.PI / 4; return 0.25 * t + 0.2 * Math.sin(w * t) / w; };
const decays = [
  ['out/seasonal', seasonal, 'harmonic'],
  ['out/seasonal_thin', seasonal, 'thinning'],
  ['out/seasonal_clocked', seasonal, 'thinning'],
  ['out/daily_decay', daily, 'harmonic'],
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
    const want = Math.exp(-sim.deg * H(t)), sd = Math.sqrt(want * (1 - want) / (N * N));
    console.log(`${sim.meta.source} (${sim.clocked ? 'clocked' : mode}) decay t=${t.toFixed(3)}: fraction ${frac.toFixed(4)} vs ${want.toFixed(4)} (sd ${sd.toFixed(4)})`);
    assert.ok(Math.abs(frac - want) < 5 * sd + 2e-4, `${d} t=${t}`);
  }
}

// 4. clocks. Thinning mode: n attempts advance time by n / (cells deg M)
// exactly. Harmonic mode: attempts are a Poisson process of rate
// cells deg m(t), so the count up to t is Poisson with mean cells deg int m.
{
  const sim = await load('out/timed_mix'); sim.configure(64, 64); sim.seed(3);
  assert.equal(sim.meta.time_mode.kind, 'thinning');
  const dt = 1 / (64 * 64 * sim.deg * sim.M);
  for (let i = 0; i < 50; i++) sim.run(1000 + i);
  const want = (50 * 1000 + 49 * 50 / 2) * dt;
  assert.ok(Math.abs(sim.time() - want) < 1e-12 * want, `${sim.time()} vs ${want}`);
  console.log(`thinning clock: ${sim.time().toFixed(6)} after ${sim.attempts} attempts (expected ${want.toFixed(6)})`);
}
for (const d of ['out/daily_decay', 'out/daily_rps', 'out/daily_alt']) {
  const sim = await load(d), N = 32; sim.configure(N, N); sim.seed(17);
  const { omega: w, attempt_rate: [a, b, c] } = sim.meta.time_mode, G = N * N * sim.deg;
  const I = t => G * (a * t + b * (1 - Math.cos(w * t)) / w + c * Math.sin(w * t) / w);
  let z2 = 0, k = 0;
  for (let i = 0; i < 400; i++) {
    const t0 = sim.time(), n = 2000 + 37 * (i % 11);
    sim.run(n);
    // n attempts used up int G m over (t0, t] = Gamma(n, 1): mean n, sd sqrt(n)
    const used = I(sim.time()) - I(t0); z2 += ((used - n) / Math.sqrt(n)) ** 2; k++;
  }
  const chi = z2 / k;
  console.log(`${sim.meta.source} attempt clock: mean squared z ${chi.toFixed(3)} over ${k} runs (1 expected), t = ${sim.time().toFixed(2)}`);
  assert.ok(Math.abs(chi - 1) < 0.25, `${d}: ${chi}`);
}

// 4b. exactness of one attempt's time: replay the kernel's RNG (splitmix64;
// the attempt's first draw is its Exp(1) variate E) and check that the
// integrated attempt rate over the step equals E. 3x3 and 8x8 grids make
// steps long relative to the day, which exercises substeps and Newton steps.
{
  const M64 = (1n << 64n) - 1n;
  const mix = st => { let z = st; z = ((z ^ (z >> 30n)) * 0xBF58476D1CE4E5B9n) & M64; z = ((z ^ (z >> 27n)) * 0x94D049BB133111EBn) & M64; return z ^ (z >> 31n); };
  for (const [d, N] of [['out/daily_decay', 3], ['out/daily_rps', 3], ['out/daily_decay', 8], ['out/daily_alt', 3]]) {
    const sim = await load(d); sim.configure(N, N);
    const { omega: w, attempt_rate: [a, b, c] } = sim.meta.time_mode, G = N * N * sim.deg;
    // int_{t0}^{t0+D} m without cancellation (t0 is kept small, so that the
    // f64 time itself carries little absolute rounding)
    const step = (t0, D) => { const h = w * D / 2, mid = w * (t0 + D / 2);
      return G * (a * D + (2 * Math.sin(h) / w) * (b * Math.sin(mid) + c * Math.cos(mid))); };
    let worst = 0;
    for (let k = 1; k <= 3000; k++) {
      const seed = BigInt(k) * 7919n;
      sim.seed(seed); sim.setTime((k % 97) * 0.0371);
      const r = mix((seed + 0x9E3779B97F4A7C15n) & M64);
      const E = -Math.log((Number(r >> 11n) + 0.5) * 2 ** -53);
      const t0 = sim.time(); sim.run(1);
      worst = Math.max(worst, Math.abs(step(t0, sim.time() - t0) - E));
    }
    console.log(`${sim.meta.source} ${N}x${N}: integrated attempt rate over one step matches E to ${worst.toExponential(1)} (absolute; E has mean 1; 3000 steps)`);
    assert.ok(worst < 1e-12, `${d}: ${worst}`);   // f64 time rounding (4e-16) x attempt rate
  }
}

// 5. harmonic mode keeps sin and cos of the time by rotation; after 10^4 days
// in chunks of every size, the rate the kernel reports still matches
{
  const sim = await load('out/daily_decay'); sim.configure(64, 64); sim.seed(9);
  const A = BigInt(sim.meta.cell_type.alts.findIndex(x => x.skeleton === 'a'));
  const B = BigInt(sim.meta.cell_type.alts.findIndex(x => x.skeleton === 'b'));
  const perDay = 4 * 64 * 64 * sim.deg * sim.M;
  let k = 1; while (sim.time() < 4e4) { sim.run(Math.min(k, 1 << 22)); k = k * 3 + 7; }
  const t = sim.time(), want = 0.25 + 0.2 * Math.cos(2 * Math.PI * t / 4);
  // enumerate reports the rate at the kernel's (s, c); set_now resets them exactly
  const got = sim.outcomes(A, B).filter(([c]) => c === B).reduce((a, o) => a + o[2], 0);
  console.log(`harmonic clock after ${(t / 4).toFixed(0)} days (${(sim.attempts / perDay).toFixed(0)} days of attempts): rate ${got.toFixed(12)} vs ${want.toFixed(12)}`);
  assert.ok(Math.abs(got - want) < 1e-9, `${got} vs ${want}`);
}

// 6. the attempt-rate envelope m(t) covers every pair's total rate at all
// times, and is the daily mean below the constant bound
for (const d of ['out/daily_decay', 'out/daily_rps', 'out/daily_alt']) {
  const sim = await load(d); sim.configure(8, 8);
  const { omega: w, attempt_rate: [a, b, c], constant_bound } = sim.meta.time_mode;
  const S = sim.meta.cell_type.alts.map((_, i) => BigInt(i));
  let worst = -Infinity;
  for (let i = 0; i < 500; i++) {
    const t = i * 0.0731; sim.setTime(t);
    const m = a + b * Math.sin(w * t) + c * Math.cos(w * t);
    for (const A of S) for (const B of S) {
      const tot = sim.outcomes(A, B).filter(([x, y]) => x !== A || y !== B).reduce((s, o) => s + o[2], 0);
      worst = Math.max(worst, tot - m);
    }
  }
  console.log(`${sim.meta.source}: envelope ${a.toFixed(4)} + ${b.toFixed(4)} sin + ${c.toFixed(4)} cos, mean ${a.toFixed(4)} vs constant ${constant_bound.toFixed(4)}; largest excess of a total over it ${worst.toExponential(1)}`);
  assert.ok(worst <= 1e-12 && a <= constant_bound);
  if (d === 'out/daily_alt') assert.ok(b === 0 && c === 0, 'daily_alt: constant envelope');
}

// 7. daily_alt (constant-envelope clock): the share of a cells follows
// p' = -k night(t) p + k day(t) (1 - p), k = deg; RK4 against the lattice
{
  const sim = await load('out/daily_alt'), N = 160; sim.configure(N, N); sim.seed(31);
  const A = BigInt(sim.meta.cell_type.alts.findIndex(x => x.skeleton === 'a')), k = sim.deg, w = 2 * Math.PI / 3;
  sim.grid().fill(A);
  const f = (t, p) => -k * (1 + Math.cos(w * t)) / 2 * p + k * (1 - Math.cos(w * t)) / 2 * (1 - p);
  let tp = 0, p = 1;
  for (const tt of [0.4, 1.1, 1.9, 3.2, 4.4]) {
    while (sim.time() < tt) sim.run(256);
    const t = sim.time(), frac = sim.grid().filter(x => x === A).length / (N * N);
    const h = (t - tp) / 2000;
    for (let i = 0; i < 2000; i++) { const s = tp + i * h, k1 = f(s, p), k2 = f(s + h / 2, p + h * k1 / 2), k3 = f(s + h / 2, p + h * k2 / 2), k4 = f(s + h, p + h * k3); p += h * (k1 + 2 * k2 + 2 * k3 + k4) / 6; }
    tp = t;
    const sd = Math.sqrt(p * (1 - p) / (N * N));
    console.log(`daily_alt t=${t.toFixed(3)}: share of a ${frac.toFixed(4)} vs ${p.toFixed(4)} (sd ${sd.toFixed(4)})`);
    assert.ok(Math.abs(frac - p) < 5 * sd + 2e-4, `t=${t}`);
  }
}
