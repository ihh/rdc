// The game's interpreter for scripts (lib/rd_pattern.pl compiles them): a
// small backtracking interpreter of the same Prolog, so that a game whose
// scripts compile plays without Prolog. It runs a program's body for its
// first proof and returns the effects in rd_play's format, or finds every
// answer of a query (a spawn/3 query). Anything it cannot do the way
// SWI-Prolog does (an integer beyond 2^53, an error, a float power, a cell
// it does not know) throws Unsupported, and the game runs that script in
// Prolog instead.
//
//   runScript(prog, env, args) -> effects       args: values for the head (paint/3: x, y)
//   queryScript(prog, env) -> [[head values], ...]
//
// env: self (a terminal id or null), W, H, cell(x, y) -> BigInt code,
// codeTerm(code) -> term or null, termCode(term) -> code string or null,
// matcher(patterns, trail) -> {has(code)}, locate(id) -> [x, y] | null, removed(id),
// cursorAt(x, y) -> id | -1, meter(id, name) -> number | undefined,
// terminals() -> [ids], recall(key) -> JSON text | undefined,
// random(lo, hi) -> integer, route(x0, y0, x1, y1, {has(code)}) ->
// [dirs] | null, count({has(code)}) -> number.
//
// Terms: Var (bound through .ref), integers as JS numbers, floats as Flt,
// atoms as strings ([] is '[]'), compounds as Str(name, args); lists are
// '[|]'(H, T) as in SWI-Prolog 7.

export class Unsupported extends Error {}
const unsupported = why => { throw new Unsupported(why); };

export class Var { constructor() { this.ref = null; this.id = Var.next++; } }
// [] is not an atom (SWI-Prolog 7): a constant of its own, apart from '[]'
export const NIL = Object.freeze({ nil: true });
Var.next = 0;
export class Flt { constructor(v) { this.v = v; } }
export class Str { constructor(f, args) { this.f = f; this.args = args; } }

const deref = t => { while (t instanceof Var && t.ref !== null) t = t.ref; return t; };
const isInt = t => typeof t === 'number';
const isNum = t => typeof t === 'number' || t instanceof Flt;
const numVal = t => typeof t === 'number' ? t : t.v;
const isAtom = t => typeof t === 'string';
const list = (xs, tail = NIL) => xs.reduceRight((t, x) => new Str('[|]', [x, t]), tail);

// a term from the compiler's JSON, with the clause's variables
function build(j, vars) {
  if (j.v !== undefined) return vars[j.v] ??= new Var();
  if (j.n !== undefined) return j.n;
  if (j.f !== undefined) return new Flt(j.f);
  if (j.a !== undefined) return j.a === '[]' ? NIL : j.a;
  if (typeof j.c !== 'string' || !Array.isArray(j.x)) unsupported('a malformed term');
  return new Str(j.c, j.x.map(x => build(x, vars)));
}
// a ground term as JSON (the game's memory, the states table's keys)
export function termJSON(t) {
  t = deref(t);
  if (t instanceof Var) unsupported('a variable in a stored term');
  if (isInt(t)) return { n: t };
  if (t instanceof Flt) return { f: t.v };
  if (t === NIL) return { a: '[]' };
  if (isAtom(t)) { if (t === '[]') unsupported("the atom '[]'"); return { a: t }; }
  return { c: t.f, x: t.args.map(termJSON) };
}
export const termFromJSON = j => build(j, []);
// the list a term is, or null (a partial or improper list)
// Walks over terms count their nodes: a cyclic term (X = f(X), which only
// Prolog handles) or one too large for a script leaves the run to Prolog
// rather than walking forever. (Recursive walks end on the JavaScript stack
// instead, which guard() also leaves to Prolog.)
const WALK = 4000000;
const tooBig = () => unsupported('a term too large, or cyclic');
function toArray(t) {
  const out = [];
  for (t = deref(t); t instanceof Str && t.f === '[|]' && t.args.length === 2; t = deref(t.args[1])) { if (out.push(t.args[0]) > WALK) tooBig(); }
  return t === NIL ? out : null;
}
function ground(t) {
  const stack = [t]; let n = 0;
  while (stack.length) {
    if (++n > WALK) tooBig();
    const x = deref(stack.pop());
    if (x instanceof Var) return false;
    if (x instanceof Str) for (const a of x.args) stack.push(a);
  }
  return true;
}
function copyTerm(t, map = new Map()) {
  t = deref(t);
  if (t instanceof Var) { if (!map.has(t)) map.set(t, new Var()); return map.get(t); }
  if (!(t instanceof Str)) return t;
  // (iterative along the last argument, so that long lists do not recurse)
  const head = new Str(t.f, []); let cur = head, src = t, k = 0;
  for (;;) {
    if (++k > WALK) tooBig();
    const n = src.args.length;
    for (let i = 0; i < n - 1; i++) cur.args.push(copyTerm(src.args[i], map));
    const last = deref(src.args[n - 1]);
    if (n === 0) break;
    if (last instanceof Str) { const nx = new Str(last.f, []); cur.args.push(nx); cur = nx; src = last; continue; }
    cur.args.push(last instanceof Var ? (map.has(last) ? map.get(last) : (map.set(last, new Var()), map.get(last))) : last);
    break;
  }
  return head;
}

