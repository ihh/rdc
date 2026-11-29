// Site reactions with tally/2 (lib/rd_site.pl): the uniformized kernel's
// site attempts against an independent Gillespie simulation of asynchronous
// Life and of a model tallying two patterns, and the Ising ferromagnet
// ordered below its critical point and disordered above it.
// Rates on a spike basis (synchronous): Life generation by generation
// against a plain implementation, and a rate mixing both kinds.
// tests/test_tally.mjs OUT_LIFE OUT_ISING_COLD OUT_ISING_HOT OUT_TALLY2 OUT_LIFE_SYNC OUT_SWEEP_WEIGHT
import fs from 'node:fs';
import assert from 'node:assert/strict';
import { instantiate, decode } from '../runtime/rd_runtime.mjs';

const [lifeDir, coldDir, hotDir, twoDir, syncDir, weightDir] = process.argv.slice(2);
const load = async dir => { const meta = JSON.parse(fs.readFileSync(`${dir}/model.json`)); return { meta, bytes: fs.readFileSync(`${dir}/model.wasm`) }; };
const codeOf = (meta, t) => { for (let c = 0n; c < 4n; c++) if (decode(meta.cell_type, c) === t) return c; };
function lcg(seed) { let s = seed >>> 0; return () => (s = (Math.imul(s, 1664525) + 1013904223) >>> 0) / 4294967296; }

// --- asynchronous Life on an 8 x 8 Moore torus: mean live count at t = 0.75
{
  const { meta, bytes } = await load(lifeDir);
  const N = 8, T = 0.75, runs = 600, D = codeOf(meta, 'dead'), A = codeOf(meta, 'alive');
  const r0 = lcg(7), start = Array.from({ length: N * N }, () => r0() < 0.4 ? 1 : 0);
  const nbrs = i => { const x = i % N, y = Math.floor(i / N), out = [];
    for (let dy = -1; dy <= 1; dy++) for (let dx = -1; dx <= 1; dx++) if (dx || dy) out.push(((y + dy + N) % N) * N + (x + dx + N) % N);
    return out; };
  const NB = Array.from({ length: N * N }, (_, i) => nbrs(i));
  // the kernels: uniformized attempts, exactly T / dt of them; the direct
  // kernel's events up to T
  const kernel = async kern => {
    let s1 = 0, s2 = 0;
    for (let k = 0; k < runs; k++) {
      const sim = await instantiate(bytes, meta);
      sim.configure(N, N); sim.seed(k + 1); sim.setKernel(kern);
      const g = sim.grid(); start.forEach((v, i) => { g[i] = v ? A : D; });
      if (kern === 'uniformized') sim.run(Math.round(T * N * N * meta.world.degree * meta.bound)); else sim.runUntil(T);
      const live = [...sim.grid()].filter(c => c === A).length; s1 += live; s2 += live * live;
    }
    return [s1, s2];
  };
  const [sumK, sumK2] = await kernel('uniformized'), [sumD, sumD2] = await kernel('direct'), [sumC, sumC2] = await kernel('clocked');
  // Gillespie: each cell flips at rate 1 when the rule says so
  let sumG = 0, sumG2 = 0; const rnd = lcg(99);
  for (let k = 0; k < runs; k++) {
    const s = start.slice(); let t = 0;
    for (;;) {
      const rate = s.map((v, i) => { const n = NB[i].reduce((a, j) => a + s[j], 0); return v ? (n < 2 || n > 3 ? 1 : 0) : (n === 3 ? 1 : 0); });
      const tot = rate.reduce((a, b) => a + b, 0); if (!tot) break;
      t += -Math.log(1 - rnd()) / tot; if (t > T) break;
      let u = rnd() * tot, i = 0; while (u >= rate[i]) u -= rate[i++];
      s[i] = 1 - s[i];
    }
    const live = s.reduce((a, b) => a + b, 0); sumG += live; sumG2 += live * live;
  }
  const mK = sumK / runs, mG = sumG / runs;
  const se = Math.sqrt((sumK2 / runs - mK * mK + sumG2 / runs - mG * mG) / runs);
  assert.ok(Math.abs(mK - mG) < 4 * se, `Life: kernel ${mK.toFixed(2)} against Gillespie ${mG.toFixed(2)} (se ${se.toFixed(2)})`);
  const mD = sumD / runs, seD = Math.sqrt((sumD2 / runs - mD * mD + sumG2 / runs - mG * mG) / runs);
  assert.ok(Math.abs(mD - mG) < 4 * seD, `Life: direct kernel ${mD.toFixed(2)} against Gillespie ${mG.toFixed(2)} (se ${seD.toFixed(2)})`);
  const mC = sumC / runs, seC = Math.sqrt((sumC2 / runs - mC * mC + sumG2 / runs - mG * mG) / runs);
  assert.ok(Math.abs(mC - mG) < 4 * seC, `Life: clocked kernel ${mC.toFixed(2)} against Gillespie ${mG.toFixed(2)} (se ${seC.toFixed(2)})`);
  console.log(`tally: asynchronous Life, mean live cells at t = ${T}: uniformized ${mK.toFixed(2)}, direct ${mD.toFixed(2)}, clocked ${mC.toFixed(2)}, Gillespie ${mG.toFixed(2)}`);
}

