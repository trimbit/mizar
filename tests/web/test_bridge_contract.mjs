import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import test from 'node:test';
import { fileURLToPath } from 'node:url';
import vm from 'node:vm';

import { api } from '../../src_assets/common/assets/web/admin/lib/api.ts';
import { createMizarBridge, isNativeHost } from '../../src_assets/common/assets/web/admin/lib/mizarBridge.ts';
import {
  readRemoteSetupDeferred,
  resolveAdminGate,
  setRemoteSetupDeferred,
} from '../../src_assets/common/assets/web/admin/lib/onboarding.ts';

const REPO_ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..');
const LOOPBACK_SECURITY_SWIFT = path.join(REPO_ROOT, 'macos/MizarApp/Sources/MizarCore/LoopbackSecurity.swift');
const CONSOLE_WEBVIEW_SWIFT = path.join(REPO_ROOT, 'macos/MizarApp/Sources/Mizar/ConsoleWebView.swift');
const ENGINE_CONTROLLER_SWIFT = path.join(REPO_ROOT, 'macos/MizarApp/Sources/MizarCore/EngineController.swift');
const MIZAR_BRIDGE_TS = path.join(REPO_ROOT, 'src_assets/common/assets/web/admin/lib/mizarBridge.ts');
const APP_VUE = path.join(REPO_ROOT, 'src_assets/common/assets/web/admin/App.vue');
const SETUP_VIEW_VUE = path.join(REPO_ROOT, 'src_assets/common/assets/web/admin/views/SetupView.vue');

function extractSwiftBootstrapScript({ webPort = 47990, shellVersion = '0.3.0', localToken = null } = {}) {
  const swiftSource = fs.readFileSync(LOOPBACK_SECURITY_SWIFT, 'utf8');
  const marker = 'public static func buildBootstrapScript(';
  const fnIdx = swiftSource.indexOf(marker);
  assert.ok(fnIdx !== -1, 'buildBootstrapScript not found in LoopbackSecurity.swift');

  const openTriple = swiftSource.indexOf('return """\n', fnIdx);
  assert.ok(openTriple !== -1, 'bootstrap script opening triple-quote not found');
  const bodyStart = openTriple + 'return """\n'.length;
  const closeTriple = swiftSource.indexOf('\n        """', bodyStart);
  assert.ok(closeTriple !== -1, 'bootstrap script closing triple-quote not found');

  // Swift multi-line string literal strips the closing-delimiter indentation (8 spaces).
  const rawBody = swiftSource
    .slice(bodyStart, closeTriple)
    .split('\n')
    .map((line) => (line.startsWith('        ') ? line.slice(8) : line))
    .join('\n');

  const tokenExpr = localToken === null ? 'null' : JSON.stringify(localToken);
  return rawBody
    .replaceAll('\\(webPort)', String(webPort))
    .replaceAll('\\(tokenExpr)', tokenExpr)
    .replaceAll('\\(versionExpr)', JSON.stringify(shellVersion))
    .replaceAll('\\(headerExpr)', JSON.stringify('X-Mizar-Local-Token'))
    .replaceAll('\\(handlerExpr)', JSON.stringify('mizarBridge'));
}

