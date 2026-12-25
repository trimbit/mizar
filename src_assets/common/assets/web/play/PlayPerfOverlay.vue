<template>
  <!-- Objective, Directly Draggable Performance Telemetry Overlay (Ctrl+Alt+Shift+S) -->
  <div
    v-if="show"
    ref="overlayRef"
    data-play-ui-surface="perf-overlay"
    class="play-perf-overlay"
    :class="[`play-perf-mode-${effectiveMode}`, { 'play-perf-dragging': dragging }]"
    :style="overlayStyle"
    @pointerdown.stop="onDragPointerDown"
    @pointermove.stop="onDragPointerMove"
    @pointerup.stop="onDragPointerUp"
    @pointercancel.stop="onDragPointerUp"
    @click.stop
  >
    <!-- Header Bar -->
    <div class="play-perf-head">
      <strong
        class="play-perf-codec"
        :class="{ 'play-perf-codec-fallback': Boolean(fallbackNotice) }"
        :title="fallbackNotice || videoProfileDetail || codecBadgeLabel"
      >{{ codecBadgeLabel || (negotiated?.codec || '').toUpperCase() || 'STREAM' }}</strong>
      <span v-if="effectiveMode === 'compact'" class="play-perf-inline-metrics">
        <span>{{ Math.round(stats.fps || 0) }} FPS</span>
        <span>·</span>
        <span>{{ (stats.bitrateMbps || 0).toFixed(1) }} Mbps</span>
        <span>·</span>
        <span :class="rttToneClass">{{ (stats.rttMs || 0).toFixed(0) }} ms</span>
      </span>
      <span v-else-if="streamResolutionText" class="play-perf-res">
        {{ streamResolutionText }}
      </span>
      <div class="play-perf-mode-tabs" @pointerdown.stop>
        <button
          v-for="m in MODE_ITEMS"
          :key="m.id"
          type="button"
          class="play-perf-tab"
          :class="{ active: effectiveMode === m.id }"
          @click.stop="emit('update:mode', m.id)"
        >
          {{ $t(m.i18nKey) }}
        </button>
      </div>
    </div>

    <!-- Objective Live SVG Sparklines -->
    <div v-if="effectiveMode !== 'compact'" class="play-perf-sparks">
      <div class="play-perf-spark-item" :title="$t('play.perf_metric_fps_title')">
        <div class="play-perf-spark-meta">
          <span class="play-perf-k">{{ $t('play.hud_stat_fps') }}</span>
          <strong class="play-perf-v">{{ Math.round(stats.fps || 0) }}</strong>
        </div>
        <svg class="play-perf-svg" viewBox="0 0 96 22" preserveAspectRatio="none" aria-hidden="true">
          <polyline class="play-perf-line is-fps" :points="fpsPoints" />
        </svg>
      </div>

      <div class="play-perf-spark-item" :title="$t('play.perf_metric_rtt_title')">
        <div class="play-perf-spark-meta">
          <span class="play-perf-k">{{ $t('play.hud_stat_rtt') }}</span>
          <strong class="play-perf-v" :class="rttToneClass">{{ (stats.rttMs || 0).toFixed(1) }} ms</strong>
        </div>
        <svg class="play-perf-svg" viewBox="0 0 96 22" preserveAspectRatio="none" aria-hidden="true">
          <polyline class="play-perf-line is-rtt" :points="rttPoints" />
        </svg>
      </div>

      <div class="play-perf-spark-item" :title="$t('play.perf_metric_dec_title')">
        <div class="play-perf-spark-meta">
          <span class="play-perf-k">{{ $t('play.hud_stat_decode') }}</span>
          <strong class="play-perf-v" :class="decToneClass">{{ (stats.decodeMs || 0).toFixed(1) }} ms</strong>
        </div>
        <svg class="play-perf-svg" viewBox="0 0 96 22" preserveAspectRatio="none" aria-hidden="true">
          <polyline class="play-perf-line is-dec" :points="decPoints" />
        </svg>
      </div>
    </div>

    <!-- Objective Numeric Row (Graph Mode) -->
    <div v-if="effectiveMode === 'graph'" class="play-perf-summary">
      <span class="play-perf-summary-item">
        {{ (stats.bitrateMbps || 0).toFixed(1) }}/{{ liveBitrateMbps }} Mbps
        <span v-if="enableAbr" class="play-perf-pill is-muted">{{ $t('play.auto_bitrate') }}</span>
      </span>
      <span>{{ $t('play.perf_metric_jb') }} {{ (stats.jitterBufferMs || 0).toFixed(1) }} ms</span>
      <span :class="lossToneClass">{{ $t('play.perf_metric_loss') }} {{ (stats.lossPct || 0).toFixed(1) }}%</span>
    </div>
    <div v-if="effectiveMode === 'graph' && fallbackNotice" class="play-perf-fallback">
      {{ fallbackNotice }}
    </div>

    <!-- Full Objective Counters (Detail Mode) -->
    <div v-if="effectiveMode === 'detail'" class="play-perf-details">
      <span class="play-perf-label">{{ $t('play.perf_label_video') }}</span>
      <div class="play-perf-value">
        <div class="play-perf-value-main">
          <strong class="play-perf-emphasis">{{ streamResolutionText || '—' }}</strong>
          <span v-if="targetFps > 0" class="play-perf-muted">@ {{ targetFps }} FPS</span>
        </div>
        <div v-if="videoProfileDetail" class="play-perf-value-sub">{{ videoProfileDetail }}</div>
      </div>

      <div v-if="fallbackNotice" class="play-perf-fallback play-perf-full-span">{{ fallbackNotice }}</div>

      <span class="play-perf-label">{{ $t('play.perf_label_render') }}</span>
      <div class="play-perf-value">
        <div class="play-perf-value-main">
          <strong class="play-perf-emphasis">{{ renderResolutionText || '—' }}</strong>
          <span
            v-if="renderMatchBadge"
            class="play-perf-pill"
            :class="`is-${renderMatchBadge.severity}`"
            :title="renderMatchBadge.title"
          >{{ renderMatchBadge.label }}</span>
        </div>
        <div class="play-perf-value-sub">
          <span>{{ rendererLabel }}</span>
          <span class="play-perf-sep">·</span>
          <span class="play-perf-dpr" :title="screenDprTitle">{{ screenDprLabel }}</span>
        </div>
      </div>

      <span class="play-perf-label">{{ $t('play.perf_label_bitrate') }}</span>
      <div class="play-perf-value">
        <div class="play-perf-value-main">
          <span>{{ (stats.bitrateMbps || 0).toFixed(1) }} / {{ liveBitrateMbps }} Mbps</span>
          <span v-if="enableAbr" class="play-perf-pill is-muted">{{ $t('play.auto_bitrate') }}</span>
        </div>
      </div>

      <span class="play-perf-label">{{ $t('play.perf_label_timing') }}</span>
      <div class="play-perf-value">
        <div class="play-perf-value-main">
          <span :class="rttToneClass">{{ $t('play.perf_metric_rtt') }} {{ (stats.rttMs || 0).toFixed(1) }}</span>
          <span class="play-perf-sep">·</span>
          <span :class="decToneClass">{{ $t('play.perf_metric_dec') }} {{ (stats.decodeMs || 0).toFixed(1) }}</span>
          <span class="play-perf-sep">·</span>
          <span>{{ $t('play.perf_metric_jb') }} {{ (stats.jitterBufferMs || 0).toFixed(1) }} ms</span>
        </div>
      </div>

      <span class="play-perf-label">{{ $t('play.perf_label_packets') }}</span>
      <div class="play-perf-value">
        <div class="play-perf-value-main">
          <span :class="lossToneClass">{{ $t('play.perf_metric_loss') }} {{ (stats.lossPct || 0).toFixed(1) }}%</span>
          <span class="play-perf-sep">·</span>
          <span :class="{ 'play-perf-tone-warn': (stats.framesDropped || 0) > 0 }">
            {{ $t('play.perf_metric_drop') }} {{ stats.framesDropped || 0 }}
          </span>
          <span class="play-perf-sep">·</span>
          <span :class="{ 'play-perf-tone-warn': (stats.freezeCount || 0) > 0 }">
            {{ $t('play.perf_metric_freeze') }} {{ stats.freezeCount || 0 }}
          </span>
        </div>
        <div class="play-perf-value-sub">
          NACK {{ stats.nackCount || 0 }} · PLI {{ stats.pliCount || 0 }}
        </div>
      </div>

      <template v-if="stats.iceRoute">
        <span class="play-perf-label">{{ $t('play.perf_label_route') }}</span>
        <div class="play-perf-value">
          <div class="play-perf-value-main">
            <span>{{ routeTypeLabel }}</span>
            <span class="play-perf-muted">
              ({{ stats.localCandidateType || '?' }} ↔ {{ stats.remoteCandidateType || '?' }}<span v-if="stats.iceProtocol"> · {{ String(stats.iceProtocol).toUpperCase() }}</span>)
            </span>
          </div>
        </div>
      </template>
    </div>
  </div>
