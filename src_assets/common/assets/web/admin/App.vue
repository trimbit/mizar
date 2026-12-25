<script setup lang="ts">
import { computed, defineAsyncComponent, onBeforeUnmount, onMounted, ref, watch } from 'vue';
import { useI18n } from 'vue-i18n';
import AppShell from './components/AppShell.vue';
import QrModal from './components/QrModal.vue';
import ConfirmModal from './components/ConfirmModal.vue';
import ToastStack, { type ToastItem } from './components/ToastStack.vue';
import MizarLogo from './components/MizarLogo.vue';
import SetupView from './views/SetupView.vue';
import LoginView from './views/LoginView.vue';

const OverviewView = defineAsyncComponent(() => import('./views/OverviewView.vue'));
const DevicesView = defineAsyncComponent(() => import('./views/DevicesView.vue'));
const AppsView = defineAsyncComponent(() => import('./views/AppsView.vue'));
const SettingsView = defineAsyncComponent(() => import('./views/SettingsView.vue'));
const DiagnosticsView = defineAsyncComponent(() => import('./views/DiagnosticsView.vue'));
const LogsView = defineAsyncComponent(() => import('./views/LogsView.vue'));
const PlayApp = defineAsyncComponent(() => import('../play/PlayApp.vue'));
import { api, type AuthStatus, type HostEndpoint } from './lib/api';
import { useHostStatus } from './lib/useHostStatus';
import { mizarBridge } from './lib/mizarBridge';
import {
  readRemoteSetupDeferred,
  resolveAdminGate,
  setRemoteSetupDeferred,
} from './lib/onboarding';
import { matchRoute, routeToPath, type AdminRouteName } from './lib/router';
import { ensureLocale, persistLocale, type SupportedLocale } from './i18n';

const i18n = useI18n();
const { t, locale } = i18n;

const currentRoute = ref<AdminRouteName>(matchRoute(window.location.pathname));
const playStreaming = ref(false);
const auth = ref<AuthStatus | null>(null);
const authLoading = ref(true);
const remoteSetupDeferred = ref(readRemoteSetupDeferred());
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

const monitorEnabled = computed(() =>
  !authLoading.value && !!auth.value?.authenticated && gate.value.view === 'console' && !playStreaming.value,
);
const { status, samples, stale, refreshing, refresh } = useHostStatus(monitorEnabled, checkAuth);

