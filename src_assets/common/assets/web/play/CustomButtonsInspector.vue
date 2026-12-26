<template>
  <!-- Flat Single-Page Button Property Editor (primary action/trigger open; style & fine-tuning collapsible) -->
  <div v-if="button" class="cb-inspector-docked" :class="{ 'cb-ins-touch': section }">
    <div v-if="!section" class="cb-ins-subbar">
      <div class="cb-ins-title">
        <button
          type="button"
          class="cb-tbtn cb-tbtn-plain cb-back-btn"
          :title="$t('play.custom_back_to_canvas')"
          :aria-label="$t('play.custom_back_to_canvas')"
          @click="emit('deselect')"
        >
          <ChevronLeft :size="14" />
        </button>
        <span class="cb-ins-name">{{ layoutLabel(button.label) || $t('play.custom_btn_settings') }}</span>
        <span class="cb-ins-coords">{{ Math.round(resolvedGeom.xPct) }}%, {{ Math.round(resolvedGeom.yPct) }}%</span>
      </div>
      <div class="cb-ins-header-actions">
        <button
          type="button"
          class="cb-tbtn cb-tbtn-plain"
          :class="{ active: button.locked }"
          @click="emit('toggle-lock')"
          :title="button.locked ? $t('play.custom_unlock_btn') : $t('play.custom_lock_btn')"
              :aria-label="button.locked ? $t('play.custom_unlock_btn') : $t('play.custom_lock_btn')"
        >
          <Lock v-if="button.locked" :size="14" />
          <Unlock v-else :size="14" />
        </button>
        <button type="button" class="cb-tbtn cb-tbtn-plain" @click="emit('duplicate')" :title="$t('play.custom_duplicate_btn')"
              :aria-label="$t('play.custom_duplicate_btn')">
          <Copy :size="14" />
        </button>
        <button
          type="button"
          class="cb-tbtn cb-tbtn-plain cb-tbtn-danger"
          @click="emit('delete')"
          :title="$t('play.custom_delete_btn')"
              :aria-label="$t('play.custom_delete_btn')"
        >
          <Trash2 :size="14" />
        </button>
      </div>
    </div>

    <div
      class="cb-ins-body"
      @focusin="emit('prepare-control-undo', $event)"
      @pointerdown="onInspectorBodyPointerDown"
      @input="emit('commit-control-undo', $event)"
      @change="emit('clear-control-undo')"
      @focusout="emit('clear-control-undo')"
    >
      <template v-if="!section || section === 'settings'">
        <!-- PRIMARY SECTION: Label + Action + Trigger + Placement -->
        <div class="cb-ins-row">
          <label class="cb-ins-label">{{ $t('play.custom_label') }}</label>
          <input type="text" class="cb-input" v-model="labelInput" maxlength="24" />
        </div>

        <!-- Host-aware Symbol Quick Picks -->
        <div class="cb-symbol-bar">
          <button
            v-for="sym in symbolQuickPicks"
            :key="sym"
            type="button"
            class="cb-sym-btn"
            @click="appendSymbol(button, sym)"
          >
            {{ sym }}
          </button>
        </div>

        <!-- What it sends: phones choose this in CustomButtonsKeyPicker -->
        <template v-if="!section">
          <div class="cb-ins-section">
            <div class="cb-ins-label">{{ $t('play.custom_action_type') }}</div>
            <div class="cb-seg cb-seg-wrap">
              <button
                v-for="t in ACTION_TYPES"
                :key="t.value"
                type="button"
                class="cb-seg-btn"
                :class="{ active: button.type === t.value }"
                @click="changeButtonType(button, t.value)"
              >
                {{ $t(t.labelKey) }}
              </button>
            </div>
          </div>

          <!-- Key / Combo Physical Key Recorder -->
          <div v-if="button.type === 'key' || button.type === 'combo'" class="cb-ins-section">
            <div class="cb-ins-label">{{ $t('play.custom_key_record') }}</div>
            <input
              type="text"
              readonly
              class="cb-input cb-recorder-input"
              :class="{ recording: isRecordingKey }"
              :value="isRecordingKey ? $t('play.custom_key_recording') : currentBindingPreview(button)"
              @focus="isRecordingKey = true"
              @blur="isRecordingKey = false"
              @keydown.prevent.stop="onRecordKeyDown($event)"
            />
          </div>

          <!-- Modifiers (for combo) -->
          <div v-if="button.type === 'combo'" class="cb-ins-section">
            <div class="cb-ins-label">{{ $t('play.custom_modifiers') }}</div>
            <div class="cb-seg">
              <button
                v-for="m in modifierOptions"
                :key="m.vk"
                type="button"
                class="cb-seg-btn"
                :class="{ active: button.modifiers.includes(m.vk) }"
                @click="toggleComboModifier(button, m.vk)"
              >
                {{ m.symbol }}
              </button>
            </div>
          </div>

          <!-- Key Selector (for key & combo) -->
          <div v-if="button.type === 'key' || button.type === 'combo'" class="cb-ins-row">
            <label class="cb-ins-label">{{ $t('play.custom_key_code') }}</label>
            <select
              class="cb-select"
              :value="button.vk"
              @change="onSelectKeyVk(button, Number(readTargetValue($event)))"
            >
              <option v-if="button.type === 'combo'" :value="0">—</option>
              <optgroup v-for="g in keyGroups" :key="g.group" :label="keyGroupLabel(g.group)">
                <option v-for="k in g.keys" :key="k.vk" :value="k.vk">
                  {{ k.label }}
                </option>
              </optgroup>
            </select>
          </div>

          <!-- Mouse Button Selector -->
          <div v-if="button.type === 'mouse'" class="cb-ins-row">
            <label class="cb-ins-label">{{ $t('play.custom_mouse_btn') }}</label>
            <select
              class="cb-select"
              :value="button.mouseButton"
              @change="onSelectMouseButton(button, Number(readTargetValue($event)))"
            >
              <option v-for="m in MOUSE_BUTTON_OPTIONS" :key="m.value" :value="m.value">
                {{ $t(m.labelKey) }}
              </option>
            </select>
          </div>

          <!-- Scroll Direction -->
          <div v-if="button.type === 'scroll'" class="cb-ins-row">
            <label class="cb-ins-label">{{ $t('play.custom_scroll_dir') }}</label>
            <select
              class="cb-select"
              :value="button.scrollDir"
              @change="onSelectScrollDir(button, readTargetValue($event))"
            >
              <option v-for="s in SCROLL_DIRECTION_OPTIONS" :key="s.value" :value="s.value">
                {{ $t(s.labelKey) }}
              </option>
            </select>
          </div>

          <!-- Client Action Selector -->
          <div v-if="button.type === 'action'" class="cb-ins-row">
            <label class="cb-ins-label">{{ $t('play.custom_client_action') }}</label>
            <select
              class="cb-select"
              :value="button.action"
              @change="onSelectClientAction(button, readTargetValue($event))"
            >
              <option v-for="a in CLIENT_ACTION_OPTIONS" :key="a.value" :value="a.value">
                {{ $t(a.labelKey) }}
              </option>
            </select>
          </div>
        </template>

        <div v-if="button.type === 'scroll'" class="cb-ins-row">
          <span class="cb-ins-label">{{ $t('play.custom_scroll_step') }}: <strong>{{ button.scrollStep }}</strong></span>
          <PlayRange class="cb-range" min="1" max="12" step="1" v-model="button.scrollStep" />
        </div>

        <!-- Text Snippet -->
        <div v-if="button.type === 'text'" class="cb-ins-section">
          <label class="cb-ins-label">{{ $t('play.custom_text_payload') }}</label>
          <input
            type="text"
            class="cb-input"
            v-model="button.text"
            :placeholder="$t('play.custom_text_placeholder')"
            maxlength="256"
          />
        </div>

        <!-- Macro Sequence Builder -->
        <div v-if="button.type === 'macro'" class="cb-ins-section">
          <div class="cb-ins-row">
            <span class="cb-ins-label">{{ $t('play.custom_macro_steps') }} ({{ button.macroSteps.length }})</span>
            <div class="cb-actions">
              <button type="button" class="cb-tbtn" @click="addMacroStep(button, 'combo')">
                {{ $t('play.custom_macro_add_key') }}
              </button>
              <button type="button" class="cb-tbtn" @click="addMacroStep(button, 'text')">
                {{ $t('play.custom_macro_add_text') }}
              </button>
              <button type="button" class="cb-tbtn" @click="addMacroStep(button, 'delay')">
                {{ $t('play.custom_macro_add_delay') }}
              </button>
            </div>
          </div>

          <div v-if="button.macroSteps.length === 0" class="cb-macro-empty">
            {{ $t('play.custom_macro_empty') }}
          </div>

          <div v-for="(step, sIdx) in button.macroSteps" :key="sIdx" class="cb-macro-step">
            <span class="cb-macro-idx">{{ Number(sIdx) + 1 }}</span>

            <template v-if="step.kind === 'delay'">
              <span class="cb-ins-label">ms</span>
              <input type="number" class="cb-input cb-macro-num" min="10" max="3000" step="10" v-model.number="step.delayMs" />
            </template>

            <template v-else-if="step.kind === 'text'">
              <input type="text" class="cb-input cb-macro-grow" v-model="step.text" :placeholder="$t('play.custom_macro_text')" maxlength="128" />
            </template>

            <template v-else>
              <div class="cb-macro-mods">
                <button
                  v-for="m in modifierOptions"
                  :key="m.vk"
                  type="button"
                  class="cb-mini-mod"
                  :class="{ active: step.modifiers.includes(m.vk) }"
                  @click="toggleStepMod(step, m.vk)"
                >
                  {{ m.symbol }}
                </button>
              </div>
              <select class="cb-select cb-macro-key" :value="step.vk" @change="onSelectMacroStepVk(step, Number(readTargetValue($event)))">
                <optgroup v-for="g in keyGroups" :key="g.group" :label="keyGroupLabel(g.group)">
                  <option v-for="k in g.keys" :key="k.vk" :value="k.vk">{{ k.label }}</option>
                </optgroup>
              </select>
            </template>

            <button type="button" class="cb-tbtn cb-tbtn-danger cb-macro-del" @click="removeMacroStep(button, sIdx)">
              <X :size="14" />
            </button>
          </div>
        </div>

        <!-- Trigger Mode -->
        <div v-if="supportsTriggerMode(button.type)" class="cb-ins-section">
          <div class="cb-ins-label">{{ $t('play.custom_trigger_mode') }}</div>
          <div class="cb-seg cb-seg-wrap">
            <button
              type="button"
              class="cb-seg-btn"
              :class="{ active: button.trigger === 'tap' }"
              @click="setTriggerMode(button, 'tap')"
            >
              {{ $t('play.custom_trigger_tap') }}
            </button>
            <button
              v-if="button.type !== 'macro'"
              type="button"
              class="cb-seg-btn"
              :class="{ active: button.trigger === 'hold' }"
              @click="setTriggerMode(button, 'hold')"
            >
              {{ $t('play.custom_trigger_hold') }}
            </button>
            <button
              v-if="button.type !== 'scroll' && button.type !== 'macro'"
              type="button"
              class="cb-seg-btn"
              :class="{ active: button.trigger === 'toggle' }"
              @click="setTriggerMode(button, 'toggle')"
            >
              {{ $t('play.custom_trigger_toggle') }}
            </button>
            <button
              v-if="button.type === 'combo'"
              type="button"
              class="cb-seg-btn"
              :class="{ active: button.trigger === 'switcher' }"
              @click="setTriggerMode(button, 'switcher')"
            >
              {{ $t('play.custom_trigger_switcher') }}
            </button>
            <button
              type="button"
              class="cb-seg-btn"
              :class="{ active: button.trigger === 'autotap' }"
              @click="setTriggerMode(button, 'autotap')"
            >
              {{ $t('play.custom_trigger_autotap') }}
            </button>
          </div>
          <div v-if="button.trigger === 'switcher'" class="cb-ins-hint">
            {{ $t('play.custom_switcher_hint') }}
          </div>
        </div>

        <!-- Auto-Tap Interval -->
        <div v-if="button.trigger === 'autotap'" class="cb-ins-row">
          <span class="cb-ins-label">{{ $t('play.custom_autotap_ms') }}: <strong>{{ button.autoTapMs }} ms</strong></span>
          <PlayRange class="cb-range" min="40" max="1000" step="20" v-model="button.autoTapMs" />
        </div>

        <!-- Placement & In-Stream Move Mode -->
        <div class="cb-ins-row">
          <span class="cb-ins-label">{{ $t('play.custom_placement_label') }}</span>
          <select
            class="cb-select"
            :value="button.dockId || ''"
            @change="onDockSelectChange($event)"
          >
            <option value="">{{ $t('play.custom_placement_pinned') }}</option>
            <option v-for="d in docks" :key="d.id" :value="d.id">
              {{ layoutLabel(d.label) || $t('play.custom_drawer_preview') }}
            </option>
            <option v-if="docks.length < 6" value="__new__">+ {{ $t('play.custom_dock_add') }}</option>
          </select>
        </div>

        <div class="cb-ins-row">
          <span class="cb-ins-label">{{ $t('play.custom_position_mode') }}</span>
          <div class="cb-seg">
            <button
              type="button"
              class="cb-seg-btn"
              :class="{ active: !button.locked }"
              @click="setButtonLocked(button, false)"
            >
              <Move :size="14" />
              <span>{{ $t('play.custom_free_move') }}</span>
            </button>
            <button
              type="button"
              class="cb-seg-btn"
              :class="{ active: button.locked }"
              @click="setButtonLocked(button, true)"
            >
              <Lock :size="14" />
              <span>{{ $t('play.custom_fixed_lock') }}</span>
            </button>
          </div>
        </div>

        <template v-if="section">
          <button type="button" class="cb-fold cb-fold-head" @click="emit('open-section', 'style')">
            <span class="cb-fold-title">{{ $t('play.custom_section_style') }}</span>
            <span class="cb-fold-meta cb-fold-link">
              {{ resolvedGeom.width }}×{{ resolvedGeom.height }}
              <ChevronRight :size="16" />
            </span>
          </button>
          <button type="button" class="cb-fold cb-fold-head" @click="emit('open-section', 'position')">
            <span class="cb-fold-title">{{ $t('play.custom_section_position') }}</span>
            <span class="cb-fold-meta cb-fold-link">
              {{ Math.round(resolvedGeom.xPct) }}%, {{ Math.round(resolvedGeom.yPct) }}%
              <ChevronRight :size="16" />
            </span>
          </button>
        </template>
      </template>

      <!-- COLLAPSIBLE SECTION 1: Appearance & Size -->
      <div v-if="!section || section === 'style'" :class="{ 'cb-fold': !section }">
        <button
          v-if="!section"
          type="button"
          class="cb-fold-head"
          :aria-expanded="showStyleSection"
          @click="showStyleSection = !showStyleSection"
        >
          <span class="cb-fold-title">
            <ChevronDown v-if="showStyleSection" :size="14" />
            <ChevronRight v-else :size="14" />
            <span>{{ $t('play.custom_section_style') }}</span>
          </span>
          <span class="cb-fold-meta">{{ resolvedGeom.width }}×{{ resolvedGeom.height }}</span>
        </button>

        <div v-if="section || showStyleSection" class="cb-fold-body">
          <div class="cb-ins-row">
            <span class="cb-ins-label">{{ $t('play.custom_shape') }}</span>
            <div class="cb-seg">
              <button
                type="button"
                class="cb-seg-btn"
                :class="{ active: button.shape === 'rounded' }"
                @click="setShapePreset(button, 'rounded')"
              >
                {{ $t('play.custom_shape_rounded') }}
              </button>
              <button
                type="button"
                class="cb-seg-btn"
                :class="{ active: button.shape === 'pill' }"
                @click="setShapePreset(button, 'pill')"
              >
                {{ $t('play.custom_shape_pill') }}
              </button>
              <button
                type="button"
                class="cb-seg-btn"
                :class="{ active: button.shape === 'circle' }"
                @click="setShapePreset(button, 'circle')"
              >
                {{ $t('play.custom_shape_circle') }}
              </button>
            </div>
          </div>

          <div class="cb-ins-row">
            <span class="cb-ins-label">{{ $t('play.custom_tone') }}</span>
            <div class="cb-tone-dots">
              <button
                v-for="tone in TONE_OPTIONS"
                :key="tone"
                type="button"
                class="cb-tone-dot"
                :class="[`cb-dot-${tone}`, { active: button.tone === tone }]"
                @click="setButtonTone(button, tone)"
              ></button>
            </div>
          </div>

          <div class="cb-ins-row">
            <span class="cb-ins-label">{{ $t('play.custom_orient_size_mode') }}</span>
            <div class="cb-seg">
              <button
                type="button"
                class="cb-seg-btn"
                :class="{ active: !button.syncOrientationSize }"
                @click="emit('set-sync-orientation-size', false)"
              >
                {{ $t('play.custom_orient_size_independent') }}
              </button>
              <button
                type="button"
                class="cb-seg-btn"
                :class="{ active: Boolean(button.syncOrientationSize) }"
                @click="emit('set-sync-orientation-size', true)"
              >
                {{ $t('play.custom_orient_size_sync') }}
              </button>
            </div>
          </div>

          <div class="cb-ins-row">
            <span class="cb-ins-label">{{ $t('play.custom_width') }}: <strong>{{ resolvedGeom.width }}</strong></span>
            <PlayRange
              class="cb-range"
              :min="BUTTON_SIZE_BOUNDS.minW"
              :max="BUTTON_SIZE_BOUNDS.maxW"
              step="2"
              :model-value="resolvedGeom.width"
              @input="onGeomNumberInput('width', $event)"
            />
          </div>

          <div class="cb-ins-row">
            <span class="cb-ins-label">{{ $t('play.custom_height') }}: <strong>{{ resolvedGeom.height }}</strong></span>
            <PlayRange
              class="cb-range"
              :min="BUTTON_SIZE_BOUNDS.minH"
              :max="BUTTON_SIZE_BOUNDS.maxH"
              step="2"
              :model-value="resolvedGeom.height"
              @input="onGeomNumberInput('height', $event)"
            />
          </div>

          <div class="cb-ins-row">
            <span class="cb-ins-label">{{ $t('play.custom_font_size') }}: <strong>{{ button.fontSize }}</strong></span>
            <PlayRange class="cb-range" min="10" max="22" step="1" v-model="button.fontSize" />
          </div>

          <div class="cb-ins-row">
            <span class="cb-ins-label">
              {{ $t('play.custom_btn_opacity') }}:
              <strong>{{ button.opacity === null ? $t('play.custom_inherit') : `${Math.round(button.opacity * 100)}%` }}</strong>
            </span>
            <div class="cb-ins-inline">
              <PlayRange
                class="cb-range"
                min="0.2"
                max="1"
                step="0.05"
                :model-value="button.opacity ?? globalOpacity"
                @input="button.opacity = Number(readTargetValue($event))"
              />
              <button
                v-if="button.opacity !== null"
                type="button"
                class="cb-tbtn"
                @click="resetButtonOpacity(button)"
                :title="$t('play.custom_inherit')"
              :aria-label="$t('play.custom_inherit')"
              >
                <RotateCcw :size="14" />
              </button>
            </div>
          </div>

          <div class="cb-ins-row">
            <span class="cb-ins-label">
              {{ $t('play.custom_corner_radius') }}:
              <strong>{{ button.borderRadius === null ? $t('play.custom_auto') : `${button.borderRadius} px` }}</strong>
            </span>
            <PlayRange
              class="cb-range"
              min="0"
              max="40"
              step="2"
              :model-value="button.borderRadius ?? (button.shape === 'rounded' ? 10 : 40)"
              @input="button.borderRadius = Number(readTargetValue($event))"
            />
          </div>

          <div class="cb-ins-row">
            <span class="cb-ins-label">{{ $t('play.custom_border_width') }}: <strong>{{ button.borderWidth }} px</strong></span>
            <PlayRange class="cb-range" min="0" max="3" step="1" v-model="button.borderWidth" />
          </div>
        </div>
      </div>

      <!-- COLLAPSIBLE SECTION 2: Fine Position & Layer -->
      <div v-if="!section || section === 'position'" :class="{ 'cb-fold': !section }">
        <button
          v-if="!section"
          type="button"
          class="cb-fold-head"
          :aria-expanded="showPositionSection"
          @click="showPositionSection = !showPositionSection"
        >
          <span class="cb-fold-title">
            <ChevronDown v-if="showPositionSection" :size="14" />
            <ChevronRight v-else :size="14" />
            <span>{{ $t('play.custom_section_position') }}</span>
          </span>
          <span class="cb-fold-meta">{{ Math.round(resolvedGeom.xPct) }}%, {{ Math.round(resolvedGeom.yPct) }}%</span>
        </button>

        <div v-if="section || showPositionSection" class="cb-fold-body">
          <div class="cb-ins-row">
            <span class="cb-ins-label">{{ $t('play.custom_nudge') }}</span>
            <div class="cb-nudge-pad">
              <button type="button" class="cb-tbtn" @click="emit('nudge', -0.5, 0)">←</button>
              <button type="button" class="cb-tbtn" @click="emit('nudge', 0, -0.5)">↑</button>
              <button type="button" class="cb-tbtn" @click="emit('nudge', 0, 0.5)">↓</button>
              <button type="button" class="cb-tbtn" @click="emit('nudge', 0.5, 0)">→</button>
            </div>
          </div>

          <div class="cb-ins-row">
            <span class="cb-ins-label">X / Y (%)</span>
            <div class="cb-actions">
              <input
                type="number"
                class="cb-input cb-coord-num"
                :min="BUTTON_POS_BOUNDS.minX"
                :max="BUTTON_POS_BOUNDS.maxX"
                step="0.5"
                :value="resolvedGeom.xPct"
                @input="onGeomNumberInput('xPct', $event)"
              />
              <input
                type="number"
                class="cb-input cb-coord-num"
                :min="BUTTON_POS_BOUNDS.minY"
                :max="BUTTON_POS_BOUNDS.maxY"
                step="0.5"
                :value="resolvedGeom.yPct"
                @input="onGeomNumberInput('yPct', $event)"
              />
            </div>
          </div>

          <div class="cb-ins-row">
            <span class="cb-ins-label">{{ $t('play.custom_quick_place') }}</span>
            <div class="cb-actions">
              <button
                v-for="place in QUICK_PLACES"
                :key="place.id"
                type="button"
                class="cb-tbtn"
                :title="$t(place.labelKey)"
                :aria-label="$t(place.labelKey)"
                @click="quickPlace(button, place.id)"
              >
                <component :is="place.icon" :size="14" />
              </button>
            </div>
          </div>

          <div class="cb-ins-row">
            <span class="cb-ins-label">{{ $t('play.custom_layer_order') }}</span>
            <div class="cb-actions">
              <button type="button" class="cb-tbtn" @click="emit('move-layer', button, 'front')">{{ $t('play.custom_bring_front') }}</button>
              <button type="button" class="cb-tbtn" @click="emit('move-layer', button, 'back')">{{ $t('play.custom_send_back') }}</button>
            </div>
          </div>
        </div>
      </div>
    </div>
  </div>
