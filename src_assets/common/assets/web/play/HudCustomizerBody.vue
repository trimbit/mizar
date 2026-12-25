<template>
  <div class="play-ui-stack">
    <PlayHudPreview v-if="showPreview && !streaming" :config="config" />

    <!-- Card 1: Quick Presets -->
    <section class="play-ui-card">
      <div class="play-ui-card-head">
        <span class="play-ui-card-title">{{ $t('play.hud_presets') }}</span>
        <button type="button" class="play-ui-link-btn" @click="toggleManagePresets">
          {{ managingPresets ? $t('play.preset_done') : $t('play.hud_preset_manage') }}
        </button>
      </div>

      <div v-if="!managingPresets && presets.length" class="play-ui-grid">
        <button
          v-for="preset in presets"
          :key="preset.id"
          type="button"
          class="play-ui-btn"
          :class="{ active: activePresetId === preset.id }"
          :aria-pressed="activePresetId === preset.id"
          :title="presetLabel(preset)"
          @click="applyHudPreset(config, preset)"
        >
          <span class="play-ui-btn-text">{{ presetLabel(preset) }}</span>
        </button>
      </div>
      <p v-else-if="presets.length === 0" class="play-ui-note">{{ $t('play.preset_empty') }}</p>

      <div v-if="managingPresets" class="hc-preset-list">
        <div
          v-for="preset in presets"
          :key="preset.id"
          class="hc-preset-row"
          :class="{ danger: deletingPresetId === preset.id }"
        >
          <template v-if="renamingPresetId === preset.id">
            <input
              ref="renamePresetInputRef"
              type="text"
              class="play-ui-input hc-preset-input"
              maxlength="32"
              :aria-label="$t('play.preset_rename')"
              v-model="renamePresetDraft"
              @keydown.enter.prevent="confirmRenamePreset(preset.id)"
            />
            <button type="button" class="play-ui-btn" @click="cancelRenamePreset">{{ $t('play.cancel') }}</button>
            <button
              type="button"
              class="play-ui-btn play-ui-btn-primary"
              :disabled="!renamePresetDraft.trim()"
              @click="confirmRenamePreset(preset.id)"
            >
              {{ $t('play.preset_done') }}
            </button>
          </template>
          <template v-else-if="deletingPresetId === preset.id">
            <span class="play-ui-label hc-preset-name">{{ $t('play.preset_delete_ask', { name: presetLabel(preset) }) }}</span>
            <button type="button" class="play-ui-btn" @click="deletingPresetId = ''">{{ $t('play.cancel') }}</button>
            <button type="button" class="play-ui-btn play-ui-btn-danger-solid" @click="confirmDeletePreset(preset.id)">
              {{ $t('play.preset_delete_btn') }}
            </button>
          </template>
          <template v-else>
            <span class="play-ui-label hc-preset-name">{{ presetLabel(preset) }}</span>
            <button
              type="button"
              class="play-ui-icon-btn"
              :title="$t('play.preset_rename')"
              :aria-label="$t('play.preset_rename')"
              @click="startRenamePreset(preset)"
            >
              <Pencil :size="14" />
            </button>
            <button
              type="button"
              class="play-ui-icon-btn"
              :title="$t('play.preset_update_current')"
              :aria-label="$t('play.preset_update_current')"
              @click="emit('update-preset', { id: preset.id, fromCurrent: true })"
            >
              <Save :size="14" />
            </button>
            <button
              type="button"
              class="play-ui-icon-btn hc-preset-delete"
              :title="$t('play.preset_delete')"
              :aria-label="$t('play.preset_delete')"
              @click="deletingPresetId = preset.id"
            >
              <Trash2 :size="14" />
            </button>
          </template>
        </div>
      </div>

      <div v-if="savingPreset" class="hc-preset-row hc-preset-save">
        <input
          ref="presetNameInputRef"
          type="text"
          class="play-ui-input hc-preset-input"
          maxlength="32"
          :placeholder="$t('play.preset_name_placeholder')"
          :aria-label="$t('play.preset_name_placeholder')"
          v-model="presetNameDraft"
          @keydown.enter.prevent="confirmSavePreset"
        />
        <button type="button" class="play-ui-btn" @click="cancelSavePreset">{{ $t('play.cancel') }}</button>
        <button
          type="button"
          class="play-ui-btn play-ui-btn-primary"
          :disabled="!presetNameDraft.trim()"
          @click="confirmSavePreset"
        >
          {{ $t('play.preset_save_btn') }}
        </button>
      </div>
      <div v-else class="play-ui-grid hc-preset-actions" :style="{ '--cols': managingPresets ? 2 : 1 }">
        <button type="button" class="play-ui-btn" @click="startSavePreset">
          <Plus :size="14" />{{ $t('play.hud_preset_save_current') }}
        </button>
        <button v-if="managingPresets" type="button" class="play-ui-btn" @click="emit('restore-presets')">
          {{ $t('play.preset_restore_defaults') }}
        </button>
      </div>
    </section>

    <!-- Card 2: Content. One list, one checkbox per toolbar form -->
    <section class="play-ui-card hc-table-card">
      <div class="hc-table-head">
        <span class="play-ui-card-title">{{ $t('play.hud_info_items') }}</span>
        <button
          v-for="form in FORMS"
          :key="form.id"
          type="button"
          class="hc-col-head"
          role="checkbox"
          :aria-checked="columnState(form.stats, STAT_IDS)"
          :title="$t('play.hud_toggle_column')"
          @click="toggleColumn(form.stats, STAT_IDS)"
        >
          {{ $t(form.i18nKey) }}
        </button>
      </div>
      <div class="hc-table">
        <div v-for="item in HUD_STAT_ITEMS" :key="item.id" class="hc-row">
          <span class="hc-row-name">{{ $t(item.i18nKey) }}</span>
          <button
            v-for="form in FORMS"
            :key="form.id"
            type="button"
            class="hc-cell"
            role="checkbox"
            :aria-checked="Boolean(config[form.stats][item.id])"
            :aria-label="`${$t(item.i18nKey)} · ${$t(form.i18nKey)}`"
            @click="config[form.stats][item.id] = !config[form.stats][item.id]"
          >
            <span class="hc-check"><Check :size="12" /></span>
          </button>
        </div>
      </div>

      <div class="hc-table-head hc-table-head-next">
        <span class="play-ui-card-title">{{ $t('play.hud_button_items') }}</span>
        <button
          v-for="form in FORMS"
          :key="form.id"
          type="button"
          class="hc-col-head"
          role="checkbox"
          :aria-checked="columnState(form.buttons, BUTTON_IDS)"
          :title="$t('play.hud_toggle_column')"
          @click="toggleColumn(form.buttons, BUTTON_IDS)"
        >
          {{ $t(form.i18nKey) }}
        </button>
      </div>
      <div ref="btnListRef" class="hc-table">
        <div
          v-for="(btnId, index) in buttonRows"
          :key="btnId"
          :data-btn-id="btnId === 'disconnect' ? undefined : btnId"
          class="hc-row"
          :class="{ dragging: draggingBtnId === btnId }"
        >
          <span v-if="btnId === 'disconnect'" class="hc-drag-handle hc-drag-handle-fixed">
            <Lock :size="12" />
          </span>
          <span
            v-else
            class="hc-drag-handle"
            :title="$t('play.hud_drag_reorder_hint')"
            @pointerdown.stop.prevent="onBtnDragStart($event, btnId)"
          >
            <GripVertical :size="14" />
          </span>
          <span class="hc-row-icon">
            <template v-if="btnId === 'scaleMode'">1:1</template>
            <component v-else :is="HUD_ACTION_ICONS[btnId]" :size="15" />
          </span>
          <span class="hc-row-name">{{ $t(BUTTON_MAP[btnId].i18nKey) }}</span>
          <span v-if="btnId !== 'disconnect'" class="hc-row-order">
            <button
              type="button"
              class="hc-order-btn"
              :disabled="index === 0"
              :aria-label="`${$t('play.hud_move_up')} · ${$t(BUTTON_MAP[btnId].i18nKey)}`"
              @click="moveRow(btnId, index - 1)"
            >
              <ArrowUp :size="13" />
            </button>
            <button
              type="button"
              class="hc-order-btn"
              :disabled="index === buttonRows.length - 2"
              :aria-label="`${$t('play.hud_move_down')} · ${$t(BUTTON_MAP[btnId].i18nKey)}`"
              @click="moveRow(btnId, index + 1)"
            >
              <ArrowDown :size="13" />
            </button>
          </span>
          <button
            v-for="form in FORMS"
            :key="form.id"
            type="button"
            class="hc-cell"
            role="checkbox"
            :aria-checked="Boolean(config[form.buttons][btnId])"
            :aria-label="`${$t(BUTTON_MAP[btnId].i18nKey)} · ${$t(form.i18nKey)}`"
            @click="config[form.buttons][btnId] = !config[form.buttons][btnId]"
          >
            <span class="hc-check"><Check :size="12" /></span>
          </button>
        </div>
      </div>
      <p class="play-ui-note hc-table-note">{{ $t('play.hud_fixed_buttons_hint') }}</p>
    </section>

    <section class="play-ui-card">
      <div class="play-ui-card-head">
        <span class="play-ui-card-title">{{ $t('play.hud_details_section') }}</span>
      </div>
      <div class="play-ui-rows">
        <PlaySwitchRow
          v-for="item in DETAIL_TOGGLES"
          :key="item.key"
          :label="$t(item.i18nKey)"
          :hint="$t(item.hintKey)"
          :disabled="item.key === 'showBitrateTarget' && !(config.stats.bitrate || config.compactStats.bitrate)"
          v-model="config[item.key]"
        />
      </div>
    </section>

    <!-- Card 3: Behavior -->
    <section class="play-ui-card">
      <div class="play-ui-card-head">
        <span class="play-ui-card-title">{{ $t('play.hud_state_and_pos') }}</span>
      </div>
      <div class="hc-fields">
        <PlayChoice
          v-if="streaming"
          :label="$t('play.hud_current_state')"
          :options="stateOptions"
          :model-value="hudState"
          @update:model-value="emit('set-hud-state', $event)"
        />
        <PlayChoice
          :label="$t('play.hud_auto_hide')"
          :hint="$t('play.hud_auto_hide_hint')"
          :options="autoHideOptions"
          :model-value="config.autoHideSec || 0"
          @update:model-value="config.autoHideSec = $event"
        />
        <PlayChoice
          :label="$t('play.hud_edge_mode')"
          :options="edgeOptions"
          :model-value="edgeMode"
          @update:model-value="setHudEdgeMode(config, $event)"
        />
      </div>
      <div class="play-ui-rows play-ui-rows-after">
        <PlaySwitchRow
          :label="$t('play.hud_lock_position')"
          :hint="$t('play.hud_lock_position_hint')"
          v-model="config.lockPosition"
        />
        <PlayRow v-if="streaming && hasCustomPos" :label="$t('play.hud_reset_position')" :hint="$t('play.hud_reset_position_hint')">
          <button type="button" class="play-ui-btn" @click="emit('reset-position')">
            {{ $t('play.hud_reset_position_btn') }}
          </button>
        </PlayRow>
      </div>
    </section>

    <!-- Card 4: Appearance, collapsed because it is rarely touched -->
    <PlayCollapseCard :title="$t('play.hud_appearance_all')">
      <template #summary>
        <span class="hc-accent-dot" :style="{ background: activeAccentHex }"></span>
      </template>
      <div class="play-ui-rows">
        <PlaySliderRow
          :label="$t('play.hud_size')"
          :value="`${Math.round(config.scale * 100)}%`"
          :min="HUD_SCALE_MIN"
          :max="HUD_SCALE_MAX"
          :step="HUD_SCALE_STEP"
          v-model="config.scale"
        />
        <PlaySliderRow
          :label="$t('play.hud_opacity')"
          :value="`${Math.round(config.opacity * 100)}%`"
          :min="HUD_OPACITY_MIN"
          :max="HUD_OPACITY_MAX"
          :step="HUD_OPACITY_STEP"
          v-model="config.opacity"
        />
        <PlaySwitchRow :label="$t('play.hud_hover_opaque')" v-model="config.hoverOpaque" />
      </div>

      <div class="play-ui-field">
        <span class="play-ui-label">{{ $t('play.hud_accent') }}</span>
        <div class="hc-swatches">
          <button
            v-for="theme in PLAY_ACCENT_THEMES"
            :key="theme.id"
            type="button"
            class="hc-swatch"
            :class="{ active: config.accentTheme === theme.id }"
            :style="{ '--swatch-color': theme.hex }"
            :title="$t(theme.i18nKey)"
            :aria-label="$t(theme.i18nKey)"
            :aria-pressed="config.accentTheme === theme.id"
            @click="config.accentTheme = theme.id"
          >
            <Check v-if="config.accentTheme === theme.id" :size="14" />
          </button>
          <label
            class="hc-swatch hc-swatch-custom"
            :class="{ active: config.accentTheme === 'custom' }"
            :style="{ '--swatch-color': config.customAccent }"
            :title="$t('play.theme_accent_custom')"
          >
            <input
              type="color"
              class="hc-color-input"
              :aria-label="$t('play.theme_accent_custom')"
              :value="config.customAccent"
              @input="onCustomAccentInput"
            />
            <Plus :size="14" />
          </label>
        </div>
        <p class="play-ui-note">{{ $t('play.hud_global_appearance_hint') }}</p>
      </div>

      <PlaySliderRow
        :label="$t('play.panel_blur')"
        :value="effectivePanelBlur === 0 ? $t('play.off') : `${effectivePanelBlur}px`"
        :hint="$t(effectivePanelBlur > 0 ? 'play.hud_blur_perf_warn' : 'play.hud_blur_perf_hint')"
        :warn="effectivePanelBlur > 0"
        :min="PANEL_BLUR_MIN"
        :max="PANEL_BLUR_MAX"
        :step="PANEL_BLUR_STEP"
        :model-value="effectivePanelBlur"
        @update:model-value="setHudPanelBlur(config, $event)"
      />
    </PlayCollapseCard>

    <section class="play-ui-card">
      <div class="play-ui-rows">
        <PlayDangerRow
          :label="$t('play.hud_reset_all_label')"
          :hint="$t('play.hud_reset_all_hint')"
          :action="$t('play.hud_reset_all_btn')"
          @confirm="emit('reset-defaults')"
        />
      </div>
    </section>
  </div>
