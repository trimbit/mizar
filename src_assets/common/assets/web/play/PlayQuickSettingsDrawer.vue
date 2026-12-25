<template>
  <PlayDrawer
    ref="drawerRef"
    :open="open"
    position-key="settings"
    :preferred-side="preferredSide"
    :streaming="streaming"
    size="md"
    :title="$t('play.quick_settings')"
    @close="emit('close')"
  >
    <template #icon>
      <SlidersHorizontal :size="16" />
    </template>

    <!-- One place to apply, whichever tab the change was made on -->
    <template v-if="reconnectPending" #footer>
      <div class="play-qs-reconnect">
        <span class="play-ui-label">{{ $t('play.reconnect_pending') }}</span>
        <button type="button" class="play-ui-btn" @click="discardReconnectSettings">
          {{ $t('play.reconnect_discard') }}
        </button>
        <button type="button" class="play-ui-btn play-ui-btn-primary" @click="emit('reconnect')">
          {{ $t('play.reconnect_now') }}
        </button>
      </div>
    </template>

    <!-- Tabs -->
    <template #subheader>
      <div ref="tabListRef" class="play-qs-tabs" role="tablist">
        <button
          v-for="tab in TABS"
          :key="tab.id"
          type="button"
          role="tab"
          class="play-qs-tab"
          :class="{ active: activeTab === tab.id }"
          :aria-selected="activeTab === tab.id"
          @click="activeTab = tab.id"
        >
          <component :is="tab.icon" :size="18" />
          <span>{{ $t(tab.i18nKey) }}</span>
        </button>
      </div>
    </template>

    <!-- TAB: Video -->
    <template v-if="activeTab === 'media'">
      <div class="play-ui-stack">
        <section class="play-ui-card">
          <PlayBitrateControl
            :model-value="liveBitrateMbps"
            :min-mbps="streamLimits.minBitrateMbps"
            :max-mbps="streamLimits.maxBitrateMbps"
            @update:model-value="emit('update:liveBitrateMbps', $event)"
            @commit="emit('commit-live-bitrate', $event)"
          />
          <div class="play-ui-rows play-ui-rows-after">
            <PlaySwitchRow
              :label="$t('play.auto_bitrate')"
              :hint="$t('play.auto_bitrate_hint')"
              :model-value="Boolean(form.enableAbr)"
              @update:model-value="emit('toggle-live-abr', $event)"
            />
            <PlaySwitchRow
              v-if="serverConfig.capabilities.adaptiveResolution"
              :label="$t('play.adaptive_resolution_chip')"
              :hint="$t('play.adaptive_resolution_hint')"
              :model-value="Boolean(form.enableAdaptiveResolution)"
              @update:model-value="emit('toggle-live-adaptive-resolution', $event)"
            />
          </div>
        </section>

        <section class="play-ui-card">
          <PlayResolutionPicker
            :current-resolution="currentResolution"
            :window-resolution="windowResolution"
            :fallback-width="form.customWidth"
            :fallback-height="form.customHeight"
            :follow-window="Boolean(form.dynamicResize)"
            :disabled="resizeLocked"
            @apply="emit('apply-live-resolution', $event)"
            @fit="emit('fit-window-now')"
            @update:follow-window="onToggleFollowWindow"
          />
          <template v-if="serverConfig.capabilities.hidpiScale">
            <div class="play-ui-divider play-qs-divider-tight"></div>
            <PlayChoice
              :label="$t('play.scale')"
              :value="scaleUpdating ? '…' : formatScaleLabel(liveScale)"
              :hint="scaleHint"
              :options="scaleOptions"
              :model-value="activeScale"
              :disabled="scaleUpdating || resizeLocked"
              @update:model-value="emit('select-live-scale', $event)"
            />
          </template>
        </section>

        <section class="play-ui-card">
          <div class="play-ui-card-head">
            <span class="play-ui-card-title">{{ $t('play.display_section') }}</span>
          </div>
          <div class="play-qs-fields">
            <PlayChoice
              :label="$t('play.video_fit_mode')"
              :options="fitOptions"
              :model-value="form.scaleMode === 'native' ? 'native' : form.videoFitMode || 'contain'"
              @update:model-value="onSelectFit"
            />
            <PlayChoice :label="$t('play.jitter_mode')" :options="jitterOptions" v-model="form.jitterMode" />
          </div>
          <div class="play-ui-rows play-ui-rows-after">
            <PlaySwitchRow
              :label="$t('play.hud_act_renderer')"
              :hint="$t('play.renderer_webgl_hint')"
              :model-value="webglActive"
              @update:model-value="emit('toggle-renderer')"
            />
            <PlaySliderRow
              v-if="webglActive"
              :label="$t('play.sharpness')"
              :value="`${Math.round(form.sharpness * 100)}%`"
              :max="0.75"
              v-model="form.sharpness"
              @update:model-value="emit('sharpness-change')"
            />
            <PlaySwitchRow
              v-if="hasTouchscreen || form.portraitSplitLayout"
              :label="$t('play.portrait_split_layout')"
              :hint="$t('play.portrait_split_hint')"
              v-model="form.portraitSplitLayout"
            />
          </div>
        </section>

        <PlayCollapseCard :title="$t('play.video_profile_section')" :initially-open="videoProfileFallback.hasFallback">
          <template #summary>
            <span
              v-if="liveVideoProfileLabel"
              class="play-ui-value"
              :class="{ 'play-ui-value-warn': streaming && videoProfileFallback.hasFallback }"
            >
              {{ liveVideoProfileLabel }}
            </span>
          </template>
          <div v-if="streaming && videoProfileFallbackNotice" class="play-ui-notice play-ui-notice-warn">
            <TriangleAlert :size="14" />
            <span>{{ videoProfileFallbackNotice }}</span>
          </div>
          <p class="play-ui-note">{{ $t('play.color_section_hint') }}</p>
          <PlayChoice inline :label="$t('play.color_space')" :options="COLOR_SPACE_OPTIONS" v-model="form.colorSpace" />
          <PlayChoice inline :label="$t('play.bit_depth')" :options="BIT_DEPTH_OPTIONS" v-model="form.bitDepth" />
          <PlayChoice
            inline
            :label="$t('play.chroma_subsampling')"
            :options="chromaOptions"
            v-model="form.chromaSubsampling"
          />
          <PlayChoice inline :label="$t('play.hdr_mode')" :options="HDR_OPTIONS" v-model="form.hdrMode" />
          <PlayChoice inline :label="$t('play.color_range')" :options="rangeOptions" v-model="form.fullRange" />
        </PlayCollapseCard>

        <section class="play-ui-card">
          <div class="play-ui-card-head">
            <span class="play-ui-card-title">{{ $t('play.maintenance_section') }}</span>
          </div>
          <div class="play-qs-fields">
            <PlayChoice
              :label="$t('play.background_fps_mode')"
              :options="backgroundFpsOptions"
              v-model="form.backgroundFpsMode"
            />
            <PlayChoice
              v-if="form.backgroundFpsMode !== 'off'"
              :label="$t('play.background_fps_target')"
              :options="BACKGROUND_FPS_CHOICES"
              :model-value="Number(form.backgroundFps)"
              @update:model-value="form.backgroundFps = $event"
            />
          </div>
          <div class="play-ui-rows play-ui-rows-after">
            <PlaySwitchRow
              :label="$t('play.perf_overlay')"
              :hint="$t('play.perf_overlay_hint')"
              :model-value="showPerfOverlay"
              @update:model-value="emit('toggle-perf-overlay')"
            />
            <PlayRow :label="$t('play.hud_act_refresh')" :hint="$t('play.refresh_picture_hint')">
              <button type="button" class="play-ui-btn" @click="emit('request-idr')">
                {{ $t('play.refresh_picture_btn') }}
              </button>
            </PlayRow>
          </div>
        </section>
      </div>
    </template>

    <!-- TAB: Sound -->
    <template v-else-if="activeTab === 'audio'">
      <div class="play-ui-stack">
        <section class="play-ui-card">
          <div class="play-ui-card-head">
            <span class="play-ui-card-title">{{ $t('play.audio_playback_section') }}</span>
          </div>
          <PlaySoundRow
            :form="form"
            :autoplay-muted="autoplayMuted"
            @toggle="emit('toggle-audio-mute')"
            @volume-change="emit('volume-change')"
          />
          <div class="play-ui-rows play-ui-rows-after">
            <PlaySwitchRow
              :label="$t('play.mute_on_focus_loss')"
              :hint="$t('play.mute_on_focus_loss_hint')"
              v-model="form.muteOnFocusLoss"
            />
            <PlaySwitchRow :label="$t('play.host_audio')" :hint="$t('play.host_audio_hint')" v-model="form.hostAudio" />
          </div>
        </section>

        <section class="play-ui-card">
          <div class="play-ui-card-head">
            <span class="play-ui-card-title">{{ $t('play.audio_mic_section') }}</span>
          </div>
          <p v-if="!serverConfig.micEnabled" class="play-ui-note">{{ $t('play.audio_mic_disabled_hint') }}</p>
          <template v-else>
            <PlaySoundRow v-if="hasActiveMic" kind="mic" :mic-muted="micMuted" @toggle="emit('toggle-mic-mute')" />
            <div class="play-ui-rows" :class="{ 'play-ui-rows-after': hasActiveMic }">
              <PlaySwitchRow
                :label="$t('play.enable_mic')"
                :hint="$t('play.enable_mic_hint')"
                :model-value="Boolean(form.enableMic)"
                @update:model-value="onToggleUseMic"
              />
            </div>
            <div v-if="micBlocked && form.enableMic" class="play-ui-notice play-ui-notice-warn play-qs-mic-blocked">
              <TriangleAlert :size="14" />
              <span>{{ $t('play.mic_blocked_hint') }}</span>
              <button type="button" class="play-ui-link-btn" @click="emit('reconnect')">
                {{ $t('play.mic_blocked_retry') }}
              </button>
            </div>
          </template>
        </section>

        <PlayCollapseCard :title="$t('play.audio_encoding_section')">
          <template #summary>
            <span v-if="liveAudioProfileLabel" class="play-ui-value">{{ liveAudioProfileLabel }}</span>
          </template>
          <p class="play-ui-note">{{ $t('play.after_reconnect_hint') }}</p>
          <PlayChoice
            :label="$t('play.audio_bitrate')"
            :value="`${form.audioBitrateKbps} kbps`"
            :options="audioBitrateOptions"
            :model-value="Number(form.audioBitrateKbps)"
            @update:model-value="form.audioBitrateKbps = $event"
          />
          <PlayChoice
            :label="$t('play.audio_packet_duration')"
            :options="packetOptions"
            :model-value="Number(form.audioPacketDurationMs)"
            @update:model-value="form.audioPacketDurationMs = $event"
          />
          <div class="play-ui-rows">
            <PlaySwitchRow :label="$t('play.audio_vbr')" :hint="$t('play.audio_vbr_hint')" v-model="form.audioVbr" />
            <PlaySwitchRow
              :label="$t('play.audio_silence_suppression')"
              :hint="$t('play.audio_silence_hint')"
              v-model="form.audioSilenceSuppression"
            />
          </div>
        </PlayCollapseCard>
      </div>
    </template>

    <!-- TAB: Input -->
    <template v-else-if="activeTab === 'input'">
      <div class="play-ui-stack">
        <section class="play-ui-card">
          <div class="play-ui-card-head">
            <span class="play-ui-card-title">{{ $t('play.mouse_mode') }}</span>
          </div>
          <PlayOptionList
            :label="$t('play.mouse_mode')"
            :options="mouseOptions"
            :model-value="form.mouseMode"
            @select="form.mouseMode = $event"
          />
          <div class="play-ui-rows play-qs-rows-loose">
            <PlaySwitchRow :label="$t('play.swap_mouse_buttons')" v-model="form.swapMouseButtons" />
            <PlaySwitchRow :label="$t('play.reverse_scroll')" v-model="form.reverseScroll" />
          </div>
        </section>

        <section class="play-ui-card">
          <div class="play-ui-card-head">
            <span class="play-ui-card-title">{{ $t('play.cursor_mode_label') }}</span>
          </div>
          <PlayOptionList
            :label="$t('play.cursor_mode_label')"
            :options="cursorOptions"
            :model-value="effectiveCursorMode"
            @select="emit('select-cursor-mode', $event)"
          />
        </section>

        <section v-if="hasTouchscreen || viewportScale > 1.02" class="play-ui-card">
          <div class="play-ui-card-head">
            <span class="play-ui-card-title">{{ $t('play.touch_mode') }}</span>
          </div>
          <PlayTouchModePicker
            :mode="form.touchMode"
            :sensitivity="form.trackpadSensitivity"
            @select="onSelectTouchMode"
            @update:sensitivity="form.trackpadSensitivity = $event"
          />
          <div class="play-ui-rows play-qs-rows-loose">
            <PlaySwitchRow
              :label="$t('play.keyboard_lift')"
              :hint="$t('play.keyboard_lift_hint')"
              v-model="form.keyboardLift"
            />
            <PlayRow
              v-if="viewportScale > 1.02"
              :label="$t('play.viewport_zoom_label')"
              :hint="`${viewportScale.toFixed(1)}×`"
            >
              <button type="button" class="play-ui-btn" @click="emit('reset-viewport-zoom')">
                {{ $t('play.reset_zoom') }}
              </button>
            </PlayRow>
          </div>
        </section>

        <section class="play-ui-card">
          <div class="play-ui-card-head">
            <span class="play-ui-card-title">{{ $t('play.input_keyboard_section') }}</span>
          </div>
          <div class="play-ui-rows">
            <PlaySwitchRow
              :label="$t('play.swap_ctrl_meta_named', { key: isMacHost ? 'Cmd' : 'Win' })"
              v-model="form.swapCtrlMeta"
            />
          </div>
        </section>

        <section class="play-ui-card">
          <div class="play-ui-card-head">
            <span class="play-ui-card-title">{{ $t('play.shortcuts_title') }}</span>
            <span class="play-ui-note">{{ $t('play.shortcuts_prefix_hint') }}</span>
          </div>
          <dl class="play-qs-shortcuts">
            <div v-for="item in SHORTCUT_HINTS" :key="item.key">
              <dt class="play-qs-kbd">{{ item.key }}</dt>
              <dd class="play-ui-label">{{ $t(item.i18nKey) }}</dd>
            </div>
          </dl>
        </section>
      </div>
    </template>

    <!-- TAB: Host -->
    <template v-else-if="activeTab === 'host'">
      <div class="play-ui-stack">
        <section v-if="streaming || serverConfig.displays.length > 0" class="play-ui-card">
          <div class="play-ui-card-head">
            <span class="play-ui-card-title">{{ $t('play.host_display') }}</span>
            <button
              type="button"
              class="play-ui-icon-btn play-qs-head-btn"
              :title="$t('play.refresh_displays')"
              :aria-label="$t('play.refresh_displays')"
              :disabled="displaysRefreshing"
              @click="emit('refresh-host-displays')"
            >
              <RefreshCw :size="14" :class="{ 'play-ui-spin': displaysRefreshing }" />
            </button>
          </div>
          <PlayOptionList
            :label="$t('play.host_display')"
            :options="displayOptions"
            :model-value="activeDisplayKey"
            :disabled="displayBusy"
            @select="onSelectDisplay"
          />
          <div v-if="streaming && hasVirtualDisplay" class="play-ui-rows play-qs-rows-loose">
            <PlayDangerRow
              :label="$t('play.destroy_virtual_display')"
              :hint="$t('play.destroy_virtual_hint')"
              :action="$t('play.destroy_virtual_btn')"
              :disabled="displayBusy"
              @confirm="emit('destroy-virtual-display')"
            />
          </div>
        </section>

        <section class="play-ui-card">
          <div class="play-ui-card-head">
            <span class="play-ui-card-title">{{ $t('play.host_send_keys') }}</span>
          </div>
          <div class="play-ui-grid">
            <button v-for="key in hostKeys" :key="key.label" type="button" class="play-ui-btn" @click="key.run">
              <span class="play-ui-btn-text">{{ key.label }}</span>
            </button>
          </div>
        </section>

        <section class="play-ui-card">
          <div class="play-ui-card-head">
            <span class="play-ui-card-title">{{ $t('play.host_power') }}</span>
          </div>
          <div class="play-ui-rows">
            <PlayRow :label="$t('play.action_wake_display')" :hint="$t('play.wake_display_hint')">
              <button type="button" class="play-ui-btn" @click="emit('send-host-action', 'wake_display')">
                {{ $t('play.wake_display_btn') }}
              </button>
            </PlayRow>
            <PlayDangerRow
              :label="$t('play.lock_screen_label')"
              :hint="$t('play.lock_screen_hint')"
              :action="$t('play.action_lock_screen')"
              @confirm="onLockHost"
            />
            <PlayDangerRow
              :label="$t('play.sleep_display_label')"
              :hint="$t('play.sleep_display_hint')"
              :action="$t('play.action_sleep_display')"
              @confirm="emit('send-host-action', 'sleep_display')"
            />
            <PlayDangerRow
              :label="$t('play.action_sleep_host')"
              :hint="$t('play.sleep_host_hint')"
              :action="$t('play.sleep_host_btn')"
              @confirm="emit('send-host-action', 'sleep')"
            />
          </div>
        </section>

        <section class="play-ui-card">
          <div class="play-ui-card-head">
            <span class="play-ui-card-title">{{ $t('play.host_connection') }}</span>
          </div>
          <div class="play-ui-rows">
            <PlayDangerRow
              :label="$t('play.disconnect')"
              :hint="$t('play.disconnect_hint')"
              :action="$t('play.disconnect_btn')"
              :confirm="isCoarsePointer"
              @confirm="emit('disconnect')"
            />
            <PlayDangerRow
              :label="$t('play.disconnect_all')"
              :hint="$t('play.disconnect_all_note')"
              :action="disconnectingAll ? $t('play.disconnecting_all') : $t('play.disconnect_all_btn')"
              :disabled="disconnectingAll"
              @confirm="emit('disconnect-all')"
            />
          </div>
        </section>
      </div>
    </template>

    <!-- TAB: On-screen buttons -->
    <template v-else-if="activeTab === 'buttons'">
      <div class="play-ui-stack">
        <section class="play-ui-card">
          <div class="play-ui-card-head">
            <span class="play-ui-card-title">{{ $t('play.custom_buttons') }}</span>
          </div>
          <div class="play-ui-rows">
            <PlaySwitchRow
              :label="$t('play.custom_show_label')"
              :hint="$t('play.custom_show_hint')"
              :model-value="Boolean(customButtonsState.enabled)"
              @update:model-value="emit('toggle-custom-buttons')"
            />
            <PlaySliderRow
              :label="$t('play.custom_global_opacity')"
              :value="`${Math.round(customButtonsState.globalOpacity * 100)}%`"
              :min="0.25"
              :disabled="!customButtonsState.enabled"
              v-model="customButtonsState.globalOpacity"
            />
            <PlayRow :label="$t('play.custom_edit_layout')" :hint="$t('play.custom_edit_layout_hint')">
              <button
                type="button"
                class="play-ui-btn"
                :class="{ active: customButtonsEditing }"
                @click="emit('open-custom-buttons-edit')"
              >
                {{ $t('play.custom_edit_layout_btn') }}
              </button>
            </PlayRow>
          </div>
        </section>

        <section class="play-ui-card">
          <div class="play-ui-card-head">
            <span class="play-ui-card-title">{{ $t('play.custom_profile') }}</span>
          </div>
          <PlayOptionList
            :label="$t('play.custom_profile')"
            :options="profileOptions"
            :model-value="customButtonsState.activeProfileId"
            @select="emit('select-custom-profile', $event)"
          />
          <div class="play-ui-grid play-qs-grid-after" style="--cols: 2">
            <button type="button" class="play-ui-btn" @click="emit('open-custom-profile-manager')">
              {{ $t('play.custom_manage_profiles') }}
            </button>
            <button type="button" class="play-ui-btn" @click="emit('open-custom-transfer', 'import')">
              {{ $t('play.custom_import_export_short') }}
            </button>
          </div>
        </section>
      </div>
    </template>

    <!-- TAB: Toolbar -->
    <template v-else>
      <HudCustomizerBody
        :config="hudConfig"
        :presets="hudPresets"
        :streaming="streaming"
        :hud-state="hudState"
        :has-custom-pos="hasCustomHudPos"
        :is-mac-host="isMacHost"
        @set-hud-state="emit('set-hud-state', $event)"
        @reset-position="emit('reset-hud-position')"
        @reset-defaults="emit('reset-hud-defaults')"
        @save-preset="emit('save-hud-preset', $event)"
        @update-preset="emit('update-hud-preset', $event)"
        @delete-preset="emit('delete-hud-preset', $event)"
        @restore-presets="emit('restore-hud-presets')"
      />
    </template>
  </PlayDrawer>
