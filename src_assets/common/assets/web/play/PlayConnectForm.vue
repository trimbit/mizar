<template>
  <div class="play-setup-wrap mz-stack">
    <section class="mz-card play-setup-card">
      <div class="play-setup-head">
        <div class="play-setup-title-wrap">
          <MonitorPlay :size="19" class="play-setup-title-icon" />
          <h2 class="play-setup-title">{{ $t('play.title') }}</h2>
        </div>
        <div class="play-setup-head-actions">
          <button
            v-if="serverConfig.capabilities.fileTransfer"
            type="button"
            class="mz-btn mz-btn-sm"
            @click="emit('toggle-file-drawer')"
            :title="$t('play.file_transfer')"
          >
            <FolderUp :size="14" />
            <span>{{ $t('play.file_transfer') }}</span>
            <span v-if="activeFileUploads > 0" class="mz-pill info tabular play-badge-compact">
              {{ activeFileUploads }}
            </span>
          </button>
          <button
            type="button"
            class="mz-btn mz-btn-sm mz-btn-icon"
            :disabled="loadingConfig"
            @click="emit('load-config')"
            :title="$t('play.refresh_config')"
          >
            <RefreshCw :size="14" :class="{ 'play-ui-spin': loadingConfig }" />
          </button>
        </div>
      </div>

      <div class="play-setup-body">
        <div v-if="errorMsg" class="mz-alert danger play-alert-row" role="alert">
          <span class="play-alert-text">{{ errorMsg }}</span>
          <button type="button" class="mz-btn mz-btn-ghost mz-btn-icon mz-btn-sm" aria-label="Close" @click="emit('clear-error')">
            <X :size="14" />
          </button>
        </div>
        <div v-if="warningMsg" class="mz-alert warn play-alert-row" role="alert">
          <span class="play-alert-text">{{ warningMsg }}</span>
          <button type="button" class="mz-btn mz-btn-ghost mz-btn-icon mz-btn-sm" aria-label="Close" @click="emit('clear-warning')">
            <X :size="14" />
          </button>
        </div>

        <form class="play-form-stack" @submit.prevent="handleSubmit">
          <!-- Top Host Status & Quick Launch Panel -->
          <div class="play-hero-panel" :class="{ 'play-hero-panel-active': hasActiveSessions }">
            <div class="play-hero-status-row">
              <div class="play-hero-host">
                <span
                  class="play-hero-dot"
                  :class="loadingConfig ? 'dot-loading' : (hasActiveSessions ? 'dot-streaming' : 'dot-idle')"
                ></span>
                <div class="play-hero-host-meta">
                  <div class="play-hero-host-line">
                    <strong class="play-hero-host-name">{{ hostDisplayName }}</strong>
                    <span v-if="hostPlatformLabel" class="mz-pill neutral">{{ hostPlatformLabel }}</span>
                    <span class="mz-pill" :class="hasActiveSessions ? 'info' : 'ok'">
                      {{
                        loadingConfig
                          ? $t('play.host_status_checking')
                          : hasActiveSessions
                            ? $t('play.host_status_streaming', { count: serverConfig.activeSessions })
                            : $t('play.host_status_idle')
                      }}
                    </span>
                  </div>
                  <div v-if="hasActiveSessions" class="play-hero-sessions-list">
                    <span v-for="(s, idx) in activeSessionBadges" :key="idx" class="play-hero-session-chip">
                      {{ s }}
                    </span>
                    <span v-if="serverConfig.runningAppName" class="play-hero-session-chip play-hero-app-chip">
                      {{ serverConfig.runningAppName }}
                    </span>
                  </div>
                </div>
              </div>

              <div class="play-hero-status-actions">
                <PlayConfirmButton
                  v-if="hasActiveSessions"
                  danger
                  :action="disconnectingAll ? $t('play.disconnecting_all') : $t('play.disconnect_all_btn')"
                  :hint="$t('play.disconnect_all_note')"
                  :disabled="disconnectingAll || connecting"
                  @confirm="emit('disconnect-all')"
                >
                  <Loader2 v-if="disconnectingAll" :size="14" class="play-ui-spin" />
                  <Power v-else :size="14" />
                </PlayConfirmButton>
              </div>
            </div>

            <div v-if="hasActiveSessions && activeResolutionLabel" class="play-hero-res-notice">
              <span>{{ $t('play.active_resolution_lock_notice', { res: activeResolutionLabel }) }}</span>
            </div>

            <div class="play-hero-launch-row">
              <div class="mz-field">
                <label for="play-app" class="mz-label">{{ $t('play.app') }}</label>
                <select
                  id="play-app"
                  class="mz-select"
                  :value="effectiveSelectedAppId"
                  @change="onAppSelectChange"
                  :disabled="loadingConfig || connecting || apps.length === 0"
                  required
                >
                  <option v-if="apps.length === 0" :value="0" disabled>
                    {{ loadingConfig ? $t('play.loading_apps') : $t('play.no_apps') }}
                  </option>
                  <option v-else-if="isSelectedAppMissing" :value="effectiveSelectedAppId" disabled>
                    {{ $t('play.missing_app_option') }}
                  </option>
                  <option v-for="app in apps" :key="app.id ?? app.index" :value="app.id ?? app.index">
                    {{ app.name }}
                  </option>
                </select>
              </div>

              <div class="mz-field">
                <label for="play-display-mode" class="mz-label">{{ $t('play.display_mode') }}</label>
                <select id="play-display-mode" class="mz-select" v-model="form.displayMode" :disabled="connecting">
                  <option value="windowed">{{ $t('play.display_windowed') }}</option>
                  <option value="fullscreen">{{ $t('play.display_fullscreen') }}</option>
                </select>
              </div>

              <div class="play-hero-launch-cta">
                <button
                  type="submit"
                  class="mz-btn mz-btn-primary play-launch-btn"
                  :disabled="connecting || disconnectingAll || loadingConfig || apps.length === 0 || isSelectedAppMissing"
                >
                  <Loader2 v-if="connecting" :size="17" class="play-ui-spin" />
                  <Play v-else :size="17" />
                  <span>
                    {{
                      connecting
                        ? $t('play.connecting')
                        : (hasActiveSessions ? $t('play.join_stream') : $t('play.connect'))
                    }}
                  </span>
                </button>
              </div>
            </div>
          </div>

          <!-- Section 0: Scene Presets & Full Backup -->
          <div class="play-presets-bar">
            <div class="play-presets-top">
              <div class="play-presets-chips">
                <span class="play-presets-label">{{ $t('play.scene_presets') }}</span>
                <template v-if="!managingPresets">
                  <button
                    v-for="preset in scenePresets"
                    :key="preset.id"
                    type="button"
                    class="mz-btn mz-btn-sm play-preset-chip"
                    :class="{ active: isScenePresetActive(preset) }"
                    :title="formatScenePresetTitle(preset)"
                    :disabled="connecting"
                    @click="emit('apply-scene-preset', preset)"
                  >
                    {{ preset.name || preset.label }}
                  </button>
                  <template v-if="scenePresets.length === 0">
                    <span class="play-presets-empty">{{ $t('play.preset_empty') }}</span>
                    <button
                      type="button"
                      class="mz-btn mz-btn-sm"
                      :disabled="connecting"
                      @click="emit('restore-scene-presets')"
                    >
                      <RotateCcw :size="12" />
                      <span>{{ $t('play.preset_restore_defaults') }}</span>
                    </button>
                  </template>
                </template>
                <span v-else class="play-presets-manage-hint">{{ $t('play.preset_manage_hint') }}</span>
              </div>
              <div class="play-presets-actions">
                <div v-if="savingPreset" class="play-preset-save-inline">
                  <input
                    ref="presetNameInputRef"
                    type="text"
                    class="mz-input play-input-sm"
                    maxlength="32"
                    :placeholder="$t('play.preset_save_prompt')"
                    v-model="presetNameDraft"
                    @keydown.enter.prevent="confirmSaveScenePreset"
                    @keydown.esc.prevent="cancelSaveScenePreset"
                  />
                  <button
                    type="button"
                    class="mz-btn mz-btn-primary mz-btn-sm"
                    :disabled="!presetNameDraft.trim()"
                    @click="confirmSaveScenePreset"
                  >
                    {{ $t('play.custom_apply_btn') }}
                  </button>
                  <button type="button" class="mz-btn mz-btn-sm" @click="cancelSaveScenePreset">
                    <X :size="12" />
                  </button>
                </div>
                <button
                  v-else
                  type="button"
                  class="mz-btn mz-btn-sm"
                  :disabled="connecting"
                  @click="startSaveScenePreset"
                >
                  + {{ $t('play.preset_save_current') }}
                </button>
                <button
                  type="button"
                  class="mz-btn mz-btn-sm"
                  :class="{ 'mz-btn-primary': managingPresets }"
                  :disabled="connecting"
                  @click="toggleManagePresets"
                >
                  <Check v-if="managingPresets" :size="12" />
                  <Pencil v-else :size="12" />
                  <span>{{ managingPresets ? $t('play.preset_done') : $t('play.preset_manage') }}</span>
                </button>
                <button
                  v-if="managingPresets"
                  type="button"
                  class="mz-btn mz-btn-sm"
                  :disabled="connecting"
                  @click="emit('restore-scene-presets')"
                >
                  <RotateCcw :size="12" />
                  <span>{{ $t('play.preset_restore_defaults') }}</span>
                </button>
                <template v-if="!managingPresets">
                  <button
                    type="button"
                    class="mz-btn mz-btn-sm"
                    :disabled="connecting"
                    @click="emit('export-full-backup')"
                  >
                    {{ $t('play.backup_export') }}
                  </button>
                  <button
                    type="button"
                    class="mz-btn mz-btn-sm"
                    :disabled="connecting"
                    @click="triggerBackupImport"
                  >
                    {{ $t('play.backup_import') }}
                  </button>
                </template>
                <input
                  ref="backupFileInputRef"
                  type="file"
                  accept=".json,application/json"
                class="play-hidden-input"
                @change="onBackupFileSelected"
              />
            </div>
            </div>

            <div v-if="managingPresets" class="play-presets-manage-list">
              <div v-if="scenePresets.length === 0" class="play-presets-empty">
                {{ $t('play.preset_empty') }}
              </div>
              <div
                v-for="preset in scenePresets"
                :key="preset.id"
                class="play-preset-manage-row"
                :class="{ active: isScenePresetActive(preset) }"
              >
                <template v-if="renamingPresetId === preset.id">
                  <input
                    ref="renamePresetInputRef"
                    type="text"
                    class="mz-input play-input-sm play-preset-rename-input"
                    maxlength="32"
                    v-model="renamePresetDraft"
                    @keydown.enter.prevent="confirmRenameScenePreset(preset.id)"
                    @keydown.esc.prevent="cancelRenameScenePreset"
                  />
                  <div class="play-preset-row-actions">
                    <button
                      type="button"
                      class="mz-btn mz-btn-primary mz-btn-sm mz-btn-icon"
                      :disabled="!renamePresetDraft.trim()"
                      :title="$t('play.custom_apply_btn')"
                      @click="confirmRenameScenePreset(preset.id)"
                    >
                      <Check :size="14" />
                    </button>
                    <button
                      type="button"
                      class="mz-btn mz-btn-sm mz-btn-icon"
                      :title="$t('play.cancel')"
                      @click="cancelRenameScenePreset"
                    >
                      <X :size="14" />
                    </button>
                  </div>
                </template>
                <template v-else>
                  <button
                    type="button"
                    class="play-preset-row-main"
                    :disabled="connecting"
                    @click="emit('apply-scene-preset', preset)"
                  >
                    <span class="play-preset-row-name">{{ preset.name || preset.label }}</span>
                    <span class="play-preset-row-meta">{{ formatScenePresetTitle(preset) }}</span>
                  </button>
                  <div class="play-preset-row-actions">
                    <button
                      type="button"
                      class="mz-btn mz-btn-sm mz-btn-icon"
                      :disabled="connecting"
                      :title="$t('play.preset_rename')"
                      :aria-label="$t('play.preset_rename')"
                      @click="startRenameScenePreset(preset)"
                    >
                      <Pencil :size="14" />
                    </button>
                    <button
                      type="button"
                      class="mz-btn mz-btn-sm mz-btn-icon"
                      :disabled="connecting"
                      :title="$t('play.preset_update_current')"
                      :aria-label="$t('play.preset_update_current')"
                      @click="emit('update-scene-preset', { id: preset.id, fromCurrent: true })"
                    >
                      <RefreshCw :size="14" />
                    </button>
                    <PlayConfirmButton
                      icon-only
                      :action="$t('play.preset_delete_btn')"
                      :hint="$t('play.preset_delete')"
                      :disabled="connecting"
                      @confirm="emit('delete-scene-preset', preset.id)"
                    >
                      <Trash2 :size="14" />
                    </PlayConfirmButton>
                  </div>
                </template>
              </div>
            </div>
          </div>

          <!-- Section 1: Video & Bitrate -->
          <div class="play-section-block">
            <div class="play-section-title">{{ $t('play.section_video') }}</div>

            <div class="play-grid" :class="serverConfig.capabilities.hidpiScale ? 'play-grid-video-3' : 'play-grid-video-2'">
              <!-- Resolution -->
              <div class="mz-field">
                <label for="play-resolution" class="mz-label play-label-between">
                  <span>{{ $t('play.resolution') }}</span>
                  <span v-if="hasActiveSessions && activeResolutionLabel" class="mz-pill info play-badge-compact">
                    {{ $t('play.active_resolution_badge', { res: activeResolutionLabel }) }}
                  </span>
                </label>
                <select
                  id="play-resolution"
                  class="mz-select"
                  v-model="form.resolution"
                  :disabled="connecting || (hasActiveSessions && Boolean(activeResolutionLabel))"
                >
                  <option value="window">
                    {{ $t('play.match_window') }} ({{ windowResolution.width }}×{{ windowResolution.height }})
                  </option>
                  <option v-for="preset in RESOLUTION_PRESETS" :key="preset.value" :value="preset.value">
                    {{ preset.label }}
                  </option>
                  <option value="custom">{{ $t('play.resolution_custom') }}</option>
                </select>
              </div>

              <!-- FPS -->
              <div class="mz-field">
                <label for="play-fps" class="mz-label">{{ $t('play.fps') }}</label>
                <select
                  id="play-fps"
                  class="mz-select"
                  :value="customFpsMode ? 'custom' : form.fps"
                  :disabled="connecting"
                  @change="onFpsPresetChange"
                >
                  <option v-for="fpsVal in availableFpsOptions" :key="fpsVal" :value="fpsVal">{{ fpsVal }} FPS</option>
                  <option value="custom">{{ $t('play.fps_custom') }}</option>
                </select>
                <div v-if="customFpsMode" class="play-sub-field">
                  <div class="play-affix-group">
                    <input
                      id="play-custom-fps"
                      ref="customFpsInputRef"
                      type="number"
                      class="mz-input play-input-sm"
                      :min="FPS_MIN"
                      :max="streamLimits.maxFps"
                      step="1"
                      :aria-label="$t('play.custom_fps')"
                      v-model.number="form.fps"
                      :disabled="connecting"
                      @blur="onCustomFpsBlur"
                    />
                    <span class="play-affix-unit">FPS</span>
                  </div>
                  <div class="mz-hint">{{ $t('play.custom_fps_range_hint', { min: FPS_MIN, max: streamLimits.maxFps }) }}</div>
                </div>
              </div>

              <!-- HiDPI Scale -->
              <div v-if="serverConfig.capabilities.hidpiScale" class="mz-field">
                <label for="play-scale" class="mz-label">{{ $t('play.scale') }}</label>
                <select id="play-scale" class="mz-select" v-model.number="form.scale" :disabled="connecting">
                  <option v-for="opt in HIDPI_SCALE_OPTIONS" :key="opt.value" :value="opt.value">
                    {{ opt.noteKey ? `${opt.label} (${$t(opt.noteKey)})` : opt.label }}
                  </option>
                </select>
                <div v-if="form.scale > 1.0" class="mz-hint">
                  {{ $t('play.logical_preview') }}: {{ logicalPreview.width }}×{{ logicalPreview.height }}
                </div>
              </div>
            </div>

            <!-- Custom Resolution Inputs -->
            <div v-if="form.resolution === 'custom'" class="play-grid play-grid-2">
              <div class="mz-field">
                <label for="play-custom-w" class="mz-label">{{ $t('play.custom_width') }}</label>
                <input
                  id="play-custom-w"
                  type="number"
                  class="mz-input"
                  :min="RESOLUTION_MIN_WIDTH"
                  :max="RESOLUTION_MAX_WIDTH"
                  step="2"
                  v-model.number="form.customWidth"
                  :disabled="connecting"
                />
              </div>
              <div class="mz-field">
                <label for="play-custom-h" class="mz-label">{{ $t('play.custom_height') }}</label>
                <input
                  id="play-custom-h"
                  type="number"
                  class="mz-input"
                  :min="RESOLUTION_MIN_HEIGHT"
                  :max="RESOLUTION_MAX_HEIGHT"
                  step="2"
                  v-model.number="form.customHeight"
                  :disabled="connecting"
                />
              </div>
            </div>

            <div>
              <PlayBitrateControl
                variant="form"
                input-id="play-bitrate"
                :min-mbps="streamLimits.minBitrateMbps"
                :max-mbps="streamLimits.maxBitrateMbps"
                :disabled="connecting"
                v-model="form.bitrateMbps"
              />
            </div>

            <div class="play-switches-row">
              <PlayFormSwitch
                id="play-enable-abr"
                :label="$t('play.auto_bitrate')"
                :hint="$t('play.auto_bitrate_hint')"
                v-model="form.enableAbr"
                :disabled="connecting"
              />

              <PlayFormSwitch
                v-if="serverConfig.capabilities.adaptiveResolution"
                id="play-enable-adaptive-res"
                :label="$t('play.adaptive_resolution_chip')"
                :hint="$t('play.adaptive_resolution_hint')"
                v-model="form.enableAdaptiveResolution"
                :disabled="connecting"
              />
            </div>
          </div>

          <!-- Section 2: Codec & Color -->
          <div class="play-section-block">
            <div class="play-section-title">{{ $t('play.section_codec_color') }}</div>

            <div class="play-grid play-grid-3">
              <!-- Codec -->
              <div class="mz-field">
                <label for="play-codec" class="mz-label">{{ $t('play.codec') }}</label>
                <select id="play-codec" class="mz-select" v-model="form.codec" :disabled="connecting">
                  <option value="auto">{{ $t('play.codec_auto') }}</option>
                  <option value="hevc" :disabled="!availableCodecs.includes('hevc')">HEVC (H.265)</option>
                  <option value="av1" :disabled="!availableCodecs.includes('av1')">AV1</option>
                  <option value="h264" :disabled="!availableCodecs.includes('h264')">H.264</option>
                </select>
              </div>

              <!-- Color Space / Gamut -->
              <div class="mz-field">
                <label for="play-color-space" class="mz-label">{{ $t('play.color_space') }}</label>
                <select id="play-color-space" class="mz-select" v-model="form.colorSpace" :disabled="connecting">
                  <option value="bt709">{{ $t('play.color_space_bt709') }}</option>
                  <option value="p3">{{ $t('play.color_space_p3') }}</option>
                  <option value="bt2020">{{ $t('play.color_space_bt2020') }}</option>
                </select>
              </div>

              <!-- Color Depth -->
              <div class="mz-field">
                <label for="play-bit-depth" class="mz-label">{{ $t('play.bit_depth') }}</label>
                <select id="play-bit-depth" class="mz-select" v-model.number="form.bitDepth" :disabled="connecting">
                  <option :value="8">{{ $t('play.bit_depth_8') }}</option>
                  <option :value="10">{{ $t('play.bit_depth_10') }}</option>
                </select>
              </div>

              <!-- Chroma Subsampling -->
              <PlayFormSelect
                id="play-chroma"
                :label="$t('play.chroma_subsampling')"
                :options="chromaChoices"
                v-model="form.chromaSubsampling"
                :disabled="connecting"
              />

              <!-- HDR Dynamic Range -->
              <div class="mz-field">
                <label for="play-hdr-mode" class="mz-label">{{ $t('play.hdr_mode') }}</label>
                <select id="play-hdr-mode" class="mz-select" v-model="form.hdrMode" :disabled="connecting">
                  <option value="sdr">{{ $t('play.hdr_sdr') }}</option>
                  <option value="pq">{{ $t('play.hdr_pq') }}</option>
                  <option value="hlg">{{ $t('play.hdr_hlg') }}</option>
                </select>
              </div>

              <!-- Color Range -->
              <PlayFormSelect
                id="play-color-range"
                :label="$t('play.color_range')"
                :options="playOptions($t, 'colorRange')"
                v-model="form.fullRange"
                :disabled="connecting"
              />
            </div>

            <div
              v-if="form.bitDepth === 10 || form.chromaSubsampling === '444' || form.hdrMode !== 'sdr' || form.colorSpace === 'bt2020'"
              class="mz-hint"
            >
              {{ $t('play.video_profile_browser_fallback_hint') }}
            </div>
          </div>

          <!-- Section 3: Display & Rendering -->
          <div class="play-section-block">
            <div class="play-section-title">{{ $t('play.section_display_render') }}</div>

            <!-- Target Display Selection (aligned with Moonlight V+ / VoidLink) -->
            <div v-if="serverConfig.capabilities.virtualDisplay || physicalDisplays.length > 0" class="play-grid" :class="{ 'play-grid-2': showWindowsScreenMode }">
              <div class="mz-field">
                <label for="play-target-display" class="mz-label">{{ $t('play.target_display') }}</label>
                <select id="play-target-display" class="mz-select" v-model="form.targetDisplay" :disabled="connecting">
                  <option value="auto">{{ followHostDisplayLabel }}</option>
                  <option v-if="serverConfig.capabilities.virtualDisplay" value="virtual">{{ $t('play.target_display_virtual') }}</option>
                  <option value="primary">{{ $t('play.target_display_primary') }}</option>
                  <option v-for="d in physicalDisplays" :key="d.id || d.name || d.index" :value="d.id || d.name">
                    {{ formatPhysicalDisplayOption(d) }}
                  </option>
                </select>
                <div class="mz-hint">{{ $t('play.target_display_hint') }}</div>
              </div>

              <div v-if="showWindowsScreenMode" class="mz-field">
                <label for="play-screen-mode" class="mz-label">{{ $t('play.screen_mode') }}</label>
                <select id="play-screen-mode" class="mz-select" v-model.number="form.customScreenMode" :disabled="connecting">
                  <option :value="-1">{{ $t('play.screen_mode_follow_host') }}</option>
                  <option :value="0">{{ $t('play.screen_mode_no_change') }}</option>
                  <option :value="1">{{ $t('play.screen_mode_activate') }}</option>
                  <option :value="2">{{ $t('play.screen_mode_primary') }}</option>
                  <option :value="3">{{ $t('play.screen_mode_only') }}</option>
                  <option :value="4">{{ $t('play.screen_mode_secondary') }}</option>
                </select>
              </div>
            </div>

            <div class="play-grid play-grid-3">
              <!-- Video Fit Mode -->
              <PlayFormSelect
                id="play-video-fit"
                :label="$t('play.video_fit_mode')"
                :options="playOptions($t, 'fit')"
                v-model="fitMode"
                :disabled="connecting"
              />

              <PlayFormSelect
                id="play-renderer"
                :label="$t('play.renderer_label')"
                :options="playOptions($t, 'renderer')"
                v-model="form.rendererMode"
                :disabled="connecting"
              />

              <!-- CAS Sharpening -->
              <div class="mz-field">
                <label for="play-sharpness" class="mz-label">{{ $t('play.sharpness') }}</label>
                <select
                  id="play-sharpness"
                  class="mz-select"
                  v-model.number="form.sharpness"
                  :disabled="connecting || form.rendererMode !== 'webgl'"
                >
                  <option :value="0">{{ $t('play.sharpness_off') }}</option>
                  <option :value="0.35">{{ $t('play.sharpness_light') }}</option>
                  <option :value="0.55">{{ $t('play.sharpness_medium') }}</option>
                  <option :value="0.75">{{ $t('play.sharpness_strong') }}</option>
                  <option v-if="!SHARPNESS_PRESETS.includes(form.sharpness)" :value="form.sharpness">
                    {{ Math.round(form.sharpness * 100) }}%
                  </option>
                </select>
                <div v-if="form.rendererMode !== 'webgl'" class="mz-hint">{{ $t('play.sharpness_needs_webgl') }}</div>
              </div>
            </div>

            <div class="play-switches-row">
              <PlayFormSwitch
                id="play-dynamic-resize"
                :label="$t('play.dynamic_resize')"
                :hint="$t('play.dynamic_resize_hint')"
                v-model="form.dynamicResize"
                :disabled="connecting"
              />
            </div>
          </div>

          <!-- Section 4: Audio & Microphone -->
          <div class="play-section-block">
            <div class="play-section-title">{{ $t('play.section_audio') }}</div>

            <div class="play-grid play-grid-3">
              <div class="mz-field">
                <label for="play-volume" class="mz-label play-label-between">
                  <span>{{ $t('play.volume') }}</span>
                  <span class="tabular">{{ form.muteAudio ? $t('play.sound_muted') : `${form.volume}%` }}</span>
                </label>
                <div class="play-form-volume">
                  <button
                    type="button"
                    class="mz-btn mz-btn-ghost mz-btn-icon mz-btn-sm"
                    :aria-pressed="form.muteAudio"
                    :aria-label="$t(form.muteAudio ? 'play.unmute_audio' : 'play.mute_audio')"
                    :title="$t(form.muteAudio ? 'play.unmute_audio' : 'play.mute_audio')"
                    :disabled="connecting"
                    @click="form.muteAudio = !form.muteAudio"
                  >
                    <VolumeX v-if="form.muteAudio" :size="16" />
                    <Volume2 v-else :size="16" />
                  </button>
                  <PlayRange
                    id="play-volume"
                    class="play-form-range"
                    step="1"
                    v-model="form.volume"
                    :disabled="connecting"
                    :aria-valuetext="`${form.volume}%`"
                    @input="form.muteAudio = false"
                  />
                </div>
              </div>

              <div class="mz-field">
                <label for="play-audio-bitrate" class="mz-label">{{ $t('play.audio_bitrate') }}</label>
                <select id="play-audio-bitrate" class="mz-select" v-model.number="form.audioBitrateKbps" :disabled="connecting">
                  <option v-for="opt in AUDIO_BITRATE_PRESETS" :key="opt.value" :value="opt.value">
                    {{ opt.value }} kbps ({{ $t(opt.i18nKey) }})
                  </option>
                </select>
              </div>

              <PlayFormSelect
                id="play-audio-ptime"
                :label="$t('play.audio_packet_duration')"
                :options="playOptions($t, 'audioPacket')"
                v-model="form.audioPacketDurationMs"
                :disabled="connecting"
              />
            </div>

            <div class="play-switches-row">
              <PlayFormSwitch
                id="play-mute-focus"
                :label="$t('play.mute_on_focus_loss')"
                :hint="$t('play.mute_on_focus_loss_hint')"
                v-model="form.muteOnFocusLoss"
                :disabled="connecting"
              />

              <PlayFormSwitch
                id="play-host-audio"
                :label="$t('play.host_audio')"
                :hint="$t('play.host_audio_form_hint')"
                v-model="form.hostAudio"
                :disabled="connecting"
              />

              <PlayFormSwitch
                id="play-mic"
                :label="$t('play.enable_mic')"
                :hint="$t(serverConfig.micEnabled ? 'play.enable_mic_form_hint' : 'play.audio_mic_disabled_hint')"
                v-model="form.enableMic"
                :disabled="connecting || !serverConfig.micEnabled"
              />

              <PlayFormSwitch
                id="play-audio-vbr"
                :label="$t('play.audio_vbr')"
                :hint="$t('play.audio_vbr_hint')"
                v-model="form.audioVbr"
                :disabled="connecting"
              />

              <PlayFormSwitch
                id="play-audio-silence"
                :label="$t('play.audio_silence_suppression')"
                :hint="$t('play.audio_silence_hint')"
                v-model="form.audioSilenceSuppression"
                :disabled="connecting"
              />
            </div>
          </div>

          <!-- Section 3: Input Settings -->
          <div class="play-section-block">
            <div class="play-section-title">{{ $t('play.section_input') }}</div>
            <div class="play-grid play-grid-2">
              <PlayFormSelect
                id="play-mouse-mode"
                :label="$t('play.mouse_mode')"
                :options="playOptions($t, 'mouse')"
                v-model="form.mouseMode"
                :disabled="connecting"
              />

              <PlayFormSelect
                id="play-cursor-mode"
                :label="$t('play.cursor_mode_label')"
                :options="cursorChoices"
                v-model="cursorMode"
                :hint="form.mouseMode === 'gaming' ? $t('play.cursor_local_gaming_hint') : ''"
                :disabled="connecting || form.mouseMode === 'gaming'"
              />

              <PlayFormSelect
                id="play-shortcuts"
                :label="$t('play.capture_shortcuts')"
                :options="playOptions($t, 'shortcuts')"
                v-model="form.captureShortcuts"
                :disabled="connecting"
              />

              <PlayFormSelect
                id="play-touch-mode"
                :label="$t('play.touch_mode')"
                :options="playOptions($t, 'touch')"
                v-model="form.touchMode"
                :disabled="connecting"
              />
            </div>

            <div class="play-switches-row">
              <PlayFormSwitch
                id="play-swap-ctrl-meta"
                :label="$t('play.swap_ctrl_meta_named', { key: serverConfig.platform === 'macos' ? 'Cmd' : 'Win' })"
                :hint="$t('play.swap_ctrl_meta_hint', { key: serverConfig.platform === 'macos' ? 'Cmd' : 'Win' })"
                v-model="form.swapCtrlMeta"
                :disabled="connecting"
              />

              <PlayFormSwitch
                id="play-swap-mouse-buttons"
                :label="$t('play.swap_mouse_buttons')"
                v-model="form.swapMouseButtons"
                :disabled="connecting"
              />

              <PlayFormSwitch
                id="play-reverse-scroll"
                :label="$t('play.reverse_scroll')"
                v-model="form.reverseScroll"
                :disabled="connecting"
              />

              <PlayFormSwitch
                id="play-enable-gamepad"
                :label="$t('play.enable_gamepad')"
                :hint="$t('play.enable_gamepad_hint')"
                v-model="form.enableGamepad"
                :disabled="connecting"
              />

              <PlayFormSwitch
                id="play-swap-gamepad"
                :label="$t('play.swap_gamepad_buttons')"
                :hint="$t('play.swap_gamepad_hint')"
                v-model="form.swapGamepadButtons"
                :disabled="connecting || !form.enableGamepad"
              />
            </div>
          </div>

          <!-- Section 6: Network, Toolbar & System -->
          <div class="play-section-block">
            <div class="play-section-title">{{ $t('play.section_host') }}</div>
            <div class="play-grid play-grid-2">
              <!-- Jitter Buffer Mode -->
              <PlayFormSelect
                id="play-jitter-mode"
                :label="$t('play.jitter_mode')"
                :options="playOptions($t, 'jitter')"
                v-model="form.jitterMode"
                :disabled="connecting"
              />

              <!-- Packet Size / MTU -->
              <div class="mz-field">
                <label for="play-packetsize" class="mz-label">{{ $t('play.packetsize') }}</label>
                <select id="play-packetsize" class="mz-select" v-model.number="form.packetsize" :disabled="connecting">
                  <option :value="0">{{ $t('play.packetsize_auto') }} ({{ serverConfig.defaultPacketsize }} B)</option>
                  <option v-for="opt in PACKETSIZE_PRESETS" :key="opt.value" :value="opt.value">
                    {{ opt.value }} B ({{ $t(opt.i18nKey) }})
                  </option>
                </select>
                <div class="mz-hint">{{ $t('play.packetsize_hint') }}</div>
              </div>

              <div class="mz-field">
                <label for="play-hud-mode" class="mz-label">{{ $t('play.hud_mode') }}</label>
                <div class="play-inline-pair">
                  <select id="play-hud-mode" class="mz-select" v-model="form.hudMode" :disabled="connecting">
                    <option value="expanded">{{ $t('play.hud_state_expanded') }}</option>
                    <option value="collapsed">{{ $t('play.hud_state_compact') }}</option>
                    <option value="icon">{{ $t('play.hud_icon') }}</option>
                  </select>
                  <button
                    type="button"
                    class="mz-btn"
                    :disabled="connecting"
                    @click="emit('toggle-hud-customizer')"
                    :title="$t('play.hud_customize_title')"
                  >
                    <SlidersHorizontal :size="14" />
                    <span>{{ $t('play.hud_customize_short') }}</span>
                  </button>
                </div>
              </div>

              <PlayIdleSettings :form="form" :disabled="connecting" />

              <div class="mz-field">
                <label for="play-bg-fps-mode" class="mz-label">{{ $t('play.background_fps_mode') }}</label>
                <div class="play-inline-pair">
                  <select id="play-bg-fps-mode" class="mz-select" v-model="form.backgroundFpsMode" :disabled="connecting">
                    <option value="off">{{ $t('play.background_fps_off') }}</option>
                    <option value="hidden">{{ $t('play.background_fps_hidden_short') }}</option>
                    <option value="blur">{{ $t('play.background_fps_blur_short') }}</option>
                  </select>
                  <select
                    v-if="form.backgroundFpsMode !== 'off'"
                    id="play-bg-fps-target"
                    class="mz-select play-select-auto"
                    :aria-label="$t('play.background_fps_target')"
                    v-model.number="form.backgroundFps"
                    :disabled="connecting"
                  >
                    <option v-for="fpsVal in BACKGROUND_FPS_OPTIONS" :key="fpsVal" :value="fpsVal">
                      {{ fpsVal }} FPS
                    </option>
                  </select>
                </div>
                <div v-if="backgroundFpsHint" class="mz-hint">{{ backgroundFpsHint }}</div>
              </div>
            </div>

            <div class="play-switches-row">
              <PlayFormSwitch
                id="play-force-relay"
                :label="$t('play.force_relay')"
                :hint="$t(serverConfig.hasTurnRelay ? 'play.force_relay_hint' : 'play.force_relay_no_turn')"
                v-model="form.forceRelay"
                :disabled="connecting || !serverConfig.hasTurnRelay"
              />

              <PlayFormSwitch
                id="play-auto-reconnect"
                :label="$t('play.auto_reconnect')"
                v-model="form.autoReconnect"
                :disabled="connecting"
              />

              <PlayFormSwitch
                id="play-clipboard"
                :label="$t('play.enable_clipboard')"
                :hint="$t(serverConfig.clipboardEnabled ? 'play.enable_clipboard_hint' : 'play.clipboard_disabled_hint')"
                v-model="form.enableClipboard"
                :disabled="connecting || !serverConfig.clipboardEnabled"
              />

              <PlayFormSwitch
                id="play-keep-awake"
                :label="$t('play.keep_awake')"
                :hint="$t('play.keep_awake_hint')"
                v-model="form.keepAwake"
                :disabled="connecting"
              />
            </div>
          </div>

          <div class="play-form-footer">
            <PlayConfirmButton
              :action="$t('play.reset_defaults')"
              :hint="$t('play.reset_defaults_hint')"
              :disabled="connecting || disconnectingAll"
              @confirm="handleResetDefaults"
            />
            <button
              type="submit"
              class="mz-btn mz-btn-primary play-submit-btn"
              :disabled="connecting || disconnectingAll || loadingConfig || apps.length === 0 || isSelectedAppMissing"
            >
              <Loader2 v-if="connecting" :size="15" class="play-ui-spin" />
              <Play v-else :size="15" />
              <span>{{ connecting ? $t('play.connecting') : (hasActiveSessions ? $t('play.join_stream') : $t('play.connect')) }}</span>
            </button>
          </div>
        </form>
      </div>
    </section>
  </div>
