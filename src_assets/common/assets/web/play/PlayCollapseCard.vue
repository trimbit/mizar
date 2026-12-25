<template>
  <section class="play-ui-card">
    <button type="button" class="play-collapse-head" :aria-expanded="open" @click="open = !open">
      <span class="play-ui-card-title">{{ title }}</span>
      <span class="play-collapse-meta">
        <slot name="summary" />
        <ChevronDown :size="14" class="play-collapse-icon" :class="{ open }" />
      </span>
    </button>
    <div v-if="open" class="play-collapse-body">
      <slot />
    </div>
  </section>
</template>

<script setup>
import { ref } from 'vue';
import { ChevronDown } from 'lucide-vue-next';

/** Rarely touched settings: the header still shows the current value. */
const props = defineProps({
  title: { type: String, required: true },
  initiallyOpen: { type: Boolean, default: false },
});

const open = ref(props.initiallyOpen);
</script>

<style scoped>
.play-collapse-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: var(--play-space-3);
  width: 100%;
  min-height: 22px;
  padding: 0;
  border: none;
  background: transparent;
  color: inherit;
  text-align: left;
  cursor: pointer;
}

.play-collapse-meta {
  display: inline-flex;
  align-items: center;
  gap: var(--play-space-2);
  color: var(--play-text-muted);
}

.play-collapse-icon {
  flex-shrink: 0;
  transition: transform 140ms ease;
}

.play-collapse-icon.open {
  transform: rotate(180deg);
}

.play-collapse-body {
  display: flex;
  flex-direction: column;
  gap: var(--play-space-4);
  margin-top: var(--play-space-4);
}
</style>
