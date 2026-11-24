// The game layer's tick loop (lib/rd_game.pl compiles the predicates). Like
// the painting tools, it edits the board between simulation slices and never
// enters the kernel. No DOM: the viewer feeds it key events and draws it.
import { prepareCases, matches } from './rd_tools.mjs';

export class Game {
  constructor(sim, meta, box) {
    const g = meta.game;
    this.sim = sim; this.meta = meta; this.box = box; this.g = g;
    this.mask = BigInt(g.control_mask);
    this.dt = g.sim_rate / g.tick_rate;           // simulated time per tick
    this.actions = new Map(g.actions.map(a => [`${a.name}|${a.dir}|${a.a}|${a.b}`,
      { c: BigInt(a.c), d: BigInt(a.d), move: a.move }]));
    this.places = new Map(g.places.map(p => [`${p.name}|${p.dir}`, BigInt(p.particle)]));
    // Dir = own: the state's heading/2, or the one direction an action has for it
    this.headings = new Map(g.headings.map(([c, d]) => [BigInt(c), d]));
    this.actionDirs = new Map();
    for (const a of g.actions) {
      const k = `${a.name}|${a.a}`;
      if (!this.actionDirs.has(k)) this.actionDirs.set(k, new Set());
      this.actionDirs.get(k).add(a.dir);
    }
    this.respawnSpecs = g.respawns.map(r => ({ ...r, residue: new Map(r.residue.map(([a, b]) => [BigInt(a), BigInt(b)])), spawn: BigInt(r.spawn) }));
    this.livesOf = new Map(g.lives.map(l => [l.cursor, l.meter]));
    this.views = new Map(g.views.map(v => [v.cursor, v.radius]));
    this.gains = new Map();
    for (const x of g.gains) { if (!this.gains.has(x.action)) this.gains.set(x.action, []); this.gains.get(x.action).push(x); }
    this.bindings = g.keys.map((b, n) => ({ ...b, n }));
    this.meterSpecs = g.meters.map(m => ({ ...m, cases: m.cases && prepareCases(m.cases) }));
    this.receipts = g.receipts.map(r => ({ ...r, cases: prepareCases(r.cases), after: BigInt(r.after) }));
    this.overs = g.over.map(o => ({ ...o, condition: prepCond(o.condition) }));
  }

  // The board a level describes is square: the larger of its sides, filled
  // with the level's first state beyond them. Configure the simulation with
  // this size.
  levelSize() {
    const L = this.g.level; if (!L) return null;
    const N = Math.max(3, L.width, L.height), S = this.meta.world.shear || 1;
    return S > 1 ? Math.ceil(N / S) * S : N;
  }
  loadLevel() {
    const L = this.g.level, N = this.sim.w, grid = this.sim.grid();
    grid.fill(BigInt(L.cells[0]));
    for (let y = 0; y < L.height; y++) for (let x = 0; x < L.width; x++) grid[y * N + x] = BigInt(L.cells[y * L.width + x]);
  }

  // Cursors, meters and input state from the board as it is now.
  start() {
    const sim = this.sim, grid = sim.grid();
    this.k = 0; this.t0 = sim.time(); this.over = null; this.log = []; this.script = null;
    this.down = new Map();            // code -> tick it went down
    this.order = [];                  // codes in press order, latest last
    this.pressed = new Set(); this.released = new Set(); this.queue = [];
    this.lastChange = new Map();      // binding -> tick it last changed the board
    this.cursors = this.g.cursors.map(c => {
      const cur = { id: c.id, site: 0, lost: false, follows: c.follows && prepareCases(c.follows) };
      if (c.start.at) cur.site = this.siteAt(c.start.at[0], c.start.at[1]);
      else {
        const cs = prepareCases(c.start.first), i = grid.findIndex(x => matches(cs, x));
        if (i >= 0) cur.site = i; else cur.lost = true;
      }
      cur.start = cur.site;
      return cur;
    });
    this.byId = new Map(this.cursors.map(c => [c.id, c]));
    for (const c of this.cursors) this.writeBit(c.site);
    this.meters = new Map(this.meterSpecs.map(m => [m.name, m.kind === 'stock' ? m.initial : 0]));
    this.updateMeters();
  }

