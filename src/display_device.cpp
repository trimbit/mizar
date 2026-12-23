/**
 * @file src/display_device.cpp
 * @brief Definitions for display device handling.
 */
// header include
#include "display_device.h"

// standard includes
#include <cmath>
#include <exception>
#include <ios>
#include <mutex>

// local includes
#include "config.h"
#include "logging.h"
#include "platform/common.h"
#include "platform/macos/hdr_capture.h"
#include "platform/macos/virtual_display_geometry.h"
#include "platform/macos/virtual_display.h"
#include "rtsp.h"

namespace display_device {
  namespace {
    std::mutex dd_mutex;
  }  // namespace

  std::unique_ptr<platf::deinit_t> init(
    [[maybe_unused]] const std::filesystem::path &persistence_filepath,
    [[maybe_unused]] const config::video_t &video_config
  ) {
    class deinit_t: public platf::deinit_t {
    public:
      ~deinit_t() override {
        std::lock_guard lock {dd_mutex};
        try {
          platf::virtual_display_destroy();
        } catch (const std::exception &err) {
          BOOST_LOG(fatal) << err.what();
        }
      }
    };

    return std::make_unique<deinit_t>();
  }

  std::string map_output_name(const std::string &output_name) {
    return output_name;
  }

  void configure_display(
    [[maybe_unused]] const config::video_t &video_config,
    [[maybe_unused]] const rtsp_stream::launch_session_t &session
  ) {
  }

  void revert_configuration() {
  }

  bool should_use_virtual_display(
    const config::video_t &video_config,
    const rtsp_stream::launch_session_t &session
  ) {
    if (session.use_vdd.has_value()) {
      return *session.use_vdd;
    }
    if (!session.display_name.empty()) {
      return false;
    }
    if (!video_config.output_name.empty()) {
      return false;
    }
    return video_config.virtual_display == "enabled";
  }

