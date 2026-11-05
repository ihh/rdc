// Shelter experiment: the same number of huts laid out compactly, as small
// villages, or scattered, or none at all.
//   node tests/settle_run.mjs OUTDIR [N=128] [TEND=1500] [SEEDS=2] [LAYOUTS=compact,villages,scattered,none]
// Huts cover about 6% of the grid. Starting state: deer on 20% and wolves on
// 5% of wild cells, 400 outbound gatherers on random hut cells (random cells when
// there are no huts). Reports per layout, averaged over the second half of
// the run and over seeds: gatherers, hunters, wolves, deer, the share of
// people standing in huts, and where hunters are (in huts, on the home
// gradient band L = 1..3, or beyond it at L = 0). 'extinct' counts seeds in
// which all people died.
import fs from 'node:fs';
import { instantiate, decode } from '../runtime/rd_runtime.mjs';
const [dir, Ns = '128', Ts = '1500', Ss = '2', Ls = 'compact,villages,scattered,none'] = process.argv.slice(2);
const N = +Ns, TEND = +Ts, SEEDS = +Ss, LAYOUTS = Ls.split(',');
const meta = JSON.parse(fs.readFileSync(`${dir}/model.json`));
const sim = await instantiate(fs.readFileSync(`${dir}/model.wasm`), meta);
const codeOf = new Map(), info = new Map();
for (let c = 0; c < 4096; c++) {
  let t; try { t = decode(meta.cell_type, BigInt(c)); } catch { continue; }
  const m = t.match(/^c\((hut|wild\((\d)\)),(.*)\)$/); if (!m) continue;
  codeOf.set(t, BigInt(c));
  info.set(c, { hut: m[1] === 'hut', level: m[1] === 'hut' ? 4 : +m[2], animal: m[3] });
}
const code = t => { const c = codeOf.get(t); if (c === undefined) throw new Error('no state ' + t); return c; };
function lcg(seed) { let z = seed >>> 0; return () => ((z = (Math.imul(z, 1664525) + 1013904223) >>> 0) / 4294967296); }

function huts(layout, r) {
  const h = new Uint8Array(N * N), target = Math.round(0.0625 * N * N);
  if (layout === 'compact') { const s = Math.round(Math.sqrt(target)), o = (N - s) >> 1; for (let y = 0; y < s; y++) for (let x = 0; x < s; x++) h[(o + y) * N + o + x] = 1; }
  if (layout === 'villages') { const s = Math.round(Math.sqrt(target / 16)), step = N / 4; for (let by = 0; by < 4; by++) for (let bx = 0; bx < 4; bx++) for (let y = 0; y < s; y++) for (let x = 0; x < s; x++) h[Math.floor(by * step + step / 2 - s / 2 + y) * N + Math.floor(bx * step + step / 2 - s / 2 + x)] = 1; }
  if (layout === 'scattered') { let n = 0; while (n < target) { const i = Math.floor(r() * N * N); if (!h[i]) { h[i] = 1; n++; } } }
  return h;
}
function run(layout, seed) {
  sim.configure(N, N); sim.seed(9000 + seed);
  const r = lcg(seed * 104729 + layout.length), g = sim.grid(), h = huts(layout, r);
  const hutCells = [];
  for (let i = 0; i < g.length; i++) {
    if (h[i]) { g[i] = code('c(hut,none)'); hutCells.push(i); continue; }
    const x = r(); g[i] = code(x < 0.2 ? 'c(wild(0),deer)' : x < 0.25 ? 'c(wild(0),wolf)' : 'c(wild(0),none)');
  }
  for (let k = 0; k < 400; k++) {
    const i = hutCells.length ? hutCells[Math.floor(r() * hutCells.length)] : Math.floor(r() * g.length);
    g[i] = code(h[i] ? 'c(hut,gatherer(out))' : 'c(wild(0),gatherer(out))');
  }
  const perUnit = N * N * sim.deg * sim.M, rows = [];
  let extinctAt = null;
  for (let t = 10; t <= TEND; t += 10) {
    sim.run(Math.round((t - sim.time()) * perUnit));
    const v = sim.grid(), c = { gatherer: 0, hunter: 0, wolf: 0, deer: 0, inHut: 0, hHut: 0, hBand: 0, hFar: 0 };
    for (let i = 0; i < v.length; i++) {
      const s = info.get(Number(v[i])), a = s.animal;
      if (a.startsWith('gatherer') || a.startsWith('hunter')) { if (s.hut) c.inHut++; }
      if (a.startsWith('gatherer')) c.gatherer++;
      else if (a.startsWith('hunter')) { c.hunter++; if (s.hut) c.hHut++; else if (s.level > 0) c.hBand++; else c.hFar++; }
      else if (a === 'wolf') c.wolf++; else if (a === 'deer') c.deer++;
    }
    rows.push({ t, ...c });
    if (c.gatherer + c.hunter === 0 && extinctAt === null) extinctAt = t;
  }
  return { rows, extinctAt };
}
console.log(`${meta.source}: ${N}x${N}, huts on 6% of cells, t = ${TEND / 2} to ${TEND}, mean over ${SEEDS} seeds`);
console.log('layout'.padEnd(11) + 'gatherers'.padStart(10) + 'hunters'.padStart(9) + 'wolves'.padStart(8) + 'deer'.padStart(7) + 'in huts'.padStart(9) + '   hunters: in huts / band / beyond   extinct');
for (const layout of LAYOUTS) {
  const acc = { gatherer: 0, hunter: 0, wolf: 0, deer: 0, inHut: 0, hHut: 0, hBand: 0, hFar: 0 }; let n = 0, ext = [];
  for (let seed = 1; seed <= SEEDS; seed++) {
    const { rows, extinctAt } = run(layout, seed);
    if (extinctAt !== null) ext.push(extinctAt);
    for (const row of rows.filter(x => x.t > TEND / 2)) { for (const k in acc) acc[k] += row[k]; n++; }
  }
  for (const k in acc) acc[k] /= n;
  const people = acc.gatherer + acc.hunter, hs = acc.hHut + acc.hBand + acc.hFar;
  const pct = x => (100 * x).toFixed(0) + '%';
  console.log(layout.padEnd(11) + acc.gatherer.toFixed(0).padStart(10) + acc.hunter.toFixed(0).padStart(9) + acc.wolf.toFixed(0).padStart(8) + acc.deer.toFixed(0).padStart(7) +
    (people ? pct(acc.inHut / people) : '-').padStart(9) +
    (hs ? `   ${pct(acc.hHut / hs)} / ${pct(acc.hBand / hs)} / ${pct(acc.hFar / hs)}` : '   -').padEnd(38) + (ext.length ? `${ext.length} (t = ${ext.join(', ')})` : '0'));
}
