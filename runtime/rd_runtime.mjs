// Loader and helpers for modules produced by rdc.pl (format rd-wasm-v1).
// Works in Node and in browsers (pass bytes and meta yourself in a browser).


export async function instantiate(bytes, meta) {
  const { instance } = await WebAssembly.instantiate(bytes, {});
  return new Simulation(instance.exports, meta);
}

export class Simulation {
  constructor(x, meta) {
    this.x = x; this.meta = meta; this.M = x.bound();
    this.attempts = 0; this.events = 0;
    this.clocked = !!meta.clocks;          // per-cell gamma clocks (event-driven kernel)
    // the kernel keeps the global time: time-dependent rates, or random gaps
    // between attempts (anything but --epoch-batch=0)
    this.timed = (meta.time_rates || []).length > 0 || (meta.epochs && meta.epochs !== 'mean');
  }
  configure(w, h, topology) {
    if (w < 3 || h < 3) throw RangeError('grid must be at least 3x3');
    if (this.clocked && w * h > (1 << 20)) throw RangeError('clocked models support at most 2^20 cells');
    // A module is compiled for one world (its neighbour table and directions);
    // the topology argument, if given, must name it.
    if (topology && topology !== this.meta.world.name)
      throw RangeError(`this module was compiled for the ${this.meta.world.name} world`);
    const N = this.meta.world.shear;
    if (N && h % N) throw RangeError(`the ${this.meta.world.name} world needs a height divisible by ${N} (sheared vertical wrap)`);
    if (this.clocked && !this.meta.clocks.valid)
      throw RangeError('clock means in this model are too long for its world (firing probabilities would exceed 1)');
    // clocks: times padded to 4^k, a 64-byte level table, internal levels (< 4^k/3 nodes)
    let p4 = 1; while (p4 < w * h) p4 *= 4;
    const need = this.x.grid_ptr() + 8 * w * h + (this.clocked ? 8 * p4 + 64 + 16 * Math.ceil(p4 / 3) + 64 : 0);
    const have = this.x.memory.buffer.byteLength;
    if (need > have) this.x.memory.grow(Math.ceil((need - have) / 65536));
    this.x.configure(w, h, 0);
    this.w = w; this.h = h; this.deg = this.meta.world.degree;
    this.attempts = 0; this.events = 0;
    if (this.clocked) {
      // Per-class clock parameters depend on the degree: mean (explicit or
      // 1/(deg*M_alt)) and lam = 1/(deg*mean), the scale of u in attempt().
      const base = this.x.clock_params_ptr(), f = new Float64Array(this.x.memory.buffer);
      this.meta.clocks.classes.forEach((c, k) => {
        // a class with no outgoing hazard (bound 0) never acts: infinite mean
        const mean = c.mean ?? (c.alt_bound > 0 ? 1 / (this.deg * c.alt_bound) : Infinity);
        f[(base + 32 * k) / 8] = mean === Infinity ? 0 : 1 / (this.deg * mean);
        f[(base + 32 * k) / 8 + 1] = mean;
      });
      this.clocksReady = false;
    }
  }
  // Clocked models: (re)sample every cell's clock from now. run() does this
  // automatically the first time after configure(); call it after rewriting
  // the grid, or touch(i) after changing single cells.
  initClocks() { if (this.clocked) { this.x.clock_init(); this.clocksReady = true; } }
  touch(i) { if (this.clocked && this.clocksReady) this.x.touch(i); }
  seed(s) { this.x.seed(BigInt.asUintN(64, BigInt(s))); }
  grid() { return new BigUint64Array(this.x.memory.buffer, this.x.grid_ptr(), this.w * this.h); }
  // n attempts; returns accepted (state-changing or identity) events
  run(n) {
    if (this.clocked && !this.clocksReady) this.initClocks();
    const e = this.x.run(n); this.attempts += n; this.events += e; return e;
  }
  // Physical time: event time for clocked models, else the kernel's clock,
  // except with constant rates and mean steps (--epoch-batch=0), where it is
  // attempts / (oriented bonds * M)
  time() {
    if (this.clocked || this.timed) return this.x.now();
    return this.M > 0 ? this.attempts / (this.w * this.h * this.deg * this.M) : 0;
  }
  // All outcomes for an ordered pair, as [c, d, rate] with BigInt codes.
  outcomes(a, b) {
    const out = 16; // reuse low scratch? no: use a region past the grid
    const base = this.scratch();
    const n = this.x.enumerate(BigInt.asIntN(64, a), BigInt.asIntN(64, b), base);
    const f = new Float64Array(this.x.memory.buffer, base, n * 3);
    const u = new BigUint64Array(this.x.memory.buffer, base, n * 3);
    const res = [];
    for (let i = 0; i < n; i++) res.push([u[3 * i + 1], u[3 * i + 2], f[3 * i]]);
    return res;
  }
  // Set the global clock (for tests of time-dependent rates).
  setTime(t) { this.x.set_now(t); }
  attempt(a, b, u) {
    const fired = this.x.attempt(BigInt.asIntN(64, a), BigInt.asIntN(64, b), u);
    const m = new BigUint64Array(this.x.memory.buffer, 0, 2);
    return fired ? [m[0], m[1]] : null;
  }
  scratch() {
    const cells = (this.w || 0) * (this.h || 0);
    const base = this.x.grid_ptr() + 8 * cells;
    const need = base + 24 * 4096;
    const have = this.x.memory.buffer.byteLength;
    if (need > have) this.x.memory.grow(Math.ceil((need - have) / 65536));
    return base;
  }
}

// Decode a state code to a Prolog-like term string using meta.cell_type.
export function decode(ct, code) {
  code = BigInt.asUintN(64, BigInt(code));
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

// Uniform random legal state code for a cell type (BigInt), using rnd() in [0,1).
export function countType(ct) {
  if (ct._count !== undefined) return ct._count;
  let n = 0n;
  for (const a of ct.alts) a._count = altCount(a), n += a._count;
  return (ct._count = n);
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
  let r = randBig(countType(ct), rnd);
  let i = 0;
  for (; i < ct.alts.length; i++) { if (r < ct.alts[i]._count) break; r -= ct.alts[i]._count; }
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