  std::uint32_t ensure_virtual_display(
    const config::video_t &video_config,
    int width,
    int height,
    int fps,
    double requested_scale,
    bool enable_hdr,
    double *out_actual_scale,
    std::string_view client_desc
  ) {
    if (width <= 0 || height <= 0 || fps <= 0) {
      return 0;
    }

    const std::string desc = client_desc.empty() ? std::string("session") : std::string(client_desc);
    auto geometry = virtual_display::calculate(width, height, fps, requested_scale);
    if (!geometry) {
      BOOST_LOG(warning) << "HiDPI virtual display geometry is outside safe limits: stream="
                         << width << "x" << height << "@" << fps
                         << ", client=" << desc
                         << ", requested_scale=" << requested_scale
                         << ". Falling back to native 1x display.";
      geometry = virtual_display::calculate(width, height, fps, 1.0);
      if (!geometry) {
        BOOST_LOG(error) << "Native virtual display geometry is also outside safe limits: stream="
                         << width << "x" << height << "@" << fps;
        return 0;
      }
    }

    const auto vd_identity = virtual_display::identity_for_geometry(*geometry, MIZAR_VD_PRIMARY_SLOT);
    const auto requested_range = platf::macos_hdr::dynamic_range_from_view(video_config.vt.capture_dynamic_range_macos);
    const bool effective_hdr = platf::macos_hdr::virtual_display_should_enable_hdr({
      .range = requested_range,
      .platform_supports_hdr = platf::macos_platform_supports_hdr_capture(),
      .session_requests_hdr = enable_hdr,
    });
    BOOST_LOG(info) << "Virtual display geometry: stream=" << geometry->stream_width << "x" << geometry->stream_height
                    << "@" << geometry->refresh_rate << ", client=" << desc
                    << ", requested_scale=" << requested_scale
                    << ", effective_scale=" << geometry->effective_scale
                    << (geometry->clamped ? " (clamped to macOS 800x525 HiDPI floor)" : "")
                    << ", logical=" << geometry->logical_width << "x" << geometry->logical_height
                    << ", backing=" << geometry->backing_width << "x" << geometry->backing_height
                    << ", hidpi=" << (geometry->hidpi ? "yes" : "no")
                    << ", hdr=" << (effective_hdr ? "yes" : "no")
                    << ", identity vendor=0x" << std::hex << vd_identity.vendor_id << std::dec
                    << " (" << vd_identity.vendor_id << ") product=0x" << std::hex << vd_identity.product_id << std::dec
                    << " (" << vd_identity.product_id << ") serial=0x" << std::hex << vd_identity.serial_num << std::dec
                    << " (" << vd_identity.serial_num << ")";

    // Ensure display and window server are awake before creating virtual display
    platf::wake_display();

    bool reused = false;
    auto vd_id = ::virtual_display_create_ex(
      geometry->stream_width,
      geometry->stream_height,
      geometry->refresh_rate,
      geometry->logical_width,
      geometry->logical_height,
      geometry->backing_width,
      geometry->backing_height,
      vd_identity.product_id,
      effective_hdr,
      &reused
    );
    if (vd_id != 0) {
      const double live_scale = actual_virtual_display_scale(width, height, geometry->effective_scale);
      if (out_actual_scale) {
        *out_actual_scale = live_scale;
      }
      if (geometry->hidpi && live_scale <= 1.001) {
        BOOST_LOG(warning) << "Virtual display " << vd_id << " requested HiDPI (scale=" << geometry->effective_scale
                           << ", logical=" << geometry->logical_width << "x" << geometry->logical_height
                           << ") but fell back to native 1x (" << width << "x" << height << ")";
      }
      BOOST_LOG(info) << (reused ? "Reused warm virtual display " : "Created virtual display ")
                      << vd_id << " (" << width << "x" << height << "@" << fps << "Hz, scale="
                      << live_scale << ", hdr="
                      << (effective_hdr ? "yes" : "no") << ", edr_headroom=" << platf::virtual_display_get_edr_headroom() << "x)"
                      << " identity vendor=" << vd_identity.vendor_id << " product=" << vd_identity.product_id
                      << " serial=" << vd_identity.serial_num << " (CGDirectDisplayID " << vd_id << " is volatile, not identity)";
      if (!reused) {
        // Wait until WindowServer / ScreenCaptureKit reports the virtual display as capturable.
        // Returns immediately once ready (typically <200ms) instead of sleeping a fixed 5s.
        if (!platf::wait_for_virtual_display_ready(vd_id, 5000)) {
          BOOST_LOG(warning) << "Virtual display " << vd_id
                             << " was not confirmed by ScreenCaptureKit within 5000ms; continuing to capture anyway";
        }
      }
    } else {
      BOOST_LOG(warning) << "Failed to create virtual display, falling back to existing display";
    }
    return vd_id;
  }

  void create_virtual_display(
    const config::video_t &video_config,
    const rtsp_stream::launch_session_t &session
  ) {
    const bool want_virtual_display = should_use_virtual_display(video_config, session);

    // Clean up any warm virtual display when virtual display is not wanted for this session,
    // unless the client explicitly asked for that warm virtual display by ID.
    if (!want_virtual_display) {
      const auto existing_vd_id = platf::virtual_display_get_id();
      const bool targets_existing_vd = existing_vd_id != 0 &&
        !session.display_name.empty() &&
        session.display_name == std::to_string(existing_vd_id);
      if (existing_vd_id != 0 && !targets_existing_vd) {
        platf::virtual_display_destroy();
      }
      return;
    }
    if (session.width > 0 && session.height > 0 && session.fps > 0) {
      const auto requested_scale = config::virtual_display_scale_for_client(session.unique_id, session.client_uuid, session.client_name);
      const auto client_desc = session.client_name.empty()
        ? session.unique_id
        : (session.client_name + " (" + session.unique_id + ")");
      ensure_virtual_display(
        video_config,
        session.width,
        session.height,
        session.fps,
        requested_scale,
        session.enable_hdr,
        nullptr,
        client_desc
      );
    }
  }

