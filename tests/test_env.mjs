// The training environment (runtime/rd_env.mjs) on gems: the agents from
// drive/3 and reward/2, the observation's layout and contents, key presses
// held for a decision, rewards from the reward meter, the end of an
// episode. tests/test_env.mjs OUT_GEMS
import fs from 'node:fs'; import path from 'node:path'; import { createRequire } from 'node:module';
import assert from 'node:assert/strict';
import { instantiate, decode } from '../runtime/rd_runtime.mjs';
import { Env } from '../runtime/rd_env.mjs';

const require = createRequire(import.meta.url);
const cdir = path.resolve(path.dirname(new URL(import.meta.url).pathname), '../viewer/compiler');
const sources = JSON.parse(fs.readFileSync(path.join(cdir, 'sources.json'), 'utf8'));
const rdc = await require(path.join(cdir, 'rdc_core.js')).create({
  SWIPL: require(path.join(cdir, 'swipl/swipl-web.js')), sources, locateFile: f => path.join(cdir, 'swipl', f) });
const [gemsDir] = process.argv.slice(2);
const meta = JSON.parse(fs.readFileSync(`${gemsDir}/model.json`));
rdc.play.load('models/games/gems.pl');
const sim = await instantiate(fs.readFileSync(`${gemsDir}/model.wasm`), meta);
const env = new Env(sim, meta, rdc.play).reset(1);
const code = t => { for (let c = 0n; c < 64n; c++) { try { if (decode(meta.cell_type, c) === t) return c; } catch {} } };

// agents and the layout: 15 x 15 cells of 3 * 16 + 2 channels; side: 8 keys
// x 3, 4 shown meters, the message flag, no features
const [a, ...rest] = env.agents();
assert.deepEqual(a, { channel: 'player', cursor: 'player', policy: 'gem_seeker' });
assert.equal(rest.length, 0);
assert.deepEqual(env.keys.map(k => k.key), ['down', 'left', 'right', 'up', 'a', 'd', 's', 'w']);
let o = env.observe(a);
assert.equal(o.cells.length, 15 * 15 * 50);
assert.equal(o.side.length, 8 * 3 + 4 + 1);
const C = 50, cell = (dq, dr) => o.cells.subarray(((dr + 7) * 15 + dq + 7) * C, ((dr + 7) * 15 + dq + 8) * C);
assert.deepEqual([...cell(0, 0).subarray(0, 48)], [...env.atlas(code('player'))], 'the centre is the player');
assert.equal(cell(0, 0)[48], 1, 'visible'); assert.equal(cell(0, 0)[49], 0);
const [gemsM, leftM, livesM, stonesM] = o.side.subarray(24, 28);
assert.equal(gemsM, 0, 'no gems yet'); assert.equal(livesM, 1, 'lives full'); assert.equal(stonesM, 1, 'stones full');
assert.ok(leftM > 0 && leftM < 0.1, 'the gems left, a count, scaled by the board');

// a gem beside the player: press right, collect it, reward 1
const game = env.game, g = sim.grid(), me = game.byId.get('player'), right = game.offsetSite(me.site, 1, 0);
g[right] = code('gem'); sim.touch(right);
const bits = key => env.keys.map(k => k.key === key ? 1 : 0);
let { rewards, done } = env.step(new Map([['player', bits('right')]]));
assert.equal(rewards.get('player'), 1, 'one gem, reward 1'); assert.equal(done, false);
assert.equal(me.site, right, 'the player moved right');
o = env.observe(a);
assert.equal(o.side[2 * 3], 1, 'right is held'); assert.ok(o.side[2 * 3 + 1] > 0 && o.side[2 * 3 + 1] < 0.2, 'pressed a decision ago');
({ rewards } = env.step(new Map([['player', bits(null)]])));
assert.equal(rewards.get('player'), 0);
o = env.observe(a);
assert.equal(o.side[2 * 3], 0, 'released'); assert.ok(o.side[2 * 3 + 2] < 0.2);

// caught: the player's cell is `hurt`, a state no drive/3 clause plays; the
// channel keeps its policy and goes on observing, with the same layout
g[me.site] = code('hurt'); sim.touch(me.site);
const [h] = env.agents();
assert.deepEqual(h, { channel: 'player', cursor: 'player', policy: 'gem_seeker' }, 'the policy sticks to the channel');
assert.equal(env.observe(h).side.length, 29);

// the end: no lives left
game.meters.set('lives', 0);
({ done } = env.step(new Map()));
assert.equal(done, true, 'finish/1 ends the episode');

// a reset is a fresh game from the seed
const env2 = new Env(sim, meta, rdc.play).reset(1);
assert.equal(env2.game.byId.get('player').site, env2.game.siteAt(2, 2));
console.log('environment: all checks passed');
