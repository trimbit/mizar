import './styles/tokens.css';
import './styles/app.css';

import { createApp } from 'vue';
import { initTheme } from '../theme';
import App from './App.vue';
import { createAdminI18n, detectInitialLocale } from './i18n';
import { api } from './lib/api';

initTheme();

async function bootstrap() {
  let serverLocale: string | undefined;
  try {
    const res = await api.getConfigLocale();
    serverLocale = res?.locale;
  } catch (_) {
    // Fallback to stored or browser locale.
  }

  const i18n = createAdminI18n(detectInitialLocale(serverLocale));
  const app = createApp(App);
  app.use(i18n);
  app.mount('#app');
}

bootstrap();
