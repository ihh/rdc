// The Abelian sandpile, models/sandpile.pl (Bak, Tang and Wiesenfeld 1987).
// With its drive off it settles into the pile that whole-cell topplings give,
// cell by cell; driven slowly, its height densities are close to the exact
// ones of the infinite plane.
//   node tests/test_sandpile.mjs OUT OUT_STILL    (OUT_STILL: the drive off)
import fs from 'node:fs';
import assert from 'node:assert/strict';
import { instantiate, decode, encode } from '../runtime/rd_runtime.mjs';

const dirs = { sandpile: process.argv[2], sandpile_still: process.argv[3] };
function lcg(seed) { let s = seed >>> 0; return () => (s = (Math.imul(s, 1664525) + 1013904223) >>> 0) / 4294967296; }
async function board(name, n, seed, at) {
  const meta = JSON.parse(fs.readFileSync(`${dirs[name]}/model.json`));
  const sim = await instantiate(fs.readFileSync(`${dirs[name]}/model.wasm`), meta);
  sim.configure(n, n); sim.seed(seed);
  const codes = new Map(), g = sim.grid();
  const code = t => { if (!codes.has(t)) codes.set(t, encode(meta.cell_type, t)); return codes.get(t); };
  for (let i = 0; i < g.length; i++) { const c = code(at(i % n, Math.floor(i / n))); assert.notEqual(c, null); g[i] = c; }
  const terms = new Map();
  const read = () => [...sim.grid()].map(c => { if (!terms.has(c)) terms.set(c, decode(meta.cell_type, c)); return terms.get(c); });
  return { sim, read };
}
const share = (cells, t) => cells.filter(c => c === t).length / cells.length;

// --- the sandpile, inside a frame of sinks
{
  const N = 66, frame = (x, y) => x === 0 || y === 0 || x === N - 1 || y === N - 1;
  // whole-cell topplings in any order, until every cell holds at most 3
  const topple = h => {
    h = h.slice(); const todo = h.flatMap((v, i) => v > 3 ? [i] : []);
    while (todo.length) {
      const i = todo.pop(); if (h[i] < 4) continue;
      h[i] -= 4; if (h[i] > 3) todo.push(i);
      for (const j of [i - 1, i + 1, i - N, i + N]) if (h[j] >= 0 && ++h[j] > 3) todo.push(j);
    }
    return h;
  };
  for (const [what, height] of [['random heights 0 to 7', r => Math.floor(r() * 8)], ['a flat pile of threes, one grain added', (r, x, y) => x === 20 && y === 31 ? 4 : 3]]) {
    const r = lcg(5), start = [];
    const { sim, read } = await board('sandpile_still', N, 3, (x, y) => { const h = frame(x, y) ? -1 : height(r, x, y); start.push(h); return h < 0 ? 'sink' : `c(${h},0)`; });
    sim.runUntil(200);
    const want = topple(start).map(h => h < 0 ? 'sink' : `c(${h},0)`);
    const wrong = read().filter((c, i) => c !== want[i]).length;
    assert.equal(wrong, 0, `sandpile from ${what}: ${wrong} cells differ from the direct implementation`);
    console.log(`sandpile: from ${what}: all ${N * N} cells as by whole-cell topplings`);
  }
  const r = lcg(6), { sim, read } = await board('sandpile', N, 4, (x, y) => frame(x, y) ? 'sink' : `c(${[1, 2, 2, 3, 3][Math.floor(r() * 5)]},0)`);
  const p = [0, 0, 0, 0]; let n = 0;
  for (let t = 20000; t < 60000; t += 1000) { sim.runUntil(t); const c = read(); for (let h = 0; h < 4; h++) p[h] += share(c, `c(${h},0)`) * N * N / ((N - 2) * (N - 2)); n++; }
  const plane = [0.0736, 0.1739, 0.3063, 0.4462];      // Priezzhev 1994
  p.forEach((v, h) => assert.ok(Math.abs(v / n - plane[h]) < 0.02, `density of height ${h}: ${v / n}, ${plane[h]} on the infinite plane`));
  console.log(`sandpile: driven slowly, densities of heights 0 to 3: ${p.map(v => (v / n).toFixed(3)).join(', ')} (infinite plane ${plane.map(v => v.toFixed(3)).join(', ')})`);
}