</template>

<script setup>
import { computed, onBeforeUnmount, onMounted, reactive, ref, watch } from 'vue';
import { useI18n } from 'vue-i18n';
import {
  computeRenderMatchInfo,
  formatDprValue,
  formatResolution,
  formatVideoProfileSummary,
} from './play_settings.js';

const { t } = useI18n();

const MAX_SAMPLES = 36;
const PERF_POS_STORAGE_KEY = 'mizar.play.perfPos.v1';
const MODE_ITEMS = [
  { id: 'compact', i18nKey: 'play.perf_mode_compact' },
  { id: 'graph', i18nKey: 'play.perf_mode_graph' },
  { id: 'detail', i18nKey: 'play.perf_mode_detail' },
];
const VALID_MODES = new Set(MODE_ITEMS.map((m) => m.id));

const props = defineProps({
  show: { type: Boolean, default: false },
  mode: { type: String, default: 'graph' },
  codecBadgeLabel: { type: String, default: '' },
  fallbackNotice: { type: String, default: '' },
  negotiated: { type: Object, default: null },
  stats: { type: Object, required: true },
  windowSize: { type: Object, required: true },
  webglActive: { type: Boolean, default: false },
  liveBitrateMbps: { type: Number, default: 20 },
  enableAbr: { type: Boolean, default: false },
});

