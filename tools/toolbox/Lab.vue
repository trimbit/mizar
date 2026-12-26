<script setup lang="ts">
import { computed, ref, onMounted, onUnmounted } from 'vue';
import {
  Activity,
  ArrowLeft,
  ArrowUpRight,
  AudioLines,
  Download,
  Gamepad2,
  Monitor,
  Play,
  RefreshCw,
  Square,
  Wrench,
} from 'lucide-vue-next';
import { aggregate, diagnose, scenes } from './stats.ts';
import { useMonitor } from './monitor';
import Checks from './Checks.vue';
const {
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
} = useMonitor();
const groups = [
  { icon: Monitor, title: '画面', items: ['画面测试图', '帧率与流畅度', '延迟时钟'] },
  { icon: AudioLines, title: '音频', items: ['音画同步', '声道测试', '麦克风'] },
  { icon: Gamepad2, title: '交互', items: ['键鼠与触控', '手柄', '剪贴板'] },
];
const tool = ref('');
const fps = computed(() => session.value?.fps || rate.value);
const fmt = (n?: number | null, d = 1) => (n != null && Number.isFinite(n) ? n.toFixed(d) : '—');
const metrics = computed(() => {
  const s = latest.value,
    c = s?.client;
  return [
    ['捕获', fmt(s?.capture), 'FPS'],
    ['编码输出', fmt(s?.output), 'FPS'],
    ['发送', fmt(s?.sent), 'FPS'],
    ['解码', fmt(c?.fps), 'FPS'],
    ['合成回调', fmt(c?.composite), 'Hz'],
    ['WebGL 提交', fmt(c?.render), 'Hz'],
    ['视频码率', fmt(s?.mbps), 'Mbps'],
    ['编码', fmt(s?.encodeMs, 2), 'ms'],
    ['网络 RTT', fmt(s?.rttMs), 'ms'],
    ['丢包', fmt(s?.lossPct, 2), '%'],
    ['解码耗时', fmt(c?.decodeMs, 2), 'ms'],
    ['抖动缓冲', fmt(c?.bufferMs), 'ms'],
    ['主机 CPU', fmt(s?.cpu), '%'],
    ['主机 GPU', fmt(s?.gpu), '%'],
    ['内存', fmt(s?.memory), '%'],
    ['解码端累计丢帧', fmt(c?.drops, 0), '帧'],
  ];
});
const hints = computed(() =>
  trend.value.length >= 6 ? diagnose(aggregate(trend.value.slice(-6)), fps.value, false) : [],
);
function chart(key: 'output' | 'capture' | 'sent') {
  return trend.value
    .map((s, i) =>
      s[key] == null
        ? ''
        : (59 - trend.value.length + 1 + i) * 10 + ',' + (114 - Math.min(110, (s[key] * 90) / fps.value)),
    )
    .join(' ');
}
function esc(e: KeyboardEvent) {
  if (e.key !== 'Escape') return;
  if (busy.value) cancel();
  else if (!document.fullscreenElement) tool.value = '';
}
onMounted(() => window.addEventListener('keydown', esc));
onUnmounted(() => window.removeEventListener('keydown', esc));
</script>
<template>
  <main>
    <header>
      <strong><Wrench :size="18" /> Mizar <span>/</span> 开发工具箱</strong>
      <div class="row">
        <small>{{ status }}</small
        ><a href="/" target="_blank" rel="noopener">管理端 ↗</a>
        <a href="/play" target="_blank" rel="noopener">/play ↗</a>
      </div>
    </header>
    <template v-if="tool">
      <button @click="tool = ''"><ArrowLeft /> 返回</button>
      <Checks :tool="tool" :fps="fps" />
    </template>
    <template v-else>
      <div class="row between">
        <h1>串流测试</h1>
        <select v-if="session" v-model="selected" :disabled="busy" aria-label="会话">
          <option v-for="s in sessions" :key="s.id" :value="s.id">
            {{ s.clientName }} · {{ s.type }} · {{ s.width }} × {{ s.height }} · {{ s.fps }} FPS ·
            {{ s.codec }}
          </option>
        </select>
        <span v-else class="badge">本机模式 · 仅测生成器</span>
      </div>
      <div class="grid">
        <section class="runner">
          <div class="row between">
            <h2>Metal 测试源</h2>
            <small>主机端</small>
          </div>
          <fieldset :disabled="busy">
            <label
              >场景<select v-model="mode">
                <option v-for="(s, i) in scenes" :key="s" :value="i">{{ s }}</option>
              </select></label
            >
            <label v-if="mode !== 7"
              >显示器
              <div class="row">
                <select v-model="screen" :disabled="!!session?.displayId">
                  <option v-for="d in screens" :key="d.id" :value="d.id">
                    {{ d.name }} · {{ d.width }}×{{ d.height }} · {{ d.hz }} Hz
                  </option></select
                ><button aria-label="刷新显示器" @click="displays"><RefreshCw /></button>
              </div>
            </label>
            <label v-if="!session"
              >目标帧率<select v-model="rate">
                <option v-for="n in [30, 60, 90, 120, 144, 165, 240]" :value="n">{{ n }} FPS</option>
              </select></label
            >
            <div class="segments">
              <button v-for="n in [10, 30, 300]" :class="{ active: n === seconds }" @click="seconds = n">
                {{ n === 300 ? '5 分钟' : n + ' 秒' }}
              </button>
            </div>
          </fieldset>
          <p>
            {{ mode === 7 ? '保持当前画面，不启动生成器。' : '将全屏覆盖所选屏幕，Esc 退出。' }}预热 3 秒。{{
              mode === 5 || mode === 6 ? '含快速切场。' : ''
            }}
          </p>
          <button v-if="!busy" class="primary" @click="start">
            <Play /> {{ session ? '开始采样' : '测试生成器' }}
          </button>
          <button v-else class="primary" @click="cancel">
            <Square /> 停止 · {{ Math.max(0, Math.ceil(seconds - elapsed)) }} s
          </button>
          <progress v-if="busy" :value="Math.max(0, elapsed)" :max="seconds" />
          <small role="status">{{ message }}</small>
        </section>
        <section>
          <div class="row between">
            <h2><Activity /> 实时链路</h2>
            <small>最近 60 个采样点</small>
          </div>
          <div class="graph">
            <svg viewBox="0 0 590 120" preserveAspectRatio="none" aria-label="主机帧率">
              <path
                v-for="y in [24, 54, 84, 114]"
                :d="'M0 ' + y + 'h590'"
                stroke="currentColor"
                opacity=".13"
              />
              <polyline
                v-for="(k, i) in ['capture', 'sent', 'output'] as const"
                :points="chart(k)"
                :stroke="['#8d9eff', '#e5a150', '#19b994'][i]"
                stroke-width="2"
                fill="none"
              />
            </svg>
            <small v-if="!latest">{{ session ? '正在建立采样窗口' : '在管理端登录并连接串流后显示' }}</small>
          </div>
          <div class="row legend"><span>● 捕获</span><span>● 发送</span><span>● 编码输出</span></div>
          <div class="metrics">
            <div v-for="m in metrics" :key="m[0]">
              <small>{{ m[0] }}</small
              ><b>{{ m[1] }}</b> <small>{{ m[2] }}</small>
            </div>
          </div>
          <p v-for="h in hints" class="warn">{{ h }}</p>
        </section>
      </div>
      <p>
        缺失数据以 — 显示。捕获、发送及逐帧数据需开发探针。客户端统计仅适用于同源、单个 /play
        会话，合成回调不等同于屏幕实际显示。
      </p>
      <section v-if="result" class="report">
        <div class="row between">
          <h2>{{ result.scenario }} · {{ result.quality }}</h2>
          <button @click="save"><Download /> 导出 JSON</button>
        </div>
        <p>
          {{ result.target }} FPS · 计划 {{ result.seconds }} 秒 · 串流采样
          {{ fmt((result.host?.ms ?? 0) / 1000) }} 秒
        </p>
        <div class="scroll">
          <table>
            <thead>
              <tr>
                <th>阶段</th>
                <th>FPS</th>
                <th>1% Low</th>
                <th>P95 ms</th>
                <th>P99 ms</th>
                <th>最长 ms</th>
                <th>&gt;2 倍</th>
                <th>&gt;50 ms</th>
              </tr>
            </thead>
            <tbody>
              <tr
                v-for="r in [
                  { name: 'Metal 提交', fps: result.sourceFps, p: result.sourcePacing },
                  { name: '编码输出', fps: result.host?.output, p: result.outputPacing },
                ]"
              >
                <td>{{ r.name }}</td>
                <td>{{ fmt(r.fps) }}</td>
                <td>{{ fmt(r.p?.low1) }}</td>
                <td>{{ fmt(r.p?.p95) }}</td>
                <td>{{ fmt(r.p?.p99) }}</td>
                <td>{{ fmt(r.p?.max) }}</td>
                <td>{{ r.p?.over2 ?? '—' }}</td>
                <td>{{ r.p?.over50 ?? '—' }}</td>
              </tr>
            </tbody>
          </table>
        </div>
        <p v-if="result.host">
          平均编码 {{ fmt(result.host.encodeMs, 2) }} ms · 视频 {{ fmt(result.host.mbps) }} Mbps · 发送
          {{ fmt(result.host.sent) }} FPS · 解码 {{ fmt(result.host.decoded) }} FPS
        </p>
        <details v-if="result.phases.length">
          <summary>分场景统计</summary>
          <p v-for="phase of result.phases">
            {{ phase.scene }} · 源 {{ fmt(phase.sourceFps) }} FPS · 输出 {{ fmt(phase.host?.output) }} FPS
          </p>
        </details>
        <p class="warn" v-for="hint in [...result.warnings, ...result.hints]">{{ hint }}</p>
      </section>
      <h1>功能检查</h1>
      <p>在当前浏览器运行。检查串流效果时，请在主机被捕获屏幕打开对应工具，并从客户端观察。</p>
      <div class="groups">
        <section v-for="g in groups">
          <h2><component :is="g.icon" />{{ g.title }}</h2>
          <button v-for="label in g.items" :disabled="busy" @click="tool = label">
            {{ label }}<ArrowUpRight />
          </button>
        </section>
      </div>
    </template>
  </main>
</template>
