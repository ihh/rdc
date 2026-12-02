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
import { instantiate, decode, typeCodes, countType } from '../runtime/rd_runtime.mjs';
import * as SM from './sandbox_modules.mjs';

const $ = id => document.getElementById(id);
const STORE = 'rdc-sandbox';                 // localStorage prefix
const TOP = `${SM.DIR}/world.pl`;            // where the worker writes the top-level file
let sourcesText = '', sources = {}, mods = {}, labels = {};
let chosen = new Set();                      // the ticked modules
let current = null;                          // the running build: {ids, key}, or {game, ids: []}
let catalog = [];                            // the bundled games and demos (models/index.json)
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
  return { v: 1, name, modules: current.ids, game: current.game || null, size: V.N, saved: Date.now(), types: typesOf(meta),
           codes: toB64(V.sim.gridBytes()), legend };
}
// A saved world's cells as codes of `meta`: the codes themselves under the
// same state encoding, else each through the term it stands for. null if
// some state is not in this build (a module was dropped), or the size is
// not the board's.
function cellsFor(world, meta) {
  // (a state of several words: a plane of n words for each, meta.cell_words)
  const bytes = fromB64(world.codes), n = world.size * world.size, K = bytes.length / (8 * n);
  if (!Number.isInteger(K) || K < 1) return null;
  const planes = Array.from({ length: K }, (_, w) => new BigUint64Array(bytes.buffer, 8 * n * w, n));
  const codes = K === 1 ? planes[0] : Array.from({ length: n }, (_, i) => planes.reduceRight((v, p) => (v << 64n) | p[i], 0n));
  if (world.types === typesOf(meta)) return codes;
  if (countType(meta.cell_type) > 1n << 20n) return null;     // (too many states to look terms up)
  const byTerm = new Map();
  for (const c of typeCodes(meta.cell_type)) byTerm.set(decode(meta.cell_type, c), c);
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
const markWorld = () => document.body.classList.toggle('hex', !!(V.meta && V.meta.world && V.meta.world.shear === 2));
function install(built, ids, key, world, how) {
  let cells = null, kept = '';
  if (world) {
    setSize(world.size);
    cells = cellsFor(world, built.meta);
    if (!cells) kept = '; the saved world has states these modules lack, so this is a new world';
  }
  current = { ids, key };
  V.install(built, cells); markWorld();
  $('boot').hidden = true;
  const carried = world && world.name === '(carried over)';
  V.status(`${how}; ${built.meta.states.toLocaleString()} states${cells ? (carried ? '; world kept (New world places the new modules\' things)' : '; world restored') : kept}`);
  history.replaceState(null, '', '#modules=' + SM.encodeSet(ids));
  chosen = new Set(ids); renderMods(); renderModState(); setConfig(false);
  window.rdcSandbox.builds = (window.rdcSandbox.builds || 0) + 1;
}

// ---------------------------------------------------------------- games and demos
// A bundled model replaces the module world: its prebuilt build, and a
// game's scripts. `world` (a saved record) goes on the board if it fits.
async function playGame(name, world = null) {
  const e = catalog.find(m => m.name === name);
  if (!e || pending) return;
  V.status(`loading ${e.title}...`);
  if (world) setSize(world.size);
  let restored = false;
  await V.play(e, meta => { const c = world ? cellsFor(world, meta) : null; restored = !!c; return c; });
  current = { game: e.name, ids: [] }; markWorld();
  $('boot').hidden = true; $('game-pick').value = e.name;
  V.status(`${e.title}: ${V.meta.states.toLocaleString()} states${restored ? '; world restored' : ''}`);
  history.replaceState(null, '', '#game=' + encodeURIComponent(e.name));
  renderModState(); setConfig(false);
}
// the picker: your saved worlds first (value slot:Name), then the bundled
// games and demos
function renderGames() {
  const was = $('game-pick').value;
  const slots = lsKeys().map(k => lsGet('slot:' + k)).filter(Boolean).sort((a, b) => b.saved - a.saved);
  const opt = (v, t) => `<option value="${V.esc(v)}">${V.esc(t)}</option>`;
  $('game-pick').innerHTML =
    (slots.length ? `<optgroup label="Your saved worlds">${slots.map(w => opt('slot:' + w.name, w.name)).join('')}</optgroup>` : '') +
    `<optgroup label="Games and demos">${catalog.map(m => opt(m.name, m.title)).join('')}</optgroup>`;
  const want = [was, 'snake'].find(v => v && [...$('game-pick').options].some(o => o.value === v));
  if (want) $('game-pick').value = want;
}
function pick(v) {
  if (v.startsWith('slot:')) { const w = lsGet(v); if (w) loadWorld(w); }
  else playGame(v);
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
  const changed = !current || !!current.game || !sameSet(current.ids, chosen);
  $('recompile').disabled = !!pending || !changed;
  $('mod-state').textContent = pending ? 'compiling...' : current && current.game ? 'playing a bundled game: Recompile returns to these modules'
                             : changed ? 'changed: recompile to use them' : '';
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
    const titles = w.game ? (catalog.find(m => m.name === w.game) || { title: w.game }).title
                 : w.modules.filter(id => id !== 'core').map(id => mods[id] ? mods[id].title : id).join(', ') || 'core only';
    row.innerHTML = `<div><b>${V.esc(w.name)}</b><small>${w.size}×${w.size}, ${new Date(w.saved).toLocaleString()} · ${V.esc(titles)}</small></div>`;
    const load = Object.assign(document.createElement('button'), { textContent: 'Load', onclick: () => loadWorld(w) });
    const del = Object.assign(document.createElement('button'), { textContent: 'Delete', onclick: () => { lsDel('slot:' + w.name); renderSlots(); renderGames(); } });
    load.setAttribute('aria-label', 'Load ' + w.name); del.setAttribute('aria-label', 'Delete ' + w.name);
    row.append(load, del); box.append(row);
  }
  if (!slots.length) box.innerHTML = '<span class="note">No saved worlds yet.</span>';
}
function saveWorld() {
  if (!current || !V.sim) return;
  const name = $('save-name').value.trim() || `world ${new Date().toLocaleString()}`;
  if (!lsSet('slot:' + name, snapshot(name))) { V.status('could not save: this browser\'s storage is full or blocked', 'err'); return; }
  $('save-name').value = ''; renderSlots(); renderGames();
  V.status(`saved "${name}"`);
}
// Loading compiles the world's own module set first (usually from the
// cache), so its codes mean what they meant when it was saved.
function loadWorld(w) {
  if (pending) return;
  if (w.game) { playGame(w.game, w); return; }
  chosen = new Set(w.modules); renderMods();
  V.status(`loading "${w.name}"...`);
  build(w.modules, w);
}
function autosave() { if (current && V.sim && !pending) lsSet('auto', snapshot('(last session)')); }

