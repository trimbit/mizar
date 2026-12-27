import { computed, nextTick, reactive, ref, shallowRef, watch } from 'vue';
import {
  CURSOR_MODE_LOCAL,
  CURSOR_MODE_REMOTE,
  createCursorShapeCache,
  normalizeCursorMode,
  resolveEffectiveCursorMode,
  resolveHostCursorCommand,
  shouldSyncCursorShape,
  shouldUseVirtualTouchCursor,
  supportsLocalCursorMode,
} from './cursor_controller.js';
import { StreamInputHandler, getVideoContentRect } from './input_handler.js';
import {
  resolveHostStreamLimits,
  RESOLUTION_PRESETS,
  SCALE_MAX,
  SCALE_MIN,
  applySessionStats,
  buildConnectOptions,
  computeEffectiveBackgroundFpsCap,
  computeLogicalResolution,
  createInitialStats,
  formatResolution,
  formatScaleLabel,
  getVideoProfileFallbacks,
  mapHudModeToHudState,
  resetStats,
  resolveStreamDimensions,
  sanitizeStreamResolution,
  snapScaleOption,
  pickReconnectSettings,
} from './play_settings.js';
import { requestErrorText } from './play_http.js';
import { DEFAULT_AUDIBLE_VOLUME, toggleSound, volumeAdjustable } from './sound_state.js';
import { createStreamQualityTracker } from './stream_quality.js';
import { ReconnectController } from './reconnect_controller.js';
import { WebGlVideoRenderer, shouldBypassWebGlForVideoProfile } from './webgl_renderer.js';
import {
  WebRtcStreamSession,
  disconnectAllHostSessions,
  fetchWebRtcConfig,
} from './webrtc_session.js';

const BACKGROUND_FPS_DEBOUNCE_MS = 800;
export const PICTURE_OVERDUE_MS = 5000;

export function createStreamState() {
  const phase = ref('idle');
  return {
    phase,
    // Keep the stage mounted while changing profiles or recovering a connection.
    isStreaming: computed(() => ['waiting', 'streaming', 'restarting', 'recovering'].includes(phase.value)),
    connectionLost: computed(() => phase.value === 'recovering'),
    // The session is set up, but the user still sees black.
    awaitingPicture: computed(() => phase.value === 'waiting'),
    pictureOverdue: ref(false),
    multiSessionResizeLocked: ref(false),
    negotiated: ref(null),
    stats: reactive(createInitialStats()),
    streamQuality: shallowRef({ level: 'good', reason: '', value: 0 }),
  };
}

