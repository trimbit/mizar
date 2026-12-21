<script setup lang="ts">
import { computed, defineAsyncComponent, onBeforeUnmount, onMounted, ref } from 'vue';
import { useI18n } from 'vue-i18n';
import AppShell from './components/AppShell.vue';
import QrModal from './components/QrModal.vue';
import ToastStack, { type ToastItem } from './components/ToastStack.vue';
import MizarLogo from './components/MizarLogo.vue';
import SetupView from './views/SetupView.vue';
import LoginView from './views/LoginView.vue';
import OverviewView from './views/OverviewView.vue';
import DevicesView from './views/DevicesView.vue';
import AppsView from './views/AppsView.vue';
import SettingsView from './views/SettingsView.vue';
import DiagnosticsView from './views/DiagnosticsView.vue';
import LogsView from './views/LogsView.vue';

const PlayApp = defineAsyncComponent(() => import('../play/PlayApp.vue'));
import { api, type AuthStatus, type HostEndpoint, type ServerStatus } from './lib/api';
import { mizarBridge } from './lib/mizarBridge';
import {
  readRemoteSetupDeferred,
  resolveAdminGate,
  setRemoteSetupDeferred,
} from './lib/onboarding';
import { matchRoute, routeToPath, type AdminRouteName } from './lib/router';
import { persistLocale, type SupportedLocale } from './i18n';

const { t, locale } = useI18n();

const currentRoute = ref<AdminRouteName>(matchRoute(window.location.pathname));
const playStreaming = ref(false);
const auth = ref<AuthStatus | null>(null);
const authLoading = ref(true);
const remoteSetupDeferred = ref(readRemoteSetupDeferred());
const engineState = ref('running');
const activeSessionCount = ref(0);
const version = ref('');
const serverEndpoints = ref<HostEndpoint[]>([]);
const nativeEndpoints = ref<HostEndpoint[]>([]);

const qrOpen = ref(false);
const qrInitialUrl = ref<string | undefined>(undefined);
const toasts = ref<ToastItem[]>([]);
let nextToastId = 1;
let unsubHostEvent: (() => void) | null = null;

const isNative = computed(() => mizarBridge.isNative);
const currentLocale = computed<SupportedLocale>(() => (String(locale.value).startsWith('zh') ? 'zh' : 'en'));
const canSignOut = computed(() => auth.value?.authMethod === 'cookie');
const gate = computed(() =>
  resolveAdminGate({
    auth: auth.value,
    isNative: isNative.value,
    currentRoute: currentRoute.value,
    remoteSetupDeferred: remoteSetupDeferred.value,
  }),
);
const credentialsConfigured = computed(() => Boolean(auth.value?.credentialsConfigured));
const remoteAccessEnabled = computed(() => gate.value.remoteAccessReady);

const allEndpoints = computed<HostEndpoint[]>(() => {
  const map = new Map<string, HostEndpoint>();
  for (const ep of [...serverEndpoints.value, ...nativeEndpoints.value]) {
    if (ep?.address && !map.has(ep.address)) map.set(ep.address, ep);
  }
  return Array.from(map.values());
});

function pushToast(payload: { tone: 'ok' | 'danger' | 'info'; message: string }) {
  const id = nextToastId++;
  toasts.value.push({ id, ...payload });
  window.setTimeout(() => {
    dismissToast(id);
  }, 3600);
}

function dismissToast(id: number) {
  toasts.value = toasts.value.filter((item) => item.id !== id);
}

function navigate(name: AdminRouteName, replace = false) {
  if (name !== 'play') playStreaming.value = false;
  currentRoute.value = name;
  const path = routeToPath(name);
  if (window.location.pathname !== path) {
    if (replace) window.history.replaceState({}, '', path);
    else window.history.pushState({}, '', path);
  }
}

function toggleLocale(next: SupportedLocale) {
  locale.value = next;
  persistLocale(next);
}

async function copyText(text: string) {
  const ok = await mizarBridge.copyText(text);
  pushToast({ tone: ok ? 'ok' : 'danger', message: ok ? t('common.copied') : t('common.copyFailed') });
}

function openPlay() {
  navigate('play');
}

function openExternal(url: string) {
  mizarBridge.openExternal(url);
}

function openQr(url?: string) {
  qrInitialUrl.value = url;
  qrOpen.value = true;
}

function openNativeQr(url: string) {
  mizarBridge.openQRCode(url);
}

function onStatusUpdate(st: ServerStatus) {
  if (auth.value) {
    auth.value.credentialsConfigured = st.credentialsConfigured;
    auth.value.remoteAccessEnabled = st.remoteAccessEnabled;
    auth.value.remoteAccessAllowed = st.remoteAccessAllowed;
    auth.value.networkListening = st.networkListening;
  }
  engineState.value = st.state || 'running';
  activeSessionCount.value = Array.isArray(st.activeSessions) ? st.activeSessions.length : 0;
  version.value = st.version || '';
  serverEndpoints.value = Array.isArray(st.endpoints) ? st.endpoints : [];
}

