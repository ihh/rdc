// The game layer (lib/rd_game.pl compiles the predicates;
// rate_unification_plan.md). The world is the board, its reactions and the
// world timers; terminals connect to it, each with a cursor, meters, a
// keyboard, a memory of what it has seen and its own timers. Like the
// painting tools, the layer edits the board between simulation slices and
// never enters the kernel: reactions see a terminal only through the key and
// idle indicators of the cell under its cursor (per-site masks), and reach
// it only through their effects (gain/2 to the terminal at A, all_gain/2,
// swap carrying a cursor, remove/1 removing one), which the kernel records
// and this layer collects after each slice. Scripts (begin/0, happen/3,
// paint/3) are Prolog run by `play` (lib/rd_play.pl on the WebAssembly build
// of SWI-Prolog, through viewer/compiler/rdc_core.js), or compiled for the
// game's own interpreter (rd_vm.mjs). No DOM: the viewer feeds it key events
// and draws it.
import { Keyed } from './rd_keyed.mjs';
import { latestMask } from './rd_runtime.mjs';
import { detLog, detExp, detNormal } from './rd_detmath.mjs';
import { prepareCases, matches } from './rd_tools.mjs';
import { runScript, queryScript, vmTypeTable, termText, termJSON, termFromJSON, sameEffects, Unsupported } from './rd_vm.mjs';
// A script's budget, in the interpreter's steps (Prolog's inference limits
// match, lib/rd_play.pl): begin/0 builds the level (the keys generator takes
// up to 2.1 million), every other script runs while the game plays. At about
// 2.5 million steps a second, a script that never ends stops the game for at
// most 2 seconds (begin/0) or 0.2 seconds.
const SCRIPT_STEPS = { begin: 5000000, other: 500000 };

export const TICKS = 60;              // game ticks per second of real time
// a time in ms as game ticks ("inf": never; a time above 0 is at least a tick)
const msTicks = ms => ms === 'inf' ? Infinity : ms > 0 ? Math.max(1, Math.round(ms * TICKS / 1000)) : 0;
// A function of the game time from its expression (lib/rd_game.pl,
// time_fn_json): a number, "t", ["periodic", P, [[X, V], ...]] (values at
// fractions of the period, linear between them and from the last back to
// the first a period later), or [Op | Args].
export function timeFn(e) {
  if (typeof e === 'number') return () => e;
  if (e === 't') return t => t;
  const [op, ...as] = e;
  if (op === 'periodic') {
    const [P, ks] = as, xs = ks.map(([x]) => x * P), vs = ks.map(([, v]) => v), n = ks.length;
    return t => {
      const x = t - P * Math.floor(t / P);
      let k = n - 1; while (k >= 0 && xs[k] > x) k--;
      const [xa, va] = k < 0 ? [xs[n - 1] - P, vs[n - 1]] : [xs[k], vs[k]];
      const [xb, vb] = k + 1 < n ? [xs[k + 1], vs[k + 1]] : [xs[0] + P, vs[0]];
      return va + (vb - va) * (x - xa) / (xb - xa);
    };
  }
  if (op === '**') { const f = timeFn(as[0]), k = as[1]; return t => f(t) ** k; }
  const [f, h] = as.map(timeFn);
  switch (op) {
    case '+': return t => f(t) + h(t);
    case '-': return t => f(t) - h(t);
    case '*': return t => f(t) * h(t);
    case '/': return t => f(t) / h(t);
    case 'min': return t => Math.min(f(t), h(t));
    case 'max': return t => Math.max(f(t), h(t));
    case 'neg': return t => -f(t);
    case 'abs': return t => Math.abs(f(t));
    case 'sqrt': return t => Math.sqrt(f(t));
    case 'sin': return t => Math.sin(f(t));
    case 'cos': return t => Math.cos(f(t));
    case 'exp': return t => Math.exp(f(t));
    case 'acos': return t => Math.acos(f(t));
  }
  throw new Error(`timeFn: unknown operator ${op}`);
}

export { Keyed };
// run a generator to its end, returning its value
const drain = g => { for (;;) { const r = g.next(); if (r.done) return r.value; } };
export class Game {
  constructor(sim, meta, box, play = null) {
    const g = meta.game;
    this.sim = sim; this.meta = meta; this.box = box; this.g = g; this.play = play;
    this.dt = 1 / TICKS;                          // simulated time per tick: a rate of 1 is once a second
    // time-boxed ticks (tickWithin): the tick under way, the current
    // deadline, and real seconds per simulated second as last measured
    this.pendingTick = null; this.deadline = Infinity; this.realPerSim = 1;
    this.hex = (meta.world.shear || 0) === 2;     // hex worlds: axial coordinates, sheared wrap
    // display by the state under a cursor: view radius, sight radius, memory
    this.viewBy = new Keyed(g.views);
    this.sightBy = new Keyed(g.sights);
    this.rememberBy = new Keyed(g.remember);
    // light/3,4: [radius, color, flicker, brightness] by state (flicker
    // [A, T] or null; the brightness, a function of the game time, only
    // when it follows one); ambient_light/1 (0.3 with lights, unless
    // given), a number or, with ambient_fn, a function of the game time
    this.lightBy = new Keyed(g.lights);
    this.ambient0 = g.ambient_light ?? (this.lightBy.size ? 0.3 : 1);
    this.ambientFn = g.ambient_fn !== undefined ? timeFn(g.ambient_fn) : null;
    // transmits/2: the share of light a state's cell passes (1 where no
    // clause matches); without it transparent/1 passes all or nothing
    this.transmitBy = g.transmits ? new Keyed(g.transmits) : null;
    this.memo = { light: new Map(), trans: new Map(), stencils: new Map(), rays: new Map(), fns: new Map(), rgb: new Map(), mask: null, acc: null };
    this.lightRadius = Math.max(0, ...[...this.lightBy.values()].map(v => Math.ceil(v[0])));
    // describe/2, describe/3 and called/2 (lib/rd_game.pl, describe_json)
    this.descr = g.describe ? { templates: g.describe.templates, table: new Keyed(g.describe.table),
                                viewers: g.describe.viewers ? new Keyed(g.describe.viewers) : null } : null;
    this.called = new Map(g.called || []);
    // tool_for/2: state -> the painting tools a terminal on it may use (null: all)
    this.toolsBy = g.tools_by_state ? new Keyed(g.tools_by_state) : null;
    this.transparent = g.transparent && prepareCases(g.transparent);
    this.responsive = new Keyed(g.responsive);
    this.mayBe = new Keyed(g.may_be_unresponsive);
    // key and idle indicators in rates: per key, its code, mask bits and
    // latch time in ticks (meta.indicators.info, in the kernel's key order)
    this.ind = meta.indicators && meta.indicators.info
      ? meta.indicators.info.map((x, j) => ({ key: x.key, code: x.code, held: 1 << (j + 1), latch: 1 << (j + 16), ticks: Math.max(1, Math.round(x.latch_ms * TICKS / 1000)),
                                               delay: msTicks(x.delay_ms ?? 0), repeat: msTicks(x.repeat_ms ?? 0) }))
      : [];
    this.slots = meta.cursors ? meta.cursors.slots : 32;
    // key/2 under the latest-held-key semantics (meta.indicators.mode
    // "latest"): a cursor's key state is its latest active key (maskOf)
    this.latest = !!(meta.indicators && meta.indicators.mode === 'latest');
    this.vmStates = vmTypeTable(g.vm_type);             // (the interpreter reads cells as terms)
    this.meterSpecs = g.meters.map(m => ({ ...m, cases: m.cases && prepareCases(m.cases) }));
    // happen/3 clauses with the same owner share one clock (the first
    // clause's shape, mean one over their total rate); owners in clause
    // order, world owners once, terminal owners once per terminal
    this.owners = [];
    g.triggers.forEach((t, k) => {
      let o = this.owners.find(o => o.owner === t.owner && o.kind === t.kind);
      if (!o) this.owners.push(o = { owner: t.owner, kind: t.kind, shape: t.shape === 'inf' ? Infinity : t.shape, total: 0, clauses: [] });
      o.total += t.rate; o.clauses.push({ k, rate: t.rate });
    });
  }

  // world_size/2: the board is square, the larger of its sides. Configure
  // the simulation with this size (null: the viewer's choice).
  levelSize() {
    if (!this.g.size) return null;
    const N = Math.max(3, ...this.g.size), S = this.meta.world.shear || 1;
    return S > 1 ? Math.ceil(N / S) * S : N;
  }

