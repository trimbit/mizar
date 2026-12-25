<template>
  <!-- Docked Profile Manager Panel -->
  <div class="cb-pm-docked">
    <!-- Create Custom Profile -->
    <div class="cb-pm-create">
      <input
        type="text"
        class="cb-input cb-pm-create-input"
        v-model="newProfileName"
        :placeholder="$t('play.custom_new_profile_placeholder')"
        maxlength="40"
        @keydown.enter.prevent="onCreateBlankProfile"
      />
      <button type="button" class="cb-tbtn cb-tbtn-accent" @click="onCreateBlankProfile">
        <FilePlus2 :size="14" />
        <span>{{ $t('play.custom_new_blank_short') }}</span>
      </button>
      <button
        type="button"
        class="cb-tbtn"
        @click="onSaveCurrentAsNewProfile"
        :title="$t('play.custom_save_as_profile_hint')"
              :aria-label="$t('play.custom_save_as_profile_hint')"
      >
        <Copy :size="14" />
        <span>{{ $t('play.custom_save_as_short') }}</span>
      </button>
    </div>

    <!-- Profiles List -->
    <div class="cb-pm-list">
      <div
        v-for="p in profiles"
        :key="p.id"
        class="cb-pm-item"
        :class="{ active: p.id === activeProfileId }"
        @click="renamingProfileId !== p.id && emit('select-profile', p.id)"
      >
        <template v-if="renamingProfileId === p.id">
          <input
            type="text"
            class="cb-input cb-pm-rename-input"
            v-model="renameBuffer"
            maxlength="40"
            @click.stop
            @keydown.enter.prevent="onCommitProfileRename(p.id)"
          />
          <div class="cb-pm-item-actions" @click.stop>
            <button
              type="button"
              class="cb-tbtn cb-tbtn-done"
              @click="onCommitProfileRename(p.id)"
              :title="$t('play.custom_rename')"
              :aria-label="$t('play.custom_rename')"
            >
              <Check :size="14" />
            </button>
            <button type="button" class="cb-tbtn" @click="cancelProfileRename">
              <X :size="14" />
            </button>
          </div>
        </template>

        <template v-else>
          <div class="cb-pm-item-main">
            <div class="cb-pm-item-name">
              <Check v-if="p.id === activeProfileId" :size="14" />
              <span class="cb-pm-name-text">{{ layoutLabel(p.name) }}</span>
            </div>
            <div class="cb-pm-item-meta">{{ profileMeta(p) }}</div>
          </div>
          <div class="cb-pm-item-actions" @click.stop>
            <button type="button" class="cb-tbtn cb-tbtn-plain" @click="startProfileRename(p)" :title="$t('play.custom_rename')"
              :aria-label="$t('play.custom_rename')">
              <Pencil :size="14" />
            </button>
            <button
              type="button"
              class="cb-tbtn cb-tbtn-plain"
              @click="emit('duplicate-profile', p.id)"
              :title="$t('play.custom_duplicate_profile')"
              :aria-label="$t('play.custom_duplicate_profile')"
            >
              <Copy :size="14" />
            </button>
            <button
              type="button"
              class="cb-tbtn cb-tbtn-plain"
              @click="emit('export-profile', p.id)"
              :title="$t('play.custom_export_json')"
              :aria-label="$t('play.custom_export_json')"
            >
              <Download :size="14" />
            </button>
            <button
              v-if="profiles.length > 1"
              type="button"
              class="cb-tbtn cb-tbtn-plain cb-tbtn-danger"
              @click="onDeleteProfile(p.id)"
              :title="$t('play.custom_delete_profile')"
            >
              <Trash2 :size="14" />
            </button>
          </div>
        </template>
      </div>
    </div>

    <!-- Multi-Dock Manager & Idle Auto-Dim -->
    <div class="cb-pm-dock-card">
      <div class="cb-pm-dock-head">
        <span class="cb-pm-dock-title">{{ $t('play.custom_docks_title') }} ({{ activeDocks.length }}/6)</span>
        <button
          type="button"
          class="cb-tbtn cb-tbtn-accent"
          :disabled="activeDocks.length >= 6"
          @click="emit('create-dock', '')"
        >
          <Plus :size="14" />
          <span>{{ $t('play.custom_dock_add') }}</span>
        </button>
      </div>

      <div v-if="activeDocks.length === 0" class="cb-pm-dock-empty">
        {{ $t('play.custom_docks_empty') }}
      </div>

      <div v-for="dock in activeDocks" :key="dock.id" class="cb-pm-dock-item">
        <input
          type="text"
          class="cb-input cb-pm-dock-name"
          :value="layoutLabel(dock.label)"
          :placeholder="$t('play.custom_drawer_preview')"
          maxlength="14"
          @change="onDockLabelChange(dock.id, $event)"
        />
        <span class="cb-pm-dock-count">{{ dockButtonCount(dock.id) }}</span>
        <button
          type="button"
          class="cb-tbtn"
          :class="{ active: !dock.autoCollapse }"
          :title="dock.autoCollapse ? $t('play.custom_drawer_pin_hint') : $t('play.custom_drawer_unpin_hint')"
              :aria-label="dock.autoCollapse ? $t('play.custom_drawer_pin_hint') : $t('play.custom_drawer_unpin_hint')"
          @click="emit('toggle-dock-autocollapse', dock.id)"
        >
          <Pin v-if="!dock.autoCollapse" :size="14" />
          <PinOff v-else :size="14" />
        </button>
        <button
          type="button"
          class="cb-tbtn cb-tbtn-danger"
          :title="$t('play.custom_dock_delete')"
              :aria-label="$t('play.custom_dock_delete')"
          @click="emit('delete-dock', dock.id)"
        >
          <Trash2 :size="14" />
        </button>
      </div>

      <div class="play-ui-rows play-ui-rows-after">
        <PlaySwitchRow
          :label="$t('play.custom_idle_dim')"
          :hint="$t('play.custom_idle_dim_hint')"
          :model-value="idleDim"
          @update:model-value="emit('toggle-idle-dim', $event)"
        />
        <PlaySwitchRow
          :label="$t('play.custom_show_fab')"
          :hint="$t('play.custom_show_fab_hint')"
          :model-value="showFloatingBall"
          @update:model-value="emit('toggle-show-floating-ball', $event)"
        />
      </div>
    </div>

    <!-- Manager Footer -->
    <div class="cb-pm-footer">
      <div class="cb-pm-footer-btns">
        <button type="button" class="cb-tbtn" @click="emit('open-import')">
          <Upload :size="14" />
          <span>{{ $t('play.custom_import_json') }}</span>
        </button>
        <button type="button" class="cb-tbtn" @click="emit('open-export-all')">
          <Download :size="14" />
          <span>{{ $t('play.custom_export_all_btn') }}</span>
        </button>
        <button type="button" class="cb-tbtn" @click="emit('reset-presets')">
          <RotateCcw :size="14" />
          <span>{{ $t('play.custom_reset_presets') }}</span>
        </button>
      </div>
    </div>
  </div>