async function refreshNativeEndpoints() {
  if (!isNative.value) return;
  try {
    const raw = await mizarBridge.getNetworkEndpoints();
    nativeEndpoints.value = raw
      .filter((ep) => Boolean(ep?.address || ep?.url))
      .map((ep) => {
        const addr = ep.address || String(ep.url || '').replace(/^https?:\/\//i, '').split('/')[0];
        const port = mizarBridge.webPort || 47990;
        const base = addr.includes(':') && !addr.includes(']') && !addr.match(/^\d+\.\d+\.\d+\.\d+:/)
          ? `https://[${addr}]:${port}`
          : `https://${addr.includes(':') ? addr : `${addr}:${port}`}`;
        return {
          name: ep.name || ep.kind || 'Endpoint',
          kind: ep.kind || 'lan',
          address: addr,
          adminUrl: ep.adminUrl || `${base}/`,
          playUrl: ep.playUrl || `${base}/play`,
          isPrimary: Boolean(ep.isPrimary),
        };
      });
  } catch (_) {
    // Ignore native endpoint discovery failure.
  }
}

async function checkAuth() {
  authLoading.value = true;
  try {
    const st = await api.getAuthStatus();
    auth.value = st;
    if (st.credentialsConfigured && remoteSetupDeferred.value) {
      remoteSetupDeferred.value = false;
      setRemoteSetupDeferred(false);
    }
    const resolution = resolveAdminGate({
      auth: st,
      isNative: isNative.value,
      currentRoute: currentRoute.value,
      remoteSetupDeferred: remoteSetupDeferred.value,
    });
    if (resolution.redirectRoute) {
      navigate(resolution.redirectRoute, true);
    }
  } catch (_) {
    // Fallback cleanly to login view if auth status endpoint is temporarily unreachable.
    if (!isNative.value) navigate('login', true);
  } finally {
    authLoading.value = false;
  }
}

function onDeferRemoteSetup() {
  remoteSetupDeferred.value = true;
  setRemoteSetupDeferred(true);
  navigate('overview', true);
  pushToast({ tone: 'info', message: t('auth.setupDeferredToast') });
}

async function onCredentialsUpdated() {
  remoteSetupDeferred.value = false;
  setRemoteSetupDeferred(false);
  await checkAuth();
}

async function onSignOut() {
  try {
    await api.logout();
  } catch (_) {
    // Still navigate to login.
  }
  await checkAuth();
}

function onPopState() {
  const next = matchRoute(window.location.pathname);
  if (next !== 'play') playStreaming.value = false;
  currentRoute.value = next;
}

onMounted(() => {
  window.addEventListener('popstate', onPopState);
  refreshNativeEndpoints();
  checkAuth();
  if (isNative.value) {
    unsubHostEvent = mizarBridge.onHostEvent((event) => {
      if (event?.type === 'endpoints' || event?.type === 'endpointsChanged') {
        refreshNativeEndpoints();
      } else if (event?.type === 'tokenRotated' || event?.type === 'lifecycleChanged' || event?.type === 'lifecycle') {
        checkAuth();
      }
    });
  }
});

onBeforeUnmount(() => {
  window.removeEventListener('popstate', onPopState);
  if (unsubHostEvent) unsubHostEvent();
});
</script>

<template>
  <div v-if="authLoading" class="mz-auth-page" style="gap: 14px;">
    <MizarLogo :size="48" />
    <div class="mz-hint">{{ t('common.loading') }}</div>
  </div>

  <SetupView
    v-else-if="gate.view === 'setup' || gate.view === 'remote-disabled'"
    :locale="currentLocale"
    :is-native="isNative"
    :can-configure-local="gate.canConfigureLocal"
    :credentials-configured="credentialsConfigured"
    @toggle-locale="toggleLocale"
    @complete="onCredentialsUpdated"
    @defer-remote="onDeferRemoteSetup"
    @refresh-auth="checkAuth"
  />

  <LoginView
    v-else-if="gate.view === 'login'"
    :locale="currentLocale"
    :play-session-only="gate.playSessionOnly"
    @toggle-locale="toggleLocale"
    @authenticated="checkAuth"
  />

  <AppShell
    v-else
    :route="currentRoute"
    :locale="currentLocale"
    :is-native="isNative"
    :can-sign-out="canSignOut"
    :engine-state="engineState"
    :active-session-count="activeSessionCount"
    :version="version"
    :play-only="gate.view === 'play'"
    :immersive="currentRoute === 'play' && playStreaming"
    @navigate="navigate($event)"
    @toggle-locale="toggleLocale"
    @sign-out="onSignOut"
  >
    <OverviewView
      v-if="gate.view === 'console' && currentRoute === 'overview'"
      :locale="currentLocale"
      :native-endpoints="nativeEndpoints"
      :credentials-configured="credentialsConfigured"
      :remote-access-enabled="remoteAccessEnabled"
      @navigate="navigate($event)"
      @open-play="openPlay"
      @open-qr="openQr"
      @copy="copyText"
      @toast="pushToast"
      @status-update="onStatusUpdate"
    />
    <PlayApp
      v-else-if="currentRoute === 'play' || gate.view === 'play'"
      @streaming-change="playStreaming = $event"
    />
    <DevicesView v-else-if="currentRoute === 'devices'" @toast="pushToast" />
    <AppsView v-else-if="currentRoute === 'apps'" :is-native="isNative" @toast="pushToast" />
    <SettingsView
      v-else-if="currentRoute === 'settings'"
      :is-native="isNative"
      :credentials-configured="credentialsConfigured"
      :remote-access-enabled="remoteAccessEnabled"
      @navigate="navigate($event)"
      @credentials-updated="onCredentialsUpdated"
      @toast="pushToast"
    />
    <DiagnosticsView v-else-if="currentRoute === 'diagnostics'" :is-native="isNative" @toast="pushToast" />
    <LogsView v-else-if="currentRoute === 'logs'" :is-native="isNative" :can-sign-out="canSignOut" @copy="copyText" @sign-out="onSignOut" @toast="pushToast" />
  </AppShell>

  <QrModal
    :open="qrOpen"
    :endpoints="allEndpoints"
    :initial-url="qrInitialUrl"
    :is-native="isNative"
    @close="qrOpen = false"
    @copy="copyText"
    @open-external="openExternal"
    @open-native-qr="openNativeQr"
  />

  <ToastStack :toasts="toasts" @dismiss="dismissToast" />
</template>
