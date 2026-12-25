<template>
  <label class="play-form-switch" :class="{ disabled }" :for="id">
    <input
      :id="id"
      class="play-form-switch-input"
      type="checkbox"
      role="switch"
      :checked="modelValue"
      :disabled="disabled"
      :aria-describedby="hint ? `${id}-hint` : undefined"
      @change="emit('update:modelValue', /** @type {HTMLInputElement} */ ($event.target).checked)"
    />
    <span class="play-form-switch-track" aria-hidden="true"></span>
    <span class="play-form-switch-text">
      <span class="play-form-switch-label">{{ label }}</span>
      <span v-if="hint" :id="`${id}-hint`" class="mz-hint">{{ hint }}</span>
    </span>
  </label>
</template>

<script setup>
/** Connect-page switch: name first, then what it changes. */
defineProps({
  id: { type: String, required: true },
  label: { type: String, required: true },
  hint: { type: String, default: '' },
  modelValue: { type: Boolean, default: false },
  disabled: { type: Boolean, default: false },
});

const emit = defineEmits(['update:modelValue']);
</script>

<style scoped>
.play-form-switch {
  display: flex;
  align-items: flex-start;
  gap: 10px;
  cursor: pointer;
  user-select: none;
}

.play-form-switch.disabled {
  cursor: not-allowed;
}

.play-form-switch.disabled :is(.play-form-switch-track, .play-form-switch-label) {
  opacity: 0.48;
}

.play-form-switch-input {
  position: absolute;
  opacity: 0;
  width: 0;
  height: 0;
  pointer-events: none;
}

.play-form-switch-track {
  position: relative;
  width: 34px;
  height: 20px;
  border-radius: 999px;
  background: var(--mz-border-strong);
  flex-shrink: 0;
  transition: background-color 150ms var(--mz-ease);
}

.play-form-switch-track::after {
  content: '';
  position: absolute;
  top: 2px;
  left: 2px;
  width: 16px;
  height: 16px;
  border-radius: 50%;
  background: #ffffff;
  box-shadow: 0 1px 2px rgba(15, 23, 42, 0.25);
  transition: transform 150ms var(--mz-ease);
}

.play-form-switch-input:checked + .play-form-switch-track {
  background: var(--mz-accent);
}

.play-form-switch-input:checked + .play-form-switch-track::after {
  transform: translateX(14px);
}

.play-form-switch-input:focus-visible + .play-form-switch-track {
  outline: 2px solid var(--mz-accent);
  outline-offset: 2px;
}

.play-form-switch-text {
  display: flex;
  flex-direction: column;
  gap: 2px;
  min-width: 0;
}

.play-form-switch-label {
  font-size: var(--play-font-body);
  line-height: 20px;
  color: var(--mz-text);
}
</style>