// --- the direct kernel on a larger board (its site rates follow the bonds in
// memory) agrees with the uniformized one on Life's live fraction
{
  const { meta, bytes } = await load(lifeDir);
  const A = codeOf(meta, 'alive'), D = codeOf(meta, 'dead'), frac = {};
  for (const kern of ['uniformized', 'direct']) {
    const sim = await instantiate(bytes, meta), N = 96;
    sim.configure(N, N); sim.seed(2); sim.setKernel(kern);
    const g = sim.grid(), r = lcg(3); for (let i = 0; i < g.length; i++) g[i] = r() < 0.3 ? A : D;
    sim.runUntil(10);
    frac[kern] = [...sim.grid()].filter(c => c === A).length / (N * N);
  }
  assert.ok(Math.abs(frac.uniformized - frac.direct) < 0.02, `Life on 96 x 96: ${JSON.stringify(frac)}`);
  console.log(`tally: Life on 96 x 96 at t = 10, live fraction: uniformized ${frac.uniformized.toFixed(3)}, direct ${frac.direct.toFixed(3)}`);
}

// --- two tallied patterns on an 8 x 8 von Neumann torus: mean b count at t = 1
{
  const { meta, bytes } = await load(twoDir);
  const N = 8, T = 1.0, runs = 600, code = ['a', 'b', 'c'].map(t => codeOf(meta, t));
  const r0 = lcg(11), start = Array.from({ length: N * N }, () => Math.floor(r0() * 3));
  const NB = Array.from({ length: N * N }, (_, i) => { const x = i % N, y = Math.floor(i / N);
    return [[1, 0], [0, 1], [-1, 0], [0, -1]].map(([dx, dy]) => ((y + dy + N) % N) * N + (x + dx + N) % N); });
  const rates = s => s.map((v, i) => { const nb = NB[i].filter(j => s[j] === 1).length, nc = NB[i].filter(j => s[j] === 2).length;
    return v === 0 ? [nc < 2 ? nb * nb / 4 : 0, 1] : v === 1 ? [nc >= 1 ? 0.5 : 0, 2] : [0.3, 0]; });
  const kernel = async kern => {
    let s1 = 0, s2 = 0;
    for (let k = 0; k < runs; k++) {
      const sim = await instantiate(bytes, meta);
      sim.configure(N, N); sim.seed(k + 1); sim.setKernel(kern);
      const g = sim.grid(); start.forEach((v, i) => { g[i] = code[v]; });
      if (kern === 'uniformized') sim.run(Math.round(T * N * N * meta.world.degree * meta.bound)); else sim.runUntil(T);
      const nb = [...sim.grid()].filter(c => c === code[1]).length; s1 += nb; s2 += nb * nb;
    }
    return [s1, s2];
  };
  const [sumK, sumK2] = await kernel('uniformized'), [sumD, sumD2] = await kernel('direct'), [sumC, sumC2] = await kernel('clocked');
  let sumG = 0, sumG2 = 0; const rnd = lcg(5);
  for (let k = 0; k < runs; k++) {
    const s = start.slice(); let t = 0;
    for (;;) {
      const rs = rates(s), tot = rs.reduce((a, [r]) => a + r, 0); if (!tot) break;
      t += -Math.log(1 - rnd()) / tot; if (t > T) break;
      let u = rnd() * tot, i = 0; while (u >= rs[i][0]) u -= rs[i++][0];
      s[i] = rs[i][1];
    }
    const nb = s.filter(v => v === 1).length; sumG += nb; sumG2 += nb * nb;
  }
  const mK = sumK / runs, mG = sumG / runs;
  const se = Math.sqrt((sumK2 / runs - mK * mK + sumG2 / runs - mG * mG) / runs);
  assert.ok(Math.abs(mK - mG) < 4 * se, `two patterns: kernel ${mK.toFixed(2)} against Gillespie ${mG.toFixed(2)} (se ${se.toFixed(2)})`);
  const mD = sumD / runs, seD = Math.sqrt((sumD2 / runs - mD * mD + sumG2 / runs - mG * mG) / runs);
  assert.ok(Math.abs(mD - mG) < 4 * seD, `two patterns: direct kernel ${mD.toFixed(2)} against Gillespie ${mG.toFixed(2)} (se ${seD.toFixed(2)})`);
  const mC = sumC / runs, seC = Math.sqrt((sumC2 / runs - mC * mC + sumG2 / runs - mG * mG) / runs);
  assert.ok(Math.abs(mC - mG) < 4 * seC, `two patterns: clocked kernel ${mC.toFixed(2)} against Gillespie ${mG.toFixed(2)} (se ${seC.toFixed(2)})`);
  console.log(`tally: two patterns, mean b cells at t = ${T}: uniformized ${mK.toFixed(2)}, direct ${mD.toFixed(2)}, clocked ${mC.toFixed(2)}, Gillespie ${mG.toFixed(2)}`);
}

