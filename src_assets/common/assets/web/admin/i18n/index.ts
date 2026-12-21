import { createI18n } from 'vue-i18n';
import en from './en.ts';
import zh from './zh.ts';
import playEn from '../../public/assets/locale/en.json' with { type: 'json' };
import playZh from '../../public/assets/locale/zh.json' with { type: 'json' };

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

export function createAdminI18n(initialLocale: SupportedLocale) {
  if (typeof document !== 'undefined') {
    document.documentElement.setAttribute('lang', initialLocale === 'zh' ? 'zh-CN' : 'en');
  }
  return createI18n({
    legacy: false,
    locale: initialLocale,
    fallbackLocale: 'en',
    messages: {
      zh: { ...zh, play: playZh.play },
      en: { ...en, play: playEn.play },
    },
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
