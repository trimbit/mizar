import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { after, before, test } from 'node:test';
import { WEB_DIR, createComponentRenderer } from './helpers/render.mjs';
import { layoutText } from '../../src_assets/common/assets/web/play/custom_buttons_text.js';
import { createDefaultHudConfig } from '../../src_assets/common/assets/web/play/hud_config.js';
import {
  bitrateAt,
  bitrateMarks,
  bitratePosition,
  createDefaultPlayForm,
  normalizeScenePresets,
  pickReconnectSettings,
} from '../../src_assets/common/assets/web/play/play_settings.js';

const PLAY_DIR = path.join(WEB_DIR, 'play');
const count = (html, needle) => html.split(needle).length - 1;
const readLocale = (locale) =>
  JSON.parse(fs.readFileSync(path.join(WEB_DIR, `public/assets/locale/${locale}.json`), 'utf8')).play;

let renderer;
before(async () => {
  renderer = await createComponentRenderer();
});
after(() => renderer.close());

function renderSettings(tab, overrides = {}) {
  const form = { ...createDefaultPlayForm({}), ...overrides.form };
  return renderer.render('PlayQuickSettingsDrawer.vue', {
    open: true,
    initialTab: tab,
    hudState: 'expanded',
    hudConfig: createDefaultHudConfig(),
    customButtonsState: { enabled: false, globalOpacity: 0.9, profiles: [], activeProfileId: '' },
    serverConfig: { platform: 'macos', micEnabled: true, displays: [], capabilities: { virtualDisplay: true } },
    negotiated: { requested: pickReconnectSettings(form) },
    streaming: true,
    hasVirtualDisplay: true,
    ...overrides,
    form,
  });
}

test('player text uses only the shared sizes and three weights', () => {
  const offenders = [];
  for (const file of fs.readdirSync(PLAY_DIR).filter((name) => /\.(vue|css)$/.test(name))) {
    const src = fs.readFileSync(path.join(PLAY_DIR, file), 'utf8');
    for (const [decl, value] of src.matchAll(/font-size:\s*([^;]+);/g)) {
      if (!/^(calc\()?var\(--play-(font|hud)[\w-]*\)( \* var\(--hud-scale, 1\)\))?$|^inherit$/.test(value)) offenders.push(`${file}: ${decl}`);
    }
    for (const [decl, value] of src.matchAll(/font-weight:\s*([^;]+);/g)) {
      if (!/^(400|500|600|inherit)$/.test(value)) offenders.push(`${file}: ${decl}`);
    }
  }
  assert.deepEqual(offenders, []);
});

test('panels always have a height limit, or their content cannot be scrolled', () => {
  // A dragged drawer is positioned with `bottom: auto`; without a limit it grows past a landscape phone screen.
  for (const file of ['PlayDrawer.vue', 'PlayHudPopovers.vue']) {
    const src = fs.readFileSync(path.join(PLAY_DIR, file), 'utf8');
    assert.match(src, /max-height:/, file);
    assert.doesNotMatch(src, /max-height:\s*none/, file);
  }
});

test('Chinese and English texts cover the same keys', () => {
  const [zh, en] = [readLocale('zh'), readLocale('en')];
  assert.deepEqual(Object.keys(zh).filter((key) => !(key in en)), []);
  assert.deepEqual(Object.keys(en).filter((key) => !(key in zh)), []);
});

test('host actions that interrupt someone are red and state their consequence', async () => {
  const html = await renderSettings('host');
  const zh = readLocale('zh');
  for (const [action, hint] of [
    ['destroy_virtual_btn', 'destroy_virtual_hint'],
    ['action_lock_screen', 'lock_screen_hint'],
    ['action_sleep_display', 'sleep_display_hint'],
    ['sleep_host_btn', 'sleep_host_hint'],
    ['disconnect_btn', 'disconnect_hint'],
    ['disconnect_all_btn', 'disconnect_all_note'],
  ]) {
    assert.match(html, new RegExp(`play-ui-btn-danger"[^>]*>\\s*${zh[action]}\\s*<`), action);
    assert.ok(html.includes(zh[hint]), hint);
  }
});