// --- Ising: from all up, magnetisation stays near 1 at beta 0.7 and falls
// to about 0 at beta 0.25 (the critical point is 0.4407)
for (const [dir, cold] of [[coldDir, true], [hotDir, false]]) {
  const { meta, bytes } = await load(dir);
  const N = 32, U = codeOf(meta, 'up');
  const sim = await instantiate(bytes, meta);
  sim.configure(N, N); sim.seed(3); sim.setKernel('uniformized'); sim.grid().fill(U);
  sim.run(Math.round(30 * N * N * meta.world.degree * meta.bound));
  const m = [...sim.grid()].reduce((a, c) => a + (c === U ? 1 : -1), 0) / (N * N);
  if (cold) assert.ok(m > 0.9, `Ising at beta 0.7 stays ordered (m = ${m.toFixed(3)})`);
  else assert.ok(Math.abs(m) < 0.25, `Ising at beta 0.25 disorders (m = ${m.toFixed(3)})`);
  console.log(`tally: Ising at beta ${cold ? 0.7 : 0.25}, magnetisation ${m.toFixed(3)} after 30 units`);
}
// --- a spike basis with infinite coefficients: synchronous Life equals
// generation-by-generation Life exactly
{
  const { meta, bytes } = await load(syncDir);
  const N = 24, A = codeOf(meta, 'alive'), D = codeOf(meta, 'dead');
  const sim = await instantiate(bytes, meta);
  sim.configure(N, N); sim.seed(1);
  const r = lcg(21); let s = Array.from({ length: N * N }, () => r() < 0.35 ? 1 : 0);
  const g = sim.grid(); s.forEach((v, i) => { g[i] = v ? A : D; });
  for (let gen = 1; gen <= 12; gen++) {
    s = s.map((v, i) => { const x = i % N, y = Math.floor(i / N); let n = 0;
      for (let dy = -1; dy <= 1; dy++) for (let dx = -1; dx <= 1; dx++) if (dx || dy) n += s[((y + dy + N) % N) * N + (x + dx + N) % N];
      return v ? (n === 2 || n === 3 ? 1 : 0) : (n === 3 ? 1 : 0); });
    sim.runUntil(gen + 0.5);
    const k = [...sim.grid()].map(c => c === A ? 1 : 0);
    assert.deepEqual(k, s, `synchronous Life, generation ${gen}`);
  }
  console.log('tally: spike(1) with infinite coefficients gives classic Life, 12 generations on 24 x 24 identical');
}

