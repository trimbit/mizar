<script setup lang="ts">
import { computed, onMounted, ref } from 'vue';
import { useI18n } from 'vue-i18n';
import {
  Activity,
  Download,
  ExternalLink,
  RefreshCw,
  ShieldCheck,
  Volume2,
  Mic,
  Monitor,
  MousePointerClick,
} from 'lucide-vue-next';
import StatusPill from '../components/StatusPill.vue';
import { api, type DoctorReport } from '../lib/api';
import { formatDoctorTimestamp, localizeDoctorCheck } from '../lib/doctorLocale';
import { mizarBridge, type NormalizedPermissions } from '../lib/mizarBridge';

const props = defineProps<{
  isNative: boolean;
}>();

const emit = defineEmits<{
  (e: 'repair', group: string): void;
  (e: 'logs'): void;
  (e: 'toast', payload: { tone: 'ok' | 'danger' | 'info'; message: string }): void;
}>();

const { t, locale } = useI18n();
const permissions = ref<NormalizedPermissions | null>(null);
const doctor = ref<DoctorReport | null>(null);
const loadingDoctor = ref(false);
const failed = ref(false);
const showPassed = ref(false);
const network = computed(() => doctor.value?.network);
const groups: Record<string, string> = {
  encoder: 'encoding', audio: 'audio', vdd: 'display', capture: 'display',
  network: 'network', security: 'security',
};
function repair(id: string) {
  const category = id.split('.')[0];
  if (category === 'permissions' && props.isNative) return openPermSettings('screenRecording');
  if (groups[category]) emit('repair', groups[category]);
  else emit('logs');
}
function repairLabel(id: string) {
  const category = id.split('.')[0];
  if (category === 'permissions' && props.isNative) return 'diagnostics.fixPerm';
  return groups[category] ? 'diagnostics.fix' : 'diagnostics.logLink';
}
const priority = { fail: 0, warn: 1, pass: 2 };
const visibleChecks = computed(() => localizedChecks.value
  .filter((c) => showPassed.value || c.status !== 'pass')
  .sort((a, b) => priority[a.status] - priority[b.status]));
const exporting = ref(false);

const permCards = computed(() => {
  if (!permissions.value) return [];
  return [
    {
      kind: 'screenRecording',
      title: t('diagnostics.permScreen'),
      desc: t('diagnostics.permScreenDesc'),
      status: permissions.value.screenRecording,
      icon: Monitor,
    },
    {
      kind: 'accessibility',
      title: t('diagnostics.permAccessibility'),
      desc: t('diagnostics.permAccessibilityDesc'),
      status: permissions.value.accessibility,
      icon: MousePointerClick,
    },
    {
      kind: 'systemAudio',
      title: t('diagnostics.permSystemAudio'),
      desc: t('diagnostics.permSystemAudioDesc'),
      status: permissions.value.systemAudio,
      icon: Volume2,
    },
    {
      kind: 'microphone',
      title: t('diagnostics.permMic'),
      desc: t('diagnostics.permMicDesc'),
      status: permissions.value.microphone,
      icon: Mic,
    },
  ];
});

const localizedChecks = computed(() =>
  (doctor.value?.checks || []).map((check) => localizeDoctorCheck(check, locale.value)),
);

const formattedCheckedAt = computed(() =>
  formatDoctorTimestamp(doctor.value?.generatedAt, locale.value),
);

const doctorCounts = computed(() => {
  const checks = doctor.value?.checks || [];
  let pass = 0;
  let warn = 0;
  let fail = 0;
  for (const c of checks) {
    if (c.status === 'pass') pass++;
    else if (c.status === 'warn') warn++;
    else fail++;
  }
  return { pass, warn, fail };
});

async function refreshPermissions() {
  if (!props.isNative) return;
  try {
    permissions.value = await mizarBridge.getPermissions();
  } catch (err) {
    emit('toast', { tone: 'danger', message: err instanceof Error ? err.message : t('common.unknownError') });
  }
}

async function requestPerm(kind: string) {
  await mizarBridge.requestPermission(kind);
  await refreshPermissions();
}

async function openPermSettings(kind: string) {
  await mizarBridge.openPermissionSettings(kind);
}

async function runDoctor() {
  if (loadingDoctor.value) return;
  loadingDoctor.value = true;
  failed.value = false;
  showPassed.value = false;
  doctor.value = null;
  try {
    const report = await api.getDoctor();
    if (!Array.isArray(report?.checks)) throw new Error(t('diagnostics.unavailable'));
    doctor.value = report;
  } catch (err) {
    failed.value = true;
    emit('toast', { tone: 'danger', message: err instanceof Error ? err.message : t('common.unknownError') });
  } finally {
    loadingDoctor.value = false;
  }
}

