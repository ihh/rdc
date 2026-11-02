// time/1: kernel exp/sin/cos accuracy; per-pair rates at several times match
// the reference; time-inhomogeneous decay matches its closed form.
import fs from 'node:fs';
import assert from 'node:assert/strict';
import { instantiate } from '../runtime/rd_runtime.mjs';
const load = async d => instantiate(fs.readFileSync(`${d}/model.wasm`), JSON.parse(fs.readFileSync(`${d}/model.json`)));

// 1. math
{
  const sim = await load('out/seasonal'); const worst = { exp: 0, sin: 0, cos: 0 };
  for (let i = 0; i < 200000; i++) {
    const x = (Math.random() - 0.5) * 1400, y = (Math.random() - 0.5) * 200;
    const e = Math.abs(sim.x.exp(x) - Math.exp(x)) / Math.max(Math.exp(x), 1e-300);
    worst.exp = Math.max(worst.exp, e);
    worst.sin = Math.max(worst.sin, Math.abs(sim.x.sin(y) - Math.sin(y)));
    worst.cos = Math.max(worst.cos, Math.abs(sim.x.cos(y) - Math.cos(y)));
  }
  console.log(`exp worst relative error ${worst.exp.toExponential(2)}; sin, cos worst absolute error ${worst.sin.toExponential(2)}, ${worst.cos.toExponential(2)} (|x| < 100)`);
  assert.ok(worst.exp < 1e-14 && worst.sin < 1e-14 && worst.cos < 1e-14);
}

// 2. per-pair rates at several times
for (const d of ['out/seasonal', 'out/timed_mix']) {
  const sim = await load(d), vec = JSON.parse(fs.readFileSync(`${d}/vectors.json`));
  sim.configure(8, 8); let n = 0;
  for (const { t, pairs } of vec.at) {
    sim.setTime(t);
    for (const { a, b, ch } of pairs) {
      const A = BigInt(a), B = BigInt(b), got = new Map();
      for (const [c, e, r] of sim.outcomes(A, B)) {
        if ((c === A && e === B) || r === 0) continue;
        const k = `${c},${e}`; got.set(k, (got.get(k) || 0) + r);
      }
      const want = new Map(ch.map(([c, e, r]) => [`${c},${e}`, r]));
      assert.equal(got.size, want.size, `${d} t=${t} pair ${a},${b}`);
      for (const [k, r] of want) assert.ok(Math.abs(got.get(k) - r) <= 1e-13 * Math.max(1, r), `${d} t=${t} ${k}: ${got.get(k)} vs ${r}`);
      n++;
    }
  }
  console.log(`${sim.meta.source}: rates match the reference for ${n} pair/time combinations`);
}

// 3. seasonal decay: surviving fraction exp(-0.3 k (t + 1 - cos t))
{
  const sim = await load('out/seasonal');
  const A = BigInt(sim.meta.cell_type.alts.findIndex(x => x.skeleton === 'a'));
  const N = 160; sim.configure(N, N); sim.seed(21); sim.grid().fill(A);
  for (const tt of [0.3, 0.8, 1.6, 2.6]) {
    while (sim.time() < tt) sim.run(256);
    const t = sim.time(), frac = sim.grid().filter(x => x === A).length / (N * N);
    const want = Math.exp(-0.3 * sim.deg * (t + 1 - Math.cos(t))), sd = Math.sqrt(want * (1 - want) / (N * N));
    console.log(`seasonal decay t=${t.toFixed(3)}: fraction ${frac.toFixed(4)} vs ${want.toFixed(4)} (sd ${sd.toFixed(4)})`);
    assert.ok(Math.abs(frac - want) < 5 * sd + 2e-4, `t=${t}`);
  }
}
