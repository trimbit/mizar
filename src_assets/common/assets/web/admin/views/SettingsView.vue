<script setup lang="ts">
import { computed, nextTick, onMounted, reactive, ref, watch } from 'vue';
import { useI18n } from 'vue-i18n';
import {
  Activity,
  ArrowRight,
  Check,
  RotateCcw, X, WandSparkles,
  ChevronDown,
  ChevronUp,
  Cpu,
  Eye,
  EyeOff,
  FolderOpen,
  FolderUp,
  Gamepad2,
  Monitor,
  Network,
  Pencil,
  Plus,
  RefreshCw,
  RotateCw,
  Save,
  Settings,
  Shield,
  Sliders,
  Trash2,
  Volume2,
} from 'lucide-vue-next';
import PageTabs from '../../PageTabs.vue';
import ConfirmModal from '../components/ConfirmModal.vue';
import KeybindingsEditor from '../components/KeybindingsEditor.vue';
import SettingsBackup from '../components/SettingsBackup.vue';
import StatusPill from '../components/StatusPill.vue';
import {
  createStreamPresetFromDraft,
  deleteStreamPreset,
  findMatchingStreamPreset,
  loadStreamPresets,
  privateField,
  restoreDefaultStreamPresets,
  saveStreamPresets,
  undoStreamPresets,
  updateStreamPreset,
  validValue,
  type StreamPreset,
} from '../lib/configTools';
import ToggleSwitch from '../components/ToggleSwitch.vue';
import { api, type ActiveSession, type HostDisplaysSnapshot } from '../lib/api';
import {
  buildConfigPayload,
  buildDefaultsMap,
  isFieldVisible,
  normalizeToggleValue,
  parsePrepCmds,
  pickEdits,
  restoreEdits,
  type ConfigSchema,
  type ConfigSchemaField,
  type ConfigSchemaOption,
  type PrepCmdPair,
} from '../lib/configSchema';
import { errorText } from '../lib/errorText';
import { hostReasonText } from '../lib/hostErrors';
import { runHostPower } from '../lib/hostPower';
import { mizarBridge } from '../lib/mizarBridge';
import type { AdminRouteName, PageTarget, RouteTarget } from '../lib/router';
import { settingElementId } from '../lib/searchIndex';
import { usePageTab } from '../lib/usePageTab';
import type { ToastInput } from '../lib/toasts';

const props = defineProps<{
  network: boolean;
  target?: PageTarget;
  sessions: ActiveSession[];
  isNative: boolean;
  credentialsConfigured: boolean;
  adminUsername?: string;
  remoteAccessEnabled: boolean;
}>();

const emit = defineEmits<{
  (e: 'navigate', to: AdminRouteName | RouteTarget): void;
  (e: 'credentials-updated'): void;
  (e: 'toast', payload: ToastInput): void;
}>();

/** Unsaved values by key. The app keeps them, so they survive this page being replaced by the login screen. */
const edits = defineModel<Record<string, unknown>>('edits', { required: true });

const { t, te } = useI18n();
const schema = ref<ConfigSchema>({ groups: [], fields: [] });
const original = ref<Record<string, unknown>>({});
const draft = ref<Record<string, unknown>>({});
const prepCmds = ref<PrepCmdPair[]>([]);
const loading = ref(true);
const saving = ref(false);
const advancedOpen = reactive<Record<string, boolean>>({});

const loginItem = ref<boolean | null>(null);
const loginItemBusy = ref(false);
const hostDisplays = ref<HostDisplaysSnapshot | null>(null);
const displaysLoading = ref(false);
const destroyingVirtualDisplay = ref(false);

const pwForm = ref({
  currentUsername: '',
  currentPassword: '',
  newUsername: '',
  newPassword: '',
  confirmNewPassword: '',
});
const pwBusy = ref(false);
const pwEditing = ref(false);
const showPw = reactive({ current: false, next: false, confirm: false });

const GROUP_ICONS: Record<string, unknown> = {
  general: Settings,
  display: Monitor,
  encoding: Cpu,
  audio: Volume2,
  input: Gamepad2,
  transfer: FolderUp,
  network: Network,
  security: Shield,
};

const defaults = computed(() => buildDefaultsMap(schema.value));

const orderedGroups = computed(() => {
  const sorted = [...schema.value.groups].sort((a, b) => a.order - b.order);
  return sorted.map((group) => {
    const groupFields = schema.value.fields.filter(
      (f) => f.group === group.id && isFieldVisible(f, draft.value, defaults.value),
    );
    return {
      ...group,
      icon: GROUP_ICONS[group.id] || Sliders,
      primaryFields: groupFields.filter((f) => !f.advanced),
      advancedFields: groupFields.filter((f) => f.advanced),
    };
  });
});

const combinedDraft = computed<Record<string, unknown>>(() => ({
  ...draft.value,
  global_prep_cmd: prepCmds.value,
}));