// ---------------------------------------------------------------- unification
class Trail {
  constructor() { this.vs = []; }
  // (a binding that would make a cyclic term, X = f(X), is left to Prolog:
  // the interpreter's walks over terms assume none, and one would never end)
  bind(v, t) { v.ref = t; this.vs.push(v); }
  get mark() { return this.vs.length; }
  undo(m) { while (this.vs.length > m) this.vs.pop().ref = null; }
}
function unify(a, b, tr) {
  const stack = [a, b]; let n = 0;
  while (stack.length) {
    if (++n > WALK) tooBig();
    let y = deref(stack.pop()), x = deref(stack.pop());
    if (x === y) continue;
    // two variables: the younger bound to the older, as SWI-Prolog does (the
    // standard order of variables follows)
    if (x instanceof Var && y instanceof Var) { if (x.id < y.id) tr.bind(y, x); else tr.bind(x, y); continue; }
    if (x instanceof Var) { tr.bind(x, y); continue; }
    if (y instanceof Var) { tr.bind(y, x); continue; }
    if (isInt(x) || isInt(y)) { if (x !== y) return false; continue; }
    if (x instanceof Flt || y instanceof Flt) { if (!(x instanceof Flt && y instanceof Flt) || !Object.is(x.v, y.v)) return false; continue; }
    if (isAtom(x) || isAtom(y)) return false;           // (atoms equal were ===)
    if (x.f !== y.f || x.args.length !== y.args.length) return false;
    for (let i = 0; i < x.args.length; i++) stack.push(x.args[i], y.args[i]);
  }
  return true;
}
// unify a clause's head argument (JSON) with a term without building it: a
// variable's first occurrence takes the term itself
function unifyJ(j, t, vars, tr) {
  if (j.v !== undefined) { const v = vars[j.v]; if (v === undefined) { vars[j.v] = t; return true; } return unify(v, t, tr); }
  t = deref(t);
  if (t instanceof Var) { tr.bind(t, build(j, vars)); return true; }
  if (j.n !== undefined) return t === j.n;
  if (j.f !== undefined) return t instanceof Flt && Object.is(t.v, j.f);
  if (j.a !== undefined) return j.a === '[]' ? t === NIL : t === j.a;
  if (!(t instanceof Str) || t.f !== j.c || t.args.length !== j.x.length) return false;
  for (let i = 0; i < j.x.length; i++) if (!unifyJ(j.x[i], t.args[i], vars, tr)) return false;
  return true;
}
// in a clause body: a variable gets a Var of its own first, so that its
// binding is trailed and undone on backtracking
function unifyB(j, t, vars, tr) { return unify(build(j, vars), t, tr); }
// a head argument's index key: its constant or functor, or null (a variable)
const jKey = j => j.v !== undefined ? null : j.n !== undefined ? 'n' + j.n : j.f !== undefined ? 'f' + (Object.is(j.f, -0) ? '-0' : j.f) : j.a !== undefined ? (j.a === '[]' ? 'nil' : 'a' + j.a) : `c${j.c}/${j.x.length}`;
const tKey = t => isInt(t) ? 'n' + t : t instanceof Flt ? 'f' + (Object.is(t.v, -0) ? '-0' : t.v) : t === NIL ? 'nil' : isAtom(t) ? 'a' + t : `c${t.f}/${t.args.length}`;
// the clauses a call can use, by its first argument (in clause order)
function candidates(cls, a0) {
  if (!cls.length || !cls[0].head.length) return cls;
  const t = deref(a0);
  if (t instanceof Var) return cls;
  const idx = cls.idx ??= new Map(), k = tKey(t);
  let c = idx.get(k);
  if (!c) { c = cls.filter(cl => { const kk = jKey(cl.head[0]); return kk === null || kk === k; }); idx.set(k, c); }
  return c;
}
const goalKey = g => typeof g === 'string' ? (ATOM_KEYS.get(g) ?? (ATOM_KEYS.set(g, g + '/0'), g + '/0')) : (g.k ??= `${g.f}/${g.args.length}`);
const ATOM_KEYS = new Map();
function unifiable(a, b, tr) { const m = tr.mark, ok = unify(a, b, tr); tr.undo(m); return ok; }

// ---------------------------------------------------------------- standard order
// Var < Number < Atom < Compound; numbers by value (a float before an equal
// integer); [] before every atom; compounds by arity, name, arguments
const rank = t => t instanceof Var ? 0 : isNum(t) ? 1 : t === NIL ? 2 : isAtom(t) ? 3 : 4;
const negZero = t => t instanceof Flt && Object.is(t.v, -0);
// atoms by code point (not UTF-16 unit)
function cmpText(a, b) {
  if (/^[\x00-\uD7FF]*$/.test(a) && /^[\x00-\uD7FF]*$/.test(b)) return a < b ? -1 : a > b ? 1 : 0;
  const x = [...a].map(c => c.codePointAt(0)), y = [...b].map(c => c.codePointAt(0));
  for (let i = 0; i < Math.min(x.length, y.length); i++) if (x[i] !== y[i]) return x[i] < y[i] ? -1 : 1;
  return x.length - y.length < 0 ? -1 : x.length > y.length ? 1 : 0;
}
export function compare(a, b) {
  // (iterative along the last argument, so that long lists do not recurse)
  for (let k = 0; ; k++) {
    if (k > WALK) tooBig();
    a = deref(a); b = deref(b);
    if (a === b) return 0;
    const ra = rank(a), rb = rank(b);
    if (ra !== rb) return ra < rb ? -1 : 1;
    if (ra === 0) return a.id < b.id ? -1 : 1;
    if (ra === 1) {
      const x = numVal(a), y = numVal(b);
      if (x !== y) return x < y ? -1 : 1;
      const fa = a instanceof Flt, fb = b instanceof Flt;
      if (fa && fb) { const na = negZero(a), nb = negZero(b); return na === nb ? 0 : na ? -1 : 1; }
      return fa === fb ? 0 : fa ? -1 : 1;
    }
    if (ra === 2) return 0;
    if (ra === 3) return cmpText(a, b);
    if (a.args.length !== b.args.length) return a.args.length < b.args.length ? -1 : 1;
    if (a.f !== b.f) return cmpText(a.f, b.f);
    const n = a.args.length;
    for (let i = 0; i < n - 1; i++) { const c = compare(a.args[i], b.args[i]); if (c) return c; }
    a = a.args[n - 1]; b = b.args[n - 1];
  }
}

