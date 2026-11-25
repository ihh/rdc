// The game layer: keys and guards, actions and the cursor, a bound NPC that
// takes no random actions, timers, receipts, meters, endings, the push with
// follows/2, and the compile-time rejections. tests/test_game.mjs OUT_GAME OUT_PUSHER
import fs from 'node:fs'; import os from 'node:os'; import path from 'node:path';
import { spawnSync } from 'node:child_process';
import assert from 'node:assert/strict';
import { instantiate, decode, randomState } from '../runtime/rd_runtime.mjs';
import { ToolBox } from '../runtime/rd_tools.mjs';
import { Game } from '../runtime/rd_game.mjs';

async function setup(dir, seed = 1) {
  const meta = JSON.parse(fs.readFileSync(`${dir}/model.json`));
  const sim = await instantiate(fs.readFileSync(`${dir}/model.wasm`), meta);
  const game = new Game(sim, meta, null);
  const N = game.levelSize(); sim.configure(N, N); sim.seed(seed);
  game.box = new ToolBox(meta, { decode, randomState });
  game.loadLevel(); game.seed = seed; game.start();
  return { sim, game, meta, N, term: i => decode(meta.cell_type, sim.grid()[i]) };
}
const [gameDir, pusherDir, headedDir, gemsDir, arcadeDir, turnsDir] = process.argv.slice(2);
const R = 'ArrowRight', U = 'ArrowUp';

// --- keys, guards and the cursor
{
  const { sim, game, N, term } = await setup(gameDir);
  const me = game.byId.get('player'), puppet = game.byId.get('puppet');
  assert.equal(me.site, 2 * N + 4, 'cursor starts on the first me');
  assert.equal(term(me.site), 'k(1,me)', 'the cursor site carries the control bit');
  assert.equal(term(puppet.site), 'k(1,npc)');
  // hold right for 60 ticks: repeat(180, 90) at 60 Hz fires at 0, 11, 16, ..., 56
  game.keyDown(R);
  for (let k = 0; k < 60; k++) game.tick();
  assert.equal(game.meters.get('steps'), 11, 'press, then auto-repeat after 180 ms every 90 ms');
  assert.equal(me.site, 2 * N + 15);
  assert.equal(term(2 * N + 4), 'k(0,empty)', 'the cell left behind loses the bit');
  // press up while right is held: only the latest key acts
  const y0 = Math.floor(me.site / N), x0 = me.site % N;
  game.keyDown(U); game.tick();
  assert.equal(me.site, (y0 - 1) * N + x0, 'up moved, right did not');
  for (let k = 0; k < 30; k++) game.tick();
  assert.equal(me.site % N, x0, 'while up is the latest, right does nothing');
  game.keyUp(U); game.keyUp(R);
  for (let k = 0; k < 30; k++) game.tick();
  // blocked: walking into a wall writes nothing and spends the press
  const before = me.site, steps = game.meters.get('steps');
  for (let k = 0; k < 4; k++) { game.keyDown(U); game.tick(); game.keyUp(U); game.tick(); }
  assert.equal(Math.floor(before / N), 1, 'one row below the wall');
  assert.equal(me.site, before, 'pressing into the wall does not move');
  assert.equal(game.meters.get('steps'), steps, 'and gains nothing');
}

// --- a bound NPC takes no random actions; its timer moves it; free NPCs wander
{
  const { sim, game, N, term } = await setup(gameDir, 7);
  const puppet = game.byId.get('puppet'), start = puppet.site;
  const others0 = [5 * N + 4, 7 * N + 19];
  let ticks = 0, offRow = 0;
  for (; ticks < 300 && !game.over; ticks++) {
    game.tick();
    if (Math.floor(puppet.site / N) !== 6) offRow++;
  }
  assert.equal(offRow, 0, 'the bound NPC never left its row: no random steps');
  const east = puppet.site - start;
  assert.ok(east > 0 && east <= Math.floor(ticks / 15), `timer moved it east ${east} cells in ${ticks} ticks`);
  assert.ok(others0.some(i => term(i) !== 'k(0,npc)'), 'free NPCs moved');
  let bits = 0; for (const c of sim.grid()) if (c & game.mask) bits++;
  assert.equal(bits, 2, 'exactly the two cursor sites carry the bit');
}

// --- receipts and endings: NPCs eat the coins, each pop scores 10, then win
{
  const { game } = await setup(gameDir, 3);
  let k = 0;
  while (game.tick() && k < 60 * 600) k++;
  assert.ok(game.over, 'the game ended');
  if (game.over.result === 'win') {
    assert.equal(game.meters.get('coins'), 0);
    assert.equal(game.meters.get('score'), 20, 'two coins, 10 each, counted once');
    assert.equal(game.over.message, 'All coins eaten');
  } else assert.equal(game.over.message, 'Out of time');
  console.log(`game: ${game.over.result} after ${k + 1} ticks, score ${game.meters.get('score')}`);
}

