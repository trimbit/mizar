<template>
  <PlayDrawer
    ref="drawerRef"
    :open="open"
    position-key="files"
    :preferred-side="preferredSide"
    :streaming="streaming"
    size="lg"
    :title="$t('play.file_transfer')"
    :body-padding="false"
    body-class="ft-body-shell"
    :drawer-class="{ 'ft-drawer-drop-active': drawerDragActive }"
    @close="emit('close')"
    @dragenter.prevent.stop="onDragEnter"
    @dragover.prevent.stop="onDragOver"
    @dragleave.prevent.stop="onDragLeave"
    @drop.prevent.stop="onDrop"
    @keydown.backspace.exact="onBackspace"
    @keydown.down.exact="onArrow($event, 1)"
    @keydown.up.exact="onArrow($event, -1)"
  >
    <template #icon>
      <FolderUp :size="16" />
    </template>
    <template #header-actions>
      <button
        type="button"
        class="play-ui-btn play-ui-btn-primary"
        @click="triggerFilePicker"
        :title="$t('play.ft_upload_hint')"
      >
        <Upload :size="14" />
        <span>{{ $t('play.ft_upload') }}</span>
      </button>
      <button
        v-if="canConfigureUploadDir"
        type="button"
        class="play-ui-icon-btn"
        :class="{ active: dirConfigOpen }"
        @click="toggleDirConfig"
        :title="$t('play.ft_default_dir_settings')" :aria-label="$t('play.ft_default_dir_settings')"
      >
        <Settings :size="14" />
      </button>
      <button
        type="button"
        class="play-ui-icon-btn"
        :class="{ active: showHidden }"
        @click="toggleHidden"
        :title="$t('play.ft_toggle_hidden')" :aria-label="$t('play.ft_toggle_hidden')"
      >
        <Eye v-if="showHidden" :size="14" />
        <EyeOff v-else :size="14" />
      </button>
      <button
        type="button"
        class="play-ui-icon-btn"
        :disabled="loading"
        @click="refresh"
        :title="$t('play.ft_refresh')" :aria-label="$t('play.ft_refresh')"
      >
        <RefreshCw :size="14" :class="{ 'play-ui-spin': loading }" />
      </button>
    </template>

    <input
      ref="fileInputRef"
      type="file"
      multiple
      class="ft-hidden-input"
      @change="onFileInputChange"
    />

    <!-- Custom Default Directory Panel -->
    <div v-if="canConfigureUploadDir && dirConfigOpen" class="ft-dir-config">
      <div class="ft-dir-config-header">
        <span>{{ $t('play.ft_default_dir_label') }}</span>
        <button
          v-if="isCustomDefaultDir"
          type="button"
          class="play-ui-link-btn"
          :disabled="savingDefaultDir"
          @click="resetDefaultDir"
        >
          {{ $t('play.ft_reset_default_dir') }}
        </button>
      </div>
      <div class="ft-dir-config-row">
        <input
          v-model="defaultDirDraft"
          type="text"
          class="play-ui-input ft-dir-input"
          :placeholder="defaultUploadDir"
          autocomplete="off"
          spellcheck="false"
          @keydown.enter.prevent="saveDefaultDir"
        />
        <button
          type="button"
          class="play-ui-btn play-ui-btn-primary"
          :disabled="savingDefaultDir"
          @click="saveDefaultDir"
        >
          {{ $t('play.ft_save_default_dir') }}
        </button>
      </div>
      <div class="ft-dir-config-hint">{{ $t('play.ft_default_dir_hint') }}</div>
      <PlayChoice
        :label="$t('play.ft_speed_limit_label')"
        :options="speedOptions"
        :model-value="uploadSpeedLimitMbps"
        @update:model-value="setUploadSpeedLimit"
      />
    </div>

    <!-- Upload Queue Strip -->
    <div v-if="queue.length > 0" class="ft-queue play-ui-scroll">
      <div class="ft-queue-header">
        <span>
          {{ $t('play.ft_queue') }}
          ({{ activeCount > 0 ? `${activeCount} ${$t('play.ft_in_progress')}` : `${queue.length}` }})
        </span>
        <button
          v-if="hasFinishedItems"
          type="button"
          class="play-ui-link-btn"
          @click="clearFinished"
        >
          {{ $t('play.ft_clear_done') }}
        </button>
      </div>
      <div class="ft-queue-list">
        <div v-for="item in queue" :key="item.id" class="ft-queue-item">
          <div class="ft-queue-row">
            <span class="ft-queue-name" :title="item.savedName || item.name">{{ item.savedName || item.name }}</span>
            <span class="ft-queue-meta">
              <template v-if="item.status === 'uploading'">{{ item.pct }}%</template>
              <template v-else-if="item.status === 'queued'">{{ $t('play.ft_queued') }}</template>
              <template v-else-if="item.status === 'done'">
                <CheckCircle2 :size="14" class="ft-status-ok" />
              </template>
              <template v-else-if="item.status === 'cancelled'">{{ $t('play.ft_cancelled') }}</template>
              <template v-else>
                <AlertCircle :size="14" class="ft-status-err" :title="item.error" />
              </template>
            </span>
            <button
              v-if="item.status === 'uploading' || item.status === 'queued'"
              type="button"
              class="play-ui-icon-btn"
              @click="cancelItem(item)"
              :title="$t('play.ft_cancel')" :aria-label="$t('play.ft_cancel')"
            >
              <X :size="14" />
            </button>
            <button
              v-else-if="item.status === 'error' || item.status === 'cancelled'"
              type="button"
              class="play-ui-icon-btn"
              @click="retryItem(item)"
              :title="$t('play.ft_retry')" :aria-label="$t('play.ft_retry')"
            >
              <RotateCcw :size="14" />
            </button>
          </div>
          <div v-if="item.status === 'uploading'" class="ft-progress-track">
            <div class="ft-progress-fill" :style="{ width: `${item.pct}%` }"></div>
          </div>
          <div v-if="item.status === 'error' && item.error" class="ft-queue-err">{{ item.error }}</div>
        </div>
      </div>
    </div>

    <!-- Quick Shortcuts -->
    <div v-if="shortcuts.length > 0" class="ft-shortcuts">
      <div class="play-ui-segmented" :style="{ '--cols': shortcuts.length }">
        <button
          v-for="sc in shortcuts"
          :key="sc.key"
          type="button"
          class="play-ui-segmented-btn"
          :class="{ active: currentPath === sc.path }"
          :title="sc.key === 'default' ? defaultUploadDir : sc.path"
          @click="navigateTo(sc.path)"
        >
          {{ shortcutLabel(sc.key) }}
        </button>
      </div>
    </div>

    <!-- Path Bar & Filter -->
    <div class="ft-nav">
      <div class="ft-path-row">
        <button
          type="button"
          class="play-ui-icon-btn"
          :disabled="!parentPath || loading"
          @click="navigateTo(parentPath)"
          :title="$t('play.ft_parent_dir')" :aria-label="$t('play.ft_parent_dir')"
        >
          <ArrowUp :size="14" />
        </button>
        <div class="ft-breadcrumb" :title="currentPath">
          <button type="button" class="ft-crumb-root" @click="navigateTo(rootPath)">{{ rootPath }}</button>
          <template v-for="(seg, idx) in breadcrumbs" :key="seg.path">
            <span class="ft-crumb-sep">/</span>
            <button
              type="button"
              class="ft-crumb-btn"
              :class="{ current: idx === breadcrumbs.length - 1 }"
              @click="navigateTo(seg.path)"
            >
              {{ seg.name }}
            </button>
          </template>
        </div>
        <button
          v-if="canConfigureUploadDir && currentPath && currentPath !== defaultUploadDir"
          type="button"
          class="play-ui-btn"
          :disabled="savingDefaultDir"
          @click="pinCurrentAsDefault"
          :title="$t('play.ft_set_as_default')"
        >
          <Pin :size="14" />
          <span>{{ $t('play.ft_set_default_short') }}</span>
        </button>
      </div>
      <div class="ft-search-row">
        <Search :size="14" class="ft-search-icon" />
        <input
          ref="searchInputRef"
          v-model="searchQuery"
          type="text"
          class="ft-search-input"
          :placeholder="$t('play.ft_search_placeholder')"
          autocomplete="off"
          spellcheck="false"
        />
        <button
          v-if="searchQuery"
          type="button"
          class="play-ui-icon-btn"
          :title="$t('play.clear')"
          :aria-label="$t('play.clear')"
          @click="searchQuery = ''"
        >
          <X :size="14" />
        </button>
      </div>
    </div>

    <!-- Error Banner -->
    <div v-if="errorMsg" class="ft-error">
      <span>{{ errorMsg }}</span>
      <button type="button" class="play-ui-icon-btn" :aria-label="$t('play.close')" @click="errorMsg = ''">
        <X :size="14" />
      </button>
    </div>

    <!-- Entries List -->
    <div ref="listRef" class="ft-list play-ui-scroll" tabindex="-1">
      <div v-if="loading && entries.length === 0" class="ft-empty">
        {{ $t('play.ft_loading') }}
      </div>
      <div v-else-if="filteredEntries.length === 0" class="ft-empty">
        {{ searchQuery ? $t('play.ft_no_matches') : $t('play.ft_empty_dir') }}
      </div>
      <template v-else>
        <div
          v-for="entry in filteredEntries"
          :key="entry.path"
          class="ft-entry"
          :class="{ 'ft-entry-dir': entry.isDir }"
          @click="onEntryClick(entry)"
        >
          <button type="button" class="ft-entry-main" :data-path="entry.path">
            <span class="ft-entry-icon">
              <Folder v-if="entry.isDir" :size="16" class="ft-icon-folder" />
              <FileImage v-else-if="isImageFile(entry.name)" :size="16" class="ft-icon-img" />
              <FileSpreadsheet v-else-if="isSheetFile(entry.name)" :size="16" class="ft-icon-sheet" />
              <FileArchive v-else-if="isArchiveFile(entry.name)" :size="16" class="ft-icon-archive" />
              <FileText v-else-if="isDocFile(entry.name)" :size="16" class="ft-icon-doc" />
              <File v-else :size="16" class="ft-icon-file" />
            </span>
            <span class="ft-entry-info">
              <span class="ft-entry-name" :title="entry.name">{{ entry.name }}</span>
              <span class="ft-entry-sub">
                <span v-if="!entry.isDir">{{ formatFileSize(entry.size) }}</span>
                <span v-else>{{ $t('play.ft_folder') }}</span>
                <span v-if="entry.mtimeMs" class="ft-dot">·</span>
                <span v-if="entry.mtimeMs">{{ formatModifiedTime(entry.mtimeMs, locale) }}</span>
              </span>
            </span>
          </button>
          <button
            v-if="!entry.isDir && shareToSave"
            type="button"
            class="play-ui-icon-btn"
            :title="$t('play.ft_download')" :aria-label="$t('play.ft_download')"
            tabindex="-1"
            @click.stop="pickAndSave(entry)"
          >
            <Download :size="14" />
          </button>
          <a
            v-else-if="!entry.isDir"
            :href="buildDownloadUrl(entry.path)"
            :download="entry.name"
            class="play-ui-icon-btn"
            :title="$t('play.ft_download')" :aria-label="$t('play.ft_download')"
            tabindex="-1"
            @click.stop
          >
            <Download :size="14" />
          </a>
          <ChevronRight v-else :size="14" class="ft-dir-chevron" />
        </div>
      </template>
    </div>

    <!-- Save Bar: touch devices confirm before a download -->
    <div v-if="picked" class="ft-save">
      <div class="ft-save-info" aria-live="polite">
        <span class="ft-save-name">{{ picked.name }}</span>
        <span class="ft-entry-sub">{{ pickedStatus }}</span>
      </div>
      <button type="button" class="play-ui-btn" @click="dropPicked">{{ $t('play.ft_cancel') }}</button>
      <button
        type="button"
        class="play-ui-btn play-ui-btn-primary"
        :disabled="picked.status === 'loading' || picked.status === 'sharing'"
        @click="savePicked"
      >
        <Download :size="14" />
        <span>{{ $t('play.ft_save') }}</span>
      </button>
    </div>

    <!-- Footer Hint -->
    <template #footer>
      <div class="ft-footer-text">
        {{ $t('play.ft_footer_hint', { maxMb: Math.round(maxFileSize / (1024 * 1024)) }) }}
      </div>
    </template>

    <!-- Drawer Drop Overlay -->
    <template #overlay>
      <div v-if="drawerDragActive" class="ft-drop-mask">
        <Upload :size="26" />
        <div class="ft-drop-mask-text">{{ $t('play.ft_drop_here') }}</div>
        <div class="ft-drop-mask-sub">{{ displayTargetDir }}</div>
      </div>
    </template>
  </PlayDrawer>
