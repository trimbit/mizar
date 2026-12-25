/**
 * Customizable HUD toolbar & unified Web Play (/play) theme/appearance model,
 * presets, CSS variable builder, and localStorage persistence.
 */

export const HUD_CONFIG_STORAGE_KEY = 'mizar.play.hudConfig.v1';
export const HUD_PRESETS_STORAGE_KEY = 'mizar.play.hudPresets.v1';

export const HUD_SCALE_MIN = 0.7;
export const HUD_SCALE_MAX = 1.35;
export const HUD_SCALE_STEP = 0.05;

export const HUD_OPACITY_MIN = 0.2;
export const HUD_OPACITY_MAX = 1.0;
export const HUD_OPACITY_STEP = 0.05;

export const PANEL_OPACITY_MIN = 0.25;
export const PANEL_OPACITY_MAX = 1.0;
export const PANEL_OPACITY_STEP = 0.05;

export const PANEL_BLUR_MIN = 0;
export const PANEL_BLUR_MAX = 28;
export const PANEL_BLUR_STEP = 2;
export const PANEL_BLUR_DEFAULT = 0;
export const PANEL_BLUR_ENABLED_DEFAULT = 16;

export const HUD_AUTO_HIDE_OPTIONS = [0, 5, 10, 15];

export const HUD_PERF_MODE_OPTIONS = [
  { id: 'compact', i18nKey: 'play.perf_mode_compact' },
  { id: 'graph', i18nKey: 'play.perf_mode_graph' },
  { id: 'detail', i18nKey: 'play.perf_mode_detail' },
];

const VALID_PERF_MODES = new Set(HUD_PERF_MODE_OPTIONS.map((opt) => opt.id));

export const HUD_EDGE_MODE_OPTIONS = [
  { id: 'off', i18nKey: 'play.off' },
  { id: 'icon', i18nKey: 'play.hud_edge_mode_icon' },
  { id: 'autohide', i18nKey: 'play.hud_edge_mode_autohide' },
];

const VALID_EDGE_MODES = new Set(HUD_EDGE_MODE_OPTIONS.map((opt) => opt.id));

export function getHudEdgeMode(config) {
  if (!config || typeof config !== 'object') return 'icon';
  if (typeof config.edgeMode === 'string' && VALID_EDGE_MODES.has(config.edgeMode)) {
    return config.edgeMode;
  }
  if (config.edgeAutoHide) return 'autohide';
  return config.edgeDockIcon !== false ? 'icon' : 'off';
}

export function setHudEdgeMode(config, mode) {
  if (!config || typeof config !== 'object' || !VALID_EDGE_MODES.has(mode)) return false;
  config.edgeMode = mode;
  // Backward-compatible derived flags until PlayHudBar migrates to edgeMode in Phase 3
  config.edgeDockIcon = mode === 'icon';
  config.edgeAutoHide = mode === 'autohide';
  return true;
}

export function getEffectivePanelBlur(config) {
  if (!config || typeof config !== 'object') return PANEL_BLUR_DEFAULT;
  if (config.backdropBlur === false) return 0;
  const raw = Number(config.panelBlur);
  if (!Number.isFinite(raw)) {
    return config.backdropBlur === true ? PANEL_BLUR_ENABLED_DEFAULT : PANEL_BLUR_DEFAULT;
  }
  return Math.round(clamp(roundStep(raw, PANEL_BLUR_STEP), PANEL_BLUR_MIN, PANEL_BLUR_MAX));
}

export function setHudPanelBlur(config, px) {
  if (!config || typeof config !== 'object') return false;
  const next = Math.round(clamp(roundStep(Number(px) || 0, PANEL_BLUR_STEP), PANEL_BLUR_MIN, PANEL_BLUR_MAX));
  config.panelBlur = next;
  if ('backdropBlur' in config) {
    delete config.backdropBlur;
  }
  return true;
}

export function toggleHudPanelBlur(config) {
  if (!config || typeof config !== 'object') return false;
  const enabled = getEffectivePanelBlur(config) > 0;
  return setHudPanelBlur(config, enabled ? 0 : PANEL_BLUR_ENABLED_DEFAULT);
}

export const PLAY_ACCENT_THEMES = [
  { id: 'violet', i18nKey: 'play.theme_accent_violet', hex: '#7c5cff' },
  { id: 'amber', i18nKey: 'play.theme_accent_amber', hex: '#e59a3a' },
  { id: 'teal', i18nKey: 'play.theme_accent_teal', hex: '#14b8a6' },
  { id: 'emerald', i18nKey: 'play.theme_accent_emerald', hex: '#10b981' },
  { id: 'rose', i18nKey: 'play.theme_accent_rose', hex: '#f43f5e' },
  { id: 'mono', i18nKey: 'play.theme_accent_mono', hex: '#e4e4e7' },
];

const VALID_ACCENT_IDS = new Set([...PLAY_ACCENT_THEMES.map((t) => t.id), 'custom']);
const HEX_COLOR_RE = /^#[0-9a-fA-F]{6}$/;

