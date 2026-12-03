// Declared clocks (models/test/clocked_keys.pl, rd_clock): entering a state
// with a clock waits a gamma delay, and the armed cell then fires at its
// rates, so each step's gap is the delay plus an exponential wait at the
// cell's total rate R. A held key at rate 500 on a delay of mean 0.1 (shape
// 30) steps about ten times a second, as regularly as the delay (cv
// 0.18); idle at 0.5 a bond (R = 2) a step comes every 0.1 + 0.5 on average;
// with two keys held the latest one steps (latest-held keys: the mask holds
// that one), and releasing it gives the steps back to the other at once;
// a tap is one step. With a profiling build, the worst event with an arrow
// held at every player on a board of players stays within the certificate. A clocked walker that moves only along its heading
// (models/test/clocked_heading.pl, rate 500) steps ten times a second too.
// tests/test_clock_sat.mjs OUT_CLOCKED_KEYS [OUT_CLOCKED_KEYS_PROFILE [OUT_CLOCKED_HEADING]]
import fs from 'node:fs';
import assert from 'node:assert/strict';
import { instantiate, decode, readProfile, resetProfile, latestMask } from '../runtime/rd_runtime.mjs';

const [dir, profDir, headDir] = process.argv.slice(2);
const meta = JSON.parse(fs.readFileSync(`${dir}/model.json`)), wasm = fs.readFileSync(`${dir}/model.wasm`);
assert.equal(meta.kernel.kind, 'clocked');
const code = t => { for (let c = 0n; c < 4n; c++) { try { if (decode(meta.cell_type, c) === t) return c; } catch {} } };
const keys = meta.indicators.keys, bit = k => 1 << (keys.indexOf(k) + 1), latch = k => latestMask(keys.indexOf(k), -1, true);
assert.equal(meta.indicators.mode, 'latest');
const N = 64, ME = code('me'), E = code('empty'), start = 32 * N + 32;
const board = async (seed, cursor) => {
  const sim = await instantiate(wasm, meta); sim.configure(N, N); sim.seed(seed);
  const g = sim.grid(); g.fill(E); g[start] = ME; for (let i = 0; i < g.length; i++) sim.touch(i);
  if (cursor) sim.placeCursor(0, start);
  return sim;
};
// steps over T with a mask held (set before each short slice, as the game layer does)
// (mask: a mask, or a function of the time giving one)
async function walk(seed, mask, T) {
  const sim = await board(seed, true); let at = start; const ts = [], moves = [];
  for (let t = 0.002; t < T; t += 0.002) {
    sim.setIndicators(at, typeof mask === 'function' ? mask(t) : mask); sim.runUntil(t);
    const w = sim.cursorSite(0);
    if (w !== at) { ts.push(t); moves.push(w - at); sim.setIndicators(at, 0); at = w; }
  }
  return { ts, moves };
}
{
  const { ts, moves } = await walk(1, 1 | bit('right'), 3);
  const d = ts.slice(1).map((t, i) => t - ts[i]), m = d.reduce((a, b) => a + b, 0) / d.length;
  const cv = Math.sqrt(d.reduce((a, b) => a + (b - m) ** 2, 0) / d.length) / m;
  assert.ok(ts.length >= 26 && ts.length <= 33, `held right: a step after nearly every delay (${ts.length} in 3 s; 29 expected)`);
  assert.ok(moves.every(x => x === 1), 'all to the right');
  assert.ok(cv < 0.3, `as regular as the delay (cv ${cv.toFixed(2)}; shape 30 plus 2 ms: 0.18)`);
  var held = { n: ts.length, cv };
}
{
  // right held throughout, down pressed over it for the first 1.5 s: down
  // is the latest key then, right once down is released
  const { ts, moves } = await walk(2, t => t < 1.5 ? latestMask(keys.indexOf('down')) : latestMask(keys.indexOf('right')), 3);
  const early = moves.filter((_, i) => ts[i] < 1.5), late = moves.filter((_, i) => ts[i] >= 1.5 + 0.2);
  assert.ok(ts.length >= 26 && ts.length <= 33, `two keys: still a step after nearly every delay (${ts.length})`);
  assert.ok(early.length >= 10 && early.every(x => x === N), `down latest: every step down (${early.length})`);
  assert.ok(late.length >= 8 && late.every(x => x === 1), `down released: every step right (${late.length})`);
  var two = { r: moves.filter(x => x === 1).length, dn: moves.filter(x => x === N).length };
}
{
  let n = 0; const S = 20, T = 5;
  for (let s = 0; s < S; s++) {
    const sim = await board(100 + s, false); let at = start;
    for (let t = 0.01; t < T; t += 0.01) { sim.runUntil(t); const w = [...sim.grid()].indexOf(ME); if (w !== at) { n++; at = w; } }
  }
  const rate = n / (S * T);
  const want = 1 / (0.1 + 1 / 2);
  assert.ok(Math.abs(rate - want) < 0.3, `idle: a step every delay plus Exp(2) (${rate.toFixed(2)} a second; ${want.toFixed(2)} expected)`);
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
  resetProfile(sim);
  for (let t = 0.01; t < 2; t += 0.01) { for (let i = 0; i < g.length; i++) sim.setIndicators(i, latestMask((i + Math.round(t * 100)) % keys.length)); sim.runUntil(t); }
  const p = readProfile(sim), cert = pm.certificate.total_worst_case_per_attempt;
  assert.ok(p.max <= cert, `worst event ${p.max} within the certificate ${cert}`);
  prof = `; worst event ${p.max} <= certificate ${cert}`;
}
if (headDir) {
  const hm = JSON.parse(fs.readFileSync(`${headDir}/model.json`));
  const hc = t => { for (let c = 0n; c < 8n; c++) { try { if (decode(hm.cell_type, c) === t) return c; } catch {} } };
  const sim = await instantiate(fs.readFileSync(`${headDir}/model.wasm`), hm); sim.configure(N, N); sim.seed(4);
  const g = sim.grid(), W0 = hc('w(0)'); g.fill(hc('empty')); g[start] = W0; for (let i = 0; i < g.length; i++) sim.touch(i);
  const ts = []; let at = start;
  for (let t = 0.002; t < 3; t += 0.002) { sim.runUntil(t); const w = [...sim.grid()].indexOf(W0); if (w !== at) { assert.equal(w, at + 1, 'only along its heading'); ts.push(t); at = w; } }
  const d = ts.slice(1).map((t, i) => t - ts[i]), m = d.reduce((a, b) => a + b, 0) / d.length;
  const cv = Math.sqrt(d.reduce((a, b) => a + (b - m) ** 2, 0) / d.length) / m;
  assert.ok(ts.length >= 26 && ts.length <= 33 && cv < 0.35, `the heading walker steps after nearly every delay (${ts.length} in 3 s, cv ${cv.toFixed(2)})`);
  prof += `; heading walker ${ts.length} steps in 3 s (cv ${cv.toFixed(2)})`;
}
console.log(`declared clocks: held right ${held.n} steps in 3 s (cv ${held.cv.toFixed(2)}), two keys (down latest, then released) ${two.dn} down then ${two.r} right, idle ${idle.toFixed(2)} steps a second, a tap one step${prof}`);
