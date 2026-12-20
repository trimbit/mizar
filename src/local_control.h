/**
 * @file src/local_control.h
 * @brief Protected local Unix domain socket control plane for the Mizar native macOS host shell.
 */
#pragma once

#include <functional>
#include <memory>
#include <string>

#include <nlohmann/json.hpp>

#include "thread_safe.h"

namespace local_control {

  struct callbacks_t {
    std::function<nlohmann::json()> status;
    std::function<bool(const std::string &pin, const std::string &name)> pin;
    std::function<nlohmann::json(const std::string &username, const std::string &password)> setup_credentials;
    std::function<int()> disconnect_all;
    std::function<bool(const std::string &uuid)> unpair;
    std::function<void()> request_restart;
    std::function<void()> request_shutdown;
  };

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
  };

  /**
   * @brief Starts a local Unix domain socket control server at `socket_path` (mode 0600, peer UID verified).
   * Returns nullptr if `socket_path` is invalid or binding fails.
   */
  std::unique_ptr<server_t> start(const std::string &socket_path, callbacks_t callbacks);

  /**
   * @brief Starts the default local control server wired to the live streaming engine.
   */
  std::unique_ptr<server_t> start_default(
    const std::string &socket_path,
    const std::string &project_version,
    std::shared_ptr<safe::event_t<bool>> shutdown_event
  );

}  // namespace local_control
