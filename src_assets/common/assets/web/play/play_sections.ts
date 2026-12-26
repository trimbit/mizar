import type { Component } from 'vue';
import { Cpu, Gamepad2, Gauge, Monitor, MonitorPlay, SlidersHorizontal, Volume2 } from 'lucide-vue-next';

export interface PlaySection {
  id: string;
  icon: Component;
  /** Text key of the short name on the tab, and of the title above the settings */
  tab: string;
  title: string;
  /** Id of each control and the text key of its name. The search of the console finds settings with it. */
  settings: Record<string, string>;
}

/** Tabs of the connect page */
export const PLAY_SECTIONS: readonly PlaySection[] = [
  {
    id: 'connect', icon: MonitorPlay, tab: 'play.tab_connect', title: 'play.tab_connect',
    settings: { 'play-app': 'play.app', 'play-display-mode': 'play.display_mode', 'play-presets': 'play.scene_presets' },
  },
  {
    id: 'video', icon: Gauge, tab: 'play.tab_video', title: 'play.section_video',
    settings: {
      'play-resolution': 'play.resolution',
      'play-fps': 'play.fps',
      'play-scale': 'play.scale',
      'play-bitrate': 'play.bitrate',
      'play-enable-abr': 'play.auto_bitrate',
      'play-enable-adaptive-res': 'play.adaptive_resolution_chip',
    },
  },
  {
    id: 'codec', icon: Cpu, tab: 'play.tab_codec', title: 'play.section_codec_color',
    settings: {
      'play-codec': 'play.codec',
      'play-color-space': 'play.color_space',
      'play-bit-depth': 'play.bit_depth',
      'play-chroma': 'play.chroma_subsampling',
      'play-hdr-mode': 'play.hdr_mode',
      'play-color-range': 'play.color_range',
    },
  },
  {
    id: 'display', icon: Monitor, tab: 'play.tab_display', title: 'play.section_display_render',
    settings: {
      'play-target-display': 'play.target_display',
      'play-video-fit': 'play.video_fit_mode',
      'play-renderer': 'play.renderer_label',
      'play-sharpness': 'play.sharpness',
      'play-dynamic-resize': 'play.dynamic_resize',
    },
  },
  {
    id: 'audio', icon: Volume2, tab: 'play.tab_audio', title: 'play.section_audio',
    settings: {
      'play-volume': 'play.volume',
      'play-audio-bitrate': 'play.audio_bitrate',
      'play-audio-ptime': 'play.audio_packet_duration',
      'play-mute-focus': 'play.mute_on_focus_loss',
      'play-host-audio': 'play.host_audio',
      'play-mic': 'play.enable_mic',
      'play-audio-vbr': 'play.audio_vbr',
      'play-audio-silence': 'play.audio_silence_suppression',
    },
  },
  {
    id: 'input', icon: Gamepad2, tab: 'play.tab_input', title: 'play.section_input',
    settings: {
      'play-mouse-mode': 'play.mouse_mode',
      'play-cursor-mode': 'play.cursor_mode_label',
      'play-shortcuts': 'play.capture_shortcuts',
      'play-touch-mode': 'play.touch_mode',
      'play-swap-ctrl-meta': 'play.swap_ctrl_meta_named',
      'play-swap-mouse-buttons': 'play.swap_mouse_buttons',
      'play-reverse-scroll': 'play.reverse_scroll',
      'play-enable-gamepad': 'play.enable_gamepad',
      'play-swap-gamepad': 'play.swap_gamepad_buttons',
    },
  },
  {
    id: 'host', icon: SlidersHorizontal, tab: 'play.tab_host', title: 'play.section_host',
    settings: {
      'play-jitter-mode': 'play.jitter_mode',
      'play-packetsize': 'play.packetsize',
      'play-hud-mode': 'play.hud_mode',
      'play-idle-mode': 'play.idle_policy',
      'play-bg-fps-mode': 'play.background_fps_mode',
      'play-force-relay': 'play.force_relay',
      'play-auto-reconnect': 'play.auto_reconnect',
      'play-clipboard': 'play.enable_clipboard',
      'play-keep-awake': 'play.keep_awake',
    },
  },
];
