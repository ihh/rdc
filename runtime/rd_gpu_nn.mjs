// The policy-value network on the GPU (agent_implementation_plan.md, stage
// 5): WGSL generated from a policy of agent.json, every size a constant,
// checked against the CPU reference (runtime/rd_nn_ref.mjs) by
// tests/test_gpu_nn.mjs. Works on any GPUDevice: the browser's
// (navigator.gpu) or, under node, Dawn's (the `webgpu` package).
//
//   const net = new GpuNet(device, policy, { batch: 512 });
//   net.setParams(params);
//   const { logits, values } = await net.forward(cells, side, n);
//   net.update(minibatch, rate, opts);           // forward, loss, backward, clip, Adam
//   const stats = await net.stats(n);            // the last update's mean loss parts
//
// Kernels, each one thread per output element, in f32:
//   forward    conv (and embed), join, dense, heads; flatten is the same buffer
//   loss       per sample: the PPO loss parts and its derivatives (as sampleLoss)
//   backward   per layer, the input's gradient (one thread per input element)
//              and the parameters' (one thread per parameter and 16 samples,
//              writing a partial sum; then one thread per parameter adds them:
//              nothing needs atomics or zeroing)
//   norm       the gradient's global norm (one workgroup)
//   adam       per parameter: the clip, then Adam
// Parameter layout and shapes come from the reference's Net.
import { Net } from './rd_nn_ref.mjs';

const WG = 64;
const CH = 16;      // samples per partial sum of a parameter's gradient
const PRELUDE = `
struct U { n: u32, rate: f32, c1: f32, c2: f32, maxNorm: f32, clip: f32, vw: f32, ew: f32 }
fn ls(z: f32) -> f32 { return min(z, 0.0) - log(1.0 + exp(-abs(z))); }
fn sg(z: f32) -> f32 { return 1.0 / (1.0 + exp(-z)); }
`;

export class GpuNet {
  constructor(device, policy, { batch }) {
    this.device = device; this.ref = new Net(policy);
    const net = this.ref, B = this.B = Math.max(1, batch);
    this.nk = net.nk; this.np = net.nParams;
    const U = globalThis.GPUBufferUsage;
    const buf = (n, extra = 0) => device.createBuffer({ size: Math.max(16, 4 * n), usage: U.STORAGE | U.COPY_SRC | U.COPY_DST | extra });
    this.P = buf(this.np); this.G = buf(this.np); this.M = buf(this.np); this.V = buf(this.np);
    this.NORM = buf(1);
    this.SC = buf(Math.ceil(B / CH) * this.np);     // partial sums of the gradient, CH samples each
    this.UNI = device.createBuffer({ size: 32, usage: U.UNIFORM | U.COPY_DST });
    this.CELLS = buf(B * net.cellsLen); this.SIDE = buf(B * net.sideLen);
    this.PRESS = buf(B * this.nk); this.OLD = buf(B); this.ADV = buf(B); this.RET = buf(B); this.PARTS = buf(B * 4);
    // activations and their gradients, per layer output (flatten shares its input's)
    const len = s => s.reduce((a, b) => a * b, 1);
    this.act = [this.CELLS]; this.dact = [null];
    for (const l of net.layers) {
      if (l.op === 'flatten') { this.act.push(this.act.at(-1)); this.dact.push(this.dact.at(-1)); }
      else { this.act.push(buf(B * len(l.out))); this.dact.push(buf(B * len(l.out))); }
    }
    this.kernels();
  }

  // a kernel: WGSL body over idx (the thread's index), its buffers in binding
  // order, and its thread count as a function of the batch size n
  kernel(body, bindings, threads, { prelude = '' } = {}) {
    const decl = bindings.map(([name, b, mode], i) => mode === 'uniform'
      ? `@group(0) @binding(${i}) var<uniform> ${name}: U;`
      : `@group(0) @binding(${i}) var<storage, ${mode === 'rw' ? 'read_write' : 'read'}> ${name}: array<f32>;`).join('\n');
    const code = `${PRELUDE}${decl}\n${prelude}
@compute @workgroup_size(${WG}) fn main(@builtin(global_invocation_id) g: vec3u, @builtin(num_workgroups) nw: vec3u) {
  let idx = g.x + g.y * nw.x * ${WG}u;
${body}
}`;
    return this.pipeline(code, bindings, threads);
  }

