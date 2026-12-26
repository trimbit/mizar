export interface HostState {
  phase?: string;
  running?: boolean;
  streaming?: boolean;
  webPort?: number;
  version?: string;
  message?: string;
  error?: string;
  [key: string]: unknown;
}

export interface PermissionItem {
  id?: string;
  kind?: string;
  name?: string;
  status?: 'granted' | 'denied' | 'unknown' | 'notDetermined' | 'prompt' | string;
  granted?: boolean;
  required?: boolean;
  detail?: string;
  [key: string]: unknown;
}

export interface NativeEndpoint {
  name?: string;
  kind?: string;
  address?: string;
  url?: string;
  adminUrl?: string;
  playUrl?: string;
  isPrimary?: boolean;
}

export interface PickDialogOptions {
  title?: string;
  defaultPath?: string;
  allowedTypes?: string[];
  allowedExtensions?: string[];
  multiple?: boolean;
}

export interface PickedApplication {
  name: string;
  /** The .app bundle */
  path: string;
  executablePath: string;
  iconPNG?: string;
}

export interface MizarNativeApi {
  isNative: boolean;
  platform?: string;
  shellVersion?: string;
  webPort?: number;
  getHostState?: () => Promise<HostState>;
  getPermissions?: () => Promise<PermissionItem[] | { permissions?: PermissionItem[]; [key: string]: unknown }>;
  requestPermission?: (kind: string) => Promise<unknown>;
  openPermissionSettings?: (kind: string) => Promise<unknown>;
  getLoginItem?: () => Promise<boolean | { enabled?: boolean; status?: string; [key: string]: unknown }>;
  setLoginItem?: (enabled: boolean) => Promise<boolean | { enabled?: boolean; status?: string; [key: string]: unknown }>;
  pickFile?: (options?: PickDialogOptions) => Promise<string | string[] | { path?: string; paths?: string[]; cancelled?: boolean; application?: Omit<PickedApplication, 'path'> } | null>;
  pickDirectory?: (options?: PickDialogOptions) => Promise<string | { path?: string; cancelled?: boolean } | null>;
  exportDiagnostics?: (payload: unknown) => Promise<{ saved?: boolean; path?: string; cancelled?: boolean } | boolean>;
  getNetworkEndpoints?: () => Promise<NativeEndpoint[] | { endpoints?: NativeEndpoint[] }>;
  copyText?: (text: string) => Promise<boolean | void>;
  openExternal?: (url: string) => Promise<boolean | void>;
  openPlay?: (url?: string) => Promise<boolean | void>;
  openQRCode?: (url?: string) => Promise<boolean | void>;
  restartEngine?: () => Promise<boolean | void>;
  quitApp?: () => Promise<boolean | void>;
  onHostEvent?: (callback: (event: { type?: string; payload?: unknown; [key: string]: unknown }) => void) => (() => void) | void;
}

export interface NormalizedPermissions {
  screenRecording: 'granted' | 'denied' | 'unknown';
  accessibility: 'granted' | 'denied' | 'unknown';
  systemAudio: 'granted' | 'denied' | 'unknown';
  microphone: 'granted' | 'denied' | 'unknown';
  raw: PermissionItem[];
}

export function getRawMizarGlobal(win: { __MIZAR__?: MizarNativeApi } | undefined = typeof window !== 'undefined' ? (window as unknown as { __MIZAR__?: MizarNativeApi }) : undefined): MizarNativeApi | null {
  const api = win?.__MIZAR__;
  if (!api || api.isNative !== true) {
    return null;
  }
  return api;
}

export function isNativeHost(win?: { __MIZAR__?: MizarNativeApi }): boolean {
  return getRawMizarGlobal(win) !== null;
}

function normalizePermissionStatus(val: unknown): 'granted' | 'denied' | 'unknown' {
  if (val === true) return 'granted';
  if (val === false) return 'denied';
  const s = String(val ?? '').trim().toLowerCase();
  if (['granted', 'authorized', 'allowed', 'ok', 'true'].includes(s)) return 'granted';
  if (['denied', 'restricted', 'notauthorized', 'missing', 'false'].includes(s)) return 'denied';
  return 'unknown';
}

