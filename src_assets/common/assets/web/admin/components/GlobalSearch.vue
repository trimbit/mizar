<script setup lang="ts">
import { computed, nextTick, onBeforeUnmount, onMounted, ref, shallowRef } from 'vue';
import { useI18n } from 'vue-i18n';
import { AppWindow, FileText, MonitorPlay, MonitorSmartphone, Search, SearchX, Settings2, SquareArrowOutUpRight } from 'lucide-vue-next';
import { api } from '../lib/api';
import { ensureLocale } from '../i18n';
import { buildDefaultsMap, isFieldVisible, type ConfigSchema } from '../lib/configSchema';
import type { AdminRouteName, RouteTarget } from '../lib/router';
import {
  consoleEntries, playEntries, searchEntries,
  type SearchEntry, type SearchGroup, type SearchSources, type TextOf,
} from '../lib/searchIndex';

/** The only search box of the console: pages, settings, apps, clients, log lines and past streams. */
const props = defineProps<{ route: AdminRouteName; isNative: boolean; playOnly?: boolean }>();
const emit = defineEmits<{ (e: 'navigate', target: RouteTarget): void }>();

const LIMIT = 8;
const icons = {
  pages: SquareArrowOutUpRight, settings: Settings2, play: MonitorPlay, apps: AppWindow, clients: MonitorSmartphone, content: FileText,
};
const i18n = useI18n();
const { t, te, locale } = i18n;
const input = ref<HTMLInputElement>();
const list = ref<HTMLElement>();
const query = ref('');
const open = ref(false);
const selected = ref(0);
const incomplete = ref(false);
const sources = shallowRef<SearchSources>({ fields: [], apps: [], appIds: [], clients: [], browsers: [] });
const shortcut = /Mac|iPhone|iPad/.test(navigator.platform) ? '⌘K' : 'Ctrl K';

// Counts loaded languages, because vue-i18n does not tell the index when texts are added for a language that is not shown.
const languagesLoaded = ref(0);
// The host is a Mac, so the key that some texts name is Cmd.
const text: TextOf = (key, language) => te(key, language ?? locale.value) ? t(key, { key: 'Cmd' }, { locale: language ?? locale.value }) : '';
const entries = computed(() => {
  void languagesLoaded.value;
  return props.playOnly ? playEntries(text) : consoleEntries(sources.value, text, props.isNative);
});
const term = computed(() => query.value.trim());
const groups = computed(() => {
  if (!term.value) return [];
  const found = searchEntries(entries.value, term.value);
  const result = (['pages', 'settings', 'play', 'apps', 'clients'] as SearchGroup[]).map((id) => {
    const all = found.filter((entry) => entry.group === id);
    return { id, entries: all.slice(0, LIMIT), more: Math.max(0, all.length - LIMIT) };
  });
  if (!props.playOnly) {
    const content = { id: 'content' as const, more: 0, entries: [
      contentEntry('logs', 'engine', 'search.inLogs'),
      contentEntry('overview', 'history', 'search.inHistory'),
    ] };
    // Someone who reads the log most likely looks for a line in it.
    if (props.route === 'logs') result.unshift(content);
    else result.push(content);
  }
  return result.filter((group) => group.entries.length);
});
function contentEntry(route: AdminRouteName, tab: string, label: string): SearchEntry {
  return {
    id: 'content-' + route, group: 'content', title: t(label, { query: term.value }), place: t('nav.' + route), words: '',
    target: { route, tab, query: term.value },
  };
}
const options = computed(() => groups.value.flatMap((group) => group.entries));
const nothingFound = computed(() => options.value.every((entry) => entry.group === 'content'));
const showing = computed(() => open.value && !!term.value);

let request = 0;
async function load() {
  // Pages load only their own language, but names are found in both. Without the other one, search still works.
  for (const language of ['zh', 'en'] as const) ensureLocale(i18n, language).then(() => languagesLoaded.value++, () => {});
  if (props.playOnly) return;
  const id = ++request;
  const [config, apps, clients] = await Promise.allSettled([api.getConfig(), api.getApps(), api.getClients()]);
  if (id !== request) return;
  incomplete.value = [config, apps, clients].some((result) => result.status === 'rejected');
  const next = { ...sources.value };
  if (config.status === 'fulfilled') {
    const schema = config.value.schema as ConfigSchema | undefined;
    const defaults = schema?.fields ? buildDefaultsMap(schema) : {};
    next.fields = (schema?.fields ?? []).filter((field) => isFieldVisible(field, config.value, defaults));
  }
  if (apps.status === 'fulfilled') Object.assign(next, { apps: apps.value.apps, appIds: apps.value.appIds });
  if (clients.status === 'fulfilled') Object.assign(next, clients.value);
  sources.value = next;
}
function start() {
  open.value = true;
  void load();
}
function choose(entry: SearchEntry | undefined) {
  if (!entry) return;
  open.value = false;
  query.value = '';
  input.value?.blur();
  emit('navigate', entry.target);
}
function select(index: number) {
  const count = options.value.length;
  if (!count) return;
  selected.value = (index + count) % count;
  void nextTick(() => list.value?.querySelector('[aria-selected="true"]')?.scrollIntoView({ block: 'nearest' }));
}
function onKeydown(event: KeyboardEvent) {
  // Enter and the arrows belong to the input method while it composes a word.
  if (event.isComposing || event.keyCode === 229) return;
  if (event.key === 'ArrowDown') select(selected.value + 1);
  else if (event.key === 'ArrowUp') select(selected.value - 1);
  else if (event.key === 'Enter') choose(options.value[selected.value]);
  else if (event.key === 'Escape' && query.value) query.value = '';
  else if (event.key === 'Escape') input.value?.blur();
  else return;
  event.preventDefault();
  event.stopPropagation();
}
function onShortcut(event: KeyboardEvent) {
  if (event.key.toLowerCase() !== 'k' || !(event.metaKey || event.ctrlKey) || event.shiftKey || event.altKey) return;
  if (document.querySelector('dialog[open], [aria-modal="true"]')) return;
  event.preventDefault();
  input.value?.focus();
  input.value?.select();
}
onMounted(() => window.addEventListener('keydown', onShortcut));
onBeforeUnmount(() => {
  ++request;
  window.removeEventListener('keydown', onShortcut);
});
</script>