</template>

<script setup>
import { computed, nextTick, onBeforeUnmount, ref } from 'vue';
import { useI18n } from 'vue-i18n';
import {
  ArrowDown,
  ArrowUp,
  Check,
  GripVertical,
  Lock,
  Pencil,
  Plus,
  Save,
  Trash2,
} from 'lucide-vue-next';
import {
  HUD_AUTO_HIDE_OPTIONS,
  HUD_BUTTON_ITEMS,
  HUD_EDGE_MODE_OPTIONS,
  HUD_OPACITY_MAX,
  HUD_OPACITY_MIN,
  HUD_OPACITY_STEP,
  HUD_SCALE_MAX,
  HUD_SCALE_MIN,
  HUD_SCALE_STEP,
  HUD_STAT_ITEMS,
  PANEL_BLUR_MAX,
  PANEL_BLUR_MIN,
  PANEL_BLUR_STEP,
  PLAY_ACCENT_THEMES,
  applyHudPreset,
  createDefaultHudPresets,
  findActiveHudPresetId,
  getEffectivePanelBlur,
  getHudEdgeMode,
  moveHudButtonToIndex,
  resolveAccentHex,
  setHudEdgeMode,
  setHudPanelBlur,
} from './hud_config.js';
import { HUD_ACTION_ICONS } from './hud_action_icons.js';
import PlayChoice from './PlayChoice.vue';
import PlayCollapseCard from './PlayCollapseCard.vue';
import PlayDangerRow from './PlayDangerRow.vue';
import PlayHudPreview from './PlayHudPreview.vue';
import PlayRow from './PlayRow.vue';
import PlaySliderRow from './PlaySliderRow.vue';
import PlaySwitchRow from './PlaySwitchRow.vue';
import { useEscapeKey } from './use_escape_stack.js';

