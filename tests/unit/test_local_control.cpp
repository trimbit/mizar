/**
 * @file tests/unit/test_local_control.cpp
 * @brief Unit tests for the protected local Unix domain socket control plane.
 */
#include "../tests_common.h"

#ifdef __APPLE__

  #include <atomic>
  #include <chrono>
  #include <condition_variable>
  #include <cstdlib>
  #include <cstring>
  #include <filesystem>
  #include <fstream>
  #include <mutex>
  #include <optional>
  #include <string>
  #include <thread>

  #include <poll.h>
  #include <sys/socket.h>
  #include <sys/stat.h>
  #include <sys/un.h>
  #include <sys/wait.h>
  #include <unistd.h>

  #include <src/entry_handler.h>
  #include <src/local_auth_token.h>
  #include <src/local_control.h>

namespace {

  std::string roundtrip_unix_socket(const std::string &socket_path, const std::string &line) {
    const int fd = ::socket(AF_UNIX, SOCK_STREAM, 0);
    EXPECT_GE(fd, 0);
    if (fd < 0) {
      return {};
    }

    struct sockaddr_un addr {};
    addr.sun_family = AF_UNIX;
    std::memcpy(addr.sun_path, socket_path.c_str(), socket_path.size() + 1);

    const int conn_rc = ::connect(fd, reinterpret_cast<struct sockaddr *>(&addr), sizeof(addr));
    EXPECT_EQ(conn_rc, 0);
    if (conn_rc != 0) {
      ::close(fd);
      return {};
    }

    const std::string payload = line + "\n";
    const ssize_t sent = ::send(fd, payload.data(), payload.size(), 0);
    EXPECT_EQ(sent, static_cast<ssize_t>(payload.size()));

    std::string response;
    char buf[512];
    for (;;) {
      const ssize_t n = ::recv(fd, buf, sizeof(buf), 0);
      if (n <= 0) {
        break;
      }
      response.append(buf, static_cast<std::size_t>(n));
      if (response.find('\n') != std::string::npos) {
        break;
      }
    }
    ::close(fd);
    return response;
  }

  class ndjson_stream_client_t {
  public:
    explicit ndjson_stream_client_t(const std::string &socket_path) {
      fd_ = ::socket(AF_UNIX, SOCK_STREAM, 0);
      if (fd_ < 0) {
        return;
      }
      struct sockaddr_un addr {};
      addr.sun_family = AF_UNIX;
      std::memcpy(addr.sun_path, socket_path.c_str(), socket_path.size() + 1);
      if (::connect(fd_, reinterpret_cast<struct sockaddr *>(&addr), sizeof(addr)) != 0) {
        ::close(fd_);
        fd_ = -1;
      }
    }

    ~ndjson_stream_client_t() {
      close();
    }

    [[nodiscard]] bool is_open() const {
      return fd_ >= 0;
    }

    void close() {
      if (fd_ >= 0) {
        ::close(fd_);
        fd_ = -1;
      }
    }

    bool send_json(const nlohmann::json &obj) {
      return send_text(obj.dump() + '\n');
    }

    bool send_text(const std::string &payload) {
      if (fd_ < 0) {
        return false;
      }
      std::size_t written = 0;
      while (written < payload.size()) {
        const ssize_t n = ::send(fd_, payload.data() + written, payload.size() - written, 0);
        if (n <= 0) {
          return false;
        }
        written += static_cast<std::size_t>(n);
      }
      return true;
    }

    std::optional<nlohmann::json> read_json(int timeout_ms = 2000) {
      if (fd_ < 0) {
        return std::nullopt;
      }
      const auto deadline = std::chrono::steady_clock::now() + std::chrono::milliseconds(timeout_ms);
      for (;;) {
        const auto nl = buf_.find('\n');
        if (nl != std::string::npos) {
          std::string line = buf_.substr(0, nl);
          buf_.erase(0, nl + 1);
          return nlohmann::json::parse(line);
        }
        const auto now = std::chrono::steady_clock::now();
        if (now >= deadline) {
          return std::nullopt;
        }
        const int wait_ms = static_cast<int>(
          std::chrono::duration_cast<std::chrono::milliseconds>(deadline - now).count()
        );
        struct pollfd pfd {.fd = fd_, .events = POLLIN, .revents = 0};
        const int rc = ::poll(&pfd, 1, std::max(1, wait_ms));
        if (rc <= 0) {
          return std::nullopt;
        }
        char tmp[1024];
        const ssize_t n = ::recv(fd_, tmp, sizeof(tmp), 0);
        if (n <= 0) {
          eof_ = true;
          return std::nullopt;
        }
        buf_.append(tmp, static_cast<std::size_t>(n));
      }
    }

    bool wait_eof(int timeout_ms = 2000) {
      if (eof_) {
        return true;
      }
      if (fd_ < 0) {
        return true;
      }
      struct pollfd pfd {.fd = fd_, .events = POLLIN, .revents = 0};
      const int rc = ::poll(&pfd, 1, timeout_ms);
      if (rc <= 0) {
        return false;
      }
      char tmp[64];
      const ssize_t n = ::recv(fd_, tmp, sizeof(tmp), 0);
      if (n == 0) {
        eof_ = true;
        return true;
      }
      return false;
    }

  private:
    int fd_ {-1};
    bool eof_ {false};
    std::string buf_;
  };

  class scoped_env_var_t {
  public:
    explicit scoped_env_var_t(std::string name):
        name_(std::move(name)) {
      if (const char *val = std::getenv(name_.c_str()); val != nullptr) {
        had_original_ = true;
        original_ = val;
      }
    }

    void set(const std::string &value) {
      ::setenv(name_.c_str(), value.c_str(), 1);
    }

    void unset() {
      ::unsetenv(name_.c_str());
    }

    ~scoped_env_var_t() {
      if (had_original_) {
        ::setenv(name_.c_str(), original_.c_str(), 1);
      } else {
        ::unsetenv(name_.c_str());
      }
    }

