import assert from 'node:assert/strict';
import test from 'node:test';
import {
  HUD_AUTO_HIDE_OPTIONS,
  HUD_BUTTON_ITEMS,
  HUD_CONFIG_STORAGE_KEY,
  HUD_EDGE_MODE_OPTIONS,
  HUD_OPACITY_MAX,
  HUD_OPACITY_MIN,
  HUD_PRESETS,
  HUD_PRESETS_STORAGE_KEY,
  HUD_SCALE_MAX,
  HUD_SCALE_MIN,
  HUD_STAT_ITEMS,
  PANEL_BLUR_MAX,
  PANEL_BLUR_MIN,
  PANEL_OPACITY_MAX,
  PANEL_OPACITY_MIN,
  PLAY_ACCENT_THEMES,
  applyHudPreset,
  buildPlayThemeVars,
  createDefaultHudConfig,
  createDefaultHudPresets,
  createHudPresetFromConfig,
  deleteHudPreset,
  findActiveHudPresetId,
  formatHudStats,
  getHudEdgeMode,
  getVisibleHudButtons,
  hasAnyVisibleStat,
  loadHudConfig,
  loadHudPresets,
  moveHudButton,
  moveHudButtonToIndex,
  normalizeHudConfig,
  resolveAccentHex,
  restoreDefaultHudPresets,
  saveHudConfig,
  saveHudPresets,
  setHudEdgeMode,
  updateHudPreset,
} from '../../src_assets/common/assets/web/play/hud_config.js';

function createMemoryStorage() {
  const map = new Map();
  return {
    getItem: (k) => (map.has(k) ? map.get(k) : null),
    setItem: (k, v) => map.set(k, String(v)),
    removeItem: (k) => map.delete(k),
  };
}

const fullConfig = () => HUD_PRESETS.find((p) => p.id === 'full').build();

test('default config includes all stats, buttons, and theme defaults', () => {
  assert.equal(HUD_CONFIG_STORAGE_KEY, 'mizar.play.hudConfig.v1');
  const cfg = createDefaultHudConfig();
  assert.equal(cfg.scale, 1.0);
  assert.equal(cfg.opacity, 0.95);
  assert.equal(cfg.panelOpacity, 0.82);
  assert.equal(cfg.panelBlur, 0);
  assert.equal(cfg.accentTheme, 'violet');
  assert.equal(cfg.customAccent, '#7c5cff');
  assert.equal(cfg.hoverOpaque, true);
  assert.equal('backdropBlur' in cfg, false);
  assert.equal(cfg.edgeMode, 'icon');
  assert.equal(cfg.showGrip, false);
  assert.equal(cfg.showStatusDot, true);
  assert.equal(cfg.showStatusLabel, true);
  assert.deepEqual(getVisibleHudButtons(cfg), ['fullscreen', 'muteAudio', 'pointerLock', 'fileTransfer', 'disconnect']);
  assert.deepEqual(getVisibleHudButtons(cfg, 'compact'), ['muteAudio', 'disconnect']);
  assert.equal(cfg.showBitrateTarget, true);
  assert.equal(cfg.buttonOrder.length, HUD_BUTTON_ITEMS.length);
  assert.equal(Object.keys(cfg.stats).length, HUD_STAT_ITEMS.length);
  assert.equal(hasAnyVisibleStat(cfg), true);
});

