// The clocked and sum kernels attempt an r/6 cell's bonds at the sum of its
// class's direction bounds B_d, picking bond d with probability B_d / sum B
// and thinning against B_d (rd_runtime.mjs configure, rd_codegen.pl
// dir_weighted). An outcome of rate r in direction d then fires at
// sum B * (B_d / sum B) * (r / B_d) = r, as it did at the older attempt rate
// deg x the alternative's bond bound (Simulation.TIGHT_DIRECTIONS = false).
// For each module given:
//   * every class's attempt rate is sum B (+ the site bound), never above
//     the older rate, and the older one comes back with the flag off;
//   * the law: mean state counts over replicates at time T agree (z-test)
//     between the clocked kernel with direction bounds and with the older
//     rate, and, in switching modules, between the clocked and sum kernels
//     and the uniformized one, which has no class rates;
//   * attempts per unit time fall by the ratio of the rates.
// With Pipeline (models/games/pipeline.pl: Moore world, declared clocks,
// site reactions, time-dependent rates, bonds), impulses sliding onto
// floor (fixed(imp(crate, 0)) + floor at 30 a second) are left at t with
// probability exp(-30 t) under either rate (spec/rate-budget.md).
//   node tests/test_directions.mjs OUT[:T] [OUT[:T]...] [--pipeline=OUT_PIPELINE]
import fs from 'node:fs';
import assert from 'node:assert/strict';
import { instantiate, randomState, decode, typeCodes, Simulation } from '../runtime/rd_runtime.mjs';

const args = process.argv.slice(2);
const pipelineDir = (args.find(a => a.startsWith('--pipeline=')) || '').slice(11) || null;
const load = dir => { const meta = JSON.parse(fs.readFileSync(`${dir}/model.json`)), wasm = fs.readFileSync(`${dir}/model.wasm`); return { meta, wasm }; };
// (the flag is read at configure, so each simulation is configured under it)
const configured = async (m, tight, N) => { Simulation.TIGHT_DIRECTIONS = tight; try { const s = await instantiate(m.wasm, m.meta); s.configure(N, N); return s; } finally { Simulation.TIGHT_DIRECTIONS = true; } };

// the attempt rate per bond the runtime gave class k (site included), times deg
const classRate = (sim, k) => sim.deg * new Float64Array(sim.x.memory.buffer)[(sim.x.clock_params_ptr() + 32 * k) / 8];

