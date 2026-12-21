/**
 * @file src/config.h
 * @brief Declarations for the configuration of Sunshine.
 */
#pragma once

// standard includes
#include <atomic>
#include <bitset>
#include <chrono>
#include <mutex>
#include <optional>
#include <string>
#include <string_view>
#include <unordered_map>
#include <vector>

namespace config {
  // track modified config options
  inline std::unordered_map<std::string, std::string> modified_config_settings;

  struct video_t {
    // ffmpeg params
    int qp;  // higher == more compression and less quality

    int hevc_mode;
    int av1_mode;

    int min_threads;  // Minimum number of threads/slices for CPU encoding

    int max_stream_width;  ///< Maximum streamed video width; larger client requests are downscaled. 0 disables the cap.
    int max_stream_height;  ///< Maximum streamed video height; larger client requests are downscaled. 0 disables the cap.

    struct {
      std::string sw_preset;
      std::string sw_tune;
      std::optional<int> svtav1_preset;
    } sw;

    struct {
      int vt_allow_sw;
      int vt_require_sw;
      int vt_realtime;
      int vt_coder;

      /**
       * @brief The dynamic range to ask ScreenCaptureKit for on macOS: `auto`, `sdr`, `hdr_local` or `hdr_canonical`.
       *
       * `auto` (default) creates an HDR virtual display and captures canonical Rec.2100 HDR whenever
       * a client negotiates HDR on Apple Silicon macOS 15+, while keeping SDR sessions untouched.
       */
      std::string capture_dynamic_range_macos {"auto"};

      /**
       * @brief The HDR10 mastering peak luminance to declare for a macOS screen, in cd/m2.
       *
       * -1 derives it from the captured screen: 100 cd/m2 of SDR white times its EDR headroom.
       */
      double hdr_max_luminance_macos {-1.0};

      /**
       * @brief The HDR10 mastering black luminance to declare, in cd/m2; -1 uses 0.005 cd/m2.
       */
      double hdr_min_luminance_macos {-1.0};

      /**
       * @brief The content light level to declare, in cd/m2.
       *
       * -1 follows the resolved maximum luminance, 0 leaves the content light level side data out of the
       * stream, and anything larger than the declared peak is clamped down to it.
       */
      double hdr_max_cll_macos {-1.0};

      /**
       * @brief The frame average light level to declare, in cd/m2; -1 and 0 both leave it out.
       */
      double hdr_max_fall_macos {-1.0};
    } vt;

    std::string encoder;
    std::string output_name;

    struct dd_t {
      bool config_revert_on_disconnect;  ///< Retained for stream.cpp compatibility; Windows display-device options are ignored on macOS.
    } dd;

    std::string virtual_display;  ///< "enabled" or "disabled" — whether to create on-demand virtual displays (macOS only).
    double virtual_display_scale;  ///< Stream pixels per logical desktop point, from 1.0 to 2.0 (macOS only).
    std::unordered_map<std::string, double> virtual_display_scale_overrides;  ///< Per-Moonlight-client scale overrides, keyed by normalized uniqueid (macOS only).
    bool show_cursor;  ///< Whether to show the cursor in the captured stream.

    int max_bitrate;  // Maximum bitrate, sets ceiling in kbps for bitrate requested from client
    double minimum_fps_target;  ///< Deep-idle minimum framerate (0 = staged ramp-down: active hold -> 5 FPS after 2s -> 0.25 FPS after 10s). Range 0-1000.
    int video_pacing_threshold;  ///< Minimum encoded frame size in bytes for UDP video pacing (0 disables pacing).
  };

  struct audio_t {
    std::string sink;
    std::string virtual_sink;
    bool stream;
    bool stream_mic;
  };

  constexpr int ENCRYPTION_MODE_NEVER = 0;  // Never use video encryption, even if the client supports it
  constexpr int ENCRYPTION_MODE_OPPORTUNISTIC = 1;  // Use video encryption if available, but stream without it if not supported
  constexpr int ENCRYPTION_MODE_MANDATORY = 2;  // Always use video encryption and refuse clients that can't encrypt

  struct stream_t {
    std::chrono::milliseconds ping_timeout;

    std::string file_apps;

    int fec_percentage;
    bool auto_fec;
    bool auto_bitrate;

    // Video encryption settings for LAN and WAN streams
    int lan_encryption_mode;
    int wan_encryption_mode;

    bool dscp_tagging;  ///< Allow DSCP tagging of audio and video traffic when requested by the client.

    // WebRTC (/play) ICE / STUN / TURN and port-range settings
    std::string webrtc_ice_servers;
    std::string webrtc_turn_username;
    std::string webrtc_turn_password;
    std::string webrtc_turn_secret;
    std::string webrtc_port_range;

