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
function args(t) {                                            // top-level args of f(...)
  const out = []; let d = 0, st = t.indexOf('(') + 1;
  for (let i = st; i < t.length - 1; i++) {
    const c = t[i]; if (c === '(') d++; else if (c === ')') d--;
    else if (c === ',' && d === 0) { out.push(t.slice(st, i)); st = i + 1; }
  }
  out.push(t.slice(st, t.length - 1)); return out;
}
function info(code) {
  let v = cache.get(code); if (v) return v;
  const [G, O, P, S = 'none'] = args(decode(meta.cell_type, code));   // c(G,O,P[,S])
  const p = O.startsWith('p(') ? args(O) : null, pl = P.startsWith('plant(') ? args(P) : null;
  v = { cave: G === 'cave', wall: O === 'wall', person: !!p, portal: O.startsWith('portal'), tribe: p ? +p[0] : -1,
        prof: p ? p[1] : '', energy: p ? +p[2] : 0, cargo: p ? +p[4] : 0, plant: !!pl, stock: pl ? +pl[1] : 0,
        scent: S !== 'none' };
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
  console.log('     t  cave% interf  plant%  stock scent%    pop tribes eff  segr  farm% build%  energy walls rooms inroom portals  M ev/s');
  let next = 0, events = 0, wall = 0;
  while (true) {
    const g = sim.grid(); let cave = 0, iface = 0, scent = 0, same = 0, pairs = 0, plants = 0, stock = 0, pop = 0, portals = 0, e = 0, farm = 0, cargo = 0;
    const tr = new Array(8).fill(0);
    for (let i = 0; i < g.length; i++) {
      const v = info(g[i]);
      if (v.cave) cave++;
      const right = info(g[(i % N === N - 1) ? i - N + 1 : i + 1]), down = info(g[(i + N) % g.length]);
      if (v.cave !== right.cave) iface++; if (v.cave !== down.cave) iface++;
      if (v.scent) scent++;
      if (v.person) for (const w of [right, down]) if (w.person) { pairs++; if (w.tribe === v.tribe) same++; }
      if (v.plant) { plants++; stock += v.stock; }
      if (v.portal) portals++;
      if (v.person) { pop++; tr[v.tribe]++; e += v.energy; if (v.prof === 'farmer') { farm++; cargo += v.cargo; } }
    }
    const alive = tr.filter(x => x > 0).length;
    const H = pop ? -tr.filter(x => x).reduce((a, x) => a + (x / pop) * Math.log(x / pop), 0) : 0;
    const t = sim.time();
    // enclosures: connected open ground (cave without a wall; 4-neighbour, torus); a room is a
    // component of at most 100 cells with at least half its solid boundary wall
    const comp = new Int32Array(g.length).fill(-1); let rooms = 0, inroom = 0, walls = 0, build = 0;
    for (let i = 0; i < g.length; i++) { const v = info(g[i]); if (v.wall) walls++; if (v.person && v.prof === 'builder') build++; }
    for (let i0 = 0; i0 < g.length; i0++) {
      if (comp[i0] >= 0 || !info(g[i0]).cave || info(g[i0]).wall) continue;
      const stack = [i0]; comp[i0] = i0; let size = 0, wb = 0, sb = 0, people = 0;
      while (stack.length) {
        const i = stack.pop(); size++; if (info(g[i]).person) people++;
        const x = i % N, y = (i - x) / N;
        for (const j of [y * N + (x + 1) % N, y * N + (x + N - 1) % N, ((y + 1) % N) * N + x, ((y + N - 1) % N) * N + x]) {
          const w = info(g[j]);
          if (w.cave && !w.wall) { if (comp[j] < 0) { comp[j] = i0; stack.push(j); } } else { sb++; if (w.wall) wb++; }
        }
      }
      if (size <= 100 && sb && wb >= sb / 2) { rooms++; inroom += people; }
    }
    // segregation: same-tribe share of adjacent person pairs over the share expected from random mixing
    const exp2 = pop ? tr.reduce((a, x) => a + (x / pop) ** 2, 0) : 0;
    const segr = pairs && exp2 ? (same / pairs) / exp2 : 0;
    console.log(`${t.toFixed(0).padStart(6)} ${(100 * cave / g.length).toFixed(1).padStart(6)} ${(iface / (2 * g.length)).toFixed(3).padStart(6)} ${(cave ? 100 * plants / cave : 0).toFixed(1).padStart(7)} ${(plants ? stock / plants : 0).toFixed(2).padStart(6)} ${(cave ? 100 * scent / cave : 0).toFixed(0).padStart(6)} ${String(pop).padStart(6)} ${String(alive).padStart(6)} ${Math.exp(H).toFixed(1).padStart(4)} ${segr.toFixed(2).padStart(5)} ${(pop ? 100 * farm / pop : 0).toFixed(0).padStart(6)} ${(pop ? 100 * build / pop : 0).toFixed(0).padStart(6)} ${(pop ? e / pop : 0).toFixed(1).padStart(7)} ${String(walls).padStart(5)} ${String(rooms).padStart(5)} ${String(inroom).padStart(6)} ${String(portals).padStart(7)}  ${wall ? (events / wall / 1e3).toFixed(2) : '-'}`);
    if (t >= TEND) { summary.push({ seed: s, pop, alive, eff: Math.exp(H), cave: cave / g.length, segr, farm: pop ? farm / pop : 0, walls, rooms }); break; }
    next += EVERY;
    const t0 = performance.now();
    while (sim.time() < next) { sim.run(65536); events += 65536; }
    wall += performance.now() - t0;
  }
}
console.log('\nsummary at t=' + TEND + ': ' + summary.map(x => `seed ${x.seed}: pop ${x.pop}, ${x.alive} tribes (eff ${x.eff.toFixed(2)}), cave ${(100 * x.cave).toFixed(0)}%, segregation ${x.segr.toFixed(2)}, farmers ${(100 * x.farm).toFixed(0)}%, ${x.walls} walls, ${x.rooms} rooms`).join('; '));
