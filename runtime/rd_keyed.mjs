// A per-state table keyed by class (lib/rd_keyed.pl): get(code) -> value or
// undefined, has(code) (a value other than false), size, values(). null
// stands for an empty table.
export class Keyed {
  constructor(kt) {
    kt = kt || { tag_width: 0, alts: [], values: [] };
    this.tm = (1n << BigInt(kt.tag_width)) - 1n; this.vals = kt.values;
    this.alts = new Map(kt.alts.map(([ai, base, cs]) => [ai, { base, cs: cs.map(([o, w, r, st]) => [BigInt(o), (1n << BigInt(w)) - 1n, r, st]) }]));
    this.present = this.vals.filter(v => v !== null);
  }
  get(code) {
    code = BigInt(code);
    const a = this.alts.get(Number(code & this.tm)); if (!a) return undefined;
    let k = a.base;
    for (const [o, m, r, st] of a.cs) { const v = Number((code >> o) & m); if (v >= r) return undefined; k += v * st; }
    const v = this.vals[k]; return v === null || v === undefined ? undefined : v;
  }
  has(code) { const v = this.get(code); return v !== undefined && v !== false; }
  get size() { return this.present.length; }
  values() { return this.present[Symbol.iterator](); }
}
