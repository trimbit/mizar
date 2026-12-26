<script setup lang="ts">
import { useI18n } from 'vue-i18n';
import { RefreshCw } from 'lucide-vue-next';
import MizarLogo from '../components/MizarLogo.vue';

defineProps<{
  isNative: boolean;
  checking: boolean;
  detail: string;
}>();

const emit = defineEmits<{ (e: 'retry'): void }>();
const { t } = useI18n();
</script>

<template>
  <main class="mz-auth-page unreachable">
    <MizarLogo :size="56" />
    <h1>{{ t('auth.unreachableTitle') }}</h1>
    <p>{{ isNative ? t('auth.unreachableNative') : t('auth.unreachableBrowser') }}</p>
    <p v-if="detail" class="mz-hint detail">{{ detail }}</p>
    <button type="button" class="mz-btn mz-btn-primary" :disabled="checking" @click="emit('retry')">
      <RefreshCw :size="15" :class="{ 'mz-spin': checking }" />
      {{ checking ? t('auth.retrying') : t('auth.retryNow') }}
    </button>
    <p class="mz-hint" role="status">{{ t('auth.autoRetry') }}</p>
  </main>
</template>

<style scoped>
.unreachable { gap: 12px; text-align: center; }
h1 { margin: 6px 0 0; font-size: var(--mz-font-hero); font-weight: 600; }
p { margin: 0; max-width: 440px; font-size: var(--mz-font-body); line-height: 1.55; color: var(--mz-text-secondary); }
.detail { overflow-wrap: anywhere; }
</style>
