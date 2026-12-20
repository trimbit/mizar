/**
 * @file src/local_control.cpp
 * @brief Protected local Unix domain socket control plane for the Mizar native macOS host shell.
 */
#include "local_control.h"

#include <atomic>
#include <cerrno>
#include <cstring>
#include <filesystem>
#include <mutex>
#include <string_view>
#include <thread>
#include <utility>

#include <fcntl.h>
#include <poll.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <sys/un.h>
#include <unistd.h>

#include "config.h"
#include "confighttp.h"
#include "display_device.h"
#include "httpcommon.h"
#include "local_auth_token.h"
#include "logging.h"
#include "network.h"
#include "nvhttp.h"
#include "platform/common.h"
#include "platform/macos/misc.h"
#include "process.h"
#include "rtsp.h"
#include "stream.h"
#include "webrtc_transport.h"

using namespace std::literals;

namespace local_control {

  namespace {

    constexpr std::size_t kMaxRequestBytes = 8192;

    bool is_valid_four_digit_pin(std::string_view pin) {
      if (pin.size() != 4) {
        return false;
      }
      for (char ch : pin) {
        if (ch < '0' || ch > '9') {
          return false;
        }
      }
      return true;
    }

    nlohmann::json make_error(std::string message) {
      return nlohmann::json {
        {"ok", false},
        {"error", std::move(message)},
      };
    }

    nlohmann::json make_ok(nlohmann::json data = nlohmann::json::object()) {
      return nlohmann::json {
        {"ok", true},
        {"data", std::move(data)},
      };
    }

    bool write_all(int fd, std::string_view payload) {
      std::size_t written = 0;
      while (written < payload.size()) {
        const ssize_t n = ::send(fd, payload.data() + written, payload.size() - written, 0);
        if (n < 0) {
          if (errno == EINTR) {
            continue;
          }
          return false;
        }
        if (n == 0) {
          return false;
        }
        written += static_cast<std::size_t>(n);
      }
      return true;
    }

    bool read_request_line(int fd, std::string &out_line) {
      out_line.clear();
      char buf[512];
      while (out_line.size() < kMaxRequestBytes) {
        const ssize_t n = ::recv(fd, buf, sizeof(buf), 0);
        if (n < 0) {
          if (errno == EINTR) {
            continue;
          }
          return false;
        }
        if (n == 0) {
          break;
        }
        const auto chunk = std::string_view(buf, static_cast<std::size_t>(n));
        const auto nl = chunk.find('\n');
        if (nl != std::string_view::npos) {
          out_line.append(chunk.substr(0, nl));
          return true;
        }
        if (out_line.size() + chunk.size() > kMaxRequestBytes) {
          return false;
        }
        out_line.append(chunk);
      }
      return !out_line.empty();
    }

    bool peer_is_same_user(int client_fd) {
      uid_t euid = 0;
      gid_t egid = 0;
      if (::getpeereid(client_fd, &euid, &egid) != 0) {
        return false;
      }
      return euid == ::geteuid();
    }

    class unix_control_server_t final: public server_t {
    public:
      unix_control_server_t(std::string path, int listen_fd, int wake_read_fd, int wake_write_fd, callbacks_t callbacks):
          socket_path_(std::move(path)),
          listen_fd_(listen_fd),
          wake_read_fd_(wake_read_fd),
          wake_write_fd_(wake_write_fd),
          callbacks_(std::move(callbacks)) {
        worker_ = std::thread([this]() {
          platf::set_thread_name("local_ctrl");
          run();
        });
      }

      ~unix_control_server_t() override {
        stop_requested_.store(true, std::memory_order_release);
        if (wake_write_fd_ >= 0) {
          const char byte = 1;
          (void) ::write(wake_write_fd_, &byte, 1);
        }
        if (worker_.joinable()) {
          worker_.join();
        }
        if (listen_fd_ >= 0) {
          ::close(listen_fd_);
        }
        if (wake_read_fd_ >= 0) {
          ::close(wake_read_fd_);
        }
        if (wake_write_fd_ >= 0) {
          ::close(wake_write_fd_);
        }
        if (!socket_path_.empty()) {
          ::unlink(socket_path_.c_str());
        }
      }

