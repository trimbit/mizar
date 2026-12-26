<script setup lang="ts">
import { computed, nextTick, onMounted, ref } from 'vue';
import { useI18n } from 'vue-i18n';
import { Check, FolderOpen, Search, Terminal, X } from 'lucide-vue-next';
import { api, type InstalledApp, type StreamApp } from '../lib/api';
import { opensApp } from '../lib/appCommand';
import { errorText } from '../lib/errorText';
import HostImage from './HostImage.vue';

/** Lists what is installed on the Mac. One click adds an application, so nobody has to know its path. */
const props = defineProps<{ apps: StreamApp[]; isNative: boolean; busy: string }>();
const emit = defineEmits<{ add: [app: InstalledApp]; browse: []; custom: []; close: [] }>();

const { t } = useI18n();
const installed = ref<InstalledApp[]>([]);
const loading = ref(true);
const error = ref('');
const query = ref('');
const search = ref<HTMLInputElement>();

const found = computed(() => {
  const words = query.value.trim().toLowerCase();
  // The file name is often the English one.
  return installed.value.filter((app) => !words || `${app.name} ${app.path.split('/').pop()}`.toLowerCase().includes(words));
});
const isAdded = (app: InstalledApp) => props.apps.some((entry) => opensApp(entry, app.path));

async function load() {
  loading.value = true;
  error.value = '';
  try {
    installed.value = await api.getInstalledApps();
  } catch (err) {
    error.value = errorText(err, t);
  } finally {
    loading.value = false;
  }
}
onMounted(() => {
  void load();
  void nextTick(() => search.value?.focus());
});
</script>

<template>
  <div class="mz-modal-backdrop" role="dialog" aria-modal="true" :aria-label="t('apps.addApp')" @click.self="emit('close')">
    <div class="mz-modal mz-modal-lg add-app">
      <div class="mz-row-between">
        <div class="mz-form-row-meta">
          <h3 class="mz-modal-title">{{ t('apps.addApp') }}</h3>
          <span class="mz-hint">{{ t('apps.installedHint') }}</span>
        </div>
        <button type="button" class="mz-btn mz-btn-ghost mz-btn-icon" :title="t('common.close')" @click="emit('close')"><X :size="18" /></button>
      </div>

      <label class="add-app-search">
        <Search :size="15" />
        <input ref="search" v-model="query" type="search" class="mz-input" :placeholder="t('apps.searchInstalled')" :aria-label="t('apps.searchInstalled')" />
      </label>

      <div class="add-app-list">
        <div v-if="error" class="mz-empty" role="alert">
          {{ error }}
          <button type="button" class="mz-btn mz-btn-sm" @click="load">{{ t('common.retry') }}</button>
        </div>
        <div v-else-if="!found.length" class="mz-empty">{{ t(loading ? 'common.loading' : 'apps.noInstalled') }}</div>
        <button v-for="app in found" v-else :key="app.path" type="button" class="add-app-item" :title="app.path"
          :disabled="!!busy || isAdded(app)" @click="emit('add', app)">
          <HostImage :src="api.installedAppIcon(app.path)" alt="" width="36" height="36" />
          <span class="mz-truncate">{{ app.name }}</span>
          <span v-if="busy === app.path" class="mz-hint">{{ t('apps.adding') }}</span>
          <span v-else-if="isAdded(app)" class="mz-hint added"><Check :size="13" />{{ t('apps.added') }}</span>
        </button>
      </div>

      <div class="mz-row-between add-app-foot">
        <div class="mz-row">
          <button v-if="isNative" type="button" class="mz-btn mz-btn-sm" :disabled="!!busy" @click="emit('browse')">
            <FolderOpen :size="14" /> {{ t('apps.otherLocation') }}
          </button>
          <button type="button" class="mz-btn mz-btn-sm" :disabled="!!busy" @click="emit('custom')">
            <Terminal :size="14" /> {{ t('apps.customCommand') }}
          </button>
        </div>
        <button type="button" class="mz-btn mz-btn-primary mz-btn-sm" @click="emit('close')">{{ t('apps.done') }}</button>
      </div>
    </div>
  </div>
</template>

<style scoped>
.add-app { height: min(640px, 90vh); overflow: hidden; }
.add-app-search { position: relative; display: block; }
.add-app-search > svg { position: absolute; left: 11px; top: 50%; transform: translateY(-50%); color: var(--mz-text-muted); }
.add-app-search > .mz-input { width: 100%; padding-left: 34px; }
.add-app-list { flex: 1; min-height: 0; overflow-y: auto; display: grid; align-content: start; gap: 4px; grid-template-columns: repeat(auto-fill, minmax(min(100%, 210px), 1fr)); }
.add-app-list > .mz-empty { grid-column: 1 / -1; }
.add-app-item { min-width: 0; display: flex; align-items: center; gap: 10px; padding: 8px 10px; border: 0; border-radius: var(--mz-radius-md); background: none; color: var(--mz-text); font: inherit; text-align: left; cursor: pointer; }
.add-app-item:hover:not(:disabled) { background: var(--mz-accent-soft); }
.add-app-item:focus-visible { outline: 2px solid var(--mz-accent); outline-offset: -2px; }
.add-app-item:disabled { cursor: default; }
.add-app-item > img { flex-shrink: 0; }
.add-app-item > .mz-truncate { flex: 1; min-width: 0; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.add-app-item > .mz-hint { display: inline-flex; align-items: center; gap: 3px; flex-shrink: 0; }
.add-app-item > .added { color: var(--mz-ok-text); }
.add-app-foot { flex-wrap: wrap; }
</style>
