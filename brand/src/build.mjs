// Regenerates every vector and icon asset of the Mizar identity.
//
//   node brand/src/build.mjs
//
// Needs rsvg-convert (brew install librsvg) and iconutil (macOS). Outputs are
// committed, so neither the app build nor CI runs this script.
import { execFileSync } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { color } from './palette.mjs';
import { LIGHT, ON_NIGHT, REGULAR, SMALL, SQUIRCLE, glyphs, layers, mono, relief, svg, symbol } from './marks.mjs';
import { WORDMARK } from './wordmark.mjs';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..');
const brand = path.join(root, 'brand');
const web = path.join(root, 'src_assets/common/assets/web');
const images = path.join(web, 'public/images');
const native = path.join(root, 'macos/MizarApp');
const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'mizar-brand-'));

const write = (file, data) => {
  fs.mkdirSync(path.dirname(file), { recursive: true });
  fs.writeFileSync(file, data);
};
const png = (source, size, file) => {
  const input = path.join(tmp, 'in.svg');
  fs.writeFileSync(input, source);
  fs.mkdirSync(path.dirname(file), { recursive: true });
  execFileSync('rsvg-convert', ['-w', String(size), '-h', String(size), input, '-o', file]);
  return file;
};

// ---- Logo -----------------------------------------------------------------
const word = (x, y, scale, fill) => `<path transform="translate(${x} ${y}) scale(${scale})" fill="${fill}" d="${WORDMARK.d}"/>`;
const CAP = 66; // cap height of the wordmark next to a 100-unit symbol
const k = CAP / WORDMARK.height;
const wide = 100 + 26 + WORDMARK.width * k;
const lockup = (mark, ink) => svg(`${mark}${word(126, (100 - CAP) / 2, k, ink)}`, { box: `0 0 ${wide.toFixed(1)} 100` });
const sk = 100 / WORDMARK.width;
const stacked = (mark, ink) => svg(`${mark}${word(0, 118, sk, ink)}`, { box: `0 0 100 ${(118 + WORDMARK.height * sk + 0.4).toFixed(1)}` });
const wordmark = (ink) => svg(`<path fill="${ink}" d="${WORDMARK.d}"/>`, { box: `0 0 ${WORDMARK.width} ${WORDMARK.height + 1}` });

const logo = {
  'mizar-symbol': svg(symbol()),
  'mizar-symbol-on-night': svg(symbol({ spec: ON_NIGHT })),
  'mizar-symbol-light': svg(symbol({ spec: LIGHT })),
  'mizar-symbol-small': svg(symbol({ spec: SMALL })),
  'mizar-symbol-mono': svg(mono(color.night)),
  'mizar-symbol-mono-white': svg(mono('#FFFFFF')),
  'mizar-wordmark': wordmark(color.night),
  'mizar-wordmark-white': wordmark('#FFFFFF'),
  'mizar-lockup': lockup(symbol(), color.night),
  'mizar-lockup-on-night': lockup(symbol({ spec: ON_NIGHT }), '#FFFFFF'),
  'mizar-lockup-mono': lockup(mono(color.night), color.night),
  'mizar-stacked': stacked(symbol(), color.night),
  'mizar-stacked-on-night': stacked(symbol({ spec: ON_NIGHT }), '#FFFFFF'),
};
for (const [name, source] of Object.entries(logo)) write(path.join(brand, 'logo', `${name}.svg`), source);

// ---- App icon (macOS template: 824 body on a 1024 canvas) -------------------
const clipped = (body) => `<clipPath id="screen"><path d="${SQUIRCLE}"/></clipPath><g clip-path="url(#screen)">${body}</g>`;
const rim = `<path d="${SQUIRCLE}" fill="none" stroke="url(#rim)" stroke-width="1.1" clip-path="url(#screen)"/>`;
const drop = '<defs><filter id="drop" x="-20%" y="-20%" width="140%" height="140%"><feGaussianBlur stdDeviation="1.5"/></filter></defs>';
const body = 1024 / 824 * 100;
const inset = (body - 100) / 2;
const canvas = `${-inset} ${-inset} ${body} ${body}`;
const appIcon = svg(`${drop}<path d="${SQUIRCLE}" fill="#02010F" opacity=".38" filter="url(#drop)" transform="translate(0 1.3)"/>${clipped(relief())}${rim}`, { box: canvas });
write(path.join(brand, 'icon/app-icon.svg'), appIcon);
png(appIcon, 1024, path.join(brand, 'icon/app-icon-1024.png'));

// macOS 26 draws a grey plate behind any legacy icon that carries bitmaps of 32 px
// or less, so the smallest entry is 64 px and the system scales down from there.
const iconset = path.join(tmp, 'Mizar.iconset');
for (const points of [32, 128, 256, 512]) {
  for (const scale of [1, 2]) {
    if (points * scale <= 32) continue;
    png(appIcon, points * scale, path.join(iconset, `icon_${points}x${points}${scale === 2 ? '@2x' : ''}.png`));
  }
}
execFileSync('iconutil', ['-c', 'icns', iconset, '-o', path.join(native, 'Resources/Mizar.icns')]);

