<script setup lang="ts">
import { computed, nextTick, onBeforeUnmount, onMounted, ref, watch } from 'vue';
import { useI18n } from 'vue-i18n';
import {
  ChevronDown,
  ChevronUp,
  Copy,
  Download, Pause, Play,
  LogOut,
  Power,
  RefreshCw,
  RotateCcw,
  RotateCw,
  ScrollText,
  Search,
} from 'lucide-vue-next';
import ConfirmModal from '../components/ConfirmModal.vue';
import HistoryPanel from '../components/HistoryPanel.vue';
import ToggleSwitch from '../components/ToggleSwitch.vue';
import { api, type ActiveSession } from '../lib/api';
import { mizarBridge } from '../lib/mizarBridge';
import { filterLogs, parseLogPayload, type LogLevel, type ParsedLogLine } from '../lib/validators';

const props = defineProps<{
  isNative: boolean;
  canSignOut: boolean;
  activeSessions: ActiveSession[];
}>();

const emit = defineEmits<{
  (e: 'copy', text: string): void;
  (e: 'sign-out'): void;
  (e: 'toast', payload: { tone: 'ok' | 'danger' | 'info'; message: string }): void;
}>();

const { t } = useI18n();
const rawLines = ref<ParsedLogLine[]>([]);
const logPath = ref('');
const tailCount = ref(300);
const autoRefresh = ref(true);
const levelFilter = ref<'ALL' | LogLevel>('ALL');
const query = ref('');
const loading = ref(false);
const viewer = ref<HTMLDivElement>();
const following = ref(true);
const exporting = ref(false);
const redacted = ref(false);
const moduleFilter = ref('');
const sessionFilter = ref('');
const from = ref('');
const until = ref('');
const invalidTime = computed(() => !!(from.value && until.value && from.value > until.value));
const modules = computed(() => [...new Set(rawLines.value.map((l) => l.module).concat(moduleFilter.value).filter(Boolean))].sort());
const sessions = computed(() => [...new Set(rawLines.value.map((l) => l.session).concat(sessionFilter.value).filter(Boolean))]);
let requestId = 0;
const activeHitIndex = ref(-1);

const confirmRestart = ref(false);
const confirmQuit = ref(false);
const confirmResetDisplay = ref(false);
const busyAction = ref(false);
let timer: number | null = null;

const filtered = computed(() => filterLogs(rawLines.value, levelFilter.value, query.value, {
  module: moduleFilter.value, session: sessionFilter.value, from: from.value, until: until.value,
}));
function showSession(id: string) {
  following.value = false;
  if (viewer.value) viewer.value.scrollTop = 0;
  clearFilters();
  sessionFilter.value = id;
  tailCount.value = 2000;
  void fetchLogs();
  viewer.value?.scrollIntoView({ block: 'center' });
}
function clearFilters() {
  query.value = moduleFilter.value = sessionFilter.value = from.value = until.value = '';
  levelFilter.value = 'ALL';
}
function scrollToEnd() {
  if (viewer.value && following.value) viewer.value.scrollTop = viewer.value.scrollHeight;
}
watch([levelFilter, query, moduleFilter, sessionFilter, from, until], () => {
  activeHitIndex.value = -1;
  nextTick(scrollToEnd);
});
function toggleFollow() {
  following.value = !following.value;
  if (following.value) fetchLogs();
}
async function exportFiltered() {
  if (!redacted.value || exporting.value || !filtered.value.length) return;
  exporting.value = true;
  try {
    const result = await mizarBridge.exportDiagnostics(filtered.value.map((l) => l.raw).join('\n'), 'mizar-logs.txt');
    if (result.saved) emit('toast', { tone: 'ok', message: t('logs.exported') });
  } catch (error) {
    emit('toast', { tone: 'danger', message: error instanceof Error ? error.message : t('common.unknownError') });
  } finally {
    exporting.value = false;
  }
}

const issueIndices = computed(() =>
  filtered.value
    .map((line, pos) => (line.level === 'ERROR' || line.level === 'WARN' ? pos : -1))
    .filter((pos) => pos >= 0),
);