</template>

<script setup>
import { computed, nextTick, onBeforeUnmount, reactive, ref, watch } from 'vue';
import { useI18n } from 'vue-i18n';
import PlayChoice from './PlayChoice.vue';
import PlayDrawer from './PlayDrawer.vue';
import { nextRowIndex } from './drawer_focus.js';
import { requestErrorText } from './play_http.js';
import {
  AlertCircle,
  ArrowUp,
  CheckCircle2,
  ChevronRight,
  Download,
  Eye,
  EyeOff,
  File,
  FileArchive,
  FileImage,
  FileSpreadsheet,
  FileText,
  Folder,
  FolderUp,
  Pin,
  RefreshCw,
  RotateCcw,
  Search,
  Settings,
  Upload,
  X,
} from 'lucide-vue-next';
import {
  MAX_FILE_SIZE_BYTES,
  MAX_SHARE_SIZE_BYTES,
  buildDownloadUrl,
  fetchFile,
  formatFileSize,
  formatModifiedTime,
  listFiles,
  savesThroughShareSheet,
  setDefaultUploadDir,
  uploadFileChunked,
} from './file_transfer.js';

const props = defineProps({
  preferredSide: { type: String, default: 'right' },
  canConfigureUploadDir: { type: Boolean, default: false },
  open: {
    type: Boolean,
    default: false,
  },
  streaming: {
    type: Boolean,
    default: false,
  },
});