</template>

<script setup>
import { computed, nextTick, ref, watch } from 'vue';
import { useI18n } from 'vue-i18n';
import {
  Check,
  FolderUp,
  Loader2,
  MonitorPlay,
  Pencil,
  Play,
  Power,
  RefreshCw,
  RotateCcw,
  SlidersHorizontal,
  Trash2,
  Volume2,
  VolumeX,
  X,
} from 'lucide-vue-next';
import PlayIdleSettings from './PlayIdleSettings.vue';
import PlayBitrateControl from './PlayBitrateControl.vue';
import PlayConfirmButton from './PlayConfirmButton.vue';
import PlayFormSelect from './PlayFormSelect.vue';
import PlayFormSwitch from './PlayFormSwitch.vue';
import PlayRange from './PlayRange.vue';
import { chromaOptions, cursorOptions, playOptions } from './play_options.js';
import {
  AUDIO_BITRATE_PRESETS,
  BACKGROUND_FPS_OPTIONS,
  FPS_MIN,
  FPS_OPTIONS,
  resolveHostStreamLimits,
  HIDPI_SCALE_OPTIONS,
  PACKETSIZE_PRESETS,
  RESOLUTION_MAX_HEIGHT,
  RESOLUTION_MAX_WIDTH,
  RESOLUTION_MIN_HEIGHT,
  RESOLUTION_MIN_WIDTH,
  RESOLUTION_PRESETS,
  SHARPNESS_PRESETS,
  clampStreamFps,
  createDefaultScenePresets,
  formatResolution,
  selectedAppId,
} from './play_settings.js';

