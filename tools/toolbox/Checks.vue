<script setup lang="ts">
import { computed, ref, onMounted, onUnmounted } from 'vue';
import { summarize } from './stats';
const props = defineProps<{ tool: string; fps: number }>();
const patterns = [
  '标准彩条',
  '灰阶渐变',
  '近黑',
  '近白',
  '彩色文字',
  '单像素',
  '几何网格',
  '纯色',
  '桌面排版',
  '动态渐变',
  '范围 16–235',
];
const motion = ['多速移动条', '旋转盘', '滚动文字', '帧编号', '全屏平移', '多物体', '切场'];
const isPattern = props.tool === '画面测试图',
  isMotion = props.tool === '帧率与流畅度';
const isSync = props.tool === '音画同步',
  isClock = props.tool === '延迟时钟';
const choices = isPattern ? patterns : isMotion ? motion : [];
const stage = ref<HTMLElement>(),
  canvas = ref<HTMLCanvasElement>(),
  index = ref(0),
  color = ref('#ff0000');
const rate = ref(0),
  invert = ref(false),
  stats = ref(''),
  notice = ref(''),
  period = ref(1000);
let frame = 0,
  last = 0,
  raf = 0,
  second = 0,
  nextDraw = 0,
  gaps: number[] = [];
function reset() {
  last = 0;
  nextDraw = 0;
  frame = 0;
  gaps = [];
  stats.value = '';
}
function draw(now: number) {
  raf = requestAnimationFrame(draw);
  const el = canvas.value;
  if (!el) return;
  const ctx = el.getContext('2d');
  if (!ctx) return;
  const w = Math.round(el.clientWidth * devicePixelRatio),
    h = Math.round(el.clientHeight * devicePixelRatio);
  if (!w || !h) return;
  const changed = el.width !== w || el.height !== h;
  if (changed) {
    el.width = w;
    el.height = h;
    reset();
  }
  if (isPattern && index.value !== 9 && frame) return;
  if (isMotion && rate.value) {
    if (now + 0.65 < nextDraw) return;
    const period = 1000 / rate.value;
    nextDraw = nextDraw && now - nextDraw < period ? nextDraw + period : now + period;
  }
  if (last && isMotion) gaps.push(now - last);
  if (gaps.length > 600) gaps.shift();
  if (isMotion && now - second > 500) {
    const s = summarize(gaps, rate.value || props.fps);
    if (s)
      stats.value =
        ((gaps.length * 1000) / gaps.reduce((a, b) => a + b)).toFixed(1) +
        ' FPS · 1% Low ' +
        s.low1?.toFixed(1) +
        ' · P99 ' +
        s.p99.toFixed(1) +
        ' ms · 最长 ' +
        s.max.toFixed(1) +
        ' ms';
    second = now;
  }
  last = now;
  frame++;
  const t = now / 1000;
  function box(x: number, y: number, a: number, b: number, c: string) {
    ctx!.fillStyle = c;
    ctx!.fillRect(x, y, a, b);
  }
  function text(str: string, x: number, y: number, size: number, c = 'white') {
    ctx!.font = '600 ' + size + 'px ui-monospace, monospace';
    ctx!.fillStyle = c;
    ctx!.fillText(str, x, y);
  }
  box(0, 0, w, h, '#101724');
  if (isPattern) {
    switch (index.value) {
      case 0:
        ['white', 'yellow', 'cyan', 'lime', 'magenta', 'red', 'blue', 'black'].forEach((c, i) =>
          box((i * w) / 8, 0, w / 8 + 1, h, c),
        );
        break;
      case 1:
      case 9:
      case 10:
        for (let x = 0; x < w; x++) {
          const v =
            index.value === 9
              ? (1 + Math.sin(t + (x * 6.28) / w)) * 127.5
              : index.value === 10
                ? 16 + (219 * x) / (w - 1)
                : (255 * x) / (w - 1);
          box(x, 0, 1, h, 'rgb(' + v + ' ' + v + ' ' + v + ')');
        }
        break;
      case 2:
      case 3:
        for (let i = 0; i < 16; i++) {
          const v = index.value === 2 ? i * 2 : 225 + 2 * i;
          box(Math.floor((i * w) / 16), 0, Math.ceil(w / 16), h, 'rgb(' + v + ' ' + v + ' ' + v + ')');
          text(String(v), (i * w) / 16 + 4, h * 0.9, w / 112, index.value === 2 ? 'white' : 'black');
        }
        break;
      case 4:
      case 8:
        box(0, 0, w, h, index.value === 4 ? '#777' : '#111827');
        for (let y = 24, i = 0; y < h; i++) {
          const size = 10 + (i % 8) * 2;
          text(
            index.value === 4
              ? '4:4:4  RGB  |  文字边缘  ·  chroma 0123456789  /  '.repeat(6)
              : '  ' + (i + 1) + '   const frame = await capture(display)   // 窗口 · 细线与文字 AaBb 0Oo1Il',
            10,
            y,
            size,
            index.value === 4
              ? ['red', 'blue', 'cyan', 'lime'][i % 4]
              : ['white', '#55e0af', '#8fbaff'][i % 3],
          );
          y += size + 12;
        }
        break;
      case 5: {
        const tile = document.createElement('canvas');
        tile.width = tile.height = 2;
        const c = tile.getContext('2d')!;
        c.fillStyle = 'white';
        c.fillRect(0, 0, 2, 2);
        c.fillStyle = 'black';
        c.fillRect(0, 0, 1, 1);
        c.fillRect(1, 1, 1, 1);
        ctx.fillStyle = ctx.createPattern(tile, 'repeat')!;
        ctx.fillRect(0, 0, w, h);
        break;
      }
      case 6:
        for (let x = 0; x < w; x += 64) box(x, 0, 1, h, 'white');
        for (let y = 0; y < h; y += 64) box(0, y, w, 1, 'white');
        ctx.beginPath();
        ctx.arc(w / 2, h / 2, Math.min(w, h) * 0.45, 0, Math.PI * 2);
        ctx.strokeStyle = 'orange';
        ctx.lineWidth = 3;
        ctx.stroke();
        ctx.lineWidth = 1;
        break;
      case 7:
        box(0, 0, w, h, color.value);
    }
  } else if (isClock) {
    const date = new Date(),
      fg = invert.value ? 'black' : 'white';
    box(0, 0, w, h, invert.value ? 'white' : 'black');
    text(
      date.toTimeString().slice(0, 8) + '.' + String(date.getMilliseconds()).padStart(3, '0'),
      w * 0.07,
      h * 0.48,
      Math.min(w * 0.11, h * 0.3),
      fg,
    );
    box(w * 0.07, h * 0.6, (w * 0.86 * date.getMilliseconds()) / 1000, h * 0.04, fg);
    text('FRAME ' + frame, w * 0.07, h * 0.8, Math.min(w * 0.035, h * 0.09), fg);
  } else if (isSync) {
    if (audio && audio.currentTime >= pulse && audio.currentTime < pulse + 0.08) box(0, 0, w, h, 'white');
    else text(audio ? '同步测试中' : '点击开始', w * 0.35, h * 0.55, w * 0.045);
  } else {
    const i = index.value;
    if (i === 0)
      for (let n = 0; n < 4; n++) box((t * (n + 1) * 320) % w, (n * h) / 4, w * 0.035, h / 4 - 2, '#56ecc4');
    if (i === 1) {
      ctx.save();
      ctx.translate(w / 2, h / 2);
      ctx.rotate(t * 3);
      for (let n = 0; n < 12; n++) {
        ctx.rotate(Math.PI / 6);
        box(0, 0, Math.min(w, h) * 0.42, 6, n ? 'white' : 'orange');
      }
      ctx.restore();
    }
    if (i === 2)
      for (let y = 40 - ((t * 360) % 40); y < h; y += 40)
        text('Mizar  串流文字滚动  0123456789  '.repeat(8), 8, y, 24);
    if (i === 3) text(String(frame).padStart(8, '0'), w * 0.15, h * 0.61, w * 0.13);
    if (i === 4) for (let x = (t * 1000) % 90; x < w; x += 90) box(x, 0, 40, h, '#789df8');
    if (i === 5)
      for (let j = 1; j < 100; j++)
        box((t * j * 8) % w, ((Math.sin(t + j) + 1) * h) / 2, 25, 25, 'hsl(' + j * 17 + ' 75% 62%)');
    if (i === 6) box(0, 0, w, h, 'hsl(' + Math.floor(t * 2.5) * 119 + ' 60% 38%)');
    text('F ' + frame, 12, 26, 18);
  }
}
function switchPattern(event: KeyboardEvent) {
  if (!choices.length || !['ArrowLeft', 'ArrowRight'].includes(event.key)) return;
  event.preventDefault();
  index.value = (index.value + (event.key === 'ArrowLeft' ? -1 : 1) + choices.length) % choices.length;
  reset();
}
async function fullscreen() {
  try {
    await stage.value?.requestFullscreen();
  } catch {
    notice.value = '当前窗口不支持全屏';
  }
}
const level = ref(0),
  peak = ref(0),
  running = ref(false),
  layout = ref(2);
