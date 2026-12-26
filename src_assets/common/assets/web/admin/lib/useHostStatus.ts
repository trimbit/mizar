import { onBeforeUnmount, ref, shallowRef, watch, type Ref } from 'vue';
import { api, ApiError, type ServerStatus } from './api';
import { appendSample, measureStatus, type Sample } from './metrics';

export function useHostStatus(enabled: Ref<boolean>, onExpired: () => void) {
  const status = shallowRef<ServerStatus>();
  const samples = shallowRef<Sample[]>([]);
  const stale = ref(false);
  const refreshing = ref(false);
  let timer: number | undefined;
  let inFlight: AbortController | undefined;

  function pause() {
    window.clearTimeout(timer);
    inFlight?.abort();
    inFlight = undefined;
    refreshing.value = false;
  }

  async function refresh() {
    if (!enabled.value || document.hidden) return;
    pause();
    const controller = new AbortController();
    inFlight = controller;
    refreshing.value = true;
    const timeout = window.setTimeout(() => controller.abort(), 8000);
    try {
      const next = await api.getStatus(controller.signal);
      if (inFlight !== controller) return;
      samples.value = appendSample(samples.value, measureStatus(next, stale.value ? undefined : status.value));
      status.value = next;
      stale.value = false;
    } catch (error) {
      if (inFlight !== controller) return;
      stale.value = true;
      if (error instanceof ApiError && (error.status === 401 || error.status === 403)) onExpired();
    } finally {
      window.clearTimeout(timeout);
      if (inFlight === controller) {
        refreshing.value = false;
        inFlight = undefined;
        timer = window.setTimeout(refresh, stale.value ? 6000 : status.value?.activeSessions.length ? 2000 : 4000);
      }
    }
  }

  function sync() {
    pause();
    if (!enabled.value) {
      status.value = undefined;
      stale.value = false;
      samples.value = [];
    } else if (!document.hidden) {
      void refresh();
    }
  }

  watch(enabled, sync, { immediate: true });
  document.addEventListener('visibilitychange', sync);
  onBeforeUnmount(() => {
    pause();
    document.removeEventListener('visibilitychange', sync);
  });
  return { status, samples, stale, refreshing, refresh };
}
