import assert from 'node:assert/strict';
import test from 'node:test';
import { StreamInputHandler } from '../../src_assets/common/assets/web/play/input_handler.js';
import { createUiKeyboardNav } from '../../src_assets/common/assets/web/play/ui_keyboard_nav.js';

const uiButton = { tagName: 'BUTTON', ui: true };
const stage = { tagName: 'DIV' };

function setup(t, { isStreaming } = {}) {
  const listeners = {};
  const held = { value: false };
  const prevWindow = globalThis.window;
  globalThis.window = {
    addEventListener: (type, fn) => (listeners[type] = fn),
    removeEventListener: (type) => delete listeners[type],
  };
  t.after(() => {
    globalThis.window = prevWindow;
  });
  const nav = createUiKeyboardNav({
    isUiElement: (el) => Boolean(el?.ui),
    isHeld: () => held.value,
    isStreaming,
  });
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
  const dispatch = (type, target, init) => {
    const event = {
      code: 'Enter', key: 'Enter', keyCode: 13, target, repeat: false, isComposing: false,
      ctrlKey: false, altKey: false, shiftKey: false, metaKey: false, prevented: false, stopped: false,
      preventDefault() { this.prevented = true; },
      stopImmediatePropagation() { this.stopped = true; },
      stopPropagation() {},
      ...init,
    };
    const before = sent.length;
    listeners[type](event);
    if (!event.stopped) handler[type === 'keydown' ? '_handleKeyDown' : '_handleKeyUp'](event);
    return { toHost: sent.length > before, prevented: event.prevented, stopped: event.stopped };
  };
  const press = (target, init = {}) => dispatch('keydown', target, init);
  const release = (target, init = {}) => dispatch('keyup', target, init);
  return { nav, held, listeners, press, release, shortcuts };
}

test('keys reach the host after a toolbar click, and the interface only after keyboard entry', (t) => {
  const { nav, press } = setup(t);
  assert.equal(press(uiButton).toHost, true);
  nav.enter();
  const inInterface = press(uiButton);
  assert.equal(inInterface.toHost, false);
  assert.equal(inInterface.prevented, false, 'the button itself still gets the key');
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

test('an open file drawer keeps every key away from the host until it closes', (t) => {
  const { held, listeners, press } = setup(t);
  held.value = true;
  for (const code of ['Tab', 'ArrowDown', 'ArrowUp', 'Enter', 'Backspace', 'Escape', 'KeyA']) {
    const { toHost, prevented } = press(uiButton, { code, key: code });
    assert.deepEqual({ toHost, prevented }, { toHost: false, prevented: false }, code);
  }
  listeners.pointerdown();
  listeners.focusin({ target: stage });
  assert.equal(press(stage).toHost, false, 'clicking the stage does not bypass the open drawer');

  held.value = false;
  assert.equal(press(stage, { code: 'Tab', key: 'Tab', keyCode: 9 }).toHost, true);
});

test('the key that closes the drawer does not reach the host while it is still down', (t) => {
  const { held, press, release } = setup(t);
  held.value = true;
  press(uiButton);
  held.value = false;
  assert.equal(press(stage, { repeat: true }).toHost, false);
  assert.equal(release(stage).toHost, false);

  assert.equal(press(stage).toHost, true, 'the next press belongs to the host');
  assert.equal(release(stage).toHost, true);
});

test('a key held in the page before streaming keeps repeating as the browser intends', (t) => {
  const { press } = setup(t, { isStreaming: () => false });
  const tab = { code: 'Tab', key: 'Tab', keyCode: 9 };
  press({ tagName: 'INPUT' }, tab);
  assert.equal(press(uiButton, { ...tab, repeat: true }).stopped, false);
});
