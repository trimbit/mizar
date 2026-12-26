let timer: number | undefined;

/** Scrolls to an element and marks it for a moment. Waits for it, because its page may still be loading. */
export function revealElement(id: string) {
  window.clearTimeout(timer);
  const until = Date.now() + 5000;
  const look = () => {
    const found = document.getElementById(id);
    const row = found?.closest<HTMLElement>('.mz-form-row, .mz-field') ?? found;
    if (!row?.offsetParent) {
      if (Date.now() < until) timer = window.setTimeout(look, 60);
      return;
    }
    row.scrollIntoView({ block: 'center' });
    // Tab continues from here, and a screen reader reads the row.
    row.tabIndex = -1;
    row.dataset.found = 'now';
    row.focus({ preventScroll: true });
    row.addEventListener('animationend', () => { row.dataset.found = ''; }, { once: true });
  };
  timer = window.setTimeout(look);
}
