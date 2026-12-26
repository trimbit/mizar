export type ConfigFieldType =
  | 'bool'
  | 'string'
  | 'password'
  | 'int'
  | 'double'
  | 'enum'
  | 'directory'
  | 'prep_cmds'
  | 'keybindings'
  | 'port_range';

export type ConfigFieldScope = 'all' | 'moonlight' | 'play';

export interface ConfigSchemaOption {
  value: string;
  labelKey?: string;
  fallbackLabel: string;
  recommended?: boolean;
}

export interface ConfigSchemaDependency {
  key: string;
  equals: string;
}

export interface ConfigSchemaField {
  key: string;
  group: string;
  type: ConfigFieldType;
  default: string;
  advanced: boolean;
  sensitive: boolean;
  requiresRestart: boolean;
  scope: ConfigFieldScope;
  min?: number;
  max?: number;
  step?: number;
  placeholder?: string;
  dependsOn?: ConfigSchemaDependency;
  linkRoute?: string;
  options?: ConfigSchemaOption[];
}

export interface ConfigSchemaGroup {
  id: string;
  order: number;
}

export interface ConfigSchema {
  pendingRestart?: string[];
  startupValues?: Record<string, string>;
  encoder?: {
    state: 'pending' | 'display' | 'ready' | 'failed';
    name: string;
    hevc: number;
    av1: number;
    hevcDisabled: boolean;
    av1Disabled: boolean;
  };
  groups: ConfigSchemaGroup[];
  fields: ConfigSchemaField[];
}

export interface PrepCmdPair {
  do: string;
  undo: string;
}

const READONLY_META_KEYS = new Set(['status', 'platform', 'version', 'schema']);

export function buildDefaultsMap(schema: ConfigSchema): Record<string, string> {
  const defaults: Record<string, string> = {};
  for (const field of schema.fields) {
    defaults[field.key] = field.default;
  }
  return defaults;
}

function parseStrictBool(value: unknown): boolean | null {
  if (typeof value === 'boolean') return value;
  if (typeof value === 'number') {
    if (value === 1) return true;
    if (value === 0) return false;
    return null;
  }
  const s = String(value ?? '').trim().toLowerCase();
  if (s === 'enabled' || s === 'enable' || s === 'true' || s === '1' || s === 'yes' || s === 'on') {
    return true;
  }
  if (s === 'disabled' || s === 'disable' || s === 'false' || s === '0' || s === 'no' || s === 'off') {
    return false;
  }
  return null;
}

export function normalizeToggleValue(value: unknown, fallback = 'disabled'): 'enabled' | 'disabled' {
  const parsed = parseStrictBool(value);
  if (parsed !== null) return parsed ? 'enabled' : 'disabled';
  return parseStrictBool(fallback) === true ? 'enabled' : 'disabled';
}

export function isFieldVisible(field: ConfigSchemaField, draft: Record<string, unknown>, defaults: Record<string, string>): boolean {
  if (!field.dependsOn) return true;
  const depVal = draft[field.dependsOn.key] ?? defaults[field.dependsOn.key] ?? '';
  if (field.dependsOn.equals === 'enabled' || field.dependsOn.equals === 'disabled') {
    return normalizeToggleValue(depVal, defaults[field.dependsOn.key] ?? 'disabled') === field.dependsOn.equals;
  }
  return String(depVal) === field.dependsOn.equals;
}

export function parsePrepCmds(raw: unknown): PrepCmdPair[] {
  if (Array.isArray(raw)) {
    return raw.map((item) => ({
      do: String((item as Record<string, unknown>)?.do ?? ''),
      undo: String((item as Record<string, unknown>)?.undo ?? ''),
    }));
  }
  if (typeof raw === 'string' && raw.trim()) {
    try {
      const parsed = JSON.parse(raw);
      if (Array.isArray(parsed)) {
        return parsed.map((item) => ({
          do: String((item as Record<string, unknown>)?.do ?? ''),
          undo: String((item as Record<string, unknown>)?.undo ?? ''),
        }));
      }
    } catch (_) {
      return [];
    }
  }
  return [];
}

