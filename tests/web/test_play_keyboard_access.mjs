import assert from 'node:assert/strict';
import test, { after, before } from 'node:test';

import { resolveEditShortcut } from '../../src_assets/common/assets/web/play/custom_edit_keys.js';
import { createComponentRenderer } from './helpers/render.mjs';

let renderer;
before(async () => {
  renderer = await createComponentRenderer();
});
after(() => renderer.close());

const press = (code, keys = {}) => ({ code, metaKey: false, ctrlKey: false, altKey: false, shiftKey: false, ...keys });

test('the button editor leaves keys that operate its own controls alone', () => {
  for (const code of ['Tab', 'Enter', 'Space', 'Escape', 'KeyA']) {
    assert.equal(resolveEditShortcut(press(code), true), null, code);
    assert.equal(resolveEditShortcut(press(code, { shiftKey: true }), true), null, `Shift+${code}`);
  }
  for (const code of ['ArrowDown', 'Backspace', 'Delete']) {
    assert.equal(resolveEditShortcut(press(code), false), null, `${code} without a selection`);
  }
  assert.equal(
    resolveEditShortcut(press('KeyZ', { ctrlKey: true, altKey: true, shiftKey: true }), true),
    null,
    'the client shortcut for the pointer lock is not a redo'
  );
});

test('the button editor still has its shortcuts', () => {
  assert.deepEqual(resolveEditShortcut(press('KeyZ', { metaKey: true }), false), { type: 'undo' });
  assert.deepEqual(resolveEditShortcut(press('KeyZ', { ctrlKey: true, shiftKey: true }), false), { type: 'redo' });
  assert.deepEqual(resolveEditShortcut(press('KeyY', { ctrlKey: true }), false), { type: 'redo' });
  assert.deepEqual(resolveEditShortcut(press('Backspace'), true), { type: 'delete' });
  assert.deepEqual(resolveEditShortcut(press('ArrowLeft'), true), { type: 'nudge', dx: -0.5, dy: 0 });
  assert.deepEqual(resolveEditShortcut(press('ArrowDown', { shiftKey: true }), true), { type: 'nudge', dx: 0, dy: 2 });
});

test('the root folder in the file panel is a control', async () => {
  const html = await renderer.render('FileTransferDrawer.vue', { open: true });
  assert.match(html, /<button[^>]*class="ft-crumb-root"/);
});
