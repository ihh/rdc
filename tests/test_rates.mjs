// Every kernel fires each outcome at its table's rate. The uniformized
// kernel's tables (enumerate) are the reference; tests/test_wasm.mjs checks
// them against the Prolog reference. The event-driven kernels thin a cell's
// attempts against a bound for its state (with r/6, one per direction), so
// a bound below a pair's row total caps that pair's rate: round 2's
// direction bug left a drain's orthogonal rules running in direction 0
// only, and only a game showed it. The direct kernel keeps each pair's
// exact total. For states A and B drawn at random and from short runs, and
// every direction d (the direction bits of b, r/6), this checks that the
// row total of (A, B, d)
//   * is at most M (the uniformized kernel's bound),
//   * is at most A's class bound for d, or its per-bond bound (the clocked
//     and sum kernels),
//   * equals pair_total(A, B) (the direct kernel, isotropic models).
// With latest-held keys (meta.indicators.mode "latest") a row's total
// depends on the key value of A's site; for every key value v (every mask
// set as v sets it), on a share of the pool, the total is at most M and A's
// class bound for v (key_bounds[v]).
//   node tests/test_rates.mjs OUT [OUT...] [--pool=N]
import fs from 'node:fs';
import assert from 'node:assert/strict';
import { instantiate, randomState, latestMask } from '../runtime/rd_runtime.mjs';

const args = process.argv.slice(2);
const poolArg = args.find(a => a.startsWith('--pool='));
const POOL = poolArg ? +poolArg.slice(7) : 240;
const DIR_SHIFT = 61n;                       // rd_analyze dir_shift/1: b's direction bits (r/6)

for (const dir of args.filter(a => !a.startsWith('--'))) {
  const meta = JSON.parse(fs.readFileSync(`${dir}/model.json`)), wasm = fs.readFileSync(`${dir}/model.wasm`);
  const sim = await instantiate(wasm, meta);
  const N = 32;
  sim.configure(N, N);
  const x = sim.x, deg = meta.world.degree, M = x.bound();
  const r6 = !!meta.directional, classes = meta.clocks ? meta.clocks.classes : null;
  const direct = !!x.pair_total;
  let z = 12345; const rnd = () => ((z = (Math.imul(z, 1664525) + 1013904223) >>> 0) / 4294967296);

  // the pool: random states of the type, and states seen on a random board
  // after a short uniformized run (the rules' own products)
  const pool = new Set();
  for (let t = 0; t < 8 * POOL && pool.size < POOL / 2; t++) pool.add(randomState(meta.cell_type, rnd));
  if (sim.switching) sim.setKernel('uniformized');
  sim.seed(7);
  const g = sim.grid(), bg = randomState(meta.cell_type, rnd);
  for (let i = 0; i < g.length; i++) g[i] = rnd() < 0.5 ? randomState(meta.cell_type, rnd) : bg;
  for (let i = 0; i < g.length; i++) sim.touch(i);
  for (let snap = 0; snap < 6 && pool.size < POOL; snap++) {
    try { sim.run(4 * N * N); } catch { break; }
    for (const v of sim.grid()) { if (pool.size >= POOL) break; pool.add(v); }
  }
  const states = [...pool];

  const base = sim.scratch();
  const total = (a, b) => {
    const n = x.enumerate(BigInt.asIntN(64, a), BigInt.asIntN(64, b), base);
    const f = new Float64Array(x.memory.buffer, base, n * 3);
    let t = 0; for (let i = 0; i < n; i++) t += f[3 * i];
    return [t, n];
  };
  let pairs = 0, live = 0, worstM = 0, worstClock = 0, checkedDirect = 0;
  const dirs = r6 ? [...Array(deg).keys()] : [null];
  for (const a of states) {
    const cls = classes ? classes[x.clock_class(BigInt.asIntN(64, a))] : null;
    for (const b0 of states) {
      for (const d of dirs) {
        const b = d === null ? b0 : b0 | (BigInt(d) << DIR_SHIFT);
        const [t, n] = total(a, b);
        pairs++;
        if (n === 0) continue;
        live++;
        const what = `${meta.source}: a ${a} b ${b0}${d === null ? '' : ` direction ${d}`}`;
        assert.ok(t <= M * (1 + 1e-12), `${what}: row total ${t} above M = ${M}`);
        worstM = Math.max(worstM, t / M);
        if (cls) {
          const bound = cls.dir_bounds && d !== null ? cls.dir_bounds[d] : cls.alt_bound;
          assert.ok(t <= bound * (1 + 1e-12), `${what}: row total ${t} above the clocked kernel's bound ${bound} (class ${x.clock_class(BigInt.asIntN(64, a))})`);
          if (bound > 0) worstClock = Math.max(worstClock, t / bound);
        }
        if (direct) {
          const p = x.pair_total(BigInt.asIntN(64, a), BigInt.asIntN(64, b));
          assert.ok(Math.abs(p - t) <= 1e-12 * Math.max(1, t), `${what}: pair_total ${p}, row total ${t}`);
          checkedDirect++;
        }
      }
    }
  }
  assert.ok(live > 0, `${meta.source}: some sampled pair has outcomes`);
  let keyNote = '';
  if (meta.indicators && meta.indicators.mode === 'latest' && classes && meta.clocks.key_values > 1) {
    const NV = meta.clocks.key_values, few = states.slice(0, Math.min(states.length, Math.ceil(POOL / 4)));
    const masks = new Uint32Array(x.memory.buffer, sim.kappaPtr, N * N);
    let checked = 0, worst = 0;
    for (let v = 0; v < NV; v++) {
      masks.fill(v === 0 ? 0 : v === 1 ? 1 : latestMask(v - 2));    // (every site: the attempt reads a's)
      for (const a of few) {
        const c0 = classes[x.clock_class(BigInt.asIntN(64, a))], c = c0.key_bounds ? c0.key_bounds[v] : c0;
        for (const b0 of few) for (const d of dirs) {
          const b = d === null ? b0 : b0 | (BigInt(d) << DIR_SHIFT);
          const [t, n] = total(a, b);
          if (n === 0) continue;
          const bound = c.dir_bounds && d !== null ? c.dir_bounds[d] : c.alt_bound;
          assert.ok(t <= M * (1 + 1e-12), `${meta.source}: key value ${v}: row total ${t} above M = ${M}`);
          assert.ok(t <= bound * (1 + 1e-12), `${meta.source}: key value ${v}: a ${a} b ${b0} d ${d}: row total ${t} above its class's bound ${bound}`);
          if (bound > 0) worst = Math.max(worst, t / bound);
          checked++;
        }
      }
    }
    masks.fill(0);
    keyNote = `; for each of ${NV} key values, ${checked} pairs within their class's bound for the value (largest ${worst.toFixed(3)})`;
  }
  console.log(`rates (${meta.source}): ${states.length} states, ${pairs} pairs${r6 ? ' and directions' : ''}, ${live} with outcomes; ` +
              `row totals within M (largest ${worstM.toFixed(3)} M)` +
              (classes ? `, within the clocked bounds${r6 ? ' per direction' : ''} (largest ${worstClock.toFixed(3)} of its bound)` : '') +
              (direct ? `, equal to the direct kernel's pair totals (${checkedDirect})` : '') + keyNote);
}
