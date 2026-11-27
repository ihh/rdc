// The sandbox (viewer/sandbox.html): the viewer in a mode with no catalogue.
// The page composes a world from the rule modules in models/sandbox/ (their
// headers: viewer/sandbox_modules.mjs), compiles it in the viewer's
// compiler worker, and runs it as a game whose one character is the
// player. Worlds are saved in localStorage as their module set, size and
// cell codes (base64), with the term each code stands for, so a world
// saved under another build of the same modules still loads. Compiled
// builds are cached in IndexedDB, keyed by a hash of every source the
// compiler reads, so a returning visitor's world is back at once.
import { sandbox as V } from './viewer.mjs';
import { instantiate, decode } from '../runtime/rd_runtime.mjs';
import * as SM from './sandbox_modules.mjs';

const $ = id => document.getElementById(id);
const STORE = 'rdc-sandbox';                 // localStorage prefix
const TOP = `${SM.DIR}/world.pl`;            // where the worker writes the top-level file
let sourcesText = '', sources = {}, mods = {}, labels = {};
let chosen = new Set();                      // the ticked modules
let current = null;                          // the running build: {ids, key}
let pending = null;                          // a compile in progress: {ids, top, key, world, t0}

// ---------------------------------------------------------------- storage
const lsGet = k => { try { const v = localStorage.getItem(STORE + ':' + k); return v ? JSON.parse(v) : null; } catch { return null; } };
const lsSet = (k, v) => { try { localStorage.setItem(STORE + ':' + k, JSON.stringify(v)); return true; } catch { return false; } };
const lsDel = k => { try { localStorage.removeItem(STORE + ':' + k); } catch {} };
const lsKeys = () => { try { return Object.keys(localStorage).filter(k => k.startsWith(STORE + ':slot:')).map(k => k.slice(STORE.length + 6)); } catch { return []; } };

function idb() {
  return new Promise((ok, fail) => {
    const r = indexedDB.open(STORE, 1);
    r.onupgradeneeded = () => r.result.createObjectStore('builds');
    r.onsuccess = () => ok(r.result); r.onerror = () => fail(r.error);
  });
}
async function buildGet(key) {
  try {
    const db = await idb();
    return await new Promise(ok => { const q = db.transaction('builds').objectStore('builds').get(key); q.onsuccess = () => ok(q.result || null); q.onerror = () => ok(null); });
  } catch { return null; }
}
async function buildPut(key, value) {          // keeps the eight most recent builds
  try {
    const db = await idb(), st = db.transaction('builds', 'readwrite').objectStore('builds');
    st.put({ ...value, at: Date.now() }, key);
    const all = await new Promise(ok => { const q = st.getAll(); q.onsuccess = () => ok(q.result); });
    const keys = await new Promise(ok => { const q = st.getAllKeys(); q.onsuccess = () => ok(q.result); });
    keys.map((k, i) => [k, all[i].at]).sort((a, b) => b[1] - a[1]).slice(8).forEach(([k]) => st.delete(k));
  } catch {}
}
async function digest(text) {
  if (crypto.subtle) {
    const h = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(text));
    return [...new Uint8Array(h)].map(b => b.toString(16).padStart(2, '0')).join('');
  }
  return fnv(text);
}
function fnv(text) { let h = 0x811c9dc5; for (let i = 0; i < text.length; i++) { h ^= text.charCodeAt(i); h = Math.imul(h, 0x01000193) >>> 0; } return h.toString(16); }
const typesOf = meta => fnv(JSON.stringify(meta.cell_type));

const toB64 = bytes => { let s = ''; for (let i = 0; i < bytes.length; i += 0x8000) s += String.fromCharCode(...bytes.subarray(i, i + 0x8000)); return btoa(s); };
const fromB64 = b64 => Uint8Array.from(atob(b64), c => c.charCodeAt(0));

// ---------------------------------------------------------------- worlds
// The running world as a record for localStorage.
function snapshot(name) {
  const g = V.sim.grid(), meta = V.meta, legend = {};
  for (const c of new Set(g)) legend[String(c)] = decode(meta.cell_type, c);
  return { v: 1, name, modules: current.ids, size: V.N, saved: Date.now(), types: typesOf(meta),
           codes: toB64(new Uint8Array(g.buffer.slice(g.byteOffset, g.byteOffset + g.byteLength))), legend };
}
// A saved world's cells as codes of `meta`: the codes themselves under the
// same state encoding, else each through the term it stands for. null if
// some state is not in this build (a module was dropped), or the size is
// not the board's.
function cellsFor(world, meta) {
  const bytes = fromB64(world.codes), n = world.size * world.size;
  if (bytes.length !== n * 8) return null;
  const codes = new BigUint64Array(bytes.buffer, 0, n);
  if (world.types === typesOf(meta)) return codes;
  if (!meta.game || !meta.game.vm_states) return null;
  const byTerm = new Map(meta.game.vm_states.map(([c]) => [decode(meta.cell_type, BigInt(c)), BigInt(c)]));
  const map = new Map();
  for (const [c, term] of Object.entries(world.legend)) { if (!byTerm.has(term)) return null; map.set(BigInt(c), byTerm.get(term)); }
  return codes.map(c => map.get(c) ?? (() => { throw new Error('a code with no term'); })());
}
function setSize(n) {
  const sel = $('size');
  if (![...sel.options].some(o => +o.value === n)) sel.add(new Option(String(n)));
  sel.value = String(n);
}