const channels = computed(() =>
  layout.value === 2
    ? ['左', '右']
    : ['左', '右', '中', '低频', '左环绕', '右环绕', '左后', '右后'].slice(0, layout.value),
);
let audio: AudioContext | undefined,
  stream: MediaStream | undefined,
  pulse = -1,
  timer = 0,
  disposed = false;
function stop() {
  clearInterval(timer);
  stream?.getTracks().forEach((t) => t.stop());
  stream = undefined;
  void audio?.close();
  audio = undefined;
  running.value = false;
  level.value = 0;
  peak.value = 0;
  pulse = -1;
}
async function sound(ch = 0) {
  stop();
  notice.value = '';
  try {
    const a = (audio = new AudioContext());
    await a.resume();
    if (disposed || a !== audio) return;
    if (props.tool === '麦克风') {
      const input = await navigator.mediaDevices.getUserMedia({ audio: true });
      if (disposed || a !== audio) {
        input.getTracks().forEach((t) => t.stop());
        return;
      }
      stream = input;
      const track = input.getAudioTracks()[0];
      notice.value =
        track.label + ' · ' + a.sampleRate + ' Hz · ' + (track.getSettings().channelCount ?? '—') + ' 声道';
      const analyzer = a.createAnalyser();
      a.createMediaStreamSource(input).connect(analyzer);
      const data = new Float32Array(analyzer.fftSize);
      timer = window.setInterval(() => {
        analyzer.getFloatTimeDomainData(data);
        level.value = data.reduce((m, x) => Math.max(m, Math.abs(x)), 0);
        peak.value = Math.max(peak.value, level.value);
      }, 50);
    } else {
      const n = isSync ? 2 : layout.value;
      if (a.destination.maxChannelCount && a.destination.maxChannelCount < n)
        throw Error('输出设备不支持所选声道数');
      if (!isSync) a.destination.channelCount = n;
      function tone() {
        const start = a.currentTime + (isSync ? 0.12 : 0.02),
          end = start + (isSync ? 0.06 : 0.65);
        const osc = a.createOscillator(),
          gain = a.createGain();
        osc.frequency.value = isSync ? 1000 : ch === 3 ? 70 : 440;
        gain.gain.setValueAtTime(0, start);
        gain.gain.linearRampToValueAtTime(0.09, start + 0.01);
        gain.gain.linearRampToValueAtTime(0, end);
        osc.connect(gain);
        if (isSync) gain.connect(a.destination);
        else {
          const merge = a.createChannelMerger(n);
          gain.connect(merge, 0, ch);
          merge.connect(a.destination);
        }
        osc.start(start);
        osc.stop(end);
        pulse = start;
      }
      tone();
      if (isSync) timer = window.setInterval(tone, period.value);
      else timer = window.setTimeout(stop, 850);
    }
    running.value = true;
  } catch (e) {
    stop();
    notice.value = (e as Error).message;
  }
}
const events = ref<string[]>([]),
  pads = ref<Gamepad[]>([]),
  clip = ref('Mizar · 中文 🎮\nLine 2');