// --- the push: an impulse moves the box, follows/2 moves the cursor after it
{
  const { sim, game, N, term } = await setup(pusherDir, 11);
  // keep the wanderers away from this test: walls where they stand
  const g = sim.grid(), wall = g[0];
  for (let i = 0; i < g.length; i++) if (term(i).includes('walker')) { g[i] = wall; sim.touch(i); }
  const me = game.byId.get('player');
  assert.equal(me.site, 3 * N + 4);
  const press = () => { game.keyDown(R); game.tick(); game.keyUp(R); for (let k = 0; k < 20; k++) game.tick(); };
  press(); press();                           // walk to (6,3), next to the box at (7,3)
  assert.equal(me.site, 3 * N + 6);
  press();                                    // push
  assert.equal(term(3 * N + 8), 'k(0,c(plain,box))', 'the box moved one cell');
  assert.equal(me.site, 3 * N + 7, 'the cursor followed the player');
  assert.equal(term(me.site), 'k(1,c(plain,player))');
  assert.equal(game.meters.get('moves'), 3);
  assert.equal(game.meters.get('boxes'), 4);
  // push the box against the wall-free run until it stops at the walker's old spot (now a wall)
  press(); assert.equal(term(3 * N + 9), 'k(0,c(plain,box))');
  press();                                    // (10,3) is a wall now: the impulse fizzles
  assert.equal(term(3 * N + 9), 'k(0,c(plain,box))', 'blocked: the box stays');
  assert.equal(me.site, 3 * N + 8, 'and the player stays');
  assert.equal(term(me.site), 'k(1,c(plain,player))', 'back from waiting');
}

// --- place/3 through the painting tools' rules; respawn and lives
{
  const { sim, game, N, term } = await setup(pusherDir, 5);
  const g = sim.grid(), wall = g[0];
  for (let i = 0; i < g.length; i++) if (term(i).includes('walker')) { g[i] = wall; sim.touch(i); }
  const me = game.byId.get('player'), start = me.site;
  const tap = k => { game.keyDown(k); game.tick(); game.keyUp(k); game.tick(); };
  assert.equal(game.meters.get('blocks'), 3);
  game.keyDown(R); game.tick(); game.keyUp(R); for (let k = 0; k < 10; k++) game.tick();
  game.keyDown(R); game.tick(); game.keyUp(R); for (let k = 0; k < 10; k++) game.tick();
  assert.equal(me.site, start + 2, 'two steps right, next to a box');
  tap('w');                                         // drop a block above the player
  assert.equal(term(me.site - N), 'k(0,c(plain,block))');
  assert.equal(game.meters.get('blocks'), 2, 'a placement takes one from the stock');
  tap('w');                                         // occupied now: overwrites/2 refuses
  assert.equal(game.meters.get('blocks'), 2, 'a refused placement costs nothing');
  tap('s'); tap('a');
  assert.equal(game.meters.get('blocks'), 0);
  g[me.site - N] = g[start]; sim.touch(me.site - N);   // clear it (the start cell is empty floor)
  tap('w');
  assert.equal(term(me.site - N), 'k(0,c(plain,none))', 'no stock: nothing placed');
  for (let life = 2; life >= 0; life--) {
    const caught = BigInt(sim.meta.game.respawns[0].residue.find(([a]) => decode(sim.meta.cell_type, BigInt(a)) === 'k(0,c(plain,caught))')[0]);
    if (life < 2) {                                   // step off the start again first
      game.keyDown(R); game.tick(); game.keyUp(R); for (let k = 0; k < 10; k++) game.tick();
    }
    g[me.site] = caught | game.mask;
    sim.touch(me.site); game.tick();
    {
      assert.equal(me.site, start, 'respawned at the start');
      assert.equal(term(start), 'k(1,c(plain,player))');
      assert.equal(game.meters.get('lives'), life, 'one life taken');
    }
  }
  assert.equal(game.meters.get('lives'), 0);
  const caught = BigInt(sim.meta.game.respawns[0].residue.find(([a]) => decode(sim.meta.cell_type, BigInt(a)) === 'k(0,c(plain,caught))')[0]);
  g[me.site] = caught | game.mask; sim.touch(me.site); game.tick();
  assert.ok(game.over && game.over.result === 'lose', 'no lives left: caught for good');
}