const { t } = useI18n();

const props = defineProps({
  config: { type: Object, required: true },
  presets: {
    type: /** @type {import('vue').PropType<Array<Record<string, any>>>} */ (Array),
    default: () => createDefaultHudPresets(),
  },
  streaming: { type: Boolean, default: false },
  hudState: { type: String, default: 'expanded' },
  hasCustomPos: { type: Boolean, default: false },
  isMacHost: { type: Boolean, default: true },
  showPreview: { type: Boolean, default: false },
});

const emit = defineEmits([
  'set-hud-state',
  'reset-position',
  'reset-defaults',
  'save-preset',
  'update-preset',
  'delete-preset',
  'restore-presets',
]);

const savingPreset = ref(false);
const presetNameDraft = ref('');
const presetNameInputRef = ref(null);
const managingPresets = ref(false);
const renamingPresetId = ref('');
const renamePresetDraft = ref('');
const renamePresetInputRef = ref(null);
const deletingPresetId = ref('');

function presetLabel(preset) {
  if (!preset) return '';
  if (preset.name) return preset.name;
  if (preset.i18nKey) return t(preset.i18nKey);
  return preset.id || '';
}

function startSavePreset() {
  cancelRenamePreset();
  deletingPresetId.value = '';
  savingPreset.value = true;
  presetNameDraft.value = '';
  nextTick(() => {
    presetNameInputRef.value?.focus();
  });
}

