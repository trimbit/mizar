<template>
  <div class="play-ui-field" :class="{ 'play-choice-inline': inline }">
    <div v-if="label" class="play-ui-field-head">
      <span class="play-ui-label">{{ label }}</span>
      <span v-if="value" class="play-ui-value">{{ value }}</span>
    </div>
    <div class="play-ui-segmented" :style="{ '--cols': options.length }" role="radiogroup" :aria-label="label || groupLabel">
      <button
        v-for="opt in options"
        :key="String(opt.value)"
        type="button"
        role="radio"
        class="play-ui-segmented-btn"
        :class="{ active: opt.value === modelValue }"
        :aria-checked="opt.value === modelValue"
        :disabled="disabled || opt.disabled"
        :title="opt.title || opt.hint || undefined"
        @click="emit('update:modelValue', opt.value)"
      >
        {{ opt.label }}
      </button>
    </div>
    <p v-if="note" class="play-ui-note play-choice-note">{{ note }}</p>
  </div>
</template>

<script setup>
import { computed } from 'vue';

/**
 * Pick exactly one of a few short options. `hint` on an option explains it while it is selected;
 * use PlayOptionList when people need to read the explanations before choosing.
 */
const props = defineProps({
  label: { type: String, default: '' },
  groupLabel: { type: String, default: '' },
  value: { type: String, default: '' },
  hint: { type: String, default: '' },
  options: {
    type: /** @type {import('vue').PropType<Array<{ value: any, label: string, title?: string, hint?: string, disabled?: boolean }>>} */ (
      Array
    ),
    required: true,
  },
  modelValue: { type: [String, Number, Boolean], default: '' },
  inline: { type: Boolean, default: false },
  disabled: { type: Boolean, default: false },
});

const emit = defineEmits(['update:modelValue']);

const note = computed(
  () => props.hint || props.options.find((opt) => opt.value === props.modelValue)?.hint || ''
);
</script>

<style scoped>
.play-choice-inline {
  display: grid;
  grid-template-columns: 72px minmax(0, 1fr);
  align-items: center;
}

.play-choice-inline > .play-choice-note {
  grid-column: 2;
}
</style>