test('normalizeHudConfig clamps numeric fields, validates accent hex, deduplicates and merges buttons', () => {
  const normalized = normalizeHudConfig({
    scale: 99,
    opacity: 0.01,
    panelOpacity: 5.0,
    panelBlur: 999,
    accentTheme: 'custom',
    customAccent: '#14B8A6',
    hoverOpaque: false,
    showGrip: false,
    stats: { fps: false, unknownStat: true },
    buttonOrder: ['disconnect', 'fullscreen', 'disconnect', 'nonexistent'],
    visibleButtons: { fullscreen: false, perfOverlay: true },
  });
  assert.equal(normalized.scale, HUD_SCALE_MAX);
  assert.equal(normalized.opacity, HUD_OPACITY_MIN);
  assert.equal(normalized.panelOpacity, PANEL_OPACITY_MAX);
  assert.equal(normalized.panelBlur, PANEL_BLUR_MAX);
  assert.equal(normalized.accentTheme, 'custom');
  assert.equal(normalized.customAccent, '#14b8a6');
  assert.equal(normalized.hoverOpaque, false);
  assert.equal('backdropBlur' in normalized, false);
  // Legacy backdropBlur migration: false -> panelBlur 0, true without panelBlur -> 16
  assert.equal(normalizeHudConfig({ backdropBlur: false, panelBlur: 20 }).panelBlur, 0);
  assert.equal(normalizeHudConfig({ backdropBlur: true }).panelBlur, 16);
  assert.equal(normalized.showGrip, false);
  assert.equal(normalized.stats.fps, false);
  assert.equal(normalized.stats.rtt, true);
  assert.equal('unknownStat' in normalized.stats, false);
  assert.equal(normalized.buttonOrder[0], 'disconnect');
  assert.equal(normalized.buttonOrder[1], 'fullscreen');
  assert.equal(normalized.buttonOrder.length, HUD_BUTTON_ITEMS.length);
  assert.equal(normalized.buttonOrder.includes('nonexistent'), false);
  assert.equal(normalized.visibleButtons.fullscreen, false);
  assert.equal(normalized.visibleButtons.perfOverlay, true);

  const clampedLow = normalizeHudConfig({
    scale: 0.1,
    opacity: 5.0,
    panelOpacity: -1,
    panelBlur: -5,
    accentTheme: 'invalid_theme',
    customAccent: 'javascript:alert(1)',
  });
  assert.equal(clampedLow.scale, HUD_SCALE_MIN);
  assert.equal(clampedLow.opacity, HUD_OPACITY_MAX);
  assert.equal(clampedLow.panelOpacity, PANEL_OPACITY_MIN);
  assert.equal(clampedLow.panelBlur, PANEL_BLUR_MIN);
  assert.equal(clampedLow.accentTheme, 'violet');
  assert.equal(clampedLow.customAccent, '#7c5cff');
});

test('resolveAccentHex and buildPlayThemeVars guard against NaN and invalid CSS input', () => {
  assert.equal(resolveAccentHex({ accentTheme: 'teal' }), '#14b8a6');
  assert.equal(resolveAccentHex({ accentTheme: 'custom', customAccent: '#ABCDEF' }), '#abcdef');
  assert.equal(
    resolveAccentHex({ accentTheme: 'custom', customAccent: 'red; background:url(x)' }),
    PLAY_ACCENT_THEMES[0].hex
  );

  const dirtyVars = buildPlayThemeVars({
    panelOpacity: Number.NaN,
    panelBlur: 'not-a-number',
    accentTheme: 'custom',
    customAccent: 'evil()',
    backdropBlur: true,
  });
  for (const [k, v] of Object.entries(dirtyVars)) {
    assert.equal(v.includes('NaN'), false, `CSS var ${k} must not contain NaN: ${v}`);
    assert.equal(v.includes('evil'), false, `CSS var ${k} must not allow CSS injection: ${v}`);
  }
  assert.equal(dirtyVars['--play-surface-drawer'], 'rgba(18, 18, 22, 0.82)');
  assert.equal(dirtyVars['--play-blur-drawer'], 'blur(16px) saturate(155%)');

  const noBlurVars = buildPlayThemeVars({ backdropBlur: false, panelBlur: 20, panelOpacity: 0.82 });
  const blurVars = buildPlayThemeVars({ backdropBlur: true, panelBlur: 20, panelOpacity: 0.82 });
  assert.equal(noBlurVars['--play-blur-drawer'], 'none');
  assert.equal(noBlurVars['--play-blur-panel'], 'none');
  assert.equal(noBlurVars['--play-blur-bar'], 'none');
  assert.equal(noBlurVars['--play-blur-subtle'], 'none');
  const parseAlpha = (rgba) => Number(rgba.match(/rgba\([^,]+,[^,]+,[^,]+,\s*([0-9.]+)\)/)?.[1]);
  assert.ok(
    parseAlpha(noBlurVars['--play-surface-drawer']) > parseAlpha(blurVars['--play-surface-drawer']),
    'backdropBlur=false must boost --play-surface-drawer alpha'
  );
  assert.ok(
    parseAlpha(noBlurVars['--play-surface-panel']) > parseAlpha(blurVars['--play-surface-panel']),
    'backdropBlur=false must boost --play-surface-panel alpha'
  );
  assert.ok(
    parseAlpha(noBlurVars['--play-surface-bar']) > parseAlpha(blurVars['--play-surface-bar']),
    'backdropBlur=false must boost --play-surface-bar alpha'
  );

  const lightAccentVars = buildPlayThemeVars({ accentTheme: 'mono' });
  assert.equal(lightAccentVars['--play-accent-fg'], '#111216');
});

