import { computed, onMounted, onUnmounted, ref, shallowRef } from 'vue';
import { aggregate, diagnose, interval, same, scenes, summarize } from './stats.ts';
import type { Client, Host, Sample, Session } from './stats.ts';

type ScreenInfo = { id: number; name: string; hz: number; width: number; height: number };
type Reply = {
  age: number;
  screens: ScreenInfo[];
  id: string;
  ready?: { width: number; height: number };
  failed: boolean;
  done: boolean;
  times: number[];
};
async function source(action: string, params: Record<string, string> = {}): Promise<Reply> {
  const response = await fetch('/__source?' + new URLSearchParams({ action, ...params }), {
    method: 'POST',
    headers: { 'X-Mizar-Toolbox': '1' },
    keepalive: action === 'stop',
    signal: AbortSignal.timeout(3500),
  });
  if (!response.ok) throw Error(response.status === 409 ? '已有测试在运行' : 'Metal 测试源不可用或已退出');
  return response.json();
}
type Run = {
  start: number;
  session?: Session;
  screen?: ScreenInfo;
  mode: number;
  target: number;
  seconds: number;
  native?: string;
  size?: Reply['ready'];
  done: boolean;
  rows: Sample[];
  gaps: number[];
  times: number[];
  warnings: Set<string>;
};
export function report(r: Run, reason: string) {
  const { seconds, mode, target, session: s, rows, gaps, times, warnings } = r;
  const generated = mode === 7 ? undefined : times.length / seconds;
  const stats = aggregate(rows);
  if (!s) warnings.add('仅测试本地生成器，未测串流');
  if (s && !s.outputUs) warnings.add('未启用核心探针，缺少捕获、发送及逐帧数据');
  if (s && (!stats || stats.ms < seconds * 900)) warnings.add('会话采样覆盖不足 90%');
  if (s && mode !== 7 && !s.displayId) warnings.add('请人工核对串流捕获屏');
  if (s && mode !== 7 && mode !== 0 && !stats?.output) warnings.add('没有观察到编码输出');
  if (s && s.type === 'webrtc' && stats?.decoded == null) warnings.add('无同源客户端数据');
  if (generated != null && generated < target * 0.95) warnings.add('生成速率低于目标 95%');
  if (r.size && s && (r.size.width !== s.width || r.size.height !== s.height))
    warnings.add('测试源和串流尺寸不同，存在缩放');
  const invalid =
    !!reason ||
    (s && (!stats || stats.ms < seconds * 500 || (mode !== 7 && mode !== 0 && !stats.output))) ||
    (generated != null && generated < target * 0.95);
  return {
    schema: 'mizar.dev.toolbox/1',
    finishedAt: new Date().toISOString(),
    quality: invalid ? '无效' : warnings.size ? '部分有效' : '有效',
    reason,
    warnings: [...warnings],
    scenario: scenes[mode],
    mode,
    seconds,
    target,
    warmupSeconds: 3,
    environment: s
      ? {
          type: s.type,
          width: s.width,
          height: s.height,
          fps: s.fps,
          codec: s.codec,
          targetKbps: s.targetKbps,
        }
      : null,
    drawable: r.size,
    screenHz: r.screen?.hz,
    sourceFps: generated,
    sourcePacing: summarize(
      times.slice(1).map((t, i) => t - times[i]),
      target,
    ),
    host: stats,
    outputPacing: summarize(gaps, target),
    hints: diagnose(stats, target, mode >= 1 && mode <= 4),
    phases:
      mode === 6
        ? scenes.slice(0, 6).map((scene, i) => {
            const start = (seconds * 1000 * i) / 6,
              end = (seconds * 1000 * (i + 1)) / 6;
            return {
              scene,
              sourceFps: (times.filter((t) => t >= start && t < end).length * 6) / seconds,
              host: aggregate(rows.filter((x) => x.time - x.ms >= start && x.time < end)),
            };
          })
        : [],
    samples: rows,
  };
}
export function useMonitor() {
  const sessions = shallowRef<Session[]>([]),
    screens = ref<ScreenInfo[]>([]),
    selected = ref(''),
    screen = ref(0);
  const session = computed(() => sessions.value.find((s) => s.id === selected.value));
  const mode = ref(6),
    seconds = ref(30),
    rate = ref(60),
    busy = ref(false),
    message = ref(''),
    status = ref('连接中');
  const trend = shallowRef<Sample[]>([]),
    latest = shallowRef<Sample>(),
    result = shallowRef<ReturnType<typeof report>>();
  const elapsed = ref(-3),
    channel = new BroadcastChannel('mizar-dev-video');
  let last: Session | undefined,
    host: Host = {},
    run: Run | undefined,
    client: Client | undefined,
    clientTime = 0;
  let closed = false,
    polling = false;
  channel.onmessage = ({ data }) => {
    clientTime = performance.now();
    // Whitelist numeric fields. Never copy a session identifier or address into reports.
    client = {};
    for (const k of ['fps', 'decodeMs', 'bufferMs', 'drops', 'composite', 'render'] as const)
      if (Number.isFinite(data?.[k])) client[k] = data[k];
  };
  function finish(reason = '') {
    const r = run;
    if (!r) return;
    run = undefined;
    if (r.native) void source('stop', { id: r.native }).catch(() => {});
    result.value = report(r, reason);
    busy.value = false;
    message.value = reason || '测试完成';
  }
  let nextAttempt = 0;
  async function refresh() {
    if (polling || closed || performance.now() < nextAttempt) return;
    polling = true;
    const started = performance.now();
    try {
      const response = await fetch('/api/status', { cache: 'no-store', signal: AbortSignal.timeout(2000) });
      if (!response.ok) throw Error();
      const data = await response.json();
      if (!Array.isArray(data.activeSessions)) throw Error();
      sessions.value = data.activeSessions;
      const time = (performance.now() + started) / 2;
      status.value = sessions.value.length ? '已连接' : '无活跃串流';
      if (!session.value && !busy.value) selected.value = sessions.value[0]?.id ?? '';
      const s = session.value,
        r = run;
      if (r?.session && (!s || !same(r.session, s))) return finish('会话断开或参数变化');
      if (s?.displayId && !busy.value) screen.value = s.displayId;
      if (!s || (last && !same(last, s))) client = undefined;
      const c =
        s?.type === 'webrtc' &&
        sessions.value.filter((x) => x.type === 'webrtc').length === 1 &&
        time - clientTime < 3500
          ? client
          : undefined;
      const value =
        s && last ? interval(last, s, time - (r?.start ?? 0), data.hostMetrics, host, c) : undefined;
      last = s;
      host = data.hostMetrics ?? {};
      latest.value = value?.sample;
      trend.value = value ? [...trend.value.slice(-59), value.sample] : [];
      if (r?.session && time >= r.start && time <= r.start + r.seconds * 1000) {
        if (!value) {
          r.warnings.add('计数器中断');
          return;
        }
        const { sample, gaps, overflow } = value;
        if (sample.time - sample.ms < 0) return;
        if (overflow || sample.ms > 1800) r.warnings.add('采样中断或逐帧记录溢出');
        r.rows.push(sample);
        r.gaps.push(...(r.rows.length === 1 ? gaps.slice(1) : gaps));
      }
    } catch {
      nextAttempt = performance.now() + 4000;
      status.value = '管理端未连接';
      sessions.value = [];
      last = undefined;
      latest.value = undefined;
      trend.value = [];
      if (run?.session) finish('管理端连接中断');
    } finally {
      polling = false;
    }
  }
  async function start() {
    if (busy.value) return;
    const s = session.value,
      display = screens.value.find((x) => x.id === screen.value);
    if (mode.value === 7 && !s) {
      message.value = '观察模式需要活跃串流';
      return;
    }
    if (mode.value !== 7 && (!display || (s?.displayId && display.id !== s.displayId))) {
      message.value = '请刷新并选择当前捕获屏';
      return;
    }
    const r: Run = {
      start: Infinity,
      session: s,
      screen: mode.value === 7 ? undefined : display,
      mode: mode.value,
      seconds: seconds.value,
      target: s?.fps || rate.value,
      done: false,
      rows: [],
      times: [],
      gaps: [],
      warnings: new Set(),
    };
    if (r.mode !== 7 && r.target > 240) {
      message.value = '测试源最高支持 240 FPS';
      return;
    }
    run = r;
    busy.value = true;
    message.value = '准备中';
    elapsed.value = -3;
    result.value = undefined;
    try {
      if (r.mode !== 7) {
        const { id } = await source('start', {
          screen: String(screen.value),
          duration: String(r.seconds),
          mode: String(r.mode),
          fps: String(r.target),
        });
        if (run !== r) {
          await source('stop', { id });
          return;
        }
        r.native = id;
      } else r.start = performance.now() + 3000;
      const deadline = performance.now() + 10000;
      while (run === r) {
        if (r.native && !r.done) {
          const reply = await source('poll', { id: r.native });
          if (run !== r) return;
          if (reply.failed) throw Error('原生窗口已退出或显示器发生变化');
          if (reply.ready && !r.size) {
            r.size = reply.ready;
            r.start = performance.now() - reply.age + 3000;
          }
          r.times.push(...reply.times);
          r.done = reply.done;
        }
        if (!isFinite(r.start) && performance.now() > deadline) throw Error('生成器启动超时');
        elapsed.value = Math.max(-3, (performance.now() - r.start) / 1000);
        message.value = elapsed.value < 0 ? '预热中' : '采样中';
        if (elapsed.value >= r.seconds && (r.done || !r.native)) return finish();
        if (elapsed.value > r.seconds + 4) throw Error('生成器响应超时');
        await new Promise((resolve) => setTimeout(resolve, 250));
      }
    } catch (e) {
      if (run === r) finish((e as Error).message);
    }
  }
  function cancel() {
    finish('手动停止');
  }
  function save() {
    if (!result.value) return;
    const link = document.createElement('a');
    link.href = URL.createObjectURL(
      new Blob([JSON.stringify(result.value, null, 2)], { type: 'application/json' }),
    );
    link.download = 'mizar-' + Date.now() + '.json';
    link.click();
    setTimeout(() => URL.revokeObjectURL(link.href), 1000);
  }
  async function displays() {
    try {
      screens.value = (await source('list')).screens;
      screen.value = session.value?.displayId || screens.value[0]?.id || 0;
    } catch {
      message.value = '显示器枚举失败';
    }
  }
  let timer: number;
  onMounted(() => {
    void displays();
    void refresh();
    timer = window.setInterval(refresh, 500);
    window.addEventListener('pagehide', cancel);
  });
  onUnmounted(() => {
    closed = true;
    cancel();
    channel.close();
    clearInterval(timer);
    window.removeEventListener('pagehide', cancel);
  });
  return {
    sessions,
    session,
    selected,
    screens,
    screen,
    trend,
    latest,
    mode,
    seconds,
    rate,
    busy,
    status,
    message,
    result,
    elapsed,
    start,
    cancel,
    save,
    displays,
  };
}
