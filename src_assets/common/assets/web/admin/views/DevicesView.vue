<script setup lang="ts">
import { onMounted, ref, watch } from 'vue';
import { useI18n } from 'vue-i18n';
import { Globe, Hash, RefreshCw, Smartphone, Trash2 } from 'lucide-vue-next';
import ConfirmModal from '../components/ConfirmModal.vue';
import DeviceProfileEditor from '../components/DeviceProfileEditor.vue';
import { api, type HistoryEntry, type BrowserSession, type PairedClient, type ServerStatus } from '../lib/api';
import { validatePin } from '../lib/validators';

const props = defineProps<{ status?: ServerStatus }>();
const emit = defineEmits<{
  (e: 'refresh'): void;
  (e: 'toast', payload: { tone: 'ok' | 'danger' | 'info'; message: string }): void;
}>();

const { t, locale } = useI18n();
const pinInput = ref<HTMLInputElement>();
const browsers = ref<BrowserSession[]>([]);
const toRevoke = ref<BrowserSession>();
const editing = ref<PairedClient>();
async function savedProfile() {
  editing.value = undefined;
  emit('toast', { tone: 'ok', message: t('devices.updated') });
  await loadClients();
}
const active = (id: string) => props.status?.activeSessions.some((s) => s.deviceId === id);
const date = (ms: number) => new Date(ms).toLocaleString(locale.value === 'zh' ? 'zh-CN' : 'en-US', { dateStyle: 'medium', timeStyle: 'short' });
const pin = ref('');
const clientName = ref('');
const pairing = ref(false);
const pairError = ref('');
const clients = ref<Array<PairedClient & { scaleChoice: string; customScale: string }>>([]);
const loading = ref(true);

const unpairTarget = ref<PairedClient | null>(null);
const confirmUnpairAll = ref(false);
const busyAction = ref(false);

const SCALE_PRESETS = ['0', '1.0', '1.25', '1.5', '1.75', '2.0'];

function deriveScaleChoice(raw?: number): { scaleChoice: string; customScale: string } {
  const num = Number(raw || 0);
  if (!num) return { scaleChoice: '0', customScale: '1.5' };
  const exact = SCALE_PRESETS.find((p) => Number(p) === num);
  if (exact) return { scaleChoice: exact, customScale: String(num) };
  return { scaleChoice: 'custom', customScale: String(num) };
}

const lastSessions = ref(new Map<string, HistoryEntry>());
const historyState = ref<'none' | 'off' | 'failed'>('none');
let historyRequest = 0;
async function loadRecent() {
  const id = ++historyRequest;
  try {
    const data = await api.history();
    if (id !== historyRequest) return;
    const byDevice = new Map<string, HistoryEntry>();
    for (const row of data.entries) {
      if (row.deviceId && (byDevice.get(row.deviceId)?.startedAt ?? 0) < row.startedAt) byDevice.set(row.deviceId, row);
    }
    lastSessions.value = byDevice;
    historyState.value = data.enabled ? 'none' : 'off';
  } catch {
    if (id !== historyRequest) return;
    lastSessions.value.clear();
    historyState.value = 'failed';
  }
}
function recent(id: string) {
  const row = props.status?.activeSessions.find((s) => s.deviceId === id) ?? lastSessions.value.get(id);
  return row?.startedAt ? t('history.last', {
    time: date(row.startedAt),
    size: row.width && row.height ? row.width + ' × ' + row.height : '—',
  }) : t('history.' + historyState.value);
}
watch(() => props.status?.activeSessions.map((s) => s.id).join(','), (current, previous) => {
  if (previous && current != null && previous !== current) void loadRecent();
});
async function loadClients() {
  void loadRecent();
  loading.value = true;
  try {
    const { clients: list, browsers: web } = await api.getClients();
    browsers.value = web.sort((a, b) => b.createdAt - a.createdAt);
    clients.value = list
      .slice()
      .sort((a, b) => String(a.name || '').toLowerCase().localeCompare(String(b.name || '').toLowerCase()))
      .map((c) => ({ ...c, ...deriveScaleChoice(c.scale) }));
  } catch (err) {
    emit('toast', { tone: 'danger', message: err instanceof Error ? err.message : t('common.unknownError') });
  } finally {
    loading.value = false;
  }
}