const { t } = useI18n();

const props = defineProps({
  form: { type: Object, required: true },
  serverConfig: { type: Object, required: true },
  apps: { type: /** @type {import('vue').PropType<Array<Record<string, any>>>} */ (Array), required: true },
  availableCodecs: { type: /** @type {import('vue').PropType<string[]>} */ (Array), required: true },
  scenePresets: {
    type: /** @type {import('vue').PropType<Array<Record<string, any>>>} */ (Array),
    default: () => createDefaultScenePresets(),
  },
  windowResolution: { type: Object, required: true },
  logicalPreview: { type: Object, required: true },
  localCursorSupported: { type: Boolean, default: true },
  loadingConfig: { type: Boolean, default: false },
  connecting: { type: Boolean, default: false },
  disconnectingAll: { type: Boolean, default: false },
  activeFileUploads: { type: Number, default: 0 },
  errorMsg: { type: String, default: '' },
  warningMsg: { type: String, default: '' },
});

const emit = defineEmits([
  'submit',
  'disconnect-all',
  'reset-defaults',
  'load-config',
  'toggle-file-drawer',
  'toggle-hud-customizer',
  'apply-scene-preset',
  'save-scene-preset',
  'update-scene-preset',
  'delete-scene-preset',
  'restore-scene-presets',
  'export-full-backup',
  'import-full-backup',
  'clear-error',
  'clear-warning',
]);

