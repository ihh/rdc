// Fast particles on a Pipeline board: what each kind of cell costs the
// clocked kernel, what it does with it, how often the board's rules make
// it and how long it lasts (spec/rate-budget.md).
//   node tools/fast_census.mjs PLAIN_DIR [--arena=W] [--add=kind:N,...] [--warm=S] [--worst=state;state] [--corner=state;state]
//
// For the board after S seconds (the level with a runner joined as the
// player, or a bare arena), per kind (the outer functor, fixed(K) by K):
//   cells     how many there are
//   armed     how many are past their clock's delay (all, for a state with no clock)
//   attempts  the clocked kernel's attempts a second from the armed ones: the
//             class rate deg * M_alt (+ the site bound), the rate before
//             direction bounds, and the sum of the direction bounds instead,
//             the kernel's rate (Simulation.TIGHT_DIRECTIONS)
//   hazard    the rate at which the armed ones' attempts fire, from the module's
//             tables (enumerate, which reads no cursor: every key off)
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
// minimize the hazard the pair puts on it): a positive value bounds its
// lifetime, wherever it is, by an exponential of that rate (after its clock's
// delay); zero means some neighborhood keeps it as it is.
import fs from 'node:fs'; import path from 'node:path';
import { createRequire } from 'node:module';
import { instantiate, decode, typeCodes } from '../runtime/rd_runtime.mjs';
import { Game } from '../runtime/rd_game.mjs';

