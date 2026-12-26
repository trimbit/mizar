<script setup lang="ts">
import { computed, onBeforeUnmount, onMounted, ref } from 'vue';
import { useI18n } from 'vue-i18n';
import {
  Activity, AppWindow, ArrowUpRight, CheckCircle2, ChevronDown, Clipboard, Ellipsis, Link2,
  Monitor, QrCode, RefreshCw, RotateCw, Router, Smartphone, TriangleAlert, Unplug,
} from 'lucide-vue-next';
import PageTabs from '../../PageTabs.vue';
import ConfirmModal from '../components/ConfirmModal.vue';
import HistoryPanel from '../components/HistoryPanel.vue';
import HostActivity from '../components/HostActivity.vue';
import SessionList from '../components/SessionList.vue';
import { api, type DoctorReport, type HostEndpoint, type ServerStatus } from '../lib/api';
import { errorText } from '../lib/errorText';
import { runHostPower } from '../lib/hostPower';
import type { Sample } from '../lib/metrics';
import type { AdminRouteName, PageTarget, RouteTarget } from '../lib/router';
import type { ToastInput } from '../lib/toasts';
import { usePageTab } from '../lib/usePageTab';
import { formatUptime, sortEndpoints } from '../lib/validators';

const props = defineProps<{
  target?: PageTarget;
  locale: 'zh' | 'en';
  endpoints: HostEndpoint[];
  credentialsConfigured: boolean;
  remoteAccessEnabled: boolean;
  status?: ServerStatus;
  samples: Sample[];
  stale: boolean;
  refreshing: boolean;
}>();
const emit = defineEmits<{
  (e: 'navigate', to: AdminRouteName | RouteTarget): void;
  (e: 'open-qr', url?: string): void;
  (e: 'copy', text: string): void;
  (e: 'toast', payload: ToastInput): void;
  (e: 'refresh'): void;
}>();
const { t } = useI18n();
const { tabs, tab } = usePageTab(() => 'overview', () => props.target);
const historyPanel = ref<InstanceType<typeof HistoryPanel>>();
const doctor = ref<DoctorReport>();
const checking = ref(false);
const pending = ref<'all' | 'restart'>();
const busy = ref(false);
const menu = ref<HTMLDetailsElement>();
const selected = ref('');
const endpoints = computed(() => sortEndpoints(props.endpoints));
const current = computed(() => endpoints.value.find((ep) => ep.address === selected.value) ?? endpoints.value[0]);
const sessions = computed(() => props.status?.activeSessions ?? []);
const problems = computed(() => doctor.value?.checks.filter((item) => item.status !== 'pass') ?? []);
const health = computed(() => {
  if (!doctor.value || props.stale) return t(checking.value ? 'live.checking' : 'live.healthUnknown');
  if (!problems.value.length) return t('live.healthOk');
  const fail = problems.value.filter((c) => c.status === 'fail').length;
  return t('overview.healthIssues', { fail, warn: problems.value.length - fail });
});
function kind(ep: HostEndpoint) {
  const k = ep.kind.toLowerCase();
  if (k === 'tailscale') return t('overview.endpointTailscale');
  if (k === 'vpn' || k === 'mesh') return t('overview.endpointVpn');
  if (k === 'loopback' || k === 'localhost') return t('live.localOnly');
  if (k === 'wan' || k === 'external') return t('overview.endpointWan');
  return t('overview.endpointLan');
}
let timer: number;
let request: AbortController | undefined;
async function diagnose() {
  if (checking.value || document.hidden) return;
  checking.value = true;
  request = new AbortController();
  const timeout = window.setTimeout(() => request?.abort(), 10000);
  try {
    const result = await api.getDoctor(request.signal);
    doctor.value = result.checks?.length ? result : undefined;
  } catch {
    doctor.value = undefined;
  } finally {
    window.clearTimeout(timeout);
    checking.value = false;
  }
}
function refresh() {
  emit('refresh');
  void historyPanel.value?.load();
  void diagnose();
}
onMounted(() => {
  void diagnose();
  timer = window.setInterval(diagnose, 30000);
  document.addEventListener('visibilitychange', diagnose);
});
onBeforeUnmount(() => {
  window.clearInterval(timer);
  request?.abort();
  document.removeEventListener('visibilitychange', diagnose);
});

function ask(action: 'all' | 'restart') {
  if (menu.value) menu.value.open = false;
  pending.value = action;
}
async function confirmAction() {
  if (busy.value || !pending.value) return;
  busy.value = true;
  try {
    if (pending.value === 'all') {
      const res = await api.disconnectAllSessions();
      emit('toast', { tone: 'ok', message: t('overview.disconnectedToast', { count: res.disconnected ?? 0 }) });
    } else {
      await runHostPower('restart', { t, toast: (toast) => emit('toast', toast), done: 'logs.restartDone', failed: 'logs.restartFailed' });
    }
  } catch (err) {
    emit('toast', { tone: 'danger', message: errorText(err, t) });
  } finally {
    busy.value = false;
    pending.value = undefined;
    emit('refresh');
  }
}
</script>

