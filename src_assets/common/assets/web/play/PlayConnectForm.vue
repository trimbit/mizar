<template>
  <div class="mz-stack">
    <div v-if="errorMsg" class="mz-alert danger play-alert-row" role="alert">
      <span class="play-alert-text">{{ errorMsg }}</span>
      <button type="button" class="mz-btn mz-btn-ghost mz-btn-icon mz-btn-sm" :aria-label="$t('play.close')" @click="emit('clear-error')">
        <X :size="14" />
      </button>
    </div>
    <div v-if="warningMsg" class="mz-alert warn play-alert-row" role="alert">
      <span class="play-alert-text">{{ warningMsg }}</span>
      <button type="button" class="mz-btn mz-btn-ghost mz-btn-icon mz-btn-sm" :aria-label="$t('play.close')" @click="emit('clear-warning')">
        <X :size="14" />
      </button>
    </div>

    <form class="mz-stack" @submit.prevent="handleSubmit" @invalid.capture="revealInvalidField">
      <!-- Host, app and presets -->
      <section class="mz-card play-launch" :class="{ 'play-launch-active': hasActiveSessions }">
        <div class="mz-card-head">
          <div class="mz-row">
            <h2 class="mz-card-title"><MonitorPlay :size="16" />{{ hostDisplayName }}</h2>
            <span v-if="hostPlatformLabel" class="mz-pill neutral">{{ hostPlatformLabel }}</span>
            <span class="mz-pill" :class="loadingConfig ? 'neutral' : hasActiveSessions ? 'info' : 'ok'">
              {{
                loadingConfig
                  ? $t('play.host_status_checking')
                  : hasActiveSessions
                    ? $t('play.host_status_streaming', { count: serverConfig.activeSessions })
                    : $t('play.host_status_idle')
              }}
            </span>
          </div>
          <div class="mz-row">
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
            <button
              v-if="serverConfig.capabilities.fileTransfer"
              type="button"
              class="mz-btn mz-btn-sm"
              @click="emit('toggle-file-drawer')"
              :title="$t('play.file_transfer')"
            >
              <FolderUp :size="14" />
              <span>{{ $t('play.file_transfer') }}</span>
              <span v-if="activeFileUploads > 0" class="mz-pill info tabular">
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

        <div v-if="hasActiveSessions" class="mz-row">
          <span v-for="(s, idx) in activeSessionBadges" :key="idx" class="mz-pill neutral tabular">
            {{ s }}
          </span>
          <span v-if="serverConfig.runningAppName" class="mz-pill neutral">
            {{ serverConfig.runningAppName }}
          </span>
        </div>

        <div v-if="hasActiveSessions && activeResolutionLabel" class="mz-alert">
          {{ $t('play.active_resolution_lock_notice', { res: activeResolutionLabel }) }}
        </div>

        <div class="play-launch-row">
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

          <button
            type="submit"
            class="mz-btn mz-btn-primary"
            :disabled="connecting || disconnectingAll || loadingConfig || apps.length === 0 || isSelectedAppMissing"
          >
            <Loader2 v-if="connecting" :size="15" class="play-ui-spin" />
            <Play v-else :size="15" />
            <span>
              {{
                connecting
                  ? $t('play.connecting')
                  : (hasActiveSessions ? $t('play.join_stream') : $t('play.connect'))
              }}
            </span>
          </button>
        </div>

        <div class="play-presets-bar">
          <div class="play-presets-top">
            <div class="play-presets-chips">
              <span class="mz-label">{{ $t('play.scene_presets') }}</span>
              <template v-if="!managingPresets">
                <button
                  v-for="preset in scenePresets"
                  :key="preset.id"
                  type="button"
                  class="mz-btn mz-btn-sm tabular play-preset-chip"
                  :class="{ active: isScenePresetActive(preset) }"
                  :title="formatScenePresetTitle(preset)"
                  :disabled="connecting"
                  @click="emit('apply-scene-preset', preset)"
                >
                  {{ preset.name || preset.label }}
                </button>
                <template v-if="scenePresets.length === 0">
                  <span class="mz-hint">{{ $t('play.preset_empty') }}</span>
                  <button
                    type="button"
                    class="mz-btn mz-btn-sm"
                    :disabled="connecting"
                    @click="emit('restore-scene-presets')"
                  >
                    <RotateCcw :size="13" />
                    <span>{{ $t('play.preset_restore_defaults') }}</span>
                  </button>
                </template>
              </template>
              <span v-else class="mz-hint">{{ $t('play.preset_manage_hint') }}</span>
            </div>
            <div class="play-presets-actions">
              <div v-if="savingPreset" class="play-preset-save-inline">
                <input
                  ref="presetNameInputRef"
                  type="text"
                  class="mz-input mz-input-sm"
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
                  <X :size="13" />
                </button>
              </div>
              <button
                v-else
                type="button"
                class="mz-btn mz-btn-sm mz-btn-ghost"
                :disabled="connecting"
                @click="startSaveScenePreset"
              >
                <Plus :size="13" />
                <span>{{ $t('play.preset_save_current') }}</span>
              </button>
              <button
                type="button"
                class="mz-btn mz-btn-sm"
                :class="managingPresets ? 'mz-btn-primary' : 'mz-btn-ghost'"
                :disabled="connecting"
                @click="toggleManagePresets"
              >
                <Check v-if="managingPresets" :size="13" />
                <Pencil v-else :size="13" />
                <span>{{ managingPresets ? $t('play.preset_done') : $t('play.preset_manage') }}</span>
              </button>
              <button
                v-if="managingPresets"
                type="button"
                class="mz-btn mz-btn-sm mz-btn-ghost"
                :disabled="connecting"
                @click="emit('restore-scene-presets')"
              >
                <RotateCcw :size="13" />
                <span>{{ $t('play.preset_restore_defaults') }}</span>
              </button>
              <template v-if="!managingPresets">
                <button
                  type="button"
                  class="mz-btn mz-btn-sm mz-btn-ghost"
                  :disabled="connecting"
                  @click="emit('export-full-backup')"
                >
                  <Download :size="13" />
                  <span>{{ $t('play.backup_export') }}</span>
                </button>
                <button
                  type="button"
                  class="mz-btn mz-btn-sm mz-btn-ghost"
                  :disabled="connecting"
                  @click="triggerBackupImport"
                >
                  <Upload :size="13" />
                  <span>{{ $t('play.backup_import') }}</span>
                </button>
              </template>
              <input
                ref="backupFileInputRef"
                type="file"
                accept=".json,application/json"
                hidden
                @change="onBackupFileSelected"
              />
            </div>
          </div>

          <div v-if="managingPresets" class="play-presets-manage-list">
            <div v-if="scenePresets.length === 0" class="mz-hint">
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
                  class="mz-input mz-input-sm play-preset-rename-input"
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
                    <Check :size="13" />
                  </button>
                  <button
                    type="button"
                    class="mz-btn mz-btn-sm mz-btn-icon"
                    :title="$t('play.cancel')"
                    @click="cancelRenameScenePreset"
                  >
                    <X :size="13" />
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
                  <span class="mz-label">{{ preset.name || preset.label }}</span>
                  <span class="mz-hint tabular">{{ formatScenePresetTitle(preset) }}</span>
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
                    <Pencil :size="13" />
                  </button>
                  <button
                    type="button"
                    class="mz-btn mz-btn-sm mz-btn-icon"
                    :disabled="connecting"
                    :title="$t('play.preset_update_current')"
                    :aria-label="$t('play.preset_update_current')"
                    @click="emit('update-scene-preset', { id: preset.id, fromCurrent: true })"
                  >
                    <RefreshCw :size="13" />
                  </button>
                  <PlayConfirmButton
                    icon-only
                    :action="$t('play.preset_delete_btn')"
                    :hint="$t('play.preset_delete')"
                    :disabled="connecting"
                    @confirm="emit('delete-scene-preset', preset.id)"
                  >
                    <Trash2 :size="13" />
                  </PlayConfirmButton>
                </div>
              </template>
            </div>
          </div>
        </div>
      </section>

      <div class="mz-row-between">
        <nav class="mz-tabs" :aria-label="$t('play.settings_sections')">
          <button
            v-for="section in SECTIONS"
            :key="section.id"
            type="button"
            class="mz-btn mz-btn-sm mz-btn-ghost"
            :class="{ selected: activeSection === section.id }"
            :aria-pressed="activeSection === section.id"
            @click="activeSection = section.id"
          >
            <component :is="section.icon" :size="14" />{{ $t(section.title) }}
          </button>
        </nav>
        <PlayConfirmButton
          ghost
          :action="$t('play.reset_defaults')"
          :hint="$t('play.reset_defaults_hint')"
          :disabled="connecting || disconnectingAll"
          @confirm="handleResetDefaults"
        >
          <RotateCcw :size="13" />
        </PlayConfirmButton>
      </div>

      <!-- Every section stays mounted, so the browser still checks the fields of the hidden ones -->
      <section class="mz-card">
        <div class="mz-card-head">
          <h2 class="mz-card-title"><component :is="currentSection.icon" :size="16" />{{ $t(currentSection.title) }}</h2>
        </div>

        <div v-show="activeSection === 'video'" data-section="video">
          <PlayFormRow id="play-resolution" :label="$t('play.resolution')">
            <template v-if="hasActiveSessions && activeResolutionLabel" #badge>
              <span class="mz-pill info">{{ $t('play.active_resolution_badge', { res: activeResolutionLabel }) }}</span>
            </template>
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
          </PlayFormRow>

          <PlayFormRow v-if="form.resolution === 'custom'" id="play-custom-w" :label="$t('play.custom_width')">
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
          </PlayFormRow>

          <PlayFormRow v-if="form.resolution === 'custom'" id="play-custom-h" :label="$t('play.custom_height')">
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
          </PlayFormRow>

          <PlayFormRow
            id="play-fps"
            :label="$t('play.fps')"
            :hint="customFpsMode ? $t('play.custom_fps_range_hint', { min: FPS_MIN, max: streamLimits.maxFps }) : ''"
          >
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
            <input
              v-if="customFpsMode"
              id="play-custom-fps"
              ref="customFpsInputRef"
              type="number"
              class="mz-input tabular"
              :min="FPS_MIN"
              :max="streamLimits.maxFps"
              step="1"
              :aria-label="$t('play.custom_fps')"
              v-model.number="form.fps"
              :disabled="connecting"
              @blur="onCustomFpsBlur"
            />
          </PlayFormRow>

          <PlayFormRow
            v-if="serverConfig.capabilities.hidpiScale"
            id="play-scale"
            :label="$t('play.scale')"
            :hint="form.scale > 1 ? `${$t('play.logical_preview')}: ${logicalPreview.width}×${logicalPreview.height}` : ''"
          >
            <select id="play-scale" class="mz-select" v-model.number="form.scale" :disabled="connecting">
              <option v-for="opt in HIDPI_SCALE_OPTIONS" :key="opt.value" :value="opt.value">
                {{ opt.noteKey ? `${opt.label} (${$t(opt.noteKey)})` : opt.label }}
              </option>
            </select>
          </PlayFormRow>

          <PlayBitrateControl
            variant="form"
            input-id="play-bitrate"
            :min-mbps="streamLimits.minBitrateMbps"
            :max-mbps="streamLimits.maxBitrateMbps"
            :disabled="connecting"
            v-model="form.bitrateMbps"
          />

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

        <div v-show="activeSection === 'codec'" data-section="codec">
          <PlayFormRow id="play-codec" :label="$t('play.codec')">
            <select id="play-codec" class="mz-select" v-model="form.codec" :disabled="connecting">
              <option value="auto">{{ $t('play.codec_auto') }}</option>
              <option value="hevc" :disabled="!availableCodecs.includes('hevc')">HEVC (H.265)</option>
              <option value="av1" :disabled="!availableCodecs.includes('av1')">AV1</option>
              <option value="h264" :disabled="!availableCodecs.includes('h264')">H.264</option>
            </select>
          </PlayFormRow>

          <PlayFormRow id="play-color-space" :label="$t('play.color_space')">
            <select id="play-color-space" class="mz-select" v-model="form.colorSpace" :disabled="connecting">
              <option value="bt709">{{ $t('play.color_space_bt709') }}</option>
              <option value="p3">{{ $t('play.color_space_p3') }}</option>
              <option value="bt2020">{{ $t('play.color_space_bt2020') }}</option>
            </select>
          </PlayFormRow>

          <PlayFormRow id="play-bit-depth" :label="$t('play.bit_depth')">
            <select id="play-bit-depth" class="mz-select" v-model.number="form.bitDepth" :disabled="connecting">
              <option :value="8">{{ $t('play.bit_depth_8') }}</option>
              <option :value="10">{{ $t('play.bit_depth_10') }}</option>
            </select>
          </PlayFormRow>

          <PlayFormSelect
            id="play-chroma"
            :label="$t('play.chroma_subsampling')"
            :options="chromaChoices"
            v-model="form.chromaSubsampling"
            :disabled="connecting"
          />

          <PlayFormRow id="play-hdr-mode" :label="$t('play.hdr_mode')">
            <select id="play-hdr-mode" class="mz-select" v-model="form.hdrMode" :disabled="connecting">
              <option value="sdr">{{ $t('play.hdr_sdr') }}</option>
              <option value="pq">{{ $t('play.hdr_pq') }}</option>
              <option value="hlg">{{ $t('play.hdr_hlg') }}</option>
            </select>
          </PlayFormRow>

          <PlayFormSelect
            id="play-color-range"
            :label="$t('play.color_range')"
            :options="playOptions($t, 'colorRange')"
            v-model="form.fullRange"
            :disabled="connecting"
          />

          <p
            v-if="form.bitDepth === 10 || form.chromaSubsampling === '444' || form.hdrMode !== 'sdr' || form.colorSpace === 'bt2020'"
            class="mz-hint play-section-note"
          >
            {{ $t('play.video_profile_browser_fallback_hint') }}
          </p>
        </div>

        <div v-show="activeSection === 'display'" data-section="display">
          <PlayFormRow
            v-if="serverConfig.capabilities.virtualDisplay || physicalDisplays.length > 0"
            id="play-target-display"
            :label="$t('play.target_display')"
            :hint="$t('play.target_display_hint')"
          >
            <select id="play-target-display" class="mz-select" v-model="form.targetDisplay" :disabled="connecting">
              <option value="auto">{{ followHostDisplayLabel }}</option>
              <option v-if="serverConfig.capabilities.virtualDisplay" value="virtual">{{ $t('play.target_display_virtual') }}</option>
              <option value="primary">{{ $t('play.target_display_primary') }}</option>
              <option v-for="d in physicalDisplays" :key="d.id || d.name || d.index" :value="d.id || d.name">
                {{ formatPhysicalDisplayOption(d) }}
              </option>
            </select>
          </PlayFormRow>

          <PlayFormRow v-if="showWindowsScreenMode" id="play-screen-mode" :label="$t('play.screen_mode')">
            <select id="play-screen-mode" class="mz-select" v-model.number="form.customScreenMode" :disabled="connecting">
              <option :value="-1">{{ $t('play.screen_mode_follow_host') }}</option>
              <option :value="0">{{ $t('play.screen_mode_no_change') }}</option>
              <option :value="1">{{ $t('play.screen_mode_activate') }}</option>
              <option :value="2">{{ $t('play.screen_mode_primary') }}</option>
              <option :value="3">{{ $t('play.screen_mode_only') }}</option>
              <option :value="4">{{ $t('play.screen_mode_secondary') }}</option>
            </select>
          </PlayFormRow>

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

          <PlayFormRow
            id="play-sharpness"
            :label="$t('play.sharpness')"
            :hint="form.rendererMode !== 'webgl' ? $t('play.sharpness_needs_webgl') : ''"
          >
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
          </PlayFormRow>

          <PlayFormSwitch
            id="play-dynamic-resize"
            :label="$t('play.dynamic_resize')"
            :hint="$t('play.dynamic_resize_hint')"
            v-model="form.dynamicResize"
            :disabled="connecting"
          />
        </div>

        <div v-show="activeSection === 'audio'" data-section="audio">
          <PlayFormRow id="play-volume" :label="$t('play.volume')">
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
            <span class="tabular play-volume-value">{{ form.muteAudio ? $t('play.sound_muted') : `${form.volume}%` }}</span>
          </PlayFormRow>

          <PlayFormRow id="play-audio-bitrate" :label="$t('play.audio_bitrate')">
            <select id="play-audio-bitrate" class="mz-select" v-model.number="form.audioBitrateKbps" :disabled="connecting">
              <option v-for="opt in AUDIO_BITRATE_PRESETS" :key="opt.value" :value="opt.value">
                {{ opt.value }} kbps ({{ $t(opt.i18nKey) }})
              </option>
            </select>
          </PlayFormRow>

          <PlayFormSelect
            id="play-audio-ptime"
            :label="$t('play.audio_packet_duration')"
            :options="playOptions($t, 'audioPacket')"
            v-model="form.audioPacketDurationMs"
            :disabled="connecting"
          />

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

        <div v-show="activeSection === 'input'" data-section="input">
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

        <div v-show="activeSection === 'host'" data-section="host">
          <PlayFormSelect
            id="play-jitter-mode"
            :label="$t('play.jitter_mode')"
            :options="playOptions($t, 'jitter')"
            v-model="form.jitterMode"
            :disabled="connecting"
          />

          <PlayFormRow id="play-packetsize" :label="$t('play.packetsize')" :hint="$t('play.packetsize_hint')">
            <select id="play-packetsize" class="mz-select" v-model.number="form.packetsize" :disabled="connecting">
              <option :value="0">{{ $t('play.packetsize_auto') }} ({{ serverConfig.defaultPacketsize }} B)</option>
              <option v-for="opt in PACKETSIZE_PRESETS" :key="opt.value" :value="opt.value">
                {{ opt.value }} B ({{ $t(opt.i18nKey) }})
              </option>
            </select>
          </PlayFormRow>

          <PlayFormRow id="play-hud-mode" :label="$t('play.hud_mode')" wide>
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
          </PlayFormRow>

          <PlayIdleSettings variant="form" :form="form" :disabled="connecting" />

          <PlayFormRow id="play-bg-fps-mode" :label="$t('play.background_fps_mode')" :hint="backgroundFpsHint">
            <select id="play-bg-fps-mode" class="mz-select" v-model="form.backgroundFpsMode" :disabled="connecting">
              <option value="off">{{ $t('play.background_fps_off') }}</option>
              <option value="hidden">{{ $t('play.background_fps_hidden_short') }}</option>
              <option value="blur">{{ $t('play.background_fps_blur_short') }}</option>
            </select>
            <select
              v-if="form.backgroundFpsMode !== 'off'"
              id="play-bg-fps-target"
              class="mz-select"
              :aria-label="$t('play.background_fps_target')"
              v-model.number="form.backgroundFps"
              :disabled="connecting"
            >
              <option v-for="fpsVal in BACKGROUND_FPS_OPTIONS" :key="fpsVal" :value="fpsVal">
                {{ fpsVal }} FPS
              </option>
            </select>
          </PlayFormRow>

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
      </section>
    </form>
  </div>
