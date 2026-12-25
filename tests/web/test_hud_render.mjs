import assert from 'node:assert/strict';
import test, { after, before } from 'node:test';
import { HUD_BUTTON_ITEMS, createDefaultHudConfig } from '../../src_assets/common/assets/web/play/hud_config.js';
import { describeHudAction, isHudActionAvailable } from '../../src_assets/common/assets/web/play/hud_actions.js';
import {
  createDefaultPlayForm,
  createInitialStats,
} from '../../src_assets/common/assets/web/play/play_settings.js';
import { createComponentRenderer, createHudBarProps } from './helpers/render.mjs';

let renderer;
before(async () => {
  renderer = await createComponentRenderer();
});
after(async () => {
  await renderer?.close();
});

function configShowing(ids, mode = 'expanded') {
  const cfg = createDefaultHudConfig();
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
