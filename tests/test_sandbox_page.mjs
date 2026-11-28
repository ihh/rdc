// The sandbox page in a real browser (headless Chrome, driven by the
// puppeteer-core package; skipped without it or without Chrome): #game=snake
// loads the bundled snake game with this page's terminal joined; a world
// saved there joins the picker and comes back from it after Recompile has
// returned to the modules; and a demo without a game loads from the picker
// and runs.
//   node tests/test_sandbox_page.mjs
import http from 'node:http'; import fs from 'node:fs'; import path from 'node:path';
import assert from 'node:assert/strict';

const root = path.resolve(path.dirname(new URL(import.meta.url).pathname), '..');
const CHROME = process.env.CHROME || '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome';
let puppeteer;
try { puppeteer = (await import('puppeteer-core')).default; } catch { console.log('sandbox page: skipped (npm install for puppeteer-core)'); process.exit(0); }
if (!fs.existsSync(CHROME)) { console.log(`sandbox page: skipped (no Chrome at ${CHROME}; set CHROME)`); process.exit(0); }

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
await page.setViewport({ width: 1280, height: 1100 });
page.on('pageerror', e => errors.push(String(e)));
page.on('console', m => { if (m.type() === 'error' && !m.text().startsWith('Failed to load resource')) errors.push(m.text()); });
page.on('response', r => { if (r.status() >= 400 && !r.url().endsWith('/favicon.ico')) errors.push(`${r.status()} ${r.url()}`); });
const sleep = ms => new Promise(r => setTimeout(r, ms));
const status = () => page.evaluate(() => document.getElementById('ed-status').textContent);
// the settings page, slid in from the corner button (its controls are off screen until then)
const openConfig = async () => {
  if (!(await page.evaluate(() => document.body.classList.contains('config')))) { await page.click('#open'); await sleep(400); }
};
try {
  await page.goto(`http://localhost:${port}/viewer/sandbox.html#game=snake`);
  await page.waitForFunction(() => window.rdcSandbox && window.rdcSandbox.current && window.rdcSandbox.current.game === 'snake', { timeout: 60000, polling: 250 });
  await sleep(2500);
  const info = await page.evaluate(() => { const V = window.rdcSandbox.viewer; return { game: !!V.game, me: V.me, t: V.sim.time() }; });
  assert.ok(info.game && info.me === 0 && info.t > 0, `snake runs with this page's terminal: ${JSON.stringify(info)}`);
  assert.match(await status(), /Snake/);
  // the board fills the screen, fitted
  const fitted = await page.evaluate(() => { const r = document.getElementById('grid').getBoundingClientRect(); return Math.abs(r.width - innerWidth) < 2 || Math.abs(r.height - innerHeight) < 2; });
  assert.ok(fitted, 'the board fills the screen');
  await openConfig();
  await page.type('#save-name', 'snaketest'); await page.click('#save');
  assert.ok(await page.evaluate(() => [...document.querySelectorAll('#game-pick option')].some(o => o.value === 'slot:snaketest')), 'the saved world is in the picker');
  await page.click('#recompile');
  await page.waitForFunction(() => window.rdcSandbox.current && !window.rdcSandbox.current.game && !window.rdcSandbox.pending, { timeout: 120000, polling: 250 });
  assert.ok((await page.evaluate(() => window.rdcSandbox.current.ids)).includes('polymers'), 'Recompile returned to the modules');
  assert.ok(!(await page.evaluate(() => document.body.classList.contains('config'))), 'installing a world closes the settings');
  // the move tool (the default) paints nothing; a brush paints
  const walls = () => page.evaluate(() => { const V = window.rdcSandbox.viewer; return [...V.sim.grid()].filter(c => V.box.particles.some(p => p.term === 'wall' && p.code === c)).length; });
  await sleep(500);                       // (the canvas is refitted to the screen on the next frames)
  const r = await page.evaluate(() => { const b = document.getElementById('grid').getBoundingClientRect(); return { x: b.left + b.width * 0.3, y: b.top + b.height * 0.3 }; });
  const w0 = await walls(); await page.mouse.click(r.x, r.y); await sleep(300);
  assert.equal(await walls(), w0, 'the move tool paints nothing');
  await page.evaluate(() => [...document.querySelectorAll('#swatches .swatch')].find(b => b.textContent === 'wall').click());
  await page.mouse.click(r.x, r.y); await sleep(300);
  const dbg = await page.evaluate((x, y) => { const V = window.rdcSandbox.viewer, e = document.elementFromPoint(x, y); return JSON.stringify({ at: e && (e.id || e.tagName), cls: document.body.className, cur: V.box.current && V.box.current.term, run: document.getElementById('run').className, cfg: document.body.classList.contains('config'), msg: !document.getElementById('hud-msg').hidden }); }, r.x, r.y);
  assert.ok(await walls() > w0, `a brush paints (${w0} walls before, ${await walls()} after; ${dbg})`);
  await openConfig();
  await page.select('#game-pick', 'slot:snaketest'); await page.click('#game-play');
  await page.waitForFunction(() => window.rdcSandbox.current && window.rdcSandbox.current.game === 'snake', { timeout: 60000, polling: 250 });
  await sleep(1000);
  assert.match(await status(), /Snake.*world restored/, 'the saved snake world came back');
  await openConfig();
  await page.select('#game-pick', 'excitable'); await page.click('#game-play');
  await page.waitForFunction(() => window.rdcSandbox.current && window.rdcSandbox.current.game === 'excitable', { timeout: 60000, polling: 250 });
  await sleep(1500);
  assert.match(await status(), /Excitable/);
  assert.ok(await page.evaluate(() => window.rdcSandbox.viewer.sim.time()) > 0, 'the demo runs');
  assert.deepEqual(errors, [], 'no page errors');
  console.log('sandbox page: #game=snake plays snake; a saved snake world joins the picker and comes back from it after returning to the modules; a demo loads from the picker');
} finally { await browser.close(); server.close(); }