export function useStreamSession({
  form,
  serverConfig,
  t = (key, _params) => key,
  playRootRef,
  stageRef,
  videoRef,
  canvasRef,
  customOverlayRef,
  isHudElement,
  ownsKeyboard,
  hudState,
  hudKeysOpen,
  activeDrawer,
  hudEdgeHidden,
  customButtonsEditing,
  closeActiveDrawer,
  closeDrawer,
  clampHudPosition,
  showHudToast,
  clearHudToast = () => {},
  errorMsg,
  warningMsg,
  clipboardController,
  handleIncomingClipboardFileOffer,
  dismissClipboardFileOffer,
  resetClipboardFileOffersMuted,
  clearFileOfferDownloadTimers,
  loadConfig,
  displaysCtx,
  viewportCtx,
  isStatsUiVisible,
  resetStickyMods,
  handleShortcut,
  isUnmounted,
  streamState,
}) {
  const { phase, isStreaming, connectionLost, awaitingPicture, pictureOverdue, multiSessionResizeLocked, negotiated, stats, streamQuality } =
    streamState;
  const qualityTracker = createStreamQualityTracker();
  const connecting = computed(() => phase.value === 'starting' || phase.value === 'stopping');
  const disconnectingAll = ref(false);
  const connectionState = ref('new');
  /** @type {Record<string, any>} */
  const reconnectState = reactive({});
  const reconnecting = computed(() => reconnectState.status === 'attempting');
  const adaptiveResState = reactive({
    scaled: false,
    width: 0,
    height: 0,
    baseWidth: 0,
    baseHeight: 0,
  });

  const liveBitrateMbps = ref(20);
  let confirmedBitrateMbps = 20;
  const liveScale = ref(1.0);
  const scaleUpdating = ref(false);
  const abrPulse = ref(false);
  const micMuted = ref(false);
  /** The user asked for the microphone but the browser or system did not hand one over. */
  const micBlocked = ref(false);
  const hasActiveMic = ref(false);
  const hostCursorEnabled = ref(true);
  const localCursorCss = ref('auto');
  const localCursorShape = ref(null);
  const virtualCursorPos = reactive({
    normX: 0.5,
    normY: 0.5,
    screenX: 0,
    screenY: 0,
    visible: false,
  });
  const cursorShapeCache = createCursorShapeCache(64);
  const localCursorSupported = supportsLocalCursorMode();
  const isFullscreen = ref(false);
  const isPointerLocked = ref(false);
  const autoplayMuted = ref(false);
  const webglActive = ref(false);
  const activeSession = shallowRef(null);
  const isWindowFocused = ref(typeof document === 'undefined' ? true : document.hasFocus());

  let inputHandler = null;
  let webglRenderer = null;
  let wakeLockSentinel = null;
  let scaleUpdateTimer = null;
  let abrPulseTimer = null;
  let backgroundFpsTimer = null;
  let activeBackgroundFpsCap = 0;
  let pendingBackgroundFpsCap = null;
  let manualResizePending = false;
  let pendingRequestedScale = null;

  const effectiveCursorMode = computed(() =>
    resolveEffectiveCursorMode({
      mode: form.cursorMode,
      mouseMode: form.mouseMode,
      pointerLocked: isPointerLocked.value,
    })
  );

  const stageCursorStyle = computed(() =>
    !customButtonsEditing.value &&
    serverConfig.capabilities.localCursor &&
    effectiveCursorMode.value === CURSOR_MODE_LOCAL
      ? { '--play-synced-cursor': localCursorCss.value }
      : {}
  );

  const useVirtualTouchCursor = computed(() =>
    shouldUseVirtualTouchCursor({
      effectiveCursorMode: effectiveCursorMode.value,
      localCursorSupported,
      touchMode: form.touchMode,
    })
  );

  const cursorShapeSyncEnabled = computed(() =>
    shouldSyncCursorShape({
      capabilitiesLocalCursor: serverConfig.capabilities.localCursor,
      effectiveCursorMode: effectiveCursorMode.value,
      localCursorSupported,
      touchMode: form.touchMode,
    })
  );

  const desiredCursorScale = computed(() => {
    if (!useVirtualTouchCursor.value) return 1;
    const dpr =
      typeof window !== 'undefined' && Number.isFinite(window.devicePixelRatio)
        ? window.devicePixelRatio
        : 1;
    return Math.max(1, Math.min(3, Math.ceil(dpr)));
  });

  function syncVirtualCursorScreenPos() {
    if (!useVirtualTouchCursor.value || !isStreaming.value || !videoRef.value) {
      virtualCursorPos.visible = false;
      return;
    }
    const content = getVideoContentRect(videoRef.value, viewportCtx.effectiveVideoFitMode.value);
    if (content.width <= 0 || content.height <= 0) {
      virtualCursorPos.visible = false;
      return;
    }
    virtualCursorPos.screenX = content.left + virtualCursorPos.normX * content.width;
    virtualCursorPos.screenY = content.top + virtualCursorPos.normY * content.height;
    virtualCursorPos.visible = true;
  }

  const shouldUseWebGlCanvas = computed(
    () => form.rendererMode === 'webgl' && !shouldBypassWebGlForVideoProfile(negotiated.value)
  );

  const currentStreamResolution = computed(() => {
    const w = stats.videoWidth || negotiated.value?.width || 0;
    const h = stats.videoHeight || negotiated.value?.height || 0;
    return w > 0 && h > 0 ? { width: w, height: h } : null;
  });

  const isStatsAbrActive = computed(() => Boolean(form.enableAbr || form.enableAdaptiveResolution));

  const logicalPreview = computed(() => {
    const dim = resolveDimensions();
    return computeLogicalResolution(dim.width, dim.height, form.scale);
  });

  const liveLogicalPreview = computed(() => {
    const w = negotiated.value?.width || stats.videoWidth || 0;
    const h = negotiated.value?.height || stats.videoHeight || 0;
    const scale = Number(liveScale.value) || 1.0;
    if (w <= 0 || h <= 0 || scale <= 1.001) return null;
    return computeLogicalResolution(w, h, scale);
  });

  const isExactOneToOne = computed(() => {
    if (!stats.videoWidth || !stats.renderWidth) return false;
    return Math.abs(stats.videoWidth - stats.renderWidth) <= 1 && Math.abs(stats.videoHeight - stats.renderHeight) <= 1;
  });

  function resolveDimensions() {
    const activeRes =
      serverConfig.activeSessions > 0 &&
      serverConfig.activeResolution &&
      Number(serverConfig.activeResolution.width) > 0 &&
      Number(serverConfig.activeResolution.height) > 0
        ? serverConfig.activeResolution
        : null;
    return resolveStreamDimensions(form, viewportCtx.windowResolution.value, activeRes);
  }

  function clearBackgroundFpsTimer() {
    clearTimeout(backgroundFpsTimer);
    backgroundFpsTimer = null;
  }

  function applyBackgroundFpsCap(targetCap) {
    if (!isStreaming.value || !activeSession.value) return;
    const normalized = Math.max(0, Math.round(Number(targetCap) || 0));
    if (normalized === (pendingBackgroundFpsCap ?? activeBackgroundFpsCap)) return;
    if (activeSession.value.setFpsCap(normalized)) pendingBackgroundFpsCap = normalized;
  }

  function syncBackgroundFpsCap({ immediate = false } = {}) {
    clearBackgroundFpsTimer();
    if (!isStreaming.value || !activeSession.value) {
      activeBackgroundFpsCap = 0;
      return;
    }
    const isHidden = typeof document !== 'undefined' && document.visibilityState === 'hidden';
    const desiredCap = computeEffectiveBackgroundFpsCap({
      mode: form.backgroundFpsMode,
      backgroundFps: form.backgroundFps,
      streamFps: negotiated.value?.fps || form.fps,
      isHidden,
      hasFocus: isWindowFocused.value,
    });

    if (desiredCap === 0) {
      applyBackgroundFpsCap(0);
      return;
    }
    if (immediate || activeBackgroundFpsCap > 0) {
      applyBackgroundFpsCap(desiredCap);
      return;
    }
    backgroundFpsTimer = setTimeout(() => {
      backgroundFpsTimer = null;
      if (!isStreaming.value || !activeSession.value || isUnmounted()) return;
      const stillHidden = typeof document !== 'undefined' && document.visibilityState === 'hidden';
      const confirmedCap = computeEffectiveBackgroundFpsCap({
        mode: form.backgroundFpsMode,
        backgroundFps: form.backgroundFps,
        streamFps: negotiated.value?.fps || form.fps,
        isHidden: stillHidden,
        hasFocus: isWindowFocused.value,
      });
      applyBackgroundFpsCap(confirmedCap);
    }, BACKGROUND_FPS_DEBOUNCE_MS);
  }

  function applyAudioMute(muted) {
    const nextMuted = Boolean(muted);
    if (activeSession.value) {
      activeSession.value.setAudioMuted(nextMuted);
    } else if (videoRef.value) {
      videoRef.value.muted = nextMuted;
    }
  }

  async function acquireWakeLock() {
    if (!form.keepAwake || !isStreaming.value || isUnmounted() || !navigator.wakeLock?.request) return;
    try {
      const sentinel = await navigator.wakeLock.request('screen');
      if (!isStreaming.value || !form.keepAwake || isUnmounted()) {
        try {
          await sentinel.release();
        } catch (_) {}
        return;
      }
      wakeLockSentinel = sentinel;
      sentinel.addEventListener('release', () => {
        if (wakeLockSentinel === sentinel) {
          wakeLockSentinel = null;
        }
      });
    } catch (_) {}
  }

  async function releaseWakeLock() {
    const sentinel = wakeLockSentinel;
    wakeLockSentinel = null;
    await sentinel?.release().catch(() => {});
  }

  function releaseAllSessionInputs() {
    inputHandler?.releaseAllInputs();
    resetStickyMods();
  }

  function stopRenderer() {
    if (webglRenderer) {
      webglRenderer.stop();
      webglRenderer = null;
    }
    webglActive.value = false;
  }

  function startRendererIfNeeded({ notifyBypass = false } = {}) {
    stopRenderer();
    if (form.rendererMode !== 'webgl' || !videoRef.value) {
      return;
    }
    if (shouldBypassWebGlForVideoProfile(negotiated.value)) {
      if (notifyBypass) {
        showHudToast(t('play.renderer_native_active_profile'));
      }
      return;
    }
    if (!canvasRef.value) {
      return;
    }
    const renderer = new WebGlVideoRenderer({
      videoEl: videoRef.value,
      canvasEl: canvasRef.value,
      sharpness: form.sharpness,
      fitMode: viewportCtx.effectiveVideoFitMode.value,
      colorSpace: negotiated.value?.colorSpace || form.colorSpace || 'bt709',
      onFallback: (reason) => {
        webglActive.value = false;
        webglRenderer = null;
        showHudToast(t('play.renderer_native_fallback', { reason }));
      },
    });
    if (renderer.start()) {
      webglRenderer = renderer;
      webglActive.value = true;
    }
  }

  function handleUnexpectedDisconnect(reason = '') {
    phase.value = 'recovering';
    releaseAllSessionInputs();
    reconnectController.onConnectionLost(reason);
  }

  function handleForegroundHealthyResume() {
    if (!isStreaming.value || !activeSession.value) return;
    activeSession.value.ensureVideoPlayback();
    activeSession.value.requestIdr();
    startRendererIfNeeded();
    if (form.keepAwake && !wakeLockSentinel) {
      acquireWakeLock();
    }
    clipboardController.onFocusSync();
  }

  async function performReconnectAttempt() {
    await cleanupLocalSession({ beacon: true, notifyServer: true, keepStage: true, showDisconnectOverlay: true });
    if (isUnmounted() || phase.value !== 'recovering') {
      return { ok: false, error: 'Reconnect cancelled' };
    }
    return startStream({ isReconnect: true });
  }

  const reconnectController = new ReconnectController({
    isEnabled: () => Boolean(form.autoReconnect),
    shouldReconnect: () => isStreaming.value && !isUnmounted(),
    isHidden: () => typeof document !== 'undefined' && document.visibilityState === 'hidden',
    isOnline: () => (typeof navigator !== 'undefined' && typeof navigator.onLine === 'boolean' ? navigator.onLine : true),
    getHealth: () => (activeSession.value ? activeSession.value.getConnectionHealth() : 'closed'),
    doReconnect: () => performReconnectAttempt(),
    onResumeHealthy: () => handleForegroundHealthyResume(),
    onStateChange: (snap) => Object.assign(reconnectState, snap),
  });
  Object.assign(reconnectState, reconnectController.getSnapshot());

  // A connected stream without a picture usually means the host cannot capture its screen.
  let pictureTimer = null;
  watch(
    () => awaitingPicture.value && connectionState.value === 'connected',
    (waiting) => {
      clearTimeout(pictureTimer);
      pictureOverdue.value = false;
      if (waiting) pictureTimer = setTimeout(() => (pictureOverdue.value = true), PICTURE_OVERDUE_MS);
    },
    { flush: 'sync' }
  );

  function onConnected(hasPicture) {
    phase.value = hasPicture ? 'streaming' : 'waiting';
    clearHudToast();
    reconnectController.onConnected();
    syncBackgroundFpsCap({ immediate: true });
  }

  async function startStream(opts = {}) {
    const isReconnect = Boolean(opts?.isReconnect);
    if (connecting.value || (!isReconnect && isStreaming.value)) {
      return { ok: false, error: 'Stream is already connecting' };
    }
    if (!isReconnect) {
      reconnectController.cancel();
      errorMsg.value = '';
      phase.value = 'starting';
    }
    warningMsg.value = '';
    connectionState.value = 'connecting';
    autoplayMuted.value = false;

    viewportCtx.syncWindowMetrics();
    const resolvedDim = resolveDimensions();
    const { width, height } = resolvedDim;

    if (videoRef.value) {
      videoRef.value.playsInline = true;
      videoRef.value.muted = Boolean(form.muteAudio);
      videoRef.value.volume = Math.max(0, Math.min(1, Number(form.volume) / 100));
    }

    const isCurrent = () => !isUnmounted() && activeSession.value === newSession;
    const guard = (fn) => (...args) => {
      if (isCurrent()) return fn(...args);
    };
    const newSession = new WebRtcStreamSession({
      onStreamReady: guard(() => onConnected(true)),
      onFirstFrame: guard(() => {
        if (awaitingPicture.value) phase.value = 'streaming';
      }),
      onStateChange: guard((state) => {
        connectionState.value = state;
        if (state === 'connected') {
          onConnected(newSession.hasPicture);
        } else if (state === 'disconnected' && isStreaming.value) {
          reconnectController.onDisconnected();
        } else if ((state === 'failed' || state === 'closed') && isStreaming.value) {
          handleUnexpectedDisconnect(`WebRTC connection ${state}`);
        }
      }),
      onChannelClose: guard((channelName) => {
        if (channelName === 'control' && isStreaming.value) {
          handleUnexpectedDisconnect('Control channel closed');
        }
      }),
      onStats: guard((s) => {
        applySessionStats(stats, s);
        // Good latency says nothing while there is no picture to judge.
        if (!awaitingPicture.value) streamQuality.value = qualityTracker.push(stats, performance.now());
      }),
      getRenderDimensions: () => (webglActive.value && webglRenderer ? webglRenderer.getRenderDimensions() : null),
      getVideoFitMode: () => viewportCtx.effectiveVideoFitMode.value,
      onClipboardText: guard((text, token) => clipboardController.handleIncomingText(text, token)),
      onClipboardPng: guard((base64, token) => clipboardController.handleIncomingPng(base64, token)),
      onClipboardPngBlob: guard((blob, token) => clipboardController.handleIncomingPngBlob(blob, token)),
      onClipboardFileOffer: guard((offer) => handleIncomingClipboardFileOffer(offer)),
      onResized: guard((msg) => {
        clearTimeout(scaleUpdateTimer);
        scaleUpdateTimer = null;
        const wasScaleUpdating = scaleUpdating.value;
        const requestedScale = pendingRequestedScale;
        pendingRequestedScale = null;
        scaleUpdating.value = false;
        const prevScale = liveScale.value;
        const hasScale = typeof msg?.scale === 'number' && msg.scale >= SCALE_MIN && msg.scale <= SCALE_MAX;
        if (msg?.ok) {
          multiSessionResizeLocked.value = false;
          adaptiveResState.scaled = false;
          if (negotiated.value) {
            const next = { ...negotiated.value };
            if (msg.width > 0 && msg.height > 0) {
              next.width = msg.width;
              next.height = msg.height;
            }
            if (hasScale) {
              next.scale = msg.scale;
            }
            negotiated.value = next;
          }
          if (hasScale) {
            const snapped = snapScaleOption(msg.scale);
            liveScale.value = snapped;
            form.scale = snapped;
          }
          const actualScale = Number(liveScale.value) || 1.0;
          const scaleChanged = hasScale && Math.abs(msg.scale - prevScale) >= 0.005;
          if (scaleChanged || wasScaleUpdating) {
            const dimLabel = formatResolution(
              msg.width || negotiated.value?.width || 0,
              msg.height || negotiated.value?.height || 0
            );
            const scaleLabel = formatScaleLabel(actualScale);
            if (requestedScale && requestedScale > 1.005 && actualScale < requestedScale - 0.02) {
              if (actualScale <= 1.005) {
                showHudToast(
                  dimLabel
                    ? t('play.hidpi_unsupported_for_res_toast', {
                        scale: scaleLabel,
                        requested: formatScaleLabel(requestedScale),
                        res: dimLabel,
                      })
                    : t('play.hidpi_unsupported_toast', {
                        scale: scaleLabel,
                        requested: formatScaleLabel(requestedScale),
                      })
                );
              } else {
                showHudToast(
                  dimLabel
                    ? t('play.hidpi_clamped_for_res_toast', { scale: scaleLabel, res: dimLabel })
                    : t('play.hidpi_clamped_toast', { scale: scaleLabel })
                );
              }
            } else {
              showHudToast(
                dimLabel
                  ? t('play.hidpi_updated_with_res_toast', { scale: scaleLabel, res: dimLabel })
                  : t('play.hidpi_updated_toast', { scale: scaleLabel })
              );
            }
          } else if (msg.width > 0 && msg.height > 0) {
            showHudToast(t('play.resized_toast', { res: formatResolution(msg.width, msg.height) }));
          }
        } else {
          if (hasScale) {
            const snapped = snapScaleOption(msg.scale);
            liveScale.value = snapped;
            form.scale = snapped;
          }
          if (msg?.reason === 'multi_session') {
            multiSessionResizeLocked.value = true;
            if (manualResizePending || wasScaleUpdating) {
              showHudToast(t('play.multi_session_resize_skipped'));
            }
          } else if (msg?.reason === 'not_virtual_display') {
            if (manualResizePending || wasScaleUpdating) {
              showHudToast(t('play.resize_virtual_only_hint'));
            }
          } else if (wasScaleUpdating) {
            showHudToast(t('play.hidpi_switch_failed'));
          } else if (manualResizePending) {
            showHudToast(t('play.resize_failed_toast'));
          }
          manualResizePending = false;
        }
      }),
      onIdleFpsChanged: guard((msg) => {
        if (!msg.ok) showHudToast(t('play.idle_failed'));
      }),
      onFpsCapChanged: guard((msg) => {
        if (msg.fps === pendingBackgroundFpsCap) pendingBackgroundFpsCap = null;
        if (msg.ok) activeBackgroundFpsCap = msg.fps;
      }),
      onBitrateChanged: guard((msg) => {
        if (msg?.bitrateKbps > 0) {
          const nextMbps = Math.max(1, Math.round(msg.bitrateKbps / 1000));
          confirmedBitrateMbps = nextMbps;
          liveBitrateMbps.value = nextMbps;
          if (msg.ok && !msg.reason) showHudToast(t('play.bitrate_updated_toast', { mbps: nextMbps }));
          if (msg.reason) {
            abrPulse.value = true;
            clearTimeout(abrPulseTimer);
            abrPulseTimer = setTimeout(() => {
              abrPulse.value = false;
            }, 1200);
          }
        }
      }),
      onAbrChanged: guard((msg) => {
        if (typeof msg?.enabled === 'boolean') {
          form.enableAbr = msg.enabled;
          showHudToast(
            t('play.toggle_state_toast', {
              label: 'ABR',
              state: t(msg.enabled ? 'play.custom_enabled' : 'play.custom_disabled'),
            })
          );
        }
      }),
      onAdaptiveResolutionChanged: guard((msg) => {
        if (typeof msg?.enabled === 'boolean') {
          if (form.enableAdaptiveResolution !== msg.enabled) {
            form.enableAdaptiveResolution = msg.enabled;
            showHudToast(
              t('play.toggle_state_toast', {
                label: t('play.adaptive_resolution_chip'),
                state: t(msg.enabled ? 'play.custom_enabled' : 'play.custom_disabled'),
              })
            );
          }
        }
        if (typeof msg?.scaled === 'boolean') {
          const wasScaled = adaptiveResState.scaled;
          adaptiveResState.scaled = msg.scaled;
          adaptiveResState.width = msg.width || 0;
          adaptiveResState.height = msg.height || 0;
          adaptiveResState.baseWidth = msg.baseWidth || 0;
          adaptiveResState.baseHeight = msg.baseHeight || 0;
          if (msg.scaled && msg.width > 0 && msg.height > 0 && msg.baseWidth > 0 && msg.baseHeight > 0) {
            showHudToast(
              t('play.adaptive_resolution_scaled', {
                w: msg.width,
                h: msg.height,
                bw: msg.baseWidth,
                bh: msg.baseHeight,
              })
            );
          } else if (wasScaled && !msg.scaled && msg.width > 0 && msg.height > 0) {
            showHudToast(t('play.adaptive_resolution_restored', { w: msg.width, h: msg.height }));
          }
        }
      }),
      onDisplaySwitched: guard((msg) => {
        displaysCtx.handleDisplaySwitched(msg);
        if (
          msg?.ok !== false &&
          typeof msg?.scale === 'number' &&
          msg.scale >= SCALE_MIN &&
          msg.scale <= SCALE_MAX
        ) {
          const snapped = snapScaleOption(msg.scale);
          liveScale.value = snapped;
          if (negotiated.value) {
            negotiated.value = { ...negotiated.value, scale: msg.scale };
          }
        }
      }),
      onDisplaysChanged: guard((msg) => displaysCtx.handleDisplaysChanged(msg)),
      onVirtualDisplayDestroyed: guard((msg) => displaysCtx.handleVirtualDisplayDestroyed(msg)),
      onChannelReady: guard((label) => {
        if (label === 'control') {
          cursorShapeCache.clear();
          localCursorCss.value = 'auto';
          localCursorShape.value = null;
          activeBackgroundFpsCap = 0;
          if (form.idlePolicy?.mode && form.idlePolicy.mode !== 'host') newSession.setIdleFps(form.idlePolicy);
          syncHostCursorMode(newSession);
          if (useVirtualTouchCursor.value) {
            nextTick(() => {
              syncVirtualCursorScreenPos();
              inputHandler?.syncVirtualCursorToHost?.();
            });
          }
          syncBackgroundFpsCap({ immediate: true });
          newSession.setStatsPollingMode({
            uiVisible: isStatsUiVisible.value,
            abrActive: isStatsAbrActive.value,
            jitterMode: form.jitterMode,
          });
          displaysCtx.refreshHostDisplays();
        }
      }),
      onEncoderFailed: guard(() => {
        if (!isStreaming.value) return;
        // The host refuses new streams until the Mac is restarted, so do not reconnect.
        disconnectStream().finally(() => {
          errorMsg.value = t('play.encoder_failed');
        });
      }),
      onHostCursorChanged: guard((msg) => {
        if (typeof msg?.enabled === 'boolean') {
          hostCursorEnabled.value = msg.enabled;
        }
      }),
      onCursorModeChanged: guard((msg) => {
        if (typeof msg?.hostCursor === 'boolean') {
          hostCursorEnabled.value = msg.hostCursor;
        }
        if (msg?.mode === CURSOR_MODE_REMOTE) {
          cursorShapeCache.clear();
          localCursorCss.value = 'auto';
          localCursorShape.value = null;
        }
      }),
      onCursorShape: guard((msg) => {
        if (effectiveCursorMode.value !== CURSOR_MODE_LOCAL) return;
        const applied = cursorShapeCache.applyMessage(msg);
        if (applied) {
          localCursorCss.value = applied.cssValue;
          localCursorShape.value = applied;
        }
      }),
      onAutoplayMuted: guard(() => {
        autoplayMuted.value = true;
        showHudToast(t('play.autoplay_muted_toast'));
      }),
      onMicUnavailable: guard(() => {
        warningMsg.value = t('play.mic_unavailable');
      }),
      onError: guard((msg) => {
        if (isStreaming.value) {
          handleUnexpectedDisconnect(msg);
        } else {
          console.warn('[play]', msg);
          errorMsg.value = t('play.connect_failed');
        }
      }),
    });
    activeSession.value = newSession;

    try {
      let activeIceServers = serverConfig.iceServers;
      let activeHasTurn = serverConfig.hasTurnRelay;
      if (activeHasTurn) {
        try {
          const freshCfg = await fetchWebRtcConfig(newSession.lifetime.signal);
          if (!isCurrent()) return { ok: false, error: 'Session cancelled' };
          if (Array.isArray(freshCfg?.iceServers)) {
            activeIceServers = freshCfg.iceServers;
            serverConfig.iceServers = activeIceServers;
            activeHasTurn = Boolean(freshCfg.hasTurnRelay);
            serverConfig.hasTurnRelay = activeHasTurn;
          }
        } catch (_) {
          // Fall back to cached ICE config if refresh fails transiently.
        }
      }

      if (!isCurrent()) return { ok: false, error: 'Session cancelled' };

      const { bitrateMbps, options: connectOptions } = buildConnectOptions(form, serverConfig, {
        width,
        height,
        iceServers: activeIceServers,
        hasTurnRelay: activeHasTurn,
        targetDisplayOverride: isReconnect ? displaysCtx.liveDisplayOverride?.value || '' : '',
      });
      const requested = pickReconnectSettings(form);
      connectOptions.clipboardBlob = serverConfig.clipboardBlobSupported;
      connectOptions.clipboardAck = serverConfig.clipboardAck;
      confirmedBitrateMbps = bitrateMbps;
      liveBitrateMbps.value = bitrateMbps;
      const result = await newSession.connect(connectOptions, videoRef.value);

      if (!result || !isCurrent()) {
        if (result) {
          await newSession.disconnect({ beacon: false, notifyServer: true }).catch(() => {});
        }
        return { ok: false, error: 'Session cancelled' };
      }
      negotiated.value = {
        ...(result.negotiated || {}),
        audioBitrateKbps: result.negotiated?.audioBitrateKbps ?? connectOptions.audioBitrateKbps,
        audioPacketDurationMs: result.negotiated?.audioPacketDurationMs ?? connectOptions.audioPacketDurationMs,
        audioVbr: result.negotiated?.audioVbr ?? connectOptions.audioVbr,
        audioSilenceSuppression:
          result.negotiated?.audioSilenceSuppression ?? connectOptions.audioSilenceSuppression,
        hostAudio: result.negotiated?.hostAudio ?? connectOptions.hostAudio,
        enableMic: Boolean(newSession.hasMic()),
        requested,
      };
      const profileFallback = getVideoProfileFallbacks(form, result.negotiated);
      liveScale.value = snapScaleOption(result.negotiated?.scale ?? form.scale);
      scaleUpdating.value = false;
      if (newSession.getConnectionHealth() === 'dead') throw new Error(t('play.connect_failed'));
      if (phase.value === 'starting' || phase.value === 'restarting' || phase.value === 'recovering') {
        phase.value = newSession.hasPicture ? 'streaming' : 'waiting';
      }
      activeBackgroundFpsCap = 0;
      syncBackgroundFpsCap({ immediate: true });
      const adoptedActiveResolution = Boolean(resolvedDim.lockedToActive);
      if (adoptedActiveResolution) {
        multiSessionResizeLocked.value = true;
        const nw = result.negotiated?.width || width;
        const nh = result.negotiated?.height || height;
        showHudToast(t('play.active_resolution_adopted_toast', { res: `${nw}×${nh}` }));
      } else {
        multiSessionResizeLocked.value = false;
      }
      if (!isReconnect) {
        closeActiveDrawer('hud', { restoreFocus: false });
        hudState.value = mapHudModeToHudState(form.hudMode);
      }
      hasActiveMic.value = newSession.hasMic();
      micBlocked.value = Boolean(connectOptions.enableMic) && !hasActiveMic.value;
      micMuted.value = false;
      hudKeysOpen.value = false;
      if (form.keepAwake) {
        acquireWakeLock();
      }

      await nextTick();
      if (!isCurrent() || !isStreaming.value) {
        return { ok: false, error: 'Session cancelled' };
      }
      if (profileFallback.hasFallback) {
        showHudToast(
          t('play.video_profile_fallback_toast', {
            actual: profileFallback.actualLabel,
            requested: profileFallback.missing.join(' / '),
          }),
          { durationMs: 5500, priority: 1 }
        );
      }
      if (typeof window !== 'undefined') {
        window.scrollTo(0, 0);
      }
      viewportCtx.viewport.scale = 1;
      viewportCtx.viewport.panX = 0;
      viewportCtx.viewport.panY = 0;
      viewportCtx.keyboardLiftY.value = 0;
      viewportCtx.syncWindowMetrics();
      viewportCtx.syncBaselineViewportHeight();
      clampHudPosition();
      stageRef.value?.focus();
      void newSession.ensureVideoPlayback();
      startRendererIfNeeded({ notifyBypass: true });

      inputHandler = new StreamInputHandler({
        targetEl: stageRef.value,
        videoEl: videoRef.value,
        session: newSession,
        isHudElement,
        onPointerLockChange: (locked) => {
          isPointerLocked.value = locked;
        },
        onRequestPointerLock: () => {
          togglePointerLock();
        },
        ownsKeyboard,
        onShortcut: handleShortcut,
        onPasteShortcut: (e, combo) => clipboardController.handlePasteShortcut(e, combo),
        onCancelPaste: () => clipboardController.cancelPendingPaste(),
        onTouchAnchor: (pt) => viewportCtx.setTouchAnchor(pt),
        onTouchFeedback: (fb) => viewportCtx.pushTouchRipple(fb),
        onViewportGesture: (g) => viewportCtx.handleViewportGesture(g),
        onVirtualCursorMove: (pos) => {
          virtualCursorPos.normX = pos.normX;
          virtualCursorPos.normY = pos.normY;
          virtualCursorPos.screenX = pos.screenX;
          virtualCursorPos.screenY = pos.screenY;
          virtualCursorPos.visible = true;
        },
        getViewportScale: () => viewportCtx.viewport.scale,
        options: {
          mouseMode: form.mouseMode,
          reverseScroll: form.reverseScroll,
          swapCtrlMeta: form.swapCtrlMeta,
          swapMouseButtons: form.swapMouseButtons,
          touchMode: form.touchMode,
          trackpadSensitivity: form.trackpadSensitivity,
          enableGamepad: form.enableGamepad,
          swapGamepadButtons: form.swapGamepadButtons,
          fitMode: viewportCtx.effectiveVideoFitMode.value,
          virtualTrackpadCursor: useVirtualTouchCursor.value,
        },
      });
      inputHandler.attach();
      if (useVirtualTouchCursor.value) {
        nextTick(() => {
          syncVirtualCursorScreenPos();
        });
      }

      if (!isReconnect && form.displayMode === 'fullscreen' && !document.fullscreenElement) {
        toggleFullscreen();
      } else if (form.captureShortcuts === 'always' && navigator.keyboard?.lock) {
        navigator.keyboard.lock().catch(() => {});
      }
      return { ok: true };
    } catch (err) {
      console.warn('[play] Could not start the stream:', err);
      const msg = requestErrorText(err, t, 'play.connect_failed');
      if (isCurrent()) {
        if (!isReconnect) errorMsg.value = msg;
        await cleanupLocalSession({ keepStage: isReconnect });
      }
      return { ok: false, error: msg };
    }
  }

  /**
   * Intentional in-stream renegotiation (e.g. changing 10-bit / 4:4:4 / HDR video profile).
   * Separate from fault ReconnectController so it does NOT flash the "Connection lost" overlay.
   */
  async function restartStream({ preserveToast = false } = {}) {
    if (connecting.value || reconnecting.value || phase.value === 'restarting') return { ok: false, error: 'Stream busy' };
    reconnectController.cancel();
    if (!isStreaming.value) {
      return startStream();
    }
    await cleanupLocalSession({
      beacon: false,
      notifyServer: true,
      keepStage: true,
      showDisconnectOverlay: false,
      preserveToast,
    });
    if (isUnmounted() || phase.value !== 'restarting') {
      return { ok: false, error: 'Restart cancelled' };
    }
    const res = await startStream({ isReconnect: true });
    if (!res.ok && isStreaming.value && !isUnmounted()) {
      handleUnexpectedDisconnect(res.error || 'Failed to restart stream');
    }
    return res;
  }

  async function reconnectStream() {
    if (reconnecting.value || phase.value === 'restarting') return;
    if (isStreaming.value) {
      reconnectController.triggerManualReconnect();
      return;
    }
    await startStream();
  }

  async function reconnectWithNewSettings() {
    closeDrawer();
    showHudToast(t('play.reconnect_applying_toast'), { durationMs: 3000 });
    await restartStream({ preserveToast: true });
  }

  async function cleanupLocalSession({
    beacon = false,
    notifyServer = true,
    keepStage = false,
    showDisconnectOverlay = keepStage,
    preserveToast = false,
  } = {}) {
    clearTimeout(scaleUpdateTimer);
    scaleUpdateTimer = null;
    scaleUpdating.value = false;
    clearFileOfferDownloadTimers();
    clearTimeout(abrPulseTimer);
    abrPulseTimer = null;
    abrPulse.value = false;
    if (!preserveToast) {
      clearHudToast();
    }
    displaysCtx.resetDisplayState({ preserveLiveOverride: keepStage });
    clipboardController.resetSessionState();
    dismissClipboardFileOffer();
    resetClipboardFileOffersMuted();
    releaseWakeLock();
    stopRenderer();
    if (inputHandler) {
      inputHandler.detach();
      inputHandler = null;
    }
    customButtonsEditing.value = false;
    customOverlayRef.value?.releaseAllVirtualInputs();
    cursorShapeCache.clear();
    localCursorCss.value = 'auto';
    localCursorShape.value = null;
    virtualCursorPos.visible = false;
    adaptiveResState.scaled = false;
    adaptiveResState.width = 0;
    adaptiveResState.height = 0;
    adaptiveResState.baseWidth = 0;
    adaptiveResState.baseHeight = 0;
    clearBackgroundFpsTimer();
    activeBackgroundFpsCap = 0;
    pendingBackgroundFpsCap = null;
    const active = activeSession.value;
    activeSession.value = null;
    phase.value = keepStage ? (showDisconnectOverlay ? 'recovering' : 'restarting') : 'stopping';
    const stopped = active?.disconnect({ beacon, notifyServer });
    if (!keepStage && document.fullscreenElement) {
      void document.exitFullscreen().catch(() => {});
    }
    if (!keepStage && navigator.keyboard?.unlock) {
      try {
        navigator.keyboard.unlock();
      } catch (_) {}
    }
    if (!keepStage) {
      if (activeDrawer.value !== 'files') {
        activeDrawer.value = null;
      }
      isFullscreen.value = false;
    }
    hudKeysOpen.value = false;
    hudEdgeHidden.value = false;
    viewportCtx.resetViewportState();
    resetStickyMods();
    hasActiveMic.value = false;
    micBlocked.value = false;
    micMuted.value = false;
    isPointerLocked.value = false;
    autoplayMuted.value = false;
    multiSessionResizeLocked.value = false;
    manualResizePending = false;
    negotiated.value = null;
    connectionState.value = keepStage ? 'connecting' : 'new';
    resetStats(stats, { keepIceRoute: false });
    streamQuality.value = qualityTracker.reset();
    // No session-owned UI writes after waiting on the remote stop request.
    await stopped;
    if (!keepStage && phase.value === 'stopping') phase.value = 'idle';
  }

  async function disconnectStream() {
    reconnectController.cancel();
    await cleanupLocalSession({ beacon: false, notifyServer: true });
    if (!isUnmounted() && phase.value === 'idle') loadConfig();
  }

  async function disconnectAllSessions() {
    if (disconnectingAll.value) return;
    disconnectingAll.value = true;
    errorMsg.value = '';
    try {
      if (isStreaming.value || activeSession.value) {
        reconnectController.cancel();
        await cleanupLocalSession({ beacon: false, notifyServer: false });
      }
      await disconnectAllHostSessions();
      await loadConfig();
      showHudToast(t('play.disconnect_all_done'));
    } catch (err) {
      errorMsg.value = requestErrorText(err, t, 'play.disconnect_all_failed');
    } finally {
      disconnectingAll.value = false;
    }
  }

  function toggleScaleMode() {
    form.scaleMode = form.scaleMode === 'native' ? 'fit' : 'native';
    showHudToast(t(form.scaleMode === 'native' ? 'play.scale_native' : 'play.scale_fit'));
  }

  function toggleRenderer() {
    form.rendererMode = form.rendererMode === 'webgl' ? 'native' : 'webgl';
    if (form.rendererMode === 'webgl') {
      nextTick(() => {
        if (shouldBypassWebGlForVideoProfile(negotiated.value)) {
          stopRenderer();
          showHudToast(t('play.renderer_native_required_profile'));
          return;
        }
        startRendererIfNeeded();
        showHudToast(
          webglActive.value
            ? t('play.renderer_switched_toast', { renderer: t('play.renderer_webgl_short') })
            : t('play.renderer_webgl_unavailable')
        );
      });
    } else {
      stopRenderer();
      showHudToast(t('play.renderer_switched_toast', { renderer: t('play.renderer_native') }));
    }
  }

  function toggleAudioMute() {
    const next = toggleSound(form, {
      autoplayMuted: autoplayMuted.value,
      volumeAdjustable: volumeAdjustable.value,
      lastAudibleVolume,
    });
    autoplayMuted.value = false;
    form.muteAudio = next.muteAudio;
    form.volume = next.volume;
    if (videoRef.value) videoRef.value.volume = next.volume / 100;
    applyAudioMute(next.muteAudio);
    if (!next.muteAudio) activeSession.value?.ensureVideoPlayback();
    showHudToast(t(form.muteAudio ? 'play.audio_muted_toast' : 'play.audio_unmuted_toast'));
  }

  let lastAudibleVolume = Number(form.volume) || DEFAULT_AUDIBLE_VOLUME;

  function onVolumeChange() {
    if (form.volume > 0) lastAudibleVolume = form.volume;
    if (videoRef.value) {
      videoRef.value.volume = Math.max(0, Math.min(1, Number(form.volume) / 100));
      if (form.volume > 0 && (form.muteAudio || autoplayMuted.value)) {
        autoplayMuted.value = false;
        form.muteAudio = false;
        applyAudioMute(false);
        activeSession.value?.ensureVideoPlayback();
      }
    }
  }

  function toggleMicMute() {
    if (!activeSession.value) return;
    micMuted.value = !micMuted.value;
    activeSession.value.setMicMuted(micMuted.value);
    showHudToast(t(micMuted.value ? 'play.mic_muted_toast' : 'play.mic_live_toast'));
  }

  function commitLiveBitrate(nextMbps) {
    const candidate =
      typeof nextMbps === 'number' && Number.isFinite(nextMbps) ? nextMbps : Number(liveBitrateMbps.value);
    const { minBitrateMbps, maxBitrateMbps } = resolveHostStreamLimits(serverConfig);
    const mbps = Math.max(minBitrateMbps, Math.min(maxBitrateMbps, Math.round(candidate || 20)));
    if (activeSession.value?.setBitrate(mbps * 1000)) {
      form.bitrateMbps = mbps;
    } else {
      liveBitrateMbps.value = confirmedBitrateMbps;
    }
  }

  function toggleLiveAbr(enabled) {
    activeSession.value?.setAbr(enabled);
  }

  function toggleLiveAdaptiveResolution(enabled) {
    activeSession.value?.setAdaptiveResolution(enabled);
  }

  function fitWindowNow() {
    if (!activeSession.value) return;
    if (displaysCtx.canResizeActiveDisplay && !displaysCtx.canResizeActiveDisplay.value) {
      showHudToast(t('play.resize_virtual_only_hint'));
      return;
    }
    viewportCtx.syncWindowMetrics();
    const target = viewportCtx.windowResolution.value;
    form.resolution = 'window';
    viewportCtx.clearResizeTimers();
    manualResizePending = true;
    if (activeSession.value.requestResize(target.width, target.height)) {
      showHudToast(t('play.resizing_to_toast', { res: `${target.width}×${target.height}` }));
    } else {
      manualResizePending = false;
    }
  }

  function applyLiveResolution(payload) {
    if (!activeSession.value || !payload) return false;
    if (displaysCtx.canResizeActiveDisplay && !displaysCtx.canResizeActiveDisplay.value) {
      showHudToast(t('play.resize_virtual_only_hint'));
      return false;
    }
    const safe = sanitizeStreamResolution(payload.width, payload.height);
    if (!safe) return false;
    form.customWidth = safe.width;
    form.customHeight = safe.height;
    const presetKey = `${safe.width}x${safe.height}`;
    form.resolution = RESOLUTION_PRESETS.some((p) => p.value === presetKey) ? presetKey : 'custom';
    if (form.dynamicResize) {
      form.dynamicResize = false;
    }
    viewportCtx.clearResizeTimers();
    manualResizePending = true;
    if (activeSession.value.requestResize(safe.width, safe.height)) {
      showHudToast(t('play.resizing_to_toast', { res: `${safe.width}×${safe.height}` }));
      return true;
    }
    manualResizePending = false;
    return false;
  }

  function selectLiveScale(nextScale) {
    if (!activeSession.value || scaleUpdating.value) return;
    const target = Number(nextScale);
    if (!Number.isFinite(target) || target < SCALE_MIN || target > SCALE_MAX) return;
    if (Math.abs(target - liveScale.value) < 0.005) return;
    pendingRequestedScale = target;
    scaleUpdating.value = true;
    clearTimeout(scaleUpdateTimer);
    scaleUpdateTimer = setTimeout(() => {
      pendingRequestedScale = null;
      scaleUpdating.value = false;
    }, 8000);
    if (activeSession.value.setScale(target)) {
      showHudToast(t('play.hidpi_switching_toast', { scale: formatScaleLabel(target) }));
    } else {
      pendingRequestedScale = null;
      clearTimeout(scaleUpdateTimer);
      scaleUpdateTimer = null;
      scaleUpdating.value = false;
    }
  }

  function onSharpnessChange() {
    if (webglRenderer) {
      webglRenderer.setSharpness(form.sharpness);
    }
  }

  function syncHostCursorMode(session = activeSession.value) {
    if (!session) return;
    const cmd = resolveHostCursorCommand({
      capabilitiesLocalCursor: serverConfig.capabilities.localCursor,
      effectiveCursorMode: effectiveCursorMode.value,
      syncShape: cursorShapeSyncEnabled.value,
      cursorScale: desiredCursorScale.value,
    });
    if (cmd.type === 'set_cursor_mode') {
      session.setCursorMode(cmd.mode, cmd.syncShape, cmd.cursorScale);
    } else {
      hostCursorEnabled.value = cmd.enabled;
      session.setHostCursor(cmd.enabled);
    }
  }

  function toggleHostCursor() {
    const next = !hostCursorEnabled.value;
    hostCursorEnabled.value = next;
    activeSession.value?.setHostCursor(next);
  }

  function selectCursorMode(mode) {
    const next = normalizeCursorMode(mode);
    form.cursorMode = next;
    form.hideLocalCursor = next === CURSOR_MODE_REMOTE;
    if (next === CURSOR_MODE_LOCAL && (form.mouseMode === 'gaming' || isPointerLocked.value)) {
      showHudToast(t('play.cursor_gaming_locked_hint'));
      return;
    }
    if (next === CURSOR_MODE_LOCAL && !localCursorSupported && form.touchMode !== 'trackpad') {
      showHudToast(t('play.cursor_local_touch_hint'));
      return;
    }
    showHudToast(
      next === CURSOR_MODE_LOCAL
        ? serverConfig.capabilities.localCursor
          ? t('play.cursor_local')
          : t('play.cursor_local_basic')
        : t('play.cursor_remote')
    );
  }

  async function toggleFullscreen() {
    const targetEl = playRootRef.value || stageRef.value;
    if (!targetEl) return;
    try {
      if (!document.fullscreenElement) {
        await targetEl.requestFullscreen();
        if (form.captureShortcuts !== 'never' && navigator.keyboard?.lock) {
          navigator.keyboard.lock().catch(() => {});
        }
      } else {
        await document.exitFullscreen();
        if (form.captureShortcuts !== 'always' && navigator.keyboard?.unlock) {
          navigator.keyboard.unlock();
        }
      }
    } catch (err) {
      showHudToast(t('play.fullscreen_unavailable'));
    }
  }

  async function togglePointerLock() {
    if (!stageRef.value) return;
    if (document.pointerLockElement === stageRef.value) {
      document.exitPointerLock();
      return;
    }
    try {
      const maybePromise = stageRef.value.requestPointerLock({ unadjustedMovement: true });
      if (maybePromise && typeof maybePromise.catch === 'function') {
        await maybePromise.catch(() => stageRef.value.requestPointerLock());
      }
    } catch (_) {
      try {
        stageRef.value.requestPointerLock();
      } catch (__) {
        showHudToast(t('play.pointer_lock_unavailable'));
      }
    }
  }

  function requestIdr() {
    if (activeSession.value?.requestIdr()) {
      showHudToast(t('play.keyframe_requested_toast'));
    }
  }

  function onFullscreenChange() {
    isFullscreen.value = Boolean(document.fullscreenElement);
    if (isFullscreen.value) {
      if (isStreaming.value && form.captureShortcuts !== 'never' && navigator.keyboard?.lock) {
        navigator.keyboard.lock().catch(() => {});
      }
    } else {
      releaseAllSessionInputs();
      if (navigator.keyboard?.unlock) {
        try {
          navigator.keyboard.unlock();
        } catch (_) {}
      }
    }
    viewportCtx?.onResize?.();
  }

  function onWindowFocus() {
    isWindowFocused.value = true;
    clipboardController.onFocusSync();
    if (isStreaming.value && form.muteOnFocusLoss) {
      applyAudioMute(form.muteAudio || autoplayMuted.value);
    }
    if (isStreaming.value && form.keepAwake && !wakeLockSentinel) {
      acquireWakeLock();
    }
    syncBackgroundFpsCap({ immediate: true });
  }

  function onWindowBlur() {
    isWindowFocused.value = false;
    clipboardController.cancelPendingPaste();
    if (isStreaming.value && form.muteOnFocusLoss) {
      applyAudioMute(true);
    }
    syncBackgroundFpsCap();
  }

  function onPageUnload() {
    releaseWakeLock();
    stopRenderer();
    if (activeSession.value) {
      customOverlayRef.value?.releaseAllVirtualInputs();
      inputHandler?.detach();
      inputHandler = null;
      activeSession.value.disconnect({ beacon: true, notifyServer: true });
      activeSession.value = null;
    }
  }

  function onPageHide(event) {
    if (event?.persisted) {
      // BFCache / mobile suspend: release held inputs and let foreground resume verify liveness
      // instead of tearing down an otherwise recoverable WebRTC session.
      if (isStreaming.value) {
        releaseAllSessionInputs();
        reconnectController.onVisibilityHidden();
        syncBackgroundFpsCap();
      }
      return;
    }
    const shouldResumeOnReturn = isStreaming.value && !isUnmounted();
    onPageUnload();
    if (shouldResumeOnReturn) {
      phase.value = 'recovering';
      connectionState.value = 'closed';
      reconnectController.markPendingForegroundReconnect();
    } else {
      phase.value = 'idle';
    }
  }

  function onPageShow() {
    if (typeof document === 'undefined' || document.visibilityState !== 'hidden') {
      reconnectController.onForegroundResume();
    }
  }

  function onVisibilityChange() {
    if (typeof document === 'undefined') return;
    if (document.visibilityState === 'hidden') {
      if (isStreaming.value) {
        releaseAllSessionInputs();
      }
      reconnectController.onVisibilityHidden();
      syncBackgroundFpsCap();
    } else {
      isWindowFocused.value = document.hasFocus();
      reconnectController.onForegroundResume();
      syncBackgroundFpsCap({ immediate: true });
    }
  }

  function onNetworkOnline() {
    reconnectController.onOnline();
  }

  function onNetworkOffline() {
    reconnectController.onOffline();
  }

  // Reactive sync watchers
  watch(
    [isStatsUiVisible, isStatsAbrActive, () => form.jitterMode],
    ([uiVisible, abrActive, jitterMode]) => {
      if (activeSession.value && !activeSession.value.closed) {
        activeSession.value.setStatsPollingMode({ uiVisible, abrActive, jitterMode });
      }
    },
    { immediate: true }
  );

  watch(viewportCtx.effectiveVideoFitMode, (mode) => {
    if (webglRenderer) {
      webglRenderer.setFitMode(mode);
    }
  });

  watch(
    () => [
      form.mouseMode,
      form.reverseScroll,
      form.swapCtrlMeta,
      form.swapMouseButtons,
      form.touchMode,
      form.trackpadSensitivity,
      form.swapGamepadButtons,
      viewportCtx.effectiveVideoFitMode.value,
      useVirtualTouchCursor.value,
    ],
    () => {
      if (inputHandler) {
        inputHandler.updateOptions({
          mouseMode: form.mouseMode,
          reverseScroll: form.reverseScroll,
          swapCtrlMeta: form.swapCtrlMeta,
          swapMouseButtons: form.swapMouseButtons,
          touchMode: form.touchMode,
          trackpadSensitivity: form.trackpadSensitivity,
          swapGamepadButtons: form.swapGamepadButtons,
          fitMode: viewportCtx.effectiveVideoFitMode.value,
          virtualTrackpadCursor: useVirtualTouchCursor.value,
        });
      }
    }
  );

  watch(
    () => form.idlePolicy,
    (policy) => {
      if (policy && activeSession.value) activeSession.value.setIdleFps(policy);
    },
    { deep: true }
  );

  watch(
    () => [form.backgroundFpsMode, form.backgroundFps],
    () => {
      syncBackgroundFpsCap({ immediate: true });
    }
  );

  watch(
    () => form.cursorMode,
    (mode) => {
      form.hideLocalCursor = normalizeCursorMode(mode) === CURSOR_MODE_REMOTE;
    }
  );

  watch([effectiveCursorMode, cursorShapeSyncEnabled, desiredCursorScale], ([nextMode, nextSync]) => {
    if (nextMode !== CURSOR_MODE_LOCAL || !nextSync) {
      cursorShapeCache.clear();
      localCursorCss.value = 'auto';
      localCursorShape.value = null;
    }
    if (isStreaming.value && activeSession.value) {
      syncHostCursorMode(activeSession.value);
    }
  });

  watch(
    () => [
      useVirtualTouchCursor.value,
      isStreaming.value,
      viewportCtx.viewport?.scale,
      viewportCtx.viewport?.panX,
      viewportCtx.viewport?.panY,
      viewportCtx.keyboardLiftY?.value,
      viewportCtx.windowSize?.width,
      viewportCtx.windowSize?.height,
      viewportCtx.effectiveVideoFitMode?.value,
      stats.videoWidth,
      stats.videoHeight,
    ],
    ([active, streaming]) => {
      if (!active || !streaming) {
        virtualCursorPos.visible = false;
        return;
      }
      nextTick(() => {
        syncVirtualCursorScreenPos();
        if (typeof requestAnimationFrame === 'function') {
          requestAnimationFrame(() => syncVirtualCursorScreenPos());
        }
      });
    }
  );

  function disposeSession() {
    reconnectController.destroy();
    clearTimeout(scaleUpdateTimer);
    clearTimeout(abrPulseTimer);
    clearTimeout(pictureTimer);
    clearBackgroundFpsTimer();
    activeBackgroundFpsCap = 0;
    onPageUnload();
  }

  return {
    getSession: () => activeSession.value,
    getInputHandler: () => inputHandler,
    activeSession,
    connecting,
    disconnectingAll,
    multiSessionResizeLocked,
    isStreaming,
    connectionState,
    connectionLost,
    reconnecting,
    reconnectState,
    adaptiveResState,
    liveBitrateMbps,
    liveScale,
    scaleUpdating,
    abrPulse,
    micMuted,
    micBlocked,
    autoplayMuted,
    hasActiveMic,
    hostCursorEnabled,
    localCursorSupported,
    effectiveCursorMode,
    stageCursorStyle,
    localCursorShape,
    virtualCursorPos,
    useVirtualTouchCursor,
    syncVirtualCursorScreenPos,
    isFullscreen,
    isPointerLocked,
    webglActive,
    negotiated,
    stats,
    shouldUseWebGlCanvas,
    currentStreamResolution,
    logicalPreview,
    liveLogicalPreview,
    isExactOneToOne,
    startStream,
    restartStream,
    reconnectStream,
    reconnectWithNewSettings,
    disconnectStream,
    disconnectAllSessions,
    toggleScaleMode,
    toggleRenderer,
    toggleAudioMute,
    onVolumeChange,
    toggleMicMute,
    commitLiveBitrate,
    toggleLiveAbr,
    toggleLiveAdaptiveResolution,
    fitWindowNow,
    applyLiveResolution,
    selectLiveScale,
    onSharpnessChange,
    toggleHostCursor,
    selectCursorMode,
    toggleFullscreen,
    togglePointerLock,
    requestIdr,
    releaseAllSessionInputs,
    onFullscreenChange,
    onWindowFocus,
    onWindowBlur,
    onPageUnload,
    onPageHide,
    onPageShow,
    onVisibilityChange,
    onNetworkOnline,
    onNetworkOffline,
    disposeSession,
  };
}
