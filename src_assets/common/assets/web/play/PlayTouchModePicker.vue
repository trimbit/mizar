<template>
  <div class="play-touch-picker" :class="`play-touch-picker-${variant}`">
    <template v-if="variant === 'popover'">
      <div class="play-touch-head">
        <span class="play-touch-title">{{ $t('play.touch_mode') }}</span>
      </div>
      <div class="play-touch-options">
        <button
          v-for="opt in TOUCH_OPTIONS"
          :key="opt.id"
          type="button"
          class="play-touch-option"
          :class="{ active: mode === opt.id }"
          @click="emit('select', opt.id)"
        >
          <component :is="opt.icon" :size="15" />
          <span class="play-touch-option-text">{{ $t(opt.i18nKey) }}</span>
          <Check v-if="mode === opt.id" :size="13" class="play-touch-check" />
        </button>
      </div>
      <div v-if="showSensitivity && mode === 'trackpad'" class="play-touch-sub">
        <div class="play-touch-head">
          <span class="play-touch-subtitle">{{ $t('play.trackpad_sensitivity') }}</span>
          <span class="play-ui-value-pill">{{ formattedSensitivity }}×</span>
        </div>
        <input
          type="range"
          class="play-ui-range play-touch-range"
          min="0.6"
          max="3.0"
          step="0.1"
          :value="sensitivity"
          @input="onSensitivityInput"
        />
      </div>
    </template>

    <template v-else>
      <div class="play-ui-segmented play-ui-segmented-3">
        <button
          v-for="opt in TOUCH_OPTIONS"
          :key="opt.id"
          type="button"
          class="play-ui-segmented-btn"
          :class="{ active: mode === opt.id }"
          :title="$t(opt.i18nKey)"
          @click="emit('select', opt.id)"
        >
          <span class="play-touch-seg-label">{{ $t(opt.shortI18nKey) }}</span>
        </button>
      </div>
      <div v-if="showSensitivity && mode === 'trackpad'" class="play-touch-row">
        <span class="play-ui-setting-label">
          {{ $t('play.trackpad_sensitivity') }}
          <strong class="play-ui-value-pill">{{ formattedSensitivity }}×</strong>
        </span>
        <input
          type="range"
          class="play-ui-range play-touch-range-half"
          min="0.6"
          max="3.0"
          step="0.1"
          :value="sensitivity"
          @input="onSensitivityInput"
        />
      </div>
    </template>
  </div>
</template>

<script setup>
import { computed } from 'vue';
import { Check, Hand, Mouse, Smartphone } from 'lucide-vue-next';

const TOUCH_OPTIONS = [
  { id: 'native', i18nKey: 'play.touch_native', shortI18nKey: 'play.touch_native_short', icon: Smartphone },
  { id: 'trackpad', i18nKey: 'play.touch_trackpad', shortI18nKey: 'play.touch_trackpad_short', icon: Mouse },
  { id: 'direct', i18nKey: 'play.touch_direct', shortI18nKey: 'play.touch_direct_short', icon: Hand },
];

const props = defineProps({
  mode: { type: String, default: 'native' },
  sensitivity: { type: Number, default: 1.5 },
  variant: {
    type: String,
    default: 'drawer',
    validator: (v) => ['popover', 'drawer'].includes(String(v)),
  },
  showSensitivity: { type: Boolean, default: true },
});

const emit = defineEmits(['select', 'update:sensitivity']);

const formattedSensitivity = computed(() => Number(props.sensitivity || 1.5).toFixed(1));

function onSensitivityInput(event) {
  const input = /** @type {HTMLInputElement | null} */ (event?.target);
  if (input) emit('update:sensitivity', Number(input.value));
}
</script>

<style scoped>
.play-touch-picker {
  display: flex;
  flex-direction: column;
  gap: var(--play-space-2);
}

.play-touch-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: var(--play-space-3);
}

.play-touch-title {
  font-size: var(--play-font-md);
  font-weight: 600;
  color: var(--play-text);
}

.play-touch-subtitle {
  font-size: var(--play-font-sm);
  color: var(--play-text-muted);
}

.play-touch-options {
  display: flex;
  flex-direction: column;
  gap: var(--play-space-1);
}

.play-touch-range-half {
  width: 46%;
}

.play-touch-option {
  display: flex;
  align-items: center;
  gap: var(--play-space-3);
  width: 100%;
  padding: var(--play-space-2) var(--play-space-3);
  border-radius: var(--play-radius-control);
  border: 1px solid transparent;
  background: var(--play-surface-subtle);
  color: var(--play-text);
  font-size: var(--play-font-md);
  text-align: left;
  cursor: pointer;
  transition: background-color 140ms ease, border-color 140ms ease;
}

@media (hover: hover) {
  .play-touch-option:hover:not(.active) {
    background: var(--play-surface-control-hover);
  }
}

.play-touch-option.active {
  background: var(--play-accent-soft);
  border-color: var(--play-accent-border);
  color: var(--play-accent-text);
}

.play-touch-option-text,
.play-touch-seg-label {
  min-width: 0;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.play-touch-option-text {
  flex: 1;
}

.play-touch-check {
  flex-shrink: 0;
}

.play-touch-sub {
  display: flex;
  flex-direction: column;
  gap: var(--play-space-1);
  padding-top: var(--play-space-2);
  border-top: 1px solid var(--play-border-subtle);
}

.play-touch-range {
  margin: 0;
  height: 18px;
}

.play-touch-row {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: var(--play-space-3);
  margin-top: var(--play-space-1);
}
</style>
