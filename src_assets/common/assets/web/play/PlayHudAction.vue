<template>
  <!-- List row used inside the More panel -->
  <button
    v-if="variant === 'row'"
    ref="rootRef"
    type="button"
    class="play-hud-row"
    :class="{ active: action.active, 'play-hud-row-danger': action.tone === 'danger', armed: action.armed }"
    :title="title"
    @pointerdown="onPointerDown"
    @click="onClick"
  >
    <span class="play-hud-row-icon">
      <template v-if="action.text">{{ action.text }}</template>
      <component :is="icon" v-else />
    </span>
    <span class="play-hud-row-label">{{ action.armed ? $t(action.titleKey) : $t(action.labelKey) }}</span>
    <span v-if="action.badge" class="play-hud-row-badge">{{ action.badge }}</span>
    <ChevronRight v-if="action.popover" class="play-hud-row-caret" />
  </button>

  <!-- Split control: main half runs the action, caret / long-press / right-click opens its popover -->
  <div
    v-else-if="action.split"
    ref="rootRef"
    class="play-hud-split"
    :class="{ active: action.active, 'popover-open': action.popoverOpen }"
    :data-play-dock-toggle="action.dockToggle ? '' : undefined"
    @contextmenu.prevent.stop="openMenu"
  >
    <button
      type="button"
      class="play-hud-split-main"
      :class="{ active: action.active }"
      :title="title"
      @pointerdown="onPointerDown"
      @pointerup="cancelLongPress"
      @pointercancel="cancelLongPress"
      @pointerleave="cancelLongPress"
      @click="onClick"
    >
      <component :is="icon" />
    </button>
    <button
      type="button"
      class="play-hud-split-caret"
      :class="{ active: action.popoverOpen }"
      :aria-expanded="action.popoverOpen"
      :title="$t(action.popoverTitleKey)"
      @click.stop="openMenu"
    >
      <ChevronDown />
    </button>
  </div>

  <button
    v-else
    ref="rootRef"
    type="button"
    class="play-hud-btn"
    :class="{
      active: action.active,
      'play-hud-btn-text': Boolean(action.text),
      'play-hud-btn-caret': action.caret,
      'play-hud-btn-danger': action.tone === 'danger',
      'play-hud-btn-danger-spaced': action.tone === 'danger' && action.spaced,
      'play-hud-btn-danger-armed': action.armed,
    }"
    :data-play-dock-toggle="action.dockToggle ? '' : undefined"
    :aria-expanded="action.popover ? action.popoverOpen : undefined"
    :title="title"
    @contextmenu="onContextMenu"
    @pointerdown="onPointerDown"
    @pointerup="cancelLongPress"
    @pointercancel="cancelLongPress"
    @pointerleave="cancelLongPress"
    @click="onClick"
  >
    <template v-if="action.text">{{ action.text }}</template>
    <component :is="icon" v-else />
    <ChevronDown v-if="action.caret" class="play-hud-inline-caret" />
    <span v-if="action.badge" class="play-hud-badge">{{ action.badge }}</span>
  </button>
</template>

<script setup>
import { computed, onBeforeUnmount, ref } from 'vue';
import { useI18n } from 'vue-i18n';
import { ChevronDown, ChevronRight } from 'lucide-vue-next';
import { HUD_ACTION_ICONS } from './hud_action_icons.js';

const LONG_PRESS_MS = 460;

const props = defineProps({
  action: { type: Object, required: true },
  variant: { type: String, default: 'bar', validator: (v) => ['bar', 'row'].includes(String(v)) },
});

/** In the More panel an action with its own popover always navigates there. */
const opensMenu = computed(
  () => Boolean(props.action.popover) && (props.action.menuOnly || props.variant === 'row')
);

const emit = defineEmits(['run', 'menu']);
const { t } = useI18n();

const rootRef = ref(null);
let longPressTimer = null;
let suppressNextClick = false;
let lastPointerType = 'mouse';

const icon = computed(() => HUD_ACTION_ICONS[props.action.icon]);

const title = computed(() => {
  const { titleKey, detail, detailKey, shortcut } = props.action;
  const extra = detailKey ? t(detailKey) : detail;
  return `${t(titleKey)}${extra ? `: ${extra}` : ''}${shortcut ? ` (${shortcut})` : ''}`;
});

function openMenu() {
  if (props.action.popover) emit('menu', props.action.popover, rootRef.value);
}