</template>

<script setup>
import { computed, ref, watch } from 'vue';
import { useI18n } from 'vue-i18n';
import {
  Gamepad2,
  LayoutGrid,
  Monitor,
  MonitorSmartphone,
  Palette,
  RefreshCw,
  SlidersHorizontal,
  TriangleAlert,
  Tv,
  Volume2,
} from 'lucide-vue-next';
import PlayDrawer from './PlayDrawer.vue';
import HudCustomizerBody from './HudCustomizerBody.vue';
import { createDefaultHudPresets } from './hud_config.js';
import PlayBitrateControl from './PlayBitrateControl.vue';
import PlayChoice from './PlayChoice.vue';
import PlayCollapseCard from './PlayCollapseCard.vue';
import PlayDangerRow from './PlayDangerRow.vue';
import PlayOptionList from './PlayOptionList.vue';
import PlayResolutionPicker from './PlayResolutionPicker.vue';
import PlayRow from './PlayRow.vue';
import PlaySliderRow from './PlaySliderRow.vue';
import PlaySoundRow from './PlaySoundRow.vue';
import PlaySwitchRow from './PlaySwitchRow.vue';
import PlayTouchModePicker from './PlayTouchModePicker.vue';
import { getVisibleProfilesForPlatform } from './custom_buttons.js';
import {
  AUDIO_BITRATE_PRESETS,
  BACKGROUND_FPS_OPTIONS,
  COLOR_SPACE_LABELS,
  HDR_MODE_LABELS,
  HIDPI_SCALE_OPTIONS,
  computeMacOsMaxHidpiScale,
  formatScaleLabel,
  formatVideoProfileSummary,
  getVideoProfileFallbacks,
  hasPendingReconnect,
  resolveHostStreamLimits,
} from './play_settings.js';

