// Service colours, taken from each vendor logo.
//
// 1. Rasterise the logo and keep its coloured pixels (greys, black and white carry no brand colour).
// 2. k-means in OKLab finds the logo's colours and how much of it each covers.
// 3. Every service may use any colour covering >= 10 % of its logo (its main one costs nothing,
//    another one a little). Hues are then pushed apart until all services and the site accent are
//    `separation` degrees apart; the choice that moves least wins.
// 4. That hue at the palette's OKLCH lightness and chroma, clamped into sRGB.

// ---- OKLab / OKLCH (Björn Ottosson) ----------------------------------------------------------------
const lin = (c) => (c <= 0.04045 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4);
const gam = (c) => (c <= 0.0031308 ? 12.92 * c : 1.055 * c ** (1 / 2.4) - 0.055);
function rgb2lab([r, g, b]) {
  [r, g, b] = [r / 255, g / 255, b / 255].map(lin);
  const l = Math.cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b);
  const m = Math.cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b);
  const s = Math.cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b);
  return [0.2104542553 * l + 0.793617785 * m - 0.0040720468 * s, 1.9779984951 * l - 2.428592205 * m + 0.4505937099 * s, 0.0259040371 * l + 0.7827717662 * m - 0.808675766 * s];
}
function lab2rgb([L, a, b]) {
  const l = (L + 0.3963377774 * a + 0.2158037573 * b) ** 3, m = (L - 0.1055613458 * a - 0.0638541728 * b) ** 3, s = (L - 0.0894841775 * a - 1.291485548 * b) ** 3;
  return [4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s, -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s, -0.0041960863 * l - 0.7034186147 * m + 1.707614701 * s].map(gam);
}
const lch = ([L, a, b]) => [L, Math.hypot(a, b), (Math.atan2(b, a) * 180 / Math.PI + 360) % 360];
const fromLch = (L, C, h) => [L, C * Math.cos(h * Math.PI / 180), C * Math.sin(h * Math.PI / 180)];
const inGamut = (rgb) => rgb.every((v) => v >= -1e-4 && v <= 1 + 1e-4);
// Largest chroma <= C that fits sRGB at this lightness and hue.
function oklch(L, C, h) { let c = C; while (c > 0 && !inGamut(lab2rgb(fromLch(L, c, h)))) c -= 0.002; return lab2rgb(fromLch(L, Math.max(c, 0), h)); }
const hex = (rgb) => "#" + rgb.map((v) => Math.round(Math.min(1, Math.max(0, v)) * 255).toString(16).padStart(2, "0")).join("");
const fromHex = (h) => [1, 3, 5].map((i) => parseInt(h.slice(i, i + 2), 16));

// ---- clustering ------------------------------------------------------------------------------------
function kmeans(pts, k) {
  const d2 = (p, q) => (p[0] - q[0]) ** 2 + (p[1] - q[1]) ** 2 + (p[2] - q[2]) ** 2;
  // Deterministic start: the most chromatic pixel, then each time the pixel farthest from all centres.
  const cen = [pts.reduce((a, p) => (lch(p)[1] > lch(a)[1] ? p : a))];
  while (cen.length < k) cen.push(pts.reduce((a, p) => (Math.min(...cen.map((c) => d2(p, c))) > Math.min(...cen.map((c) => d2(a, c))) ? p : a)));
  let as = [];
  for (let it = 0; it < 30; it++) {
    as = pts.map((p) => cen.reduce((bi, c, i) => (d2(p, c) < d2(p, cen[bi]) ? i : bi), 0));
    cen.forEach((_, i) => { const m = pts.filter((_, j) => as[j] === i); if (m.length) cen[i] = [0, 1, 2].map((q) => m.reduce((a, p) => a + p[q], 0) / m.length); });
  }
  return cen.map((c, i) => ({ hue: lch(c)[2], share: as.filter((x) => x === i).length / pts.length })).filter((c) => c.share > 0.02).sort((a, b) => b.share - a.share);
}

const dist = (a, b) => { const d = Math.abs(a - b) % 360; return Math.min(d, 360 - d); };
const signed = (a, b) => ((a - b + 540) % 360) - 180;
// Push hues apart pairwise until all are `sep` apart; the fixed hue (the site accent) moves the other one twice as far.
function relax(h0, fixed, sep) {
  const h = [...h0];
  for (let it = 0; it < 4000; it++) {
    let moved = false;
    const all = [...h, fixed];
    for (let i = 0; i < all.length; i++) for (let j = i + 1; j < all.length; j++) {
      const d = dist(all[i], all[j]); if (d >= sep - 1e-6) continue;
      const push = (sep - d) / 2 + 0.01, dir = Math.sign(signed(all[i], all[j])) || 1;
      if (i < h.length) h[i] = (h[i] + dir * push * (j < h.length ? 1 : 2) + 360) % 360;
      if (j < h.length) h[j] = (h[j] - dir * push * (i < h.length ? 1 : 2) + 360) % 360;
      all.splice(0, h.length, ...h); moved = true;
    }
    if (!moved) break;
  }
  return h;
}

// logos: { key: file }. Returns { key: "#rrggbb" }.
export async function deriveColours(logos, accent, { separation, lightness, chroma }, sharp) {
  const keys = Object.keys(logos), options = [];
  for (const k of keys) {
    const { data } = await sharp(logos[k], { density: 300 }).resize(160, 160, { fit: "contain", background: { r: 0, g: 0, b: 0, alpha: 0 } })
      .ensureAlpha().raw().toBuffer({ resolveWithObject: true });
    const labs = [];
    // Semi-transparent pixels count too (Argo CD's translucent teal circle).
    for (let i = 0; i < data.length; i += 4) if (data[i + 3] > 40) { const l = rgb2lab([data[i], data[i + 1], data[i + 2]]); if (lch(l)[1] >= 0.05) labs.push(l); }
    options.push(kmeans(labs, 4).filter((c) => c.share >= 0.1).map((c) => c.hue));
  }
  const fixed = lch(rgb2lab(fromHex(accent)))[2];
  let best = null;
  (function walk(i, pick) {
    if (i === keys.length) {
      const h = relax(pick, fixed, separation);
      const cost = h.reduce((a, x, q) => a + dist(x, pick[q]), 0) + pick.reduce((a, x, q) => a + (x === options[q][0] ? 0 : 15), 0);
      if (!best || cost < best.cost) best = { cost, h };
      return;
    }
    for (const o of options[i]) walk(i + 1, [...pick, o]);
  })(0, []);
  // Whole degrees, so a sub-pixel difference in rasterisation can't change the result.
  return Object.fromEntries(keys.map((k, i) => [k, hex(oklch(lightness, chroma, Math.round(best.h[i])))]));
}

