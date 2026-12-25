<template>
  <span
    v-if="config.codec && codecLabel"
    class="play-hud-codec"
    :class="{ 'play-hud-codec-fallback': hasFallback }"
  >{{ codecLabel }}</span>
  <span v-if="config.resolution && resolutionLabel" class="play-hud-stat"><strong>{{ resolutionLabel }}</strong></span>
  <span v-if="config.fps" class="play-hud-stat">
    <strong :style="{ minWidth: `${fpsDigits}ch` }">{{ values.fps }}</strong> FPS
  </span>
  <span v-if="config.bitrate" class="play-hud-stat">
    <strong :style="{ minWidth: '3.4ch' }">{{ values.bitrate }}</strong><span
      v-if="showBitrateTarget"
      class="play-hud-target"
      :class="{ 'play-hud-target-pulse': abrPulse }"
    >/{{ values.bitrateTarget }}</span> Mbps
  </span>
  <span v-if="config.rtt" class="play-hud-stat">
    <strong :style="{ minWidth: '2ch' }">{{ values.rttCompact }}</strong> ms
  </span>
  <span v-if="config.decode" class="play-hud-stat">
    {{ $t('play.hud_stat_decode') }} <strong :style="{ minWidth: '2.4ch' }">{{ values.decode }}</strong> ms
  </span>
  <span v-if="config.loss" class="play-hud-stat">
    {{ $t('play.hud_stat_loss') }} <strong :style="{ minWidth: '2.4ch' }">{{ values.loss }}</strong>%
  </span>
</template>

<script setup>
defineProps({
  config: { type: Object, required: true },
  values: { type: Object, required: true },
  codecLabel: { type: String, default: '' },
  hasFallback: { type: Boolean, default: false },
  resolutionLabel: { type: String, default: '' },
  showBitrateTarget: { type: Boolean, default: false },
  abrPulse: { type: Boolean, default: false },
  fpsDigits: { type: Number, default: 2 },
});
</script>

<style scoped>
.play-hud-stat {
  white-space: nowrap;
  font-variant-numeric: tabular-nums;
}

/* Reserve digits so a value changing length never nudges the whole centered toolbar. */
.play-hud-stat strong {
  display: inline-block;
  text-align: right;
  font-weight: 600;
}

.play-hud-target {
  color: var(--play-text-muted);
  transition: color 300ms ease;
}

.play-hud-target-pulse {
  color: var(--play-warn-strong);
}

.play-hud-codec {
  padding: calc(1.5px * var(--hud-scale, 1)) calc(6px * var(--hud-scale, 1));
  border-radius: var(--play-radius-pill);
  background: var(--play-surface-control);
  color: var(--play-text-secondary);
  font-size: calc(var(--play-hud-badge-font) * var(--hud-scale, 1));
  font-weight: 600;
  white-space: nowrap;
}

.play-hud-codec-fallback {
  background: var(--play-warn-bg);
  color: var(--play-warn-text);
}
</style>
