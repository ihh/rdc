// The trainer core (runtime/rd_trainer.mjs), on the corridor and the CPU:
// training to the best validation, checkpoints that restore exactly and only
// into the network they fit, and the shared appearance (the stand-in atlas
// draws the viewer's colours, hashed where color/2 is silent).
// tests/test_trainer.mjs OUT_CORRIDOR
import fs from 'node:fs'; import path from 'node:path'; import { createRequire } from 'node:module';
import assert from 'node:assert/strict';
import { Trainer, b64, unb64 } from '../runtime/rd_trainer.mjs';
import { appearance, hashColor } from '../runtime/rd_appearance.mjs';

const root = path.resolve(path.dirname(new URL(import.meta.url).pathname), '..');
const [dir] = process.argv.slice(2);
const require = createRequire(import.meta.url), cdir = path.join(root, 'viewer/compiler');
const rdc = await require(path.join(cdir, 'rdc_core.js')).create({ SWIPL: require(path.join(cdir, 'swipl/swipl-web.js')),
  sources: JSON.parse(fs.readFileSync(path.join(cdir, 'sources.json'), 'utf8')), locateFile: f => path.join(cdir, 'swipl', f) });
rdc.play.load('models/test/corridor.pl');
const meta = JSON.parse(fs.readFileSync(`${dir}/model.json`)), agent = JSON.parse(fs.readFileSync(`${dir}/agent.json`));
const wasm = fs.readFileSync(`${dir}/model.wasm`);

// base64 round trip
const f = Float32Array.from({ length: 70001 }, (_, i) => Math.sin(i) * 1e3);
assert.deepEqual(unb64(b64(f)), f);

// appearance: color/2 where it speaks, a hashed colour where it does not
const ap = appearance(meta);
assert.equal(ap.rgbOf(BigInt(meta.colors[0].va)) !== undefined, true);
const colourless = { ...meta, colors: [] };
assert.equal(appearance(colourless).rgbOf(5n), hashColor(5n));
assert.notEqual(hashColor(5n), hashColor(6n));

// training: steps until the validation is the best possible (all coins)
const tr = await Trainer.create({ meta, wasm, agent, play: rdc.play, validateEvery: 2 });
let r, bestSeen = null;
for (let k = 0; k < 40; k++) {
  r = await tr.step();
  if (r.best) bestSeen = r.validation;
  if (r.validation && r.validation.meanReturn === 1 && r.validation.meanLength < 3) break;
}
assert.ok(r.validation && r.validation.meanReturn === 1, `validated: ${JSON.stringify(r.validation)}`);
assert.deepEqual({ meanReturn: bestSeen.meanReturn, meanLength: bestSeen.meanLength }, { meanReturn: tr.best.meanReturn, meanLength: tr.best.meanLength });
assert.equal(bestSeen.example.terminal, 0, 'a validation keeps an example episode to watch');
assert.ok(bestSeen.example.record.events.some(e => e[1] === 'join'), 'its log replays the join');
assert.equal(tr.history.length, tr.updates);

// a preview (the start of a held-out episode, to watch before the first
// validation) leaves the run as it was; progress reaches the end of each phase
const twins = [], phases = new Map();
for (const watch of [false, true]) {
  const t = await Trainer.create({ meta, wasm, agent, play: rdc.play });
  if (watch) {
    const ex = await t.preview();
    assert.ok(ex.record.events.some(e => e[1] === 'join') && ex.record.ticks > 0, 'an episode to replay');
    t.run.onProgress = (phase, done, total) => phases.set(phase, [done, total]);
  }
  await t.step(); twins.push((await t.learner.getState()).params);
}
assert.deepEqual(twins[1], twins[0]);
for (const phase of ['playing', 'learning']) { const [done, total] = phases.get(phase); assert.equal(done, total, phase); }

// checkpoints: restored into a fresh trainer, the same parameters, optimizer
// state and validation; JSON-safe; refused by another network
const ck = JSON.parse(JSON.stringify(await tr.checkpoint()));
const tr2 = await Trainer.create({ meta, wasm, agent, play: rdc.play, seed: 99 });
await tr2.restore(ck);
const [s1, s2] = [await tr.learner.getState(), await tr2.learner.getState()];
assert.deepEqual(s2.params, s1.params); assert.deepEqual(s2.m, s1.m); assert.equal(s2.t, s1.t);
assert.equal(tr2.run.step, tr.run.step);
assert.deepEqual(await tr2.run.validate(tr2.vEnvs, [5, 6, 7]), await tr.run.validate(tr.vEnvs, [5, 6, 7]));
const tr3 = await Trainer.create({ meta, wasm, agent: { policies: [{ ...agent.policies[0], layers: agent.policies[0].layers.map((l, i) => i === 6 ? { ...l, layer: 'dense(33)' } : l) }] }, play: rdc.play });
await assert.rejects(tr3.restore(ck), /another network/);
await assert.rejects(tr3.restore({ ...ck, format: 'x' }), /not an agent checkpoint/);
// training goes on from a checkpoint
const r2 = await tr2.step();
assert.equal(r2.update, ck.updates + 1);
console.log(`trainer: corridor validated at ${r.validation.meanLength.toFixed(2)} decisions after ${tr.updates} updates; checkpoints restore exactly (${(JSON.stringify(ck).length / 1024).toFixed(0)} KiB)`);
process.exit(0);
