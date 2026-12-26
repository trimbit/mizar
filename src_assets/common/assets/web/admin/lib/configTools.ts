import type { ConfigSchema, ConfigSchemaField } from './configSchema.ts';
import { normalizeToggleValue } from './configSchema.ts';

export type Preset = 'game' | 'quality' | 'work' | 'limited';
export const STREAM_PRESETS_STORAGE_KEY = 'mizar.admin.streamPresets.v1';
export const STREAM_PRESET_KEYS = [
  'idle_fps_enabled',
  'idle_stage2_fps',
  'max_bitrate',
  'auto_bitrate',
  'auto_fec',
  'dscp_tagging',
] as const;
const STREAM_PRESET_KEY_SET = new Set<string>(STREAM_PRESET_KEYS);

export const presets: Record<Preset, Record<string, string>> = {
  game: { idle_fps_enabled: 'disabled', max_bitrate: '40000', auto_bitrate: 'enabled', auto_fec: 'enabled', dscp_tagging: 'enabled' },
  quality: { idle_fps_enabled: 'enabled', idle_stage2_fps: '0.25', max_bitrate: '80000', auto_bitrate: 'disabled', auto_fec: 'enabled', dscp_tagging: 'enabled' },
  work: { idle_fps_enabled: 'enabled', idle_stage2_fps: '0.25', max_bitrate: '15000', auto_bitrate: 'enabled', auto_fec: 'enabled', dscp_tagging: 'disabled' },
  limited: { idle_fps_enabled: 'enabled', idle_stage2_fps: '0.25', max_bitrate: '6000', auto_bitrate: 'enabled', auto_fec: 'enabled', dscp_tagging: 'enabled' },
};

export interface StreamPreset {
  id: string;
  name: string;
  i18nKey?: string;
  builtin: boolean;
  values: Record<string, string>;
}

const BUILTIN_STREAM_PRESET_I18N: Record<string, string> = {
  game: 'prefs.game',
  quality: 'prefs.quality',
  work: 'prefs.work',
  limited: 'prefs.limited',
};

export function createDefaultStreamPresets(): StreamPreset[] {
  return (Object.keys(presets) as Preset[]).map((key) => ({
    id: key,
    name: '',
    i18nKey: BUILTIN_STREAM_PRESET_I18N[key],
    builtin: true,
    values: { ...presets[key] },
  }));
}

export function normalizeStreamPresets(raw: unknown): StreamPreset[] {
  if (!Array.isArray(raw)) return [];
  const seen = new Set<string>();
  const out: StreamPreset[] = [];
  for (const item of raw) {
    if (!item || typeof item !== 'object') continue;
    const rec = item as Record<string, unknown>;
    const id = String(rec.id ?? '').trim();
    if (!id || seen.has(id)) continue;
    const builtin = Boolean(rec.builtin);
    const name = String(rec.name ?? '').trim().slice(0, 32);
    const rawI18n = typeof rec.i18nKey === 'string' ? rec.i18nKey.trim() : '';
    const i18nKey = rawI18n || (builtin ? BUILTIN_STREAM_PRESET_I18N[id] || '' : '');
    if (!name && !i18nKey) continue;
    const rawValues = rec.values;
    if (!rawValues || typeof rawValues !== 'object' || Array.isArray(rawValues)) continue;
    const values: Record<string, string> = {};
    for (const [k, v] of Object.entries(rawValues as Record<string, unknown>)) {
      if (STREAM_PRESET_KEY_SET.has(k) && v !== undefined && v !== null) {
        values[k] = String(v);
      }
    }
    if (!Object.keys(values).length) continue;
    seen.add(id);
    out.push({ id, name, ...(i18nKey ? { i18nKey } : {}), builtin, values });
    if (out.length >= 24) break;
  }
  return out;
}

