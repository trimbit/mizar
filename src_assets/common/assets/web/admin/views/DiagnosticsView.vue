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
  Network,
  PackageOpen,
} from 'lucide-vue-next';
import PageTabs from '../../PageTabs.vue';
import StatusPill from '../components/StatusPill.vue';
import { api, type DoctorReport } from '../lib/api';
import { formatDoctorTimestamp, localizeDoctorCheck } from '../lib/doctorLocale';
import { errorText } from '../lib/errorText';
import { mizarBridge, type NormalizedPermissions } from '../lib/mizarBridge';
import type { PageTarget } from '../lib/router';
import { usePageTab } from '../lib/usePageTab';

const props = defineProps<{
  target?: PageTarget;
  isNative: boolean;
}>();

const emit = defineEmits<{
  (e: 'repair', group: string): void;
  (e: 'logs'): void;
  (e: 'toast', payload: { tone: 'ok' | 'danger' | 'info'; message: string }): void;
}>();

const { t, locale } = useI18n();
const { tabs, tab } = usePageTab(() => 'diagnostics', () => props.target);
const permissions = ref<NormalizedPermissions | null>(null);
const doctor = ref<DoctorReport | null>(null);
const loadingDoctor = ref(false);
const failed = ref(false);
const showPassed = ref(false);
const network = computed(() => doctor.value?.network);
const networkFacts = computed(() => {
  const net = network.value;
  if (!net) return [];
  const { stun, turn, authenticated, udpRange } = net.ice;
  const kinds: Record<string, string> = {
    lan: t('diagnostics.lan'), loopback: t('diagnostics.local'),
    tailscale: t('overview.endpointTailscale'), vpn: t('overview.endpointVpn'), ipv6: 'IPv6',
  };
  return [
    ...net.interfaces.map((ep) => ({ label: kinds[ep.kind] ?? ep.kind, hint: ep.name, value: ep.address })),
    { label: t('diagnostics.bind'), hint: '', value: net.bind },
    { label: t('diagnostics.iceServers'), hint: turn ? t('diagnostics.turnAuth', { count: authenticated }) : '', value: `STUN ${stun} · TURN ${turn}` },
    { label: t('diagnostics.udpRange'), hint: '',
      value: udpRange === 'auto' ? t('diagnostics.autoRange') : udpRange === 'invalid' ? t('diagnostics.invalidRange') : udpRange },
  ];
});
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
    emit('toast', { tone: 'danger', message: errorText(err, t) });
  }
}

function refresh() {
  void refreshPermissions();
  void runDoctor();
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
    emit('toast', { tone: 'danger', message: errorText(err, t) });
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
    emit('toast', { tone: 'danger', message: errorText(err, t) });
  } finally {
    exporting.value = false;
  }
}

onMounted(refresh);
</script>