function onPinInput(event: Event) {
  const target = event.target as HTMLInputElement;
  pin.value = target.value.replace(/\D/g, '').slice(0, 4);
  target.value = pin.value;
}

async function submitPin() {
  pairError.value = '';
  const check = validatePin(pin.value);
  if (!check.valid) {
    pairError.value = t('devices.pinInvalid');
    return;
  }
  pairing.value = true;
  try {
    const res = await api.pairPin(check.pin, clientName.value.trim());
    if (res?.status === true) {
      pin.value = '';
    emit('refresh');
      clientName.value = '';
      emit('toast', { tone: 'ok', message: t('devices.pairSuccess') });
      await loadClients();
    } else {
      pairError.value = res?.error || t('devices.pairFailed');
    }
  } catch (err) {
    pairError.value = err instanceof Error ? err.message : t('devices.pairFailed');
  } finally {
    pairing.value = false;
  }
}

async function saveScale(client: PairedClient & { scaleChoice: string; customScale: string }, rawValue: number) {
  let scale = Number(rawValue) || 0;
  if (scale !== 0) {
    scale = Math.min(2.0, Math.max(1.0, scale));
  }
  try {
    const res = await api.setClientScale(client.uuid, scale);
    if (res?.status) {
      emit('toast', { tone: 'ok', message: t('devices.scaleSaved', { name: client.name || client.uuid }) });
      await loadClients();
    } else {
      emit('toast', { tone: 'danger', message: res?.message || t('devices.scaleFailed') });
    }
  } catch (err) {
    emit('toast', { tone: 'danger', message: err instanceof Error ? err.message : t('devices.scaleFailed') });
  }
}

function onScaleSelect(client: PairedClient & { scaleChoice: string; customScale: string }) {
  if (client.scaleChoice === 'custom') return;
  saveScale(client, parseFloat(client.scaleChoice));
}

async function confirmUnpairSingle() {
  if (!unpairTarget.value) return;
  busyAction.value = true;
  try {
    await api.unpairClient(unpairTarget.value.uuid);
    emit('toast', { tone: 'ok', message: t('devices.unpairedToast') });
    unpairTarget.value = null;
    await loadClients();
  } catch (err) {
    emit('toast', { tone: 'danger', message: err instanceof Error ? err.message : t('common.unknownError') });
  } finally {
    busyAction.value = false;
  }
}

async function runUnpairAll() {
  busyAction.value = true;
  try {
    await api.unpairAllClients();
    emit('toast', { tone: 'ok', message: t('devices.unpairedAllToast') });
    confirmUnpairAll.value = false;
    await loadClients();
  } catch (err) {
    emit('toast', { tone: 'danger', message: err instanceof Error ? err.message : t('common.unknownError') });
  } finally {
    busyAction.value = false;
  }
}

async function revoke() {
  if (!toRevoke.value || busyAction.value) return;
  busyAction.value = true;
  try {
    await api.revokeBrowser(toRevoke.value.id);
    emit('toast', { tone: 'ok', message: t('devices.revoked') });
    await loadClients();
  } catch (err) {
    emit('toast', { tone: 'danger', message: err instanceof Error ? err.message : t('common.unknownError') });
  } finally {
    toRevoke.value = undefined;
    busyAction.value = false;
  }
}

watch(() => props.status?.pairingPending, (pending) => { if (pending) pinInput.value?.focus(); });
watch(() => props.status?.pairedClientCount, (count) => {
  if (count != null && !loading.value && clients.value.length !== count) void loadClients();
});
onMounted(() => {
  pinInput.value?.focus();
  void loadClients();
});
</script>

