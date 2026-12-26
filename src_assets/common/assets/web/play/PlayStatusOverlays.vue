<template>
  <!-- Reconnect Overlay on Unexpected Disconnect -->
  <div v-if="connectionLost" ref="reconnectRef" class="play-reconnect-backdrop">
    <div class="play-reconnect-card">
      <h5 class="play-reconnect-title">{{ $t('play.connection_lost') }}</h5>
      <p class="play-reconnect-desc">
        <template v-if="reconnecting || reconnectState.status === 'attempting'">
          {{ $t('play.auto_reconnecting', { attempt: Math.max(1, reconnectState.attempt), max: reconnectState.maxAttempts }) }}
        </template>
        <template v-else-if="reconnectState.status === 'scheduled'">
          {{
            $t('play.auto_reconnect_countdown', {
              seconds: Math.max(1, reconnectState.countdownSec),
              attempt: Math.min(reconnectState.attempt + 1, reconnectState.maxAttempts),
              max: reconnectState.maxAttempts,
            })
          }}
        </template>
        <template v-else-if="reconnectState.status === 'waiting_online'">
          {{ $t('play.auto_reconnect_waiting_online') }}
        </template>
        <template v-else-if="reconnectState.status === 'waiting_foreground'">
          {{ $t('play.auto_reconnect_waiting_foreground') }}
        </template>
        <template v-else-if="reconnectState.status === 'exhausted'">
          {{ $t('play.auto_reconnect_exhausted') }}
        </template>
        <template v-else>
          {{ $t('play.connection_lost_desc') }}
        </template>
      </p>
      <p v-if="failureDetail" class="play-reconnect-warn">{{ failureDetail }}</p>
      <div class="play-reconnect-actions">
        <button type="button" class="play-ui-btn play-ui-btn-primary" :disabled="reconnecting" @click="emit('reconnect')">
          <RotateCcw :size="14" :class="{ 'play-ui-spin': reconnecting }" />
          <span>{{ reconnecting ? $t('play.reconnecting_now') : $t('play.reconnect') }}</span>
        </button>
        <button type="button" class="play-ui-btn" @click="emit('disconnect')">
          {{ $t('play.back_to_setup') }}
        </button>
      </div>
    </div>
  </div>

  <!-- Nothing to show yet: say what is happening instead of leaving the stage black -->
  <div v-else-if="awaitingPicture" class="play-picture-wait">
    <div ref="pictureRef" class="play-picture-card" :class="{ overdue: pictureOverdue }">
      <div role="status">
        <p class="play-picture-title">
          <LoaderCircle :size="18" class="play-ui-spin" aria-hidden="true" />
          <span>{{ pictureTitle }}</span>
        </p>
        <ul v-if="pictureOverdue" class="play-picture-causes">
          <li>{{ $t('play.picture_cause_permission') }}</li>
          <li>{{ $t('play.picture_cause_sleep') }}</li>
        </ul>
      </div>
      <div v-if="pictureOverdue" class="play-picture-actions">
        <button type="button" class="play-ui-btn play-ui-btn-primary" @click="emit('wake-display')">
          <Sun :size="14" /><span>{{ $t('play.action_wake_display') }}</span>
        </button>
        <button type="button" class="play-ui-btn" @click="emit('request-idr')">
          <RefreshCw :size="14" /><span>{{ $t('play.hud_act_refresh') }}</span>
        </button>
        <button type="button" class="play-ui-btn" @click="emit('disconnect')">{{ $t('play.disconnect') }}</button>
      </div>
    </div>
  </div>

  <!-- Drag & Drop Upload Overlay on Streaming Stage -->
  <div v-if="stageDragActive" class="play-drop-overlay" aria-hidden="true">
    <div class="play-drop-card">
      <FolderUp :size="30" />
      <div class="play-drop-title">{{ $t('play.ft_stage_drop_title') }}</div>
      <div v-if="fileDefaultDirLabel" class="play-drop-sub">{{ $t('play.ft_stage_drop_sub', { dir: fileDefaultDirLabel }) }}</div>
    </div>
  </div>

  <!-- Host Clipboard File Offer Floating Card (auto-dismisses after countdown) -->
  <div
    v-if="clipboardFileOffer"
    ref="fileOfferRef"
    class="play-file-offer-card"
    role="region"
    :aria-label="$t('play.cb_file_offer_title')"
    @pointerdown.stop
    @mousedown.stop
  >
    <div class="play-file-offer-head">
      <div class="play-file-offer-title-wrap">
        <FileDown :size="16" class="play-file-offer-icon" />
        <span class="play-file-offer-title">{{ $t('play.cb_file_offer_title') }}</span>
      </div>
      <span class="play-file-offer-timer">{{ $t('play.cb_file_offer_countdown', { seconds: Math.max(1, clipboardFileOfferCountdown) }) }}</span>
    </div>
    <div class="play-file-offer-meta" :title="offerSummaryTitle">
      <span class="play-file-offer-name">{{ offerPrimaryLabel }}</span>
      <span class="play-file-offer-size">{{ formatFileSize(clipboardFileOffer.totalSize) }}</span>
    </div>
    <div class="play-file-offer-actions">
      <button
        type="button"
        class="play-ui-btn play-ui-btn-primary play-file-offer-btn"
        @click="emit('download-file-offer')"
      >
        <Download :size="14" />
        <span>{{ $t('play.cb_file_offer_download') }}</span>
      </button>
      <button
        type="button"
        class="play-ui-btn play-file-offer-btn"
        @click="emit('dismiss-file-offer')"
      >
        {{ $t('play.cb_file_offer_dismiss') }}
      </button>
      <button
        type="button"
        class="play-file-offer-mute"
        :title="$t('play.cb_file_offer_mute_hint')"
        @click="emit('mute-file-offers')"
      >
        {{ $t('play.cb_file_offer_mute') }}
      </button>
    </div>
  </div>
