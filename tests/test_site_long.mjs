// Constant-rate site reactions on a state of more than 32 bits
// (models/test/site_long.pl): a marked cell decays at rate 1, so after time
// 1 a share exp(-1) of the board is left marked, under each kernel that
// runs site reactions. (A thinning step for time-dependent site rates read
// the long entry's new state as an expression index, and no site outcome
// fired.)
// tests/test_site_long.mjs OUT_SITE_LONG
import fs from 'node:fs';
import assert from 'node:assert/strict';
import { instantiate, encode } from '../runtime/rd_runtime.mjs';

const dir = process.argv[2];
const meta = JSON.parse(fs.readFileSync(`${dir}/model.json`));
const wasm = fs.readFileSync(`${dir}/model.wasm`);
assert.ok(meta.state_bits > 32, `a state of ${meta.state_bits} bits`);
const N = 64, n = N * N, marked = encode(meta.cell_type, 'v(1,2,3)'), plain = encode(meta.cell_type, 'v(0,0,0)');
const out = [];
for (const kernel of ['uniformized', 'clocked', 'direct']) {
  const sim = await instantiate(wasm, meta);
  sim.configure(N, N); sim.seed(11);
  if (sim.switching) sim.setKernel(kernel);
  sim.grid().fill(BigInt(marked)); sim.initClocks();
  sim.runUntil(1);
  const left = [...sim.grid()].filter(c => c === BigInt(marked)).length, gone = [...sim.grid()].filter(c => c === BigInt(plain)).length;
  assert.equal(left + gone, n, `${kernel}: every cell marked or v(0,0,0)`);
  const want = n * Math.exp(-1), sd = Math.sqrt(n * Math.exp(-1) * (1 - Math.exp(-1)));
  assert.ok(Math.abs(left - want) < 5 * sd, `${kernel}: ${left} marked cells left at time 1, expected ${want.toFixed(0)} +- ${sd.toFixed(0)}`);
  out.push(`${kernel} ${left}`);
}
console.log(`site_long: constant site rates on a ${meta.state_bits}-bit state, marked cells left at time 1 (expected ${(n * Math.exp(-1)).toFixed(0)}): ${out.join(', ')}`);
