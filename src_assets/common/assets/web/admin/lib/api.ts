export interface AuthStatus {
  authenticated: boolean;
  authMethod: 'none' | 'cookie' | 'local-token' | 'basic';
  sessionScope?: 'none' | 'admin' | 'play';
  canAdmin?: boolean;
  canStream?: boolean;
  credentialsConfigured: boolean;
  adminUsername?: string;
  remoteAccessAllowed: boolean;
  networkListening: boolean;
  remoteAccessEnabled: boolean;
  isLoopback: boolean;
}

export interface HistoryEntry {
  id: string;
  deviceId: string;
  name: string;
  transport: 'webrtc' | 'moonlight';
  startedAt: number;
  endedAt: number;
  durationMs: number;
  width: number;
  height: number;
  averageKbps: number | null;
  reason: 'ended' | 'administrator' | 'peer' | 'timeout' | 'transport' | 'protocol';
}
export interface SessionHistory {
  enabled: boolean;
  retentionDays: number;
  entries: HistoryEntry[];
}

export interface ActiveSession {
  address?: string;
  network?: BrowserSession['network'];
  deviceId?: string;
  id: string;
  type: string;
  clientName: string;
  appName?: string;
  width?: number;
  height?: number;
  fps?: number;
  startedAt?: number;
  elapsedMs?: number;
  targetKbps?: number;
  codec?: string;
  encoder?: string;
  videoFrames?: number;
  videoBytes?: number;
  timedFrames?: number;
  encodeUs?: number;
  rttMs?: number;
  lossPct?: number;
}

export interface HostEndpoint {
  name: string;
  kind: string;
  address: string;
  adminUrl: string;
  playUrl: string;
  isPrimary?: boolean;
}

export interface HostMetrics {
  sampledAtMs: number;
  cpuBusy?: number;
  cpuIdle?: number;
  gpuPercent?: number;
  usedBytes?: number;
  memoryBytes?: number;
  interfaces?: Record<string, { sent: number; received: number }>;
}

export interface ServerStatus {
  runningAppId?: string;
  runningAppName?: string;
  hostMetrics?: HostMetrics;
  product: string;
  version: string;
  hostName: string;
  platform: string;
  webPort: number;
  httpsPort?: number;
  rtspPort?: number;
  state: string;
  credentialsConfigured: boolean;
  adminUsername?: string;
  remoteAccessAllowed: boolean;
  networkListening: boolean;
  remoteAccessEnabled: boolean;
  uptimeSeconds: number;
  hostManaged: boolean;
  activeSessions: ActiveSession[];
  pairedClientCount: number;
  pairingPending?: boolean;
  pendingPairingName?: string;
  appCount: number;
  endpoints: HostEndpoint[];
}

export interface DoctorCheck {
  id: string;
  category: string;
  status: 'pass' | 'warn' | 'fail';
  title: string;
  detail: string;
  remediation?: string;
}

export interface DoctorReport {
  ok: boolean;
  generatedAt: string;
  checks: DoctorCheck[];
  network?: {
    bind: string;
    interfaces: HostEndpoint[];
    listeners: {
      service: string;
      transport: 'TCP' | 'UDP';
      port: number;
      addresses: string[];
      state: 'bound' | 'idle' | 'missing' | 'unknown';
    }[];
    ice: { stun: number; turn: number; authenticated: number; udpRange: string };
  };
}

export interface AppPrepCmd {
  do: string;
  undo: string;
  elevated?: boolean;
}

export interface StreamApp {
  name: string;
  output?: string;
  cmd?: string;
  'working-dir'?: string;
  'image-path'?: string;
  'exclude-global-prep-cmd'?: boolean;
  elevated?: boolean;
  'auto-detach'?: boolean;
  'wait-all'?: boolean;
  'exit-timeout'?: number;
  'prep-cmd'?: AppPrepCmd[];
  detached?: string[];
  index?: number;
}

/** An application found on the Mac */
export interface InstalledApp {
  name: string;
  path: string;
  system?: boolean;
}

// A per-origin display hint only. Authentication always uses the session cookie.
let memoryKey: string | undefined;
export function browserKey(): string {
  if (memoryKey) return memoryKey;
  const storageKey = 'mizar.browser.uuid';
  try {
    const value = globalThis.localStorage.getItem(storageKey);
    if (value && /^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$/i.test(value)) return memoryKey = value;
  } catch { /* Private browsing may block storage. */ }
  if (!globalThis.crypto?.randomUUID) return '';
  memoryKey = globalThis.crypto.randomUUID();
  try { globalThis.localStorage.setItem(storageKey, memoryKey); } catch { /* Keep the page-local key. */ }
  return memoryKey;
}

