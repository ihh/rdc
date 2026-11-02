// Bond-selection uniformity: with the counter model every attempt increments
// the source site's visit count, and the neighbour's arrival count. Chi-square
// tests over sites, rows, columns, and over arrivals (which tests directions).
import fs from 'node:fs';
import assert from 'node:assert/strict';
import { instantiate } from '../runtime/rd_runtime.mjs';
const zero = 0n;  // c(0, 0)
// chi-square p-value upper tail via Wilson-Hilferty normal approximation
const chi2z = (x, k) => ((x / k) ** (1 / 3) - (1 - 2 / (9 * k))) / Math.sqrt(2 / (9 * k));
for (const [topo, W, H] of [['vn', 30, 22], ['hex', 31, 18], ['moore', 24, 24]]) {
  const sim = await instantiate(fs.readFileSync(`out/counter-${topo}/model.wasm`), JSON.parse(fs.readFileSync(`out/counter-${topo}/model.json`)));
  const ct = sim.meta.cell_type, alt = ct.alts[0];
  const kOff = BigInt(ct.tag_width + alt.fields[0].offset), dOff = BigInt(ct.tag_width + alt.fields[1].offset);
  sim.configure(W, H); sim.seed(2024); sim.grid().fill(zero);
  const visits = 600 * W * H;          // mean 600 per site (< 1023 cap)
  // arrivals capped at 15: run in batches and harvest
  const arr = new Float64Array(W * H), vis = new Float64Array(W * H);
  const batch = W * H;                 // mean arrivals per batch = 1: P(>=15) ~ 1e-13
  for (let done = 0; done < visits; done += batch) {
    sim.run(batch);
    const g = sim.grid();
    for (let i = 0; i < g.length; i++) {
      const d = Number((g[i] >> dOff) & 15n);
      arr[i] += d; g[i] &= ~(15n << dOff);
    }
  }
  const g = sim.grid();
  for (let i = 0; i < g.length; i++) vis[i] = Number((g[i] >> kOff) & 1023n);
  const total = vis.reduce((a, b) => a + b);
  assert.equal(total, visits);
  const chi = (obs, exp) => obs.reduce((s, o, i) => s + (o - exp[i]) ** 2 / exp[i], 0);
  const flat = n => new Array(n).fill(total / n);
  const rows = Array.from({ length: H }, (_, y) => vis.slice(y * W, y * W + W).reduce((a, b) => a + b));
  const cols = Array.from({ length: W }, (_, x) => rows.length && [...Array(H).keys()].reduce((s, y) => s + vis[y * W + x], 0));
  const tests = { sites: chi2z(chi([...vis], flat(W * H)), W * H - 1),
                  rows: chi2z(chi(rows, flat(H)), H - 1), cols: chi2z(chi(cols, flat(W)), W - 1),
                  arrivals: chi2z(chi([...arr], flat(W * H)), W * H - 1) };
  console.log(topo, W + 'x' + H, Object.entries(tests).map(([k, z]) => `${k} z=${z.toFixed(2)}`).join('  '));
  for (const [k, z] of Object.entries(tests)) assert.ok(Math.abs(z) < 4.5, `${topo} ${k} non-uniform (z=${z})`);
}