// ---------------------------------------------------------------- arithmetic
// an integer result: within 2^53, and never -0 (SWI-Prolog has no integer -0)
const safe = n => Number.isSafeInteger(n) ? (n === 0 ? 0 : n) : unsupported('an integer beyond 2^53');
// a float result: finite (SWI-Prolog raises an evaluation error otherwise)
const fin = v => Number.isFinite(v) ? new Flt(v) : unsupported('a float overflow or undefined result');
const flt = x => new Flt(numVal(x));
function evalA(t) {
  t = deref(t);
  if (isInt(t) || t instanceof Flt) return t;
  if (t instanceof Var) unsupported('instantiation');
  if (t === 'pi') return new Flt(Math.PI);
  if (t === 'e') return new Flt(Math.E);
  if (isAtom(t) || t === NIL) unsupported(`arithmetic ${String(t)}`);
  return applyOp(t.f, t.args.length, t.args, evalA);
}
// an arithmetic operator on its arguments, evaluated by ev (terms: evalA;
// compiled expressions: evalJ)
function applyOp(f, n, args, ev) {
  if (n === 1) {
    const x = ev(args[0]);
    switch (f) {
      case '-': return isInt(x) ? safe(-x) : new Flt(-x.v);
      case '+': return x;
      case 'abs': return isInt(x) ? safe(Math.abs(x)) : new Flt(Math.abs(x.v));
      case 'sign': return isInt(x) ? safe(Math.sign(x)) : new Flt(Math.sign(x.v) || 0);   // (sign(-0.0) is 0.0)
      case 'sqrt': { const v = numVal(x); if (v < 0) unsupported('sqrt of a negative'); return new Flt(Math.sqrt(v)); }
      case 'float': return flt(x);
      case 'integer': return isInt(x) ? x : safe(roundHalfAway(x.v));
      case 'round': return isInt(x) ? x : safe(roundHalfAway(x.v));
      case 'truncate': return isInt(x) ? x : safe(Math.trunc(x.v));
      case 'floor': return isInt(x) ? x : safe(Math.floor(x.v));
      case 'ceiling': return isInt(x) ? x : safe(Math.ceil(x.v));
      case 'msb': if (!isInt(x) || x <= 0) unsupported('msb'); return BigInt(x).toString(2).length - 1;
      case '\\': if (!isInt(x)) unsupported('\\ of a float'); return safe(Number(~BigInt(x)));
    }
    unsupported(`arithmetic ${f}/1`);
  }
  if (n === 2) {
    const x = ev(args[0]), y = ev(args[1]), ints = isInt(x) && isInt(y);
    switch (f) {
      case '+': return ints ? safe(x + y) : fin(numVal(x) + numVal(y));
      case '-': return ints ? safe(x - y) : fin(numVal(x) - numVal(y));
      case '*': return ints ? safe(x * y) : fin(numVal(x) * numVal(y));
      case '/':
        if (ints) { if (y === 0) unsupported('division by zero'); return x % y === 0 ? safe(x / y) : fin(x / y); }
        if (numVal(y) === 0) unsupported('division by zero');
        return fin(numVal(x) / numVal(y));
      case '//': if (!ints || y === 0) unsupported('//'); return safe(Math.trunc(x / y));
      case 'mod': { if (!ints || y === 0) unsupported('mod'); const r = x % y; return safe(r !== 0 && (r < 0) !== (y < 0) ? r + y : r); }
      case 'rem': if (!ints || y === 0) unsupported('rem'); return safe(x % y);
      case 'gcd': { if (!ints) unsupported('gcd'); let a = Math.abs(x), b = Math.abs(y); while (b) [a, b] = [b, a % b]; return safe(a); }
      case 'min': case 'max': {
        // by value, -0.0 below 0.0 and 0; truly equal values (1 and 1.0): the float
        const a = numVal(x), b = numVal(y), nx = negZero(x), ny = negZero(y);
        let c = a < b ? -1 : a > b ? 1 : nx !== ny ? (nx ? -1 : 1) : 0;
        if (c === 0) return x instanceof Flt ? x : y instanceof Flt ? y : x;
        return (f === 'max') === (c > 0) ? x : y;
      }
      case '**':
        if (ints && y >= 0) { if (Math.abs(x) > 1 && y > 60) unsupported('an integer beyond 2^53'); return safe(Number(BigInt(x) ** BigInt(y))); }
        unsupported('a float power');
      case '^': if (!ints || y < 0) unsupported('^'); if (Math.abs(x) > 1 && y > 60) unsupported('an integer beyond 2^53'); return safe(Number(BigInt(x) ** BigInt(y)));
      case '>>': if (!ints) unsupported('>>'); return safe(Number(BigInt(x) >> BigInt(Math.min(Math.max(y, -64), 64))));
      case '<<': if (!ints || y > 60) unsupported('<<'); return safe(Number(BigInt(x) << BigInt(y)));
      case '/\\': if (!ints) unsupported('/\\'); return safe(Number(BigInt(x) & BigInt(y)));
      case '\\/': if (!ints) unsupported('\\/'); return safe(Number(BigInt(x) | BigInt(y)));
      case 'xor': if (!ints) unsupported('xor'); return safe(Number(BigInt(x) ^ BigInt(y)));
    }
  }
  unsupported(`arithmetic ${f}/${n}`);
}
// a compiled expression (JSON) with its clause's bindings, evaluated
// without building it
function evalJ(j, e) {
  if (j.n !== undefined) return j.n;
  if (j.v !== undefined) { const t = e[j.v]; if (t === undefined) unsupported('instantiation'); return evalA(t); }
  if (j.f !== undefined) return new Flt(j.f);
  if (j.a !== undefined) unsupported(`arithmetic ${j.a}`);
  return applyOp(j.c, j.x.length, j.x, x => evalJ(x, e));
}
const numCmpJ = (a, b, e) => { const x = numVal(evalJ(a, e)), y = numVal(evalJ(b, e)); return x < y ? -1 : x > y ? 1 : 0; };
const roundHalfAway = v => v < 0 ? -Math.round(-v) : Math.round(v);   // (Math.round rounds half up)
const numCmp = (a, b) => { const x = numVal(evalA(a)), y = numVal(evalA(b)); return x < y ? -1 : x > y ? 1 : 0; };

// the text of an atom or a number, as atom_length/2 and atomic_list_concat
// see it
const textOf = t => isAtom(t) ? t : isInt(t) ? String(t) : t instanceof Flt ? fmtFloat(t.v) : unsupported('text of a compound or []');
// ~w of a term, for say/1, pause/1, finish/1: atoms and numbers (anything
// else is left to Prolog, whose writer knows its operators)
function writeW(t) {
  t = deref(t);
  if (isAtom(t)) return t;
  if (isInt(t)) return String(t);
  if (t instanceof Flt) return fmtFloat(t.v);
  unsupported('writing a compound');
}
// SWI-Prolog 10's float format (the game's WebAssembly build): the shortest
// digits that read back (n of them, decimal exponent e), in exponent form
// when e < -4 or e >= n + 3 (with at least two exponent digits), otherwise
// in full, with ".0" for a whole number
function fmtFloat(v) {
  if (!Number.isFinite(v)) unsupported('a float that is not finite');
  if (Object.is(v, -0)) return '-0.0';
  const sign = v < 0 ? '-' : '', [m, e] = Math.abs(v).toExponential().split('e'), ex = Number(e);
  const digits = m.replace('.', ''), n = digits.length;
  if (ex < -4 || ex >= n + 3) {
    const exp = String(Math.abs(ex)).padStart(2, '0');
    return `${sign}${digits[0]}.${n > 1 ? digits.slice(1) : '0'}e${ex < 0 ? '-' : '+'}${exp}`;
  }
  if (ex < 0) return `${sign}0.${'0'.repeat(-ex - 1)}${digits}`;
  if (ex + 1 >= n) return `${sign}${digits}${'0'.repeat(ex + 1 - n)}.0`;
  return `${sign}${digits.slice(0, ex + 1)}.${digits.slice(ex + 1)}`;
}

