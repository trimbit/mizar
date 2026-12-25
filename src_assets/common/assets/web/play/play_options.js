/**
 * Names and explanations for settings offered in more than one place,
 * so the connect page and the in-stream panel always say the same thing.
 */

/** @typedef {{ value: any, label: string, hint?: string, disabled?: boolean }} PlayOption */

/** @type {Record<string, Array<[any, string, string?]>>} */
const OPTIONS = {
  fit: [
    ['contain', 'play.video_fit_contain', 'play.video_fit_contain_hint'],
    ['cover', 'play.video_fit_cover', 'play.video_fit_cover_hint'],
    ['fill', 'play.video_fit_fill', 'play.video_fit_fill_hint'],
    ['native', 'play.hud_act_scale', 'play.video_fit_native_hint'],
  ],
  renderer: [
    ['native', 'play.renderer_native_short', 'play.renderer_native_hint'],
    ['webgl', 'play.renderer_webgl_short', 'play.renderer_webgl_hint'],
  ],
  jitter: [
    ['ultra', 'play.jitter_ultra_short', 'play.jitter_ultra_hint'],
    ['balanced', 'play.jitter_balanced_short', 'play.jitter_balanced_hint'],
    ['smooth', 'play.jitter_smooth_short', 'play.jitter_smooth_hint'],
  ],
  backgroundFps: [
    ['off', 'play.background_fps_off', 'play.background_fps_off_hint'],
    ['hidden', 'play.background_fps_hidden_short', 'play.background_fps_hidden_hint'],
    ['blur', 'play.background_fps_blur_short', 'play.background_fps_blur_hint'],
  ],
  colorRange: [
    [false, 'play.color_range_limited_short', 'play.color_range_limited_hint'],
    [true, 'play.color_range_full_short', 'play.color_range_full_hint'],
  ],
  audioPacket: [
    [10, 'play.audio_ptime_10_short', 'play.audio_ptime_10_hint'],
    [20, 'play.audio_ptime_20_short', 'play.audio_ptime_20_hint'],
    [40, 'play.audio_ptime_40_short', 'play.audio_ptime_40_hint'],
  ],
  mouse: [
    ['desktop', 'play.mouse_desktop_short', 'play.mouse_desktop_hint'],
    ['gaming', 'play.mouse_gaming_short', 'play.mouse_gaming_hint'],
  ],
  touch: [
    ['native', 'play.touch_native_short', 'play.touch_native_hint'],
    ['direct', 'play.touch_direct_short', 'play.touch_direct_hint'],
    ['trackpad', 'play.touch_trackpad_short', 'play.touch_trackpad_hint'],
  ],
  shortcuts: [
    ['fullscreen', 'play.shortcuts_fullscreen', 'play.shortcuts_fullscreen_hint'],
    ['always', 'play.shortcuts_always', 'play.shortcuts_always_hint'],
    ['never', 'play.shortcuts_never', 'play.shortcuts_never_hint'],
  ],
};

/**
 * @param {(key: string) => string} t
 * @param {string} group
 * @returns {PlayOption[]}
 */
export function playOptions(t, group) {
  return OPTIONS[group].map(([value, key, hintKey]) => ({
    value,
    label: t(key),
    hint: hintKey ? t(hintKey) : '',
  }));
}

/**
 * @param {(key: string) => string} t
 * @returns {PlayOption[]}
 */
export function chromaOptions(t) {
  return [
    { value: '420', label: '4:2:0', hint: t('play.chroma_420_hint') },
    { value: '444', label: '4:4:4', hint: t('play.chroma_444_hint') },
  ];
}

/**
 * @param {(key: string) => string} t
 * @param {{ mouseMode: string, touchMode: string, localCursorSupported: boolean, hostSyncsCursor: boolean }} state
 * @returns {PlayOption[]}
 */
export function cursorOptions(t, { mouseMode, touchMode, localCursorSupported, hostSyncsCursor }) {
  // Gaming mode locks the pointer, which leaves no local cursor to show
  const locked = mouseMode === 'gaming';
  const usable = localCursorSupported || touchMode === 'trackpad';
  const localHint = locked
    ? 'play.cursor_local_gaming_hint'
    : !usable
      ? 'play.cursor_local_touch_hint'
      : hostSyncsCursor
        ? 'play.cursor_local_hint'
        : 'play.cursor_local_basic_hint';
  return [
    { value: 'local', label: t('play.cursor_local_short'), hint: t(localHint), disabled: locked },
    { value: 'remote', label: t('play.cursor_remote'), hint: t('play.cursor_remote_hint') },
  ];
}
