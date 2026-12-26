/**
 * Shared HTTPS/CSRF fetch helpers for Mizar Web Play (/play).
 *
 * Preserves dual-platform compatibility with Windows Foundation Sunshine
 * (__Host-sunshine_csrf* cookies or injected provider) while staying a no-op
 * on hosts without CSRF tokens (e.g. macOS Mizar).
 */

import { hostReasonText } from './host_errors.ts';

const CSRF_HEADER = 'X-CSRF-Token';
const CSRF_COOKIE_PREFIX = '__Host-sunshine_csrf_';
const CSRF_COOKIE_DEFAULT = '__Host-sunshine_csrf';

let csrfHeadersProvider = null;

export function setCsrfHeadersProvider(provider) {
  csrfHeadersProvider = typeof provider === 'function' ? provider : null;
}

function safeDecodeCookieValue(raw) {
  try {
    return decodeURIComponent(raw);
  } catch {
    return raw;
  }
}

function readFallbackCsrfHeaders() {
  const cookieHeader = globalThis.document?.cookie;
  if (!cookieHeader) return {};

  const locationPort = globalThis.window?.location?.port;
  const p = locationPort ? Number(locationPort) : NaN;
  const portPrevName = Number.isInteger(p) && p > 1 ? `${CSRF_COOKIE_PREFIX}${p - 1}` : '';
  const portCurrName = Number.isInteger(p) && p > 1 ? `${CSRF_COOKIE_PREFIX}${p}` : '';

  let portCurrVal = '';
  let defaultVal = '';
  let anyPrefixVal = '';

  for (const rawPair of String(cookieHeader).split(';')) {
    const idx = rawPair.indexOf('=');
    if (idx <= 0) continue;
    const key = rawPair.slice(0, idx).trim();
    if (key !== CSRF_COOKIE_DEFAULT && !key.startsWith(CSRF_COOKIE_PREFIX)) continue;
    const value = safeDecodeCookieValue(rawPair.slice(idx + 1).trim());
    if (!value) continue;

    if (portPrevName && key === portPrevName) {
      return { [CSRF_HEADER]: value };
    }
    if (portCurrName && key === portCurrName && !portCurrVal) {
      portCurrVal = value;
    } else if (key === CSRF_COOKIE_DEFAULT && !defaultVal) {
      defaultVal = value;
    } else if (!anyPrefixVal) {
      anyPrefixVal = value;
    }
  }

  const chosen = portCurrVal || defaultVal || anyPrefixVal;
  return chosen ? { [CSRF_HEADER]: chosen } : {};
}

export function getCsrfHeaders() {
  if (csrfHeadersProvider) {
    try {
      const provided = csrfHeadersProvider();
      if (provided && typeof provided === 'object') {
        return { ...provided };
      }
    } catch {
      // Fall back to cookie extraction
    }
  }
  return readFallbackCsrfHeaders();
}

/** A request that got no usable answer. */
export class RequestError extends Error {
  /**
   * @param {string} message For logs. The user gets `requestErrorText()`.
   * @param {{ status?: number, reason?: string, timedOut?: boolean, cause?: unknown }} [details]
   *   `status` is 0 when no answer arrived. `reason` is what the host itself said.
   */
  constructor(message, { status = 0, reason = '', timedOut = false, cause = undefined } = {}) {
    super(message, { cause });
    this.name = 'RequestError';
    this.status = status;
    this.reason = reason;
    this.timedOut = timedOut;
  }
}

/** Cancelling is the caller's own doing, so an AbortError stays as it is. */
export function noAnswer(err) {
  if (err?.name === 'AbortError') return err;
  return new RequestError(err?.message || 'No answer', { timedOut: err?.name === 'TimeoutError', cause: err });
}

/**
 * @param {string} url
 * @param {RequestInit} init
 */
export async function request(url, init) {
  try {
    return await fetch(url, init);
  } catch (err) {
    throw noAnswer(err);
  }
}

/** Returns the JSON object in the answer, or throws when the host refused or sent something else. */
export async function parseJsonResponse(res) {
  let data = null;
  try {
    data = await res.json();
  } catch (err) {
    if (!(err instanceof SyntaxError)) throw noAnswer(err);
  }
  if (res.ok && data && typeof data === 'object' && data.status !== false) return data;
  const reason = data?.error ? String(data.error) : '';
  throw new RequestError(
    reason || (res.ok ? `Invalid JSON response (HTTP ${res.status})` : `HTTP ${res.status}`),
    { status: res.status, reason }
  );
}

/**
 * What to tell the user. Browser messages such as "Failed to fetch" are English in every locale,
 * so they never appear. A reason given by the host is translated when it is a known one.
 *
 * @param {any} err
 * @param {(key: string, params?: Record<string, unknown>) => string} t
 * @param {string} fallbackKey
 */
export function requestErrorText(err, t, fallbackKey) {
  if (!(err instanceof RequestError)) return err?.message || t(fallbackKey);
  if (err.reason) return hostReasonText(err.reason, t);
  if (!err.status) return t(err.timedOut ? 'play.request_timed_out' : 'play.request_failed');
  return err.status >= 400 ? t('play.request_rejected', { status: err.status }) : t(fallbackKey);
}

/**
 * @param {string} url
 * @param {unknown} bodyObj
 * @param {{ headers?: Record<string, string>, keepalive?: boolean, signal?: AbortSignal }} [options]
 */
export function postJson(url, bodyObj, { headers = {}, keepalive = false, signal = undefined } = {}) {
  /** @type {RequestInit} */
  const init = {
    method: 'POST',
    credentials: 'same-origin',
    headers: {
      'Content-Type': 'application/json',
      ...getCsrfHeaders(),
      ...headers,
    },
    body: JSON.stringify(bodyObj),
  };
  if (keepalive) init.keepalive = true;
  if (signal !== undefined) init.signal = signal;
  return request(url, init);
}