test('applyHudPreset preserves reactivity references and respects includeTheme for panelBlur', () => {
  const cfg = createDefaultHudConfig();
  cfg.panelOpacity = 0.5;
  cfg.panelBlur = 8;
  cfg.accentTheme = 'rose';
  const orderRef = cfg.buttonOrder;
  const statsRef = cfg.stats;
  const buttonsRef = cfg.visibleButtons;

  for (const preset of HUD_PRESETS) {
    assert.equal(applyHudPreset(cfg, preset.id), true);
    assert.equal(cfg.buttonOrder, orderRef);
    assert.equal(cfg.stats, statsRef);
    assert.equal(cfg.visibleButtons, buttonsRef);
    assert.equal(cfg.buttonOrder.length, HUD_BUTTON_ITEMS.length);
    // includeTheme=false must preserve user's visual theme settings including panelBlur
    assert.equal(cfg.panelOpacity, 0.5);
    assert.equal(cfg.panelBlur, 8);
    assert.equal(cfg.accentTheme, 'rose');
  }

  assert.equal(applyHudPreset(cfg, 'buttons_only'), true);
  assert.equal(hasAnyVisibleStat(cfg), false);

  assert.equal(applyHudPreset(cfg, 'full', { includeTheme: true }), true);
  assert.equal(cfg.panelOpacity, 0.82);
  assert.equal(cfg.panelBlur, 0);
  assert.equal('backdropBlur' in cfg, false);
  assert.equal(cfg.accentTheme, 'violet');

  assert.equal(applyHudPreset(cfg, 'unknown_preset'), false);
});

test('moveHudButton reorders buttons within bounds', () => {
  const cfg = createDefaultHudConfig();
  const first = cfg.buttonOrder[0];
  const second = cfg.buttonOrder[1];
  const last = cfg.buttonOrder[cfg.buttonOrder.length - 1];

  assert.equal(moveHudButton(cfg, first, -1), false);
  assert.equal(moveHudButton(cfg, last, 1), false);
  assert.equal(moveHudButton(cfg, first, 1), true);
  assert.equal(cfg.buttonOrder[0], second);
  assert.equal(cfg.buttonOrder[1], first);
  assert.equal(moveHudButton(cfg, first, -1), true);
  assert.equal(cfg.buttonOrder[0], first);
});

test('persistence round-trip and corrupt localStorage recovery', () => {
  const storage = createMemoryStorage();
  const cfg = createDefaultHudConfig();
  cfg.scale = 1.2;
  cfg.opacity = 0.55;
  cfg.panelOpacity = 0.65;
  cfg.panelBlur = 12;
  cfg.accentTheme = 'emerald';
  cfg.stats.resolution = true;
  cfg.visibleButtons.perfOverlay = true;
  moveHudButton(cfg, 'disconnect', -2);
  saveHudConfig(cfg, storage);

  const loaded = loadHudConfig(storage);
  assert.equal(loaded.scale, 1.2);
  assert.equal(loaded.opacity, 0.55);
  assert.equal(loaded.panelOpacity, 0.65);
  assert.equal(loaded.panelBlur, 12);
  assert.equal(loaded.accentTheme, 'emerald');
  assert.equal(loaded.stats.resolution, true);
  assert.equal(loaded.visibleButtons.perfOverlay, true);
  assert.deepEqual(loaded.buttonOrder, cfg.buttonOrder);

  storage.setItem(HUD_CONFIG_STORAGE_KEY, '{corrupt json');
  const recovered = loadHudConfig(storage);
  assert.deepEqual(recovered, createDefaultHudConfig());
});