export const HUD_STAT_ITEMS = [
  { id: 'codec', i18nKey: 'play.hud_stat_codec', defaultVisible: true, compactEligible: false },
  { id: 'resolution', i18nKey: 'play.hud_stat_resolution', defaultVisible: false, compactEligible: true },
  { id: 'fps', i18nKey: 'play.hud_stat_fps', defaultVisible: true, compactEligible: true },
  { id: 'bitrate', i18nKey: 'play.hud_stat_bitrate', defaultVisible: true, compactEligible: true },
  { id: 'rtt', i18nKey: 'play.hud_stat_rtt', defaultVisible: true, compactEligible: true },
  { id: 'decode', i18nKey: 'play.hud_stat_decode', defaultVisible: true, compactEligible: false },
  { id: 'loss', i18nKey: 'play.hud_stat_loss', defaultVisible: true, compactEligible: false },
];

export const HUD_BUTTON_ITEMS = [
  { id: 'fullscreen', i18nKey: 'play.hud_act_fullscreen', defaultVisible: true, compactDefaultVisible: false },
  { id: 'pointerLock', i18nKey: 'play.hud_act_pointer_lock', defaultVisible: true, compactDefaultVisible: false },
  { id: 'clipboard', i18nKey: 'play.hud_act_clipboard', defaultVisible: true, compactDefaultVisible: false },
  { id: 'fileTransfer', i18nKey: 'play.hud_act_files', defaultVisible: true, compactDefaultVisible: false },
  { id: 'resolution', i18nKey: 'play.hud_act_resolution', defaultVisible: true, compactDefaultVisible: false },
  { id: 'scaleMode', i18nKey: 'play.hud_act_scale', defaultVisible: true, compactDefaultVisible: false },
  { id: 'renderer', i18nKey: 'play.hud_act_renderer', defaultVisible: true, compactDefaultVisible: false },
  { id: 'muteAudio', i18nKey: 'play.hud_act_audio', defaultVisible: true, compactDefaultVisible: false },
  { id: 'touchMode', i18nKey: 'play.hud_act_touch', defaultVisible: true, compactDefaultVisible: false },
  { id: 'softKeyboard', i18nKey: 'play.hud_act_keyboard', defaultVisible: true, compactDefaultVisible: true },
  { id: 'vkeys', i18nKey: 'play.hud_act_vkeys', defaultVisible: true, compactDefaultVisible: false },
  { id: 'customButtons', i18nKey: 'play.hud_act_custom', defaultVisible: true, compactDefaultVisible: true },
  { id: 'customButtonsDock', i18nKey: 'play.hud_act_dock', defaultVisible: false, compactDefaultVisible: true },
  { id: 'customButtonsEdit', i18nKey: 'play.hud_act_edit', defaultVisible: true, compactDefaultVisible: false },
  { id: 'perfOverlay', i18nKey: 'play.hud_act_perf', defaultVisible: false, compactDefaultVisible: false },
  { id: 'idr', i18nKey: 'play.hud_act_refresh', defaultVisible: true, compactDefaultVisible: false },
  { id: 'disconnect', i18nKey: 'play.hud_act_disconnect', defaultVisible: true, compactDefaultVisible: true },
];

const ALL_STAT_IDS = HUD_STAT_ITEMS.map((item) => item.id);
const ALL_BUTTON_IDS = HUD_BUTTON_ITEMS.map((item) => item.id);

function clamp(val, min, max) {
  return Math.min(max, Math.max(min, val));
}

function roundStep(val, step) {
  return Math.round(val / step) * step;
}

function parseHexRgb(hex) {
  const safe = HEX_COLOR_RE.test(hex || '') ? hex : '#7c5cff';
  return {
    r: parseInt(safe.slice(1, 3), 16),
    g: parseInt(safe.slice(3, 5), 16),
    b: parseInt(safe.slice(5, 7), 16),
  };
}

function mixRgb(a, b, ratio) {
  return {
    r: Math.round(a.r + (b.r - a.r) * ratio),
    g: Math.round(a.g + (b.g - a.g) * ratio),
    b: Math.round(a.b + (b.b - a.b) * ratio),
  };
}

function rgbToHex({ r, g, b }) {
  return `#${[r, g, b].map((c) => clamp(Math.round(c), 0, 255).toString(16).padStart(2, '0')).join('')}`;
}

function relativeLuminance({ r, g, b }) {
  const srgb = [r, g, b].map((v) => {
    const c = v / 255;
    return c <= 0.03928 ? c / 12.92 : Math.pow((c + 0.055) / 1.055, 2.4);
  });
  return 0.2126 * srgb[0] + 0.7152 * srgb[1] + 0.0722 * srgb[2];
}

export function resolveAccentHex(config) {
  if (!config) return PLAY_ACCENT_THEMES[0].hex;
  if (config.accentTheme === 'custom' && HEX_COLOR_RE.test(config.customAccent || '')) {
    return config.customAccent.toLowerCase();
  }
  const found = PLAY_ACCENT_THEMES.find((t) => t.id === config.accentTheme);
  return found ? found.hex : PLAY_ACCENT_THEMES[0].hex;
}

/**
 * Compute reactive CSS custom properties for all Web Play drawers, HUD bars,
 * and floating panels from the user's appearance config.
 */
