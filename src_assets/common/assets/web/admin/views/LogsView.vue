<script setup lang="ts">
import { computed, nextTick, onBeforeUnmount, onMounted, ref } from 'vue';
import { useI18n } from 'vue-i18n';
import {
  ChevronDown,
  ChevronUp,
  Copy,
  LogOut,
  Power,
  RefreshCw,
  RotateCcw,
  RotateCw,
  ScrollText,
  Search,
} from 'lucide-vue-next';
import ConfirmModal from '../components/ConfirmModal.vue';
import ToggleSwitch from '../components/ToggleSwitch.vue';
import { api } from '../lib/api';
import { mizarBridge } from '../lib/mizarBridge';
import { filterLogs, parseLogPayload, type LogLevel, type ParsedLogLine } from '../lib/validators';

const props = defineProps<{
  isNative: boolean;
  canSignOut: boolean;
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
const loading = ref(true);
const activeHitIndex = ref(-1);

const confirmRestart = ref(false);
const confirmQuit = ref(false);
const busyAction = ref(false);
let timer: number | null = null;

const filtered = computed(() => filterLogs(rawLines.value, levelFilter.value, query.value));

const issueIndices = computed(() =>
  filtered.value
    .map((line, pos) => (line.level === 'ERROR' || line.level === 'WARN' ? pos : -1))
    .filter((pos) => pos >= 0),
);

async function fetchLogs() {
  loading.value = true;
  try {
    const res = await api.getLogs(tailCount.value);
    const parsed = parseLogPayload(res);
    rawLines.value = parsed.lines;
    if (parsed.logPath) logPath.value = parsed.logPath;
  } catch (err) {
    emit('toast', { tone: 'danger', message: err instanceof Error ? err.message : t('common.unknownError') });
  } finally {
    loading.value = false;
  }
}

function jumpIssue(dir: 'prev' | 'next') {
  const hits = issueIndices.value;
  if (hits.length === 0) return;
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
  try {
    await api.resetDisplayPersistence();
    emit('toast', { tone: 'ok', message: t('logs.resetDisplayDone') });
  } catch (err) {
    emit('toast', { tone: 'danger', message: err instanceof Error ? err.message : t('common.unknownError') });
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
    timer = window.setInterval(fetchLogs, 4000);
  }
}

onMounted(() => {
  fetchLogs();
  syncTimer();
});

onBeforeUnmount(() => {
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
          <select v-model.number="tailCount" class="mz-select tabular" style="width: 104px; padding: 5px 8px;" @change="fetchLogs">
            <option :value="100">100</option>
            <option :value="300">300</option>
            <option :value="800">800</option>
            <option :value="2000">2000</option>
          </select>
          <button type="button" class="mz-btn mz-btn-sm" @click="fetchLogs">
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

      <div class="mz-log-viewer" role="region" aria-label="Logs">
        <div v-if="filtered.length === 0" style="padding: 36px 16px; text-align: center; color: #8496af;">
          {{ t('logs.empty') }}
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
          <button type="button" class="mz-btn mz-btn-sm" @click="resetDisplay">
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
      @confirm="runRestart"
      @cancel="confirmRestart = false"
    />

    <ConfirmModal
      :open="confirmQuit"
      :title="t('logs.quitConfirmTitle')"
      :body="t('logs.quitConfirmBody')"
      :confirm-label="t('logs.quitApp')"
      :busy="busyAction"
      danger
      @confirm="runQuit"
      @cancel="confirmQuit = false"
    />
  </div>
</template>
