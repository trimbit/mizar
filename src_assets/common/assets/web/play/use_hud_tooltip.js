import { onBeforeUnmount, reactive } from 'vue';

const SHOW_DELAY_MS = 380;
/** Moving to a neighbour right after a tip was visible shows the next one at once. */
const WARM_WINDOW_MS = 300;

/**
 * One shared tooltip for everything inside the toolbar carrying `data-hud-tip`.
 * Mouse and keyboard only: on touch the More panel already spells every action out.
 *
 * @param {{ getRoot: () => HTMLElement | null, isBlocked: () => boolean }} options
 */
export function useHudTooltip({ getRoot, isBlocked }) {
  const tip = reactive({ visible: false, text: '', keys: '', x: 0 });
  /** @type {Element | null} */
  let current = null;
  let timer = null;
  let hiddenAt = -Infinity;

  function hide() {
    clearTimeout(timer);
    timer = null;
    current = null;
    if (tip.visible) hiddenAt = performance.now();
    tip.visible = false;
  }

  function show(el) {
    const root = getRoot();
    if (!root || !el.isConnected || isBlocked()) return;
    const rootRect = root.getBoundingClientRect();
    const rect = el.getBoundingClientRect();
    tip.text = el.getAttribute('data-hud-tip') || '';
    tip.keys = el.getAttribute('data-hud-tip-keys') || '';
    tip.x = rect.left + rect.width / 2 - rootRect.left;
    tip.visible = Boolean(tip.text);
  }

  function target(el, delayMs) {
    if (el === current) return;
    const warm = tip.visible || performance.now() - hiddenAt < WARM_WINDOW_MS;
    hide();
    if (!el) return;
    current = el;
    timer = setTimeout(() => show(el), warm ? 0 : delayMs);
  }

  const closest = (node) => (node instanceof Element ? node.closest('[data-hud-tip]') : null);

  onBeforeUnmount(hide);

  return {
    tip,
    hideTip: hide,
    tipListeners: {
      pointerover: (e) => {
        if (e.pointerType !== 'touch') target(closest(e.target), SHOW_DELAY_MS);
      },
      pointerleave: hide,
      pointerdown: hide,
      focusin: (e) => {
        if (e.target instanceof Element && e.target.matches(':focus-visible')) target(closest(e.target), 0);
      },
      focusout: hide,
    },
  };
}
