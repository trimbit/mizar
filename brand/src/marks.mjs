// SVG fragments shared by every asset. All of them live in a 100 × 100 box.
import { isophote, placement } from './isophote.mjs';
import { bands, bandsLight, color } from './palette.mjs';

/** Apple's continuous-corner rounded rectangle, radius 22.5 %. */
export const SQUIRCLE =
  'M100 50V65.605C100 75.509 100 80.461 98.315 85.791C96.196 91.612 91.612 96.196 85.791 98.315C80.461 100 75.509 100 65.605 100H34.395C24.491 100 19.539 100 14.209 98.315C8.389 96.196 3.804 91.612 1.686 85.791C0 80.461 0 75.509 0 65.605V34.395C0 24.491 0 19.539 1.686 14.209C3.804 8.389 8.389 3.804 14.209 1.686C19.539 0 24.491 0 34.395 0H65.605C75.509 0 80.461 0 85.791 1.686C91.612 3.804 96.196 8.389 98.315 14.209C100 19.539 100 24.491 100 34.395Z';

/**
 * Two optical sizes. `core` is the brightness of the stellar disc relative to
 * the saddle and `step` the distance between bands, both in magnitudes.
 */
export const REGULAR = { x: 37, y: 61.5, length: 49, angle: 45, core: 1.15, step: 0.7, fills: bands };
export const SMALL = { x: 35.5, y: 64.5, length: 52, angle: 45, core: 0.72, step: 0.92, fills: [color.indigo, color.delta, color.gamma, color.azure, color.starlight] };

export const level = (magnitude) => 10 ** (0.4 * magnitude);

/** Band outlines from the outside in: [{ fill, d }], excluding the ground. */
export function layers(spec) {
  const place = placement(spec);
  const count = spec.fills.length - 1;
  return Array.from({ length: count }, (_, i) => ({
    fill: spec.fills[i + 1],
    d: isophote(level(spec.core - spec.step * (count - 1 - i)), place),
  }));
}

/** The flat symbol, cropped by whatever clip the caller applies. */
export function field(spec) {
  return `<path fill="${spec.fills[0]}" d="M0 0H100V100H0Z"/>${layers(spec).map((l) => `<path fill="${l.fill}" d="${l.d}"/>`).join('')}`;
}

export function symbol({ spec = REGULAR, id = 'mizar-screen' } = {}) {
  return `<clipPath id="${id}"><path d="${SQUIRCLE}"/></clipPath><g clip-path="url(#${id})">${field(spec)}</g>`;
}

export const LIGHT = { ...REGULAR, fills: bandsLight };
/** On night the outer band is lifted so the screen keeps its corners. */
export const ON_NIGHT = { ...REGULAR, fills: ['#2415A6', '#2A14C8', ...bands.slice(3)] };

/** One-colour symbol: a screen, one contour around both stars, two stars. */
export function mono(fill = 'currentColor') {
  const place = placement({ x: 38, y: 61, length: 41, angle: 45 });
  const cut = [-1.0, -0.45, 0.95].map((m) => isophote(level(m), place)).join('');
  return `<path fill="${fill}" fill-rule="evenodd" d="${SQUIRCLE}${cut}"/>`;
}

/** The app icon: the same bands stacked as lit layers. */
export function relief(spec = REGULAR) {
  const stack = layers(spec);
  const last = stack.length - 1;
  const body = stack.map(({ fill, d }, i) => {
    const core = i === last;
    return `<path d="${d}" fill="#03011A" opacity="${core ? 0.34 : 0.46}" filter="url(#fall)" transform="translate(0 ${core ? 0.9 : 1.3})"/>`
      + `<path d="${d}" fill="${fill}"/>`
      + (core ? `<path d="${d}" fill="url(#core)"/>` : `<path d="${d}" fill="url(#lit)"/><path d="${d}" fill="none" stroke="url(#edge)" stroke-width=".42"/>`);
  }).join('');
  return `<defs><filter id="fall" x="-20%" y="-20%" width="140%" height="140%"><feGaussianBlur stdDeviation="1.7"/></filter>`
    + `<linearGradient id="lit" gradientUnits="userSpaceOnUse" x1="50" y1="0" x2="50" y2="100"><stop offset="0" stop-color="#9FA6FF" stop-opacity=".2"/><stop offset=".55" stop-color="#9FA6FF" stop-opacity="0"/><stop offset="1" stop-color="#0A0060" stop-opacity=".26"/></linearGradient>`
    + `<linearGradient id="edge" gradientUnits="userSpaceOnUse" x1="30" y1="0" x2="60" y2="100"><stop offset="0" stop-color="#fff" stop-opacity=".62"/><stop offset=".6" stop-color="#fff" stop-opacity=".12"/><stop offset="1" stop-color="#fff" stop-opacity=".04"/></linearGradient>`
    + `<linearGradient id="core" x1="0" y1="0" x2="0" y2="1"><stop offset=".45" stop-color="#fff" stop-opacity="0"/><stop offset="1" stop-color="#A9DFFF" stop-opacity=".55"/></linearGradient>`
    + `<linearGradient id="rim" gradientUnits="userSpaceOnUse" x1="0" y1="0" x2="0" y2="100"><stop offset="0" stop-color="#fff" stop-opacity=".42"/><stop offset=".3" stop-color="#fff" stop-opacity=".08"/><stop offset="1" stop-color="#fff" stop-opacity=".16"/></linearGradient>`
    + `<linearGradient id="sky" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="#1B1466"/><stop offset="1" stop-color="${color.night}"/></linearGradient></defs>`
    + `<path fill="url(#sky)" d="M0 0H100V100H0Z"/>${body}`;
}

/** Menu bar glyphs in an 18 × 18 box. The topology of the light is the status. */
export function glyphs() {
  const place = placement({ x: 6.95, y: 11.05, length: 8.75, angle: 45 });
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
    streaming: isophote(level(-0.66), place) + isophote(level(-0.2), place) + disc(...place(0, 0), 2.65) + disc(...place(1, 0), 1.2),
    // Something needs attention.
    attention: disc(mx, my, R) + bar(mx - 0.75, my - 3.1, 1.5, 3.7) + disc(mx, my + 2.35, 0.92) + ring(ax, ay, r, 1.15),
  };
}

export const svg = (body, { box = '0 0 100 100', label = 'Mizar', extra = '' } = {}) =>
  `<svg xmlns="http://www.w3.org/2000/svg" viewBox="${box}" role="img" aria-label="${label}"${extra}>${body}</svg>\n`;
