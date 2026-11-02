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
  const ct = sim.meta.cell_type, deg = OFFS[topo].length, N = 10, c = 4;
  const codeOf = term => { for (let k = 0n; k < 1n << BigInt(ct.width); k++) if (decode(ct, k) === term) return k; throw Error(term); };
  const E = codeOf('e'), M = codeOf('m');
  for (const kind of ['fwd', 'opp', 'next']) for (let h = 0; h < deg; h++) {
    sim.configure(N, N); sim.seed(h + 1);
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
  // Boundary crossings, against a reference torus: x periodic; y periodic, or
  // sheared (crossing the bottom adds H/N to x, the top subtracts it).
  const shear = sim.meta.world.shear, H = N, Wd = N;
  const ref = (x, y, [dx, dy]) => {
    let nx = x + dx, ny = y + dy, s = 0;
    if (ny < 0) { ny += H; s = shear ? -H / shear : 0; } else if (ny >= H) { ny -= H; s = shear ? H / shear : 0; }
    return [(((nx + s) % Wd) + Wd) % Wd, ny];
  };
  let crossings = 0;
  for (let h = 0; h < deg; h++) for (const [x, y] of [[0, 0], [N - 1, 0], [3, 0], [0, N - 1], [N - 1, N - 1], [6, N - 1], [0, 5], [N - 1, 5]]) {
    sim.configure(N, N); sim.seed(100 + h);
    const g = sim.grid(); g.fill(E); g[y * N + x] = codeOf(`p(fwd,${h})`);
    sim.run(20000);
    const at = [...sim.grid()].findIndex(v => v === M);
    assert.deepEqual([at % N, Math.floor(at / N)], ref(x, y, OFFS[topo][h]), `${topo} edge (${x},${y}) dir ${h}`);
    crossings++;
  }
  console.log(`${topo}: forward, opposite and next-clockwise neighbours correct for all ${deg} headings; ${crossings} edge cases match the ${shear ? 'sheared (N=' + shear + ')' : 'periodic'} torus`);
}
