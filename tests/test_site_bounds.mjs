// Site reactions under the clocked kernel attempt at a bound per clock class
// (spec/rate-budget.md, recommendation 8): a cell attempts its site at M_s,
// its class's site bound for its site's key value (clocks.classes[k].
// site_bounds), beside its bonds, and a site attempt fires outcome c with
// probability s(x, n; c) / M_s, so c fires at rate s exactly while M_s is at
// least the cell's total site rate. Before, every class took the module's
// largest total (clocks.site_bound), rock included. For each module given:
//   1. the bounds: for states drawn at random and from short runs, every
//      row of the state's site class (each neighbor count, and each corner
//      of the indicators that the key value sets) totals at most its clock
//      class's site bound for that key value, and no class's bound is above
//      the module's; with keys, each key value is checked;
//   2. the rates: each class (and key value) attempts at its bonds' rate
//      plus its site bound, and at plus the module's with
//      Simulation.CLASS_SITE_BOUNDS false;
//   3. the law: mean state counts by row and column at time T agree (z-test)
//      between per-class site bounds and the module's one bound, and, in a
//      switching module, between the clocked kernel and the uniformized and
//      direct ones (the sum kernel runs no site reactions and refuses them);
//      the same runs at 1.5 T differ, so the test can tell a wrong rate;
//   4. attempts per unit time are no more than with the module's bound.
//   node tests/test_site_bounds.mjs OUT[:T] [OUT[:T] ...] [--avoid=REGEX] [--bounds-only] [--states=a;b]
// (--avoid: states whose text matches stay off the law test's boards, as a
// bonded chain's segments, whose ports would dangle)
import fs from 'node:fs';
import assert from 'node:assert/strict';
import { instantiate, randomState, decode, encode, latestMask, Simulation } from '../runtime/rd_runtime.mjs';

const args = process.argv.slice(2);
const avoidArg = args.find(a => a.startsWith('--avoid='));
const AVOID = avoidArg ? new RegExp(avoidArg.slice(8)) : null;
// --states=a;b: states added to the pool (Pipeline's site reactions are on
// states a random draw rarely meets)
const STATES = ((args.find(a => a.startsWith('--states=')) || '').slice(9)).split(';').filter(Boolean);
const load = dir => ({ meta: JSON.parse(fs.readFileSync(`${dir}/model.json`)), wasm: fs.readFileSync(`${dir}/model.wasm`) });
const configured = async (m, perClass, N) => {
  Simulation.CLASS_SITE_BOUNDS = perClass;
  try { const s = await instantiate(m.wasm, m.meta); s.configure(N, N); return s; } finally { Simulation.CLASS_SITE_BOUNDS = true; }
};
const low = c => BigInt.asIntN(64, BigInt.asUintN(64, c));     // word 0 of a state, as the class functions take it
// the mask of a site with key value v (0 no cursor, 1 a cursor and no key, k + 2 key k)
const maskOf = v => v === 0 ? 0 : v === 1 ? 1 : latestMask(v - 2);