const { tabs, tab: active } = usePageTab(() => props.network ? 'network' : 'settings', () => props.target);
const review = ref<HTMLDialogElement>();
const presetDialog = ref<HTMLDialogElement>();
const streamPresets = ref<StreamPreset[]>(loadStreamPresets());
const selectedPresetId = ref<string>(streamPresets.value[0]?.id ?? '');
const creatingPreset = ref(false);
const newPresetName = ref('');
const newPresetInput = ref<HTMLInputElement>();
const renamingPreset = ref(false);
const renamePresetName = ref('');
const renamePresetInput = ref<HTMLInputElement>();
const confirmingRestart = ref(false);
const confirmingDestroy = ref(false);
const loadFailed = ref(false);
const unsaved = computed(() => pickEdits(combinedDraft.value, original.value, schema.value));
const changeKeys = computed(() => Object.keys(unsaved.value));
const changed = computed(() => schema.value.fields.filter((field) => changeKeys.value.includes(field.key)));
const pendingChanges = computed(() => changeKeys.value.length);
const needsRestart = computed(() => changed.value.some((f) => f.requiresRestart));
const encoder = computed(() => schema.value.encoder);
/** What the engine found out about this Mac when it started, shown next to the setting it is about */
function engineNote(key: string): { text: string; tone: 'ok' | 'neutral' } | undefined {
  const found = encoder.value;
  if (found?.state !== 'ready') return undefined;
  if (key === 'encoder' && found.name) {
    return { text: t('prefs.encoderInUse', { name: found.name === 'videotoolbox' ? 'VideoToolbox' : found.name }), tone: 'neutral' };
  }
  const codec = key === 'hevc_mode' ? [found.hevc, found.hevcDisabled] as const
    : key === 'av1_mode' ? [found.av1, found.av1Disabled] as const : undefined;
  if (!codec || codec[1]) return undefined;
  if (codec[0] < 2) return { text: t('prefs.codecUnavailable'), tone: 'neutral' };
  return { text: t(codec[0] >= 3 ? 'prefs.codec10bit' : 'prefs.codec8bit'), tone: 'ok' };
}
const pendingRestart = computed(() => new Set(schema.value.pendingRestart ?? []));
const selectedPresetItem = computed(
  () => streamPresets.value.find((p) => p.id === selectedPresetId.value) ?? streamPresets.value[0] ?? null,
);
const matchedPreset = computed(() => findMatchingStreamPreset(draft.value, streamPresets.value));
const currentPresetLabel = computed(() =>
  matchedPreset.value ? streamPresetLabel(matchedPreset.value) : t('prefs.custom'),
);
const presetFields = computed(() => {
  const values = selectedPresetItem.value?.values;
  if (!values) return [];
  return schema.value.fields.filter((field) => Object.hasOwn(values, field.key));
});
watch(
  streamPresets,
  (list) => {
    if (!list.some((p) => p.id === selectedPresetId.value)) {
      selectedPresetId.value = list[0]?.id ?? '';
      renamingPreset.value = false;
    }
  },
  { immediate: true },
);
const markedTabs = computed(() => tabs.value.map((tab) => ({
  ...tab, mark: changed.value.some((f) => f.group === tab.id) ? t('prefs.changed') : undefined,
})));
const shownGroups = computed(() => orderedGroups.value.filter((group) => group.id === active.value));
/** A setting the user asked for may be under "advanced". The list of settings arrives after the page. */
watch([() => props.target, loading], ([target]) => {
  const group = orderedGroups.value.find((g) => g.advancedFields.some((f) => settingElementId(f.key) === target?.focus));
  if (group) advancedOpen[group.id] = true;
});
watch(unsaved, (value) => { edits.value = value; });

function resetField(field: ConfigSchemaField) {
  if (field.type === 'prep_cmds') prepCmds.value = [];
  else draft.value[field.key] = field.default;
}
function resetGroup(id: string) {
  for (const field of schema.value.fields) {
    if (field.group === id && !privateField(field)) resetField(field);
  }
  review.value?.showModal();
}
function display(field: ConfigSchemaField, raw: unknown) {
  if (privateField(field)) return t('prefs.secret');
  const value = String(raw ?? field.default);
  if (field.type === 'bool') return t(normalizeToggleValue(value, field.default) === 'enabled' ? 'common.enabled' : 'common.disabled');
  if (field.key === 'back_button_timeout') {
    const n = Number(value);
    return !Number.isFinite(n) || n < 0 ? t('common.disabled') : `${n} ms`;
  }
  if (field.key === 'max_bitrate') return Number(value) > 0 ? `${Number(value) / 1000} Mbps` : t('prefs.unlimited');
  const choice = field.options?.find((o) => o.value === value);
  return choice ? optionLabel(choice) : value || t('prefs.default');
}
function restore(settings: Record<string, string>) {
  Object.assign(draft.value, settings);
  review.value?.showModal();
}
function streamPresetLabel(preset: StreamPreset) {
  if (preset.name) return preset.name;
  if (preset.i18nKey) return t(preset.i18nKey);
  return preset.id;
}
function openPresetDialog() {
  creatingPreset.value = false;
  renamingPreset.value = false;
  presetNotice.value = undefined;
  streamPresets.value = loadStreamPresets();
  if (matchedPreset.value) {
    selectedPresetId.value = matchedPreset.value.id;
  } else if (!streamPresets.value.some((p) => p.id === selectedPresetId.value)) {
    selectedPresetId.value = streamPresets.value[0]?.id ?? '';
  }
  presetDialog.value?.showModal();
}
/** The result is shown next to the buttons as well, because that is where the user is looking. */
const presetNotice = ref<ToastInput>();
function savePresets(next: StreamPreset[], message: string, undoable = false) {
  const before = streamPresets.value;
  streamPresets.value = next;
  if (!saveStreamPresets(next)) {
    streamPresets.value = before;
    presetNotice.value = { tone: 'danger', message: t('prefs.presetSaveFailed') };
    emit('toast', presetNotice.value);
    return false;
  }
  presetNotice.value = {
    tone: 'ok',
    message,
    action: undoable
      ? {
          label: t('common.undo'),
          run: () => savePresets(undoStreamPresets(loadStreamPresets(), before, next), t('prefs.presetUndone')),
        }
      : undefined,
  };
  emit('toast', presetNotice.value);
  return true;
}
function selectStreamPresetTab(id: string) {
  selectedPresetId.value = id;
  renamingPreset.value = false;
  creatingPreset.value = false;
}
function startCreateStreamPreset() {
  creatingPreset.value = true;
  renamingPreset.value = false;
  newPresetName.value = '';
  nextTick(() => newPresetInput.value?.focus());
}
function confirmCreateStreamPreset() {
  const created = createStreamPresetFromDraft(newPresetName.value, draft.value);
  if (!created) return;
  if (!savePresets([...streamPresets.value, created], t('prefs.presetSaved', { name: created.name }))) return;
  selectedPresetId.value = created.id;
  creatingPreset.value = false;
  newPresetName.value = '';
}
function startRenameStreamPreset() {
  const target = selectedPresetItem.value;
  if (!target) return;
  renamingPreset.value = true;
  creatingPreset.value = false;
  renamePresetName.value = streamPresetLabel(target);
  nextTick(() => {
    renamePresetInput.value?.focus();
    renamePresetInput.value?.select();
  });
}
function confirmRenameStreamPreset() {
  const target = selectedPresetItem.value;
  const nextName = renamePresetName.value.trim();
  if (!target || !nextName) return;
  const next = updateStreamPreset(streamPresets.value, target.id, { name: nextName });
  if (!savePresets(next, t('prefs.presetUpdated', { name: nextName }), true)) return;
  renamingPreset.value = false;
  renamePresetName.value = '';
}
function updateSelectedStreamPresetFromDraft() {
  const target = selectedPresetItem.value;
  if (!target) return;
  const next = updateStreamPreset(streamPresets.value, target.id, { draft: draft.value });
  savePresets(next, t('prefs.presetUpdated', { name: streamPresetLabel(target) }), true);
}
function removeSelectedStreamPreset() {
  const target = selectedPresetItem.value;
  if (!target) return;
  const next = deleteStreamPreset(streamPresets.value, target.id);
  savePresets(next, t('prefs.presetDeleted', { name: streamPresetLabel(target) }), true);
  renamingPreset.value = false;
}
function resetStreamPresets() {
  savePresets(restoreDefaultStreamPresets(streamPresets.value), t('prefs.presetRestored'), true);
  renamingPreset.value = false;
  creatingPreset.value = false;
  if (!streamPresets.value.some((p) => p.id === selectedPresetId.value)) {
    selectedPresetId.value = streamPresets.value[0]?.id ?? '';
  }
}
function applyPreset() {
  const target = selectedPresetItem.value;
  if (!target) return;
  presetDialog.value?.close();
  restore(Object.fromEntries(presetFields.value.map((field) => [field.key, target.values[field.key]])));
}


