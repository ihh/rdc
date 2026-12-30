// Loader and helpers for modules produced by rdc.pl (format rd-wasm-v1).
// Works in Node and in browsers (pass bytes and meta yourself in a browser).


export async function instantiate(bytes, meta) {
  const { instance } = await WebAssembly.instantiate(bytes, {});
  return new Simulation(instance.exports, meta);
}

export class Simulation {
  // switching modules: the kernels, and the cost of an attempt (an event for
  // the tree kernels) relative to a uniformized attempt
  static KERNELS = ['uniformized', 'clocked', 'sum', 'direct'];
  static HYSTERESIS = 1.5;
  // r/6 clocks attempt at the sum of their direction bounds; false forces the
  // older rate, deg times the alternative's bond bound, for comparison
  // (spec/rate-budget.md; see configure)
  static TIGHT_DIRECTIONS = true;
  // site reactions under the clocked kernel: a class attempts its site at its
  // own site bound for its key value (clocks.classes[k].site_bounds); false
  // forces the module's largest, clocks.site_bound, on every class, the older
  // rate (tests/test_site_bounds.mjs, tools/rate_budget.mjs --global-site)
  static CLASS_SITE_BOUNDS = true;
  constructor(x, meta) {
    this.x = x; this.meta = meta; this.M = x.bound();
    this.attempts = 0; this.events = 0;
    this.clocked = !!meta.clocks;          // per-cell gamma clocks (event-driven kernel)
    // Switching modules (meta.kernel.kind "switching") carry both kernels;
    // this.kernel is 'auto' (choose by the measured ratio), 'clocked' or
    // 'uniformized' (setKernel). this.clocked then says which one runs.
    this.switching = meta.kernel?.kind === 'switching';
    this.kernel = 'auto'; this.switches = 0; this.active = 'clocked';
    // the kernel keeps the global time: time-dependent rates, or random gaps
    // between attempts (anything but --epoch-batch=0)
    this.timed = (meta.time_rates || []).length > 0 || (meta.epochs && meta.epochs !== 'mean');
    // site reactions (tally/2): the uniformized, direct and clocked kernels
    // run them, not the sum kernel
    this.sites = !!meta.site_reactions;
    // a state wider than 64 bits takes several words (meta.cell_words): the
    // grid holds them in planes, word 0 of every cell, then word 1, and so on
    this.words = meta.cell_words || 1;
  }
  configure(w, h, topology) {
    if (w < 3 || h < 3) throw RangeError('grid must be at least 3x3');
    // a switching module keeps to its uniformized kernel on larger grids
    if (this.switching) { this.canClock = w * h <= (1 << 20); this.clocked = this.canClock; this.active = this.clocked ? 'clocked' : 'uniformized'; }
    if (this.clocked && w * h > (1 << 20)) throw RangeError('clocked models support at most 2^20 cells');
    // A module is compiled for one world (its neighbour table and directions);
    // the topology argument, if given, must name it.
    if (topology && topology !== this.meta.world.name)
      throw RangeError(`this module was compiled for the ${this.meta.world.name} world`);
    const N = this.meta.world.shear;
    if (N && h % N) throw RangeError(`the ${this.meta.world.name} world needs a height divisible by ${N} (sheared vertical wrap)`);
    // clocks: times padded to 4^k, a 64-byte level table, internal levels (< 4^k/3 nodes)
    let p4 = 1; while (p4 < w * h) p4 *= 4;
    // the direct kernel's bond totals follow the leaves: 8 deg bytes per cell
    const bonds = this.switching && this.x.run_direct ? 8 * this.meta.world.degree * w * h + 64 + (this.sites ? 8 * w * h : 0) : 0;   // (and the site rates)
    const trees = this.clocked || (this.switching && this.canClock);
    let need = this.x.grid_ptr() + 8 * this.words * w * h + (trees ? 8 * p4 + 64 + 16 * Math.ceil(p4 / 3) + 64 + bonds : 0);
    // a spike basis: the next board is built in scratch memory after everything else
    if (this.meta.sweep) { this.sweepPtr = Math.ceil(need / 8) * 8; need = this.sweepPtr + 8 * w * h; }
    // key and idle indicators (key/2, idle/1 in rates): a mask per site, its
    // address in the module's slot (bit 0 a cursor is there, bit k + 1 key k
    // held, bit k + 16 key k tapped and latched; meta.indicators.keys)
    if (this.meta.indicators) { this.kappaPtr = Math.ceil(need / 8) * 8; need = this.kappaPtr + 4 * w * h; }
    if (this.meta.cursors) { this.curPtr = Math.ceil(need / 8) * 8; need = this.curPtr + 4 * w * h; }
    // declared clocks: a byte per cell, 0 while its delay runs, 1 once armed
    // (its address in the module's slot)
    this.armedPtr = 0;
    if (this.meta.clocks && this.meta.clocks.armed_slot) { this.armedPtr = Math.ceil(need / 8) * 8; need = this.armedPtr + w * h; }
    // r/6 clocks: a direction table per class (16 bytes per direction)
    // (latest-held keys, meta.clocks.key_values > 1: a record, and a table,
    // per class and key value)
    if (this.meta.clocks && this.meta.clocks.classes.some(c => c.dir_bounds)) { this.dirTabPtr = Math.ceil(need / 8) * 8; need = this.dirTabPtr + 16 * this.meta.world.degree * this.meta.clocks.classes.length * (this.meta.clocks.key_values || 1); }
    // (scratch, below, starts past all of this)
    this.memEnd = Math.ceil(need / 8) * 8;
    const have = this.x.memory.buffer.byteLength;
    if (need > have) this.x.memory.grow(Math.ceil((need - have) / 65536));
    if (this.armedPtr) {
      new Uint32Array(this.x.memory.buffer, this.meta.clocks.armed_slot, 1)[0] = this.armedPtr;
      new Uint8Array(this.x.memory.buffer, this.armedPtr, w * h).fill(0);
    }
    if (this.meta.indicators) {
      new Uint32Array(this.x.memory.buffer, this.meta.indicators.slot, 1)[0] = this.kappaPtr;
      new Uint32Array(this.x.memory.buffer, this.kappaPtr, w * h).fill(0);
    }
    if (this.meta.cursors) {
      new Uint32Array(this.x.memory.buffer, this.meta.cursors.cur_slot, 1)[0] = this.curPtr;
      new Uint32Array(this.x.memory.buffer, this.curPtr, w * h).fill(0);
      new Int32Array(this.x.memory.buffer, this.meta.cursors.pos, this.meta.cursors.slots).fill(-1);
      new Float64Array(this.x.memory.buffer, this.meta.cursors.term_gains, this.meta.cursors.slots * this.meta.gains.meters.length).fill(0);
    }
    this.sites0 = null;
    this.x.configure(w, h, 0);
    this.w = w; this.h = h; this.deg = this.meta.world.degree;
    this.attempts = 0; this.events = 0;
    if (this.clocked) {
      // Per-class clock parameters depend on the degree. Every class attempts
      // like the Markov chain's thinning: gaps of mean 1/(deg*M_alt), lam =
      // M_alt the scale of u. A class with a clock declared (rd_clock) is
      // flagged: entering its state starts a gamma delay of the declared mean
      // (auto: 1/(deg*M_alt)), and it attempts only once armed
      const base = this.x.clock_params_ptr(), f = new Float64Array(this.x.memory.buffer);
      // site reactions: a cell also attempts its site at M_s, its class's
      // site bound for its key value (c.site_bounds; the module's largest,
      // site_bound, in a module without them), so its attempts come at
      // deg M_alt + M_s, a share M_s / (deg M_alt + M_s) of them site
      // attempts, each firing outcome c with probability s_c / M_s (the
      // class's entry at site_prob_ptr: that share, the pair scale, M_s)
      const SM = this.meta.clocks.site_bound || 0, spp = this.meta.clocks.site_prob_ptr;
      // Latest-held keys (spec section H): a cursor's key state is one value
      // L, and each class has a record per value, record k NV + v, with its
      // bounds for that value (c.key_bounds[v]: the class's alt_bound and
      // dir_bounds when the indicators are as at v). The kernel reads the
      // record of a cell's class and its site's key value; a declared
      // clock's delay and an auto mean are the class's, whatever the value.
      const NV = this.meta.clocks.key_values || 1, u32 = new Uint32Array(this.x.memory.buffer);
      this.meta.clocks.classes.forEach((c0, k0) => { for (let v = 0; v < NV; v++) {
        const kb = NV > 1 && c0.key_bounds ? c0.key_bounds[v] : c0, k = k0 * NV + v;
        const c = { ...c0, alt_bound: kb.alt_bound, dir_bounds: kb.dir_bounds };
        if (NV > 1) u32[(base + 32 * k + 16) / 4] = c0.gamma_base || 0;
        // a class with no outgoing hazard (bound 0) never acts: infinite gaps.
        // With r/6 a cell attempts its bonds at the sum of its direction
        // bounds B_d, choosing bond d with probability B_d / sum B and
        // thinning against B_d, so an outcome of rate r fires at rate
        // sum B * (B_d / sum B) * (r / B_d) = r, the law of every other
        // attempt rate. Each B_d is at most the alternative's bond bound, so
        // this is never more than deg times it, the rate without directions
        // (TIGHT_DIRECTIONS false forces that one). An auto clock mean keeps
        // the latter's gap: it is part of the law, not an attempt rate.
        // (an auto clock mean keeps the module's site bound: the delay's law
        // reads no attempt rate)
        const SMc = Simulation.CLASS_SITE_BOUNDS && c0.site_bounds ? c0.site_bounds[NV > 1 ? v : 0] : SM;
        const loose = this.deg * c.alt_bound, loose0 = this.deg * c0.alt_bound, gap0 = loose0 + SM > 0 ? 1 / (loose0 + SM) : Infinity;
        const pairRate = Simulation.TIGHT_DIRECTIONS && c.dir_bounds ? c.dir_bounds.reduce((x, y) => x + y, 0) : loose, rate = pairRate + SMc;
        const gapPair = c.alt_bound > 0 && pairRate > 0 ? 1 / pairRate : Infinity;
        const gap = rate > 0 ? 1 / rate : Infinity;
        const mean = c.delay ? (c.mean ?? gap0) : gap;
        if (spp) { f[spp / 8 + 4 * k] = rate > 0 ? SMc / rate : 0; f[spp / 8 + 4 * k + 1] = gapPair === Infinity ? 0 : c.alt_bound; f[spp / 8 + 4 * k + 2] = SMc; }
        // r/6: each direction's bound; the sum over the cell's bonds is its
        // total bound (else deg times the alternative's bond bound)
        const dirB = c.dir_bounds, total = dirB ? dirB.reduce((x, y) => x + y, 0) : this.deg * c.alt_bound;
        f[(base + 32 * k) / 8] = gap === Infinity ? 0 : 1 / (this.deg * gap);   // (the attempt rate per bond, site included)
        f[(base + 32 * k) / 8 + 1] = mean;
        new Uint32Array(this.x.memory.buffer)[(base + 32 * k + 20) / 4] = c.delay ? 1 : 0;
        // the direction table (r/6): bond d with probability B_d / total, u
        // on [0, B_d / (gap * total)); the last direction with weight takes
        // the rounding
        if (this.dirTabPtr) {
          const t = this.dirTabPtr + 16 * this.deg * k, tf = new Float64Array(this.x.memory.buffer, t, 2 * this.deg);
          let cum = 0; const last = dirB ? dirB.reduce((j, b, d) => b > 0 ? d : j, 0) : this.deg - 1;
          for (let d = 0; d < this.deg; d++) {
            const b = dirB ? dirB[d] : c.alt_bound;
            cum += total > 0 ? b / total : 1 / this.deg;
            tf[2 * d] = d >= last ? 2 : cum;
            tf[2 * d + 1] = gapPair === Infinity || total === 0 ? 0 : b / (gapPair * total);
          }
          new Uint32Array(this.x.memory.buffer)[(base + 32 * k + 24) / 4] = t;
        }
      } });
      this.clocksReady = false;
    }
    // uniformized time with mean steps: tBase + (attempts - aBase) / (cells deg M)
    this.tBase = 0; this.aBase = 0; this.checked = false; this.sinceCheck = 0;
    this.tree = null; this.rateEvents = 0; this.rateTime = 0; this.sliceEvents = 0; this.sliceTime = 0;
  }
  // Clocked models: (re)sample every cell's clock from now. run() does this
  // automatically the first time after configure(); call it after rewriting
  // the grid, or touch(i) after changing single cells.
  touch(i) {
    if (this.wake()) return;
    if (this.switching) { if (this.tree === 'clocked') this.x.touch(i); else this.tree = null; }
    else if (this.clocked && this.clocksReady) this.x.touch(i);
  }
  // An idle board has time +inf. A cell written then starts the clock again
  // from the time the board was last known to be running, and every clock is
  // resampled on the next run. Returns true if the board was idle.
  wake() {
    if (!(this.clocked || this.timed) || Number.isFinite(this.x.now())) return false;
    this.setTime(this.idleFrom ?? 0);
    this.tree = null; this.clocksReady = false;
    return true;
  }
  seed(s) { this.x.seed(BigInt.asUintN(64, BigInt(s))); }
  // The grid as an array of BigInt codes: the module's memory itself for a
  // state of one word, a view that puts the words together for a wider one
  // (wideGrid, below).
  grid() {
    if (this.words === 1) return new BigUint64Array(this.x.memory.buffer, this.x.grid_ptr(), this.w * this.h);
    return wideGrid(this.x.memory, this.x.grid_ptr(), this.w * this.h, this.words);
  }
  // The grid's bytes (every plane), and the inverse, for saving a board.
  gridBytes() { return new Uint8Array(this.x.memory.buffer, this.x.grid_ptr(), 8 * this.words * this.w * this.h).slice(); }
  setGridBytes(bytes) { new Uint8Array(this.x.memory.buffer, this.x.grid_ptr(), bytes.length).set(bytes); }
  // n attempts; returns accepted (state-changing or identity) events
  run(n) {
    if (!this.switching) {
      if (this.clocked && !this.clocksReady) this.initClocks();
      const t0 = this.clocked ? this.x.now() : 0;
      const e = this.x.run(n); this.attempts += n; this.events += e;
      if (this.clocked && Number.isFinite(t0) && !Number.isFinite(this.x.now())) this.idleFrom = t0;
      return e;
    }
    // switching: the kernel is chosen again after each slice of attempts
    // (sliceLength), counted across calls (run(1) in a loop must not measure
    // every attempt)
    let e = 0;
    while (n > 0) {
      const slice = this.sliceLength();
      this.maybeChoose();
      const m = Math.min(n, slice - this.sinceCheck);
      this.sinceCheck += m;
      const k = this.active;
      if (k !== 'uniformized' && this.tree !== k) {      // build the tree this kernel uses
        if (k === 'clocked') this.x.clock_init(); else if (k === 'sum') this.x.sum_init(); else this.x.direct_init();
        this.tree = k;
      }
      const t0 = this.time();
      const ek = k === 'uniformized' ? this.x.run_uniform(m) : k === 'clocked' ? this.x.run(m)
               : k === 'sum' ? this.x.run_sum(m) : this.x.run_direct(m);
      this.attempts += m; n -= m; e += ek;
      // events per unit time over the current slice (the same law under
      // every kernel): the direct kernel's attempt rate
      if (Number.isFinite(t0) && !Number.isFinite(this.time())) this.idleFrom = t0;
      const dt = this.time() - t0;
      if (dt > 0 && Number.isFinite(dt)) { this.sliceEvents += ek; this.sliceTime += dt; }
    }
    this.events += e; return e;
  }
  // Run until time() >= T. The event-driven kernels (switching modules, and
  // modules with clock/2,3) stop exactly at T: set_stop makes the kernel leave
  // the first event past T pending, with its time unchanged, so time() is then
  // T, the grid is the state at T, and the law does not depend on where the
  // slices fall. Otherwise slices are sized from the current attempt rate and
  // may overshoot by part of one. Returns the events.
  // With a spike basis, the site reactions' coefficients on it act on every
  // cell at once at each multiple of its period (on the old board); between
  // spikes the rest runs.
  runUntil(T) {
    if (!this.meta.sweep) return this.runEvents(T);
    const P = this.meta.sweep.period;
    let e = 0;
    for (;;) {
      const next = (Math.floor(this.time() / P + 1e-9) + 1) * P;
      if (next > T) return e + this.runEvents(T);
      e += this.runEvents(next);
      if (!this.clocked && !this.timed) { this.tBase = next; this.aBase = this.attempts; }   // (exactly at the sweep)
      e += this.sweep();
    }
  }
  // One spike now: the number of cells that changed. Event-driven kernels
  // rebuild their trees from the new board.
  sweep() {
    const n = this.x.sweep(this.sweepPtr, 0);
    this.clocksReady = false; this.tree = null;
    if (this.clocked && !this.switching) this.initClocks();
    this.events += n; return n;
  }
  runEvents(T) {
    let e = 0;
    const cells = this.w * this.h;
    if (this.x.set_stop) this.x.set_stop(T);
    try {
      while (this.time() < T) {
        if (this.switching) this.maybeChoose();       // size the slice for the kernel that will run it
        // no rule can ever fire (bound 0): uniformized time would not advance
        if (!this.clocked && !this.timed && !(this.M > 0)) { this.tBase = T; this.aBase = this.attempts; break; }
        const rate = !this.clocked ? cells * this.deg * this.M
                   : this.switching ? this.deg * this.x.class_load() : cells * this.deg * this.M;
        // an event kernel ends exactly at T, so one slice of any length will do
        const n = this.x.set_stop && this.clocked ? cells
                : Math.max(1, Math.min(cells, Math.round((T - this.time()) * rate)));
        e += this.run(n);
      }
    } finally { if (this.x.set_stop) this.x.set_stop(Infinity); }
    if (!Number.isFinite(this.time()) && Number.isFinite(T)) this.idleFrom = T;  // nothing happened after T
    return e;
  }
  // 'auto' or one kernel: 'uniformized', 'clocked', 'sum', 'direct'
  // (switching modules only)
  setKernel(k) {
    if (!['auto', ...Simulation.KERNELS].includes(k)) throw RangeError(`unknown kernel ${k}`);
    if (k !== 'auto' && k !== 'uniformized' && !this.canClock) throw RangeError(`the ${k} kernel supports at most 2^20 cells`);
    if (k === 'direct' && !this.x.run_direct) throw RangeError('no direct kernel in this module (dir/3)');
    if (this.sites && k === 'sum') throw RangeError('site reactions run on the uniformized, direct and clocked kernels, not sum');
    this.kernel = k; this.checked = false;
  }
  // Rebuild the active kernel's structure from the grid on the next run
  // (after the grid was rewritten).
  initClocks() { this.tree = null; this.clocksReady = true; if (!this.switching && this.clocked) this.x.clock_init(); }
  // Expected cost per unit of simulated time of each kernel, in uniformized
  // attempts: the attempt rate (cells deg M; deg sum M_s for the per-state
  // bounds; for the direct kernel the event rate, measured over the last
  // slice, which is the same under every kernel) times the cost of one attempt
  // (one event for the direct kernel) relative to a uniformized one, taken
  // from the module's certificates. Measured costs follow the certificates'
  // ratios to within a factor of about 2 for the clocked and direct kernels
  // (tools/kernel_bench.mjs). The sum tree makes the same attempts as the
  // clocked kernel at 1.4 to 1.6 times the cost on every bundled model, so
  // 'auto' never takes it. Costs are fixed, not wall-clock timings, so a seed
  // gives one trajectory.
  kernelCosts() {
    const cells = this.w * this.h, L = this.x.class_load(), k = this.meta.kernel, u = k.uniformized_worst_case;
    const c = { uniformized: cells * this.deg * this.M };
    if (this.canClock) {
      c.clocked = k.clocked_worst_case / u * this.deg * L;
      if (this.x.run_direct && k.direct_worst_case && this.rateTime > 0)
        c.direct = k.direct_worst_case / u * this.rateEvents / this.rateTime;
      this.sliceEvents = 0; this.sliceTime = 0;
    }
    return c;
  }
  // Attempts between choices: 16 per cell under the uniformized kernel, 2 per
  // cell under the event-driven ones, whose attempts cost 5 to 40 times more,
  // so that measuring (one pass over the cells) stays a small share either way.
  sliceLength() { return (this.active === 'uniformized' ? 16 : 2) * this.w * this.h; }
  maybeChoose() {
    if (!this.checked || this.sinceCheck >= this.sliceLength()) {
      if (this.sliceTime > 0) { this.rateEvents = this.sliceEvents; this.rateTime = this.sliceTime; }
      this.chooseKernel(); this.sinceCheck = 0;
    }
  }
  chooseKernel() {
    let want = this.active;
    if (this.kernel !== 'auto') want = this.kernel;
    else {
      const c = this.kernelCosts();
      const best = Object.keys(c).reduce((a, b) => c[a] <= c[b] ? a : b);
      // switch when the best is cheaper than the current one by the hysteresis factor
      if (!this.checked || !(this.active in c) || c[best] * Simulation.HYSTERESIS < c[this.active]) want = best;
    }
    this.checked = true;
    if (want === this.active) return;
    const t = this.time();
    this.x.set_now(t); this.tBase = t; this.aBase = this.attempts;
    this.active = want; this.clocked = want !== 'uniformized';
    if (this.active !== 'uniformized') this.tree = null;   // rebuilt from the grid, from time t
    this.switches++;
  }
  // Physical time: event time for clocked models, else the kernel's clock,
  // except with constant rates and mean steps (--epoch-batch=0), where it is
  // attempts / (oriented bonds * M)
  time() {
    if (this.clocked || this.timed) return this.x.now();
    return this.M > 0 ? this.tBase + (this.attempts - this.aBase) / (this.w * this.h * this.deg * this.M) : this.tBase;
  }
  // A site's indicator mask (see configure), read and written by the game
  // layer between slices; the kernel releases latches and moves a mask with
  // its cursor (move/1) during them.
  //
  // Keys are either independent (meta.indicators.mode "independent": bit
  // k + 1 key k held, bit k + 16 key k latched, any number at once) or, by
  // default, latest-held ("latest"): the key state of a cursor is one key L,
  // the most recently pressed of those active, or none. Then bit 0 is a
  // cursor, bits 1 to 15 hold L alone (bit k + 1), bits 16 to 30 the key
  // that becomes latest once the latches are released (bit k + 16, the
  // latest held key; none if none is held) and bit 31 says latches are
  // pending (latestMask builds such a mask). key(K, G) reads bit k + 1, so
  // G = [L = K]. The key value of a mask is 0 (no cursor), 1 (a cursor, no
  // key) or k + 2 (keyValue). Under the clocked kernel each cell attempts at
  // its class's bound for its site's key value, so a mask whose key value
  // changes between slices reschedules the cell there (rekey: an armed cell
  // draws a fresh exponential gap at the new rate; a waiting one keeps its
  // delay).
  indicators(i) { return new Uint32Array(this.x.memory.buffer, this.kappaPtr, this.w * this.h)[i]; }
  setIndicators(i, mask) {
    const a = new Uint32Array(this.x.memory.buffer, this.kappaPtr, this.w * this.h), old = a[i];
    a[i] = mask >>> 0;
    if (this.x.rekey && keyValue(old) !== keyValue(mask >>> 0)) this.rekey(i);
  }
  // the cell at site i has a new key value: reschedule its clock from now
  // (clocked kernel only; nothing to do before the clocks are first drawn,
  // which reads every mask)
  rekey(i) {
    if (!this.clocked || !this.clocksReady) return;
    if (this.wake()) return;
    this.x.rekey(i);
  }

