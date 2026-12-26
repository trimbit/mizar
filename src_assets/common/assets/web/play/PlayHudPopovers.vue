<template>
  <Transition name="play-hud-pop">
    <div
      v-if="activePopover && hudState !== 'icon'"
      ref="popoverRef"
      class="play-hud-popover"
      :class="{ 'play-hud-popover-up': flipUp }"
      :style="anchorStyle"
      role="dialog"
      @mousedown.stop
      @pointerdown.stop
      @keydown.stop
      @keyup.stop
      @wheel.stop
    >
      <button v-if="parentPopover" type="button" class="play-pop-back" @click="emit('switch-popover', parentPopover)">
        <ChevronLeft :size="16" />
        <span>{{ $t('play.back') }}</span>
      </button>

      <!-- 0. More: every action that is not on the bar right now -->
      <template v-if="activePopover === 'more'">
        <div v-if="moreActions.length" class="play-pop-more">
          <PlayHudAction
            v-for="action in moreActions"
            :key="action.id"
            :action="action"
            variant="row"
            @run="(id, source) => emit('run-action', id, source)"
            @menu="emit('switch-popover', $event)"
          />
        </div>
        <div class="play-pop-more" :class="{ 'play-pop-footer': moreActions.length }">
          <PlayHudAction
            v-for="action in chromeActions"
            :key="action.id"
            :action="action"
            variant="row"
            @run="(id, source) => emit('run-action', id, source)"
          />
        </div>
      </template>

      <!-- 1. Audio Mini-Popover -->
      <template v-else-if="activePopover === 'audio'">
        <PlaySoundRow
          :form="form"
          :autoplay-muted="autoplayMuted"
          @toggle="emit('toggle-audio-mute')"
          @volume-change="emit('volume-change')"
        />
        <PlaySoundRow v-if="hasActiveMic" kind="mic" :mic-muted="micMuted" @toggle="emit('toggle-mic-mute')" />
      </template>

      <!-- 2. Stream / Bitrate Mini-Popover -->
      <template v-else-if="activePopover === 'stream'">
        <div class="play-pop-head">
          <span class="play-ui-card-title">{{ $t('play.status_details') }}</span>
          <span class="play-pop-verdict" :class="`tone-${status.tone}`">
            <span class="play-pop-verdict-dot"></span>{{ verdictLabel }}
          </span>
        </div>
        <p v-if="status.hintKey" class="play-pop-hint">{{ $t(status.hintKey) }}</p>
        <p v-if="notice" class="play-pop-hint">{{ notice }}</p>
        <dl class="play-pop-stats">
          <div v-for="item in statDetails" :key="item.key">
            <dt>{{ $t(item.key) }}</dt>
            <dd>{{ item.value }}</dd>
          </div>
        </dl>
        <PlayBitrateControl
          :model-value="liveBitrateMbps"
          :min-mbps="streamLimits.minBitrateMbps"
          :max-mbps="streamLimits.maxBitrateMbps"
          @update:model-value="emit('update:liveBitrateMbps', $event)"
          @commit="emit('commit-live-bitrate', $event)"
        />
        <div class="play-ui-rows play-pop-rows">
          <PlaySwitchRow
            :label="$t('play.auto_bitrate')"
            :model-value="Boolean(form.enableAbr)"
            @update:model-value="emit('toggle-live-abr', $event)"
          />
          <PlaySwitchRow
            v-if="serverConfig?.capabilities?.adaptiveResolution"
            :label="$t('play.adaptive_resolution_chip')"
            :model-value="Boolean(form.enableAdaptiveResolution)"
            @update:model-value="emit('toggle-live-adaptive-resolution', $event)"
          />
          <PlaySwitchRow
            :label="$t('play.perf_overlay')"
            :model-value="showPerfOverlay"
            @update:model-value="emit('toggle-perf-overlay')"
          />
        </div>
        <div class="play-ui-grid" style="--cols: 2">
          <button type="button" class="play-ui-btn" @click="emit('request-idr')">
            <RefreshCw :size="14" />
            <span class="play-ui-btn-text">{{ $t('play.hud_act_refresh') }}</span>
          </button>
          <button type="button" class="play-ui-btn" @click="emit('switch-popover', 'resolution')">
            <Monitor :size="14" />
            <span class="play-ui-btn-text">{{ $t('play.resolution') }}</span>
          </button>
        </div>
      </template>

      <!-- 3. Touch Mode Picker Popover -->
      <template v-else-if="activePopover === 'touchMode'">
        <span class="play-ui-card-title">{{ $t('play.touch_mode') }}</span>
        <PlayTouchModePicker
          :mode="form.touchMode"
          :sensitivity="form.trackpadSensitivity"
          @select="emit('select-touch-mode', $event)"
          @update:sensitivity="form.trackpadSensitivity = $event"
        />
      </template>

      <!-- 4. Custom Buttons Popover -->
      <template v-else-if="activePopover === 'customButtons'">
        <span class="play-ui-card-title">{{ $t('play.custom_buttons') }}</span>
        <div class="play-ui-rows play-pop-rows">
          <PlaySwitchRow
            :label="$t('play.custom_show_label')"
            :model-value="customButtonsEnabled"
            @update:model-value="emit('toggle-custom-buttons')"
          />
          <template v-if="customButtonsEnabled">
            <PlaySwitchRow
              v-for="dock in activeProfileDocks"
              :key="dock.id"
              data-play-dock-toggle
              :label="$t('play.custom_dock_open', { name: layoutLabel(dock.label) || $t('play.custom_drawer_preview') })"
              :model-value="Boolean(openCustomDockIds?.has(dock.id))"
              @update:model-value="toggleDock(dock)"
            />
          </template>
          <PlaySliderRow
            v-if="customButtonsState"
            :label="$t('play.custom_global_opacity')"
            :value="`${Math.round((customButtonsState.globalOpacity ?? 0.88) * 100)}%`"
            :min="0.25"
            :disabled="!customButtonsEnabled"
            v-model="customButtonsState.globalOpacity"
          />
        </div>
        <template v-if="visibleCustomProfiles.length">
          <span class="play-ui-card-title">{{ $t('play.custom_profile') }}</span>
          <PlayOptionList
            :label="$t('play.custom_profile')"
            :options="profileOptions"
            :model-value="customButtonsState?.activeProfileId"
            @select="emit('select-custom-profile', $event)"
          />
        </template>
        <button
          type="button"
          class="play-ui-btn"
          :class="{ active: customButtonsEditing }"
          @click="emit('enter-custom-buttons-edit')"
        >
          <Pencil :size="14" />
          {{ $t('play.custom_edit_layout') }}
        </button>
      </template>

      <!-- 5. Resolution -->
      <PlayResolutionPicker
        v-else-if="activePopover === 'resolution'"
        :current-resolution="currentStreamResolution"
        :window-resolution="windowResolution"
        :fallback-width="form.customWidth"
        :fallback-height="form.customHeight"
        :follow-window="Boolean(form.dynamicResize)"
        :disabled="!canResizeActiveDisplay"
        :show-hidpi-scale="Boolean(serverConfig?.capabilities?.hidpiScale)"
        :live-scale="liveScale"
        :live-logical-preview="liveLogicalPreview"
        :scale-updating="scaleUpdating"
        :is-mac-host="isMacHost"
        @apply="emit('apply-live-resolution', $event)"
        @fit="emit('fit-window-now')"
        @update:follow-window="onToggleFollowWindow"
        @select-scale="emit('select-live-scale', $event)"
      />
    </div>
  </Transition>