  pipeline(code, bindings, threads) {
    const d = this.device, module = d.createShaderModule({ code });
    const pipeline = d.createComputePipeline({ layout: 'auto', compute: { module, entryPoint: 'main' } });
    const group = d.createBindGroup({ layout: pipeline.getBindGroupLayout(0),
      entries: bindings.map(([, b], i) => ({ binding: i, resource: { buffer: b } })) });
    return { pipeline, group, threads, code };
  }

  kernels() {
    const net = this.ref, L = net.layers, P = ['P', this.P, 'read'], UN = ['u', this.UNI, 'uniform'];
    const len = s => s.reduce((a, b) => a * b, 1);
    this.fwd = []; this.bwd = [];
    L.forEach((l, li) => {
      const X = this.act[li], Y = this.act[li + 1], DX = this.dact[li], DY = this.dact[li + 1];
      const IN = len(l.in), OUT = len(l.out);
      if (l.op === 'embed' || l.op === 'conv') {
        const [H, W, C] = l.in, [H1, W1, Co] = l.out, { K, S, pad } = l, NW = K * K * C * Co;
        this.fwd.push(this.kernel(`
  if (idx >= u.n * ${OUT}u) { return; }
  let b = idx / ${OUT}u; let r = idx % ${OUT}u;
  let o = r % ${Co}u; let j = (r / ${Co}u) % ${W1}u; let i = r / ${Co * W1}u;
  var s = P[${l.b}u + o];
  for (var ki = 0u; ki < ${K}u; ki++) { for (var kj = 0u; kj < ${K}u; kj++) {
    let rr = i32(i * ${S}u + ki) - ${pad}; let qq = i32(j * ${S}u + kj) - ${pad};
    if (rr < 0 || rr >= ${H} || qq < 0 || qq >= ${W}) { continue; }
    let xb = b * ${IN}u + (u32(rr) * ${W}u + u32(qq)) * ${C}u;
    let wb = ${l.w}u + (ki * ${K}u + kj) * ${C * Co}u + o;
    for (var c = 0u; c < ${C}u; c++) { s += X[xb + c] * P[wb + c * ${Co}u]; }
  } }
  Y[idx] = max(s, 0.0);`, [P, ['X', X, 'read'], ['Y', Y, 'rw'], UN], n => n * OUT));
        if (li > 0) this.bwd.push(this.kernel(`
  if (idx >= u.n * ${IN}u) { return; }
  let b = idx / ${IN}u; let r = idx % ${IN}u;
  let c = r % ${C}u; let q = i32((r / ${C}u) % ${W}u); let rw = i32(r / ${C * W}u);
  var s = 0.0;
  for (var ki = 0; ki < ${K}; ki++) { for (var kj = 0; kj < ${K}; kj++) {
    // (output i reads input row i S + ki - pad. Written without signed %: the
    // form with % and continue gave wrong sums under Dawn on Metal, cause not
    // found; tests/test_gpu_nn.mjs catches it)
    let ii = rw + ${pad} - ki; let jj = q + ${pad} - kj;
    if (ii >= 0 && jj >= 0) {
      let i = ii / ${S}; let j = jj / ${S};
      if (i * ${S} == ii && j * ${S} == jj && i < ${H1} && j < ${W1}) {
        let yb = b * ${OUT}u + (u32(i) * ${W1}u + u32(j)) * ${Co}u;
        let wb = ${l.w}u + (u32(ki) * ${K}u + u32(kj)) * ${C * Co}u + c * ${Co}u;
        for (var o = 0u; o < ${Co}u; o++) { if (Y[yb + o] > 0.0) { s += DY[yb + o] * P[wb + o]; } }
      }
    }
  } }
  DX[idx] = s;`, [P, ['Y', Y, 'read'], ['DY', DY, 'read'], ['DX', DX, 'rw'], UN], n => n * IN));
        this.bwd.push(this.kernel(`
  let ch = idx / ${NW + Co}u; let pi = idx % ${NW + Co}u;
  let b0 = ch * ${CH}u; if (b0 >= u.n) { return; } let b1 = min(u.n, b0 + ${CH}u);
  var s = 0.0;
  if (pi < ${NW}u) {
    let o = pi % ${Co}u; let c = (pi / ${Co}u) % ${C}u; let kj = (pi / ${Co * C}u) % ${K}u; let ki = pi / ${Co * C * K}u;
    for (var b = b0; b < b1; b++) { for (var i = 0u; i < ${H1}u; i++) { for (var j = 0u; j < ${W1}u; j++) {
      let rr = i32(i * ${S}u + ki) - ${pad}; let qq = i32(j * ${S}u + kj) - ${pad};
      if (rr < 0 || rr >= ${H} || qq < 0 || qq >= ${W}) { continue; }
      let yi = b * ${OUT}u + (i * ${W1}u + j) * ${Co}u + o;
      if (Y[yi] > 0.0) { s += DY[yi] * X[b * ${IN}u + (u32(rr) * ${W}u + u32(qq)) * ${C}u + c]; }
    } } }
  } else {
    let o = pi - ${NW}u;
    for (var b = b0; b < b1; b++) { for (var r = 0u; r < ${H1 * W1}u; r++) {
      let yi = b * ${OUT}u + r * ${Co}u + o;
      if (Y[yi] > 0.0) { s += DY[yi]; }
    } }
  }
  SC[ch * ${this.np}u + ${l.w}u + pi] = s;`, [['X', X, 'read'], ['Y', Y, 'read'], ['DY', DY, 'read'], ['SC', this.SC, 'rw'], UN], n => Math.ceil(n / CH) * (NW + Co)));
      } else if (l.op === 'join') {
        const N = l.in[0], S = net.sideLen;
        this.fwd.push(this.kernel(`
  if (idx >= u.n * ${OUT}u) { return; }
  let b = idx / ${OUT}u; let k = idx % ${OUT}u;
  if (k < ${N}u) { Y[idx] = X[b * ${N}u + k]; } else { Y[idx] = SD[b * ${S}u + k - ${N}u]; }`,
          [['X', X, 'read'], ['SD', this.SIDE, 'read'], ['Y', Y, 'rw'], UN], n => n * OUT));
        if (li > 0) this.bwd.push(this.kernel(`
  if (idx >= u.n * ${N}u) { return; }
  DX[idx] = DY[(idx / ${N}u) * ${OUT}u + idx % ${N}u];`, [['DY', DY, 'read'], ['DX', DX, 'rw'], UN], n => n * N));
      } else if (l.op === 'dense') {
        const N = l.in[0], Un = l.U;
        this.fwd.push(this.kernel(`
  if (idx >= u.n * ${Un}u) { return; }
  let b = idx / ${Un}u; let k = idx % ${Un}u;
  var s = P[${l.b}u + k];
  for (var n = 0u; n < ${N}u; n++) { s += X[b * ${N}u + n] * P[${l.w}u + n * ${Un}u + k]; }
  Y[idx] = max(s, 0.0);`, [P, ['X', X, 'read'], ['Y', Y, 'rw'], UN], n => n * Un));
        if (li > 0) this.bwd.push(this.kernel(`
  if (idx >= u.n * ${N}u) { return; }
  let b = idx / ${N}u; let n = idx % ${N}u;
  var s = 0.0;
  for (var k = 0u; k < ${Un}u; k++) { let yi = b * ${Un}u + k; if (Y[yi] > 0.0) { s += DY[yi] * P[${l.w}u + n * ${Un}u + k]; } }
  DX[idx] = s;`, [P, ['Y', Y, 'read'], ['DY', DY, 'read'], ['DX', DX, 'rw'], UN], n => n * N));
        this.bwd.push(this.kernel(`
  let ch = idx / ${N * Un + Un}u; let pi = idx % ${N * Un + Un}u;
  let b0 = ch * ${CH}u; if (b0 >= u.n) { return; } let b1 = min(u.n, b0 + ${CH}u);
  var s = 0.0;
  if (pi < ${N * Un}u) {
    let n = pi / ${Un}u; let k = pi % ${Un}u;
    for (var b = b0; b < b1; b++) { let yi = b * ${Un}u + k; if (Y[yi] > 0.0) { s += DY[yi] * X[b * ${N}u + n]; } }
  } else {
    let k = pi - ${N * Un}u;
    for (var b = b0; b < b1; b++) { let yi = b * ${Un}u + k; if (Y[yi] > 0.0) { s += DY[yi]; } }
  }
  SC[ch * ${this.np}u + ${l.w}u + pi] = s;`, [['X', X, 'read'], ['Y', Y, 'read'], ['DY', DY, 'read'], ['SC', this.SC, 'rw'], UN], n => Math.ceil(n / CH) * (N * Un + Un)));
      } else if (l.op === 'heads') {
        const N = l.in[0];
        let o = 0; const hs = l.heads.map(h => { const r = { ...h, o }; o += h.n; return r; });
        this.fwd.push(this.kernel(`
  if (idx >= u.n * ${OUT}u) { return; }
  let b = idx / ${OUT}u; let k = idx % ${OUT}u;
  var w = 0u; var bias = 0u; var m = 1u; var kk = 0u;
${hs.map(h => `  if (k >= ${h.o}u && k < ${h.o + h.n}u) { w = ${h.w}u; bias = ${h.b}u; m = ${h.n}u; kk = k - ${h.o}u; }`).join('\n')}
  var s = P[bias + kk];
  for (var n = 0u; n < ${N}u; n++) { s += X[b * ${N}u + n] * P[w + n * m + kk]; }
  Y[idx] = s;`, [P, ['X', X, 'read'], ['Y', Y, 'rw'], UN], n => n * OUT));
        this.bwd.push(this.kernel(`
  if (idx >= u.n * ${N}u) { return; }
  let b = idx / ${N}u; let n = idx % ${N}u;
  var s = 0.0;
${hs.map(h => `  for (var k = 0u; k < ${h.n}u; k++) { s += DY[b * ${OUT}u + ${h.o}u + k] * P[${h.w}u + n * ${h.n}u + k]; }`).join('\n')}
  DX[idx] = s;`, [P, ['DY', DY, 'read'], ['DX', DX, 'rw'], UN], n => n * N));
        const first = hs[0].w, total = hs.reduce((a, h) => a + N * h.n + h.n, 0);
        this.bwd.push(this.kernel(`
  let ch = idx / ${total}u; let pi = idx % ${total}u;
  let b0 = ch * ${CH}u; if (b0 >= u.n) { return; } let b1 = min(u.n, b0 + ${CH}u);
  let r = pi + ${first}u;
  var s = 0.0;
${hs.map(h => `  if (r >= ${h.w}u && r < ${h.b}u) {
    let n = (r - ${h.w}u) / ${h.n}u; let k = (r - ${h.w}u) % ${h.n}u;
    for (var b = b0; b < b1; b++) { s += DY[b * ${OUT}u + ${h.o}u + k] * X[b * ${N}u + n]; }
  }
  if (r >= ${h.b}u && r < ${h.b + h.n}u) {
    let k = r - ${h.b}u;
    for (var b = b0; b < b1; b++) { s += DY[b * ${OUT}u + ${h.o}u + k]; }
  }`).join('\n')}
  SC[ch * ${this.np}u + r] = s;`, [['X', X, 'read'], ['DY', DY, 'read'], ['SC', this.SC, 'rw'], UN], n => Math.ceil(n / CH) * (total)));
        this.keysAt = hs.find(h => h.name === 'keys').o;
        this.valueAt = hs.find(h => h.name === 'value')?.o ?? -1;
        this.outs = OUT;
      }
    });
    this.bwd.reverse();       // (pushed from the first layer to the last; run from the last)
    // the loss: per sample, as sampleLoss in rd_nn_ref.mjs, its derivatives scaled by 1/n
    const OUTS = this.outs, NK = this.nk, KA = this.keysAt, VA = this.valueAt, LAST = this.act.at(-1), DLAST = this.dact.at(-1);
    this.lossK = this.kernel(`
  if (idx >= u.n) { return; }
  let base = idx * ${OUTS}u;
  var logp = 0.0;
  for (var k = 0u; k < ${NK}u; k++) {
    let z = Y[base + ${KA}u + k];
    if (A[idx * ${NK}u + k] > 0.5) { logp += ls(z); } else { logp += ls(-z); }
  }
  let ratio = exp(logp - OLD[idx]); let adv = ADV[idx];
  let s1 = ratio * adv; let s2 = clamp(ratio, 1.0 - u.clip, 1.0 + u.clip) * adv;
  var dl = 0.0; if (s1 <= s2) { dl = -adv * ratio; }
  let inv = 1.0 / f32(u.n);
  var ent = 0.0;
  for (var k = 0u; k < ${NK}u; k++) {
    let z = Y[base + ${KA}u + k]; let p = sg(z);
    ent -= p * ls(z) + (1.0 - p) * ls(-z);
    DY[base + ${KA}u + k] = (dl * (A[idx * ${NK}u + k] - p) + u.ew * z * p * (1.0 - p)) * inv;
  }
  var vl = 0.0;
  ${VA >= 0 ? `let v = Y[base + ${VA}u]; DY[base + ${VA}u] = u.vw * (v - RET[idx]) * inv; vl = 0.5 * u.vw * (v - RET[idx]) * (v - RET[idx]);` : ''}
  PARTS[idx * 4u] = -min(s1, s2); PARTS[idx * 4u + 1u] = vl; PARTS[idx * 4u + 2u] = ent;
  PARTS[idx * 4u + 3u] = select(0.0, 1.0, abs(ratio - 1.0) > u.clip);`,
      [['Y', LAST, 'read'], ['A', this.PRESS, 'read'], ['OLD', this.OLD, 'read'], ['ADV', this.ADV, 'read'],
       ['RET', this.RET, 'read'], ['DY', DLAST, 'rw'], ['PARTS', this.PARTS, 'rw'], UN], n => n);
    // the gradient: the partial sums added
    this.sumK = this.kernel(`
  if (idx >= ${this.np}u) { return; }
  var s = 0.0;
  let chunks = (u.n + ${CH - 1}u) / ${CH}u;
  for (var c = 0u; c < chunks; c++) { s += SC[c * ${this.np}u + idx]; }
  G[idx] = s;`, [['SC', this.SC, 'read'], ['G', this.G, 'rw'], UN], () => this.np);
    // the global norm, in one workgroup of 256
    this.normK = this.pipeline(`${PRELUDE}
@group(0) @binding(0) var<storage, read> G: array<f32>;
@group(0) @binding(1) var<storage, read_write> NORM: array<f32>;
var<workgroup> part: array<f32, 256>;
@compute @workgroup_size(256) fn main(@builtin(local_invocation_index) t: u32) {
  var s = 0.0;
  for (var i = t; i < ${this.np}u; i += 256u) { s += G[i] * G[i]; }
  part[t] = s;
  workgroupBarrier();
  for (var w = 128u; w > 0u; w /= 2u) { if (t < w) { part[t] += part[t + w]; } workgroupBarrier(); }
  if (t == 0u) { NORM[0] = sqrt(part[0]); }
}`, [['G', this.G], ['NORM', this.NORM]], null);
    this.adamK = this.kernel(`
  if (idx >= ${this.np}u) { return; }
  let norm = NORM[0];
  var gr = G[idx];
  if (norm > u.maxNorm) { gr *= u.maxNorm / norm; }
  let m = 0.9 * MM[idx] + 0.1 * gr; let v = 0.999 * VV[idx] + 0.001 * gr * gr;
  MM[idx] = m; VV[idx] = v;
  PP[idx] -= u.rate * (m / u.c1) / (sqrt(v / u.c2) + 1e-8);`,
      [['G', this.G, 'read'], ['NORM', this.NORM, 'read'], ['MM', this.M, 'rw'], ['VV', this.V, 'rw'], ['PP', this.P, 'rw'], UN], () => this.np);
    this.t = 0;
  }

