// States wider than 64 bits (models/test/wide_state.pl, 84 bits in two
// words; models/test/wide_clocked.pl, the same with declared clocks).
// Under each kernel (uniformized, clocked, sum tree, direct; the declared
// clocks' event kernel) a board of walkers, food and a bonded chain runs
// and must keep what the rules keep: every cell a legal state, every
// walker's id, badge and experience (fields in both words that only move)
// those of a walker it started as, ranks only rising, the chain's
// segments and cargo, and every bond's two ports pointing at each other.
// The kernels' laws agree: the mean numbers of walkers, of food and of
// angry walkers, the mean gold and the mean rank after a time are within
// sampling error of the uniformized kernel's. (tests/test_wasm.mjs checks
// each pair's outcomes against the reference; tests/test_layout.mjs the
// packed layout against the aligned one.)
//   node tests/test_wide.mjs OUT_WIDE_STATE [OUT_WIDE_CLOCKED]
import fs from 'node:fs';
import assert from 'node:assert/strict';
import { instantiate, decode } from '../runtime/rd_runtime.mjs';

const [wideDir, clockedDir] = process.argv.slice(2);
const load = async d => {
  const meta = JSON.parse(fs.readFileSync(`${d}/model.json`));
  return { meta, bytes: fs.readFileSync(`${d}/model.wasm`) };
};

// a state's code from its alternative's name and its fields' values, in
// hole order (each field a union of constants, as this model's are)
function mk(ct, name, ...vals) {
  const i = ct.alts.findIndex(a => a.skeleton === name || a.skeleton.startsWith(name + '('));
  assert.ok(i >= 0, `no alternative ${name}`);
  let code = BigInt(i);
  for (const f of ct.alts[i].fields) {
    const k = +f.holes[0].replace(/\D/g, ''), v = String(vals[k]);
    const j = f.sub.alts.findIndex(a => a.skeleton === v);
    assert.ok(j >= 0, `${name}: no value ${v} for field ${k}`);
    code |= BigInt(j) << BigInt(ct.tag_width + f.offset);
  }
  return code;
}
const parse = s => { const m = /^(\w+)(?:\((.*)\))?$/.exec(s); return { name: m[1], args: m[2] ? m[2].split(',') : [] }; };

const N = 16, OPP = [2, 3, 0, 1];
function board(sim, meta, rnd) {
  const ct = meta.cell_type, g = sim.grid();
  g.fill(mk(ct, 'empty'));
  let id = 0;
  for (let i = 0; i < N * N; i++) {
    const r = rnd();
    if (r < 0.3) g[i] = mk(ct, 'w', Math.floor(rnd() * 16), Math.floor(rnd() * 64), Math.floor(rnd() * 8), ['scout', 'miner', 'trader'][Math.floor(rnd() * 3)],
                           Math.floor(rnd() * 1024), Math.floor(rnd() * 65536), Math.floor(rnd() * 8), rnd() < 0.5 ? 'calm' : 'angry', 1000 + id++, Math.floor(rnd() * 4096), Math.floor(rnd() * 16));
    else if (r < 0.4) g[i] = mk(ct, 'food', 1 + Math.floor(rnd() * 3));
  }
  // a chain of six segments along row 8, ins pointing left (direction 2), outs right (0)
  for (let k = 0; k < 6; k++) g[8 * N + 4 + k] = mk(ct, 'seg', k === 0 ? 'null' : 2, k === 5 ? 'null' : 0, 10 * k);
}

