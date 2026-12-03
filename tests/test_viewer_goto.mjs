// The viewer's Go to button in a real browser (headless Chrome through
// puppeteer-core; skipped without either), on models/test/route.pl (a
// walker that may use the goto tool of models/lib/goto.pl), served to the
// page as a local model from its build: the button shows for a character
// allowed the tool; with it pressed, a tap sets the target and the walker
// walks there; a key held during a walk cancels it and the walker goes on
// by the key.
//   node tests/test_viewer_goto.mjs OUT_TEST_ROUTE
import http from 'node:http'; import fs from 'node:fs'; import path from 'node:path';
import assert from 'node:assert/strict';

const root = path.resolve(path.dirname(new URL(import.meta.url).pathname), '..');
const build = path.resolve(process.argv[2] || path.join(root, 'out/test_route'));
const CHROME = process.env.CHROME || '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome';
let puppeteer;
try { puppeteer = (await import('puppeteer-core')).default; } catch { console.log('viewer goto: skipped (npm install for puppeteer-core)'); process.exit(0); }
if (!fs.existsSync(CHROME)) { console.log(`viewer goto: skipped (no Chrome at ${CHROME}; set CHROME)`); process.exit(0); }

const types = { '.html': 'text/html', '.js': 'text/javascript', '.mjs': 'text/javascript', '.json': 'application/json', '.wasm': 'application/wasm', '.data': 'application/octet-stream', '.svg': 'image/svg+xml', '.pl': 'text/plain' };
// (the build stands in for viewer/models/local/route, and the catalogue of
// local models lists it alone)
const local = { '/viewer/models/local/index.json': null, '/viewer/models/local/route/model.wasm': path.join(build, 'model.wasm'),
                '/viewer/models/local/route/model.json': path.join(build, 'model.json'), '/viewer/models/local/route/source.pl': path.join(root, 'models/test/route.pl') };
const server = http.createServer((req, res) => {
  const u = decodeURIComponent(new URL(req.url, 'http://x').pathname);
  if (u in local) {
    if (local[u] === null) { res.writeHead(200, { 'Content-Type': 'application/json' }); res.end(JSON.stringify([{ name: 'local/route', title: 'route', source: 'models/local/route.pl', sourceUrl: 'models/local/route/source.pl' }])); return; }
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
page.on('response', r => { if (r.status() >= 400 && !/favicon\.ico/.test(r.url())) errors.push(`${r.status()} ${r.url()}`); });
const sleep = ms => new Promise(r => setTimeout(r, ms));
const st = () => page.evaluate(() => { const D = window.rdcDebug, t = D.game.terminal(D.me), W = D.game.sim.w, g = document.getElementById('goto');
  return { x: t.site % W, y: Math.floor(t.site / W), target: D.game.memText(t.mem, 'target') ?? null, button: !g.hidden, pressed: g.getAttribute('aria-pressed') === 'true', down: [...t.down] }; });
try {
  await page.goto(`http://localhost:${port}/viewer/index.html?model=local/route`);
  await page.waitForFunction(() => window.rdcDebug && window.rdcDebug.game && window.rdcDebug.game.cursors.length > 0, { timeout: 60000, polling: 250 });
  await sleep(500);
  await page.click('#st-close'); await sleep(500);        // (the status screen opens at the start)
  let s = await st();
  assert.ok(s.button && !s.pressed, 'the Go to button shows for the walker');
  await page.click('#goto'); await sleep(100);
  assert.ok((await st()).pressed, 'pressed, it waits for a tap');
  // tap (6, 2): right of the walker at (2, 2), clear of the wall at x = 10
  const p = await page.evaluate(() => { const r = document.getElementById('grid').getBoundingClientRect(), N = window.rdcDebug.game.sim.w; return { x: r.x + 6.5 / N * r.width, y: r.y + 2.5 / N * r.height }; });
  await page.touchscreen.tap(p.x, p.y);
  await page.waitForFunction(() => { const D = window.rdcDebug; return D.game.memText(D.game.terminal(D.me).mem, 'target') !== undefined; }, { timeout: 3000, polling: 20 }).catch(() => {});
  s = await st();
  assert.equal(s.target, '6-2', `the tap set the target (${JSON.stringify(s)})`);
  assert.ok(!s.pressed, 'the button lets go after the tap');
  await page.waitForFunction(() => { const D = window.rdcDebug, t = D.game.terminal(D.me); return t.site === D.game.siteAt(6, 2); }, { timeout: 6000, polling: 50 });
  // a second walk, cancelled by a held key, which keeps working
  await page.click('#goto');
  await page.waitForFunction(() => document.getElementById('goto').getAttribute('aria-pressed') === 'true', { timeout: 2000, polling: 20 });
  const q = await page.evaluate(() => { const r = document.getElementById('grid').getBoundingClientRect(), N = window.rdcDebug.game.sim.w; return { x: r.x + 6.5 / N * r.width, y: r.y + 18.5 / N * r.height }; });
  await page.touchscreen.tap(q.x, q.y);
  await page.waitForFunction(() => { const D = window.rdcDebug; return D.game.memText(D.game.terminal(D.me).mem, 'target') === '6-18'; }, { timeout: 3000, polling: 20 })
    .catch(async () => assert.fail(`a new target (${JSON.stringify(await st())})`));
  await page.keyboard.down('ArrowLeft'); await sleep(400);
  s = await st();
  assert.equal(s.target, 'none', 'a driving key cancels the walk');
  assert.ok(s.down.includes('ArrowLeft'), `the held key stays held (${s.down})`);
  const x0 = s.x; await sleep(600); s = await st();
  assert.ok(s.x !== x0, 'and the walker goes on by it');
  await page.keyboard.up('ArrowLeft');
  assert.deepEqual(errors, [], 'no page errors');
  console.log('viewer goto: the Go to button arms the goto tool; a tap sets the target and the walker walks there; a held key cancels a walk and keeps driving');
} finally { await browser.close(); server.close(); }
