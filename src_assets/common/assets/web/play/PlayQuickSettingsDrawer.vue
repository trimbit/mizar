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

    <!-- 5-Tab Segmented Subheader -->
    <template #subheader>
      <div class="play-qs-tabs-wrap">
        <div ref="tabListRef" class="play-ui-segmented play-ui-segmented-5" role="tablist">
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

    <!-- TAB 1: Video (Bitrate, Resolution, Rendering, Color Profile, Display & Policy) -->
    <template v-if="activeTab === 'media'">
      <div class="play-ui-stack">
        <!-- Card 1: Bitrate & Resolution -->
        <section class="play-ui-card">
          <PlayBitrateControl
            variant="drawer"
            :model-value="liveBitrateMbps"
            :presets="BITRATE_QUICK_PRESETS"
            :min-mbps="streamLimits.minBitrateMbps"
            :max-mbps="streamLimits.maxBitrateMbps"
            @update:model-value="emit('update:liveBitrateMbps', $event)"
            @commit="emit('commit-live-bitrate', $event)"
          >
            <template #header-end>
              <div class="play-qs-switch-inline">
                <span class="play-ui-sub-label">{{ $t('play.auto_bitrate') }}</span>
                <button
                  type="button"
                  role="switch"
                  :aria-checked="Boolean(form.enableAbr)"
                  class="play-ui-switch"
                  :class="{ active: Boolean(form.enableAbr) }"
                  @click="emit('toggle-live-abr', !form.enableAbr)"
                >
                  <span class="play-ui-switch-thumb"></span>
                </button>
              </div>
            </template>
          </PlayBitrateControl>

          <div class="play-ui-divider"></div>

          <PlayResolutionPicker
            variant="drawer"
            :active="open"
            :current-resolution="currentResolution"
            :fallback-width="form.customWidth"
            :fallback-height="form.customHeight"
            :disabled="streaming && !canResizeActiveDisplay"
            :disabled-hint="$t('play.resize_virtual_only_hint')"
            @apply="emit('apply-live-resolution', $event)"
          />
        </section>

        <!-- Card 3: Display & Render -->
        <section class="play-ui-card">
          <div class="play-ui-chips">
            <button
              v-if="serverConfig.capabilities.adaptiveResolution"
              type="button"
              class="play-ui-chip"
              :class="{ active: form.enableAdaptiveResolution }"
              @click="emit('toggle-live-adaptive-resolution', !form.enableAdaptiveResolution)"
            >
              {{ $t('play.adaptive_resolution_chip') }}
            </button>
            <button
              type="button"
              class="play-ui-chip"
              :class="{ active: form.dynamicResize && canResizeActiveDisplay }"
              :disabled="streaming && !canResizeActiveDisplay"
              :title="streaming && !canResizeActiveDisplay ? $t('play.resize_virtual_only_hint') : ''"
              @click="form.dynamicResize = !form.dynamicResize"
            >
              {{ $t('play.dynamic_resize') }}
            </button>
            <button
              type="button"
              class="play-ui-chip"
              :disabled="streaming && !canResizeActiveDisplay"
              :title="streaming && !canResizeActiveDisplay ? $t('play.resize_virtual_only_hint') : ''"
              @click="emit('fit-window-now')"
            >
              {{ $t('play.fit_window_now') }}
            </button>
            <button type="button" class="play-ui-chip" :class="{ active: form.scaleMode === 'native' }" @click="emit('toggle-scale-mode')">
              1:1
            </button>
            <button type="button" class="play-ui-chip" :class="{ active: webglActive }" @click="emit('toggle-renderer')">
              WebGL2
            </button>
            <button type="button" class="play-ui-chip" :class="{ active: showPerfOverlay }" @click="emit('toggle-perf-overlay')">
              {{ $t('play.perf_overlay') }}
            </button>
            <button type="button" class="play-ui-chip" @click="emit('request-idr')">
              <RefreshCw :size="12" />{{ $t('play.hud_act_refresh') }}
            </button>
          </div>

          <template v-if="form.scaleMode !== 'native'">
            <div class="play-ui-divider"></div>
            <div class="play-ui-subblock">
              <span class="play-ui-sub-label">{{ $t('play.video_fit_mode') }}</span>
              <div class="play-ui-segmented play-ui-segmented-3">
                <button
                  type="button"
                  class="play-ui-segmented-btn"
                  :class="{ active: (form.videoFitMode || 'contain') === 'contain' }"
                  @click="form.videoFitMode = 'contain'"
                >
                  {{ $t('play.video_fit_contain') }}
                </button>
                <button
                  type="button"
                  class="play-ui-segmented-btn"
                  :class="{ active: form.videoFitMode === 'cover' }"
                  @click="form.videoFitMode = 'cover'"
                >
                  {{ $t('play.video_fit_cover') }}
                </button>
                <button
                  type="button"
                  class="play-ui-segmented-btn"
                  :class="{ active: form.videoFitMode === 'fill' }"
                  @click="form.videoFitMode = 'fill'"
                >
                  {{ $t('play.video_fit_fill') }}
                </button>
              </div>
            </div>
          </template>

          <template v-if="webglActive">
            <div class="play-ui-divider"></div>
            <div class="play-qs-row">
              <span class="play-ui-setting-label">
                {{ $t('play.sharpness') }}
                <strong class="play-ui-value-pill">{{ Math.round(form.sharpness * 100) }}%</strong>
              </span>
              <PlayRange
                class="play-range-half"
                min="0"
                max="0.75"
                step="0.05"
                v-model="form.sharpness"
                @input="emit('sharpness-change')"
              />
            </div>
          </template>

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
                <span v-else-if="streaming && !canResizeActiveDisplay" class="play-qs-meta">
                  {{ $t('play.hidpi_virtual_only_hint') }}
                </span>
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
                  :disabled="scaleUpdating || (streaming && !canResizeActiveDisplay)"
                  :title="streaming && !canResizeActiveDisplay ? $t('play.hidpi_virtual_only_hint') : ''"
                  @click="emit('select-live-scale', opt.value)"
                >
                  {{ opt.label }}
                </button>
              </div>
            </div>
          </template>

          <div class="play-ui-divider"></div>

          <!-- Instant Hot-Switch: Jitter Buffer Mode -->
          <div class="play-ui-subblock">
            <span class="play-ui-sub-label">{{ $t('play.jitter_mode') }}</span>
            <div class="play-ui-segmented play-ui-segmented-3">
              <button
                type="button"
                class="play-ui-segmented-btn"
                :class="{ active: form.jitterMode === 'ultra' }"
                @click="form.jitterMode = 'ultra'"
              >
                {{ $t('play.jitter_ultra_short') }}
              </button>
              <button
                type="button"
                class="play-ui-segmented-btn"
                :class="{ active: form.jitterMode === 'balanced' }"
                @click="form.jitterMode = 'balanced'"
              >
                {{ $t('play.jitter_balanced_short') }}
              </button>
              <button
                type="button"
                class="play-ui-segmented-btn"
                :class="{ active: form.jitterMode === 'smooth' }"
                @click="form.jitterMode = 'smooth'"
              >
                {{ $t('play.jitter_smooth_short') }}
              </button>
            </div>
          </div>
        </section>

        <!-- Card 4: Color & Video Profile -->
        <section class="play-ui-card">
          <div class="play-ui-card-head">
            <span class="play-ui-card-title">{{ $t('play.video_profile_section') }}</span>
            <strong
              v-if="liveVideoProfileLabel"
              class="play-ui-value-pill"
              :class="{ 'play-ui-value-pill-warn': streaming && videoProfileFallback.hasFallback }"
            >
              {{ liveVideoProfileLabel }}
            </strong>
          </div>

          <div class="play-qs-profile-stack">
            <div class="play-ui-segmented play-ui-segmented-3">
              <button
                type="button"
                class="play-ui-segmented-btn"
                :class="{ active: form.colorSpace === 'bt709' }"
                @click="form.colorSpace = 'bt709'"
              >
                {{ COLOR_SPACE_LABELS.bt709 }}
              </button>
              <button
                type="button"
                class="play-ui-segmented-btn"
                :class="{ active: form.colorSpace === 'p3' }"
                @click="form.colorSpace = 'p3'"
              >
                {{ COLOR_SPACE_LABELS.p3 }}
              </button>
              <button
                type="button"
                class="play-ui-segmented-btn"
                :class="{ active: form.colorSpace === 'bt2020' }"
                @click="form.colorSpace = 'bt2020'"
              >
                {{ COLOR_SPACE_LABELS.bt2020 }}
              </button>
            </div>

            <div class="play-qs-profile-pair">
              <div class="play-ui-segmented">
                <button
                  type="button"
                  class="play-ui-segmented-btn"
                  :class="{ active: form.bitDepth === 8 }"
                  @click="form.bitDepth = 8"
                >
                  8-bit
                </button>
                <button
                  type="button"
                  class="play-ui-segmented-btn"
                  :class="{ active: form.bitDepth === 10 }"
                  @click="form.bitDepth = 10"
                >
                  10-bit
                </button>
              </div>
              <div class="play-ui-segmented">
                <button
                  type="button"
                  class="play-ui-segmented-btn"
                  :class="{ active: form.chromaSubsampling === '420' }"
                  @click="form.chromaSubsampling = '420'"
                >
                  4:2:0
                </button>
                <button
                  type="button"
                  class="play-ui-segmented-btn"
                  :class="{ active: form.chromaSubsampling === '444' }"
                  @click="form.chromaSubsampling = '444'"
                >
                  4:4:4
                </button>
              </div>
            </div>

            <div class="play-qs-profile-hdr-row">
              <div class="play-ui-segmented play-ui-segmented-3">
                <button
                  type="button"
                  class="play-ui-segmented-btn"
                  :class="{ active: form.hdrMode === 'sdr' }"
                  @click="form.hdrMode = 'sdr'"
                >
                  {{ HDR_MODE_LABELS.sdr }}
                </button>
                <button
                  type="button"
                  class="play-ui-segmented-btn"
                  :class="{ active: form.hdrMode === 'pq' }"
                  @click="form.hdrMode = 'pq'"
                >
                  {{ HDR_MODE_LABELS.pq }}
                </button>
                <button
                  type="button"
                  class="play-ui-segmented-btn"
                  :class="{ active: form.hdrMode === 'hlg' }"
                  @click="form.hdrMode = 'hlg'"
                >
                  {{ HDR_MODE_LABELS.hlg }}
                </button>
              </div>
              <div class="play-ui-segmented">
                <button
                  type="button"
                  class="play-ui-segmented-btn"
                  :class="{ active: !form.fullRange }"
                  @click="form.fullRange = false"
                >
                  {{ $t('play.color_range_limited_short') }}
                </button>
                <button
                  type="button"
                  class="play-ui-segmented-btn"
                  :class="{ active: form.fullRange }"
                  @click="form.fullRange = true"
                >
                  {{ $t('play.color_range_full_short') }}
                </button>
              </div>
            </div>
          </div>

          <div v-if="streaming && videoProfileFallbackNotice" class="play-ui-notice play-ui-notice-warn play-qs-mt">
            <span class="play-ui-notice-dot" aria-hidden="true">!</span>
            <span>{{ videoProfileFallbackNotice }}</span>
          </div>
          <div v-if="streaming && videoProfilePendingReconnect" class="play-qs-mt">
            <button type="button" class="play-ui-chip play-ui-chip-primary play-ui-chip-full" @click="emit('apply-video-profile')">
              <RefreshCw :size="12" />{{ $t('play.apply_and_reconnect') }}
            </button>
          </div>
        </section>

        <!-- Card 5: Host Display, Background FPS & Mobile Split -->
        <section class="play-ui-card">
          <template v-if="streaming || serverConfig.displays.length > 0">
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
            <div class="play-ui-divider"></div>
          </template>

          <div class="play-ui-subblock">
            <span class="play-ui-sub-label">{{ $t('play.background_fps_mode') }}</span>
            <div class="play-ui-segmented play-ui-segmented-3">
              <button
                type="button"
                class="play-ui-segmented-btn"
                :class="{ active: form.backgroundFpsMode === 'off' }"
                @click="form.backgroundFpsMode = 'off'"
              >
                {{ $t('play.background_fps_off') }}
              </button>
              <button
                type="button"
                class="play-ui-segmented-btn"
                :class="{ active: form.backgroundFpsMode === 'hidden' }"
                @click="form.backgroundFpsMode = 'hidden'"
              >
                {{ $t('play.background_fps_hidden_short') }}
              </button>
              <button
                type="button"
                class="play-ui-segmented-btn"
                :class="{ active: form.backgroundFpsMode === 'blur' }"
                @click="form.backgroundFpsMode = 'blur'"
              >
                {{ $t('play.background_fps_blur_short') }}
              </button>
            </div>
            <div v-if="form.backgroundFpsMode !== 'off'" class="play-ui-chips">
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
          </div>

          <div class="play-ui-divider"></div>

          <div class="play-ui-setting-row">
            <span class="play-ui-setting-label">{{ $t('play.portrait_split_layout') }}</span>
            <button
              type="button"
              role="switch"
              :aria-checked="Boolean(form.portraitSplitLayout)"
              class="play-ui-switch"
              :class="{ active: Boolean(form.portraitSplitLayout) }"
              @click="form.portraitSplitLayout = !form.portraitSplitLayout"
            >
              <span class="play-ui-switch-thumb"></span>
            </button>
          </div>
        </section>
      </div>
    </template>

    <!-- TAB 2: Audio & Microphone -->
    <template v-else-if="activeTab === 'audio'">
      <div class="play-ui-stack">
        <!-- Card 1: Playback & Mute (instant) -->
        <section class="play-ui-card">
          <div class="play-ui-card-head">
            <span class="play-ui-card-title">{{ $t('play.audio_playback_section') }}</span>
            <strong class="play-ui-value-pill">{{ form.muteAudio ? $t('play.off') : `${form.volume}%` }}</strong>
          </div>

          <div class="play-qs-row">
            <span class="play-ui-setting-label">{{ $t('play.volume') }}</span>
            <div class="play-ui-mini-group">
              <button
                type="button"
                class="play-ui-mini-chip"
                :class="{ active: form.muteAudio || form.volume === 0 }"
                @click="onSelectVolumePreset(0)"
              >
                {{ $t('play.mute_audio') }}
              </button>
              <button
                type="button"
                class="play-ui-mini-chip"
                :class="{ active: !form.muteAudio && form.volume === 50 }"
                @click="onSelectVolumePreset(50)"
              >
                50%
              </button>
              <button
                type="button"
                class="play-ui-mini-chip"
                :class="{ active: !form.muteAudio && form.volume === 100 }"
                @click="onSelectVolumePreset(100)"
              >
                100%
              </button>
            </div>
          </div>
          <PlayRange
            min="0"
            max="100"
            step="2"
            v-model="form.volume"
            @input="emit('volume-change')"
          />

          <div class="play-ui-divider"></div>

          <div class="play-ui-row-list">
            <div class="play-ui-setting-row">
              <span class="play-ui-setting-label">{{ $t('play.mute_audio') }}</span>
              <button
                type="button"
                role="switch"
                :aria-checked="Boolean(form.muteAudio)"
                class="play-ui-switch"
                :class="{ active: Boolean(form.muteAudio) }"
                @click="emit('toggle-audio-mute')"
              >
                <span class="play-ui-switch-thumb"></span>
              </button>
            </div>
            <div class="play-ui-setting-row">
              <span class="play-ui-setting-label">{{ $t('play.mute_on_focus_loss') }}</span>
              <button
                type="button"
                role="switch"
                :aria-checked="Boolean(form.muteOnFocusLoss)"
                class="play-ui-switch"
                :class="{ active: Boolean(form.muteOnFocusLoss) }"
                @click="form.muteOnFocusLoss = !form.muteOnFocusLoss"
              >
                <span class="play-ui-switch-thumb"></span>
              </button>
            </div>
          </div>
        </section>

        <!-- Card 2: Microphone -->
        <section class="play-ui-card">
          <div class="play-ui-card-head">
            <span class="play-ui-card-title">{{ $t('play.audio_mic_section') }}</span>
            <span v-if="hasActiveMic" class="play-ui-value-pill">
              {{ micMuted ? $t('play.mic_muted_toast') : $t('play.mic_live_toast') }}
            </span>
          </div>

          <div class="play-ui-row-list">
            <div class="play-ui-setting-row">
              <span class="play-ui-setting-label">{{ $t('play.enable_mic') }}</span>
              <button
                type="button"
                role="switch"
                :aria-checked="Boolean(form.enableMic && serverConfig.micEnabled)"
                :disabled="!serverConfig.micEnabled"
                class="play-ui-switch"
                :class="{ active: Boolean(form.enableMic && serverConfig.micEnabled) }"
                @click="form.enableMic = !form.enableMic"
              >
                <span class="play-ui-switch-thumb"></span>
              </button>
            </div>
            <div v-if="hasActiveMic" class="play-ui-setting-row">
              <span class="play-ui-setting-label">
                <MicOff v-if="micMuted" :size="13" />
                <Mic v-else :size="13" />
                <span>{{ $t('play.mute_mic') }}</span>
              </span>
              <button
                type="button"
                role="switch"
                :aria-checked="Boolean(micMuted)"
                class="play-ui-switch"
                :class="{ active: Boolean(micMuted) }"
                @click="emit('toggle-mic-mute')"
              >
                <span class="play-ui-switch-thumb"></span>
              </button>
            </div>
          </div>

          <div v-if="!serverConfig.micEnabled" class="play-ui-notice play-qs-mt">
            <span class="play-ui-notice-dot" aria-hidden="true">i</span>
            <span>{{ $t('play.audio_mic_disabled_hint') }}</span>
          </div>
        </section>

        <!-- Card 3: Audio Encoding & Host Output (applies via fast reconnect) -->
        <section class="play-ui-card">
          <div class="play-ui-card-head">
            <span class="play-ui-card-title">{{ $t('play.audio_encoding_section') }}</span>
            <strong v-if="liveAudioProfileLabel" class="play-ui-value-pill">{{ liveAudioProfileLabel }}</strong>
          </div>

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

          <div class="play-ui-divider"></div>

          <div class="play-ui-subblock">
            <span class="play-ui-sub-label">{{ $t('play.audio_packet_duration') }}</span>
            <div class="play-ui-segmented play-ui-segmented-3">
              <button
                type="button"
                class="play-ui-segmented-btn"
                :class="{ active: Number(form.audioPacketDurationMs) === 10 }"
                @click="form.audioPacketDurationMs = 10"
              >
                {{ $t('play.audio_ptime_10_short') }}
              </button>
              <button
                type="button"
                class="play-ui-segmented-btn"
                :class="{ active: Number(form.audioPacketDurationMs) === 20 }"
                @click="form.audioPacketDurationMs = 20"
              >
                {{ $t('play.audio_ptime_20_short') }}
              </button>
              <button
                type="button"
                class="play-ui-segmented-btn"
                :class="{ active: Number(form.audioPacketDurationMs) === 40 }"
                @click="form.audioPacketDurationMs = 40"
              >
                {{ $t('play.audio_ptime_40_short') }}
              </button>
            </div>
          </div>

          <div class="play-ui-divider"></div>

          <div class="play-ui-row-list">
            <div class="play-ui-setting-row">
              <span class="play-ui-setting-label">{{ $t('play.audio_vbr') }}</span>
              <button
                type="button"
                role="switch"
                :aria-checked="Boolean(form.audioVbr)"
                class="play-ui-switch"
                :class="{ active: Boolean(form.audioVbr) }"
                @click="form.audioVbr = !form.audioVbr"
              >
                <span class="play-ui-switch-thumb"></span>
              </button>
            </div>
            <div class="play-ui-setting-row">
              <span class="play-ui-setting-label">{{ $t('play.audio_silence_suppression') }}</span>
              <button
                type="button"
                role="switch"
                :aria-checked="Boolean(form.audioSilenceSuppression)"
                class="play-ui-switch"
                :class="{ active: Boolean(form.audioSilenceSuppression) }"
                @click="form.audioSilenceSuppression = !form.audioSilenceSuppression"
              >
                <span class="play-ui-switch-thumb"></span>
              </button>
            </div>
            <div class="play-ui-setting-row">
              <span class="play-ui-setting-label">{{ $t('play.host_audio') }}</span>
              <button
                type="button"
                role="switch"
                :aria-checked="Boolean(form.hostAudio)"
                class="play-ui-switch"
                :class="{ active: Boolean(form.hostAudio) }"
                @click="form.hostAudio = !form.hostAudio"
              >
                <span class="play-ui-switch-thumb"></span>
              </button>
            </div>
          </div>

          <div v-if="streaming && audioProfilePendingReconnect" class="play-qs-mt">
            <button type="button" class="play-ui-chip play-ui-chip-primary play-ui-chip-full" @click="emit('apply-audio-profile')">
              <RefreshCw :size="12" />{{ $t('play.apply_audio_and_reconnect') }}
            </button>
          </div>
        </section>
      </div>
    </template>

    <!-- TAB 3: Input & Touch -->
    <template v-else-if="activeTab === 'input'">
      <div class="play-ui-stack">
        <!-- Card 1: Cursor, Mouse & Touch -->
        <section class="play-ui-card">
          <div class="play-ui-subblock">
            <span class="play-ui-sub-label">{{ $t('play.cursor_mode_label') }}</span>
            <div class="play-ui-segmented">
              <button
                type="button"
                class="play-ui-segmented-btn"
                :class="{ active: effectiveCursorMode === 'remote' }"
                @click="emit('select-cursor-mode', 'remote')"
              >
                <MousePointer2 :size="12" />{{ $t('play.cursor_remote') }}
              </button>
              <button
                type="button"
                class="play-ui-segmented-btn"
                :class="{ active: effectiveCursorMode === 'local' }"
                :title="
                  localCursorSupported || form.touchMode === 'trackpad'
                    ? serverConfig.capabilities.localCursor
                      ? ''
                      : $t('play.cursor_local_basic_hint')
                    : $t('play.cursor_local_touch_hint')
                "
                @click="emit('select-cursor-mode', 'local')"
              >
                <MousePointer2 :size="12" />{{ $t('play.cursor_local_short') }}
              </button>
            </div>
          </div>

          <div class="play-ui-divider"></div>

          <div class="play-ui-subblock">
            <span class="play-ui-sub-label">{{ $t('play.mouse_and_touch_label') }}</span>
            <div class="play-ui-segmented">
              <button
                type="button"
                class="play-ui-segmented-btn"
                :class="{ active: form.mouseMode === 'desktop' }"
                @click="form.mouseMode = 'desktop'"
              >
                {{ $t('play.mouse_desktop_short') }}
              </button>
              <button
                type="button"
                class="play-ui-segmented-btn"
                :class="{ active: form.mouseMode === 'gaming' }"
                @click="form.mouseMode = 'gaming'"
              >
                {{ $t('play.mouse_gaming_short') }}
              </button>
            </div>
            <PlayTouchModePicker
              variant="drawer"
              :mode="form.touchMode"
              :sensitivity="form.trackpadSensitivity"
              @select="onSelectTouchMode"
              @update:sensitivity="form.trackpadSensitivity = $event"
            />
          </div>
        </section>

        <!-- Card 2: Input Toggles -->
        <section class="play-ui-card">
          <div class="play-ui-chips">
            <button type="button" class="play-ui-chip" :class="{ active: form.swapCtrlMeta }" @click="form.swapCtrlMeta = !form.swapCtrlMeta">
              {{ isMacHost ? 'Ctrl ⇄ Cmd' : 'Ctrl ⇄ Win' }}
            </button>
            <button type="button" class="play-ui-chip" :class="{ active: form.swapMouseButtons }" @click="form.swapMouseButtons = !form.swapMouseButtons">
              {{ $t('play.swap_mouse_buttons') }}
            </button>
            <button type="button" class="play-ui-chip" :class="{ active: form.reverseScroll }" @click="form.reverseScroll = !form.reverseScroll">
              {{ $t('play.reverse_scroll') }}
            </button>
            <button type="button" class="play-ui-chip" :class="{ active: form.keyboardLift }" @click="form.keyboardLift = !form.keyboardLift">
              {{ $t('play.keyboard_lift') }}
            </button>
            <button v-if="viewportScale > 1.02" type="button" class="play-ui-chip active" @click="emit('reset-viewport-zoom')">
              {{ $t('play.reset_zoom') }} ({{ viewportScale.toFixed(1) }}×)
            </button>
          </div>
        </section>

        <!-- Card 3: Host Quick Actions & Disconnect -->
        <section class="play-ui-card">
          <div class="play-ui-card-head">
            <span class="play-ui-card-title">{{ $t('play.host_quick_actions') }}</span>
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
              <button type="button" class="play-ui-chip" @click="emit('send-host-combo', [0xa2, 0x5b], 0x51, 0x0a)">
                {{ $t('play.action_lock_screen') }}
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
              <button type="button" class="play-ui-chip" @click="emit('send-host-action', 'lock')">
                {{ $t('play.action_lock_screen') }}
              </button>
            </template>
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
              :title="sleepArmed ? $t('play.action_sleep_confirm') : $t('play.action_sleep_host')"
              @click="onConfirmSleepHost"
            >
              {{ sleepArmed ? $t('play.action_sleep_confirm') : $t('play.action_sleep_host') }}
            </button>
            <button type="button" class="play-ui-chip" @click="emit('tap-key', 0x1b)">Esc</button>
            <button type="button" class="play-ui-chip" @click="emit('tap-key', 0x09)">Tab</button>
          </div>
          <div class="play-ui-divider"></div>
          <div class="play-ui-chips">
            <button type="button" class="play-ui-chip play-ui-chip-danger" @click="emit('disconnect')">
              <PhoneOff :size="12" />{{ $t('play.disconnect') }}
            </button>
            <button
              type="button"
              class="play-ui-chip play-ui-chip-danger"
              :disabled="disconnectingAll"
              @click="emit('disconnect-all')"
              :title="$t('play.disconnect_all_hint')"
            >
              <Power :size="12" />{{ disconnectingAll ? $t('play.disconnecting_all') : $t('play.disconnect_all') }}
            </button>
          </div>
        </section>

        <!-- Card 4: Keyboard Shortcuts Reference -->
        <section class="play-ui-card">
          <div class="play-ui-card-head">
            <span class="play-ui-card-title">{{ $t('play.shortcuts_title') }}</span>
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

    <!-- TAB 3: Custom Virtual Buttons -->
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

    <!-- TAB 4: Embedded HUD Toolbar & Appearance Customizer -->
    <template v-else>
      <HudCustomizerBody
        :config="hudConfig"
        :presets="hudPresets"
        :streaming="streaming"
        :hud-state="hudState"
        :has-custom-pos="hasCustomHudPos"
        :is-mac-host="isMacHost"
        :show-reset-button="true"
        :show-hidden-tag="true"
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
  Mic,
  MicOff,
  Monitor,
  MousePointer2,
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
import PlayResolutionPicker from './PlayResolutionPicker.vue';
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
  { id: 'toolbar', i18nKey: 'play.qs_tab_toolbar', icon: Palette },
];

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
  hasActiveMic: { type: Boolean, default: false },
  micMuted: { type: Boolean, default: false },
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
  'apply-video-profile',
  'apply-audio-profile',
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
const audioProfilePendingReconnect = computed(() => {
  const n = props.negotiated;
  if (!n) return false;
  const desiredMic = Boolean(props.form.enableMic && props.serverConfig?.micEnabled);
  return (
    (Number(props.form.audioBitrateKbps) || 64) !== (Number(n.audioBitrateKbps) || 64) ||
    (Number(props.form.audioPacketDurationMs) || 20) !== (Number(n.audioPacketDurationMs) || 20) ||
    Boolean(props.form.audioVbr) !== (n.audioVbr !== false) ||
    Boolean(props.form.audioSilenceSuppression) !== (n.audioSilenceSuppression !== false) ||
    Boolean(props.form.hostAudio) !== Boolean(n.hostAudio) ||
    desiredMic !== Boolean(n.enableMic)
  );
});

