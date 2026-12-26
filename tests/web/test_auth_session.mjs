import assert from 'node:assert/strict';
import test from 'node:test';

import { createAuthSession } from '../../src_assets/common/assets/web/admin/lib/authSession.ts';

const SIGNED_IN = { authenticated: true, authMethod: 'cookie', credentialsConfigured: true };

/** A host whose answers the test hands out one by one. */
function fakeHost() {
  const pending = [];
  return {
    calls: () => pending.length,
    fetchStatus: (signal) => new Promise((resolve, reject) => {
      signal.addEventListener('abort', () => reject(new Error('aborted')));
      pending.push({ resolve, reject });
    }),
    answer: (index, value) => pending[index].resolve(value),
    fail: (index, message = 'Failed to fetch') => pending[index].reject(new Error(message)),
  };
}

test('only the first check may take over the page', async () => {
  const host = fakeHost();
  const session = createAuthSession({ fetchStatus: host.fetchStatus });
  assert.equal(session.phase.value, 'loading');

  const first = session.refresh();
  assert.equal(session.phase.value, 'loading');
  host.answer(0, SIGNED_IN);
  assert.equal(await first, true);
  assert.equal(session.phase.value, 'settled');

  // A page with unsaved edits is on screen now. Neither a slow nor a failed check may touch it.
  const second = session.refresh();
  assert.equal(session.phase.value, 'settled');
  assert.deepEqual(session.auth.value, SIGNED_IN);
  host.fail(1);
  assert.equal(await second, false);
  assert.equal(session.phase.value, 'settled');
  assert.deepEqual(session.auth.value, SIGNED_IN);
  session.dispose();
});

test('a host that is away at the start is retried until it answers', async (t) => {
  t.mock.timers.enable({ apis: ['setTimeout'] });
  const host = fakeHost();
  const session = createAuthSession({ fetchStatus: host.fetchStatus, retryDelaysMs: [1000, 2000] });

  let check = session.refresh();
  host.fail(0, 'connect refused');
  await check;
  assert.equal(session.phase.value, 'unreachable');
  assert.equal(session.error.value.message, 'connect refused');
  assert.equal(session.checking.value, false);

  t.mock.timers.tick(999);
  assert.equal(host.calls(), 1);
  t.mock.timers.tick(1);
  assert.equal(host.calls(), 2, 'the first retry comes after one second');
  assert.equal(session.phase.value, 'unreachable', 'the page does not flash while retrying');
  host.fail(1);
  await new Promise(setImmediate);

  t.mock.timers.tick(1999);
  assert.equal(host.calls(), 2, 'the second retry waits longer');
  // The button asks at once and replaces the scheduled retry.
  check = session.refresh();
  assert.equal(host.calls(), 3);
  t.mock.timers.tick(5000);
  assert.equal(host.calls(), 3);
  host.answer(2, SIGNED_IN);
  await check;
  assert.equal(session.error.value, null);
  assert.equal(session.phase.value, 'settled');
  assert.deepEqual(session.auth.value, SIGNED_IN);
  session.dispose();
});

test('a check that never answers ends in a visible failure', async (t) => {
  t.mock.timers.enable({ apis: ['setTimeout'] });
  const host = fakeHost();
  const session = createAuthSession({ fetchStatus: host.fetchStatus, timeoutMs: 8000 });
  const check = session.refresh();
  t.mock.timers.tick(8000);
  assert.equal(await check, false);
  assert.equal(session.phase.value, 'unreachable');
  session.dispose();
});

test('signing out clears the login at once and a late answer cannot restore it', async () => {
  const host = fakeHost();
  const session = createAuthSession({ fetchStatus: host.fetchStatus });
  const first = session.refresh();
  host.answer(0, SIGNED_IN);
  await first;

  const late = session.refresh();
  session.clear();
  assert.equal(session.auth.value, null);
  assert.equal(session.phase.value, 'settled', 'the login page shows, not a loading or an empty page');
  host.answer(1, SIGNED_IN);
  await late;
  assert.equal(session.auth.value, null);
  session.dispose();
});
