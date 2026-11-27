// The reference policy-value network and its training arithmetic
// (agent_implementation_plan.md, stage 4), in plain JavaScript written for
// clarity: one observation at a time, every loop visible. The WebGPU kernels
// (stage 5) are checked against it; lib/rd_learn_ref.pl checks it.
//
// Arithmetic is in doubles (Float64Array), so that gradients can be checked
// against finite differences tightly; the GPU's f32 is compared within a
// tolerance.
//
//   const net = new Net(policy);           // a policy of agent.json
//   const params = net.init(rng);
//   const { logits, value } = net.forward(params, cells, side);
//   const { loss, grads } = ppoLoss(net, params, batch, opts);
//
// Layers (op, args from agent.json), on maps [H][W][C] row-major and vectors:
//   embed(E)        a 1 x 1 convolution to E channels, ReLU
//   conv(C, K, S)   K x K, stride S, zero padding (K-1)/2 (rounded down), ReLU
//   flatten         the map as a vector, in its memory order
//   join(side)      the side vector appended
//   dense(U)        U units, ReLU
//   heads(Hs)       linear: a logit per key for `keys`, one number for `value`
// Parameters, layer by layer, weights then biases: convolution W[ki][kj][c][o],
// dense W[n][u], each head W[n][k] then its biases, in the heads' order.

export class Net {
  constructor(policy) {
    this.policy = policy.policy;
    this.nk = policy.input.keys.length;
    this.sideLen = policy.input.side;
    const [H0, W0, C0] = policy.input.cells;
    this.cellsLen = H0 * W0 * C0;
    this.layers = [];
    let shape = [H0, W0, C0], off = 0;
    for (const L of policy.layers.slice(1)) {          // (the first is cells)
      const l = { op: L.op, in: shape };
      if (L.op === 'embed' || L.op === 'conv') {
        const [H, W, C] = shape;
        const [Co, K, S] = L.op === 'embed' ? [L.args[0], 1, 1] : L.args;
        const pad = Math.floor((K - 1) / 2);
        const H1 = Math.floor((H + 2 * pad - K) / S) + 1, W1 = Math.floor((W + 2 * pad - K) / S) + 1;
        Object.assign(l, { Co, K, S, pad, w: off, b: off + K * K * C * Co });
        off += K * K * C * Co + Co; shape = [H1, W1, Co];
      } else if (L.op === 'flatten') shape = [shape[0] * shape[1] * shape[2]];
      else if (L.op === 'join') shape = [shape[0] + this.sideLen];
      else if (L.op === 'dense') {
        const [N] = shape, U = L.args[0];
        Object.assign(l, { U, w: off, b: off + N * U }); off += N * U + U; shape = [U];
      } else if (L.op === 'heads') {
        const [N] = shape;
        l.heads = L.args.map(h => {
          const n = h === 'keys' ? this.nk : 1, hd = { name: h, n, w: off, b: off + N * n };
          off += N * n + n; return hd;
        });
        shape = [l.heads.reduce((a, h) => a + h.n, 0)];
      } else throw new Error(`unknown layer ${L.op}`);
      l.out = shape;
      if (L.shape && String(shape) !== String(L.shape)) throw new Error(`${L.layer}: shape ${shape}, agent.json says ${L.shape}`);
      this.layers.push(l);
    }
    this.nParams = off;
    this.prior = policy.input.prior || null;   // each key's starting press probability (agent.json)
    if (policy.parameters !== undefined && off !== policy.parameters) throw new Error(`${off} parameters, agent.json says ${policy.parameters}`);
  }

  // Weights uniform in +-sqrt(6 / fan_in) (ReLU layers), the key head's
  // scaled by 0.01, biases 0 except the key head's: logit(p) for the prior p
  // of agent.json (the starting policy does what the idle rates do), or 0
  // (even odds) without one.
  init(rng) {
    const p = new Float64Array(this.nParams);
    const fill = (w, n, fanIn, scale) => { const a = scale * Math.sqrt(6 / fanIn); for (let i = 0; i < n; i++) p[w + i] = (2 * rng() - 1) * a; };
    for (const l of this.layers) {
      if (l.op === 'embed' || l.op === 'conv') fill(l.w, l.K * l.K * l.in[2] * l.Co, l.K * l.K * l.in[2], 1);
      else if (l.op === 'dense') fill(l.w, l.in[0] * l.U, l.in[0], 1);
      else if (l.op === 'heads') for (const h of l.heads) {
        fill(h.w, l.in[0] * h.n, l.in[0], h.name === 'keys' ? 0.01 : 1);
        if (h.name === 'keys' && this.prior) this.prior.forEach((q, k) => { p[h.b + k] = Math.log(q / (1 - q)); });
      }
    }
    return p;
  }

