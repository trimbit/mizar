import type { ConfigSchema, ConfigSchemaField } from './configSchema.ts';
import { normalizeToggleValue } from './configSchema.ts';

export type Preset = 'game' | 'quality' | 'work' | 'limited';
export const presets: Record<Preset, Record<string, string>> = {
  game: { idle_fps_enabled: 'disabled', max_bitrate: '40000', auto_bitrate: 'enabled', auto_fec: 'enabled', dscp_tagging: 'enabled' },
  quality: { idle_fps_enabled: 'enabled', idle_stage2_fps: '0.25', max_bitrate: '80000', auto_bitrate: 'disabled', auto_fec: 'enabled', dscp_tagging: 'enabled' },
  work: { idle_fps_enabled: 'enabled', idle_stage2_fps: '0.25', max_bitrate: '15000', auto_bitrate: 'enabled', auto_fec: 'enabled', dscp_tagging: 'disabled' },
  limited: { idle_fps_enabled: 'enabled', idle_stage2_fps: '0.25', max_bitrate: '6000', auto_bitrate: 'enabled', auto_fec: 'enabled', dscp_tagging: 'enabled' },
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
