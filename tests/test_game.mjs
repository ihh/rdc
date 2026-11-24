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
  game.loadLevel(); game.start();
  return { sim, game, meta, N, term: i => decode(meta.cell_type, sim.grid()[i]) };
}
const [gameDir, pusherDir] = process.argv.slice(2);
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
  fs.rmSync(tmp, { recursive: true });
}
console.log('game layer: all checks passed');