const SHORTCUT_HINTS = [
  { key: 'P', i18nKey: 'play.shortcut_panel' },
  { key: 'S', i18nKey: 'play.shortcut_perf' },
  { key: 'X', i18nKey: 'play.shortcut_fullscreen' },
  { key: 'Z', i18nKey: 'play.shortcut_pointer_lock' },
  { key: 'M', i18nKey: 'play.shortcut_mouse_mode' },
  { key: 'Q', i18nKey: 'play.shortcut_disconnect' },
];

const TABS = [
  { id: 'media', i18nKey: 'play.qs_tab_media', icon: Tv },
  { id: 'audio', i18nKey: 'play.qs_tab_audio', icon: Volume2 },
  { id: 'input', i18nKey: 'play.qs_tab_input', icon: Gamepad2 },
  { id: 'buttons', i18nKey: 'play.qs_tab_buttons', icon: LayoutGrid },
  { id: 'host', i18nKey: 'play.qs_tab_host', icon: Monitor },
  { id: 'toolbar', i18nKey: 'play.qs_tab_toolbar', icon: Palette },
];

const COLOR_SPACE_OPTIONS = ['bt709', 'p3', 'bt2020'].map((value) => ({ value, label: COLOR_SPACE_LABELS[value] }));
const BIT_DEPTH_OPTIONS = [8, 10].map((value) => ({ value, label: `${value}-bit` }));
const HDR_OPTIONS = ['sdr', 'pq', 'hlg'].map((value) => ({ value, label: HDR_MODE_LABELS[value] }));

