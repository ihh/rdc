// The trainer page in a real browser (headless Chrome, driven by the
// puppeteer-core package; skipped without it or without Chrome): the page
// compiles the corridor's trainer file in its worker, renders the tiles on an
// OffscreenCanvas, trains on the GPU (or the CPU where headless Chrome has no
// WebGPU) with its games in two rollout workers, and reaches the best
// validation; then a checkpoint saved in IndexedDB resumes in a fresh page,
// with the games in the trainer's worker. A validation episode replays on
// the page. tests/test_train_page.mjs
import http from 'node:http'; import fs from 'node:fs'; import path from 'node:path';
import assert from 'node:assert/strict';

const root = path.resolve(path.dirname(new URL(import.meta.url).pathname), '..');
const CHROME = process.env.CHROME || '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome';
let puppeteer;
try { puppeteer = (await import('puppeteer-core')).default; } catch { console.log('train page: skipped (npm install for puppeteer-core)'); process.exit(0); }
if (!fs.existsSync(CHROME)) { console.log(`train page: skipped (no Chrome at ${CHROME}; set CHROME)`); process.exit(0); }

const types = { '.html': 'text/html', '.js': 'text/javascript', '.mjs': 'text/javascript', '.json': 'application/json', '.wasm': 'application/wasm', '.data': 'application/octet-stream' };
const server = http.createServer((req, res) => {
  const f = path.join(root, decodeURIComponent(new URL(req.url, 'http://x').pathname));
  if (!f.startsWith(root) || !fs.existsSync(f) || fs.statSync(f).isDirectory()) { res.writeHead(404); res.end(); return; }
  res.writeHead(200, { 'Content-Type': types[path.extname(f)] || 'application/octet-stream' });
  fs.createReadStream(f).pipe(res);
}).listen(0);
const port = server.address().port;
const browser = await puppeteer.launch({ executablePath: CHROME, headless: 'new',
  args: ['--enable-unsafe-webgpu', '--enable-features=Vulkan', '--no-first-run', '--no-default-browser-check'] });
const errors = [];
async function open(url) {
  const page = await browser.newPage();
  page.on('pageerror', e => errors.push(String(e)));
  page.on('console', m => { if (m.type() === 'error' && !m.text().startsWith('Failed to load resource')) errors.push(m.text()); });
  page.on('response', r => { if (r.status() >= 400 && !r.url().endsWith('/favicon.ico')) errors.push(`${r.status()} ${r.url()}`); });
  await page.goto(`http://localhost:${port}/${url}`);
  return page;
}
const until = async (page, fn, ms) => { await page.waitForFunction(fn, { timeout: ms, polling: 250 }); };
try {
  const page = await open('viewer/train.html?model=models/test/corridor.pl&auto=1&workers=2');
  await until(page, () => ['training', 'error'].includes(document.body.dataset.state), 120000);
  const st = await page.evaluate(() => [document.body.dataset.state, document.getElementById('status').textContent]);
  assert.equal(st[0], 'training', st[1]);
  const on = st[1].includes('on the GPU') ? 'GPU' : 'CPU';
  assert.match(st[1], /in 2 rollout workers/, st[1]);
  // validation at the best: every coin, in under 3 decisions on average
  await until(page, () => document.body.dataset.state === 'error' ||
    window.rdTrain.reports.some(r => r.validation && r.validation.meanReturn === 1 && r.validation.meanLength < 3), 180000);
  const reps = await page.evaluate(() => window.rdTrain.reports.map(r => ({ step: r.step, v: r.validation, best: r.best })));
  assert.notEqual(await page.evaluate(() => document.body.dataset.state), 'error', await page.evaluate(() => document.getElementById('status').textContent));
  const learned = reps.find(r => r.v && r.v.meanReturn === 1 && r.v.meanLength < 3);
  // a validation episode replays on the page (its own simulation, no Prolog)
  await until(page, () => /walker at [\d,]+ decisions/.test(document.getElementById('replay-caption').textContent), 30000);
  const caption = await page.evaluate(() => document.getElementById('replay-caption').textContent);
  if (process.env.SHOT) { await page.setViewport({ width: 1100, height: 760 }); await new Promise(ok => setTimeout(ok, 1500)); await page.screenshot({ path: process.env.SHOT }); }
  // the best checkpoint reaches IndexedDB; a fresh page resumes from it
  await page.evaluate(() => document.getElementById('pause').click());
  await until(page, () => document.body.dataset.state === 'paused', 60000);
  await new Promise(ok => setTimeout(ok, 500));
  await page.close();
  const page2 = await open('viewer/train.html?model=models/test/corridor.pl&auto=1&workers=0');
  await until(page2, () => ['training', 'error'].includes(document.body.dataset.state), 120000);
  const st2 = await page2.evaluate(() => document.getElementById('status').textContent);
  assert.match(st2, /from a checkpoint at [\d,]+ decisions/, st2);
  assert.match(st2, /in the trainer's worker/, st2);
  await page2.evaluate(() => document.getElementById('pause').click());
  await page2.close();
  // a game whose episodes are long: something to watch, and how far the first
  // update has got, before any report
  const page3 = await open('viewer/train.html?model=models/games/gems_train.pl&auto=1&workers=2');
  await until(page3, () => document.body.dataset.state === 'error' || (/gem_seeker at 0 decisions/.test(document.getElementById('replay-caption').textContent)
    && /Now: (playing|learning), [\d,]+ of/.test(document.getElementById('status').textContent)), 60000);
  assert.equal(await page3.evaluate(() => document.body.dataset.state), 'training', await page3.evaluate(() => document.getElementById('status').textContent));
  assert.equal(await page3.evaluate(() => window.rdTrain.reports.length), 0, 'before the first report');
  // the canvas atlas draws icons: gems' player tile at r = 4 has a lit icon on a dark floor
  const atlas = await page3.evaluate(async () => {
    const { iconBitmaps, canvasAtlas } = await import('../runtime/rd_atlas.mjs'), { appearance } = await import('../runtime/rd_appearance.mjs');
    const meta = await (await fetch('models/gems/model.json')).json(), bm = await iconBitmaps(meta), ap = appearance(meta);
    let code = null; for (let c = 0n; c < 64n && code === null; c++) if (ap.iconOf(c)) code = c;
    const p = canvasAtlas(meta, 4, bm)(code), lum = i => p[3 * i] + p[3 * i + 1] + p[3 * i + 2];
    return { icons: bm.size, corner: lum(0), centre: (lum(5) + lum(6) + lum(9) + lum(10)) / 4 };
  });
  if (atlas.icons) assert.ok(atlas.centre > atlas.corner + 0.3, `an icon in the middle of the tile: ${JSON.stringify(atlas)}`);
  assert.deepEqual(errors, []);
  console.log(`train page: replaying "${caption}"; corridor learned in the browser on the ${on} with 2 rollout workers in ${learned.step} decisions (validation ${learned.v.meanLength.toFixed(2)}); resumed from IndexedDB (${st2.match(/[\d,]+ decisions/)[0]}); ${atlas.icons ? `gems' ${atlas.icons} icon tints drawn` : 'icons not fetched (offline?)'}`);
} finally { await browser.close(); server.close(); }
