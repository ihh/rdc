// Rollouts without Prolog (runtime/rd_rollout.mjs): a begin script replayed
// without Prolog builds the same game as begin/0 (board, terminals, meters), for
// gems (its curriculum included), the duo and the corridor (games whose
// scripts all compile for the game's interpreter); and the trainer learns the corridor from two
// rollout workers (run in-process here; Web Workers on the trainer page).
// tests/test_rollout.mjs OUT_GEMS OUT_DUO OUT_CORRIDOR
import fs from 'node:fs'; import path from 'node:path'; import { createRequire } from 'node:module';
import assert from 'node:assert/strict';
import { instantiate } from '../runtime/rd_runtime.mjs';
import { Env } from '../runtime/rd_env.mjs';
import { Rollout, prologFree } from '../runtime/rd_rollout.mjs';
import { Trainer } from '../runtime/rd_trainer.mjs';

const root = path.resolve(path.dirname(new URL(import.meta.url).pathname), '..');
const [gemsDir, duoDir, corridorDir] = process.argv.slice(2);
const require = createRequire(import.meta.url), cdir = path.join(root, 'viewer/compiler');
const rdc = await require(path.join(cdir, 'rdc_core.js')).create({ SWIPL: require(path.join(cdir, 'swipl/swipl-web.js')),
  sources: JSON.parse(fs.readFileSync(path.join(cdir, 'sources.json'), 'utf8')), locateFile: f => path.join(cdir, 'swipl', f) });
const load = dir => ({ meta: JSON.parse(fs.readFileSync(`${dir}/model.json`)), wasm: fs.readFileSync(`${dir}/model.wasm`),
                       agent: fs.existsSync(`${dir}/agent.json`) ? JSON.parse(fs.readFileSync(`${dir}/agent.json`)) : null });

// begin scripts: the same game, for several seeds
for (const [file, dir] of [['models/games/gems.pl', gemsDir], ['models/test/duo.pl', duoDir], ['models/test/corridor.pl', corridorDir]]) {
  const { meta, wasm } = load(dir);
  assert.ok(prologFree(meta), `${file}: every timer has a straight-line program`);
  rdc.play.load(file);
  const withP = new Env(await instantiate(wasm, meta), meta, rdc.play), without = new Env(await instantiate(wasm, meta), meta, null);
  for (const seed of [1, 2, 77]) {
    withP.reset(seed);
    without.reset(seed, withP.game.beginScript);
    assert.deepEqual([...without.sim.grid()], [...withP.sim.grid()], `${file} seed ${seed}: the same board`);
    assert.deepEqual(without.game.cursors.map(c => [c.id, c.site]), withP.game.cursors.map(c => [c.id, c.site]), 'the same cursors');
    assert.deepEqual([...without.game.metersOf(0)], [...withP.game.metersOf(0)], 'the same meters');
    // and the same play from there: a few decisions of the same presses
    for (let k = 0; k < 20; k++) {
      const bits = Array.from({ length: withP.keys.length }, (_, j) => (k * 7 + j * 3) % 5 < 2 ? 1 : 0);
      const a = withP.step(new Map([[0, bits]])), b = without.step(new Map([[0, bits]]));
      assert.deepEqual([...b.rewards], [...a.rewards]); assert.equal(b.done, a.done);
    }
    assert.deepEqual([...without.sim.grid()], [...withP.sim.grid()], `${file} seed ${seed}: the same board after 20 decisions`);
  }
}

// the corridor learned from two in-process rollout workers of four games each
const { meta, wasm, agent } = load(corridorDir);
rdc.play.load('models/test/corridor.pl');
const policy = agent.policies[0];
const workers = [];
for (let w = 0; w < 2; w++) {
  const envs = []; for (let i = 0; i < 4; i++) envs.push(new Env(await instantiate(wasm, meta), meta, null, { patch: policy.input.patch, ticksPerDecision: policy.learn.decision_ticks }));
  const ro = new Rollout(policy, envs);
  workers.push({ n: 4, run: async job => ro.collect(structuredClone(job)) });
}
const tr = await Trainer.create({ meta, wasm, agent, play: rdc.play, workers, validateEvery: 2 });
let r;
for (let k = 0; k < 40; k++) {
  r = await tr.step();
  if (r.validation && r.validation.meanReturn === 1 && r.validation.meanLength < 3) break;
}
assert.ok(r.validation && r.validation.meanReturn === 1 && r.validation.meanLength < 3, `learned from the workers: ${JSON.stringify(r.validation)}`);
console.log(`rollouts: begin scripts rebuild gems, the duo and the corridor exactly; corridor learned from 2 workers in ${r.step} decisions (validation ${r.validation.meanLength.toFixed(2)}; boards reused ${tr.collector.reused})`);
process.exit(0);
