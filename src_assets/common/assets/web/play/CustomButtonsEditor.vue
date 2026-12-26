<template>
  <!-- Unified Single Draggable & Collapsible CustomButtons Editor Window -->
  <div class="cb-editor-shell" data-play-ui-surface="custom-buttons-editor">
    <CustomButtonsSelectionBar
      v-if="showSelectionBar && selectionBarPos"
      :key="selectionBarKey"
      :count="selectedCount"
      :width="selectionBarWidth"
      :geometry="singleSelectedGeometry"
      :style="{ left: `${selectionBarPos.x}px`, top: `${selectionBarPos.y}px` }"
      @change-action="openButtonView('keys')"
      @more="openButtonView('settings')"
      @resize="emit('resize-selected', $event)"
      @duplicate="emit('duplicate-selected')"
      @delete="emit('delete-selected')"
    />
    <aside
      ref="windowRef"
      class="cb-editor-window"
      :class="{
        'cb-editor-window-collapsed': collapsed,
        'cb-editor-window-dragging': dragging,
        'cb-editor-window-dodging': canvasInteracting,
        'cb-mode-mobile-portrait': layoutMode === 'mobile-portrait',
        'cb-mode-mobile-landscape': layoutMode === 'mobile-landscape',
        'cb-editor-window-page': isFullPage,
        'cb-sheet-dock-top': isMobilePortraitExpanded && portraitDock === 'top',
        'cb-sheet-dock-bottom': isMobilePortraitExpanded && portraitDock === 'bottom',
        'cb-side-dock-left': isMobileLandscapeExpanded && landscapeDock === 'left',
        'cb-side-dock-right': isMobileLandscapeExpanded && landscapeDock === 'right',
        'cb-sheet-hint-collapse': portraitDragHint === 'collapse',
        'cb-sheet-hint-flip': portraitDragHint === 'flip',
      }"
      :style="windowStyle"
      role="dialog"
      :aria-label="$t('play.custom_buttons')"
      @pointerdown.stop
      @click.stop
      @keydown.stop
      @keyup.stop
    >
      <!-- Mobile Portrait Top Handle (when docked at bottom) -->
      <div
        v-if="isMobilePortraitExpanded && !isFullPage && portraitDock === 'bottom'"
        class="cb-win-sheet-handle cb-win-sheet-handle-top"
        role="button"
        tabindex="0"
        :title="$t('play.custom_sheet_resize_hint')"
        :aria-label="$t('play.custom_collapse_editor')"
        @pointerdown="onPortraitSheetPointerDown"
        @keydown.enter.prevent="emit('update:collapsed', true)"
        @keydown.space.prevent="emit('update:collapsed', true)"
      >
        <span class="cb-win-sheet-pill"></span>
      </div>

      <!-- Unified Draggable Header (single source of Undo / Redo / Collapse / Cancel / Save) -->
      <header class="cb-win-header" @pointerdown="onHeaderPointerDown">
        <div class="cb-win-head-left">
          <span v-if="!isMobilePortraitExpanded && !isFullPage" class="cb-bar-grip" :title="$t('play.drag_hud_hint')">
            <GripVertical :size="14" />
          </span>
          <button
            v-if="isCompactBar"
            type="button"
            class="cb-tbtn cb-tbtn-plain"
            :title="$t('play.custom_cancel_edit_hint')"
            @click="emit('cancel-editing')"
          >
            {{ $t('play.custom_cancel_edit') }}
          </button>
          <button
            v-if="!isCompact"
            type="button"
            class="cb-tbtn cb-tbtn-plain cb-win-collapse-btn"
            :title="collapsed ? $t('play.custom_expand_editor') : $t('play.custom_collapse_editor')"
            :aria-label="collapsed ? $t('play.custom_expand_editor') : $t('play.custom_collapse_editor')"
            @click="emit('update:collapsed', !collapsed)"
          >
            <ChevronDown v-if="collapsed" :size="14" />
            <ChevronUp v-else :size="14" />
          </button>
          <button
            v-if="compactView === 'style' || compactView === 'position'"
            type="button"
            class="cb-tbtn cb-tbtn-plain"
            :title="$t('play.custom_btn_settings')"
            :aria-label="$t('play.custom_bar_back')"
            @click="buttonView = 'settings'"
          >
            <ChevronLeft :size="18" />
          </button>
          <span v-if="!isCompactBar" class="cb-win-title">{{ headerTitle }}</span>
          <span v-if="headerBinding" class="cb-win-binding">{{ headerBinding }}</span>
        </div>

        <div class="cb-win-head-actions">
          <button
            v-if="collapsed && !isCompact"
            type="button"
            class="cb-tbtn cb-tbtn-accent"
            :title="$t('play.custom_tab_add')"
            :aria-label="$t('play.custom_tab_add')"
            @click="openAddTab"
          >
            <Plus :size="14" />
          </button>
          <button
            v-if="isMobilePortraitExpanded && !isFullPage"
            type="button"
            class="cb-tbtn cb-tbtn-plain"
            :title="portraitDock === 'bottom' ? $t('play.custom_dock_top') : $t('play.custom_dock_bottom')"
            :aria-label="portraitDock === 'bottom' ? $t('play.custom_dock_top') : $t('play.custom_dock_bottom')"
            @click="togglePortraitDock"
          >
            <ArrowUpToLine v-if="portraitDock === 'bottom'" :size="14" />
            <ArrowDownToLine v-else :size="14" />
          </button>
          <button
            type="button"
            class="cb-tbtn cb-tbtn-plain"
            :disabled="!canUndo"
            :title="$t('play.custom_undo')"
            :aria-label="$t('play.custom_undo')"
            @click="emit('undo')"
          >
            <Undo2 :size="14" />
          </button>
          <button
            type="button"
            class="cb-tbtn cb-tbtn-plain"
            :disabled="!canRedo"
            :title="$t('play.custom_redo')"
            :aria-label="$t('play.custom_redo')"
            @click="emit('redo')"
          >
            <Redo2 :size="14" />
          </button>

          <template v-if="isCompactBar">
            <button
              type="button"
              class="cb-tbtn cb-tbtn-plain"
              :title="$t('play.custom_tab_add')"
              :aria-label="$t('play.custom_tab_add')"
              @click="openAddTab"
            >
              <Plus :size="18" />
            </button>
            <button
              type="button"
              class="cb-tbtn cb-tbtn-plain"
              :title="$t('play.custom_layout_settings')"
              :aria-label="$t('play.custom_layout_settings')"
              @click="openLayoutSettings"
            >
              <Ellipsis :size="18" />
            </button>
          </template>

          <span v-if="!isCompact" class="cb-bar-sep"></span>

          <button
            v-if="!isCompact"
            type="button"
            class="cb-tbtn cb-tbtn-plain"
            :title="$t('play.custom_cancel_edit_hint')"
            :aria-label="$t('play.custom_cancel_edit_hint')"
            @click="emit('cancel-editing')"
          >
            <X :size="14" />
          </button>
          <button
            v-if="isCompact && !collapsed"
            type="button"
            class="cb-tbtn cb-tbtn-accent"
            :title="$t('play.custom_back_to_buttons')"
            @click="emit('update:collapsed', true)"
          >
            {{ $t('play.custom_panel_done') }}
          </button>
          <button
            v-else
            type="button"
            class="cb-tbtn cb-tbtn-done"
            :title="$t('play.custom_save_edit')"
            :aria-label="$t('play.custom_save_edit')"
            @click="emit('finish-editing')"
          >
            <Check v-if="!isCompact" :size="14" />
            <span>{{ $t('play.custom_save_edit') }}</span>
          </button>
        </div>
      </header>

      <!-- Single-Level 3-Tab Navigation (hidden when collapsed into slim pill) -->
      <div v-if="!collapsed && (!isCompact || compactView === 'layout')" class="cb-win-tabs" role="tablist">
        <button
          type="button"
          role="tab"
          class="cb-win-tab"
          :class="{ active: activeTab === 'edit' }"
          :aria-selected="activeTab === 'edit'"
          @click="selectTab('edit')"
        >
          <SlidersHorizontal :size="14" />
          <span>{{ isCompact ? $t('play.custom_tab_layout') : $t('play.custom_tab_edit') }}</span>
          <span v-if="selectedCount > 0" class="cb-tab-badge">{{ selectedCount }}</span>
        </button>
        <button
          v-if="!isCompact"
          type="button"
          role="tab"
          class="cb-win-tab"
          :class="{ active: activeTab === 'add' }"
          :aria-selected="activeTab === 'add'"
          @click="selectTab('add')"
        >
          <Plus :size="14" />
          <span>{{ $t('play.custom_tab_add') }}</span>
        </button>
        <button
          type="button"
          role="tab"
          class="cb-win-tab"
          :class="{ active: activeTab === 'profiles' }"
          :aria-selected="activeTab === 'profiles'"
          @click="selectTab('profiles')"
        >
          <FolderCog :size="14" />
          <span>{{ $t('play.custom_profiles_btn') }}</span>
        </button>
      </div>

      <!-- Unified Scrollable Body -->
      <div v-if="!collapsed" ref="bodyRef" class="cb-win-body play-ui-scroll">
        <!-- TAB 1: EDIT (adapts cleanly to Single Selection / Multi Selection / Canvas Global Settings) -->
        <template v-if="activeTab === 'edit'">
          <!-- Case A: Single Button Selected -->
          <CustomButtonsKeyPicker
            v-if="singleSelectedButton && compactView === 'keys'"
            :button="singleSelectedButton"
            :host-platform="hostPlatform"
            @push-undo="emit('push-undo')"
            @configure="buttonView = 'settings'"
          />
          <CustomButtonsInspector
            v-else-if="singleSelectedButton"
            :section="isCompact ? buttonView : ''"
            @open-section="buttonView = $event"
            :button="singleSelectedButton"
            :docks="activeDocks"
            :geometry="singleSelectedGeometry"
            :host-platform="hostPlatform"
            :global-opacity="state.globalOpacity"
            @deselect="emit('clear-selection')"
            @update-geometry="emit('update-geometry', $event)"
            @set-sync-orientation-size="emit('set-sync-orientation-size', $event)"
            @assign-dock="emit('assign-selected-dock', $event)"
            @create-dock="emit('create-dock', '')"
            @toggle-lock="emit('toggle-selected-lock')"
            @duplicate="emit('duplicate-selected')"
            @delete="emit('delete-selected')"
            @push-undo="emit('push-undo')"
            @prepare-control-undo="emit('prepare-control-undo', $event)"
            @commit-control-undo="emit('commit-control-undo', $event)"
            @clear-control-undo="emit('clear-control-undo')"
            @nudge="(dx, dy) => emit('nudge', dx, dy)"
            @move-layer="(btn, dir) => emit('move-layer', btn, dir)"
          />

          <!-- Case B: Multi-Select (>= 2 buttons) -->
          <div v-else-if="selectedCount >= 2" class="cb-batch-panel">
            <div class="cb-section-head">
              <span class="cb-section-title">
                {{ $t('play.custom_selected_count', { count: selectedCount }) }}
              </span>
              <button type="button" class="cb-tbtn" @click="emit('clear-selection')">
                <X :size="14" />
                <span>{{ $t('play.custom_back_to_canvas') }}</span>
              </button>
            </div>

            <div class="cb-card">
              <div class="cb-card-label">{{ $t('play.custom_batch_align') }}</div>
              <div class="cb-tool-row">
                <button type="button" class="cb-tbtn" :title="$t('play.custom_align_left')" @click="emit('align-selected', 'left')">
                  <AlignStartVertical :size="14" />
                </button>
                <button type="button" class="cb-tbtn" :title="$t('play.custom_align_cx')" @click="emit('align-selected', 'centerX')">
                  <AlignCenterVertical :size="14" />
                </button>
                <button type="button" class="cb-tbtn" :title="$t('play.custom_align_right')" @click="emit('align-selected', 'right')">
                  <AlignEndVertical :size="14" />
                </button>
                <button type="button" class="cb-tbtn" :title="$t('play.custom_align_top')" @click="emit('align-selected', 'top')">
                  <AlignStartHorizontal :size="14" />
                </button>
                <button type="button" class="cb-tbtn" :title="$t('play.custom_align_cy')" @click="emit('align-selected', 'centerY')">
                  <AlignCenterHorizontal :size="14" />
                </button>
                <button type="button" class="cb-tbtn" :title="$t('play.custom_align_bottom')" @click="emit('align-selected', 'bottom')">
                  <AlignEndHorizontal :size="14" />
                </button>
                <span class="cb-bar-sep"></span>
                <button type="button" class="cb-tbtn" :title="$t('play.custom_dist_h')" @click="emit('distribute-selected', 'h')">
                  <AlignHorizontalSpaceAround :size="14" />
                </button>
                <button type="button" class="cb-tbtn" :title="$t('play.custom_dist_v')" @click="emit('distribute-selected', 'v')">
                  <AlignVerticalSpaceAround :size="14" />
                </button>
                <button type="button" class="cb-tbtn" :title="$t('play.custom_match_size')" @click="emit('match-size-selected')">
                  <Maximize2 :size="14" />
                </button>
              </div>
            </div>

            <div class="cb-card">
              <div class="cb-card-label">{{ $t('play.custom_batch_actions') }}</div>
              <div class="cb-ins-row">
                <span class="cb-ins-label">{{ $t('play.custom_placement_label') }}</span>
                <select
                  class="cb-select"
                  value="__batch__"
                  @change="onBatchAssignDockChange($event)"
                >
                  <option value="__batch__" disabled>{{ $t('play.custom_placement_label') }}...</option>
                  <option value="">{{ $t('play.custom_placement_pinned') }}</option>
                  <option v-for="d in activeDocks" :key="d.id" :value="d.id">
                    {{ layoutLabel(d.label) || $t('play.custom_drawer_preview') }}
                  </option>
                </select>
              </div>
              <div class="cb-tool-row">
                <button type="button" class="cb-tbtn" @click="emit('set-batch-lock', true)">
                  <Lock :size="14" />
                  <span>{{ $t('play.custom_fixed_lock') }}</span>
                </button>
                <button type="button" class="cb-tbtn" @click="emit('set-batch-lock', false)">
                  <Unlock :size="14" />
                  <span>{{ $t('play.custom_free_move') }}</span>
                </button>
                <button type="button" class="cb-tbtn" @click="emit('duplicate-selected')">
                  <Copy :size="14" />
                  <span>{{ $t('play.custom_duplicate_btn') }}</span>
                </button>
                <button type="button" class="cb-tbtn cb-tbtn-danger" @click="emit('delete-selected')">
                  <Trash2 :size="14" />
                  <span>{{ $t('play.custom_delete_btn') }}</span>
                </button>
              </div>
            </div>
          </div>

          <!-- Case C: Canvas & Global Settings (default when nothing selected) -->
          <div v-else class="cb-canvas-panel">
            <div class="cb-ins-row">
              <label class="cb-ins-label">{{ $t('play.custom_profile') }}</label>
              <select
                class="cb-select cb-canvas-select"
                :value="state.activeProfileId"
                :aria-label="$t('play.custom_profile')"
                @change="onProfileSelectChange"
              >
                <option v-for="p in profiles" :key="p.id" :value="p.id">
                  {{ layoutLabel(p.name) }} ({{ p.buttons.length }})
                </option>
              </select>
            </div>

            <PlayChoice
              :label="$t('play.custom_orient_label')"
              :hint="$t('play.custom_orient_hint')"
              :options="orientationOptions"
              :model-value="activeOrientation"
              @update:model-value="onSelectOrientation"
            />

            <div v-if="hasButtons" class="cb-orient-actions">
              <button
                type="button"
                class="cb-tbtn cb-grow-btn"
                :title="$t('play.custom_orient_auto_arrange_hint')"
                @click="emit('auto-arrange-orientation')"
              >
                <LayoutGrid :size="14" />
                <span>{{ $t('play.custom_orient_auto_arrange_short') }}</span>
              </button>
              <button
                type="button"
                class="cb-tbtn cb-grow-btn"
                :title="$t('play.custom_orient_copy_from', { orient: oppositeOrientationLabel })"
                @click="emit('copy-other-orientation')"
              >
                <Copy :size="14" />
                <span>{{ $t('play.custom_orient_copy_short', { orient: oppositeOrientationLabel }) }}</span>
              </button>
            </div>

            <div class="play-ui-rows">
              <PlaySwitchRow
                :label="$t('play.custom_snap_grid')"
                :hint="$t('play.custom_snap_grid_hint')"
                :model-value="Boolean(state.snapToGrid)"
                @update:model-value="emit('toggle-snap-grid')"
              />
              <PlaySwitchRow
                :label="$t('play.custom_multi_select')"
                :hint="$t('play.custom_multi_select_hint')"
                :model-value="Boolean(multiSelectMode)"
                @update:model-value="emit('toggle-multi-select')"
              />
              <PlaySwitchRow
                :label="$t('play.custom_lock_all')"
                :hint="$t('play.custom_lock_all_hint')"
                :model-value="Boolean(allButtonsLocked)"
                :disabled="!hasButtons"
                @update:model-value="emit('toggle-lock-all')"
              />
              <PlaySliderRow
                :label="$t('play.custom_global_opacity')"
                :value="`${Math.round(state.globalOpacity * 100)}%`"
                :min="0.25"
                :model-value="state.globalOpacity"
                @pointerdown="emit('prepare-control-undo', $event)"
                @update:model-value="onGlobalOpacityInput"
                @change="emit('clear-control-undo')"
              />
            </div>

            <div class="cb-canvas-hint-card">
              <p class="cb-canvas-hint-text">
                {{ hasButtons ? $t('play.custom_select_hint') : $t('play.custom_empty_canvas_hint') }}
              </p>
              <div class="cb-canvas-hint-actions">
                <button type="button" class="cb-tbtn cb-tbtn-accent" @click="emit('add-blank')">
                  <Plus :size="14" />
                  <span>{{ $t('play.custom_blank_btn') }}</span>
                </button>
                <button type="button" class="cb-tbtn" @click="selectTab('add')">
                  <LayoutGrid :size="14" />
                  <span>{{ $t('play.custom_palette_title') }}</span>
                </button>
              </div>
            </div>
          </div>
        </template>

        <!-- TAB 2: ADD WIDGET PALETTE -->
        <CustomButtonsPaletteDrawer
          v-else-if="activeTab === 'add'"
          :host-platform="hostPlatform"
          @add-blank="emit('add-blank')"
          @add-template="emit('add-template', $event)"
        />

        <!-- TAB 3: PROFILES, DOCKS & INLINE JSON IMPORT/EXPORT -->
        <template v-else>
          <CustomButtonsTransferModal
            v-if="transferModal.open"
            :open="true"
            :initial-mode="transferModal.mode"
            :initial-target-id="transferModal.targetId"
            :state="state"
            :active-profile="activeProfile"
            @close="emit('close-transfer')"
            @apply-import="emit('apply-import', $event)"
            @toast="emit('toast', $event)"
          />
          <CustomButtonsProfilePanel
            v-else
            :profiles="profiles"
            :active-profile-id="state.activeProfileId"
            :active-docks="activeDocks"
            :active-buttons="activeProfile?.buttons || []"
            :idle-dim="state.idleDim !== false"
            :show-floating-ball="state.showFloatingBall"
            @select-profile="emit('select-profile', $event)"
            @create-blank-profile="emit('create-blank-profile', $event)"
            @save-current-as-profile="emit('save-current-as-profile', $event)"
            @rename-profile="emit('rename-profile', $event)"
            @duplicate-profile="emit('duplicate-profile', $event)"
            @export-profile="(id) => emit('open-transfer', 'export', id)"
            @delete-profile="emit('delete-profile', $event)"
            @create-dock="emit('create-dock', $event)"
            @rename-dock="emit('rename-dock', $event)"
            @delete-dock="emit('delete-dock', $event)"
            @toggle-dock-autocollapse="emit('toggle-dock-autocollapse', $event)"
            @toggle-idle-dim="emit('toggle-idle-dim', $event)"
            @toggle-show-floating-ball="emit('toggle-show-floating-ball', $event)"
            @open-import="emit('open-transfer', 'import')"
            @open-export-all="emit('open-transfer', 'export', '__all__')"
            @reset-presets="emit('reset-presets')"
          />
        </template>
      </div>

      <!-- Mobile Portrait Bottom Handle (when docked at top) -->
      <div
        v-if="isMobilePortraitExpanded && !isFullPage && portraitDock === 'top'"
        class="cb-win-sheet-handle cb-win-sheet-handle-bottom"
        role="button"
        tabindex="0"
        :title="$t('play.custom_sheet_resize_hint')"
        :aria-label="$t('play.custom_collapse_editor')"
        @pointerdown="onPortraitSheetPointerDown"
        @keydown.enter.prevent="emit('update:collapsed', true)"
        @keydown.space.prevent="emit('update:collapsed', true)"
      >
        <span class="cb-win-sheet-pill"></span>
      </div>
    </aside>
  </div>
