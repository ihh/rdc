// Editing a model in the viewer page (headless Chrome, driven by the
// puppeteer-core package; skipped without it or without Chrome): "Compile and
// run" installs the build and keeps the board, for a model that declares no
// brushes (the page then draws some at random) and on a board filled at random.
//   node tests/test_viewer_compile.mjs
import http from 'node:http'; import fs from 'node:fs'; import path from 'node:path';
import assert from 'node:assert/strict';

const root = path.resolve(path.dirname(new URL(import.meta.url).pathname), '..');
const CHROME = process.env.CHROME || '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome';
let puppeteer;
try { puppeteer = (await import('puppeteer-core')).default; } catch { console.log('viewer compile: skipped (npm install for puppeteer-core)'); process.exit(0); }
if (!fs.existsSync(CHROME)) { console.log(`viewer compile: skipped (no Chrome at ${CHROME}; set CHROME)`); process.exit(0); }

const types = { '.html': 'text/html', '.js': 'text/javascript', '.mjs': 'text/javascript', '.json': 'application/json', '.wasm': 'application/wasm', '.data': 'application/octet-stream', '.svg': 'image/svg+xml' };
const server = http.createServer((req, res) => {
  const f = path.join(root, decodeURIComponent(new URL(req.url, 'http://x').pathname));
  if (!f.startsWith(root) || !fs.existsSync(f) || fs.statSync(f).isDirectory()) { res.writeHead(404); res.end(); return; }
  res.writeHead(200, { 'Content-Type': types[path.extname(f)] || 'application/octet-stream' }); fs.createReadStream(f).pipe(res);
}).listen(0);
const browser = await puppeteer.launch({ executablePath: CHROME, headless: 'new' });
try {
  const done = await Promise.all([['fire', 'init'], ['foodweb_chain', 'uniform']].map(async ([model, fill]) => {
    const page = await browser.newPage(), errors = [];
    page.on('pageerror', e => errors.push(String(e)));
    await page.goto(`http://localhost:${server.address().port}/viewer/index.html?model=${model}`);
    await page.waitForFunction(() => document.getElementById('c-cert').textContent.trim() > '', { timeout: 30000, polling: 100 });
    await page.evaluate(fill => {
      const s = document.getElementById('initmode'); s.value = fill; s.dispatchEvent(new Event('change'));
      document.getElementById('reset').click(); document.getElementById('editor').open = true;
    }, fill);
    await page.waitForFunction(() => !document.getElementById('ed-compile').disabled && document.getElementById('ed-text').value, { timeout: 60000, polling: 100 });
    await page.evaluate(() => { document.getElementById('ed-text').value += '\n% edited\n'; document.getElementById('ed-compile').click(); });
    await page.waitForFunction(() => /^(compiled in|could not|rejected|error)/.test(document.getElementById('ed-status').textContent), { timeout: 60000, polling: 100 });
    const status = await page.evaluate(() => document.getElementById('ed-status').textContent);
    assert.match(status, /^compiled in .*board kept/, `${model}, ${fill}: ${status}`);
    assert.deepEqual(errors, [], model);
    return `${model} (${fill})`;
  }));
  console.log(`viewer compile: ${done.join(' and ')} compiled in the page, the board kept`);
} finally { await browser.close(); server.close(); }
