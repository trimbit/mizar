// Isophotes (contours of equal light) of the Mizar–Alcor pair.
//
// Every Mizar shape comes from one physical statement: two point sources whose
// brightness ratio is the real one, each falling off with the square of
// distance. A contour below the saddle level surrounds both stars; a contour
// above it splits into two. Nothing here is drawn by eye.

export const MAG_MIZAR = 2.04; // combined apparent magnitude of Mizar
export const MAG_ALCOR = 3.99; // apparent magnitude of Alcor
export const FLUX = 10 ** (0.4 * (MAG_ALCOR - MAG_MIZAR)); // ≈ 6.03 : 1

const ROOT = Math.cbrt(FLUX);
/** Distance from Mizar to the saddle point, in units of the separation. */
export const SADDLE_AT = ROOT / (1 + ROOT); // ≈ 0.645
/** Light level at the saddle point: the "one or two?" threshold. */
export const SADDLE = FLUX / SADDLE_AT ** 2 + 1 / (1 - SADDLE_AT) ** 2; // ≈ 22.4

/** Light level at (x, y), Mizar at the origin and Alcor at (1, 0). */
export function light(x, y, sep = 1) {
  return FLUX / Math.max(x * x + y * y, 1e-9) + 1 / Math.max((x - sep) ** 2 + y * y, 1e-9);
}

function gradient(x, y, sep) {
  const a = Math.max(x * x + y * y, 1e-9);
  const b = Math.max((x - sep) ** 2 + y * y, 1e-9);
  return [
    (-2 * FLUX * x) / (a * a) - (2 * (x - sep)) / (b * b),
    (-2 * FLUX * y) / (a * a) - (2 * y) / (b * b),
  ];
}

/** Trace one closed contour around `origin` as evenly swept points + tangents. */
function trace(level, originX, sep, steps) {
  const points = [];
  const far = 1.2 * (Math.sqrt((FLUX + 1) / level) + sep);
  for (let i = 0; i < steps; i += 1) {
    const angle = (i / steps) * 2 * Math.PI;
    const [cx, cy] = [Math.cos(angle), Math.sin(angle)];
    const at = (r) => light(originX + cx * r, cy * r, sep) - level;
    // Walk outwards from the origin until the light drops below the level.
    let lo = 0;
    let hi = far;
    const stride = far / 2400;
    for (let r = stride; r <= far; r += stride) {
      if (at(r) < 0) { hi = r; break; }
      lo = r;
    }
    for (let k = 0; k < 60; k += 1) {
      const mid = (lo + hi) / 2;
      if (at(mid) > 0) lo = mid; else hi = mid;
    }
    const x = originX + cx * hi;
    const y = cy * hi;
    const [gx, gy] = gradient(x, y, sep);
    const norm = Math.hypot(gx, gy);
    points.push({ x, y, tx: gy / norm, ty: -gx / norm });
  }
  return points;
}

/** All closed contours at `level`: one below the saddle, two above it. */
export function contours(level, { sep = 1, steps = 28 } = {}) {
  if (sep <= 1e-6) return [trace(level, 0, 0, steps)];
  const saddle = SADDLE / (sep * sep);
  if (level < saddle) return [trace(level, SADDLE_AT * sep, sep, steps)];
  return [trace(level, 0, sep, steps), trace(level, sep, sep, steps)];
}

const fmt = (n) => String(Math.round(n * 1000) / 1000).replace('-0', n < 0 && Math.abs(n) >= 0.0005 ? '-0' : '0');

/** Points + tangents → cubic Bézier path data, after mapping with `place`. */
export function toPath(points, place) {
  const mapped = points.map((p) => {
    const a = place(p.x, p.y);
    const b = place(p.x + p.tx * 1e-4, p.y + p.ty * 1e-4);
    const n = Math.hypot(b[0] - a[0], b[1] - a[1]);
    return { x: a[0], y: a[1], tx: (b[0] - a[0]) / n, ty: (b[1] - a[1]) / n };
  });
  const forward = (mapped[1].x - mapped[0].x) * mapped[0].tx + (mapped[1].y - mapped[0].y) * mapped[0].ty;
  const sign = forward >= 0 ? 1 : -1;
  let d = `M${fmt(mapped[0].x)} ${fmt(mapped[0].y)}`;
  for (let i = 0; i < mapped.length; i += 1) {
    const p = mapped[i];
    const q = mapped[(i + 1) % mapped.length];
    const chord = Math.hypot(q.x - p.x, q.y - p.y);
    const turn = Math.acos(Math.max(-1, Math.min(1, p.tx * q.tx + p.ty * q.ty)));
    const h = (sign * chord) / (3 * Math.cos(turn / 4) ** 2);
    d += `C${fmt(p.x + p.tx * h)} ${fmt(p.y + p.ty * h)} ${fmt(q.x - q.tx * h)} ${fmt(q.y - q.ty * h)} ${fmt(q.x)} ${fmt(q.y)}`;
  }
  return `${d}Z`;
}

/** Place the pair on a canvas: Mizar at (x, y), Alcor `length` away at `angle`° above the horizon. */
export function placement({ x, y, length, angle }) {
  const a = (-angle * Math.PI) / 180;
  const [c, s] = [Math.cos(a) * length, Math.sin(a) * length];
  return (u, v) => [x + u * c - v * s, y + u * s + v * c];
}

/** Path data for every contour at `level` (as a multiple of the saddle level). */
export function isophote(level, place, options) {
  return contours(level * SADDLE, options).map((c) => toPath(c, place)).join('');
}
