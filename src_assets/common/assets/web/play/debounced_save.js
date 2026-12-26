/**
 * Writes once after changes settle. `flush()` writes a waiting change now and does nothing otherwise.
 *
 * @param {() => void} save
 * @param {number} [delayMs]
 */
export function createDebouncedSave(save, delayMs = 300) {
  /** @type {ReturnType<typeof setTimeout> | null} */
  let timer = null;

  function flush() {
    if (timer === null) return;
    clearTimeout(timer);
    timer = null;
    save();
  }

  function schedule() {
    if (timer !== null) clearTimeout(timer);
    timer = setTimeout(flush, delayMs);
  }

  return { schedule, flush };
}
