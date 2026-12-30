// rdc viewer: loads modules compiled by rdc.pl and runs them on the main thread
// with a per-frame time budget. Colours come from the model's color/2 clauses,
// compiled to tables (meta.colors); initial weights from init/2 (meta.init).
import { instantiate, decode, randomState, readProfile, resetProfile } from '../runtime/rd_runtime.mjs';
import { ToolBox, prepareCases, matches } from '../runtime/rd_tools.mjs';
import { Game, TICKS, Keyed } from '../runtime/rd_game.mjs';
import { appearance } from '../runtime/rd_appearance.mjs';
import { highlight, errorLine } from './prolog_highlight.mjs';

const $ = id => document.getElementById(id);
const canvas = $('grid');
let ctx = canvas.getContext('2d');        // (the status screen's local map draws through it too)
let cat = [], entry = null, sim = null, fast = null, prof = null, meta = null;
let N = 128, S = 1, running = true, image = null, pix = null;
let colorCache = new Map(), box = null, lastSimTime = 0;
let game = null, gameWall = 0;          // the game layer (meta.game), and the wall time of its tick 0
let me = null;                          // this page's terminal (null: watching)
let pendingReplay = null;               // a record to play back after the next reset
// Sandbox mode (viewer/sandbox.html, driven by viewer/sandbox.mjs): no
// catalogue; the page compiles its own worlds and installs them through
// `sandbox` below. pendingWorld: cell codes to put on the board at the next
// reset, after begin/0 and before this page's terminal spawns.
const SANDBOX = document.body.dataset.mode === 'sandbox';
let pendingWorld = null;
const hooks = {};                       // sandbox: ready(), result(data) from the compiler worker
// Tile drawing (icons, or a window around a cursor): T pixels per cell, a
// window of V x V cells whose top-left cell is (vx, vy).
let tiles = false, T = 32, V = 0, vx = 0, vy = 0, hexTiles = false;
// where the last tile drawing put things: the camera base site and fraction,
// for mapping the pointer back to a cell
let tileView = null;
// The play view (a view/2 window while playing a character): about
// playCells cells across the board's shorter side (the catalogue entry's
// "view", or ?view= in the address, else 16; never more than the view's
// own width), at zoomCells cells across now. The zoom buttons, a pinch and
// the wheel change zoomCells; a key that drives the character brings the
// view back to the character and to playCells (stepZoom).
const PLAY_CELLS = 16, RECENTER_MS = 300;
let playCells = PLAY_CELLS, zoomCells = PLAY_CELLS, zoomGoal = PLAY_CELLS, recenter = null;
// The status screen opens by itself when a game starts (choosing), to pick
// the character; "Play again" and Reset open it again.
let choosing = true;
let windowStart = performance.now(), windowAttempts = 0, windowEvents = 0, lastRate = 0;

// ---------------------------------------------------------------- colours
function hashColor(code) {
  // fallback when no color/2 clause matches: hue from the code
  let h = Number(code % 360n), l = 45 + Number((code >> 9n) % 20n);
  return hslToRgb(h, 55, l);
}
function hslToRgb(h, s, l) {
  s /= 100; l /= 100;
  const k = n => (n + h / 30) % 12, a = s * Math.min(l, 1 - l);
  const f = n => Math.round(255 * (l - a * Math.max(-1, Math.min(k(n) - 3, Math.min(9 - k(n), 1)))));
  return (f(0) << 16) | (f(8) << 8) | f(4);
}
function prepareColors(m) {
  for (const c of m.colors) {
    c.MA = BigInt(c.ma); c.VA = BigInt(c.va);
    c.table = new Map(c.rows.map(([k, v]) => [k, v]));
    c.ks = c.keys.map(k => ({ off: BigInt(k.off), mask: (1n << BigInt(k.width)) - 1n, radix: k.radix, stride: k.stride }));
  }
}
function rgbOf(code) {
  for (const c of meta.colors) {
    if ((code & c.MA) !== c.VA) continue;
    let key = 0, ok = true;
    for (const k of c.ks) { const v = Number((code >> k.off) & k.mask); if (v >= k.radix) { ok = false; break; } key += v * k.stride; }
    if (!ok) continue;
    const v = c.table.get(key);
    if (v !== undefined) return v;
  }
  return hashColor(code);
}
const abgr = rgb => 0xff000000 | ((rgb & 0xff) << 16) | (rgb & 0xff00) | ((rgb >> 16) & 0xff);
const css = rgb => '#' + rgb.toString(16).padStart(6, '0');

// ---------------------------------------------------------------- loading
async function loadCatalog() {
  cat = await (await fetch('models/index.json')).json();
  // models added by tools/demo.sh (untracked)
  try { const r = await fetch('models/local/index.json'); if (r.ok) cat = [...await r.json(), ...cat]; } catch (e) {}
  $('model').innerHTML = cat.map((m, i) => `<option value="${i}">${m.title}</option>`).join('');
  const want = new URLSearchParams(location.search).get('model');
  const i = Math.max(0, cat.findIndex(m => m.name === want));
  $('model').value = i;
  await selectModel(i);
}
async function loadBuild(name, suffix) {
  const base = `models/${name}/model${suffix}`;
  const [bytes, m] = await Promise.all([fetch(base + '.wasm').then(r => r.arrayBuffer()), fetch(base + '.json').then(r => r.json())]);
  return instantiate(bytes, m);
}
async function selectModel(i) {
  entry = cat[i]; usePlay = false; choosing = true;
  fast = await loadBuild(entry.name, '');
  prof = entry.profile ? await loadBuild(entry.name, '-prof') : null;
  useBuild();
  // (a local build, tools/demo.sh, brings its source: it is not among the bundled ones)
  if (meta.game) await loadPlay(entrySource(entry), entry.sourceUrl ? await (await fetch(entry.sourceUrl)).text() : undefined);
  $('initmode').value = meta.init.length ? 'init' : 'uniform';
  $('pace').value = entry.pace || (meta.sweep ? 'time' : 'sweeps'); $('speed').value = entry.speed || 45; speedLabel();   // (spike bases run by time)
  if (entry.size) $('size').value = entry.size;
  reset();
  loadEditorSource();
}
// Make `fast` the running build: colours, tools and the description.
function useBuild() {
  $('profile').disabled = !prof; $('profile').checked = false;
  sim = fast; meta = fast.meta;
  prepareColors(meta);
  colorCache = new Map(); iconOf.clear(); look = appearance(meta); resetAnimation(); padFor = null; prepareBonds(meta);
  box = new ToolBox(meta, { decode, randomState });
  // tools written in Prolog (paint/3): palette entries beside the built-in ones
  for (const name of (meta.game && meta.game.paint_tools) || [])
    box.particles.push({ prolog: name, term: name, paint: true, tools: ['brush', 'spray'],
                         radius: { min: 0, max: 32, value: 0 }, rate: { min: 1, max: 10000, value: 20 } });
  if (!box.current) box.current = box.particles.find(p => p.paint) || null;
  renderSwatches(); renderInfo();
  // a module is compiled for one world (neighbours, directions)
  $('topo').innerHTML = `<option>${meta.world.name} (${meta.world.degree} neighbors)</option>`; $('topo').disabled = true;
  $('c-cert').textContent = meta.certificate.total_worst_case_per_attempt;
}

// ---------------------------------------------------------------- grid setup
function rnd() { return Math.random(); }
function sampleInit() {
  let t = 0; for (const p of meta.init) t += p.weight;
  let x = rnd() * t;
  for (const p of meta.init) { x -= p.weight; if (x < 0) return BigInt(p.code); }
  return BigInt(meta.init[meta.init.length - 1].code);
}
// The game's triggers run on the WebAssembly build of SWI-Prolog, on this
// thread (each run is about 0.1 ms); loaded the first time a game is chosen.
let playRdc = null, usePlay = false;     // (usePlay: the running build's scripts are loaded in playRdc)
const loadScript = src => new Promise((ok, fail) => { const s = document.createElement('script'); s.src = src; s.onload = ok; s.onerror = fail; document.head.append(s); });
async function ensurePlay() {
  if (playRdc) return playRdc;
  await loadScript('compiler/swipl/swipl-web.js'); await loadScript('compiler/rdc_core.js');
  if (!sources) sources = await (await fetch('compiler/sources.json')).json();
  return (playRdc = await RdcCompiler.create({ SWIPL, sources, locateFile: f => 'compiler/swipl/' + f }));
}
async function loadPlay(path, text) {
  const r = await ensurePlay();
  r.play.load(path, text); usePlay = true;
}

function reset() {
  game = meta.game ? new Game(fast, meta, null, usePlay && playRdc ? playRdc.play : null) : null;
  N = game && game.levelSize() ? game.levelSize() : +$('size').value;
  const seed = pendingReplay ? pendingReplay.seed : Math.floor(Math.random() * 2 ** 32);
  for (const s of [fast, prof]) if (s) { s.configure(N, N); s.seed(seed); }
  // Sheared worlds (vertical wrap shifted by H/S) are drawn as a seamless
  // rectangle: each cell S pixels wide, row r shifted by floor(r/S) cells
  // plus (r mod S) pixels. For hex (S = 2) rows are sqrt(3)/2 apart.
  S = meta.world.shear || 1;
  canvas.width = S * N; canvas.height = N;
  // icons, views and sight draw cells as tiles: squares, or hexagons on a hex
  // world. A view is a square of 2R + 1 cell widths around the camera.
  const viewR = game && game.viewBy.size ? Math.max(...game.viewBy.values()) : 0;
  const sighted = !!(game && game.sightBy.size);
  tiles = viewR > 0 || sighted || (!!(meta.icons || meta.bond_styles) && N <= 64);
  hexTiles = S === 2;
  V = viewR > 0 ? 2 * viewR + 1 : N;
  const want = +(new URLSearchParams(location.search).get('view') || (entry && entry.view) || PLAY_CELLS);
  playCells = Math.max(3, Math.min(V, want > 0 ? want : PLAY_CELLS));
  zoomCells = zoomGoal = playCells; recenter = null;
  canvas.style.aspectRatio = S === 2 ? `${N} / ${(N * Math.sqrt(3) / 2).toFixed(2)}` : '1';
  if (tiles) {
    T = Math.max(8, Math.min(48, Math.floor(1024 / V)));
    const hU = viewR > 0 ? V : hexTiles ? (N - 1) * Math.sqrt(3) / 2 + 2 / Math.sqrt(3) : N;
    canvas.width = Math.round(V * T + (hexTiles && !viewR ? T / 2 : 0)); canvas.height = Math.round(hU * T);
    canvas.style.aspectRatio = `${canvas.width} / ${canvas.height}`;
  }
  const ar = canvas.style.aspectRatio.split('/').map(Number);
  boardBase = { aspect: ar.length === 2 ? ar[0] / ar[1] : ar[0] || 1 };
  image = ctx.createImageData(S * N, N); pix = new Uint32Array(image.data.buffer);
  if (SANDBOX) { tiles = true; zoomReset(); }
  const g = sim.grid(), mode = $('initmode').value;
  if (mode === 'init' && meta.init.length) for (let i = 0; i < g.length; i++) g[i] = sampleInit();
  else if (mode === 'uniform') for (let i = 0; i < g.length; i++) g[i] = randomState(meta.cell_type);
  else if (mode === 'fill' && box.current && !box.current.prolog) g.fill(box.current.code);
  else { // clumped: Voronoi blobs of sampled states
    const pts = Array.from({ length: 8 }, () => [rnd() * N, rnd() * N, meta.init.length ? sampleInit() : randomState(meta.cell_type)]);
    for (let y = 0; y < N; y++) for (let x = 0; x < N; x++) {
      let best = 0, bd = Infinity;
      pts.forEach(([px, py], k) => { const dx = Math.min(Math.abs(x - px), N - Math.abs(x - px)), dy = Math.min(Math.abs(y - py), N - Math.abs(y - py)); if (dx * dx + dy * dy < bd) { bd = dx * dx + dy * dy; best = k; } });
      g[y * N + x] = pts[best][2];
    }
  }
  if (game) {                           // the level replaces the initial state; cursors, meters, keys
    if (sim !== fast) swapTo(fast);
    game.box = box; game.seed = seed; game.start(); gameWall = performance.now();
    if (pendingWorld) {                 // a saved world replaces the one begin/0 built
      sim.grid().set(pendingWorld); pendingWorld = null;
      sim.clocksReady = false; sim.tree = null;   // (kernels with trees rebuild them from the grid)
    }
    // this page's terminal: it joins as the chosen character (a replay
    // brings its own joins; the first is this page's)
    const sel = $('character'), chars = meta.game.characters.map(c => c.name);
    if (sel.dataset.model !== meta.source) {
      sel.innerHTML = chars.map(c => `<option>${esc(c)}</option>`).join('') + '<option value="">(watch)</option>';
      sel.dataset.model = meta.source;
      buildCharacters();
    }
    if (pendingReplay) { game.replay(pendingReplay); me = pendingReplay.events.some(e => e[1] === 'join') ? 0 : null; pendingReplay = null; }
    else me = sel.value ? game.join(sel.value) : null;
  }
  else if (pendingWorld) { sim.grid().set(pendingWorld); pendingWorld = null; }   // (a saved world without a game)
  $('replay-row').hidden = !game;
  buildPads(); markCharacter();
  // playing a character: the move tool, so that taps on the board paint
  // nothing, and (in the viewer) the board fills the screen
  const playing = !!game && me !== null;
  viewPan = { q: 0, r: 0 }; panDrag = null;
  if (playing) { if (!SANDBOX) $('tool').value = 'move'; markMoving(); if (hooks.joined) hooks.joined(); }
  if (!SANDBOX) {
    const was = document.body.classList.contains('playing');
    document.body.classList.toggle('playing', playing);
    fitBoard();
    if (playing && !was) window.scrollTo(0, Math.max(0, canvas.parentElement.getBoundingClientRect().top + scrollY - 16));
  }
  // credit the game-icons.net authors whose icons this model uses (CC BY 3.0)
  const authors = [...new Set((tiles && meta.icons ? meta.icons.images : []).filter(src => src.startsWith('game-icons:'))
                    .map(src => src.slice(11).split('/')[0]))].map(a => a[0].toUpperCase() + a.slice(1));
  $('icon-credit').hidden = !authors.length;
  if (authors.length) $('icon-credit').innerHTML = `Icons by ${esc(authors.join(' and '))}, <a href="https://game-icons.net">game-icons.net</a>, under <a href="https://creativecommons.org/licenses/by/3.0/">CC BY 3.0</a>.`;
  renderHud(); resetAnimation();
  if (!SANDBOX && game && choosing && meta.game.characters.length) openStatus();
  if (sim === prof) resetProfile(prof);
  box.refillAll(); lastSimTime = 0; renderSupply();
  windowStart = performance.now(); windowAttempts = 0; windowEvents = 0;
  draw();
}
// Playing (in the viewer, not the sandbox): the canvas fitted into the
// board's box, which the page sizes to the screen. A view (a window around a
// cursor) fills the box at the screen's pixel density, the view's width
// across the box's shorter side and more cells along the longer; any other
// board keeps its shape, scaled to fit.
let boardBase = null, fitted = false;
function fitBoard() {
  if (!boardBase) return;
  if (!document.body.classList.contains('playing')) {
    if (fitted) { fitted = false; canvas.style.width = canvas.style.height = ''; }
    return;
  }
  fitted = true;
  const el = canvas.parentElement, bw = el.clientWidth, bh = el.clientHeight;
  if (!bw || !bh) return;
  if (tiles && (V !== N || (game && game.viewBy.size))) {
    const dpr = window.devicePixelRatio || 1, W = Math.round(bw * dpr), H = Math.round(bh * dpr);
    if (canvas.width !== W || canvas.height !== H) { canvas.width = W; canvas.height = H; }
    T = Math.min(W, H) / zoomCells;
    canvas.style.aspectRatio = 'auto'; canvas.style.width = bw + 'px'; canvas.style.height = bh + 'px';
  } else {
    const a = boardBase.aspect, w = Math.min(bw, bh * a);
    canvas.style.width = w + 'px'; canvas.style.height = w / a + 'px';
  }
}
function swapTo(target) {
  if (!target || target === sim) return;
  target.grid().set(sim.grid());
  target.clocksReady = false; target.tree = null;   // event-driven kernels rebuild from the grid
  target.attempts = sim.attempts; target.events = sim.events;
  sim = target;
  if (sim === prof) resetProfile(prof);
}

