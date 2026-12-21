export interface ScenePreset {
  id: 'office_hd' | 'gaming_low_latency' | 'mobile_saver' | 'lan_lossless';
  i18nKey: string;
  accent: string;
  specs: string[];
  values: Record<string, string | number>;
}

export const SCENE_PRESETS: ScenePreset[] = [
  {
    id: 'office_hd',
    i18nKey: 'settings.preset_office',
    accent: '#2563eb',
    specs: ['2560×1440', '60 FPS', '25 Mbps', 'HEVC'],
    values: {
      virtual_display: 'enabled',
      max_stream_resolution: '2560x1440',
      max_bitrate: '25000',
      minimum_fps_target: '30',
      encoder: 'videotoolbox',
      vt_realtime: 'enabled',
      hevc_mode: '2',
      fec_percentage: '20',
      auto_bitrate: 'disabled',
      auto_fec: 'enabled',
      qp: '24',
      clipboard_sync: 'enabled',
    },
  },
  {
    id: 'gaming_low_latency',
    i18nKey: 'settings.preset_gaming',
    accent: '#7c3aed',
    specs: ['1920×1080', '120 FPS', '60 Mbps', 'Ultra Low'],
    values: {
      virtual_display: 'enabled',
      max_stream_resolution: '1920x1080',
      max_bitrate: '60000',
      minimum_fps_target: '60',
      encoder: 'videotoolbox',
      vt_realtime: 'enabled',
      hevc_mode: '2',
      fec_percentage: '15',
      auto_bitrate: 'disabled',
      auto_fec: 'disabled',
      qp: '22',
      dscp_tagging: 'enabled',
    },
  },
  {
    id: 'mobile_saver',
    i18nKey: 'settings.preset_mobile',
    accent: '#0d9488',
    specs: ['1600×900', '60 FPS', '12 Mbps', 'Auto FEC'],
    values: {
      virtual_display: 'enabled',
      max_stream_resolution: '1600x900',
      max_bitrate: '12000',
      minimum_fps_target: '30',
      encoder: 'videotoolbox',
      vt_realtime: 'enabled',
      hevc_mode: '2',
      fec_percentage: '25',
      auto_bitrate: 'enabled',
      auto_fec: 'enabled',
      qp: '28',
    },
  },
  {
    id: 'lan_lossless',
    i18nKey: 'settings.preset_lan',
    accent: '#0284c7',
    specs: ['3840×2160', '60 FPS', '120 Mbps', 'Sharp'],
    values: {
      virtual_display: 'enabled',
      max_stream_resolution: '3840x2160',
      max_bitrate: '120000',
      minimum_fps_target: '60',
      encoder: 'videotoolbox',
      vt_realtime: 'enabled',
      hevc_mode: '3',
      fec_percentage: '10',
      auto_bitrate: 'disabled',
      auto_fec: 'disabled',
      qp: '18',
      lan_encryption_mode: '0',
    },
  },
];

export const CONFIG_DEFAULTS: Record<string, string> = {
  locale: 'en',
  sunshine_name: '',
  min_log_level: '2',
  notify_pre_releases: 'disabled',
  system_tray: 'enabled',
  audio_sink: '',
  virtual_sink: '',
  stream_audio: 'enabled',
  stream_mic: 'enabled',
  output_name: '',
  virtual_display: 'enabled',
  virtual_display_scale: '1.0',
  virtual_display_scale_clients: '',
  max_bitrate: '0',
  max_stream_resolution: '',
  minimum_fps_target: '0',
  encoder: '',
  vt_coder: 'auto',
  vt_software: 'auto',
  vt_realtime: 'enabled',
  capture_dynamic_range_macos: 'auto',
  hdr_max_luminance_macos: '',
  hdr_min_luminance_macos: '',
  hdr_max_cll_macos: '',
  hdr_max_fall_macos: '',
  sw_preset: 'superfast',
  sw_tune: 'zerolatency',
  controller: 'enabled',
  back_button_timeout: '-1',
  keyboard: 'enabled',
  key_rightalt_to_key_win: 'disabled',
  mouse: 'enabled',
  mouse_confine_to_stream_display: 'enabled',
  high_resolution_scrolling: 'enabled',
  native_pen_touch: 'enabled',
  clipboard_sync: 'enabled',
  web_file_transfer: 'enabled',
  upnp: 'disabled',
  address_family: 'ipv4',
  bind_address: '',
  port: '47989',
  origin_web_ui_allowed: 'lan',
  external_ip: '',
  lan_encryption_mode: '0',
  wan_encryption_mode: '1',
  ping_timeout: '10000',
  dscp_tagging: 'enabled',
  fec_percentage: '20',
  auto_fec: 'disabled',
  auto_bitrate: 'disabled',
  qp: '28',
  min_threads: '2',
  hevc_mode: '0',
  av1_mode: '0',
  webrtc_ice_servers: '',
  webrtc_turn_username: '',
  webrtc_turn_password: '',
  webrtc_turn_secret: '',
  webrtc_port_range: '',
  web_file_transfer_dir: '',
  file_apps: '',
  credentials_file: '',
  log_path: '',
  pkey: '',
  cert: '',
  web_pkey: '',
  web_cert: '',
  file_state: '',
};

