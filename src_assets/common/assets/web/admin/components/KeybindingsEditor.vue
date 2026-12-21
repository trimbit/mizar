<script setup lang="ts">
import { computed, onBeforeUnmount, ref } from 'vue';
import { useI18n } from 'vue-i18n';
import { ArrowRight, Keyboard, Plus, Trash2 } from 'lucide-vue-next';

interface KeyOption {
  vk: number;
  label: string;
}

interface KeyGroup {
  id: string;
  keys: KeyOption[];
}

interface BindingPair {
  from: number;
  to: number;
}

const props = defineProps<{
  modelValue: string;
}>();

const emit = defineEmits<{
  (e: 'update:modelValue', value: string): void;
}>();

const { t } = useI18n();

const KEY_GROUPS: KeyGroup[] = [
  {
    id: 'modifiers',
    keys: [
      { vk: 0xA0, label: 'Left Shift' },
      { vk: 0xA1, label: 'Right Shift' },
      { vk: 0xA2, label: 'Left Ctrl' },
      { vk: 0xA3, label: 'Right Ctrl' },
      { vk: 0xA4, label: 'Left Alt / Option' },
      { vk: 0xA5, label: 'Right Alt / Option' },
      { vk: 0x5B, label: 'Left Win / Command' },
      { vk: 0x5C, label: 'Right Win / Command' },
      { vk: 0x14, label: 'Caps Lock' },
      { vk: 0x10, label: 'Shift (Any)' },
      { vk: 0x11, label: 'Ctrl (Any)' },
      { vk: 0x12, label: 'Alt (Any)' },
    ],
  },
  {
    id: 'navigation',
    keys: [
      { vk: 0x1B, label: 'Escape' },
      { vk: 0x09, label: 'Tab' },
      { vk: 0x20, label: 'Space' },
      { vk: 0x0D, label: 'Enter' },
      { vk: 0x08, label: 'Backspace' },
      { vk: 0x2E, label: 'Delete' },
      { vk: 0x2D, label: 'Insert' },
      { vk: 0x24, label: 'Home' },
      { vk: 0x23, label: 'End' },
      { vk: 0x21, label: 'Page Up' },
      { vk: 0x22, label: 'Page Down' },
      { vk: 0x26, label: 'Arrow Up' },
      { vk: 0x28, label: 'Arrow Down' },
      { vk: 0x25, label: 'Arrow Left' },
      { vk: 0x27, label: 'Arrow Right' },
    ],
  },
  {
    id: 'function',
    keys: Array.from({ length: 12 }, (_, i) => ({ vk: 0x70 + i, label: `F${i + 1}` })),
  },
  {
    id: 'letters',
    keys: Array.from({ length: 26 }, (_, i) => ({
      vk: 0x41 + i,
      label: String.fromCharCode(65 + i),
    })),
  },
  {
    id: 'digits',
    keys: Array.from({ length: 10 }, (_, i) => ({
      vk: 0x30 + i,
      label: String(i),
    })),
  },
  {
    id: 'punctuation',
    keys: [
      { vk: 0xC0, label: '` / ~' },
      { vk: 0xBD, label: '- / _' },
      { vk: 0xBB, label: '= / +' },
      { vk: 0xDB, label: '[ / {' },
      { vk: 0xDD, label: '] / }' },
      { vk: 0xDC, label: '\\ / |' },
      { vk: 0xBA, label: '; / :' },
      { vk: 0xDE, label: "' / \"" },
      { vk: 0xBC, label: ', / <' },
      { vk: 0xBE, label: '. / >' },
      { vk: 0xBF, label: '/ / ?' },
    ],
  },
];

const KNOWN_VKS = new Set(KEY_GROUPS.flatMap((g) => g.keys.map((k) => k.vk)));