const BACKGROUND_FPS_CHOICES = BACKGROUND_FPS_OPTIONS.map((value) => ({ value, label: String(value) }));

const props = defineProps({
  preferredSide: { type: String, default: 'right' },
  open: { type: Boolean, default: false },
  streaming: { type: Boolean, default: true },
  initialTab: { type: String, default: 'media' },
  form: { type: Object, required: true },
  serverConfig: { type: Object, required: true },
  hudConfig: { type: Object, required: true },
  hudPresets: {
    type: /** @type {import('vue').PropType<Array<Record<string, any>>>} */ (Array),
    default: () => createDefaultHudPresets(),
  },
  hudState: { type: String, required: true },
  hasCustomHudPos: { type: Boolean, default: false },
  customButtonsState: { type: Object, required: true },
  customButtonsEditing: { type: Boolean, default: false },
  isMacHost: { type: Boolean, default: true },
  liveBitrateMbps: { type: Number, default: 20 },
  liveScale: { type: Number, default: 1.0 },
  liveLogicalPreview: { type: Object, default: null },
  negotiated: { type: Object, default: null },
  currentResolution: { type: Object, default: null },
  windowResolution: { type: Object, default: null },
  scaleUpdating: { type: Boolean, default: false },
  autoplayMuted: { type: Boolean, default: false },
  hasActiveMic: { type: Boolean, default: false },
  micMuted: { type: Boolean, default: false },
  micBlocked: { type: Boolean, default: false },
  isCoarsePointer: { type: Boolean, default: false },
  activeDisplayIndex: { type: Number, default: -1 },
  activeDisplayId: { type: String, default: '' },
  hasVirtualDisplay: { type: Boolean, default: false },
  canResizeActiveDisplay: { type: Boolean, default: true },
  displayBusy: { type: Boolean, default: false },
  displaysRefreshing: { type: Boolean, default: false },
  effectiveCursorMode: { type: String, default: 'remote' },
  localCursorSupported: { type: Boolean, default: true },
  webglActive: { type: Boolean, default: false },
  showPerfOverlay: { type: Boolean, default: false },
  viewportScale: { type: Number, default: 1 },
  disconnectingAll: { type: Boolean, default: false },
});

