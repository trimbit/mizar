<script setup lang="ts">
import { computed, ref } from 'vue';
import { useI18n } from 'vue-i18n';
import {
  Activity,
  Home,
  Layers,
  Lock,
  LogOut,
  Menu,
  MonitorPlay,
  MonitorSmartphone,
  Moon,
  ScrollText,
  Settings,
  Smartphone,
  Sun,
  X,
} from 'lucide-vue-next';
import MizarLogo from './MizarLogo.vue';
import type { AdminRouteName } from '../lib/router';
import { currentTheme, selectTheme } from '../../theme';

const props = defineProps<{
  route: AdminRouteName;
  locale: 'zh' | 'en';
  isNative: boolean;
  canSignOut: boolean;
  engineState: string;
  activeSessionCount: number;
  version: string;
  playOnly?: boolean;
  immersive?: boolean;
}>();

const emit = defineEmits<{
  (e: 'navigate', route: AdminRouteName): void;
  (e: 'toggle-locale', locale: 'zh' | 'en'): void;
  (e: 'sign-out'): void;
}>();

const { t } = useI18n();
const mobileOpen = ref(false);

const clientNavItems: Array<{ name: AdminRouteName; labelKey: string; icon: unknown }> = [
  { name: 'play', labelKey: 'nav.play', icon: MonitorPlay },
];

const hostNavItems: Array<{ name: AdminRouteName; labelKey: string; icon: unknown }> = [
  { name: 'overview', labelKey: 'nav.overview', icon: Home },
  { name: 'devices', labelKey: 'nav.devices', icon: Smartphone },
  { name: 'apps', labelKey: 'nav.apps', icon: Layers },
  { name: 'settings', labelKey: 'nav.settings', icon: Settings },
  { name: 'diagnostics', labelKey: 'nav.diagnostics', icon: Activity },
  { name: 'logs', labelKey: 'nav.logs', icon: ScrollText },
];

const navItems = [...clientNavItems, ...hostNavItems];

const currentTitle = computed(() => {
  const found = navItems.find((item) => item.name === props.route);
  return found ? t(found.labelKey) : t('brand.name');
});

const dotTone = computed(() => {
  const s = props.engineState.toLowerCase();
  if (s.includes('error') || s.includes('fail') || s.includes('stop')) return 'danger';
  if (s.includes('start') || s.includes('restart')) return 'warn';
  return 'ok';
});

function go(name: AdminRouteName) {
  mobileOpen.value = false;
  emit('navigate', name);
}
</script>

