// Collect distinct ordered neighbour pairs (A,B) that occur along simulated
// trajectories, for differential testing on realistic inputs.
//   node tests/harvest.mjs MODEL [MAXPAIRS]   -> out/MODEL/harvest.json
import fs from 'node:fs';
import { instantiate, randomState } from '../runtime/rd_runtime.mjs';
const [m, maxPairs = '4000'] = process.argv.slice(2);
const sim = await instantiate(fs.readFileSync(`out/${m}/model.wasm`), JSON.parse(fs.readFileSync(`out/${m}/model.json`)));
const N = 64, pairs = new Set(), limit = Number(maxPairs);
let z = 77; const rnd = () => ((z = (Math.imul(z, 1664525) + 1013904223) >>> 0) / 4294967296);
for (const topo of ['vn', 'hex', 'moore']) {
  for (const sparse of [false, true]) {
    sim.configure(N, N, topo); sim.seed(pairs.size + 1);
    const g0 = sim.grid(), bg = randomState(sim.meta.cell_type, rnd);
    for (let i = 0; i < g0.length; i++) g0[i] = !sparse || rnd() < 0.1 ? randomState(sim.meta.cell_type, rnd) : bg;
    for (let snap = 0; snap < 8; snap++) {
      sim.run(20 * N * N);
      const g = sim.grid();
      for (let k = 0; k < 200; k++) {
        const x = Math.floor(rnd() * N), y = Math.floor(rnd() * N);
        const dirs = [[1, 0], [-1, 0], [0, 1], [0, -1], [1, 1], [-1, -1], [1, -1], [-1, 1]];
        const [dx, dy] = dirs[Math.floor(rnd() * sim.deg)];
        const a = g[y * N + x], b = g[((y + dy + N) % N) * N + (x + dx + N) % N];
        pairs.add(`${a},${b}`);
      }
    }
  }
}
const list = [...pairs].slice(0, limit).map(s => s.split(','));
fs.writeFileSync(`out/${m}/harvest.json`, JSON.stringify(list));
console.log(`${m}: harvested ${list.length} distinct pairs from trajectories`);
