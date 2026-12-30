// Proximal policy optimization (agent_implementation_plan.md, stages 4 and
// 5): rollouts from training environments (runtime/rd_env.mjs), the
// advantages, and epochs of minibatch updates. The network runs on a
// learner: CpuLearner (the reference, runtime/rd_nn_ref.mjs) or GpuLearner
// (runtime/rd_gpu_nn.mjs, on any GPUDevice, so the whole loop also runs
// under node with Dawn's WebGPU).
//
//   const run = new PPO(policy, envs, new CpuLearner(policy, seed));
//   for (;;) { const report = await run.update(); ... }   // a rollout and its updates
//
// With a collector (runtime/rd_rollout.mjs), the rollouts come from rollout
// workers instead of the local games (envs is then empty).
//
// Each decision, the observations of all games go through the network as
// one batch. One agent of the policy per environment for now (the two-agent
// example, stage 8, extends this). An episode ends at finish/1 (no value
// carried past it), or is cut at learn's episode_limit decisions (the value
// carried), or at the end of a rollout (the value carried, and it goes on).
import { Net, Adam, ppoLoss, gae, clipGlobalNorm, pressLogp, sigmoid, rng32 } from './rd_nn_ref.mjs';
import { GpuNet } from './rd_gpu_nn.mjs';

// a schedule of agent.json: a number, or {every, values} tabulated by step
export const scheduled = (s, step) => typeof s === 'number' ? s : s.values[Math.min(s.values.length - 1, Math.floor(step / s.every))];

const lossOpts = L => ({ clip: L.clip, valueWeight: L.value_weight, entropyWeight: L.entropy_weight, maxNorm: L.grad_clip });

// A learner: forward(cells, side, n) -> {logits, values}; update(minibatch,
// rate); stats() -> the last update's loss parts; params(); getState() and
// setState(): the parameters and the optimizer's state (checkpoints).
export class CpuLearner {
  constructor(policy, params) {
    this.net = new Net(policy); this.opts = lossOpts(policy.learn);
    this.p = Float64Array.from(params); this.adam = new Adam(this.net.nParams);
  }
  async forward(cells, side, n) {
    const net = this.net, logits = new Float64Array(n * net.nk), values = new Float64Array(n);
    for (let i = 0; i < n; i++) {
      const f = net.forward(this.p, cells.subarray(i * net.cellsLen, (i + 1) * net.cellsLen), side.subarray(i * net.sideLen, (i + 1) * net.sideLen));
      logits.set(f.logits, i * net.nk); values[i] = f.value;
    }
    return { logits, values };
  }
  async update(mb, rate) {
    const s = ppoLoss(this.net, this.p, mb, this.opts);
    s.gradNorm = clipGlobalNorm(s.grads, this.opts.maxNorm);
    this.adam.step(this.p, s.grads, rate);
    this.last = s;
  }
  async stats() { const { loss, policy, value, entropy, clipFraction, gradNorm } = this.last; return { loss, policy, value, entropy, clipFraction, gradNorm }; }
  async params() { return Float64Array.from(this.p); }
  async getState() { return { params: Float32Array.from(this.p), m: Float32Array.from(this.adam.m), v: Float32Array.from(this.adam.v), t: this.adam.t }; }
  setState({ params, m, v, t }) { this.p = Float64Array.from(params); this.adam.m = Float64Array.from(m); this.adam.v = Float64Array.from(v); this.adam.t = t; }
}

export class GpuLearner {
  constructor(device, policy, params) {
    const L = policy.learn;
    this.gpu = new GpuNet(device, policy, { batch: Math.max(L.minibatch, L.envs) });
    this.opts = lossOpts(L); this.gpu.setParams(params);
  }
  forward(cells, side, n) { return this.gpu.forward(cells, side, n); }
  async update(mb, rate) { this.gpu.update(mb, rate, this.opts); }
  stats() { return this.gpu.stats(this.opts); }
  params() { return this.gpu.getParams(); }
  getState() { return this.gpu.getState(); }
  setState(st) { this.gpu.setState(st); }
}

// The starting parameters of a policy, from a seed (the reference's init).
export function initialParams(policy, seed) { return new Net(policy).init(rng32(seed)); }

