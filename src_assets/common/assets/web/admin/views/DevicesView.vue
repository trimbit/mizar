<script setup lang="ts">
import { nextTick, onMounted, ref, watch } from 'vue';
import { useI18n } from 'vue-i18n';
import { Hash, RefreshCw } from 'lucide-vue-next';
import PageTabs from '../../PageTabs.vue';
import ClientList from '../components/ClientList.vue';
import { clientKey, type ScaledClient } from '../lib/browserClients';
import ConfirmModal from '../components/ConfirmModal.vue';
import DeviceProfileEditor from '../components/DeviceProfileEditor.vue';
import { api, ApiError, type HistoryEntry, type BrowserSession, type PairedClient, type ServerStatus } from '../lib/api';
import { errorText } from '../lib/errorText';
import { hostReasonText } from '../lib/hostErrors';
import type { PageTarget } from '../lib/router';
import type { ToastInput } from '../lib/toasts';
import { usePageTab } from '../lib/usePageTab';
import { validatePin } from '../lib/validators';

const props = defineProps<{ target?: PageTarget; status?: ServerStatus; isNative: boolean }>();
const emit = defineEmits<{
  (e: 'refresh'): void;
  (e: 'toast', payload: ToastInput): void;
}>();

const { t, locale } = useI18n();
const pinInput = ref<HTMLInputElement>();
const { tabs, tab } = usePageTab(() => 'devices', () => props.target);
const browsers = ref<BrowserSession[]>([]);
const editing = ref<PairedClient>();
async function savedProfile() {
  editing.value = undefined;
  emit('toast', { tone: 'ok', message: t('devices.updated') });
  await loadClients();
}
const date = (ms: number) => new Date(ms).toLocaleString(locale.value === 'zh' ? 'zh-CN' : 'en-US', { dateStyle: 'medium', timeStyle: 'short' });
const pin = ref('');
const clientName = ref('');
const clientNameEdited = ref(false);
const pairing = ref(false);
const pairError = ref('');
const clients = ref<ScaledClient[]>([]);
const loading = ref(true);
const loadFailed = ref(false);

const unpairTarget = ref<PairedClient | null>(null);
const confirmUnpairAll = ref(false);
const busyAction = ref(false);

function clearPairing() {
  pin.value = '';
  pairError.value = '';
  clientName.value = '';
  clientNameEdited.value = false;
}
watch(tab, (now) => {
  if (now === 'pair') void nextTick(() => pinInput.value?.focus());
}, { immediate: true });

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
      const key = clientKey(row.transport, row.deviceId);
      if (row.deviceId && (byDevice.get(key)?.startedAt ?? 0) < row.startedAt) byDevice.set(key, row);
    }
    lastSessions.value = byDevice;
    historyState.value = data.enabled ? 'none' : 'off';
  } catch {
    if (id !== historyRequest) return;
    lastSessions.value.clear();
    historyState.value = 'failed';
  }
}
watch(() => props.status?.activeSessions.map((s) => s.id).join(','), (current, previous) => {
  if (previous && current != null && previous !== current) void loadRecent();
});
async function loadClients() {
  void loadRecent();
  loading.value = true;
  try {
    const { clients: list, browsers: web } = await api.getClients();
    loadFailed.value = false;
    browsers.value = web;
    clients.value = list.map(c => ({ ...c, ...deriveScaleChoice(c.scale) }));
  } catch (err) {
    loadFailed.value = true;
    emit('toast', { tone: 'danger', message: errorText(err, t) });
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
      clearPairing();
      tab.value = 'clients';
      emit('refresh');
      emit('toast', { tone: 'ok', message: t('devices.pairSuccess') });
      await loadClients();
    } else {
      pairError.value = hostReasonText(res?.error, t) || t('devices.pairFailed');
    }
  } catch (err) {
    pairError.value = errorText(err, t, 'devices.pairFailed');
  } finally {
    pairing.value = false;
  }
}

async function saveScale(client: ScaledClient, rawValue: number) {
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
      scaleFailed(client, scale, hostReasonText(res?.message, t) || undefined);
    }
  } catch (err) {
    scaleFailed(client, scale, err instanceof ApiError ? hostReasonText(err.reason, t) || `HTTP ${err.status}` : undefined);
  }
}

/** Shows the scale that is really in effect again. The one that was not saved stays one click away. */
function scaleFailed(client: ScaledClient, wanted: number, reason = t('common.noAnswer')) {
  Object.assign(client, deriveScaleChoice(client.scale));
  emit('toast', {
    tone: 'danger',
    message: t('devices.scaleFailed', { name: client.name || client.uuid, reason }),
    action: {
      label: t('common.retry'),
      run: () => {
        const current = clients.value.find((c) => c.uuid === client.uuid);
        if (!current) return;
        Object.assign(current, deriveScaleChoice(wanted));
        void saveScale(current, wanted);
      },
    },
  });
}

function onScaleSelect(client: ScaledClient) {
  if (client.scaleChoice === 'custom') return;
  saveScale(client, parseFloat(client.scaleChoice));
}

