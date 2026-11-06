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
for (const d of ['out/seasonal', 'out/timed_mix', 'out/daily_decay', 'out/daily_rps']) {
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

// 4. the uniformized clock: n attempts advance time by n / (cells deg M) exactly
{
  const sim = await load('out/daily_decay'); sim.configure(64, 64); sim.seed(3);
  const dt = 1 / (64 * 64 * sim.deg * sim.M);
  for (let i = 0; i < 50; i++) sim.run(1000 + i);
  const want = (50 * 1000 + 49 * 50 / 2) * dt;
  assert.ok(Math.abs(sim.time() - want) < 1e-12 * want, `${sim.time()} vs ${want}`);
  console.log(`uniformized clock: ${sim.time().toFixed(6)} after ${sim.attempts} attempts (expected ${want.toFixed(6)})`);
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

// 6. daily_rps: the bound is the peak of each row's summed vector (invasion
// peaks at noon, swapping at midnight), not the sum of the peaks
{
  const sim = await load('out/daily_rps');
  assert.equal(sim.meta.time_mode.kind, 'harmonic');
  assert.ok(Math.abs(sim.M - 1.1) < 1e-12, `M = ${sim.M}`);
  console.log(`daily_rps: M = ${sim.M} (sum of peaks 1.7)`);
}