  // All outcomes for an ordered pair, as [c, d, rate] with BigInt codes
  // (enumerate writes them past the grid: a rate, C's words, D's words).
  outcomes(a, b) {
    const base = this.scratch(), K = this.words, E = 1 + 2 * K;
    const n = this.withCells(a, b, (a0, b0) => this.x.enumerate(a0, b0, base));
    const f = new Float64Array(this.x.memory.buffer, base, n * E);
    const u = new BigUint64Array(this.x.memory.buffer, base, n * E);
    const word = (i, o) => { let v = 0n; for (let w = K - 1; w >= 0; w--) v = (v << 64n) | u[E * i + o + w]; return v; };
    const res = [];
    for (let i = 0; i < n; i++) res.push([word(i, 1), word(i, 1 + K), f[E * i]]);
    return res;
  }
  // The outcomes of states a and b on a bond in direction d, their rates
  // read with the key and idle indicators that `mask` gives a's site (so at
  // its key value): [c, d, rate] as outcomes() gives them. Latest-held-key
  // modules only: set_site points the rates' indicators at site 0, whose
  // mask stands in for the while and is restored. The game layer asks
  // whether a tap can act (Game.tapUsable), tools/fast_census.mjs what a
  // cell's attempts fire at its key value.
  pairOutcomes(a, b, d, mask) {
    const k = new Uint32Array(this.x.memory.buffer, this.kappaPtr, this.w * this.h), old = k[0];
    k[0] = mask >>> 0; this.x.set_site(0);
    try { return this.outcomes(a, BigInt(b) | (this.meta.directional ? BigInt(d) << 61n : 0n)); }   // (b's direction bits, r/6)
    finally { new Uint32Array(this.x.memory.buffer, this.kappaPtr, this.w * this.h)[0] = old; }
  }
  // the same for the bond from site i to site j as the board stands
  bondOutcomes(i, j, d, mask) { const g = this.grid(); return this.pairOutcomes(g[i], g[j], d, mask); }
  // The direct kernel's total rate of a pair (pair_total).
  pairTotal(a, b) { return this.withCells(a, b, (a0, b0) => this.x.pair_total(a0, b0)); }
  // Calls the module with A and B: word 0 of each as an argument (signed),
  // and for a wide state their other words in the module's scratch cells
  // (meta.wide.cells_in), which set_cells points the module at; afterwards
  // the module is pointed back at the grid's planes.
  withCells(a, b, f) {
    a = BigInt(a); b = BigInt(b);
    if (this.words === 1) return f(BigInt.asIntN(64, a), BigInt.asIntN(64, b));
    const K = this.words, at = this.meta.wide.cells_in, u = new BigUint64Array(this.x.memory.buffer, at, 2 * K);
    for (let w = 0; w < K; w++) { u[w] = BigInt.asUintN(64, a >> BigInt(64 * w)); u[K + w] = BigInt.asUintN(64, b >> BigInt(64 * w)); }
    this.x.set_cells(at + 8, at + 8 * K + 8, 8);
    try { return f(BigInt.asIntN(64, a), BigInt.asIntN(64, b)); }
    finally { this.x.set_cells(0, 0, 8 * (this.w || 0) * (this.h || 0)); }
  }
  // What reactions with gain(Meter, N) have added since the last call
  // (counters in module memory, written by the kernel when such an outcome
  // fires), as {meter: total}; the counters are cleared.
  takeGains() {
    const gm = this.meta.gains, out = {};
    if (!gm || !gm.meters.length) return out;
    const f = new Float64Array(this.x.memory.buffer, gm.offset, gm.meters.length);
    gm.meters.forEach((m, k) => { if (f[k]) out[m] = f[k]; f[k] = 0; });
    return out;
  }
  // Terminals' cursors (meta.cursors, with reaction effects gain/2, swap,
  // remove/1): the cursor map (slot + 1 at a site, 0 none) and each slot's
  // site (-1 none, -2 removed by a reaction). The game layer places and
  // clears cursors between slices; reactions move and remove them during
  // them. Without cursor effects a cursor never moves in a slice, and these
  // are no-ops beyond the record kept here.
  cursorView() {
    const c = this.meta.cursors;
    return c && { map: new Uint32Array(this.x.memory.buffer, this.curPtr, this.w * this.h), pos: new Int32Array(this.x.memory.buffer, c.pos, c.slots) };
  }
  // Put slot's cursor on site i; false if another cursor is there.
  placeCursor(slot, i) {
    const v = this.cursorView();
    if (!v) { this.sites0 ??= new Map(); if ([...this.sites0.values()].includes(i)) return false; this.sites0.set(slot, i); return true; }
    if (v.map[i] && v.map[i] !== slot + 1) return false;
    if (v.pos[slot] >= 0) v.map[v.pos[slot]] = 0;
    v.map[i] = slot + 1; v.pos[slot] = i;
    return true;
  }
  // Take slot's cursor off the board (by the terminal; -1, not -2).
  clearCursor(slot) {
    const v = this.cursorView();
    if (!v) { if (this.sites0) this.sites0.delete(slot); return; }
    if (v.pos[slot] >= 0) v.map[v.pos[slot]] = 0;
    v.pos[slot] = -1;
  }
  // slot's site: a site, -1 (none) or -2 (a reaction removed it)
  cursorSite(slot) {
    const v = this.cursorView();
    if (!v) return this.sites0 && this.sites0.has(slot) ? this.sites0.get(slot) : -1;
    return v.pos[slot];
  }
  // the slot whose cursor is on site i, or -1
  cursorAtSite(i) {
    const v = this.cursorView();
    if (!v) { if (this.sites0) for (const [k, s] of this.sites0) if (s === i) return k; return -1; }
    return v.map[i] - 1;
  }
  // What gain/2 has added to slot's meters since the last call, as {meter:
  // total}; cleared.
  takeTerminalGains(slot) {
    const c = this.meta.cursors, gm = this.meta.gains, out = {};
    if (!c || !gm || !gm.meters.length) return out;
    const n = gm.meters.length, f = new Float64Array(this.x.memory.buffer, c.term_gains + 8 * n * slot, n);
    gm.meters.forEach((m, k) => { if (f[k]) out[m] = f[k]; f[k] = 0; });
    return out;
  }
  // The time of site i's next clock event under the clocked kernel (its leaf
  // in the event tree), building the tree if need be; null when the clocked
  // kernel is not the one running (a switching module on another kernel, or a
  // module without one). Infinity: the cell's clock never fires.
  clockAt(i) {
    if (!this.x.clock_at) return null;
    if (this.switching) {
      if (this.active !== 'clocked') return null;
      if (this.tree !== 'clocked') { this.x.clock_init(); this.tree = 'clocked'; }
    } else if (!this.clocksReady) this.initClocks();
    return this.x.clock_at(i);
  }
  // Site i's pending clock event, read without building a tree or drawing a
  // random number, so that reading it changes no trajectory (the viewer
  // times its animations by it). null unless the clocked kernel runs with
  // its event tree built; else {at, delay, armed, gap}: at, the time of the
  // cell's next event (Infinity: never); delay, whether its state has a
  // clock declared; armed, whether that clock's delay is over (true
  // without one); gap, the mean of the exponential wait between its
  // attempts once armed (1 / its attempt rate; Infinity if it never
  // attempts). For a waiting cell, `at` is the end of its delay, when it
  // arms; its first attempt follows an exponential gap of mean `gap`.
  pendingClock(i) {
    if (!this.x.clock_at || !this.meta.clocks) return null;
    if (this.switching ? this.active !== 'clocked' || this.tree !== 'clocked' : !this.clocked || !this.clocksReady) return null;
    const n = this.w * this.h; if (!(i >= 0 && i < n)) return null;
    const g = this.grid(), cls = this.withCells(g[i], g[i], a => this.x.clock_class(a)), c = this.meta.clocks.classes[cls];
    if (!c) return null;
    const NV = this.meta.clocks.key_values || 1, v = NV > 1 && this.kappaPtr ? keyValue(this.indicators(i)) : 0;
    const rate = new Float64Array(this.x.memory.buffer)[(this.x.clock_params_ptr() + 32 * (cls * NV + v)) / 8];
    const armed = !c.delay || !this.armedPtr || new Uint8Array(this.x.memory.buffer, this.armedPtr, n)[i] === 1;
    return { at: this.x.clock_at(i), delay: !!c.delay, armed, gap: rate > 0 ? 1 / (this.deg * rate) : Infinity };
  }
  // Set the global clock (for tests of time-dependent rates).
  setTime(t) { this.x.set_now(t); if (this.switching) { this.tBase = t; this.aBase = this.attempts; } }
  attempt(a, b, u) {
    const fired = this.withCells(a, b, (a0, b0) => this.x.attempt(a0, b0, u));
    if (!fired) return null;
    const m = new BigUint64Array(this.x.memory.buffer, 0, 2);
    if (this.words === 1) return [m[0], m[1]];
    // (a wide state: the outcome's other words in scratch, meta.wide)
    const K = this.words, wc = new BigUint64Array(this.x.memory.buffer, this.meta.wide.out_c, 2 * (K - 1));
    let c = 0n, d = 0n;
    for (let w = K - 1; w >= 1; w--) { c = (c << 64n) | wc[w - 1]; d = (d << 64n) | wc[K - 1 + w - 1]; }
    return [(c << 64n) | m[0], (d << 64n) | m[1]];
  }
  // (past the grid and everything configure placed after it: the event
  // trees, indicator masks, cursors, armed bytes and direction tables)
  scratch() {
    const cells = (this.w || 0) * (this.h || 0);
    const base = Math.max(this.x.grid_ptr() + 8 * this.words * cells, this.memEnd || 0);
    const need = base + 8 * (1 + 2 * this.words) * 4096;
    const have = this.x.memory.buffer.byteLength;
    if (need > have) this.x.memory.grow(Math.ceil((need - have) / 65536));
    return base;
  }
}

