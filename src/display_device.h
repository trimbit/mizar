/**
 * @file src/display_device.h
 * @brief Declarations for display device handling.
 */
#pragma once

// standard includes
#include <atomic>
#include <filesystem>
#include <memory>
#include <optional>
#include <string>
#include <string_view>
#include <vector>

// local includes
#include "platform/common.h"

namespace config {
  struct display_runtime_config_t;
  struct video_t;
}

namespace rtsp_stream {
  struct launch_session_t;
}

namespace display_device {
  /**
   * @brief Additional info for an active enumerated display device.
   */
  struct DeviceInfo {};

  /**
   * @brief Minimal representation of an enumerated display device.
   */
  struct EnumeratedDevice {
    std::string m_device_id;
    std::string m_friendly_name;
    std::optional<DeviceInfo> m_info;
  };

  using EnumeratedDeviceList = std::vector<EnumeratedDevice>;

  /**
   * @brief Initialize display device lifecycle management.
   * @param persistence_filepath Unused on macOS; retained for API compatibility.
   * @param video_config User's video related configuration.
   * @returns A deinit_t instance that performs cleanup (including destroying any macOS virtual display) when destroyed.
   */
  [[nodiscard]] std::unique_ptr<platf::deinit_t> init(const std::filesystem::path &persistence_filepath, const config::video_t &video_config);

  /**
   * @brief Map the output name to a specific display.
   * @param output_name The user-configurable output name.
   * @returns Mapped display name (passthrough on macOS).
   */
  [[nodiscard]] std::string map_output_name(const std::string &output_name);

  /**
   * @brief Configure the display device based on the user configuration and the session information.
   * @param video_config User's video related configuration.
   * @param session Session information.
   */
  void configure_display(const config::video_t &video_config, const rtsp_stream::launch_session_t &session);

  /**
   * @brief Revert the display configuration and restore the previous state.
   */
  void revert_configuration();

  /**
   * @brief Decide whether a session should create/use the macOS virtual display.
   *
   * Priority order:
   * 1. Explicit per-session `session.use_vdd` (true = virtual, false = physical)
   * 2. Explicit per-session `session.display_name` (non-empty = target that display)
   * 3. Explicit host default `video_config.output_name` (non-empty = target that physical display)
   * 4. Host default `video_config.virtual_display == "enabled"`
   */
  [[nodiscard]] bool should_use_virtual_display(
    const config::display_runtime_config_t &display_config,
    const rtsp_stream::launch_session_t &session
  );

  [[nodiscard]] bool should_use_virtual_display(
    const config::video_t &video_config,
    const rtsp_stream::launch_session_t &session
  );

  struct display_snapshot_t {
    std::vector<platf::display_info_t> displays;
    int active_index {-1};
    std::string active_display_id;
    bool has_virtual_display {false};
    std::string virtual_display_id;
  };

  /**
   * @brief Capture a consistent snapshot of enumerated displays, active captured display, and virtual display state.
   */
  [[nodiscard]] display_snapshot_t snapshot_displays();

  struct destroy_virtual_display_result_t {
    bool ok {false};
    bool existed {false};
    std::string reason;
  };

  /**
   * @brief Safely destroy the active macOS virtual display, switching capture to a physical
   *        display first when needed (or letting headless macOS restore its fallback framebuffer).
   */
  [[nodiscard]] destroy_virtual_display_result_t destroy_virtual_display_safely(
    std::string_view caller_desc,
    const std::atomic<bool> *cancel = nullptr
  );

  /**
   * @brief Create a virtual display matching the client's requested resolution (macOS only).
   * @param video_config User's video related configuration.
   * @param session Session information containing width, height, and fps.
   * @note Must be called AFTER probe_encoders() to avoid capturing an unready display.
   */
  void create_virtual_display(const config::video_t &video_config, const rtsp_stream::launch_session_t &session);

  /**
   * @brief Create or reuse a macOS virtual display on demand (used for session startup and live hot-switching).
   * @return Active CGDirectDisplayID on success, or 0 on failure.
   */
  std::uint32_t ensure_virtual_display(
    const config::video_t &video_config,
    int width,
    int height,
    int fps,
    double requested_scale,
    bool enable_hdr = false,
    double *out_actual_scale = nullptr,
    std::string_view client_desc = {}
  );

  /**
   * @brief Dynamically resize the active macOS virtual display without disconnecting the stream.
   * @param out_actual_scale Optional output receiving the actual active scale after clamping or 1x fallback.
   */
  bool resize_virtual_display(
    const config::video_t &video_config,
    int width,
    int height,
    int fps,
    double requested_scale,
    bool enable_hdr = false,
    double *out_actual_scale = nullptr
  );

  /**
   * @brief Resolve the actual active scale of the macOS virtual display for the given stream size.
   * @return Actual scale from the live virtual display mode when active, or fallback_scale otherwise.
   */
  double actual_virtual_display_scale(int stream_width, int stream_height, double fallback_scale);

  /**
   * @brief Reset persisted display device state (no-op returning true on macOS).
   * @return True if persistence was reset, false otherwise.
   */
  [[nodiscard]] bool reset_persistence();

  /**
   * @brief Enumerate the available devices.
   * @return A list of devices (empty on macOS).
   */
  [[nodiscard]] EnumeratedDeviceList enumerate_devices();
}  // namespace display_device