</template>

<script setup>
import { computed, ref, watch } from 'vue';
import {
  AlignCenterHorizontal,
  AlignCenterVertical,
  AlignEndVertical,
  AlignStartVertical,
  ChevronDown,
  ChevronLeft,
  ChevronRight,
  Copy,
  Lock,
  Move,
  RotateCcw,
  Trash2,
  Unlock,
  X,
} from 'lucide-vue-next';
import { useLayoutText } from './custom_buttons_text.js';
import PlayRange from './PlayRange.vue';
import { codeToWindowsVk } from './moonlight_input.js';
import {
  CLIENT_ACTION_OPTIONS,
  MOUSE_BUTTON_OPTIONS,
  SCROLL_DIRECTION_OPTIONS,
  TONE_OPTIONS,
  formatComboLabel,
  getKeyGroupsForPlatform,
  getModifierOptionsForPlatform,
  getSymbolQuickPicksForPlatform,
  sanitizeMacroStep,
  vkToShortLabel,
} from './custom_buttons.js';
import { createStarterMacroSteps, primaryModifier } from './custom_buttons_binding.js';
import {
  BUTTON_POS_BOUNDS,
  BUTTON_SIZE_BOUNDS,
  computeCircleSize,
  computeQuickPlacePosition,
  supportsTriggerMode,
} from './custom_buttons_layout.js';