function createFakeWebViewContext({ origin = 'https://127.0.0.1:47990', pathname = '/', onPostMessage = null } = {}) {
  const listeners = new Map();
  const fetchCalls = [];
  let fetchResponder = async (input, init) => ({
    ok: true,
    status: 200,
    statusText: 'OK',
    headers: new Headers({ 'content-type': 'application/json' }),
    text: async () => '{}',
  });

  const locationUrl = new URL(pathname, origin);

  const windowObj = {
    location: {
      origin: locationUrl.origin,
      href: locationUrl.href,
      pathname: locationUrl.pathname,
    },
    localStorage: {
      _map: new Map(),
      getItem(k) {
        return this._map.has(k) ? this._map.get(k) : null;
      },
      setItem(k, v) {
        this._map.set(k, String(v));
      },
      removeItem(k) {
        this._map.delete(k);
      },
    },
    document: { cookie: '' },
    fetch: async (input, init) => {
      const headers = new Headers(
        init && init.headers ? init.headers : input instanceof Request ? input.headers : undefined,
      );
      const url = typeof input === 'string' ? input : input instanceof URL ? input.href : input.url;
      fetchCalls.push({ url, method: init?.method || (input instanceof Request ? input.method : 'GET'), headers, init });
      return fetchResponder(input, init);
    },
    addEventListener(type, fn) {
      if (!listeners.has(type)) listeners.set(type, new Set());
      listeners.get(type).add(fn);
    },
    removeEventListener(type, fn) {
      listeners.get(type)?.delete(fn);
    },
    dispatchEvent(event) {
      for (const fn of Array.from(listeners.get(event.type) || [])) {
        fn(event);
      }
      return true;
    },
    webkit: {
      messageHandlers: {
        mizarBridge: {
          postMessage(msg) {
            if (onPostMessage) onPostMessage(msg, windowObj);
          },
        },
      },
    },
  };

  class FakeCustomEvent {
    constructor(type, init = {}) {
      this.type = type;
      this.detail = init.detail;
    }
  }

  const sandbox = {
    window: windowObj,
    URL,
    Headers,
    Request,
    CustomEvent: FakeCustomEvent,
    setTimeout,
    clearTimeout,
  };

  return {
    windowObj,
    sandbox,
    fetchCalls,
    setFetchResponder(fn) {
      fetchResponder = fn;
    },
    dispatchBridgeResponse({ id, ok, result = null, error = null }) {
      const detail = ok ? { id, ok: true, result } : { id, ok: false, error: error || 'Unknown error' };
      windowObj.dispatchEvent(new FakeCustomEvent('mizar:bridge-response', { detail }));
    },
    dispatchHostEvent({ type, data = {} }) {
      windowObj.dispatchEvent(
        new FakeCustomEvent('mizar:host-event', {
          detail: { type, data, timestamp: new Date().toISOString() },
        }),
      );
    },
  };
}

test('Swift BridgeRPCValidator allowlist stays 1:1 with bootstrap script, ConsoleWebView handler, and mizarBridge.ts', () => {
  const loopbackSrc = fs.readFileSync(LOOPBACK_SECURITY_SWIFT, 'utf8');
  const consoleSrc = fs.readFileSync(CONSOLE_WEBVIEW_SWIFT, 'utf8');
  const bridgeTsSrc = fs.readFileSync(MIZAR_BRIDGE_TS, 'utf8');

  const allowlistMatch = loopbackSrc.match(/public static let allowedMethods: Set<String> = \[([\s\S]*?)\]/);
  assert.ok(allowlistMatch, 'allowedMethods not found in LoopbackSecurity.swift');
  const allowedMethods = Array.from(allowlistMatch[1].matchAll(/"([a-zA-Z0-9_]+)"/g), (m) => m[1]);
  assert.ok(allowedMethods.length >= 16, `expected >= 16 bridge methods, got ${allowedMethods.length}`);

  const bootstrapJs = extractSwiftBootstrapScript({ webPort: 47990, localToken: 'a'.repeat(64) });
  for (const method of allowedMethods) {
    assert.ok(
      bootstrapJs.includes(`call("${method}"`),
      `buildBootstrapScript missing RPC call for allowed method '${method}'`,
    );
    assert.ok(
      consoleSrc.includes(`case "${method}":`),
      `ConsoleWebView.handleRPC missing case for allowed method '${method}'`,
    );
    assert.ok(
      bridgeTsSrc.includes(`${method}?`) || bridgeTsSrc.includes(`${method}(`),
      `mizarBridge.ts missing wrapper for allowed method '${method}'`,
    );
  }
});

