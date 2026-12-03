// models/test/bag.pl (83,886,146 states, compiled with --lower=auto): the
// per-state icon table, keyed by classes of each slot's values (a pip per
// object held), gives every sampled bag its count of pips, and the runner's
// keys are found.
//   node tests/test_bag.mjs OUT
import fs from 'node:fs';
import assert from 'node:assert/strict';
import { Keyed } from '../runtime/rd_keyed.mjs';
import { decode, randomState } from '../runtime/rd_runtime.mjs';

const dir = process.argv[2] || 'out/test_bag';
const meta = JSON.parse(fs.readFileSync(`${dir}/model.json`));
const icons = new Keyed(meta.icons.table), pip = meta.icons.images.indexOf('game-icons:delapouite/plain-circle');
assert.ok(pip >= 0, 'the pip image');
let z = 7; const rnd = () => ((z = (Math.imul(z, 1664525) + 1013904223) >>> 0) / 4294967296);
let n = 0, full = 0;
while (n < 20000) {
  const code = randomState(meta.cell_type, rnd), term = decode(meta.cell_type, code);
  const m = /^bag\((.*),[^,]*\)$/.exec(term.replace(/\s/g, '')); if (!m) continue;
  const want = m[1].split(',').filter(s => s !== 'none').length;
  const pips = (icons.get(code) || []).filter(d => d.image === pip).length;
  assert.equal(pips, want, `${term}: ${pips} pips, ${want} objects`);
  n++; if (want === 6) full++;
}
const runner = meta.game.characters.find(c => c.name === 'runner');
const keys = runner.keys.map(k => k.name).sort();
assert.deepEqual(keys, ['push', 'put', 'take', 'turn', 'walk']);
console.log(`bag: ${n} random bags (${full} full) drawn with their pips (icon table of ${meta.icons.table.values.length} classes for 83,886,146 states), runner keys ${keys.join(' ')}`);