  // Start the world: with world_size/2 the board starts blank (the first
  // state), then begin/0 runs, each clause on the board the last one left.
  // No terminals: join/2 connects them.
  start() {
    const sim = this.sim, grid = sim.grid();
    this.k = 0; this.t0 = sim.time(); this.over = null; this.log = []; this.script = null;
    this.messages = [];               // say/1 and pause/1, waiting to be acknowledged
    this.rng = splitmix(this.seed ?? 1);
    // random_between/3 and random_member/2 in scripts draw from their own
    // seeded generator, in Prolog and in the interpreter alike
    this.scriptRng = splitmix(((this.seed ?? 1) ^ 0x5bd1e995) >>> 0);
    this.queue = [];
    this.terminals = []; this.byId = new Map(); this.nextId = 0;
    this.worldMem = new Map();        // store/2 in world scripts: key -> the value's text
    this.restartPending = false;
    this.sprays = [];                 // spray/6 in progress
    this.global = new Map();          // count and supply meters, the same for every terminal
    if (this.play) this.play.seed(this.seed ?? 1);
    this.build(true);
  }
  // The board from begin/0: blank (with world_size/2), then each clause on
  // the board the last one left; world timers from now. begin/0 runs in the
  // interpreter or in Prolog, its effects recorded (beginScript: {clauses:
  // one list of effects per clause, rng: the script generator's state
  // after}); a game with neither replays a script recorded elsewhere, which
  // builds the same board (agent training's rollout workers). begin/0 may
  // read the world's memory (recall/2), which restart keeps.
  build(first) {
    const sim = this.sim, grid = sim.grid();
    if (this.g.size) { grid.fill(BigInt(this.g.blank)); for (let i = 0; i < grid.length; i++) sim.touch(i); }
    this.updateMeters();
    this.building = true;
    const nb = this.g.begin_count ?? 0, runnable = this.play || (this.g.begin_vm && this.g.begin_vm.every(Boolean));
    if (runnable && !(first && !this.play && this.beginScript)) {
      const clauses = [];
      for (let i = 0; i < nb; i++) {
        const es = this.run('begin', i, null);
        clauses.push(es); this.applyEffects(es, null); this.updateMeters();
      }
      if (first) this.beginScript = { clauses, rng: this.scriptRng.get() };
    } else if (this.beginScript) {
      for (const es of this.beginScript.clauses) { this.applyEffects(es, null); this.updateMeters(); }
      this.scriptRng.set(this.beginScript.rng);
    }
    this.building = false;
    for (const o of this.owners) if (o.kind === 'world') o.next = sim.time() + this.wait(o);
  }
  // restart (a world script): the world rebuilt by begin/0 (which may read
  // the world's memory, so a curriculum can make it harder or easier), and
  // every terminal still in play respawned as if the game had just begun:
  // its character at the first free spawn cell, its stock meters at their
  // initial values, its timers from now. Memories (the world's and each
  // terminal's) are kept.
  restartWorld() {
    for (const t of this.terminals) { if (t.site >= 0) { this.clearMask(t); this.sim.clearCursor(t.id); } t.site = -1; }
    this.sprays = []; this.messages = [];
    this.build(false);
    for (const t of this.terminals) {
      if (t.over) continue;
      t.removed = false; t.latched.clear();
      for (const m of this.meterSpecs) if (m.kind === 'stock') t.meters.set(m.name, m.initial);
      this.spawnAtStart(t);
      for (const c of t.timers) c.next = this.sim.time() + this.wait(c.o);
    }
  }

  // ---------------------------------------------------------------- terminals
  // Connect a terminal playing a character (character/2), driven by `kind`
  // (person, agent, ...): it spawns at the next tick, at the first of the
  // character's spawn cells holding no cursor, the cursor placed and the
  // character's state written as one act. Returns its id (the order of
  // joining); a terminal that finds no free spawn cell is a spectator.
  join(character, kind = 'person') {
    const id = this.nextId++;
    this.queue.push(['join', id, character, kind]);
    return id;
  }
  // A character with no terminal: its state written at the first of its
  // spawn cells holding no cursor, at the next tick, where it acts by its
  // idle rates (an agent's opponent while another role trains).
  spawnUncontrolled(character) { this.queue.push(['npc', character]); }
  // Disconnect a terminal: its cursor leaves the board (the cell stays).
  leave(id) { this.queue.push(['leave', id]); }
  // The terminals on the board, as {id, site}.
  get cursors() { return this.terminals.filter(t => t.site >= 0).map(t => ({ id: t.id, site: t.site })); }
  terminal(id) { return this.byId.get(id); }

  doJoin(id, character, kind) {
    const ch = this.g.characters.find(c => c.name === character);
    const t = { id, character, kind, site: -1, removed: false, over: null, meters: new Map(), down: new Set(), downAt: new Map(), repeats: new Map(), latched: new Map(), seen: new Map(), timers: [],
                seq: 0, downSeq: new Map(), latchW: new Map(),   // (the order keys became active in: maskOf)
                mem: new Map() };           // store/2 in its scripts: key -> the value's text
    for (const m of this.meterSpecs) if (m.kind === 'stock') t.meters.set(m.name, m.initial);
    this.terminals.push(t); this.byId.set(id, t);
    if (id >= this.slots) { t.over = { message: 'no terminal slot' }; return; }
    this.spawnAtStart(t);
    for (const o of this.owners) if (o.kind === 'terminal') t.timers.push({ o, next: this.sim.time() + this.wait(o) });
  }
  // Spawning: respawn/4 at the first of the character's spawn cells (spawn/3)
  // holding no cursor, with the character's state (one code path: the
  // cursor placed and the state written as one act)
  spawnAtStart(t) {
    const ch = this.g.characters.find(c => c.name === t.character);
    if (ch) for (const [x, y] of this.spawnCells(ch)) {
      if (this.sim.cursorAtSite(this.siteAt(x, y)) >= 0) continue;
      this.applyEffects([['respawn', t.id, x, y, ch.state]], t.id);
      break;
    }
  }
  // a character's spawn cells, in order of preference: fixed when compiled,
  // or found now by its spawn/3 clauses (which read the game, as a world
  // script: recall/2 reads the world's memory; in Prolog)
  spawnCells(ch) {
    if (!ch.dynamic) return ch.spawns;
    try { return this.spawnQuery(ch); }
    catch (e) { if (e && e.disagreement) throw e; this.noteScriptError(`spawn/3 for ${ch.name}`, e); return []; }
  }
  spawnQuery(ch) {
    const g = this.sim.grid(), W = this.sim.w;
    this.curSelf = null;
    const viaProlog = () => { if (!this.play) return []; this.bindBoard(g, W); return this.play.spawns(ch.name, -1); };
    if (!ch.spawn_vm) return viaProlog();
    const r0 = this.scriptRng.get();
    let cells;
    try { cells = queryScript(ch.spawn_vm, { ...this.vmEnv(g, W, null), maxSteps: SCRIPT_STEPS.other }).map(([x, y]) => [x, y]).filter(([x, y]) => Number.isInteger(x) && Number.isInteger(y)); }
    catch (e) { if (!(e instanceof Unsupported)) throw e; this.scriptRng.set(r0); return viaProlog(); }
    cells = cells.filter((p, i) => cells.findIndex(q => q[0] === p[0] && q[1] === p[1]) === i);
    if (this.checkFast && this.play) {
      const r1 = this.scriptRng.get(); this.scriptRng.set(r0);
      const slow = viaProlog();
      if (JSON.stringify(slow) !== JSON.stringify(cells)) throw Object.assign(new Error(`spawn cells disagree: ${JSON.stringify(cells)} against ${JSON.stringify(slow)}`), { disagreement: true });
      if (this.scriptRng.get() !== r1) throw Object.assign(new Error('spawn: different random numbers'), { disagreement: true });
    }
    return cells;
  }
  doLeave(id) {
    const t = this.byId.get(id); if (!t) return;
    if (t.site >= 0) { this.clearMask(t); this.sim.clearCursor(id); }
    t.site = -1; t.over = t.over || { message: 'left' };
  }
  // A terminal's cursor is gone (death: for good, unless its own scripts
  // respawn it).
  kill(t) {
    if (t.site >= 0) this.clearMask(t);
    this.sim.clearCursor(t.id); t.site = -1; t.removed = true;
  }

