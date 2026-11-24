// Painting tools: which particles can be placed, with which tool, over what,
// and how many (lib/rd_tools.pl compiles the predicates). A model with none of
// them gets the defaults below. Nothing here touches the DOM.
export const DEFAULT_RADIUS = { min: 0, max: 32, default: 3 };
export const DEFAULT_RATE = { min: 1, max: 10000, default: 100 };
const MAX_LISTED_STATES = 24;

// The cases of overwrites/2 for one particle: mask test, key, row lookup.
export function prepareCases(cases) {
  return cases && cases.map(c => ({
    MA: BigInt(c.ma), VA: BigInt(c.va), rows: new Set(c.rows),
    ks: c.keys.map(k => ({ off: BigInt(k.off), mask: (1n << BigInt(k.width)) - 1n, radix: k.radix, stride: k.stride })),
  }));
}
export function matches(cases, code) {
  for (const c of cases) {
    if ((code & c.MA) !== c.VA) continue;
    let key = 0, ok = true;
    for (const k of c.ks) {
      const v = Number((code >> k.off) & k.mask);
      if (v >= k.radix) { ok = false; break; }
      key += v * k.stride;
    }
    if (ok && c.rows.has(key)) return true;
  }
  return false;
}

function makeParticle(p) {
  const radius = p.radius || DEFAULT_RADIUS, rate = p.rate || DEFAULT_RATE;
  return {
    code: BigInt(p.code), term: p.term, tools: p.tools || ['brush', 'spray'],
    radius: { min: radius.min, max: radius.max, value: radius.default },
    rate: { min: rate.min, max: rate.max, value: rate.default },
    supply: p.supply ? { capacity: p.supply.capacity, refill: p.supply.refill, stock: p.supply.capacity } : null,
    over: prepareCases(p.overwrites || null),
    paint: p.paint !== false,
  };
}

export class ToolBox {
  constructor(meta, { decode, randomState }) {
    this.decode = term => decode(meta.cell_type, term);
    this.controlMask = meta.game ? BigInt(meta.game.control_mask) : 0n;   // lib/rd_npc.pl
    this.explicit = !!(meta.tools && meta.tools.explicit_palette);
    if (meta.tools) this.particles = meta.tools.particles.map(makeParticle);
    else {
      this.particles = meta.init.map(s => makeParticle({ code: s.code, term: s.term }));
      const add = c => { if (!this.particles.some(p => p.code === c)) this.particles.push(makeParticle({ code: c, term: this.decode(c) })); };
      if (meta.states <= MAX_LISTED_STATES)
        for (let k = 0; k < 2000 && this.particles.length < meta.states; k++) add(randomState(meta.cell_type));
      if (!this.particles.length) for (let k = 0; k < 6; k++) add(randomState(meta.cell_type));
    }
    this.current = this.particles.find(p => p.paint) || null;   // particles only the game places are not painted
  }
  // Shift-click: a state on the board becomes the brush, if the palette allows.
  pick(code) {
    let p = this.particles.find(q => q.code === code);
    if (!p && !this.explicit) {
      p = makeParticle({ code: code.toString(), term: this.decode(code) });
      this.particles.push(p);
    }
    if (p) this.current = p;
    return p || null;
  }
  mayReplace(p, old) { return p.code !== (old & ~this.controlMask) && (!p.over || matches(p.over, old)); }
  // Place the particle at site i if allowed and in stock. Re-placing the state
  // a cell already holds costs nothing and does nothing.
  place(sim, i, p = this.current) {
    if (!p) return false;
    const g = sim.grid();
    if (!this.mayReplace(p, g[i])) return false;
    if (p.supply) { if (p.supply.stock < 1) return false; p.supply.stock -= 1; }
    g[i] = p.code | (g[i] & this.controlMask); sim.touch(i);   // a cursor's control bit stays
    return true;
  }
  // Refill for dt units of simulated time.
  advance(dt) {
    if (!(dt > 0) || !Number.isFinite(dt)) return;
    for (const p of this.particles)
      if (p.supply) p.supply.stock = Math.min(p.supply.capacity, p.supply.stock + p.supply.refill * dt);
  }
  refillAll() { for (const p of this.particles) if (p.supply) p.supply.stock = p.supply.capacity; }
}
