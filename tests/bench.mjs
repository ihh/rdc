// Throughput: attempted bond updates per second on a 256x256 grid.
import fs from 'node:fs';
import { instantiate, randomState } from '../runtime/rd_runtime.mjs';
for (const m of process.argv.slice(2)) {
  const sim = await instantiate(fs.readFileSync(`out/${m}/model.wasm`), JSON.parse(fs.readFileSync(`out/${m}/model.json`)));
  sim.configure(256, 256, 'vn'); sim.seed(1);
  const g = sim.grid(); for (let i = 0; i < g.length; i++) g[i] = randomState(sim.meta.cell_type);
  sim.run(2_000_000);                                    // warm-up
  const n = 30_000_000, t0 = performance.now(); const ev = sim.run(n); const dt = (performance.now() - t0) / 1000;
  console.log(`${m.padEnd(14)} ${(n / dt / 1e6).toFixed(1)} M attempts/s  ` +
              `(${(n / dt / 65536).toFixed(0)} sweeps/s at 256^2; accepted ${(100 * ev / n).toFixed(1)}%; ` +
              `cert ${sim.meta.certificate.total_worst_case_per_attempt} instrs worst case)`);
}