  // ---------------------------------------------------------------- scripts
  // A script's run, with the board, cursors and meters as they are now: its
  // program for the game's interpreter (rd_pattern, runtime/rd_vm.mjs) when
  // it has one, else Prolog; a run the interpreter cannot finish (Unsupported)
  // goes to Prolog. self is the terminal (null in begin/0 and world
  // timers). checkFast: run both and insist they agree, effects and the
  // random numbers drawn (tests).
  run(kind, i, self) {
    const prog = kind === 'happen' ? this.g.triggers[i].fast : kind === 'begin' ? (this.g.begin_vm || [])[i] : null;
    return this.runWith(prog, this.play ? () => this.play.run(kind, i, self ?? -1) : null, null, self,
                        `${kind === 'begin' ? 'begin/0' : 'happen/3'} clause ${i + 1}`, kind === 'begin' ? SCRIPT_STEPS.begin : SCRIPT_STEPS.other);
  }
  // No script can stop the game: a run that errors, runs past its budget
  // (an inference limit in Prolog, a step limit in the interpreter) or cannot
  // run at all fails, with no effects, and is recorded (scriptErrors, shown
  // by the viewer). In check mode a disagreement between the two still
  // throws (tests).
  runWith(prog, prolog, regs, self = null, what = 'a script', maxSteps = SCRIPT_STEPS.other) {
    try { return this.runChecked(prog, prolog, regs, self, maxSteps); }
    catch (e) { if (e && e.disagreement) throw e; this.noteScriptError(what, e); return []; }
  }
  noteScriptError(what, e) {
    const message = String(e && e.message || e).split('\n')[0].slice(0, 300);
    this.scriptErrors = this.scriptErrors || [];
    this.scriptErrors.push({ tick: this.k, what, message }); this.scriptErrorCount = (this.scriptErrorCount || 0) + 1;
    if (this.scriptErrors.length > 20) this.scriptErrors.shift();
  }
  runChecked(prog, prolog, regs, self, maxSteps) {
    const g = this.sim.grid(), W = this.sim.w;
    this.curSelf = self;                // (whose memory recall/2 reads)
    const viaProlog = why => { if (!prolog) throw new Error(`the script needs Prolog${why ? ` (${why})` : ''}, and this game has none`); this.bindBoard(g, W); return prolog(); };
    if (!prog) return viaProlog();
    const r0 = this.scriptRng.get();
    let fast;
    try { fast = runScript(prog, { ...this.vmEnv(g, W, self), maxSteps }, regs || []); }
    catch (e) { if (!(e instanceof Unsupported)) throw e; this.scriptRng.set(r0); this.vmFallbacks = (this.vmFallbacks || 0) + 1; return viaProlog(e.message); }
    if (this.checkFast && prolog) {
      const r1 = this.scriptRng.get();
      this.scriptRng.set(r0);
      const slow = viaProlog();
      if (!sameEffects(fast, slow)) throw Object.assign(new Error(`the interpreter disagrees with Prolog: ${JSON.stringify(fast)} against ${JSON.stringify(slow)}`), { disagreement: true });
      if (this.scriptRng.get() !== r1) throw Object.assign(new Error('the interpreter drew different random numbers from Prolog'), { disagreement: true });
      this.fastChecks = (this.fastChecks || 0) + 1;
    }
    return fast;
  }
  // what the interpreter reads the game through
  vmEnv(g, W, self) {
    const st = this.vmStates;
    return {
      self, W, H: this.sim.h,
      cell: (x, y) => g[this.siteAt(x, y)],
      codeTerm: c => st ? st.codeTerm(c) : null, termCode: t => st ? st.termCode(t) : null, matcher: st ? st.matcher : null,
      locate: id => this.locate(id),
      removed: id => { const t = this.byId.get(id); return !!(t && t.removed); },
      cursorAt: (x, y) => this.sim.cursorAtSite(this.siteAt(x, y)),
      meter: (id, m) => this.meterOf(id, m),
      terminals: () => this.terminals.map(t => t.id),
      recall: key => { const m = this.memOf(self); return m ? m.get(key) : undefined; },
      random: (lo, hi) => this.randomBetween(lo, hi),
      route: (x0, y0, x1, y1, free, steps) => this.route(x0, y0, x1, y1, free, steps),
      count: set => this.countOf(set),
    };
  }
  meterOf(id, m) {
    if (this.global.has(m)) return this.global.get(m);
    const t = this.byId.get(id);
    return t && t.meters.has(m) ? t.meters.get(m) : undefined;
  }
  locate(id) {
    const t = this.byId.get(id), W = this.sim.w;
    if (!t) return null;
    const s = t.site >= 0 ? t.site : t.last;
    return s === undefined ? null : [s % W, Math.floor(s / W)];
  }
  countOf(set) { const g = this.sim.grid(); let n = 0; for (let i = 0; i < g.length; i++) if (set.has(g[i])) n++; return n; }
  bindBoard(g, W) {
    globalThis.rdCell = (x, y) => String(g[this.siteAt(x, y)]);
    globalThis.rdSites = c => { const v = BigInt(c), out = []; for (let i = 0; i < g.length; i++) if (g[i] === v) out.push([i % W, Math.floor(i / W)]); return out; };
    globalThis.rdCells = () => Array.from(g, (v, i) => [i % W, Math.floor(i / W), String(v)]);
    globalThis.rdLocate = id => this.locate(id) || [];
    globalThis.rdRemoved = id => { const t = this.byId.get(id); return !!(t && t.removed); };
    globalThis.rdCursorAt = (x, y) => this.sim.cursorAtSite(this.siteAt(x, y));
    const num = v => JSON.stringify(Number.isInteger(v) ? { n: v } : { f: v });   // (numbers cross the bridge as JSON terms)
    globalThis.rdMeasure = (id, m) => { const v = this.meterOf(id, m); return v === undefined ? 'none' : num(v); };
    globalThis.rdRecall = key => { const m = this.memOf(this.curSelf); return (m && m.get(key)) ?? ''; };
    globalThis.rdTerminals = () => this.terminals.map(t => t.id);
    globalThis.rdRandom = (l, h) => num(this.randomBetween(Number(l), Number(h)));
    globalThis.rdRoute = (x0, y0, x1, y1, codes, steps) => this.route(x0, y0, x1, y1, new Set(codes.map(BigInt)), Array.isArray(steps) ? steps : null) ?? 'none';
    globalThis.rdCheckNative = () => !!this.checkFast;
    globalThis.rdSize = () => [this.sim.w, this.sim.h];
    globalThis.rdCount = cs => this.countOf(new Set(cs.map(BigInt)));
    globalThis.rdCountPattern = text => this.countOf(this.vmStates.matchText(String(text)));
  }
  // A script's effects, in order, all or none: none if a stock meter would
  // go below its minimum, or a cursor would be placed on another's cell.
  // `self`: the running terminal (null: the world). True if they applied.
  applyEffects(es, self) {
    const spend = new Map();
    for (const e of es) if (e[0] === 'gain') { const k = e[1] + '|' + e[2]; spend.set(k, [e[1], e[2], (spend.get(k)?.[2] || 0) + e[3]]); }
    for (const [, [id, m, n]] of spend) if (n < 0 && !this.affords(this.byId.get(id), m, -n)) return false;
    for (const e of es) if (e[0] === 'place' || e[0] === 'respawn') { const o = this.sim.cursorAtSite(this.siteAt(e[2], e[3])); if (o >= 0 && o !== e[1]) return false; }
    const g = this.sim.grid();
    for (const e of es) switch (e[0]) {
      case 'write': { const i = this.siteAt(e[1], e[2]); g[i] = BigInt(e[3]); this.sim.touch(i); break; }
      case 'place': {
        const t = this.byId.get(e[1]); if (!t || t.removed) break;
        const i = this.siteAt(e[2], e[3]);
        if (t.site >= 0) this.clearMask(t);
        this.sim.placeCursor(t.id, i); t.site = i; break;
      }
      case 'remove_cursor': { const t = this.byId.get(e[1]); if (t) this.kill(t); break; }
      case 'respawn': {                 // the cursor placed and the state written, as one act
        const t = this.byId.get(e[1]); if (!t || t.over) break;
        const i = this.siteAt(e[2], e[3]);
        if (t.site >= 0) this.clearMask(t);
        this.sim.placeCursor(t.id, i); g[i] = BigInt(e[4]); this.sim.touch(i);
        t.site = i; t.removed = false; break;
      }
      case 'press': case 'release': {   // the terminal's own keys (a tool driving its keyboard)
        const t = this.byId.get(e[1]), ik = this.ind.find(x => x.key === e[2]); if (!t || !ik) break;
        if (e[0] === 'release') t.down.delete(ik.code);
        else if (!t.down.has(ik.code)) { t.down.add(ik.code); t.downAt.set(ik.code, this.k); t.repeats.set(ik.code, 0); this.latchKey(t, ik.code, this.k + ik.ticks); }
        break;
      }
      case 'store': { const m = this.memOf(self); if (m) m.set(e[1], JSON.stringify(e[2])); break; }
      case 'restart': if (!this.building) this.restartPending = true; break;
      case 'spray': {                   // the built-in tool for a state, along a line over a time
        const [, c, x1, y1, x2, y2, secs] = e;
        this.sprays.push({ code: BigInt(c), x1, y1, x2, y2, k0: this.k, ticks: Math.max(1, Math.round(secs * TICKS)) });
        break;
      }
      case 'gain': this.add(this.byId.get(e[1]), e[2], e[3]); break;
      case 'all_gain': for (const t of this.terminals) this.add(t, e[1], e[2]); break;
      case 'say': this.messages.push({ text: e[1], pause: false, to: self }); break;
      case 'pause': this.messages.push({ text: e[1], pause: true, to: self }); break;
      case 'finish': {
        const t = self === null ? null : this.byId.get(self);
        if (t) t.over = { message: e[1] }; else this.over = { message: e[1] };
        break;
      }
    }
    return true;
  }
  // spray/6: each spray in progress, at its point on the line this tick,
  // places Poisson(rate / TICKS) of its state uniformly in the disc of
  // radius R + 1/2 (the tool's rate and radius, its overwrites/2 and
  // supply/3), drawing from the game's generator, so that it replays. A state
  // with no painting tool (no box, or not in the palette) sprays nothing.
  spraying(k) {
    this.sprays = this.sprays.filter(sp => {
      const p = this.box && this.box.particles.find(q => q.code === sp.code);
      if (p) {
        const f = Math.min(1, (k - sp.k0 + 0.5) / sp.ticks), x = sp.x1 + (sp.x2 - sp.x1) * f, y = sp.y1 + (sp.y2 - sp.y1) * f;
        const R = (p.radius ? p.radius.value : 3) + 0.5, lam = (p.rate ? p.rate.value : 100) / TICKS;
        for (let t = -detLog(1 - this.rng()) / lam; t < 1; t += -detLog(1 - this.rng()) / lam) {
          let dx, dy;
          do { dx = (2 * this.rng() - 1) * R; dy = (2 * this.rng() - 1) * R; } while (dx * dx + dy * dy > R * R);
          this.box.place(this.sim, this.siteAt(Math.round(x + dx), Math.round(y + dy)), p);
        }
      }
      return k - sp.k0 + 1 < sp.ticks;
    });
  }

