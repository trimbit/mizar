<script setup lang="ts">
import { computed, ref } from 'vue';
import { useI18n } from 'vue-i18n';
import { Lock, MonitorSmartphone, Moon, Sun } from 'lucide-vue-next';
import MizarLogo from '../components/MizarLogo.vue';
import StatusPill from '../components/StatusPill.vue';
import ToggleSwitch from '../components/ToggleSwitch.vue';
import { api, ApiError } from '../lib/api';
import { resolveLoginContext } from '../lib/onboarding';
import { currentTheme, selectTheme } from '../../theme';

const props = defineProps<{
  locale: 'zh' | 'en';
  playSessionOnly?: boolean;
}>();

const emit = defineEmits<{
  (e: 'authenticated'): void;
  (e: 'toggle-locale', locale: 'zh' | 'en'): void;
}>();

const { t } = useI18n();
const loginCtx = computed(() =>
  resolveLoginContext(typeof window !== 'undefined' ? window.location.search : ''),
);
const isPlayLogin = computed(() => loginCtx.value.scope === 'play');
const username = ref('');
const password = ref('');
const deviceName = ref('');
const rememberMe = ref(true);
const busy = ref(false);
const error = ref('');

async function submit() {
  error.value = '';
  busy.value = true;
  try {
    const scope = loginCtx.value.scope;
    await api.login(username.value.trim(), password.value, rememberMe.value, scope, deviceName.value);
    if (loginCtx.value.nextPath) {
      window.location.assign(loginCtx.value.nextPath);
      return;
    }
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
    <div class="mz-row login-controls">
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
      <div class="login-heading">
        <MizarLogo class="login-logo" :size="48" />
        <StatusPill v-if="isPlayLogin" tone="info" dot style="margin-top: 12px;">
          {{ t('auth.playScopeBadge') }}
        </StatusPill>
        <h1 style="font-size: 22px; font-weight: 680; letter-spacing: -0.025em;">
          {{ isPlayLogin ? t('auth.playLoginTitle') : t('auth.loginTitle') }}
        </h1>
        <p style="margin: 0; font-size: 13.5px; color: var(--mz-text-muted); line-height: 1.5;">
          {{ isPlayLogin ? t('auth.playLoginSubtitle') : t('auth.loginSubtitle') }}
        </p>
      </div>

      <form class="mz-stack" @submit.prevent="submit">
        <div v-if="props.playSessionOnly && !isPlayLogin" class="mz-alert warn" role="status">
          {{ t('auth.playScopeAdminNotice') }}
        </div>
        <div v-if="error" class="mz-alert danger" role="alert">{{ error }}</div>

        <div class="mz-field">
          <label class="mz-label" for="login-username">{{ t('auth.username') }}</label>
          <input id="login-username" v-model="username" class="mz-input" autocomplete="username" autofocus required />
        </div>

        <div class="mz-field">
          <label class="mz-label" for="login-password">{{ t('auth.password') }}</label>
          <input id="login-password" v-model="password" type="password" class="mz-input" autocomplete="current-password" required />
        </div>

        <div>
          <label class="mz-label" for="login-device">{{ t('webClients.optional') }}</label>
          <input id="login-device" v-model="deviceName" class="mz-input" maxlength="48" autocomplete="off" :placeholder="t('webClients.auto')" />
        </div>
        <div class="mz-row-between" style="padding: 2px 0;">
          <span style="font-size: 13px; color: var(--mz-text-secondary);">{{ t('auth.rememberMe') }}</span>
          <ToggleSwitch v-model="rememberMe" :label="t('auth.rememberMe')" />
        </div>

        <button type="submit" class="mz-btn mz-btn-primary" style="width: 100%; padding: 10px 14px;" :disabled="busy">
          <Lock :size="15" />
          {{ busy ? t('auth.signingIn') : isPlayLogin ? t('auth.playSignIn') : t('auth.signIn') }}
        </button>
      </form>
    </div>
  </div>
</template>

<style scoped>
.login-controls { position: absolute; top: 18px; right: 18px; gap: 8px; }
.login-heading { display: flex; flex-direction: column; align-items: center; text-align: center; margin-bottom: 24px; }
.login-heading h1 { margin: 14px 0 4px; }
form { gap: 14px; }
@media (max-height: 640px) {
  .mz-auth-page { padding: 46px 12px 10px; }
  .login-controls { top: 8px; right: 12px; }
  .mz-auth-card { padding: 16px 22px; }
  .login-heading { margin-bottom: 12px; }
  .login-heading h1 { margin: 0 0 4px; }
  .login-logo { display: none; }
  form { gap: 8px; }
}
</style>
