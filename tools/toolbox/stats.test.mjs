import test from 'node:test';
import assert from 'node:assert/strict';
import { interval, aggregate, summarize, diagnose } from './stats.ts';
import { report } from './monitor.ts';
const a = {
  id: 'redacted',
  clientName: 'private',
  address: 'private',
  startedAt: 10,
  elapsedMs: 1000,
  type: 'moonlight',
  fps: 60,
  width: 1920,
  height: 1080,
  codec: 'HEVC',
  targetKbps: 20000,
  videoFrames: 3,
  videoBytes: 100000,
  timedFrames: 2,
  encodeUs: 1000,
};
const b = {
  ...a,
  elapsedMs: 1040,
  videoFrames: 5,
  videoBytes: 120000,
  outputUs: [80000, 20000, 40000, 60000],
};
test('wraps the timing ring, rejects stale sessions and distinguishes missing measurements', () => {
  const { sample, gaps } = interval(a, b, 40);
  assert.deepEqual(gaps, [20, 20]);
  assert.equal(sample.output, 50);
  assert.equal(sample.mbps, 4);
  assert.equal(sample.capture, undefined);
  assert.equal(sample.encodeMs, undefined);
  assert.equal(interval(a, { ...b, startedAt: 11 }, 40), undefined);
  assert.equal(interval(a, { ...b, videoFrames: 0 }, 40), undefined);
  assert.equal(interval(a, { ...b, displayId: 8 }, 40), undefined);
  const lost = interval(a, { ...b, videoFrames: 7 }, 40);
  assert.deepEqual(lost.gaps, []);
  assert.equal(lost.overflow, true);
});
test('weights by duration and timed frame count, not polling frequency', () => {
  const c = { ...b, elapsedMs: 1200, videoFrames: 11, timedFrames: 4, encodeUs: 7000 };
  const summary = aggregate([interval(a, b, 40).sample, interval(b, c, 200).sample]);
  assert.equal(summary.output, 40);
  assert.equal(summary.encodeMs, 3);
  assert.deepEqual(diagnose(summary, 60, true), []);
  assert.ok(diagnose({ ...summary, capture: 60 }, 60, true).length);
});
test('nearest-rank percentile and slowest 1% retain stalls', () => {
  const p = summarize([...Array(99).fill(10), 125], 100);
  assert.equal(p.low1, 8);
  assert.equal(p.p99, 10);
  assert.equal(p.over100, 1);
  assert.equal(summarize([], 60), null);
});
test('reports retain coverage warnings and omit identifiers, ring, and display names', () => {
  const r = {
    start: 0,
    session: b,
    mode: 7,
    target: 60,
    seconds: 10,
    done: true,
    rows: [interval(a, b, 40).sample],
    gaps: [20],
    times: [],
    warnings: new Set(),
    screen: { name: 'private', hz: 60 },
  };
  const out = report(r, '');
  assert.equal(out.quality, '无效');
  assert.doesNotMatch(JSON.stringify(out), /private|redacted|outputUs/);
  assert.equal(
    report({ ...r, session: undefined, mode: 2, times: Array(600).fill(0) }, '').quality,
    '部分有效',
  );
  assert.equal(
    report({ ...r, session: undefined, mode: 2, times: Array(600).fill(0) }, '取消').quality,
    '无效',
  );
});
