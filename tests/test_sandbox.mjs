// The sandbox's rule modules (models/sandbox/, viewer/sandbox.html): every
// module compiles with core and what it needs, the default set and the
// set of every module compile, and a world of each starts from the
// modules' begin/0 clauses in the game's interpreter (no Prolog, as the
// page runs it) and runs while these hold after every half second:
//   every bond is mutual (polymers, the builders' ports, membranes)
//   photons, line followers, boxes, hunters, walls, the player and liquid
//   with vapour keep their numbers
//   no box is on a wall's cell (walls never move)
// and the player pushes a box with an arrow key.
//   node tests/test_sandbox.mjs
import fs from 'node:fs'; import os from 'node:os'; import path from 'node:path';
import { spawnSync } from 'node:child_process';
import assert from 'node:assert/strict';
import { instantiate, decode, randomState } from '../runtime/rd_runtime.mjs';
import { ToolBox } from '../runtime/rd_tools.mjs';
import { Game } from '../runtime/rd_game.mjs';
import * as SM from '../viewer/sandbox_modules.mjs';

const root = path.resolve(path.dirname(new URL(import.meta.url).pathname), '..');
const dir = path.join(root, SM.DIR);
const sources = Object.fromEntries(fs.readdirSync(dir).filter(f => f.endsWith('.pl')).map(f => [`${SM.DIR}/${f}`, fs.readFileSync(path.join(dir, f), 'utf8')]));
const mods = SM.catalogue(sources);
const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'rdc-sandbox-'));

async function build(ids) {
  const plan = SM.resolve(mods, ids), file = path.join(tmp, ids.join('_') + '.pl'), out = file.replace(/\.pl$/, '');
  fs.writeFileSync(file, SM.topSource(plan, dir + '/'));
  const t0 = Date.now();
  const r = spawnSync('swipl', ['rdc.pl', '--', file, out], { cwd: root, encoding: 'utf8' });
  assert.equal(r.status, 0, `${ids.join('+')}: ${r.stderr || r.stdout}`);
  const meta = JSON.parse(fs.readFileSync(`${out}/model.json`));
  return { plan, meta, seconds: (Date.now() - t0) / 1000, sim: await instantiate(fs.readFileSync(`${out}/model.wasm`), meta) };
}

// the header and the plan: dependencies first
{
  assert.deepEqual(SM.resolve(mods, ['birthdeath']).map(p => p.id), ['core', 'polymers', 'birthdeath']);
  assert.deepEqual(SM.dependents(mods, 'polymers').sort(), ['birthdeath', 'diamond', 'tendril']);
  assert.equal(SM.resolve(mods, ['liquid']).at(-1).file, `${SM.DIR}/liquid.pl`);
  assert.equal(SM.resolve(mods, ['liquid', 'membrane']).find(p => p.id === 'liquid').file, `${SM.DIR}/liquid.pl`);   // (site reactions with bonds)
  for (const id of SM.DEFAULT) assert.ok(mods[id], `default module ${id}`);
}

// every module, with core and what it needs
const times = [];
for (const m of SM.offered(mods)) {
  const b = await build([m.id]);
  times.push(`${m.id} ${b.seconds.toFixed(1)} s`);
  if (m.id === 'liquid') assert.ok(b.meta.site_reactions, 'liquid alone uses site reactions');
}
console.log(`each module compiles (with core and its needs): ${times.join(', ')}`);