const args = process.argv.slice(2);
const opt = (k, d) => { const a = args.find(x => x.startsWith(`--${k}=`)); return a ? a.slice(k.length + 3) : d; };
const [dir] = args.filter(a => !a.startsWith('--'));
const ARENA = Number(opt('arena', 0)), WARM = Number(opt('warm', 0.5));
const root = path.resolve(path.dirname(new URL(import.meta.url).pathname), '..');
const meta = JSON.parse(fs.readFileSync(`${dir}/model.json`)), wasm = fs.readFileSync(`${dir}/model.wasm`);
const ct = meta.cell_type, deg = meta.world.degree, OFF = meta.world.neighbours;
const DIR = 61n, LOW = (1n << DIR) - 1n;     // b's direction bits (r/6)
const C = new Map(); for (const c of typeCodes(ct)) { const t = decode(ct, c); if (!C.has(t)) C.set(t, c); }
const code = t => { if (!C.has(t)) throw new Error('no state ' + t); return C.get(t); };
const kindOf = t => t.startsWith('fixed(') ? t.slice(6).replace(/[(),].*$/, '') : t.replace(/\(.*$/, '');
const KINDS = { runner: 'me(k(thief,none,none),4,6,1,0)', flame: 'm(0)', rope: 'rope(line,null,null,loose)',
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

const cls = meta.clocks.classes, SM = meta.clocks.site_bound || 0;
const rateLoose = a => { const c = cls[sim.x.clock_class(a)]; return c.alt_bound > 0 || SM ? deg * c.alt_bound + SM : 0; };
const rateTight = a => { const c = cls[sim.x.clock_class(a)]; return (c.dir_bounds ? c.dir_bounds.reduce((x, y) => x + y, 0) : deg * c.alt_bound) + SM; };
const memo = new Map();
const outs = (a, b, d) => {
  const k = `${a},${b},${d}`; let o = memo.get(k);
  if (!o) { o = sim.outcomes(a, b | (BigInt(d) << DIR)).map(([c, e, r]) => [c, e & LOW, r]); memo.set(k, o); }
  return o;
};
const g = sim.grid(), W = N, H = g.length / N;
const nb = (i, d) => { const x = i % W, y = Math.floor(i / W); return ((y + OFF[d][1] + H) % H) * W + (x + OFF[d][0] + W) % W; };
const opp = d => (d + deg / 2) % deg;
// the hazard that takes state s at site i (its neighbors as on the board) to
// another state, from its own attempts and its neighbors' at it, and where it goes
// What becomes of the particle in state s when an outcome rewrites its cell
// to mine and its partner's (which held was) to theirs: it moved if its kind
// went to the partner's cell, which held another kind, and left its own;
// else it is what its cell now holds.
const kindCache = new Map();
const kindC = x => { let k = kindCache.get(x); if (k === undefined) { k = kindOf(decode(ct, x)); kindCache.set(x, k); } return k; };
const next = (s, mine, theirs, was) => kindC(theirs) === kindC(s) && kindC(was) !== kindC(s) && kindC(mine) !== kindC(s) ? theirs : mine;
function exits(i, s) {
  const to = new Map(); let h = 0;
  for (let d = 0; d < deg; d++) {
    const j = nb(i, d), b = g[j];
    for (const [c, e, r] of outs(s, b, d)) { const n = next(s, c, e, b); if (r > 0 && n !== s) { h += r; to.set(n, (to.get(n) || 0) + r); } }
    for (const [c, e, r] of outs(b, s, opp(d))) { const n = next(s, e, c, b); if (r > 0 && n !== s) { h += r; to.set(n, (to.get(n) || 0) + r); } }
  }
  return { h, to };
}
// expected time until state s at i leaves the set of kinds `fast`, through
// chains of fast states at the same site, to depth k
const FAST = 100;   // a kind is fast if its cells' tight attempt rate exceeds this
function life(i, s, k = 4) {
  const { h, to } = exits(i, s);
  if (!(h > 0)) return Infinity;
  const c = cls[sim.x.clock_class(s)];
  let t = 1 / h + (c.delay ? c.mean : 0);   // (a clocked state waits out its delay first)
  if (k > 0) for (const [c, r] of to) if (rateTight(c) > FAST) t += (r / h) * life(i, c, k - 1);
  return t;
}

const mem = sim.x.memory.buffer, armed = new Uint8Array(mem, new Uint32Array(mem, meta.clocks.armed_slot, 1)[0], g.length);
const by = new Map();
const row = k => { if (!by.has(k)) by.set(k, { cells: 0, loose: 0, tight: 0, hazard: 0, made: 0, nMade: 0, ex: null }); return by.get(k); };
for (let i = 0; i < g.length; i++) {
  const a = g[i], t = decode(ct, a), e = row(kindOf(t));
  const on = cls[sim.x.clock_class(a)].delay ? armed[i] : 1;   // (a cell in its delay does not attempt)
  e.cells++; e.armed = (e.armed || 0) + on; e.loose += on * rateLoose(a); e.tight += on * rateTight(a); e.ex = e.ex || t;
  for (let d = 0; d < deg; d++) for (const [, , r] of outs(a, g[nb(i, d)], d)) e.hazard += on * r;
  // what this cell's attempts make, at i and at its neighbor
  for (let d = 0; d < deg; d++) {
    const j = nb(i, d), b = g[j];
    for (const [c, e2, r] of outs(a, b, d)) {
      if (!(r > 0)) continue;
      // (a kind is made when the outcome leaves more cells of it than
      // before: a move or a swap makes nothing)
      const ks = [a, b, c, e2].map(x => kindOf(decode(ct, x)));
      for (const [site, before, after, kb, ka] of [[i, a, c, ks[0], ks[2]], [j, b, e2, ks[1], ks[3]]]) {
        if (after === before || ka === kb) continue;
        const net = (ks[2] === ka) + (ks[3] === ka) - (ks[0] === ka) - (ks[1] === ka);
        if (net <= 0) continue;
        const f = row(ka); f.made += r;
        if (rateTight(after) > FAST) {
          const L = life(site, after); f.nMade += r * L; f.lifeW = (f.lifeW || 0) + r * L;
          if (process.env.DEBUG && L === Infinity) console.log('stuck', site, decode(ct, after), [...exits(site, after).to].map(([x, q]) => `${decode(ct, x)}:${q}`), [0, 1, 2, 3, 4, 5, 6, 7].map(d => decode(ct, g[nb(site, d)])).join(' '));
        }
      }
    }
  }
}
console.log(`# ${ARENA ? `arena ${N}x${N}` : 'level'} after ${WARM} s, t = ${sim.time().toFixed(2)}; site bound ${SM} a cell`);
console.log('kind              cells  armed   attempts/s (deg*M_alt)   (sum B_d)      hazard/s   used     made/s     life s    n made  example');
let tl = 0, tt = 0, th = 0;
for (const [k, e] of [...by.entries()].sort((a, b) => b[1].loose - a[1].loose)) {
  tl += e.loose; tt += e.tight; th += e.hazard;
  const L = e.made > 0 && e.lifeW !== undefined ? e.lifeW / e.made : null;
  console.log(`${k.padEnd(16)} ${String(e.cells).padStart(6)} ${String(e.armed).padStart(6)} ${e.loose.toExponential(2).padStart(14)} ${e.tight.toExponential(2).padStart(19)} ${e.hazard.toExponential(2).padStart(13)} ${(e.loose ? 100 * e.hazard / e.loose : 0).toPrecision(2).padStart(7)}% ${e.made.toExponential(2).padStart(10)} ${L === null ? '-'.padStart(9) : L.toExponential(2).padStart(9)} ${e.nMade.toPrecision(2).padStart(9)}  ${e.ex}`);
}
console.log(`total            ${String(g.length).padStart(6)}        ${tl.toExponential(2).padStart(14)} ${tt.toExponential(2).padStart(19)} ${th.toExponential(2).padStart(13)} ${(100 * th / tl).toPrecision(2).padStart(7)}%`);

// worst case: the least exit hazard over every neighborhood
const worst = (opt('worst', '') || '').split(';').filter(Boolean);
if (worst.length) {
  const all = [...C.values()];
  console.log('\nstate                                   least exit hazard/s (sum over directions of the least over neighbors)   neighbor that holds it, by direction');
  for (const t of worst) {
    const s = code(t); let h = 0; const keep = [];
    for (let d = 0; d < deg; d++) {
      let best = Infinity, who = null;
      for (const b of all) {
        let x = 0;
        for (const [c, e, r] of outs(s, b, d)) if (next(s, c, e, b) !== s) x += r;
        for (const [c, e, r] of outs(b, s, opp(d))) if (next(s, e, c, b) !== s) x += r;
        if (x < best) { best = x; who = b; if (x === 0) break; }
      }
      memo.clear();
      h += best; keep.push(best === 0 ? decode(ct, who) : `${decode(ct, who)}:${best}`);
    }
    console.log(`${t.padEnd(39)} ${h.toPrecision(3).padStart(10)}   ${keep.join(' ')}`);
  }
}

// --corner: for each listed state, its bound with every key off (no cursor
// on it): per direction the largest total rate of its own attempts over all
// neighbors, against its class's direction bounds, which hold every key on
const corner = (opt('corner', '') || '').split(';').filter(Boolean);
if (corner.length) {
  const all = [...C.values()];
  console.log('\nstate                                   no cursor: sum_d max_b   class: sum B_d   by direction (no cursor)');
  for (const t of corner) {
    const s = code(t), per = [];
    for (let d = 0; d < deg; d++) {
      let best = 0;
      for (const b of all) { let x = 0; for (const [, , r] of sim.outcomes(s, b | (BigInt(d) << DIR))) x += r; if (x > best) best = x; }
      per.push(best);
    }
    const c = cls[sim.x.clock_class(s)];
    console.log(`${t.padEnd(39)} ${per.reduce((x, y) => x + y, 0).toPrecision(3).padStart(10)} ${(c.dir_bounds || []).reduce((x, y) => x + y, 0).toPrecision(3).padStart(17)}   ${per.map(x => x.toPrecision(3)).join(' ')}`);
  }
}