async function fetchLogs(automatic = false) {
  if (automatic && (loading.value || !following.value || document.hidden)) return;
  const id = ++requestId;
  loading.value = true;
  try {
    const res = await api.getLogs(tailCount.value);
    if (id !== requestId || (automatic && !following.value)) return;
    redacted.value = typeof res !== 'string' && res.redacted === true;
    const parsed = parseLogPayload(res);
    activeHitIndex.value = -1;
    rawLines.value = parsed.lines;
    logPath.value = parsed.logPath;
    await nextTick();
    if (id === requestId) scrollToEnd();
  } catch (err) {
    if (id !== requestId) return;
    if (automatic) following.value = false;
    emit('toast', { tone: 'danger', message: err instanceof Error ? err.message : t('common.unknownError') });
  } finally {
    if (id === requestId) loading.value = false;
  }
}

function jumpIssue(dir: 'prev' | 'next') {
  const hits = issueIndices.value;
  if (hits.length === 0) return;
  following.value = false;
  if (dir === 'next') {
    const next = hits.find((i) => i > activeHitIndex.value);
    activeHitIndex.value = next !== undefined ? next : hits[0];
  } else {
    const prev = [...hits].reverse().find((i) => i < activeHitIndex.value);
    activeHitIndex.value = prev !== undefined ? prev : hits[hits.length - 1];
  }
  nextTick(() => {
    const el = document.querySelector(`[data-log-pos="${activeHitIndex.value}"]`);
    el?.scrollIntoView({ block: 'center', behavior: 'smooth' });
  });
}

function copyFiltered() {
  emit('copy', filtered.value.map((l) => l.raw).join('\n'));
}

async function resetDisplay() {
  busyAction.value = true;
  try {
    await api.resetDisplayPersistence();
    emit('toast', { tone: 'ok', message: t('logs.resetDisplayDone') });
  } catch (err) {
    emit('toast', { tone: 'danger', message: err instanceof Error ? err.message : t('common.unknownError') });
  } finally {
    confirmResetDisplay.value = false;
    busyAction.value = false;
  }
}

async function runRestart() {
  busyAction.value = true;
  try {
    emit('toast', { tone: 'info', message: t('logs.restartDone') });
    confirmRestart.value = false;
    if (props.isNative && (await mizarBridge.restartEngine())) return;
    await api.restart();
  } finally {
    busyAction.value = false;
  }
}

async function runQuit() {
  busyAction.value = true;
  try {
    confirmQuit.value = false;
    if (props.isNative && (await mizarBridge.quitApp())) return;
    await api.shutdown();
  } finally {
    busyAction.value = false;
  }
}

function syncTimer() {
  if (timer !== null) {
    clearInterval(timer);
    timer = null;
  }
  if (autoRefresh.value) {
    timer = window.setInterval(() => fetchLogs(true), 4000);
  }
}

onMounted(() => {
  fetchLogs();
  syncTimer();
});

onBeforeUnmount(() => {
  ++requestId;
  if (timer !== null) clearInterval(timer);
});
</script>