export function buildPlayThemeVars(config) {
  const accentHex = resolveAccentHex(config);
  const rgb = parseHexRgb(accentHex);
  const lum = relativeLuminance(rgb);
  const white = { r: 255, g: 255, b: 255 };
  const black = { r: 10, g: 10, b: 14 };

  const fgColor = lum > 0.44 ? '#111216' : '#ffffff';
  const textTint = rgbToHex(mixRgb(rgb, white, lum > 0.65 ? 0.15 : 0.46));
  const hoverColor = rgbToHex(mixRgb(rgb, lum > 0.44 ? black : white, 0.12));

  const rawPanelOpacity = Number(config?.panelOpacity);
  const baseAlpha = clamp(
    Number.isFinite(rawPanelOpacity) ? rawPanelOpacity : 0.82,
    PANEL_OPACITY_MIN,
    PANEL_OPACITY_MAX
  );
  const blurPx = getEffectivePanelBlur(config);
  const noBlurBoost = blurPx === 0 ? 0.12 : 0;
  // Without blur, bright desktop text behind a panel shows through and competes with its labels
  const noBlurPanelBoost = blurPx === 0 ? 0.15 : 0;
  const drawerAlpha = Number(clamp(baseAlpha + noBlurPanelBoost, 0.25, 0.98).toFixed(2));
  const panelAlpha = drawerAlpha;
  const barAlpha = Number(clamp(baseAlpha * 0.86 + noBlurBoost, 0.18, 0.96).toFixed(2));
  const modalAlpha = Number(clamp(Math.max(baseAlpha, baseAlpha + 0.06) + noBlurBoost * 0.5, 0.3, 0.98).toFixed(2));

  const barBlurPx = Math.round(blurPx * 0.75);
  const panelBlurPx = Math.round(blurPx * 0.9);
  const subtleBlurPx = Math.round(blurPx * 0.45);

  const fmtBlur = (px) => (px > 0 ? `blur(${px}px) saturate(155%)` : 'none');

  return {
    '--play-surface-drawer': `rgba(18, 18, 22, ${drawerAlpha})`,
    '--play-surface-panel': `rgba(20, 20, 25, ${panelAlpha})`,
    '--play-surface-bar': `rgba(18, 18, 22, ${barAlpha})`,
    '--play-surface-bar-solid': `rgba(18, 18, 22, ${Number(clamp(baseAlpha + 0.12, 0.45, 0.98).toFixed(2))})`,
    '--play-surface-modal': `rgba(20, 20, 25, ${modalAlpha})`,
    '--play-blur-drawer': fmtBlur(blurPx),
    '--play-blur-panel': fmtBlur(panelBlurPx),
    '--play-blur-bar': fmtBlur(barBlurPx),
    '--play-blur-subtle': subtleBlurPx > 0 ? `blur(${subtleBlurPx}px)` : 'none',

    '--play-accent': accentHex,
    '--play-accent-hover': hoverColor,
    '--play-accent-fg': fgColor,
    '--play-accent-bg': `rgba(${rgb.r}, ${rgb.g}, ${rgb.b}, 0.88)`,
    '--play-accent-soft': `rgba(${rgb.r}, ${rgb.g}, ${rgb.b}, 0.2)`,
    '--play-accent-subtle': `rgba(${rgb.r}, ${rgb.g}, ${rgb.b}, 0.11)`,
    '--play-accent-border': `rgba(${rgb.r}, ${rgb.g}, ${rgb.b}, 0.58)`,
    '--play-accent-glow': `rgba(${rgb.r}, ${rgb.g}, ${rgb.b}, 0.45)`,
    '--play-accent-text': textTint,
    '--play-border-accent': `rgba(${rgb.r}, ${rgb.g}, ${rgb.b}, 0.42)`,
    '--play-border-accent-strong': `rgba(${rgb.r}, ${rgb.g}, ${rgb.b}, 0.82)`,
  };
}

const MOBILE_DEFAULT_VISIBLE_STATS = new Set(['fps', 'bitrate', 'rtt']);
const MOBILE_DEFAULT_VISIBLE_BUTTONS = new Set([
  'fullscreen',
  'fileTransfer',
  'resolution',
  'muteAudio',
  'touchMode',
  'softKeyboard',
  'vkeys',
  'customButtons',
  'disconnect',
]);

/**
 * The original "show everything" toolbar. It stays available as the Full preset and is the
 * baseline for filling gaps in saved configs, so existing layouts never change on upgrade.
 */
function createFullHudConfig({ isTouch = false } = {}) {
  /** @type {Record<string, boolean>} */
  const stats = {};
  /** @type {Record<string, boolean>} */
  const compactStats = {};
  for (const item of HUD_STAT_ITEMS) {
    stats[item.id] = isTouch ? MOBILE_DEFAULT_VISIBLE_STATS.has(item.id) : item.defaultVisible;
    compactStats[item.id] = Boolean(item.defaultVisible && item.compactEligible);
  }

  /** @type {Record<string, boolean>} */
  const visibleButtons = {};
  /** @type {Record<string, boolean>} */
  const compactButtons = {};
  for (const item of HUD_BUTTON_ITEMS) {
    visibleButtons[item.id] = isTouch ? MOBILE_DEFAULT_VISIBLE_BUTTONS.has(item.id) : item.defaultVisible;
    compactButtons[item.id] = Boolean(item.compactDefaultVisible);
  }

  return {
    scale: 1.0,
    opacity: isTouch ? 0.92 : 0.95,
    panelOpacity: 0.82,
    panelBlur: PANEL_BLUR_DEFAULT,
    accentTheme: 'violet',
    customAccent: '#7c5cff',
    hoverOpaque: true,
    showGrip: true,
    showStatusDot: true,
    showStatusLabel: false,
    showBitrateTarget: !isTouch,
    autoHideSec: 0,
    lockPosition: false,
    perfOverlayMode: 'graph',
    edgeMode: 'icon',
    edgeDockIcon: true,
    edgeAutoHide: false,
    stats,
    compactStats,
    buttonOrder: [...ALL_BUTTON_IDS],
    visibleButtons,
    compactButtons,
  };
}

