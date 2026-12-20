<script setup lang="ts">
defineProps<{
  size?: number;
}>();
</script>

<template>
  <svg
    :width="size || 32"
    :height="size || 32"
    viewBox="0 0 64 64"
    fill="none"
    aria-hidden="true"
    style="flex-shrink: 0; display: block;"
  >
    <defs>
      <linearGradient id="mz-mark-bg" x1="6" y1="6" x2="58" y2="58" gradientUnits="userSpaceOnUse">
        <stop offset="0%" stop-color="#0F1738" />
        <stop offset="55%" stop-color="#1A3670" />
        <stop offset="100%" stop-color="#145C8F" />
      </linearGradient>
      <radialGradient id="mz-mark-glow" cx="0.44" cy="0.48" r="0.44">
        <stop offset="0%" stop-color="#73D9FF" stop-opacity="0.52" />
        <stop offset="50%" stop-color="#338CF2" stop-opacity="0.16" />
        <stop offset="100%" stop-color="#193373" stop-opacity="0" />
      </radialGradient>
    </defs>
    <rect x="4" y="4" width="56" height="56" rx="14" fill="url(#mz-mark-bg)" />
    <rect x="4" y="4" width="56" height="56" rx="14" fill="url(#mz-mark-glow)" />
    <path d="M46.4 39.2A14.5 14.5 0 0 1 21.6 38.6" stroke="#B8EBFF" stroke-opacity="0.38" stroke-width="1.4" stroke-linecap="round" />
    <path d="M28 16.5L31.4 27.6L42.5 31L31.4 34.4L28 45.5L24.6 34.4L13.5 31L24.6 27.6Z" fill="#F5FCFF" />
    <path d="M44 16L45.6 20.9L50.5 22.5L45.6 24.1L44 29L42.4 24.1L37.5 22.5L42.4 20.9Z" fill="#ADEFFF" />
    <rect x="4.5" y="4.5" width="55" height="55" rx="13.5" stroke="#FFFFFF" stroke-opacity="0.16" />
  </svg>
</template>