</template>

<script setup>
import { ref } from 'vue';
import { useI18n } from 'vue-i18n';
import {
  Check,
  Copy,
  Download,
  FilePlus2,
  Pencil,
  Pin,
  PinOff,
  Plus,
  RotateCcw,
  Trash2,
  Upload,
  X,
} from 'lucide-vue-next';
import { useLayoutText } from './custom_buttons_text.js';
import PlaySwitchRow from './PlaySwitchRow.vue';
import { useEscapeKey } from './use_escape_stack.js';

const { t } = useI18n();
const { layoutLabel } = useLayoutText();

const props = defineProps({
  profiles: { type: /** @type {import('vue').PropType<Array<Record<string, any>>>} */ (Array), required: true },
  activeProfileId: { type: String, default: '' },
  activeDocks: { type: /** @type {import('vue').PropType<Array<Record<string, any>>>} */ (Array), default: () => [] },
  activeButtons: { type: /** @type {import('vue').PropType<Array<Record<string, any>>>} */ (Array), default: () => [] },
  idleDim: { type: Boolean, default: true },
  showFloatingBall: { type: Boolean, default: true },
});

const emit = defineEmits([
  'select-profile',
  'create-blank-profile',
  'save-current-as-profile',
  'rename-profile',
  'duplicate-profile',
  'export-profile',
  'delete-profile',
  'create-dock',
  'rename-dock',
  'delete-dock',
  'toggle-dock-autocollapse',
  'toggle-idle-dim',
  'toggle-show-floating-ball',
  'open-import',
  'open-export-all',
  'reset-presets',
]);

function dockButtonCount(dockId) {
  return (props.activeButtons || []).filter((b) => b.dockId === dockId).length;
}

function onDockLabelChange(dockId, event) {
  const input = /** @type {HTMLInputElement | null} */ (event?.target);
  const dock = props.activeDocks.find((d) => d.id === dockId);
  // The field shows the translated name: writing it back unchanged would replace the stored one
  if (!input || input.value.trim() === layoutLabel(dock?.label)) return;
  emit('rename-dock', { dockId, label: input.value });
}

