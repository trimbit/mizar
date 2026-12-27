/**
 * @file src/local_control.h
 * @brief Protected local Unix domain socket control plane for the Mizar native macOS host shell.
 */
#pragma once

#include <cstdint>
#include <functional>
#include <memory>
#include <string>

#include <sys/types.h>

#include <nlohmann/json.hpp>

#include "thread_safe.h"

namespace local_control {

  /// Canonical process exit codes shared between mizar-core and the Mizar.app host shell.
  inline constexpr int kExitCodeCleanShutdown = 0;
  inline constexpr int kExitCodeMissingAsset = 66;
  inline constexpr int kExitCodeInvalidConfig = 78;
  inline constexpr int kExitCodeRestartRequested = 85;
  inline constexpr int kExitCodeInstanceConflict = 86;
  inline constexpr int kExitCodeEncoderHung = 87;

  struct instance_info_t {
    std::string instance_id;
    int pid {0};
    std::uint64_t generation {0};
  };

  struct callbacks_t {
    instance_info_t instance {};
    std::function<nlohmann::json()> status;
    std::function<bool(const std::string &pin, const std::string &name)> pin;
    std::function<nlohmann::json(const std::string &username, const std::string &password)> setup_credentials;
    std::function<int()> disconnect_all;
    std::function<bool(const std::string &uuid)> unpair;
    std::function<void()> request_restart;
    std::function<void()> request_shutdown;
  };

  struct options_t {
    /// Minimum interval between consecutive telemetry broadcasts (0 = immediate).
    std::uint32_t telemetry_min_interval_ms {0};
  };

  /**
   * @brief Resolve the process instance identity from environment variables or generate a unique fallback.
   */
  instance_info_t resolve_instance_info();

  /**
   * @brief Pure JSON command dispatcher for local control requests (also directly unit-testable).
   */
  nlohmann::json handle_request(const nlohmann::json &request, const callbacks_t &callbacks);

  /**
   * @brief RAII handle for the running Unix domain socket control server.
   */
  class server_t {
  public:
    virtual ~server_t() = default;
    [[nodiscard]] virtual std::string socket_path() const = 0;

    /// Monotonic discrete control-plane state sequence number (>= 1).
    [[nodiscard]] virtual std::uint64_t state_seq() const = 0;

    /// Schedule an asynchronous discrete state diff and push to subscribers (thread-safe, non-blocking).
    virtual void notify_state_changed() = 0;

    /// Schedule an asynchronous telemetry diff and push to telemetry subscribers (no-op if none).
    virtual void notify_telemetry_changed() = 0;

    /// Broadcast an immediate permissionRevoked event and refresh discrete state (thread-safe, non-blocking).
    virtual void notify_permission_revoked(std::string permission, std::string reason) = 0;
  };

  /// Global non-blocking notification helpers targeting the active default server (no-op if none running).
  void notify_state_changed();
  void notify_telemetry_changed();
  void notify_permission_revoked(std::string permission, std::string reason);

  /**
   * @brief RAII handle for a macOS kqueue parent-process exit watcher.
   */
  class parent_watcher_t {
  public:
    virtual ~parent_watcher_t() = default;
  };

  /**
   * @brief Watch `parent_pid` via kqueue EVFILT_PROC/NOTE_EXIT and invoke `on_parent_exit` once if it exits.
   * Returns nullptr if `parent_pid <= 1` or kqueue initialization fails.
   */
  std::unique_ptr<parent_watcher_t> start_parent_exit_watcher(
    pid_t parent_pid,
    std::function<void()> on_parent_exit
  );

  /**
   * @brief Starts a local Unix domain socket control server at `socket_path` (mode 0600, peer UID verified).
   * Refuses to unlink an actively listening socket or non-socket file.
   * Returns nullptr if `socket_path` is invalid, occupied by a live server, or binding fails.
   */
  std::unique_ptr<server_t> start(
    const std::string &socket_path,
    callbacks_t callbacks,
    options_t options = {}
  );

  /**
   * @brief Starts the default local control server wired to the live streaming engine.
   */
  std::unique_ptr<server_t> start_default(
    const std::string &socket_path,
    const std::string &project_version,
    std::shared_ptr<safe::event_t<bool>> shutdown_event
  );

}  // namespace local_control
