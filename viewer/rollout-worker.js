// A rollout worker of the trainer page (a module worker, no Prolog): runs its
// share of the games and acts with its copy of the network
// (runtime/rd_rollout.mjs). The page gives it a port to the trainer's worker
// and the icon bitmaps; the trainer's worker sends it the compiled model and,
// each update, a job (parameters, boards); it answers with the rollout.
import { instantiate } from '../runtime/rd_runtime.mjs';
import { Env, colorAtlas } from '../runtime/rd_env.mjs';
import { canvasAtlas } from '../runtime/rd_atlas.mjs';
import { Rollout } from '../runtime/rd_rollout.mjs';

let port = null, bitmaps = new Map(), ro = null;
onmessage = ({ data }) => {
  if (data.type !== 'port') return;
  port = data.port; bitmaps = new Map(data.bitmaps);
  port.onmessage = async ({ data: m }) => {
    try {
      if (m.type === 'init') {
        const { meta, wasm, policy, n } = m, envs = [];
        const atlas = typeof OffscreenCanvas !== 'undefined' ? canvasAtlas(meta, policy.input.patch, bitmaps) : colorAtlas(meta, policy.input.patch);
        for (let i = 0; i < n; i++) envs.push(new Env(await instantiate(wasm, meta), meta, null, { atlas, patch: policy.input.patch, ticksPerDecision: policy.learn.decision_ticks, policy: policy.policy }));
        ro = new Rollout(policy, envs);
        port.postMessage({ type: 'ready' });
      } else if (m.type === 'job') {
        let told = performance.now();
        const r = ro.collect(m.job, n => { const now = performance.now(); if (now - told > 200) { told = now; port.postMessage({ type: 'progress', id: m.id, n }); } });
        port.postMessage({ type: 'rollout', id: m.id, r }, [r.cells.buffer, r.side.buffer, r.presses.buffer, r.oldLogp.buffer, r.adv.buffer, r.ret.buffer]);
      }
    } catch (e) { port.postMessage({ type: 'error', id: m.id, detail: String(e && e.stack || e) }); }
  };
};
