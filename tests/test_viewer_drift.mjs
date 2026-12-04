// The camera on the drift line in a real browser (headless Chrome through
// puppeteer-core; skipped without either): models/test/drift.pl's walker
// steps a line of slope 7:24 (period 24, beyond the cycle detector's 6),
// and the camera, reading the model's drift table, moves along the line
// itself from the first steps: its distance across the line stays within a
// few hundredths of a cell while the icon's swings by most of a cell. With
// the table switched off (rdcDebug.drift = false) the camera follows the
// icon, as before.
//   node tests/test_viewer_drift.mjs OUT_TEST_DRIFT
import http from 'node:http'; import fs from 'node:fs'; import path from 'node:path';
import assert from 'node:assert/strict';

const root = path.resolve(path.dirname(new URL(import.meta.url).pathname), '..');
const build = path.resolve(process.argv[2] || path.join(root, 'out/test_drift'));
const CHROME = process.env.CHROME || '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome';
let puppeteer;
try { puppeteer = (await import('puppeteer-core')).default; } catch { console.log('viewer drift: skipped (npm install for puppeteer-core)'); process.exit(0); }
if (!fs.existsSync(CHROME)) { console.log(`viewer drift: skipped (no Chrome at ${CHROME}; set CHROME)`); process.exit(0); }

const types = { '.html': 'text/html', '.js': 'text/javascript', '.mjs': 'text/javascript', '.json': 'application/json', '.wasm': 'application/wasm', '.data': 'application/octet-stream', '.svg': 'image/svg+xml', '.pl': 'text/plain' };
const local = { '/viewer/models/local/index.json': null, '/viewer/models/local/drift/model.wasm': path.join(build, 'model.wasm'),
                '/viewer/models/local/drift/model.json': path.join(build, 'model.json'), '/viewer/models/local/drift/source.pl': path.join(root, 'models/test/drift.pl') };
const server = http.createServer((req, res) => {
  const u = decodeURIComponent(new URL(req.url, 'http://x').pathname);
  if (u in local) {
    if (local[u] === null) { res.writeHead(200, { 'Content-Type': 'application/json' }); res.end(JSON.stringify([{ name: 'local/drift', title: 'drift', source: 'models/local/drift.pl', sourceUrl: 'models/local/drift/source.pl' }])); return; }
    res.writeHead(200, { 'Content-Type': types[path.extname(u)] }); fs.createReadStream(local[u]).pipe(res); return;
  }
  const f = path.join(root, u);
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
const sleep = ms => new Promise(r => setTimeout(r, ms));

// the camera's and the icon's positions (lattice units from a fixed site)
// every 16 ms for ms milliseconds, with the camera's line kind and the
// walker's moves
const sample = ms => page.evaluate(ms => new Promise(done => {
  const D = window.rdcDebug, g = D.game, t0 = performance.now(), out = [], home = g.terminal(D.me).site;
  let last = home, moves = 0;
  const id = setInterval(() => {
    const now = performance.now(), c = D.cam, tg = D.camTarget, t = g.terminal(D.me);
    if (t.site !== last) { moves++; last = t.site; }
    if (c && tg) {
      const [bq, br] = g.relDelta(home, c.base), [iq, ir] = g.relDelta(home, t.site);
      out.push({ t: now - t0, q: bq + c.fq, r: br + c.fr, iq, ir, line: tg.line, moves });
    }
    if (now - t0 > ms) { clearInterval(id); done(out); }
  }, 16);
}), ms);
// across the line of slope 7:24 (unit normal (7, 24) / 25) and along it
const across = p => (7 * p.q + 24 * p.r) / 25, along = p => (24 * p.q - 7 * p.r) / 25;
const range = xs => Math.max(...xs) - Math.min(...xs);
try {
  await page.goto(`http://localhost:${port}/viewer/index.html?model=local/drift`);
  await page.waitForFunction(() => window.rdcDebug && window.rdcDebug.game && window.rdcDebug.game.cursors.length > 0, { timeout: 60000, polling: 50 });
  await page.click('#st-close').catch(() => {});
  // from the first steps: samples from the walker's second move on
  const s1 = (await sample(3000)).filter(p => p.moves >= 2);
  assert.ok(s1.length > 50 && s1[s1.length - 1].moves >= 10, `the walker walks (${s1.length} samples, ${s1.length && s1[s1.length - 1].moves} moves)`);
  const lines = new Set(s1.map(p => p.line));
  assert.deepEqual([...lines], ['drift'], `the camera is on the drift line throughout (${[...lines]})`);
  const camAcross = range(s1.map(across)), iconAcross = range(s1.map(p => across({ q: p.iq, r: p.ir })));
  assert.ok(camAcross < 0.1, `the camera keeps to the line (it strays ${camAcross.toFixed(3)} across it)`);
  assert.ok(iconAcross > 0.5, `while the icon swings across it (${iconAcross.toFixed(3)})`);
  const al = s1.map(along); let back = 0;
  for (let i = 1; i < al.length; i++) back = Math.max(back, al[i - 1] - al[i]);
  assert.ok(back < 0.02, `and moves steadily along it (back by at most ${back.toFixed(3)})`);
  // without the table: the icon's judder, the cycle detector blind to a period of 24
  await page.evaluate(() => { window.rdcDebug.drift = false; });
  const s2 = (await sample(2500)).filter(p => p.moves >= 2);
  const camAcross2 = range(s2.map(across));
  assert.ok(camAcross2 > 0.4, `without it the camera follows the icon across the line (${camAcross2.toFixed(3)})`);
  assert.deepEqual(errors, [], 'no page errors');
  console.log(`viewer drift: on a 7:24 line the camera strays ${camAcross.toFixed(3)} cells across it from the first steps (the icon ${iconAcross.toFixed(3)}; without the drift table ${camAcross2.toFixed(3)})`);
} finally { await browser.close(); server.close(); }
