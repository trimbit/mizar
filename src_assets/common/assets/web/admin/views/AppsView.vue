<script setup lang="ts">
import { computed, onBeforeUnmount, onMounted, ref } from 'vue';
import { useI18n } from 'vue-i18n';
import {
  ArrowDown, ArrowUp, ChevronDown, ChevronUp, Copy, Grid2X2, GripVertical, List, Monitor, Play, RotateCw,
  Edit3,
  FolderOpen,
  FileCode2,
  ImagePlus,
  Layers,
  Plus,
  RefreshCw,
  Sliders,
  Square,
  Terminal,
  Trash2,
  X,
} from 'lucide-vue-next';
import PageTabs from '../../PageTabs.vue';
import AddAppDialog from '../components/AddAppDialog.vue';
import ConfirmModal from '../components/ConfirmModal.vue';
import HostImage from '../components/HostImage.vue';
import ToggleSwitch from '../components/ToggleSwitch.vue';
import { api, ApiError, type InstalledApp, type ServerStatus, type StreamApp } from '../lib/api';
import { isOpenCommand, openCommand } from '../lib/appCommand';
import { createDraftGuard } from '../lib/draftGuard';
import { errorText } from '../lib/errorText';
import { hostReasonText } from '../lib/hostErrors';
import { mizarBridge } from '../lib/mizarBridge';
import type { PageTarget } from '../lib/router';
import { appElementId } from '../lib/searchIndex';
import { usePageTab } from '../lib/usePageTab';

