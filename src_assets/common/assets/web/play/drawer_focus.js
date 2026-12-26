/**
 * Remembers which control had the focus before a drawer opened, and gives it back afterwards.
 */
export function createDrawerFocusReturn() {
  /** @type {HTMLElement | null} */
  let opener = null;

  return {
    remember() {
      const el = /** @type {HTMLElement | null} */ (document.activeElement);
      opener = el && el !== document.body ? el : null;
    },
    /**
     * Leaves the focus alone when it has already moved on to something outside the drawer.
     *
     * @param {(el: Element | null) => boolean} isInDrawer
     */
    restore(isInDrawer) {
      const el = opener;
      opener = null;
      const current = document.activeElement;
      if (current && current !== document.body && !isInDrawer(current)) return;
      if (el?.isConnected) el.focus({ preventScroll: true });
    },
  };
}

/**
 * The row that Up or Down moves to, or null when the key should keep its normal behavior.
 * From outside the list, Down goes to the first row.
 *
 * @param {{ current: number, count: number, step: 1 | -1 }} options `current` is -1 outside the list.
 */
export function nextRowIndex({ current, count, step }) {
  if (count === 0) return null;
  if (current < 0) return step > 0 ? 0 : null;
  return Math.min(count - 1, Math.max(0, current + step));
}