const streamLimits = computed(() => resolveHostStreamLimits(props.serverConfig));

const liveMaxHidpiScale = computed(() => {
  if (!props.isMacHost || !props.currentResolution) return 2.0;
  return computeMacOsMaxHidpiScale(props.currentResolution.width, props.currentResolution.height);
});

const activeScale = computed(
  () => HIDPI_SCALE_OPTIONS.find((opt) => Math.abs(props.liveScale - opt.value) < 0.005)?.value ?? 0
);
const scaleOptions = computed(() =>
  HIDPI_SCALE_OPTIONS.map((opt) => {
    const tooLarge = opt.value > liveMaxHidpiScale.value + 0.015 && opt.value !== activeScale.value;
    return {
      value: opt.value,
      label: opt.label,
      disabled: tooLarge,
      title: tooLarge ? t('play.hidpi_max_hint', { scale: formatScaleLabel(liveMaxHidpiScale.value) }) : '',
    };
  })
);
const scaleHint = computed(() => {
  if (resizeLocked.value) return t('play.hidpi_virtual_only_hint');
  const logical = props.liveLogicalPreview;
  return logical
    ? t('play.scale_logical_hint', { res: `${logical.width}×${logical.height}` })
    : t('play.scale_hint');
});

const physicalDisplays = computed(() =>
  (props.serverConfig?.displays || []).filter((d) => !d.isVirtual)
);
const activeDisplay = computed(() => {
  const list = props.serverConfig?.displays || [];
  return (
    (props.activeDisplayId && list.find((d) => d.id === props.activeDisplayId || d.name === props.activeDisplayId)) ||
    (props.activeDisplayIndex >= 0 ? list.find((d) => d.index === props.activeDisplayIndex) : null) ||
    null
  );
});
const displayKey = (d) => (d ? (d.isVirtual ? 'virtual' : `display-${d.index}`) : '');
const activeDisplayKey = computed(() => displayKey(activeDisplay.value));

