// Straight-line script programs (lib/rd_pattern.pl): the bodies games write
// most often, run in JavaScript instead of Prolog. runFast returns the
// effects in rd_play's format ([["write", x, y, code], ["gain", t, m, n], ...])
// or null if a step fails (a failed body: no effects).
//
// env: self (the running terminal's id, null in a world timer); cell(x, y)
// -> BigInt code; locate() -> the terminal's cursor [x, y] (its last site
// once removed) or null; removed() -> true once a reaction or the terminal
// removed it; cursorAt(x, y) -> a terminal id or -1; meter(name) -> the
// terminal's meter or undefined; count(Set of codes) -> number; stage;
// regs: preset registers (paint/3: x, y).

export function runFast(prog, env) {
  const regs = env.regs ? env.regs.slice() : [], out = [];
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
        case 'self': if (env.self === null || env.self === undefined) return null; break;
        case 'stage': regs[s.reg] = env.stage; break;
        case 'locate': { const p = env.locate(); if (!p) return null; regs[s.x] = p[0]; regs[s.y] = p[1]; break; }
        case 'removed': if (!env.removed()) return null; break;
        case 'cursor_at': { const t = env.cursorAt(ev(s.x), ev(s.y)); if (t < 0) return null; regs[s.reg] = t; break; }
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
        case 'spray': out.push(['spray', code(s.code), ev(s.x1), ev(s.y1), ev(s.x2), ev(s.y2), ev(s.secs)]); break;
        case 'place': out.push(['place', env.self, ev(s.x), ev(s.y)]); break;
        case 'remove_cursor': out.push(['remove_cursor', env.self]); break;
        case 'gain': out.push(['gain', env.self, s.meter, ev(s.n)]); break;
        case 'all_gain': out.push(['all_gain', s.meter, ev(s.n)]); break;
        case 'say': case 'pause': case 'finish': out.push([s.op, s.text]); break;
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