  private:
    std::string name_;
    bool had_original_ {false};
    std::string original_;
  };

}  // namespace

TEST(LocalControlTest, HandleRequestValidatesUnifiedContractAndDistinctLifecycleCommands) {
  int restart_calls = 0;
  int shutdown_calls = 0;
  std::string last_pin;
  std::string last_name;
  std::string last_unpair;

  local_control::callbacks_t cbs;
  cbs.instance = local_control::instance_info_t {
    .instance_id = "mizar-gen-7",
    .pid = 42420,
    .generation = 7,
  };
  cbs.status = [&]() {
    return nlohmann::json {
      {"instanceId", cbs.instance.instance_id},
      {"pid", cbs.instance.pid},
      {"generation", cbs.instance.generation},
      {"version", "0.3.0"},
      {"hostName", "Studio-M4"},
      {"webPort", 47990},
      {"readiness", "ready"},
      {"httpReady", true},
      {"localAuthTokenReady", true},
      {"localAuthTokenPath", "/tmp/mizar-test/local-auth.token"},
      {"credentialsConfigured", true},
      {"screenCaptureAllowed", true},
      {"activeSessions", 1},
      {"runningAppId", 1},
      {"sessions", nlohmann::json::array({{
        {"id", "webrtc-1"},
        {"clientName", "iPad"},
        {"appName", "Desktop"},
        {"address", "192.168.1.50"},
        {"transport", "webrtc"},
        {"width", 1920},
        {"height", 1080},
        {"fps", 60},
        {"scale", 1.0},
        {"bitrateKbps", 25000},
      }})},
      {"pairedClients", nlohmann::json::array({{
        {"uuid", "uuid-1"},
        {"name", "iPad"},
      }})},
    };
  };
  cbs.pin = [&](const std::string &pin, const std::string &name) {
    last_pin = pin;
    last_name = name;
    return pin == "4242";
  };
  cbs.setup_credentials = [](const std::string &user, const std::string &pass) {
    return nlohmann::json {{"ok", true}, {"data", {{"credentialsConfigured", !user.empty() && !pass.empty()}}}};
  };
  cbs.disconnect_all = []() {
    return 2;
  };
  cbs.unpair = [&](const std::string &uuid) {
    last_unpair = uuid;
    return uuid == "uuid-1";
  };
  cbs.request_restart = [&]() {
    ++restart_calls;
  };
  cbs.request_shutdown = [&]() {
    ++shutdown_calls;
  };

  const auto status_res = local_control::handle_request({{"cmd", "status"}}, cbs);
  ASSERT_TRUE(status_res.at("ok").get<bool>());
  const auto &data = status_res.at("data");
  EXPECT_EQ(data.at("instanceId"), "mizar-gen-7");
  EXPECT_EQ(data.at("pid"), 42420);
  EXPECT_EQ(data.at("generation"), 7);
  EXPECT_EQ(data.at("version"), "0.3.0");
  EXPECT_EQ(data.at("readiness"), "ready");
  EXPECT_TRUE(data.at("httpReady").get<bool>());
  EXPECT_TRUE(data.at("localAuthTokenReady").get<bool>());
  EXPECT_EQ(data.at("localAuthTokenPath"), "/tmp/mizar-test/local-auth.token");
  EXPECT_EQ(data.at("activeSessions"), 1);
  ASSERT_TRUE(data.at("sessions").is_array());
  ASSERT_EQ(data.at("sessions").size(), 1u);
  EXPECT_EQ(data.at("sessions").at(0).at("transport"), "webrtc");
  EXPECT_FALSE(data.at("sessions").at(0).contains("type"));

  const auto bad_pin = local_control::handle_request({{"cmd", "pin"}, {"pin", "12"}}, cbs);
  EXPECT_FALSE(bad_pin.at("ok").get<bool>());
  EXPECT_EQ(bad_pin.at("error").at("code"), "invalid_argument");
  EXPECT_FALSE(bad_pin.at("error").at("message").get<std::string>().empty());

  EXPECT_EQ(local_control::handle_request({{"cmd", "pin"}, {"pin", "abcd"}}, cbs).at("error").at("code"), "invalid_argument");
  EXPECT_EQ(local_control::handle_request({{"cmd", "pin"}, {"pin", "0000"}}, cbs).at("error").at("code"), "conflict");

  const auto pin_ok = local_control::handle_request({{"cmd", "pin"}, {"pin", "4242"}, {"name", "iPad"}}, cbs);
  EXPECT_TRUE(pin_ok.at("ok").get<bool>());
  EXPECT_EQ(last_pin, "4242");
  EXPECT_EQ(last_name, "iPad");

  EXPECT_EQ(local_control::handle_request({{"cmd", "setup_credentials"}, {"username", "   "}, {"password", "secret"}}, cbs).at("error").at("code"), "invalid_argument");
  EXPECT_EQ(local_control::handle_request({{"cmd", "setup_credentials"}, {"username", "admin"}, {"password", ""}}, cbs).at("error").at("code"), "invalid_argument");
  EXPECT_EQ(local_control::handle_request({{"cmd", "setup_credentials"}, {"username", "admin"}, {"password", "7-chars"}}, cbs).at("error").at("code"), "invalid_argument");
  const auto cred_ok = local_control::handle_request({{"cmd", "setup_credentials"}, {"username", "admin"}, {"password", "8-chars!"}}, cbs);
  EXPECT_TRUE(cred_ok.at("ok").get<bool>());

  const auto disc_res = local_control::handle_request({{"cmd", "disconnect_all"}}, cbs);
  EXPECT_TRUE(disc_res.at("ok").get<bool>());
  EXPECT_EQ(disc_res.at("data").at("disconnected"), 2);

  EXPECT_TRUE(local_control::handle_request({{"cmd", "unpair"}, {"uuid", "uuid-1"}}, cbs).at("ok").get<bool>());
  EXPECT_EQ(last_unpair, "uuid-1");
  EXPECT_EQ(local_control::handle_request({{"cmd", "unpair"}, {"uuid", "missing"}}, cbs).at("error").at("code"), "not_found");

  // Restart and shutdown must invoke strictly separate callbacks and return instance identity.
  const auto restart_res = local_control::handle_request({{"cmd", "restart"}}, cbs);
  ASSERT_TRUE(restart_res.at("ok").get<bool>());
  EXPECT_TRUE(restart_res.at("data").at("restarting").get<bool>());
  EXPECT_EQ(restart_res.at("data").at("instanceId"), "mizar-gen-7");
  EXPECT_EQ(restart_res.at("data").at("pid"), 42420);
  EXPECT_EQ(restart_res.at("data").at("generation"), 7);
  EXPECT_EQ(restart_calls, 1);
  EXPECT_EQ(shutdown_calls, 0);

  const auto shutdown_res = local_control::handle_request({{"cmd", "shutdown"}}, cbs);
  ASSERT_TRUE(shutdown_res.at("ok").get<bool>());
  EXPECT_TRUE(shutdown_res.at("data").at("shuttingDown").get<bool>());
  EXPECT_EQ(shutdown_res.at("data").at("instanceId"), "mizar-gen-7");
  EXPECT_EQ(shutdown_res.at("data").at("pid"), 42420);
  EXPECT_EQ(shutdown_res.at("data").at("generation"), 7);
  EXPECT_EQ(restart_calls, 1);
  EXPECT_EQ(shutdown_calls, 1);

  const auto unknown_res = local_control::handle_request({{"cmd", "nope"}}, cbs);
  EXPECT_FALSE(unknown_res.at("ok").get<bool>());
  EXPECT_EQ(unknown_res.at("error").at("code"), "unknown_command");

  const auto invalid_res = local_control::handle_request(nlohmann::json::array(), cbs);
  EXPECT_FALSE(invalid_res.at("ok").get<bool>());
  EXPECT_EQ(invalid_res.at("error").at("code"), "invalid_request");
}