const emit = defineEmits(['close', 'toast', 'queue-change', 'default-dir-change']);

const { t, locale } = useI18n();

const drawerRef = ref(null);
/** @type {import('vue').Ref<HTMLElement | null>} */
const listRef = ref(null);
const searchInputRef = ref(null);
const fileInputRef = ref(null);

const loading = ref(false);
const errorMsg = ref('');
const rootPath = ref('');
const currentPath = ref('');
const relPath = ref('');
const parentPath = ref('');
const defaultUploadDir = ref('');
const isCustomDefaultDir = ref(false);
const dirConfigOpen = ref(false);
const defaultDirDraft = ref('');
const savingDefaultDir = ref(false);
const SPEED_LIMIT_STORAGE_KEY = 'mizar.play.ftSpeedLimitMbps.v1';
const SPEED_LIMIT_OPTIONS = [
  { mbps: 0 },
  { mbps: 5 },
  { mbps: 10 },
  { mbps: 25 },
];
const speedOptions = computed(() =>
  SPEED_LIMIT_OPTIONS.map((opt) => ({
    value: opt.mbps,
    label: opt.mbps === 0 ? t('play.ft_speed_limit_unlimited') : `${opt.mbps} MB/s`,
  }))
);

function loadUploadSpeedLimitMbps() {
  try {
    const raw = window.localStorage.getItem(SPEED_LIMIT_STORAGE_KEY);
    if (raw !== null) {
      const parsed = Number(raw);
      if (SPEED_LIMIT_OPTIONS.some((o) => o.mbps === parsed)) {
        return parsed;
      }
    }
  } catch (_) {}
  return 10;
}

