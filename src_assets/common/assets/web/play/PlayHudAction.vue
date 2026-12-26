<template>
  <!-- List row used inside the More panel -->
  <button
    v-if="variant === 'row'"
    ref="rootRef"
    type="button"
    class="play-hud-row"
    :class="{ active: action.active, 'play-hud-row-danger': action.tone === 'danger', armed: action.armed }"
    :title="action.shortcut || undefined"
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
    :data-play-dock-toggle="action.dockToggle ? '' : undefined"
    @contextmenu.prevent.stop="openMenu"
  >
    <button
      type="button"
      class="play-hud-split-main"
      :class="{ active: action.active }"
      :aria-label="label"
      :aria-pressed="action.active"
      :data-hud-tip="label"
      :data-hud-tip-keys="action.shortcut || undefined"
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
      :class="{ 'menu-open': action.popoverOpen }"
      :aria-expanded="action.popoverOpen"
      :aria-label="$t(action.popoverTitleKey)"
      :data-hud-tip="$t(action.popoverTitleKey)"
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
      'menu-open': action.popoverOpen,
      'play-hud-btn-text': Boolean(action.text),
      'play-hud-btn-caret': action.caret,
      'play-hud-btn-danger': action.tone === 'danger',
      'play-hud-btn-danger-spaced': action.tone === 'danger' && action.spaced,
      'play-hud-btn-danger-armed': action.armed,
    }"
    :data-play-dock-toggle="action.dockToggle ? '' : undefined"
    :aria-label="label"
    :aria-expanded="action.menuOnly ? action.popoverOpen : undefined"
    :aria-pressed="action.toggle ? action.active : undefined"
    :data-hud-tip="label"
    :data-hud-tip-keys="action.shortcut || undefined"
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
import { computed, onBeforeUnmount, ref, watch } from 'vue';
import { useI18n } from 'vue-i18n';
import { ChevronDown, ChevronRight } from 'lucide-vue-next';
import { HUD_ACTION_ICONS } from './hud_action_icons.js';

const LONG_PRESS_MS = 460;