// A wide state's grid as an array of BigInt codes: indexing reads and
// writes every word of a cell (each plane holds one word of every cell);
// length, fill, set, slice, iteration and the usual array methods work.
export function wideGrid(memory, ptr, n, words) {
  const planes = Array.from({ length: words }, (_, w) => new BigUint64Array(memory.buffer, ptr + 8 * n * w, n));
  const get = i => { let v = 0n; for (let w = words - 1; w >= 0; w--) v = (v << 64n) | planes[w][i]; return v; };
  const put = (i, v) => { v = BigInt(v); for (let w = 0; w < words; w++) { planes[w][i] = BigInt.asUintN(64, v); v >>= 64n; } };
  const all = () => Array.from({ length: n }, (_, i) => get(i));
  const methods = {
    length: n, words,
    fill(v, a = 0, b = n) { for (let i = a; i < b; i++) put(i, v); return proxy; },
    set(src, off = 0) { for (let i = 0; i < src.length; i++) put(off + i, src[i]); },
    slice(a = 0, b = n) { const out = []; for (let i = a; i < Math.min(b, n); i++) out.push(get(i)); return out; },
    *[Symbol.iterator]() { for (let i = 0; i < n; i++) yield get(i); },
  };
  const proxy = new Proxy(methods, {
    get(t, p) {
      if (typeof p === 'string' && p.length && p.charCodeAt(0) >= 48 && p.charCodeAt(0) <= 57) return get(+p);
      if (p in t) return t[p];
      const f = Array.prototype[p];
      return typeof f === 'function' ? (...args) => f.apply(all(), args) : undefined;
    },
    set(t, p, v) {
      if (typeof p === 'string' && p.length && p.charCodeAt(0) >= 48 && p.charCodeAt(0) <= 57) { put(+p, v); return true; }
      t[p] = v; return true;
    },
  });
  return proxy;
}

