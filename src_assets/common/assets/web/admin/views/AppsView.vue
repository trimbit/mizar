<script setup lang="ts">
import { computed, onBeforeUnmount, onMounted, ref } from 'vue';
import { useI18n } from 'vue-i18n';
import {
  ArrowDown, ArrowUp, Copy, Grid2X2, GripVertical, List, Monitor, Play, RotateCw,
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
import { api, ApiError, type ServerStatus, type StreamApp } from '../lib/api';
import { createDraftGuard } from '../lib/draftGuard';
import { mizarBridge } from '../lib/mizarBridge';

const props = defineProps<{
  isNative: boolean;
  status?: ServerStatus | null;
}>();

const emit = defineEmits<{
  (e: 'refresh'): void;
  (e: 'toast', payload: { tone: 'ok' | 'danger' | 'info'; message: string }): void;
}>();

const { t } = useI18n();
const apps = ref<StreamApp[]>([]);
const etag = ref<string | null>(null);
const query = ref('');
const loading = ref(true);
const loadFailed = ref(false);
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
const editorGuard = createDraftGuard({
  read: () => form.value,
  close: () => { editorOpen.value = false; },
  locked: () => saving.value || uploadingCover.value,
});
const coverInput = ref<HTMLInputElement | null>(null);

const deleteTarget = ref<{ index: number; name: string } | null>(null);
const closeTarget = ref<{ id: string; name: string } | null>(null);
const launchTarget = ref<{ index: number; id: string; restart: boolean; name: string; etag: string } | null>(null);
const appIds = ref<string[]>([]);
const listLayout = ref(localStorage.getItem('mizar.apps.layout') === 'list');
const dragging = ref<number | null>(null);
const reordering = ref(false);
const catalogBusy = computed(() => loading.value || loadFailed.value || reordering.value);
const canOrder = computed(() => !!etag.value && !catalogBusy.value && !query.value.trim());
const running = computed(() => {
  const id = props.status?.runningAppId;
  return id ? { id, name: props.status?.runningAppName || apps.value[appIds.value.indexOf(id)]?.name || id } : null;
});
function isRunning(index: number) {
  return !!running.value && running.value.id === appIds.value[index];
}
function canLaunch(index: number) {
  return !!props.status && !props.status.activeSessions.length && !!appIds.value[index] &&
    !!etag.value && !catalogBusy.value && (!running.value || isRunning(index));
}
function selectLayout(list: boolean) {
  listLayout.value = list;
  localStorage.setItem('mizar.apps.layout', list ? 'list' : 'grid');
}
function duplicate(index: number) {
  openEdit(index);
  editingIndex.value = -1;
  form.value.name = t('apps.copyName', { name: form.value.name });
  editorGuard.begin();
}
function requestLaunch(index: number) {
  if (!canLaunch(index) || !etag.value) return;
  launchTarget.value = { index, id: appIds.value[index], name: apps.value[index].name, restart: isRunning(index), etag: etag.value };
}
async function catalogError(error: unknown) {
  if (error instanceof ApiError && [409, 412].includes(error.status)) {
    emit('toast', { tone: 'danger', message: t(error.status === 409 ? 'apps.busy' : 'apps.changed') });
    await loadApps();
    emit('refresh');
  } else {
    emit('toast', { tone: 'danger', message: error instanceof Error ? error.message : t('common.unknownError') });
  }
}
async function runLaunch() {
  const target = launchTarget.value;
  if (!target || busyModal.value) return;
  busyModal.value = true;
  try {
    await api.launchApp(target.index, target.id, target.restart, target.etag);
    emit('toast', { tone: 'ok', message: t('apps.launched', { name: target.name }) });
    emit('refresh');
  } catch (err) {
    await catalogError(err);
  } finally {
    launchTarget.value = null;
    busyModal.value = false;
  }
}
async function move(from: number | null, to: number) {
  dragging.value = null;
  if (from == null || from === to || !canOrder.value || !etag.value || !apps.value[from] || !apps.value[to]) return;
  const order = apps.value.map((_, i) => i);
  order.splice(to, 0, ...order.splice(from, 1));
  reordering.value = true;
  try {
    await api.reorderApps(order, etag.value);
    await loadApps();
  } catch (err) {
    await catalogError(err);
  } finally {
    reordering.value = false;
  }
}
function startDrag(event: DragEvent, index: number) {
  if (!canOrder.value || !event.dataTransfer) return;
  dragging.value = index;
  event.dataTransfer.effectAllowed = 'move';
  event.dataTransfer.setData('text/plain', String(index));
}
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
    appIds.value = res.appIds;
    etag.value = res.etag;
    loadFailed.value = false;
  } catch (err) {
    loadFailed.value = true;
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
  editorGuard.begin();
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
  editorGuard.begin();
  editorOpen.value = true;
}

