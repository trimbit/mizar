<script setup lang="ts">
import { computed, onMounted, onUnmounted, ref } from 'vue';
import { useI18n } from 'vue-i18n';
import { Globe, Monitor, Pencil, Smartphone, Tablet, Unplug } from 'lucide-vue-next';
import { api, type BrowserSession, type ServerStatus } from '../lib/api';
import { groupBrowsers, timeLeft } from '../lib/browserClients';
import ConfirmModal from './ConfirmModal.vue';

const props = defineProps<{
  sessions: BrowserSession[];
  loading: boolean;
  status?: ServerStatus;
  isNative: boolean;
  date: (ms: number) => string;
  recent: (id: string) => string;
}>();
const emit = defineEmits<{
  update: [sessions: BrowserSession[]];
  refresh: [];
  toast: [payload: { tone: 'ok' | 'danger'; message: string }];
}>();
const { t } = useI18n();
const now = ref(Date.now());
const clients = computed(() => groupBrowsers(props.sessions));
const hasCurrent = computed(() => props.sessions.some(g => g.current));
const others = computed(() => props.sessions.filter(g => !g.current).length);
const streams = (id: string) => props.status?.activeSessions.filter(s => s.type === 'webrtc' && s.deviceId === id) ?? [];
const description = (s: BrowserSession) => [
  s.kind && t('webClients.' + s.kind), s.platform, [s.browser, s.browserVersion].filter(Boolean).join(' '),
].filter(Boolean).join(' · ');
const name = (s: BrowserSession) => s.alias || s.name || s.browser || t('devices.browser');
function remaining(grant: BrowserSession) {
  const { unit, count } = timeLeft(grant.expiresAt, now.value);
  return t('webClients.' + unit, { count });
}
const editing = ref('');
const draft = ref('');
const busy = ref(false);
const pending = ref<{ type: 'bulk' | 'revoke' | 'disconnect'; id: string; title: string; body: string; label: string }>();
let timer: number;
let request = 0;
const failed = ref(false);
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
  now.value = Date.now();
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
    label: t('devices.revoke') };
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
    emit('toast', { tone: 'danger', message: err instanceof Error ? err.message : t('common.unknownError') });
  } finally {
    busy.value = false;
    pending.value = undefined;
  }
}
</script>