export function normalizePermissionsPayload(payload: unknown): NormalizedPermissions {
  const result: NormalizedPermissions = {
    screenRecording: 'unknown',
    accessibility: 'unknown',
    systemAudio: 'unknown',
    microphone: 'unknown',
    raw: [],
  };

  if (!payload) return result;

  if (Array.isArray(payload)) {
    result.raw = payload as PermissionItem[];
    for (const item of payload as PermissionItem[]) {
      const key = String(item?.kind ?? item?.id ?? item?.name ?? '').toLowerCase().replace(/[^a-z]/g, '');
      const status = normalizePermissionStatus(item?.granted ?? item?.status);
      if (key.includes('screen')) result.screenRecording = status;
      else if (key.includes('access')) result.accessibility = status;
      else if (key.includes('audio')) result.systemAudio = status;
      else if (key.includes('mic')) result.microphone = status;
    }
    return result;
  }

  if (typeof payload === 'object') {
    const obj = payload as Record<string, unknown>;
    if (Array.isArray(obj.permissions)) {
      return normalizePermissionsPayload(obj.permissions);
    }
    for (const [k, v] of Object.entries(obj)) {
      const key = k.toLowerCase().replace(/[^a-z]/g, '');
      const value = v && typeof v === 'object' ? ((v as Record<string, unknown>).granted ?? (v as Record<string, unknown>).status) : v;
      const status = normalizePermissionStatus(value);
      if (key.includes('screen')) result.screenRecording = status;
      else if (key.includes('access')) result.accessibility = status;
      else if (key.includes('audio')) result.systemAudio = status;
      else if (key.includes('mic')) result.microphone = status;
    }
  }

  return result;
}

function unwrapPickedPath(res: unknown): string | null {
  if (!res) return null;
  if (typeof res === 'string') return res.trim() || null;
  if (Array.isArray(res)) {
    const first = res.find((item) => typeof item === 'string' && item.trim().length > 0);
    return first ? String(first).trim() : null;
  }
  if (typeof res === 'object') {
    const obj = res as { path?: unknown; paths?: unknown; cancelled?: boolean };
    if (obj.cancelled) return null;
    if (typeof obj.path === 'string' && obj.path.trim()) return obj.path.trim();
    if (Array.isArray(obj.paths) && typeof obj.paths[0] === 'string' && obj.paths[0].trim()) {
      return obj.paths[0].trim();
    }
  }
  return null;
}