function cancelSavePreset() {
  savingPreset.value = false;
  presetNameDraft.value = '';
}

function confirmSavePreset() {
  const name = presetNameDraft.value.trim();
  if (!name) return;
  emit('save-preset', name);
  cancelSavePreset();
}

function toggleManagePresets() {
  managingPresets.value = !managingPresets.value;
  cancelRenamePreset();
  deletingPresetId.value = '';
}

function confirmDeletePreset(id) {
  deletingPresetId.value = '';
  emit('delete-preset', id);
}

function startRenamePreset(preset) {
  deletingPresetId.value = '';
  renamingPresetId.value = preset.id;
  renamePresetDraft.value = presetLabel(preset);
  nextTick(() => {
    const el = Array.isArray(renamePresetInputRef.value) ? renamePresetInputRef.value[0] : renamePresetInputRef.value;
    el?.focus();
    el?.select?.();
  });
}

function cancelRenamePreset() {
  renamingPresetId.value = '';
  renamePresetDraft.value = '';
}

// Escape leaves the step in progress before it closes the panel around it
useEscapeKey(() => savingPreset.value, cancelSavePreset);
useEscapeKey(() => renamingPresetId.value, cancelRenamePreset);
useEscapeKey(
  () => deletingPresetId.value,
  () => {
    deletingPresetId.value = '';
  }
);

