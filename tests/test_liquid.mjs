// A liquid whose cells evaporate by the share of their neighbours unlike
// themselves (models/test/liquid.pl). Lone droplets in empty space evaporate
// at the full rate: after half a time unit about e^-0.5 of them remain.
// From a random mix the liquid gathers: liquid and vapour together are
// conserved exactly, the drops become fewer and larger, and a liquid cell's
// neighbours are more often liquid.
//   node tests/test_liquid.mjs
import fs from 'node:fs'; import os from 'node:os'; import path from 'node:path';
import { spawnSync } from 'node:child_process';
import assert from 'node:assert/strict';
import { instantiate, decode } from '../runtime/rd_runtime.mjs';

const root = path.resolve(path.dirname(new URL(import.meta.url).pathname), '..');
const out = fs.mkdtempSync(path.join(os.tmpdir(), 'rdc-liq-'));
const r = spawnSync('swipl', ['rdc.pl', '--', 'models/test/liquid.pl', out], { cwd: root, encoding: 'utf8' });
assert.equal(r.status, 0, r.stderr || r.stdout);
const meta = JSON.parse(fs.readFileSync(`${out}/model.json`));
const sim = await instantiate(fs.readFileSync(`${out}/model.wasm`), meta);
fs.rmSync(out, { recursive: true });
const code = t => { for (let c = 0n; c < 4n; c++) { try { if (decode(meta.cell_type, c) === t) return c; } catch {} } throw new Error(t); };
const EMPTY = code('empty'), LIQ = code('liquid'), VAP = code('vapour');
const offs = meta.world.neighbours;

// --- lone droplets: evaporation at the full rate
{
  const N = 64; sim.configure(N, N); sim.seed(1);
  const g = sim.grid(); g.fill(EMPTY);
  const cells = [];
  for (let y = 2; y < N; y += 6) for (let x = 2; x < N; x += 6) { g[y * N + x] = LIQ; cells.push(y * N + x); }
  const t0 = sim.time();
  while (sim.time() - t0 < 0.5) sim.run(N * N / 16);
  const T = sim.time() - t0, grid = [...sim.grid()];
  const left = grid.filter(c => c === LIQ).length / cells.length, want = Math.exp(-T);
  const sd = Math.sqrt(want * (1 - want) / cells.length);
  assert.ok(Math.abs(left - want) < 4 * sd + 0.03, `lone droplets: ${(100 * left).toFixed(0)}% left after ${T.toFixed(2)} time units, expected ${(100 * want).toFixed(0)}%`);
  console.log(`liquid: ${cells.length} lone droplets, ${(100 * left).toFixed(0)}% left after ${T.toFixed(2)} time units (e^-t: ${(100 * want).toFixed(0)}%)`);
}

// --- a random mix gathers into drops
{
  const N = 64; sim.configure(N, N); sim.seed(2);
  const g = sim.grid();
  let rng = 5; const rand = () => (rng = (rng * 1103515245 + 12345) % 2147483648) / 2147483648;
  for (let i = 0; i < N * N; i++) g[i] = rand() < 0.3 ? LIQ : EMPTY;
  const nbr = (i, d) => ((Math.floor(i / N) + offs[d][1] + N) % N) * N + ((i % N) + offs[d][0] + N) % N;
  const stats = cells => {
    let liq = 0, vap = 0, like = 0;
    for (let i = 0; i < N * N; i++) {
      if (cells[i] === VAP) vap++;
      if (cells[i] !== LIQ) continue;
      liq++; for (let d = 0; d < 8; d++) if (cells[nbr(i, d)] === LIQ) like++;
    }
    // drops: liquid clusters (8-connected)
    const seen = new Uint8Array(N * N); let drops = 0;
    for (let i = 0; i < N * N; i++) if (cells[i] === LIQ && !seen[i]) {
      drops++; const st = [i]; seen[i] = 1;
      while (st.length) { const c = st.pop(); for (let d = 0; d < 8; d++) { const j = nbr(c, d); if (cells[j] === LIQ && !seen[j]) { seen[j] = 1; st.push(j); } } }
    }
    return { liq, vap, matter: liq + vap, likeShare: like / (8 * liq), drops, mean: liq / drops };
  };
  const s0 = stats([...g]);
  let s1;
  for (let k = 0; k < 1000; k++) {
    sim.run(N * N);
    s1 = stats([...sim.grid()]);
    assert.equal(s1.matter, s0.matter, `sweep ${k}: liquid and vapour together are conserved`);
  }
  assert.ok(s1.drops < s0.drops / 2 && s1.mean > 2 * s0.mean && s1.likeShare > s0.likeShare + 0.1,
    `the liquid gathers: drops ${s0.drops} to ${s1.drops}, mean size ${s0.mean.toFixed(1)} to ${s1.mean.toFixed(1)}, liquid neighbours ${(100 * s0.likeShare).toFixed(0)}% to ${(100 * s1.likeShare).toFixed(0)}%`);
  console.log(`liquid: from a random 30% mix over 1,000 sweeps the liquid gathered: ${s0.drops} drops to ${s1.drops}, mean size ${s0.mean.toFixed(1)} to ${s1.mean.toFixed(1)} cells, `
    + `a liquid cell's neighbours liquid ${(100 * s0.likeShare).toFixed(0)}% to ${(100 * s1.likeShare).toFixed(0)}%; liquid and vapour conserved (${s1.vap} vapour at the end)`);
}
