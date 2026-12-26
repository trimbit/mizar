import assert from 'node:assert/strict';
import test, { after, before } from 'node:test';

import { createDraftGuard } from '../../src_assets/common/assets/web/admin/lib/draftGuard.ts';
import { createEditSession } from '../../src_assets/common/assets/web/play/custom_edit_session.js';
import { createComponentRenderer } from './helpers/render.mjs';

let renderer;
before(async () => {
  renderer = await createComponentRenderer();
});
after(() => renderer.close());

function openAppEditor(locked = () => false) {
  const editor = { open: true, form: { name: 'Steam', 'prep-cmd': [{ do: 'a' }] } };
  const guard = createDraftGuard({
    read: () => editor.form,
    close: () => { editor.open = false; },
    locked,
  });
  guard.begin();
  return { editor, guard };
}

test('an app editor without changes closes right away', () => {
  const { editor, guard } = openAppEditor();
  guard.requestClose();
  assert.equal(editor.open, false);
  assert.equal(guard.asking.value, false);
});

test('an app editor with changes asks first and keeps them until they are discarded', () => {
  const { editor, guard } = openAppEditor();
  editor.form['prep-cmd'][0].do = 'b';
  guard.requestClose();
  assert.equal(editor.open, true);
  assert.equal(guard.asking.value, true);

  guard.keep();
  assert.equal(editor.open, true);
  assert.equal(editor.form['prep-cmd'][0].do, 'b');

  guard.requestClose();
  guard.discard();
  assert.equal(editor.open, false);
  assert.equal(guard.asking.value, false);
});

test('changing a value back leaves nothing to ask about', () => {
  const { editor, guard } = openAppEditor();
  editor.form.name = 'Other';
  editor.form.name = 'Steam';
  guard.requestClose();
  assert.equal(editor.open, false);
});

test('an app editor stays open while it is saving', () => {
  const { editor, guard } = openAppEditor(() => true);
  guard.requestClose();
  assert.equal(editor.open, true);
  assert.equal(guard.asking.value, false);
});

function openButtonEditor() {
  const state = { activeProfileId: 'a', profiles: [{ id: 'a', buttons: [{ id: 1, x: 10 }] }, { id: 'b', buttons: [] }] };
  const session = createEditSession({
    snapshot: () => structuredClone(state),
    restore: (snap) => Object.assign(state, structuredClone(snap)),
  });
  session.begin();
  return { state, session };
}

test('abandoned button edits are put back and handed over so they can be restored', () => {
  const { state, session } = openButtonEditor();
  state.profiles[0].buttons[0].x = 80;
  assert.equal(session.hasChanges(), true);

  const draft = session.abandon();
  assert.equal(state.profiles[0].buttons[0].x, 10);
  assert.equal(draft.profiles[0].buttons[0].x, 80);
  assert.equal(session.hasChanges(), false);
});

test('looking at another layout is not an edit, and leaving goes back to the first one', () => {
  const { state, session } = openButtonEditor();
  state.activeProfileId = 'b';
  assert.equal(session.hasChanges(), false);
  assert.equal(session.abandon(), null);
  assert.equal(state.activeProfileId, 'a');
});

test('finished edits are kept', () => {
  const { state, session } = openButtonEditor();
  state.profiles[0].buttons[0].x = 80;
  session.end();
  assert.equal(session.abandon(), null);
  assert.equal(state.profiles[0].buttons[0].x, 80);
});

test('leaving the button editor offers to keep editing first', async () => {
  const html = await renderer.render('CustomEditDiscardPrompt.vue', {});
  assert.match(html, /role="alertdialog"/);
  assert.ok(html.indexOf('继续编辑') < html.lastIndexOf('放弃'));
});