// ---------------------------------------------------------------- the interpreter
// An iterative machine (no JavaScript recursion per Prolog call, so deep
// recursion in a level generator is fine): a goal list, a stack of
// choicepoints, cut to a height for if-then-else, negation and once/1;
// nondeterministic built-ins are generators. findall/3, aggregate_all/3 and
// forall/2 run nested machines.
// a run's budget of steps (env.maxSteps: begin/0 gets more, as in Prolog)
const MAX_STEPS = 500000;
const dropCp = (cps, cp) => { if (cps[cps.length - 1] === cp) cps.pop(); else { const i = cps.lastIndexOf(cp); if (i >= 0) cps.splice(i, 1); } };
const CUT = Symbol('cut');

class Machine {
  constructor(prog, env) {
    this.prog = prog; this.env = env; this.tr = new Trail(); this.out = []; this.steps = 0; this.maxSteps = env.maxSteps || MAX_STEPS;
    this.preds = prog.preds || {};
  }
  termOf(code) { const t = this.env.codeTerm(code); if (t === null || t === undefined) unsupported('a cell state the table does not know'); return t; }
  codeOf(t) { if (!ground(t)) return null; return this.env.termCode(t); }
  // the codes of the states a pattern matches (route/6: or a list of patterns)
  codesOf(p, lists = true) {
    const ps = (lists ? toArray(p) : null) ?? [p];
    if (!this.env.matcher) unsupported('no cell type');
    return this.env.matcher(ps, this.tr);
  }
  own(t) {
    t = deref(t);
    const self = this.env.self;
    if (self === null || self === undefined) return isInt(t) ? t : null;   // (Prolog: integer(T) fails)
    if (t !== self) unsupported('not its own terminal');
    return t;
  }
  ownEffect(t) {
    t = deref(t);
    const self = this.env.self;
    if (self === null || self === undefined || t !== self) unsupported('not its own terminal');
    return t;
  }

  // Run goal: onSolution() at each solution, true to stop there (with the
  // bindings kept); returns true if stopped at a solution, false when the
  // solutions ran out
  run(goal, onSolution) {
    const tr = this.tr, cps = [];
    let goals = { g: goal, next: null };
    const backtrack = () => {
      while (cps.length) {
        const cp = cps[cps.length - 1];
        tr.undo(cp.mark);
        if (cp.kind === 'alt') { cps.pop(); goals = cp.goals; return true; }
        if (cp.kind === 'clauses') {
          const r = this.tryClauses(cp, cps);
          if (r) { goals = r; return true; }
          continue;
        }
        if (cp.kind === 'gen') {
          const r = cp.it.next();
          if (!r.done) { goals = cp.goals; return true; }
          cps.pop(); continue;
        }
        cps.pop();
      }
      return false;
    };
    for (;;) {
      if (++this.steps > this.maxSteps) throw new Error(`the script ran too long (more than ${this.maxSteps} steps)`);
      if (goals === null) {
        if (onSolution()) return true;
        if (!backtrack()) return false;
        continue;
      }
      const g0 = goals.g, e = goals.e, rest = goals.next;
      goals = rest;
      if (g0 && g0.cut === CUT) { cps.length = g0.h; continue; }
      // a compiled goal (JSON, with its clause's bindings e): control
      // constructs walk it as it is; any other goal is built when reached
      if (e !== undefined) {
        const c = g0.c;
        if (c === ',' && g0.x.length === 2) { goals = { g: g0.x[0], e, next: { g: g0.x[1], e, next: rest } }; continue; }
        if (c === ';' && g0.x.length === 2) {
          const l = g0.x[0];
          if (l.c === '->' && l.x.length === 2) {
            const h = cps.length;
            cps.push({ kind: 'alt', goals: { g: g0.x[1], e, next: rest }, mark: tr.mark });
            goals = { g: l.x[0], e, next: { g: { cut: CUT, h }, next: { g: l.x[1], e, next: rest } } };
          } else {
            cps.push({ kind: 'alt', goals: { g: g0.x[1], e, next: rest }, mark: tr.mark });
            goals = { g: l, e, next: rest };
          }
          continue;
        }
        if (c === '->' && g0.x.length === 2) { const h = cps.length; goals = { g: g0.x[0], e, next: { g: { cut: CUT, h }, next: { g: g0.x[1], e, next: rest } } }; continue; }
        if (c === '\\+' && g0.x.length === 1) {
          const h = cps.length;
          cps.push({ kind: 'alt', goals: rest, mark: tr.mark });
          goals = { g: g0.x[0], e, next: { g: { cut: CUT, h }, next: { g: 'fail', next: null } } };
          continue;
        }
        if (c === 'once' && g0.x.length === 1) { const h = cps.length; goals = { g: g0.x[0], e, next: { g: { cut: CUT, h }, next: rest } }; continue; }
        if (g0.a === 'true') continue;
        // arithmetic straight from the compiled form
        if (c !== undefined && g0.x.length === 2) {
          let r = null;
          switch (c) {
            case 'is': r = unifyB(g0.x[0], evalJ(g0.x[1], e), e, tr); break;
            case '=:=': r = numCmpJ(g0.x[0], g0.x[1], e) === 0; break;
            case '=\\=': r = numCmpJ(g0.x[0], g0.x[1], e) !== 0; break;
            case '<': r = numCmpJ(g0.x[0], g0.x[1], e) < 0; break;
            case '>': r = numCmpJ(g0.x[0], g0.x[1], e) > 0; break;
            case '=<': r = numCmpJ(g0.x[0], g0.x[1], e) <= 0; break;
            case '>=': r = numCmpJ(g0.x[0], g0.x[1], e) >= 0; break;
            case '=': r = unify(build(g0.x[0], e), build(g0.x[1], e), tr); break;
          }
          if (r !== null) { if (!r && !backtrack()) return false; continue; }
        }
        goals = { g: build(g0, e), next: rest };
        continue;
      }
      const g = deref(g0);
      if (g instanceof Var) unsupported('a variable goal');
      if (isNum(g)) unsupported('a number as a goal');
      const f = isAtom(g) ? g : g.f, a = isAtom(g) ? [] : g.args, key = goalKey(g);
      let ok = true;
      switch (key) {
        case 'true/0': break;
        case 'fail/0': case 'false/0': ok = false; break;
        case ',/2': goals = { g: a[0], next: { g: a[1], next: rest } }; break;
        case ';/2': {
          const c = deref(a[0]);
          if (c instanceof Str && c.f === '->' && c.args.length === 2) {
            const h = cps.length;
            cps.push({ kind: 'alt', goals: { g: a[1], next: rest }, mark: tr.mark });
            goals = { g: c.args[0], next: { g: { cut: CUT, h }, next: { g: c.args[1], next: rest } } };
          } else {
            cps.push({ kind: 'alt', goals: { g: a[1], next: rest }, mark: tr.mark });
            goals = { g: a[0], next: rest };
          }
          break;
        }
        case '->/2': { const h = cps.length; goals = { g: a[0], next: { g: { cut: CUT, h }, next: { g: a[1], next: rest } } }; break; }
        case '\\+/1': {
          const h = cps.length;
          cps.push({ kind: 'alt', goals: rest, mark: tr.mark });
          goals = { g: a[0], next: { g: { cut: CUT, h }, next: { g: 'fail', next: null } } };
          break;
        }
        case 'once/1': { const h = cps.length; goals = { g: a[0], next: { g: { cut: CUT, h }, next: rest } }; break; }
        case 'forall/2': {                              // \+ (C, \+ A)
          const m = tr.mark;
          const bad = this.run(a[0], () => { const m2 = tr.mark, okA = this.run(a[1], () => true); tr.undo(m2); return !okA; });
          tr.undo(m); ok = !bad; break;
        }
        case 'findall/3': {
          const res = [], m = tr.mark;
          this.run(a[1], () => { res.push(copyTerm(a[0])); return false; });
          tr.undo(m);
          ok = unify(a[2], list(res), tr); break;
        }
        case 'aggregate_all/3': ok = this.aggregate(a[0], a[1], a[2]); break;
        default: {
          const gen = this.generator(key, a);
          if (gen) {
            const cp = { kind: 'gen', it: gen, goals: rest, mark: tr.mark };
            cps.push(cp);
            if (cp.it.next().done) { cps.pop(); ok = false; }
            break;
          }
          if (this.preds[key]) {
            const cp = { kind: 'clauses', cls: candidates(this.preds[key], a[0]), i: 0, a, goals: rest, mark: tr.mark };
            cps.push(cp);
            const r = this.tryClauses(cp, cps);
            if (r) goals = r; else ok = false;
            break;
          }
          ok = this.det(key, f, a);
        }
      }
      if (!ok && !backtrack()) return false;
    }
  }
  // the next clause of a call whose head unifies: its body before the
  // call's continuation; the choicepoint goes when no clause is left
  tryClauses(cp, cps) {
    const tr = this.tr;
    while (cp.i < cp.cls.length) {
      const c = cp.cls[cp.i++], vars = new Array(c.nv);
      let ok = true;
      for (let i = 0; i < cp.a.length && ok; i++) ok = unifyJ(c.head[i], cp.a[i], vars, tr);
      if (ok) {
        if (cp.i >= cp.cls.length) dropCp(cps, cp);                    // (the last clause: no choice left)
        return { g: c.body, e: vars, next: cp.goals };
      }
      tr.undo(cp.mark);
    }
    dropCp(cps, cp);
    return null;
  }

