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
      <SlidersHorizontal :size="15" />
    </template>

    <!-- One place to apply, whichever tab the change was made on -->
    <template v-if="reconnectPending" #footer>
      <div class="play-qs-reconnect">
        <span>{{ $t('play.reconnect_pending') }}</span>
        <button type="button" class="play-ui-link-btn" @click="discardReconnectSettings">
          {{ $t('play.reconnect_discard') }}
        </button>
        <button type="button" class="play-ui-chip play-ui-chip-primary" @click="emit('reconnect')">
          <RefreshCw :size="12" />{{ $t('play.reconnect_now') }}
        </button>
      </div>
    </template>

    <!-- Tabs -->
    <template #subheader>
      <div class="play-qs-tabs-wrap">
        <div ref="tabListRef" class="play-ui-segmented play-ui-segmented-6" role="tablist">
          <button
            v-for="tab in TABS"
            :key="tab.id"
            type="button"
            role="tab"
            class="play-ui-segmented-btn play-qs-tab"
            :class="{ active: activeTab === tab.id }"
            :aria-selected="activeTab === tab.id"
            @click="activeTab = tab.id"
          >
            <component :is="tab.icon" :size="12" />
            <span>{{ $t(tab.i18nKey) }}</span>
          </button>
        </div>
      </div>
    </template>

    <!-- TAB: Video -->
    <template v-if="activeTab === 'media'">
      <div class="play-ui-stack">
        <section class="play-ui-card">
          <PlayBitrateControl
            variant="drawer"
            :model-value="liveBitrateMbps"
            :presets="BITRATE_QUICK_PRESETS"
            :min-mbps="streamLimits.minBitrateMbps"
            :max-mbps="streamLimits.maxBitrateMbps"
            @update:model-value="emit('update:liveBitrateMbps', $event)"
            @commit="emit('commit-live-bitrate', $event)"
          />
          <div class="play-ui-row-list play-qs-rows">
            <PlaySwitchRow
              :label="$t('play.auto_bitrate')"
              :model-value="Boolean(form.enableAbr)"
              @update:model-value="emit('toggle-live-abr', $event)"
            />
            <PlaySwitchRow
              v-if="serverConfig.capabilities.adaptiveResolution"
              :label="$t('play.adaptive_resolution_chip')"
              :model-value="Boolean(form.enableAdaptiveResolution)"
              @update:model-value="emit('toggle-live-adaptive-resolution', $event)"
            />
          </div>
        </section>

        <section class="play-ui-card">
          <PlayResolutionPicker
            variant="drawer"
            :active="open"
            :current-resolution="currentResolution"
            :fallback-width="form.customWidth"
            :fallback-height="form.customHeight"
            :disabled="resizeLocked"
            :disabled-hint="$t('play.resize_virtual_only_hint')"
            @apply="emit('apply-live-resolution', $event)"
          />
          <div class="play-ui-row-list play-qs-rows">
            <PlaySwitchRow
              :label="$t('play.dynamic_resize')"
              :hint="resizeLocked ? $t('play.resize_virtual_only_hint') : ''"
              :model-value="Boolean(form.dynamicResize && canResizeActiveDisplay)"
              :disabled="resizeLocked"
              @update:model-value="onToggleFollowWindow"
            />
          </div>

          <template v-if="serverConfig.capabilities.hidpiScale">
            <div class="play-ui-divider"></div>
            <div class="play-ui-subblock">
              <div class="play-ui-subhead">
                <span class="play-ui-setting-label">
                  {{ $t('play.scale') }}
                  <strong class="play-ui-value-pill">{{ formatScaleLabel(liveScale) }}</strong>
                  <span v-if="liveLogicalPreview" class="play-qs-meta">
                    {{ liveLogicalPreview.width }}×{{ liveLogicalPreview.height }}
                  </span>
                </span>
                <span v-if="scaleUpdating" class="play-qs-meta">…</span>
                <span v-else-if="resizeLocked" class="play-qs-meta">{{ $t('play.hidpi_virtual_only_hint') }}</span>
                <span v-else-if="liveMaxHidpiScale < 1.995" class="play-qs-meta">
                  {{ $t('play.hidpi_max_hint', { scale: formatScaleLabel(liveMaxHidpiScale) }) }}
                </span>
              </div>
              <div class="play-ui-chips">
                <button
                  v-for="opt in HIDPI_SCALE_OPTIONS"
                  :key="opt.value"
                  type="button"
                  class="play-ui-chip play-ui-chip-compact"
                  :class="{ active: Math.abs(liveScale - opt.value) < 0.005 }"
                  :style="opt.value > liveMaxHidpiScale + 0.015 ? { opacity: 0.55 } : undefined"
                  :disabled="scaleUpdating || resizeLocked"
                  @click="emit('select-live-scale', opt.value)"
                >
                  {{ opt.label }}
                </button>
              </div>
            </div>
          </template>
        </section>

        <section class="play-ui-card">
          <PlayChoice
            :label="$t('play.video_fit_mode')"
            :options="fitOptions"
            :model-value="form.scaleMode === 'native' ? 'native' : form.videoFitMode || 'contain'"
            @update:model-value="onSelectFit"
          />
          <div class="play-ui-divider"></div>
          <PlayChoice :label="$t('play.jitter_mode')" :options="jitterOptions" v-model="form.jitterMode" />
          <div class="play-ui-row-list play-qs-rows">
            <PlaySwitchRow
              :label="$t('play.hud_act_renderer')"
              :hint="$t('play.renderer_webgl_hint')"
              :model-value="webglActive"
              @update:model-value="emit('toggle-renderer')"
            />
            <div v-if="webglActive" class="play-ui-setting-row">
              <span class="play-ui-setting-label">
                {{ $t('play.sharpness') }}
                <strong class="play-ui-value-pill">{{ Math.round(form.sharpness * 100) }}%</strong>
              </span>
              <PlayRange
                class="play-range-half"
                min="0"
                max="0.75"
                step="0.05"
                :aria-label="$t('play.sharpness')"
                v-model="form.sharpness"
                @input="emit('sharpness-change')"
              />
            </div>
            <PlaySwitchRow
              v-if="hasTouchscreen || form.portraitSplitLayout"
              :label="$t('play.portrait_split_layout')"
              v-model="form.portraitSplitLayout"
            />
          </div>
        </section>

        <PlayCollapseCard :title="$t('play.video_profile_section')" :initially-open="videoProfileFallback.hasFallback">
          <template #summary>
            <strong
              v-if="liveVideoProfileLabel"
              class="play-ui-value-pill"
              :class="{ 'play-ui-value-pill-warn': streaming && videoProfileFallback.hasFallback }"
            >
              {{ liveVideoProfileLabel }}
            </strong>
          </template>
          <p class="play-qs-note">{{ $t('play.after_reconnect_hint') }}</p>
          <div v-if="streaming && videoProfileFallbackNotice" class="play-ui-notice play-ui-notice-warn">
            <span class="play-ui-notice-dot" aria-hidden="true">!</span>
            <span>{{ videoProfileFallbackNotice }}</span>
          </div>
          <PlayChoice inline :label="$t('play.color_space')" :options="COLOR_SPACE_OPTIONS" v-model="form.colorSpace" />
          <PlayChoice inline :label="$t('play.bit_depth')" :options="BIT_DEPTH_OPTIONS" v-model="form.bitDepth" />
          <PlayChoice
            inline
            :label="$t('play.chroma_subsampling')"
            :options="CHROMA_OPTIONS"
            v-model="form.chromaSubsampling"
          />
          <PlayChoice inline :label="$t('play.hdr_mode')" :options="HDR_OPTIONS" v-model="form.hdrMode" />
          <PlayChoice inline :label="$t('play.color_range')" :options="rangeOptions" v-model="form.fullRange" />
        </PlayCollapseCard>

        <section class="play-ui-card">
          <PlayChoice
            :label="$t('play.background_fps_mode')"
            :options="backgroundFpsOptions"
            v-model="form.backgroundFpsMode"
          />
          <div v-if="form.backgroundFpsMode !== 'off'" class="play-ui-chips play-qs-mt">
            <button
              v-for="fpsVal in BACKGROUND_FPS_OPTIONS"
              :key="fpsVal"
              type="button"
              class="play-ui-chip play-ui-chip-compact"
              :class="{ active: Number(form.backgroundFps) === fpsVal }"
              @click="form.backgroundFps = fpsVal"
            >
              {{ fpsVal }} FPS
            </button>
          </div>
          <div class="play-ui-row-list play-qs-rows">
            <PlaySwitchRow
              :label="$t('play.perf_overlay')"
              :model-value="showPerfOverlay"
              @update:model-value="emit('toggle-perf-overlay')"
            />
            <div class="play-ui-setting-row">
              <span class="play-ui-setting-label">{{ $t('play.picture_glitch_label') }}</span>
              <button type="button" class="play-ui-chip play-ui-chip-compact" @click="emit('request-idr')">
                <RefreshCw :size="12" />{{ $t('play.hud_act_refresh') }}
              </button>
            </div>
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
          <div class="play-ui-row-list play-qs-rows">
            <PlaySwitchRow :label="$t('play.mute_on_focus_loss')" v-model="form.muteOnFocusLoss" />
            <PlaySwitchRow
              :label="$t('play.host_audio')"
              :hint="$t('play.after_reconnect_hint')"
              v-model="form.hostAudio"
            />
          </div>
        </section>

        <section class="play-ui-card">
          <div class="play-ui-card-head">
            <span class="play-ui-card-title">{{ $t('play.audio_mic_section') }}</span>
          </div>
          <p v-if="!serverConfig.micEnabled" class="play-qs-note">{{ $t('play.audio_mic_disabled_hint') }}</p>
          <template v-else>
            <PlaySoundRow
              v-if="hasActiveMic"
              kind="mic"
              :mic-muted="micMuted"
              @toggle="emit('toggle-mic-mute')"
            />
            <div class="play-ui-row-list" :class="{ 'play-qs-rows': hasActiveMic }">
              <PlaySwitchRow
                :label="$t('play.enable_mic')"
                :hint="$t('play.after_reconnect_hint')"
                :model-value="Boolean(form.enableMic)"
                @update:model-value="onToggleUseMic"
              />
            </div>
            <div v-if="micBlocked && form.enableMic" class="play-ui-notice play-ui-notice-warn play-qs-mt">
              <span class="play-ui-notice-dot" aria-hidden="true">!</span>
              <span class="play-qs-notice-text">{{ $t('play.mic_blocked_hint') }}</span>
              <button type="button" class="play-ui-link-btn" @click="emit('reconnect')">
                {{ $t('play.mic_blocked_retry') }}
              </button>
            </div>
          </template>
        </section>

        <PlayCollapseCard :title="$t('play.audio_encoding_section')">
          <template #summary>
            <strong v-if="liveAudioProfileLabel" class="play-ui-value-pill">{{ liveAudioProfileLabel }}</strong>
          </template>
          <p class="play-qs-note">{{ $t('play.after_reconnect_hint') }}</p>
          <div class="play-ui-subblock">
            <span class="play-ui-sub-label">{{ $t('play.audio_bitrate') }}</span>
            <div class="play-qs-audio-bitrate-grid">
              <button
                v-for="opt in AUDIO_BITRATE_PRESETS"
                :key="opt.value"
                type="button"
                class="play-ui-chip play-ui-chip-compact"
                :class="{ active: Number(form.audioBitrateKbps) === opt.value }"
                :title="$t(opt.i18nKey)"
                @click="form.audioBitrateKbps = opt.value"
              >
                {{ opt.value }} kbps
              </button>
            </div>
          </div>
          <PlayChoice
            :label="$t('play.audio_packet_duration')"
            :options="packetOptions"
            :model-value="Number(form.audioPacketDurationMs)"
            @update:model-value="form.audioPacketDurationMs = $event"
          />
          <div class="play-ui-row-list">
            <PlaySwitchRow :label="$t('play.audio_vbr')" v-model="form.audioVbr" />
            <PlaySwitchRow :label="$t('play.audio_silence_suppression')" v-model="form.audioSilenceSuppression" />
          </div>
        </PlayCollapseCard>
      </div>
    </template>

    <!-- TAB: Input -->
    <template v-else-if="activeTab === 'input'">
      <div class="play-ui-stack">
        <section class="play-ui-card">
          <div class="play-ui-card-head">
            <span class="play-ui-card-title">{{ $t('play.input_mouse_section') }}</span>
          </div>
          <div class="play-qs-choices">
            <PlayChoice
              inline
              :label="$t('play.cursor_mode_label')"
              :options="cursorOptions"
              :model-value="effectiveCursorMode"
              @update:model-value="emit('select-cursor-mode', $event)"
            />
            <PlayChoice inline :label="$t('play.mouse_mode')" :options="mouseOptions" v-model="form.mouseMode" />
          </div>
          <div class="play-ui-row-list play-qs-rows">
            <PlaySwitchRow :label="$t('play.swap_mouse_buttons')" v-model="form.swapMouseButtons" />
            <PlaySwitchRow :label="$t('play.reverse_scroll')" v-model="form.reverseScroll" />
          </div>
        </section>

        <section v-if="hasTouchscreen || viewportScale > 1.02" class="play-ui-card">
          <div class="play-ui-card-head">
            <span class="play-ui-card-title">{{ $t('play.input_touch_section') }}</span>
            <button v-if="viewportScale > 1.02" type="button" class="play-ui-link-btn" @click="emit('reset-viewport-zoom')">
              {{ $t('play.reset_zoom') }} ({{ viewportScale.toFixed(1) }}×)
            </button>
          </div>
          <PlayTouchModePicker
            variant="drawer"
            :mode="form.touchMode"
            :sensitivity="form.trackpadSensitivity"
            @select="onSelectTouchMode"
            @update:sensitivity="form.trackpadSensitivity = $event"
          />
          <div class="play-ui-row-list play-qs-rows">
            <PlaySwitchRow :label="$t('play.keyboard_lift')" v-model="form.keyboardLift" />
          </div>
        </section>

        <section class="play-ui-card">
          <div class="play-ui-card-head">
            <span class="play-ui-card-title">{{ $t('play.input_keyboard_section') }}</span>
          </div>
          <div class="play-ui-row-list">
            <PlaySwitchRow
              :label="$t('play.swap_ctrl_meta_named', { key: isMacHost ? 'Cmd' : 'Win' })"
              v-model="form.swapCtrlMeta"
            />
          </div>
          <div class="play-ui-divider"></div>
          <div class="play-ui-subhead play-qs-shortcuts-head">
            <span class="play-ui-sub-label">{{ $t('play.shortcuts_title') }}</span>
            <span class="play-qs-shortcuts-prefix">Ctrl + Alt + Shift +</span>
          </div>
          <div class="play-qs-shortcuts-grid">
            <div v-for="item in SHORTCUT_HINTS" :key="item.key" class="play-qs-shortcut-item">
              <kbd class="play-qs-kbd">{{ item.key }}</kbd>
              <span class="play-qs-shortcut-label">{{ $t(item.i18nKey) }}</span>
            </div>
          </div>
        </section>
      </div>
    </template>

    <!-- TAB: Host -->
    <template v-else-if="activeTab === 'host'">
      <div class="play-ui-stack">
        <section v-if="streaming || serverConfig.displays.length > 0" class="play-ui-card">
          <div class="play-ui-card-head">
            <span class="play-ui-card-title">{{ $t('play.host_display') }}</span>
            <div class="play-qs-inline">
              <button
                v-if="streaming && hasVirtualDisplay"
                type="button"
                class="play-qs-inline-btn play-qs-inline-btn-danger"
                :title="$t('play.destroy_virtual_display')"
                :aria-label="$t('play.destroy_virtual_display')"
                :disabled="displayBusy"
                @click="emit('destroy-virtual-display')"
              >
                <Trash2 :size="11" />
                <span>{{ $t('play.destroy_virtual_display') }}</span>
              </button>
              <button
                type="button"
                class="play-qs-inline-btn"
                :title="$t('play.refresh_displays')"
                :aria-label="$t('play.refresh_displays')"
                :disabled="displaysRefreshing"
                @click="emit('refresh-host-displays')"
              >
                <RefreshCw :size="11" :class="{ 'play-ui-spin': displaysRefreshing }" />
              </button>
            </div>
          </div>
          <div class="play-ui-chips">
            <button
              v-if="streaming && serverConfig.capabilities?.virtualDisplay"
              type="button"
              class="play-ui-chip"
              :class="{ active: activeDisplayIsVirtual }"
              :disabled="displayBusy"
              :title="$t('play.virtual_display_label')"
              @click="emit('switch-host-display', 'virtual')"
            >
              <Monitor :size="12" />{{ $t('play.virtual_display_label') }}
            </button>
            <button
              v-for="d in physicalDisplays"
              :key="d.id || d.name || d.index"
              type="button"
              class="play-ui-chip"
              :class="{ active: isPhysicalDisplayActive(d) }"
              :disabled="displayBusy"
              :title="d.label && d.name && d.label !== d.name ? `${d.label} (${d.name})` : (d.label || d.name || `#${d.index + 1}`)"
              @click="emit('switch-host-display', d)"
            >
              <Monitor :size="12" />{{ d.label || d.name || `#${d.index + 1}` }}<span v-if="d.isPrimary" class="play-chip-sub"> · {{ $t('play.primary_badge') }}</span>
            </button>
            <button
              v-if="streaming && physicalDisplays.length === 0 && !serverConfig.capabilities?.virtualDisplay"
              type="button"
              class="play-ui-chip"
              @click="emit('switch-host-display', 0)"
            >
              <Monitor :size="12" />#1
            </button>
          </div>
        </section>

        <section class="play-ui-card">
          <div class="play-ui-card-head">
            <span class="play-ui-card-title">{{ $t('play.host_send_keys') }}</span>
          </div>
          <div class="play-ui-chips">
            <template v-if="isMacHost">
              <button type="button" class="play-ui-chip" @click="emit('send-host-combo', [0xa2], 0x20, 0x02)">
                {{ $t('play.action_switch_ime') }}
              </button>
              <button type="button" class="play-ui-chip" @click="emit('send-host-combo', [0x5b], 0x20, 0x08)">⌘ Space</button>
              <button
                type="button"
                class="play-ui-chip"
                @click="emit('start-host-switcher', { label: '⌘ Tab', modifiers: [0x5b], vk: 0x09 })"
              >
                ⌘ Tab
              </button>
              <button type="button" class="play-ui-chip" @click="emit('send-host-combo', [0x5b, 0xa4], 0x1b, 0x0c)">
                {{ $t('play.action_force_quit') }}
              </button>
            </template>
            <template v-else>
              <button type="button" class="play-ui-chip" @click="emit('send-host-combo', [0x5b], 0x20, 0x08)">
                {{ $t('play.action_switch_ime') }}
              </button>
              <button type="button" class="play-ui-chip" @click="emit('send-host-combo', [0x5b], 0x44, 0x08)">
                {{ $t('play.action_show_desktop') }}
              </button>
              <button
                type="button"
                class="play-ui-chip"
                @click="emit('start-host-switcher', { label: 'Alt+Tab', modifiers: [0xa4], vk: 0x09 })"
              >
                Alt+Tab
              </button>
              <button type="button" class="play-ui-chip" @click="emit('send-host-combo', [0xa2, 0xa0], 0x1b, 0x03)">
                {{ $t('play.action_task_manager') }}
              </button>
            </template>
            <button type="button" class="play-ui-chip" @click="emit('tap-key', 0x1b)">Esc</button>
            <button type="button" class="play-ui-chip" @click="emit('tap-key', 0x09)">Tab</button>
          </div>
        </section>

        <section class="play-ui-card">
          <div class="play-ui-card-head">
            <span class="play-ui-card-title">{{ $t('play.host_power') }}</span>
          </div>
          <div class="play-ui-chips">
            <button type="button" class="play-ui-chip" @click="onLockHost">{{ $t('play.action_lock_screen') }}</button>
            <button type="button" class="play-ui-chip" @click="emit('send-host-action', 'wake_display')">
              {{ $t('play.action_wake_display') }}
            </button>
            <button type="button" class="play-ui-chip" @click="emit('send-host-action', 'sleep_display')">
              {{ $t('play.action_sleep_display') }}
            </button>
            <button
              type="button"
              class="play-ui-chip"
              :class="{ 'play-ui-chip-danger': sleepArmed }"
              @click="onConfirmSleepHost"
            >
              {{ sleepArmed ? $t('play.action_sleep_confirm') : $t('play.action_sleep_host') }}
            </button>
          </div>
        </section>

        <section class="play-ui-card">
          <div class="play-ui-card-head">
            <span class="play-ui-card-title">{{ $t('play.host_connection') }}</span>
          </div>
          <div class="play-ui-chips">
            <button type="button" class="play-ui-chip play-qs-chip-leave" @click="emit('disconnect')">
              <PhoneOff :size="12" />{{ $t('play.disconnect') }}
            </button>
            <button
              type="button"
              class="play-ui-chip play-qs-chip-leave"
              :disabled="disconnectingAll"
              :title="$t('play.disconnect_all_hint')"
              @click="emit('disconnect-all')"
            >
              <Power :size="12" />{{ disconnectingAll ? $t('play.disconnecting_all') : $t('play.disconnect_all') }}
            </button>
          </div>
          <p class="play-qs-note play-qs-mt">{{ $t('play.disconnect_all_note') }}</p>
        </section>
      </div>
    </template>

    <!-- TAB: On-screen buttons -->
    <template v-else-if="activeTab === 'buttons'">
      <div class="play-ui-stack">
        <section class="play-ui-card">
          <div class="play-ui-setting-row">
            <span class="play-ui-setting-label">{{ $t('play.custom_buttons') }}</span>
            <div class="play-qs-switch-inline">
              <button
                type="button"
                class="play-ui-chip play-ui-chip-compact"
                :class="{ active: customButtonsEditing }"
                @click="emit('open-custom-buttons-edit')"
              >
                {{ $t('play.custom_edit_layout') }}
              </button>
              <button
                type="button"
                role="switch"
                :aria-checked="Boolean(customButtonsState.enabled)"
                class="play-ui-switch"
                :class="{ active: Boolean(customButtonsState.enabled) }"
                @click="emit('toggle-custom-buttons')"
              >
                <span class="play-ui-switch-thumb"></span>
              </button>
            </div>
          </div>

          <div class="play-ui-divider"></div>

          <div class="play-qs-row">
            <span class="play-ui-setting-label">
              {{ $t('play.custom_global_opacity') }}
              <strong class="play-ui-value-pill">{{ Math.round(customButtonsState.globalOpacity * 100) }}%</strong>
            </span>
          </div>
          <PlayRange
            min="0.25"
            max="1"
            step="0.05"
            :disabled="!customButtonsState.enabled"
            v-model="customButtonsState.globalOpacity"
          />
        </section>

        <section class="play-ui-card">
          <div class="play-ui-card-head">
            <span class="play-ui-card-title">{{ $t('play.custom_profile') }}</span>
          </div>
          <div class="play-ui-chips">
            <button
              v-for="p in visibleCustomProfiles"
              :key="p.id"
              type="button"
              class="play-ui-chip"
              :class="{ active: customButtonsState.activeProfileId === p.id }"
              @click="emit('select-custom-profile', p.id)"
            >
              {{ p.name }}
            </button>
          </div>
          <div class="play-ui-divider"></div>
          <div class="play-ui-chips">
            <button type="button" class="play-ui-chip" @click="emit('open-custom-profile-manager')">
              {{ $t('play.custom_manage_profiles') }}
            </button>
            <button type="button" class="play-ui-chip" @click="emit('open-custom-transfer', 'import')">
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
        :show-reset-button="true"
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
import { computed, onBeforeUnmount, ref, watch } from 'vue';
import { useI18n } from 'vue-i18n';
import {
  Gamepad2,
  LayoutGrid,
  Monitor,
  Palette,
  PhoneOff,
  Power,
  RefreshCw,
  SlidersHorizontal,
  Trash2,
  Tv,
  Volume2,
} from 'lucide-vue-next';
import PlayDrawer from './PlayDrawer.vue';
import HudCustomizerBody from './HudCustomizerBody.vue';
import { createDefaultHudPresets } from './hud_config.js';
import PlayBitrateControl from './PlayBitrateControl.vue';
import PlayChoice from './PlayChoice.vue';
import PlayCollapseCard from './PlayCollapseCard.vue';
import PlayResolutionPicker from './PlayResolutionPicker.vue';
import PlaySoundRow from './PlaySoundRow.vue';
import PlaySwitchRow from './PlaySwitchRow.vue';
import PlayTouchModePicker from './PlayTouchModePicker.vue';
import { getVisibleProfilesForPlatform } from './custom_buttons.js';
import {
  AUDIO_BITRATE_PRESETS,
  BITRATE_QUICK_PRESETS,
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
import PlayRange from './PlayRange.vue';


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
const CHROMA_OPTIONS = [
  { value: '420', label: '4:2:0' },
  { value: '444', label: '4:4:4' },
];
const HDR_OPTIONS = ['sdr', 'pq', 'hlg'].map((value) => ({ value, label: HDR_MODE_LABELS[value] }));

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

const physicalDisplays = computed(() =>
  (props.serverConfig?.displays || []).filter((d) => !d.isVirtual)
);

const activeDisplayIsVirtual = computed(() => {
  const list = props.serverConfig?.displays || [];
  const active =
    (props.activeDisplayId && list.find((d) => d.id === props.activeDisplayId || d.name === props.activeDisplayId)) ||
    (props.activeDisplayIndex >= 0 ? list.find((d) => d.index === props.activeDisplayIndex) : null);
  return Boolean(active?.isVirtual);
});

function isPhysicalDisplayActive(d) {
  if (!d) return false;
  if (props.activeDisplayId) {
    return d.id === props.activeDisplayId || d.name === props.activeDisplayId;
  }
  return props.activeDisplayIndex === d.index;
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

const labelled = (pairs) => pairs.map(([value, key]) => ({ value, label: t(key) }));

const fitOptions = computed(() =>
  labelled([
    ['contain', 'play.video_fit_contain'],
    ['cover', 'play.video_fit_cover'],
    ['fill', 'play.video_fit_fill'],
    ['native', 'play.hud_act_scale'],
  ])
);
const jitterOptions = computed(() =>
  labelled([
    ['ultra', 'play.jitter_ultra_short'],
    ['balanced', 'play.jitter_balanced_short'],
    ['smooth', 'play.jitter_smooth_short'],
  ])
);
const backgroundFpsOptions = computed(() =>
  labelled([
    ['off', 'play.background_fps_off'],
    ['hidden', 'play.background_fps_hidden_short'],
    ['blur', 'play.background_fps_blur_short'],
  ])
);
const rangeOptions = computed(() =>
  labelled([
    [false, 'play.color_range_limited_short'],
    [true, 'play.color_range_full_short'],
  ])
);
const packetOptions = computed(() =>
  labelled([
    [10, 'play.audio_ptime_10_short'],
    [20, 'play.audio_ptime_20_short'],
    [40, 'play.audio_ptime_40_short'],
  ])
);
const mouseOptions = computed(() =>
  labelled([
    ['desktop', 'play.mouse_desktop_short'],
    ['gaming', 'play.mouse_gaming_short'],
  ])
);
const cursorOptions = computed(() => {
  const usable = props.localCursorSupported || props.form.touchMode === 'trackpad';
  const hint = !usable
    ? t('play.cursor_local_touch_hint')
    : props.serverConfig?.capabilities?.localCursor
      ? ''
      : t('play.cursor_local_basic_hint');
  return [
    { value: 'remote', label: t('play.cursor_remote') },
    { value: 'local', label: t('play.cursor_local_short'), title: hint },
  ];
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

/** Following the window also fits it right away; picking a fixed size turns following off. */
function onToggleFollowWindow(on) {
  if (on) emit('fit-window-now');
  else props.form.dynamicResize = false;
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
const sleepArmed = ref(false);
let sleepArmTimer = null;

function clearSleepArm() {
  if (sleepArmTimer) {
    clearTimeout(sleepArmTimer);
    sleepArmTimer = null;
  }
  sleepArmed.value = false;
}

watch(
  () => props.open,
  (isOpen) => {
    if (!isOpen) clearSleepArm();
  }
);

onBeforeUnmount(clearSleepArm);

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

function onConfirmSleepHost() {
  if (!sleepArmed.value) {
    sleepArmed.value = true;
    clearTimeout(sleepArmTimer);
    sleepArmTimer = setTimeout(() => {
      sleepArmTimer = null;
      sleepArmed.value = false;
    }, 4000);
    return;
  }
  clearSleepArm();
  emit('send-host-action', 'sleep');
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
/* ---------- Tab Bar ---------- */
.play-qs-tabs-wrap {
  padding: var(--play-space-2) var(--play-space-4);
}

.play-qs-tab {
  gap: 3px;
  padding: 5px 2px;
  font-size: var(--play-font-sm);
  font-weight: 600;
}

.play-qs-audio-bitrate-grid {
  display: grid;
  grid-template-columns: repeat(3, minmax(0, 1fr));
  gap: var(--play-space-2);
}

.play-qs-tab span {
  overflow: hidden;
  text-overflow: ellipsis;
}

/* ---------- Drawer-Local Layout Helpers ---------- */
.play-qs-row {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: var(--play-space-3);
  margin-bottom: 5px;
}

.play-qs-inline {
  display: inline-flex;
  align-items: center;
  gap: var(--play-space-2);
}

.play-qs-switch-inline {
  display: inline-flex;
  align-items: center;
  gap: var(--play-space-3);
}

.play-qs-meta {
  font-size: var(--play-font-sm);
  color: var(--play-text-muted);
  font-variant-numeric: tabular-nums;
}

.play-qs-rows {
  margin-top: var(--play-space-3);
  border-top: 1px solid var(--play-border-subtle);
  padding-top: var(--play-space-3);
}

.play-qs-choices {
  display: flex;
  flex-direction: column;
  gap: var(--play-space-3);
}

.play-qs-note {
  margin: 0;
  color: var(--play-text-muted);
  font-size: var(--play-font-sm);
  line-height: 1.45;
}

.play-qs-notice-text {
  flex: 1;
}

.play-qs-chip-leave {
  color: var(--play-danger-text);
}

.play-qs-shortcuts-head {
  margin-bottom: var(--play-space-3);
}

.play-qs-reconnect {
  display: flex;
  align-items: center;
  gap: var(--play-space-4);
  color: var(--play-text);
  font-size: var(--play-font-md);
}

.play-qs-reconnect > span {
  flex: 1;
  min-width: 0;
}

.play-qs-mt {
  margin-top: var(--play-space-3);
}

.play-range-half {
  width: 50%;
}

.play-chip-sub {
  max-width: 110px;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
  opacity: 0.85;
}

.play-qs-inline-btn {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  width: 24px;
  height: 24px;
  padding: 0;
  border: 1px solid var(--play-border);
  border-radius: var(--play-radius-sm);
  background: transparent;
  color: var(--play-text-muted);
  cursor: pointer;
  transition: color 140ms ease, border-color 140ms ease, background-color 140ms ease;
}

.play-qs-inline-btn:hover:not(:disabled) {
  color: var(--play-text);
  border-color: var(--play-border-strong);
  background: var(--play-surface-control);
}

.play-qs-inline-btn:disabled {
  opacity: 0.5;
  cursor: default;
}

.play-qs-inline-btn-danger {
  width: auto;
  gap: var(--play-space-1);
  padding: 0 var(--play-space-3);
  font-size: var(--play-font-sm);
  line-height: 1;
  white-space: nowrap;
  flex-shrink: 0;
  color: var(--play-danger-soft-text);
  border-color: var(--play-danger-soft-border);
}

.play-qs-inline-btn-danger:hover:not(:disabled) {
  background: var(--play-danger-soft);
  border-color: var(--play-danger-border);
  color: var(--play-text);
}

/* ---------- Shortcuts Card ---------- */
.play-qs-shortcuts-prefix {
  font-family: var(--play-font-mono);
  font-size: var(--play-font-xs);
  color: var(--play-text-muted);
}

.play-qs-shortcuts-grid {
  display: grid;
  grid-template-columns: repeat(2, minmax(0, 1fr));
  gap: var(--play-space-2) var(--play-space-4);
}

.play-qs-shortcut-item {
  display: flex;
  align-items: center;
  gap: var(--play-space-2);
  min-width: 0;
}

.play-qs-kbd {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  min-width: 22px;
  height: 20px;
  padding: 0 5px;
  border-radius: var(--play-radius-sm);
  background: var(--play-surface-control);
  border: 1px solid var(--play-border-strong);
  color: var(--play-text);
  font-family: var(--play-font-mono);
  font-size: var(--play-font-sm);
  font-weight: 700;
  flex-shrink: 0;
}

.play-qs-shortcut-label {
  font-size: var(--play-font-md);
  color: var(--play-text-secondary);
  white-space: nowrap;
  overflow: hidden;
  text-overflow: ellipsis;
}

@media (max-height: 500px) {
  .play-qs-tabs-wrap {
    padding: var(--play-space-1) var(--play-space-3);
  }

  .play-qs-tab {
    padding: 4px 3px;
    font-size: var(--play-font-sm);
  }
}
</style>