// ---------------------------------------------------------------- building
// Compile (or fetch from the cache) the world for module ids and install
// it, with `world` (a saved record) on the board when its states fit.
async function build(ids, world = null) {
  const plan = SM.resolve(mods, ids), top = SM.topSource(plan), all = plan.map(p => p.id);
  const key = await digest(sourcesText + '\n' + top);
  renderNotes(plan);
  const cached = await buildGet(key);
  if (cached) {
    const built = await instantiate(cached.wasm, JSON.parse(cached.json));
    install(built, all, key, world, `restored the compiled world from this browser's cache (compiled in ${cached.seconds.toFixed(1)} s)`);
    return;
  }
  pending = { ids: all, top, key, world, t0: performance.now() };
  $('boot').textContent = current ? '' : 'Compiling the rules...';
  $('boot').hidden = !!current;
  $('ed-stop').hidden = false;
  V.startCompiler(onReady, onResult);
  renderModState();
}
function onReady() { if (pending && !V.compiling) V.compile(TOP, pending.top); }
async function onResult(r) {
  $('ed-stop').hidden = true;
  const p = pending; pending = null;
  if (!p) return;
  if (r.status !== 'ok') { V.status((r.status === 'rejected' ? 'rejected: ' : 'error: ') + r.detail, 'err'); $('boot').textContent = 'The rules did not compile.'; renderModState(); return; }
  const wasm = new Uint8Array(r.wasm), copy = wasm.slice();
  const built = await instantiate(wasm.buffer, JSON.parse(r.json));
  const wall = (performance.now() - p.t0) / 1000;
  buildPut(p.key, { wasm: copy, json: r.json, seconds: r.seconds, ids: p.ids });
  install(built, p.ids, p.key, p.world, `compiled in ${r.seconds.toFixed(1)} s (${wall.toFixed(1)} s in all)`);
}
function install(built, ids, key, world, how) {
  let cells = null, kept = '';
  if (world) {
    setSize(world.size);
    cells = cellsFor(world, built.meta);
    if (!cells) kept = '; the saved world has states these modules lack, so this is a new world';
  }
  current = { ids, key };
  V.install(built, cells);
  $('boot').hidden = true;
  const carried = world && world.name === '(carried over)';
  V.status(`${how}; ${built.meta.states.toLocaleString()} states${cells ? (carried ? '; world kept (New world places the new modules\' things)' : '; world restored') : kept}`);
  history.replaceState(null, '', '#modules=' + SM.encodeSet(ids));
  chosen = new Set(ids); renderMods(); renderModState();
  window.rdcSandbox.builds = (window.rdcSandbox.builds || 0) + 1;
}

// ---------------------------------------------------------------- modules
function renderMods() {
  const box = $('mods'); box.innerHTML = '';
  for (const m of SM.offered(mods)) {
    const row = document.createElement('label'); row.className = 'mod';
    const cb = document.createElement('input'); cb.type = 'checkbox'; cb.value = m.id;
    cb.checked = m.id === 'core' || chosen.has(m.id); cb.disabled = m.id === 'core';
    cb.onchange = () => toggle(m.id, cb.checked);
    const needs = m.needs.filter(d => d !== 'core');
    row.append(cb, Object.assign(document.createElement('b'), { textContent: m.title }));
    const about = document.createElement('span');
    about.innerHTML = V.esc(m.about) + (needs.length ? ` <em>Needs ${needs.map(d => V.esc(mods[d] ? mods[d].title : d)).join(', ')}.</em>` : '');
    row.append(about);
    box.append(row);
  }
}
function toggle(id, on) {
  if (on) { chosen.add(id); for (const p of SM.resolve(mods, [id])) chosen.add(p.id); }
  else { chosen.delete(id); for (const d of SM.dependents(mods, id)) chosen.delete(d); }
  for (const cb of $('mods').querySelectorAll('input')) cb.checked = cb.value === 'core' || chosen.has(cb.value);
  renderNotes(SM.resolve(mods, [...chosen]));
  renderModState();
}
const sameSet = (a, b) => { const A = new Set(a), B = new Set(b); A.add('core'); B.add('core'); return A.size === B.size && [...A].every(x => B.has(x)); };
function renderModState() {
  const changed = !current || !sameSet(current.ids, chosen);
  $('recompile').disabled = !!pending || !changed;
  $('mod-state').textContent = pending ? 'compiling...' : changed ? 'changed: recompile to use them' : '';
  $('mod-state').className = 'mono' + (changed && !pending ? ' dirty' : '');
}
function renderNotes(plan) {
  $('mod-notes').innerHTML = plan.filter(p => p.note).map(p => `<p>${V.esc(p.note)}.</p>`).join('');
}