<template>
  <div class="mz-stack">
    <PageTabs v-model="tab" :tabs="tabs" :label="t('tabs.label')">
      <button type="button" class="mz-btn mz-btn-sm mz-btn-icon" :title="t('diagnostics.runDoctor')" :disabled="loadingDoctor" @click="refresh">
        <RefreshCw :size="14" :class="{ 'mz-spin': loadingDoctor }" />
      </button>
    </PageTabs>
    <!-- System Doctor -->
    <section v-if="tab === 'doctor'" class="mz-card">
      <div class="mz-card-head">
        <div>
          <h2 class="mz-card-title">
            <Activity :size="16" />
            {{ t('tabs.doctor') }}
          </h2>
          <p class="mz-card-sub">{{ t('diagnostics.doctorSub') }}</p>
        </div>
        <div class="mz-row" style="gap: 8px;">
          <StatusPill v-if="doctorCounts.pass > 0" tone="ok">{{ t('diagnostics.summaryPass', { count: doctorCounts.pass }) }}</StatusPill>
          <StatusPill v-if="doctorCounts.warn > 0" tone="warn">{{ t('diagnostics.summaryWarn', { count: doctorCounts.warn }) }}</StatusPill>
          <StatusPill v-if="doctorCounts.fail > 0" tone="fail">{{ t('diagnostics.summaryFail', { count: doctorCounts.fail }) }}</StatusPill>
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

      <div v-else>
        <div v-for="check in visibleChecks" :key="check.id" class="mz-form-row">
          <div class="mz-form-row-meta">
            <div class="mz-form-row-label">
              <span class="mz-label">{{ check.title }}</span>
              <StatusPill :tone="check.status === 'pass' ? 'ok' : check.status" dot>{{ t(`status.${check.status}`) }}</StatusPill>
            </div>
            <div class="mz-hint">{{ check.detail }}</div>
            <div v-if="check.remediation && check.status !== 'pass'" class="mz-hint remedy">
              <strong>{{ t('diagnostics.remediation') }}</strong> {{ check.remediation }}
            </div>
          </div>
          <button v-if="check.status !== 'pass' && (isNative || !check.id.startsWith('permissions.'))"
            type="button" class="mz-btn mz-btn-sm" @click="repair(check.id)">
            {{ t(repairLabel(check.id)) }}
          </button>
        </div>
        <button v-if="doctorCounts.pass" type="button" class="mz-btn mz-btn-sm passed"
          :aria-expanded="showPassed" @click="showPassed = !showPassed">
          {{ t(showPassed ? 'diagnostics.hidePass' : 'diagnostics.showPass', { count: doctorCounts.pass }) }}
        </button>
      </div>

      <div v-if="doctor?.generatedAt" class="mz-hint" style="margin-top: 12px; text-align: right;">
        {{ t('diagnostics.lastChecked', { time: formattedCheckedAt }) }}
      </div>
    </section>
    <section v-else-if="tab === 'network'" class="mz-card">
      <div class="mz-card-head">
        <div>
          <h2 class="mz-card-title"><Network :size="16" />{{ t('tabs.network') }}</h2>
          <p class="mz-card-sub">{{ t('diagnostics.networkScope') }}</p>
        </div>
      </div>
      <div v-if="!network" class="mz-hint">{{ t(loadingDoctor ? 'common.loading' : 'diagnostics.unavailable') }}</div>
      <template v-else>
        <div v-for="fact in networkFacts" :key="fact.label + fact.value" class="mz-form-row short">
          <div class="mz-form-row-meta">
            <div class="mz-label">{{ fact.label }}</div>
            <div v-if="fact.hint" class="mz-hint">{{ fact.hint }}</div>
          </div>
          <span class="fact tabular">{{ fact.value }}</span>
        </div>
        <div v-for="item in network.listeners" :key="item.service" class="mz-form-row short">
          <div class="mz-form-row-meta">
            <div class="mz-label">{{ t('diagnostics.' + item.service) }}</div>
            <div class="mz-hint tabular">{{ item.addresses.join(' · ') || '—' }}</div>
          </div>
          <span class="fact tabular">{{ item.transport }} {{ item.port }}</span>
          <StatusPill class="listener-state" :tone="item.state === 'bound' ? 'ok' : item.state === 'missing' ? 'warn' : 'neutral'">
            {{ t('diagnostics.' + (item.state === 'bound' && item.transport === 'TCP' ? 'listening' : item.state)) }}
          </StatusPill>
        </div>
      </template>
    </section>

    <!-- macOS TCC Permissions (native only) -->
    <section v-else-if="tab === 'permissions'" class="mz-card">
      <div class="mz-card-head">
        <div>
          <h2 class="mz-card-title">
            <ShieldCheck :size="16" />
            {{ t('tabs.permissions') }}
          </h2>
          <p class="mz-card-sub">{{ t('diagnostics.permissionsSub') }}</p>
        </div>
      </div>

      <div v-for="perm in permCards" :id="'permission-' + perm.kind" :key="perm.kind" class="mz-form-row">
        <div class="mz-form-row-meta">
          <div class="mz-form-row-label">
            <component :is="perm.icon" :size="15" />
            <span class="mz-label">{{ perm.title }}</span>
            <StatusPill :tone="perm.status === 'granted' ? 'ok' : perm.status === 'denied' ? 'warn' : 'neutral'" dot>
              {{ t(`status.${perm.status}`) }}
            </StatusPill>
          </div>
          <div class="mz-hint">{{ perm.desc }}</div>
        </div>
        <div class="mz-row">
          <button v-if="perm.status !== 'granted'" type="button" class="mz-btn mz-btn-primary mz-btn-sm" @click="requestPerm(perm.kind)">
            {{ t('diagnostics.requestBtn') }}
          </button>
          <button type="button" class="mz-btn mz-btn-sm" @click="openPermSettings(perm.kind)">
            <ExternalLink :size="13" />
            {{ t('diagnostics.openSettingsBtn') }}
          </button>
        </div>
      </div>
    </section>

    <!-- Redacted Diagnostics Export -->
    <section v-else class="mz-card">
      <div class="mz-card-head export">
        <div>
          <h2 class="mz-card-title"><PackageOpen :size="16" />{{ t('tabs.export') }}</h2>
          <p class="mz-card-sub">{{ t('diagnostics.exportSub') }}</p>
        </div>
        <button type="button" class="mz-btn mz-btn-primary mz-btn-sm" :disabled="exporting" @click="exportBundle">
          <Download :size="14" />
          {{ exporting ? t('diagnostics.exporting') : t('diagnostics.exportBtn') }}
        </button>
      </div>
    </section>

  </div>
</template>

<style scoped>
.fact { text-align: right; overflow-wrap: anywhere; }
.listener-state { min-width: 76px; justify-content: center; }
.remedy { color: var(--mz-warn-text); }
.passed { margin-top: 12px; }
.export { margin: 0; flex-wrap: nowrap; }
</style>
