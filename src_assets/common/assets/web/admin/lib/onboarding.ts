import type { AuthStatus } from './api';
import type { AdminRouteName } from './router';

export const REMOTE_SETUP_DEFERRED_KEY = 'mizar.admin.remoteSetupDeferred';

export type AdminGateView = 'setup' | 'remote-disabled' | 'login' | 'console' | 'play';

export interface AdminGateResolution {
  view: AdminGateView;
  redirectRoute: AdminRouteName | null;
  remoteAccessReady: boolean;
  canConfigureLocal: boolean;
  playSessionOnly: boolean;
}

export interface LoginContext {
  scope: 'admin' | 'play';
  nextPath: string | null;
}

export function sanitizeNextPath(raw: string | null | undefined): string | null {
  const value = String(raw ?? '').trim();
  if (!value.startsWith('/') || value.startsWith('//') || value.includes('\r') || value.includes('\n')) {
    return null;
  }
  const pathOnly = value.split('?')[0];
  if (pathOnly === '/login' || pathOnly === '/login/' || pathOnly === '/welcome' || pathOnly === '/welcome/') {
    return null;
  }
  return value;
}

export function resolveLoginContext(search: string): LoginContext {
  const params = new URLSearchParams(search.startsWith('?') ? search.slice(1) : search);
  const nextPath = sanitizeNextPath(params.get('next'));
  const isPlay = Boolean(nextPath && (nextPath === '/play' || nextPath.startsWith('/play?')));
  return {
    scope: isPlay ? 'play' : 'admin',
    nextPath,
  };
}

export function readRemoteSetupDeferred(
  storage: Pick<Storage, 'getItem'> | null = typeof window !== 'undefined' ? window.localStorage : null,
): boolean {
  try {
    return storage?.getItem(REMOTE_SETUP_DEFERRED_KEY) === '1';
  } catch (_) {
    return false;
  }
}

export function setRemoteSetupDeferred(
  deferred: boolean,
  storage: Pick<Storage, 'setItem' | 'removeItem'> | null = typeof window !== 'undefined' ? window.localStorage : null,
): void {
  try {
    if (!storage) return;
    if (deferred) storage.setItem(REMOTE_SETUP_DEFERRED_KEY, '1');
    else storage.removeItem(REMOTE_SETUP_DEFERRED_KEY);
  } catch (_) {
    // Ignore storage quota or private-mode failures.
  }
}

export function resolveAdminGate(input: {
  auth: AuthStatus | null;
  isNative: boolean;
  currentRoute: AdminRouteName;
  remoteSetupDeferred: boolean;
}): AdminGateResolution {
  const { auth, isNative, currentRoute, remoteSetupDeferred } = input;
  if (!auth) {
    return {
      view: isNative ? 'console' : 'login',
      redirectRoute: isNative ? null : currentRoute === 'login' ? null : 'login',
      remoteAccessReady: false,
      canConfigureLocal: false,
      playSessionOnly: false,
    };
  }

  const credentialsConfigured = Boolean(auth.credentialsConfigured);
  const remoteAccessReady = credentialsConfigured && auth.remoteAccessEnabled === true;
  const canConfigureLocal = Boolean(auth.authenticated && auth.authMethod === 'local-token');
  const playSessionOnly = Boolean(
    auth.authenticated && (auth.canAdmin === false || auth.sessionScope === 'play'),
  );

  if (!credentialsConfigured) {
    if (!canConfigureLocal) {
      return {
        view: 'remote-disabled',
        redirectRoute: currentRoute === 'setup' ? null : 'setup',
        remoteAccessReady: false,
        canConfigureLocal: false,
        playSessionOnly: false,
      };
    }

    if (!remoteSetupDeferred) {
      return {
        view: 'setup',
        redirectRoute: currentRoute === 'setup' ? null : 'setup',
        remoteAccessReady: false,
        canConfigureLocal: true,
        playSessionOnly: false,
      };
    }

    if (currentRoute === 'setup') {
      return {
        view: 'setup',
        redirectRoute: null,
        remoteAccessReady: false,
        canConfigureLocal: true,
        playSessionOnly: false,
      };
    }

    return {
      view: 'console',
      redirectRoute: currentRoute === 'login' ? 'overview' : null,
      remoteAccessReady: false,
      canConfigureLocal: true,
      playSessionOnly: false,
    };
  }

  if (playSessionOnly) {
    if (currentRoute === 'play') {
      return {
        view: 'play',
        redirectRoute: null,
        remoteAccessReady,
        canConfigureLocal: false,
        playSessionOnly: true,
      };
    }
    return {
      view: 'login',
      redirectRoute: currentRoute === 'login' ? null : 'login',
      remoteAccessReady,
      canConfigureLocal: false,
      playSessionOnly: true,
    };
  }

  if (!auth.authenticated) {
    return {
      view: 'login',
      redirectRoute: currentRoute === 'login' ? null : 'login',
      remoteAccessReady,
      canConfigureLocal: false,
      playSessionOnly: false,
    };
  }

  return {
    view: 'console',
    redirectRoute: currentRoute === 'login' || currentRoute === 'setup' ? 'overview' : null,
    remoteAccessReady,
    canConfigureLocal,
    playSessionOnly: false,
  };
}
