import assert from 'node:assert/strict';
import test from 'node:test';
import { StreamInputHandler } from '../../src_assets/common/assets/web/play/input_handler.js';
import { createUiKeyboardNav } from '../../src_assets/common/assets/web/play/ui_keyboard_nav.js';

const uiButton = { tagName: 'BUTTON', ui: true };
const stage = { tagName: 'DIV' };

function setup(t) {
  const listeners = {};
  const prevWindow = globalThis.window;
  globalThis.window = {
    addEventListener: (type, fn) => (listeners[type] = fn),
    removeEventListener: (type) => delete listeners[type],
  };
  t.after(() => {
    globalThis.window = prevWindow;
  });
  const nav = createUiKeyboardNav({ isUiElement: (el) => Boolean(el?.ui) });
  nav.attach();

  const sent = [];
  const shortcuts = [];
  const handler = new StreamInputHandler({
    targetEl: {},
    videoEl: {},
    session: { sendControlBinary: (b) => sent.push(b), sendMotionBinary() {} },
    ownsKeyboard: nav.owns,
    onShortcut: (action) => shortcuts.push(action),
  });
  const press = (target, init = {}) => {
    const event = {
      code: 'Enter', key: 'Enter', keyCode: 13, target, repeat: false, isComposing: false,
      ctrlKey: false, altKey: false, shiftKey: false, metaKey: false, prevented: false,
      preventDefault() { this.prevented = true; },
      stopPropagation() {},
      ...init,
    };
    const before = sent.length;
    handler._handleKeyDown(event);
    return { toHost: sent.length > before, prevented: event.prevented };
  };
  return { nav, listeners, press, shortcuts };
}

test('keys reach the host after a toolbar click, and the interface only after keyboard entry', (t) => {
  const { nav, press } = setup(t);
  assert.deepEqual(press(uiButton), { toHost: true, prevented: true });
  nav.enter();
  assert.deepEqual(press(uiButton), { toHost: false, prevented: false });
  nav.leave();
  assert.equal(press(uiButton).toHost, true);
});

test('using the pointer or moving focus to the stage hands the keyboard back to the host', (t) => {
  const { nav, listeners, press } = setup(t);
  nav.enter();
  assert.equal(press(stage).toHost, true, 'keys outside the interface always belong to the host');
  listeners.focusin({ target: uiButton });
  assert.equal(press(uiButton).toHost, false);
  listeners.focusin({ target: stage });
  assert.equal(press(uiButton).toHost, true);
  nav.enter();
  listeners.pointerdown();
  assert.equal(press(uiButton).toHost, true);
});

test('client shortcuts keep working while the interface owns the keyboard', (t) => {
  const { nav, press, shortcuts } = setup(t);
  nav.enter();
  const mods = { ctrlKey: true, altKey: true, shiftKey: true };
  assert.equal(press(uiButton, { ...mods, code: 'KeyP', key: 'P' }).prevented, true);
  assert.deepEqual(shortcuts, ['drawer']);
});