</template>

<script setup>
import { computed, nextTick, ref, watch } from 'vue';
import { useI18n } from 'vue-i18n';
import {
  Check,
  Cpu,
  Download,
  FolderUp,
  Gamepad2,
  Gauge,
  Loader2,
  Monitor,
  MonitorPlay,
  Network,
  Pencil,
  Play,
  Plus,
  Power,
  RefreshCw,
  RotateCcw,
  SlidersHorizontal,
  Trash2,
  Upload,
  Volume2,
  VolumeX,
  X,
} from 'lucide-vue-next';
import PlayIdleSettings from './PlayIdleSettings.vue';
import PlayBitrateControl from './PlayBitrateControl.vue';
import PlayConfirmButton from './PlayConfirmButton.vue';
import PlayFormRow from './PlayFormRow.vue';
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

const SECTIONS = [
  { id: 'video', icon: Gauge, title: 'play.section_video' },
  { id: 'codec', icon: Cpu, title: 'play.section_codec_color' },
  { id: 'display', icon: Monitor, title: 'play.section_display_render' },
  { id: 'audio', icon: Volume2, title: 'play.section_audio' },
  { id: 'input', icon: Gamepad2, title: 'play.section_input' },
  { id: 'host', icon: Network, title: 'play.section_host' },
];
const activeSection = ref(SECTIONS[0].id);
const currentSection = computed(() => SECTIONS.find((section) => section.id === activeSection.value) ?? SECTIONS[0]);

