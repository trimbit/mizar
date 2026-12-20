<script setup>
import {
  Activity,
  Home,
  Layers,
  LogOut,
  MonitorPlay,
  ScrollText,
  Settings,
  Smartphone,
} from 'lucide-vue-next';
import ThemeToggle from './ThemeToggle.vue';

const NAV_ITEMS = [
  { href: '/', label: { zh: '概览', en: 'Overview' }, icon: Home },
  { href: '/play', label: { zh: '网页串流', en: 'Play' }, icon: MonitorPlay },
  { href: '/devices', label: { zh: '设备', en: 'Devices' }, icon: Smartphone },
  { href: '/apps', label: { zh: '应用', en: 'Apps' }, icon: Layers },
  { href: '/settings', label: { zh: '设置', en: 'Settings' }, icon: Settings },
  { href: '/diagnostics', label: { zh: '自检', en: 'Doctor' }, icon: Activity },
  { href: '/logs', label: { zh: '日志', en: 'Logs' }, icon: ScrollText },
];

const currentPath = typeof window !== 'undefined' ? window.location.pathname : '/play';

function isActive(href) {
  if (href === '/') return currentPath === '/';
  return currentPath === href || currentPath.startsWith(`${href}/`);
}

function pickLabel(item, locale) {
  return String(locale || '').toLowerCase().startsWith('zh') ? item.label.zh : item.label.en;
}

async function logout() {
  try {
    await fetch('/api/logout', {
      method: 'POST',
      credentials: 'same-origin',
    });
  } catch (_) {
    // Redirect even if logout fails
  }
  window.location.replace('/login');
}
</script>

<template>
  <nav class="navbar navbar-expand-lg navbar-mizar">
    <div class="container-fluid">
      <a class="navbar-brand" href="/" title="Mizar">
        <img src="/images/mizar-icon.svg" width="28" height="28" alt="Mizar" />
        <span>Mizar</span>
      </a>
      <button
        class="navbar-toggler"
        type="button"
        data-bs-toggle="collapse"
        data-bs-target="#mizarPlayNavbar"
        aria-controls="mizarPlayNavbar"
        aria-expanded="false"
        aria-label="Toggle navigation"
      >
        <span class="navbar-toggler-icon"></span>
      </button>
      <div class="collapse navbar-collapse" id="mizarPlayNavbar">
        <ul class="navbar-nav me-auto mb-2 mb-lg-0">
          <li v-for="item in NAV_ITEMS" :key="item.href" class="nav-item">
            <a class="nav-link" :class="{ active: isActive(item.href) }" :href="item.href">
              <component :is="item.icon" :size="16" class="icon" />
              {{ pickLabel(item, $i18n?.locale) }}
            </a>
          </li>
          <li class="nav-item">
            <ThemeToggle />
          </li>
        </ul>
        <ul class="navbar-nav ms-auto mb-2 mb-lg-0">
          <li class="nav-item">
            <a class="nav-link" href="/login" @click.prevent="logout">
              <LogOut :size="16" class="icon" />
              {{ $t('navbar.logout') }}
            </a>
          </li>
        </ul>
      </div>
    </div>
  </nav>
</template>