TEST(LocalControlTest, BadFieldsFailingCallbacksAndInvalidTextLeaveTheServerRunning) {
  const auto socket_path = std::filesystem::temp_directory_path() / std::format("mizar-ctl-{}.sock", ::getpid());
  std::atomic<bool> status_fails {false};
  local_control::callbacks_t cbs;
  cbs.status = [&]() -> nlohmann::json {
    if (status_fails) {
      throw std::runtime_error("status failed");
    }
    return {{"pairingName", "\xE6\x98"}, {"sessions", nlohmann::json::array()}};
  };
  cbs.pin = [](const std::string &, const std::string &) {
    return true;
  };
  cbs.unpair = [](const std::string &) -> bool {
    throw std::runtime_error("disk failed");
  };
  auto server = local_control::start(socket_path.string(), cbs, {});
  ASSERT_NE(server, nullptr);
  const auto send = [&](const std::string &line) {
    return nlohmann::json::parse(roundtrip_unix_socket(socket_path.string(), line));
  };

  EXPECT_EQ(send(R"({"cmd":"pin","pin":1234})").at("error").at("code"), "invalid_argument");
  EXPECT_EQ(send(R"({"cmd":"unpair","uuid":"x"})").at("error").at("code"), "internal_error");
  EXPECT_EQ(send("{\"cmd\":\"\xFF\"}").at("error").at("code"), "invalid_json");
  EXPECT_EQ(send(R"({"cmd":"status"})").at("data").at("pairingName"), "\uFFFD");

  status_fails = true;
  server->notify_state_changed();
  EXPECT_EQ(send(R"({"cmd":"status"})").at("error").at("code"), "internal_error");
  EXPECT_EQ(send(R"({"cmd":"subscribe"})").at("error").at("code"), "unavailable");
  EXPECT_TRUE(send(R"({"cmd":"ping"})").at("ok").get<bool>());
}

TEST(LocalControlTest, OversizedRequestIsRejectedEvenAfterCompleteLines) {
  const auto socket_path = std::filesystem::temp_directory_path() / std::format("mizar-ctl-{}.sock", ::getpid());
  local_control::callbacks_t cbs;
  cbs.status = []() -> nlohmann::json {
    return {{"sessions", nlohmann::json::array()}};
  };
  auto server = local_control::start(socket_path.string(), cbs, {});
  ASSERT_NE(server, nullptr);
  ndjson_stream_client_t client(socket_path.string());
  ASSERT_TRUE(client.send_json({{"cmd", "subscribe"}}));
  ASSERT_TRUE(client.read_json().value().at("data").at("subscribed").get<bool>());
  ASSERT_EQ(client.read_json().value().at("event"), "state");

  // One write holds a complete request followed by a request that is too long.
  ASSERT_TRUE(client.send_text(R"({"cmd":"ping"})"
                               "\n" + std::string(9000, 'x')));
  EXPECT_TRUE(client.read_json().value().at("data").at("pong").get<bool>());
  EXPECT_EQ(client.read_json().value().at("error").at("code"), "invalid_request");
  EXPECT_TRUE(client.wait_eof());
}

TEST(LocalControlTest, ResolveInstanceInfoUsesEnvAndGeneratesFallback) {
  scoped_env_var_t id_env("MIZAR_INSTANCE_ID");
  scoped_env_var_t gen_env("MIZAR_CORE_GENERATION");

  id_env.set("mizar-custom-42");
  gen_env.set("12");
  const auto from_env = local_control::resolve_instance_info();
  EXPECT_EQ(from_env.instance_id, "mizar-custom-42");
  EXPECT_EQ(from_env.generation, 12u);
  EXPECT_EQ(from_env.pid, static_cast<int>(::getpid()));

  id_env.unset();
  gen_env.set("not-a-number");
  const auto fallback = local_control::resolve_instance_info();
  EXPECT_FALSE(fallback.instance_id.empty());
  EXPECT_EQ(fallback.generation, 0u);
  EXPECT_EQ(fallback.pid, static_cast<int>(::getpid()));
}

