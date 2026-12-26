<template>
  <!-- Collapsible & freely movable top HUD pill (expanded / compact / icon-only + edge-dock + edge auto-hide) -->
  <div
    ref="hudRef"
    data-play-ui-surface="hud"
    class="play-hud-wrapper"
    :class="[
      {
        'play-hud-wrapper-custom': hudPos.custom,
        'play-hud-wrapper-bottom': hudFlipUp,
        'play-hud-wrapper-dragging': hudDragging,
        'play-hud-wrapper-idle': hudIdle && !hudHovering && !activePopover && !isEdgeHidden,
        'play-hud-hover-opaque': hudConfig.hoverOpaque,
        'play-hud-autohide': effectiveAutoHideEdge !== 'none',
        'play-hud-edge-hidden': isEdgeHidden,
      },
      effectiveAutoHideEdge !== 'none' ? `play-hud-autohide-${effectiveAutoHideEdge}` : '',
    ]"
    :style="hudWrapperStyle"
    @mousedown.prevent
    @pointerenter="onHudPointerEnter"
    @pointerleave="onHudPointerLeave"
    @contextmenu.prevent="emit('open-hud-customizer')"
    v-on="tipListeners"
  >
    <!-- Edge Auto-Hide Peek Handle (keeps edge hover continuous when revealed) -->
    <button
      v-if="effectiveAutoHideEdge !== 'none'"
      type="button"
      class="play-hud-edge-handle"
      :class="[
        `play-hud-edge-handle-${effectiveAutoHideEdge}`,
        {
          'play-hud-edge-handle-visible': isEdgeHidden,
          'play-hud-edge-handle-icon': hudState === 'icon',
        },
      ]"
      :aria-label="$t('play.hud_edge_reveal_hint')"
      @pointerenter="onEdgeHandlePointerEnter"
      @pointerdown.stop.prevent="onEdgeHandlePointerDown"
      @click.stop="onEdgeHandleClick"
    >
      <span class="play-hud-edge-pill">
        <span v-if="hudConfig.showStatusDot" class="play-hud-edge-dot" :class="statusDotClass"></span>
      </span>
    </button>

    <div
      class="play-hud-stage"
      :class="{ 'play-hud-stage-docked-icon': effectiveIconDock !== 'none' }"
    >
    <!-- Icon / Edge-Dock Handle Mode -->
    <button
      v-if="hudState === 'icon'"
      key="hud-icon"
      type="button"
      class="play-hud-icon-btn"
      :class="[
        {
          'play-hud-dragging': hudDragging,
          'play-hud-icon-locked': hudConfig.lockPosition,
          'play-hud-edge-dock': effectiveIconDock !== 'none',
        },
        effectiveIconDock !== 'none' ? `play-hud-edge-dock-${effectiveIconDock}` : '',
      ]"
      :aria-label="$t('play.hud_act_expand')"
      :data-hud-tip="$t('play.expand_hud_icon_hint')"
      @pointerdown.stop="onHudPointerDown($event, true)"
    >
      <template v-if="effectiveIconDock === 'left'">
        <ChevronRight :size="15" />
      </template>
      <template v-else-if="effectiveIconDock === 'right'">
        <ChevronLeft :size="15" />
      </template>
      <template v-else-if="effectiveIconDock === 'top'">
        <ChevronDown :size="14" />
      </template>
      <template v-else-if="effectiveIconDock === 'bottom'">
        <ChevronUp :size="14" />
      </template>
      <template v-else>
        <MonitorPlay :size="16" />
      </template>
      <span v-if="hudConfig.showStatusDot" class="play-hud-icon-dot" :class="statusDotClass"></span>
    </button>

    <!-- Toolbar pill: expanded and compact share one template and differ only in configured content -->
    <div
      v-else
      :key="`hud-${barMode}`"
      class="play-hud-pill"
      :class="{
        'play-hud-pill-compact': barMode === 'compact',
        'play-hud-dragging': hudDragging,
        'play-hud-pill-locked': hudConfig.lockPosition,
      }"
      @pointerdown.stop="onHudPointerDown($event, false)"
      @click.capture="onPillClickCapture"
    >
      <!-- Status: always fully visible, explains itself when the stream degrades -->
      <button
        v-if="showStatusArea"
        type="button"
        class="play-hud-status"
        :class="{ active: activePopover === 'stream' }"
        :aria-expanded="activePopover === 'stream'"
        :aria-label="`${$t('play.status_details')}: ${$t(streamStatus.labelKey)}`"
        :data-hud-tip="$t(hudConfig.lockPosition ? 'play.status_tip_locked' : 'play.status_tip')"
        @click.stop="onStatsTriggerClick"
      >
        <span v-if="hudConfig.showStatusDot" class="play-status-dot" :class="statusDotClass"></span>
        <span v-if="statusText" class="play-hud-status-text" :class="`tone-${streamStatus.tone}`">{{ statusText }}</span>
        <PlayHudStats v-if="hudHasVisibleStats && !statsScroll" v-bind="statsProps" />
      </button>

      <!-- Configured content: scrolls on its own when space runs out -->
      <div
        v-if="barActions.length || (hudHasVisibleStats && statsScroll)"
        ref="trackRef"
        class="play-hud-track"
        :class="{
          'play-hud-track-scrollable': trackFade.scrollable,
          'play-hud-track-fade-left': trackFade.left,
          'play-hud-track-fade-right': trackFade.right,
        }"
        @scroll.passive="updateTrackFade"
      >
        <button
          v-if="hudHasVisibleStats && statsScroll"
          type="button"
          class="play-hud-status"
          :aria-label="$t('play.status_details')"
          @click.stop="onStatsTriggerClick"
        >
          <PlayHudStats v-bind="statsProps" />
        </button>
        <span v-if="barActions.length && (showStatusArea || hudHasVisibleStats)" class="play-hud-sep"></span>
        <PlayHudAction
          v-for="action in barActions"
          :key="action.id"
          :action="action"
          :dragging="hudDragging"
          @run="runHudAction"
          @menu="togglePopover"
        />
      </div>

      <!-- Pinned: More and Disconnect stay on screen at any width -->
      <div class="play-hud-pinned">
        <span v-if="showStatusArea || barActions.length || hudHasVisibleStats" class="play-hud-sep"></span>
        <PlayHudAction
          v-for="action in actionLayout.pinned"
          :key="action.id"
          :action="action"
          :dragging="hudDragging"
          @run="runHudAction"
          @menu="togglePopover"
        />
      </div>
    </div>
    </div>

    <!-- Secondary Floating Attachments (absolutely anchored so opening never shifts the pill) -->
    <div
      class="play-hud-attachments"
      :class="{ 'play-hud-attachments-up': hudFlipUp || popoverFlipUp }"
    >
      <!-- Inline Floating Mini-Popovers (rendered outside scrollable pill so never clipped) -->
      <PlayHudPopovers
        ref="popoversRef"
        :active-popover="activePopover"
        :parent-popover="parentPopover"
        :more-actions="actionLayout.more"
        :chrome-actions="actionLayout.chrome"
        :status="streamStatus"
        :quality-level="streamQuality.level"
        :stat-values="formattedStats"
        :notice="videoProfileFallbackNotice"
        :codec-label="codecBadgeLabel"
        :hud-state="hudState"
        :flip-up="popoverFlipUp"
        :anchor-style="popoverAnchorStyle"
        :form="form"
        :server-config="serverConfig"
        :live-bitrate-mbps="liveBitrateMbps"
        :is-mac-host="isMacHost"
        :live-scale="liveScale"
        :live-logical-preview="liveLogicalPreview"
        :scale-updating="scaleUpdating"
        :current-stream-resolution="currentStreamResolution"
        :window-resolution="windowResolution"
        :can-resize-active-display="canResizeActiveDisplay"
        :show-perf-overlay="showPerfOverlay"
        :autoplay-muted="autoplayMuted"
        :has-active-mic="hasActiveMic"
        :mic-muted="micMuted"
        :custom-buttons-enabled="customButtonsEnabled"
        :custom-buttons-editing="customButtonsEditing"
        :custom-buttons-state="customButtonsState"
        :open-custom-dock-ids="openCustomDockIds"
        :visible-custom-profiles="visibleCustomProfiles"
        @volume-change="emit('volume-change')"
        @toggle-audio-mute="emit('toggle-audio-mute')"
        @toggle-mic-mute="emit('toggle-mic-mute')"
        @update:live-bitrate-mbps="emit('update:liveBitrateMbps', $event)"
        @commit-live-bitrate="emit('commit-live-bitrate', $event)"
        @toggle-live-abr="emit('toggle-live-abr', $event)"
        @toggle-live-adaptive-resolution="emit('toggle-live-adaptive-resolution', $event)"
        @request-idr="emit('request-idr')"
        @switch-popover="switchPopover"
        @run-action="runHudAction"
        @toggle-perf-overlay="emit('toggle-perf-overlay')"
        @select-touch-mode="selectTouchMode"
        @toggle-custom-buttons="emit('toggle-custom-buttons')"
        @select-custom-profile="emit('select-custom-profile', $event)"
        @enter-custom-buttons-edit="onEnterCustomButtonsEdit"
        @apply-live-resolution="onApplyLiveResolution"
        @fit-window-now="triggerFitWindowNow"
        @select-live-scale="onSelectLiveScale"
      />

    <div
      v-if="(hudState === 'expanded' || hudState === 'compact') && hudKeysOpen"
      ref="vkeysBarRef"
      class="play-hud-vkeys-bar"
      :style="vkeysOffsetStyle"
    >
      <button
        type="button"
        class="play-mbtn"
        @pointerdown.prevent="emit('hold-mouse', 1, true)"
        @pointerup.prevent="emit('hold-mouse', 1, false)"
        @pointercancel.prevent="emit('hold-mouse', 1, false)"
      >
        L
      </button>
      <button
        type="button"
        class="play-mbtn"
        @pointerdown.prevent="emit('hold-mouse', 3, true)"
        @pointerup.prevent="emit('hold-mouse', 3, false)"
        @pointercancel.prevent="emit('hold-mouse', 3, false)"
      >
        R
      </button>
      <span class="play-mbar-sep"></span>
      <template v-if="isMacHost">
        <button type="button" class="play-mbtn" :class="{ active: stickyMods.cmd }" @click="emit('toggle-sticky-mod', 'cmd', 0x5b)">⌘</button>
        <button type="button" class="play-mbtn" :class="{ active: stickyMods.ctrl }" @click="emit('toggle-sticky-mod', 'ctrl', 0xa2)">⌃</button>
        <button type="button" class="play-mbtn" :class="{ active: stickyMods.alt }" @click="emit('toggle-sticky-mod', 'alt', 0xa4)">⌥</button>
        <button type="button" class="play-mbtn" :class="{ active: stickyMods.shift }" @click="emit('toggle-sticky-mod', 'shift', 0xa0)">⇧</button>
      </template>
      <template v-else>
        <button type="button" class="play-mbtn" :class="{ active: stickyMods.ctrl }" @click="emit('toggle-sticky-mod', 'ctrl', 0xa2)">Ctrl</button>
        <button type="button" class="play-mbtn" :class="{ active: stickyMods.cmd }" @click="emit('toggle-sticky-mod', 'cmd', 0x5b)">Win</button>
        <button type="button" class="play-mbtn" :class="{ active: stickyMods.alt }" @click="emit('toggle-sticky-mod', 'alt', 0xa4)">Alt</button>
        <button type="button" class="play-mbtn" :class="{ active: stickyMods.shift }" @click="emit('toggle-sticky-mod', 'shift', 0xa0)">Shift</button>
      </template>
      <span class="play-mbar-sep"></span>
      <button type="button" class="play-mbtn" @click="emit('tap-key', 0x1b)">Esc</button>
      <button type="button" class="play-mbtn" @click="emit('tap-key', 0x09)">Tab</button>
      <button type="button" class="play-mbtn" @click="emit('tap-key', 0x08)">⌫</button>
      <button type="button" class="play-mbtn" @click="emit('tap-key', 0x0d)">↵</button>
    </div>

      <div
        v-if="connectionState === 'disconnected' && !connectionLost"
        ref="warnRef"
        class="play-hud-warn"
        :style="warnOffsetStyle"
      >
        {{ $t('play.reconnecting_banner') }}
      </div>
      <div
        v-if="tip.visible"
        ref="tipRef"
        class="play-hud-tip"
        :style="tipStyle"
        role="tooltip"
      >
        <span>{{ tip.text }}</span>
        <kbd v-if="tip.keys">{{ tip.keys }}</kbd>
      </div>
      <div
        v-if="effectiveToast"
        ref="toastRef"
        class="play-hud-toast"
        :style="toastOffsetStyle"
      >
        {{ effectiveToast }}
        <button
          v-if="hudToastAction && !localToast"
          type="button"
          class="play-hud-toast-action"
          @click="emit('run-toast-action')"
        >
          {{ hudToastAction }}
        </button>
      </div>
    </div>
  </div>

  <!-- Objective Draggable Performance Overlay (Ctrl+Alt+Shift+S) -->
  <PlayPerfOverlay
    :show="showPerfOverlay"
    :mode="hudConfig.perfOverlayMode"
    :codec-badge-label="codecBadgeLabel"
    :fallback-notice="videoProfileFallbackNotice"
    :negotiated="negotiated"
    :stats="stats"
    :window-size="windowSize"
    :webgl-active="webglActive"
    :live-bitrate-mbps="liveBitrateMbps"
    :enable-abr="Boolean(form.enableAbr)"
    @update:mode="(m) => (hudConfig.perfOverlayMode = m)"
  />