// ---------------------------------------------------------------- controls
$('recompile').onclick = () => {
  if (pending) return;
  // the world carries over when every state on the board is in the new build
  const keep = current && !current.game && V.sim ? snapshot('(carried over)') : null;
  build([...chosen], keep);
};
$('share').onclick = async () => {
  const url = location.href.split('#')[0] + (current && current.game ? '#game=' + encodeURIComponent(current.game)
                                                                    : '#modules=' + SM.encodeSet(current ? current.ids : [...chosen]));
  try { await navigator.clipboard.writeText(url); $('share').textContent = 'Copied'; }
  catch { prompt('A link to these modules:', url); }
  setTimeout(() => { $('share').textContent = 'Copy link'; }, 1500);
};
$('save').onclick = saveWorld;
$('save-name').addEventListener('keydown', ev => { if (ev.key === 'Enter') saveWorld(); });
$('ed-stop').onclick = () => { pending = null; V.stopCompile(); $('ed-stop').hidden = true; renderModState(); };
$('game-play').onclick = () => pick($('game-pick').value);
addEventListener('hashchange', () => {
  const g = hashGame();
  if (g && !pending && (!current || current.game !== g)) { playGame(g); return; }
  const ids = hashModules();
  if (ids && !pending && (!current || !sameSet(current.ids, ids))) { chosen = new Set(ids); renderMods(); build(ids); }
});
addEventListener('pagehide', autosave);
document.addEventListener('visibilitychange', () => { if (document.visibilityState === 'hidden') autosave(); });
setInterval(autosave, 10000);
function hashGame() { const m = /game=([^&]*)/.exec(location.hash); return m ? decodeURIComponent(m[1]) : null; }
function hashModules() {
  const m = /modules=([^&]*)/.exec(location.hash);
  return m ? ['core', ...SM.decodeSet(decodeURIComponent(m[1]))].filter(id => mods[id]) : null;
}

