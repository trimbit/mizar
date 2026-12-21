<script setup lang="ts">
import { computed, onBeforeUnmount, onMounted, ref } from 'vue';
import { useI18n } from 'vue-i18n';
import {
  Activity,
  ArrowRight,
  Copy,
  Layers,
  MonitorPlay,
  Network,
  PowerOff,
  QrCode,
  RefreshCw,
  SlidersHorizontal,
  Smartphone,
} from 'lucide-vue-next';
import StatusPill from '../components/StatusPill.vue';
import ConfirmModal from '../components/ConfirmModal.vue';
import { api, type DoctorReport, type HostEndpoint, type ServerStatus } from '../lib/api';
import type { AdminRouteName } from '../lib/router';
import { formatUptime, sortEndpoints } from '../lib/validators';

const props = defineProps<{
  locale: 'zh' | 'en';
  nativeEndpoints: HostEndpoint[];
  credentialsConfigured: boolean;
  remoteAccessEnabled: boolean;
}>();

const emit = defineEmits<{
  (e: 'navigate', route: AdminRouteName): void;
  (e: 'open-play'): void;
  (e: 'open-qr', url?: string): void;
  (e: 'copy', text: string): void;
  (e: 'toast', payload: { tone: 'ok' | 'danger' | 'info'; message: string }): void;
  (e: 'status-update', status: ServerStatus): void;
}>();

const { t } = useI18n();
const status = ref<ServerStatus | null>(null);
const doctor = ref<DoctorReport | null>(null);
const loading = ref(true);
const confirmDisconnect = ref(false);
const disconnecting = ref(false);
let timer: number | null = null;

const mergedEndpoints = computed<HostEndpoint[]>(() => {
  const map = new Map<string, HostEndpoint>();
  for (const ep of [...(status.value?.endpoints || []), ...props.nativeEndpoints]) {
    if (!ep?.address) continue;
    const key = ep.address;
    if (!map.has(key)) map.set(key, ep);
  }
  return sortEndpoints(Array.from(map.values()));
});

const sessions = computed(() => status.value?.activeSessions || []);
const isStreaming = computed(() => sessions.value.length > 0);

const healthSummary = computed(() => {
  const checks = doctor.value?.checks || [];
  let pass = 0;
  let warn = 0;
  let fail = 0;
  for (const c of checks) {
    if (c.status === 'pass') pass++;
    else if (c.status === 'warn') warn++;
    else fail++;
  }
  return { total: checks.length, pass, warn, fail };
});

function endpointBadge(kind?: string): string {
  const k = String(kind ?? '').toLowerCase();
  if (k === 'tailscale') return t('overview.endpointTailscale');
  if (k === 'vpn' || k === 'mesh') return t('overview.endpointVpn');
  if (k === 'loopback' || k === 'localhost') return t('overview.endpointLocal');
  if (k === 'wan' || k === 'external') return t('overview.endpointWan');
  return t('overview.endpointLan');
}

async function refresh() {
  try {
    const [st, dr] = await Promise.all([
      api.getStatus(),
      api.getDoctor().catch(() => null),
    ]);
    status.value = st;
    if (dr) doctor.value = dr;
    emit('status-update', st);
  } catch (err) {
    emit('toast', { tone: 'danger', message: err instanceof Error ? err.message : t('common.unknownError') });
  } finally {
    loading.value = false;
  }
}

async function disconnectAll() {
  disconnecting.value = true;
  try {
    const res = await api.disconnectAllSessions();
    confirmDisconnect.value = false;
    emit('toast', {
      tone: 'ok',
      message: t('overview.disconnectedToast', { count: res?.disconnected ?? sessions.value.length }),
    });
    await refresh();
  } catch (err) {
    emit('toast', { tone: 'danger', message: err instanceof Error ? err.message : t('common.unknownError') });
  } finally {
    disconnecting.value = false;
  }
}

onMounted(() => {
  refresh();
  timer = window.setInterval(refresh, 4000);
});

onBeforeUnmount(() => {
  if (timer !== null) clearInterval(timer);
});
</script>