</template>

<script setup>
import { computed, nextTick, onBeforeUnmount, onMounted, reactive, ref, watch } from 'vue';
import { useI18n } from 'vue-i18n';
import {
  ChevronDown,
  ChevronLeft,
  ChevronRight,
  ChevronUp,
  MonitorPlay,
} from 'lucide-vue-next';
import { formatHudStats, hasAnyVisibleStat } from './hud_config.js';
import { layoutHudActions } from './hud_actions.js';
import { probeVolumeSupport, volumeAdjustable } from './sound_state.js';
import { describeStreamStatus } from './stream_quality.js';
import { getVisibleProfilesForPlatform, isMacHostPlatform } from './custom_buttons.js';
import {
  clampHudRectPosition,
  computeNormalizedHudPosition,
  formatResolution,
  formatVideoProfileSummary,
  getVideoProfileFallbacks,
  getViewportOrientation,
  resolveHudAutoHideEdge,
  resolveHudPixelPosition,
  snapHudPositionToNearestEdge,
} from './play_settings.js';
import { focusFirstControl } from './ui_keyboard_nav.js';
import { useEscapeKey } from './use_escape_stack.js';
import { useHudTooltip } from './use_hud_tooltip.js';
import PlayHudAction from './PlayHudAction.vue';
import PlayHudStats from './PlayHudStats.vue';
import PlayHudPopovers from './PlayHudPopovers.vue';
import PlayPerfOverlay from './PlayPerfOverlay.vue';

defineOptions({ inheritAttrs: false });

const EDGE_HIDE_LEAVE_DELAY_MS = 550;
const EDGE_HIDE_INITIAL_DELAY_MS = 1100;

const props = defineProps({
  hudState: { type: String, required: true },
  hudConfig: { type: Object, required: true },
  hudPos: { type: Object, required: true },
  hudKeysOpen: { type: Boolean, default: false },
  hudToast: { type: String, default: '' },
  hudToastAction: { type: String, default: '' },
  connectionState: { type: String, default: 'new' },
  connectionLost: { type: Boolean, default: false },
  negotiated: { type: Object, default: null },
  stats: { type: Object, required: true },
  streamQuality: { type: Object, default: () => ({ level: 'good', reason: '', value: 0 }) },
  awaitingPicture: { type: Boolean, default: false },
  adaptiveResState: { type: Object, required: true },
  liveBitrateMbps: { type: Number, default: 20 },
  liveScale: { type: Number, default: 1.0 },
  liveLogicalPreview: { type: Object, default: null },
  scaleUpdating: { type: Boolean, default: false },
  abrPulse: { type: Boolean, default: false },
  viewportScale: { type: Number, default: 1 },
  softKeyboardOpen: { type: Boolean, default: false },
  isFullscreen: { type: Boolean, default: false },
  isPointerLocked: { type: Boolean, default: false },
  form: { type: Object, required: true },
  serverConfig: { type: Object, required: true },
  fileDrawerOpen: { type: Boolean, default: false },
  activeFileUploads: { type: Number, default: 0 },
  isExactOneToOne: { type: Boolean, default: false },
  webglActive: { type: Boolean, default: false },
  customButtonsEnabled: { type: Boolean, default: false },
  customButtonsEditing: { type: Boolean, default: false },
  customButtonsState: { type: Object, default: null },
  openCustomDockIds: { type: Object, default: null },
  autoplayMuted: { type: Boolean, default: false },
  hasActiveMic: { type: Boolean, default: false },
  micMuted: { type: Boolean, default: false },
  showPerfOverlay: { type: Boolean, default: false },
  drawerOpen: { type: Boolean, default: false },
  hudCustomizerOpen: { type: Boolean, default: false },
  stickyMods: { type: Object, required: true },
  windowSize: { type: Object, required: true },
  windowResolution: { type: Object, default: null },
  canResizeActiveDisplay: { type: Boolean, default: true },
  isCoarsePointer: { type: Boolean, default: undefined },
  safeArea: { type: Object, default: null },
});

const emit = defineEmits([
  'run-toast-action',
  'set-hud-state',
  'save-hud-position',
  'open-hud-customizer',
  'reset-viewport-zoom',
  'toggle-soft-keyboard',
  'toggle-fullscreen',
  'toggle-pointer-lock',
  'sync-clipboard',
  'toggle-file-drawer',
  'toggle-scale-mode',
  'toggle-renderer',
  'toggle-audio-mute',
  'toggle-mic-mute',
  'volume-change',
  'update:liveBitrateMbps',
  'commit-live-bitrate',
  'toggle-live-abr',
  'toggle-live-adaptive-resolution',
  'apply-live-resolution',
  'fit-window-now',
  'select-live-scale',
  'toggle-touch-mode',
  'select-touch-mode',
  'toggle-hud-keys',
  'toggle-custom-buttons',
  'toggle-custom-buttons-edit',
  'select-custom-profile',
  'toggle-perf-overlay',
  'request-idr',
  'disconnect',
  'toggle-drawer',
  'hold-mouse',
  'toggle-sticky-mod',
  'tap-key',
  'hud-edge-hidden-change',
]);

const { t } = useI18n();

const hudRef = ref(null);
const trackRef = ref(null);
const popoversRef = ref(null);
const vkeysBarRef = ref(null);
const warnRef = ref(null);
const toastRef = ref(null);
const tipRef = ref(null);
const tipShiftX = ref(0);
const hudDragging = ref(false);
const hudHovering = ref(false);
const hudIdle = ref(false);
const edgeRevealed = ref(false);
const activePopover = ref(null); // null | 'more' | 'audio' | 'stream' | 'touchMode' | 'customButtons' | 'resolution'
const parentPopover = ref('');
const popoverOffsetX = ref(0);
const vkeysOffsetX = ref(0);
const warnOffsetX = ref(0);
const toastOffsetX = ref(0);
const measuredPopoverFlipUp = ref(false);
/** Room for a popover on either side of the toolbar, in CSS pixels. */
const popoverSpace = reactive({ above: 0, below: 0 });
const disconnectArmed = ref(false);
const localToast = ref('');
const trackFade = reactive({ left: false, right: false, scrollable: false });
let trackResizeObserver = null;

const isMacHost = computed(
  () => !props.serverConfig?.platform || isMacHostPlatform(props.serverConfig.platform)
);
const visibleCustomProfiles = computed(() =>
  getVisibleProfilesForPlatform(props.customButtonsState?.profiles || [], props.serverConfig?.platform || '')
);

let popoverAnchor = null;
let suppressStatusClick = false;
let hudDragSession = null;
let lastDragMovedAt = -Infinity;
let hudLongPressTimer = null;
let autoHideTimer = null;
let edgeHideTimer = null;
let disconnectArmTimer = null;
let localToastTimer = null;

const detectedCoarsePointer = ref(false);
const resolvedCoarsePointer = computed(() =>
  typeof props.isCoarsePointer === 'boolean' ? props.isCoarsePointer : detectedCoarsePointer.value
);

const { tip, hideTip, tipListeners } = useHudTooltip({
  getRoot: () => hudRef.value,
  isBlocked: () => Boolean(activePopover.value) || hudDragging.value || props.hudKeysOpen,
});

