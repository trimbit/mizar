import assert from 'node:assert/strict';
import { afterEach, beforeEach, mock, test } from 'node:test';
import { nextTick, reactive, ref } from 'vue';

import { pickRotationResolution } from '../../src_assets/common/assets/web/play/play_settings.js';
import { useStageViewport } from '../../src_assets/common/assets/web/play/use_stage_viewport.js';

const PORTRAIT = { width: 1170, height: 2390 };
const PORTRAIT_INTERIM = { width: 1170, height: 2532 };
const LANDSCAPE = { width: 2532, height: 1170 };

beforeEach(() => {
  mock.timers.enable({ apis: ['setTimeout', 'Date'] });
  globalThis.window = {
    innerWidth: 390,
    innerHeight: 2390 / 3,
    devicePixelRatio: 3,
    scrollTo() {},
  };
});

afterEach(() => {
  mock.timers.reset();
  delete globalThis.window;
});

// Step in small increments so timers created by other timers fire at their own time.
function advance(ms) {
  for (let elapsed = 0; elapsed < ms; elapsed += 5) mock.timers.tick(5);
}

async function startViewport() {
  const requests = [];
  const negotiated = ref({ ...PORTRAIT });
  const isStreaming = ref(false);
  const session = {
    ensureVideoPlayback() {},
    // The host confirms a new size about half a second after the request.
    requestResize(width, height) {
      requests.push({ width, height });
      setTimeout(() => (negotiated.value = { width, height }), 500);
    },
  };
  const viewport = useStageViewport({
    form: reactive({ dynamicResize: true, portraitSplitLayout: false, scaleMode: 'fit', resolution: 'window' }),
    negotiated,
    stats: reactive({ videoWidth: 0, videoHeight: 0 }),
    isStreaming,
    connectionLost: ref(false),
    multiSessionResizeLocked: ref(false),
    getSession: () => session,
    stageRef: ref(null),
    viewportRef: ref(null),
    softKeyboardRef: ref(null),
    t: (key) => key,
  });
  isStreaming.value = true;
  await nextTick();
  await nextTick();
  return { viewport, requests };
}

function setWindow(width, height) {
  window.innerWidth = width;
  window.innerHeight = height;
}

function rotateToLandscape(viewport) {
  setWindow(844, 390);
  viewport.onOrientationChange();
  advance(3000);
}

// iOS reports 844 CSS px at first and subtracts the status bar about 475ms after the rotation.
function rotateToPortrait(viewport) {
  setWindow(390, 844);
  viewport.onOrientationChange();
  advance(475);
  setWindow(390, 2390 / 3);
  viewport.onResize();
}

test('rotating back to portrait requests the known final size once', async () => {
  const { viewport, requests } = await startViewport();
  rotateToLandscape(viewport);
  assert.deepEqual(requests, [LANDSCAPE]);

  rotateToPortrait(viewport);
  assert.deepEqual(requests, [LANDSCAPE, PORTRAIT], 'must not wait for the viewport to settle');
  advance(3000);
  assert.deepEqual(requests, [LANDSCAPE, PORTRAIT]);
});

test('a changed portrait height is corrected after the viewport settles', async () => {
  const { viewport, requests } = await startViewport();
  rotateToLandscape(viewport);
  setWindow(390, 844);
  viewport.onOrientationChange();
  advance(3000);
  assert.deepEqual(requests, [LANDSCAPE, PORTRAIT, PORTRAIT_INTERIM]);
});

test('pickRotationResolution only trusts a remembered size that matches the viewport', () => {
  assert.deepEqual(pickRotationResolution(PORTRAIT_INTERIM, PORTRAIT, { dpr: 3 }), PORTRAIT);
  assert.equal(pickRotationResolution(PORTRAIT_INTERIM, null, { dpr: 3 }), null);
  assert.equal(pickRotationResolution(PORTRAIT_INTERIM, { width: 1170, height: 1378 }, { dpr: 3 }), null);
  assert.deepEqual(pickRotationResolution(LANDSCAPE, null, { dpr: 3, landscape: true }), LANDSCAPE);
});