  // nondeterministic built-ins: a generator that binds and yields at each
  // solution (the machine undoes the trail before asking for the next)
  generator(key, a) {
    const tr = this.tr, env = this.env, D = deref;
    const self = this;
    function* each(values, bind) { for (const v of values) { const m = tr.mark; if (bind(v)) yield; else tr.undo(m); } }
    switch (key) {
      case 'between/3': {
        const lo = D(a[0]), hiT = D(a[1]), x = D(a[2]);
        if (!(x instanceof Var)) return null;              // (checked deterministically)
        if (!isInt(lo)) unsupported('between');
        const hi = hiT === 'inf' || hiT === 'infinite' ? Infinity : isInt(hiT) ? hiT : unsupported('between');
        return (function* () { for (let i = lo; i <= hi; i++) { if (!Number.isSafeInteger(i)) unsupported('between beyond 2^53'); tr.bind(x, i); yield; } })();
      }
      case 'terminal/1': return each(env.terminals(), id => unify(a[0], id, tr));
      case 'read/3': {
        const x = D(a[0]), y = D(a[1]), W = env.W, H = env.H;
        if (isInt(x) && isInt(y)) return null;
        if (ground(a[2])) {
          const c = this.codeOf(a[2]);
          if (c === null) return each([], () => false);
          const code = BigInt(c), sites = [];
          for (let i = 0; i < W * H; i++) if (env.cell(i % W, Math.floor(i / W)) === code) sites.push(i);
          return each(sites, i => unify(a[0], i % W, tr) && unify(a[1], Math.floor(i / W), tr));
        }
        const all = Array.from({ length: W * H }, (_, i) => i);
        return each(all, i => unify(a[0], i % W, tr) && unify(a[1], Math.floor(i / W), tr) && unify(a[2], self.termOf(env.cell(i % W, Math.floor(i / W))), tr));
      }
      case 'sub_atom/5': {
        const t = D(a[0]); if (!isAtom(t)) unsupported('sub_atom of a non-atom');
        const cs = [...t], n = cs.length, sub0 = D(a[4]), bB = D(a[1]), bL = D(a[2]), bA = D(a[3]);
        const sub = isNum(sub0) ? textOf(sub0) : sub0, cand = [];
        if (isAtom(sub)) {
          const l = [...sub].length;
          for (let b = 0; b + l <= n; b++) if (cs.slice(b, b + l).join('') === sub) cand.push([b, l]);
        } else for (let b = isInt(bB) ? bB : 0; b <= (isInt(bB) ? bB : n); b++) {
          if (b < 0 || b > n) continue;
          let lo = 0, hi = n - b;
          if (isInt(bL)) lo = hi = bL; else if (isInt(bA)) lo = hi = n - b - bA;
          for (let l = lo; l <= hi; l++) if (l >= 0 && b + l <= n) cand.push([b, l]);
        }
        return each(cand, ([b, l]) => unify(a[1], b, tr) && unify(a[2], l, tr) && unify(a[3], n - b - l, tr) && (sub !== sub0 || unify(a[4], cs.slice(b, b + l).join(''), tr)));   // (a number given: matched as its text)
      }
    }
    return null;
  }

