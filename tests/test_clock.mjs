// Per-cell clocks: ln accuracy, gamma sampler moments, per-state clock classes
// against the reference, the delay rule (rd_clock) against closed forms,
// renewal statistics.
import fs from 'node:fs';
import assert from 'node:assert/strict';
import { instantiate } from '../runtime/rd_runtime.mjs';
const load = async d => instantiate(fs.readFileSync(`${d}/model.wasm`), JSON.parse(fs.readFileSync(`${d}/model.json`)));

// 1. ln
{
  const sim = await load('out/clocks_mixed'); let worst = 0;
  for (let i = 0; i < 200000; i++) {
    const x = i % 2 ? Math.random() : Math.exp((Math.random() - 0.5) * 1400);
    const e = Math.abs(sim.x.ln(x) - Math.log(x)) / Math.max(1, Math.abs(Math.log(x)));
    worst = Math.max(worst, e);
  }
  assert.ok(worst < 1e-15, `ln relative error ${worst}`);
  console.log(`ln: worst relative error ${worst.toExponential(2)} over 200k arguments`);
}

// 2. sampler moments and 3. classes vs reference
{
  const sim = await load('out/clocks_mixed');
  sim.configure(16, 16); sim.seed(42);
  const vec = JSON.parse(fs.readFileSync('out/clocks_mixed/vectors.json'));
  for (const { a, shape, mean } of vec.clocks) {
    const c = sim.meta.clocks.classes[sim.x.clock_class(BigInt(a))];
    assert.equal(c.shape, shape, `shape for state ${a}`);
    assert.equal(c.mean, mean, `mean for state ${a}`);
  }
  console.log(`clock classes match the reference for ${vec.clocks.length} states`);
  const f = new Float64Array(sim.x.memory.buffer), base = sim.x.clock_params_ptr();
  sim.meta.clocks.classes.forEach((c, k) => {
    const m = f[(base + 32 * k) / 8 + 1], n = 400000;
    let s1 = 0, s2 = 0, s3 = 0; const xs = new Float64Array(n);
    for (let i = 0; i < n; i++) { const x = sim.x.clock_sample(k); xs[i] = x; s1 += x; }
    const mu = s1 / n; for (const x of xs) { s2 += (x - mu) ** 2; s3 += (x - mu) ** 3; }
    const v = s2 / n, sk = (s3 / n) / v ** 1.5;
    const ev = m * m / c.shape, esk = 2 / Math.sqrt(c.shape);
    console.log(`shape ${c.shape}: mean ${mu.toPrecision(5)} (${m.toPrecision(5)}), var ${v.toPrecision(4)} (${ev.toPrecision(4)}), skew ${sk.toFixed(3)} (${esk.toFixed(3)})`);
    assert.ok(Math.abs(mu - m) < 5 * Math.sqrt(ev / n), 'mean');
    assert.ok(Math.abs(v / ev - 1) < 0.02, 'variance');
    assert.ok(Math.abs(sk - esk) < 0.05 + 0.1 * esk, 'skewness');
  });
}

// 4. delayed decay: entering a waits an exponential delay (clock/2: mean
// 1/R, R = the cell's bound) and then decays at rate R, so a cell is still
// a at t with probability exp(-R t) (1 + R t)
{
  for (const topo of ['vn', 'hex', 'moore']) {
    const sim = await load(`out/decay_clock-${topo}`);
    const A = BigInt(sim.meta.cell_type.alts.findIndex(x => x.skeleton === 'a'));
    const N = 128; sim.configure(N, N); sim.seed(99); sim.grid().fill(A);
    while (sim.time() < 0.25) sim.run(64);      // small batches: idle cells never act, so events/time varies
    const R = 0.3 * sim.deg, t = sim.time();
    const frac = sim.grid().filter(x => x === A).length / (N * N), want = Math.exp(-R * t) * (1 + R * t);
    const sd = Math.sqrt(want * (1 - want) / (N * N));
    console.log(`clocked decay ${topo}: fraction ${frac.toFixed(4)} at t=${sim.time().toFixed(3)} vs ${want.toFixed(4)} (sd ${sd.toFixed(4)})`);
    assert.ok(Math.abs(frac - want) < 5 * sd, topo);
  }
}