// Latest-held keys (Simulation.setIndicators): the mask for a cursor whose
// latest key is index L (or -1 for none), whose latest held key, once the
// latches are released, is index H (or -1), with latches pending or not.
export function latestMask(L, H = L, latched = false) {
  let m = 1;
  if (L >= 0) m |= 1 << (L + 1);
  if (latched) { m |= 1 << 31; if (H >= 0) m |= 1 << (H + 16); }
  return m >>> 0;
}
// the key value of a latest-held mask: 0 no cursor, 1 a cursor and no key,
// k + 2 key k latest
export function keyValue(m) {
  const x = m & 0xFFFE;
  return x ? 31 - Math.clz32(x & -x) + 1 : m & 1;
}

// Decode a state code to a Prolog-like term string using meta.cell_type.
export function decode(ct, code) {
  code = BigInt.asUintN(Math.max(64, ct.width || 0), BigInt(code));
  const tagMask = (1n << BigInt(ct.tag_width)) - 1n;
  const alt = ct.alts[Number(code & tagMask)];
  if (!alt) return '?';
  let s = alt.skeleton;
  for (const f of alt.fields) {
    const shift = BigInt(ct.tag_width + f.offset);
    if (f.sub) {
      const v = decode(f.sub, code >> shift);
      s = s.split(f.holes[0]).join(v);
    } else {
      const j = Number((code >> shift) & ((1n << BigInt(f.width)) - 1n));
      f.holes.forEach((h, k) => { s = s.split(h).join(f.tuples[j][k]); });
    }
  }
  return s;
}