// ---------------------------------------------------------------- loop
// Speed in sweeps (N^2 attempts) or simulated time units per second. Time
// suits models whose rates span many orders of magnitude, where an attempt
// can stand for very different amounts of time under different kernels.
function sweepsTarget() {
  const v = +$('speed').value;
  if (v >= 100) return Infinity;
  return $('pace').value === 'time' ? +(10 ** (v / 20 - 2)).toPrecision(2) : Math.round(10 ** (v / 25));
}
let last = performance.now();
// Game ticks get at most 70% of the display's frame interval (frameGap, the
// shortest interval lately, which forgets 2% a frame: frames that run long
// do not raise it), between 6 and 30 ms: 12 ms at 60 Hz. speedSim /
// speedWall: simulated and real seconds while the game runs, over the
// current window of about a second; the HUD shows their ratio while it is
// below 0.95.
let frameGap = 1000 / 60;
const tickBudget = () => Math.max(6, Math.min(30, 0.7 * frameGap));
let speedSim = 0, speedWall = 0, speedFrom = performance.now();
function renderSpeed(now) {
  if (now - speedFrom < 1000) return;
  const el = $('hud-speed'), r = speedWall > 0.5 ? speedSim / speedWall : 1;
  speedFrom = now; speedSim = 0; speedWall = 0;
  el.hidden = !(r < 0.95); gamePace = r;
  if (!el.hidden) {
    el.textContent = `speed ${r < 0.1 ? r.toPrecision(1) : r.toFixed(2)}x`;
    el.title = `The board takes ${(1 / Math.max(r, 1e-9)).toPrecision(2)} s of real time per second of game time`;
  }
}
function frame(now) {
  const real = (now - last) / 1000, dt = Math.min(0.1, real); last = now;
  if (real > 0.002) frameGap = Math.min(1000 * real, frameGap * 1.02);
  if (spraying) spray(dt);
  if (game) {                           // game time: TICKS ticks per second of wall-clock time
    if (SANDBOX) tapGo(now); else reassertKeys();
    if (running && !game.over) {
      // Ticks due by now, at most 8, within tickBudget() ms of real time: a
      // tick that runs out of time goes on in the next frame
      // (Game.tickWithin), so a heavy board slows the game down instead of
      // freezing the page. Where the frames cut the ticks changes nothing.
      const due = Math.floor((now - gameWall) / 1000 * TICKS), deadline = performance.now() + tickBudget();
      const t0 = game.sim.time(), held = game.paused;
      let n = 0;
      while (game.k < due && n++ < 8 && !game.over && game.tickWithin(deadline) && performance.now() < deadline);
      if (game.k < due) gameWall = now - game.k / TICKS * 1000;   // fell behind: drop the backlog
      const ds = game.sim.time() - t0;
      // (a frame much longer than the budget is a hidden tab, not the board)
      if (!held && !game.paused && Number.isFinite(ds)) { speedWall += Math.min(real, 0.25); speedSim += ds; }
    }
    renderSpeed(now);
    renderHud();
  } else if (running && sim && $('pace').value === 'time') {
    const rate = sweepsTarget(), a0 = sim.attempts, t0 = performance.now();
    const goal = rate === Infinity ? Infinity : sim.time() + rate * dt;
    const step = rate === Infinity ? 0.01 : rate * dt / 8;
    while (sim.time() < goal && Number.isFinite(sim.time()) && performance.now() - t0 < 14)
      windowEvents += sim.runUntil(Math.min(goal, sim.time() + (rate === Infinity ? Math.max(step, sim.time() * 1e-3) : step)));
    windowAttempts += sim.attempts - a0;
  } else if (running && sim) {
    const target = sweepsTarget();
    let want = target === Infinity ? Infinity : Math.max(1, Math.round(target * N * N * dt));
    const t0 = performance.now(); let done = 0;
    const chunk = Math.max(1024, N * N / 4);
    while (done < want && performance.now() - t0 < 14) {
      const n = Math.min(chunk, want - done);
      windowEvents += sim.run(n); done += n;
    }
    windowAttempts += done;
  }
  if (sim) {                            // supplies refill with simulated time
    const t = sim.time();
    if (Number.isFinite(t)) { box.advance(t - lastSimTime); lastSimTime = t; }
    renderSupply();
  }
  draw();
  if (now - windowStart > 1000) {
    const secs = (now - windowStart) / 1000;
    lastRate = windowAttempts / secs;
    $('s-rate').textContent = (lastRate / 1e6).toFixed(1);
    $('s-sweeps').textContent = (lastRate / (N * N)).toFixed(0);
    $('s-acc').textContent = windowAttempts ? (100 * windowEvents / windowAttempts).toFixed(1) + '%' : '-';
    if (prof && sim === prof) { showProfile(readProfile(prof)); resetProfile(prof); }
    windowStart = now; windowAttempts = 0; windowEvents = 0;
  }
  $('s-time').textContent = !sim ? '0' : Number.isFinite(sim.time()) ? sim.time().toFixed(2) : '∞ (idle)';
  $('s-att').textContent = sim ? fmt(sim.attempts) : '0';
  $('s-M').textContent = sim ? sim.M.toPrecision(4) : '0';
  $('s-kernel').textContent = !sim ? '-' : sim.switching ? sim.active : sim.clocked ? 'clocked' : 'uniformized';
  requestAnimationFrame(frame);
}
const fmt = n => n >= 1e9 ? (n / 1e9).toFixed(2) + 'G' : n >= 1e6 ? (n / 1e6).toFixed(1) + 'M' : n >= 1e3 ? (n / 1e3).toFixed(0) + 'k' : String(n);

let legendTick = 0;
function draw() {
  if (!sim || !pix) return;
  const g = sim.grid();
  const wide = meta.state_bits > 32;
  // (a state of several words: the grid is a view of BigInt codes, keys too)
  const words = sim.words > 1, u32 = words ? null : new Uint32Array(g.buffer, g.byteOffset, g.length * 2);
  const counts = (legendTick++ % 15 === 0) ? new Map() : null;
  for (let i = 0; i < g.length; i++) {
    const key = words ? g[i] : wide ? u32[2 * i] + u32[2 * i + 1] * 4294967296 : u32[2 * i];
    let c = colorCache.get(key);
    if (c === undefined) { c = rgbOf(g[i]); colorCache.set(key, c); if (colorCache.size > 200000) colorCache.clear(); }
    if (S === 1) pix[i] = abgr(c);
    else {
      const q = i % N, r = (i - q) / N, px = ((q + Math.floor(r / S)) % N) * S + (r % S), row = r * S * N, v = abgr(c);
      for (let k = 0; k < S; k++) pix[row + (px + k) % (S * N)] = v;
    }
    if (counts) { const e = counts.get(c); if (e) e.n++; else counts.set(c, { n: 1, code: g[i] }); }
  }
  const now = performance.now();
  frameSight = tiles && game && me !== null ? game.sightOf(me) : null;
  if (tiles) detectFrame(now);
  if (SANDBOX) drawCamera(now);
  else { stepZoom(now); fitBoard(); if (tiles) drawTiles(); else { ctx.putImageData(image, 0, 0); drawGotoPixels(); } }
  renderDescription(now);
  if (statusOpen) renderStatus(now);
  if (counts) renderLegend(counts, g.length);
}

// ---------------------------------------------------------------- tiles and icons
// game-icons.net SVGs from a fixed commit of their repository (CC BY 3.0); each
// is a white shape on a black square: the square is dropped and the shape
// recoloured. url(...) icons are used as given.
const GAME_ICONS = 'https://cdn.jsdelivr.net/gh/game-icons/icons@82d948812bfe3f269ef8f731dcdb07b08160edc4/';
const iconImages = new Map(), iconOf = new Map();
function iconImage(src, color) {
  const key = src + '|' + color;
  if (iconImages.has(key)) return iconImages.get(key);
  const entry = { img: null }; iconImages.set(key, entry);
  const url = src.startsWith('game-icons:') ? GAME_ICONS + src.slice(11) + '.svg' : src;
  fetch(url).then(r => r.ok ? r.text() : Promise.reject(r.status)).then(svg => {
    if (src.startsWith('game-icons:'))
      svg = svg.replace(/<path d="M0 0h512v512H0z"\/>/, '').replace(/fill="#fff"/g, `fill="${color}"`);
    const img = new Image();
    img.onload = () => { entry.img = img; };
    img.src = URL.createObjectURL(new Blob([svg], { type: 'image/svg+xml' }));
  }).catch(() => {});                   // no icon: the cell keeps its colour
  return entry;
}
// A state's icons (icon/3), each with its image entry, or null if it has
// none; key names the art and colours (two states with one key show "the
// same icon", for animation), angle is the first icon's.
let look = null;
function iconFor(code) {
  if (!meta.icons) return null;
  if (iconOf.has(code)) return iconOf.get(code);
  const ds = look.drawsOf(code);
  // (the key is the first icon's: a runner whose pointer or pips change as
  // it steps still slides)
  const res = ds.length ? { key: ds[0].src + '|' + ds[0].color + '|' + ds[0].scale + '|' + ds[0].dx + '|' + ds[0].dy,
                            angle: ds[0].angle, draws: ds.map(d => ({ ...d, entry: iconImage(d.src, d.color) })) } : null;
  iconOf.set(code, res);
  return res;
}
const SQ3 = Math.sqrt(3);
const screenVec = (dq, dr) => hexTiles ? [dq + dr / 2, dr * SQ3 / 2] : [dq, dr];
function offsetSiteV(i, dq, dr) {        // as Game.offsetSite, without a game
  let x = i % N + dq, y = Math.floor(i / N) + dr;
  if (S > 1) { while (y >= N) { y -= N; x += N / S; } while (y < 0) { y += N; x -= N / S; } }
  return ((y % N + N) % N) * N + ((x % N + N) % N);
}
function cellPath(px, py) {               // one cell, centred at (px, py)
  ctx.beginPath();
  if (!hexTiles) { ctx.rect(px - T / 2, py - T / 2, T, T); return; }
  const rad = T / SQ3;                    // pointy-top hexagon, T across the flats
  for (let k = 0; k < 6; k++) { const a = Math.PI / 6 + k * Math.PI / 3; ctx.lineTo(px + rad * Math.cos(a), py + rad * Math.sin(a)); }
  ctx.closePath();
}
// ---------------------------------------------------------------- animation
// Inferred from successive frames: an icon that leaves a cell and appears
// in exactly one neighbouring cell slides there, and an icon whose angle
// (icon/3: face, turn) changes turns. "The same icon" means the same art and
// colour, so a move that changes the state but keeps the icon (a wolf that
// turns as it steps) still slides. Anything else jumps.
//
// A slide lasts until the icon can next move, when the simulation knows
// that: a state with a clock declared (clock/2,3) holds its cell for the
// clock's delay after the cell enters it, so a slide into a cell whose delay
// is running lasts until the delay ends (Simulation.pendingClock: the exact
// time of the cell's next clock event), plus the mean exponential wait of
// its first attempt once armed and a game tick, and it runs at constant
// speed. A character that steps on every beat of its clock then moves
// continuously. An icon that steps into the cell a timed slide has just
// left (a snake's body behind its head) slides with it. Every other slide
// takes ANIM_MS and eases out. Reading the clocks draws no random numbers,
// so the animation changes nothing in the simulation.
const ANIM_MS = 90;
const reducedMotion = typeof matchMedia === 'function' && matchMedia('(prefers-reduced-motion: reduce)').matches;
let prevCodes = null;                   // site -> the code drawn there last frame
// destination site -> {oq, or, a0, a1, t0, t1, linear, slide, from}: an
// icon drawn at lattice offset (oq, or) from its destination at t0,
// arriving at t1
const anims = new Map();
function resetAnimation() { prevCodes = null; anims.clear(); }
// for browser tests: the live animations, the game, the camera's track and the zoom
window.rdcDebug = { anims, get game() { return game; }, get sim() { return sim; }, get me() { return me; }, get track() { return track; },
                    get cam() { return cam; }, get camTarget() { return camTarget; }, get zoom() { return { cells: zoomCells, goal: zoomGoal, play: playCells, pan: viewPan }; },
                    get T() { return T; }, get choosing() { return choosing; }, get statusOpen() { return statusOpen; }, get running() { return running; },
                    goalLines: true,            // (false: tests of the cycle line on a goal's path)
                    drift: true };              // (false: the camera without the drift table)
const angleOf = code => { const ic = iconFor(code); return ic ? ic.angle : undefined; };
// where an animation's icon is now: [oq, or (its lattice offset from the
// destination), angle, done, e (its progress, 0 to 1)]
function animState(a, now) {
  const p = a.t1 > a.t0 ? Math.min(1, Math.max(0, (now - a.t0) / (a.t1 - a.t0))) : 1, e = a.linear ? p : p * (2 - p);   // (else ease out)
  return [a.oq * (1 - e), a.or * (1 - e), a.a0 === undefined || a.a1 === undefined ? a.a1 : a.a0 + (a.a1 - a.a0) * e, p >= 1, e];
}
// shortest turn from angle a to angle b
const turnTo = (a, b) => a === undefined ? b : a + ((((b - a) % (2 * Math.PI)) + 3 * Math.PI) % (2 * Math.PI) - Math.PI);
// Simulated seconds per real second while a game runs (measured, at most 1):
// a slow board stretches the timed slides with it.
let gamePace = 1;
// How long a slide into site j should take, in ms, from the cell's clock
// (null: no clock says).
function clockMs(j) {
  if (!game || !sim || !sim.pendingClock) return null;
  const p = sim.pendingClock(j), t = sim.time();
  if (!p || !p.delay || p.armed || !Number.isFinite(p.at) || !Number.isFinite(t)) return null;
  const secs = (p.at - t + (Number.isFinite(p.gap) ? p.gap : 0)) / Math.max(0.05, Math.min(1, gamePace));
  return secs > 0 && secs < 3 ? 1000 * secs + 1000 / TICKS : null;
}
// The moves and turns between the last frame and this one, among the sites
// drawn (and seen) last frame: cur maps each to its code now.
function detectMoves(cur, now) {
  const animate = $('animate').checked && !reducedMotion;
  if (!animate || !prevCodes) { anims.clear(); return; }
  const nbrs = meta.world.neighbours, moves = [];
  for (const [i, code] of cur) {
    const old = prevCodes.get(i);
    if (old === undefined || old === code) continue;
    const icOld = iconFor(old);
    if (!icOld) continue;
    const icNew = iconFor(code);
    if (icNew && icNew.key === icOld.key) {               // same icon in place: a turn, if its angle changed
      const a0 = angleOf(old), a1 = angleOf(code);
      if (a0 !== undefined && a1 !== undefined && a0 !== a1 && !anims.has(i))
        anims.set(i, { oq: 0, or: 0, a0, a1: turnTo(a0, a1), t0: now, t1: now + ANIM_MS, linear: false, slide: false });
      continue;
    }
    // the icon left i: did it arrive in exactly one neighbour?
    let dest = null, step = null, n = 0;
    for (const [dq, dr] of nbrs) {
      const j = offsetSiteV(i, dq, dr), cj = cur.get(j);
      if (cj === undefined) continue;
      const oj = prevCodes.get(j);
      if (iconFor(cj)?.key === icOld.key && (oj === undefined || iconFor(oj)?.key !== icOld.key)) { dest = j; step = [dq, dr]; n++; }
    }
    if (n !== 1) continue;
    // start from where the icon is drawn now, if it was still sliding into i
    let oq = -step[0], or = -step[1], a0 = angleOf(old);
    const prev = anims.get(i);
    if (prev) { const [pq, pr, a] = animState(prev, now); oq += pq; or += pr; a0 = a; anims.delete(i); }
    const a1 = angleOf(cur.get(dest));
    const a = { oq, or, a0, a1: a0 === undefined ? a1 : turnTo(a0, a1), t0: now, t1: now + ANIM_MS, linear: false, slide: true, from: i };
    anims.set(dest, a); moves.push([dest, a]);
  }
  // timing: by the destination's clock, or with the timed slide whose cell it entered
  const timed = new Map();
  for (const [j, a] of moves) { const ms = clockMs(j); if (ms !== null) { a.t1 = now + ms; a.linear = true; timed.set(a.from, a); } }
  for (let more = true; more;) {
    more = false;
    for (const [j, a] of moves) if (!a.linear && timed.has(j)) { a.t1 = timed.get(j).t1; a.linear = true; timed.set(a.from, a); more = true; }
  }
}
// This frame's moves and turns, found among the sites drawn last frame,
// before the camera moves (so that it follows the slides found now).
function detectFrame(now) {
  const cur = new Map();
  if (prevCodes) { const g = sim.grid(); for (const i of prevCodes.keys()) { const [c, dim, dark] = lookAt(i, g); if (!dim && !dark) cur.set(i, c); } }
  detectMoves(cur, now);
}
// The lattice offset at which the icon of site i is drawn now (sliding in),
// and the slide's progress (1: none).
function slideOffset(i, now) {
  const a = anims.get(i);
  if (!a || !a.slide) return [0, 0, 1];
  const [oq, or, , , e] = animState(a, now);
  return [oq, or, e];
}