  // The message a terminal must acknowledge (say/1, pause/1), if any
  // (without an id: the first message for anyone).
  modalFor(id) { return this.messages.find(m => m.to === null || m.to === undefined || m.to === id) || null; }
  get modal() { return this.messages && this.messages.length ? this.messages[0] : null; }
  get paused() { return this.messages.some(m => m.pause); }
  ack(id = null) { if (!this.queue.some(e => e[0] === 'ok')) this.queue.push(['ok', id]); }

  // The wait to an owner's next ring: gamma, shape `shape`, mean 1/total
  // (shape inf: exactly the mean; 1: exponential).
  wait(o) {
    const mean = 1 / o.total;
    if (o.shape === Infinity) return mean;
    return gamma(this.rng, o.shape) * mean / o.shape;
  }
  // The clocks: world owners, then each terminal's, in the order the
  // terminals joined (ties ring in that order).
  clocks() {
    const out = [];
    for (const o of this.owners) if (o.kind === 'world') out.push({ o, c: o, self: null });
    for (const t of this.terminals) if (!t.over) for (const c of t.timers) out.push({ o: c.o, c, self: t.id });
    return out;
  }
  // Run the simulation to time T, stopping at each ring on the way, where
  // the owner's clauses run (one chosen by rate). (A generator: it yields
  // when a time-boxed tick runs out of real time, tickWithin.)
  advanceTo(T) { drain(this.advanceSteps(T)); }
  *advanceSteps(T) {
    for (;;) {
      if (this.over || this.paused) return;
      const cl = this.clocks();
      let t = Infinity;
      for (const x of cl) if (x.c.next < t) t = x.c.next;
      if (t > T) { yield* this.sliceSteps(T); return; }
      yield* this.sliceSteps(t);
      for (const { o, c, self } of cl) {
        if (c.next !== t || this.over || this.paused) continue;
        const term = self === null ? null : this.byId.get(self);
        c.next = t + this.wait(o);
        if (term && term.over) continue;
        let u = this.rng() * o.total, pick = o.clauses[o.clauses.length - 1];
        for (const q of o.clauses) { u -= q.rate; if (u < 0) { pick = q; break; } }
        this.updateMeters();
        this.applyEffects(this.run('happen', pick.k, self), self);
        if (this.restartPending) { this.restartPending = false; this.restartWorld(); break; }   // (the clocks are new)
      }
    }
  }
  // route/6 natively (lib/rd_route.pl is the definition): the directions of
  // a shortest path from (x0, y0) to (x1, y1) over cells whose code is in
  // `free` (the ends exempt), each step to a neighbour one closer to the
  // goal and nearest the straight line from the start, ties by direction
  // index; [] if the ends coincide, null if no path. steps (route/7): the
  // directions it may step in (null: all)
  route(x0, y0, x1, y1, free, steps = null) {
    const W = this.sim.w, H = this.sim.h, g = this.sim.grid();
    const offs = this.meta.world.neighbours.map((o, i) => !steps || steps.includes(i) ? o : null);
    const wrap = (x, y) => [((x % W) + W) % W, ((y % H) + H) % H];
    const [sx, sy] = wrap(x0, y0), [gx, gy] = wrap(x1, y1), s = sy * W + sx, goal = gy * W + gx;
    if (s === goal) return [];
    const dist = new Int32Array(W * H).fill(-1); dist[goal] = 0;
    let layer = [goal];
    for (let k = 1; layer.length; k++) {
      const next = [];
      for (const c of layer) for (const o of offs) {
        if (!o) continue;
        const [dx, dy] = o, [nx, ny] = wrap(c % W + dx, Math.floor(c / W) + dy), n = ny * W + nx;
        if (dist[n] < 0 && (n === s || free.has(g[n]))) { dist[n] = k; next.push(n); }
      }
      layer = next;
    }
    if (dist[s] < 0) return null;
    const lx = x1 - x0, ly = y1 - y0, out = [];
    for (let c = s; c !== goal;) {
      const x = c % W, y = Math.floor(c / W); let best = null;
      offs.forEach((o, i) => {
        if (!o) return;
        const [dx, dy] = o, [nx, ny] = wrap(x + dx, y + dy), n = ny * W + nx;
        if (dist[n] !== dist[c] - 1) return;
        const e = Math.abs(lx * (y + dy - y0) - ly * (x + dx - x0));
        if (!best || e < best[0]) best = [e, i, n];
      });
      out.push(best[1]); c = best[2];
    }
    return out;
  }
  // tool_for/2: the tools a terminal may use now, by the state under its
  // cursor (none without a cursor); with no tool_for/2, every tool. Painting
  // with no terminal (editing) may use any tool.
  toolsOf(id) {
    if (!this.toolsBy) return this.g.paint_tools;
    const s = this.stateUnder(id);
    return s === null ? [] : this.toolsBy.get(s) || [];
  }
  toolAllowed(id, tool) { return id === null || !this.toolsBy || this.toolsOf(id).includes(tool); }
  // random_between(L, H, X) in a script: from the script generator
  randomBetween(l, h) { return l + Math.floor(this.scriptRng() * (h - l + 1)); }
  // set a number or an atom (a string) in a memory (tests, tools): stored as a JSON term
  memSet(m, key, v) { m.set(key, JSON.stringify(typeof v === 'string' ? { a: v } : Number.isInteger(v) ? { n: v } : { f: v })); }
  // a value in a memory as text (writeq's form), or undefined
  memText(m, key) { const s = m.get(key); return s === undefined ? undefined : termText(JSON.parse(s)); }
  // a number in a memory (a JSON term), or undefined
  memNumber(m, key) { try { const v = JSON.parse(m.get(key)); return v.n ?? v.f; } catch { return undefined; } }
  // the memory of a script: its terminal's, or (null) the world's
  memOf(self) { if (self === null || self === undefined) return this.worldMem; const t = this.byId.get(self); return t ? t.mem : null; }
  // One slice: each cursor's mask goes to its cell (the cursor's presence,
  // its terminal's held keys and live latches); the kernel runs, moving
  // cursors and masks by swap and removing cursors by remove/1; then each
  // terminal's cursor is read back (-2: removed, which is death), a latch the
  // kernel released (the cell processed a key: all are released) is gone,
  // the masks are cleared, and what reactions paid each terminal is added.
  // (Latest-held keys: a mask stays at its cursor's site between slices,
  // where only a change of its key value matters to the kernel, which
  // reschedules the cell then: Simulation.setIndicators. The layer clears
  // the mask of a cursor it moves or removes, and the kernel that of a
  // cursor a reaction removes; latches the kernel released clear bit 31.)
  runSlice(T) { drain(this.sliceSteps(T)); }
  *sliceSteps(T) {
    const on = this.terminals.filter(t => t.site >= 0);
    if (this.sim.kappaPtr) for (const t of on) this.sim.setIndicators(t.site, this.maskOf(t));
    yield* this.runSteps(T);
    let lost = false;
    for (const t of on) {
      const s = this.sim.cursorSite(t.id);
      if (s === -2) { t.last = t.site; t.site = -1; t.removed = true; lost = true; continue; }
      if (s >= 0) t.site = s;
      if (this.sim.kappaPtr) {
        const m = this.sim.indicators(t.site);
        if (this.latest) { if (t.latched.size && !(m & 0x80000000)) t.latched.clear(); continue; }
        if (t.latched.size && !(m & 0xFFFF0000)) t.latched.clear();
        this.sim.setIndicators(t.site, 0);
      }
    }
    if (lost && this.sim.kappaPtr && !this.latest) new Uint32Array(this.sim.x.memory.buffer, this.sim.kappaPtr, this.sim.w * this.sim.h).fill(0);
    for (const t of this.terminals) if (t.id < this.slots) for (const [m, n] of Object.entries(this.sim.takeTerminalGains(t.id))) this.add(t, m, n);
    const all = Object.entries(this.sim.takeGains());
    if (all.length) for (const t of this.terminals) for (const [m, n] of all) this.add(t, m, n);
    // remove_cursor_if_unresponsive: a cursor on a state that reads no key
    // (and is not may_be_unresponsive/1) is removed
    if (this.g.remove_unresponsive) {
      const g = this.sim.grid();
      for (const t of this.terminals) if (t.site >= 0 && !this.responsive.has(g[t.site]) && !this.mayBe.has(g[t.site])) { t.last = t.site; this.kill(t); }
    }
    for (const t of this.terminals) if (t.site >= 0) t.last = t.site;
  }
  // The kernel's run to T. In a time-boxed tick (this.deadline, a
  // performance.now() time) on a module that stops exactly at a time (event
  // kernels, switching modules), the run goes in pieces sized from the
  // measured real time per unit of simulated time, and yields once the
  // deadline has passed; the pieces end exactly where they say, so the
  // trajectory is the one runUntil(T) gives. Anything else runs at once.
  *runSteps(T) {
    const sim = this.sim;
    if (!(this.deadline < Infinity) || !sim.x.set_stop || !(sim.clocked || sim.switching)) { sim.runUntil(T); return; }
    // (each piece is sized to the real time left, at least 1 ms of it, so a
    // call always gets somewhere)
    while (sim.time() < T) {
      const w0 = performance.now(), left = Math.max(1, this.deadline - w0), t = sim.time();
      const stop = Math.min(T, t + left / 1000 / this.realPerSim);
      sim.runUntil(stop > t ? stop : T);
      const w1 = performance.now(), dw = (w1 - w0) / 1000, ds = sim.time() - t;
      if (ds > 0 && Number.isFinite(ds) && dw > 0) this.realPerSim = 0.5 * this.realPerSim + 0.5 * dw / ds;
      if (w1 >= this.deadline && sim.time() < T) yield;
    }
  }
  // A time-boxed tick: runs the current tick (begun now, or by an earlier
  // call) until it ends or deadline (a performance.now() time) passes. True
  // once the tick is over; false if it goes on at the next call. Keys,
  // paint and joins that arrive meanwhile wait for the next tick, as they
  // do between ticks, so where the deadlines fall changes nothing.
  tickWithin(deadline) {
    if (!this.pendingTick) this.pendingTick = this.tickSteps();
    this.deadline = deadline;
    try { if (!this.pendingTick.next().done) return false; }
    finally { this.deadline = Infinity; }
    this.pendingTick = null;
    return true;
  }
  // a terminal's indicator mask: bit 0 (a cursor is here), its held keys
  // (bit k + 1) and latched taps (bit k + 16, until processed or expired).
  // A key with a repeat (key_repeat/3) is not active while held: it latches
  // on the press, again once held for its delay, then every repeat; a repeat
  // of 0 makes it active from the delay on (0, 0: active while held)
  //
  // Latest-held keys (this.latest): the same keys are active, and the
  // cursor's key state is the one of them that became active last (pressed,
  // active after its delay, or latched again by a repeat), L; releasing it
  // makes the one before it latest again, so the active keys act as a stack.
  // A tap stays on the stack until processed or expired, as its latch does.
  // The mask holds L (bit k + 1) and, with latches pending (bit 31), the
  // latest held key, which is latest once the kernel releases the latches
  // (bit k + 16): latestMask in rd_runtime.mjs.
  maskOf(t) {
    if (this.latest) return this.maskLatest(t);
    let m = 1;
    for (const x of this.ind) {
      if (t.down.has(x.code)) {
        const held = this.k - (t.downAt.get(x.code) ?? this.k);
        if (x.repeat === 0) { if (held >= x.delay) m |= x.held; }
        else if (held >= x.delay) {
          const due = 1 + Math.floor((held - x.delay) / x.repeat);
          if (due > (t.repeats.get(x.code) ?? 0)) { t.repeats.set(x.code, due); t.latched.set(x.code, this.k + x.ticks); }
        }
      }
      const until = t.latched.get(x.code);
      if (until !== undefined) { if (until > this.k) m |= x.latch; else t.latched.delete(x.code); }
    }
    return m;
  }
  //
  // A tap lasts while it can act: when the latest key is latest by its
  // latch alone (a tap, or a repeat) and no outcome of the cell's bonds
  // fires faster with it latest than with no key (tapUsable), the latch is
  // dropped now, as if it had expired, and the key before it is latest.
  // So a tap of a key whose rule cannot fire there never takes a held
  // arrow's place, and one that can fire keeps it until the cell processes
  // it or the latch expires, as before.
  maskLatest(t) {
    let L = -1, Lw = -Infinity, H = -1, Hw = -Infinity, Lheld = false;
    this.ind.forEach((x, j) => {
      let w = -Infinity, wh = -Infinity;    // when the key became active: tick * 1e6 + its order
      if (t.down.has(x.code)) {
        const at = t.downAt.get(x.code) ?? this.k, held = this.k - at;
        if (x.repeat === 0) {
          if (held >= x.delay) { w = wh = (at + x.delay) * 1e6 + (t.downSeq.get(x.code) ?? 0); if (w > Hw) { Hw = w; H = j; } }
        } else if (held >= x.delay) {
          const due = 1 + Math.floor((held - x.delay) / x.repeat);
          if (due > (t.repeats.get(x.code) ?? 0)) { t.repeats.set(x.code, due); this.latchKey(t, x.code, this.k + x.ticks); }
        }
      }
      const until = t.latched.get(x.code);
      if (until !== undefined) { if (until > this.k) w = Math.max(w, t.latchW.get(x.code) ?? 0); else t.latched.delete(x.code); }
      if (w > Lw) { Lw = w; L = j; Lheld = w === wh; }
    });
    if (L >= 0 && !Lheld && !this.tapUsable(t, L)) { t.latched.delete(this.ind[L].code); return this.maskLatest(t); }
    return latestMask(L, H, t.latched.size > 0);
  }
  // Whether key j, latest at terminal t's cell by its latch, can act there
  // now: some outcome of the cell's bonds (in any direction, with the board
  // as it stands) has a higher rate with j latest than with no key
  // (Simulation.bondOutcomes, which reads the rates' indicators at the
  // cell). The mask changes only between slices, so the law within a slice
  // is untouched. True where it cannot be told: no cell, an older module
  // without set_site, or site reactions that read keys (their rates are not
  // enumerated).
  tapUsable(t, j) {
    const sim = this.sim;
    if (t.site < 0 || !sim.x.set_site || this.meta.indicators.site_keys) return true;
    const tap = latestMask(j), none = latestMask(-1), deg = this.meta.world.degree;
    for (let d = 0; d < deg; d++) {
      const n = this.neighbour(t.site, d), base = new Map();
      for (const [c, e, r] of sim.bondOutcomes(t.site, n, d, none)) base.set(`${c} ${e}`, (base.get(`${c} ${e}`) || 0) + r);
      const up = new Map();
      for (const [c, e, r] of sim.bondOutcomes(t.site, n, d, tap)) up.set(`${c} ${e}`, (up.get(`${c} ${e}`) || 0) + r);
      for (const [k, r] of up) if (r > (base.get(k) || 0)) return true;
    }
    return false;
  }
  // a key pressed (or latched again by its repeat) at this tick: latched
  // until tick `until`, and the latest key to become active
  latchKey(t, code, until) {
    const s = ++t.seq;
    t.latched.set(code, until); t.latchW.set(code, this.k * 1e6 + s);
    if (!t.downSeq.has(code) || t.repeats.get(code) === 0) t.downSeq.set(code, s);
  }
  clearMask(t) { if (this.sim.kappaPtr && t.site >= 0) this.sim.setIndicators(t.site, 0); }