</template>

<script setup>
import { computed, nextTick, onBeforeUnmount, onMounted, ref, watch } from 'vue';
import { useI18n } from 'vue-i18n';
import {
  AlignCenterHorizontal,
  AlignCenterVertical,
  AlignEndHorizontal,
  AlignEndVertical,
  AlignHorizontalSpaceAround,
  AlignStartHorizontal,
  AlignStartVertical,
  AlignVerticalSpaceAround,
  ArrowDownToLine,
  ArrowUpToLine,
  Check,
  ChevronDown,
  ChevronLeft,
  ChevronUp,
  Copy,
  Ellipsis,
  FolderCog,
  GripVertical,
  LayoutGrid,
  Lock,
  Maximize2,
  Plus,
  Redo2,
  SlidersHorizontal,
  Trash2,
  Undo2,
  Unlock,
  X,
} from 'lucide-vue-next';
import { describeBinding } from './custom_buttons_binding.js';
import { useLayoutText } from './custom_buttons_text.js';
import CustomButtonsInspector from './CustomButtonsInspector.vue';
import CustomButtonsKeyPicker from './CustomButtonsKeyPicker.vue';
import CustomButtonsPaletteDrawer from './CustomButtonsPaletteDrawer.vue';
import CustomButtonsProfilePanel from './CustomButtonsProfilePanel.vue';
import CustomButtonsSelectionBar from './CustomButtonsSelectionBar.vue';
import CustomButtonsTransferModal from './CustomButtonsTransferModal.vue';
import PlayChoice from './PlayChoice.vue';
import PlaySliderRow from './PlaySliderRow.vue';
import PlaySwitchRow from './PlaySwitchRow.vue';
import {
  EDITOR_SHEET_HEIGHT_BOUNDS,
  SELECTION_BAR_HEIGHT,
  boxesOverlap,
  clampEditorSheetHeightPct,
  computePortraitSheetDragPreview,
  computeSelectionBarPlacement,
  resolveEditorDodge,
  resolveEditorLayoutMode,
  resolveLandscapeSideDockAfterDrag,
  resolvePortraitSheetGestureEnd,
} from './custom_buttons_layout.js';

