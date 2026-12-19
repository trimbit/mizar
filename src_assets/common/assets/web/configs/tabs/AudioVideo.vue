<script setup>
import { ref } from 'vue'
import DisplayOutputSelector from './audiovideo/DisplayOutputSelector.vue'
import DisplayModesSettings from './audiovideo/DisplayModesSettings.vue'
import Checkbox from '../../Checkbox.vue'

const props = defineProps([
  'platform',
  'config',
])

const config = ref(props.config)
</script>

<template>
  <div id="audio-video" class="config-page">
    <!-- Audio Sink -->
    <div class="mb-3">
      <label for="audio_sink" class="form-label">{{ $t('config.audio_sink') }}</label>
      <input type="text" class="form-control" id="audio_sink"
             :placeholder="$t('config.audio_sink_placeholder_macos')"
             v-model="config.audio_sink" />
      <div class="form-text">
        {{ $t('config.audio_sink_desc_macos') }}
      </div>
    </div>

    <!-- Virtual Sink -->
    <div class="mb-3">
      <label for="virtual_sink" class="form-label">{{ $t('config.virtual_sink') }}</label>
      <input type="text" class="form-control" id="virtual_sink" placeholder="BlackHole 2ch"
             v-model="config.virtual_sink" />
      <div class="form-text">{{ $t('config.virtual_sink_desc') }}</div>
    </div>

    <!-- Stream Audio -->
    <Checkbox class="mb-3"
              id="stream_audio"
              locale-prefix="config"
              v-model="config.stream_audio"
              default="true"
    ></Checkbox>

    <!-- Stream Microphone -->
    <Checkbox class="mb-3"
              id="stream_mic"
              locale-prefix="config"
              v-model="config.stream_mic"
              default="true"
    ></Checkbox>

    <DisplayOutputSelector
      :platform="platform"
      :config="config"
    />

    <!-- Display Modes -->
    <DisplayModesSettings
      :platform="platform"
      :config="config"
    />
  </div>
</template>

<style scoped>
</style>
