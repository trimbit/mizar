<script setup lang="ts">
withDefaults(defineProps<{
  size?: number;
  /** The light goes around the dial while something is loading. */
  loading?: boolean;
}>(), { size: 32 });
</script>

<template>
  <span
    class="mz-logo"
    :class="{ 'is-loading': loading }"
    :style="{ width: `${size}px`, height: `${size}px` }"
    aria-hidden="true"
  >
    <img src="/images/mizar-mark.png" :width="size" :height="size" alt="" draggable="false" />
  </span>
</template>

<style scoped>
.mz-logo {
  position: relative;
  display: block;
  flex-shrink: 0;
  overflow: hidden;
  border-radius: 22.5%;
  isolation: isolate;
}

.mz-logo img {
  display: block;
}

/* Colour dodge lifts the lit edges of the grooves and leaves the black between them. */
.is-loading::after {
  content: '';
  position: absolute;
  inset: -25%;
  background: conic-gradient(from 20deg at 45% 55%, #000 0 8%, #a9adb5 17%, #000 26% 58%, #8a90a0 67%, #000 76%);
  mix-blend-mode: color-dodge;
  animation: mz-logo-sweep 2.8s linear infinite;
}

@keyframes mz-logo-sweep {
  to { transform: rotate(1turn); }
}

@media (prefers-reduced-motion: reduce) {
  .is-loading::after { content: none; }
}
</style>