const READONLY_META_KEYS = new Set(['status', 'platform', 'version']);

export function applyPresetToConfig(current: Record<string, unknown>, presetId: ScenePreset['id']): Record<string, unknown> {
  const preset = SCENE_PRESETS.find((p) => p.id === presetId);
  if (!preset) return { ...current };
  return {
    ...current,
    ...preset.values,
  };
}

export function detectActivePreset(current: Record<string, unknown>): ScenePreset['id'] | null {
  for (const preset of SCENE_PRESETS) {
    const matches = Object.entries(preset.values).every(([key, target]) => {
      const actual = current[key];
      if (actual === undefined || actual === null || actual === '') {
        return String(CONFIG_DEFAULTS[key] ?? '') === String(target);
      }
      return String(actual) === String(target);
    });
    if (matches) return preset.id;
  }
  return null;
}

/**
 * Builds a full-object payload for POST /api/config.
 * Because confighttp.cpp's saveConfig atomically rewrites the config file from the posted object,
 * we preserve all existing non-empty keys (including masked secrets like "********", which the
 * backend restores from existing_vars) and omit metadata / empty keys.
 * `web_file_transfer_dir` is omitted unless explicitly modified so the backend preserves it.
 */
export function buildConfigPayload(
  draft: Record<string, unknown>,
  original: Record<string, unknown> = {},
  defaults: Record<string, string> = CONFIG_DEFAULTS,
): Record<string, unknown> {
  const payload: Record<string, unknown> = {};

  for (const [key, rawVal] of Object.entries(draft)) {
    if (READONLY_META_KEYS.has(key)) continue;

    if (key === 'web_file_transfer_dir') {
      const nextDir = String(rawVal ?? '').trim();
      const prevDir = String(original.web_file_transfer_dir ?? '').trim();
      if (nextDir !== prevDir) {
        payload.web_file_transfer_dir = nextDir;
      }
      continue;
    }

    if (rawVal === undefined || rawVal === null) continue;

    if (Array.isArray(rawVal)) {
      if (rawVal.length > 0) {
        payload[key] = JSON.stringify(rawVal);
      }
      continue;
    }

    const strVal = String(rawVal).trim();
    if (!strVal) continue;

    const hadOriginal = Object.prototype.hasOwnProperty.call(original, key) && String(original[key] ?? '').trim() !== '';
    const hasDefault = Object.prototype.hasOwnProperty.call(defaults, key);
    if (!hadOriginal && hasDefault && strVal === defaults[key]) {
      continue;
    }
    payload[key] = strVal;
  }

  // Carry over any unknown keys present in original config so switching UI versions never drops them.
  for (const [key, origVal] of Object.entries(original)) {
    if (READONLY_META_KEYS.has(key) || key === 'web_file_transfer_dir') continue;
    if (Object.prototype.hasOwnProperty.call(draft, key)) continue;
    if (origVal !== undefined && origVal !== null && String(origVal).trim() !== '') {
      payload[key] = origVal;
    }
  }

  return payload;
}

export function countConfigChanges(draft: Record<string, unknown>, original: Record<string, unknown>): number {
  const keys = new Set([...Object.keys(draft), ...Object.keys(original)]);
  let count = 0;
  for (const key of keys) {
    if (READONLY_META_KEYS.has(key)) continue;
    const a = Array.isArray(draft[key]) ? JSON.stringify(draft[key]) : String(draft[key] ?? '').trim();
    const b = Array.isArray(original[key]) ? JSON.stringify(original[key]) : String(original[key] ?? '').trim();
    const def = CONFIG_DEFAULTS[key] ?? '';
    const normA = a === '' ? def : a;
    const normB = b === '' ? def : b;
    if (normA !== normB) count++;
  }
  return count;
}