const allEndpoints = computed<HostEndpoint[]>(() => {
  const map = new Map<string, HostEndpoint>();
  for (const ep of [...(status.value?.endpoints ?? []), ...nativeEndpoints.value]) {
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

const settingsDirty = ref(false);
const repairGroup = ref<string>();
function openRepair(group: string) {
  navigate(['network', 'security'].includes(group) ? 'network' : 'settings');
  repairGroup.value = group;
}
const leaveTarget = ref<AdminRouteName | 'logout'>();
const isSettings = (route: AdminRouteName) => route === 'settings' || route === 'network';
function confirmLeave() {
  const target = leaveTarget.value;
  leaveTarget.value = undefined;
  settingsDirty.value = false;
  if (target === 'logout') void onSignOut();
  else if (target) navigate(target);
}
function onBeforeUnload(event: BeforeUnloadEvent) {
  if (!settingsDirty.value) return;
  event.preventDefault();
  event.returnValue = true;
}
function navigate(name: AdminRouteName, replace = false) {
  if (!replace && settingsDirty.value && !isSettings(name)) {
    leaveTarget.value = name;
    return;
  }
  if (name !== 'play') playStreaming.value = false;
  repairGroup.value = undefined;
  currentRoute.value = name;
  const path = routeToPath(name);
  if (window.location.pathname !== path) {
    if (replace) window.history.replaceState({}, '', path);
    else window.history.pushState({}, '', path);
  }
}

async function toggleLocale(next: SupportedLocale) {
  await ensureLocale(i18n, next);
  locale.value = next;
  persistLocale(next);
}

async function copyText(text: string) {
  const ok = await mizarBridge.copyText(text);
  pushToast({ tone: ok ? 'ok' : 'danger', message: ok ? t('common.copied') : t('common.copyFailed') });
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

watch(status, (st) => {
  if (st && auth.value) {
    auth.value.credentialsConfigured = st.credentialsConfigured;
    auth.value.remoteAccessEnabled = st.remoteAccessEnabled;
    auth.value.remoteAccessAllowed = st.remoteAccessAllowed;
    auth.value.networkListening = st.networkListening;
  }
});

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
  if (settingsDirty.value) { leaveTarget.value = 'logout'; return; }
  try {
    await api.logout();
  } catch (_) {
    // Still navigate to login.
  }
  await checkAuth();
}

function onPopState() {
  const next = matchRoute(window.location.pathname);
  if (settingsDirty.value && !isSettings(next)) {
    window.history.pushState({}, '', routeToPath(currentRoute.value));
    leaveTarget.value = next;
    return;
  }
  if (next !== 'play') playStreaming.value = false;
  repairGroup.value = undefined;
  currentRoute.value = next;
}

onMounted(() => {
  window.addEventListener('popstate', onPopState);
  window.addEventListener('beforeunload', onBeforeUnload);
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
  window.removeEventListener('beforeunload', onBeforeUnload);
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
    :status="status"
    :stale="stale"
    @refresh="refresh"
    :play-only="gate.view === 'play'"
    :immersive="currentRoute === 'play' && playStreaming"
    @navigate="navigate($event)"
    @toggle-locale="toggleLocale"
    @sign-out="onSignOut"
  >
    <OverviewView
      v-if="gate.view === 'console' && currentRoute === 'overview'"
      :locale="currentLocale"
      :endpoints="allEndpoints"
      :status="status"
      :samples="samples"
      :stale="stale"
      :refreshing="refreshing"
      :credentials-configured="credentialsConfigured"
      :remote-access-enabled="remoteAccessEnabled"
      @navigate="navigate($event)"
      @open-qr="openQr"
      @copy="copyText"
      @toast="pushToast"
      @refresh="refresh"
    />
    <PlayApp
      v-else-if="currentRoute === 'play' || gate.view === 'play'"
      @streaming-change="playStreaming = $event"
    />
    <DevicesView :is-native="isNative" v-else-if="currentRoute === 'devices'" :status="stale ? undefined : status" @toast="pushToast" @refresh="refresh" />
    <AppsView v-else-if="currentRoute === 'apps'" :is-native="isNative" :status="stale ? undefined : status" @toast="pushToast" @refresh="refresh" />
    <SettingsView
      v-else-if="isSettings(currentRoute)"
      :initial-group="repairGroup"
      :network="currentRoute === 'network'"
      :sessions="stale ? [] : status?.activeSessions ?? []"
      @dirty="settingsDirty = $event"
      :is-native="isNative"
      :credentials-configured="credentialsConfigured"
      :admin-username="status?.adminUsername || auth?.adminUsername || ''"
      :remote-access-enabled="remoteAccessEnabled"
      @navigate="navigate($event)"
      @credentials-updated="onCredentialsUpdated"
      @toast="pushToast"
    />
    <DiagnosticsView @repair="openRepair" @logs="navigate('logs')" v-else-if="currentRoute === 'diagnostics'" :is-native="isNative" @toast="pushToast" />
    <LogsView v-else-if="currentRoute === 'logs'" :is-native="isNative" :can-sign-out="canSignOut" @copy="copyText" @sign-out="onSignOut" @toast="pushToast" />
  </AppShell>

  <ConfirmModal :open="!!leaveTarget" :title="t('prefs.leaveTitle')" :body="t('prefs.leaveBody')"
    :confirm-label="t('prefs.leave')" danger @cancel="leaveTarget = undefined" @confirm="confirmLeave" />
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
