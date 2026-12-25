<template>
  <div class="play-ui-field">
    <PlayOptionList
      :label="$t('play.touch_mode')"
      :options="options"
      :model-value="mode"
      @select="emit('select', $event)"
    />
    <PlaySliderRow
      v-if="mode === 'trackpad'"
      :label="$t('play.trackpad_sensitivity')"
      :value="`${Number(sensitivity || 1.5).toFixed(1)}×`"
      :min="0.6"
      :max="3"
      :step="0.1"
      :model-value="sensitivity"
      @update:model-value="emit('update:sensitivity', $event)"
    />
  </div>
</template>

<script setup>
import { computed } from 'vue';
import { useI18n } from 'vue-i18n';
import { Hand, Mouse, Smartphone } from 'lucide-vue-next';
import PlayOptionList from './PlayOptionList.vue';
import PlaySliderRow from './PlaySliderRow.vue';

defineProps({
  mode: { type: String, default: 'native' },
  sensitivity: { type: Number, default: 1.5 },
});

const emit = defineEmits(['select', 'update:sensitivity']);
const { t } = useI18n();

const options = computed(() => [
  { value: 'native', label: t('play.touch_native_short'), hint: t('play.touch_native_hint'), icon: Smartphone },
  { value: 'trackpad', label: t('play.touch_trackpad_short'), hint: t('play.touch_trackpad_hint'), icon: Mouse },
  { value: 'direct', label: t('play.touch_direct_short'), hint: t('play.touch_direct_hint'), icon: Hand },
]);
</script>
