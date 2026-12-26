<script setup lang="ts">
import { computed, ref } from 'vue';
import { useI18n } from 'vue-i18n';
import { Activity, CircleHelp } from 'lucide-vue-next';
import TrendLine from './TrendLine.vue';
import { metric, type Sample } from '../lib/metrics';
import type { HostMetrics } from '../lib/api';

const props = defineProps<{ samples: Sample[]; metrics?: HostMetrics; stale: boolean }>();
const { t } = useI18n();
const help = ref(false);
const fields = computed(() => [
  { key: 'cpu', label: 'CPU', color: 'var(--mz-accent)', limit: 100 },
  { key: 'gpu', label: 'GPU', color: '#8b70da', limit: 100 },
  { key: 'memory', label: t('live.memory'), color: 'var(--mz-ok)', limit: 100 },
  { key: 'upload', label: t('live.upload'), color: 'var(--mz-info)' },
  { key: 'download', label: t('live.download'), color: '#da8b3a' },
] as const);
const last = computed(() => props.stale ? undefined : props.samples.at(-1));
const gb = (bytes?: number) => metric(bytes == null ? undefined : bytes / 2 ** 30);
</script>

<template>
  <section class="mz-card activity">
    <div class="mz-card-head">
      <h3 class="mz-card-title"><Activity :size="16" />{{ t('live.host') }}</h3>
      <div class="legend">{{ t('live.minute') }}
        <button class="mz-btn mz-btn-icon mz-btn-sm mz-btn-ghost" :aria-label="t('live.hostHelp')" :aria-expanded="help" @click="help = !help"><CircleHelp :size="14" /></button>
      </div>
    </div>
    <div class="readings">
      <div v-for="field in fields" :key="field.key" class="reading" :style="{ '--color': field.color }">
        <div class="label">{{ field.label }}</div>
        <div class="number tabular">
          {{ metric(last?.[field.key], field.key === 'memory' ? 0 : 1) }}
          <span>{{ 'limit' in field ? '%' : 'Mbps' }}</span>
        </div>
        <TrendLine :points="samples.map((s) => ({ at: s.at, value: s[field.key] }))" :limit="'limit' in field ? field.limit : undefined" />
      </div>
    </div>
    <p v-if="help" class="mz-card-sub">
      <template v-if="metrics?.memoryBytes">{{ t('live.memory') }} {{ gb(metrics.usedBytes) }} / {{ gb(metrics.memoryBytes) }} GiB · </template>
      {{ t('live.traffic') }} · {{ t('live.gpuHint') }}
    </p>
  </section>
</template>

<style scoped>
.mz-card-head { margin-bottom: 10px; }
.legend, .label { font-size: var(--mz-font-note); color: var(--mz-text-muted); display: flex; align-items: center; gap: 4px; }
.readings { display: grid; grid-template-columns: repeat(5, minmax(0, 1fr)); gap: 0; }
.reading { padding-inline: clamp(8px, 1.4vw, 22px); border-left: 1px solid var(--mz-divider); }
.reading:first-child { border-left: 0; padding-left: 0; }
.reading:last-child { padding-right: 0; }
.number { font-weight: 600; font-size: var(--mz-font-hero); letter-spacing: -.02em; margin-top: 2px; }
.number span { font-size: var(--mz-font-note); font-weight: 400; color: var(--mz-text-muted); }
.trend { color: var(--color); }
.mz-card-sub { margin-top: 12px; }
@media (max-width: 650px) { .number { font-size: var(--mz-font-display); } .number span { font-size: var(--mz-font-note); } }
@media (max-width: 550px) {
  .readings { grid-template-columns: repeat(6, minmax(0, 1fr)); row-gap: 12px; }
  .reading { grid-column: span 2; padding-inline: 12px; }
  .reading:nth-child(n+4) { grid-column: span 3; }
  .reading:nth-child(4) { border: none; padding-left: 0; }
}
</style>
