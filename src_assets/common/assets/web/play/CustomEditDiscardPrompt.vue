<template>
  <div class="cb-discard" data-play-ui-surface="custom-buttons-prompt" @pointerdown.stop @click.self="emit('keep')">
    <div
      class="cb-discard-card"
      role="alertdialog"
      aria-modal="true"
      aria-labelledby="cb-discard-title"
      aria-describedby="cb-discard-body"
      @keydown.tab.prevent="focusOther"
    >
      <h3 id="cb-discard-title">{{ $t('play.custom_discard_title') }}</h3>
      <p id="cb-discard-body">{{ $t('play.custom_discard_body') }}</p>
      <div class="cb-discard-actions">
        <button ref="keepRef" type="button" class="play-ui-btn play-ui-btn-primary" @click="emit('keep')">
          {{ $t('play.custom_discard_keep') }}
        </button>
        <button ref="discardRef" type="button" class="play-ui-btn play-ui-btn-danger" @click="emit('discard')">
          {{ $t('play.custom_discard_confirm') }}
        </button>
      </div>
    </div>
  </div>
</template>

<script setup>
import { onMounted, ref } from 'vue';
import { useEscapeKey } from './use_escape_stack.js';

const emit = defineEmits(['keep', 'discard']);

/** @type {import('vue').Ref<HTMLButtonElement | null>} */
const keepRef = ref(null);
/** @type {import('vue').Ref<HTMLButtonElement | null>} */
const discardRef = ref(null);

function focusOther() {
  (document.activeElement === keepRef.value ? discardRef : keepRef).value?.focus();
}

// Holding Escape opens this prompt and must not close it again right away.
useEscapeKey(
  () => true,
  (/** @type {KeyboardEvent} */ e) => {
    if (!e.repeat) emit('keep');
  }
);

onMounted(() => keepRef.value?.focus({ preventScroll: true }));
</script>

<style scoped>
.cb-discard {
  position: fixed;
  inset: 0;
  z-index: var(--play-z-floating-high);
  display: flex;
  align-items: center;
  justify-content: center;
  padding: var(--play-space-5);
  background: rgba(0, 0, 0, 0.45);
  pointer-events: auto;
  cursor: default;
}

.cb-discard-card {
  max-width: 360px;
  padding: 20px;
  border-radius: var(--play-radius-panel);
  background: var(--play-surface-modal);
  border: 1px solid var(--play-border-strong);
  box-shadow: var(--play-shadow-bar);
  color: var(--play-text-secondary);
  font-size: var(--play-font-body);
}

.cb-discard-card h3 {
  margin: 0 0 6px;
  color: var(--play-text);
  font-size: var(--play-font-title);
}

.cb-discard-card p {
  margin: 0 0 16px;
  line-height: 1.5;
}

.cb-discard-actions {
  display: flex;
  justify-content: flex-end;
  gap: 8px;
}

.cb-discard-actions .play-ui-btn {
  padding: 0 14px;
}
</style>
