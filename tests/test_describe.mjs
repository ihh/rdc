// Descriptions and light through cells (models/test/describe.pl): a state
// reads as the first describe/2 or describe/3 clause that holds, as the
// terminal asking sees it, its holes filled from the state and named by
// called/2, or else as its functor; Game.describe(site, id) gives the text
// and the whole state. Light stops at a wall and passes half through a
// crate (transmits/2), and the per-state tables do not list every state.
// tests/test_describe.mjs OUT_DESCRIBE
import fs from 'node:fs'; import path from 'node:path';
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';
import { instantiate, decode } from '../runtime/rd_runtime.mjs';
import { Game } from '../runtime/rd_game.mjs';

const require = createRequire(import.meta.url);
const cdir = path.resolve(path.dirname(new URL(import.meta.url).pathname), '../viewer/compiler');
const sources = JSON.parse(fs.readFileSync(path.join(cdir, 'sources.json'), 'utf8'));
const rdc = await require(path.join(cdir, 'rdc_core.js')).create({
  SWIPL: require(path.join(cdir, 'swipl/swipl-web.js')), sources, locateFile: f => path.join(cdir, 'swipl', f) });

const dir = process.argv[2];
const meta = JSON.parse(fs.readFileSync(`${dir}/model.json`));
const sim = await instantiate(fs.readFileSync(`${dir}/model.wasm`), meta);
rdc.play.load('models/test/describe.pl');
const game = new Game(sim, meta, null, rdc.play);
const N = game.levelSize(); sim.configure(N, N); sim.seed(1); game.seed = 1; game.start();
const code = t => { for (let c = 0n; c < 4096n; c++) { try { if (decode(meta.cell_type, c) === t) return c; } catch {} } throw new Error('no state ' + t); };
const site = (x, y) => game.siteAt(x, y);
const put = (x, y, t) => { const i = site(x, y); sim.grid()[i] = code(t); sim.touch(i); };
const thief = game.join('thief'), mage = game.join('mage'); game.tick();
const text = (x, y, id = null) => game.describe(site(x, y), id).text;

// defaults, plain text, and the whole state as Prolog
assert.deepEqual(game.describe(site(0, 0), thief), { text: 'bare floor', term: 'floor' }, 'a string');
assert.deepEqual(game.describe(site(6, 4), null), { text: 'wall', term: 'wall' }, 'no clause: the functor');
put(7, 7, 'rock_face');
assert.equal(text(7, 7), 'rock face', 'the functor with underscores as spaces');
// holes filled from the state, named by called/2; a computed part named too
assert.deepEqual(game.describe(site(1, 1), mage), { text: 'thief with 5 hit points, holding a lock-pick set', term: 'me(thief,5,lock_pick)' });
assert.equal(text(3, 1), 'magic user with 4 hit points', 'the magic user, holding nothing');
put(5, 6, 'me(thief,2,dagger)');
assert.equal(text(5, 6), 'thief with 2 hit points, holding a dagger');
// the viewer: a magic user knows the potion; a thief, or no one, does not
assert.equal(text(1, 3, mage), 'a potion of healing', 'the magic user identifies it');
assert.equal(text(1, 3, thief), 'an unidentified potion', 'the thief does not');
assert.equal(text(1, 3, null), 'an unidentified potion', 'nor a spectator');
put(1, 3, 'potion(strength)');
assert.equal(text(1, 3, mage), 'a potion of strength', 'the kind is a hole: the table keeps one class for both potions');
// and/1 joins the items that are not empty
// and/3 adds its lead, or with every item empty gives its else
assert.equal(text(2, 3), 'a bag holding apple and dagger');
assert.equal(text(3, 3), 'a bag, empty');
put(3, 3, 'bag(lock_pick,apple,dagger)');
assert.equal(text(3, 3), 'a bag holding lock-pick set, apple and dagger');
put(3, 3, 'bag(none,none,apple)');
assert.equal(text(3, 3), 'a bag holding apple');
put(3, 3, 'pair(none,none)');
assert.equal(text(3, 3), 'a pair: ', 'and/1 with nothing in it');
put(3, 3, 'pair(dagger,apple)');
assert.equal(text(3, 3), 'a pair: dagger and apple');
// describeTerm: a part of a state, given as text: a state is described as
// one; anything else as called/2 names it, or its name
const dt = (t, id = null) => game.describeTerm(t, id);
assert.deepEqual(dt('potion(healing)', mage), { text: 'a potion of healing', term: 'potion(healing)' }, 'a state, as the viewer sees it');
assert.equal(dt('potion( healing )', thief).text, 'an unidentified potion');
assert.deepEqual(dt('lock_pick'), { text: 'lock-pick set', term: 'lock_pick' }, 'a value called/2 names');
assert.equal(dt('magic').text, 'magic user');
assert.equal(dt('none').text, 'none', 'called as nothing: its name');
assert.deepEqual(dt('5'), { text: '5', term: '5' }, 'a number');
assert.equal(dt('apple').text, 'apple');
assert.equal(dt('some_thing(1,[a,b])').text, 'some thing', 'a term no state is: its functor');
assert.equal(dt('Not a term('), null, 'text that is no term');
// the walker's hit points and class are holes, and so are the slots: the
// table has a class per thing a walker holds and one for each other kind
// of state, not one per state
const d = meta.game.describe;
assert.ok(d.table.values.length <= 12, `${d.table.values.length} classes`);
console.log(`describe: defaults, holes, called/2, and/1 and the viewer's class (${d.templates.length} templates over ${d.table.values.length} classes)`);

// light: the torch (radius 3, white, no ambient) at (4, 4); a wall at
// (6, 4) and a crate at (4, 3)
const all = [...Array(N * N).keys()];
const L = game.lightMap(all), at = (x, y) => +L.get(site(x, y))[0].toFixed(4);
assert.equal(at(5, 4), 0.75, 'one cell: 1 - 1/4');
assert.equal(at(6, 4), 0.5, 'the wall itself is lit');
assert.equal(at(7, 4), 0, 'behind the wall: dark');
assert.equal(at(4, 3), 0.75, 'the crate itself is lit in full');
assert.equal(at(4, 2), 0.25, 'behind the crate: half of 1 - 2/4');
assert.equal(at(4, 1), 0.125, 'three cells, behind the crate');
assert.equal(at(4, 0), 0, 'past the radius');
assert.equal(at(2, 4), 0.5, 'two cells the other way, clear');
// a crate in the way twice halves it twice
put(3, 4, 'crate');
const L2 = game.lightMap(all);
assert.equal(+L2.get(site(2, 4))[0].toFixed(4), 0.25, 'through a crate: half');
put(3, 4, 'floor'); put(2, 4, 'crate');
assert.equal(+game.lightMap(all).get(site(1, 4))[0].toFixed(4), 0.125, 'one crate between: half of 1/4');
console.log('describe: light stops at a wall, is halved by a crate, and lights the blocking cell itself');
