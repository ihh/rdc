// Fast particles on a Pipeline board: what each kind of cell costs the
// clocked kernel, what it does with it, how often the board's rules make
// it and how long it lasts (spec/rate-budget.md).
//   node tools/fast_census.mjs PLAIN_DIR [--arena=W] [--add=kind:N,...] [--warm=S] [--worst=state;state] [--corner=state;state]
//
// For the board after S seconds (the level with a runner joined as the
// player, or a bare arena), per kind (the outer functor, fixed(K) by K):
//   cells     how many there are
//   armed     how many are past their clock's delay (all, for a state with no clock)
//   attempts  the clocked kernel's attempts a second from the armed ones, each
//             at its class's bounds for its site's key value (latest-held
//             keys: 0 no cursor, 1 a cursor and no key, k + 2 key k): the
//             bonds' rate before direction bounds, deg * M_alt, and the sum
//             of the direction bounds, the kernel's rate, each with the
//             class's site bound added (its own, or the module's one with
//             --global-site)
//   site      the site bounds' share of the kernel's rate
//   hazard    the rate at which the armed ones' attempts fire, from the module's
//             tables at each cell's key value (Simulation.pairOutcomes)
//   made/s    the rate at which the board's reactions write the kind into a
//             cell that held another kind (pairs on the board as they are)
//   life      mean field: its delay + 1 / (the exit hazard where it is made), each
//             production weighted by its rate; a move (the kind goes to the
//             partner's cell) is no exit, and chains through other fast
//             states are followed to depth 4 in the same neighborhood
//   n made    made/s * life (Little's law), the expected count the board's
//             own rules keep in being
// --worst gives, for each listed state, the smallest exit hazard over all
// neighborhoods (each direction's neighbor chosen from every legal state to
// minimize the hazard the pair puts on it), with no cursor on it: a
// positive value bounds its lifetime, wherever it is, by an exponential of
// that rate (after its clock's delay); zero means some neighborhood keeps it
// as it is. It lists every state, so it needs a type of at most 10^6.
// --corner gives, for each listed state, its class's attempt rate for each
// key value (bonds, then the site bound): what the cell costs with no
// cursor, with a cursor and no key, and with each key latest.
import fs from 'node:fs'; import path from 'node:path';
import { createRequire } from 'node:module';
import { instantiate, decode, encode, typeCodes, countType, keyValue, latestMask, Simulation } from '../runtime/rd_runtime.mjs';
import { Game } from '../runtime/rd_game.mjs';

