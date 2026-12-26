<script setup lang="ts">
import { computed, onBeforeUnmount, ref, watch } from 'vue';
import { useI18n } from 'vue-i18n';
import {
  Activity, AppWindow, Check, ChevronRight, Ellipsis, House, Lock, LogOut, Menu, MonitorPlay,
  MonitorSmartphone, Moon, Network, PanelLeft, RefreshCw, ScrollText, Settings2, Smartphone, Sun, X,
} from 'lucide-vue-next';
import MizarLogo from './MizarLogo.vue';
import type { AdminRouteName } from '../lib/router';
import type { ServerStatus } from '../lib/api';
import { currentTheme, selectTheme } from '../../theme';

const toolbox = import.meta.env.DEV && import.meta.env.VITE_MIZAR_TOOLBOX === '1'
  ? { href: '/toolbox', zh: '开发工具箱', en: 'Dev toolbox' } : null;
const props = defineProps<{
  route: AdminRouteName;
  locale: 'zh' | 'en';
  isNative: boolean;
  canSignOut: boolean;
  status?: ServerStatus;
  stale: boolean;
  playOnly?: boolean;
  immersive?: boolean;
}>();
const emit = defineEmits<{
  (e: 'navigate', route: AdminRouteName): void;
  (e: 'toggle-locale', locale: 'zh' | 'en'): void;
  (e: 'sign-out' | 'refresh'): void;
}>();
const { t } = useI18n();
const mobileOpen = ref(false);
const appearance = ref<HTMLElement>();
const collapsed = ref(false);
const storageKey = 'mizar_sidebar_collapsed';
try { collapsed.value = localStorage.getItem(storageKey) === '1'; } catch { /* Private browsing. */ }
function toggleSidebar() {
  collapsed.value = !collapsed.value;
  try { localStorage.setItem(storageKey, collapsed.value ? '1' : '0'); } catch { /* Session only. */ }
}
const groups = [
  { label: 'groupHost', links: [
    { name: 'overview', icon: House },
    { name: 'devices', icon: Smartphone },
    { name: 'apps', icon: AppWindow },
  ] },
  { label: 'configuration', links: [
    { name: 'settings', icon: Settings2 },
    { name: 'network', icon: Network },
  ] },
  { label: 'system', links: [
    { name: 'diagnostics', icon: Activity },
    { name: 'logs', icon: ScrollText },
  ] },
] as const;
const themes = [
  { name: 'auto', icon: MonitorSmartphone, label: 'themeAuto' },
  { name: 'light', icon: Sun, label: 'themeLight' },
  { name: 'dark', icon: Moon, label: 'themeDark' },
] as const;
const sessions = computed(() => props.status?.activeSessions.length ?? 0);
const hostLabel = computed(() => {
  if (props.stale) return t('nav.offline');
  if (!props.status) return t('common.loading');
  return sessions.value ? t('nav.inUse', { count: sessions.value }) : t('status.online');
});
function go(name: AdminRouteName) {
  mobileOpen.value = false;
  appearance.value?.hidePopover();
  emit('navigate', name);
}
const mobile = window.matchMedia('(max-width: 860px)');
function closeDrawer() { mobileOpen.value = false; }
mobile.addEventListener('change', closeDrawer);
onBeforeUnmount(() => mobile.removeEventListener('change', closeDrawer));
watch(() => props.route, closeDrawer);
</script>