test('Swift EngineController host events align with Admin Vue subscriptions (lifecycleChanged / tokenRotated / permissionsChanged / endpointsChanged)', () => {
  const engineSrc = fs.readFileSync(ENGINE_CONTROLLER_SWIFT, 'utf8');
  const appVueSrc = fs.readFileSync(APP_VUE, 'utf8');
  const setupVueSrc = fs.readFileSync(SETUP_VIEW_VUE, 'utf8');

  for (const eventName of ['lifecycleChanged', 'tokenRotated', 'permissionsChanged', 'endpointsChanged']) {
    assert.ok(
      engineSrc.includes(`emitEvent("${eventName}"`),
      `EngineController.swift missing emitEvent("${eventName}")`,
    );
  }

  assert.ok(appVueSrc.includes("'tokenRotated'"), 'App.vue must subscribe to tokenRotated');
  // It fires for every stream that starts or stops, and must not touch a page with unsaved edits.
  assert.ok(!appVueSrc.includes('lifecycleChanged'), 'App.vue must not react to lifecycleChanged');
  assert.ok(appVueSrc.includes("'endpointsChanged'"), 'App.vue must subscribe to endpointsChanged');
  assert.ok(setupVueSrc.includes("'permissionsChanged'"), 'SetupView.vue must subscribe to permissionsChanged');
  assert.ok(setupVueSrc.includes("'lifecycleChanged'"), 'SetupView.vue must subscribe to lifecycleChanged');
});

test('Swift bootstrap script enforces loopback HTTPS origin and isolates X-Mizar-Local-Token strictly to same-origin /api*', async () => {
  const secretToken = '9f8e7d6c5b4a392817162534435261709f8e7d6c5b4a39281716253443526170';
  const script = extractSwiftBootstrapScript({ webPort: 47990, shellVersion: '0.3.0', localToken: secretToken });

  // 1. Disallowed origins must NOT receive __MIZAR__ or wrapped fetch.
  for (const badOrigin of [
    'https://evil.example:47990',
    'http://127.0.0.1:47990',
    'https://127.0.0.1:47991',
    'https://192.168.1.50:47990',
  ]) {
    const ctx = createFakeWebViewContext({ origin: badOrigin });
    vm.runInNewContext(script, ctx.sandbox);
    assert.equal(ctx.windowObj.__MIZAR__, undefined, `unexpected __MIZAR__ on disallowed origin ${badOrigin}`);
    assert.equal(isNativeHost(ctx.windowObj), false);
    await ctx.windowObj.fetch('/api/auth/status');
    assert.equal(ctx.fetchCalls[0].headers.get('X-Mizar-Local-Token'), null);
  }

  // 2. Allowed loopback HTTPS origin installs frozen __MIZAR__ and scopes token strictly to same-origin /api*.
  const ctx = createFakeWebViewContext({ origin: 'https://127.0.0.1:47990' });
  vm.runInNewContext(script, ctx.sandbox);

  assert.equal(isNativeHost(ctx.windowObj), true);
  assert.equal(Object.isFrozen(ctx.windowObj.__MIZAR__), true);
  assert.equal(ctx.windowObj.localStorage._map.size, 0);
  assert.equal(ctx.windowObj.document.cookie, '');
  assert.equal(JSON.stringify(ctx.windowObj.__MIZAR__).includes(secretToken), false);
  assert.equal(Object.values(ctx.windowObj).includes(secretToken), false);

  // Same-origin /api/* (string, URL, Request) -> MUST attach X-Mizar-Local-Token.
  await ctx.windowObj.fetch('/api/auth/status');
  await ctx.windowObj.fetch(new URL('https://127.0.0.1:47990/api/password'), { method: 'POST' });
  await ctx.windowObj.fetch(new Request('https://127.0.0.1:47990/api/config', { headers: { 'X-Custom': '1' } }));
  assert.equal(ctx.fetchCalls[0].headers.get('X-Mizar-Local-Token'), secretToken);
  assert.equal(ctx.fetchCalls[1].headers.get('X-Mizar-Local-Token'), secretToken);
  assert.equal(ctx.fetchCalls[2].headers.get('X-Mizar-Local-Token'), secretToken);
  assert.equal(ctx.fetchCalls[2].headers.get('X-Custom'), '1');

  // Non-/api paths and cross-origin /api paths -> MUST NOT attach X-Mizar-Local-Token.
  await ctx.windowObj.fetch('/play');
  await ctx.windowObj.fetch('/assets/app.js');
  await ctx.windowObj.fetch('https://attacker.example/api/password', { method: 'POST' });
  await ctx.windowObj.fetch('https://127.0.0.1:47991/api/password', { method: 'POST' });
  for (let i = 3; i < ctx.fetchCalls.length; i++) {
    assert.equal(
      ctx.fetchCalls[i].headers.get('X-Mizar-Local-Token'),
      null,
      `token leaked to ${ctx.fetchCalls[i].url}`,
    );
  }
});

