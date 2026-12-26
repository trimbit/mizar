import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import test, { after, before } from 'node:test';
import { HUD_BUTTON_ITEMS, createDefaultHudConfig } from '../../src_assets/common/assets/web/play/hud_config.js';
import { describeHudAction, isHudActionAvailable, layoutHudActions } from '../../src_assets/common/assets/web/play/hud_actions.js';
import {
  createDefaultPlayForm,
  createInitialStats,
  pickReconnectSettings,
} from '../../src_assets/common/assets/web/play/play_settings.js';
import {
  STREAM_QUALITY_THRESHOLDS,
  describeStreamStatus,
} from '../../src_assets/common/assets/web/play/stream_quality.js';
import { WEB_DIR, createComponentRenderer, createHudBarProps } from './helpers/render.mjs';

let renderer;
before(async () => {
  renderer = await createComponentRenderer();
});
after(async () => {
  await renderer?.close();
});

function configShowing(ids, mode = 'expanded') {
  const cfg = createDefaultHudConfig();
  cfg.showStatusLabel = false;
  const map = mode === 'compact' ? cfg.compactButtons : cfg.visibleButtons;
  for (const item of HUD_BUTTON_ITEMS) map[item.id] = ids.includes(item.id);
  return cfg;
}

function renderBar(overrides = {}) {
  const { form, stats, hudConfig, ...rest } = overrides;
  return renderer.render(
    'PlayHudBar.vue',
    createHudBarProps({
      hudConfig: hudConfig || createDefaultHudConfig(),
      form: { ...createDefaultPlayForm({}), enableClipboard: true, ...form },
      stats: { ...createInitialStats(), ...stats },
      ...rest,
    })
  );
}

const count = (html, needle) => html.split(needle).length - 1;

test('without a picture the toolbar never says smooth and the stage explains why it is black', async () => {
  const labelled = createDefaultHudConfig();
  labelled.showStatusLabel = true;
  assert.match(await renderBar({ hudConfig: labelled }), /流畅/);
  const waitingBar = await renderBar({ hudConfig: labelled, awaitingPicture: true });
  assert.doesNotMatch(waitingBar, /流畅|dot-ok|tone-ok/);
  assert.match(waitingBar, /等待画面/);
  assert.equal(describeStreamStatus('connected', { level: 'good' }, { awaitingPicture: true }).tone, 'warn');
  assert.equal(describeStreamStatus('failed', null, { awaitingPicture: true }).labelKey, 'play.status_offline');

  const stage = (props) =>
    renderer.render('PlayStatusOverlays.vue', { reconnectState: { status: 'idle' }, connectionState: 'connected', ...props });
  assert.doesNotMatch(await stage({}), /play-picture-wait/);
  const waiting = await stage({ awaitingPicture: true });
  assert.match(waiting, /正在等待主机画面/);
  assert.doesNotMatch(waiting, /<button/);
  assert.match(await stage({ awaitingPicture: true, connectionState: 'connecting' }), /正在建立连接/);
  const overdue = await stage({ awaitingPicture: true, pictureOverdue: true });
  for (const text of ['屏幕录制权限', '休眠', '唤醒屏幕', '刷新画面', '断开连接']) assert.match(overdue, new RegExp(text));
  const lost = await stage({ awaitingPicture: true, connectionLost: true });
  assert.doesNotMatch(lost, /play-picture-wait/, 'the reconnect card replaces it');
});

test('every configurable toolbar action has one definition and an icon or text label', async () => {
  const { HUD_ACTION_ICONS } = await renderer.load('hud_action_icons.js');
  for (const item of HUD_BUTTON_ITEMS) {
    const action = describeHudAction(item.id, { form: {}, serverConfig: {} });
    assert.ok(action, `${item.id} must be described`);
    assert.ok(action.titleKey, `${item.id} must have a title`);
    assert.ok(action.text || HUD_ACTION_ICONS[action.icon], `${item.id} must be visible`);
  }
  assert.equal(describeHudAction('nonexistent', {}), null);
  assert.equal(describeHudAction('constructor', {}), null);
});

test('action availability follows clipboard, host capability and custom-button state', () => {
  const host = { serverConfig: { capabilities: { fileTransfer: true } }, form: { enableClipboard: true } };
  assert.equal(isHudActionAvailable('clipboard', host), true);
  assert.equal(isHudActionAvailable('fileTransfer', host), true);
  assert.equal(isHudActionAvailable('clipboard', { form: { enableClipboard: false } }), false);
  assert.equal(isHudActionAvailable('fileTransfer', { serverConfig: { capabilities: {} } }), false);
  assert.equal(isHudActionAvailable('customButtonsEdit', {}), false);
  assert.equal(isHudActionAvailable('customButtonsEdit', { customButtonsEnabled: true }), true);
});

