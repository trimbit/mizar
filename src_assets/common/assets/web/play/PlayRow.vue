<template>
  <component :is="tag" class="play-ui-row">
    <span class="play-ui-row-text">
      <span class="play-ui-label">{{ label }}</span>
      <span v-if="hint" class="play-ui-note">{{ hint }}</span>
    </span>
    <slot />
  </component>
</template>

<script setup>
/** One setting: label and explanation on the left, its control on the right. */
defineProps({
  label: { type: String, required: true },
  hint: { type: String, default: '' },
  tag: { type: String, default: 'div' },
});
</script>