const args = process.argv.slice(2);
const opt = (k, d) => { const a = args.find(x => x.startsWith(`--${k}=`)); return a ? a.slice(k.length + 3) : d; };
const [dir] = args.filter(a => !a.startsWith('--'));
const ARENA = Number(opt('arena', 0)), WARM = Number(opt('warm', 0.5));
if (args.includes('--global-site')) Simulation.CLASS_SITE_BOUNDS = false;
const root = path.resolve(path.dirname(new URL(import.meta.url).pathname), '..');
const meta = JSON.parse(fs.readFileSync(`${dir}/model.json`)), wasm = fs.readFileSync(`${dir}/model.wasm`);
const ct = meta.cell_type, deg = meta.world.degree, OFF = meta.world.neighbours;
const DIR = 61n, LOW = (1n << DIR) - 1n;     // b's direction bits (r/6)
// a state's code from its text (Pipeline has too many states to list)
const C = new Map();
const code = t => { if (!C.has(t)) { const c = encode(ct, t); if (c === null) throw new Error('no state ' + t); C.set(t, c); } return C.get(t); };
const kindOf = t => t.startsWith('fixed(') ? t.slice(6).replace(/[(),].*$/, '') : t.replace(/\(.*$/, '');
const KINDS = { runner: 'me(k(thief,none,none,none),8,6,1,0,none)', flame: 'm(0)', rope: 'rope(line,null,null,loose)',
                rope_dangling: 'rope(line,0,4,loose)', lone_head: 'lh(0,go,3,none,earth)', fire: 'fixed(fire(wood))',
                impulse: 'fixed(imp(crate,0))', steam: 'gas(steam,earth)' };

const sim = await instantiate(wasm, meta);
let N;
if (ARENA) {
  N = ARENA; sim.configure(N, N); sim.seed(7);
  const g = sim.grid();
  for (let y = 0; y < N; y++) for (let x = 0; x < N; x++) g[y * N + x] = (x === 0 || y === 0 || x === N - 1 || y === N - 1) ? code('fixed(rock)') : code('floor');
} else {
  const require = createRequire(import.meta.url), cdir = path.join(root, 'viewer/compiler');
  const rdc = await require(path.join(cdir, 'rdc_core.js')).create({ SWIPL: require(path.join(cdir, 'swipl/swipl-web.js')),
    sources: JSON.parse(fs.readFileSync(path.join(cdir, 'sources.json'), 'utf8')), locateFile: f => path.join(cdir, 'swipl', f) });
  rdc.play.load('models/games/pipeline.pl', fs.readFileSync(path.join(root, 'models/games/pipeline.pl'), 'utf8'));
  const game = new Game(sim, meta, null, rdc.play);
  N = game.levelSize(); sim.configure(N, N); sim.seed(7); game.seed = 7; game.start(); game.join('runner'); game.tick();
}
let z = 3; const rnd = () => ((z = (Math.imul(z, 1664525) + 1013904223) >>> 0) / 4294967296);
for (const spec of (opt('add', '') || '').split(',').filter(Boolean)) {
  const [k, n] = spec.split(':'), g = sim.grid(), f = code('floor'), free = [];
  for (let i = 0; i < g.length; i++) if (g[i] === f) free.push(i);
  for (let m = 0; m < +n && free.length; m++) { const j = Math.floor(rnd() * free.length); g[free[j]] = code(KINDS[k] || k); sim.touch(free[j]); free[j] = free.at(-1); free.pop(); }
}
if (WARM > 0) sim.runUntil(sim.time() + WARM);

// a class's bounds at key value v (latest-held keys: key_bounds[v], the
// site's site_bounds[v]; one bound for every value otherwise)
const clk = meta.clocks, cls = clk.classes, NV = clk.key_values || 1, SM = clk.site_bound || 0;
const latest = NV > 1 && !!sim.x.set_site;
const keyNames = meta.indicators ? meta.indicators.keys : [];
const vName = v => v === 0 ? 'no cursor' : v === 1 ? 'cursor' : keyNames[v - 2];
const maskOf = v => v === 0 ? 0 : v === 1 ? 1 : latestMask(v - 2);
const vAt = i => latest ? keyValue(sim.indicators(i)) : 0;
const boundsAt = (a, v) => {
  const c0 = cls[sim.x.clock_class(a)], c = NV > 1 && c0.key_bounds ? c0.key_bounds[v] : c0;
  const site = !SM ? 0 : Simulation.CLASS_SITE_BOUNDS && c0.site_bounds ? c0.site_bounds[NV > 1 ? v : 0] : SM;
  return { loose: deg * c.alt_bound, tight: c.dir_bounds ? c.dir_bounds.reduce((x, y) => x + y, 0) : deg * c.alt_bound, site, c0 };
};
const rateLoose = (a, v) => { const b = boundsAt(a, v); return b.loose + b.site; };
const rateTight = (a, v) => { const b = boundsAt(a, v); return b.tight + b.site; };
// the outcomes of a and b on a bond in direction d, at key value v of a's site
const memo = new Map();
const outs = (a, b, d, v) => {
  const k = `${a},${b},${d},${v}`; let o = memo.get(k);
  if (!o) {
    o = (latest ? sim.pairOutcomes(a, b, d, maskOf(v)) : sim.outcomes(a, b | (BigInt(d) << DIR))).map(([c, e, r]) => [c, e & LOW, r]);
    memo.set(k, o);
  }
  return o;
};
sim.scratch();       // (enumerate's scratch, grown now: growing the memory later would detach the grid's view)
const g = sim.grid(), W = N, H = g.length / N;
const nb = (i, d) => { const x = i % W, y = Math.floor(i / W); return ((y + OFF[d][1] + H) % H) * W + (x + OFF[d][0] + W) % W; };
const opp = d => (d + deg / 2) % deg;
// What becomes of the particle in state s when an outcome rewrites its cell
// to mine and its partner's (which held was) to theirs: it moved if its kind
// went to the partner's cell, which held another kind, and left its own;
// else it is what its cell now holds.
const kindCache = new Map();
const kindC = x => { let k = kindCache.get(x); if (k === undefined) { k = kindOf(decode(ct, x)); kindCache.set(x, k); } return k; };
const next = (s, mine, theirs, was) => kindC(theirs) === kindC(s) && kindC(was) !== kindC(s) && kindC(mine) !== kindC(s) ? theirs : mine;
// the hazard that takes state s at site i (its neighbors as on the board) to
// another state, from its own attempts and its neighbors' at it (each at
// its site's key value), and where it goes
function exits(i, s) {
  const to = new Map(); let h = 0;
  for (let d = 0; d < deg; d++) {
    const j = nb(i, d), b = g[j];
    for (const [c, e, r] of outs(s, b, d, vAt(i))) { const n = next(s, c, e, b); if (r > 0 && n !== s) { h += r; to.set(n, (to.get(n) || 0) + r); } }
    for (const [c, e, r] of outs(b, s, opp(d), vAt(j))) { const n = next(s, e, c, b); if (r > 0 && n !== s) { h += r; to.set(n, (to.get(n) || 0) + r); } }
  }
  return { h, to };
}
// expected time until state s at i leaves the set of kinds `fast`, through
// chains of fast states at the same site, to depth k
const FAST = 100;   // a kind is fast if its cells' attempt rate exceeds this
function life(i, s, k = 4) {
  const { h, to } = exits(i, s);
  if (!(h > 0)) return Infinity;
  const c = cls[sim.x.clock_class(s)];
  let t = 1 / h + (c.delay ? c.mean : 0);   // (a clocked state waits out its delay first)
  if (k > 0) for (const [c, r] of to) if (rateTight(c, vAt(i)) > FAST) t += (r / h) * life(i, c, k - 1);
  return t;
}

const mem = sim.x.memory.buffer, armed = clk.armed_slot ? new Uint8Array(mem, new Uint32Array(mem, clk.armed_slot, 1)[0], g.length) : null;
const by = new Map(), byV = new Map();
const row = k => { if (!by.has(k)) by.set(k, { cells: 0, loose: 0, tight: 0, site: 0, hazard: 0, made: 0, nMade: 0, ex: null }); return by.get(k); };
for (let i = 0; i < g.length; i++) {
  const a = g[i], t = decode(ct, a), e = row(kindOf(t)), v = vAt(i);
  const on = cls[sim.x.clock_class(a)].delay && armed ? armed[i] : 1;   // (a cell in its delay does not attempt)
  const bd = boundsAt(a, v);
  e.cells++; e.armed = (e.armed || 0) + on; e.loose += on * (bd.loose + bd.site); e.tight += on * (bd.tight + bd.site); e.site += on * bd.site; e.ex = e.ex || t;
  if (v > 0) byV.set(`${t} at ${vName(v)}`, { tight: bd.tight + bd.site, site: bd.site });
  for (let d = 0; d < deg; d++) for (const [, , r] of outs(a, g[nb(i, d)], d, v)) e.hazard += on * r;
  // what this cell's attempts make, at i and at its neighbor
  for (let d = 0; d < deg; d++) {
    const j = nb(i, d), b = g[j];
    for (const [c, e2, r] of outs(a, b, d, v)) {
      if (!(r > 0)) continue;
      // (a kind is made when the outcome leaves more cells of it than
      // before: a move or a swap makes nothing)
      const ks = [a, b, c, e2].map(x => kindOf(decode(ct, x)));
      for (const [site, before, after, kb, ka] of [[i, a, c, ks[0], ks[2]], [j, b, e2, ks[1], ks[3]]]) {
        if (after === before || ka === kb) continue;
        const net = (ks[2] === ka) + (ks[3] === ka) - (ks[0] === ka) - (ks[1] === ka);
        if (net <= 0) continue;
        const f = row(ka); f.made += r;
        if (rateTight(after, vAt(site)) > FAST) {
          const L = life(site, after); f.nMade += r * L; f.lifeW = (f.lifeW || 0) + r * L;
          if (process.env.DEBUG && L === Infinity) console.log('stuck', site, decode(ct, after), [...exits(site, after).to].map(([x, q]) => `${decode(ct, x)}:${q}`), [0, 1, 2, 3, 4, 5, 6, 7].map(d => decode(ct, g[nb(site, d)])).join(' '));
        }
      }
    }
  }
}
console.log(`# ${ARENA ? `arena ${N}x${N}` : 'level'} after ${WARM} s, t = ${sim.time().toFixed(2)}; ` +
            `${NV > 1 ? `bounds per key value (${NV} values)` : 'one bound for every key value'}; ` +
            `site bounds ${Simulation.CLASS_SITE_BOUNDS && cls.some(c => c.site_bounds) ? 'per class' : 'the module\'s'} (the module's: ${SM})`);
console.log('kind              cells  armed   attempts/s (deg*M_alt)   (sum B_d)     site   hazard/s   used     made/s     life s    n made  example');
let tl = 0, tt = 0, ts = 0, th = 0;
for (const [k, e] of [...by.entries()].sort((a, b) => b[1].tight - a[1].tight)) {
  tl += e.loose; tt += e.tight; ts += e.site; th += e.hazard;
  const L = e.made > 0 && e.lifeW !== undefined ? e.lifeW / e.made : null;
  console.log(`${k.padEnd(16)} ${String(e.cells).padStart(6)} ${String(e.armed).padStart(6)} ${e.loose.toExponential(2).padStart(14)} ${e.tight.toExponential(2).padStart(19)} ${e.site.toExponential(2).padStart(9)} ${e.hazard.toExponential(2).padStart(10)} ${(e.tight ? 100 * e.hazard / e.tight : 0).toPrecision(2).padStart(7)}% ${e.made.toExponential(2).padStart(10)} ${L === null ? '-'.padStart(9) : L.toExponential(2).padStart(9)} ${e.nMade.toPrecision(2).padStart(9)}  ${e.ex}`);
}
console.log(`total            ${String(g.length).padStart(6)}        ${tl.toExponential(2).padStart(14)} ${tt.toExponential(2).padStart(19)} ${ts.toExponential(2).padStart(9)} ${th.toExponential(2).padStart(10)} ${(tt ? 100 * th / tt : 0).toPrecision(2).padStart(7)}%`);
if (byV.size) {
  console.log('\ncells under a cursor (their key value)        attempts/s (sum B_d + site)   site');
  for (const [k, e] of byV) console.log(`${k.padEnd(45)} ${e.tight.toExponential(3).padStart(14)} ${e.site.toExponential(2).padStart(13)}`);
}

// worst case: the least exit hazard over every neighborhood, with no cursor
const worst = (opt('worst', '') || '').split(';').filter(Boolean);
if (worst.length) {
  if (countType(ct) > 1000000n) throw new Error(`--worst lists every state, and this type has ${countType(ct)}`);
  const all = [...typeCodes(ct)];
  console.log('\nstate                                   least exit hazard/s (sum over directions of the least over neighbors)   neighbor that holds it, by direction');
  for (const t of worst) {
    const s = code(t); let h = 0; const keep = [];
    for (let d = 0; d < deg; d++) {
      let best = Infinity, who = null;
      for (const b of all) {
        let x = 0;
        for (const [c, e, r] of outs(s, b, d, 0)) if (next(s, c, e, b) !== s) x += r;
        for (const [c, e, r] of outs(b, s, opp(d), 0)) if (next(s, e, c, b) !== s) x += r;
        if (x < best) { best = x; who = b; if (x === 0) break; }
      }
      memo.clear();
      h += best; keep.push(best === 0 ? decode(ct, who) : `${decode(ct, who)}:${best}`);
    }
    console.log(`${t.padEnd(39)} ${h.toPrecision(3).padStart(10)}   ${keep.join(' ')}`);
  }
}

// --corner: each listed state's class rate for each key value, bonds + site
const corner = (opt('corner', '') || '').split(';').filter(Boolean);
if (corner.length) {
  console.log(`\nstate: its class's attempts a second (sum B_d + site bound) for each key value`);
  for (const t of corner) {
    const s = code(t), parts = [];
    for (let v = 0; v < NV; v++) { const b = boundsAt(s, v); parts.push(`${vName(v) || 'any'} ${(b.tight + b.site).toPrecision(4)}${b.site ? ` (site ${b.site})` : ''}`); }
    console.log(`${t}: ${parts.join(', ')}`);
  }
}
