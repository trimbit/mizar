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
  (e: 'toast', payload: { tone: 'ok' | 'danger' | 'info'; message: string }): void;
}>();

const { t, locale } = useI18n();
const permissions = ref<NormalizedPermissions | null>(null);
const doctor = ref<DoctorReport | null>(null);
const loadingDoctor = ref(true);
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
  loadingDoctor.value = true;
  try {
    doctor.value = await api.getDoctor();
  } catch (err) {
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

      <div v-if="!doctor?.checks?.length && !loadingDoctor" class="mz-empty">
        <Activity :size="26" />
        <span>{{ t('diagnostics.empty') }}</span>
      </div>

      <div v-else class="mz-stack-sm">
        <div v-for="check in localizedChecks" :key="check.id" class="mz-list-item" style="align-items: flex-start;">
          <div style="min-width: 0; flex: 1;">
            <div class="mz-row" style="gap: 8px; margin-bottom: 3px;">
              <StatusPill :tone="check.status === 'pass' ? 'ok' : check.status" dot>{{ t(`status.${check.status}`) }}</StatusPill>
              <span style="font-weight: 630;">{{ check.title }}</span>
              <span class="mz-pill neutral" style="font-size: 10.75px; padding: 1px 7px;">{{ check.category }}</span>
            </div>
            <div style="font-size: 13px; color: var(--mz-text-secondary);">{{ check.detail }}</div>
            <div v-if="check.remediation && check.status !== 'pass'" class="mz-hint" style="margin-top: 5px; color: var(--mz-warn);">
              <strong>{{ t('diagnostics.remediation') }}:</strong> {{ check.remediation }}
            </div>
          </div>
        </div>
      </div>

      <div v-if="doctor?.generatedAt" class="mz-hint" style="margin-top: 12px; text-align: right;">
        {{ t('diagnostics.lastChecked', { time: formattedCheckedAt }) }}
      </div>
    </section>
  </div>
</template>
