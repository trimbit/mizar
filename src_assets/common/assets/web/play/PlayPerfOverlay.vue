<template>
  <!-- Performance Overlay 2.0: Compact / Live Sparkline Graph / Detailed Diagnostics (Ctrl+Alt+Shift+S) -->
  <div
    v-if="show"
    data-play-ui-surface="perf-overlay"
    class="play-perf-overlay"
    :class="[`play-perf-mode-${effectiveMode}`, `play-perf-corner-${effectiveCorner}`]"
    @pointerdown.stop
    @click.stop
  >
    <!-- Header Bar -->
    <div class="play-perf-head">
      <span class="play-perf-health-dot" :class="`is-${health.level}`" :title="health.hint"></span>
      <strong class="play-perf-codec">{{ codecBadgeLabel || (negotiated?.codec || '').toUpperCase() || 'STREAM' }}</strong>
      <span v-if="effectiveMode === 'compact'" class="play-perf-inline-metrics">
        <span>{{ Math.round(stats.fps || 0) }} fps</span>
        <span>·</span>
        <span>{{ (stats.bitrateMbps || 0).toFixed(1) }} Mbps</span>
        <span>·</span>
        <span>{{ (stats.rttMs || 0).toFixed(0) }} ms</span>
      </span>
      <span v-else class="play-perf-res">
        {{ stats.videoWidth || negotiated?.width }}×{{ stats.videoHeight || negotiated?.height }}
      </span>
      <span v-if="health.hint && effectiveMode !== 'compact'" class="play-perf-badge" :class="`is-${health.level}`">
        {{ health.hint }}
      </span>
      <div class="play-perf-actions">
        <button
          type="button"
          class="play-perf-icon-btn"
          :title="$t('play.perf_cycle_mode')"
          @click.stop="cycleMode"
        >
          {{ modeShortLabel }}
        </button>
        <button
          type="button"
          class="play-perf-icon-btn"
          :title="$t('play.perf_cycle_corner')"
          @click.stop="cycleCorner"
        >
          ⊹
        </button>
      </div>
    </div>

    <!-- Mode 2 & 3: Live SVG Sparklines -->
    <div v-if="effectiveMode !== 'compact'" class="play-perf-sparks">
      <div class="play-perf-spark-item">
        <div class="play-perf-spark-meta">
          <span class="play-perf-k">FPS</span>
          <strong class="play-perf-v">{{ Math.round(stats.fps || 0) }}</strong>
        </div>
        <svg class="play-perf-svg" viewBox="0 0 96 22" preserveAspectRatio="none" aria-hidden="true">
          <polyline class="play-perf-line is-fps" :points="fpsPoints" />
        </svg>
      </div>

      <div class="play-perf-spark-item">
        <div class="play-perf-spark-meta">
          <span class="play-perf-k">RTT</span>
          <strong class="play-perf-v">{{ (stats.rttMs || 0).toFixed(1) }}ms</strong>
        </div>
        <svg class="play-perf-svg" viewBox="0 0 96 22" preserveAspectRatio="none" aria-hidden="true">
          <polyline class="play-perf-line is-rtt" :points="rttPoints" />
        </svg>
      </div>

      <div class="play-perf-spark-item">
        <div class="play-perf-spark-meta">
          <span class="play-perf-k">DEC</span>
          <strong class="play-perf-v">{{ (stats.decodeMs || 0).toFixed(1) }}ms</strong>
        </div>
        <svg class="play-perf-svg" viewBox="0 0 96 22" preserveAspectRatio="none" aria-hidden="true">
          <polyline class="play-perf-line is-dec" :points="decPoints" />
        </svg>
      </div>
    </div>

    <!-- Summary Row for Graph Mode -->
    <div v-if="effectiveMode === 'graph'" class="play-perf-summary">
      <span>{{ (stats.bitrateMbps || 0).toFixed(1) }}/{{ liveBitrateMbps }} Mbps{{ enableAbr ? ' ABR' : '' }}</span>
      <span>JB {{ (stats.jitterBufferMs || 0).toFixed(1) }}ms</span>
      <span>Loss {{ (stats.lossPct || 0).toFixed(1) }}%</span>
    </div>

    <!-- Detailed Diagnostics for Detail Mode -->
    <div v-if="effectiveMode === 'detail'" class="play-perf-details">
      <div>Render: {{ stats.renderWidth }}×{{ stats.renderHeight }} ({{ windowSize.dpr }}× DPR, {{ webglActive ? 'WebGL2' : 'Native' }})</div>
      <div>Bitrate: {{ (stats.bitrateMbps || 0).toFixed(1) }} / {{ liveBitrateMbps }} Mbps {{ enableAbr ? '(ABR)' : '' }}</div>
      <div>Latency: RTT {{ (stats.rttMs || 0).toFixed(1) }} ms | Dec {{ (stats.decodeMs || 0).toFixed(1) }} ms | JB {{ (stats.jitterBufferMs || 0).toFixed(1) }} ms</div>
      <div>Health: Loss {{ (stats.lossPct || 0).toFixed(1) }}% | Drop {{ stats.framesDropped }} | NACK {{ stats.nackCount }} | PLI {{ stats.pliCount }} | Frz {{ stats.freezeCount }}</div>
      <div v-if="stats.iceRoute">
        Route: {{ stats.iceRoute.toUpperCase() }} ({{ stats.localCandidateType || '?' }} ↔ {{ stats.remoteCandidateType || '?' }}<span v-if="stats.iceProtocol">, {{ stats.iceProtocol }}</span>)
      </div>
    </div>
  </div>