<template>
  <div class="mz-stack">
    <!-- Hero Status Card -->
    <section class="mz-hero">
      <div class="mz-hero-top">
        <div>
          <div class="mz-row" style="gap: 8px;">
            <StatusPill tone="hero" dot>
              {{ isStreaming ? t('status.streaming') : t('status.idle') }}
            </StatusPill>
            <StatusPill v-if="status" tone="hero">
              {{ status.hostManaged ? t('overview.hostManaged') : t('overview.standaloneMode') }}
            </StatusPill>
            <StatusPill :tone="remoteAccessEnabled ? 'ok' : 'warn'" dot>
              {{ remoteAccessEnabled ? t('overview.remoteAccessOn') : t('overview.remoteAccessOff') }}
            </StatusPill>
          </div>
          <h2 class="mz-hero-title">
            {{ status?.hostName || t('brand.name') }}
          </h2>
          <div class="mz-hero-meta tabular">
            <span>
              {{ isStreaming ? t('overview.heroStreaming', { count: sessions.length }) : t('overview.heroIdle') }}
            </span>
            <span v-if="status">·</span>
            <span v-if="status">
              {{ t('overview.heroSubtitle', { port: status.webPort, platform: status.platform || 'macos' }) }}
            </span>
            <span v-if="status?.version">· v{{ status.version }}</span>
          </div>
        </div>

        <div class="mz-hero-actions">
          <button type="button" class="mz-btn mz-btn-hero" @click="emit('open-play')">
            <MonitorPlay :size="16" />
            {{ t('overview.launchPlay') }}
          </button>
          <button type="button" class="mz-btn mz-btn-hero-ghost" :disabled="!remoteAccessEnabled" @click="emit('open-qr')">
            <QrCode :size="16" />
            {{ t('overview.showQr') }}
          </button>
          <button type="button" class="mz-btn mz-btn-hero-ghost mz-btn-icon" :title="t('common.refresh')" @click="refresh">
            <RefreshCw :size="15" :class="{ 'mz-spin': loading }" />
          </button>
        </div>
      </div>

      <div class="mz-hero-metrics tabular">
        <div>
          <div class="mz-hero-metric-label">{{ t('overview.metricUptime') }}</div>
          <div class="mz-hero-metric-val">{{ formatUptime(status?.uptimeSeconds, locale) }}</div>
        </div>
        <div>
          <div class="mz-hero-metric-label">{{ t('overview.metricSessions') }}</div>
          <div class="mz-hero-metric-val">{{ sessions.length }}</div>
        </div>
        <div>
          <div class="mz-hero-metric-label">{{ t('overview.metricClients') }}</div>
          <div class="mz-hero-metric-val">{{ status?.pairedClientCount ?? '—' }}</div>
        </div>
        <div>
          <div class="mz-hero-metric-label">{{ t('overview.metricApps') }}</div>
          <div class="mz-hero-metric-val">{{ status?.appCount ?? '—' }}</div>
        </div>
        <div>
          <div class="mz-hero-metric-label">{{ t('overview.metricPorts') }}</div>
          <div class="mz-hero-metric-val" style="font-size: 15px; white-space: nowrap;">
            {{ status?.webPort ?? 47990 }} / {{ status?.rtspPort ?? 48010 }}
          </div>
        </div>
      </div>
    </section>

    <div class="mz-grid-2">
      <!-- Reachable Endpoints -->
      <section class="mz-card">
        <div class="mz-card-head">
          <div>
            <h3 class="mz-card-title">
              <Network :size="16" style="color: var(--mz-accent);" />
              {{ t('overview.endpointsTitle') }}
            </h3>
            <p class="mz-card-sub">{{ t('overview.endpointsSub') }}</p>
          </div>
        </div>

        <div v-if="!remoteAccessEnabled" class="mz-alert warn" style="margin-bottom: 12px; display: flex; align-items: center; justify-content: space-between; gap: 10px; flex-wrap: wrap;">
          <span style="font-size: 13px; line-height: 1.45;">{{ t(credentialsConfigured ? 'overview.remoteRestrictedNotice' : 'overview.remoteDisabledNotice') }}</span>
          <button type="button" class="mz-btn mz-btn-sm mz-btn-primary" @click="emit('navigate', 'settings')">
            {{ t('overview.enableRemoteBtn') }}
            <ArrowRight :size="13" />
          </button>
        </div>

        <div v-if="mergedEndpoints.length === 0" class="mz-empty">
          <Network :size="26" />
          <span>{{ t('overview.endpointsEmpty') }}</span>
        </div>

        <div v-else class="mz-stack-sm">
          <div v-for="ep in mergedEndpoints" :key="ep.address + ep.adminUrl" class="mz-list-item" style="flex-direction: column; align-items: stretch; gap: 10px;">
            <div style="min-width: 0;">
              <div class="mz-row" style="gap: 6px; margin-bottom: 4px;">
                <span style="font-weight: 620; font-size: 13.5px;">{{ ep.name || endpointBadge(ep.kind) }}</span>
                <StatusPill tone="info">{{ endpointBadge(ep.kind) }}</StatusPill>
                <StatusPill v-if="ep.isPrimary" tone="ok">{{ t('common.primary') }}</StatusPill>
              </div>
              <div class="mono tabular" style="font-size: 12.5px; color: var(--mz-text-secondary); white-space: nowrap; overflow: hidden; text-overflow: ellipsis;">
                {{ ep.address }}
              </div>
            </div>

            <div v-if="remoteAccessEnabled" class="mz-row" style="gap: 6px;">
              <button type="button" class="mz-btn mz-btn-sm" @click="emit('copy', ep.playUrl)">
                <Copy :size="13" />
                {{ t('overview.copyPlay') }}
              </button>
              <button type="button" class="mz-btn mz-btn-sm" @click="emit('copy', ep.adminUrl)">
                <Copy :size="13" />
                {{ t('overview.copyAdmin') }}
              </button>
              <button type="button" class="mz-btn mz-btn-sm mz-btn-icon" :title="t('common.qrCode')" @click="emit('open-qr', ep.playUrl)">
                <QrCode :size="14" />
              </button>
            </div>
          </div>
        </div>
      </section>

      <!-- Active Sessions -->
      <section class="mz-card">
        <div class="mz-card-head">
          <div>
            <h3 class="mz-card-title">
              <MonitorPlay :size="16" style="color: var(--mz-accent);" />
              {{ t('overview.activeSessionsTitle') }}
            </h3>
            <p class="mz-card-sub">{{ t('overview.activeSessionsSub') }}</p>
          </div>
          <button
            v-if="sessions.length > 0"
            type="button"
            class="mz-btn mz-btn-danger mz-btn-sm"
            @click="confirmDisconnect = true"
          >
            <PowerOff :size="14" />
            {{ t('overview.disconnectAll') }}
          </button>
        </div>

        <div v-if="sessions.length === 0" class="mz-empty">
          <MonitorPlay :size="26" />
          <span>{{ t('overview.noSessions') }}</span>
        </div>

        <div v-else class="mz-stack-sm">
          <div v-for="s in sessions" :key="s.id" class="mz-list-item">
            <div style="min-width: 0; flex: 1;">
              <div class="mz-row" style="gap: 8px; margin-bottom: 3px;">
                <span style="font-weight: 620;">{{ s.clientName || s.id }}</span>
                <StatusPill tone="info">{{ s.type || 'stream' }}</StatusPill>
              </div>
              <div class="mz-hint tabular">
                <span v-if="s.appName">{{ s.appName }} · </span>
                <span v-if="s.width && s.height">{{ s.width }}×{{ s.height }}</span>
                <span v-if="s.fps"> @ {{ s.fps }} FPS</span>
              </div>
            </div>
            <StatusPill tone="ok" dot>{{ t('status.streaming') }}</StatusPill>
          </div>
        </div>
      </section>
    </div>

    <div class="mz-grid-2">
      <!-- Health Summary -->
      <section class="mz-card">
        <div class="mz-card-head">
          <div>
            <h3 class="mz-card-title">
              <Activity :size="16" style="color: var(--mz-accent);" />
              {{ t('overview.healthTitle') }}
            </h3>
            <p class="mz-card-sub">{{ t('overview.healthSub') }}</p>
          </div>
          <button type="button" class="mz-btn mz-btn-sm" @click="emit('navigate', 'diagnostics')">
            {{ t('overview.viewDiagnostics') }}
            <ArrowRight :size="14" />
          </button>
        </div>

        <div class="mz-row" style="gap: 10px;">
          <StatusPill v-if="healthSummary.total === 0" tone="neutral">{{ t('common.loading') }}</StatusPill>
          <template v-else-if="healthSummary.fail === 0 && healthSummary.warn === 0">
            <StatusPill tone="ok" dot>{{ t('overview.healthAllGood', { total: healthSummary.total }) }}</StatusPill>
          </template>
          <template v-else>
            <StatusPill v-if="healthSummary.fail > 0" tone="fail" dot>{{ t('diagnostics.summaryFail', { count: healthSummary.fail }) }}</StatusPill>
            <StatusPill v-if="healthSummary.warn > 0" tone="warn" dot>{{ t('diagnostics.summaryWarn', { count: healthSummary.warn }) }}</StatusPill>
            <StatusPill tone="ok">{{ t('diagnostics.summaryPass', { count: healthSummary.pass }) }}</StatusPill>
          </template>
        </div>
      </section>

      <!-- Quick Actions -->
      <section class="mz-card">
        <div class="mz-card-head">
          <div>
            <h3 class="mz-card-title">{{ t('overview.devicesTitle') }}</h3>
            <p class="mz-card-sub">{{ t('overview.devicesSub') }}</p>
          </div>
        </div>

        <div class="mz-row" style="gap: 8px;">
          <button type="button" class="mz-btn" @click="emit('navigate', 'devices')">
            <Smartphone :size="15" />
            {{ t('overview.goPair') }}
          </button>
          <button type="button" class="mz-btn" @click="emit('navigate', 'apps')">
            <Layers :size="15" />
            {{ t('overview.goApps') }}
          </button>
          <button type="button" class="mz-btn" @click="emit('navigate', 'settings')">
            <SlidersHorizontal :size="15" />
            {{ t('overview.goPresets') }}
          </button>
        </div>
      </section>
    </div>

    <ConfirmModal
      :open="confirmDisconnect"
      :title="t('overview.disconnectConfirmTitle')"
      :body="t('overview.disconnectConfirmBody')"
      :confirm-label="t('overview.disconnectAll')"
      :busy="disconnecting"
      danger
      @confirm="disconnectAll"
      @cancel="confirmDisconnect = false"
    />
  </div>
</template>
