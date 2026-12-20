<script setup lang="ts">
import { computed, onBeforeUnmount, onMounted, ref } from 'vue';
import { useI18n } from 'vue-i18n';
import {
  Edit3,
  FolderOpen,
  FileCode2,
  ImagePlus,
  Layers,
  Plus,
  RefreshCw,
  Search,
  Square,
  Terminal,
  Trash2,
  X,
} from 'lucide-vue-next';
import ConfirmModal from '../components/ConfirmModal.vue';
import ToggleSwitch from '../components/ToggleSwitch.vue';
import { api, type StreamApp } from '../lib/api';
import { mizarBridge } from '../lib/mizarBridge';

const props = defineProps<{
  isNative: boolean;
}>();

const emit = defineEmits<{
  (e: 'toast', payload: { tone: 'ok' | 'danger' | 'info'; message: string }): void;
}>();

const { t } = useI18n();
const apps = ref<StreamApp[]>([]);
const etag = ref<string | null>(null);
const query = ref('');
const loading = ref(true);
const failedCovers = ref<Record<number, boolean>>({});

const editorOpen = ref(false);
const editingIndex = ref(-1);
const form = ref<StreamApp>({
  name: '',
  output: '',
  cmd: '',
  'working-dir': '',
  'image-path': '',
  'exclude-global-prep-cmd': false,
  'auto-detach': true,
  'wait-all': true,
  'exit-timeout': 5,
  'prep-cmd': [],
  detached: [],
});
const saving = ref(false);
const uploadingCover = ref(false);
const coverInput = ref<HTMLInputElement | null>(null);

const deleteTarget = ref<{ index: number; name: string } | null>(null);
const confirmCloseApp = ref(false);
const busyModal = ref(false);

const filteredApps = computed(() => {
  const q = query.value.trim().toLowerCase();
  return apps.value
    .map((app, index) => ({ app, index }))
    .filter(({ app }) => {
      if (!q) return true;
      return (
        String(app.name || '').toLowerCase().includes(q) ||
        String(app.cmd || '').toLowerCase().includes(q) ||
        String(app.output || '').toLowerCase().includes(q)
      );
    });
});

async function loadApps() {
  loading.value = true;
  failedCovers.value = {};
  try {
    const res = await api.getApps();
    apps.value = res.apps;
    etag.value = res.etag;
  } catch (err) {
    emit('toast', { tone: 'danger', message: err instanceof Error ? err.message : t('common.unknownError') });
  } finally {
    loading.value = false;
  }
}

function openAdd() {
  editingIndex.value = -1;
  form.value = {
    name: '',
    output: '',
    cmd: '',
    'working-dir': '',
    'image-path': '',
    'exclude-global-prep-cmd': false,
    'auto-detach': true,
    'wait-all': true,
    'exit-timeout': 5,
    'prep-cmd': [],
    detached: [],
  };
  editorOpen.value = true;
}

function openEdit(index: number) {
  const source = apps.value[index];
  if (!source) return;
  editingIndex.value = index;
  const copy = JSON.parse(JSON.stringify(source)) as StreamApp;
  copy.output ??= '';
  copy.cmd ??= '';
  copy['working-dir'] ??= '';
  copy['image-path'] ??= '';
  copy['exclude-global-prep-cmd'] ??= false;
  copy['auto-detach'] ??= true;
  copy['wait-all'] ??= true;
  copy['exit-timeout'] ??= 5;
  copy['prep-cmd'] = Array.isArray(copy['prep-cmd']) ? copy['prep-cmd'] : [];
  copy.detached = Array.isArray(copy.detached) ? copy.detached : [];
  form.value = copy;
  editorOpen.value = true;
}

async function pickCmdFile() {
  const picked = await mizarBridge.pickFile({ title: t('apps.cmd') });
  if (picked) form.value.cmd = picked.includes(' ') ? `"${picked}"` : picked;
}

