<template>
  <span class="play-confirm">
    <template v-if="armed">
      <button ref="cancelRef" type="button" class="mz-btn mz-btn-sm" @click="disarm">{{ $t('play.cancel') }}</button>
      <button type="button" class="mz-btn mz-btn-sm play-confirm-run" @click="confirm">
        {{ $t('play.danger_confirm', { action }) }}
      </button>
    </template>
    <button
      v-else
      ref="triggerRef"
      type="button"
      class="mz-btn mz-btn-sm"
      :class="{ 'mz-btn-danger': danger, 'mz-btn-ghost': ghost, 'mz-btn-icon': iconOnly }"
      :title="hint || undefined"
      :aria-label="iconOnly ? action : undefined"
      :disabled="disabled"
      @click="arm"
    >
      <slot />
      <span v-if="!iconOnly">{{ action }}</span>
    </button>
  </span>
</template>

<script setup>
import { useConfirmStep } from './use_confirm_step.js';

/** Connect-page button that asks once more before running. */
defineProps({
  action: { type: String, required: true },
  hint: { type: String, default: '' },
  danger: { type: Boolean, default: false },
  ghost: { type: Boolean, default: false },
  iconOnly: { type: Boolean, default: false },
  disabled: { type: Boolean, default: false },
});

const emit = defineEmits(['confirm']);

const { armed, cancelRef, triggerRef, arm, disarm, confirm } = useConfirmStep(() => emit('confirm'));
</script>

<style scoped>
.play-confirm {
  display: inline-flex;
  gap: 6px;
}

.play-confirm-run,
.play-confirm-run:hover:not(:disabled) {
  /* Dark enough for white text in both themes */
  background: #dc2626;
  border-color: transparent;
  color: #ffffff;
}

.play-confirm-run:hover:not(:disabled) {
  background: #b91c1c;
}
</style>