const ACTION_TYPES = [
  { value: 'key', labelKey: 'play.custom_type_key' },
  { value: 'combo', labelKey: 'play.custom_type_combo' },
  { value: 'macro', labelKey: 'play.custom_type_macro' },
  { value: 'mouse', labelKey: 'play.custom_type_mouse' },
  { value: 'scroll', labelKey: 'play.custom_type_scroll' },
  { value: 'text', labelKey: 'play.custom_type_text' },
  { value: 'action', labelKey: 'play.custom_type_action' },
];

const QUICK_PLACES = [
  { id: 'left', labelKey: 'play.custom_place_left', icon: AlignStartVertical },
  { id: 'centerX', labelKey: 'play.custom_place_center', icon: AlignCenterVertical },
  { id: 'right', labelKey: 'play.custom_place_right', icon: AlignEndVertical },
  { id: 'centerY', labelKey: 'play.custom_place_middle', icon: AlignCenterHorizontal },
];

const props = defineProps({
  button: { type: Object, default: null },
  docks: { type: /** @type {import('vue').PropType<Array<Record<string, any>>>} */ (Array), default: () => [] },
  geometry: { type: Object, default: null },
  hostPlatform: { type: String, default: '' },
  globalOpacity: { type: Number, default: 0.85 },
  /** Phones show one part at a time: 'settings', 'style' or 'position'. Empty shows everything. */
  section: { type: String, default: '' },
});

