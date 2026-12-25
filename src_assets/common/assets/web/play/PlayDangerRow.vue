<template>
  <PlayRow
    class="play-danger-row"
    :class="{ armed }"
    :label="label"
    :hint="hint"
    @keydown.esc="onEscape"
  >
    <span v-if="armed" class="play-danger-actions">
      <button ref="cancelRef" type="button" class="play-ui-btn" @click="disarm">{{ $t('play.cancel') }}</button>
      <button type="button" class="play-ui-btn play-ui-btn-danger-solid" @click="onConfirm">
        {{ $t('play.danger_confirm', { action }) }}
      </button>
    </span>
    <button v-else ref="triggerRef" type="button" class="play-ui-btn play-ui-btn-danger" :disabled="disabled" @click="onTrigger">
      {{ action }}
    </button>
  </PlayRow>
</template>

<script setup>
import PlayRow from './PlayRow.vue';
import { useConfirmStep } from './use_confirm_step.js';

/** Red action that states its consequence and asks once more before running. */
const props = defineProps({
  label: { type: String, required: true },
  hint: { type: String, default: '' },
  action: { type: String, required: true },
  /** Off where one click is enough, e.g. leaving the stream with a mouse */
  confirm: { type: Boolean, default: true },
  disabled: { type: Boolean, default: false },
});

const emit = defineEmits(['confirm']);

const {
  armed,
  cancelRef,
  triggerRef,
  arm,
  disarm,
  confirm: onConfirm,
  onEscape,
} = useConfirmStep(() => emit('confirm'));

function onTrigger() {
  if (props.confirm) arm();
  else emit('confirm');
}
</script>

<style scoped>
.play-danger-row.armed {
  border-color: transparent;
  /* Bleeds to the card edge so the tint reads as one band */
  width: calc(100% + 2 * var(--play-space-3));
  margin: 0 calc(var(--play-space-3) * -1);
  padding-inline: var(--play-space-3);
  border-radius: var(--play-radius-control);
  background: var(--play-danger-soft);
}

.play-danger-actions {
  display: inline-flex;
  flex-shrink: 0;
  gap: var(--play-space-2);
}
</style>
