<script setup lang="ts">
const props = defineProps<{
  modelValue: boolean;
  disabled?: boolean;
  label?: string;
}>();

const emit = defineEmits<{
  (e: 'update:modelValue', value: boolean): void;
}>();

function toggle() {
  if (props.disabled) return;
  emit('update:modelValue', !props.modelValue);
}
</script>

<template>
  <button
    type="button"
    role="switch"
    class="mz-switch"
    :class="{ on: modelValue }"
    :aria-checked="modelValue"
    :aria-label="label"
    :disabled="disabled"
    @click="toggle"
  >
    <span class="mz-switch-thumb" />
  </button>
</template>

<style scoped>
.mz-switch {
  position: relative;
  width: 40px;
  height: 23px;
  border-radius: 999px;
  border: 1px solid var(--mz-border-strong);
  background: var(--mz-surface-active);
  padding: 2px;
  cursor: pointer;
  flex-shrink: 0;
  transition: background-color 160ms var(--mz-ease), border-color 160ms var(--mz-ease);
}

.mz-switch.on {
  background: var(--mz-accent);
  border-color: transparent;
}

.mz-switch:disabled {
  opacity: 0.45;
  cursor: not-allowed;
}

.mz-switch:focus-visible {
  outline: 2px solid var(--mz-accent);
  outline-offset: 2px;
}

.mz-switch-thumb {
  display: block;
  width: 17px;
  height: 17px;
  border-radius: 50%;
  background: #ffffff;
  box-shadow: 0 1px 3px rgba(0, 0, 0, 0.25);
  transition: transform 160ms var(--mz-ease);
}

.mz-switch.on .mz-switch-thumb {
  background: var(--mz-accent-fg);
  transform: translateX(17px);
}
</style>
