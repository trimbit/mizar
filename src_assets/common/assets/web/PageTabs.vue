<script setup lang="ts">
import { nextTick, onBeforeUnmount, onMounted, ref, watch, type Component } from 'vue';

/**
 * First row of every page: its sections on the left, what can be done with the page on the right.
 * Shared by the console and /play, so a page never needs navigation of its own.
 */
defineProps<{
  tabs: readonly { id: string; label: string; icon: Component; mark?: string }[];
  label: string;
}>();
const active = defineModel<string>({ required: true });
const nav = ref<HTMLElement>();

/** On a narrow screen the row scrolls sideways. */
function showActive() {
  const box = nav.value;
  const tab = box?.querySelector<HTMLElement>('.selected');
  if (box && tab) box.scrollTo({ left: tab.offsetLeft - (box.clientWidth - tab.offsetWidth) / 2 });
}
watch(active, () => void nextTick(showActive));
let resized: ResizeObserver | undefined;
onMounted(() => {
  resized = new ResizeObserver(showActive);
  if (nav.value) resized.observe(nav.value);
});
onBeforeUnmount(() => resized?.disconnect());
</script>

<template>
  <div class="mz-page-bar">
    <nav ref="nav" class="mz-tabs" :aria-label="label">
      <button v-for="tab in tabs" :key="tab.id" type="button" class="mz-btn mz-btn-sm mz-btn-ghost"
        :class="{ selected: active === tab.id }" :aria-current="active === tab.id ? 'page' : undefined" @click="active = tab.id">
        <component :is="tab.icon" :size="14" />{{ tab.label }}
        <i v-if="tab.mark" class="mz-tab-mark" :title="tab.mark" />
      </button>
    </nav>
    <div class="mz-page-actions"><slot /></div>
  </div>
</template>