const STANDARD_STATS = ['rtt'];
const STANDARD_LAYOUT = {
  first: ['fullscreen', 'muteAudio', 'pointerLock', 'fileTransfer'],
  expanded: ['fullscreen', 'muteAudio', 'pointerLock', 'fileTransfer', 'disconnect'],
  compact: ['muteAudio', 'disconnect'],
};
const STANDARD_TOUCH_LAYOUT = {
  first: ['softKeyboard', 'muteAudio'],
  expanded: ['softKeyboard', 'muteAudio', 'disconnect'],
  compact: ['softKeyboard', 'muteAudio', 'disconnect'],
};

function pickVisible(allIds, visibleIds) {
  return Object.fromEntries(allIds.map((id) => [id, visibleIds.includes(id)]));
}

/** Quiet default: how the stream is doing plus the few actions used mid-session. */
export function createDefaultHudConfig({ isTouch = false } = {}) {
  const layout = isTouch ? STANDARD_TOUCH_LAYOUT : STANDARD_LAYOUT;
  return {
    ...createFullHudConfig({ isTouch }),
    showGrip: false,
    showStatusLabel: true,
    stats: pickVisible(ALL_STAT_IDS, STANDARD_STATS),
    compactStats: pickVisible(ALL_STAT_IDS, STANDARD_STATS),
    buttonOrder: [...layout.first, ...ALL_BUTTON_IDS.filter((id) => !layout.first.includes(id))],
    visibleButtons: pickVisible(ALL_BUTTON_IDS, layout.expanded),
    compactButtons: pickVisible(ALL_BUTTON_IDS, layout.compact),
  };
}

export const HUD_PRESETS = [
  {
    id: 'standard',
    i18nKey: 'play.hud_preset_standard',
    build: () => createDefaultHudConfig({ isTouch: false }),
  },
  {
    id: 'full',
    i18nKey: 'play.hud_preset_full',
    build: () => createFullHudConfig({ isTouch: false }),
  },
  {
    id: 'mobile',
    i18nKey: 'play.hud_preset_mobile',
    build: () => createDefaultHudConfig({ isTouch: true }),
  },
  {
    id: 'office',
    i18nKey: 'play.hud_preset_office',
    build: () => {
      const base = createFullHudConfig();
      return {
        ...base,
        scale: 0.95,
        opacity: 0.9,
        showBitrateTarget: false,
        stats: {
          codec: true,
          resolution: true,
          fps: true,
          bitrate: false,
          rtt: true,
          decode: false,
          loss: false,
        },
        compactStats: {
          ...Object.fromEntries(ALL_STAT_IDS.map((id) => [id, false])),
          fps: true,
          rtt: true,
        },
        visibleButtons: {
          ...Object.fromEntries(ALL_BUTTON_IDS.map((id) => [id, false])),
          fullscreen: true,
          clipboard: true,
          fileTransfer: true,
          resolution: true,
          scaleMode: true,
          muteAudio: true,
          disconnect: true,
        },
        compactButtons: {
          ...Object.fromEntries(ALL_BUTTON_IDS.map((id) => [id, false])),
          muteAudio: true,
          disconnect: true,
        },
      };
    },
  },
  {
    id: 'gaming',
    i18nKey: 'play.hud_preset_gaming',
    build: () => {
      const base = createFullHudConfig();
      return {
        ...base,
        scale: 0.85,
        opacity: 0.65,
        hoverOpaque: true,
        showGrip: false,
        showBitrateTarget: false,
        stats: {
          codec: false,
          resolution: false,
          fps: true,
          bitrate: true,
          rtt: true,
          decode: false,
          loss: true,
        },
        compactStats: {
          ...Object.fromEntries(ALL_STAT_IDS.map((id) => [id, false])),
          fps: true,
          rtt: true,
          loss: true,
        },
        visibleButtons: {
          ...Object.fromEntries(ALL_BUTTON_IDS.map((id) => [id, false])),
          fullscreen: true,
          pointerLock: true,
          muteAudio: true,
          perfOverlay: true,
          idr: true,
          disconnect: true,
        },
        compactButtons: {
          ...Object.fromEntries(ALL_BUTTON_IDS.map((id) => [id, false])),
          muteAudio: true,
          disconnect: true,
        },
      };
    },
  },
  {
    id: 'minimal',
    i18nKey: 'play.hud_preset_minimal',
    build: () => {
      const base = createFullHudConfig();
      return {
        ...base,
        scale: 0.85,
        opacity: 0.7,
        hoverOpaque: true,
        showGrip: false,
        showBitrateTarget: false,
        stats: {
          codec: false,
          resolution: false,
          fps: true,
          bitrate: false,
          rtt: true,
          decode: false,
          loss: false,
        },
        compactStats: {
          ...Object.fromEntries(ALL_STAT_IDS.map((id) => [id, false])),
          fps: true,
          rtt: true,
        },
        visibleButtons: {
          ...Object.fromEntries(ALL_BUTTON_IDS.map((id) => [id, false])),
          fullscreen: true,
          muteAudio: true,
          disconnect: true,
        },
        compactButtons: {
          ...Object.fromEntries(ALL_BUTTON_IDS.map((id) => [id, false])),
          muteAudio: true,
          disconnect: true,
        },
      };
    },
  },
  {
    id: 'buttons_only',
    i18nKey: 'play.hud_preset_buttons_only',
    build: () => {
      const base = createFullHudConfig();
      return {
        ...base,
        scale: 0.95,
        opacity: 0.85,
        stats: Object.fromEntries(ALL_STAT_IDS.map((id) => [id, false])),
        compactStats: Object.fromEntries(ALL_STAT_IDS.map((id) => [id, false])),
        visibleButtons: {
          ...Object.fromEntries(ALL_BUTTON_IDS.map((id) => [id, false])),
          fullscreen: true,
          clipboard: true,
          fileTransfer: true,
          muteAudio: true,
          softKeyboard: true,
          customButtons: true,
          disconnect: true,
        },
        compactButtons: {
          ...Object.fromEntries(ALL_BUTTON_IDS.map((id) => [id, false])),
          muteAudio: true,
          softKeyboard: true,
          customButtons: true,
          customButtonsDock: true,
          disconnect: true,
        },
      };
    },
  },
];