test('formatHudStats formats normal, boundary, and non-finite stat samples cleanly', () => {
  const sample = formatHudStats(
    { fps: 120, bitrateMbps: 24.8, rttMs: 99.6, decodeMs: 14.2, lossPct: 12.5 },
    20
  );
  assert.deepEqual(sample, {
    fps: '120',
    bitrate: '24.8',
    bitrateTarget: '20',
    rttCompact: '100',
    rttExpanded: '99.6',
    decode: '14.2',
    loss: '12.5',
  });

  // Non-finite values format safely to zero
  assert.deepEqual(
    formatHudStats(
      { fps: NaN, bitrateMbps: Infinity, rttMs: undefined, decodeMs: null, lossPct: NaN },
      NaN
    ),
    {
      fps: '0',
      bitrate: '0.0',
      bitrateTarget: '0',
      rttCompact: '0',
      rttExpanded: '0.0',
      decode: '0.0',
      loss: '0.0',
    }
  );
});

test('autoHideSec, edgeDockIcon, edgeAutoHide, touch defaults, mobile preset, and moveHudButtonToIndex work cleanly', () => {
  const desktop = createDefaultHudConfig();
  assert.equal(desktop.autoHideSec, 0);
  assert.equal(desktop.edgeDockIcon, true);
  assert.equal(desktop.edgeAutoHide, false);
  assert.equal(desktop.visibleButtons.pointerLock, true);
  assert.equal(desktop.visibleButtons.renderer, false);
  assert.deepEqual(HUD_AUTO_HIDE_OPTIONS, [0, 5, 10, 15]);

  const touch = createDefaultHudConfig({ isTouch: true });
  for (const mode of ['expanded', 'compact']) {
    assert.deepEqual(getVisibleHudButtons(touch, mode), ['softKeyboard', 'muteAudio', 'disconnect']);
  }
  assert.equal(touch.edgeDockIcon, true);
  assert.equal(touch.edgeAutoHide, false);
  assert.equal(touch.autoHideSec, 0);

  const storage = createMemoryStorage();
  const touchLoadedEmpty = loadHudConfig(storage, { isTouch: true });
  assert.deepEqual(touchLoadedEmpty, touch);

  const normalizedValid = normalizeHudConfig({ autoHideSec: 10, edgeDockIcon: false, edgeAutoHide: true });
  assert.equal(normalizedValid.autoHideSec, 10);
  assert.equal(normalizedValid.edgeDockIcon, false);
  assert.equal(normalizedValid.edgeAutoHide, true);
  assert.equal(getHudEdgeMode(normalizedValid), 'autohide');

  // Legacy configs with both flags enabled normalize cleanly to mutually exclusive autohide mode
  const normalizedBoth = normalizeHudConfig({ edgeDockIcon: true, edgeAutoHide: true });
  assert.equal(normalizedBoth.edgeDockIcon, false);
  assert.equal(normalizedBoth.edgeAutoHide, true);
  assert.equal(getHudEdgeMode(normalizedBoth), 'autohide');

  // Edge mode helper switches cleanly across off / icon / autohide
  assert.deepEqual(
    HUD_EDGE_MODE_OPTIONS.map((m) => m.id),
    ['off', 'icon', 'autohide']
  );
  const edgeCfg = createDefaultHudConfig();
  assert.equal(getHudEdgeMode(edgeCfg), 'icon');
  assert.equal(setHudEdgeMode(edgeCfg, 'off'), true);
  assert.equal(edgeCfg.edgeDockIcon, false);
  assert.equal(edgeCfg.edgeAutoHide, false);
  assert.equal(getHudEdgeMode(edgeCfg), 'off');
  assert.equal(setHudEdgeMode(edgeCfg, 'autohide'), true);
  assert.equal(edgeCfg.edgeDockIcon, false);
  assert.equal(edgeCfg.edgeAutoHide, true);
  assert.equal(getHudEdgeMode(edgeCfg), 'autohide');
  assert.equal(setHudEdgeMode(edgeCfg, 'icon'), true);
  assert.equal(edgeCfg.edgeDockIcon, true);
  assert.equal(edgeCfg.edgeAutoHide, false);
  assert.equal(setHudEdgeMode(edgeCfg, 'invalid'), false);

  const normalizedInvalid = normalizeHudConfig({ autoHideSec: 7, edgeDockIcon: 'yes', edgeAutoHide: 'true' });
  assert.equal(normalizedInvalid.autoHideSec, 0);
  assert.equal(normalizedInvalid.edgeDockIcon, true);
  assert.equal(normalizedInvalid.edgeAutoHide, false);

  // Mobile preset exists and applies cleanly
  assert.ok(HUD_PRESETS.some((p) => p.id === 'mobile'));
  const target = createDefaultHudConfig();
  target.autoHideSec = 15;
  setHudEdgeMode(target, 'autohide');
  assert.equal(applyHudPreset(target, 'mobile'), true);
  assert.equal(target.visibleButtons.pointerLock, false);
  assert.equal(target.visibleButtons.softKeyboard, true);
  assert.equal(target.autoHideSec, 15); // includeTheme=false preserves user's autoHideSec
  assert.equal(target.edgeDockIcon, false); // includeTheme=false preserves mutual exclusivity
  assert.equal(target.edgeAutoHide, true); // includeTheme=false preserves user's edgeAutoHide
  assert.equal(applyHudPreset(target, 'full', { includeTheme: true }), true);
  assert.equal(target.autoHideSec, 0);
  assert.equal(target.edgeDockIcon, true);
  assert.equal(target.edgeAutoHide, false);

  // moveHudButtonToIndex reorders accurately and clamps bounds
  const orderCfg = createDefaultHudConfig();
  const lastIdx = orderCfg.buttonOrder.length - 1;
  assert.equal(moveHudButtonToIndex(orderCfg, 'disconnect', 0), true);
  assert.equal(orderCfg.buttonOrder[0], 'disconnect');
  assert.equal(moveHudButtonToIndex(orderCfg, 'disconnect', 0), false);
  assert.equal(moveHudButtonToIndex(orderCfg, 'disconnect', 999), true);
  assert.equal(orderCfg.buttonOrder[lastIdx], 'disconnect');
  assert.equal(moveHudButtonToIndex(orderCfg, 'nonexistent', 2), false);

  // Lock position and objective perf overlay mode normalize cleanly
  const defCfg = createDefaultHudConfig();
  assert.equal(defCfg.lockPosition, false);
  assert.equal(defCfg.perfOverlayMode, 'graph');

  const normPerf = normalizeHudConfig({
    lockPosition: true,
    perfOverlayMode: 'detail',
  });
  assert.equal(normPerf.lockPosition, true);
  assert.equal(normPerf.perfOverlayMode, 'detail');

  const normInvalidPerf = normalizeHudConfig({
    lockPosition: 'yes',
    perfOverlayMode: 'bogus',
  });
  assert.equal(normInvalidPerf.lockPosition, false);
  assert.equal(normInvalidPerf.perfOverlayMode, 'graph');
});

