<script setup lang="ts">
import { computed, onMounted, reactive, ref } from 'vue';
import { useI18n } from 'vue-i18n';
import {
  Activity,
  ArrowRight,
  ChevronDown,
  ChevronUp,
  Cpu,
  FolderOpen,
  FolderUp,
  Gamepad2,
  KeyRound,
  Monitor,
  Network,
  Plus,
  RotateCw,
  Save,
  Settings,
  Shield,
  Sliders,
  Trash2,
  Volume2,
} from 'lucide-vue-next';
import StatusPill from '../components/StatusPill.vue';
import ToggleSwitch from '../components/ToggleSwitch.vue';
import { api, ApiError } from '../lib/api';
import {
  buildConfigPayload,
  buildDefaultsMap,
  changesRequireRestart,
  countConfigChanges,
  isFieldVisible,
  normalizeToggleValue,
  parsePrepCmds,
  type ConfigSchema,
  type ConfigSchemaField,
  type ConfigSchemaOption,
  type PrepCmdPair,
} from '../lib/configSchema';
import { mizarBridge } from '../lib/mizarBridge';
import type { AdminRouteName } from '../lib/router';

const props = defineProps<{
  isNative: boolean;
  credentialsConfigured: boolean;
  remoteAccessEnabled: boolean;
}>();

const emit = defineEmits<{
  (e: 'navigate', route: AdminRouteName): void;
  (e: 'credentials-updated'): void;
  (e: 'toast', payload: { tone: 'ok' | 'danger' | 'info'; message: string }): void;
}>();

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

const pwForm = ref({
  currentUsername: '',
  currentPassword: '',
  newUsername: '',
  newPassword: '',
  confirmNewPassword: '',
});
const pwBusy = ref(false);
const revokeBusy = ref(false);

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

const combinedDraft = computed(() => ({
  ...draft.value,
  global_prep_cmd: prepCmds.value,
}));

const pendingChanges = computed(() => countConfigChanges(combinedDraft.value, original.value, schema.value));
const needsRestart = computed(() => changesRequireRestart(combinedDraft.value, original.value, schema.value));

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

