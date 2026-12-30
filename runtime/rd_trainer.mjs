// Training one policy of a compiled trainer file (agent_implementation_plan.md,
// stage 6): the games, the learner (the GPU where there is one, else the CPU
// reference), PPO, validation on held-out seeds keeping the best parameters,
// and checkpoints. The same code runs under node (tests/test_trainer.mjs) and
// in the trainer page's worker (viewer/train-worker.js).
//
//   const tr = await Trainer.create({ meta, wasm, agent, play, policy, device, atlas });
//   for (;;) { const report = await tr.step(); ... }     // one rollout and its updates
//   const ck = await tr.checkpoint();  await tr.restore(ck);
//
// A checkpoint holds the parameters and the optimizer's state, the step, the
// best validation so far with its parameters, and what the parameters fit:
// the policy's interface signature and its layer list. It is restored only
// into a network with the same signature and layers.
import { instantiate } from './rd_runtime.mjs';
import { Env } from './rd_env.mjs';
import { PPO, CpuLearner, GpuLearner, initialParams } from './rd_ppo.mjs';
import { Collector } from './rd_rollout.mjs';

const PREVIEW = 300;                                 // decisions
export const VALIDATION_SEEDS = Array.from({ length: 16 }, (_, i) => 1_000_000_007 + i);

export class Trainer {
  // workers (optional): rollout workers, [{ n, run(job, progress) }] (runtime/rd_rollout.mjs);
  // the games then run there, and this side makes their boards with Prolog.
  static async create({ meta, wasm, agent, play, policy = null, device = null, atlas = null, seed = null, validateEvery = 5, workers = null }) {
    const pol = policy ? agent.policies.find(p => p.policy === policy) : agent.policies[0];
    if (!pol) throw new Error(`no policy ${policy} in agent.json`);
    const L = pol.learn, mk = async () => new Env(await instantiate(wasm, meta), meta, play,
      { atlas, patch: pol.input.patch, ticksPerDecision: L.decision_ticks, policy: pol.policy });
    const envs = [], vEnvs = [];
    if (!workers) for (let i = 0; i < L.envs; i++) envs.push(await mk());
    for (let i = 0; i < Math.min(8, VALIDATION_SEEDS.length); i++) vEnvs.push(await mk());
    const s = seed ?? L.seed, p0 = initialParams(pol, s);
    const learner = device ? new GpuLearner(device, pol, p0) : new CpuLearner(pol, p0);
    let collector = null;
    if (workers) {
      const makerEnv = await mk();
      const maker = seed => { makerEnv.reset(seed); return { seed, script: makerEnv.game.beginScript }; };
      collector = new Collector(pol, maker, workers);
    }
    return new Trainer(pol, envs, vEnvs, learner, s, validateEvery, device ? 'gpu' : 'cpu', collector);
  }

  constructor(policy, envs, vEnvs, learner, seed, validateEvery, on, collector = null) {
    Object.assign(this, { policy, envs, vEnvs, learner, seed, validateEvery, on, collector });
    this.run = new PPO(policy, envs, learner, { seed, collector });
    this.updates = 0; this.best = null; this.history = []; this.nextValidation = validateEvery;
  }

  // One rollout and its updates; now and then (every validateEvery updates or
// more), a validation.
  async step() {
    const t0 = Date.now(), r = await this.run.update();
    this.updates++;
    r.update = this.updates; r.seconds = (Date.now() - t0) / 1000;
    if (this.updates >= this.nextValidation) {
      const v = await this.run.validate(this.vEnvs, VALIDATION_SEEDS);
      r.validation = v;
      // the next one after at least validateEvery updates, and late enough
      // that validation is at most a quarter of the decisions played
      const cost = v.meanLength * VALIDATION_SEEDS.length, perUpdate = this.policy.learn.horizon * this.policy.learn.envs;
      this.nextValidation = this.updates + Math.max(this.validateEvery, Math.ceil(cost / (0.25 * perUpdate)));
      if (!this.best || v.meanReturn > this.best.meanReturn || (v.meanReturn === this.best.meanReturn && v.meanLength < this.best.meanLength)) {
        const st = await this.learner.getState();
        this.best = { ...v, step: this.run.step, params: Float32Array.from(st.params) };
        r.best = true;
      }
    }
    this.history.push({ step: r.step, meanReturn: r.meanReturn, meanLength: r.meanLength, entropy: r.entropy,
                        validation: r.validation ? r.validation.meanReturn : null });
    return r;
  }

  // The start of a held-out episode with the parameters as they are, to watch
  // before the first validation. It changes nothing in the run.
  async preview() { return (await this.run.validate(this.vEnvs.slice(0, 1), VALIDATION_SEEDS.slice(0, 1), PREVIEW)).example; }

  async checkpoint() {
    const st = await this.learner.getState(), p = this.policy;
    return { format: 'rdc-agent/1', policy: p.policy, signature: p.signature, layers: p.layers.map(l => l.layer),
             step: this.run.step, updates: this.updates, on: this.on,
             best: this.best && { meanReturn: this.best.meanReturn, meanLength: this.best.meanLength, step: this.best.step, params: b64(this.best.params) },
             state: { t: st.t, params: b64(st.params), m: b64(st.m), v: b64(st.v) }, history: this.history };
  }

  async restore(ck) {
    const p = this.policy;
    if (ck.format !== 'rdc-agent/1') throw new Error('not an agent checkpoint');
    if (ck.policy !== p.policy || ck.signature !== p.signature || String(ck.layers) !== String(p.layers.map(l => l.layer)))
      throw new Error(`the checkpoint is for another network (${ck.policy}, signature ${ck.signature})`);
    this.learner.setState({ t: ck.state.t, params: unb64(ck.state.params), m: unb64(ck.state.m), v: unb64(ck.state.v) });
    this.run.step = ck.step; this.updates = ck.updates; this.history = ck.history || [];
    this.nextValidation = this.updates + this.validateEvery;
    this.run.episodeSeed += ck.step;                // (fresh games, not the ones already played)
    this.best = ck.best && { ...ck.best, params: unb64(ck.best.params) };
  }
}

// Float32Array <-> base64, in browsers and node alike
export function b64(f) {
  const u = new Uint8Array(f.buffer, f.byteOffset, f.byteLength);
  let s = ''; for (let i = 0; i < u.length; i += 0x8000) s += String.fromCharCode(...u.subarray(i, i + 0x8000));
  return btoa(s);
}
export function unb64(s) {
  const b = atob(s), u = new Uint8Array(b.length);
  for (let i = 0; i < b.length; i++) u[i] = b.charCodeAt(i);
  return new Float32Array(u.buffer);
}