const { layoutLabel, keyGroupLabel } = useLayoutText();

const emit = defineEmits([
  'deselect',
  'update-geometry',
  'set-sync-orientation-size',
  'assign-dock',
  'create-dock',
  'toggle-lock',
  'duplicate',
  'delete',
  'push-undo',
  'prepare-control-undo',
  'commit-control-undo',
  'clear-control-undo',
  'nudge',
  'move-layer',
  'open-section',
]);

const isRecordingKey = ref(false);
const showStyleSection = ref(false);
const showPositionSection = ref(false);

/**
 * @param {Event} event
 */
function readTargetValue(event) {
  const el = /** @type {HTMLInputElement | HTMLSelectElement | null} */ (event?.target);
  return el ? el.value : '';
}

const modifierOptions = computed(() => getModifierOptionsForPlatform(props.hostPlatform));
// Shows the translated text, but keeps exactly what is typed while typing
const labelDraft = ref('');
watch(
  () => [props.button?.id, props.button?.label],
  ([, label]) => {
    if (label !== labelDraft.value) labelDraft.value = layoutLabel(label);
  },
  { immediate: true }
);
const labelInput = computed({
  get: () => labelDraft.value,
  set: (value) => {
    labelDraft.value = value;
    props.button.label = value;
  },
});

