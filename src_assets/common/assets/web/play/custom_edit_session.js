/**
 * @typedef {{ activeProfileId: string, [key: string]: any }} EditSnapshot
 */

/** Looking at another layout is not an edit. @param {EditSnapshot} snap */
function content(snap) {
  return JSON.stringify({ ...snap, activeProfileId: '' });
}

/**
 * One pass through the button editor: what the layout was when it opened, whether anything
 * changed since, and what to hand back when the edits are abandoned.
 *
 * @param {{ snapshot: () => EditSnapshot, restore: (snap: EditSnapshot) => void }} options
 */
export function createEditSession({ snapshot, restore }) {
  /** @type {EditSnapshot | null} */
  let baseline = null;

  const hasChanges = () => baseline !== null && content(snapshot()) !== content(baseline);

  return {
    begin() {
      baseline = snapshot();
    },
    end() {
      baseline = null;
    },
    hasChanges,
    /** Puts the layout back. Returns the abandoned edits, or null when there were none. */
    abandon() {
      const draft = hasChanges() ? snapshot() : null;
      if (baseline) restore(baseline);
      baseline = null;
      return draft;
    },
  };
}