const chromaChoices = computed(() => chromaOptions(t));
const cursorChoices = computed(() =>
  cursorOptions(t, {
    mouseMode: props.form.mouseMode,
    touchMode: props.form.touchMode,
    localCursorSupported: props.localCursorSupported,
    hostSyncsCursor: Boolean(props.serverConfig.capabilities.localCursor),
  })
);
/** Gaming mode always uses the host cursor; the saved choice returns with the desktop mode. */
const cursorMode = computed({
  get: () => (props.form.mouseMode === 'gaming' ? 'remote' : props.form.cursorMode),
  set: (mode) => (props.form.cursorMode = mode),
});
/** One list for how the picture fills the window, stored as scale mode plus fit mode. */
const fitMode = computed({
  get: () => (props.form.scaleMode === 'native' ? 'native' : props.form.videoFitMode),
  set: (mode) => {
    props.form.scaleMode = mode === 'native' ? 'native' : 'fit';
    if (mode !== 'native') props.form.videoFitMode = mode;
  },
});
const backgroundFpsHint = computed(
  () => playOptions(t, 'backgroundFps').find((opt) => opt.value === props.form.backgroundFpsMode)?.hint
);

const backupFileInputRef = ref(null);
const effectiveSelectedAppId = computed(() => selectedAppId(props.apps, props.form.appid));
const isSelectedAppMissing = computed(
  () => props.apps.length > 0 && !props.apps.some((app) => (app.id ?? app.index) === effectiveSelectedAppId.value)
);
const savingPreset = ref(false);
const presetNameDraft = ref('');
const presetNameInputRef = ref(null);
const managingPresets = ref(false);
const renamingPresetId = ref('');
const renamePresetDraft = ref('');
const renamePresetInputRef = ref(null);

