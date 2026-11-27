// Train a policy under node (Dawn's WebGPU if present, else the CPU
// reference), reporting training and validation as it goes and writing the
// best checkpoint. The trainer page does the same in a browser.
//   swipl rdc.pl -- models/games/gems_train.pl out/gems_train
//   node tools/train.mjs models/games/gems_train.pl out/gems_train [DECISIONS] [cpu|gpu] [POLICY]
import fs from 'node:fs'; import path from 'node:path'; import { createRequire } from 'node:module';
import { Trainer } from '../runtime/rd_trainer.mjs';

const root = path.resolve(path.dirname(new URL(import.meta.url).pathname), '..');
const [src, dir, limitArg, which = 'gpu', policy = null] = process.argv.slice(2);
const require = createRequire(import.meta.url), cdir = path.join(root, 'viewer/compiler');
const rdc = await require(path.join(cdir, 'rdc_core.js')).create({ SWIPL: require(path.join(cdir, 'swipl/swipl-web.js')),
  sources: JSON.parse(fs.readFileSync(path.join(cdir, 'sources.json'), 'utf8')), locateFile: f => path.join(cdir, 'swipl', f) });
rdc.play.load(src);
const meta = JSON.parse(fs.readFileSync(`${dir}/model.json`)), agent = JSON.parse(fs.readFileSync(`${dir}/agent.json`));
const wasm = fs.readFileSync(`${dir}/model.wasm`);
let device = null;
if (which === 'gpu') {
  try {
    const webgpu = await import('webgpu'); Object.assign(globalThis, webgpu.globals);
    globalThis.gpuInstance = webgpu.create([]);             // (kept referenced: see tests/test_gpu_nn.mjs)
    device = await (await globalThis.gpuInstance.requestAdapter()).requestDevice();
  } catch (e) { console.log(`no GPU (${e.message}): the CPU reference`); }
}
const tr = await Trainer.create({ meta, wasm, agent, play: rdc.play, device, policy });
const limit = +(limitArg || tr.policy.learn.steps), t0 = performance.now();
console.log(`${tr.policy.policy} on the ${tr.on}: ${limit.toLocaleString()} decisions; prior ${JSON.stringify(tr.policy.input.prior)}`);
let last = 0;
while (tr.run.step < limit) {
  const r = await tr.step();
  const v = r.validation;
  if (v || r.step - last >= 20000) {
    last = r.step;
    console.log(`${r.step.toLocaleString().padStart(10)} decisions, ${((performance.now() - t0) / 1000).toFixed(0).padStart(5)} s: ` +
                `return ${r.meanReturn?.toFixed(2)}, length ${r.meanLength?.toFixed(0)}, entropy ${r.entropy?.toFixed(3)}` +
                (v ? `; validation return ${v.meanReturn.toFixed(2)}, length ${v.meanLength.toFixed(0)}` : ''));
  }
}
const out = path.join(dir, `${tr.policy.policy}.checkpoint.json`);
fs.writeFileSync(out, JSON.stringify(await tr.checkpoint()));
console.log(`best validation ${tr.best ? tr.best.meanReturn.toFixed(2) : 'none'}; checkpoint ${out}`);
process.exit(0);