const emit = defineEmits(['update:mode']);

const overlayRef = ref(null);
const dragging = ref(false);
const pos = reactive({ custom: false, x: 12, y: 56 });
let dragState = null;

const fpsHistory = ref([]);
const rttHistory = ref([]);
const decHistory = ref([]);

const effectiveMode = computed(() => (VALID_MODES.has(props.mode) ? props.mode : 'graph'));

const videoProfileDetail = computed(() => {
  const summary = formatVideoProfileSummary(props.negotiated, {
    includeCodec: true,
    includeBaseline: true,
  });
  if (!summary) return '';
  const range = props.negotiated?.fullRange ? 'Full' : 'Limited';
  return `${summary} (${range})`;
});

const streamWidth = computed(() => Number(props.stats?.videoWidth) || Number(props.negotiated?.width) || 0);
const streamHeight = computed(() => Number(props.stats?.videoHeight) || Number(props.negotiated?.height) || 0);
const streamResolutionText = computed(() => formatResolution(streamWidth.value, streamHeight.value));

const renderWidth = computed(() => Number(props.stats?.renderWidth) || 0);
const renderHeight = computed(() => Number(props.stats?.renderHeight) || 0);
const renderResolutionText = computed(() => formatResolution(renderWidth.value, renderHeight.value));

const targetFps = computed(() => {
  const fps = Number(props.negotiated?.fps);
  return Number.isFinite(fps) && fps > 0 ? Math.round(fps) : 0;
});