  uniforms(n, { rate = 0, maxNorm = 0.5, clip = 0.2, valueWeight = 0.5, entropyWeight = 0.01 } = {}) {
    const ab = new ArrayBuffer(32);
    new Uint32Array(ab, 0, 1)[0] = n;
    new Float32Array(ab, 4, 7).set([rate, 1 - 0.9 ** this.t, 1 - 0.999 ** this.t, maxNorm, clip, valueWeight, entropyWeight]);
    this.device.queue.writeBuffer(this.UNI, 0, ab);
  }

  run(enc, ks, n) {
    const pass = enc.beginComputePass();
    for (const k of ks) {
      pass.setPipeline(k.pipeline); pass.setBindGroup(0, k.group);
      if (!k.threads) { pass.dispatchWorkgroups(1); continue; }
      const groups = Math.ceil(k.threads(n) / WG);
      if (groups === 0) continue;
      const x = Math.min(groups, 65535);
      pass.dispatchWorkgroups(x, Math.ceil(groups / x));
    }
    pass.end();
  }

  write(b, a) { this.device.queue.writeBuffer(b, 0, a instanceof Float32Array ? a : Float32Array.from(a)); }

  async read(b, n) {
    const U = globalThis.GPUBufferUsage, d = this.device;
    const st = d.createBuffer({ size: Math.max(16, 4 * n), usage: U.MAP_READ | U.COPY_DST });
    const enc = d.createCommandEncoder(); enc.copyBufferToBuffer(b, 0, st, 0, 4 * n); d.queue.submit([enc.finish()]);
    await st.mapAsync(globalThis.GPUMapMode.READ);
    const out = new Float32Array(st.getMappedRange().slice(0, 4 * n)); st.unmap(); st.destroy();
    return out;
  }

