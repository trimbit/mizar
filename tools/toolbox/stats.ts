export type Session = {
  id: string;
  type: string;
  clientName: string;
  startedAt: number;
  elapsedMs: number;
  width: number;
  height: number;
  fps: number;
  codec: string;
  targetKbps: number;
  videoFrames: number;
  videoBytes: number;
  encodeUs: number;
  timedFrames: number;
  displayId?: number;
  capturedFrames?: number;
  sentFrames?: number;
  outputUs?: number[];
  rttMs?: number;
  lossPct?: number;
};
export type Host = {
  cpuBusy?: number;
  cpuIdle?: number;
  gpuPercent?: number;
  usedBytes?: number;
  memoryBytes?: number;
};
export type Client = {
  fps?: number;
  decodeMs?: number;
  bufferMs?: number;
  drops?: number;
  composite?: number;
  render?: number;
};
export type Sample = {
  time: number;
  ms: number;
  capture?: number;
  output: number;
  sent?: number;
  mbps: number;
  encodeMs?: number;
  rttMs?: number;
  lossPct?: number;
  cpu?: number;
  gpu?: number;
  memory?: number;
  client?: Client;
  frames: number;
  timed: number;
  encodeUs: number;
  bytes: number;
};
export const scenes = [
  '静态排版',
  '滚动排版',
  '匀速运动',
  '全屏平移',
  '高频纹理',
  '硬切场',
  '综合负载',
  '观察当前应用',
];
export function same(a: Session, b: Session) {
  return (
    a.id === b.id &&
    a.startedAt === b.startedAt &&
    a.type === b.type &&
    a.width === b.width &&
    a.height === b.height &&
    a.fps === b.fps &&
    a.codec === b.codec &&
    a.displayId === b.displayId &&
    a.targetKbps === b.targetKbps
  );
}
export function interval(
  a: Session,
  b: Session,
  time: number,
  host: Host = {},
  prev: Host = {},
  client?: Client,
) {
  const ms = b.elapsedMs - a.elapsedMs;
  const frames = b.videoFrames - a.videoFrames,
    timed = b.timedFrames - a.timedFrames;
  const bytes = b.videoBytes - a.videoBytes,
    encodeUs = b.encodeUs - a.encodeUs;
  if (
    !same(a, b) ||
    !(ms > 0) ||
    ![frames, timed, bytes, encodeUs].every((x) => Number.isFinite(x) && x >= 0)
  )
    return;
  const rate = (x?: number, y?: number) =>
    x != null && y != null && y >= x ? ((y - x) * 1000) / ms : undefined;
  const busy = (host.cpuBusy ?? NaN) - (prev.cpuBusy ?? NaN),
    idle = (host.cpuIdle ?? NaN) - (prev.cpuIdle ?? NaN);
  const sample: Sample = {
    time,
    ms,
    frames,
    timed,
    bytes,
    encodeUs,
    output: (frames * 1000) / ms,
    mbps: (bytes * 0.008) / ms,
    capture: rate(a.capturedFrames, b.capturedFrames),
    sent: rate(a.sentFrames, b.sentFrames),
    encodeMs: timed ? encodeUs / 1000 / timed : undefined,
    rttMs: b.rttMs,
    lossPct: b.lossPct,
    cpu: busy >= 0 && idle >= 0 && busy + idle > 0 ? (busy * 100) / (busy + idle) : undefined,
    gpu: host.gpuPercent,
    memory:
      host.memoryBytes && host.usedBytes != null ? (host.usedBytes * 100) / host.memoryBytes : undefined,
    client,
  };
  const ring = b.outputUs,
    gaps: number[] = [];
  const overflow = !!ring && frames >= ring.length;
  if (ring?.length && !overflow) {
    for (let i = Math.max(1, a.videoFrames); i < b.videoFrames; i++) {
      const gap = (ring[i % ring.length] - ring[(i - 1) % ring.length]) / 1000;
      if (gap >= 0) gaps.push(gap);
    }
  }
  return { sample, gaps, overflow };
}
export function summarize(gaps: number[], fps: number) {
  const n = gaps.length;
  if (!n) return null;
  const sorted = [...gaps].sort((a, b) => a - b);
  const percentile = (p: number) => sorted[Math.ceil(p * n) - 1];
  const tail = sorted.slice(-Math.ceil(n / 100));
  const slow = tail.reduce((s, v) => s + v, 0);
  const over = (ms: number) => sorted.filter((v) => v > ms).length;
  return {
    intervals: n,
    p95: percentile(0.95),
    p99: percentile(0.99),
    max: sorted[n - 1],
    low1: slow > 0 ? (1000 * tail.length) / slow : null,
    over1_5: over(1500 / fps),
    over2: over(2000 / fps),
    over3: over(3000 / fps),
    over50: over(50),
    over100: over(100),
  };
}
export function aggregate(rows: Sample[]) {
  const total = (key: 'ms' | 'frames' | 'bytes' | 'timed' | 'encodeUs') =>
    rows.reduce((a, s) => a + s[key], 0);
  const ms = total('ms'),
    timed = total('timed');
  if (!ms) return null;
  const avg = (get: (s: Sample) => number | undefined) => {
    let sum = 0,
      span = 0;
    for (const s of rows) {
      const x = get(s);
      if (x != null) {
        sum += x * s.ms;
        span += s.ms;
      }
    }
    return span ? sum / span : undefined;
  };
  return {
    ms,
    output: (total('frames') * 1000) / ms,
    mbps: (total('bytes') * 0.008) / ms,
    encodeMs: timed ? total('encodeUs') / timed / 1000 : undefined,
    capture: avg((s) => s.capture),
    sent: avg((s) => s.sent),
    rttMs: avg((s) => s.rttMs),
    lossPct: avg((s) => s.lossPct),
    cpu: avg((s) => s.cpu),
    gpu: avg((s) => s.gpu),
    decoded: avg((s) => s.client?.fps),
    decodeMs: avg((s) => s.client?.decodeMs),
    composite: avg((s) => s.client?.composite),
  };
}
export function diagnose(s: ReturnType<typeof aggregate>, target: number, dynamic: boolean) {
  const hints: string[] = [];
  if (!s) return hints;
  if (dynamic && s.capture != null && s.capture < target * 0.94)
    hints.push('捕获回调偏低，检查源帧率和显示刷新率');
  if (s.capture != null && s.output < s.capture * 0.94) hints.push('输出低于捕获，检查编码负载及限帧设置');
  if (s.sent != null && s.sent < s.output * 0.94) hints.push('发送低于输出，检查传输队列');
  if ((s.lossPct ?? 0) > 1) hints.push('存在丢包，检查网络及码率');
  if (s.decoded != null && s.sent != null && s.decoded < s.sent * 0.94)
    hints.push('解码低于发送，检查接收及解码能力');
  if (s.composite != null && s.decoded != null && s.composite < s.decoded * 0.94)
    hints.push('视频回调偏低，检查合成调度或页面是否被遮挡');
  return hints;
}
