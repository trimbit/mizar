import { ref } from 'vue';

export interface ToastInput {
  tone: 'ok' | 'danger' | 'info';
  message: string;
  action?: { label: string; run: () => void };
}

export interface ToastItem extends ToastInput {
  id: number;
}

const SHORT_MS = 3600;
/** Long enough to read the message, decide and reach the button. */
const WITH_ACTION_MS = 10_000;
/** After the pointer leaves, nothing disappears right under it. */
const MIN_AFTER_PAUSE_MS = 1500;

/** Errors stay until they are closed. Everything else leaves by itself, but not while someone is reading it. */
export function createToasts() {
  const toasts = ref<ToastItem[]>([]);
  const timers = new Map<number, { left: number; startedAt: number; handle?: ReturnType<typeof setTimeout> }>();
  let nextId = 1;
  let paused = false;

  function start(id: number) {
    const timer = timers.get(id);
    if (!timer || paused) return;
    timer.startedAt = Date.now();
    timer.handle = setTimeout(() => dismiss(id), timer.left);
  }

  function push(input: ToastInput) {
    // A failing action that is tried again must not fill the screen with the same error.
    const same = toasts.value.find((item) => item.tone === input.tone && item.message === input.message);
    if (same) dismiss(same.id);
    const id = nextId++;
    toasts.value = [...toasts.value, { ...input, id }];
    if (input.tone !== 'danger') {
      timers.set(id, { left: input.action ? WITH_ACTION_MS : SHORT_MS, startedAt: 0 });
      start(id);
    }
  }

  function dismiss(id: number) {
    clearTimeout(timers.get(id)?.handle);
    timers.delete(id);
    toasts.value = toasts.value.filter((item) => item.id !== id);
  }

  function runAction(id: number) {
    const action = toasts.value.find((item) => item.id === id)?.action;
    dismiss(id);
    action?.run();
  }

  function pause() {
    if (paused) return;
    paused = true;
    for (const timer of timers.values()) {
      clearTimeout(timer.handle);
      timer.left = Math.max(MIN_AFTER_PAUSE_MS, timer.left - (Date.now() - timer.startedAt));
    }
  }

  function resume() {
    if (!paused) return;
    paused = false;
    for (const id of timers.keys()) start(id);
  }

  return { toasts, push, dismiss, runAction, pause, resume };
}
