<script setup lang="ts">
import { computed, useId } from 'vue';
import { MARK_REGULAR, MARK_SMALL, SCREEN } from '../lib/mizarMark';

const props = withDefaults(defineProps<{
  size?: number;
  /** Light travels outwards from both stars while something is loading. */
  loading?: boolean;
}>(), { size: 32 });

const mark = computed(() => (props.size < 40 ? MARK_SMALL : MARK_REGULAR));
const clip = useId();
</script>

<template>
  <svg
    class="mz-logo"
    :class="{ 'is-loading': loading }"
    :width="size"
    :height="size"
    viewBox="0 0 100 100"
    aria-hidden="true"
  >
    <clipPath :id="clip"><path :d="SCREEN" /></clipPath>
    <g :clip-path="`url(#${clip})`">
      <rect width="100" height="100" :fill="mark.ground" />
      <path
        v-for="(band, i) in mark.bands"
        :key="i"
        class="mz-logo-band"
        :d="band.d"
        :fill="band.fill"
        :style="{ animationDelay: `${(mark.bands.length - 1 - i) * 130}ms` }"
      />
    </g>
  </svg>
</template>

<style scoped>
.mz-logo {
  display: block;
  flex-shrink: 0;
}

.is-loading .mz-logo-band {
  animation: mz-logo-pulse 1.8s cubic-bezier(0.4, 0, 0.2, 1) infinite;
}

/* The stars themselves stay lit; only their light moves. */
.is-loading .mz-logo-band:last-child {
  animation: none;
}

@keyframes mz-logo-pulse {
  0%, 60%, 100% { opacity: 1; }
  28% { opacity: 0.35; }
}

@media (prefers-reduced-motion: reduce) {
  .is-loading .mz-logo-band { animation: none; }
}
</style>
