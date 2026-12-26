<script setup lang="ts">
import { useI18n } from 'vue-i18n';
import { Search, X } from 'lucide-vue-next';

/** Shows that a list only has the entries the search in the top bar asked for. */
defineProps<{ text: string }>();
const emit = defineEmits<{ (e: 'clear'): void }>();
const { t } = useI18n();
</script>

<template>
  <button type="button" class="mz-btn mz-btn-sm filter-chip" :title="t('search.clear')" @click="emit('clear')">
    <Search :size="13" /><span>{{ t('search.only', { query: text }) }}</span><X :size="13" />
  </button>
</template>

<style scoped>
.filter-chip { max-width: 100%; border-color: var(--mz-accent-border); background: var(--mz-accent-soft); }
.filter-chip span { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.filter-chip svg { flex: none; }
</style>