// ---- Web and PWA ------------------------------------------------------------
write(path.join(images, 'mizar-icon.svg'), logo['mizar-symbol-small']);
write(path.join(images, 'mizar-logo.svg'), logo['mizar-lockup']);
const rounded = svg(`${clipped(relief())}${rim}`);
png(rounded, 512, path.join(images, 'mizar-icon-512.png'));
png(rounded, 192, path.join(images, 'mizar-icon-192.png'));
png(logo['mizar-symbol'], 64, path.join(images, 'mizar-icon-64.png'));
// Full bleed: iOS and Android cut their own shape. Maskable art keeps both
// stars inside the central 80 % safe circle.
png(svg(relief()), 180, path.join(images, 'mizar-apple-touch.png'));
png(svg(relief({ ...REGULAR, x: 39, y: 58, length: 38 })), 512, path.join(images, 'mizar-icon-maskable-512.png'));

const icoSizes = [16, 32, 48];
const icoParts = icoSizes.map((size) => fs.readFileSync(png(logo['mizar-symbol-small'], size, path.join(tmp, `${size}.png`))));
const head = Buffer.alloc(6 + 16 * icoSizes.length);
head.writeUInt16LE(1, 2);
head.writeUInt16LE(icoSizes.length, 4);
let offset = head.length;
icoParts.forEach((data, i) => {
  const at = 6 + 16 * i;
  head[at] = icoSizes[i];
  head[at + 1] = icoSizes[i];
  head.writeUInt16LE(1, at + 4);
  head.writeUInt16LE(32, at + 6);
  head.writeUInt32LE(data.length, at + 8);
  head.writeUInt32LE(offset, at + 12);
  offset += data.length;
});
write(path.join(images, 'mizar.ico'), Buffer.concat([head, ...icoParts]));

const banner = '// Generated by brand/src/build.mjs. Do not edit.\n';
const ts = (name, spec) => `export const ${name} = ${JSON.stringify({ ground: spec.fills[0], bands: layers(spec) }, null, 2)};\n`;
write(path.join(web, 'admin/lib/mizarMark.ts'), `${banner}export const SCREEN = '${SQUIRCLE}';\n${ts('MARK_REGULAR', REGULAR)}${ts('MARK_SMALL', SMALL)}`);

// ---- Menu bar status glyphs -------------------------------------------------
const status = glyphs();
for (const [name, d] of Object.entries(status)) {
  write(path.join(brand, 'status', `${name}.svg`), svg(`<path fill="${color.night}" fill-rule="evenodd" d="${d}"/>`, { box: '0 0 18 18', label: `Mizar ${name}` }));
}

// The optional core tray (disabled inside Mizar.app) loads plain PNG files.
for (const [name, d] of [['mizar-tray', status.ready], ['mizar-tray-streaming', status.streaming]]) {
  png(svg(`<path fill="${color.gamma}" fill-rule="evenodd" d="${d}"/>`, { box: '0 0 18 18' }), 36, path.join(images, `${name}.png`));
}

/** SVG path data → absolute M/L/C/Z commands → SwiftUI's path description. */
function swiftPath(d) {
  const out = [];
  let [x, y, sx, sy] = [0, 0, 0, 0];
  const n = (v) => String(Math.round(v * 1000) / 1000);
  for (const [, op, args] of d.matchAll(/([MLHVCZhv])([^MLHVCZhv]*)/g)) {
    const v = (args.match(/-?\d*\.?\d+/g) ?? []).map(Number);
    if (op === 'M') { [x, y] = v; [sx, sy] = v; out.push(`${n(x)} ${n(y)} m`); }
    else if (op === 'Z') { [x, y] = [sx, sy]; out.push('h'); }
    else if (op === 'C') for (let i = 0; i < v.length; i += 6) { out.push(`${v.slice(i, i + 6).map(n).join(' ')} c`); [x, y] = v.slice(i + 4, i + 6); }
    else {
      if (op === 'L') [x, y] = v;
      if (op === 'H') [x] = v;
      if (op === 'V') [y] = v;
      if (op === 'h') x += v[0];
      if (op === 'v') y += v[0];
      out.push(`${n(x)} ${n(y)} l`);
    }
  }
  return out.join(' ');
}
write(path.join(native, 'Sources/Mizar/StatusGlyphPaths.swift'), `${banner}
/// Menu bar glyph outlines in an 18 × 18 box (y down, even-odd fill).
enum StatusGlyphPaths {
${Object.entries(status).map(([name, d]) => `    static let ${name} = "${swiftPath(d)}"`).join('\n')}
}
`);

// ---- Tokens -----------------------------------------------------------------
write(path.join(brand, 'tokens.css'), `/* Generated by brand/src/build.mjs. */\n:root {\n${Object.entries(color).map(([name, value]) => `  --mizar-${name}: ${value};`).join('\n')}\n}\n`);

fs.rmSync(tmp, { recursive: true });
console.log('brand assets written');