    // Web (/play) file transfer default directory (sandbox root by default, ~/Downloads/Mizar/webplay in Home mode)
    std::string web_file_transfer_dir;
  };

  struct nvhttp_t {
    // Could be any of the following values:
    // pc|lan|wan
    std::string origin_web_ui_allowed;

    std::string pkey;
    std::string cert;

    std::string sunshine_name;

    std::string file_state;

    std::string external_ip;

    std::string web_pkey;
    std::string web_cert;
  };

  struct input_t {
    std::unordered_map<int, int> keybindings;

    std::chrono::milliseconds back_button_timeout;
    std::chrono::milliseconds key_repeat_delay;
    std::chrono::duration<double> key_repeat_period;

    std::string gamepad;

    bool keyboard;
    bool mouse;
    bool mouse_confine_to_stream_display;
    bool controller;

    bool high_resolution_scrolling;
    bool native_pen_touch;
    std::atomic_bool clipboard_sync;
  };

  namespace flag {
    enum flag_e : std::size_t {
      PIN_STDIN = 0,  ///< Read PIN from stdin instead of http
      FRESH_STATE,  ///< Do not load or save state
      FORCE_VIDEO_HEADER_REPLACE,  ///< force replacing headers inside video data
      UPNP,  ///< Try Universal Plug 'n Play
      CONST_PIN,  ///< Use "universal" pin
      FLAG_SIZE  ///< Number of flags
    };
  }  // namespace flag

  struct prep_cmd_t {
    prep_cmd_t(std::string &&do_cmd, std::string &&undo_cmd, bool &&elevated):
        do_cmd(std::move(do_cmd)),
        undo_cmd(std::move(undo_cmd)),
        elevated(std::move(elevated)) {
    }

    explicit prep_cmd_t(std::string &&do_cmd, bool &&elevated):
        do_cmd(std::move(do_cmd)),
        elevated(std::move(elevated)) {
    }

    std::string do_cmd;
    std::string undo_cmd;
    bool elevated;
  };

  struct sunshine_t {
    std::string locale;
    int min_log_level;
    std::bitset<flag::FLAG_SIZE> flags;
    std::string credentials_file;

    std::string username;
    std::string password;
    std::string salt;

    std::string config_file;

    struct cmd_t {
      std::string name;
      int argc;
      char **argv;
    } cmd;

    std::uint16_t port;
    std::string address_family;
    std::string bind_address;

    std::string log_file;
    bool notify_pre_releases;
    bool system_tray;
    std::atomic_bool web_file_transfer;
    std::atomic_bool web_files_allow_home;
    std::vector<prep_cmd_t> prep_cmds;
  };

  extern video_t video;
  extern audio_t audio;
  extern stream_t stream;
  extern nvhttp_t nvhttp;
  extern input_t input;
  extern sunshine_t sunshine;

  std::string normalize_virtual_display_client_id(std::string_view client_id);

  /**
   * @brief Resolve the virtual-display scale for one Moonlight client.
   * @param unique_id Stable Moonlight client identifier from the launch request.
   * @param client_uuid Optional paired device UUID.
   * @param client_name Optional paired device name.
   * @return The per-client override, or the global virtual_display_scale.
   */
  double virtual_display_scale_for_client(std::string_view unique_id, std::string_view client_uuid = {}, std::string_view client_name = {});

  /**
   * @brief Thread-safe setters/erasers for per-client virtual-display scale overrides.
   */
  void set_virtual_display_scale_override(std::string_view client_id, double scale);
  void erase_virtual_display_scale_override(std::string_view client_id);
  void clear_virtual_display_scale_overrides();
  std::size_t virtual_display_scale_override_count();

  inline constexpr int missing_apps_asset = -2;
  int parse(int argc, char *argv[]);
  std::unordered_map<std::string, std::string> parse_config(const std::string_view &file_content);
  std::mutex &config_file_mutex();
  void save_show_cursor(bool show_cursor);
  int parse_max_bitrate(std::string_view value);
  int host_max_bitrate_kbps();
  void set_host_max_bitrate_kbps(int kbps);

  /**
   * @brief Apply the configured stream resolution cap to a client-requested resolution.
   *
   * The result preserves the aspect ratio of the request and is rounded down to even
   * dimensions as required by encoders and decoders.
   * @param width Client-requested width, updated in place when the cap applies.
   * @param height Client-requested height, updated in place when the cap applies.
   * @return `true` when the resolution was capped.
   */
  bool cap_stream_resolution(int &width, int &height);
}  // namespace config