<template>
  <div class="mz-shell" :class="{ 'mz-shell-immersive': immersive }">
    <div v-if="mobileOpen && !playOnly && !immersive" class="mz-mobile-scrim" @click="mobileOpen = false" />

    <aside v-if="!playOnly && !immersive" class="mz-sidebar" :class="{ open: mobileOpen }">
      <div class="mz-brand">
        <MizarLogo :size="32" />
        <div style="min-width: 0; flex: 1;">
          <div class="mz-brand-name">{{ t('brand.name') }}</div>
          <div class="mz-brand-sub">{{ t('brand.subtitle') }}</div>
        </div>
        <button
          v-if="mobileOpen"
          type="button"
          class="mz-btn mz-btn-ghost mz-btn-icon mz-btn-sm"
          @click="mobileOpen = false"
        >
          <X :size="16" />
        </button>
      </div>

      <nav class="mz-nav" aria-label="Primary">
        <div class="mz-nav-group-label">{{ t('nav.groupClient') }}</div>
        <button
          v-for="item in clientNavItems"
          :key="item.name"
          type="button"
          class="mz-nav-item"
          :class="{ active: route === item.name }"
          @click="go(item.name)"
        >
          <component :is="item.icon" :size="17" style="flex-shrink: 0;" />
          <span style="flex: 1;">{{ t(item.labelKey) }}</span>
        </button>

        <div class="mz-nav-divider" />
        <div class="mz-nav-group-label">{{ t('nav.groupHost') }}</div>
        <button
          v-for="item in hostNavItems"
          :key="item.name"
          type="button"
          class="mz-nav-item"
          :class="{ active: route === item.name }"
          @click="go(item.name)"
        >
          <component :is="item.icon" :size="17" style="flex-shrink: 0;" />
          <span style="flex: 1;">{{ t(item.labelKey) }}</span>
          <span
            v-if="item.name === 'overview' && activeSessionCount > 0"
            class="mz-pill info tabular"
            style="padding: 1px 7px; font-size: 11px;"
          >
            {{ activeSessionCount }}
          </span>
        </button>
      </nav>

      <div class="mz-sidebar-foot">
        <div class="mz-host-badge">
          <span class="mz-dot" :class="dotTone" />
          <div style="min-width: 0; flex: 1;">
            <div style="font-weight: 600; color: var(--mz-text); font-size: 12px;">
              {{ isNative ? t('common.nativeApp') : t('common.webBrowser') }}
            </div>
            <div v-if="version" class="tabular" style="font-size: 11px; color: var(--mz-text-muted);">
              v{{ version }}
            </div>
          </div>
        </div>

        <button v-if="canSignOut" type="button" class="mz-nav-item" style="padding: 7px 10px;" @click="emit('sign-out')">
          <LogOut :size="15" />
          <span>{{ t('common.signOut') }}</span>
        </button>
      </div>
    </aside>

    <div class="mz-main">
      <header v-if="!immersive" class="mz-topbar">
        <div class="mz-topbar-left">
          <button
            v-if="!playOnly"
            type="button"
            class="mz-btn mz-btn-ghost mz-btn-icon mz-menu-btn"
            :aria-label="t('nav.menu')"
            @click="mobileOpen = true"
          >
            <Menu :size="18" />
          </button>
          <div v-else class="mz-topbar-brand">
            <MizarLogo :size="24" />
            <span class="mz-topbar-brand-name">{{ t('brand.name') }}</span>
          </div>
          <h1 class="mz-page-title">{{ currentTitle }}</h1>
        </div>

        <div class="mz-topbar-right">
          <div class="mz-seg" role="group" aria-label="Language">
            <button
              type="button"
              class="mz-seg-btn"
              :class="{ active: locale === 'zh' }"
              @click="emit('toggle-locale', 'zh')"
            >
              中
            </button>
            <button
              type="button"
              class="mz-seg-btn"
              :class="{ active: locale === 'en' }"
              @click="emit('toggle-locale', 'en')"
            >
              EN
            </button>
          </div>

          <div class="mz-seg" role="group" aria-label="Theme">
            <button
              type="button"
              class="mz-seg-btn"
              :class="{ active: currentTheme === 'light' }"
              :title="t('common.themeLight')"
              @click="selectTheme('light')"
            >
              <Sun :size="14" />
            </button>
            <button
              type="button"
              class="mz-seg-btn"
              :class="{ active: currentTheme === 'auto' }"
              :title="t('common.themeAuto')"
              @click="selectTheme('auto')"
            >
              <MonitorSmartphone :size="14" />
            </button>
            <button
              type="button"
              class="mz-seg-btn"
              :class="{ active: currentTheme === 'dark' }"
              :title="t('common.themeDark')"
              @click="selectTheme('dark')"
            >
              <Moon :size="14" />
            </button>
          </div>

          <template v-if="playOnly">
            <button
              type="button"
              class="mz-btn mz-btn-sm"
              @click="go('login')"
            >
              <Lock :size="13" />
              <span>{{ t('auth.adminSignIn') }}</span>
            </button>
            <button
              v-if="canSignOut"
              type="button"
              class="mz-btn mz-btn-ghost mz-btn-sm"
              @click="emit('sign-out')"
            >
              <LogOut :size="13" />
              <span>{{ t('common.signOut') }}</span>
            </button>
          </template>
        </div>
      </header>

      <main class="mz-content" :class="{ 'mz-content-immersive': immersive }">
        <slot />
      </main>
    </div>
  </div>
</template>
