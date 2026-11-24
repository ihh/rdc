// rdc viewer: loads modules compiled by rdc.pl and runs them on the main thread
// with a per-frame time budget. Colours come from the model's color/2 clauses,
// compiled to tables (meta.colors); initial weights from init/2 (meta.init).
import { instantiate, decode, randomState, readProfile, resetProfile } from '../runtime/rd_runtime.mjs';
import { ToolBox, prepareCases, matches } from '../runtime/rd_tools.mjs';
import { Game } from '../runtime/rd_game.mjs';

const $ = id => document.getElementById(id);
const canvas = $('grid'), ctx = canvas.getContext('2d');
let cat = [], entry = null, sim = null, fast = null, prof = null, meta = null;
let N = 128, S = 1, running = true, image = null, pix = null;
let colorCache = new Map(), box = null, lastSimTime = 0;
let game = null, gameWall = 0;          // the game layer (meta.game), and the wall time of its tick 0
let pendingReplay = null;               // a record to play back after the next reset
// Tile drawing (icons, or a window around a cursor): T pixels per cell, a
// window of V x V cells whose top-left cell is (vx, vy).
let tiles = false, T = 32, V = 0, vx = 0, vy = 0;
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
  entry = cat[i];
  fast = await loadBuild(entry.name, '');
  prof = entry.profile ? await loadBuild(entry.name, '-prof') : null;
  useBuild();
  $('initmode').value = meta.init.length ? 'init' : 'uniform';
  $('pace').value = entry.pace || 'sweeps'; speedLabel();
  if (entry.size) $('size').value = entry.size;
  reset();
  loadEditorSource();
}
// Make `fast` the running build: colours, tools and the description.
function useBuild() {
  $('profile').disabled = !prof; $('profile').checked = false;
  sim = fast; meta = fast.meta;
  prepareColors(meta);
  colorCache = new Map(); iconOf.clear();
  box = new ToolBox(meta, { decode, randomState });
  renderSwatches(); renderInfo();
  // a module is compiled for one world (neighbours, directions)
  $('topo').innerHTML = `<option>${meta.world.name} (${meta.world.degree} neighbours)</option>`; $('topo').disabled = true;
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
function reset() {
  game = meta.game ? new Game(fast, meta, null) : null;
  N = game && game.levelSize() ? game.levelSize() : +$('size').value;
  const seed = pendingReplay ? pendingReplay.seed : Math.floor(Math.random() * 2 ** 32);
  for (const s of [fast, prof]) if (s) { s.configure(N, N); s.seed(seed); }
  // Sheared worlds (vertical wrap shifted by H/S) are drawn as a seamless
  // rectangle: each cell S pixels wide, row r shifted by floor(r/S) cells
  // plus (r mod S) pixels. For hex (S = 2) rows are sqrt(3)/2 apart.
  S = meta.world.shear || 1;
  canvas.width = S * N; canvas.height = N;
  // icons and limited views draw cells as tiles (square worlds)
  const viewR = game && game.views.size ? Math.min(...game.views.values()) : 0;
  const sighted = !!(game && game.sights.size);
  tiles = S === 1 && (viewR > 0 || sighted || (!!meta.icons && N <= 64));
  V = viewR > 0 ? Math.min(N, 2 * viewR + 1) : N;
  if (tiles) { T = Math.max(8, Math.min(48, Math.floor(1024 / V))); canvas.width = canvas.height = V * T; }
  canvas.style.aspectRatio = S === 2 ? `${N} / ${(N * Math.sqrt(3) / 2).toFixed(2)}` : '1';
  image = ctx.createImageData(S * N, N); pix = new Uint32Array(image.data.buffer);
  const g = sim.grid(), mode = $('initmode').value;
  if (mode === 'init' && meta.init.length) for (let i = 0; i < g.length; i++) g[i] = sampleInit();
  else if (mode === 'uniform') for (let i = 0; i < g.length; i++) g[i] = randomState(meta.cell_type);
  else if (mode === 'fill') g.fill(box.current.code);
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
    if (game.g.level) game.loadLevel();
    game.box = box; game.seed = seed; game.start(); gameWall = performance.now();
    if (pendingReplay) { game.replay(pendingReplay); pendingReplay = null; }
  }
  $('replay-row').hidden = !game;
  // credit the game-icons.net authors whose icons this model uses (CC BY 3.0)
  const authors = [...new Set((tiles && meta.icons || []).filter(i => i.src.startsWith('game-icons:'))
                    .map(i => i.src.slice(11).split('/')[0]))].map(a => a[0].toUpperCase() + a.slice(1));
  $('icon-credit').hidden = !authors.length;
  if (authors.length) $('icon-credit').innerHTML = `Icons by ${esc(authors.join(' and '))}, <a href="https://game-icons.net">game-icons.net</a>, under <a href="https://creativecommons.org/licenses/by/3.0/">CC BY 3.0</a>.`;
  renderHud();
  if (sim === prof) resetProfile(prof);
  box.refillAll(); lastSimTime = 0; renderSupply();
  windowStart = performance.now(); windowAttempts = 0; windowEvents = 0;
  draw();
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
function frame(now) {
  const dt = Math.min(0.1, (now - last) / 1000); last = now;
  if (spraying) spray(dt);
  if (game) {                           // game time: tick_rate ticks per second of wall-clock time
    if (running && !game.over) {
      const due = Math.floor((now - gameWall) / 1000 * game.g.tick_rate);
      let n = 0;
      while (game.k < due && n++ < 8 && game.tick());
      if (game.k < due) gameWall = now - game.k / game.g.tick_rate * 1000;   // fell behind: drop the backlog
    }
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
    if (sim === prof) { showProfile(readProfile(prof)); resetProfile(prof); }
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
  const u32 = new Uint32Array(g.buffer, g.byteOffset, g.length * 2);
  const counts = (legendTick++ % 15 === 0) ? new Map() : null;
  for (let i = 0; i < g.length; i++) {
    const key = wide ? u32[2 * i] + u32[2 * i + 1] * 4294967296 : u32[2 * i];
    let c = colorCache.get(key);
    if (c === undefined) { c = rgbOf(g[i]); colorCache.set(key, c); if (colorCache.size > 200000) colorCache.clear(); }
    if (S === 1) pix[i] = abgr(c);
    else {
      const q = i % N, r = (i - q) / N, px = ((q + Math.floor(r / S)) % N) * S + (r % S), row = r * S * N, v = abgr(c);
      for (let k = 0; k < S; k++) pix[row + (px + k) % (S * N)] = v;
    }
    if (counts) { const e = counts.get(c); if (e) e.n++; else counts.set(c, { n: 1, code: g[i] }); }
  }
  if (tiles) drawTiles(); else ctx.putImageData(image, 0, 0);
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
function iconFor(code) {
  if (!meta.icons) return null;
  if (iconOf.has(code)) return iconOf.get(code);
  let res = null;
  for (const ic of meta.icons) {
    if (!ic.prepared) ic.prepared = prepareCases(ic.cases);
    if (matches(ic.prepared, code)) {
      const bg = rgbOf(code), lum = (0.3 * (bg >> 16) + 0.59 * ((bg >> 8) & 255) + 0.11 * (bg & 255)) / 255;
      res = iconImage(ic.src, ic.color || (lum > 0.5 ? '#000000' : '#ffffff'));
      break;
    }
  }
  iconOf.set(code, res);
  return res;
}
// The window follows the first cursor that has a view.
function drawTiles() {
  if (V < N && game) {
    const c = game.cursors.find(c => game.views.has(c.id)) || game.cursors[0];
    if (c) { vx = c.site % N - (V >> 1); vy = Math.floor(c.site / N) - (V >> 1); }
  } else { vx = 0; vy = 0; }
  const g = sim.grid(), sight = game ? game.sightOf() : null, mask = game ? game.mask : 0n;
  for (let wy = 0; wy < V; wy++) for (let wx = 0; wx < V; wx++) {
    const i = siteIndex(vx + wx, vy + wy);
    // sight/2: unseen cells are dark; with remember/1, cells seen before are
    // drawn as they were last seen, dimmed
    let code = g[i], dim = false;
    if (sight && !sight.visible.has(i)) {
      if (sight.seen && sight.seen.has(i)) { code = sight.seen.get(i); dim = true; }
      else { ctx.fillStyle = '#000'; ctx.fillRect(wx * T, wy * T, T, T); continue; }
    }
    ctx.globalAlpha = dim ? 0.35 : 1;
    ctx.fillStyle = css(rgbOf(code)); ctx.fillRect(wx * T, wy * T, T, T);
    const ic = iconFor(code);
    if (ic && ic.img) {
      const a = game && game.rotations ? game.rotations.get(code & ~mask) : undefined;
      if (a === undefined) ctx.drawImage(ic.img, wx * T + 2, wy * T + 2, T - 4, T - 4);
      else {                            // rotate/2,3: turn the icon about the cell's centre
        ctx.save(); ctx.translate(wx * T + T / 2, wy * T + T / 2); ctx.rotate(a);
        ctx.drawImage(ic.img, -T / 2 + 2, -T / 2 + 2, T - 4, T - 4); ctx.restore();
      }
    }
  }
  ctx.globalAlpha = 1;
}

function renderLegend(counts, total) {
  const top = [...counts.entries()].sort((a, b) => b[1].n - a[1].n).slice(0, 10);
  $('legend').innerHTML = top.map(([c, e]) =>
    `<i style="background:${css(c)}"></i><span title="${decode(meta.cell_type, e.code)}">${decode(meta.cell_type, e.code)}</span><em>${(100 * e.n / total).toFixed(1)}%</em>`).join('') +
    (counts.size > 10 ? `<i></i><span>${counts.size - 10} more colours</span><em></em>` : '');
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
    b.className = 'swatch' + (p === box.current ? ' on' : ''); b.style.background = css(rgbOf(p.code));
    b.title = p.term; b.setAttribute('aria-label', 'Brush: ' + p.term);
    b.onclick = () => { box.current = p; renderSwatches(); };
    $('swatches').appendChild(b);
  });
  $('brushname').textContent = box.current ? box.current.term : '';
  $('swatches').closest('.panel').hidden = !box.current;   // nothing to paint (an empty palette)
  syncToolControls(); renderSupply();
}
// The controls show the selected particle's tools and ranges.
function syncToolControls() {
  const p = box.current; if (!p) return;
  const prev = $('tool').value;
  $('tool').innerHTML = p.tools.map(t => `<option value="${t}">${t === 'brush' ? 'Brush' : 'Spray'}</option>`).join('');
  $('tool').value = p.tools.includes(prev) ? prev : p.tools[0];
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
    Bound M = ${m.bound.toPrecision(4)} (analyser ${p.analyser_bound.toPrecision(4)}).
    World: ${m.world.name} (${m.world.degree} neighbours, periodic).${m.directional ? ' The model uses directions.' : ''}
    ${m.clocks ? `Per-cell clocks: ${m.clocks.classes.map(c => 'shape ' + c.shape + (c.mean ? ', mean ' + c.mean : '')).filter((v, i, a) => a.indexOf(v) === i).join('; ')} (event-driven).` : ''}
    Worst case ${c.total_worst_case_per_attempt} instructions per attempt (${c.attempt_worst_case} in rules + ${c.per_attempt_overhead} bond choice and update).</p>
    ${m.unfolding.length ? '<p>' + m.unfolding.map(esc).join('<br>') + '</p>' : ''}
    <table><tr><th>clause</th><th>case</th><th>key fields</th><th>table</th></tr>${rows}</table>`;
}
const esc = s => String(s).replace(/[&<>"]/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c]));

function site(ev) {
  const r = canvas.getBoundingClientRect();
  if (tiles) {                          // a window of V x V tiles
    const wx = Math.floor((ev.clientX - r.left) / r.width * V), wy = Math.floor((ev.clientY - r.top) / r.height * V);
    if (wx < 0 || wy < 0 || wx >= V || wy >= V) return null;
    return [((vx + wx) % N + N) % N, ((vy + wy) % N + N) % N];
  }
  const px = Math.floor((ev.clientX - r.left) / r.width * S * N), y = Math.floor((ev.clientY - r.top) / r.height * N);
  if (px < 0 || y < 0 || px >= S * N || y >= N) return null;
  if (S === 1) return [px, y];          // unsheared worlds are drawn cell for pixel (draw())
  // invert the sheared drawing: display column -> cell column
  const dc = Math.floor(((px - (y % S)) + S * N) % (S * N) / S);
  const x = ((dc - Math.floor(y / S)) % N + N) % N;
  return [x, y];
}
let painting = false, spraying = false, sprayAt = null;
// In a game, paint goes through the game's log so that replays include it.
const placeAt = i => game ? game.paint(i, box.current.code) : box.place(sim, i);
const siteIndex = (x, y) => ((y % N + N) % N) * N + (x % N + N) % N;
function paint(ev) {
  const s = site(ev); if (!s || !box.current) return;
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
canvas.addEventListener('pointerdown', ev => {
  const s = site(ev); if (!s) return;
  if (ev.shiftKey) {
    if (box.pick(sim.grid()[s[1] * N + s[0]])) renderSwatches();
    return;
  }
  painting = true; spraying = $('tool').value === 'spray'; canvas.setPointerCapture(ev.pointerId); paint(ev);
});
canvas.addEventListener('pointermove', ev => {
  const s = site(ev);
  if (s) { const code = sim.grid()[s[1] * N + s[0]]; $('inspect').textContent = `(${s[0]}, ${s[1]})  ${decode(meta.cell_type, code)}`; }
  if (painting) paint(ev);
});
const stop = () => { painting = false; spraying = false; sprayAt = null; };
canvas.addEventListener('pointerup', stop);
canvas.addEventListener('pointercancel', stop);

$('run').onclick = () => {
  running = !running; $('run').textContent = running ? 'Pause' : 'Run';
  if (running && game) gameWall = performance.now() - game.k / game.g.tick_rate * 1000;   // no catch-up after a pause
};

// ---------------------------------------------------------------- game layer
// Keys go to the game when it binds them (and not while typing in the editor).
const gameKey = ev => game && ev.target.tagName !== 'TEXTAREA' && ev.target.tagName !== 'INPUT'
                      && (game.g.keys.some(k => k.code === ev.key) || game.g.input_keys.some(k => k.code === ev.key));
window.addEventListener('keydown', ev => { if (gameKey(ev)) { ev.preventDefault(); if (!ev.repeat) game.keyDown(ev.key); } });
window.addEventListener('keyup', ev => { if (gameKey(ev)) { ev.preventDefault(); game.keyUp(ev.key); } });
// Meters in their corners, the cursors as outlines, and the ending.
function renderHud() {
  const hud = $('hud');
  if (!game) { hud.hidden = true; return; }
  hud.hidden = false;
  const corners = { top_left: [], top_right: [], bottom_left: [], bottom_right: [] };
  for (const sh of game.g.show) {
    const v = game.meters.get(sh.meter) ?? 0, st = sh.style;
    let body;
    if (st.kind === 'number') body = `<b>${String(Math.round(v)).padStart(st.digits, '0')}</b>`;
    else if (st.kind === 'bar') body = `<span class="bar"><i style="width:${Math.max(0, Math.min(100, 100 * v / st.max))}%;background:${st.color}"></i></span>`;
    else body = `<span class="pips">${Array.from({ length: st.max }, (_, k) => `<i style="background:${k < v ? st.color : 'transparent'}"></i>`).join('')}</span>`;
    corners[sh.corner].push(`<div>${esc(sh.label)} ${body}</div>`);
  }
  for (const [c, items] of Object.entries(corners)) $('hud-' + c).innerHTML = items.join('');
  const r = canvas.getBoundingClientRect(), b = $('hud').getBoundingClientRect(), W = tiles ? V : N, cw = r.width / W, chh = r.height / W;
  $('hud-cursors').innerHTML = S !== 1 ? '' : game.cursors.filter(c => !tiles || V === N || (
      ((c.site % N - vx) % N + N) % N < V && ((Math.floor(c.site / N) - vy) % N + N) % N < V)).map(c => {
    const x = tiles ? ((c.site % N - vx) % N + N) % N : c.site % N, y = tiles ? ((Math.floor(c.site / N) - vy) % N + N) % N : Math.floor(c.site / N);
    return `<i style="left:${r.left - b.left + x * cw - 1}px;top:${r.top - b.top + y * chh - 1}px;width:${cw}px;height:${chh}px${c.lost ? ';border-style:dashed' : ''}"></i>`;
  }).join('');
  const o = game.over;
  $('hud-over').hidden = !o;
  if (o) $('hud-over').innerHTML = `<div class="${o.result}">${o.result === 'win' ? 'You win' : 'Game over'}</div><p>${esc(o.message)}</p><p class="note">Reset to play again</p>`;
}
$('step').onclick = () => { sim.run(N * N); draw(); };
$('reset').onclick = reset;
// Replays: the seed and the tick-stamped key and paint events of this game.
$('replay').onclick = () => { if (game) { pendingReplay = game.record(); reset(); } };
$('save-replay').onclick = () => {
  if (!game) return;
  const a = document.createElement('a');
  a.href = URL.createObjectURL(new Blob([JSON.stringify({ model: meta.source, ...game.record() })], { type: 'application/json' }));
  a.download = `${meta.source.replace(/\.pl$/, '')}-replay.json`; a.click();
};
$('load-replay').onchange = async e => {
  const f = e.target.files[0]; if (!f || !game) return;
  pendingReplay = JSON.parse(await f.text()); e.target.value = ''; reset();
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
    if (data.type === 'ready') { workerReady = true; $('ed-compile').disabled = false; edStatus('compiler ready'); }
    else if (data.type === 'fatal') edStatus('compiler failed to start: ' + data.detail, 'err');
    else if (data.type === 'result' && job === data.id) finishCompile(data);
  };
  worker.onerror = e => { edStatus('compiler error: ' + e.message, 'err'); endJob(); };
}
function endJob() { job = null; $('ed-stop').disabled = true; $('ed-compile').disabled = !workerReady; }
async function loadEditorSource() {
  if (!$('editor').open || !entry) return;
  if (!worker) { edStatus('loading compiler (about 2 MB)...'); startWorker(); }
  if (!sources) sources = await (await fetch('compiler/sources.json')).json();
  editorPath = entrySource(entry);
  let text = sources[editorPath];
  if (text === undefined && entry.sourceUrl) text = await (await fetch(entry.sourceUrl)).text();
  savedText = text ?? '';
  $('ed-text').value = savedText;
  $('ed-path').textContent = editorPath;
}
function compileEdit() {
  if (!workerReady || job !== null) return;
  job = ++nextJob;
  $('ed-compile').disabled = true; $('ed-stop').disabled = false; edStatus('compiling...');
  worker.postMessage({ id: job, path: editorPath, text: $('ed-text').value, world: entry.world || '' });
}
async function finishCompile(r) {
  endJob();
  if (r.status !== 'ok') { edStatus((r.status === 'rejected' ? 'rejected: ' : 'error: ') + r.detail, 'err'); return; }
  try {
    const built = await instantiate(r.wasm.buffer, JSON.parse(r.json));
    const keep = JSON.stringify(built.meta.cell_type) === JSON.stringify(meta.cell_type)
              && built.meta.world.name === meta.world.name;
    const old = keep ? sim.grid().slice() : null;
    fast = built; prof = null;
    useBuild();
    if (keep && !meta.game) {           // same states and world: the board carries over
      sim.configure(N, N); sim.seed(Math.floor(Math.random() * 2 ** 32));
      sim.grid().set(old); box.refillAll(); lastSimTime = 0;
    } else {
      if ($('initmode').value === 'init' && !meta.init.length) $('initmode').value = 'uniform';
      reset();
    }
    edStatus(`compiled in ${r.seconds.toFixed(2)} s; ${meta.states.toLocaleString()} states; board ${keep ? 'kept, time restarted' : 'reset (state space changed)'}`);
  } catch (e) { edStatus('could not run the module: ' + e.message, 'err'); }
}
$('editor').addEventListener('toggle', loadEditorSource);
$('ed-compile').onclick = compileEdit;
$('ed-revert').onclick = () => { $('ed-text').value = savedText; };
$('ed-stop').onclick = () => { worker.terminate(); endJob(); $('ed-compile').disabled = true; edStatus('stopped; restarting compiler...'); startWorker(); };
$('ed-text').addEventListener('keydown', ev => {
  if ((ev.metaKey || ev.ctrlKey) && ev.key === 'Enter') { ev.preventDefault(); compileEdit(); }
});

loadCatalog().then(() => requestAnimationFrame(frame)).catch(e => {
  $('inspect').innerHTML = `<span class="err">Could not load models: ${esc(e.message)}. Serve this directory over HTTP (e.g. python3 -m http.server).</span>`;
});
