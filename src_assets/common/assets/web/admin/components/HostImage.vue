<script setup lang="ts">
import { onBeforeUnmount, onMounted, ref, watch } from 'vue';

/**
 * Image from the API, loaded when it comes into view. The window of the app signs in with a header
 * that only fetch() gets, so a plain <img> would be refused there.
 */
const props = defineProps<{ src: string }>();
const emit = defineEmits<{ error: [] }>();

const image = ref<HTMLImageElement>();
const shown = ref('');
let request: AbortController | undefined;
let observer: IntersectionObserver | undefined;

function clear() {
  request?.abort();
  if (shown.value.startsWith('blob:')) URL.revokeObjectURL(shown.value);
  shown.value = '';
}
async function load() {
  clear();
  if (!props.src.startsWith('/api/')) {
    shown.value = props.src;
    return;
  }
  const { signal } = request = new AbortController();
  try {
    const res = await fetch(props.src, { credentials: 'same-origin', signal });
    if (!res.ok) throw new Error(`HTTP ${res.status}`);
    const blob = await res.blob();
    if (!signal.aborted) shown.value = URL.createObjectURL(blob);
  } catch {
    if (!signal.aborted) emit('error');
  }
}
function loadInView() {
  clear();
  observer?.disconnect();
  observer = new IntersectionObserver((entries) => {
    if (!entries.some((entry) => entry.isIntersecting)) return;
    observer?.disconnect();
    void load();
  });
  if (image.value) observer.observe(image.value);
}
onMounted(loadInView);
watch(() => props.src, loadInView);
onBeforeUnmount(() => {
  observer?.disconnect();
  clear();
});
</script>

<template>
  <img ref="image" :src="shown || undefined" @error="shown && emit('error')" />
</template>