export class PPO {
  constructor(policy, envs, learner, { seed, collector = null } = {}) {
    this.policy = policy; this.learn = policy.learn; this.envs = envs; this.learner = learner; this.collector = collector;
    this.net = new Net(policy);                     // (sizes)
    this.rng = rng32((seed ?? this.learn.seed) + 0x9e3779b9);
    this.step = 0;                                  // decisions taken, over all environments
    this.onProgress = () => {};                     // (phase, done, total): 'playing' decisions, 'learning' minibatches, 'validating' episodes
    this.episodeSeed = (seed ?? this.learn.seed) * 1000003;
    this.games = envs.map(env => this.newEpisode(env));
    this.finished = [];                             // returns and lengths of finished episodes
  }

  newEpisode(env) {
    env.reset(this.episodeSeed++);
    return { env, ret: 0, length: 0 };
  }

  agentOf(env) {
    const a = env.agents().find(a => a.policy === this.policy.policy);
    if (!a) throw new Error(`no agent plays ${this.policy.policy}`);
    return a;
  }

  // the observations of some games, as one batch
  observeAll(envs) {
    const net = this.net, n = envs.length, cells = new Float32Array(n * net.cellsLen), side = new Float32Array(n * net.sideLen), agents = [];
    envs.forEach((env, i) => { const a = this.agentOf(env), o = env.observe(a); agents.push(a); cells.set(o.cells, i * net.cellsLen); side.set(o.side, i * net.sideLen); });
    return { cells, side, agents };
  }

  // One rollout of `horizon` decisions in every environment, then `epochs`
  // passes of minibatch updates. Returns what happened.
  async update() {
    return this.learnFrom(this.collector ? await this.collector.collect(this) : await this.collect());
  }

  // A rollout of `horizon` decisions in every local game, acting through the
  // learner, with its advantages (as rollout workers send theirs:
  // runtime/rd_rollout.mjs).
  async collect() {
    const L = this.learn, T = L.horizon, N = this.games.length, net = this.net, nk = net.nk;
    const B = T * N, cells = new Float32Array(B * net.cellsLen), side = new Float32Array(B * net.sideLen);
    const presses = new Uint8Array(B * nk), oldLogp = new Float64Array(B), values = new Float64Array(B);
    const rewards = new Float64Array(B), done = new Uint8Array(B), last = new Float64Array(N);
    for (let t = 0; t < T; t++) {
      const obs = this.observeAll(this.games.map(g => g.env));
      const f = await this.learner.forward(obs.cells, obs.side, N);
      cells.set(obs.cells, t * N * net.cellsLen); side.set(obs.side, t * N * net.sideLen);
      const cut = [];
      for (let e = 0; e < N; e++) {
        const g = this.games[e], i = t * N + e, a = obs.agents[e], z = f.logits.subarray(e * nk, (e + 1) * nk);
        const pr = Uint8Array.from(z, x => this.rng() < sigmoid(x) ? 1 : 0);
        presses.set(pr, i * nk); oldLogp[i] = pressLogp(z, pr); values[i] = f.values[e];
        const r = g.env.step(new Map([[a.terminal, pr]]));
        rewards[i] = r.rewards.get(a.terminal) ?? 0; done[i] = r.done ? 1 : 0;
        g.ret += rewards[i]; g.length++; this.step++;
        if (r.done || g.length >= L.episode_limit) {
          this.finished.push({ ret: g.ret, length: g.length, ended: r.done });
          if (!r.done) cut.push(e); else this.games[e] = this.newEpisode(g.env);
        }
      }
      if (cut.length) {                              // cut short: carry the value of where it stood
        const o = this.observeAll(cut.map(e => this.games[e].env)), v = await this.learner.forward(o.cells, o.side, cut.length);
        cut.forEach((e, k) => { const i = t * N + e; rewards[i] += L.discount * v.values[k]; done[i] = 1; this.games[e] = this.newEpisode(this.games[e].env); });
      }
      this.onProgress('playing', (t + 1) * N, B);
    }
    const o = this.observeAll(this.games.map(g => g.env)), lv = await this.learner.forward(o.cells, o.side, N);
    for (let e = 0; e < N; e++) last[e] = lv.values[e];
    const { adv, ret } = gae(rewards, values, done, last, T, N, L.discount, L.gae);
    return { B, cells, side, presses, oldLogp, adv, ret };
  }

