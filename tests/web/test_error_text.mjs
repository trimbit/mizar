import assert from 'node:assert/strict';
import test from 'node:test';
import { createI18n } from 'vue-i18n';

import en from '../../src_assets/common/assets/web/admin/i18n/en.ts';
import zh from '../../src_assets/common/assets/web/admin/i18n/zh.ts';
import { api } from '../../src_assets/common/assets/web/admin/lib/api.ts';
import { createAuthSession } from '../../src_assets/common/assets/web/admin/lib/authSession.ts';
import { errorText, signOutWarning } from '../../src_assets/common/assets/web/admin/lib/errorText.ts';

const translate = (locale) => createI18n({ legacy: false, locale, messages: { zh, en } }).global.t;
const inChinese = translate('zh');
const inEnglish = translate('en');

/** Runs a real console request against a stubbed network and returns the error it ends with. */
async function failure(t, respond, request = () => api.logout()) {
  t.mock.method(globalThis, 'fetch', respond);
  return request().then(
    () => assert.fail('the request should fail'),
    (err) => err,
  );
}
const reject = (err) => async () => { throw err; };
const answer = (status, body = '', init = {}) => async () => new Response(body, { status, ...init });

test('browser network errors are described in the language of the console', async (t) => {
  const messages = ['Failed to fetch', 'Load failed', 'NetworkError when attempting to fetch resource.'];
  for (const message of messages) {
    for (const request of [() => api.logout(), () => api.getLogs()]) {
      const err = await failure(t, reject(new TypeError(message)), request);
      assert.equal(errorText(err, inChinese), '网络请求失败，没有收到主机的回应');
      assert.equal(errorText(err, inEnglish), 'The network request failed. No answer came from the host.');
    }
  }
});

test('a connection that breaks in the middle of the answer counts as no answer', async (t) => {
  const body = new ReadableStream({ start: (c) => c.error(new TypeError('network error')) });
  const err = await failure(t, answer(200, body));
  assert.equal(errorText(err, inChinese), '网络请求失败，没有收到主机的回应');
});

test('a timeout is named as such', async (t) => {
  for (const name of ['AbortError', 'TimeoutError']) {
    const err = await failure(t, reject(new DOMException('signal is aborted without reason', name)));
    assert.equal(errorText(err, inChinese), '请求超时，主机没有及时回应');
    assert.equal(errorText(err, inEnglish), 'The request timed out before the host answered.');
  }
});

test('an error status shows the reason given by the host, or else the status', async (t) => {
  const bare = await failure(t, answer(500, '', { statusText: 'Internal Server Error' }));
  assert.equal(errorText(bare, inChinese), '主机返回了错误（HTTP 500）');
  assert.equal(errorText(bare, inEnglish), 'The host returned an error (HTTP 500).');

  const explained = await failure(t, answer(409, JSON.stringify({ error: 'Display is busy' })));
  assert.equal(errorText(explained, inChinese), 'Display is busy');
});

test('other errors keep their message and an empty one falls back', () => {
  assert.equal(errorText(new Error('路径无效'), inChinese), '路径无效');
  assert.equal(errorText(new Error(), inChinese), zh.common.unknownError);
  assert.equal(errorText('oops', inChinese, 'devices.pairFailed'), zh.devices.pairFailed);
});

test('the page for an unreachable host never shows the raw browser error', async (t) => {
  t.mock.method(globalThis, 'fetch', reject(new TypeError('Failed to fetch')));
  const session = createAuthSession({ fetchStatus: (signal) => api.getAuthStatus(signal) });
  await session.refresh();
  assert.equal(session.phase.value, 'unreachable');
  assert.equal(errorText(session.error.value, inChinese), '网络请求失败，没有收到主机的回应');
  session.dispose();
});

test('the sign-out warning tells a silent host from one that answered with an error', async (t) => {
  const offline = await failure(t, reject(new TypeError('Failed to fetch')));
  const slow = await failure(t, reject(new DOMException('aborted', 'AbortError')));
  for (const err of [offline, slow]) {
    assert.match(signOutWarning(err, inChinese), /主机没有回应/);
    assert.match(signOutWarning(err, inEnglish), /the host did not answer/);
  }

  for (const status of [403, 500, 503]) {
    const err = await failure(t, answer(status));
    assert.match(signOutWarning(err, inChinese), new RegExp(`返回了错误（HTTP ${status}）`));
    assert.doesNotMatch(signOutWarning(err, inChinese), /没有回应/);
    assert.match(signOutWarning(err, inEnglish), new RegExp(`returned an error \\(HTTP ${status}\\)`));
    assert.doesNotMatch(signOutWarning(err, inEnglish), /did not answer/);
  }
});

test('no warning follows a confirmed sign-out or a login that was already gone', async (t) => {
  assert.equal(signOutWarning(null, inChinese), '');
  assert.equal(signOutWarning(await failure(t, answer(401)), inChinese), '');
});
