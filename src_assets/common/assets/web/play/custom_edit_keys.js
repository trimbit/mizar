const NUDGE = /** @type {Record<string, [number, number]>} */ ({
  ArrowLeft: [-1, 0],
  ArrowRight: [1, 0],
  ArrowUp: [0, -1],
  ArrowDown: [0, 1],
});

/**
 * The shortcuts of the button editor. Every other key returns null and keeps its normal
 * meaning, so Tab, Enter and Space work on the editor's own controls.
 *
 * @param {Pick<KeyboardEvent, 'code' | 'metaKey' | 'ctrlKey' | 'altKey' | 'shiftKey'>} e
 * @param {boolean} hasSelection
 * @returns {{ type: 'undo' | 'redo' | 'delete' } | { type: 'nudge', dx: number, dy: number } | null}
 */
export function resolveEditShortcut(e, hasSelection) {
  if ((e.metaKey || e.ctrlKey) && !e.altKey) {
    if (e.code === 'KeyZ') return { type: e.shiftKey ? 'redo' : 'undo' };
    if (e.code === 'KeyY') return { type: 'redo' };
  }
  if (!hasSelection) return null;
  if (e.code === 'Delete' || e.code === 'Backspace') return { type: 'delete' };
  const direction = NUDGE[e.code];
  if (!direction) return null;
  const step = e.shiftKey ? 2 : 0.5;
  return { type: 'nudge', dx: direction[0] * step, dy: direction[1] * step };
}
