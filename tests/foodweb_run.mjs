// Lattice versus mean field and pair approximation for a small model.
//   node tests/foodweb_run.mjs OUTDIR MF.json [N=128] [TEND=400] [SEEDS=2]
// OUTDIR holds the compiled model; MF.json is written by
//   python3 tools/meanfield.py X_mf.json --pair --json=MF.json
// Runs the lattice and a shuffled control (the grid is randomly permuted
// every 0.05 time units, removing neighbour correlations, so it should
// follow mean field). Reports, for each layer value (states c(A,B,...) are
// summed per field), the mean over the second half of the run; with the
// half-range in brackets for the lattice; and a clumping index (probability
// a neighbour shares the value, over its density: 1 = random).
import fs from 'node:fs';
import { instantiate, decode } from '../runtime/rd_runtime.mjs';
const [dir, mfFile, Ns = '128', Ts = '400', Ss = '2'] = process.argv.slice(2);
const N = +Ns, TEND = +Ts, SEEDS = +Ss;
const meta = JSON.parse(fs.readFileSync(`${dir}/model.json`));
const mf = JSON.parse(fs.readFileSync(mfFile));
const sim = await instantiate(fs.readFileSync(`${dir}/model.wasm`), meta);
const init = meta.init, tot = init.reduce((a, b) => a + b.weight, 0);
const names = mf.states, S = names.length;

// layer values: c(a,b) -> field 1 value a, field 2 value b; atoms are their own layer
function fields(name) {
  const m = name.match(/^\w+\((.*)\)$/); if (!m) return [name];
  const out = []; let d = 0, st = 0; const t = m[1];
  for (let i = 0; i < t.length; i++) { const c = t[i]; if (c === '(') d++; else if (c === ')') d--; else if (c === ',' && !d) { out.push(t.slice(st, i)); st = i + 1; } }
  out.push(t.slice(st)); return out;
}
const labels = [], stateLabels = names.map(n => fields(n).map((v, f) => { const l = `${f + 1}:${v}`; if (!labels.includes(l)) labels.push(l); return labels.indexOf(l); }));
const L = labels.length;
const marg = vec => { const m = new Float64Array(L); vec.forEach((p, s) => stateLabels[s].forEach(l => m[l] += p)); return m; };

const codeIdx = new Map();
const idxOf = code => { let i = codeIdx.get(code); if (i === undefined) { i = names.indexOf(decode(meta.cell_type, code)); codeIdx.set(code, i); } return i; };
function lcg(seed) { let z = seed >>> 0; return () => ((z = (Math.imul(z, 1664525) + 1013904223) >>> 0) / 4294967296); }

function run(seed, shuffled) {
  sim.configure(N, N); sim.seed(7000 + seed);
  const r = lcg(seed * 7919 + (shuffled ? 1 : 0)), g = sim.grid();
  for (let i = 0; i < g.length; i++) { let x = r() * tot; for (const c of init) { x -= c.weight; if (x < 0) { g[i] = BigInt(c.code); break; } } }
  const series = [], clump = new Float64Array(L); let clumpN = 0;
  const step = shuffled ? 0.05 : 1, perUnit = N * N * sim.deg * sim.M;
  let next = 0, lastRecord = -1;
  while (sim.time() < TEND) {
    next += step;
    sim.run(Math.max(1, Math.round((next - sim.time()) * perUnit)));
    if (shuffled) { const h = sim.grid(); for (let i = h.length - 1; i > 0; i--) { const j = Math.floor(r() * (i + 1)); const t = h[i]; h[i] = h[j]; h[j] = t; } }
    const t = sim.time();
    if (Math.floor(t) > lastRecord) {
      lastRecord = Math.floor(t);
      const h = sim.grid(), c = new Float64Array(L), same = new Float64Array(L);
      for (let i = 0; i < h.length; i++) {
        const a = stateLabels[idxOf(h[i])], b = stateLabels[idxOf(h[(i % N === N - 1) ? i - N + 1 : i + 1])];
        a.forEach((l, f) => { c[l]++; if (b[f] === l) same[l]++; });
      }
      for (let l = 0; l < L; l++) c[l] /= h.length;
      series.push(c);
      if (t > TEND / 2) { for (let l = 0; l < L; l++) if (c[l] > 0) clump[l] += same[l] / h.length / (c[l] * c[l]); clumpN++; }
    }
  }
  const late = series.slice(Math.floor(series.length / 2));
  const mean = labels.map((_, l) => late.reduce((a, c) => a + c[l], 0) / late.length);
  const half = labels.map((_, l) => (Math.max(...late.map(c => c[l])) - Math.min(...late.map(c => c[l]))) / 2);
  const extinct = labels.filter((_, l) => series[series.length - 1][l] === 0);
  return { mean, half, extinct, clump: Array.from(clump, v => clumpN ? v / clumpN : 0) };
}
const mfM = marg(mf.trajectory_mean), paM = mf.pair ? marg(mf.pair.mean) : null;
const cols = [];
for (let seed = 1; seed <= SEEDS; seed++) for (const shuffled of [false, true]) {
  const t0 = performance.now(), res = run(seed, shuffled);
  cols.push({ name: `${shuffled ? 'shuffled' : 'lattice'} ${seed}`, secs: (performance.now() - t0) / 1000, ...res, shuffled });
}
console.log(`${meta.source}: ${N}x${N}, means over t = ${TEND / 2} to ${TEND}`);
console.log('layer value'.padEnd(18) + 'mean field'.padStart(11) + (paM ? 'pair appr.'.padStart(11) : '') + cols.map(c => c.name.padStart(c.shuffled ? 11 : 22)).join('') + '   clumping (lattice 1)');
labels.forEach((lab, l) => {
  let line = lab.padEnd(18) + mfM[l].toFixed(3).padStart(11) + (paM ? paM[l].toFixed(3).padStart(11) : '');
  for (const c of cols) line += c.shuffled ? c.mean[l].toFixed(3).padStart(11) : `${c.mean[l].toFixed(3)} (${c.half[l].toFixed(3)})`.padStart(22);
  console.log(line + cols[0].clump[l].toFixed(2).padStart(12));
});
for (const c of cols) if (c.extinct.length) console.log(`${c.name}: extinct ${c.extinct.join(', ')}`);
console.log(cols.map(c => `${c.name} ${c.secs.toFixed(1)} s`).join(', '));