export interface BrowserSession {
  deviceId?: string;
  name?: string;
  alias?: string;
  browserVersion?: string;
  platform?: string;
  kind?: 'phone' | 'tablet' | 'computer' | '';
  address?: string;
  network?: 'loopback' | 'lan' | 'wan' | 'shared' | '';
  lastActiveAt?: number;
  id: string;
  browser: string;
  scope: 'play' | 'admin';
  current: boolean;
  createdAt: number;
}

export interface HostDisplayInfo {
  index: number;
  id: string;
  name: string;
  label: string;
  isPrimary: boolean;
  isVirtual: boolean;
}

export interface HostDisplaysSnapshot {
  status: boolean;
  displays: HostDisplayInfo[];
  activeDisplayIndex: number;
  activeDisplayId: string;
  hasVirtualDisplay: boolean;
  virtualDisplayId: string;
  activeSessions: number;
  existed?: boolean;
}

export interface DeviceProfile {
  width: number;
  height: number;
  fps: number;
  maxKbps: number;
  hostAudio?: boolean;
  keyboard: boolean;
  mouse: boolean;
  controller: boolean;
  clipboard: boolean;
  files: boolean;
}

export interface PairedClient {
  pairedAt?: number;
  profile?: DeviceProfile;
  uuid: string;
  name: string;
  scale?: number;
  isCustomScale?: boolean;
}

/** The host answered with an error status. `reason` is empty when it did not say why. */
export class ApiError extends Error {
  reason: string;
  status: number;
  /** Seconds to wait before trying again; 0 when the host did not say. */
  retryAfter: number;
  constructor(reason: string, status: number, retryAfter = 0) {
    super(reason || `HTTP ${status}`);
    this.name = 'ApiError';
    this.reason = reason;
    this.status = status;
    this.retryAfter = retryAfter;
  }
}

/** No complete answer arrived: the host is away, the connection broke, or the wait was cut short. */
export class NoResponseError extends Error {
  timedOut: boolean;
  constructor(cause: unknown) {
    super(cause instanceof Error ? cause.message : String(cause), { cause });
    this.name = 'NoResponseError';
    this.timedOut = cause instanceof Error && (cause.name === 'AbortError' || cause.name === 'TimeoutError');
  }
}

async function send(url: string, options: RequestInit): Promise<{ res: Response; text: string }> {
  try {
    const res = await fetch(url, { credentials: 'same-origin', ...options });
    return { res, text: await res.text() };
  } catch (err) {
    throw new NoResponseError(err);
  }
}

async function requestJson<T>(url: string, options: RequestInit = {}): Promise<{ data: T; headers: Headers }> {
  const headers = new Headers(options.headers || {});
  if (options.body && !headers.has('Content-Type')) {
    headers.set('Content-Type', 'application/json');
  }
  const { res, text } = await send(url, { ...options, headers });
  let parsed: unknown = null;
  if (text) {
    try {
      parsed = JSON.parse(text);
    } catch (_) {
      parsed = text;
    }
  }

  if (!res.ok) {
    const reason =
      parsed && typeof parsed === 'object' && 'error' in parsed && parsed.error
        ? String((parsed as { error: unknown }).error)
        : '';
    throw new ApiError(reason, res.status, Number(res.headers.get('Retry-After')) || 0);
  }

  return { data: parsed as T, headers: res.headers };
}

