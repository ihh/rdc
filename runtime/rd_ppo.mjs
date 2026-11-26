// Proximal policy optimization on the CPU (agent_implementation_plan.md,
// stage 4): rollouts from training environments (runtime/rd_env.mjs), the
// advantages, and epochs of minibatch updates of the reference network
// (runtime/rd_nn_ref.mjs). The whole loop without a GPU; also the fallback
// where WebGPU is missing.
//
//   const run = new PPO(policy, envs, { seed });   // policy: one of agent.json
//   for (;;) { const report = run.update(); ... }  // one rollout and its updates
//
// One agent of the policy per environment for now (the two-agent example,
// stage 8, extends this). An episode ends at finish/1 (no value carried past
// it), or is cut at learn's episode_limit decisions (the value carried), or
// at the end of a rollout (the value carried, and it goes on next time).
import { Net, Adam, ppoLoss, gae, clipGlobalNorm, pressLogp, sigmoid, rng32 } from './rd_nn_ref.mjs';

// a schedule of agent.json: a number, or {every, values} tabulated by step
export const scheduled = (s, step) => typeof s === 'number' ? s : s.values[Math.min(s.values.length - 1, Math.floor(step / s.every))];

export class PPO {
  constructor(policy, envs, { seed } = {}) {
    this.policy = policy; this.learn = policy.learn; this.envs = envs;
    this.net = new Net(policy);
    this.rng = rng32(seed ?? this.learn.seed);
    this.params = this.net.init(this.rng);
    this.adam = new Adam(this.net.nParams);
    this.step = 0;                                   // decisions taken, over all environments
    this.episodeSeed = (seed ?? this.learn.seed) * 1000003;
    this.games = envs.map(env => this.newEpisode(env));
    this.finished = [];                              // returns and lengths of finished episodes
  }

  newEpisode(env) {
    env.reset(this.episodeSeed++, scheduled(this.learn.stage, this.step));
    return { env, ret: 0, length: 0 };
  }

  agentOf(env) {
    const a = env.agents().find(a => a.policy === this.policy.policy);
    if (!a) throw new Error(`no agent plays ${this.policy.policy}`);
    return a;
  }

  // the presses for one observation: a Bernoulli per key
  act(obs) {
    const f = this.net.forward(this.params, obs.cells, obs.side);
    const presses = Uint8Array.from(f.logits, z => this.rng() < sigmoid(z) ? 1 : 0);
    return { presses, logp: pressLogp(f.logits, presses), value: f.value };
  }

  // One rollout of `horizon` decisions in every environment, then `epochs`
  // passes of minibatch updates. Returns what happened.
  update() {
    const L = this.learn, T = L.horizon, N = this.games.length, net = this.net;
    const B = T * N, cells = new Float32Array(B * net.cellsLen), side = new Float32Array(B * net.sideLen);
    const presses = new Uint8Array(B * net.nk), oldLogp = new Float64Array(B), values = new Float64Array(B);
    const rewards = new Float64Array(B), done = new Uint8Array(B), last = new Float64Array(N);
    for (let t = 0; t < T; t++) for (let e = 0; e < N; e++) {
      const g = this.games[e], i = t * N + e, a = this.agentOf(g.env), obs = g.env.observe(a);
      const d = this.act(obs);
      cells.set(obs.cells, i * net.cellsLen); side.set(obs.side, i * net.sideLen);
      presses.set(d.presses, i * net.nk); oldLogp[i] = d.logp; values[i] = d.value;
      const r = g.env.step(new Map([[a.channel, d.presses]]));
      rewards[i] = r.rewards.get(a.channel) ?? 0; done[i] = r.done ? 1 : 0;
      g.ret += rewards[i]; g.length++; this.step++;
      if (r.done || g.length >= L.episode_limit) {
        this.finished.push({ ret: g.ret, length: g.length, ended: r.done });
        if (!r.done) {                                 // cut short: carry the value of where it stood
          const o2 = g.env.observe(a);
          rewards[i] += L.discount * net.forward(this.params, o2.cells, o2.side).value; done[i] = 1;
        }
        this.games[e] = this.newEpisode(g.env);
      }
    }
    for (let e = 0; e < N; e++) {
      const g = this.games[e], o = g.env.observe(this.agentOf(g.env));
      last[e] = net.forward(this.params, o.cells, o.side).value;
    }
    const { adv, ret } = gae(rewards, values, done, last, T, N, L.discount, L.gae);
    // advantages normalized over the rollout
    let mean = 0, sq = 0; for (const a of adv) mean += a; mean /= B;
    for (const a of adv) sq += (a - mean) ** 2;
    const sd = Math.sqrt(sq / B) + 1e-8; for (let i = 0; i < B; i++) adv[i] = (adv[i] - mean) / sd;

    const opts = { clip: L.clip, valueWeight: L.value_weight, entropyWeight: L.entropy_weight };
    const M = Math.min(L.minibatch, B), order = Array.from({ length: B }, (_, i) => i);
    const rate = scheduled(L.rate, this.step);
    let stats = null, norm = 0;
    for (let ep = 0; ep < L.epochs; ep++) {
      for (let i = B - 1; i > 0; i--) { const j = Math.floor(this.rng() * (i + 1)); [order[i], order[j]] = [order[j], order[i]]; }
      for (let s = 0; s + M <= B; s += M) {
        const idx = order.slice(s, s + M);
        const mb = { n: M, cells: gather(cells, idx, net.cellsLen), side: gather(side, idx, net.sideLen),
                     presses: gather(presses, idx, net.nk), oldLogp: gather(oldLogp, idx, 1),
                     adv: gather(adv, idx, 1), ret: gather(ret, idx, 1) };
        stats = ppoLoss(net, this.params, mb, opts);
        norm = clipGlobalNorm(stats.grads, L.grad_clip);
        this.adam.step(this.params, stats.grads, rate);
      }
    }
    const fin = this.finished; this.finished = [];
    return { step: this.step, rate, episodes: fin.length,
             meanReturn: fin.length ? fin.reduce((a, f) => a + f.ret, 0) / fin.length : null,
             meanLength: fin.length ? fin.reduce((a, f) => a + f.length, 0) / fin.length : null,
             loss: stats.loss, policyLoss: stats.policy, valueLoss: stats.value, entropy: stats.entropy,
             clipFraction: stats.clipFraction, gradNorm: norm };
  }

  // Validation: episodes from the given seeds, each key held exactly when its
  // logit is positive, nothing learned. Mean return and length.
  validate(env, seeds, stage = 1) {
    let ret = 0, length = 0;
    for (const seed of seeds) {
      env.reset(seed, stage);
      for (let n = 0; n < this.learn.episode_limit; n++) {
        const a = this.agentOf(env), o = env.observe(a);
        const f = this.net.forward(this.params, o.cells, o.side);
        const r = env.step(new Map([[a.channel, Uint8Array.from(f.logits, z => z > 0 ? 1 : 0)]]));
        ret += r.rewards.get(a.channel) ?? 0; length++;
        if (r.done) break;
      }
    }
    return { meanReturn: ret / seeds.length, meanLength: length / seeds.length };
  }
}

function gather(src, idx, w) {
  const out = new src.constructor(idx.length * w);
  idx.forEach((i, k) => out.set(src.subarray(i * w, (i + 1) * w), k * w));
  return out;
}
