<script setup lang="ts">
import { ref } from 'vue';
import { useI18n } from 'vue-i18n';
import { Camera, Download, History, Upload, X } from 'lucide-vue-next';
import type { ConfigSchema } from '../lib/configSchema';
import { makeBackup, readBackup, type ConfigBackup } from '../lib/configTools';
import { mizarBridge } from '../lib/mizarBridge';

const props = defineProps<{ schema: ConfigSchema; values: Record<string, unknown> }>();
const emit = defineEmits<{
  (e: 'restore', settings: Record<string, string>): void;
  (e: 'toast', payload: { tone: 'ok' | 'danger' | 'info'; message: string }): void;
}>();
const { t, locale } = useI18n();
const dialog = ref<HTMLDialogElement>();
const file = ref<HTMLInputElement>();
const snapshots = ref<ConfigBackup[]>([]);
const key = ['mizar', 'settings', 'snapshots', 'v1'].join('.');
const error = ref('');
const done = ref('');
const busy = ref(false);
function open() {
  error.value = '';
  done.value = '';
  try {
    const saved = JSON.parse(localStorage.getItem(key) || '[]');
    snapshots.value = Array.isArray(saved) ? saved.filter(s => Number.isFinite(s?.createdAt)).slice(0, 5) : [];
  } catch { snapshots.value = []; }
  dialog.value?.showModal();
}
function restore(value: unknown) {
  try {
    const settings = readBackup(props.schema, value);
    emit('restore', settings);
    dialog.value?.close();
  } catch { error.value = t('prefs.invalidBackup'); }
}
async function load() {
  const selected = file.value?.files?.[0];
  if (!selected || !file.value) return;
  file.value.value = '';
  try {
    if (selected.size > 256 * 1024) throw new Error('size');
    restore(JSON.parse(await selected.text()));
  } catch { error.value = t('prefs.invalidBackup'); }
}
async function save(local: boolean) {
  error.value = '';
  done.value = '';
  busy.value = true;
  try {
    const backup = makeBackup(props.schema, props.values);
    if (local) {
      const next = [backup, ...snapshots.value].slice(0, 5);
      localStorage.setItem(key, JSON.stringify(next));
      snapshots.value = next;
      done.value = t('prefs.backupDone');
      emit('toast', { tone: 'ok', message: done.value });
    } else {
      await mizarBridge.exportDiagnostics(backup, 'mizar-settings-' + new Date().toISOString().slice(0, 10) + '.json');
    }
  } catch {
    error.value = t('prefs.backupFailed');
  } finally {
    busy.value = false;
  }
}
</script>

<template>
  <button class="mz-btn mz-btn-sm" @click="open"><History :size="14" />{{ t('prefs.backup') }}</button>
  <dialog ref="dialog" class="mz-sheet" aria-labelledby="backup-title">
    <div class="mz-card-head">
      <h3 id="backup-title" class="mz-card-title">{{ t('prefs.backup') }}</h3>
      <button class="mz-btn mz-btn-icon mz-btn-ghost" :aria-label="t('common.close')" @click="dialog?.close()"><X :size="16" /></button>
    </div>
    <p class="mz-hint">{{ t('prefs.backupInfo') }}</p>
    <div class="mz-row" style="flex-wrap:wrap">
      <button class="mz-btn mz-btn-sm mz-btn-primary" :disabled="busy" @click="save(true)"><Camera :size="14" />{{ t('prefs.snapshot') }}</button>
      <button class="mz-btn mz-btn-sm" :disabled="busy" @click="save(false)"><Download :size="14" />{{ t('prefs.download') }}</button>
      <button class="mz-btn mz-btn-sm" :disabled="busy" @click="file?.click()"><Upload :size="14" />{{ t('prefs.upload') }}</button>
      <input ref="file" type="file" hidden accept=".json,application/json" @change="load" />
    </div>
    <p v-if="error" class="mz-alert danger" role="alert">{{ error }}</p>
    <p v-else-if="done" class="mz-alert ok">{{ done }}</p>
    <p v-if="!snapshots.length" class="mz-empty">{{ t('prefs.noSnapshots') }}</p>
    <div v-for="backup in snapshots" :key="backup.createdAt" class="mz-form-row">
      <span>{{ new Date(backup.createdAt).toLocaleString(locale) }}</span>
      <button class="mz-btn mz-btn-sm" @click="restore(backup)">{{ t('prefs.restore') }}</button>
    </div>
  </dialog>
</template>
