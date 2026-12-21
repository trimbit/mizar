import type { ConfigSchema, ConfigSchemaField } from './configSchema.ts';
import { normalizeToggleValue } from './configSchema.ts';

export type Preset = 'game' | 'quality' | 'work' | 'limited';
export const presets: Record<Preset, Record<string, string>> = {
  game: { minimum_fps_target: '30', max_bitrate: '40000', max_stream_resolution: '2560x1440', auto_bitrate: 'enabled', auto_fec: 'enabled', dscp_tagging: 'enabled' },
  quality: { minimum_fps_target: '0', max_bitrate: '80000', max_stream_resolution: '3840x2160', auto_bitrate: 'disabled', auto_fec: 'enabled', dscp_tagging: 'enabled' },
  work: { minimum_fps_target: '0', max_bitrate: '15000', max_stream_resolution: '2560x1440', auto_bitrate: 'enabled', auto_fec: 'enabled', dscp_tagging: 'disabled' },
  limited: { minimum_fps_target: '0', max_bitrate: '6000', max_stream_resolution: '1280x720', auto_bitrate: 'enabled', auto_fec: 'enabled', dscp_tagging: 'enabled' },
};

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
  // Only migrate typed options. Free-form fields can contain paths, commands,
  // credentials, host addresses and machine-specific identifiers.
  return !privateField(field) && (['bool', 'int', 'double', 'enum'].includes(field.type) || field.key === 'max_stream_resolution');
}

export function validValue(field: ConfigSchemaField, value: string) {
  if (field.type === 'bool') return ['enabled', 'disabled'].includes(value);
  if (field.type === 'enum') return field.default === value || !!field.options?.some((o) => o.value === value);
  if (field.key === 'max_stream_resolution') return !value || /^\d{1,5}x\d{1,5}$/.test(value) && value.split('x').every((d) => Number(d) >= 2);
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