const uploadSpeedLimitMbps = ref(loadUploadSpeedLimitMbps());

function setUploadSpeedLimit(mbps) {
  uploadSpeedLimitMbps.value = mbps;
  try {
    window.localStorage.setItem(SPEED_LIMIT_STORAGE_KEY, String(mbps));
  } catch (_) {}
}

const maxFileSize = ref(MAX_FILE_SIZE_BYTES);
const shortcuts = ref([]);
const entries = ref([]);
const showHidden = ref(false);
const searchQuery = ref('');

const shareToSave = savesThroughShareSheet();
/**
 * The file in the save bar.
 * @type {import('vue').Ref<{ path: string, name: string, size: number, status: 'idle' | 'loading' | 'ready' | 'sharing', pct: number, file: File | null } | null>}
 */
const picked = ref(null);
/** @type {AbortController | null} */
let saveController = null;

const pickedStatus = computed(() => {
  if (!picked.value) return '';
  if (picked.value.status === 'loading') return t('play.ft_save_loading', { pct: picked.value.pct });
  if (picked.value.status === 'ready') return t('play.ft_save_ready');
  return formatFileSize(picked.value.size);
});

const drawerDragActive = ref(false);
let drawerDragDepth = 0;

let nextQueueId = 1;
const queue = reactive([]);
let workerRunning = false;
let navSeq = 0;

const activeCount = computed(() =>
  queue.filter((item) => item.status === 'uploading' || item.status === 'queued').length
);

const hasFinishedItems = computed(() =>
  queue.some((item) => item.status === 'done' || item.status === 'error' || item.status === 'cancelled')
);

watch(activeCount, (count) => {
  emit('queue-change', count);
});

const breadcrumbs = computed(() => {
  if (!relPath.value || !rootPath.value) return [];
  const parts = relPath.value.split(/[\\/]+/).filter(Boolean);
  const out = [];
  let relAcc = '';
  for (const name of parts) {
    relAcc = relAcc ? `${relAcc}/${name}` : name;
    out.push({ name, path: `~/${relAcc}` });
  }
  return out;
});

const displayTargetDir = computed(() => currentPath.value || defaultUploadDir.value);

const filteredEntries = computed(() => {
  const q = searchQuery.value.trim().toLowerCase();
  if (!q) return entries.value;
  return entries.value.filter((entry) => String(entry.name || '').toLowerCase().includes(q));
});

function shortcutLabel(key) {
  const map = {
    default: t('play.ft_dir_default'),
    downloads: t('play.ft_dir_downloads'),
    desktop: t('play.ft_dir_desktop'),
    documents: t('play.ft_dir_documents'),
    home: t('play.ft_dir_home'),
  };
  return map[key] || key;
}

function getExt(name) {
  const idx = String(name || '').lastIndexOf('.');
  return idx > 0 ? name.slice(idx + 1).toLowerCase() : '';
}

function isImageFile(name) {
  return ['png', 'jpg', 'jpeg', 'gif', 'webp', 'bmp', 'heic', 'svg'].includes(getExt(name));
}

function isSheetFile(name) {
  return ['xls', 'xlsx', 'csv', 'tsv', 'numbers', 'ods'].includes(getExt(name));
}

function isArchiveFile(name) {
  return ['zip', 'rar', '7z', 'tar', 'gz', 'tgz', 'bz2', 'xz', 'dmg'].includes(getExt(name));
}

function isDocFile(name) {
  return ['pdf', 'doc', 'docx', 'ppt', 'pptx', 'txt', 'md', 'rtf', 'pages', 'key', 'json', 'xml', 'yaml', 'yml'].includes(getExt(name));
}