      [[nodiscard]] std::string socket_path() const override {
        return socket_path_;
      }

    private:
      void run() {
        while (!stop_requested_.load(std::memory_order_acquire)) {
          struct pollfd fds[2];
          fds[0].fd = listen_fd_;
          fds[0].events = POLLIN;
          fds[0].revents = 0;
          fds[1].fd = wake_read_fd_;
          fds[1].events = POLLIN;
          fds[1].revents = 0;

          const int rc = ::poll(fds, 2, -1);
          if (rc < 0) {
            if (errno == EINTR) {
              continue;
            }
            break;
          }
          if ((fds[1].revents & POLLIN) != 0 || stop_requested_.load(std::memory_order_acquire)) {
            break;
          }
          if ((fds[0].revents & POLLIN) != 0) {
            handle_accept();
          }
        }
      }

      void handle_accept() {
        const int client_fd = ::accept(listen_fd_, nullptr, nullptr);
        if (client_fd < 0) {
          return;
        }

        const int one = 1;
        (void) ::setsockopt(client_fd, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof(one));
        struct timeval tv {};
        tv.tv_sec = 2;
        tv.tv_usec = 0;
        (void) ::setsockopt(client_fd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));
        (void) ::setsockopt(client_fd, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof(tv));

        if (!peer_is_same_user(client_fd)) {
          BOOST_LOG(warning) << "Rejected local control connection from unauthorized UID"sv;
          ::close(client_fd);
          return;
        }

        std::string raw_line;
        nlohmann::json reply;
        if (!read_request_line(client_fd, raw_line)) {
          reply = make_error("Failed to read request");
        } else {
          try {
            const auto req = nlohmann::json::parse(raw_line);
            reply = handle_request(req, callbacks_);
          } catch (const std::exception &e) {
            reply = make_error(std::string("Invalid JSON: ") + e.what());
          }
        }

        std::string serialized = reply.dump();
        serialized.push_back('\n');
        (void) write_all(client_fd, serialized);
        ::close(client_fd);
      }

