<template>
  <!-- Drawn with the real toolbar pieces so the preview can never drift from what users get -->
  <div class="hc-preview">
    <div v-for="row in rows" :key="row.mode" class="hc-preview-row">
      <span class="hc-preview-caption">{{ $t(row.labelKey) }}</span>
      <div class="hc-preview-pill" :style="pillStyle" :inert="true" aria-hidden="true">
        <div class="hc-preview-track">
          <span v-if="config.showStatusDot" class="hc-preview-dot"></span>
          <strong v-if="config.showStatusLabel">{{ $t('play.status_good') }}</strong>
          <PlayHudStats
            :config="row.stats"
            :values="SAMPLE_STATS"
            codec-label="HEVC"
            resolution-label="1920×1080"
            :show-bitrate-target="Boolean(config.showBitrateTarget)"
          />
          <PlayHudAction v-for="action in row.layout.bar" :key="action.id" :action="action" />
        </div>
        <PlayHudAction v-for="action in row.layout.pinned" :key="action.id" :action="action" />
      </div>
    </div>
  </div>
</template>

<script setup>
import { computed } from 'vue';
import PlayHudAction from './PlayHudAction.vue';
import PlayHudStats from './PlayHudStats.vue';
import { layoutHudActions } from './hud_actions.js';
import { formatHudStats } from './hud_config.js';

const props = defineProps({
  config: { type: Object, required: true },
});

const SAMPLE_STATS = formatHudStats({ fps: 60, bitrateMbps: 14.2, rttMs: 8, decodeMs: 2.1, lossPct: 0 }, 20);

// Same rule as the toolbar: narrow and touch screens keep expand/collapse inside More.
const isTight =
  typeof window !== 'undefined' &&
  typeof window.matchMedia === 'function' &&
  window.matchMedia('(max-width: 768px), (pointer: coarse)').matches;

const rows = computed(() =>
  [
    { mode: 'expanded', labelKey: 'play.hud_state_expanded', stats: props.config.stats },
    { mode: 'compact', labelKey: 'play.hud_state_compact', stats: props.config.compactStats },
  ].map((row) => ({
    ...row,
    layout: layoutHudActions(props.config, {
      mode: row.mode,
      isTight,
      form: { enableClipboard: true },
      serverConfig: { capabilities: { fileTransfer: true } },
      customButtonsEnabled: true,
    }),
  }))
);

const pillStyle = computed(() => ({
  '--hud-scale': String(props.config.scale),
  opacity: String(props.config.opacity),
}));
</script>

<style scoped>
.hc-preview {
  display: flex;
  flex-direction: column;
  gap: var(--play-space-4);
  padding: var(--play-space-4);
  border: 1px solid var(--play-border-subtle);
  border-radius: var(--play-radius-card);
  background: linear-gradient(135deg, #46505f, #1b212b);
}

.hc-preview-row {
  display: flex;
  flex-direction: column;
  align-items: flex-start;
  gap: 4px;
}

.hc-preview-caption {
  color: var(--play-text-secondary);
  font-size: var(--play-font-note);
}

/* The real toolbar scrolls on one line; here the scrolling part wraps so nothing chosen is hidden. */
.hc-preview-pill {
  --play-hud-btn-size: 25px;
  --play-hud-icon-size: 14px;
  --play-hud-touch-min: 28px;
  --play-hud-caret-touch: 24px;
  display: flex;
  align-items: center;
  gap: 1px;
  max-width: 100%;
  padding: 3px 5px 3px 10px;
  border: 1px solid var(--play-border);
  border-radius: 20px;
  background: var(--play-surface-bar);
  color: var(--play-text);
  font-size: calc(var(--play-font-body) * var(--hud-scale, 1));
  white-space: nowrap;
}

.hc-preview-track {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: inherit;
  min-width: 0;
}

.hc-preview-track > :deep(span),
.hc-preview-track > strong {
  margin-right: 6px;
}

.hc-preview-dot {
  width: 8px;
  height: 8px;
  flex-shrink: 0;
  border-radius: 50%;
  background: var(--play-ok);
}
</style>
