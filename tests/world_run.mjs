// World experiment: does the population sustain itself after immigration
// stops? Runs several seeds and reports, over time: open-cave fraction,
// population, tribes alive and effective number of tribes (exp of Shannon
// entropy), age structure, mean energy, open portals, and events/s.
//   node tests/world_run.mjs [OUTDIR] [N] [TEND] [SEEDS]
import fs from 'node:fs';
import { instantiate, decode } from '../runtime/rd_runtime.mjs';
const [dir = 'out/world', Ns = '128', Ts = '600', Ss = '4'] = process.argv.slice(2);
const N = +Ns, TEND = +Ts, SEEDS = +Ss;
const meta = JSON.parse(fs.readFileSync(`${dir}/model.json`));
const sim = await instantiate(fs.readFileSync(`${dir}/model.wasm`), meta);
// classify codes once (cache by code) into geology / occupant fields
const cache = new Map();
function info(code) {
  let v = cache.get(code); if (v) return v;
  const t = decode(meta.cell_type, code);              // c(G,O)
  const m = t.match(/^c\((\w+),(.*)\)$/), O = m[2];
  const p = O.match(/^p\((\d+),(\w+),(\d+),(\w+)\)$/);
  v = { geo: m[1], person: !!p, portal: O.startsWith('portal'), tribe: p ? +p[1] : -1,
        energy: p ? +p[3] : 0, age: p ? p[4] : '' };
  cache.set(code, v); return v;
}
function lcg(seed) { let z = seed >>> 0; return () => ((z = (Math.imul(z, 1664525) + 1013904223) >>> 0) / 4294967296); }
const init = meta.init, tot = init.reduce((a, b) => a + b.weight, 0);
const summary = [];
for (let s = 1; s <= SEEDS; s++) {
  sim.configure(N, N); sim.seed(1000 + s);
  const r = lcg(s), g = sim.grid();
  for (let i = 0; i < g.length; i++) { let x = r() * tot; for (const c of init) { x -= c.weight; if (x < 0) { g[i] = BigInt(c.code); break; } } }
  console.log(`\nseed ${s}: ${N}x${N}, portals until t=100`);
  console.log('     t   cave%    pop  tribes  eff.tribes  juv/adult/elder %    energy  portals   M ev/s');
  let next = 0, events = 0, wall = 0;
  while (true) {
    const gg = sim.grid(); let cave = 0, pop = 0, portals = 0, e = 0; const tr = new Array(8).fill(0), ages = { juvenile: 0, adult: 0, elder: 0 };
    for (const c of gg) { const v = info(c); if (v.geo === 'cave') cave++; if (v.portal) portals++;
      if (v.person) { pop++; tr[v.tribe]++; e += v.energy; ages[v.age]++; } }
    const alive = tr.filter(x => x > 0).length;
    const H = pop ? -tr.filter(x => x).reduce((a, x) => a + (x / pop) * Math.log(x / pop), 0) : 0;
    const t = sim.time();
    console.log(`${t.toFixed(0).padStart(6)} ${(100 * cave / gg.length).toFixed(1).padStart(6)} ${String(pop).padStart(6)} ${String(alive).padStart(7)} ${Math.exp(H).toFixed(2).padStart(11)}   ${pop ? [ages.juvenile, ages.adult, ages.elder].map(x => (100 * x / pop).toFixed(0)).join('/').padStart(14) : '             -'}   ${(pop ? e / pop : 0).toFixed(1).padStart(7)}  ${String(portals).padStart(7)}   ${wall ? (events / wall / 1e3).toFixed(2) : '-'}`);
    if (t >= TEND) { summary.push({ seed: s, pop, alive, eff: Math.exp(H) }); break; }
    next += 50;
    const t0 = performance.now();
    while (sim.time() < next) { sim.run(65536); events += 65536; }
    wall += performance.now() - t0;
  }
}
console.log('\nsummary at t=' + TEND + ': ' + summary.map(x => `seed ${x.seed}: pop ${x.pop}, ${x.alive} tribes (effective ${x.eff.toFixed(2)})`).join('; '));