      std::string socket_path_;
      int listen_fd_ {-1};
      int wake_read_fd_ {-1};
      int wake_write_fd_ {-1};
      callbacks_t callbacks_;
      std::atomic<bool> stop_requested_ {false};
      std::thread worker_;
    };

  }  // namespace

  nlohmann::json handle_request(const nlohmann::json &request, const callbacks_t &callbacks) {
    if (!request.is_object()) {
      return make_error("Request must be a JSON object");
    }
    const auto cmd_it = request.find("cmd");
    if (cmd_it == request.end() || !cmd_it->is_string()) {
      return make_error("Missing string field 'cmd'");
    }
    const std::string cmd = cmd_it->get<std::string>();

    if (cmd == "status") {
      if (!callbacks.status) {
        return make_error("Status callback unavailable");
      }
      return make_ok(callbacks.status());
    }

    if (cmd == "pin") {
      if (!callbacks.pin) {
        return make_error("PIN callback unavailable");
      }
      const std::string pin = request.value("pin", std::string {});
      const std::string name = request.value("name", std::string {});
      if (!is_valid_four_digit_pin(pin)) {
        return make_error("PIN must be a 4-digit code (0000-9999)");
      }
      const bool paired = callbacks.pin(pin, name);
      if (!paired) {
        return make_error("PIN pairing failed or no client waiting for PIN");
      }
      return make_ok({{"paired", true}});
    }

    if (cmd == "setup_credentials") {
      if (!callbacks.setup_credentials) {
        return make_error("Credential setup unavailable");
      }
      const std::string username = request.value("username", std::string {});
      const std::string password = request.value("password", std::string {});
      if (username.empty() || username.find_first_not_of(" \t\r\n") == std::string::npos) {
        return make_error("Username must not be empty");
      }
      if (password.empty()) {
        return make_error("Password must not be empty");
      }
      return callbacks.setup_credentials(username, password);
    }

    if (cmd == "disconnect_all") {
      if (!callbacks.disconnect_all) {
        return make_error("Disconnect callback unavailable");
      }
      const int disconnected = callbacks.disconnect_all();
      return make_ok({{"disconnected", disconnected}});
    }

    if (cmd == "unpair") {
      if (!callbacks.unpair) {
        return make_error("Unpair callback unavailable");
      }
      const std::string uuid = request.value("uuid", std::string {});
      if (uuid.empty()) {
        return make_error("Missing client uuid");
      }
      const bool removed = callbacks.unpair(uuid);
      if (!removed) {
        return make_error("Client not found");
      }
      return make_ok({{"unpaired", true}});
    }

    if (cmd == "restart") {
      if (!callbacks.request_restart) {
        return make_error("Restart callback unavailable");
      }
      callbacks.request_restart();
      return make_ok({{"restarting", true}});
    }

    if (cmd == "shutdown") {
      if (!callbacks.request_shutdown) {
        return make_error("Shutdown callback unavailable");
      }
      callbacks.request_shutdown();
      return make_ok({{"shuttingDown", true}});
    }

    return make_error("Unknown command: " + cmd);
  }

  std::unique_ptr<server_t> start(const std::string &socket_path, callbacks_t callbacks) {
    if (socket_path.empty()) {
      return nullptr;
    }

    struct sockaddr_un addr {};
    if (socket_path.size() >= sizeof(addr.sun_path)) {
      BOOST_LOG(error) << "Local control socket path exceeds sun_path limit: "sv << socket_path;
      return nullptr;
    }

    std::error_code ec;
    const auto parent = std::filesystem::path(socket_path).parent_path();
    if (!parent.empty()) {
      std::filesystem::create_directories(parent, ec);
      if (ec) {
        BOOST_LOG(error) << "Failed to create local control socket directory: "sv << ec.message();
        return nullptr;
      }
      (void) ::chmod(parent.c_str(), 0700);
    }

    int wake_fds[2] = {-1, -1};
    if (::pipe(wake_fds) != 0) {
      BOOST_LOG(error) << "Failed to create wakeup pipe for local control server: "sv << std::strerror(errno);
      return nullptr;
    }
    (void) ::fcntl(wake_fds[0], F_SETFD, FD_CLOEXEC);
    (void) ::fcntl(wake_fds[1], F_SETFD, FD_CLOEXEC);

    const int listen_fd = ::socket(AF_UNIX, SOCK_STREAM, 0);
    if (listen_fd < 0) {
      BOOST_LOG(error) << "Failed to create AF_UNIX socket: "sv << std::strerror(errno);
      ::close(wake_fds[0]);
      ::close(wake_fds[1]);
      return nullptr;
    }
    (void) ::fcntl(listen_fd, F_SETFD, FD_CLOEXEC);

    ::unlink(socket_path.c_str());

    addr.sun_family = AF_UNIX;
    std::memcpy(addr.sun_path, socket_path.c_str(), socket_path.size() + 1);

    const mode_t old_umask = ::umask(0177);
    const int bind_rc = ::bind(listen_fd, reinterpret_cast<struct sockaddr *>(&addr), sizeof(addr));
    ::umask(old_umask);

    if (bind_rc != 0) {
      BOOST_LOG(error) << "Failed to bind local control socket '"sv << socket_path << "': "sv << std::strerror(errno);
      ::close(listen_fd);
      ::close(wake_fds[0]);
      ::close(wake_fds[1]);
      return nullptr;
    }

    (void) ::chmod(socket_path.c_str(), 0600);

    if (::listen(listen_fd, 8) != 0) {
      BOOST_LOG(error) << "Failed to listen on local control socket: "sv << std::strerror(errno);
      ::unlink(socket_path.c_str());
      ::close(listen_fd);
      ::close(wake_fds[0]);
      ::close(wake_fds[1]);
      return nullptr;
    }

    BOOST_LOG(info) << "Local control socket listening at "sv << socket_path;
    return std::make_unique<unix_control_server_t>(
      socket_path,
      listen_fd,
      wake_fds[0],
      wake_fds[1],
      std::move(callbacks)
    );
  }

  std::unique_ptr<server_t> start_default(
    const std::string &socket_path,
    const std::string &project_version,
    std::shared_ptr<safe::event_t<bool>> shutdown_event
  ) {
    auto cred_mutex = std::make_shared<std::mutex>();

    callbacks_t cbs;
    cbs.status = [project_version]() -> nlohmann::json {
      const std::string host_name = !config::nvhttp.sunshine_name.empty() ?
                                      config::nvhttp.sunshine_name :
                                      platf::get_host_name();

      const int running_app_id = proc::proc.running();
      std::string running_app_name;
      if (running_app_id > 0) {
        for (const auto &app : proc::proc.get_apps()) {
          try {
            if (std::stoi(app.id) == running_app_id) {
              running_app_name = app.name;
              break;
            }
          } catch (...) {
          }
        }
      }

      const auto running_sessions = stream::session::list_running_sessions();
      nlohmann::json sessions_json = nlohmann::json::array();
      std::size_t session_index = 0;
      for (const auto &s : running_sessions) {
        ++session_index;
        sessions_json.push_back({
          {"id", s.transport + "-" + std::to_string(session_index)},
          {"type", s.transport},
          {"clientName", s.client_name},
          {"address", s.client_address},
          {"appName", running_app_name},
          {"transport", s.transport},
          {"width", s.width},
          {"height", s.height},
          {"fps", s.fps},
          {"scale", s.scale},
          {"bitrateKbps", s.total_bitrate_kbps},
        });
      }

      const nlohmann::json clients = nvhttp::get_all_clients();
      nlohmann::json paired_clients = clients.is_array() ? clients : nlohmann::json::array();

      const auto creds = http::get_user_creds();
      return nlohmann::json {
        {"version", project_version},
        {"hostName", host_name},
        {"webPort", static_cast<int>(net::map_port(confighttp::PORT_HTTPS))},
        {"credentialsConfigured", !creds.username.empty()},
        {"screenCaptureAllowed", platf::is_screen_capture_allowed()},
        {"activeSessions", stream::total_active_session_count()},
        {"localAuthTokenPath", confighttp::local_auth_token::current_path()},
        {"runningAppId", running_app_id},
        {"sessions", std::move(sessions_json)},
        {"pairedClients", std::move(paired_clients)},
      };
    };

    cbs.pin = [](const std::string &pin, const std::string &name) -> bool {
      return nvhttp::pin(pin, name);
    };

    cbs.setup_credentials = [cred_mutex](const std::string &username, const std::string &password) -> nlohmann::json {
      std::lock_guard<std::mutex> lg(*cred_mutex);
      if (!http::get_user_creds().username.empty()) {
        return make_error("Credentials are already configured");
      }
      if (http::save_user_creds(config::sunshine.credentials_file, username, password) != 0 ||
          http::reload_user_creds(config::sunshine.credentials_file) != 0) {
        return make_error("Failed to save credentials");
      }
      return make_ok({{"credentialsConfigured", true}});
    };

    cbs.disconnect_all = []() -> int {
      const int prev_count = stream::total_active_session_count();
      rtsp_stream::terminate_sessions();
      webrtc::terminate_sessions();
      stream::clear_pending_host_sessions();
      if (proc::proc.running() > 0) {
        proc::proc.terminate();
      }
      display_device::revert_configuration();
      platf::virtual_display_destroy();
      return prev_count;
    };

    cbs.unpair = [](const std::string &uuid) -> bool {
      return nvhttp::unpair_client(uuid);
    };

    cbs.request_restart = [shutdown_event]() {
      if (shutdown_event) {
        shutdown_event->raise(true);
      }
    };

    cbs.request_shutdown = [shutdown_event]() {
      if (shutdown_event) {
        shutdown_event->raise(true);
      }
    };

    return start(socket_path, std::move(cbs));
  }

}  // namespace local_control