  aggregate(spec, goal, res) {
    spec = deref(spec);
    const tr = this.tr, m = tr.mark, vals = [];
    const tmpl = isAtom(spec) ? null : spec.args[0];
    if (spec !== 'count' && !(spec instanceof Str && ['sum', 'bag', 'set', 'max', 'min'].includes(spec.f) && spec.args.length === 1)) unsupported('aggregate_all');
    this.run(goal, () => { vals.push(tmpl === null ? null : copyTerm(tmpl)); return false; });
    tr.undo(m);
    if (spec === 'count') return unify(res, vals.length, tr);
    switch (spec.f) {
      case 'bag': return unify(res, list(vals), tr);
      case 'set': return unify(res, list(vals.slice().sort(compare).filter((x, i, ar) => i === 0 || compare(x, ar[i - 1]) !== 0)), tr);
      case 'sum': { let s = 0; for (const v of vals) s = evalA(new Str('+', [s, v])); return unify(res, s, tr); }
      default: {
        if (!vals.length) return false;
        let best = evalA(vals[0]);
        for (const v of vals.slice(1)) best = evalA(new Str(spec.f, [best, v]));
        return unify(res, best, tr);
      }
    }
  }

  // deterministic built-ins and the game's reads and effects: true (bound)
  // or false
  det(key, f, a) {
    const tr = this.tr, D = deref, u = (x, y) => unify(x, y, tr);
    switch (key) {
      case 'throw/1': unsupported('an error');
      case '=/2': return u(a[0], a[1]);
      case '\\=/2': return !unifiable(a[0], a[1], tr);
      case '==/2': return compare(a[0], a[1]) === 0;
      case '\\==/2': return compare(a[0], a[1]) !== 0;
      case '@</2': return compare(a[0], a[1]) < 0;
      case '@>/2': return compare(a[0], a[1]) > 0;
      case '@=</2': return compare(a[0], a[1]) <= 0;
      case '@>=/2': return compare(a[0], a[1]) >= 0;
      case 'compare/3': {
        const o = D(a[0]); if (!(o instanceof Var) && !['<', '=', '>'].includes(o)) unsupported('compare/3 order');
        const c = compare(a[1], a[2]); return u(a[0], c < 0 ? '<' : c > 0 ? '>' : '=');
      }
      case 'is/2': return u(a[0], evalA(a[1]));
      case '=:=/2': return numCmp(a[0], a[1]) === 0;
      case '=\\=/2': return numCmp(a[0], a[1]) !== 0;
      case '</2': return numCmp(a[0], a[1]) < 0;
      case '>/2': return numCmp(a[0], a[1]) > 0;
      case '=</2': return numCmp(a[0], a[1]) <= 0;
      case '>=/2': return numCmp(a[0], a[1]) >= 0;
      case 'atom/1': return isAtom(D(a[0]));
      case '$proper/1': if (toArray(a[0]) === null) unsupported('not a list'); return true;
      case '$integer/1': if (!isInt(D(a[0]))) unsupported('not an integer'); return true;
      case 'number/1': return isNum(D(a[0]));
      case 'integer/1': return isInt(D(a[0]));
      case 'atomic/1': { const t = D(a[0]); return isNum(t) || isAtom(t) || t === NIL; }
      case 'compound/1': return D(a[0]) instanceof Str;
      case 'nonvar/1': return !(D(a[0]) instanceof Var);
      case 'ground/1': return ground(a[0]);
      case 'between/3': {                                 // (X bound: the generator takes X unbound)
        const lo = D(a[0]), hiT = D(a[1]), x = D(a[2]);
        if (!isInt(lo) || !isInt(x)) unsupported('between');
        const hi = hiT === 'inf' || hiT === 'infinite' ? Infinity : isInt(hiT) ? hiT : unsupported('between');
        return x >= lo && x <= hi;
      }
      case 'succ/2': {
        const x = D(a[0]), y = D(a[1]);
        if (isInt(x)) { if (x < 0) unsupported('succ'); return u(y, safe(x + 1)); }
        if (isInt(y)) { if (y <= 0) return false; return u(x, y - 1); }
        unsupported('succ');
      }
      case 'plus/3': {
        const x = D(a[0]), y = D(a[1]), z = D(a[2]);
        if (isInt(x) && isInt(y)) return u(z, safe(x + y));
        if (isInt(x) && isInt(z)) return u(y, z - x);
        if (isInt(y) && isInt(z)) return u(x, z - y);
        unsupported('plus');
      }
      case 'length/2': {
        const xs = toArray(a[0]);
        if (xs) return u(a[1], xs.length);
        const t = D(a[0]), nn = D(a[1]);
        if (t instanceof Var && isInt(nn) && nn >= 0) { if (nn > WALK) tooBig(); } if (t instanceof Var && isInt(nn) && nn >= 0) return u(t, list(Array.from({ length: nn }, () => new Var())));
        unsupported('length of a partial list');
      }
      case 'msort/2': return this.sorted(a[0], a[1], 0, '@=<');
      case 'sort/2': return this.sorted(a[0], a[1], 0, '@<');
      case 'sort/4': {
        const k = D(a[0]), ord = D(a[1]);
        if (!isInt(k) || k < 0 || !['@<', '@>', '@=<', '@>='].includes(ord)) unsupported('sort/4');
        return this.sorted(a[2], a[3], k, ord);
      }
      case 'keysort/2': {
        const xs = toArray(a[0]); if (!xs) unsupported('keysort of a partial list');
        const ps = xs.map(D); if (!ps.every(p => p instanceof Str && p.f === '-' && p.args.length === 2)) unsupported('keysort');
        return u(a[1], list(ps.map((p, i) => [p, i]).sort((x, y) => compare(x[0].args[0], y[0].args[0]) || x[1] - y[1]).map(x => x[0])));
      }
      case 'list_to_set/2': {
        const xs = toArray(a[0]); if (!xs) unsupported('list_to_set of a partial list');
        const out = []; for (const x of xs) if (!out.some(y => compare(x, y) === 0)) out.push(x);
        return u(a[1], list(out));
      }
      case 'atom_length/2': {
        const t = D(a[0]), l = D(a[1]);
        if (!isAtom(t) && !isNum(t)) unsupported('atom_length'); if (!(l instanceof Var) && !isInt(l)) unsupported('atom_length length');
        return u(a[1], [...textOf(t)].length);
      }
      case 'atom_chars/2': {
        const t = D(a[0]);
        if (isAtom(t) || isNum(t)) return u(a[1], list([...textOf(t)]));
        const cs = toArray(a[1]); if (!cs) unsupported('atom_chars');
        const ch = cs.map(D); if (!ch.every(c => isAtom(c) && [...c].length === 1)) unsupported('atom_chars');
        return u(t, ch.join(''));
      }
      case 'atomic_list_concat/2': { const xs = toArray(a[0]); if (!xs) unsupported('atomic_list_concat'); return u(a[1], xs.map(x => textOf(D(x))).join('')); }
      case 'atomic_list_concat/3': {
        const sep = D(a[1]); if (!isAtom(sep)) unsupported('atomic_list_concat');
        const xs = toArray(a[0]);
        if (xs && xs.every(x => !(D(x) instanceof Var))) return u(a[2], xs.map(x => textOf(D(x))).join(sep));
        const whole = D(a[2]); if (!isAtom(whole) || sep === '') unsupported('atomic_list_concat split');
        return u(a[0], list(whole.split(sep)));
      }
      case 'functor/3': {
        const t = D(a[0]);
        if (t instanceof Str) return u(a[1], t.f) && u(a[2], t.args.length);
        if (!(t instanceof Var)) return u(a[1], t) && u(a[2], 0);
        const name = D(a[1]), ar = D(a[2]);
        if (!isInt(ar)) unsupported('functor');
        if (ar === 0) return u(t, name);
        if (!isAtom(name)) unsupported('functor');
        if (ar > WALK) tooBig();
        return u(t, new Str(name, Array.from({ length: ar }, () => new Var())));
      }
      case 'arg/3': {
        const nn = D(a[0]), t = D(a[1]);
        if (!(t instanceof Str) || !isInt(nn)) unsupported('arg');
        return nn >= 1 && nn <= t.args.length && u(a[2], t.args[nn - 1]);
      }
      case '=../2': {
        const t = D(a[0]);
        if (t instanceof Str) return u(a[1], list([t.f, ...t.args]));
        if (!(t instanceof Var)) return u(a[1], list([t]));
        const xs = toArray(a[1]); if (!xs || !xs.length) unsupported('=..');
        const h = D(xs[0]);
        if (xs.length === 1) return u(t, h);
        if (!isAtom(h)) unsupported('=..');
        return u(t, new Str(h, xs.slice(1)));
      }
    }
    return this.game(key, f, a);
  }
  sorted(src, dst, key, ord) {
    const xs = toArray(src); if (!xs) unsupported('sorting a partial list');
    const keyOf = t => { if (key === 0) return t; const d = deref(t); if (!(d instanceof Str) || key > d.args.length) unsupported('sort key'); return d.args[key - 1]; };
    const desc = ord === '@>' || ord === '@>=', dedup = ord === '@<' || ord === '@>';
    const s = xs.map((x, i) => [x, i]).sort((p, q) => (desc ? -1 : 1) * compare(keyOf(p[0]), keyOf(q[0])) || p[1] - q[1]).map(p => p[0]);
    return unify(dst, list(dedup ? s.filter((x, i) => i === 0 || compare(keyOf(x), keyOf(s[i - 1])) !== 0) : s), this.tr);
  }

