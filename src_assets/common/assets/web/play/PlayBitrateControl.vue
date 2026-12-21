<template>
  <div class="play-bitrate-ctl" :class="`play-bitrate-ctl-${variant}`">
    <div v-if="variant === 'form'" class="play-bitrate-form-head">
      <label :for="inputId" class="mz-label">{{ $t('play.bitrate') }}</label>
      <div class="play-bitrate-num-group">
        <input
          type="number"
          class="mz-input play-bitrate-num-input tabular"
          :min="BITRATE_MIN_MBPS"
          :max="BITRATE_MAX_MBPS"
          step="1"
          :value="modelValue"
          :disabled="disabled"
          @input="onNumericInput"
          @change="onCommitInput"
        />
        <span class="play-bitrate-num-unit">Mbps</span>
      </div>
    </div>

    <div v-else-if="showHeader" class="play-bitrate-head">
      <span class="play-bitrate-label">
        {{ $t('play.bitrate') }}<template v-if="variant === 'drawer'">: <strong>{{ modelValue }} Mbps</strong></template>
      </span>
      <slot name="header-end">
        <span v-if="variant === 'popover'" class="play-bitrate-val">
          <strong>{{ modelValue }}</strong> Mbps
        </span>
      </slot>
    </div>

    <div v-if="presets.length" class="play-bitrate-presets">
      <button
        v-for="mbps in presets"
        :key="mbps"
        type="button"
        class="play-ui-chip play-ui-chip-compact"
        :class="{ active: Math.round(modelValue) === mbps }"
        :disabled="disabled"
        @click="selectPreset(mbps)"
      >
        {{ variant === 'popover' ? `${mbps}M` : `${mbps} Mbps` }}
      </button>
    </div>

    <input
      :id="inputId || undefined"
      type="range"
      class="play-ui-range play-bitrate-range"
      :min="BITRATE_MIN_MBPS"
      :max="BITRATE_MAX_MBPS"
      step="1"
      :value="modelValue"
      :disabled="disabled"
      @input="onRangeInput"
      @change="onCommitInput"
    />

    <div v-if="variant === 'form'" class="play-bitrate-scale tabular">
      <span>{{ BITRATE_MIN_MBPS }} Mbps</span>
      <span>50 Mbps</span>
      <span>150 Mbps</span>
      <span>{{ BITRATE_MAX_MBPS }} Mbps</span>
    </div>
  </div>
</template>

<script setup>
import { BITRATE_MAX_MBPS, BITRATE_MIN_MBPS } from './play_settings.js';

const props = defineProps({
  modelValue: { type: Number, required: true },
  variant: {
    type: String,
    default: 'drawer',
    validator: (v) => ['popover', 'drawer', 'form'].includes(v),
  },
  presets: { type: Array, default: () => [] },
  showHeader: { type: Boolean, default: true },
  disabled: { type: Boolean, default: false },
  inputId: { type: String, default: '' },
});

const emit = defineEmits(['update:modelValue', 'commit']);

function parseMbps(raw) {
  const num = Number(raw);
  if (!Number.isFinite(num)) return props.modelValue;
  return Math.max(BITRATE_MIN_MBPS, Math.min(BITRATE_MAX_MBPS, Math.round(num)));
}

function onRangeInput(event) {
  emit('update:modelValue', parseMbps(event.target.value));
}

function onNumericInput(event) {
  const num = Number(event.target.value);
  if (Number.isFinite(num)) {
    emit('update:modelValue', num);
  }
}

function onCommitInput(event) {
  const value = parseMbps(event.target.value);
  emit('update:modelValue', value);
  emit('commit', value);
}

function selectPreset(mbps) {
  const value = parseMbps(mbps);
  emit('update:modelValue', value);
  emit('commit', value);
}
</script>

<style scoped>
.play-bitrate-ctl {
  display: flex;
  flex-direction: column;
  gap: 6px;
}

.play-bitrate-ctl-form {
  gap: 6px;
}

.play-bitrate-form-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
}

.play-bitrate-num-group {
  display: inline-flex;
  align-items: stretch;
  width: 122px;
}

.play-bitrate-num-input {
  padding: 4px 8px;
  font-size: 12.5px;
  text-align: right;
  border-top-right-radius: 0;
  border-bottom-right-radius: 0;
}

.play-bitrate-num-unit {
  display: inline-flex;
  align-items: center;
  padding: 0 8px;
  font-size: 11.75px;
  font-weight: 560;
  color: var(--mz-text-muted);
  background: var(--mz-surface-subtle);
  border: 1px solid var(--mz-border-strong);
  border-left: 0;
  border-top-right-radius: var(--mz-radius-sm);
  border-bottom-right-radius: var(--mz-radius-sm);
}

.play-bitrate-scale {
  display: flex;
  justify-content: space-between;
  font-size: 11.5px;
  color: var(--mz-text-muted);
}

.play-bitrate-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
}

.play-bitrate-ctl-popover .play-bitrate-label {
  font-size: 11px;
  font-weight: 600;
  color: var(--play-text-secondary);
}

.play-bitrate-val {
  font-size: 11px;
  color: var(--play-text-secondary);
  font-variant-numeric: tabular-nums;
}

.play-bitrate-presets {
  display: flex;
  flex-wrap: wrap;
  gap: 5px;
}

.play-bitrate-range {
  width: 100%;
  margin: 0;
}

.play-bitrate-ctl-form .play-bitrate-range {
  accent-color: var(--mz-accent);
}
</style>
