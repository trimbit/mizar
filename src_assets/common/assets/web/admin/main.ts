import './styles/tokens.css';
import './styles/app.css';

import { createApp } from 'vue';
import { initTheme } from '../theme';
import App from './App.vue';
import { createAdminI18n, detectInitialLocale } from './i18n';

initTheme();

const i18n = createAdminI18n(detectInitialLocale());
const app = createApp(App);
app.use(i18n);
app.mount('#app');