  // the game's deterministic reads and its effects (performed as they are
  // called, kept on backtracking, as in Prolog)
  game(key, f, a) {
    const env = this.env, out = this.out, D = deref, tr = this.tr, u = (x, y) => unify(x, y, tr);
    const int = x => { const v = D(x); if (!isInt(v)) unsupported(`${f} needs integers`); return v; };
    switch (key) {
      case 'self/1': return env.self !== null && env.self !== undefined && u(a[0], env.self);
      case 'locate/3': { const id = this.own(a[0]); if (id === null) return false; const p = env.locate(id); return !!p && u(a[1], p[0]) && u(a[2], p[1]); }
      case 'removed/1': { const id = this.own(a[0]); return id !== null && !!env.removed(id); }
      case 'cursor_at/3': {
        const x = D(a[0]), y = D(a[1]);
        if (!isInt(x) || !isInt(y)) return false;
        const t = env.cursorAt(x, y); return t >= 0 && u(a[2], t);
      }
      case 'measure/3': {
        const id = this.own(a[0]); if (id === null) return false;
        const m = D(a[1]); if (!isAtom(m)) unsupported('measure');
        const v = env.meter(id, m); if (v === undefined) return false;
        return u(a[2], Number.isInteger(v) ? v : new Flt(v));
      }
      case 'count_type/2': return u(a[1], env.count(this.codesOf(a[0], false)));
      case 'recall/2': {
        const k = D(a[0]); if (!isAtom(k)) return false;
        const s = env.recall(k); if (s === undefined || s === '') return false;
        return u(a[1], termFromJSON(JSON.parse(s)));
      }
      case 'read/3': return u(a[2], this.termOf(env.cell(D(a[0]), D(a[1]))));   // (both integers: generator otherwise)
      case 'route/6': case 'route/7': {
        const [x0, y0, x1, y1] = [0, 1, 2, 3].map(i => D(a[i]));
        if (![x0, y0, x1, y1].every(isInt)) return false;
        let steps = null;
        if (a.length === 7) { steps = toArray(a[5]); if (!steps || !(steps = steps.map(D)).every(isInt)) unsupported('route/7: steps not a list of directions'); }
        const ds = env.route(x0, y0, x1, y1, this.codesOf(a[4]), steps);
        return !!ds && u(a[a.length - 1], list(ds));
      }
      case 'random_between/3': {
        const lo = D(a[0]), hi = D(a[1]);
        if (!isInt(lo) || !isInt(hi) || hi < lo) return false;
        return u(a[2], env.random(lo, hi));
      }
      case 'random_member/2': {
        const xs = toArray(a[1]); if (!xs || !xs.length) return false;
        return u(a[0], xs[env.random(0, xs.length - 1)]);
      }
      case 'write/3': { const x = int(a[0]), y = int(a[1]), c = this.codeOf(a[2]); if (c === null) unsupported('write: not a cell'); out.push(['write', x, y, c]); return true; }
      case 'spray/6': {
        const c = this.codeOf(a[0]); if (c === null) unsupported('spray: not a cell');
        const sec = D(a[5]); if (!isNum(sec) || numVal(sec) < 0) unsupported('spray');
        out.push(['spray', c, int(a[1]), int(a[2]), int(a[3]), int(a[4]), numVal(sec)]); return true;
      }
      case 'place/3': out.push(['place', this.ownEffect(a[0]), int(a[1]), int(a[2])]); return true;
      case 'respawn/4': {
        const t = this.ownEffect(a[0]), x = int(a[1]), y = int(a[2]), c = this.codeOf(a[3]); if (c === null) unsupported('respawn: not a cell');
        out.push(['respawn', t, x, y, c]); return true;
      }
      case 'remove_cursor/1': out.push(['remove_cursor', this.ownEffect(a[0])]); return true;
      case 'press/2': case 'release/2': { const t = this.ownEffect(a[0]), k = D(a[1]); if (!isAtom(k)) unsupported('press'); out.push([f, t, k]); return true; }
      case 'store/2': { const k = D(a[0]); if (!isAtom(k) || !ground(a[1])) unsupported('store'); out.push(['store', k, termJSON(a[1])]); return true; }
      case 'restart/0': if (env.self !== null && env.self !== undefined) unsupported('restart in a terminal script'); out.push(['restart']); return true;
      case 'gain/3': { const t = this.ownEffect(a[0]), m = D(a[1]), v = D(a[2]); if (!isAtom(m) || !isNum(v)) unsupported('gain'); out.push(['gain', t, m, numVal(v)]); return true; }
      case 'all_gain/2': { const m = D(a[0]), v = D(a[1]); if (!isAtom(m) || !isNum(v)) unsupported('all_gain'); out.push(['all_gain', m, numVal(v)]); return true; }
      case 'say/1': case 'pause/1': case 'finish/1': out.push([f, writeW(a[0])]); return true;
    }
    unsupported(`no predicate ${key}`);
  }
}