<template>
  <div class="mz-stack">
    <PageTabs v-model="tab" :tabs="tabs" :label="t('tabs.label')">
      <button class="mz-btn mz-btn-sm mz-btn-icon" :title="t('common.refresh')" :disabled="refreshing || historyPanel?.locked" @click="refresh"><RefreshCw :size="14" :class="{ 'mz-spin': refreshing }" /></button>
      <details ref="menu" class="actions" @keydown.esc="menu && (menu.open = false)" @focusout="e => { if (!menu?.contains(e.relatedTarget as Node)) menu?.removeAttribute('open') }">
        <summary class="mz-btn mz-btn-sm mz-btn-icon" :aria-label="t('live.more')" :title="t('live.more')"><Ellipsis :size="15" /></summary>
        <div class="mz-popover" @mousedown.prevent>
          <button v-if="sessions.length" class="mz-nav-item" :disabled="stale" @click="ask('all')"><Unplug :size="15" />{{ t('overview.disconnectAll') }}</button>
          <button class="mz-nav-item" :disabled="stale || !status" @click="ask('restart')"><RotateCw :size="15" />{{ t('live.restart') }}</button>
        </div>
      </details>
      <button class="mz-btn mz-btn-sm mz-btn-primary" @click="emit('navigate', { route: 'devices', tab: 'pair' })"><Smartphone :size="14" />{{ t('live.pair') }}</button>
    </PageTabs>
    <HistoryPanel v-if="tab === 'history'" ref="historyPanel" :target="target" @toast="emit('toast', $event)"
      @session="emit('navigate', { route: 'logs', tab: 'engine', session: $event })" />
    <div v-else-if="!status" class="mz-card">{{ t(stale ? 'live.failed' : 'live.waiting') }}</div>
    <template v-else>
      <section class="mz-card mast">
        <div class="machine"><Monitor :size="27" :stroke-width="1.65" /></div>
        <div class="identity">
          <div class="title">
            <h2>{{ status.hostName || 'Mizar' }}</h2>
            <span class="state" :class="{ offline: stale }"><i class="mz-dot" :class="stale ? 'danger' : 'ok'" />
              {{ t(stale ? 'nav.offline' : sessions.length ? 'live.online' : 'live.ready') }}
            </span>
          </div>
          <div class="metadata">{{ t('live.uptime', { time: formatUptime(status.uptimeSeconds, locale) }) }} · {{ t(remoteAccessEnabled ? 'overview.remoteAccessOn' : 'overview.remoteAccessOff') }}</div>
        </div>
      </section>

      <div v-if="problems.length || (!doctor && !checking)" class="mz-status-banner health">
        <span><TriangleAlert :size="15" />{{ health }}</span>
        <button class="mz-btn mz-btn-sm" @click="emit('navigate','diagnostics')">{{ t('overview.viewDiagnostics') }}<ArrowUpRight :size="13" /></button>
      </div>

      <SessionList v-if="sessions.length" :sessions="sessions" :samples="samples" :locale="locale" :stale="stale" @refresh="emit('refresh')" @toast="emit('toast', $event)" />
      <HostActivity id="host-activity" :samples="samples" :metrics="status.hostMetrics" :stale="stale" :class="{ after: !sessions.length }" />

      <section id="host-address" class="mz-card connection">
        <div class="mz-card-head">
          <h3 class="mz-card-title"><Router :size="16" />{{ t('live.access') }}</h3>
          <button v-if="current && remoteAccessEnabled" class="mz-btn mz-btn-sm" @click="emit('open-qr', current.playUrl)"><QrCode :size="15" />{{ t('overview.showQr') }}</button>
        </div>
        <template v-if="current">
          <div class="address-row">
            <label class="address">
              <span>{{ kind(current) }}</span>
              <strong class="tabular">{{ current.address }}</strong>
              <ChevronDown v-if="endpoints.length > 1" :size="15" />
              <select v-if="endpoints.length > 1" :value="current.address" :aria-label="t('live.select')" @change="selected = ($event.target as HTMLSelectElement).value">
                <option v-for="ep in endpoints" :key="ep.address" :value="ep.address">{{ kind(ep) }} · {{ ep.address }}</option>
              </select>
            </label>
            <button class="mz-btn mz-btn-sm" :title="t('live.copyIp')" @click="emit('copy', current.address)"><Clipboard :size="14" />Moonlight IP</button>
            <template v-if="remoteAccessEnabled || ['loopback','localhost'].includes(current.kind)">
              <button class="mz-btn mz-btn-sm" :title="current.playUrl" @click="emit('copy',current.playUrl)"><Link2 :size="14" />{{ t('live.playUrl') }}</button>
              <button class="mz-btn mz-btn-sm" :title="current.adminUrl" @click="emit('copy',current.adminUrl)"><Link2 :size="14" />{{ t('live.adminUrl') }}</button>
            </template>
          </div>
          <p v-if="remoteAccessEnabled" class="mz-card-sub">{{ t('live.addressHint') }}</p>
        </template>
        <p v-else class="mz-card-sub">{{ t('overview.endpointsEmpty') }}</p>
        <div v-if="!remoteAccessEnabled" class="remote">
          <span class="mz-card-sub">{{ t(credentialsConfigured ? 'overview.remoteRestrictedNotice' : 'overview.remoteDisabledNotice') }}</span>
          <button class="mz-btn mz-btn-sm" @click="emit('navigate','network')">{{ t('live.network') }}<ArrowUpRight :size="13" /></button>
        </div>
      </section>

      <div class="links">
        <button @click="emit('navigate','devices')"><Smartphone :size="15" />{{ t('live.devices', { count: status.pairedClientCount }) }}<ArrowUpRight :size="13" /></button>
        <button @click="emit('navigate','apps')"><AppWindow :size="15" />{{ t('live.apps', { count: status.appCount }) }}<ArrowUpRight :size="13" /></button>
        <button @click="emit('navigate','diagnostics')"><CheckCircle2 v-if="doctor && !problems.length && !stale" class="ok" :size="15" /><Activity v-else :size="15" />{{ health }}<ArrowUpRight :size="13" /></button>
      </div>
    </template>
    <ConfirmModal :open="!!pending" :title="t(pending === 'all' ? 'overview.disconnectConfirmTitle' : 'live.restartTitle')"
      :body="t(pending === 'all' ? 'overview.disconnectConfirmBody' : 'live.restartBody')"
      :confirm-label="t(pending === 'all' ? 'overview.disconnectAll' : 'live.restart')" :busy="busy" :sessions="sessions" danger @confirm="confirmAction" @cancel="pending = undefined" />
  </div>
