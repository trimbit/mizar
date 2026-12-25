<template>
  <div class="play-ui-field play-slider-row">
    <div class="play-ui-field-head">
      <span class="play-ui-label">{{ label }}</span>
      <span class="play-ui-value" :class="{ 'play-ui-value-warn': warn }">{{ value }}</span>
    </div>
    <PlayRange
      :min="min"
      :max="max"
      :step="step"
      :disabled="disabled"
      :aria-label="label"
      :aria-valuetext="value"
      :model-value="modelValue"
      @update:model-value="emit('update:modelValue', $event)"
    />
    <p v-if="hint" class="play-ui-note">{{ hint }}</p>
  </div>
</template>

<script setup>
import PlayRange from './PlayRange.vue';

/** A continuous setting with its current value always visible. */
defineProps({
  label: { type: String, required: true },
  value: { type: String, required: true },
  hint: { type: String, default: '' },
  modelValue: { type: Number, default: 0 },
  min: { type: Number, default: 0 },
  max: { type: Number, default: 1 },
  step: { type: Number, default: 0.05 },
  disabled: { type: Boolean, default: false },
  warn: { type: Boolean, default: false },
});

const emit = defineEmits(['update:modelValue']);
</script>

<style scoped>
.play-slider-row {
  gap: 2px;
  padding: var(--play-space-3) 0;
}
</style>