// 5. renewal counts: each gap is a Gamma(10, 0.025) delay and then Exp(R),
// R = 400, so over time T the mean count is ~ T/mu + (cv^2-1)/2 and the
// variance ~ T sigma^2/mu^3, with mu = 0.25 + 1/R, sigma^2 = 0.00625 + 1/R^2
{
  const sim = await load('out/ticker');
  const N = 64; sim.configure(N, N); sim.seed(7); sim.grid().fill(0n);
  const T = 50; while (sim.time() < T) sim.run(1024);
  // overshoot is at most one event per cell past T; read counts
  const ct = sim.meta.cell_type, off = BigInt(ct.tag_width), w = BigInt(ct.width - ct.tag_width);
  const counts = [...sim.grid()].map(c => Number(c));
  // counts are codes of c(K); the alternative has a single field holding K's code (= K)
  const R = 400, mu = 0.25 + 1 / R, s2 = 0.25 ** 2 / 10 + 1 / R ** 2, cv2 = s2 / mu ** 2, t = sim.time();
  const m = counts.reduce((a, b) => a + b) / counts.length;
  const v = counts.reduce((a, b) => a + (b - m) ** 2, 0) / counts.length;
  const em = t / mu + (cv2 - 1) / 2, ev = t * cv2 / mu;
  console.log(`renewal: mean count ${m.toFixed(2)} (theory ${em.toFixed(2)}), variance ${v.toFixed(2)} (theory ${ev.toFixed(2)}; exponential clocks would give ${(t / mu).toFixed(0)})`);
  assert.ok(Math.abs(m - em) < 0.5, 'renewal mean');
  assert.ok(Math.abs(v / ev - 1) < 0.15, 'renewal variance');
}

// 6. a slow rate after the delay (ticker_slow.pl, R = 4): the gaps are
// Gamma(10, 0.025) + Exp(4), mean 0.5 and variance 0.00625 + 1/16, so the
// counts follow the renewal formulas with those
{
  const sim = await load('out/ticker_slow');
  const N = 64; sim.configure(N, N); sim.seed(8); sim.grid().fill(0n);
  const T = 50; while (sim.time() < T) sim.run(1024);
  const counts = [...sim.grid()].map(c => Number(c)), t = sim.time();
  const R = 4, mu = 0.25 + 1 / R, s2 = 0.25 ** 2 / 10 + 1 / R ** 2, cv2 = s2 / mu ** 2;
  const m = counts.reduce((a, b) => a + b) / counts.length, em = t / mu + (cv2 - 1) / 2;
  const v = counts.reduce((a, b) => a + (b - m) ** 2, 0) / counts.length, ev = t * cv2 / mu;
  console.log(`delay then rate 4: mean count ${m.toFixed(2)} over ${t.toFixed(1)} time units (theory ${em.toFixed(2)}), variance ${v.toFixed(2)} (theory ${ev.toFixed(2)})`);
  assert.ok(Math.abs(m / em - 1) < 0.01, 'delay then rate: mean');
  assert.ok(Math.abs(v / ev - 1) < 0.15, 'delay then rate: variance');
}

// 7. a swap moves the clocks with the cells (models/test/swap_clock.pl): the
// walker w swaps east with q, whose own delay (mean 5) is pending; after the
// swap q, at the walker's old site, has exactly the pending time it had, and
// the walker, which moved by firing, has a fresh delay (mean 0.1)
{
  const { spawnSync } = await import('node:child_process'), os = await import('node:os'), path = await import('node:path');
  const out = fs.mkdtempSync(path.join(os.tmpdir(), 'rdc-swapclock-'));
  const r = spawnSync('swipl', ['rdc.pl', '--', 'models/test/swap_clock.pl', out], { encoding: 'utf8' });
  assert.equal(r.status, 0, r.stderr || r.stdout);
  const sim = await load(out); fs.rmSync(out, { recursive: true });
  const { decode } = await import('../runtime/rd_runtime.mjs');
  const code = t => { for (let c = 0n; c < 4n; c++) { try { if (decode(sim.meta.cell_type, c) === t) return c; } catch {} } };
  const N = 8, i = 2 * N + 2, j = i + 1;
  sim.configure(N, N); sim.seed(11); const g = sim.grid(); g.fill(code('empty')); g[i] = code('w'); g[j] = code('q');
  sim.initClocks();
  const tq = sim.clockAt(j);
  let n = 0; while (g[i] !== code('q') && n++ < 10000) sim.run(1);
  assert.equal(g[j], code('w'), 'the walker moved east');
  const now = sim.time(), tw = sim.clockAt(j);
  assert.equal(sim.clockAt(i), tq, `q kept its pending time (${tq.toFixed(4)}) across the swap`);
  assert.ok(tw > now && tw - now < 0.2, `the walker has a fresh delay (${(tw - now).toFixed(4)} after the swap at ${now.toFixed(4)})`);
  console.log(`swap moves the clocks: q's pending time ${tq.toFixed(4)} went with it to the walker's old site; the walker restarted (next at +${(tw - now).toFixed(4)})`);
}

