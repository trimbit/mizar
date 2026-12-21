import type { BrowserSession } from './api';

export function groupBrowsers(sessions: BrowserSession[]) {
  const groups = new Map<string, BrowserSession[]>();
  const activity = (s: BrowserSession) => s.lastActiveAt || s.createdAt;
  for (const grant of sessions.slice().sort((a, b) => activity(b) - activity(a))) {
    const id = grant.deviceId || grant.id;
    const existing = groups.get(id);
    if (existing) existing.push(grant);
    else groups.set(id, [grant]);
  }
  return Array.from(groups, ([id, grants]) => ({
    id, grants, latest: grants[0]!, current: grants.some(g => g.current),
  })).sort((a, b) => Number(b.current) - Number(a.current));
}

export function timeLeft(expiresAt: number, now: number) {
  const minutes = Math.ceil((expiresAt - now) / 60000);
  if (minutes <= 0) return { unit: 'expired', count: 0 };
  if (minutes < 60) return { unit: 'minutes', count: minutes };
  if (minutes < 1440) return { unit: 'hours', count: Math.floor(minutes / 60) };
  return { unit: 'days', count: Math.floor(minutes / 1440) };
}
