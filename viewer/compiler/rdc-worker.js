// Web Worker: compiles models off the main thread. A model that runs long is
// stopped by terminating the worker (the viewer starts a new one).
importScripts('swipl/swipl-web.js', 'rdc_core.js');
let current = null;                 // the job being compiled, for its progress messages
const ready = (async () => {
  const sources = await (await fetch('sources.json')).json();
  return { sources, rdc: await RdcCompiler.create({ SWIPL, sources, locateFile: f => 'swipl/' + f,
                                                     onProgress: p => postMessage({ type: 'progress', id: current, ...p }) }) };
})();
ready.then(() => postMessage({ type: 'ready' }), e => postMessage({ type: 'fatal', detail: String(e) }));
onmessage = async ({ data: { id, path, text, world, query } }) => {
  try {
    const { rdc } = await ready;
    if (query !== undefined) { postMessage({ type: 'answer', id, text: rdc.query(query) }); return; }
    current = id;
    const r = rdc.compile(path, text, world || '');
    postMessage({ type: 'result', id, ...r }, r.wasm ? [r.wasm.buffer] : []);
  } catch (e) { postMessage({ type: 'result', id, status: 'error', detail: String(e) }); }
};