</template>

<style scoped>
.mast, .title, .state, .address-row, .address, .remote, .links, .links button, .health span {
  display: flex; align-items: center; gap: 8px;
}
.mast { gap: 14px; }
.machine { width: 50px; height: 50px; display: grid; place-items: center; flex: none; color: var(--mz-accent); background: var(--mz-accent-soft); border-radius: 14px; }
.identity { min-width: 0; flex: 1; }
.title { flex-wrap: wrap; gap: 4px 14px; }
h2 { font-size: var(--mz-font-hero); font-weight: 600; letter-spacing: -.04em; margin: 0; overflow-wrap: anywhere; line-height: 1.35; }
.state { color: var(--mz-ok-text); font-weight: 500; font-size: var(--mz-font-note); }
.state.offline { color: var(--mz-danger-text); }
.metadata { color: var(--mz-text-muted); font-size: var(--mz-font-note); }
.actions { position: relative; }
.actions summary::-webkit-details-marker { display: none; }
.actions .mz-popover { position: absolute; right: 0; top: calc(100% + 6px); z-index: 4; width: max-content; min-width: 165px; }
.health { margin: 0; }
.mz-card-head { margin-bottom: 10px; }
.address-row { flex-wrap: wrap; }
.address { position: relative; padding: 8px 12px; background: var(--mz-surface-subtle); border: 1px solid var(--mz-border); border-radius: var(--mz-radius-sm); flex: 1; min-width: 205px; }
.address span { font-size: var(--mz-font-note); color: var(--mz-text-secondary); }
.address strong { font-weight: 500; font-size: var(--mz-font-title); overflow-wrap: anywhere; flex: 1; }
.address:focus-within { outline: 2px solid var(--mz-accent); }
.address select { position: absolute; inset: 0; width: 100%; opacity: 0; cursor: pointer; }
.remote { justify-content: space-between; flex-wrap: wrap; margin-top: 8px; }
.remote span { flex: 1; min-width: min(240px,100%); }
.connection p { margin-top: 9px; }
.after { order: 1; }
.links { order: 2; flex-wrap: wrap; justify-content: space-between; margin: -3px 0 0; }
.links button { padding: 7px 10px; cursor: pointer; border: 0; border-radius: 7px; background: transparent; color: var(--mz-text-secondary); font-size: var(--mz-font-note); }
.links button:hover { background: var(--mz-surface-active); }
.links button svg:last-child { color: var(--mz-text-muted); }
.ok { color: var(--mz-ok-text); }
@media (max-width: 700px) {
  .machine { display: none; }
  h2 { font-size: var(--mz-font-hero); }
  .metadata { font-size: var(--mz-font-note); }
  .address { flex-basis: 100%; }
}
@media (max-width: 520px) {
  .address-row { gap: 6px; }
  .address-row button { flex: 1; padding-inline: 6px; }
  .links { justify-content: start; gap: 2px; }
}
</style>