  double actual_virtual_display_scale(int stream_width, int stream_height, double fallback_scale) {
    if (stream_width <= 0 || stream_height <= 0) {
      return fallback_scale;
    }
    int actual_logical_w = 0;
    int actual_logical_h = 0;
    int actual_backing_w = 0;
    int actual_backing_h = 0;
    if (!::virtual_display_get_actual_mode(&actual_logical_w, &actual_logical_h, &actual_backing_w, &actual_backing_h)) {
      return fallback_scale;
    }
    if (actual_logical_w <= 0 || actual_logical_h <= 0 || actual_backing_w <= 0 || actual_backing_h <= 0) {
      return fallback_scale;
    }
    // If vd_helper still holds a warm display from an earlier session with different backing
    // dimensions, do not divide the new session's stream size by the stale display's logical size.
    if (actual_backing_w != stream_width || actual_backing_h != stream_height) {
      return fallback_scale;
    }
    if (actual_backing_w == actual_logical_w && actual_backing_h == actual_logical_h) {
      return 1.0;
    }
    const double width_scale = static_cast<double>(stream_width) / static_cast<double>(actual_logical_w);
    const double height_scale = static_cast<double>(stream_height) / static_cast<double>(actual_logical_h);
    const double actual = std::sqrt(width_scale * height_scale);
    return std::isfinite(actual) ? actual : fallback_scale;
  }

  bool resize_virtual_display(
    const config::video_t &video_config,
    int width,
    int height,
    int fps,
    double requested_scale,
    bool enable_hdr,
    double *out_actual_scale
  ) {
    if (width <= 0 || height <= 0 || fps <= 0) {
      return false;
    }
    if (platf::virtual_display_get_id() == 0) {
      return false;
    }
    auto geometry = virtual_display::calculate(width, height, fps, requested_scale);
    if (!geometry) {
      geometry = virtual_display::calculate(width, height, fps, 1.0);
      if (!geometry) {
        return false;
      }
    }
    if (geometry->clamped) {
      BOOST_LOG(info) << "Clamped virtual display HiDPI scale from " << requested_scale
                      << " to " << geometry->effective_scale
                      << " (logical=" << geometry->logical_width << "x" << geometry->logical_height
                      << ", macOS minimum 800x525) for stream " << width << "x" << height;
    }
    const auto vd_identity = virtual_display::identity_for_geometry(*geometry, MIZAR_VD_PRIMARY_SLOT);
    const auto requested_range = platf::macos_hdr::dynamic_range_from_view(video_config.vt.capture_dynamic_range_macos);
    const bool effective_hdr = platf::macos_hdr::virtual_display_should_enable_hdr({
      .range = requested_range,
      .platform_supports_hdr = platf::macos_platform_supports_hdr_capture(),
      .session_requests_hdr = enable_hdr,
    });
    platf::wake_display();
    bool recreated = false;
    const auto vd_id = ::virtual_display_resize_ex(
      geometry->stream_width,
      geometry->stream_height,
      geometry->refresh_rate,
      geometry->logical_width,
      geometry->logical_height,
      geometry->backing_width,
      geometry->backing_height,
      vd_identity.product_id,
      effective_hdr,
      &recreated
    );
    if (vd_id == 0) {
      BOOST_LOG(warning) << "Failed to resize virtual display to " << width << "x" << height << "@" << fps;
      return false;
    }
    const double actual_scale = actual_virtual_display_scale(width, height, geometry->effective_scale);
    if (out_actual_scale) {
      *out_actual_scale = actual_scale;
    }
    if (geometry->hidpi && actual_scale <= 1.001) {
      BOOST_LOG(warning) << "Virtual display " << vd_id << " requested HiDPI (scale=" << geometry->effective_scale
                         << ", logical=" << geometry->logical_width << "x" << geometry->logical_height
                         << ") but fell back to native 1x (" << width << "x" << height << ")";
    }
    BOOST_LOG(info) << "Resized virtual display " << vd_id << " (" << width << "x" << height << "@" << fps
                    << "Hz, requested_scale=" << requested_scale
                    << ", scale=" << actual_scale
                    << ", hdr=" << (effective_hdr ? "yes" : "no")
                    << ", mode=" << (recreated ? "recreated" : "in-place") << ")";
    if (recreated) {
      if (!platf::wait_for_virtual_display_ready(vd_id, 2000)) {
        BOOST_LOG(warning) << "Recreated virtual display " << vd_id
                           << " was not confirmed by ScreenCaptureKit within 2000ms; continuing to capture anyway";
      }
    }
    return true;
  }

  bool reset_persistence() {
    return true;
  }

  EnumeratedDeviceList enumerate_devices() {
    return {};
  }
}  // namespace display_device
