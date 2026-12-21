import type { Ref } from 'vue';

export const THEME_STORAGE_KEY: string;
export const currentTheme: Ref<'auto' | 'light' | 'dark'>;
export function applyTheme(theme?: string): 'light' | 'dark';
export function selectTheme(theme: string): 'light' | 'dark';
export function initTheme(): void;
