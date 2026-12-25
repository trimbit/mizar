<template>
  <div class="play-sound">
    <div class="play-sound-row">
      <button
        type="button"
        class="play-sound-toggle"
        :class="{ off: silent }"
        :aria-pressed="silent"
        :aria-label="toggleLabel"
        :title="toggleLabel"
        @click="emit('toggle')"
      >
        <component :is="icon" :size="17" />
      </button>

      <template v-if="kind === 'speaker'">
        <PlayRange
          v-if="volumeAdjustable"
          class="play-sound-range"
          :class="{ dimmed: silent }"
          min="0"
          max="100"
          step="2"
          :aria-label="$t('play.volume')"
          :model-value="form.volume"
          @input="onVolumeInput"
        />
        <span v-else class="play-sound-text">{{ $t('play.volume_device_hint') }}</span>
        <span v-if="silent || volumeAdjustable" class="play-sound-value">
          {{ silent ? $t('play.sound_muted') : `${form.volume}%` }}
        </span>
      </template>

      <template v-else>
        <span class="play-sound-text">{{ $t('play.audio_mic_section') }}</span>
        <span class="play-sound-value">{{ silent ? $t('play.sound_muted') : $t('play.mic_on') }}</span>
      </template>
    </div>
    <p v-if="blocked" class="play-sound-note">{{ $t('play.sound_blocked_hint') }}</p>
  </div>
</template>

<script setup>
import { computed, onMounted } from 'vue';
import { useI18n } from 'vue-i18n';
import { Mic, MicOff, Volume1, Volume2, VolumeX } from 'lucide-vue-next';
import PlayRange from './PlayRange.vue';
import { getSoundState, probeVolumeSupport, volumeAdjustable } from './sound_state.js';

/** The one mute control for a speaker or microphone, shared by the toolbar popover and the settings panel. */
const props = defineProps({
  kind: { type: String, default: 'speaker' },
  form: { type: Object, default: () => ({}) },
  autoplayMuted: { type: Boolean, default: false },
  micMuted: { type: Boolean, default: false },
});

const emit = defineEmits(['toggle', 'volume-change']);
const { t } = useI18n();

onMounted(() => probeVolumeSupport());

const sound = computed(() =>
  getSoundState(props.form, { autoplayMuted: props.autoplayMuted, volumeAdjustable: volumeAdjustable.value })
);
const isSpeaker = computed(() => props.kind === 'speaker');
const silent = computed(() => (isSpeaker.value ? sound.value.silent : props.micMuted));
const blocked = computed(() => isSpeaker.value && sound.value.blocked);

const icon = computed(() => {
  if (!isSpeaker.value) return silent.value ? MicOff : Mic;
  if (silent.value) return VolumeX;
  return volumeAdjustable.value && props.form.volume < 50 ? Volume1 : Volume2;
});

const toggleLabel = computed(() => {
  if (isSpeaker.value) return t(silent.value ? 'play.unmute_audio' : 'play.mute_audio');
  return t(silent.value ? 'play.unmute_mic' : 'play.mute_mic');
});

function onVolumeInput(event) {
  props.form.volume = Number(event.target.value);
  emit('volume-change');
}
</script>

<style scoped>
.play-sound-row {
  display: flex;
  align-items: center;
  gap: var(--play-space-4);
  min-height: 32px;
}

.play-sound-toggle {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  flex-shrink: 0;
  width: 32px;
  height: 32px;
  border: none;
  border-radius: var(--play-radius-control);
  background: var(--play-surface-control);
  color: var(--play-text);
  cursor: pointer;
  transition: background-color 140ms ease, color 140ms ease;
}

.play-sound-toggle.off {
  background: var(--play-danger-soft);
  color: var(--play-danger-text);
}

@media (hover: hover) {
  .play-sound-toggle:not(.off):hover {
    background: var(--play-surface-control-hover);
  }
}

@media (pointer: coarse) {
  .play-sound-toggle {
    width: 44px;
    height: 44px;
  }
}

.play-sound-range {
  flex: 1;
}

.play-sound-range.dimmed {
  --range-accent: var(--play-text-muted);
}

.play-sound-text {
  flex: 1;
  min-width: 0;
  color: var(--play-text);
  font-size: var(--play-font-base);
}

.play-sound-value {
  flex-shrink: 0;
  min-width: 44px;
  color: var(--play-text-secondary);
  font-size: var(--play-font-md);
  font-variant-numeric: tabular-nums;
  text-align: right;
}

.play-sound-note {
  margin: var(--play-space-2) 0 0;
  color: var(--play-warn-strong);
  font-size: var(--play-font-sm);
  line-height: 1.45;
}
</style>
