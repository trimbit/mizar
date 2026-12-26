import assert from 'node:assert/strict';
import test from 'node:test';
import {
  createDrawerFocusReturn,
  nextRowIndex,
} from '../../src_assets/common/assets/web/play/drawer_focus.js';

function setup(t) {
  const prevDocument = globalThis.document;
  const doc = { body: { tagName: 'BODY' }, activeElement: null };
  doc.activeElement = doc.body;
  globalThis.document = doc;
  t.after(() => {
    globalThis.document = prevDocument;
  });
  const element = (props = {}) => {
    const el = { isConnected: true, focus: () => (doc.activeElement = el), ...props };
    return el;
  };
  return { doc, element };
}

const isInDrawer = (el) => Boolean(el?.drawer);

test('closing a drawer returns the focus to the button that opened it', (t) => {
  const { doc, element } = setup(t);
  const trigger = element();
  const row = element({ drawer: true });
  const focusReturn = createDrawerFocusReturn();

  trigger.focus();
  focusReturn.remember();
  row.focus();
  focusReturn.restore(isInDrawer);
  assert.equal(doc.activeElement, trigger);

  focusReturn.remember();
  doc.activeElement = doc.body;
  focusReturn.restore(isInDrawer);
  assert.equal(doc.activeElement, trigger, 'also when the focused row was already removed');
});

test('closing a drawer leaves the focus where the user has since put it', (t) => {
  const { doc, element } = setup(t);
  const trigger = element();
  const field = element();
  const focusReturn = createDrawerFocusReturn();

  trigger.focus();
  focusReturn.remember();
  field.focus();
  focusReturn.restore(isInDrawer);
  assert.equal(doc.activeElement, field);
});

test('nothing is focused when the opener is gone or there was none', (t) => {
  const { doc, element } = setup(t);
  const trigger = element();
  const row = element({ drawer: true });
  const focusReturn = createDrawerFocusReturn();

  trigger.focus();
  focusReturn.remember();
  trigger.isConnected = false;
  row.focus();
  focusReturn.restore(isInDrawer);
  assert.equal(doc.activeElement, row);

  doc.activeElement = doc.body;
  focusReturn.remember();
  row.focus();
  focusReturn.restore(isInDrawer);
  assert.equal(doc.activeElement, row);
});

test('arrow keys walk the file rows and stop at both ends', () => {
  const step = (current, delta, count = 3) => nextRowIndex({ current, count, step: delta });
  assert.equal(step(-1, 1), 0, 'Down enters the list from the filter box or a button');
  assert.equal(step(-1, -1), null);
  assert.equal(step(0, 1), 1);
  assert.equal(step(2, 1), 2);
  assert.equal(step(1, -1), 0);
  assert.equal(step(0, -1), 0);
  assert.equal(step(-1, 1, 0), null, 'an empty folder has nowhere to go');
});
