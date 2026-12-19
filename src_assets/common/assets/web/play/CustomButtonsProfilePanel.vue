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
        <FilePlus2 :size="13" />
        <span>{{ $t('play.custom_new_blank_short') }}</span>
      </button>
      <button
        type="button"
        class="cb-tbtn"
        @click="onSaveCurrentAsNewProfile"
        :title="$t('play.custom_save_as_profile_hint')"
      >
        <Copy :size="13" />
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
            @keydown.esc.prevent="cancelProfileRename"
          />
          <div class="cb-pm-item-actions" @click.stop>
            <button
              type="button"
              class="cb-tbtn cb-tbtn-done"
              @click="onCommitProfileRename(p.id)"
              :title="$t('play.custom_rename')"
            >
              <Check :size="12" />
            </button>
            <button type="button" class="cb-tbtn" @click="cancelProfileRename">
              <X :size="12" />
            </button>
          </div>
        </template>

        <template v-else>
          <div class="cb-pm-item-main">
            <div class="cb-pm-item-name">
              <Check v-if="p.id === activeProfileId" :size="12" class="cb-pm-active-icon" />
              <span class="cb-pm-name-text">{{ p.name }}</span>
            </div>
            <div class="cb-pm-item-meta">
              <span class="cb-pm-badge" :class="p.builtin ? 'cb-pm-badge-builtin' : 'cb-pm-badge-custom'">
                {{ p.builtin ? $t('play.custom_profile_builtin') : $t('play.custom_profile_custom') }}
              </span>
              <span
                v-if="p.device === 'desktop' || p.device === 'mobile'"
                class="cb-pm-badge"
                :class="p.device === 'desktop' ? 'cb-pm-badge-desktop' : 'cb-pm-badge-mobile'"
              >
                {{ p.device === 'desktop' ? $t('play.custom_profile_desktop') : $t('play.custom_profile_mobile') }}
              </span>
              <span>{{ $t('play.custom_profile_btn_count', { count: p.buttons.length }) }}</span>
            </div>
          </div>
          <div class="cb-pm-item-actions" @click.stop>
            <button type="button" class="cb-tbtn" @click="startProfileRename(p)" :title="$t('play.custom_rename')">
              <Pencil :size="12" />
            </button>
            <button
              type="button"
              class="cb-tbtn"
              @click="emit('duplicate-profile', p.id)"
              :title="$t('play.custom_duplicate_profile')"
            >
              <Copy :size="12" />
            </button>
            <button
              type="button"
              class="cb-tbtn"
              @click="emit('export-profile', p.id)"
              :title="$t('play.custom_export_json')"
            >
              <Download :size="12" />
            </button>
            <button
              v-if="profiles.length > 1"
              type="button"
              class="cb-tbtn cb-tbtn-danger"
              @click="onDeleteProfile(p.id)"
              :title="$t('play.custom_delete_profile')"
            >
              <Trash2 :size="12" />
            </button>
          </div>
        </template>
      </div>
    </div>

    <!-- Side Drawer & Idle Dim Settings -->
    <div class="cb-pm-dock-card">
      <div class="cb-pm-dock-title">{{ $t('play.custom_side_dock_settings') }}</div>

      <div class="cb-pm-dock-row">
        <span class="cb-pm-dock-label">{{ $t('play.custom_side_edge') }}</span>
        <div class="cb-seg">
          <button
            type="button"
            class="cb-seg-btn"
            :class="{ active: sideDockEdge === 'left' }"
            @click="emit('update-dock-settings', { sideDockEdge: 'left' })"
          >
            {{ $t('play.custom_side_left') }}
          </button>
          <button
            type="button"
            class="cb-seg-btn"
            :class="{ active: sideDockEdge !== 'left' }"
            @click="emit('update-dock-settings', { sideDockEdge: 'right' })"
          >
            {{ $t('play.custom_side_right') }}
          </button>
        </div>
      </div>

      <div class="cb-pm-dock-row">
        <span class="cb-pm-dock-label">{{ $t('play.custom_drawer_mode') }}</span>
        <div class="cb-seg">
          <button
            type="button"
            class="cb-seg-btn"
            :class="{ active: drawerMode !== 'canvas' }"
            @click="emit('update-dock-settings', { drawerMode: 'tray' })"
          >
            {{ $t('play.custom_drawer_mode_tray') }}
          </button>
          <button
            type="button"
            class="cb-seg-btn"
            :class="{ active: drawerMode === 'canvas' }"
            @click="emit('update-dock-settings', { drawerMode: 'canvas' })"
          >
            {{ $t('play.custom_drawer_mode_canvas') }}
          </button>
        </div>
      </div>

      <div v-if="drawerMode !== 'canvas'" class="cb-pm-dock-row">
        <span class="cb-pm-dock-label">{{ $t('play.custom_drawer_columns') }}</span>
        <div class="cb-seg">
          <button
            v-for="cols in [1, 2, 3]"
            :key="cols"
            type="button"
            class="cb-seg-btn"
            :class="{ active: drawerColumns === cols }"
            @click="emit('update-dock-settings', { drawerColumns: cols })"
          >
            {{ cols }}
          </button>
        </div>
      </div>

      <div class="cb-pm-dock-row">
        <span class="cb-pm-dock-label">{{ $t('play.custom_idle_dim') }}</span>
        <div class="cb-seg">
          <button
            v-for="sec in [0, 5, 10, 15]"
            :key="sec"
            type="button"
            class="cb-seg-btn"
            :class="{ active: idleDimSeconds === sec }"
            @click="emit('update-dock-settings', { idleDimSeconds: sec })"
          >
            {{ sec === 0 ? $t('play.off') : `${sec}s` }}
          </button>
        </div>
      </div>

      <label class="cb-pm-toggle">
        <input
          type="checkbox"
          :checked="drawerAutoCollapse"
          @change="emit('update-dock-settings', { drawerAutoCollapse: $event.target.checked })"
        />
        <span>{{ $t('play.custom_drawer_auto_collapse') }}</span>
      </label>

      <label class="cb-pm-toggle">
        <input
          type="checkbox"
          :checked="showFloatingBall"
          @change="emit('toggle-show-floating-ball', $event.target.checked)"
        />
        <span>{{ $t('play.custom_show_fab') }}</span>
      </label>
    </div>

    <!-- Manager Footer -->
    <div class="cb-pm-footer">
      <div class="cb-pm-footer-btns">
        <button type="button" class="cb-tbtn" @click="emit('open-import')">
          <Upload :size="12" />
          <span>{{ $t('play.custom_import_json') }}</span>
        </button>
        <button type="button" class="cb-tbtn" @click="emit('open-export-all')">
          <Download :size="12" />
          <span>{{ $t('play.custom_export_all') }}</span>
        </button>
        <button type="button" class="cb-tbtn" @click="emit('reset-presets')">
          <RotateCcw :size="12" />
          <span>{{ $t('play.custom_reset_presets') }}</span>
        </button>
      </div>
    </div>
  </div>