const props = defineProps({
  action: { type: Object, required: true },
  /** The toolbar is being moved, so the press on this button no longer counts. */
  dragging: { type: Boolean, default: false },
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

const label = computed(() => {
  const { titleKey, detail, detailKey } = props.action;
  const extra = detailKey ? t(detailKey) : detail;
  return extra ? `${t(titleKey)}: ${extra}` : t(titleKey);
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

watch(() => props.dragging, cancelLongPress);

onBeforeUnmount(cancelLongPress);
</script>

<style scoped>
/* ---------- Bar buttons: icon only, quiet until hovered or on ---------- */

.play-hud-btn,
.play-hud-split-main,
.play-hud-split-caret {
  --size: calc(var(--play-hud-btn-size) * var(--hud-scale, 1));
  position: relative;
  display: inline-flex;
  align-items: center;
  justify-content: center;
  flex-shrink: 0;
  height: var(--size);
  margin: 0;
  padding: 0;
  border: 0 solid transparent;
  border-radius: var(--play-radius-pill);
  background: transparent;
  background-clip: padding-box;
  color: var(--play-text);
  cursor: pointer;
  transition: background-color 140ms ease, color 140ms ease;
}

.play-hud-btn,
.play-hud-split-main {
  width: var(--size);
}

.play-hud-btn :deep(svg),
.play-hud-split-main :deep(svg) {
  width: calc(var(--play-hud-icon-size) * var(--hud-scale, 1));
  height: calc(var(--play-hud-icon-size) * var(--hud-scale, 1));
}

.play-hud-btn-text {
  width: auto;
  min-width: var(--size);
  padding: 0 calc(8px * var(--hud-scale, 1));
  font-size: calc(var(--play-hud-btn-text-font) * var(--hud-scale, 1));
  font-weight: 600;
  font-variant-numeric: tabular-nums;
}

.play-hud-btn-caret {
  width: auto;
  gap: 2px;
  padding: 0 calc(6px * var(--hud-scale, 1)) 0 calc(8px * var(--hud-scale, 1));
}

.play-hud-btn .play-hud-inline-caret,
.play-hud-split-caret :deep(svg) {
  width: calc(12px * var(--hud-scale, 1));
  height: calc(12px * var(--hud-scale, 1));
  color: var(--play-text-secondary);
}

.play-hud-split {
  display: inline-flex;
  align-items: center;
  flex-shrink: 0;
}

.play-hud-split-main {
  border-radius: var(--play-radius-pill) 0 0 var(--play-radius-pill);
}

.play-hud-split-caret {
  width: calc(18px * var(--hud-scale, 1));
  padding-right: 3px;
  border-radius: 0 var(--play-radius-pill) var(--play-radius-pill) 0;
}

@media (hover: hover) {
  .play-hud-btn:hover,
  .play-hud-split:hover .play-hud-split-main,
  .play-hud-split:hover .play-hud-split-caret {
    background-color: var(--play-surface-control);
  }

  .play-hud-split .play-hud-split-main:hover,
  .play-hud-split .play-hud-split-caret:hover {
    background-color: var(--play-surface-control-hover);
  }
}

.play-hud-btn.menu-open,
.play-hud-split-caret.menu-open {
  background-color: var(--play-surface-control-hover);
}

.play-hud-btn.active,
.play-hud-split-main.active {
  background-color: var(--play-accent-soft);
  color: var(--play-accent-text);
}

@media (hover: hover) {
  .play-hud-btn.active:hover,
  .play-hud-split .play-hud-split-main.active:hover {
    background-color: var(--play-accent-border);
    color: var(--play-text);
  }
}

.play-hud-btn-danger {
  color: var(--play-danger-text);
}

@media (hover: hover) {
  .play-hud-btn-danger:hover {
    background-color: var(--play-danger-bg);
    color: #ffffff;
  }
}

.play-hud-btn-danger.play-hud-btn-danger-armed {
  background-color: var(--play-err);
  color: #ffffff;
  animation: play-danger-pulse 0.85s ease-in-out infinite alternate;
}

@keyframes play-danger-pulse {
  from {
    opacity: 1;
  }
  to {
    opacity: 0.72;
  }
}

.play-hud-badge {
  position: absolute;
  top: 1px;
  right: 1px;
  min-width: 15px;
  height: 15px;
  padding: 0 3px;
  border-radius: var(--play-radius-pill);
  background: var(--play-accent);
  color: var(--play-accent-fg);
  font-size: var(--play-font-note);
  font-weight: 600;
  line-height: 15px;
  text-align: center;
}

/* Keep the visible button size and trim only transparent space between actions. */
@media (max-width: 768px), (pointer: coarse) {
  .play-hud-btn,
  .play-hud-split-main,
  .play-hud-split-caret {
    --size: max(var(--play-hud-touch-min, 40px), calc(var(--play-hud-btn-size) * var(--hud-scale, 1)));
    border-width: 4px;
  }

  .play-hud-btn:not(.play-hud-btn-text, .play-hud-btn-caret) {
    --hud-trim: clamp(0px, (var(--size) - 40px) / 2, 2px);
    width: calc(var(--size) - var(--hud-trim-start, 0px) - var(--hud-trim-end, 0px));
    border-inline-width: calc(4px - var(--hud-trim-start, 0px)) calc(4px - var(--hud-trim-end, 0px));
  }

  .play-hud-btn:not(:first-child) {
    --hud-trim-start: var(--hud-trim);
  }

  .play-hud-btn:not(:last-child) {
    --hud-trim-end: var(--hud-trim);
  }

  .play-hud-split-main {
    border-right-width: 0;
  }

  /* The chevron stays next to its icon while the empty space on its right is tappable too */
  .play-hud-split-caret {
    justify-content: flex-start;
    width: var(--play-hud-caret-touch, 44px);
    padding-left: 8px;
    border-left-width: 0;
  }

  .play-hud-btn-danger-spaced {
    margin-left: 4px;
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
  font-size: var(--play-font-body);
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
  font-size: var(--play-font-note);
  font-weight: 600;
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
  font-size: var(--play-font-note);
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
