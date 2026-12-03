// Where Pipeline's simulation time goes, by board composition
// (spec/rate-budget.md). For each kind of particle and count N, N copies are
// written onto random floor cells, and the board runs for a few seconds of
// physical time: real time per physical second, attempts per physical
// second, events, and (with the profiling build) instructions per attempt.
//   node tools/rate_budget.mjs PLAIN_DIR [PROF_DIR] [--arena=W] [--secs=S] [--kinds=a,b] [--counts=0,1,4] [--loose] [--global-site] [--json=F]
// PLAIN_DIR is a plain build of models/games/pipeline.pl (viewer/models/pipeline),
// PROF_DIR the same model built with --profile. Without --arena the level is
// drawn by its begin/0 (through the browser compiler's Prolog) and a runner
// joins as the player; with --arena=W the board is W x W floor walled with
// rock and nothing else, so the counts can go higher.
import fs from 'node:fs'; import path from 'node:path';
import { createRequire } from 'node:module';
import { instantiate, decode, encode, keyValue, readProfile, resetProfile, Simulation } from '../runtime/rd_runtime.mjs';
import { Game } from '../runtime/rd_game.mjs';

const args = process.argv.slice(2);
const opt = (k, d) => { const a = args.find(x => x.startsWith(`--${k}=`)); return a ? a.slice(k.length + 3) : d; };
const [plainDir, profDir] = args.filter(a => !a.startsWith('--'));
const ARENA = Number(opt('arena', 0)), SECS = Number(opt('secs', 2)), WARM = Number(opt('warm', 0.5));
const COUNTS = opt('counts', '0,1,4,16,64').split(',').map(Number);
// --loose: cells attempt at deg x their alternative's bond bound, the rate
// before direction bounds (Simulation.TIGHT_DIRECTIONS false)
if (args.includes('--loose')) Simulation.TIGHT_DIRECTIONS = false;
// --global-site: every cell attempts its site at the module's largest site
// bound, the rate before per-class site bounds (Simulation.CLASS_SITE_BOUNDS false)
if (args.includes('--global-site')) Simulation.CLASS_SITE_BOUNDS = false;
const root = path.resolve(path.dirname(new URL(import.meta.url).pathname), '..');
const load = d => ({ meta: JSON.parse(fs.readFileSync(`${d}/model.json`)), wasm: fs.readFileSync(`${d}/model.wasm`) });
const plain = load(plainDir), prof = profDir ? load(profDir) : null;
const sim0Clocked = !!plain.meta.clocks && plain.meta.kernel?.kind !== 'switching';
const ct = plain.meta.cell_type;

// a state's code from its text (encode parses it against the cell type:
// Pipeline has 573,878,258 states, too many to list)
const CODES = new Map();
const code = t => {
  if (!CODES.has(t)) { const c = encode(ct, t); if (c === null) throw new Error('no state ' + t); CODES.set(t, c); }
  return CODES.get(t);
};

export const KINDS = {
  runner: 'me(k(thief,none,none,none),8,6,1,0,none)',      // the player's own character, idle
  fighter1: 'me(k(fighter,sword,none,none),8,4,1,1,none)',  // the level's fighter of the other faction
  flame: 'm(0)',
  fire: 'fixed(fire(wood))',
  rope_slack: 'rope(line,null,null,loose)',          // a dropped unit, no partners
  rope_dangling: 'rope(line,0,4,loose)',             // ports at floor: lets go at 60 a second, twice
  impulse: 'fixed(imp(crate,0))',
  fly: 'fly(pickaxe,0,3)',
  steam: 'gas(steam,earth)',
  plasma: 'gas(plasma,earth)',
  projectile: 'pj(ray,go,0,0,earth)',
  lone_head: 'lh(0,go,3,none,earth)',
};
const kinds = opt('kinds', Object.keys(KINDS).join(',')).split(',');

let rdc = null;
async function prolog() {
  if (rdc) return rdc;
  const require = createRequire(import.meta.url);
  const cdir = path.join(root, 'viewer/compiler');
  const sources = JSON.parse(fs.readFileSync(path.join(cdir, 'sources.json'), 'utf8'));
  rdc = await require(path.join(cdir, 'rdc_core.js')).create({
    SWIPL: require(path.join(cdir, 'swipl/swipl-web.js')), sources, locateFile: f => path.join(cdir, 'swipl', f) });
  rdc.play.load('models/games/pipeline.pl', fs.readFileSync(path.join(root, 'models/games/pipeline.pl'), 'utf8'));
  return rdc;
}

function lcg(seed) { let z = seed >>> 0; return () => ((z = (Math.imul(z, 1664525) + 1013904223) >>> 0) / 4294967296); }

// A board: the level with the player joined, or a bare arena. Returns the
// sim and a function that advances physical time by dt (game ticks in the
// level, runUntil in the arena).
async function board(build, seed) {
  const sim = await instantiate(build.wasm, build.meta);
  if (ARENA) {
    const W = ARENA; sim.configure(W, W); sim.seed(seed);
    const g = sim.grid(), floor = code('floor'), rock = code('fixed(rock)');
    for (let y = 0; y < W; y++) for (let x = 0; x < W; x++) g[y * W + x] = (x === 0 || y === 0 || x === W - 1 || y === W - 1) ? rock : floor;
    return { sim, advance: dt => sim.runUntil(sim.time() + dt), W };
  }
  const game = new Game(sim, build.meta, null, (await prolog()).play);
  const N = game.levelSize(); sim.configure(N, N); sim.seed(seed); game.seed = seed; game.start();
  game.join('runner'); game.tick();
  const ticks = dt => { const n = Math.round(dt * 60); for (let k = 0; k < n; k++) game.tick(); };
  return { sim, advance: ticks, W: N, game };
}

