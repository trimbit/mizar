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
  #include <string>

  #include <sys/socket.h>
  #include <sys/stat.h>
  #include <sys/un.h>
  #include <sys/wait.h>
  #include <unistd.h>

  #include <src/entry_handler.h>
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

#endif