export function loadStreamPresets(storage?: Storage | null): StreamPreset[] {
  const store = storage === undefined ? (typeof localStorage !== 'undefined' ? localStorage : null) : storage;
  if (!store) return createDefaultStreamPresets();
  try {
    const raw = store.getItem(STREAM_PRESETS_STORAGE_KEY);
    if (raw === null) return createDefaultStreamPresets();
    const parsed = JSON.parse(raw);
    if (Array.isArray(parsed)) return normalizeStreamPresets(parsed);
  } catch {
    // ignore corrupted localStorage payload
  }
  return createDefaultStreamPresets();
}

export function saveStreamPresets(list: StreamPreset[], storage?: Storage | null): boolean {
  const store = storage === undefined ? (typeof localStorage !== 'undefined' ? localStorage : null) : storage;
  if (!store) return false;
  try {
    store.setItem(STREAM_PRESETS_STORAGE_KEY, JSON.stringify(normalizeStreamPresets(list)));
    return true;
  } catch {
    return false;
  }
}

export function extractStreamPresetValues(draft: Record<string, unknown>): Record<string, string> {
  const values: Record<string, string> = {};
  const idleDisabled = String(draft.idle_fps_enabled ?? '') === 'disabled';
  for (const key of STREAM_PRESET_KEYS) {
    if (key === 'idle_stage2_fps' && idleDisabled) continue;
    if (draft[key] !== undefined && draft[key] !== null) {
      values[key] = String(draft[key]);
    }
  }
  return values;
}

export function createStreamPresetFromDraft(name: string, draft: Record<string, unknown>): StreamPreset | null {
  const cleanName = String(name ?? '').trim().slice(0, 32);
  if (!cleanName) return null;
  const values = extractStreamPresetValues(draft);
  if (!Object.keys(values).length) return null;
  return {
    id: `stream_custom_${Date.now().toString(36)}_${Math.random().toString(36).slice(2, 6)}`,
    name: cleanName,
    builtin: false,
    values,
  };
}

export function updateStreamPreset(
  list: StreamPreset[],
  id: string,
  patch: { name?: string; draft?: Record<string, unknown>; values?: Record<string, string> },
): StreamPreset[] {
  return (Array.isArray(list) ? list : []).map((preset) => {
    if (!preset || preset.id !== id) return preset;
    const nextName = patch.name !== undefined ? String(patch.name).trim().slice(0, 32) : preset.name;
    let nextValues = preset.values;
    if (patch.values && Object.keys(patch.values).length) {
      const filtered: Record<string, string> = {};
      for (const [k, v] of Object.entries(patch.values)) {
        if (STREAM_PRESET_KEY_SET.has(k) && v !== undefined && v !== null) filtered[k] = String(v);
      }
      if (Object.keys(filtered).length) nextValues = filtered;
    } else if (patch.draft) {
      const extracted = extractStreamPresetValues(patch.draft);
      if (Object.keys(extracted).length) nextValues = extracted;
    }
    return {
      ...preset,
      name: patch.name !== undefined ? nextName || preset.name : preset.name,
      values: nextValues,
    };
  });
}

export function deleteStreamPreset(list: StreamPreset[], id: string): StreamPreset[] {
  return (Array.isArray(list) ? list : []).filter((p) => p && p.id !== id);
}

export function restoreDefaultStreamPresets(list: StreamPreset[] = []): StreamPreset[] {
  const defaults = createDefaultStreamPresets();
  const defaultIds = new Set(defaults.map((p) => p.id));
  const custom = normalizeStreamPresets(list).filter((p) => !p.builtin && !defaultIds.has(p.id));
  return [...defaults, ...custom];
}

/** Undoes the step from `before` to `after`. Changes made to other presets since then are kept. */
export function undoStreamPresets(
  current: StreamPreset[],
  before: StreamPreset[],
  after: StreamPreset[],
): StreamPreset[] {
  const find = (list: StreamPreset[], id: string) => list.find((p) => p.id === id);
  let list = current.filter((p) => find(before, p.id) || !find(after, p.id));
  before.forEach((preset, index) => {
    if (JSON.stringify(find(after, preset.id)) === JSON.stringify(preset)) return;
    list = find(list, preset.id)
      ? list.map((p) => (p.id === preset.id ? preset : p))
      : [...list.slice(0, index), preset, ...list.slice(index)];
  });
  return list;
}