const keyGroups = computed(() => getKeyGroupsForPlatform(props.hostPlatform));
const symbolQuickPicks = computed(() => getSymbolQuickPicksForPlatform(props.hostPlatform));
const primaryModifierVk = computed(() => primaryModifier(props.hostPlatform));

const resolvedGeom = computed(() => ({
  xPct: props.geometry?.xPct ?? props.button?.xPct ?? 50,
  yPct: props.geometry?.yPct ?? props.button?.yPct ?? 50,
  width: props.geometry?.width ?? props.button?.width ?? 54,
  height: props.geometry?.height ?? props.button?.height ?? 42,
}));

function onGeomNumberInput(field, event) {
  const num = Number(event.target.value);
  if (!Number.isFinite(num)) return;
  emit('update-geometry', { [field]: num });
}

function onDockSelectChange(e) {
  const val = e.target.value;
  if (val === '__new__') {
    emit('create-dock');
    e.target.value = props.button?.dockId || '';
    return;
  }
  emit('assign-dock', val || null);
}

watch(
  () => props.button?.id,
  () => {
    isRecordingKey.value = false;
  }
);

function onInspectorBodyPointerDown(e) {
  if (e.target instanceof Element && e.target.closest('input, textarea')) {
    emit('prepare-control-undo', e);
  }
}

