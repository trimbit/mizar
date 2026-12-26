<template>
  <PlayFormRow :id="id" :label="label" :hint="hint" bare>
    <button
      :id="id"
      type="button"
      role="switch"
      class="mz-switch"
      :class="{ on: modelValue }"
      :aria-checked="modelValue"
      :aria-describedby="hint ? `${id}-hint` : undefined"
      :disabled="disabled"
      @click="emit('update:modelValue', !modelValue)"
    >
      <span class="mz-switch-thumb" />
    </button>
  </PlayFormRow>
</template>

<script setup>
import PlayFormRow from './PlayFormRow.vue';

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
