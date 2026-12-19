import { ref } from 'vue';

export const THEME_STORAGE_KEY = 'theme';
export const THEME_OPTIONS = Object.freeze(['auto', 'light', 'dark']);

const LEGACY_DARK_THEMES = new Set(['dark', 'ember', 'midnight', 'moonlight', 'nord', 'slate']);

function normalizeTheme(raw) {
  if (raw === 'auto' || raw === 'light' || raw === 'dark') return raw;
  if (LEGACY_DARK_THEMES.has(raw)) return 'dark';
  return raw ? 'light' : 'auto';
}

function getSystemTheme() {
  if (typeof window === 'undefined' || !window.matchMedia) return 'light';
  return window.matchMedia('(prefers-color-scheme: dark)').matches ? 'dark' : 'light';
}

function readStoredTheme() {
  if (typeof localStorage === 'undefined') return 'auto';
  try {
    return normalizeTheme(localStorage.getItem(THEME_STORAGE_KEY));
  } catch (_) {
    return 'auto';
  }
}

export const currentTheme = ref(readStoredTheme());

export function getPreferredTheme() {
  return currentTheme.value;
}

export function applyTheme(theme = currentTheme.value) {
  const normalized = normalizeTheme(theme);
  const resolved = normalized === 'auto' ? getSystemTheme() : normalized;
  if (typeof document !== 'undefined') {
    document.documentElement.dataset.bsTheme = resolved;
    document.documentElement.dataset.theme = resolved;
  }
  return resolved;
}

export function selectTheme(theme) {
  const normalized = normalizeTheme(theme);
  currentTheme.value = normalized;
  if (typeof localStorage !== 'undefined') {
    try {
      localStorage.setItem(THEME_STORAGE_KEY, normalized);
    } catch (_) {}
  }
  return applyTheme(normalized);
}

let mediaListenerAttached = false;

export function initTheme() {
  currentTheme.value = readStoredTheme();
  applyTheme(currentTheme.value);
  if (!mediaListenerAttached && typeof window !== 'undefined' && window.matchMedia) {
    mediaListenerAttached = true;
    window.matchMedia('(prefers-color-scheme: dark)').addEventListener('change', () => {
      if (currentTheme.value === 'auto') {
        applyTheme('auto');
      }
    });
  }
}

export const loadAutoTheme = initTheme;
