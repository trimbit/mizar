/**
 * Single source of truth for every Web Play toolbar action: what it is called, which
 * icon it shows, whether it is available, and how it reflects the current stream state.
 * Pure data in / data out so the toolbar, overflow panel and customizer never drift apart.
 */

import { HUD_BUTTON_ITEMS, getVisibleHudButtons } from './hud_config.js';

export const HUD_SHORTCUTS = {
  fullscreen: 'Ctrl+Alt+Shift+X',
  pointerLock: 'Ctrl+Alt+Shift+Z',
  perfOverlay: 'Ctrl+Alt+Shift+S',
  disconnect: 'Ctrl+Alt+Shift+Q',
  settings: 'Ctrl+Alt+Shift+P',
};

const LABEL_KEYS = {
  ...Object.fromEntries(HUD_BUTTON_ITEMS.map((item) => [item.id, item.i18nKey])),
  settings: 'play.hud_act_settings',
  minimize: 'play.hud_act_minimize',
  expand: 'play.hud_act_expand',
  collapse: 'play.hud_act_collapse',
  more: 'play.hud_act_more',
};

const TOUCH_MODE_META = {
  native: { icon: 'touchNative', labelKey: 'play.touch_native' },
  trackpad: { icon: 'touchTrackpad', labelKey: 'play.touch_trackpad' },
  direct: { icon: 'touchDirect', labelKey: 'play.touch_direct' },
};

export function getTouchModeMeta(mode) {
  return TOUCH_MODE_META[mode] || TOUCH_MODE_META.direct;
}

/** @type {Record<string, (s: Record<string, any>) => Record<string, any>>} */
const DESCRIBERS = {
  fullscreen: (s) => ({
    icon: s.isFullscreen ? 'fullscreenExit' : 'fullscreen',
    titleKey: 'play.fullscreen',
    active: s.isFullscreen,
  }),
  pointerLock: (s) => ({ titleKey: 'play.pointer_lock', active: s.isPointerLocked }),
  clipboard: () => ({ titleKey: 'play.sync_clipboard' }),
  fileTransfer: (s) => ({
    titleKey: 'play.file_transfer',
    active: s.fileDrawerOpen || s.activeFileUploads > 0,
    badge: s.activeFileUploads > 0 ? String(s.activeFileUploads) : '',
  }),
  resolution: (s) => ({
    titleKey: 'play.resolution',
    detail: s.resolutionLabel || '',
    popover: 'resolution',
    menuOnly: true,
  }),
  scaleMode: (s) => ({
    text: '1:1',
    titleKey: 'play.toggle_scale_mode',
    active: s.form?.scaleMode === 'native' || s.isExactOneToOne,
  }),
  renderer: (s) => ({ titleKey: 'play.toggle_renderer', active: s.webglActive }),
  muteAudio: (s) => ({
    icon: s.form?.muteAudio ? 'audioMuted' : 'muteAudio',
    titleKey: 'play.mute_audio',
    active: s.form?.muteAudio,
    popover: 'audio',
    popoverTitleKey: 'play.hud_popover_audio',
    split: s.mode !== 'compact',
  }),
  touchMode: (s) => {
    const meta = getTouchModeMeta(s.form?.touchMode);
    return {
      icon: meta.icon,
      titleKey: 'play.touch_mode',
      detailKey: meta.labelKey,
      active: s.form?.touchMode === 'native' || s.form?.touchMode === 'trackpad',
      popover: 'touchMode',
      menuOnly: true,
    };
  },
  softKeyboard: (s) => ({ titleKey: 'play.custom_act_soft_keyboard', active: s.softKeyboardOpen }),
  vkeys: (s) => ({ titleKey: 'play.mobile_toolbar', active: s.hudKeysOpen }),
  customButtons: (s) => ({
    titleKey: 'play.custom_buttons_toggle',
    active: s.customButtonsEnabled,
    popover: 'customButtons',
    popoverTitleKey: 'play.hud_popover_custom_buttons',
    split: true,
    dockToggle: true,
  }),
  customButtonsDock: (s) => ({
    titleKey: 'play.custom_side_toggle_hint',
    active: s.customButtonsEnabled && s.hasAnyOpenCustomDock,
    popover: 'customButtons',
    dockToggle: true,
  }),
  customButtonsEdit: (s) => ({ titleKey: 'play.custom_buttons_edit', active: s.customButtonsEditing }),
  perfOverlay: (s) => ({ titleKey: 'play.perf_overlay', active: s.showPerfOverlay }),
  idr: () => ({ titleKey: 'play.request_idr' }),
  disconnect: (s) => ({
    titleKey: s.disconnectArmed ? 'play.disconnect_confirm_tap' : 'play.disconnect',
    tone: 'danger',
    armed: s.disconnectArmed,
    spaced: s.isCoarsePointer,
  }),

  // Toolbar chrome that is always present and never user-configurable.
  resetZoom: (s) => ({
    text: `${Number(s.viewportScale || 1).toFixed(1)}×↺`,
    titleKey: 'play.reset_zoom',
    active: true,
  }),
  more: () => ({ titleKey: 'play.hud_act_more', popover: 'more', menuOnly: true, caret: false }),
  settings: (s) => ({ titleKey: 'play.hud_act_settings', active: s.drawerOpen || s.hudCustomizerOpen }),
  minimize: () => ({ titleKey: 'play.minimize_hud_icon' }),
  expand: () => ({ titleKey: 'play.expand_hud' }),
  collapse: () => ({ titleKey: 'play.collapse_hud' }),
};

