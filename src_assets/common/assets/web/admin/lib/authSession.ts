import { ref, shallowRef } from 'vue';
import type { AuthStatus } from './api';

export type AuthPhase = 'loading' | 'unreachable' | 'settled';

const RETRY_DELAYS_MS = [1000, 2000, 4000, 8000, 15000];

/**
 * Owns the login state of the console. Only the very first check may replace the whole page. Later checks run in the
 * background, because the page on screen can hold unsaved edits.
 */
export function createAuthSession(options: {
  fetchStatus: (signal: AbortSignal) => Promise<AuthStatus>;
  timeoutMs?: number;
  retryDelaysMs?: number[];
}) {
  const { fetchStatus, timeoutMs = 8000, retryDelaysMs = RETRY_DELAYS_MS } = options;
  const auth = ref<AuthStatus | null>(null);
  const phase = ref<AuthPhase>('loading');
  const checking = ref(false);
  /** Why the last check failed, null after a success. */
  const error = shallowRef<unknown>(null);
  let latest = 0;
  let failures = 0;
  let retryTimer: ReturnType<typeof setTimeout> | undefined;

  /** Resolves to false when the host did not answer. What is on screen stays as it is. */
  async function refresh(): Promise<boolean> {
    clearTimeout(retryTimer);
    const run = ++latest;
    const controller = new AbortController();
    const timeout = setTimeout(() => controller.abort(), timeoutMs);
    checking.value = true;
    try {
      const next = await fetchStatus(controller.signal);
      if (run !== latest) return true;
      auth.value = next;
      phase.value = 'settled';
      failures = 0;
      error.value = null;
      return true;
    } catch (err) {
      if (run !== latest) return false;
      error.value = err;
      if (phase.value !== 'settled') {
        phase.value = 'unreachable';
        const delay = retryDelaysMs[Math.min(failures, retryDelaysMs.length - 1)];
        failures += 1;
        retryTimer = setTimeout(() => void refresh(), delay);
      }
      return false;
    } finally {
      clearTimeout(timeout);
      if (run === latest) checking.value = false;
    }
  }

  /** Forgets the login at once. A check that is still running must not bring it back. */
  function clear() {
    latest += 1;
    clearTimeout(retryTimer);
    checking.value = false;
    auth.value = null;
    phase.value = 'settled';
  }

  function dispose() {
    latest += 1;
    clearTimeout(retryTimer);
  }

  return { auth, phase, checking, error, refresh, clear, dispose };
}