  setParams(p) {
    this.write(this.P, p);
    const z = new Float32Array(this.np); this.write(this.M, z); this.write(this.V, z); this.t = 0;
  }
  getParams() { return this.read(this.P, this.np); }

  // the parameters and the optimizer's state, for a checkpoint
  async getState() { return { params: await this.read(this.P, this.np), m: await this.read(this.M, this.np), v: await this.read(this.V, this.np), t: this.t }; }
  setState({ params, m, v, t }) { this.write(this.P, params); this.write(this.M, m); this.write(this.V, v); this.t = t; }

  inputs(cells, side, n) {
    if (n > this.B) throw new Error(`batch ${n} > ${this.B}`);
    this.device.queue.writeBuffer(this.CELLS, 0, Float32Array.from(cells.subarray(0, n * this.ref.cellsLen)));
    this.device.queue.writeBuffer(this.SIDE, 0, Float32Array.from(side.subarray(0, n * this.ref.sideLen)));
  }

  // n observations: the key logits (n x keys) and the values
  async forward(cells, side, n) {
    this.inputs(cells, side, n); this.uniforms(n);
    const enc = this.device.createCommandEncoder(); this.run(enc, this.fwd, n); this.device.queue.submit([enc.finish()]);
    const out = await this.read(this.act.at(-1), n * this.outs), logits = new Float32Array(n * this.nk), values = new Float32Array(n);
    for (let i = 0; i < n; i++) {
      logits.set(out.subarray(i * this.outs + this.keysAt, i * this.outs + this.keysAt + this.nk), i * this.nk);
      values[i] = this.valueAt >= 0 ? out[i * this.outs + this.valueAt] : 0;
    }
    return { logits, values };
  }

