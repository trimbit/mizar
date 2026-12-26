<template>
  <!-- Phone layouts: the few common actions, shown right next to the selected buttons -->
  <div
    class="cb-selbar"
    data-play-ui-surface="custom-buttons-editor"
    role="toolbar"
    :aria-label="$t('play.custom_btn_settings')"
    :style="{ width: `${width}px`, height: `${SELECTION_BAR_HEIGHT}px` }"
    @pointerdown.stop
    @click.stop
  >
    <template v-if="sizing">
      <button type="button" class="cb-selbar-btn" @click="sizing = false">
        <ChevronLeft :size="18" />
        <span>{{ $t('play.custom_bar_back') }}</span>
      </button>
      <button type="button" class="cb-selbar-btn" @click="emit('resize', -1)">
        <Minus :size="18" />
        <span>{{ $t('play.custom_bar_smaller') }}</span>
      </button>
      <span v-if="geometry" class="cb-selbar-size">{{ geometry.width }} × {{ geometry.height }}</span>
      <button type="button" class="cb-selbar-btn" @click="emit('resize', 1)">
        <Plus :size="18" />
        <span>{{ $t('play.custom_bar_larger') }}</span>
      </button>
    </template>
    <template v-else>
      <button v-if="count === 1" type="button" class="cb-selbar-btn" @click="emit('change-action')">
        <Keyboard :size="18" />
        <span>{{ $t('play.custom_bar_change') }}</span>
      </button>
      <button v-else type="button" class="cb-selbar-btn" @click="emit('more')">
        <AlignStartVertical :size="18" />
        <span>{{ $t('play.custom_bar_align') }}</span>
      </button>
      <button type="button" class="cb-selbar-btn" @click="sizing = true">
        <Maximize2 :size="18" />
        <span>{{ $t('play.custom_bar_size') }}</span>
      </button>
      <button type="button" class="cb-selbar-btn" @click="emit('duplicate')">
        <Copy :size="18" />
        <span>{{ $t('play.custom_bar_duplicate') }}</span>
      </button>
      <button type="button" class="cb-selbar-btn cb-selbar-danger" @click="emit('delete')">
        <Trash2 :size="18" />
        <span>{{ $t('play.custom_bar_delete') }}</span>
      </button>
      <button v-if="count === 1" type="button" class="cb-selbar-btn" @click="emit('more')">
        <SlidersHorizontal :size="18" />
        <span>{{ $t('play.custom_more_tools') }}</span>
      </button>
    </template>
  </div>
</template>

<script setup>
import { ref } from 'vue';
import {
  AlignStartVertical,
  ChevronLeft,
  Copy,
  Keyboard,
  Maximize2,
  Minus,
  Plus,
  SlidersHorizontal,
  Trash2,
} from 'lucide-vue-next';
import { SELECTION_BAR_HEIGHT } from './custom_buttons_layout.js';

defineProps({
  count: { type: Number, default: 1 },
  width: { type: Number, required: true },
  geometry: { type: Object, default: null },
});

const emit = defineEmits(['change-action', 'more', 'resize', 'duplicate', 'delete']);

const sizing = ref(false);
</script>

<style scoped>
.cb-selbar {
  position: fixed;
  z-index: var(--play-z-drawer);
  display: flex;
  align-items: stretch;
  gap: 2px;
  box-sizing: border-box;
  padding: 4px;
  border-radius: var(--play-radius-panel);
  border: 1px solid var(--play-border-strong);
  background: var(--play-surface-bar-solid);
  box-shadow: var(--play-shadow-drawer);
  color: var(--play-text);
  pointer-events: auto;
  touch-action: manipulation;
  user-select: none;
  -webkit-user-select: none;
}

.cb-selbar-btn,
.cb-selbar-size {
  flex: 1 1 0;
  min-width: 0;
  display: flex;
  flex-direction: column;
  align-items: center;
  justify-content: center;
  gap: 3px;
  font-size: var(--play-font-note);
  line-height: 14px;
  white-space: nowrap;
}

.cb-selbar-btn {
  padding: 0;
  border: none;
  border-radius: var(--play-radius-card);
  background: transparent;
  color: inherit;
  cursor: pointer;
}

.cb-selbar-btn:active {
  background: var(--play-surface-control-hover);
}

.cb-selbar-danger {
  color: var(--play-danger-text);
}

.cb-selbar-size {
  color: var(--play-text-secondary);
  font-variant-numeric: tabular-nums;
}
</style>
