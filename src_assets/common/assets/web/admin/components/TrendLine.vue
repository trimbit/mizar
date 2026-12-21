<script setup lang="ts">
import { computed, useId } from 'vue';

const props = defineProps<{ points: { at: number; value?: number }[]; limit?: number }>();
const id = 'trend-' + useId();
const paths = computed(() => {
  const last = props.points.at(-1)?.at;
  if (last == null) return [];
  const ceiling = props.limit ?? Math.max(1, ...props.points.map((p) => p.value ?? 0)) * 1.12;
  const parts: Array<{ line: string; start: number; end: number; y: number }> = [];
  let previous: number | undefined;
  for (const p of props.points) {
    if (p.value == null || !Number.isFinite(p.value)) {
      previous = undefined;
      continue;
    }
    const x = 160 - (last - p.at) / 375;
    const y = 31 - Math.min(1, Math.max(0, p.value / ceiling)) * 29;
    if (previous == null || p.at - previous > 12000) {
      parts.push({ line: `M${x},${y}`, start: x, end: x, y });
    } else {
      const part = parts[parts.length - 1];
      part.line += ` L${x},${y}`;
      part.end = x;
      part.y = y;
    }
    previous = p.at;
  }
  return parts;
});
</script>

<template>
  <svg viewBox="0 0 160 34" preserveAspectRatio="none" aria-hidden="true" class="trend">
    <defs>
      <linearGradient :id="id" x2="0" y2="1">
        <stop stop-color="currentColor" stop-opacity=".16" />
        <stop offset="1" stop-color="currentColor" stop-opacity=".015" />
      </linearGradient>
    </defs>
    <path d="M0,31.5H160 M0,16.5H160" stroke="var(--mz-divider)" vector-effect="non-scaling-stroke" />
    <g v-for="p in paths" :key="p.start">
      <path :d="p.line + ' V34 H' + p.start + ' Z'" :fill="'url(#' + id + ')'" />
      <path :d="p.line" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linejoin="round" vector-effect="non-scaling-stroke" />
      <circle :cx="p.end" :cy="p.y" r="1.9" fill="currentColor" />
    </g>
  </svg>
</template>

<style scoped>
.trend { width: 100%; height: 34px; display: block; overflow: visible; margin-top: 4px; }
</style>