</template>

<script setup>
import { ref } from 'vue';
import {
  Check,
  Copy,
  Download,
  FilePlus2,
  Pencil,
  RotateCcw,
  Trash2,
  Upload,
  X,
} from 'lucide-vue-next';

defineProps({
  profiles: { type: Array, required: true },
  activeProfileId: { type: String, default: '' },
  showFloatingBall: { type: Boolean, default: true },
  sideDockEdge: { type: String, default: 'right' },
  drawerMode: { type: String, default: 'tray' },
  drawerAutoCollapse: { type: Boolean, default: true },
  drawerColumns: { type: Number, default: 2 },
  idleDimSeconds: { type: Number, default: 5 },
});

const emit = defineEmits([
  'select-profile',
  'create-blank-profile',
  'save-current-as-profile',
  'rename-profile',
  'duplicate-profile',
  'export-profile',
  'delete-profile',
  'toggle-show-floating-ball',
  'update-dock-settings',
  'open-import',
  'open-export-all',
  'reset-presets',
]);

const newProfileName = ref('');
const renamingProfileId = ref(null);
const renameBuffer = ref('');

function startProfileRename(profile) {
  renamingProfileId.value = profile.id;
  renameBuffer.value = profile.name || '';
}

function cancelProfileRename() {
  renamingProfileId.value = null;
  renameBuffer.value = '';
}

function onCommitProfileRename(profileId) {
  emit('rename-profile', { profileId, name: renameBuffer.value });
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
  gap: 8px;
  padding: 7px 9px;
  border-radius: 10px;
  border: 1px solid rgba(255, 255, 255, 0.12);
  background: rgba(255, 255, 255, 0.05);
  cursor: pointer;
  transition: background-color 120ms ease, border-color 120ms ease;
}

.cb-pm-item:hover {
  background: rgba(255, 255, 255, 0.1);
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
  font-size: 12px;
  font-weight: 600;
  color: #f8fafc;
}

.cb-pm-active-icon {
  color: #38bdf8;
  flex-shrink: 0;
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
  font-size: 10px;
  color: #94a3b8;
}

.cb-pm-badge {
  padding: 1px 5px;
  border-radius: 4px;
  font-size: 9px;
  font-weight: 600;
}

.cb-pm-badge-custom {
  background: rgba(59, 130, 246, 0.25);
  color: #93c5fd;
}

.cb-pm-badge-builtin {
  background: rgba(148, 163, 184, 0.2);
  color: #cbd5e1;
}

.cb-pm-badge-desktop {
  background: rgba(124, 92, 255, 0.24);
  color: #c4b5fd;
}

.cb-pm-badge-mobile {
  background: rgba(20, 184, 166, 0.24);
  color: #5eead4;
}

.cb-pm-rename-input {
  flex: 1;
  min-width: 0;
}

.cb-pm-item-actions {
  display: inline-flex;
  align-items: center;
  gap: 3px;
  flex-shrink: 0;
}

.cb-pm-dock-card {
  display: flex;
  flex-direction: column;
  gap: 8px;
  padding: 9px 10px;
  border-radius: 10px;
  border: 1px solid rgba(255, 255, 255, 0.1);
  background: rgba(255, 255, 255, 0.03);
}

.cb-pm-dock-title {
  font-size: 11px;
  font-weight: 700;
  color: rgba(226, 232, 240, 0.9);
  letter-spacing: 0.02em;
}

.cb-pm-dock-row {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
}

.cb-pm-dock-label {
  font-size: 11px;
  color: rgba(148, 163, 184, 0.95);
  white-space: nowrap;
}

.cb-pm-footer {
  display: flex;
  flex-direction: column;
  gap: 8px;
  padding-top: 8px;
  border-top: 1px solid rgba(255, 255, 255, 0.1);
}

.cb-pm-toggle {
  display: flex;
  align-items: center;
  gap: 8px;
  padding: 2px;
  font-size: 12px;
  color: #e2e8f0;
  cursor: pointer;
}

.cb-pm-footer-btns {
  display: flex;
  flex-wrap: wrap;
  gap: 6px;
}
</style>