const props = defineProps({
  state: { type: Object, required: true },
  profiles: { type: /** @type {import('vue').PropType<Array<Record<string, any>>>} */ (Array), required: true },
  activeProfile: { type: Object, default: null },
  hostPlatform: { type: String, default: '' },
  collapsed: { type: Boolean, default: false },
  activeTab: { type: String, default: 'edit' },
  transferModal: { type: Object, required: true },
  multiSelectMode: { type: Boolean, default: false },
  allButtonsLocked: { type: Boolean, default: false },
  canUndo: { type: Boolean, default: false },
  canRedo: { type: Boolean, default: false },
  selectedCount: { type: Number, default: 0 },
  singleSelectedButton: { type: Object, default: null },
  singleSelectedGeometry: { type: Object, default: null },
  activeOrientation: { type: String, default: 'landscape' },
  isOrientationPreview: { type: Boolean, default: false },
  hasButtons: { type: Boolean, default: false },
  canvasInteracting: { type: Boolean, default: false },
  selectionBox: { type: /** @type {import('vue').PropType<import('./custom_buttons_layout.js').Box | null>} */ (Object), default: null },
  otherBoxes: { type: /** @type {import('vue').PropType<import('./custom_buttons_layout.js').Box[]>} */ (Array), default: () => [] },
});