function isScenePresetActive(preset) {
  const patch = preset?.patch;
  if (!patch) return false;
  const entries = Object.entries(patch);
  if (!entries.length) return false;
  return entries.every(([k, v]) => {
    if (k === 'customWidth' || k === 'customHeight') {
      return props.form.resolution !== 'custom' || Number(props.form[k]) === Number(v);
    }
    if (typeof v === 'number') return Number(props.form[k]) === v;
    if (typeof v === 'boolean') return Boolean(props.form[k]) === v;
    return props.form[k] === v;
  });
}

function formatScenePresetTitle(preset) {
  const patch = preset?.patch;
  if (!patch) return '';
  const parts = [];
  if (patch.resolution === 'custom' && patch.customWidth && patch.customHeight) {
    parts.push(`${patch.customWidth}×${patch.customHeight}`);
  } else if (patch.resolution === 'window') {
    parts.push(t('play.match_window'));
  } else if (patch.resolution) {
    parts.push(String(patch.resolution).replace('x', '×'));
  }
  if (patch.fps) parts.push(`${patch.fps} Hz`);
  if (patch.bitrateMbps) parts.push(`${patch.bitrateMbps} Mbps`);
  return parts.join(' · ');
}

function toggleManagePresets() {
  managingPresets.value = !managingPresets.value;
  if (!managingPresets.value) {
    cancelRenameScenePreset();
  }
}

