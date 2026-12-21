<script setup lang="ts">
import { computed, onMounted, ref } from 'vue';
import { useI18n } from 'vue-i18n';
import {
  Activity,
  ChevronDown,
  ChevronUp,
  Cpu,
  Download,
  FolderOpen,
  Gauge,
  KeyRound,
  Monitor,
  Network,
  Plus,
  RotateCw,
  Save,
  Settings,
  Sliders,
  Trash2,
  Zap,
} from 'lucide-vue-next';
import StatusPill from '../components/StatusPill.vue';
import ToggleSwitch from '../components/ToggleSwitch.vue';
import { api, ApiError } from '../lib/api';
import { mizarBridge } from '../lib/mizarBridge';
import {
  applyPresetToConfig,
  buildConfigPayload,
  CONFIG_DEFAULTS,
  countConfigChanges,
  detectActivePreset,
  SCENE_PRESETS,
  type ScenePreset,
} from '../lib/presets';

const props = defineProps<{
  isNative: boolean;
  credentialsConfigured: boolean;
  remoteAccessEnabled: boolean;
}>();

const emit = defineEmits<{
  (e: 'credentials-updated'): void;
  (e: 'toast', payload: { tone: 'ok' | 'danger' | 'info'; message: string }): void;
}>();

const { t } = useI18n();
const original = ref<Record<string, unknown>>({});
const draft = ref<Record<string, unknown>>({ ...CONFIG_DEFAULTS });
const prepCmds = ref<Array<{ do: string; undo: string }>>([]);
const advancedOpen = ref(false);
const saving = ref(false);
const loginItem = ref<boolean | null>(null);
const loginItemBusy = ref(false);

const pwForm = ref({
  currentUsername: '',
  currentPassword: '',
  newUsername: '',
  newPassword: '',
  confirmNewPassword: '',
});
const pwBusy = ref(false);
const revokeBusy = ref(false);

const activePreset = computed(() => detectActivePreset(draft.value));
const pendingChanges = computed(() => {
  const combined = { ...draft.value, global_prep_cmd: prepCmds.value };
  return countConfigChanges(combined, original.value);
});

function str(key: string): string {
  const v = draft.value[key];
  return v === undefined || v === null ? '' : String(v);
}

function setStr(key: string, val: string) {
  draft.value[key] = val;
}

function isEnabled(key: string): boolean {
  const val = String(draft.value[key] ?? CONFIG_DEFAULTS[key] ?? 'disabled').toLowerCase();
  return val === 'enabled' || val === 'true' || val === '1';
}

function setEnabled(key: string, on: boolean) {
  draft.value[key] = on ? 'enabled' : 'disabled';
}

async function loadConfig() {
  try {
    const res = await api.getConfig();
    const cleaned: Record<string, unknown> = { ...res };
    delete cleaned.status;
    delete cleaned.platform;
    delete cleaned.version;

    let parsedPrep: Array<{ do: string; undo: string }> = [];
    if (typeof cleaned.global_prep_cmd === 'string') {
      try {
        const arr = JSON.parse(cleaned.global_prep_cmd);
        if (Array.isArray(arr)) parsedPrep = arr;
      } catch (_) {
        parsedPrep = [];
      }
    } else if (Array.isArray(cleaned.global_prep_cmd)) {
      parsedPrep = cleaned.global_prep_cmd as Array<{ do: string; undo: string }>;
    }
    prepCmds.value = parsedPrep;
    cleaned.global_prep_cmd = JSON.parse(JSON.stringify(parsedPrep));

    original.value = JSON.parse(JSON.stringify(cleaned));
    draft.value = { ...CONFIG_DEFAULTS, ...JSON.parse(JSON.stringify(cleaned)) };
  } catch (err) {
    emit('toast', { tone: 'danger', message: err instanceof Error ? err.message : t('common.unknownError') });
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
    emit('toast', { tone: 'danger', message: t('settings.loginItemFailed') });
  } finally {
    loginItemBusy.value = false;
  }
}

function applyPreset(preset: ScenePreset) {
  draft.value = applyPresetToConfig(draft.value, preset.id);
  emit('toast', {
    tone: 'info',
    message: t('settings.presetApplied', { name: t(`${preset.i18nKey}.name`) }),
  });
}

function discard() {
  draft.value = { ...CONFIG_DEFAULTS, ...JSON.parse(JSON.stringify(original.value)) };
  prepCmds.value = Array.isArray(original.value.global_prep_cmd)
    ? JSON.parse(JSON.stringify(original.value.global_prep_cmd))
    : [];
}

