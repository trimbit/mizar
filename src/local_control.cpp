/**
 * @file src/local_control.cpp
 * @brief Protected local Unix domain socket control plane for the Mizar native macOS host shell.
 */
#include "local_control.h"

#include <algorithm>
#include <atomic>
#include <cerrno>
#include <charconv>
#include <chrono>
#include <cstdlib>
#include <cstring>
#include <deque>
#include <filesystem>
#include <format>
#include <iomanip>
#include <limits>
#include <mutex>
#include <optional>
#include <random>
#include <signal.h>
#include <sstream>
#include <string_view>
#include <thread>
#include <utility>
#include <vector>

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
#include "platform/macos/virtual_display.h"
#include "process.h"
#include "rtsp.h"
#include "stream.h"
#include "webrtc_transport.h"

using namespace std::literals;

namespace local_control {

  namespace {

    constexpr std::size_t kMaxRequestBytes = 8192;
    constexpr std::size_t kMaxClients = 32;
    constexpr std::size_t kMaxClientOutboundBytes = 256 * 1024;
    constexpr std::size_t kMaxClientOutboundFrames = 128;
    constexpr std::size_t kMaxPendingPermissionEvents = 16;
    constexpr int kProtocolVersion = 1;
    constexpr auto kOneShotClientTimeout = std::chrono::milliseconds(2000);
    constexpr std::uint32_t kDefaultTelemetryMinIntervalMs = 200;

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

    nlohmann::json make_event(std::string_view event_name, std::uint64_t state_seq, nlohmann::json data) {
      return nlohmann::json {
        {"event", std::string(event_name)},
        {"state_seq", state_seq},
        {"data", std::move(data)},
      };
    }

    std::string serialize_ndjson(const nlohmann::json &obj) {
      // Status text can originate from peers or files. A stray byte must not end the control thread.
      std::string serialized = obj.dump(-1, ' ', false, nlohmann::json::error_handler_t::replace);
      serialized.push_back('\n');
      return serialized;
    }

    void attach_request_id(nlohmann::json &reply, const nlohmann::json &request) {
      if (!request.is_object()) {
        return;
      }
      const auto it = request.find("id");
      if (it == request.end()) {
        return;
      }
      if (it->is_string() || it->is_number_integer() || it->is_number_unsigned()) {
        reply["id"] = *it;
      }
    }