// ---------------------------------------------------------------- the camera
// A view's camera follows the character this page plays (watching: the
// first cursor), easing toward a target (CAM_MS; a jump of more than six
// cells, such as a respawn, is a cut). The target is where the character's
// icon is drawn, sliding included, unless it moves along a straight line
// that its steps only approximate, as a line drawn on a grid does: then the
// target follows the line itself at the character's mean speed, and the
// icon steps a cell at a time around it. Two lines are known:
//   the goal line: the character walks to a goal (tap to go: a target X-Y
//     in its terminal's memory, models/lib/goto.pl, whose route/6 keeps
//     nearest the straight line from start to goal; or the sandbox's tap
//     goal), and the camera sits on the straight line from where it set off
//     to the goal, as far from the goal as the icon is (in steps, the
//     world's distance); a detour round an obstacle starts the line afresh;
//   the drift line: the model's drift table (game.drift, lib/rd_drift.pl)
//     gives the character's state, with the latest key its terminal holds
//     (else none), a line: the drift v per move and the offset c from its
//     cell to the line as it arrives, so the camera sits at c - v (1 - e)
//     from the cell while the slide into it runs (progress e), which moves
//     by v a move from the first step, whatever the period; or an expected
//     displacement over the table's horizon, which the camera leads by;
//     the camera keeps within reach of the icon (a forced turn, a bounce,
//     moves it off the line until the new state's entry takes over);
//   the cycle line: its last steps repeat with a period of P = 1 to 6 (north,
//     north, north-east, ...: rate-programmed lines, an idle snake's turns,
//     keys), seen twice running, and the camera sits on the line through
//     the mean of the last P positions, moving by the mean step per move.
// Without any, or once the character stops (PAUSE_MS after a slide
// ends with no next step), the target is the icon.
const CAM_MS = 80, PAUSE_MS = 150, CYCLE_MAX = 6;
let cam = null;                           // {base, fq, fr, t}: the eased camera
let camTarget = null;                     // {site, oq, or, line}: what it eased toward last (tests)
function follow(target, oq, or, now) {
  if (!cam || cam.game !== game) cam = { game, base: target, fq: 0, fr: 0, t: now, cut: true };
  let [dq, dr] = game.relDelta(cam.base, target); dq += oq - cam.fq; dr += or - cam.fr;
  const dt = Math.min(now - cam.t, 100); cam.t = now;
  const k = cam.cut || Math.hypot(dq, dr) > 6 ? 1 : 1 - Math.exp(-dt / CAM_MS); cam.cut = false;
  const q = cam.fq + dq * k, r = cam.fr + dr * k, iq = Math.floor(q), ir = Math.floor(r);
  return Object.assign(cam, { base: game.offsetSite(cam.base, iq, ir), fq: q - iq, fr: r - ir });
}
// the followed cursor's recent steps: {game, site, steps: [{q, r, t0, t1}]}
let track = null, goalTrack = null;
function trackStep(site, now) {
  if (!track || track.game !== game) track = { game, site, steps: [] };
  if (site === track.site) return;
  const [dq, dr] = game.relDelta(track.site, site); track.site = site;
  const a = anims.get(site), t0 = a && a.slide ? a.t0 : now, t1 = a && a.slide ? a.t1 : now;
  const last = track.steps[track.steps.length - 1];
  const unit = meta.world.neighbours.some(([x, y]) => x === dq && y === dr);
  if (!unit || (last && t0 - last.t1 > PAUSE_MS)) track.steps = [];
  if (unit) { track.steps.push({ q: dq, r: dr, t0, t1 }); if (track.steps.length > 2 * CYCLE_MAX) track.steps.shift(); }
}
// the cycle line's point, as an offset from the followed site, or null
function cycleLine(now) {
  const s = track ? track.steps : [], n = s.length;
  if (!n || now - s[n - 1].t1 > PAUSE_MS) return null;
  let P = 0;
  for (let p = 1; p <= CYCLE_MAX && 2 * p <= n && !P; p++) {
    let ok = true;
    for (let m = 0; m < p && ok; m++) ok = s[n - 1 - m].q === s[n - 1 - m - p].q && s[n - 1 - m].r === s[n - 1 - m - p].r;
    if (ok) P = p;
  }
  if (!P) return null;
  // positions back from the followed site (p_n = 0, p_(k-1) = p_k - step k):
  // the mean of p_(n-P) .. p_(n-1), and the mean step v; the line's point
  // as the latest slide (progress e) runs is that mean + v ((P - 1)/2 + e),
  // which advances by exactly v a move while the cycle holds
  let q = 0, r = 0, mq = 0, mr = 0, vq = 0, vr = 0;
  for (let m = 0; m < P; m++) { const st = s[n - 1 - m]; vq += st.q / P; vr += st.r / P; q -= st.q; r -= st.r; mq += q / P; mr += r / P; }
  const k = (P - 1) / 2 + slideOffset(track.site, now)[2];
  return [mq + vq * k, mr + vr * k];
}
// the drift table of the model (game.drift), made once per model
let driftOf = null;
function driftTable() {
  const d = meta && meta.game && meta.game.drift;
  if (!d) return null;
  if (!driftOf || driftOf.d !== d) driftOf = { d, keyed: new Keyed(d.table) };
  return driftOf;
}
// the key terminal t holds latest (by when it went down), or null
function latestKey(t) {
  if (!t || !t.down || !t.down.size || !game.ind) return null;
  let best = null, w = -Infinity;
  for (const x of game.ind) if (t.down.has(x.code)) {
    const wx = (t.downAt.get(x.code) ?? 0) * 1e6 + (t.downSeq.get(x.code) ?? 0);
    if (wx > w) { w = wx; best = x.key; }
  }
  return best;
}
// (a programmed mover's next step can come a little after its slide ends,
// when the game's ticks fall late: the drift line waits longer than the
// cycle line before it lets the camera settle on the icon)
const DRIFT_PAUSE_MS = 400;
// the drift line's point, as an offset from the followed site at (icon at
// offset sp), and its kind ('line' or 'ahead'); or null
function driftLine(t, at, sp, now) {
  const D = window.rdcDebug.drift === false ? null : driftTable();
  const s = track ? track.steps : [], n = s.length;
  if (!D || !n || now - s[n - 1].t1 > DRIFT_PAUSE_MS) return null;
  const row = D.keyed.get(sim.grid()[at]);
  if (row === undefined) return null;
  const k = latestKey(t), si = k === null ? 0 : Math.max(0, D.d.scenarios.indexOf(k));
  let ei = D.d.rows[row][si];
  if ((ei === null || ei === undefined) && si) ei = D.d.rows[row][0];
  if (ei === null || ei === undefined) return null;
  const E = D.d.entries[ei];
  let p;
  if (E.v) { const f = 1 - sp[2]; p = [E.c[0] - E.v[0] * f, E.c[1] - E.v[1] * f]; }
  else p = [sp[0] + E.e[0], sp[1] + E.e[1]];
  // (within reach of the icon: full weight to 1 cell, none past 2)
  const off = Math.hypot(p[0] - sp[0], p[1] - sp[1]), w = E.v ? Math.max(0, Math.min(1, 2 - off)) : 1;
  if (w <= 0) return null;
  return { p: [sp[0] + (p[0] - sp[0]) * w, sp[1] + (p[1] - sp[1]) * w], kind: E.v ? 'line' : 'ahead' };
}
// The goal this page's character is walking to, and the distance its steps
// cover: tap to go (models/lib/goto.pl: target X-Y in the terminal's
// memory, a route over the world's neighbours) or the sandbox's tap goal
// (compass keys only: steps along the axes).
const dist = {
  moore: (q, r) => Math.max(Math.abs(q), Math.abs(r)),
  axes: (q, r) => Math.abs(q) + Math.abs(r),
  hex: (q, r) => (Math.abs(q) + Math.abs(r) + Math.abs(q + r)) / 2,
};
// the site of terminal t's tap-to-go target (target X-Y in its memory), or null
function gotoTarget(t) {
  const m = t && t.mem && t.mem.size ? game.memText(t.mem, 'target') : undefined, x = m && /^(-?\d+)-(-?\d+)$/.exec(m.replace(/\s+/g, ''));
  return x ? game.siteAt(+x[1], +x[2]) : null;
}
function goalOf(t) {
  if (SANDBOX) return goal ? { site: goal.site, metric: dist.axes } : null;
  const g = gotoTarget(t);
  return g !== null ? { site: g, metric: hexTiles ? dist.hex : meta.world.degree === 4 ? dist.axes : dist.moore } : null;
}
// the goal line's point, as an offset from the followed site at, whose icon
// is at offset sp; or null
function goalLine(t, at, sp) {
  const g = t && t.site >= 0 ? goalOf(t) : null;
  if (!g) { goalTrack = null; return null; }
  const [uq, ur] = game.relDelta(g.site, at), pq = uq + sp[0], pr = ur + sp[1];   // (from the goal)
  if (!goalTrack || goalTrack.game !== game || goalTrack.goal !== g.site) goalTrack = { game, goal: g.site, wq: uq, wr: ur };
  const D0 = g.metric(goalTrack.wq, goalTrack.wr);
  if (!(D0 >= 1)) return null;
  const f = Math.min(D0, g.metric(pq, pr)) / D0, lq = goalTrack.wq * f, lr = goalTrack.wr * f;
  if (Math.hypot(pq - lq, pr - lr) > 1.6) { goalTrack.wq = uq; goalTrack.wr = ur; return null; }   // (a detour: a new line from here)
  return [lq - uq, lr - ur];
}
// What the camera eases toward now: {site, oq, or, line} (null: nothing to follow).
function cameraTarget(now) {
  const t = game && me !== null ? game.terminal(me) : null;
  const at = t ? (t.site >= 0 ? t.site : t.last) : game && game.cursors.length ? game.cursors[0].site : undefined;
  if (at === undefined || at < 0) return null;
  trackStep(at, now);
  const sp = slideOffset(at, now), gl = window.rdcDebug.goalLines === false ? null : goalLine(t, at, sp);
  const dl = gl ? null : driftLine(t, at, sp, now), cl = gl || dl ? null : cycleLine(now), p = gl || (dl && dl.p) || cl || sp;
  return (camTarget = { site: at, oq: p[0], or: p[1], line: gl ? 'goal' : dl ? (dl.kind === 'line' ? 'drift' : 'ahead') : cl ? 'cycle' : null });
}

// bond_style/2 (meta.bond_styles): each port of a styled pair draws half a
// bond, from its cell's centre to the edge it points through, so a bond whose
// ports agree is one line and a dangling port a stub; where a cell's two
// ports of the pair turn, the corner is rounded. bondDirs(code): per style,
// the directions of the code's ports.
let bondLook = null;
const bondCache = new Map();
function prepareBonds(m) {
  bondCache.clear();
  const b = m.bond_styles;
  bondLook = b ? { tagMask: (1n << BigInt(b.tag_bits)) - 1n,
                   styles: b.styles.map(st => ({ ...st, ports: st.ports.map(p => ({ tag: BigInt(p.tag), mask: BigInt(p.mask), encs: p.encs.map(BigInt) })) })) } : null;
}
function bondDirs(code) {
  let r = bondCache.get(code);
  if (r) return r;
  const tag = code & bondLook.tagMask;
  r = bondLook.styles.map(st => {
    const dirs = [];
    for (const p of st.ports) if (p.tag === tag) { const d = p.encs.indexOf(code & p.mask); if (d >= 0) dirs.push(d); }
    return dirs;
  });
  bondCache.set(code, r); return r;
}
function drawBonds(code, x, y) {
  const all = bondDirs(code);
  for (let k = 0; k < all.length; k++) {
    const dirs = all[k]; if (!dirs.length) continue;
    const st = bondLook.styles[k], ends = dirs.map(d => { const [dx, dy] = meta.world.neighbours[d], [sx, sy] = screenVec(dx, dy); return [x + sx * T / 2, y + sy * T / 2]; });
    ctx.save(); ctx.lineCap = 'round'; ctx.lineJoin = 'round'; ctx.strokeStyle = st.color; ctx.lineWidth = Math.max(1, st.width * T);
    ctx.beginPath();
    if (ends.length === 2) { ctx.moveTo(...ends[0]); ctx.arcTo(x, y, ...ends[1], st.radius * T); ctx.lineTo(...ends[1]); }
    else for (const e of ends) { ctx.moveTo(x, y); ctx.lineTo(...e); }
    ctx.stroke(); ctx.restore();
  }
}

