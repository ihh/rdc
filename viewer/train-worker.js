// The trainer's worker (viewer/train.html): compiles a trainer file, then
// trains one of its policies (runtime/rd_trainer.mjs) on this thread: the
// games, Prolog for begin/0 and any trigger the pattern compiler did not
// take, and the network on the GPU (navigator.gpu) or the CPU reference.
//
// Messages in:  compile {path, text}; start {policy, bitmaps, gpu, checkpoint};
//               pause; resume; checkpoint {id}
// Messages out: ready; compiled {status, detail, meta, agent}; started {on};
//               report {r}; paused; checkpoint {id, ck}; error {detail}
importScripts('compiler/swipl/swipl-web.js', 'compiler/rdc_core.js');
let rdc, M, compiled = null, tr = null, running = false, looping = false;
const wanted = [];                                   // checkpoint requests, served between steps
const ready = (async () => {
  const sources = await (await fetch('compiler/sources.json')).json();
  rdc = await RdcCompiler.create({ SWIPL, sources, locateFile: f => 'compiler/swipl/' + f });
  M = { ...await import('../runtime/rd_trainer.mjs'), ...await import('../runtime/rd_atlas.mjs'), ...await import('../runtime/rd_env.mjs') };
})();
ready.then(() => postMessage({ type: 'ready' }), e => postMessage({ type: 'error', detail: 'could not load: ' + e }));

async function serveCheckpoints() {
  while (wanted.length) { const id = wanted.shift(); postMessage({ type: 'checkpoint', id, ck: await tr.checkpoint() }); }
}

async function loop() {
  if (looping) return;
  looping = true;
  try {
    while (running) {
      const r = await tr.step();
      postMessage({ type: 'report', r });
      await serveCheckpoints();
      await new Promise(ok => setTimeout(ok, 0));     // let messages in
    }
  } catch (e) { running = false; postMessage({ type: 'error', detail: String(e && e.stack || e) }); }
  looping = false;
  postMessage({ type: 'paused' });
}

onmessage = async ({ data }) => {
  try {
    await ready;
    if (data.type === 'compile') {
      const r = rdc.compile(data.path, data.text);
      if (r.status === 'ok' && !r.agent) { postMessage({ type: 'compiled', status: 'error', detail: 'no policy_value/2: not a trainer file' }); return; }
      compiled = r.status === 'ok' ? { path: data.path, meta: JSON.parse(r.json), agent: JSON.parse(r.agent), wasm: r.wasm } : null;
      postMessage({ type: 'compiled', status: r.status, detail: r.detail, meta: r.json, agent: r.agent });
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
      tr = await M.Trainer.create({ meta, wasm, agent, play: rdc.play, policy: pol.policy, device, atlas });
      if (data.checkpoint) await tr.restore(data.checkpoint);
      postMessage({ type: 'started', on: tr.on, policy: pol.policy, step: tr.run.step });
      running = true; loop();
    } else if (data.type === 'pause') running = false;
    else if (data.type === 'resume') { running = true; loop(); }
    else if (data.type === 'checkpoint') { wanted.push(data.id); if (!looping) await serveCheckpoints(); }
  } catch (e) { postMessage({ type: 'error', detail: String(e && e.stack || e) }); }
};
