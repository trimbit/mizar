<script setup lang="ts">
import { computed, onMounted, ref, watch } from 'vue';
import { useI18n } from 'vue-i18n';
import { History, ScrollText } from 'lucide-vue-next';
import { api, type HistoryEntry, type SessionHistory } from '../lib/api';
import type { PageTarget } from '../lib/router';
import { formatUptime } from '../lib/validators';
import ConfirmModal from './ConfirmModal.vue';
import FilterChip from './FilterChip.vue';
import ToggleSwitch from './ToggleSwitch.vue';

const props = defineProps<{ target?: PageTarget }>();
const emit = defineEmits<{
  (e: 'toast', payload: { tone: 'ok' | 'danger'; message: string }): void;
  (e: 'session', entry: HistoryEntry): void;
}>();
const { t, locale } = useI18n();
const data = ref<SessionHistory>();
const enabled = ref(false);
const days = ref(7);
const busy = ref(false);
const confirm = ref(false);
/** Set by the search in the top bar */
const query = ref(props.target?.query ?? '');
watch(() => props.target, (target) => { if (target) query.value = target.query ?? ''; });
const limit = ref(10);
const dirty = computed(() => data.value && (enabled.value !== data.value.enabled || days.value !== data.value.retentionDays));
const filtered = computed(() => {
  const search = query.value.trim().toLowerCase();
  return data.value?.entries.filter((entry) => !search || [entry.name, entry.id, entry.transport]
    .some((value) => value.toLowerCase().includes(search))) ?? [];
});
const date = (ms: number) => new Date(ms).toLocaleString(locale.value === 'zh' ? 'zh-CN' : 'en-US',
  { month: 'short', day: 'numeric', hour: '2-digit', minute: '2-digit', second: '2-digit' });
async function load(save = false) {
  if (busy.value) return;
  busy.value = true;
  try {
    const result = save ? await api.configureHistory(enabled.value, days.value) : await api.history();
    if (!Array.isArray(result.entries)) throw new Error();
    data.value = result;
    enabled.value = result.enabled;
    days.value = result.retentionDays;
    limit.value = 10;
    if (save) emit('toast', { tone: 'ok', message: t('history.saved') });
  } catch {
    if (save) emit('toast', { tone: 'danger', message: t('history.saveFail') });
    else data.value = undefined;
  } finally {
    busy.value = false;
    confirm.value = false;
  }
}
function submit() {
  if (!data.value || !dirty.value || !Number.isInteger(days.value) || days.value < 1 || days.value > 90) return;
  if (data.value.enabled && (!enabled.value || days.value < data.value.retentionDays)) confirm.value = true;
  else void load(true);
}
onMounted(() => load());
defineExpose({
  load: () => load(),
  /** Loading again would throw away changes that are not saved yet. */
  locked: computed(() => busy.value || !!dirty.value),
});
</script>

<template>
  <section class="mz-card">
    <div class="mz-card-head">
      <div>
        <h2 class="mz-card-title"><History :size="16" /> {{ t('tabs.history') }}</h2>
        <p class="mz-card-sub">{{ t('history.hint') }}</p>
      </div>
      <FilterChip v-if="query" :text="query" @clear="query = ''" />
    </div>
    <div v-if="!data && !busy" class="mz-row-between" role="alert">
      {{ t('history.failed') }}<button type="button" class="mz-btn mz-btn-sm" @click="load()">{{ t('common.retry') }}</button>
    </div>
    <template v-if="data">
      <form class="mz-row history-prefs" @submit.prevent="submit">
        <label class="mz-row">{{ t('history.enabled') }} <ToggleSwitch v-model="enabled" :disabled="busy" /></label>
        <label class="mz-row">{{ t('history.days') }}
          <input v-model.number="days" class="mz-input" type="number" required min="1" max="90" :disabled="busy || !enabled" />
        </label>
        <button class="mz-btn mz-btn-sm" type="submit" :disabled="busy || !dirty">{{ t('common.save') }}</button>
      </form>
      <p v-if="!filtered.length" class="mz-hint">{{ t(!data.enabled ? 'history.off' : query.trim() ? 'history.noMatch' : 'history.empty') }}</p>
      <div v-for="entry in filtered.slice(0, limit)" :key="entry.id" class="history-row">
        <div>
          <strong>{{ entry.name || t('devices.unnamed') }}</strong>
          <span class="mz-hint"> · {{ entry.transport === 'webrtc' ? 'WebRTC' : 'Moonlight' }} · {{ entry.width }}×{{ entry.height }}</span>
          <div class="mz-hint tabular">{{ date(entry.startedAt) }} – {{ date(entry.endedAt) }}</div>
        </div>
        <div class="tabular length">
          {{ formatUptime(entry.durationMs / 1000, locale) }}
          <div class="mz-hint" :title="t('history.rate')">{{ entry.averageKbps == null ? '—' : (entry.averageKbps / 1000).toFixed(2) + ' Mbps' }}</div>
        </div>
        <div class="mz-row outcome">
          <span :class="['mz-pill', ['transport', 'timeout', 'protocol'].includes(entry.reason) ? 'warn' : 'neutral']">
            {{ t('history.' + entry.reason) }}
          </span>
          <button type="button" class="mz-btn mz-btn-icon mz-btn-sm" :title="t('history.showLogs')" @click="emit('session', entry)">
            <ScrollText :size="14" />
          </button>
        </div>
      </div>
      <button v-if="filtered.length > limit" type="button" class="mz-btn mz-btn-sm" @click="limit += 10">
        {{ t('history.more', { count: Math.min(10, filtered.length - limit) }) }}
      </button>
    </template>
    <ConfirmModal :open="confirm" :title="t('history.confirm')" :body="enabled ? t('history.shorten', { days }) : t('history.clear')"
      :confirm-label="t('common.save')" danger :busy="busy" @confirm="load(true)" @cancel="confirm = false" />
  </section>
</template>

<style scoped>
.history-prefs { font-size: var(--mz-font-body); margin-bottom: 12px; }
.history-prefs input[type="number"] { width: 74px; }
.history-row { display: grid; grid-template-columns: minmax(0, 1fr) 120px 150px; align-items: center;
  gap: 12px; border-top: 1px solid var(--mz-border); padding: 12px 0; font-size: var(--mz-font-body); overflow-wrap: anywhere; }
.length { text-align: right; }
.outcome { justify-content: flex-end; }
@media (max-width: 720px) {
  .history-row { grid-template-columns: 1fr auto; gap: 7px; }
  .history-row > :first-child { grid-column: 1 / -1; }
  .length { text-align: left; }
}
</style>