TEST(LocalControlTest, UnixSocketRoundtripPermissionsAndConflictProtection) {
  char dir_tpl[] = "/tmp/mizar-ctrl-test.XXXXXX";
  ASSERT_NE(::mkdtemp(dir_tpl), nullptr);
  const std::filesystem::path dir_path(dir_tpl);
  const std::string sock_path = (dir_path / "control.sock").string();

  local_control::callbacks_t cbs;
  cbs.status = []() {
    return nlohmann::json {{"hostName", "TestMac"}, {"webPort", 47990}};
  };

  {
    auto server = local_control::start(sock_path, std::move(cbs));
    ASSERT_NE(server, nullptr);

    struct stat st {};
    ASSERT_EQ(::stat(sock_path.c_str(), &st), 0);
    EXPECT_EQ(st.st_mode & 0777, 0600);

    // A second server targeting the same live socket must fail without unlinking or disrupting the first.
    local_control::callbacks_t competing_cbs;
    competing_cbs.status = []() {
      return nlohmann::json {{"hostName", "Hijacker"}};
    };
    auto competing = local_control::start(sock_path, std::move(competing_cbs));
    EXPECT_EQ(competing, nullptr);

    const std::string reply_raw = roundtrip_unix_socket(sock_path, R"({"cmd":"status"})");
    ASSERT_FALSE(reply_raw.empty());
    const auto reply = nlohmann::json::parse(reply_raw);
    EXPECT_TRUE(reply.at("ok").get<bool>());
    EXPECT_EQ(reply.at("data").at("hostName"), "TestMac");
    EXPECT_EQ(reply.at("data").at("webPort"), 47990);

    const std::string bad_raw = roundtrip_unix_socket(sock_path, "not-json");
    const auto bad = nlohmann::json::parse(bad_raw);
    EXPECT_FALSE(bad.at("ok").get<bool>());
    EXPECT_EQ(bad.at("error").at("code"), "invalid_json");
  }

  // Socket file must be unlinked on shutdown.
  EXPECT_FALSE(std::filesystem::exists(sock_path));

  // Regular non-socket file must never be unlinked by start().
  const std::string regular_path = (dir_path / "not-a-socket").string();
  {
    std::ofstream ofs(regular_path);
    ofs << "keep-me";
  }
  local_control::callbacks_t non_sock_cbs;
  EXPECT_EQ(local_control::start(regular_path, std::move(non_sock_cbs)), nullptr);
  EXPECT_TRUE(std::filesystem::exists(regular_path));

  // Stale unreferenced Unix socket file (no live listener) must be replaced cleanly.
  const std::string stale_path = (dir_path / "stale.sock").string();
  {
    const int fd = ::socket(AF_UNIX, SOCK_STREAM, 0);
    ASSERT_GE(fd, 0);
    struct sockaddr_un addr {};
    addr.sun_family = AF_UNIX;
    std::memcpy(addr.sun_path, stale_path.c_str(), stale_path.size() + 1);
    ASSERT_EQ(::bind(fd, reinterpret_cast<struct sockaddr *>(&addr), sizeof(addr)), 0);
    ::close(fd);
  }
  ASSERT_TRUE(std::filesystem::exists(stale_path));
  {
    local_control::callbacks_t stale_cbs;
    stale_cbs.status = []() {
      return nlohmann::json {{"hostName", "RecoveredMac"}};
    };
    auto recovered = local_control::start(stale_path, std::move(stale_cbs));
    ASSERT_NE(recovered, nullptr);
    const auto reply = nlohmann::json::parse(roundtrip_unix_socket(stale_path, R"({"cmd":"status"})"));
    EXPECT_TRUE(reply.at("ok").get<bool>());
    EXPECT_EQ(reply.at("data").at("hostName"), "RecoveredMac");
  }

  std::error_code ec;
  std::filesystem::remove_all(dir_path, ec);
}

TEST(LocalControlTest, StartDefaultSeparatesRestartAndShutdownExitCodes) {
  char dir_tpl[] = "/tmp/mizar-ctrl-default.XXXXXX";
  ASSERT_NE(::mkdtemp(dir_tpl), nullptr);
  const std::filesystem::path dir_path(dir_tpl);
  const std::string sock_path = (dir_path / "control.sock").string();

  const int saved_exit_code = lifetime::desired_exit_code.load();
  auto restore_exit_code = util::fail_guard([saved_exit_code]() {
    lifetime::desired_exit_code.store(saved_exit_code);
  });

  scoped_env_var_t id_env("MIZAR_INSTANCE_ID");
  scoped_env_var_t gen_env("MIZAR_CORE_GENERATION");
  scoped_env_var_t managed_env("MIZAR_HOST_MANAGED");
  id_env.set("mizar-default-test-1");
  gen_env.set("3");
  managed_env.unset();

  // Case 1: cmd=shutdown keeps desired_exit_code == kExitCodeCleanShutdown (0)
  {
    lifetime::desired_exit_code.store(0);
    auto shutdown_event = std::make_shared<safe::event_t<bool>>();
    auto server = local_control::start_default(sock_path, "0.3.0", shutdown_event);
    ASSERT_NE(server, nullptr);

    const auto status_reply = nlohmann::json::parse(roundtrip_unix_socket(sock_path, R"({"cmd":"status"})"));
    ASSERT_TRUE(status_reply.at("ok").get<bool>());
    EXPECT_EQ(status_reply.at("data").at("instanceId"), "mizar-default-test-1");
    EXPECT_EQ(status_reply.at("data").at("generation"), 3);
    EXPECT_EQ(status_reply.at("data").at("pid"), static_cast<int>(::getpid()));
    EXPECT_TRUE(status_reply.at("data").contains("readiness"));
    EXPECT_TRUE(status_reply.at("data").contains("httpReady"));
    EXPECT_TRUE(status_reply.at("data").contains("localAuthTokenReady"));

    const auto shut_reply = nlohmann::json::parse(roundtrip_unix_socket(sock_path, R"({"cmd":"shutdown"})"));
    ASSERT_TRUE(shut_reply.at("ok").get<bool>());
    EXPECT_TRUE(shut_reply.at("data").at("shuttingDown").get<bool>());
    EXPECT_TRUE(shutdown_event->peek());
    EXPECT_EQ(lifetime::desired_exit_code.load(), local_control::kExitCodeCleanShutdown);
  }

  // Case 2: cmd=restart sets desired_exit_code == kExitCodeRestartRequested (85)
  {
    lifetime::desired_exit_code.store(0);
    auto shutdown_event = std::make_shared<safe::event_t<bool>>();
    auto server = local_control::start_default(sock_path, "0.3.0", shutdown_event);
    ASSERT_NE(server, nullptr);

    const auto restart_reply = nlohmann::json::parse(roundtrip_unix_socket(sock_path, R"({"cmd":"restart"})"));
    ASSERT_TRUE(restart_reply.at("ok").get<bool>());
    EXPECT_TRUE(restart_reply.at("data").at("restarting").get<bool>());
    EXPECT_EQ(restart_reply.at("data").at("instanceId"), "mizar-default-test-1");
    EXPECT_EQ(restart_reply.at("data").at("generation"), 3);
    EXPECT_TRUE(shutdown_event->peek());
    EXPECT_EQ(lifetime::desired_exit_code.load(), local_control::kExitCodeRestartRequested);
  }

  std::error_code ec;
  std::filesystem::remove_all(dir_path, ec);
}

