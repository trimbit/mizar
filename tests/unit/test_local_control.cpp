/**
 * @file tests/unit/test_local_control.cpp
 * @brief Unit tests for the protected local Unix domain socket control plane.
 */
#include "../tests_common.h"

#ifdef __APPLE__

  #include <cstring>
  #include <filesystem>
  #include <string>

  #include <sys/socket.h>
  #include <sys/stat.h>
  #include <sys/un.h>
  #include <unistd.h>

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

}  // namespace

TEST(LocalControlTest, HandleRequestValidatesCommandsAndPayloads) {
  bool shutdown_called = false;
  std::string last_pin;
  std::string last_name;
  std::string last_unpair;

  local_control::callbacks_t cbs;
  cbs.status = []() {
    return nlohmann::json {
      {"version", "0.3.0"},
      {"activeSessions", 1},
      {"localAuthTokenPath", "/tmp/mizar-test/local-auth.token"},
      {"sessions", nlohmann::json::array({{
        {"id", "webrtc-1"},
        {"type", "webrtc"},
        {"clientName", "iPad"},
        {"appName", "Desktop"},
        {"width", 1920},
        {"height", 1080},
        {"fps", 60},
      }})},
    };
  };
  cbs.pin = [&](const std::string &pin, const std::string &name) {
    last_pin = pin;
    last_name = name;
    return pin == "4242";
  };
  cbs.setup_credentials = [](const std::string &user, const std::string &pass) {
    return nlohmann::json {{"ok", true}, {"data", {{"user", user}, {"len", pass.size()}}}};
  };
  cbs.disconnect_all = []() {
    return 2;
  };
  cbs.unpair = [&](const std::string &uuid) {
    last_unpair = uuid;
    return uuid == "uuid-1";
  };
  cbs.request_shutdown = [&]() {
    shutdown_called = true;
  };

  const auto status_res = local_control::handle_request({{"cmd", "status"}}, cbs);
  EXPECT_TRUE(status_res.at("ok").get<bool>());
  EXPECT_EQ(status_res.at("data").at("version"), "0.3.0");
  EXPECT_EQ(status_res.at("data").at("activeSessions"), 1);
  EXPECT_EQ(status_res.at("data").at("localAuthTokenPath"), "/tmp/mizar-test/local-auth.token");
  ASSERT_TRUE(status_res.at("data").at("sessions").is_array());
  EXPECT_EQ(status_res.at("data").at("sessions").size(), 1u);

  EXPECT_FALSE(local_control::handle_request({{"cmd", "pin"}, {"pin", "12"}}, cbs).at("ok").get<bool>());
  EXPECT_FALSE(local_control::handle_request({{"cmd", "pin"}, {"pin", "abcd"}}, cbs).at("ok").get<bool>());
  EXPECT_FALSE(local_control::handle_request({{"cmd", "pin"}, {"pin", "0000"}}, cbs).at("ok").get<bool>());

  const auto pin_ok = local_control::handle_request({{"cmd", "pin"}, {"pin", "4242"}, {"name", "iPad"}}, cbs);
  EXPECT_TRUE(pin_ok.at("ok").get<bool>());
  EXPECT_EQ(last_pin, "4242");
  EXPECT_EQ(last_name, "iPad");

  EXPECT_FALSE(local_control::handle_request({{"cmd", "setup_credentials"}, {"username", "   "}, {"password", "secret"}}, cbs).at("ok").get<bool>());
  EXPECT_FALSE(local_control::handle_request({{"cmd", "setup_credentials"}, {"username", "admin"}, {"password", ""}}, cbs).at("ok").get<bool>());
  const auto cred_ok = local_control::handle_request({{"cmd", "setup_credentials"}, {"username", "admin"}, {"password", "secret"}}, cbs);
  EXPECT_TRUE(cred_ok.at("ok").get<bool>());

  const auto disc_res = local_control::handle_request({{"cmd", "disconnect_all"}}, cbs);
  EXPECT_TRUE(disc_res.at("ok").get<bool>());
  EXPECT_EQ(disc_res.at("data").at("disconnected"), 2);

  EXPECT_TRUE(local_control::handle_request({{"cmd", "unpair"}, {"uuid", "uuid-1"}}, cbs).at("ok").get<bool>());
  EXPECT_EQ(last_unpair, "uuid-1");
  EXPECT_FALSE(local_control::handle_request({{"cmd", "unpair"}, {"uuid", "missing"}}, cbs).at("ok").get<bool>());

  EXPECT_TRUE(local_control::handle_request({{"cmd", "shutdown"}}, cbs).at("ok").get<bool>());
  EXPECT_TRUE(shutdown_called);

  EXPECT_FALSE(local_control::handle_request({{"cmd", "nope"}}, cbs).at("ok").get<bool>());
  EXPECT_FALSE(local_control::handle_request(nlohmann::json::array(), cbs).at("ok").get<bool>());
}

TEST(LocalControlTest, UnixSocketRoundtripAndPermissions) {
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

    const std::string reply_raw = roundtrip_unix_socket(sock_path, R"({"cmd":"status"})");
    ASSERT_FALSE(reply_raw.empty());
    const auto reply = nlohmann::json::parse(reply_raw);
    EXPECT_TRUE(reply.at("ok").get<bool>());
    EXPECT_EQ(reply.at("data").at("hostName"), "TestMac");
    EXPECT_EQ(reply.at("data").at("webPort"), 47990);

    const std::string bad_raw = roundtrip_unix_socket(sock_path, "not-json");
    const auto bad = nlohmann::json::parse(bad_raw);
    EXPECT_FALSE(bad.at("ok").get<bool>());
  }

  // Socket file must be unlinked on shutdown.
  EXPECT_FALSE(std::filesystem::exists(sock_path));
  std::error_code ec;
  std::filesystem::remove_all(dir_path, ec);
}

#endif