// What encode and randomState work out about a type is kept beside it, never
// on it: the pages compare and hash meta.cell_type as JSON.
const skeletons = new WeakMap(), counts = new WeakMap();
function skeletonOf(alt) {
  let t = skeletons.get(alt);
  if (!t) skeletons.set(alt, t = parseTerm(alt.skeleton));
  return t;
}

// The code of a state given as text, as decode writes it (null if the text
// is no state of the type), without listing the type's states: the text and
// each alternative's skeleton are parsed as terms and matched, each hole
// taking the subterm at its place, and each field's code found from its
// holes (a tuple's index, or the code of a nested type).
export function encode(ct, text) {
  const t = typeof text === 'string' ? parseTerm(text) : text;
  if (!t) return null;
  for (let tag = 0; tag < ct.alts.length; tag++) {
    const alt = ct.alts[tag];
    const holes = new Map();
    if (!matchTerm(skeletonOf(alt), t, holes)) continue;
    let code = BigInt(tag), ok = true;
    for (const f of alt.fields) {
      const shift = BigInt(ct.tag_width + f.offset);
      let v;
      if (f.sub) { const c = encode(f.sub, holes.get(f.holes[0])); if (c === null) { ok = false; break; } v = c; }
      else {
        const want = f.holes.map(h => termText(holes.get(h)));
        const j = f.tuples.findIndex(tp => tp.every((x, k) => x === want[k]));
        if (j < 0) { ok = false; break; }
        v = BigInt(j);
      }
      code |= v << shift;
    }
    if (ok) return code;
  }
  return null;
}
// a term's text parsed: { f, args } (args empty for an atom or number)
function parseTerm(s) {
  let i = 0;
  const term = () => {
    let j = i;
    while (i < s.length && !'(),'.includes(s[i])) i++;
    const f = s.slice(j, i).trim(), args = [];
    if (s[i] === '(') {
      i++;
      for (;;) { args.push(term()); if (s[i] === ',') { i++; continue; } if (s[i] === ')') { i++; break; } return null; }
    }
    return { f, args };
  };
  const t = term();
  return i === s.length ? t : null;
}
function termText(t) { return t.args.length ? `${t.f}(${t.args.map(termText).join(',')})` : t.f; }
// a skeleton (holes §k§) against a term: holes bound to subterms
function matchTerm(sk, t, holes) {
  if (!t) return false;
  if (/^§\d+§$/.test(sk.f) && sk.args.length === 0) { holes.set(sk.f, t); return true; }
  if (sk.f !== t.f || sk.args.length !== t.args.length) return false;
  return sk.args.every((a, k) => matchTerm(a, t.args[k], holes));
}