  // One observation: the activations after each layer (for backward), the
  // key logits and the value.
  forward(p, cells, side) {
    const acts = [Float64Array.from(cells)];
    let x = acts[0];
    for (const l of this.layers) {
      let y;
      if (l.op === 'embed' || l.op === 'conv') {
        const [H, W, C] = l.in, [H1, W1, Co] = l.out, { K, S, pad } = l;
        y = new Float64Array(H1 * W1 * Co);
        for (let i = 0; i < H1; i++) for (let j = 0; j < W1; j++) for (let o = 0; o < Co; o++) {
          let s = p[l.b + o];
          for (let ki = 0; ki < K; ki++) for (let kj = 0; kj < K; kj++) {
            const r = i * S + ki - pad, q = j * S + kj - pad;
            if (r < 0 || r >= H || q < 0 || q >= W) continue;
            for (let c = 0; c < C; c++) s += x[(r * W + q) * C + c] * p[l.w + ((ki * K + kj) * C + c) * Co + o];
          }
          y[(i * W1 + j) * Co + o] = Math.max(0, s);
        }
      } else if (l.op === 'flatten') y = x;
      else if (l.op === 'join') { y = new Float64Array(x.length + side.length); y.set(x); y.set(side, x.length); }
      else if (l.op === 'dense') {
        const N = l.in[0], U = l.U; y = new Float64Array(U);
        for (let u = 0; u < U; u++) { let s = p[l.b + u]; for (let n = 0; n < N; n++) s += x[n] * p[l.w + n * U + u]; y[u] = Math.max(0, s); }
      } else {                                          // heads: linear
        const N = l.in[0]; y = new Float64Array(l.out[0]); let o = 0;
        for (const h of l.heads) for (let k = 0; k < h.n; k++, o++) {
          let s = p[h.b + k]; for (let n = 0; n < N; n++) s += x[n] * p[h.w + n * h.n + k]; y[o] = s;
        }
      }
      acts.push(y); x = y;
    }
    const out = x, last = this.layers[this.layers.length - 1];
    let logits = null, value = 0, o = 0;
    for (const h of last.heads) { if (h.name === 'keys') logits = out.slice(o, o + h.n); else value = out[o]; o += h.n; }
    return { acts, logits, value };
  }

  // Accumulate into g the gradient of a scalar whose derivatives with respect
  // to the logits and the value are dz and dv, for the observation of `acts`.
  backward(p, acts, dz, dv, g) {
    const last = this.layers[this.layers.length - 1];
    let dy = new Float64Array(last.out[0]), o = 0;
    for (const h of last.heads) { for (let k = 0; k < h.n; k++) dy[o + k] = h.name === 'keys' ? dz[k] : dv; o += h.n; }
    for (let li = this.layers.length - 1; li >= 0; li--) {
      const l = this.layers[li], x = acts[li], y = acts[li + 1];
      let dx;
      if (l.op === 'heads') {
        const N = l.in[0]; dx = new Float64Array(N); let o = 0;
        for (const h of l.heads) for (let k = 0; k < h.n; k++, o++) {
          const d = dy[o]; g[h.b + k] += d;
          for (let n = 0; n < N; n++) { g[h.w + n * h.n + k] += d * x[n]; dx[n] += d * p[h.w + n * h.n + k]; }
        }
      } else if (l.op === 'dense') {
        const N = l.in[0], U = l.U; dx = new Float64Array(N);
        for (let u = 0; u < U; u++) {
          if (y[u] <= 0) continue;                       // ReLU
          const d = dy[u]; g[l.b + u] += d;
          for (let n = 0; n < N; n++) { g[l.w + n * U + u] += d * x[n]; dx[n] += d * p[l.w + n * U + u]; }
        }
      } else if (l.op === 'join') dx = dy.slice(0, l.in[0]);
      else if (l.op === 'flatten') dx = dy;
      else {
        const [H, W, C] = l.in, [H1, W1, Co] = l.out, { K, S, pad } = l;
        dx = new Float64Array(H * W * C);
        for (let i = 0; i < H1; i++) for (let j = 0; j < W1; j++) for (let o = 0; o < Co; o++) {
          const yi = (i * W1 + j) * Co + o;
          if (y[yi] <= 0) continue;
          const d = dy[yi]; g[l.b + o] += d;
          for (let ki = 0; ki < K; ki++) for (let kj = 0; kj < K; kj++) {
            const r = i * S + ki - pad, q = j * S + kj - pad;
            if (r < 0 || r >= H || q < 0 || q >= W) continue;
            for (let c = 0; c < C; c++) {
              const wi = l.w + ((ki * K + kj) * C + c) * Co + o, xi = (r * W + q) * C + c;
              g[wi] += d * x[xi]; dx[xi] += d * p[wi];
            }
          }
        }
      }
      dy = dx;
    }
  }
}

// log sigmoid(z), without overflow
export const logSigmoid = z => Math.min(z, 0) - Math.log1p(Math.exp(-Math.abs(z)));
export const sigmoid = z => 1 / (1 + Math.exp(-z));

// The log-probability of a press pattern: a Bernoulli per key.
export function pressLogp(logits, presses) {
  let s = 0;
  for (let k = 0; k < logits.length; k++) s += presses[k] ? logSigmoid(logits[k]) : logSigmoid(-logits[k]);
  return s;
}