function setEnabled(key: string, on: boolean) {
  draft.value[key] = on ? 'enabled' : 'disabled';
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
  if (opt.labelKey && te(opt.labelKey)) {
    return t(opt.labelKey);
  }
  return opt.fallbackLabel;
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
  try {
    const res = await api.getConfig();
    const rawSchema = res.schema as ConfigSchema | undefined;
    if (rawSchema && Array.isArray(rawSchema.groups) && Array.isArray(rawSchema.fields)) {
      schema.value = rawSchema;
    }

    const cleaned: Record<string, unknown> = { ...res };
    delete cleaned.status;
    delete cleaned.platform;
    delete cleaned.version;
    delete cleaned.schema;

    const parsedPrep = parsePrepCmds(cleaned.global_prep_cmd);
    prepCmds.value = parsedPrep;
    cleaned.global_prep_cmd = JSON.parse(JSON.stringify(parsedPrep));

    const defs = buildDefaultsMap(schema.value);
    original.value = JSON.parse(JSON.stringify(cleaned));
    draft.value = { ...defs, ...JSON.parse(JSON.stringify(cleaned)) };
  } catch (err) {
    emit('toast', { tone: 'danger', message: err instanceof Error ? err.message : t('common.unknownError') });
  } finally {
    loading.value = false;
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

function discard() {
  draft.value = { ...defaults.value, ...JSON.parse(JSON.stringify(original.value)) };
  prepCmds.value = parsePrepCmds(original.value.global_prep_cmd);
}

async function pickDirectory(field: ConfigSchemaField) {
  const picked = await mizarBridge.pickDirectory({ title: fieldLabel(field.key) });
  if (picked) setStr(field.key, picked);
}

async function save(andRestart = false) {
  saving.value = true;
  try {
    const payload = buildConfigPayload(combinedDraft.value, original.value, schema.value);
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
    <div v-if="loading && orderedGroups.length === 0" class="mz-card">
      <div class="mz-hint">{{ t('common.loading') }}</div>
    </div>

    <section v-for="group in orderedGroups" :key="group.id" class="mz-card">
      <div class="mz-card-head">
        <div>
          <h3 class="mz-card-title">
            <component :is="group.icon" :size="16" style="color: var(--mz-accent);" />
            {{ groupTitle(group.id) }}
          </h3>
          <p v-if="groupSubtitle(group.id)" class="mz-card-sub">{{ groupSubtitle(group.id) }}</p>
        </div>
        <StatusPill v-if="group.id === 'security'" :tone="remoteAccessEnabled ? 'ok' : 'warn'" dot>
          {{ remoteAccessEnabled ? t('overview.remoteAccessOn') : t('overview.remoteAccessOff') }}
        </StatusPill>
      </div>

      <!-- Native Launch at Login inside General -->
      <div v-if="group.id === 'general' && isNative && loginItem !== null" class="mz-form-row">
        <div class="mz-form-row-meta">
          <div class="mz-label">{{ t('settings.loginItemTitle') }}</div>
          <div class="mz-hint">{{ t('settings.loginItemSub') }}</div>
        </div>
        <ToggleSwitch :model-value="Boolean(loginItem)" :disabled="loginItemBusy" @update:model-value="toggleLoginItem" />
      </div>

      <!-- Primary Fields -->
      <template v-for="field in group.primaryFields" :key="field.key">
        <div class="mz-form-row">
          <div class="mz-form-row-meta">
            <div class="mz-row" style="gap: 6px; flex-wrap: wrap;">
              <span class="mz-label">{{ fieldLabel(field.key) }}</span>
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
            <div v-if="fieldDesc(field.key)" class="mz-hint">{{ fieldDesc(field.key) }}</div>
          </div>

          <ToggleSwitch
            v-if="field.type === 'bool'"
            :model-value="isEnabled(field)"
            @update:model-value="setEnabled(field.key, $event)"
          />

          <div v-else-if="field.type === 'enum'" class="mz-form-row-control">
            <select
              class="mz-select"
              :value="str(field.key) || field.default"
              @change="setStr(field.key, ($event.target as HTMLSelectElement).value)"
            >
              <option v-for="opt in field.options || []" :key="opt.value" :value="opt.value">
                {{ optionLabel(opt) }}
              </option>
            </select>
          </div>

          <div v-else-if="field.type === 'int' || field.type === 'double'" class="mz-form-row-control">
            <input
              type="number"
              class="mz-input tabular"
              :min="field.min"
              :max="field.max"
              :step="field.step ?? (field.type === 'int' ? 1 : 0.1)"
              :placeholder="field.placeholder"
              :value="str(field.key)"
              @input="setStr(field.key, ($event.target as HTMLInputElement).value)"
            />
          </div>

          <div v-else-if="field.type === 'directory'" class="mz-form-row-control" style="max-width: 360px; width: 100%;">
            <div class="mz-input-group">
              <input
                class="mz-input mono"
                :placeholder="field.placeholder"
                :value="str(field.key)"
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
              :value="str(field.key)"
              @input="setStr(field.key, ($event.target as HTMLInputElement).value)"
            />
          </div>
        </div>
      </template>

      <!-- Admin Credentials inside Security -->
      <div v-if="group.id === 'security'" class="mz-security-block">
        <div style="margin-bottom: 12px;">
          <div class="mz-card-title" style="font-size: 13.5px;">
            <KeyRound :size="15" style="color: var(--mz-accent);" />
            {{ credentialsConfigured ? t('settings.securityTitle') : t('settings.securitySetupTitle') }}
          </div>
          <p class="mz-card-sub" style="margin-top: 3px;">
            {{ credentialsConfigured ? t('settings.securitySub') : t('settings.securitySetupSub') }}
          </p>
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
      </div>

      <!-- Per-Section Collapsible Advanced -->
      <div v-if="group.advancedFields.length > 0" class="mz-section-adv">
        <button type="button" class="mz-collapse-head mz-section-adv-toggle" @click="toggleAdvanced(group.id)">
          <span class="mz-row" style="gap: 6px; font-size: 13px; font-weight: 580; color: var(--mz-text-secondary);">
            <Sliders :size="14" />
            {{ t('settings.sectionAdvanced') }}
            <span class="mz-pill neutral tabular" style="font-size: 10.5px; padding: 1px 6px;">
              {{ group.advancedFields.length }}
            </span>
          </span>
          <ChevronUp v-if="advancedOpen[group.id]" :size="16" />
          <ChevronDown v-else :size="16" />
        </button>

        <div v-if="advancedOpen[group.id]" class="mz-section-adv-body">
          <template v-for="field in group.advancedFields" :key="field.key">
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

            <!-- Standard Advanced Row -->
            <div v-else class="mz-form-row">
              <div class="mz-form-row-meta">
                <div class="mz-row" style="gap: 6px; flex-wrap: wrap;">
                  <span class="mz-label">{{ fieldLabel(field.key) }}</span>
                  <span v-if="scopeBadge(field.scope)" class="mz-pill neutral" style="font-size: 10.5px; padding: 1px 7px;">
                    {{ scopeBadge(field.scope) }}
                  </span>
                </div>
                <div v-if="fieldDesc(field.key)" class="mz-hint">{{ fieldDesc(field.key) }}</div>
              </div>

              <ToggleSwitch
                v-if="field.type === 'bool'"
                :model-value="isEnabled(field)"
                @update:model-value="setEnabled(field.key, $event)"
              />

              <div v-else-if="field.type === 'enum'" class="mz-form-row-control">
                <select
                  class="mz-select"
                  :value="str(field.key) || field.default"
                  @change="setStr(field.key, ($event.target as HTMLSelectElement).value)"
                >
                  <option v-for="opt in field.options || []" :key="opt.value" :value="opt.value">
                    {{ optionLabel(opt) }}
                  </option>
                </select>
              </div>

              <div v-else-if="field.type === 'int' || field.type === 'double'" class="mz-form-row-control">
                <input
                  type="number"
                  class="mz-input tabular"
                  :min="field.min"
                  :max="field.max"
                  :step="field.step ?? (field.type === 'int' ? 1 : 0.1)"
                  :placeholder="field.placeholder"
                  :value="str(field.key)"
                  @input="setStr(field.key, ($event.target as HTMLInputElement).value)"
                />
              </div>

              <div v-else class="mz-form-row-control">
                <input
                  :type="field.type === 'password' ? 'password' : 'text'"
                  class="mz-input"
                  :class="{ mono: field.key.includes('address') || field.key.includes('ip') || field.key.includes('port') || field.key.includes('ice') || field.key.includes('resolution') || field.key.includes('keybindings') || field.key.includes('output') }"
                  :autocomplete="field.type === 'password' ? 'new-password' : 'off'"
                  :placeholder="field.placeholder"
                  :value="str(field.key)"
                  @input="setStr(field.key, ($event.target as HTMLInputElement).value)"
                />
              </div>
            </div>
          </template>
        </div>
      </div>
    </section>

    <!-- Sticky Save Bar -->
    <div v-if="pendingChanges > 0" class="mz-save-bar">
      <div class="mz-row" style="gap: 8px;">
        <Activity :size="16" style="color: var(--mz-accent);" />
        <span style="font-weight: 580;">{{ t('settings.unsavedCount', { count: pendingChanges }) }}</span>
        <span v-if="!needsRestart" class="mz-pill ok" style="font-size: 11px;">{{ t('settings.hotApplyHint') }}</span>
      </div>
      <div class="mz-row" style="gap: 8px;">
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
        <button v-if="needsRestart" type="button" class="mz-btn mz-btn-sm mz-btn-primary" :disabled="saving" @click="save(true)">
          <RotateCw :size="14" />
          {{ t('settings.saveAndRestart') }}
        </button>
      </div>
    </div>
  </div>
</template>
