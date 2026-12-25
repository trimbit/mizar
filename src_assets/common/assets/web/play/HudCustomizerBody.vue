<template>
  <div class="play-ui-stack">
    <PlayHudPreview v-if="showPreview && !streaming" :config="config" />

    <!-- Card 1: Quick Presets -->
    <section class="play-ui-card">
      <div class="play-ui-card-head">
        <span class="play-ui-card-title">{{ $t('play.hud_presets') }}</span>
        <div class="hc-head-links">
          <button type="button" class="play-ui-link-btn" @click="startSavePreset">
            <Plus :size="11" class="hc-icon-lead" />{{ $t('play.preset_save_current') }}
          </button>
          <button type="button" class="play-ui-link-btn" @click="toggleManagePresets">
            <Check v-if="managingPresets" :size="11" class="hc-icon-lead" />
            <Pencil v-else :size="11" class="hc-icon-lead" />{{
              managingPresets ? $t('play.preset_done') : $t('play.preset_manage')
            }}
          </button>
          <button v-if="showResetButton" type="button" class="play-ui-link-btn" @click="emit('reset-defaults')">
            <RotateCcw :size="11" class="hc-icon-lead" />{{ $t('play.reset_defaults') }}
          </button>
        </div>
      </div>

      <div v-if="savingPreset" class="hc-preset-inline-form">
        <input
          ref="presetNameInputRef"
          type="text"
          class="play-ui-input hc-preset-input"
          maxlength="32"
          :placeholder="$t('play.preset_save_prompt')"
          v-model="presetNameDraft"
          @keydown.enter.prevent="confirmSavePreset"
          @keydown.esc.prevent="cancelSavePreset"
        />
        <button
          type="button"
          class="play-ui-chip play-ui-chip-compact play-ui-chip-primary"
          :disabled="!presetNameDraft.trim()"
          @click="confirmSavePreset"
        >
          <Check :size="12" />
        </button>
        <button type="button" class="play-ui-chip play-ui-chip-compact" @click="cancelSavePreset">
          <X :size="12" />
        </button>
      </div>

      <template v-if="!managingPresets">
        <div v-if="presets.length" class="hc-preset-grid">
          <button
            v-for="preset in presets"
            :key="preset.id"
            type="button"
            class="play-ui-chip hc-chip-grid"
            :class="{ active: activePresetId === preset.id }"
            :title="presetLabel(preset)"
            @click="applyHudPreset(config, preset)"
          >
            {{ presetLabel(preset) }}
          </button>
        </div>
        <div v-else class="hc-preset-empty">
          <span>{{ $t('play.preset_empty') }}</span>
          <button type="button" class="play-ui-link-btn" @click="emit('restore-presets')">
            <RotateCcw :size="11" class="hc-icon-lead" />{{ $t('play.preset_restore_defaults') }}
          </button>
        </div>
      </template>

      <div v-else class="hc-preset-manage-wrap">
        <div v-if="presets.length === 0" class="hc-preset-empty">
          <span>{{ $t('play.preset_empty') }}</span>
        </div>
        <div v-else class="hc-preset-manage-list">
          <div
            v-for="preset in presets"
            :key="preset.id"
            class="hc-preset-manage-row"
            :class="{ active: activePresetId === preset.id }"
          >
            <template v-if="renamingPresetId === preset.id">
              <input
                ref="renamePresetInputRef"
                type="text"
                class="play-ui-input hc-preset-input"
                maxlength="32"
                v-model="renamePresetDraft"
                @keydown.enter.prevent="confirmRenamePreset(preset.id)"
                @keydown.esc.prevent="cancelRenamePreset"
              />
              <div class="hc-preset-row-actions">
                <button
                  type="button"
                  class="hc-order-btn"
                  :disabled="!renamePresetDraft.trim()"
                  :title="$t('play.custom_apply_btn')"
                  @click="confirmRenamePreset(preset.id)"
                >
                  <Check :size="12" />
                </button>
                <button type="button" class="hc-order-btn" :title="$t('play.cancel')" @click="cancelRenamePreset">
                  <X :size="12" />
                </button>
              </div>
            </template>
            <template v-else>
              <button type="button" class="hc-preset-row-name" @click="applyHudPreset(config, preset)">
                {{ presetLabel(preset) }}
              </button>
              <div class="hc-preset-row-actions">
                <button
                  type="button"
                  class="hc-order-btn"
                  :title="$t('play.preset_rename')"
                  :aria-label="$t('play.preset_rename')"
                  @click="startRenamePreset(preset)"
                >
                  <Pencil :size="12" />
                </button>
                <button
                  type="button"
                  class="hc-order-btn"
                  :title="$t('play.preset_update_current')"
                  :aria-label="$t('play.preset_update_current')"
                  @click="emit('update-preset', { id: preset.id, fromCurrent: true })"
                >
                  <RefreshCw :size="12" />
                </button>
                <button
                  type="button"
                  class="hc-order-btn hc-order-btn-danger"
                  :title="$t('play.preset_delete')"
                  :aria-label="$t('play.preset_delete')"
                  @click="emit('delete-preset', preset.id)"
                >
                  <Trash2 :size="12" />
                </button>
              </div>
            </template>
          </div>
        </div>
        <div class="hc-preset-manage-foot">
          <button type="button" class="play-ui-link-btn" @click="emit('restore-presets')">
            <RotateCcw :size="11" class="hc-icon-lead" />{{ $t('play.preset_restore_defaults') }}
          </button>
          <button type="button" class="play-ui-chip play-ui-chip-compact play-ui-chip-primary" @click="toggleManagePresets">
            {{ $t('play.preset_done') }}
          </button>
        </div>
      </div>
    </section>

    <!-- Card 2: Content. One list, one checkbox per toolbar form -->
    <section class="play-ui-card">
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
      <p class="hc-hint">{{ $t('play.hud_fixed_buttons_hint') }}</p>

      <div class="play-ui-chips hc-section">
        <button
          v-for="item in DETAIL_TOGGLES"
          :key="item.key"
          type="button"
          class="play-ui-chip play-ui-chip-compact"
          :class="{ active: config[item.key] }"
          :aria-pressed="Boolean(config[item.key])"
          :disabled="item.key === 'showBitrateTarget' && !(config.stats.bitrate || config.compactStats.bitrate)"
          @click="config[item.key] = !config[item.key]"
        >
          {{ $t(item.i18nKey) }}
        </button>
      </div>
    </section>

    <!-- Card 3: Behavior -->
    <section class="play-ui-card">
      <div class="play-ui-card-head">
        <span class="play-ui-card-title">{{ $t('play.hud_state_and_pos') }}</span>
        <button
          v-if="streaming && hasCustomPos"
          type="button"
          class="play-ui-link-btn"
          @click="emit('reset-position')"
        >
          {{ $t('play.hud_reset_position') }}
        </button>
      </div>

      <div class="play-ui-row-list">
        <div v-if="streaming" class="play-ui-setting-row">
          <span class="play-ui-setting-label">{{ $t('play.hud_current_state') }}</span>
          <div class="play-ui-mini-group" role="radiogroup" :aria-label="$t('play.hud_current_state')">
            <button
              v-for="state in HUD_STATES"
              :key="state.id"
              type="button"
              role="radio"
              :aria-checked="hudState === state.id"
              class="play-ui-mini-chip"
              :class="{ active: hudState === state.id }"
              @click="emit('set-hud-state', state.id)"
            >
              {{ $t(state.i18nKey) }}
            </button>
          </div>
        </div>

        <div class="play-ui-setting-row hc-row-wrap">
          <span class="play-ui-setting-label">{{ $t('play.hud_auto_hide') }}</span>
          <div class="play-ui-mini-group">
            <button
              v-for="sec in HUD_AUTO_HIDE_OPTIONS"
              :key="sec"
              type="button"
              class="play-ui-mini-chip"
              :class="{ active: (config.autoHideSec || 0) === sec }"
              @click="config.autoHideSec = sec"
            >
              {{ sec === 0 ? $t('play.off') : `${sec}s` }}
            </button>
          </div>
          <p class="hc-hint">{{ $t('play.hud_auto_hide_hint') }}</p>
        </div>

        <div class="play-ui-setting-row hc-row-wrap">
          <span class="play-ui-setting-label">{{ $t('play.hud_edge_mode') }}</span>
          <div class="play-ui-mini-group" role="radiogroup" :aria-label="$t('play.hud_edge_mode')">
            <button
              v-for="mode in HUD_EDGE_MODE_OPTIONS"
              :key="mode.id"
              type="button"
              role="radio"
              :aria-checked="edgeMode === mode.id"
              class="play-ui-mini-chip"
              :class="{ active: edgeMode === mode.id }"
              @click="setHudEdgeMode(config, mode.id)"
            >
              {{ $t(mode.i18nKey) }}
            </button>
          </div>
          <p class="hc-hint">{{ $t(EDGE_MODE_HINTS[edgeMode]) }}</p>
        </div>

        <div class="play-ui-setting-row">
          <span class="play-ui-setting-label">{{ $t('play.hud_lock_position') }}</span>
          <button
            type="button"
            role="switch"
            :aria-checked="Boolean(config.lockPosition)"
            class="play-ui-switch"
            :class="{ active: Boolean(config.lockPosition) }"
            @click="config.lockPosition = !config.lockPosition"
          >
            <span class="play-ui-switch-thumb"></span>
          </button>
        </div>
      </div>
    </section>

    <!-- Card 4: Appearance, collapsed because it is rarely touched -->
    <section class="play-ui-card">
      <button
        type="button"
        class="hc-collapse-head"
        :aria-expanded="appearanceOpen"
        @click="appearanceOpen = !appearanceOpen"
      >
        <span class="play-ui-card-title">{{ $t('play.hud_appearance_all') }}</span>
        <span class="hc-collapse-meta">
          <span class="hc-accent-dot" :style="{ background: activeAccentHex }"></span>
          <ChevronDown :size="14" class="hc-collapse-icon" :class="{ open: appearanceOpen }" />
        </span>
      </button>

      <div v-if="appearanceOpen" class="hc-collapse-body">
        <span class="play-ui-sub-label">{{ $t('play.hud_appearance') }}</span>
        <div class="play-ui-row-list">
          <label class="play-ui-setting-row hc-slider-row">
            <span class="play-ui-setting-label">{{ $t('play.hud_size') }}</span>
            <PlayRange
              :min="HUD_SCALE_MIN"
              :max="HUD_SCALE_MAX"
              :step="HUD_SCALE_STEP"
              v-model="config.scale"
            />
            <strong class="play-ui-value-pill">{{ Math.round(config.scale * 100) }}%</strong>
          </label>

          <label class="play-ui-setting-row hc-slider-row">
            <span class="play-ui-setting-label">{{ $t('play.hud_opacity') }}</span>
            <PlayRange
              :min="HUD_OPACITY_MIN"
              :max="HUD_OPACITY_MAX"
              :step="HUD_OPACITY_STEP"
              v-model="config.opacity"
            />
            <strong class="play-ui-value-pill">{{ Math.round(config.opacity * 100) }}%</strong>
          </label>

          <div class="play-ui-setting-row">
            <span class="play-ui-setting-label">{{ $t('play.hud_hover_opaque') }}</span>
            <button
              type="button"
              role="switch"
              :aria-checked="Boolean(config.hoverOpaque)"
              class="play-ui-switch"
              :class="{ active: Boolean(config.hoverOpaque) }"
              @click="config.hoverOpaque = !config.hoverOpaque"
            >
              <span class="play-ui-switch-thumb"></span>
            </button>
          </div>
        </div>

        <div class="play-ui-divider hc-divider"></div>
        <span class="play-ui-sub-label">{{ $t('play.hud_global_appearance') }}</span>
        <p class="hc-hint">{{ $t('play.hud_global_appearance_hint') }}</p>

        <div class="hc-swatches">
          <button
            v-for="theme in PLAY_ACCENT_THEMES"
            :key="theme.id"
            type="button"
            class="hc-swatch"
            :class="{ active: config.accentTheme === theme.id }"
            :style="{ '--swatch-color': theme.hex }"
            :title="$t(theme.i18nKey)"
            @click="config.accentTheme = theme.id"
          >
            <Check v-if="config.accentTheme === theme.id" :size="12" />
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
              :value="config.customAccent"
              @input="onCustomAccentInput"
            />
            <span class="hc-swatch-plus">+</span>
          </label>
        </div>

        <label class="play-ui-setting-row hc-slider-row">
          <span class="play-ui-setting-label">{{ $t('play.panel_blur') }}</span>
          <PlayRange
            :min="PANEL_BLUR_MIN"
            :max="PANEL_BLUR_MAX"
            :step="PANEL_BLUR_STEP"
            :model-value="effectivePanelBlur"
            @input="onPanelBlurInput"
          />
          <strong class="play-ui-value-pill" :class="{ 'play-ui-value-pill-warn': effectivePanelBlur > 0 }">
            {{ effectivePanelBlur === 0 ? $t('play.off') : `${effectivePanelBlur}px` }}
          </strong>
        </label>
        <div class="play-ui-notice" :class="{ 'play-ui-notice-warn': effectivePanelBlur > 0 }">
          <span class="play-ui-notice-dot" aria-hidden="true">{{ effectivePanelBlur > 0 ? '!' : 'i' }}</span>
          <span>{{ $t(effectivePanelBlur > 0 ? 'play.hud_blur_perf_warn' : 'play.hud_blur_perf_hint') }}</span>
        </div>
      </div>
    </section>
  </div>
