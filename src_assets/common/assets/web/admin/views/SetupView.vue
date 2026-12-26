<script setup lang="ts">
import { computed, onBeforeUnmount, onMounted, ref } from 'vue';
import { useI18n } from 'vue-i18n';
import {
  ArrowLeft,
  ArrowRight,
  CheckCircle2,
  Lock,
  MonitorSmartphone,
  Moon,
  RefreshCw,
  ShieldCheck,
  Sun,
} from 'lucide-vue-next';
import MizarLogo from '../components/MizarLogo.vue';
import StatusPill from '../components/StatusPill.vue';
import { api } from '../lib/api';
import { errorText } from '../lib/errorText';
import { hostReasonText } from '../lib/hostErrors';
import type { NormalizedPermissions } from '../lib/mizarBridge';
import { mizarBridge } from '../lib/mizarBridge';
import { currentTheme, selectTheme } from '../../theme';

const props = defineProps<{
  locale: 'zh' | 'en';
  isNative: boolean;
  canConfigureLocal: boolean;
  credentialsConfigured: boolean;
}>();

const emit = defineEmits<{
  (e: 'complete'): void;
  (e: 'defer-remote'): void;
  (e: 'refresh-auth'): void;
  (e: 'toggle-locale', locale: 'zh' | 'en'): void;
}>();

const { t } = useI18n();
const step = ref<'welcome' | 'creds' | 'done'>('welcome');
const permissions = ref<NormalizedPermissions | null>(null);
const username = ref('admin');
const password = ref('');
const confirmPassword = ref('');
const error = ref('');
const busy = ref(false);
let unsubHostEvent: (() => void) | null = null;

const permissionRows = computed(() => {
  if (!permissions.value) return [];
  return [
    { key: 'screenRecording', label: t('diagnostics.permScreen'), status: permissions.value.screenRecording },
    { key: 'accessibility', label: t('diagnostics.permAccessibility'), status: permissions.value.accessibility },
    { key: 'systemAudio', label: t('diagnostics.permSystemAudio'), status: permissions.value.systemAudio },
    { key: 'microphone', label: t('diagnostics.permMic'), status: permissions.value.microphone },
  ];
});

async function refreshPermissions() {
  if (!props.isNative) return;
  try {
    permissions.value = await mizarBridge.getPermissions();
  } catch (_) {
    // Ignore transient bridge errors during onboarding.
  }
}

async function requestPerm(kind: string) {
  await mizarBridge.requestPermission(kind);
  await refreshPermissions();
}

async function submitCreds() {
  error.value = '';
  const u = username.value.trim();
  if (!u || !password.value) {
    error.value = t('auth.passwordRequired');
    return;
  }
  if ([...password.value].length < 8) {
    error.value = t('auth.passwordTooShort');
    return;
  }
  if (password.value !== confirmPassword.value) {
    error.value = t('auth.passwordMismatch');
    return;
  }
  busy.value = true;
  try {
    const res = await api.savePassword({
      currentUsername: '',
      currentPassword: '',
      newUsername: u,
      newPassword: password.value,
      confirmNewPassword: confirmPassword.value,
    });
    if (!res?.status) {
      error.value = hostReasonText(res?.error, t) || t('common.unknownError');
      return;
    }
    step.value = 'done';
  } catch (err) {
    error.value = errorText(err, t);
  } finally {
    busy.value = false;
  }
}

function onWindowFocus() {
  refreshPermissions();
}

onMounted(() => {
  refreshPermissions();
  window.addEventListener('focus', onWindowFocus);
  if (props.isNative) {
    unsubHostEvent = mizarBridge.onHostEvent((event) => {
      if (event?.type === 'permissionsChanged' || event?.type === 'lifecycleChanged' || event?.type === 'lifecycle') {
        refreshPermissions();
      }
    });
  }
});

