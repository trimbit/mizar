/**
 * @file src/main.cpp
 * @brief Definitions for the main entry point for Mizar.
 */
// standard includes
#include <atomic>
#include <codecvt>
#include <csignal>
#include <fstream>
#include <iostream>
#include <mutex>
#include <vector>

#include <dispatch/dispatch.h>
#include <fcntl.h>
#include <sys/file.h>
#include <unistd.h>

// local includes
#include "clipboard.h"
#include "confighttp.h"
#include "local_auth_token.h"
#include "display_device.h"
#include "encoder_watchdog.h"
#include "entry_handler.h"
#include "globals.h"
#include "httpcommon.h"
#ifdef __APPLE__
  #include "local_control.h"
  #include "platform/macos/misc.h"
#endif
#include "logging.h"
#include "main.h"
#include "mizar_build_version.h"
#include "nvhttp.h"
#include "process.h"
#include "stream.h"
#include "system_tray.h"
#include "upnp.h"
#include "video.h"

extern "C" {
#include "rswrapper.h"
}

using namespace std::literals;

std::map<int, std::function<void()>> signal_handlers;
std::atomic<bool> signal_shutdown_requested {false};

void on_signal_forwarder(int sig) {
  signal_handlers.at(sig)();
}

std::mutex signal_sources_mutex;
std::vector<dispatch_source_t> signal_sources;

void on_signal_dispatch(void *ctx) {
  on_signal_forwarder(static_cast<int>(reinterpret_cast<intptr_t>(ctx)));
}

void cancel_signal_sources() {
  std::vector<dispatch_source_t> sources;
  {
    std::lock_guard lg {signal_sources_mutex};
    sources.swap(signal_sources);
  }
  for (auto src : sources) {
    dispatch_source_cancel(src);
    dispatch_release(src);
  }
}

template<class FN>
void on_signal(int sig, FN &&fn) {
  signal_handlers.emplace(sig, std::forward<FN>(fn));

  // On macOS, GCD signal sources (kqueue EVFILT_SIGNAL) deliver SIGINT/SIGTERM reliably
  // on a regular worker thread regardless of thread signal masks, and avoid unsafe
  // Boost.Log / mutex / AppKit calls inside a raw POSIX signal handler.
  std::signal(sig, SIG_IGN);
  dispatch_source_t src = dispatch_source_create(
    DISPATCH_SOURCE_TYPE_SIGNAL,
    static_cast<uintptr_t>(sig),
    0,
    dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0)
  );
  if (src) {
    dispatch_set_context(src, reinterpret_cast<void *>(static_cast<intptr_t>(sig)));
    dispatch_source_set_event_handler_f(src, on_signal_dispatch);
    dispatch_resume(src);
    std::lock_guard lg {signal_sources_mutex};
    signal_sources.push_back(src);
  }
}

std::map<std::string_view, std::function<int(const char *name, int argc, char **argv)>> cmd_to_func {
  {"creds"sv, [](const char *name, int argc, char **argv) {
     return args::creds(name, argc, argv);
   }},
  {"help"sv, [](const char *name, int argc, char **argv) {
     return args::help(name);
   }},
  {"version"sv, [](const char *name, int argc, char **argv) {
     return args::version();
   }},
};

#if defined SUNSHINE_TRAY && SUNSHINE_TRAY >= 1
constexpr bool tray_is_enabled = true;
#else
constexpr bool tray_is_enabled = false;
#endif

void mainThreadLoop(const std::shared_ptr<safe::event_t<bool>> &shutdown_event, bool tray_started) {
  const bool run_loop = tray_started;

  if (!run_loop) {
#ifdef __APPLE__
    BOOST_LOG(info) << "Starting headless macOS AppKit main loop"sv;
    std::thread shutdown_watcher {[&shutdown_event]() {
      platf::set_thread_name("shutdown_watch");
      shutdown_event->view();
      platf::stop_headless_app_loop();
    }};
    platf::run_headless_app_loop([&shutdown_event]() {
      return shutdown_event->peek();
    });
    shutdown_event->raise(true);
    shutdown_watcher.join();
    BOOST_LOG(info) << "Headless macOS AppKit main loop has exited"sv;
#else
    BOOST_LOG(info) << "No main thread features enabled, skipping event loop"sv;
    // Wait for shutdown
    shutdown_event->view();
#endif
    return;
  }

  if (shutdown_event->peek()) {
    system_tray::end_tray();
    return;
  }

  // Wake the blocking tray event loop whenever any background thread raises shutdown_event
  // (e.g. fatal RTSP/HTTP bind error during startup), preventing a portless zombie process.
  std::thread shutdown_watcher {[&shutdown_event]() {
    platf::set_thread_name("shutdown_watch");
    shutdown_event->view();
    system_tray::end_tray();
  }};

  // Main thread event loop
  BOOST_LOG(info) << "Starting main loop"sv;
  while (!shutdown_event->peek() && system_tray::process_tray_events() == 0);
  BOOST_LOG(info) << "Main loop has exited"sv;

  shutdown_event->raise(true);
  system_tray::end_tray();
  shutdown_watcher.join();
}

