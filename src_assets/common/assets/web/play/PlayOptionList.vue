<template>
  <div class="play-options" role="radiogroup" :aria-label="label">
    <button
      v-for="opt in options"
      :key="String(opt.value)"
      type="button"
      role="radio"
      class="play-option"
      :class="{ active: opt.value === modelValue }"
      :aria-checked="opt.value === modelValue"
      :disabled="disabled || opt.disabled"
      @click="emit('select', opt.value)"
    >
      <component :is="opt.icon" v-if="opt.icon" :size="16" class="play-option-icon" />
      <span class="play-ui-row-text">
        <span class="play-ui-label play-option-label">{{ opt.label }}</span>
        <span v-if="opt.hint" class="play-ui-note">{{ opt.hint }}</span>
      </span>
      <span v-if="opt.meta" class="play-ui-note play-option-meta">{{ opt.meta }}</span>
      <Check :size="16" class="play-option-check" />
    </button>
  </div>
</template>

<script setup>
import { Check } from 'lucide-vue-next';

/** Pick one from a list where every option carries its own explanation. */
defineProps({
  label: { type: String, default: '' },
  options: {
    type: /** @type {import('vue').PropType<Array<{ value: any, label: string, hint?: string, meta?: string, icon?: any, disabled?: boolean }>>} */ (
      Array
    ),
    required: true,
  },
  modelValue: { type: [String, Number], default: '' },
  disabled: { type: Boolean, default: false },
});

const emit = defineEmits(['select']);
</script>

<style scoped>
.play-options {
  display: flex;
  flex-direction: column;
  gap: var(--play-space-1);
}

.play-option {
  display: flex;
  align-items: center;
  gap: var(--play-space-4);
  width: 100%;
  min-height: var(--play-row-h);
  padding: var(--play-space-3) var(--play-space-4);
  border-radius: var(--play-radius-control);
  border: 1px solid transparent;
  background: var(--play-surface-control);
  color: var(--play-text);
  text-align: left;
  cursor: pointer;
  transition: background-color 140ms ease, border-color 140ms ease;
}

@media (hover: hover) {
  .play-option:hover:not(.active):not(:disabled) {
    background: var(--play-surface-control-hover);
  }
}

.play-option.active {
  background: var(--play-accent-soft);
  border-color: var(--play-accent-border);
}

.play-option:disabled {
  cursor: not-allowed;
}

.play-option:disabled :is(.play-option-icon, .play-option-label) {
  opacity: 0.45;
}

.play-option-icon {
  flex-shrink: 0;
  color: var(--play-text-secondary);
}

.play-option-label {
  overflow: hidden;
  font-weight: 500;
  text-overflow: ellipsis;
}

.play-option-meta {
  flex-shrink: 0;
  font-variant-numeric: tabular-nums;
}

.play-option-check {
  flex-shrink: 0;
  color: var(--play-accent-text);
  visibility: hidden;
}

.play-option.active .play-option-check {
  visibility: visible;
}
</style>
