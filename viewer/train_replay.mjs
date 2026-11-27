// Watching the agent (viewer/train.html): the trainer's worker keeps one
// validation episode each time it validates (its seed, stage, begin script
// and event log), and this replays the newest on the page's own copy of the
// simulation, without Prolog (Game.replay; timers run as straight-line
// programs), drawing the agent's view as the viewer does: colours, icons,
// sight. It loops: when an episode ends it starts the newest example. It runs
// on the page's thread, apart from the trainer's worker.
import { instantiate } from '../runtime/rd_runtime.mjs';
import { Game, TICKS } from '../runtime/rd_game.mjs';
import { appearance } from '../runtime/rd_appearance.mjs';

export class Replayer {
  constructor(canvas, caption) { this.canvas = canvas; this.caption = caption; this.latest = null; this.speed = 1; this.on = true; }

  // a new model: its module, appearance and icon bitmaps (iconBitmaps)
  async load(meta, wasm, bitmaps) {
    this.meta = meta; this.sim = await instantiate(wasm, meta); this.look = appearance(meta);
    this.bitmaps = bitmaps; this.latest = null; this.game = null;
    this.reward = new Map((meta.game.rewards || []).map(r => [r.policy, r.meter]));
  }
  // the newest example (from a validation at `step` decisions)
  offer(example, step) {
    if (!example || !this.sim) return;
    this.latest = { ...example, step };
    if (!this.game && this.on) this.begin();
  }
  begin() {
    const ex = this.latest; if (!ex) return;
    const sim = this.sim, game = new Game(sim, this.meta, null, null), N = game.levelSize() || 64;
    sim.configure(N, N); sim.seed(ex.seed);
    game.stage = ex.stage; game.seed = ex.seed; game.beginScript = ex.script;
    game.start(); game.replay(ex.record);
    this.game = game; this.ex = ex; this.t0 = performance.now(); this.done = null;
    if (!this.raf) this.raf = requestAnimationFrame(t => this.frame(t));
  }
  frame(now) {
    this.raf = null;
    if (!this.on) return;
    const g = this.game, ex = this.ex;
    if (g) {
      const due = Math.min(ex.record.ticks, Math.floor((now - this.t0) / 1000 * TICKS * this.speed));
      let n = 0;
      while (g.k < due && n++ < 64 && g.tick());
      const over = g.k >= ex.record.ticks || g.over;
      this.draw();
      if (over) {
        if (this.done === null) this.done = now;
        else if (now - this.done > 1500) { this.game = null; this.begin(); }   // a pause on the ending, then the newest
      }
    }
    if (this.game) this.raf = requestAnimationFrame(t => this.frame(t));
  }
  setOn(on) { this.on = on; if (on && !this.game) this.begin(); else if (on && !this.raf) this.raf = requestAnimationFrame(t => this.frame(t)); }

  draw() {
    const g = this.game, ex = this.ex, cv = this.canvas, ctx = cv.getContext('2d');
    const t = g.terminal(ex.terminal), grid = this.sim.grid(), W = this.sim.w;
    const at = t ? (t.site >= 0 ? t.site : t.last) : undefined;
    const R = t ? g.viewOf(ex.terminal) ?? null : null;
    const D = R === null ? W : 2 * R + 1, S = Math.floor(Math.min(cv.width, cv.height) / D);
    const ox = (cv.width - S * D) / 2, oy = (cv.height - S * D) / 2;
    const sight = t && t.site >= 0 ? g.sightOf(ex.terminal) : null;
    ctx.fillStyle = '#000'; ctx.fillRect(0, 0, cv.width, cv.height);
    for (let dr = 0; dr < D; dr++) for (let dq = 0; dq < D; dq++) {
      const i = R === null ? dr * W + dq : at === undefined ? -1 : g.offsetSite(at, dq - R, dr - R);
      if (i < 0) continue;
      let code = grid[i], dim = false;
      if (sight && !sight.visible.has(i)) { if (sight.seen && sight.seen.has(i)) { code = sight.seen.get(i); dim = true; } else continue; }
      const x = ox + dq * S, y = oy + dr * S;
      ctx.globalAlpha = dim ? 0.35 : 1;
      ctx.fillStyle = '#' + this.look.rgbOf(code).toString(16).padStart(6, '0'); ctx.fillRect(x, y, S, S);
      for (const d of this.look.drawsOf(code)) {
        const img = this.bitmaps.get(`${d.index}|${d.color}`); if (!img) continue;
        const z = S * 0.875 * d.scale;
        ctx.save(); ctx.translate(x + S / 2 + d.dx * S, y + S / 2 + d.dy * S); if (d.angle !== undefined) ctx.rotate(d.angle);
        ctx.drawImage(img, -z / 2, -z / 2, z, z); ctx.restore();
      }
      if (i === (t && t.site)) { ctx.strokeStyle = '#fff'; ctx.lineWidth = 2; ctx.strokeRect(x + 1, y + 1, S - 2, S - 2); }
    }
    ctx.globalAlpha = 1;
    const m = this.reward.get(ex.policy), score = m && t ? g.meterOf(ex.terminal, m) ?? 0 : null;
    const secs = (g.k / TICKS).toFixed(1), end = g.over ? ` (${g.over.message})` : t && t.over ? ` (${t.over.message})` : '';
    this.caption.textContent = `${ex.policy} at ${ex.step.toLocaleString()} decisions: ${m ? `${m} ${score} of ${ex.ret}` : `return ${ex.ret}`}, ${secs} s${end}`;
  }
}