TEST(LocalControlTest, ParentExitWatcherFiresWhenMonitoredProcessExits) {
  int sync_pipe[2] = {-1, -1};
  ASSERT_EQ(::pipe(sync_pipe), 0);

  const pid_t child = ::fork();
  ASSERT_GE(child, 0);
  if (child == 0) {
    ::close(sync_pipe[1]);
    char ch = 0;
    (void) ::read(sync_pipe[0], &ch, 1);
    ::close(sync_pipe[0]);
    ::_exit(0);
  }

  ::close(sync_pipe[0]);

  std::mutex mu;
  std::condition_variable cv;
  bool parent_exited = false;

  auto watcher = local_control::start_parent_exit_watcher(child, [&]() {
    {
      std::lock_guard<std::mutex> lg(mu);
      parent_exited = true;
    }
    cv.notify_all();
  });
  ASSERT_NE(watcher, nullptr);

  // Release the monitored process so it exits cleanly.
  const char go = 'x';
  ASSERT_EQ(::write(sync_pipe[1], &go, 1), 1);
  ::close(sync_pipe[1]);

  {
    std::unique_lock<std::mutex> lk(mu);
    const bool triggered = cv.wait_for(lk, std::chrono::seconds(3), [&]() {
      return parent_exited;
    });
    EXPECT_TRUE(triggered);
  }

  int status = 0;
  ASSERT_EQ(::waitpid(child, &status, 0), child);
}

