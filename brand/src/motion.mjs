// Logo motion: node motion.mjs <frames-dir> [width] [height]
// One star becomes two, then their light joins. 30 fps, 4 s, loops cleanly.
import { execFile } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';
import { promisify } from 'node:util';
import { isophote, placement } from './isophote.mjs';
import { ON_NIGHT, SQUIRCLE, level } from './marks.mjs';
import { color } from './palette.mjs';
import { WORDMARK } from './wordmark.mjs';

const run = promisify(execFile);
const [dir, width = '1280', height = '640'] = process.argv.slice(2);
fs.mkdirSync(dir, { recursive: true });
const FPS = 30;
const FRAMES = 4 * FPS;
// Final lockup on the 1280 × 640 stage.
const MARK = 2.6;
const WORD = 1.2;
const GAP = 68;
const TOTAL = 100 * MARK + GAP + WORDMARK.width * WORD;
const clamp = (v) => Math.min(1, Math.max(0, v));
const span = (t, from, to) => clamp((t - from) / (to - from));
const inOut = (t) => (t < 0.5 ? 4 * t ** 3 : 1 - (-2 * t + 2) ** 3 / 2);
const out = (t) => 1 - (1 - t) ** 4;
const mix = (a, b, t) => a + (b - a) * t;

function frame(t) {
  // Everything returns to the opening state during the last half second.
  const back = inOut(span(t, 3.5, 4));
  const part = inOut(span(t, 0.35, 1.5)) * (1 - back);
  const lock = inOut(span(t, 1.35, 2.05)) * (1 - back);
  const glow = 1 + 0.05 * Math.sin((t / 4) * Math.PI * 4);
  const spec = ON_NIGHT;
  const sep = Math.max(part, 0.02);
  // Levels are defined at full separation, so a closer pair simply merges.
  const place = placement({
    x: mix(50, spec.x, part), y: mix(50, spec.y, part), length: spec.length, angle: spec.angle,
  });
  const count = spec.fills.length - 1;
  const bands = Array.from({ length: count }, (_, i) => {
    const ripple = i === count - 1 ? 0 : 0.1 * Math.sin((t / 4) * Math.PI * 8 - i * 0.9);
    const lv = level(spec.core - spec.step * (count - 1 - i) + ripple) * glow;
    return `<path fill="${spec.fills[i + 1]}" d="${isophote(lv, place, { sep, steps: 40 })}"/>`;
  }).join('');
  const scale = mix(4.2, MARK, lock);
  const x = mix(640 - 50 * scale, 640 - TOTAL / 2, lock);
  const wordX = 640 - TOTAL / 2 + 100 * MARK + GAP;
  const reveal = out(span(t, 1.7, 2.4)) * (1 - back);
  return `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1280 640" width="${width}" height="${height}"><defs><clipPath id="c"><path d="${SQUIRCLE}"/></clipPath><clipPath id="w"><rect x="${wordX - 4}" y="0" width="${(WORDMARK.width * WORD + 8) * reveal}" height="640"/></clipPath></defs>`
    + `<rect width="1280" height="640" fill="${color.night}"/>`
    + `<g transform="translate(${x} ${320 - 50 * scale}) scale(${scale})"><g clip-path="url(#c)"><rect width="100" height="100" fill="${spec.fills[0]}"/>${bands}</g></g>`
    + `<g clip-path="url(#w)"><path transform="translate(${wordX - 26 * (1 - reveal)} ${320 - 71 * WORD}) scale(${WORD})" fill="#fff" opacity="${reveal}" d="${WORDMARK.d}"/></g></svg>`;
}

const jobs = Array.from({ length: FRAMES }, (_, i) => i);
const worker = async () => {
  for (let i = jobs.shift(); i !== undefined; i = jobs.shift()) {
    const base = path.join(dir, String(i).padStart(4, '0'));
    fs.writeFileSync(`${base}.svg`, frame(i / FPS));
    await run('rsvg-convert', [`${base}.svg`, '-o', `${base}.png`]);
    fs.rmSync(`${base}.svg`);
  }
};
await Promise.all(Array.from({ length: 6 }, worker));