<template>
  <div class="global-search" role="search">
    <Search :size="15" class="glass" />
    <input
      ref="input" v-model="query" type="text" class="mz-input" role="combobox" autocomplete="off" autocapitalize="off" spellcheck="false"
      enterkeyhint="go" aria-autocomplete="list" aria-controls="search-results" :aria-expanded="showing"
      :aria-activedescendant="showing && options[selected] ? 'find-' + options[selected].id : undefined"
      :aria-label="t('search.label')" :placeholder="t(playOnly ? 'search.playPlaceholder' : 'search.placeholder')"
      @focus="start" @blur="open = false" @input="open = true; selected = 0" @keydown="onKeydown"
    />
    <kbd v-if="!query" aria-hidden="true">{{ shortcut }}</kbd>
    <div v-show="showing" id="search-results" ref="list" class="mz-popover results" role="listbox" :aria-label="t('search.label')" @mousedown.prevent>
      <p v-if="nothingFound" class="mz-hint note"><SearchX :size="14" />{{ t('search.none') }}</p>
      <div v-for="group in groups" :key="group.id" role="group" :aria-label="t('search.' + group.id)">
        <div class="heading">{{ t('search.' + group.id) }}</div>
        <div
          v-for="entry in group.entries" :id="'find-' + entry.id" :key="entry.id" class="option" role="option"
          :aria-selected="options[selected] === entry" @mousemove="selected = options.indexOf(entry)" @click="choose(entry)"
        >
          <component :is="icons[group.id]" :size="15" />
          <span class="title">{{ entry.title }}</span>
          <code v-if="entry.key">{{ entry.key }}</code>
          <span class="place">{{ entry.place }}</span>
        </div>
        <p v-if="group.more" class="mz-hint note">{{ t('search.more', { count: group.more }) }}</p>
      </div>
      <p v-if="incomplete" class="mz-hint note" role="status">{{ t('search.incomplete') }}</p>
    </div>
  </div>
</template>

<style scoped>
.global-search { position: relative; flex: 0 1 440px; min-width: 0; }
.glass { position: absolute; top: 50%; left: 11px; transform: translateY(-50%); color: var(--mz-text-muted); pointer-events: none; }
.mz-input { width: 100%; padding-inline: 34px 62px; background: var(--mz-surface); text-overflow: ellipsis; }
kbd { position: absolute; top: 50%; right: 9px; transform: translateY(-50%); pointer-events: none; padding: 1px 6px;
  border: 1px solid var(--mz-border); border-radius: 5px; font: inherit; font-size: var(--mz-font-note); color: var(--mz-text-muted); }
.results { position: absolute; top: calc(100% + 6px); left: 50%; width: max(100%, 520px); max-height: min(68vh, 560px); overflow-y: auto; transform: translateX(-50%); }
.heading { padding: 8px 10px 4px; font-size: var(--mz-font-note); font-weight: 500; color: var(--mz-text-muted); }
.option { display: flex; align-items: center; gap: 10px; min-height: var(--mz-control-h); padding: 4px 10px; border-radius: 8px; font-size: var(--mz-font-body); cursor: pointer; }
.option[aria-selected="true"] { background: var(--mz-accent-soft); }
.option svg { flex: none; color: var(--mz-text-muted); }
.title { flex: 0 1 auto; min-width: 0; overflow-wrap: anywhere; }
.option code { flex: 0 1 auto; min-width: 0; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; color: var(--mz-text-muted); }
.place { flex: 1 0 auto; max-width: 50%; margin-left: auto; text-align: right; color: var(--mz-text-muted); font-size: var(--mz-font-note); }
.note { display: flex; align-items: center; gap: 8px; margin: 0; padding: 6px 10px; }
@media (max-width: 860px) {
  .global-search { position: static; display: grid; flex: 1 1 0; align-items: center; }
  .global-search > * { grid-area: 1 / 1; }
  .glass { position: static; justify-self: start; margin-left: 10px; transform: none; z-index: 1; }
  .mz-input { padding-right: 10px; }
  kbd, .option code { display: none; }
  .results { inset: calc(100% + 6px) 10px auto; width: auto; transform: none; }
}
</style>