const displayOptions = computed(() => {
  const size = (d) => (d?.width > 0 && d?.height > 0 ? `${d.width}×${d.height}` : '');
  const options = physicalDisplays.value.map((d) => ({
    value: displayKey(d),
    label: d.label || d.name || `#${d.index + 1}`,
    hint: [size(d), d.isPrimary ? t('play.primary_badge') : ''].filter(Boolean).join(' · '),
    icon: Monitor,
  }));
  if (props.streaming && props.serverConfig?.capabilities?.virtualDisplay) {
    const virtual = (props.serverConfig?.displays || []).find((d) => d.isVirtual);
    options.unshift({
      value: 'virtual',
      label: t('play.virtual_display_label'),
      hint: props.hasVirtualDisplay
        ? [size(virtual), t('play.virtual_display_hint')].filter(Boolean).join(' · ')
        : t('play.virtual_display_create_hint'),
      icon: MonitorSmartphone,
    });
  } else if (props.streaming && options.length === 0) {
    options.push({ value: 'display-0', label: '#1', hint: '', icon: Monitor });
  }
  return options;
});

function onSelectDisplay(key) {
  if (key === 'virtual') emit('switch-host-display', 'virtual');
  else emit('switch-host-display', physicalDisplays.value.find((d) => displayKey(d) === key) || 0);
}

const emit = defineEmits([
  'close',
  'toggle-audio-mute',
  'toggle-mic-mute',
  'volume-change',
  'update:liveBitrateMbps',
  'commit-live-bitrate',
  'toggle-live-abr',
  'toggle-live-adaptive-resolution',
  'apply-live-resolution',
  'fit-window-now',
  'toggle-scale-mode',
  'toggle-renderer',
  'toggle-perf-overlay',
  'request-idr',
  'sharpness-change',
  'select-live-scale',
  'reconnect',
  'switch-host-display',
  'destroy-virtual-display',
  'refresh-host-displays',
  'select-cursor-mode',
  'select-touch-mode',
  'reset-viewport-zoom',
  'toggle-custom-buttons',
  'open-custom-buttons-edit',
  'select-custom-profile',
  'open-custom-profile-manager',
  'open-custom-transfer',
  'reset-hud-position',
  'reset-hud-defaults',
  'save-hud-preset',
  'update-hud-preset',
  'delete-hud-preset',
  'restore-hud-presets',
  'set-hud-state',
  'send-host-combo',
  'start-host-switcher',
  'send-host-action',
  'tap-key',
  'disconnect',
  'disconnect-all',
]);

const drawerRef = ref(null);
const activeTab = ref(TABS.some((t) => t.id === props.initialTab) ? props.initialTab : 'media');
const { t } = useI18n();