const emit = defineEmits([
  'update:collapsed',
  'update:activeTab',
  'select-profile',
  'toggle-edit-orientation',
  'auto-arrange-orientation',
  'copy-other-orientation',
  'undo',
  'redo',
  'toggle-multi-select',
  'toggle-snap-grid',
  'toggle-lock-all',
  'open-transfer',
  'close-transfer',
  'apply-import',
  'update:globalOpacity',
  'prepare-control-undo',
  'commit-control-undo',
  'clear-control-undo',
  'cancel-editing',
  'finish-editing',
  'toggle-selected-lock',
  'assign-selected-dock',
  'create-dock',
  'rename-dock',
  'delete-dock',
  'toggle-dock-autocollapse',
  'toggle-idle-dim',
  'duplicate-selected',
  'delete-selected',
  'align-selected',
  'distribute-selected',
  'match-size-selected',
  'set-batch-lock',
  'clear-selection',
  'update-geometry',
  'set-sync-orientation-size',
  'push-undo',
  'nudge',
  'move-layer',
  'add-blank',
  'add-template',
  'create-blank-profile',
  'save-current-as-profile',
  'rename-profile',
  'duplicate-profile',
  'delete-profile',
  'toggle-show-floating-ball',
  'reset-presets',
  'resize-selected',
  'toast',
]);

const { t } = useI18n();
const { layoutLabel } = useLayoutText();

const windowRef = ref(null);
const bodyRef = ref(null);
const dragging = ref(false);
const windowPos = ref(null); // { x, y } in px once user drags window (desktop)
const pillPos = ref(null); // { x, y } in px once user drags collapsed pill (mobile)
const portraitDock = ref('bottom'); // 'bottom' | 'top'
const portraitHeightPct = ref(Number(EDITOR_SHEET_HEIGHT_BOUNDS.defaultPct));
/** Height the user dragged the sheet to wins over the height a page asks for */
const heightSetByUser = ref(false);
/** Limit that keeps the selected button visible, null when there is room */
const dodgeHeightPct = ref(/** @type {number | null} */ (null));

/**
 * @param {Event} event
 */
function onProfileSelectChange(event) {
  const select = /** @type {HTMLSelectElement | null} */ (event?.target);
  if (select) emit('select-profile', select.value);
}
const portraitDragHeightPx = ref(null);
const portraitDragHint = ref(''); // '' | 'collapse' | 'flip'
const landscapeDock = ref('right'); // 'right' | 'left'
const landscapeDragX = ref(null);
let dragSession = null;

function readViewportMetrics() {
  if (typeof window === 'undefined') {
    return { viewportW: 1280, viewportH: 720, coarsePointer: false };
  }
  return {
    viewportW: window.innerWidth || 1280,
    viewportH: window.innerHeight || 720,
    coarsePointer: Boolean(window.matchMedia?.('(pointer: coarse)').matches),
  };
}

const viewport = ref(readViewportMetrics());