</template>

<script setup>
import { computed, ref, watch } from 'vue';
import { useI18n } from 'vue-i18n';

const MAX_SAMPLES = 36;
const MODES = ['compact', 'graph', 'detail'];
const CORNERS = ['top-left', 'top-right', 'bottom-left', 'bottom-right'];

const props = defineProps({
  show: { type: Boolean, default: false },
  mode: { type: String, default: 'graph' },
  corner: { type: String, default: 'top-left' },
  codecBadgeLabel: { type: String, default: '' },
  negotiated: { type: Object, default: null },
  stats: { type: Object, required: true },
  windowSize: { type: Object, required: true },
  webglActive: { type: Boolean, default: false },
  liveBitrateMbps: { type: Number, default: 20 },
  enableAbr: { type: Boolean, default: false },
});

const emit = defineEmits(['update:mode', 'update:corner']);
const { t } = useI18n();

const fpsHistory = ref([]);
const rttHistory = ref([]);
const decHistory = ref([]);

const effectiveMode = computed(() => (MODES.includes(props.mode) ? props.mode : 'graph'));
const effectiveCorner = computed(() => (CORNERS.includes(props.corner) ? props.corner : 'top-left'));

const modeShortLabel = computed(() => {
  if (effectiveMode.value === 'compact') return '1';
  if (effectiveMode.value === 'graph') return '2';
  return '3';
});

function pushSample(arrRef, value) {
  const num = Number(value);
  const safe = Number.isFinite(num) && num >= 0 ? num : 0;
  const next = arrRef.value.length >= MAX_SAMPLES ? arrRef.value.slice(1) : [...arrRef.value];
  next.push(safe);
  arrRef.value = next;
}

watch(
  () => [props.show, props.stats?.fps, props.stats?.rttMs, props.stats?.decodeMs, props.stats?.bitrateMbps],
  ([visible]) => {
    if (!visible) return;
    pushSample(fpsHistory, props.stats?.fps);
    pushSample(rttHistory, props.stats?.rttMs);
    pushSample(decHistory, props.stats?.decodeMs);
  },
  { immediate: true }
);