TEST(LocalControlTest, SubscribeInitialSnapshotDiscretePushAndZeroIdleTraffic) {
  char dir_tpl[] = "/tmp/mizar-ctrl-sub.XXXXXX";
  ASSERT_NE(::mkdtemp(dir_tpl), nullptr);
  const std::filesystem::path dir_path(dir_tpl);
  const std::string sock_path = (dir_path / "control.sock").string();

  std::mutex state_mu;
  nlohmann::json current_state {
    {"instanceId", "inst-1"},
    {"pid", 1234},
    {"generation", 1},
    {"version", "0.3.0"},
    {"hostName", "TestMac"},
    {"webPort", 47990},
    {"readiness", "starting"},
    {"httpReady", false},
    {"localAuthTokenReady", false},
    {"localAuthTokenPath", ""},
    {"localAuthTokenGeneration", 0},
    {"credentialsConfigured", false},
    {"remoteAccessEnabled", false},
    {"screenCaptureAllowed", true},
    {"activeSessions", 0},
    {"runningAppId", 0},
    {"sessions", nlohmann::json::array()},
    {"streamEvents", nlohmann::json::array()},
    {"pairingPending", false},
    {"pairedClients", nlohmann::json::array()},
  };

  local_control::callbacks_t cbs;
  cbs.status = [&]() {
    std::lock_guard<std::mutex> lg(state_mu);
    return current_state;
  };

  {
    auto server = local_control::start(sock_path, std::move(cbs));
    ASSERT_NE(server, nullptr);

    ndjson_stream_client_t sub(sock_path);
    ASSERT_TRUE(sub.is_open());
    ASSERT_TRUE(sub.send_json({{"cmd", "subscribe"}, {"telemetry", false}, {"id", "sub-1"}}));

    const auto ack = sub.read_json();
    ASSERT_TRUE(ack.has_value());
    EXPECT_EQ(ack->at("id"), "sub-1");
    EXPECT_TRUE(ack->at("ok").get<bool>());
    EXPECT_TRUE(ack->at("data").at("subscribed").get<bool>());
    EXPECT_FALSE(ack->at("data").at("telemetry").get<bool>());
    EXPECT_EQ(ack->at("data").at("protocolVersion"), 1);
    EXPECT_EQ(ack->at("data").at("state_seq"), 1u);

    const auto initial_ev = sub.read_json();
    ASSERT_TRUE(initial_ev.has_value());
    EXPECT_EQ(initial_ev->at("event"), "state");
    EXPECT_EQ(initial_ev->at("state_seq"), 1u);
    EXPECT_FALSE(initial_ev->contains("ok"));
    EXPECT_EQ(initial_ev->at("data").at("readiness"), "starting");
    EXPECT_FALSE(initial_ev->at("data").at("httpReady").get<bool>());

    // Duplicate subscribe on an already-subscribed connection returns already_subscribed and keeps stream alive.
    ASSERT_TRUE(sub.send_json({{"cmd", "subscribe"}, {"id", "sub-dup"}}));
    const auto dup_reply = sub.read_json();
    ASSERT_TRUE(dup_reply.has_value());
    EXPECT_EQ(dup_reply->at("id"), "sub-dup");
    EXPECT_FALSE(dup_reply->at("ok").get<bool>());
    EXPECT_EQ(dup_reply->at("error").at("code"), "already_subscribed");

    // Idle & redundant no-op notifications must produce ZERO pushed frames and leave state_seq unchanged.
    server->notify_state_changed();
    server->notify_state_changed();
    EXPECT_FALSE(sub.read_json(150).has_value());
    EXPECT_EQ(server->state_seq(), 1u);

    // Mutate discrete state: httpReady + token ready + readiness -> pushes state_seq = 2.
    {
      std::lock_guard<std::mutex> lg(state_mu);
      current_state["httpReady"] = true;
      current_state["localAuthTokenReady"] = true;
      current_state["localAuthTokenPath"] = "/tmp/test/local-auth.token";
      current_state["localAuthTokenGeneration"] = 1;
      current_state["readiness"] = "ready";
    }
    server->notify_state_changed();

    const auto ev2 = sub.read_json();
    ASSERT_TRUE(ev2.has_value());
    EXPECT_EQ(ev2->at("event"), "state");
    EXPECT_EQ(ev2->at("state_seq"), 2u);
    EXPECT_EQ(ev2->at("data").at("readiness"), "ready");
    EXPECT_TRUE(ev2->at("data").at("httpReady").get<bool>());

    // Mutate pairingPending -> pushes state_seq = 3.
    {
      std::lock_guard<std::mutex> lg(state_mu);
      current_state["pairingPending"] = true;
    }
    server->notify_state_changed();

    const auto ev3 = sub.read_json();
    ASSERT_TRUE(ev3.has_value());
    EXPECT_EQ(ev3->at("event"), "state");
    EXPECT_EQ(ev3->at("state_seq"), 3u);
    EXPECT_TRUE(ev3->at("data").at("pairingPending").get<bool>());

    // One-shot backwards-compatible status works concurrently while subscriber stays connected.
    const auto oneshot = nlohmann::json::parse(roundtrip_unix_socket(sock_path, R"({"cmd":"status"})"));
    ASSERT_TRUE(oneshot.at("ok").get<bool>());
    EXPECT_TRUE(oneshot.at("data").at("pairingPending").get<bool>());

    // Ping on subscribed connection returns pong + current state_seq without mutating state_seq or emitting events.
    ASSERT_TRUE(sub.send_json({{"cmd", "ping"}, {"id", 99}}));
    const auto pong = sub.read_json();
    ASSERT_TRUE(pong.has_value());
    EXPECT_EQ(pong->at("id"), 99);
    EXPECT_TRUE(pong->at("ok").get<bool>());
    EXPECT_TRUE(pong->at("data").at("pong").get<bool>());
    EXPECT_EQ(pong->at("data").at("state_seq"), 3u);
    EXPECT_FALSE(sub.read_json(120).has_value());
    EXPECT_EQ(server->state_seq(), 3u);

    // One-shot ping works and closes cleanly.
    const auto oneshot_ping = nlohmann::json::parse(roundtrip_unix_socket(sock_path, R"({"cmd":"ping"})"));
    EXPECT_TRUE(oneshot_ping.at("ok").get<bool>());
    EXPECT_TRUE(oneshot_ping.at("data").at("pong").get<bool>());
    EXPECT_EQ(oneshot_ping.at("data").at("state_seq"), 3u);

    // Clean unsubscribe replies and closes connection.
    ASSERT_TRUE(sub.send_json({{"cmd", "unsubscribe"}, {"id", "unsub-1"}}));
    const auto unsub_reply = sub.read_json();
    ASSERT_TRUE(unsub_reply.has_value());
    EXPECT_EQ(unsub_reply->at("id"), "unsub-1");
    EXPECT_TRUE(unsub_reply->at("ok").get<bool>());
    EXPECT_FALSE(unsub_reply->at("data").at("subscribed").get<bool>());
    EXPECT_TRUE(sub.wait_eof());
  }

  std::error_code ec;
  std::filesystem::remove_all(dir_path, ec);
}