async function confirmUnpairSingle() {
  if (!unpairTarget.value) return;
  busyAction.value = true;
  try {
    if (!(await api.unpairClient(unpairTarget.value.uuid)).status) throw new Error(t('devices.loadFailed'));
    emit('refresh');
    emit('toast', { tone: 'ok', message: t('devices.unpairedToast') });
    unpairTarget.value = null;
    await loadClients();
  } catch (err) {
    emit('toast', { tone: 'danger', message: errorText(err, t) });
  } finally {
    busyAction.value = false;
  }
}

async function runUnpairAll() {
  busyAction.value = true;
  try {
    if (!(await api.unpairAllClients()).status) throw new Error(t('devices.loadFailed'));
    emit('refresh');
    emit('toast', { tone: 'ok', message: t('devices.unpairedAllToast') });
    confirmUnpairAll.value = false;
    await loadClients();
  } catch (err) {
    emit('toast', { tone: 'danger', message: errorText(err, t) });
  } finally {
    busyAction.value = false;
  }
}

watch(() => props.status?.pairingPending, (pending, previous) => {
  if (pending) {
    // Someone who came here for a certain client is not sent away.
    if (previous === false || !props.target?.tab) tab.value = 'pair';
    void nextTick(() => pinInput.value?.focus());
    if (!clientNameEdited.value && props.status?.pendingPairingName) {
      clientName.value = props.status.pendingPairingName;
    }
  } else if (pending === false) {
    clearPairing();
  }
}, { immediate: true });
watch(() => props.status?.pendingPairingName, (suggested) => {
  if (suggested && !clientNameEdited.value) {
    clientName.value = suggested;
  }
}, { immediate: true });
watch(() => props.status?.pairedClientCount, (count) => {
  if (count != null && !loading.value && clients.value.length !== count) void loadClients();
});
onMounted(() => {
  void loadClients();
});
</script>

<template>
  <div class="mz-stack">
    <PageTabs v-model="tab" :tabs="tabs" :label="t('tabs.label')">
      <button type="button" class="mz-btn mz-btn-sm mz-btn-icon" :title="t('common.refresh')" :disabled="loading" @click="loadClients(); emit('refresh')">
        <RefreshCw :size="14" :class="{ 'mz-spin': loading }" />
      </button>
    </PageTabs>
    <section v-if="tab === 'pair'" class="mz-card">
      <div class="mz-card-head">
        <div>
          <h2 class="mz-card-title">
            <Hash :size="16" style="color: var(--mz-accent);" />
            {{ t('tabs.pair') }}
          </h2>
          <p class="mz-card-sub">{{ t('devices.pairSub') }}</p>
        </div>
        <span v-if="status?.pairingPending" class="mz-pill warn" role="status">{{ t('devices.pending') }}</span>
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
            maxlength="48"
            :placeholder="status?.pendingPairingName || t('devices.namePlaceholder')"
            @input="clientNameEdited = clientName.trim().length > 0"
          />
        </div>

        <button type="submit" class="mz-btn mz-btn-primary" style="align-self: flex-end;" :disabled="pairing">
          {{ pairing ? t('devices.pairing') : t('devices.pairSubmit') }}
        </button>
      </form>

      <div v-if="pairError" class="mz-alert danger" style="margin-top: 12px;" role="alert">{{ pairError }}</div>
    </section>

    <ClientList
      v-show="tab !== 'pair'" :section="tab === 'access' ? 'access' : 'clients'"
      :paired="clients" :sessions="browsers" :status="status" :loading="loading" :failed="loadFailed"
      :history="lastSessions" :history-state="historyState" :date="date" :is-native="isNative"
      @pair="tab = 'pair'" @update="browsers = $event"
      @edit="editing = $event" @unpair="unpairTarget = $event" @unpair-all="confirmUnpairAll = true"
      @toast="emit('toast', $event)" @refresh="emit('refresh')"
    >
      <template #scale="{ client }">
        <div class="mz-row" style="gap: 8px;">
          <label class="mz-hint" style="white-space: nowrap;">{{ t('devices.scaleLabel') }}</label>
          <select
          v-model="client.scaleChoice"
          class="mz-select tabular" :aria-label="t('devices.scaleLabel')"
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
            v-model="client.customScale" :aria-label="t('devices.scaleCustom')"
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
        </div>
      </template>
    </ClientList>

    <DeviceProfileEditor v-if="editing" :device="editing" @close="editing = undefined" @saved="savedProfile" />
    <ConfirmModal
      :open="!!unpairTarget"
      :title="t('devices.unpairConfirmTitle')"
      :body="t('devices.unpairConfirmBody', { name: unpairTarget?.name || unpairTarget?.uuid || '' })"
      :confirm-label="t('devices.remove')"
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
.mz-row { flex-wrap: wrap; }
.mz-card-sub { max-width: 70ch; }
.mz-pin-form {
  display: flex;
  flex-wrap: wrap;
  gap: 12px;
  align-items: flex-end;
}

.mz-pin-input {
  font-size: var(--mz-font-hero);
  font-weight: 600;
  letter-spacing: 0.28em;
  text-align: center;
  padding: 6px 10px;
}
</style>
