// Saturating clocks (models/test/clocked_keys.pl): a ring enumerates the
// cell's outcomes over every bond with their actual rates and fires with
// probability min(1, mean * total), choosing in proportion to rate. A held
// key at rate 10 on a clock of mean 0.1 steps on every ring, as regularly as
// the clock (shape 30: cv 0.18); idle at 0.5 a bond, a fifth of the rings
// step; two keys held split the rings; a tap is one step.
// With a profiling build, the worst event under saturation everywhere
// (every arrow held on a board of players) stays within the certificate.
// A clocked walker that moves only along its heading
// (models/test/clocked_heading.pl) cannot saturate (mean x the sum over its
// bonds = 1) and keeps the single-bond ring, which picks the heading's bond
// in proportion to its bound: a step on every ring there too.
// tests/test_clock_sat.mjs OUT_CLOCKED_KEYS [OUT_CLOCKED_KEYS_PROFILE [OUT_CLOCKED_HEADING]]
import fs from 'node:fs';
import assert from 'node:assert/strict';
import { instantiate, decode, readProfile, resetProfile } from '../runtime/rd_runtime.mjs';

const [dir, profDir, headDir] = process.argv.slice(2);
const meta = JSON.parse(fs.readFileSync(`${dir}/model.json`)), wasm = fs.readFileSync(`${dir}/model.wasm`);
assert.equal(meta.kernel.kind, 'clocked');
const code = t => { for (let c = 0n; c < 4n; c++) { try { if (decode(meta.cell_type, c) === t) return c; } catch {} } };
const keys = meta.indicators.keys, bit = k => 1 << (keys.indexOf(k) + 1), latch = k => 1 << (keys.indexOf(k) + 16);
const N = 64, ME = code('me'), E = code('empty'), start = 32 * N + 32;
const board = async (seed, cursor) => {
  const sim = await instantiate(wasm, meta); sim.configure(N, N); sim.seed(seed);
  const g = sim.grid(); g.fill(E); g[start] = ME; for (let i = 0; i < g.length; i++) sim.touch(i);
  if (cursor) sim.placeCursor(0, start);
  return sim;
};
// steps over T with a mask held (set before each short slice, as the game layer does)
async function walk(seed, mask, T) {
  const sim = await board(seed, true); let at = start; const ts = [], moves = [];
  for (let t = 0.002; t < T; t += 0.002) {
    sim.setIndicators(at, mask); sim.runUntil(t);
    const w = sim.cursorSite(0);
    if (w !== at) { ts.push(t); moves.push(w - at); sim.setIndicators(at, 0); at = w; }
  }
  return { ts, moves };
}
{
  const { ts, moves } = await walk(1, 1 | bit('right'), 3);
  const d = ts.slice(1).map((t, i) => t - ts[i]), m = d.reduce((a, b) => a + b, 0) / d.length;
  const cv = Math.sqrt(d.reduce((a, b) => a + (b - m) ** 2, 0) / d.length) / m;
  assert.ok(ts.length >= 27 && ts.length <= 33, `held right: a step on every ring (${ts.length} in 3 s)`);
  assert.ok(moves.every(x => x === 1), 'all to the right');
  assert.ok(cv < 0.3, `as regular as the clock (cv ${cv.toFixed(2)}; shape 30: 0.18)`);
  var held = { n: ts.length, cv };
}
{
  const { ts, moves } = await walk(2, 1 | bit('right') | bit('down'), 3);
  const r = moves.filter(x => x === 1).length, dn = moves.filter(x => x === N).length;
  assert.ok(ts.length >= 27 && ts.length <= 33, `two keys: still one step a ring (${ts.length})`);
  assert.equal(r + dn, ts.length, 'right or down');
  assert.ok(r >= 7 && dn >= 7, `split between them (${r} right, ${dn} down)`);
  var two = { r, dn };
}
{
  let n = 0; const S = 20, T = 5;
  for (let s = 0; s < S; s++) {
    const sim = await board(100 + s, false); let at = start;
    for (let t = 0.01; t < T; t += 0.01) { sim.runUntil(t); const w = [...sim.grid()].indexOf(ME); if (w !== at) { n++; at = w; } }
  }
  const rate = n / (S * T);
  assert.ok(Math.abs(rate - 2) < 0.4, `idle: a fifth of the rings step (${rate.toFixed(2)} a second; 2 expected)`);
  var idle = rate;
}
{
  const sim = await board(7, true); sim.setIndicators(start, 1 | latch('up'));
  sim.runUntil(3);
  assert.equal(sim.cursorSite(0), start - N, 'a tap: one step up');
  assert.equal(sim.indicators(start - N), 1, 'the latch released');
}
let prof = '';
if (profDir) {
  const pm = JSON.parse(fs.readFileSync(`${profDir}/model.json`)), sim = await instantiate(fs.readFileSync(`${profDir}/model.wasm`), pm);
  sim.configure(N, N); sim.seed(1); const g = sim.grid();
  for (let i = 0; i < g.length; i++) g[i] = (i * 7) % 3 ? E : ME; for (let i = 0; i < g.length; i++) sim.touch(i);
  const all = 1 | bit('right') | bit('down') | bit('left') | bit('up');
  resetProfile(sim);
  for (let t = 0.01; t < 2; t += 0.01) { for (let i = 0; i < g.length; i++) sim.setIndicators(i, all); sim.runUntil(t); }
  const p = readProfile(sim), cert = pm.certificate.total_worst_case_per_attempt;
  assert.ok(p.max <= cert, `worst event ${p.max} within the certificate ${cert}`);
  prof = `; worst event ${p.max} <= certificate ${cert}`;
}
if (headDir) {
  const hm = JSON.parse(fs.readFileSync(`${headDir}/model.json`));
  assert.equal(hm.clocks.ring_slot, 0, 'no saturating path: the walker cannot saturate');
  const hc = t => { for (let c = 0n; c < 8n; c++) { try { if (decode(hm.cell_type, c) === t) return c; } catch {} } };
  const sim = await instantiate(fs.readFileSync(`${headDir}/model.wasm`), hm); sim.configure(N, N); sim.seed(4);
  const g = sim.grid(), W0 = hc('w(0)'); g.fill(hc('empty')); g[start] = W0; for (let i = 0; i < g.length; i++) sim.touch(i);
  const ts = []; let at = start;
  for (let t = 0.002; t < 3; t += 0.002) { sim.runUntil(t); const w = [...sim.grid()].indexOf(W0); if (w !== at) { assert.equal(w, at + 1, 'only along its heading'); ts.push(t); at = w; } }
  const d = ts.slice(1).map((t, i) => t - ts[i]), m = d.reduce((a, b) => a + b, 0) / d.length;
  const cv = Math.sqrt(d.reduce((a, b) => a + (b - m) ** 2, 0) / d.length) / m;
  assert.ok(ts.length >= 27 && ts.length <= 33 && cv < 0.3, `the heading walker steps on every ring (${ts.length} in 3 s, cv ${cv.toFixed(2)})`);
  prof += `; heading walker ${ts.length} steps in 3 s (cv ${cv.toFixed(2)}) on the single-bond ring`;
}
console.log(`saturating clocks: held right ${held.n} steps in 3 s (cv ${held.cv.toFixed(2)}), two keys ${two.r} right and ${two.dn} down, idle ${idle.toFixed(2)} steps a second, a tap one step${prof}`);