function profileMeta(p) {
  const device = { desktop: 'play.custom_profile_desktop', mobile: 'play.custom_profile_mobile' }[p.device];
  return [
    t(p.builtin ? 'play.custom_profile_builtin' : 'play.custom_profile_custom'),
    device ? t(device) : '',
    t('play.custom_profile_btn_count', { count: p.buttons.length }),
  ]
    .filter(Boolean)
    .join(' · ');
}

const newProfileName = ref('');
const renamingProfileId = ref(null);
const renameBuffer = ref('');

function startProfileRename(profile) {
  renamingProfileId.value = profile.id;
  renameBuffer.value = layoutLabel(profile.name);
}

function cancelProfileRename() {
  renamingProfileId.value = null;
  renameBuffer.value = '';
}

// Escape leaves the rename before it closes the editor
useEscapeKey(() => renamingProfileId.value, cancelProfileRename);

function onCommitProfileRename(profileId) {
  const profile = props.profiles.find((p) => p.id === profileId);
  if (renameBuffer.value.trim() !== layoutLabel(profile?.name)) {
    emit('rename-profile', { profileId, name: renameBuffer.value });
  }
  cancelProfileRename();
}

function onCreateBlankProfile() {
  const name = newProfileName.value;
  newProfileName.value = '';
  emit('create-blank-profile', name);
}

function onSaveCurrentAsNewProfile() {
  const name = newProfileName.value;
  newProfileName.value = '';
  emit('save-current-as-profile', name);
}

function onDeleteProfile(profileId) {
  if (renamingProfileId.value === profileId) {
    cancelProfileRename();
  }
  emit('delete-profile', profileId);
}
</script>

<style scoped>
.cb-pm-docked {
  display: flex;
  flex-direction: column;
  gap: 10px;
}

.cb-pm-create {
  display: flex;
  align-items: center;
  gap: 5px;
  flex-wrap: wrap;
}

.cb-pm-create-input {
  flex: 1;
  min-width: 120px;
}

.cb-pm-list {
  display: flex;
  flex-direction: column;
  gap: 6px;
}

.cb-pm-item {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: var(--play-space-3);
  padding: var(--play-space-3) var(--play-space-3) var(--play-space-3) var(--play-space-4);
  border-radius: var(--play-radius-control);
  border: 1px solid var(--play-border);
  background: rgba(255, 255, 255, 0.05);
  cursor: pointer;
  transition: background-color 120ms ease, border-color 120ms ease;
}

.cb-pm-item:hover {
  background: var(--play-border);
}

.cb-pm-item.active {
  background: var(--play-accent-soft);
  border-color: var(--play-accent-border);
}

.cb-pm-item-main {
  display: flex;
  flex-direction: column;
  gap: 2px;
  min-width: 0;
  flex: 1;
}

.cb-pm-item-name {
  display: flex;
  align-items: center;
  gap: 5px;
  font-size: var(--play-font-body);
  font-weight: 600;
  color: var(--play-text);
}

.cb-pm-name-text {
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.cb-pm-item-meta {
  display: flex;
  align-items: center;
  gap: 6px;
  font-size: var(--play-font-note);
  color: var(--play-text-muted);
}

.cb-pm-rename-input {
  flex: 1;
  min-width: 0;
}

.cb-pm-item-actions {
  display: inline-flex;
  align-items: center;
  gap: 0;
  flex-shrink: 0;
}

.cb-pm-dock-card {
  display: flex;
  flex-direction: column;
  gap: var(--play-space-3);
  padding: var(--play-space-5) var(--play-space-5) var(--play-space-1);
  border-radius: var(--play-radius-card);
  border: 1px solid var(--play-border);
  background: rgba(255, 255, 255, 0.03);
}

.cb-pm-dock-title {
  font-size: var(--play-font-body);
  font-weight: 600;
  color: var(--play-text-secondary);
  letter-spacing: 0.02em;
}

.cb-pm-dock-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
}

.cb-pm-dock-empty {
  font-size: var(--play-font-note);
  color: var(--play-text-muted);
}

.cb-pm-dock-item {
  display: flex;
  align-items: center;
  gap: 5px;
}

.cb-pm-dock-name {
  flex: 1;
  min-width: 0;
}

.cb-pm-dock-count {
  font-size: var(--play-font-note);
  color: var(--play-text-muted);
  min-width: 18px;
  text-align: center;
  font-variant-numeric: tabular-nums;
}

.cb-pm-footer {
  display: flex;
  flex-direction: column;
  gap: 8px;
  padding-top: 8px;
  border-top: 1px solid var(--play-border);
}

.cb-pm-footer-btns {
  display: grid;
  grid-template-columns: repeat(2, minmax(0, 1fr));
  gap: var(--play-space-2);
}

.cb-pm-footer-btns > :last-child {
  grid-column: 1 / -1;
}
</style>