test('compactStats, compactButtons, presets, migration, reactivity, and visibility helpers work cleanly', () => {
  // HUD_BUTTON_ITEMS compactDefaultVisible metadata
  const compactDefaultIds = HUD_BUTTON_ITEMS.filter((b) => b.compactDefaultVisible).map((b) => b.id);
  assert.deepEqual(compactDefaultIds.sort(), ['customButtons', 'customButtonsDock', 'disconnect', 'softKeyboard']);
  for (const item of HUD_BUTTON_ITEMS) {
    assert.equal(typeof item.compactDefaultVisible, 'boolean');
  }

  // Defaults for desktop & touch stay quiet: one live number, details one tap away
  for (const isTouch of [false, true]) {
    const cfg = createDefaultHudConfig({ isTouch });
    for (const map of [cfg.stats, cfg.compactStats]) {
      assert.deepEqual(HUD_STAT_ITEMS.filter((s) => map[s.id]).map((s) => s.id), ['rtt']);
    }
  }

  // Every preset defines valid compactStats & compactButtons with disconnect=true
  for (const preset of HUD_PRESETS) {
    const built = preset.build();
    assert.equal(Object.keys(built.compactStats).length, HUD_STAT_ITEMS.length);
    assert.equal(Object.keys(built.compactButtons).length, HUD_BUTTON_ITEMS.length);
    assert.equal(built.compactButtons.disconnect, true, `${preset.id} must keep compactButtons.disconnect=true`);
    assert.equal(findActiveHudPresetId(built), preset.id);
  }

  const byId = Object.fromEntries(HUD_PRESETS.map((p) => [p.id, p.build()]));
  assert.equal(hasAnyVisibleStat(byId.buttons_only, 'compact'), false);
  assert.deepEqual(
    HUD_STAT_ITEMS.filter((s) => byId.minimal.compactStats[s.id]).map((s) => s.id),
    ['fps', 'rtt']
  );
  assert.deepEqual(getVisibleHudButtons(byId.minimal, 'compact'), ['muteAudio', 'disconnect']);
  assert.deepEqual(
    HUD_STAT_ITEMS.filter((s) => byId.office.compactStats[s.id]).map((s) => s.id),
    ['fps', 'rtt']
  );
  assert.deepEqual(getVisibleHudButtons(byId.office, 'compact'), ['muteAudio', 'disconnect']);
  assert.deepEqual(
    HUD_STAT_ITEMS.filter((s) => byId.gaming.compactStats[s.id]).map((s) => s.id),
    ['fps', 'rtt', 'loss']
  );
  assert.deepEqual(getVisibleHudButtons(byId.gaming, 'compact'), ['muteAudio', 'disconnect']);

  // normalizeHudConfig explicit compactStats / compactButtons & invalid filtering
  const normalizedExplicit = normalizeHudConfig({
    compactStats: { fps: false, codec: true, bogusStat: true, rtt: 'yes' },
    compactButtons: { fullscreen: true, disconnect: false, bogusBtn: true, softKeyboard: 'no' },
  });
  assert.equal(normalizedExplicit.compactStats.fps, false);
  assert.equal(normalizedExplicit.compactStats.codec, true);
  assert.equal(normalizedExplicit.compactStats.rtt, true); // invalid type falls back to default
  assert.equal('bogusStat' in normalizedExplicit.compactStats, false);
  assert.equal(normalizedExplicit.compactButtons.fullscreen, true);
  assert.equal(normalizedExplicit.compactButtons.disconnect, false);
  assert.equal(normalizedExplicit.compactButtons.softKeyboard, true); // invalid type falls back to default
  assert.equal('bogusBtn' in normalizedExplicit.compactButtons, false);

  // Legacy migration when compactButtons is absent: preserves customButtons/softKeyboard and keeps disconnect=true
  const migratedLegacy = normalizeHudConfig({
    visibleButtons: {
      customButtons: false,
      softKeyboard: false,
      disconnect: false,
      fullscreen: true,
    },
  });
  assert.equal(migratedLegacy.compactButtons.customButtons, false);
  assert.equal(migratedLegacy.compactButtons.customButtonsDock, false);
  assert.equal(migratedLegacy.compactButtons.softKeyboard, false);
  assert.equal(migratedLegacy.compactButtons.disconnect, true);
  assert.equal(migratedLegacy.compactButtons.fullscreen, false);

  // applyHudPreset mutates compactStats & compactButtons IN PLACE, and creates them if missing
  const reactive = createDefaultHudConfig();
  const compactStatsRef = reactive.compactStats;
  const compactButtonsRef = reactive.compactButtons;
  assert.equal(applyHudPreset(reactive, 'gaming'), true);
  assert.equal(reactive.compactStats, compactStatsRef);
  assert.equal(reactive.compactButtons, compactButtonsRef);
  assert.equal(reactive.compactStats.loss, true);
  assert.equal(reactive.compactButtons.muteAudio, true);
  assert.equal(findActiveHudPresetId(reactive), 'gaming');

  // Mutating compactStats or compactButtons breaks active preset match
  reactive.compactStats.loss = false;
  assert.equal(findActiveHudPresetId(reactive), '');
  reactive.compactStats.loss = true;
  assert.equal(findActiveHudPresetId(reactive), 'gaming');
  reactive.compactButtons.fullscreen = true;
  assert.equal(findActiveHudPresetId(reactive), '');

  // Legacy target without compactStats/compactButtons gets them created by applyHudPreset
  const legacyTarget = fullConfig();
  delete legacyTarget.compactStats;
  delete legacyTarget.compactButtons;
  assert.equal(findActiveHudPresetId(legacyTarget), 'full');
  assert.equal(applyHudPreset(legacyTarget, 'office'), true);
  assert.equal(legacyTarget.compactStats.fps, true);
  assert.equal(legacyTarget.compactStats.bitrate, false);
  assert.equal(legacyTarget.compactButtons.muteAudio, true);
  assert.equal(legacyTarget.compactButtons.disconnect, true);

  // hasAnyVisibleStat(cfg, 'compact') checks compactStats and falls back to stats if absent
  const splitCfg = fullConfig();
  for (const item of HUD_STAT_ITEMS) {
    splitCfg.compactStats[item.id] = false;
  }
  assert.equal(hasAnyVisibleStat(splitCfg), true);
  assert.equal(hasAnyVisibleStat(splitCfg, 'expanded'), true);
  assert.equal(hasAnyVisibleStat(splitCfg, 'compact'), false);
  delete splitCfg.compactStats;
  assert.equal(hasAnyVisibleStat(splitCfg, 'compact'), true);

  // getVisibleHudButtons respects buttonOrder and mode
  const orderCfg = fullConfig();
  moveHudButtonToIndex(orderCfg, 'disconnect', 0);
  const expandedBtns = getVisibleHudButtons(orderCfg);
  const compactBtns = getVisibleHudButtons(orderCfg, 'compact');
  assert.equal(expandedBtns[0], 'disconnect');
  assert.deepEqual(compactBtns, ['disconnect', 'softKeyboard', 'customButtons', 'customButtonsDock']);
  assert.deepEqual(getVisibleHudButtons(null, 'compact'), []);

  // Persistence round-trip preserves compactStats and compactButtons
  const storage = createMemoryStorage();
  const saved = createDefaultHudConfig();
  saved.compactStats.codec = true;
  saved.compactStats.bitrate = false;
  saved.compactButtons.muteAudio = true;
  saved.compactButtons.softKeyboard = false;
  saveHudConfig(saved, storage);
  const reloaded = loadHudConfig(storage);
  assert.deepEqual(reloaded.compactStats, saved.compactStats);
  assert.deepEqual(reloaded.compactButtons, saved.compactButtons);
});

