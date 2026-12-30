// Painting tools: palette, ranges, overwrite permissions, supply and refill,
// and the defaults for a model that declares none.
import fs from 'node:fs';
import assert from 'node:assert';
import { instantiate, decode, encode, randomState } from '../runtime/rd_runtime.mjs';
import { ToolBox, DEFAULT_RADIUS, DEFAULT_RATE } from '../runtime/rd_tools.mjs';

const load = async d => instantiate(fs.readFileSync(`${d}/model.wasm`), JSON.parse(fs.readFileSync(`${d}/model.json`)));
const [toolsDir, plainDir, decayDir] = process.argv.slice(2);
const sim = await load(toolsDir); sim.configure(8, 8); sim.seed(1);
const box = new ToolBox(sim.meta, { decode, randomState });
const by = t => box.particles.find(p => p.term === t);

assert.deepStrictEqual(box.particles.map(p => p.term), ['sand', 'wall', 'w(2)'], 'palette, in clause order');
assert.deepStrictEqual(by('wall').tools, ['brush']);
assert.deepStrictEqual(by('sand').tools, ['brush', 'spray']);
assert.deepStrictEqual([by('wall').radius.min, by('wall').radius.max, by('wall').radius.value], [0, 2, 1], 'first matching clause');
assert.deepStrictEqual([by('sand').radius.min, by('sand').radius.max, by('sand').radius.value], [1, 8, 4], 'general clause');
assert.deepStrictEqual([by('sand').rate.min, by('sand').rate.max, by('sand').rate.value], [10, 500, 50]);
assert.strictEqual(by('wall').rate.max, DEFAULT_RATE.max);

const code = t => by(t).code, g = sim.grid();
const empty = g[0];
assert.ok(box.place(sim, 0, by('sand')), 'sand over empty');
assert.ok(!box.place(sim, 0, by('sand')), 'same state: no effect');
assert.strictEqual(by('sand').supply.stock, 19, 'one placed, one in vain');
assert.ok(box.place(sim, 1, by('wall')), 'wall has no overwrites clause: replaces anything');
assert.ok(!box.place(sim, 1, by('sand')), 'sand may not replace wall');
assert.ok(!box.place(sim, 1, by('w(2)')), 'w may not replace wall');
assert.strictEqual(g[1], code('wall'));
assert.ok(box.place(sim, 0, by('w(2)')), 'w may replace sand');
assert.ok(box.place(sim, 0, by('wall')), 'wall replaces w');

for (let i = 8; i < 27; i++) g[i] = empty;
let placed = 0;
for (let i = 8; i < 40; i++) placed += box.place(sim, i, by('sand'));
assert.strictEqual(placed, 19, 'stops when the supply runs out');
assert.ok(!box.place(sim, 50, by('sand')));
box.advance(0.3);                       // 0.75 in stock: not yet one
assert.ok(!box.place(sim, 50, by('sand')));
box.advance(0.1);                       // 1.0
assert.ok(box.place(sim, 50, by('sand')));
box.advance(100);
assert.strictEqual(by('sand').supply.stock, 20, 'refill stops at the capacity');
box.advance(Infinity);                  // an idle board's time
assert.strictEqual(by('sand').supply.stock, 20);
assert.strictEqual(box.pick(g[3]), null, 'shift-click cannot leave an explicit palette');

// tools and simulation together: placements reach every kernel
for (const k of ['uniformized', 'clocked', 'sum', 'direct']) {
  sim.setKernel(k); sim.run(50);
  const i = Array.from(sim.grid()).findIndex(c => c === empty);
  if (i >= 0) { box.refillAll(); assert.ok(box.place(sim, i, by('sand'))); sim.run(50); }
}

const plain = await load(plainDir); plain.configure(8, 8);
const dflt = new ToolBox(plain.meta, { decode, randomState });
assert.strictEqual(plain.meta.tools, null);
assert.strictEqual(dflt.particles.length, plain.meta.states, 'every state of a small model');
for (const p of dflt.particles) {
  assert.deepStrictEqual(p.tools, ['brush', 'spray']);
  assert.deepStrictEqual([p.radius.min, p.radius.max, p.radius.value], [DEFAULT_RADIUS.min, DEFAULT_RADIUS.max, DEFAULT_RADIUS.default]);
  assert.strictEqual(p.supply, null); assert.strictEqual(p.over, null);
}
const pg = plain.grid(); pg.fill(dflt.particles[0].code);
assert.ok(dflt.place(plain, 3, dflt.particles[1]), 'default: replaces anything');
// A cell painted on an idle board fires, under every kernel.
for (const k of ['clocked', 'sum', 'direct', 'uniformized']) {
  const d = await load(decayDir); d.configure(16, 16); d.seed(3); d.setKernel(k);
  const a = BigInt(d.meta.init.find(x => x.term === 'a').code);
  d.grid().fill(a);
  d.runUntil(200);
  assert.ok(d.grid().every(c => c !== a), `${k}: the board decayed`);
  d.grid()[5] = a; d.touch(5);
  assert.ok(Number.isFinite(d.time()), `${k}: time is finite after the edit`);
  const t = d.time();
  d.runUntil(t + 100);
  assert.notStrictEqual(d.grid()[5], a, `${k}: the painted cell decayed`);
}
// Using a model leaves its metadata as it was loaded: the pages compare and
// hash meta.cell_type as JSON to tell whether a board fits a build.
for (const dir of [toolsDir, plainDir, decayDir]) {
  const loaded = JSON.parse(fs.readFileSync(`${dir}/model.json`)).cell_type, ct = (await load(dir)).meta.cell_type;
  for (let k = 0; k < 20; k++) { const c = randomState(ct); assert.strictEqual(encode(ct, decode(ct, c)), c); }
  assert.strictEqual(JSON.stringify(ct), JSON.stringify(loaded), `${dir}: cell_type unchanged`);
}
console.log('painting tools: all checks passed');