test('only leaving the stream with a mouse skips the confirmation', () => {
  const src = fs.readFileSync(path.join(PLAY_DIR, 'PlayQuickSettingsDrawer.vue'), 'utf8');
  const rows = [...src.matchAll(/<PlayDangerRow[\s\S]*?\/>/g)].map(([row]) => row);
  const optional = rows.filter((row) => row.includes(':confirm='));
  assert.equal(rows.length, 6);
  assert.equal(optional.length, 1);
  assert.match(optional[0], /:confirm="isCoarsePointer"[\s\S]*emit\('disconnect'\)/);
});

test('mouse modes explain themselves and gaming mode rules out the local cursor', async () => {
  const zh = readLocale('zh');
  const desktop = await renderSettings('input');
  assert.ok(desktop.includes(zh.mouse_desktop_hint) && desktop.includes(zh.mouse_gaming_hint));
  assert.ok(!desktop.includes(zh.cursor_local_gaming_hint));
  const gaming = await renderSettings('input', { form: { mouseMode: 'gaming' } });
  assert.ok(gaming.includes(zh.cursor_local_gaming_hint));
});

test('bitrate is one slider plus an exact value, without presets', async () => {
  const html = await renderer.render('PlayBitrateControl.vue', { modelValue: 33, minMbps: 1, maxMbps: 500 });
  assert.equal(count(html, '<input'), 2);
  assert.equal(count(html, '<button'), 0);
  assert.match(html, /value="33"/);

});

test('the bitrate slider has evenly spaced marks and reaches every whole Mbps', () => {
  assert.deepEqual(bitrateMarks(1, 500), [1, 20, 50, 100, 200, 500]);
  assert.deepEqual(bitrateMarks(1, 40), [1, 20, 40]);
  assert.deepEqual(bitrateMarks(1, 22), [1, 22], 'no mark right next to the end');
  assert.deepEqual(bitrateMarks(5, 5), [5]);
  for (const [min, max] of [[1, 500], [2, 150], [5, 5]]) {
    const marks = bitrateMarks(min, max);
    marks.forEach((mark, i) => assert.equal(bitratePosition(marks, mark), marks.length > 1 ? i / (marks.length - 1) : 0));
    for (let mbps = min; mbps <= max; mbps += 1) assert.equal(bitrateAt(marks, bitratePosition(marks, mbps)), mbps);
  }
  // Up to 100 Mbps the pointer moves by at most 1 Mbps per pixel of the 252 px the thumb can travel.
  const marks = bitrateMarks(1, 500);
  for (let px = 0; px < 151; px += 1) assert.ok(bitrateAt(marks, (px + 1) / 252) - bitrateAt(marks, px / 252) <= 1, `${px}px`);
});

test('fitting once stays available next to following the window', async () => {
  const zh = readLocale('zh');
  for (const followWindow of [false, true]) {
    const html = await renderer.render('PlayResolutionPicker.vue', {
      currentResolution: { width: 1920, height: 1080 },
      windowResolution: { width: 1440, height: 900 },
      followWindow,
    });
    assert.ok(html.includes(zh.fit_window_now), `fit button, follow=${followWindow}`);
    assert.match(html, new RegExp(`role="switch"[^>]*aria-checked="${followWindow}"`));
  }
});

test('HUD resolution popover exposes the same HiDPI scale control as in-stream settings', async () => {
  const zh = readLocale('zh');
  const baseProps = {
    activePopover: 'resolution',
    status: { tone: 'ok', labelKey: 'play.status_smooth', hintKey: '' },
    statValues: { fps: '60', bitrate: '20', rttExpanded: '2', decode: '1', loss: '0' },
    hudState: 'expanded',
    form: createDefaultPlayForm({}),
    currentStreamResolution: { width: 2560, height: 1440 },
    windowResolution: { width: 1440, height: 900 },
    canResizeActiveDisplay: true,
    liveScale: 1.5,
    liveLogicalPreview: { width: 1706, height: 960 },
    isMacHost: true,
  };

  const withHidpi = await renderer.render('PlayHudPopovers.vue', {
    ...baseProps,
    serverConfig: { platform: 'macos', capabilities: { hidpiScale: true } },
  });
  assert.ok(withHidpi.includes(zh.scale), 'resolution popover renders HiDPI scale label');
  assert.ok(withHidpi.includes('1.5×'), 'resolution popover shows active scale value');
  assert.ok(withHidpi.includes('1706×960'), 'resolution popover shows logical resolution preview');
  assert.match(withHidpi, /role="radio"[^>]*aria-checked="true"[^>]*>\s*1\.5×\s*</);

  const locked = await renderer.render('PlayHudPopovers.vue', {
    ...baseProps,
    canResizeActiveDisplay: false,
    serverConfig: { platform: 'macos', capabilities: { hidpiScale: true } },
  });
  assert.ok(locked.includes(zh.hidpi_virtual_only_hint), 'locked display shows virtual-only HiDPI hint');

  const withoutHidpi = await renderer.render('PlayHudPopovers.vue', {
    ...baseProps,
    serverConfig: { platform: 'linux', capabilities: { hidpiScale: false } },
  });
  assert.ok(!withoutHidpi.includes(zh.scale), 'resolution popover hides HiDPI when host lacks capability');
});

