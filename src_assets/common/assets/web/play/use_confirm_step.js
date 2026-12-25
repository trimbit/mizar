import { computed, nextTick, onBeforeUnmount, ref, shallowRef } from 'vue';
import { useEscapeKey } from './use_escape_stack.js';

const ARM_TIMEOUT_MS = 8000;
/** The confirm button appears where the first one was, so ignore the tail of a double-click */
const DOUBLE_CLICK_GUARD_MS = 400;

/** Only one dangerous action can be waiting for its confirmation at a time. */
const armedId = shallowRef(/** @type {symbol | null} */ (null));

/**
 * Two-step confirmation shared by every action that is hard to undo.
 * @param {() => void} run
 */
export function useConfirmStep(run) {
  const id = Symbol('confirm-step');
  const armed = computed(() => armedId.value === id);
  const cancelRef = ref(/** @type {HTMLButtonElement | null} */ (null));
  const triggerRef = ref(/** @type {HTMLButtonElement | null} */ (null));
  let armedAt = 0;
  /** @type {ReturnType<typeof setTimeout> | undefined} */
  let timer;

  function release() {
    clearTimeout(timer);
    if (armed.value) armedId.value = null;
  }

  async function arm() {
    armedAt = Date.now();
    armedId.value = id;
    clearTimeout(timer);
    timer = setTimeout(release, ARM_TIMEOUT_MS);
    await nextTick();
    // Keep the keyboard in place, and make Enter cancel rather than confirm
    cancelRef.value?.focus({ preventScroll: true });
  }

  async function disarm() {
    if (!armed.value) return;
    release();
    await nextTick();
    triggerRef.value?.focus({ preventScroll: true });
  }

  function confirm() {
    if (!armed.value || Date.now() - armedAt < DOUBLE_CLICK_GUARD_MS) return;
    release();
    run();
  }

  // Escape backs out of the confirmation before it closes the panel around it
  useEscapeKey(armed, () => {
    disarm();
  });
  onBeforeUnmount(release);

  return { armed, cancelRef, triggerRef, arm, disarm, confirm };
}
