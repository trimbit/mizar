import { createI18n } from 'vue-i18n';
import en from './public/assets/locale/en.json';

function normalizeLocale(raw) {
  const value = String(raw || '').trim().toLowerCase();
  if (value === 'zh' || value.startsWith('zh_') || value.startsWith('zh-')) {
    return 'zh';
  }
  return 'en';
}

export default async function () {
  let locale = 'en';
  try {
    const res = await fetch('./api/configLocale');
    if (res.ok) {
      const data = await res.json();
      locale = normalizeLocale(data?.locale);
    }
  } catch (e) {
    console.error('Failed to read locale config', e);
  }

  document.documentElement.setAttribute('lang', locale);
  const messages = { en };

  if (locale !== 'en') {
    try {
      const res = await fetch(`./assets/locale/${locale}.json`);
      if (res.ok) {
        messages[locale] = await res.json();
      } else {
        locale = 'en';
      }
    } catch (e) {
      console.error('Failed to download translations', e);
      locale = 'en';
    }
  }

  return createI18n({
    locale,
    fallbackLocale: 'en',
    messages,
  });
}
