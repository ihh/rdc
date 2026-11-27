// The network on the GPU (runtime/rd_gpu_nn.mjs) against the CPU reference
// (runtime/rd_nn_ref.mjs), under node with Dawn's WebGPU (the `webgpu`
// package; npm install): forward outputs, gradients and one Adam update, on
// tiny networks, the corridor's and gem_seeker's; then the whole training
// loop (runtime/rd_ppo.mjs) on the GPU, learning the corridor.
// tests/test_gpu_nn.mjs OUT_GEMS_TRAIN OUT_CORRIDOR
import fs from 'node:fs'; import path from 'node:path'; import { createRequire } from 'node:module';
import assert from 'node:assert/strict';
import { Net, ppoLoss, pressLogp, clipGlobalNorm, Adam, rng32 } from '../runtime/rd_nn_ref.mjs';
import { GpuNet } from '../runtime/rd_gpu_nn.mjs';
import { PPO, GpuLearner, initialParams } from '../runtime/rd_ppo.mjs';
import { instantiate, decode } from '../runtime/rd_runtime.mjs';
import { Env } from '../runtime/rd_env.mjs';

const root = path.resolve(path.dirname(new URL(import.meta.url).pathname), '..');
const [gemsDir, corridorDir] = process.argv.slice(2);
let webgpu;
try { webgpu = await import('webgpu'); } catch { console.log('gpu: skipped (npm install for the webgpu package)'); process.exit(0); }
Object.assign(globalThis, webgpu.globals);
// (keep the GPU instance referenced: if it is collected, Dawn frees the device under us)
globalThis.gpuInstance = webgpu.create([]);
const adapter = await globalThis.gpuInstance.requestAdapter();
if (!adapter) { console.log('gpu: skipped (no GPU adapter)'); process.exit(0); }
const device = await adapter.requestDevice({ requiredLimits: { maxStorageBuffersPerShaderStage: Math.min(8, adapter.limits.maxStorageBuffersPerShaderStage) } });
device.addEventListener?.('uncapturederror', e => { console.error('GPU error:', e.error.message); process.exit(1); });

const rng = rng32(11), rand = () => 2 * rng() - 1;
const f32 = a => Float64Array.from(Float32Array.from(a));       // the values the GPU sees

const tiny = [
  { input: { cells: [5, 5, 3], side: 4, keys: ['a', 'b', 'c'] },
    layers: ['cells(1)', 'embed(2)', 'conv(3,3,2)', 'conv(2,2,1)', 'flatten', 'join(side)', 'dense(4)', 'heads([value,keys])'] },
  { input: { cells: [4, 3, 2], side: 2, keys: ['x', 'y'] },
    layers: ['cells(1)', 'conv(3,3,1)', 'conv(2,3,3)', 'flatten', 'join(side)', 'dense(3)', 'dense(5)', 'heads([keys,value])'] },
].map(t => ({ policy: 'tiny', input: t.input, learn: null,
  layers: t.layers.map(s => { const m = /^(\w+)(?:\((.*)\))?$/.exec(s); return { layer: s, op: m[1],
    args: m[1] === 'heads' ? m[2].slice(1, -1).split(',') : m[2] === 'side' ? ['side'] : m[2] ? m[2].split(',').map(Number) : [] }; }) }));
const gems = JSON.parse(fs.readFileSync(`${gemsDir}/agent.json`)).policies[0];
const corridor = JSON.parse(fs.readFileSync(`${corridorDir}/agent.json`)).policies[0];
const opts = { clip: 0.2, valueWeight: 0.5, entropyWeight: 0.05, maxNorm: 0.5 };

// a batch whose old log-probabilities put some ratios inside the clip range, some outside
function batchFor(net, p, n) {
  const b = { n, cells: f32(new Float64Array(n * net.cellsLen).map(() => rng() < 0.7 ? rng() : 0)), side: f32(new Float64Array(n * net.sideLen).map(rand)),
              presses: new Uint8Array(n * net.nk).map(() => rng() < 0.5 ? 1 : 0),
              oldLogp: new Float64Array(n), adv: f32(new Float64Array(n).map(rand)), ret: f32(new Float64Array(n).map(rand)) };
  for (let i = 0; i < n; i++) {
    const f = net.forward(p, b.cells.subarray(i * net.cellsLen, (i + 1) * net.cellsLen), b.side.subarray(i * net.sideLen, (i + 1) * net.sideLen));
    b.oldLogp[i] = Math.fround(pressLogp(f.logits, b.presses.subarray(i * net.nk, (i + 1) * net.nk)) + [0.05, -0.08, 0.6, -0.7][i % 4]);
  }
  return b;
}
const maxAbs = a => a.reduce((m, x) => Math.max(m, Math.abs(x)), 0);