export function normalizeHudConfig(raw, { isTouch = false } = {}) {
  if (!raw || typeof raw !== 'object') {
    return createDefaultHudConfig({ isTouch });
  }
  const defaults = createFullHudConfig({ isTouch });

  const edgeMode =
    typeof raw.edgeMode === 'string' && VALID_EDGE_MODES.has(raw.edgeMode)
      ? raw.edgeMode
      : raw.edgeAutoHide === true
        ? 'autohide'
        : raw.edgeDockIcon === false
          ? 'off'
          : defaults.edgeMode;

  let panelBlur = defaults.panelBlur;
  if (raw.backdropBlur === false) {
    panelBlur = 0;
  } else if (typeof raw.panelBlur === 'number' && Number.isFinite(raw.panelBlur)) {
    panelBlur = Math.round(clamp(roundStep(raw.panelBlur, PANEL_BLUR_STEP), PANEL_BLUR_MIN, PANEL_BLUR_MAX));
  } else if (raw.backdropBlur === true) {
    panelBlur = PANEL_BLUR_ENABLED_DEFAULT;
  }

  const out = {
    scale:
      typeof raw.scale === 'number' && Number.isFinite(raw.scale)
        ? Number(clamp(roundStep(raw.scale, HUD_SCALE_STEP), HUD_SCALE_MIN, HUD_SCALE_MAX).toFixed(2))
        : defaults.scale,
    opacity:
      typeof raw.opacity === 'number' && Number.isFinite(raw.opacity)
        ? Number(clamp(roundStep(raw.opacity, HUD_OPACITY_STEP), HUD_OPACITY_MIN, HUD_OPACITY_MAX).toFixed(2))
        : defaults.opacity,
    panelOpacity:
      typeof raw.panelOpacity === 'number' && Number.isFinite(raw.panelOpacity)
        ? Number(clamp(roundStep(raw.panelOpacity, PANEL_OPACITY_STEP), PANEL_OPACITY_MIN, PANEL_OPACITY_MAX).toFixed(2))
        : defaults.panelOpacity,
    panelBlur,
    accentTheme:
      typeof raw.accentTheme === 'string' && VALID_ACCENT_IDS.has(raw.accentTheme)
        ? raw.accentTheme
        : defaults.accentTheme,
    customAccent:
      typeof raw.customAccent === 'string' && HEX_COLOR_RE.test(raw.customAccent)
        ? raw.customAccent.toLowerCase()
        : defaults.customAccent,
    hoverOpaque: typeof raw.hoverOpaque === 'boolean' ? raw.hoverOpaque : defaults.hoverOpaque,
    showGrip: typeof raw.showGrip === 'boolean' ? raw.showGrip : defaults.showGrip,
    showStatusDot: typeof raw.showStatusDot === 'boolean' ? raw.showStatusDot : defaults.showStatusDot,
    showStatusLabel: typeof raw.showStatusLabel === 'boolean' ? raw.showStatusLabel : defaults.showStatusLabel,
    showBitrateTarget: typeof raw.showBitrateTarget === 'boolean' ? raw.showBitrateTarget : defaults.showBitrateTarget,
    autoHideSec:
      typeof raw.autoHideSec === 'number' && HUD_AUTO_HIDE_OPTIONS.includes(raw.autoHideSec)
        ? raw.autoHideSec
        : defaults.autoHideSec,
    lockPosition: typeof raw.lockPosition === 'boolean' ? raw.lockPosition : defaults.lockPosition,
    perfOverlayMode:
      typeof raw.perfOverlayMode === 'string' && VALID_PERF_MODES.has(raw.perfOverlayMode)
        ? raw.perfOverlayMode
        : defaults.perfOverlayMode,
    edgeMode,
    edgeDockIcon: edgeMode === 'icon',
    edgeAutoHide: edgeMode === 'autohide',
    stats: { ...defaults.stats },
    compactStats: { ...defaults.compactStats },
    buttonOrder: [],
    visibleButtons: { ...defaults.visibleButtons },
    compactButtons: { ...defaults.compactButtons },
  };

  if (raw.stats && typeof raw.stats === 'object') {
    for (const id of ALL_STAT_IDS) {
      if (typeof raw.stats[id] === 'boolean') {
        out.stats[id] = raw.stats[id];
      }
    }
  }

  if (raw.compactStats && typeof raw.compactStats === 'object' && !Array.isArray(raw.compactStats)) {
    for (const id of ALL_STAT_IDS) {
      if (typeof raw.compactStats[id] === 'boolean') {
        out.compactStats[id] = raw.compactStats[id];
      }
    }
  }

  const seen = new Set();
  if (Array.isArray(raw.buttonOrder)) {
    for (const id of raw.buttonOrder) {
      if (ALL_BUTTON_IDS.includes(id) && !seen.has(id)) {
        seen.add(id);
        out.buttonOrder.push(id);
      }
    }
  }
  for (const id of ALL_BUTTON_IDS) {
    if (!seen.has(id)) {
      out.buttonOrder.push(id);
    }
  }

  if (raw.visibleButtons && typeof raw.visibleButtons === 'object') {
    for (const id of ALL_BUTTON_IDS) {
      if (typeof raw.visibleButtons[id] === 'boolean') {
        out.visibleButtons[id] = raw.visibleButtons[id];
      }
    }
  }

  if (raw.compactButtons && typeof raw.compactButtons === 'object' && !Array.isArray(raw.compactButtons)) {
    for (const id of ALL_BUTTON_IDS) {
      if (typeof raw.compactButtons[id] === 'boolean') {
        out.compactButtons[id] = raw.compactButtons[id];
      }
    }
  } else {
    if (raw.visibleButtons && typeof raw.visibleButtons === 'object') {
      if (typeof raw.visibleButtons.customButtons === 'boolean') {
        out.compactButtons.customButtons = raw.visibleButtons.customButtons;
        out.compactButtons.customButtonsDock = raw.visibleButtons.customButtons;
      }
      if (typeof raw.visibleButtons.softKeyboard === 'boolean') {
        out.compactButtons.softKeyboard = raw.visibleButtons.softKeyboard;
      }
    }
    out.compactButtons.disconnect = true;
  }

  return out;
}

