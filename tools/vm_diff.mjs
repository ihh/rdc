// Compare the game's interpreter (runtime/rd_vm.mjs) with Prolog on a
// model's scripts: compiles MODEL, then runs begin/0 and every happen/3
// clause in both (the game's check mode), over several seeds and ticks, and
// reports each disagreement, each script that did not compile, and each run
// that fell back to Prolog, and the scripts that failed with an error
// (scriptErrors: the game carries on without their effects).
//   node tools/vm_diff.mjs MODEL.pl [SEEDS] [TICKS]
import fs from 'node:fs'; import path from 'node:path'; import os from 'node:os';
import { spawnSync } from 'node:child_process'; import { createRequire } from 'node:module';
import { instantiate } from '../runtime/rd_runtime.mjs';
import { Game } from '../runtime/rd_game.mjs';

const root = path.resolve(path.dirname(new URL(import.meta.url).pathname), '..');
const [model, seedsArg = '3', ticksArg = '120'] = process.argv.slice(2);
if (!model) { console.error('usage: node tools/vm_diff.mjs MODEL.pl [SEEDS] [TICKS]'); process.exit(2); }
const out = fs.mkdtempSync(path.join(os.tmpdir(), 'vmdiff-'));
const r = spawnSync('swipl', ['rdc.pl', '--', path.resolve(model), out], { cwd: root, encoding: 'utf8' });
if (r.status !== 0) { console.error(r.stderr || r.stdout); process.exit(1); }
const meta = JSON.parse(fs.readFileSync(`${out}/model.json`)), wasm = fs.readFileSync(`${out}/model.wasm`);
const g = meta.game;
if (!g) { console.error('no game layer: nothing to compare'); process.exit(1); }
const require = createRequire(import.meta.url), cdir = path.join(root, 'viewer/compiler');
const rdc = await require(path.join(cdir, 'rdc_core.js')).create({ SWIPL: require(path.join(cdir, 'swipl/swipl-web.js')),
  sources: JSON.parse(fs.readFileSync(path.join(cdir, 'sources.json'), 'utf8')), locateFile: f => path.join(cdir, 'swipl', f) });
rdc.play.load('models/vm_diff_input.pl', fs.readFileSync(model, 'utf8'));
const notCompiled = [
  ...g.begin_vm.map((p, i) => p ? null : `begin/0 clause ${i + 1}`),
  ...g.triggers.map((t, i) => t.fast ? null : `happen/3 clause ${i + 1} (${t.kind} ${t.owner})`),
].filter(Boolean);
let runs = 0, fallbacks = 0; const problems = [], errors = [];
for (let seed = 1; seed <= +seedsArg; seed++) {
  try {
    const sim = await instantiate(wasm, meta), game = new Game(sim, meta, null, rdc.play);
    game.checkFast = true;
    const N = game.levelSize() || 32; sim.configure(N, N); sim.seed(seed); game.seed = seed;
    game.start();
    for (const c of g.characters) game.join(c.name);
    for (let k = 0; k < +ticksArg && game.tick(); k++);
    runs += game.fastChecks || 0; fallbacks += game.vmFallbacks || 0;
    for (const e of game.scriptErrors || []) errors.push(`seed ${seed}, tick ${e.tick}, ${e.what}: ${e.message}`);
  } catch (e) { problems.push(`seed ${seed}: ${String(e.message || e).slice(0, 2000)}`); }
}
console.log(JSON.stringify({ runs_compared: runs, fallbacks, not_compiled: notCompiled, script_errors: errors, problems }, null, 2));
fs.rmSync(out, { recursive: true });
process.exit(problems.length ? 1 : 0);