// 8. reset_clock(neighbor) restarts a clock whose state does not change
// (models/test/reset_clock.pl): s waits one second (shape 1000) and then
// finishes. A neighbor p pokes it ten times a second with reset_clock, so it
// never gets a whole second and is still waiting at t = 3; q pokes it without
// reset_clock, which changes nothing, and its s finishes like a lone one.
{
  const { spawnSync } = await import('node:child_process'), os = await import('node:os'), path = await import('node:path');
  const out = fs.mkdtempSync(path.join(os.tmpdir(), 'rdc-resetclock-'));
  const r = spawnSync('swipl', ['rdc.pl', '--', 'models/test/reset_clock.pl', out], { encoding: 'utf8' });
  assert.equal(r.status, 0, r.stderr || r.stdout);
  const sim = await load(out); fs.rmSync(out, { recursive: true });
  const { decode } = await import('../runtime/rd_runtime.mjs');
  const code = t => { for (let c = 0n; c < 8n; c++) { try { if (decode(sim.meta.cell_type, c) === t) return c; } catch {} } };
  const N = 30; sim.configure(N, N); sim.seed(3);
  const g = sim.grid(); g.fill(code('empty'));
  const rows = { p: 3, q: 13, none: 23 }, xs = [];
  for (let x = 2; x < N - 2; x += 3) xs.push(x);
  for (const [k, y] of Object.entries(rows)) for (const x of xs) { g[y * N + x] = code('s'); if (k !== 'none') g[(y + 1) * N + x] = code(k); }
  sim.initClocks(); sim.runUntil(3);
  const c = sim.grid(), waiting = y => xs.filter(x => c[y * N + x] === code('s')).length;
  assert.equal(waiting(rows.p), xs.length, 'every s poked with reset_clock is still waiting');
  assert.equal(waiting(rows.q), 0, 'every s poked without reset_clock finished');
  assert.equal(waiting(rows.none), 0, 'every lone s finished');
  console.log(`reset_clock: ${xs.length} of ${xs.length} s cells kept waiting by neighbors that restart their clocks; those poked without it finished on time`);
}

