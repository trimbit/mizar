import type { Component } from 'vue';
import {
  Activity, AppWindow, Cpu, FolderUp, Gamepad2, Gauge, Hash, History, House, KeyRound, LayoutGrid, Monitor,
  MonitorPlay, MonitorSmartphone, Network, PackageOpen, ScrollText, Settings, Settings2, Shield, ShieldCheck,
  Smartphone, Terminal, Volume2, Wrench,
} from 'lucide-vue-next';
import { PLAY_SECTIONS } from '../../play/play_sections.ts';
import type { AdminRouteName } from './router';

export type PageName = Exclude<AdminRouteName, 'setup' | 'login'>;
export interface PageSection {
  id: string;
  /** Text key */
  label: string;
  icon: Component;
  /** Only in Mizar.app, not in a browser */
  native?: boolean;
  /** Things on this tab that the search finds by name: element id and text key. Settings are found on their own. */
  items?: { focus: string; label: string; native?: boolean }[];
}

/** Every page and its tabs. The sidebar, the row of tabs and the search all read this list. */
export const PAGES: Record<PageName, { icon: Component; sections: readonly PageSection[] }> = {
  overview: { icon: House, sections: [
    { id: 'status', label: 'tabs.status', icon: Gauge, items: [
      { focus: 'host-address', label: 'live.access' },
      { focus: 'host-activity', label: 'live.host' },
    ] },
    { id: 'history', label: 'tabs.history', icon: History },
  ] },
  devices: { icon: Smartphone, sections: [
    { id: 'clients', label: 'tabs.clients', icon: MonitorSmartphone },
    { id: 'pair', label: 'tabs.pair', icon: Hash },
    { id: 'access', label: 'tabs.access', icon: KeyRound },
  ] },
  apps: { icon: AppWindow, sections: [
    { id: 'all', label: 'tabs.all', icon: LayoutGrid },
    { id: 'desktop', label: 'tabs.desktop', icon: Monitor },
    { id: 'programs', label: 'tabs.programs', icon: Terminal },
  ] },
  settings: { icon: Settings2, sections: [
    { id: 'general', label: 'settings.groups.general.title', icon: Settings, items: [
      { focus: 'login-item', label: 'settings.loginItemTitle', native: true },
    ] },
    { id: 'display', label: 'settings.groups.display.title', icon: Monitor },
    { id: 'encoding', label: 'settings.groups.encoding.title', icon: Cpu },
    { id: 'audio', label: 'settings.groups.audio.title', icon: Volume2 },
    { id: 'input', label: 'settings.groups.input.title', icon: Gamepad2 },
    { id: 'transfer', label: 'settings.groups.transfer.title', icon: FolderUp },
  ] },
  network: { icon: Network, sections: [
    { id: 'network', label: 'settings.groups.network.title', icon: Network },
    { id: 'security', label: 'settings.groups.security.title', icon: Shield, items: [
      { focus: 'admin-account', label: 'settings.securityTitle' },
    ] },
  ] },
  diagnostics: { icon: Activity, sections: [
    { id: 'doctor', label: 'tabs.doctor', icon: Activity },
    { id: 'network', label: 'tabs.network', icon: Network },
    { id: 'permissions', label: 'tabs.permissions', icon: ShieldCheck, native: true, items: [
      { focus: 'permission-screenRecording', label: 'diagnostics.permScreen' },
      { focus: 'permission-accessibility', label: 'diagnostics.permAccessibility' },
      { focus: 'permission-systemAudio', label: 'diagnostics.permSystemAudio' },
      { focus: 'permission-microphone', label: 'diagnostics.permMic' },
    ] },
    { id: 'export', label: 'tabs.export', icon: PackageOpen },
  ] },
  logs: { icon: ScrollText, sections: [
    { id: 'engine', label: 'tabs.engine', icon: ScrollText },
    { id: 'maintenance', label: 'tabs.maintenance', icon: Wrench, items: [
      { focus: 'reset-display', label: 'logs.resetDisplay' },
      { focus: 'restart-engine', label: 'logs.restartEngine' },
      { focus: 'quit-app', label: 'logs.quitApp', native: true },
    ] },
  ] },
  play: { icon: MonitorPlay, sections: PLAY_SECTIONS.map(({ id, tab, icon }) => ({ id, label: tab, icon })) },
};

/** The page and tab that hold the settings of a group. */
export function settingsPage(group: string): 'settings' | 'network' {
  return PAGES.network.sections.some((section) => section.id === group) ? 'network' : 'settings';
}
