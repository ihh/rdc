// The trainer page: picks a trainer file (any bundled model with
// policy_value/2), trains it in a worker (train-worker.js), charts the run,
// and keeps checkpoints: downloaded as files and saved in IndexedDB (the best
// validation automatically). Each validation's first episode replays above the
// charts (train_replay.mjs). ?model=PATH picks a file, &policy=NAME a policy,
// &auto=1 starts at once.
import { iconBitmaps } from '../runtime/rd_atlas.mjs';
import { Replayer } from './train_replay.mjs';

const $ = id => document.getElementById(id);
const params = new URLSearchParams(location.search);
const state = s => { document.body.dataset.state = s; };
const status = (t, err = false) => { $('status').textContent = t; $('status').classList.toggle('err', err); };
window.rdTrain = { reports: [] };                    // (for tests)

// ---------------------------------------------------------------- checkpoints in IndexedDB
const db = new Promise((ok, fail) => {
  const r = indexedDB.open('rdc-agents', 1);
  r.onupgradeneeded = () => r.result.createObjectStore('checkpoints', { keyPath: 'key' });
  r.onsuccess = () => ok(r.result); r.onerror = () => fail(r.error);
});
async function store(op, arg) {
  const d = await db;
  return new Promise((ok, fail) => {
    const t = d.transaction('checkpoints', op === 'get' ? 'readonly' : 'readwrite').objectStore('checkpoints');
    const r = op === 'get' ? t.get(arg) : t.put(arg);
    r.onsuccess = () => ok(r.result); r.onerror = () => fail(r.error);
  });
}
const keyOf = () => `${run.path}|${run.policy.policy}|${run.policy.signature}`;

// ---------------------------------------------------------------- the worker
let worker = null, run = null, nextId = 1, rollouts = [];
const pending = new Map();
function startWorker() {
  worker = new Worker('train-worker.js');
  worker.onmessage = ({ data: m }) => {
    if (m.type === 'ready') { status('ready'); $('start').disabled = false; state('ready'); }
    else if (m.type === 'compiled') pending.get('compile')(m);
    else if (m.type === 'started') {
      run.on = m.on; run.t0 = performance.now(); run.step0 = m.step;
      status(`training ${m.policy} on the ${m.on === 'gpu' ? 'GPU' : 'CPU (no WebGPU)'}, games ${m.workers ? `in ${m.workers} rollout workers` : 'in the trainer\'s worker'}${m.step ? `, from a checkpoint at ${m.step} decisions` : ''}`);
      state('training'); buttons(true);
    } else if (m.type === 'report') report(m.r);
    else if (m.type === 'paused') { if (document.body.dataset.state === 'error') return; state('paused'); buttons(false); $('pause').disabled = false; $('pause').textContent = 'Resume'; status('paused'); }
    else if (m.type === 'checkpoint') { pending.get(m.id)(m.ck); pending.delete(m.id); }
    else if (m.type === 'error') { status(m.detail, true); state('error'); buttons(false); }
  };
}
const ask = () => new Promise(ok => { const id = nextId++; pending.set(id, ok); worker.postMessage({ type: 'checkpoint', id }); });
function buttons(training) {
  $('pause').disabled = !training; $('pause').textContent = 'Pause';
  for (const b of ['download', 'save', 'load-btn']) $(b).disabled = !run;
  $('start').disabled = training;
}

// ---------------------------------------------------------------- starting
// rollout workers: up to the cores but one (the trainer's worker), at most 8
const cores = navigator.hardwareConcurrency || 2;
for (let k = 0; k <= Math.min(8, cores - 1); k++) $('workers').append(new Option(k ? `${k} worker${k > 1 ? 's' : ''}` : 'no workers', k));
$('workers').value = params.get('workers') ?? Math.min(8, Math.max(0, cores - 2));