</template>

<script setup>
import { computed, ref } from 'vue';
import { useI18n } from 'vue-i18n';
import { Download, FileDown, FolderUp, LoaderCircle, RefreshCw, RotateCcw, Sun } from 'lucide-vue-next';
import { formatFileSize } from './file_transfer.js';

const { t } = useI18n();

const props = defineProps({
  connectionLost: { type: Boolean, default: false },
  connectionState: { type: String, default: 'new' },
  awaitingPicture: { type: Boolean, default: false },
  pictureOverdue: { type: Boolean, default: false },
  reconnecting: { type: Boolean, default: false },
  reconnectState: { type: Object, required: true },
  stageDragActive: { type: Boolean, default: false },
  fileDefaultDirLabel: { type: String, default: '' },
  clipboardFileOffer: { type: Object, default: null },
  clipboardFileOfferCountdown: { type: Number, default: 10 },
});

/** The technical reason only helps once retrying on its own has stopped. */
const failureDetail = computed(() =>
  !props.reconnecting && ['idle', 'exhausted'].includes(props.reconnectState.status) ? props.reconnectState.lastError : ''
);

const pictureTitle = computed(() => {
  if (props.pictureOverdue) return t('play.picture_overdue');
  return t(props.connectionState === 'connected' ? 'play.picture_waiting' : 'play.picture_connecting');
});

const emit = defineEmits([
  'reconnect',
  'disconnect',
  'wake-display',
  'request-idr',
  'download-file-offer',
  'dismiss-file-offer',
  'mute-file-offers',
]);

const reconnectRef = ref(null);
const pictureRef = ref(null);
const fileOfferRef = ref(null);

const offerPrimaryLabel = computed(() => {
  const files = props.clipboardFileOffer?.downloadableFiles || [];
  if (files.length === 0) return '';
  if (files.length === 1) return files[0].name;
  return t('play.cb_file_offer_count', { count: files.length, first: files[0].name });
});

const offerSummaryTitle = computed(() => {
  const files = props.clipboardFileOffer?.downloadableFiles || [];
  return files.slice(0, 5).map((f) => f.path).join('\n');
});

function containsNode(node) {
  if (!(node instanceof Node)) return false;
  return Boolean(
    (reconnectRef.value && reconnectRef.value.contains(node)) ||
      (pictureRef.value && pictureRef.value.contains(node)) ||
      (fileOfferRef.value && fileOfferRef.value.contains(node))
  );
}

defineExpose({
  containsNode,
});
</script>

<style scoped>
.play-reconnect-backdrop {
  position: fixed;
  inset: 0;
  z-index: var(--play-z-reconnect);
  pointer-events: auto;
  background: var(--play-surface-backdrop);
  display: flex;
  align-items: center;
  justify-content: center;
  cursor: default !important;
}

.play-reconnect-card {
  width: min(360px, calc(100vw - 32px));
  padding: 20px;
  border-radius: var(--play-radius-panel);
  background: var(--play-surface-modal);
  border: 1px solid var(--play-border-strong);
  color: var(--play-text);
  text-align: center;
  box-shadow: var(--play-shadow-drawer);
}

.play-reconnect-title {
  margin: 0 0 8px;
  font-size: var(--play-font-display);
  font-weight: 600;
}

.play-reconnect-desc {
  margin: 0 0 var(--play-space-3);
  font-size: var(--play-font-body);
  color: var(--play-text-secondary);
}