test('mizarBridge.ts + Swift bootstrap script roundtrip RPC payloads, errors, and host events', async () => {
  const posted = [];
  let ctx;
  ctx = createFakeWebViewContext({
    origin: 'https://localhost:47990',
    onPostMessage(msg) {
      posted.push(msg);
      queueMicrotask(() => {
        switch (msg.method) {
          case 'getHostState':
            ctx.dispatchBridgeResponse({
              id: msg.id,
              ok: true,
              result: {
                lifecycle: 'running',
                isRunning: true,
                isReady: true,
                generation: 2,
                webPort: 47990,
                tokenReady: true,
                credentialsConfigured: false,
              },
            });
            break;
          case 'getPermissions':
            // Exact PermissionSnapshot.bridgeDictionary(coreScreenCaptureAllowed:) shape from Swift Models.swift
            ctx.dispatchBridgeResponse({
              id: msg.id,
              ok: true,
              result: {
                screenRecording: true,
                accessibility: false,
                systemAudio: true,
                microphone: false,
                coreReady: false,
                coreCaptureAllowed: true,
              },
            });
            break;
          case 'getLoginItem':
            // Exact LoginItemManager.bridgeDictionary() shape from PermissionManager.swift
            ctx.dispatchBridgeResponse({
              id: msg.id,
              ok: true,
              result: { enabled: true, status: 'enabled', statusDescription: 'Enabled' },
            });
            break;
          case 'getNetworkEndpoints':
            // Exact NetworkEndpoint.bridgeDictionary(port:isPrimary:) shape from Models.swift
            ctx.dispatchBridgeResponse({
              id: msg.id,
              ok: true,
              result: [
                {
                  interfaceName: 'en0',
                  address: '192.168.1.42',
                  kind: 'lan',
                  kindLabel: 'LAN',
                  adminUrl: 'https://192.168.1.42:47990',
                  playUrl: 'https://192.168.1.42:47990/play',
                  isPrimary: true,
                },
              ],
            });
            break;
          case 'pickDirectory':
            ctx.dispatchBridgeResponse({
              id: msg.id,
              ok: true,
              result: { cancelled: false, path: '/Users/alice/Downloads/Mizar', paths: ['/Users/alice/Downloads/Mizar'] },
            });
            break;
          case 'pickFile':
            if (msg.params?.allowedTypes?.[0] === 'com.apple.application-bundle') {
              assert.equal(msg.params.defaultPath, '/Applications');
              ctx.dispatchBridgeResponse({ id: msg.id, ok: true, result: {
                path: '/Applications/Test.app', cancelled: false,
                application: { name: 'Test', executablePath: '/Applications/Test.app/Contents/MacOS/Test', iconPNG: 'png' },
              } });
              break;
            }
            ctx.dispatchBridgeResponse({
              id: msg.id,
              ok: true,
              result: { cancelled: true, path: null, paths: [] },
            });
            break;
          case 'restartEngine':
            ctx.dispatchBridgeResponse({ id: msg.id, ok: true, result: { restarting: true } });
            break;
          case 'openExternal':
            ctx.dispatchBridgeResponse({ id: msg.id, ok: false, error: 'Invalid external URL' });
            break;
          default:
            ctx.dispatchBridgeResponse({ id: msg.id, ok: true, result: {} });
        }
      });
    },
  });

  const script = extractSwiftBootstrapScript({ webPort: 47990, shellVersion: '0.3.0', localToken: 'b'.repeat(64) });
  vm.runInNewContext(script, ctx.sandbox);

  const bridge = createMizarBridge(ctx.windowObj);
  assert.equal(bridge.isNative, true);
  assert.equal(bridge.platform, 'macos');
  assert.equal(bridge.shellVersion, '0.3.0');
  assert.equal(bridge.webPort, 47990);

  const hostState = await bridge.getHostState();
  assert.equal(hostState.lifecycle, 'running');
  assert.equal(hostState.generation, 2);

  const perms = await bridge.getPermissions();
  assert.equal(perms.screenRecording, 'granted');
  assert.equal(perms.accessibility, 'denied');
  assert.equal(perms.systemAudio, 'granted');
  assert.equal(perms.microphone, 'denied');

  assert.equal(await bridge.getLoginItem(), true);
  const endpoints = await bridge.getNetworkEndpoints();
  assert.equal(endpoints.length, 1);
  assert.equal(endpoints[0].address, '192.168.1.42');
  assert.equal(endpoints[0].isPrimary, true);

  assert.equal(await bridge.pickDirectory({ title: 'Select' }), '/Users/alice/Downloads/Mizar');
  assert.equal(await bridge.pickFile(), null);
  assert.equal((await bridge.pickApplication('Select application')).executablePath, '/Applications/Test.app/Contents/MacOS/Test');
  assert.equal(await bridge.restartEngine(), true);
  await assert.rejects(() => bridge.openExternal('javascript:alert(1)'), /Invalid external URL/);

  // Verify host events pushed via Swift's mizar:host-event CustomEvent reach bridge subscribers.
  const receivedEvents = [];
  const unsub = bridge.onHostEvent((ev) => receivedEvents.push(ev));
  ctx.dispatchHostEvent({ type: 'lifecycleChanged', data: { lifecycle: 'running', generation: 2 } });
  ctx.dispatchHostEvent({ type: 'tokenRotated', data: { generation: 2, coreGeneration: 2, webPort: 47990 } });
  assert.deepEqual(
    receivedEvents.map((e) => e.type),
    ['lifecycleChanged', 'tokenRotated'],
  );
  unsub();
  bridge.dispose();

  assert.equal(posted.some((m) => m.method === 'restartEngine'), true);
});

