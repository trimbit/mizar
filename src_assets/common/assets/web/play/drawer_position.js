/**
 * Remembered drag position for Web Play drawers, stored per drawer in localStorage.
 */

export const DRAWER_POSITIONS_STORAGE_KEY = 'mizar.play.drawerPositions.v1';
export const DRAWER_EDGE_MARGIN = 8;

function defaultStorage() {
  return typeof localStorage !== 'undefined' ? localStorage : null;
}

function readAll(storage) {
  try {
    const parsed = JSON.parse(storage?.getItem(DRAWER_POSITIONS_STORAGE_KEY) || '{}');
    return parsed && typeof parsed === 'object' && !Array.isArray(parsed) ? parsed : {};
  } catch (_) {
    return {};
  }
}

/** @returns {{ x: number, y: number } | null} */
export function loadDrawerPosition(key, storage = defaultStorage()) {
  const pos = key ? readAll(storage)[key] : null;
  return Number.isFinite(pos?.x) && Number.isFinite(pos?.y) ? { x: pos.x, y: pos.y } : null;
}

/** Pass a null position to forget it. */
export function saveDrawerPosition(key, pos, storage = defaultStorage()) {
  if (!key || !storage) return;
  const all = readAll(storage);
  if (pos) all[key] = { x: Math.round(pos.x), y: Math.round(pos.y) };
  else delete all[key];
  try {
    storage.setItem(DRAWER_POSITIONS_STORAGE_KEY, JSON.stringify(all));
  } catch (_) {}
}

/** Keep the whole drawer inside the viewport; oversized drawers pin to the top-left margin. */
export function clampDrawerPosition(pos, { width, height, viewportWidth, viewportHeight }) {
  const maxX = Math.max(DRAWER_EDGE_MARGIN, viewportWidth - width - DRAWER_EDGE_MARGIN);
  const maxY = Math.max(DRAWER_EDGE_MARGIN, viewportHeight - height - DRAWER_EDGE_MARGIN);
  return {
    x: Math.round(Math.min(maxX, Math.max(DRAWER_EDGE_MARGIN, pos.x))),
    y: Math.round(Math.min(maxY, Math.max(DRAWER_EDGE_MARGIN, pos.y))),
  };
}

/** Open on the toolbar's side; a centered or missing toolbar keeps the default right side. */
export function resolveDrawerSide(hudRect, viewportWidth) {
  if (!hudRect || !(hudRect.width > 0) || !(viewportWidth > 0)) return 'right';
  return hudRect.left + hudRect.width / 2 < viewportWidth * 0.45 ? 'left' : 'right';
}
