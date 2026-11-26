// The CPU reference of the agents' learning (agent_implementation_plan.md,
// stage 4): the network's gradients against finite differences of the loss;
// the JavaScript reference (runtime/rd_nn_ref.mjs) against the Prolog one
// (lib/rd_learn_ref.pl) on tiny networks; and PPO (runtime/rd_ppo.mjs)
// learning the corridor (models/test/corridor.pl) on the CPU.
// tests/test_learn.mjs OUT_CORRIDOR
import fs from 'node:fs'; import path from 'node:path'; import os from 'node:os';
import { spawnSync } from 'node:child_process'; import { createRequire } from 'node:module';
import assert from 'node:assert/strict';
import { Net, ppoLoss, gae, pressLogp, sampleLoss, rng32 } from '../runtime/rd_nn_ref.mjs';
import { PPO, CpuLearner, initialParams } from '../runtime/rd_ppo.mjs';
import { instantiate, decode } from '../runtime/rd_runtime.mjs';
import { Env } from '../runtime/rd_env.mjs';

const root = path.resolve(path.dirname(new URL(import.meta.url).pathname), '..');
const [corridorDir] = process.argv.slice(2);
const rng = rng32(7), rand = () => 2 * rng() - 1;

// tiny networks: odd and even kernels, strides, heads in either order
const tiny = [
  { input: { cells: [5, 5, 3], side: 4, keys: ['a', 'b', 'c'] },
    layers: ['cells(1)', 'embed(2)', 'conv(3,3,2)', 'conv(2,2,1)', 'flatten', 'join(side)', 'dense(4)', 'heads([value,keys])'] },
  { input: { cells: [4, 3, 2], side: 2, keys: ['x', 'y'] },
    layers: ['cells(1)', 'conv(3,3,1)', 'conv(2,3,3)', 'flatten', 'join(side)', 'dense(3)', 'dense(5)', 'heads([keys,value])'] },
].map(t => ({ policy: 'tiny', input: t.input, text: t.layers,
  layers: t.layers.map(s => { const m = /^(\w+)(?:\((.*)\))?$/.exec(s); return { layer: s, op: m[1],
    args: m[1] === 'heads' ? m[2].slice(1, -1).split(',') : m[2] === 'side' ? ['side'] : m[2] ? m[2].split(',').map(Number) : [] }; }) }));

const opts = { clip: 0.2, valueWeight: 0.5, entropyWeight: 0.05 };
function batchFor(net, p, n) {
  const b = { n, cells: new Float64Array(n * net.cellsLen).map(() => rng()), side: new Float64Array(n * net.sideLen).map(rand),
              presses: new Uint8Array(n * net.nk).map(() => rng() < 0.5 ? 1 : 0),
              oldLogp: new Float64Array(n), adv: new Float64Array(n).map(rand), ret: new Float64Array(n).map(rand) };
  // old log-probabilities that put some ratios inside the clip range and some outside
  for (let i = 0; i < n; i++) {
    const f = net.forward(p, b.cells.subarray(i * net.cellsLen, (i + 1) * net.cellsLen), b.side.subarray(i * net.sideLen, (i + 1) * net.sideLen));
    b.oldLogp[i] = pressLogp(f.logits, b.presses.subarray(i * net.nk, (i + 1) * net.nk)) + [0.05, -0.08, 0.6, -0.7][i % 4];
  }
  return b;
}

// gradients against central differences
let checked = 0;
for (const t of tiny) {
  const net = new Net(t), p = net.init(rng);
  for (let i = 0; i < p.length; i++) p[i] += 0.3 * rand();   // biases off zero, so ReLUs are mixed
  const b = batchFor(net, p, 6), { grads } = ppoLoss(net, p, b, opts), h = 1e-6;
  for (let i = 0; i < net.nParams; i++) {
    const q = Float64Array.from(p); q[i] += h; const up = ppoLoss(net, q, b, opts).loss;
    q[i] -= 2 * h; const down = ppoLoss(net, q, b, opts).loss;
    const fd = (up - down) / (2 * h);
    assert.ok(Math.abs(fd - grads[i]) <= 1e-6 + 1e-5 * Math.abs(fd), `${t.text}: parameter ${i}: ${grads[i]} vs finite difference ${fd}`);
    checked++;
  }
}