</template>

<script setup>
import { computed, nextTick, onBeforeUnmount, ref, } from 'vue';
import { useI18n } from 'vue-i18n';
import {
  ArrowDown,
  ArrowUp,
  Check,
  ChevronDown,
  GripVertical,
  Lock,
  Pencil,
  Plus,
  RefreshCw,
  RotateCcw,
  Trash2,
  X,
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
import PlayHudPreview from './PlayHudPreview.vue';
import PlayRange from './PlayRange.vue';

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
  showResetButton: { type: Boolean, default: false },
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

function presetLabel(preset) {
  if (!preset) return '';
  if (preset.name) return preset.name;
  if (preset.i18nKey) return t(preset.i18nKey);
  return preset.id || '';
}

function startSavePreset() {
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
  if (!managingPresets.value) {
    cancelRenamePreset();
  }
}

function startRenamePreset(preset) {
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

function confirmRenamePreset(id) {
  const name = renamePresetDraft.value.trim();
  if (!name) return;
  emit('update-preset', { id, name });
  cancelRenamePreset();
}

/**
 * @param {Event} event
 */
function onPanelBlurInput(event) {
  const input = /** @type {HTMLInputElement | null} */ (event?.target);
  if (input) setHudPanelBlur(props.config, Number(input.value));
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
  { key: 'showStatusDot', i18nKey: 'play.hud_show_status_dot' },
  { key: 'showStatusLabel', i18nKey: 'play.hud_show_status_label' },
  { key: 'showBitrateTarget', i18nKey: 'play.hud_show_bitrate_target' },
  { key: 'showGrip', i18nKey: 'play.hud_show_grip' },
];
const HUD_STATES = [
  { id: 'expanded', i18nKey: 'play.hud_state_expanded' },
  { id: 'compact', i18nKey: 'play.hud_state_compact' },
  { id: 'icon', i18nKey: 'play.hud_icon' },
];
const EDGE_MODE_HINTS = {
  off: 'play.hud_edge_mode_off_hint',
  icon: 'play.hud_edge_mode_icon_hint',
  autohide: 'play.hud_edge_auto_hide_hint',
};

const appearanceOpen = ref(false);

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
.hc-section {
  margin-top: var(--play-space-4);
}

.hc-hint {
  margin: 0;
  font-size: var(--play-font-sm);
  line-height: 1.45;
  color: var(--play-text-muted);
}

.hc-row-wrap {
  flex-wrap: wrap;
}

.hc-row-wrap .hc-hint {
  flex-basis: 100%;
}

.hc-preset-grid {
  display: grid;
  grid-template-columns: repeat(3, minmax(0, 1fr));
  gap: var(--play-space-2);
}

.hc-chip-grid {
  width: 100%;
  padding-inline: var(--play-space-2);
  text-align: center;
  white-space: nowrap;
  overflow: hidden;
  text-overflow: ellipsis;
}

.hc-preset-inline-form {
  display: flex;
  align-items: center;
  gap: 5px;
  margin-bottom: var(--play-space-2);
}

.hc-preset-input {
  flex: 1 1 auto;
  min-width: 0;
  font-size: var(--play-font-sm);
}

.hc-preset-empty {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  font-size: var(--play-font-sm);
  color: var(--play-text-muted);
  padding: 4px 2px;
}

.hc-preset-manage-wrap {
  display: flex;
  flex-direction: column;
  gap: var(--play-space-2);
}

.hc-preset-manage-list {
  display: flex;
  flex-direction: column;
  gap: 5px;
}

.hc-preset-manage-row {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 6px;
  padding: 5px 8px;
  border-radius: var(--play-radius-sm);
  border: 1px solid var(--play-border);
  background: var(--play-surface-elevated);
}

.hc-preset-manage-row.active {
  border-color: var(--play-accent-border);
  background: var(--play-accent-soft);
}

.hc-preset-row-name {
  flex: 1 1 auto;
  min-width: 0;
  padding: 0;
  border: 0;
  background: none;
  color: var(--play-text);
  font-size: var(--play-font-md);
  font-weight: 560;
  text-align: left;
  white-space: nowrap;
  overflow: hidden;
  text-overflow: ellipsis;
  cursor: pointer;
}

.hc-preset-row-actions {
  display: inline-flex;
  align-items: center;
  gap: 4px;
  flex-shrink: 0;
}

.hc-order-btn-danger:hover:not(:disabled) {
  color: var(--play-danger, #ef4444);
  border-color: var(--play-danger-border, rgba(239, 68, 68, 0.45));
}

.hc-preset-manage-foot {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  padding-top: 2px;
}

.hc-slider-row .play-ui-setting-label {
  flex: 0 0 auto;
  min-width: 72px;
}

.hc-slider-row .play-range {
  flex: 1 1 auto;
  min-width: 0;
}

.hc-slider-row .play-ui-value-pill {
  flex: 0 0 auto;
  min-width: 46px;
  justify-content: center;
}

.hc-head-links {
  display: inline-flex;
  align-items: center;
  gap: var(--play-space-4);
}

.hc-collapse-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  width: 100%;
  border: none;
  background: transparent;
  color: inherit;
  text-align: left;
  cursor: pointer;
}

.hc-collapse-meta {
  display: inline-flex;
  align-items: center;
  gap: var(--play-space-2);
  color: var(--play-text-muted);
}

.hc-accent-dot {
  width: 12px;
  height: 12px;
  border-radius: var(--play-radius-pill);
}

.hc-collapse-icon {
  transition: transform 140ms ease;
}

.hc-collapse-icon.open {
  transform: rotate(180deg);
}

.hc-collapse-body {
  display: flex;
  flex-direction: column;
  gap: var(--play-space-3);
  margin-top: var(--play-space-3);
}

.hc-swatches {
  display: flex;
  align-items: center;
  flex-wrap: wrap;
  gap: var(--play-space-3);
  margin-top: 2px;
}

.hc-swatch {
  position: relative;
  display: inline-flex;
  align-items: center;
  justify-content: center;
  width: 21px;
  height: 21px;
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

.hc-swatch-plus {
  font-size: var(--play-font-base);
  font-weight: 700;
  line-height: 1;
  text-shadow: 0 1px 3px rgba(0, 0, 0, 0.65);
  pointer-events: none;
}

.hc-color-input {
  position: absolute;
  inset: 0;
  width: 100%;
  height: 100%;
  opacity: 0;
  cursor: pointer;
}

.hc-table-head {
  position: sticky;
  /* Sticky boxes stop at the scroller's padding edge; cancel it so no row shows above the header */
  top: calc(-1 * var(--play-drawer-pad-top, 0px));
  z-index: 1;
  display: flex;
  align-items: center;
  min-height: 34px;
  margin: 0 -11px;
  padding: 0 11px;
  border-bottom: 1px solid var(--play-border-subtle);
  background: rgb(30, 30, 35);
}

.hc-table-head .play-ui-card-title {
  flex: 1;
}

.hc-table-head-next {
  margin-top: var(--play-space-5);
}

.hc-col-head {
  width: 60px;
  min-height: 26px;
  border: none;
  border-radius: var(--play-radius-sm);
  background: transparent;
  color: var(--play-text-muted);
  font-size: var(--play-font-xs);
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
  font-size: var(--play-font-xs);
  font-weight: 700;
}

.hc-row-name {
  flex: 1;
  min-width: 0;
  padding-left: 4px;
  overflow: hidden;
  color: var(--play-text);
  font-size: var(--play-font-md);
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
  width: 17px;
  height: 17px;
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

.hc-divider {
  margin: var(--play-space-2) 0;
}

.hc-order-btn {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  width: 22px;
  height: 22px;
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
    width: 26px;
    height: 26px;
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

.hc-icon-lead {
  margin-right: var(--play-space-1);
}
</style>
