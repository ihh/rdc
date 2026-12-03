// Compile cost against the state count: models/test/scale_bag.pl with a bag
// of K slots (K = 1 to 6, 2,193 to 2,281,701,393 legal states, the program
// the same size) compiled with --lower=auto. From K = 2 on, each compile's
// CPU time and peak stack must stay within a factor of the K = 2 compile's
// (the work follows the program, not the states), and the K = 6 module
// must match the reference on sampled pairs (tests/test_wasm.mjs).
//   node tests/test_scale.mjs [--max-k=6]
import fs from 'node:fs'; import path from 'node:path';
import { spawnSync } from 'node:child_process';
import assert from 'node:assert/strict';

const root = path.resolve(path.dirname(new URL(import.meta.url).pathname), '..');
const maxK = +((process.argv.find(a => a.startsWith('--max-k=')) || '--max-k=6').slice(8));
const src = fs.readFileSync(path.join(root, 'models/test/scale_bag.pl'), 'utf8');
const outRoot = path.join(root, 'out/scale');
fs.mkdirSync(outRoot, { recursive: true });

function model(k) {
  const vs = Array.from({ length: k }, (_, i) => `S${i + 1}`);
  const empty = `b(${Array(k).fill('none').join(', ')})`;
  return src
    .replace(/^bag\(b\(S1\)\) :- slot\(S1\)\..*$/m, `bag(b(${vs.join(', ')})) :- ${vs.map(v => `slot(${v})`).join(', ')}.`)
    .replace('c(plain, p(3, 3, b(none)))', `c(plain, p(3, 3, ${empty}))`)
    .replace("include('../lib/rows.pl')", `include('${path.join(root, 'models/lib/rows.pl')}')`);
}

const rows = [];
for (let k = 1; k <= maxK; k++) {
  const file = path.join(outRoot, `scale_bag_${k}.pl`), out = path.join(outRoot, `k${k}`);
  fs.writeFileSync(file, model(k));
  const args = ['rdc.pl', '--', file, out, '--lower=auto', '--no-cache'];
  if (k === maxK) args.push('--vectors=500');
  const t0 = process.hrtime.bigint();
  const r = spawnSync('swipl', args, { cwd: root, encoding: 'utf8', env: { ...process.env, RDC_STAGES: '1' }, maxBuffer: 1 << 26 });
  const wall = Number(process.hrtime.bigint() - t0) / 1e9;
  if (r.status !== 0) { process.stderr.write(r.stderr.split('\n').slice(-20).join('\n')); process.exit(1); }
  let cpu = 0, stack = 0;
  for (const m of r.stderr.matchAll(/%%rdc-stage \S+ ([\d.]+) s \(global [\d.]+ MB, stacks ([\d.]+) MB/g)) { cpu += +m[1]; stack = Math.max(stack, +m[2]); }
  const states = +(/compiled \S+: ([\d,]+) states/.exec(r.stdout) || [0, '0'])[1].replace(/,/g, '');
  rows.push({ k, states, cpu, wall, stack });
  console.log(`K=${k}: ${states.toLocaleString('en-US')} states, ${cpu.toFixed(1)} s CPU, ${wall.toFixed(1)} s wall, peak stack ${stack.toFixed(1)} MB`);
}
assert.ok(rows.at(-1).states > 1e9 || maxK < 6, 'the largest model has over 10^9 states');
const ref = rows.find(r => r.k === 2) || rows[0];
for (const r of rows.filter(r => r.k >= ref.k)) {
  // (the K = maxK compile also writes test vectors: its time is left out)
  if (r.k < maxK) assert.ok(r.cpu <= 2.5 * ref.cpu + 2, `K=${r.k}: ${r.cpu.toFixed(1)} s against ${ref.cpu.toFixed(1)} s at K=${ref.k}`);
  assert.ok(r.stack <= 2.5 * ref.stack + 16, `K=${r.k}: peak stack ${r.stack} MB against ${ref.stack} MB at K=${ref.k}`);
}
const w = spawnSync('node', ['tests/test_wasm.mjs', path.join(outRoot, `k${maxK}`)], { cwd: root, encoding: 'utf8' });
process.stdout.write(w.stdout); if (w.status !== 0) { process.stderr.write(w.stderr); process.exit(1); }
console.log(`scale: ${rows[0].states.toLocaleString('en-US')} to ${rows.at(-1).states.toLocaleString('en-US')} states, compile CPU ${rows.map(r => r.cpu.toFixed(1)).join(', ')} s, peak stack ${rows.map(r => r.stack.toFixed(0)).join(', ')} MB`);
