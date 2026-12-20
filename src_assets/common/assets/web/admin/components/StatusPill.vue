<script setup lang="ts">
defineProps<{
  tone?: 'ok' | 'warn' | 'fail' | 'danger' | 'info' | 'neutral' | 'hero';
  dot?: boolean;
}>();
</script>

<template>
  <span class="mz-pill" :class="tone || 'neutral'">
    <span v-if="dot" class="mz-dot-inline" />
    <slot />
  </span>
</template>

<style scoped>
.mz-dot-inline {
  width: 6px;
  height: 6px;
  border-radius: 50%;
  background: currentColor;
  flex-shrink: 0;
}
</style>