function str(key: string): string {
  const v = draft.value[key];
  return v === undefined || v === null ? '' : String(v);
}

function setStr(key: string, val: string) {
  draft.value[key] = val;
}

/** The configuration file has kbps, the page shows Mbps like the rest of the console. */
function setMbps(key: string, mbps: string) {
  setStr(key, mbps === '' ? '' : String(Math.round(Number(mbps) * 1000)));
}

function isEnabled(field: ConfigSchemaField): boolean {
  return normalizeToggleValue(draft.value[field.key], field.default) === 'enabled';
}

const physicalHostDisplays = computed(() =>
  (hostDisplays.value?.displays ?? []).filter((d) => !d.isVirtual),
);
const activeDisplayIsVirtual = computed(() => {
  const snap = hostDisplays.value;
  if (!snap?.hasVirtualDisplay) return false;
  if (snap.activeDisplayId && snap.virtualDisplayId) {
    return snap.activeDisplayId === snap.virtualDisplayId;
  }
  return snap.displays.some((d) => d.isVirtual && d.index === snap.activeDisplayIndex);
});
function isHostDisplayActive(id: string, index: number) {
  const snap = hostDisplays.value;
  if (!snap) return false;
  if (snap.activeDisplayId) return snap.activeDisplayId === id;
  return snap.activeDisplayIndex >= 0 && snap.activeDisplayIndex === index;
}

function setEnabled(key: string, on: boolean) {
  draft.value[key] = on ? 'enabled' : 'disabled';
  if (key === 'virtual_display' && on) {
    draft.value.output_name = '';
  }
}

function backHoldEnabled(): boolean {
  const n = Number(str('back_button_timeout'));
  return Number.isFinite(n) && n >= 0;
}

function setBackHoldEnabled(on: boolean) {
  setStr('back_button_timeout', on ? '2000' : '-1');
}

function portRangePart(key: string, idx: 0 | 1): string {
  const raw = str(key).trim();
  if (!raw) return '';
  const parts = raw.split('-');
  return (parts[idx] ?? '').trim();
}

function setPortRangePart(key: string, idx: 0 | 1, rawInput: string) {
  const clean = rawInput.replace(/\D/g, '').slice(0, 5);
  const parts = [portRangePart(key, 0), portRangePart(key, 1)];
  parts[idx] = clean;
  if (!parts[0] && !parts[1]) {
    setStr(key, '');
  } else {
    setStr(key, `${parts[0]}-${parts[1]}`);
  }
}

function groupTitle(groupId: string): string {
  const key = `settings.groups.${groupId}.title`;
  return te(key) ? t(key) : groupId;
}

function fieldLabel(fieldKey: string): string {
  const key = `settings.schema.${fieldKey}.label`;
  return te(key) ? t(key) : fieldKey;
}

function fieldDesc(fieldKey: string): string {
  const key = `settings.schema.${fieldKey}.desc`;
  return te(key) ? t(key) : '';
}

function optionLabel(opt: ConfigSchemaOption): string {
  const base = opt.labelKey && te(opt.labelKey) ? t(opt.labelKey) : opt.fallbackLabel;
  return opt.recommended ? `${base}${t('common.recommendedSuffix')}` : base;
}

function scopeBadge(scope: ConfigSchemaField['scope']): string {
  if (scope === 'moonlight') return t('settings.scopeMoonlight');
  if (scope === 'play') return t('settings.scopePlay');
  return '';
}

function linkLabel(route: string): string {
  const key = `settings.links.${route}`;
  return te(key) ? t(key) : route;
}

function toggleAdvanced(groupId: string) {
  advancedOpen[groupId] = !advancedOpen[groupId];
}

async function loadConfig() {
  loading.value = true;
  loadFailed.value = false;
  try {
    const res = await api.getConfig();
    const rawSchema = res.schema as ConfigSchema | undefined;
    if (!rawSchema || !Array.isArray(rawSchema.groups) || !rawSchema.groups.some((g) => g.id === (props.network ? 'network' : 'general')) ||
        !Array.isArray(rawSchema.fields) || !rawSchema.fields.length) {
      loadFailed.value = true;
      return;
    }
    schema.value = rawSchema;

    const cleaned: Record<string, unknown> = { ...res };
    delete cleaned.status;
    delete cleaned.platform;
    delete cleaned.version;
    delete cleaned.schema;

    cleaned.global_prep_cmd = parsePrepCmds(cleaned.global_prep_cmd);

    original.value = JSON.parse(JSON.stringify(cleaned));
    const restored = restoreEdits(cleaned, edits.value, rawSchema);
    draft.value = restored.draft;
    prepCmds.value = restored.prepCmds;
  } catch (err) {
    emit('toast', { tone: 'danger', message: errorText(err, t) });
    loadFailed.value = true;
  } finally {
    loading.value = false;
  }
}

async function loadDisplays(refreshSchema = false) {
  displaysLoading.value = true;
  try {
    hostDisplays.value = await api.getDisplays();
    if (refreshSchema && pendingChanges.value === 0) {
      await loadConfig();
    }
  } catch {
    // Non-fatal: keep existing display state if transient poll fails.
  } finally {
    displaysLoading.value = false;
  }
}

async function destroyVirtualDisplay() {
  if (destroyingVirtualDisplay.value) return;
  destroyingVirtualDisplay.value = true;
  try {
    const res = await api.destroyVirtualDisplay();
    hostDisplays.value = res;
    emit('toast', {
      tone: 'ok',
      message: res.existed === false ? t('prefs.virtualDisplayInactive') : t('prefs.virtualDisplayDestroyed'),
    });
  } catch (err) {
    emit('toast', {
      tone: 'danger',
      message: errorText(err, t, 'prefs.virtualDisplayDestroyFailed'),
    });
  } finally {
    destroyingVirtualDisplay.value = false;
    confirmingDestroy.value = false;
  }
}

async function loadLoginItem() {
  if (!props.isNative) return;
  try {
    loginItem.value = await mizarBridge.getLoginItem();
  } catch (_) {
    loginItem.value = null;
  }
}