function confirmRenamePreset(id) {
  const name = renamePresetDraft.value.trim();
  if (!name) return;
  emit('update-preset', { id, name });
  cancelRenamePreset();
}

const btnListRef = ref(null);
const draggingBtnId = ref(null);
let btnDragPointerId = null;
let btnDragMetrics = null;

const FORMS = [
  { id: 'expanded', i18nKey: 'play.hud_state_expanded', stats: 'stats', buttons: 'visibleButtons' },
  { id: 'compact', i18nKey: 'play.hud_state_compact', stats: 'compactStats', buttons: 'compactButtons' },
];
const STAT_IDS = HUD_STAT_ITEMS.map((item) => item.id);
const BUTTON_IDS = HUD_BUTTON_ITEMS.map((item) => item.id);
const DETAIL_TOGGLES = [
  { key: 'showStatusDot', i18nKey: 'play.hud_show_status_dot', hintKey: 'play.hud_show_status_dot_hint' },
  { key: 'showStatusLabel', i18nKey: 'play.hud_show_status_label', hintKey: 'play.hud_show_status_label_hint' },
  { key: 'showBitrateTarget', i18nKey: 'play.hud_show_bitrate_target', hintKey: 'play.hud_show_bitrate_target_hint' },
  { key: 'showGrip', i18nKey: 'play.hud_show_grip', hintKey: 'play.hud_show_grip_hint' },
];
const EDGE_MODE_HINTS = {
  off: 'play.hud_edge_mode_off_hint',
  icon: 'play.hud_edge_mode_icon_hint',
  autohide: 'play.hud_edge_auto_hide_hint',
};