const layoutMode = computed(() => resolveEditorLayoutMode(viewport.value));
const isCompact = computed(() => layoutMode.value !== 'desktop');
/** Phones: the slim bar that is left when the panel is closed */
const isCompactBar = computed(() => isCompact.value && props.collapsed);
/** Which page about the selected button is open on a phone: 'keys' | 'settings' | 'style' | 'position' */
const buttonView = ref('keys');
/** Phones show one thing at a time instead of tabs; empty on desktop */
const compactView = computed(() => {
  if (!isCompact.value || props.collapsed) return '';
  if (props.activeTab === 'add') return 'add';
  if (props.activeTab === 'profiles') return 'layout';
  if (props.singleSelectedButton) return buttonView.value;
  return props.selectedCount > 1 ? 'batch' : 'layout';
});
/** Settings that do not need the canvas get the whole screen */
const isFullPage = computed(() => compactView.value === 'settings');
const isMobilePortraitExpanded = computed(
  () => layoutMode.value === 'mobile-portrait' && !props.collapsed
);
const isMobileLandscapeExpanded = computed(
  () => layoutMode.value === 'mobile-landscape' && !props.collapsed
);

/** The keyboard needs all its rows in view */
const KEY_PICKER_HEIGHT_PX = 392;
const wantedHeightPct = computed(() =>
  compactView.value === 'keys' && !heightSetByUser.value
    ? clampEditorSheetHeightPct(
        Math.max(portraitHeightPct.value, (KEY_PICKER_HEIGHT_PX / viewport.value.viewportH) * 100)
      )
    : portraitHeightPct.value
);
const landscapePanelWidth = computed(() =>
  Math.round(Math.min(compactView.value === 'keys' ? 360 : 320, viewport.value.viewportW * 0.44))
);

const windowStyle = computed(() => {
  if (isFullPage.value) return null;
  if (layoutMode.value === 'desktop') {
    if (!windowPos.value) return null;
    return {
      left: `${windowPos.value.x}px`,
      top: `${windowPos.value.y}px`,
      right: 'auto',
      bottom: 'auto',
      transform: 'none',
    };
  }

  if (props.collapsed) {
    if (!pillPos.value) return null;
    return {
      left: `${pillPos.value.x}px`,
      top: `${pillPos.value.y}px`,
      right: 'auto',
      bottom: 'auto',
      transform: 'none',
    };
  }

  if (layoutMode.value === 'mobile-portrait') {
    if (portraitDragHeightPx.value != null) {
      return {
        height: `${portraitDragHeightPx.value}px`,
        maxHeight: '82dvh',
      };
    }
    return {
      height: `${Math.min(wantedHeightPct.value, dodgeHeightPct.value ?? 100)}dvh`,
    };
  }

  const width = `${landscapePanelWidth.value}px`;
  return landscapeDragX.value != null ? { width, left: `${landscapeDragX.value}px`, right: 'auto' } : { width };
});

function clampPosToViewport(posRef) {
  if (!posRef.value || !windowRef.value) return;
  const rect = windowRef.value.getBoundingClientRect();
  const vw = window.innerWidth || viewport.value.viewportW;
  const vh = window.innerHeight || viewport.value.viewportH;
  const maxX = Math.max(8, vw - rect.width - 8);
  const maxY = Math.max(8, vh - Math.min(rect.height, vh - 16) - 8);
  const nextX = Math.round(Math.min(maxX, Math.max(8, posRef.value.x)));
  const nextY = Math.round(Math.min(maxY, Math.max(8, posRef.value.y)));
  if (nextX !== posRef.value.x || nextY !== posRef.value.y) {
    posRef.value = { x: nextX, y: nextY };
  }
}

function clampActiveFloatingPosition() {
  if (layoutMode.value === 'desktop') {
    clampPosToViewport(windowPos);
  } else if (props.collapsed) {
    clampPosToViewport(pillPos);
  }
}

function onViewportResize() {
  viewport.value = readViewportMetrics();
  nextTick(() => clampActiveFloatingPosition());
}

watch(
  () => props.collapsed,
  () => {
    nextTick(() => clampActiveFloatingPosition());
  }
);

watch(layoutMode, () => {
  portraitDragHeightPx.value = null;
  portraitDragHint.value = '';
  landscapeDragX.value = null;
  nextTick(() => clampActiveFloatingPosition());
});

function detachDragListeners() {
  window.removeEventListener('pointermove', onWindowPointerMove);
  window.removeEventListener('pointerup', onWindowPointerUp);
  window.removeEventListener('pointercancel', onWindowPointerUp);
}

function beginDragSession(session) {
  detachDragListeners();
  dragSession = session;
  window.addEventListener('pointermove', onWindowPointerMove);
  window.addEventListener('pointerup', onWindowPointerUp);
  window.addEventListener('pointercancel', onWindowPointerUp);
}

function onPortraitSheetPointerDown(e) {
  if (e.pointerType === 'mouse' && e.button !== 0) return;
  if (!isMobilePortraitExpanded.value) return;
  const el = windowRef.value;
  if (!el) return;
  const rect = el.getBoundingClientRect();
  e.preventDefault();
  beginDragSession({
    kind: 'portrait-sheet',
    pointerId: e.pointerId,
    startX: e.clientX,
    startY: e.clientY,
    lastY: e.clientY,
    lastTime: performance.now(),
    velocityY: 0,
    startHeightPx: rect.height,
    tapToCollapse: e.currentTarget?.classList?.contains('cb-win-sheet-handle') || false,
    moved: false,
  });
}

function onHeaderPointerDown(e) {
  if (e.pointerType === 'mouse' && e.button !== 0) return;
  if (e.target instanceof Element && e.target.closest('button, input, select, textarea, a')) return;
  const el = windowRef.value;
  if (!el || isFullPage.value) return;

  if (isMobilePortraitExpanded.value) {
    onPortraitSheetPointerDown(e);
    return;
  }

  const rect = el.getBoundingClientRect();
  e.preventDefault();

  if (isMobileLandscapeExpanded.value) {
    beginDragSession({
      kind: 'landscape-side',
      pointerId: e.pointerId,
      startX: e.clientX,
      startY: e.clientY,
      origX: rect.left,
      width: rect.width,
      moved: false,
    });
    return;
  }

  beginDragSession({
    kind: layoutMode.value === 'desktop' ? 'desktop-free' : 'mobile-pill',
    pointerId: e.pointerId,
    startX: e.clientX,
    startY: e.clientY,
    origX: rect.left,
    origY: rect.top,
    width: rect.width,
    height: rect.height,
    tapToExpand: props.collapsed && !isCompact.value,
    moved: false,
  });
}