const renderMatchBadge = computed(() => {
  const info = computeRenderMatchInfo(
    streamWidth.value,
    streamHeight.value,
    renderWidth.value,
    renderHeight.value
  );
  if (!info) return null;
  if (info.status === 'exact') {
    return {
      label: t('play.perf_scale_exact'),
      title: t('play.perf_scale_exact_title'),
      severity: 'ok',
    };
  }
  if (info.status === 'near') {
    return {
      label: t('play.perf_scale_near'),
      title: t('play.perf_scale_near_title'),
      severity: 'ok',
    };
  }
  if (info.status === 'upscaled') {
    return {
      label: t('play.perf_scale_up', { ratio: info.ratioText }),
      title: t('play.perf_scale_up_title', { ratio: info.ratioText }),
      severity: info.severity,
    };
  }
  return {
    label: t('play.perf_scale_down', { ratio: info.ratioText }),
    title: t('play.perf_scale_down_title', { ratio: info.ratioText }),
    severity: info.severity,
  };
});

const rendererLabel = computed(() => (props.webglActive ? 'WebGL2' : t('play.perf_renderer_native')));
const formattedDpr = computed(() => formatDprValue(props.windowSize?.dpr));
const screenDprLabel = computed(() => t('play.perf_screen_dpr', { dpr: formattedDpr.value }));
const screenDprTitle = computed(() => t('play.perf_screen_dpr_title', { dpr: formattedDpr.value }));

const rttToneClass = computed(() => {
  const rtt = Number(props.stats?.rttMs) || 0;
  if (rtt >= 120) return 'play-perf-tone-danger';
  if (rtt >= 60) return 'play-perf-tone-warn';
  return '';
});

const decToneClass = computed(() => {
  const dec = Number(props.stats?.decodeMs) || 0;
  if (dec >= 33) return 'play-perf-tone-danger';
  if (dec >= 16) return 'play-perf-tone-warn';
  return '';
});

const lossToneClass = computed(() => {
  const loss = Number(props.stats?.lossPct) || 0;
  if (loss >= 3) return 'play-perf-tone-danger';
  if (loss >= 0.5) return 'play-perf-tone-warn';
  return '';
});

const routeTypeLabel = computed(() => {
  const raw = String(props.stats?.iceRoute || '').trim().toLowerCase();
  if (raw === 'direct') return t('play.perf_route_direct');
  if (raw === 'relay') return t('play.perf_route_relay');
  return raw.toUpperCase();
});

const overlayStyle = computed(() => {
  if (!pos.custom) return {};
  return {
    left: `${pos.x}px`,
    top: `${pos.y}px`,
    right: 'auto',
    bottom: 'auto',
  };
});

function loadSavedPos() {
  try {
    const raw = localStorage.getItem(PERF_POS_STORAGE_KEY);
    if (!raw) return;
    const parsed = JSON.parse(raw);
    if (parsed && Number.isFinite(parsed.x) && Number.isFinite(parsed.y)) {
      pos.custom = true;
      pos.x = Math.round(parsed.x);
      pos.y = Math.round(parsed.y);
      clampPosToViewport();
    }
  } catch (_) {}
}

function savePos() {
  if (!pos.custom) return;
  try {
    localStorage.setItem(PERF_POS_STORAGE_KEY, JSON.stringify({ x: pos.x, y: pos.y }));
  } catch (_) {}
}

function clampPosToViewport() {
  if (!pos.custom || typeof window === 'undefined') return;
  const rect = overlayRef.value?.getBoundingClientRect();
  const w = rect?.width || 300;
  const h = rect?.height || 100;
  const maxX = Math.max(8, window.innerWidth - w - 8);
  const maxY = Math.max(8, window.innerHeight - h - 8);
  pos.x = Math.round(Math.min(maxX, Math.max(8, pos.x)));
  pos.y = Math.round(Math.min(maxY, Math.max(8, pos.y)));
}

function onDragPointerDown(e) {
  if (e.pointerType === 'mouse' && e.button !== 0) return;
  if (e.target instanceof Element && e.target.closest('button')) return;
  const el = overlayRef.value;
  if (!el) return;
  const rect = el.getBoundingClientRect();
  try {
    el.setPointerCapture?.(e.pointerId);
  } catch (_) {}
  dragState = {
    pointerId: e.pointerId,
    startX: e.clientX,
    startY: e.clientY,
    origX: rect.left,
    origY: rect.top,
    width: rect.width,
    height: rect.height,
    moved: false,
  };
}