test('built-in presets saved under their old names are renamed, personal ones are left alone', () => {
  const patch = { resolution: '1920x1080' };
  const [builtin, personal] = normalizeScenePresets([
    { id: '1080p_60', name: '1080p*60Hz', builtin: true, patch },
    { id: 'mine', name: '720p*30Hz', builtin: false, patch },
  ]);
  assert.equal(builtin.name, '1080p 60Hz');
  assert.equal(personal.name, '720p*30Hz');
});

test('one sentence has no closing period, several sentences all have one', () => {
  const offenders = [];
  for (const locale of ['zh', 'en']) {
    for (const [key, text] of Object.entries(readLocale(locale))) {
      if (typeof text !== 'string') continue;
      const stops = (locale === 'zh' ? text.match(/。/g) : text.match(/\.(?=\s|$)/g))?.length ?? 0;
      const closed = /[。.]$/.test(text);
      const dataLine = key.startsWith('host_status') || key.includes('summary');
      if (stops === 1 && closed) offenders.push(`${locale}.${key}: period after a single sentence`);
      if (stops > 0 && !closed) offenders.push(`${locale}.${key}: last sentence is not closed`);
      if (/；|;|\.\.\.|「|」| — /.test(text)) offenders.push(`${locale}.${key}: other separators`);
      if (text.includes(' · ') && !dataLine) offenders.push(`${locale}.${key}: dot between clauses`);
    }
  }
  assert.deepEqual(offenders, []);
});

test('the renderer is a choice between two named renderers in both places', async () => {
  const drawer = await renderSettings('quality');
  assert.match(drawer, /视频渲染器/);
  assert.match(drawer, /浏览器原生/);
  assert.match(drawer, /WebGL2/);
  const connect = fs.readFileSync(path.join(PLAY_DIR, 'PlayConnectForm.vue'), 'utf8');
  assert.match(connect, /id="play-renderer"[\s\S]{0,120}playOptions\(\$t, 'renderer'\)/);
});

test('settings on the connect page are the same rows as on the settings page', () => {
  const connect = fs.readFileSync(path.join(PLAY_DIR, 'PlayConnectForm.vue'), 'utf8');
  const sections = connect.slice(connect.indexOf('data-section="video"'), connect.indexOf('</form>'));
  assert.equal(count(sections, 'data-section='), 6);
  assert.equal(count(sections, 'mz-field'), 0);
  // v-if would drop the fields of the other sections from the check the browser runs before connecting.
  assert.equal(count(connect, 'v-show="activeSection ==='), 7);
  assert.equal(count(connect, 'v-if="activeSection'), 0);
  for (const file of ['PlayFormSelect.vue', 'PlayFormSwitch.vue']) {
    assert.match(fs.readFileSync(path.join(PLAY_DIR, file), 'utf8'), /<PlayFormRow /, file);
  }
});

test('built-in layout texts have an English version and typed texts stay as they are', () => {
  const src = fs.readFileSync(path.join(PLAY_DIR, 'custom_buttons.js'), 'utf8').replace(/\/\*[\s\S]*?\*\/|^\s*\/\/.*$/gm, '');
  const seeds = new Set([...src.matchAll(/'([^'\n]*[\u4e00-\u9fff][^'\n]*)'/g)].map((m) => m[1]));
  assert.ok(seeds.size > 40);
  assert.deepEqual([...seeds].filter((text) => /[\u4e00-\u9fff]/.test(layoutText(text, 'en'))), []);
  assert.equal(layoutText('复制', 'zh'), '复制');
  assert.equal(layoutText('我的布局', 'en'), '我的布局');
  assert.equal(layoutText('移动 · 极简单手 (自定义)', 'en'), 'Mobile · One-handed (custom)');
  assert.equal(layoutText('', 'en'), '');
});