const cases = [['tiny 1', tiny[0], 9], ['tiny 2', tiny[1], 9], ['corridor', corridor, 64], ['gem_seeker', gems, 24]];
const report = [];
for (const [name, policy, n] of cases) {
  const net = new Net(policy), gpu = new GpuNet(device, policy, { batch: n });
  const p = f32(net.init(rng)); for (let i = 0; i < p.length; i++) p[i] = Math.fround(p[i] + 0.05 * rand());
  gpu.setParams(p);
  const b = batchFor(net, p, n);
  // forward
  const out = await gpu.forward(b.cells, b.side, n);
  let fe = 0;
  for (let i = 0; i < n; i++) {
    const f = net.forward(p, b.cells.subarray(i * net.cellsLen, (i + 1) * net.cellsLen), b.side.subarray(i * net.sideLen, (i + 1) * net.sideLen));
    f.logits.forEach((z, k) => { fe = Math.max(fe, Math.abs(z - out.logits[i * net.nk + k]) / (1 + Math.abs(z))); });
    fe = Math.max(fe, Math.abs(f.value - out.values[i]) / (1 + Math.abs(f.value)));
  }
  assert.ok(fe < 1e-4, `${name}: forward differs by ${fe}`);
  // gradients
  const ref = ppoLoss(net, p, b, opts);
  gpu.gradients(b, opts);
  const g = await gpu.read(gpu.G, net.nParams), scale = maxAbs(ref.grads);
  let ge = 0; for (let i = 0; i < net.nParams; i++) ge = Math.max(ge, Math.abs(g[i] - ref.grads[i]) / scale);
  if (ge >= 1e-4) net.layers.forEach(l => {          // which layer, to help find the kernel
    const lo = l.op === 'heads' ? l.heads[0].w : l.w, hi = l.op === 'heads' ? l.heads.at(-1).b + l.heads.at(-1).n : l.b + (l.Co ?? l.U);
    if (lo === undefined) return;
    let e = 0; for (let i = lo; i < hi; i++) e = Math.max(e, Math.abs(g[i] - ref.grads[i]) / scale);
    console.error(`${name}: ${l.op} parameters ${lo}..${hi - 1}: ${e.toExponential(2)}`);
  });
  assert.ok(ge < 1e-4, `${name}: gradients differ by ${ge} of the largest`);
  // the loss parts
  gpu.lastN = n;
  const st = await gpu.stats(opts);
  assert.ok(Math.abs(st.loss - ref.loss) < 1e-4 * (1 + Math.abs(ref.loss)), `${name}: loss ${st.loss} vs ${ref.loss}`);
  assert.ok(Math.abs(st.clipFraction - ref.clipFraction) < 1e-9 && ref.clipFraction > 0 && ref.clipFraction < 1, `${name}: clip fraction`);
  // two Adam updates from the same batch
  const p2 = Float64Array.from(p), adam = new Adam(net.nParams);
  for (let s = 0; s < 2; s++) { const r = ppoLoss(net, p2, b, opts); clipGlobalNorm(r.grads, opts.maxNorm); adam.step(p2, r.grads, 1e-3); gpu.update(b, 1e-3, opts); }
  const q = await gpu.getParams();
  // Adam's step is about the rate for every parameter it moves, so an error of
  // a small fraction of the rate is agreement. Adam divides by the gradient's
  // running size, so where a gradient is at the level of f32 rounding (below
  // 1e-5 of the largest) the noise becomes a step of up to the rate: those
  // parameters are held only to two steps' worth
  let ue = 0, quiet = 0;
  for (let i = 0; i < net.nParams; i++) {
    const d = Math.abs(q[i] - p2[i]);
    if (Math.abs(ref.grads[i]) < 1e-5 * scale) { quiet++; assert.ok(d <= 2.0001e-3, `${name}: parameter ${i} (gradient at rounding level) moved ${d}`); }
    else ue = Math.max(ue, d);
  }
  assert.ok(ue < 2e-5, `${name}: parameters after two updates differ by ${ue}`);
  report.push(`${name} ${net.nParams} params: forward ${fe.toExponential(1)}, gradients ${ge.toExponential(1)}, updates ${ue.toExponential(1)}${quiet ? ` (${quiet} at rounding level)` : ''}`);
}

// the whole loop on the GPU: the corridor
const require = createRequire(import.meta.url);
const cdir = path.join(root, 'viewer/compiler');
const rdc = await require(path.join(cdir, 'rdc_core.js')).create({
  SWIPL: require(path.join(cdir, 'swipl/swipl-web.js')), sources: JSON.parse(fs.readFileSync(path.join(cdir, 'sources.json'), 'utf8')),
  locateFile: f => path.join(cdir, 'swipl', f) });
rdc.play.load('models/test/corridor.pl');
const meta = JSON.parse(fs.readFileSync(`${corridorDir}/model.json`)), wasm = fs.readFileSync(`${corridorDir}/model.wasm`);
const mkEnv = async () => new Env(await instantiate(wasm, meta), meta, rdc.play, { patch: corridor.input.patch, ticksPerDecision: corridor.learn.decision_ticks });
const envs = [], vEnvs = [];
for (let i = 0; i < corridor.learn.envs; i++) envs.push(await mkEnv());
for (let i = 0; i < 4; i++) vEnvs.push(await mkEnv());
const held = Array.from({ length: 12 }, (_, i) => 9001 + i);
let best = 0;
for (const s of held) {
  vEnvs[0].reset(s);
  best += Math.abs([...vEnvs[0].sim.grid()].findIndex(x => decode(meta.cell_type, x) === 'coin') - vEnvs[0].game.terminal(0).site);
}
best /= held.length;
const run = new PPO(corridor, envs, new GpuLearner(device, corridor, initialParams(corridor, corridor.learn.seed)));
const t0 = Date.now();
let v;
while (run.step < corridor.learn.steps) {
  await run.update();
  v = await run.validate(vEnvs, held);
  if (v.meanReturn === 1 && v.meanLength <= best + 1) break;
}
const secs = (Date.now() - t0) / 1000;
assert.ok(v.meanReturn === 1 && v.meanLength <= best + 1, `the corridor learned on the GPU: ${JSON.stringify(v)} after ${run.step} decisions`);
console.log(`gpu: ${report.join('; ')}\ngpu: corridor learned on the GPU in ${run.step} decisions (${secs.toFixed(1)} s): ${v.meanLength.toFixed(2)} decisions to the coin (fewest ${best.toFixed(2)})`);
process.exit(0);
