import assert from 'node:assert/strict';
import test from 'node:test';

import {
  STREAM_PRESETS_STORAGE_KEY,
  createDefaultStreamPresets,
  createStreamPresetFromDraft,
  deleteStreamPreset,
  findMatchingStreamPreset,
  loadStreamPresets,
  makeBackup,
  presets,
  readBackup,
  restoreDefaultStreamPresets,
  saveStreamPresets,
  selectedPreset,
  undoStreamPresets,
  updateStreamPreset,
} from '../../src_assets/common/assets/web/admin/lib/configTools.ts';
import { defaultProfile, validProfile } from '../../src_assets/common/assets/web/admin/lib/deviceProfile.ts';
import { opaqueArea } from '../../src_assets/common/assets/web/admin/lib/coverImage.ts';
import { isOpenCommand, openCommand, opensApp } from '../../src_assets/common/assets/web/admin/lib/appCommand.ts';
import { clientKey, clientRows, groupBrowsers } from '../../src_assets/common/assets/web/admin/lib/browserClients.ts';
import { api, ApiError, browserKey } from '../../src_assets/common/assets/web/admin/lib/api.ts';

import {
  createMizarBridge,
  isNativeHost,
  normalizePermissionsPayload,
} from '../../src_assets/common/assets/web/admin/lib/mizarBridge.ts';
import {
  readRemoteSetupDeferred,
  REMOTE_SETUP_DEFERRED_KEY,
  resolveAdminGate,
  resolveLoginContext,
  sanitizeNextPath,
  setRemoteSetupDeferred,
} from '../../src_assets/common/assets/web/admin/lib/onboarding.ts';
import {
  matchRoute,
  normalizeAdminPath,
  routeToPath,
} from '../../src_assets/common/assets/web/admin/lib/router.ts';
import {
  buildConfigPayload,
  buildDefaultsMap,
  changesRequireRestart,
  countConfigChanges,
  isFieldVisible,
  pickEdits,
  restoreEdits,
} from '../../src_assets/common/assets/web/admin/lib/configSchema.ts';
import { encodeQrMatrix, qrToSvgData } from '../../src_assets/common/assets/web/admin/lib/qr.ts';
import {
  buildMoonlightUrl,
  detectLogLevel,
  filterLogs,
  formatUptime,
  parseLogPayload,
  sortEndpoints,
  validatePin,
} from '../../src_assets/common/assets/web/admin/lib/validators.ts';
import { detectInitialLocale, normalizeLocale } from '../../src_assets/common/assets/web/admin/i18n/index.ts';
import {
  formatDoctorTimestamp,
  localizeDoctorCategory,
  localizeDoctorCheck,
} from '../../src_assets/common/assets/web/admin/lib/doctorLocale.ts';

test('bridge detects browser fallback cleanly when __MIZAR__ is absent', async () => {
  assert.equal(isNativeHost({}), false);
  assert.equal(isNativeHost({ __MIZAR__: { isNative: false } }), false);

  const bridge = createMizarBridge({});
  assert.equal(bridge.isNative, false);
  assert.equal(bridge.platform, 'browser');
  assert.equal(bridge.webPort, null);
  assert.equal(await bridge.getHostState(), null);
  assert.equal(await bridge.getPermissions(), null);
  assert.equal(await bridge.getLoginItem(), null);
  assert.equal(await bridge.pickFile(), null);
  assert.equal(await bridge.pickDirectory(), null);
  assert.deepEqual(await bridge.getNetworkEndpoints(), []);
  assert.equal(await bridge.restartEngine(), false);
  assert.equal(await bridge.quitApp(), false);
});

test('bridge wraps native __MIZAR__ methods and events cleanly', async () => {
  let listener = null;
  const mockWin = {
    __MIZAR__: {
      isNative: true,
      platform: 'macos',
      shellVersion: '1.2.3',
      webPort: 47990,
      async getHostState() {
        return { running: true, phase: 'ready' };
      },
      async getPermissions() {
        return [
          { kind: 'screenRecording', granted: true },
          { kind: 'accessibility', status: 'denied' },
          { kind: 'systemAudio', status: 'authorized' },
          { kind: 'microphone', status: 'notDetermined' },
        ];
      },
      async getLoginItem() {
        return { enabled: true };
      },
      async setLoginItem(enabled) {
        return { enabled };
      },
      async pickFile() {
        return { path: '/Applications/Safari.app' };
      },
      async pickDirectory() {
        return { cancelled: true };
      },
      async exportDiagnostics() {
        return { saved: true, path: '/tmp/diag.json' };
      },
      async getNetworkEndpoints() {
        return { endpoints: [{ name: 'LAN', kind: 'lan', address: '192.168.1.10:47990', isPrimary: true }] };
      },
      async copyText() {
        return true;
      },
      async restartEngine() {
        return true;
      },
      onHostEvent(cb) {
        listener = cb;
        return () => {
          listener = null;
        };
      },
    },
  };

  assert.equal(isNativeHost(mockWin), true);
  const bridge = createMizarBridge(mockWin);
  assert.equal(bridge.isNative, true);
  assert.equal(bridge.shellVersion, '1.2.3');
  assert.equal(bridge.webPort, 47990);
  assert.deepEqual(await bridge.getHostState(), { running: true, phase: 'ready' });
  const perms = await bridge.getPermissions();
  assert.equal(perms.screenRecording, 'granted');
  assert.equal(perms.accessibility, 'denied');
  assert.equal(perms.systemAudio, 'granted');
  assert.equal(perms.microphone, 'unknown');
  assert.equal(await bridge.getLoginItem(), true);
  assert.equal(await bridge.setLoginItem(false), false);
  assert.equal(await bridge.pickFile(), '/Applications/Safari.app');
  assert.equal(await bridge.pickDirectory(), null);
  assert.deepEqual(await bridge.exportDiagnostics({ ok: true }), { saved: true, via: 'native', path: '/tmp/diag.json' });
  assert.equal((await bridge.getNetworkEndpoints()).length, 1);
  assert.equal(await bridge.copyText('hello'), true);
  assert.equal(await bridge.restartEngine(), true);

  const seen = [];
  const unsub = bridge.onHostEvent((e) => seen.push(e.type));
  listener({ type: 'permissionsChanged' });
  assert.deepEqual(seen, ['permissionsChanged']);
  unsub();
  listener({ type: 'ignored' });
  assert.deepEqual(seen, ['permissionsChanged']);
  bridge.dispose();
  assert.equal(listener, null);
});

