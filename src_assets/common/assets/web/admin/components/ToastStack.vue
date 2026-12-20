<script setup lang="ts">
import { AlertCircle, CheckCircle2, Info, X } from 'lucide-vue-next';

export interface ToastItem {
  id: number;
  tone: 'ok' | 'danger' | 'info';
  message: string;
}

defineProps<{
  toasts: ToastItem[];
}>();

const emit = defineEmits<{
  (e: 'dismiss', id: number): void;
}>();
</script>

<template>
  <div class="mz-toast-stack" aria-live="polite">
    <TransitionGroup name="mz-fade">
      <div v-for="toast in toasts" :key="toast.id" class="mz-toast" :class="toast.tone">
        <CheckCircle2 v-if="toast.tone === 'ok'" :size="16" style="color: var(--mz-ok); flex-shrink: 0;" />
        <AlertCircle v-else-if="toast.tone === 'danger'" :size="16" style="color: var(--mz-danger); flex-shrink: 0;" />
        <Info v-else :size="16" style="color: var(--mz-accent); flex-shrink: 0;" />
        <span style="flex: 1;">{{ toast.message }}</span>
        <button type="button" class="mz-btn mz-btn-ghost mz-btn-icon mz-btn-sm" @click="emit('dismiss', toast.id)">
          <X :size="14" />
        </button>
      </div>
    </TransitionGroup>
  </div>
</template>