let revealing = false;
/** The browser cannot point at a field it cannot show, so it would refuse to connect without saying why. */
function revealInvalidField(event) {
  const field = /** @type {HTMLInputElement} */ (event.target);
  const section = /** @type {HTMLElement | null} */ (field.closest('[data-section]'))?.dataset.section;
  if (!revealing && (!section || section === activeSection.value)) return;
  event.preventDefault();
  if (revealing || !section) return;
  revealing = true;
  activeSection.value = section;
  nextTick(() => {
    revealing = false;
    field.reportValidity();
  });
}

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
  return name || t('play.host_name_unknown');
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
.play-launch {
  display: flex;
  flex-direction: column;
  gap: 14px;
}

.play-launch .mz-card-head {
  margin-bottom: 0;
}

.play-launch-active {
  border-color: var(--mz-accent-border);
}

.play-alert-row {
  align-items: center;
  justify-content: space-between;
}

.play-alert-text {
  flex: 1;
  min-width: 0;
}

.play-launch-row {
  display: grid;
  grid-template-columns: minmax(0, 1.35fr) minmax(0, 0.85fr) minmax(170px, 0.95fr);
  gap: 12px;
  align-items: end;
}

.play-presets-bar {
  display: flex;
  flex-direction: column;
  gap: 10px;
  padding-top: 14px;
  border-top: 1px solid var(--mz-divider);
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

.play-presets-chips > .mz-label {
  margin-right: 4px;
}

.play-preset-chip.active {
  border-color: var(--mz-accent-border);
  background: var(--mz-accent-soft);
  color: var(--mz-accent);
}

.play-presets-manage-list {
  display: grid;
  grid-template-columns: repeat(auto-fill, minmax(250px, 1fr));
  gap: 8px;
}

.play-preset-manage-row {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  min-width: 0;
  padding: 6px 8px;
  border: 1px solid var(--mz-border);
  border-radius: var(--mz-radius-sm);
}

.play-preset-manage-row.active {
  border-color: var(--mz-accent-border);
  background: var(--mz-accent-soft);
}

.play-preset-row-main {
  display: flex;
  flex: 1 1 auto;
  flex-direction: column;
  align-items: flex-start;
  gap: 1px;
  min-width: 0;
  padding: 0;
  border: 0;
  background: none;
  color: inherit;
  text-align: left;
  cursor: pointer;
}

.play-preset-row-main > span {
  max-width: 100%;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.play-preset-row-actions {
  display: inline-flex;
  flex-shrink: 0;
  align-items: center;
  gap: 4px;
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

.play-section-note {
  margin: 0;
  padding-top: 12px;
  border-top: 1px solid var(--mz-divider);
}

.play-form-range {
  flex: 1;
  min-width: 0;
  --range-accent: var(--mz-accent);
  --range-track: var(--mz-border-strong);
}

.play-volume-value {
  min-width: 36px;
  text-align: right;
}

@media (max-width: 860px) {
  .play-launch-row {
    grid-template-columns: 1fr;
  }
}
</style>
