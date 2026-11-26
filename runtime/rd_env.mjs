// A game as a training environment (agent_implementation_plan.md, stage 2),
// headless: no DOM. An agent is a channel: it sees what a human player
// sees, summarized (its cursor's view, rendered by an atlas, and a side
// vector of its keys, the shown meters, a waiting message and its drive/3
// features), and acts by holding keys for a decision interval.
//
//   const env = new Env(sim, meta, play, { atlas, ticksPerDecision: 6 });
//   env.reset(seed);
//   for (const a of env.agents()) { const { cells, side } = env.observe(a); ... }
//   const { rewards, done } = env.step(new Map([[a.channel, pressBits]]));
//
// Observation layout (agent.json will record it): cells is
// [2R+1][2R+1][3 r^2 + 2], row-major from the top left of the view, each
// cell its patch's RGB in [0, 1] (space-to-depth: r rows of r pixels of
// R, G, B) then two flags, visible and remembered, all 0 where unseen.
// side is, per key (in the order of the game's key/3 answers): held, time
// since pressed, time since released (seconds, capped at 1); each shown
// meter scaled by its range; 1 if a message is waiting; the drive/3
// features.
import { Game, TICKS } from './rd_game.mjs';
import { appearance } from './rd_appearance.mjs';

export class Env {
  constructor(sim, meta, play, { atlas = null, patch = 4, ticksPerDecision = Math.round(0.1 * TICKS) } = {}) {
    this.sim = sim; this.meta = meta; this.play = play;
    this.r = patch; this.atlas = atlas || colorAtlas(meta, patch);
    this.ticksPerDecision = ticksPerDecision;
    const g = meta.game;
    // the agent's keys: the distinct keys of the key/3 answers, in order
    this.keys = [];
    for (const b of g.keys) if (!this.keys.some(k => k.key === b.key)) this.keys.push({ key: b.key, code: b.code });
    this.shown = g.show.map(s => s.meter);
    this.policyOf = new Map();          // state code -> [policy, features]
    for (const p of g.drive || []) for (const [c, f] of p.states) this.policyOf.set(BigInt(c), [p.policy, f]);
    this.featureLen = new Map((g.drive || []).map(p => [p.policy, p.features]));
    this.rewardOf = new Map((g.rewards || []).map(r => [r.channel, r.meter]));
  }

  // A new episode: the game started from `seed` (begin/0, the trainer's
  // stage). Without Prolog (play null), `script` is begin/0's effects as a game
  // with Prolog recorded them (game.beginScript).
  reset(seed, stage = 1, script = null) {
    const sim = this.sim, game = this.game = new Game(sim, this.meta, null, this.play);
    game.stage = stage;
    if (!this.play) game.beginScript = script;
    const N = game.levelSize(); if (N) sim.configure(N, N);
    sim.seed(seed); game.seed = seed; game.start();
    this.keyState = new Map();          // channel -> per key {held, pressedAt, releasedAt} (ticks)
    this.lastMeters = new Map(game.meters);
    this.policyOfChannel = new Map();   // channel -> the policy of the last state it played
    return this;
  }

  // The agents now: channels with a reward, or whose cursor's state a policy
  // plays, with the policy and the cursor (a channel plays the cursor of its
  // name). A channel keeps the policy of the last state a policy played there
  // while its cursor is on a state none plays (gems' player, hurt), and goes
  // on observing and acting.
  agents() {
    const out = [], grid = this.sim.grid();
    for (const c of this.game.cursors) {
      const pf = this.policyOf.get(grid[c.site]);
      if (pf) this.policyOfChannel.set(c.id, pf[0]);
      const policy = this.policyOfChannel.get(c.id) ?? null;
      if (policy || this.rewardOf.has(c.id)) out.push({ channel: c.id, cursor: c.id, policy });
    }
    return out;
  }

  // What the agent sees.
  observe(agent) {
    const game = this.game, c = game.byId.get(agent.cursor);
    const R = game.views.get(agent.cursor);
    if (R === undefined) throw new Error(`no view/2 for ${agent.cursor}`);
    const D = 2 * R + 1, P = 3 * this.r * this.r, C = P + 2, cells = new Float32Array(D * D * C);
    const grid = this.sim.grid(), sp = game.sights.get(agent.cursor);
    const vis = c && sp ? game.visible(c, sp.radius) : null;
    if (vis && sp.remember) for (const i of vis) game.seen.set(i, grid[i]);   // (remember/1; one memory per game)
    if (c) for (let dr = -R; dr <= R; dr++) for (let dq = -R; dq <= R; dq++) {
      const i = game.offsetSite(c.site, dq, dr), o = ((dr + R) * D + (dq + R)) * C;
      let code = null, flag = P;                        // flag: the visible channel (P) or remembered (P + 1)
      if (!vis || vis.has(i)) code = grid[i];
      else if (sp.remember && game.seen.has(i)) { code = game.seen.get(i); flag = P + 1; }
      if (code === null) continue;
      cells.set(this.atlas(code), o); cells[o + flag] = 1;
    }
    const ks = this.keyState.get(agent.channel), k = game.k, side = [];
    for (let j = 0; j < this.keys.length; j++) {
      const s = ks && ks[j];
      side.push(s && s.held ? 1 : 0,
                s && s.pressedAt !== null ? Math.min(1, (k - s.pressedAt) / TICKS) : 1,
                s && s.releasedAt !== null ? Math.min(1, (k - s.releasedAt) / TICKS) : 1);
    }
    for (const m of this.shown) side.push(this.scaled(m));
    side.push(game.modal ? 1 : 0);
    const pf = c && this.policyOf.get(grid[c.site]);
    if (pf) side.push(...pf[1]);
    else if (agent.policy) for (let j = this.featureLen.get(agent.policy); j > 0; j--) side.push(0);   // (a state the policy does not play)
    return { cells, side: Float32Array.from(side) };
  }

  // Hold each agent's keys (a bit per key) for one decision interval; the
  // rewards are the changes of each rewarded channel's meter over it.
  step(presses) {
    const game = this.game;
    for (const [ch, bits] of presses) {
      let ks = this.keyState.get(ch);
      if (!ks) this.keyState.set(ch, ks = this.keys.map(() => ({ held: false, pressedAt: null, releasedAt: null })));
      this.keys.forEach((key, j) => {
        const want = !!bits[j];
        if (want && !ks[j].held) { game.keyDown(key.code, ch); ks[j].held = true; ks[j].pressedAt = game.k; }
        else if (!want && ks[j].held) { game.keyUp(key.code, ch); ks[j].held = false; ks[j].releasedAt = game.k; }
      });
    }
    const before = new Map(game.meters);
    for (let t = 0; t < this.ticksPerDecision && game.tick(); t++);
    const rewards = new Map();
    for (const [ch, m] of this.rewardOf) rewards.set(ch, (game.meters.get(m) ?? 0) - (before.get(m) ?? 0));
    return { rewards, done: !!game.over };
  }

  // a shown meter in [0, 1]: a stock by its range, a count by the board
  scaled(name) {
    const spec = this.game.meterSpecs.find(s => s.name === name), v = this.game.meters.get(name) ?? 0;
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
