/**
 * @file src/platform/macos/misc.h
 * @brief Miscellaneous declarations for macOS platform.
 */
#pragma once

// standard includes
#include <functional>
#include <string>

// platform includes
#include <CoreGraphics/CoreGraphics.h>

namespace platf {
  bool is_screen_capture_allowed();
  void report_screen_capture_permission_revoked(std::string reason);
  void wake_display();
  bool is_screen_locked();
  void configure_accessory_app();
  void run_headless_app_loop(const std::function<bool()> &should_stop);
  void stop_headless_app_loop();
}  // namespace platf
