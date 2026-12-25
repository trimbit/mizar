import test from 'node:test';
import assert from 'node:assert/strict';
import { getSoundState, toggleSound } from '../../src_assets/common/assets/web/play/sound_state.js';
import {
  hasPendingReconnect,
  pickReconnectSettings,
} from '../../src_assets/common/assets/web/play/play_settings.js';

test('sound counts as off when muted, blocked by the browser, or dragged to zero', () => {
  assert.deepEqual(getSoundState({ volume: 80, muteAudio: false }), { silent: false, blocked: false });
  assert.deepEqual(getSoundState({ volume: 80, muteAudio: true }), { silent: true, blocked: false });
  assert.deepEqual(getSoundState({ volume: 80, muteAudio: false }, { autoplayMuted: true }), {
    silent: true,
    blocked: true,
  });
  assert.equal(getSoundState({ volume: 0, muteAudio: false }).silent, true);
  // iPhone and iPad ignore the page volume, so a stored zero does not silence them
  assert.equal(getSoundState({ volume: 0, muteAudio: false }, { volumeAdjustable: false }).silent, false);
});

test('the speaker button always ends up audible when sound was off', () => {
  assert.deepEqual(toggleSound({ volume: 80, muteAudio: false }), { muteAudio: true, volume: 80 });
  assert.deepEqual(toggleSound({ volume: 80, muteAudio: true }), { muteAudio: false, volume: 80 });
  assert.deepEqual(toggleSound({ volume: 80, muteAudio: false }, { autoplayMuted: true }), {
    muteAudio: false,
    volume: 80,
  });
  assert.deepEqual(toggleSound({ volume: 0, muteAudio: false }, { lastAudibleVolume: 34 }), {
    muteAudio: false,
    volume: 34,
  });
  assert.equal(toggleSound({ volume: 0, muteAudio: false }, { volumeAdjustable: false }).muteAudio, true);
});

test('reconnect is suggested for changed settings, never for a host fallback', () => {
  const form = { bitDepth: 10, enableMic: true, volume: 40 };
  const requested = pickReconnectSettings(form);
  assert.equal(hasPendingReconnect(form, requested), false);
  assert.equal(hasPendingReconnect({ ...form, volume: 90, muteAudio: true }, requested), false);
  assert.equal(hasPendingReconnect({ ...form, bitDepth: 8 }, requested), true);
  assert.equal(hasPendingReconnect({ ...form, audioVbr: false }, requested), true);
  assert.equal(hasPendingReconnect(form, undefined), false);
});
