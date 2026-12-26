<script setup lang="ts">
import { computed, nextTick, onMounted, reactive, ref, watch } from 'vue';
import { useI18n } from 'vue-i18n';
import {
  Activity,
  ArrowRight,
  Check,
  RotateCcw, Search, X, WandSparkles,
  ChevronDown,
  ChevronUp,
  Cpu,
  Eye,
  EyeOff,
  FolderOpen,
  FolderUp,
  Gamepad2,
  KeyRound,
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
import { api, ApiError, type ActiveSession, type HostDisplaysSnapshot } from '../lib/api';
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
import { runHostPower } from '../lib/hostPower';
import { mizarBridge } from '../lib/mizarBridge';
import type { AdminRouteName } from '../lib/router';
import type { ToastInput } from '../lib/toasts';

const props = defineProps<{
  network: boolean;
  initialGroup?: string;
  sessions: ActiveSession[];
  isNative: boolean;
  credentialsConfigured: boolean;
  adminUsername?: string;
  remoteAccessEnabled: boolean;
}>();

const emit = defineEmits<{
  (e: 'navigate', route: AdminRouteName): void;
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
      (f) => f.group === group.id && matches(f) && isFieldVisible(f, draft.value, defaults.value),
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

const query = ref('');
const active = ref(props.initialGroup || (props.network ? 'network' : 'general'));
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
const networkGroup = (group: string) => group === 'network' || group === 'security';
const unsaved = computed(() => pickEdits(combinedDraft.value, original.value, schema.value));
const changeKeys = computed(() => Object.keys(unsaved.value));
const changed = computed(() => schema.value.fields.filter((field) => changeKeys.value.includes(field.key)));
const pendingChanges = computed(() => changeKeys.value.length);
const needsRestart = computed(() => changed.value.some((f) => f.requiresRestart));
const encoder = computed(() => schema.value.encoder);
function codecState(mode: number, disabled: boolean) {
  if (disabled) return t('prefs.codecDisabled');
  if (mode < 2) return t('prefs.codecUnavailable');
  return mode >= 3 ? t('prefs.codec10bit') : t('prefs.codec8bit');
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
const search = computed(() => query.value.trim().toLowerCase());
const categories = computed(() => orderedGroups.value.filter((group) => networkGroup(group.id) === props.network));
const shownGroups = computed(() => {
  if (!search.value) return categories.value.filter((g) => g.id === active.value);
  return orderedGroups.value.filter((g) => g.primaryFields.length || g.advancedFields.length);
});
watch(() => props.network, (network) => {
  active.value = network ? 'network' : 'general';
  query.value = '';
});
watch(unsaved, (value) => { edits.value = value; });

function matches(field: ConfigSchemaField) {
  if (!search.value) return true;
  const keys = ['settings.schema.' + field.key + '.label', 'settings.groups.' + field.group + '.title'];
  const labels = keys.flatMap((key) => ['zh', 'en'].map((lang) => te(key, lang) ? t(key, {}, { locale: lang }) : ''));
  return [field.key, fieldDesc(field.key), ...labels].some((v) => v.toLowerCase().includes(search.value));
}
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

function groupSubtitle(groupId: string): string {
  const key = `settings.groups.${groupId}.sub`;
  return te(key) ? t(key) : '';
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
    emit('toast', { tone: 'danger', message: err instanceof Error ? err.message : t('common.unknownError') });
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
      message: err instanceof Error ? err.message : t('prefs.virtualDisplayDestroyFailed'),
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
      emit('toast', { tone: 'danger', message: res?.error || t('common.unknownError') });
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
    emit('toast', { tone: 'danger', message: err instanceof Error ? err.message : t('common.unknownError') });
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
      emit('toast', { tone: 'danger', message: res?.error || t('common.unknownError') });
    }
  } catch (err) {
    emit('toast', { tone: 'danger', message: err instanceof ApiError ? err.message : t('common.unknownError') });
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
    <div v-if="loading && orderedGroups.length === 0" class="mz-card">
      <div class="mz-hint">{{ t('common.loading') }}</div>
    </div>

    <div v-if="loadFailed" class="mz-status-banner" role="alert">
      {{ t('prefs.unavailable') }}<button class="mz-btn mz-btn-sm" @click="loadConfig">{{ t('common.retry') }}</button>
    </div>
    <template v-if="!loadFailed && schema.fields.length">
      <div class="prefs-tools">
        <label class="search">
          <Search :size="15" /><input v-model="query" class="mz-input" type="search" :placeholder="t('prefs.search')" :aria-label="t('prefs.search')" />
        </label>
        <button class="mz-btn mz-btn-sm" @click="openPresetDialog">
          <WandSparkles :size="14" />{{ t('prefs.preset') }} · {{ currentPresetLabel }}
        </button>
        <SettingsBackup :schema="schema" :values="draft" @restore="restore" @toast="emit('toast', $event)" />
      </div>
      <nav v-if="!search" :aria-label="t('prefs.selectGroup')" class="category-tabs">
        <button v-for="tab in categories" :key="tab.id" class="mz-btn mz-btn-sm mz-btn-ghost" :aria-pressed="active === tab.id"
          :class="{ selected: active === tab.id }" @click="active = tab.id">
          <component :is="tab.icon" :size="14" />{{ groupTitle(tab.id) }}
          <i v-if="changed.some((f) => f.group === tab.id)" class="edited" :title="t('prefs.changed')" />
        </button>
      </nav>
      <div v-else class="mz-hint">{{ shownGroups.length ? t('prefs.matches', { count: shownGroups.reduce((n, g) => n + g.primaryFields.length + g.advancedFields.length, 0) }) : t('prefs.noResults') }}</div>
      <div v-if="pendingRestart.size" class="mz-status-banner restart">
        <span><RotateCw :size="14" /> {{ t('prefs.pending') }} · {{ [...pendingRestart].map(fieldLabel).join('、') }}</span>
        <button class="mz-btn mz-btn-sm" @click="emit('navigate', 'logs')">{{ t('nav.logs') }}</button>
      </div>
    </template>
    <section v-for="group in shownGroups" v-show="!loadFailed" :key="group.id" class="mz-card">
      <div class="mz-card-head">
        <div>
          <h3 class="mz-card-title">
            <component :is="group.icon" :size="16" style="color: var(--mz-accent);" />
            {{ groupTitle(group.id) }}
          </h3>
          <p v-if="groupSubtitle(group.id)" class="mz-card-sub">{{ groupSubtitle(group.id) }}</p>
        </div>
        <button v-if="!search" class="mz-btn mz-btn-ghost mz-btn-sm" :title="t('prefs.restoreConfirm')" @click="resetGroup(group.id)"><RotateCcw :size="13" />{{ t('prefs.resetGroup') }}</button>
        <StatusPill v-if="group.id === 'security'" :tone="remoteAccessEnabled ? 'ok' : 'warn'" dot>
          {{ remoteAccessEnabled ? t('overview.remoteAccessOn') : t('overview.remoteAccessOff') }}
        </StatusPill>
      </div>

      <div v-if="group.id === 'display' && hostDisplays" class="mz-stack-sm encoder-info display-info">
        <div class="mz-row-between" style="gap: 8px; flex-wrap: wrap;">
          <div class="mz-row" style="gap: 8px; flex-wrap: wrap;">
            <strong>{{ t('prefs.hostDisplays') }}</strong>
            <span class="mz-pill" :class="hostDisplays.hasVirtualDisplay ? 'ok' : 'neutral'">
              {{ hostDisplays.hasVirtualDisplay ? t('prefs.virtualDisplayActive') : t('prefs.virtualDisplayInactive') }}
              <template v-if="activeDisplayIsVirtual"> · {{ t('prefs.capturingBadge') }}</template>
            </span>
          </div>
          <div class="mz-row" style="gap: 6px;">
            <button
              v-if="hostDisplays.hasVirtualDisplay"
              type="button"
              class="mz-btn mz-btn-danger mz-btn-sm"
              :disabled="destroyingVirtualDisplay || hostDisplays.activeSessions > 1"
              :title="hostDisplays.activeSessions > 1 ? t('prefs.virtualDisplayMultiSessionHint') : ''"
              @click="confirmingDestroy = true"
            >
              <Trash2 :size="12" />{{ t('prefs.destroyVirtualDisplay') }}
            </button>
            <button
              type="button"
              class="mz-btn mz-btn-sm"
              :disabled="displaysLoading"
              @click="loadDisplays(true)"
            >
              <RefreshCw :size="12" :class="{ 'mz-spin': displaysLoading }" />{{ t('common.refresh') }}
            </button>
          </div>
        </div>
        <div class="mz-row" style="gap: 6px; flex-wrap: wrap;">
          <template v-if="physicalHostDisplays.length">
            <span v-for="d in physicalHostDisplays" :key="d.id || d.name || d.index" class="mz-pill neutral">
              {{ d.label || d.name }}
              <template v-if="d.isPrimary"> · {{ t('prefs.mainDisplayBadge') }}</template>
              <template v-if="isHostDisplayActive(d.id || d.name, d.index)"> · {{ t('prefs.capturingBadge') }}</template>
            </span>
          </template>
          <span v-else class="mz-hint">{{ t('prefs.noPhysicalDisplays') }}</span>
        </div>
      </div>

      <div v-if="group.id === 'encoding'" class="mz-stack-sm encoder-info">
        <div v-if="encoder?.state === 'ready'" class="mz-row">
          <strong>{{ t('prefs.probedEncoder') }} · {{ encoder.name }}</strong>
          <span>H.264 · {{ t('common.enabled') }}</span>
          <span>HEVC · {{ codecState(encoder.hevc, encoder.hevcDisabled) }}</span>
          <span>AV1 · {{ codecState(encoder.av1, encoder.av1Disabled) }}</span>
        </div>
        <span v-else-if="encoder">{{ t('prefs.probe_' + encoder.state) }}</span>
        <div class="mz-hint">
          {{ sessions.length ? t('prefs.running') + ' · ' + sessions.map(s => [s.encoder, s.codec].filter(Boolean).join(' / ') || '—').join(' · ') : t('prefs.engineIdle') }}
        </div>
      </div>

      <!-- Native Launch at Login inside General -->
      <div v-if="group.id === 'general' && !search && isNative && loginItem !== null" class="mz-form-row">
        <div class="mz-form-row-meta">
          <div class="mz-label">{{ t('settings.loginItemTitle') }}</div>
          <div class="mz-hint">{{ t('settings.loginItemSub') }}</div>
        </div>
        <ToggleSwitch :model-value="Boolean(loginItem)" :disabled="loginItemBusy" @update:model-value="toggleLoginItem" />
      </div>

      <template v-for="section in (['primaryFields','advancedFields'] as const)" :key="section">
        <div v-if="section === 'advancedFields' && group.advancedFields.length && !search" class="mz-section-adv">
          <button type="button" class="mz-section-adv-toggle" :aria-expanded="!!advancedOpen[group.id]" @click="toggleAdvanced(group.id)">
            <span class="mz-row"><Sliders :size="14" />{{ t('settings.sectionAdvanced') }} · {{ group.advancedFields.length }}</span>
            <ChevronUp v-if="advancedOpen[group.id]" :size="16" /><ChevronDown v-else :size="16" />
          </button>
        </div>
        <template v-if="section === 'primaryFields' || search || advancedOpen[group.id]">
          <template v-for="field in group[section]" :key="field.key">
            <!-- Prep Commands List -->
            <div v-if="field.type === 'prep_cmds'" class="mz-field" style="padding: 10px 0;">
              <div class="mz-row-between" style="margin-bottom: 6px;">
                <div>
                  <div class="mz-label">{{ fieldLabel(field.key) }}</div>
                  <div v-if="fieldDesc(field.key)" class="mz-hint">{{ fieldDesc(field.key) }}</div>
                </div>
                <button type="button" class="mz-btn mz-btn-sm" @click="prepCmds.push({ do: '', undo: '' })">
                  <Plus :size="13" />
                  {{ t('common.add') }}
                </button>
              </div>
              <div v-for="(pair, idx) in prepCmds" :key="idx" class="mz-row" style="gap: 8px; margin-top: 6px;">
                <input v-model="pair.do" class="mz-input mono" style="flex: 1;" :placeholder="t('apps.doCmd')" />
                <input v-model="pair.undo" class="mz-input mono" style="flex: 1;" :placeholder="t('apps.undoCmd')" />
                <button type="button" class="mz-btn mz-btn-danger mz-btn-sm mz-btn-icon" @click="prepCmds.splice(idx, 1)">
                  <Trash2 :size="14" />
                </button>
              </div>
            </div>

            <!-- Keybindings Visual Editor -->
            <div v-else-if="field.type === 'keybindings'" class="mz-field" style="padding: 10px 0;">
              <div class="mz-row" style="gap: 6px; flex-wrap: wrap;">
                <span class="mz-label">{{ fieldLabel(field.key) }}</span>
                <i v-if="changeKeys.includes(field.key)" class="edited" :title="t('prefs.changed')" />
                <span v-if="pendingRestart.has(field.key)" class="mz-pill warn">{{ t('prefs.restart') }}</span>
                <button v-if="str(field.key) !== field.default" type="button" class="reset"
                  :title="t('prefs.reset')" :aria-label="t('prefs.reset') + ' ' + fieldLabel(field.key)" @click="resetField(field)">
                  <RotateCcw :size="12" />
                </button>
              </div>
              <div v-if="fieldDesc(field.key)" class="mz-hint">{{ fieldDesc(field.key) }}</div>
              <KeybindingsEditor :model-value="str(field.key)" @update:model-value="setStr(field.key, $event)" />
            </div>

            <div v-else class="mz-form-row">
              <div class="mz-form-row-meta">
                <div class="mz-row" style="gap: 6px; flex-wrap: wrap;">
                  <span class="mz-label">{{ fieldLabel(field.key) }}</span>
                  <i v-if="changeKeys.includes(field.key)" class="edited" :title="t('prefs.changed')" />
                  <span v-if="pendingRestart.has(field.key)" class="mz-pill warn">{{ t('prefs.restart') }}</span>
                  <button v-if="!privateField(field) && str(field.key) !== field.default" type="button" class="reset"
                    :title="t('prefs.reset')" :aria-label="t('prefs.reset') + ' ' + fieldLabel(field.key)" @click="resetField(field)">
                    <RotateCcw :size="12" />
                  </button>
                  <span v-if="scopeBadge(field.scope)" class="mz-pill neutral" style="font-size: 10.5px; padding: 1px 7px;">
                    {{ scopeBadge(field.scope) }}
                  </span>
                  <button
                    v-if="field.linkRoute"
                    type="button"
                    class="mz-btn mz-btn-ghost mz-btn-sm"
                    style="padding: 1px 6px; font-size: 11.5px; height: auto;"
                    @click="emit('navigate', field.linkRoute as AdminRouteName)"
                  >
                    <span>{{ linkLabel(field.linkRoute) }}</span>
                    <ArrowRight :size="11" />
                  </button>
                </div>
                <code v-if="search">{{ field.key }}</code>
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

              <div v-else-if="field.key === 'back_button_timeout'" class="mz-form-row-control back-hold-ctl">
                <ToggleSwitch
                  :label="fieldLabel(field.key)"
                  :model-value="backHoldEnabled()"
                  @update:model-value="setBackHoldEnabled"
                />
                <input
                  v-if="backHoldEnabled()"
                  type="number"
                  class="mz-input tabular back-hold-ms"
                  min="100"
                  max="10000"
                  step="100"
                  :aria-label="fieldLabel(field.key)"
                  :value="str(field.key)"
                  @input="setStr(field.key, ($event.target as HTMLInputElement).value)"
                />
              </div>

              <div v-else-if="field.type === 'port_range'" class="mz-form-row-control port-range-ctl">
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

              <div v-else-if="field.type === 'directory'" class="mz-form-row-control" style="max-width: 360px; width: 100%;">
                <div class="mz-input-group">
                  <input
                    class="mz-input mono"
                    :placeholder="field.placeholder"
                    :aria-label="fieldLabel(field.key)" :value="str(field.key)"
                    @input="setStr(field.key, ($event.target as HTMLInputElement).value)"
                  />
                  <button v-if="isNative" type="button" class="mz-btn mz-btn-sm" @click="pickDirectory(field)">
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
      <div v-if="group.id === 'security' && !search" class="mz-security-block">
        <div class="mz-row-between" style="gap: 12px; flex-wrap: wrap;">
          <div>
            <div class="mz-card-title" style="font-size: 13.5px;">
              <KeyRound :size="15" style="color: var(--mz-accent);" />
              {{ credentialsConfigured ? t('settings.securityTitle') : t('settings.securitySetupTitle') }}
            </div>
            <p class="mz-card-sub" style="margin-top: 3px;">
              {{ credentialsConfigured ? t('settings.securitySub') : t('settings.securitySetupSub') }}
            </p>
          </div>
          <div v-if="credentialsConfigured && !pwEditing" class="mz-row" style="gap: 10px;">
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

          <div class="mz-row" style="justify-content: flex-end; gap: 8px;">
            <button v-if="credentialsConfigured" type="button" class="mz-btn mz-btn-sm" :disabled="pwBusy" @click="closePasswordEditor">
              {{ t('common.cancel') }}
            </button>
            <button type="submit" class="mz-btn mz-btn-primary mz-btn-sm" :disabled="pwBusy">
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
      <div class="category-tabs">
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
      <div class="mz-row" style="gap: 8px;">
        <Activity :size="16" style="color: var(--mz-accent);" />
        <span style="font-weight: 580;">{{ t('settings.unsavedCount', { count: pendingChanges }) }}</span>
        <span v-if="!needsRestart" class="mz-pill ok" style="font-size: 11px;">{{ t('settings.hotApplyHint') }}</span>
      </div>
      <div class="mz-row" style="gap: 8px;">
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
.encoder-info { padding-bottom: 12px; font-size: 12px; color: var(--mz-text-secondary); }
.encoder-info strong { color: var(--mz-text); }
.prefs-tools, .category-tabs, .mz-save-bar .mz-row { display: flex; gap: 8px; align-items: center; flex-wrap: wrap; }
.prefs-tools { justify-content: flex-end; }
.search { position: relative; flex: 1; min-width: min(240px,100%); }
.search svg { position: absolute; top: 50%; transform: translateY(-50%); left: 11px; color: var(--mz-text-muted); }
.search input { padding-left: 34px; }
.category-tabs { gap: 5px; }
.category-tabs .mz-btn { padding: 6px 12px; }
.category-tabs .selected { background: var(--mz-accent-soft); color: var(--mz-accent); }
.restart { margin: 0; }
.restart span { flex: 1; min-width: min(240px,100%); overflow-wrap: anywhere; }
.mz-section-adv-toggle { display: flex; width: 100%; cursor: pointer; align-items: center; justify-content: space-between; color: var(--mz-text-muted); background: none; border: 0; }
.edited { width: 6px; height: 6px; display: inline-block; border-radius: 50%; background: var(--mz-accent); }
.reset { padding: 2px; line-height: 0; border: 0; color: var(--mz-text-muted); cursor: pointer; background: none; }
.reset:hover { color: var(--mz-accent); }
.diff { display: grid; grid-template-columns: 1.55fr 1fr 1fr; align-items: center; gap: 10px; padding: 9px 0; border-bottom: 1px solid var(--mz-divider); font-size: 13px; overflow-wrap: anywhere; }
.diff:not(.captions) span:last-child { color: var(--mz-accent); }
.preset-toolbar { display: flex; align-items: center; justify-content: space-between; gap: 8px; flex-wrap: wrap; margin-top: 10px; padding-top: 10px; border-top: 1px solid var(--mz-divider); }
.preset-toolbar-actions { display: flex; align-items: center; gap: 6px; flex-wrap: wrap; }
.preset-notice { align-items: center; justify-content: space-between; margin-top: 10px; }
.preset-inline-form { display: flex; align-items: center; gap: 6px; margin-top: 10px; }
.preset-inline-form-grow { flex: 1; min-width: 180px; margin-top: 0; }
.preset-inline-form .mz-input { flex: 1; min-width: 0; padding: 5px 8px; font-size: 13px; }
.preset-delete-btn:hover { color: var(--mz-danger, #ef4444); }
.preset-restore-btn { margin-left: auto; }
.captions, .diff small { font-size: 11px; color: var(--mz-text-muted); }
.diff small { display: block; }
.apply { display: flex; margin: 16px 0 0 auto; }
.mz-form-row-meta { min-width: 0; overflow-wrap: anywhere; }
.mz-form-row-control { min-width: 0; }
.back-hold-ctl { display: flex; align-items: center; justify-content: flex-end; gap: 10px; }
.back-hold-ms { width: 112px; }
.port-range-ctl { display: flex; align-items: center; gap: 6px; max-width: 240px; }
.port-range-ctl .mz-input { width: 104px; min-width: 0; }
.pw-form { margin-top: 14px; gap: 12px; max-width: 520px; }
.pw-input-wrap { position: relative; display: flex; align-items: center; }
.pw-input-wrap .mz-input { width: 100%; padding-right: 36px; }
.pw-eye { position: absolute; right: 4px; width: 28px; height: 28px; padding: 0; }
@media(max-width: 540px) {
  .search { flex-basis: 100%; }
  .category-tabs .mz-btn { padding-inline: 8px; }
  .mz-save-bar { bottom: 6px; padding: 10px; gap: 6px; }
}
</style>