</template>

<script setup>
import { computed, ref } from 'vue';
import { useI18n } from 'vue-i18n';
import { ChevronLeft, Monitor, Pencil, RefreshCw } from 'lucide-vue-next';
import PlayBitrateControl from './PlayBitrateControl.vue';
import PlayHudAction from './PlayHudAction.vue';
import PlayOptionList from './PlayOptionList.vue';
import PlayResolutionPicker from './PlayResolutionPicker.vue';
import PlaySliderRow from './PlaySliderRow.vue';
import PlaySoundRow from './PlaySoundRow.vue';
import PlaySwitchRow from './PlaySwitchRow.vue';
import PlayTouchModePicker from './PlayTouchModePicker.vue';
import { useLayoutText } from './custom_buttons_text.js';
import { resolveHostStreamLimits } from './play_settings.js';

const { t } = useI18n();
const { layoutLabel } = useLayoutText();

const props = defineProps({
  activePopover: { type: String, default: null },
  parentPopover: { type: String, default: '' },
  moreActions: {
    type: /** @type {import('vue').PropType<Array<Record<string, any>>>} */ (Array),
    default: () => [],
  },
  chromeActions: {
    type: /** @type {import('vue').PropType<Array<Record<string, any>>>} */ (Array),
    default: () => [],
  },
  status: { type: Object, required: true },
  qualityLevel: { type: String, default: 'good' },
  statValues: { type: Object, required: true },
  codecLabel: { type: String, default: '' },
  notice: { type: String, default: '' },
  hudState: { type: String, required: true },
  flipUp: { type: Boolean, default: false },
  anchorStyle: { type: Object, default: null },
  form: { type: Object, required: true },
  serverConfig: { type: Object, required: true },
  liveBitrateMbps: { type: Number, default: 20 },
  isMacHost: { type: Boolean, default: true },
  liveScale: { type: Number, default: 1.0 },
  liveLogicalPreview: { type: Object, default: null },
  scaleUpdating: { type: Boolean, default: false },
  currentStreamResolution: { type: Object, required: true },
  windowResolution: { type: Object, default: null },
  canResizeActiveDisplay: { type: Boolean, default: true },
  showPerfOverlay: { type: Boolean, default: false },
  autoplayMuted: { type: Boolean, default: false },
  hasActiveMic: { type: Boolean, default: false },
  micMuted: { type: Boolean, default: false },
  customButtonsEnabled: { type: Boolean, default: false },
  customButtonsEditing: { type: Boolean, default: false },
  customButtonsState: { type: Object, default: null },
  openCustomDockIds: { type: Object, default: null },
  visibleCustomProfiles: {
    type: /** @type {import('vue').PropType<Array<Record<string, any>>>} */ (Array),
    default: () => [],
  },
});

