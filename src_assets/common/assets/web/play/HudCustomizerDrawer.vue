<template>
  <PlayDrawer
    ref="drawerRef"
    :open="open"
    position-key="hud"
    :preferred-side="preferredSide"
    :streaming="streaming"
    size="md"
    :title="$t('play.hud_customize_title')"
    @close="emit('close')"
  >
    <template #icon>
      <SlidersHorizontal :size="15" />
    </template>
    <template #header-actions>
      <button
        type="button"
        class="play-ui-icon-btn"
        @click="emit('reset-defaults')"
        :title="$t('play.reset_defaults')"
      >
        <RotateCcw :size="14" />
      </button>
    </template>

    <HudCustomizerBody
      :config="config"
      :presets="presets"
      :streaming="streaming"
      :hud-state="hudState"
      :has-custom-pos="hasCustomPos"
      :is-mac-host="isMacHost"
      :show-preview="true"
      @set-hud-state="emit('set-hud-state', $event)"
      @reset-position="emit('reset-position')"
      @reset-defaults="emit('reset-defaults')"
      @save-preset="emit('save-preset', $event)"
      @update-preset="emit('update-preset', $event)"
      @delete-preset="emit('delete-preset', $event)"
      @restore-presets="emit('restore-presets')"
    />
  </PlayDrawer>
</template>

<script setup>
import { ref } from 'vue';
import { RotateCcw, SlidersHorizontal } from 'lucide-vue-next';
import PlayDrawer from './PlayDrawer.vue';
import HudCustomizerBody from './HudCustomizerBody.vue';
import { createDefaultHudPresets } from './hud_config.js';

defineProps({
  preferredSide: { type: String, default: 'right' },
  open: { type: Boolean, default: false },
  streaming: { type: Boolean, default: false },
  config: { type: Object, required: true },
  presets: {
    type: /** @type {import('vue').PropType<Array<Record<string, any>>>} */ (Array),
    default: () => createDefaultHudPresets(),
  },
  hudState: { type: String, default: 'expanded' },
  hasCustomPos: { type: Boolean, default: false },
  isMacHost: { type: Boolean, default: true },
});

const emit = defineEmits([
  'close',
  'set-hud-state',
  'reset-position',
  'reset-defaults',
  'save-preset',
  'update-preset',
  'delete-preset',
  'restore-presets',
]);

const drawerRef = ref(null);

function containsNode(node) {
  return Boolean(drawerRef.value?.containsNode(node));
}

defineExpose({
  containsNode,
});
</script>