  keyDown(code, id = 0) { this.queue.push(['down', id, code]); }
  keyUp(code, id = 0) { this.queue.push(['up', id, code]); }
  // A painting-tool placement, applied at the next tick so that it replays.
  paint(i, code) { this.queue.push(['paint', i, String(code)]); }
  // A painting tool written in Prolog (paint/3), used at site i by terminal
  // id (its script: self(T) is the painter, whose meters it may spend), or
  // by no terminal (null).
  paintWith(i, tool, id = null) { this.queue.push(['tool', i, tool, id]); }

  // Replay: a seed and the log of events by tick (joins, keys, paint)
  // reproduce the game, given the same module and the same initial board.
  record() { return { seed: this.seed ?? null, ticks: this.k, events: this.log.map(e => [...e]) }; }
  replay(rec) {
    this.script = new Map();
    for (const [k, ...ev] of rec.events) { if (!this.script.has(k)) this.script.set(k, []); this.script.get(k).push(ev); }
    this.nextId = Math.max(this.nextId, ...rec.events.filter(e => e[1] === 'join').map(e => e[2] + 1));
  }

  // One tick (the rest of a time-boxed one, if one is under way). Returns
  // false once the world is over.
  tick() {
    if (this.pendingTick) { drain(this.pendingTick); this.pendingTick = null; return !this.over; }
    return drain(this.tickSteps());
  }
  *tickSteps() {
    if (this.over) return false;
    const k = this.k;
    // 1. input: joins and departures, keys, paint
    const events = this.script ? (this.script.get(k) || []) : this.queue;
    for (const ev of events) {
      this.log.push([k, ...ev]);
      switch (ev[0]) {
        case 'join': this.doJoin(ev[1], ev[2], ev[3]); break;
        case 'leave': this.doLeave(ev[1]); break;
        case 'npc': {
          const ch = this.g.characters.find(c => c.name === ev[1]);
          const free = ch && this.spawnCells(ch).map(([x, y]) => this.siteAt(x, y)).find(i => this.sim.cursorAtSite(i) < 0);
          if (free !== undefined) { this.sim.grid()[free] = BigInt(ch.state); this.sim.touch(free); }
          break;
        }
        case 'ok': { const j = this.messages.indexOf(ev[1] === null ? this.modal : this.modalFor(ev[1])); if (j >= 0) this.messages.splice(j, 1); break; }
        case 'down': {
          const t = this.byId.get(ev[1]); if (!t || (this.modalFor(t.id))) break;
          if (!t.down.has(ev[2])) {
            t.down.add(ev[2]); t.downAt.set(ev[2], k); t.repeats.set(ev[2], 0);
            const ik = this.ind.find(x => x.code === ev[2]);
            if (ik) this.latchKey(t, ev[2], k + ik.ticks);    // a tap stays latched until processed or expired
            else t.downSeq.set(ev[2], ++t.seq);
          }
          break;
        }
        case 'up': { const t = this.byId.get(ev[1]); if (t) t.down.delete(ev[2]); break; }
        case 'paint': {
          const p = this.box && this.box.particles.find(q => q.code === BigInt(ev[2]));
          // (painting over a character's cell ends it, as a death would: its
          // cursor would otherwise sit on a state no rule of its moves)
          if (p && this.box.place(this.sim, ev[1], p)) {
            const t = this.terminals.find(u => u.site === ev[1] && !u.removed);
            if (t) this.kill(t);
          }
          break;
        }
        case 'tool': {                  // a tool written in Prolog (paint/3)
          if (!this.toolAllowed(ev[3] ?? null, ev[2])) break;
          const W = this.sim.w, x = ev[1] % W, y = Math.floor(ev[1] / W); this.updateMeters();
          const j = this.g.paint_tools.indexOf(ev[2]), prog = j >= 0 && this.g.paint_fast ? this.g.paint_fast[j] : null;
          const self = ev[3] ?? null;
          this.applyEffects(this.runWith(prog, this.play ? () => this.play.paint(ev[2], x, y, self ?? -1) : null, [x, y], self, `paint/3 ${ev[2]}`), self);
          if (this.restartPending) { this.restartPending = false; this.restartWorld(); }
          break;
        }
      }
    }
    this.queue = [];
    this.spraying(k);
    // 2. simulate a tick's span (the timers ring on the way; a pause/1
    // message stops the world)
    const before = this.sim.time();
    if (this.paused) this.t0 += this.dt;   // the world waits for the acknowledgement
    else yield* this.advanceSteps(this.t0 + (k + 1) * this.dt);
    const advanced = Number.isFinite(this.sim.time()) ? this.sim.time() - before : 0;
    if (this.box) this.box.advance(advanced);
    // 3. meters
    this.updateMeters();
    this.k = k + 1;
    return !this.over;
  }