const CODE_TO_VK: Record<string, number> = {
  ShiftLeft: 0xA0,
  ShiftRight: 0xA1,
  ControlLeft: 0xA2,
  ControlRight: 0xA3,
  AltLeft: 0xA4,
  AltRight: 0xA5,
  MetaLeft: 0x5B,
  MetaRight: 0x5C,
  CapsLock: 0x14,
  Escape: 0x1B,
  Tab: 0x09,
  Space: 0x20,
  Enter: 0x0D,
  NumpadEnter: 0x0D,
  Backspace: 0x08,
  Delete: 0x2E,
  Insert: 0x2D,
  Home: 0x24,
  End: 0x23,
  PageUp: 0x21,
  PageDown: 0x22,
  ArrowUp: 0x26,
  ArrowDown: 0x28,
  ArrowLeft: 0x25,
  ArrowRight: 0x27,
  Backquote: 0xC0,
  Minus: 0xBD,
  Equal: 0xBB,
  BracketLeft: 0xDB,
  BracketRight: 0xDD,
  Backslash: 0xDC,
  Semicolon: 0xBA,
  Quote: 0xDE,
  Comma: 0xBC,
  Period: 0xBE,
  Slash: 0xBF,
};

for (let i = 0; i < 26; i++) {
  CODE_TO_VK[`Key${String.fromCharCode(65 + i)}`] = 0x41 + i;
}
for (let i = 0; i < 10; i++) {
  CODE_TO_VK[`Digit${i}`] = 0x30 + i;
}
for (let i = 1; i <= 12; i++) {
  CODE_TO_VK[`F${i}`] = 0x6F + i;
}

function formatHex(vk: number): string {
  return `0x${vk.toString(16).toUpperCase().padStart(2, '0')}`;
}

function parsePairs(raw: string): BindingPair[] {
  const matches = String(raw || '').match(/0x[0-9a-fA-F]+|\d+/g);
  if (!matches || matches.length < 2) return [];
  const nums = matches.map((token) => Number.parseInt(token, token.toLowerCase().startsWith('0x') ? 16 : 10));
  const out: BindingPair[] = [];
  for (let i = 0; i + 1 < nums.length; i += 2) {
    const from = nums[i];
    const to = nums[i + 1];
    if (Number.isInteger(from) && Number.isInteger(to) && from > 0 && to > 0 && from <= 0xFF && to <= 0xFF) {
      out.push({ from, to });
    }
  }
  return out;
}

function serializePairs(list: BindingPair[]): string {
  if (!list.length) return '';
  return `[${list.flatMap((p) => [formatHex(p.from), formatHex(p.to)]).join(', ')}]`;
}

const pairs = computed<BindingPair[]>(() => parsePairs(props.modelValue));
const recording = ref<{ idx: number; side: 'from' | 'to' } | null>(null);

function commit(next: BindingPair[]) {
  emit('update:modelValue', serializePairs(next));
}

function addPair() {
  stopRecording();
  commit([...pairs.value, { from: 0x14, to: 0xA2 }]);
}

function removePair(idx: number) {
  stopRecording();
  const next = pairs.value.slice();
  next.splice(idx, 1);
  commit(next);
}

function updateKey(idx: number, side: 'from' | 'to', vk: number) {
  const next = pairs.value.map((p, i) => (i === idx ? { ...p, [side]: vk } : p));
  commit(next);
}

function handleRecordKeydown(event: KeyboardEvent) {
  if (!recording.value) return;
  event.preventDefault();
  event.stopPropagation();
  const vk = CODE_TO_VK[event.code];
  if (!vk) return;
  const { idx, side } = recording.value;
  stopRecording();
  updateKey(idx, side, vk);
}

function stopRecording() {
  if (!recording.value) return;
  recording.value = null;
  window.removeEventListener('keydown', handleRecordKeydown, true);
}

function toggleRecord(idx: number, side: 'from' | 'to') {
  if (recording.value?.idx === idx && recording.value?.side === side) {
    stopRecording();
    return;
  }
  stopRecording();
  recording.value = { idx, side };
  window.addEventListener('keydown', handleRecordKeydown, true);
}