function onSelectVolumePreset(vol) {
  if (vol === 0) {
    if (!props.form.muteAudio) {
      emit('toggle-audio-mute');
    }
    return;
  }
  props.form.volume = vol;
  emit('volume-change');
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
const videoProfilePendingReconnect = computed(() => {
  const n = props.negotiated;
  if (!n) return false;
  return (
    (props.form.colorSpace || 'bt709') !== (n.colorSpace || 'bt709') ||
    (props.form.bitDepth || 8) !== (n.bitDepth || 8) ||
    (props.form.chromaSubsampling || '420') !== (n.chromaSubsampling || '420') ||
    (props.form.hdrMode || 'sdr') !== (n.hdrMode || 'sdr') ||
    Boolean(props.form.fullRange) !== Boolean(n.fullRange)
  );
});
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
/* ---------- Segmented 4-Tab Bar ---------- */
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

.play-qs-profile-stack {
  display: flex;
  flex-direction: column;
  gap: var(--play-space-2);
}

.play-qs-profile-pair {
  display: grid;
  grid-template-columns: repeat(2, minmax(0, 1fr));
  gap: var(--play-space-2);
}

.play-qs-profile-hdr-row {
  display: grid;
  grid-template-columns: 3fr 2fr;
  gap: var(--play-space-2);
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