// 9. site reactions under the clocked kernel. models/test/clocked_site.pl:
// a waits one second (shape 1000) and then becomes b by a site reaction,
// once armed. models/test/clocked_release.pl: a clocked chain whose
// monomers decay by a site reaction with release/1; the partners' ports go
// null in the same event, so no port ever dangles.
{
  const { spawnSync } = await import('node:child_process'), os = await import('node:os'), path = await import('node:path');
  const { decode } = await import('../runtime/rd_runtime.mjs');
  const build = async m => {
    const out = fs.mkdtempSync(path.join(os.tmpdir(), 'rdc-clocksite-'));
    const r = spawnSync('swipl', ['rdc.pl', '--', m, out], { encoding: 'utf8' });
    assert.equal(r.status, 0, r.stderr || r.stdout);
    const sim = await load(out); fs.rmSync(out, { recursive: true }); return sim;
  };
  {
    const sim = await build('models/test/clocked_site.pl'), meta = sim.meta;
    assert.equal(meta.kernel.kind, 'clocked');
    const code = t => [0n, 1n].find(c => decode(meta.cell_type, c) === t), N = 20;
    sim.configure(N, N); sim.seed(1); sim.grid().fill(code('a')); sim.initClocks();
    const done = () => [...sim.grid()].filter(c => c === code('b')).length;
    sim.runUntil(0.85); const early = done(); sim.runUntil(1.3); const late = done();
    assert.ok(early <= 2 && late === N * N, `site reactions wait for the delay: ${early} at t = 0.85, ${late} of ${N * N} at t = 1.3`);
    console.log(`clocked site reactions: ${early} of ${N * N} cells changed before their one-second delay, all ${late} by t = 1.3`);
  }
  {
    const sim = await build('models/test/clocked_release.pl'), meta = sim.meta;
    const names = new Map(), byName = new Map();
    for (let c = 0n; c < 1n << BigInt(meta.state_bits); c++) { let t; try { t = decode(meta.cell_type, c); } catch { continue; } names.set(c, t); byName.set(t, c); }
    const N = 24, offs = meta.world.neighbours, dirOf = (dx, dy) => offs.findIndex(([x, y]) => x === dx && y === dy), opp = d => dirOf(-offs[d][0], -offs[d][1]);
    const nbr = (i, d) => ((Math.floor(i / N) + offs[d][1] + N) % N) * N + ((i % N) + offs[d][0] + N) % N;
    const ports = c => { const m = /^m\((\w+),(\w+)\)$/.exec(names.get(c)); return m ? { in: m[1] === 'null' ? null : +m[1], out: m[2] === 'null' ? null : +m[2] } : null; };
    sim.configure(N, N); sim.seed(2); const g = sim.grid(); g.fill(byName.get('empty'));
    let n = 0;
    for (let y = 3; y < N; y += 6) for (let x = 4; x < 12; x++) { g[y * N + x] = byName.get(`m(${x > 4 ? dirOf(-1, 0) : 'null'},${x < 11 ? dirOf(1, 0) : 'null'})`); n++; }
    sim.initClocks(); let dangling = 0;
    for (let k = 1; k <= 40; k++) {
      sim.runUntil(k * 0.1); const c = sim.grid();
      for (let i = 0; i < N * N; i++) { const p = ports(c[i]); if (!p) continue;
        for (const [e, b] of [['out', 'in'], ['in', 'out']]) if (p[e] !== null && ports(c[nbr(i, p[e])])?.[b] !== opp(p[e])) dangling++; }
    }
    const left = [...sim.grid()].filter(c => ports(c)).length;
    assert.equal(dangling, 0, 'no port dangles');
    assert.ok(left < n && left > 0, `monomers decayed (${left} of ${n} left)`);
    console.log(`clocked release: ${n - left} of ${n} monomers decayed by t = 4 with no port dangling at any of 40 checks`);
  }
}