function onWindowPointerMove(e) {
  if (!dragSession || dragSession.pointerId !== e.pointerId) return;
  const dx = e.clientX - dragSession.startX;
  const dy = e.clientY - dragSession.startY;
  const threshold = dragSession.kind === 'portrait-sheet' ? 5 : 4;
  if (!dragSession.moved && Math.hypot(dx, dy) < threshold) return;
  dragSession.moved = true;
  dragging.value = true;

  if (dragSession.kind === 'portrait-sheet') {
    const now = performance.now();
    const dt = Math.max(8, now - dragSession.lastTime);
    dragSession.velocityY = (e.clientY - dragSession.lastY) / dt;
    dragSession.lastY = e.clientY;
    dragSession.lastTime = now;
    const preview = computePortraitSheetDragPreview({
      dock: portraitDock.value,
      startHeightPx: dragSession.startHeightPx,
      deltaY: dy,
      viewportH: window.innerHeight || viewport.value.viewportH,
    });
    portraitDragHeightPx.value = preview.previewHeightPx;
    portraitDragHint.value = preview.wouldCollapse ? 'collapse' : preview.wouldFlipDock ? 'flip' : '';
    return;
  }

  if (dragSession.kind === 'landscape-side') {
    const vw = window.innerWidth || viewport.value.viewportW;
    const maxX = Math.max(8, vw - dragSession.width - 8);
    landscapeDragX.value = Math.round(Math.min(maxX, Math.max(8, dragSession.origX + dx)));
    return;
  }

  const vw = window.innerWidth || viewport.value.viewportW;
  const vh = window.innerHeight || viewport.value.viewportH;
  const maxX = Math.max(8, vw - dragSession.width - 8);
  const maxY = Math.max(8, vh - Math.min(dragSession.height, vh - 16) - 8);
  const nextPos = {
    x: Math.round(Math.min(maxX, Math.max(8, dragSession.origX + dx))),
    y: Math.round(Math.min(maxY, Math.max(8, dragSession.origY + dy))),
  };
  if (dragSession.kind === 'mobile-pill') {
    pillPos.value = nextPos;
  } else {
    windowPos.value = nextPos;
  }
}

function onWindowPointerUp(e) {
  if (!dragSession || dragSession.pointerId !== e.pointerId) return;
  const session = dragSession;
  dragSession = null;
  dragging.value = false;
  detachDragListeners();

  if (session.kind === 'portrait-sheet') {
    portraitDragHeightPx.value = null;
    portraitDragHint.value = '';
    if (!session.moved) {
      if (session.tapToCollapse) {
        emit('update:collapsed', true);
      }
      return;
    }
    const result = resolvePortraitSheetGestureEnd({
      dock: portraitDock.value,
      startHeightPx: session.startHeightPx,
      deltaY: e.clientY - session.startY,
      viewportH: window.innerHeight || viewport.value.viewportH,
      velocityY: session.velocityY,
    });
    portraitDock.value = result.dock;
    portraitHeightPct.value = result.heightPct;
    heightSetByUser.value = result.action === 'resize';
    dodgeHeightPct.value = null;
    if (result.action === 'collapse') {
      emit('update:collapsed', true);
    }
    return;
  }

  if (session.kind === 'landscape-side') {
    const finalX = landscapeDragX.value;
    landscapeDragX.value = null;
    if (session.moved && finalX != null) {
      landscapeDock.value = resolveLandscapeSideDockAfterDrag({
        currentDock: landscapeDock.value,
        windowCenterX: finalX + session.width / 2,
        viewportW: window.innerWidth || viewport.value.viewportW,
        deltaX: e.clientX - session.startX,
      });
    }
    return;
  }

  if (!session.moved && session.tapToExpand) {
    emit('update:collapsed', false);
  }
}

function togglePortraitDock() {
  portraitDock.value = portraitDock.value === 'bottom' ? 'top' : 'bottom';
}

/* ---------- Phones: toolbar at the selected buttons, and a panel that keeps clear of them ---------- */

const showSelectionBar = computed(
  () => isCompactBar.value && props.selectedCount > 0 && Boolean(props.selectionBox)
);
const selectionBarKey = computed(() => props.singleSelectedButton?.id || `multi-${props.selectedCount}`);
const selectionBarWidth = computed(() =>
  Math.min(viewport.value.viewportW - 16, (props.selectedCount > 1 ? 4 : 5) * 56 + 10)
);
const selectionBarPos = ref(/** @type {{ x: number, y: number } | null} */ (null));

/** What the bar was last placed for */
let placedFor = { key: '', cx: 0, cy: 0 };

function placeSelectionBar() {
  const box = props.selectionBox;
  if (!showSelectionBar.value || !box) {
    selectionBarPos.value = null;
    return;
  }
  const cx = (box.left + box.right) / 2;
  const cy = (box.top + box.bottom) / 2;
  // Resizing in place: stay put as long as possible, the finger is on "larger".
  // Buttons at the edge of the screen shift a little while they grow
  if (selectionBarPos.value && placedFor.key === selectionBarKey.value) {
    const { x, y } = selectionBarPos.value;
    const bar = { left: x, top: y, right: x + selectionBarWidth.value, bottom: y + SELECTION_BAR_HEIGHT };
    const onScreen = bar.right <= viewport.value.viewportW && bar.bottom <= viewport.value.viewportH;
    if (onScreen && Math.hypot(cx - placedFor.cx, cy - placedFor.cy) < 24 && !boxesOverlap(bar, box)) return;
  }
  placedFor = { key: selectionBarKey.value, cx, cy };
  selectionBarPos.value = computeSelectionBarPlacement({
    box,
    barW: selectionBarWidth.value,
    barH: SELECTION_BAR_HEIGHT,
    viewportW: viewport.value.viewportW,
    viewportH: viewport.value.viewportH,
    obstacle: windowRef.value?.getBoundingClientRect() || null,
    others: props.otherBoxes,
  });
}

// After the DOM update, so the bar is measured where it ends up
watch([showSelectionBar, () => props.selectionBox, selectionBarWidth, pillPos, viewport], placeSelectionBar, {
  flush: 'post',
});

watch(
  [compactView, () => props.singleSelectedButton?.id, () => props.selectionBox],
  ([view, id, box], [prevView, prevId, prevBox]) => {
    if (!id || !['keys', 'style', 'position'].includes(view)) {
      dodgeHeightPct.value = null;
      return;
    }
    if (!box) return;
    // While a setting in the panel changes the button, only move once the button is really hidden:
    // the control being used should not jump away for a few pixels
    const editedInPlace = prevView === view && prevId === id && prevBox;
    const cx = (box.left + box.right) / 2;
    const cy = (box.top + box.bottom) / 2;
    const portrait = layoutMode.value === 'mobile-portrait';
    const next = resolveEditorDodge({
      mode: layoutMode.value,
      dock: portrait ? portraitDock.value : landscapeDock.value,
      heightPct: wantedHeightPct.value,
      box: editedInPlace ? { left: cx, right: cx, top: cy, bottom: cy } : box,
      viewportW: viewport.value.viewportW,
      viewportH: viewport.value.viewportH,
      panelWidth: landscapePanelWidth.value,
    });
    if (portrait) {
      portraitDock.value = next.dock;
      dodgeHeightPct.value = next.heightPct < wantedHeightPct.value ? next.heightPct : null;
    } else {
      landscapeDock.value = next.dock;
    }
  }
);

