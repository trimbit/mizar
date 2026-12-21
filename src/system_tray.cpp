/**
 * @file src/system_tray.cpp
 * @brief Definitions for the system tray icon and notification system.
 */
// macros
#if defined SUNSHINE_TRAY && SUNSHINE_TRAY >= 1

  #include <dispatch/dispatch.h>

  // standard includes
  #include <atomic>
  #include <chrono>
  #include <csignal>
  #include <format>
  #include <mutex>
  #include <string>
  #include <thread>

  // lib includes
  #include <boost/filesystem.hpp>
  #include <boost/process/v1/environment.hpp>
  #include <tray/src/tray.h>

  // local includes
  #include "confighttp.h"
  #include "logging.h"
  #include "platform/common.h"
  #include "process.h"
  #include "src/entry_handler.h"
  #include "src/platform/macos/misc.h"

using namespace std::literals;

// system_tray namespace
namespace system_tray {
  static std::mutex tray_state_mutex;
  static std::atomic tray_initialized = false;
  static std::atomic tray_exit_requested = false;

  void tray_open_ui_cb([[maybe_unused]] struct tray_menu *item) {
    BOOST_LOG(info) << "Opening UI from system tray"sv;
    launch_ui();
  }

  void tray_restart_cb([[maybe_unused]] struct tray_menu *item) {
    BOOST_LOG(info) << "Restarting from system tray"sv;

    platf::restart();
  }

  void tray_quit_cb([[maybe_unused]] struct tray_menu *item) {
    BOOST_LOG(info) << "Quitting from system tray"sv;
    platf::quit();
  }

  const char *tray_icon_default() {
    static const std::string path = (confighttp::web_dir() / "images" / "logo-sunshine-16.png").string();
    return path.c_str();
  }

  const char *tray_icon_playing() {
    static const std::string path = (confighttp::web_dir() / "images" / "sunshine-playing-16.png").string();
    return path.c_str();
  }

  const char *tray_icon_pausing() {
    static const std::string path = (confighttp::web_dir() / "images" / "sunshine-pausing-16.png").string();
    return path.c_str();
  }

  const char *tray_icon_locked() {
    static const std::string path = (confighttp::web_dir() / "images" / "sunshine-locked-16.png").string();
    return path.c_str();
  }

  // Tray menu
  static struct tray tray = {
    .icon = nullptr,
    .tooltip = PROJECT_NAME,
    .menu =
      (struct tray_menu[]) {
        // todo - use boost/locale to translate menu strings
        {.text = "Open Mizar", .cb = tray_open_ui_cb},
        {.text = "-"},
        {.text = "Restart", .cb = tray_restart_cb},
        {.text = "Quit", .cb = tray_quit_cb},
        {.text = nullptr}
      },
    .iconPathCount = 4,
    .allIconPaths = {nullptr, nullptr, nullptr, nullptr},
  };

  int init_tray() {
    if (tray_exit_requested.load(std::memory_order_acquire)) {
      BOOST_LOG(info) << "Skipping system tray creation because shutdown was already requested"sv;
      return 1;
    }

    tray.icon = tray_icon_default();
    tray.allIconPaths[0] = tray_icon_default();
    tray.allIconPaths[1] = tray_icon_locked();
    tray.allIconPaths[2] = tray_icon_playing();
    tray.allIconPaths[3] = tray_icon_pausing();

    // Match bundled Mizar.app's LSUIElement=true when running unbundled CLI binaries so AppKit
    // stays an accessory background agent instead of stealing focus or triggering App Nap quirks.
    platf::configure_accessory_app();

    if (tray_init(&tray) < 0) {
      BOOST_LOG(warning) << "Failed to create system tray"sv;
      return 1;
    }

    BOOST_LOG(info) << "System tray created"sv;
    bool exit_immediately = false;
    {
      std::lock_guard lg {tray_state_mutex};
      if (tray_exit_requested.load(std::memory_order_acquire)) {
        exit_immediately = true;
      } else {
        tray_initialized.store(true, std::memory_order_release);
      }
    }
    if (exit_immediately) {
      tray_exit();
      return 1;
    }
    return 0;
  }

  int process_tray_events() {
    if (tray_exit_requested.load(std::memory_order_acquire)) {
      return -1;
    }

    if (!tray_initialized.load(std::memory_order_acquire)) {
      BOOST_LOG(error) << "System tray is not initialized"sv;
      return 1;
    }

    // Block until an event is processed or tray_quit() is called
    return tray_loop(1);
  }