// ---------------------------------------------------------------- the screen
// The board fills the screen; the viewer sizes the canvas to it and runs the
// camera (zoom). The map and grid buttons jump all the way out and in.
$('zoom-map').onclick = () => V.zoomTo('map');
$('zoom-grid').onclick = () => V.zoomTo('grid');
// The move tool (the default): touching the board does nothing; choosing a
// brush leaves it, and the move button, or joining as a character, comes
// back to it.
let moving = true;
function setMoving(on) {
  moving = on;
  $('move').classList.toggle('on', on); $('move').setAttribute('aria-pressed', String(on));
  document.body.classList.toggle('moving', on); document.body.classList.toggle('painting', !on);
}
V.move = () => moving;
V.picked = () => setMoving(false);
V.joined = () => setMoving(true);
$('move').onclick = () => setMoving(true);
// The settings page slides over from the right.
function setConfig(on) {
  if (document.body.classList.contains('config') === on) return;
  document.body.classList.toggle('config', on); $('open').setAttribute('aria-expanded', String(on));
  if (on) $('close').focus(); else $('open').focus();
}
$('open').onclick = () => setConfig(!document.body.classList.contains('config'));
$('close').onclick = () => setConfig(false);
addEventListener('keydown', ev => { if (ev.key === 'Escape' && document.body.classList.contains('config')) setConfig(false); });
// The status line shows while compiling, and for a few seconds after news.
let quietTimer = null;
function wake() {
  $('status').classList.remove('quiet'); clearTimeout(quietTimer);
  quietTimer = setTimeout(function hush() {
    if (V.compiling || !$('ed-progress').hidden) { quietTimer = setTimeout(hush, 1000); return; }
    $('status').classList.add('quiet');
  }, 5000);
}
new MutationObserver(wake).observe($('ed-status'), { childList: true, characterData: true, subtree: true });
new MutationObserver(wake).observe($('ed-progress'), { attributes: true });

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
  try { catalog = await (await fetch('models/index.json')).json(); } catch { catalog = []; }
  renderGames();
  V.label = p => labels[p.term] || null;
  const auto = lsGet('auto'), fromHash = hashModules(), game = hashGame() || (!fromHash && auto && auto.game);
  if (game && catalog.some(m => m.name === game)) {
    chosen = new Set(SM.DEFAULT); renderMods(); renderSlots();
    await playGame(game, auto && auto.game === game ? auto : null);
    return;
  }
  const ids = fromHash || (auto && !auto.game ? auto.modules : SM.DEFAULT);
  chosen = new Set(ids.filter(id => mods[id]));
  renderMods(); renderSlots();
  const world = auto && !auto.game && sameSet(auto.modules, chosen) ? auto : null;
  V.status(world ? 'restoring your last world...' : 'compiling the default world...');
  await build([...chosen], world);
}
boot().catch(e => { $('boot').textContent = 'Could not start: ' + e.message; console.error(e); });
