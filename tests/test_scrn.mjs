// Surface CRN import (tools/scrn_import.pl): rate syntax and semantics, the
// timing of one bimolecular reaction, and hex adjacency with and without
// wrap. Models are imported from models/scrn/*.txt into out/scrn (make scrn).
import fs from 'node:fs';
import assert from 'node:assert/strict';
import { instantiate, decode, setGridByNames } from '../runtime/rd_runtime.mjs';

async function load(name) {
  const dir = `out/scrn/${name}`, meta = JSON.parse(fs.readFileSync(`${dir}/model.json`));
  const sim = await instantiate(fs.readFileSync(`${dir}/model.wasm`), meta);
  const grid = JSON.parse(fs.readFileSync(`out/scrn/${name}.grid.json`));
  const code = n => BigInt(meta.cell_type.alts.findIndex((_, i) => decode(meta.cell_type, BigInt(i)) === n));
  return { sim, grid, code, start(seed) { sim.configure(grid.width, grid.height); sim.seed(seed); sim.setTime(0); setGridByNames(sim, grid.grid); } };
}
const names = (m) => [...m.sim.grid()].map(c => decode(m.sim.meta.cell_type, c));

// 1. rates: per oriented bond, k = 4
{
  const m = await load('rates'); m.start(1);
  const rate = (a, b, c, d) => m.sim.outcomes(m.code(a), m.code(b)).filter(([x, y]) => x === m.code(c) && y === m.code(d)).reduce((s, o) => s + o[2], 0);
  assert.equal(rate('A', 'Q', 'B', 'Q'), 0);                       // Q is not a state: code -1
  assert.ok(Math.abs(rate('A', 'C', 'B', 'C') - 0.25 / 4) < 1e-15, '(1/4) A -> B: 1/16 per bond');
  assert.ok(Math.abs(rate('A', 'A', 'C', 'D') - 3) < 1e-15, '{3} A + A -> C + D on each orientation');
  assert.ok(Math.abs(rate('A', 'B', 'C', 'D') - 2) < 1e-15, 'A + B -> C + D (2) from A to B');
  assert.equal(rate('B', 'A', 'D', 'C'), 0, 'and not from B to A');
  assert.ok(Math.abs(rate('X', 'Y', 'Y', 'X') - 0.5) < 1e-15, 'X + Y ->(.5) Y + X');
  assert.equal(m.grid.wrap, true); assert.equal(m.grid.width, 4); assert.equal(m.grid.height, 3);
  assert.deepEqual(names(m), ['A', 'A', 'B', 'C', 'D', 'X', 'Y', 'A', 'B', 'B', 'B', 'B']);
  console.log('scrn rates: fractions, braces, trailing and Python-style rates, includes, identical reactants: per-bond rates as expected');
}

// 2. one A next to one B without wrap (padded with edge): reacts at rate 1
{
  const m = await load('pair'), runs = 4000, T = 1;
  let reacted = 0;
  for (let s = 1; s <= runs; s++) {
    m.start(s);
    // the state at T is the state before the first attempt past T
    let before = m.sim.grid()[0];
    for (;;) { const g = m.sim.grid()[0]; m.sim.run(1); if (m.sim.time() >= T) { before = g; break; } }
    if (before === m.code('C')) reacted++;
  }
  const p = reacted / runs, want = 1 - Math.exp(-T), sd = Math.sqrt(want * (1 - want) / runs);
  console.log(`scrn pair: reacted by t = 1 in ${p.toFixed(4)} of runs (exact ${want.toFixed(4)}, sd ${sd.toFixed(4)})`);
  assert.ok(Math.abs(p - want) < 5 * sd + 0.002);
}

// 3. hex adjacency: after t = 40 every Y has become W and no Z has become V
for (const name of ['hex_wrap', 'hex_edge']) {
  const m = await load(name); m.start(7);
  while (m.sim.time() < 40) m.sim.run(1000);
  const n = names(m), count = s => n.filter(x => x === s).length;
  console.log(`scrn ${name}: ${count('W')} neighbours reached, ${count('Y')} missed, ${count('V')} non-neighbours reached (grid ${m.grid.width}x${m.grid.height})`);
  assert.equal(count('Y'), 0); assert.equal(count('V'), 0);
  assert.equal(count('W'), m.grid.grid.filter(x => x === 'Y').length);
}