TEST(LocalControlTest, TelemetryGatingLiveToggleCoalescingAndDisconnectCleanup) {
  char dir_tpl[] = "/tmp/mizar-ctrl-tel.XXXXXX";
  ASSERT_NE(::mkdtemp(dir_tpl), nullptr);
  const std::filesystem::path dir_path(dir_tpl);
  const std::string sock_path = (dir_path / "control.sock").string();

  std::mutex state_mu;
  std::atomic<int> status_calls {0};
  int bitrate_kbps = 20000;
  int fps = 60;

  local_control::callbacks_t cbs;
  cbs.status = [&]() {
    status_calls.fetch_add(1, std::memory_order_relaxed);
    std::lock_guard<std::mutex> lg(state_mu);
    return nlohmann::json {
      {"instanceId", "inst-tel"},
      {"pid", 1234},
      {"generation", 1},
      {"readiness", "ready"},
      {"httpReady", true},
      {"localAuthTokenReady", true},
      {"localAuthTokenPath", "/tmp/tok"},
      {"activeSessions", 1},
      {"sessions", nlohmann::json::array({{
        {"id", "sess-1"},
        {"clientName", "iPad"},
        {"appName", "Desktop"},
        {"address", "192.168.1.50"},
        {"transport", "webrtc"},
        {"width", 1920},
        {"height", 1080},
        {"fps", fps},
        {"scale", 1.0},
        {"bitrateKbps", bitrate_kbps},
      }})},
    };
  };

  {
    local_control::options_t opts;
    opts.telemetry_min_interval_ms = 0;
    auto server = local_control::start(sock_path, std::move(cbs), opts);
    ASSERT_NE(server, nullptr);

    // Non-subscribed set_telemetry / unsubscribe must fail with not_subscribed.
    const auto bad_tel = nlohmann::json::parse(roundtrip_unix_socket(sock_path, R"({"cmd":"set_telemetry","telemetry":true})"));
    EXPECT_FALSE(bad_tel.at("ok").get<bool>());
    EXPECT_EQ(bad_tel.at("error").at("code"), "not_subscribed");
    const auto bad_unsub = nlohmann::json::parse(roundtrip_unix_socket(sock_path, R"({"cmd":"unsubscribe"})"));
    EXPECT_FALSE(bad_unsub.at("ok").get<bool>());
    EXPECT_EQ(bad_unsub.at("error").at("code"), "not_subscribed");

    ndjson_stream_client_t sub_a(sock_path);
    ndjson_stream_client_t sub_b(sock_path);
    ASSERT_TRUE(sub_a.is_open());
    ASSERT_TRUE(sub_b.is_open());

    ASSERT_TRUE(sub_a.send_json({{"cmd", "subscribe"}, {"telemetry", false}}));
    ASSERT_TRUE(sub_a.read_json().has_value());  // ack
    ASSERT_TRUE(sub_a.read_json().has_value());  // initial state

    ASSERT_TRUE(sub_b.send_json({{"cmd", "subscribe"}, {"telemetry", false}}));
    ASSERT_TRUE(sub_b.read_json().has_value());  // ack
    ASSERT_TRUE(sub_b.read_json().has_value());  // initial state

    // With zero telemetry subscribers, notify_telemetry_changed must not even invoke callbacks.status() or emit anything.
    const int calls_before = status_calls.load(std::memory_order_relaxed);
    {
      std::lock_guard<std::mutex> lg(state_mu);
      bitrate_kbps = 25000;
      fps = 59;
    }
    server->notify_telemetry_changed();
    EXPECT_FALSE(sub_a.read_json(120).has_value());
    EXPECT_FALSE(sub_b.read_json(50).has_value());
    EXPECT_EQ(status_calls.load(std::memory_order_relaxed), calls_before);

    // Even if discrete state check runs, bitrate/fps-only change must NOT bump state_seq or emit "state".
    server->notify_state_changed();
    EXPECT_FALSE(sub_a.read_json(120).has_value());
    EXPECT_EQ(server->state_seq(), 1u);

    // Enable telemetry on sub_a live -> ack + immediate telemetry snapshot carrying 25000 kbps / 59 fps.
    ASSERT_TRUE(sub_a.send_json({{"cmd", "set_telemetry"}, {"telemetry", true}, {"id", "t-on"}}));
    const auto tel_ack = sub_a.read_json();
    ASSERT_TRUE(tel_ack.has_value());
    EXPECT_EQ(tel_ack->at("id"), "t-on");
    EXPECT_TRUE(tel_ack->at("ok").get<bool>());
    EXPECT_TRUE(tel_ack->at("data").at("telemetry").get<bool>());

    const auto tel_snap = sub_a.read_json();
    ASSERT_TRUE(tel_snap.has_value());
    EXPECT_EQ(tel_snap->at("event"), "telemetry");
    EXPECT_EQ(tel_snap->at("state_seq"), 1u);
    EXPECT_EQ(tel_snap->at("data").at("activeSessions"), 1);
    EXPECT_EQ(tel_snap->at("data").at("sessions").at(0).at("bitrateKbps"), 25000);
    EXPECT_EQ(tel_snap->at("data").at("sessions").at(0).at("fps"), 59);
    EXPECT_FALSE(sub_b.read_json(80).has_value());

    // Subsequent telemetry mutation goes ONLY to sub_a, not sub_b, and does NOT increment state_seq.
    {
      std::lock_guard<std::mutex> lg(state_mu);
      bitrate_kbps = 31000;
    }
    server->notify_telemetry_changed();

    const auto tel_upd = sub_a.read_json();
    ASSERT_TRUE(tel_upd.has_value());
    EXPECT_EQ(tel_upd->at("event"), "telemetry");
    EXPECT_EQ(tel_upd->at("state_seq"), 1u);
    EXPECT_EQ(tel_upd->at("data").at("sessions").at(0).at("bitrateKbps"), 31000);
    EXPECT_FALSE(sub_b.read_json(80).has_value());
    EXPECT_EQ(server->state_seq(), 1u);

    // Abruptly disconnect sub_a (the only telemetry subscriber) -> server must clean it up and stop calling status() on telemetry ticks.
    sub_a.close();
    // Trigger one roundtrip on sub_b to ensure the event loop processed sub_a's EOF cleanly.
    ASSERT_TRUE(sub_b.send_json({{"cmd", "ping"}}));
    ASSERT_TRUE(sub_b.read_json().has_value());

    const int calls_after_drop = status_calls.load(std::memory_order_relaxed);
    {
      std::lock_guard<std::mutex> lg(state_mu);
      bitrate_kbps = 18000;
    }
    server->notify_telemetry_changed();
    EXPECT_FALSE(sub_b.read_json(120).has_value());
    EXPECT_EQ(status_calls.load(std::memory_order_relaxed), calls_after_drop);
  }

  // Coalescing / rate-limit test: rapid telemetry updates within telemetry_min_interval_ms flush the trailing value.
  {
    int burst_bitrate = 10000;
    local_control::callbacks_t rate_cbs;
    rate_cbs.status = [&]() {
      std::lock_guard<std::mutex> lg(state_mu);
      return nlohmann::json {
        {"activeSessions", 1},
        {"sessions", nlohmann::json::array({{
          {"id", "sess-burst"},
          {"clientName", "iPad"},
          {"appName", "Desktop"},
          {"address", "192.168.1.50"},
          {"transport", "webrtc"},
          {"width", 1920},
          {"height", 1080},
          {"fps", 60},
          {"scale", 1.0},
          {"bitrateKbps", burst_bitrate},
        }})},
      };
    };

    local_control::options_t rate_opts;
    rate_opts.telemetry_min_interval_ms = 80;
    auto server = local_control::start(sock_path, std::move(rate_cbs), rate_opts);
    ASSERT_NE(server, nullptr);

    ndjson_stream_client_t sub(sock_path);
    ASSERT_TRUE(sub.is_open());
    ASSERT_TRUE(sub.send_json({{"cmd", "subscribe"}, {"telemetry", true}}));
    ASSERT_TRUE(sub.read_json().has_value());  // ack
    ASSERT_TRUE(sub.read_json().has_value());  // initial state

    // First update emits immediately.
    {
      std::lock_guard<std::mutex> lg(state_mu);
      burst_bitrate = 15000;
    }
    server->notify_telemetry_changed();
    const auto first = sub.read_json(500);
    ASSERT_TRUE(first.has_value());
    EXPECT_EQ(first->at("event"), "telemetry");
    EXPECT_EQ(first->at("data").at("sessions").at(0).at("bitrateKbps"), 15000);

    // Burst within 80ms window coalesces to trailing value 22000.
    {
      std::lock_guard<std::mutex> lg(state_mu);
      burst_bitrate = 18000;
    }
    server->notify_telemetry_changed();
    {
      std::lock_guard<std::mutex> lg(state_mu);
      burst_bitrate = 22000;
    }
    server->notify_telemetry_changed();

    const auto trailing = sub.read_json(500);
    ASSERT_TRUE(trailing.has_value());
    EXPECT_EQ(trailing->at("event"), "telemetry");
    EXPECT_EQ(trailing->at("data").at("sessions").at(0).at("bitrateKbps"), 22000);
  }

  std::error_code ec;
  std::filesystem::remove_all(dir_path, ec);
}