// --- NPC actions along a heading; an own-direction key on a bound NPC
{
  const meta = JSON.parse(fs.readFileSync(`${headedDir}/model.json`));
  const code = t => { for (let c = 0n; c < 64n; c++) if (decode(meta.cell_type, c) === t) return c; };
  const E = code('k(0,empty)'), H = code('k(0,h(0))'), N = 64;
  for (const k of ['uniformized', 'clocked', 'sum']) {
    let east = 0, side = 0; const n = 300;
    for (let s = 0; s < n; s++) {
      const sim = await instantiate(fs.readFileSync(`${headedDir}/model.wasm`), meta);
      sim.configure(N, N); sim.seed(s + 1); sim.setKernel(k);
      const g = sim.grid(); g.fill(E); g[32 * N + 10] = H; sim.runUntil(1);
      const i = sim.grid().findIndex(c => c === H);
      east += i % N - 10; side += Math.abs(Math.floor(i / N) - 32);
    }
    assert.ok(Math.abs(east / n - 4) < 0.5, `${k}: a bug crawls 4 per unit time along its heading (${east / n})`);
    assert.equal(side, 0, `${k}: and never sideways`);
  }
  const { sim, game, N: M, term } = await setup(headedDir, 2);
  const me = game.byId.get('player');
  assert.equal(term(me.site), 'k(1,h(1))');
  for (let k = 0; k < 120; k++) game.tick();
  assert.equal(me.site, 5 * M + 5, 'the bound bug takes no random steps');
  assert.notEqual(term(8 * M + 20), 'k(0,h(0))', 'the free bug crawled');
  game.keyDown('t'); game.tick(); game.keyUp('t'); game.tick();
  assert.equal(me.site, 6 * M + 5, 'the own key moved it along its heading (down)');
}

// --- replay: the seed and the logged keys and paint reproduce the game
{
  const play = async (rec) => {
    const s = await setup(gameDir, 99);
    if (rec) s.game.replay(rec);
    let x = 12345; const rnd = () => (x = (x * 1103515245 + 12345) % 2147483648) / 2147483648;
    const keys = ['ArrowUp', 'ArrowDown', 'ArrowLeft', 'ArrowRight'], held = new Set();
    for (let k = 0; k < 600; k++) {
      if (!rec) {
        if (rnd() < 0.1) { const key = keys[Math.floor(rnd() * 4)]; if (held.has(key)) { s.game.keyUp(key); held.delete(key); } else { s.game.keyDown(key); held.add(key); } }
        if (k === 100) s.game.paint(3 * s.N + 20, s.game.box.particles[0].code);
      }
      if (!s.game.tick()) break;
    }
    return { grid: Array.from(s.sim.grid(), String).join(','), meters: [...s.game.meters], rec: s.game.record(), sites: s.game.cursors.map(c => c.site) };
  };
  const a = await play(null), b = await play(a.rec);
  assert.ok(a.rec.events.length > 20, 'keys were logged');
  assert.ok(a.rec.events.some(e => e[1] === 'paint'), 'paint was logged');
  assert.equal(b.grid, a.grid, 'replay: the same board');
  assert.deepEqual(b.meters, a.meters); assert.deepEqual(b.sites, a.sites);
}

// --- a generated level, a view and icons
{
  const { game, term, N } = await setup(gemsDir, 1);
  assert.equal(N, 40);
  assert.equal(term(2 * N + 2), 'k(1,player)', 'level_cell placed the player and the cursor');
  assert.equal(term(0), 'k(0,rock)');
  assert.equal(game.views.get('player'), 7);
  assert.ok(game.meters.get('left') > 0);
  const meta = JSON.parse(fs.readFileSync(`${gemsDir}/model.json`));
  assert.equal(meta.icons.length, 6);
  assert.equal(meta.icons[0].src, 'game-icons:delapouite/person');
}

// --- sweep, shift, stamp, the ray guard, sight, and an input key
{
  const { sim, game, N, term } = await setup(arcadeDir, 4);
  const row = (y, x0, x1) => Array.from({ length: x1 - x0 }, (_, k) => term(y * N + x0 + k).replace(/^k\(\d,|\)$/g, ''));
  const tap = k => { game.keyDown(k); game.tick(); game.keyUp(k); game.tick(); };
  assert.deepEqual(row(2, 2, 7), ['empty', 'inv', 'inv', 'inv', 'empty']);
  tap('m');
  assert.deepEqual(row(2, 2, 8), ['empty', 'empty', 'inv', 'inv', 'inv', 'empty'], 'the formation marched one cell, in lockstep');
  const rider = game.byId.get('rider');
  assert.equal(rider.site, 4 * N + 3);
  tap('k');
  assert.deepEqual(row(4, 2, 8), ['empty', 'empty', 'p', 'p', 'p', 'empty'], 'the row rotated east');
  assert.equal(rider.site, 4 * N + 4, 'and carried its cursor');
  const piece = game.byId.get('piece');
  tap('j');
  assert.equal(piece.site, 7 * N + 15, 'the piece fell one cell');
  assert.deepEqual([term(6 * N + 15), term(7 * N + 15), term(8 * N + 15)], ['empty', 'p', 'p']);
  for (let k = 0; k < 5; k++) tap('j');
  assert.equal(piece.site, 9 * N + 15, 'it stopped on the water: all or nothing');
  // the ray: a wall between the player and the target blocks the shot
  const me = game.byId.get('player');
  tap('f');
  assert.equal(term(me.site + 1), 'empty', 'no clear line: no shot');
  const vis = game.visible(me, 6);
  assert.ok(vis.has(8 * N + 8) && !vis.has(8 * N + 9), 'sight: the wall is seen, not what is behind it');
  sim.grid()[8 * N + 8] = sim.grid()[8 * N + 7]; sim.touch(8 * N + 8);
  tap('f');
  assert.equal(term(me.site + 1), 'spark', 'a clear line: the shot fires');
  // input: the raft moves only while g is held
  const raft = () => sim.grid().findIndex((c, i) => term(i).includes('raft'));
  const r0 = raft();
  for (let k = 0; k < 60; k++) game.tick();
  assert.equal(raft(), r0, 'no wind, no drift');
  const places = new Set([r0]);
  game.keyDown('g'); for (let k = 0; k < 60; k++) { game.tick(); places.add(raft()); } game.keyUp('g');
  assert.ok(places.size > 1, 'the wind drives it (it visited more than one cell)');
}

