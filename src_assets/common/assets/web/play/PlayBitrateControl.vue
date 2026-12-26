<template>
  <div class="play-bitrate" :class="[`play-bitrate-${variant}`, { 'mz-form-row': variant === 'form' }]">
    <div class="play-bitrate-head">
      <label :for="numberId" :class="variant === 'form' ? 'mz-label' : 'play-ui-card-title'">
        {{ $t('play.bitrate') }}
      </label>
      <span class="play-bitrate-field">
        <input
          :id="numberId"
          type="number"
          inputmode="numeric"
          class="play-bitrate-number tabular"
          :class="variant === 'form' ? 'mz-input' : 'play-ui-input'"
          :min="effectiveMin"
          :max="effectiveMax"
          step="1"
          :value="modelValue"
          :disabled="disabled"
          @input="onNumericInput"
          @change="onNumericCommit"
        />
        <span class="play-bitrate-unit">Mbps</span>
      </span>
    </div>

    <PlayRange
      class="play-bitrate-range"
      min="0"
      :max="stops.length - 1"
      step="1"
      :model-value="stopIndex"
      :disabled="disabled"
      :aria-label="$t('play.bitrate')"
      :aria-valuetext="`${modelValue} Mbps`"
      @input="onRange($event, false)"
      @change="onRange($event, true)"
    />

    <div v-if="variant === 'form'" class="play-bitrate-scale" aria-hidden="true">
      <span v-for="tick in ticks" :key="tick.mbps" :style="{ '--at': tick.ratio }">{{ tick.mbps }}</span>
    </div>
  </div>
</template>

<script setup>
import { computed, useId } from 'vue';
import { BITRATE_MAX_MBPS, BITRATE_MIN_MBPS, buildBitrateStops, nearestBitrateStop } from './play_settings.js';
import PlayRange from './PlayRange.vue';

/** Drag for a rough value, type for an exact one. */
const props = defineProps({
  modelValue: { type: Number, required: true },
  variant: {
    type: String,
    default: 'panel',
    validator: (v) => ['panel', 'form'].includes(String(v)),
  },
  minMbps: { type: Number, default: BITRATE_MIN_MBPS },
  maxMbps: { type: Number, default: BITRATE_MAX_MBPS },
  disabled: { type: Boolean, default: false },
  inputId: { type: String, default: '' },
});

const emit = defineEmits(['update:modelValue', 'commit']);

const TICKS = [5, 10, 20, 50, 100, 200, 500];

const fallbackId = useId();
const numberId = computed(() => props.inputId || fallbackId);

const effectiveMin = computed(() => {
  const n = Number(props.minMbps);
  return Number.isFinite(n) && n > 0
    ? Math.max(BITRATE_MIN_MBPS, Math.min(BITRATE_MAX_MBPS, Math.round(n)))
    : BITRATE_MIN_MBPS;
});

const effectiveMax = computed(() => {
  const n = Number(props.maxMbps);
  const maxVal =
    Number.isFinite(n) && n > 0
      ? Math.max(BITRATE_MIN_MBPS, Math.min(BITRATE_MAX_MBPS, Math.round(n)))
      : BITRATE_MAX_MBPS;
  return Math.max(effectiveMin.value, maxVal);
});

const stops = computed(() => buildBitrateStops(effectiveMin.value, effectiveMax.value));
const stopIndex = computed(() => nearestBitrateStop(stops.value, props.modelValue));

const ticks = computed(() => {
  const last = Math.max(1, stops.value.length - 1);
  return Array.from(new Set([effectiveMin.value, ...TICKS, effectiveMax.value]))
    .filter((mbps) => stops.value.includes(mbps))
    .map((mbps) => ({ mbps, ratio: stops.value.indexOf(mbps) / last }))
    .filter((tick, i, all) => {
      const next = all[i + 1];
      return i === 0 || !next || (tick.ratio - all[0].ratio > 0.06 && 1 - tick.ratio > 0.06);
    });
});

function parseMbps(raw) {
  const num = Number(raw);
  if (!Number.isFinite(num)) return props.modelValue;
  return Math.max(effectiveMin.value, Math.min(effectiveMax.value, Math.round(num)));
}

function onRange(event, commit) {
  const value = stops.value[Number(event.target.value)] ?? props.modelValue;
  emit('update:modelValue', value);
  if (commit) emit('commit', value);
}

function onNumericInput(event) {
  const num = Number(event.target.value);
  if (event.target.value !== '' && Number.isFinite(num)) emit('update:modelValue', num);
}

function onNumericCommit(event) {
  const value = event.target.value === '' ? props.modelValue : parseMbps(event.target.value);
  event.target.value = String(value);
  emit('update:modelValue', value);
  emit('commit', value);
}
</script>

<style scoped>
.play-bitrate {
  display: flex;
  flex-direction: column;
  gap: var(--play-space-2);
}

.play-bitrate-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: var(--play-space-3);
}

.play-bitrate-field {
  position: relative;
  display: inline-flex;
  align-items: center;
}

.play-bitrate-number {
  width: 104px;
  padding-right: 48px;
  text-align: right;
}

.play-bitrate-unit {
  position: absolute;
  right: 10px;
  color: var(--play-text-muted);
  font-size: var(--play-font-note);
  pointer-events: none;
}

/* On the connect page this is a setting row: name, slider with its scale, exact value.
 * The two parts on the right are as wide as .mz-form-row-control.wide. */
.play-bitrate-form.mz-form-row {
  display: grid;
  grid-template: 'name range value' auto '. scale .' auto / minmax(0, 1fr) 268px 104px;
  align-items: center;
  gap: 2px 8px;
}

.play-bitrate-form .play-bitrate-head {
  display: contents;
}

.play-bitrate-form .mz-label {
  grid-area: name;
}

.play-bitrate-form .play-bitrate-field {
  grid-area: value;
}

.play-bitrate-form .play-bitrate-unit {
  color: var(--mz-text-muted);
}

.play-bitrate-form .play-bitrate-range {
  grid-area: range;
  --range-accent: var(--mz-accent);
  --range-track: var(--mz-border-strong);
}

.play-bitrate-scale {
  position: relative;
  grid-area: scale;
  height: 16px;
  color: var(--mz-text-muted);
  font-size: var(--play-font-note);
  font-variant-numeric: tabular-nums;
}

.play-bitrate-scale > span {
  position: absolute;
  left: calc(8px + (100% - 16px) * var(--at));
  transform: translateX(-50%);
}

@media (max-width: 860px) {
  .play-bitrate-form.mz-form-row {
    grid-template: 'name value' auto 'range range' auto 'scale scale' auto / minmax(0, 1fr) 104px;
  }
}
</style>