// --- a rate A + C G on a spike basis G: A at any time, C at each spike
{
  const { meta, bytes } = await load(weightDir);
  const N = 64, Aa = codeOf(meta, 'a'), B = codeOf(meta, 'b');
  const sim = await instantiate(bytes, meta);
  sim.configure(N, N); sim.seed(9); sim.grid().fill(Aa);
  sim.runUntil(1.5);
  const f1 = [...sim.grid()].filter(c => c === B).length / (N * N);
  sim.runUntil(2.5);
  const f2 = [...sim.grid()].filter(c => c === B).length / (N * N);
  const e1 = 1 - Math.exp(-0.15 - 0.5), e2 = 1 - Math.exp(-0.25 - 1.0);
  assert.ok(Math.abs(f1 - e1) < 0.03 && Math.abs(f2 - e2) < 0.03,
            `0.1 + 0.5 G: at t = 1.5 ${f1.toFixed(3)} (expected ${e1.toFixed(3)}), at t = 2.5 ${f2.toFixed(3)} (${e2.toFixed(3)})`);
  console.log(`tally: rate 0.1 + 0.5 G (spike basis): b fraction ${f1.toFixed(3)} at t = 1.5 (expected ${e1.toFixed(3)}), ${f2.toFixed(3)} at t = 2.5 (${e2.toFixed(3)})`);
}
console.log('tally: all checks passed');

// --- a tally whose condition needs a count above 0 (models/test/tally_threshold.pl):
// its pattern is found although the body fails when the count is 0, and an
// a turns b only with at least four x neighbors
{
  const { spawnSync } = await import('node:child_process'), os = await import('node:os'), path = await import('node:path');
  const out = fs.mkdtempSync(path.join(os.tmpdir(), 'rdc-tally-'));
  const r = spawnSync('swipl', ['rdc.pl', '--', 'models/test/tally_threshold.pl', out, '--world=moore'], { encoding: 'utf8' });
  assert.equal(r.status, 0, r.stderr || r.stdout);
  const { meta, bytes } = await load(out); fs.rmSync(out, { recursive: true });
  assert.ok(meta.site_reactions, 'the site reaction is compiled');
  const sim = await instantiate(bytes, meta), A = codeOf(meta, 'a'), B = codeOf(meta, 'b'), X = codeOf(meta, 'x'), O = codeOf(meta, 'o');
  const N = 16; sim.configure(N, N); sim.seed(3);
  const g = sim.grid(); g.fill(O);
  const put = (x, y, xs) => { g[y * N + x] = A; xs.forEach(([dx, dy]) => { g[(y + dy) * N + x + dx] = X; }); };
  put(3, 3, [[1, 0], [-1, 0], [0, 1], [0, -1]]);            // four x neighbors
  put(10, 10, [[1, 0], [-1, 0], [0, 1]]);                   // three
  sim.runUntil(20);
  assert.equal(sim.grid()[3 * N + 3], B, 'with four x neighbors the a turned b');
  assert.equal(sim.grid()[10 * N + 10], A, 'with three it stayed a');
  console.log('tally: a pattern whose body fails at count 0 is still found; four x neighbors turn an a, three do not');
}