async function navigateTo(targetPath = '') {
  const seq = ++navSeq;
  loading.value = true;
  errorMsg.value = '';
  try {
    const data = await listFiles(targetPath, { includeHidden: showHidden.value });
    if (seq !== navSeq) return;
    const cameFrom = currentPath.value;
    const focusInList = Boolean(listRef.value?.contains(document.activeElement));
    rootPath.value = data.root || '';
    currentPath.value = data.path || '';
    relPath.value = data.relPath || '';
    parentPath.value = data.parent || '';
    defaultUploadDir.value = data.defaultUploadDir || '';
    isCustomDefaultDir.value = Boolean(data.isCustomDefaultDir);
    if (!dirConfigOpen.value) {
      defaultDirDraft.value = defaultUploadDir.value;
    }
    emit('default-dir-change', defaultUploadDir.value);
    if (Number(data.maxFileSize) > 0) {
      maxFileSize.value = Number(data.maxFileSize);
    }
    shortcuts.value = Array.isArray(data.shortcuts) ? data.shortcuts : [];
    entries.value = Array.isArray(data.entries) ? data.entries : [];
    searchQuery.value = '';
    if (focusInList) {
      await nextTick();
      focusEntry(cameFrom);
    }
  } catch (err) {
    if (seq !== navSeq) return;
    errorMsg.value = requestErrorText(err, t, 'play.ft_load_failed');
  } finally {
    if (seq === navSeq) {
      loading.value = false;
    }
  }
}

/** The focused row is gone after opening a folder. Going up lands on the folder just left. */
function focusEntry(path) {
  const rows = listRows();
  (rows.find((row) => row.dataset.path === path) || rows[0] || listRef.value)?.focus();
}

function listRows() {
  /** @type {NodeListOf<HTMLElement> | undefined} */
  const found = listRef.value?.querySelectorAll('.ft-entry-main');
  return [...(found || [])];
}

function onArrow(e, step) {
  if (e.target instanceof HTMLInputElement && e.target !== searchInputRef.value) return;
  const rows = listRows();
  const next = nextRowIndex({ current: rows.indexOf(e.target), count: rows.length, step });
  if (next === null) return;
  e.preventDefault();
  rows[next].focus();
}

function onBackspace(e) {
  if (e.target instanceof HTMLInputElement || !parentPath.value || loading.value) return;
  e.preventDefault();
  navigateTo(parentPath.value);
}

function refresh() {
  navigateTo(currentPath.value);
}

async function toggleHidden() {
  showHidden.value = !showHidden.value;
  emit('toast', t(showHidden.value ? 'play.ft_hidden_shown' : 'play.ft_hidden_concealed'));
  await navigateTo(currentPath.value);
}

function toggleDirConfig() {
  dirConfigOpen.value = !dirConfigOpen.value;
  if (dirConfigOpen.value) {
    defaultDirDraft.value = defaultUploadDir.value;
  }
}

async function applyDefaultDir(rawDir) {
  if (!props.canConfigureUploadDir) return;
  savingDefaultDir.value = true;
  errorMsg.value = '';
  try {
    const res = await setDefaultUploadDir(rawDir);
    defaultUploadDir.value = res.defaultUploadDir || '';
    isCustomDefaultDir.value = Boolean(res.isCustomDefaultDir);
    defaultDirDraft.value = defaultUploadDir.value;
    dirConfigOpen.value = false;
    emit('default-dir-change', defaultUploadDir.value);
    emit('toast', t('play.ft_default_dir_saved', { dir: defaultUploadDir.value }));
    await navigateTo(res.defaultUploadDir || '');
  } catch (err) {
    errorMsg.value = requestErrorText(err, t, 'play.ft_default_dir_failed');
  } finally {
    savingDefaultDir.value = false;
  }
}

function saveDefaultDir() {
  applyDefaultDir(defaultDirDraft.value.trim());
}

function resetDefaultDir() {
  applyDefaultDir('');
}

function pinCurrentAsDefault() {
  if (!currentPath.value) return;
  applyDefaultDir(currentPath.value);
}

function triggerFilePicker() {
  fileInputRef.value?.click();
}

function onFileInputChange(e) {
  const files = e.target?.files;
  if (files && files.length > 0) {
    enqueueFiles(files, currentPath.value);
  }
  if (e.target) {
    e.target.value = '';
  }
}

function onEntryClick(entry) {
  if (entry.isDir) {
    navigateTo(entry.path);
  } else if (shareToSave || window.matchMedia?.('(pointer: coarse)').matches) {
    pick(entry);
  } else {
    startDownload(entry);
  }
}

function startDownload({ path, name }) {
  const a = document.createElement('a');
  a.href = buildDownloadUrl(path);
  a.download = name;
  a.style.display = 'none';
  document.body.appendChild(a);
  a.click();
  document.body.removeChild(a);
}

function pick({ path, name, size }) {
  dropPicked();
  picked.value = { path, name, size, status: 'idle', pct: 0, file: null };
}

function dropPicked() {
  saveController?.abort();
  saveController = null;
  picked.value = null;
}

function pickAndSave(entry) {
  pick(entry);
  savePicked();
}