const tipStyle = computed(() => ({ left: `${Math.round(tip.x + tipShiftX.value)}px` }));

// Keep the tooltip inside the viewport once its real width is known.
watch(
  () => [tip.visible, tip.text, tip.x],
  () => {
    tipShiftX.value = 0;
    if (!tip.visible) return;
    nextTick(() => {
      const rect = tipRef.value?.getBoundingClientRect();
      if (!rect) return;
      if (rect.left < 8) tipShiftX.value = 8 - rect.left;
      else if (rect.right > window.innerWidth - 8) tipShiftX.value = window.innerWidth - 8 - rect.right;
    });
  }
);

const effectiveToast = computed(() => localToast.value || props.hudToast);

function showLocalToast(message, durationMs = 2500) {
  localToast.value = message;
  clearTimeout(localToastTimer);
  localToastTimer = setTimeout(() => {
    localToast.value = '';
  }, durationMs);
}

const formattedStats = computed(() => formatHudStats(props.stats, props.liveBitrateMbps));

const currentStreamResolution = computed(() => {
  const w = props.stats?.videoWidth || props.negotiated?.width || props.form?.customWidth || 1920;
  const h = props.stats?.videoHeight || props.negotiated?.height || props.form?.customHeight || 1080;
  return { width: w, height: h };
});

function onApplyLiveResolution(res) {
  wakeHudActivity();
  emit('apply-live-resolution', res);
  closePopover();
}

function triggerFitWindowNow() {
  wakeHudActivity();
  emit('fit-window-now');
  closePopover();
}

function onSelectLiveScale(scale) {
  wakeHudActivity();
  emit('select-live-scale', scale);
}

const hudResolutionLabel = computed(() => {
  const dim = formatResolution(
    props.stats.videoWidth || props.negotiated?.width || 0,
    props.stats.videoHeight || props.negotiated?.height || 0
  );
  if (!dim) return '';
  if (props.adaptiveResState.scaled && props.adaptiveResState.baseWidth > 0 && props.adaptiveResState.baseHeight > 0) {
    return `${dim} (↓${formatResolution(props.adaptiveResState.baseWidth, props.adaptiveResState.baseHeight)})`;
  }
  return dim;
});

const codecBadgeLabel = computed(() =>
  formatVideoProfileSummary(props.negotiated, { includeCodec: true, includeChroma: true })
);

const videoProfileFallback = computed(() => getVideoProfileFallbacks(props.form, props.negotiated));

const videoProfileFallbackNotice = computed(() =>
  videoProfileFallback.value.hasFallback
    ? t('play.video_profile_fallback_toast', {
        actual: videoProfileFallback.value.actualLabel,
        requested: videoProfileFallback.value.missing.join(' / '),
      })
    : ''
);

const activeStatsConfig = computed(() =>
  props.hudState === 'compact' ? props.hudConfig.compactStats || props.hudConfig.stats : props.hudConfig.stats
);

const hudHasVisibleStats = computed(() => {
  const mode = props.hudState === 'compact' ? 'compact' : 'expanded';
  if (!hasAnyVisibleStat(props.hudConfig, mode)) return false;
  const statsCfg = activeStatsConfig.value || {};
  return Boolean(
    (statsCfg.codec && props.negotiated?.codec) ||
      (statsCfg.resolution && hudResolutionLabel.value) ||
      statsCfg.fps ||
      statsCfg.bitrate ||
      statsCfg.rtt ||
      statsCfg.decode ||
      statsCfg.loss
  );
});

const barMode = computed(() => (props.hudState === 'compact' ? 'compact' : 'expanded'));

const hudActionState = computed(() => ({
  mode: barMode.value,
  form: props.form,
  autoplayMuted: props.autoplayMuted,
  volumeAdjustable: volumeAdjustable.value,
  serverConfig: props.serverConfig,
  activePopover: activePopover.value,
  resolutionLabel: hudResolutionLabel.value,
  isFullscreen: props.isFullscreen,
  isPointerLocked: props.isPointerLocked,
  isExactOneToOne: props.isExactOneToOne,
  isCoarsePointer: resolvedCoarsePointer.value,
  isTight: resolvedCoarsePointer.value || isNarrow.value,
  fileDrawerOpen: props.fileDrawerOpen,
  activeFileUploads: props.activeFileUploads,
  webglActive: props.webglActive,
  softKeyboardOpen: props.softKeyboardOpen,
  hudKeysOpen: props.hudKeysOpen,
  customButtonsEnabled: props.customButtonsEnabled,
  customButtonsEditing: props.customButtonsEditing,
  hasAnyOpenCustomDock: hasAnyOpenCustomDock.value,
  showPerfOverlay: props.showPerfOverlay,
  drawerOpen: props.drawerOpen,
  hudCustomizerOpen: props.hudCustomizerOpen,
  disconnectArmed: disconnectArmed.value,
  viewportScale: props.viewportScale,
}));

const actionLayout = computed(() => layoutHudActions(props.hudConfig, hudActionState.value));
const barActions = computed(() => actionLayout.value.bar);

const streamStatus = computed(() =>
  describeStreamStatus(props.connectionState, props.streamQuality, {
    shownStats: activeStatsConfig.value,
    awaitingPicture: props.awaitingPicture,
  })
);

/** "Smooth" is opt-in; a problem always speaks up as long as the user keeps any status visible. */
const statusText = computed(() => {
  const { labelKey, value, degraded } = streamStatus.value;
  const wanted = props.hudConfig.showStatusLabel || (degraded && props.hudConfig.showStatusDot);
  return wanted ? `${t(labelKey)}${value ? ` ${value}` : ''}` : '';
});

const isNarrow = computed(() => (props.windowSize?.width || 1280) <= 768);

/** On narrow screens a long stat list scrolls with the buttons; a single value stays pinned. */
const statsScroll = computed(
  () => isNarrow.value && Object.values(activeStatsConfig.value || {}).filter(Boolean).length > 1
);

const showStatusArea = computed(
  () =>
    props.hudConfig.showStatusDot || Boolean(statusText.value) || (hudHasVisibleStats.value && !statsScroll.value)
);

const statsProps = computed(() => ({
  config: activeStatsConfig.value,
  values: formattedStats.value,
  codecLabel: codecBadgeLabel.value,
  hasFallback: videoProfileFallback.value.hasFallback,
  resolutionLabel: hudResolutionLabel.value,
  showBitrateTarget: Boolean(props.hudConfig.showBitrateTarget),
  abrPulse: props.abrPulse,
  fpsDigits: String(Math.round(Number(props.negotiated?.fps) || 60)).length,
}));

const currentOrientation = computed(() =>
  getViewportOrientation(
    props.windowSize?.width || (typeof window !== 'undefined' ? window.innerWidth : 1280),
    props.windowSize?.height || (typeof window !== 'undefined' ? window.innerHeight : 720)
  )
);

const effectiveIconDock = computed(() => {
  if (props.hudState !== 'icon') return 'none';
  if (props.hudConfig.edgeAutoHide) return 'none';
  if (props.hudConfig.edgeDockIcon === false) return 'none';
  if (!props.hudPos.custom) return 'none';
  const oriDock = props.hudPos.orientations?.[currentOrientation.value]?.dock;
  const dock = oriDock || props.hudPos.dock || 'none';
  return ['left', 'right', 'top', 'bottom'].includes(dock) ? dock : 'none';
});

const effectiveAutoHideEdge = computed(() =>
  resolveHudAutoHideEdge(props.hudPos, {
    enabled: Boolean(props.hudConfig?.edgeAutoHide),
    orientation: currentOrientation.value,
  })
);

const hudWrapperStyle = computed(() => {
  const base = {
    '--hud-scale': String(props.hudConfig.scale),
    '--hud-opacity': String(props.hudConfig.opacity),
  };
  if (!props.hudPos.custom) return base;
  return {
    ...base,
    left: `${props.hudPos.x}px`,
    top: `${props.hudPos.y}px`,
    transform: 'none',
  };
});

const hudFlipUp = computed(() => {
  if (effectiveAutoHideEdge.value === 'bottom') return true;
  const h = props.windowSize?.height || (typeof window !== 'undefined' ? window.innerHeight : 720);
  return props.hudPos.custom && props.hudPos.y > h * 0.64;
});

const popoverFlipUp = computed(() => {
  if (hudFlipUp.value || measuredPopoverFlipUp.value) return true;
  const h = props.windowSize?.height || (typeof window !== 'undefined' ? window.innerHeight : 720);
  return Boolean(props.hudPos.custom && props.hudPos.y > h * 0.56);
});

const popoverAnchorStyle = computed(() => {
  const space = popoverFlipUp.value ? popoverSpace.above : popoverSpace.below;
  return {
    '--pop-offset-x': `${Math.round(popoverOffsetX.value)}px`,
    ...(space > 0 ? { '--pop-max-height': `${Math.floor(space)}px` } : null),
  };
});

const vkeysOffsetStyle = computed(() =>
  vkeysOffsetX.value ? { transform: `translateX(${Math.round(vkeysOffsetX.value)}px)` } : null
);
const warnOffsetStyle = computed(() =>
  warnOffsetX.value ? { transform: `translateX(${Math.round(warnOffsetX.value)}px)` } : null
);
const toastOffsetStyle = computed(() =>
  toastOffsetX.value ? { transform: `translateX(${Math.round(toastOffsetX.value)}px)` } : null
);

const statusDotClass = computed(() => `dot-${streamStatus.value.tone}`);

function getSafeAreaInsets() {
  if (props.safeArea && typeof props.safeArea === 'object') {
    return props.safeArea;
  }
  return { top: 0, right: 0, bottom: 0, left: 0 };
}

/* ---------- Auto-Hide / Edge Auto-Hide / Idle Fade ---------- */

function shouldPauseAutoHide() {
  return (
    hudDragging.value ||
    hudHovering.value ||
    Boolean(activePopover.value) ||
    props.drawerOpen ||
    props.hudCustomizerOpen ||
    props.fileDrawerOpen ||
    props.hudKeysOpen ||
    disconnectArmed.value ||
    props.connectionState !== 'connected'
  );
}

function shouldPauseEdgeHide({ ignoreHover = false } = {}) {
  return (
    hudDragging.value ||
    (!ignoreHover && hudHovering.value) ||
    Boolean(activePopover.value) ||
    props.drawerOpen ||
    props.hudCustomizerOpen ||
    props.fileDrawerOpen ||
    props.hudKeysOpen ||
    disconnectArmed.value ||
    Boolean(effectiveToast.value) ||
    props.connectionState !== 'connected'
  );
}