async function exportBundle() {
  exporting.value = true;
  try {
    const bundle = await api.getDiagnostics();
    const stamp = new Date().toISOString().replace(/[:.]/g, '-').slice(0, 19);
    const result = await mizarBridge.exportDiagnostics(bundle, `mizar-diagnostics-${stamp}.json`);
    if (result.saved) {
      emit('toast', {
        tone: 'ok',
        message: result.via === 'native' ? t('diagnostics.exportedNative') : t('diagnostics.exportedBrowser'),
      });
    } else {
      emit('toast', { tone: 'info', message: t('diagnostics.exportCancelled') });
    }
  } catch (err) {
    emit('toast', { tone: 'danger', message: err instanceof Error ? err.message : t('common.unknownError') });
  } finally {
    exporting.value = false;
  }
}

onMounted(() => {
  refreshPermissions();
  runDoctor();
});
</script>

<template>
  <div class="mz-stack">
    <!-- System Doctor -->
    <section class="mz-card">
      <div class="mz-card-head">
        <div>
          <h2 class="mz-card-title">
            <Activity :size="16" style="color: var(--mz-accent);" />
            {{ t('diagnostics.doctorTitle') }}
          </h2>
          <p class="mz-card-sub">{{ t('diagnostics.doctorSub') }}</p>
        </div>
        <div class="mz-row" style="gap: 8px;">
          <StatusPill v-if="doctorCounts.pass > 0" tone="ok">{{ t('diagnostics.summaryPass', { count: doctorCounts.pass }) }}</StatusPill>
          <StatusPill v-if="doctorCounts.warn > 0" tone="warn">{{ t('diagnostics.summaryWarn', { count: doctorCounts.warn }) }}</StatusPill>
          <StatusPill v-if="doctorCounts.fail > 0" tone="fail">{{ t('diagnostics.summaryFail', { count: doctorCounts.fail }) }}</StatusPill>
          <button type="button" class="mz-btn mz-btn-sm" :disabled="loadingDoctor" @click="runDoctor">
            <RefreshCw :size="14" :class="{ 'mz-spin': loadingDoctor }" />
            {{ t('diagnostics.runDoctor') }}
          </button>
        </div>
      </div>

      <div v-if="failed" role="alert" class="mz-row-between">
        {{ t('diagnostics.unavailable') }}
        <button type="button" class="mz-btn mz-btn-sm" @click="runDoctor">{{ t('common.retry') }}</button>
      </div>
      <div v-else-if="!doctor?.checks?.length && !loadingDoctor" class="mz-empty">
        <Activity :size="26" />
        <span>{{ t('diagnostics.empty') }}</span>
      </div>

      <div v-else class="mz-stack-sm">
        <div v-for="check in visibleChecks" :key="check.id" class="mz-list-item" style="align-items: flex-start;">
          <div style="min-width: 0; flex: 1;">
            <div class="mz-row" style="gap: 8px; margin-bottom: 3px;">
              <StatusPill :tone="check.status === 'pass' ? 'ok' : check.status" dot>{{ t(`status.${check.status}`) }}</StatusPill>
              <span style="font-weight: 630;">{{ check.title }}</span>
              <span class="mz-pill neutral" style="font-size: 10.75px; padding: 1px 7px;">{{ check.category }}</span>
            </div>
            <div style="font-size: 13px; color: var(--mz-text-secondary);">{{ check.detail }}</div>
            <div v-if="check.remediation && check.status !== 'pass'" class="mz-hint" style="margin-top: 5px; color: var(--mz-warn-text);">
              <strong>{{ t('diagnostics.remediation') }}:</strong> {{ check.remediation }}
            </div>
            <button v-if="check.status !== 'pass' && (isNative || !check.id.startsWith('permissions.'))"
              type="button" class="mz-btn mz-btn-sm" style="margin-top: 8px" @click="repair(check.id)">
              {{ t(repairLabel(check.id)) }}
            </button>
          </div>
        </div>
        <button v-if="doctorCounts.pass" type="button" class="mz-btn mz-btn-sm mz-btn-ghost"
          :aria-expanded="showPassed" @click="showPassed = !showPassed">
          {{ t(showPassed ? 'diagnostics.hidePass' : 'diagnostics.showPass', { count: doctorCounts.pass }) }}
        </button>
      </div>

      <div v-if="doctor?.generatedAt" class="mz-hint" style="margin-top: 12px; text-align: right;">
        {{ t('diagnostics.lastChecked', { time: formattedCheckedAt }) }}
      </div>
    </section>
    <section v-if="network" class="mz-card mz-stack-sm">
      <h2 class="mz-card-title">{{ t('diagnostics.networkTitle') }}</h2>
      <p class="mz-card-sub">{{ t('diagnostics.networkScope') }}</p>
      <div class="network-facts">
        <span>{{ t('diagnostics.bind') }} <code>{{ network.bind }}</code></span>
        <span>WebRTC · STUN {{ network.ice.stun }} · TURN {{ network.ice.turn }}
          <template v-if="network.ice.turn"> ({{ t('diagnostics.turnAuth', { count: network.ice.authenticated }) }})</template>
        </span>
        <span>UDP {{ network.ice.udpRange === 'auto' ? t('diagnostics.autoRange') :
          network.ice.udpRange === 'invalid' ? t('diagnostics.invalidRange') : network.ice.udpRange }}</span>
      </div>
      <details :open="network.listeners.some((l) => l.state === 'missing')">
        <summary>{{ t('diagnostics.networkDetail') }}</summary>
        <div class="network-facts">
          <span v-for="ep in network.interfaces" :key="ep.name + ep.address">
            {{ ep.name }} · {{ ep.kind === 'lan' ? t('diagnostics.lan') : ep.kind === 'loopback' ? t('diagnostics.local') : ep.kind.toUpperCase() }}
            <code>{{ ep.address }}</code>
          </span>
        </div>
        <div v-for="item in network.listeners" :key="item.service" class="listener">
          <span>{{ t('diagnostics.' + item.service) }}</span>
          <code>{{ item.transport }} {{ item.port }}</code>
          <code>{{ item.addresses.join(' · ') || '—' }}</code>
          <StatusPill :tone="item.state === 'bound' ? 'ok' : item.state === 'missing' ? 'warn' : 'neutral'">
            {{ t('diagnostics.' + (item.state === 'bound' && item.transport === 'TCP' ? 'listening' : item.state)) }}
          </StatusPill>
        </div>
      </details>
    </section>

    <!-- macOS TCC Permissions (native only) -->
    <section v-if="isNative" class="mz-card">
      <div class="mz-card-head">
        <div>
          <h2 class="mz-card-title">
            <ShieldCheck :size="16" style="color: var(--mz-accent);" />
            {{ t('diagnostics.permissionsTitle') }}
          </h2>
          <p class="mz-card-sub">{{ t('diagnostics.permissionsSub') }}</p>
        </div>
        <button type="button" class="mz-btn mz-btn-sm" @click="refreshPermissions">
          <RefreshCw :size="14" />
          {{ t('common.refresh') }}
        </button>
      </div>

      <div class="mz-grid-2">
        <div v-for="perm in permCards" :key="perm.kind" class="mz-list-item" style="align-items: flex-start;">
          <div style="min-width: 0; flex: 1;">
            <div class="mz-row" style="gap: 8px; margin-bottom: 4px;">
              <component :is="perm.icon" :size="16" style="color: var(--mz-accent);" />
              <span style="font-weight: 630;">{{ perm.title }}</span>
              <StatusPill :tone="perm.status === 'granted' ? 'ok' : perm.status === 'denied' ? 'warn' : 'neutral'" dot>
                {{ t(`status.${perm.status}`) }}
              </StatusPill>
            </div>
            <div class="mz-hint">{{ perm.desc }}</div>
          </div>

          <div class="mz-row" style="gap: 6px;">
            <button v-if="perm.status !== 'granted'" type="button" class="mz-btn mz-btn-primary mz-btn-sm" @click="requestPerm(perm.kind)">
              {{ t('diagnostics.requestBtn') }}
            </button>
            <button type="button" class="mz-btn mz-btn-sm" @click="openPermSettings(perm.kind)">
              <ExternalLink :size="13" />
              {{ t('diagnostics.openSettingsBtn') }}
            </button>
          </div>
        </div>
      </div>
    </section>

    <!-- Redacted Diagnostics Export -->
    <section class="mz-card">
      <div class="mz-row-between">
        <div style="max-width: 720px;">
          <h2 class="mz-card-title">
            <Download :size="16" style="color: var(--mz-accent);" />
            {{ t('diagnostics.exportTitle') }}
          </h2>
          <p class="mz-card-sub">{{ t('diagnostics.exportSub') }}</p>
        </div>
        <button type="button" class="mz-btn mz-btn-primary" :disabled="exporting" @click="exportBundle">
          <Download :size="15" />
          {{ exporting ? t('diagnostics.exporting') : t('diagnostics.exportBtn') }}
        </button>
      </div>
    </section>

  </div>
</template>

<style scoped>
.network-facts { display: flex; gap: 8px 16px; flex-wrap: wrap; padding-block: 8px; font-size: 13px; overflow-wrap: anywhere; }
.network-facts code { margin-left: 4px; }
summary { cursor: pointer; color: var(--mz-accent); font-weight: 560; font-size: 13px; }
.listener { display: grid; align-items: center; grid-template-columns: 1fr 100px 1fr auto; gap: 8px; padding: 8px 0; font-size: 13px; border-top: 1px solid var(--mz-border); overflow-wrap: anywhere; }
@media (max-width: 650px) { .listener { grid-template-columns: minmax(0, 1fr) auto; } }
</style>
