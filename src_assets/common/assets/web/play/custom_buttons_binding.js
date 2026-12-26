/**
 * What an on-screen button sends, and how it changes when the user picks something else in the
 * phone key picker. The name and the trigger mode follow the new key only while they are still
 * the defaults of the old one, so anything the user set by hand is kept.
 */
import {
  CLIENT_ACTION_OPTIONS,
  MOUSE_BUTTON_OPTIONS,
  SCROLL_DIRECTION_OPTIONS,
  createBuiltinProfiles,
  formatComboLabel,
  getKeyGroupsForPlatform,
  getWidgetPaletteGroupsForPlatform,
  isMacHostPlatform,
  isWindowsHostPlatform,
  sanitizeMacroStep,
  vkToShortLabel,
} from './custom_buttons.js';
import { getAllowedTriggerModes, supportsTriggerMode } from './custom_buttons_layout.js';

/**
 * @typedef {{
 *   type: string,
 *   vk?: number,
 *   mouseButton?: number,
 *   scrollDir?: string,
 *   action?: string,
 * }} Binding
 * @typedef {{ label?: string, labelKey?: string, title?: string, binding: Binding }} PickerItem
 * @typedef {{ id: string, labelKey: string, wide?: boolean, rows: PickerItem[][] }} PickerGroup
 */

const VK_TAB = 0x09;
const VK_WIN = 0x5b;
const VK_CTRL = 0xa2;
const VK_ALT = 0xa4;
/** Right-hand modifiers and the left-hand key they stand for */
const LEFT_MODIFIER = new Map([
  [0x5b, 0x5b],
  [0x5c, 0x5b],
  [0xa0, 0xa0],
  [0xa1, 0xa0],
  [0xa2, 0xa2],
  [0xa3, 0xa2],
  [0xa4, 0xa4],
  [0xa5, 0xa4],
]);
/** Backspace, Del and the arrows repeat while held */
const REPEATING_VKS = new Set([0x08, 0x2e, 0x25, 0x26, 0x27, 0x28]);

/** @param {Record<string, any>} b */
function bindingKey(b) {
  switch (b.type) {
    case 'combo':
      return `combo:${[...(b.modifiers || [])].sort((x, y) => x - y).join('+')}:${b.vk || 0}`;
    case 'mouse':
      return `mouse:${b.mouseButton}`;
    case 'scroll':
      return `scroll:${b.scrollDir}`;
    case 'action':
      return `action:${b.action}`;
    case 'key':
      return `key:${b.vk}`;
    default:
      return b.type;
  }
}

/** @param {Record<string, any>} b */
export function defaultTrigger(b) {
  if (b.type === 'scroll') return 'hold';
  if (b.type === 'mouse') return b.mouseButton === 1 ? 'hold' : 'tap';
  if (b.type === 'key') {
    if (LEFT_MODIFIER.has(b.vk)) return 'toggle';
    return REPEATING_VKS.has(b.vk) ? 'hold' : 'tap';
  }
  if (b.type === 'combo') {
    // ⌘Tab / Alt+Tab keeps the modifier down so the app list stays open
    const switches = b.vk === VK_TAB && b.modifiers?.length === 1 && [VK_WIN, VK_ALT].includes(b.modifiers[0]);
    return switches ? 'switcher' : 'tap';
  }
  return 'tap';
}

/**
 * @param {Record<string, any>} b
 * @param {string} hostPlatform
 */
export function defaultLabel(b, hostPlatform = '') {
  switch (b.type) {
    case 'combo':
      return formatComboLabel(b.modifiers, b.vk, hostPlatform);
    case 'mouse':
      return MOUSE_BUTTON_OPTIONS.find((m) => m.value === b.mouseButton)?.shortLabel || 'L';
    case 'scroll':
      return SCROLL_DIRECTION_OPTIONS.find((s) => s.value === b.scrollDir)?.shortLabel || '↓滚轮';
    case 'action':
      return CLIENT_ACTION_OPTIONS.find((a) => a.value === b.action)?.defaultLabel || 'Act';
    case 'text':
      return '文本';
    case 'macro':
      return 'Macro';
    default:
      return vkToShortLabel(b.vk, hostPlatform);
  }
}

/** Names the app itself gave to a binding in the button library and the built-in layouts. */
const shippedLabels = (() => {
  /** @type {Set<string> | null} */
  let cache = null;
  return () => {
    if (!cache) {
      const items = [
        ...getWidgetPaletteGroupsForPlatform('').flatMap((g) => [...g.items]),
        ...getWidgetPaletteGroupsForPlatform('windows').flatMap((g) => [...g.items]),
        ...createBuiltinProfiles().flatMap((p) => p.buttons),
      ];
      cache = new Set(items.map((b) => `${bindingKey(b)}\n${b.label}`));
    }
    return cache;
  };
})();

