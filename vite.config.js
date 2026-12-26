import fs from 'node:fs';
import { resolve } from 'node:path';
import process from 'node:process';
import { gzipSync } from 'node:zlib';
import { defineConfig } from 'vite';
import vue from '@vitejs/plugin-vue';

let assetsSrcPath = 'src_assets/common/assets/web';
let assetsDstPath = 'build/assets/web';

if (process.env.SUNSHINE_BUILD_HOMEBREW) {
  console.log('Building for homebrew, using default paths');
} else {
  // Resolve potential symlinks so Rollup emits clean relative asset filenames.
  if (process.env.SUNSHINE_SOURCE_ASSETS_DIR) {
    assetsSrcPath = resolve(fs.realpathSync(process.env.SUNSHINE_SOURCE_ASSETS_DIR), 'common/assets/web');
    console.log('Using srcdir from CMake: ' + assetsSrcPath);
  }
  if (process.env.SUNSHINE_ASSETS_DIR) {
    assetsDstPath = resolve(fs.realpathSync(process.env.SUNSHINE_ASSETS_DIR), 'assets/web');
    console.log('Using destdir from CMake: ' + assetsDstPath);
  }
}

const devProxyTarget = (process.env.MIZAR_DEV_PROXY_TARGET || 'https://127.0.0.1:47990').replace(/\/+$/, '');
const devHost = process.env.MIZAR_DEV_HOST || '127.0.0.1';
const devPort = Number(process.env.MIZAR_DEV_PORT) || 5173;

function rewriteCookieForHttpDev(cookie) {
  return String(cookie).replace(/;\s*Secure\b/gi, '');
}

/** Writes `<name>.gz` beside every hashed script and style; the engine serves it to browsers that accept gzip. */
function precompress() {
  return {
    name: 'mizar-precompress',
    apply: 'build',
    writeBundle({ dir }, bundle) {
      for (const name of Object.keys(bundle)) {
        if (!/\.(js|css)$/.test(name)) continue;
        const file = resolve(dir, name);
        fs.writeFileSync(`${file}.gz`, gzipSync(fs.readFileSync(file), { level: 9 }));
      }
    },
  };
}

export default defineConfig(async ({ command }) => ({
  base: command === 'serve' ? '/' : './',
  plugins: [vue(), precompress(), ...(command === 'serve' && process.env.VITE_MIZAR_TOOLBOX === '1'
    ? [(await import('./tools/toolbox/server.mjs')).toolbox(devPort)] : [])],
  root: resolve(assetsSrcPath),
  server: {
    host: devHost,
    port: devPort,
    proxy: {
      '/api': {
        target: devProxyTarget,
        changeOrigin: true,
        secure: false,
        ws: true,
        configure(proxy) {
          proxy.on('proxyReq', (proxyReq) => {
            if (proxyReq.getHeader('origin')) {
              proxyReq.setHeader('origin', devProxyTarget);
            }
            const referer = proxyReq.getHeader('referer');
            if (typeof referer === 'string') {
              try {
                const parsed = new URL(referer);
                proxyReq.setHeader('referer', `${devProxyTarget}${parsed.pathname}${parsed.search}`);
              } catch (_) {}
            }
          });
          proxy.on('proxyRes', (proxyRes) => {
            const setCookie = proxyRes.headers['set-cookie'];
            if (Array.isArray(setCookie)) {
              proxyRes.headers['set-cookie'] = setCookie.map(rewriteCookieForHttpDev);
            } else if (typeof setCookie === 'string') {
              proxyRes.headers['set-cookie'] = rewriteCookieForHttpDev(setCookie);
            }
          });
        },
      },
    },
  },
  build: {
    outDir: resolve(assetsDstPath),
    emptyOutDir: true,
    rollupOptions: {
      input: {
        index: resolve(assetsSrcPath, 'index.html'),
      },
    },
  },
}));
