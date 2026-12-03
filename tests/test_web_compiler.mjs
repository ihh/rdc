// The browser build of the compiler against native swipl: the same bytes for
// model.wasm, model.json and agent.json, the same rejection, and recompiling after an edit
// in one instance. tests/test_web_compiler.mjs [--all]
import fs from 'node:fs'; import path from 'node:path'; import os from 'node:os';
import { execFileSync, spawnSync } from 'node:child_process'; import { createRequire } from 'node:module';
const require = createRequire(import.meta.url);
const root = path.resolve(path.dirname(new URL(import.meta.url).pathname), '..');
const dir = path.join(root, 'viewer/compiler');
const SWIPL = require(path.join(dir, 'swipl/swipl-web.js'));
const { create } = require(path.join(dir, 'rdc_core.js'));
const sources = JSON.parse(fs.readFileSync(path.join(dir, 'sources.json'), 'utf8'));

for (const [f, text] of Object.entries(sources))
  if (fs.readFileSync(path.join(root, f), 'utf8') !== text) throw new Error(`${f} changed: run node tools/web_bundle.mjs`);

const all = Object.keys(sources).filter(f => f.startsWith('models/') && !f.startsWith('models/lib/'));
// --all: the models in batches, each in a child process with an instance of
// its own (one instance's memory grows with every model it compiles, and a
// second instance cannot be made in the same process)
const BATCHES = 4, batchArg = process.argv.find(a => a.startsWith('--batch='));
if (process.argv.includes('--all') && !batchArg) {
  let same = 0, rejected = 0, failed = false;
  for (let b = 0; b < BATCHES; b++) {
    const r = spawnSync(process.execPath, [new URL(import.meta.url).pathname, '--all', `--batch=${b}`], { encoding: 'utf8', maxBuffer: 1 << 26 });
    const m = /web compiler: (\d+) models byte-identical to native, (\d+) rejected alike/.exec(r.stdout || '');
    if (r.status !== 0 || !m) { failed = true; process.stderr.write((r.stderr || '').split('\n').filter(l => !l.startsWith('var SWIPL')).slice(-20).join('\n') + '\n'); }
    else { same += +m[1]; rejected += +m[2]; }
  }
  if (failed) process.exit(1);
  console.log(`web compiler: ${same} models byte-identical to native, ${rejected} rejected alike, edits recompile (${BATCHES} batches)`);
  process.exit(0);
}
// (test/prune_budget: a legality check that the two Prolog builds count as
// different numbers of inferences, which once decided whether a clause was
// unfolded; rd_unfold.pl, bounded_true/2)
const quick = ['rps', 'decay', 'cavern_tiny', 'excitable', 'bench/fire', 'test/ticker', 'test/tools', 'test/reject_builtin', 'test/reject_negative_rate', 'test/prune_budget'].map(m => `models/${m}.pl`);
const list = batchArg ? all.filter((_, i) => i % BATCHES === +batchArg.slice(8)) : process.argv.includes('--all') ? all : quick;
const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'rdc-web-'));
const rdc = await create({ SWIPL, sources, locateFile: f => path.join(dir, 'swipl', f) });

// SWI-Prolog versions spell some floats differently (9250000.0, 9.25e+06), in
// numbers and in rule text. Compare the JSON with every float literal parsed.
const floats = /-?\b\d+(\.\d+)?([eE][-+]?\d+)?\b/g;
const canon = t => t.replace(floats, x => String(Number(x))).replace(/\s+/g, '');
const sameJson = (a, b) => canon(a) === canon(b);

function native(file) {
  const out = path.join(tmp, 'n');
  fs.rmSync(out, { recursive: true, force: true });
  const r = spawnSync('swipl', ['rdc.pl', '--', file, out], { cwd: root, encoding: 'utf8' });
  const agent = fs.existsSync(`${out}/agent.json`) ? fs.readFileSync(`${out}/agent.json`, 'utf8') : null;
  if (r.status === 0) return { status: 'ok', wasm: fs.readFileSync(`${out}/model.wasm`), json: fs.readFileSync(`${out}/model.json`, 'utf8'), agent };
  const m = /REJECTED: (\S+)/.exec(r.stderr);
  return { status: m ? 'rejected' : 'error', kind: m && m[1] };
}
let same = 0, rejected = 0, bad = [];
for (const f of list) {
  const n = native(f), w = rdc.compile(f);
  if (n.status === 'ok') {
    if (w.status === 'ok' && Buffer.compare(n.wasm, Buffer.from(w.wasm)) === 0 && sameJson(n.json, w.json)
        && (n.agent === null ? w.agent === null : w.agent !== null && sameJson(n.agent, w.agent))) same++;
    else bad.push(`${f}: ${w.status} ${w.detail || 'output differs'}`);
  } else if (n.status === 'rejected') {
    if (w.status === 'rejected' && w.detail.startsWith(n.kind + ':')) rejected++;
    else bad.push(`${f}: native rejected ${n.kind}, web ${w.status} ${w.detail || ''}`);
  } else if (w.status === 'ok') bad.push(`${f}: native failed, web compiled`);
}

// edit and recompile: the same instance follows the new text
const src = sources['models/rps.pl'], edited = src + '\nr(red, red, blue, blue, 0.125).\n';
const a = rdc.compile('models/rps.pl', edited);
const editedPath = path.join(tmp, 'rps.pl'); fs.writeFileSync(editedPath, edited);
const n = native(editedPath);
if (a.status !== 'ok' || n.status !== 'ok' || Buffer.compare(n.wasm, Buffer.from(a.wasm))) bad.push('edited model differs from native');
const syn = rdc.compile('models/rps.pl', 'cell(a.\n');
if (syn.status !== 'error' || !syn.detail) bad.push('syntax error not reported');
const back = rdc.compile('models/rps.pl', src), nb = native('models/rps.pl');
if (back.status !== 'ok' || Buffer.compare(nb.wasm, Buffer.from(back.wasm))) bad.push('compile after a failed compile differs');
fs.rmSync(tmp, { recursive: true });
if (bad.length) { console.error(bad.join('\n')); process.exit(1); }
console.log(`web compiler: ${same} models byte-identical to native, ${rejected} rejected alike, edits recompile`);