/**
 * Whether the button still has a name the app gave it.
 * @param {Record<string, any>} btn
 * @param {string} hostPlatform
 */
export function hasDefaultLabel(btn, hostPlatform = '') {
  const label = String(btn.label || '').trim();
  return (
    !label ||
    label === 'Key' ||
    label === 'Txt' ||
    label === defaultLabel(btn, hostPlatform) ||
    label === defaultLabel(btn) ||
    shippedLabels().has(`${bindingKey(btn)}\n${label}`)
  );
}

/**
 * @param {Record<string, any>} btn
 * @param {string} hostPlatform
 * @param {() => void} change
 */
function rebind(btn, hostPlatform, change) {
  const labelFollows = hasDefaultLabel(btn, hostPlatform);
  const triggerFollows = btn.trigger === defaultTrigger(btn);
  change();
  const allowed = supportsTriggerMode(btn.type) ? getAllowedTriggerModes(btn.type) : ['tap'];
  if (triggerFollows || !allowed.includes(btn.trigger)) btn.trigger = defaultTrigger(btn);
  if (labelFollows) btn.label = defaultLabel(btn, hostPlatform);
}

/** @param {string} hostPlatform */
export function primaryModifier(hostPlatform = '') {
  return isWindowsHostPlatform(hostPlatform) ? VK_CTRL : VK_WIN;
}

/** Select all, wait, copy: something that works and shows what a macro looks like. */
export function createStarterMacroSteps(hostPlatform = '') {
  const modifiers = [primaryModifier(hostPlatform)];
  return [
    sanitizeMacroStep({ kind: 'combo', modifiers, vk: 0x41 }),
    sanitizeMacroStep({ kind: 'delay', delayMs: 60 }),
    sanitizeMacroStep({ kind: 'combo', modifiers, vk: 0x43 }),
  ];
}

/**
 * Make the button send `binding`. Picking a key keeps the modifiers of a shortcut.
 * @param {Record<string, any>} btn
 * @param {Binding} binding
 * @param {string} hostPlatform
 */
export function applyBinding(btn, binding, hostPlatform = '') {
  rebind(btn, hostPlatform, () => {
    if (binding.type === 'key') {
      const keepsModifiers = btn.type === 'combo' && btn.modifiers.length > 0 && !LEFT_MODIFIER.has(Number(binding.vk));
      btn.type = keepsModifiers ? 'combo' : 'key';
      btn.vk = binding.vk;
      if (!keepsModifiers) btn.modifiers = [];
      return;
    }
    Object.assign(btn, binding);
    if (binding.type === 'macro' && !btn.macroSteps?.length) {
      btn.macroSteps = createStarterMacroSteps(hostPlatform);
    }
  });
}

/** Whether a modifier can be added to or removed from what the button sends now. */
export function canToggleModifier(btn, modVk) {
  if (btn.type === 'combo') return true;
  return btn.type === 'key' && LEFT_MODIFIER.get(btn.vk) !== modVk;
}

/**
 * Hold or stop holding a modifier together with the key: Esc becomes ⌘Esc and back.
 * @param {Record<string, any>} btn
 * @param {number} modVk
 * @param {string} hostPlatform
 */
export function toggleBindingModifier(btn, modVk, hostPlatform = '') {
  if (!canToggleModifier(btn, modVk)) return;
  rebind(btn, hostPlatform, () => {
    // A lone modifier has no other key: ⌘ plus ⇧ is a shortcut made of two modifiers
    const alone = btn.type === 'key' ? LEFT_MODIFIER.get(btn.vk) : undefined;
    const held = btn.type === 'combo' ? [...btn.modifiers] : alone ? [alone] : [];
    const vk = alone ? 0 : btn.vk;
    const next = held.includes(modVk) ? held.filter((m) => m !== modVk) : [...held, modVk];
    if (vk && next.length > 0) Object.assign(btn, { type: 'combo', modifiers: next, vk });
    else if (vk) Object.assign(btn, { type: 'key', modifiers: [], vk });
    else if (next.length > 1) Object.assign(btn, { type: 'combo', modifiers: next, vk: 0 });
    else Object.assign(btn, { type: 'key', modifiers: [], vk: next[0] || held[0] });
  });
}

/**
 * @param {Record<string, any>} btn
 * @param {Binding} binding
 */
export function isCurrentBinding(btn, binding) {
  if (binding.type === 'key') return (btn.type === 'key' || btn.type === 'combo') && btn.vk === binding.vk;
  return bindingKey(btn) === bindingKey(binding);
}

