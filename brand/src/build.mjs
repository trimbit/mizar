// Regenerates every derived asset of the Mizar identity from the vector sources
// here and the Blender renders in brand/icon/master.
//
//   node brand/src/build.mjs
//
// Needs rsvg-convert (brew install librsvg) plus sips and iconutil (macOS).
// Outputs are committed, so neither the app build nor CI runs this script.
import { execFileSync } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { SQUIRCLE, glyphs, mono, svg, symbol, symbolSmall } from './marks.mjs';
import { color } from './palette.mjs';
import { WORDMARK, WORDMARK_SMALL, WORD_BOX } from './wordmark.mjs';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..');
const brand = path.join(root, 'brand');
const images = path.join(root, 'src_assets/common/assets/web/public/images');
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
const resize = (source, size, file) => {
  fs.mkdirSync(path.dirname(file), { recursive: true });
  execFileSync('sips', ['-z', String(size), String(size), source, '--out', file], { stdio: 'ignore' });
  return file;
};

// ---- Logo -----------------------------------------------------------------
const wordmark = (word, ink) => svg(`<path fill="${ink}" d="${word.d}"/>`, { box: `0 ${WORD_BOX.top} ${word.width} ${WORD_BOX.height}` });
const lockup = (mark, ink) => {
  const scale = 0.44;
  const x = 100 + 30;
  const y = 50 - (WORD_BOX.top + 73) * scale;
  return svg(`${mark}<path transform="translate(${x} ${y.toFixed(2)}) scale(${scale})" fill="${ink}" d="${WORDMARK.d}"/>`, { box: `0 0 ${(x + WORDMARK.width * scale).toFixed(1)} 100` });
};
const logo = {
  'mizar-wordmark': wordmark(WORDMARK, color.black),
  'mizar-wordmark-light': wordmark(WORDMARK, color.lume),
  'mizar-wordmark-small': wordmark(WORDMARK_SMALL, color.black),
  'mizar-wordmark-small-light': wordmark(WORDMARK_SMALL, color.lume),
  'mizar-symbol': svg(symbol()),
  'mizar-symbol-small': svg(symbolSmall()),
  'mizar-symbol-mono': svg(mono(color.black)),
  'mizar-symbol-mono-light': svg(mono(color.lume)),
  'mizar-lockup': lockup(symbol(), color.black),
  'mizar-lockup-light': lockup(symbol(), color.lume),
};
fs.rmSync(path.join(brand, 'logo'), { recursive: true, force: true });
for (const [name, source] of Object.entries(logo)) write(path.join(brand, 'logo', `${name}.svg`), source);

// ---- App icon ---------------------------------------------------------------
// The renders use Apple's canvas: an 824 body on 1024. The soft shadow is added here.
const master = (name) => path.join(brand, 'icon/master', `${name}.png`);
for (const name of ['icon', 'small']) fs.copyFileSync(master(name), path.join(tmp, `${name}.png`));
const inset = 100 * (1024 / 824 - 1) / 2;
const canvas = 100 + 2 * inset;
const drop = `<defs><filter id="drop" x="-20%" y="-20%" width="140%" height="140%"><feGaussianBlur stdDeviation="1.5"/></filter></defs><path d="${SQUIRCLE}" fill="#000" opacity=".36" filter="url(#drop)" transform="translate(0 1.3)"/>`;
const render = (name) => `<image href="${name}.png" x="${-inset}" y="${-inset}" width="${canvas}" height="${canvas}"/>`;
const onCanvas = (name) => svg(drop + render(name), { box: `${-inset} ${-inset} ${canvas} ${canvas}` });
const appIcon = png(onCanvas('icon'), 1024, path.join(brand, 'icon/app-icon-1024.png'));
const appIconSmall = png(onCanvas('small'), 512, path.join(tmp, 'canvas-small.png'));

// macOS 26 draws a grey plate behind any legacy icon that carries bitmaps of 32 px
// or less, so the smallest entry is 64 px and the system scales down from there.
const iconset = path.join(tmp, 'Mizar.iconset');
for (const points of [32, 128, 256, 512]) {
  for (const scale of [1, 2]) {
    const pixels = points * scale;
    if (pixels <= 32) continue;
    resize(pixels <= 64 ? appIconSmall : appIcon, pixels, path.join(iconset, `icon_${points}x${points}${scale === 2 ? '@2x' : ''}.png`));
  }
}
execFileSync('iconutil', ['-c', 'icns', iconset, '-o', path.join(native, 'Resources/Mizar.icns')]);

// ---- Web and PWA ------------------------------------------------------------
write(path.join(images, 'mizar-icon.svg'), logo['mizar-symbol-small']);
write(path.join(images, 'mizar-logo.svg'), logo['mizar-lockup']);
const body = png(svg(render('icon')), 824, path.join(tmp, 'body.png'));
const bodySmall = png(svg(render('small')), 412, path.join(tmp, 'body-small.png'));
resize(body, 512, path.join(images, 'mizar-icon-512.png'));
resize(body, 192, path.join(images, 'mizar-icon-192.png'));
resize(bodySmall, 168, path.join(images, 'mizar-mark.png')); // MizarLogo.vue: the large-star cut, up to 56 px at 3x
resize(bodySmall, 64, path.join(images, 'mizar-icon-64.png'));
// Full bleed: iOS and Android cut their own shape.
resize(master('square'), 180, path.join(images, 'mizar-apple-touch.png'));
resize(master('maskable'), 512, path.join(images, 'mizar-icon-maskable-512.png'));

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

// ---- README header and social card -------------------------------------------
const scene = path.join(brand, 'visual/hero.jpg'); // 2560 × 1280, rendered by dial.py
fs.copyFileSync(scene, path.join(tmp, 'hero.jpg'));
const card = (name, height, top) => {
  const width = 700;
  const scale = width / WORDMARK.width;
  const y = height / 2 - (WORD_BOX.top + 73) * scale;
  fs.writeFileSync(path.join(tmp, 'card.svg'), svg(`<image href="hero.jpg" y="${-top}" width="2560" height="1280"/><path transform="translate(210 ${y.toFixed(1)}) scale(${scale.toFixed(4)})" fill="${color.lume}" d="${WORDMARK.d}"/>`, { box: `0 0 2560 ${height}` }));
  const raster = path.join(tmp, 'card.png');
  execFileSync('rsvg-convert', ['-w', '2560', path.join(tmp, 'card.svg'), '-o', raster]);
  execFileSync('sips', ['-s', 'format', 'jpeg', '-s', 'formatOptions', '88', ...(name === 'social' ? ['-z', '640', '1280'] : []), raster, '--out', path.join(brand, 'visual', `${name}.jpg`)], { stdio: 'ignore' });
};
card('banner', 960, 250);
card('social', 1280, 0);

const banner = '// Generated by brand/src/build.mjs. Do not edit.\n';

// ---- Menu bar status glyphs -------------------------------------------------
const status = glyphs();
for (const [name, d] of Object.entries(status)) {
  write(path.join(brand, 'status', `${name}.svg`), svg(`<path fill="${color.black}" fill-rule="evenodd" d="${d}"/>`, { box: '0 0 18 18', label: `Mizar ${name}` }));
}

// The optional core tray (disabled inside Mizar.app) loads plain PNG files.
for (const [name, d] of [['mizar-tray', status.ready], ['mizar-tray-streaming', status.streaming]]) {
  png(svg(`<path fill="${color.steel}" fill-rule="evenodd" d="${d}"/>`, { box: '0 0 18 18' }), 36, path.join(images, `${name}.png`));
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
