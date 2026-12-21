import assert from 'node:assert/strict';
import test from 'node:test';

import { appendSample, measureStatus, metric } from '../../src_assets/common/assets/web/admin/lib/metrics.ts';

const previous = {
  hostMetrics: {
    sampledAtMs: 4000, cpuBusy: 200, cpuIdle: 800,
    interfaces: { 1: { sent: 100, received: 50 }, 2: { sent: 100000, received: 10000 } },
  },
  activeSessions: [
    { id: 'a', elapsedMs: 3000, videoFrames: 100, videoBytes: 500, timedFrames: 80, encodeUs: 1000 },
  ],
};

const current = {
  hostMetrics: {
    sampledAtMs: 6000, cpuBusy: 300, cpuIdle: 1100, gpuPercent: 0, usedBytes: 200, memoryBytes: 400,
    interfaces: { 1: { sent: 2000100, received: 1000050 }, 3: { sent: 5000000, received: 900 } },
  },
  activeSessions: [
    { id: 'b', elapsedMs: 1000, videoFrames: 50, videoBytes: 2000 },
    { id: 'a', elapsedMs: 5000, videoFrames: 220, videoBytes: 5000500, timedFrames: 180, encodeUs: 301000 },
  ],
};

test('host and per-stream rates use the elapsed time and persistent IDs across reordering', () => {
  const sample = measureStatus(current, previous);
  assert.deepEqual(sample.streams.a, { fps: 60, mbps: 20, encodeMs: 3 });
  assert.deepEqual(sample.streams.b, {});
  assert.equal(sample.cpu, 25);
  assert.equal(sample.gpu, 0);
  assert.equal(sample.memory, 50);
  assert.equal(sample.upload, 8);
  assert.equal(sample.download, 4);
});

test('missing samples, sleep and rolled back counters never become zero or negative rates', () => {
  assert.equal(metric(measureStatus(current).cpu), '—');
  assert.equal(metric(0), '0.0');
  assert.equal(measureStatus(previous, current).upload, undefined);
  const late = structuredClone(current);
  late.hostMetrics.sampledAtMs += 60000;
  late.activeSessions[1].elapsedMs += 60000;
  assert.equal(measureStatus(late, previous).streams.a.fps, undefined);
  assert.equal(measureStatus(late, previous).cpu, undefined);
  const reset = structuredClone(current);
  reset.activeSessions[1].videoBytes = 0;
  assert.equal(measureStatus(reset, previous).streams.a.mbps, undefined);
});

test('a minute of samples is bounded and resets after a host clock change', () => {
  const timeline = Array.from({ length: 100 }, (_, i) => ({ at: i * 1000 })).reduce(appendSample, []);
  assert.equal(timeline.length, 61);
  assert.equal(timeline[0].at, 39000);
  assert.deepEqual(appendSample(timeline, { at: 10 }), [{ at: 10 }]);
});