const isEdgeHidden = computed(
  () => effectiveAutoHideEdge.value !== 'none' && !edgeRevealed.value && !shouldPauseEdgeHide()
);

function clearEdgeHideTimer() {
  if (edgeHideTimer) {
    clearTimeout(edgeHideTimer);
    edgeHideTimer = null;
  }
}

function scheduleEdgeHide(delayMs = EDGE_HIDE_LEAVE_DELAY_MS) {
  clearEdgeHideTimer();
  if (effectiveAutoHideEdge.value === 'none') return;
  if (shouldPauseEdgeHide()) return;
  edgeHideTimer = setTimeout(() => {
    edgeHideTimer = null;
    if (effectiveAutoHideEdge.value === 'none' || shouldPauseEdgeHide()) return;
    edgeRevealed.value = false;
  }, delayMs);
}

function revealFromEdge() {
  clearEdgeHideTimer();
  hudIdle.value = false;
  edgeRevealed.value = true;
}

function onEdgeHandlePointerEnter(e) {
  if (e?.pointerType === 'touch') return;
  hudHovering.value = true;
  revealFromEdge();
}

function onEdgeHandlePointerDown() {
  // Handled on click for touch to avoid sliding a toolbar button under an active tap
}

function onEdgeHandleClick() {
  revealFromEdge();
}

function clearAutoHideTimer() {
  if (autoHideTimer) {
    clearTimeout(autoHideTimer);
    autoHideTimer = null;
  }
}

function scheduleAutoHide() {
  clearAutoHideTimer();
  const sec = Number(props.hudConfig?.autoHideSec) || 0;
  if (sec <= 0 || shouldPauseAutoHide()) {
    hudIdle.value = false;
    return;
  }
  autoHideTimer = setTimeout(() => {
    autoHideTimer = null;
    if (shouldPauseAutoHide()) return;
    hudIdle.value = true;
    if (props.hudState === 'expanded') {
      emit('set-hud-state', 'compact', { persist: false });
    }
    if (effectiveAutoHideEdge.value !== 'none') {
      edgeRevealed.value = false;
    }
  }, sec * 1000);
}

function wakeHudActivity() {
  hudIdle.value = false;
  if (effectiveAutoHideEdge.value !== 'none') {
    clearEdgeHideTimer();
    edgeRevealed.value = true;
  }
  scheduleAutoHide();
}

function onHudPointerEnter(e) {
  if (e?.pointerType === 'touch') return;
  hudHovering.value = true;
  hudIdle.value = false;
  clearAutoHideTimer();
  clearEdgeHideTimer();
  if (effectiveAutoHideEdge.value !== 'none') {
    edgeRevealed.value = true;
  }
}

function onHudPointerLeave(e) {
  if (e?.pointerType === 'touch') return;
  hudHovering.value = false;
  scheduleAutoHide();
  scheduleEdgeHide(EDGE_HIDE_LEAVE_DELAY_MS);
}

watch(
  () => props.hudConfig?.edgeAutoHide,
  (enabled) => {
    if (enabled) {
      edgeRevealed.value = true;
      if (props.hudPos.custom && effectiveAutoHideEdge.value === 'none' && hudRef.value) {
        const rect = hudRef.value.getBoundingClientRect();
        const vw = window.innerWidth;
        const vh = window.innerHeight;
        const ori = getViewportOrientation(vw, vh);
        const snapped = snapHudPositionToNearestEdge({
          x: props.hudPos.x,
          y: props.hudPos.y,
          width: rect.width,
          height: rect.height,
          viewportWidth: vw,
          viewportHeight: vh,
          safeArea: getSafeAreaInsets(),
          pad: 6,
          dockEdges: ['top', 'left', 'right', 'bottom'],
        });
        if (!props.hudPos.orientations || typeof props.hudPos.orientations !== 'object') {
          props.hudPos.orientations = {};
        }
        props.hudPos.custom = true;
        props.hudPos.x = snapped.x;
        props.hudPos.y = snapped.y;
        props.hudPos.rx = snapped.rx;
        props.hudPos.ry = snapped.ry;
        props.hudPos.dock = snapped.dock;
        props.hudPos.orientations[ori] = {
          custom: true,
          rx: snapped.rx,
          ry: snapped.ry,
          dock: snapped.dock,
        };
        emit('save-hud-position', {
          orientation: ori,
          ...snapped,
        });
      }
      nextTick(() => applyResolvedPosition({ applyDock: true }));
      scheduleEdgeHide(EDGE_HIDE_INITIAL_DELAY_MS);
    } else {
      clearEdgeHideTimer();
      edgeRevealed.value = false;
      nextTick(() => clampPosition());
    }
  }
);

let prevEdgeHidePaused = false;
watch(
  [
    effectiveAutoHideEdge,
    () => props.drawerOpen,
    () => props.hudCustomizerOpen,
    () => props.fileDrawerOpen,
    () => props.hudKeysOpen,
    () => props.connectionState,
    activePopover,
    hudDragging,
    disconnectArmed,
    effectiveToast,
  ],
  () => {
    const edge = effectiveAutoHideEdge.value;
    if (edge === 'none') {
      prevEdgeHidePaused = false;
      clearEdgeHideTimer();
      return;
    }
    const paused = shouldPauseEdgeHide();
    if (paused) {
      prevEdgeHidePaused = true;
      clearEdgeHideTimer();
      edgeRevealed.value = true;
      return;
    }
    const justUnpaused = prevEdgeHidePaused;
    prevEdgeHidePaused = false;
    if (edgeRevealed.value && (justUnpaused || !resolvedCoarsePointer.value)) {
      scheduleEdgeHide(justUnpaused ? EDGE_HIDE_INITIAL_DELAY_MS : EDGE_HIDE_LEAVE_DELAY_MS);
    }
  },
  { immediate: true }
);

watch(
  [
    () => props.hudConfig?.autoHideSec,
    () => props.hudState,
    () => props.drawerOpen,
    () => props.hudCustomizerOpen,
    () => props.fileDrawerOpen,
    () => props.hudKeysOpen,
    () => props.connectionState,
    activePopover,
    hudDragging,
    disconnectArmed,
  ],
  () => {
    if (shouldPauseAutoHide()) {
      hudIdle.value = false;
      clearAutoHideTimer();
    } else {
      scheduleAutoHide();
    }
  },
  { immediate: true }
);

/* ---------- Inline Mini-Popovers ---------- */

function closePopover() {
  if (!activePopover.value) return;
  activePopover.value = null;
  popoverOffsetX.value = 0;
  measuredPopoverFlipUp.value = false;
}

/** Pick the side to open on and how tall the popover may get before it scrolls. */
function measurePopoverSpace() {
  if (!hudRef.value || typeof window === 'undefined') return;
  const rect = hudRef.value.getBoundingClientRect();
  const sa = getSafeAreaInsets();
  const gap = 6 + 8; // offset from the toolbar + screen margin
  measuredPopoverFlipUp.value = rect.bottom > window.innerHeight * 0.6;
  popoverSpace.above = rect.top - gap - (sa.top || 0);
  popoverSpace.below = window.innerHeight - rect.bottom - gap - (sa.bottom || 0);
}

function computePopoverOffset(anchorEl) {
  if (!anchorEl || !hudRef.value || typeof window === 'undefined') {
    popoverOffsetX.value = 0;
    return;
  }
  measurePopoverSpace();
  const wrapperRect = hudRef.value.getBoundingClientRect();
  const anchorRect = anchorEl.getBoundingClientRect();
  const wrapperCenterX = wrapperRect.left + wrapperRect.width / 2;
  const anchorCenterX = anchorRect.left + anchorRect.width / 2;
  const desiredOffset = anchorCenterX - wrapperCenterX;
  const popWidth = popoversRef.value?.getEl?.()?.offsetWidth || 248;
  const halfPop = popWidth / 2;
  const sa = getSafeAreaInsets();
  const minCenter = 8 + (sa.left || 0) + halfPop;
  const maxCenter = window.innerWidth - 8 - (sa.right || 0) - halfPop;
  const clampedCenter =
    minCenter > maxCenter
      ? (8 + (sa.left || 0) + (window.innerWidth - 8 - (sa.right || 0))) / 2
      : Math.max(minCenter, Math.min(maxCenter, wrapperCenterX + desiredOffset));
  popoverOffsetX.value = clampedCenter - wrapperCenterX;
}

function computeClampedAttachmentOffset(el, wrapperCenterX) {
  if (!el || typeof window === 'undefined') return 0;
  const w = el.offsetWidth;
  if (!w) return 0;
  const sa = getSafeAreaInsets();
  const padLeft = 8 + (sa.left || 0);
  const padRight = 8 + (sa.right || 0);
  const half = w / 2;
  const minCenter = padLeft + half;
  const maxCenter = window.innerWidth - padRight - half;
  const targetCenter =
    minCenter > maxCenter
      ? (padLeft + (window.innerWidth - padRight)) / 2
      : Math.max(minCenter, Math.min(maxCenter, wrapperCenterX));
  return Math.round(targetCenter - wrapperCenterX);
}

function updateAttachmentOffsets() {
  if (!hudRef.value || typeof window === 'undefined') {
    vkeysOffsetX.value = 0;
    warnOffsetX.value = 0;
    toastOffsetX.value = 0;
    return;
  }
  const wrapperRect = hudRef.value.getBoundingClientRect();
  const wrapperCenterX = wrapperRect.left + wrapperRect.width / 2;
  vkeysOffsetX.value = computeClampedAttachmentOffset(vkeysBarRef.value, wrapperCenterX);
  warnOffsetX.value = computeClampedAttachmentOffset(warnRef.value, wrapperCenterX);
  toastOffsetX.value = computeClampedAttachmentOffset(toastRef.value, wrapperCenterX);
  if (activePopover.value) measurePopoverSpace();
}

function togglePopover(kind, anchorEl) {
  wakeHudActivity();
  cancelDisconnectArm();
  if (activePopover.value === kind) {
    closePopover();
    return;
  }
  measurePopoverSpace();
  parentPopover.value = '';
  popoverAnchor = anchorEl;
  hideTip();
  const viaKeyboard = Boolean(hudRef.value?.contains(document.activeElement));
  activePopover.value = kind;
  nextTick(() => {
    computePopoverOffset(anchorEl);
    if (viaKeyboard) focusFirstControl(popoversRef.value?.getEl?.());
  });
}