function input(e: KeyboardEvent | PointerEvent | WheelEvent) {
  e.preventDefault();
  const data =
    e instanceof KeyboardEvent
      ? e.code +
        ' ' +
        [
          e.ctrlKey ? 'Ctrl' : '',
          e.metaKey ? 'Meta' : '',
          e.shiftKey ? 'Shift' : '',
          e.altKey ? 'Alt' : '',
          e.repeat ? 'Repeat' : '',
        ].join(' ')
      : e instanceof WheelEvent
        ? 'Δ ' + e.deltaX + ',' + e.deltaY
        : e.pointerType +
          ' #' +
          e.pointerId +
          ' · ' +
          e.offsetX +
          ',' +
          e.offsetY +
          ' Δ ' +
          e.movementX +
          ',' +
          e.movementY +
          ' · buttons ' +
          e.buttons +
          ' · pressure ' +
          e.pressure.toFixed(2) +
          ' · tilt ' +
          e.tiltX +
          ',' +
          e.tiltY;
  events.value = [e.type + '  ' + data, ...events.value.slice(0, 11)];
}
async function rumble(pad: Gamepad) {
  try {
    notice.value = await pad.vibrationActuator.playEffect('dual-rumble', {
      duration: 200,
      strongMagnitude: 0.4,
      weakMagnitude: 0.4,
    });
  } catch {
    notice.value = '该设备或浏览器不支持震动';
  }
}
async function clipboard(read: boolean) {
  try {
    if (read) clip.value = await navigator.clipboard.readText();
    else await navigator.clipboard.writeText(clip.value);
    notice.value = read ? '已读取' : '已复制';
  } catch {
    notice.value = '浏览器拒绝访问剪贴板';
  }
}
onMounted(() => {
  if (canvas.value) raf = requestAnimationFrame(draw);
  if (props.tool === '手柄')
    timer = window.setInterval(() => {
      pads.value = Array.from(navigator.getGamepads?.() ?? []).filter((p): p is Gamepad => !!p);
    }, 60);
  window.addEventListener('keydown', switchPattern);
  window.addEventListener('pagehide', stop);
});
onUnmounted(() => {
  disposed = true;
  cancelAnimationFrame(raf);
  stop();
  window.removeEventListener('keydown', switchPattern);
  window.removeEventListener('pagehide', stop);
});
</script>
<template>
  <section class="check">
    <div class="row between">
      <h2>{{ tool }}</h2>
      <span class="badge">当前浏览器</span>
    </div>
    <p>在被捕获的主机屏幕运行，从客户端观察结果。Esc 退出。</p>
    <template v-if="isMotion || isClock || isPattern || isSync">
      <div class="row wrap">
        <select v-if="choices.length" aria-label="画面" v-model="index" @change="reset">
          <option v-for="(name, i) in choices" :value="i">{{ name }}</option>
        </select>
        <input v-if="isPattern && index === 7" type="color" v-model="color" @input="reset" />
        <select v-if="isMotion" v-model="rate" aria-label="帧率" @change="reset">
          <option v-for="n in [0, 30, 60, 90, 120, 144, 165, 240]" :value="n">{{ n || '自动' }} FPS</option>
        </select>
        <button v-if="isClock" @click="invert = !invert">反色</button>
        <template v-if="isSync">
          <select v-model="period" :disabled="running" aria-label="周期">
            <option v-for="n in [500, 1000, 2000]" :value="n">{{ n }} ms</option>
          </select>
          <button @click="running ? stop() : sound()">{{ running ? '停止' : '开始闪光与提示音' }}</button>
        </template>
        <button @click="fullscreen">全屏 · 隐藏控件</button>
      </div>
      <p v-if="isClock">同框拍摄主机和客户端，读取两屏时差。精度受刷新周期与快门影响。</p>
      <p v-if="isMotion">仅统计本页绘制节奏，最近 600 个间隔。切场模式包含快速颜色变化。</p>
      <p v-if="isPattern">← → 切换 · SDR · 按画布物理像素绘制，请关闭额外缩放。</p>
      <p v-if="isSync">每轮短音 1 kHz，白屏约 80 ms。可用录像检查音画偏移，需考虑本机输出延迟。</p>
      <div ref="stage" class="stage"><canvas ref="canvas" /></div>
      <b>{{ stats }}</b>
    </template>
    <template v-else-if="tool === '声道测试'">
      <div class="row wrap">
        <select v-model="layout" aria-label="声道" @change="stop">
          <option :value="2">立体声</option>
          <option :value="6">5.1</option>
          <option :value="8">7.1</option>
        </select>
        <button v-for="(name, i) in channels" @click="sound(i)">{{ name }}</button>
      </div>
    </template>
    <template v-else-if="tool === '麦克风'">
      <button @click="running ? stop() : sound()">{{ running ? '停止采集' : '启动麦克风' }}</button>
      <meter :value="level" min="0" max="1" /> 峰值 {{ (peak * 100).toFixed(1) }}%
      {{ peak >= 0.99 ? '可能削波' : '' }}
    </template>
    <div
      v-else-if="tool === '键鼠与触控'"
      class="events"
      tabindex="0"
      @keydown="input"
      @keyup="input"
      @wheel="input"
      @contextmenu.prevent
      @pointerdown="
        ($event.currentTarget as HTMLElement).focus();
        input($event);
      "
      @pointermove="input"
      @pointerup="input"
      @pointercancel="input"
      @blur="events = []"
    >
      点击此处后测试。失焦清空，避免输入敏感内容。
      <div v-for="line in events">{{ line }}</div>
    </div>
    <template v-else-if="tool === '手柄'">
      <p v-if="!pads.length">连接手柄并按下任意按键。</p>
      <div v-for="pad in pads" :key="pad.index">
        {{ pad.id }}
        <p>摇杆 {{ pad.axes.map((x) => x.toFixed(3)).join(' / ') }}</p>
        <p>按键 {{ pad.buttons.map((b, i) => i + '=' + b.value.toFixed(2)).join(' · ') }}</p>
        <button v-if="pad.vibrationActuator" @click="rumble(pad)">震动 200 ms</button>
      </div>
    </template>
    <template v-else>
      <textarea v-model="clip" aria-label="剪贴板文本" />
      <div class="row">
        <button @click="clipboard(false)">复制</button><button @click="clipboard(true)">读取剪贴板</button>
      </div></template
    >
    <p role="status">{{ notice }}</p>
  </section>
</template>
<style scoped>
.stage {
  aspect-ratio: 16/9;
  margin: 16px 0;
  background: black;
}
.stage:fullscreen {
  width: 100vw;
  height: 100vh;
  margin: 0;
}
canvas {
  display: block;
  width: 100%;
  height: 100%;
}
.events,
textarea {
  width: 100%;
  height: 340px;
  overflow: auto;
  background: var(--bg);
  color: var(--ink);
  border: 1px solid var(--line);
  padding: 18px;
  font: 14px/1.7 monospace;
  touch-action: none;
  border-radius: 9px;
}
</style>
