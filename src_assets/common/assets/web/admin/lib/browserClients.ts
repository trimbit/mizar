import type { ActiveSession, BrowserSession, HistoryEntry, PairedClient } from './api';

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

export type ScaledClient = PairedClient & { scaleChoice: string; customScale: string };

export function clientKey(transport: string, id: string) {
  return transport + ':' + id;
}

export function clientRows<Paired extends PairedClient>(
  paired: Paired[], sessions: BrowserSession[], streams: ActiveSession[], history: Map<string, HistoryEntry>,
) {
  function activity(type: HistoryEntry['transport'], id: string, lastActive = 0) {
    const key = clientKey(type, id);
    const live = streams.filter(s => s.type === type && s.deviceId === id);
    const last = history.get(key);
    return {
      key, id, live, last,
      lastActive: Math.max(lastActive, last?.endedAt || 0, ...live.map(s => s.startedAt || 0)),
    };
  }

  const moonlight = paired.map(device => ({
    ...activity('moonlight', device.uuid),
    paired: device, web: undefined, name: device.name, current: false,
  }));
  const web = groupBrowsers(sessions).map(group => ({
    ...activity('webrtc', group.id, group.latest.lastActiveAt),
    paired: undefined, web: group, name: group.latest.alias || group.latest.name || group.latest.browser, current: group.current,
  }));
  return [...moonlight, ...web].sort((a, b) =>
    Number(!!b.live.length) - Number(!!a.live.length) ||
    Number(b.current) - Number(a.current) ||
    b.lastActive - a.lastActive ||
    a.name.localeCompare(b.name) || a.key.localeCompare(b.key));
}
