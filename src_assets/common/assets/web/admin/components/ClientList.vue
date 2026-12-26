<script setup lang="ts">
import { computed, onMounted, onUnmounted, ref, watch } from 'vue';
import { useI18n } from 'vue-i18n';
import { ChevronDown, Globe, KeyRound, Monitor, MonitorSmartphone, Plus, Smartphone, Tablet, Unplug } from 'lucide-vue-next';
import { api, type BrowserSession, type HistoryEntry, type PairedClient, type ServerStatus } from '../lib/api';
import { clientRows, type ScaledClient } from '../lib/browserClients';
import { errorText } from '../lib/errorText';
import { clientElementId } from '../lib/searchIndex';
import ConfirmModal from './ConfirmModal.vue';

const props = defineProps<{
  /** The clients one by one, or actions on many of them */
  section: 'clients' | 'access';
  sessions: BrowserSession[];
  loading: boolean;
  status?: ServerStatus;
  isNative: boolean;
  date: (ms: number) => string;
  paired: ScaledClient[];
  failed: boolean;
  history: Map<string, HistoryEntry>;
  historyState: 'none' | 'off' | 'failed';
}>();
const emit = defineEmits<{
  update: [sessions: BrowserSession[]];
  refresh: [];
  pair: [];
  edit: [device: PairedClient];
  unpair: [device: PairedClient];
  unpairAll: [];
  toast: [payload: { tone: 'ok' | 'danger'; message: string }];
}>();
const { t } = useI18n();
const clients = computed(() => clientRows(props.paired, props.sessions, props.status?.activeSessions ?? [], props.history));
type Row = (typeof clients.value)[number];
const title = (row: Row) => {
  const fallback = row.web ? t('devices.browser') : t('devices.unnamed');
  return (!row.name || (row.web && !row.web.latest.alias && row.name === 'WebRTC')) ? fallback : row.name;
};
const online = computed(() => clients.value.filter(c => c.live.length).length);
const expanded = ref('');
function toggle(key: string) {
  expanded.value = expanded.value === key ? '' : key;
  editing.value = '';
}
function identity(row: Row) {
  const agent = row.web?.latest;
  const address = row.live[0]?.address || agent?.address;
  const network = row.live[0]?.address ? row.live[0].network : agent?.network;
  const reported = [agent?.platform, agent?.browser].filter(Boolean).join(' · ');
  const description = agent && title(row) === reported
    ? (agent.browserVersion && [agent.browser, agent.browserVersion].join(' '))
    : [agent?.platform, [agent?.browser, agent?.browserVersion].filter(Boolean).join(' ')].filter(Boolean).join(' · ');
  return [agent ? 'Web' : 'Moonlight', description, address, network && t('webClients.' + network)].filter(Boolean).join(' · ');
}
function spec(stream: { width?: number; height?: number; fps?: number; codec?: string }) {
  return [stream.width && stream.height && `${stream.width}×${stream.height}`,
    stream.fps && stream.fps + ' FPS', stream.codec].filter(Boolean).join(' · ');
}
function recent(row: Row) {
  if (row.live.length) return spec(row.live[0]!) || row.live[0]?.appName;
  if (row.lastActive) return t('webClients.last', { time: props.date(row.lastActive) });
  if (row.paired?.pairedAt) return t('devices.pairedAt', { time: props.date(row.paired.pairedAt) });
  if (row.web) return t('devices.signedIn', { time: props.date(row.web.latest.createdAt) });
  return t('history.' + props.historyState);
}
const hasCurrent = computed(() => props.sessions.some(g => g.current));
const others = computed(() => props.sessions.filter(g => !g.current).length);
const name = (s: BrowserSession) => s.alias || s.name || s.browser || t('devices.browser');
const editing = ref('');
const draft = ref('');
const busy = ref(false);
const pending = ref<{ type: 'bulk' | 'revoke' | 'disconnect'; id: string; title: string; body: string; label: string }>();
let timer: number;
let request = 0;
const failed = ref(false);
watch(() => props.loading, loading => {
  if (loading) ++request;
  else failed.value = false;
});
async function reload() {
  const id = ++request;
  try {
    const { browsers } = await api.getClients();
    if (id !== request) return;
    emit('update', browsers);
    failed.value = false;
  } catch {
    if (id === request) failed.value = true;
  }
}
function tick() {
  if (!document.hidden && !busy.value && !props.loading && !pending.value && !editing.value) void reload();
}
onMounted(() => {
  timer = window.setInterval(tick, 30000);
  document.addEventListener('visibilitychange', tick);
});
onUnmounted(() => {
  ++request;
  window.clearInterval(timer);
  document.removeEventListener('visibilitychange', tick);
});
function bulk() {
  const label = t(hasCurrent.value ? 'webClients.others' : 'webClients.all');
  pending.value = { type: 'bulk', id: '', title: label, label,
    body: t(hasCurrent.value ? 'webClients.keep' : 'webClients.clear', { count: others.value }) };
}
function revoke(grant: BrowserSession) {
  pending.value = { type: 'revoke', id: grant.id, title: t('devices.revokeTitle', { name: name(grant) }),
    body: t('devices.signedIn', { time: props.date(grant.createdAt) }) + ' · ' + t('devices.' + grant.scope) + ' · ' + t('devices.browserHint'),
    label: t('devices.remove') };
}
function disconnect(id: string, client: string) {
  pending.value = { type: 'disconnect', id, title: t('live.disconnectTitle', { name: client }),
    body: t('live.disconnectBody'), label: t('live.disconnect') };
}
async function apply() {
  if (busy.value) return;
  busy.value = true;
  ++request;
  const action = pending.value;
  try {
    let message = t('common.saved');
    if (!action) {
      await api.renameBrowser(editing.value, draft.value.trim());
      editing.value = '';
    } else if (action.type === 'bulk') {
      message = t('webClients.removed', { count: await api.revokeOthers() });
    } else if (action.type === 'revoke') {
      await api.revokeBrowser(action.id);
      message = t('devices.revoked');
    } else {
      const stream = props.status?.activeSessions.find(s => s.id === action.id);
      if (!stream) throw new Error(t('webClients.failed'));
      await api.disconnectSession(action.id);
      message = t('live.disconnected', { name: stream.clientName });
    }
    emit('toast', { tone: 'ok', message });
    emit('refresh');
    await reload();
  } catch (err) {
    emit('toast', { tone: 'danger', message: errorText(err, t) });
  } finally {
    busy.value = false;
    pending.value = undefined;
  }
}
</script>