int main(int argc, char *argv[]) {
  lifetime::argv = argv;

#pragma GCC diagnostic push
#pragma GCC diagnostic ignored "-Wdeprecated-declarations"
  // Use UTF-8 conversion for the default C++ locale (used by boost::log)
  std::locale::global(std::locale(std::locale(), new std::codecvt_utf8<wchar_t>));
#pragma GCC diagnostic pop

  mail::man = std::make_shared<safe::mail_raw_t>();

  // parse config file
  if (const int result = config::parse(argc, argv); result != 0) {
    if (result > 0) {
      return 0;  // --help
    }
#ifdef __APPLE__
    return result == config::missing_apps_asset ? local_control::kExitCodeMissingAsset : local_control::kExitCodeInvalidConfig;
#else
    return EXIT_FAILURE;
#endif
  }

  auto log_deinit_guard = logging::init(config::sunshine.min_log_level, config::sunshine.log_file);
  if (!log_deinit_guard) {
    BOOST_LOG(error) << "Logging failed to initialize"sv;
  }

  // logging can begin at this point
  // if anything is logged prior to this point, it will appear in stdout, but not in the log viewer in the UI
  // the version should be printed to the log before anything else
  BOOST_LOG(info) << PROJECT_NAME << " version: " << PROJECT_VERSION << " commit: " << PROJECT_VERSION_COMMIT;

  // Log publisher metadata
  log_publisher_data();

  // Log modified_config_settings
  for (auto &[name, val] : config::modified_config_settings) {
    BOOST_LOG(info) << "config: '"sv << name << "' = "sv << val;
  }
  config::modified_config_settings.clear();

  if (!config::sunshine.cmd.name.empty()) {
    auto fn = cmd_to_func.find(config::sunshine.cmd.name);
    if (fn == std::end(cmd_to_func)) {
      BOOST_LOG(fatal) << "Unknown command: "sv << config::sunshine.cmd.name;

      BOOST_LOG(info) << "Possible commands:"sv;
      for (auto &[key, _] : cmd_to_func) {
        BOOST_LOG(info) << '\t' << key;
      }

      return 7;
    }

    return fn->second(argv[0], config::sunshine.cmd.argc, config::sunshine.cmd.argv);
  }

  // Prevent running multiple server instances concurrently (e.g. background service vs manual launch)
  auto lock_path = platf::appdata() / "mizar.lock";
  // 单实例锁只属于服务进程，不能被外部应用或辅助进程继承。
  int lock_fd = open(lock_path.c_str(), O_RDWR | O_CREAT | O_CLOEXEC, 0600);
  if (lock_fd >= 0) {
    if (flock(lock_fd, LOCK_EX | LOCK_NB) != 0) {
      char pid_buf[32] = {0};
      ssize_t bytes_read = read(lock_fd, pid_buf, sizeof(pid_buf) - 1);
      std::string pid_str = (bytes_read > 0) ? std::string(pid_buf) : "unknown";
      while (!pid_str.empty() && (pid_str.back() == '\n' || pid_str.back() == '\r')) {
        pid_str.pop_back();
      }
      BOOST_LOG(fatal) << "Another instance of "sv << PROJECT_NAME << " is already running (PID: "sv << pid_str << "). Exiting."sv;
      std::cerr << "Another instance of " << PROJECT_NAME << " is already running (PID: " << pid_str << "). Exiting." << std::endl;
      close(lock_fd);
      return 1;
    }
    // Write current PID to lock file
    ftruncate(lock_fd, 0);
    lseek(lock_fd, 0, SEEK_SET);
    std::string my_pid = std::to_string(getpid()) + "\n";
    write(lock_fd, my_pid.c_str(), my_pid.size());
  }
  auto lock_guard = util::fail_guard([lock_fd]() {
    if (lock_fd >= 0) {
      close(lock_fd);
    }
  });

  // Adding guard here first as it also performs recovery after crash,
  // otherwise people could theoretically end up without display output.
  // It also should be destroyed before forced shutdown to expedite the cleanup.
  auto display_device_deinit_guard = display_device::init(platf::appdata() / "display_device.state", config::video);
  if (!display_device_deinit_guard) {
    BOOST_LOG(error) << "Display device session failed to initialize"sv;
  }

  task_pool.start(1);

  // Create signal handler after logging has been initialized
  auto shutdown_event = mail::man->event<bool>(mail::shutdown);
  auto request_shutdown = [shutdown_event](const char *label) {
    if (signal_shutdown_requested.exchange(true, std::memory_order_acq_rel)) {
      return;
    }

    BOOST_LOG(info) << label << " handler called"sv;

    auto task = []() {
      BOOST_LOG(fatal) << "10 seconds passed, yet "sv << PROJECT_NAME << " is still running: Forcing shutdown"sv;
      logging::log_flush();
      lifetime::debug_trap();
    };
    task_pool.pushDelayed(task, 10s);

    // Break out of the main loop so main() unwinds guards (including display_device_deinit_guard)
    // on the main thread without concurrent mutation from a signal dispatch thread.
    shutdown_event->raise(true);
    system_tray::end_tray();
  };

  on_signal(SIGINT, [request_shutdown]() {
    request_shutdown("Interrupt");
  });

  on_signal(SIGTERM, [request_shutdown]() {
    request_shutdown("Terminate");
  });

  auto signal_sources_guard = util::fail_guard([]() {
    cancel_signal_sources();
  });

  // The threads that wait for a hung encoder cannot be stopped, so an orderly shutdown would not end.
  encoder_watchdog::set_handler([]() {
    const char *managed = std::getenv("MIZAR_HOST_MANAGED");
    const bool restart = managed && managed == "1"sv && encoder_watchdog::record_hang(platf::appdata() / "encoder_hung");
    if (restart) {
      BOOST_LOG(error) << "Ending all streams and restarting the engine with a software encoder"sv;
    } else {
      BOOST_LOG(error) << "Ending all streams. New streams are refused until the Mac is restarted"sv;
    }
    stream::session::end_after_encoder_failure();
    logging::log_flush();
    if (restart) {
      _exit(local_control::kExitCodeEncoderHung);
    }
  });

  proc::refresh(config::stream.file_apps);

  // If any of the following fail, we log an error and continue even though Mizar will not function correctly.
  // This allows access to the UI to fix configuration problems or view the logs.

  auto platf_deinit_guard = platf::init();
  if (!platf_deinit_guard) {
    BOOST_LOG(error) << "Platform failed to initialize"sv;
  }

  auto proc_deinit_guard = proc::init();
  if (!proc_deinit_guard) {
    BOOST_LOG(error) << "Proc failed to initialize"sv;
  }

  reed_solomon_init();
  auto input_deinit_guard = input::init();

  auto clipboard_deinit_guard = util::fail_guard([]() {
    clipboard::stop();
  });
  if (config::input.clipboard_sync) {
    clipboard::start();
  }

  if (input::probe_gamepads()) {
    BOOST_LOG(warning) << "No gamepad input is available"sv;
  }

  if (encoder_watchdog::hung_since_boot(platf::appdata() / "encoder_hung")) {
    encoder_watchdog::block_hardware();
    BOOST_LOG(warning) << "The hardware video encoder hangs until the Mac is restarted. Using a software encoder, which is slower"sv;
  }
  if (video::probe_encoders()) {
    BOOST_LOG(error) << "Video failed to find working encoder"sv;
  }

  if (http::init()) {
    BOOST_LOG(fatal) << "HTTP interface failed to initialize"sv;
    return -1;
  }

  std::unique_ptr<platf::deinit_t> mDNS;
  auto sync_mDNS = std::async(std::launch::async, [&mDNS]() {
    mDNS = platf::publish::start();
  });

  std::unique_ptr<platf::deinit_t> upnp_unmap;
  auto sync_upnp = std::async(std::launch::async, [&upnp_unmap]() {
    upnp_unmap = upnp::start();
  });

  // FIXME: Temporary workaround: Simple-Web_server needs to be updated or replaced
  if (shutdown_event->peek()) {
    return lifetime::desired_exit_code;
  }

  auto local_token_guard = util::fail_guard([]() {
    confighttp::local_auth_token::cleanup();
  });
  if (!confighttp::local_auth_token::initialize()) {
    BOOST_LOG(warning) << "Local Web UI token authentication is unavailable for this session"sv;
  }

  std::thread httpThread {nvhttp::start};
  std::thread configThread {confighttp::start};
  std::thread rtspThread {rtsp_stream::start};

#ifdef __APPLE__
  std::unique_ptr<local_control::server_t> local_control_guard;
  if (const char *ctrl_sock = std::getenv("MIZAR_CONTROL_SOCKET"); ctrl_sock != nullptr && ctrl_sock[0] != '\0') {
    local_control_guard = local_control::start_default(ctrl_sock, PROJECT_VERSION, shutdown_event);
  }
  const bool host_managed = []() {
    const char *env = std::getenv("MIZAR_HOST_MANAGED");
    return env != nullptr && std::string_view(env) == "1";
  }();
#else
  const bool host_managed = false;
#endif

  bool tray_started = false;
  if (tray_is_enabled && !host_managed && !shutdown_event->peek()) {
    BOOST_LOG(info) << "Starting system tray"sv;
    tray_started = (system_tray::init_tray() == 0);
  }

  mainThreadLoop(shutdown_event, tray_started);

#ifdef __APPLE__
  local_control_guard.reset();
#endif

  httpThread.join();
  configThread.join();
  // No configuration writer can restart the clipboard worker after this point.
  clipboard::stop();
  clipboard_deinit_guard.disable();
  rtspThread.join();

  cancel_signal_sources();

  task_pool.stop();
  task_pool.join();

  return lifetime::desired_exit_code;
}
