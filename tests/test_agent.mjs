// Compiling the agent declarations (lib/rd_agent.pl): gems_train's agent.json
// against the table in agent_training_plan.md and against the observations
// the training environment builds; the interface signature; schedules;
// rejections. tests/test_agent.mjs OUT_GEMS_TRAIN
import fs from 'node:fs'; import path from 'node:path'; import os from 'node:os';
import { spawnSync } from 'node:child_process'; import { createRequire } from 'node:module';
import assert from 'node:assert/strict';
import { instantiate } from '../runtime/rd_runtime.mjs';
import { Env } from '../runtime/rd_env.mjs';

const root = path.resolve(path.dirname(new URL(import.meta.url).pathname), '..');
const [dir] = process.argv.slice(2);
const agent = JSON.parse(fs.readFileSync(`${dir}/agent.json`)), meta = JSON.parse(fs.readFileSync(`${dir}/model.json`));
const [p, hunt] = agent.policies;

// the table: shapes and parameters per layer
assert.deepEqual(agent.policies.map(q => q.policy), ['gem_seeker', 'hunt'], 'a policy for each role');
assert.equal(p.policy, 'gem_seeker');
// the starting policy: each key pressed so that its rate matches the idle
// rates (arrows 0.5 / 10, drops 0.01 / 10, held to at least 0.001)
assert.deepEqual(p.input.prior, [0.001, 0.001, 0.05, 0.05, 0.05, 0.001, 0.05, 0.001]);
assert.ok(hunt.input.prior[2] > 0.1 && hunt.input.prior[2] < 0.2, `a hunter's arrows: crawl and turn (${hunt.input.prior[2]})`);
assert.deepEqual(p.layers.map(l => [l.layer, l.shape, l.params]), [
  ['cells(patch(4))', [15, 15, 50], 0], ['embed(16)', [15, 15, 16], 816], ['conv(16,3,2)', [8, 8, 16], 2320],
  ['conv(32,3,2)', [4, 4, 32], 4640], ['flatten', [512], 0], ['join(side)', [514], 0], ['dense(64)', [64], 32960],
  ['heads([keys,value])', [9], 585]]);
assert.equal(p.parameters, 41321);
assert.deepEqual(p.memory.weights, 4 * 41321);
assert.deepEqual(p.input.meters.map(m => m.meter), ['left'], 'observed: the count meters (no terminal script reads a stock)');
assert.deepEqual(p.input.keys, ['a', 'd', 'down', 'left', 'right', 's', 'up', 'w']);

// the input agrees with what the environment observes
const require = createRequire(import.meta.url);
const cdir = path.join(root, 'viewer/compiler');
const rdc = await require(path.join(cdir, 'rdc_core.js')).create({
  SWIPL: require(path.join(cdir, 'swipl/swipl-web.js')), sources: JSON.parse(fs.readFileSync(path.join(cdir, 'sources.json'), 'utf8')),
  locateFile: f => path.join(cdir, 'swipl', f) });
rdc.play.load('models/games/gems_train.pl');
const sim = await instantiate(fs.readFileSync(`${dir}/model.wasm`), meta);
const env = new Env(sim, meta, rdc.play, { patch: p.input.patch, ticksPerDecision: p.learn.decision_ticks, policy: p.policy }).reset(1);
const [a] = env.agents(), o = env.observe(a);
assert.equal(a.policy, p.policy);
assert.equal(o.cells.length, p.input.cells.reduce((x, y) => x * y, 1));
assert.equal(o.side.length, p.input.side);
assert.deepEqual(env.keys.map(k => k.key), p.input.keys);
assert.deepEqual(env.observed, p.input.meters.map(m => m.meter));

// learning: defaults filled, the rate schedule tabulated every 1000 steps
assert.equal(p.learn.method, 'ppo');
assert.equal(p.learn.decision_ticks, 6);
assert.equal(p.learn.stage, 1);
assert.equal(p.learn.rate.every, 1000);
assert.equal(p.learn.rate.values.length, 5001);
assert.ok(Math.abs(p.learn.rate.values[0] - 3e-4) < 1e-12 && Math.abs(p.learn.rate.values[5000] - 3e-5) < 1e-12);

// the signature: the same for a different learning setup, different for a different patch
const tmp = fs.mkdtempSync(path.join(root, 'out/agent-'));
const train = fs.readFileSync(path.join(root, 'models/games/gems_train.pl'), 'utf8').replace("include('gems.pl')", `include('${path.join(root, 'models/games/gems.pl')}')`);
const compile = (name, src) => {
  const f = path.join(tmp, name + '.pl'); fs.writeFileSync(f, src);
  const r = spawnSync('swipl', ['rdc.pl', '--', f, path.join(tmp, name)], { cwd: root, encoding: 'utf8' });
  return { r, agent: r.status === 0 && fs.existsSync(path.join(tmp, name, 'agent.json')) ? JSON.parse(fs.readFileSync(path.join(tmp, name, 'agent.json'))) : null };
};
const sig = (name, src) => { const { r, agent } = compile(name, src); assert.ok(agent, `${name}: ${r.stderr.slice(0, 300)}`); return agent.policies[0].signature; };
assert.equal(sig('seed2', train.replace('seed(1)', 'seed(2)').replace('epochs(4)', 'epochs(3)')), p.signature);
assert.notEqual(sig('patch8', train.replace('cells(patch(4))', 'cells(patch(8))')), p.signature);

// rejections
const reject = (name, src, kind) => {
  const { r } = compile(name, src);
  assert.ok(r.status !== 0 && r.stderr.includes(kind), `${name}: expected ${kind}, got ${r.stderr.slice(0, 300)}`);
};
reject('stride', train.replace('conv(32, 3, 2)', 'conv(32, 3, 2), conv(8, 5, 1)'), 'conv_too_large_for_its_map');
reject('nokeys', train.replace('heads([keys, value])', 'heads([value])'), 'bad_heads');
reject('noheads', train.replace(',\n                           heads([keys, value])', ''), 'policy_layers_end_with_heads');
reject('flat', train.replace('join(side),', 'join(side), conv(4, 3, 1),'), 'policy_layer_does_not_fit');
reject('option', train.replace('seed(1)', 'seed(1), momentum(0.9)'), 'unknown_learn_option');
reject('method', train.replace('learn(gem_seeker, ppo(', 'learn(gem_seeker, sac('), 'unknown_learn_method');
reject('nostate', train.replace(/gem_seeker/g, 'nobody'), 'policy_plays_no_state');
reject('nolayers', train.replace(/policy_value\(gem_seeker[\s\S]*?\]\)\.[^\n]*\n/, ''), 'learn_without_policy_value');
reject('schedule', train.replace('rate_at(Step, R) :-', 'rate_at(Step, R) :- Step < 1000,'), 'schedule_without_a_number');
fs.rmSync(tmp, { recursive: true });
console.log(`agents: all checks passed (gem_seeker ${p.parameters} parameters, signature ${p.signature})`);