async function savePicked() {
  const item = picked.value;
  if (!item) return;
  if (!shareToSave) {
    startDownload(item);
    dropPicked();
    return;
  }
  errorMsg.value = '';
  if (!item.file) {
    if (item.size > MAX_SHARE_SIZE_BYTES || !navigator.share) {
      errorMsg.value = navigator.share
        ? t('play.ft_save_too_large', { maxMb: MAX_SHARE_SIZE_BYTES / (1024 * 1024) })
        : t('play.ft_save_unsupported');
      return;
    }
    const controller = new AbortController();
    saveController = controller;
    item.status = 'loading';
    item.pct = 0;
    try {
      item.file = await fetchFile(item.path, item.name, {
        signal: controller.signal,
        onProgress: (pct) => {
          item.pct = pct;
        },
      });
    } catch (err) {
      if (picked.value !== item) return;
      item.status = 'idle';
      errorMsg.value = requestErrorText(err, t, 'play.ft_save_failed');
      return;
    }
  }
  if (picked.value !== item) return;
  item.status = 'sharing';
  try {
    await navigator.share({ files: [item.file] });
    if (picked.value === item) dropPicked();
  } catch (err) {
    if (picked.value !== item) return;
    item.status = 'ready';
    // NotAllowedError: reading took longer than the tap stays valid, so the next tap opens the
    // sheet. AbortError: the user closed it.
    if (err?.name !== 'NotAllowedError' && err?.name !== 'AbortError') {
      errorMsg.value = t('play.ft_save_failed');
    }
  }
}

function hasDraggedFiles(e) {
  const types = e.dataTransfer?.types;
  if (!types) return false;
  return Array.from(types).includes('Files');
}

function onDragEnter(e) {
  if (!hasDraggedFiles(e)) return;
  drawerDragDepth += 1;
  drawerDragActive.value = true;
}

function onDragOver(e) {
  if (!hasDraggedFiles(e)) return;
  if (e.dataTransfer) {
    e.dataTransfer.dropEffect = 'copy';
  }
  drawerDragActive.value = true;
}

function onDragLeave(e) {
  if (!hasDraggedFiles(e)) return;
  drawerDragDepth = Math.max(0, drawerDragDepth - 1);
  if (drawerDragDepth === 0) {
    drawerDragActive.value = false;
  }
}

function onDrop(e) {
  drawerDragDepth = 0;
  drawerDragActive.value = false;
  const files = e.dataTransfer?.files;
  if (files && files.length > 0) {
    enqueueFiles(files, currentPath.value);
  }
}

function enqueueFiles(fileList, targetDir = '') {
  const arr = Array.from(fileList || []).filter((f) => f && typeof f.name === 'string');
  if (arr.length === 0) return 0;

  const resolvedDir = targetDir || (props.open ? currentPath.value : '') || '';
  let added = 0;
  let firstQueuedName = '';

  for (const file of arr) {
    const item = reactive({
      id: nextQueueId++,
      file,
      dir: resolvedDir,
      name: file.name,
      savedName: '',
      size: file.size,
      loaded: 0,
      pct: 0,
      status: 'queued',
      error: '',
      controller: null,
    });

    if (file.size > maxFileSize.value) {
      item.status = 'error';
      item.error = t('play.ft_too_large', {
        maxMb: Math.round(maxFileSize.value / (1024 * 1024)),
      });
    } else {
      added += 1;
      if (!firstQueuedName) {
        firstQueuedName = file.name;
      }
    }
    queue.unshift(item);
  }

  for (let i = queue.length - 1; i >= 0 && queue.length > 30; i -= 1) {
    if (queue[i].status !== 'uploading' && queue[i].status !== 'queued') {
      queue.splice(i, 1);
    }
  }

  if (added > 0) {
    if (!props.open) {
      emit(
        'toast',
        added === 1
          ? t('play.ft_toast_uploading_one', { name: firstQueuedName })
          : t('play.ft_toast_uploading_many', { count: added })
      );
    }
    processQueue();
  } else if (!props.open) {
    emit(
      'toast',
      t('play.ft_too_large', { maxMb: Math.round(maxFileSize.value / (1024 * 1024)) })
    );
  }

  return added;
}

async function processQueue() {
  if (workerRunning) return;
  workerRunning = true;
  try {
    while (true) {
      // Process oldest queued item first (FIFO)
      const nextItem = [...queue].reverse().find((it) => it.status === 'queued');
      if (!nextItem) break;

      const controller = new AbortController();
      nextItem.controller = controller;
      nextItem.status = 'uploading';
      nextItem.error = '';
      nextItem.pct = 0;

      try {
        const maxBytesPerSecond = uploadSpeedLimitMbps.value > 0 ? uploadSpeedLimitMbps.value * 1000 * 1000 : 0;
        const res = await uploadFileChunked(nextItem.file, {
          dir: nextItem.dir,
          maxFileSize: maxFileSize.value,
          maxBytesPerSecond,
          signal: controller.signal,
          onProgress: ({ loaded, pct }) => {
            nextItem.loaded = loaded;
            nextItem.pct = pct;
          },
        });
        nextItem.status = 'done';
        nextItem.pct = 100;
        nextItem.savedName = res.filename || nextItem.name;
        const savedPath = res.path || nextItem.savedName;
        emit('toast', t('play.ft_toast_uploaded', { path: savedPath }));
        if (props.open && (!nextItem.dir || nextItem.dir === currentPath.value)) {
          navigateTo(currentPath.value);
        }
      } catch (err) {
        if (controller.signal.aborted || err?.name === 'AbortError') {
          nextItem.status = 'cancelled';
          nextItem.error = '';
        } else {
          nextItem.status = 'error';
          nextItem.error = requestErrorText(err, t, 'play.ft_upload_failed');
          emit('toast', `${nextItem.name}: ${nextItem.error}`);
        }
      } finally {
        nextItem.controller = null;
      }
    }
  } finally {
    workerRunning = false;
  }
}

