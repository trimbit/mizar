<template>
  <div class="play-choice" :class="{ 'play-choice-inline': inline }">
    <span v-if="label" class="play-ui-sub-label play-choice-label">{{ label }}</span>
    <div class="play-ui-segmented" :style="{ gridTemplateColumns: `repeat(${options.length}, minmax(0, 1fr))` }" role="group" :aria-label="label">
      <button
        v-for="opt in options"
        :key="String(opt.value)"
        type="button"
        class="play-ui-segmented-btn"
        :class="{ active: opt.value === modelValue }"
        :aria-pressed="opt.value === modelValue"
        :title="opt.title || undefined"
        @click="emit('update:modelValue', opt.value)"
      >
        {{ opt.label }}
      </button>
    </div>
  </div>
</template>

<script setup>
/** Pick exactly one of a few options, always with a visible label. */
defineProps({
  label: { type: String, default: '' },
  options: {
    type: /** @type {import('vue').PropType<Array<{ value: any, label: string, title?: string }>>} */ (Array),
    required: true,
  },
  modelValue: { type: [String, Number, Boolean], default: '' },
  inline: { type: Boolean, default: false },
});

const emit = defineEmits(['update:modelValue']);
</script>

<style scoped>
.play-choice {
  display: flex;
  flex-direction: column;
  gap: var(--play-space-2);
}

.play-choice-inline {
  display: grid;
  grid-template-columns: 64px minmax(0, 1fr);
  align-items: center;
}
</style>