function onDragPointerMove(e) {
  if (!dragState || dragState.pointerId !== e.pointerId) return;
  const dx = e.clientX - dragState.startX;
  const dy = e.clientY - dragState.startY;
  if (!dragState.moved && Math.hypot(dx, dy) < 4) return;
  dragState.moved = true;
  dragging.value = true;
  pos.custom = true;
  const maxX = Math.max(8, window.innerWidth - dragState.width - 8);
  const maxY = Math.max(8, window.innerHeight - dragState.height - 8);
  pos.x = Math.round(Math.min(maxX, Math.max(8, dragState.origX + dx)));
  pos.y = Math.round(Math.min(maxY, Math.max(8, dragState.origY + dy)));
}

function onDragPointerUp(e) {
  if (!dragState || dragState.pointerId !== e.pointerId) return;
  const moved = dragState.moved;
  dragState = null;
  dragging.value = false;
  if (moved) savePos();
}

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
    } else if (pos.custom) {
      clampPosToViewport();
    }
  }
);

onMounted(() => {
  loadSavedPos();
  if (typeof window !== 'undefined') {
    window.addEventListener('resize', clampPosToViewport);
  }
});

onBeforeUnmount(() => {
  if (typeof window !== 'undefined') {
    window.removeEventListener('resize', clampPosToViewport);
  }
});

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
</script>

<style scoped>
.play-perf-overlay {
  position: fixed;
  top: max(56px, calc(env(safe-area-inset-top) + 48px));
  left: max(12px, env(safe-area-inset-left));
  z-index: var(--play-z-perf);
  pointer-events: auto;
  touch-action: none;
  contain: layout style paint;
  padding: var(--play-space-3) var(--play-space-4);
  border-radius: var(--play-radius-card);
  background: var(--play-surface-panel);
  backdrop-filter: var(--play-blur-panel);
  -webkit-backdrop-filter: var(--play-blur-panel);
  border: 1px solid var(--play-border-strong);
  box-shadow: var(--play-shadow-panel);
  color: var(--play-text-secondary);
  font-family: var(--play-font-mono);
  font-size: var(--play-font-sm);
  line-height: 1.45;
  font-variant-numeric: tabular-nums;
  user-select: none;
  -webkit-user-select: none;
  cursor: grab;
}

.play-perf-dragging {
  cursor: grabbing;
  border-color: var(--play-accent-border);
}

.play-perf-mode-compact {
  padding: 5px var(--play-space-4);
  border-radius: var(--play-radius-pill);
}

.play-perf-mode-graph {
  width: min(326px, calc(100vw - 24px));
}

.play-perf-mode-detail {
  width: min(392px, calc(100vw - 24px));
}

.play-perf-head {
  display: flex;
  align-items: center;
  gap: var(--play-space-2);
  min-width: 0;
}

.play-perf-codec {
  color: var(--play-text);
  font-size: var(--play-font-md);
  letter-spacing: 0.02em;
  white-space: nowrap;
  min-width: 0;
  overflow: hidden;
  text-overflow: ellipsis;
}

.play-perf-codec-fallback {
  color: var(--play-warn-text);
}

.play-perf-res,
.play-perf-inline-metrics {
  display: inline-flex;
  align-items: center;
  gap: var(--play-space-1);
  color: var(--play-text-secondary);
  white-space: nowrap;
  flex-shrink: 0;
}

.play-perf-mode-tabs {
  margin-left: auto;
  display: inline-flex;
  align-items: center;
  gap: 2px;
  padding: 2px;
  border-radius: var(--play-radius-sm);
  background: var(--play-surface-inset);
  border: 1px solid var(--play-border-subtle);
  flex-shrink: 0;
}

.play-perf-tab {
  padding: 2px var(--play-space-2);
  border: none;
  border-radius: calc(var(--play-radius-sm) - 1px);
  background: transparent;
  color: var(--play-text-muted);
  font-family: inherit;
  font-size: var(--play-font-xs);
  cursor: pointer;
}

.play-perf-tab:hover {
  color: var(--play-text);
}

.play-perf-tab.active {
  background: rgba(255, 255, 255, 0.17);
  color: var(--play-text);
  font-weight: 600;
}

