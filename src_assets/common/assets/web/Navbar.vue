<script setup>
import { Home, Info, Layers, Lock, LogOut, MonitorPlay, Settings, Shield, Star } from 'lucide-vue-next';
import ThemeToggle from './ThemeToggle.vue';

const NAV_ITEMS = [
  { href: './', i18nKey: 'navbar.home', icon: Home },
  { href: './play', i18nKey: 'navbar.play', icon: MonitorPlay },
  { href: './pin', i18nKey: 'navbar.pin', icon: Lock },
  { href: './apps', i18nKey: 'navbar.applications', icon: Layers },
  { href: './featured', i18nKey: 'navbar.featured', icon: Star },
  { href: './config', i18nKey: 'navbar.configuration', icon: Settings },
  { href: './password', i18nKey: 'navbar.password', icon: Shield },
  { href: './troubleshooting', i18nKey: 'navbar.troubleshoot', icon: Info },
];

const currentPath = typeof window !== 'undefined' ? window.location.pathname : '/';

function isActive(href) {
  return href === currentPath || href === `.${currentPath}`;
}

async function logout() {
  try {
    await fetch('./api/logout', {
      method: 'POST',
      credentials: 'same-origin',
    });
  } catch (_) {
    // Redirect to login page even if request fails
  }
  window.location.replace('/login');
}
</script>

<template>
  <nav class="navbar navbar-expand-lg navbar-sunshine">
    <div class="container-fluid">
      <a class="navbar-brand" href="./" title="Lumen">
        <img src="/images/logo-sunshine-45.png" height="45" alt="Lumen">
      </a>
      <button
        class="navbar-toggler"
        type="button"
        data-bs-toggle="collapse"
        data-bs-target="#navbarSupportedContent"
        aria-controls="navbarSupportedContent"
        aria-expanded="false"
        aria-label="Toggle navigation"
      >
        <span class="navbar-toggler-icon"></span>
      </button>
      <div class="collapse navbar-collapse" id="navbarSupportedContent">
        <ul class="navbar-nav me-auto mb-2 mb-lg-0">
          <li v-for="item in NAV_ITEMS" :key="item.href" class="nav-item">
            <a class="nav-link" :class="{ active: isActive(item.href) }" :href="item.href">
              <component :is="item.icon" :size="18" class="icon" />
              {{ $t(item.i18nKey) }}
            </a>
          </li>
          <li class="nav-item">
            <ThemeToggle />
          </li>
        </ul>
        <ul class="navbar-nav ms-auto mb-2 mb-lg-0">
          <li class="nav-item">
            <a class="nav-link" href="/login" @click.prevent="logout">
              <LogOut :size="18" class="icon" />
              {{ $t('navbar.logout') }}
            </a>
          </li>
        </ul>
      </div>
    </div>
  </nav>
</template>

<style>
.navbar-sunshine .navbar-toggler-icon {
  --bs-navbar-toggler-icon-bg: url("data:image/svg+xml,%3csvg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 30 30'%3e%3cpath stroke='rgba%28255, 255, 255, 0.9%29' stroke-linecap='round' stroke-miterlimit='10' stroke-width='2' d='M4 7h22M4 15h22M4 23h22'/%3e%3c/svg%3e") !important;
}
</style>
