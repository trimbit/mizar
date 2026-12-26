import { computed, ref } from 'vue';
import { normalizeHostDisplays } from './webrtc_session.js';

const DISPLAY_OP_TIMEOUT_MS = 8000;

/**
 * Manages live host display topology and active display tracking.
 * Relies on server-pushed `{ type: 'displays' }` control messages plus explicit
 * `list_displays` requests on channel open / drawer open (zero blind polling timers).
 */
export function useHostDisplays({ serverConfig, isStreaming, getSession, showHudToast, isUnmounted, t }) {
  const activeDisplayIndex = ref(-1);
  const activeDisplayId = ref('');
  const hasVirtualDisplay = ref(false);
  const virtualDisplayId = ref('');
  const hostReportsVirtualMeta = ref(false);
  const liveDisplayOverride = ref('');
  const displaysRefreshing = ref(false);
  const displayBusy = ref(false);
  let displayOpTimer = null;

  const tr = (key, fallback, params) => {
    if (typeof t === 'function') {
      const translated = t(key, params);
      if (translated && translated !== key) return translated;
    }
    return fallback;
  };

  function clearDisplayOpTimer() {
    if (displayOpTimer) {
      clearTimeout(displayOpTimer);
      displayOpTimer = null;
    }
  }

  function startDisplayOpBusy() {
    displayBusy.value = true;
    clearDisplayOpTimer();
    displayOpTimer = setTimeout(() => {
      displayOpTimer = null;
      if (!isUnmounted?.()) displayBusy.value = false;
    }, DISPLAY_OP_TIMEOUT_MS);
  }

  function finishDisplayOpBusy() {
    clearDisplayOpTimer();
    displayBusy.value = false;
  }

  const activeDisplay = computed(() => {
    const list = serverConfig.displays || [];
    if (activeDisplayId.value) {
      const byId = list.find((d) => d.id === activeDisplayId.value || d.name === activeDisplayId.value);
      if (byId) return byId;
    }
    if (activeDisplayIndex.value >= 0) {
      return list.find((d) => d.index === activeDisplayIndex.value) || null;
    }
    return null;
  });

  const activeDisplayIsVirtual = computed(() => Boolean(activeDisplay.value?.isVirtual));

  // Only restrict resize when the host has reported an explicit non-virtual active display.
  // Before the active display is resolved (or when virtual metadata is omitted), keep resize enabled
  // and let the host validate authoritatively.
  const canResizeActiveDisplay = computed(() => {
    if (!isStreaming.value) return true;
    if (!hostReportsVirtualMeta.value) return true;
    if (!activeDisplay.value) return true;
    return Boolean(activeDisplay.value.isVirtual);
  });

  function applyHostDisplaysSnapshot(rawDisplays, activeIndexRaw = -1, meta = {}) {
    const activeIdRaw = typeof meta.activeDisplayId === 'string' ? meta.activeDisplayId.trim() : '';
    const snap = normalizeHostDisplays(rawDisplays, activeIndexRaw, activeIdRaw);
    serverConfig.displays = snap.displays;
    if (typeof meta.hasVirtualDisplay === 'boolean') {
      hostReportsVirtualMeta.value = true;
      hasVirtualDisplay.value = meta.hasVirtualDisplay;
    } else {
      const anyVirtual = snap.displays.some((d) => d.isVirtual);
      if (anyVirtual) hostReportsVirtualMeta.value = true;
      hasVirtualDisplay.value = anyVirtual;
    }
    if (typeof meta.virtualDisplayId === 'string') {
      virtualDisplayId.value = meta.virtualDisplayId.trim();
    } else {
      const vd = snap.displays.find((d) => d.isVirtual);
      virtualDisplayId.value = vd?.id || vd?.name || '';
    }
    if (activeIdRaw) {
      activeDisplayId.value = activeIdRaw;
    } else if (snap.activeIndex >= 0) {
      const activeDisp = snap.displays.find((d) => d.index === snap.activeIndex);
      activeDisplayId.value = activeDisp?.id || activeDisp?.name || '';
    } else if (!isStreaming.value) {
      activeDisplayId.value = '';
    }
    if (snap.activeIndex >= 0) {
      activeDisplayIndex.value = snap.activeIndex;
    } else if (
      activeDisplayIndex.value >= 0 &&
      snap.displays.length > 0 &&
      !snap.displays.some((d) => d.index === activeDisplayIndex.value)
    ) {
      activeDisplayIndex.value = -1;
    }
  }

  function refreshHostDisplays() {
    if (isUnmounted?.()) return;
    const session = getSession?.();
    if (isStreaming.value && session?.requestDisplays?.()) {
      displaysRefreshing.value = true;
      return;
    }
    displaysRefreshing.value = false;
  }

  function handleDisplaysChanged(msg) {
    displaysRefreshing.value = false;
    finishDisplayOpBusy();
    applyHostDisplaysSnapshot(msg?.displays, msg?.activeIndex, {
      activeDisplayId: msg?.activeDisplayId,
      hasVirtualDisplay: msg?.hasVirtualDisplay,
      virtualDisplayId: msg?.virtualDisplayId,
    });
  }

  function handleDisplaySwitched(msg) {
    finishDisplayOpBusy();
    if (msg?.ok === false) {
      if (typeof msg?.displayId === 'string' && msg.displayId) {
        activeDisplayId.value = msg.displayId;
      }
      if (msg.reason === 'virtual_display_create_failed') {
        showHudToast?.(tr('play.virtual_display_create_failed', 'Failed to create virtual display'));
      } else if (msg.reason === 'multiple_sessions') {
        showHudToast?.(tr('play.display_switch_multiple_sessions', 'Cannot switch display while multiple sessions are active'));
      } else if (msg.reason !== 'busy') {
        showHudToast?.(tr('play.display_switch_failed', 'Failed to switch display'));
      }
      return;
    }
    if (typeof msg?.displayId === 'string' && msg.displayId) {
      activeDisplayId.value = msg.displayId;
    }
    if (typeof msg?.index === 'number' && msg.index >= 0) {
      activeDisplayIndex.value = msg.index;
    }
    if (msg?.isVirtual) {
      liveDisplayOverride.value = 'virtual';
      showHudToast?.(tr('play.switched_to_virtual_display', 'Virtual Display'));
      return;
    }
    if (typeof msg?.displayId === 'string' && msg.displayId) {
      liveDisplayOverride.value = msg.displayId;
    }
    const matched =
      (msg?.displayId && serverConfig.displays.find((d) => d.id === msg.displayId || d.name === msg.displayId)) ||
      (typeof msg?.index === 'number' && serverConfig.displays.find((d) => d.index === msg.index));
    if (matched) {
      const label = matched.label || matched.name || `#${matched.index + 1}`;
      showHudToast?.(label);
    } else if (typeof msg?.index === 'number' && msg.index >= 0) {
      showHudToast?.(tr('play.display_index_label', `Display #${msg.index + 1}`, { index: msg.index + 1 }));
    }
  }

  function handleVirtualDisplayDestroyed(msg) {
    finishDisplayOpBusy();
    if (msg?.ok === false) {
      if (msg.reason === 'multiple_sessions') {
        showHudToast?.(tr('play.virtual_display_destroy_multiple_sessions', 'Cannot destroy virtual display while multiple sessions are active'));
      } else {
        showHudToast?.(tr('play.virtual_display_destroy_failed', 'Failed to destroy virtual display'));
      }
      return;
    }
    hasVirtualDisplay.value = false;
    virtualDisplayId.value = '';
    if (liveDisplayOverride.value === 'virtual') {
      liveDisplayOverride.value = 'primary';
    }
    if (msg?.existed !== false) {
      showHudToast?.(tr('play.virtual_display_destroyed', 'Virtual display destroyed'));
    }
  }

  function switchHostDisplay(target) {
    const session = getSession?.();
    if (!session) return;
    let sent = false;
    let label = '';
    if (target === 'virtual' || target?.target === 'virtual') {
      sent = Boolean(session.switchDisplayTarget?.({ target: 'virtual' }));
      label = tr('play.virtual_display_label', 'Virtual Display');
    } else if (typeof target === 'object' && target !== null && (target.id || target.displayId || target.name)) {
      const displayId = String(target.displayId || target.id || target.name);
      const index = Number.isInteger(target.index) && target.index >= 0 ? target.index : -1;
      sent = Boolean(session.switchDisplayTarget?.({ displayId, index }));
      label = target.label || target.name || displayId;
    } else if (typeof target === 'number' && Number.isInteger(target) && target >= 0) {
      sent = Boolean(session.switchDisplay?.(target));
      const matched = serverConfig.displays.find((d) => d.index === target);
      label = matched?.label || matched?.name || tr('play.display_index_label', `Display #${target + 1}`, { index: target + 1 });
    }
    if (sent) {
      startDisplayOpBusy();
      showHudToast?.(tr('play.switching_display', `Switching to ${label}...`, { name: label }));
    }
  }

  function destroyVirtualDisplay() {
    const session = getSession?.();
    if (!session?.destroyVirtualDisplay?.()) return;
    startDisplayOpBusy();
    showHudToast?.(tr('play.destroying_virtual_display', 'Destroying virtual display...'));
  }

  function resetDisplayState({ preserveLiveOverride = false } = {}) {
    displaysRefreshing.value = false;
    finishDisplayOpBusy();
    activeDisplayIndex.value = -1;
    activeDisplayId.value = '';
    if (!preserveLiveOverride) {
      liveDisplayOverride.value = '';
    }
  }

  return {
    activeDisplayIndex,
    activeDisplayId,
    hasVirtualDisplay,
    virtualDisplayId,
    activeDisplayIsVirtual,
    canResizeActiveDisplay,
    liveDisplayOverride,
    displaysRefreshing,
    displayBusy,
    applyHostDisplaysSnapshot,
    refreshHostDisplays,
    handleDisplaysChanged,
    handleDisplaySwitched,
    handleVirtualDisplayDestroyed,
    switchHostDisplay,
    destroyVirtualDisplay,
    resetDisplayState,
  };
}
