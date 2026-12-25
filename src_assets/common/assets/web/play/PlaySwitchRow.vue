<template>
  <div class="play-ui-setting-row">
    <div class="play-switch-row-text">
      <span class="play-switch-row-label">{{ label }}</span>
      <span v-if="hint" class="play-switch-row-hint">{{ hint }}</span>
    </div>
    <button
      type="button"
      role="switch"
      class="play-ui-switch"
      :class="{ active: modelValue }"
      :aria-checked="modelValue"
      :aria-label="label"
      :disabled="disabled"
      @click="emit('update:modelValue', !modelValue)"
    >
      <span class="play-ui-switch-thumb"></span>
    </button>
  </div>
</template>

<script setup>
/** On/off setting. One-shot actions are buttons and choices are segmented, never this. */
defineProps({
  label: { type: String, required: true },
  hint: { type: String, default: '' },
  modelValue: { type: Boolean, default: false },
  disabled: { type: Boolean, default: false },
});

const emit = defineEmits(['update:modelValue']);
</script>

<style scoped>
.play-switch-row-text {
  display: flex;
  flex-direction: column;
  gap: 2px;
  min-width: 0;
}

.play-switch-row-label {
  color: var(--play-text);
  font-size: var(--play-font-base);
  line-height: 1.35;
}

.play-switch-row-hint {
  color: var(--play-text-muted);
  font-size: var(--play-font-sm);
  line-height: 1.4;
}
</style>
