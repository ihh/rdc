import fs from 'node:fs';
import { instantiate, setGridByNames, decode } from '../runtime/rd_runtime.mjs';
// Rule 110 from the surface CRN paper's example (Fig. 5a), imported and
// compiled by make scrn-examples: once the pattern is complete, every row
// must be the Rule 110 successor of the row above.
const D = process.argv[2] || 'out/scrn-examples', b = 'Fig5a-rule_110_manifest';
const meta = JSON.parse(fs.readFileSync(`${D}/${b}/model.json`));
const sim = await instantiate(fs.readFileSync(`${D}/${b}/model.wasm`), meta);
const g = JSON.parse(fs.readFileSync(`${D}/${b}.grid.json`));
let bad = 0, rowsChecked = 0;
for (const seed of [1, 2, 3, 4, 5]) {
  sim.configure(g.width, g.height); sim.seed(seed); sim.setTime(0); setGridByNames(sim, g.grid);
  sim.run(50_000_000);
  const n = [...sim.grid()].map(c => decode(meta.cell_type, c)), W = g.width;
  const rows = []; for (let y = 0; y < g.original_height; y++) rows.push(n.slice(y * W, y * W + g.original_width));
  if (seed === 1) { const kinds = new Set(n); console.log('final states:', [...kinds].slice(0, 30).join(' ')); }
  const bit = s => /^_?[01]/.test(s) ? +s.replace('_', '')[0] : null;
  for (let y = 1; y < rows.length; y++) {
    const p = rows[y - 1].map(bit), c = rows[y].map(bit);
    if (c.slice(1, -1).some(v => v === null)) continue;
    rowsChecked++;
    for (let x = 2; x < p.length - 2; x++) {
      if ([p[x - 1], p[x], p[x + 1]].includes(null)) continue;
      const idx = p[x - 1] * 4 + p[x] * 2 + p[x + 1], want = (110 >> idx) & 1;
      if (c[x] !== want) bad++;
    }
  }
}
if (bad || rowsChecked < 200) { console.log(`FAILED`); process.exitCode = 1; }
console.log(`rule 110: ${rowsChecked} completed rows checked over 5 seeds, ${bad} cells disagree with rule 110`);
