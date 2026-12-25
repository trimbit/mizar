const FOCUSABLE =
  'button:not(:disabled), input:not(:disabled), select:not(:disabled), textarea:not(:disabled), a[href], [tabindex]:not([tabindex="-1"])';

/** @param {ParentNode | null | undefined} root */
export function focusFirstControl(root) {
  const el = /** @type {HTMLElement | null} */ (root?.querySelector(FOCUSABLE) || null);
  el?.focus({ preventScroll: true });
  return Boolean(el);
}

/**
 * While streaming, every key belongs to the host, even right after a click on the toolbar.
 * Opening the panel from the keyboard hands keys to the interface instead, until the pointer
 * is used, focus leaves the interface, or `leave()` is called.
 *
 * @param {{ isUiElement: (el: EventTarget | null) => boolean }} options
 */
export function createUiKeyboardNav({ isUiElement }) {
  let active = false;

  const onPointerDown = () => {
    active = false;
  };
  const onFocusIn = (/** @type {FocusEvent} */ e) => {
    if (active && !isUiElement(e.target)) active = false;
  };

  return {
    attach() {
      window.addEventListener('pointerdown', onPointerDown, { capture: true });
      window.addEventListener('focusin', onFocusIn);
    },
    detach() {
      active = false;
      window.removeEventListener('pointerdown', onPointerDown, { capture: true });
      window.removeEventListener('focusin', onFocusIn);
    },
    enter() {
      active = true;
    },
    leave() {
      active = false;
    },
    /** Whether a key event on this element should stay in the interface. */
    owns: (/** @type {EventTarget | null} */ el) => active && isUiElement(el),
  };
}
