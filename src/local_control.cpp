/**
 * @file src/local_control.cpp
 * @brief Protected local Unix domain socket control plane for the Mizar native macOS host shell.
 */
#include "local_control.h"

#include <atomic>
#include <cerrno>
#include <charconv>
#include <cstdlib>
#include <cstring>
#include <filesystem>
#include <format>
#include <iomanip>
#include <mutex>
#include <random>
#include <signal.h>
#include <sstream>
#include <string_view>
#include <thread>
#include <utility>

#include <fcntl.h>
#include <poll.h>
#include <sys/event.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <sys/un.h>
#include <unistd.h>

#include "config.h"
#include "confighttp.h"
#include "display_device.h"
#include "entry_handler.h"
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

    enum class socket_path_state_e {
      absent,
      stale_socket,
      live_socket,
      non_socket,
    };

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

    nlohmann::json make_error(std::string_view code, std::string message) {
      return nlohmann::json {
        {"ok", false},
        {"error", {
          {"code", std::string(code)},
          {"message", std::move(message)},
        }},
      };
    }

    nlohmann::json make_ok(nlohmann::json data = nlohmann::json::object()) {
      return nlohmann::json {
        {"ok", true},
        {"data", std::move(data)},
      };
    }

    std::string generate_random_hex_suffix() {
      std::random_device rd;
      const std::uint64_t hi = static_cast<std::uint64_t>(rd());
      const std::uint64_t lo = static_cast<std::uint64_t>(rd());
      const std::uint64_t value = (hi << 32) ^ lo;
      std::ostringstream oss;
      oss << std::hex << std::setw(16) << std::setfill('0') << value;
      return oss.str();
    }

    bool parse_uint64_strict(std::string_view raw, std::uint64_t &out) {
      if (raw.empty()) {
        return false;
      }
      std::uint64_t parsed = 0;
      const auto *begin = raw.data();
      const auto *end = raw.data() + raw.size();
      const auto [ptr, ec] = std::from_chars(begin, end, parsed);
      if (ec != std::errc {} || ptr != end) {
        return false;
      }
      out = parsed;
      return true;
    }

    bool parse_pid_strict(std::string_view raw, pid_t &out) {
      std::uint64_t parsed = 0;
      if (!parse_uint64_strict(raw, parsed) || parsed <= 1 || parsed > static_cast<std::uint64_t>(std::numeric_limits<pid_t>::max())) {
        return false;
      }
      out = static_cast<pid_t>(parsed);
      return true;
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

    enum class read_line_status_e {
      ok,
      peer_closed_empty,
      error,
    };

    read_line_status_e read_request_line(int fd, std::string &out_line) {
      out_line.clear();
      char buf[512];
      while (out_line.size() < kMaxRequestBytes) {
        const ssize_t n = ::recv(fd, buf, sizeof(buf), 0);
        if (n < 0) {
          if (errno == EINTR) {
            continue;
          }
          return read_line_status_e::error;
        }
        if (n == 0) {
          return out_line.empty() ? read_line_status_e::peer_closed_empty : read_line_status_e::ok;
        }
        const auto chunk = std::string_view(buf, static_cast<std::size_t>(n));
        const auto nl = chunk.find('\n');
        if (nl != std::string_view::npos) {
          out_line.append(chunk.substr(0, nl));
          return read_line_status_e::ok;
        }
        if (out_line.size() + chunk.size() > kMaxRequestBytes) {
          return read_line_status_e::error;
        }
        out_line.append(chunk);
      }
      return out_line.empty() ? read_line_status_e::error : read_line_status_e::ok;
    }

    bool peer_is_same_user(int client_fd) {
      uid_t euid = 0;
      gid_t egid = 0;
      if (::getpeereid(client_fd, &euid, &egid) != 0) {
        return false;
      }
      return euid == ::geteuid();
    }

    socket_path_state_e inspect_socket_path(const std::string &socket_path) {
      struct stat st {};
      if (::lstat(socket_path.c_str(), &st) != 0) {
        return errno == ENOENT ? socket_path_state_e::absent : socket_path_state_e::non_socket;
      }
      if (!S_ISSOCK(st.st_mode)) {
        return socket_path_state_e::non_socket;
      }

      const int probe_fd = ::socket(AF_UNIX, SOCK_STREAM, 0);
      if (probe_fd < 0) {
        return socket_path_state_e::live_socket;
      }
      (void) ::fcntl(probe_fd, F_SETFD, FD_CLOEXEC);
      const int flags = ::fcntl(probe_fd, F_GETFL, 0);
      if (flags >= 0) {
        (void) ::fcntl(probe_fd, F_SETFL, flags | O_NONBLOCK);
      }

      struct sockaddr_un addr {};
      addr.sun_family = AF_UNIX;
      std::memcpy(addr.sun_path, socket_path.c_str(), socket_path.size() + 1);

      const int rc = ::connect(probe_fd, reinterpret_cast<struct sockaddr *>(&addr), sizeof(addr));
      const int saved_errno = errno;
      ::close(probe_fd);

      if (rc == 0 || saved_errno == EINPROGRESS || saved_errno == EAGAIN) {
        return socket_path_state_e::live_socket;
      }
      if (saved_errno == ECONNREFUSED || saved_errno == ENOENT) {
        return socket_path_state_e::stale_socket;
      }
      return socket_path_state_e::live_socket;
    }

    class kqueue_parent_watcher_t final: public parent_watcher_t {
    public:
      kqueue_parent_watcher_t(
        int kq_fd,
        int wake_read_fd,
        int wake_write_fd,
        pid_t parent_pid,
        std::function<void()> on_parent_exit
      ):
          kq_fd_(kq_fd),
          wake_read_fd_(wake_read_fd),
          wake_write_fd_(wake_write_fd),
          parent_pid_(parent_pid),
          on_parent_exit_(std::move(on_parent_exit)) {
        worker_ = std::thread([this]() {
          platf::set_thread_name("host_watch");
          run();
        });
      }

      ~kqueue_parent_watcher_t() override {
        stop_requested_.store(true, std::memory_order_release);
        if (wake_write_fd_ >= 0) {
          const char byte = 1;
          (void) ::write(wake_write_fd_, &byte, 1);
        }
        if (worker_.joinable()) {
          worker_.join();
        }
        if (kq_fd_ >= 0) {
          ::close(kq_fd_);
        }
        if (wake_read_fd_ >= 0) {
          ::close(wake_read_fd_);
        }
        if (wake_write_fd_ >= 0) {
          ::close(wake_write_fd_);
        }
      }

    private:
      void run() {
        // Double-check after EVFILT_PROC registration to close any race where the parent died right before registration.
        if (::kill(parent_pid_, 0) != 0 && errno == ESRCH) {
          fire_once();
          return;
        }

        while (!stop_requested_.load(std::memory_order_acquire)) {
          struct kevent ev {};
          const int n = ::kevent(kq_fd_, nullptr, 0, &ev, 1, nullptr);
          if (n < 0) {
            if (errno == EINTR) {
              continue;
            }
            break;
          }
          if (n == 0) {
            continue;
          }
          if (stop_requested_.load(std::memory_order_acquire) ||
              (ev.filter == EVFILT_READ && static_cast<int>(ev.ident) == wake_read_fd_)) {
            break;
          }
          if (ev.filter == EVFILT_PROC && (ev.fflags & NOTE_EXIT) != 0) {
            fire_once();
            break;
          }
        }
      }

      void fire_once() {
        if (!stop_requested_.load(std::memory_order_acquire) &&
            !fired_.exchange(true, std::memory_order_acq_rel) &&
            on_parent_exit_) {
          on_parent_exit_();
        }
      }

      int kq_fd_ {-1};
      int wake_read_fd_ {-1};
      int wake_write_fd_ {-1};
      pid_t parent_pid_ {-1};
      std::function<void()> on_parent_exit_;
      std::atomic<bool> stop_requested_ {false};
      std::atomic<bool> fired_ {false};
      std::thread worker_;
    };

    class unix_control_server_t final: public server_t {
    public:
      unix_control_server_t(
        std::string path,
        int listen_fd,
        int wake_read_fd,
        int wake_write_fd,
        dev_t bound_dev,
        ino_t bound_ino,
        callbacks_t callbacks,
        std::unique_ptr<parent_watcher_t> parent_watcher = nullptr
      ):
          socket_path_(std::move(path)),
          listen_fd_(listen_fd),
          wake_read_fd_(wake_read_fd),
          wake_write_fd_(wake_write_fd),
          bound_dev_(bound_dev),
          bound_ino_(bound_ino),
          callbacks_(std::move(callbacks)),
          parent_watcher_(std::move(parent_watcher)) {
        worker_ = std::thread([this]() {
          platf::set_thread_name("local_ctrl");
          run();
        });
      }

      ~unix_control_server_t() override {
        parent_watcher_.reset();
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
          struct stat st {};
          if (::lstat(socket_path_.c_str(), &st) == 0 &&
              S_ISSOCK(st.st_mode) &&
              st.st_dev == bound_dev_ &&
              st.st_ino == bound_ino_) {
            ::unlink(socket_path_.c_str());
          }
        }
      }

      void attach_parent_watcher(std::unique_ptr<parent_watcher_t> watcher) {
        parent_watcher_ = std::move(watcher);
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
        const bool nosigpipe_ok = (::setsockopt(client_fd, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof(one)) == 0);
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
        const auto read_status = read_request_line(client_fd, raw_line);
        if (read_status == read_line_status_e::peer_closed_empty) {
          ::close(client_fd);
          return;
        }

        nlohmann::json reply;
        if (read_status != read_line_status_e::ok) {
          reply = make_error("invalid_request", "Failed to read request");
        } else {
          try {
            const auto req = nlohmann::json::parse(raw_line);
            reply = handle_request(req, callbacks_);
          } catch (const std::exception &e) {
            reply = make_error("invalid_json", std::string("Invalid JSON: ") + e.what());
          }
        }

        if (nosigpipe_ok) {
          std::string serialized = reply.dump();
          serialized.push_back('\n');
          (void) write_all(client_fd, serialized);
        }
        ::close(client_fd);
      }

      std::string socket_path_;
      int listen_fd_ {-1};
      int wake_read_fd_ {-1};
      int wake_write_fd_ {-1};
      dev_t bound_dev_ {0};
      ino_t bound_ino_ {0};
      callbacks_t callbacks_;
      std::unique_ptr<parent_watcher_t> parent_watcher_;
      std::atomic<bool> stop_requested_ {false};
      std::thread worker_;
    };

  }  // namespace

  instance_info_t resolve_instance_info() {
    instance_info_t info;
    info.pid = static_cast<int>(::getpid());

    if (const char *gen_env = std::getenv("MIZAR_CORE_GENERATION"); gen_env != nullptr && gen_env[0] != '\0') {
      std::uint64_t parsed = 0;
      if (parse_uint64_strict(gen_env, parsed)) {
        info.generation = parsed;
      }
    }

    if (const char *id_env = std::getenv("MIZAR_INSTANCE_ID"); id_env != nullptr && id_env[0] != '\0') {
      info.instance_id = id_env;
    } else {
      info.instance_id = "core-" + std::to_string(info.pid) + "-" + generate_random_hex_suffix();
    }

    return info;
  }

  nlohmann::json handle_request(const nlohmann::json &request, const callbacks_t &callbacks) {
    if (!request.is_object()) {
      return make_error("invalid_request", "Request must be a JSON object");
    }
    const auto cmd_it = request.find("cmd");
    if (cmd_it == request.end() || !cmd_it->is_string()) {
      return make_error("invalid_request", "Missing string field 'cmd'");
    }
    const std::string cmd = cmd_it->get<std::string>();

    if (cmd == "status") {
      if (!callbacks.status) {
        return make_error("unavailable", "Status callback unavailable");
      }
      return make_ok(callbacks.status());
    }

    if (cmd == "pin") {
      if (!callbacks.pin) {
        return make_error("unavailable", "PIN callback unavailable");
      }
      const std::string pin = request.value("pin", std::string {});
      const std::string name = request.value("name", std::string {});
      if (!is_valid_four_digit_pin(pin)) {
        return make_error("invalid_argument", "PIN must be a 4-digit code (0000-9999)");
      }
      const bool paired = callbacks.pin(pin, name);
      if (!paired) {
        return make_error("conflict", "PIN pairing failed or no client waiting for PIN");
      }
      return make_ok({{"paired", true}});
    }

    if (cmd == "setup_credentials") {
      if (!callbacks.setup_credentials) {
        return make_error("unavailable", "Credential setup unavailable");
      }
      const std::string username = request.value("username", std::string {});
      const std::string password = request.value("password", std::string {});
      if (username.empty() || username.find_first_not_of(" \t\r\n") == std::string::npos) {
        return make_error("invalid_argument", "Username must not be empty");
      }
      if (password.empty()) {
        return make_error("invalid_argument", "Password must not be empty");
      }
      if (!http::password_long_enough(password)) {
        return make_error("invalid_argument", std::format("Password must be at least {} characters", http::min_password_length));
      }
      return callbacks.setup_credentials(username, password);
    }

    if (cmd == "disconnect_all") {
      if (!callbacks.disconnect_all) {
        return make_error("unavailable", "Disconnect callback unavailable");
      }
      const int disconnected = callbacks.disconnect_all();
      return make_ok({{"disconnected", disconnected}});
    }

    if (cmd == "unpair") {
      if (!callbacks.unpair) {
        return make_error("unavailable", "Unpair callback unavailable");
      }
      const std::string uuid = request.value("uuid", std::string {});
      if (uuid.empty()) {
        return make_error("invalid_argument", "Missing client uuid");
      }
      const bool removed = callbacks.unpair(uuid);
      if (!removed) {
        return make_error("not_found", "Client not found");
      }
      return make_ok({{"unpaired", true}});
    }

    if (cmd == "restart") {
      if (!callbacks.request_restart) {
        return make_error("unavailable", "Restart callback unavailable");
      }
      callbacks.request_restart();
      return make_ok({
        {"restarting", true},
        {"instanceId", callbacks.instance.instance_id},
        {"pid", callbacks.instance.pid},
        {"generation", callbacks.instance.generation},
      });
    }

    if (cmd == "shutdown") {
      if (!callbacks.request_shutdown) {
        return make_error("unavailable", "Shutdown callback unavailable");
      }
      callbacks.request_shutdown();
      return make_ok({
        {"shuttingDown", true},
        {"instanceId", callbacks.instance.instance_id},
        {"pid", callbacks.instance.pid},
        {"generation", callbacks.instance.generation},
      });
    }

    return make_error("unknown_command", "Unknown command: " + cmd);
  }

  std::unique_ptr<parent_watcher_t> start_parent_exit_watcher(
    pid_t parent_pid,
    std::function<void()> on_parent_exit
  ) {
    if (parent_pid <= 1 || !on_parent_exit) {
      return nullptr;
    }

    const int kq_fd = ::kqueue();
    if (kq_fd < 0) {
      BOOST_LOG(warning) << "Failed to create kqueue for host shell monitor: "sv << std::strerror(errno);
      return nullptr;
    }
    (void) ::fcntl(kq_fd, F_SETFD, FD_CLOEXEC);

    int wake_fds[2] = {-1, -1};
    if (::pipe(wake_fds) != 0) {
      BOOST_LOG(warning) << "Failed to create wakeup pipe for host shell monitor: "sv << std::strerror(errno);
      ::close(kq_fd);
      return nullptr;
    }
    (void) ::fcntl(wake_fds[0], F_SETFD, FD_CLOEXEC);
    (void) ::fcntl(wake_fds[1], F_SETFD, FD_CLOEXEC);

    struct kevent wake_ev {};
    EV_SET(&wake_ev, static_cast<uintptr_t>(wake_fds[0]), EVFILT_READ, EV_ADD | EV_ENABLE, 0, 0, nullptr);
    if (::kevent(kq_fd, &wake_ev, 1, nullptr, 0, nullptr) != 0) {
      BOOST_LOG(warning) << "Failed to register wakeup pipe in kqueue: "sv << std::strerror(errno);
      ::close(kq_fd);
      ::close(wake_fds[0]);
      ::close(wake_fds[1]);
      return nullptr;
    }

    struct kevent proc_ev {};
    EV_SET(&proc_ev, static_cast<uintptr_t>(parent_pid), EVFILT_PROC, EV_ADD | EV_ENABLE | EV_ONESHOT, NOTE_EXIT, 0, nullptr);
    if (::kevent(kq_fd, &proc_ev, 1, nullptr, 0, nullptr) != 0) {
      const int err = errno;
      ::close(kq_fd);
      ::close(wake_fds[0]);
      ::close(wake_fds[1]);
      if (err == ESRCH) {
        BOOST_LOG(info) << "Host shell (PID "sv << parent_pid << ") already exited; invoking shutdown callback"sv;
        on_parent_exit();
      } else {
        BOOST_LOG(warning) << "Failed to monitor host shell PID "sv << parent_pid << ": "sv << std::strerror(err);
      }
      return nullptr;
    }

    return std::make_unique<kqueue_parent_watcher_t>(
      kq_fd,
      wake_fds[0],
      wake_fds[1],
      parent_pid,
      std::move(on_parent_exit)
    );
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

    switch (inspect_socket_path(socket_path)) {
      case socket_path_state_e::live_socket:
        BOOST_LOG(error) << "Local control socket is already in use by another live process: "sv << socket_path;
        return nullptr;
      case socket_path_state_e::non_socket:
        BOOST_LOG(error) << "Local control socket path exists and is not a Unix domain socket: "sv << socket_path;
        return nullptr;
      case socket_path_state_e::stale_socket:
        BOOST_LOG(warning) << "Removing stale unreferenced local control socket: "sv << socket_path;
        if (::unlink(socket_path.c_str()) != 0 && errno != ENOENT) {
          BOOST_LOG(error) << "Failed to remove stale local control socket '"sv << socket_path << "': "sv << std::strerror(errno);
          return nullptr;
        }
        break;
      case socket_path_state_e::absent:
        break;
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
    {
      const int one = 1;
      (void) ::setsockopt(listen_fd, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof(one));
    }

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

    struct stat bound_st {};
    if (::lstat(socket_path.c_str(), &bound_st) != 0) {
      BOOST_LOG(error) << "Failed to stat bound local control socket '"sv << socket_path << "': "sv << std::strerror(errno);
      ::unlink(socket_path.c_str());
      ::close(listen_fd);
      ::close(wake_fds[0]);
      ::close(wake_fds[1]);
      return nullptr;
    }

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
      bound_st.st_dev,
      bound_st.st_ino,
      std::move(callbacks)
    );
  }

  std::unique_ptr<server_t> start_default(
    const std::string &socket_path,
    const std::string &project_version,
    std::shared_ptr<safe::event_t<bool>> shutdown_event
  ) {
    auto stopping_flag = std::make_shared<std::atomic<bool>>(false);
    const instance_info_t instance = resolve_instance_info();

    callbacks_t cbs;
    cbs.instance = instance;
    cbs.status = [project_version, instance, stopping_flag, shutdown_event]() -> nlohmann::json {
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
      nlohmann::json events = nlohmann::json::array();
      for (const auto &event : stream::session::recent_events()) {
        events.push_back({{"sequence", event.sequence}, {"sessionId", event.session_id}, {"kind", event.kind}});
      }
      for (const auto &s : running_sessions) {
        sessions_json.push_back({
          {"id", s.id},
          {"clientName", s.transport == "webrtc" ? confighttp::browser_display_name(s.device_id, s.client_name) : s.client_name},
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
      const bool http_ready = confighttp::is_http_ready();
      const std::string token_path = confighttp::local_auth_token::current_path();
      const bool token_ready = confighttp::local_auth_token::is_initialized() && !token_path.empty();
      const bool stopping = stopping_flag->load(std::memory_order_acquire) ||
                            (shutdown_event && shutdown_event->peek());

      std::string readiness = "ready";
      if (stopping) {
        readiness = "stopping";
      } else if (!http_ready) {
        readiness = "starting";
      } else if (!token_ready) {
        readiness = "degraded";
      }

      return nlohmann::json {
        {"instanceId", instance.instance_id},
        {"pid", instance.pid},
        {"generation", instance.generation},
        {"version", project_version},
        {"hostName", host_name},
        {"webPort", static_cast<int>(net::map_port(confighttp::PORT_HTTPS))},
        {"readiness", readiness},
        {"httpReady", http_ready},
        {"localAuthTokenReady", token_ready},
        {"localAuthTokenPath", token_path},
        {"credentialsConfigured", !creds.username.empty()},
        {"remoteAccessEnabled", confighttp::remote_access(!creds.username.empty()).enabled},
        {"screenCaptureAllowed", platf::is_screen_capture_allowed()},
        {"activeSessions", stream::total_active_session_count()},
        {"runningAppId", running_app_id},
        {"sessions", std::move(sessions_json)},
        {"streamEvents", std::move(events)},
        {"pairingPending", nvhttp::pairing_pending()},
        {"pairedClients", std::move(paired_clients)},
      };
    };

    cbs.pin = [](const std::string &pin, const std::string &name) -> bool {
      return nvhttp::pin(pin, name);
    };

    cbs.setup_credentials = [](const std::string &username, const std::string &password) -> nlohmann::json {
      std::lock_guard<std::mutex> lg(http::user_creds_mutation_mutex());
      if (!http::get_user_creds().username.empty()) {
        return make_error("conflict", "Credentials are already configured");
      }
      if (http::save_user_creds(config::sunshine.credentials_file, username, password) != 0 ||
          http::reload_user_creds(config::sunshine.credentials_file) != 0) {
        return make_error("internal_error", "Failed to save credentials");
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

    cbs.request_restart = [shutdown_event, stopping_flag]() {
      stopping_flag->store(true, std::memory_order_release);
      int zero = 0;
      lifetime::desired_exit_code.compare_exchange_strong(zero, kExitCodeRestartRequested);
      BOOST_LOG(info) << "Local control requested engine restart (exit code "sv << kExitCodeRestartRequested << ')';
      if (shutdown_event) {
        shutdown_event->raise(true);
      }
    };

    cbs.request_shutdown = [shutdown_event, stopping_flag]() {
      stopping_flag->store(true, std::memory_order_release);
      BOOST_LOG(info) << "Local control requested clean engine shutdown (exit code "sv << kExitCodeCleanShutdown << ')';
      if (shutdown_event) {
        shutdown_event->raise(true);
      }
    };

    auto server = start(socket_path, std::move(cbs));
    if (!server) {
      int zero = 0;
      lifetime::desired_exit_code.compare_exchange_strong(zero, kExitCodeInstanceConflict);
      if (shutdown_event) {
        shutdown_event->raise(true);
      }
      return nullptr;
    }

    const char *host_managed_env = std::getenv("MIZAR_HOST_MANAGED");
    const bool host_managed = host_managed_env != nullptr && std::string_view(host_managed_env) == "1";
    if (host_managed) {
      pid_t host_pid = -1;
      if (const char *host_pid_env = std::getenv("MIZAR_HOST_PID"); host_pid_env != nullptr && host_pid_env[0] != '\0') {
        (void) parse_pid_strict(host_pid_env, host_pid);
      }
      if (host_pid <= 1) {
        const pid_t ppid = ::getppid();
        if (ppid > 1) {
          host_pid = ppid;
        }
      }
      if (host_pid > 1) {
        auto watcher = start_parent_exit_watcher(host_pid, [shutdown_event, stopping_flag, host_pid]() {
          stopping_flag->store(true, std::memory_order_release);
          BOOST_LOG(warning) << "Host shell (PID "sv << host_pid << ") exited unexpectedly; initiating clean core shutdown"sv;
          if (shutdown_event) {
            shutdown_event->raise(true);
          }
        });
        if (watcher) {
          static_cast<unix_control_server_t *>(server.get())->attach_parent_watcher(std::move(watcher));
        }
      }
    }

    return server;
  }

}  // namespace local_control