async function toggleLoginItem(enabled: boolean) {
  loginItemBusy.value = true;
  try {
    const next = await mizarBridge.setLoginItem(enabled);
    loginItem.value = next;
    emit('toast', { tone: 'ok', message: t('settings.loginItemUpdated') });
  } catch (_) {
    emit('toast', {
      tone: 'danger',
      message: t('settings.loginItemFailed'),
      action: { label: t('common.retry'), run: () => void toggleLoginItem(enabled) },
    });
  } finally {
    loginItemBusy.value = false;
  }
}

function discard() {
  draft.value = { ...defaults.value, ...JSON.parse(JSON.stringify(original.value)) };
  prepCmds.value = parsePrepCmds(original.value.global_prep_cmd);
}

async function pickDirectory(field: ConfigSchemaField) {
  const picked = await mizarBridge.pickDirectory({ title: fieldLabel(field.key) });
  if (picked) setStr(field.key, picked);
}

async function save(andRestart = false) {
  confirmingRestart.value = false;
  const invalid = changed.value.find((f) => !validValue(f, str(f.key)));
  if (invalid) {
    emit('toast', { tone: 'danger', message: t('prefs.invalid', { label: fieldLabel(invalid.key) }) });
    return;
  }
  saving.value = true;
  try {
    const payload = buildConfigPayload(combinedDraft.value, original.value, schema.value);
    const res = await api.saveConfig(payload);
    if (!res?.status) {
      emit('toast', { tone: 'danger', message: hostReasonText(res?.error, t) || t('common.unknownError') });
      return;
    }
    if (andRestart) {
      original.value = JSON.parse(JSON.stringify(combinedDraft.value));
      const restarting = await runHostPower('restart', {
        t, toast: (toast) => emit('toast', toast), done: 'settings.restartingToast', failed: 'settings.restartFailed',
      });
      // Without a restart the page goes on, and has to show which settings still wait for one.
      if (!restarting) await loadConfig();
    } else {
      emit('toast', { tone: 'ok', message: t('settings.savedToast') });
      edits.value = {};
      await loadConfig();
      void loadDisplays();
    }
  } catch (err) {
    emit('toast', { tone: 'danger', message: errorText(err, t) });
  } finally {
    saving.value = false;
  }
}

function openPasswordEditor() {
  const user = props.adminUsername || '';
  pwForm.value = {
    currentUsername: user,
    currentPassword: '',
    newUsername: user,
    newPassword: '',
    confirmNewPassword: '',
  };
  showPw.current = false;
  showPw.next = false;
  showPw.confirm = false;
  pwEditing.value = true;
}

function closePasswordEditor() {
  pwEditing.value = false;
  pwForm.value = { currentUsername: '', currentPassword: '', newUsername: '', newPassword: '', confirmNewPassword: '' };
}

async function updatePassword() {
  const isInitialRemoteSetup = !props.credentialsConfigured;
  const currentUser = (props.adminUsername || pwForm.value.currentUsername).trim();
  const targetUser = (pwForm.value.newUsername || (isInitialRemoteSetup ? 'admin' : currentUser)).trim();
  if (!targetUser) {
    emit('toast', { tone: 'danger', message: t('auth.passwordRequired') });
    return;
  }
  if (!isInitialRemoteSetup && !pwForm.value.currentPassword) {
    emit('toast', { tone: 'danger', message: t('settings.password.currentRequired') });
    return;
  }
  if ([...pwForm.value.newPassword].length < 8) {
    emit('toast', { tone: 'danger', message: t('auth.passwordTooShort') });
    return;
  }
  if (!pwForm.value.newPassword || pwForm.value.newPassword !== pwForm.value.confirmNewPassword) {
    emit('toast', { tone: 'danger', message: t('auth.passwordMismatch') });
    return;
  }
  pwBusy.value = true;
  try {
    const res = await api.savePassword(
      isInitialRemoteSetup
        ? {
            currentUsername: '',
            currentPassword: '',
            newUsername: targetUser,
            newPassword: pwForm.value.newPassword,
            confirmNewPassword: pwForm.value.confirmNewPassword,
          }
        : {
            currentUsername: currentUser,
            currentPassword: pwForm.value.currentPassword,
            newUsername: targetUser,
            newPassword: pwForm.value.newPassword,
            confirmNewPassword: pwForm.value.confirmNewPassword,
          },
    );
    if (res?.status) {
      emit('toast', {
        tone: 'ok',
        message: isInitialRemoteSetup ? t('settings.password.enabledToast') : t('settings.password.updatedToast'),
      });
      closePasswordEditor();
      emit('credentials-updated');
    } else {
      emit('toast', { tone: 'danger', message: hostReasonText(res?.error, t) || t('common.unknownError') });
    }
  } catch (err) {
    emit('toast', { tone: 'danger', message: errorText(err, t) });
  } finally {
    pwBusy.value = false;
  }
}

onMounted(() => {
  loadConfig();
  loadLoginItem();
  void loadDisplays();
});
</script>

