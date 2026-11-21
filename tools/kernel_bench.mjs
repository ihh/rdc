// Simulated time per wall-clock second of a switching module under each of
// its kernels, forced, and under 'auto':
//   node tools/kernel_bench.mjs DIR... [--n=256] [--secs=3] [--json=FILE]
// The grid starts from init/2 (or uniform states); each run warms up for a
// quarter of the measuring time, then measures. Also reports attempts (events
// for the tree kernels) per second, the fraction that changed the grid, and,
// under 'auto', the kernel in use at the end and the number of switches.
import fs from 'node:fs';
import { instantiate, randomState, Simulation } from '../runtime/rd_runtime.mjs';
const args = process.argv.slice(2), opt = (k, d) => args.find(a => a.startsWith(`--${k}=`))?.split('=')[1] ?? d;
const N = +opt('n', 256), secs = +opt('secs', 3), out = [];
for (const dir of args.filter(a => !a.startsWith('--'))) {
  const meta = JSON.parse(fs.readFileSync(`${dir}/model.json`)), bytes = fs.readFileSync(`${dir}/model.wasm`);
  const kernels = meta.kernel?.kind === 'switching' ? [...Simulation.KERNELS, 'auto'] : [meta.kernel?.kind ?? '?'];
  const row = { model: dir.split('/').pop(), cells: N * N };
  for (const k of kernels) {
    const sim = await instantiate(bytes, meta);
    sim.configure(N, N); sim.seed(7);
    if (k === 'direct' && !sim.x.run_direct) { row[k] = null; continue; }
    if (sim.switching) sim.setKernel(k);
    let x = 99; const rnd = () => (x = (x * 1103515245 + 12345) % 2147483648) / 2147483648;
    const init = meta.init || [], tot = init.reduce((s, e) => s + e.weight, 0), g = sim.grid();
    for (let i = 0; i < g.length; i++) {
      if (!init.length) { g[i] = randomState(meta.cell_type, rnd); continue; }
      let u = rnd() * tot, j = 0; while (u > init[j].weight && j < init.length - 1) u -= init[j++].weight;
      g[i] = BigInt(init[j].code);
    }
    const chunk = 1 << 16, timed = s => { const t0 = performance.now(); while (performance.now() - t0 < 1000 * s && sim.time() < Infinity) sim.run(chunk); };
    timed(secs / 4);
    const s0 = sim.time(), a0 = sim.attempts, e0 = sim.events, w0 = performance.now();
    timed(secs);
    const dw = (performance.now() - w0) / 1000, ds = sim.time() - s0, da = sim.attempts - a0, de = sim.events - e0;
    row[k] = { sim_per_s: ds / dw, attempts_per_s: da / dw, accept: da ? de / da : 0,
               ...(k === 'auto' ? { final: sim.active, switches: sim.switches } : {}) };
  }
  out.push(row);
  const f = v => v == null ? '-'.padStart(10) : v.sim_per_s.toPrecision(3).padStart(10);
  console.log(`${row.model.padEnd(18)} ` + kernels.map(k => `${k} ${f(row[k])}`).join('  ') +
              (row.auto ? `  [auto ends ${row.auto.final}, ${row.auto.switches} switches]` : ''));
  console.log(''.padEnd(19) + kernels.filter(k => row[k]).map(k => `${k} ${(row[k].attempts_per_s / 1e6).toFixed(1)}M/s acc ${row[k].accept.toFixed(3)}`).join('  '));
}
const js = opt('json', null); if (js) fs.writeFileSync(js, JSON.stringify(out, null, 1));
