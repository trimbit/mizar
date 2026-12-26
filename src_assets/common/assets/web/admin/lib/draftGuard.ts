import { ref } from 'vue';

/** Closes an editor right away when nothing changed, and asks first when closing would lose something. */
export function createDraftGuard(options: { read: () => unknown; close: () => void; locked?: () => boolean }) {
  const { read, close, locked = () => false } = options;
  const asking = ref(false);
  let saved = '';
  const snapshot = () => JSON.stringify(read());

  /** Call after the editor was filled. What it holds now counts as unchanged. */
  function begin() {
    saved = snapshot();
    asking.value = false;
  }

  function requestClose() {
    if (locked()) return;
    if (snapshot() === saved) close();
    else asking.value = true;
  }

  function keep() {
    asking.value = false;
  }

  function discard() {
    asking.value = false;
    close();
  }

  return { asking, begin, requestClose, keep, discard };
}