// 10. time-dependent site rates, thinned against their bound, on the
// uniformized kernel (models/test/site_daily.pl) and the clocked kernel
// (site_daily_clocked.pl): a, which declares no clock, is still a with
// probability exp(-F(t)), F(t) = 0.2 t + (1 / pi) sin(pi t / 5); w, armed
// after a one-second delay, with exp(-(F(t) - F(1))). A declared clock may
// not read a basis function (reject_clock_basis.pl).
{
  const { spawnSync } = await import('node:child_process'), os = await import('node:os'), path = await import('node:path');
  const { decode } = await import('../runtime/rd_runtime.mjs');
  const build = async m => {
    const out = fs.mkdtempSync(path.join(os.tmpdir(), 'rdc-sitedaily-'));
    const r = spawnSync('swipl', ['rdc.pl', '--', m, out], { encoding: 'utf8' });
    assert.equal(r.status, 0, r.stderr || r.stdout);
    const sim = await load(out); fs.rmSync(out, { recursive: true }); return sim;
  };
  const F = t => 0.2 * t + (1 / Math.PI) * Math.sin(Math.PI * t / 5);
  for (const [m, kind] of [['models/test/site_daily.pl', 'uniformized'], ['models/test/site_daily_clocked.pl', 'clocked']]) {
    const sim = await build(m), meta = sim.meta, N = 96;
    assert.equal(meta.kernel.kind, kind, m);
    const codes = [0n, 1n, 2n, 3n].filter(c => { try { decode(meta.cell_type, c); return true; } catch { return false; } });
    const code = t => codes.find(c => decode(meta.cell_type, c) === t), hasW = code('w') !== undefined;
    sim.configure(N, N); sim.seed(7); const g = sim.grid();
    for (let i = 0; i < N * N; i++) g[i] = hasW && i >= N * N / 2 ? code('w') : code('a');
    sim.initClocks();
    const fr = [], n = hasW ? N * N / 2 : N * N;
    for (const t of [1, 2.5, 5, 7.5]) {
      sim.runUntil(t);
      const c = sim.grid(), count = s => [...c].filter(x => x === code(s)).length / n;
      const fa = count('a'), ea = Math.exp(-F(t));
      assert.ok(Math.abs(fa - ea) < 0.025, `${m}: at t = ${t} a fraction ${fa.toFixed(4)} still a, exact ${ea.toFixed(4)}`);
      let line = `${t}: a ${fa.toFixed(3)} (${ea.toFixed(3)})`;
      if (hasW && t > 1) {
        const fw = count('w'), ew = Math.exp(-(F(t) - F(1)));
        assert.ok(Math.abs(fw - ew) < 0.025, `${m}: at t = ${t} a fraction ${fw.toFixed(4)} still w, exact ${ew.toFixed(4)}`);
        line += `, w ${fw.toFixed(3)} (${ew.toFixed(3)})`;
      }
      fr.push(line);
    }
    console.log(`daily site rate, ${kind} kernel: still unchanged ${fr.join('; ')}`);
  }
  const r = spawnSync('swipl', ['rdc.pl', '--', 'models/test/reject_clock_basis.pl', fs.mkdtempSync(path.join(os.tmpdir(), 'rdc-rej-'))], { encoding: 'utf8' });
  assert.ok(r.status === 1 && /clock_depends_on_time_basis/.test(r.stderr), r.stderr);
  console.log('a declared clock that reads a basis function is rejected (clock_depends_on_time_basis)');
}

// 11. per-direction bounds of merged units (models/test/dir_merged.pl): with
// dispatch on A's tag alone (--dispatch=a), the drain's orthogonal rules merge
// into a unit keyed on the lowest direction bit only. The clocked kernel
// must run them in all four orthogonal directions: each neighbor of a drain
// is wet half of the time under every kernel (it was 0.13 when only
// direction 0 kept its bound).
{
  const { spawnSync } = await import('node:child_process'), os = await import('node:os'), path = await import('node:path');
  const { decode } = await import('../runtime/rd_runtime.mjs');
  const out = fs.mkdtempSync(path.join(os.tmpdir(), 'rdc-dirmerged-'));
  const r = spawnSync('swipl', ['rdc.pl', '--', 'models/test/dir_merged.pl', out, '--dispatch=a'], { encoding: 'utf8' });
  assert.equal(r.status, 0, r.stderr || r.stdout);
  const meta = JSON.parse(fs.readFileSync(`${out}/model.json`)), bytes = fs.readFileSync(`${out}/model.wasm`);
  fs.rmSync(out, { recursive: true });
  const code = t => { for (let c = 0n; c < 64n; c++) { try { if (decode(meta.cell_type, c) === t) return c; } catch {} } };
  const line = [];
  for (const kernel of ['uniformized', 'clocked']) {
    const sim = await instantiate(bytes, meta), N = 30; sim.configure(N, N); sim.seed(1); sim.setKernel(kernel);
    const g = sim.grid(); g.fill(code('floor'));
    const drains = []; for (let y = 3; y < N; y += 6) for (let x = 3; x < N; x += 6) { g[y * N + x] = code('fixed(drain)'); drains.push(y * N + x); }
    sim.initClocks(); let hits = 0, tot = 0;
    for (let k = 1; k <= 400; k++) { sim.runUntil(10 + k * 0.5); const c = sim.grid();
      for (const i of drains) for (const d of [1, -1, N, -N]) { tot++; if (c[i + d] === code('puddle')) hits++; } }
    const f = hits / tot;
    assert.ok(Math.abs(f - 0.5) < 0.06, `${kernel}: a drain's neighbors wet ${f.toFixed(3)} of the time, expected 0.5`);
    line.push(`${kernel} ${f.toFixed(3)}`);
  }
  console.log(`merged direction bits: a drain's orthogonal neighbors wet ${line.join(', ')} of the time (0.5)`);
}
