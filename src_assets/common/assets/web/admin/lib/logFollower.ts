import { ref } from 'vue';

type ScrollBox = Pick<HTMLElement, 'scrollTop' | 'scrollHeight' | 'clientHeight'>;

/** A little more than one log line. */
const LINE_PX = 20;

/** Sticks to the newest line until someone scrolls away from it, and again once they are back at the end. */
export function createLogFollower(options: { box: () => ScrollBox | null | undefined; onResume: () => void }) {
  const { box, onResume } = options;
  const following = ref(true);
  // Scroll events do not tell who scrolled. One at the position set from here was not the reader.
  let ownTop: number | undefined;

  function settle() {
    ownTop = box()?.scrollTop;
  }

  /** Call after the lines changed. */
  function refresh() {
    const el = box();
    if (el && following.value) el.scrollTop = el.scrollHeight;
    settle();
  }

  function set(value: boolean) {
    if (following.value === value) return;
    following.value = value;
    if (value) {
      refresh();
      onResume();
    }
  }

  function onScroll() {
    const el = box();
    if (!el || el.scrollTop === ownTop) return;
    ownTop = undefined;
    set(el.scrollHeight - el.scrollTop - el.clientHeight <= LINE_PX);
  }

  /** Shows another place in the log. The end may be in view there, but the reader did not ask to follow it. */
  function pauseAt(scroll: () => void) {
    following.value = false;
    scroll();
    settle();
  }

  return { following, set, refresh, onScroll, pauseAt };
}