async function pickTransferDir() {
  const picked = await mizarBridge.pickDirectory({ title: t('settings.fields.webFileTransferDir') });
  if (picked) setStr('web_file_transfer_dir', picked);
}

async function save(andRestart = false) {
  saving.value = true;
  try {
    const merged = { ...draft.value, global_prep_cmd: prepCmds.value };
    const payload = buildConfigPayload(merged, original.value, CONFIG_DEFAULTS);
    const res = await api.saveConfig(payload);
    if (!res?.status) {
      emit('toast', { tone: 'danger', message: res?.error || t('common.unknownError') });
      return;
    }
    if (andRestart) {
      emit('toast', { tone: 'ok', message: t('settings.restartingToast') });
      if (props.isNative && (await mizarBridge.restartEngine())) return;
      await api.restart();
    } else {
      emit('toast', { tone: 'ok', message: t('settings.savedToast') });
      await loadConfig();
    }
  } catch (err) {
    emit('toast', { tone: 'danger', message: err instanceof Error ? err.message : t('common.unknownError') });
  } finally {
    saving.value = false;
  }
}

async function updatePassword() {
  const isInitialRemoteSetup = !props.credentialsConfigured;
  const targetUser = (pwForm.value.newUsername || (isInitialRemoteSetup ? 'admin' : pwForm.value.currentUsername)).trim();
  if (isInitialRemoteSetup && !targetUser) {
    emit('toast', { tone: 'danger', message: t('auth.passwordRequired') });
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
        : pwForm.value,
    );
    if (res?.status) {
      emit('toast', {
        tone: 'ok',
        message: isInitialRemoteSetup ? t('settings.password.enabledToast') : t('settings.password.updatedToast'),
      });
      pwForm.value = { currentUsername: '', currentPassword: '', newUsername: '', newPassword: '', confirmNewPassword: '' };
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

async function revokeAllBrowserSessions() {
  revokeBusy.value = true;
  try {
    const res = await api.revokeAllSessions();
    if (res?.status) {
      emit('toast', { tone: 'ok', message: t('settings.password.revokedToast') });
      emit('credentials-updated');
    } else {
      emit('toast', { tone: 'danger', message: t('common.unknownError') });
    }
  } catch (err) {
    emit('toast', { tone: 'danger', message: err instanceof ApiError ? err.message : t('common.unknownError') });
  } finally {
    revokeBusy.value = false;
  }
}

onMounted(() => {
  loadConfig();
  loadLoginItem();
});
</script>

<template>
  <div class="mz-stack">
    <!-- Scene Presets -->
    <section class="mz-card">
      <div class="mz-card-head">
        <div>
          <h2 class="mz-card-title">
            <Zap :size="16" style="color: var(--mz-accent);" />
            {{ t('settings.presetsTitle') }}
          </h2>
          <p class="mz-card-sub">{{ t('settings.presetsSub') }}</p>
        </div>
      </div>

      <div class="mz-grid-4">
        <div
          v-for="preset in SCENE_PRESETS"
          :key="preset.id"
          class="mz-preset-card"
          :class="{ active: activePreset === preset.id }"
        >
          <div class="mz-row-between" style="align-items: flex-start;">
            <span class="mz-preset-dot" :style="{ background: preset.accent }" />
            <StatusPill v-if="activePreset === preset.id" tone="ok">{{ t('settings.presetActive') }}</StatusPill>
          </div>
          <div style="font-weight: 640; font-size: 14px; margin-top: 8px;">{{ t(`${preset.i18nKey}.name`) }}</div>
          <p class="mz-hint" style="margin: 3px 0 10px; flex: 1;">{{ t(`${preset.i18nKey}.desc`) }}</p>
          <div class="mz-row" style="gap: 5px; margin-bottom: 10px;">
            <span v-for="spec in preset.specs" :key="spec" class="mz-pill neutral tabular" style="font-size: 10.75px; padding: 2px 7px;">
              {{ spec }}
            </span>
          </div>
          <button
            type="button"
            class="mz-btn mz-btn-sm"
            :class="{ 'mz-btn-primary': activePreset !== preset.id }"
            style="width: 100%;"
            @click="applyPreset(preset)"
          >
            {{ activePreset === preset.id ? t('settings.presetActive') : t('settings.presetApply') }}
          </button>
        </div>
      </div>
    </section>

    <!-- Native macOS Launch at Login -->
    <section v-if="isNative && loginItem !== null" class="mz-card mz-card-tight">
      <div class="mz-row-between">
        <div>
          <div class="mz-card-title">{{ t('settings.loginItemTitle') }}</div>
          <p class="mz-card-sub">{{ t('settings.loginItemSub') }}</p>
        </div>
        <ToggleSwitch :model-value="Boolean(loginItem)" :disabled="loginItemBusy" @update:model-value="toggleLoginItem" />
      </div>
    </section>

    <!-- Core Settings: General -->
    <section class="mz-card">
      <div class="mz-card-head">
        <h3 class="mz-card-title">
          <Settings :size="16" style="color: var(--mz-accent);" />
          {{ t('settings.sectionGeneral') }}
        </h3>
      </div>

      <div class="mz-form-row">
        <div class="mz-form-row-meta">
          <div class="mz-label">{{ t('settings.fields.sunshineName') }}</div>
          <div class="mz-hint">{{ t('settings.fields.sunshineNameDesc') }}</div>
        </div>
        <div class="mz-form-row-control">
          <input class="mz-input" :value="str('sunshine_name')" placeholder="Mizar" @input="setStr('sunshine_name', ($event.target as HTMLInputElement).value)" />
        </div>
      </div>

      <div class="mz-form-row">
        <div class="mz-form-row-meta">
          <div class="mz-label">{{ t('settings.fields.locale') }}</div>
          <div class="mz-hint">{{ t('settings.fields.localeDesc') }}</div>
        </div>
        <div class="mz-form-row-control">
          <select class="mz-select" :value="str('locale') || 'en'" @change="setStr('locale', ($event.target as HTMLSelectElement).value)">
            <option value="zh">简体中文</option>
            <option value="en">English</option>
          </select>
        </div>
      </div>

      <div class="mz-form-row">
        <div class="mz-form-row-meta">
          <div class="mz-label">{{ t('settings.fields.systemTray') }}</div>
          <div class="mz-hint">{{ t('settings.fields.systemTrayDesc') }}</div>
        </div>
        <ToggleSwitch :model-value="isEnabled('system_tray')" @update:model-value="setEnabled('system_tray', $event)" />
      </div>
    </section>

    <!-- Display & Audio -->
    <section class="mz-card">
      <div class="mz-card-head">
        <h3 class="mz-card-title">
          <Monitor :size="16" style="color: var(--mz-accent);" />
          {{ t('settings.sectionDisplayAudio') }}
        </h3>
      </div>

      <div class="mz-form-row">
        <div class="mz-form-row-meta">
          <div class="mz-label">{{ t('settings.fields.virtualDisplay') }}</div>
          <div class="mz-hint">{{ t('settings.fields.virtualDisplayDesc') }}</div>
        </div>
        <ToggleSwitch :model-value="isEnabled('virtual_display')" @update:model-value="setEnabled('virtual_display', $event)" />
      </div>

      <div v-if="isEnabled('virtual_display')" class="mz-form-row">
        <div class="mz-form-row-meta">
          <div class="mz-label">{{ t('settings.fields.virtualDisplayScale') }}</div>
          <div class="mz-hint">{{ t('settings.fields.virtualDisplayScaleDesc') }}</div>
        </div>
        <div class="mz-form-row-control">
          <input type="number" step="0.05" min="1" max="2" class="mz-input tabular" :value="str('virtual_display_scale') || '1.0'" @input="setStr('virtual_display_scale', ($event.target as HTMLInputElement).value)" />
        </div>
      </div>

      <div class="mz-form-row">
        <div class="mz-form-row-meta">
          <div class="mz-label">{{ t('settings.fields.maxStreamResolution') }}</div>
          <div class="mz-hint">{{ t('settings.fields.maxStreamResolutionDesc') }}</div>
        </div>
        <div class="mz-form-row-control">
          <input class="mz-input mono tabular" :value="str('max_stream_resolution')" placeholder="2560x1440" @input="setStr('max_stream_resolution', ($event.target as HTMLInputElement).value)" />
        </div>
      </div>

      <div class="mz-form-row">
        <div class="mz-form-row-meta">
          <div class="mz-label">{{ t('settings.fields.maxBitrate') }}</div>
          <div class="mz-hint">{{ t('settings.fields.maxBitrateDesc') }}</div>
        </div>
        <div class="mz-form-row-control">
          <input type="number" min="0" step="1000" class="mz-input tabular" :value="str('max_bitrate') || '0'" @input="setStr('max_bitrate', ($event.target as HTMLInputElement).value)" />
        </div>
      </div>

      <div class="mz-form-row">
        <div class="mz-form-row-meta">
          <div class="mz-label">{{ t('settings.fields.streamAudio') }}</div>
        </div>
        <ToggleSwitch :model-value="isEnabled('stream_audio')" @update:model-value="setEnabled('stream_audio', $event)" />
      </div>

      <div class="mz-form-row">
        <div class="mz-form-row-meta">
          <div class="mz-label">{{ t('settings.fields.streamMic') }}</div>
        </div>
        <ToggleSwitch :model-value="isEnabled('stream_mic')" @update:model-value="setEnabled('stream_mic', $event)" />
      </div>
    </section>

    <!-- Video & Encoder -->
    <section class="mz-card">
      <div class="mz-card-head">
        <h3 class="mz-card-title">
          <Cpu :size="16" style="color: var(--mz-accent);" />
          {{ t('settings.sectionVideo') }}
        </h3>
      </div>

      <div class="mz-form-row">
        <div class="mz-form-row-meta">
          <div class="mz-label">{{ t('settings.fields.encoder') }}</div>
          <div class="mz-hint">{{ t('settings.fields.encoderDesc') }}</div>
        </div>
        <div class="mz-form-row-control">
          <select class="mz-select" :value="str('encoder')" @change="setStr('encoder', ($event.target as HTMLSelectElement).value)">
            <option value="">{{ t('common.auto') }}</option>
            <option value="videotoolbox">VideoToolbox</option>
            <option value="software">Software</option>
          </select>
        </div>
      </div>

      <div class="mz-form-row">
        <div class="mz-form-row-meta">
          <div class="mz-label">{{ t('settings.fields.hevcMode') }}</div>
        </div>
        <div class="mz-form-row-control">
          <select class="mz-select" :value="str('hevc_mode') || '0'" @change="setStr('hevc_mode', ($event.target as HTMLSelectElement).value)">
            <option value="0">{{ t('common.auto') }} (0)</option>
            <option value="1">Disabled (1)</option>
            <option value="2">Main (2)</option>
            <option value="3">Main / Main10 HDR (3)</option>
          </select>
        </div>
      </div>

      <div class="mz-form-row">
        <div class="mz-form-row-meta">
          <div class="mz-label">{{ t('settings.fields.autoBitrate') }}</div>
        </div>
        <ToggleSwitch :model-value="isEnabled('auto_bitrate')" @update:model-value="setEnabled('auto_bitrate', $event)" />
      </div>

      <div class="mz-form-row">
        <div class="mz-form-row-meta">
          <div class="mz-label">{{ t('settings.fields.autoFec') }}</div>
        </div>
        <ToggleSwitch :model-value="isEnabled('auto_fec')" @update:model-value="setEnabled('auto_fec', $event)" />
      </div>
    </section>

    <!-- Input -->
    <section class="mz-card">
      <div class="mz-card-head">
        <h3 class="mz-card-title">
          <Gauge :size="16" style="color: var(--mz-accent);" />
          {{ t('settings.sectionInput') }}
        </h3>
      </div>

      <div class="mz-form-row">
        <div class="mz-form-row-meta"><div class="mz-label">{{ t('settings.fields.keyboard') }}</div></div>
        <ToggleSwitch :model-value="isEnabled('keyboard')" @update:model-value="setEnabled('keyboard', $event)" />
      </div>
      <div class="mz-form-row">
        <div class="mz-form-row-meta"><div class="mz-label">{{ t('settings.fields.mouse') }}</div></div>
        <ToggleSwitch :model-value="isEnabled('mouse')" @update:model-value="setEnabled('mouse', $event)" />
      </div>
      <div class="mz-form-row">
        <div class="mz-form-row-meta"><div class="mz-label">{{ t('settings.fields.mouseConfine') }}</div></div>
        <ToggleSwitch :model-value="isEnabled('mouse_confine_to_stream_display')" @update:model-value="setEnabled('mouse_confine_to_stream_display', $event)" />
      </div>
      <div class="mz-form-row">
        <div class="mz-form-row-meta"><div class="mz-label">{{ t('settings.fields.controller') }}</div></div>
        <ToggleSwitch :model-value="isEnabled('controller')" @update:model-value="setEnabled('controller', $event)" />
      </div>
      <div class="mz-form-row">
        <div class="mz-form-row-meta"><div class="mz-label">{{ t('settings.fields.clipboardSync') }}</div></div>
        <ToggleSwitch :model-value="isEnabled('clipboard_sync')" @update:model-value="setEnabled('clipboard_sync', $event)" />
      </div>
      <div class="mz-form-row">
        <div class="mz-form-row-meta">
          <div class="mz-label">{{ t('settings.fields.webFileTransfer') }}</div>
          <div class="mz-hint">{{ t('settings.fields.webFileTransferDesc') }}</div>
        </div>
        <ToggleSwitch :model-value="isEnabled('web_file_transfer')" @update:model-value="setEnabled('web_file_transfer', $event)" />
      </div>
    </section>

    <!-- Network -->
    <section class="mz-card">
      <div class="mz-card-head">
        <h3 class="mz-card-title">
          <Network :size="16" style="color: var(--mz-accent);" />
          {{ t('settings.sectionNetwork') }}
        </h3>
      </div>

      <div class="mz-form-row">
        <div class="mz-form-row-meta">
          <div class="mz-label">{{ t('settings.fields.port') }}</div>
          <div class="mz-hint">{{ t('settings.fields.portDesc') }}</div>
        </div>
        <div class="mz-form-row-control">
          <input type="number" min="1029" max="65514" class="mz-input tabular" :value="str('port') || '47989'" @input="setStr('port', ($event.target as HTMLInputElement).value)" />
        </div>
      </div>

      <div class="mz-form-row">
        <div class="mz-form-row-meta">
          <div class="mz-label">{{ t('settings.fields.originAllowed') }}</div>
        </div>
        <div class="mz-form-row-control">
          <select class="mz-select" :value="str('origin_web_ui_allowed') || 'lan'" @change="setStr('origin_web_ui_allowed', ($event.target as HTMLSelectElement).value)">
            <option value="pc">{{ t('settings.fields.originPc') }}</option>
            <option value="lan">{{ t('settings.fields.originLan') }}</option>
            <option value="wan">{{ t('settings.fields.originWan') }}</option>
          </select>
        </div>
      </div>

      <div class="mz-form-row">
        <div class="mz-form-row-meta"><div class="mz-label">{{ t('settings.fields.upnp') }}</div></div>
        <ToggleSwitch :model-value="isEnabled('upnp')" @update:model-value="setEnabled('upnp', $event)" />
      </div>

      <div class="mz-form-row">
        <div class="mz-form-row-meta"><div class="mz-label">{{ t('settings.fields.dscpTagging') }}</div></div>
        <ToggleSwitch :model-value="isEnabled('dscp_tagging')" @update:model-value="setEnabled('dscp_tagging', $event)" />
      </div>
    </section>

    <!-- Collapsible Advanced Settings -->
    <section class="mz-card">
      <button type="button" class="mz-collapse-head" @click="advancedOpen = !advancedOpen">
        <div>
          <div class="mz-card-title">
            <Sliders :size="16" style="color: var(--mz-accent);" />
            {{ t('settings.advancedTitle') }}
          </div>
          <p class="mz-card-sub" style="text-align: left;">{{ t('settings.advancedSub') }}</p>
        </div>
        <ChevronUp v-if="advancedOpen" :size="18" />
        <ChevronDown v-else :size="18" />
      </button>

      <div v-if="advancedOpen" class="mz-stack" style="margin-top: 16px; border-top: 1px solid var(--mz-divider); padding-top: 16px;">
        <div class="mz-grid-2">
          <div class="mz-field">
            <label class="mz-label">{{ t('settings.fields.minLogLevel') }}</label>
            <select class="mz-select" :value="str('min_log_level') || '2'" @change="setStr('min_log_level', ($event.target as HTMLSelectElement).value)">
              <option value="0">Verbose (0)</option>
              <option value="1">Debug (1)</option>
              <option value="2">Info (2)</option>
              <option value="3">Warning (3)</option>
              <option value="4">Error (4)</option>
              <option value="5">Fatal (5)</option>
              <option value="6">None (6)</option>
            </select>
          </div>
          <div class="mz-field">
            <label class="mz-label">{{ t('settings.fields.minimumFpsTarget') }}</label>
            <input type="number" min="0" max="1000" class="mz-input tabular" :value="str('minimum_fps_target') || '0'" @input="setStr('minimum_fps_target', ($event.target as HTMLInputElement).value)" />
          </div>
          <div class="mz-field">
            <label class="mz-label">{{ t('settings.fields.outputName') }}</label>
            <input class="mz-input mono" :value="str('output_name')" @input="setStr('output_name', ($event.target as HTMLInputElement).value)" />
          </div>
          <div class="mz-field">
            <label class="mz-label">{{ t('settings.fields.audioSink') }}</label>
            <input class="mz-input" :value="str('audio_sink')" @input="setStr('audio_sink', ($event.target as HTMLInputElement).value)" />
          </div>
          <div class="mz-field">
            <label class="mz-label">{{ t('settings.fields.virtualSink') }}</label>
            <input class="mz-input" :value="str('virtual_sink')" placeholder="BlackHole 2ch" @input="setStr('virtual_sink', ($event.target as HTMLInputElement).value)" />
          </div>
          <div class="mz-field">
            <label class="mz-label">{{ t('settings.fields.qp') }}</label>
            <input type="number" class="mz-input tabular" :value="str('qp') || '28'" @input="setStr('qp', ($event.target as HTMLInputElement).value)" />
          </div>
          <div class="mz-field">
            <label class="mz-label">{{ t('settings.fields.fecPercentage') }}</label>
            <input type="number" class="mz-input tabular" :value="str('fec_percentage') || '20'" @input="setStr('fec_percentage', ($event.target as HTMLInputElement).value)" />
          </div>
          <div class="mz-field">
            <label class="mz-label">{{ t('settings.fields.minThreads') }}</label>
            <input type="number" min="1" class="mz-input tabular" :value="str('min_threads') || '2'" @input="setStr('min_threads', ($event.target as HTMLInputElement).value)" />
          </div>
          <div class="mz-field">
            <label class="mz-label">{{ t('settings.fields.vtCoder') }}</label>
            <select class="mz-select" :value="str('vt_coder') || 'auto'" @change="setStr('vt_coder', ($event.target as HTMLSelectElement).value)">
              <option value="auto">{{ t('common.auto') }}</option>
              <option value="cabac">CABAC</option>
              <option value="cavlc">CAVLC</option>
            </select>
          </div>
          <div class="mz-field">
            <label class="mz-label">{{ t('settings.fields.vtSoftware') }}</label>
            <select class="mz-select" :value="str('vt_software') || 'auto'" @change="setStr('vt_software', ($event.target as HTMLSelectElement).value)">
              <option value="auto">{{ t('common.auto') }}</option>
              <option value="disabled">{{ t('common.disabled') }}</option>
              <option value="allowed">Allowed</option>
              <option value="forced">Forced</option>
            </select>
          </div>
          <div class="mz-field">
            <label class="mz-label">{{ t('settings.fields.captureDynamicRange') }}</label>
            <select class="mz-select" :value="str('capture_dynamic_range_macos') || 'auto'" @change="setStr('capture_dynamic_range_macos', ($event.target as HTMLSelectElement).value)">
              <option value="auto">{{ t('common.auto') }}</option>
              <option value="sdr">SDR</option>
              <option value="hdr_local">HDR Local</option>
              <option value="hdr_canonical">HDR Canonical</option>
            </select>
          </div>
          <div class="mz-field">
            <label class="mz-label">{{ t('settings.fields.av1Mode') }}</label>
            <select class="mz-select" :value="str('av1_mode') || '0'" @change="setStr('av1_mode', ($event.target as HTMLSelectElement).value)">
              <option value="0">{{ t('common.auto') }} (0)</option>
              <option value="1">Disabled (1)</option>
              <option value="2">Main (2)</option>
              <option value="3">Main / 10-bit HDR (3)</option>
            </select>
          </div>
          <div class="mz-field">
            <label class="mz-label">{{ t('settings.fields.bindAddress') }}</label>
            <input class="mz-input mono" :value="str('bind_address')" @input="setStr('bind_address', ($event.target as HTMLInputElement).value)" />
          </div>
          <div class="mz-field">
            <label class="mz-label">{{ t('settings.fields.externalIp') }}</label>
            <input class="mz-input mono" :value="str('external_ip')" @input="setStr('external_ip', ($event.target as HTMLInputElement).value)" />
          </div>
          <div class="mz-field">
            <label class="mz-label">{{ t('settings.fields.addressFamily') }}</label>
            <select class="mz-select" :value="str('address_family') || 'ipv4'" @change="setStr('address_family', ($event.target as HTMLSelectElement).value)">
              <option value="ipv4">IPv4</option>
              <option value="both">IPv4 + IPv6</option>
            </select>
          </div>
          <div class="mz-field">
            <label class="mz-label">{{ t('settings.fields.pingTimeout') }}</label>
            <input type="number" class="mz-input tabular" :value="str('ping_timeout') || '10000'" @input="setStr('ping_timeout', ($event.target as HTMLInputElement).value)" />
          </div>
          <div class="mz-field">
            <label class="mz-label">{{ t('settings.fields.lanEncryption') }}</label>
            <select class="mz-select" :value="str('lan_encryption_mode') || '0'" @change="setStr('lan_encryption_mode', ($event.target as HTMLSelectElement).value)">
              <option value="0">{{ t('common.disabled') }}</option>
              <option value="1">Opportunistic (1)</option>
              <option value="2">Mandatory (2)</option>
            </select>
          </div>
          <div class="mz-field">
            <label class="mz-label">{{ t('settings.fields.wanEncryption') }}</label>
            <select class="mz-select" :value="str('wan_encryption_mode') || '1'" @change="setStr('wan_encryption_mode', ($event.target as HTMLSelectElement).value)">
              <option value="0">{{ t('common.disabled') }}</option>
              <option value="1">Opportunistic (1)</option>
              <option value="2">Mandatory (2)</option>
            </select>
          </div>
          <div class="mz-field">
            <label class="mz-label">{{ t('settings.fields.webrtcPortRange') }}</label>
            <input class="mz-input mono" :value="str('webrtc_port_range')" placeholder="48100-48120" @input="setStr('webrtc_port_range', ($event.target as HTMLInputElement).value)" />
          </div>
          <div class="mz-field">
            <label class="mz-label">{{ t('settings.fields.webrtcTurnUsername') }}</label>
            <input class="mz-input" autocomplete="off" :value="str('webrtc_turn_username')" @input="setStr('webrtc_turn_username', ($event.target as HTMLInputElement).value)" />
          </div>
          <div class="mz-field">
            <label class="mz-label">{{ t('settings.fields.webrtcTurnPassword') }}</label>
            <input type="password" class="mz-input" autocomplete="new-password" :value="str('webrtc_turn_password')" @input="setStr('webrtc_turn_password', ($event.target as HTMLInputElement).value)" />
          </div>
          <div class="mz-field">
            <label class="mz-label">{{ t('settings.fields.webrtcTurnSecret') }}</label>
            <input type="password" class="mz-input" autocomplete="new-password" :value="str('webrtc_turn_secret')" @input="setStr('webrtc_turn_secret', ($event.target as HTMLInputElement).value)" />
          </div>
        </div>

        <div class="mz-field">
          <label class="mz-label">{{ t('settings.fields.webrtcIceServers') }}</label>
          <input class="mz-input mono" :value="str('webrtc_ice_servers')" @input="setStr('webrtc_ice_servers', ($event.target as HTMLInputElement).value)" />
        </div>

        <div class="mz-field">
          <label class="mz-label">{{ t('settings.fields.webFileTransferDir') }}</label>
          <div class="mz-input-group">
            <input class="mz-input mono" :value="str('web_file_transfer_dir')" @input="setStr('web_file_transfer_dir', ($event.target as HTMLInputElement).value)" />
            <button v-if="isNative" type="button" class="mz-btn mz-btn-sm" @click="pickTransferDir">
              <FolderOpen :size="14" />
              {{ t('common.browseDir') }}
            </button>
          </div>
        </div>

        <div class="mz-field">
          <label class="mz-label">{{ t('settings.fields.virtualDisplayScaleClients') }}</label>
          <textarea class="mz-textarea mono" :value="str('virtual_display_scale_clients')" @input="setStr('virtual_display_scale_clients', ($event.target as HTMLTextAreaElement).value)" />
        </div>

        <!-- Global Prep Commands -->
        <div class="mz-field">
          <div class="mz-row-between">
            <label class="mz-label">{{ t('settings.fields.globalPrepCmd') }}</label>
            <button type="button" class="mz-btn mz-btn-sm" @click="prepCmds.push({ do: '', undo: '' })">
              <Plus :size="13" />
              {{ t('common.add') }}
            </button>
          </div>
          <div v-for="(pair, idx) in prepCmds" :key="idx" class="mz-row" style="gap: 8px;">
            <input v-model="pair.do" class="mz-input mono" style="flex: 1;" :placeholder="t('apps.doCmd')" />
            <input v-model="pair.undo" class="mz-input mono" style="flex: 1;" :placeholder="t('apps.undoCmd')" />
            <button type="button" class="mz-btn mz-btn-danger mz-btn-sm mz-btn-icon" @click="prepCmds.splice(idx, 1)">
              <Trash2 :size="14" />
            </button>
          </div>
        </div>
      </div>
    </section>

    <!-- Admin Password Card -->
    <section class="mz-card">
      <div class="mz-card-head">
        <div>
          <h3 class="mz-card-title">
            <KeyRound :size="16" style="color: var(--mz-accent);" />
            {{ credentialsConfigured ? t('settings.securityTitle') : t('settings.securitySetupTitle') }}
          </h3>
          <p class="mz-card-sub">
            {{ credentialsConfigured ? t('settings.securitySub') : t('settings.securitySetupSub') }}
          </p>
        </div>
        <StatusPill :tone="remoteAccessEnabled ? 'ok' : 'warn'" dot>
          {{ remoteAccessEnabled ? t('overview.remoteAccessOn') : t('overview.remoteAccessOff') }}
        </StatusPill>
      </div>

      <form class="mz-stack" style="gap: 12px;" @submit.prevent="updatePassword">
        <div class="mz-grid-2">
          <div v-if="credentialsConfigured" class="mz-field">
            <label class="mz-label">{{ t('settings.password.currentUser') }}</label>
            <input v-model="pwForm.currentUsername" class="mz-input" autocomplete="username" />
          </div>
          <div v-if="credentialsConfigured" class="mz-field">
            <label class="mz-label">{{ t('settings.password.currentPass') }}</label>
            <input v-model="pwForm.currentPassword" type="password" class="mz-input" autocomplete="current-password" />
          </div>
          <div class="mz-field">
            <label class="mz-label">{{ t('settings.password.newUser') }}</label>
            <input
              v-model="pwForm.newUsername"
              class="mz-input"
              :placeholder="credentialsConfigured ? '' : 'admin'"
              autocomplete="username"
            />
          </div>
          <div class="mz-field">
            <label class="mz-label">{{ t('settings.password.newPass') }}</label>
            <input v-model="pwForm.newPassword" type="password" class="mz-input" autocomplete="new-password" required />
          </div>
          <div class="mz-field">
            <label class="mz-label">{{ t('settings.password.confirmPass') }}</label>
            <input v-model="pwForm.confirmNewPassword" type="password" class="mz-input" autocomplete="new-password" required />
          </div>
        </div>
        <div class="mz-row-between" style="gap: 10px; flex-wrap: wrap;">
          <button
            v-if="credentialsConfigured"
            type="button"
            class="mz-btn mz-btn-danger"
            :disabled="revokeBusy || pwBusy"
            @click="revokeAllBrowserSessions"
          >
            {{ t('settings.password.revokeAllBtn') }}
          </button>
          <span v-else />
          <button type="submit" class="mz-btn mz-btn-primary" :disabled="pwBusy">
            {{ credentialsConfigured ? t('settings.password.updateBtn') : t('settings.password.enableBtn') }}
          </button>
        </div>
      </form>
    </section>

    <!-- Sticky Save Bar -->
    <div v-if="pendingChanges > 0" class="mz-save-bar">
      <div class="mz-row" style="gap: 8px;">
        <Activity :size="16" style="color: var(--mz-accent);" />
        <span style="font-weight: 580;">{{ t('settings.unsavedCount', { count: pendingChanges }) }}</span>
      </div>
      <div class="mz-row" style="gap: 8px;">
        <button type="button" class="mz-btn mz-btn-sm" :disabled="saving" @click="discard">{{ t('settings.discard') }}</button>
        <button type="button" class="mz-btn mz-btn-sm" :disabled="saving" @click="save(false)">
          <Save :size="14" />
          {{ t('settings.saveChanges') }}
        </button>
        <button type="button" class="mz-btn mz-btn-primary mz-btn-sm" :disabled="saving" @click="save(true)">
          <RotateCw :size="14" />
          {{ t('settings.saveAndRestart') }}
        </button>
      </div>
    </div>
    <div v-else class="mz-row" style="justify-content: flex-end;">
      <button type="button" class="mz-btn" :disabled="saving" @click="save(false)">
        <Save :size="14" />
        {{ t('settings.saveChanges') }}
      </button>
      <button type="button" class="mz-btn mz-btn-primary" :disabled="saving" @click="save(true)">
        <RotateCw :size="14" />
        {{ t('settings.saveAndRestart') }}
      </button>
    </div>
  </div>
</template>

<style scoped>
.mz-preset-card {
  display: flex;
  flex-direction: column;
  padding: 15px;
  border-radius: var(--mz-radius-md);
  border: 1px solid var(--mz-border);
  background: var(--mz-surface-subtle);
  transition: border-color 150ms var(--mz-ease), background-color 150ms var(--mz-ease);
}

.mz-preset-card.active {
  border-color: var(--mz-ok-border);
  background: var(--mz-surface);
}

.mz-preset-dot {
  width: 10px;
  height: 10px;
  border-radius: 50%;
}

.mz-collapse-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  width: 100%;
  border: 0;
  background: transparent;
  padding: 0;
  cursor: pointer;
  color: inherit;
}
</style>
