import './styles/tokens.css';
import './styles/app.css';

import { createApp } from 'vue';
import { initTheme } from '../theme';
import App from './App.vue';
import { createAdminI18n, detectInitialLocale } from './i18n';

initTheme();

// After an upgrade an open page still asks for the previous build's chunks. Load the new page once.
window.addEventListener('vite:preloadError', () => {
  const last = Number(sessionStorage.getItem('mizar_chunk_reload')) || 0;
  if (Date.now() - last < 60_000) return;
  sessionStorage.setItem('mizar_chunk_reload', String(Date.now()));
  window.location.reload();
});

createAdminI18n(detectInitialLocale()).then((i18n) => {
  createApp(App).use(i18n).mount('#app');
});
