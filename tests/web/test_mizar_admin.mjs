import assert from 'node:assert/strict';
import test from 'node:test';

import {
  createMizarBridge,
  isNativeHost,
  normalizePermissionsPayload,
} from '../../src_assets/common/assets/web/admin/lib/mizarBridge.ts';
import {
  matchRoute,
  normalizeAdminPath,
  routeToPath,
} from '../../src_assets/common/assets/web/admin/lib/router.ts';
import {
  applyPresetToConfig,
  buildConfigPayload,
  CONFIG_DEFAULTS,
  countConfigChanges,
  detectActivePreset,
  SCENE_PRESETS,
} from '../../src_assets/common/assets/web/admin/lib/presets.ts';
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

test('presets apply cleanly and buildConfigPayload preserves full config + masked secrets', () => {
  const original = {
    sunshine_name: 'Mac Studio',
    webrtc_turn_password: '********',
    custom_future_key: 'keep-me',
    web_file_transfer_dir: '/Users/demo/Downloads',
  };
  const updated = applyPresetToConfig({ ...CONFIG_DEFAULTS, ...original }, 'gaming_low_latency');
  assert.equal(detectActivePreset(updated), 'gaming_low_latency');
  assert.equal(updated.max_bitrate, '60000');
  assert.equal(updated.sunshine_name, 'Mac Studio');
  assert.ok(countConfigChanges(updated, original) > 0);

  const payload = buildConfigPayload(updated, original, CONFIG_DEFAULTS);
  assert.equal(payload.sunshine_name, 'Mac Studio');
  assert.equal(payload.webrtc_turn_password, '********');
  assert.equal(payload.custom_future_key, 'keep-me');
  assert.equal(payload.max_bitrate, '60000');
  assert.equal('web_file_transfer_dir' in payload, false);
  assert.equal('status' in payload, false);

  const payloadChangedDir = buildConfigPayload({ ...updated, web_file_transfer_dir: '/tmp/xfer' }, original, CONFIG_DEFAULTS);
  assert.equal(payloadChangedDir.web_file_transfer_dir, '/tmp/xfer');
  assert.equal(SCENE_PRESETS.length, 4);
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