/** Close from the keyboard and put focus back where the popover was opened. */
function dismissPopover() {
  const el = popoversRef.value?.getEl?.();
  const returnFocus = Boolean(el?.contains(document.activeElement));
  const anchor = popoverAnchor;
  closePopover();
  if (!returnFocus || !anchor) return;
  if (anchor.matches?.('button')) anchor.focus({ preventScroll: true });
  else focusFirstControl(anchor);
}

/** Move between popovers in place, remembering where Back should lead. */
function switchPopover(kind) {
  wakeHudActivity();
  const viaKeyboard = Boolean(popoversRef.value?.getEl?.()?.contains(document.activeElement));
  parentPopover.value = kind === parentPopover.value ? '' : activePopover.value || '';
  activePopover.value = kind;
  nextTick(() => {
    computePopoverOffset(popoverAnchor);
    if (viaKeyboard) focusFirstControl(popoversRef.value?.getEl?.());
  });
}

function onStatsTriggerClick(e) {
  if (suppressStatusClick) {
    suppressStatusClick = false;
    return;
  }
  togglePopover('stream', e.currentTarget);
}

function selectTouchMode(mode) {
  props.form.touchMode = mode;
  emit('select-touch-mode', mode);
  if (mode !== 'trackpad') {
    closePopover();
  }
}

function onEnterCustomButtonsEdit() {
  closePopover();
  emit('toggle-custom-buttons-edit');
}

const hasAnyOpenCustomDock = computed(() => {
  const st = props.customButtonsState;
  const prof = st?.profiles?.find((p) => p.id === st.activeProfileId) || st?.profiles?.[0];
  return Array.isArray(prof?.docks) && prof.docks.some((d) => Boolean(props.openCustomDockIds?.has(d.id)));
});

function onCustomButtonsDockClick(anchorEl) {
  wakeHudActivity();
  cancelDisconnectArm();
  const st = props.customButtonsState;
  const activeProf = st?.profiles?.find((p) => p.id === st.activeProfileId) || st?.profiles?.[0];
  const docks = Array.isArray(activeProf?.docks) ? activeProf.docks : [];
  if (!props.customButtonsEnabled) {
    closePopover();
    emit('toggle-custom-buttons');
    if (st && docks.length > 0 && props.openCustomDockIds) {
      st.collapsed = false;
      for (const dock of docks) {
        props.openCustomDockIds.add(dock.id);
      }
    }
    return;
  }
  if (st && docks.length > 0 && props.openCustomDockIds) {
    closePopover();
    if (hasAnyOpenCustomDock.value) {
      for (const dock of docks) {
        props.openCustomDockIds.delete(dock.id);
      }
    } else {
      st.collapsed = false;
      for (const dock of docks) {
        props.openCustomDockIds.add(dock.id);
      }
    }
    return;
  }
  if (st) {
    closePopover();
    st.collapsed = !st.collapsed;
    return;
  }
  togglePopover('customButtons', anchorEl);
}

/** Actions that simply forward one event to the app shell. */
const HUD_ACTION_EVENTS = {
  fullscreen: ['toggle-fullscreen'],
  pointerLock: ['toggle-pointer-lock'],
  clipboard: ['sync-clipboard'],
  fileTransfer: ['toggle-file-drawer'],
  scaleMode: ['toggle-scale-mode'],
  renderer: ['toggle-renderer'],
  muteAudio: ['toggle-audio-mute'],
  softKeyboard: ['toggle-soft-keyboard'],
  vkeys: ['toggle-hud-keys'],
  customButtons: ['toggle-custom-buttons'],
  customButtonsEdit: ['toggle-custom-buttons-edit'],
  perfOverlay: ['toggle-perf-overlay'],
  idr: ['request-idr'],
  resetZoom: ['reset-viewport-zoom'],
  settings: ['toggle-drawer'],
  minimize: ['set-hud-state', 'icon'],
  expand: ['set-hud-state', 'expanded'],
  collapse: ['set-hud-state', 'compact'],
};

/**
 * @param {string} id
 * @param {{ anchor?: HTMLElement | null, pointerType?: string }} [source]
 */
function runHudAction(id, { anchor = null, pointerType = 'mouse' } = {}) {
  if (id === 'disconnect') {
    onDisconnectClick(pointerType);
    return;
  }
  if (id === 'customButtonsDock') {
    onCustomButtonsDockClick(anchor);
    return;
  }
  const event = HUD_ACTION_EVENTS[id];
  if (!event) return;
  wakeHudActivity();
  cancelDisconnectArm();
  closePopover();
  const [name, ...args] = event;
  emit(/** @type {any} */ (name), ...args);
}

/* ---------- Disconnect Safety Guard ---------- */

function cancelDisconnectArm() {
  if (disconnectArmTimer) {
    clearTimeout(disconnectArmTimer);
    disconnectArmTimer = null;
  }
  disconnectArmed.value = false;
}

function onDisconnectClick(pointerType) {
  wakeHudActivity();
  closePopover();
  const requireDoubleTap = resolvedCoarsePointer.value || pointerType === 'touch';
  if (!requireDoubleTap) {
    emit('disconnect');
    return;
  }
  if (disconnectArmed.value) {
    cancelDisconnectArm();
    localToast.value = '';
    emit('disconnect');
    return;
  }
  disconnectArmed.value = true;
  showLocalToast(t('play.disconnect_confirm_tap'), 2500);
  clearTimeout(disconnectArmTimer);
  disconnectArmTimer = setTimeout(() => {
    disconnectArmTimer = null;
    disconnectArmed.value = false;
  }, 2500);
}

/* ---------- Global Close Listeners for Popover ---------- */

function onWindowPopoverPointerDown(e) {
  const inHud = Boolean(hudRef.value && e.target instanceof Node && hudRef.value.contains(e.target));
  if (inHud) {
    return;
  }
  if (activePopover.value) {
    closePopover();
  }
  if (disconnectArmed.value) {
    cancelDisconnectArm();
  }
  if (effectiveAutoHideEdge.value !== 'none' && edgeRevealed.value && !shouldPauseEdgeHide({ ignoreHover: true })) {
    clearEdgeHideTimer();
    hudHovering.value = false;
    edgeRevealed.value = false;
  }
}

useEscapeKey(
  () => Boolean(activePopover.value),
  dismissPopover
);

watch(
  [() => props.hudState, () => props.drawerOpen, () => props.hudCustomizerOpen],
  ([state, drawer, customizer]) => {
    if (state === 'icon' || drawer || customizer) {
      closePopover();
    }
  }
);

/* ---------- Scroll Edge Fade for Narrow Single-Row Pill ---------- */

function updateTrackFade() {
  const el = trackRef.value;
  if (!el) {
    trackFade.scrollable = false;
    trackFade.left = false;
    trackFade.right = false;
    return;
  }
  const maxScroll = el.scrollWidth - el.clientWidth;
  if (maxScroll <= 4) {
    trackFade.scrollable = false;
    trackFade.left = false;
    trackFade.right = false;
    return;
  }
  trackFade.scrollable = true;
  trackFade.left = el.scrollLeft > 4;
  trackFade.right = el.scrollLeft < maxScroll - 4;
}

watch(
  [
    barActions,
    hudHasVisibleStats,
    () => props.hudState,
    () => props.windowSize?.width,
    () => props.windowSize?.height,
    () => props.hudConfig?.scale,
    () => props.customButtonsEnabled,
    () => props.customButtonsEditing,
    () => props.viewportScale,
  ],
  () => {
    nextTick(() => {
      updateTrackFade();
      updateAttachmentOffsets();
    });
  }
);

watch(
  [
    () => props.hudPos.x,
    () => props.hudPos.y,
    () => props.hudPos.custom,
    () => props.hudKeysOpen,
    effectiveToast,
    () => props.connectionState,
    () => props.connectionLost,
  ],
  () => {
    nextTick(updateAttachmentOffsets);
  }
);

watch(trackRef, (el) => {
  if (trackResizeObserver) {
    trackResizeObserver.disconnect();
    trackResizeObserver = null;
  }
  if (el && typeof ResizeObserver !== 'undefined') {
    trackResizeObserver = new ResizeObserver(() => {
      updateTrackFade();
    });
    trackResizeObserver.observe(el);
  }
  nextTick(updateTrackFade);
});

/* ---------- Orientation-Aware Normalized Positioning & Drag ---------- */

/**
 * @param {{ applyDock?: boolean }} [options]
 */
function applyResolvedPosition({ applyDock = undefined } = {}) {
  if (!hudRef.value) return;
  const rect = hudRef.value.getBoundingClientRect();
  if (!rect.width && !rect.height) return;
  const vw = window.innerWidth;
  const vh = window.innerHeight;
  const safeArea = getSafeAreaInsets();
  const ori = getViewportOrientation(vw, vh);

  const hasOriMap = Boolean(props.hudPos.orientations && typeof props.hudPos.orientations === 'object');
  const oriEntry = hasOriMap ? props.hudPos.orientations[ori] : null;

  if (hasOriMap && (!oriEntry || !oriEntry.custom)) {
    props.hudPos.custom = false;
    props.hudPos.dock = 'none';
    return;
  }

  if (!props.hudPos.custom && !oriEntry?.custom) return;

  const resolved = resolveHudPixelPosition(props.hudPos, {
    viewportWidth: vw,
    viewportHeight: vh,
    width: rect.width,
    height: rect.height,
    safeArea,
    pad: 6,
    orientation: ori,
    applyEdgeDock:
      typeof applyDock === 'boolean'
        ? applyDock
        : (props.hudState === 'icon' && props.hudConfig.edgeDockIcon !== false) ||
          Boolean(props.hudConfig?.edgeAutoHide),
  });

  props.hudPos.custom = resolved.custom;
  props.hudPos.x = resolved.x;
  props.hudPos.y = resolved.y;
  props.hudPos.rx = resolved.rx;
  props.hudPos.ry = resolved.ry;
  props.hudPos.dock = resolved.dock;
  nextTick(updateAttachmentOffsets);
}