// the JavaScript reference against the Prolog reference
const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'rdc-learn-'));
let compared = 0;
for (const t of tiny) {
  const net = new Net(t), p = net.init(rng);
  for (let i = 0; i < p.length; i++) p[i] += 0.3 * rand();
  const b = batchFor(net, p, 4), T = 7;
  const games = [0, 1].map(() => ({ rewards: Array.from({ length: T }, () => rng() < 0.3 ? 1 : 0), values: Array.from({ length: T }, rand),
                                    done: Array.from({ length: T }, () => rng() < 0.2 ? 1 : 0), last: rand() }));
  const samples = Array.from({ length: b.n }, (_, i) => ({
    cells: [...b.cells.subarray(i * net.cellsLen, (i + 1) * net.cellsLen)], side: [...b.side.subarray(i * net.sideLen, (i + 1) * net.sideLen)],
    presses: [...b.presses.subarray(i * net.nk, (i + 1) * net.nk)], old_logp: b.oldLogp[i], adv: b.adv[i], ret: b.ret[i] }));
  const spec = { layers: t.text.slice(1), cells: t.input.cells, keys: net.nk, params: [...p], samples,
                 coefs: [opts.clip, opts.valueWeight, opts.entropyWeight], games, discount: 0.9, lambda: 0.8 };
  const f = path.join(tmp, 'spec.json'); fs.writeFileSync(f, JSON.stringify(spec));
  const r = spawnSync('swipl', ['-g', `rd_learn_ref:ref_main('${f}')`, '-t', 'halt', 'lib/rd_learn_ref.pl'], { cwd: root, encoding: 'utf8' });
  assert.equal(r.status, 0, r.stderr);
  const out = JSON.parse(r.stdout), close = (a, b, what) => assert.ok(Math.abs(a - b) <= 1e-9 * (1 + Math.abs(b)), `${what}: ${a} vs Prolog ${b}`);
  samples.forEach((s, i) => {
    const fw = net.forward(p, s.cells, s.side), o = out.samples[i];
    fw.logits.forEach((z, k) => close(z, o.logits[k], `logit ${k}`));
    close(fw.value, o.value, 'value');
    close(sampleLoss(fw.logits, fw.value, s.presses, s.old_logp, s.adv, s.ret, opts).loss, o.loss, 'loss');
    compared++;
  });
  // gae is time-major over games: two games side by side
  const N = 2, flat = k => Array.from({ length: T * N }, (_, i) => games[i % N][k][Math.floor(i / N)]);
  const g = gae(flat('rewards'), flat('values'), flat('done'), games.map(x => x.last), T, N, 0.9, 0.8);
  for (let i = 0; i < T * N; i++) { close(g.adv[i], out.games[i % N].adv[Math.floor(i / N)], 'advantage'); close(g.ret[i], out.games[i % N].ret[Math.floor(i / N)], 'return'); }
}
fs.rmSync(tmp, { recursive: true });

// learning the corridor
const require = createRequire(import.meta.url);
const cdir = path.join(root, 'viewer/compiler');
const rdc = await require(path.join(cdir, 'rdc_core.js')).create({
  SWIPL: require(path.join(cdir, 'swipl/swipl-web.js')), sources: JSON.parse(fs.readFileSync(path.join(cdir, 'sources.json'), 'utf8')),
  locateFile: f => path.join(cdir, 'swipl', f) });
rdc.play.load('models/test/corridor.pl');
const meta = JSON.parse(fs.readFileSync(`${corridorDir}/model.json`));
const [policy] = JSON.parse(fs.readFileSync(`${corridorDir}/agent.json`)).policies;
const wasm = fs.readFileSync(`${corridorDir}/model.wasm`);
const mkEnv = async () => new Env(await instantiate(wasm, meta), meta, rdc.play, { patch: policy.input.patch, ticksPerDecision: policy.learn.decision_ticks });
const envs = []; for (let i = 0; i < policy.learn.envs; i++) envs.push(await mkEnv());
const vEnv = await mkEnv(), held = Array.from({ length: 12 }, (_, i) => 9001 + i);
// the fewest moves to the coin from each held-out start
let best = 0;
for (const s of held) {
  vEnv.reset(s);
  const grid = vEnv.sim.grid(), me = vEnv.game.byId.get('player').site;
  best += Math.abs([...grid].findIndex(x => decode(meta.cell_type, x) === 'coin') - me);
}
best /= held.length;

// a random presser, for comparison
let rLen = 0, rRet = 0;
for (const s of held) {
  vEnv.reset(s);
  for (let n = 0; n < policy.learn.episode_limit; n++) {
    const a = vEnv.agents()[0], r = vEnv.step(new Map([[a.channel, [rng() < 0.5, rng() < 0.5]]]));
    rRet += r.rewards.get(a.channel); rLen++; if (r.done) break;
  }
}
const vEnvs = [vEnv]; for (let i = 0; i < 3; i++) vEnvs.push(await mkEnv());
const run = new PPO(policy, envs, new CpuLearner(policy, initialParams(policy, policy.learn.seed)));
const v0 = await run.validate(vEnvs, held);
assert.ok(v0.meanReturn < 1 || v0.meanLength > best + 1, `untrained, the walker is not already good: ${JSON.stringify(v0)}`);
const t0 = Date.now();
let v, rep;
while (run.step < policy.learn.steps) {
  rep = await run.update();
  v = await run.validate(vEnvs, held);
  if (v.meanReturn === 1 && v.meanLength <= best + 1) break;
}
const secs = (Date.now() - t0) / 1000;
assert.equal(v.meanReturn, 1, `the corridor learned: validation ${JSON.stringify(v)} after ${run.step} decisions`);
assert.ok(v.meanLength <= best + 1, `near the best (${best} moves): ${v.meanLength}`);
console.log(`learning: ${checked} gradients agree with finite differences, ${compared} samples with Prolog; ` +
            `corridor learned in ${run.step} decisions (${secs.toFixed(1)} s): ${v.meanLength.toFixed(2)} decisions to the coin (fewest ${best.toFixed(2)}), random presser ${(rLen / held.length).toFixed(1)} (return ${(rRet / held.length).toFixed(2)})`);
