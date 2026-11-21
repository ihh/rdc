// rdc viewer: loads modules compiled by rdc.pl and runs them on the main thread
// with a per-frame time budget. Colours come from the model's color/2 clauses,
// compiled to tables (meta.colors); initial weights from init/2 (meta.init).
import { instantiate, decode, randomState, readProfile, resetProfile } from '../runtime/rd_runtime.mjs';

const $ = id => document.getElementById(id);
const canvas = $('grid'), ctx = canvas.getContext('2d');
let cat = [], entry = null, sim = null, fast = null, prof = null, meta = null;
let N = 128, S = 1, running = true, image = null, pix = null;
let colorCache = new Map(), brush = null, palette = [];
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
  $('profile').disabled = !prof; $('profile').checked = false;
  sim = fast; meta = fast.meta;
  prepareColors(meta);
  colorCache = new Map();
  palette = meta.init.map(s => ({ code: BigInt(s.code), term: s.term, w: s.weight }));
  // small state spaces: every state is a brush (weight 0 unless init/2 names it)
  if (meta.states <= 24) for (let k = 0; k < 2000 && palette.length < meta.states; k++) {
    const c = randomState(meta.cell_type);
    if (!palette.some(p => p.code === c)) palette.push({ code: c, term: decode(meta.cell_type, c), w: 0 });
  }
  if (!palette.some(p => p.w > 0)) palette.forEach(p => { p.w = 1; });
  if (!palette.length) for (let k = 0; k < 6; k++) { const c = randomState(meta.cell_type); palette.push({ code: c, term: decode(meta.cell_type, c), w: 1 }); }
  brush = palette[0];
  renderSwatches(); renderInfo();
  $('initmode').value = meta.init.length ? 'init' : 'uniform';
  // a module is compiled for one world (neighbours, directions)
  $('topo').innerHTML = `<option>${meta.world.name} (${meta.world.degree} neighbours)</option>`; $('topo').disabled = true;
  $('c-cert').textContent = meta.certificate.total_worst_case_per_attempt;
  $('pace').value = entry.pace || 'sweeps'; speedLabel();
  if (entry.size) $('size').value = entry.size;
  reset();
}