const stateOptions = computed(() => [
  { value: 'expanded', label: t('play.hud_state_expanded') },
  { value: 'compact', label: t('play.hud_state_compact') },
  { value: 'icon', label: t('play.hud_icon') },
]);
const autoHideOptions = computed(() =>
  HUD_AUTO_HIDE_OPTIONS.map((sec) => ({ value: sec, label: sec === 0 ? t('play.off') : t('play.seconds', { n: sec }) }))
);
const edgeOptions = computed(() =>
  HUD_EDGE_MODE_OPTIONS.map((mode) => ({
    value: mode.id,
    label: t(mode.i18nKey),
    hint: t(EDGE_MODE_HINTS[mode.id]),
  }))
);

const BUTTON_MAP = Object.fromEntries(HUD_BUTTON_ITEMS.map((item) => [item.id, item]));

const activeAccentHex = computed(() => resolveAccentHex(props.config));
const edgeMode = computed(() => getHudEdgeMode(props.config));
const effectivePanelBlur = computed(() => getEffectivePanelBlur(props.config));
const activePresetId = computed(() => findActiveHudPresetId(props.config, props.presets));

/** Disconnect is pinned to the end of the toolbar, so it is listed last and cannot be moved. */
const buttonRows = computed(() => [
  ...props.config.buttonOrder.filter((id) => id !== 'disconnect'),
  'disconnect',
]);

/** @returns {'true' | 'false' | 'mixed'} */
function columnState(mapKey, ids) {
  const on = ids.filter((id) => props.config[mapKey][id]).length;
  return on === 0 ? 'false' : on === ids.length ? 'true' : 'mixed';
}

function toggleColumn(mapKey, ids) {
  const next = columnState(mapKey, ids) !== 'true';
  for (const id of ids) props.config[mapKey][id] = next;
}

function moveRow(btnId, targetRow) {
  const neighbour = buttonRows.value[targetRow];
  if (!neighbour || neighbour === 'disconnect') return;
  moveHudButtonToIndex(props.config, btnId, props.config.buttonOrder.indexOf(neighbour));
}

function onCustomAccentInput(e) {
  const val = String(e.target?.value || '').trim();
  if (/^#[0-9a-fA-F]{6}$/.test(val)) {
    props.config.customAccent = val.toLowerCase();
    props.config.accentTheme = 'custom';
  }
}

/* ---------- Pointer Drag-to-Reorder ---------- */

function detachBtnDragListeners() {
  window.removeEventListener('pointermove', onBtnDragMove);
  window.removeEventListener('pointerup', onBtnDragEnd);
  window.removeEventListener('pointercancel', onBtnDragEnd);
}

function onBtnDragStart(e, btnId) {
  if (e.pointerType === 'mouse' && e.button !== 0) return;
  draggingBtnId.value = btnId;
  btnDragPointerId = e.pointerId;
  btnDragMetrics = captureBtnDragMetrics();
  window.addEventListener('pointermove', onBtnDragMove);
  window.addEventListener('pointerup', onBtnDragEnd);
  window.addEventListener('pointercancel', onBtnDragEnd);
}

function captureBtnDragMetrics() {
  if (!btnListRef.value) return null;
  const rows = btnListRef.value.querySelectorAll('[data-btn-id]');
  const count = rows.length;
  if (count <= 1) return null;
  const firstRect = rows[0].getBoundingClientRect();
  const secondRect = rows[1].getBoundingClientRect();
  const rowStep = Math.max(1, secondRect.top - firstRect.top || firstRect.height);
  const scrollContainer = btnListRef.value.closest('.play-shell-drawer-body');
  const scrollRect = scrollContainer ? scrollContainer.getBoundingClientRect() : null;
  return {
    count,
    firstTop: firstRect.top,
    startScrollTop: scrollContainer ? scrollContainer.scrollTop : 0,
    rowStep,
    scrollContainer,
    scrollTopEdge: scrollRect ? scrollRect.top + 36 : 0,
    scrollBottomEdge: scrollRect ? scrollRect.bottom - 36 : 0,
  };
}

