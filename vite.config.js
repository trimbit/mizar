import fs from 'node:fs';
import { resolve } from 'node:path';
import process from 'node:process';
import { defineConfig } from 'vite';
import { ViteEjsPlugin } from 'vite-plugin-ejs';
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

const header = fs.readFileSync(resolve(assetsSrcPath, 'template_header.html'));

export default defineConfig({
  resolve: {
    alias: {
      vue: 'vue/dist/vue.esm-bundler.js',
    },
  },
  base: './',
  plugins: [
    vue(),
    ViteEjsPlugin({ header }),
  ],
  root: resolve(assetsSrcPath),
  build: {
    outDir: resolve(assetsDstPath),
    emptyOutDir: true,
    rollupOptions: {
      input: {
        index: resolve(assetsSrcPath, 'index.html'),
        play: resolve(assetsSrcPath, 'play.html'),
      },
    },
  },
});
