// The viewer page playing Pipeline in a real browser (headless Chrome, driven
// by the puppeteer-core package; skipped without it or without Chrome), at a
// phone's width: the status screen opens at the start (the game waiting),
// with the characters, what the runner carries and two live maps, and
// closes to play; Escape opens and closes it, and a card restarts as that
// character; the play view is 16 cells across the board's shorter side; a runner holding an
// arrow slides for as long as its clock's delay (Simulation.pendingClock),
// at constant speed, without stopping between steps; the zoom buttons and a
// pinch zoom, a drag pans, and a key brings the view back; the description
// panel names the cell faced; and the page
// never scrolls sideways.
//   node tests/test_viewer_page.mjs
import http from 'node:http'; import fs from 'node:fs'; import path from 'node:path';
import assert from 'node:assert/strict';

const root = path.resolve(path.dirname(new URL(import.meta.url).pathname), '..');
const CHROME = process.env.CHROME || '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome';
let puppeteer;
try { puppeteer = (await import('puppeteer-core')).default; } catch { console.log('viewer page: skipped (npm install for puppeteer-core)'); process.exit(0); }
if (!fs.existsSync(CHROME)) { console.log(`viewer page: skipped (no Chrome at ${CHROME}; set CHROME)`); process.exit(0); }

const types = { '.html': 'text/html', '.js': 'text/javascript', '.mjs': 'text/javascript', '.json': 'application/json', '.wasm': 'application/wasm', '.data': 'application/octet-stream', '.svg': 'image/svg+xml' };
const server = http.createServer((req, res) => {
  const f = path.join(root, decodeURIComponent(new URL(req.url, 'http://x').pathname));
  if (!f.startsWith(root) || !fs.existsSync(f) || fs.statSync(f).isDirectory()) { res.writeHead(404); res.end(); return; }
  res.writeHead(200, { 'Content-Type': types[path.extname(f)] || 'application/octet-stream' }); fs.createReadStream(f).pipe(res);
}).listen(0);
const port = server.address().port;
const browser = await puppeteer.launch({ executablePath: CHROME, headless: 'new' });
const errors = [];
const page = await browser.newPage();
await page.setViewport({ width: 390, height: 844, deviceScaleFactor: 2, isMobile: true, hasTouch: true });
page.on('pageerror', e => errors.push(String(e)));
page.on('console', m => { if (m.type() === 'error' && !m.text().startsWith('Failed to load resource')) errors.push(m.text()); });
page.on('response', r => { if (r.status() >= 400 && !/favicon\.ico|models\/local\/index\.json/.test(r.url())) errors.push(`${r.status()} ${r.url()}`); });
const sleep = ms => new Promise(r => setTimeout(r, ms));
const state = () => page.evaluate(() => {
  const D = window.rdcDebug, shown = id => { const e = document.getElementById(id); return !!e && !e.hidden && getComputedStyle(e).display !== 'none'; };
  return { choosing: D.choosing, status: D.statusOpen, running: D.running, k: D.game.k, inv: document.querySelectorAll('#st-inv .item').length, tools: shown('hud-tools'), desc: shown('hud-desc'), zoom: D.zoom, T: D.T,
           text: document.querySelector('#hud-desc .text').textContent, term: document.querySelector('#hud-desc .term').textContent,
           sideways: document.documentElement.scrollWidth > innerWidth };
});
try {
  await page.goto(`http://localhost:${port}/viewer/index.html?model=pipeline`);
  await page.waitForFunction(() => window.rdcDebug && window.rdcDebug.game && window.rdcDebug.game.cursors.length > 0, { timeout: 60000, polling: 250 });
  await sleep(1500);
  let s = await state();
  assert.ok(s.choosing && s.status && !s.running, 'the status screen opens at the start, the game waiting');
  assert.ok(s.inv > 3, `it lists what the runner carries (${s.inv} items)`);
  const mapsLit = await page.evaluate(() => ['st-local', 'st-global'].map(id => { const c = document.getElementById(id), d = c.getContext('2d').getImageData(0, 0, c.width, c.height).data; let n = 0; for (let i = 0; i < d.length; i += 4) if (d[i] + d[i + 1] + d[i + 2] > 30) n++; return n; }));
  assert.ok(mapsLit.every(n => n > 100), `both maps are drawn (${mapsLit})`);
  await sleep(300); assert.equal((await state()).k, s.k, 'no ticks while it is open');
  await page.click('#st-close'); await sleep(400);
  s = await state();
  assert.ok(!s.status && s.running && s.k > 1, 'Play closes it and the game runs');
  await page.keyboard.press('Escape'); await sleep(100);
  assert.ok((await state()).status, 'Escape opens it');
  await page.keyboard.press('Escape'); await sleep(100);
  assert.ok(!(await state()).status, 'and closes it');
  assert.ok(s.tools && s.desc && !s.sideways, 'zoom, restart and the description show; no sideways scroll');
  assert.equal(s.zoom.cells, 16, 'the play view is 16 cells across');
  const side = await page.evaluate(() => { const c = document.getElementById('grid'); return Math.min(c.width, c.height); });
  assert.ok(Math.abs(side / s.T - 16) < 1e-6, `16 cells across the shorter side (${side / s.T})`);
  assert.ok(s.text.length > 0 && s.term.length > 0, `the description names the cell faced: ${s.text} | ${s.term}`);

  // a runner holding an arrow: each slide's length from its clock, at constant speed
  await page.evaluate(() => { window.__slides = []; const D = window.rdcDebug; let last = null;
    const loop = () => { const t = D.game.terminal(D.me), a = t && D.anims.get(t.site);
      if (a && a.slide && a !== last) { last = a; window.__slides.push({ t0: a.t0, t1: a.t1, linear: a.linear }); }
      if (window.__slides.length < 50) requestAnimationFrame(loop); };
    requestAnimationFrame(loop); });
  let moved = false;
  for (const key of ['ArrowRight', 'ArrowDown', 'ArrowLeft', 'ArrowUp']) {
    await page.keyboard.down(key); await sleep(900); await page.keyboard.up(key); await sleep(300);
    const slides = await page.evaluate(() => window.__slides.splice(0));
    const timed = slides.filter(a => a.linear);
    if (timed.length < 2) continue;
    moved = true;
    for (const a of timed) assert.ok(a.t1 - a.t0 > 100 && a.t1 - a.t0 < 260, `a slide lasts the clock's delay of 1/6 s (${(a.t1 - a.t0).toFixed(0)} ms)`);
    for (let k = 1; k < timed.length; k++) assert.ok(timed[k].t0 - timed[k - 1].t1 < 60, `the next step comes as the slide ends (gap ${(timed[k].t0 - timed[k - 1].t1).toFixed(0)} ms)`);
    break;
  }
  assert.ok(moved, 'the runner stepped at least twice in some direction');

  // zoom: the buttons, a pinch, a drag; a key brings the view back
  // (the first room's hint comes up a couple of seconds into play and holds the keys until acknowledged:
  // acknowledge it whenever it shows, as a player would)
  await page.evaluate(() => { const m = document.getElementById('hud-msg'), ok = document.getElementById('hud-msg-ok');
    const ack = () => { if (!m.hidden) ok.click(); }; new MutationObserver(ack).observe(m, { attributes: true }); ack(); });
  await sleep(100);
  await page.click('#zoom-out'); await sleep(400);
  assert.ok((await state()).zoom.cells > 20, 'zoom out shows more cells');
  await page.click('#zoom-in'); await page.click('#zoom-in'); await sleep(400);
  assert.ok((await state()).zoom.cells < 12, 'zoom in shows fewer');
  const b = await page.evaluate(() => { const r = document.getElementById('grid').getBoundingClientRect(); return { x: r.x + r.width / 2, y: r.y + r.height / 2 }; });
  const cdp = await page.target().createCDPSession();
  const touch = (type, pts) => cdp.send('Input.dispatchTouchEvent', { type, touchPoints: pts.map(([x, y], id) => ({ x, y, id })) });
  const z0 = (await state()).zoom.cells;
  await touch('touchStart', [[b.x - 50, b.y], [b.x + 50, b.y]]);
  for (let k = 1; k <= 5; k++) { await touch('touchMove', [[b.x - 50 - 5 * k, b.y], [b.x + 50 + 5 * k, b.y]]); await sleep(30); }
  await touch('touchEnd', []); await sleep(100);
  const z1 = (await state()).zoom.cells;
  assert.ok(Math.abs(z1 / z0 - 100 / 150) < 0.02, `a pinch zooms by the fingers' spread (${z0.toFixed(2)} -> ${z1.toFixed(2)})`);
  await touch('touchStart', [[b.x, b.y]]);
  for (let k = 1; k <= 4; k++) { await touch('touchMove', [[b.x + 25 * k, b.y]]); await sleep(30); }
  await touch('touchEnd', []); await sleep(100);
  assert.ok((await state()).zoom.pan.q < -0.5, 'a drag pans');
  await page.keyboard.down('ArrowRight'); await sleep(120);
  const mid = (await state()).zoom;
  assert.ok(mid.cells > z1 && mid.cells < 16, `the view is on its way back (${mid.cells.toFixed(2)} cells)`);
  const t0 = Date.now();
  await page.waitForFunction(() => { const z = window.rdcDebug.zoom; return z.cells === 16 && z.pan.q === 0 && z.pan.r === 0; }, { timeout: 3000, polling: 20 }).catch(() => {});
  const back = Date.now() - t0 + 120; await page.keyboard.up('ArrowRight');
  assert.ok(back < 800, `back within about 300 ms of frames (${back} ms, measured from the test's side; ${JSON.stringify(await state())})`);
  s = await state();
  assert.ok(s.zoom.cells === 16 && s.zoom.pan.q === 0 && s.zoom.pan.r === 0, `within 300 ms the view is back on the character at 16 cells (${JSON.stringify(s.zoom)})`);

  // the status button; a card restarts as its character
  await page.click('#status-open'); await sleep(200);
  assert.ok((await state()).status, 'the status button opens the screen');
  await page.evaluate(() => document.querySelector('#chars button:nth-child(2)').click()); await sleep(1000);
  s = await state();
  assert.ok(!s.status && s.running, 'a card restarts the game and closes the screen');
  assert.equal(await page.evaluate(() => document.getElementById('character').value), 'fighter');
  for (const w of [360, 1280]) {
    await page.setViewport({ width: w, height: w > 600 ? 900 : 740, deviceScaleFactor: 2, isMobile: w < 600, hasTouch: w < 600 });
    await sleep(500);
    assert.ok(!(await state()).sideways, `no sideways scroll at ${w} px`);
  }
  assert.deepEqual(errors, [], 'no page errors');
  console.log('viewer page: the status screen at the start (paused, the characters, what is carried, two maps), Play, Escape and the status button, a card restarting; a 16-cell play view; slides last the clock\'s delay and run into each other; zoom by buttons and pinch, pan by drag, back on a key within 300 ms; the description panel; no sideways scroll at 360, 390 and 1280 px');
} finally { await browser.close(); server.close(); }