for (const arg of args.filter(a => !a.startsWith('--'))) {
  const [dir, tArg] = arg.split(':'), m = load(dir), meta = m.meta, name = meta.source;
  // (T: about 8 / the median class rate, a delay's mean at least)
  const rates = meta.clocks.classes.map(c => c.dir_bounds ? c.dir_bounds.reduce((a, b) => a + b, 0) : 0).filter(r => r > 0).sort((a, b) => a - b);
  const delays = meta.clocks.classes.filter(c => c.delay && c.mean).map(c => c.mean);
  const N = 24, cells = N * N, R = 48, T = tArg ? +tArg : +Math.min(5, Math.max(8 / rates[rates.length >> 1], 10 * Math.max(0, ...delays))).toPrecision(2);
  assert.ok(meta.clocks && meta.clocks.classes.some(c => c.dir_bounds), `${name}: an r/6 module with class rates`);

  // 1. the rates
  const tightSim = await configured(m, true, N), looseSim = await configured(m, false, N);
  const SM = meta.clocks.site_bound || 0, deg = tightSim.deg;
  let sumT = 0, sumL = 0;
  meta.clocks.classes.forEach((c, k) => {
    const sumB = c.dir_bounds ? c.dir_bounds.reduce((a, b) => a + b, 0) : deg * c.alt_bound;
    const old = deg * c.alt_bound;
    const rt = classRate(tightSim, k), rl = classRate(looseSim, k);
    // (M_s: the class's own site bound, tests/test_site_bounds.mjs)
    const SMk = c.site_bounds ? c.site_bounds[0] : SM;
    assert.ok(SMk <= SM, `${name} class ${k}: its site bound ${SMk} within the module's ${SM}`);
    if (c.alt_bound > 0 || SMk > 0) {
      assert.ok(Math.abs(rt - (sumB + SMk)) <= 1e-9 * (sumB + SMk), `${name} class ${k}: attempts at sum B + M_s (${rt} vs ${sumB + SMk})`);
      assert.ok(Math.abs(rl - (old + SMk)) <= 1e-9 * (old + SMk), `${name} class ${k}: the flag off gives deg x M_alt + M_s`);
      assert.ok(sumB <= old * (1 + 1e-12), `${name} class ${k}: sum B <= deg x M_alt`);
    }
    if (c.dir_bounds) for (const b of c.dir_bounds) assert.ok(b <= c.alt_bound * (1 + 1e-12), `${name} class ${k}: B_d <= M_alt`);
    sumT += sumB; sumL += old;
  });

  // 2. the law. A board of the type's first state with a block of random
  // states in one corner; the observables are each state's count in each
  // of 4 columns and 4 rows of the board at T, which moves when any
  // direction's rate does. (A z-test against the same runs taken to 1.5 T
  // shows that they can tell a rate that is off by half.)
  const bg = decode(meta.cell_type, 0n) !== '?' ? 0n : null;
  const board = sim => {   // (the same board in every replicate)
    let s = 12345; const rnd = () => ((s = (Math.imul(s, 1664525) + 1013904223) >>> 0) / 4294967296);
    const g = sim.grid();
    const pool = Array.from({ length: 6 }, () => randomState(meta.cell_type, rnd)), back = bg ?? pool[0];
    for (let i = 0; i < cells; i++) g[i] = i % N < N / 2 && i < cells / 2 ? pool[Math.floor(rnd() * pool.length)] : back;
    for (let i = 0; i < cells; i++) sim.touch(i);
  };
  const runs = async (tight, kernel, t = T) => {
    const out = []; let attempts = 0, time = 0;
    for (let rep = 0; rep < R; rep++) {
      const sim = await configured(m, tight, N);
      if (sim.switching) sim.setKernel(kernel);
      sim.seed(1000 + rep); board(sim);
      const a0 = sim.attempts;
      sim.runUntil(t);
      attempts += sim.attempts - a0; time += Number.isFinite(sim.time()) ? t : 0;
      const c = new Map(), add = k => c.set(k, (c.get(k) || 0) + 1);
      sim.grid().forEach((v, i) => { add(`${v} x${Math.floor(4 * (i % N) / N)}`); add(`${v} y${Math.floor(4 * Math.floor(i / N) / N)}`); });
      out.push(c);
    }
    return { out, rate: time > 0 ? attempts / time : 0 };
  };
  const zmax = (A, B) => {
    const keys = new Set(); for (const c of [...A.out, ...B.out]) for (const k of c.keys()) keys.add(k);
    let worst = 0, worstKey = null;
    for (const k of keys) {
      const a = A.out.map(c => c.get(k) || 0), b = B.out.map(c => c.get(k) || 0);
      const ma = a.reduce((x, y) => x + y, 0) / R, mb = b.reduce((x, y) => x + y, 0) / R;
      const va = a.reduce((x, y) => x + (y - ma) ** 2, 0) / (R - 1), vb = b.reduce((x, y) => x + (y - mb) ** 2, 0) / (R - 1);
      const sd = Math.sqrt((va + vb) / R);
      const zz = sd > 0 ? Math.abs(ma - mb) / sd : ma === mb ? 0 : Infinity;
      if (zz > worst) { worst = zz; worstKey = k; }
    }
    return [worst, worstKey, keys.size];
  };
  const label = k => { const [v, w] = k.split(' '); return `${decode(meta.cell_type, BigInt(v))} in ${w}`; };
  const compare = (A, B, what) => {
    const [worst, worstKey, n] = zmax(A, B), ok = worst < 5;
    console.log(`${ok ? 'ok  ' : 'FAIL'} ${name}: ${what}: counts by row and column at t = ${T} agree (largest |z| ${worst.toFixed(2)} of ${n}${worstKey !== null ? ', ' + label(worstKey) : ''})`);
    assert.ok(ok, `${name}: ${what}`);
  };
  const sensitive = async (A, tight, kernel) => {
    const [worst, worstKey] = zmax(A, await runs(tight, kernel, 1.5 * T));
    console.log(`     the same runs at t = ${+(1.5 * T).toPrecision(3)}: largest |z| ${worst.toFixed(1)} (${label(worstKey)})`);
    assert.ok(worst > 5, `${name}: the test tells T from 1.5 T`);
  };
  if (tightSim.switching) {
    const U = await runs(true, 'uniformized');
    const C = await runs(true, 'clocked'), CL = await runs(false, 'clocked');
    compare(C, U, 'clocked kernel with direction bounds against uniformized');
    await sensitive(U, true, 'uniformized');
    compare(CL, U, 'clocked kernel at the older rate against uniformized');
    if (!tightSim.sites) {
      const S = await runs(true, 'sum'), SL = await runs(false, 'sum');
      compare(S, U, 'sum kernel with direction bounds against uniformized');
      compare(SL, U, 'sum kernel at the older rate against uniformized');
      assert.ok(Math.abs(S.rate / C.rate - 1) < 0.05, `${name}: the sum kernel makes the clocked kernel's attempts`);
    }
    console.log(`     attempts per unit time (clocked): ${C.rate.toExponential(3)} with direction bounds, ${CL.rate.toExponential(3)} at the older rate`);
    assert.ok(C.rate <= CL.rate * 1.05, `${name}: no more attempts`);
  } else {
    const C = await runs(true, null), CL = await runs(false, null);
    compare(C, CL, 'clocked kernel with direction bounds against the older rate');
    await sensitive(CL, false, null);
    console.log(`     attempts per unit time: ${C.rate.toExponential(3)} with direction bounds, ${CL.rate.toExponential(3)} at the older rate`);
    assert.ok(C.rate <= CL.rate * 1.05, `${name}: no more attempts`);
  }
  if (sumT < sumL * 0.99) console.log(`     classes' summed rates: ${sumT.toPrecision(4)} against ${sumL.toPrecision(4)} (deg x M_alt)`);
}