test('normalizePermissionsPayload handles object map form', () => {
  const res = normalizePermissionsPayload({
    screenRecording: true,
    accessibility: false,
    systemAudio: { granted: true },
    microphone: { status: 'denied' },
  });
  assert.equal(res.screenRecording, 'granted');
  assert.equal(res.accessibility, 'denied');
  assert.equal(res.systemAudio, 'granted');
  assert.equal(res.microphone, 'denied');
});

test('router normalizes paths and maps legacy aliases', () => {
  assert.equal(normalizeAdminPath('/devices/?foo=bar#baz'), '/devices');
  assert.equal(matchRoute('/'), 'overview');
  assert.equal(matchRoute('/overview'), 'overview');
  assert.equal(matchRoute('/devices/'), 'devices');
  assert.equal(matchRoute('/pin'), 'devices');
  assert.equal(matchRoute('/clients'), 'devices');
  assert.equal(matchRoute('/apps'), 'apps');
  assert.equal(matchRoute('/featured'), 'apps');
  assert.equal(matchRoute('/config'), 'settings');
  assert.equal(matchRoute('/password'), 'settings');
  assert.equal(matchRoute('/troubleshooting'), 'diagnostics');
  assert.equal(matchRoute('/welcome'), 'setup');
  assert.equal(matchRoute('/login'), 'login');
  assert.equal(matchRoute('/unknown/path'), 'overview');
  assert.equal(routeToPath('diagnostics'), '/diagnostics');
  assert.equal(routeToPath('overview'), '/');
});

const SAMPLE_SCHEMA = {
  groups: [
    { id: 'general', order: 1 },
    { id: 'display', order: 2 },
    { id: 'transfer', order: 6 },
    { id: 'network', order: 7 },
  ],
  fields: [
    { key: 'sunshine_name', group: 'general', type: 'string', default: '', advanced: false, sensitive: false, requiresRestart: true, scope: 'all' },
    { key: 'virtual_display', group: 'display', type: 'bool', default: 'enabled', advanced: false, sensitive: false, requiresRestart: true, scope: 'all' },
    { key: 'virtual_display_scale', group: 'display', type: 'double', default: '1.0', advanced: false, sensitive: false, requiresRestart: true, scope: 'moonlight', dependsOn: { key: 'virtual_display', equals: 'enabled' } },
    { key: 'idle_fps_enabled', group: 'display', type: 'bool', default: 'enabled', advanced: false, sensitive: false, requiresRestart: true, scope: 'all' },
    { key: 'idle_stage2_fps', group: 'display', type: 'double', default: '0.25', advanced: false, sensitive: false, requiresRestart: true, scope: 'all', min: 0.1, max: 240, dependsOn: { key: 'idle_fps_enabled', equals: 'enabled' } },
    { key: 'web_file_transfer', group: 'transfer', type: 'bool', default: 'enabled', advanced: false, sensitive: false, requiresRestart: false, scope: 'play' },
    { key: 'web_file_transfer_dir', group: 'transfer', type: 'directory', default: '', advanced: false, sensitive: false, requiresRestart: false, scope: 'play', dependsOn: { key: 'web_file_transfer', equals: 'enabled' } },
    { key: 'port', group: 'network', type: 'int', default: '47989', advanced: false, sensitive: false, requiresRestart: true, scope: 'all' },
    { key: 'webrtc_port_range', group: 'network', type: 'port_range', default: '', advanced: true, sensitive: false, requiresRestart: true, scope: 'play' },
    { key: 'max_bitrate', group: 'encoding', type: 'int', default: '0', advanced: false, sensitive: false, requiresRestart: false, scope: 'all' },
    { key: 'webrtc_turn_password', group: 'network', type: 'password', default: '', advanced: true, sensitive: true, requiresRestart: true, scope: 'play' },
  ],
};

test('device profile validates whole display modes and retains explicit false overrides', async (t) => {
  const p = defaultProfile();
  assert.equal(validProfile(p), true);
  for (const edit of [{ width: 1920 }, { width: 1921, height: 1080 }, { fps: -1 }, { maxKbps: 1 }, { maxKbps: 900000 }]) {
    assert.equal(validProfile({ ...p, ...edit }), false);
  }
  const profile = { ...p, width: 2560, height: 1440, fps: 120, maxKbps: 40000, hostAudio: false, mouse: false };
  assert.equal(validProfile(profile), true);
  t.mock.method(globalThis, 'fetch', async (url, options) => {
    assert.equal(url, '/api/clients/update');
    assert.deepEqual(JSON.parse(options.body), { uuid: 'device-1', name: 'Desk', profile });
    return Response.json({ status: true });
  });
  await api.updateClient('device-1', 'Desk', profile);
});

