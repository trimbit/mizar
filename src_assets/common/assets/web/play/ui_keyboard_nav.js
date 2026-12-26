import { isEditableElement } from './play_clipboard.js';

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
 * While `isHeld()` is true (the file drawer is open, custom buttons are being edited) the
 * interface has the keyboard wherever the focus or the pointer goes.
 *
 * @param {{
 *   isUiElement: (el: EventTarget | null) => boolean,
 *   isHeld?: () => boolean,
 *   isStreaming?: () => boolean,
 * }} options
 */
export function createUiKeyboardNav({
  isUiElement,
  isHeld = () => false,
  isStreaming = () => true,
}) {
  let active = false;
  /** Keys pressed in the interface and not released yet. */
  const uiKeys = new Set();

  const owns = (/** @type {EventTarget | null} */ el) => isHeld() || (active && isUiElement(el));

  const onPointerDown = () => {
    active = false;
  };
  const onFocusIn = (/** @type {FocusEvent} */ e) => {
    if (active && !isUiElement(e.target)) active = false;
  };
  // The Enter or Escape that closes a drawer is still down when the host gets the keyboard back.
  // Its repeats and its key-up must not reach the host.
  const onKeyDown = (/** @type {KeyboardEvent} */ e) => {
    if (isEditableElement(e.target) || owns(e.target)) {
      uiKeys.add(e.code);
    } else if (!e.repeat) {
      uiKeys.delete(e.code);
    } else if (uiKeys.has(e.code) && isStreaming()) {
      e.preventDefault();
      e.stopImmediatePropagation();
    }
  };
  const onKeyUp = (/** @type {KeyboardEvent} */ e) => {
    if (!uiKeys.delete(e.code) || !isStreaming()) return;
    if (isEditableElement(e.target) || owns(e.target)) return;
    e.preventDefault();
    e.stopImmediatePropagation();
  };

  return {
    /** Call before anything else listens for keys on the window. */
    attach() {
      window.addEventListener('keydown', onKeyDown, { capture: true });
      window.addEventListener('keyup', onKeyUp, { capture: true });
      window.addEventListener('pointerdown', onPointerDown, { capture: true });
      window.addEventListener('focusin', onFocusIn);
    },
    detach() {
      active = false;
      uiKeys.clear();
      window.removeEventListener('keydown', onKeyDown, { capture: true });
      window.removeEventListener('keyup', onKeyUp, { capture: true });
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
    owns,
  };
}
