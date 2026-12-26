<script setup lang="ts">
import { nextTick, onBeforeUnmount, onMounted, ref, watch } from 'vue';
import { useI18n } from 'vue-i18n';
import type { ActiveSession } from '../lib/api';
import { sessionName } from '../lib/metrics';

const props = defineProps<{
  open: boolean;
  title: string;
  body: string;
  confirmLabel?: string;
  cancelLabel?: string;
  danger?: boolean;
  busy?: boolean;
  /** Live streams this action interrupts. They are listed by name so it is clear who is affected. */
  sessions?: ActiveSession[];
}>();

const emit = defineEmits<{
  (e: 'confirm'): void;
  (e: 'cancel'): void;
}>();

const { t } = useI18n();
const cancelButton = ref<HTMLButtonElement>();
let returnFocus: Element | null = null;

// Enter must cancel, not run a dangerous action.
watch(() => props.open, async (open) => {
  if (open) returnFocus = document.activeElement;
  await nextTick();
  if (open) cancelButton.value?.focus();
  else if (returnFocus instanceof HTMLElement && returnFocus.isConnected) returnFocus.focus();
});

function onKeydown(event: KeyboardEvent) {
  if (event.key === 'Escape' && props.open && !props.busy) {
    event.preventDefault();
    // Holding Escape in an editor opens this dialog and must not close it again right away.
    if (!event.repeat) emit('cancel');
  }
}

onMounted(() => window.addEventListener('keydown', onKeydown));
onBeforeUnmount(() => window.removeEventListener('keydown', onKeydown));
</script>

<template>
  <Teleport to="body">
    <Transition name="mz-fade">
      <div v-if="open" class="mz-modal-backdrop" role="dialog" aria-modal="true" @click.self="emit('cancel')">
        <div class="mz-modal">
          <div>
            <h3 style="margin: 0 0 6px; font-size: var(--mz-font-display); font-weight: 600;">{{ title }}</h3>
            <p style="margin: 0; color: var(--mz-text-secondary); font-size: var(--mz-font-body); line-height: 1.55;">
              {{ body }}
            </p>
            <p v-if="sessions?.length" class="mz-confirm-streams">
              {{ t('common.streamingNow', { names: sessions.map(sessionName).join(' · ') }) }}
            </p>
          </div>
          <div class="mz-row" style="justify-content: flex-end;">
            <button ref="cancelButton" type="button" class="mz-btn" :disabled="busy" @click="emit('cancel')">
              {{ cancelLabel || t('common.cancel') }}
            </button>
            <button
              type="button"
              class="mz-btn"
              :class="danger ? 'mz-btn-danger' : 'mz-btn-primary'"
              :disabled="busy"
              @click="emit('confirm')"
            >
              {{ confirmLabel || t('common.confirm') }}
            </button>
          </div>
        </div>
      </div>
    </Transition>
  </Teleport>
</template>