// a body's first proof (the head's arguments bound to args): its effects, or
// [] when it fails (a failed body has no effects)
export function runScript(prog, env, args = []) {
  return guard(() => {
    const m = new Machine(prog, env), vars = Array.from({ length: prog.nv }, () => new Var());
    for (let i = 0; i < prog.head.length; i++) if (!unify(build(prog.head[i], vars), args[i], m.tr)) return [];
    return m.run(build(prog.body, vars), () => true) ? m.out : [];
  });
}
// (a JavaScript stack overflow or a BigInt too large: left to Prolog)
function guard(f) {
  try { return f(); }
  catch (e) { if (e instanceof RangeError) throw new Unsupported(`${e.message}`); throw e; }
}
// every answer of a query: the head's values (ground) for each proof
// (an integer as a number; anything else as its term, which a caller
// wanting integers drops, as Prolog's integer/1 does)
export function queryScript(prog, env) {
  return guard(() => {
    const m = new Machine(prog, env), vars = Array.from({ length: prog.nv }, () => new Var()), res = [];
    const head = prog.head.map(h => build(h, vars));
    m.run(build(prog.body, vars), () => { res.push(head.map(h => deref(h))); return false; });
    return res;
  });
}
// Effects compared in order (the order matters: messages, the last store
// wins), numbers by value: for checking the interpreter against Prolog.
export function sameEffects(a, b) {
  const norm = es => JSON.stringify(es.map(e => e.map(x => typeof x === 'object' ? JSON.stringify(x) : String(x))));
  return norm(a) === norm(b);
}

// a stored term (JSON) as text, as writeq writes the terms games store:
// numbers, plain atoms, lists, X-Y pairs, compounds (for reading memory)
export function termText(j) {
  if (j.n !== undefined) return String(j.n);
  if (j.f !== undefined) return fmtFloat(j.f);
  if (j.a !== undefined) return /^[a-z][A-Za-z0-9_]*$/.test(j.a) || j.a === '[]' ? j.a : `'${j.a.replace(/'/g, "\\'")}'`;
  if (j.c === '[|]') {
    const items = []; let t = j;
    while (t.c === '[|]') { items.push(termText(t.x[0])); t = t.x[1]; }
    return `[${items.join(',')}${t.a === '[]' ? '' : '|' + termText(t)}]`;
  }
  if (j.c === '-' && j.x.length === 2) return `${termText(j.x[0])}-${termText(j.x[1])}`;
  return `${termText({ a: j.c })}(${j.x.map(termText).join(',')})`;
}
// The cell type (vm_type, lib/rd_pattern.pl): code -> term and term -> code,
// decoded and encoded as they are met (each cached), so a model with many
// states needs no table of them; and the codes a pattern matches, as a set
// that tests each code it is asked about.
export function vmTypeTable(vt) {
  if (!vt) return null;
  const byCode = new Map(), byKey = new Map();
  const decodeIn = (t, code) => {
    const tagW = BigInt(t.tag_width), alt = t.alts[Number(code & ((1n << tagW) - 1n))];
    if (!alt || !alt.skel) return null;
    const vars = [], term = build(alt.skel, vars);
    for (const f of alt.fields) {
      const v = code >> (tagW + BigInt(f.offset));
      if (f.sub) {
        const x = decodeIn(f.sub, v); if (x === null) return null;
        (vars[f.holes[0]] ??= new Var()).ref = x;
      } else {
        const tup = f.tuples[Number(v & ((1n << BigInt(f.width)) - 1n))]; if (!tup) return null;
        f.holes.forEach((h, k) => { (vars[h] ??= new Var()).ref = build(tup[k], []); });
      }
    }
    return term;
  };
  const encodeIn = (t, term, off) => {
    const tagW = BigInt(t.tag_width), tr = new Trail();
    for (let i = 0; i < t.alts.length; i++) {
      const alt = t.alts[i]; if (!alt.skel) continue;
      const vars = [], m = tr.mark;
      if (!unify(build(alt.skel, vars), term, tr)) { tr.undo(m); continue; }
      let code = BigInt(i) << off, ok = true;
      for (const f of alt.fields) {
        const at = off + tagW + BigInt(f.offset);
        if (f.sub) { const c = encodeIn(f.sub, vars[f.holes[0]] ?? new Var(), at); if (c === null) { ok = false; break; } code |= c; }
        else {
          const key = JSON.stringify(f.holes.map(h => termJSON(vars[h])));
          const j = f.tuples.findIndex(tp => tp && JSON.stringify(tp) === key);
          if (j < 0) { ok = false; break; }
          code |= BigInt(j) << at;
        }
      }
      tr.undo(m);
      if (ok) return code;
    }
    return null;
  };
  const codeTerm = code => {
    code = BigInt(code);
    if (!byCode.has(code)) byCode.set(code, decodeIn(vt, code));
    return byCode.get(code);
  };
  const termCode = t => {
    const key = JSON.stringify(termJSON(t));
    if (!byKey.has(key)) { let c = null; try { c = encodeIn(vt, deref(t), 0n); } catch (e) { if (!(e instanceof Unsupported)) throw e; } byKey.set(key, c === null ? null : String(c)); }
    return byKey.get(key);
  };
  // the codes some pattern of pats matches: has(code), cached per code
  const matcher = (pats, tr) => {
    const seen = new Map();
    return { has: code => {
      code = BigInt(code);
      if (!seen.has(code)) { const t = codeTerm(code); seen.set(code, t !== null && pats.some(p => unifiable(p, t, tr))); }
      return seen.get(code);
    } };
  };
  // the same for a pattern sent as a JSON term (count_type/2 run in Prolog)
  const matchText = text => matcher([build(JSON.parse(text), [])], new Trail());
  return { codeTerm, termCode, matcher, matchText };
}