watch(
  () => props.collapsed,
  (collapsed) => {
    if (collapsed) buttonView.value = 'keys';
  }
);

watch(
  compactView,
  () => {
    if (bodyRef.value) bodyRef.value.scrollTop = 0;
  },
  { flush: 'post' }
);

/** @param {'keys' | 'settings'} view */
function openButtonView(view) {
  buttonView.value = view;
  selectTab('edit');
  emit('update:collapsed', false);
}

function openLayoutSettings() {
  emit('clear-selection');
  selectTab('edit');
  emit('update:collapsed', false);
}

function openAddTab() {
  selectTab('add');
  if (props.collapsed) {
    emit('update:collapsed', false);
  }
}

onMounted(() => {
  window.addEventListener('resize', onViewportResize);
  window.addEventListener('orientationchange', onViewportResize);
  placeSelectionBar();
});

onBeforeUnmount(() => {
  detachDragListeners();
  window.removeEventListener('resize', onViewportResize);
  window.removeEventListener('orientationchange', onViewportResize);
});

const activeDocks = computed(() =>
  Array.isArray(props.activeProfile?.docks) ? props.activeProfile.docks : []
);

const headerTitle = computed(() => {
  if (props.collapsed) {
    if (props.singleSelectedButton) return layoutLabel(props.singleSelectedButton.label) || t('play.custom_btn_settings');
    if (props.selectedCount >= 2) return t('play.custom_selected_count', { count: props.selectedCount });
  }
  switch (compactView.value) {
    case 'keys':
      return t('play.custom_bar_change');
    case 'settings':
      return t('play.custom_btn_settings');
    case 'style':
      return t('play.custom_section_style');
    case 'position':
      return t('play.custom_section_position');
    case 'add':
      return t('play.custom_add_button');
    case 'batch':
      return t('play.custom_selected_count', { count: props.selectedCount });
    case 'layout':
      return t('play.custom_layout_settings');
    default:
      // The profile name does not fit here and is shown right below
      return t('play.custom_edit_layout');
  }
});

/** What the button sends now: its name may say something else */
const headerBinding = computed(() => {
  if (compactView.value !== 'keys' || !props.singleSelectedButton) return '';
  const { label, labelKey } = describeBinding(props.singleSelectedButton, props.hostPlatform);
  return labelKey ? t(labelKey) : label;
});

const orientationOptions = computed(() => [
  { value: 'landscape', label: t('play.custom_orient_landscape') },
  { value: 'portrait', label: t('play.custom_orient_portrait') },
]);

function onSelectOrientation(next) {
  if (next !== props.activeOrientation) emit('toggle-edit-orientation');
}

const oppositeOrientationLabel = computed(() =>
  props.activeOrientation === 'portrait'
    ? t('play.custom_orient_landscape')
    : t('play.custom_orient_portrait')
);

function selectTab(tab) {
  if (tab !== 'profiles' && props.transferModal.open) {
    emit('close-transfer');
  }
  emit('update:activeTab', tab);
}

function onBatchAssignDockChange(e) {
  const val = e.target.value;
  if (val === '__batch__') return;
  emit('assign-selected-dock', val || null);
  e.target.value = '__batch__';
}

function onGlobalOpacityInput(value) {
  emit('commit-control-undo');
  emit('update:globalOpacity', value);
}
</script>

<style scoped>
.cb-editor-shell {
  pointer-events: none;
}

.cb-editor-window {
  position: fixed;
  top: max(56px, calc(env(safe-area-inset-top) + 48px));
  right: max(12px, env(safe-area-inset-right));
  bottom: auto;
  width: min(344px, calc(100vw - 20px));
  max-height: min(76vh, calc(100dvh - 76px));
  z-index: var(--play-z-drawer);
  pointer-events: auto;
  contain: layout style;
  display: flex;
  flex-direction: column;
  border-radius: var(--play-radius-drawer);
  background: var(--play-surface-drawer);
  backdrop-filter: var(--play-blur-drawer);
  -webkit-backdrop-filter: var(--play-blur-drawer);
  border: 1px solid var(--play-border-strong);
  box-shadow: var(--play-shadow-drawer);
  color: var(--play-text);
  overflow: hidden;
  user-select: none;
  transition: opacity 130ms ease;
}

.cb-editor-window-dodging {
  opacity: 0.14;
  pointer-events: none;
}

.cb-editor-window-collapsed {
  width: max-content;
  max-width: calc(100vw - 16px);
  border-radius: var(--play-radius-panel);
}

.cb-win-sheet-handle {
  display: flex;
  align-items: center;
  justify-content: center;
  padding: 9px 0 5px;
  flex-shrink: 0;
  cursor: ns-resize;
  touch-action: none;
}

.cb-win-sheet-handle-bottom {
  padding: 5px 0 9px;
  border-top: 1px solid rgba(255, 255, 255, 0.08);
}

.cb-win-sheet-pill {
  width: 42px;
  height: 4px;
  border-radius: 999px;
  background: rgba(255, 255, 255, 0.32);
  transition: background-color 120ms ease, width 120ms ease;
}

.cb-sheet-hint-collapse .cb-win-sheet-pill {
  width: 28px;
  background: rgba(248, 113, 113, 0.85);
}

.cb-sheet-hint-flip .cb-win-sheet-pill {
  width: 60px;
  background: var(--play-accent);
}

.cb-win-header {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: var(--play-space-2);
  padding: var(--play-space-2) var(--play-space-3);
  border-bottom: 1px solid var(--play-border);
  flex-shrink: 0;
  cursor: grab;
  touch-action: none;
}

.cb-editor-window-collapsed .cb-win-header {
  border-bottom: none;
  padding: 5px 8px;
}

.cb-editor-window-dragging .cb-win-header {
  cursor: grabbing;
}

.cb-win-head-left {
  display: flex;
  align-items: center;
  gap: 5px;
  min-width: 0;
  flex: 1;
}

.cb-bar-grip {
  display: inline-flex;
  align-items: center;
  color: var(--play-text-muted);
  flex-shrink: 0;
}

.cb-win-collapse-btn {
  padding: 0;
}

.cb-win-title {
  font-size: var(--play-font-title);
  font-weight: 600;
  color: var(--play-text);
  white-space: nowrap;
  overflow: hidden;
  text-overflow: ellipsis;
}