test('a stale session selection never falls back to disconnecting everyone', async (t) => {
  const id = 'f49e3761-ff1f-4ea0-88b0-0f66b6fd3d07';
  const request = t.mock.method(globalThis, 'fetch', async (url, options) => {
    assert.equal(url, '/api/sessions/disconnect');
    assert.equal(options.method, 'POST');
    assert.equal(options.credentials, 'same-origin');
    assert.equal(options.headers.get('Content-Type'), 'application/json');
    assert.deepEqual(JSON.parse(options.body), { id });
    return Response.json({ error: 'Session already ended' }, { status: 404 });
  });
  await assert.rejects(api.disconnectSession(id), (error) => error instanceof ApiError && error.status === 404);
  assert.equal(request.mock.callCount(), 1);
});

test('portable settings exclude private fields and reject altered backups before applying anything', () => {
  const draft = { ...buildDefaultsMap(SAMPLE_SCHEMA), ...presets.game, sunshine_name: 'Mac', web_file_transfer_dir: '/tmp', webrtc_turn_password: '********' };
  assert.equal(selectedPreset(draft), 'game');
  assert.equal(selectedPreset({ ...draft, auto_fec: 'disabled' }), 'custom');
  const backup = makeBackup(SAMPLE_SCHEMA, draft);
  const values = readBackup(SAMPLE_SCHEMA, JSON.parse(JSON.stringify(backup)));
  assert.equal(values.max_bitrate, '40000');
  assert.equal(values.idle_fps_enabled, 'disabled');
  for (const key of ['webrtc_turn_password', 'web_file_transfer_dir', 'sunshine_name', 'global_prep_cmd', 'unknown']) {
    assert.equal(key in values, false);
    assert.throws(() => readBackup(SAMPLE_SCHEMA, { ...backup, settings: { ...values, [key]: 'injected' } }));
  }
  for (const invalid of [{ max_bitrate: '1e8' }, { webrtc_port_range: '50000-40000' }, { webrtc_port_range: '80-90' }, { virtual_display: 'sometimes' }]) {
    assert.throws(() => readBackup(SAMPLE_SCHEMA, { ...backup, settings: invalid }));
  }
});

test('editable admin streaming presets support create, rename, overwrite, delete, empty persistence, and restore defaults', () => {
  const map = new Map();
  const storage = {
    getItem: (k) => (map.has(k) ? map.get(k) : null),
    setItem: (k, v) => map.set(k, String(v)),
    removeItem: (k) => map.delete(k),
  };

  let list = loadStreamPresets(storage);
  assert.equal(list.length, createDefaultStreamPresets().length);
  assert.equal(list[0].id, 'game');

  const draft = {
    idle_fps_enabled: 'enabled',
    idle_stage2_fps: '0.5',
    max_bitrate: '60000',
    auto_bitrate: 'disabled',
    auto_fec: 'enabled',
    dscp_tagging: 'disabled',
  };
  const custom = createStreamPresetFromDraft('Studio LAN', draft);
  assert.ok(custom && custom.name === 'Studio LAN' && !custom.builtin);
  assert.equal(custom.values.max_bitrate, '60000');
  list = [...list, custom];
  assert.equal(findMatchingStreamPreset(draft, list)?.id, custom.id);

  // Rename and update a built-in preset from draft
  list = updateStreamPreset(list, 'game', { name: 'FPS Turbo', draft: { ...draft, idle_fps_enabled: 'disabled', max_bitrate: '100000' } });
  const game = list.find((p) => p.id === 'game');
  assert.equal(game?.name, 'FPS Turbo');
  assert.equal(game?.values.max_bitrate, '100000');
  assert.equal('idle_stage2_fps' in (game?.values ?? {}), false);

  // Delete a built-in preset and persist
  list = deleteStreamPreset(list, 'limited');
  assert.equal(saveStreamPresets(list, storage), true);
  assert.ok(storage.getItem(STREAM_PRESETS_STORAGE_KEY));
  const reloaded = loadStreamPresets(storage);
  assert.equal(reloaded.some((p) => p.id === 'limited'), false);
  assert.equal(reloaded.find((p) => p.id === 'game')?.name, 'FPS Turbo');

  // Restore defaults resets built-ins while keeping custom presets
  const restored = restoreDefaultStreamPresets(reloaded);
  assert.equal(restored.some((p) => p.id === 'limited'), true);
  assert.equal(restored.find((p) => p.id === 'game')?.name, '');
  assert.equal(restored.find((p) => p.id === 'game')?.values.max_bitrate, '40000');
  assert.equal(restored.some((p) => p.id === custom.id && p.name === 'Studio LAN'), true);

  // Deleting all presets persists empty list
  saveStreamPresets([], storage);
  assert.deepEqual(loadStreamPresets(storage), []);
});

test('undoing a preset change brings back that preset and keeps later changes to the others', () => {
  const start = createDefaultStreamPresets();
  const [first, second] = start;
  const ids = (list) => list.map((p) => p.id);

  const deleted = deleteStreamPreset(start, second.id);
  const added = { id: 'mine', name: 'Mine', values: { max_bitrate: '9000' } };
  const undone = undoStreamPresets([...deleted, added], start, deleted);
  assert.deepEqual(ids(undone), [...ids(start), 'mine'], 'the deleted preset returns to its place');

  const overwritten = updateStreamPreset(start, first.id, { values: { max_bitrate: '1' } });
  const renamedSince = updateStreamPreset(overwritten, second.id, { name: 'Renamed' });
  const restored = undoStreamPresets(renamedSince, start, overwritten);
  assert.deepEqual(restored[0], first);
  assert.equal(restored[1].name, 'Renamed');

  // Restoring the defaults brings back a preset the user had deleted. Undoing it removes that one again.
  const custom = [overwritten[0], ...start.slice(2), added];
  const defaults = restoreDefaultStreamPresets(custom);
  assert.deepEqual(undoStreamPresets(defaults, custom, defaults).map((p) => p.id).sort(), ids(custom).sort());
  assert.deepEqual(undoStreamPresets(defaults, custom, defaults).find((p) => p.id === first.id), overwritten[0]);
});

