<template>
  <div class="mz-field">
    <label :for="id" class="mz-label">{{ label }}</label>
    <select
      :id="id"
      v-model="value"
      class="mz-select"
      :disabled="disabled"
      :aria-describedby="note ? `${id}-hint` : undefined"
    >
      <option v-for="opt in options" :key="String(opt.value)" :value="opt.value" :disabled="opt.disabled">
        {{ opt.label }}
      </option>
    </select>
    <div v-if="note" :id="`${id}-hint`" class="mz-hint">{{ note }}</div>
  </div>
</template>

<script setup>
import { computed } from 'vue';

/** Connect-page dropdown that explains the option currently chosen. */
const props = defineProps({
  id: { type: String, required: true },
  label: { type: String, required: true },
  options: {
    type: /** @type {import('vue').PropType<import('./play_options.js').PlayOption[]>} */ (Array),
    required: true,
  },
  modelValue: { type: [String, Number, Boolean], default: undefined },
  /** Replaces the explanation of the chosen option, e.g. to say why the field is disabled */
  hint: { type: String, default: '' },
  disabled: { type: Boolean, default: false },
});

const emit = defineEmits(['update:modelValue']);

const value = computed({
  get: () => props.modelValue,
  set: (next) => emit('update:modelValue', next),
});
const note = computed(() => props.hint || props.options.find((opt) => opt.value === props.modelValue)?.hint || '');
</script>