<template>
  <div class="mz-stack">
    <PageTabs v-model="active" :tabs="markedTabs" :label="t('tabs.label')">
      <button v-if="!network" type="button" class="mz-btn mz-btn-sm" :disabled="!schema.fields.length" @click="openPresetDialog">
        <WandSparkles :size="14" /><span class="preset-name">{{ t('prefs.preset') }} · {{ currentPresetLabel }}</span>
      </button>
      <SettingsBackup :schema="schema" :values="draft" @restore="restore" @toast="emit('toast', $event)" />
      <button type="button" class="mz-btn mz-btn-sm" :title="t('prefs.restoreConfirm')" :disabled="!schema.fields.length" @click="resetGroup(active)">
        <RotateCcw :size="14" />{{ t('prefs.resetGroup') }}
      </button>
    </PageTabs>
    <div v-if="loading && orderedGroups.length === 0" class="mz-card">
      <div class="mz-hint">{{ t('common.loading') }}</div>
    </div>

    <div v-if="loadFailed" class="mz-status-banner" role="alert">
      {{ t('prefs.unavailable') }}<button class="mz-btn mz-btn-sm" @click="loadConfig">{{ t('common.retry') }}</button>
    </div>
    <div v-if="!loadFailed && pendingRestart.size" class="mz-status-banner restart">
      <span><RotateCw :size="14" /> {{ t('prefs.pending') }} · {{ [...pendingRestart].map(fieldLabel).join('、') }}</span>
      <button class="mz-btn mz-btn-sm" @click="emit('navigate', { route: 'logs', tab: 'maintenance', focus: 'restart-engine' })">{{ t('logs.restartEngine') }}</button>
    </div>
    <section v-for="group in shownGroups" v-show="!loadFailed" :key="group.id" class="mz-card">
      <div class="mz-card-head">
        <h2 class="mz-card-title">
          <component :is="group.icon" :size="16" />
          {{ groupTitle(group.id) }}
        </h2>
        <StatusPill v-if="group.id === 'security'" :tone="remoteAccessEnabled ? 'ok' : 'warn'" dot>
          {{ remoteAccessEnabled ? t('overview.remoteAccessOn') : t('overview.remoteAccessOff') }}
        </StatusPill>
      </div>

      <div v-if="group.id === 'display' && hostDisplays" class="mz-form-row">
        <div class="mz-form-row-meta">
          <div class="mz-form-row-label">
            <span class="mz-label">{{ t('prefs.hostDisplays') }}</span>
            <span class="mz-pill" :class="hostDisplays.hasVirtualDisplay ? 'ok' : 'neutral'">
              {{ hostDisplays.hasVirtualDisplay ? t('prefs.virtualDisplayActive') : t('prefs.virtualDisplayInactive') }}
              <template v-if="activeDisplayIsVirtual"> · {{ t('prefs.capturingBadge') }}</template>
            </span>
          </div>
          <template v-if="physicalHostDisplays.length">
            <div v-for="d in physicalHostDisplays" :key="d.id || d.name || d.index" class="mz-hint tabular">
              {{ d.label || d.name }}
              <template v-if="d.isPrimary"> · {{ t('prefs.mainDisplayBadge') }}</template>
              <template v-if="isHostDisplayActive(d.id || d.name, d.index)"> · {{ t('prefs.capturingBadge') }}</template>
            </div>
          </template>
          <div v-else class="mz-hint">{{ t('prefs.noPhysicalDisplays') }}</div>
        </div>
        <div class="mz-row">
          <button
            v-if="hostDisplays.hasVirtualDisplay"
            type="button"
            class="mz-btn mz-btn-danger mz-btn-sm"
            :disabled="destroyingVirtualDisplay || hostDisplays.activeSessions > 1"
            :title="hostDisplays.activeSessions > 1 ? t('prefs.virtualDisplayMultiSessionHint') : ''"
            @click="confirmingDestroy = true"
          >
            <Trash2 :size="14" />{{ t('prefs.destroyVirtualDisplay') }}
          </button>
          <button type="button" class="mz-btn mz-btn-sm" :disabled="displaysLoading" @click="loadDisplays(true)">
            <RefreshCw :size="14" :class="{ 'mz-spin': displaysLoading }" />{{ t('common.refresh') }}
          </button>
        </div>
      </div>

      <div v-if="group.id === 'encoding' && encoder && encoder.state !== 'ready'" class="mz-alert warn group-status">
        {{ t('prefs.probe_' + encoder.state) }}
      </div>

      <!-- Native Launch at Login inside General -->
      <div v-if="group.id === 'general' && isNative && loginItem !== null" id="login-item" class="mz-form-row">
        <div class="mz-form-row-meta">
          <div class="mz-label">{{ t('settings.loginItemTitle') }}</div>
          <div class="mz-hint">{{ t('settings.loginItemSub') }}</div>
        </div>
        <ToggleSwitch :model-value="Boolean(loginItem)" :disabled="loginItemBusy" @update:model-value="toggleLoginItem" />
      </div>

      <template v-for="section in (['primaryFields','advancedFields'] as const)" :key="section">
        <div v-if="section === 'advancedFields' && group.advancedFields.length" class="mz-section-adv">
          <button type="button" class="mz-section-adv-toggle" :aria-expanded="!!advancedOpen[group.id]" @click="toggleAdvanced(group.id)">
            <span class="mz-row"><Sliders :size="14" />{{ t('settings.sectionAdvanced') }} · {{ group.advancedFields.length }}</span>
            <ChevronUp v-if="advancedOpen[group.id]" :size="16" /><ChevronDown v-else :size="16" />
          </button>
        </div>
        <template v-if="section === 'primaryFields' || advancedOpen[group.id]">
          <template v-for="field in group[section]" :key="field.key">
            <!-- Prep Commands List -->
            <div v-if="field.type === 'prep_cmds'" :id="settingElementId(field.key)" class="mz-form-row stacked">
              <div class="mz-row-between">
                <div class="mz-form-row-meta">
                  <div class="mz-label">{{ fieldLabel(field.key) }}</div>
                  <div v-if="fieldDesc(field.key)" class="mz-hint">{{ fieldDesc(field.key) }}</div>
                </div>
                <button type="button" class="mz-btn mz-btn-sm" @click="prepCmds.push({ do: '', undo: '' })">
                  <Plus :size="13" />
                  {{ t('common.add') }}
                </button>
              </div>
              <div v-for="(pair, idx) in prepCmds" :key="idx" class="prep-pair">
                <input v-model="pair.do" class="mz-input mono" :placeholder="t('apps.doCmd')" />
                <input v-model="pair.undo" class="mz-input mono" :placeholder="t('apps.undoCmd')" />
                <button type="button" class="mz-btn mz-btn-danger mz-btn-icon" :aria-label="t('common.delete')" @click="prepCmds.splice(idx, 1)">
                  <Trash2 :size="14" />
                </button>
              </div>
            </div>

            <!-- Keybindings Visual Editor -->
            <div v-else-if="field.type === 'keybindings'" :id="settingElementId(field.key)" class="mz-form-row stacked">
              <div class="mz-form-row-meta">
                <div class="mz-form-row-label">
                  <span class="mz-label">{{ fieldLabel(field.key) }}</span>
                  <i v-if="changeKeys.includes(field.key)" class="edited" :title="t('prefs.changed')" />
                  <span v-if="pendingRestart.has(field.key)" class="mz-pill warn">{{ t('prefs.restart') }}</span>
                  <button v-if="str(field.key) !== field.default" type="button" class="reset"
                    :title="t('prefs.reset')" :aria-label="t('prefs.reset') + ' ' + fieldLabel(field.key)" @click="resetField(field)">
                    <RotateCcw :size="12" />
                  </button>
                </div>
                <div v-if="fieldDesc(field.key)" class="mz-hint">{{ fieldDesc(field.key) }}</div>
              </div>
              <KeybindingsEditor :model-value="str(field.key)" @update:model-value="setStr(field.key, $event)" />
            </div>

            <div v-else :id="settingElementId(field.key)" class="mz-form-row">
              <div class="mz-form-row-meta">
                <div class="mz-form-row-label">
                  <span class="mz-label">{{ fieldLabel(field.key) }}</span>
                  <i v-if="changeKeys.includes(field.key)" class="edited" :title="t('prefs.changed')" />
                  <span v-if="pendingRestart.has(field.key)" class="mz-pill warn">{{ t('prefs.restart') }}</span>
                  <button v-if="!privateField(field) && str(field.key) !== field.default" type="button" class="reset"
                    :title="t('prefs.reset')" :aria-label="t('prefs.reset') + ' ' + fieldLabel(field.key)" @click="resetField(field)">
                    <RotateCcw :size="12" />
                  </button>
                  <span v-if="scopeBadge(field.scope)" class="mz-pill neutral">
                    {{ scopeBadge(field.scope) }}
                  </span>
                  <span v-if="engineNote(field.key)" class="mz-pill" :class="engineNote(field.key)?.tone">
                    {{ engineNote(field.key)?.text }}
                  </span>
                  <button
                    v-if="field.linkRoute"
                    type="button"
                    class="mz-btn mz-btn-ghost mz-btn-sm mz-btn-inline"
                    @click="emit('navigate', field.linkRoute as AdminRouteName)"
                  >
                    <span>{{ linkLabel(field.linkRoute) }}</span>
                    <ArrowRight :size="12" />
                  </button>
                </div>
                <div v-if="pendingRestart.has(field.key) && schema.startupValues?.[field.key] != null && !privateField(field)" class="mz-hint">
                  {{ t('prefs.atStartup', { value: display(field, schema.startupValues[field.key]) }) }}
                  · {{ t('prefs.savedValue', { value: display(field, original[field.key]) }) }}
                </div>
                <div v-if="fieldDesc(field.key)" class="mz-hint">{{ fieldDesc(field.key) }}</div>
              </div>

              <ToggleSwitch
                v-if="field.type === 'bool'"
                :label="fieldLabel(field.key)" :model-value="isEnabled(field)"
                @update:model-value="setEnabled(field.key, $event)"
              />

              <div v-else-if="field.type === 'enum'" class="mz-form-row-control">
                <select
                  class="mz-select"
                  :aria-label="fieldLabel(field.key)" :value="str(field.key) || field.default"
                  @change="setStr(field.key, ($event.target as HTMLSelectElement).value)"
                >
                  <option v-for="opt in field.options || []" :key="opt.value" :value="opt.value">
                    {{ optionLabel(opt) }}
                  </option>
                </select>
              </div>

              <div v-else-if="field.key === 'back_button_timeout'" class="mz-form-row-control">
                <ToggleSwitch
                  :label="fieldLabel(field.key)"
                  :model-value="backHoldEnabled()"
                  @update:model-value="setBackHoldEnabled"
                />
                <input
                  v-if="backHoldEnabled()"
                  type="number"
                  class="mz-input tabular"
                  min="100"
                  max="10000"
                  step="100"
                  :aria-label="fieldLabel(field.key)"
                  :value="str(field.key)"
                  @input="setStr(field.key, ($event.target as HTMLInputElement).value)"
                />
              </div>

              <div v-else-if="field.key === 'max_bitrate'" class="mz-form-row-control">
                <input
                  type="number"
                  class="mz-input tabular"
                  min="0"
                  step="any"
                  :aria-label="fieldLabel(field.key)"
                  :value="str(field.key) === '' ? '' : Number(str(field.key)) / 1000"
                  @input="setMbps(field.key, ($event.target as HTMLInputElement).value)"
                />
                <span class="mz-hint">Mbps</span>
              </div>

              <div v-else-if="field.type === 'port_range'" class="mz-form-row-control">
                <input
                  type="number"
                  class="mz-input tabular"
                  min="1024"
                  max="65535"
                  :placeholder="t('settings.portRange.start')"
                  :aria-label="t('settings.portRange.start')"
                  :value="portRangePart(field.key, 0)"
                  @input="setPortRangePart(field.key, 0, ($event.target as HTMLInputElement).value)"
                />
                <span class="mz-hint">–</span>
                <input
                  type="number"
                  class="mz-input tabular"
                  min="1024"
                  max="65535"
                  :placeholder="t('settings.portRange.end')"
                  :aria-label="t('settings.portRange.end')"
                  :value="portRangePart(field.key, 1)"
                  @input="setPortRangePart(field.key, 1, ($event.target as HTMLInputElement).value)"
                />
              </div>

              <div v-else-if="field.type === 'int' || field.type === 'double'" class="mz-form-row-control">
                <input
                  type="number"
                  class="mz-input tabular"
                  :min="field.min"
                  :max="field.max"
                  :step="field.step ?? (field.type === 'int' ? 1 : 0.1)"
                  :placeholder="field.placeholder || (field.default === '' ? t('common.auto') : undefined)"
                  :aria-label="fieldLabel(field.key)" :value="str(field.key)"
                  @input="setStr(field.key, ($event.target as HTMLInputElement).value)"
                />
              </div>

              <div v-else-if="field.type === 'directory'" class="mz-form-row-control wide">
                <div class="mz-input-group">
                  <input
                    class="mz-input mono"
                    :placeholder="field.placeholder"
                    :aria-label="fieldLabel(field.key)" :value="str(field.key)"
                    @input="setStr(field.key, ($event.target as HTMLInputElement).value)"
                  />
                  <button v-if="isNative" type="button" class="mz-btn" @click="pickDirectory(field)">
                    <FolderOpen :size="14" />
                    {{ t('common.browseDir') }}
                  </button>
                </div>
              </div>

              <div v-else class="mz-form-row-control">
                <input
                  :type="field.type === 'password' ? 'password' : 'text'"
                  class="mz-input"
                  :autocomplete="field.type === 'password' ? 'new-password' : 'off'"
                  :placeholder="field.placeholder"
                  :aria-label="fieldLabel(field.key)" :value="str(field.key)"
                  @input="setStr(field.key, ($event.target as HTMLInputElement).value)"
                />
              </div>
            </div>
          </template>
        </template>
      </template>

      <!-- Admin Credentials inside Security -->
      <div v-if="group.id === 'security'" class="mz-security-block">
        <div id="admin-account" class="mz-form-row">
          <div class="mz-form-row-meta">
            <div class="mz-label">{{ credentialsConfigured ? t('settings.securityTitle') : t('settings.securitySetupTitle') }}</div>
            <div class="mz-hint">{{ credentialsConfigured ? t('settings.securitySub') : t('settings.securitySetupSub') }}</div>
          </div>
          <div v-if="credentialsConfigured && !pwEditing" class="mz-row">
            <span v-if="adminUsername" class="mz-pill neutral">{{ t('settings.password.accountBadge', { user: adminUsername }) }}</span>
            <button type="button" class="mz-btn mz-btn-sm" @click="openPasswordEditor">
              {{ t('settings.password.changeBtn') }}
            </button>
          </div>
        </div>

        <form v-if="!credentialsConfigured || pwEditing" class="mz-stack pw-form" @submit.prevent="updatePassword">
          <div v-if="credentialsConfigured && !adminUsername" class="mz-field">
            <label class="mz-label">{{ t('settings.password.currentUser') }}</label>
            <input v-model="pwForm.currentUsername" class="mz-input" autocomplete="username" required />
          </div>

          <div v-if="credentialsConfigured" class="mz-field">
            <label class="mz-label">{{ t('settings.password.currentPass') }}</label>
            <div class="pw-input-wrap">
              <input v-model="pwForm.currentPassword" :type="showPw.current ? 'text' : 'password'" class="mz-input" autocomplete="current-password" required />
              <button type="button" class="mz-btn mz-btn-ghost mz-btn-icon pw-eye" :aria-label="t('settings.password.toggleVisibility')" @click="showPw.current = !showPw.current">
                <EyeOff v-if="showPw.current" :size="15" /><Eye v-else :size="15" />
              </button>
            </div>
          </div>

          <div class="mz-field">
            <label class="mz-label">{{ credentialsConfigured ? t('settings.password.newUser') : t('settings.password.username') }}</label>
            <input
              v-model="pwForm.newUsername"
              class="mz-input"
              :placeholder="credentialsConfigured ? (adminUsername || '') : 'admin'"
              autocomplete="username"
            />
            <span v-if="credentialsConfigured" class="mz-hint">{{ t('settings.password.newUserHint') }}</span>
          </div>

          <div class="mz-grid-2">
            <div class="mz-field">
              <label class="mz-label">{{ credentialsConfigured ? t('settings.password.newPass') : t('settings.password.pass') }}</label>
              <div class="pw-input-wrap">
                <input v-model="pwForm.newPassword" :type="showPw.next ? 'text' : 'password'" class="mz-input" autocomplete="new-password" required />
                <button type="button" class="mz-btn mz-btn-ghost mz-btn-icon pw-eye" :aria-label="t('settings.password.toggleVisibility')" @click="showPw.next = !showPw.next">
                  <EyeOff v-if="showPw.next" :size="15" /><Eye v-else :size="15" />
                </button>
              </div>
            </div>
            <div class="mz-field">
              <label class="mz-label">{{ t('settings.password.confirmPass') }}</label>
              <div class="pw-input-wrap">
                <input v-model="pwForm.confirmNewPassword" :type="showPw.confirm ? 'text' : 'password'" class="mz-input" autocomplete="new-password" required />
                <button type="button" class="mz-btn mz-btn-ghost mz-btn-icon pw-eye" :aria-label="t('settings.password.toggleVisibility')" @click="showPw.confirm = !showPw.confirm">
                  <EyeOff v-if="showPw.confirm" :size="15" /><Eye v-else :size="15" />
                </button>
              </div>
            </div>
          </div>

          <div class="mz-row pw-actions">
            <button v-if="credentialsConfigured" type="button" class="mz-btn" :disabled="pwBusy" @click="closePasswordEditor">
              {{ t('common.cancel') }}
            </button>
            <button type="submit" class="mz-btn mz-btn-primary" :disabled="pwBusy">
              {{ credentialsConfigured ? t('settings.password.updateBtn') : t('settings.password.enableBtn') }}
            </button>
          </div>
        </form>
      </div>

    </section>

    <dialog ref="presetDialog" class="mz-sheet" aria-labelledby="preset-title">
      <div class="mz-card-head">
        <h3 class="mz-card-title" id="preset-title"><WandSparkles :size="16" />{{ t('prefs.preset') }}</h3>
        <button class="mz-btn mz-btn-icon mz-btn-ghost" :aria-label="t('common.close')" @click="presetDialog?.close()"><X :size="16" /></button>
      </div>
      <div class="mz-tabs">
        <button
          v-for="preset in streamPresets"
          :key="preset.id"
          class="mz-btn mz-btn-sm mz-btn-ghost"
          :class="{ selected: selectedPresetItem?.id === preset.id }"
          :aria-pressed="selectedPresetItem?.id === preset.id"
          @click="selectStreamPresetTab(preset.id)"
        >
          {{ streamPresetLabel(preset) }}
        </button>
        <button class="mz-btn mz-btn-sm" @click="startCreateStreamPreset">
          <Plus :size="13" />{{ t('prefs.presetSaveCurrent') }}
        </button>
      </div>
      <div v-if="creatingPreset" class="preset-inline-form">
        <input
          ref="newPresetInput"
          v-model="newPresetName"
          type="text"
          class="mz-input"
          maxlength="32"
          :placeholder="t('prefs.presetNamePlaceholder')"
          @keydown.enter.prevent="confirmCreateStreamPreset"
          @keydown.esc.prevent="creatingPreset = false"
        />
        <button class="mz-btn mz-btn-sm mz-btn-primary" :disabled="!newPresetName.trim()" @click="confirmCreateStreamPreset">
          <Check :size="13" />{{ t('common.save') }}
        </button>
        <button class="mz-btn mz-btn-sm" @click="creatingPreset = false">
          <X :size="13" />
        </button>
      </div>
      <div class="preset-toolbar">
        <template v-if="selectedPresetItem">
          <div v-if="renamingPreset" class="preset-inline-form preset-inline-form-grow">
            <input
              ref="renamePresetInput"
              v-model="renamePresetName"
              type="text"
              class="mz-input"
              maxlength="32"
              :placeholder="t('prefs.presetNamePlaceholder')"
              @keydown.enter.prevent="confirmRenameStreamPreset"
              @keydown.esc.prevent="renamingPreset = false"
            />
            <button class="mz-btn mz-btn-sm mz-btn-primary" :disabled="!renamePresetName.trim()" @click="confirmRenameStreamPreset">
              <Check :size="13" />
            </button>
            <button class="mz-btn mz-btn-sm" @click="renamingPreset = false">
              <X :size="13" />
            </button>
          </div>
          <div v-else class="preset-toolbar-actions">
            <button class="mz-btn mz-btn-sm mz-btn-ghost" @click="startRenameStreamPreset">
              <Pencil :size="13" />{{ t('prefs.presetRename') }}
            </button>
            <button class="mz-btn mz-btn-sm mz-btn-ghost" @click="updateSelectedStreamPresetFromDraft">
              <RefreshCw :size="13" />{{ t('prefs.presetUpdateFromDraft') }}
            </button>
            <button class="mz-btn mz-btn-sm mz-btn-ghost preset-delete-btn" @click="removeSelectedStreamPreset">
              <Trash2 :size="13" />{{ t('common.delete') }}
            </button>
          </div>
        </template>
        <button class="mz-btn mz-btn-sm mz-btn-ghost preset-restore-btn" @click="resetStreamPresets">
          <RotateCcw :size="13" />{{ t('prefs.presetRestoreDefaults') }}
        </button>
      </div>
      <div v-if="presetNotice" class="mz-alert preset-notice" :class="presetNotice.tone">
        <span>{{ presetNotice.message }}</span>
        <button v-if="presetNotice.action" class="mz-btn mz-btn-sm" @click="presetNotice.action.run">{{ presetNotice.action.label }}</button>
      </div>
      <template v-if="selectedPresetItem">
        <p class="mz-hint">{{ t('prefs.presetHint') }}</p>
        <div class="diff captions"><span>{{ t('prefs.field') }}</span><span>{{ t('prefs.next') }}</span><span>{{ t('prefs.preset') }}</span></div>
        <div v-for="field in presetFields" :key="field.key" class="diff">
          <span>{{ fieldLabel(field.key) }}</span>
          <span>{{ display(field, draft[field.key]) }}</span>
          <span>{{ display(field, selectedPresetItem.values[field.key]) }}</span>
        </div>
        <button class="mz-btn mz-btn-primary apply" @click="applyPreset">{{ t('prefs.apply') }}</button>
      </template>
      <p v-else class="mz-hint">{{ t('prefs.presetEmpty') }}</p>
    </dialog>
    <dialog ref="review" class="mz-sheet" aria-labelledby="diff-title">
      <div class="mz-card-head">
        <h3 class="mz-card-title" id="diff-title">{{ t('settings.unsavedCount', { count: pendingChanges }) }}</h3>
        <button class="mz-btn mz-btn-icon mz-btn-ghost" :aria-label="t('common.close')" @click="review?.close()"><X :size="16" /></button>
      </div>
      <div class="diff captions"><span>{{ t('prefs.field') }}</span><span>{{ t('prefs.old') }}</span><span>{{ t('prefs.next') }}</span></div>
      <div v-for="field in changed" :key="field.key" class="diff">
        <span>{{ fieldLabel(field.key) }}<small>{{ t(field.requiresRestart ? 'prefs.restart' : 'prefs.applyNow') }}</small></span>
        <span>{{ display(field, original[field.key]) }}</span>
        <span>{{ display(field, combinedDraft[field.key]) }}</span>
      </div>
      <button class="mz-btn mz-btn-primary apply" @click="review?.close()">{{ t('common.close') }}</button>
    </dialog>
    <ConfirmModal :open="confirmingRestart" :title="t('prefs.restartSettings')" :body="t('prefs.runAfter')" :busy="saving" :sessions="sessions"
      :confirm-label="t('live.restart')" danger @confirm="save(true)" @cancel="confirmingRestart = false" />
    <ConfirmModal :open="confirmingDestroy" :title="t('prefs.destroyVirtualDisplayTitle')" :body="t('prefs.destroyVirtualDisplayBody')"
      :busy="destroyingVirtualDisplay" :sessions="sessions" :confirm-label="t('prefs.destroyVirtualDisplay')" danger
      @confirm="destroyVirtualDisplay" @cancel="confirmingDestroy = false" />

    <div v-if="pendingChanges > 0" class="mz-save-bar">
      <div class="mz-row">
        <Activity :size="16" />
        <span class="mz-label">{{ t('settings.unsavedCount', { count: pendingChanges }) }}</span>
        <span v-if="!needsRestart" class="mz-pill ok">{{ t('settings.hotApplyHint') }}</span>
      </div>
      <div class="mz-row">
        <button class="mz-btn mz-btn-ghost mz-btn-sm" @click="review?.showModal()">{{ t('prefs.preview') }}</button>
        <button type="button" class="mz-btn mz-btn-sm" :disabled="saving" @click="discard">{{ t('settings.discard') }}</button>
        <button
          type="button"
          class="mz-btn mz-btn-sm"
          :class="{ 'mz-btn-primary': !needsRestart }"
          :disabled="saving"
          @click="save(false)"
        >
          <Save :size="14" />
          {{ t('settings.saveChanges') }}
        </button>
        <button v-if="needsRestart" type="button" class="mz-btn mz-btn-sm mz-btn-primary" :disabled="saving" @click="confirmingRestart = true">
          <RotateCw :size="14" />
          {{ t('settings.saveAndRestart') }}
        </button>
      </div>
    </div>
  </div>
