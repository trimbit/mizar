import type { HistoryEntry } from './api';

export const ADMIN_ROUTES = [
  'overview',
  'play',
  'devices',
  'apps',
  'settings',
  'network',
  'diagnostics',
  'logs',
  'setup',
  'login',
] as const;

export type AdminRouteName = (typeof ADMIN_ROUTES)[number];

/** Where to go inside a page: its tab, an element to show, or what to look for in its content. */
export interface PageTarget {
  tab?: string;
  focus?: string;
  query?: string;
  /** A past stream whose log is wanted */
  session?: HistoryEntry;
}
export interface RouteTarget extends PageTarget { route: AdminRouteName }

export const ROUTE_PATHS: Record<AdminRouteName, string> = {
  overview: '/',
  play: '/play',
  devices: '/devices',
  apps: '/apps',
  settings: '/settings',
  network: '/settings/network',
  diagnostics: '/diagnostics',
  logs: '/logs',
  setup: '/setup',
  login: '/login',
};

const PATH_ALIASES: Record<string, AdminRouteName> = {
  '/': 'overview',
  '/index.html': 'overview',
  '/overview': 'overview',
  '/play': 'play',
  '/devices': 'devices',
  '/pin': 'devices',
  '/clients': 'devices',
  '/apps': 'apps',
  '/featured': 'apps',
  '/settings': 'settings',
  '/settings/network': 'network',
  '/config': 'settings',
  '/password': 'settings',
  '/diagnostics': 'diagnostics',
  '/doctor': 'diagnostics',
  '/troubleshooting': 'diagnostics',
  '/logs': 'logs',
  '/setup': 'setup',
  '/welcome': 'setup',
  '/login': 'login',
};

export function normalizeAdminPath(rawPath: string): string {
  const withoutHash = String(rawPath || '/').split('#')[0];
  const withoutQuery = withoutHash.split('?')[0];
  let clean = withoutQuery.trim() || '/';
  if (!clean.startsWith('/')) clean = '/' + clean;
  if (clean.length > 1 && clean.endsWith('/')) {
    clean = clean.slice(0, -1);
  }
  return clean.toLowerCase();
}

export function matchRoute(rawPath: string): AdminRouteName {
  const clean = normalizeAdminPath(rawPath);
  if (Object.prototype.hasOwnProperty.call(PATH_ALIASES, clean)) {
    return PATH_ALIASES[clean];
  }
  return 'overview';
}

export function routeToPath(name: AdminRouteName): string {
  return ROUTE_PATHS[name] || '/';
}
