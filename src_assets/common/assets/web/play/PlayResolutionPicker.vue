<template>
  <div class="play-res-picker" :class="`play-res-picker-${variant}`">
    <div v-if="showHeader" class="play-res-head">
      <span class="play-ui-setting-label play-res-title">{{ $t('play.resolution') }}</span>
      <span v-if="disabled && disabledHint" class="play-res-hint">{{ disabledHint }}</span>
      <strong v-else-if="currentResolutionLabel" class="play-ui-value-pill">{{ currentResolutionLabel }}</strong>
    </div>

    <div class="play-res-presets">
      <button
        v-for="preset in presets"
        :key="preset.label"
        type="button"
        class="play-ui-chip play-ui-chip-compact"
        :class="{
          active:
            currentResolution?.width === preset.width &&
            currentResolution?.height === preset.height,
        }"
        :disabled="disabled"
        :title="disabled && disabledHint ? disabledHint : ''"
        @click="applyPreset(preset.width, preset.height)"
      >
        {{ preset.label }}
      </button>
    </div>

    <form class="play-res-form" @submit.prevent="submitCustom">
      <input
        type="number"
        inputmode="numeric"
        class="play-ui-input play-res-input"
        :min="RESOLUTION_MIN_WIDTH"
        :max="RESOLUTION_MAX_WIDTH"
        step="2"
        :disabled="disabled"
        :aria-label="$t('play.custom_width')"
        :placeholder="$t('play.custom_width')"
        v-model.number="customWidth"
      />
      <span class="play-res-sep">×</span>
      <input
        type="number"
        inputmode="numeric"
        class="play-ui-input play-res-input"
        :min="RESOLUTION_MIN_HEIGHT"
        :max="RESOLUTION_MAX_HEIGHT"
        step="2"
        :disabled="disabled"
        :aria-label="$t('play.custom_height')"
        :placeholder="$t('play.custom_height')"
        v-model.number="customHeight"
      />
      <button
        type="button"
        class="play-ui-chip play-ui-chip-compact"
        :disabled="disabled"
        :title="$t('play.swap_resolution')"
        :aria-label="$t('play.swap_resolution')"
        @click="swapCustom"
      >
        <ArrowLeftRight :size="12" />
      </button>
      <button type="submit" class="play-ui-chip play-ui-chip-compact play-ui-chip-primary" :disabled="disabled">
        {{ $t('play.custom_apply_btn') }}
      </button>
    </form>

    <slot name="footer" />
  </div>
</template>

<script setup>
import { computed, ref, watch } from 'vue';
import { ArrowLeftRight } from 'lucide-vue-next';
import {
  QUICK_RESOLUTION_PRESETS,
  RESOLUTION_MAX_HEIGHT,
  RESOLUTION_MAX_WIDTH,
  RESOLUTION_MIN_HEIGHT,
  RESOLUTION_MIN_WIDTH,
  formatResolution,
  sanitizeStreamResolution,
} from './play_settings.js';

const props = defineProps({
  currentResolution: { type: Object, default: null },
  fallbackWidth: { type: Number, default: 1920 },
  fallbackHeight: { type: Number, default: 1080 },
  active: { type: Boolean, default: true },
  variant: {
    type: String,
    default: 'drawer',
    validator: (v) => ['popover', 'drawer'].includes(String(v)),
  },
  presets: {
    type: /** @type {import('vue').PropType<Array<{ label: string, width: number, height: number }>>} */ (Array),
    default: () => QUICK_RESOLUTION_PRESETS,
  },
  showHeader: { type: Boolean, default: true },
  disabled: { type: Boolean, default: false },
  disabledHint: { type: String, default: '' },
});

const emit = defineEmits(['apply']);

const customWidth = ref(1920);
const customHeight = ref(1080);

const currentResolutionLabel = computed(() =>
  formatResolution(props.currentResolution?.width, props.currentResolution?.height)
);

function syncDraft() {
  customWidth.value = Number(props.currentResolution?.width || props.fallbackWidth || 1920);
  customHeight.value = Number(props.currentResolution?.height || props.fallbackHeight || 1080);
}

watch(
  () => props.active,
  (isActive) => {
    if (isActive) {
      syncDraft();
    }
  },
  { immediate: true }
);

watch(
  () => [props.currentResolution?.width, props.currentResolution?.height],
  ([w, h]) => {
    if (w > 0 && h > 0 && !props.active) {
      customWidth.value = w;
      customHeight.value = h;
    }
  }
);

function applyPreset(width, height) {
  if (props.disabled) return;
  customWidth.value = width;
  customHeight.value = height;
  emit('apply', { width, height });
}

function swapCustom() {
  if (props.disabled) return;
  const prev = customWidth.value;
  customWidth.value = customHeight.value;
  customHeight.value = prev;
}

function submitCustom() {
  if (props.disabled) return;
  const safe = sanitizeStreamResolution(customWidth.value, customHeight.value);
  if (!safe) return;
  customWidth.value = safe.width;
  customHeight.value = safe.height;
  emit('apply', safe);
}
</script>

<style scoped>
.play-res-picker {
  display: flex;
  flex-direction: column;
  gap: 6px;
}

.play-res-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: var(--play-space-3);
}

.play-res-picker-popover .play-res-title {
  font-size: var(--play-font-md);
  font-weight: 600;
  color: var(--play-text);
}

.play-res-hint {
  font-size: var(--play-font-sm);
  color: var(--play-text-muted);
}

.play-res-presets {
  display: flex;
  flex-wrap: wrap;
  gap: var(--play-space-2);
}

.play-res-presets .play-ui-chip {
  white-space: nowrap;
}

.play-res-picker-popover .play-res-presets {
  display: grid;
  grid-template-columns: repeat(4, minmax(0, 1fr));
  gap: var(--play-space-1);
}

.play-res-picker-popover .play-res-presets .play-ui-chip {
  padding-inline: var(--play-space-1);
}

.play-res-form {
  display: flex;
  align-items: center;
  gap: 5px;
}

.play-res-input {
  width: 68px;
  min-width: 0;
  flex: 1 1 64px;
  text-align: center;
  font-variant-numeric: tabular-nums;
}

.play-res-sep {
  font-size: var(--play-font-md);
  color: var(--play-text-muted);
  flex-shrink: 0;
}
</style>
