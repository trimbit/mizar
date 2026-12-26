// SVG fragments shared by every asset. All of them live in a 100 × 100 box.
import { SADDLE, isophote, placement } from './isophote.mjs';
import { color } from './palette.mjs';

/** Apple's continuous-corner rounded rectangle, radius 22.5 %. */
export const SQUIRCLE =
  'M100 50V65.605C100 75.509 100 80.461 98.315 85.791C96.196 91.612 91.612 96.196 85.791 98.315C80.461 100 75.509 100 65.605 100H34.395C24.491 100 19.539 100 14.209 98.315C8.389 96.196 3.804 91.612 1.686 85.791C0 80.461 0 75.509 0 65.605V34.395C0 24.491 0 19.539 1.686 14.209C3.804 8.389 8.389 3.804 14.209 1.686C19.539 0 24.491 0 34.395 0H65.605C75.509 0 80.461 0 85.791 1.686C91.612 3.804 96.196 8.389 98.315 14.209C100 19.539 100 24.491 100 34.395Z';

const level = (magnitude) => 10 ** (0.4 * magnitude);

// The stars sit where the rendered dial has them (see dial.py).
const place = placement({ x: 35.75, y: 63.25, length: 41, angle: 45 });

/** Contours at even spacing, like the grooves of the dial. */
const grooves = (from, step, count, width, stroke) => Array.from({ length: count }, (_, i) =>
  `<path d="${isophote((from + step * i) ** -2 / SADDLE, place, { steps: 14 })}" fill="none" stroke="${stroke}" stroke-width="${width}"/>`).join('');

const stars = (radius, ratio, fill) => [[place(0, 0), radius], [place(1, 0), radius * ratio]]
  .map(([[x, y], r]) => `<circle cx="${x.toFixed(2)}" cy="${y.toFixed(2)}" r="${r.toFixed(2)}" fill="${fill}"/>`).join('');

/** Vector dial, for print and for places a render cannot go. */
export function symbol(id = 'mizar') {
  return `<defs><clipPath id="${id}-case"><path d="${SQUIRCLE}"/></clipPath>`
    + `<linearGradient id="${id}-sheen" gradientUnits="userSpaceOnUse" x1="8" y1="92" x2="92" y2="8"><stop offset="0" stop-color="#fff" stop-opacity=".06"/><stop offset=".5" stop-color="#CDD6E8" stop-opacity=".62"/><stop offset="1" stop-color="#fff" stop-opacity=".06"/></linearGradient></defs>`
    + `<g clip-path="url(#${id}-case)"><path fill="${color.black}" d="M0 0H100V100H0Z"/>${grooves(0.1, 0.0245, 24, 0.62, `url(#${id}-sheen)`)}</g><path d="${SQUIRCLE}" fill="none" stroke="#fff" stroke-opacity=".16" stroke-width="1.2" clip-path="url(#${id}-case)"/>${stars(7.4, 0.456, color.lume)}`;
}

/** Below 40 px only the two stars remain. */
export const symbolSmall = () => `<path fill="${color.black}" d="${SQUIRCLE}"/>${stars(12, 0.53, color.lume)}`;

/** One colour on any ground. */
export const mono = (fill) => grooves(0.135, 0.05, 5, 1.2, fill) + stars(8, 0.5, fill);

/** Menu bar glyphs in an 18 × 18 box. The topology of the light is the status. */
export function glyphs() {
  const joined = placement({ x: 6.95, y: 11.05, length: 8.75, angle: 45 });
  const apart = placement({ x: 6.65, y: 11.35, length: 9.7, angle: 45 });
  const disc = (cx, cy, r) => {
    const k = 0.55228 * r;
    return `M${cx + r} ${cy}C${cx + r} ${cy + k} ${cx + k} ${cy + r} ${cx} ${cy + r}C${cx - k} ${cy + r} ${cx - r} ${cy + k} ${cx - r} ${cy}C${cx - r} ${cy - k} ${cx - k} ${cy - r} ${cx} ${cy - r}C${cx + k} ${cy - r} ${cx + r} ${cy - k} ${cx + r} ${cy}Z`.replace(/\d+\.\d{4,}/g, (n) => Number(n).toFixed(3));
  };
  const [mx, my] = apart(0, 0);
  const [ax, ay] = apart(1, 0);
  const R = 5.35;
  const r = 2.45;
  const ring = (x, y, radius, w) => disc(x, y, radius) + disc(x, y, radius - w);
  const bar = (x, y, w, h) => `M${x} ${y}H${x + w}V${y + h}H${x}Z`;
  return {
    // Both stars dark.
    stopped: ring(mx, my, R, 1.35) + ring(ax, ay, r, 1.15),
    // Mizar is warming up.
    starting: ring(mx, my, R, 1.35) + disc(mx, my, 1.9) + ring(ax, ay, r, 1.15),
    // Mizar is lit and waits for a companion.
    ready: disc(mx, my, R) + ring(ax, ay, r, 1.15),
    // A new companion asks to join.
    pairing: disc(mx, my, R) + `M${ax - 0.75} ${ay - 2.6}h1.5v1.85h1.85v1.5h-1.85v1.85h-1.5v-1.85h-1.85v-1.5h1.85Z`,
    // One light around both.
    streaming: isophote(level(-0.66), joined) + isophote(level(-0.2), joined) + disc(...joined(0, 0), 2.65) + disc(...joined(1, 0), 1.2),
    // Something needs attention.
    attention: disc(mx, my, R) + bar(mx - 0.75, my - 3.1, 1.5, 3.7) + disc(mx, my + 2.35, 0.92) + ring(ax, ay, r, 1.15),
  };
}

export const svg = (body, { box = '0 0 100 100', label = 'Mizar', extra = '' } = {}) =>
  `<svg xmlns="http://www.w3.org/2000/svg" viewBox="${box}" role="img" aria-label="${label}"${extra}>${body}</svg>\n`;
