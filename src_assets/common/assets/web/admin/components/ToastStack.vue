<script setup lang="ts">
import { nextTick, onBeforeUnmount, ref, shallowRef, watch } from 'vue';
import { useI18n } from 'vue-i18n';
import { AlertCircle, CheckCircle2, Info, X } from 'lucide-vue-next';
import type { ToastItem } from '../lib/toasts';

const props = defineProps<{
  toasts: ToastItem[];
}>();

const emit = defineEmits<{
  (e: 'dismiss' | 'action', id: number): void;
  (e: 'pause' | 'resume'): void;
}>();

const { t } = useI18n();
const stack = ref<HTMLElement>();
const host = shallowRef<HTMLElement>(document.body);

/** An open modal dialog covers the page and makes everything outside it inert, so the toasts have to live inside it. */
function currentHost() {
  return [...document.querySelectorAll<HTMLElement>('dialog[open]')].pop() ?? document.body;
}

/** Enters the top layer again, which puts the toasts above whatever opened since the last one. */
async function raise() {
  host.value = currentHost();
  await nextTick();
  const el = stack.value;
  if (!el?.isConnected || typeof el.showPopover !== 'function') return;
  if (el.matches(':popover-open')) {
    if (el.contains(document.activeElement)) return;
    el.hidePopover();
  }
  if (props.toasts.length) el.showPopover();
}

const observer = new MutationObserver(() => {
  if (currentHost() !== host.value || !stack.value?.isConnected) void raise();
});

watch(() => props.toasts.map((toast) => toast.id), (ids, before = []) => {
  if (!ids.length) {
    observer.disconnect();
  } else if (!before.length) {
    observer.observe(document.body, { subtree: true, childList: true, attributes: true, attributeFilter: ['open'] });
  }
  if (ids.some((id) => !before.includes(id))) void raise();
  // The element that had the pointer or the focus may be gone without a leave event.
  else void nextTick(() => { if (!stack.value?.matches(':hover, :focus-within')) emit('resume'); });
});
onBeforeUnmount(() => observer.disconnect());
</script>

<template>
  <Teleport :to="host">
    <div
      ref="stack"
      class="mz-toast-stack"
      popover="manual"
      aria-live="polite"
      @pointerenter="emit('pause')"
      @pointerleave="emit('resume')"
      @focusin="emit('pause')"
      @focusout="emit('resume')"
    >
      <TransitionGroup name="mz-fade">
        <div v-for="toast in toasts" :key="toast.id" class="mz-toast" :class="toast.tone"
          :role="toast.tone === 'danger' ? 'alert' : undefined">
          <CheckCircle2 v-if="toast.tone === 'ok'" :size="16" style="color: var(--mz-ok); flex-shrink: 0;" />
          <AlertCircle v-else-if="toast.tone === 'danger'" :size="16" style="color: var(--mz-danger); flex-shrink: 0;" />
          <Info v-else :size="16" style="color: var(--mz-accent); flex-shrink: 0;" />
          <span class="mz-toast-text">{{ toast.message }}</span>
          <button v-if="toast.action" type="button" class="mz-btn mz-btn-sm" @click="emit('action', toast.id)">
            {{ toast.action.label }}
          </button>
          <button type="button" class="mz-btn mz-btn-ghost mz-btn-icon mz-btn-sm" :aria-label="t('common.close')"
            @click="emit('dismiss', toast.id)">
            <X :size="14" />
          </button>
        </div>
      </TransitionGroup>
    </div>
  </Teleport>
</template>