    bool set_fd_nonblocking(int fd) {
      const int flags = ::fcntl(fd, F_GETFL, 0);
      if (flags < 0) {
        return false;
      }
      return ::fcntl(fd, F_SETFL, flags | O_NONBLOCK) == 0;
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
      (void) set_fd_nonblocking(probe_fd);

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

    /**
     * @brief Strip high-frequency session telemetry fields (bitrateKbps, fps) so discrete state
     * comparisons only detect control-plane state transitions.
     */
    nlohmann::json extract_discrete_state(const nlohmann::json &status) {
      if (!status.is_object()) {
        return status;
      }
      nlohmann::json discrete = status;
      auto sessions_it = discrete.find("sessions");
      if (sessions_it != discrete.end() && sessions_it->is_array()) {
        for (auto &session : *sessions_it) {
          if (session.is_object()) {
            session.erase("bitrateKbps");
            session.erase("fps");
          }
        }
      }
      return discrete;
    }

    nlohmann::json extract_telemetry_payload(const nlohmann::json &status) {
      nlohmann::json sessions = nlohmann::json::array();
      int active_sessions = 0;
      if (status.is_object()) {
        if (const auto it = status.find("sessions"); it != status.end() && it->is_array()) {
          sessions = *it;
        }
        if (const auto it = status.find("activeSessions"); it != status.end() && it->is_number_integer()) {
          active_sessions = it->get<int>();
        } else {
          active_sessions = static_cast<int>(sessions.size());
        }
      }
      return nlohmann::json {
        {"activeSessions", active_sessions},
        {"sessions", std::move(sessions)},
      };
    }

    bool has_active_sessions_in_status(const nlohmann::json &status) {
      if (!status.is_object()) {
        return false;
      }
      if (const auto it = status.find("sessions"); it != status.end() && it->is_array() && !it->empty()) {
        return true;
      }
      if (const auto it = status.find("activeSessions"); it != status.end() && it->is_number_integer()) {
        return it->get<int>() > 0;
      }
      return false;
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

    class unix_control_server_t;

    std::mutex g_active_server_mutex;
    unix_control_server_t *g_active_server = nullptr;
    std::atomic<int> g_global_telemetry_subscribers {0};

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
        options_t options,
        bool register_as_global = false
      ):
          socket_path_(std::move(path)),
          listen_fd_(listen_fd),
          wake_read_fd_(wake_read_fd),
          wake_write_fd_(wake_write_fd),
          bound_dev_(bound_dev),
          bound_ino_(bound_ino),
          callbacks_(std::move(callbacks)),
          options_(options),
          is_global_(register_as_global) {
        if (is_global_) {
          std::lock_guard<std::mutex> lg(g_active_server_mutex);
          g_active_server = this;
          g_global_telemetry_subscribers.store(0, std::memory_order_relaxed);
        }
        worker_ = std::thread([this]() {
          platf::set_thread_name("local_ctrl");
          run();
        });
      }

      ~unix_control_server_t() override {
        if (is_global_) {
          std::lock_guard<std::mutex> lg(g_active_server_mutex);
          if (g_active_server == this) {
            g_active_server = nullptr;
            g_global_telemetry_subscribers.store(0, std::memory_order_relaxed);
          }
        }
        parent_watcher_.reset();
        stop_requested_.store(true, std::memory_order_release);
        signal_wakeup();
        if (worker_.joinable()) {
          worker_.join();
        }
        for (auto &client : clients_) {
          if (client.fd >= 0) {
            ::close(client.fd);
          }
        }
        clients_.clear();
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

      [[nodiscard]] std::uint64_t state_seq() const override {
        return state_seq_.load(std::memory_order_acquire);
      }

      void notify_state_changed() override {
        if (stop_requested_.load(std::memory_order_acquire)) {
          return;
        }
        state_dirty_.store(true, std::memory_order_release);
        signal_wakeup();
      }

      void notify_telemetry_changed() override {
        if (stop_requested_.load(std::memory_order_acquire)) {
          return;
        }
        if (telemetry_subscriber_count_.load(std::memory_order_relaxed) <= 0) {
          return;
        }
        telemetry_dirty_.store(true, std::memory_order_release);
        signal_wakeup();
      }

      void notify_permission_revoked(std::string permission, std::string reason) override {
        if (stop_requested_.load(std::memory_order_acquire)) {
          return;
        }
        if (permission.empty()) {
          permission = "screenRecording";
        }
        if (reason.empty()) {
          reason = "Permission revoked";
        }
        {
          std::lock_guard<std::mutex> lg(pending_permission_mutex_);
          if (pending_permission_events_.size() >= kMaxPendingPermissionEvents) {
            pending_permission_events_.pop_front();
          }
          pending_permission_events_.push_back(permission_event_t {std::move(permission), std::move(reason)});
        }
        state_dirty_.store(true, std::memory_order_release);
        signal_wakeup();
      }

    private:
      struct permission_event_t {
        std::string permission;
        std::string reason;
      };

      struct client_conn_t {
        int fd {-1};
        bool subscribed {false};
        bool telemetry {false};
        bool close_after_flush {false};
        bool peer_closed_read {false};
        bool drop_now {false};
        std::string read_buf;
        std::deque<std::string> write_queue;
        std::size_t write_offset {0};
        std::size_t queued_bytes {0};
        std::chrono::steady_clock::time_point accepted_at {};
      };

      void signal_wakeup() const {
        if (wake_write_fd_ >= 0) {
          const char byte = 1;
          (void) ::write(wake_write_fd_, &byte, 1);
        }
      }

      void drain_wakeup_pipe() const {
        char buf[64];
        for (;;) {
          const ssize_t n = ::read(wake_read_fd_, buf, sizeof(buf));
          if (n <= 0) {
            break;
          }
        }
      }

      void adjust_telemetry_subscribers(int delta) {
        const int next = std::max(0, telemetry_subscriber_count_.fetch_add(delta, std::memory_order_acq_rel) + delta);
        if (next == 0) {
          telemetry_subscriber_count_.store(0, std::memory_order_release);
        }
        if (is_global_) {
          g_global_telemetry_subscribers.store(next, std::memory_order_relaxed);
        }
      }

      void close_and_erase_client(std::size_t idx) {
        auto &client = clients_[idx];
        if (client.subscribed && client.telemetry) {
          adjust_telemetry_subscribers(-1);
        }
        if (client.fd >= 0) {
          ::close(client.fd);
          client.fd = -1;
        }
        clients_.erase(clients_.begin() + static_cast<std::ptrdiff_t>(idx));
      }

      bool enqueue_frame(client_conn_t &client, std::string serialized) {
        if (client.drop_now) {
          return false;
        }
        if (client.write_queue.size() >= kMaxClientOutboundFrames ||
            client.queued_bytes + serialized.size() > kMaxClientOutboundBytes) {
          BOOST_LOG(warning) << "Dropping slow local control subscriber (outbound buffer exceeded)"sv;
          client.drop_now = true;
          return false;
        }
        client.queued_bytes += serialized.size();
        client.write_queue.push_back(std::move(serialized));
        return true;
      }

      void flush_client_writes(client_conn_t &client) {
        while (!client.write_queue.empty() && !client.drop_now) {
          const std::string &front = client.write_queue.front();
          const char *ptr = front.data() + client.write_offset;
          const std::size_t remaining = front.size() - client.write_offset;
          const ssize_t n = ::send(client.fd, ptr, remaining, 0);
          if (n < 0) {
            if (errno == EINTR) {
              continue;
            }
            if (errno == EAGAIN || errno == EWOULDBLOCK) {
              return;
            }
            client.drop_now = true;
            return;
          }
          if (n == 0) {
            client.drop_now = true;
            return;
          }
          const auto written = static_cast<std::size_t>(n);
          client.write_offset += written;
          client.queued_bytes = client.queued_bytes >= written ? (client.queued_bytes - written) : 0;
          if (client.write_offset >= front.size()) {
            client.write_queue.pop_front();
            client.write_offset = 0;
          }
        }
      }

      void broadcast_event_to_subscribers(
        const nlohmann::json &event_obj,
        bool telemetry_only,
        const client_conn_t *skip_client = nullptr
      ) {
        std::string serialized;
        for (auto &client : clients_) {
          if (!client.subscribed || client.close_after_flush || client.drop_now || &client == skip_client) {
            continue;
          }
          if (telemetry_only && !client.telemetry) {
            continue;
          }
          if (serialized.empty()) {
            serialized = serialize_ndjson(event_obj);
          }
          (void) enqueue_frame(client, serialized);
        }
      }

      /**
       * @brief Evaluate callbacks_.status() safely. Updates baseline on first run.
       * If discrete state changed compared to baseline, bumps state_seq_ and optionally
       * broadcasts "state" to existing subscribers (excluding `skip_broadcast_client`).
       * Returns the fresh status snapshot (or std::nullopt if callbacks_.status is unavailable or failed).
       */
      std::optional<nlohmann::json> refresh_status_and_maybe_broadcast_discrete(
        bool broadcast_if_changed,
        const client_conn_t *skip_broadcast_client = nullptr
      ) {
        if (!callbacks_.status) {
          return std::nullopt;
        }
        nlohmann::json fresh;
        try {
          fresh = callbacks_.status();
        } catch (const std::exception &e) {
          BOOST_LOG(error) << "Local control status failed: "sv << e.what();
          return std::nullopt;
        }
        nlohmann::json fresh_discrete = extract_discrete_state(fresh);
        nlohmann::json fresh_telemetry = extract_telemetry_payload(fresh);

        if (!has_baseline_) {
          has_baseline_ = true;
          last_status_ = fresh;
          last_discrete_state_ = std::move(fresh_discrete);
          last_telemetry_payload_ = std::move(fresh_telemetry);
          return fresh;
        }

        if (fresh_discrete != last_discrete_state_) {
          last_discrete_state_ = std::move(fresh_discrete);
          last_status_ = fresh;
          last_telemetry_payload_ = std::move(fresh_telemetry);
          const auto seq = state_seq_.fetch_add(1, std::memory_order_acq_rel) + 1;
          if (broadcast_if_changed) {
            broadcast_event_to_subscribers(make_event("state", seq, fresh), false, skip_broadcast_client);
          }
        } else {
          last_status_ = fresh;
        }
        return fresh;
      }

      void process_notifications() {
        // 1. Drain explicit permissionRevoked events first.
        std::deque<permission_event_t> perm_events;
        {
          std::lock_guard<std::mutex> lg(pending_permission_mutex_);
          perm_events.swap(pending_permission_events_);
        }
        for (auto &ev : perm_events) {
          const auto seq = state_seq_.fetch_add(1, std::memory_order_acq_rel) + 1;
          broadcast_event_to_subscribers(
            make_event(
              "permissionRevoked",
              seq,
              nlohmann::json {
                {"permission", std::move(ev.permission)},
                {"reason", std::move(ev.reason)},
              }
            ),
            false
          );
          state_dirty_.store(true, std::memory_order_release);
        }

        // 2. Evaluate discrete state changes if dirtied.
        if (state_dirty_.exchange(false, std::memory_order_acq_rel)) {
          (void) refresh_status_and_maybe_broadcast_discrete(true);
        }

        // 3. Evaluate telemetry changes ONLY when >= 1 subscriber requested telemetry.
        const bool has_telemetry_subs = telemetry_subscriber_count_.load(std::memory_order_acquire) > 0;
        if (!has_telemetry_subs) {
          telemetry_dirty_.store(false, std::memory_order_release);
          telemetry_flush_pending_ = false;
          return;
        }

        const bool dirty_now = telemetry_dirty_.exchange(false, std::memory_order_acq_rel);
        if (!dirty_now && !telemetry_flush_pending_) {
          return;
        }

        const auto now = std::chrono::steady_clock::now();
        const auto min_interval = std::chrono::milliseconds(options_.telemetry_min_interval_ms);
        if (options_.telemetry_min_interval_ms > 0 &&
            has_emitted_telemetry_ &&
            (now - last_telemetry_emit_) < min_interval) {
          telemetry_flush_pending_ = true;
          return;
        }

        telemetry_flush_pending_ = false;
        if (!callbacks_.status) {
          return;
        }

        const auto seq_before = state_seq_.load(std::memory_order_acquire);
        const auto fresh_opt = refresh_status_and_maybe_broadcast_discrete(true);
        if (!fresh_opt) {
          return;
        }
        const auto seq_after = state_seq_.load(std::memory_order_acquire);
        if (seq_after != seq_before) {
          // Discrete state changed and a full "state" event (containing fresh sessions) was just broadcast.
          last_telemetry_emit_ = now;
          has_emitted_telemetry_ = true;
          return;
        }

        nlohmann::json telemetry_payload = extract_telemetry_payload(*fresh_opt);
        if (telemetry_payload != last_telemetry_payload_) {
          last_telemetry_payload_ = telemetry_payload;
          last_telemetry_emit_ = now;
          has_emitted_telemetry_ = true;
          broadcast_event_to_subscribers(
            make_event("telemetry", seq_after, std::move(telemetry_payload)),
            true
          );
        }
      }

      void handle_accept() {
        for (;;) {
          const int client_fd = ::accept(listen_fd_, nullptr, nullptr);
          if (client_fd < 0) {
            if (errno == EINTR) {
              continue;
            }
            return;
          }

          (void) ::fcntl(client_fd, F_SETFD, FD_CLOEXEC);
          const int one = 1;
          if (::setsockopt(client_fd, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof(one)) != 0 ||
              !set_fd_nonblocking(client_fd)) {
            ::close(client_fd);
            continue;
          }

          if (!peer_is_same_user(client_fd)) {
            BOOST_LOG(warning) << "Rejected local control connection from unauthorized UID"sv;
            ::close(client_fd);
            continue;
          }

          if (clients_.size() >= kMaxClients) {
            BOOST_LOG(warning) << "Rejected local control connection: too many concurrent clients"sv;
            ::close(client_fd);
            continue;
          }

          client_conn_t conn;
          conn.fd = client_fd;
          conn.accepted_at = std::chrono::steady_clock::now();
          clients_.push_back(std::move(conn));
        }
      }

      void handle_client_line(client_conn_t &client, std::string_view line) {
        nlohmann::json req;
        try {
          req = nlohmann::json::parse(line);
        } catch (const std::exception &e) {
          (void) enqueue_frame(client, serialize_ndjson(make_error("invalid_json", std::string("Invalid JSON: ") + e.what())));
          if (!client.subscribed) {
            client.close_after_flush = true;
          }
          return;
        }

        auto send_reply = [&](nlohmann::json reply) {
          attach_request_id(reply, req);
          (void) enqueue_frame(client, serialize_ndjson(reply));
        };

        if (!req.is_object()) {
          send_reply(make_error("invalid_request", "Request must be a JSON object"));
          if (!client.subscribed) {
            client.close_after_flush = true;
          }
          return;
        }

        const auto cmd_it = req.find("cmd");
        if (cmd_it == req.end() || !cmd_it->is_string()) {
          send_reply(make_error("invalid_request", "Missing string field 'cmd'"));
          if (!client.subscribed) {
            client.close_after_flush = true;
          }
          return;
        }

        const std::string cmd = cmd_it->get<std::string>();

        if (cmd == "subscribe") {
          if (client.subscribed) {
            send_reply(make_error("already_subscribed", "Connection is already subscribed"));
            return;
          }
          bool want_telemetry = false;
          if (const auto tel_it = req.find("telemetry"); tel_it != req.end()) {
            if (!tel_it->is_boolean()) {
              send_reply(make_error("invalid_argument", "Field 'telemetry' must be a boolean"));
              client.close_after_flush = true;
              return;
            }
            want_telemetry = tel_it->get<bool>();
          }

          const auto fresh_opt = refresh_status_and_maybe_broadcast_discrete(true, &client);
          if (!fresh_opt) {
            send_reply(make_error("unavailable", "Status callback unavailable"));
            client.close_after_flush = true;
            return;
          }

          client.subscribed = true;
          client.telemetry = want_telemetry;
          if (want_telemetry) {
            adjust_telemetry_subscribers(1);
          }

          const auto seq = state_seq_.load(std::memory_order_acquire);
          send_reply(make_ok({
            {"subscribed", true},
            {"telemetry", want_telemetry},
            {"protocolVersion", kProtocolVersion},
            {"state_seq", seq},
          }));
          (void) enqueue_frame(client, serialize_ndjson(make_event("state", seq, *fresh_opt)));
          return;
        }

        if (cmd == "set_telemetry") {
          if (!client.subscribed) {
            send_reply(make_error("not_subscribed", "Connection is not subscribed"));
            client.close_after_flush = true;
            return;
          }
          const auto tel_it = req.find("telemetry");
          if (tel_it == req.end() || !tel_it->is_boolean()) {
            send_reply(make_error("invalid_argument", "Field 'telemetry' must be a boolean"));
            return;
          }
          const bool next_telemetry = tel_it->get<bool>();
          const bool was_telemetry = client.telemetry;
          client.telemetry = next_telemetry;
          if (next_telemetry && !was_telemetry) {
            adjust_telemetry_subscribers(1);
          } else if (!next_telemetry && was_telemetry) {
            adjust_telemetry_subscribers(-1);
          }

          send_reply(make_ok({{"telemetry", next_telemetry}}));

          if (next_telemetry && !was_telemetry && callbacks_.status) {
            const auto seq_before = state_seq_.load(std::memory_order_acquire);
            const auto fresh_opt = refresh_status_and_maybe_broadcast_discrete(true);
            const auto seq_after = state_seq_.load(std::memory_order_acquire);
            if (fresh_opt && seq_after == seq_before && has_active_sessions_in_status(*fresh_opt)) {
              nlohmann::json telemetry_payload = extract_telemetry_payload(*fresh_opt);
              last_telemetry_payload_ = telemetry_payload;
              (void) enqueue_frame(
                client,
                serialize_ndjson(make_event("telemetry", seq_after, std::move(telemetry_payload)))
              );
            }
          }
          return;
        }

        if (cmd == "unsubscribe") {
          if (!client.subscribed) {
            send_reply(make_error("not_subscribed", "Connection is not subscribed"));
            client.close_after_flush = true;
            return;
          }
          if (client.telemetry) {
            client.telemetry = false;
            adjust_telemetry_subscribers(-1);
          }
          client.subscribed = false;
          send_reply(make_ok({{"subscribed", false}}));
          client.close_after_flush = true;
          return;
        }

        if (cmd == "ping") {
          send_reply(make_ok({
            {"pong", true},
            {"state_seq", state_seq_.load(std::memory_order_acquire)},
          }));
          if (!client.subscribed) {
            client.close_after_flush = true;
          }
          return;
        }

        nlohmann::json reply = handle_request(req, callbacks_);
        const bool succeeded = reply.is_object() && reply.value("ok", false);
        send_reply(std::move(reply));
        if (!client.subscribed) {
          client.close_after_flush = true;
        }

        if (succeeded &&
            (cmd == "pin" || cmd == "setup_credentials" || cmd == "disconnect_all" ||
             cmd == "unpair" || cmd == "restart" || cmd == "shutdown")) {
          state_dirty_.store(true, std::memory_order_release);
        }
      }

      void handle_client_read(client_conn_t &client) {
        char buf[1024];
        while (!client.close_after_flush && !client.drop_now) {
          const ssize_t n = ::recv(client.fd, buf, sizeof(buf), 0);
          if (n < 0) {
            if (errno == EINTR) {
              continue;
            }
            if (errno == EAGAIN || errno == EWOULDBLOCK) {
              break;
            }
            client.drop_now = true;
            return;
          }
          if (n == 0) {
            client.peer_closed_read = true;
            break;
          }
          client.read_buf.append(buf, static_cast<std::size_t>(n));
          handle_buffered_lines(client);
        }

        if (client.peer_closed_read && !client.close_after_flush && !client.drop_now) {
          if (!client.read_buf.empty()) {
            client.read_buf.push_back('\n');
            handle_buffered_lines(client);
          }
          client.close_after_flush = true;
        }
      }

      /// Handle each complete line as it arrives, so the buffer never holds more than one unfinished request.
      void handle_buffered_lines(client_conn_t &client) {
        while (!client.close_after_flush && !client.drop_now) {
          const auto nl = client.read_buf.find('\n');
          if (std::min(nl, client.read_buf.size()) > kMaxRequestBytes) {
            (void) enqueue_frame(
              client,
              serialize_ndjson(make_error("invalid_request", "Request exceeds maximum line length"))
            );
            client.close_after_flush = true;
            return;
          }
          if (nl == std::string::npos) {
            return;
          }
          std::string line = client.read_buf.substr(0, nl);
          client.read_buf.erase(0, nl + 1);
          if (!line.empty() && line.back() == '\r') {
            line.pop_back();
          }
          handle_client_line(client, line);
        }
      }

      int compute_poll_timeout_ms() const {
        int timeout_ms = -1;
        const auto now = std::chrono::steady_clock::now();

        if (telemetry_flush_pending_ &&
            options_.telemetry_min_interval_ms > 0 &&
            telemetry_subscriber_count_.load(std::memory_order_acquire) > 0) {
          const auto deadline = last_telemetry_emit_ + std::chrono::milliseconds(options_.telemetry_min_interval_ms);
          const auto remaining = std::chrono::duration_cast<std::chrono::milliseconds>(deadline - now).count();
          const int clamped = remaining <= 0 ? 0 : static_cast<int>(std::min<std::int64_t>(remaining, 60000));
          timeout_ms = (timeout_ms < 0) ? clamped : std::min(timeout_ms, clamped);
        }

        for (const auto &client : clients_) {
          if (!client.subscribed) {
            const auto deadline = client.accepted_at + kOneShotClientTimeout;
            const auto remaining = std::chrono::duration_cast<std::chrono::milliseconds>(deadline - now).count();
            const int clamped = remaining <= 0 ? 0 : static_cast<int>(std::min<std::int64_t>(remaining, 60000));
            timeout_ms = (timeout_ms < 0) ? clamped : std::min(timeout_ms, clamped);
          }
        }
        return timeout_ms;
      }

      void sweep_clients() {
        const auto now = std::chrono::steady_clock::now();
        for (std::size_t i = clients_.size(); i > 0; --i) {
          const std::size_t idx = i - 1;
          auto &client = clients_[idx];
          if (!client.write_queue.empty() && !client.drop_now) {
            flush_client_writes(client);
          }
          const bool expired_one_shot = !client.subscribed && ((now - client.accepted_at) >= kOneShotClientTimeout);
          if (client.drop_now || expired_one_shot || (client.close_after_flush && client.write_queue.empty())) {
            close_and_erase_client(idx);
          }
        }
      }

      void run() {
        // Capture initial baseline at state_seq = 1 without bumping sequence.
        (void) refresh_status_and_maybe_broadcast_discrete(false);

        std::vector<struct pollfd> fds;
        while (!stop_requested_.load(std::memory_order_acquire)) {
          process_notifications();
          sweep_clients();

          fds.clear();
          fds.reserve(2 + clients_.size());
          fds.push_back(pollfd {.fd = listen_fd_, .events = POLLIN, .revents = 0});
          fds.push_back(pollfd {.fd = wake_read_fd_, .events = POLLIN, .revents = 0});
          for (const auto &client : clients_) {
            short events = 0;
            if (!client.close_after_flush && !client.peer_closed_read) {
              events |= POLLIN;
            }
            if (!client.write_queue.empty()) {
              events |= POLLOUT;
            }
            fds.push_back(pollfd {.fd = client.fd, .events = events, .revents = 0});
          }

          const int timeout_ms = compute_poll_timeout_ms();
          const int rc = ::poll(fds.data(), static_cast<nfds_t>(fds.size()), timeout_ms);
          if (rc < 0) {
            if (errno == EINTR) {
              continue;
            }
            break;
          }

          if (stop_requested_.load(std::memory_order_acquire)) {
            break;
          }

          if ((fds[1].revents & POLLIN) != 0) {
            drain_wakeup_pipe();
          }

          if ((fds[0].revents & POLLIN) != 0) {
            handle_accept();
          }

          const std::size_t polled_clients = fds.size() - 2;
          for (std::size_t i = 0; i < polled_clients && i < clients_.size(); ++i) {
            const short revents = fds[2 + i].revents;
            if (revents == 0) {
              continue;
            }
            auto &client = clients_[i];
            if ((revents & (POLLERR | POLLNVAL)) != 0) {
              client.drop_now = true;
              continue;
            }
            if ((revents & (POLLIN | POLLHUP)) != 0) {
              handle_client_read(client);
            }
            if ((revents & POLLOUT) != 0 && !client.drop_now) {
              flush_client_writes(client);
            }
          }
        }
      }

      std::string socket_path_;
      int listen_fd_ {-1};
      int wake_read_fd_ {-1};
      int wake_write_fd_ {-1};
      dev_t bound_dev_ {0};
      ino_t bound_ino_ {0};
      callbacks_t callbacks_;
      options_t options_;
      bool is_global_ {false};
      std::unique_ptr<parent_watcher_t> parent_watcher_;
      std::atomic<bool> stop_requested_ {false};
      std::atomic<std::uint64_t> state_seq_ {1};
      std::atomic<bool> state_dirty_ {false};
      std::atomic<bool> telemetry_dirty_ {false};
      std::atomic<int> telemetry_subscriber_count_ {0};
      std::mutex pending_permission_mutex_;
      std::deque<permission_event_t> pending_permission_events_;
      bool has_baseline_ {false};
      nlohmann::json last_status_;
      nlohmann::json last_discrete_state_;
      nlohmann::json last_telemetry_payload_;
      bool has_emitted_telemetry_ {false};
      bool telemetry_flush_pending_ {false};
      std::chrono::steady_clock::time_point last_telemetry_emit_ {};
      std::vector<client_conn_t> clients_;
      std::thread worker_;
    };

    std::unique_ptr<unix_control_server_t> start_internal(
      const std::string &socket_path,
      callbacks_t callbacks,
      options_t options,
      bool register_as_global
    ) {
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
      (void) set_fd_nonblocking(wake_fds[0]);
      (void) set_fd_nonblocking(wake_fds[1]);

      const int listen_fd = ::socket(AF_UNIX, SOCK_STREAM, 0);
      if (listen_fd < 0) {
        BOOST_LOG(error) << "Failed to create AF_UNIX socket: "sv << std::strerror(errno);
        ::close(wake_fds[0]);
        ::close(wake_fds[1]);
        return nullptr;
      }
      (void) ::fcntl(listen_fd, F_SETFD, FD_CLOEXEC);
      (void) set_fd_nonblocking(listen_fd);
      {
        const int one = 1;
        (void) ::setsockopt(listen_fd, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof(one));
      }

      addr.sun_family = AF_UNIX;
      std::memcpy(addr.sun_path, socket_path.c_str(), socket_path.size() + 1);

      // Peers cannot connect before listen(), so the mode is set in between. The process umask is
      // shared with file writes on other threads and stays untouched.
      if (::bind(listen_fd, reinterpret_cast<struct sockaddr *>(&addr), sizeof(addr)) != 0) {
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

      if (::listen(listen_fd, 16) != 0) {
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
        std::move(callbacks),
        options,
        register_as_global
      );
    }

  }  // namespace

  void notify_state_changed() {
    std::lock_guard<std::mutex> lg(g_active_server_mutex);
    if (g_active_server != nullptr) {
      g_active_server->notify_state_changed();
    }
  }

  void notify_telemetry_changed() {
    if (g_global_telemetry_subscribers.load(std::memory_order_relaxed) <= 0) {
      return;
    }
    std::lock_guard<std::mutex> lg(g_active_server_mutex);
    if (g_active_server != nullptr) {
      g_active_server->notify_telemetry_changed();
    }
  }

  void notify_permission_revoked(std::string permission, std::string reason) {
    std::lock_guard<std::mutex> lg(g_active_server_mutex);
    if (g_active_server != nullptr) {
      g_active_server->notify_permission_revoked(std::move(permission), std::move(reason));
    }
  }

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

  static nlohmann::json dispatch_request(const nlohmann::json &request, const callbacks_t &callbacks) {
    if (!request.is_object()) {
      return make_error("invalid_request", "Request must be a JSON object");
    }
    const auto cmd_it = request.find("cmd");
    if (cmd_it == request.end() || !cmd_it->is_string()) {
      return make_error("invalid_request", "Missing string field 'cmd'");
    }
    const std::string cmd = cmd_it->get<std::string>();

    if (cmd == "ping") {
      return make_ok({
        {"pong", true},
        {"state_seq", static_cast<std::uint64_t>(0)},
      });
    }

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

  nlohmann::json handle_request(const nlohmann::json &request, const callbacks_t &callbacks) {
    try {
      return dispatch_request(request, callbacks);
    } catch (const nlohmann::json::type_error &e) {
      return make_error("invalid_argument", e.what());
    } catch (const std::exception &e) {
      BOOST_LOG(error) << "Local control request failed: "sv << e.what();
      return make_error("internal_error", "The request could not be completed");
    }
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

  std::unique_ptr<server_t> start(
    const std::string &socket_path,
    callbacks_t callbacks,
    options_t options
  ) {
    return start_internal(socket_path, std::move(callbacks), options, false);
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
      const std::uint64_t token_gen = confighttp::local_auth_token::generation();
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
        {"localAuthTokenGeneration", token_gen},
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
      const auto display_cfg = config::display_runtime_config();
      const bool anchor_policy_enabled = display_cfg.virtual_display_enabled && display_cfg.output_name.empty();
      ::virtual_display_on_streaming_stopped(anchor_policy_enabled, 0);
      notify_state_changed();
      return prev_count;
    };

    cbs.unpair = [](const std::string &uuid) -> bool {
      return nvhttp::unpair_client(uuid);
    };

    cbs.request_restart = [shutdown_event, stopping_flag]() {
      stopping_flag->store(true, std::memory_order_release);
      notify_state_changed();
      int zero = 0;
      lifetime::desired_exit_code.compare_exchange_strong(zero, kExitCodeRestartRequested);
      BOOST_LOG(info) << "Local control requested engine restart (exit code "sv << kExitCodeRestartRequested << ')';
      if (shutdown_event) {
        shutdown_event->raise(true);
      }
    };

    cbs.request_shutdown = [shutdown_event, stopping_flag]() {
      stopping_flag->store(true, std::memory_order_release);
      notify_state_changed();
      BOOST_LOG(info) << "Local control requested clean engine shutdown (exit code "sv << kExitCodeCleanShutdown << ')';
      if (shutdown_event) {
        shutdown_event->raise(true);
      }
    };

    options_t options;
    options.telemetry_min_interval_ms = kDefaultTelemetryMinIntervalMs;
    auto server = start_internal(socket_path, std::move(cbs), options, true);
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
          notify_state_changed();
          BOOST_LOG(warning) << "Host shell (PID "sv << host_pid << ") exited unexpectedly; initiating clean core shutdown"sv;
          if (shutdown_event) {
            shutdown_event->raise(true);
          }
        });
        if (watcher) {
          server->attach_parent_watcher(std::move(watcher));
        }
      }
    }

    return server;
  }

}  // namespace local_control