// Every code of a cell type (BigInt), in order of alternative and fields.
export function* typeCodes(ct) {
  for (let i = 0; i < ct.alts.length; i++) yield* altCodes(ct, ct.alts[i], 0, BigInt(i));
}
function* altCodes(ct, alt, k, code) {
  if (k === alt.fields.length) { yield code; return; }
  const f = alt.fields[k], shift = BigInt(ct.tag_width + f.offset);
  if (f.sub) for (const v of typeCodes(f.sub)) yield* altCodes(ct, alt, k + 1, code | (v << shift));
  else for (let j = 0; j < f.tuples.length; j++) yield* altCodes(ct, alt, k + 1, code | (BigInt(j) << shift));
}

// Uniform random legal state code for a cell type (BigInt), using rnd() in [0,1).
export function countType(ct) { return countsOf(ct).total; }
function countsOf(ct) {   // the number of states: of each alternative, and in all
  let c = counts.get(ct);
  if (!c) { const alts = ct.alts.map(altCount); counts.set(ct, c = { alts, total: alts.reduce((a, b) => a + b, 0n) }); }
  return c;
}
function altCount(a) {
  let n = 1n;
  for (const f of a.fields) n *= f.sub ? countType(f.sub) : BigInt(f.tuples.length);
  return n;
}
function randBig(n, rnd) { // uniform in [0,n)
  let x = 0n, scale = 1n;
  while (scale < n * 1024n) { x = x * 4294967296n + BigInt(Math.floor(rnd() * 4294967296)); scale *= 4294967296n; }
  return x % n;
}
export function randomState(ct, rnd = Math.random) {
  const { alts, total } = countsOf(ct);
  let r = randBig(total, rnd);
  let i = 0;
  for (; i < ct.alts.length; i++) { if (r < alts[i]) break; r -= alts[i]; }
  const alt = ct.alts[i];
  let code = BigInt(i);
  for (const f of alt.fields) {
    const shift = BigInt(ct.tag_width + f.offset);
    const v = f.sub ? randomState(f.sub, rnd) : randBig(BigInt(f.tuples.length), rnd);
    code |= v << shift;
  }
  return code;
}

