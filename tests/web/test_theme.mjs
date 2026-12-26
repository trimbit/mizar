import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import test from 'node:test';
import { fileURLToPath } from 'node:url';
import vm from 'node:vm';

import { applyTheme } from '../../src_assets/common/assets/web/theme.js';

const WEB = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../../src_assets/common/assets/web');
const read = (file) => fs.readFileSync(path.join(WEB, file), 'utf8');

const appCss = read('admin/styles/app.css');
const indexHtml = read('index.html');

/** Declarations of the first rule whose selector list contains `selector`. */
function rule(css, selector) {
  for (const [, selectors, body] of css.replace(/\/\*[\s\S]*?\*\//g, '').matchAll(/([^{}]+)\{([^{}]*)\}/g)) {
    if (!selectors.split(',').some((s) => s.trim() === selector)) continue;
    return Object.fromEntries(
      body.split(';').filter((d) => d.includes(':')).map((d) => [d.slice(0, d.indexOf(':')).trim(), d.slice(d.indexOf(':') + 1).trim()])
    );
  }
  assert.fail(`no rule for ${selector}`);
}

const tokensCss = read('admin/styles/tokens.css');
const light = rule(tokensCss, '[data-theme="light"]');
const THEMES = { light, dark: { ...light, ...rule(tokensCss, '[data-theme="dark"]') } };
const SURFACES = ['--mz-bg', '--mz-sidebar', '--mz-surface', '--mz-surface-subtle', '--mz-surface-hover'];

function color(value, tokens) {
  const name = value.match(/^var\((--[\w-]+)\)$/)?.[1];
  if (name) return color(tokens[name], tokens);
  const hex = value.match(/^#([\da-f]{6})$/i)?.[1];
  if (hex) return [0, 2, 4].map((i) => parseInt(hex.slice(i, i + 2), 16)).concat(1);
  const rgba = value.match(/^rgba?\(([^)]+)\)$/)?.[1].split(',').map(Number);
  assert.ok(rgba, `cannot read color ${value}`);
  return rgba.length === 4 ? rgba : [...rgba, 1];
}
const over = ([r, g, b, a], base) => [r, g, b].map((v, i) => v * a + base[i] * (1 - a)).concat(1);
function luminance(rgb) {
  const [r, g, b] = rgb.map((v) => (v / 255 <= 0.03928 ? v / 255 / 12.92 : ((v / 255 + 0.055) / 1.055) ** 2.4));
  return 0.2126 * r + 0.7152 * g + 0.0722 * b;
}
function assertReadable(label, text, background) {
  const [hi, lo] = [luminance(text), luminance(background)].sort((a, b) => b - a);
  const ratio = (hi + 0.05) / (lo + 0.05);
  assert.ok(ratio >= 4.5, `${label}: ${ratio.toFixed(2)}:1`);
}

test('the contrast check notices the color that used to fail', () => {
  assert.throws(() => assertReadable('old', color('#d97706', {}), color('#ffffff', {})), /old: 3\.\d+:1/);
});

for (const [theme, tokens] of Object.entries(THEMES)) {
  test(`${theme}: status text is readable on every surface and in pills and alerts`, () => {
    for (const surface of SURFACES) {
      const base = color(tokens[surface], tokens);
      for (const text of ['--mz-text', '--mz-text-secondary', '--mz-text-muted', '--mz-ok-text', '--mz-warn-text', '--mz-danger-text', '--mz-info-text']) {
        assertReadable(`${text} on ${surface}`, color(tokens[text], tokens), base);
      }
      for (const selector of ['.mz-pill.ok', '.mz-pill.warn', '.mz-pill.danger', '.mz-pill.info', '.mz-alert.ok', '.mz-alert.warn', '.mz-alert.danger', '.mz-btn-danger']) {
        const styles = rule(appCss, selector);
        assertReadable(`${selector} on ${surface}`, color(styles.color, tokens), over(color(styles.background, tokens), base));
      }
    }
  });

  test(`${theme}: buttons stay readable, also while hovered`, () => {
    for (const [selector, hover] of [['.mz-btn-danger:hover:not(:disabled)', undefined], ['.mz-btn-primary', '.mz-btn-primary:hover:not(:disabled)']]) {
      const styles = rule(appCss, selector);
      assertReadable(selector, color(styles.color, tokens), color(styles.background, tokens));
      if (hover) assertReadable(hover, color(styles.color, tokens), color(rule(appCss, hover).background, tokens));
    }
  });

  test(`${theme}: native controls follow the theme`, () => {
    assert.equal(rule(tokensCss, `[data-theme="${theme}"]`)['color-scheme'], theme);
  });
}

test('log lines and their numbers are readable, also on errors and search hits', () => {
  const viewer = rule(appCss, '.mz-log-viewer');
  const base = color(viewer.background, {});
  const number = color(rule(appCss, '.mz-log-ln').color, {});
  for (const selector of ['.mz-log-line.ERROR', '.mz-log-line.WARN', '.mz-log-line.DEBUG', '.mz-log-viewer']) {
    const styles = rule(appCss, selector);
    const text = color(styles.color, {});
    const own = styles.background ? over(color(styles.background, {}), base) : base;
    const hit = over(color(rule(appCss, '.mz-log-line.active-hit').background, {}), base);
    for (const [state, background] of [['plain', own], ['hit', hit]]) {
      assertReadable(`${selector} ${state}`, text, background);
      assertReadable(`line number in ${selector} ${state}`, number, background);
    }
  }
});

function createPage(saved, systemDark) {
  const metaTag = indexHtml.match(/<meta name="theme-color"[^>]*>/)[0];
  const meta = {
    dataset: { light: metaTag.match(/data-light="([^"]+)"/)[1], dark: metaTag.match(/data-dark="([^"]+)"/)[1] },
    content: '',
    setAttribute(name, value) { this[name] = value; },
  };
  const page = {
    document: { documentElement: { dataset: {} }, querySelector: () => meta },
    localStorage: { getItem: () => { if (saved instanceof Error) throw saved; return saved; } },
    matchMedia: () => ({ matches: systemDark, addEventListener() {} }),
  };
  return { page, meta, state: () => [page.document.documentElement.dataset.theme, page.document.documentElement.dataset.bsTheme, meta.content] };
}

test('the first paint already has the theme that the app applies later', (t) => {
  const script = read('public/assets/first-paint.js');
  const tag = indexHtml.indexOf('<script src="/assets/first-paint.js"></script>');
  assert.ok(tag > 0 && tag < indexHtml.indexOf('</head>'), 'runs before anything is painted');
  const expected = { light: THEMES.light['--mz-bg'], dark: THEMES.dark['--mz-bg'] };

  t.after(() => { delete globalThis.document; delete globalThis.window; });
  for (const saved of [null, '', 'auto', 'light', 'dark', 'ember', 'midnight', 'moonlight', 'nord', 'slate', 'sunshine', new Error('blocked')]) {
    for (const systemDark of [true, false]) {
      const first = createPage(saved, systemDark);
      vm.runInNewContext(script, first.page);

      const later = createPage(saved, systemDark);
      globalThis.document = later.page.document;
      globalThis.window = later.page;
      const resolved = applyTheme(saved instanceof Error ? 'auto' : saved);

      const label = `saved ${saved}, system ${systemDark ? 'dark' : 'light'}`;
      assert.deepEqual(first.state(), later.state(), label);
      assert.deepEqual(first.state(), [resolved, resolved, expected[resolved]], label);
    }
  }
});

test('the console uses the shared type scale and three weights', () => {
  const offenders = [];
  const files = fs.readdirSync(path.join(WEB, 'admin'), { recursive: true }).filter((name) => /\.(vue|css)$/.test(name));
  assert.ok(files.length > 20);
  for (const file of files) {
    for (const line of read(`admin/${file}`).split('\n')) {
      // The letter that stands in for a missing app cover is a picture, not text.
      const sizes = line.includes('mz-app-poster') ? [] : [...line.matchAll(/font-size:\s*([^;"}]+)/g)];
      for (const [decl, value] of sizes) {
        if (!/^(var\(--mz-font-[a-z]+\)|inherit)$/.test(value.trim())) offenders.push(`${file}: ${decl}`);
      }
      for (const [decl, value] of line.matchAll(/font-weight:\s*([^;"}]+)/g)) {
        if (!/^(400|500|600|inherit)$/.test(value.trim())) offenders.push(`${file}: ${decl}`);
      }
    }
  }
  assert.deepEqual(offenders, []);
});

test('the console and the player share one type scale', () => {
  const player = rule(read('play/play_ui.css'), ':root');
  for (const name of ['display', 'title', 'body', 'note']) {
    assert.equal(light[`--mz-font-${name}`], player[`--play-font-${name}`], name);
  }
});
