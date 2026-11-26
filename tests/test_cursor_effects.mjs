// Reaction effects on terminals at the kernel (models/test/cursor_effects.pl),
// on every kernel the module has: a walker's cursor follows it by swap; its
// coins go to its terminal (gain/2); drifting coins pay everyone
// (all_gain/2); a wolf beside it removes its cursor (remove(target)); a
// cursor cannot be placed where another stands. tests/test_cursor_effects.mjs OUT
import fs from 'node:fs';
import assert from 'node:assert/strict';
import { instantiate, decode } from '../runtime/rd_runtime.mjs';

const [dir] = process.argv.slice(2);
const meta = JSON.parse(fs.readFileSync(`${dir}/model.json`)), wasm = fs.readFileSync(`${dir}/model.wasm`);
const code = t => { for (let c = 0n; c < 8n; c++) { try { if (decode(meta.cell_type, c) === t) return c; } catch {} } };
const E = code('empty'), WK = code('walker'), CO = code('coin'), WO = code('wolf'), RE = code('remains'), N = 32;
const sim0 = await instantiate(wasm, meta);
const kernels = sim0.switching ? ['uniformized', 'clocked', 'sum', 'direct'] : [sim0.active];
for (const k of kernels) {
  const mk = async seed => { const s = await instantiate(wasm, meta); s.configure(N, N); s.seed(seed); if (s.switching) s.setKernel(k); return s; };
  // the cursor follows the walker; its coins are its terminal's
  {
    const s = await mk(1), g = s.grid(); g.fill(E);
    const at = 16 * N + 16; g[at] = WK;
    for (let i = 0; i < 40; i++) g[(i * 7 + 3) % (N * N)] = g[(i * 7 + 3) % (N * N)] === E ? CO : g[(i * 7 + 3) % (N * N)];
    for (let i = 0; i < g.length; i++) s.touch(i);
    assert.ok(s.placeCursor(3, at), 'placed');
    assert.equal(s.placeCursor(4, at), false, `${k}: no second cursor on an occupied site`);
    let coins = 0;
    for (let t = 1; t <= 20; t++) {
      s.runUntil(t);
      const w = [...s.grid()].indexOf(WK);
      assert.equal(s.cursorSite(3), w, `${k}: the cursor is on the walker at t = ${t}`);
      assert.equal(s.cursorAtSite(w), 3);
      coins += s.takeTerminalGains(3).coins || 0;
    }
    const left = [...s.grid()].filter(v => v === CO).length;
    assert.equal(coins, 40 - left, `${k}: every coin the walker took was its terminal's (${coins})`);
    assert.ok(Object.keys(s.takeTerminalGains(4)).length === 0, 'and none another terminal\'s');
    assert.ok((s.takeGains().drift || 0) > 0, `${k}: drifting coins paid everyone (all_gain)`);
  }
  // a wolf removes the walker's cursor, leaving remains
  {
    const s = await mk(2), g = s.grid(); g.fill(E);
    const at = 5 * N + 5; g[at] = WK; for (const d of [1, -1, N, -N]) g[at + d] = WO;   // (it cannot get away)
    for (let i = 0; i < g.length; i++) s.touch(i);
    s.placeCursor(0, at);
    for (let t = 1; t <= 40 && s.cursorSite(0) !== -2; t++) s.runUntil(t);
    assert.equal(s.cursorSite(0), -2, `${k}: the wolf removed the cursor`);
    assert.ok([...s.grid()].includes(RE), 'leaving remains');
    assert.equal([...s.grid()].map((_, i) => s.cursorAtSite(i)).filter(x => x >= 0).length, 0, 'no cursor is left on the board');
  }
}
console.log(`cursor effects: the cursor follows its walker by swap, its coins are its terminal's, all_gain pays everyone, a wolf removes it (kernels: ${kernels.join(', ')})`);