export function loadHudConfig(
  storage = typeof localStorage !== 'undefined' ? localStorage : null,
  { isTouch = false } = {}
) {
  if (!storage) return createDefaultHudConfig({ isTouch });
  try {
    const raw = storage.getItem(HUD_CONFIG_STORAGE_KEY);
    if (!raw) return createDefaultHudConfig({ isTouch });
    return normalizeHudConfig(JSON.parse(raw), { isTouch });
  } catch (_) {
    return createDefaultHudConfig({ isTouch });
  }
}

export function saveHudConfig(config, storage = typeof localStorage !== 'undefined' ? localStorage : null) {
  if (!storage) return;
  try {
    const normalized = normalizeHudConfig(config);
    storage.setItem(HUD_CONFIG_STORAGE_KEY, JSON.stringify(normalized));
  } catch (_) {}
}

const BUILTIN_HUD_PRESET_I18N = Object.fromEntries(HUD_PRESETS.map((p) => [p.id, p.i18nKey]));

export function createDefaultHudPresets() {
  return HUD_PRESETS.map((preset) => ({
    id: preset.id,
    name: '',
    i18nKey: preset.i18nKey,
    builtin: true,
    config: preset.build(),
  }));
}

export function normalizeHudPresets(raw) {
  if (!Array.isArray(raw)) return [];
  const seen = new Set();
  const out = [];
  for (const item of raw) {
    if (!item || typeof item !== 'object') continue;
    const id = String(item.id || '').trim();
    if (!id || seen.has(id)) continue;
    const builtin = Boolean(item.builtin);
    const name = String(item.name || '').trim().slice(0, 32);
    const i18nKey =
      typeof item.i18nKey === 'string' && item.i18nKey.trim()
        ? item.i18nKey.trim()
        : builtin && BUILTIN_HUD_PRESET_I18N[id]
          ? BUILTIN_HUD_PRESET_I18N[id]
          : '';
    if (!name && !i18nKey) continue;
    seen.add(id);
    out.push({
      id,
      name,
      i18nKey,
      builtin,
      config: normalizeHudConfig(item.config || {}),
    });
    if (out.length >= 20) break;
  }
  return out;
}

