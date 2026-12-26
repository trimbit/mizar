<script setup lang="ts">
import { computed, nextTick, onBeforeUnmount, onMounted, ref, watch } from 'vue';
import { useI18n } from 'vue-i18n';
import {
  ChevronDown,
  ChevronUp,
  Copy,
  Download,
  LogOut,
  Power,
  RefreshCw,
  RotateCcw,
  RotateCw,
  ScrollText,
  Wrench,
} from 'lucide-vue-next';
import PageTabs from '../../PageTabs.vue';
import ConfirmModal from '../components/ConfirmModal.vue';
import FilterChip from '../components/FilterChip.vue';
import ToggleSwitch from '../components/ToggleSwitch.vue';
import { api, type ActiveSession, type HistoryEntry } from '../lib/api';
import { errorText } from '../lib/errorText';
import { runHostPower } from '../lib/hostPower';
import { createLogFollower } from '../lib/logFollower';
import { mizarBridge } from '../lib/mizarBridge';
import type { PageTarget } from '../lib/router';
import type { ToastInput } from '../lib/toasts';
import { usePageTab } from '../lib/usePageTab';
import { filterLogs, parseLogPayload, type LogLevel, type ParsedLogLine } from '../lib/validators';

const props = defineProps<{
  target?: PageTarget;
  isNative: boolean;
  canSignOut: boolean;
  activeSessions: ActiveSession[];
}>();

const emit = defineEmits<{
  (e: 'copy', text: string): void;
  (e: 'sign-out'): void;
  (e: 'toast', payload: ToastInput): void;
}>();

const { t, locale } = useI18n();
const { tabs, tab } = usePageTab(() => 'logs', () => props.target);
const rawLines = ref<ParsedLogLine[]>([]);
const logPath = ref('');
const tailCount = ref(300);
const levelFilter = ref<'ALL' | LogLevel>('ALL');
/** Set by the search in the top bar */
const query = ref('');
const loading = ref(false);
const viewer = ref<HTMLDivElement>();
const follower = createLogFollower({ box: () => viewer.value, onResume: () => void fetchLogs() });
const { following } = follower;
const exporting = ref(false);
const redacted = ref(false);
const moduleFilter = ref('');
/** Past streams, newest first. Picking one shows what was logged while it ran. */
const streams = ref<HistoryEntry[]>([]);
const stream = ref<HistoryEntry>();
const streamId = computed({
  get: () => stream.value?.id ?? '',
  set: (id) => showStream(streams.value.find((entry) => entry.id === id)),
});
const from = ref('');
const until = ref('');
const invalidTime = computed(() => !!(from.value && until.value && from.value > until.value));
const modules = computed(() => [...new Set(rawLines.value.map((l) => l.module).concat(moduleFilter.value).filter(Boolean))].sort());
let requestId = 0;
const activeHitIndex = ref(-1);

const confirmRestart = ref(false);
const confirmQuit = ref(false);
const confirmResetDisplay = ref(false);
const busyAction = ref(false);
let timer: number | null = null;

const filtered = computed(() => filterLogs(rawLines.value, levelFilter.value, query.value, {
  module: moduleFilter.value, from: from.value, until: until.value,
}));
/** Lines of one stream, or lines with a text the user searched for. Looks further back than the usual tail. */
function applyTarget(target: PageTarget | undefined) {
  if (!target?.session && !target?.query) return;
  resetFilters();
  query.value = target.query ?? '';
  if (target.query) tailCount.value = 2000;
  stream.value = target.session;
  if (target.session) following.value = false;
}
async function showStream(entry: HistoryEntry | undefined) {
  stream.value = entry;
  from.value = until.value = '';
  rawLines.value = [];
  following.value = !entry;
  await fetchLogs();
  if (entry) follower.pauseAt(() => viewer.value?.scrollTo(0, 0));
}
const time = (ms: number, date = true) => new Date(ms).toLocaleString(locale.value === 'zh' ? 'zh-CN' : 'en-US',
  { ...(date && { month: 'short', day: 'numeric' }), hour: '2-digit', minute: '2-digit' });
const streamLabel = (entry: HistoryEntry) =>
  `${entry.name || t('devices.unnamed')} · ${time(entry.startedAt)} – ${time(entry.endedAt, false)}`;