test('restoring defaults omits them because the core resets omitted settings', () => {
  const original = { web_file_transfer: 'disabled', max_bitrate: '15000' };
  assert.deepEqual(buildConfigPayload(buildDefaultsMap(SAMPLE_SCHEMA), original, SAMPLE_SCHEMA), {});
  assert.equal(matchRoute('/settings/network'), 'network');
  assert.equal(routeToPath('network'), '/settings/network');
});

test('schema-driven config payload omits defaults and round-trips stably', () => {
  const defaults = buildDefaultsMap(SAMPLE_SCHEMA);
  assert.deepEqual(buildConfigPayload({ ...defaults }, {}, SAMPLE_SCHEMA), {});

  const existing = {
    ...defaults,
    port: '48089',
    web_file_transfer_dir: '/Users/test/Downloads/Mizar',
    webrtc_turn_password: '********',
    webrtc_port_range: '48100-48120',
  };
  const saved = buildConfigPayload(existing, existing, SAMPLE_SCHEMA);
  const reloaded = { ...defaults, ...saved, web_file_transfer_dir: existing.web_file_transfer_dir };
  assert.deepEqual(reloaded, existing);
  assert.deepEqual(buildConfigPayload(reloaded, reloaded, SAMPLE_SCHEMA), saved);
  assert.equal(buildConfigPayload({ ...existing, web_file_transfer_dir: '' }, existing, SAMPLE_SCHEMA).web_file_transfer_dir, '');
});

test('unsaved settings survive the page being replaced and the config being loaded again', () => {
  const schema = {
    ...SAMPLE_SCHEMA,
    fields: [...SAMPLE_SCHEMA.fields, { key: 'global_prep_cmd', group: 'general', type: 'prep_cmds', default: '' }],
  };
  const saved = { port: '47989', global_prep_cmd: [{ do: 'a', undo: 'b' }], webrtc_turn_password: '********' };
  const page = restoreEdits(saved, {}, schema);
  assert.deepEqual(pickEdits({ ...page.draft, global_prep_cmd: page.prepCmds }, saved, schema), {});

  // The user edits two fields, then the login expires and the page is gone.
  page.draft.port = '48089';
  page.prepCmds.push({ do: 'c', undo: '' });
  const edits = pickEdits({ ...page.draft, global_prep_cmd: page.prepCmds }, saved, schema);
  assert.deepEqual(Object.keys(edits).sort(), ['global_prep_cmd', 'port']);

  // Meanwhile another field changed on the host. Only the edited fields differ from it afterwards.
  const newer = { ...saved, webrtc_port_range: '48100-48120' };
  const reopened = restoreEdits(newer, edits, schema);
  assert.equal(reopened.draft.port, '48089');
  assert.equal(reopened.draft.webrtc_port_range, '48100-48120');
  assert.deepEqual(reopened.prepCmds, [{ do: 'a', undo: 'b' }, { do: 'c', undo: '' }]);
  assert.deepEqual(pickEdits({ ...reopened.draft, global_prep_cmd: reopened.prepCmds }, newer, schema), edits);
});

test('schema-driven helpers preserve masked secrets, dependencies, and restart detection', () => {
  const defaults = buildDefaultsMap(SAMPLE_SCHEMA);
  const original = {
    sunshine_name: 'Mac Studio',
    webrtc_turn_password: '********',
    custom_future_key: 'keep-me',
    web_file_transfer_dir: '/Users/demo/Downloads',
  };
  const hotDraft = { ...defaults, ...original, max_bitrate: '60000' };
  assert.equal(countConfigChanges(hotDraft, original, SAMPLE_SCHEMA), 1);
  assert.equal(changesRequireRestart(hotDraft, original, SAMPLE_SCHEMA), false);

  const coldDraft = { ...hotDraft, port: '48089' };
  assert.equal(countConfigChanges(coldDraft, original, SAMPLE_SCHEMA), 2);
  assert.equal(changesRequireRestart(coldDraft, original, SAMPLE_SCHEMA), true);

  const payload = buildConfigPayload(coldDraft, original, SAMPLE_SCHEMA);
  assert.equal(payload.sunshine_name, 'Mac Studio');
  assert.equal(payload.webrtc_turn_password, '********');
  assert.equal(payload.custom_future_key, 'keep-me');
  assert.equal(payload.max_bitrate, '60000');
  assert.equal('web_file_transfer_dir' in payload, false);
  assert.equal('schema' in payload, false);

  const payloadChangedDir = buildConfigPayload({ ...coldDraft, web_file_transfer_dir: '/tmp/xfer' }, original, SAMPLE_SCHEMA);
  assert.equal(payloadChangedDir.web_file_transfer_dir, '/tmp/xfer');

  const scaleField = SAMPLE_SCHEMA.fields.find((f) => f.key === 'virtual_display_scale');
  assert.equal(isFieldVisible(scaleField, { virtual_display: 'enabled' }, defaults), true);
  assert.equal(isFieldVisible(scaleField, { virtual_display: 'disabled' }, defaults), false);
});