test('end-to-end native onboarding, local-token setup, deferred remote flow, and restart wiring', async () => {
  const token = 'c'.repeat(64);
  const rpcMethods = [];
  let ctx;
  ctx = createFakeWebViewContext({
    origin: 'https://127.0.0.1:47990',
    onPostMessage(msg) {
      rpcMethods.push(msg.method);
      queueMicrotask(() => {
        if (msg.method === 'restartEngine') {
          ctx.dispatchBridgeResponse({ id: msg.id, ok: true, result: { restarting: true } });
        } else {
          ctx.dispatchBridgeResponse({ id: msg.id, ok: true, result: {} });
        }
      });
    },
  });

  const script = extractSwiftBootstrapScript({ webPort: 47990, shellVersion: '0.3.0', localToken: token });
  vm.runInNewContext(script, ctx.sandbox);

  let credentialsConfigured = false;
  ctx.setFetchResponder(async (input, init) => {
    const url = typeof input === 'string' ? input : input.url;
    const headers = new Headers(init?.headers || {});
    const hasValidLocalToken = headers.get('X-Mizar-Local-Token') === token;

    if (url === '/api/auth/status') {
      return {
        ok: true,
        status: 200,
        statusText: 'OK',
        headers: new Headers({ 'content-type': 'application/json' }),
        text: async () =>
          JSON.stringify({
            authenticated: hasValidLocalToken,
            authMethod: hasValidLocalToken ? 'local-token' : 'none',
            sessionScope: hasValidLocalToken ? 'admin' : 'none',
            canAdmin: hasValidLocalToken,
            canStream: hasValidLocalToken,
            credentialsConfigured,
            remoteAccessEnabled: credentialsConfigured,
            isLoopback: true,
          }),
      };
    }

    if (url === '/api/password') {
      if (!hasValidLocalToken) {
        return {
          ok: false,
          status: 401,
          statusText: 'Unauthorized',
          headers: new Headers({ 'content-type': 'application/json' }),
          text: async () => JSON.stringify({ status: false, error: 'Local trusted authorization required' }),
        };
      }
      credentialsConfigured = true;
      return {
        ok: true,
        status: 200,
        statusText: 'OK',
        headers: new Headers({ 'content-type': 'application/json' }),
        text: async () => JSON.stringify({ status: true }),
      };
    }

    return {
      ok: true,
      status: 200,
      statusText: 'OK',
      headers: new Headers({ 'content-type': 'application/json' }),
      text: async () => JSON.stringify({ status: true }),
    };
  });

  const origFetch = globalThis.fetch;
  globalThis.fetch = ctx.windowObj.fetch;
  try {
    const bridge = createMizarBridge(ctx.windowObj);

    // 1. Fresh native boot -> local-token injected automatically -> SetupView shown.
    const auth1 = await api.getAuthStatus();
    assert.equal(auth1.authenticated, true);
    assert.equal(auth1.authMethod, 'local-token');
    assert.equal(auth1.credentialsConfigured, false);
    const gate1 = resolveAdminGate({
      auth: auth1,
      isNative: bridge.isNative,
      currentRoute: 'overview',
      remoteSetupDeferred: readRemoteSetupDeferred(ctx.windowObj.localStorage),
    });
    assert.equal(gate1.view, 'setup');
    assert.equal(gate1.canConfigureLocal, true);
    assert.equal(gate1.remoteAccessReady, false);

    // 2. User skips remote setup -> console opens with remoteAccessReady=false.
    setRemoteSetupDeferred(true, ctx.windowObj.localStorage);
    const gate2 = resolveAdminGate({
      auth: auth1,
      isNative: bridge.isNative,
      currentRoute: 'overview',
      remoteSetupDeferred: readRemoteSetupDeferred(ctx.windowObj.localStorage),
    });
    assert.equal(gate2.view, 'console');
    assert.equal(gate2.remoteAccessReady, false);

    // 3. User later enables remote admin credentials -> local-token header authorizes /api/password.
    const pwRes = await api.savePassword({
      currentUsername: '',
      currentPassword: '',
      newUsername: 'admin',
      newPassword: 'StrongPassword!123',
      confirmNewPassword: 'StrongPassword!123',
    });
    assert.equal(pwRes.status, true);
    const auth2 = await api.getAuthStatus();
    assert.equal(auth2.credentialsConfigured, true);
    assert.equal(auth2.remoteAccessEnabled, true);
    const gate3 = resolveAdminGate({
      auth: auth2,
      isNative: bridge.isNative,
      currentRoute: 'setup',
      remoteSetupDeferred: false,
    });
    assert.equal(gate3.view, 'console');
    assert.equal(gate3.remoteAccessReady, true);
    assert.equal(gate3.redirectRoute, 'overview');

    // 4. Native restart routes through WKWebView bridge RPC instead of HTTP /api/restart.
    const restartedViaNative = bridge.isNative && (await bridge.restartEngine());
    assert.equal(restartedViaNative, true);
    assert.deepEqual(rpcMethods, ['restartEngine']);
    assert.equal(ctx.fetchCalls.some((c) => c.url === '/api/restart'), false);

    // 5. Browser fallback (no __MIZAR__) returns false from bridge.restartEngine() and falls back to api.restart().
    const browserBridge = createMizarBridge({});
    const restartedViaBrowserBridge = browserBridge.isNative && (await browserBridge.restartEngine());
    assert.equal(restartedViaBrowserBridge, false);
    await api.restart();
    assert.equal(ctx.fetchCalls.some((c) => c.url === '/api/restart'), true);

    bridge.dispose();
  } finally {
    globalThis.fetch = origFetch;
  }
});
