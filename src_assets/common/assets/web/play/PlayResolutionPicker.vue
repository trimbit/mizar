<template>
  <div class="play-res">
    <div class="play-ui-card-head play-res-head">
      <span class="play-ui-card-title">{{ $t('play.resolution') }}</span>
      <span class="play-ui-value">{{ currentResolutionLabel }}</span>
    </div>
    <p v-if="disabled" class="play-ui-note play-res-locked">{{ $t('play.resize_locked_note') }}</p>

    <div class="play-res-set">
      <PlayChoice
        :group-label="$t('play.resolution')"
        :options="presetOptions"
        :model-value="currentKey"
        :disabled="disabled"
        @update:model-value="applyPreset"
      />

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
        <button
          type="button"
          class="play-ui-icon-btn"
          :disabled="disabled"
          :title="$t('play.swap_resolution')"
          :aria-label="$t('play.swap_resolution')"
          @click="swapCustom"
        >
          <ArrowLeftRight :size="14" />
        </button>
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
        <button type="submit" class="play-ui-btn play-ui-btn-primary play-res-apply" :disabled="disabled || !draftChanged">
          {{ $t('play.custom_apply_btn') }}
        </button>
      </form>
    </div>

    <div class="play-ui-rows play-ui-rows-after">
      <PlayRow
        :label="$t('play.fit_window_label')"
        :hint="$t('play.fit_window_hint', { res: windowResolutionLabel })"
      >
        <button type="button" class="play-ui-btn" :disabled="disabled" @click="emit('fit')">
          {{ $t('play.fit_window_now') }}
        </button>
      </PlayRow>
      <PlaySwitchRow
        :label="$t('play.dynamic_resize')"
        :hint="$t('play.dynamic_resize_hint')"
        :model-value="followWindow && !disabled"
        :disabled="disabled"
        @update:model-value="emit('update:followWindow', $event)"
      />
    </div>

    <template v-if="showHidpiScale">
      <div class="play-ui-divider play-res-divider"></div>
      <PlayChoice
        :label="$t('play.scale')"
        :value="scaleUpdating ? '…' : formatScaleLabel(liveScale)"
        :hint="scaleHint"
        :options="scaleOptions"
        :model-value="activeScale"
        :disabled="scaleUpdating || disabled"
        @update:model-value="emit('select-scale', $event)"
      />
    </template>
  </div>
</template>

<script setup>
import { computed, ref, watch } from 'vue';
import { useI18n } from 'vue-i18n';
import { ArrowLeftRight } from 'lucide-vue-next';
import PlayChoice from './PlayChoice.vue';
import PlayRow from './PlayRow.vue';
import PlaySwitchRow from './PlaySwitchRow.vue';
import {
  HIDPI_SCALE_OPTIONS,
  QUICK_RESOLUTION_PRESETS,
  RESOLUTION_MAX_HEIGHT,
  RESOLUTION_MAX_WIDTH,
  RESOLUTION_MIN_HEIGHT,
  RESOLUTION_MIN_WIDTH,
  computeMacOsMaxHidpiScale,
  formatResolution,
  formatScaleLabel,
  sanitizeStreamResolution,
} from './play_settings.js';

const { t } = useI18n();

/** Host resolution and HiDPI scaling: presets, an exact size, one-off fit, or window following. */
const props = defineProps({
  currentResolution: { type: Object, default: null },
  windowResolution: { type: Object, default: null },
  fallbackWidth: { type: Number, default: 1920 },
  fallbackHeight: { type: Number, default: 1080 },
  followWindow: { type: Boolean, default: false },
  disabled: { type: Boolean, default: false },
  showHidpiScale: { type: Boolean, default: false },
  liveScale: { type: Number, default: 1.0 },
  liveLogicalPreview: { type: Object, default: null },
  scaleUpdating: { type: Boolean, default: false },
  isMacHost: { type: Boolean, default: true },
});

const emit = defineEmits(['apply', 'fit', 'update:followWindow', 'select-scale']);

const customWidth = ref(/** @type {number | string} */ (1920));
const customHeight = ref(/** @type {number | string} */ (1080));

const currentResolutionLabel = computed(() =>
  formatResolution(props.currentResolution?.width, props.currentResolution?.height)
);
const windowResolutionLabel = computed(() =>
  formatResolution(props.windowResolution?.width, props.windowResolution?.height)
);

const keyOf = (size) => `${size?.width}x${size?.height}`;
const presetOptions = QUICK_RESOLUTION_PRESETS.map((preset) => ({
  value: keyOf(preset),
  label: preset.label,
  title: `${preset.width}×${preset.height}`,
}));
const currentKey = computed(() => keyOf(props.currentResolution));

const draftChanged = computed(
  () =>
    Number(customWidth.value) !== props.currentResolution?.width ||
    Number(customHeight.value) !== props.currentResolution?.height
);

const liveMaxHidpiScale = computed(() => {
  if (!props.isMacHost || !props.currentResolution) return 2.0;
  return computeMacOsMaxHidpiScale(props.currentResolution.width, props.currentResolution.height);
});

const activeScale = computed(
  () => HIDPI_SCALE_OPTIONS.find((opt) => Math.abs(props.liveScale - opt.value) < 0.005)?.value ?? 0
);

const scaleOptions = computed(() =>
  HIDPI_SCALE_OPTIONS.map((opt) => {
    const tooLarge = opt.value > liveMaxHidpiScale.value + 0.015 && opt.value !== activeScale.value;
    return {
      value: opt.value,
      label: opt.label,
      disabled: tooLarge,
      title: tooLarge ? t('play.hidpi_max_hint', { scale: formatScaleLabel(liveMaxHidpiScale.value) }) : '',
    };
  })
);

const scaleHint = computed(() => {
  if (props.disabled) return t('play.hidpi_virtual_only_hint');
  const logical = props.liveLogicalPreview;
  return logical
    ? t('play.scale_logical_hint', { res: `${logical.width}×${logical.height}` })
    : t('play.scale_hint');
});

watch(
  () => [props.currentResolution?.width, props.currentResolution?.height],
  ([width, height]) => {
    customWidth.value = Number(width || props.fallbackWidth || 1920);
    customHeight.value = Number(height || props.fallbackHeight || 1080);
  },
  { immediate: true }
);

function applyPreset(key) {
  const [width, height] = String(key).split('x').map(Number);
  emit('apply', { width, height });
}

function swapCustom() {
  [customWidth.value, customHeight.value] = [customHeight.value, customWidth.value];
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
.play-res-locked {
  margin-bottom: var(--play-space-3);
}

.play-res-set {
  display: flex;
  flex-direction: column;
  gap: var(--play-space-3);
}

.play-res-form {
  display: flex;
  align-items: center;
  gap: var(--play-space-1);
}

.play-res-input {
  flex: 1 1 0;
  width: 0;
  text-align: center;
}

.play-res-apply {
  margin-left: var(--play-space-1);
}

.play-res-divider {
  margin-top: 0;
}
</style>
