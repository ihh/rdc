// World experiment: geology equilibrium, food, and whether the population
// sustains itself after immigration stops.
//   node tests/world_run.mjs [OUTDIR] [N] [TEND] [SEEDS] [EVERY]
// Columns: open-cave %, interface (fraction of neighbour pairs cave/solid:
// falls as blobs coarsen), plant cover (% of cave), mean plant stock,
// population, tribes alive and effective number (exp Shannon), farmers %,
// mean energy, mean farmer cargo, open portals, events/s.
import fs from 'node:fs';
import { instantiate, decode } from '../runtime/rd_runtime.mjs';
const [dir = 'out/world', Ns = '128', Ts = '600', Ss = '2', Es = '50'] = process.argv.slice(2);
const N = +Ns, TEND = +Ts, SEEDS = +Ss, EVERY = +Es;
const meta = JSON.parse(fs.readFileSync(`${dir}/model.json`));
const sim = await instantiate(fs.readFileSync(`${dir}/model.wasm`), meta);
const cache = new Map();
function info(code) {
  let v = cache.get(code); if (v) return v;
  const t = decode(meta.cell_type, code);                       // c(G,O,P)
  const m = t.match(/^c\((\w+),(none|p\([^)]*\)|portal\([^)]*\)),(.*)\)$/);
  const p = m[2].match(/^p\((\d+),(\w+),(\d+),(\w+),(\d+)\)$/);
  const pl = m[3].match(/^plant\((\d+),(\d+)\)$/);
  v = { cave: m[1] === 'cave', person: !!p, portal: m[2].startsWith('portal'), tribe: p ? +p[1] : -1,
        prof: p ? p[2] : '', energy: p ? +p[3] : 0, cargo: p ? +p[5] : 0, plant: !!pl, stock: pl ? +pl[2] : 0 };
  cache.set(code, v); return v;
}
function lcg(seed) { let z = seed >>> 0; return () => ((z = (Math.imul(z, 1664525) + 1013904223) >>> 0) / 4294967296); }
const init = meta.init, tot = init.reduce((a, b) => a + b.weight, 0);
const summary = [];
for (let s = 1; s <= SEEDS; s++) {
  sim.configure(N, N); sim.seed(1000 + s);
  const r = lcg(s), g0 = sim.grid();
  for (let i = 0; i < g0.length; i++) { let x = r() * tot; for (const c of init) { x -= c.weight; if (x < 0) { g0[i] = BigInt(c.code); break; } } }
  console.log(`\nseed ${s}: ${N}x${N}, portals until t=100`);
  console.log('     t  cave% interf  plant%  stock    pop tribes eff  farm%  energy cargo portals  M ev/s');
  let next = 0, events = 0, wall = 0;
  while (true) {
    const g = sim.grid(); let cave = 0, iface = 0, plants = 0, stock = 0, pop = 0, portals = 0, e = 0, farm = 0, cargo = 0;
    const tr = new Array(8).fill(0);
    for (let i = 0; i < g.length; i++) {
      const v = info(g[i]);
      if (v.cave) cave++;
      const right = info(g[(i % N === N - 1) ? i - N + 1 : i + 1]), down = info(g[(i + N) % g.length]);
      if (v.cave !== right.cave) iface++; if (v.cave !== down.cave) iface++;
      if (v.plant) { plants++; stock += v.stock; }
      if (v.portal) portals++;
      if (v.person) { pop++; tr[v.tribe]++; e += v.energy; if (v.prof === 'farmer') { farm++; cargo += v.cargo; } }
    }
    const alive = tr.filter(x => x > 0).length;
    const H = pop ? -tr.filter(x => x).reduce((a, x) => a + (x / pop) * Math.log(x / pop), 0) : 0;
    const t = sim.time();
    console.log(`${t.toFixed(0).padStart(6)} ${(100 * cave / g.length).toFixed(1).padStart(6)} ${(iface / (2 * g.length)).toFixed(3).padStart(6)} ${(cave ? 100 * plants / cave : 0).toFixed(1).padStart(7)} ${(plants ? stock / plants : 0).toFixed(2).padStart(6)} ${String(pop).padStart(6)} ${String(alive).padStart(6)} ${Math.exp(H).toFixed(1).padStart(4)} ${(pop ? 100 * farm / pop : 0).toFixed(0).padStart(6)} ${(pop ? e / pop : 0).toFixed(1).padStart(7)} ${(farm ? cargo / farm : 0).toFixed(2).padStart(5)} ${String(portals).padStart(7)}  ${wall ? (events / wall / 1e3).toFixed(2) : '-'}`);
    if (t >= TEND) { summary.push({ seed: s, pop, alive, eff: Math.exp(H), cave: cave / g.length }); break; }
    next += EVERY;
    const t0 = performance.now();
    while (sim.time() < next) { sim.run(65536); events += 65536; }
    wall += performance.now() - t0;
  }
}
console.log('\nsummary at t=' + TEND + ': ' + summary.map(x => `seed ${x.seed}: pop ${x.pop}, ${x.alive} tribes (eff ${x.eff.toFixed(2)}), cave ${(100 * x.cave).toFixed(0)}%`).join('; '));