for (const arg of args.filter(a => !a.startsWith('--'))) {
  const [dir, tArg] = arg.split(':'), m = load(dir), meta = m.meta, name = meta.source;
  const clk = meta.clocks, rows = clk && clk.site_rows;
  assert.ok(rows && clk.classes.every(c => c.site_bounds), `${name}: a clocked module with site reactions and per-class site bounds`);
  const NV = clk.key_values || 1, SM = clk.site_bound, ct = meta.cell_type;
  const N = 24, cells = N * N;
  let z = 4242; const rnd = () => ((z = (Math.imul(z, 1664525) + 1013904223) >>> 0) / 4294967296);

  // 1. the bounds
  const sim = await configured(m, true, N), x = sim.x, mem = () => new Float64Array(x.memory.buffer);
  const pool = new Set();
  for (const s of STATES) { const c = encode(ct, s); assert.ok(c !== null, `${name}: no state ${s}`); pool.add(c); }
  for (let t = 0; t < 4000 && pool.size < 200; t++) pool.add(randomState(ct, rnd));
  if (sim.switching) sim.setKernel('uniformized');
  sim.seed(3);
  { const g = sim.grid(), states = [...pool]; for (let i = 0; i < cells; i++) g[i] = states[Math.floor(rnd() * states.length)]; for (let i = 0; i < cells; i++) sim.touch(i); }
  for (let k = 0; k < 4 && pool.size < 400; k++) { try { sim.runUntil(sim.time() + 0.25); } catch { break; } for (const v of sim.grid()) pool.add(v); }
  const keys = meta.indicators ? meta.indicators.keys : [];
  const cornerAt = (v, cn) => rows.indicators.every((ind, j) => ((cn >> j) & 1) === (ind === '$idle' ? +(v === 0) : +(v === keys.indexOf(ind) + 2)));
  const rowTotal = (cls, n, cn) => {
    const f = mem(), at = rows.offset + ((cls * rows.counts + n) * rows.corners + cn) * rows.omax * rows.entry;
    let t = 0; for (let e = 0; e < rows.omax; e++) t += f[(at + e * rows.entry) / 8];
    return t;
  };
  let checked = 0, worst = 0, quiet = 0, live = 0;
  for (const a of pool) {
    const sc = x.site_class(low(a)), k = x.clock_class(low(a)), c = clk.classes[k];
    for (let v = 0; v < NV; v++) {
      const bound = c.site_bounds[v];
      assert.ok(bound <= SM * (1 + 1e-12), `${name}: class ${k}'s site bound ${bound} above the module's ${SM}`);
      let most = 0;
      for (let n = 0; n < rows.counts; n++) for (let cn = 0; cn < rows.corners; cn++) {
        if (NV > 1 && !cornerAt(v, cn)) continue;
        const t = rowTotal(sc, n, cn); most = Math.max(most, t); checked++;
        assert.ok(t <= bound * (1 + 1e-12), `${name}: ${decode(ct, a)} (site class ${sc}, clock class ${k}), key value ${v}, counts ${n}, corner ${cn}: site total ${t} above its class's site bound ${bound}`);
      }
      if (bound > 0) worst = Math.max(worst, most / bound);
      if (most === 0) { quiet++; if (bound === 0) live++; }
    }
  }
  console.log(`site bounds (${name}): ${pool.size} states, ${checked} site rows within their clock class's site bound` +
              `${NV > 1 ? ` for each of ${NV} key values` : ''} (largest ${worst.toFixed(3)} of it); ` +
              `${quiet} state-and-key-value pairs with no site rate, ${live} of them at a site bound of 0 (the module's: ${SM})`);

  // 2. the rates: record k NV + v holds the attempt rate per bond, site included
  const sims = [await configured(m, true, N), await configured(m, false, N)];
  const rateOf = (s, rec) => s.deg * new Float64Array(s.x.memory.buffer)[(s.x.clock_params_ptr() + 32 * rec) / 8];
  clk.classes.forEach((c0, k) => { for (let v = 0; v < NV; v++) {
    const c = NV > 1 && c0.key_bounds ? c0.key_bounds[v] : c0;
    const pair = c.dir_bounds ? c.dir_bounds.reduce((a, b) => a + b, 0) : sims[0].deg * c.alt_bound;
    for (const [s, ms] of [[sims[0], c0.site_bounds[NV > 1 ? v : 0]], [sims[1], SM]]) {
      const want = pair + ms, got = rateOf(s, k * NV + v);
      if (want > 0) assert.ok(Math.abs(got - want) <= 1e-9 * want, `${name} class ${k} value ${v}: attempts at ${got}, want ${want}`);
      else assert.equal(got, 0, `${name} class ${k} value ${v}: no attempts`);
    }
  } });

  if (args.includes('--bounds-only')) continue;      // (Pipeline: random boards of it say little)

  // 3. the law. A board of random states (a block of them in one corner,
  // the type's first state elsewhere), cursors with each key value on a
  // few cells when the module reads keys; counts of each state in each of
  // 4 columns and 4 rows at T.
  const R = 48;
  const T = tArg ? +tArg : 2;
  const states = [...pool].filter(c => !AVOID || !AVOID.test(decode(ct, c)));
  const board = s => {
    let q = 777; const r = () => ((q = (Math.imul(q, 1664525) + 1013904223) >>> 0) / 4294967296);
    const g = s.grid(), bg = states[0];
    for (let i = 0; i < cells; i++) g[i] = (i % N < N / 2 && i < cells / 2) || r() < 0.2 ? states[Math.floor(r() * states.length)] : bg;
    if (NV > 1) for (let i = 0; i < cells; i += 7) s.setIndicators(i, maskOf(i % NV));
    for (let i = 0; i < cells; i++) s.touch(i);
  };
  const runs = async (perClass, kernel, t = T) => {
    const out = []; let attempts = 0, time = 0;
    for (let rep = 0; rep < R; rep++) {
      const s = await configured(m, perClass, N);
      if (s.switching) s.setKernel(kernel);
      s.seed(500 + rep); board(s);
      const a0 = s.attempts; s.runUntil(t);
      attempts += s.attempts - a0; time += t;
      const c = new Map(), add = k => c.set(k, (c.get(k) || 0) + 1);
      s.grid().forEach((v, i) => { add(`${v} x${Math.floor(4 * (i % N) / N)}`); add(`${v} y${Math.floor(4 * Math.floor(i / N) / N)}`); });
      out.push(c);
    }
    return { out, rate: attempts / time };
  };
  const zmax = (A, B) => {
    const ks = new Set(); for (const c of [...A.out, ...B.out]) for (const k of c.keys()) ks.add(k);
    let w = 0, wk = null;
    for (const k of ks) {
      const a = A.out.map(c => c.get(k) || 0), b = B.out.map(c => c.get(k) || 0);
      const ma = a.reduce((p, q) => p + q, 0) / R, mb = b.reduce((p, q) => p + q, 0) / R;
      const va = a.reduce((p, q) => p + (q - ma) ** 2, 0) / (R - 1), vb = b.reduce((p, q) => p + (q - mb) ** 2, 0) / (R - 1);
      const sd = Math.sqrt((va + vb) / R), zz = sd > 0 ? Math.abs(ma - mb) / sd : ma === mb ? 0 : Infinity;
      if (zz > w) { w = zz; wk = k; }
    }
    return [w, wk, ks.size];
  };
  const label = k => { const [v, w] = k.split(' '); return `${decode(ct, BigInt(v))} in ${w}`; };
  const compare = (A, B, what) => {
    const [w, wk, n] = zmax(A, B), ok = w < 5;
    console.log(`${ok ? 'ok  ' : 'FAIL'} ${name}: ${what}: counts by row and column at t = ${T} agree (largest |z| ${w.toFixed(2)} of ${n}${wk ? ', ' + label(wk) : ''})`);
    assert.ok(ok, `${name}: ${what}`);
  };
  const ref = sim.switching ? 'uniformized' : null;
  const C = await runs(true, 'clocked'), G = await runs(false, 'clocked');
  if (sim.switching) {
    const U = await runs(true, 'uniformized');
    compare(C, U, 'clocked kernel with per-class site bounds against uniformized');
    compare(G, U, 'clocked kernel with the module\'s site bound against uniformized');
    if (x.run_direct) compare(await runs(true, 'direct'), U, 'direct kernel against uniformized');
    assert.throws(() => sims[0].setKernel('sum'), /site reactions/, 'the sum kernel refuses site reactions');
    const [w, wk] = zmax(U, await runs(true, 'uniformized', 1.5 * T));
    console.log(`     the same runs at t = ${1.5 * T}: largest |z| ${w.toFixed(1)} (${label(wk)})`);
    assert.ok(w > 5, `${name}: the test tells T from 1.5 T`);
  } else {
    compare(C, G, 'per-class site bounds against the module\'s one site bound');
    const [w, wk] = zmax(G, await runs(false, ref, 1.5 * T));
    console.log(`     the same runs at t = ${1.5 * T}: largest |z| ${w.toFixed(1)} (${label(wk)})`);
    assert.ok(w > 5, `${name}: the test tells T from 1.5 T`);
  }
  // 4. attempts
  console.log(`     attempts per unit time (clocked): ${C.rate.toExponential(3)} with per-class site bounds, ${G.rate.toExponential(3)} with the module's`);
  assert.ok(C.rate <= G.rate * 1.05, `${name}: no more attempts`);
}