function setTriggerMode(btn, mode) {
  emit('push-undo');
  btn.trigger = mode;
}

function changeButtonType(btn, nextType) {
  emit('push-undo');
  btn.type = nextType;
  if (nextType === 'key') {
    if (!btn.vk) btn.vk = 0x1b;
    if (btn.trigger === 'switcher') btn.trigger = 'tap';
    btn.label = vkToShortLabel(btn.vk, props.hostPlatform);
  } else if (nextType === 'combo') {
    if (!btn.modifiers.length) btn.modifiers = [primaryModifierVk.value];
    if (!btn.vk) btn.vk = 0x43;
    btn.trigger = 'tap';
    btn.label = formatComboLabel(btn.modifiers, btn.vk, props.hostPlatform);
  } else if (nextType === 'macro') {
    btn.trigger = 'tap';
    if (!Array.isArray(btn.macroSteps) || btn.macroSteps.length === 0) {
      btn.macroSteps = createStarterMacroSteps(props.hostPlatform);
    }
    if (!btn.label || btn.label.length <= 2) btn.label = 'Macro';
  } else if (nextType === 'mouse') {
    btn.trigger = btn.mouseButton === 1 ? 'hold' : 'tap';
    btn.label = MOUSE_BUTTON_OPTIONS.find((m) => m.value === btn.mouseButton)?.shortLabel || 'L';
  } else if (nextType === 'scroll') {
    btn.trigger = 'hold';
    btn.label = SCROLL_DIRECTION_OPTIONS.find((s) => s.value === btn.scrollDir)?.shortLabel || '↓滚轮';
  } else if (nextType === 'text') {
    btn.trigger = 'tap';
    if (!btn.label || btn.label.length <= 2) btn.label = 'Txt';
  } else if (nextType === 'action') {
    btn.trigger = 'tap';
    btn.label = CLIENT_ACTION_OPTIONS.find((a) => a.value === btn.action)?.defaultLabel || '⌨';
  }
}

function toggleComboModifier(btn, modVk) {
  emit('push-undo');
  const idx = btn.modifiers.indexOf(modVk);
  if (idx >= 0) btn.modifiers.splice(idx, 1);
  else btn.modifiers.push(modVk);
  btn.label = formatComboLabel(btn.modifiers, btn.vk, props.hostPlatform);
}

function onSelectKeyVk(btn, vk) {
  emit('push-undo');
  btn.vk = vk;
  btn.label = btn.type === 'combo'
    ? formatComboLabel(btn.modifiers, btn.vk, props.hostPlatform)
    : vkToShortLabel(btn.vk, props.hostPlatform);
}

function onSelectMouseButton(btn, mb) {
  emit('push-undo');
  btn.mouseButton = mb;
  btn.label = MOUSE_BUTTON_OPTIONS.find((m) => m.value === mb)?.shortLabel || 'L';
}