.play-reconnect-warn {
  margin: 0 0 var(--play-space-5);
  font-size: var(--play-font-note);
  color: var(--play-text-muted);
  overflow-wrap: anywhere;
}

.play-reconnect-actions {
  display: flex;
  justify-content: center;
  gap: var(--play-space-3);
  margin-top: var(--play-space-4);
}

.play-picture-wait {
  position: fixed;
  inset: 0;
  z-index: var(--play-z-drop);
  display: flex;
  align-items: center;
  justify-content: center;
  padding: var(--play-space-5);
  pointer-events: none;
  /* A quick reconnect should not flash this. */
  animation: play-picture-in 0.2s 0.25s both;
}

@keyframes play-picture-in {
  from { opacity: 0; }
}

.play-picture-card {
  max-width: 420px;
  color: var(--play-text-secondary);
  font-size: var(--play-font-body);
  cursor: default !important;
}

.play-picture-card.overdue {
  padding: 20px;
  border-radius: var(--play-radius-panel);
  background: var(--play-surface-modal);
  border: 1px solid var(--play-border-strong);
  box-shadow: var(--play-shadow-drawer);
  pointer-events: auto;
}

.play-picture-title {
  display: flex;
  align-items: center;
  justify-content: center;
  gap: var(--play-space-3);
  margin: 0;
  color: var(--play-text);
}

.play-picture-causes {
  margin: var(--play-space-4) 0 0;
  padding-left: 18px;
}

.play-picture-causes li + li {
  margin-top: var(--play-space-2);
}

.play-picture-actions {
  display: flex;
  flex-wrap: wrap;
  justify-content: center;
  gap: var(--play-space-3);
  margin-top: var(--play-space-5);
}

.play-drop-overlay {
  position: fixed;
  inset: 0;
  z-index: var(--play-z-drop);
  display: flex;
  align-items: center;
  justify-content: center;
  background: var(--play-surface-backdrop);
  pointer-events: none;
}

.play-drop-card {
  display: flex;
  flex-direction: column;
  align-items: center;
  gap: 8px;
  padding: 28px 40px;
  border-radius: var(--play-radius-panel);
  border: 2px dashed var(--play-border-accent-strong);
  background: var(--play-surface-drawer);
  color: var(--play-text);
  box-shadow: var(--play-shadow-drawer);
}

.play-drop-title {
  font-size: var(--play-font-display);
  font-weight: 600;
}

.play-drop-sub {
  font-size: var(--play-font-note);
  color: var(--play-accent-text);
}

.play-file-offer-card {
  position: fixed;
  right: 16px;
  bottom: 16px;
  z-index: var(--play-z-drop);
  width: min(320px, calc(100vw - 32px));
  padding: var(--play-space-5) 14px;
  border-radius: var(--play-radius-panel);
  background: var(--play-surface-drawer);
  backdrop-filter: var(--play-blur-drawer);
  -webkit-backdrop-filter: var(--play-blur-drawer);
  border: 1px solid var(--play-border-strong);
  color: var(--play-text);
  box-shadow: var(--play-shadow-drawer);
  cursor: default !important;
  pointer-events: auto;
}

.play-file-offer-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: var(--play-space-3);
  margin-bottom: var(--play-space-2);
}

.play-file-offer-title-wrap {
  display: flex;
  align-items: center;
  gap: var(--play-space-2);
  font-size: var(--play-font-body);
  font-weight: 600;
}

.play-file-offer-icon {
  color: var(--play-accent-text);
  flex-shrink: 0;
}

.play-file-offer-timer {
  font-size: var(--play-font-note);
  font-variant-numeric: tabular-nums;
  color: var(--play-text-muted);
}

.play-file-offer-meta {
  display: flex;
  align-items: baseline;
  justify-content: space-between;
  gap: var(--play-space-3);
  margin-bottom: var(--play-space-4);
  font-size: var(--play-font-body);
}

.play-file-offer-name {
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
  color: var(--play-text);
}

.play-file-offer-size {
  flex-shrink: 0;
  color: var(--play-text-muted);
  font-variant-numeric: tabular-nums;
}

.play-file-offer-actions {
  display: flex;
  align-items: center;
  gap: var(--play-space-3);
}

.play-file-offer-btn {
  padding: 0 var(--play-space-4);
}

.play-file-offer-mute {
  margin-left: auto;
  border: none;
  background: transparent;
  padding: 2px var(--play-space-1);
  font-size: var(--play-font-note);
  color: var(--play-text-muted);
  cursor: pointer;
}

.play-file-offer-mute:hover {
  color: var(--play-text);
  text-decoration: underline;
}
</style>
