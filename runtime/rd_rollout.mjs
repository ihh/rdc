// Rollouts in workers without Prolog (agent_implementation_plan.md, stage
// 2c). A rollout worker runs its share of the games and acts with its own
// copy of the network on the CPU (runtime/rd_nn_ref.mjs), so that it sends
// one message per update rather than one per decision. It has no Prolog:
// each new game's board comes from the coordinator as a begin script
// (begin/0's effects, recorded by a game with Prolog: Game.beginScript),
// and every trigger and key goal must have a straight-line program
// (lib/rd_pattern.pl). The coordinator (Collector) makes the boards, sends
// each worker the parameters and boards, and gathers the rollouts for PPO
// (runtime/rd_ppo.mjs, learnFrom).
//
//   worker:       const ro = new Rollout(policy, envs);  ro.collect(job) -> rollout
//   coordinator:  const col = new Collector(policy, maker, workers);
//                 new PPO(policy, [], learner, { collector: col })
//
// workers: functions (job, progress) -> Promise(rollout): a direct call under
// node, a message to a Worker in the browser.
import { Net, gae, pressLogp, sigmoid, rng32 } from './rd_nn_ref.mjs';

// Can this model's games run without Prolog, given begin scripts?
export function prologFree(meta) {
  const g = meta.game;
  return !!g && g.triggers.every(t => t.fast) && (g.paint_fast || []).every(Boolean)
    && (g.begin_vm || []).every(Boolean) && g.characters.every(c => !c.dynamic || c.spawn_vm);
}

export class Rollout {
  constructor(policy, envs) {
    this.policy = policy; this.learn = policy.learn; this.envs = envs;
    this.net = new Net(policy); this.games = null;
  }

  agentOf(env) {
    const a = env.agents().find(a => a.policy === this.policy.policy);
    if (!a) throw new Error(`no agent plays ${this.policy.policy}`);
    return a;
  }

  // A new game in env from the next board (or, if none is left, the last
  // board again with a fresh seed).
  begin(env, boards) {
    let b = boards.shift();
    if (!b) { b = { ...this.lastBoard, seed: this.lastBoard.seed + 7919 }; this.reused++; }
    this.lastBoard = b;
    env.reset(b.seed, b.script);
    return { env, ret: 0, length: 0 };
  }

  // job: { params, T, boards, seed }. Returns the rollout: per decision the
  // observation, presses, log-probability, advantage and return; and the
  // episodes that finished. progress(n) is told the decisions made so far.
  collect({ params, T, boards, seed }, progress = () => {}) {
    const L = this.learn, net = this.net, nk = net.nk, N = this.envs.length, p = Float64Array.from(params);
    const rng = rng32(seed);
    this.reused = 0;
    if (!this.games) this.games = this.envs.map(env => this.begin(env, boards));
    const B = T * N, cells = new Float32Array(B * net.cellsLen), side = new Float32Array(B * net.sideLen);
    const presses = new Uint8Array(B * nk), oldLogp = new Float64Array(B), values = new Float64Array(B);
    const rewards = new Float64Array(B), done = new Uint8Array(B), last = new Float64Array(N), finished = [];
    const look = env => { const a = this.agentOf(env), o = env.observe(a); return { a, o, f: net.forward(p, o.cells, o.side) }; };
    for (let t = 0; t < T; t++, progress(t * N)) for (let e = 0; e < N; e++) {
      const g = this.games[e], i = t * N + e, { a, o, f } = look(g.env);
      cells.set(o.cells, i * net.cellsLen); side.set(o.side, i * net.sideLen);
      const pr = Uint8Array.from(f.logits, x => rng() < sigmoid(x) ? 1 : 0);
      presses.set(pr, i * nk); oldLogp[i] = pressLogp(f.logits, pr); values[i] = f.value;
      const r = g.env.step(new Map([[a.terminal, pr]]));
      rewards[i] = r.rewards.get(a.terminal) ?? 0; done[i] = r.done ? 1 : 0;
      g.ret += rewards[i]; g.length++;
      if (r.done || g.length >= L.episode_limit) {
        finished.push({ ret: g.ret, length: g.length, ended: r.done });
        if (!r.done) { rewards[i] += L.discount * look(g.env).f.value; done[i] = 1; }   // cut short: the value carried
        this.games[e] = this.begin(g.env, boards);
      }
    }
    for (let e = 0; e < N; e++) last[e] = look(this.games[e].env).f.value;
    const { adv, ret } = gae(rewards, values, done, last, T, N, L.discount, L.gae);
    return { B, cells, side, presses, oldLogp, adv, ret, finished, reused: this.reused, boardsLeft: boards.length };
  }
}

// The coordinator's side: boards from a game with Prolog, rollouts from the
// workers, put together for PPO.
export class Collector {
  // maker(seed) -> {seed, script}; workers: [{ n, run(job, progress) }]
  constructor(policy, maker, workers) {
    this.policy = policy; this.maker = maker; this.workers = workers;
    this.net = new Net(policy); this.need = workers.map(w => 2 * w.n);   // boards to send each worker
    this.reused = 0;
  }

  async collect(ppo) {
    const L = this.policy.learn, T = L.horizon, net = this.net, nk = net.nk;
    const params = await ppo.learner.params();
    const played = this.workers.map(() => 0), total = T * this.workers.reduce((a, w) => a + w.n, 0);
    const jobs = this.workers.map((w, k) => {
      const boards = Array.from({ length: this.need[k] }, () => this.maker(ppo.episodeSeed++));
      return w.run({ params: Float32Array.from(params), T, boards, seed: Math.floor(ppo.rng() * 2 ** 31) },
        n => { played[k] = n; ppo.onProgress('playing', played.reduce((a, b) => a + b), total); });
    });
    const rs = await Promise.all(jobs);
    // next time, as many boards as this time used, and some spare
    rs.forEach((r, k) => { const used = this.need[k] - r.boardsLeft + r.reused; this.need[k] = Math.max(this.workers[k].n, Math.ceil(1.5 * used) + 1); this.reused += r.reused; });
    const B = rs.reduce((a, r) => a + r.B, 0), out = { B, cells: new Float32Array(B * net.cellsLen), side: new Float32Array(B * net.sideLen),
      presses: new Uint8Array(B * nk), oldLogp: new Float64Array(B), adv: new Float64Array(B), ret: new Float64Array(B) };
    let o = 0;
    for (const r of rs) {
      out.cells.set(r.cells, o * net.cellsLen); out.side.set(r.side, o * net.sideLen); out.presses.set(r.presses, o * nk);
      out.oldLogp.set(r.oldLogp, o); out.adv.set(r.adv, o); out.ret.set(r.ret, o);
      o += r.B; ppo.finished.push(...r.finished);
    }
    ppo.step += B;
    return out;
  }
}