async function chooseApplication() {
  try {
    const picked = await mizarBridge.pickApplication(t('apps.chooseApp'));
    if (!picked) return;
    if (/["\r\n]/.test(picked.executablePath)) throw new Error(t('apps.invalidPath'));
    openAdd();
    form.value.name = picked.name;
    form.value.cmd = `"${picked.executablePath}"`;
    if (picked.iconPNG) {
      uploadingCover.value = true;
      const draft = form.value;
      const cover = await api.uploadCover({ key: `mizar_${Date.now()}`, data: picked.iconPNG });
      if (!draft['image-path']) draft['image-path'] = cover.path;
    }
  } catch (error) {
    emit('toast', { tone: 'danger', message: error instanceof Error ? error.message : t('apps.invalidPath') });
  } finally {
    uploadingCover.value = false;
  }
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
    const draft = form.value;
    const originalPath = draft['image-path'];
    const buffer = await file.arrayBuffer();
    const bytes = new Uint8Array(buffer);
    let binary = '';
    for (let i = 0; i < bytes.length; i++) binary += String.fromCharCode(bytes[i]);
    const base64 = btoa(binary);
    const key = `mizar_${Date.now()}_${(form.value.name || 'app').replace(/[^a-zA-Z0-9]/g, '').slice(0, 16) || 'app'}`;
    const res = await api.uploadCover({ key, data: base64 });
    if (res?.path && draft === form.value && originalPath === draft['image-path']) {
      draft['image-path'] = res.path;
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
  if (saving.value || uploadingCover.value) return;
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
    const editedId = appIds.value[editingIndex.value];
    await catalogError(err);
    // The draft stays open. Reloading can move the edited app, and one that is gone is saved as a new entry.
    if (editedId) editingIndex.value = appIds.value.indexOf(editedId);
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
    deleteTarget.value = null;
    await catalogError(err);
  } finally {
    busyModal.value = false;
  }
}

async function runCloseRunning() {
  busyModal.value = true;
  try {
    if (!closeTarget.value) return;
    await api.closeApp(closeTarget.value.id);
    emit('refresh');
    emit('toast', { tone: 'ok', message: t('apps.closedToast') });
  } catch (err) {
    await catalogError(err);
  } finally {
    closeTarget.value = null;
    busyModal.value = false;
  }
}

function onKeydown(event: KeyboardEvent) {
  // The confirmation handles Escape first. Escape that ends text composition is not meant for the editor.
  if (event.key !== 'Escape' || !editorOpen.value || event.defaultPrevented || event.isComposing) return;
  event.preventDefault();
  editorGuard.requestClose();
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
    <section class="mz-card mz-card-tight mz-stack">
      <div class="mz-row-between">
        <div class="mz-input-group app-search">
          <Search :size="15" />
          <input v-model="query" class="mz-input" type="search" :placeholder="t('apps.searchPlaceholder')" />
        </div>
        <div class="mz-row">
          <div class="app-layout">
            <button v-for="list in [false, true]" :key="String(list)" type="button" class="mz-btn mz-btn-icon mz-btn-sm"
              :aria-pressed="listLayout === list" :title="t(list ? 'apps.list' : 'apps.grid')" @click="selectLayout(list)">
              <component :is="list ? List : Grid2X2" :size="15" />
            </button>
          </div>
          <button type="button" class="mz-btn mz-btn-sm mz-btn-icon" :disabled="loading || reordering"
            :title="t('common.refresh')" @click="loadApps(); emit('refresh')">
            <RefreshCw :size="14" :class="{ 'mz-spin': loading }" />
          </button>
          <button v-if="isNative" type="button" class="mz-btn mz-btn-sm" :disabled="catalogBusy || uploadingCover" @click="chooseApplication">
            <FolderOpen :size="14" /> {{ t('apps.chooseApp') }}
          </button>
          <button type="button" class="mz-btn mz-btn-primary mz-btn-sm" :disabled="catalogBusy" @click="openAdd">
            <Plus :size="15" /> {{ t('apps.addApp') }}
          </button>
        </div>
      </div>
      <div v-if="running" class="mz-row-between running-app">
        <span><strong>{{ t('apps.running') }}</strong> · {{ running.name }}</span>
        <button type="button" class="mz-btn mz-btn-sm" @click="closeTarget = running">
          <Square :size="13" /> {{ t('apps.stopName', { name: running.name }) }}
        </button>
      </div>
      <div v-if="status?.activeSessions.length" class="mz-hint">{{ t('apps.streamingHint') }}</div>
    </section>
    <div v-if="loadFailed" role="alert" class="mz-card mz-row-between">
      {{ t('apps.loadFailed') }}
      <button type="button" class="mz-btn mz-btn-sm" :disabled="loading" @click="loadApps">{{ t('common.retry') }}</button>
    </div>
    <div v-else-if="!filteredApps.length && !loading" class="mz-card mz-empty">
      <Layers :size="30" />
      <span>{{ t(query.trim() ? 'apps.noMatches' : 'apps.empty') }}</span>
    </div>
    <div v-else class="app-catalog" :class="{ 'as-list': listLayout }">
      <article v-for="{ app, index } in filteredApps" :key="appIds[index] || index" class="mz-app-card"
        :class="{ moving: dragging === index, running: isRunning(index) }"
        @dragover.prevent @drop.prevent="move(dragging, index)">
        <div class="mz-app-poster">
          <img v-if="app['image-path'] && !failedCovers[index]" :draggable="false"
            :src="`/api/covers/${index}?v=${encodeURIComponent(etag || '')}`" :alt="app.name"
            @error="failedCovers[index] = true" />
          <Monitor v-else-if="!app.cmd && !app.detached?.length" :size="42" :stroke-width="1.45" />
          <span v-else>{{ String(app.name || '?').charAt(0).toUpperCase() }}</span>
        </div>
        <div class="mz-app-body">
          <div class="app-meta">
            <div class="app-name mz-truncate" :title="app.name">{{ app.name }}</div>
            <div v-if="isRunning(index)" class="mz-hint is-running">{{ t('apps.running') }}</div>
            <div v-else-if="app.cmd" class="mz-hint mono mz-truncate" :title="app.cmd">
              <Terminal :size="12" /> {{ app.cmd }}
            </div>
            <div v-else class="mz-hint">{{ t(app.detached?.length ? 'apps.detachedCmds' : 'apps.desktop') }}</div>
          </div>
          <div class="app-actions">
            <button type="button" class="mz-btn mz-btn-sm" :disabled="!canLaunch(index)" @click="requestLaunch(index)">
              <component :is="isRunning(index) ? RotateCw : Play" :size="13" />
              {{ t(isRunning(index) ? 'apps.restartApp' : 'apps.testLaunch') }}
            </button>
            <button type="button" class="mz-btn mz-btn-sm mz-btn-icon" :title="t('common.edit')" :disabled="catalogBusy" @click="openEdit(index)">
              <Edit3 :size="14" />
            </button>
            <button type="button" class="mz-btn mz-btn-sm mz-btn-icon" :title="t('apps.duplicate')" :disabled="catalogBusy" @click="duplicate(index)">
              <Copy :size="14" />
            </button>
            <button type="button" class="mz-btn mz-btn-sm mz-btn-icon" :title="t('common.delete')"
              :disabled="isRunning(index) || catalogBusy" @click="deleteTarget = { index, name: app.name }">
              <Trash2 :size="14" />
            </button>
          </div>
        </div>
        <div v-if="apps.length > 1 && !query.trim()" class="app-order">
          <span class="drag-handle" :draggable="canOrder" :title="t('apps.drag')"
            @dragstart="startDrag($event, index)" @dragend="dragging = null"><GripVertical :size="16" /></span>
          <button v-for="step in [-1, 1]" :key="step" type="button" class="mz-btn mz-btn-sm mz-btn-ghost mz-btn-icon"
            :title="t(step === -1 ? 'apps.moveUp' : 'apps.moveDown')" :disabled="!canOrder || !apps[index + step]"
            @click="move(index, index + step)">
            <component :is="step === -1 ? ArrowUp : ArrowDown" :size="13" />
          </button>
        </div>
      </article>
    </div>

    <!-- Add/Edit Modal -->
    <Teleport to="body">
      <Transition name="mz-fade">
        <div v-if="editorOpen" class="mz-modal-backdrop" role="dialog" aria-modal="true" @click.self="editorGuard.requestClose()">
          <div class="mz-modal mz-modal-lg">
            <div class="mz-row-between">
              <h3 style="margin: 0; font-size: 17px; font-weight: 650;">
                {{ editingIndex === -1 ? t('apps.addApp') : t('apps.editApp') }}
              </h3>
              <button type="button" class="mz-btn mz-btn-ghost mz-btn-icon" :disabled="saving || uploadingCover" @click="editorGuard.requestClose()">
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
                <button type="button" class="mz-btn" :disabled="saving || uploadingCover" @click="editorGuard.requestClose()">{{ t('common.cancel') }}</button>
                <button type="submit" class="mz-btn mz-btn-primary" :disabled="saving || uploadingCover">
                  {{ saving ? t('common.saving') : t('common.save') }}
                </button>
              </div>
            </form>
          </div>
        </div>
      </Transition>
    </Teleport>

    <ConfirmModal
      :open="editorOpen && editorGuard.asking.value"
      :title="t('apps.discardTitle')"
      :body="t('apps.discardBody')"
      :cancel-label="t('apps.keepEditing')"
      :confirm-label="t('apps.discard')"
      danger
      @confirm="editorGuard.discard()"
      @cancel="editorGuard.keep()"
    />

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

    <ConfirmModal :open="!!launchTarget"
      :title="t(launchTarget?.restart ? 'apps.restartName' : 'apps.launchName', { name: launchTarget?.name })"
      :body="t('apps.launchHint')" :busy="busyModal"
      :confirm-label="t(launchTarget?.restart ? 'apps.restartApp' : 'apps.testLaunch')"
      @confirm="runLaunch" @cancel="launchTarget = null" />
    <ConfirmModal :open="!!closeTarget"
      :title="t('apps.stopName', { name: closeTarget?.name })"
      :body="t('apps.closeRunningConfirmBody')" :confirm-label="t('apps.closeRunning')"
      :busy="busyModal" danger @confirm="runCloseRunning" @cancel="closeTarget = null" />
  </div>
</template>

<style scoped>
.app-search { flex: 1 1 180px; max-width: 380px; min-width: 0; color: var(--mz-text-muted); }
.app-layout, .app-actions, .app-order { display: flex; align-items: center; gap: 4px; }
.app-layout [aria-pressed="true"] { color: var(--mz-accent); background: var(--mz-accent-soft); border-color: var(--mz-accent-border); }
.running-app { border-top: 1px solid var(--mz-border); padding-top: 12px; overflow-wrap: anywhere; }
.running-app strong, .is-running { color: var(--mz-ok-text); }
.app-catalog { display: grid; gap: 14px; grid-template-columns: repeat(auto-fill, minmax(min(100%, 242px), 1fr)); }
.mz-app-card { min-width: 0; position: relative; border: 1px solid var(--mz-border); border-radius: 14px; background: var(--mz-surface); overflow: hidden; }
.mz-app-card.moving { opacity: .45; }
.mz-app-card.running { border-color: var(--mz-ok-border); }
.mz-app-poster { display: grid; place-items: center; height: 136px; font-size: 38px; font-weight: 600; background: var(--mz-surface-subtle); color: var(--mz-accent); }
.mz-app-poster img { width: 100%; height: 136px; object-fit: contain; }
.mz-app-body { min-width: 0; display: flex; flex-direction: column; gap: 14px; padding: 14px; }
.app-meta { flex: 1; min-width: 0; }
.app-name { font-size: 14px; font-weight: 640; margin-bottom: 4px; }
.app-actions { flex-wrap: wrap; gap: 6px; }
.app-actions > :first-child { flex: 1; }
.app-order { position: absolute; top: 7px; right: 7px; padding: 2px; background: var(--mz-surface); border: 1px solid var(--mz-border); border-radius: 9px; gap: 0; }
.drag-handle { cursor: grab; color: var(--mz-text-muted); padding: 4px; box-sizing: content-box; }
.mz-truncate { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.as-list { grid-template-columns: minmax(0, 1fr); gap: 8px; }
.as-list .mz-app-card { display: flex; align-items: center; padding: 12px; gap: 14px; }
.as-list .mz-app-poster, .as-list .mz-app-poster img { height: 48px; width: 48px; border-radius: 10px; flex-shrink: 0; font-size: 21px; }
.as-list .mz-app-poster svg { height: 26px; }
.as-list .mz-app-body { padding: 0; flex: 1; flex-direction: row; align-items: center; }
.as-list .app-order { position: static; border: 0; }
@media (max-width: 840px) {
  .as-list .mz-app-body { align-items: stretch; flex-direction: column; gap: 8px; }
  .as-list .app-order { flex-direction: column; }
}
@media (max-width: 480px) {
  .as-list .mz-app-poster { display: none; }
  .as-list .mz-app-card { gap: 5px; padding: 8px; }
}
</style>