/**
 * What the button sends, as plain text or as a text key.
 * @param {Record<string, any>} btn
 * @param {string} hostPlatform
 * @returns {{ label?: string, labelKey?: string }}
 */
export function describeBinding(btn, hostPlatform = '') {
  switch (btn.type) {
    case 'mouse':
      return { labelKey: MOUSE_BUTTON_OPTIONS.find((m) => m.value === btn.mouseButton)?.labelKey };
    case 'scroll':
      return { labelKey: SCROLL_DIRECTION_OPTIONS.find((s) => s.value === btn.scrollDir)?.labelKey };
    case 'action':
      return { labelKey: CLIENT_ACTION_OPTIONS.find((a) => a.value === btn.action)?.labelKey };
    case 'text':
      return { labelKey: 'play.custom_type_text' };
    case 'macro':
      return { labelKey: 'play.custom_type_macro' };
    default:
      return { label: defaultLabel(btn, hostPlatform) };
  }
}

const COMMON_VKS = [
  0x1b, 0x09, 0x0d, 0x08, 0x2e, 0x20,
  0x25, 0x26, 0x28, 0x27, 0x24, 0x23,
  0x21, 0x22, 0x14, 0x5b, 0xa2, 0xa4, 0xa0,
];
const KEYBOARD_ROWS = ['1234567890', 'QWERTYUIOP', 'ASDFGHJKL', 'ZXCVBNM'];

/**
 * Everything a button can send, grouped for tapping. Letters are laid out like a keyboard.
 * @param {string} hostPlatform
 * @returns {PickerGroup[]}
 */
export function getKeyPickerGroups(hostPlatform = '') {
  const catalog = getKeyGroupsForPlatform(hostPlatform);
  /** @type {Map<number, { vk: number, label: string, short: string }>} */
  const keys = new Map();
  for (const group of catalog) {
    for (const key of group.keys) {
      // Keys that only Windows knows do nothing on a Mac
      if (!(isMacHostPlatform(hostPlatform) && /\bWin\)$/.test(key.label))) keys.set(key.vk, key);
    }
  }
  const used = new Set();
  const toItems = (/** @type {number[]} */ vks) =>
    vks
      .filter((vk) => keys.has(vk))
      .map((vk) => {
        used.add(vk);
        return {
          label: vkToShortLabel(vk, hostPlatform),
          title: keys.get(vk)?.label,
          binding: { type: 'key', vk },
        };
      });
  const catalogVks = (/** @type {string} */ name) =>
    (catalog.find((g) => g.group === name)?.keys || []).map((k) => k.vk);

  const groups = [
    { id: 'common', labelKey: 'play.custom_pick_common', rows: [toItems(COMMON_VKS)] },
    {
      id: 'letters',
      labelKey: 'play.custom_pick_letters',
      rows: KEYBOARD_ROWS.map((row) => toItems([...row].map((ch) => ch.charCodeAt(0)))),
    },
    { id: 'symbols', labelKey: 'play.custom_pick_symbols', rows: [toItems(catalogVks('Symbols & Punctuation'))] },
    { id: 'function', labelKey: 'play.custom_pick_function', rows: [toItems(catalogVks('Function (F1-F24)'))] },
    { id: 'numpad', labelKey: 'play.custom_pick_numpad', rows: [toItems(catalogVks('Numpad'))] },
  ];
  return [
    ...groups,
    {
      id: 'mouse',
      labelKey: 'play.custom_type_mouse',
      wide: true,
      rows: [
        [
          ...MOUSE_BUTTON_OPTIONS.map((m) => ({
            labelKey: m.labelKey,
            binding: { type: 'mouse', mouseButton: m.value },
          })),
          ...SCROLL_DIRECTION_OPTIONS.map((s) => ({
            labelKey: s.labelKey,
            binding: { type: 'scroll', scrollDir: s.value },
          })),
        ],
      ],
    },
    {
      id: 'action',
      labelKey: 'play.custom_type_action',
      wide: true,
      rows: [
        [
          ...CLIENT_ACTION_OPTIONS.map((a) => ({
            labelKey: a.labelKey,
            binding: { type: 'action', action: a.value },
          })),
          { labelKey: 'play.custom_type_text', binding: { type: 'text' } },
          { labelKey: 'play.custom_type_macro', binding: { type: 'macro' } },
        ],
      ],
    },
    {
      id: 'other',
      labelKey: 'play.custom_pick_other',
      rows: [toItems([...keys.keys()].filter((vk) => !used.has(vk)))],
    },
  ];
}