  int end_tray() {
    bool should_exit = false;
    {
      std::lock_guard lg {tray_state_mutex};
      tray_exit_requested.store(true, std::memory_order_release);
      if (tray_initialized.exchange(false, std::memory_order_acq_rel)) {
        should_exit = true;
      }
    }
    if (should_exit) {
      tray_exit();
    }
    return 0;
  }

  void update_tray_playing(std::string app_name) {
    std::lock_guard lg {tray_state_mutex};
    if (!tray_initialized.load(std::memory_order_acquire)) {
      return;
    }

    tray.notification_title = nullptr;
    tray.notification_text = nullptr;
    tray.notification_cb = nullptr;
    tray.notification_icon = nullptr;
    tray.icon = tray_icon_playing();
    tray_update(&tray);

    static std::string msg;
    msg = std::format("Streaming started for {}", app_name);
    tray.icon = tray_icon_playing();
    tray.notification_title = "Stream Started";
    tray.notification_text = msg.c_str();
    tray.tooltip = msg.c_str();
    tray.notification_icon = tray_icon_playing();
    tray_update(&tray);
  }

  void update_tray_pausing(std::string app_name) {
    std::lock_guard lg {tray_state_mutex};
    if (!tray_initialized.load(std::memory_order_acquire)) {
      return;
    }

    tray.notification_title = nullptr;
    tray.notification_text = nullptr;
    tray.notification_cb = nullptr;
    tray.notification_icon = nullptr;
    tray.icon = tray_icon_pausing();
    tray_update(&tray);

    static std::string msg;
    msg = std::format("Streaming paused for {}", app_name);
    tray.icon = tray_icon_pausing();
    tray.notification_title = "Stream Paused";
    tray.notification_text = msg.c_str();
    tray.tooltip = msg.c_str();
    tray.notification_icon = tray_icon_pausing();
    tray_update(&tray);
  }

  void update_tray_stopped(std::string app_name) {
    std::lock_guard lg {tray_state_mutex};
    if (!tray_initialized.load(std::memory_order_acquire)) {
      return;
    }

    tray.notification_title = nullptr;
    tray.notification_text = nullptr;
    tray.notification_cb = nullptr;
    tray.notification_icon = nullptr;
    tray.icon = tray_icon_default();
    tray_update(&tray);

    static std::string msg;
    msg = std::format("Application {} successfully stopped", app_name);
    tray.icon = tray_icon_default();
    tray.notification_icon = tray_icon_default();
    tray.notification_title = "Application Stopped";
    tray.notification_text = msg.c_str();
    tray.tooltip = PROJECT_NAME;
    tray_update(&tray);
  }

  void update_tray_require_pin() {
    std::lock_guard lg {tray_state_mutex};
    if (!tray_initialized.load(std::memory_order_acquire)) {
      return;
    }

    tray.notification_title = nullptr;
    tray.notification_text = nullptr;
    tray.notification_cb = nullptr;
    tray.notification_icon = nullptr;
    tray.icon = tray_icon_default();
    tray_update(&tray);
    tray.icon = tray_icon_default();
    tray.notification_title = "Incoming Pairing Request";
    tray.notification_text = "Click here to complete the pairing process";
    tray.notification_icon = tray_icon_locked();
    tray.tooltip = PROJECT_NAME;
    tray.notification_cb = []() {
      launch_ui("/pin");
    };
    tray_update(&tray);
  }

  // Threading functions available on all platforms
  static void tray_thread_worker() {
    platf::set_thread_name("system_tray");
    BOOST_LOG(info) << "System tray thread started"sv;

    // Initialize the tray in this thread
    if (init_tray() != 0) {
      BOOST_LOG(error) << "Failed to initialize tray in thread"sv;
      return;
    }

    // Main tray event loop
    while (process_tray_events() == 0);

    BOOST_LOG(info) << "System tray thread ended"sv;
  }

  int init_tray_threaded() {
    try {
      auto tray_thread = std::thread(tray_thread_worker);

      // The tray thread doesn't require strong lifetime management.
      // It will exit asynchronously when tray_exit() is called.
      tray_thread.detach();

      BOOST_LOG(info) << "System tray thread initialized successfully"sv;
      return 0;
    } catch (const std::exception &e) {
      BOOST_LOG(error) << "Failed to create tray thread: " << e.what();
      return 1;
    }
  }

}  // namespace system_tray
#endif