  // `epochs` passes of minibatch updates over a rollout.
  async learnFrom({ B, cells, side, presses, oldLogp, adv, ret }) {
    const L = this.learn, net = this.net, nk = net.nk;
    // advantages normalized over the rollout
    let mean = 0, sq = 0; for (const a of adv) mean += a; mean /= B;
    for (const a of adv) sq += (a - mean) ** 2;
    const sd = Math.sqrt(sq / B) + 1e-8; for (let i = 0; i < B; i++) adv[i] = (adv[i] - mean) / sd;

    const M = Math.min(L.minibatch, B), order = Array.from({ length: B }, (_, i) => i);
    const rate = scheduled(L.rate, this.step), batches = L.epochs * Math.floor(B / M);
    let k = 0;
    for (let ep = 0; ep < L.epochs; ep++) {
      for (let i = B - 1; i > 0; i--) { const j = Math.floor(this.rng() * (i + 1)); [order[i], order[j]] = [order[j], order[i]]; }
      for (let s = 0; s + M <= B; s += M) {
        const idx = order.slice(s, s + M);
        await this.learner.update({ n: M, cells: gather(cells, idx, net.cellsLen), side: gather(side, idx, net.sideLen),
                                    presses: gather(presses, idx, nk), oldLogp: gather(oldLogp, idx, 1),
                                    adv: gather(adv, idx, 1), ret: gather(ret, idx, 1) }, rate);
        this.onProgress('learning', ++k, batches);
      }
    }
    const stats = await this.learner.stats(), fin = this.finished; this.finished = [];
    return { step: this.step, rate, episodes: fin.length,
             meanReturn: fin.length ? fin.reduce((a, f) => a + f.ret, 0) / fin.length : null,
             meanLength: fin.length ? fin.reduce((a, f) => a + f.length, 0) / fin.length : null,
             ...stats };
  }

  // Validation: episodes from the given seeds, played side by side in the
  // given environments, each key held exactly when its logit is positive,
  // nothing learned. Mean return and length.
  // Validation samples presses as play does, from a generator seeded by the
  // seeds, so it is repeatable: holding a key only where its logit is
  // positive would freeze a policy whose prior makes presses rare (a player
  // that steps now and then holds each key a twentieth of the time).
  // The first episode is kept as an example to watch: its seed, begin
  // script and event log replay it exactly (Game.replay), with the
  // agent's terminal and its return. `limit` cuts episodes short.
  async validate(envs, seeds, limit = this.learn.episode_limit) {
    let ended = 0, ret = 0, length = 0, example = null, firstRet = 0;
    const rng = rng32(seeds.reduce((a, s) => (a * 31 + s) >>> 0, 7));
    const keep = env => ({ seed: seeds[0], script: env.game.beginScript, record: env.game.record(),
                           terminal: env.ids[0], policy: this.policy.policy, ret: firstRet });
    for (let s0 = 0; s0 < seeds.length; s0 += envs.length) {
      const live = seeds.slice(s0, s0 + envs.length).map((seed, k) => (envs[k].reset(seed), envs[k]));
      for (let n = 0; n < limit && live.length; n++) {
        const o = this.observeAll(live), f = await this.learner.forward(o.cells, o.side, live.length), nk = this.net.nk;
        for (let k = live.length - 1; k >= 0; k--) {
          const r = live[k].step(new Map([[o.agents[k].terminal, Uint8Array.from(f.logits.subarray(k * nk, (k + 1) * nk), z => rng() < sigmoid(z) ? 1 : 0)]]));
          const got = r.rewards.get(o.agents[k].terminal) ?? 0;
          ret += got; length++;
          if (s0 === 0 && live[k] === envs[0]) firstRet += got;
          if (r.done) { if (s0 === 0 && live[k] === envs[0]) example = keep(envs[0]); live.splice(k, 1); this.onProgress('validating', ++ended, seeds.length); }
        }
      }
      if (s0 === 0 && !example) example = keep(envs[0]);
    }
    return { meanReturn: ret / seeds.length, meanLength: length / seeds.length, example };
  }
}

function gather(src, idx, w) {
  const out = new src.constructor(idx.length * w);
  idx.forEach((i, k) => out.set(src.subarray(i * w, (i + 1) * w), k * w));
  return out;
}
