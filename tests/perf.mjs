// Worst-case vs measured cost per attempt, along real trajectories.
//   node tests/perf.mjs MODEL...       (needs out/MODEL and out/MODEL-prof)
//
// Mean-field reasoning about the mean cost is unreliable for these systems:
// clumping changes which (A,B) pairs are adjacent, so the cost distribution is
// measured, per time window, from several kinds of initial condition. The
// static certificate must bound every observed attempt (checked).
import fs from 'node:fs';
import assert from 'node:assert/strict';
import { instantiate, randomState, readProfile, resetProfile } from '../runtime/rd_runtime.mjs';

const load = async d => instantiate(fs.readFileSync(`${d}/model.wasm`), JSON.parse(fs.readFileSync(`${d}/model.json`)));
const N = Number(process.env.N || 128), WINDOWS = Number(process.env.WINDOWS || 4), SWEEPS = Number(process.env.SWEEPS || 25);

function lcg(seed) { let z = seed >>> 0; return () => ((z = (Math.imul(z, 1664525) + 1013904223) >>> 0) / 4294967296); }
const scenarios = {
  uniform: (sim, rnd) => { const g = sim.grid(); for (let i = 0; i < g.length; i++) g[i] = randomState(sim.meta.cell_type, rnd); },
  // a few large blobs, each one random state: adjacent pairs are mostly equal
  clumped: (sim, rnd) => {
    const K = 6, pts = Array.from({ length: K }, () => [rnd() * N, rnd() * N, randomState(sim.meta.cell_type, rnd)]);
    const g = sim.grid();
    for (let y = 0; y < N; y++) for (let x = 0; x < N; x++) {
      let best = 0, bd = 1e9;
      pts.forEach(([px, py], k) => { const dx = Math.min(Math.abs(x - px), N - Math.abs(x - px)), dy = Math.min(Math.abs(y - py), N - Math.abs(y - py)); const d = dx * dx + dy * dy; if (d < bd) { bd = d; best = k; } });
      g[y * N + x] = pts[best][2];
    }
  },
  // one state everywhere, with sparse random speckle
  sparse: (sim, rnd) => { const g = sim.grid(), bg = randomState(sim.meta.cell_type, rnd); for (let i = 0; i < g.length; i++) g[i] = rnd() < 0.02 ? randomState(sim.meta.cell_type, rnd) : bg; }
};

for (const m of process.argv.slice(2)) {
  const fast = await load(`out/${m}`), prof = await load(`out/${m}-prof`);
  const cert = prof.meta.certificate.total_worst_case_per_attempt;
  console.log(`\n${m}: certified worst case ${cert} instrs/attempt (attempt ${prof.meta.certificate.attempt_worst_case} + overhead ${prof.meta.certificate.per_attempt_overhead}); M = ${prof.M}`);
  console.log('  scenario  window   time   mean   p50   p99  p99.9   max   accepted   M attempts/s');
  let worstSeen = 0;
  for (const [name, init] of Object.entries(scenarios)) {
    for (const sim of [fast, prof]) { sim.configure(N, N); sim.seed(11); init(sim, lcg(5)); }
    // (KERNEL=uniformized: the fast build runs the profiling build's kernel,
    // for timing one against the other's counts)
    if (process.env.KERNEL && fast.switching) fast.setKernel(process.env.KERNEL);
    for (let w = 0; w < WINDOWS; w++) {
      const n = SWEEPS * N * N;
      resetProfile(prof);
      const ev = prof.run(n);
      const t0 = performance.now(); fast.run(n); const dt = (performance.now() - t0) / 1000;
      const p = readProfile(prof);
      worstSeen = Math.max(worstSeen, p.max);
      console.log(`  ${name.padEnd(9)} ${String(w).padStart(5)} ${prof.time().toFixed(1).padStart(7)} ${p.mean.toFixed(1).padStart(6)} ${String(p.p50).padStart(5)} ${String(p.p99).padStart(5)} ${String(p.p999).padStart(6)} ${String(p.max).padStart(5)}   ${(100 * ev / n).toFixed(1).padStart(6)}%   ${(n / dt / 1e6).toFixed(1).padStart(8)}`);
      assert.ok(p.max <= cert, `observed ${p.max} > certificate ${cert}`);
    }
  }
  console.log(`  worst observed ${worstSeen} <= certificate ${cert} (${(100 * worstSeen / cert).toFixed(0)}%)`);
}