function clampPosition() {
  if (!hudRef.value) return;
  const rect = hudRef.value.getBoundingClientRect();
  if (!rect.width && !rect.height) return;

  if (
    props.hudPos.orientations ||
    (props.hudPos.custom && typeof props.hudPos.rx === 'number' && typeof props.hudPos.ry === 'number')
  ) {
    applyResolvedPosition();
    return;
  }

  if (!props.hudPos.custom) {
    updateAttachmentOffsets();
    return;
  }
  const clamped = clampHudRectPosition({
    x: props.hudPos.x,
    y: props.hudPos.y,
    width: rect.width,
    height: rect.height,
    viewportWidth: window.innerWidth,
    viewportHeight: window.innerHeight,
    pad: 6,
    safeArea: getSafeAreaInsets(),
  });
  props.hudPos.x = clamped.x;
  props.hudPos.y = clamped.y;
  nextTick(updateAttachmentOffsets);
}

watch(
  [currentOrientation, () => props.hudState, () => props.hudConfig?.edgeDockIcon, () => props.hudConfig?.edgeAutoHide],
  () => {
    nextTick(() => {
      clampPosition();
      updateTrackFade();
    });
  }
);

watch(
  () => props.hudPos.custom,
  (isCustom) => {
    if (!isCustom) {
      props.hudPos.dock = 'none';
      if (props.hudPos.orientations) {
        delete props.hudPos.orientations[currentOrientation.value];
      }
    }
  }
);

function clearHudLongPress() {
  if (hudLongPressTimer) {
    clearTimeout(hudLongPressTimer);
    hudLongPressTimer = null;
  }
}

function detachHudDragListeners() {
  window.removeEventListener('pointermove', onHudWindowPointerMove);
  window.removeEventListener('pointerup', onHudWindowPointerUp);
  window.removeEventListener('pointercancel', onHudWindowPointerUp);
}

function onHudPointerDown(e, isIconMode) {
  wakeHudActivity();
  if (hudDragSession) return;
  if (e.pointerType === 'mouse' && e.button !== 0) return;

  const targetEl = e.target instanceof Element ? e.target : null;
  suppressStatusClick = false;
  // The whole toolbar is the drag handle: moving drags it, releasing in place still clicks the button.
  const onAction = !isIconMode && Boolean(targetEl?.closest('button:not(.play-hud-status)'));
  // While the track can scroll, sideways swipes on it scroll; vertical ones move the toolbar.
  const sharesSwipe =
    !isIconMode &&
    e.pointerType !== 'mouse' &&
    trackFade.scrollable &&
    Boolean(targetEl?.closest('.play-hud-track'));

  const wrapperEl = hudRef.value;
  if (!wrapperEl) return;

  e.preventDefault();
  const rect = wrapperEl.getBoundingClientRect();
  hudDragSession = {
    pointerId: e.pointerId,
    isIconMode,
    onAction,
    sharesSwipe,
    popoverAtStart: activePopover.value,
    startX: e.clientX,
    startY: e.clientY,
    origX: rect.left,
    origY: rect.top,
    width: rect.width,
    height: rect.height,
    moved: false,
    longPressed: false,
  };

  // Touch-friendly long-press (~520ms without dragging) opens HUD customizer
  // Action buttons have their own long-press.
  clearHudLongPress();
  if (!onAction) {
    hudLongPressTimer = setTimeout(() => {
      hudLongPressTimer = null;
      if (hudDragSession && !hudDragSession.moved) {
        hudDragSession.longPressed = true;
        suppressStatusClick = true;
        hudDragSession = null;
        hudDragging.value = false;
        detachHudDragListeners();
        closePopover();
        emit('open-hud-customizer');
      }
    }, 520);
  }

  window.addEventListener('pointermove', onHudWindowPointerMove);
  window.addEventListener('pointerup', onHudWindowPointerUp);
  window.addEventListener('pointercancel', onHudWindowPointerUp);
}

/** Releasing a drag over a button must not press it. */
function onPillClickCapture(e) {
  if (performance.now() - lastDragMovedAt >= 220) return;
  e.preventDefault();
  e.stopPropagation();
}

function onHudWindowPointerMove(e) {
  if (!hudDragSession || hudDragSession.pointerId !== e.pointerId) return;
  if (props.hudConfig?.lockPosition) return;
  const dx = e.clientX - hudDragSession.startX;
  const dy = e.clientY - hudDragSession.startY;
  if (!hudDragSession.moved) {
    if (Math.hypot(dx, dy) < 6) return;
    clearHudLongPress();
    const openedMenu =
      hudDragSession.onAction && activePopover.value && activePopover.value !== hudDragSession.popoverAtStart;
    if (openedMenu || (hudDragSession.sharesSwipe && Math.abs(dx) >= Math.abs(dy))) {
      hudDragSession = null;
      detachHudDragListeners();
      return;
    }
    closePopover();
    hudDragSession.moved = true;
    hudDragging.value = true;
    props.hudPos.custom = true;
    props.hudPos.dock = 'none';
  }
  const clamped = clampHudRectPosition({
    x: hudDragSession.origX + dx,
    y: hudDragSession.origY + dy,
    width: hudDragSession.width,
    height: hudDragSession.height,
    viewportWidth: window.innerWidth,
    viewportHeight: window.innerHeight,
    pad: 6,
    safeArea: getSafeAreaInsets(),
  });
  props.hudPos.x = clamped.x;
  props.hudPos.y = clamped.y;
}

function onHudWindowPointerUp(e) {
  if (!hudDragSession || hudDragSession.pointerId !== e.pointerId) return;
  clearHudLongPress();
  const drag = hudDragSession;
  hudDragSession = null;
  hudDragging.value = false;
  detachHudDragListeners();

  if (drag.longPressed) return;

  if (drag.moved) {
    lastDragMovedAt = performance.now();
    const vw = window.innerWidth;
    const vh = window.innerHeight;
    const ori = getViewportOrientation(vw, vh);
    const edgeAutoHideEnabled = Boolean(props.hudConfig?.edgeAutoHide);
    const allowEdgeDock = edgeAutoHideEnabled || (drag.isIconMode && props.hudConfig.edgeDockIcon !== false);
    const normalized = computeNormalizedHudPosition({
      x: props.hudPos.x,
      y: props.hudPos.y,
      width: drag.width,
      height: drag.height,
      viewportWidth: vw,
      viewportHeight: vh,
      safeArea: getSafeAreaInsets(),
      pad: 6,
      allowEdgeDock,
      edgeSnapThreshold: edgeAutoHideEnabled ? 32 : 24,
      dockEdges: edgeAutoHideEnabled ? ['left', 'right', 'top', 'bottom'] : ['left', 'right', 'top'],
    });
    if (!props.hudPos.orientations || typeof props.hudPos.orientations !== 'object') {
      props.hudPos.orientations = {};
    }
    props.hudPos.custom = true;
    props.hudPos.x = normalized.x;
    props.hudPos.y = normalized.y;
    props.hudPos.rx = normalized.rx;
    props.hudPos.ry = normalized.ry;
    props.hudPos.dock = normalized.dock;
    props.hudPos.orientations[ori] = {
      custom: true,
      rx: normalized.rx,
      ry: normalized.ry,
      dock: normalized.dock,
    };
    emit('save-hud-position', {
      orientation: ori,
      ...normalized,
    });
    // Re-align after edge-dock morphs icon width/height or docks bar flush to edge
    if (normalized.dock !== 'none') {
      nextTick(() => applyResolvedPosition({ applyDock: true }));
      if (edgeAutoHideEnabled) {
        edgeRevealed.value = true;
        scheduleEdgeHide(EDGE_HIDE_INITIAL_DELAY_MS);
      }
    }
  } else if (drag.isIconMode && e.type !== 'pointercancel') {
    emit('set-hud-state', 'restore');
  }
}

function getRect() {
  return hudRef.value?.getBoundingClientRect() || null;
}

function containsNode(node) {
  return Boolean(hudRef.value && node instanceof Node && hudRef.value.contains(node));
}

onMounted(() => {
  probeVolumeSupport();
  if (typeof window !== 'undefined' && window.matchMedia) {
    detectedCoarsePointer.value = window.matchMedia('(pointer: coarse)').matches;
  }
  window.addEventListener('pointerdown', onWindowPopoverPointerDown, { capture: true });
  nextTick(() => {
    clampPosition();
    updateTrackFade();
    updateAttachmentOffsets();
    if (effectiveAutoHideEdge.value !== 'none') {
      edgeRevealed.value = true;
      scheduleEdgeHide(EDGE_HIDE_INITIAL_DELAY_MS);
    }
  });
});

onBeforeUnmount(() => {
  if (trackResizeObserver) {
    trackResizeObserver.disconnect();
    trackResizeObserver = null;
  }
  clearAutoHideTimer();
  clearEdgeHideTimer();
  clearHudLongPress();
  cancelDisconnectArm();
  clearTimeout(localToastTimer);
  detachHudDragListeners();
  window.removeEventListener('pointerdown', onWindowPopoverPointerDown, { capture: true });
  hudDragSession = null;
  hudDragging.value = false;
});

defineExpose({
  containsNode,
  getRect,
  clampPosition,
  closePopover,
});

watch(
  isEdgeHidden,
  (hidden) => {
    emit('hud-edge-hidden-change', Boolean(hidden));
  },
  { immediate: true }
);
</script>

<style scoped>
.play-hud-wrapper {
  position: fixed;
  top: max(8px, env(safe-area-inset-top));
  left: 50%;
  transform: translateX(-50%);
  z-index: var(--play-z-hud);
  display: flex;
  flex-direction: column;
  align-items: center;
  gap: 6px;
  width: max-content;
  max-width: calc(100vw - 16px - env(safe-area-inset-left) - env(safe-area-inset-right));
  box-sizing: border-box;
  pointer-events: none;
  contain: layout style;
}

.play-hud-wrapper.play-hud-autohide-top:not(.play-hud-wrapper-custom) {
  top: env(safe-area-inset-top, 0px);
}

/* ---------- Edge Auto-Hide Stage & Peek Handle ---------- */

.play-hud-stage {
  position: relative;
  z-index: 1;
  display: inline-flex;
  align-items: center;
  justify-content: center;
  max-width: 100%;
  min-width: 0;
  box-sizing: border-box;
  transition: transform 220ms cubic-bezier(0.22, 1, 0.36, 1), opacity 190ms ease;
}

.play-hud-wrapper-dragging .play-hud-stage {
  transform: none !important;
  transition: none !important;
}

.play-hud-autohide-top:not(.play-hud-edge-hidden) .play-hud-stage:not(.play-hud-stage-docked-icon) {
  transform: translateY(6px);
}