</template>

<style scoped>
.preset-name { max-width: 220px; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.group-status { margin-bottom: 12px; }
.mz-save-bar .mz-row { display: flex; gap: 8px; align-items: center; flex-wrap: wrap; }
.restart { margin: 0; }
.restart span { flex: 1; min-width: min(240px,100%); overflow-wrap: anywhere; }
.edited { width: 6px; height: 6px; display: inline-block; border-radius: 50%; background: var(--mz-accent); }
.reset { padding: 2px; line-height: 0; border: 0; color: var(--mz-text-muted); cursor: pointer; background: none; }
.reset:hover { color: var(--mz-accent); }
.diff { display: grid; grid-template-columns: 1.55fr 1fr 1fr; align-items: center; gap: 10px; padding: 9px 0; border-bottom: 1px solid var(--mz-divider); font-size: var(--mz-font-body); overflow-wrap: anywhere; }
.diff:not(.captions) span:last-child { color: var(--mz-accent); }
.preset-toolbar { display: flex; align-items: center; justify-content: space-between; gap: 8px; flex-wrap: wrap; margin-top: 10px; padding-top: 10px; border-top: 1px solid var(--mz-divider); }
.preset-toolbar-actions { display: flex; align-items: center; gap: 6px; flex-wrap: wrap; }
.preset-notice { align-items: center; justify-content: space-between; margin-top: 10px; }
.preset-inline-form { display: flex; align-items: center; gap: 6px; margin-top: 10px; }
.preset-inline-form-grow { flex: 1; min-width: 180px; margin-top: 0; }
.preset-inline-form .mz-input { flex: 1; min-width: 0; }
.preset-delete-btn:hover { color: var(--mz-danger, #ef4444); }
.preset-restore-btn { margin-left: auto; }
.captions, .diff small { font-size: var(--mz-font-note); color: var(--mz-text-muted); }
.diff small { display: block; }
.apply { display: flex; margin: 16px 0 0 auto; }
.prep-pair { display: flex; align-items: center; gap: 8px; }
.prep-pair .mz-input { flex: 1; min-width: 0; }
.pw-form { padding: 4px 0 2px; gap: 12px; max-width: 520px; }
.pw-input-wrap { position: relative; display: flex; align-items: center; }
.pw-input-wrap .mz-input { width: 100%; padding-right: 36px; }
.pw-eye { position: absolute; right: 3px; width: 28px; height: 28px; min-height: 0; }
.pw-actions { justify-content: flex-end; }
@media(max-width: 540px) {
  .mz-save-bar { bottom: 6px; padding: 10px; gap: 6px; }
}
</style>
