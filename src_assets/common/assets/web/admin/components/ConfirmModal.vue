<script setup lang="ts">
import { onBeforeUnmount, onMounted } from 'vue';
import { useI18n } from 'vue-i18n';

const props = defineProps<{
  open: boolean;
  title: string;
  body: string;
  confirmLabel?: string;
  danger?: boolean;
  busy?: boolean;
}>();

const emit = defineEmits<{
  (e: 'confirm'): void;
  (e: 'cancel'): void;
}>();

const { t } = useI18n();

function onKeydown(event: KeyboardEvent) {
  if (event.key === 'Escape' && props.open && !props.busy) {
    event.preventDefault();
    emit('cancel');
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
            <h3 style="margin: 0 0 6px; font-size: 16.5px; font-weight: 640;">{{ title }}</h3>
            <p style="margin: 0; color: var(--mz-text-secondary); font-size: 13.5px; line-height: 1.55;">
              {{ body }}
            </p>
          </div>
          <div class="mz-row" style="justify-content: flex-end;">
            <button type="button" class="mz-btn" :disabled="busy" @click="emit('cancel')">
              {{ t('common.cancel') }}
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