<template>
  <section class="mz-card web-clients">
    <div class="line between">
      <h2 class="mz-card-title"><Globe :size="16" />{{ t('devices.browsers') }} · {{ clients.length }}</h2>
      <button v-if="others && (hasCurrent || isNative)" class="mz-btn mz-btn-sm" :disabled="busy || failed" @click="bulk">
        {{ t(hasCurrent ? 'webClients.others' : 'webClients.all') }}
      </button>
    </div>
    <p class="mz-card-sub">{{ t('webClients.hint') }}</p>
    <p v-if="failed" role="alert" class="mz-hint">{{ t('webClients.failed') }}</p>
    <p v-else-if="!clients.length && !loading" class="mz-hint">{{ t('devices.noBrowsers') }}</p>
    <article v-for="{ id, latest, grants, current } in clients" :key="id">
      <span class="icon">
        <component :is="latest.kind === 'phone' ? Smartphone : latest.kind === 'tablet' ? Tablet : latest.kind === 'computer' ? Monitor : Globe" :size="18" />
      </span>
      <div class="info">
        <div class="line">
          <strong><bdi>{{ name(latest) }}</bdi></strong>
          <span class="number">#{{ id.slice(0, 8) }}</span>
          <span v-if="current" class="mz-pill info">{{ t('devices.current') }}</span>
          <span v-if="streams(id).length" class="mz-pill ok">{{ t('devices.online') }}</span>
          <span v-else class="mz-pill">{{ t(latest.lastActiveAt && now - latest.lastActiveAt < 300000 ? 'webClients.recent' : 'webClients.idle') }}</span>
          <button v-if="latest.deviceId && editing !== id" class="mz-btn mz-btn-sm rename" :disabled="busy"
            @click="editing = id; draft = latest.alias || ''"><Pencil :size="12" />{{ t('webClients.rename') }}</button>
        </div>
        <form v-if="editing === id" class="line" @submit.prevent="apply" @keydown.esc="editing = ''">
          <input v-model="draft" maxlength="48" class="mz-input" :aria-label="t('webClients.label')" :placeholder="t('webClients.reset')" />
          <button class="mz-btn mz-btn-sm" :disabled="busy">{{ t('common.save') }}</button>
          <button type="button" class="mz-btn mz-btn-sm" :disabled="busy" @click="editing = ''">{{ t('common.cancel') }}</button>
        </form>
        <div class="line mz-hint">
          <span>{{ description(latest) || t('webClients.waiting') }}</span>
          <span v-if="latest.address">{{ latest.address }} <template v-if="latest.network">· {{ t('webClients.' + latest.network) }}</template></span>
        </div>
        <div v-if="latest.lastActiveAt" class="mz-hint">{{ t('webClients.last', { time: date(latest.lastActiveAt) }) }}</div>
        <div v-for="s in streams(id)" :key="s.id" class="line">
          <span v-if="s.width && s.height">{{ s.width }} × {{ s.height }}</span>
          <span v-if="s.fps">{{ s.fps }} FPS</span><span>{{ s.codec }}</span>
          <button class="mz-btn mz-btn-sm" :disabled="busy" @click="disconnect(s.id, name(latest))"><Unplug :size="13" />{{ t('live.disconnect') }}</button>
        </div>
        <div v-if="!streams(id).length" class="mz-hint">{{ recent(id) }}</div>
        <details>
          <summary>{{ t('webClients.grants', { count: grants.length }) }}<template v-if="grants.length === 1"> · {{ t('devices.' + latest.scope) }} · {{ remaining(latest) }}</template></summary>
          <div v-if="latest.alias && latest.name" class="mz-hint">{{ t('webClients.named', { name: latest.name }) }}</div>
          <div v-for="grant in grants" :key="grant.id" class="line between grant">
            <div>
              <strong>{{ t('devices.' + grant.scope) }}</strong> · {{ remaining(grant) }}
              <div class="mz-hint">{{ t('devices.signedIn', { time: date(grant.createdAt) }) }} · {{ t('devices.expires', { time: date(grant.expiresAt) }) }}</div>
              <div v-if="grants.length > 1" class="mz-hint">{{ grant.address }} <template v-if="grant.lastActiveAt">· {{ t('webClients.last', { time: date(grant.lastActiveAt) }) }}</template></div>
            </div>
            <span v-if="grant.current" class="mz-pill info">{{ t('devices.current') }}</span>
            <button v-else class="mz-btn mz-btn-sm" :disabled="busy" @click="revoke(grant)">{{ t('devices.revoke') }}</button>
          </div>
        </details>
      </div>
    </article>
    <ConfirmModal :open="!!pending" :title="pending?.title || ''" :body="pending?.body || ''" :confirm-label="pending?.label"
      danger :busy="busy" @confirm="apply" @cancel="pending = undefined" />
  </section>
</template>

<style scoped>
.line { display: flex; flex-wrap: wrap; align-items: center; gap: 6px 10px; }
.between { justify-content: space-between; }
article { display: flex; gap: 12px; border-top: 1px solid var(--mz-divider); padding: 16px 0; font-size: 13px; overflow-wrap: anywhere; }
article:last-of-type { padding-bottom: 0; }
.icon { display: grid; flex: none; place-items: center; width: 34px; height: 34px; border-radius: 10px; background: var(--mz-accent-soft); color: var(--mz-accent); }
article > .info { flex: 1; min-width: 0; display: grid; grid-template-columns: minmax(0, 1fr); gap: 5px; }
.number { font: 11px ui-monospace, monospace; color: var(--mz-text-muted); }
.rename { margin-left: auto; }
form .mz-input { flex: 1 1 180px; min-width: 0; }
summary { cursor: pointer; color: var(--mz-accent); font-size: 12px; padding: 4px 0; }
.grant { padding: 8px 0; border-top: 1px solid var(--mz-divider); }
@media (max-width: 500px) { .icon { display: none; } .rename { margin-left: 0; } }
</style>