// a world of the given modules: begin/0 in the interpreter, the player joined
function world(b, N, seed) {
  const { sim, meta } = b, game = new Game(sim, meta, null, null);
  sim.configure(N, N); sim.seed(seed);
  const names = new Map(), codeOf = new Map();
  for (const [c] of meta.game.vm_states) { const t = decode(meta.cell_type, BigInt(c)); names.set(BigInt(c), t); codeOf.set(t, BigInt(c)); }
  sim.grid().fill(codeOf.get('empty'));
  game.box = new ToolBox(meta, { decode, randomState }); game.seed = seed; game.start();
  assert.deepEqual(game.scriptErrors || [], [], 'begin/0 runs without errors');
  assert.equal(game.vmFallbacks || 0, 0, 'every script runs in the interpreter');
  const id = game.join('player'); game.tick();
  assert.ok(game.terminal(id).site >= 0, 'the player spawned');
  return { sim, meta, game, id, names, codeOf, N };
}
// a cell's ports by pair: {pair: [in, out]}
const portCache = new Map();
function ports(t) {
  if (portCache.has(t)) return portCache.get(t);
  const v = x => x === 'null' ? null : +x;
  let m, p = null;
  if ((m = /^poly\(\w+,(\w+),(\w+)\)$/.exec(t))) p = { b: [v(m[1]), v(m[2])] };
  else if ((m = /^dia\(parked\((\d)\)\)$/.exec(t))) p = { b: [null, v(m[1])] };
  else if ((m = /^dia\(b\(\d,(\d)\)\)$/.exec(t))) p = { b: [v(m[1]), null] };
  else if ((m = /^ten\(tip\(\d,(\w+)\)\)$/.exec(t))) p = { b: [v(m[1]), null] };
  else if ((m = /^mem\(w\((\w+),(\w+)\)\)$/.exec(t))) p = { m: [v(m[1]), v(m[2])] };
  portCache.set(t, p); return p;
}
function check(w, where) {
  const g = w.sim.grid(), N = w.N, offs = w.meta.world.neighbours;
  const nbr = (i, d) => ((Math.floor(i / N) + offs[d][1] + N) % N) * N + ((i % N) + offs[d][0] + N) % N;
  const opp = d => (d + 4) % 8;
  const count = {};
  for (let i = 0; i < g.length; i++) {
    const t = w.names.get(g[i]);
    assert.ok(t !== undefined, `${where}: a legal state at ${i}`);
    const kind = /^(hunt\(caught|box\(wait)/.test(t) ? 'player' : t.replace(/\(.*/, '');   // (the player's own states)
    count[kind] = (count[kind] || 0) + 1;
    const p = ports(t); if (!p) continue;
    for (const [pair, [pin, pout]] of Object.entries(p)) {
      if (pout !== null) assert.equal(ports(w.names.get(g[nbr(i, pout)]))?.[pair]?.[0], opp(pout), `${where}: the out bond of ${t} at ${i} has no partner`);
      if (pin !== null) assert.equal(ports(w.names.get(g[nbr(i, pin)]))?.[pair]?.[1], opp(pin), `${where}: the in bond of ${t} at ${i} has no partner`);
    }
  }
  return count;
}
function run(w, label, secs) {
  const first = check(w, `${label}, start`), steady = ['wall', 'ph', 'bl', 'box', 'hunt', 'liq', 'player'];
  let bonds = 0;
  for (let k = 1; k <= secs * 2; k++) {
    for (let j = 0; j < 30; j++) w.game.tick();
    const c = check(w, `${label}, ${k / 2} s`);
    for (const s of steady) assert.equal(c[s] || 0, first[s] || 0, `${label}, ${k / 2} s: the number of ${s} cells`);
    bonds = Math.max(bonds, [...w.sim.grid()].filter(c => { const p = ports(w.names.get(c)); return p && Object.values(p).some(([a, b]) => a !== null || b !== null); }).length);
  }
  return { first, last: check(w, label), bonds };
}

// the default world, and the world with every module
for (const [label, ids, N, secs] of [['default', SM.DEFAULT, 40, 30], ['every module', SM.offered(mods).map(m => m.id), 40, 20]]) {
  const b = await build(ids), w = world(b, N, 7);
  for (const id of ids.filter(id => id !== 'core')) {        // each module placed some of its things
    const f = { polymers: 'poly', diamond: 'dia', tendril: 'ten', photons: 'ph', bresenham: 'bl', hunters: 'hunt', boxes: 'box', liquid: 'liq', membrane: 'mem', birthdeath: 'poly' }[id];
    assert.ok(check(w, label)[f] > 0, `${label}: ${id} placed its things`);
  }
  const r = run(w, label, secs);
  console.log(`${label} (${ids.length} modules, compiled in ${b.seconds.toFixed(1)} s, ${b.meta.states} states): ${secs} s of play on ${N}x${N}, bonds mutual and counts kept; ` +
              `${r.first.ph || 0} photons, ${r.first.bl || 0} line followers, ${r.first.box || 0} boxes, ${r.first.hunt || 0} hunters; monomers ${r.first.poly || 0} -> ${r.last.poly || 0}`);
}

// the player pushes a box: a box two cells east of the player moves east
{
  const b = await build(['boxes']), w = world(b, 16, 3), g = w.sim.grid();
  for (let i = 0; i < g.length; i++) if (w.names.get(g[i]).startsWith('box')) g[i] = w.codeOf.get('empty');
  const t = w.game.terminal(w.id), x = t.site % 16, y = Math.floor(t.site / 16);
  g[y * 16 + x + 2] = w.codeOf.get('box(crate)');
  w.game.keyDown('ArrowRight', w.id);
  for (let k = 0; k < 90; k++) w.game.tick();
  w.game.keyUp('ArrowRight', w.id); w.game.tick();
  const bx = [...g].findIndex(c => w.names.get(c) === 'box(crate)');
  assert.equal(Math.floor(bx / 16), y, 'the box stays in its row');
  assert.ok(bx % 16 > x + 2, `the box moved east (from ${x + 2} to ${bx % 16})`);
  assert.ok(w.game.terminal(w.id).site % 16 === bx % 16 - 1, 'the player is behind it');
  console.log(`the player pushed a box from x=${x + 2} to x=${bx % 16}`);
}
// the eraser clears bonded monomers too (not the player), and the chains
// heal: each partner left pointing at an erased cell resets its port when
// it next moves (carry repairs a port whose partner does not point back)
{
  const b = await build(['polymers']), w = world(b, 32, 5), g = w.sim.grid();
  for (let k = 0; k < 600; k++) w.game.tick();          // let chains assemble
  const offs = w.meta.world.neighbours, N = 32, opp = d => (d + 4) % 8;
  const nbr = (i, d) => ((Math.floor(i / N) + offs[d][1] + N) % N) * N + ((i % N) + offs[d][0] + N) % N;
  const dangling = () => {
    let n = 0;
    for (let i = 0; i < g.length; i++) {
      const p = ports(w.names.get(g[i])); if (!p) continue;
      for (const [pair, [pin, pout]] of Object.entries(p)) {
        if (pout !== null && ports(w.names.get(g[nbr(i, pout)]))?.[pair]?.[0] !== opp(pout)) n++;
        if (pin !== null && ports(w.names.get(g[nbr(i, pin)]))?.[pair]?.[1] !== opp(pin)) n++;
      }
    }
    return n;
  };
  const bonded = [...g].map((c, i) => { const p = ports(w.names.get(c)); return p && p.b[0] !== null && p.b[1] !== null ? i : -1; }).filter(i => i >= 0);
  assert.ok(bonded.length >= 3, `chains formed (${bonded.length} monomers bonded both ways)`);
  const erased = bonded.slice(0, 3), empty = w.codeOf.get('empty');
  for (const i of erased) w.game.paint(i, empty);
  w.game.tick();
  const after = dangling();
  assert.ok(after > 0, `the erasure left dangling ports (${after})`);
  let k = 0;
  while (dangling() > 0 && k < 3000) { w.game.tick(); k++; }
  assert.equal(dangling(), 0, `every dangling port was reset (after ${k} ticks)`);
  console.log(`the eraser cleared 3 monomers bonded both ways, leaving ${after} dangling ports; all were reset within ${k} ticks`);
}
// the eraser clears the player too, which ends it as a death would: its
// terminal loses its cursor and the game goes on
{
  const b = await build(['boxes']), w = world(b, 16, 3), g = w.sim.grid();
  const site = w.game.terminal(w.id).site;
  assert.equal(w.names.get(g[site]), 'player', 'the player is where its terminal is');
  w.game.paint(site, w.codeOf.get('empty'));
  for (let k = 0; k < 30; k++) w.game.tick();
  assert.equal(w.names.get(g[site]), 'empty', 'the player\'s cell was erased');
  assert.ok(w.game.terminal(w.id).site < 0, 'the terminal has no cursor');
  assert.ok(![...g].some(c => w.names.get(c) === 'player'), 'no player on the board');
  console.log('the eraser cleared the player, ending it; the game went on');
}
fs.rmSync(tmp, { recursive: true });
console.log('sandbox: ok');
