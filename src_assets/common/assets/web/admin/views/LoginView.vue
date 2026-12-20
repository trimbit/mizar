<script setup lang="ts">
import { ref } from 'vue';
import { useI18n } from 'vue-i18n';
import { Lock, MonitorSmartphone, Moon, Sun } from 'lucide-vue-next';
import MizarLogo from '../components/MizarLogo.vue';
import ToggleSwitch from '../components/ToggleSwitch.vue';
import { api, ApiError } from '../lib/api';
import { currentTheme, selectTheme } from '../../theme';

defineProps<{
  locale: 'zh' | 'en';
}>();

const emit = defineEmits<{
  (e: 'authenticated'): void;
  (e: 'toggle-locale', locale: 'zh' | 'en'): void;
}>();

const { t } = useI18n();
const username = ref('');
const password = ref('');
const rememberMe = ref(true);
const busy = ref(false);
const error = ref('');

async function submit() {
  error.value = '';
  busy.value = true;
  try {
    await api.login(username.value.trim(), password.value, rememberMe.value);
    emit('authenticated');
  } catch (err) {
    if (err instanceof ApiError) {
      if (err.status === 401) error.value = t('auth.invalidCreds');
      else if (err.status === 429) error.value = t('auth.tooManyAttempts');
      else error.value = err.message || t('auth.loginFailed');
    } else {
      error.value = t('auth.loginFailed');
    }
  } finally {
    busy.value = false;
  }
}
</script>

<template>
  <div class="mz-auth-page">
    <div class="mz-row" style="position: fixed; top: 18px; right: 18px; gap: 8px;">
      <div class="mz-seg">
        <button type="button" class="mz-seg-btn" :class="{ active: locale === 'zh' }" @click="emit('toggle-locale', 'zh')">中</button>
        <button type="button" class="mz-seg-btn" :class="{ active: locale === 'en' }" @click="emit('toggle-locale', 'en')">EN</button>
      </div>
      <div class="mz-seg">
        <button type="button" class="mz-seg-btn" :class="{ active: currentTheme === 'light' }" @click="selectTheme('light')"><Sun :size="14" /></button>
        <button type="button" class="mz-seg-btn" :class="{ active: currentTheme === 'auto' }" @click="selectTheme('auto')"><MonitorSmartphone :size="14" /></button>
        <button type="button" class="mz-seg-btn" :class="{ active: currentTheme === 'dark' }" @click="selectTheme('dark')"><Moon :size="14" /></button>
      </div>
    </div>

    <div class="mz-auth-card">
      <div style="display: flex; flex-direction: column; align-items: center; text-align: center; margin-bottom: 24px;">
        <MizarLogo :size="48" />
        <h1 style="margin: 14px 0 4px; font-size: 22px; font-weight: 680; letter-spacing: -0.025em;">
          {{ t('auth.loginTitle') }}
        </h1>
        <p style="margin: 0; font-size: 13.5px; color: var(--mz-text-muted);">
          {{ t('auth.loginSubtitle') }}
        </p>
      </div>

      <form class="mz-stack" style="gap: 14px;" @submit.prevent="submit">
        <div v-if="error" class="mz-alert danger" role="alert">{{ error }}</div>

        <div class="mz-field">
          <label class="mz-label" for="login-username">{{ t('auth.username') }}</label>
          <input id="login-username" v-model="username" class="mz-input" autocomplete="username" autofocus required />
        </div>

        <div class="mz-field">
          <label class="mz-label" for="login-password">{{ t('auth.password') }}</label>
          <input id="login-password" v-model="password" type="password" class="mz-input" autocomplete="current-password" required />
        </div>

        <div class="mz-row-between" style="padding: 2px 0;">
          <span style="font-size: 13px; color: var(--mz-text-secondary);">{{ t('auth.rememberMe') }}</span>
          <ToggleSwitch v-model="rememberMe" :label="t('auth.rememberMe')" />
        </div>

        <button type="submit" class="mz-btn mz-btn-primary" style="width: 100%; padding: 10px 14px;" :disabled="busy">
          <Lock :size="15" />
          {{ busy ? t('auth.signingIn') : t('auth.signIn') }}
        </button>
      </form>
    </div>
  </div>
</template>