watch(
  () => props.show,
  (visible) => {
    if (!visible) {
      fpsHistory.value = [];
      rttHistory.value = [];
      decHistory.value = [];
    }
  }
);

function buildPolyline(samples, { minFloor = 0, maxFloor = 10 } = {}) {
  if (!samples || samples.length === 0) return '0,20 96,20';
  const maxVal = Math.max(maxFloor, ...samples);
  const minVal = Math.min(minFloor, ...samples);
  const span = Math.max(0.001, maxVal - minVal);
  if (samples.length === 1) {
    const y = (20 - ((samples[0] - minVal) / span) * 18).toFixed(1);
    return `0,${y} 96,${y}`;
  }
  const stepX = 96 / (samples.length - 1);
  return samples
    .map((val, idx) => {
      const x = (idx * stepX).toFixed(1);
      const norm = (val - minVal) / span;
      const y = (20 - norm * 18).toFixed(1);
      return `${x},${y}`;
    })
    .join(' ');
}

const fpsPoints = computed(() => buildPolyline(fpsHistory.value, { minFloor: 0, maxFloor: 60 }));
const rttPoints = computed(() => buildPolyline(rttHistory.value, { minFloor: 0, maxFloor: 30 }));
const decPoints = computed(() => buildPolyline(decHistory.value, { minFloor: 0, maxFloor: 16 }));

const health = computed(() => {
  const loss = Number(props.stats?.lossPct) || 0;
  const rtt = Number(props.stats?.rttMs) || 0;
  const dec = Number(props.stats?.decodeMs) || 0;
  if (loss >= 2 || rtt >= 80) {
    return { level: 'poor', hint: loss >= 2 ? t('play.perf_hint_loss') : t('play.perf_hint_net') };
  }
  if (dec >= 16) {
    return { level: 'warn', hint: t('play.perf_hint_decode') };
  }
  if (loss >= 0.5 || rtt >= 40) {
    return { level: 'warn', hint: t('play.perf_hint_jitter') };
  }
  return { level: 'good', hint: '' };
});

function cycleMode() {
  const next = MODES[(MODES.indexOf(effectiveMode.value) + 1) % MODES.length];
  emit('update:mode', next);
}

function cycleCorner() {
  const next = CORNERS[(CORNERS.indexOf(effectiveCorner.value) + 1) % CORNERS.length];
  emit('update:corner', next);
}
</script>

<style scoped>
.play-perf-overlay {
  position: fixed;
  z-index: var(--play-z-perf);
  pointer-events: auto;
  contain: layout style;
  padding: 8px 10px;
  border-radius: 12px;
  background: var(--play-surface-bar);
  backdrop-filter: var(--play-blur-bar);
  -webkit-backdrop-filter: var(--play-blur-bar);
  border: 1px solid var(--play-border-strong);
  box-shadow: var(--play-shadow-bar);
  color: var(--play-text-secondary);
  font-family: ui-monospace, SFMono-Regular, Menlo, Consolas, monospace;
  font-size: 11px;
  line-height: 1.45;
  font-variant-numeric: tabular-nums;
  user-select: none;
  -webkit-user-select: none;
}

.play-perf-corner-top-left {
  top: max(56px, calc(env(safe-area-inset-top) + 48px));
  left: max(12px, env(safe-area-inset-left));
}

.play-perf-corner-top-right {
  top: max(56px, calc(env(safe-area-inset-top) + 48px));
  right: max(12px, env(safe-area-inset-right));
}

.play-perf-corner-bottom-left {
  bottom: max(14px, calc(env(safe-area-inset-bottom) + 10px));
  left: max(12px, env(safe-area-inset-left));
}

.play-perf-corner-bottom-right {
  bottom: max(14px, calc(env(safe-area-inset-bottom) + 10px));
  right: max(12px, env(safe-area-inset-right));
}

.play-perf-mode-compact {
  padding: 5px 9px;
  border-radius: 999px;
}

