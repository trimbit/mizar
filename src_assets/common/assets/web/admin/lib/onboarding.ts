import type { AuthStatus } from './api';
import type { AdminRouteName } from './router';

export const REMOTE_SETUP_DEFERRED_KEY = 'mizar.admin.remoteSetupDeferred';

export type AdminGateView = 'setup' | 'remote-disabled' | 'login' | 'console';

export interface AdminGateResolution {
  view: AdminGateView;
  redirectRoute: AdminRouteName | null;
  remoteAccessReady: boolean;
  canConfigureLocal: boolean;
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
    };
  }

  const credentialsConfigured = Boolean(auth.credentialsConfigured);
  const remoteAccessReady = Boolean(credentialsConfigured && (auth.remoteAccessEnabled ?? credentialsConfigured));
  const canConfigureLocal = Boolean(auth.authenticated && auth.authMethod === 'local-token');

  if (!credentialsConfigured) {
    if (!canConfigureLocal) {
      return {
        view: 'remote-disabled',
        redirectRoute: currentRoute === 'setup' ? null : 'setup',
        remoteAccessReady: false,
        canConfigureLocal: false,
      };
    }

    if (!remoteSetupDeferred) {
      return {
        view: 'setup',
        redirectRoute: currentRoute === 'setup' ? null : 'setup',
        remoteAccessReady: false,
        canConfigureLocal: true,
      };
    }

    if (currentRoute === 'setup') {
      return {
        view: 'setup',
        redirectRoute: null,
        remoteAccessReady: false,
        canConfigureLocal: true,
      };
    }

    return {
      view: 'console',
      redirectRoute: currentRoute === 'login' ? 'overview' : null,
      remoteAccessReady: false,
      canConfigureLocal: true,
    };
  }

  if (!auth.authenticated) {
    return {
      view: 'login',
      redirectRoute: currentRoute === 'login' ? null : 'login',
      remoteAccessReady,
      canConfigureLocal: false,
    };
  }

  return {
    view: 'console',
    redirectRoute: currentRoute === 'login' || currentRoute === 'setup' ? 'overview' : null,
    remoteAccessReady,
    canConfigureLocal,
  };
}
