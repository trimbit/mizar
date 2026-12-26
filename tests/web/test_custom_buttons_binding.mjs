import assert from 'node:assert/strict';
import test from 'node:test';

import {
  createNewButton,
  getKeyGroupsForPlatform,
} from '../../src_assets/common/assets/web/play/custom_buttons.js';
import {
  applyBinding,
  canToggleModifier,
  defaultLabel,
  describeBinding,
  getKeyPickerGroups,
  hasDefaultLabel,
  isCurrentBinding,
  toggleBindingModifier,
} from '../../src_assets/common/assets/web/play/custom_buttons_binding.js';

const MAC = 'macos';
const WIN = 'windows';
const CMD = 0x5b;
const CTRL = 0xa2;
const ALT = 0xa4;
const SHIFT = 0xa0;
const key = (vk, extra = {}) => createNewButton({ type: 'key', vk, modifiers: [], label: '', ...extra }, { hostPlatform: MAC });

test('picking a key renames the button, but never a name the user typed', () => {
  const esc = key(0x1b, { label: 'Esc' });
  applyBinding(esc, { type: 'key', vk: 0x41 }, MAC);
  assert.equal(esc.label, 'A');

  const mine = key(0x1b, { label: '退出全屏' });
  applyBinding(mine, { type: 'key', vk: 0x46 }, MAC);
  assert.equal(mine.vk, 0x46);
  assert.equal(mine.label, '退出全屏');

  // Names from the button library are the app's, not the user's
  const zoomIn = createNewButton({ label: '⌘+', type: 'combo', modifiers: [CMD], vk: 0xbb }, { hostPlatform: MAC });
  assert.ok(hasDefaultLabel(zoomIn, MAC));
  applyBinding(zoomIn, { type: 'key', vk: 0x4b }, MAC);
  assert.equal(zoomIn.label, '⌘K');

  const blank = key(0x1b, { label: 'Key' });
  applyBinding(blank, { type: 'action', action: 'fullscreen' }, MAC);
  assert.equal(blank.label, '⛶');
});

test('the trigger mode follows the key until the user changes it', () => {
  const btn = key(0x1b);
  applyBinding(btn, { type: 'key', vk: 0x25 }, MAC);
  assert.equal(btn.trigger, 'hold');
  applyBinding(btn, { type: 'key', vk: CMD }, MAC);
  assert.equal(btn.trigger, 'toggle');
  applyBinding(btn, { type: 'mouse', mouseButton: 1 }, MAC);
  assert.equal(btn.trigger, 'hold');
  applyBinding(btn, { type: 'key', vk: 0x41 }, MAC);
  assert.equal(btn.trigger, 'tap');

  btn.trigger = 'autotap';
  applyBinding(btn, { type: 'key', vk: 0x42 }, MAC);
  assert.equal(btn.trigger, 'autotap');
  // Modes the new type does not have fall back
  applyBinding(btn, { type: 'text' }, MAC);
  assert.equal(btn.trigger, 'tap');

  const switcher = createNewButton({ label: '⌘Tab', type: 'combo', modifiers: [CMD], vk: 0x09, trigger: 'switcher' });
  applyBinding(switcher, { type: 'key', vk: 0x43 }, MAC);
  assert.deepEqual([switcher.label, switcher.trigger], ['⌘C', 'tap']);
});

test('modifiers turn a key into a shortcut and back', () => {
  const btn = key(0x43, { label: 'C' });
  toggleBindingModifier(btn, CMD, MAC);
  assert.deepEqual([btn.type, btn.modifiers, btn.vk, btn.label], ['combo', [CMD], 0x43, '⌘C']);
  toggleBindingModifier(btn, SHIFT, MAC);
  assert.equal(btn.label, '⌘⇧C');
  applyBinding(btn, { type: 'key', vk: 0x56 }, MAC);
  assert.deepEqual([...btn.modifiers].sort(), [CMD, SHIFT].sort());
  assert.equal(btn.vk, 0x56);
  toggleBindingModifier(btn, SHIFT, MAC);
  toggleBindingModifier(btn, CMD, MAC);
  assert.deepEqual([btn.type, btn.modifiers, btn.label], ['key', [], 'V']);

  // A lone modifier has nothing else to hold it with
  const shift = key(SHIFT, { trigger: 'toggle' });
  assert.equal(canToggleModifier(shift, SHIFT), false);
  toggleBindingModifier(shift, ALT, MAC);
  assert.deepEqual([shift.type, shift.vk, shift.modifiers], ['combo', 0, [SHIFT, ALT]]);
  toggleBindingModifier(shift, SHIFT, MAC);
  assert.deepEqual([shift.type, shift.vk, shift.modifiers, shift.trigger], ['key', ALT, [], 'toggle']);

  const mouse = createNewButton({ type: 'mouse', mouseButton: 1, label: 'L' });
  assert.equal(canToggleModifier(mouse, CMD), false);
});

test('a macro starts with working steps for the host', () => {
  const btn = key(0x1b);
  applyBinding(btn, { type: 'macro' }, WIN);
  assert.deepEqual(btn.macroSteps.filter((s) => s.kind === 'combo').map((s) => s.modifiers), [[CTRL], [CTRL]]);
  assert.deepEqual(describeBinding(btn, WIN), { labelKey: 'play.custom_type_macro' });
});

test('the key picker reaches every key the host has, once', () => {
  for (const host of [MAC, WIN, '']) {
    const items = getKeyPickerGroups(host).flatMap((g) => g.rows.flat());
    const vks = items.filter((i) => i.binding.type === 'key').map((i) => i.binding.vk);
    const windowsOnly = (label) => /\bWin\)$/.test(label);
    const expected = getKeyGroupsForPlatform(host)
      .flatMap((g) => [...g.keys])
      .filter((k) => host !== MAC || !windowsOnly(k.label))
      .map((k) => k.vk);
    assert.deepEqual([...vks].sort((a, b) => a - b), [...new Set(expected)].sort((a, b) => a - b), `keys for "${host}"`);

    for (const item of items) {
      const btn = key(0x1b);
      applyBinding(btn, item.binding, host);
      assert.ok(isCurrentBinding(btn, item.binding), `${item.labelKey || item.title} is applied`);
      assert.equal(btn.label, defaultLabel(btn, host));
    }
  }
});
