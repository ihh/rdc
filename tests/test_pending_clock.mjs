// Simulation.pendingClock (what the viewer times its slides by), on the
// viewer's Pipeline build: a runner holding an arrow steps once per beat,
// and after each step the pending clock at its new site is a running delay
// (declared, not armed) ending within a beat, which the next step follows
// within a tick plus the first attempt's mean gap; and reading it every
// tick changes nothing: the same seed and keys give the same board with
// and without the reads.
//   node tests/test_pending_clock.mjs
import fs from 'node:fs'; import path from 'node:path'; import assert from 'node:assert/strict';
import { createRequire } from 'node:module';
import { instantiate } from '../runtime/rd_runtime.mjs';
import { Game, TICKS } from '../runtime/rd_game.mjs';

const require = createRequire(import.meta.url);
const root = path.resolve(path.dirname(new URL(import.meta.url).pathname), '..');
const cdir = path.join(root, 'viewer/compiler'), dir = path.join(root, 'viewer/models/pipeline');
const sources = JSON.parse(fs.readFileSync(path.join(cdir, 'sources.json'), 'utf8'));
const rdc = await require(path.join(cdir, 'rdc_core.js')).create({ SWIPL: require(path.join(cdir, 'swipl/swipl-web.js')), sources, locateFile: f => path.join(cdir, 'swipl', f) });
rdc.play.load('models/games/pipeline.pl', fs.readFileSync(path.join(root, 'models/games/pipeline.pl'), 'utf8'));
const meta = JSON.parse(fs.readFileSync(path.join(dir, 'model.json'))), wasm = fs.readFileSync(path.join(dir, 'model.wasm'));

async function run(read) {
  const sim = await instantiate(wasm, meta), game = new Game(sim, meta, null, rdc.play);
  const N = game.levelSize(); sim.configure(N, N); sim.seed(11); game.seed = 11; game.start();
  const me = game.join(meta.game.characters[0].name), steps = [];
  for (let k = 0; k < 30; k++) { game.tick(); if (read) for (let i = 0; i < N * N; i += 7) sim.pendingClock(i); }
  let last = game.terminal(me).site, pending = null;
  for (const key of ['ArrowRight', 'ArrowDown', 'ArrowLeft', 'ArrowUp']) {
    game.keyDown(key, me);
    for (let k = 0; k < 60; k++) {
      game.tick();
      if (read) for (let i = 0; i < N * N; i += 7) sim.pendingClock(i);
      const s = game.terminal(me).site;
      if (s === last) continue;
      steps.push({ t: sim.time(), pending });
      pending = read ? sim.pendingClock(s) : null; last = s;
      if (pending) pending.now = sim.time();
    }
    game.keyUp(key, me); game.tick(); pending = null;
  }
  return { steps, grid: [...sim.grid()].map(String).join(','), t: sim.time() };
}
const a = await run(true), b = await run(false);
assert.equal(a.grid, b.grid, 'reading the clocks changes nothing on the board');
assert.equal(a.t, b.t);
const timed = a.steps.filter(s => s.pending);
assert.ok(timed.length >= 3, `the runner stepped repeatedly (${timed.length} steps after a step)`);
for (const { t, pending: p } of timed) {
  assert.ok(p.delay && !p.armed, 'just after a step the runner waits out its delay');
  assert.ok(p.at > p.now && p.at - p.now < 1 / 6 + 1e-3, `the delay ends within a beat (${(p.at - p.now).toFixed(4)} s)`);
  assert.ok(t >= p.at && t <= p.at + p.gap * 20 + 1 / TICKS + 1e-9, `the next step comes as the delay ends (${p.at.toFixed(4)} -> step by ${t.toFixed(4)})`);
}
console.log(`pending clock: ${timed.length} steps each followed the delay's end within a tick; reading the clocks left the board unchanged`);
process.exit(0);