function startRenameScenePreset(preset) {
  renamingPresetId.value = preset.id;
  renamePresetDraft.value = String(preset.name || preset.label || '');
  nextTick(() => {
    const el = Array.isArray(renamePresetInputRef.value) ? renamePresetInputRef.value[0] : renamePresetInputRef.value;
    el?.focus();
    el?.select?.();
  });
}

function cancelRenameScenePreset() {
  renamingPresetId.value = '';
  renamePresetDraft.value = '';
}

function confirmRenameScenePreset(id) {
  const name = renamePresetDraft.value.trim();
  if (!name) return;
  emit('update-scene-preset', { id, name });
  cancelRenameScenePreset();
}

function startSaveScenePreset() {
  savingPreset.value = true;
  presetNameDraft.value = '';
  nextTick(() => {
    presetNameInputRef.value?.focus();
  });
}

function onAppSelectChange(event) {
  const select = /** @type {HTMLSelectElement | null} */ (event?.target);
  if (select) props.form.appid = Number(select.value);
}

function cancelSaveScenePreset() {
  savingPreset.value = false;
  presetNameDraft.value = '';
}

function confirmSaveScenePreset() {
  const name = presetNameDraft.value.trim();
  if (!name) return;
  emit('save-scene-preset', name);
  cancelSaveScenePreset();
}

function triggerBackupImport() {
  if (backupFileInputRef.value) {
    backupFileInputRef.value.value = '';
    backupFileInputRef.value.click();
  }
}

async function onBackupFileSelected(event) {
  const file = event.target?.files?.[0];
  if (!file) return;
  try {
    const text = await file.text();
    emit('import-full-backup', text);
  } catch (_) {
    emit('import-full-backup', '');
  }
}

const streamLimits = computed(() => resolveHostStreamLimits(props.serverConfig));
const availableFpsOptions = computed(() => FPS_OPTIONS.filter((v) => v <= streamLimits.value.maxFps));
const hasActiveSessions = computed(() => Number(props.serverConfig?.activeSessions || 0) > 0);
const customFpsMode = ref(!availableFpsOptions.value.includes(Number(props.form.fps)));
const customFpsInputRef = ref(null);

