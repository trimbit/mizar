<template>
  <div class="play-ui-stack">
    <!-- Live preview strip when customizing before connecting -->
    <div v-if="showPreview && !streaming" class="hc-preview-stage">
      <div class="hc-preview-head">
        <span class="hc-preview-caption">{{ $t('play.hud_preview') }}</span>
        <span class="hc-preview-caption">
          {{ $t(editTarget === 'compact' ? 'play.hud_edit_target_compact' : 'play.hud_edit_target_expanded') }}
        </span>
      </div>
      <div class="hc-preview-body">
        <div
          class="hc-preview-pill"
          :class="{
            'hc-preview-pill-compact': editTarget === 'compact',
            'hc-preview-hover-opaque': config.hoverOpaque,
          }"
          :style="previewStyle"
        >
          <span v-if="config.showGrip" class="hc-preview-grip">
            <GripVertical :size="12" />
          </span>
          <span v-if="config.showStatusDot" class="hc-preview-dot"></span>
          <div v-if="hasVisibleStats" class="hc-preview-stats">
            <span v-if="activeStatsMap?.codec" class="hc-preview-codec">HEVC</span>
            <span v-if="activeStatsMap?.resolution">1920×1080</span>
            <span v-if="activeStatsMap?.fps"><strong>60</strong> FPS</span>
            <span v-if="activeStatsMap?.bitrate">
              <strong>14.2</strong><span v-if="config.showBitrateTarget" class="hc-preview-target">/20</span> Mbps
            </span>
            <span v-if="activeStatsMap?.rtt"><strong>{{ editTarget === 'compact' ? '8' : '8.4' }}</strong> ms</span>
            <span v-if="activeStatsMap?.decode">dec <strong>2.1</strong> ms</span>
            <span v-if="activeStatsMap?.loss">loss <strong>0.0</strong>%</span>
          </div>
          <template v-for="btnId in previewButtons" :key="btnId">
            <span
              class="hc-preview-btn"
              :class="{
                'hc-preview-btn-text': isTextButton(btnId),
                'hc-preview-btn-danger': btnId === 'disconnect',
              }"
            >
              <template v-if="btnId === 'scaleMode'">1:1</template>
              <component v-else :is="BUTTON_ICONS[btnId]" :size="13" />
            </span>
          </template>
          <span class="hc-preview-btn"><SlidersHorizontal :size="13" /></span>
          <template v-if="editTarget === 'compact'">
            <span class="hc-preview-btn"><ChevronsUp :size="13" /></span>
            <span class="hc-preview-btn"><ChevronDown :size="13" /></span>
          </template>
          <span v-else class="hc-preview-btn"><ChevronUp :size="13" /></span>
        </div>
      </div>
    </div>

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
          class="play-ui-chip play-ui-chip-compact active"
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
          <button type="button" class="play-ui-chip play-ui-chip-compact active" @click="toggleManagePresets">
            {{ $t('play.preset_done') }}
          </button>
        </div>
      </div>
    </section>

    <!-- Card 2: Content (the only place that switches the edited form) -->
    <section class="play-ui-card">
      <div class="play-ui-card-head">
        <span class="play-ui-card-title">{{ $t('play.hud_content_section') }}</span>
      </div>

      <div class="play-ui-segmented" role="tablist" :aria-label="$t('play.hud_edit_target')">
        <button
          v-for="target in EDIT_TARGETS"
          :key="target.id"
          type="button"
          role="tab"
          :aria-selected="editTarget === target.id"
          class="play-ui-segmented-btn"
          :class="{ active: editTarget === target.id }"
          @click="editTarget = target.id"
        >
          {{ $t(target.i18nKey) }}
        </button>
      </div>

      <div class="play-ui-subblock hc-section">
        <div class="play-ui-subhead">
          <span class="play-ui-sub-label">{{ $t('play.hud_info_items') }}</span>
          <div class="hc-head-links">
            <button type="button" class="play-ui-link-btn" @click="setAllStats(true)">
              {{ $t('play.hud_select_all') }}
            </button>
            <button type="button" class="play-ui-link-btn" @click="setAllStats(false)">
              {{ $t('play.hud_hide_all') }}
            </button>
          </div>
        </div>
        <div class="play-ui-chips">
          <button
            v-for="item in HUD_STAT_ITEMS"
            :key="item.id"
            type="button"
            class="play-ui-chip"
            :class="{ active: Boolean(activeStatsMap?.[item.id]) }"
            @click="toggleStat(item.id)"
          >
            {{ $t(item.i18nKey) }}
          </button>
        </div>
      </div>

      <div class="play-ui-subblock hc-section">
        <div class="play-ui-subhead">
          <span class="play-ui-sub-label">
            {{ $t('play.hud_button_items') }}
            <span class="play-ui-value-pill">{{ enabledButtonCount }}/{{ config.buttonOrder.length }}</span>
          </span>
          <div class="hc-head-links">
            <button type="button" class="play-ui-link-btn" @click="setAllButtons(true)">
              {{ $t('play.hud_select_all') }}
            </button>
            <button type="button" class="play-ui-link-btn" @click="setAllButtons(false)">
              {{ $t('play.hud_hide_all') }}
            </button>
          </div>
        </div>
        <div ref="btnListRef" class="hc-btn-list">
          <div
            v-for="(btnId, index) in config.buttonOrder"
            :key="btnId"
            :data-btn-id="btnId"
            class="hc-btn-item"
            :class="{
              enabled: Boolean(activeButtonsMap?.[btnId]),
              dragging: draggingBtnId === btnId,
            }"
          >
            <span
              class="hc-drag-handle"
              :title="$t('play.hud_drag_reorder_hint')"
              @pointerdown.stop.prevent="onBtnDragStart($event, btnId)"
            >
              <GripVertical :size="13" />
            </span>
            <button
              type="button"
              class="hc-btn-toggle"
              @click="toggleButton(btnId)"
            >
              <span class="hc-btn-check" :class="{ checked: Boolean(activeButtonsMap?.[btnId]) }">
                <Check v-if="activeButtonsMap?.[btnId]" :size="11" />
              </span>
              <span class="hc-btn-icon">
                <template v-if="btnId === 'scaleMode'">1:1</template>
                <component v-else :is="BUTTON_ICONS[btnId]" :size="13" />
              </span>
              <span class="hc-btn-name">{{ $t(BUTTON_MAP[btnId]?.i18nKey || btnId) }}</span>
              <span v-if="showHiddenTag" class="hc-btn-state">
                {{ activeButtonsMap?.[btnId] ? '' : $t('play.hud_hidden_tag') }}
              </span>
            </button>
            <div class="hc-btn-order">
              <button
                type="button"
                class="hc-order-btn"
                :disabled="index === 0"
                @click="moveHudButton(config, btnId, -1)"
                :title="$t('play.hud_move_up')"
              >
                <ArrowUp :size="12" />
              </button>
              <button
                type="button"
                class="hc-order-btn"
                :disabled="index === config.buttonOrder.length - 1"
                @click="moveHudButton(config, btnId, 1)"
                :title="$t('play.hud_move_down')"
              >
                <ArrowDown :size="12" />
              </button>
            </div>
          </div>
        </div>
      </div>

      <div class="play-ui-subblock hc-section">
        <div class="play-ui-subhead">
          <span class="play-ui-sub-label">{{ $t('play.hud_details_label') }}</span>
        </div>
        <div class="hc-detail-grid">
          <button
            type="button"
            class="play-ui-chip hc-chip-grid"
            :class="{ active: config.showGrip }"
            @click="config.showGrip = !config.showGrip"
          >
            {{ $t('play.hud_show_grip') }}
          </button>
          <button
            type="button"
            class="play-ui-chip hc-chip-grid"
            :class="{ active: config.showStatusDot }"
            @click="config.showStatusDot = !config.showStatusDot"
          >
            {{ $t('play.hud_show_status_dot') }}
          </button>
          <button
            type="button"
            class="play-ui-chip hc-chip-grid"
            :class="{ active: config.showBitrateTarget }"
            :disabled="!(config.stats?.bitrate || config.compactStats?.bitrate)"
            @click="config.showBitrateTarget = !config.showBitrateTarget"
          >
            {{ $t('play.hud_show_bitrate_target') }}
          </button>
        </div>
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

    <!-- Card 4: Toolbar appearance -->
    <section class="play-ui-card">
      <div class="play-ui-card-head">
        <span class="play-ui-card-title">{{ $t('play.hud_appearance') }}</span>
      </div>

      <div class="play-ui-row-list">
        <label class="play-ui-setting-row hc-slider-row">
          <span class="play-ui-setting-label">{{ $t('play.hud_size') }}</span>
          <input
            type="range"
            class="play-ui-range"
            :min="HUD_SCALE_MIN"
            :max="HUD_SCALE_MAX"
            :step="HUD_SCALE_STEP"
            v-model.number="config.scale"
          />
          <strong class="play-ui-value-pill">{{ Math.round(config.scale * 100) }}%</strong>
        </label>

        <label class="play-ui-setting-row hc-slider-row">
          <span class="play-ui-setting-label">{{ $t('play.hud_opacity') }}</span>
          <input
            type="range"
            class="play-ui-range"
            :min="HUD_OPACITY_MIN"
            :max="HUD_OPACITY_MAX"
            :step="HUD_OPACITY_STEP"
            v-model.number="config.opacity"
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
    </section>

    <!-- Card 5: Global appearance shared by every Web Play panel -->
    <section class="play-ui-card">
      <button
        type="button"
        class="hc-collapse-head"
        :aria-expanded="globalAppearanceOpen"
        @click="globalAppearanceOpen = !globalAppearanceOpen"
      >
        <span class="play-ui-card-title">{{ $t('play.hud_global_appearance') }}</span>
        <span class="hc-collapse-meta">
          <span class="hc-accent-dot" :style="{ background: activeAccentHex }"></span>
          <ChevronDown :size="14" class="hc-collapse-icon" :class="{ open: globalAppearanceOpen }" />
        </span>
      </button>

      <div v-if="globalAppearanceOpen" class="hc-collapse-body">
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
          <input
            type="range"
            class="play-ui-range"
            :min="PANEL_BLUR_MIN"
            :max="PANEL_BLUR_MAX"
            :step="PANEL_BLUR_STEP"
            :value="effectivePanelBlur"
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
import { computed, nextTick, onBeforeUnmount, ref, watch } from 'vue';
import { useI18n } from 'vue-i18n';
import {
  Activity,
  ArrowDown,
  ArrowUp,
  Check,
  ChevronDown,
  ChevronUp,
  ChevronsUp,
  ClipboardCopy,
  FolderUp,
  GripVertical,
  Keyboard,
  LayoutGrid,
  Maximize2,
  Monitor,
  MousePointer2,
  PanelRight,
  Pencil,
  PhoneOff,
  Plus,
  RefreshCw,
  RotateCcw,
  SlidersHorizontal,
  Smartphone,
  Sparkles,
  Touchpad,
  Trash2,
  Volume2,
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
  getVisibleHudButtons,
  hasAnyVisibleStat,
  moveHudButton,
  moveHudButtonToIndex,
  resolveAccentHex,
  setHudEdgeMode,
  setHudPanelBlur,
} from './hud_config.js';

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
  showHiddenTag: { type: Boolean, default: false },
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