function onBtnDragMove(e) {
  if (!draggingBtnId.value || e.pointerId !== btnDragPointerId || !btnDragMetrics) return;
  const m = btnDragMetrics;
  const scrollDelta = m.scrollContainer ? m.scrollContainer.scrollTop - m.startScrollTop : 0;
  const offsetY = e.clientY - (m.firstTop - scrollDelta);
  const targetIdx = Math.max(0, Math.min(m.count - 1, Math.floor(offsetY / m.rowStep)));
  moveRow(draggingBtnId.value, targetIdx);

  if (m.scrollContainer) {
    if (e.clientY < m.scrollTopEdge) {
      m.scrollContainer.scrollTop -= 8;
    } else if (e.clientY > m.scrollBottomEdge) {
      m.scrollContainer.scrollTop += 8;
    }
  }
}

function onBtnDragEnd(e) {
  if (btnDragPointerId !== null && e.pointerId !== btnDragPointerId) return;
  draggingBtnId.value = null;
  btnDragPointerId = null;
  btnDragMetrics = null;
  detachBtnDragListeners();
}

onBeforeUnmount(() => {
  detachBtnDragListeners();
  draggingBtnId.value = null;
  btnDragPointerId = null;
  btnDragMetrics = null;
});
</script>

<style scoped>
.hc-fields {
  display: flex;
  flex-direction: column;
  gap: var(--play-space-5);
}

.hc-table-note {
  margin-top: var(--play-space-3);
}

.hc-preset-list {
  display: flex;
  flex-direction: column;
}

.hc-preset-row {
  display: flex;
  align-items: center;
  gap: var(--play-space-1);
  min-height: var(--play-row-h);
}

.hc-preset-row.danger {
  margin: 0 calc(var(--play-space-3) * -1);
  padding: 0 var(--play-space-3);
  border-radius: var(--play-radius-control);
  background: var(--play-danger-soft);
}

.hc-preset-row > .play-ui-btn {
  margin-left: var(--play-space-1);
}

.hc-preset-save,
.hc-preset-actions {
  margin-top: var(--play-space-3);
}

.hc-preset-input,
.hc-preset-name {
  flex: 1;
  min-width: 0;
}

