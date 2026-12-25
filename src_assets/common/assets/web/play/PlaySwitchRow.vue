<template>
  <PlayRow
    tag="button"
    type="button"
    role="switch"
    class="play-switch-row"
    :label="label"
    :hint="hint"
    :aria-checked="modelValue"
    :aria-label="label"
    :aria-description="hint || undefined"
    :disabled="disabled"
    @click="emit('update:modelValue', !modelValue)"
  >
    <span class="play-ui-switch" :class="{ active: modelValue }" aria-hidden="true"></span>
  </PlayRow>
</template>

<script setup>
import PlayRow from './PlayRow.vue';

/** On/off setting; the whole row toggles. One-shot actions are buttons and choices are segmented. */
defineProps({
  label: { type: String, required: true },
  hint: { type: String, default: '' },
  modelValue: { type: Boolean, default: false },
  disabled: { type: Boolean, default: false },
});

const emit = defineEmits(['update:modelValue']);
</script>

<style scoped>
.play-switch-row {
  cursor: pointer;
}

.play-switch-row:disabled {
  cursor: not-allowed;
}

/* The hint stays readable because it says how to make the switch available */
.play-switch-row:disabled :deep(:is(.play-ui-label, .play-ui-switch)) {
  opacity: 0.45;
}
</style>