export function findMatchingStreamPreset(draft: Record<string, unknown>, list: StreamPreset[]): StreamPreset | null {
  return (
    list.find(
      (preset) =>
        Object.keys(preset.values).length > 0 &&
        Object.entries(preset.values).every(([k, v]) => String(draft[k] ?? '') === v),
    ) ?? null
  );
}

export function selectedPreset(draft: Record<string, unknown>) {
  return (Object.keys(presets) as Preset[]).find((name) =>
    Object.entries(presets[name]).every(([k, v]) => String(draft[k] ?? '') === v),
  ) ?? 'custom';
}

export function privateField(field: ConfigSchemaField) {
  return field.sensitive || field.type === 'password' || field.type === 'prep_cmds' ||
    /password|secret|token|credential|webrtc_(ice_servers|turn_username)/i.test(field.key);
}

function portable(field: ConfigSchemaField) {
  // Only migrate typed options. Free-form fields and machine-specific device selectors
  // can contain paths, commands, credentials, host addresses and machine-specific identifiers.
  if (['output_name', 'audio_sink', 'virtual_sink', 'bind_address'].includes(field.key)) return false;
  return !privateField(field) && ['bool', 'int', 'double', 'enum', 'port_range'].includes(field.type);
}

export function validValue(field: ConfigSchemaField, value: string) {
  if (field.type === 'bool') return ['enabled', 'disabled'].includes(value);
  if (field.type === 'enum') return field.default === value || !!field.options?.some((o) => o.value === value);
  if (field.type === 'port_range') {
    if (!value) return true;
    const match = /^(\d{1,5})-(\d{1,5})$/.exec(value.trim());
    if (!match) return false;
    const start = Number(match[1]);
    const end = Number(match[2]);
    return start >= 1024 && end <= 65535 && start <= end;
  }
  if (field.type === 'keybindings') {
    if (!value.trim()) return true;
    const tokens = value.match(/0x[0-9a-fA-F]+|\d+/g);
    return !!tokens && tokens.length >= 2 && tokens.length % 2 === 0;
  }
  if (field.type === 'int' || field.type === 'double') {
    if (value === '' && field.default === '') return true;
    if (!/^-?(?:\d+\.?\d*|\.\d+)$/.test(value)) return false;
    const n = Number(value);
    return Number.isFinite(n) && (field.type !== 'int' || Number.isSafeInteger(n)) &&
      (field.min == null || n >= field.min) && (field.max == null || n <= field.max);
  }
  return true;
}

export interface ConfigBackup {
  format: 'mizar-settings-v1';
  createdAt: number;
  settings: Record<string, string>;
}

export function makeBackup(schema: ConfigSchema, values: Record<string, unknown>): ConfigBackup {
  const settings: Record<string, string> = {};
  for (const field of schema.fields.filter(portable)) {
    const value = values[field.key] ?? field.default;
    const normalized = field.type === 'bool' ? normalizeToggleValue(value, field.default) : String(value);
    if (!validValue(field, normalized)) throw new Error(field.key);
    settings[field.key] = normalized;
  }
  return { format: 'mizar-settings-v1', createdAt: Date.now(), settings };
}

export function readBackup(schema: ConfigSchema, value: unknown): Record<string, string> {
  const data = value as ConfigBackup;
  if (data?.format !== 'mizar-settings-v1' || !data.settings || typeof data.settings !== 'object' ||
      Array.isArray(data.settings) || !Object.keys(data.settings).length) throw new Error('format');
  const permitted = new Map(schema.fields.filter(portable).map((f) => [f.key, f]));
  const settings: Record<string, string> = {};
  for (const [key, val] of Object.entries(data.settings)) {
    const field = permitted.get(key);
    if (!field || typeof val !== 'string' || !validValue(field, val)) throw new Error(key);
    settings[key] = val;
  }
  return settings;
}