  // ---------------------------------------------------------------- display
  // What a terminal sees, by the state under its cursor: the view radius
  // (null: the whole board), the sight radius (null: everything in view)
  // and whether it remembers what it has seen.
  viewOf(id) { const s = this.stateUnder(id); return s === null ? null : this.viewBy.get(s) ?? null; }
  stateUnder(id) { const t = this.byId.get(id); return t && t.site >= 0 ? this.sim.grid()[t.site] : null; }
  // For drawing: the visible sites, and with remember/1 the codes last seen
  // (null: no sight limit).
  sightOf(id) {
    const t = this.byId.get(id), s = this.stateUnder(id);
    if (s === null) return null;
    const R = this.sightBy.get(s); if (R === undefined) return null;
    const vis = this.visible(t, R), rem = this.rememberBy.has(s);
    if (rem) { const g = this.sim.grid(); for (const i of vis) t.seen.set(i, g[i]); }
    return { visible: vis, seen: rem ? t.seen : null };
  }

  // The light reaching each of the given sites (a Set or array): a Map from
  // site to [r, g, b] factors, ambient plus each emitter's color, falling
  // off linearly to 0 a cell past its radius. Light travels in straight
  // lines: it reaches a cell along the line from the emitter (the cells
  // sight's line passes, visible/visibleHex), scaled by the share each
  // cell between them passes (transmits/2: 0 blocks, 1 is clear; without
  // it, transparent/1 passes all or nothing, and with neither every cell
  // is clear). The emitter's cell and the lit cell itself do not count,
  // so a wall is lit on the side facing the light. An emitter with
  // flicker(A, T) is scaled at time t (seconds of real time) by
  // 1 + A n(t / T), n a smooth noise in [-1, 1] (three sines at unrelated
  // frequencies) with a phase of its own from its site, so neighboring
  // lights do not flicker together (no time given: steady). An emitter
  // whose brightness follows a time function, and an ambient level that
  // does, are scaled by its value at the game time tg (seconds of
  // simulated time, the clock the rates' time bases follow; by default
  // the simulation's). Emitters are searched over the whole board when it
  // has at most 65,536 cells, else among the given sites. null when the
  // model declares no light.
  //
  // What a light reaches, and by how much, depends only on its site, its
  // radius and the cells on its rays, so each site's rays are kept between
  // frames (raysFrom) and checked against those cells' codes. On the
  // whole-board search an emitter is passed over when no given site lies
  // in the rows (and, on a world without shear, the columns) its light
  // can reach.
  lightMap(sites, t = null, tg = null) {
    if (!this.lightBy.size) return null;
    if (tg === null) tg = this.gameTime();
    const g = this.sim.grid(), want = sites instanceof Set ? sites : new Set(sites), out = new Map(), a = this.ambientAt(tg);
    const occl = !!(this.transmitBy || this.transparent);
    // (a code whose alternative, its low bits, has no light is passed over
    // without a BigInt; WebAssembly memory is little-endian)
    const lo = g instanceof BigUint64Array ? new Uint32Array(g.buffer, g.byteOffset, 2 * g.length) : null;
    const tm = Number(this.lightBy.tm), lit = new Uint8Array(tm + 1);
    for (const ai of this.lightBy.alts.keys()) lit[ai] = 1;
    // the given sites as a mask over the board, and the light summed at
    // each (kept, and cleared after)
    let mask = this.memo.mask, acc = this.memo.acc;
    if (!mask || mask.length !== g.length) { mask = this.memo.mask = new Uint8Array(g.length); acc = this.memo.acc = new Float64Array(3 * g.length); }
    for (const i of want) if (i >= 0 && i < g.length) mask[i] = 1;
    const from = g.length <= 65536 ? null : [...want], n = from ? from.length : g.length;
    // (the rows and columns within the largest radius of a given site)
    const W = this.sim.w, H = this.sim.h, Rm = this.lightRadius, sheared = (this.meta.world.shear || 1) > 1;
    let rowNear = null, colNear = null;
    if (!from && 2 * Rm + 1 < H) {
      const rows = new Uint8Array(H), cols = new Uint8Array(W);
      for (const i of want) if (i >= 0 && i < g.length) { rows[Math.floor(i / W)] = 1; cols[i % W] = 1; }
      rowNear = new Uint8Array(H);
      for (let y = 0; y < H; y++) if (rows[y]) for (let d = -Rm; d <= Rm; d++) rowNear[((y + d) % H + H) % H] = 1;
      if (!sheared && 2 * Rm + 1 < W) {
        colNear = new Uint8Array(W);
        for (let x = 0; x < W; x++) if (cols[x]) for (let d = -Rm; d <= Rm; d++) colNear[((x + d) % W + W) % W] = 1;
      }
    }
    const fnAt = new Map();
    for (let j = 0; j < n; j++) {
      const e = from ? from[j] : j;
      if (lo && !lit[lo[2 * e] & tm]) continue;
      if (rowNear && (!rowNear[Math.floor(e / W)] || colNear && !colNear[e % W])) continue;
      const L = this.lightOf(g[e]); if (L === null) continue;
      const [R, col, fl, fn] = L;
      let m = 1;
      if (fn !== undefined) {
        let v = fnAt.get(fn);
        if (v === undefined) { v = Math.max(0, this.timeFnOf(fn)(tg)); fnAt.set(fn, v); }
        m = v;
      }
      if (fl && t !== null) {
        const u = t / fl[1], p = (e * 0.618034) % 1 * 2 * Math.PI;
        const nz = (Math.sin(2 * Math.PI * u + p) + 0.5 * Math.sin(2 * Math.PI * 2.31 * u + 3.1 * p) + 0.25 * Math.sin(2 * Math.PI * 4.73 * u + 5.7 * p)) / 1.75;
        m *= Math.max(0, 1 + fl[0] * nz);
      }
      if (m <= 0) continue;
      let rgb = this.memo.rgb.get(col);
      if (!rgb) { rgb = this.rgbOf(col); this.memo.rgb.set(col, rgb); }
      const [cr, cg, cb] = rgb, rr = cr * m, rg = cg * m, rb = cb * m;
      const { to, f } = this.raysFrom(e, R, occl, g, lo);
      for (let k = 0; k < to.length; k++) {
        const s = to[k];
        if (!mask[s]) continue;
        const w = f[k];
        acc[3 * s] += rr * w; acc[3 * s + 1] += rg * w; acc[3 * s + 2] += rb * w;
      }
    }
    for (const i of want) {
      if (i >= 0 && i < g.length) {
        out.set(i, [a + acc[3 * i], a + acc[3 * i + 1], a + acc[3 * i + 2]]);
        mask[i] = 0; acc[3 * i] = acc[3 * i + 1] = acc[3 * i + 2] = 0;
      } else out.set(i, [a, a, a]);
    }
    return out;
  }
  // The game time the light follows: the simulation's clock (an idle board,
  // its time +inf, keeps the time it last ran to).
  gameTime() { const t = this.sim.time(); return Number.isFinite(t) ? t : (this.sim.idleFrom ?? 0); }
  // the ambient level at game time tg (and, as a property, now)
  ambientAt(tg) { return this.ambientFn ? Math.max(0, this.ambientFn(tg)) : this.ambient0; }
  get ambient() { return this.ambientAt(this.gameTime()); }
  // (a brightness's function, compiled once per expression)
  timeFnOf(e) {
    let f = this.memo.fns.get(e);
    if (!f) { f = timeFn(e); this.memo.fns.set(e, f); }
    return f;
  }
  // The cells a light of radius R at site e reaches and the share of its
  // light each receives (its falloff times the shares the cells on the
  // line to it pass): { to, f }, kept per site while its radius and the
  // shares of the cells on its rays are unchanged (their codes are
  // compared first, and a share looked up only for a changed code).
  raysFrom(e, R, occl, g, lo) {
    let c = this.memo.rays.get(e);
    if (c && c.R === R && c.occl === occl) {
      const { deps, codes, shares } = c;
      let ok = true;
      for (let k = 0; k < deps.length; k++) {
        const d = deps[k];
        if (lo ? lo[2 * d] === codes[2 * k] && lo[2 * d + 1] === codes[2 * k + 1] : g[d] === codes[k]) continue;
        if (this.transmittance(g[d]) !== shares[k]) { ok = false; break; }
        if (lo) { codes[2 * k] = lo[2 * d]; codes[2 * k + 1] = lo[2 * d + 1]; } else codes[k] = g[d];
      }
      if (ok) return c;
    }
    const st = this.stencil(R, occl), to = new Int32Array(st.length), f = new Float64Array(st.length);
    // (every cell on a ray is watched, those beyond a blocking one too:
    // it may clear)
    const depIx = new Map();
    let m = 0;
    for (const { dq, dr, k, path } of st) {
      let w = k;
      if (occl) for (let j = 0; j < path.length; j += 2) {
        const d = this.offsetSite(e, path[j], path[j + 1]);
        if (!depIx.has(d)) depIx.set(d, depIx.size);
        if (w > 0) w *= this.transmittance(g[d]);
      }
      if (w <= 0) continue;
      to[m] = this.offsetSite(e, dq, dr); f[m] = w; m++;
    }
    const deps = Int32Array.from(depIx.keys()), shares = new Float64Array(deps.length);
    const codes = lo ? new Uint32Array(2 * deps.length) : new Array(deps.length);
    for (let k = 0; k < deps.length; k++) {
      const d = deps[k];
      shares[k] = this.transmittance(g[d]);
      if (lo) { codes[2 * k] = lo[2 * d]; codes[2 * k + 1] = lo[2 * d + 1]; } else codes[k] = g[d];
    }
    c = { R, occl, to: to.subarray(0, m), f: f.subarray(0, m), deps, codes, shares };
    this.memo.rays.set(e, c);
    return c;
  }
  // (per code: a state's light and the share it passes, looked up once)
  lightOf(code) {
    let L = this.memo.light.get(code);
    if (L === undefined) { L = this.lightBy.get(code) ?? null; this.memo.light.set(code, L); }
    return L;
  }
  transmittance(code) {
    let f = this.memo.trans.get(code);
    if (f === undefined) {
      f = this.transmitBy ? this.transmitBy.get(code) ?? 1 : this.isTransparent(code) ? 1 : 0;
      this.memo.trans.set(code, f);
    }
    return f;
  }
  rgbOf(c) { const n = parseInt(String(c).replace('#', ''), 16); return [(n >> 16 & 255) / 255, (n >> 8 & 255) / 255, (n & 255) / 255]; }
  // The cells a light of radius R reaches, by offset: [dq, dr], its falloff
  // k and the offsets of the cells on the line to it, flattened (between
  // the emitter and the cell, as sight's lines run; occluded on a hex
  // world, within hex distance ceil(R), as sight)
  stencil(R, occl) {
    const key = `${R} ${occl}`;
    let st = this.memo.stencils.get(key);
    if (st) return st;
    st = [];
    const Ri = Math.ceil(R), e = 1e-6;
    const round = (x, z) => {
      const y = -x - z; let rx = Math.round(x), rz = Math.round(z), ry = Math.round(y);
      const ex = Math.abs(rx - x), ez = Math.abs(rz - z), ey = Math.abs(ry - y);
      if (ex > ey && ex > ez) rx = -ry - rz; else if (ez > ey) rz = -rx - ry;
      return [rx, rz];
    };
    for (let dr = -Ri; dr <= Ri; dr++) for (let dq = -Ri; dq <= Ri; dq++) {
      const [sx, sy] = this.screenVec(dq, dr), d = Math.hypot(sx, sy);
      if (d > R + 0.5) continue;
      const n = this.hex ? this.hexDist(dq, dr) : Math.max(Math.abs(dq), Math.abs(dr)), path = [];
      if (this.hex && occl && n > Ri) continue;
      for (let s = 1; s < n; s++) path.push(...(this.hex ? round((dq + e) * s / n, (dr + e) * s / n) : [Math.round(dq * s / n), Math.round(dr * s / n)]));
      st.push({ dq, dr, k: Math.max(0, 1 - d / (R + 1)), path });
    }
    this.memo.stencils.set(key, st);
    return st;
  }

