import { createI18n } from 'vue-i18n'
import en from './public/assets/locale/en.json'
import i18n from './locale'

// must import even if not implicitly using here
// https://github.com/aurelia/skeleton-navigation/issues/894
// https://discourse.aurelia.io/t/bootstrap-import-bootstrap-breaks-dropdown-menu-in-navbar/641/9
import 'bootstrap/dist/js/bootstrap'

export function initApp(app, config) {
    // Wait for locale initialization, then render (fall back to 'en' so v-cloak never stays blank)
    i18n()
        .catch((err) => {
            console.error("Failed to initialize i18n, falling back to 'en':", err);
            return createI18n({
                locale: 'en',
                fallbackLocale: 'en',
                messages: { en },
            });
        })
        .then((i18nInstance) => {
            app.use(i18nInstance);
            app.provide('i18n', i18nInstance.global);
            app.mount('#app');
            if (config) {
                config(app);
            }
        });
}