// ---- profiling builds (rdc --profile) ----------------------------------------
// The kernel counts the exact number of original wasm instructions executed by
// every attempt (bond selection, dispatch, units, fire) into a histogram.
export function readProfile(sim) {
  const m = sim.meta; if (!m.profile) throw Error('not a profiling build');
  const base = sim.x.prof_ptr(), nb = m.profile_bins;
  const bins = new Uint32Array(sim.x.memory.buffer, base, nb);
  const sum = new BigUint64Array(sim.x.memory.buffer, base + 4 * nb, 1)[0];
  const max = new Uint32Array(sim.x.memory.buffer, base + 4 * nb + 8, 1)[0];
  let n = 0; for (const c of bins) n += c;
  const q = p => { let acc = 0; const t = p * n; for (let i = 0; i < nb; i++) { acc += bins[i]; if (acc >= t) return i; } return nb - 1; };
  return { attempts: n, mean: n ? Number(sum) / n : 0, p50: q(0.5), p99: q(0.99), p999: q(0.999), max };
}
export function resetProfile(sim) {
  const m = sim.meta; new Uint8Array(sim.x.memory.buffer, sim.x.prof_ptr(), 4 * m.profile_bins + 16).fill(0);
}

// Set the grid from state names, for models whose states are atoms (as
// tools/scrn_import.pl writes them, with the names in its .grid.json).
export function setGridByNames(sim, names) {
  const ct = sim.meta.cell_type, code = new Map();
  for (let i = 0; i < ct.alts.length; i++) code.set(decode(ct, BigInt(i)), BigInt(i));
  const g = sim.grid();
  if (names.length !== g.length) throw new Error(`grid has ${g.length} cells, names ${names.length}`);
  names.forEach((n, i) => { const c = code.get(n); if (c === undefined) throw new Error(`unknown state ${n}`); g[i] = c; });
}