const streamLimits = computed(() => resolveHostStreamLimits(props.serverConfig));

const verdictLabel = computed(() => {
  const label = t(props.status.labelKey);
  if (!props.status.hintKey) return label;
  const level = t(props.qualityLevel === 'poor' ? 'play.status_level_poor' : 'play.status_level_fair');
  return `${level} · ${label}`;
});

const statDetails = computed(() => {
  const v = props.statValues;
  return [
    { key: 'play.hud_stat_fps', value: `${v.fps} FPS` },
    { key: 'play.hud_stat_bitrate', value: `${v.bitrate} Mbps` },
    { key: 'play.hud_stat_rtt', value: `${v.rttExpanded} ms` },
    { key: 'play.hud_stat_decode', value: `${v.decode} ms` },
    { key: 'play.hud_stat_loss', value: `${v.loss}%` },
    { key: 'play.hud_stat_codec', value: props.codecLabel || '—' },
  ];
});

const emit = defineEmits([
  'run-action',
  'volume-change',
  'toggle-audio-mute',
  'toggle-mic-mute',
  'update:liveBitrateMbps',
  'commit-live-bitrate',
  'toggle-live-abr',
  'toggle-live-adaptive-resolution',
  'request-idr',
  'switch-popover',
  'toggle-perf-overlay',
  'select-touch-mode',
  'toggle-custom-buttons',
  'select-custom-profile',
  'enter-custom-buttons-edit',
  'apply-live-resolution',
  'fit-window-now',
  'select-live-scale',
]);

const popoverRef = ref(null);

const profileOptions = computed(() => props.visibleCustomProfiles.map((p) => ({ value: p.id, label: layoutLabel(p.name) })));

function onToggleFollowWindow(on) {
  props.form.dynamicResize = on;
  if (on) emit('fit-window-now');
}

const activeProfileDocks = computed(() => {
  const st = props.customButtonsState;
  if (!st || !Array.isArray(st.profiles)) return [];
  const prof = st.profiles.find((p) => p.id === st.activeProfileId) || st.profiles[0];
  return Array.isArray(prof?.docks) ? prof.docks : [];
});

