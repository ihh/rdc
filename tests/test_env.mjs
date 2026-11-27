// The training environment (runtime/rd_env.mjs) on gems: an agent terminal
// per character a policy plays (drive/3, reward/2), the observation's layout
// and contents, key presses held for a decision, rewards from the
// terminal's reward meter, the end of an episode. tests/test_env.mjs OUT_GEMS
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
const env = new Env(sim, meta, rdc.play, { policy: 'gem_seeker' }).reset(1);
const code = t => { for (let c = 0n; c < 128n; c++) { try { if (decode(meta.cell_type, c) === t) return c; } catch {} } };

// agents and the layout: 15 x 15 cells of 3 * 16 + 2 channels; side: the
// observed meters (catches, read by the hunter curriculum; left, a count),
// the message flag, no features
const [a, ...rest] = env.agents();
assert.deepEqual(a, { terminal: 0, policy: 'gem_seeker' });
assert.equal(rest.length, 0);
assert.deepEqual(env.keys.map(k => k.key), ['a', 'd', 'down', 'left', 'right', 's', 'up', 'w']);
let o = env.observe(a);
assert.equal(o.cells.length, 15 * 15 * 50);
assert.equal(o.side.length, 3);
const C = 50, cell = (dq, dr) => o.cells.subarray(((dr + 7) * 15 + dq + 7) * C, ((dr + 7) * 15 + dq + 8) * C);
assert.deepEqual([...cell(0, 0).subarray(0, 48)], [...env.atlas(code('player(3,3)'))], 'the centre is the player');
assert.equal(cell(0, 0)[48], 1, 'visible'); assert.equal(cell(0, 0)[49], 0);
assert.equal(o.side[0], 0, 'catches (the hunter curriculum reads it), none yet');
assert.ok(o.side[1] > 0 && o.side[1] < 0.1, 'the gems left, a count, scaled by the board');
assert.equal(o.side[2], 0, 'no message');

// a gem beside the player: hold right, collect it, reward 1
const game = env.game, g = sim.grid(), me = game.terminal(0), right = game.offsetSite(me.site, 1, 0);
g[right] = code('gem'); sim.touch(right);
const bits = key => env.keys.map(k => k.key === key ? 1 : 0);
let rewards, done, total = 0, n = 0;
do { ({ rewards, done } = env.step(new Map([[0, bits('right')]]))); total += rewards.get(0); n++; } while (me.site !== right && n < 20);
assert.equal(me.site, right, 'held right (10 a second), the player moved right, its cursor with it');
assert.equal(total, 1, 'one gem, reward 1'); assert.equal(done, false);
({ rewards } = env.step(new Map([[0, bits(null)]])));
assert.equal(rewards.get(0), 0);

// stunned: a state no drive/3 clause plays; the terminal keeps its policy
// and goes on observing, with the same layout
g[me.site] = code('stunned(3,2)'); sim.touch(me.site);
const [h] = env.agents();
assert.deepEqual(h, { terminal: 0, policy: 'gem_seeker' }, 'the policy sticks to the terminal');
assert.equal(env.observe(h).side.length, 3);

// the end: the cursor removed (caught)
g[me.site] = code('remains'); sim.touch(me.site);
({ done } = env.step(new Map()));
assert.equal(done, true, 'a removed cursor ends the episode');

// a reset is a fresh game from the seed
const env2 = new Env(sim, meta, rdc.play, { policy: 'gem_seeker' }).reset(1);
assert.equal(env2.game.terminal(0).site, env2.game.siteAt(2, 2));
// the other role, with no terminal: a hunter at its first spawn cell, acting by its idle rates
assert.equal(decode(meta.cell_type, sim.grid()[env2.game.siteAt(36, 36)]), 'h(2)');
assert.deepEqual(env2.others, ['hunter']);
// training the hunter: the explorer is on the board with no terminal
const env3 = new Env(sim, meta, rdc.play, { policy: 'hunt' }).reset(1);
assert.deepEqual(env3.agents(), [{ terminal: 0, policy: 'hunt' }]);
assert.equal(env3.game.terminal(0).site, env3.game.siteAt(36, 36));
assert.equal(decode(meta.cell_type, sim.grid()[env3.game.siteAt(2, 2)]), 'player(3,3)');
assert.equal(env3.game.cursors.length, 1, 'one cursor: the hunter\'s');
console.log('environment: all checks passed');