watch(
  [() => props.form.fps, availableFpsOptions],
  ([val, options]) => {
    const n = Number(val);
    if (Number.isFinite(n) && n > 0 && !options.includes(n)) {
      customFpsMode.value = true;
    }
  }
);

function onFpsPresetChange(event) {
  const value = event.target.value;
  if (value === 'custom') {
    customFpsMode.value = true;
    props.form.fps = clampStreamFps(props.form.fps, undefined, streamLimits.value.maxFps);
    nextTick(() => {
      customFpsInputRef.value?.focus();
      customFpsInputRef.value?.select();
    });
    return;
  }
  customFpsMode.value = false;
  props.form.fps = clampStreamFps(Number(value), undefined, streamLimits.value.maxFps);
}

function onCustomFpsBlur() {
  props.form.fps = clampStreamFps(props.form.fps, undefined, streamLimits.value.maxFps);
}

function handleSubmit() {
  if (customFpsMode.value) {
    onCustomFpsBlur();
  }
  emit('submit');
}

function handleResetDefaults() {
  customFpsMode.value = false;
  emit('reset-defaults');
}

const hostDisplayName = computed(() => {
  const name = String(props.serverConfig?.hostName || '').trim();
  return name || 'Mizar Host';
});

const hostPlatformLabel = computed(() => {
  const p = String(props.serverConfig?.platform || '').trim().toLowerCase();
  if (p === 'macos' || p === 'darwin') return 'macOS';
  if (p === 'windows' || p === 'win32') return 'Windows';
  if (p === 'linux') return 'Linux';
  return p ? p.toUpperCase() : '';
});

const activeResolutionLabel = computed(() => {
  const res = props.serverConfig?.activeResolution;
  const w = Number(res?.width) || 0;
  const h = Number(res?.height) || 0;
  if (w > 0 && h > 0) {
    return `${w}×${h}`;
  }
  const sessions = Array.isArray(props.serverConfig?.sessions) ? props.serverConfig.sessions : [];
  for (const s of sessions) {
    if (Number(s?.width) > 0 && Number(s?.height) > 0) {
      return `${s.width}×${s.height}`;
    }
  }
  return '';
});

const physicalDisplays = computed(() =>
  (props.serverConfig?.displays || []).filter((d) => !d.isVirtual && (d.id || d.name))
);

const showWindowsScreenMode = computed(
  () => Boolean(props.serverConfig?.capabilities?.virtualDisplay && props.serverConfig?.platform === 'windows')
);

const followHostDisplayLabel = computed(() => {
  const mode =
    props.serverConfig?.defaultDisplayMode === 'physical'
      ? (props.serverConfig?.defaultOutputName
          ? (physicalDisplays.value.find(
              (d) => d.id === props.serverConfig.defaultOutputName || d.name === props.serverConfig.defaultOutputName
            )?.label || props.serverConfig.defaultOutputName)
          : t('play.target_display_primary'))
      : t('play.virtual_display_label');
  return t('play.target_display_follow_host', { mode });
});

function formatPhysicalDisplayOption(d) {
  const base = d.label || d.name || `#${d.index + 1}`;
  return d.isPrimary ? `${base} · ${t('play.primary_badge')}` : base;
}

const activeSessionBadges = computed(() => {
  const sessions = Array.isArray(props.serverConfig?.sessions) ? props.serverConfig.sessions : [];
  return sessions.map((s) => {
    const kind = s.transport === 'webrtc' ? 'WebRTC' : 'Moonlight';
    const dim = formatResolution(s.width, s.height);
    const fps = s.fps > 0 ? `${s.fps} FPS` : '';
    const parts = [s.clientName, kind, dim, fps].filter(Boolean);
    return parts.join(' · ');
  });
});
</script>

<style scoped>
/* The shared mz-* controls use in-between sizes; keep this page on the player scale. */
.play-setup-wrap :deep(.mz-btn) {
  font-size: var(--play-font-body);
  font-weight: 500;
}

.play-setup-wrap :deep(.mz-btn-sm) {
  min-height: 30px;
  font-size: var(--play-font-note);
}

.play-setup-wrap :deep(.mz-label) {
  font-size: var(--play-font-body);
  font-weight: 500;
}

.play-setup-wrap :deep(.mz-pill) {
  font-size: var(--play-font-note);
  font-weight: 500;
}

.play-setup-wrap :deep(:is(.mz-input, .mz-select)) {
  font-size: var(--play-font-field);
}

.play-setup-wrap {
  max-width: 960px;
  margin: 0 auto;
}

.play-setup-card {
  padding: 0;
  overflow: hidden;
}

.play-setup-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
  padding: 16px 20px;
  border-bottom: 1px solid var(--mz-divider);
}

.play-setup-title-wrap {
  display: flex;
  align-items: center;
  gap: 9px;
}

.play-setup-title-icon {
  color: var(--mz-accent);
  flex-shrink: 0;
}

.play-setup-title {
  margin: 0;
  font-size: var(--play-font-display);
  font-weight: 600;
  letter-spacing: -0.015em;
}

.play-setup-head-actions {
  display: flex;
  align-items: center;
  gap: 8px;
}

.play-setup-body {
  padding: 20px;
  display: flex;
  flex-direction: column;
  gap: 16px;
}

.play-alert-row {
  align-items: center;
  justify-content: space-between;
}

.play-alert-text {
  flex: 1;
  min-width: 0;
}

.play-form-stack {
  display: flex;
  flex-direction: column;
  gap: 20px;
}

.play-hero-panel {
  border-radius: var(--mz-radius-md);
  padding: 16px;
  border: 1px solid var(--mz-border);
  background: var(--mz-surface-subtle);
  display: flex;
  flex-direction: column;
  gap: 14px;
}

.play-hero-panel-active {
  border-color: var(--mz-accent-border);
  box-shadow: 0 0 0 1px var(--mz-accent-soft);
}

.play-hero-status-row {
  display: flex;
  align-items: flex-start;
  justify-content: space-between;
  gap: 10px;
  flex-wrap: wrap;
}

.play-hero-host {
  display: flex;
  align-items: flex-start;
  gap: 10px;
  min-width: 0;
  flex: 1;
}

.play-hero-dot {
  width: 9px;
  height: 9px;
  border-radius: 50%;
  margin-top: 6px;
  flex-shrink: 0;
}

.play-hero-dot.dot-idle {
  background: var(--mz-ok);
  box-shadow: 0 0 0 3px var(--mz-ok-soft);
}

.play-hero-dot.dot-streaming {
  background: var(--mz-accent);
  box-shadow: 0 0 0 3px var(--mz-accent-soft);
}

.play-hero-dot.dot-loading {
  background: var(--mz-warn);
  box-shadow: 0 0 0 3px var(--mz-warn-soft);
}

.play-hero-host-meta {
  display: flex;
  flex-direction: column;
  gap: 6px;
  min-width: 0;
}

.play-hero-host-line {
  display: flex;
  align-items: center;
  flex-wrap: wrap;
  gap: 7px;
}

.play-hero-host-name {
  font-size: var(--play-font-title);
  font-weight: 600;
  color: var(--mz-text);
  line-height: 1.3;
}

.play-hero-sessions-list {
  display: flex;
  flex-wrap: wrap;
  gap: 6px;
}

.play-hero-session-chip {
  font-size: var(--play-font-note);
  padding: 2px 8px;
  border-radius: 7px;
  background: var(--mz-surface);
  border: 1px solid var(--mz-border);
  color: var(--mz-text-secondary);
  font-variant-numeric: tabular-nums;
}