<template>
  <section class="mz-card clients">
    <div v-if="section === 'access'">
      <div class="mz-card-head">
        <div>
          <h2 class="mz-card-title"><KeyRound :size="16" />{{ t('tabs.access') }}</h2>
          <p class="mz-card-sub">{{ t('devices.manageAccessSub') }}</p>
        </div>
      </div>
      <p v-if="props.failed || failed" role="alert" class="mz-hint">{{ t('devices.loadFailed') }}</p>
      <template v-else>
        <div class="mz-form-row">
          <div class="mz-form-row-meta">
            <div class="mz-label">{{ t('devices.unpairAll') }}</div>
            <div class="mz-hint">{{ t(paired.length ? 'devices.unpairAllHint' : 'devices.unpairAllNone') }}</div>
          </div>
          <button type="button" class="mz-btn mz-btn-sm mz-btn-danger" :disabled="busy || loading || !paired.length" @click="emit('unpairAll')">{{ t('devices.unpairAllShort') }}</button>
        </div>
        <div v-if="hasCurrent || isNative" class="mz-form-row">
          <div class="mz-form-row-meta">
            <div class="mz-label">{{ t(hasCurrent ? 'webClients.others' : 'webClients.all') }}</div>
            <div class="mz-hint">{{ t(others ? hasCurrent ? 'webClients.keep' : 'webClients.clear' : 'webClients.nothing', { count: others }) }}</div>
          </div>
          <button type="button" class="mz-btn mz-btn-sm mz-btn-danger" :disabled="busy || loading || !others" @click="bulk">{{ t('webClients.revoke') }}</button>
        </div>
      </template>
    </div>
    <template v-else>
      <div class="mz-card-head">
        <h2 class="mz-card-title"><MonitorSmartphone :size="16" />{{ t('tabs.clients') }}</h2>
          <span v-if="!loading && !failed && !props.failed" class="mz-hint">
            {{ t('devices.total', { count: clients.length }) }}
            <template v-if="status"> · {{ t('devices.streaming', { count: online }) }}</template>
          </span>
      </div>
      <p v-if="props.failed || failed" role="alert" class="mz-hint">{{ t('devices.loadFailed') }}</p>
      <div v-else-if="!clients.length" class="mz-empty">
        {{ t(loading ? 'common.loading' : 'devices.empty') }}
        <button v-if="!loading" type="button" class="mz-btn mz-btn-sm" @click="emit('pair')"><Plus :size="14" />{{ t('tabs.pair') }}</button>
      </div>

      <article v-for="row in clients" :id="clientElementId(row.key)" :key="row.key" :class="{ expanded: expanded === row.key }">
        <button class="client-row" :aria-expanded="expanded === row.key" :disabled="busy" @click="toggle(row.key)">
          <span class="icon">
            <component :is="row.paired ? MonitorSmartphone : row.web?.latest.kind === 'phone' ? Smartphone : row.web?.latest.kind === 'tablet' ? Tablet : row.web && !row.web.latest.kind ? Globe : Monitor" :size="18" />
          </span>
          <span class="identity">
            <span class="line">
              <strong><bdi>{{ title(row) }}</bdi></strong>
              <span v-if="row.web && !row.web.latest.alias" class="number">#{{ row.id.slice(0, 8) }}</span>
              <span v-if="row.current" class="mz-pill info">{{ t('devices.current') }}</span>
            </span>
            <span class="mz-hint">{{ identity(row) }}</span>
            <span v-if="!row.live.length && row.last && spec(row.last)" class="mz-hint">{{ t('devices.lastSpec', { spec: spec(row.last) }) }}</span>
          </span>
          <span class="activity">
            <span v-if="status" class="mz-pill" :class="{ ok: row.live.length }">{{ t(row.live.length ? 'devices.online' : 'devices.idle') }}</span>
            <span class="mz-hint">{{ recent(row) }}</span>
          </span>
          <ChevronDown :size="16" class="chevron" />
        </button>
        <div v-if="expanded === row.key" class="panel">
          <div class="line between">
            <div class="line mz-hint">
              <code>#{{ row.id.slice(0, 8) }}</code>
              <span v-if="row.paired?.pairedAt">{{ t('devices.pairedAt', { time: date(row.paired.pairedAt) }) }}</span>
              <template v-if="row.web">
                <span v-if="row.web.latest.kind">{{ t('webClients.' + row.web.latest.kind) }}</span>
                <span v-if="row.web.latest.alias && row.web.latest.name">{{ t('webClients.named', { name: row.web.latest.name }) }}</span>
                <span v-if="!row.web.latest.browser && !row.web.latest.platform">{{ t('webClients.waiting') }}</span>
              </template>
            </div>
            <button v-if="row.paired" class="mz-btn mz-btn-sm" @click="emit('edit', row.paired)">{{ t('devices.profile') }}</button>
            <button v-else-if="row.web.latest.deviceId && editing !== row.id" class="mz-btn mz-btn-sm"
              @click="editing = row.id; draft = row.web.latest.alias || ''">{{ t('webClients.rename') }}</button>
          </div>
          <form v-if="row.web && editing === row.id" class="line" @submit.prevent="apply" @keydown.esc="editing = ''">
            <input v-model="draft" maxlength="48" class="mz-input" :aria-label="t('webClients.label')" :placeholder="t('webClients.reset')" />
            <button class="mz-btn mz-btn-sm" :disabled="busy">{{ t('common.save') }}</button>
            <button type="button" class="mz-btn mz-btn-sm" :disabled="busy" @click="editing = ''">{{ t('common.cancel') }}</button>
          </form>
          <div v-for="s in row.live" :key="s.id" class="line between">
            <span>{{ [s.appName, spec(s), s.address].filter(Boolean).join(' · ') || t('devices.online') }}</span>
            <button class="mz-btn mz-btn-sm" :disabled="busy" @click="disconnect(s.id, title(row))"><Unplug :size="13" />{{ t('live.disconnect') }}</button>
          </div>
          <div v-if="row.last" class="mz-hint">{{ t('history.last', { time: date(row.last.startedAt), size: spec(row.last) || '—' }) }}</div>
          <div v-else-if="!row.live.length" class="mz-hint">{{ t('history.' + historyState) }}</div>

          <div v-if="row.paired" class="line between grant">
            <slot name="scale" :client="row.paired" />
            <button class="mz-btn mz-btn-sm" :disabled="busy" @click="emit('unpair', row.paired)">{{ t('devices.remove') }}</button>
          </div>
          <template v-else>
            <strong>{{ t('webClients.grants', { count: row.web.grants.length }) }}</strong>
            <div v-for="grant in row.web.grants" :key="grant.id" class="line between grant">
              <div>
                <strong>{{ t('devices.' + grant.scope) }}</strong>
                <div class="mz-hint">{{ t('devices.signedIn', { time: date(grant.createdAt) }) }}</div>
                <div v-if="row.web.grants.length > 1" class="mz-hint">{{ grant.address }} <template v-if="grant.lastActiveAt">· {{ t('webClients.last', { time: date(grant.lastActiveAt) }) }}</template></div>
              </div>
              <span v-if="grant.current" class="mz-pill info">{{ t('devices.current') }}</span>
              <button v-else class="mz-btn mz-btn-sm" :disabled="busy" @click="revoke(grant)">{{ t('devices.remove') }}</button>
            </div>
            <div class="mz-hint">{{ t('webClients.hint') }}</div>
          </template>
        </div>
      </article>

    </template>
    <ConfirmModal :open="!!pending" :title="pending?.title || ''" :body="pending?.body || ''" :confirm-label="pending?.label"
      danger :busy="busy" @confirm="apply" @cancel="pending = undefined" />
  </section>