  // A description of the state at a site, as the terminal id sees it (its
  // character's state is the viewer of describe/3; null: no viewer): the
  // first describe/2 or describe/3 clause that holds, its holes filled from
  // the state (called/2, else the value with underscores as spaces), or
  // else the state's functor with underscores as spaces. { text, term },
  // term the whole state written as Prolog (null for a site off the board).
  describe(site, id = null) {
    const g = this.sim.grid();
    if (!(site >= 0 && site < g.length)) return null;
    return this.describeCode(g[site], id);
  }
  // A term given as Prolog text (a part of a state, as the viewer's status
  // screen lists a character's: an object held, a buff, a number), as the
  // terminal id sees it: described as a state when it is one, else as
  // called/2 names it, else its functor (or number) with underscores as
  // spaces. { text, term }, or null for text that is not a term.
  describeTerm(text, id = null) {
    const j = parseTermText(String(text));
    if (!j) return null;
    const t = termFromJSON(j), term = termText(j);
    const code = this.vmStates.termCode(t);
    if (code !== null) return this.describeCode(BigInt(code), id);
    const c = this.called.get(term);
    return { text: c !== undefined && c !== '' ? c : spaced(headName(t)), term };
  }
  describeCode(code, id = null) {
    const g = this.sim.grid(), st = this.vmStates.codeTerm(code);
    if (st === null) return { text: 'an unknown state', term: String(code) };
    const term = termText(termJSON(st));
    let k;
    if (this.descr) {
      const v = this.descr.table.get(code);
      if (Array.isArray(v)) {
        const t = id === null || id === undefined ? null : this.byId.get(id);
        const c = t && t.site >= 0 && this.descr.viewers ? this.descr.viewers.get(g[t.site]) : undefined;
        k = v[c === undefined ? 0 : c + 1];
      } else k = v;
    }
    const text = k === null || k === undefined ? spaced(headName(st)) : this.renderText(this.descr.templates[k], st);
    return { text, term };
  }
  renderText(parts, st) {
    let s = '';
    for (const p of parts) {
      if (typeof p === 'string') s += p;
      else if (p.h) {
        let x = st;
        for (const i of p.h) x = derefArg(x, i);
        const j = termText(termJSON(x));
        s += this.called.has(j) ? this.called.get(j) : spaced(j);
      } else if (p.and) {
        // the items that are not empty, "a, b and c", after lead; else, with none, else
        const items = p.and.map(q => this.renderText(q, st)).filter(x => x.trim() !== '');
        if (!items.length) s += p.else ? this.renderText(p.else, st) : '';
        else s += (p.lead ? this.renderText(p.lead, st) : '') + (items.length < 2 ? items[0] : items.slice(0, -1).join(', ') + ' and ' + items[items.length - 1]);
      }
    }
    return s;
  }

