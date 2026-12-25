import { ref } from 'vue';

/** Volume used when sound is switched back on after being dragged down to zero. */
export const DEFAULT_AUDIBLE_VOLUME = 50;

/**
 * One answer to "can the user hear anything", covering every way sound can be off.
 * @param {{ volume?: number, muteAudio?: boolean } | null | undefined} form
 * @param {{ autoplayMuted?: boolean, volumeAdjustable?: boolean }} [options]
 */
export function getSoundState(form, { autoplayMuted = false, volumeAdjustable = true } = {}) {
  const muted = Boolean(form?.muteAudio);
  const blocked = Boolean(autoplayMuted) && !muted;
  const zero = volumeAdjustable && Number(form?.volume) <= 0;
  return { silent: muted || blocked || zero, blocked };
}

/** What the speaker button should do next: silence audible sound, or make sure it is really back. */
export function toggleSound(
  form,
  { autoplayMuted = false, volumeAdjustable = true, lastAudibleVolume = DEFAULT_AUDIBLE_VOLUME } = {}
) {
  const volume = Number(form?.volume) || 0;
  if (!getSoundState(form, { autoplayMuted, volumeAdjustable }).silent) return { muteAudio: true, volume };
  return { muteAudio: false, volume: volume > 0 ? volume : lastAudibleVolume };
}

/** False on iPhone and iPad, where pages cannot change the volume and a slider would do nothing. */
export const volumeAdjustable = ref(true);

let probed = false;
export function probeVolumeSupport(doc = globalThis.document) {
  if (probed || !doc?.createElement) return;
  probed = true;
  const el = doc.createElement('video');
  el.volume = 0.5;
  volumeAdjustable.value = el.volume === 0.5;
  // iOS 15+ reports the new value at first and reverts it in the next task.
  setTimeout(() => {
    volumeAdjustable.value = el.volume === 0.5;
  }, 0);
}
