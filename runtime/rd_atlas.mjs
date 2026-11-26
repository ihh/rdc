// The appearance atlas (agent_implementation_plan.md, stage 2b): each state's
// tile as the viewer draws it, rendered at r x r for an agent's
// observation (3 r^2 values: r rows of r pixels of R, G, B in [0, 1]).
//
//   const bitmaps = await iconBitmaps(meta);       // on a page (decodes the SVGs)
//   const atlas = canvasAtlas(meta, r, bitmaps);   // on a page or in a worker
//   atlas(code) -> Float32Array(3 r^2)
//
// A tile is drawn at 8 r pixels a side (the background, the icon inset as
// the viewer insets it, turned, scaled and offset as icon/3 says) on an OffscreenCanvas, and each
// 8 x 8 block averaged to one pixel. Workers cannot decode SVG in every
// browser, so the page decodes the icons, in each tint they can be drawn in,
// into ImageBitmaps, which it can transfer to a worker. Tiles are square on hex
// worlds too.
import { appearance } from './rd_appearance.mjs';

const GAME_ICONS = 'https://cdn.jsdelivr.net/gh/game-icons/icons@82d948812bfe3f269ef8f731dcdb07b08160edc4/';

// The icons of a model as ImageBitmaps, keyed `${index}|${tint}` (a missing
// icon is left out: its cells keep their colour, as in the viewer).
export async function iconBitmaps(meta, size = 64) {
  const ap = appearance(meta), out = new Map();
  await Promise.all(ap.icons.flatMap((ic, k) => ap.tints[k].map(async tint => {
    try {
      const url = ic.src.startsWith('game-icons:') ? GAME_ICONS + ic.src.slice(11) + '.svg' : ic.src;
      let svg = await (await fetch(url)).text();
      if (ic.src.startsWith('game-icons:'))
        svg = svg.replace(/<path d="M0 0h512v512H0z"\/>/, '').replace(/fill="#fff"/g, `fill="${tint}"`);
      // (drawn through a canvas at a fixed size: an SVG with only a viewBox
      // can decode to an empty bitmap directly)
      const img = new Image();
      img.src = URL.createObjectURL(new Blob([svg], { type: 'image/svg+xml' }));
      await img.decode();
      const cv = new OffscreenCanvas(size, size);
      cv.getContext('2d').drawImage(img, 0, 0, size, size);
      out.set(`${k}|${tint}`, cv.transferToImageBitmap());
    } catch (e) { /* no icon */ }
  })));
  return out;
}

export function canvasAtlas(meta, r, bitmaps = new Map()) {
  const ap = appearance(meta), S = 8 * r, canvas = new OffscreenCanvas(S, S);
  const ctx = canvas.getContext('2d', { willReadFrequently: true });
  const z = S * 28 / 32;                      // the viewer's inset: T - 4 of T = 32
  const cache = new Map();
  return code => {
    let p = cache.get(code); if (p) return p;
    const bg = ap.rgbOf(code);
    ctx.fillStyle = '#' + bg.toString(16).padStart(6, '0'); ctx.fillRect(0, 0, S, S);
    for (const ic of ap.drawsOf(code)) {
      const img = bitmaps.get(`${ic.index}|${ic.color}`);
      if (!img) continue;
      const zz = z * ic.scale;
      ctx.save(); ctx.translate(S / 2 + ic.dx * S, S / 2 + ic.dy * S); if (ic.angle !== undefined) ctx.rotate(ic.angle);
      ctx.drawImage(img, -zz / 2, -zz / 2, zz, zz); ctx.restore();
    }
    const d = ctx.getImageData(0, 0, S, S).data;
    p = new Float32Array(3 * r * r);
    for (let y = 0; y < r; y++) for (let x = 0; x < r; x++) {
      let R = 0, G = 0, B = 0;
      for (let v = 0; v < 8; v++) for (let u = 0; u < 8; u++) {
        const o = 4 * ((8 * y + v) * S + 8 * x + u); R += d[o]; G += d[o + 1]; B += d[o + 2];
      }
      const o = 3 * (y * r + x); p[o] = R / (64 * 255); p[o + 1] = G / (64 * 255); p[o + 2] = B / (64 * 255);
    }
    cache.set(code, p);
    return p;
  };
}