async function pickWorkingDir() {
  const picked = await mizarBridge.pickDirectory({ title: t('apps.workingDir') });
  if (picked) form.value['working-dir'] = picked;
}

async function pickCoverFile() {
  const picked = await mizarBridge.pickFile({
    title: t('apps.imagePath'),
    allowedExtensions: ['png'],
    allowedTypes: ['public.png'],
  });
  if (picked) form.value['image-path'] = picked;
}

function triggerPngUpload() {
  coverInput.value?.click();
}

async function handleCoverUpload(event: Event) {
  const input = event.target as HTMLInputElement;
  const file = input.files?.[0];
  input.value = '';
  if (!file) return;
  if (file.type !== 'image/png' || file.size > 10 * 1024 * 1024) {
    emit('toast', { tone: 'danger', message: t('apps.coverInvalid') });
    return;
  }
  uploadingCover.value = true;
  try {
    const buffer = await file.arrayBuffer();
    const bytes = new Uint8Array(buffer);
    let binary = '';
    for (let i = 0; i < bytes.length; i++) binary += String.fromCharCode(bytes[i]);
    const base64 = btoa(binary);
    const key = `mizar_${Date.now()}_${(form.value.name || 'app').replace(/[^a-zA-Z0-9]/g, '').slice(0, 16) || 'app'}`;
    const res = await api.uploadCover({ key, data: base64 });
    if (res?.path) {
      form.value['image-path'] = res.path;
      emit('toast', { tone: 'ok', message: t('apps.coverUploaded') });
    }
  } catch (err) {
    emit('toast', { tone: 'danger', message: err instanceof Error ? err.message : t('common.unknownError') });
  } finally {
    uploadingCover.value = false;
  }
}

function addPrepCmd() {
  if (!form.value['prep-cmd']) form.value['prep-cmd'] = [];
  form.value['prep-cmd'].push({ do: '', undo: '' });
}

function addDetached() {
  if (!form.value.detached) form.value.detached = [];
  form.value.detached.push('');
}