function normalizeComparable(value: unknown, field?: ConfigSchemaField): string {
  if (field?.type === 'prep_cmds') {
    return JSON.stringify(parsePrepCmds(value));
  }
  if (field?.type === 'bool') {
    return normalizeToggleValue(value, field.default);
  }
  if (value === undefined || value === null) return '';
  if (typeof value === 'object') return JSON.stringify(value);
  return String(value);
}

/**
 * Builds a full-object payload for POST /api/config driven by backend schema defaults.
 * Preserves existing non-empty keys (including masked secrets like "********") and omits
 * schema defaults so mizar.conf stays minimal and clean.
 */
export function buildConfigPayload(
  draft: Record<string, unknown>,
  original: Record<string, unknown>,
  schema: ConfigSchema,
): Record<string, unknown> {
  const defaults = buildDefaultsMap(schema);
  const fieldByKey = new Map(schema.fields.map((f) => [f.key, f]));
  const payload: Record<string, unknown> = {};
  const allKeys = new Set([...Object.keys(original), ...Object.keys(draft)]);

  for (const key of allKeys) {
    if (READONLY_META_KEYS.has(key)) continue;

    const field = fieldByKey.get(key);
    const hasDraft = Object.prototype.hasOwnProperty.call(draft, key);
    const hasOrig = Object.prototype.hasOwnProperty.call(original, key);
    const val = hasDraft ? draft[key] : original[key];
    const origVal = hasOrig ? original[key] : undefined;

    if (key === 'web_file_transfer_dir') {
      const nextStr = val === undefined || val === null ? '' : String(val);
      const origStr = origVal === undefined || origVal === null ? '' : String(origVal);
      if (nextStr !== origStr) {
        payload[key] = nextStr;
      }
      continue;
    }

    if (val === undefined || val === null) continue;

    if (field?.type === 'prep_cmds') {
      const pairs = parsePrepCmds(val);
      if (pairs.length > 0) {
        payload[key] = pairs;
      }
      continue;
    }

    if (typeof val === 'object') {
      if (Array.isArray(val) && val.length === 0) continue;
      payload[key] = val;
      continue;
    }

    const strVal = field?.type === 'bool' ? normalizeToggleValue(val, field.default) : String(val);
    const defVal = field?.type === 'bool' ? normalizeToggleValue(defaults[key], field.default) : (defaults[key] ?? '');

    if (strVal === '' || strVal === defVal) continue;
    payload[key] = strVal;
  }

  return payload;
}

export function getChangedKeys(
  draft: Record<string, unknown>,
  original: Record<string, unknown>,
  schema: ConfigSchema,
): string[] {
  const defaults = buildDefaultsMap(schema);
  const fieldByKey = new Map(schema.fields.map((f) => [f.key, f]));
  const changed: string[] = [];

  for (const field of schema.fields) {
    const key = field.key;
    const def = defaults[key] ?? '';
    const dNorm = normalizeComparable(draft[key] ?? def, field);
    const oNorm = normalizeComparable(original[key] ?? def, field);
    if (dNorm !== oNorm) {
      changed.push(key);
    }
  }
  return changed;
}

/** Unsaved values by key. They can outlive the page and be laid over a freshly loaded config. */
export function pickEdits(
  draft: Record<string, unknown>,
  original: Record<string, unknown>,
  schema: ConfigSchema,
): Record<string, unknown> {
  return Object.fromEntries(getChangedKeys(draft, original, schema).map((key) => [key, draft[key]]));
}

export function restoreEdits(
  original: Record<string, unknown>,
  edits: Record<string, unknown>,
  schema: ConfigSchema,
): { draft: Record<string, unknown>; prepCmds: PrepCmdPair[] } {
  const draft = { ...buildDefaultsMap(schema), ...JSON.parse(JSON.stringify({ ...original, ...edits })) };
  return { draft, prepCmds: parsePrepCmds(draft.global_prep_cmd) };
}

export function countConfigChanges(
  draft: Record<string, unknown>,
  original: Record<string, unknown>,
  schema: ConfigSchema,
): number {
  return getChangedKeys(draft, original, schema).length;
}

export function changesRequireRestart(
  draft: Record<string, unknown>,
  original: Record<string, unknown>,
  schema: ConfigSchema,
): boolean {
  const fieldByKey = new Map(schema.fields.map((f) => [f.key, f]));
  return getChangedKeys(draft, original, schema).some((key) => fieldByKey.get(key)?.requiresRestart !== false);
}
