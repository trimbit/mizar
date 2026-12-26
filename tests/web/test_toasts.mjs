import assert from 'node:assert/strict';
import test from 'node:test';

import { createToasts } from '../../src_assets/common/assets/web/admin/lib/toasts.ts';

const messages = (store) => store.toasts.value.map((toast) => toast.message);

test('errors stay until they are closed while other toasts leave by themselves', (t) => {
  t.mock.timers.enable({ apis: ['setTimeout', 'Date'] });
  const store = createToasts();
  store.push({ tone: 'ok', message: 'saved' });
  store.push({ tone: 'danger', message: 'failed' });
  store.push({ tone: 'info', message: 'deleted', action: { label: 'Undo', run() {} } });

  t.mock.timers.tick(3600);
  assert.deepEqual(messages(store), ['failed', 'deleted']);
  t.mock.timers.tick(6400);
  assert.deepEqual(messages(store), ['failed'], 'a toast with an action leaves more time');
  t.mock.timers.tick(600_000);
  assert.deepEqual(messages(store), ['failed']);
  store.dismiss(store.toasts.value[0].id);
  assert.deepEqual(messages(store), []);
});

test('a toast does not disappear while it is being read', (t) => {
  t.mock.timers.enable({ apis: ['setTimeout', 'Date'] });
  const store = createToasts();
  store.push({ tone: 'ok', message: 'saved' });
  t.mock.timers.tick(3500);
  store.pause();
  store.push({ tone: 'ok', message: 'second' });
  t.mock.timers.tick(60_000);
  assert.deepEqual(messages(store), ['saved', 'second']);

  store.resume();
  t.mock.timers.tick(1499);
  assert.deepEqual(messages(store), ['saved', 'second'], 'it does not vanish right after the pointer leaves');
  t.mock.timers.tick(1);
  assert.deepEqual(messages(store), ['second']);
  t.mock.timers.tick(2100);
  assert.deepEqual(messages(store), []);
});

test('the same error is shown once and an action runs once', () => {
  const store = createToasts();
  store.push({ tone: 'danger', message: 'failed' });
  store.push({ tone: 'danger', message: 'other' });
  store.push({ tone: 'danger', message: 'failed' });
  assert.deepEqual(messages(store), ['other', 'failed']);

  let undone = 0;
  store.push({ tone: 'ok', message: 'deleted', action: { label: 'Undo', run: () => { undone += 1; } } });
  const { id } = store.toasts.value.at(-1);
  store.runAction(id);
  store.runAction(id);
  assert.equal(undone, 1);
  assert.deepEqual(messages(store), ['other', 'failed']);
});