test('QR encoder emits valid finder patterns, timing patterns, and SVG path', () => {
  const url = 'https://192.168.1.42:47990/play';
  const qr = encodeQrMatrix(url);
  assert.equal(qr.size, 17 + 4 * qr.version);
  assert.ok(qr.version >= 2 && qr.version <= 10);

  // Verify all 3 finder pattern 7x7 outer borders & 3x3 centers
  const checkFinder = (ox, oy) => {
    for (let dy = 0; dy < 7; dy++) {
      for (let dx = 0; dx < 7; dx++) {
        const expected = dx === 0 || dx === 6 || dy === 0 || dy === 6 || (dx >= 2 && dx <= 4 && dy >= 2 && dy <= 4);
        assert.equal(qr.modules[oy + dy][ox + dx], expected, `Finder mismatch at (${ox + dx}, ${oy + dy})`);
      }
    }
  };
  checkFinder(0, 0);
  checkFinder(qr.size - 7, 0);
  checkFinder(0, qr.size - 7);

  // Dark module invariant
  assert.equal(qr.modules[4 * qr.version + 9][8], true);

  // Timing pattern alternation
  for (let i = 8; i < qr.size - 8; i++) {
    assert.equal(qr.modules[6][i], i % 2 === 0);
    assert.equal(qr.modules[i][6], i % 2 === 0);
  }

  const svg = qrToSvgData(url, 4);
  assert.equal(svg.viewBox, `0 0 ${qr.size + 8} ${qr.size + 8}`);
  assert.ok(svg.path.startsWith('M'));
  assert.ok(svg.path.length > 100);
});

test('log filters combine host-local minutes, modules and severity', () => {
  const id = '1408007b-0c1f-4c34-905b-cca217541970';
  const { lines } = parseLogPayload({ lines: [
    '[2026-12-21 23:59:59.124]: Warning: [stream] session=' + id + ' late frame',
    '[2026-12-22 00:00:01.123]: Error: WebRTC [other-123] late frame',
    '[2026-12-22 00:01:09.200]: Info: [stream] session=42 ended',
    'Info: no timestamp',
  ] });
  assert.equal(lines[2].module, 'stream');
  assert.equal(filterLogs(lines, 'WARN', 'LATE', { module: 'stream', until: '2026-12-21T23:59' }).length, 1);
  assert.deepEqual(filterLogs(lines, 'ALL', '', { from: '2026-12-22T00:00', until: '2026-12-22T00:00' }), [lines[1]]);
  assert.deepEqual(filterLogs(lines, 'ALL', '', { module: 'stream' }), [lines[0], lines[2]]);
});

test('validators handle PIN, logs, uptime, endpoints, and locale', () => {
  assert.deepEqual(validatePin('1234'), { valid: true, pin: '1234' });
  assert.equal(validatePin('123').valid, false);
  assert.equal(validatePin('12a4').valid, false);

  assert.equal(formatUptime(45, 'en'), '45s');
  assert.equal(formatUptime(125, 'zh'), '2分钟 5秒');
  assert.equal(formatUptime(90000, 'en'), '1d 1h');
  assert.equal(formatUptime(null, 'en'), '—');

  assert.equal(detectLogLevel('[2026-01-01] Error: boom'), 'ERROR');
  assert.equal(detectLogLevel('[2026-01-01] Warning: care'), 'WARN');
  assert.equal(detectLogLevel('[2026-01-01] Debug: trace'), 'DEBUG');
  assert.equal(detectLogLevel('[2026-01-01] Info: ok'), 'INFO');

  const parsedJson = parseLogPayload({ logPath: '/tmp/mizar.log', lines: ['Info: start', 'Error: fail', 'Warning: slow'] });
  assert.equal(parsedJson.logPath, '/tmp/mizar.log');
  assert.equal(filterLogs(parsedJson.lines, 'ERROR', '').length, 1);
  assert.equal(filterLogs(parsedJson.lines, 'ALL', 'slow').length, 1);

  const parsedText = parseLogPayload('Info: a\nWarning: b\n');
  assert.equal(parsedText.lines.length, 2);

  const sorted = sortEndpoints([
    { kind: 'loopback', address: '127.0.0.1:47990' },
    { kind: 'tailscale', address: '100.64.0.1:47990' },
    { kind: 'lan', address: '192.168.1.5:47990', isPrimary: true },
  ]);
  assert.equal(sorted[0].address, '192.168.1.5:47990');
  assert.equal(sorted[1].kind, 'tailscale');
  assert.equal(buildMoonlightUrl('https://192.168.1.5:47990/play'), 'moonlight://192.168.1.5');

  assert.equal(normalizeLocale('zh-CN'), 'zh');
  assert.equal(normalizeLocale('en_US'), 'en');
  assert.equal(detectInitialLocale('zh'), 'zh');
});