.play-hero-app-chip {
  font-weight: 600;
  color: var(--mz-text);
}

.play-hero-status-actions {
  display: flex;
  align-items: center;
  gap: 8px;
  flex-shrink: 0;
}

.play-hero-res-notice {
  font-size: var(--play-font-body);
  padding: 8px 11px;
  border-radius: var(--mz-radius-sm);
  background: var(--mz-accent-soft);
  border: 1px solid var(--mz-accent-border);
  color: var(--mz-text);
}

.play-hero-launch-row {
  display: grid;
  grid-template-columns: minmax(0, 1.35fr) minmax(0, 0.85fr) minmax(170px, 0.95fr);
  gap: 12px;
  align-items: end;
}

.play-launch-btn {
  width: 100%;
  min-height: 36px;
  font-size: var(--play-font-title);
  font-weight: 600;
}

.play-presets-bar {
  display: flex;
  flex-direction: column;
  gap: 8px;
  padding: 10px 12px;
  border-radius: var(--mz-radius-md);
  border: 1px solid var(--mz-border);
  background: var(--mz-surface-subtle);
}

.play-presets-top {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
}

.play-presets-chips,
.play-presets-actions {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 6px;
}

.play-presets-label {
  font-size: var(--play-font-note);
  font-weight: 600;
  color: var(--mz-text-muted);
  margin-right: 2px;
}

.play-presets-empty,
.play-presets-manage-hint {
  font-size: var(--play-font-note);
  color: var(--mz-text-muted);
}

.play-preset-chip {
  padding: 4px 9px;
  font-size: var(--play-font-note);
  font-variant-numeric: tabular-nums;
}

.play-preset-chip.active {
  border-color: var(--mz-accent-border);
  background: var(--mz-accent-soft, rgba(124, 92, 255, 0.16));
  color: var(--mz-accent);
  font-weight: 600;
}

.play-presets-manage-list {
  display: grid;
  grid-template-columns: repeat(auto-fill, minmax(250px, 1fr));
  gap: 6px;
  padding-top: 6px;
  border-top: 1px solid var(--mz-divider);
}

.play-preset-manage-row {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 6px;
  padding: 5px 7px;
  border-radius: var(--mz-radius-sm);
  border: 1px solid var(--mz-border);
  background: var(--mz-surface);
  min-width: 0;
}

.play-preset-manage-row.active {
  border-color: var(--mz-accent-border);
  background: var(--mz-accent-soft, rgba(124, 92, 255, 0.1));
}

.play-preset-row-main {
  display: flex;
  flex-direction: column;
  align-items: flex-start;
  gap: 1px;
  min-width: 0;
  flex: 1 1 auto;
  padding: 0;
  border: 0;
  background: none;
  color: inherit;
  text-align: left;
  cursor: pointer;
}

.play-preset-row-name {
  font-size: var(--play-font-body);
  font-weight: 600;
  color: var(--mz-text);
  max-width: 100%;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.play-preset-row-meta {
  font-size: var(--play-font-note);
  color: var(--mz-text-muted);
  font-variant-numeric: tabular-nums;
  max-width: 100%;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.play-preset-row-actions {
  display: inline-flex;
  align-items: center;
  gap: 4px;
  flex-shrink: 0;
}

.play-preset-rename-input {
  flex: 1 1 auto;
  min-width: 0;
}

.play-preset-save-inline {
  display: inline-flex;
  align-items: center;
  gap: 4px;
  width: 230px;
}

.play-input-sm {
  padding: 5px 8px;
  font-size: var(--play-font-body);
}

.play-hidden-input {
  display: none;
}

.play-section-block {
  display: flex;
  flex-direction: column;
  gap: 14px;
  padding: 14px 16px;
  border-radius: var(--mz-radius-md);
  border: 1px solid var(--mz-border);
  background: var(--mz-surface-subtle);
}

.play-section-title {
  font-size: var(--play-font-body);
  font-weight: 600;
  letter-spacing: 0.02em;
  color: var(--mz-text);
  border-bottom: 1px solid var(--mz-divider);
  padding-bottom: 8px;
}

.play-form-volume {
  display: flex;
  align-items: center;
  gap: 8px;
}

.play-form-volume .play-form-range {
  flex: 1;
  min-width: 0;
}

.play-form-range {
  --range-accent: var(--mz-accent);
  --range-track: var(--mz-border-strong);
}

.play-grid {
  display: grid;
  gap: 14px;
}

.play-grid-2 {
  grid-template-columns: repeat(2, minmax(0, 1fr));
}

.play-grid-3 {
  grid-template-columns: repeat(3, minmax(0, 1fr));
}

.play-grid-4 {
  grid-template-columns: repeat(4, minmax(0, 1fr));
}

.play-grid-video-3 {
  grid-template-columns: minmax(0, 5fr) minmax(0, 3fr) minmax(0, 4fr);
}

.play-grid-video-2 {
  grid-template-columns: minmax(0, 2fr) minmax(0, 1fr);
}

.play-label-between {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
}

.play-badge-compact {
  padding: 1px 7px;
  font-size: var(--play-font-note);
}

.play-sub-field {
  margin-top: 6px;
  display: flex;
  flex-direction: column;
  gap: 4px;
}

.play-affix-group {
  display: flex;
  align-items: stretch;
}

.play-affix-group .mz-input {
  border-top-right-radius: 0;
  border-bottom-right-radius: 0;
}

.play-affix-unit {
  display: inline-flex;
  align-items: center;
  padding: 0 9px;
  font-size: var(--play-font-note);
  font-weight: 500;
  color: var(--mz-text-muted);
  background: var(--mz-surface-subtle);
  border: 1px solid var(--mz-border-strong);
  border-left: 0;
  border-top-right-radius: var(--mz-radius-sm);
  border-bottom-right-radius: var(--mz-radius-sm);
  white-space: nowrap;
}

.play-inline-pair {
  display: flex;
  align-items: center;
  gap: 8px;
}

.play-inline-pair > :first-child {
  flex: 1;
  min-width: 0;
}

.play-select-auto {
  width: auto;
  flex-shrink: 0;
}

.play-switches-row {
  display: grid;
  grid-template-columns: repeat(2, minmax(0, 1fr));
  gap: 14px;
}

.play-form-footer {
  display: flex;
  flex-wrap: wrap;
  justify-content: flex-end;
  gap: 10px;
  padding-top: 12px;
  border-top: 1px solid var(--mz-divider);
}

.play-submit-btn {
  padding-left: 20px;
  padding-right: 20px;
}

@media (pointer: coarse) {
  .play-setup-wrap :deep(:is(.mz-btn, .mz-input, .mz-select)) {
    min-height: 44px;
  }

  .play-setup-wrap :deep(.mz-btn-sm) {
    min-height: 38px;
    padding-inline: 12px;
  }

  .play-setup-wrap :deep(.mz-btn-icon) {
    width: 38px;
    height: 38px;
    padding: 0;
  }
}

@media (max-width: 860px) {
  .play-setup-head,
  .play-setup-body {
    padding: 14px;
  }

  .play-hero-launch-row,
  .play-grid-video-3,
  .play-grid-video-2,
  .play-grid-3,
  .play-grid-2,
  .play-switches-row {
    grid-template-columns: 1fr;
  }

  .play-grid-4 {
    grid-template-columns: repeat(2, minmax(0, 1fr));
  }
}
</style>