// One sample's PPO loss and its derivatives (dz per logit, dv):
//   ratio = exp(logp - oldLogp)
//   policy = -min(ratio A, clip(ratio, 1 - clip, 1 + clip) A)
//   value  = valueWeight (v - R)^2 / 2
//   loss   = policy + value - entropyWeight * entropy
// entropy: the sum over keys of the Bernoulli entropy. Its derivative with
// respect to logit z is -z p (1 - p); that of logp is press - p.
export function sampleLoss(logits, value, presses, oldLogp, adv, ret, { clip, valueWeight, entropyWeight }) {
  const nk = logits.length, logp = pressLogp(logits, presses), ratio = Math.exp(logp - oldLogp);
  const surr1 = ratio * adv, surr2 = Math.min(Math.max(ratio, 1 - clip), 1 + clip) * adv;
  const policy = -Math.min(surr1, surr2), dLogp = surr1 <= surr2 ? -adv * ratio : 0;
  let entropy = 0;
  const dz = new Float64Array(nk);
  for (let k = 0; k < nk; k++) {
    const z = logits[k], pk = sigmoid(z);
    entropy -= pk * logSigmoid(z) + (1 - pk) * logSigmoid(-z);
    dz[k] = dLogp * ((presses[k] ? 1 : 0) - pk) + entropyWeight * z * pk * (1 - pk);
  }
  const vloss = 0.5 * valueWeight * (value - ret) ** 2;
  return { loss: policy + vloss - entropyWeight * entropy, policy, value: vloss, entropy, ratio, dz, dv: valueWeight * (value - ret) };
}

// The mean loss over a batch and its gradient. batch: { n, cells, side
// (concatenated observations), presses (n x keys, 0/1), oldLogp, adv, ret }.
export function ppoLoss(net, p, batch, opts) {
  const g = new Float64Array(net.nParams), nk = net.nk, n = batch.n;
  let loss = 0, policy = 0, value = 0, entropy = 0, clipped = 0;
  for (let i = 0; i < n; i++) {
    const cells = batch.cells.subarray(i * net.cellsLen, (i + 1) * net.cellsLen);
    const side = batch.side.subarray(i * net.sideLen, (i + 1) * net.sideLen);
    const f = net.forward(p, cells, side);
    const s = sampleLoss(f.logits, f.value, batch.presses.subarray(i * nk, (i + 1) * nk), batch.oldLogp[i], batch.adv[i], batch.ret[i], opts);
    loss += s.loss; policy += s.policy; value += s.value; entropy += s.entropy;
    if (Math.abs(s.ratio - 1) > opts.clip) clipped++;
    net.backward(p, f.acts, s.dz.map(d => d / n), s.dv / n, g);
  }
  return { loss: loss / n, policy: policy / n, value: value / n, entropy: entropy / n, clipFraction: clipped / n, grads: g };
}

// Generalized advantage estimation over T steps of N games, time-major
// (index t * N + e). done[t*N+e]: the game ended (finish/1) after step t, so
// nothing is carried past it. last[e]: the value after the final step (a
// rollout cut short, not an end).
export function gae(rewards, values, done, last, T, N, discount, lambda) {
  const adv = new Float64Array(T * N), ret = new Float64Array(T * N);
  for (let e = 0; e < N; e++) {
    let a = 0, next = last[e];
    for (let t = T - 1; t >= 0; t--) {
      const i = t * N + e, keep = done[i] ? 0 : 1;
      const delta = rewards[i] + discount * next * keep - values[i];
      a = delta + discount * lambda * keep * a;
      adv[i] = a; ret[i] = a + values[i]; next = values[i];
    }
  }
  return { adv, ret };
}

// Scale g so that its norm is at most maxNorm; returns the norm before.
export function clipGlobalNorm(g, maxNorm) {
  let s = 0; for (let i = 0; i < g.length; i++) s += g[i] * g[i];
  const norm = Math.sqrt(s);
  if (norm > maxNorm) { const f = maxNorm / norm; for (let i = 0; i < g.length; i++) g[i] *= f; }
  return norm;
}

// Adam (beta1 0.9, beta2 0.999, epsilon 1e-8), bias-corrected.
export class Adam {
  constructor(n, { beta1 = 0.9, beta2 = 0.999, eps = 1e-8 } = {}) {
    this.m = new Float64Array(n); this.v = new Float64Array(n); this.t = 0;
    Object.assign(this, { beta1, beta2, eps });
  }
  step(p, g, rate) {
    const { m, v, beta1, beta2, eps } = this; this.t++;
    const c1 = 1 - beta1 ** this.t, c2 = 1 - beta2 ** this.t;
    for (let i = 0; i < p.length; i++) {
      m[i] = beta1 * m[i] + (1 - beta1) * g[i];
      v[i] = beta2 * v[i] + (1 - beta2) * g[i] * g[i];
      p[i] -= rate * (m[i] / c1) / (Math.sqrt(v[i] / c2) + eps);
    }
  }
}

// A seeded generator of uniform numbers in [0, 1) (mulberry32).
export function rng32(seed) {
  let a = seed >>> 0;
  return () => {
    a = (a + 0x6d2b79f5) >>> 0;
    let t = Math.imul(a ^ (a >>> 15), 1 | a);
    t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}