function cancelItem(item) {
  if (item.status === 'queued') {
    item.status = 'cancelled';
  } else if (item.status === 'uploading') {
    item.controller?.abort();
  }
}

function retryItem(item) {
  if (!item.file) return;
  item.status = 'queued';
  item.error = '';
  item.pct = 0;
  processQueue();
}

function clearFinished() {
  for (let i = queue.length - 1; i >= 0; i -= 1) {
    if (queue[i].status !== 'uploading' && queue[i].status !== 'queued') {
      queue.splice(i, 1);
    }
  }
}

function containsNode(node) {
  return Boolean(drawerRef.value?.containsNode(node));
}

watch(
  () => props.open,
  (isOpen) => {
    if (isOpen) {
      navigateTo(currentPath.value);
    } else {
      drawerDragDepth = 0;
      drawerDragActive.value = false;
      dropPicked();
    }
  }
);

onBeforeUnmount(() => {
  navSeq += 1;
  dropPicked();
  for (const item of queue) {
    if (item.status === 'queued') {
      item.status = 'cancelled';
    } else if (item.status === 'uploading') {
      item.controller?.abort();
    }
  }
});

defineExpose({
  enqueueFiles,
  containsNode,
  focus: () => drawerRef.value?.focus(),
  refresh,
});
</script>

<style scoped>
:deep(.ft-drawer-drop-active) {
  border-color: var(--play-border-accent-strong);
}

:deep(.ft-body-shell) {
  overflow: hidden;
  font-size: var(--play-font-body);
}

.ft-dir-config {
  padding: var(--play-space-5);
  border-bottom: 1px solid var(--play-border);
  background: var(--play-surface-subtle);
  display: flex;
  flex-direction: column;
  gap: 6px;
}

.ft-dir-config-header {
  display: flex;
  align-items: center;
  justify-content: space-between;
  font-size: var(--play-font-body);
  font-weight: 500;
  color: var(--play-text-secondary);
}

.ft-dir-config-row {
  display: flex;
  align-items: center;
  gap: 6px;
}

.ft-dir-input {
  flex: 1;
  user-select: text;
}

.ft-dir-config-hint {
  font-size: var(--play-font-note);
  color: var(--play-text-muted);
}

.ft-hidden-input {
  display: none;
}

.ft-status-ok {
  color: var(--play-ok);
}

.ft-status-err {
  color: var(--play-danger-text);
}

.ft-queue {
  border-bottom: 1px solid var(--play-border);
  background: var(--play-surface-subtle);
  padding: 8px 12px;
  max-height: 145px;
  overflow-y: auto;
}

.ft-queue-header {
  display: flex;
  align-items: center;
  justify-content: space-between;
  font-size: var(--play-font-note);
  color: var(--play-text-muted);
  margin-bottom: 6px;
}

.ft-queue-list {
  display: flex;
  flex-direction: column;
  gap: 6px;
}

.ft-queue-item {
  display: flex;
  flex-direction: column;
  gap: 3px;
}

.ft-queue-row {
  display: flex;
  align-items: center;
  gap: 6px;
}

.ft-queue-name {
  flex: 1;
  min-width: 0;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
  font-size: var(--play-font-body);
}

.ft-queue-meta {
  font-size: var(--play-font-note);
  color: var(--play-text-muted);
  display: inline-flex;
  align-items: center;
}

.ft-progress-track {
  height: 4px;
  border-radius: 999px;
  background: rgba(255, 255, 255, 0.12);
  overflow: hidden;
}

.ft-progress-fill {
  height: 100%;
  background: var(--play-accent);
  transition: width 0.12s linear;
}

.ft-queue-err {
  font-size: var(--play-font-note);
  color: var(--play-danger-text);
}

.ft-shortcuts {
  padding: var(--play-space-3) var(--play-space-5) 0;
}

.ft-nav {
  padding: 6px 12px 8px;
  display: flex;
  flex-direction: column;
  gap: 6px;
  border-bottom: 1px solid var(--play-border);
}

.ft-path-row {
  display: flex;
  align-items: center;
  gap: 6px;
}

