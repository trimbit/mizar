import { ApiError, NoResponseError } from './api.ts';

type Translate = (key: string, params?: Record<string, unknown>) => string;

/**
 * What to tell the user about a failed request. Browser messages such as "Failed to fetch" are English in every
 * locale, so they never appear. A reason given by the host does.
 */
export function errorText(err: unknown, t: Translate, fallback = 'common.unknownError'): string {
  if (err instanceof NoResponseError) return t(err.timedOut ? 'common.requestTimedOut' : 'common.requestFailed');
  if (err instanceof ApiError) return err.reason || t('common.requestRejected', { status: err.status });
  return (err instanceof Error && err.message) || t(fallback);
}