.play-hud-autohide-bottom:not(.play-hud-edge-hidden) .play-hud-stage:not(.play-hud-stage-docked-icon) {
  transform: translateY(-6px);
}

.play-hud-autohide-left:not(.play-hud-edge-hidden) .play-hud-stage:not(.play-hud-stage-docked-icon) {
  transform: translateX(6px);
}

.play-hud-autohide-right:not(.play-hud-edge-hidden) .play-hud-stage:not(.play-hud-stage-docked-icon) {
  transform: translateX(-6px);
}

.play-hud-edge-hidden .play-hud-stage {
  opacity: 0;
  visibility: hidden;
  pointer-events: none;
}

.play-hud-edge-hidden .play-hud-stage .play-hud-pill,
.play-hud-edge-hidden .play-hud-stage .play-hud-icon-btn {
  pointer-events: none;
}

.play-hud-edge-hidden.play-hud-autohide-top .play-hud-stage {
  transform: translateY(calc(-100% - 14px));
}

.play-hud-edge-hidden.play-hud-autohide-bottom .play-hud-stage {
  transform: translateY(calc(100% + 14px));
}

.play-hud-edge-hidden.play-hud-autohide-left .play-hud-stage {
  transform: translateX(calc(-100% - 14px));
}

.play-hud-edge-hidden.play-hud-autohide-right .play-hud-stage {
  transform: translateX(calc(100% + 14px));
}

.play-hud-edge-handle {
  position: absolute;
  z-index: 0;
  display: inline-flex;
  align-items: center;
  justify-content: center;
  padding: 0;
  margin: 0;
  border: none;
  background: transparent;
  cursor: pointer;
  pointer-events: auto;
  touch-action: manipulation;
  opacity: 0;
  transition: opacity 200ms ease;
}

.play-hud-edge-handle-visible {
  z-index: 2;
  opacity: 1;
}

.play-hud-edge-handle-top {
  top: 0;
  left: 50%;
  transform: translateX(-50%);
  width: min(100%, 116px);
  height: 16px;
  align-items: flex-start;
  padding-top: 3px;
}

.play-hud-edge-handle-top.play-hud-edge-handle-visible {
  width: 116px;
  height: 18px;
}

.play-hud-edge-handle-top.play-hud-edge-handle-icon.play-hud-edge-handle-visible {
  width: 72px;
}

.play-hud-edge-handle-bottom {
  bottom: 0;
  left: 50%;
  transform: translateX(-50%);
  width: min(100%, 116px);
  height: 16px;
  align-items: flex-end;
  padding-bottom: 3px;
}

.play-hud-edge-handle-bottom.play-hud-edge-handle-visible {
  width: 116px;
  height: 18px;
}

.play-hud-edge-handle-bottom.play-hud-edge-handle-icon.play-hud-edge-handle-visible {
  width: 72px;
}

.play-hud-edge-handle-left {
  left: 0;
  top: 50%;
  transform: translateY(-50%);
  width: 16px;
  height: min(100%, 96px);
  justify-content: flex-start;
  padding-left: 3px;
}

.play-hud-edge-handle-left.play-hud-edge-handle-visible {
  width: 18px;
  height: 96px;
}

.play-hud-edge-handle-left.play-hud-edge-handle-icon.play-hud-edge-handle-visible {
  height: 68px;
}

.play-hud-edge-handle-right {
  right: 0;
  top: 50%;
  transform: translateY(-50%);
  width: 16px;
  height: min(100%, 96px);
  justify-content: flex-end;
  padding-right: 3px;
}

.play-hud-edge-handle-right.play-hud-edge-handle-visible {
  width: 18px;
  height: 96px;
}

.play-hud-edge-handle-right.play-hud-edge-handle-icon.play-hud-edge-handle-visible {
  height: 68px;
}

.play-hud-edge-pill {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  border-radius: 999px;
  background: rgba(226, 232, 240, 0.44);
  border: 1px solid rgba(15, 23, 42, 0.34);
  box-shadow: 0 2px 8px rgba(0, 0, 0, 0.34);
  transition: background-color 140ms ease, transform 140ms ease;
}

.play-hud-edge-handle-top .play-hud-edge-pill,
.play-hud-edge-handle-bottom .play-hud-edge-pill {
  width: 64px;
  height: 5px;
}

.play-hud-edge-handle-top.play-hud-edge-handle-icon .play-hud-edge-pill,
.play-hud-edge-handle-bottom.play-hud-edge-handle-icon .play-hud-edge-pill {
  width: 44px;
  height: 5px;
}

.play-hud-edge-handle-left .play-hud-edge-pill,
.play-hud-edge-handle-right .play-hud-edge-pill {
  width: 5px;
  height: 64px;
}

.play-hud-edge-handle-left.play-hud-edge-handle-icon .play-hud-edge-pill,
.play-hud-edge-handle-right.play-hud-edge-handle-icon .play-hud-edge-pill {
  width: 5px;
  height: 44px;
}

@media (hover: hover) {
  .play-hud-edge-handle:hover .play-hud-edge-pill {
    background: var(--play-accent-bg);
    box-shadow: 0 0 10px var(--play-accent-glow);
  }
}

.play-hud-edge-dot {
  width: 4px;
  height: 4px;
  border-radius: 50%;
  flex-shrink: 0;
}

.play-hud-attachments {
  position: absolute;
  top: calc(100% + 6px);
  left: 50%;
  transform: translateX(-50%);
  z-index: var(--play-z-popover);
  display: flex;
  flex-direction: column;
  align-items: center;
  gap: 6px;
  pointer-events: none;
}

.play-hud-attachments.play-hud-attachments-up {
  top: auto;
  bottom: calc(100% + 6px);
  flex-direction: column-reverse;
}

.play-hud-wrapper-idle .play-hud-pill,
.play-hud-wrapper-idle .play-hud-icon-btn {
  opacity: min(var(--hud-opacity, 0.95), 0.42);
  transition: opacity 320ms ease, background-color 150ms ease, border-color 150ms ease, transform 140ms ease;
}

/* ---------- Icon & Edge-Dock Handle ---------- */

.play-hud-icon-btn {
  pointer-events: auto;
  touch-action: none;
  user-select: none;
  -webkit-user-select: none;
  position: relative;
  display: inline-flex;
  align-items: center;
  justify-content: center;
  width: calc(var(--play-hud-fab-size) * var(--hud-scale, 1));
  height: calc(var(--play-hud-fab-size) * var(--hud-scale, 1));
  margin: 0;
  padding: 0;
  border-radius: var(--play-radius-pill);
  border: 1px solid var(--play-border-strong);
  background: var(--play-surface-bar);
  backdrop-filter: var(--play-blur-bar);
  -webkit-backdrop-filter: var(--play-blur-bar);
  color: var(--play-text);
  box-shadow: var(--play-shadow-bar);
  opacity: var(--hud-opacity, 0.95);
  cursor: pointer;
  transition: opacity 180ms ease, background-color 150ms ease, border-color 150ms ease, transform 140ms ease,
    width 160ms ease, height 160ms ease, border-radius 160ms ease;
}

.play-hud-icon-btn :deep(svg) {
  width: calc(var(--play-hud-fab-icon-size) * var(--hud-scale, 1));
  height: calc(var(--play-hud-fab-icon-size) * var(--hud-scale, 1));
}

.play-hud-icon-btn.play-hud-edge-dock-left {
  width: 24px;
  height: 50px;
  border-radius: 0 12px 12px 0;
  border-left: none;
  opacity: min(var(--hud-opacity, 0.95), 0.78);
}

.play-hud-icon-btn.play-hud-edge-dock-right {
  width: 24px;
  height: 50px;
  border-radius: 12px 0 0 12px;
  border-right: none;
  opacity: min(var(--hud-opacity, 0.95), 0.78);
}

.play-hud-icon-btn.play-hud-edge-dock-top {
  width: 54px;
  height: 24px;
  border-radius: 0 0 12px 12px;
  border-top: none;
  opacity: min(var(--hud-opacity, 0.95), 0.78);
}

.play-hud-icon-btn.play-hud-edge-dock-bottom {
  width: 54px;
  height: 24px;
  border-radius: 12px 12px 0 0;
  border-bottom: none;
  opacity: min(var(--hud-opacity, 0.95), 0.78);
}

.play-hud-icon-btn.play-hud-edge-dock-left .play-hud-icon-dot {
  top: 6px;
  right: 5px;
}

.play-hud-icon-btn.play-hud-edge-dock-right .play-hud-icon-dot {
  top: 6px;
  right: auto;
  left: 5px;
}

.play-hud-icon-btn.play-hud-edge-dock-top .play-hud-icon-dot {
  top: 5px;
  right: 7px;
}

.play-hud-icon-btn.play-hud-edge-dock-bottom .play-hud-icon-dot {
  top: auto;
  bottom: 5px;
  right: 7px;
}

@media (hover: hover) {
  .play-hud-icon-btn:hover {
    background: var(--play-surface-bar-solid);
    border-color: var(--play-border-accent);
  }
}

.play-hud-wrapper.play-hud-hover-opaque .play-hud-icon-btn:hover,
.play-hud-wrapper.play-hud-hover-opaque .play-hud-pill:hover {
  opacity: 1;
}

.play-hud-icon-btn.play-hud-dragging {
  opacity: 0.95;
  cursor: grabbing;
  border-color: var(--play-border-accent-strong);
}

.play-hud-icon-dot {
  position: absolute;
  top: calc(4px * var(--hud-scale, 1));
  right: calc(4px * var(--hud-scale, 1));
  width: calc(6px * var(--hud-scale, 1));
  height: calc(6px * var(--hud-scale, 1));
  border-radius: 50%;
  border: 1px solid rgba(15, 23, 42, 0.9);
  pointer-events: none;
}

/* ---------- HUD Pill ---------- */

.play-hud-pill {
  pointer-events: auto;
  touch-action: none;
  user-select: none;
  -webkit-user-select: none;
  cursor: grab;
  box-sizing: border-box;
  display: inline-flex;
  align-items: center;
  justify-content: flex-start;
  flex-wrap: nowrap;
  overflow: hidden;
  gap: calc(2px * var(--hud-scale, 1));
  padding: 0 calc(2px * var(--hud-scale, 1));
  border-radius: var(--play-radius-pill);
  background: var(--play-surface-bar);
  backdrop-filter: var(--play-blur-bar);
  -webkit-backdrop-filter: var(--play-blur-bar);
  border: 1px solid var(--play-border);
  color: var(--play-text);
  font-size: calc(var(--play-hud-font) * var(--hud-scale, 1));
  box-shadow: 0 1px 4px rgba(0, 0, 0, 0.24);
  opacity: var(--hud-opacity, 0.95);
  max-width: 100%;
  min-width: 0;
  contain: layout style;
  transition: opacity 180ms ease, border-color 140ms ease;
}