.ft-breadcrumb {
  flex: 1;
  min-width: 0;
  display: flex;
  align-items: center;
  gap: 2px;
  overflow-x: auto;
  white-space: nowrap;
  scrollbar-width: none;
  font-size: var(--play-font-body);
  color: var(--play-text-muted);
}

.ft-breadcrumb::-webkit-scrollbar {
  display: none;
}

.ft-crumb-root,
.ft-crumb-btn {
  border: none;
  background: transparent;
  color: var(--play-text-secondary);
  padding: 1px 3px;
  border-radius: 4px;
  cursor: pointer;
  font-size: var(--play-font-body);
}

.ft-crumb-root:hover,
.ft-crumb-btn:hover {
  background: var(--play-surface-control);
  color: var(--play-text);
}

.ft-crumb-btn.current {
  color: var(--play-text);
  font-weight: 500;
}

.ft-crumb-sep {
  opacity: 0.45;
}

.ft-search-row {
  display: flex;
  align-items: center;
  gap: var(--play-space-3);
  height: var(--play-control-h);
  padding: 0 0 0 var(--play-space-4);
  border-radius: var(--play-radius-control);
  border: 1px solid var(--play-border);
  background: var(--play-surface-input);
}

.ft-search-row:focus-within {
  border-color: var(--play-border-accent-strong);
}

.ft-search-icon {
  color: var(--play-text-muted);
  flex-shrink: 0;
}

.ft-search-input {
  flex: 1;
  min-width: 0;
  border: none;
  outline: none;
  background: transparent;
  color: var(--play-text);
  font-size: var(--play-font-field);
  user-select: text;
}

.ft-search-input::placeholder {
  color: var(--play-text-muted);
}

.ft-error {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  padding: 7px 12px;
  background: var(--play-danger-soft);
  border-bottom: 1px solid var(--play-danger-soft-border);
  color: var(--play-danger-text);
  font-size: var(--play-font-body);
}

.ft-list {
  flex: 1;
  min-height: 0;
  overflow-y: auto;
  padding: 6px;
}

.ft-empty {
  padding: 36px 16px;
  text-align: center;
  color: var(--play-text-muted);
  font-size: var(--play-font-body);
}

.ft-entry {
  display: flex;
  align-items: center;
  gap: var(--play-space-4);
  min-height: 48px;
  padding: var(--play-space-2) var(--play-space-3);
  border-radius: var(--play-radius-control);
  cursor: pointer;
  transition: background 0.12s ease;
}

.ft-entry:hover {
  background: var(--play-surface-control);
}

.ft-entry-main {
  flex: 1;
  min-width: 0;
  align-self: stretch;
  display: flex;
  align-items: center;
  gap: var(--play-space-4);
  /* Keeps the focus ring off the icon without moving it. */
  margin-left: calc(-1 * var(--play-space-2));
  padding: 0 var(--play-space-2);
  border: 0;
  border-radius: 4px;
  background: transparent;
  color: inherit;
  font: inherit;
  text-align: left;
  cursor: pointer;
}

.ft-entry-icon {
  flex-shrink: 0;
  display: flex;
  align-items: center;
  justify-content: center;
}

.ft-icon-folder {
  color: #60a5fa;
}

.ft-icon-doc {
  color: #93c5fd;
}

.ft-icon-sheet {
  color: #4ade80;
}

.ft-icon-img {
  color: #f472b6;
}

.ft-icon-archive {
  color: #fbbf24;
}

.ft-icon-file {
  color: var(--play-text-secondary);
}

.ft-entry-info {
  flex: 1;
  display: flex;
  flex-direction: column;
  min-width: 0;
}

.ft-entry-name {
  font-size: var(--play-font-body);
  color: var(--play-text);
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.ft-entry-sub {
  font-size: var(--play-font-note);
  color: var(--play-text-muted);
  display: flex;
  align-items: center;
  gap: 5px;
}

.ft-dot {
  opacity: 0.5;
}

.ft-dir-chevron {
  flex-shrink: 0;
  color: var(--play-text-muted);
}

.ft-save {
  display: flex;
  align-items: center;
  gap: var(--play-space-3);
  padding: var(--play-space-4) var(--play-space-5);
  border-top: 1px solid var(--play-border);
  background: var(--play-surface-subtle);
}

.ft-save-info {
  flex: 1;
  min-width: 0;
  display: flex;
  flex-direction: column;
}

.ft-save-name {
  font-size: var(--play-font-body);
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.ft-footer-text {
  text-align: center;
}

.ft-drop-mask {
  position: absolute;
  inset: 0;
  z-index: 10;
  background: var(--play-surface-drawer);
  border: 2px dashed var(--play-border-accent-strong);
  border-radius: var(--play-radius-drawer);
  display: flex;
  flex-direction: column;
  align-items: center;
  justify-content: center;
  gap: 8px;
  color: var(--play-text);
  pointer-events: none;
}

.ft-drop-mask-text {
  font-size: var(--play-font-title);
  font-weight: 600;
}

.ft-drop-mask-sub {
  font-size: var(--play-font-note);
  color: var(--play-accent-text);
}

</style>