// 3. Pipeline: impulses on floor leave at 30 a second
if (pipelineDir) {
  const m = load(pipelineDir), ct = m.meta.cell_type, want = new Map([['floor', null], ['fixed(imp(crate,0))', null]]);
  for (const c of typeCodes(ct)) { const t = decode(ct, c); if (want.has(t) && want.get(t) === null) want.set(t, c); if (![...want.values()].includes(null)) break; }
  const floor = want.get('floor'), imp = want.get('fixed(imp(crate,0))');
  assert.ok(floor !== null && imp !== null, 'Pipeline: floor and fixed(imp(crate,0))');
  const W = 96, ts = [0.02, 0.05];
  for (const tight of [true, false]) {
    const left = ts.map(() => 0); let n = 0;
    for (const seed of [1, 2, 3, 4]) {
      const sim = await configured(m, tight, W);
      sim.seed(seed);
      const g = sim.grid(); g.fill(floor);
      const sites = [];                       // every third cell: a crate pushed east, floor ahead
      for (let y = 0; y < W; y++) for (let x = 0; x < W; x += 3) { g[y * W + x] = imp; sites.push(y * W + x); }
      for (let i = 0; i < g.length; i++) sim.touch(i);
      n += sites.length;
      ts.forEach((t, j) => { sim.runUntil(t); const gg = sim.grid(); for (const i of sites) if (gg[i] === imp) left[j]++; });
    }
    ts.forEach((t, j) => {
      const p = Math.exp(-30 * t), sd = Math.sqrt(p * (1 - p) / n), got = left[j] / n, ok = Math.abs(got - p) < 5 * sd;
      console.log(`${ok ? 'ok  ' : 'FAIL'} Pipeline impulses (${tight ? 'direction bounds' : 'older rate'}): left at t = ${t} ${got.toFixed(4)}, exp(-30 t) = ${p.toFixed(4)} (n = ${n}, sd ${sd.toFixed(4)})`);
      assert.ok(ok, `Pipeline impulses at ${t}`);
    });
  }
}
