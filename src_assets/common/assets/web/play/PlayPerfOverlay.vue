<template>
  <!-- Detailed Moonlight-style Performance Overlay (Ctrl+Alt+Shift+S) -->
  <div v-if="show" class="play-perf-overlay">
    <div>
      <strong>{{ codecBadgeLabel || (negotiated?.codec || '').toUpperCase() }}</strong>
      {{ stats.videoWidth || negotiated?.width }}×{{ stats.videoHeight || negotiated?.height }} @ {{ Math.round(stats.fps) }} fps
    </div>
    <div>Render: {{ stats.renderWidth }}×{{ stats.renderHeight }} ({{ windowSize.dpr }}× DPR, {{ webglActive ? 'WebGL2' : 'Native' }})</div>
    <div>Bitrate: {{ stats.bitrateMbps.toFixed(1) }} / {{ liveBitrateMbps }} Mbps {{ enableAbr ? '(ABR)' : '' }}</div>
    <div>Latency: RTT {{ stats.rttMs.toFixed(1) }} ms | Dec {{ stats.decodeMs.toFixed(1) }} ms | JB {{ stats.jitterBufferMs.toFixed(1) }} ms</div>
    <div>Health: Loss {{ stats.lossPct.toFixed(1) }}% | Drop {{ stats.framesDropped }} | NACK {{ stats.nackCount }} | PLI {{ stats.pliCount }} | Frz {{ stats.freezeCount }}</div>
    <div v-if="stats.iceRoute">
      Route: {{ stats.iceRoute.toUpperCase() }} ({{ stats.localCandidateType || '?' }} ↔ {{ stats.remoteCandidateType || '?' }}<span v-if="stats.iceProtocol">, {{ stats.iceProtocol }}</span>)
    </div>
  </div>
</template>

<script setup>
defineProps({
  show: { type: Boolean, default: false },
  codecBadgeLabel: { type: String, default: '' },
  negotiated: { type: Object, default: null },
  stats: { type: Object, required: true },
  windowSize: { type: Object, required: true },
  webglActive: { type: Boolean, default: false },
  liveBitrateMbps: { type: Number, default: 20 },
  enableAbr: { type: Boolean, default: false },
});
</script>

<style scoped>
.play-perf-overlay {
  position: fixed;
  top: max(56px, calc(env(safe-area-inset-top) + 48px));
  left: max(12px, env(safe-area-inset-left));
  z-index: var(--play-z-perf);
  pointer-events: none;
  contain: layout style;
  padding: 8px 12px;
  border-radius: 10px;
  background: var(--play-surface-bar);
  backdrop-filter: var(--play-blur-bar);
  -webkit-backdrop-filter: var(--play-blur-bar);
  border: 1px solid var(--play-border);
  color: var(--play-text-secondary);
  font-family: ui-monospace, SFMono-Regular, Menlo, Consolas, monospace;
  font-size: 11px;
  line-height: 1.5;
  font-variant-numeric: tabular-nums;
  min-width: min(54ch, calc(100vw - 24px));
}
</style>