const liveVideoProfileLabel = computed(() =>
  formatVideoProfileSummary(props.negotiated, { includeBaseline: true })
);
const liveAudioProfileLabel = computed(() => {
  const n = props.negotiated;
  const kbps = Number(n?.audioBitrateKbps ?? props.form.audioBitrateKbps) || 64;
  const ptime = Number(n?.audioPacketDurationMs ?? props.form.audioPacketDurationMs) || 20;
  const vbr = (n?.audioVbr ?? props.form.audioVbr) !== false;
  return `${kbps} kbps · ${ptime}ms${vbr ? ' · VBR' : ''}`;
});
const reconnectPending = computed(
  () => props.streaming && hasPendingReconnect(props.form, props.negotiated?.requested)
);

function discardReconnectSettings() {
  Object.assign(props.form, props.negotiated?.requested);
}

const labelled = (rows) =>
  rows.map(([value, key, hintKey]) => ({ value, label: t(key), hint: hintKey ? t(hintKey) : '' }));

const fitOptions = computed(() =>
  labelled([
    ['contain', 'play.video_fit_contain', 'play.video_fit_contain_hint'],
    ['cover', 'play.video_fit_cover', 'play.video_fit_cover_hint'],
    ['fill', 'play.video_fit_fill', 'play.video_fit_fill_hint'],
    ['native', 'play.hud_act_scale', 'play.video_fit_native_hint'],
  ])
);
const jitterOptions = computed(() =>
  labelled([
    ['ultra', 'play.jitter_ultra_short', 'play.jitter_ultra_hint'],
    ['balanced', 'play.jitter_balanced_short', 'play.jitter_balanced_hint'],
    ['smooth', 'play.jitter_smooth_short', 'play.jitter_smooth_hint'],
  ])
);
const backgroundFpsOptions = computed(() =>
  labelled([
    ['off', 'play.background_fps_off'],
    ['hidden', 'play.background_fps_hidden_short', 'play.background_fps_hidden_hint'],
    ['blur', 'play.background_fps_blur_short', 'play.background_fps_blur_hint'],
  ])
);
const rangeOptions = computed(() =>
  labelled([
    [false, 'play.color_range_limited_short', 'play.color_range_limited_hint'],
    [true, 'play.color_range_full_short', 'play.color_range_full_hint'],
  ])
);
const packetOptions = computed(() =>
  labelled([
    [10, 'play.audio_ptime_10_short', 'play.audio_ptime_10_hint'],
    [20, 'play.audio_ptime_20_short', 'play.audio_ptime_20_hint'],
    [40, 'play.audio_ptime_40_short', 'play.audio_ptime_40_hint'],
  ])
);
const mouseOptions = computed(() =>
  labelled([
    ['desktop', 'play.mouse_desktop_short', 'play.mouse_desktop_hint'],
    ['gaming', 'play.mouse_gaming_short', 'play.mouse_gaming_hint'],
  ])
);
const cursorOptions = computed(() => {
  // Gaming mode locks the pointer, which leaves no local cursor to show
  const locked = props.form.mouseMode === 'gaming';
  const usable = props.localCursorSupported || props.form.touchMode === 'trackpad';
  const localHint = locked
    ? 'play.cursor_local_gaming_hint'
    : !usable
      ? 'play.cursor_local_touch_hint'
      : props.serverConfig?.capabilities?.localCursor
        ? 'play.cursor_local_hint'
        : 'play.cursor_local_basic_hint';
  return [
    { value: 'local', label: t('play.cursor_local_short'), hint: t(localHint), disabled: locked },
    { value: 'remote', label: t('play.cursor_remote'), hint: t('play.cursor_remote_hint') },
  ];
});
const chromaOptions = computed(() => [
  { value: '420', label: '4:2:0', hint: t('play.chroma_420_hint') },
  { value: '444', label: '4:4:4', hint: t('play.chroma_444_hint') },
]);
const audioBitrateOptions = computed(() =>
  AUDIO_BITRATE_PRESETS.map((opt) => ({ value: opt.value, label: String(opt.value), hint: t(opt.i18nKey) }))
);
const profileOptions = computed(() => visibleCustomProfiles.value.map((p) => ({ value: p.id, label: p.name })));

/** Key combinations the browser or this computer would otherwise swallow. */
const hostKeys = computed(() => {
  const combo = (label, modifiers, vk, mask) => ({ label, run: () => emit('send-host-combo', modifiers, vk, mask) });
  const switcher = (label, modifiers) => ({
    label,
    run: () => emit('start-host-switcher', { label, modifiers, vk: 0x09 }),
  });
  const tap = (label, vk) => ({ label, run: () => emit('tap-key', vk) });
  const platformKeys = props.isMacHost
    ? [
        combo(t('play.action_switch_ime'), [0xa2], 0x20, 0x02),
        combo('⌘ Space', [0x5b], 0x20, 0x08),
        switcher('⌘ Tab', [0x5b]),
        combo(t('play.action_force_quit'), [0x5b, 0xa4], 0x1b, 0x0c),
      ]
    : [
        combo(t('play.action_switch_ime'), [0x5b], 0x20, 0x08),
        combo(t('play.action_show_desktop'), [0x5b], 0x44, 0x08),
        switcher('Alt+Tab', [0xa4]),
        combo(t('play.action_task_manager'), [0xa2, 0xa0], 0x1b, 0x03),
      ];
  return [...platformKeys, tap('Esc', 0x1b), tap('Tab', 0x09)];
});