// ---------------------------------------------------------------- saved worlds
function renderSlots() {
  const box = $('slots'); box.innerHTML = '';
  const slots = lsKeys().map(k => lsGet('slot:' + k)).filter(Boolean).sort((a, b) => b.saved - a.saved);
  for (const w of slots) {
    const row = document.createElement('div'); row.className = 'slot';
    const titles = w.modules.filter(id => id !== 'core').map(id => mods[id] ? mods[id].title : id).join(', ') || 'core only';
    row.innerHTML = `<div><b>${V.esc(w.name)}</b><small>${w.size}×${w.size}, ${new Date(w.saved).toLocaleString()} · ${V.esc(titles)}</small></div>`;
    const load = Object.assign(document.createElement('button'), { textContent: 'Load', onclick: () => loadWorld(w) });
    const del = Object.assign(document.createElement('button'), { textContent: 'Delete', onclick: () => { lsDel('slot:' + w.name); renderSlots(); } });
    load.setAttribute('aria-label', 'Load ' + w.name); del.setAttribute('aria-label', 'Delete ' + w.name);
    row.append(load, del); box.append(row);
  }
  if (!slots.length) box.innerHTML = '<span class="note">No saved worlds yet.</span>';
}
function saveWorld() {
  if (!current || !V.sim) return;
  const name = $('save-name').value.trim() || `world ${new Date().toLocaleString()}`;
  if (!lsSet('slot:' + name, snapshot(name))) { V.status('could not save: this browser\'s storage is full or blocked', 'err'); return; }
  $('save-name').value = ''; renderSlots();
  V.status(`saved "${name}"`);
}
// Loading compiles the world's own module set first (usually from the
// cache), so its codes mean what they meant when it was saved.
function loadWorld(w) {
  if (pending) return;
  chosen = new Set(w.modules); renderMods();
  V.status(`loading "${w.name}"...`);
  build(w.modules, w);
}
function autosave() { if (current && V.sim && !pending) lsSet('auto', snapshot('(last session)')); }

// ---------------------------------------------------------------- controls
$('recompile').onclick = () => {
  if (pending) return;
  // the world carries over when every state on the board is in the new build
  const keep = current && V.sim ? snapshot('(carried over)') : null;
  build([...chosen], keep);
};
$('share').onclick = async () => {
  const url = location.href.split('#')[0] + '#modules=' + SM.encodeSet(current ? current.ids : [...chosen]);
  try { await navigator.clipboard.writeText(url); $('share').textContent = 'Copied'; }
  catch { prompt('A link to these modules:', url); }
  setTimeout(() => { $('share').textContent = 'Copy link'; }, 1500);
};
$('save').onclick = saveWorld;
$('save-name').addEventListener('keydown', ev => { if (ev.key === 'Enter') saveWorld(); });
$('ed-stop').onclick = () => { pending = null; V.stopCompile(); $('ed-stop').hidden = true; renderModState(); };
addEventListener('hashchange', () => {
  const ids = hashModules();
  if (ids && !pending && (!current || !sameSet(current.ids, ids))) { chosen = new Set(ids); renderMods(); build(ids); }
});
addEventListener('pagehide', autosave);
document.addEventListener('visibilitychange', () => { if (document.visibilityState === 'hidden') autosave(); });
setInterval(autosave, 10000);
function hashModules() {
  const m = /modules=([^&]*)/.exec(location.hash);
  return m ? ['core', ...SM.decodeSet(decodeURIComponent(m[1]))].filter(id => mods[id]) : null;
}

// for browser tests
window.rdcSandbox = { get current() { return current; }, get pending() { return pending; }, snapshot: () => current && snapshot('test'), viewer: V };

// ---------------------------------------------------------------- start
// The module set from the link, else the last session's, else the default;
// the last session's world comes back when its modules are the ones chosen.
async function boot() {
  sourcesText = await (await fetch('compiler/sources.json')).text();
  sources = JSON.parse(sourcesText);
  mods = SM.catalogue(sources);
  for (const m of Object.values(mods)) Object.assign(labels, m.labels);
  V.label = p => labels[p.term] || null;
  const auto = lsGet('auto'), fromHash = hashModules();
  const ids = fromHash || (auto ? auto.modules : SM.DEFAULT);
  chosen = new Set(ids.filter(id => mods[id]));
  renderMods(); renderSlots();
  const world = auto && sameSet(auto.modules, chosen) ? auto : null;
  V.status(world ? 'restoring your last world...' : 'compiling the default world...');
  await build([...chosen], world);
}
boot().catch(e => { $('boot').textContent = 'Could not start: ' + e.message; console.error(e); });
