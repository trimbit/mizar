<script setup>
import { ref } from 'vue';
import PlayChoice from './PlayChoice.vue';
import { IDLE_FIELDS, normalizeIdlePolicy } from './play_settings.js';

const props = defineProps({
  form: { type: Object, required: true },
  disabled: Boolean,
});
const invalid = ref(false);

function changeField(event, key) {
  const input = event.target;
  const policy = props.form.idlePolicy;
  const value = input.valueAsNumber;
  const next = normalizeIdlePolicy({ ...policy, [key]: value });
  invalid.value = !next;
  if (next) props.form.idlePolicy = next;
  else input.value = String(policy[key]);
}
</script>

<template>
  <fieldset class="idle-policy" :disabled="disabled">
    <PlayChoice
      :label="$t('play.idle_policy')"
      :options="[
        { value: 'host', label: $t('play.idle_host') },
        { value: 'off', label: $t('play.idle_off') },
        { value: 'on', label: $t('play.idle_on') },
      ]"
      v-model="form.idlePolicy.mode"
      @update:model-value="invalid = false"
    />
    <small>{{ $t('play.idle_hint') }}</small>
    <details v-if="form.idlePolicy.mode === 'on'">
      <summary>{{ $t('play.idle_details') }}</summary>
      <div class="idle-fields">
        <label v-for="field in IDLE_FIELDS" :key="field.key">
          {{ $t(field.label) }}
          <input
            class="mz-input"
            type="number"
            inputmode="decimal"
            :min="field.min"
            :max="field.max"
            step="any"
            :value="form.idlePolicy[field.key]"
            @change="changeField($event, field.key)"
          />
        </label>
      </div>
      <small v-if="invalid" role="alert">{{ $t('play.idle_invalid') }}</small>
    </details>
  </fieldset>
</template>

<style scoped>
.idle-policy { display: grid; gap: 8px; min-width: 0; margin: 0; padding: 0; border: none; }
.idle-policy small { font-size: var(--play-font-note); opacity: .75; line-height: 1.5; }
.idle-policy summary { font-size: var(--play-font-body); cursor: pointer; padding: 6px 0; }
.idle-fields { display: grid; grid-template-columns: repeat(2, minmax(0, 1fr)); gap: 10px; margin: 6px 0; }
.idle-fields label { display: grid; gap: 5px; min-width: 0; font-size: var(--play-font-note); }
.idle-fields input { min-width: 0; width: 100%; box-sizing: border-box; }
</style>
