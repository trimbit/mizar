import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import vuePlugin from '@vitejs/plugin-vue';
import { createServer } from 'vite';
import { createSSRApp, h } from 'vue';
import { createI18n } from 'vue-i18n';
import { renderToString } from 'vue/server-renderer';

const REPO_ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../../..');
export const WEB_DIR = path.join(REPO_ROOT, 'src_assets/common/assets/web');

/** Compile real SFCs on demand so tests assert rendered behavior instead of source text. */
export async function createComponentRenderer() {
  const server = await createServer({
    configFile: false,
    root: WEB_DIR,
    cacheDir: path.join(REPO_ROOT, 'node_modules/.vite-ssr-tests'),
    logLevel: 'error',
    appType: 'custom',
    plugins: [vuePlugin()],
    server: { middlewareMode: true, hmr: false, ws: false, watch: null },
    optimizeDeps: { noDiscovery: true, include: [] },
  });

  return {
    load: (file) => server.ssrLoadModule(`/play/${file}`),
    async render(file, props, { locale = 'zh' } = {}) {
      const { default: component } = await server.ssrLoadModule(`/play/${file}`);
      const messages = JSON.parse(
        fs.readFileSync(path.join(WEB_DIR, `public/assets/locale/${locale}.json`), 'utf8')
      );
      const app = createSSRApp({ render: () => h(component, props) });
      app.use(
        createI18n({ legacy: false, locale, globalInjection: true, messages: { [locale]: messages } })
      );
      return renderToString(app);
    },
    close: () => server.close(),
  };
}

/** Minimal but complete props for mounting the streaming toolbar. */
export function createHudBarProps(overrides = {}) {
  return {
    hudState: 'expanded',
    hudPos: { custom: false, x: 0, y: 0, dock: 'none', orientations: {} },
    connectionState: 'connected',
    negotiated: { width: 2560, height: 1440, fps: 60, codec: 'hevc' },
    adaptiveResState: {},
    stickyMods: {},
    windowSize: { width: 1440, height: 900 },
    serverConfig: { platform: 'macos', capabilities: { fileTransfer: true } },
    customButtonsState: { enabled: true, profiles: [], activeProfileId: '' },
    openCustomDockIds: new Set(),
    isCoarsePointer: false,
    ...overrides,
  };
}
