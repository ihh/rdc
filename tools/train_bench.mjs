// Training speed (decisions a second) of gem_seeker in gems, on the CPU
// reference or the GPU (Dawn under node), split into the network's forward
// passes, the updates and the games. One thread for the games.
//   swipl rdc.pl -- models/games/gems_train.pl out/gems_train
//   node tools/train_bench.mjs gpu|cpu [ENVS] [OUT_DIR]
import fs from 'node:fs'; import path from 'node:path'; import { createRequire } from 'node:module';
import { PPO, GpuLearner, CpuLearner, initialParams } from '../runtime/rd_ppo.mjs';
import { instantiate } from '../runtime/rd_runtime.mjs';
import { Env } from '../runtime/rd_env.mjs';

const root = path.resolve(path.dirname(new URL(import.meta.url).pathname), '..');
const [which = 'gpu', envsArg = '16', dir = path.join(root, 'out/gems_train')] = process.argv.slice(2);
const require = createRequire(import.meta.url), cdir = path.join(root, 'viewer/compiler');
const rdc = await require(path.join(cdir, 'rdc_core.js')).create({ SWIPL: require(path.join(cdir, 'swipl/swipl-web.js')),
  sources: JSON.parse(fs.readFileSync(path.join(cdir, 'sources.json'), 'utf8')), locateFile: f => path.join(cdir, 'swipl', f) });
rdc.play.load('models/games/gems_train.pl');
const meta = JSON.parse(fs.readFileSync(`${dir}/model.json`)), [policy] = JSON.parse(fs.readFileSync(`${dir}/agent.json`)).policies;
const wasm = fs.readFileSync(`${dir}/model.wasm`), N = +envsArg;
Object.assign(policy.learn, { envs: N, horizon: 64, minibatch: 256, epochs: 2 });
const envs = []; for (let i = 0; i < N; i++) envs.push(new Env(await instantiate(wasm, meta), meta, rdc.play, { patch: policy.input.patch }));
let learner;
if (which === 'gpu') {
  const webgpu = await import('webgpu'); Object.assign(globalThis, webgpu.globals);
  globalThis.gpuInstance = webgpu.create([]);             // (kept referenced: see tests/test_gpu_nn.mjs)
  learner = new GpuLearner(await (await globalThis.gpuInstance.requestAdapter()).requestDevice(), policy, initialParams(policy, 1));
} else learner = new CpuLearner(policy, initialParams(policy, 1));
const run = new PPO(policy, envs, learner);
const time = (name, acc) => { const f = learner[name].bind(learner); learner[name] = async (...a) => { const t = performance.now(); const r = await f(...a); acc[0] += performance.now() - t; return r; }; };
const tf = [0], tu = [0]; time('forward', tf); time('update', tu); time('stats', tu);
const t0 = performance.now();
for (let i = 0; i < 2; i++) await run.update();
const ms = performance.now() - t0;
console.log(`${which}, ${N} games: ${run.step} decisions in ${(ms / 1000).toFixed(1)} s = ${Math.round(run.step / ms * 1000)}/s ` +
            `(forward ${(tf[0] / 1000).toFixed(1)} s, updates ${(tu[0] / 1000).toFixed(1)} s, games ${((ms - tf[0] - tu[0]) / 1000).toFixed(1)} s)`);
process.exit(0);
