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
for (const d of ['out/seasonal', 'out/timed_mix', 'out/daily_decay', 'out/sunlit']) {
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

// 3. decay against closed forms, on the uniformization kernel (time/1 alone)
// and on per-cell clocks (--clocked)
const decays = [
  ['out/seasonal', t => 0.3 * (t + 1 - Math.cos(t))],
  ['out/seasonal_clocked', t => 0.3 * (t + 1 - Math.cos(t))],
  ['out/daily_decay', t => { const w = 2 * Math.PI / 4; return 0.05 * t + 0.4 * (t / 2 + Math.sin(w * t) / (2 * w)); }],
];
for (const [d, H] of decays) {
  const sim = await load(d);
  const A = BigInt(sim.meta.cell_type.alts.findIndex(x => x.skeleton === 'a'));
  const N = 160; sim.configure(N, N); sim.seed(21); sim.grid().fill(A);
  assert.equal(sim.clocked, d.endsWith('_clocked'), `${d}: kernel`);
  for (const tt of [0.3, 0.8, 1.6, 2.6, 3.9]) {
    while (sim.time() < tt) sim.run(256);
    const t = sim.time(), frac = sim.grid().filter(x => x === A).length / (N * N);
    const want = Math.exp(-sim.deg * H(t)), sd = Math.sqrt(want * (1 - want) / (N * N));
    console.log(`${sim.meta.source}${sim.clocked ? ' (clocked)' : ''} decay t=${t.toFixed(3)}: fraction ${frac.toFixed(4)} vs ${want.toFixed(4)} (sd ${sd.toFixed(4)})`);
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

// 5. sun.pl: the kernel's growth rate against an independent formula for the
// sunlight on a planet (models/test/sunlit.pl), and its shape: dark nights,
// longer summer days, and a brighter perihelion summer
{
  const sim = await load('out/sunlit'); sim.configure(8, 8);
  const code = s => BigInt(sim.meta.cell_type.alts.findIndex(x => x.skeleton === s));
  const P = code('plant'), B = code('bare');
  const Y = 10, A = 0.41, E = 0.1, PR = 40, L = 0.9;
  const sun = t => {
    const M = 2 * Math.PI * t / Y, sd = Math.sin(A) * Math.sin(M + 2 * E * Math.sin(M) + 2 * Math.PI * t / PR);
    const el = Math.sin(L) * sd - Math.cos(L) * Math.sqrt(1 - sd * sd) * Math.cos(2 * Math.PI * t);
    return Math.min(1, Math.max(0, el)) * (1 + E * Math.cos(M)) ** 2 / (1 + E) ** 2;
  };
  const grow = t => { sim.setTime(t); return sim.outcomes(P, B).filter(([c, d]) => c === P && d === P).reduce((a, o) => a + o[2], 0); };
  let worst = 0;
  for (let i = 0; i < 4000; i++) { const t = i * 0.0173; worst = Math.max(worst, Math.abs(grow(t) - sun(t))); }
  assert.ok(worst < 1e-12, `sun: worst difference ${worst}`);
  const lit = (t0, t1) => { let n = 0, s = 0; for (let t = t0; t < t1; t += 0.001) { const g = grow(t); if (g > 0) n++; s += g; } return [n / ((t1 - t0) / 0.001), s / ((t1 - t0) / 0.001)]; };
  const [dayA, meanA] = lit(2.5, 3.5), [dayB, meanB] = lit(7.5, 8.5);
  console.log(`sun: matches the formula to ${worst.toExponential(1)} at 4000 times; daylight share ${dayA.toFixed(2)} on day 3 vs ${dayB.toFixed(2)} on day 8, mean sunlight ${meanA.toFixed(3)} vs ${meanB.toFixed(3)}`);
  assert.equal(grow(0), 0);   // midnight
}
