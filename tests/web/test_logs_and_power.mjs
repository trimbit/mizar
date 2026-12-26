import assert from 'node:assert/strict';
import test from 'node:test';

import { runHostPower } from '../../src_assets/common/assets/web/admin/lib/hostPower.ts';
import { createLogFollower } from '../../src_assets/common/assets/web/admin/lib/logFollower.ts';

/** A log box that clamps like a browser and reports a scroll only when the position changed. */
function createLog() {
  let top = 0;
  const box = {
    scrollHeight: 1000,
    clientHeight: 300,
    get scrollTop() { return top; },
    set scrollTop(value) { top = Math.max(0, Math.min(value, this.scrollHeight - this.clientHeight)); },
  };
  let resumed = 0;
  const follower = createLogFollower({ box: () => box, onResume: () => { resumed += 1; } });
  follower.refresh();
  follower.onScroll();
  return {
    box, follower,
    resumed: () => resumed,
    scrollTo(value) { box.scrollTop = value; follower.onScroll(); },
    addLines(px) { box.scrollHeight += px; follower.refresh(); follower.onScroll(); },
  };
}

test('new lines keep the end in view while following', () => {
  const log = createLog();
  assert.equal(log.box.scrollTop, 700);
  log.addLines(190);
  assert.equal(log.box.scrollTop, 890);
  assert.equal(log.follower.following.value, true);
});

test('scrolling away by more than a line stops following, and new lines do not move the page', () => {
  const log = createLog();
  log.scrollTo(690);
  assert.equal(log.follower.following.value, true, 'half a line is still the end');
  log.scrollTo(400);
  assert.equal(log.follower.following.value, false);
  log.addLines(190);
  assert.equal(log.box.scrollTop, 400);
});

test('scrolling back to the end follows again and fetches what was missed', () => {
  const log = createLog();
  log.scrollTo(100);
  log.scrollTo(695);
  assert.equal(log.follower.following.value, true);
  assert.equal(log.resumed(), 1);
  log.addLines(190);
  assert.equal(log.box.scrollTop, 890);
});

test('jumping to an issue near the end does not count as going back to the end', () => {
  const log = createLog();
  log.scrollTo(100);
  log.follower.pauseAt(() => { log.box.scrollTop = 1000; });
  log.follower.onScroll();
  assert.equal(log.follower.following.value, false);
  assert.equal(log.resumed(), 0);
  log.scrollTo(300);
  log.scrollTo(700);
  assert.equal(log.follower.following.value, true, 'the reader can still return to the end');
});

test('the switch goes to the end when it is turned on', () => {
  const log = createLog();
  log.follower.set(false);
  log.scrollTo(100);
  log.follower.set(true);
  assert.equal(log.box.scrollTop, 700);
  assert.equal(log.resumed(), 1);
});

async function runWithHost(respond, action = 'restart') {
  const toasts = [];
  const requests = [];
  const originalFetch = globalThis.fetch;
  globalThis.fetch = async (url, init) => {
    requests.push(`${init.method} ${url}`);
    return respond(toasts);
  };
  try {
    const accepted = await runHostPower(action, {
      t: (key, params) => (params ? `${key} ${params.reason}` : key),
      toast: (toast) => toasts.push(toast),
      done: 'done',
      failed: 'failed',
    });
    return { accepted, toasts, requests };
  } finally {
    globalThis.fetch = originalFetch;
  }
}

test('a restart is announced only after the host accepted it', async () => {
  const { accepted, toasts, requests } = await runWithHost((shown) => {
    assert.equal(shown.length, 0, 'nothing is announced while the request is open');
    return new Response('{"status":true,"restarting":true}');
  });
  assert.equal(accepted, true);
  assert.deepEqual(requests, ['POST /api/restart']);
  assert.deepEqual(toasts, [{ tone: 'info', message: 'done' }]);
});

test('a restart or quit that did not happen is an error with the reason and a retry', async () => {
  const rejected = await runWithHost(() => new Response('{"error":"Unauthorized"}', { status: 401 }));
  assert.equal(rejected.accepted, false);
  assert.equal(rejected.toasts.length, 1);
  assert.equal(rejected.toasts[0].tone, 'danger');
  assert.equal(rejected.toasts[0].message, 'failed play.host_error_unauthorized');
  assert.equal(rejected.toasts[0].action.label, 'common.retry');

  const offline = await runWithHost(() => { throw new TypeError('Failed to fetch'); }, 'quit');
  assert.deepEqual(offline.requests, ['POST /api/shutdown']);
  assert.equal(offline.toasts[0].message, 'failed common.noAnswer');
});
