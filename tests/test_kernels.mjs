// Kernels of a switching module (rd_codegen, "Kernel switching"): every
// kernel gives the same law, and so does switching among them at any time.
//   node tests/test_kernels.mjs out/decay out/two_speed out/rps
// * decay: under each kernel, and with the kernel cycling through all of
//   them every 0.25 time units, the a-fraction matches exp(-0.3 k t).
// * two_speed: under each kernel and under 'auto', x and y match their
//   closed forms; 'auto' starts uniformized and leaves it once y has gone.
// * rps: interacting cells. Mean densities over replicates at t = 2 agree
//   between every kernel and the uniformized one (z-test on the difference).
import fs from 'node:fs';
import assert from 'node:assert/strict';
import { instantiate, Simulation } from '../runtime/rd_runtime.mjs';
const load = async d => instantiate(fs.readFileSync(`${d}/model.wasm`), JSON.parse(fs.readFileSync(`${d}/model.json`)));
const [decayDir, twoDir, rpsDir] = process.argv.slice(2);
const counts = sim => { const c = new Map(); for (const v of sim.grid()) c.set(v, (c.get(v) || 0) + 1); return c; };
const close = (got, want, cells, what) => {
  const sd = Math.sqrt(Math.max(want * (1 - want), 1e-9) / cells);
  const ok = Math.abs(got - want) < 5 * sd + 1e-4;
  console.log(`${ok ? 'ok  ' : 'FAIL'} ${what}: ${got.toFixed(5)} (exact ${want.toFixed(5)}, sd ${sd.toExponential(1)})`);
  assert.ok(ok, what);
};
const K = Simulation.KERNELS;

{ // decay: each kernel, then cycling
  const N = 128, cells = N * N;
  for (const mode of [...K, 'cycle']) {
    const sim = await load(decayDir);
    assert.equal(sim.meta.kernel.kind, 'switching');
    sim.configure(N, N); sim.seed(3); sim.grid().fill(0n);
    const k = sim.meta.world.degree;
    for (let q = 1; q <= 8; q++) {
      sim.setKernel(mode === 'cycle' ? K[q % K.length] : mode);
      sim.runUntil(q / 4);
      if (q % 4 === 0) close((counts(sim).get(0n) || 0) / cells, Math.exp(-0.3 * k * sim.time()), cells,
                             `decay (${mode}), a at t = ${sim.time().toFixed(3)}`);
    }
    if (mode === 'cycle') assert.ok(sim.switches >= 7, 'decay: the kernel switched');
  }
}

{ // two speeds
  const N = 256, cells = N * N, a = 0.2, b = 200;
  const X = t => Math.exp(-a * t) / 2, Y = t => Math.exp(-b * t) / 2 + a / (2 * (b - a)) * (Math.exp(-a * t) - Math.exp(-b * t));
  for (const mode of [...K, 'auto']) {
    const sim = await load(twoDir);
    sim.configure(N, N); sim.seed(5); sim.setKernel(mode);
    const g = sim.grid(); for (let i = 0; i < cells; i++) g[i] = BigInt(i % 2);   // x = 0, y = 1 (sorted)
    const used = [];
    for (const T of [0.003, 0.02, 0.5, 2]) {
      sim.runUntil(T); used.push(sim.active);
      const c = counts(sim), t = sim.time();
      close((c.get(0n) || 0) / cells, X(t), cells, `two_speed (${mode}) x at t = ${t.toFixed(4)} (${sim.active})`);
      close((c.get(1n) || 0) / cells, Y(t), cells, `two_speed (${mode}) y at t = ${t.toFixed(4)}`);
    }
    if (mode === 'auto') {
      assert.equal(used[0], 'uniformized', 'two_speed starts uniformized');
      assert.notEqual(used.at(-1), 'uniformized', 'two_speed leaves uniformized');
      console.log(`ok   two_speed (auto): kernels ${used.join(', ')}, ${sim.switches} switch(es)`);
    }
  }
}

{ // rps: kernels against each other
  const N = 48, cells = N * N, reps = 60, T = 2;
  const dens = {};
  for (const mode of K) {
    const xs = [];
    for (let r = 0; r < reps; r++) {
      const sim = await load(rpsDir);
      sim.configure(N, N); sim.seed(100 + r); sim.setKernel(mode);
      let z = 7 + r; const rnd = () => ((z = (Math.imul(z, 1103515245) + 12345) >>> 0) / 4294967296);
      const g = sim.grid(); for (let i = 0; i < cells; i++) g[i] = BigInt(Math.floor(rnd() * 4));
      sim.runUntil(T);
      const c = counts(sim); xs.push([0n, 1n, 2n, 3n].map(v => (c.get(v) || 0) / cells));
    }
    dens[mode] = xs;
  }
  const stats = xs => [0, 1, 2, 3].map(s => { const v = xs.map(x => x[s]), m = v.reduce((a, b) => a + b) / v.length;
    return [m, v.reduce((a, x) => a + (x - m) ** 2, 0) / (v.length - 1) / v.length]; });
  const ref = stats(dens.uniformized);
  for (const mode of K.slice(1)) {
    const st = stats(dens[mode]);
    const zs = st.map(([m, v], s) => (m - ref[s][0]) / Math.sqrt(v + ref[s][1]));
    const ok = zs.every(z => Math.abs(z) < 4);
    console.log(`${ok ? 'ok  ' : 'FAIL'} rps ${N}x${N} t = ${T}, ${reps} replicates: ${mode} vs uniformized, densities ` +
                st.map(([m]) => m.toFixed(4)).join(' ') + ` (z ${zs.map(z => z.toFixed(1)).join(' ')})`);
    assert.ok(ok, `rps ${mode}`);
  }
}