.play-perf-sparks {
  display: grid;
  grid-template-columns: repeat(3, minmax(0, 1fr));
  gap: var(--play-space-2);
  margin-top: var(--play-space-3);
}

.play-perf-spark-item {
  display: flex;
  flex-direction: column;
  gap: 3px;
  padding: 5px var(--play-space-2);
  border-radius: var(--play-radius-control);
  background: var(--play-surface-subtle);
  border: 1px solid var(--play-border-subtle);
}

.play-perf-spark-meta {
  display: flex;
  align-items: baseline;
  justify-content: space-between;
  gap: var(--play-space-1);
}

.play-perf-k {
  font-size: var(--play-font-xs);
  color: var(--play-text-muted);
}

.play-perf-v {
  font-size: var(--play-font-md);
  color: var(--play-text);
}

.play-perf-svg {
  width: 100%;
  height: 20px;
  display: block;
}

.play-perf-line {
  fill: none;
  stroke-width: 1.5;
  stroke-linecap: round;
  stroke-linejoin: round;
}

.play-perf-line.is-fps {
  stroke: var(--play-metric-fps);
}

.play-perf-line.is-rtt {
  stroke: var(--play-metric-rtt);
}

.play-perf-line.is-dec {
  stroke: var(--play-metric-dec);
}

.play-perf-summary {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: var(--play-space-2);
  margin-top: var(--play-space-2);
  padding-top: 5px;
  border-top: 1px solid var(--play-border-subtle);
  font-size: var(--play-font-sm);
  color: var(--play-text-secondary);
}

.play-perf-summary-item {
  display: inline-flex;
  align-items: center;
  gap: var(--play-space-1);
}

.play-perf-details {
  margin-top: var(--play-space-3);
  padding-top: var(--play-space-2);
  border-top: 1px solid var(--play-border-subtle);
  display: grid;
  grid-template-columns: auto minmax(0, 1fr);
  column-gap: var(--play-space-3);
  row-gap: 6px;
  align-items: baseline;
}

.play-perf-label {
  color: var(--play-text-muted);
  font-size: var(--play-font-xs);
  white-space: nowrap;
}

.play-perf-value {
  min-width: 0;
  display: flex;
  flex-direction: column;
  gap: 2px;
}

.play-perf-value-main {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 4px var(--play-space-1);
  color: var(--play-text-secondary);
}

.play-perf-value-sub {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 4px;
  color: var(--play-text-muted);
  font-size: var(--play-font-xs);
  line-height: 1.35;
}

.play-perf-emphasis {
  color: var(--play-text);
  font-weight: 600;
}

.play-perf-muted {
  color: var(--play-text-muted);
}

.play-perf-sep {
  color: var(--play-text-muted);
  opacity: 0.7;
}

.play-perf-dpr {
  text-decoration: underline dotted rgba(255, 255, 255, 0.25);
  text-underline-offset: 2px;
  cursor: help;
}

.play-perf-pill {
  display: inline-flex;
  align-items: center;
  padding: 0 5px;
  border-radius: var(--play-radius-pill);
  font-size: 10px;
  line-height: 16px;
  font-weight: 600;
  white-space: nowrap;
  border: 1px solid var(--play-border-subtle);
  background: var(--play-surface-subtle);
  color: var(--play-text-secondary);
}

.play-perf-pill.is-ok {
  color: #4ade80;
  background: rgba(34, 197, 94, 0.14);
  border-color: rgba(34, 197, 94, 0.36);
}

.play-perf-pill.is-warn {
  color: var(--play-warn-text);
  background: var(--play-warn-bg);
  border-color: var(--play-warn-border);
}

.play-perf-pill.is-muted {
  color: var(--play-text-muted);
  background: var(--play-surface-subtle);
  border-color: var(--play-border-subtle);
}

.play-perf-tone-warn {
  color: var(--play-warn-text);
}

.play-perf-tone-danger {
  color: var(--play-danger-text);
}

.play-perf-full-span {
  grid-column: 1 / -1;
}

.play-perf-fallback {
  margin-top: var(--play-space-1);
  color: var(--play-warn-text);
  font-size: var(--play-font-xs);
  line-height: 1.4;
}
</style>
