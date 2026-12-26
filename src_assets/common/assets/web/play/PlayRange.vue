<template>
  <input
    type="range"
    class="play-range"
    :min="min"
    :max="max"
    :value="modelValue"
    :style="{ '--range-ratio': ratio }"
    @input="emit('update:modelValue', Number(/** @type {HTMLInputElement} */ ($event.target).value))"
  />
</template>

<script setup>
import { computed } from 'vue';

const props = defineProps({
  modelValue: { type: Number, default: 0 },
  min: { type: [Number, String], default: 0 },
  max: { type: [Number, String], default: 100 },
});

const emit = defineEmits(['update:modelValue']);

const ratio = computed(() => {
  const min = Number(props.min);
  const span = Number(props.max) - min;
  if (!(span > 0)) return '0';
  return String(Math.max(0, Math.min(1, (Number(props.modelValue) - min) / span)));
});
</script>

<style scoped>
/* Drawn by hand: with a dark accent, browsers flip native tracks to white for contrast. */
.play-range {
  --thumb: 16px;
  --fill: calc(var(--thumb) / 2 + (100% - var(--thumb)) * var(--range-ratio));
  --track: linear-gradient(
    to right,
    var(--range-accent, var(--play-accent)) 0 var(--fill),
    var(--range-track, rgba(255, 255, 255, 0.2)) var(--fill) 100%
  );
  -webkit-appearance: none;
  appearance: none;
  display: block;
  width: 100%;
  min-width: 0;
  height: 22px;
  margin: 0;
  background: transparent;
  cursor: pointer;
}

.play-range::-webkit-slider-runnable-track {
  height: 4px;
  border-radius: 999px;
  background: var(--track);
}

.play-range::-moz-range-track {
  height: 4px;
  border-radius: 999px;
  background: var(--track);
}

.play-range::-webkit-slider-thumb {
  -webkit-appearance: none;
  width: var(--thumb);
  height: var(--thumb);
  margin-top: calc(2px - var(--thumb) / 2);
  border: none;
  border-radius: 50%;
  background: #ffffff;
  box-shadow: 0 1px 4px rgba(0, 0, 0, 0.5), 0 0 0 0.5px rgba(0, 0, 0, 0.2);
  transition: transform 120ms ease;
}

.play-range::-moz-range-thumb {
  width: var(--thumb);
  height: var(--thumb);
  border: none;
  border-radius: 50%;
  background: #ffffff;
  box-shadow: 0 1px 4px rgba(0, 0, 0, 0.5), 0 0 0 0.5px rgba(0, 0, 0, 0.2);
}

.play-range:active::-webkit-slider-thumb {
  transform: scale(1.12);
}

.play-range:disabled {
  opacity: 0.4;
  cursor: not-allowed;
}

@media (pointer: coarse) {
  .play-range {
    --thumb: 24px;
    height: 40px;
  }
}
</style>
