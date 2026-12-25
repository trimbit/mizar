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

<script>
import { shallowRef } from 'vue';

/** Only one dangerous action can be waiting for its confirmation at a time. */
const armedRow = shallowRef(/** @type {symbol | null} */ (null));
</script>

<script setup>
import { computed, nextTick, onBeforeUnmount, ref } from 'vue';
import PlayRow from './PlayRow.vue';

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

const ARM_TIMEOUT_MS = 8000;
/** The confirm button appears where the first one was, so ignore the tail of a double-click */
const DOUBLE_CLICK_GUARD_MS = 400;

const id = Symbol('danger-row');
const armed = computed(() => armedRow.value === id);
const cancelRef = ref(/** @type {HTMLButtonElement | null} */ (null));
const triggerRef = ref(/** @type {HTMLButtonElement | null} */ (null));
let armedAt = 0;
/** @type {ReturnType<typeof setTimeout> | undefined} */
let timer;

function release() {
  clearTimeout(timer);
  if (armed.value) armedRow.value = null;
}

async function onTrigger() {
  if (!props.confirm) {
    emit('confirm');
    return;
  }
  armedAt = Date.now();
  armedRow.value = id;
  clearTimeout(timer);
  timer = setTimeout(release, ARM_TIMEOUT_MS);
  await nextTick();
  // Keep the keyboard inside the panel, and make Enter cancel rather than confirm
  cancelRef.value?.focus({ preventScroll: true });
}

async function disarm() {
  if (!armed.value) return;
  release();
  await nextTick();
  triggerRef.value?.focus({ preventScroll: true });
}

/** @param {KeyboardEvent} event */
function onEscape(event) {
  if (!armed.value) return;
  event.stopPropagation();
  event.preventDefault();
  disarm();
}

function onConfirm() {
  if (Date.now() - armedAt < DOUBLE_CLICK_GUARD_MS) return;
  release();
  emit('confirm');
}

onBeforeUnmount(release);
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