function onSelectScrollDir(btn, dir) {
  emit('push-undo');
  btn.scrollDir = dir;
  btn.label = SCROLL_DIRECTION_OPTIONS.find((s) => s.value === dir)?.shortLabel || '↓滚轮';
}

function onSelectClientAction(btn, action) {
  emit('push-undo');
  btn.action = action;
  btn.label = CLIENT_ACTION_OPTIONS.find((a) => a.value === action)?.defaultLabel || 'Act';
}

function addMacroStep(btn, kind) {
  if (!Array.isArray(btn.macroSteps)) btn.macroSteps = [];
  if (btn.macroSteps.length >= 16) return;
  emit('push-undo');
  btn.macroSteps.push(
    sanitizeMacroStep(
      kind === 'delay'
        ? { kind: 'delay', delayMs: 80 }
        : kind === 'text'
          ? { kind: 'text', text: '' }
          : { kind: 'combo', modifiers: [primaryModifierVk.value], vk: 0x43 }
    )
  );
}

function removeMacroStep(btn, idx) {
  if (!Array.isArray(btn.macroSteps)) return;
  emit('push-undo');
  btn.macroSteps.splice(idx, 1);
}

function toggleStepMod(step, modVk) {
  emit('push-undo');
  const idx = step.modifiers.indexOf(modVk);
  if (idx >= 0) step.modifiers.splice(idx, 1);
  else step.modifiers.push(modVk);
}

function onSelectMacroStepVk(step, vk) {
  emit('push-undo');
  step.vk = vk;
}

function appendSymbol(btn, sym) {
  const cur = layoutLabel(btn.label);
  const next = (cur.length >= 10 ? sym : cur + sym).slice(0, 24);
  if (next === cur) return;
  emit('push-undo');
  btn.label = next;
}

function setShapePreset(btn, shape) {
  emit('push-undo');
  btn.shape = shape;
  btn.borderRadius = null;
  if (shape === 'circle') {
    const size = computeCircleSize(resolvedGeom.value.width, resolvedGeom.value.height);
    emit('update-geometry', { width: size, height: size });
  }
}

function currentBindingPreview(btn) {
  if (btn.type === 'combo') return formatComboLabel(btn.modifiers, btn.vk, props.hostPlatform);
  return vkToShortLabel(btn.vk, props.hostPlatform);
}

function onRecordKeyDown(e) {
  const btn = props.button;
  if (!btn) return;
  const vk = codeToWindowsVk(e.code);
  if (!vk) return;

  const isModKey = [0x5b, 0x5c, 0xa0, 0xa1, 0xa2, 0xa3, 0xa4, 0xa5].includes(vk);
  if (btn.type === 'key') {
    emit('push-undo');
    btn.vk = vk;
    btn.label = vkToShortLabel(vk, props.hostPlatform);
    isRecordingKey.value = false;
    e.target?.blur?.();
    return;
  }

  const mods = [];
  if (e.metaKey) mods.push(0x5b);
  if (e.ctrlKey) mods.push(0xa2);
  if (e.altKey) mods.push(0xa4);
  if (e.shiftKey) mods.push(0xa0);

  if (!isModKey) {
    emit('push-undo');
    btn.modifiers = mods;
    btn.vk = vk;
    btn.label = formatComboLabel(btn.modifiers, btn.vk, props.hostPlatform);
    isRecordingKey.value = false;
    e.target?.blur?.();
  } else if (mods.length > 0) {
    if (JSON.stringify(btn.modifiers) !== JSON.stringify(mods)) {
      emit('push-undo');
      btn.modifiers = mods;
      btn.label = formatComboLabel(btn.modifiers, btn.vk, props.hostPlatform);
    }
  }
}

function setButtonTone(btn, tone) {
  if (btn.tone === tone) return;
  emit('push-undo');
  btn.tone = tone;
}

function resetButtonOpacity(btn) {
  if (btn.opacity === null) return;
  emit('push-undo');
  btn.opacity = null;
}

function setButtonLocked(btn, locked) {
  if (Boolean(btn.locked) === Boolean(locked)) return;
  emit('push-undo');
  btn.locked = Boolean(locked);
}

function quickPlace(btn, where) {
  emit('push-undo');
  const next = computeQuickPlacePosition({ ...btn, ...resolvedGeom.value }, where);
  emit('update-geometry', { xPct: next.xPct, yPct: next.yPct });
}
</script>

<style scoped>
.cb-inspector-docked {
  display: flex;
  flex-direction: column;
  gap: var(--play-space-5);
}

.cb-ins-subbar {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: var(--play-space-2);
  padding-bottom: var(--play-space-3);
  border-bottom: 1px solid var(--play-border);
}

.cb-back-btn {
  padding: 0;
}

.cb-range {
  flex: 0 0 148px;
  width: 148px;
}