test('expanded and compact bars render the same action through the same markup', async () => {
  for (const mode of ['expanded', 'compact']) {
    const html = await renderBar({
      hudState: mode,
      hudConfig: configShowing(['resolution', 'vkeys'], mode),
      stats: { videoWidth: 1920, videoHeight: 1080 },
    });
    assert.match(html, /分辨率: 1920×1080/, `${mode} must expose the live resolution control`);
    assert.match(html, /lucide-touchpad/, `${mode} must render the virtual-keys icon`);
  }
});

test('virtual key bar shows host-platform modifier labels', async () => {
  const mac = await renderBar({ hudKeysOpen: true });
  assert.ok(mac.includes('>⌘</button>') && !mac.includes('>Win</button>'));
  const win = await renderBar({ hudKeysOpen: true, serverConfig: { platform: 'windows', capabilities: {} } });
  assert.ok(win.includes('>Win</button>') && win.includes('>Ctrl</button>') && !win.includes('>⌘</button>'));
  assert.equal(count(await renderBar(), 'play-mbtn'), 0);
});

const ids = (actions) => actions.map((a) => a.id);

test('every available action is reachable exactly once, on the bar or in More', () => {
  const state = { form: { enableClipboard: true }, serverConfig: { capabilities: { fileTransfer: true } }, customButtonsEnabled: true };
  for (const mode of ['expanded', 'compact']) {
    for (const isTight of [false, true]) {
      for (const visible of [[], ['fullscreen', 'disconnect'], HUD_BUTTON_ITEMS.map((i) => i.id)]) {
        const layout = layoutHudActions(configShowing(visible, mode), { ...state, mode, isTight });
        const all = [...ids(layout.bar), ...ids(layout.pinned), ...ids(layout.more), ...ids(layout.chrome)];
        assert.equal(new Set(all).size, all.length, 'no action may appear twice');
        for (const item of HUD_BUTTON_ITEMS) assert.ok(all.includes(item.id), `${item.id} must stay reachable`);
        for (const id of ['more', 'settings', 'minimize', mode === 'compact' ? 'expand' : 'collapse']) {
          assert.ok(all.includes(id), `${id} must stay reachable`);
        }
      }
    }
  }
});

test('More and Disconnect are pinned last regardless of the saved button order', async () => {
  const hudConfig = configShowing(['disconnect', 'fullscreen', 'muteAudio']);
  hudConfig.buttonOrder.reverse();
  assert.deepEqual(ids(layoutHudActions(hudConfig, { isTight: false }).pinned), ['more', 'collapse', 'disconnect']);
  assert.deepEqual(ids(layoutHudActions(hudConfig, { isTight: true }).pinned), ['more', 'disconnect']);
  const html = await renderBar({ hudConfig, isCoarsePointer: true, windowSize: { width: 390, height: 844 } });
  const pinned = html.slice(html.indexOf('play-hud-pinned'));
  assert.match(pinned, /lucide-ellipsis/);
  assert.match(pinned, /play-hud-btn-danger/);
});

test('status explains a degraded stream and stays quiet when it is healthy', async () => {
  const healthy = await renderBar({ hudConfig: configShowing([]) });
  assert.match(healthy, /dot-ok/);
  assert.doesNotMatch(healthy, /play-hud-status-text/);

  const poor = await renderBar({ streamQuality: { level: 'poor', reason: 'latency', value: 380 }, hudConfig: Object.assign(configShowing([]), { stats: {} }) });
  assert.match(poor, /dot-err/);
  assert.match(poor, /延迟高 380 ms/);

  assert.match(await renderBar({ connectionState: 'disconnected' }), /重连中/);
  const labelled = createDefaultHudConfig();
  assert.match(await renderBar({ hudConfig: labelled }), /流畅/);
  assert.match(await renderer.render('PlayHudBar.vue', createHudBarProps({ hudConfig: labelled, form: createDefaultPlayForm({}), stats: createInitialStats() }), { locale: 'en' }), /Smooth/);

  // Someone who turned every status element off is not second-guessed.
  labelled.showStatusLabel = false;
  labelled.showStatusDot = false;
  assert.doesNotMatch(await renderBar({ hudConfig: labelled, streamQuality: { level: 'poor', reason: 'loss', value: 20 } }), /丢包 20/);
});

test('a HUD message can carry one action', async () => {
  const plain = await renderBar({ hudToast: '已取消本次修改' });
  assert.match(plain, /已取消本次修改/);
  assert.doesNotMatch(plain, /play-hud-toast-action/);
  const withAction = await renderBar({ hudToast: '已取消本次修改', hudToastAction: '恢复刚才的修改' });
  assert.match(withAction, /<button[^>]*play-hud-toast-action[^>]*>\s*恢复刚才的修改/);
});