function sprinkle(sim, W, state, n, rnd) {
  const g = sim.grid(), floor = code('floor'), c = code(state);
  const free = []; for (let i = 0; i < g.length; i++) if (g[i] === floor) free.push(i);
  for (let k = 0; k < n && free.length; k++) {
    const j = Math.floor(rnd() * free.length), i = free[j]; free[j] = free[free.length - 1]; free.pop();
    g[i] = c; sim.touch(i);
  }
  return n;
}

// the sum of the class bounds of the cells on the board: the clocked
// kernel's attempt rate if every cell were armed (with latest-held keys, each
// at its site's key value), bonds and site together (site: the site part)
function boundLoad(sim) {
  const g = sim.grid(), clk = sim.meta.clocks, cls = clk.classes, by = new Map(), NV = clk.key_values || 1;
  let total = 0, site = 0;
  for (let i = 0; i < g.length; i++) {
    const v = NV > 1 ? keyValue(sim.indicators(i)) : 0;
    const c0 = cls[sim.x.clock_class(g[i])], c = NV > 1 && c0.key_bounds ? c0.key_bounds[v] : c0;
    const s = !clk.site_bound ? 0 : Simulation.CLASS_SITE_BOUNDS && c0.site_bounds ? c0.site_bounds[v] : clk.site_bound;
    const b = (c.dir_bounds ? c.dir_bounds.reduce((x, y) => x + y, 0) : sim.deg * c.alt_bound) + s;
    total += b; site += s;
    const t = decode(ct, g[i]).replace(/\(.*$/, '');
    by.set(t, (by.get(t) || 0) + b);
  }
  return { total, site, by };
}

async function measure(kind, n) {
  const state = KINDS[kind];
  const runs = [];
  for (const build of prof ? [plain, prof] : [plain]) {
    const B = await board(build, 7);
    sprinkle(B.sim, B.W, state, n, lcg(3));
    B.advance(WARM);
    const load0 = boundLoad(B.sim);
    if (build === prof) resetProfile(B.sim);
    const a0 = B.sim.attempts, e0 = B.sim.events, t0 = B.sim.time(), w0 = performance.now();
    B.advance(SECS);
    const wall = (performance.now() - w0) / 1000, phys = B.sim.time() - t0;
    runs.push({ wall, phys, att: B.sim.attempts - a0, ev: B.sim.events - e0, load: load0, p: build === prof ? readProfile(B.sim) : null,
                left: B.sim.grid().filter(c => c === code(state)).length });
  }
  const [r, q] = runs;
  // (attempts: the profiling build counts them, on the same trajectory; an
  // event kernel's run(n) stops at the slice's end, so sim.attempts, which
  // adds n, counts cells times slices there, not attempts: no number without
  // a profiling build)
  const att = q ? q.p.attempts * r.phys / q.phys : sim0Clocked ? NaN : r.att;
  return { kind, n, wallPerSec: r.wall / r.phys, attPerSec: att / r.phys, evPerSec: r.ev / r.phys,
           nsPerAtt: 1e9 * r.wall / att, boundLoad: r.load.total, siteLoad: r.load.site, left: r.left,
           mean: q ? q.p.mean : null, p99: q ? q.p.p99 : null, max: q ? q.p.max : null,
           top: [...r.load.by.entries()].sort((a, b) => b[1] - a[1]).slice(0, 3).map(([k, v]) => `${k}:${v.toFixed(0)}`).join(' ') };
}

const cert = (prof || plain).meta.certificate.total_worst_case_per_attempt;
console.log(`# ${ARENA ? `arena ${ARENA}x${ARENA}` : 'level'}, ${SECS} s measured after ${WARM} s; certificate ${cert} instrs/attempt`);
console.log('kind           N   left  real s/phys s   attempts/s    events/s   ns/att  mean instr  p99    max   bound load/s     (site)  top bound loads');
const rows = [];
await measure(kinds[0], 0);   // (a first run warms the JIT; discarded)
for (const kind of kinds) for (const n of COUNTS) {
  if (n === 0 && kind !== kinds[0]) continue;
  const m = await measure(kind, n); rows.push(m);
  console.log(`${(n ? kind : 'baseline').padEnd(13)} ${String(n).padStart(3)} ${String(m.left).padStart(6)} ${m.wallPerSec.toFixed(4).padStart(13)} ${m.attPerSec.toExponential(2).padStart(12)} ${m.evPerSec.toExponential(2).padStart(11)} ${m.nsPerAtt.toFixed(0).padStart(8)} ${m.mean === null ? '-'.padStart(11) : m.mean.toFixed(0).padStart(11)} ${String(m.p99 ?? '-').padStart(5)} ${String(m.max ?? '-').padStart(6)} ${m.boundLoad.toExponential(2).padStart(13)} ${m.siteLoad.toExponential(2).padStart(10)}  ${m.top}`);
}
if (opt('json', null)) fs.writeFileSync(opt('json'), JSON.stringify(rows, null, 1));
