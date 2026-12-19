<script setup>
import { ref } from 'vue'

const props = defineProps([
  'platform',
  'config'
])

const config = ref(props.config)
</script>

<template>
  <div class="mb-3">
    <label for="output_name" class="form-label">{{ $t('config.output_name') }}</label>
    <input type="text" class="form-control" id="output_name" placeholder="0"
           v-model="config.output_name" />
    <div class="form-text">
      {{ $t('config.output_name_desc_unix') }}<br>
      <pre style="white-space: pre-line;">
        Info: Detecting displays
        Info: Detected display: Monitor-0 (id: 3) connected: true
        Info: Detected display: Monitor-1 (id: 2) connected: true
      </pre>
    </div>
  </div>
</template>
