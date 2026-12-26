import { computed, ref, watch } from 'vue';
import { useI18n } from 'vue-i18n';
import { mizarBridge } from './mizarBridge';
import { PAGES, type PageName } from './pages';
import type { PageTarget } from './router';

/** Tabs of a page and the open one. A link or a search result can ask for a tab, also while the page is open. */
export function usePageTab(page: () => PageName, target: () => PageTarget | undefined) {
  const { t } = useI18n();
  const tabs = computed(() => PAGES[page()].sections
    .filter((section) => !section.native || mizarBridge.isNative)
    .map(({ id, label, icon }) => ({ id, icon, label: t(label) })));
  const initial = () => {
    const wanted = target()?.tab;
    return tabs.value.some((tab) => tab.id === wanted) ? wanted! : tabs.value[0]!.id;
  };
  const tab = ref(initial());
  watch([page, target], ([name, next], [previous]) => {
    if (next?.tab || name !== previous) tab.value = initial();
  });
  return { tabs, tab };
}