export function createMizarBridge(win: { __MIZAR__?: MizarNativeApi } | undefined = typeof window !== 'undefined' ? (window as unknown as { __MIZAR__?: MizarNativeApi }) : undefined) {
  const native = getRawMizarGlobal(win);
  const listeners = new Set<(event: { type?: string; payload?: unknown; [key: string]: unknown }) => void>();
  let nativeUnsub: (() => void) | null = null;

  if (native?.onHostEvent) {
    const maybeUnsub = native.onHostEvent((event) => {
      for (const listener of listeners) {
        try {
          listener(event);
        } catch (_) {
          // Keep dispatching to remaining listeners.
        }
      }
    });
    if (typeof maybeUnsub === 'function') {
      nativeUnsub = maybeUnsub;
    }
  }

  return {
    get isNative(): boolean {
      return native !== null;
    },
    get platform(): string {
      return native?.platform || 'browser';
    },
    get shellVersion(): string {
      return native?.shellVersion || '';
    },
    get webPort(): number | null {
      return typeof native?.webPort === 'number' ? native.webPort : null;
    },
    async getHostState(): Promise<HostState | null> {
      if (!native?.getHostState) return null;
      return (await native.getHostState()) ?? null;
    },
    async getPermissions(): Promise<NormalizedPermissions | null> {
      if (!native?.getPermissions) return null;
      const raw = await native.getPermissions();
      return normalizePermissionsPayload(raw);
    },
    async requestPermission(kind: string): Promise<boolean> {
      if (!native?.requestPermission) return false;
      const res = await native.requestPermission(kind);
      return Boolean(res !== false);
    },
    async openPermissionSettings(kind: string): Promise<boolean> {
      if (!native?.openPermissionSettings) return false;
      const res = await native.openPermissionSettings(kind);
      return Boolean(res !== false);
    },
    async getLoginItem(): Promise<boolean | null> {
      if (!native?.getLoginItem) return null;
      const res = await native.getLoginItem();
      if (typeof res === 'boolean') return res;
      if (res && typeof res === 'object') {
        if (typeof res.enabled === 'boolean') return res.enabled;
        if (typeof res.status === 'string') return res.status.toLowerCase() === 'enabled';
      }
      return false;
    },
    async setLoginItem(enabled: boolean): Promise<boolean> {
      if (!native?.setLoginItem) return false;
      const res = await native.setLoginItem(enabled);
      if (typeof res === 'boolean') return res;
      if (res && typeof res === 'object' && typeof res.enabled === 'boolean') return res.enabled;
      return enabled;
    },
    async pickFile(options?: PickDialogOptions): Promise<string | null> {
      if (!native?.pickFile) return null;
      return unwrapPickedPath(await native.pickFile(options));
    },
    async pickApplication(title: string): Promise<PickedApplication | null> {
      const result = await native?.pickFile?.({
        title,
        allowedTypes: ['com.apple.application-bundle'],
        defaultPath: '/Applications',
      });
      if (!result || typeof result !== 'object' || Array.isArray(result) || result.cancelled) return null;
      if (!result.path) return null;
      if (!result.application?.executablePath) throw new Error(title);
      return { ...result.application, path: result.path };
    },
    async pickDirectory(options?: PickDialogOptions): Promise<string | null> {
      if (!native?.pickDirectory) return null;
      return unwrapPickedPath(await native.pickDirectory(options));
    },
    async exportDiagnostics(payload: unknown, fallbackFilename = 'mizar-diagnostics.json'): Promise<{ saved: boolean; via: 'native' | 'browser'; path?: string }> {
      if (native?.exportDiagnostics) {
        const res = await native.exportDiagnostics(payload);
        if (res === false) return { saved: false, via: 'native' };
        if (res && typeof res === 'object') {
          if (res.cancelled) return { saved: false, via: 'native' };
          return { saved: res.saved !== false, via: 'native', path: res.path };
        }
        return { saved: true, via: 'native' };
      }

      if (typeof document === 'undefined' || typeof Blob === 'undefined' || typeof URL === 'undefined') {
        return { saved: false, via: 'browser' };
      }
      const text = typeof payload === 'string' ? payload : JSON.stringify(payload, null, 2);
      const blob = new Blob([text], { type: typeof payload === 'string' ? 'text/plain;charset=utf-8' : 'application/json;charset=utf-8' });
      const href = URL.createObjectURL(blob);
      const a = document.createElement('a');
      a.href = href;
      a.download = fallbackFilename;
      document.body.appendChild(a);
      a.click();
      document.body.removeChild(a);
      setTimeout(() => URL.revokeObjectURL(href), 2000);
      return { saved: true, via: 'browser' };
    },
    async getNetworkEndpoints(): Promise<NativeEndpoint[]> {
      if (!native?.getNetworkEndpoints) return [];
      const res = await native.getNetworkEndpoints();
      if (Array.isArray(res)) return res;
      if (res && typeof res === 'object' && Array.isArray(res.endpoints)) return res.endpoints;
      return [];
    },
    async copyText(text: string): Promise<boolean> {
      if (native?.copyText) {
        try {
          const res = await native.copyText(text);
          if (res !== false) return true;
        } catch (_) {
          // Fallback to navigator.clipboard below.
        }
      }
      if (typeof navigator !== 'undefined' && navigator.clipboard?.writeText) {
        try {
          await navigator.clipboard.writeText(text);
          return true;
        } catch (_) {
          // Fallback to execCommand below.
        }
      }
      if (typeof document !== 'undefined') {
        try {
          const ta = document.createElement('textarea');
          ta.value = text;
          ta.style.position = 'fixed';
          ta.style.opacity = '0';
          document.body.appendChild(ta);
          ta.select();
          const ok = document.execCommand('copy');
          document.body.removeChild(ta);
          return ok;
        } catch (_) {
          return false;
        }
      }
      return false;
    },
    async openExternal(url: string): Promise<boolean> {
      if (!url) return false;
      if (native?.openExternal) {
        const res = await native.openExternal(url);
        return res !== false;
      }
      if (typeof window !== 'undefined') {
        window.open(url, '_blank', 'noopener,noreferrer');
        return true;
      }
      return false;
    },
    async openPlay(url = '/play'): Promise<boolean> {
      if (native?.openPlay) {
        const res = await native.openPlay(url);
        if (res !== false) return true;
      }
      if (typeof window !== 'undefined') {
        window.open(url, '_blank', 'noopener,noreferrer');
        return true;
      }
      return false;
    },
    async openQRCode(url?: string): Promise<boolean> {
      if (!native?.openQRCode) return false;
      const res = await native.openQRCode(url);
      return res !== false;
    },
    async restartEngine(): Promise<boolean> {
      if (!native?.restartEngine) return false;
      const res = await native.restartEngine();
      return res !== false;
    },
    async quitApp(): Promise<boolean> {
      if (!native?.quitApp) return false;
      const res = await native.quitApp();
      return res !== false;
    },
    onHostEvent(callback: (event: { type?: string; payload?: unknown; [key: string]: unknown }) => void): () => void {
      listeners.add(callback);
      return () => {
        listeners.delete(callback);
      };
    },
    dispose(): void {
      listeners.clear();
      if (nativeUnsub) {
        nativeUnsub();
        nativeUnsub = null;
      }
    },
  };
}

export const mizarBridge = createMizarBridge();
