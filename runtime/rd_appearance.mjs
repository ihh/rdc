// What the viewer draws for a state (viewer/viewer.mjs, drawTiles): its
// background colour (color/2, or a colour hashed from the code when no
// clause matches), its icon (icon/2,3) and the icon's tint (the icon's own
// colour, or black or white by the background's lightness), and the angle the
// icon is turned to (rotate/2,3). The agents' atlases (runtime/rd_env.mjs,
// runtime/rd_atlas.mjs) draw from this, so that an agent sees what a player
// sees.
import { prepareCases, matches } from './rd_tools.mjs';

export function appearance(meta) {
  const cols = meta.colors.map(c => ({ MA: BigInt(c.ma), VA: BigInt(c.va), table: new Map(c.rows),
    ks: c.keys.map(k => ({ off: BigInt(k.off), mask: (1n << BigInt(k.width)) - 1n, radix: k.radix, stride: k.stride })) }));
  const icons = (meta.icons || []).map(ic => ({ src: ic.src, color: ic.color, cases: prepareCases(ic.cases) }));
  const g = meta.game, hex = (meta.world.shear || 0) === 2;
  const screenVec = (dq, dr) => hex ? [dq + dr / 2, dr * Math.sqrt(3) / 2] : [dq, dr];
  const angles = new Map((g && g.rotations || []).map(([c, d, deg]) => {
    const [sx, sy] = screenVec(...meta.world.neighbours[d]);
    return [BigInt(c), Math.atan2(sy, sx) + Math.PI / 2 + deg * Math.PI / 180];
  }));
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
  // the icon and its tint, or null
  const iconOf = code => {
    const k = icons.findIndex(ic => matches(ic.cases, code));
    if (k < 0) return null;
    const bg = rgbOf(code), lum = (0.3 * (bg >> 16) + 0.59 * ((bg >> 8) & 255) + 0.11 * (bg & 255)) / 255;
    return { index: k, src: icons[k].src, color: icons[k].color || (lum > 0.5 ? '#000000' : '#ffffff') };
  };
  const angleOf = code => angles.get(code);
  // the tints each icon can be drawn in: its own colour, or black and white
  const tints = icons.map(ic => ic.color ? [ic.color] : ['#000000', '#ffffff']);
  return { rgbOf, iconOf, angleOf, icons, tints };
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
