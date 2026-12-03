// What the viewer draws for a state (viewer/viewer.mjs, drawTiles): its
// background colour (color/2, or a colour hashed from the code when no
// clause matches) and its icons (icon/3: every matching clause, in order),
// each with its tint (color(C), or black or white by the background's
// lightness), scale, offset in cells and angle (turn(Deg) and face(Dir); icons
// face up). The agents' atlases (runtime/rd_env.mjs, runtime/rd_atlas.mjs)
// draw from this, so that an agent sees what a player sees.

import { Keyed } from './rd_keyed.mjs';

export function appearance(meta) {
  const cols = meta.colors.map(c => ({ MA: BigInt(c.ma), VA: BigInt(c.va), table: new Map(c.rows),
    ks: c.keys.map(k => ({ off: BigInt(k.off), mask: (1n << BigInt(k.width)) - 1n, radix: k.radix, stride: k.stride })) }));
  const ic = meta.icons || { images: [], table: null }, hex = (meta.world.shear || 0) === 2;
  const screenVec = (dq, dr) => hex ? [dq + dr / 2, dr * Math.sqrt(3) / 2] : [dq, dr];
  const faceAngle = d => { const [sx, sy] = screenVec(...meta.world.neighbours[d]); return Math.atan2(sy, sx) + Math.PI / 2; };
  const table = new Keyed(ic.table);                 // (keyed by class: lib/rd_keyed.pl)
  const rgbOf = code => {
    for (const c of cols) {
      if ((code & c.MA) !== c.VA) continue;
      let key = 0, ok = true;
      for (const k of c.ks) { const v = Number((code >> k.off) & k.mask); if (v >= k.radix) { ok = false; break; } key += v * k.stride; }
      if (!ok) continue;
      const v = c.table.get(key);
      if (v !== undefined) return v;
    }
    return hashColor(code);
  };
  // the state's icons, in drawing order: {index, src, color, scale, dx, dy,
  // angle, face} (angle in radians, clockwise, or undefined: unturned; face,
  // the direction face/1 gives, or null)
  const cache = new Map();
  const drawsOf = code => {
    let r = cache.get(code); if (r) return r;
    const ds = table.get(code) || [];
    const bg = ds.length ? rgbOf(code) : 0, lum = (0.3 * (bg >> 16) + 0.59 * ((bg >> 8) & 255) + 0.11 * (bg & 255)) / 255;
    r = ds.map(d => {
      const a = (d.face === null ? 0 : faceAngle(d.face)) + d.turn * Math.PI / 180;
      return { index: d.image, src: ic.images[d.image], color: d.color || (lum > 0.5 ? '#000000' : '#ffffff'),
               scale: d.scale, dx: d.dx, dy: d.dy, angle: d.face === null && d.turn === 0 ? undefined : a, face: d.face ?? null };
    });
    cache.set(code, r);
    return r;
  };
  const iconOf = code => drawsOf(code)[0] || null;      // the first icon, or null
  // the tints each image can be drawn in: its colours, and black and white if
  // some clause leaves the colour to the background
  const tints = ic.images.map((_, k) => {
    const set = new Set();
    for (const ds of table.values()) for (const d of ds) if (d.image === k) { if (d.color) set.add(d.color); else { set.add('#000000'); set.add('#ffffff'); } }
    return [...set];
  });
  const icons = ic.images.map(src => ({ src }));
  return { rgbOf, drawsOf, iconOf, icons, tints };
}

// a colour for a state no color/2 clause covers: hue from the code
export function hashColor(code) {
  const h = Number(code % 360n), l = 45 + Number((code >> 9n) % 20n);
  return hslToRgb(h, 55, l);
}
function hslToRgb(h, s, l) {
  s /= 100; l /= 100;
  const k = n => (n + h / 30) % 12, a = s * Math.min(l, 1 - l);
  const f = n => Math.round(255 * (l - a * Math.max(-1, Math.min(k(n) - 3, Math.min(9 - k(n), 1)))));
  return (f(0) << 16) | (f(8) << 8) | f(4);
}
