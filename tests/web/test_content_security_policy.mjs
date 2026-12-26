import assert from 'node:assert/strict';
import { readdirSync, readFileSync } from 'node:fs';
import test from 'node:test';

const web = new URL('../../src_assets/common/assets/web/', import.meta.url);

// The host sends "default-src 'self'; script-src 'self'", which blocks both of these without a visible error.
test('the page has no inline scripts', () => {
  const html = readFileSync(new URL('index.html', web), 'utf8');
  assert.deepEqual(html.match(/<script(?![^>]*\ssrc=)[^>]*>/g), null);
  assert.match(html, /<script src="\/assets\/first-paint\.js"><\/script>/);
  assert.match(readFileSync(new URL('public/assets/first-paint.js', web), 'utf8'), /dataset\.theme/);
});

test('no code fetches data: URLs', () => {
  for (const name of readdirSync(web, { recursive: true })) {
    if (!/\.(vue|ts|js)$/.test(name)) continue;
    assert.doesNotMatch(readFileSync(new URL(name, web), 'utf8'), /fetch\([^)]*data:/, name);
  }
});