function toggleDock(dock) {
  if (!props.customButtonsState || !dock || !props.openCustomDockIds) return;
  props.customButtonsState.collapsed = false;
  if (props.openCustomDockIds.has(dock.id)) props.openCustomDockIds.delete(dock.id);
  else props.openCustomDockIds.add(dock.id);
}

function getEl() {
  return popoverRef.value;
}

defineExpose({ getEl });
</script>

<style scoped>
.play-hud-popover {
  pointer-events: auto;
  z-index: var(--play-z-popover);
  width: min(344px, calc(100vw - 16px));
  max-height: var(--pop-max-height, calc(100dvh - 80px));
  overflow-y: auto;
  overscroll-behavior: contain;
  padding: var(--play-space-5);
  border-radius: var(--play-radius-panel);
  background: var(--play-surface-panel);
  backdrop-filter: var(--play-blur-panel);
  -webkit-backdrop-filter: var(--play-blur-panel);
  border: 1px solid var(--play-border-strong);
  box-shadow: var(--play-shadow-panel);
  color: var(--play-text);
  font-size: var(--play-font-body);
  display: flex;
  flex-direction: column;
  gap: var(--play-space-3);
  transform: translateX(var(--pop-offset-x, 0px));
  cursor: default;
  user-select: none;
}

.play-hud-pop-enter-active,
.play-hud-pop-leave-active {
  transition: opacity 140ms ease, transform 150ms cubic-bezier(0.22, 1, 0.36, 1);
}

.play-hud-pop-enter-from,
.play-hud-pop-leave-to {
  opacity: 0;
  transform: translateX(var(--pop-offset-x, 0px)) translateY(-6px) scale(0.97);
}

.play-hud-popover-up.play-hud-pop-enter-from,
.play-hud-popover-up.play-hud-pop-leave-to {
  transform: translateX(var(--pop-offset-x, 0px)) translateY(6px) scale(0.97);
}

.play-pop-back {
  display: inline-flex;
  align-items: center;
  align-self: flex-start;
  gap: 2px;
  min-height: var(--play-control-h);
  margin: calc(var(--play-space-2) * -1) 0 calc(var(--play-space-2) * -1) calc(var(--play-space-2) * -1);
  padding: 0 var(--play-space-3) 0 var(--play-space-1);
  border: none;
  border-radius: var(--play-radius-sm);
  background: transparent;
  color: var(--play-text-secondary);
  font-size: var(--play-font-body);
  cursor: pointer;
}

@media (hover: hover) {
  .play-pop-back:hover {
    background: var(--play-surface-control);
    color: var(--play-text);
  }
}

.play-pop-more {
  display: grid;
  grid-template-columns: repeat(2, minmax(0, 1fr));
  gap: 2px;
  margin: 0 -4px;
}

.play-pop-verdict {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  color: var(--play-text);
  font-weight: 600;
}

.play-pop-verdict-dot {
  width: 8px;
  height: 8px;
  border-radius: 50%;
  background: var(--play-ok);
}

.tone-warn .play-pop-verdict-dot {
  background: var(--play-warn);
}

.tone-err .play-pop-verdict-dot {
  background: var(--play-err);
}

.play-pop-hint {
  margin: 0;
  color: var(--play-text-secondary);
  line-height: 1.5;
}

.play-pop-stats {
  display: grid;
  grid-template-columns: repeat(3, minmax(0, 1fr));
  gap: var(--play-space-3) var(--play-space-4);
  margin: 0;
  padding-bottom: var(--play-space-5);
  border-bottom: 1px solid var(--play-border-subtle);
}

.play-pop-stats dt {
  color: var(--play-text-muted);
  font-size: var(--play-font-note);
  font-weight: 400;
}

.play-pop-stats dd {
  margin: 1px 0 0;
  overflow: hidden;
  color: var(--play-text);
  font-weight: 600;
  font-variant-numeric: tabular-nums;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.play-pop-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: var(--play-space-3);
}

/* The popover already has a gap between blocks, and rows bring their own padding */
.play-pop-rows {
  margin: calc(var(--play-space-3) * -1) 0;
}

.play-pop-footer {
  padding-top: var(--play-space-2);
  border-top: 1px solid var(--play-border-subtle);
}
</style>