async function saveApp() {
  const name = String(form.value.name || '').trim();
  if (!name) {
    emit('toast', { tone: 'danger', message: t('apps.nameRequired') });
    return;
  }
  const payload: StreamApp = {
    ...form.value,
    name,
    index: editingIndex.value,
  };
  const img = String(payload['image-path'] || '').trim().replace(/"/g, '');
  if (!img) delete payload['image-path'];
  else payload['image-path'] = img;

  saving.value = true;
  try {
    const res = await api.saveApp(payload, etag.value);
    if (!res?.status) {
      emit('toast', { tone: 'danger', message: res?.error || t('common.unknownError') });
      return;
    }
    editorOpen.value = false;
    emit('toast', { tone: 'ok', message: t('apps.savedToast') });
    await loadApps();
  } catch (err) {
    emit('toast', { tone: 'danger', message: err instanceof Error ? err.message : t('common.unknownError') });
  } finally {
    saving.value = false;
  }
}

async function confirmDelete() {
  if (!deleteTarget.value) return;
  busyModal.value = true;
  try {
    await api.deleteApp(deleteTarget.value.index, etag.value);
    deleteTarget.value = null;
    emit('toast', { tone: 'ok', message: t('apps.deletedToast') });
    await loadApps();
  } catch (err) {
    emit('toast', { tone: 'danger', message: err instanceof Error ? err.message : t('common.unknownError') });
  } finally {
    busyModal.value = false;
  }
}

async function runCloseRunning() {
  busyModal.value = true;
  try {
    await api.closeApp();
    confirmCloseApp.value = false;
    emit('toast', { tone: 'ok', message: t('apps.closedToast') });
  } catch (err) {
    emit('toast', { tone: 'danger', message: err instanceof Error ? err.message : t('common.unknownError') });
  } finally {
    busyModal.value = false;
  }
}

function onKeydown(event: KeyboardEvent) {
  if (event.key === 'Escape' && editorOpen.value && !saving.value) {
    event.preventDefault();
    editorOpen.value = false;
  }
}

onMounted(() => {
  loadApps();
  window.addEventListener('keydown', onKeydown);
});

onBeforeUnmount(() => {
  window.removeEventListener('keydown', onKeydown);
});
</script>

<template>
  <div class="mz-stack">
    <section class="mz-card mz-card-tight">
      <div class="mz-row-between">
        <div class="mz-input-group" style="flex: 1; min-width: 220px; max-width: 420px;">
          <Search :size="15" style="color: var(--mz-text-muted); flex-shrink: 0;" />
          <input v-model="query" class="mz-input" :placeholder="t('apps.searchPlaceholder')" />
        </div>
        <div class="mz-row">
          <button type="button" class="mz-btn mz-btn-sm" @click="loadApps">
            <RefreshCw :size="14" :class="{ 'mz-spin': loading }" />
            {{ t('common.refresh') }}
          </button>
          <button type="button" class="mz-btn mz-btn-danger mz-btn-sm" @click="confirmCloseApp = true">
            <Square :size="13" />
            {{ t('apps.closeRunning') }}
          </button>
          <button type="button" class="mz-btn mz-btn-primary mz-btn-sm" @click="openAdd">
            <Plus :size="15" />
            {{ t('apps.addApp') }}
          </button>
        </div>
      </div>
    </section>

    <div v-if="filteredApps.length === 0 && !loading" class="mz-card mz-empty">
      <Layers :size="30" />
      <span>{{ t('apps.empty') }}</span>
    </div>

    <div v-else class="mz-grid-auto">
      <article v-for="{ app, index } in filteredApps" :key="`${app.name}-${index}`" class="mz-app-card">
        <div class="mz-app-poster">
          <img
            v-if="app['image-path'] && !failedCovers[index]"
            :src="`/api/covers/${index}`"
            :alt="app.name"
            @error="failedCovers[index] = true"
          />
          <div v-else class="mz-app-poster-fallback">
            {{ String(app.name || '?').charAt(0).toUpperCase() }}
          </div>
        </div>

        <div class="mz-app-body">
          <div style="font-weight: 640; font-size: 14.5px;">{{ app.name }}</div>
          <div v-if="app.cmd" class="mz-hint mono mz-truncate">
            <Terminal :size="12" style="vertical-align: -1px; margin-right: 4px;" />
            {{ app.cmd }}
          </div>
          <div v-else class="mz-hint">{{ t('apps.cmdHint') }}</div>

          <div class="mz-row" style="margin-top: auto; padding-top: 10px;">
            <button type="button" class="mz-btn mz-btn-sm" style="flex: 1;" @click="openEdit(index)">
              <Edit3 :size="13" />
              {{ t('common.edit') }}
            </button>
            <button
              type="button"
              class="mz-btn mz-btn-danger mz-btn-sm mz-btn-icon"
              :title="t('common.delete')"
              @click="deleteTarget = { index, name: app.name }"
            >
              <Trash2 :size="14" />
            </button>
          </div>
        </div>
      </article>
    </div>

    <!-- Add/Edit Modal -->
    <Teleport to="body">
      <Transition name="mz-fade">
        <div v-if="editorOpen" class="mz-modal-backdrop" role="dialog" aria-modal="true" @click.self="editorOpen = false">
          <div class="mz-modal mz-modal-lg">
            <div class="mz-row-between">
              <h3 style="margin: 0; font-size: 17px; font-weight: 650;">
                {{ editingIndex === -1 ? t('apps.addApp') : t('apps.editApp') }}
              </h3>
              <button type="button" class="mz-btn mz-btn-ghost mz-btn-icon" @click="editorOpen = false">
                <X :size="18" />
              </button>
            </div>

            <form class="mz-stack" style="gap: 14px;" @submit.prevent="saveApp">
              <div class="mz-grid-2">
                <div class="mz-field">
                  <label class="mz-label" for="app-name">{{ t('apps.name') }}</label>
                  <input id="app-name" v-model="form.name" class="mz-input" required />
                </div>
                <div class="mz-field">
                  <label class="mz-label" for="app-output">{{ t('apps.output') }}</label>
                  <input id="app-output" v-model="form.output" class="mz-input mono" />
                </div>
              </div>

              <div class="mz-field">
                <label class="mz-label" for="app-cmd">{{ t('apps.cmd') }}</label>
                <div class="mz-input-group">
                  <input id="app-cmd" v-model="form.cmd" class="mz-input mono" />
                  <button v-if="isNative" type="button" class="mz-btn mz-btn-sm" @click="pickCmdFile">
                    <FileCode2 :size="14" />
                    {{ t('common.browseFile') }}
                  </button>
                </div>
                <span class="mz-hint">{{ t('apps.cmdHint') }}</span>
              </div>

              <div class="mz-field">
                <label class="mz-label" for="app-wd">{{ t('apps.workingDir') }}</label>
                <div class="mz-input-group">
                  <input id="app-wd" v-model="form['working-dir']" class="mz-input mono" />
                  <button v-if="isNative" type="button" class="mz-btn mz-btn-sm" @click="pickWorkingDir">
                    <FolderOpen :size="14" />
                    {{ t('common.browseDir') }}
                  </button>
                </div>
              </div>

              <div class="mz-field">
                <label class="mz-label" for="app-cover">{{ t('apps.imagePath') }}</label>
                <div class="mz-input-group">
                  <input id="app-cover" v-model="form['image-path']" class="mz-input mono" />
                  <button v-if="isNative" type="button" class="mz-btn mz-btn-sm" @click="pickCoverFile">
                    <FolderOpen :size="14" />
                    {{ t('common.browseFile') }}
                  </button>
                  <button type="button" class="mz-btn mz-btn-sm" :disabled="uploadingCover" @click="triggerPngUpload">
                    <ImagePlus :size="14" />
                    {{ uploadingCover ? t('apps.uploadingCover') : t('apps.uploadPng') }}
                  </button>
                  <input ref="coverInput" type="file" accept="image/png" class="sr-only" @change="handleCoverUpload" />
                </div>
                <span class="mz-hint">{{ t('apps.coverHint') }}</span>
              </div>

              <div class="mz-card mz-card-tight" style="background: var(--mz-surface-subtle);">
                <div class="mz-form-row">
                  <div class="mz-form-row-meta"><span class="mz-label">{{ t('apps.autoDetach') }}</span></div>
                  <ToggleSwitch v-model="form['auto-detach']!" />
                </div>
                <div class="mz-form-row">
                  <div class="mz-form-row-meta"><span class="mz-label">{{ t('apps.waitAll') }}</span></div>
                  <ToggleSwitch v-model="form['wait-all']!" />
                </div>
                <div class="mz-form-row">
                  <div class="mz-form-row-meta"><span class="mz-label">{{ t('apps.excludeGlobalPrep') }}</span></div>
                  <ToggleSwitch v-model="form['exclude-global-prep-cmd']!" />
                </div>
                <div class="mz-form-row">
                  <div class="mz-form-row-meta"><span class="mz-label">{{ t('apps.exitTimeout') }}</span></div>
                  <input v-model.number="form['exit-timeout']" type="number" min="0" class="mz-input tabular" style="width: 110px;" />
                </div>
              </div>

              <!-- Prep Cmds -->
              <div class="mz-field">
                <div class="mz-row-between">
                  <label class="mz-label">{{ t('apps.prepCmds') }}</label>
                  <button type="button" class="mz-btn mz-btn-sm" @click="addPrepCmd">
                    <Plus :size="13" />
                    {{ t('apps.addPrep') }}
                  </button>
                </div>
                <div v-for="(pair, idx) in form['prep-cmd']" :key="idx" class="mz-row" style="gap: 8px;">
                  <input v-model="pair.do" class="mz-input mono" style="flex: 1; min-width: 140px;" :placeholder="t('apps.doCmd')" />
                  <input v-model="pair.undo" class="mz-input mono" style="flex: 1; min-width: 140px;" :placeholder="t('apps.undoCmd')" />
                  <button type="button" class="mz-btn mz-btn-danger mz-btn-sm mz-btn-icon" @click="form['prep-cmd']?.splice(idx, 1)">
                    <Trash2 :size="14" />
                  </button>
                </div>
              </div>

              <!-- Detached Cmds -->
              <div class="mz-field">
                <div class="mz-row-between">
                  <label class="mz-label">{{ t('apps.detachedCmds') }}</label>
                  <button type="button" class="mz-btn mz-btn-sm" @click="addDetached">
                    <Plus :size="13" />
                    {{ t('apps.addDetached') }}
                  </button>
                </div>
                <div v-for="(_, idx) in form.detached" :key="idx" class="mz-input-group">
                  <input v-model="form.detached![idx]" class="mz-input mono" />
                  <button type="button" class="mz-btn mz-btn-danger mz-btn-sm mz-btn-icon" @click="form.detached?.splice(idx, 1)">
                    <Trash2 :size="14" />
                  </button>
                </div>
              </div>

              <div class="mz-row" style="justify-content: flex-end; padding-top: 4px;">
                <button type="button" class="mz-btn" :disabled="saving" @click="editorOpen = false">{{ t('common.cancel') }}</button>
                <button type="submit" class="mz-btn mz-btn-primary" :disabled="saving">
                  {{ saving ? t('common.saving') : t('common.save') }}
                </button>
              </div>
            </form>
          </div>
        </div>
      </Transition>
    </Teleport>

    <ConfirmModal
      :open="Boolean(deleteTarget)"
      :title="t('apps.deleteConfirmTitle')"
      :body="t('apps.deleteConfirmBody', { name: deleteTarget?.name || '' })"
      :confirm-label="t('common.delete')"
      :busy="busyModal"
      danger
      @confirm="confirmDelete"
      @cancel="deleteTarget = null"
    />

    <ConfirmModal
      :open="confirmCloseApp"
      :title="t('apps.closeRunningConfirmTitle')"
      :body="t('apps.closeRunningConfirmBody')"
      :confirm-label="t('apps.closeRunning')"
      :busy="busyModal"
      danger
      @confirm="runCloseRunning"
      @cancel="confirmCloseApp = false"
    />
  </div>
</template>

<style scoped>
.mz-app-card {
  background: var(--mz-surface);
  border: 1px solid var(--mz-border);
  border-radius: var(--mz-radius-lg);
  overflow: hidden;
  display: flex;
  flex-direction: column;
  box-shadow: var(--mz-shadow-xs);
  transition: transform 150ms var(--mz-ease), box-shadow 150ms var(--mz-ease);
}

.mz-app-card:hover {
  transform: translateY(-2px);
  box-shadow: var(--mz-shadow-sm);
}

.mz-app-poster {
  height: 148px;
  background: linear-gradient(135deg, #101b3d, #154d7a);
  display: flex;
  align-items: center;
  justify-content: center;
  overflow: hidden;
}

.mz-app-poster img {
  width: 100%;
  height: 100%;
  object-fit: cover;
}

.mz-app-poster-fallback {
  font-size: 40px;
  font-weight: 700;
  color: rgba(241, 248, 255, 0.9);
  letter-spacing: -0.04em;
}

.mz-app-body {
  padding: 14px;
  display: flex;
  flex-direction: column;
  gap: 5px;
  flex: 1;
}

.mz-truncate {
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}
</style>
