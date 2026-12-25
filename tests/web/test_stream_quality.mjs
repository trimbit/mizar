import assert from 'node:assert/strict';
import test from 'node:test';
import {
  classifyStreamQuality,
  createStreamQualityTracker,
  describeStreamStatus,
} from '../../src_assets/common/assets/web/play/stream_quality.js';

const good = { fps: 60, bitrateMbps: 18, rttMs: 12, decodeMs: 3, lossPct: 0, freezeCount: 0 };

function feed(tracker, sample, fromSec, seconds, stepSec = 1) {
  let last;
  for (let t = fromSec; t <= fromSec + seconds; t += stepSec) last = tracker.push(sample, t * 1000);
  return last;
}

test('static content with low FPS stays good', () => {
  assert.equal(classifyStreamQuality({ ...good, fps: 1, bitrateMbps: 0.05 }).level, 'good');
  assert.equal(classifyStreamQuality({ ...good, bitrateMbps: 0.05, lossPct: 20 }).level, 'good');
  assert.equal(classifyStreamQuality({}).level, 'good');
  assert.equal(classifyStreamQuality({ rttMs: NaN, lossPct: undefined }).level, 'good');
});

test('the most severe problem is reported, with loss winning ties', () => {
  assert.deepEqual(classifyStreamQuality({ ...good, rttMs: 90 }), { level: 'fair', reason: 'latency', value: 90 });
  assert.deepEqual(classifyStreamQuality({ ...good, rttMs: 90, decodeMs: 70 }), {
    level: 'poor',
    reason: 'decode',
    value: 70,
  });
  assert.equal(classifyStreamQuality({ ...good, rttMs: 380, lossPct: 14.5 }).reason, 'loss');
});

test('one bad sample never changes the verdict; a sustained one does within three seconds', () => {
  const tracker = createStreamQualityTracker();
  feed(tracker, good, 0, 3);
  assert.equal(tracker.push({ ...good, rttMs: 400 }, 4000).level, 'good');
  assert.equal(tracker.push(good, 5000).level, 'good');
  assert.equal(feed(tracker, { ...good, rttMs: 400 }, 6, 1).level, 'good');
  assert.equal(tracker.push({ ...good, rttMs: 400 }, 8000).level, 'poor');
});

test('recovery is slower than warning and flapping around a threshold does not flicker', () => {
  const tracker = createStreamQualityTracker();
  const bad = { ...good, rttMs: 100 };
  assert.equal(feed(tracker, bad, 0, 2).level, 'fair');
  for (let t = 3; t < 20; t += 1) {
    assert.equal(tracker.push(t % 2 ? good : bad, t * 1000).level, 'fair', `second ${t}`);
  }
  // The last flap ended with a good sample at t=19, so recovery is due at t=23.
  assert.equal(feed(tracker, good, 20, 2).level, 'fair');
  assert.equal(tracker.push(good, 23_000).level, 'good');
});

test('the shown reason stays put while it still holds, and its value stays live', () => {
  const tracker = createStreamQualityTracker();
  feed(tracker, { ...good, rttMs: 100 }, 0, 2);
  const next = tracker.push({ ...good, rttMs: 120, lossPct: 3 }, 3000);
  assert.deepEqual(next, { level: 'fair', reason: 'latency', value: 120 });
  assert.equal(tracker.push({ ...good, rttMs: 20, lossPct: 3 }, 4000).reason, 'loss');
});

test('freezes count only while recent and only when new', () => {
  const tracker = createStreamQualityTracker();
  tracker.push({ ...good, freezeCount: 7 }, 0);
  assert.equal(feed(tracker, { ...good, freezeCount: 7 }, 1, 4).level, 'good');
  assert.equal(feed(tracker, { ...good, freezeCount: 8 }, 6, 2).reason, 'freeze');
  assert.equal(feed(tracker, { ...good, freezeCount: 8 }, 9, 12).level, 'good');
  assert.equal(tracker.reset().level, 'good');
});

test('slow background polling still converges', () => {
  const tracker = createStreamQualityTracker();
  assert.equal(feed(tracker, { ...good, lossPct: 10 }, 0, 5, 5).level, 'poor');
});

test('status text covers connection state first and avoids repeating a visible number', () => {
  const poor = { level: 'poor', reason: 'loss', value: 14.5 };
  assert.equal(describeStreamStatus('connected', { level: 'good' }).tone, 'ok');
  assert.deepEqual(describeStreamStatus('connected', poor), {
    tone: 'err',
    labelKey: 'play.status_loss',
    value: '14.5%',
    hintKey: 'play.status_loss_hint',
    degraded: true,
  });
  assert.equal(describeStreamStatus('connected', poor, { shownStats: { loss: true } }).value, '');
  assert.equal(describeStreamStatus('disconnected', { level: 'good' }).labelKey, 'play.status_reconnecting');
  assert.equal(describeStreamStatus('failed', { level: 'good' }).tone, 'err');
  assert.equal(describeStreamStatus('new', null).labelKey, 'play.status_connecting');
});
