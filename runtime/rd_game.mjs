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
    this.updateRate = new Map((g.update_rates || []).map(([c, r]) => [BigInt(c), r]));
    this.clocked = new Set((g.clocked || []).map(BigInt));   // states with clock/2,3
    this.stamps = new Map(g.stamps.map(st => [`${st.name}|${st.dir}`, { ...st,
      cells: st.cells.map(c => ({ dx: c.dx, dy: c.dy, map: new Map(c.map.map(([a, b]) => [BigInt(a), BigInt(b)])) })) }]));
    this.sweeps = new Map(g.sweeps.map(w => [w.name, w]));
    this.shifts = new Map(g.shifts.map(h => [h.name, h]));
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
    this.scroll = g.scroll;              // {dir, speed} or null
    this.strip = g.strip && { ...g.strip, cells: g.strip.cells.map(BigInt) };
    this.gains = new Map();
    for (const x of g.gains) { if (!this.gains.has(x.action)) this.gains.set(x.action, []); this.gains.get(x.action).push(x); }
    this.bindings = g.keys.map((b, n) => ({ ...b, n }));
    this.prepGuards(this.bindings.map(b => b.guard));
    this.meterSpecs = g.meters.map(m => ({ ...m, cases: m.cases && prepareCases(m.cases) }));
    this.receipts = g.receipts.map(r => ({ ...r, map: new Map(r.map.map(([a, b]) => [BigInt(a), BigInt(b)])) }));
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
    // turns(Id): the world stops while Id's cursor is ready to act, and runs
    // to the cursor's next update after each action. The update is its cell's
    // clock event (read from the clocked kernel, to which a switching module is
    // held), or else an exponential wait at its state's action-attempt rate,
    // as an NPC of that state would update. A seeded generator draws the waits,
    // so replays are exact.
    this.turnOf = this.g.turns;
    if (this.turnOf && sim.switching && sim.canClock) sim.setKernel('clocked');
    let x = (this.seed ?? 1) >>> 0;     // mulberry32
    this.rnd = () => { x = (x + 0x6D2B79F5) >>> 0; let t = x; t = Math.imul(t ^ (t >>> 15), t | 1);
      t ^= t + Math.imul(t ^ (t >>> 7), t | 61); return ((t ^ (t >>> 14)) >>> 0) / 4294967296; };
    this.seen = new Map();            // remember/1: site -> the code last seen there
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
      cur.start = cur.site; cur.ready = true; cur.readyAt = null; cur.byRate = false; cur.unpaced = false;
      return cur;
    });
    this.byId = new Map(this.cursors.map(c => [c.id, c]));
    // the camera: a lattice position, unwrapped; it starts on the cursor with
    // a view and moves with scroll/2; seam: the last line written ahead of it
    {
      const vc = this.cursors.find(c => this.views.has(c.id)) || this.cursors[0], W = sim.w;
      this.camera = vc ? { q: vc.site % W, r: Math.floor(vc.site / W) } : { q: 0, r: 0 };
      this.viewR = this.views.size ? Math.min(...this.views.values()) : null;
      if (this.scroll) { const [dx, dy] = this.meta.world.neighbours[this.scroll.dir]; this.seam = this.lead(dx, dy); }
    }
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
    for (const ik of this.g.input_keys) this.sim.setInput(ik.input, this.down.has(ik.code) ? 1 : 0);
    // 2. act: bindings in clause order, each on the board the previous left
    let acted = false;
    for (const b of this.bindings) {
      const c = this.byId.get(b.cursor);
      if (c && !c.ready && !this.sweeps.has(b.action) && !this.shifts.has(b.action)) continue;   // waiting for its update
      if (this.guard(b.guard, b, k) && this.apply(b.cursor, b.action, b.dir)) { this.lastChange.set(b.n, k); acted = true; this.spent(c); }
    }
    for (const t of this.g.timers) if ((k + 1) % t.ticks === 0) this.apply(t.cursor, t.action, t.dir);
    // 3. simulate a tick's span; with turns(Id), not while Id's cursor is ready
    // to act, and never past its next update
    const before = this.sim.time(), tc = this.turnOf && this.byId.get(this.turnOf);
    if (!tc) this.sim.runUntil(this.t0 + (k + 1) * this.dt);
    else if (tc.unpaced) this.sim.runUntil(this.sim.time() + this.dt);   // nothing to pace by
    else if (tc.ready) { /* the world waits for the player */ }
    else this.sim.runUntil(Math.min(this.sim.time() + this.dt, tc.readyAt));
    for (const c of this.cursors) this.wake(c);
    const advanced = Number.isFinite(this.sim.time()) ? this.sim.time() - before : 0;
    if (this.scroll) this.moveCamera(advanced);
    // 4. follow, then respawn a cursor whose state calls for it
    for (const c of this.cursors) if (c.follows) this.follow(c);
    for (const r of this.respawnSpecs) this.respawn(r);
    // 5. harvest receipts, refill supplies
    if (this.receipts.length) this.harvest();
    if (this.box) this.box.advance(advanced);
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
    if (this.sweeps.has(name)) return this.sweep(this.sweeps.get(name));      // not tied to a cursor
    if (this.shifts.has(name)) return this.shift(this.shifts.get(name));
    const c = this.byId.get(cursorId); if (!c || c.lost) return false;
    const g = this.sim.grid(), i = c.site, a = g[i] & ~this.mask;
    const dir = dir0 === 'own' ? this.ownDir(name, a) : dir0;
    if (dir === null || dir === undefined) return false;
    const j = this.neighbour(i, dir), b = g[j] & ~this.mask;
    const st = this.stamps.get(`${name}|${dir}`);
    if (st) return this.stamp(c, st);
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

  // the site at offset (dx, dy) from site i, on the world's torus
  offsetSite(i, dx, dy) {
    const W = this.sim.w, H = this.sim.h, S = this.meta.world.shear || 1;
    let x = i % W + dx, y = Math.floor(i / W) + dy;
    if (S > 1) { while (y >= H) { y -= H; x += H / S; } while (y < 0) { y += H; x -= H / S; } }
    return ((y % H + H) % H) * W + ((x % W + W) % W);
  }

  // A stamp: every template cell must match, then all are written at once.
  stamp(c, st) {
    const g = this.sim.grid(), sites = st.cells.map(t => this.offsetSite(c.site, t.dx, t.dy));
    const outs = st.cells.map((t, n) => t.map.get(g[sites[n]] & ~this.mask));
    if (outs.some(o => o === undefined) || new Set(sites).size !== sites.length) return false;
    sites.forEach((i, n) => { g[i] = outs[n]; });
    if (st.move !== 'stay') c.site = this.offsetSite(c.site, st.move[0], st.move[1]);
    for (const i of sites) { this.writeBit(i); this.sim.touch(i); }
    this.writeBit(c.site);
    for (const x of this.gains.get(st.name) || []) this.add(x.meter, x.n);
    return true;
  }

  // A sweep: the action at every site, read from a copy of the board; all
  // writes to the initiating sites first, then all writes to the neighbours,
  // which win, so a group of cells translates in lockstep.
  sweep(w) {
    const g = this.sim.grid(), old = g.slice(), C = [], D = [], moved = [];
    for (let i = 0; i < old.length; i++) {
      const j = this.neighbour(i, w.dir);
      const act = this.actions.get(`${w.name}|${w.dir}|${old[i] & ~this.mask}|${old[j] & ~this.mask}`);
      if (!act) continue;
      C.push([i, act.c]); D.push([j, act.d]);
      if (act.move === 'follow') for (const c of this.cursors) if (c.site === i) moved.push([c, j]);
    }
    if (!C.length) return false;
    for (const [i, v] of C) g[i] = v;
    for (const [j, v] of D) g[j] = v;
    for (const [c, j] of moved) c.site = j;
    for (const [i] of C) { this.writeBit(i); this.sim.touch(i); }
    for (const [j] of D) { this.writeBit(j); this.sim.touch(j); }
    return true;
  }

  // A shift: row `row` rotates one cell east or west; cursors in it move along.
  shift(h) {
    const g = this.sim.grid(), W = this.sim.w, dx = this.meta.world.neighbours[h.dir][0], y = h.row;
    const old = g.slice(y * W, y * W + W);
    for (let x = 0; x < W; x++) g[y * W + ((x + dx) % W + W) % W] = old[x];
    for (const c of this.cursors) if (Math.floor(c.site / W) === y) c.site = y * W + ((c.site % W + dx) % W + W) % W;
    for (let x = 0; x < W; x++) this.sim.touch(y * W + x);
    return true;
  }

  // ---------------------------------------------------------------- turns
  // After the turn cursor acted: its next update is its cell's clock event,
  // or an exponential wait at its state's update rate; with neither, the
  // world runs on in real time.
  spent(c) {
    if (!c || c.id !== this.turnOf) return;
    const base = this.sim.grid()[c.site] & ~this.mask;
    const t = this.clocked.has(base) ? this.sim.clockAt(c.site) : null;   // a declared clock, not the kernel's default
    if (t !== null && Number.isFinite(t)) { c.ready = false; c.readyAt = t; c.byRate = false; c.unpaced = false; return; }
    const lam = this.updateRate.get(base) || 0;
    if (lam > 0) {
      c.ready = false; c.byRate = true; c.unpaced = false;
      c.readyAt = this.sim.time() - Math.log(1 - this.rnd()) / lam;
    } else c.unpaced = true;
  }
  // The update has come: the wait is over, or the cell's clock has fired (or
  // been resampled by an event there).
  wake(c) {
    if (c.ready) return;
    if (c.byRate) { if (this.sim.time() >= c.readyAt) c.ready = true; return; }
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

  // ---------------------------------------------------------------- the camera
  // scroll/2 moves it `speed` cells per unit of simulated time; with a strip,
  // each line the camera comes within R + 2 of is rewritten from the strip
  // first, so the world beyond the view keeps changing (the seam).
  lead(dx, dy) {
    const R = this.viewR ?? 0, x = dx ? this.camera.q : this.camera.r, s = dx || dy;
    // (a camera summed from many small steps lands a rounding error short of a line)
    return s > 0 ? Math.floor(x + 1e-9) + R + 2 : Math.ceil(x - 1e-9) - R - 2;
  }
  moveCamera(t) {
    const [dx, dy] = this.meta.world.neighbours[this.scroll.dir], d = this.scroll.speed * t;
    this.camera.q += dx * d; this.camera.r += dy * d;
    if (!this.strip) return;
    const to = this.lead(dx, dy), s = dx || dy;
    while (this.seam !== to) { this.seam += s; this.writeLine(this.seam, !!dx); }
  }
  writeLine(a, horizontal) {
    const g = this.sim.grid(), st = this.strip, L = st.length, u = ((a % L) + L) % L;
    for (let v = 0; v < st.across; v++) {
      const i = horizontal ? this.offsetSite(0, a, v) : this.offsetSite(0, v, a);
      g[i] = st.cells[u * st.across + v]; this.writeBit(i); this.sim.touch(i);
    }
  }
  // For drawing: the site under the camera, and the fraction of a cell it is past it.
  cameraView() {
    const q = Math.floor(this.camera.q), r = Math.floor(this.camera.r);
    return { base: this.offsetSite(0, q, r), fq: this.camera.q - q, fr: this.camera.r - r };
  }
  // A cursor outside the view's square (in screen units) around the camera.
  offscreen(c) {
    if (this.viewR === null) return false;
    const { base, fq, fr } = this.cameraView(), [dq, dr] = this.relDelta(base, c.site);
    const [sx, sy] = this.screenVec(dq - fq, dr - fr), h = this.viewR + 0.5;
    return Math.abs(sx) > h || Math.abs(sy) > h;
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
      for (const r of this.receipts) {
        const after = r.map.get(g[i] & ~this.mask);
        if (after !== undefined) { this.add(r.meter, r.n); g[i] = after | (g[i] & this.mask); this.sim.touch(i); break; }
      }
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
      case 'ray': {                     // along the binding's direction, through transparent cells
        const c = this.byId.get(b.cursor); if (!c) return false;
        const g = this.sim.grid();
        const dir = b.dir === 'own' ? this.ownDir(b.action, g[c.site] & ~this.mask) : b.dir;
        if (dir === null || dir === undefined) return false;
        let i = c.site;
        for (let s = 0; s < G.range; s++) {
          i = this.neighbour(i, dir);
          if (matches(G.cases, g[i])) return true;
          if (!this.isTransparent(g[i])) return false;
        }
        return false;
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
      case 'offscreen': { const c = this.byId.get(C.cursor); return !!c && this.offscreen(c); }
      case 'meter': { const v = this.meters.get(C.meter); return C.op === 'le' ? v <= C.n : C.op === 'ge' ? v >= C.n : v === C.n; }
      case 'after': return this.k >= C.ticks;
      case 'all': return C.of.every(x => this.cond(x));
      case 'any': return C.of.some(x => this.cond(x));
      case 'not': return !this.cond(C.of);
    }
    throw new Error('unknown condition ' + C.kind);
  }
}

Game.prototype.prepGuards = function (gs) {
  for (const G of gs) {
    if (G.kind === 'ray' && !G.prepared) { G.cases = prepareCases(G.cases); G.prepared = true; }
    if (G.of) this.prepGuards(Array.isArray(G.of) ? G.of : [G.of]);
  }
};

function prepCond(C) {
  if (C.kind === 'under') return { ...C, cases: prepareCases(C.cases) };
  if (C.kind === 'all' || C.kind === 'any') return { ...C, of: C.of.map(prepCond) };
  if (C.kind === 'not') return { ...C, of: prepCond(C.of) };
  return C;
}
