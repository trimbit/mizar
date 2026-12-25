import assert from 'node:assert/strict';
import { test } from 'node:test';
import {
  DRAWER_POSITIONS_STORAGE_KEY,
  clampDrawerPosition,
  loadDrawerPosition,
  resolveDrawerSide,
  saveDrawerPosition,
} from '../../src_assets/common/assets/web/play/drawer_position.js';

function memoryStorage() {
  const map = new Map();
  return { getItem: (k) => map.get(k) ?? null, setItem: (k, v) => map.set(k, v) };
}

test('drawer positions are remembered per drawer, can be forgotten, and survive corrupt storage', () => {
  const storage = memoryStorage();
  saveDrawerPosition('settings', { x: 40.4, y: 90 }, storage);
  saveDrawerPosition('files', { x: 300, y: 20 }, storage);
  assert.deepEqual(loadDrawerPosition('settings', storage), { x: 40, y: 90 });
  saveDrawerPosition('settings', null, storage);
  assert.equal(loadDrawerPosition('settings', storage), null);
  assert.deepEqual(loadDrawerPosition('files', storage), { x: 300, y: 20 });

  for (const bad of ['{', '[]', 'null', '{"files":{"x":"1","y":null}}']) {
    storage.setItem(DRAWER_POSITIONS_STORAGE_KEY, bad);
    assert.equal(loadDrawerPosition('files', storage), null);
  }
});

test('drawers stay inside the viewport and default to the toolbar side', () => {
  const box = { width: 376, height: 600, viewportWidth: 1000, viewportHeight: 700 };
  assert.deepEqual(clampDrawerPosition({ x: 100, y: 50 }, box), { x: 100, y: 50 });
  assert.deepEqual(clampDrawerPosition({ x: 2000, y: 900 }, box), { x: 616, y: 92 });
  assert.deepEqual(clampDrawerPosition({ x: 100, y: 50 }, { ...box, viewportWidth: 300, viewportHeight: 300 }), { x: 8, y: 8 });

  assert.equal(resolveDrawerSide({ left: 10, width: 200 }, 1000), 'left');
  assert.equal(resolveDrawerSide({ left: 400, width: 200 }, 1000), 'right');
  assert.equal(resolveDrawerSide(null, 1000), 'right');
});
