<template>
  <!-- Phone layouts: tap what the button should do, it takes effect at once -->
  <div class="cb-picker">
    <div class="cb-picker-mods">
      <span class="cb-ins-label">{{ $t('play.custom_pick_with') }}</span>
      <div class="cb-seg" role="group" :aria-label="$t('play.custom_pick_with')">
        <button
          v-for="m in modifierOptions"
          :key="m.vk"
          type="button"
          class="cb-seg-btn"
          :class="{ active: isHeld(m.vk) }"
          :aria-pressed="isHeld(m.vk)"
          :aria-label="m.name"
          :disabled="!canToggleModifier(button, m.vk)"
          @click="toggleModifier(m.vk)"
        >
          {{ m.symbol }}
        </button>
      </div>
    </div>

    <div ref="tabsRef" class="cb-picker-tabs" role="tablist">
      <button
        v-for="g in groups"
        :key="g.id"
        type="button"
        role="tab"
        class="cb-picker-tab"
        :class="{ active: g.id === activeGroupId }"
        :aria-selected="g.id === activeGroupId"
        @click="activeGroupId = g.id"
      >
        {{ $t(g.labelKey) }}
      </button>
    </div>

    <div
      v-for="(row, index) in activeGroup.rows"
      :key="`${activeGroup.id}_${index}`"
      :class="activeGroup.rows.length > 1 ? 'cb-picker-row' : 'cb-picker-grid'"
      :data-wide="activeGroup.wide || null"
    >
      <button
        v-for="item in row"
        :key="item.labelKey || item.title"
        type="button"
        class="cb-picker-key"
        :class="{ active: isCurrentBinding(button, item.binding) }"
        :aria-pressed="isCurrentBinding(button, item.binding)"
        :title="item.title"
        @click="pick(item.binding)"
      >
        {{ item.labelKey ? $t(item.labelKey) : item.label }}
      </button>
    </div>
  </div>
</template>

<script setup>
import { computed, nextTick, ref, watch } from 'vue';
import { getModifierOptionsForPlatform } from './custom_buttons.js';
import {
  applyBinding,
  canToggleModifier,
  getKeyPickerGroups,
  isCurrentBinding,
  toggleBindingModifier,
} from './custom_buttons_binding.js';

const props = defineProps({
  button: { type: Object, required: true },
  hostPlatform: { type: String, default: '' },
});

// 'configure': the picked type needs more input (text to type, macro steps)
const emit = defineEmits(['push-undo', 'configure']);

const modifierOptions = computed(() => getModifierOptionsForPlatform(props.hostPlatform));
const groups = computed(() => getKeyPickerGroups(props.hostPlatform));
const activeGroupId = ref('common');
const activeGroup = computed(() => groups.value.find((g) => g.id === activeGroupId.value) || groups.value[0]);
const tabsRef = ref(/** @type {HTMLElement | null} */ (null));

// Start where the current key is
watch(
  () => props.button.id,
  () => {
    const current = groups.value.find((g) =>
      g.rows.some((row) => row.some((item) => isCurrentBinding(props.button, item.binding)))
    );
    activeGroupId.value = current?.id || 'common';
  },
  { immediate: true }
);

watch(
  activeGroupId,
  () => {
    nextTick(() => {
      const tabs = tabsRef.value;
      const tab = /** @type {HTMLElement | null | undefined} */ (tabs?.querySelector('.active'));
      if (tabs && tab) tabs.scrollLeft = tab.offsetLeft - (tabs.clientWidth - tab.offsetWidth) / 2;
    });
  },
  { immediate: true }
);

/** @param {number} vk */
function isHeld(vk) {
  return props.button.type === 'combo' && props.button.modifiers.includes(vk);
}

/** @param {number} vk */
function toggleModifier(vk) {
  emit('push-undo');
  toggleBindingModifier(props.button, vk, props.hostPlatform);
}

/** @param {import('./custom_buttons_binding.js').Binding} binding */
function pick(binding) {
  if (!isCurrentBinding(props.button, binding)) {
    emit('push-undo');
    applyBinding(props.button, binding, props.hostPlatform);
  }
  if (binding.type === 'text' || binding.type === 'macro') emit('configure');
}
</script>

<style scoped>
.cb-picker {
  display: flex;
  flex-direction: column;
  gap: 6px;
}

/* Phones held sideways: all keyboard rows have to fit */
@media (max-height: 500px) {
  .cb-picker {
    gap: 4px;
  }
}

.cb-picker-mods {
  display: flex;
  align-items: center;
  gap: var(--play-space-4);
}

.cb-picker-mods > .cb-seg {
  flex: 1;
}

.cb-picker-tabs {
  position: relative;
  display: flex;
  gap: 2px;
  overflow-x: auto;
  overscroll-behavior-x: contain;
  scrollbar-width: none;
  touch-action: pan-x;
}

.cb-picker-tabs::-webkit-scrollbar {
  display: none;
}

.cb-picker-tab {
  flex-shrink: 0;
  min-height: 40px;
  padding: 0 var(--play-space-4);
  border: none;
  border-radius: var(--play-radius-control);
  background: transparent;
  color: var(--play-text-muted);
  font-size: var(--play-font-body);
  font-weight: 500;
  white-space: nowrap;
  cursor: pointer;
}

.cb-picker-tab.active {
  background: var(--play-accent-soft);
  color: var(--play-accent-text);
}

.cb-picker-row {
  display: flex;
  justify-content: center;
  gap: 4px;
}

/* Every row uses the width of the ten-key rows, like a phone keyboard */
.cb-picker-row > .cb-picker-key {
  flex: 0 0 calc((100% - 36px) / 10);
}

.cb-picker-grid {
  display: grid;
  grid-template-columns: repeat(auto-fill, minmax(50px, 1fr));
  gap: 6px;
}

.cb-picker-grid[data-wide] {
  grid-template-columns: repeat(auto-fill, minmax(140px, 1fr));
}

.cb-picker-key {
  min-width: 0;
  min-height: 44px;
  padding: 0 2px;
  overflow: hidden;
  border: 1px solid var(--play-border);
  border-radius: var(--play-radius-control);
  background: var(--play-surface-control);
  color: var(--play-text);
  font-size: var(--play-font-title);
  font-weight: 500;
  text-overflow: ellipsis;
  white-space: nowrap;
  cursor: pointer;
  touch-action: manipulation;
}

.cb-picker-grid[data-wide] > .cb-picker-key {
  font-size: var(--play-font-body);
  line-height: 17px;
  white-space: normal;
}

.cb-picker-key:active {
  background: var(--play-surface-control-hover);
}

.cb-picker-key.active {
  border-color: var(--play-accent-border);
  background: var(--play-accent-soft);
  color: var(--play-accent-text);
}
</style>