async function loadStreams() {
  // Without the history the page still shows the newest lines.
  const past = await api.history().then((result) => result.entries, () => []);
  streams.value = (Array.isArray(past) ? past : []).slice(0, 20);
}
// The log box cannot scroll while another tab is open.
watch(tab, () => void nextTick(follower.refresh));
watch(() => props.target, (target) => {
  applyTarget(target);
  void fetchLogs();
});
function resetFilters() {
  query.value = moduleFilter.value = from.value = until.value = '';
  levelFilter.value = 'ALL';
}
function clearFilters() {
  resetFilters();
  if (stream.value) void showStream(undefined);
}
watch([levelFilter, query, moduleFilter, from, until], () => {
  activeHitIndex.value = -1;
  nextTick(follower.refresh);
});
async function exportFiltered() {
  if (!redacted.value || exporting.value || !filtered.value.length) return;
  exporting.value = true;
  try {
    const result = await mizarBridge.exportDiagnostics(filtered.value.map((l) => l.raw).join('\n'), 'mizar-logs.txt');
    if (result.saved) emit('toast', { tone: 'ok', message: t('logs.exported') });
  } catch (error) {
    emit('toast', { tone: 'danger', message: errorText(error, t) });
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
  if (automatic && (stream.value || loading.value || !following.value || document.hidden)) return;
  const id = ++requestId;
  loading.value = true;
  try {
    // The encoder and the connection are set up a moment before the stream counts as started.
    const res = await api.getLogs(stream.value
      ? { from: stream.value.startedAt - 5000, until: stream.value.endedAt + 3000 } : tailCount.value);
    if (id !== requestId || (automatic && !following.value)) return;
    redacted.value = typeof res !== 'string' && res.redacted === true;
    const parsed = parseLogPayload(res);
    activeHitIndex.value = -1;
    rawLines.value = parsed.lines;
    logPath.value = parsed.logPath;
    await nextTick();
    if (id === requestId) follower.refresh();
  } catch (err) {
    // The page already shows that the host is unreachable. The next automatic refresh tries again.
    if (id !== requestId || automatic) return;
    emit('toast', { tone: 'danger', message: errorText(err, t) });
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
    follower.pauseAt(() => el?.scrollIntoView({ block: 'center' }));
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
    emit('toast', { tone: 'danger', message: errorText(err, t) });
  } finally {
    confirmResetDisplay.value = false;
    busyAction.value = false;
  }
}

async function runPower(action: 'restart' | 'quit') {
  busyAction.value = true;
  await runHostPower(action, { t, toast: (toast) => emit('toast', toast), done: `logs.${action}Done`, failed: `logs.${action}Failed` });
  busyAction.value = false;
}

async function runRestart() {
  await runPower('restart');
  confirmRestart.value = false;
}

async function runQuit() {
  await runPower('quit');
  confirmQuit.value = false;
}

onMounted(() => {
  applyTarget(props.target);
  fetchLogs();
  void loadStreams();
  timer = window.setInterval(() => fetchLogs(true), 4000);
});

onBeforeUnmount(() => {
  ++requestId;
  if (timer !== null) clearInterval(timer);
});
</script>

<template>
  <div class="mz-stack">
    <PageTabs v-model="tab" :tabs="tabs" :label="t('tabs.label')">
      <template v-if="tab === 'engine'">
        <button type="button" class="mz-btn mz-btn-sm mz-btn-icon" :title="t('common.refresh')" :disabled="loading" @click="fetchLogs()">
          <RefreshCw :size="14" :class="{ 'mz-spin': loading }" />
        </button>
        <button type="button" class="mz-btn mz-btn-sm" :disabled="!filtered.length" @click="copyFiltered">
          <Copy :size="14" />{{ t('logs.copyFiltered') }}
        </button>
        <button type="button" class="mz-btn mz-btn-sm" :disabled="!redacted || !filtered.length || exporting" @click="exportFiltered">
          <Download :size="14" />{{ t('logs.export') }}
        </button>
      </template>
    </PageTabs>
    <section v-show="tab === 'engine'" class="mz-card">
      <div class="mz-card-head">
        <div>
          <h2 class="mz-card-title">
            <ScrollText :size="16" />
            {{ t('tabs.engine') }}
          </h2>
          <p class="mz-card-sub">{{ t('logs.subtitle') }}</p>
        </div>

        <FilterChip v-if="query" :text="query" @clear="query = ''" />
      </div>

      <div class="mz-row-between log-tools">
        <div class="mz-seg">
          <button v-for="lvl in (['ALL', 'ERROR', 'WARN', 'INFO', 'DEBUG'] as const)" :key="lvl" type="button" class="mz-seg-btn" :class="{ active: levelFilter === lvl }" @click="levelFilter = lvl; activeHitIndex = -1">
            {{ lvl === 'ALL' ? t('logs.filterAll') : lvl }}
          </button>
        </div>
        <div class="mz-row">
          <span class="mz-hint tabular">{{ filtered.length }} / {{ rawLines.length }}</span>
          <button type="button" class="mz-btn mz-btn-sm mz-btn-icon" :disabled="issueIndices.length === 0" :title="t('logs.prevIssue')" @click="jumpIssue('prev')">
            <ChevronUp :size="14" />
          </button>
          <button type="button" class="mz-btn mz-btn-sm mz-btn-icon" :disabled="issueIndices.length === 0" :title="t('logs.nextIssue')" @click="jumpIssue('next')">
            <ChevronDown :size="14" />
          </button>
          <button type="button" class="mz-btn mz-btn-sm" @click="clearFilters">{{ t('logs.clearFilters') }}</button>
          <label class="mz-row follow" :title="t('logs.followHint')">
            <span>{{ t('logs.follow') }}</span>
            <ToggleSwitch :model-value="following" :disabled="!!stream" :label="t('logs.follow')" @update:model-value="follower.set" />
          </label>
        </div>
      </div>

      <div class="log-filters" :class="{ 'one-stream': stream }">
        <label>{{ t('logs.module') }}
          <select v-model="moduleFilter" class="mz-select">
            <option value="">{{ t('logs.allModules') }}</option>
            <option v-for="name in modules" :key="name">{{ name }}</option>
          </select>
        </label>
        <label>{{ t('logs.session') }}
          <select v-model="streamId" class="mz-select" :title="stream && streamLabel(stream)">
            <option value="">{{ t('logs.allSessions') }}</option>
            <option v-if="stream && !streams.some((entry) => entry.id === streamId)" :value="streamId">{{ streamLabel(stream) }}</option>
            <option v-for="entry in streams" :key="entry.id" :value="entry.id">{{ streamLabel(entry) }}</option>
          </select>
        </label>
        <!-- A stream is always read as a whole. -->
        <template v-if="!stream">
          <label>{{ t('logs.lines') }}
            <select v-model.number="tailCount" class="mz-select tabular" @change="fetchLogs()">
              <option v-for="count in [100, 300, 800, 2000]" :key="count" :value="count">{{ count }}</option>
            </select>
          </label>
          <label>{{ t('logs.startTime') }}<input v-model="from" type="datetime-local" class="mz-input" /></label>
          <label>{{ t('logs.until') }}<input v-model="until" type="datetime-local" class="mz-input" /></label>
        </template>
      </div>
      <div v-if="invalidTime" class="mz-hint" role="alert">{{ t('logs.invalidTime') }}</div>
      <div ref="viewer" class="mz-log-viewer" role="region" :aria-label="t('nav.logs')" tabindex="0" @scroll.passive="stream || follower.onScroll()">
        <div v-if="filtered.length === 0" style="padding: 36px 16px; text-align: center; color: #8496af;">
          {{ t(loading ? 'common.loading' : stream && !rawLines.length ? 'logs.sessionEmpty' : 'logs.empty') }}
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

      <div v-if="logPath" class="mz-hint" style="margin-top: 8px; word-break: break-all;">
        {{ t('logs.logPath') }} <code>{{ logPath }}</code>
      </div>
    </section>

    <!-- Maintenance Actions -->
    <section v-if="tab === 'maintenance'" class="mz-card">
      <div class="mz-card-head">
        <div>
          <h2 class="mz-card-title"><Wrench :size="16" />{{ t('tabs.maintenance') }}</h2>
          <p class="mz-card-sub">{{ t('logs.maintenanceSub') }}</p>
        </div>
      </div>

      <div id="reset-display" class="mz-form-row">
        <div class="mz-form-row-meta">
          <div class="mz-label">{{ t('logs.resetDisplay') }}</div>
          <div class="mz-hint">{{ t('logs.resetDisplayDesc') }}</div>
        </div>
        <button type="button" class="mz-btn mz-btn-sm" @click="confirmResetDisplay = true">
          <RotateCcw :size="14" />
          {{ t('common.reset') }}
        </button>
      </div>
      <div id="restart-engine" class="mz-form-row">
        <div class="mz-form-row-meta">
          <div class="mz-label">{{ t('logs.restartEngine') }}</div>
          <div class="mz-hint">{{ t('logs.restartEngineDesc') }}</div>
        </div>
        <button type="button" class="mz-btn mz-btn-sm" @click="confirmRestart = true">
          <RotateCw :size="14" />
          {{ t('logs.restartEngine') }}
        </button>
      </div>
      <div v-if="isNative" id="quit-app" class="mz-form-row">
        <div class="mz-form-row-meta">
          <div class="mz-label">{{ t('logs.quitApp') }}</div>
          <div class="mz-hint">{{ t('logs.quitAppDesc') }}</div>
        </div>
        <button type="button" class="mz-btn mz-btn-danger mz-btn-sm" @click="confirmQuit = true">
          <Power :size="14" />
          {{ t('logs.quitApp') }}
        </button>
      </div>
      <div v-if="canSignOut" id="sign-out" class="mz-form-row">
        <div class="mz-form-row-meta">
          <div class="mz-label">{{ t('common.signOut') }}</div>
          <div class="mz-hint">{{ t('logs.signOutDesc') }}</div>
        </div>
        <button type="button" class="mz-btn mz-btn-danger mz-btn-sm" @click="emit('sign-out')">
          <LogOut :size="14" />
          {{ t('common.signOut') }}
        </button>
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
.log-tools, .log-filters { margin-bottom: 12px; }
.follow { gap: 6px; font-size: var(--mz-font-note); color: var(--mz-text-secondary); }
.log-filters { display: grid; gap: 10px; grid-template-columns: repeat(auto-fit, minmax(min(100%, 160px), 1fr)); }
@media (min-width: 1000px) {
  .log-filters { grid-template-columns: 1fr 1.7fr .7fr 1.2fr 1.2fr; }
  .log-filters.one-stream { grid-template-columns: 1fr 4.8fr; }
}
.log-filters label { min-width: 0; display: grid; gap: 5px; font-size: var(--mz-font-note); color: var(--mz-text-secondary); }
.log-filters :is(select, input) { width: 100%; min-width: 0; }
</style>