onBeforeUnmount(() => {
  stopRecording();
});
</script>

<template>
  <div class="kb-editor">
    <div v-if="!pairs.length" class="mz-hint kb-empty">{{ t('settings.keybindings.empty') }}</div>

    <div v-for="(pair, idx) in pairs" :key="idx" class="kb-row">
      <div class="kb-slot">
        <select
          class="mz-select"
          :aria-label="t('settings.keybindings.from')"
          :value="pair.from"
          @change="updateKey(idx, 'from', Number(($event.target as HTMLSelectElement).value))"
        >
          <option v-if="!KNOWN_VKS.has(pair.from)" :value="pair.from">{{ formatHex(pair.from) }}</option>
          <optgroup v-for="group in KEY_GROUPS" :key="group.id" :label="t('settings.keybindings.groups.' + group.id)">
            <option v-for="k in group.keys" :key="k.vk" :value="k.vk">{{ k.label }}</option>
          </optgroup>
        </select>
        <button
          type="button"
          class="mz-btn mz-btn-sm kb-rec"
          :class="{ active: recording?.idx === idx && recording?.side === 'from' }"
          :title="t('settings.keybindings.recordHint')"
          @click="toggleRecord(idx, 'from')"
        >
          <Keyboard :size="13" />
          {{ recording?.idx === idx && recording?.side === 'from' ? t('settings.keybindings.pressKey') : t('settings.keybindings.record') }}
        </button>
      </div>

      <ArrowRight :size="14" class="kb-arrow" />

      <div class="kb-slot">
        <select
          class="mz-select"
          :aria-label="t('settings.keybindings.to')"
          :value="pair.to"
          @change="updateKey(idx, 'to', Number(($event.target as HTMLSelectElement).value))"
        >
          <option v-if="!KNOWN_VKS.has(pair.to)" :value="pair.to">{{ formatHex(pair.to) }}</option>
          <optgroup v-for="group in KEY_GROUPS" :key="group.id" :label="t('settings.keybindings.groups.' + group.id)">
            <option v-for="k in group.keys" :key="k.vk" :value="k.vk">{{ k.label }}</option>
          </optgroup>
        </select>
        <button
          type="button"
          class="mz-btn mz-btn-sm kb-rec"
          :class="{ active: recording?.idx === idx && recording?.side === 'to' }"
          :title="t('settings.keybindings.recordHint')"
          @click="toggleRecord(idx, 'to')"
        >
          <Keyboard :size="13" />
          {{ recording?.idx === idx && recording?.side === 'to' ? t('settings.keybindings.pressKey') : t('settings.keybindings.record') }}
        </button>
      </div>

      <button type="button" class="mz-btn mz-btn-danger mz-btn-sm mz-btn-icon" :title="t('common.delete')" @click="removePair(idx)">
        <Trash2 :size="14" />
      </button>
    </div>

    <div class="kb-footer">
      <button type="button" class="mz-btn mz-btn-sm" @click="addPair">
        <Plus :size="13" />
        {{ t('settings.keybindings.add') }}
      </button>
    </div>
  </div>
</template>

<style scoped>
.kb-editor { display: flex; flex-direction: column; gap: 8px; margin-top: 6px; }
.kb-empty { font-size: 12px; }
.kb-row { display: flex; flex-wrap: wrap; align-items: center; gap: 8px; }
.kb-slot { display: flex; align-items: center; gap: 6px; flex: 1 1 200px; min-width: 0; }
.kb-slot .mz-select { flex: 1; min-width: 120px; }
.kb-rec { white-space: nowrap; }
.kb-rec.active { color: var(--mz-accent); border-color: var(--mz-accent); background: var(--mz-accent-soft); }
.kb-arrow { color: var(--mz-text-muted); flex: none; }
.kb-footer { display: flex; justify-content: flex-start; padding-top: 2px; }
</style>
