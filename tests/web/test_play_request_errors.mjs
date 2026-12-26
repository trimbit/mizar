import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { createI18n } from 'vue-i18n';

import {
  listFiles,
  setDefaultUploadDir,
  uploadFileChunked,
} from '../../src_assets/common/assets/web/play/file_transfer.js';
import { requestErrorText } from '../../src_assets/common/assets/web/play/play_http.js';
import {
  disconnectAllHostSessions,
  fetchWebRtcConfig,
} from '../../src_assets/common/assets/web/play/webrtc_session.js';

const messages = Object.fromEntries(
  ['zh', 'en'].map((locale) => [
    locale,
    JSON.parse(readFileSync(new URL(`../../src_assets/common/assets/web/public/assets/locale/${locale}.json`, import.meta.url))),
  ])
);
const translate = (locale) => createI18n({ legacy: false, locale, messages }).global.t;
const inChinese = (err, fallback = 'play.ft_load_failed') => requestErrorText(err, translate('zh'), fallback);
const inEnglish = (err, fallback = 'play.ft_load_failed') => requestErrorText(err, translate('en'), fallback);

/** Runs a real `/play` request against a stubbed network and returns the error it ends with. */
async function failure(t, respond, send = () => listFiles()) {
  t.mock.method(globalThis, 'fetch', respond);
  return send().then(
    () => assert.fail('the request should fail'),
    (err) => err
  );
}
const reject = (err) => async () => {
  throw err;
};
const answer = (status, body = '') => async () => new Response(body, { status });

test('no /play request shows the raw network error of the browser', async (t) => {
  const requests = [
    () => listFiles('/Users/me'),
    () => setDefaultUploadDir('/Users/me'),
    () => uploadFileChunked(new File(['x'], 'a.txt')),
    () => fetchWebRtcConfig(new AbortController().signal),
    () => disconnectAllHostSessions(),
  ];
  for (const send of requests) {
    for (const message of ['Failed to fetch', 'Load failed']) {
      const err = await failure(t, reject(new TypeError(message)), send);
      assert.equal(inChinese(err), '网络请求失败，没有收到主机的回应');
      assert.equal(inEnglish(err), 'The network request failed, no answer came from the host');
    }
  }
});

test('a connection that breaks in the middle of the answer counts as no answer', async (t) => {
  const body = new ReadableStream({ start: (c) => c.error(new TypeError('network error')) });
  assert.equal(inChinese(await failure(t, answer(200, body))), '网络请求失败，没有收到主机的回应');
});

test('a host that does not answer the configuration request in time is reported as a timeout', async (t) => {
  t.mock.timers.enable({ apis: ['setTimeout'] });
  const pending = failure(
    t,
    (_url, { signal }) =>
      new Promise((_, fail) => signal.addEventListener('abort', () => fail(signal.reason))),
    () => fetchWebRtcConfig(new AbortController().signal)
  );
  t.mock.timers.tick(10000);
  const err = await pending;
  assert.equal(inChinese(err), '请求超时，主机没有及时回应');
  assert.equal(inEnglish(err), 'The request timed out before the host answered');
});

test('an error status shows the reason given by the host, or else the status', async (t) => {
  for (const send of [() => listFiles(), () => fetchWebRtcConfig(), () => disconnectAllHostSessions()]) {
    const bare = await failure(t, answer(500), send);
    assert.equal(inChinese(bare), '主机返回了错误（HTTP 500）');
    assert.equal(inEnglish(bare), 'The host returned an error (HTTP 500)');
  }
  const explained = await failure(t, answer(403, JSON.stringify({ error: 'Path is outside the root' })));
  assert.equal(inChinese(explained), 'Path is outside the root');
});

test('an answer that is not JSON names the action that failed', async (t) => {
  const err = await failure(t, answer(200, '<html>'));
  assert.equal(inChinese(err), '读取目录失败');
  assert.equal(inChinese(err, 'play.config_load_failed'), '读取主机串流配置失败');
});

test('cancelling a request stays recognizable as a cancellation', async (t) => {
  const controller = new AbortController();
  controller.abort();
  const err = await failure(t, reject(controller.signal.reason), () => listFiles('', { signal: controller.signal }));
  assert.equal(err.name, 'AbortError');
});