</template>

<style scoped>
.clients { font-size: var(--mz-font-body); overflow-wrap: anywhere; }
.line { display: flex; align-items: center; flex-wrap: wrap; gap: 6px 10px; }
.between { justify-content: space-between; }
article, .grant { border-top: 1px solid var(--mz-divider); }
.client-row { display: grid; width: 100%; grid-template-columns: auto minmax(0, 1fr) minmax(124px, auto) auto; align-items: center; gap: 12px; padding: 15px 2px; color: inherit; font: inherit; background: transparent; text-align: left; border: 0; cursor: pointer; }
.client-row:hover strong, .expanded .chevron { color: var(--mz-accent); }
.client-row:focus-visible { outline: 2px solid var(--mz-accent); border-radius: 6px; }
.icon { display: grid; place-items: center; width: 36px; height: 36px; border-radius: 11px; background: var(--mz-accent-soft); color: var(--mz-accent); }
.identity, .activity { display: grid; gap: 4px; min-width: 0; }
.identity strong { font-size: var(--mz-font-title); }
.activity { justify-items: end; text-align: right; }
.number { font-family: var(--mz-font-mono); font-size: var(--mz-font-note); }
.chevron, code, .number { color: var(--mz-text-muted); }
.expanded .chevron { transform: rotate(180deg); }
.panel { display: grid; grid-template-columns: minmax(0, 1fr); gap: 12px; background: var(--mz-bg); padding: 14px; border-radius: 12px; margin-bottom: 14px; }
.grant { padding-top: 10px; }
form .mz-input { flex: 1 1 180px; min-width: 0; }
@media (max-width: 720px) {
  .client-row { grid-template-columns: auto minmax(0, 1fr) auto; gap: 6px 10px; }
  .activity { grid-column: 2; display: flex; text-align: left; align-items: center; gap: 6px; flex-wrap: wrap; }
  .chevron { grid-column: 3; grid-row: 1 / span 2; }
}
</style>