function check(meta, before, after, what) {
  const terms = after.map(c => decode(meta.cell_type, c));
  assert.ok(terms.every(t => !t.includes('?') && !t.includes('§')), `${what}: every cell a state`);
  const walkers = ts => ts.map(parse).filter(t => t.name === 'w');
  const start = new Map(walkers(before).map(w => [w.args[8], w]));
  for (const w of walkers(terms)) {
    const s = start.get(w.args[8]);
    assert.ok(s, `${what}: walker ${w.args[8]} was on the board`);
    assert.deepEqual([w.args[5], w.args[9]], [s.args[5], s.args[9]], `${what}: walker ${w.args[8]} keeps its experience and badge`);
    assert.ok(+w.args[10] >= +s.args[10], `${what}: walker ${w.args[8]}'s rank only rises`);
    start.delete(w.args[8]);
  }
  const segs = ts => ts.map(parse).filter(t => t.name === 'seg');
  assert.deepEqual(segs(terms).map(s => s.args[2]).sort(), segs(before).map(s => s.args[2]).sort(), `${what}: the chain keeps its segments and cargo`);
  let bonds = 0;
  terms.forEach((t, i) => {
    const s = parse(t); if (s.name !== 'seg') return;
    const x = i % N, y = Math.floor(i / N), off = [[1, 0], [0, 1], [-1, 0], [0, -1]];
    [[0, 1], [1, 0]].forEach(([port, back]) => {
      const d = s.args[port]; if (d === 'null') return;
      const [dx, dy] = off[+d], j = ((y + dy + N) % N) * N + (x + dx + N) % N, p = parse(terms[j]);
      assert.ok(p.name === 'seg' && p.args[back] === String(OPP[+d]), `${what}: the bond at ${x},${y} (${t}) has a partner pointing back (${terms[j]})`);
      bonds++;
    });
  });
  assert.equal(bonds, 10, `${what}: five bonds, two ports each`);
  return terms;
}

function stats(terms) {
  const ps = terms.map(parse), w = ps.filter(p => p.name === 'w');
  return { walkers: w.length, food: ps.filter(p => p.name === 'food').length, angry: w.filter(p => p.args[7] === 'angry').length,
           gold: w.reduce((s, p) => s + +p.args[1], 0), rank: w.reduce((s, p) => s + +p.args[10], 0) };
}

async function runKernels(dir, kernels, T, R) {
  const { meta, bytes } = await load(dir);
  assert.equal(meta.cell_words, 2, `${meta.source}: two words per cell`);
  const out = {};
  for (const k of kernels) {
    const sums = {}, sqs = {};
    let events = 0;
    for (let r = 0; r < R; r++) {
      const sim = await instantiate(bytes, meta);
      sim.configure(N, N); sim.seed(1000 + r);
      let z = 77 + r; const rnd = () => ((z = (Math.imul(z, 1664525) + 1013904223) >>> 0) / 4294967296);
      board(sim, meta, rnd);
      if (sim.switching) sim.setKernel(k);
      const before = [...sim.grid()].map(c => decode(meta.cell_type, c));
      sim.runUntil(T); events += sim.events;
      const terms = check(meta, before, [...sim.grid()], `${meta.source} (${k}, run ${r})`);
      for (const [n, v] of Object.entries(stats(terms))) { sums[n] = (sums[n] || 0) + v; sqs[n] = (sqs[n] || 0) + v * v; }
    }
    out[k] = Object.fromEntries(Object.keys(sums).map(n => { const m = sums[n] / R; return [n, { mean: m, se: Math.sqrt(Math.max(0, sqs[n] / R - m * m) / R) }]; }));
    out[k].events = events / R;
  }
  return { meta, out };
}

function compare(name, out, base) {
  for (const k of Object.keys(out)) {
    if (k === base) continue;
    for (const n of ['walkers', 'food', 'angry', 'gold', 'rank']) {
      const a = out[base][n], b = out[k][n], se = Math.hypot(a.se, b.se) || 1e-9;
      assert.ok(Math.abs(a.mean - b.mean) <= 4.5 * se + 1e-9, `${name}: ${n} under ${k} (${b.mean.toFixed(2)}) against ${base} (${a.mean.toFixed(2)}), se ${se.toFixed(2)}`);
    }
  }
  console.log(`${name}: ` + Object.entries(out).map(([k, s]) => `${k} ${s.walkers.mean.toFixed(1)} walkers, ${s.food.mean.toFixed(1)} food, gold ${s.gold.mean.toFixed(0)}, ${s.events.toFixed(0)} events`).join('; '));
}

const { meta: wm } = await load(wideDir);
// (site reactions run on the uniformized, clocked and direct kernels)
const W = await runKernels(wideDir, wm.site_reactions ? ['uniformized', 'clocked', 'direct'] : ['uniformized', 'clocked', 'sum', 'direct'], 1.0, 40);
compare(`wide state (${W.meta.state_bits} bits, ${W.meta.cell_words} words)`, W.out, 'uniformized');
if (clockedDir) {
  const C = await runKernels(clockedDir, ['clocked'], 1.0, 6);
  console.log(`wide state with declared clocks: the invariants hold (${C.out.clocked.events.toFixed(0)} events a run, ${C.out.clocked.walkers.mean.toFixed(1)} walkers at t = 1)`);
}
console.log('wide states: all checks passed');
