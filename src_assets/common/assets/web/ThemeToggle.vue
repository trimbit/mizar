<script setup>
import { computed, onMounted } from 'vue';
import { useI18n } from 'vue-i18n';
import { MonitorSmartphone, Moon, Sun } from 'lucide-vue-next';
import { currentTheme, initTheme, selectTheme } from './theme';

const { t } = useI18n();

const THEMES = [
  { id: 'auto', i18nKey: 'navbar.theme_auto', icon: MonitorSmartphone },
  { id: 'dark', i18nKey: 'navbar.theme_dark', icon: Moon },
  { id: 'light', i18nKey: 'navbar.theme_light', icon: Sun },
];

const activeItem = computed(
  () => THEMES.find((item) => item.id === currentTheme.value) || THEMES[0]
);

const toggleAriaLabel = computed(
  () => `${t('navbar.toggle_theme')} (${t(activeItem.value.i18nKey)})`
);

onMounted(() => {
  initTheme();
});
</script>

<template>
  <div class="dropdown bd-mode-toggle">
    <a
      class="nav-link dropdown-toggle d-flex align-items-center"
      id="bd-theme"
      role="button"
      aria-expanded="false"
      data-bs-toggle="dropdown"
      :aria-label="toggleAriaLabel"
    >
      <span class="theme-icon-active">
        <component :is="activeItem.icon" :size="18" class="icon" />
      </span>
      <span id="bd-theme-text">{{ $t('navbar.toggle_theme') }}</span>
    </a>
    <ul class="dropdown-menu dropdown-menu-end" aria-labelledby="bd-theme-text">
      <li v-for="item in THEMES" :key="item.id">
        <button
          type="button"
          class="dropdown-item d-flex align-items-center"
          :class="{ active: currentTheme === item.id }"
          :data-bs-theme-value="item.id"
          :aria-pressed="currentTheme === item.id"
          @click="selectTheme(item.id)"
        >
          <component :is="item.icon" :size="18" class="theme-icon icon" />
          {{ $t(item.i18nKey) }}
        </button>
      </li>
    </ul>
  </div>
</template>
