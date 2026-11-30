// The runner shaped like Pipeline's next one (models/test/hands.pl): the
// buff and the two hands are one joint field of 2,556 legal triples; the
// attack between runners is keyed on its hit-point follow-up and the sum
// (the triple read by lookups as one field), the rules that read part of
// the triple compress it to a few classes, and the game layer finds the
// keys of the runner's key-driven pair reactions.
//   node tests/test_hands.mjs OUT
import fs from 'node:fs';
import assert from 'node:assert/strict';

const dir = process.argv[2];
const meta = JSON.parse(fs.readFileSync(`${dir}/model.json`));

// the triple: one joint field of its true radix, 12 bits
const runnerAlt = meta.cell_type.alts.find(a => a.skeleton.startsWith('r('));
const joint = runnerAlt.fields[0];
assert.equal(joint.holes.length, 3, 'the buff and the hands are one field');
assert.equal(joint.tuples.length, 2556, 'of 2,556 legal triples');
assert.equal(runnerAlt.fields[1].offset, 12, 'in 12 bits');

const comps = meta.groups.flatMap(g => g.comps).flat();
const triple = comps.filter(c => /^a@2:12 2556->/.test(c)).map(c => +c.split('->')[1]);
const sums = comps.filter(c => c.startsWith('sum('));
// every raw key on the triple is compressed (digging: pick or not; drinking:
// the classes its outputs tell apart), never the 2,556 values themselves
assert.ok(triple.length > 0, 'some rules key on the triple');
assert.ok(triple.every(n => n < 2556), `triple keys compressed: ${triple}`);
assert.ok(triple.includes(2), 'digging reads only the dominant hand: 2 classes');
// the attack is keyed on a sum over both runners' triple, class and level
assert.ok(sums.length > 0 && sums.every(c => /a@2:12/.test(c) && /b@2:12/.test(c)), 'the attack is keyed on a sum over both triples');
for (const g of meta.groups) g.comps.forEach((cs, i) => {
  if (cs.some(c => c.startsWith('sum('))) assert.ok(g.unit_sizes[i] <= 20, `attack unit of ${g.unit_sizes[i]} entries`);
});

// the game layer: the runner's keys, the attack and the dig among use's rules
const runner = meta.game.characters.find(c => c.name === 'runner');
const keys = Object.fromEntries(runner.keys.map(k => [k.name, k]));
assert.deepEqual(Object.keys(keys).sort(), ['drink', 'left', 'right', 'up', 'use']);
assert.deepEqual(keys.use.rules, [1, 2, 4]);
assert.equal(keys.up.relative, 'forward');
console.log(`hands: triple keys compressed to ${[...new Set(triple)].sort((a, b) => a - b).join(', ')} classes; ${sums.length} attack components on the sum; runner keys ${Object.keys(keys).join(', ')}`);