/** Whether the current host / settings can serve this action at all. */
export function isHudActionAvailable(id, state = {}) {
  if (!Object.hasOwn(DESCRIBERS, id)) return false;
  if (id === 'clipboard') return Boolean(state.form?.enableClipboard);
  if (id === 'fileTransfer') return Boolean(state.serverConfig?.capabilities?.fileTransfer);
  if (id === 'customButtonsEdit') return Boolean(state.customButtonsEnabled || state.customButtonsEditing);
  return true;
}

/**
 * Resolve one action into a flat view model. `menuOnly` actions open their popover on the
 * primary click; other actions with a `popover` open it on right-click / long-press / caret.
 */
export function describeHudAction(id, state = {}) {
  const describe = Object.hasOwn(DESCRIBERS, id) ? DESCRIBERS[id] : null;
  if (!describe) return null;
  const raw = describe(state);
  const popover = raw.popover || '';
  const popoverOpen = Boolean(popover && state.activePopover === popover);
  const split = Boolean(raw.split);
  return {
    id,
    icon: raw.icon || id,
    text: raw.text || '',
    titleKey: raw.titleKey,
    labelKey: LABEL_KEYS[id] || raw.titleKey,
    detail: raw.detail || '',
    detailKey: raw.detailKey || '',
    shortcut: HUD_SHORTCUTS[id] || '',
    badge: raw.badge || '',
    // The dock toggle shares the custom-buttons popover but never lights up for it.
    active: Boolean(raw.active) || Boolean(popoverOpen && !split && id !== 'customButtonsDock'),
    popover,
    popoverOpen,
    popoverTitleKey: raw.popoverTitleKey || raw.titleKey,
    menuOnly: Boolean(raw.menuOnly),
    caret: Boolean(raw.menuOnly && raw.caret !== false),
    split,
    dockToggle: Boolean(raw.dockToggle),
    tone: raw.tone || '',
    armed: Boolean(raw.armed),
    spaced: Boolean(raw.spaced),
  };
}

/**
 * Decide where every action lives. The bar scrolls when space runs out; `pinned` never does,
 * so More and Disconnect stay reachable at any width. Whatever is not on the bar is in `more`.
 *
 * @param {Record<string, any>} config
 * @param {Record<string, any>} state
 */
export function layoutHudActions(config, state = {}) {
  const mode = state.mode === 'compact' ? 'compact' : 'expanded';
  const resize = mode === 'compact' ? 'expand' : 'collapse';
  const available = (config?.buttonOrder || []).filter((id) => isHudActionAvailable(id, state));
  const shown = new Set(getVisibleHudButtons(config, mode));

  const bar = available.filter((id) => shown.has(id) && id !== 'disconnect');
  if (Number(state.viewportScale) > 1.02) bar.unshift('resetZoom');

  const pinned = ['more'];
  if (!state.isTight) pinned.push(resize);
  if (shown.has('disconnect')) pinned.push('disconnect');

  const more = available.filter((id) => !shown.has(id));
  const chrome = ['settings', ...(state.isTight ? [resize] : []), 'minimize'];

  const describe = (/** @type {string[]} */ ids) => ids.map((id) => describeHudAction(id, state));
  return { bar: describe(bar), pinned: describe(pinned), more: describe(more), chrome: describe(chrome) };
}