  // forward, loss and backward for a minibatch (as ppoLoss): the gradient in G
  gradients(mb, opts) {
    const n = mb.n;
    this.inputs(mb.cells, mb.side, n);
    this.write(this.PRESS, mb.presses.subarray(0, n * this.nk));
    this.write(this.OLD, mb.oldLogp.subarray(0, n)); this.write(this.ADV, mb.adv.subarray(0, n)); this.write(this.RET, mb.ret.subarray(0, n));
    this.uniforms(n, opts);
    const enc = this.device.createCommandEncoder();
    this.run(enc, [...this.fwd, this.lossK, ...this.bwd, this.sumK], n);
    this.device.queue.submit([enc.finish()]);
  }

  // one update: the gradient, its global-norm clip, an Adam step
  update(mb, rate, opts) {
    this.gradients(mb, opts);
    this.t++;
    this.uniforms(mb.n, { ...opts, rate });
    const enc = this.device.createCommandEncoder();
    this.run(enc, [this.normK, this.adamK], mb.n);
    this.device.queue.submit([enc.finish()]);
    this.lastN = mb.n;
  }

  // the last minibatch's mean loss parts, and the gradient's norm
  async stats(opts) {
    const n = this.lastN, parts = await this.read(this.PARTS, 4 * n), [norm] = await this.read(this.NORM, 1);
    let policy = 0, value = 0, entropy = 0, clipped = 0;
    for (let i = 0; i < n; i++) { policy += parts[4 * i]; value += parts[4 * i + 1]; entropy += parts[4 * i + 2]; clipped += parts[4 * i + 3]; }
    policy /= n; value /= n; entropy /= n;
    return { loss: policy + value - opts.entropyWeight * entropy, policy, value, entropy, clipFraction: clipped / n, gradNorm: norm };
  }
}
