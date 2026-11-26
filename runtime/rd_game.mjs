// The game layer's tick loop (lib/rd_game.pl compiles the predicates). Like
// the painting tools, it edits the board between simulation slices and never
// enters the kernel. Triggers (begin/0, happen/3) are Prolog, run by `play`
// (lib/rd_play.pl on the WebAssembly build of SWI-Prolog, through
// viewer/compiler/rdc_core.js). No DOM: the viewer feeds it key events and
// draws it.
import { prepareCases, matches } from './rd_tools.mjs';
import { runFast, sameEffects } from './rd_fast.mjs';

export const TICKS = 60;              // game ticks per second of real time

export class Game {
  constructor(sim, meta, box, play = null) {
    const g = meta.game;
    this.sim = sim; this.meta = meta; this.box = box; this.g = g; this.play = play;
    this.dt = 1 / TICKS;                          // simulated time per tick: a rate of 1 is once a second
    this.views = new Map(g.views.map(v => [v.cursor, v.radius]));
    this.clocked = new Set((g.clocked || []).map(BigInt));   // states with clock/2,3
    this.transparent = g.transparent && prepareCases(g.transparent);
    this.sights = new Map(g.sights.map(x => [x.cursor, x]));
    // rotate/2,3: state -> the angle to draw its icon at (icons face up)
    // hex worlds (axial coordinates, sheared wrap) are drawn with row r
    // shifted r/2 cells and rows sqrt(3)/2 apart
    this.hex = (meta.world.shear || 0) === 2;
    this.rotations = g.rotations && new Map(g.rotations.map(([c, d, deg]) => {
      const [sx, sy] = this.screenVec(...meta.world.neighbours[d]);
      return [BigInt(c), Math.atan2(sy, sx) + Math.PI / 2 + deg * Math.PI / 180];
    }));
    this.bindings = g.keys.map((b, n) => ({ ...b, n }));
    this.meterSpecs = g.meters.map(m => ({ ...m, cases: m.cases && prepareCases(m.cases) }));
    // happen/3 clauses with the same owner share one clock (the first
    // clause's shape, mean one over their total rate); owners in clause order
    this.owners = [];
    g.triggers.forEach((t, k) => {
      let o = this.owners.find(o => o.owner === t.owner);
      if (!o) this.owners.push(o = { owner: t.owner, shape: t.shape === 'inf' ? Infinity : t.shape, total: 0, clauses: [] });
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

  // Start the game: with world_size/2 the board starts blank (the first
  // state), then begin/0 runs, each clause on the board the last one left.
  start() {
    const sim = this.sim, grid = sim.grid();
    this.k = 0; this.t0 = sim.time(); this.over = null; this.log = []; this.script = null;
    this.messages = [];               // say/1 and pause/1, waiting to be acknowledged
    this.rng = splitmix(this.seed ?? 1);
    // turns(Id): the world stops while Id's cursor is ready to act, and runs
    // to the cursor's next update after each action: its cell's clock event,
    // read from the clocked kernel, to which a switching module is held.
    this.turnOf = this.g.turns;
    if (this.turnOf && sim.switching && sim.canClock) sim.setKernel('clocked');
    // reactions whose rest runs in Prolog when they fire: an event-driven
    // kernel stops at each such event, and the rest runs on the board then
    else if (sim.meta.callbacks && sim.meta.callbacks.texts.length && sim.switching) sim.setKernel(sim.canClock ? 'clocked' : 'sum');
    sim.onCallback = (text, i, j) => {
      const W = sim.w;
      this.updateMeters();
      this.applyEffects(this.runReact(text, i % W, Math.floor(i / W), j % W, Math.floor(j / W)));
    };
    this.seen = new Map();            // remember/1: site -> the code last seen there
    // channels: who is acting, each with its own key state; by default a
    // channel per cursor, of the cursor's name (the viewer's keyboard is
    // `player`), made at its first key event
    this.channels = new Map(); this.chan('player');
    this.queue = [];
    this.stage = this.stage ?? 1;     // stage/1: the trainer's curriculum stage
    this.cursors = []; this.byId = new Map();   // place/3 makes them
    this.meters = new Map(this.meterSpecs.map(m => [m.name, m.kind === 'stock' ? m.initial : 0]));
    if (this.g.size) { grid.fill(BigInt(this.g.blank)); for (let i = 0; i < grid.length; i++) sim.touch(i); }
    this.updateMeters();
    // begin/0 in Prolog, its effects recorded (beginScript: one list per
    // clause); without Prolog, a script recorded elsewhere is replayed, which
    // builds the same board (agent training's rollout workers)
    if (this.play) {
      this.play.seed(this.seed ?? 1);
      this.beginScript = [];
      for (let i = 0; i < this.play.counts.begin; i++) {
        const es = this.run('begin', i);
        this.beginScript.push(es); this.applyEffects(es); this.updateMeters();
      }
    } else if (this.beginScript) for (const es of this.beginScript) { this.applyEffects(es); this.updateMeters(); }
    for (const o of this.owners) o.next = this.t0 + this.wait(o);
  }

  // A trigger's run, with the board, cursors and meters as they are now: its
  // straight-line program (lib/rd_pattern.pl) if it has one, else Prolog.
  // checkFast: run both and insist they agree (tests).
  run(kind, i) {
    const prog = kind === 'happen' ? this.g.triggers[i].fast : kind === 'key' ? this.g.keys[i].fast : null;
    return this.runWith(prog, () => this.play.run(kind, i), null);
  }
  runWith(prog, prolog, regs) {
    const g = this.sim.grid(), W = this.sim.w;
    if (!prog) { this.bindBoard(g, W); return prolog(); }
    const fast = runFast(prog, this.fastEnv(g, W, regs)) || [];
    if (this.checkFast) {
      this.bindBoard(g, W);
      const slow = prolog();
      if (!sameEffects(fast, slow)) throw new Error(`fast program disagrees with Prolog: ${JSON.stringify(fast)} against ${JSON.stringify(slow)}`);
      this.fastChecks = (this.fastChecks || 0) + 1;
    }
    return fast;
  }
  fastEnv(g, W, regs) {
    return {
      regs,
      cell: (x, y) => g[this.siteAt(x, y)],
      locate: id => { const c = this.byId.get(id); return c && !c.lost ? [c.site % W, Math.floor(c.site / W)] : null; },
      meter: m => this.meters.get(m),
      count: set => { let n = 0; for (let i = 0; i < g.length; i++) if (set.has(g[i])) n++; return n; },
      offsets: this.meta.world.neighbours,
      playing: this.playingNow || null,
      stage: this.stage,
    };
  }
  bindBoard(g, W) {
    globalThis.rdCell = (x, y) => String(g[this.siteAt(x, y)]);
    globalThis.rdSites = c => { const v = BigInt(c), out = []; for (let i = 0; i < g.length; i++) if (g[i] === v) out.push([i % W, Math.floor(i / W)]); return out; };
    globalThis.rdCells = () => Array.from(g, (v, i) => [i % W, Math.floor(i / W), String(v)]);
    globalThis.rdLocate = id => { const c = this.byId.get(id); return c && !c.lost ? [c.site % W, Math.floor(c.site / W)] : []; };
    globalThis.rdMeasure = m => this.meters.has(m) ? this.meters.get(m) : 'none';
    globalThis.rdPlaying = () => this.playingNow || '';
    globalThis.rdStage = () => this.stage;
    globalThis.rdCount = cs => { const set = new Set(cs.map(BigInt)); let n = 0; for (let i = 0; i < g.length; i++) if (set.has(g[i])) n++; return n; };
  }
  runReact(text, x1, y1, x2, y2) { this.bindBoard(this.sim.grid(), this.sim.w); return this.play.react(text, x1, y1, x2, y2); }
  // A trigger's effects, in order, all or none: none if a stock meter would
  // go below its minimum. True if they applied.
  applyEffects(es) {
    const spend = new Map();
    for (const e of es) if (e[0] === 'gain') spend.set(e[1], (spend.get(e[1]) || 0) + e[2]);
    for (const [m, n] of spend) if (n < 0 && !this.affords(m, -n)) return false;
    const g = this.sim.grid();
    for (const e of es) switch (e[0]) {
      case 'write': { const i = this.siteAt(e[1], e[2]); g[i] = BigInt(e[3]); this.sim.touch(i); break; }
      case 'place': {
        const i = this.siteAt(e[2], e[3]);
        let c = this.byId.get(e[1]);
        if (!c) { c = { id: e[1], site: i, start: i, lost: false, ready: true, readyAt: null, unpaced: false }; this.cursors.push(c); this.byId.set(c.id, c); }
        c.site = i; c.lost = false; break;
      }
      case 'gain': this.add(e[1], e[2]); break;
      case 'move': {                    // keypress/3: a cursor on one of the two cells moves to the other
        const c = this.byId.get(e[1]), i = this.siteAt(e[2], e[3]), j = this.siteAt(e[4], e[5]);
        if (c && !c.lost) c.site = c.site === i ? j : c.site === j ? i : c.site;
        break;
      }
      case 'say': this.messages.push({ text: e[1], pause: false }); break;
      case 'pause': this.messages.push({ text: e[1], pause: true }); break;
      case 'finish': this.over = { message: e[1] }; break;
    }
    return true;
  }
  // The message the player must acknowledge (say/1, pause/1), if any.
  get modal() { return this.messages && this.messages.length ? this.messages[0] : null; }
  ack() { if (!this.queue.some(e => e[0] === 'ok')) this.queue.push(['ok']); }

  // The wait to an owner's next ring: gamma, shape `shape`, mean 1/total
  // (shape inf: exactly the mean; 1: exponential).
  wait(o) {
    const mean = 1 / o.total;
    if (o.shape === Infinity) return mean;
    return gamma(this.rng, o.shape) * mean / o.shape;
  }
  // Run the simulation to time T, stopping at each ring on the way, where
  // the owners' clauses run in clause order.
  advanceTo(T) {
    for (;;) {
      if (this.over || (this.modal && this.modal.pause)) return;
      let t = Infinity;
      for (const o of this.owners) if (o.next < t) t = o.next;
      if (t > T) { this.runSlice(T); return; }
      this.runSlice(t);
      for (const o of this.owners) {
        if (o.next !== t || this.over || (this.modal && this.modal.pause)) continue;
        let u = this.rng() * o.total, cl = o.clauses[o.clauses.length - 1];
        for (const c of o.clauses) { u -= c.rate; if (u < 0) { cl = c; break; } }
        this.updateMeters();
        this.applyEffects(this.run('happen', cl.k));
        o.next = t + this.wait(o);
      }
    }
  }
  // the cursors' sites go to the kernel, where reactions with move/1 move them
  runSlice(T) {
    for (const c of this.cursors) this.sim.setCursor(c.id, c.lost ? -1 : c.site);
    this.sim.runUntil(T);
    for (const c of this.cursors) { const s = this.sim.getCursor(c.id); if (s !== null && s >= 0) c.site = s; }
  }

  keyDown(code, channel = 'player') { this.queue.push(['down', code, channel]); }
  keyUp(code, channel = 'player') { this.queue.push(['up', code, channel]); }
  // A channel's key state: code -> tick it went down, codes in press order
  // (latest last), this tick's presses and releases, and binding -> tick its
  // goal last acted (cooldown/1)
  chan(id) {
    let c = this.channels.get(id);
    if (!c) this.channels.set(id, c = { id, down: new Map(), order: [], pressed: new Set(), released: new Set(), lastChange: new Map() });
    return c;
  }
  // A painting-tool placement, applied at the next tick so that it replays.
  paint(i, code) { this.queue.push(['paint', i, String(code)]); }
  // A painting tool written in Prolog (paint/3), used at site i.
  paintWith(i, tool) { this.queue.push(['tool', i, tool]); }

  // Replay: a seed and the log of key and paint events by tick reproduce the
  // game, given the same module and the same initial board.
  record() { return { seed: this.seed ?? null, ticks: this.k, events: this.log.map(e => [...e]) }; }
  replay(rec) {
    this.script = new Map();
    for (const [k, ...ev] of rec.events) { if (!this.script.has(k)) this.script.set(k, []); this.script.get(k).push(ev); }
  }

  // One tick (design study section 4.1). Returns false once the game is over.
  tick() {
    if (this.over) return false;
    const k = this.k;
    // 1. input
    for (const c of this.channels.values()) { c.pressed.clear(); c.released.clear(); }
    const events = this.script ? (this.script.get(k) || []) : this.queue;
    for (const [ev, code, pcode] of events) {
      // (a key event on a channel other than `player` logs its channel)
      this.log.push(ev === 'paint' || ev === 'tool' ? [k, ev, code, pcode] : ev === 'ok' ? [k, ev]
                    : pcode && pcode !== 'player' ? [k, ev, code, pcode] : [k, ev, code]);
      if (ev === 'ok') { this.messages.shift(); continue; }
      if (ev === 'down' && this.modal) continue;          // no play until the message is acknowledged
      if (ev === 'paint') { const p = this.box && this.box.particles.find(q => q.code === BigInt(pcode)); if (p) this.box.place(this.sim, code, p); continue; }
      if (ev === 'tool') {              // a tool written in Prolog (paint/3)
        const W = this.sim.w, x = code % W, y = Math.floor(code / W); this.updateMeters();
        const k = this.g.paint_tools.indexOf(pcode), prog = k >= 0 && this.g.paint_fast ? this.g.paint_fast[k] : null;
        this.applyEffects(this.runWith(prog, () => this.play.paint(pcode, x, y), [x, y]));
        continue;
      }
      const ch = this.chan(pcode || 'player');
      if (ev === 'down' && !ch.down.has(code)) {
        ch.down.set(code, k); ch.pressed.add(code);
        ch.order = ch.order.filter(c => c !== code); ch.order.push(code);
      } else if (ev === 'up' && ch.down.has(code)) {
        ch.down.delete(code); ch.released.add(code);
        ch.order = ch.order.filter(c => c !== code);
      }
    }
    this.queue = [];
    const heldAnywhere = code => [...this.channels.values()].some(c => c.down.has(code));
    for (const ik of this.g.input_keys) this.sim.setInput(ik.input, heldAnywhere(ik.code) ? 1 : 0);
    // 2. act: for each channel, the goals of the bindings whose guards hold on
    // its keys, in clause order, each on the board the previous left, with
    // playing/1 the channel's cursor; a goal acted if it had effects
    const tc0 = this.turnOf && this.byId.get(this.turnOf);
    for (const ch of this.modal || (tc0 && !tc0.ready) ? [] : this.channels.values()) {
      for (const b of this.bindings) {
        if (!this.guard(b.guard, b, k, ch)) continue;
        this.playingNow = this.byId.has(ch.id) ? ch.id : null;
        const es = this.run('key', b.n);
        this.playingNow = null;
        if (es.length && this.applyEffects(es)) { ch.lastChange.set(b.n, k); this.spent(tc0); }
      }
    }
    // 3. simulate a tick's span; with turns(Id), not while Id's cursor is ready
    // to act, and never past its next update
    // (the triggers' clocks ring on the way; a pause/1 message stops the world)
    const before = this.sim.time(), tc = this.turnOf && this.byId.get(this.turnOf);
    if (this.modal && this.modal.pause) this.t0 += this.dt;   // the world waits for the acknowledgement
    else if (!tc) this.advanceTo(this.t0 + (k + 1) * this.dt);
    else if (tc.unpaced) this.advanceTo(this.sim.time() + this.dt);   // nothing to pace by
    else if (tc.ready) { /* the world waits for the player */ }
    else this.advanceTo(Math.min(this.sim.time() + this.dt, tc.readyAt));
    for (const c of this.cursors) this.wake(c);
    const advanced = Number.isFinite(this.sim.time()) ? this.sim.time() - before : 0;
    // 4. what reactions scored (gain/2, counted by the kernel)
    for (const [meter, n] of Object.entries(this.sim.takeGains())) this.add(meter, n);
    if (this.box) this.box.advance(advanced);
    // 5. meters
    this.updateMeters();
    this.k = k + 1;
    return !this.over;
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
  cursorAt(i) { return this.cursors.some(c => c.site === i); }

  // the site at offset (dx, dy) from site i, on the world's torus
  offsetSite(i, dx, dy) {
    const W = this.sim.w, H = this.sim.h, S = this.meta.world.shear || 1;
    let x = i % W + dx, y = Math.floor(i / W) + dy;
    if (S > 1) { while (y >= H) { y -= H; x += H / S; } while (y < 0) { y += H; x -= H / S; } }
    return ((y % H + H) % H) * W + ((x % W + W) % W);
  }

  // ---------------------------------------------------------------- turns
  // After the turn cursor acted, its next update is the next event of its
  // cell's clock, if its state declares one (clock/2,3; shape 1 gives
  // exponential waits). Without one there is nothing to wait for, and the
  // world runs on in real time.
  spent(c) {
    if (!c || c.id !== this.turnOf) return;
    const t = this.clocked.has(this.sim.grid()[c.site]) ? this.sim.clockAt(c.site) : null;
    if (t !== null && Number.isFinite(t)) { c.ready = false; c.readyAt = t; c.unpaced = false; }
    else c.unpaced = true;
  }
  // The update has come: the cell's clock has fired (or been resampled by
  // an event there).
  wake(c) {
    if (c.ready) return;
    const t = this.sim.clockAt(c.site);
    if (t === null || !Number.isFinite(t) || t !== c.readyAt || this.sim.time() >= c.readyAt) c.ready = true;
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
  // For drawing: the visible sites, and with remember/1 the codes last seen.
  sightOf() {
    for (const [id, sp] of this.sights) {
      const c = this.byId.get(id); if (!c) continue;
      const vis = this.visible(c, sp.radius);
      if (sp.remember) { const g = this.sim.grid(); for (const i of vis) this.seen.set(i, g[i]); }
      return { visible: vis, seen: sp.remember ? this.seen : null };
    }
    return null;
  }

  affords(meter, n) {
    const m = this.meterSpecs.find(s => s.name === meter);
    return !m || m.kind !== 'stock' || this.meters.get(meter) - n >= m.min;
  }

  add(meter, n) {
    const m = this.meterSpecs.find(s => s.name === meter);
    if (!m || m.kind !== 'stock') return;
    this.meters.set(meter, Math.min(m.max, Math.max(m.min, this.meters.get(meter) + n)));
  }
  updateMeters() {
    const g = this.sim.grid();
    for (const m of this.meterSpecs) {
      if (m.kind === 'count') { let n = 0; for (let i = 0; i < g.length; i++) if (matches(m.cases, g[i])) n++; this.meters.set(m.name, n); }
      else if (m.kind === 'supply') {
        const p = this.box && this.box.particles.find(q => q.code === BigInt(m.particle));
        this.meters.set(m.name, p && p.supply ? Math.floor(p.supply.stock) : 0);
      }
    }
  }

  guard(G, b, k, ch) {
    switch (G.kind) {
      case 'pressed': return ch.pressed.has(b.code);
      case 'released': return ch.released.has(b.code);
      case 'held': return ch.down.has(b.code);
      case 'repeat': {
        if (ch.pressed.has(b.code)) return true;
        if (!ch.down.has(b.code)) return false;
        const h = k - ch.down.get(b.code) - G.delay;
        return h >= 0 && h % G.interval === 0;
      }
      case 'latest': {
        const held = ch.order.filter(c => G.keys.includes(c));
        return held.length > 0 && held[held.length - 1] === b.code;
      }
      case 'cooldown': return !ch.lastChange.has(b.n) || k - ch.lastChange.get(b.n) >= G.ticks;
      case 'all': return G.of.every(x => this.guard(x, b, k, ch));
      case 'any': return G.of.some(x => this.guard(x, b, k, ch));
      case 'not': return !this.guard(G.of, b, k, ch);
    }
    throw new Error('unknown guard ' + G.kind);
  }
}

// A seeded generator (SplitMix32), so that triggers' clocks replay.
function splitmix(seed) {
  let x = seed >>> 0;
  return () => {
    x = (x + 0x9e3779b9) >>> 0; let z = x;
    z = Math.imul(z ^ (z >>> 16), 0x85ebca6b) >>> 0; z = Math.imul(z ^ (z >>> 13), 0xc2b2ae35) >>> 0;
    return ((z ^ (z >>> 16)) >>> 0) / 4294967296;
  };
}
// Gamma(k, 1) (Marsaglia and Tsang; for k < 1, boosted by U^(1/k))
function gamma(rng, k) {
  if (k < 1) return gamma(rng, k + 1) * Math.pow(1 - rng(), 1 / k);
  const d = k - 1 / 3, c = 1 / Math.sqrt(9 * d);
  for (;;) {
    let x, v;
    do { const u1 = 1 - rng(), u2 = rng(); x = Math.sqrt(-2 * Math.log(u1)) * Math.cos(2 * Math.PI * u2); v = 1 + c * x; } while (v <= 0);
    v = v * v * v; const u = 1 - rng();
    if (Math.log(u) < 0.5 * x * x + d - d * v + d * Math.log(v)) return d * v;
  }
}
