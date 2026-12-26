<template>
  <div class="mz-form-row">
    <div class="mz-form-row-meta">
      <div class="mz-form-row-label">
        <label :for="id" class="mz-label">{{ label }}</label>
        <slot name="badge" />
      </div>
      <div v-if="hint" :id="`${id}-hint`" class="mz-hint">{{ hint }}</div>
    </div>
    <slot v-if="bare" />
    <div v-else class="mz-form-row-control" :class="{ wide }">
      <slot />
    </div>
  </div>
</template>

<script setup>
/** Connect-page setting, laid out like the rows of the settings page: name and explanation, then one control. */
defineProps({
  /** Id of the control the name belongs to */
  id: { type: String, required: true },
  label: { type: String, required: true },
  hint: { type: String, default: '' },
  /** For controls made of two parts */
  wide: { type: Boolean, default: false },
  /** The control brings its own size, e.g. a switch */
  bare: { type: Boolean, default: false },
});
</script>