export const api = {
  async getAuthStatus(signal?: AbortSignal): Promise<AuthStatus> {
    const { data } = await requestJson<AuthStatus>('/api/auth/status', { headers: { 'X-Mizar-Browser-ID': browserKey() }, signal });
    return data;
  },
  async login(
    username: string,
    password: string,
    scope: 'admin' | 'play' = 'admin',
    deviceName = '',
  ): Promise<{ status: boolean; scope?: 'admin' | 'play' }> {
    const { data } = await requestJson<{ status: boolean; scope?: 'admin' | 'play' }>('/api/login', {
      method: 'POST',
      body: JSON.stringify({ username, password, scope, deviceName: deviceName.trim(), browserKey: browserKey() }),
    });
    return data;
  },
  async logout(signal?: AbortSignal): Promise<{ status: boolean }> {
    const { data } = await requestJson<{ status: boolean }>('/api/logout', { method: 'POST', signal });
    return data;
  },
  async revokeAllSessions(): Promise<{ status: boolean }> {
    const { data } = await requestJson<{ status: boolean }>('/api/auth/revoke-sessions', { method: 'POST' });
    return data;
  },
  async savePassword(payload: {
    currentUsername: string;
    currentPassword: string;
    newUsername: string;
    newPassword: string;
    confirmNewPassword: string;
  }): Promise<{ status: boolean; error?: string }> {
    const { data } = await requestJson<{ status: boolean; error?: string }>('/api/password', {
      method: 'POST',
      body: JSON.stringify(payload),
    });
    return data;
  },
  async getStatus(signal?: AbortSignal): Promise<ServerStatus> {
    const { data } = await requestJson<ServerStatus>('/api/status', { signal });
    return data;
  },
  async disconnectSession(id: string): Promise<void> {
    await requestJson('/api/sessions/disconnect', { method: 'POST', body: JSON.stringify({ id }) });
  },
  async disconnectAllSessions(): Promise<{ status: boolean; disconnected?: number }> {
    const { data } = await requestJson<{ status: boolean; disconnected?: number }>('/api/sessions/disconnect-all', {
      method: 'POST',
      body: JSON.stringify({}),
    });
    return data;
  },
  async getDoctor(signal?: AbortSignal): Promise<DoctorReport> {
    const { data } = await requestJson<DoctorReport>('/api/doctor', { signal });
    return data;
  },
  async getDiagnostics(): Promise<Record<string, unknown>> {
    const { data } = await requestJson<Record<string, unknown>>('/api/diagnostics');
    return data;
  },
  async history(): Promise<SessionHistory> {
    return (await requestJson<SessionHistory>('/api/history', { cache: 'no-store' })).data;
  },
  async configureHistory(enabled: boolean, retentionDays: number): Promise<SessionHistory> {
    return (await requestJson<SessionHistory>('/api/history', {
      method: 'POST', body: JSON.stringify({ enabled, retentionDays }),
    })).data;
  },
  /** The newest lines, or everything written in a period (Unix time in ms). */
  async getLogs(what: number | { from: number; until: number } = 300): Promise<{ lines: string[]; logPath: string; redacted?: boolean } | string> {
    const range = typeof what === 'number' ? `tail=${what}` : `from=${what.from}&until=${what.until}`;
    const { res, text } = await send(`/api/logs?format=json&${range}`, {});
    if (!res.ok) throw new ApiError('', res.status);
    const ct = res.headers.get('content-type') || '';
    if (ct.includes('application/json')) {
      try {
        return JSON.parse(text) as { lines: string[]; logPath: string };
      } catch (_) {
        return text;
      }
    }
    try {
      const maybe = JSON.parse(text);
      if (maybe && typeof maybe === 'object' && 'lines' in maybe) {
        return maybe as { lines: string[]; logPath: string };
      }
    } catch (_) {
      // Plain text log fallback.
    }
    return text;
  },
  async getConfig(): Promise<Record<string, unknown>> {
    const { data } = await requestJson<Record<string, unknown>>('/api/config');
    return data;
  },
  async saveConfig(payload: Record<string, unknown>): Promise<{ status: boolean; error?: string }> {
    const { data } = await requestJson<{ status: boolean; error?: string }>('/api/config', {
      method: 'POST',
      body: JSON.stringify(payload),
    });
    return data;
  },
  async getApps(): Promise<{ apps: StreamApp[]; appIds: string[]; etag: string | null }> {
    const { data, headers } = await requestJson<{ apps: StreamApp[]; appIds?: string[] }>('/api/apps');
    return {
      apps: Array.isArray(data?.apps) ? data.apps : [],
      appIds: Array.isArray(data?.appIds) ? data.appIds : [],
      etag: headers.get('ETag'),
    };
  },
  async getInstalledApps(): Promise<InstalledApp[]> {
    const { data } = await requestJson<{ apps?: InstalledApp[] }>('/api/apps/installed');
    return Array.isArray(data?.apps) ? data.apps : [];
  },
  installedAppIcon: (path: string) => `/api/apps/installed/icon?path=${encodeURIComponent(path)}`,
  async saveApp(app: StreamApp, etag: string | null): Promise<{ status: boolean; error?: string }> {
    const headers: Record<string, string> = {};
    if (etag) headers['If-Match'] = etag;
    const { data } = await requestJson<{ status: boolean; error?: string }>('/api/apps', {
      method: 'POST',
      headers,
      body: JSON.stringify(app),
    });
    return data;
  },
  async deleteApp(index: number, etag: string | null): Promise<{ status: boolean; error?: string }> {
    const headers: Record<string, string> = {};
    if (etag) headers['If-Match'] = etag;
    const { data } = await requestJson<{ status: boolean; error?: string }>(`/api/apps/${index}`, {
      method: 'DELETE',
      headers,
    });
    return data;
  },
  async reorderApps(order: number[], etag: string): Promise<void> {
    await requestJson('/api/apps/reorder', {
      method: 'POST', headers: { 'If-Match': etag }, body: JSON.stringify({ order }),
    });
  },
  async launchApp(index: number, id: string, restart: boolean, etag: string): Promise<void> {
    await requestJson('/api/apps/launch', {
      method: 'POST', headers: { 'If-Match': etag }, body: JSON.stringify({ index, id, restart }),
    });
  },
  async closeApp(id: string): Promise<{ status: boolean }> {
    const { data } = await requestJson<{ status: boolean }>('/api/apps/close', {
      method: 'POST',
      body: JSON.stringify({ id }),
    });
    return data;
  },
  async uploadCover(payload: { key: string; url?: string; data?: string }): Promise<{ path: string }> {
    const { data } = await requestJson<{ path: string }>('/api/covers/upload', {
      method: 'POST',
      body: JSON.stringify(payload),
    });
    return data;
  },
  async getClients() {
    const { data } = await requestJson<{ named_certs?: PairedClient[]; browserSessions?: BrowserSession[] }>('/api/clients/list');
    return { clients: data.named_certs ?? [], browsers: data.browserSessions ?? [] };
  },
  async renameBrowser(id: string, name: string): Promise<void> {
    await requestJson('/api/auth/rename-browser', { method: 'POST', body: JSON.stringify({ id, name }) });
  },
  async revokeOthers(): Promise<number> {
    const { data } = await requestJson<{ revoked: number }>('/api/auth/revoke-others', { method: 'POST', body: '{}' });
    return data.revoked;
  },
  async revokeBrowser(id: string): Promise<void> {
    await requestJson('/api/auth/revoke-session', { method: 'POST', body: JSON.stringify({ id }) });
  },
  async pairPin(pin: string, name: string): Promise<{ status: boolean; error?: string }> {
    const { data } = await requestJson<{ status: boolean; error?: string }>('/api/pin', {
      method: 'POST',
      body: JSON.stringify({ pin, name }),
    });
    return data;
  },
  async updateClient(uuid: string, name: string, profile: DeviceProfile): Promise<void> {
    await requestJson('/api/clients/update', { method: 'POST', body: JSON.stringify({ uuid, name, profile }) });
  },
  async setClientScale(uuid: string, scale: number): Promise<{ status: boolean; message?: string }> {
    const { data } = await requestJson<{ status: boolean; message?: string }>('/api/clients/scale', {
      method: 'POST',
      body: JSON.stringify({ uuid, scale }),
    });
    return data;
  },
  async unpairClient(uuid: string): Promise<{ status: boolean }> {
    const { data } = await requestJson<{ status: boolean }>('/api/clients/unpair', {
      method: 'POST',
      body: JSON.stringify({ uuid }),
    });
    return data;
  },
  async unpairAllClients(): Promise<{ status: boolean }> {
    const { data } = await requestJson<{ status: boolean }>('/api/clients/unpair-all', {
      method: 'POST',
      body: JSON.stringify({}),
    });
    return data;
  },
  async getDisplays(): Promise<HostDisplaysSnapshot> {
    const { data } = await requestJson<HostDisplaysSnapshot>('/api/displays');
    return data;
  },
  async destroyVirtualDisplay(): Promise<HostDisplaysSnapshot> {
    const { data } = await requestJson<HostDisplaysSnapshot>('/api/displays/virtual/destroy', {
      method: 'POST',
      body: JSON.stringify({}),
    });
    return data;
  },
  async resetDisplayPersistence(): Promise<{ status: boolean }> {
    const { data } = await requestJson<{ status: boolean }>('/api/reset-display-device-persistence', {
      method: 'POST',
      body: JSON.stringify({}),
    });
    return data;
  },
  async restart(): Promise<void> {
    await requestJson('/api/restart', { method: 'POST', body: JSON.stringify({}), signal: AbortSignal.timeout(8000) });
  },
  async shutdown(): Promise<void> {
    await requestJson('/api/shutdown', { method: 'POST', body: JSON.stringify({}), signal: AbortSignal.timeout(8000) });
  },
};