<template>
  <div class="mz-shell" :class="{ 'mz-shell-immersive': immersive, compact: collapsed }" @keydown.esc="closeDrawer">
    <div v-if="mobileOpen && !playOnly && !immersive" class="mz-mobile-scrim" @click="closeDrawer" />
    <aside v-if="!playOnly && !immersive" class="mz-sidebar" :class="{ open: mobileOpen }">
      <div class="mz-brand">
        <MizarLogo :size="30" />
        <div class="nav-text">
          <div class="mz-brand-name">Mizar</div>
          <div class="mz-brand-sub">{{ t('brand.subtitle') }}</div>
        </div>
        <button v-if="mobileOpen" class="mz-btn mz-btn-icon mz-btn-ghost" :aria-label="t('common.close')" @click="closeDrawer"><X :size="16" /></button>
      </div>
      <nav class="mz-nav" :aria-label="t('nav.menu')">
        <div v-for="group in groups" :key="group.label" class="nav-group">
          <div class="mz-nav-group-label nav-text">{{ t('nav.' + group.label) }}</div>
          <button
            v-for="link in group.links" :key="link.name" class="mz-nav-item" :class="{ active: route === link.name }"
            :title="t('nav.' + link.name)" :aria-label="t('nav.' + link.name)"
            :aria-current="route === link.name ? 'page' : undefined" @click="go(link.name)"
          >
            <component :is="link.icon" :size="17" />
            <span class="nav-text">{{ t('nav.' + link.name) }}</span>
            <span v-if="link.name === 'overview' && sessions && !stale" class="nav-text count tabular">{{ sessions }}</span>
          </button>
        </div>
        <a v-if="toolbox && !playOnly" :href="toolbox.href" target="_blank" rel="noopener" class="mz-nav-item" :title="toolbox[locale]">
          <Activity :size="17" /><span class="nav-text">{{ toolbox[locale] }}</span>
        </a>
      </nav>
      <div class="mz-sidebar-foot">
        <button class="mz-nav-item" :class="{ active: route === 'play' }" :title="t('nav.play')" :aria-label="t('nav.play')" @click="go('play')">
          <MonitorPlay :size="17" /><span class="nav-text">{{ t('nav.play') }}</span><ChevronRight class="nav-text" :size="14" />
        </button>
        <div class="mz-host-badge" :title="hostLabel">
          <span class="mz-dot" :class="stale ? 'danger' : status ? 'ok' : 'warn'" />
          <div class="nav-text">
            <strong>{{ hostLabel }}</strong>
            <div class="mz-brand-sub">{{ isNative ? t('common.nativeApp') : t('common.webBrowser') }}<span v-if="status"> · v{{ status.version }}</span></div>
          </div>
        </div>
      </div>
    </aside>
    <div class="mz-main" :inert="mobileOpen && !playOnly && !immersive">
      <header v-if="!immersive" class="mz-topbar">
        <div class="mz-topbar-left">
          <MizarLogo v-if="playOnly" :size="25" />
          <template v-else>
            <button class="mz-btn mz-btn-ghost mz-btn-icon mz-menu-btn" :aria-label="t('nav.menu')" @click="mobileOpen = true"><Menu :size="18" /></button>
            <button class="mz-btn mz-btn-ghost mz-btn-icon desktop-toggle" :title="t(collapsed ? 'nav.expand' : 'nav.collapse')" :aria-expanded="!collapsed" @click="toggleSidebar">
              <PanelLeft :size="17" />
            </button>
          </template>
          <h1 class="mz-page-title">{{ t('nav.' + route) }}</h1>
        </div>
        <div class="mz-topbar-right">
          <button v-if="playOnly" class="mz-btn mz-btn-sm" @click="go('login')"><Lock :size="13" />{{ t('auth.adminSignIn') }}</button>
          <button class="mz-btn mz-btn-icon mz-btn-ghost" popovertarget="appearance" :title="t('nav.preferences')" :aria-label="t('nav.preferences')"><Ellipsis :size="19" /></button>
          <div id="appearance" ref="appearance" popover class="mz-popover appearance">
            <strong>{{ t('nav.language') }}</strong>
            <div class="mz-seg">
              <button v-for="lang in (['zh','en'] as const)" :key="lang" class="mz-seg-btn" :class="{ active: locale === lang }" :aria-pressed="locale === lang" @click="emit('toggle-locale', lang)">
                {{ lang === 'zh' ? '简体中文' : 'English' }}
              </button>
            </div>
            <strong>{{ t('nav.appearance') }}</strong>
            <button v-for="theme in themes" :key="theme.name" class="mz-nav-item" :aria-pressed="currentTheme === theme.name" @click="selectTheme(theme.name)">
              <component :is="theme.icon" :size="16" /> {{ t('common.' + theme.label) }}
              <Check v-if="currentTheme === theme.name" :size="15" style="margin-left: auto" />
            </button>
            <template v-if="canSignOut">
              <div class="mz-nav-divider" />
              <button class="mz-nav-item" @click="emit('sign-out')"><LogOut :size="15" />{{ t('common.signOut') }}</button>
            </template>
          </div>
        </div>
      </header>
      <main class="mz-content" :class="{ 'mz-content-immersive': immersive }">
        <div v-if="stale && !immersive" role="status" class="mz-status-banner">
          {{ t('nav.stale') }} <button class="mz-btn mz-btn-sm" @click="emit('refresh')"><RefreshCw :size="13" />{{ t('common.retry') }}</button>
        </div>
        <div v-if="status?.pairingPending && !stale && !immersive && route !== 'devices'" role="status" class="mz-status-banner">
          {{ t('devices.pending') }}<button class="mz-btn mz-btn-sm mz-btn-primary" @click="go('devices')">{{ t('live.pair') }}</button>
        </div>
        <slot />
      </main>
    </div>
  </div>
</template>

<style scoped>
.nav-group + .nav-group { margin-top: 16px; }
.mz-nav-item svg { flex: none; }
.mz-nav-item .nav-text:first-of-type { flex: 1; }
.count { border-radius: 6px; padding: 1px 6px; font-size: var(--mz-font-note); background: var(--mz-accent-soft); color: var(--mz-accent); }
.appearance { inset: 44px 16px auto auto; width: 220px; }
.appearance strong { display: block; font-size: var(--mz-font-note); color: var(--mz-text-secondary); padding: 6px 8px; }
.appearance .mz-seg { display: flex; margin: 2px 6px 10px; }
.appearance .mz-seg-btn { flex: 1; }
.mz-brand .nav-text { flex: 1; }
.mz-sidebar { overflow-y: auto; }
.mz-nav { padding-bottom: 20px; }
.mz-host-badge { background: none; border: 0; }
@media (min-width: 861px) {
  .compact .mz-sidebar { width: 62px; padding-inline: 9px; }
  .compact .nav-text { display: none; }
  .compact .mz-sidebar :is(.mz-brand, .mz-nav-item, .mz-host-badge) { justify-content: center; padding-inline: 0; }
  .compact .nav-group + .nav-group { border-top: 1px solid var(--mz-border); padding-top: 12px; margin-top: 12px; }
  .mz-menu-btn.mz-btn { display: none; }
}
@media (max-width: 860px) {
  .mz-sidebar { width: 220px; visibility: hidden; }
  .mz-sidebar.open { visibility: visible; }
  .desktop-toggle { display: none; }
}
</style>
