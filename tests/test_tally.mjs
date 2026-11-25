// Site reactions with tally/2 (lib/rd_site.pl): the uniformized kernel's
// site attempts against an independent Gillespie simulation of asynchronous
// Life and of a model tallying two patterns, and the Ising ferromagnet
// ordered below its critical point and disordered above it.
// tests/test_tally.mjs OUT_LIFE OUT_ISING_COLD OUT_ISING_HOT OUT_TALLY2
import fs from 'node:fs';
import assert from 'node:assert/strict';
import { instantiate, decode } from '../runtime/rd_runtime.mjs';

const [lifeDir, coldDir, hotDir, twoDir] = process.argv.slice(2);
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
  // the kernel: uniformized attempts, exactly T / dt of them
  let sumK = 0, sumK2 = 0;
  for (let k = 0; k < runs; k++) {
    const sim = await instantiate(bytes, meta);
    sim.configure(N, N); sim.seed(k + 1);
    const g = sim.grid(); start.forEach((v, i) => { g[i] = v ? A : D; });
    const n = Math.round(T * N * N * meta.world.degree * meta.bound);
    sim.run(n);
    const live = [...sim.grid()].filter(c => c === A).length; sumK += live; sumK2 += live * live;
  }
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
  console.log(`tally: asynchronous Life, mean live cells at t = ${T}: kernel ${mK.toFixed(2)}, Gillespie ${mG.toFixed(2)}`);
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
  let sumK = 0, sumK2 = 0;
  for (let k = 0; k < runs; k++) {
    const sim = await instantiate(bytes, meta);
    sim.configure(N, N); sim.seed(k + 1);
    const g = sim.grid(); start.forEach((v, i) => { g[i] = code[v]; });
    sim.run(Math.round(T * N * N * meta.world.degree * meta.bound));
    const nb = [...sim.grid()].filter(c => c === code[1]).length; sumK += nb; sumK2 += nb * nb;
  }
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
  console.log(`tally: two patterns, mean b cells at t = ${T}: kernel ${mK.toFixed(2)}, Gillespie ${mG.toFixed(2)}`);
}

// --- Ising: from all up, magnetisation stays near 1 at beta 0.7 and falls
// to about 0 at beta 0.25 (the critical point is 0.4407)
for (const [dir, cold] of [[coldDir, true], [hotDir, false]]) {
  const { meta, bytes } = await load(dir);
  const N = 32, U = codeOf(meta, 'up');
  const sim = await instantiate(bytes, meta);
  sim.configure(N, N); sim.seed(3); sim.grid().fill(U);
  sim.run(Math.round(30 * N * N * meta.world.degree * meta.bound));
  const m = [...sim.grid()].reduce((a, c) => a + (c === U ? 1 : -1), 0) / (N * N);
  if (cold) assert.ok(m > 0.9, `Ising at beta 0.7 stays ordered (m = ${m.toFixed(3)})`);
  else assert.ok(Math.abs(m) < 0.25, `Ising at beta 0.25 disorders (m = ${m.toFixed(3)})`);
  console.log(`tally: Ising at beta ${cold ? 0.7 : 0.25}, magnetisation ${m.toFixed(3)} after 30 units`);
}
console.log('tally: all checks passed');