.play-perf-mode-graph {
  width: min(312px, calc(100vw - 24px));
}

.play-perf-mode-detail {
  width: min(380px, calc(100vw - 24px));
}

.play-perf-head {
  display: flex;
  align-items: center;
  gap: 6px;
}

.play-perf-health-dot {
  width: 7px;
  height: 7px;
  border-radius: 50%;
  flex-shrink: 0;
}

.play-perf-health-dot.is-good {
  background: #22c55e;
  box-shadow: 0 0 6px rgba(34, 197, 94, 0.7);
}

.play-perf-health-dot.is-warn {
  background: #f59e0b;
  box-shadow: 0 0 6px rgba(245, 158, 11, 0.7);
}

.play-perf-health-dot.is-poor {
  background: #ef4444;
  box-shadow: 0 0 6px rgba(239, 68, 68, 0.75);
}

.play-perf-codec {
  color: var(--play-text);
  font-size: 11px;
  letter-spacing: 0.02em;
}

.play-perf-res,
.play-perf-inline-metrics {
  display: inline-flex;
  align-items: center;
  gap: 4px;
  color: var(--play-text-secondary);
  white-space: nowrap;
}

.play-perf-badge {
  padding: 1px 6px;
  border-radius: 999px;
  font-size: 10px;
  font-family: inherit;
  white-space: nowrap;
}

.play-perf-badge.is-warn {
  background: rgba(245, 158, 11, 0.18);
  color: #fbbf24;
}

.play-perf-badge.is-poor {
  background: rgba(239, 68, 68, 0.2);
  color: #fca5a5;
}

.play-perf-actions {
  margin-left: auto;
  display: inline-flex;
  align-items: center;
  gap: 4px;
}

.play-perf-icon-btn {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  min-width: 20px;
  height: 20px;
  padding: 0 4px;
  border-radius: 6px;
  border: 1px solid var(--play-border);
  background: rgba(255, 255, 255, 0.06);
  color: var(--play-text-secondary);
  font-size: 10px;
  font-weight: 700;
  cursor: pointer;
  transition: background-color 120ms ease, color 120ms ease;
}

.play-perf-icon-btn:hover {
  background: rgba(255, 255, 255, 0.14);
  color: var(--play-text);
}

.play-perf-sparks {
  display: grid;
  grid-template-columns: repeat(3, minmax(0, 1fr));
  gap: 6px;
  margin-top: 7px;
}

.play-perf-spark-item {
  display: flex;
  flex-direction: column;
  gap: 3px;
  padding: 5px 6px;
  border-radius: 8px;
  background: rgba(255, 255, 255, 0.04);
  border: 1px solid rgba(255, 255, 255, 0.06);
}

.play-perf-spark-meta {
  display: flex;
  align-items: baseline;
  justify-content: space-between;
  gap: 4px;
}

.play-perf-k {
  font-size: 9px;
  color: var(--play-text-muted);
}

.play-perf-v {
  font-size: 11px;
  color: var(--play-text);
}

.play-perf-svg {
  width: 100%;
  height: 20px;
  display: block;
}

.play-perf-line {
  fill: none;
  stroke-width: 1.6;
  stroke-linecap: round;
  stroke-linejoin: round;
}

.play-perf-line.is-fps {
  stroke: #34d399;
}

.play-perf-line.is-rtt {
  stroke: #38bdf8;
}

.play-perf-line.is-dec {
  stroke: #c084fc;
}

.play-perf-summary {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  margin-top: 6px;
  padding-top: 5px;
  border-top: 1px solid var(--play-border-subtle);
  font-size: 10.5px;
  color: var(--play-text-secondary);
}

.play-perf-details {
  margin-top: 7px;
  padding-top: 6px;
  border-top: 1px solid var(--play-border-subtle);
  display: flex;
  flex-direction: column;
  gap: 2px;
}
</style>
