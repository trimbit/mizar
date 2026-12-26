<script setup lang="ts">
import { computed, onBeforeUnmount, onMounted, ref, watch } from 'vue';
import { useI18n } from 'vue-i18n';
import { Copy, ExternalLink, QrCode, X } from 'lucide-vue-next';
import type { HostEndpoint } from '../lib/api';
import { qrToSvgData } from '../lib/qr';
import { buildMoonlightUrl } from '../lib/validators';

const props = defineProps<{
  open: boolean;
  endpoints: HostEndpoint[];
  initialUrl?: string;
  isNative?: boolean;
}>();

const emit = defineEmits<{
  (e: 'close'): void;
  (e: 'copy', text: string): void;
  (e: 'open-external', url: string): void;
  (e: 'open-native-qr', url: string): void;
}>();

const { t } = useI18n();
const selectedIndex = ref(0);
const mode = ref<'play' | 'admin' | 'moonlight'>('play');

function onKeydown(event: KeyboardEvent) {
  if (event.key === 'Escape' && props.open) {
    event.preventDefault();
    emit('close');
  }
}

onMounted(() => window.addEventListener('keydown', onKeydown));
onBeforeUnmount(() => window.removeEventListener('keydown', onKeydown));

watch(
  () => props.open,
  (isOpen) => {
    if (!isOpen) return;
    if (props.initialUrl) {
      const idx = props.endpoints.findIndex((ep) => ep.playUrl === props.initialUrl || ep.adminUrl === props.initialUrl);
      if (idx >= 0) {
        selectedIndex.value = idx;
        mode.value = props.endpoints[idx].adminUrl === props.initialUrl ? 'admin' : 'play';
        return;
      }
    }
    const primaryIdx = props.endpoints.findIndex((ep) => ep.isPrimary);
    selectedIndex.value = primaryIdx >= 0 ? primaryIdx : 0;
  },
);

const activeEndpoint = computed(() => props.endpoints[selectedIndex.value] || props.endpoints[0] || null);

const targetUrl = computed(() => {
  if (activeEndpoint.value) {
    if (mode.value === 'admin') return activeEndpoint.value.adminUrl;
    if (mode.value === 'moonlight') return buildMoonlightUrl(activeEndpoint.value.address);
    return activeEndpoint.value.playUrl;
  }
  if (props.initialUrl) return props.initialUrl;
  return typeof window !== 'undefined' ? `${window.location.origin}/play` : 'https://127.0.0.1:47990/play';
});

const qrSvg = computed(() => {
  try {
    return qrToSvgData(targetUrl.value, 4);
  } catch (_) {
    return null;
  }
});
</script>

<template>
  <Teleport to="body">
    <Transition name="mz-fade">
      <div v-if="open" class="mz-modal-backdrop" role="dialog" aria-modal="true" @click.self="emit('close')">
        <div class="mz-modal" style="max-width: 440px;">
          <div class="mz-row-between">
            <div>
              <h3 style="margin: 0; font-size: var(--mz-font-display); font-weight: 600;">{{ t('qr.title') }}</h3>
              <p class="mz-card-sub">{{ t('qr.subtitle') }}</p>
            </div>
            <button type="button" class="mz-btn mz-btn-ghost mz-btn-icon" :aria-label="t('common.close')" @click="emit('close')">
              <X :size="18" />
            </button>
          </div>

          <div class="mz-seg" style="width: 100%; justify-content: space-between;">
            <button type="button" class="mz-seg-btn" style="flex: 1; justify-content: center;" :class="{ active: mode === 'play' }" @click="mode = 'play'">
              {{ t('qr.tabPlay') }}
            </button>
            <button type="button" class="mz-seg-btn" style="flex: 1; justify-content: center;" :class="{ active: mode === 'admin' }" @click="mode = 'admin'">
              {{ t('qr.tabAdmin') }}
            </button>
            <button type="button" class="mz-seg-btn" style="flex: 1; justify-content: center;" :class="{ active: mode === 'moonlight' }" @click="mode = 'moonlight'">
              {{ t('qr.tabMoonlight') }}
            </button>
          </div>

          <div v-if="endpoints.length > 1" class="mz-field">
            <label class="mz-label">{{ t('qr.selectEndpoint') }}</label>
            <select v-model="selectedIndex" class="mz-select">
              <option v-for="(ep, idx) in endpoints" :key="ep.address + idx" :value="idx">
                {{ ep.name }} — {{ ep.address }}
              </option>
            </select>
          </div>

          <div class="mz-qr-frame">
            <svg
              v-if="qrSvg"
              :viewBox="qrSvg.viewBox"
              width="216"
              height="216"
              role="img"
              :aria-label="targetUrl"
              shape-rendering="crispEdges"
            >
              <rect width="100%" height="100%" fill="#ffffff" />
              <path :d="qrSvg.path" fill="#0f172a" />
            </svg>
            <div v-else class="mz-empty" style="padding: 40px 12px;">
              <QrCode :size="28" />
            </div>
          </div>

          <div class="mono" style="font-size: var(--mz-font-note); color: var(--mz-text-secondary); word-break: break-all; text-align: center; padding: 6px 10px; border-radius: 8px; background: var(--mz-surface-subtle); border: 1px solid var(--mz-border);">
            {{ targetUrl }}
          </div>

          <div class="mz-row" style="justify-content: center;">
            <button type="button" class="mz-btn mz-btn-primary" @click="emit('copy', targetUrl)">
              <Copy :size="15" />
              {{ t('common.copy') }}
            </button>
            <button v-if="mode !== 'moonlight'" type="button" class="mz-btn" @click="emit('open-external', targetUrl)">
              <ExternalLink :size="15" />
              {{ t('qr.openInBrowser') }}
            </button>
            <button v-if="isNative" type="button" class="mz-btn" @click="emit('open-native-qr', targetUrl)">
              <QrCode :size="15" />
              {{ t('qr.openNative') }}
            </button>
          </div>
        </div>
      </div>
    </Transition>
  </Teleport>
</template>

<style scoped>
.mz-qr-frame {
  display: flex;
  align-items: center;
  justify-content: center;
  padding: 16px;
  border-radius: 14px;
  background: #ffffff;
  border: 1px solid var(--mz-border-strong);
  margin: 0 auto;
  box-shadow: var(--mz-shadow-sm);
}
</style>
