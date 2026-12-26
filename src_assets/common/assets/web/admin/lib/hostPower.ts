import { api, ApiError } from './api.ts';
import { hostReasonText } from './hostErrors.ts';
import { mizarBridge } from './mizarBridge.ts';
import type { ToastInput } from './toasts.ts';

const REQUESTS = {
  restart: async () => {
    if (mizarBridge.isNative && (await mizarBridge.restartEngine())) return;
    await api.restart();
  },
  quit: async () => {
    if (mizarBridge.isNative && (await mizarBridge.quitApp())) return;
    await api.shutdown();
  },
};

export interface HostPowerOptions {
  t: (key: string, params?: Record<string, unknown>) => string;
  toast: (toast: ToastInput) => void;
  /** Message keys. `failed` gets the reason as `{reason}`. */
  done: string;
  failed: string;
}

/**
 * Restarts or quits, then reports what happened. The host answers before it goes down,
 * so without an answer nothing is announced as done.
 */
export async function runHostPower(action: keyof typeof REQUESTS, options: HostPowerOptions): Promise<boolean> {
  const { t, toast, done, failed } = options;
  try {
    await REQUESTS[action]();
    toast({ tone: 'info', message: t(done) });
    return true;
  } catch (err) {
    const reason = err instanceof ApiError ? hostReasonText(err.reason, t) || `HTTP ${err.status}` : t('common.noAnswer');
    toast({
      tone: 'danger',
      message: t(failed, { reason }),
      action: { label: t('common.retry'), run: () => void runHostPower(action, options) },
    });
    return false;
  }
}
