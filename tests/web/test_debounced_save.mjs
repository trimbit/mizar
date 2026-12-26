import assert from 'node:assert/strict';
import test from 'node:test';

import { createDebouncedSave } from '../../src_assets/common/assets/web/play/debounced_save.js';

test('typing writes once, after it stopped', (t) => {
  t.mock.timers.enable({ apis: ['setTimeout'] });
  let writes = 0;
  const pending = createDebouncedSave(() => { writes += 1; });
  for (let i = 0; i < 20; i += 1) {
    pending.schedule();
    t.mock.timers.tick(50);
  }
  assert.equal(writes, 0);
  t.mock.timers.tick(300);
  assert.equal(writes, 1);
});

test('leaving writes a waiting change right away and only once', (t) => {
  t.mock.timers.enable({ apis: ['setTimeout'] });
  let writes = 0;
  const pending = createDebouncedSave(() => { writes += 1; });
  pending.flush();
  assert.equal(writes, 0, 'nothing to write');
  pending.schedule();
  pending.flush();
  assert.equal(writes, 1);
  pending.flush();
  t.mock.timers.tick(1000);
  assert.equal(writes, 1);
});