.cb-ins-name {
  max-width: 96px;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.cb-ins-coords {
  font-size: var(--play-font-note);
  font-weight: 500;
  color: var(--play-text-muted);
  font-variant-numeric: tabular-nums;
}

.cb-ins-body {
  display: flex;
  flex-direction: column;
  gap: var(--play-space-5);
  font-size: var(--play-font-body);
}

.cb-ins-hint {
  font-size: var(--play-font-note);
  line-height: 1.4;
  color: var(--play-text-muted);
}

.cb-fold {
  border-radius: 9px;
  border: 1px solid var(--play-border);
  background: rgba(255, 255, 255, 0.03);
  overflow: hidden;
}

.cb-fold-head {
  width: 100%;
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: var(--play-space-3);
  min-height: var(--play-row-h);
  padding: 0 var(--play-space-5);
  border: none;
  background: transparent;
  color: var(--play-text);
  font-size: var(--play-font-body);
  font-weight: 600;
  cursor: pointer;
}

.cb-fold-head:hover {
  background: rgba(255, 255, 255, 0.04);
}

.cb-fold-title {
  display: inline-flex;
  align-items: center;
  gap: 5px;
}

.cb-fold-meta {
  font-size: var(--play-font-note);
  font-weight: 500;
  color: var(--play-text-muted);
  font-variant-numeric: tabular-nums;
}

.cb-fold-body {
  display: flex;
  flex-direction: column;
  gap: var(--play-space-4);
  padding: var(--play-space-4) var(--play-space-5) var(--play-space-5);
  border-top: 1px solid var(--play-border);
}

.cb-recorder-input {
  text-align: center;
  font-weight: 600;
  cursor: pointer;
}

.cb-recorder-input.recording {
  border-color: var(--play-accent);
  background: var(--play-accent-soft);
  color: var(--play-accent-text);
}

/* Symbol Quick Picks */
.cb-symbol-bar {
  display: grid;
  grid-template-columns: repeat(auto-fill, minmax(28px, 1fr));
  gap: var(--play-space-1);
}

.cb-sym-btn {
  height: 28px;
  padding: 0;
  border-radius: 5px;
  border: 1px solid var(--play-border);
  background: var(--play-surface-control);
  color: var(--play-text);
  font-size: var(--play-font-body);
  cursor: pointer;
}

.cb-sym-btn:hover {
  background: var(--play-accent-soft);
}

/* Macro Builder */
.cb-macro-empty {
  font-size: var(--play-font-note);
  color: var(--play-text-muted);
  padding: 6px;
  text-align: center;
  border: 1px dashed var(--play-border);
  border-radius: 7px;
}

.cb-macro-step {
  display: flex;
  align-items: center;
  gap: 4px;
  padding: 4px 5px;
  margin-top: 4px;
  border-radius: 7px;
  background: rgba(255, 255, 255, 0.05);
  border: 1px solid var(--play-border);
}

.cb-macro-idx {
  width: 16px;
  font-size: var(--play-font-note);
  color: var(--play-text-muted);
  text-align: center;
  flex-shrink: 0;
}

.cb-macro-mods {
  display: inline-flex;
  gap: 2px;
}

.cb-mini-mod {
  width: 26px;
  height: 26px;
  padding: 0;
  border-radius: 6px;
  border: 1px solid var(--play-border);
  background: rgba(255, 255, 255, 0.05);
  color: var(--play-text-secondary);
  font-size: var(--play-font-note);
  cursor: pointer;
}

.cb-mini-mod.active {
  background: var(--play-accent-bg);
  color: var(--play-accent-fg);
}

.cb-macro-key {
  flex: 1;
  min-width: 0;
  padding: 0 4px;
}

.cb-macro-num {
  width: 72px;
}

.cb-macro-grow {
  flex: 1;
  min-width: 0;
}

.cb-macro-del {
  padding: 0;
}

/* Nudge & Coords */
.cb-nudge-pad {
  display: inline-flex;
  gap: 4px;
}

.cb-coord-num {
  width: 68px;
  text-align: right;
}

.cb-tone-dots {
  display: inline-flex;
  align-items: center;
  gap: 6px;
}

.cb-tone-dot {
  width: 24px;
  height: 24px;
  border-radius: 50%;
  border: 2px solid rgba(255, 255, 255, 0.25);
  cursor: pointer;
}

.cb-tone-dot.active {
  border-color: #ffffff;
  box-shadow: 0 0 0 2px var(--play-accent-glow);
}

.cb-dot-default { background: #334155; }
.cb-dot-ghost { background: transparent; border-style: dashed; }
.cb-dot-blue { background: #2563eb; }
.cb-dot-green { background: #16a34a; }
.cb-dot-amber { background: #d97706; }
.cb-dot-red { background: #dc2626; }

.cb-ins-inline {
  display: flex;
  align-items: center;
  gap: 4px;
}

/* Phones: a page of its own, so everything can be finger-sized */
.cb-ins-touch .cb-ins-row {
  flex-wrap: wrap;
}

.cb-ins-touch .cb-fold-body {
  padding: 0;
  border-top: none;
}

.cb-ins-touch .cb-fold-head {
  border: 1px solid var(--play-border);
  background: rgba(255, 255, 255, 0.03);
}

.cb-ins-touch .cb-fold-link {
  display: inline-flex;
  align-items: center;
  gap: 4px;
}

.cb-ins-touch .cb-symbol-bar {
  grid-template-columns: repeat(auto-fill, minmax(42px, 1fr));
}

.cb-ins-touch .cb-sym-btn {
  height: 40px;
}

.cb-ins-touch .cb-mini-mod {
  width: 36px;
  height: 40px;
}

.cb-ins-touch .cb-tone-dots {
  gap: 8px;
}

.cb-ins-touch .cb-tone-dot {
  width: 36px;
  height: 36px;
}
</style>