// --- turn pacing, random presses under a cursor, rotation
{
  const { sim, game, N, term } = await setup(turnsDir, 3);
  const t0 = sim.time(), free = () => sim.grid().findIndex((c, i) => i !== game.byId.get('bug').site && term(i).startsWith('k(0,h('));
  const f0 = free();
  for (let k = 0; k < 120; k++) game.tick();
  assert.equal(sim.time(), t0, 'no action, no time');
  assert.equal(free(), f0, 'and nothing moved');
  game.keyDown('ArrowRight'); game.tick(); game.keyUp('ArrowRight'); game.tick();
  for (let k = 0; k < 60; k++) game.tick();
  assert.equal(sim.time(), t0 + 0.5, 'one action: one turn of 0.5, played out over the next ticks');
  for (let k = 0; k < 40; k++) { game.keyDown('ArrowRight'); game.tick(); game.keyUp('ArrowRight'); game.tick(); }
  assert.equal(term(10 * N + 10), 'k(1,empty)', 'npc_under_cursor: the bound bug crawled off (the cursor stays: NPC moves never move it)');
  const meta = JSON.parse(fs.readFileSync(`${turnsDir}/model.json`));
  const rot = new Map(meta.game.rotations.map(([c, d]) => [decode(meta.cell_type, BigInt(c)), d]));
  assert.equal(rot.get('k(0,h(3))'), 3); assert.equal(rot.get('k(0,h(0))'), 0);
  assert.ok(Math.abs(game.rotations.get(BigInt(meta.game.rotations.find(([c]) => decode(meta.cell_type, BigInt(c)) === 'k(0,h(0))')[0])) - Math.PI / 2) < 1e-12,
            'east is a quarter turn clockwise from up');
}

// --- rejections
{
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'rdc-game-'));
  const reject = (name, src, kind) => {
    const f = path.join(tmp, name + '.pl'); fs.writeFileSync(f, src);
    const r = spawnSync('swipl', ['rdc.pl', '--', f, path.join(tmp, name)], { encoding: 'utf8' });
    assert.ok(r.status !== 0 && r.stderr.includes(kind), `${name}: expected ${kind}, got ${r.stderr.slice(0, 200)}`);
  };
  const base = 'cell(a). cell(b(D)) :- direction(D). r(a, a, a, a, 1.0).\n';
  reject('dirdep', base + 'action(push, D, a, a, b(D), a, stay) :- direction(D).\nnpc_rate(push, a, 1.0).\n',
         'npc_action_depends_on_direction');
  reject('undef', base + 'action(go, D, a, a, a, a, stay) :- direction(D).\nkey(x, jump, 0, pressed).\ncursor(player, at(0, 0)).\n',
         'game_action_undefined');
  reject('guard', base + 'action(go, D, a, a, a, a, stay) :- direction(D).\nkey(x, go, 0, soon).\n', 'bad_key_guard');
  reject('legend', base + "level(['aq']). legend(a, a).\n", 'level_char_without_legend');
  reject('turns', base + 'action(t, D, a, a, b(D), a, stay) :- direction(D).\nnpc_rate(t, a, 1.0).\n', 'npc_action_depends_on_direction');
  reject('icon', base + 'icon(a, ghost).\n', 'bad_icon');
  reject('input', base + 'q(X) :- input(w, X).\n', 'input_outside_reaction');
  reject('shift', base + 'shift(s, 0, 1).\n', 'shift_direction_not_horizontal');
  fs.rmSync(tmp, { recursive: true });
}
console.log('game layer: all checks passed');