test('editable HUD presets support create, rename, overwrite, delete, empty persistence, and restore defaults', () => {
  const storage = createMemoryStorage();
  let list = loadHudPresets(storage);
  assert.equal(list.length, HUD_PRESETS.length);
  assert.equal(list[0].id, 'standard');
  assert.equal(list[0].i18nKey, 'play.hud_preset_standard');

  // Create custom HUD preset from current config
  const customCfg = createDefaultHudConfig();
  customCfg.scale = 1.2;
  customCfg.opacity = 0.6;
  customCfg.stats.decode = true;
  const created = createHudPresetFromConfig('Stream Lab', customCfg);
  assert.ok(created && created.name === 'Stream Lab' && !created.builtin);
  list = [...list, created];

  // Rename and overwrite a built-in HUD preset
  const editedCfg = createDefaultHudConfig();
  editedCfg.scale = 0.8;
  editedCfg.opacity = 0.5;
  list = updateHudPreset(list, 'office', { name: 'My Office', config: editedCfg });
  const office = list.find((p) => p.id === 'office');
  assert.equal(office?.name, 'My Office');
  assert.equal(office?.config.scale, 0.8);

  // Applying and matching against editable list works
  const target = createDefaultHudConfig();
  assert.equal(applyHudPreset(target, office), true);
  assert.equal(target.scale, 0.8);
  assert.equal(findActiveHudPresetId(target, list), 'office');
  assert.equal(applyHudPreset(target, created.id, { presets: list }), true);
  assert.equal(target.scale, 1.2);
  assert.equal(findActiveHudPresetId(target, list), created.id);

  // Delete a built-in preset & persist
  list = deleteHudPreset(list, 'minimal');
  assert.equal(saveHudPresets(list, storage), true);
  assert.ok(storage.getItem(HUD_PRESETS_STORAGE_KEY));
  const reloaded = loadHudPresets(storage);
  assert.equal(reloaded.some((p) => p.id === 'minimal'), false);
  assert.equal(reloaded.find((p) => p.id === 'office')?.name, 'My Office');

  // Restore defaults brings back factory built-ins while keeping custom presets
  const restored = restoreDefaultHudPresets(reloaded);
  assert.equal(restored.some((p) => p.id === 'minimal'), true);
  assert.equal(restored.find((p) => p.id === 'office')?.name, '');
  assert.equal(restored.find((p) => p.id === 'office')?.config.scale, 0.95);
  assert.equal(restored.some((p) => p.id === created.id && p.name === 'Stream Lab'), true);

  // Deleting all presets persists empty list
  saveHudPresets([], storage);
  assert.deepEqual(loadHudPresets(storage), []);
});