export function loadHudPresets(storage = typeof localStorage !== 'undefined' ? localStorage : null) {
  if (!storage) return createDefaultHudPresets();
  try {
    const raw = storage.getItem(HUD_PRESETS_STORAGE_KEY);
    if (raw === null) return createDefaultHudPresets();
    const parsed = JSON.parse(raw);
    if (Array.isArray(parsed)) return normalizeHudPresets(parsed);
  } catch (_) {}
  return createDefaultHudPresets();
}

export function saveHudPresets(presets, storage = typeof localStorage !== 'undefined' ? localStorage : null) {
  if (!storage) return false;
  try {
    storage.setItem(HUD_PRESETS_STORAGE_KEY, JSON.stringify(normalizeHudPresets(presets)));
    return true;
  } catch (_) {
    return false;
  }
}

export function createHudPresetFromConfig(name, config) {
  const cleanName = String(name || '').trim().slice(0, 32);
  if (!cleanName) return null;
  return {
    id: `hud_custom_${Date.now().toString(36)}_${Math.random().toString(36).slice(2, 6)}`,
    name: cleanName,
    i18nKey: '',
    builtin: false,
    config: normalizeHudConfig(config),
  };
}

export function updateHudPreset(presets, id, { name = undefined, config = undefined } = {}) {
  const list = Array.isArray(presets) ? presets : [];
  return list.map((preset) => {
    if (!preset || preset.id !== id) return preset;
    const nextName = name !== undefined ? String(name || '').trim().slice(0, 32) : preset.name;
    const overwrite = Boolean(config && typeof config === 'object');
    return {
      ...preset,
      name: name !== undefined ? nextName || preset.name : preset.name,
      // An overwritten factory preset now holds the user's own settings, behavior included.
      builtin: overwrite ? false : preset.builtin,
      config: overwrite ? normalizeHudConfig(config) : preset.config,
    };
  });
}

export function deleteHudPreset(presets, id) {
  return (Array.isArray(presets) ? presets : []).filter((p) => p && p.id !== id);
}

export function restoreDefaultHudPresets(presets = []) {
  const defaults = createDefaultHudPresets();
  const defaultIds = new Set(defaults.map((p) => p.id));
  const custom = normalizeHudPresets(presets).filter((p) => !p.builtin && !defaultIds.has(p.id));
  return [...defaults, ...custom];
}

/** Presets saved by the user also carry toolbar behavior; factory presets leave it alone. */
function presetOwnsBehavior(preset) {
  return Boolean(preset && typeof preset === 'object' && preset.config && preset.builtin === false);
}

export function applyHudPreset(target, presetOrId, { includeTheme = false, presets = null } = {}) {
  let next = null;
  if (presetOrId && typeof presetOrId === 'object') {
    if (typeof presetOrId.build === 'function') {
      next = presetOrId.build();
    } else if (presetOrId.config && typeof presetOrId.config === 'object') {
      next = normalizeHudConfig(presetOrId.config);
    }
  } else {
    const fromCustomList = Array.isArray(presets) ? presets.find((p) => p && p.id === presetOrId) : null;
    if (fromCustomList) {
      next =
        typeof fromCustomList.build === 'function'
          ? fromCustomList.build()
          : normalizeHudConfig(fromCustomList.config);
    } else {
      const builtin = HUD_PRESETS.find((p) => p.id === presetOrId);
      if (builtin) next = builtin.build();
    }
  }
  if (!next) return false;
  const source =
    presetOrId && typeof presetOrId === 'object'
      ? presetOrId
      : Array.isArray(presets)
        ? presets.find((p) => p && p.id === presetOrId)
        : null;
  target.scale = next.scale;
  target.opacity = next.opacity;
  target.hoverOpaque = next.hoverOpaque;
  target.showGrip = next.showGrip;
  target.showStatusDot = next.showStatusDot;
  target.showStatusLabel = next.showStatusLabel;
  target.showBitrateTarget = next.showBitrateTarget;
  if (includeTheme || presetOwnsBehavior(source)) {
    target.autoHideSec = next.autoHideSec;
    target.lockPosition = next.lockPosition;
    setHudEdgeMode(target, getHudEdgeMode(next));
  }
  if (includeTheme) {
    target.perfOverlayMode = next.perfOverlayMode;
    setHudPanelBlur(target, next.panelBlur);
    target.panelOpacity = next.panelOpacity;
    target.accentTheme = next.accentTheme;
    target.customAccent = next.customAccent;
  }
  if (!target.stats || typeof target.stats !== 'object') {
    target.stats = {};
  }
  for (const id of ALL_STAT_IDS) {
    target.stats[id] = next.stats[id];
  }
  if (!target.compactStats || typeof target.compactStats !== 'object') {
    target.compactStats = {};
  }
  for (const id of ALL_STAT_IDS) {
    target.compactStats[id] = next.compactStats[id];
  }
  target.buttonOrder.splice(0, target.buttonOrder.length, ...next.buttonOrder);
  if (!target.visibleButtons || typeof target.visibleButtons !== 'object') {
    target.visibleButtons = {};
  }
  for (const id of ALL_BUTTON_IDS) {
    target.visibleButtons[id] = next.visibleButtons[id];
  }
  if (!target.compactButtons || typeof target.compactButtons !== 'object') {
    target.compactButtons = {};
  }
  for (const id of ALL_BUTTON_IDS) {
    target.compactButtons[id] = next.compactButtons[id];
  }
  return true;
}