onBeforeUnmount(() => {
  window.removeEventListener('focus', onWindowFocus);
  if (unsubHostEvent) unsubHostEvent();
});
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

    <!-- Non-local / remote browser when remote credentials are not configured -->
    <div v-if="!canConfigureLocal && !credentialsConfigured" class="mz-auth-card wide">
      <div class="mz-stack" style="align-items: center; text-align: center; padding: 12px 0;">
        <MizarLogo :size="48" />
        <StatusPill tone="warn" dot>{{ t('auth.remoteDisabledBadge') }}</StatusPill>
        <div>
          <h2 style="margin: 0 0 8px; font-size: var(--mz-font-hero); font-weight: 600; letter-spacing: -0.02em;">
            {{ t('auth.remoteDisabledTitle') }}
          </h2>
          <p style="margin: 0; color: var(--mz-text-secondary); font-size: var(--mz-font-title); line-height: 1.6; max-width: 460px;">
            {{ t('auth.remoteDisabledDesc') }}
          </p>
        </div>
        <div class="mz-card mz-card-tight" style="width: 100%; text-align: left; background: var(--mz-surface-subtle);">
          <div class="mz-row" style="gap: 8px; margin-bottom: 6px; font-weight: 600; font-size: var(--mz-font-body);">
            <Lock :size="15" style="color: var(--mz-accent);" />
            {{ t('auth.remoteDisabledHowTitle') }}
          </div>
          <p class="mz-hint" style="margin: 0; line-height: 1.55;">
            {{ t('auth.remoteDisabledHowDesc') }}
          </p>
        </div>
        <button type="button" class="mz-btn mz-btn-primary" @click="emit('refresh-auth')">
          <RefreshCw :size="15" />
          {{ t('common.refresh') }}
        </button>
      </div>
    </div>

    <!-- Trusted local console onboarding (WKWebView / loopback local-token) -->
    <div v-else class="mz-auth-card wide">
      <div class="mz-row-between" style="margin-bottom: 20px;">
        <div class="mz-row" style="gap: 12px;">
          <MizarLogo :size="38" />
          <div>
            <div style="font-size: var(--mz-font-display); font-weight: 600; letter-spacing: -0.02em;">{{ t('brand.name') }}</div>
            <div class="mz-card-sub" style="margin-top: 0;">{{ t('auth.setupBadge') }}</div>
          </div>
        </div>
        <div class="mz-row" style="gap: 6px;">
          <span class="mz-step-dot" :class="{ active: step === 'welcome', done: step !== 'welcome' }" />
          <span class="mz-step-dot" :class="{ active: step === 'creds', done: step === 'done' }" />
          <span class="mz-step-dot" :class="{ active: step === 'done' }" />
        </div>
      </div>

      <div v-if="step === 'welcome'" class="mz-stack">
        <div>
          <h2 style="margin: 0 0 6px; font-size: var(--mz-font-hero); font-weight: 600; letter-spacing: -0.025em;">
            {{ t('auth.setupWelcomeTitle') }}
          </h2>
          <p style="margin: 0; color: var(--mz-text-secondary); font-size: var(--mz-font-title); line-height: 1.55;">
            {{ t('auth.setupWelcomeDesc') }}
          </p>
        </div>

        <div class="mz-card mz-card-tight" style="background: var(--mz-surface-subtle);">
          <div class="mz-row-between" style="gap: 8px;">
            <div class="mz-row" style="gap: 8px; font-weight: 600; font-size: var(--mz-font-body);">
              <Lock :size="15" style="color: var(--mz-ok);" />
              {{ t('auth.setupLocalReadyTitle') }}
            </div>
            <StatusPill tone="ok" dot>{{ t('auth.setupLocalReadyPill') }}</StatusPill>
          </div>
          <p class="mz-hint" style="margin: 6px 0 0; line-height: 1.5;">
            {{ t('auth.setupLocalReadyDesc') }}
          </p>
        </div>

        <div v-if="isNative && permissionRows.length > 0" class="mz-card mz-card-tight" style="background: var(--mz-surface-subtle);">
          <div class="mz-card-head" style="margin-bottom: 10px;">
            <div class="mz-card-title">
              <ShieldCheck :size="16" style="color: var(--mz-accent);" />
              {{ t('auth.setupPermsTitle') }}
            </div>
            <button type="button" class="mz-btn mz-btn-sm" @click="refreshPermissions">{{ t('common.refresh') }}</button>
          </div>
          <p class="mz-hint" style="margin: 0 0 12px;">{{ t('auth.setupPermsDesc') }}</p>
          <div class="mz-stack-sm">
            <div v-for="perm in permissionRows" :key="perm.key" class="mz-row-between" style="padding: 8px 10px; border-radius: 9px; background: var(--mz-surface); border: 1px solid var(--mz-border);">
              <span style="font-weight: 500; font-size: var(--mz-font-body);">{{ perm.label }}</span>
              <div class="mz-row" style="gap: 8px;">
                <StatusPill :tone="perm.status === 'granted' ? 'ok' : perm.status === 'denied' ? 'warn' : 'neutral'" dot>
                  {{ t(`status.${perm.status}`) }}
                </StatusPill>
                <button v-if="perm.status !== 'granted'" type="button" class="mz-btn mz-btn-sm" @click="requestPerm(perm.key)">
                  {{ t('diagnostics.requestBtn') }}
                </button>
              </div>
            </div>
          </div>
        </div>

        <div class="mz-row-between" style="margin-top: 6px; gap: 10px;">
          <button type="button" class="mz-btn" @click="emit('defer-remote')">
            {{ t('auth.skipRemoteBtn') }}
          </button>
          <button type="button" class="mz-btn mz-btn-primary" @click="step = 'creds'">
            {{ t('auth.next') }}
            <ArrowRight :size="16" />
          </button>
        </div>
      </div>

      <form v-else-if="step === 'creds'" class="mz-stack" @submit.prevent="submitCreds">
        <div>
          <div class="mz-row-between" style="margin-bottom: 6px;">
            <h2 style="margin: 0; font-size: var(--mz-font-hero); font-weight: 600; letter-spacing: -0.02em;">
              {{ t('auth.setupCredsTitle') }}
            </h2>
            <StatusPill tone="neutral">{{ t('auth.setupOptionalBadge') }}</StatusPill>
          </div>
          <p style="margin: 0; color: var(--mz-text-secondary); font-size: var(--mz-font-body); line-height: 1.5;">
            {{ t('auth.setupCredsDesc') }}
          </p>
        </div>

        <div v-if="error" class="mz-alert danger" role="alert">{{ error }}</div>

        <div class="mz-field">
          <label class="mz-label" for="setup-username">{{ t('auth.newUsername') }}</label>
          <input id="setup-username" v-model="username" class="mz-input" autocomplete="username" required />
        </div>

        <div class="mz-grid-2">
          <div class="mz-field">
            <label class="mz-label" for="setup-password">{{ t('auth.newPassword') }}</label>
            <input id="setup-password" v-model="password" type="password" class="mz-input" autocomplete="new-password" required />
          </div>
          <div class="mz-field">
            <label class="mz-label" for="setup-confirm">{{ t('auth.confirmPassword') }}</label>
            <input id="setup-confirm" v-model="confirmPassword" type="password" class="mz-input" autocomplete="new-password" required />
          </div>
        </div>
        <div class="mz-hint">{{ t('auth.passwordMinHint') }}</div>

        <div class="mz-row-between" style="margin-top: 4px; gap: 8px; flex-wrap: wrap;">
          <button type="button" class="mz-btn" :disabled="busy" @click="step = 'welcome'">
            <ArrowLeft :size="16" />
            {{ t('auth.back') }}
          </button>
          <div class="mz-row" style="gap: 8px;">
            <button type="button" class="mz-btn" :disabled="busy" @click="emit('defer-remote')">
              {{ t('auth.skipRemoteBtn') }}
            </button>
            <button type="submit" class="mz-btn mz-btn-primary" :disabled="busy">
              {{ busy ? t('auth.creating') : t('auth.finishSetup') }}
              <ArrowRight :size="16" />
            </button>
          </div>
        </div>
      </form>

      <div v-else class="mz-stack" style="align-items: center; text-align: center; padding: 14px 0;">
        <CheckCircle2 :size="48" style="color: var(--mz-ok);" />
        <div>
          <h2 style="margin: 0 0 6px; font-size: var(--mz-font-hero); font-weight: 600;">{{ t('auth.setupDoneTitle') }}</h2>
          <p style="margin: 0; color: var(--mz-text-secondary);">{{ t('auth.setupDoneDesc') }}</p>
        </div>
        <button type="button" class="mz-btn mz-btn-primary" @click="emit('complete')">
          {{ t('auth.enterConsole') }}
          <ArrowRight :size="16" />
        </button>
      </div>
    </div>
  </div>
</template>

<style scoped>
.mz-step-dot {
  width: 22px;
  height: 5px;
  border-radius: 999px;
  background: var(--mz-border-strong);
  transition: background-color 180ms var(--mz-ease), width 180ms var(--mz-ease);
}

.mz-step-dot.active {
  width: 30px;
  background: var(--mz-accent);
}

.mz-step-dot.done {
  background: var(--mz-ok);
}
</style>
