<script setup>
import { computed } from 'vue';

const model = defineModel({ required: true });
const slots = defineSlots();
const props = defineProps({
  class: { type: String, default: '' },
  desc: { type: String, default: null },
  id: { type: String, required: true },
  label: { type: String, default: null },
  localePrefix: { type: String, default: 'missing-prefix' },
  inverseValues: { type: Boolean, default: false },
  default: { type: undefined, default: null },
});

const STRING_PAIRS = [
  ['true', 'false'],
  ['1', '0'],
  ['enabled', 'disabled'],
  ['enable', 'disable'],
  ['yes', 'no'],
  ['on', 'off'],
];

function mapToBoolRepresentation(value) {
  if (value === true || value === false) {
    return { possibleValues: [true, false], value };
  }
  if (value === 1 || value === 0) {
    return { possibleValues: [1, 0], value };
  }
  const normalized = `${value}`.toLowerCase().trim();
  for (const pair of STRING_PAIRS) {
    if (normalized === pair[0] || normalized === pair[1]) {
      return { possibleValues: pair, value: normalized };
    }
  }
  return null;
}

const extendedClassStr = computed(() => {
  const values = props.class.split(' ').filter(Boolean);
  if (!values.includes('form-check')) {
    values.push('form-check');
  }
  return values.join(' ');
});

const checkboxValues = computed(() => {
  const boolValues = mapToBoolRepresentation(model.value);
  const mappedValues = boolValues ? boolValues.possibleValues : ['true', 'false'];
  return {
    truthy: mappedValues[props.inverseValues ? 1 : 0],
    falsy: mappedValues[props.inverseValues ? 0 : 1],
  };
});

const parsedDefaultPropValue = computed(() => {
  const boolValues = mapToBoolRepresentation(props.default);
  return boolValues ? boolValues.value === boolValues.possibleValues[0] : null;
});

const labelField = computed(() => props.label ?? `${props.localePrefix}.${props.id}`);
const descField = computed(() => props.desc ?? `${props.localePrefix}.${props.id}_desc`);
const showDesc = computed(() => props.desc !== '' || Object.keys(slots).length > 0);
const showDefValue = computed(() => parsedDefaultPropValue.value !== null);
const defValue = computed(() =>
  parsedDefaultPropValue.value ? '_common.enabled_def_cbox' : '_common.disabled_def_cbox'
);
</script>

<template>
  <div :class="extendedClassStr">
    <label :for="props.id" :class="['form-check-label', { 'mb-2': showDesc }]">
      {{ $t(labelField) }}
      <div class="mt-0 form-text" v-if="showDefValue">
        {{ $t(defValue) }}
      </div>
    </label>
    <input
      type="checkbox"
      class="form-check-input"
      :id="props.id"
      v-model="model"
      :true-value="checkboxValues.truthy"
      :false-value="checkboxValues.falsy"
    />
    <div class="form-text" v-if="showDesc">
      {{ $t(descField) }}
      <slot></slot>
    </div>
  </div>
</template>
