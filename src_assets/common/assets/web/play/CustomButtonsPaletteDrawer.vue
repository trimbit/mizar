<template>
  <!-- Docked Quick Widget Palette Panel -->
  <div class="cb-palette-docked">
    <div class="cb-palette-bar">
      <div class="cb-seg cb-seg-wrap cb-palette-tabs">
        <button
          v-for="g in paletteGroups"
          :key="g.id"
          type="button"
          class="cb-seg-btn"
          :class="{ active: activePaletteGroup === g.id }"
          @click="activePaletteGroup = g.id"
        >
          {{ $t(g.labelKey) }}
        </button>
      </div>
      <button type="button" class="cb-tbtn cb-tbtn-accent" @click="emit('add-blank')">
        <Plus :size="14" />
        <span>{{ $t('play.custom_blank_btn') }}</span>
      </button>
    </div>

    <div class="cb-palette-grid">
      <button
        v-for="(tpl, idx) in currentPaletteItems"
        :key="`${activePaletteGroup}_${idx}`"
        type="button"
        class="cb-pal-chip"
        :title="chipTitle(tpl)"
        @click="emit('add-template', tpl)"
      >
        <span>{{ layoutLabel(tpl.label) }}</span>
        <span v-if="tpl.hint" class="cb-pal-hint">{{ layoutLabel(tpl.hint) }}</span>
        <span v-else-if="tagKey(tpl)" class="cb-pal-hint">{{ $t(tagKey(tpl)) }}</span>
      </button>
    </div>
  </div>
</template>

<script setup>
import { computed, ref, watch } from 'vue';
import { useI18n } from 'vue-i18n';
import { Plus } from 'lucide-vue-next';
import { getWidgetPaletteGroupsForPlatform } from './custom_buttons.js';
import { useLayoutText } from './custom_buttons_text.js';

const { t } = useI18n();
const { layoutLabel } = useLayoutText();

const props = defineProps({
  hostPlatform: { type: String, default: '' },
});

const emit = defineEmits(['add-blank', 'add-template']);

const TRIGGER_TAGS = {
  toggle: 'play.custom_trigger_toggle',
  hold: 'play.custom_trigger_hold',
  switcher: 'play.custom_trigger_switcher',
};

/** How a template behaves when it is not a plain tap. */
function tagKey(tpl) {
  return TRIGGER_TAGS[tpl.trigger] || (tpl.type === 'macro' ? 'play.custom_type_macro' : '');
}

function chipTitle(tpl) {
  const notes = [layoutLabel(tpl.hint), tagKey(tpl) && t(tagKey(tpl))].filter(Boolean);
  return notes.length ? `${layoutLabel(tpl.label)} (${notes.join(', ')})` : layoutLabel(tpl.label);
}

const paletteGroups = computed(() => getWidgetPaletteGroupsForPlatform(props.hostPlatform));
const activePaletteGroup = ref(paletteGroups.value[0]?.id || '');

watch(
  paletteGroups,
  (groups) => {
    if (!groups.some((g) => g.id === activePaletteGroup.value)) {
      activePaletteGroup.value = groups[0]?.id || '';
    }
  },
  { immediate: true }
);

const currentPaletteItems = computed(() => {
  const g = paletteGroups.value.find((item) => item.id === activePaletteGroup.value);
  return g ? g.items : [];
});
</script>

<style scoped>
.cb-palette-docked,
.cb-palette-bar {
  display: flex;
  flex-direction: column;
  gap: var(--play-space-3);
}

.cb-palette-tabs {
  grid-template-columns: repeat(3, minmax(0, 1fr));
}

.cb-palette-grid {
  display: grid;
  grid-template-columns: repeat(2, minmax(0, 1fr));
  gap: var(--play-space-2);
}

.cb-pal-chip {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: var(--play-space-2);
  min-width: 0;
  min-height: 36px;
  padding: 0 var(--play-space-4);
  border-radius: var(--play-radius-control);
  border: 1px solid var(--play-border);
  background: var(--play-surface-control);
  color: var(--play-text);
  font-size: var(--play-font-body);
  font-weight: 500;
  text-align: left;
  cursor: pointer;
  transition: background-color 140ms ease, border-color 140ms ease;
}

.cb-pal-chip > span {
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

@media (hover: hover) {
  .cb-pal-chip:hover {
    background: var(--play-surface-control-hover);
  }
}

.cb-pal-hint {
  color: var(--play-text-muted);
  font-size: var(--play-font-note);
  font-weight: 400;
}
</style>