// view (the sandbox's camera): {rect: {x, y, w, h}, cq, cr, main}: the cells
// around lattice point (cq, cr) at T pixels a cell, clipped to rect; main is
// the board itself (it animates and maps the pointer), else a miniview.
let tileAlpha = 1;
// what this page's terminal sees (sight/2), once a frame (draw)
let frameSight = null;
// a site as drawn: [code, dim, dark] (sight/2: unseen cells are dark; with
// remember/1, cells seen before are drawn as last seen, dimmed)
function lookAt(i, g = sim.grid(), sight = frameSight) {
  if (sight && !sight.visible.has(i)) return sight.seen && sight.seen.has(i) ? [sight.seen.get(i), true, false] : [g[i], false, true];
  return [g[i], false, false];
}
function drawTiles(view = null) {
  const g = sim.grid(), sight = frameSight, now = performance.now();
  const main = !view || view.main;
  if (view) { ctx.save(); ctx.beginPath(); ctx.rect(view.rect.x, view.rect.y, view.rect.w, view.rect.h); ctx.clip(); }
  const cursorSites = new Set(game && game.cursors ? game.cursors.map(c => c.site) : []);
  const z = hexTiles ? T * 0.78 : T - 4;
  // a state's icons at (x, y), all turned by a - (the first's angle) if a is given
  const drawIcon = (ic, x, y, a) => {
    const da = a === undefined || ic.angle === undefined ? 0 : a - ic.angle;
    for (const d of ic.draws) {
      if (!d.entry.img) continue;
      const zz = z * d.scale, ang = (d.angle || 0) + da;
      ctx.save(); ctx.translate(x + d.dx * T, y + d.dy * T); if (ang) ctx.rotate(ang);
      ctx.drawImage(d.entry.img, -zz / 2, -zz / 2, zz, zz); ctx.restore();
    }
  };
  // 1. where each site is drawn and what it shows (lookAt)
  const placed = new Map();
  const place = (i, px, py) => { if (!placed.has(i)) placed.set(i, [px, py, ...lookAt(i, g, sight)]); };
  if (view) {
    const { x, y, w, h } = view.rect, cxp = x + w / 2, cyp = y + h / 2;
    const iq = Math.floor(view.cq), ir = Math.floor(view.cr), fq = view.cq - iq, fr = view.cr - ir;
    const base = offsetSiteV(0, iq, ir), [cx0, cy0] = screenVec(fq, fr), hx = w / (2 * T), hy = h / (2 * T);
    if (main) tileView = { base, fq, fr, cx: cxp, cy: cyp };
    const rows = Math.ceil((hy + 1) / (hexTiles ? SQ3 / 2 : 1)) + 1, cols = Math.ceil(hx) + rows + 2;
    // (a board smaller than the view shows once: each site where it is
    // nearest the centre)
    const best = new Map();
    for (let dr = -rows; dr <= rows; dr++) for (let dq = -cols; dq <= cols; dq++) {
      const [sx, sy] = screenVec(dq, dr);
      if (Math.abs(sx - cx0) > hx + 1 || Math.abs(sy - cy0) > hy + 1) continue;
      const i = offsetSiteV(base, dq, dr), d = Math.hypot(sx - cx0, sy - cy0), b = best.get(i);
      if (!b || d < b[2]) best.set(i, [cxp + (sx - cx0) * T, cyp + (sy - cy0) * T, d]);
    }
    for (const [i, [px, py]] of best) place(i, px, py);
  } else if (V !== N || (game && game.viewBy.size)) {
    // a view: cells around the camera, at their screen offsets from it (it
    // follows this terminal's character, or where it was last; watching,
    // the first cursor)
    const tg = cameraTarget(now);
    let { base, fq, fr } = tg ? follow(tg.site, tg.oq, tg.or, now) : { base: 0, fq: 0, fr: 0 };
    if (viewPan.q || viewPan.r) {         // (the move tool's pan)
      const q = fq + viewPan.q, r = fr + viewPan.r, iq = Math.floor(q), ir = Math.floor(r);
      base = offsetSiteV(base, iq, ir); fq = q - iq; fr = r - ir;
    }
    // (the canvas is V cells across, or wider or taller when fitBoard has
    // fitted it to the screen; a site the screen shows twice is drawn where
    // it is nearest the centre)
    const [cx0, cy0] = screenVec(fq, fr), hx = canvas.width / (2 * T), hy = canvas.height / (2 * T), cx = canvas.width / 2, cy = canvas.height / 2;
    tileView = { base, fq, fr, cx, cy };
    const rows = Math.ceil((hy + 1) / (hexTiles ? SQ3 / 2 : 1)) + 1, cols = Math.ceil(hx) + rows + 2, best = new Map();
    for (let dr = -rows; dr <= rows; dr++) for (let dq = -cols; dq <= cols; dq++) {
      const [sx, sy] = screenVec(dq, dr);
      if (Math.abs(sx - cx0) > hx + 1 || Math.abs(sy - cy0) > hy + 1) continue;
      const i = offsetSiteV(base, dq, dr), d = Math.hypot(sx - cx0, sy - cy0), b = best.get(i);
      if (!b || d < b[2]) best.set(i, [cx + (sx - cx0) * T, cy + (sy - cy0) * T, d]);
    }
    for (const [i, [px, py]] of best) place(i, px, py);
  } else {
    // the whole board: on a hex world row r is shifted r/2 cells, wrapping
    tileView = null;
    for (let i = 0; i < g.length; i++) {
      const q = i % N, r = Math.floor(i / N);
      const sx = hexTiles ? (q + r / 2) % N : q, sy = hexTiles ? r * SQ3 / 2 : r;
      place(i, (sx + 0.5) * T, (sy + (hexTiles ? 1 / SQ3 : 0.5)) * T);
    }
  }
  // 2. what the next frame's moves are found among (detectFrame)
  if (main) {
    const visibleCodes = new Map();
    for (const [i, p] of placed) if (!p[4] && !p[3]) visibleCodes.set(i, p[2]);
    prevCodes = visibleCodes;
  }
  // 3. cells, with the icons of cells an animation is arriving in left out;
  // light/3: each lit cell multiplied by the light reaching it (dimmed or
  // tinted below 1), and brightened where it is above 1
  const light = game && game.lightMap ? game.lightMap([...placed].filter(([, p]) => !p[3] && !p[4]).map(([i]) => i), now / 1000) : null;
  if (!view) { ctx.fillStyle = '#000'; ctx.fillRect(0, 0, canvas.width, canvas.height); }
  for (const [i, [px, py, code, dim, dark]] of placed) {
    if (dark) { ctx.globalAlpha = tileAlpha; cellPath(px, py); ctx.fillStyle = '#000'; ctx.fill(); continue; }
    ctx.globalAlpha = (dim ? 0.35 : 1) * tileAlpha;
    cellPath(px, py); ctx.fillStyle = css(rgbOf(code)); ctx.fill();
    if (bondLook) drawBonds(code, px, py);
    const ic = iconFor(code);
    if (ic && (!main || !anims.has(i))) drawIcon(ic, px, py);
    const f = light && light.get(i);
    if (f) {
      const ch = v => Math.round(255 * Math.min(1, v)), up = v => Math.round(160 * Math.min(1, Math.max(0, v - 1)));
      ctx.globalCompositeOperation = 'multiply'; cellPath(px, py); ctx.fillStyle = `rgb(${ch(f[0])},${ch(f[1])},${ch(f[2])})`; ctx.fill();
      if (f[0] > 1 || f[1] > 1 || f[2] > 1) { ctx.globalCompositeOperation = 'lighter'; cellPath(px, py); ctx.fillStyle = `rgb(${up(f[0])},${up(f[1])},${up(f[2])})`; ctx.fill(); }
      ctx.globalCompositeOperation = 'source-over';
    }
  }
  ctx.globalAlpha = tileAlpha;
  // 4. the sliding and turning icons, on top, and the cursors' outlines
  // (sliding with their icons)
  if (main) for (const [j, a] of anims) {
    const p = placed.get(j), ic = p && iconFor(p[2]);
    if (!p || !ic) { anims.delete(j); continue; }
    const [oq, or, ang, done] = animState(a, now), [sx, sy] = screenVec(oq, or);
    drawIcon(ic, p[0] + sx * T, p[1] + sy * T, ang);
    if (done) anims.delete(j);
  }
  // the tap-to-go target, ringed, and a dashed line to it from the character
  const gt = main && !SANDBOX && game && me !== null ? game.terminal(me) : null, gs = gt && gt.site >= 0 ? gotoTarget(gt) : null;
  if (gs !== null && placed.has(gs) && placed.has(gt.site)) {
    const p = placed.get(gs), c = placed.get(gt.site), [oq, or] = slideOffset(gt.site, now), [sx, sy] = screenVec(oq, or);
    ctx.save(); ctx.strokeStyle = '#74e0c8'; ctx.lineWidth = Math.max(2, T / 14);
    ctx.setLineDash([T / 6, T / 6]); ctx.beginPath(); ctx.moveTo(c[0] + sx * T, c[1] + sy * T); ctx.lineTo(p[0], p[1]); ctx.globalAlpha = 0.6 * tileAlpha; ctx.stroke();
    ctx.setLineDash([]); ctx.globalAlpha = tileAlpha; ctx.beginPath(); ctx.arc(p[0], p[1], T * 0.36, 0, 2 * Math.PI); ctx.stroke(); ctx.restore();
  }
  for (const i of cursorSites) {
    const p = placed.get(i); if (!p || p[4]) continue;
    const [oq, or] = main ? slideOffset(i, now) : [0, 0], [sx, sy] = screenVec(oq, or);
    cellPath(p[0] + sx * T, p[1] + sy * T); ctx.lineWidth = Math.max(2, T / 16); ctx.strokeStyle = '#fff'; ctx.stroke();
  }
  ctx.globalAlpha = 1;
  if (view) ctx.restore();
}
// The cell under canvas pixel (px, py) of a tile drawing, as [x, y].
function tileCell(px, py) {
  const round = (x, z) => {               // nearest hex (cube rounding)
    const y = -x - z; let rx = Math.round(x), rz = Math.round(z), ry = Math.round(y);
    const ex = Math.abs(rx - x), ez = Math.abs(rz - z), ey = Math.abs(ry - y);
    if (ex > ey && ex > ez) rx = -ry - rz; else if (ez > ey) rz = -rx - ry;
    return [rx, rz];
  };
  const toLattice = (sx, sy) => hexTiles ? round(sx - sy / SQ3, sy * 2 / SQ3) : [Math.round(sx), Math.round(sy)];
  let i;
  if (tileView) {
    const { base, fq, fr, cx, cy } = tileView, [cx0, cy0] = screenVec(fq, fr);
    const [dq, dr] = toLattice((px - cx) / T + cx0, (py - cy) / T + cy0);
    i = offsetSiteV(base, dq, dr);
  } else {
    const sy = py / T - (hexTiles ? 1 / SQ3 : 0.5), sx = px / T - 0.5;
    const r = Math.round(hexTiles ? sy * 2 / SQ3 : sy);
    if (r < 0 || r >= N) return null;
    const q = Math.round(hexTiles ? sx - r / 2 : sx);
    i = ((r % N + N) % N) * N + ((q % N + N) % N);
  }
  return [i % N, Math.floor(i / N)];
}

function renderLegend(counts, total) {
  const top = [...counts.entries()].sort((a, b) => b[1].n - a[1].n).slice(0, 10);
  $('legend').innerHTML = top.map(([c, e]) =>
    `<i style="background:${css(c)}"></i><span title="${decode(meta.cell_type, e.code)}">${decode(meta.cell_type, e.code)}</span><em>${(100 * e.n / total).toFixed(1)}%</em>`).join('') +
    (counts.size > 10 ? `<i></i><span>${counts.size - 10} more colors</span><em></em>` : '');
}

function showProfile(p) {
  const cert = meta.certificate.total_worst_case_per_attempt;
  $('c-max').textContent = p.max; $('c-mean').textContent = p.mean.toFixed(1);
  $('c-p50').textContent = p.p50; $('c-p99').textContent = p.p99; $('c-n').textContent = fmt(p.attempts);
  // histogram up to the certificate
  const h = $('hist'), hc = h.getContext('2d'), W = h.width, H = h.height;
  const bins = new Uint32Array(prof.x.memory.buffer, prof.x.prof_ptr(), prof.meta.profile_bins);
  const top = Math.max(cert, p.max) * 1.05, nb = 90, agg = new Float64Array(nb);
  for (let i = 0; i < bins.length; i++) if (bins[i]) agg[Math.min(nb - 1, Math.floor(i / top * nb))] += bins[i];
  const mx = Math.max(...agg) || 1;
  hc.clearRect(0, 0, W, H); hc.fillStyle = '#74e0c8';
  for (let b = 0; b < nb; b++) { const bh = (H - 12) * Math.sqrt(agg[b] / mx); hc.fillRect(b * W / nb, H - 10 - bh, W / nb - 1, bh); }
  const x = cert / top * W; hc.fillStyle = '#ffb4a2'; hc.fillRect(x - 1, 0, 2, H - 10);
  hc.fillStyle = '#6f8ba0'; hc.font = '10px sans-serif'; hc.fillText('0', 2, H - 1);
  hc.fillText(`certificate ${cert}`, Math.min(x + 4, W - 90), 10);
}