.hc-preset-name {
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.hc-preset-delete {
  color: var(--play-danger-text);
}

.hc-accent-dot {
  width: 12px;
  height: 12px;
  border-radius: var(--play-radius-pill);
}

.hc-swatches {
  display: flex;
  align-items: center;
  flex-wrap: wrap;
  gap: var(--play-space-3);
}

.hc-swatch {
  position: relative;
  display: inline-flex;
  align-items: center;
  justify-content: center;
  width: 28px;
  height: 28px;
  padding: 0;
  border-radius: var(--play-radius-pill);
  border: 2px solid var(--play-border-strong);
  background: var(--swatch-color);
  color: var(--play-accent-fg);
  cursor: pointer;
  transition: transform 140ms ease, box-shadow 140ms ease, border-color 140ms ease;
}

@media (hover: hover) {
  .hc-swatch:hover {
    transform: scale(1.1);
  }
}

.hc-swatch.active {
  border-color: var(--play-text);
  box-shadow: 0 0 0 2px var(--play-accent-glow);
  transform: scale(1.06);
}

.hc-swatch-custom {
  overflow: hidden;
  background: conic-gradient(from 0deg, #f43f5e, #f59e0b, #10b981, #06b6d4, #7c5cff, #f43f5e);
  color: var(--play-accent-fg);
}

.hc-swatch-custom.active {
  background: var(--swatch-color);
  color: var(--play-accent-fg);
}

.hc-color-input {
  position: absolute;
  inset: 0;
  width: 100%;
  height: 100%;
  opacity: 0;
  cursor: pointer;
}

.hc-table-card {
  padding-top: 0;
}

.hc-table-head {
  border-radius: var(--play-radius-card) var(--play-radius-card) 0 0;
  position: sticky;
  /* Sticky boxes stop at the scroller's padding edge; cancel it so no row shows above the header */
  top: calc(-1 * var(--play-drawer-pad-top, 0px));
  z-index: 1;
  display: flex;
  align-items: center;
  min-height: 40px;
  margin: 0 calc(var(--play-space-5) * -1);
  padding: 0 var(--play-space-5);
  border-bottom: 1px solid var(--play-border-subtle);
  background: rgb(30, 30, 35);
}

.hc-table-head .play-ui-card-title {
  flex: 1;
}

.hc-table-head-next {
  border-radius: 0;
  margin-top: var(--play-space-5);
}

.hc-col-head {
  width: 60px;
  min-height: 26px;
  border: none;
  border-radius: var(--play-radius-sm);
  background: transparent;
  color: var(--play-text-muted);
  font-size: var(--play-font-note);
  text-align: center;
  cursor: pointer;
}

@media (hover: hover) {
  .hc-col-head:hover {
    background: var(--play-surface-control);
    color: var(--play-text);
  }
}

.hc-row {
  display: flex;
  align-items: center;
  min-height: 32px;
  border-radius: var(--play-radius-sm);
}

@media (hover: hover) {
  .hc-row:hover {
    background: var(--play-surface-subtle);
  }
}

.hc-row.dragging {
  background: var(--play-surface-control-hover);
  box-shadow: var(--play-shadow-panel);
}

.hc-drag-handle {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  align-self: stretch;
  width: 22px;
  flex-shrink: 0;
  color: var(--play-text-muted);
  cursor: grab;
  touch-action: none;
}

.hc-drag-handle:active {
  cursor: grabbing;
  color: var(--play-text);
}

.hc-drag-handle-fixed,
.hc-drag-handle-fixed:active {
  cursor: default;
  color: var(--play-text-muted);
}

.hc-row-icon {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  width: 24px;
  flex-shrink: 0;
  color: var(--play-text-secondary);
  font-size: var(--play-font-note);
  font-weight: 600;
}

.hc-row-name {
  flex: 1;
  min-width: 0;
  padding-left: 4px;
  overflow: hidden;
  color: var(--play-text);
  font-size: var(--play-font-body);
  text-overflow: ellipsis;
  white-space: nowrap;
}

.hc-row-order {
  display: inline-flex;
  gap: 2px;
  margin-right: 4px;
}

/* Reordering is occasional: keep the arrows out of sight until the row is in use. */
@media (hover: hover) {
  .hc-row-order {
    opacity: 0;
    transition: opacity 120ms ease;
  }

  .hc-row:hover .hc-row-order,
  .hc-row:focus-within .hc-row-order {
    opacity: 1;
  }
}

.hc-cell {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  align-self: stretch;
  width: 60px;
  flex-shrink: 0;
  border: none;
  background: transparent;
  cursor: pointer;
}

.hc-check {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  width: 18px;
  height: 18px;
  border: 1.5px solid rgba(255, 255, 255, 0.32);
  border-radius: 5px;
  color: transparent;
  transition: background-color 120ms ease, border-color 120ms ease;
}

.hc-cell[aria-checked='true'] .hc-check {
  border-color: var(--play-accent);
  background: var(--play-accent);
  color: var(--play-accent-fg);
}

@media (hover: hover) {
  .hc-cell:hover .hc-check {
    border-color: var(--play-text-secondary);
  }
}

.hc-order-btn {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  width: 24px;
  height: 24px;
  border-radius: var(--play-radius-sm);
  border: 1px solid var(--play-border);
  background: var(--play-surface-control);
  color: var(--play-text-secondary);
  cursor: pointer;
}

@media (hover: hover) {
  .hc-order-btn:hover:not(:disabled) {
    background: var(--play-surface-control-hover);
    color: var(--play-text);
  }
}

.hc-order-btn:disabled {
  opacity: 0.28;
  cursor: default;
}

@media (pointer: coarse) {
  .hc-swatch {
    width: 40px;
    height: 40px;
  }

  .hc-row {
    min-height: 44px;
  }

  .hc-drag-handle {
    width: 32px;
  }

  .hc-order-btn {
    width: 34px;
    height: 34px;
  }
}

</style>