test('every quality reason has a label and a hint in both languages', () => {
  for (const locale of ['zh', 'en']) {
    const { play } = JSON.parse(fs.readFileSync(path.join(WEB_DIR, `public/assets/locale/${locale}.json`), 'utf8'));
    for (const reason of Object.keys(STREAM_QUALITY_THRESHOLDS)) {
      const status = describeStreamStatus('connected', { level: 'fair', reason, value: 1 });
      for (const key of [status.labelKey, status.hintKey]) {
        assert.ok(play[key.replace('play.', '')], `${locale} is missing ${key}`);
      }
    }
  }
});

test('customizer lists every button once with a checkbox per form, Disconnect last and fixed', async () => {
  const config = createDefaultHudConfig();
  config.buttonOrder = ['disconnect', ...config.buttonOrder.filter((id) => id !== 'disconnect')];
  const html = await renderer.render('HudCustomizerBody.vue', { config, streaming: true, hudState: 'expanded' });
  for (const [label, expanded, compact] of [
    ['全屏', true, false],
    ['声音', true, true],
    ['分辨率', false, false],
  ]) {
    assert.match(html, new RegExp(`aria-checked="${expanded}" aria-label="${label} · 展开"`));
    assert.match(html, new RegExp(`aria-checked="${compact}" aria-label="${label} · 精简"`));
  }
  assert.equal(count(html, 'data-btn-id='), HUD_BUTTON_ITEMS.length - 1);
  assert.ok(html.indexOf('断开连接 · 展开') > html.lastIndexOf('data-btn-id='));
});

test('customizer preview is built from the same pieces as the toolbar', async () => {
  const html = await renderer.render('HudCustomizerBody.vue', { config: createDefaultHudConfig(), showPreview: true });
  const preview = html.slice(html.indexOf('hc-preview'), html.indexOf('play-ui-card'));
  assert.equal(count(preview, 'lucide-ellipsis-icon'), 2);
  assert.equal(count(preview, 'lucide-phone-off-icon'), 2);
  assert.match(preview, /inert/);
});

function createSettingsProps(tab, overrides = {}) {
  const form = createDefaultPlayForm({});
  return {
    open: true,
    initialTab: tab,
    form,
    hudState: 'expanded',
    hudConfig: createDefaultHudConfig(),
    customButtonsState: { enabled: false, globalOpacity: 0.9, profiles: [], activeProfileId: '' },
    serverConfig: { platform: 'macos', micEnabled: true, displays: [], capabilities: {} },
    negotiated: { requested: pickReconnectSettings(form) },
    ...overrides,
  };
}

test('toolbar speaker shows sound as off when the browser blocked it', async () => {
  const props = {
    hudConfig: configShowing(['muteAudio']),
    form: createDefaultPlayForm({}),
    stats: createInitialStats(),
  };
  const audible = await renderer.render('PlayHudBar.vue', createHudBarProps(props));
  const blocked = await renderer.render('PlayHudBar.vue', createHudBarProps({ ...props, autoplayMuted: true }));
  assert.match(audible, /aria-label="静音"/);
  assert.match(blocked, /aria-label="打开声音"/);
  assert.match(blocked, /lucide-volume-x/);
});

test('sound settings have exactly one mute control for the speaker and one for the microphone', async () => {
  const props = createSettingsProps('audio', { hasActiveMic: true });
  const html = await renderer.render('PlayQuickSettingsDrawer.vue', props);
  assert.equal(count(html, 'play-sound-toggle'), 2);
  assert.equal(count(html, 'aria-label="静音"'), 1);
  assert.equal(count(html, 'aria-label="静音麦克风"'), 1);
  assert.doesNotMatch(html, /立即重连/);
});

test('a setting that needs a reconnect offers it on every tab', async () => {
  for (const tab of ['media', 'audio', 'input', 'host']) {
    const props = createSettingsProps(tab);
    props.form.hostAudio = !props.form.hostAudio;
    assert.match(await renderer.render('PlayQuickSettingsDrawer.vue', props), /立即重连/, tab);
  }
});

test('a refused microphone is explained instead of nagging to reconnect', async () => {
  const props = createSettingsProps('audio', { micBlocked: true });
  props.form.enableMic = true;
  props.negotiated = { enableMic: false, requested: pickReconnectSettings(props.form) };
  const html = await renderer.render('PlayQuickSettingsDrawer.vue', props);
  assert.match(html, /无法打开麦克风/);
  assert.doesNotMatch(html, /立即重连/);
});

test('touchscreen settings are hidden on hardware without one', async () => {
  const desktop = await renderer.render('PlayQuickSettingsDrawer.vue', createSettingsProps('input'));
  const touch = await renderer.render(
    'PlayQuickSettingsDrawer.vue',
    createSettingsProps('input', { isCoarsePointer: true })
  );
  assert.doesNotMatch(desktop, /弹出软键盘/);
  assert.match(touch, /弹出软键盘/);
});