test('user-saved HUD presets restore toolbar behavior while factory presets and global appearance stay untouched', () => {
  const saved = createDefaultHudConfig();
  saved.autoHideSec = 10;
  saved.lockPosition = true;
  setHudEdgeMode(saved, 'autohide');
  saved.accentTheme = 'rose';
  saved.buttonOrder.reverse();
  const mine = createHudPresetFromConfig('Mine', saved);

  const target = createDefaultHudConfig();
  target.accentTheme = 'teal';
  assert.equal(findActiveHudPresetId(target, [mine]), '', 'differing behavior must not be reported as active');
  assert.equal(applyHudPreset(target, mine), true);
  assert.equal(target.autoHideSec, 10);
  assert.equal(target.lockPosition, true);
  assert.equal(target.edgeAutoHide, true);
  assert.deepEqual(target.buttonOrder, saved.buttonOrder);
  assert.equal(target.accentTheme, 'teal');
  assert.equal(findActiveHudPresetId(target, [mine]), mine.id);

  // Factory presets keep the user's behavior; overwriting one turns it into a user preset
  const factory = loadHudPresets(createMemoryStorage());
  applyHudPreset(target, 'office', { presets: factory });
  assert.equal(target.autoHideSec, 10);
  assert.equal(findActiveHudPresetId(target, factory), 'office');
  const overwritten = updateHudPreset(factory, 'office', { config: target });
  const fresh = createDefaultHudConfig();
  applyHudPreset(fresh, 'office', { presets: overwritten });
  assert.equal(fresh.autoHideSec, 10);
  assert.equal(updateHudPreset(factory, 'office', { name: 'Renamed' }).find((p) => p.id === 'office').builtin, true);
});

test('layouts saved before the quiet default load exactly as they were', () => {
  const { showStatusLabel, ...legacy } = fullConfig();
  assert.equal(showStatusLabel, false);
  legacy.buttonOrder.reverse();
  legacy.scale = 0.9;
  legacy.panelOpacity = 0.8;

  const storage = createMemoryStorage();
  storage.setItem(HUD_CONFIG_STORAGE_KEY, JSON.stringify(legacy));
  for (const isTouch of [false, true]) {
    assert.deepEqual(loadHudConfig(storage, { isTouch }), { ...legacy, showStatusLabel: false });
  }

  // Fields missing from even older configs are filled from the original defaults, not the new ones.
  const older = normalizeHudConfig({ scale: 1.1 });
  assert.equal(older.showGrip, true);
  assert.equal(getVisibleHudButtons(older).length, getVisibleHudButtons(fullConfig()).length);
  assert.equal(older.stats.fps, true);
});