test('doctorLocale localizes all 16 checks and categories cleanly for zh and en', () => {
  assert.equal(localizeDoctorCategory('network', 'zh'), '网络');
  assert.equal(localizeDoctorCategory('network', 'en'), 'Network');
  assert.equal(localizeDoctorCategory('custom_cat', 'zh'), 'custom_cat');

  const sampleChecks = [
    {
      id: 'security.credentials',
      category: 'security',
      status: 'pass',
      title: 'Administrator credentials',
      detail: 'Web UI administrator credentials are configured.',
      remediation: '',
    },
    {
      id: 'security.local_token',
      category: 'security',
      status: 'pass',
      title: 'Local loopback auth token',
      detail: 'Active with owner-only permissions (0600).',
      remediation: '',
    },
    {
      id: 'security.origin_policy',
      category: 'security',
      status: 'warn',
      title: 'Web UI origin access policy',
      detail: "origin_web_ui_allowed is set to 'wan'.",
      remediation: "Restrict origin_web_ui_allowed to 'lan' or 'pc' unless remote HTTPS access is intentionally required.",
    },
    {
      id: 'security.tls_cert',
      category: 'security',
      status: 'warn',
      title: 'Custom Web UI TLS certificate',
      detail: 'Custom web_cert or web_pkey is missing or unreadable; falling back to default self-signed cert.',
      remediation: 'Verify web_cert and web_pkey paths in settings.',
    },
    {
      id: 'permissions.screen_recording',
      category: 'permissions',
      status: 'fail',
      title: 'Screen Recording permission',
      detail: 'Screen Recording permission is not granted.',
      remediation: 'Enable Mizar in System Settings -> Privacy & Security -> Screen Recording and restart.',
    },
    {
      id: 'capture.displays',
      category: 'capture',
      status: 'pass',
      title: 'Display enumeration',
      detail: '2 display(s) detected.',
      remediation: '',
    },
    {
      id: 'vdd.helper',
      category: 'capture',
      status: 'warn',
      title: 'Virtual display helper',
      detail: 'vd_helper was not found beside the running executable.',
      remediation: 'Rebuild or reinstall Mizar.app so vd_helper is bundled alongside mizar-core.',
    },
    {
      id: 'encoder.hardware',
      category: 'encoder',
      status: 'pass',
      title: 'Video encoder capabilities',
      detail: 'encoder=auto, H.264=available, HEVC=enabled, AV1=disabled',
      remediation: '',
    },
    {
      id: 'audio.streaming',
      category: 'audio',
      status: 'pass',
      title: 'Audio streaming',
      detail: 'system_audio=enabled, microphone_redirect=disabled',
      remediation: '',
    },
    {
      id: 'network.ports',
      category: 'network',
      status: 'pass',
      title: 'Streaming and Web UI ports',
      detail: 'web=47990, nvhttp_https=47984, rtsp=48010, bind=0.0.0.0 (+ loopback 127.0.0.1 companion)',
      remediation: '',
    },
    {
      id: 'network.endpoints',
      category: 'network',
      status: 'pass',
      title: 'Reachable network interfaces',
      detail: '3 endpoint(s) discovered.',
      remediation: '',
    },
    {
      id: 'network.encryption',
      category: 'network',
      status: 'warn',
      title: 'Stream encryption',
      detail: 'lan_encryption_mode=0, wan_encryption_mode=0',
      remediation: 'Set wan_encryption_mode to opportunistic or mandatory for safer remote streaming.',
    },
    {
      id: 'storage.config_dir',
      category: 'storage',
      status: 'pass',
      title: 'Configuration directory storage',
      detail: '24245 MiB free and writable.',
      remediation: '',
    },
    {
      id: 'storage.log_file',
      category: 'storage',
      status: 'warn',
      title: 'Runtime log health',
      detail: '200 recent line(s) checked, 1 fatal entry/entries.',
      remediation: 'Inspect recent errors in the Logs view.',
    },
    {
      id: 'host.recent_crash',
      category: 'host',
      status: 'warn',
      title: 'Recent crashes',
      detail: 'mizar-core crashed at 2026-12-25 23:10:04.',
      remediation: 'Export diagnostics; the file includes the crash summary and the previous log.',
    },
    {
      id: 'host.config_files',
      category: 'host',
      status: 'pass',
      title: 'Application catalog',
      detail: 'apps.json is present and readable.',
      remediation: '',
    },
    {
      id: 'host.runtime',
      category: 'host',
      status: 'pass',
      title: 'Host runtime summary',
      detail: 'Mizar 0.23.0, uptime 125s, 2 paired device(s), 1 active session(s).',
      remediation: '',
    },
  ];

  for (const check of sampleChecks) {
    const zh = localizeDoctorCheck(check, 'zh');
    assert.notEqual(zh.title, check.title, `${check.id} title should be localized in zh`);
    assert.notEqual(zh.detail, check.detail, `${check.id} detail should be localized in zh`);
    if (check.remediation) {
      assert.notEqual(zh.remediation, check.remediation, `${check.id} remediation should be localized in zh`);
    }

    const en = localizeDoctorCheck(check, 'en');
    assert.equal(en.title, check.title);
    assert.equal(en.detail, check.detail);
  }

  const encryptionZh = localizeDoctorCheck(sampleChecks[11], 'zh');
  assert.equal(encryptionZh.title, '串流加密');
  assert.equal(encryptionZh.detail, '局域网加密：关闭 (0)，公网加密：关闭 (0)');
  assert.ok(encryptionZh.remediation.includes('广域网加密模式'));
  assert.ok(encryptionZh.remediation.includes('加密通道'));

  const runtimeZh = localizeDoctorCheck(sampleChecks[16], 'zh');
  assert.equal(runtimeZh.detail, 'Mizar 0.23.0，已运行 2分钟 5秒，已配对 2 台设备，当前 1 个活跃会话。');

  const unknown = localizeDoctorCheck(
    { id: 'future.check', category: 'other', status: 'pass', title: 'Future', detail: 'OK', remediation: '' },
    'zh',
  );
  assert.equal(unknown.title, 'Future');
  assert.equal(unknown.detail, 'OK');

  assert.ok(formatDoctorTimestamp('2026-12-21T01:14:00Z', 'zh').includes('2026'));
  assert.equal(formatDoctorTimestamp('invalid-date', 'zh'), 'invalid-date');
});