const EDIT_TARGETS = [
  { id: 'expanded', i18nKey: 'play.hud_edit_target_expanded' },
  { id: 'compact', i18nKey: 'play.hud_edit_target_compact' },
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

const globalAppearanceOpen = ref(false);

const BUTTON_MAP = Object.fromEntries(HUD_BUTTON_ITEMS.map((item) => [item.id, item]));

const BUTTON_ICONS = {
  fullscreen: Maximize2,
  pointerLock: MousePointer2,
  clipboard: ClipboardCopy,
  fileTransfer: FolderUp,
  resolution: Monitor,
  renderer: Sparkles,
  muteAudio: Volume2,
  touchMode: Smartphone,
  softKeyboard: Keyboard,
  vkeys: Touchpad,
  customButtons: LayoutGrid,
  customButtonsDock: PanelRight,
  customButtonsEdit: Pencil,
  perfOverlay: Activity,
  idr: RefreshCw,
  disconnect: PhoneOff,
};

const editTarget = ref(props.hudState === 'compact' ? 'compact' : 'expanded');

watch(
  () => props.hudState,
  (nextState) => {
    if (nextState === 'expanded' || nextState === 'compact') {
      editTarget.value = nextState;
    }
  }
);

const activeAccentHex = computed(() => resolveAccentHex(props.config));
const edgeMode = computed(() => getHudEdgeMode(props.config));
const effectivePanelBlur = computed(() => getEffectivePanelBlur(props.config));
const activePresetId = computed(() => findActiveHudPresetId(props.config, props.presets));

const activeStatsMap = computed(() =>
  editTarget.value === 'compact'
    ? props.config.compactStats || props.config.stats
    : props.config.stats
);

const activeButtonsMap = computed(() =>
  editTarget.value === 'compact'
    ? props.config.compactButtons || props.config.visibleButtons
    : props.config.visibleButtons
);

const hasVisibleStats = computed(() => hasAnyVisibleStat(props.config, editTarget.value));

const previewButtons = computed(() => getVisibleHudButtons(props.config, editTarget.value));

const enabledButtonCount = computed(() =>
  (props.config.buttonOrder || []).filter((id) => Boolean(activeButtonsMap.value?.[id])).length
);

const previewStyle = computed(() => ({
  '--hud-scale': String(props.config.scale),
  '--hud-opacity': String(props.config.opacity),
}));

function isTextButton(id) {
  return id === 'scaleMode';
}

function onCustomAccentInput(e) {
  const val = String(e.target?.value || '').trim();
  if (/^#[0-9a-fA-F]{6}$/.test(val)) {
    props.config.customAccent = val.toLowerCase();
    props.config.accentTheme = 'custom';
  }
}

function ensureCompactStats() {
  if (!props.config.compactStats || typeof props.config.compactStats !== 'object') {
    const map = {};
    for (const item of HUD_STAT_ITEMS) {
      map[item.id] = Boolean(item.defaultVisible && item.compactEligible);
    }
    props.config.compactStats = map;
  }
  return props.config.compactStats;
}

function ensureCompactButtons() {
  if (!props.config.compactButtons || typeof props.config.compactButtons !== 'object') {
    const map = {};
    for (const item of HUD_BUTTON_ITEMS) {
      map[item.id] = Boolean(item.compactDefaultVisible);
    }
    props.config.compactButtons = map;
  }
  return props.config.compactButtons;
}

function getWritableStatsMap() {
  return editTarget.value === 'compact' ? ensureCompactStats() : props.config.stats;
}

function getWritableButtonsMap() {
  return editTarget.value === 'compact' ? ensureCompactButtons() : props.config.visibleButtons;
}

function toggleStat(statId) {
  const map = getWritableStatsMap();
  map[statId] = !map[statId];
}

function toggleButton(btnId) {
  const map = getWritableButtonsMap();
  map[btnId] = !map[btnId];
}

function setAllStats(val) {
  const map = getWritableStatsMap();
  for (const item of HUD_STAT_ITEMS) {
    map[item.id] = val;
  }
}

function setAllButtons(val) {
  const map = getWritableButtonsMap();
  for (const item of HUD_BUTTON_ITEMS) {
    map[item.id] = val;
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
  moveHudButtonToIndex(props.config, draggingBtnId.value, targetIdx);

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
.hc-preview-stage {
  border-radius: var(--play-radius-card);
  padding: var(--play-space-3) var(--play-space-4) var(--play-space-5);
  background: radial-gradient(circle at 20% 20%, var(--play-accent-soft), transparent 55%),
    radial-gradient(circle at 80% 80%, var(--play-surface-control), transparent 55%),
    var(--play-surface-bar-solid);
  border: 1px solid var(--play-border);
}

.hc-preview-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: var(--play-space-3);
  margin-bottom: var(--play-space-3);
}

.hc-preview-caption {
  font-size: var(--play-font-xs);
  color: var(--play-text-muted);
}

.hc-preview-body {
  display: flex;
  justify-content: center;
}

/* The real toolbar is one line; the preview wraps so every item stays visible in the drawer. */
.hc-preview-pill {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  max-width: 100%;
  gap: calc(5px * var(--hud-scale, 1));
  padding: calc(4px * var(--hud-scale, 1)) calc(8px * var(--hud-scale, 1));
  border-radius: calc(16px * var(--hud-scale, 1));
  background: var(--play-surface-bar);
  border: 1px solid var(--play-border-strong);
  color: var(--play-text);
  font-size: calc(var(--play-font-md) * var(--hud-scale, 1));
  opacity: var(--hud-opacity, 0.95);
  white-space: nowrap;
  transition: opacity 150ms ease;
}

.hc-preview-pill-compact {
  gap: calc(4px * var(--hud-scale, 1));
  padding: calc(3px * var(--hud-scale, 1)) calc(7px * var(--hud-scale, 1));
}

.hc-preview-pill.hc-preview-hover-opaque:hover {
  opacity: 1;
}

.hc-preview-grip {
  display: inline-flex;
  color: var(--play-text-muted);
}

.hc-preview-dot {
  width: calc(7px * var(--hud-scale, 1));
  height: calc(7px * var(--hud-scale, 1));
  border-radius: var(--play-radius-pill);
  background: var(--play-ok);
  flex-shrink: 0;
}

.hc-preview-stats {
  display: contents;
  font-variant-numeric: tabular-nums;
}

.hc-preview-codec {
  padding: 1px 5px;
  border-radius: var(--play-radius-pill);
  background: var(--play-accent-soft);
  border: 1px solid var(--play-accent-border);
  color: var(--play-accent-text);
  font-size: calc(var(--play-font-xs) * var(--hud-scale, 1));
  font-weight: 700;
}

.hc-preview-target {
  color: var(--play-text-muted);
}

.hc-preview-btn {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  width: calc(22px * var(--hud-scale, 1));
  height: calc(22px * var(--hud-scale, 1));
  border-radius: var(--play-radius-pill);
  background: var(--play-surface-control);
  color: var(--play-text);
  flex-shrink: 0;
}

.hc-preview-btn :deep(svg) {
  width: calc(12px * var(--hud-scale, 1));
  height: calc(12px * var(--hud-scale, 1));
}

.hc-preview-btn-text {
  width: auto;
  padding: 0 calc(6px * var(--hud-scale, 1));
  font-size: calc(var(--play-font-xs) * var(--hud-scale, 1));
  font-weight: 700;
}

.hc-preview-btn-danger {
  background: var(--play-danger-bg);
}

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

.hc-preset-grid,
.hc-detail-grid {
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

.hc-slider-row .play-ui-range {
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

.hc-btn-list {
  display: flex;
  flex-direction: column;
  gap: 5px;
}

.hc-btn-item {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: var(--play-space-2);
  padding: 5px 7px;
  border-radius: var(--play-radius-control);
  background: var(--play-surface-subtle);
  border: 1px solid var(--play-border-subtle);
  transition: background-color 140ms ease, border-color 140ms ease, box-shadow 140ms ease;
}

.hc-btn-item.enabled {
  background: var(--play-accent-subtle);
  border-color: var(--play-border-accent);
}

.hc-btn-item.dragging {
  background: var(--play-accent-soft);
  border-color: var(--play-border-accent-strong);
  box-shadow: var(--play-shadow-panel);
  z-index: 2;
}

.hc-drag-handle {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  width: 20px;
  height: 24px;
  color: var(--play-text-muted);
  cursor: grab;
  touch-action: none;
  flex-shrink: 0;
  border-radius: var(--play-radius-sm);
}

.hc-drag-handle:active {
  cursor: grabbing;
  color: var(--play-text);
}

.hc-btn-toggle {
  flex: 1;
  min-width: 0;
  display: inline-flex;
  align-items: center;
  gap: var(--play-space-3);
  border: none;
  background: transparent;
  color: inherit;
  padding: 0;
  text-align: left;
  cursor: pointer;
}

.hc-btn-check {
  width: 16px;
  height: 16px;
  border-radius: 4px;
  border: 1px solid var(--play-border-strong);
  background: var(--play-surface-inset);
  display: inline-flex;
  align-items: center;
  justify-content: center;
  flex-shrink: 0;
  color: var(--play-accent-fg);
}

.hc-btn-check.checked {
  background: var(--play-accent);
  border-color: var(--play-accent-border);
}

.hc-btn-icon {
  width: 20px;
  height: 20px;
  border-radius: var(--play-radius-pill);
  background: var(--play-surface-control);
  display: inline-flex;
  align-items: center;
  justify-content: center;
  font-size: var(--play-font-xs);
  font-weight: 700;
  flex-shrink: 0;
  color: var(--play-text-secondary);
}

.hc-btn-name {
  flex: 1;
  min-width: 0;
  font-size: var(--play-font-md);
  color: var(--play-text);
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.hc-btn-state {
  font-size: var(--play-font-xs);
  color: var(--play-text-muted);
  flex-shrink: 0;
}

.hc-btn-item:not(.enabled) .hc-btn-name,
.hc-btn-item:not(.enabled) .hc-btn-icon {
  opacity: 0.55;
}

.hc-btn-order {
  display: inline-flex;
  align-items: center;
  gap: 2px;
  flex-shrink: 0;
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

  .hc-drag-handle {
    width: 28px;
    height: 30px;
  }

  .hc-order-btn {
    width: 28px;
    height: 28px;
  }
}

.hc-icon-lead {
  margin-right: var(--play-space-1);
}
</style>