.play-hud-track {
  display: flex;
  align-items: center;
  /* Huge factor on purpose: even a 0.02px share would put an ellipsis on the status text */
  flex: 0 99999 auto;
  gap: inherit;
  min-width: 44px;
  max-width: 100%;
  overflow-x: auto;
  overflow-y: hidden;
  scrollbar-width: none;
  -webkit-overflow-scrolling: touch;
  overscroll-behavior-x: contain;
  /* A scroll container does not take over the pill's touch-action, so repeat it here */
  touch-action: none;
}

.play-hud-track.play-hud-track-scrollable {
  touch-action: pan-x;
}

.play-hud-track::-webkit-scrollbar {
  display: none;
}

.play-hud-track-fade-left {
  -webkit-mask-image: linear-gradient(to right, transparent 0, #000 16px, #000 100%);
  mask-image: linear-gradient(to right, transparent 0, #000 16px, #000 100%);
}

.play-hud-track-fade-right {
  -webkit-mask-image: linear-gradient(to right, #000 0, #000 calc(100% - 16px), transparent 100%);
  mask-image: linear-gradient(to right, #000 0, #000 calc(100% - 16px), transparent 100%);
}

.play-hud-track-fade-left.play-hud-track-fade-right {
  -webkit-mask-image: linear-gradient(to right, transparent 0, #000 16px, #000 calc(100% - 16px), transparent 100%);
  mask-image: linear-gradient(to right, transparent 0, #000 16px, #000 calc(100% - 16px), transparent 100%);
}

.play-hud-pinned {
  display: flex;
  align-items: center;
  flex-shrink: 0;
  gap: inherit;
}

.play-hud-pill.play-hud-dragging {
  cursor: grabbing;
  border-color: var(--play-border-accent-strong);
  opacity: 0.96;
}

.play-hud-pill.play-hud-pill-locked,
.play-hud-icon-btn.play-hud-icon-locked {
  cursor: default;
}

.play-hud-status {
  display: inline-flex;
  align-items: center;
  flex: 0 1 auto;
  gap: calc(9px * var(--hud-scale, 1));
  min-width: 0;
  min-height: calc(var(--play-hud-btn-size) * var(--hud-scale, 1));
  padding: 0 calc(8px * var(--hud-scale, 1));
  border: none;
  border-radius: var(--play-radius-pill);
  background: transparent;
  color: inherit;
  font: inherit;
  white-space: nowrap;
  cursor: pointer;
  touch-action: none;
  transition: background-color 140ms ease;
}

.play-hud-track .play-hud-status {
  flex-shrink: 0;
  touch-action: inherit;
}

@media (hover: hover) {
  .play-hud-status:hover {
    background-color: var(--play-surface-control);
  }
}

.play-hud-status.active {
  background-color: var(--play-surface-control-hover);
}

.play-hud-status-text {
  overflow: hidden;
  min-width: 0;
  font-weight: 600;
  font-variant-numeric: tabular-nums;
  text-overflow: ellipsis;
}

.play-hud-status-text.tone-warn {
  color: var(--play-warn-strong);
}

.play-hud-status-text.tone-err {
  color: var(--play-danger-text);
}

.play-hud-sep {
  width: 1px;
  height: calc(16px * var(--hud-scale, 1));
  background: var(--play-border-strong);
  margin: 0 calc(5px * var(--hud-scale, 1));
  flex-shrink: 0;
}

.play-status-dot {
  width: calc(8px * var(--hud-scale, 1));
  height: calc(8px * var(--hud-scale, 1));
  border-radius: var(--play-radius-pill);
  flex-shrink: 0;
  touch-action: none;
}

.dot-ok {
  background: var(--play-ok);
}

.dot-warn {
  background: var(--play-warn);
}

.dot-err {
  background: var(--play-err);
}

/* ---------- Tooltip ---------- */

.play-hud-tip {
  position: absolute;
  top: 0;
  z-index: 1;
  display: flex;
  align-items: center;
  gap: 8px;
  width: max-content;
  max-width: min(320px, calc(100vw - 16px));
  padding: 5px 9px;
  transform: translateX(-50%);
  border: 1px solid var(--play-border);
  border-radius: var(--play-radius-control);
  background: var(--play-surface-bar-solid);
  box-shadow: var(--play-shadow-bar);
  color: var(--play-text);
  font-size: var(--play-font-body);
  pointer-events: none;
}

.play-hud-attachments-up .play-hud-tip {
  top: auto;
  bottom: 0;
}

.play-hud-tip kbd {
  padding: 0;
  background: none;
  color: var(--play-text-muted);
  font: inherit;
  font-size: var(--play-font-note);
  white-space: nowrap;
}

/* ---------- Toast, Warn, VKeys ---------- */

.play-hud-toast {
  pointer-events: none;
  box-sizing: border-box;
  width: max-content;
  max-width: calc(100vw - 16px - env(safe-area-inset-left) - env(safe-area-inset-right));
  padding: 4px 12px;
  border-radius: 999px;
  background: var(--play-surface-bar-solid);
  backdrop-filter: var(--play-blur-subtle);
  -webkit-backdrop-filter: var(--play-blur-subtle);
  color: #f8fafc;
  font-size: var(--play-font-note);
  border: 1px solid rgba(255, 255, 255, 0.16);
  text-align: center;
}

.play-hud-toast-action {
  pointer-events: auto;
  margin-left: 6px;
  padding: 2px 6px;
  border: 0;
  border-radius: 999px;
  background: transparent;
  color: var(--play-accent-text);
  font: inherit;
  font-weight: 600;
  cursor: pointer;
}

.play-hud-toast-action:hover {
  background: rgba(255, 255, 255, 0.12);
}

.play-hud-warn {
  pointer-events: none;
  box-sizing: border-box;
  max-width: calc(100vw - 16px - env(safe-area-inset-left) - env(safe-area-inset-right));
  padding: 4px 12px;
  border-radius: 999px;
  background: rgba(180, 83, 9, 0.92);
  color: #fffbeb;
  font-size: var(--play-font-note);
  border: 1px solid rgba(251, 191, 36, 0.45);
  text-align: center;
}

.play-hud-vkeys-bar {
  pointer-events: auto;
  cursor: default;
  box-sizing: border-box;
  display: inline-flex;
  align-items: center;
  gap: 4px;
  padding: 4px 7px;
  border-radius: 12px;
  background: var(--play-surface-panel);
  backdrop-filter: var(--play-blur-panel);
  -webkit-backdrop-filter: var(--play-blur-panel);
  border: 1px solid var(--play-border);
  box-shadow: var(--play-shadow-bar);
  overflow-x: auto;
  scrollbar-width: none;
  max-width: calc(100vw - 16px - env(safe-area-inset-left) - env(safe-area-inset-right));
}

.play-hud-vkeys-bar::-webkit-scrollbar {
  display: none;
}

.play-mbar-sep {
  width: 1px;
  height: 16px;
  background: var(--play-border-strong);
  flex-shrink: 0;
  margin: 0 1px;
}

.play-mbtn {
  flex-shrink: 0;
  display: inline-flex;
  align-items: center;
  justify-content: center;
  min-width: 28px;
  height: 26px;
  padding: 0 7px;
  border-radius: var(--play-radius-sm);
  border: 1px solid var(--play-border);
  background: var(--play-surface-control);
  color: var(--play-text);
  font-size: var(--play-font-body);
  font-weight: 600;
  line-height: 1;
  cursor: pointer;
}

.play-mbtn.active {
  background: var(--play-accent-bg);
  border-color: var(--play-accent-border);
  color: var(--play-accent-fg);
}

/* ---------- Mobile & Coarse-Pointer Ergonomics ---------- */

@media (max-width: 768px) {
  .play-hud-wrapper {
    top: max(6px, env(safe-area-inset-top));
    max-width: calc(100vw - 10px - env(safe-area-inset-left) - env(safe-area-inset-right));
  }

  .play-hud-wrapper.play-hud-autohide-top:not(.play-hud-wrapper-custom) {
    top: env(safe-area-inset-top, 0px);
  }
}

@media (max-width: 768px), (pointer: coarse) {
  /* Draw the shell inside the transparent touch margins without shrinking hit targets. */
  .play-hud-pill {
    position: relative;
    isolation: isolate;
    gap: 0;
    padding: 0;
    border: none;
    background: transparent;
    box-shadow: none;
    backdrop-filter: none;
    -webkit-backdrop-filter: none;
  }

  .play-hud-pill::before {
    content: '';
    position: absolute;
    inset: 4px;
    z-index: -1;
    pointer-events: none;
    border-radius: inherit;
    border: 1px solid var(--play-border);
    background: var(--play-surface-bar);
    backdrop-filter: var(--play-blur-bar);
    -webkit-backdrop-filter: var(--play-blur-bar);
  }

  .play-hud-pill.play-hud-dragging::before {
    border-color: var(--play-border-accent-strong);
  }

  .play-hud-sep {
    margin-inline: calc(1px * var(--hud-scale, 1));
  }

  .play-hud-track :deep(.play-hud-btn:not(.play-hud-btn-text, .play-hud-btn-caret):last-child) {
    --hud-trim-end: var(--hud-trim);
  }

  .play-hud-status {
    gap: calc(4px * var(--hud-scale, 1));
    padding-inline: 4px 2px;
    border-inline-start: 4px solid transparent;
    border-block: 4px solid transparent;
    background-clip: padding-box;
    box-sizing: border-box;
  }

  .play-hud-edge-handle-top.play-hud-edge-handle-visible,
  .play-hud-edge-handle-bottom.play-hud-edge-handle-visible {
    height: 24px;
  }

  .play-hud-edge-handle-left.play-hud-edge-handle-visible,
  .play-hud-edge-handle-right.play-hud-edge-handle-visible {
    width: 24px;
  }

  .play-mbtn {
    min-width: 40px;
    height: 40px;
    padding: 0 10px;
    font-size: var(--play-font-body);
  }
}
</style>
