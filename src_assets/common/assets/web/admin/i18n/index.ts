import { createI18n } from 'vue-i18n';

export const LOCALE_STORAGE_KEY = 'mizar_locale';
export type SupportedLocale = 'zh' | 'en';

export function normalizeLocale(raw: unknown): SupportedLocale {
  const value = String(raw ?? '').trim().toLowerCase();
  if (value === 'zh' || value.startsWith('zh-') || value.startsWith('zh_')) {
    return 'zh';
  }
  return 'en';
}

export function detectInitialLocale(serverLocale?: string): SupportedLocale {
  if (typeof localStorage !== 'undefined') {
    try {
      const saved = localStorage.getItem(LOCALE_STORAGE_KEY);
      if (saved === 'zh' || saved === 'en') return saved;
    } catch (_) {
      // Ignore storage restrictions.
    }
  }
  if (serverLocale) {
    return normalizeLocale(serverLocale);
  }
  if (typeof navigator !== 'undefined' && navigator.language) {
    return normalizeLocale(navigator.language);
  }
  return 'zh';
}

/** Each language is its own chunk, so a page only downloads the one it shows. */
const loadMessages = {
  zh: () => import('./messages.zh.ts'),
  en: () => import('./messages.en.ts'),
};

export async function ensureLocale(
  composer: { availableLocales: string[]; setLocaleMessage: (locale: SupportedLocale, messages: any) => void },
  locale: SupportedLocale,
): Promise<void> {
  if (composer.availableLocales.includes(locale)) return;
  composer.setLocaleMessage(locale, (await loadMessages[locale]()).default);
}

export async function createAdminI18n(initialLocale: SupportedLocale) {
  if (typeof document !== 'undefined') {
    document.documentElement.setAttribute('lang', initialLocale === 'zh' ? 'zh-CN' : 'en');
  }
  return createI18n({
    legacy: false,
    locale: initialLocale,
    messages: { [initialLocale]: (await loadMessages[initialLocale]()).default },
  });
}

export function persistLocale(locale: SupportedLocale): void {
  if (typeof localStorage !== 'undefined') {
    try {
      localStorage.setItem(LOCALE_STORAGE_KEY, locale);
    } catch (_) {
      // Ignore storage errors.
    }
  }
  if (typeof document !== 'undefined') {
    document.documentElement.setAttribute('lang', locale === 'zh' ? 'zh-CN' : 'en');
  }
}