const HUD_PRESET_SNAPSHOTS = HUD_PRESETS.map((preset) => ({
  id: preset.id,
  config: preset.build(),
}));

export function findActiveHudPresetId(config, presets = null) {
  if (!config || typeof config !== 'object') return '';
  const snapshots = Array.isArray(presets) ? presets : HUD_PRESET_SNAPSHOTS;
  for (const snap of snapshots) {
    const p = snap?.config;
    if (!p) continue;
    if (
      Math.abs(Number(config.scale) - Number(p.scale)) >= 0.005 ||
      Math.abs(Number(config.opacity) - Number(p.opacity)) >= 0.005 ||
      Boolean(config.hoverOpaque) !== Boolean(p.hoverOpaque) ||
      Boolean(config.showGrip) !== Boolean(p.showGrip) ||
      Boolean(config.showStatusDot) !== Boolean(p.showStatusDot) ||
      Boolean(config.showStatusLabel) !== Boolean(p.showStatusLabel) ||
      Boolean(config.showBitrateTarget) !== Boolean(p.showBitrateTarget)
    ) {
      continue;
    }
    if (
      presetOwnsBehavior(snap) &&
      (Number(config.autoHideSec || 0) !== Number(p.autoHideSec || 0) ||
        Boolean(config.lockPosition) !== Boolean(p.lockPosition) ||
        getHudEdgeMode(config) !== getHudEdgeMode(p) ||
        String(config.buttonOrder) !== String(p.buttonOrder))
    ) {
      continue;
    }
    const statsMatch = HUD_STAT_ITEMS.every(
      (item) => Boolean(config.stats?.[item.id]) === Boolean(p.stats?.[item.id])
    );
    if (!statsMatch) continue;
    if (config.compactStats && typeof config.compactStats === 'object') {
      const compactStatsMatch = HUD_STAT_ITEMS.every(
        (item) => Boolean(config.compactStats[item.id]) === Boolean(p.compactStats?.[item.id])
      );
      if (!compactStatsMatch) continue;
    }
    const buttonsMatch = HUD_BUTTON_ITEMS.every(
      (item) => Boolean(config.visibleButtons?.[item.id]) === Boolean(p.visibleButtons?.[item.id])
    );
    if (!buttonsMatch) continue;
    if (config.compactButtons && typeof config.compactButtons === 'object') {
      const compactButtonsMatch = HUD_BUTTON_ITEMS.every(
        (item) => Boolean(config.compactButtons[item.id]) === Boolean(p.compactButtons?.[item.id])
      );
      if (!compactButtonsMatch) continue;
    }
    return snap.id;
  }
  return '';
}

export function moveHudButton(config, buttonId, delta) {
  if (!config || !Array.isArray(config.buttonOrder)) return false;
  const idx = config.buttonOrder.indexOf(buttonId);
  if (idx < 0) return false;
  const nextIdx = idx + delta;
  if (nextIdx < 0 || nextIdx >= config.buttonOrder.length) return false;
  const [item] = config.buttonOrder.splice(idx, 1);
  config.buttonOrder.splice(nextIdx, 0, item);
  return true;
}

export function moveHudButtonToIndex(config, buttonId, targetIndex) {
  if (!config || !Array.isArray(config.buttonOrder)) return false;
  const idx = config.buttonOrder.indexOf(buttonId);
  if (idx < 0) return false;
  const clamped = Math.max(0, Math.min(config.buttonOrder.length - 1, Math.trunc(targetIndex)));
  if (idx === clamped) return false;
  const [item] = config.buttonOrder.splice(idx, 1);
  config.buttonOrder.splice(clamped, 0, item);
  return true;
}

export function hasAnyVisibleStat(config, mode = 'expanded') {
  if (!config || typeof config !== 'object') return false;
  const map = mode === 'compact' ? config.compactStats || config.stats : config.stats;
  if (!map || typeof map !== 'object') return false;
  return ALL_STAT_IDS.some((id) => Boolean(map[id]));
}

export function getVisibleHudButtons(config, mode = 'expanded') {
  const order = Array.isArray(config?.buttonOrder) ? config.buttonOrder : [];
  const map = mode === 'compact' ? config?.compactButtons : config?.visibleButtons;
  return order.filter((id) => Boolean(map?.[id]));
}

function finiteOrZero(val) {
  const n = Number(val);
  return Number.isFinite(n) ? n : 0;
}

export function formatHudStats(stats = {}, liveBitrateMbps = 0) {
  const fps = Math.round(finiteOrZero(stats.fps));
  const bitrateMbps = finiteOrZero(stats.bitrateMbps);
  const liveBitrate = Math.round(finiteOrZero(liveBitrateMbps));
  const rttMs = finiteOrZero(stats.rttMs);
  const decodeMs = finiteOrZero(stats.decodeMs);
  const lossPct = finiteOrZero(stats.lossPct);
  return {
    fps: String(fps),
    bitrate: bitrateMbps.toFixed(1),
    bitrateTarget: String(liveBitrate),
    rttCompact: rttMs.toFixed(0),
    rttExpanded: rttMs.toFixed(1),
    decode: decodeMs.toFixed(1),
    loss: lossPct.toFixed(1),
  };
}