<template>
  <div class="mz-stack">
    <section class="mz-card">
      <div class="mz-card-head">
        <div>
          <h2 class="mz-card-title">
            <ScrollText :size="16" style="color: var(--mz-accent);" />
            {{ t('logs.title') }}
          </h2>
          <p class="mz-card-sub">{{ t('logs.subtitle') }}</p>
        </div>

        <div class="mz-row" style="gap: 10px;">
          <label class="mz-row" style="gap: 6px; font-size: 12.5px; color: var(--mz-text-secondary);">
            <span>{{ t('logs.autoRefresh') }}</span>
            <ToggleSwitch v-model="autoRefresh" @update:model-value="syncTimer" />
          </label>
          <select v-model.number="tailCount" class="mz-select tabular" style="width: 104px; padding: 5px 8px;" @change="fetchLogs()">
            <option :value="100">100</option>
            <option :value="300">300</option>
            <option :value="800">800</option>
            <option :value="2000">2000</option>
          </select>
          <button type="button" class="mz-btn mz-btn-sm" :disabled="loading" @click="fetchLogs()">
            <RefreshCw :size="14" :class="{ 'mz-spin': loading }" />
            {{ t('common.refresh') }}
          </button>
        </div>
      </div>

      <div class="mz-row-between" style="margin-bottom: 12px; gap: 10px;">
        <div class="mz-seg">
          <button v-for="lvl in (['ALL', 'ERROR', 'WARN', 'INFO', 'DEBUG'] as const)" :key="lvl" type="button" class="mz-seg-btn" :class="{ active: levelFilter === lvl }" @click="levelFilter = lvl; activeHitIndex = -1">
            {{ lvl === 'ALL' ? t('logs.filterAll') : lvl }}
          </button>
        </div>

        <div class="mz-row" style="flex: 1; justify-content: flex-end; min-width: 240px;">
          <div class="mz-input-group" style="max-width: 280px; width: 100%;">
            <Search :size="14" style="color: var(--mz-text-muted);" />
            <input v-model="query" class="mz-input" style="padding: 6px 9px;" :placeholder="t('logs.searchPlaceholder')" />
          </div>
          <button type="button" class="mz-btn mz-btn-sm" :disabled="issueIndices.length === 0" :title="t('logs.prevIssue')" @click="jumpIssue('prev')">
            <ChevronUp :size="14" />
          </button>
          <button type="button" class="mz-btn mz-btn-sm" :disabled="issueIndices.length === 0" :title="t('logs.nextIssue')" @click="jumpIssue('next')">
            <ChevronDown :size="14" />
          </button>
          <button type="button" class="mz-btn mz-btn-sm" @click="copyFiltered">
            <Copy :size="13" />
            {{ t('logs.copyFiltered') }}
          </button>
        </div>
      </div>

      <div class="log-filters">
        <label>{{ t('logs.module') }}
          <select v-model="moduleFilter" class="mz-select">
            <option value="">{{ t('logs.allModules') }}</option>
            <option v-for="name in modules" :key="name">{{ name }}</option>
          </select>
        </label>
        <label>{{ t('logs.session') }}
          <select v-model="sessionFilter" class="mz-select">
            <option value="">{{ t('logs.allSessions') }}</option>
            <option v-for="id in sessions" :key="id">{{ id }}</option>
          </select>
        </label>
        <label>{{ t('logs.startTime') }}<input v-model="from" type="datetime-local" class="mz-input" /></label>
        <label>{{ t('logs.until') }}<input v-model="until" type="datetime-local" class="mz-input" /></label>
      </div>
      <div v-if="invalidTime" class="mz-hint" role="alert">{{ t('logs.invalidTime') }}</div>
      <div class="mz-row-between" style="margin: 10px 0">
        <div class="mz-row">
          <button type="button" class="mz-btn mz-btn-sm" @click="toggleFollow">
            <component :is="following ? Pause : Play" :size="13" />{{ t(following ? 'logs.pause' : 'logs.resume') }}
          </button>
          <span class="mz-hint tabular">{{ filtered.length }} / {{ rawLines.length }}</span>
          <button type="button" class="mz-btn mz-btn-sm mz-btn-ghost" @click="clearFilters">{{ t('logs.clearFilters') }}</button>
        </div>
        <button type="button" class="mz-btn mz-btn-sm" :disabled="!redacted || !filtered.length || exporting" @click="exportFiltered">
          <Download :size="13" />{{ t('logs.export') }}
        </button>
      </div>
      <div ref="viewer" class="mz-log-viewer" role="region" aria-label="Logs" tabindex="0"
        @wheel.passive="$event.deltaY < 0 && (following = false)"
        @touchmove.passive="following = false" @keydown.page-up="following = false" @keydown.home="following = false">
        <div v-if="filtered.length === 0" style="padding: 36px 16px; text-align: center; color: #8496af;">
          {{ t(sessionFilter ? 'logs.sessionEmpty' : 'logs.empty') }}
        </div>
        <div
          v-for="(line, pos) in filtered"
          :key="line.index"
          :data-log-pos="pos"
          class="mz-log-line"
          :class="[line.level, { 'active-hit': pos === activeHitIndex }]"
        >
          <span class="mz-log-ln tabular">{{ line.index + 1 }}</span>
          <span>{{ line.raw }}</span>
        </div>
      </div>

      <div v-if="logPath" class="mz-hint mono" style="margin-top: 8px; word-break: break-all;">
        {{ t('logs.logPath') }}: {{ logPath }}
      </div>
    </section>

    <HistoryPanel @toast="emit('toast', $event)" @session="showSession" />

    <!-- Maintenance Actions -->
    <section class="mz-card">
      <div class="mz-card-head">
        <div>
          <h3 class="mz-card-title">{{ t('logs.maintenanceTitle') }}</h3>
          <p class="mz-card-sub">{{ t('logs.maintenanceSub') }}</p>
        </div>
      </div>

      <div class="mz-stack-sm">
        <div class="mz-list-item">
          <div>
            <div style="font-weight: 620;">{{ t('logs.resetDisplay') }}</div>
            <div class="mz-hint">{{ t('logs.resetDisplayDesc') }}</div>
          </div>
          <button type="button" class="mz-btn mz-btn-sm" @click="confirmResetDisplay = true">
            <RotateCcw :size="14" />
            {{ t('common.reset') }}
          </button>
        </div>

        <div class="mz-list-item">
          <div>
            <div style="font-weight: 620;">{{ t('logs.restartEngine') }}</div>
            <div class="mz-hint">{{ t('logs.restartEngineDesc') }}</div>
          </div>
          <button type="button" class="mz-btn mz-btn-sm" @click="confirmRestart = true">
            <RotateCw :size="14" />
            {{ t('logs.restartEngine') }}
          </button>
        </div>

        <div v-if="isNative" class="mz-list-item">
          <div>
            <div style="font-weight: 620;">{{ t('logs.quitApp') }}</div>
            <div class="mz-hint">{{ t('logs.quitAppDesc') }}</div>
          </div>
          <button type="button" class="mz-btn mz-btn-danger mz-btn-sm" @click="confirmQuit = true">
            <Power :size="14" />
            {{ t('logs.quitApp') }}
          </button>
        </div>

        <div v-if="canSignOut" class="mz-list-item">
          <div>
            <div style="font-weight: 620;">{{ t('common.signOut') }}</div>
            <div class="mz-hint">{{ t('logs.signOutDesc') }}</div>
          </div>
          <button type="button" class="mz-btn mz-btn-danger mz-btn-sm" @click="emit('sign-out')">
            <LogOut :size="14" />
            {{ t('common.signOut') }}
          </button>
        </div>
      </div>
    </section>

    <ConfirmModal
      :open="confirmRestart"
      :title="t('logs.restartConfirmTitle')"
      :body="t('logs.restartConfirmBody')"
      :confirm-label="t('logs.restartEngine')"
      :busy="busyAction"
      :sessions="activeSessions"
      @confirm="runRestart"
      @cancel="confirmRestart = false"
    />

    <ConfirmModal
      :open="confirmQuit"
      :title="t('logs.quitConfirmTitle')"
      :body="t('logs.quitConfirmBody')"
      :confirm-label="t('logs.quitApp')"
      :busy="busyAction"
      :sessions="activeSessions"
      danger
      @confirm="runQuit"
      @cancel="confirmQuit = false"
    />

    <ConfirmModal
      :open="confirmResetDisplay"
      :title="t('logs.resetDisplayConfirmTitle')"
      :body="t('logs.resetDisplayConfirmBody')"
      :confirm-label="t('common.reset')"
      :busy="busyAction"
      :sessions="activeSessions"
      danger
      @confirm="resetDisplay"
      @cancel="confirmResetDisplay = false"
    />
  </div>
</template>

<style scoped>
.log-filters { display: grid; gap: 10px; grid-template-columns: repeat(auto-fit, minmax(min(100%, 195px), 1fr)); }
.log-filters label { min-width: 0; display: grid; gap: 5px; font-size: 12px; color: var(--mz-text-secondary); }
.log-filters :is(select, input) { width: 100%; min-width: 0; font-size: 12px; min-height: 34px; }
</style>