  // ---------------------------------------------------------------- helpers
  siteAt(x, y) { return this.offsetSite(0, x, y); }   // (x, y) on the world's torus, sheared or not
  // neighbour of site i in direction d, on the world's periodic (or sheared) torus
  neighbour(i, d) {
    const W = this.sim.w, H = this.sim.h, [dx, dy] = this.meta.world.neighbours[d], S = this.meta.world.shear || 1;
    let x = i % W + dx, y = Math.floor(i / W) + dy;
    if (S > 1) { if (y >= H) { y -= H; x += H / S; } else if (y < 0) { y += H; x -= H / S; } }
    return ((y % H + H) % H) * W + ((x % W + W) % W);
  }
  cursorAt(i) { return this.sim.cursorAtSite(i) >= 0; }

  // the site at offset (dx, dy) from site i, on the world's torus
  offsetSite(i, dx, dy) {
    const W = this.sim.w, H = this.sim.h, S = this.meta.world.shear || 1;
    let x = i % W + dx, y = Math.floor(i / W) + dy;
    if (S > 1) { while (y >= H) { y -= H; x += H / S; } while (y < 0) { y += H; x -= H / S; } }
    return ((y % H + H) % H) * W + ((x % W + W) % W);
  }

  // ---------------------------------------------------------------- geometry
  // A lattice offset as a screen vector, in cell widths.
  screenVec(dq, dr) { return this.hex ? [dq + dr / 2, dr * Math.sqrt(3) / 2] : [dq, dr]; }
  hexDist(dq, dr) { return Math.max(Math.abs(dq), Math.abs(dr), Math.abs(dq + dr)); }
  // The offset (dq, dr) from site a to site b, taking the shortest way round
  // the torus (moving H rows on a sheared world also moves H/S columns).
  relDelta(a, b) {
    const W = this.sim.w, H = this.sim.h, sh = this.meta.world.shear || 0;
    const qa = a % W, ra = Math.floor(a / W), qb = b % W, rb = Math.floor(b / W);
    let best = null;
    for (const k of [-1, 0, 1]) {
      const dr = rb - ra + k * H;
      let dq = qb - qa - (sh ? k * H / sh : 0);
      dq = ((dq % W) + W + W / 2) % W - W / 2;
      const d = this.hex ? this.hexDist(dq, dr) : Math.max(Math.abs(dq), Math.abs(dr));
      if (!best || d < best[2]) best = [dq, dr, d];
    }
    return [best[0], best[1]];
  }

  isTransparent(code) { return !this.transparent || matches(this.transparent, code); }

  // Sites the cursor sees within its sight radius: a straight line to each
  // passes only transparent cells (the end cell itself may be opaque).
  visible(c, R) {
    if (this.hex) return this.visibleHex(c, R);
    const g = this.sim.grid(), out = new Set([c.site]);
    for (let dy = -R; dy <= R; dy++) for (let dx = -R; dx <= R; dx++) {
      if (dx * dx + dy * dy > R * R + R) continue;
      const n = Math.max(Math.abs(dx), Math.abs(dy));
      let ok = true;
      for (let s = 1; s < n && ok; s++) {
        const i = this.offsetSite(c.site, Math.round(dx * s / n), Math.round(dy * s / n));
        if (!this.isTransparent(g[i])) ok = false;
      }
      if (ok) out.add(this.offsetSite(c.site, dx, dy));
    }
    return out;
  }
  // On a hex world: cells within hex distance R; the line to each steps
  // through the cells a straight segment crosses (cube coordinates, rounded,
  // nudged off cell corners).
  visibleHex(c, R) {
    const g = this.sim.grid(), out = new Set([c.site]), e = 1e-6;
    const round = (x, z) => {
      const y = -x - z; let rx = Math.round(x), rz = Math.round(z), ry = Math.round(y);
      const ex = Math.abs(rx - x), ez = Math.abs(rz - z), ey = Math.abs(ry - y);
      if (ex > ey && ex > ez) rx = -ry - rz; else if (ez > ey) rz = -rx - ry;
      return [rx, rz];
    };
    for (let dr = -R; dr <= R; dr++) for (let dq = -R; dq <= R; dq++) {
      const n = this.hexDist(dq, dr); if (n > R || n === 0) continue;
      let ok = true;
      for (let s = 1; s < n && ok; s++) {
        const [q, r] = round((dq + e) * s / n, (dr + e) * s / n);
        if (!this.isTransparent(g[this.offsetSite(c.site, q, r)])) ok = false;
      }
      if (ok) out.add(this.offsetSite(c.site, dq, dr));
    }
    return out;
  }
  affords(t, meter, n) {
    const m = this.meterSpecs.find(s => s.name === meter);
    return !t || !m || m.kind !== 'stock' || t.meters.get(meter) - n >= m.min;
  }
  add(t, meter, n) {
    const m = this.meterSpecs.find(s => s.name === meter);
    if (!t || !m || m.kind !== 'stock') return;
    t.meters.set(meter, Math.min(m.max, Math.max(m.min, t.meters.get(meter) + n)));
  }
  updateMeters() {
    const g = this.sim.grid();
    for (const m of this.meterSpecs) {
      if (m.kind === 'count') { let n = 0; for (let i = 0; i < g.length; i++) if (matches(m.cases, g[i])) n++; this.global.set(m.name, n); }
      else if (m.kind === 'memory') { const v = this.memNumber(this.worldMem, m.key); this.global.set(m.name, Number.isFinite(v) ? v : 0); }
      else if (m.kind === 'supply') {
        const p = this.box && this.box.particles.find(q => q.code === BigInt(m.particle));
        this.global.set(m.name, p && p.supply ? Math.floor(p.supply.stock) : 0);
      }
    }
  }
  // A terminal's meters, as a Map (its stocks and the shared counts).
  metersOf(id) { const t = this.byId.get(id); return new Map([...(t ? t.meters : []), ...this.global]); }
}

// (a decoded state's parts: the argument at a position from 1, its
// functor's name, and a name with underscores as spaces)
const derefArg = (t, i) => { t = t.args[i - 1]; while (t && t.ref !== undefined && t.ref !== null) t = t.ref; return t; };
const headName = t => { while (t && t.ref !== undefined && t.ref !== null) t = t.ref; return typeof t === 'string' ? t : t && t.f ? t.f : termText(termJSON(t)); };
const spaced = x => String(x).replace(/_/g, ' ');

// Prolog text to a term as JSON ({a}, {n}, {f}, {c, x}; lists as '[|]'),
// or null: atoms (quoted or not), numbers, compound terms and lists
function parseTermText(s) {
  let i = 0;
  const ws = () => { while (i < s.length && /\s/.test(s[i])) i++; };
  const term = () => {
    ws();
    if (s[i] === '[') {
      i++; ws(); const items = [];
      if (s[i] === ']') { i++; return { a: '[]' }; }
      for (;;) { items.push(term()); ws(); if (s[i] === ',') { i++; continue; } break; }
      let tail = { a: '[]' };
      if (s[i] === '|') { i++; tail = term(); ws(); }
      if (s[i++] !== ']') throw 0;
      return items.reduceRight((t, x) => ({ c: '[|]', x: [x, t] }), tail);
    }
    const m = /^-?\d+(\.\d+)?([eE][-+]?\d+)?/.exec(s.slice(i));
    if (m) { i += m[0].length; return m[1] || m[2] ? { f: Number(m[0]) } : { n: Number(m[0]) }; }
    let name;
    if (s[i] === "'") { i++; name = ''; while (i < s.length && s[i] !== "'") { if (s[i] === '\\') i++; name += s[i++]; } if (s[i++] !== "'") throw 0; }
    else { const j = i; while (i < s.length && /[A-Za-z0-9_]/.test(s[i])) i++; name = s.slice(j, i); if (!/^[a-z]/.test(name)) throw 0; }
    if (s[i] !== '(') return { a: name };
    i++; const x = [];
    for (;;) { x.push(term()); ws(); if (s[i] === ',') { i++; continue; } if (s[i++] === ')') break; throw 0; }
    return { c: name, x };
  };
  try { const t = term(); ws(); return i === s.length ? t : null; } catch { return null; }
}

// A seeded generator (SplitMix32), so that triggers' clocks replay.
function splitmix(seed) {
  let x = seed >>> 0;
  const next = () => {
    x = (x + 0x9e3779b9) >>> 0; let z = x;
    z = Math.imul(z ^ (z >>> 16), 0x85ebca6b) >>> 0; z = Math.imul(z ^ (z >>> 13), 0xc2b2ae35) >>> 0;
    return ((z ^ (z >>> 16)) >>> 0) / 4294967296;
  };
  next.get = () => x; next.set = v => { x = v >>> 0; };
  return next;
}
// Gamma(k, 1) (Marsaglia and Tsang; for k < 1, boosted by U^(1/k)), with
// arithmetic that is the same on every engine (rd_detmath.mjs), so that a
// game's clocks replay identically anywhere
function gamma(rng, k) {
  if (k < 1) return gamma(rng, k + 1) * detExp(detLog(1 - rng()) / k);
  const d = k - 1 / 3, c = 1 / Math.sqrt(9 * d);
  for (;;) {
    let x, v;
    do { x = detNormal(rng); v = 1 + c * x; } while (v <= 0);
    v = v * v * v; const u = 1 - rng();
    if (detLog(u) < 0.5 * x * x + d - d * v + d * detLog(v)) return d * v;
  }
}
