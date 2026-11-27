// A game as a training environment (agent_implementation_plan.md, stage 2),
// headless: no DOM. An agent is a terminal (rate_unification_plan.md): it
// sees what a person at a terminal sees, summarized (its cursor's view,
// rendered by an atlas, and a side vector of its observed meters, a waiting
// message and its drive/3 features), and acts by holding keys for a
// decision interval.
//
//   const env = new Env(sim, meta, play, { atlas, ticksPerDecision: 6 });
//   env.reset(seed);
//   for (const a of env.agents()) { const { cells, side } = env.observe(a); ... }
//   const { rewards, done } = env.step(new Map([[a.terminal, pressBits]]));
//
// Observation layout (agent.json records it): cells is [2R+1][2R+1][3 r^2 +
// 2], row-major from the top left of the view, each cell its patch's RGB in
// [0, 1] (space-to-depth: r rows of r pixels of R, G, B) then two flags,
// visible and remembered, all 0 where unseen. side is each observed meter
// (those terminal scripts read with measure/3, then the count meters) scaled
// by its range; 1 if a message is waiting; the drive/3 features. The keys are
// those rates read (key/2), in the kernel's order.
import { Game, TICKS } from './rd_game.mjs';
import { appearance } from './rd_appearance.mjs';

export class Env {
  constructor(sim, meta, play, { atlas = null, patch = 4, ticksPerDecision = Math.round(0.1 * TICKS), characters = null, policy = null } = {}) {
    this.sim = sim; this.meta = meta; this.play = play;
    this.r = patch; this.atlas = atlas || colorAtlas(meta, patch);
    this.ticksPerDecision = ticksPerDecision;
    const g = meta.game;
    this.keys = g.keys.map(k => ({ key: k.key, code: k.code }));
    const obs = g.observed_meters.filter(m => g.meters.some(x => x.name === m));
    this.observed = [...obs, ...g.meters.filter(m => m.kind === 'count' && !obs.includes(m.name)).map(m => m.name)];
    this.policyOf = new Map();          // state code -> [policy, features]
    for (const p of g.drive || []) for (const [c, f] of p.states) this.policyOf.set(BigInt(c), [p.policy, f]);
    this.featureLen = new Map((g.drive || []).map(p => [p.policy, p.features]));
    this.rewardOf = new Map((g.rewards || []).map(r => [r.policy, r.meter]));
    // the characters the agents play: by default each character whose state
    // a policy plays (with `policy`, that policy: the other roles are left to
    // their idle rates), once
    const plays = c => { const pf = this.policyOf.get(BigInt(c.state)); return pf && (!policy || pf[0] === policy); };
    this.characters = characters || g.characters.filter(plays).map(c => c.name);
    // and the other characters a policy plays, on the board with no terminal
    this.others = characters ? [] : g.characters.filter(c => this.policyOf.has(BigInt(c.state)) && !plays(c)).map(c => c.name);
  }

  // A new episode: the world started from `seed` (begin/0), and an agent
  // terminal joined for each character. Without Prolog
  // (play null), `script` is begin/0's effects as a game with Prolog recorded
  // them (game.beginScript).
  reset(seed, script = null) {
    const sim = this.sim, game = this.game = new Game(sim, this.meta, null, this.play);
    if (!this.play) game.beginScript = script;
    const N = game.levelSize(); if (N) sim.configure(N, N);
    sim.seed(seed); game.seed = seed; game.start();
    this.ids = this.characters.map(c => game.join(c, 'agent'));
    for (const c of this.others) game.spawnUncontrolled(c);
    game.tick();                        // (they spawn)
    this.held = new Map();              // terminal -> the key bits it holds
    this.policyOfTerminal = new Map();  // terminal -> the policy of the last state it played
    return this;
  }

  // The agents now: terminals whose cursor's state a policy plays, with the
  // policy. A terminal keeps the policy of the last state a policy played
  // there while its cursor is on a state none plays (gems' stunned player),
  // and goes on observing and acting.
  agents() {
    const out = [], grid = this.sim.grid();
    for (const id of this.ids) {
      const t = this.game.terminal(id);
      if (!t || t.over || t.site < 0) continue;
      const pf = this.policyOf.get(grid[t.site]);
      if (pf) this.policyOfTerminal.set(id, pf[0]);
      const policy = this.policyOfTerminal.get(id) ?? null;
      if (policy) out.push({ terminal: id, policy });
    }
    return out;
  }