<template>
  <div class="mz-stack">
    <div v-if="status?.pairingPending" class="mz-status-banner" role="status">{{ t('devices.pending') }}</div>
    <section class="mz-card">
      <div class="mz-card-head">
        <div>
          <h2 class="mz-card-title">
            <Hash :size="16" style="color: var(--mz-accent);" />
            {{ t('devices.pairTitle') }}
          </h2>
          <p class="mz-card-sub">{{ t('devices.pairSub') }}</p>
        </div>
      </div>

      <form class="mz-pin-form" @submit.prevent="submitPin">
        <div class="mz-field" style="width: 170px; max-width: 100%;">
          <label class="mz-label" for="pair-pin">{{ t('devices.pinLabel') }}</label>
          <input
            id="pair-pin"
            ref="pinInput"
            :value="pin"
            inputmode="numeric"
            autocomplete="one-time-code"
            @paste.prevent="pin = ($event.clipboardData?.getData('text') || '').replace(/\D/g, '').slice(0, 4)"
            class="mz-input mono tabular mz-pin-input"
            :placeholder="t('devices.pinPlaceholder')"
            required
            @input="onPinInput"
          />
        </div>

        <div class="mz-field" style="flex: 1; min-width: 220px;">
          <label class="mz-label" for="pair-name">{{ t('devices.nameLabel') }}</label>
          <input
            id="pair-name"
            v-model="clientName"
            class="mz-input"
            :placeholder="t('devices.namePlaceholder')"
            required
          />
        </div>

        <button type="submit" class="mz-btn mz-btn-primary" style="align-self: flex-end; height: 39px;" :disabled="pairing">
          {{ pairing ? t('devices.pairing') : t('devices.pairSubmit') }}
        </button>
      </form>

      <div v-if="pairError" class="mz-alert danger" style="margin-top: 12px;" role="alert">{{ pairError }}</div>
    </section>

    <!-- Paired Clients -->
    <section class="mz-card">
      <div class="mz-card-head">
        <div>
          <h2 class="mz-card-title">
            <Smartphone :size="16" style="color: var(--mz-accent);" />
            {{ t('devices.pairedTitle') }}
          </h2>
          <p class="mz-card-sub">{{ t('devices.pairedSub') }}</p>
        </div>

        <div class="mz-row">
          <button type="button" class="mz-btn mz-btn-sm" @click="loadClients">
            <RefreshCw :size="14" :class="{ 'mz-spin': loading }" />
            {{ t('common.refresh') }}
          </button>
          <button
            v-if="clients.length > 0"
            type="button"
            class="mz-btn mz-btn-ghost mz-btn-sm"
            @click="confirmUnpairAll = true"
          >
            <Trash2 :size="14" />
            {{ t('devices.unpairAll') }}
          </button>
        </div>
      </div>

      <div v-if="clients.length === 0 && !loading" class="mz-empty">
        <Smartphone :size="28" />
        <span>{{ t('devices.empty') }}</span>
      </div>

      <div v-else class="mz-stack-sm">
        <div v-for="client in clients" :key="client.uuid" class="mz-list-item">
          <div class="device-info">
            <strong>{{ client.name || t('devices.unnamed') }}</strong>
            <span v-if="status" class="mz-pill" :class="{ ok: active(client.uuid) }">{{ t(active(client.uuid) ? 'devices.online' : 'devices.idle') }}</span>
            <div class="mz-hint">Moonlight <template v-if="client.pairedAt">· {{ t('devices.pairedAt', { time: date(client.pairedAt) }) }}</template></div>
            <div class="mz-hint">{{ recent(client.uuid) }}</div>
          </div>

          <div class="mz-row" style="gap: 8px;">
            <label class="mz-hint" style="white-space: nowrap;">{{ t('devices.scaleLabel') }}</label>
            <select
              v-model="client.scaleChoice"
              class="mz-select tabular"
              style="width: 148px; padding: 6px 9px;"
              @change="onScaleSelect(client)"
            >
              <option value="0">{{ t('devices.scaleAuto') }}</option>
              <option value="1.0">1.0×</option>
              <option value="1.25">1.25×</option>
              <option value="1.5">1.5×</option>
              <option value="1.75">1.75×</option>
              <option value="2.0">2.0×</option>
              <option value="custom">{{ t('devices.scaleCustom') }}</option>
            </select>
            <template v-if="client.scaleChoice === 'custom'">
              <input
                v-model="client.customScale"
                type="number"
                min="1"
                max="2"
                step="0.05"
                class="mz-input tabular"
                style="width: 82px; padding: 6px 8px;"
              />
              <button type="button" class="mz-btn mz-btn-sm" @click="saveScale(client, parseFloat(client.customScale))">
                {{ t('common.save') }}
              </button>
            </template>

            <button class="mz-btn mz-btn-sm" @click="editing = client">{{ t('devices.profile') }}</button>
            <button type="button" class="mz-btn mz-btn-ghost mz-btn-sm" @click="unpairTarget = client">
              <Trash2 :size="14" />
              {{ t('devices.unpair') }}
            </button>
          </div>
        </div>
      </div>
    </section>

    <section class="mz-card">
      <h2 class="mz-card-title"><Globe :size="16" />{{ t('devices.browsers') }}</h2>
      <p class="mz-card-sub">{{ t('devices.browserHint') }}</p>
      <p v-if="!browsers.length && !loading" class="mz-hint">{{ t('devices.noBrowsers') }}</p>
      <div v-for="browser in browsers" :key="browser.id" class="mz-form-row">
        <div>
          <strong>{{ browser.browser || t('devices.browser') }}</strong> · {{ t('devices.' + browser.scope) }}
          <span v-if="browser.current" class="mz-pill info">{{ t('devices.current') }}</span>
          <span v-if="active(browser.id)" class="mz-pill ok">{{ t('devices.online') }}</span>
          <div class="mz-hint">{{ recent(browser.id) }}</div>
          <div class="mz-hint">{{ t('devices.signedIn', { time: date(browser.createdAt) }) }} · {{ t('devices.expires', { time: date(browser.expiresAt) }) }}</div>
        </div>
        <button v-if="!browser.current" class="mz-btn mz-btn-sm" @click="toRevoke = browser">{{ t('devices.revoke') }}</button>
      </div>
    </section>
    <DeviceProfileEditor v-if="editing" :device="editing" @close="editing = undefined" @saved="savedProfile" />
    <ConfirmModal :open="!!toRevoke" :title="t('devices.revokeTitle', { name: toRevoke?.browser || t('devices.browser') })"
      :body="t('devices.browserHint')" :confirm-label="t('devices.revoke')" :busy="busyAction" danger @confirm="revoke" @cancel="toRevoke = undefined" />
    <ConfirmModal
      :open="!!unpairTarget"
      :title="t('devices.unpairConfirmTitle')"
      :body="t('devices.unpairConfirmBody', { name: unpairTarget?.name || unpairTarget?.uuid || '' })"
      :confirm-label="t('devices.unpair')"
      :busy="busyAction"
      danger
      @confirm="confirmUnpairSingle"
      @cancel="unpairTarget = null"
    />

    <ConfirmModal
      :open="confirmUnpairAll"
      :title="t('devices.unpairAllConfirmTitle')"
      :body="t('devices.unpairAllConfirmBody')"
      :confirm-label="t('devices.unpairAll')"
      :busy="busyAction"
      danger
      @confirm="runUnpairAll"
      @cancel="confirmUnpairAll = false"
    />
  </div>
</template>

<style scoped>
.device-info { min-width: min(220px,100%); flex: 1; overflow-wrap: anywhere; }
.device-info strong { font-size: 14px; margin-right: 8px; }
.device-info .mz-hint { margin-top: 4px; }
.mz-row { flex-wrap: wrap; }
.mz-card-sub { max-width: 70ch; }
.mz-pin-form {
  display: flex;
  flex-wrap: wrap;
  gap: 12px;
  align-items: flex-end;
}

.mz-pin-input {
  font-size: 20px;
  font-weight: 650;
  letter-spacing: 0.28em;
  text-align: center;
  padding: 6px 10px;
}
</style>
