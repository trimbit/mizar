<script setup lang="ts">
import { onMounted, ref } from 'vue';
import { useI18n } from 'vue-i18n';
import { X } from 'lucide-vue-next';
import { api, type PairedClient } from '../lib/api';
import { defaultProfile, validProfile } from '../lib/deviceProfile';
import ToggleSwitch from './ToggleSwitch.vue';

const props = defineProps<{ device: PairedClient }>();
const emit = defineEmits<{ (e: 'close' | 'saved'): void }>();
const { t } = useI18n();
const dialog = ref<HTMLDialogElement>();
const name = ref(props.device.name || '');
const profile = ref({ ...defaultProfile(), ...props.device.profile });
const custom = ref(!!profile.value.width);
const busy = ref(false);
const error = ref('');
const permissions = ['keyboard', 'mouse', 'controller', 'clipboard', 'files'] as const;
onMounted(() => dialog.value?.showModal());
function reset() {
  profile.value = defaultProfile();
  custom.value = false;
  error.value = '';
}
function changeSize() {
  if (custom.value && !profile.value.width) {
    profile.value.width = 1920;
    profile.value.height = 1080;
  }
}
async function save() {
  const next = { ...profile.value };
  if (!custom.value) next.width = next.height = 0;
  next.fps = Number(next.fps);
  next.maxKbps = Number(next.maxKbps);
  if (!validProfile(next)) { error.value = t('devices.invalid'); return; }
  busy.value = true;
  try {
    await api.updateClient(props.device.uuid, name.value.trim(), next);
    emit('saved');
  } catch {
    error.value = t('devices.error');
  } finally {
    busy.value = false;
  }
}
</script>

<template>
  <dialog ref="dialog" class="mz-modal" aria-labelledby="profile-title" @cancel.prevent="!busy && emit('close')">
    <form @submit.prevent="save">
      <div class="mz-card-head">
        <h3 id="profile-title" class="mz-card-title">{{ t('devices.profile') }}</h3>
        <button type="button" class="mz-btn mz-btn-icon mz-btn-ghost" :disabled="busy" :aria-label="t('common.close')" @click="emit('close')"><X :size="16" /></button>
      </div>
      <label class="mz-field"><span class="mz-label">{{ t('devices.nameLabel') }}</span>
        <input v-model="name" class="mz-input" maxlength="48" :placeholder="t('devices.unnamed')" />
      </label>
      <div class="mz-hint mono">{{ t('devices.deviceId') }} · {{ device.uuid }}</div>
      <div class="fields">
        <label class="mz-field"><span class="mz-label">{{ t('devices.screen') }}</span>
          <select v-model="profile.virtualDisplay" class="mz-select">
            <option :value="undefined">{{ t('devices.defaults') }}</option>
            <option :value="true">{{ t('devices.virtual') }}</option>
            <option :value="false">{{ t('devices.physical') }}</option>
          </select>
        </label>
        <label class="mz-field"><span class="mz-label">{{ t('devices.hostAudio') }}</span>
          <select v-model="profile.hostAudio" class="mz-select">
            <option :value="undefined">{{ t('devices.defaults') }}</option>
            <option :value="true">{{ t('devices.playHere') }}</option>
            <option :value="false">{{ t('devices.muteHere') }}</option>
          </select>
        </label>
        <label class="mz-field"><span class="mz-label">{{ t('devices.fps') }} · Hz</span>
          <input v-model.number="profile.fps" class="mz-input" type="number" min="0" max="240" step="1" />
        </label>
        <label class="mz-field"><span class="mz-label">{{ t('devices.limit') }} · Kbps</span>
          <input v-model.number="profile.maxKbps" class="mz-input" type="number" min="0" max="800000" step="1" />
        </label>
        <label class="mz-field"><span class="mz-label">{{ t('devices.size') }}</span>
          <select v-model="custom" class="mz-select" @change="changeSize">
            <option :value="false">{{ t('devices.defaults') }}</option>
            <option :value="true">{{ t('devices.custom') }}</option>
          </select>
        </label>
        <div v-if="custom" class="size">
          <input v-model.number="profile.width" class="mz-input" type="number" min="320" max="8192" step="2" required :aria-label="t('devices.width')" />
          × <input v-model.number="profile.height" class="mz-input" type="number" min="200" max="8192" step="2" required :aria-label="t('devices.height')" />
        </div>
      </div>
      <p class="mz-hint">{{ t('devices.limitHint') }}</p>
      <h4>{{ t('devices.access') }}</h4>
      <div class="fields">
        <div v-for="key in permissions" :key="key" class="permission">
          {{ t('devices.' + key) }}
          <ToggleSwitch v-model="profile[key]" :label="t('devices.' + key)" :disabled="key === 'files' && !profile.clipboard" />
        </div>
      </div>
      <p class="mz-hint">{{ t('devices.profileInfo') }}</p>
      <p v-if="error" role="alert" style="color:var(--mz-danger)">{{ error }}</p>
      <footer>
        <button type="button" class="mz-btn mz-btn-ghost" :disabled="busy" @click="reset">{{ t('devices.restore') }}</button>
        <button type="button" class="mz-btn" :disabled="busy" @click="emit('close')">{{ t('common.cancel') }}</button>
        <button type="submit" class="mz-btn mz-btn-primary" :disabled="busy">{{ t(busy ? 'common.saving' : 'common.save') }}</button>
      </footer>
    </form>
  </dialog>
</template>

<style scoped>
dialog.mz-modal { width: min(560px, calc(100vw - 32px)); max-width: none; color: var(--mz-text); margin: auto; max-height: 90dvh; overflow-y: auto; padding: 18px; }
dialog::backdrop { background: var(--mz-backdrop); }
.fields { display: grid; grid-template-columns: repeat(2, minmax(0,1fr)); gap: 12px 20px; margin-top: 12px; }
.permission, .size, footer { display: flex; align-items: center; gap: 8px; font-size: 13px; }
.permission { justify-content: space-between; }
.size { align-self: end; }
.size input { min-width: 0; }
h4 { border-top: 1px solid var(--mz-divider); padding-top: 12px; margin: 12px 0; }
footer { justify-content: end; flex-wrap: wrap; margin-top: 16px; }
footer :first-child { margin-right: auto; }
.mz-hint { margin: 6px 0; overflow-wrap: anywhere; }
@media(max-width: 500px) { .fields { grid-template-columns: 1fr; } }
</style>