const props = defineProps<{
  target?: PageTarget;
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
const { tabs, tab } = usePageTab(() => 'apps', () => props.target);
const loading = ref(true);
const loadFailed = ref(false);
const failedCovers = ref<Record<number, boolean>>({});

const editorOpen = ref(false);
const editingIndex = ref(-1);
const blankApp = (): StreamApp => ({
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
const form = ref<StreamApp>(blankApp());
const advancedOpen = ref(false);
/** Image chosen in the editor, shown before the app is saved */
const newCover = ref('');
const choosing = ref(false);
/** Path of the application that is being added */
const adding = ref('');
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
const canOrder = computed(() => !!etag.value && !catalogBusy.value && tab.value === 'all');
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
    emit('toast', { tone: 'danger', message: errorText(error, t) });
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

/** Shows the desktop and starts nothing of its own */
const isDesktop = (app: StreamApp) => !app.cmd && !app.detached?.length;
const filteredApps = computed(() => {
  const all = apps.value.map((app, index) => ({ app, index }));
  return tab.value === 'all' ? all : all.filter(({ app }) => isDesktop(app) === (tab.value === 'desktop'));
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
    emit('toast', { tone: 'danger', message: errorText(err, t) });
  } finally {
    loading.value = false;
  }
}

function openAdd() {
  editingIndex.value = -1;
  form.value = blankApp();
  showEditor();
}

function showEditor() {
  choosing.value = false;
  advancedOpen.value = false;
  newCover.value = '';
  editorGuard.begin();
  editorOpen.value = true;
}

function openEdit(index: number) {
  const source = apps.value[index];
  if (!source) return;
  editingIndex.value = index;
  const copy = { ...blankApp(), ...(JSON.parse(JSON.stringify(source)) as StreamApp) };
  copy['prep-cmd'] = Array.isArray(copy['prep-cmd']) ? copy['prep-cmd'] : [];
  copy.detached = Array.isArray(copy.detached) ? copy.detached : [];
  form.value = copy;
  showEditor();
}

/** Adds an application with its own name and icon. The editor is only needed to change something. */
async function addInstalled(app: InstalledApp, iconPNG?: string) {
  if (adding.value) return;
  adding.value = app.path;
  try {
    const cmd = openCommand(app.path);
    if (!cmd) throw new Error(t('apps.invalidPath'));
    // Without an icon the list shows the first letter.
    const cover = await uploadIcon(app, iconPNG).catch(() => '');
    const entry: StreamApp = { ...blankApp(), name: app.name, cmd, index: -1, ...(cover && { 'image-path': cover }) };
    if (!cover) delete entry['image-path'];
    const res = await api.saveApp(entry, etag.value);
    if (!res?.status) throw new Error(hostReasonText(res?.error, t) || t('common.unknownError'));
    await loadApps();
    return true;
  } catch (err) {
    await catalogError(err);
  } finally {
    adding.value = '';
  }
}

async function uploadIcon(app: InstalledApp, iconPNG?: string) {
  let data = iconPNG;
  if (!data) {
    const res = await fetch(api.installedAppIcon(app.path));
    if (!res.ok) return '';
    data = toBase64(await res.arrayBuffer());
  }
  return (await api.uploadCover({ key: `mizar_${Date.now()}`, data })).path;
}

function toBase64(buffer: ArrayBuffer) {
  let binary = '';
  for (const byte of new Uint8Array(buffer)) binary += String.fromCharCode(byte);
  return btoa(binary);
}

/** For applications outside the usual folders */
async function browseApplication() {
  try {
    const picked = await mizarBridge.pickApplication(t('apps.otherLocation'));
    // This one may not be in the list, where the others are marked as added.
    if (picked && await addInstalled(picked, picked.iconPNG)) emit('toast', { tone: 'ok', message: t('apps.addedToast', { name: picked.name }) });
  } catch {
    emit('toast', { tone: 'danger', message: t('apps.invalidPath') });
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

/** Clients only show PNG covers, so any other image is converted. */
async function toPng(file: File) {
  const image = await createImageBitmap(file);
  const scale = Math.min(1, 1024 / Math.max(image.width, image.height));
  const canvas = document.createElement('canvas');
  canvas.width = Math.round(image.width * scale);
  canvas.height = Math.round(image.height * scale);
  canvas.getContext('2d')?.drawImage(image, 0, 0, canvas.width, canvas.height);
  return canvas.toDataURL('image/png');
}

async function handleCoverUpload(event: Event) {
  const input = event.target as HTMLInputElement;
  const file = input.files?.[0];
  input.value = '';
  if (!file) return;
  uploadingCover.value = true;
  try {
    const draft = form.value;
    const png = await toPng(file).catch(() => { throw new Error(t('apps.coverInvalid')); });
    const res = await api.uploadCover({ key: `mizar_${Date.now()}`, data: png.split(',')[1] });
    if (draft === form.value) {
      draft['image-path'] = res.path;
      newCover.value = png;
    }
  } catch (err) {
    emit('toast', { tone: 'danger', message: errorText(err, t) });
  } finally {
    uploadingCover.value = false;
  }
}
/** What the editor shows as cover: the new image, or the saved one as long as it was not removed */
const editorCover = computed(() => {
  if (!form.value['image-path']) return '';
  if (newCover.value) return newCover.value;
  const index = apps.value.findIndex((app) => app['image-path'] === form.value['image-path']);
  return index < 0 || failedCovers.value[index] ? '' : `/api/covers/${index}?v=${encodeURIComponent(etag.value || '')}`;
});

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
      emit('toast', { tone: 'danger', message: hostReasonText(res?.error, t) || t('common.unknownError') });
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
  if (event.key !== 'Escape' || event.defaultPrevented || event.isComposing) return;
  if (!editorOpen.value && !choosing.value) return;
  event.preventDefault();
  if (editorOpen.value) editorGuard.requestClose();
  else choosing.value = false;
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
    <PageTabs v-model="tab" :tabs="tabs" :label="t('tabs.label')">
      <button type="button" class="mz-btn mz-btn-sm mz-btn-icon" :disabled="loading || reordering"
        :title="t('common.refresh')" @click="loadApps(); emit('refresh')">
        <RefreshCw :size="14" :class="{ 'mz-spin': loading }" />
      </button>
      <button type="button" class="mz-btn mz-btn-icon mz-btn-sm" :title="t(listLayout ? 'apps.grid' : 'apps.list')" @click="selectLayout(!listLayout)">
        <component :is="listLayout ? Grid2X2 : List" :size="15" />
      </button>
      <button type="button" class="mz-btn mz-btn-primary mz-btn-sm" :disabled="catalogBusy" @click="choosing = true">
        <Plus :size="14" /> {{ t('apps.addApp') }}
      </button>
    </PageTabs>
    <section v-if="running || status?.activeSessions.length" class="mz-card mz-card-tight mz-stack-sm">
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
      <span>{{ t('apps.empty') }}</span>
    </div>
    <div v-else class="app-catalog" :class="{ 'as-list': listLayout }">
      <article v-for="{ app, index } in filteredApps" :id="appElementId(index)" :key="appIds[index] || index" class="mz-app-card"
        :class="{ moving: dragging === index, running: isRunning(index) }"
        @dragover.prevent @drop.prevent="move(dragging, index)">
        <div class="mz-app-poster">
          <HostImage v-if="app['image-path'] && !failedCovers[index]" :draggable="false"
            :src="`/api/covers/${index}?v=${encodeURIComponent(etag || '')}`" :alt="app.name"
            @error="failedCovers[index] = true" />
          <Monitor v-else-if="isDesktop(app)" :size="42" :stroke-width="1.45" />
          <span v-else>{{ String(app.name || '?').charAt(0).toUpperCase() }}</span>
        </div>
        <div class="mz-app-body">
          <div class="app-meta">
            <div class="app-name mz-truncate" :title="app.name">{{ app.name }}</div>
            <div v-if="isRunning(index)" class="mz-hint is-running">{{ t('apps.running') }}</div>
            <div v-else-if="app.cmd && isOpenCommand(app.cmd)" class="mz-hint" :title="app.cmd">{{ t('apps.macApp') }}</div>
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
        <div v-if="apps.length > 1 && tab === 'all'" class="app-order">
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

    <Teleport to="body">
      <Transition name="mz-fade">
        <AddAppDialog v-if="choosing" :apps="apps" :is-native="isNative" :busy="adding"
          @add="addInstalled" @browse="browseApplication" @custom="openAdd" @close="choosing = false" />
      </Transition>
    </Teleport>

    <!-- Add/Edit Modal -->
    <Teleport to="body">
      <Transition name="mz-fade">
        <div v-if="editorOpen" class="mz-modal-backdrop" role="dialog" aria-modal="true" @click.self="editorGuard.requestClose()">
          <div class="mz-modal mz-modal-lg">
            <div class="mz-row-between">
              <h3 class="mz-modal-title">{{ t(editingIndex === -1 ? 'apps.customCommand' : 'apps.editApp') }}</h3>
              <button type="button" class="mz-btn mz-btn-ghost mz-btn-icon" :title="t('common.close')" :disabled="saving || uploadingCover" @click="editorGuard.requestClose()">
                <X :size="18" />
              </button>
            </div>

            <form @submit.prevent="saveApp">
              <div class="mz-form-row">
                <div class="mz-form-row-meta"><label class="mz-label" for="app-name">{{ t('apps.name') }}</label></div>
                <div class="mz-form-row-control wide"><input id="app-name" v-model="form.name" class="mz-input" required /></div>
              </div>
              <div class="mz-form-row">
                <div class="mz-form-row-meta">
                  <label class="mz-label" for="app-cmd">{{ t('apps.cmd') }}</label>
                  <span class="mz-hint">{{ t('apps.cmdHint') }}</span>
                </div>
                <div class="mz-form-row-control wide">
                  <input id="app-cmd" v-model="form.cmd" class="mz-input mono" />
                  <button v-if="isNative" type="button" class="mz-btn mz-btn-sm mz-btn-icon" :title="t('common.browseFile')" @click="pickCmdFile">
                    <FileCode2 :size="14" />
                  </button>
                </div>
              </div>
              <div class="mz-form-row">
                <div class="mz-form-row-meta">
                  <span class="mz-label">{{ t('apps.cover') }}</span>
                  <span class="mz-hint">{{ t('apps.coverHint') }}</span>
                </div>
                <div class="mz-form-row-control wide">
                  <HostImage v-if="editorCover" class="editor-cover" :src="editorCover" alt="" />
                  <button type="button" class="mz-btn mz-btn-sm" :disabled="uploadingCover" @click="coverInput?.click()">
                    <ImagePlus :size="14" /> {{ t(uploadingCover ? 'apps.uploadingCover' : 'apps.chooseCover') }}
                  </button>
                  <button v-if="form['image-path']" type="button" class="mz-btn mz-btn-sm" :disabled="uploadingCover" @click="form['image-path'] = ''">
                    {{ t('apps.removeCover') }}
                  </button>
                  <input ref="coverInput" type="file" accept="image/*" class="sr-only" tabindex="-1" @change="handleCoverUpload" />
                </div>
              </div>

              <div class="mz-section-adv">
                <button type="button" class="mz-section-adv-toggle" :aria-expanded="advancedOpen" @click="advancedOpen = !advancedOpen">
                  <span class="mz-row"><Sliders :size="14" />{{ t('settings.sectionAdvanced') }} · 8</span>
                  <component :is="advancedOpen ? ChevronUp : ChevronDown" :size="16" />
                </button>
              </div>
              <template v-if="advancedOpen">
                <div class="mz-form-row">
                  <div class="mz-form-row-meta">
                    <label class="mz-label" for="app-wd">{{ t('apps.workingDir') }}</label>
                    <span class="mz-hint">{{ t('apps.workingDirHint') }}</span>
                  </div>
                  <div class="mz-form-row-control wide">
                    <input id="app-wd" v-model="form['working-dir']" class="mz-input mono" />
                    <button v-if="isNative" type="button" class="mz-btn mz-btn-sm mz-btn-icon" :title="t('common.browseDir')" @click="pickWorkingDir">
                      <FolderOpen :size="14" />
                    </button>
                  </div>
                </div>
                <div class="mz-form-row">
                  <div class="mz-form-row-meta">
                    <label class="mz-label" for="app-output">{{ t('apps.output') }}</label>
                    <span class="mz-hint">{{ t('apps.outputHint') }}</span>
                  </div>
                  <div class="mz-form-row-control wide"><input id="app-output" v-model="form.output" class="mz-input mono" /></div>
                </div>
                <div class="mz-form-row">
                  <div class="mz-form-row-meta">
                    <label class="mz-label">{{ t('apps.autoDetach') }}</label>
                    <span class="mz-hint">{{ t('apps.autoDetachHint') }}</span>
                  </div>
                  <ToggleSwitch v-model="form['auto-detach']!" />
                </div>
                <div class="mz-form-row">
                  <div class="mz-form-row-meta">
                    <label class="mz-label">{{ t('apps.waitAll') }}</label>
                    <span class="mz-hint">{{ t('apps.waitAllHint') }}</span>
                  </div>
                  <ToggleSwitch v-model="form['wait-all']!" />
                </div>
                <div class="mz-form-row">
                  <div class="mz-form-row-meta">
                    <label class="mz-label">{{ t('apps.excludeGlobalPrep') }}</label>
                    <span class="mz-hint">{{ t('apps.excludeGlobalPrepHint') }}</span>
                  </div>
                  <ToggleSwitch v-model="form['exclude-global-prep-cmd']!" />
                </div>
                <div class="mz-form-row">
                  <div class="mz-form-row-meta">
                    <label class="mz-label" for="app-timeout">{{ t('apps.exitTimeout') }}</label>
                    <span class="mz-hint">{{ t('apps.exitTimeoutHint') }}</span>
                  </div>
                  <div class="mz-form-row-control wide"><input id="app-timeout" v-model.number="form['exit-timeout']" type="number" min="0" class="mz-input tabular" /></div>
                </div>
                <div class="mz-form-row stacked">
                  <div class="mz-row-between">
                    <div class="mz-form-row-meta">
                      <span class="mz-label">{{ t('apps.prepCmds') }}</span>
                      <span class="mz-hint">{{ t('apps.prepCmdsHint') }}</span>
                    </div>
                    <button type="button" class="mz-btn mz-btn-sm" @click="addPrepCmd"><Plus :size="13" /> {{ t('common.add') }}</button>
                  </div>
                  <div v-for="(pair, idx) in form['prep-cmd']" :key="idx" class="editor-commands">
                    <input v-model="pair.do" class="mz-input mono" :placeholder="t('apps.doCmd')" :aria-label="t('apps.doCmd')" />
                    <input v-model="pair.undo" class="mz-input mono" :placeholder="t('apps.undoCmd')" :aria-label="t('apps.undoCmd')" />
                    <button type="button" class="mz-btn mz-btn-danger mz-btn-sm mz-btn-icon" :title="t('common.delete')" @click="form['prep-cmd']?.splice(idx, 1)">
                      <Trash2 :size="14" />
                    </button>
                  </div>
                </div>
                <div class="mz-form-row stacked">
                  <div class="mz-row-between">
                    <div class="mz-form-row-meta">
                      <span class="mz-label">{{ t('apps.detachedCmds') }}</span>
                      <span class="mz-hint">{{ t('apps.detachedCmdsHint') }}</span>
                    </div>
                    <button type="button" class="mz-btn mz-btn-sm" @click="addDetached"><Plus :size="13" /> {{ t('common.add') }}</button>
                  </div>
                  <div v-for="(_, idx) in form.detached" :key="idx" class="editor-commands">
                    <input v-model="form.detached![idx]" class="mz-input mono" :aria-label="t('apps.detachedCmds')" />
                    <button type="button" class="mz-btn mz-btn-danger mz-btn-sm mz-btn-icon" :title="t('common.delete')" @click="form.detached?.splice(idx, 1)">
                      <Trash2 :size="14" />
                    </button>
                  </div>
                </div>
              </template>

              <div class="mz-row editor-foot">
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
.app-actions, .app-order { display: flex; align-items: center; gap: 4px; }
.running-app { overflow-wrap: anywhere; }
.running-app strong, .is-running { color: var(--mz-ok-text); }
.app-catalog { display: grid; gap: 14px; grid-template-columns: repeat(auto-fill, minmax(min(100%, 242px), 1fr)); }
.mz-app-card { min-width: 0; position: relative; border: 1px solid var(--mz-border); border-radius: 14px; background: var(--mz-surface); overflow: hidden; }
.mz-app-card.moving { opacity: .45; }
.mz-app-card.running { border-color: var(--mz-ok-border); }
.mz-app-poster { display: grid; place-items: center; height: 136px; font-size: 38px; font-weight: 600; background: var(--mz-surface-subtle); color: var(--mz-accent); }
.mz-app-poster img { width: 100%; height: 136px; object-fit: contain; }
.mz-app-body { min-width: 0; display: flex; flex-direction: column; gap: 14px; padding: 14px; }
.app-meta { flex: 1; min-width: 0; }
.app-name { font-size: var(--mz-font-title); font-weight: 600; margin-bottom: 4px; }
.app-actions { flex-wrap: wrap; gap: 6px; }
.app-actions > :first-child { flex: 1; }
.app-order { position: absolute; top: 7px; right: 7px; padding: 2px; background: var(--mz-surface); border: 1px solid var(--mz-border); border-radius: 9px; gap: 0; }
.drag-handle { cursor: grab; color: var(--mz-text-muted); padding: 4px; box-sizing: content-box; }
.editor-foot { justify-content: flex-end; padding-top: 14px; }
.editor-cover { width: 34px; height: 34px; object-fit: contain; }
.editor-commands { display: flex; align-items: center; gap: 8px; }
.editor-commands > .mz-input { flex: 1; min-width: 0; }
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