function onContextMenu(e) {
  // Buttons without a popover let right-click bubble so the toolbar opens its customizer.
  if (!props.action.popover || props.action.menuOnly) return;
  e.preventDefault();
  e.stopPropagation();
  openMenu();
}

function cancelLongPress() {
  clearTimeout(longPressTimer);
  longPressTimer = null;
}

function onPointerDown(e) {
  cancelLongPress();
  suppressNextClick = false;
  lastPointerType = e.pointerType || 'mouse';
  if (!props.action.popover || opensMenu.value) return;
  if (e.pointerType === 'mouse' && e.button !== 0) return;
  longPressTimer = setTimeout(() => {
    longPressTimer = null;
    suppressNextClick = true;
    openMenu();
  }, LONG_PRESS_MS);
}

function onClick(e) {
  if (suppressNextClick) {
    suppressNextClick = false;
    return;
  }
  if (opensMenu.value) {
    e.stopPropagation();
    openMenu();
    return;
  }
  emit('run', props.action.id, { anchor: rootRef.value, pointerType: lastPointerType });
}

onBeforeUnmount(cancelLongPress);
</script>

<style scoped>
/* ---------- Buttons & Split Controls ---------- */

.play-hud-btn {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  width: calc(var(--play-hud-btn-size) * var(--hud-scale, 1));
  height: calc(var(--play-hud-btn-size) * var(--hud-scale, 1));
  margin: 0;
  padding: 0;
  border-radius: var(--play-radius-pill);
  border: none;
  background: var(--play-surface-control);
  color: var(--play-text);
  cursor: pointer;
  flex-shrink: 0;
  transition: background-color 140ms ease, color 140ms ease, box-shadow 140ms ease;
}

.play-hud-btn :deep(svg) {
  width: calc(var(--play-hud-icon-size) * var(--hud-scale, 1));
  height: calc(var(--play-hud-icon-size) * var(--hud-scale, 1));
}

@media (hover: hover) {
  .play-hud-btn:hover:not(.active) {
    background: var(--play-surface-control-hover);
  }
}

.play-hud-btn.active {
  background: var(--play-accent-bg);
  color: var(--play-accent-fg);
}

.play-hud-btn-text {
  width: auto;
  padding: 0 calc(8px * var(--hud-scale, 1));
  font-size: calc(var(--play-hud-btn-text-font) * var(--hud-scale, 1));
  font-weight: 700;
  letter-spacing: 0.02em;
}

.play-hud-btn-caret {
  width: auto;
  gap: 2px;
  padding: 0 calc(6px * var(--hud-scale, 1)) 0 calc(7px * var(--hud-scale, 1));
}

.play-hud-inline-caret {
  opacity: 0.72;
  width: calc(9.5px * var(--hud-scale, 1)) !important;
  height: calc(9.5px * var(--hud-scale, 1)) !important;
}

.play-hud-split {
  display: inline-flex;
  align-items: center;
  height: calc(var(--play-hud-btn-size) * var(--hud-scale, 1));
  border-radius: var(--play-radius-pill);
  background: var(--play-surface-control);
  overflow: hidden;
  flex-shrink: 0;
  transition: background-color 140ms ease, box-shadow 140ms ease;
}

.play-hud-split.popover-open {
  box-shadow: 0 0 0 1px var(--play-accent-border);
}

.play-hud-split-main,
.play-hud-split-caret {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  height: 100%;
  margin: 0;
  border: none;
  background: transparent;
  color: var(--play-text);
  cursor: pointer;
  padding: 0;
  transition: background-color 140ms ease, color 140ms ease;
}

.play-hud-split-main {
  width: calc(var(--play-hud-split-main-width) * var(--hud-scale, 1));
  padding-left: 2px;
}

.play-hud-split-main :deep(svg) {
  width: calc(var(--play-hud-split-icon-size) * var(--hud-scale, 1));
  height: calc(var(--play-hud-split-icon-size) * var(--hud-scale, 1));
}

.play-hud-split-caret {
  width: calc(var(--play-hud-split-caret-width) * var(--hud-scale, 1));
  padding-right: 2px;
  border-left: 1px solid var(--play-border);
  color: var(--play-text-secondary);
}

.play-hud-split-caret :deep(svg) {
  width: calc(10.5px * var(--hud-scale, 1));
  height: calc(10.5px * var(--hud-scale, 1));
}

@media (hover: hover) {
  .play-hud-split-main:hover:not(.active),
  .play-hud-split-caret:hover:not(.active) {
    background: rgba(255, 255, 255, 0.16);
  }
}