async function listModels() {
  const sources = await (await fetch('compiler/sources.json')).json();
  const files = Object.keys(sources).filter(f => f.startsWith('models/') && /^policy_value\(/m.test(sources[f]));
  for (const f of files) $('model').append(new Option(f.replace(/^models\//, ''), f));
  if (params.get('model')) $('model').value = params.get('model');
}

async function start(checkpoint = null) {
  const path = $('model').value;
  state('compiling'); status(`compiling ${path}...`); $('start').disabled = true;
  const c = await new Promise(ok => { pending.set('compile', ok); worker.postMessage({ type: 'compile', path }); });
  if (c.status !== 'ok') { status(`${c.status}: ${c.detail}`, true); state('error'); $('start').disabled = false; return; }
  const meta = JSON.parse(c.meta), agent = JSON.parse(c.agent), sel = $('policy');
  // the policies of the file (gems: the explorer and the hunter), the chosen one kept
  const names = agent.policies.map(p => p.policy), want = sel.value || params.get('policy');
  sel.innerHTML = names.map(n => `<option>${n}</option>`).join(''); sel.hidden = names.length < 2;
  if (names.includes(want)) sel.value = want;
  const policy = agent.policies.find(p => p.policy === sel.value) || agent.policies[0];
  run = { path, policy, reports: [] };
  window.rdTrain.reports = run.reports;
  if (!checkpoint && $('resume').checked) {
    const saved = await store('get', keyOf()).catch(() => null);
    if (saved) checkpoint = saved.ck;
  }
  status('drawing the tiles...');
  const bitmaps = await iconBitmaps(meta);
  await replayer.load(meta, c.wasm, await iconBitmaps(meta));   // (its own copies: the others go to the workers)
  // rollout workers, each with a port to the trainer's worker and its own copy of the icons
  for (const w of rollouts) w.terminate();
  rollouts = [];
  const W = Math.min(+$('workers').value, policy.learn.envs), ports = [];
  for (let k = 0; k < W; k++) {
    const w = new Worker('rollout-worker.js', { type: 'module' }), ch = new MessageChannel();
    w.onerror = e => status(`rollout worker: ${e.message}`, true);
    w.postMessage({ type: 'port', port: ch.port2, bitmaps: [...bitmaps] }, [ch.port2]);
    rollouts.push(w); ports.push(ch.port1);
  }
  worker.postMessage({ type: 'start', policy: policy.policy, gpu: $('gpu').checked, checkpoint, bitmaps: [...bitmaps], ports }, [...bitmaps.values(), ...ports]);
  stats();
}

// ---------------------------------------------------------------- reports
function report(r) {
  run.reports.push(r);
  if (r.best) ask().then(ck => store('put', { key: keyOf(), ck, saved: Date.now() })).catch(() => {});
  if (r.validation) { run.lastVal = r.validation; replayer.offer(r.validation.example, r.step); }
  run.last = r;
  stats(); charts();
}
const fmt = (x, d = 2) => x === null || x === undefined ? '-' : typeof x === 'number' ? x.toFixed(d) : x;
function stats() {
  const r = run && run.last, v = run && run.lastVal, best = run && run.reports.filter(x => x.best).at(-1);
  const rate = r && run.t0 ? (r.step - run.step0) / ((performance.now() - run.t0) / 1000) : null;
  const rows = [
    ['policy', run ? run.policy.policy : '-'], ['games', run ? run.policy.learn.envs : '-'], ['parameters', run ? run.policy.parameters.toLocaleString() : '-'],
    ['on', run && run.on ? run.on.toUpperCase() : '-'],
    ['decisions', r ? r.step.toLocaleString() : 0], ['per second', fmt(rate, 0)], ['updates', r ? r.update : 0],
    ['episodes (last update)', r ? r.episodes : '-'], ['mean return', fmt(r && r.meanReturn)], ['mean length', fmt(r && r.meanLength, 1)],
    ['entropy', fmt(r && r.entropy, 3)], ['value loss', fmt(r && r.value, 4)], ['clip fraction', fmt(r && r.clipFraction)],
    ['validation return', fmt(v && v.meanReturn)], ['validation length', fmt(v && v.meanLength, 1)],
    ['best validation', best ? `${fmt(best.validation.meanReturn)} at ${best.step.toLocaleString()}` : '-'],
  ];
  $('stats').innerHTML = rows.map(([k, x]) => `<dt>${k}</dt><dd>${x}</dd>`).join('');
}
function charts() {
  const rs = run.reports;
  chart($('chart-return'), [
    { color: '#74e0c8', pts: rs.filter(r => r.meanReturn !== null).map(r => [r.step, r.meanReturn]) },
    { color: '#ffd27a', pts: rs.filter(r => r.validation).map(r => [r.step, r.validation.meanReturn]) }]);
  chart($('chart-length'), [
    { color: '#74e0c8', pts: rs.filter(r => r.meanLength !== null).map(r => [r.step, r.meanLength]) },
    { color: '#ffd27a', pts: rs.filter(r => r.validation).map(r => [r.step, r.validation.meanLength]) }]);
}
// a line chart of [x, y] series, with the y range and the last x marked
function chart(cv, series) {
  const dpr = window.devicePixelRatio || 1, W = cv.clientWidth, H = cv.clientHeight;
  if (cv.width !== W * dpr) { cv.width = W * dpr; cv.height = H * dpr; }
  const ctx = cv.getContext('2d'); ctx.setTransform(dpr, 0, 0, dpr, 0, 0); ctx.clearRect(0, 0, W, H);
  const all = series.flatMap(s => s.pts); if (!all.length) return;
  const x1 = Math.max(...all.map(p => p[0])), y0 = Math.min(0, ...all.map(p => p[1])), y1 = Math.max(...all.map(p => p[1])) || 1;
  const L = 44, R = 10, T = 10, B = 22, X = x => L + (W - L - R) * x / x1, Y = y => H - B - (H - T - B) * (y - y0) / (y1 - y0 || 1);
  ctx.strokeStyle = '#2a4258'; ctx.fillStyle = '#9ab3c6'; ctx.font = '11px ui-monospace,Menlo,monospace';
  for (const y of [y0, (y0 + y1) / 2, y1]) { ctx.beginPath(); ctx.moveTo(L, Y(y)); ctx.lineTo(W - R, Y(y)); ctx.stroke(); ctx.fillText(+y.toPrecision(3), 4, Y(y) + 4); }
  ctx.fillText(`${x1.toLocaleString()} decisions`, W - R - 140, H - 6);
  for (const s of series) {
    ctx.strokeStyle = s.color; ctx.lineWidth = 1.5; ctx.beginPath();
    s.pts.forEach(([x, y], i) => i ? ctx.lineTo(X(x), Y(y)) : ctx.moveTo(X(x), Y(y))); ctx.stroke();
  }
}

// ---------------------------------------------------------------- controls
$('start').onclick = () => start();
const replayer = new Replayer($('replay'), $('replay-caption'));
$('watch').onchange = () => replayer.setOn($('watch').checked);
$('speed').onchange = () => { replayer.speed = +$('speed').value; };
replayer.speed = +$('speed').value;
window.rdTrain.replayer = replayer;
$('pause').onclick = () => {
  const st = document.body.dataset.state;
  if (st === 'training') { worker.postMessage({ type: 'pause' }); $('pause').disabled = true; }
  else if (st === 'paused') { worker.postMessage({ type: 'resume' }); state('training'); buttons(true); run.t0 = performance.now(); run.step0 = run.last ? run.last.step : 0; status('training'); }
};
$('download').onclick = async () => {
  const ck = await ask(), a = document.createElement('a');
  a.href = URL.createObjectURL(new Blob([JSON.stringify(ck)], { type: 'application/json' }));
  a.download = `${ck.policy}-${ck.step}.json`; a.click();
};
$('save').onclick = async () => { const ck = await ask(); await store('put', { key: keyOf(), ck, saved: Date.now() }); status(`saved at ${ck.step.toLocaleString()} decisions`); };
$('load-btn').onclick = () => $('load').click();
$('load').onchange = async () => {
  const f = $('load').files[0]; if (!f) return;
  const ck = JSON.parse(await f.text());
  worker.terminate(); startWorker();                 // a fresh worker, started from the checkpoint
  await new Promise(ok => { const w = worker, h = e => { if (e.data.type === 'ready') { w.removeEventListener('message', h); ok(); } }; w.addEventListener('message', h); });
  start(ck);
};
window.addEventListener('resize', () => run && charts());

await listModels();
startWorker();
if (params.get('auto')) {
  const go = () => document.body.dataset.state === 'ready' ? start() : setTimeout(go, 100);
  go();
}
