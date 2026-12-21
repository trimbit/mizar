<script setup lang="ts">
import { ref } from 'vue';
import { useI18n } from 'vue-i18n';
import { ChevronDown, Globe, MonitorPlay, Smartphone, Unplug } from 'lucide-vue-next';
import { api, ApiError, type ActiveSession } from '../lib/api';
import { metric, type Sample } from '../lib/metrics';
import { formatUptime } from '../lib/validators';
import ConfirmModal from './ConfirmModal.vue';
import TrendLine from './TrendLine.vue';

const props = defineProps<{ sessions: ActiveSession[]; samples: Sample[]; locale: 'zh' | 'en'; stale: boolean }>();
const emit = defineEmits<{
  (e: 'refresh'): void;
  (e: 'toast', payload: { tone: 'ok' | 'danger' | 'info'; message: string }): void;
}>();
const { t } = useI18n();
const pending = ref<ActiveSession>();
const busy = ref(false);
const name = (s: ActiveSession) => s.clientName || (s.type === 'webrtc' ? 'WebRTC' : 'Moonlight');
const rates = (s: ActiveSession) => props.stale ? undefined : props.samples.at(-1)?.streams[s.id];
async function disconnect() {
  const session = pending.value;
  if (!session || busy.value) return;
  busy.value = true;
  try {
    await api.disconnectSession(session.id);
    emit('toast', { tone: 'ok', message: t('live.disconnected', { name: name(session) }) });
  } catch (error) {
    if (error instanceof ApiError && error.status === 404) {
      emit('toast', { tone: 'info', message: t('live.ended') });
    } else {
      emit('toast', { tone: 'danger', message: error instanceof Error ? error.message : t('common.unknownError') });
    }
  } finally {
    busy.value = false;
    pending.value = undefined;
    emit('refresh');
  }
}
</script>

<template>
  <section class="mz-card sessions">
    <div class="mz-card-head">
      <h3 class="mz-card-title"><MonitorPlay :size="16" />{{ t('overview.activeSessionsTitle') }} <span>{{ sessions.length }}</span></h3>
      <span class="muted">{{ t('live.details') }}</span>
    </div>
    <details v-for="s in sessions" :key="s.id" class="session">
      <summary>
        <span class="device"><Globe v-if="s.type === 'webrtc'" :size="19" /><Smartphone v-else :size="19" /></span>
        <span class="identity"><strong>{{ name(s) }}</strong>
          <small>{{ s.type === 'webrtc' ? 'WebRTC' : 'Moonlight' }}<template v-if="s.appName"> · {{ s.appName }}</template></small>
        </span>
        <span class="video tabular">{{ s.width }} × {{ s.height }} · {{ s.fps }} FPS
          <small>{{ s.codec }}<template v-if="s.encoder"> · {{ s.encoder }}</template></small>
        </span>
        <span class="rate tabular">{{ metric(rates(s)?.mbps) }} Mbps
          <small>{{ formatUptime((s.elapsedMs ?? -1) / 1000, locale) }}</small>
        </span>
        <ChevronDown :size="15" class="chevron" />
      </summary>
      <div class="expanded">
        <div class="stats tabular">
          <div v-for="field in (['mbps','fps','encodeMs'] as const)" :key="field">
            <small>{{ t(field === 'mbps' ? 'live.video' : field === 'fps' ? 'live.frameRate' : 'live.encoding') }}</small>
            <strong>{{ metric(rates(s)?.[field]) }} {{ field === 'mbps' ? 'Mbps' : field === 'fps' ? 'FPS' : 'ms' }}</strong>
            <TrendLine :points="samples.map(p => ({ at: p.at, value: p.streams[s.id]?.[field] }))" />
          </div>
          <div><small>{{ t('live.roundTrip') }}</small><strong>{{ metric(stale ? undefined : s.rttMs) }} ms</strong></div>
          <div><small>{{ t('live.loss') }}</small><strong>{{ metric(stale ? undefined : s.lossPct, 2) }}%</strong></div>
          <div><small>{{ t('live.target') }}</small><strong>{{ metric(s.targetKbps ? s.targetKbps / 1000 : undefined) }} Mbps</strong></div>
        </div>
        <div class="foot"><small>{{ t('live.videoHint') }}</small>
          <button class="mz-btn mz-btn-sm" :disabled="busy || stale" @click="pending = s"><Unplug :size="13" />{{ t('live.disconnect') }}</button>
        </div>
      </div>
    </details>
    <ConfirmModal :open="!!pending" :title="t('live.disconnectTitle', { name: pending ? name(pending) : '' })"
      :body="t('live.disconnectBody')" :confirm-label="t('live.disconnect')" danger :busy="busy"
      @confirm="disconnect" @cancel="pending = undefined" />
  </section>
</template>

<style scoped>
.sessions { padding-bottom: 6px; }
.mz-card-head { margin-bottom: 8px; }
.mz-card-title span, .muted, small { color: var(--mz-text-muted); font-size: 12px; font-weight: 400; }
summary { cursor: pointer; display: grid; align-items: center; grid-template-columns: auto 1fr 1fr minmax(104px, .65fr) auto; gap: 12px; padding: 10px 0; font-size: 13px; }
summary::-webkit-details-marker { display: none; }
summary:hover .identity, .chevron, .trend { color: var(--mz-accent); }
.device { width: 34px; height: 34px; display: grid; place-items: center; background: var(--mz-accent-soft); color: var(--mz-accent); border-radius: 10px; }
.identity { min-width: 0; overflow-wrap: anywhere; }
small { display: block; margin-top: 2px; }
.rate { text-align: right; }
.session { border-top: 1px solid var(--mz-divider); }
.session[open] .chevron { transform: rotate(180deg); }
.expanded { padding: 10px 0; }
.stats { display: grid; grid-template-columns: repeat(3,minmax(0,1fr)); gap: 10px 24px; }
.stats strong { font-size: 14px; font-weight: 590; }
.foot { margin-top: 10px; display: flex; align-items: center; justify-content: space-between; gap: 12px; }
.foot small { max-width: 65ch; }
@media(max-width: 560px) {
  summary { grid-template-columns: auto minmax(0,1fr) auto auto; gap: 8px; }
  .video { grid-column: 2 / -1; grid-row: 2; color: var(--mz-text-muted); font-size: 11px; }
  .video small { display: inline; }
  .stats { gap: 10px; }
  .foot { flex-wrap: wrap; }
}
</style>