test('onboarding gate decouples local-token console, deferred remote setup, and unconfigured remote browsers', () => {
  const store = new Map();
  const fakeStorage = {
    getItem(k) {
      return store.has(k) ? store.get(k) : null;
    },
    setItem(k, v) {
      store.set(k, String(v));
    },
    removeItem(k) {
      store.delete(k);
    },
  };

  assert.equal(readRemoteSetupDeferred(fakeStorage), false);
  setRemoteSetupDeferred(true, fakeStorage);
  assert.equal(store.get(REMOTE_SETUP_DEFERRED_KEY), '1');
  assert.equal(readRemoteSetupDeferred(fakeStorage), true);

  // 1. Fresh native user (local-token authenticated, no remote credentials, not deferred) -> SetupView
  const freshNative = resolveAdminGate({
    auth: {
      authenticated: true,
      authMethod: 'local-token',
      credentialsConfigured: false,
      remoteAccessEnabled: false,
      isLoopback: true,
    },
    isNative: true,
    currentRoute: 'overview',
    remoteSetupDeferred: false,
  });
  assert.equal(freshNative.view, 'setup');
  assert.equal(freshNative.redirectRoute, 'setup');
  assert.equal(freshNative.canConfigureLocal, true);
  assert.equal(freshNative.remoteAccessReady, false);

  // 2. Native user who chose "Skip remote access for now" -> Console opens directly with remoteAccessReady=false
  const deferredNative = resolveAdminGate({
    auth: {
      authenticated: true,
      authMethod: 'local-token',
      credentialsConfigured: false,
      remoteAccessEnabled: false,
      isLoopback: true,
    },
    isNative: true,
    currentRoute: 'overview',
    remoteSetupDeferred: true,
  });
  assert.equal(deferredNative.view, 'console');
  assert.equal(deferredNative.redirectRoute, null);
  assert.equal(deferredNative.canConfigureLocal, true);
  assert.equal(deferredNative.remoteAccessReady, false);

  // 3. External/remote browser visiting while remote credentials are unconfigured -> remote-disabled notice (not setup form)
  const remoteUnconfigured = resolveAdminGate({
    auth: {
      authenticated: false,
      authMethod: 'none',
      credentialsConfigured: false,
      remoteAccessEnabled: false,
      isLoopback: false,
    },
    isNative: false,
    currentRoute: 'overview',
    remoteSetupDeferred: false,
  });
  assert.equal(remoteUnconfigured.view, 'remote-disabled');
  assert.equal(remoteUnconfigured.redirectRoute, 'setup');
  assert.equal(remoteUnconfigured.canConfigureLocal, false);
  assert.equal(remoteUnconfigured.remoteAccessReady, false);

  // 4. Configured host visited from remote browser (not logged in) -> LoginView
  const remoteConfiguredLoggedOut = resolveAdminGate({
    auth: {
      authenticated: false,
      authMethod: 'none',
      credentialsConfigured: true,
      remoteAccessEnabled: true,
      isLoopback: false,
    },
    isNative: false,
    currentRoute: 'overview',
    remoteSetupDeferred: false,
  });
  assert.equal(remoteConfiguredLoggedOut.view, 'login');
  assert.equal(remoteConfiguredLoggedOut.redirectRoute, 'login');
  assert.equal(remoteConfiguredLoggedOut.remoteAccessReady, true);

  // 5. Configured host opened in native WKWebView -> Console directly with remoteAccessReady=true
  const nativeConfigured = resolveAdminGate({
    auth: {
      authenticated: true,
      authMethod: 'local-token',
      credentialsConfigured: true,
      remoteAccessEnabled: true,
      isLoopback: true,
    },
    isNative: true,
    currentRoute: 'setup',
    remoteSetupDeferred: false,
  });
  assert.equal(nativeConfigured.view, 'console');
  assert.equal(nativeConfigured.redirectRoute, 'overview');
  assert.equal(nativeConfigured.remoteAccessReady, true);
  const localOnly = resolveAdminGate({
    isNative: true,
    currentRoute: 'overview',
    remoteSetupDeferred: false,
    auth: {
      credentialsConfigured: true,
      authenticated: true,
      authMethod: 'local-token',
      remoteAccessEnabled: false,
    },
  });
  assert.equal(localOnly.view, 'console');
  assert.equal(localOnly.remoteAccessReady, false);

  setRemoteSetupDeferred(false, fakeStorage);
  assert.equal(readRemoteSetupDeferred(fakeStorage), false);
});

test('play-scoped session isolation and login scope resolution reject open redirects and admin entry', () => {
  assert.deepEqual(resolveLoginContext('?next=%2Fplay'), { scope: 'play', nextPath: '/play' });
  assert.deepEqual(resolveLoginContext('?next=%2Fplay%3Fapp%3DDesktop'), {
    scope: 'play',
    nextPath: '/play?app=Desktop',
  });
  assert.deepEqual(resolveLoginContext(''), { scope: 'admin', nextPath: null });
  assert.deepEqual(resolveLoginContext('?next=%2Fsettings'), { scope: 'admin', nextPath: '/settings' });
  assert.equal(sanitizeNextPath('//evil.example/play'), null);
  assert.equal(sanitizeNextPath('https://evil.example/play'), null);
  assert.equal(sanitizeNextPath('/login?next=/play'), null);

  // Browser holding a /play streaming-only session cookie cannot enter Admin Console,
  // but CAN render the unified SPA Play view on /play without admin chrome.
  const playOnlyGate = resolveAdminGate({
    auth: {
      authenticated: true,
      authMethod: 'cookie',
      sessionScope: 'play',
      canAdmin: false,
      canStream: true,
      credentialsConfigured: true,
      remoteAccessEnabled: true,
      isLoopback: false,
    },
    isNative: false,
    currentRoute: 'settings',
    remoteSetupDeferred: false,
  });
  assert.equal(playOnlyGate.view, 'login');
  assert.equal(playOnlyGate.redirectRoute, 'login');
  assert.equal(playOnlyGate.playSessionOnly, true);

  assert.equal(matchRoute('/play'), 'play');
  assert.equal(matchRoute('/play/'), 'play');
  assert.equal(routeToPath('play'), '/play');

  const playOnlyOnPlayRoute = resolveAdminGate({
    auth: {
      authenticated: true,
      authMethod: 'cookie',
      sessionScope: 'play',
      canAdmin: false,
      canStream: true,
      credentialsConfigured: true,
      remoteAccessEnabled: true,
      isLoopback: false,
    },
    isNative: false,
    currentRoute: 'play',
    remoteSetupDeferred: false,
  });
  assert.equal(playOnlyOnPlayRoute.view, 'play');
  assert.equal(playOnlyOnPlayRoute.redirectRoute, null);
  assert.equal(playOnlyOnPlayRoute.playSessionOnly, true);
});