TEST(LocalControlTest, PermissionRevokedEmitsOrderedEventsAndTokenRotationPushesState) {
  char dir_tpl[] = "/tmp/mizar-ctrl-perm.XXXXXX";
  ASSERT_NE(::mkdtemp(dir_tpl), nullptr);
  const std::filesystem::path dir_path(dir_tpl);
  const std::string sock_path = (dir_path / "control.sock").string();

  std::mutex state_mu;
  bool screen_allowed = true;

  local_control::callbacks_t cbs;
  cbs.status = [&]() {
    std::lock_guard<std::mutex> lg(state_mu);
    return nlohmann::json {
      {"readiness", "ready"},
      {"screenCaptureAllowed", screen_allowed},
    };
  };

  {
    auto server = local_control::start(sock_path, std::move(cbs));
    ASSERT_NE(server, nullptr);

    ndjson_stream_client_t sub(sock_path);
    ASSERT_TRUE(sub.is_open());
    ASSERT_TRUE(sub.send_json({{"cmd", "subscribe"}, {"telemetry", false}}));
    ASSERT_TRUE(sub.read_json().has_value());  // ack
    const auto init_state = sub.read_json();
    ASSERT_TRUE(init_state.has_value());
    EXPECT_TRUE(init_state->at("data").at("screenCaptureAllowed").get<bool>());
    EXPECT_EQ(init_state->at("state_seq"), 1u);

    {
      std::lock_guard<std::mutex> lg(state_mu);
      screen_allowed = false;
    }
    server->notify_permission_revoked("screenRecording", "SCStreamErrorUserDeclined");

    const auto revoked_ev = sub.read_json();
    ASSERT_TRUE(revoked_ev.has_value());
    EXPECT_EQ(revoked_ev->at("event"), "permissionRevoked");
    EXPECT_EQ(revoked_ev->at("state_seq"), 2u);
    EXPECT_EQ(revoked_ev->at("data").at("permission"), "screenRecording");
    EXPECT_EQ(revoked_ev->at("data").at("reason"), "SCStreamErrorUserDeclined");

    const auto updated_state = sub.read_json();
    ASSERT_TRUE(updated_state.has_value());
    EXPECT_EQ(updated_state->at("event"), "state");
    EXPECT_EQ(updated_state->at("state_seq"), 3u);
    EXPECT_FALSE(updated_state->at("data").at("screenCaptureAllowed").get<bool>());
  }

  // Verify start_default emits live state push on local_auth_token rotation via global notify_state_changed().
  {
    scoped_env_var_t token_env("MIZAR_LOCAL_TOKEN_FILE");
    scoped_env_var_t managed_env("MIZAR_HOST_MANAGED");
    const std::string token_file = (dir_path / "local-auth.token").string();
    token_env.set(token_file);
    managed_env.unset();

    auto cleanup_token = util::fail_guard([]() {
      confighttp::local_auth_token::cleanup();
    });

    ASSERT_TRUE(confighttp::local_auth_token::initialize());
    const auto gen1 = confighttp::local_auth_token::generation();
    ASSERT_GT(gen1, 0u);

    auto shutdown_event = std::make_shared<safe::event_t<bool>>();
    auto server = local_control::start_default(sock_path, "0.3.0", shutdown_event);
    ASSERT_NE(server, nullptr);

    ndjson_stream_client_t sub(sock_path);
    ASSERT_TRUE(sub.is_open());
    ASSERT_TRUE(sub.send_json({{"cmd", "subscribe"}, {"telemetry", false}}));
    ASSERT_TRUE(sub.read_json().has_value());  // ack
    const auto snap1 = sub.read_json();
    ASSERT_TRUE(snap1.has_value());
    EXPECT_EQ(snap1->at("event"), "state");
    EXPECT_EQ(snap1->at("data").at("localAuthTokenGeneration"), gen1);
    const auto seq1 = snap1->at("state_seq").get<std::uint64_t>();

    // Rotating the token at the same path must bump localAuthTokenGeneration and push a new state event.
    ASSERT_TRUE(confighttp::local_auth_token::initialize());
    const auto gen2 = confighttp::local_auth_token::generation();
    EXPECT_GT(gen2, gen1);

    const auto snap2 = sub.read_json();
    ASSERT_TRUE(snap2.has_value());
    EXPECT_EQ(snap2->at("event"), "state");
    EXPECT_GT(snap2->at("state_seq").get<std::uint64_t>(), seq1);
    EXPECT_EQ(snap2->at("data").at("localAuthTokenGeneration"), gen2);
  }

  std::error_code ec;
  std::filesystem::remove_all(dir_path, ec);
}

#endif
