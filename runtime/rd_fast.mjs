// Straight-line trigger programs (lib/rd_pattern.pl): the bodies games write
// most often, run in JavaScript instead of Prolog. runFast returns the
// effects in rd_play's format ([["write", x, y, code], ["gain", m, n], ...])
// or null if a step fails (a failed body: no effects).
//
// env: cell(x, y) -> BigInt code; locate(id) -> [x, y] or null;
// meter(name) -> number or undefined; count(Set of codes) -> number;
// offsets: the world's [dx, dy] per direction; regs: preset registers
// (paint/3: x, y).

export function runFast(prog, env) {
  const regs = env.regs ? env.regs.slice() : [], out = [];
  const cur = n => n === '$playing' ? env.playing : n;     // playing/1: the key goal's channel's cursor
  const ev = e => {
    switch (e.k) {
      case 'num': return e.v;
      case 'reg': return regs[e.r];
      case 'tab': { const v = e.map[String(regs[e.r])]; if (v === undefined) throw FAIL; return v; }
      case 'op': {
        const a = ev(e.a), b = ev(e.b);
        switch (e.op) {
          case '+': return a + b;
          case '-': return a - b;
          case '*': return a * b;
          case '/': return a / b;
          case '//': return Math.trunc(a / b);
          case 'mod': return a - b * Math.floor(a / b);
          case 'min': return Math.min(a, b);
          case 'max': return Math.max(a, b);
        }
      }
    }
    throw new Error('unknown expression ' + JSON.stringify(e));
  };
  const code = c => {
    if (c.k === 'code') return c.v;
    const v = c.map[String(regs[c.r])]; if (v === undefined) throw FAIL; return v;
  };
  try {
    for (const s of prog) {
      switch (s.op) {
        case 'playing': if (!env.playing) return null; break;
        case 'stage': regs[s.reg] = env.stage; break;
        case 'locate': { const p = cur(s.cursor) && env.locate(cur(s.cursor)); if (!p) return null; regs[s.x] = p[0]; regs[s.y] = p[1]; break; }
        case 'read': {
          const c = env.cell(ev(s.x), ev(s.y));
          if (!(s.set || (s.set = new Set(s.codes))).has(String(c))) return null;
          regs[s.reg] = c; break;
        }
        case 'measure': { const v = env.meter(s.meter); if (v === undefined) return null; regs[s.reg] = v; break; }
        case 'count': regs[s.reg] = env.count(s.set || (s.set = new Set(s.codes.map(BigInt)))); break;
        case 'set': regs[s.reg] = ev(s.expr); break;
        case 'test': {
          const a = ev(s.a), b = ev(s.b);
          const ok = s.test === '<' ? a < b : s.test === '>' ? a > b : s.test === '=<' ? a <= b
                   : s.test === '>=' ? a >= b : s.test === '=:=' ? a === b : a !== b;
          if (!ok) return null;
          break;
        }
        case 'write': out.push(['write', ev(s.x), ev(s.y), code(s.code)]); break;
        case 'place': if (!cur(s.cursor)) return null; out.push(['place', cur(s.cursor), ev(s.x), ev(s.y)]); break;
        case 'gain': out.push(['gain', s.meter, ev(s.n)]); break;
        case 'say': case 'pause': case 'finish': out.push([s.op, s.text]); break;
        case 'keypress': {
          // keypress/3 (models/lib/game.pl): the first answer of command/6 for the
          // cursor's cell and its neighbour, its gains and moves, then the writes
          const p = cur(s.cursor) && env.locate(cur(s.cursor)); if (!p) return null;
          const [dx, dy] = env.offsets[s.dir], [x, y] = p, x2 = x + dx, y2 = y + dy;
          const a = String(env.cell(x, y)), b = String(env.cell(x2, y2));
          if (!s.index) s.index = new Map(s.table.map(r => [r[0] + '|' + r[1], r]));
          const r = s.index.get(a + '|' + b); if (!r) return null;
          for (const [m, n] of r[4]) out.push(['gain', m, n]);
          for (const u of r[5]) out.push(['move', u, x, y, x2, y2]);
          if (r[2] !== a || r[3] !== b) { out.push(['write', x, y, r[2]]); out.push(['write', x2, y2, r[3]]); }
          break;
        }
        default: throw new Error('unknown step ' + s.op);
      }
    }
  } catch (e) { if (e === FAIL) return null; throw e; }
  return out;
}
const FAIL = Symbol('fail');

// Effects compared up to the order of everything but the writes (which
// apply in order); for checking a program against Prolog.
export function sameEffects(a, b) {
  const norm = es => {
    const w = es.filter(e => e[0] === 'write').map(e => JSON.stringify(e.map(String)));
    const o = es.filter(e => e[0] !== 'write').map(e => JSON.stringify(e.map(String))).sort();
    return JSON.stringify([w, o]);
  };
  return norm(a) === norm(b);
}
