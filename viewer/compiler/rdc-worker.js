// Web Worker: compiles models off the main thread. A model that runs long is
// stopped by terminating the worker (the viewer starts a new one).
importScripts('swipl/swipl-web.js', 'rdc_core.js');
let current = null;                 // the job being compiled, for its progress messages
// The compile cache (lib/rd_cache.pl) is kept in IndexedDB, so that a
// reload recompiles an edited model as quickly as the next edit would.
const idb = () => new Promise((res, rej) => {
  const r = indexedDB.open('rdc-cache', 1);
  r.onupgradeneeded = () => r.result.createObjectStore('files');
  r.onsuccess = () => res(r.result); r.onerror = () => rej(r.error);
});
const idbGet = async k => { const db = await idb(); return new Promise((res, rej) => { const q = db.transaction('files').objectStore('files').get(k); q.onsuccess = () => res(q.result); q.onerror = () => rej(q.error); }); };
const idbPut = async (k, v) => { const db = await idb(); return new Promise((res, rej) => { const t = db.transaction('files', 'readwrite'); t.objectStore('files').put(v, k); t.oncomplete = res; t.onerror = () => rej(t.error); }); };
const ready = (async () => {
  const sources = await (await fetch('sources.json')).json();
  const rdc = await RdcCompiler.create({ SWIPL, sources, locateFile: f => 'swipl/' + f,
                                         onProgress: p => postMessage({ type: 'progress', id: current, ...p }) });
  try { rdc.useCacheFile(typeof indexedDB === 'undefined' ? null : (await idbGet('cache')) || null); } catch (e) { rdc.useCacheFile(null); }
  return { sources, rdc };
})();
ready.then(() => postMessage({ type: 'ready' }), e => postMessage({ type: 'fatal', detail: String(e) }));
onmessage = async ({ data: { id, path, text, world, query } }) => {
  try {
    const { rdc } = await ready;
    if (query !== undefined) { postMessage({ type: 'answer', id, text: rdc.query(query) }); return; }
    current = id;
    const r = rdc.compile(path, text, world || '');
    postMessage({ type: 'result', id, ...r }, r.wasm ? [r.wasm.buffer] : []);
    if (r.status === 'ok' && typeof indexedDB !== 'undefined') { const c = rdc.cacheFile(); if (c) idbPut('cache', c).catch(() => {}); }
  } catch (e) { postMessage({ type: 'result', id, status: 'error', detail: String(e) }); }
};
