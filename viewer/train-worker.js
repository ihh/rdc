// The trainer's worker (viewer/train.html): compiles a trainer file, then
// trains one of its policies (runtime/rd_trainer.mjs): the network on the GPU
// (navigator.gpu) or the CPU reference, and Prolog for begin/0. The games run
// in rollout workers when the page gives it ports to some and the games need
// no Prolog after begin/0 (it sends them begin scripts); else on this thread.
//
// Messages in:  compile {path, text}; start {policy, bitmaps, gpu, checkpoint,
//               ports (to rollout workers, viewer/rollout-worker.js)};
//               pause; resume; checkpoint {id}
// Messages out: ready; compiled {status, detail, meta, agent, wasm}; started {on};
//               progress {phase, done, total}; preview {example, step};
//               report {r}; paused; checkpoint {id, ck}; error {detail}
importScripts('compiler/swipl/swipl-web.js', 'compiler/rdc_core.js');
let rdc, M, compiled = null, tr = null, running = false, looping = false;
const wanted = [];                                   // checkpoint requests, served between steps
const ready = (async () => {
  const sources = await (await fetch('compiler/sources.json')).json();
  rdc = await RdcCompiler.create({ SWIPL, sources, locateFile: f => 'compiler/swipl/' + f });
  M = { ...await import('../runtime/rd_trainer.mjs'), ...await import('../runtime/rd_atlas.mjs'), ...await import('../runtime/rd_env.mjs'), ...await import('../runtime/rd_rollout.mjs') };
})();
ready.then(() => postMessage({ type: 'ready' }), e => postMessage({ type: 'error', detail: 'could not load: ' + e }));

async function serveCheckpoints() {
  while (wanted.length) { const id = wanted.shift(); postMessage({ type: 'checkpoint', id, ck: await tr.checkpoint() }); }
}

// how far the update has got, a few times a second and at the end of a phase
let told = 0;
function progress(phase, done, total) {
  const now = performance.now();
  if (now - told < 200 && done < total) return;
  told = now; postMessage({ type: 'progress', phase, done, total });
}
async function preview() { postMessage({ type: 'preview', example: await tr.preview(), step: tr.run.step }); }

async function loop() {
  if (looping) return;
  looping = true;
  try {
    while (running) {
      const r = await tr.step();
      postMessage({ type: 'report', r });
      if (!tr.best) await preview();                  // (until validations bring episodes to watch)
      await serveCheckpoints();
      await new Promise(ok => setTimeout(ok, 0));     // let messages in
    }
  } catch (e) { running = false; postMessage({ type: 'error', detail: String(e && e.stack || e) }); }
  looping = false;
  postMessage({ type: 'paused' });
}

// a rollout worker behind a port, as the trainer wants it: { n, run(job, progress) }
function remote(port, init, n) {
  const waiting = new Map(); let next = 1;
  return new Promise((ok, fail) => {
    port.onmessage = ({ data: m }) => {
      if (m.type === 'ready') ok({ n, run: (job, progress) => new Promise((res, rej) => { const id = next++; waiting.set(id, [res, rej, progress]); port.postMessage({ type: 'job', id, job }); }) });
      else if (m.type === 'progress') { if (waiting.has(m.id)) waiting.get(m.id)[2](m.n); }
      else if (m.type === 'rollout') { waiting.get(m.id)[0](m.r); waiting.delete(m.id); }
      else if (m.type === 'error') { if (waiting.has(m.id)) { waiting.get(m.id)[1](new Error(m.detail)); waiting.delete(m.id); } else fail(new Error(m.detail)); }
    };
    port.postMessage({ type: 'init', ...init });
  });
}

onmessage = async ({ data }) => {
  try {
    await ready;
    if (data.type === 'compile') {
      const r = rdc.compile(data.path, data.text);
      if (r.status === 'ok' && !r.agent) { postMessage({ type: 'compiled', status: 'error', detail: 'no policy_value/2: not a trainer file' }); return; }
      compiled = r.status === 'ok' ? { path: data.path, meta: JSON.parse(r.json), agent: JSON.parse(r.agent), wasm: r.wasm } : null;
      postMessage({ type: 'compiled', status: r.status, detail: r.detail, meta: r.json, agent: r.agent, wasm: r.status === 'ok' ? r.wasm.slice() : null });
    } else if (data.type === 'start') {
      const { meta, agent, wasm, path } = compiled;
      rdc.play.load(path);
      const pol = data.policy ? agent.policies.find(p => p.policy === data.policy) : agent.policies[0];
      const atlas = typeof OffscreenCanvas !== 'undefined' ? M.canvasAtlas(meta, pol.input.patch, new Map(data.bitmaps)) : M.colorAtlas(meta, pol.input.patch);
      let device = null;
      if (data.gpu && self.navigator && navigator.gpu) {
        const adapter = await navigator.gpu.requestAdapter();
        if (adapter) {
          device = await adapter.requestDevice();
          device.lost.then(info => { running = false; postMessage({ type: 'error', detail: 'the GPU was lost: ' + info.message }); });
        }
      }
      // rollout workers (the page made them; ports to them), if the games
      // can run without Prolog
      let workers = null;
      if (data.ports && data.ports.length && M.prologFree(meta)) {
        const counts = data.ports.map((_, k) => Math.floor(pol.learn.envs / data.ports.length) + (k < pol.learn.envs % data.ports.length ? 1 : 0));
        workers = await Promise.all(data.ports.map((port, k) => remote(port, { meta, wasm: wasm.slice(), policy: pol, n: counts[k] }, counts[k])));
      }
      tr = await M.Trainer.create({ meta, wasm, agent, play: rdc.play, policy: pol.policy, device, atlas, workers });
      if (data.checkpoint) await tr.restore(data.checkpoint);
      postMessage({ type: 'started', on: tr.on, policy: pol.policy, step: tr.run.step, workers: workers ? workers.length : 0 });
      await preview();
      tr.run.onProgress = progress;
      running = true; loop();
    } else if (data.type === 'pause') running = false;
    else if (data.type === 'resume') { running = true; loop(); }
    else if (data.type === 'checkpoint') { wanted.push(data.id); if (!looping) await serveCheckpoints(); }
  } catch (e) { postMessage({ type: 'error', detail: String(e && e.stack || e) }); }
};