// ---------------------------------------------------------------- grid setup
function rnd() { return Math.random(); }
function sampleInit() {
  let t = 0; for (const p of palette) t += p.w;
  let x = rnd() * t; for (const p of palette) { x -= p.w; if (x < 0) return p.code; }
  return palette[palette.length - 1].code;
}
function reset() {
  N = +$('size').value;
  for (const s of [fast, prof]) if (s) { s.configure(N, N); s.seed(Math.floor(Math.random() * 2 ** 32)); }
  // Sheared worlds (vertical wrap shifted by H/S) are drawn as a seamless
  // rectangle: each cell S pixels wide, row r shifted by floor(r/S) cells
  // plus (r mod S) pixels. For hex (S = 2) rows are sqrt(3)/2 apart.
  S = meta.world.shear || 1;
  canvas.width = S * N; canvas.height = N;
  canvas.style.aspectRatio = S === 2 ? `${N} / ${(N * Math.sqrt(3) / 2).toFixed(2)}` : '1';
  image = ctx.createImageData(S * N, N); pix = new Uint32Array(image.data.buffer);
  const g = sim.grid(), mode = $('initmode').value;
  if (mode === 'init' && meta.init.length) for (let i = 0; i < g.length; i++) g[i] = sampleInit();
  else if (mode === 'uniform') for (let i = 0; i < g.length; i++) g[i] = randomState(meta.cell_type);
  else if (mode === 'fill') g.fill(brush.code);
  else { // clumped: Voronoi blobs of sampled states
    const pts = Array.from({ length: 8 }, () => [rnd() * N, rnd() * N, meta.init.length ? sampleInit() : randomState(meta.cell_type)]);
    for (let y = 0; y < N; y++) for (let x = 0; x < N; x++) {
      let best = 0, bd = Infinity;
      pts.forEach(([px, py], k) => { const dx = Math.min(Math.abs(x - px), N - Math.abs(x - px)), dy = Math.min(Math.abs(y - py), N - Math.abs(y - py)); if (dx * dx + dy * dy < bd) { bd = dx * dx + dy * dy; best = k; } });
      g[y * N + x] = pts[best][2];
    }
  }
  if (sim === prof) resetProfile(prof);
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
  if (running && sim && $('pace').value === 'time') {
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
  ctx.putImageData(image, 0, 0);
  if (counts) renderLegend(counts, g.length);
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
  palette.forEach(p => {
    const b = document.createElement('button');
    b.className = 'swatch' + (p === brush ? ' on' : ''); b.style.background = css(rgbOf(p.code));
    b.title = p.term; b.setAttribute('aria-label', 'Brush: ' + p.term);
    b.onclick = () => { brush = p; renderSwatches(); };
    $('swatches').appendChild(b);
  });
  $('brushname').textContent = brush ? brush.term : '';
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
  const px = Math.floor((ev.clientX - r.left) / r.width * S * N), y = Math.floor((ev.clientY - r.top) / r.height * N);
  if (px < 0 || y < 0 || px >= S * N || y >= N) return null;
  if (S === 1) return [px, y];          // unsheared worlds are drawn cell for pixel (draw())
  // invert the sheared drawing: display column -> cell column
  const dc = Math.floor(((px - (y % S)) + S * N) % (S * N) / S);
  const x = ((dc - Math.floor(y / S)) % N + N) % N;
  return [x, y];
}
let painting = false, spraying = false, sprayAt = null;
const put = (x, y) => { const i = ((y + N) % N) * N + (x + N) % N; sim.grid()[i] = brush.code; sim.touch(i); };  // touch: event-driven kernels resample the cell
function paint(ev) {
  const s = site(ev); if (!s || !brush) return;
  if ($('tool').value === 'spray') { sprayAt = s; return; }
  const [cx, cy] = s, R = +$('radius').value;
  for (let dy = -R; dy <= R; dy++) for (let dx = -R; dx <= R; dx++)
    if (dx * dx + dy * dy <= R * R + R) put(cx + dx, cy + dy);
}
// Spray: cells chosen uniformly in the disc, at the spray rate (cells per
// second, a Poisson count per frame) while the pointer is held.
const sprayRate = () => Math.round(10 ** (+$('spray').value / 25));
function spray(dt) {
  if (!sprayAt || !brush) return;
  const R = +$('radius').value + 0.5, mean = sprayRate() * dt;
  let n = 0;
  if (mean > 30) n = Math.max(0, Math.round(mean + Math.sqrt(mean) * gauss()));
  else { const L = Math.exp(-mean); for (let p = Math.random(); p > L; p *= Math.random()) n++; }
  for (let k = 0; k < n; k++) {
    const r = R * Math.sqrt(Math.random()), a = 2 * Math.PI * Math.random();
    put(sprayAt[0] + Math.round(r * Math.cos(a)), sprayAt[1] + Math.round(r * Math.sin(a)));
  }
}
const gauss = () => Math.sqrt(-2 * Math.log(1 - Math.random())) * Math.cos(2 * Math.PI * Math.random());
canvas.addEventListener('pointerdown', ev => {
  const s = site(ev); if (!s) return;
  if (ev.shiftKey) {
    const code = sim.grid()[s[1] * N + s[0]];
    let p = palette.find(q => q.code === code);
    if (!p) { p = { code, term: decode(meta.cell_type, code), w: 0 }; palette.push(p); if (palette.length > 40) palette.splice(meta.init.length, 1); }
    brush = p; renderSwatches(); return;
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

$('run').onclick = () => { running = !running; $('run').textContent = running ? 'Pause' : 'Run'; };
$('step').onclick = () => { sim.run(N * N); draw(); };
$('reset').onclick = reset;
$('size').onchange = reset;

$('model').onchange = e => selectModel(+e.target.value);
$('profile').onchange = e => swapTo(e.target.checked ? prof : fast);
function speedLabel() { const t = sweepsTarget(); $('speedv').textContent = t === Infinity ? 'max' : t; }
$('speed').oninput = speedLabel; $('pace').onchange = speedLabel; speedLabel();
const toolLabels = () => { $('radiusv').textContent = $('radius').value; $('sprayv').textContent = sprayRate() + '/s'; };
$('radius').oninput = toolLabels; $('spray').oninput = toolLabels; toolLabels();

loadCatalog().then(() => requestAnimationFrame(frame)).catch(e => {
  $('inspect').innerHTML = `<span class="err">Could not load models: ${esc(e.message)}. Serve this directory over HTTP (e.g. python3 -m http.server).</span>`;
});