/** Touch settings only make sense on hardware that has a touchscreen. */
const hasTouchscreen =
  props.isCoarsePointer || (typeof navigator !== 'undefined' && Number(navigator.maxTouchPoints) > 0);

const resizeLocked = computed(() => props.streaming && !props.canResizeActiveDisplay);

/** Opening the microphone needs a reconnect, but switching it off must stop recording at once. */
function onToggleUseMic(on) {
  props.form.enableMic = on;
  if (props.hasActiveMic && props.micMuted === on) emit('toggle-mic-mute');
}

/** Following starts from the current window size, not only from the next time it changes. */
function onToggleFollowWindow(on) {
  props.form.dynamicResize = on;
  if (on) emit('fit-window-now');
}

function onSelectFit(mode) {
  const isNative = props.form.scaleMode === 'native';
  if ((mode === 'native') !== isNative) emit('toggle-scale-mode');
  if (mode !== 'native') props.form.videoFitMode = mode;
}

const videoProfileFallback = computed(() => getVideoProfileFallbacks(props.form, props.negotiated));
const videoProfileFallbackNotice = computed(() =>
  videoProfileFallback.value.hasFallback
    ? t('play.video_profile_fallback_toast', {
        actual: videoProfileFallback.value.actualLabel,
        requested: videoProfileFallback.value.missing.join(' / '),
      })
    : ''
);

watch(
  () => props.initialTab,
  (next) => {
    if (TABS.some((t) => t.id === next)) {
      activeTab.value = next;
    }
  }
);

function setActiveTab(tabId) {
  if (TABS.some((t) => t.id === tabId)) {
    activeTab.value = tabId;
  }
}

function onSelectTouchMode(mode) {
  props.form.touchMode = mode;
  emit('select-touch-mode', mode);
}

function onLockHost() {
  if (props.isMacHost) emit('send-host-combo', [0xa2, 0x5b], 0x51, 0x0a);
  else emit('send-host-action', 'lock');
}

const visibleCustomProfiles = computed(() =>
  getVisibleProfilesForPlatform(props.customButtonsState?.profiles || [], props.serverConfig?.platform || '')
);

function containsNode(node) {
  return Boolean(drawerRef.value?.containsNode?.(node));
}

const tabListRef = ref(null);

/** Entry point when the panel is opened from the keyboard. */
function focusActiveTab() {
  tabListRef.value?.querySelector('[aria-selected="true"]')?.focus({ preventScroll: true });
}

defineExpose({
  containsNode,
  focusActiveTab,
  setActiveTab,
});
</script>

<style scoped>
.play-qs-tabs {
  display: grid;
  grid-template-columns: repeat(6, minmax(0, 1fr));
  gap: 2px;
  padding: var(--play-space-2) var(--play-space-3);
}

.play-qs-tab {
  display: flex;
  flex-direction: column;
  align-items: center;
  justify-content: center;
  gap: 4px;
  min-width: 0;
  min-height: 48px;
  padding: 0;
  border: none;
  border-radius: var(--play-radius-control);
  background: transparent;
  color: var(--play-text-muted);
  font-size: var(--play-font-note);
  font-weight: 500;
  line-height: 14px;
  white-space: nowrap;
  cursor: pointer;
  transition: background-color 140ms ease, color 140ms ease;
}

@media (hover: hover) {
  .play-qs-tab:hover:not(.active) {
    background: var(--play-surface-control);
    color: var(--play-text);
  }
}

.play-qs-tab.active {
  background: var(--play-accent-soft);
  color: var(--play-accent-text);
}

.play-qs-fields {
  display: flex;
  flex-direction: column;
  gap: var(--play-space-5);
}

.play-qs-divider-tight {
  margin-top: 0;
}

/* Rows that follow an option list, which already has its own edges */
.play-qs-rows-loose {
  margin-top: var(--play-space-2);
}

.play-qs-grid-after {
  margin-top: var(--play-space-3);
}

.play-qs-head-btn {
  margin: -6px -6px -6px 0;
}

.play-qs-mic-blocked {
  margin-top: var(--play-space-4);
}

.play-qs-mic-blocked > span {
  flex: 1;
}

.play-qs-reconnect {
  display: flex;
  align-items: center;
  gap: var(--play-space-3);
}

.play-qs-reconnect > .play-ui-label {
  flex: 1;
  min-width: 0;
}

.play-qs-shortcuts {
  display: grid;
  grid-template-columns: repeat(2, minmax(0, 1fr));
  gap: var(--play-space-3) var(--play-space-5);
  margin: 0;
}

.play-qs-shortcuts > div {
  display: flex;
  align-items: center;
  gap: var(--play-space-3);
  min-width: 0;
}

.play-qs-shortcuts dd {
  margin: 0;
}

.play-qs-kbd {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  flex-shrink: 0;
  width: 24px;
  height: 24px;
  border-radius: var(--play-radius-sm);
  background: var(--play-surface-control);
  border: 1px solid var(--play-border);
  color: var(--play-text);
  font-size: var(--play-font-note);
  font-weight: 600;
}

@media (max-height: 500px) {
  .play-qs-tabs {
    padding: var(--play-space-1) var(--play-space-3);
  }

  .play-qs-tab {
    flex-direction: row;
    min-height: 36px;
  }
}
</style>
