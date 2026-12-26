import type { ActiveSession, HostMetrics, ServerStatus } from './api.ts';

export interface StreamRates {
  fps?: number;
  mbps?: number;
  encodeMs?: number;
}

export interface Sample {
  at: number;
  cpu?: number;
  gpu?: number;
  memory?: number;
  upload?: number;
  download?: number;
  streams: Record<string, StreamRates>;
}

function delta(next?: number, last?: number): number | undefined {
  if (next == null || last == null || !Number.isFinite(next - last) || next < last) return;
  return next - last;
}

// Don't interpolate across sleep, host restarts, a missing reading or a changed session.
function interval(next?: number, last?: number): number | undefined {
  const ms = delta(next, last);
  return ms && ms >= 250 && ms <= 12000 ? ms : undefined;
}

export function sessionName(session: ActiveSession): string {
  return session.clientName || (session.type === 'webrtc' ? 'WebRTC' : 'Moonlight');
}

function streamRates(current: ActiveSession, last?: ActiveSession): StreamRates {
  const ms = interval(current.elapsedMs, last?.elapsedMs);
  if (!ms || !last || current.startedAt !== last.startedAt) return {};
  const bytes = delta(current.videoBytes, last.videoBytes);
  const frames = delta(current.videoFrames, last.videoFrames);
  const timed = delta(current.timedFrames, last.timedFrames);
  const us = delta(current.encodeUs, last.encodeUs);
  return {
    fps: frames == null ? undefined : frames * 1000 / ms,
    mbps: bytes == null ? undefined : bytes * 8 / (1000 * ms),
    encodeMs: !timed || us == null ? undefined : us / timed / 1000,
  };
}

function traffic(current: HostMetrics, last: HostMetrics, key: 'sent' | 'received', ms: number) {
  let total: number | undefined;
  for (const [id, now] of Object.entries(current.interfaces ?? {})) {
    const bytes = delta(now[key], last.interfaces?.[id]?.[key]);
    if (bytes != null) total = (total ?? 0) + bytes;
  }
  return total == null ? undefined : total * 8 / (1000 * ms);
}

export function measureStatus(status: ServerStatus, previous?: ServerStatus): Sample {
  const current = status.hostMetrics;
  const last = previous?.hostMetrics;
  const streams = Object.fromEntries(status.activeSessions.map((s) =>
    [s.id, streamRates(s, previous?.activeSessions.find((p) => p.id === s.id))],
  ));
  const sample: Sample = { at: current?.sampledAtMs ?? status.uptimeSeconds * 1000, streams };
  if (!current) return sample;
  sample.gpu = current.gpuPercent;
  if (current.memoryBytes && current.usedBytes != null) {
    sample.memory = Math.min(100, current.usedBytes / current.memoryBytes * 100);
  }
  const ms = interval(current.sampledAtMs, last?.sampledAtMs);
  if (!ms || !last) return sample;
  const busy = delta(current.cpuBusy, last.cpuBusy);
  const idle = delta(current.cpuIdle, last.cpuIdle);
  if (busy != null && idle != null && busy + idle > 0) sample.cpu = busy / (busy + idle) * 100;
  sample.upload = traffic(current, last, 'sent', ms);
  sample.download = traffic(current, last, 'received', ms);
  return sample;
}

export function appendSample(samples: Sample[], sample: Sample): Sample[] {
  const retained = samples.filter((s) => s.at < sample.at && sample.at - s.at <= 60000);
  return [...retained, sample].slice(-61);
}

export function metric(value?: number, decimals = 1): string {
  return value == null || !Number.isFinite(value) ? '—' : value.toFixed(decimals);
}