.cb-win-binding {
  min-width: 0;
  overflow: hidden;
  color: var(--play-accent-text);
  font-size: var(--play-font-title);
  font-weight: 600;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.cb-win-head-actions {
  display: inline-flex;
  align-items: center;
  gap: 4px;
  flex-shrink: 0;
}

.cb-win-tabs {
  display: grid;
  grid-auto-flow: column;
  grid-auto-columns: minmax(0, 1fr);
  gap: 4px;
  padding: var(--play-space-2) var(--play-space-3);
  border-bottom: 1px solid var(--play-border);
  flex-shrink: 0;
}

.cb-win-tab {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  gap: var(--play-space-2);
  min-width: 0;
  height: var(--play-control-h);
  padding: 0 var(--play-space-1);
  border-radius: var(--play-radius-control);
  border: none;
  background: transparent;
  color: var(--play-text-muted);
  font-size: var(--play-font-body);
  font-weight: 500;
  white-space: nowrap;
  cursor: pointer;
  transition: background-color 140ms ease, color 140ms ease;
}

.cb-win-tab:hover {
  color: var(--play-text);
  background: rgba(255, 255, 255, 0.05);
}

.cb-win-tab.active {
  background: var(--play-accent-soft);
  color: var(--play-accent-text);
}

.cb-tab-badge {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  min-width: 16px;
  height: 16px;
  padding: 0 4px;
  border-radius: 999px;
  background: var(--play-accent-bg);
  color: var(--play-accent-fg);
  font-size: var(--play-font-note);
  font-weight: 600;
}

.cb-win-body {
  flex: 1;
  min-height: 0;
  overflow-y: auto;
  padding: var(--play-space-5);
  display: flex;
  flex-direction: column;
  gap: var(--play-space-5);
  font-size: var(--play-font-body);
}

.cb-canvas-panel,
.cb-batch-panel {
  display: flex;
  flex-direction: column;
  gap: var(--play-space-5);
}

.cb-orient-actions {
  display: flex;
  gap: 6px;
}

.cb-grow-btn {
  flex: 1;
  min-width: 0;
}

.cb-canvas-hint-card {
  display: flex;
  flex-direction: column;
  gap: var(--play-space-4);
  padding: var(--play-space-5);
  border-radius: var(--play-radius-card);
  border: 1px solid var(--play-border-subtle);
  background: var(--play-surface-subtle);
}

.cb-canvas-hint-text {
  margin: 0;
  font-size: var(--play-font-note);
  line-height: 17px;
  color: var(--play-text-muted);
}

.cb-canvas-hint-actions {
  display: grid;
  grid-template-columns: repeat(2, minmax(0, 1fr));
  gap: var(--play-space-2);
}

.cb-section-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
}

.cb-section-title {
  font-size: var(--play-font-body);
  font-weight: 600;
  color: var(--play-text);
}

.cb-card {
  display: flex;
  flex-direction: column;
  gap: var(--play-space-3);
  padding: var(--play-space-5);
  border-radius: var(--play-radius-card);
  border: 1px solid var(--play-border-subtle);
  background: var(--play-surface-subtle);
}

.cb-card-label {
  font-size: var(--play-font-body);
  font-weight: 600;
  color: var(--play-text-secondary);
}

.cb-tool-row {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 5px;
}

@media (max-width: 768px) {
  .cb-editor-window {
    top: max(60px, calc(env(safe-area-inset-top) + 52px));
  }
}

/* Mobile Portrait: Dockable (bottom/top), height-resizable sheet + freely draggable collapsed pill */
.cb-editor-window.cb-mode-mobile-portrait:not(.cb-editor-window-collapsed) {
  left: 0;
  right: 0;
  width: 100%;
  min-height: 200px;
  max-height: calc(100dvh - env(safe-area-inset-top) - env(safe-area-inset-bottom) - 44px);
  border-left: none;
  border-right: none;
}

.cb-editor-window.cb-mode-mobile-portrait.cb-editor-window-dragging {
  min-height: 110px;
}

.cb-editor-window.cb-mode-mobile-portrait.cb-sheet-dock-bottom {
  top: auto;
  bottom: 0;
  border-radius: 18px 18px 0 0;
  border-bottom: none;
  padding-bottom: env(safe-area-inset-bottom);
}

.cb-editor-window.cb-mode-mobile-portrait.cb-sheet-dock-top {
  top: 0;
  bottom: auto;
  border-radius: 0 0 18px 18px;
  border-top: none;
  padding-top: env(safe-area-inset-top);
}

.cb-editor-window.cb-mode-mobile-portrait:not(.cb-editor-window-collapsed) .cb-win-header {
  padding: 4px 10px 7px;
  cursor: ns-resize;
}

.cb-editor-window.cb-mode-mobile-portrait.cb-editor-window-collapsed {
  top: max(60px, calc(env(safe-area-inset-top) + 52px));
  left: 50%;
  right: auto;
  bottom: auto;
  transform: translateX(-50%);
}

/* The slim bar has to fit the narrowest phones */
@media (max-width: 374px) {
  .cb-editor-window-collapsed .cb-tbtn {
    min-width: 36px;
    padding: 0 var(--play-space-2);
  }

  .cb-editor-window-collapsed .cb-win-header,
  .cb-editor-window-collapsed .cb-win-head-actions {
    gap: 0;
  }
}

/* Mobile Landscape: Compact side-docked panel (left/right switchable & draggable) */
.cb-editor-window.cb-mode-mobile-landscape:not(.cb-editor-window-collapsed) {
  top: max(8px, env(safe-area-inset-top));
  bottom: max(8px, env(safe-area-inset-bottom));
  max-height: calc(100dvh - env(safe-area-inset-top) - env(safe-area-inset-bottom) - 16px);
  border-radius: 14px;
}

.cb-editor-window.cb-mode-mobile-landscape.cb-side-dock-right {
  right: max(8px, env(safe-area-inset-right));
  left: auto;
}

.cb-editor-window.cb-mode-mobile-landscape.cb-side-dock-left {
  left: max(8px, env(safe-area-inset-left));
  right: auto;
}

.cb-editor-window.cb-mode-mobile-landscape.cb-editor-window-collapsed {
  top: max(10px, env(safe-area-inset-top));
  left: 50%;
  right: auto;
  bottom: auto;
  transform: translateX(-50%);
}

.cb-editor-window.cb-mode-mobile-landscape .cb-win-header {
  padding: 5px 8px;
}

.cb-editor-window.cb-mode-mobile-landscape .cb-win-tabs {
  padding: 4px 7px;
}

.cb-editor-window.cb-mode-mobile-landscape .cb-win-body {
  padding: 7px 9px 10px;
  gap: 8px;
}

.cb-editor-window.cb-mode-mobile-landscape :deep(.cb-ins-row > .cb-input),
.cb-editor-window.cb-mode-mobile-landscape :deep(.cb-ins-row > .cb-select),
.cb-editor-window.cb-mode-mobile-landscape :deep(.cb-ins-row > .cb-seg) {
  flex-basis: 166px;
  width: 166px;
}

/* Settings of one button take the whole screen */
.cb-editor-window.cb-editor-window-page:not(.cb-editor-window-collapsed) {
  inset: 0;
  width: 100%;
  height: auto;
  max-height: none;
  padding: env(safe-area-inset-top) env(safe-area-inset-right) env(safe-area-inset-bottom)
    env(safe-area-inset-left);
  border: none;
  border-radius: 0;
  background: #121216;
}

.cb-editor-window-page .cb-win-header {
  cursor: default;
}

.cb-editor-window-page .cb-win-body > * {
  width: 100%;
  max-width: 560px;
  margin: 0 auto;
}
</style>