  // What the agent sees.
  observe(agent) {
    const game = this.game, t = game.terminal(agent.terminal);
    const R = game.viewOf(agent.terminal);
    if (R === null) throw new Error(`no view/2 for the state under terminal ${agent.terminal}`);
    const D = 2 * R + 1, P = 3 * this.r * this.r, C = P + 2, cells = new Float32Array(D * D * C);
    const grid = this.sim.grid(), sight = game.sightOf(agent.terminal);
    for (let dr = -R; dr <= R; dr++) for (let dq = -R; dq <= R; dq++) {
      const i = game.offsetSite(t.site, dq, dr), o = ((dr + R) * D + (dq + R)) * C;
      let code = null, flag = P;                        // flag: the visible channel (P) or remembered (P + 1)
      if (!sight || sight.visible.has(i)) code = grid[i];
      else if (sight.seen && sight.seen.has(i)) { code = sight.seen.get(i); flag = P + 1; }
      if (code === null) continue;
      cells.set(this.atlas(code), o); cells[o + flag] = 1;
    }
    const side = [];
    for (const m of this.observed) side.push(this.scaled(agent.terminal, m));
    side.push(game.modalFor(agent.terminal) ? 1 : 0);
    const pf = this.policyOf.get(grid[t.site]);
    if (pf) side.push(...pf[1]);
    else for (let j = this.featureLen.get(agent.policy); j > 0; j--) side.push(0);   // (a state the policy does not play)
    return { cells, side: Float32Array.from(side) };
  }

  // Hold each agent's keys (a bit per key) for one decision interval; the
  // rewards are the changes of each terminal's reward meter (reward/2, by
  // its policy) over it. Done: the world is over, or every agent's terminal.
  step(presses) {
    const game = this.game;
    // an agent cannot read: a message to it (say/1, pause/1) is acknowledged
    // at once, so that its keys are not held up
    for (const id of this.ids) if (game.modalFor(id)) game.ack(id);
    for (const [id, bits] of presses) {
      const was = this.held.get(id) || [];
      this.keys.forEach((key, j) => {
        const want = !!bits[j];
        if (want && !was[j]) game.keyDown(key.code, id);
        else if (!want && was[j]) game.keyUp(key.code, id);
      });
      this.held.set(id, Array.from(this.keys, (_, j) => !!bits[j]));
    }
    const meterOf = id => { const p = this.policyOfTerminal.get(id), m = p && this.rewardOf.get(p); return m ? game.meterOf(id, m) ?? 0 : 0; };
    const before = new Map(this.ids.map(id => [id, meterOf(id)]));
    for (let k = 0; k < this.ticksPerDecision && game.tick(); k++);
    const rewards = new Map();
    for (const id of this.ids) if (this.policyOfTerminal.has(id)) rewards.set(id, meterOf(id) - before.get(id));
    const done = !!game.over || this.ids.every(id => { const t = game.terminal(id); return !t || t.over || t.removed; });
    return { rewards, done };
  }

  // an observed meter in [0, 1]: a stock by its range, a count by the board
  scaled(id, name) {
    const spec = this.game.meterSpecs.find(s => s.name === name), v = this.game.meterOf(id, name) ?? 0;
    if (spec && spec.kind === 'stock') return spec.max > spec.min ? (v - spec.min) / (spec.max - spec.min) : 0;
    return v / this.sim.grid().length;
  }
}

// A stand-in atlas without a canvas (tests, node): each state's patch is its
// background colour (as the viewer draws it: color/2, or a hashed colour),
// with its icon's tint in the middle r/2 x r/2 pixels, so that icons on one
// background stay apart. Pages and workers render the real tiles
// (runtime/rd_atlas.mjs).
export function colorAtlas(meta, r) {
  const ap = appearance(meta), hex = s => parseInt(s.slice(1), 16), cache = new Map();
  return code => {
    let p = cache.get(code); if (p) return p;
    const bg = ap.rgbOf(code), ic = ap.iconOf(code), fg = ic ? hex(ic.color) : bg, lo = r / 4, hi = r - r / 4;
    p = new Float32Array(3 * r * r);
    for (let y = 0; y < r; y++) for (let x = 0; x < r; x++) {
      const v = x >= lo && x < hi && y >= lo && y < hi ? fg : bg, o = 3 * (y * r + x);
      p[o] = (v >> 16 & 255) / 255; p[o + 1] = (v >> 8 & 255) / 255; p[o + 2] = (v & 255) / 255;
    }
    cache.set(code, p);
    return p;
  };
}