.play-hud-split-main.active,
.play-hud-split-caret.active {
  background: var(--play-accent-bg);
  color: var(--play-accent-fg);
}

.play-hud-btn-danger {
  background: rgba(220, 38, 38, 0.85);
  color: #ffffff;
}

.play-hud-btn-danger-spaced {
  margin-left: 6px;
}

.play-hud-btn-danger-armed {
  background: #ef4444;
  box-shadow: 0 0 0 2px rgba(254, 202, 202, 0.9), 0 0 12px rgba(239, 68, 68, 0.75);
  animation: play-danger-pulse 0.85s ease-in-out infinite alternate;
}

@keyframes play-danger-pulse {
  from {
    transform: scale(1);
  }
  to {
    transform: scale(1.07);
  }
}

@media (hover: hover) {
  .play-hud-btn-danger:hover {
    background: rgba(239, 68, 68, 0.95);
  }
}

.play-hud-btn {
  position: relative;
}

.play-hud-badge {
  position: absolute;
  top: 0;
  right: 0;
  min-width: 15px;
  height: 15px;
  padding: 0 3px;
  border-radius: var(--play-radius-pill);
  background: var(--play-accent);
  color: var(--play-accent-fg);
  font-size: 10px;
  font-weight: 700;
  line-height: 15px;
  text-align: center;
  box-shadow: 0 1px 4px rgba(0, 0, 0, 0.45);
}

@media (max-width: 768px), (pointer: coarse) {
  .play-hud-btn {
    min-width: 30px;
    min-height: 30px;
    width: calc(var(--play-hud-btn-size) * var(--hud-scale, 1));
    height: calc(var(--play-hud-btn-size) * var(--hud-scale, 1));
  }

  .play-hud-btn :deep(svg) {
    width: calc(var(--play-hud-icon-size) * var(--hud-scale, 1));
    height: calc(var(--play-hud-icon-size) * var(--hud-scale, 1));
  }

  .play-hud-btn-text {
    width: auto;
    min-width: 34px;
    padding: 0 calc(9px * var(--hud-scale, 1));
  }

  .play-hud-btn-caret {
    width: auto;
    min-width: 38px;
    padding: 0 7px 0 9px;
  }

  .play-hud-split {
    min-height: 30px;
    height: calc(var(--play-hud-btn-size) * var(--hud-scale, 1));
  }

  .play-hud-split-main {
    min-width: 32px;
    width: calc(32px * var(--hud-scale, 1));
  }

  .play-hud-split-caret {
    min-width: 22px;
    width: calc(22px * var(--hud-scale, 1));
  }
}

/* ---------- More panel rows ---------- */

.play-hud-row {
  display: flex;
  align-items: center;
  gap: 8px;
  min-width: 0;
  min-height: 34px;
  padding: 0 8px;
  border: none;
  border-radius: var(--play-radius-control);
  background: transparent;
  color: var(--play-text);
  font-size: var(--play-font-md);
  text-align: left;
  cursor: pointer;
  transition: background-color 140ms ease, color 140ms ease;
}

@media (hover: hover) {
  .play-hud-row:hover {
    background: var(--play-surface-control);
  }
}

.play-hud-row-icon {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  width: 20px;
  flex-shrink: 0;
  color: var(--play-text-secondary);
  font-size: var(--play-font-xs);
  font-weight: 700;
}

.play-hud-row-icon :deep(svg) {
  width: 16px;
  height: 16px;
}

.play-hud-row-label {
  flex: 1;
  min-width: 0;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.play-hud-row-caret {
  width: 13px;
  height: 13px;
  flex-shrink: 0;
  color: var(--play-text-muted);
}

.play-hud-row-badge {
  padding: 0 6px;
  border-radius: var(--play-radius-pill);
  background: var(--play-accent-bg);
  color: var(--play-accent-fg);
  font-size: var(--play-font-xs);
  font-weight: 600;
}

.play-hud-row.active .play-hud-row-icon,
.play-hud-row.active .play-hud-row-label {
  color: var(--play-accent-text);
}

.play-hud-row-danger,
.play-hud-row-danger .play-hud-row-icon {
  color: var(--play-danger-text);
}

.play-hud-row.armed {
  background: var(--play-danger-bg);
  color: #ffffff;
}

@media (pointer: coarse) {
  .play-hud-row {
    min-height: 44px;
  }
}
</style>