// ---------------------------------------------------------------- UI
function renderSwatches() {
  $('swatches').innerHTML = '';
  box.particles.filter(p => p.paint).forEach(p => {
    const b = document.createElement('button');
    b.className = 'swatch' + (p === box.current ? ' on' : '');
    if (p.prolog) { b.textContent = p.term; b.style.width = 'auto'; b.style.padding = '0 6px'; }
    else b.style.background = css(rgbOf(p.code));
    const label = hooks.label && hooks.label(p);          // (the sandbox names its swatches)
    if (label) {
      b.textContent = label; b.classList.add('named');
      if (!p.prolog) { const c = rgbOf(p.code), lum = 0.3 * (c >> 16) + 0.59 * ((c >> 8) & 255) + 0.11 * (c & 255); b.style.color = lum > 110 ? '#06111c' : '#e6f0fa'; }
    }
    b.title = p.term; b.setAttribute('aria-label', (p.prolog ? 'Tool: ' : 'Brush: ') + p.term);
    b.onclick = () => { box.current = p; if (moveTool()) $('tool').value = ''; renderSwatches(); if (hooks.picked) hooks.picked(p); };
    $('swatches').appendChild(b);
  });
  $('brushname').textContent = box.current ? box.current.term : '';
  const swPanel = $('swatches').closest('.panel, #tools');
  if (swPanel) swPanel.hidden = !box.current;              // nothing to paint (an empty palette)
  syncToolControls(); renderSupply();
}
// The controls show the selected particle's tools and ranges.
function syncToolControls() {
  const p = box.current;
  if (!p) {                                                 // (nothing to paint: the viewer still offers Move map)
    if (!SANDBOX) { $('tool').innerHTML = '<option value="move">Move map</option>'; $('tool').value = 'move'; markMoving(); }
    return;
  }
  const prev = $('tool').value, tools = SANDBOX ? p.tools : ['move', ...p.tools];   // (the sandbox has its own move button)
  $('tool').innerHTML = tools.map(t => `<option value="${t}">${{ move: 'Move map', brush: 'Brush', spray: 'Spray' }[t]}</option>`).join('');
  $('tool').value = tools.includes(prev) ? prev : p.tools[0];
  markMoving();
  const r = $('radius'); r.min = p.radius.min; r.max = p.radius.max; r.value = p.radius.value;
  r.disabled = p.radius.min === p.radius.max;
  const q = $('spray'); q.value = rateToSlider(p); q.disabled = p.rate.min === p.rate.max;
  toolLabels();
}
// The rate slider (0..100) is logarithmic between the particle's limits.
const rateToSlider = p => p.rate.max === p.rate.min ? 0 : 100 * Math.log(p.rate.value / p.rate.min) / Math.log(p.rate.max / p.rate.min);
const sliderToRate = (p, v) => +(p.rate.min * (p.rate.max / p.rate.min) ** (v / 100)).toPrecision(2);
function renderSupply() {
  const p = box && box.current, el = $('supply');
  el.textContent = p && p.supply ? `${Math.floor(p.supply.stock)} / ${p.supply.capacity} left` : '';
}
function renderInfo() {
  const m = meta, c = m.certificate, p = m.plan;
  const rows = m.case_info.map(k => `<tr><td>${k.clause}</td><td class="code">${esc(k.head)}</td><td class="code">${esc(k.key_fields.join(', ') || '-')}</td><td class="num">${k.table_size}</td></tr>`).join('');
  $('info').innerHTML = `
    <p>${m.source}: ${m.states.toLocaleString()} legal states in ${m.state_bits} bits.
    ${m.cases} residual cases, merged into ${p.units} units in ${p.groups} dispatch groups (${p.dispatch}).
    Tables ${m.table_bytes.toLocaleString()} bytes; module ${m.module_bytes.toLocaleString()} bytes.
    Bound M = ${m.bound.toPrecision(4)} (analyzer ${p.analyser_bound.toPrecision(4)}).
    World: ${m.world.name} (${m.world.degree} neighbors, periodic).${m.directional ? ' The model uses directions.' : ''}
    ${m.clocks ? `Per-cell clocks: ${m.clocks.classes.map(c => 'shape ' + c.shape + (c.mean ? ', mean ' + c.mean : '')).filter((v, i, a) => a.indexOf(v) === i).join('; ')} (event-driven).` : ''}
    Worst case ${c.total_worst_case_per_attempt} instructions per attempt (${c.attempt_worst_case} in rules + ${c.per_attempt_overhead} bond choice and update).</p>
    ${m.unfolding.length ? '<p>' + m.unfolding.map(esc).join('<br>') + '</p>' : ''}
    <table><tr><th>clause</th><th>case</th><th>key fields</th><th>table</th></tr>${rows}</table>`;
}
const esc = s => String(s).replace(/[&<>"]/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c]));

function site(ev) {
  const r = canvas.getBoundingClientRect();
  if (tiles) return tileCell((ev.clientX - r.left) / r.width * canvas.width, (ev.clientY - r.top) / r.height * canvas.height);
  const px = Math.floor((ev.clientX - r.left) / r.width * S * N), y = Math.floor((ev.clientY - r.top) / r.height * N);
  if (px < 0 || y < 0 || px >= S * N || y >= N) return null;
  if (S === 1) return [px, y];          // unsheared worlds are drawn cell for pixel (draw())
  // invert the sheared drawing: display column -> cell column
  const dc = Math.floor(((px - (y % S)) + S * N) % (S * N) / S);
  const x = ((dc - Math.floor(y / S)) % N + N) % N;
  return [x, y];
}
let painting = false, spraying = false, sprayAt = null;
// The viewer's move tool (chosen when a character joins): touching the board
// paints nothing, and a drag pans a view (a window around a cursor) away from
// the cursor, until the next key press brings it back.
const moveTool = () => !SANDBOX && $('tool').value === 'move';
function markMoving() { if (!SANDBOX) document.body.classList.toggle('moving', moveTool()); }
let viewPan = { q: 0, r: 0 }, panDrag = null;
// In a game, paint goes through the game's log so that replays include it.
const placeAt = i => box.current.prolog ? game && game.paintWith(i, box.current.prolog, me)
                   : game ? game.paint(i, box.current.code) : box.place(sim, i);
const siteIndex = (x, y) => ((y % N + N) % N) * N + (x % N + N) % N;
function paint(ev) {
  const s = site(ev); if (!s || !box.current || moveTool()) return;
  if ($('tool').value === 'spray') { sprayAt = s; return; }
  const [cx, cy] = s, R = box.current.radius.value;
  for (let dy = -R; dy <= R; dy++) for (let dx = -R; dx <= R; dx++)
    if (dx * dx + dy * dy <= R * R + R) placeAt(siteIndex(cx + dx, cy + dy));
}
// Spray: cells chosen uniformly in the disc, at the particle's rate (cells per
// second, a Poisson count per frame) while the pointer is held.
function spray(dt) {
  const p = box.current;
  if (!sprayAt || !p) return;
  const R = p.radius.value + 0.5, mean = p.rate.value * dt;
  let n = 0;
  if (mean > 30) n = Math.max(0, Math.round(mean + Math.sqrt(mean) * gauss()));
  else { const L = Math.exp(-mean); for (let u = Math.random(); u > L; u *= Math.random()) n++; }
  for (let k = 0; k < n; k++) {
    const r = R * Math.sqrt(Math.random()), a = 2 * Math.PI * Math.random();
    placeAt(siteIndex(sprayAt[0] + Math.round(r * Math.cos(a)), sprayAt[1] + Math.round(r * Math.sin(a))));
  }
}
const gauss = () => Math.sqrt(-2 * Math.log(1 - Math.random())) * Math.cos(2 * Math.PI * Math.random());
// The viewer's move tool also zooms a view (two fingers pinch; the wheel
// zooms whenever the view is zoomable), and its pointer (a hover, or a
// touch) picks the cell the description shows.
const pointers = new Map();
let pinchV = null;
canvas.addEventListener('pointerdown', ev => {
  if (SANDBOX && zoomPointerDown(ev)) return;                 // (a pinch, or the move tool's pan and tap)
  const s = site(ev);
  if (goMode && !SANDBOX) {                                    // (Go to: a tap sets the target, on pointerup)
    pointers.set(ev.pointerId, { x: ev.clientX, y: ev.clientY }); canvas.setPointerCapture(ev.pointerId);
    goTap = pointers.size === 1 && s ? { x: ev.clientX, y: ev.clientY, i: s[1] * N + s[0] } : null;
  }
  if (moveTool() || goMode) {
    if (!pointers.has(ev.pointerId)) { pointers.set(ev.pointerId, { x: ev.clientX, y: ev.clientY }); canvas.setPointerCapture(ev.pointerId); }
    if (pointers.size === 2 && zoomable()) {
      const [a, b] = [...pointers.values()];
      pinchV = { d: Math.hypot(a.x - b.x, a.y - b.y) || 1, z: zoomCells }; panDrag = null; recenter = null;
      return;
    }
    if (s && ev.shiftKey) { if (box.pick(sim.grid()[s[1] * N + s[0]])) renderSwatches(); return; }
    panDrag = { x: ev.clientX, y: ev.clientY, q: viewPan.q, r: viewPan.r }; recenter = null;
    if (s) describeAt = s[1] * N + s[0];
    return;
  }
  if (!s) return;
  if (ev.shiftKey) {
    if (box.pick(sim.grid()[s[1] * N + s[0]])) renderSwatches();
    return;
  }
  painting = true; spraying = $('tool').value === 'spray'; canvas.setPointerCapture(ev.pointerId); paint(ev);
});
canvas.addEventListener('pointermove', ev => {
  if (SANDBOX && zoomPointerMove(ev)) return;
  if (pointers.has(ev.pointerId)) pointers.set(ev.pointerId, { x: ev.clientX, y: ev.clientY });
  if (pinchV) {
    if (pointers.size === 2) {
      const [a, b] = [...pointers.values()], [lo, hi] = zoomLimits();
      zoomCells = zoomGoal = Math.min(hi, Math.max(lo, pinchV.z * pinchV.d / (Math.hypot(a.x - b.x, a.y - b.y) || 1)));
    }
    return;
  }
  if (panDrag && tileView) {
    const k = canvas.width / canvas.getBoundingClientRect().width / T, dy = (ev.clientY - panDrag.y) * k, dx = (ev.clientX - panDrag.x) * k;
    const dr = hexTiles ? dy / (SQ3 / 2) : dy, dq = hexTiles ? dx - dr / 2 : dx;
    viewPan = { q: panDrag.q - dq, r: panDrag.r - dr };
  }
  const s = site(ev);
  if (s) { const code = sim.grid()[s[1] * N + s[0]]; $('inspect').textContent = `(${s[0]}, ${s[1]})  ${decode(meta.cell_type, code)}`; }
  if (s && moveTool() && (panDrag || ev.pointerType === 'mouse')) describeAt = s[1] * N + s[0];
  if (painting) paint(ev);
});
let goTap = null;
const stop = ev => {
  if (goTap && ev && ev.type === 'pointerup') {
    if (Math.hypot(ev.clientX - goTap.x, ev.clientY - goTap.y) < 8 && gotoAllowed()) { game.paintWith(goTap.i, 'goto', me); goMode = false; }
  }
  goTap = null;
  painting = false; spraying = false; sprayAt = null; panDrag = null;
  if (ev) { pointers.delete(ev.pointerId); if (pointers.size < 2) pinchV = null; }
  if (SANDBOX && ev) zoomPointerUp(ev);
};
$('tool').addEventListener('change', markMoving);
canvas.addEventListener('pointerup', stop);
canvas.addEventListener('pointercancel', stop);
canvas.addEventListener('pointerleave', ev => { if (ev.pointerType === 'mouse' && !panDrag) describeAt = null; });
if (!SANDBOX) canvas.addEventListener('wheel', ev => {
  if (!zoomable()) return;
  ev.preventDefault(); zoomBy(Math.exp(ev.deltaY * 0.002));
}, { passive: false });

// ---------------------------------------------------------------- zoom
// The play view's zoom (playCells, zoomCells): zoomable while playing a
// character in a view. The buttons and the wheel set a goal zoomCells eases
// to; a pinch sets it directly. A key that drives the character
// (playKey) recentres the view and zooms back to playCells over
// RECENTER_MS, and cancels a walk to a tapped cell.
const zoomable = () => !SANDBOX && tiles && document.body.classList.contains('playing') && (V !== N || !!(game && game.viewBy.size));
const zoomLimits = () => [5, Math.max(playCells, Math.min(N, 64))];
let zoomT = 0;
function zoomBy(f) { const [lo, hi] = zoomLimits(); recenter = null; zoomGoal = Math.min(hi, Math.max(lo, zoomGoal * f)); }
function stepZoom(now) {
  const dt = Math.min(100, now - (zoomT || now)); zoomT = now;
  if (recenter) {
    const p = Math.min(1, (now - recenter.t0) / RECENTER_MS), e = p * p * (3 - 2 * p);
    viewPan = { q: recenter.q * (1 - e), r: recenter.r * (1 - e) };
    zoomCells = zoomGoal = recenter.z * (playCells / recenter.z) ** e;
    if (p >= 1) recenter = null;
  } else if (zoomCells !== zoomGoal) {
    zoomCells *= (zoomGoal / zoomCells) ** (1 - Math.exp(-dt / 70));
    if (Math.abs(Math.log(zoomGoal / zoomCells)) < 1e-3) zoomCells = zoomGoal;
  }
}
function playKey() {
  describeAt = null; goMode = false;
  // a walk to a tapped cell in progress stops: the goto tool used on the
  // character's own cell, whose route is empty, ends it (through the game's
  // events, so that replays keep it)
  const t = game && me !== null ? game.terminal(me) : null;
  if (!SANDBOX && t && t.site >= 0 && gotoTarget(t) !== null && gotoAllowed()) game.paintWith(t.site, 'goto', me);
  if (viewPan.q || viewPan.r || zoomCells !== playCells || zoomGoal !== playCells)
    recenter = { t0: performance.now(), q: viewPan.q, r: viewPan.r, z: zoomCells };
}
// the tap-to-go target on a board drawn a pixel a cell (unsheared worlds)
function drawGotoPixels() {
  const t = !SANDBOX && game && me !== null ? game.terminal(me) : null, gs = t && t.site >= 0 && S === 1 ? gotoTarget(t) : null;
  if (gs === null) return;
  const k = Math.max(0.15, N / 160);
  ctx.save(); ctx.strokeStyle = '#74e0c8'; ctx.lineWidth = k;
  ctx.setLineDash([2 * k, 2 * k]); ctx.globalAlpha = 0.7; ctx.beginPath(); ctx.moveTo(t.site % N + 0.5, Math.floor(t.site / N) + 0.5); ctx.lineTo(gs % N + 0.5, Math.floor(gs / N) + 0.5); ctx.stroke();
  ctx.setLineDash([]); ctx.globalAlpha = 1; ctx.strokeRect(gs % N - 0.5, Math.floor(gs / N) - 0.5, 2, 2); ctx.restore();
}
function restartGame() { choosing = true; reset(); }
// Go to: when this page's character may use the goto paint tool
// (models/lib/goto.pl, with tool_for/2 deciding who may), the Go to button
// arms it, and the next tap on the board sends the character to that cell
// (a drag still pans). The target is ringed and a dashed line joins the
// character to it (the route keeps nearest that line).
let goMode = false;
const gotoAllowed = () => !SANDBOX && !!game && me !== null && (game.g.paint_tools || []).includes('goto') && game.toolAllowed(me, 'goto')
                          && !!game.terminal(me) && game.terminal(me).site >= 0;
if (!SANDBOX) {
  $('zoom-in').onclick = () => zoomBy(1 / 1.5);
  $('zoom-out').onclick = () => zoomBy(1.5);
  $('status-open').onclick = () => openStatus();
  $('st-close').onclick = closeStatus;
  $('goto').onclick = () => { goMode = !goMode && gotoAllowed(); };
}

// ---------------------------------------------------------------- description
// The description of a cell (the game's describe(site, terminal) when it has
// one: {text, term}, the text depending on the state and on who looks;
// else the state's name, underscores as spaces, and its full term), shown
// while playing for the cell the character faces (its icon's face/1, else
// its last step, else its own cell), or, with the move tool, the cell under
// the pointer or the last touch, until a key drives the character again. A
// tap on the panel shows or hides the term.
let describeAt = null, descKey = '', descAt = 0;
function describeSite(i) {
  if (game && typeof game.describe === 'function') {
    try { const d = game.describe(i, me); if (d && (d.text || d.term)) return d; } catch (e) { /* the state's name below */ }
  }
  const [code, , dark] = lookAt(i);
  if (dark) return { text: 'unseen', term: '' };
  const term = decode(meta.cell_type, code), name = /^[a-z][A-Za-z0-9_]*/.exec(term);
  return { text: (name ? name[0] : term).replace(/_/g, ' '), term };
}
function facingSite(t) {
  const f = look.drawsOf(sim.grid()[t.site]).find(d => d.face !== null && d.face !== undefined);
  let dir = f ? f.face : null;
  const st = track && track.game === game && track.site === t.site && track.steps[track.steps.length - 1];
  if (dir === null && st) { const k = meta.world.neighbours.findIndex(([x, y]) => x === st.q && y === st.r); if (k >= 0) dir = k; }
  return dir === null ? t.site : game.neighbour(t.site, dir);
}
function renderDescription(now) {
  const el = $('hud-desc'); if (!el) return;
  const t = game && me !== null ? game.terminal(me) : null, show = !!t && t.site >= 0 && document.body.classList.contains('playing');
  if (el.hidden === show) el.hidden = !show;
  if (!show) { descKey = ''; return; }
  if (describeAt !== null && !(describeAt >= 0 && describeAt < N * N)) describeAt = null;
  const i = describeAt ?? facingSite(t), key = `${i}:${lookAt(i)[0]}`;
  if (key === descKey && now - descAt < 500) return;
  descKey = key; descAt = now;
  const d = describeSite(i);
  el.querySelector('.text').textContent = d.text || '';
  el.querySelector('.term').textContent = d.term || '';
}
if ($('hud-desc')) $('hud-desc').onclick = () => $('hud-desc').classList.toggle('brief');

// ---------------------------------------------------------------- status screen
// A modal screen the player opens (the status button on the board, Escape,
// or Tab on the board) and closes to resume: two live maps (the cells
// around the character, and the whole level with the character marked),
// what the character carries (its state taken apart), and the characters
// to restart as. It opens by itself when a game starts. The game waits
// while it is open (as the Pause button does: no ticks run, and the clock
// skips the time on resuming), unless it was paused already.
let statusOpen = false, statusWasRunning = false, statusAt = 0;
function openStatus() {
  if (SANDBOX || !game) return;
  if (!statusOpen) {
    statusOpen = true; statusWasRunning = running;
    // (a terminal joins at the next tick: at the start, that tick runs now,
    // so that the screen shows the character)
    if (game.k === 0 && !game.over) game.tick();
    if (running) setRunning(false);
  }
  goMode = false;
  $('status').hidden = false; statusAt = 0;
  $('st-title').textContent = choosing ? 'Choose a character' : 'Status';
  $('st-chars-title').textContent = choosing ? 'Play as' : 'Restart as';
  $('st-close').textContent = choosing ? 'Play' : 'Resume';
  renderStatus(performance.now());
  $('st-close').focus();
}
function closeStatus() {
  if (!statusOpen) return;
  statusOpen = false; choosing = false; $('status').hidden = true;
  if (statusWasRunning && !running) setRunning(true);
  if ($('status').contains(document.activeElement)) document.activeElement.blur();
}
window.addEventListener('keydown', ev => {
  if (SANDBOX || !game || !document.body.classList.contains('playing') && !statusOpen) return;
  const onBoard = ev.target === document.body || ev.target === canvas || $('status').contains(ev.target);
  if (ev.key === 'Escape' || (ev.key === 'Tab' && onBoard && !ev.shiftKey)) {
    if (typing(ev.target)) return;
    ev.preventDefault();
    if (statusOpen) closeStatus(); else openStatus();
  }
});
// A term as text, parsed: {name, args} (atoms, numbers and strings are
// {name, args: []}), lists as {name: '[]', args}; null if it does not parse.
function parseText(s) {
  let i = 0;
  const ws = () => { while (s[i] === ' ') i++; };
  const term = () => {
    ws();
    if (s[i] === '[') {
      i++; const args = []; ws();
      if (s[i] === ']') { i++; return { name: '[]', args }; }
      for (;;) { args.push(term()); ws(); if (s[i] === ',') { i++; continue; } if (s[i] === ']') { i++; break; } throw 0; }
      return { name: '[]', args };
    }
    let name = '';
    if (s[i] === "'" || s[i] === '"') { const q = s[i++]; const j = i; while (i < s.length && s[i] !== q) i++; name = s.slice(j - 1, ++i); }
    else { const j = i; while (i < s.length && !'(),[] '.includes(s[i])) i++; name = s.slice(j, i); }
    if (!name) throw 0;
    const args = [];
    if (s[i] === '(') { i++; for (;;) { args.push(term()); ws(); if (s[i] === ',') { i++; continue; } if (s[i] === ')') { i++; break; } throw 0; } }
    return { name, args };
  };
  try { const t = term(); ws(); return i === s.length ? t : null; } catch { return null; }
}
const termText = t => t.name === '[]' ? `[${t.args.map(termText).join(',')}]` : t.args.length ? `${t.name}(${t.args.map(termText).join(',')})` : t.name;
// A held object's description: the game's describeTerm(term, terminal) when
// it has one, else the object's name (or number), underscores as spaces.
function describeTerm(text, t) {
  if (game && typeof game.describeTerm === 'function') {
    try { const d = game.describeTerm(text, me); if (d && (d.text || d.term)) return d; } catch (e) { /* the name below */ }
  }
  return { text: (t ? (t.name === '[]' ? 'list' : t.name.replace(/^'|'$/g, '')) : text).replace(/_/g, ' '), term: text };
}
// What the character carries: the state itself (described as a cell is),
// then each of its arguments, and the arguments of a compound one (a kit,
// a bag) in its place.
function inventory() {
  const t = game.terminal(me);
  if (!t || t.site < 0) return [];
  const whole = describeSite(t.site), items = [{ ...whole, whole: true }];
  const top = parseText(decode(meta.cell_type, sim.grid()[t.site]));
  if (!top) return items;
  for (const a of top.args) for (const b of a.args.length && a.name !== '[]' ? a.args : a.name === '[]' ? a.args : [a]) {
    const d = describeTerm(termText(b), b);
    items.push({ ...d, empty: b.name === 'none' && !b.args.length });
  }
  return items;
}
function renderStatus(now) {
  if (!statusOpen) return;
  if (now - statusAt > 500) {          // what it carries (twice a second; the board waits)
    statusAt = now;
    const html = inventory().map(d => `<div class="item${d.whole ? ' whole' : ''}${d.empty ? ' empty' : ''}"><b>${esc(d.text || '')}</b>${d.term && d.term !== d.text ? `<div class="term">${esc(d.term)}</div>` : ''}</div>`).join('')
               || '<div class="item empty"><b>not on the board</b></div>';
    if ($('st-inv').innerHTML !== html) $('st-inv').innerHTML = html;
  }
  // the local map: the view around the camera, through drawTiles
  const lc = $('st-local'), gc = $('st-global'), t = game.terminal(me);
  const dpr = window.devicePixelRatio || 1, W = Math.max(60, Math.round(lc.clientWidth * dpr)) || 360;
  for (const c of [lc, gc]) if (c.width !== W) { c.width = W; c.height = W; }
  const lx = lc.getContext('2d'); lx.fillStyle = '#000'; lx.fillRect(0, 0, W, W);
  const at = t ? (t.site >= 0 ? t.site : t.last) : undefined;
  if (at !== undefined && at >= 0) {
    const c = cam && cam.game === game ? cam : { base: at, fq: 0, fr: 0 }, keepT = T, keepCtx = ctx;
    ctx = lx; T = W / Math.min(playCells, N);
    try { drawTiles({ rect: { x: 0, y: 0, w: W, h: W }, cq: c.base % N + c.fq, cr: Math.floor(c.base / N) + c.fr, main: false }); }
    finally { ctx = keepCtx; T = keepT; }
  }
  // the whole level: the board a pixel a cell, scaled, the character ringed
  const gx = gc.getContext('2d');
  if (!statusPix) statusPix = document.createElement('canvas');
  if (statusPix.width !== S * N || statusPix.height !== N) { statusPix.width = S * N; statusPix.height = N; }
  statusPix.getContext('2d').putImageData(image, 0, 0);
  gx.fillStyle = '#000'; gx.fillRect(0, 0, W, W); gx.imageSmoothingEnabled = false;
  const k = W / Math.max(S * N, N);
  gx.drawImage(statusPix, 0, 0, S * N * k, N * k);
  if (at !== undefined && at >= 0) {
    const q = at % N, rr = Math.floor(at / N), x = (((q + Math.floor(rr / S)) % N) * S + rr % S) * k, y = rr * k, r = Math.max(5 * dpr, k * 1.2);
    gx.strokeStyle = '#fff'; gx.lineWidth = 2 * dpr; gx.beginPath(); gx.arc(x + S * k / 2, y + k / 2, r, 0, 2 * Math.PI); gx.stroke();
    gx.strokeStyle = '#74e0c8'; gx.beginPath(); gx.arc(x + S * k / 2, y + k / 2, r + 2 * dpr, 0, 2 * Math.PI); gx.stroke();
  }
}
let statusPix = null;

$('run').onclick = () => setRunning(!running);
function setRunning(on) {
  running = on;
  const rb = $('run');
  if (rb.querySelector('svg')) { rb.classList.toggle('paused', !running); rb.title = running ? 'Pause' : 'Run'; rb.setAttribute('aria-label', rb.title); }   // (the sandbox's icon button)
  else rb.textContent = running ? 'Pause' : 'Run';
  if (running && game) gameWall = performance.now() - game.k / TICKS * 1000;   // no catch-up after a pause
}

// ---------------------------------------------------------------- game layer
// Keys go to the game when it binds them (and not while typing in the editor).
const typing = t => t.tagName === 'TEXTAREA' || t.tagName === 'SELECT' || (t.tagName === 'INPUT' && !['checkbox', 'radio', 'button'].includes(t.type));
const gameKey = ev => game && !typing(ev.target) && !statusOpen
                      && me !== null && game.g.keys.some(k => k.code === ev.key);
$('hud-msg-ok').onclick = () => { if (game && game.modalFor(me)) game.ack(me); };
window.addEventListener('keydown', ev => {
  if (game && game.modalFor(me) && !game.over && (ev.key === 'Enter' || ev.key === ' ')) { ev.preventDefault(); game.ack(me); }
});
window.addEventListener('keydown', ev => { if (gameKey(ev)) { ev.preventDefault(); if (goal) releaseGoal(); playKey(); held.add(ev.key); if (!ev.repeat) game.keyDown(ev.key, me); } });
window.addEventListener('keyup', ev => { if (gameKey(ev)) { ev.preventDefault(); held.delete(ev.key); game.keyUp(ev.key, me); } });
window.addEventListener('blur', () => held.clear());
// The game keys this page holds down (keyboard or buttons). A script may
// release a terminal's keys (release/2: tap to go lets go of every arrow
// when its walk ends or is cancelled); a key still held here is pressed
// again, through the game's key events, so replays keep it.
const held = new Set();
function reassertKeys() {
  const t = game && me !== null ? game.terminal(me) : null;
  if (!t || !held.size) return;
  for (const code of held) if (!t.down.has(code) && !game.queue.some(e => e[0] === 'down' && e[1] === me && e[2] === code)) game.keyDown(code, me);
}
// On-screen keys for the character this page plays (its keys, from the
// compiler: name, step, relative, moves, rules). Four keys whose steps are
// up, left, right and down and which the same rules read form a compass.
// Keys that turn the character left and right form a keypad, with forward
// above them, backward below and reverse between when it has such keys. A
// pad that moves the character (else the first) sits in the bottom left
// corner, any other pad and every other key (a round button) in the bottom
// right. Nothing here looks at a key's name, except to label it: a
// one-letter key shows its letter, a longer one the arrow of what it does.
// Holding a button holds the key.
const COMPASS = [['0,-1', '▲', 2, 1], ['-1,0', '◀', 1, 2], ['1,0', '▶', 3, 2], ['0,1', '▼', 2, 3]];
function compasses(keys) {
  const byRules = new Map();
  for (const k of keys) if (k.step) {
    const r = JSON.stringify(k.rules), slot = String(k.step);
    if (!byRules.has(r)) byRules.set(r, new Map());
    const m = byRules.get(r); if (!m.has(slot)) m.set(slot, k); else m.set(slot, null);   // (two keys one way: no compass)
  }
  const out = [];
  for (const m of byRules.values())
    if (COMPASS.every(([slot]) => m.get(slot))) out.push(COMPASS.map(([slot, glyph, col, row]) => ({ k: m.get(slot), glyph, col, row })));
  return out;
}
const KEYPAD = { forward: ['▲', 2, 1], left: ['↺', 1, 2], reverse: ['⤾', 2, 2], right: ['↻', 3, 2], backward: ['▼', 2, 3] };
function keypad(keys) {
  const role = r => keys.find(k => k.relative === r);
  if (!role('left') || !role('right')) return [];
  return [Object.entries(KEYPAD).filter(([r]) => role(r)).map(([r, [glyph, col, row]]) => ({ k: role(r), glyph, col, row }))];
}
let padFor = null;
function buildPads() {
  const ch = game && me !== null ? game.g.characters.find(c => c.name === $('character').value) : null;
  const id = ch ? meta.source + '|' + ch.name : null;
  if (id === padFor) return;
  padFor = id;
  const dir = $('pad-dir'), act = $('pad-act');
  dir.innerHTML = ''; act.innerHTML = '';
  if (!ch) { dir.hidden = act.hidden = true; return; }
  const keys = (ch.keys || []).filter(k => game.g.keys.some(g => g.key === k.name));
  const button = (k, label) => {
    const code = game.g.keys.find(g => g.key === k.name).code, b = document.createElement('button');
    b.type = 'button'; b.setAttribute('aria-label', k.name); b.textContent = label;
    const press = ev => { ev.preventDefault(); b.setPointerCapture(ev.pointerId); b.classList.add('down'); if (goal) releaseGoal(); playKey(); held.add(code); if (game && me !== null) game.keyDown(code, me); };
    const lift = () => { if (!b.classList.contains('down')) return; b.classList.remove('down'); held.delete(code); if (game && me !== null) game.keyUp(code, me); };
    b.addEventListener('pointerdown', press);
    for (const e of ['pointerup', 'pointercancel', 'lostpointercapture']) b.addEventListener(e, lift);
    b.addEventListener('contextmenu', ev => ev.preventDefault());
    return b;
  };
  const placed = new Set();
  const pads = [...compasses(keys), ...keypad(keys)].sort((a, b) => b.some(p => p.k.moves) - a.some(p => p.k.moves));
  pads.forEach((cs, i) => {
    const box_ = document.createElement('div'); box_.className = 'compass';
    for (const { k, glyph, col, row } of cs) {
      const b = button(k, [...k.name].length === 1 ? k.name : glyph);
      b.style.gridColumn = col; b.style.gridRow = row; box_.append(b); placed.add(k);
    }
    (i === 0 ? dir : act).append(box_);
  });
  for (const k of keys) if (!placed.has(k)) act.append(button(k, k.name));
  dir.hidden = !dir.childElementCount; act.hidden = !act.childElementCount;
}
// The characters as a row of cards, each with its starting state's icon (or
// colour), and one to watch; a card picks the character and resets.
function buildCharacters() {
  const box_ = $('chars'), sel = $('character');
  box_.innerHTML = '';
  for (const opt of sel.options) {
    const b = document.createElement('button'), ch = meta.game.characters.find(c => c.name === opt.value);
    b.type = 'button'; b.dataset.value = opt.value;
    const cv = document.createElement('canvas'); cv.width = cv.height = 72;
    b.append(cv, document.createTextNode(opt.value || 'watch'));
    b.onclick = () => { sel.value = opt.value; choosing = false; closeStatus(); reset(); };
    box_.append(b);
    paintCard(cv, ch ? BigInt(ch.state) : null, 0);
  }
  markCharacter();
}
function paintCard(cv, code, tries) {
  const c = cv.getContext('2d'), W = cv.width;
  c.clearRect(0, 0, W, W);
  if (code === null) {                    // watch: an eye, drawn
    c.strokeStyle = '#9ab3c6'; c.lineWidth = 4; c.beginPath(); c.ellipse(W / 2, W / 2, W * 0.34, W * 0.2, 0, 0, 2 * Math.PI); c.stroke();
    c.fillStyle = '#9ab3c6'; c.beginPath(); c.arc(W / 2, W / 2, W * 0.1, 0, 2 * Math.PI); c.fill(); return;
  }
  c.fillStyle = css(rgbOf(code)); c.fillRect(0, 0, W, W);
  const ic = iconFor(code);
  if (!ic) return;
  let pending = false;
  for (const d of ic.draws) {
    if (!d.entry.img) { pending = true; continue; }
    const z = W * 0.86 * d.scale;
    c.save(); c.translate(W / 2 + d.dx * W, W / 2 + d.dy * W); if (d.angle) c.rotate(d.angle);
    c.drawImage(d.entry.img, -z / 2, -z / 2, z, z); c.restore();
  }
  if (pending && tries < 20) setTimeout(() => paintCard(cv, code, tries + 1), 250);   // (icons still loading)
}
function markCharacter() {
  const v = $('character').value;
  for (const b of $('chars').children) b.setAttribute('aria-pressed', String(b.dataset.value === v));
}
// Meters in their corners, the cursors as outlines, and the ending.
function renderHud() {
  const hud = $('hud');
  if (!game) { hud.hidden = true; return; }
  hud.hidden = false;
  const corners = { top_left: [], top_right: [], bottom_left: [], bottom_right: [] }, meters = game.metersOf(me);
  for (const sh of game.g.show) {
    const v = Math.floor((meters.get(sh.meter) ?? 0) + 1e-9), st = sh.style;   // a refilling stock shows whole units
    let body;
    if (st.kind === 'number') body = `<b>${String(v).padStart(st.digits, '0')}</b>`;
    else if (st.kind === 'bar') body = `<span class="bar"><i style="width:${Math.max(0, Math.min(100, 100 * v / st.max))}%;background:${st.color}"></i></span>`;
    else body = `<span class="pips">${Array.from({ length: st.max }, (_, k) => `<i style="background:${k < v ? st.color : 'transparent'}"></i>`).join('')}</span>`;
    corners[sh.corner].push(`<div>${esc(sh.label)} ${body}</div>`);
  }
  for (const [c, items] of Object.entries(corners)) $('hud-' + c).innerHTML = items.join('');
  // the keys' buttons take the bottom corners while playing: meters there sit above them
  const o0 = game.over || (me !== null && game.terminal(me) && game.terminal(me).over), playing = me !== null && !o0;
  for (const [pad, corner] of [['pad-dir', 'bottom_left'], ['pad-act', 'bottom_right']]) {
    const el = $(pad), show = playing && el.childElementCount > 0;
    if (el.hidden === show) el.hidden = !show;
    $('hud-' + corner).style.bottom = show ? (el.offsetHeight + 10) + 'px' : '';
  }
  const r = canvas.getBoundingClientRect(), b = $('hud').getBoundingClientRect(), W = tiles ? V : N, cw = r.width / W, chh = r.height / W;
  $('hud-cursors').innerHTML = S !== 1 || tiles ? '' : game.cursors.filter(c => !tiles || V === N || (
      ((c.site % N - vx) % N + N) % N < V && ((Math.floor(c.site / N) - vy) % N + N) % N < V)).map(c => {
    const x = tiles ? ((c.site % N - vx) % N + N) % N : c.site % N, y = tiles ? ((Math.floor(c.site / N) - vy) % N + N) % N : Math.floor(c.site / N);
    return `<i style="left:${r.left - b.left + x * cw - 1}px;top:${r.top - b.top + y * chh - 1}px;width:${cw}px;height:${chh}px${c.id !== me ? ';border-style:dashed' : ''}"></i>`;
  }).join('');
  const msg = !game.over && game.modalFor(me);   // say/1, pause/1: acknowledged with OK (or Enter)
  $('hud-msg').hidden = !msg;
  if (msg && $('hud-msg-text').textContent !== msg.text) $('hud-msg-text').textContent = msg.text;
  const o = game.over || (me !== null && game.terminal(me) && game.terminal(me).over);
  $('hud-over').hidden = !o;
  if (o && $('hud-over').dataset.message !== o.message) {
    $('hud-over').dataset.message = o.message;
    $('hud-over').innerHTML = `<p>${esc(o.message)}</p>` + (SANDBOX ? '<p class="note">Reset to play again</p>' : '<button type="button" id="over-restart">Play again</button>');
    const b = $('over-restart'); if (b) b.onclick = restartGame;
  }
  if (!o) delete $('hud-over').dataset.message;
  // Go to, zoom and the status screen while playing (the zoom only for a view, which follows the character)
  const tools = $('hud-tools');
  if (tools) {
    const show = !SANDBOX && document.body.classList.contains('playing');
    if (tools.hidden === show) tools.hidden = !show;
    const z = show && zoomable();
    for (const id of ['zoom-in', 'zoom-out']) if ($(id).hidden === z) $(id).hidden = !z;
    const go = show && gotoAllowed(); if (!go) goMode = false;
    if ($('goto').hidden === go) $('goto').hidden = !go;
    if ($('goto').getAttribute('aria-pressed') !== String(goMode)) $('goto').setAttribute('aria-pressed', String(goMode));
    document.body.classList.toggle('going', goMode);
  }
  // a script that failed with an error (the game carried on without its effects)
  const errs = game.scriptErrors || [], last = errs[errs.length - 1], el = $('script-error');
  el.hidden = !last;
  if (last) { const text = `Script error (${game.scriptErrorCount} so far; the game went on without its effects): ${last.what} at tick ${last.tick}: ${last.message}`;
              if (el.textContent !== text) el.textContent = text; }
}
$('step').onclick = () => { sim.run(N * N); draw(); };
$('reset').onclick = () => { choosing = true; reset(); };
$('character').onchange = reset;
// Replays: the seed and the tick-stamped key and paint events of this game.
$('replay').onclick = () => { if (game) { pendingReplay = game.record(); choosing = false; reset(); } };
$('save-replay').onclick = () => {
  if (!game) return;
  const a = document.createElement('a');
  a.href = URL.createObjectURL(new Blob([JSON.stringify({ model: meta.source, ...game.record() })], { type: 'application/json' }));
  a.download = `${meta.source.replace(/\.pl$/, '')}-replay.json`; a.click();
};
$('load-replay').onchange = async e => {
  const f = e.target.files[0]; if (!f || !game) return;
  pendingReplay = JSON.parse(await f.text()); e.target.value = ''; choosing = false; reset();
};
$('size').onchange = reset;

$('model').onchange = e => selectModel(+e.target.value);
$('profile').onchange = e => swapTo(e.target.checked ? prof : fast);
function speedLabel() { const t = sweepsTarget(); $('speedv').textContent = t === Infinity ? 'max' : t; }
$('speed').oninput = speedLabel; $('pace').onchange = speedLabel; speedLabel();
function toolLabels() {
  const p = box && box.current; if (!p) return;
  $('radiusv').textContent = p.radius.value; $('sprayv').textContent = p.rate.value + '/s';
}
$('radius').oninput = e => { box.current.radius.value = +e.target.value; toolLabels(); };
$('spray').oninput = e => { const p = box.current; p.rate.value = sliderToRate(p, +e.target.value); toolLabels(); };

// ---------------------------------------------------------------- model editor
// The compiler runs in a worker, started the first time the editor opens.
let worker = null, workerReady = false, nextJob = 0, job = null, sources = null, editorPath = null, savedText = '';
const edStatus = (text, cls = '') => { $('ed-status').textContent = text; $('ed-status').className = 'mono ' + cls; };
const entrySource = e => e.source || `models/${e.name}.pl`;
function startWorker() {
  workerReady = false;
  worker = new Worker('compiler/rdc-worker.js');
  worker.onmessage = ({ data }) => {
    if (data.type === 'ready') { workerReady = true; $('ed-compile').disabled = false; edStatus('compiler ready'); if (hooks.ready) hooks.ready(); }
    else if (data.type === 'fatal') edStatus('compiler failed to start: ' + data.detail, 'err');
    else if (data.type === 'result' && job === data.id) { if (hooks.result) { endJob(); hooks.result(data); } else finishCompile(data); }
    else if (data.type === 'progress' && job === data.id) compileProgress(data);
    else if (data.type === 'answer') replPrint(data.text.startsWith('error:') ? 'e' : 'a', data.text);
  };
  worker.onerror = e => { edStatus('compiler error: ' + e.message, 'err'); endJob(); };
}
function endJob() { job = null; $('ed-stop').disabled = true; $('ed-compile').disabled = !workerReady; stopDots(); }
// Compile progress: the compiler reports its stages and counts within them
// (lib/rd_load.pl rd_progress); the bar gives each stage a rough share of
// a typical compile, and the dots show it is still working.
const STAGES = [['load', 'reading the model', 0.04], ['types', 'encoding the states', 0.04],
                ['reactions', 'analyzing the reactions', 0.30], ['clocks', 'tabulating clock waits', 0.15],
                ['tables', 'building rule tables', 0.17], ['units', 'merging rule tables', 0.18], ['game', 'compiling the game layer', 0.10], ['agents', 'agents', 0.02]];
let progressAt = null, dotsTimer = null, dots = 0;
function compileProgress(p) {
  if (p.stage === 'clauses') {                // within a direction of the reactions stage
    if (progressAt && progressAt.stage === 'reactions') progressAt.inner = p.total ? p.done / p.total : 0;
  } else progressAt = { stage: p.stage, done: p.done, total: p.total, inner: 0 };
  renderProgress();
}
function renderProgress() {
  if (!progressAt) return;
  const i = STAGES.findIndex(s => s[0] === progressAt.stage); if (i < 0) return;
  const [, label, w] = STAGES[i], before = STAGES.slice(0, i).reduce((a, s) => a + s[2], 0);
  const { done, total, inner } = progressAt;
  const frac = total ? Math.min(1, (done + (progressAt.stage === 'reactions' ? inner : 0)) / total) : 0;
  const count = total && progressAt.stage !== 'reactions' ? ` (${done.toLocaleString()} of ${total.toLocaleString()})`
              : total ? ` (direction ${Math.min(done + 1, total)} of ${total})` : '';
  edStatus(`compiling: ${label}${count}${'.'.repeat(dots + 1)}`);
  $('ed-progress').hidden = false; $('ed-progress').value = before + w * frac;
}
function startDots() {
  progressAt = { stage: 'load', done: 0, total: 0, inner: 0 }; dots = 0;
  clearInterval(dotsTimer);
  dotsTimer = setInterval(() => { dots = (dots + 1) % 3; renderProgress(); }, 400);
  renderProgress();
}
function stopDots() { clearInterval(dotsTimer); dotsTimer = null; progressAt = null; $('ed-progress').hidden = true; }
async function loadEditorSource() {
  if (!$('editor').open || !entry) return;
  if (!worker) { edStatus('loading compiler (about 2 MB)...'); startWorker(); }
  if (!sources) sources = await (await fetch('compiler/sources.json')).json();
  editorPath = entrySource(entry);
  let text = sources[editorPath];
  if (text === undefined && entry.sourceUrl) text = await (await fetch(entry.sourceUrl)).text();
  savedText = text ?? '';
  $('ed-text').value = savedText; markError(null); renderEditor();
  $('ed-path').textContent = editorPath;
}
function compileEdit() {
  if (!workerReady || job !== null) return;
  job = ++nextJob;
  $('ed-compile').disabled = true; $('ed-stop').disabled = false; startDots();
  worker.postMessage({ id: job, path: editorPath, text: $('ed-text').value, world: entry.world || '' });
}
async function finishCompile(r) {
  endJob();
  if (r.status !== 'ok') {
    const line = errorLine(r.detail);
    edStatus((r.status === 'rejected' ? 'rejected: ' : 'error: ') + r.detail, 'err');
    if (line) {                         // point at the line the message names
      const b = document.createElement('button'); b.className = 'ed-errlink'; b.textContent = `go to line ${line}`;
      b.onclick = () => gotoLine(line); $('ed-status').append(' ', b);
      markError(line); gotoLine(line);
    }
    return;
  }
  markError(null);
  try {
    const built = await instantiate(r.wasm.buffer, JSON.parse(r.json));
    const keep = JSON.stringify(built.meta.cell_type) === JSON.stringify(meta.cell_type)
              && built.meta.world.name === meta.world.name;
    const old = keep ? sim.grid().slice() : null;
    if (built.meta.game) await loadPlay(editorPath, $('ed-text').value);
    fast = built; prof = null;
    useBuild();
    if (keep && !meta.game) {           // same states and world: the board carries over
      sim.configure(N, N); sim.seed(Math.floor(Math.random() * 2 ** 32));
      sim.grid().set(old); box.refillAll(); lastSimTime = 0;
    } else {
      if ($('initmode').value === 'init' && !meta.init.length) $('initmode').value = 'uniform';
      reset();
    }
    edStatus(`compiled in ${r.seconds.toFixed(2)} s; ${meta.states.toLocaleString()} states; ${meta.game ? 'game restarted' : keep ? 'board kept, time restarted' : 'board reset (state space changed)'}`);
  } catch (e) { edStatus('could not run the module: ' + e.message, 'err'); }
}
$('editor').addEventListener('toggle', loadEditorSource);
$('ed-compile').onclick = compileEdit;
$('ed-revert').onclick = () => { $('ed-text').value = savedText; markError(null); };
$('ed-stop').onclick = () => { worker.terminate(); endJob(); $('ed-compile').disabled = true; edStatus('stopped; restarting compiler...'); startWorker(); };
$('ed-text').addEventListener('keydown', ev => {
  if ((ev.metaKey || ev.ctrlKey) && ev.key === 'Enter') { ev.preventDefault(); compileEdit(); }
  else if (ev.key === 'Tab' && !ev.shiftKey) {        // indent instead of leaving the editor
    ev.preventDefault();
    const t = ev.target, a = t.selectionStart;
    t.setRangeText('    ', a, t.selectionEnd, 'end'); renderEditor();
  }
});

// ---------------------------------------------------------------- editor display
// The textarea holds the text; a highlighted copy under it shows the colours,
// and the gutter the line numbers. All three scroll together.
let errLine = null;
const LINE_PX = 17.4;                    // 12px at line-height 1.45
function renderEditor() {
  const t = $('ed-text');
  $('ed-hl').innerHTML = highlight(t.value);
  const n = t.value.split('\n').length;
  $('ed-gutter').innerHTML = Array.from({ length: n }, (_, k) => k + 1 === errLine ? `<span class="err">${k + 1}</span>` : k + 1).join('\n');
  syncScroll();
}
function syncScroll() {
  const t = $('ed-text');
  $('ed-hl').scrollTop = t.scrollTop; $('ed-hl').scrollLeft = t.scrollLeft;
  $('ed-gutter').scrollTop = t.scrollTop;
  const band = $('ed-errband');
  band.hidden = !errLine;
  if (errLine) band.style.top = `${8 + (errLine - 1) * LINE_PX - t.scrollTop}px`;
}
function markError(line) { errLine = line; renderEditor(); }
function gotoLine(line) {
  const t = $('ed-text'), lines = t.value.split('\n');
  const at = lines.slice(0, line - 1).reduce((a, l) => a + l.length + 1, 0);
  t.focus(); t.setSelectionRange(at, at + (lines[line - 1] || '').length);
  t.scrollTop = Math.max(0, (line - 1) * LINE_PX - t.clientHeight / 3);
  syncScroll();
}
$('ed-text').addEventListener('input', () => { if (errLine) errLine = null; renderEditor(); });
$('ed-text').addEventListener('scroll', syncScroll);

// ---------------------------------------------------------------- REPL
// Queries run in the compiler's worker against the model the last compile
// loaded (lib/rd_repl.pl), even if that compile was rejected later on.
const history = []; let histAt = 0, nextQuery = 0;
const pendingQueries = new Map();
function replPrint(cls, text) {
  const d = document.createElement('div'); d.className = cls; d.textContent = text;
  $('repl-out').append(d); $('repl-out').scrollTop = $('repl-out').scrollHeight;
}
$('repl-in').addEventListener('keydown', ev => {
  const inp = ev.target;
  if (ev.key === 'ArrowUp' && history.length) { histAt = Math.max(0, histAt - 1); inp.value = history[histAt]; ev.preventDefault(); return; }
  if (ev.key === 'ArrowDown') { histAt = Math.min(history.length, histAt + 1); inp.value = history[histAt] ?? ''; ev.preventDefault(); return; }
  if (ev.key !== 'Enter' || !inp.value.trim()) return;
  if (!worker) { replPrint('e', 'open the editor and compile a model first'); return; }
  const q = inp.value.trim(); history.push(q); histAt = history.length; inp.value = '';
  replPrint('q', '?- ' + q);
  const id = ++nextQuery; pendingQueries.set(id, true);
  worker.postMessage({ id: 'q' + id, query: q });
});

// ---------------------------------------------------------------- the camera (sandbox)
// The board fills the screen and a camera looks at it: a centre (cq, cr) in
// lattice coordinates and z in [0, 1] between the whole map (z = 0) and the
// view around this page's cursor (z = 1), the scale in pixels a cell moving
// geometrically between them. Far out the board is drawn as one pixel a cell,
// scaled; close in as tiles (icons, bonds), crossfading between 8 and 14
// pixels a cell. By default z snaps: in to the cursor when one joins, slowly
// out to the map when it dies; the wheel and a pinch set z by hand until the
// next of those, and the map and grid buttons jump out and in. Between z =
// 0.25 and 0.75 ghostly miniviews of the two ends show in the right corners.
// The body's --zoom variable carries z for the page's overlays.
const zoom = { z: 0, target: 0, tau: 180, panQ: 0, panR: 0, alive: false, t: 0 };
const TILE0 = 8, TILE1 = 14;
const smooth = (a, b, x) => { const t = Math.min(1, Math.max(0, (x - a) / (b - a))); return t * t * (3 - 2 * t); };
let pixCanvas = null;
function zoomReset() { Object.assign(zoom, { z: 0, target: 0, tau: 180, panQ: 0, panR: 0, alive: false }); goal = null; }
function zoomTo(where) {
  zoom.panQ = zoom.panR = 0;
  if (where === 'map') Object.assign(zoom, { target: 0, tau: 220 }); else Object.assign(zoom, { target: 1, tau: 180 });
}
function sizeScreen() {
  const dpr = window.devicePixelRatio || 1, W = Math.max(1, Math.floor(innerWidth * dpr)), H = Math.max(1, Math.floor(innerHeight * dpr));
  if (canvas.width !== W || canvas.height !== H) { canvas.width = W; canvas.height = H; }
  if (canvas.style.width !== '100vw') { canvas.style.width = '100vw'; canvas.style.height = '100vh'; canvas.style.aspectRatio = 'auto'; }
}
// the view radius around the cursor (view/2, else 7) and the two scales
function zoomScales(W, H) {
  const R = game && me !== null ? (game.viewOf(me) ?? 7) : 7, m = Math.min(W, H);
  const sMin = hexTiles ? Math.min(W / (N + 0.5), H / (N * SQ3 / 2)) : Math.min(W, H) / N;
  return { sMin, sMax: Math.max(sMin * 2, m / (2 * R + 1)) };
}
const wrapD = (d) => ((d % N) + N + N / 2) % N - N / 2;
function cursorPos(now) {
  const tg = me !== null ? cameraTarget(now) : null;
  if (!tg) return null;
  const c = follow(tg.site, tg.oq, tg.or, now);
  return { q: c.base % N + c.fq, r: Math.floor(c.base / N) + c.fr };
}
function drawPixels(rect, cq, cr, s) {
  if (!pixCanvas) pixCanvas = document.createElement('canvas');
  if (pixCanvas.width !== S * N || pixCanvas.height !== N) { pixCanvas.width = S * N; pixCanvas.height = N; }
  pixCanvas.getContext('2d').putImageData(image, 0, 0);
  const sx = s / S, sy = hexTiles ? s * SQ3 / 2 : s, Wt = N * s, Ht = N * sy;
  const cx = rect.x + rect.w / 2, cy = rect.y + rect.h / 2;
  const x0 = cx - (cq + (hexTiles ? cr / 2 : 0) + 0.5) * s, y0 = cy - (cr + 0.5) * sy;
  ctx.save(); ctx.beginPath(); ctx.rect(rect.x, rect.y, rect.w, rect.h); ctx.clip(); ctx.imageSmoothingEnabled = false;
  // (along an axis where the board is smaller than the view, one copy, the
  // one centred; else every copy the view crosses)
  const kc = Math.round((cx - x0 - Wt / 2) / Wt), lc = Math.round((cy - y0 - Ht / 2) / Ht);
  const kx0 = Wt <= rect.w ? kc : Math.floor((rect.x - x0) / Wt), kx1 = Wt <= rect.w ? kc : Math.floor((rect.x + rect.w - x0) / Wt);
  const ky0 = Ht <= rect.h ? lc : Math.floor((rect.y - y0) / Ht), ky1 = Ht <= rect.h ? lc : Math.floor((rect.y + rect.h - y0) / Ht);
  for (let ky = ky0; ky <= ky1; ky++) for (let kx = kx0; kx <= kx1; kx++)
    ctx.drawImage(pixCanvas, x0 + kx * Wt, y0 + ky * Ht, S * N * sx, Ht);
  ctx.restore();
}
// screen position of site i under a camera
function siteScreen(i, rect, cq, cr, s) {
  const [dx, dy] = screenVec(wrapD(i % N - cq), wrapD(Math.floor(i / N) - cr));
  return [rect.x + rect.w / 2 + dx * s, rect.y + rect.h / 2 + dy * s];
}
function drawCamera(now) {
  sizeScreen();
  const W = canvas.width, H = canvas.height, dt = Math.min(100, now - (zoom.t || now)); zoom.t = now;
  // a cursor joined: zoom in; it died: zoom slowly out
  const t = game && me !== null ? game.terminal(me) : null;
  const alive = !!(t && t.site >= 0 && !t.over && !game.over);
  if (alive !== zoom.alive) { zoom.alive = alive; zoom.panQ = zoom.panR = 0; Object.assign(zoom, alive ? { target: 1, tau: 180 } : { target: 0, tau: 800 }); if (!alive) releaseGoal(); }
  zoom.z += (zoom.target - zoom.z) * (1 - Math.exp(-dt / zoom.tau));
  if (Math.abs(zoom.target - zoom.z) < 1e-4) zoom.z = zoom.target;
  const z = zoom.z, { sMin, sMax } = zoomScales(W, H), s = sMin * (sMax / sMin) ** z;
  const mapQ = (N - 1) / 2 - (hexTiles ? (N - 1) / 4 : 0), mapR = (N - 1) / 2, cur = cursorPos(now);
  const cq = mapQ + (cur ? z * wrapD(cur.q - mapQ) : 0) + zoom.panQ, cr = mapR + (cur ? z * wrapD(cur.r - mapR) : 0) + zoom.panR;
  zoom.view = { cq, cr, s };
  const rect = { x: 0, y: 0, w: W, h: H };
  ctx.fillStyle = '#000'; ctx.fillRect(0, 0, W, H);
  T = s;
  const ta = smooth(TILE0, TILE1, s);
  if (ta < 1) drawPixels(rect, cq, cr, s);
  {
    const iq = Math.floor(cq), ir = Math.floor(cr);
    tileView = { base: offsetSiteV(0, iq, ir), fq: cq - iq, fr: cr - ir, cx: W / 2, cy: H / 2 };
  }
  if (ta > 0) { tileAlpha = ta; drawTiles({ rect, cq, cr, main: true }); tileAlpha = 1; }
  else resetAnimation();
  // cursors (far out, where tiles do not outline them) and the tap-to-go goal
  if (ta < 1 && game) for (const c of game.cursors || []) {
    const [x, y] = siteScreen(c.site, rect, cq, cr, s), w = Math.max(6, s);
    ctx.globalAlpha = 1 - ta; ctx.lineWidth = 2; ctx.strokeStyle = '#fff'; ctx.strokeRect(x - w / 2, y - w / 2, w, w); ctx.globalAlpha = 1;
  }
  if (goal) {
    const [x, y] = siteScreen(goal.site, rect, cq, cr, s), w = Math.max(8, s * 0.7);
    ctx.lineWidth = 2; ctx.strokeStyle = '#74e0c8'; ctx.beginPath(); ctx.arc(x, y, w / 2, 0, 2 * Math.PI); ctx.stroke();
  }
  // the ghostly miniviews of the two ends
  const ghost = 0.6 * (1 - Math.abs(z - 0.5) / 0.25);
  if (ghost > 0) {
    const dpr = window.devicePixelRatio || 1, B = Math.round(0.26 * Math.min(W, H)), m = Math.round(12 * dpr);
    const out = { x: W - B - m, y: Math.round(58 * dpr), w: B, h: B }, inn = { x: W - B - m, y: H - B - Math.round(190 * dpr), w: B, h: B };
    ctx.globalAlpha = ghost;
    for (const r of [out, inn]) { ctx.fillStyle = '#000'; ctx.fillRect(r.x, r.y, r.w, r.h); }
    const so = hexTiles ? Math.min(B / (N + 0.5), B / (N * SQ3 / 2)) : B / N;
    drawPixels(out, mapQ, mapR, so);
    const R = game && me !== null ? (game.viewOf(me) ?? 7) : 7, si = B / (2 * R + 1);
    T = si; tileAlpha = ghost;
    drawTiles({ rect: inn, cq: cur ? cur.q : mapQ, cr: cur ? cur.r : mapR, main: false });
    tileAlpha = 1; T = s;
    ctx.globalAlpha = ghost; ctx.lineWidth = Math.max(1, dpr); ctx.strokeStyle = '#ffffff88';
    for (const r of [out, inn]) ctx.strokeRect(r.x + 0.5, r.y + 0.5, r.w - 1, r.h - 1);
    ctx.globalAlpha = 1;
  }
  document.body.style.setProperty('--zoom', z.toFixed(3));
  document.body.classList.toggle('zoomed-in', z > 0.8);
}

// Tap-to-go (the sandbox's move tool): a tap on the board sets a goal, and
// this page's player walks there, the page pressing the compass keys for it
// (through the game's key events, so replays keep them): each frame it holds
// the key of the larger component of the wrapped displacement. It stops on
// arrival, when the player has not moved for 1.5 s, or at any key the person
// presses.
let goal = null;
function compassCodes() {
  const ch = game && me !== null ? game.g.characters.find(c => c.name === $('character').value) : null;
  if (!ch) return null;
  const keys = (ch.keys || []).filter(k => game.g.keys.some(g => g.key === k.name)), cs = compasses(keys)[0];
  if (!cs) return null;
  const by = {};
  for (const { k } of cs) by[String(k.step)] = game.g.keys.find(g => g.key === k.name).code;
  return by;
}
function releaseGoal() { if (goal && goal.held && game && me !== null) game.keyUp(goal.held, me); goal = null; }
function setGoal(site) {
  releaseGoal();
  if (!game || me === null || hexTiles || !compassCodes()) return;
  goal = { site, held: null, last: -1, since: performance.now() };
}
function tapGo(now) {
  if (!goal) return;
  const t = game && me !== null ? game.terminal(me) : null;
  if (!t || t.site < 0) { releaseGoal(); return; }
  if (t.site === goal.site) { releaseGoal(); return; }
  if (t.site !== goal.last) { goal.last = t.site; goal.since = now; } else if (now - goal.since > 1500) { releaseGoal(); return; }
  const [dq, dr] = game.relDelta(t.site, goal.site), codes = compassCodes();
  if (!codes) { releaseGoal(); return; }
  const slot = Math.abs(dq) >= Math.abs(dr) ? `${Math.sign(dq)},0` : `0,${Math.sign(dr)}`, code = codes[slot];
  if (code && goal.held !== code) { if (goal.held) game.keyUp(goal.held, me); game.keyDown(code, me); goal.held = code; }
}

// Input on the board in the sandbox: the wheel and a two-finger pinch zoom;
// with the move tool, a drag pans and a tap sets the tap-to-go goal.
const touches = new Map();
let drag = null, pinch = null;
if (SANDBOX) {
  canvas.addEventListener('wheel', ev => {
    ev.preventDefault();
    zoom.z = Math.min(1, Math.max(0, zoom.z - ev.deltaY * 0.0015)); zoom.target = zoom.z;
  }, { passive: false });
}
function zoomPointerDown(ev) {
  touches.set(ev.pointerId, { x: ev.clientX, y: ev.clientY });
  if (touches.size === 2) {
    const [a, b] = [...touches.values()];
    pinch = { d: Math.hypot(a.x - b.x, a.y - b.y) || 1, z: zoom.z }; drag = null; painting = false; spraying = false; sprayAt = null;
    return true;
  }
  if (hooks.move && hooks.move() && !ev.shiftKey) {
    drag = { x: ev.clientX, y: ev.clientY, q: zoom.panQ, r: zoom.panR, moved: false };
    canvas.setPointerCapture(ev.pointerId);
    return true;
  }
  return false;
}
function zoomPointerMove(ev) {
  if (!touches.has(ev.pointerId)) return false;
  touches.set(ev.pointerId, { x: ev.clientX, y: ev.clientY });
  if (pinch && touches.size === 2) {
    const [a, b] = [...touches.values()], W = canvas.width, H = canvas.height, { sMin, sMax } = zoomScales(W, H);
    zoom.z = Math.min(1, Math.max(0, pinch.z + Math.log((Math.hypot(a.x - b.x, a.y - b.y) || 1) / pinch.d) / Math.log(sMax / sMin)));
    zoom.target = zoom.z; return true;
  }
  if (drag) {
    const dpr = canvas.width / canvas.getBoundingClientRect().width, s = zoom.view ? zoom.view.s : 1;
    const dx = (ev.clientX - drag.x) * dpr / s, dy = (ev.clientY - drag.y) * dpr / s;
    if (Math.hypot(ev.clientX - drag.x, ev.clientY - drag.y) > 6) drag.moved = true;
    if (drag.moved) {
      const dr = hexTiles ? dy / (SQ3 / 2) : dy, dq = hexTiles ? dx - dr / 2 : dx;
      zoom.panQ = drag.q - dq; zoom.panR = drag.r - dr;
    }
    return true;
  }
  return false;
}
function zoomPointerUp(ev) {
  touches.delete(ev.pointerId);
  if (touches.size < 2) pinch = null;
  if (drag && !drag.moved) { const sc = site(ev); if (sc) setGoal(sc[1] * N + sc[0]); }
  drag = null;
}

// ---------------------------------------------------------------- sandbox mode
// What viewer/sandbox.mjs uses: the running build and board, installing a
// compiled module (with a saved world, or a new one from begin/0), and the
// compiler worker with its progress display.
export const sandbox = {
  get meta() { return meta; }, get sim() { return sim; }, get game() { return game; }, get N() { return N; },
  get me() { return me; }, get box() { return box; },
  // a compiled module (instantiate's result) becomes the running build; the
  // board is `world` (N x N codes, N the size control's) or a new world.
  // Scripts run in the game's interpreter, without Prolog.
  install(built, world = null) {
    fast = built; prof = null; usePlay = false; useBuild();
    $('initmode').value = 'init'; $('pace').value = 'sweeps'; $('speed').value = 45;   // (a bundled model played before may have changed them)
    pendingWorld = world; reset();
  },
  // a bundled model from models/index.json (its prebuilt module, and a
  // game's scripts on the WebAssembly build of SWI-Prolog), with the cells
  // worldFor(meta) gives on the board, or a new world if it gives null
  async play(e, worldFor = () => null) {
    const built = await loadBuild(e.name, '');
    fast = built; prof = null; usePlay = false; useBuild();
    if (meta.game) await loadPlay(entrySource(e), e.sourceUrl ? await (await fetch(e.sourceUrl)).text() : undefined);
    $('initmode').value = meta.init.length ? 'init' : 'uniform';
    $('pace').value = e.pace || (meta.sweep ? 'time' : 'sweeps'); $('speed').value = e.speed || 45;
    if (e.size) $('size').value = e.size;
    pendingWorld = worldFor(meta); reset();
  },
  newWorld() { pendingWorld = null; reset(); },
  startCompiler(onReady, onResult) { hooks.ready = onReady; hooks.result = onResult; if (!worker) startWorker(); else if (workerReady) onReady(); },
  compile(path, text) {
    if (!workerReady || job !== null) return false;
    job = ++nextJob; $('ed-stop').disabled = false; startDots();
    worker.postMessage({ id: job, path, text, world: '' });
    return true;
  },
  stopCompile() { if (worker) { worker.terminate(); endJob(); edStatus('stopped; restarting compiler...'); startWorker(); } },
  get compiling() { return job !== null; },
  set label(f) { hooks.label = f; },
  set move(f) { hooks.move = f; },               // true: the move tool is on, and the board is not painted
  set picked(f) { hooks.picked = f; },           // a brush was chosen
  set joined(f) { hooks.joined = f; },           // this page's terminal joined as a character (at a reset)
  zoomTo,                                        // 'map' (all the way out) or 'grid' (in to the cursor)
  get zoom() { return { z: zoom.z, target: zoom.target, view: zoom.view, goal: goal && goal.site }; },
  setGoal,
  status: edStatus, esc, css, rgbOf,
  rerenderSwatches() { renderSwatches(); },
};

if (SANDBOX) requestAnimationFrame(frame);
else loadCatalog().then(() => requestAnimationFrame(frame)).catch(e => {
  $('inspect').innerHTML = `<span class="err">Could not load models: ${esc(e.message)}. Serve this directory over HTTP (e.g. python3 -m http.server).</span>`;
});
