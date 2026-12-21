export function validatePin(raw: string): { valid: boolean; pin: string } {
  const trimmed = String(raw ?? '').trim();
  if (!/^\d{4}$/.test(trimmed)) {
    return { valid: false, pin: trimmed };
  }
  return { valid: true, pin: trimmed };
}

export function formatUptime(totalSeconds: number | null | undefined, locale = 'en'): string {
  if (totalSeconds === null || totalSeconds === undefined || !Number.isFinite(totalSeconds) || totalSeconds < 0) {
    return '—';
  }
  const s = Math.floor(totalSeconds);
  const days = Math.floor(s / 86400);
  const hours = Math.floor((s % 86400) / 3600);
  const mins = Math.floor((s % 3600) / 60);
  const secs = s % 60;
  const zh = String(locale).toLowerCase().startsWith('zh');
  if (days > 0) return zh ? `${days}天 ${hours}小时` : `${days}d ${hours}h`;
  if (hours > 0) return zh ? `${hours}小时 ${mins}分钟` : `${hours}h ${mins}m`;
  if (mins > 0) return zh ? `${mins}分钟 ${secs}秒` : `${mins}m ${secs}s`;
  return zh ? `${secs}秒` : `${secs}s`;
}

export type LogLevel = 'ERROR' | 'WARN' | 'INFO' | 'DEBUG';

export interface ParsedLogLine {
  index: number;
  raw: string;
  level: LogLevel;
  module: string;
  timestamp: string;
  session: string;
}

export function detectLogLevel(line: string): LogLevel {
  const upper = line.toUpperCase();
  if (upper.includes('ERROR:') || upper.includes('FATAL:') || upper.includes('[ERROR]') || upper.includes('[FATAL]')) {
    return 'ERROR';
  }
  if (upper.includes('WARNING:') || upper.includes('WARN:') || upper.includes('[WARN]') || upper.includes('[WARNING]')) {
    return 'WARN';
  }
  if (upper.includes('DEBUG:') || upper.includes('VERBOSE:') || upper.includes('[DEBUG]')) {
    return 'DEBUG';
  }
  return 'INFO';
}

export function parseLogPayload(payload: unknown): { lines: ParsedLogLine[]; logPath: string } {
  let rawLines: string[] = [];
  let logPath = '';

  if (typeof payload === 'string') {
    rawLines = payload.replace(/\r\n/g, '\n').split('\n');
    while (rawLines.length > 0 && rawLines[rawLines.length - 1] === '') rawLines.pop();
  } else if (payload && typeof payload === 'object') {
    const obj = payload as { lines?: unknown; logPath?: unknown };
    if (Array.isArray(obj.lines)) {
      rawLines = obj.lines.map((item) => String(item ?? ''));
    } else if (typeof obj.lines === 'string') {
      rawLines = obj.lines.replace(/\r\n/g, '\n').split('\n');
    }
    if (typeof obj.logPath === 'string') {
      logPath = obj.logPath;
    }
  }

  return {
    logPath,
    lines: rawLines.map((raw, index) => ({
      index,
      raw,
      level: detectLogLevel(raw),
      ...logFields(raw),
    })),
  };
}

// Logs use the host's local clock. Compare ISO wall times without applying
// the browser's time zone, which can be different on a remote client.
function logFields(line: string) {
  const timestamp = line.match(/^\[?(\d{4}-\d\d-\d\d)[ T](\d\d:\d\d:\d\d)/);
  const session = line.match(/\bsession[=: ]+([a-f0-9]{8}-[a-f0-9-]{27}|\d+)\b/i)
    ?? line.match(/\bWebRTC \[([a-z0-9_-]{4,80})\]/i);
  const tag = line.match(/(?:^|(?:Info|Warning|Error|Fatal|Debug|Verbose):\s*)\[([A-Za-z][\w.-]{1,32})\]/i);
  const module = tag?.[1] ?? line.match(/\b(WebRTC|RTSP|NVHTTP|Moonlight|VideoToolbox|encoder|display|audio|video|clipboard|input|network|stream|microphone|capture|mDNS)\b/i)?.[1];
  return {
    module: module?.toLowerCase() || '',
    timestamp: timestamp ? timestamp[1] + 'T' + timestamp[2] : '',
    session: session?.[1] || '',
  };
}

export function filterLogs(lines: ParsedLogLine[], level: 'ALL' | LogLevel, query: string,
  filters: { module?: string; session?: string; from?: string; until?: string } = {}): ParsedLogLine[] {
  const needle = query.trim().toLowerCase();
  return lines.filter((line) => {
    if (level !== 'ALL' && line.level !== level) return false;
    if (filters.module && line.module !== filters.module) return false;
    if (filters.session && line.session !== filters.session) return false;
    if (filters.from && (!line.timestamp || line.timestamp < filters.from)) return false;
    if (filters.until && (!line.timestamp || line.timestamp.slice(0, 16) > filters.until)) return false;
    return !needle || line.raw.toLowerCase().includes(needle);
  });
}

export function sortEndpoints<T extends { isPrimary?: boolean; kind?: string; address?: string }>(endpoints: T[]): T[] {
  const rank = (kind?: string): number => {
    const k = String(kind ?? '').toLowerCase();
    if (k === 'lan') return 1;
    if (k === 'tailscale' || k === 'mesh' || k === 'vpn') return 2;
    if (k === 'wan' || k === 'external') return 3;
    if (k === 'loopback' || k === 'localhost') return 4;
    return 5;
  };
  return [...endpoints].sort((a, b) => {
    if (Boolean(a.isPrimary) !== Boolean(b.isPrimary)) return a.isPrimary ? -1 : 1;
    const ra = rank(a.kind);
    const rb = rank(b.kind);
    if (ra !== rb) return ra - rb;
    return String(a.address ?? '').localeCompare(String(b.address ?? ''));
  });
}

export function buildMoonlightUrl(address: string): string {
  const host = String(address ?? '').trim().replace(/^https?:\/\//i, '').split('/')[0];
  if (!host) return '';
  return `moonlight://${host.replace(/:\d+$/, '')}`;
}