test('browser groups use public device IDs, preserve each grant and keep legacy logins distinct', () => {
  const sessions = [
    { id: '1', browser: 'Chrome', deviceId: 'office', createdAt: 3, current: true },
    { id: '2', browser: 'Chrome', createdAt: 7 },
    { id: '3', browser: 'Chrome', deviceId: 'office', createdAt: 1, lastActiveAt: 5 },
    { id: '4', browser: 'Chrome', createdAt: 6 },
  ];
  const groups = groupBrowsers(sessions);
  assert.deepEqual(groups.map(g => g.id), ['office', '2', '4']);
  assert.equal(groups[0].current, true);
  assert.deepEqual(groups[0].grants.map(g => g.id), ['3', '1']);
  assert.equal(sessions[0].id, '1');
});

test('login and auth status share a random display key while actions target public IDs only', async (t) => {
  const calls = [];
  t.mock.method(globalThis, 'fetch', async (url, options) => {
    calls.push([url, options.body ? JSON.parse(options.body) : options.headers.get('X-Mizar-Browser-ID')]);
    return Response.json({ status: true, revoked: 2 });
  });
  const key = browserKey();
  assert.match(key, /^[\da-f]{8}-(?:[\da-f]{4}-){3}[\da-f]{12}$/i);
  await api.getAuthStatus();
  await api.login('', '', 'play', ' Tablet ');
  await api.renameBrowser('device', 'Desk');
  await api.revokeBrowser('grant');
  assert.equal(await api.revokeOthers(), 2);
  assert.deepEqual(calls, [
    ['/api/auth/status', key],
    ['/api/login', { username: '', password: '', scope: 'play', deviceName: 'Tablet', browserKey: key }],
    ['/api/auth/rename-browser', { id: 'device', name: 'Desk' }],
    ['/api/auth/revoke-session', { id: 'grant' }],
    ['/api/auth/revoke-others', {}],
  ]);
});

test('client rows keep Moonlight and web identities separate even when IDs and names match', () => {
  const paired = [{ uuid: 'same', name: 'Desk' }, { uuid: 'other', name: 'TV' }];
  const web = [
    { id: 'a', deviceId: 'same', name: 'Desk', current: true, createdAt: 1 },
    { id: 'b', deviceId: 'same', name: 'Desk', createdAt: 2, lastActiveAt: 30 },
  ];
  const history = new Map([[clientKey('moonlight', 'same'), { endedAt: 20, width: 1920 }]]);
  const live = [
    { id: 'moon-1', type: 'moonlight', deviceId: 'same', startedAt: 50 },
    { id: 'moon-2', type: 'moonlight', deviceId: 'same', startedAt: 60 },
  ];
  const rows = clientRows(paired, web, live, history);
  assert.deepEqual(rows.map(row => row.key), ['moonlight:same', 'webrtc:same', 'moonlight:other']);
  assert.equal(rows[0].last.width, 1920);
  assert.deepEqual(rows[0].live.map(s => s.id), ['moon-1', 'moon-2']);
  assert.equal(rows[0].web, undefined);
  assert.equal(rows[1].web.grants.length, 2);
  assert.equal(rows[1].current, true);
  assert.equal(rows[1].last, undefined);
  assert.equal(rows[1].lastActive, 30);
  assert.equal(rows[1].live.length, 0);
  const closed = clientRows(paired, web, [], history);
  assert.deepEqual(closed.map(row => row.key), ['webrtc:same', 'moonlight:same', 'moonlight:other']);
});

test('an app from the Mac is opened by its path and recognized in the app list', () => {
  const path = '/Applications/Some App.app';
  const cmd = openCommand(path);
  assert.equal(cmd, '/usr/bin/open "/Applications/Some App.app"');
  assert.ok(isOpenCommand(cmd));
  assert.ok(!isOpenCommand('open -a Steam'));
  for (const bad of ['/Applications/A".app', '/Applications/$(HOME).app', '/Applications/A\\.app', '/Applications/A\n.app']) assert.equal(openCommand(bad), null);
  assert.ok(opensApp({ name: '', cmd }, path));
  assert.ok(opensApp({ name: '', cmd: '"/Applications/Some App.app/Contents/MacOS/Some"' }, path), 'added by an earlier version');
  assert.ok(opensApp({ name: '', detached: [cmd] }, path));
  assert.ok(!opensApp({ name: '', cmd: openCommand('/Applications/Some App.app.old/Other.app') }, path));
  assert.ok(!opensApp({ name: 'Desktop' }, path));
});

test('the margin and the shadow of an app icon do not count as part of it', () => {
  const [width, height] = [10, 8];
  const data = new Uint8ClampedArray(width * height * 4);
  const paint = (x, y, alpha) => { data[(y * width + x) * 4 + 3] = alpha; };
  assert.equal(opaqueArea({ data, width, height }), null);
  for (let y = 2; y <= 5; y++) for (let x = 3; x <= 7; x++) paint(x, y, 255);
  paint(4, 7, 90);
  assert.deepEqual(opaqueArea({ data, width, height }), { x: 3, y: 2, width: 5, height: 4 });
});
