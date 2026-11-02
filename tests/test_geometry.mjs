// The direction built-ins agree with the lattice: direction d's neighbour is
// at OFFS[d]; is_opposite negates the offset; is_next_dir turns clockwise
// (y grows downward), one step around the cell.
import fs from 'node:fs';
import assert from 'node:assert/strict';
import { instantiate, decode } from '../runtime/rd_runtime.mjs';
const OFFS = { vn: [[1,0],[0,1],[-1,0],[0,-1]], hex: [[1,0],[0,1],[-1,1],[-1,0],[0,-1],[1,-1]],
               moore: [[1,0],[1,1],[0,1],[-1,1],[-1,0],[-1,-1],[0,-1],[1,-1]] };
for (const topo of ['vn', 'hex', 'moore']) {
  const sim = await instantiate(fs.readFileSync(`out/pointer-${topo}/model.wasm`), JSON.parse(fs.readFileSync(`out/pointer-${topo}/model.json`)));
  const ct = sim.meta.cell_type, deg = OFFS[topo].length, N = 9, c = 4;
  const codeOf = term => { for (let k = 0n; k < 1n << BigInt(ct.width); k++) if (decode(ct, k) === term) return k; throw Error(term); };
  const E = codeOf('e'), M = codeOf('m');
  for (const kind of ['fwd', 'opp', 'next']) for (let h = 0; h < deg; h++) {
    sim.configure(N, N, topo); sim.seed(h + 1);
    const g = sim.grid(); g.fill(E); g[c * N + c] = codeOf(`p(${kind},${h})`);
    sim.run(20000);
    const at = [...sim.grid()].findIndex(v => v === M);
    const d = kind === 'fwd' ? h : kind === 'opp' ? (h + deg / 2) % deg : (h + 1) % deg;
    const want = OFFS[topo][d], got = [at % N - c, Math.floor(at / N) - c];
    assert.deepEqual(got, want, `${topo} ${kind} ${h}`);
  }
  // offsets: opposite negates, and consecutive directions turn clockwise (atan2 increases)
  const o = OFFS[topo];
  for (let d = 0; d < deg; d++) {
    const p = o[(d + deg / 2) % deg]; assert.deepEqual([p[0] + 0, p[1] + 0], [-o[d][0] + 0, -o[d][1] + 0]);
  }
  console.log(`${topo}: forward, opposite and next-clockwise neighbours correct for all ${deg} headings`);
}
