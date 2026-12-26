import { PLAY_SECTIONS } from '../../play/play_sections.ts';
import type { BrowserSession, PairedClient, StreamApp } from './api';
import { clientRows } from './browserClients.ts';
import { PAGES, settingsPage, type PageName } from './pages.ts';
import type { RouteTarget } from './router';

export type SearchGroup = 'pages' | 'settings' | 'play' | 'apps' | 'clients' | 'content';
export interface SearchEntry {
  id: string;
  group: SearchGroup;
  title: string;
  /** Where it is, e.g. "Settings › Encoding" */
  place: string;
  /** Name in the configuration file */
  key?: string;
  /** Its names and explanation in every language, in lower case */
  words: string;
  target: RouteTarget;
}
export interface SearchSources {
  fields: { key: string; group: string }[];
  apps: StreamApp[];
  appIds: string[];
  clients: PairedClient[];
  browsers: BrowserSession[];
}
/** Text for a key, in the current language unless another one is given. Empty when there is none. */
export type TextOf = (key: string, language?: 'zh' | 'en') => string;

const LANGUAGES = ['zh', 'en'] as const;
const both = (text: TextOf, ...keys: string[]) => keys.flatMap((key) => LANGUAGES.map((lang) => text(key, lang)));
const lower = (parts: (string | undefined)[]) => parts.filter(Boolean).join('\n').toLowerCase();

export function appElementId(index: number) { return 'app-' + index; }
export function clientElementId(key: string) { return 'client-' + key; }
export function settingElementId(key: string) { return 'setting-' + key; }

/** Settings of the web player. This part needs no data from the host, so it also works for a play-only login. */
export function playEntries(text: TextOf): SearchEntry[] {
  return PLAY_SECTIONS.flatMap((section) => Object.entries(section.settings).map(([id, label]) => ({
    id, group: 'play' as const,
    title: text(label),
    place: `${text('nav.play')} › ${text(section.tab)}`,
    words: lower(both(text, label)),
    target: { route: 'play' as const, tab: section.id, focus: id },
  })));
}

export function consoleEntries(sources: SearchSources, text: TextOf, isNative: boolean): SearchEntry[] {
  const entries: SearchEntry[] = [];
  for (const [route, page] of Object.entries(PAGES) as [PageName, (typeof PAGES)[PageName]][]) {
    const name = text('nav.' + route);
    entries.push({ id: route, group: 'pages', title: name, place: '', words: lower(both(text, 'nav.' + route)), target: { route } });
    for (const section of page.sections) {
      if (section.native && !isNative) continue;
      const place = `${name} › ${text(section.label)}`;
      entries.push({
        id: `${route}-${section.id}`, group: 'pages', title: text(section.label), place: name,
        words: lower(both(text, section.label)), target: { route, tab: section.id },
      });
      for (const item of section.items ?? []) {
        if (item.native && !isNative) continue;
        entries.push({
          id: item.focus, group: 'pages', title: text(item.label), place,
          words: lower(both(text, item.label)), target: { route, tab: section.id, focus: item.focus },
        });
      }
    }
  }
  for (const { key, group } of sources.fields) {
    const label = `settings.schema.${key}.label`;
    const groupTitle = `settings.groups.${group}.title`;
    const route = settingsPage(group);
    entries.push({
      id: 'config-' + key, group: 'settings', key,
      title: text(label) || key,
      place: `${text('nav.' + route)} › ${text(groupTitle) || group}`,
      words: lower([key, ...both(text, label, `settings.schema.${key}.desc`)]),
      target: { route, tab: group, focus: settingElementId(key) },
    });
  }
  entries.push(...playEntries(text));
  sources.apps.forEach((app, index) => entries.push({
    id: 'app-entry-' + (sources.appIds[index] || index), group: 'apps', title: app.name, place: text('nav.apps'),
    words: lower([app.name, app.cmd, app.output]), target: { route: 'apps', tab: 'all', focus: appElementId(index) },
  }));
  for (const row of clientRows(sources.clients, sources.browsers, [], new Map())) {
    const web = row.web?.latest;
    entries.push({
      id: 'client-entry-' + row.key, group: 'clients',
      title: row.name || text(web ? 'devices.browser' : 'devices.unnamed'),
      place: web ? [web.platform, web.browser].filter(Boolean).join(' · ') : 'Moonlight',
      words: lower([row.name, web?.name, web?.browser, web?.platform, web?.address, web ? 'web' : 'moonlight', row.id]),
      target: { route: 'devices', tab: 'clients', focus: clientElementId(row.key) },
    });
  }
  return entries;
}

/**
 * Entries that contain every word, those with a matching name first. Words may also name the place, as in
 * "encoding bitrate", but the place alone would list everything on that page.
 */
export function searchEntries(entries: SearchEntry[], query: string): SearchEntry[] {
  const words = query.toLowerCase().split(/\s+/).filter(Boolean);
  if (!words.length) return [];
  const whole = words.join(' ');
  const rank = (entry: SearchEntry) => {
    const title = entry.title.toLowerCase();
    return title.startsWith(whole) ? 0 : title.includes(whole) ? 1 : entry.key?.includes(whole) ? 2 : 3;
  };
  const matches = (entry: SearchEntry) => {
    const place = entry.place.toLowerCase();
    return words.some((word) => entry.words.includes(word))
      && words.every((word) => entry.words.includes(word) || place.includes(word));
  };
  return entries.filter(matches)
    .map((entry) => ({ entry, rank: rank(entry) }))
    .sort((a, b) => a.rank - b.rank)
    .map(({ entry }) => entry);
}
