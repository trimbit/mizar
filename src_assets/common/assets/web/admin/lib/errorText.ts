import { ApiError, NoResponseError } from './api.ts';
import { hostReasonText } from './hostErrors.ts';

type Translate = (key: string, params?: Record<string, unknown>) => string;

/**
 * What to tell the user about a failed request. Browser messages such as "Failed to fetch" are English in every
 * locale, so they never appear. A reason given by the host is translated when it is a known one.
 */
export function errorText(err: unknown, t: Translate, fallback = 'common.unknownError'): string {
  if (err instanceof NoResponseError) return t(err.timedOut ? 'common.requestTimedOut' : 'common.requestFailed');
  if (err instanceof ApiError) return hostReasonText(err.reason, t) || t('common.requestRejected', { status: err.status });
  return (err instanceof Error && err.message) || t(fallback);
}

/** Warns when the host did not confirm the sign-out. 401 means that the login was already gone. */
export function signOutWarning(err: unknown, t: Translate): string {
  if (!err) return '';
  const page = t('nav.devices');
  if (!(err instanceof ApiError)) return t('auth.signOutNoAnswer', { page });
  return err.status === 401 ? '' : t('auth.signOutRejected', { page, status: err.status });
}