  keyDown(code) { this.queue.push(['down', code]); }
  keyUp(code) { this.queue.push(['up', code]); }
  // A painting-tool placement, applied at the next tick so that it replays.
  paint(i, code) { this.queue.push(['paint', i, String(code)]); }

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
    this.pressed.clear(); this.released.clear();
    const events = this.script ? (this.script.get(k) || []) : this.queue;
    for (const [ev, code, pcode] of events) {
      this.log.push(ev === 'paint' ? [k, ev, code, pcode] : [k, ev, code]);
      if (ev === 'paint') { const p = this.box && this.box.particles.find(q => q.code === BigInt(pcode)); if (p) this.box.place(this.sim, code, p); continue; }
      if (ev === 'down' && !this.down.has(code)) {
        this.down.set(code, k); this.pressed.add(code);
        this.order = this.order.filter(c => c !== code); this.order.push(code);
      } else if (ev === 'up' && this.down.has(code)) {
        this.down.delete(code); this.released.add(code);
        this.order = this.order.filter(c => c !== code);
      }
    }
    this.queue = [];
    // 2. act: bindings in clause order, each on the board the previous left
    for (const b of this.bindings)
      if (this.guard(b.guard, b, k) && this.apply(b.cursor, b.action, b.dir)) this.lastChange.set(b.n, k);
    for (const t of this.g.timers) if ((k + 1) % t.ticks === 0) this.apply(t.cursor, t.action, t.dir);
    // 3. simulate
    this.sim.runUntil(this.t0 + (k + 1) * this.dt);
    // 4. follow, then respawn a cursor whose state calls for it
    for (const c of this.cursors) if (c.follows) this.follow(c);
    for (const r of this.respawnSpecs) this.respawn(r);
    // 5. harvest receipts, refill supplies
    if (this.receipts.length) this.harvest();
    if (this.box) this.box.advance(this.dt);
    // 6. meters, 7. endings
    this.updateMeters();
    this.k = k + 1;
    for (const o of this.overs) if (this.cond(o.condition)) { this.over = { result: o.result, message: o.message }; break; }
    return !this.over;
  }

  // ---------------------------------------------------------------- helpers
  siteAt(x, y) { const N = this.sim.w, H = this.sim.h; return ((y % H + H) % H) * N + ((x % N + N) % N); }
  // neighbour of site i in direction d, on the world's periodic (or sheared) torus
  neighbour(i, d) {
    const W = this.sim.w, H = this.sim.h, [dx, dy] = this.meta.world.neighbours[d], S = this.meta.world.shear || 1;
    let x = i % W + dx, y = Math.floor(i / W) + dy;
    if (S > 1) { if (y >= H) { y -= H; x += H / S; } else if (y < 0) { y += H; x -= H / S; } }
    return ((y % H + H) % H) * W + ((x % W + W) % W);
  }
  cursorAt(i) { return this.cursors.some(c => c.site === i); }
  // a site's control bit says whether a cursor is bound to it
  writeBit(i) {
    if (!this.mask) return;
    const g = this.sim.grid(), v = (g[i] & ~this.mask) | (this.cursorAt(i) ? this.mask : 0n);
    if (v !== g[i]) { g[i] = v; this.sim.touch(i); }
  }
  moveCursor(c, to) { const from = c.site; c.site = to; this.writeBit(from); this.writeBit(to); }

  // Dir = own: the direction the state under the cursor determines.
  ownDir(name, a) {
    if (this.headings.has(a)) return this.headings.get(a);
    const ds = this.actionDirs.get(`${name}|${a}`);
    return ds && ds.size === 1 ? [...ds][0] : null;
  }

  // Apply action `name` in direction `dir` at the cursor. True if the board or
  // the cursor changed.
  apply(cursorId, name, dir0) {
    const c = this.byId.get(cursorId); if (!c || c.lost) return false;
    const g = this.sim.grid(), i = c.site, a = g[i] & ~this.mask;
    const dir = dir0 === 'own' ? this.ownDir(name, a) : dir0;
    if (dir === null || dir === undefined) return false;
    const j = this.neighbour(i, dir), b = g[j] & ~this.mask;
    const pl = this.places.get(`${name}|${dir}`);
    if (pl !== undefined) {                       // a placement, by the painting tools' rules
      const p = this.box && this.box.particles.find(q => q.code === pl);
      if (!p || !this.box.place(this.sim, j, p)) return false;
      for (const x of this.gains.get(name) || []) this.add(x.meter, x.n);
      return true;
    }
    const act = this.actions.get(`${name}|${dir}|${a}|${b}`);
    if (!act) return false;
    const changed = act.c !== a || act.d !== b || act.move === 'follow';
    g[i] = act.c; g[j] = act.d;
    if (act.move === 'follow') c.site = j;
    this.writeBit(i); this.writeBit(j);
    this.sim.touch(i); this.sim.touch(j);
    if (changed) for (const x of this.gains.get(name) || []) this.add(x.meter, x.n);
    return changed;
  }

  // If the state under the cursor no longer matches, move to the one matching
  // site within one step in x and y, if there is exactly one.
  follow(c) {
    const g = this.sim.grid();
    if (matches(c.follows, g[c.site])) { c.lost = false; return; }
    const W = this.sim.w, x = c.site % W, y = Math.floor(c.site / W), found = new Set();
    for (let dy = -1; dy <= 1; dy++) for (let dx = -1; dx <= 1; dx++) {
      const s = this.siteAt(x + dx, y + dy);
      if (matches(c.follows, g[s])) found.add(s);
    }
    if (found.size === 1) { this.moveCursor(c, [...found][0]); c.lost = false; }
    else c.lost = true;
  }

  // The state under the cursor calls for a respawn: write the residue there,
  // the spawn state at the site (if the painting rules allow it now; else try
  // again next tick), move the cursor, and take a life.
  respawn(r) {
    const c = this.byId.get(r.cursor); if (!c) return;
    const g = this.sim.grid(), under = g[c.site] & ~this.mask;
    if (!r.residue.has(under)) return;
    const meter = this.livesOf.get(r.cursor);
    if (meter !== undefined && this.meters.get(meter) <= 0) return;
    const to = r.site === 'start' ? c.start : this.siteAt(r.site[0], r.site[1]);
    const p = this.box && this.box.particles.find(q => q.code === r.spawn);
    if (to !== c.site && p && p.over && !this.box.mayReplace(p, g[to])) return;
    g[c.site] = r.residue.get(under); g[to] = r.spawn;
    this.sim.touch(c.site); this.sim.touch(to);
    const from = c.site; c.site = to; c.lost = false;
    this.writeBit(from); this.writeBit(to);
    if (meter !== undefined) this.add(meter, -1);
  }

  harvest() {
    const g = this.sim.grid();
    for (let i = 0; i < g.length; i++)
      for (const r of this.receipts)
        if (matches(r.cases, g[i])) { this.add(r.meter, r.n); g[i] = r.after | (g[i] & this.mask); this.sim.touch(i); break; }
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

  guard(G, b, k) {
    switch (G.kind) {
      case 'pressed': return this.pressed.has(b.code);
      case 'released': return this.released.has(b.code);
      case 'held': return this.down.has(b.code);
      case 'repeat': {
        if (this.pressed.has(b.code)) return true;
        if (!this.down.has(b.code)) return false;
        const h = k - this.down.get(b.code) - G.delay;
        return h >= 0 && h % G.interval === 0;
      }
      case 'latest': {
        const held = this.order.filter(c => G.keys.includes(c));
        return held.length > 0 && held[held.length - 1] === b.code;
      }
      case 'cooldown': return !this.lastChange.has(b.n) || k - this.lastChange.get(b.n) >= G.ticks;
      case 'all': return G.of.every(x => this.guard(x, b, k));
      case 'any': return G.of.some(x => this.guard(x, b, k));
      case 'not': return !this.guard(G.of, b, k);
    }
    throw new Error('unknown guard ' + G.kind);
  }
  cond(C) {
    switch (C.kind) {
      case 'under': { const c = this.byId.get(C.cursor); return !!c && matches(C.cases, this.sim.grid()[c.site]); }
      case 'lost': { const c = this.byId.get(C.cursor); return !!c && c.lost; }
      case 'meter': { const v = this.meters.get(C.meter); return C.op === 'le' ? v <= C.n : C.op === 'ge' ? v >= C.n : v === C.n; }
      case 'after': return this.k >= C.ticks;
      case 'all': return C.of.every(x => this.cond(x));
      case 'any': return C.of.some(x => this.cond(x));
      case 'not': return !this.cond(C.of);
    }
    throw new Error('unknown condition ' + C.kind);
  }
}

function prepCond(C) {
  if (C.kind === 'under') return { ...C, cases: prepareCases(C.cases) };
  if (C.kind === 'all' || C.kind === 'any') return { ...C, of: C.of.map(prepCond) };
  if (C.kind === 'not') return { ...C, of: prepCond(C.of) };
  return C;
}
