/**
 * @file tests/unit/test_confighttp.cpp
 * @brief Test src/confighttp.cpp endpoints.
 */

// test includes
#include "../tests_common.h"

// standard includes
#include <array>
#include <atomic>
#include <chrono>
#include <condition_variable>
#include <cstring>
#include <filesystem>
#include <format>
#include <fstream>
#include <iomanip>
#include <mutex>
#include <string>
#include <string_view>
#include <thread>
#include <utility>
#include <vector>

#ifdef __APPLE__
  #include <sys/socket.h>
  #include <sys/un.h>
  #include <unistd.h>
#endif

// lib includes
#include <nlohmann/json.hpp>
#include <Simple-Web-Server/client_https.hpp>
#include <Simple-Web-Server/crypto.hpp>
#include <Simple-Web-Server/server_https.hpp>
#include <src/mizar_diagnostics.h>

// local includes
#include <src/clipboard.h>
#include <src/clipboard_file_offer.h>
#include <src/config.h>
#include <src/confighttp.h>
#include <src/browser_client.h>
#include <src/session_history.h>
#include <src/crypto.h>
#include <src/file_handler.h>
#include <src/web_files/web_files.h>
#include <src/httpcommon.h>
#include <src/local_auth_token.h>
#ifdef __APPLE__
  #include <src/local_control.h>
#endif
#include <src/network.h>
#include <src/process.h>
#include <src/utility.h>
#include <src/uuid.h>
#include <src/video.h>
#include <src/webrtc_transport.h>

namespace confighttp {
  void register_routes(SimpleWeb::Server<SimpleWeb::HTTPS> &server);
  void clear_web_sessions();
  void reload_web_sessions();
  void reset_login_rate_limits();
  bool is_request_authorized_for_initial_setup(
    const SimpleWeb::CaseInsensitiveMultimap &headers,
    const std::string &remote_address
  );
}  // namespace confighttp

using namespace std::literals;

namespace {
  const std::string TEST_PRIVATE_KEY = R"(-----BEGIN PRIVATE KEY-----
MIIEvQIBADANBgkqhkiG9w0BAQEFAASCBKcwggSjAgEAAoIBAQDLePNlWN06FLlM
ujWzIX8UICO7SWfH5DXlafVjpxwi/WCkdO6FxixqRNGu71wMvJXFbDlNR8fqX2xo
+eq17J3uFKn+qdjmP3L38bkqxhoJ/nCrXkeGyCTQ+Daug63ZYSJeW2Mmf+LAR5/i
/fWYfXpSlbcf5XJQPEWvENpLqWu+NOU50dJXIEVYpUXRx2+x4ZbwkH7tVJm94L+C
OUyiJKQPyWgU2aFsyJGwHFfePfSUpfYHqbHZV/ILpY59VJairBwE99bx/mBvMI7a
hBmJTSDuDffJcPDhFF5kZa0UkQPrPvhXcQaSRti7v0VonEQj8pTSnGYr9ktWKk92
wxDyn9S3AgMBAAECggEAbEhQ14WELg2rUz7hpxPTaiV0fo4hEcrMN+u8sKzVF3Xa
QYsNCNoe9urq3/r39LtDxU3D7PGfXYYszmz50Jk8ruAGW8WN7XKkv3i/fxjv8JOc
6EYDMKJAnYkKqLLhCQddX/Oof2udg5BacVWPpvhX6a1NSEc2H6cDupfwZEWkVhMi
bCC3JcNmjFa8N7ow1/5VQiYVTjpxfV7GY1GRe7vMvBucdQKH3tUG5PYXKXytXw/j
KDLaECiYVT89KbApkI0zhy7I5g3LRq0Rs5fmYLCjVebbuAL1W5CJHFJeFOgMKvnO
QSl7MfHkTnzTzUqwkwXjgNMGsTosV4UloL9gXVF6GQKBgQD5fI771WETkpaKjWBe
6XUVSS98IOAPbTGpb8CIhSjzCuztNAJ+0ey1zklQHonMFbdmcWTkTJoF3ECqAos9
vxB4ROg+TdqGDcRrXa7Twtmhv66QvYxttkaK3CqoLX8CCTnjgXBCijo6sCpo6H1T
+y55bBDpxZjNFT5BV3+YPBfWQwKBgQDQyNt+saTqJqxGYV7zWQtOqKORRHAjaJpy
m5035pky5wORsaxQY8HxbsTIQp9jBSw3SQHLHN/NAXDl2k7VAw/axMc+lj9eW+3z
2Hv5LVgj37jnJYEpYwehvtR0B4jZnXLyLwShoBdRPkGlC5fs9+oWjQZoDwMLZfTg
eZVOJm6SfQKBgQDfxYcB/kuKIKsCLvhHaSJpKzF6JoqRi6FFlkScrsMh66TCxSmP
0n58O0Cqqhlyge/z5LVXyBVGOF2Pn6SAh4UgOr4MVAwyvNp2aprKuTQ2zhSnIjx4
k0sGdZ+VJOmMS/YuRwUHya+cwDHp0s3Gq77tja5F38PD/s/OD8sUIqJGvQKBgBfI
6ghy4GC0ayfRa+m5GSqq14dzDntaLU4lIDIAGS/NVYDBhunZk3yXq99Mh6/WJQVf
Uc77yRsnsN7ekeB+as33YONmZm2vd1oyLV1jpwjfMcdTZHV8jKAGh1l4ikSQRUoF
xTdMb5uXxg6xVWtvisFq63HrU+N2iAESmMnAYxRZAoGAVEFJRRjPrSIUTCCKRiTE
br+cHqy6S5iYRxGl9riKySBKeU16fqUACIvUqmqlx4Secj3/Hn/VzYEzkxcSPwGi
qMgdS0R+tacca7NopUYaaluneKYdS++DNlT/m+KVHqLynQr54z1qBlThg9KGrpmM
LGZkXtQpx6sX7v3Kq56PkNk=
-----END PRIVATE KEY-----)";

  const std::string TEST_PUBLIC_CERT = R"(-----BEGIN CERTIFICATE-----
MIIC6zCCAdOgAwIBAgIBATANBgkqhkiG9w0BAQsFADA5MQswCQYDVQQGEwJJVDEW
MBQGA1UECgwNR2FtZXNPbldoYWxlczESMBAGA1UEAwwJbG9jYWxob3N0MB4XDTIy
MDQwOTA5MTYwNVoXDTQyMDQwNDA5MTYwNVowOTELMAkGA1UEBhMCSVQxFjAUBgNV
BAoMDUdhbWVzT25XaGFsZXMxEjAQBgNVBAMMCWxvY2FsaG9zdDCCASIwDQYJKoZI
hvcNAQEBBQADggEPADCCAQoCggEBAMt482VY3ToUuUy6NbMhfxQgI7tJZ8fkNeVp
9WOnHCL9YKR07oXGLGpE0a7vXAy8lcVsOU1Hx+pfbGj56rXsne4Uqf6p2OY/cvfx
uSrGGgn+cKteR4bIJND4Nq6DrdlhIl5bYyZ/4sBHn+L99Zh9elKVtx/lclA8Ra8Q
2kupa7405TnR0lcgRVilRdHHb7HhlvCQfu1Umb3gv4I5TKIkpA/JaBTZoWzIkbAc
V9499JSl9gepsdlX8guljn1UlqKsHAT31vH+YG8wjtqEGYlNIO4N98lw8OEUXmRl
rRSRA+s++FdxBpJG2Lu/RWicRCPylNKcZiv2S1YqT3bDEPKf1LcCAwEAATANBgkq
hkiG9w0BAQsFAAOCAQEAqPBqzvDjl89pZMll3Ge8RS7HeDuzgocrhOcT2jnk4ag7
/TROZuISjDp6+SnL3gPEt7E2OcFAczTg3l/wbT5PFb6vM96saLm4EP0zmLfK1FnM
JDRahKutP9rx6RO5OHqsUB+b4jA4W0L9UnXUoLKbjig501AUix0p52FBxu+HJ90r
HlLs3Vo6nj4Z/PZXrzaz8dtQ/KJMpd/g/9xlo6BKAnRk5SI8KLhO4hW6zG0QA56j
X4wnh1bwdiidqpcgyuKossLOPxbS786WmsesaAWPnpoY6M8aija+ALwNNuWWmyMg
9SVDV76xJzM36Uq7Kg3QJYTlY04WmPIdJHkCtXWf9g==
-----END CERTIFICATE-----)";

  class ConfigHttpTest: public testing::Test {
  protected:
    std::unique_ptr<SimpleWeb::Server<SimpleWeb::HTTPS>> server;
    std::unique_ptr<SimpleWeb::Client<SimpleWeb::HTTPS>> client;
    std::thread server_thread;
    unsigned short port = 0;

    std::string saved_username;
    std::string saved_password;
    std::string saved_salt;
    std::string saved_credentials_file;
    net::net_e saved_origin = net::PC;
    bool saved_clipboard_sync = false;
    std::filesystem::path test_dir;
    std::filesystem::path cert_file;
    std::filesystem::path key_file;

    void SetUp() override {
      saved_username = config::sunshine.username;
      saved_password = config::sunshine.password;
      saved_salt = config::sunshine.salt;
      saved_credentials_file = config::sunshine.credentials_file;
      saved_origin = http::origin_web_ui_allowed;
      saved_clipboard_sync = config::input.clipboard_sync;

      config::sunshine.username = "testuser";
      config::sunshine.salt = "testsalt";
      config::sunshine.password = util::hex(crypto::hash("testpass" + config::sunshine.salt)).to_string();
      http::origin_web_ui_allowed = net::PC;

      test_dir = std::filesystem::temp_directory_path() / "mizar_test_confighttp";
      std::filesystem::create_directories(test_dir);
      config::sunshine.credentials_file = (test_dir / "sunshine_state.json").string();
      confighttp::clear_web_sessions();
      confighttp::reset_login_rate_limits();

      cert_file = test_dir / "test_cert.pem";
      key_file = test_dir / "test_key.pem";
      {
        std::ofstream cert_out(cert_file);
        cert_out << TEST_PUBLIC_CERT;
      }
      {
        std::ofstream key_out(key_file);
        key_out << TEST_PRIVATE_KEY;
      }

      server = std::make_unique<SimpleWeb::Server<SimpleWeb::HTTPS>>(cert_file.string(), key_file.string());
      server->config.port = 0;
      server->config.reuse_address = true;
      server->config.timeout_request = 5;
      server->config.timeout_content = 30;
      server->config.max_request_streambuf_size = web_files::MAX_CHUNK_SIZE + 64 * 1024;
      confighttp::register_routes(*server);

      server_thread = std::thread([this]() {
        server->start([this](const unsigned short assigned_port) {
          port = assigned_port;
        });
      });

      for (int i = 0; i < 100 && port == 0; ++i) {
        std::this_thread::sleep_for(std::chrono::milliseconds(10));
      }
      ASSERT_NE(port, 0) << "Server failed to start";

      client = std::make_unique<SimpleWeb::Client<SimpleWeb::HTTPS>>(std::format("localhost:{}", port), false);
      client->config.timeout = 5;
    }

    void TearDown() override {
      if (server) {
        server->stop();
      }
      if (server_thread.joinable()) {
        server_thread.join();
      }
      confighttp::clear_web_sessions();
      confighttp::reset_login_rate_limits();
      config::sunshine.username = saved_username;
      config::sunshine.password = saved_password;
      config::sunshine.salt = saved_salt;
      config::sunshine.credentials_file = saved_credentials_file;
      http::origin_web_ui_allowed = saved_origin;
      // Saving the configuration starts the live clipboard worker when sync is on.
      clipboard::stop();
      config::input.clipboard_sync = saved_clipboard_sync;

      std::error_code ec;
      std::filesystem::remove_all(test_dir, ec);
    }

    static std::string create_auth_header(const std::string &username, const std::string &password) {
      return "Basic " + SimpleWeb::Crypto::Base64::encode(username + ":" + password);
    }

    SimpleWeb::CaseInsensitiveMultimap authenticated_json_headers() {
      SimpleWeb::CaseInsensitiveMultimap headers;
      headers.emplace("Authorization", create_auth_header("testuser", "testpass"));
      headers.emplace("Content-Type", "application/json");
      return headers;
    }

    class ScopedSaveAppAppsFile {
    public:
      explicit ScopedSaveAppAppsFile(std::string_view subdir):
          test_dir(std::filesystem::temp_directory_path() / "mizar_test_confighttp_apps" / subdir) {
        std::filesystem::create_directories(test_dir);
        config::stream.file_apps = (test_dir / "apps.json").string();
      }

      ScopedSaveAppAppsFile(const ScopedSaveAppAppsFile &) = delete;
      ScopedSaveAppAppsFile &operator=(const ScopedSaveAppAppsFile &) = delete;

      ~ScopedSaveAppAppsFile() noexcept {
        try {
          config::stream.file_apps = previous_file_apps;
          proc::proc = std::move(previous_proc);
          std::error_code ec;
          std::filesystem::remove_all(test_dir, ec);
        } catch (...) {
          ADD_FAILURE() << "Failed to restore apps.json path or process manager state";
        }
      }

      std::filesystem::path test_dir;
      std::string previous_file_apps {config::stream.file_apps};
      proc::proc_t previous_proc {std::move(proc::proc)};
    };
  };
}  // namespace

TEST_F(ConfigHttpTest, SessionHistoryUsesHostClockAndExpiresWithoutTouchingPairingState) {
  using json = nlohmann::json;
  const auto prior = config::sunshine.config_file;
  auto restore = util::fail_guard([&]() { config::sunshine.config_file = prior; });
  config::sunshine.config_file = (test_dir / "mizar.conf").string();
  const auto history = test_dir / "session-history.json";
  const auto headers = authenticated_json_headers();
  const auto read = [&]() { return json::parse(client->request("GET", "/api/history", "", headers)->content.string()); };
  const auto save = [&](const std::string &body) { return client->request("POST", "/api/history", body, headers); };
  EXPECT_EQ(read().at("retentionDays"), 7);
  EXPECT_FALSE(std::filesystem::exists(history));
  for (const auto *bad : {"{}", R"({"enabled":true,"retentionDays":0})", R"({"enabled":false,"retentionDays":91})",
                          R"({"enabled":"yes","retentionDays":1})", R"({"enabled":true,"retentionDays":1.5})"}) {
    EXPECT_EQ(save(bad)->status_code, "400 Bad Request");
  }
  const auto now = std::chrono::duration_cast<std::chrono::milliseconds>(std::chrono::system_clock::now().time_since_epoch()).count();
  session_history::record_t row {"older", "device", "Mac", "moonlight", now - 2 * 86400000, 2000, 1920, 1080, 5000000,
                                 session_history::end_reason::timeout};
  session_history::record(row);
  row.id = "latest";
  row.started_ms = now - 2000;
  session_history::record(row);
  ASSERT_TRUE(std::filesystem::exists(history));
  using perms = std::filesystem::perms;
  EXPECT_EQ(std::filesystem::status(history).permissions() & (perms::group_all | perms::others_all), perms::none);
  const auto entries = read().at("entries");
  ASSERT_EQ(entries.size(), 2u);
  EXPECT_EQ(entries[0]["id"], "latest");
  EXPECT_EQ(entries[0]["averageKbps"], 20000);
  EXPECT_EQ(entries[0]["endedAt"], now);
  EXPECT_EQ(entries[0]["reason"], "timeout");
  EXPECT_EQ(save(R"({"enabled":true,"retentionDays":1})")->status_code, "200 OK");
  ASSERT_EQ(read().at("entries").size(), 1u);
  EXPECT_EQ(save(R"({"enabled":false,"retentionDays":7})")->status_code, "200 OK");
  session_history::record(row);
  EXPECT_TRUE(read().at("entries").empty());
  EXPECT_FALSE(read().at("enabled").get<bool>());
  EXPECT_EQ(save(R"({"enabled":true,"retentionDays":7})")->status_code, "200 OK");
  session_history::record(row);
  EXPECT_TRUE(read().at("entries").empty());
  std::ofstream(history) << "damaged";
  EXPECT_EQ(client->request("GET", "/api/history", "", headers)->status_code, "500 Internal Server Error");
  session_history::record(row);
  EXPECT_EQ(std::filesystem::file_size(history), 7u);
}

#ifdef __APPLE__
TEST_F(ConfigHttpTest, InstalledAppsHaveIconsAndOtherFilesDoNot) {
  const auto headers = authenticated_json_headers();
  const auto get = [&](const std::string &path) { return client->request("GET", path, "", headers); };
  EXPECT_NE(client->request("GET", "/api/apps/installed")->status_code, "200 OK");
  EXPECT_NE(client->request("GET", "/api/apps/installed/icon?path=/System/Applications/Calculator.app")->status_code, "200 OK");

  const auto apps = nlohmann::json::parse(get("/api/apps/installed")->content.string()).at("apps");
  const auto calculator = std::find_if(apps.begin(), apps.end(), [](const auto &app) {
    return app.at("path") == "/System/Applications/Calculator.app";
  });
  ASSERT_NE(calculator, apps.end());
  EXPECT_TRUE(calculator->at("system").template get<bool>());
  EXPECT_FALSE(calculator->at("name").template get<std::string>().empty());

  const auto icon = get("/api/apps/installed/icon?path=/System/Applications/Calculator.app");
  EXPECT_EQ(icon->status_code, "200 OK");
  EXPECT_EQ(icon->content.string().substr(1, 3), "PNG");
  for (const auto *other : {"", "?path=", "?path=/etc/hosts", "?path=/System/Applications/Missing.app", "?path=/Applications/../System/Applications/Calculator.app",
                            "?path=/System/Library/CoreServices/Finder.app"}) {
    EXPECT_EQ(get(std::string("/api/apps/installed/icon") + other)->status_code, "404 Not Found") << other;
  }
}
#endif

TEST_F(ConfigHttpTest, TestLaunchAndRestartUseOnlyTheSelectedDesktopEntry) {
  // No command, global preparation, capture or display configuration.
  ScopedSaveAppAppsFile apps_file("test_desktop");
  std::ofstream(config::stream.file_apps) << R"({"env":{},"apps":[{"name":"Desktop","exclude-global-prep-cmd":true}]})";
  proc::refresh(config::stream.file_apps);
  auto stop = util::fail_guard([]() { proc::proc.terminate(); });
  auto headers = authenticated_json_headers();
  const auto list = client->request("GET", "/api/apps", "", headers);
  const auto tag = list->header.find("ETag");
  ASSERT_NE(tag, list->header.end());
  headers.emplace("If-Match", tag->second);
  const auto id = nlohmann::json::parse(list->content.string()).at("appIds").at(0).get<std::string>();
  const auto launch = [&](bool restart) {
    const auto body = nlohmann::json {{"index", 0}, {"id", id}, {"restart", restart}};
    return client->request("POST", "/api/apps/launch", body.dump(), headers)->status_code;
  };
  ASSERT_EQ(launch(false), "200 OK");
  EXPECT_EQ(std::to_string(proc::proc.running()), id);
  EXPECT_EQ(launch(false), "409 Conflict");
  EXPECT_EQ(launch(true), "200 OK");
  const auto status = nlohmann::json::parse(client->request("GET", "/api/status", "", headers)->content.string());
  EXPECT_EQ(status.at("runningAppId"), id);
  EXPECT_EQ(status.at("runningAppName"), "Desktop");
  EXPECT_TRUE(status.at("activeSessions").empty());
}

TEST_F(ConfigHttpTest, AppOrderingRequiresCurrentCatalogAndValidPermutation) {
  ScopedSaveAppAppsFile apps_file("app_order");
  std::ofstream(config::stream.file_apps) << R"({"env":{},"apps":[{"name":"A"},{"name":"Z"}]})";
  proc::refresh(config::stream.file_apps);
  auto headers = authenticated_json_headers();
  const auto list = client->request("GET", "/api/apps", "", headers);
  const auto tag = list->header.find("ETag");
  ASSERT_NE(tag, list->header.end());
  const auto ids = nlohmann::json::parse(list->content.string()).at("appIds");
  ASSERT_EQ(ids.size(), 2u);
  const auto order = R"({"order":[1,0]})";
  EXPECT_EQ(client->request("POST", "/api/apps/reorder", order, headers)->status_code, "400 Bad Request");
  headers.emplace("If-Match", tag->second);
  for (const auto *bad : {R"({"order":[0,0]})", R"({"order":[1]})", R"({"order":[2,0]})"}) {
    EXPECT_EQ(client->request("POST", "/api/apps/reorder", bad, headers)->status_code, "400 Bad Request");
  }
  EXPECT_EQ(client->request("POST", "/api/apps/launch", R"({"index":0,"id":"invalid","restart":false})", headers)->status_code, "400 Bad Request");
  const auto restart = nlohmann::json {{"index", 0}, {"id", ids[0]}, {"restart", true}}.dump();
  EXPECT_EQ(client->request("POST", "/api/apps/launch", restart, headers)->status_code, "409 Conflict");
  EXPECT_EQ(client->request("POST", "/api/apps/close", R"({"id":"stale"})", headers)->status_code, "409 Conflict");
  EXPECT_EQ(client->request("POST", "/api/apps/reorder", order, headers)->status_code, "200 OK");
  EXPECT_EQ(proc::proc.get_apps().front().name, "Z");
  EXPECT_EQ(client->request("POST", "/api/apps/reorder", order, headers)->status_code, "412 Precondition Failed");
}

TEST_F(ConfigHttpTest, AppEditsRejectStaleVersionsAndKeepExistingSnapshots) {
  ScopedSaveAppAppsFile apps_file("stale_app_edits");
  std::ofstream(config::stream.file_apps) << R"({"env":{},"apps":[{"name":"Desktop"}]})";
  proc::refresh(config::stream.file_apps);
  const auto before = proc::proc.get_apps();
  auto headers = authenticated_json_headers();
  const auto listing = client->request("GET", "/api/apps", "", headers);
  const auto tag = listing->header.find("ETag");
  ASSERT_NE(tag, listing->header.end());
  headers.emplace("If-Match", tag->second);
  const auto added = client->request("POST", "/api/apps", R"({"index":-1,"name":"Another"})", headers);
  ASSERT_EQ(added->status_code, "200 OK");
  const auto stale = client->request("DELETE", "/api/apps/0", "", headers);
  EXPECT_EQ(stale->status_code, "412 Precondition Failed");
  ASSERT_EQ(before.size(), 1u);
  EXPECT_EQ(before.front().name, "Desktop");
  EXPECT_EQ(proc::proc.get_apps().size(), 2u);
}

TEST_F(ConfigHttpTest, SaveAppNormalizesOptionalImagePath) {
  using json = nlohmann::json;
  ScopedSaveAppAppsFile apps_file("save_app_image_path");
  const auto headers = authenticated_json_headers();

  const std::array<std::pair<json, std::string>, 7> cases {{
    {json::object(), ""},
    {json {{"image-path", nullptr}}, ""},
    {json {{"image-path", 42}}, ""},
    {json {{"image-path", ""}}, ""},
    {json {{"image-path", " \t "}}, ""},
    {json {{"image-path", "  /covers/cover.png  "}}, "/covers/cover.png"},
    {json {{"image-path", "/covers/cover.png"}}, "/covers/cover.png"},
  }};

  for (const auto &[fields, expected_path] : cases) {
    for (const int index : {-1, 0}) {
      SCOPED_TRACE(fields.dump() + " index=" + std::to_string(index));
      json initial {{"env", json::object()}, {"apps", json::array()}};
      if (index == 0) {
        initial["apps"].push_back({{"name", "Before"}, {"image-path", "old.png"}});
      }
      {
        std::ofstream file(config::stream.file_apps);
        file << initial.dump();
      }

      json input = fields;
      input["name"] = "Image test";
      input["index"] = index;
      const auto response = client->request("POST", "/api/apps", input.dump(), headers);
      ASSERT_EQ(response->status_code, "200 OK");
      EXPECT_TRUE(json::parse(response->content.string()).at("status").get<bool>());

      std::ifstream file(config::stream.file_apps);
      const auto saved = json::parse(file);
      json expected {{"name", "Image test"}};
      if (!expected_path.empty()) {
        expected["image-path"] = expected_path;
      }
      EXPECT_EQ(saved.at("apps"), json::array({expected}));
      EXPECT_EQ(saved.at("env"), initial.at("env"));
    }
  }
}

TEST_F(ConfigHttpTest, SaveAppOmitsNullOptionalFieldsAndPreservesConfiguredValues) {
  using json = nlohmann::json;
  ScopedSaveAppAppsFile apps_file("save_app_optional_fields");
  {
    std::ofstream file(config::stream.file_apps);
    file << json {{"env", json::object()}, {"apps", json::array()}}.dump();
  }
  const auto headers = authenticated_json_headers();

  json null_fields {
    {"name", "Null optional"},
    {"index", -1},
    {"prep-cmd", nullptr},
    {"detached", nullptr},
    {"exclude-global-prep-cmd", nullptr},
    {"elevated", nullptr},
    {"auto-detach", nullptr},
    {"wait-all", nullptr},
    {"exit-timeout", nullptr},
    {"cmd", nullptr},
    {"output", nullptr},
    {"working-dir", nullptr},
    {"image-path", nullptr},
  };
  auto null_response = client->request("POST", "/api/apps", null_fields.dump(), headers);
  ASSERT_EQ(null_response->status_code, "200 OK");
  {
    std::ifstream file(config::stream.file_apps);
    const auto saved = json::parse(file);
    ASSERT_EQ(saved.at("apps").size(), 1U);
    EXPECT_EQ(saved.at("apps").at(0), (json {{"name", "Null optional"}}));
  }

  json configured {
    {"name", "Configured"},
    {"index", -1},
    {"prep-cmd", json::array({json {{"do", "prepare"}, {"undo", "restore"}, {"elevated", false}}})},
    {"detached", json::array({"background"})},
    {"exclude-global-prep-cmd", false},
    {"elevated", false},
    {"auto-detach", false},
    {"wait-all", false},
    {"exit-timeout", 0},
    {"cmd", "launch --argument"},
    {"output", "/logs/app.log"},
    {"working-dir", "/apps"},
    {"image-path", "/covers/cover.png"},
  };
  auto configured_response = client->request("POST", "/api/apps", configured.dump(), headers);
  ASSERT_EQ(configured_response->status_code, "200 OK");
  {
    std::ifstream file(config::stream.file_apps);
    const auto saved = json::parse(file);
    ASSERT_EQ(saved.at("apps").size(), 2U);
    json expected = configured;
    expected.erase("index");
    EXPECT_EQ(saved.at("apps").at(0).at("name"), "Null optional");
    EXPECT_EQ(saved.at("apps").at(1), expected);
  }

  json nested_null_prep {
    {"name", "Prep null members"},
    {"index", -1},
    {"prep-cmd", json::array({json {{"do", "prepare"}, {"undo", nullptr}, {"elevated", nullptr}}})},
  };
  auto nested_response = client->request("POST", "/api/apps", nested_null_prep.dump(), headers);
  ASSERT_EQ(nested_response->status_code, "200 OK");
  {
    std::ifstream file(config::stream.file_apps);
    const auto saved = json::parse(file);
    ASSERT_EQ(saved.at("apps").size(), 3U);
    const auto &app = saved.at("apps").at(2);
    ASSERT_TRUE(app.contains("prep-cmd"));
    ASSERT_EQ(app.at("prep-cmd").size(), 1U);
    EXPECT_EQ(app.at("prep-cmd").at(0), (json {{"do", "prepare"}}));
    EXPECT_FALSE(app.at("prep-cmd").at(0).contains("undo"));
    EXPECT_FALSE(app.at("prep-cmd").at(0).contains("elevated"));
  }
}

TEST_F(ConfigHttpTest, AuthPrecedesContentTypeAndHandlesMalformedAuthorizationHeader) {
  // Unauthenticated POST with wrong/missing Content-Type must return 401 (not 400).
  {
    const auto resp = client->request("POST", "/api/config", "{}");
    EXPECT_EQ(resp->status_code, "401 Unauthorized");
  }
  {
    const auto resp = client->request("POST", "/api/files/upload/init", "{}");
    EXPECT_EQ(resp->status_code, "401 Unauthorized");
  }
  // /play/ trailing slash redirect requires authentication.
  {
    const auto resp = client->request("GET", "/play/");
    EXPECT_EQ(resp->status_code, "401 Unauthorized");
  }
  // Short / non-Basic Authorization headers must safely return 401 without throwing.
  {
    SimpleWeb::CaseInsensitiveMultimap headers;
    headers.emplace("Authorization", "x");
    const auto resp = client->request("GET", "/api/files/list", "", headers);
    EXPECT_EQ(resp->status_code, "401 Unauthorized");
  }
  {
    SimpleWeb::CaseInsensitiveMultimap headers;
    headers.emplace("Authorization", "Bearer invalidtoken");
    const auto resp = client->request("GET", "/api/files/list", "", headers);
    EXPECT_EQ(resp->status_code, "401 Unauthorized");
  }
}

TEST_F(ConfigHttpTest, FileTransferEndpointsEnforceSameOriginAndRejectDuplicateHeaders) {
  const std::string same_origin = std::format("https://localhost:{}", port);

  // Cross-origin Origin rejected on GET /api/files/list and GET /api/files/download
  {
    SimpleWeb::CaseInsensitiveMultimap headers;
    headers.emplace("Authorization", create_auth_header("testuser", "testpass"));
    headers.emplace("Origin", "https://evil.example:47990");
    const auto resp = client->request("GET", "/api/files/list", "", headers);
    EXPECT_EQ(resp->status_code, "403 Forbidden");
  }
  {
    SimpleWeb::CaseInsensitiveMultimap headers;
    headers.emplace("Authorization", create_auth_header("testuser", "testpass"));
    headers.emplace("Sec-Fetch-Site", "cross-site");
    const auto resp = client->request("GET", "/api/files/download?path=Downloads/any.txt", "", headers);
    EXPECT_EQ(resp->status_code, "403 Forbidden");
  }
  // Duplicate Origin or Sec-Fetch-Site headers rejected
  {
    SimpleWeb::CaseInsensitiveMultimap headers;
    headers.emplace("Authorization", create_auth_header("testuser", "testpass"));
    headers.emplace("Origin", same_origin);
    headers.emplace("Origin", "https://evil.example:47990");
    const auto resp = client->request("GET", "/api/files/list", "", headers);
    EXPECT_EQ(resp->status_code, "403 Forbidden");
  }
  {
    SimpleWeb::CaseInsensitiveMultimap headers;
    headers.emplace("Authorization", create_auth_header("testuser", "testpass"));
    headers.emplace("Sec-Fetch-Site", "same-origin");
    headers.emplace("Sec-Fetch-Site", "cross-site");
    const auto resp = client->request("GET", "/api/files/list", "", headers);
    EXPECT_EQ(resp->status_code, "403 Forbidden");
  }
  // Cross-origin POST /api/files/config rejected
  {
    auto headers = authenticated_json_headers();
    headers.emplace("Origin", "https://evil.example");
    const auto resp = client->request("POST", "/api/files/config", R"({"defaultDir":""})", headers);
    EXPECT_EQ(resp->status_code, "403 Forbidden");
  }
}

TEST_F(ConfigHttpTest, ConfigMasksTurnSecretsPreservesOnSentinelAndRejectsInjection) {
  using json = nlohmann::json;

  const std::string saved_config_file = config::sunshine.config_file;
  const std::string saved_ft_dir = config::stream.web_file_transfer_dir;
  const auto tmp_conf = test_dir / "sunshine_mask_test.conf";
  config::sunshine.config_file = tmp_conf.string();
  config::stream.web_file_transfer_dir.clear();
  auto restore_cfg = util::fail_guard([&]() {
    config::sunshine.config_file = saved_config_file;
    config::stream.web_file_transfer_dir = saved_ft_dir;
  });

  const auto headers = authenticated_json_headers();

  // Save secrets via POST /api/config
  {
    json payload {
      {"sunshine_name", "MyMizar"},
      {"webrtc_turn_secret", "top-secret-hmac"},
      {"webrtc_turn_password", "static-turn-pw"},
    };
    const auto resp = client->request("POST", "/api/config", payload.dump(), headers);
    ASSERT_EQ(resp->status_code, "200 OK");
  }

  // GET /api/config must mask both secrets
  {
    SimpleWeb::CaseInsensitiveMultimap auth_only;
    auth_only.emplace("Authorization", create_auth_header("testuser", "testpass"));
    const auto resp = client->request("GET", "/api/config", "", auth_only);
    ASSERT_EQ(resp->status_code, "200 OK");
    const auto body = json::parse(resp->content.string());
    EXPECT_EQ(body.at("sunshine_name").get<std::string>(), "MyMizar");
    EXPECT_EQ(body.at("webrtc_turn_secret").get<std::string>(), "********");
    EXPECT_EQ(body.at("webrtc_turn_password").get<std::string>(), "********");
  }

  // Re-posting masked sentinel must preserve the real secrets on disk
  {
    json payload {
      {"sunshine_name", "MyMizar2"},
      {"webrtc_turn_secret", "********"},
      {"webrtc_turn_password", "********"},
    };
    const auto resp = client->request("POST", "/api/config", payload.dump(), headers);
    ASSERT_EQ(resp->status_code, "200 OK");

    std::ifstream ifs(tmp_conf);
    const std::string raw((std::istreambuf_iterator<char>(ifs)), std::istreambuf_iterator<char>());
    const auto parsed = config::parse_config(raw);
    EXPECT_EQ(parsed.at("sunshine_name"), "MyMizar2");
    EXPECT_EQ(parsed.at("webrtc_turn_secret"), "top-secret-hmac");
    EXPECT_EQ(parsed.at("webrtc_turn_password"), "static-turn-pw");
  }

  // Omitting secret clears it
  {
    json payload {
      {"sunshine_name", "MyMizar3"},
    };
    const auto resp = client->request("POST", "/api/config", payload.dump(), headers);
    ASSERT_EQ(resp->status_code, "200 OK");

    std::ifstream ifs(tmp_conf);
    const std::string raw((std::istreambuf_iterator<char>(ifs)), std::istreambuf_iterator<char>());
    const auto parsed = config::parse_config(raw);
    EXPECT_EQ(parsed.find("webrtc_turn_secret"), parsed.end());
    EXPECT_EQ(parsed.find("webrtc_turn_password"), parsed.end());
  }

  // Reject newline & comment line injection without modifying config file
  {
    json bad_nl {{"sunshine_name", "Good\norigin_web_ui_allowed = wan"}};
    const auto resp = client->request("POST", "/api/config", bad_nl.dump(), headers);
    EXPECT_EQ(resp->status_code, "400 Bad Request");
  }
  {
    json bad_hash {{"sunshine_name", "Good #injected"}};
    const auto resp = client->request("POST", "/api/config", bad_hash.dump(), headers);
    EXPECT_EQ(resp->status_code, "400 Bad Request");
  }
  // Reject invalid web_file_transfer_dir before writing to sunshine.conf
  {
    json bad_dir {{"sunshine_name", "ShouldNotSave"}, {"web_file_transfer_dir", "~/.ssh"}};
    const auto resp = client->request("POST", "/api/config", bad_dir.dump(), headers);
    EXPECT_EQ(resp->status_code, "400 Bad Request");

    std::ifstream ifs(tmp_conf);
    const std::string raw((std::istreambuf_iterator<char>(ifs)), std::istreambuf_iterator<char>());
    const auto parsed = config::parse_config(raw);
    EXPECT_EQ(parsed.at("sunshine_name"), "MyMizar3");
    EXPECT_EQ(parsed.find("web_file_transfer_dir"), parsed.end());
  }
}

TEST_F(ConfigHttpTest, FileTransferHttpUploadOffsetValidationDownloadAndConfigInjection) {
  using json = nlohmann::json;

  const std::string same_origin = std::format("https://localhost:{}", port);
  const auto &ft_root = web_files::default_service().root_dir();
  const auto subdir_rel = std::format("Downloads/mizar_confighttp_test_{}", port);
  const auto subdir_full = ft_root / subdir_rel;
  std::filesystem::create_directories(subdir_full);

  const std::string saved_config_file = config::sunshine.config_file;
  const std::string saved_ft_dir = config::stream.web_file_transfer_dir;
  const auto tmp_conf = test_dir / "sunshine_ft_test.conf";
  config::sunshine.config_file = tmp_conf.string();

  auto cleanup_guard = util::fail_guard([&]() {
    config::sunshine.config_file = saved_config_file;
    config::stream.web_file_transfer_dir = saved_ft_dir;
    std::error_code ec;
    std::filesystem::remove_all(subdir_full, ec);
  });

  auto json_headers = authenticated_json_headers();
  json_headers.emplace("Origin", same_origin);
  json_headers.emplace("Sec-Fetch-Site", "same-origin");

  // Reject newline injection in POST /api/files/config
  {
    json bad_req {{"defaultDir", subdir_rel + "\norigin_web_ui_allowed = wan"}};
    const auto resp = client->request("POST", "/api/files/config", bad_req.dump(), json_headers);
    EXPECT_EQ(resp->status_code, "400 Bad Request");
  }

  // Upload init -> reject negative offset -> upload chunk -> finish -> download via HTTP
  const std::string payload = "Hello secure streaming download!";
  std::string upload_id;
  {
    json init_req {
      {"dir", subdir_rel},
      {"filename", "report.txt"},
      {"size", payload.size()},
    };
    const auto resp = client->request("POST", "/api/files/upload/init", init_req.dump(), json_headers);
    ASSERT_EQ(resp->status_code, "200 OK");
    upload_id = json::parse(resp->content.string()).at("uploadId").get<std::string>();
    ASSERT_FALSE(upload_id.empty());
  }

  SimpleWeb::CaseInsensitiveMultimap bin_headers;
  bin_headers.emplace("Authorization", create_auth_header("testuser", "testpass"));
  bin_headers.emplace("Content-Type", "application/octet-stream");
  bin_headers.emplace("Origin", same_origin);
  bin_headers.emplace("Sec-Fetch-Site", "same-origin");

  // Negative offset must return 400 (must not wrap around in stoull)
  {
    const auto resp = client->request(
      "POST",
      std::format("/api/files/upload/chunk?uploadId={}&offset=-1", upload_id),
      "x",
      bin_headers
    );
    EXPECT_EQ(resp->status_code, "400 Bad Request");
  }

  // Valid chunk write
  {
    const auto resp = client->request(
      "POST",
      std::format("/api/files/upload/chunk?uploadId={}&offset=0", upload_id),
      payload,
      bin_headers
    );
    ASSERT_EQ(resp->status_code, "200 OK");
  }

  // Finish upload
  std::string uploaded_rel;
  {
    json fin_req {{"uploadId", upload_id}};
    const auto resp = client->request("POST", "/api/files/upload/finish", fin_req.dump(), json_headers);
    ASSERT_EQ(resp->status_code, "200 OK");
    const auto body = json::parse(resp->content.string());
    uploaded_rel = body.at("relPath").get<std::string>();
  }

  // Download file via fd-backed streaming endpoint
  {
    SimpleWeb::CaseInsensitiveMultimap dl_headers;
    dl_headers.emplace("Authorization", create_auth_header("testuser", "testpass"));
    dl_headers.emplace("Origin", same_origin);
    dl_headers.emplace("Sec-Fetch-Site", "same-origin");
    const auto resp = client->request(
      "GET",
      "/api/files/download?path=" + SimpleWeb::Percent::encode(uploaded_rel),
      "",
      dl_headers
    );
    ASSERT_EQ(resp->status_code, "200 OK");
    EXPECT_EQ(resp->content.string(), payload);
    auto nosniff = resp->header.find("X-Content-Type-Options");
    ASSERT_NE(nosniff, resp->header.end());
    EXPECT_EQ(nosniff->second, "nosniff");
    auto cd = resp->header.find("Content-Disposition");
    ASSERT_NE(cd, resp->header.end());
    EXPECT_NE(cd->second.find("attachment;"), std::string::npos);
  }
}

TEST_F(ConfigHttpTest, ExplicitEmptyUploadDirectoryResetsWhileOmissionPreserves) {
  const auto original = config::sunshine.config_file;
  const auto dir = config::stream.web_file_transfer_dir;
  const auto bitrate = config::host_max_bitrate_kbps();
  auto restore = util::fail_guard([&] {
    config::sunshine.config_file = original;
    config::stream.web_file_transfer_dir = dir;
    config::set_host_max_bitrate_kbps(bitrate);
  });
  const auto file = test_dir / "upload-dir.conf";
  config::sunshine.config_file = file.string();
  auto headers = authenticated_json_headers();
  headers.emplace("Origin", std::format("https://localhost:{}", port));
  const auto save = [&](const std::string &json) {
    return client->request("POST", "/api/config", json, headers)->status_code;
  };
  ASSERT_EQ(save(R"({"web_file_transfer_dir":"~/custom-uploads"})"), "200 OK");
  ASSERT_FALSE(config::stream.web_file_transfer_dir.empty());
  const auto custom = config::stream.web_file_transfer_dir;
  ASSERT_EQ(save("{}"), "200 OK");
  EXPECT_EQ(config::stream.web_file_transfer_dir, custom);
  ASSERT_EQ(save(R"({"web_file_transfer_dir":""})"), "200 OK");
  EXPECT_TRUE(config::stream.web_file_transfer_dir.empty());
  std::ifstream saved(file);
  EXPECT_EQ(saved.peek(), std::ifstream::traits_type::eof());
}

TEST_F(ConfigHttpTest, FailedConfigCommitLeavesLiveSettingsUnchanged) {
  const auto original = config::sunshine.config_file;
  const auto bitrate = config::host_max_bitrate_kbps();
  const auto dir = config::stream.web_file_transfer_dir;
  auto restore = util::fail_guard([&] {
    config::sunshine.config_file = original;
    config::set_host_max_bitrate_kbps(bitrate);
    config::stream.web_file_transfer_dir = dir;
  });
  // Renaming a regular file over an existing directory must fail.
  config::sunshine.config_file = test_dir.string();
  auto headers = authenticated_json_headers();
  headers.emplace("Origin", std::format("https://localhost:{}", port));
  const auto response = client->request("POST", "/api/config", R"({"max_bitrate":12345,"web_file_transfer_dir":"~/test-uploads"})", headers);
  EXPECT_EQ(response->status_code, "500 Internal Server Error");
  EXPECT_EQ(config::host_max_bitrate_kbps(), bitrate);
  EXPECT_EQ(config::stream.web_file_transfer_dir, dir);
}

TEST_F(ConfigHttpTest, SaveConfigHotUpdatesMaxBitrateForTrimmedOverflowAndFloatValues) {
  using nlohmann::json;
  const std::string saved_config_file = config::sunshine.config_file;
  const int saved_max_bitrate = config::host_max_bitrate_kbps();
  const auto tmp_conf = test_dir / "max_bitrate_hot.conf";
  config::sunshine.config_file = tmp_conf.string();
  config::set_host_max_bitrate_kbps(0);

  auto cleanup_guard = util::fail_guard([&]() {
    config::sunshine.config_file = saved_config_file;
    config::set_host_max_bitrate_kbps(saved_max_bitrate);
  });

  const std::string same_origin = std::format("https://localhost:{}", port);
  auto headers = authenticated_json_headers();
  headers.emplace("Origin", same_origin);
  headers.emplace("Sec-Fetch-Site", "same-origin");

  // Trimmed numeric string updates host_max_bitrate_kbps.
  {
    const auto resp = client->request("POST", "/api/config", json {{"max_bitrate", " 50000 "}}.dump(), headers);
    ASSERT_EQ(resp->status_code, "200 OK");
    EXPECT_EQ(config::host_max_bitrate_kbps(), 50000);
  }

  // Integer-valued JSON float updates host_max_bitrate_kbps.
  {
    const auto resp = client->request("POST", "/api/config", json {{"max_bitrate", 60000.0}}.dump(), headers);
    ASSERT_EQ(resp->status_code, "200 OK");
    EXPECT_EQ(config::host_max_bitrate_kbps(), 60000);
  }

  // Overflowing positive numeric string clamps to INT_MAX instead of dropping to 0.
  {
    const auto resp = client->request("POST", "/api/config", json {{"max_bitrate", "99999999999999999999999"}}.dump(), headers);
    ASSERT_EQ(resp->status_code, "200 OK");
    EXPECT_EQ(config::host_max_bitrate_kbps(), std::numeric_limits<int>::max());
  }

  // Zero resets ceiling to 0 (unlimited).
  {
    const auto resp = client->request("POST", "/api/config", json {{"max_bitrate", 0}}.dump(), headers);
    ASSERT_EQ(resp->status_code, "200 OK");
    EXPECT_EQ(config::host_max_bitrate_kbps(), 0);
  }
}

namespace {
  std::string extract_session_cookie_value(const SimpleWeb::CaseInsensitiveMultimap &headers) {
    const auto it = headers.find("set-cookie");
    if (it == headers.end()) {
      return {};
    }
    constexpr std::string_view prefix = "mizar_session=";
    const auto pos = it->second.find(prefix);
    if (pos == std::string::npos) {
      return {};
    }
    const auto start = pos + prefix.size();
    const auto end = it->second.find(';', start);
    return it->second.substr(start, end == std::string::npos ? std::string::npos : end - start);
  }
}  // namespace

TEST(WebBrowserClient, RecognizesCoarseBrowserHintsWithoutKeepingRawAgents) {
  const auto ipad = browser_client::describe("Mozilla/5.0 (Macintosh) Version/18.3 Mobile/15 Safari/506");
  EXPECT_EQ(ipad.label(), "iPadOS · Safari");
  EXPECT_EQ(ipad.major, "18");
  EXPECT_EQ(ipad.kind, "tablet");
  const auto phone = browser_client::describe("Mozilla/5.0 (iPhone) CriOS/131.0 Safari/605");
  EXPECT_EQ(phone.label(), "iOS · Chrome");
  EXPECT_EQ(phone.kind, "phone");
  const auto edge = browser_client::describe("Mozilla/5.0 (Windows NT 10.0) Chrome/129.0 Safari/537 Edg/130.1");
  EXPECT_EQ(edge.label(), "Windows · Edge");
  EXPECT_EQ(edge.major, "130");
  EXPECT_EQ(browser_client::describe("unknown").label(), "WebRTC");
}

TEST_F(ConfigHttpTest, LegacyBrowserGrantRetainsItsAliasAfterIdentification) {
  using json = nlohmann::json;
  const auto key = uuid_util::uuid_t::generate().string();
  SimpleWeb::CaseInsensitiveMultimap headers {
    {"Origin", std::format("https://localhost:{}", port)}, {"Content-Type", "application/json"},
    {"User-Agent", "Mozilla/5.0 (Windows NT 10.0) Chrome/131.3 Safari/537"}
  };
  const auto login = [&](const std::string &device, const std::string &name, const std::string &scope) {
    auto body = json {{"username", "testuser"}, {"password", "testpass"}, {"rememberMe", true}};
    body["browserKey"] = device;
    body["deviceName"] = name;
    body["scope"] = scope;
    return client->request("POST", "/api/login", body.dump(), headers);
  };
  const auto token = extract_session_cookie_value(login(key, "Original", "admin")->header);
  ASSERT_FALSE(token.empty());
  const auto path = confighttp::session_store_path();
  auto old = json::parse(std::ifstream(path));
  old["version"] = 1;
  old.erase("devices");
  ASSERT_EQ(old.at("sessions").size(), 1u);
  for (auto field : {"public_id", "device_id", "browser", "browser_version", "platform", "kind", "address", "last_active"}) {
    old["sessions"][0].erase(field);
  }
  old["sessions"][0]["expires_at"] = old["sessions"][0]["created_at"].get<std::int64_t>() + 3600;
  old["sessions"][0]["persistent"] = true;
  auto expired = old["sessions"][0];
  expired["expires_at"] = 1;
  old["sessions"].push_back(expired);
  std::ofstream(path) << old;
  confighttp::reload_web_sessions();
  headers.emplace("Cookie", "mizar_session=" + token);
  const auto list = [&]() {
    return json::parse(client->request("GET", "/api/clients/list", "", headers)->content.string()).at("browserSessions").at(0);
  };
  const auto id = list().at("deviceId");
  const auto migrated = json::parse(std::ifstream(path));
  EXPECT_EQ(migrated.at("version"), 3);
  ASSERT_EQ(migrated.at("sessions").size(), 1u);
  EXPECT_FALSE(migrated.at("sessions")[0].contains("expires_at"));
  EXPECT_FALSE(list().contains("expiresAt"));
  ASSERT_EQ(client->request("POST", "/api/auth/rename-browser", json{{"id", id}, {"name", "Desk"}}.dump(), headers)->status_code, "200 OK");
  confighttp::reload_web_sessions();
  headers.emplace("X-Mizar-Browser-ID", key);
  const auto refreshed = client->request("GET", "/api/auth/status", "", headers);
  ASSERT_EQ(refreshed->status_code, "200 OK");
  const auto cookie = refreshed->header.find("set-cookie");
  ASSERT_NE(cookie, refreshed->header.end());
  EXPECT_NE(cookie->second.find("Max-Age=34560000"), std::string::npos);
  EXPECT_TRUE(extract_session_cookie_value(refreshed->header) == token);
  confighttp::reload_web_sessions();
  const auto identified = list();
  EXPECT_EQ(identified.at("deviceId"), id);
  EXPECT_EQ(identified.at("alias"), "Desk");
  EXPECT_EQ(identified.at("platform"), "Windows");
  EXPECT_EQ(identified.at("browserVersion"), "131");
  EXPECT_TRUE(identified.at("current").get<bool>());
  EXPECT_EQ(identified.dump().find(key), std::string::npos);
}

TEST_F(ConfigHttpTest, BrowserDevicesKeepAliasesAndSeparateGrantsThroughReloadAndRevocation) {
  using json = nlohmann::json;
  const auto key = uuid_util::uuid_t::generate().string();
  const auto other = uuid_util::uuid_t::generate().string();
  SimpleWeb::CaseInsensitiveMultimap headers {
    {"Origin", std::format("https://localhost:{}", port)}, {"Content-Type", "application/json"},
    {"User-Agent", "Mozilla/5.0 (Windows NT 10.0) Chrome/131.3 Safari/537"}
  };
  const auto login = [&](const std::string &device, const std::string &name, const std::string &scope) {
    auto body = json {{"username", "testuser"}, {"password", "testpass"}, {"rememberMe", true}};
    body["browserKey"] = device;
    body["deviceName"] = name;
    body["scope"] = scope;
    return client->request("POST", "/api/login", body.dump(), headers);
  };
  const auto admin = extract_session_cookie_value(login(key, "Office", "admin")->header);
  const auto play = extract_session_cookie_value(login(key, "", "play")->header);
  const auto second = extract_session_cookie_value(login(other, "", "play")->header);
  ASSERT_FALSE(admin.empty());
  ASSERT_FALSE(play.empty());
  ASSERT_FALSE(second.empty());
  headers.emplace("Cookie", "mizar_session=" + admin);
  const auto list = [&]() {
    return json::parse(client->request("GET", "/api/clients/list", "", headers)->content.string()).at("browserSessions");
  };
  const auto grants = list();
  ASSERT_EQ(grants.size(), 3u);
  EXPECT_EQ(grants.dump().find(key), std::string::npos);
  EXPECT_EQ(grants.dump().find("Mozilla"), std::string::npos);
  EXPECT_EQ(grants[0]["deviceId"], grants[1]["deviceId"]);
  EXPECT_NE(grants[0]["deviceId"], grants[2]["deviceId"]);
  EXPECT_NE(grants[0]["id"], grants[1]["id"]);
  EXPECT_EQ(grants[0]["name"], "Office");
  EXPECT_EQ(grants[0]["network"], "loopback");
  EXPECT_EQ(grants[0]["browserVersion"], "131");
  EXPECT_GT(grants[0]["lastActiveAt"].get<std::int64_t>(), 0);
  const auto id = grants[0]["deviceId"].get<std::string>();
  const auto rename = [&](const std::string &name) {
    return client->request("POST", "/api/auth/rename-browser", json{{"id", id}, {"name", name}}.dump(), headers)->status_code;
  };
  EXPECT_EQ(rename(std::string(193, 'x')), "400 Bad Request");
  // Force atomic replacement to fail in the isolated fixture, without modifying the saved file.
  const auto store = confighttp::session_store_path();
  const auto saved = store.string() + ".saved";
  std::filesystem::rename(store, saved);
  std::filesystem::create_directory(store);
  EXPECT_EQ(rename("Unsaved"), "500 Internal Server Error");
  EXPECT_EQ(client->request("POST", "/api/auth/revoke-others", "{}", headers)->status_code, "500 Internal Server Error");
  EXPECT_EQ(client->request("POST", "/api/auth/revoke-session", json{{"id", grants[1]["id"]}}.dump(), headers)->status_code, "500 Internal Server Error");
  std::filesystem::remove(store);
  std::filesystem::rename(saved, store);
  EXPECT_EQ(list(), grants);
  EXPECT_EQ(rename("办公电脑"), "200 OK");
  confighttp::reload_web_sessions();
  auto reloaded = list();
  ASSERT_EQ(reloaded.size(), 3u);
  EXPECT_EQ(reloaded[1]["alias"], "办公电脑");
  EXPECT_EQ(reloaded[0]["id"], grants[0]["id"]);
  EXPECT_EQ(reloaded[0]["deviceId"], id);
  EXPECT_EQ(confighttp::browser_display_name(id, "fallback"), "办公电脑");
  auto revoked = client->request("POST", "/api/auth/revoke-others", "{}", headers);
  ASSERT_EQ(revoked->status_code, "200 OK");
  EXPECT_EQ(json::parse(revoked->content.string())["revoked"], 2);
  ASSERT_EQ(list().size(), 1u);
  EXPECT_TRUE(list().at(0).at("current").get<bool>());
  EXPECT_EQ(rename(""), "200 OK");
  EXPECT_EQ(confighttp::browser_display_name(id, "fallback"), "Office");
}

TEST_F(ConfigHttpTest, SessionLoginPersistsAcrossReloadAndSupportsLogout) {
  using nlohmann::json;
  const std::string same_origin = std::format("https://localhost:{}", port);

  // Browser navigation to protected page redirects to /login?next=... without Basic challenge.
  {
    SimpleWeb::CaseInsensitiveMultimap headers {
      {"Accept", "text/html,application/xhtml+xml"},
      {"Sec-Fetch-Mode", "navigate"},
    };
    const auto resp = client->request("GET", "/play/", "", headers);
    EXPECT_EQ(resp->status_code, "307 Temporary Redirect");
    const auto loc = resp->header.find("location");
    ASSERT_NE(loc, resp->header.end());
    EXPECT_EQ(loc->second, "/login?next=/play/");
    EXPECT_EQ(resp->header.find("www-authenticate"), resp->header.end());
  }

  // Browser fetch to API gets 401 without WWW-Authenticate header so the browser never pops a Basic dialog.
  {
    SimpleWeb::CaseInsensitiveMultimap headers {
      {"Sec-Fetch-Mode", "cors"},
      {"Origin", same_origin},
    };
    const auto resp = client->request("GET", "/api/config", "", headers);
    EXPECT_EQ(resp->status_code, "401 Unauthorized");
    EXPECT_EQ(resp->header.find("www-authenticate"), resp->header.end());
  }

  // Invalid credentials rejected with 401 and no WWW-Authenticate header.
  {
    SimpleWeb::CaseInsensitiveMultimap headers {
      {"Content-Type", "application/json"},
      {"Origin", same_origin},
      {"Sec-Fetch-Site", "same-origin"},
    };
    const auto resp = client->request(
      "POST",
      "/api/login",
      json {{"username", "testuser"}, {"password", "wrongpass"}, {"rememberMe", true}}.dump(),
      headers
    );
    EXPECT_EQ(resp->status_code, "401 Unauthorized");
    EXPECT_EQ(resp->header.find("www-authenticate"), resp->header.end());
  }

  // Valid login issues a persistent HttpOnly Secure SameSite=Lax cookie.
  std::string session_token;
  {
    SimpleWeb::CaseInsensitiveMultimap headers {
      {"Content-Type", "application/json"},
      {"Origin", same_origin},
      {"Sec-Fetch-Site", "same-origin"},
    };
    const auto resp = client->request(
      "POST",
      "/api/login",
      json {{"username", "testuser"}, {"password", "testpass"}, {"rememberMe", true}}.dump(),
      headers
    );
    ASSERT_EQ(resp->status_code, "200 OK");
    const auto set_cookie = resp->header.find("set-cookie");
    ASSERT_NE(set_cookie, resp->header.end());
    EXPECT_NE(set_cookie->second.find("HttpOnly"), std::string::npos);
    EXPECT_NE(set_cookie->second.find("Secure"), std::string::npos);
    EXPECT_NE(set_cookie->second.find("SameSite=Lax"), std::string::npos);
    EXPECT_NE(set_cookie->second.find("Max-Age=34560000"), std::string::npos);
    session_token = extract_session_cookie_value(resp->header);
    ASSERT_EQ(session_token.size(), 64U);
  }

  // Session store file must exist and store only hashed tokens, never the raw cookie token.
  {
    const auto store_path = confighttp::session_store_path();
    ASSERT_TRUE(std::filesystem::exists(store_path));
    std::ifstream in(store_path);
    const std::string raw_file((std::istreambuf_iterator<char>(in)), std::istreambuf_iterator<char>());
    EXPECT_EQ(raw_file.find(session_token), std::string::npos);
  }

  // Authenticated cookie works on API and /login redirects safely without open redirects.
  {
    SimpleWeb::CaseInsensitiveMultimap headers {
      {"Cookie", "mizar_session=" + session_token},
    };
    const auto api_resp = client->request("GET", "/api/config", "", headers);
    EXPECT_EQ(api_resp->status_code, "200 OK");

    const auto login_next = client->request("GET", "/login?next=/play", "", headers);
    EXPECT_EQ(login_next->status_code, "307 Temporary Redirect");
    const auto loc = login_next->header.find("location");
    ASSERT_NE(loc, login_next->header.end());
    EXPECT_EQ(loc->second, "/play");

    const auto login_evil = client->request("GET", "/login?next=//evil.example/phish", "", headers);
    EXPECT_EQ(login_evil->status_code, "307 Temporary Redirect");
    const auto evil_loc = login_evil->header.find("location");
    ASSERT_NE(evil_loc, login_evil->header.end());
    EXPECT_EQ(evil_loc->second, "/");
  }

  // Simulating a server restart reloads persisted sessions from disk and keeps the cookie valid.
  confighttp::reload_web_sessions();
  {
    SimpleWeb::CaseInsensitiveMultimap headers {
      {"Cookie", "mizar_session=" + session_token},
    };
    const auto api_resp = client->request("GET", "/api/config", "", headers);
    EXPECT_EQ(api_resp->status_code, "200 OK");
  }

  // Logout revokes the session server-side and clears the cookie.
  {
    SimpleWeb::CaseInsensitiveMultimap headers {
      {"Cookie", "mizar_session=" + session_token},
      {"Origin", same_origin},
      {"Sec-Fetch-Site", "same-origin"},
    };
    const auto logout_resp = client->request("POST", "/api/logout", "", headers);
    ASSERT_EQ(logout_resp->status_code, "200 OK");
    const auto set_cookie = logout_resp->header.find("set-cookie");
    ASSERT_NE(set_cookie, logout_resp->header.end());
    EXPECT_NE(set_cookie->second.find("Max-Age=0"), std::string::npos);
  }

  // Reusing the revoked cookie is rejected.
  {
    SimpleWeb::CaseInsensitiveMultimap headers {
      {"Cookie", "mizar_session=" + session_token},
    };
    const auto api_resp = client->request("GET", "/api/config", "", headers);
    EXPECT_EQ(api_resp->status_code, "401 Unauthorized");
  }
}

TEST_F(ConfigHttpTest, PasswordChangeInvalidatesSessionsAndWriteEndpointsEnforceCsrf) {
  using nlohmann::json;
  const std::string same_origin = std::format("https://localhost:{}", port);

  // Obtain a session cookie.
  std::string session_token;
  {
    SimpleWeb::CaseInsensitiveMultimap headers {
      {"Content-Type", "application/json"},
      {"Origin", same_origin},
      {"Sec-Fetch-Site", "same-origin"},
    };
    const auto resp = client->request(
      "POST",
      "/api/login",
      json {{"username", "testuser"}, {"password", "testpass"}, {"rememberMe", true}}.dump(),
      headers
    );
    ASSERT_EQ(resp->status_code, "200 OK");
    session_token = extract_session_cookie_value(resp->header);
    ASSERT_EQ(session_token.size(), 64U);
  }

  // Cross-origin POST using a valid session cookie must be rejected by CSRF same-origin protection.
  {
    SimpleWeb::CaseInsensitiveMultimap headers {
      {"Content-Type", "application/json"},
      {"Cookie", "mizar_session=" + session_token},
      {"Origin", "https://evil.example:47990"},
    };
    const auto resp = client->request("POST", "/api/config", json {{"max_bitrate", "0"}}.dump(), headers);
    EXPECT_EQ(resp->status_code, "403 Forbidden");
  }

  // Changing password clears all active sessions.
  {
    SimpleWeb::CaseInsensitiveMultimap headers {
      {"Content-Type", "application/json"},
      {"Cookie", "mizar_session=" + session_token},
      {"Origin", same_origin},
      {"Sec-Fetch-Site", "same-origin"},
    };
    const auto resp = client->request(
      "POST",
      "/api/password",
      json {
        {"currentUsername", "testuser"},
        {"currentPassword", "testpass"},
        {"newUsername", "testuser"},
        {"newPassword", "newpass123"},
        {"confirmNewPassword", "newpass123"},
      }
        .dump(),
      headers
    );
    ASSERT_EQ(resp->status_code, "200 OK");
    const auto set_cookie = resp->header.find("set-cookie");
    ASSERT_NE(set_cookie, resp->header.end());
    EXPECT_NE(set_cookie->second.find("Max-Age=0"), std::string::npos);
  }

  // Old session cookie is no longer valid after password rotation.
  {
    SimpleWeb::CaseInsensitiveMultimap headers {
      {"Cookie", "mizar_session=" + session_token},
    };
    const auto resp = client->request("GET", "/api/config", "", headers);
    EXPECT_EQ(resp->status_code, "401 Unauthorized");
  }

  // Logging in with the new password succeeds.
  {
    SimpleWeb::CaseInsensitiveMultimap headers {
      {"Content-Type", "application/json"},
      {"Origin", same_origin},
      {"Sec-Fetch-Site", "same-origin"},
    };
    const auto resp = client->request(
      "POST",
      "/api/login",
      json {{"username", "testuser"}, {"password", "newpass123"}, {"rememberMe", false}}.dump(),
      headers
    );
    ASSERT_EQ(resp->status_code, "200 OK");
    const auto set_cookie = resp->header.find("set-cookie");
    ASSERT_NE(set_cookie, resp->header.end());
    // Old clients may still send rememberMe=false. All successful logins persist.
    EXPECT_NE(set_cookie->second.find("Max-Age=34560000"), std::string::npos);
    confighttp::reload_web_sessions();
    const std::string new_token = extract_session_cookie_value(resp->header);
    ASSERT_EQ(new_token.size(), 64U);

    SimpleWeb::CaseInsensitiveMultimap auth_headers {{"Cookie", "mizar_session=" + new_token}};
    const auto api_resp = client->request("GET", "/api/config", "", auth_headers);
    EXPECT_EQ(api_resp->status_code, "200 OK");
  }
}

TEST_F(ConfigHttpTest, WebRtcConfigReturnsPlatformCapabilitiesAndIntegerAppIds) {
  using json = nlohmann::json;

  SimpleWeb::CaseInsensitiveMultimap headers;
  headers.emplace("Authorization", create_auth_header("testuser", "testpass"));
  headers.emplace("Sec-Fetch-Site", "same-origin");

  const auto resp = client->request("GET", "/api/webrtc/config", "", headers);
  ASSERT_EQ(resp->status_code, "200 OK");
  const auto body = json::parse(resp->content.string());

  EXPECT_TRUE(body.at("status").get<bool>());
  EXPECT_EQ(body.at("platform").get<std::string>(), "macos");

  ASSERT_TRUE(body.contains("apps") && body.at("apps").is_array());
  for (const auto &app : body.at("apps")) {
    ASSERT_TRUE(app.is_object());
    EXPECT_TRUE(app.contains("name") && app.at("name").is_string());
    EXPECT_TRUE(app.contains("index") && app.at("index").is_number_integer());
    if (app.contains("id")) {
      EXPECT_TRUE(app.at("id").is_number_integer());
    }
  }

  ASSERT_TRUE(body.contains("capabilities") && body.at("capabilities").is_object());
  const auto &caps = body.at("capabilities");
  EXPECT_TRUE(caps.at("hidpiScale").get<bool>());
  EXPECT_TRUE(caps.at("localCursor").get<bool>());
  EXPECT_TRUE(caps.at("adaptiveResolution").get<bool>());
  EXPECT_TRUE(caps.at("virtualDisplay").get<bool>());
  EXPECT_TRUE(caps.at("fileTransfer").get<bool>());
  EXPECT_TRUE(body.contains("defaultDisplayMode") && body.at("defaultDisplayMode").is_string());
  EXPECT_TRUE(body.contains("hasVirtualDisplay") && body.at("hasVirtualDisplay").is_boolean());
  EXPECT_EQ(caps.at("mic").get<bool>(), body.at("micEnabled").get<bool>());
  EXPECT_EQ(caps.at("clipboard").get<bool>(), body.at("clipboardEnabled").get<bool>());
}

TEST_F(ConfigHttpTest, WebRtcHdrCapabilityRequiresHdrCaptureNotJustTenBitEncoding) {
  const auto saved_hevc_mode = video::active_hevc_mode;
  const auto saved_dynamic_range = video::last_encoder_probe_supported_dynamic_range_for_codec;
  const auto saved_capture = config::video.vt.capture_dynamic_range_macos;
  auto restore = util::fail_guard([&]() {
    video::active_hevc_mode = saved_hevc_mode;
    video::last_encoder_probe_supported_dynamic_range_for_codec = saved_dynamic_range;
    config::video.vt.capture_dynamic_range_macos = saved_capture;
  });
  video::active_hevc_mode = 3;
  video::last_encoder_probe_supported_dynamic_range_for_codec[1] = true;
  config::video.vt.capture_dynamic_range_macos = "sdr";

  const auto resp = client->request("GET", "/api/webrtc/config", "", authenticated_json_headers());
  ASSERT_EQ(resp->status_code, "200 OK");
  const auto caps = nlohmann::json::parse(resp->content.string()).at("capabilities");
  EXPECT_TRUE(caps.at("tenBit").at("hevc").get<bool>());
  EXPECT_FALSE(caps.at("hdr").get<bool>());
}

TEST_F(ConfigHttpTest, FailedLogoutAndRevocationKeepLoginsAndReportTheError) {
  const auto origin = std::format("https://localhost:{}", port);
  const auto login = client->request(
    "POST",
    "/api/login",
    R"({"username":"testuser","password":"testpass"})",
    {{"Content-Type", "application/json"}, {"Origin", origin}}
  );
  ASSERT_EQ(login->status_code, "200 OK");
  const auto cookie = login->header.find("Set-Cookie")->second;
  const SimpleWeb::CaseInsensitiveMultimap session {
    {"Cookie", cookie.substr(0, cookie.find(';'))},
    {"Content-Type", "application/json"},
    {"Origin", origin},
  };

  // Replacing a directory with the saved file must fail.
  const auto store = test_dir / "web_sessions.json";
  std::filesystem::remove(store);
  std::filesystem::create_directory(store);
  auto restore = util::fail_guard([&]() {
    std::filesystem::remove(store);
  });
  EXPECT_EQ(client->request("POST", "/api/logout", "", session)->status_code, "500 Internal Server Error");
  EXPECT_EQ(client->request("POST", "/api/auth/revoke-sessions", "", session)->status_code, "500 Internal Server Error");
  EXPECT_EQ(client->request("GET", "/api/config", "", session)->status_code, "200 OK");

  std::filesystem::remove(store);
  EXPECT_EQ(client->request("POST", "/api/logout", "", session)->status_code, "200 OK");
  EXPECT_EQ(client->request("GET", "/api/config", "", session)->status_code, "401 Unauthorized");
}

TEST_F(ConfigHttpTest, RevokingALoginEndsOnlyItsStreams) {
  const auto origin = std::format("https://localhost:{}", port);
  const auto headers = [&](const std::string &cookie) {
    return SimpleWeb::CaseInsensitiveMultimap {
      {"Cookie", cookie},
      {"Content-Type", "application/json"},
      {"Origin", origin},
    };
  };
  struct login_t {
    std::string cookie;
    std::string id;
  };
  const auto login = [&]() {
    const auto resp = client->request(
      "POST",
      "/api/login",
      R"({"username":"testuser","password":"testpass"})",
      {{"Content-Type", "application/json"}, {"Origin", origin}}
    );
    const auto set_cookie = resp->header.find("Set-Cookie")->second;
    const auto doc = nlohmann::json::parse(std::ifstream(test_dir / "web_sessions.json"));
    return login_t {set_cookie.substr(0, set_cookie.find(';')), doc.at("sessions").back().at("public_id")};
  };
  const auto post = [&](const std::string &path, const std::string &body, const login_t &as) {
    return client->request("POST", path, body, headers(as.cookie))->status_code;
  };
  // Stopping reports whether the stream was still there.
  const auto was_running = [](const std::string &stream) {
    return webrtc::stop_session(stream);
  };
  auto cleanup = util::fail_guard([]() {
    webrtc::terminate_sessions();
  });

  const auto admin = login();
  const auto phone = login();
  const auto tablet = login();
  const auto start = [&]() {
    webrtc::test_support::insert_session("console", "");
    webrtc::test_support::insert_session("admin", admin.id);
    webrtc::test_support::insert_session("phone", phone.id);
    webrtc::test_support::insert_session("tablet", tablet.id);
  };

  start();
  const auto revoke_phone = nlohmann::json {{"id", phone.id}}.dump();
  {
    // Replacing a directory with the saved file must fail. The login stays, and so does its stream.
    const auto store = test_dir / "web_sessions.json";
    std::filesystem::remove(store);
    std::filesystem::create_directory(store);
    auto restore = util::fail_guard([&]() {
      std::filesystem::remove(store);
    });
    EXPECT_EQ(post("/api/auth/revoke-session", revoke_phone, admin), "500 Internal Server Error");
    EXPECT_TRUE(was_running("phone"));
    webrtc::test_support::insert_session("phone", phone.id);
  }
  EXPECT_EQ(post("/api/auth/revoke-session", revoke_phone, admin), "200 OK");
  EXPECT_FALSE(was_running("phone"));
  EXPECT_TRUE(was_running("tablet"));
  EXPECT_TRUE(was_running("admin"));
  EXPECT_TRUE(was_running("console"));

  start();
  EXPECT_EQ(post("/api/auth/revoke-others", "{}", admin), "200 OK");
  EXPECT_FALSE(was_running("tablet"));
  EXPECT_TRUE(was_running("admin"));
  EXPECT_TRUE(was_running("console"));

  webrtc::terminate_sessions();
  start();
  EXPECT_EQ(post("/api/logout", "", admin), "200 OK");
  EXPECT_FALSE(was_running("admin"));
  EXPECT_TRUE(was_running("tablet"));
  EXPECT_TRUE(was_running("console"));

  for (const auto &[path, body] : {
         std::pair {"/api/auth/revoke-sessions", ""},
         std::pair {"/api/password", R"({"currentUsername":"testuser","currentPassword":"testpass","newUsername":"testuser","newPassword":"newpass123","confirmNewPassword":"newpass123"})"},
       }) {
    const auto last = login();
    webrtc::test_support::insert_session("last", last.id);
    webrtc::test_support::insert_session("console", "");
    EXPECT_EQ(post(path, body, last), "200 OK") << path;
    EXPECT_FALSE(was_running("last")) << path;
    EXPECT_TRUE(was_running("console")) << path;
  }
}

TEST_F(ConfigHttpTest, LoginLimitEvictsTheLeastRecentlyUsedLogin) {
  const auto origin = std::format("https://localhost:{}", port);
  const auto login = [&]() {
    const auto resp = client->request(
      "POST",
      "/api/login",
      R"({"username":"testuser","password":"testpass"})",
      {{"Content-Type", "application/json"}, {"Origin", origin}}
    );
    const auto cookie = resp->header.find("Set-Cookie")->second;
    return cookie.substr(0, cookie.find(';'));
  };
  const auto status = [&](const std::string &cookie) {
    return client->request("GET", "/api/config", "", {{"Cookie", cookie}})->status_code;
  };
  const auto oldest_but_active = login();

  // Fill the store with logins that are newer but have been idle for longer.
  const auto store = test_dir / "web_sessions.json";
  auto doc = nlohmann::json::parse(std::ifstream(store));
  auto &sessions = doc.at("sessions");
  const auto first = sessions.at(0);
  for (int i = 1; i < 32; ++i) {
    auto idle = first;
    idle["token_hash"] = util::hex(crypto::hash(std::to_string(i))).to_string();
    idle["public_id"] = std::format("00000000-0000-4000-8000-{:012}", i);
    idle["last_active"] = first.at("last_active").get<std::int64_t>() - 1000 + i;
    sessions.push_back(idle);
  }
  std::ofstream(store) << doc;
  confighttp::reload_web_sessions();

  const auto newest = login();
  EXPECT_EQ(status(oldest_but_active), "200 OK");
  EXPECT_EQ(status(newest), "200 OK");
  EXPECT_EQ(nlohmann::json::parse(std::ifstream(store)).at("sessions").size(), 32u);
}

TEST_F(ConfigHttpTest, LoginRacingAPasswordChangeNeverOutlivesTheOldPassword) {
  const auto set_password = [&](const std::string &password) {
    ASSERT_EQ(http::save_user_creds(config::sunshine.credentials_file, "testuser", password), 0);
    ASSERT_EQ(http::reload_user_creds(config::sunshine.credentials_file), 0);
  };
  for (int round = 0; round < 20; ++round) {
    set_password("testpass");
    std::string cookie;
    std::thread racing_login {[&]() {
      SimpleWeb::Client<SimpleWeb::HTTPS> browser(std::format("localhost:{}", port), false);
      const auto resp = browser.request(
        "POST",
        "/api/login",
        R"({"username":"testuser","password":"testpass"})",
        {{"Content-Type", "application/json"}, {"Origin", std::format("https://localhost:{}", port)}}
      );
      if (const auto it = resp->header.find("Set-Cookie"); it != resp->header.end()) {
        cookie = it->second.substr(0, it->second.find(';'));
      }
    }};
    std::this_thread::sleep_for(std::chrono::microseconds(500 * round));
    set_password("rotated");
    racing_login.join();
    confighttp::reset_login_rate_limits();
    if (!cookie.empty()) {
      EXPECT_EQ(client->request("GET", "/api/config", "", {{"Cookie", cookie}})->status_code, "401 Unauthorized");
    }
  }
}

TEST_F(ConfigHttpTest, SavingValidatesTheTargetFileRootAndResetsOmittedLiveSettings) {
  using nlohmann::json;
  const auto config_file = config::sunshine.config_file;
  const auto upload_dir = config::stream.web_file_transfer_dir;
  const bool transfer = config::sunshine.web_file_transfer;
  const bool allow_home = config::sunshine.web_files_allow_home;
  auto restore = util::fail_guard([&]() {
    config::sunshine.config_file = config_file;
    config::stream.web_file_transfer_dir = upload_dir;
    config::sunshine.web_file_transfer = transfer;
    config::sunshine.web_files_allow_home = allow_home;
  });
  const auto file = test_dir / "file-policy.conf";
  config::sunshine.config_file = file.string();
  config::stream.web_file_transfer_dir.clear();
  config::sunshine.web_file_transfer = true;
  config::sunshine.web_files_allow_home = false;
  auto headers = authenticated_json_headers();
  headers.emplace("Origin", std::format("https://localhost:{}", port));
  const auto save = [&](const json &body) {
    return client->request("POST", "/api/config", body.dump(), headers)->status_code;
  };
  const auto saved_vars = [&]() {
    return config::parse_config(file_handler::read_file(file.string().c_str()));
  };

  // The folder is only reachable once Home access, sent in the same request, applies.
  const auto home = std::filesystem::canonical(std::getenv("HOME"));
  const auto shared = home / "Shared";
  ASSERT_EQ(save({{"web_files_allow_home", "enabled"}, {"web_file_transfer_dir", shared.string()}}), "200 OK");
  EXPECT_TRUE(config::sunshine.web_files_allow_home.load());
  EXPECT_EQ(config::stream.web_file_transfer_dir, "~/Shared");
  EXPECT_EQ(saved_vars().at("web_file_transfer_dir"), "~/Shared");
  EXPECT_TRUE(std::filesystem::is_directory(shared));

  // Leaving Home access and asking for a folder outside the sandbox changes nothing.
  const auto before = file_handler::read_file(file.string().c_str());
  const auto outside = (home / "Other").string();
  EXPECT_EQ(save({{"web_files_allow_home", "disabled"}, {"web_file_transfer_dir", outside}}), "400 Bad Request");
  EXPECT_TRUE(config::sunshine.web_files_allow_home.load());
  EXPECT_EQ(file_handler::read_file(file.string().c_str()), before);

  // Omitted live settings return to their schema defaults in memory, as they do in the file.
  ASSERT_EQ(save({{"web_file_transfer", "disabled"}, {"web_files_allow_home", "enabled"}, {"web_file_transfer_dir", ""}}), "200 OK");
  EXPECT_FALSE(config::sunshine.web_file_transfer);
  ASSERT_EQ(save(json::object()), "200 OK");
  EXPECT_TRUE(config::sunshine.web_file_transfer);
  EXPECT_FALSE(config::sunshine.web_files_allow_home.load());
  EXPECT_TRUE(saved_vars().empty());
}

TEST_F(ConfigHttpTest, AdminDisplaysEndpointsAndLiveConfigDefaultResetWork) {
  using json = nlohmann::json;
  const auto prior_config = config::sunshine.config_file;
  auto restore_config = util::fail_guard([&]() { config::sunshine.config_file = prior_config; });
  config::sunshine.config_file = (test_dir / "mizar.conf").string();

  SimpleWeb::CaseInsensitiveMultimap headers;
  headers.emplace("Authorization", create_auth_header("testuser", "testpass"));
  headers.emplace("Sec-Fetch-Site", "same-origin");
  headers.emplace("Content-Type", "application/json");

  // 1. GET /api/displays returns snapshot metadata for Admin UI.
  {
    const auto resp = client->request("GET", "/api/displays", "", headers);
    ASSERT_EQ(resp->status_code, "200 OK");
    const auto body = json::parse(resp->content.string());
    EXPECT_TRUE(body.at("status").get<bool>());
    EXPECT_TRUE(body.at("displays").is_array());
    EXPECT_TRUE(body.at("hasVirtualDisplay").is_boolean());
    EXPECT_TRUE(body.at("activeSessions").is_number_integer());
  }

  // 2. POST /api/displays/virtual/destroy succeeds cleanly when no virtual display is active.
  {
    const auto resp = client->request("POST", "/api/displays/virtual/destroy", "{}", headers);
    ASSERT_EQ(resp->status_code, "200 OK");
    const auto body = json::parse(resp->content.string());
    EXPECT_TRUE(body.at("status").get<bool>());
    EXPECT_FALSE(body.at("hasVirtualDisplay").get<bool>());
  }

  // 3. POST /api/config resets omitted live-applied fields back to schema defaults in memory.
  const auto orig_display = config::display_runtime_config();
  const bool orig_confine = config::input.mouse_confine_to_stream_display.load();
  auto restore_guard = util::fail_guard([&]() {
    config::update_display_runtime_config(
      orig_display.virtual_display_enabled,
      orig_display.output_name,
      orig_display.virtual_display_scale
    );
    config::input.mouse_confine_to_stream_display.store(orig_confine);
  });

  {
    const json non_default {
      {"virtual_display", "disabled"},
      {"output_name", "69733248"},
      {"virtual_display_scale", "1.5"},
      {"mouse_confine_to_stream_display", "disabled"},
    };
    const auto resp = client->request("POST", "/api/config", non_default.dump(), headers);
    ASSERT_EQ(resp->status_code, "200 OK");
    const auto snap = config::display_runtime_config();
    EXPECT_FALSE(snap.virtual_display_enabled);
    EXPECT_EQ(snap.output_name, "69733248");
    EXPECT_DOUBLE_EQ(snap.virtual_display_scale, 1.5);
    EXPECT_FALSE(config::input.mouse_confine_to_stream_display.load());
  }
  {
    // Empty payload omits schema-default fields (just like SettingsBackup restore / default reset).
    const auto resp = client->request("POST", "/api/config", "{}", headers);
    ASSERT_EQ(resp->status_code, "200 OK");
    const auto snap = config::display_runtime_config();
    EXPECT_TRUE(snap.virtual_display_enabled);
    EXPECT_TRUE(snap.output_name.empty());
    EXPECT_DOUBLE_EQ(snap.virtual_display_scale, 1.0);
    EXPECT_TRUE(config::input.mouse_confine_to_stream_display.load());
  }
}

TEST_F(ConfigHttpTest, ClipboardBlobAndFileDownloadEnforceSameOriginAndSandboxHeaders) {
  const std::string same_origin = std::format("https://localhost:{}", port);
  const bool saved_clipboard_sync = config::input.clipboard_sync;
  config::input.clipboard_sync = true;
  auto restore_cb = util::fail_guard([&]() {
    config::input.clipboard_sync = saved_clipboard_sync;
    clipboard_file_offer::clear();
  });

  // Store a valid clipboard blob
  const std::string text_payload = "hello clipboard blob";
  auto stored = clipboard::put_blob(
    clipboard::payload_t(text_payload.begin(), text_payload.end()),
    "text/plain; charset=utf-8"
  );
  ASSERT_TRUE(stored.ok);

  // Same-origin blob fetch succeeds with sandbox/attachment security headers
  {
    SimpleWeb::CaseInsensitiveMultimap headers;
    headers.emplace("Authorization", create_auth_header("testuser", "testpass"));
    headers.emplace("Origin", same_origin);
    headers.emplace("Sec-Fetch-Site", "same-origin");
    const auto resp = client->request("GET", "/api/webrtc/clipboard/blob/" + stored.id, "", headers);
    ASSERT_EQ(resp->status_code, "200 OK");
    EXPECT_EQ(resp->content.string(), text_payload);
    EXPECT_EQ(resp->header.find("Content-Disposition")->second, "attachment");
    EXPECT_EQ(
      resp->header.find("Content-Security-Policy")->second,
      "default-src 'none'; sandbox; frame-ancestors 'none';"
    );
    EXPECT_EQ(resp->header.find("X-Content-Type-Options")->second, "nosniff");
    EXPECT_EQ(resp->header.find("X-Frame-Options")->second, "DENY");
  }

  // Cross-origin blob fetch is rejected with 403
  {
    SimpleWeb::CaseInsensitiveMultimap headers;
    headers.emplace("Authorization", create_auth_header("testuser", "testpass"));
    headers.emplace("Origin", "https://evil.example");
    const auto resp = client->request("GET", "/api/webrtc/clipboard/blob/" + stored.id, "", headers);
    EXPECT_EQ(resp->status_code, "403 Forbidden");
  }

  // Register a clipboard file offer and verify headers + same-origin check
  const auto offer_file = test_dir / "offer_sample.txt";
  {
    std::ofstream ofs(offer_file, std::ios::binary);
    ofs << "clipboard-file-payload";
  }
  const auto reg = clipboard_file_offer::register_paths({offer_file.string()});
  ASSERT_TRUE(reg.offer.has_value());

  {
    SimpleWeb::CaseInsensitiveMultimap headers;
    headers.emplace("Authorization", create_auth_header("testuser", "testpass"));
    headers.emplace("Origin", same_origin);
    headers.emplace("Sec-Fetch-Site", "same-origin");
    const auto resp = client->request("GET", "/api/webrtc/clipboard/file-transfer/" + reg.offer->id, "", headers);
    ASSERT_EQ(resp->status_code, "200 OK");
    EXPECT_EQ(resp->content.string(), "clipboard-file-payload");
    EXPECT_EQ(resp->header.find("Content-Disposition")->second, "attachment");
    EXPECT_EQ(
      resp->header.find("Content-Security-Policy")->second,
      "default-src 'none'; sandbox; frame-ancestors 'none';"
    );
    EXPECT_EQ(resp->header.find("X-Content-Type-Options")->second, "nosniff");
    EXPECT_EQ(resp->header.find("X-Frame-Options")->second, "DENY");
  }

  {
    SimpleWeb::CaseInsensitiveMultimap headers;
    headers.emplace("Authorization", create_auth_header("testuser", "testpass"));
    headers.emplace("Origin", "https://evil.example");
    const auto resp = client->request("GET", "/api/webrtc/clipboard/file-transfer/" + reg.offer->id, "", headers);
    EXPECT_EQ(resp->status_code, "403 Forbidden");
  }
}

TEST_F(ConfigHttpTest, BasicAuthRateLimitsInvalidAttemptsAndResetsOnSuccess) {
  SimpleWeb::CaseInsensitiveMultimap bad_headers;
  bad_headers.emplace("Authorization", create_auth_header("testuser", "wrongpass"));

  SimpleWeb::CaseInsensitiveMultimap good_headers;
  good_headers.emplace("Authorization", create_auth_header("testuser", "testpass"));

  // A couple of failures followed by a valid request resets the counter.
  for (int i = 0; i < 3; ++i) {
    const auto resp = client->request("GET", "/api/config", "", bad_headers);
    EXPECT_EQ(resp->status_code, "401 Unauthorized");
  }
  {
    const auto resp = client->request("GET", "/api/config", "", good_headers);
    ASSERT_EQ(resp->status_code, "200 OK");
  }

  // Ten consecutive failed Basic Auth attempts lock out the IP with 429.
  for (int i = 0; i < 10; ++i) {
    const auto resp = client->request("GET", "/api/config", "", bad_headers);
    EXPECT_EQ(resp->status_code, "401 Unauthorized");
  }
  {
    const auto resp = client->request("GET", "/api/config", "", bad_headers);
    EXPECT_EQ(resp->status_code, "429 Too Many Requests");
    ASSERT_NE(resp->header.find("Retry-After"), resp->header.end());
    EXPECT_NEAR(std::stoi(resp->header.find("Retry-After")->second), 60, 5);
  }
  {
    // Even valid credentials are rejected while locked out.
    const auto resp = client->request("GET", "/api/config", "", good_headers);
    EXPECT_EQ(resp->status_code, "429 Too Many Requests");
  }
}

TEST_F(ConfigHttpTest, SavePinReturns400AndDoesNotProceedWhenOutOfRange) {
  const auto headers = authenticated_json_headers();
  {
    const auto resp = client->request("POST", "/api/pin", R"({"pin":"10000","name":"TestClient"})", headers);
    EXPECT_EQ(resp->status_code, "400 Bad Request");
  }
  {
    const auto resp = client->request("POST", "/api/pin", R"({"pin":"-5","name":"TestClient"})", headers);
    EXPECT_EQ(resp->status_code, "400 Bad Request");
  }
}

TEST_F(ConfigHttpTest, ConfigMasksInlineTurnCredentialsAndPreservesOnSave) {
  using json = nlohmann::json;

  const std::string saved_config_file = config::sunshine.config_file;
  const std::string saved_ft_dir = config::stream.web_file_transfer_dir;
  const auto tmp_conf = test_dir / "sunshine_inline_turn_mask.conf";
  config::sunshine.config_file = tmp_conf.string();
  config::stream.web_file_transfer_dir.clear();
  auto restore_cfg = util::fail_guard([&]() {
    config::sunshine.config_file = saved_config_file;
    config::stream.web_file_transfer_dir = saved_ft_dir;
  });

  const std::string raw_ice =
    "stun:stun.example.com:3478, "
    "turn:alice:s3cr3t@turn.example.com:3478?transport=udp, "
    "turns://bob:p@ss:word@turn2.example.com:5349?transport=tcp";
  const std::string expected_masked =
    "stun:stun.example.com:3478, "
    "turn:alice:********@turn.example.com:3478?transport=udp, "
    "turns://bob:********@turn2.example.com:5349?transport=tcp";

  const auto headers = authenticated_json_headers();
  {
    json payload {{"webrtc_ice_servers", raw_ice}};
    const auto resp = client->request("POST", "/api/config", payload.dump(), headers);
    ASSERT_EQ(resp->status_code, "200 OK");
  }

  // GET /api/config masks inline TURN passwords while leaving STUN and hosts intact
  {
    SimpleWeb::CaseInsensitiveMultimap auth_only;
    auth_only.emplace("Authorization", create_auth_header("testuser", "testpass"));
    const auto resp = client->request("GET", "/api/config", "", auth_only);
    ASSERT_EQ(resp->status_code, "200 OK");
    const auto body = json::parse(resp->content.string());
    EXPECT_EQ(body.at("webrtc_ice_servers").get<std::string>(), expected_masked);
  }

  // Re-posting the masked value preserves original credentials on disk
  {
    json payload {{"webrtc_ice_servers", expected_masked}, {"sunshine_name", "KeepTurn"}};
    const auto resp = client->request("POST", "/api/config", payload.dump(), headers);
    ASSERT_EQ(resp->status_code, "200 OK");

    std::ifstream ifs(tmp_conf);
    const std::string raw((std::istreambuf_iterator<char>(ifs)), std::istreambuf_iterator<char>());
    const auto parsed = config::parse_config(raw);
    EXPECT_EQ(parsed.at("webrtc_ice_servers"), raw_ice);
    EXPECT_EQ(parsed.at("sunshine_name"), "KeepTurn");
  }
}

TEST_F(ConfigHttpTest, NodeModulesHandlesNonRegularAndEmptyExtensionSafely) {
  // Missing extension or traversal under /assets/ must return 400 or 404 without crashing
  {
    const auto resp = client->request("GET", "/assets/../index.html");
    EXPECT_EQ(resp->status_code, "400 Bad Request");
  }
  {
    const auto resp = client->request("GET", "/assets/nonexistent_no_ext");
    EXPECT_EQ(resp->status_code, "404 Not Found");
  }
}

TEST_F(ConfigHttpTest, OldPasswordHashWorksUntilThePasswordIsChanged) {
  using nlohmann::json;
  const auto old_hash = util::hex(crypto::hash("testpass"s + "testsalt")).to_string();
  std::ofstream(config::sunshine.credentials_file) << json {
    {"username", "testuser"},
    {"salt", "testsalt"},
    {"password", old_hash},
    {"root", {{"uniqueid", "KEEP-ME"}, {"named_devices", json::array({{{"name", "Deck"}, {"cert", "PEM"}, {"uuid", "u1"}}})}}},
  }.dump();
  ASSERT_EQ(http::reload_user_creds(config::sunshine.credentials_file), 0);
  const auto login = [&](const std::string &password) {
    return client->request("POST", "/api/login", json {{"username", "TestUser"}, {"password", password}}.dump(), {{"Content-Type", "application/json"}})->status_code;
  };
  const auto basic = [&](const std::string &password) {
    return client->request("GET", "/api/config", "", {{"Authorization", create_auth_header("testuser", password)}})->status_code;
  };

  EXPECT_EQ(login("wrongpass"), "401 Unauthorized");
  EXPECT_EQ(login("testpass"), "200 OK");
  EXPECT_EQ(http::get_user_creds().password, old_hash);

  const json change {
    {"currentUsername", "testuser"},
    {"currentPassword", "testpass"},
    {"newPassword", "new-password"},
    {"confirmNewPassword", "new-password"},
  };
  ASSERT_EQ(client->request("POST", "/api/password", change.dump(), authenticated_json_headers())->status_code, "200 OK");
  EXPECT_EQ(login("testpass"), "401 Unauthorized");
  EXPECT_EQ(login("new-password"), "200 OK");
  EXPECT_EQ(basic("new-password"), "200 OK");
  EXPECT_EQ(basic("new-passwore"), "401 Unauthorized");

  // Paired clients live in the same file.
  std::ifstream in(config::sunshine.credentials_file);
  const auto state = json::parse(in);
  EXPECT_TRUE(state.at("password").get<std::string>().starts_with("scrypt$"));
  EXPECT_EQ(state.at("root").at("uniqueid"), "KEEP-ME");
  EXPECT_EQ(state.at("root").at("named_devices").at(0).at("name"), "Deck");
}

TEST_F(ConfigHttpTest, ShortNewPasswordsAreRefused) {
  using nlohmann::json;
  const auto change = [&](const std::string &password) {
    const json body {
      {"currentUsername", "testuser"},
      {"currentPassword", "testpass"},
      {"newPassword", password},
      {"confirmNewPassword", password},
    };
    return client->request("POST", "/api/password", body.dump(), authenticated_json_headers());
  };
  for (const char *password : {"1234567", "密码密码密码密"}) {
    const auto resp = change(password);
    EXPECT_EQ(resp->status_code, "400 Bad Request");
    EXPECT_NE(resp->content.string().find("at least 8"), std::string::npos);
  }
  EXPECT_EQ(change("密码密码密码密码")->status_code, "200 OK");
}

TEST_F(ConfigHttpTest, PagesOnlyRunScriptsFromThisHost) {
  const auto web = test_dir / "web";
  std::filesystem::create_directories(web);
  std::ofstream(web / "index.html") << "<!DOCTYPE html>";
  const char *previous = std::getenv("MIZAR_WEB_DIR");
  const std::string saved = previous ? previous : "";
  setenv("MIZAR_WEB_DIR", web.c_str(), 1);
  auto restore_guard = util::fail_guard([&]() {
    previous ? setenv("MIZAR_WEB_DIR", saved.c_str(), 1) : unsetenv("MIZAR_WEB_DIR");
  });
  const auto resp = client->request("GET", "/login");
  ASSERT_EQ(resp->status_code, "200 OK");
  const auto policy = resp->header.find("Content-Security-Policy")->second;
  EXPECT_NE(policy.find("script-src 'self';"), std::string::npos);
  EXPECT_NE(policy.find("frame-ancestors 'none';"), std::string::npos);
}

TEST_F(ConfigHttpTest, HashedAssetsAreCompressedAndCachedForever) {
  const auto web = test_dir / "web";
  std::filesystem::create_directories(web / "assets/locale");
  std::ofstream(web / "assets/index-Ab3_dE-9.js") << "plain";
  std::ofstream(web / "assets/index-Ab3_dE-9.js.gz") << "packed";
  std::ofstream(web / "assets/index-Zz3_dE-9.css") << "style";
  std::ofstream(web / "assets/locale/en.json") << "{}";
  const char *previous = std::getenv("MIZAR_WEB_DIR");
  const std::string saved = previous ? previous : "";
  setenv("MIZAR_WEB_DIR", web.c_str(), 1);
  auto restore_guard = util::fail_guard([&]() {
    previous ? setenv("MIZAR_WEB_DIR", saved.c_str(), 1) : unsetenv("MIZAR_WEB_DIR");
  });

  const auto get = [&](const std::string &path, const std::string &encoding) {
    return client->request("GET", path, "", SimpleWeb::CaseInsensitiveMultimap {{"Accept-Encoding", encoding}});
  };
  const auto header = [](const auto &resp, const char *name) {
    const auto it = resp->header.find(name);
    return it == resp->header.end() ? std::string {} : it->second;
  };
  const std::string forever = "public, max-age=31536000, immutable";

  for (const char *encoding : {"gzip", "gzip, deflate, br, zstd"}) {
    const auto resp = get("/assets/index-Ab3_dE-9.js", encoding);
    EXPECT_EQ(resp->content.string(), "packed") << encoding;
    EXPECT_EQ(header(resp, "Content-Encoding"), "gzip");
    EXPECT_EQ(header(resp, "Cache-Control"), forever);
    EXPECT_EQ(header(resp, "Vary"), "Accept-Encoding");
    EXPECT_EQ(header(resp, "Content-Type").find("gzip"), std::string::npos);
  }
  for (const char *encoding : {"identity", "br"}) {
    const auto resp = get("/assets/index-Ab3_dE-9.js", encoding);
    EXPECT_EQ(resp->content.string(), "plain") << encoding;
    EXPECT_EQ(header(resp, "Content-Encoding"), "");
    EXPECT_EQ(header(resp, "Vary"), "Accept-Encoding");
  }
  const auto css = get("/assets/index-Zz3_dE-9.css", "gzip");
  EXPECT_EQ(css->content.string(), "style");
  EXPECT_EQ(header(css, "Cache-Control"), forever);
  EXPECT_EQ(header(get("/assets/locale/en.json", "gzip"), "Cache-Control"), "no-cache");
}

TEST_F(ConfigHttpTest, LoopbackAddressAndListenerHelpers) {
  EXPECT_TRUE(confighttp::is_loopback_address("127.0.0.1"));
  EXPECT_TRUE(confighttp::is_loopback_address("::1"));
  EXPECT_TRUE(confighttp::is_loopback_address("::ffff:127.0.0.1"));
  EXPECT_FALSE(confighttp::is_loopback_address("127.0.0.2"));
  EXPECT_FALSE(confighttp::is_loopback_address("192.168.1.10"));
  EXPECT_FALSE(confighttp::is_loopback_address("100.64.0.1"));
  EXPECT_FALSE(confighttp::is_loopback_address("not-an-ip"));

  EXPECT_FALSE(confighttp::needs_loopback_listener(""));
  EXPECT_FALSE(confighttp::needs_loopback_listener("0.0.0.0"));
  EXPECT_FALSE(confighttp::needs_loopback_listener("::"));
  EXPECT_FALSE(confighttp::needs_loopback_listener("127.0.0.1"));
  EXPECT_FALSE(confighttp::needs_loopback_listener("::ffff:127.0.0.1"));
  EXPECT_TRUE(confighttp::needs_loopback_listener("192.168.1.10"));
  EXPECT_TRUE(confighttp::needs_loopback_listener("100.100.100.100"));
  EXPECT_TRUE(confighttp::needs_loopback_listener("::1"));
}

TEST_F(ConfigHttpTest, LocalTokenAuthEndpointsDiagnosticsAndLogsWorkSafely) {
  using json = nlohmann::json;

  const auto token_file = test_dir / "local-auth.token";
  ::setenv("MIZAR_LOCAL_TOKEN_FILE", token_file.c_str(), 1);
  ASSERT_TRUE(confighttp::local_auth_token::initialize());
  auto cleanup_token = util::fail_guard([]() {
    confighttp::local_auth_token::cleanup();
    ::unsetenv("MIZAR_LOCAL_TOKEN_FILE");
  });

  std::ifstream token_in(token_file, std::ios::binary);
  const std::string token((std::istreambuf_iterator<char>(token_in)), std::istreambuf_iterator<char>());
  ASSERT_EQ(token.size(), 64u);

  const std::string saved_config_file = config::sunshine.config_file;
  const std::string saved_log_file = config::sunshine.log_file;
  const auto tmp_conf = test_dir / "mizar_diag_test.conf";
  const auto tmp_log = test_dir / "mizar_diag_test.log";
  config::sunshine.config_file = tmp_conf.string();
  config::sunshine.log_file = tmp_log.string();
  auto restore_paths = util::fail_guard([&]() {
    config::sunshine.config_file = saved_config_file;
    config::sunshine.log_file = saved_log_file;
  });

  {
    std::ofstream conf_out(tmp_conf);
    conf_out << "sunshine_name = MizarTestBox\n"
             << "webrtc_turn_password = super-secret-turn-pw\n"
             << "webrtc_turn_secret = super-secret-hmac\n"
             << "webrtc_ice_servers = turn:alice:inline-turn-pw@turn.example.com:3478\n"
             << "web_pkey = /tmp/some-private-key.pem\n";
  }
  {
    std::ofstream log_out(tmp_log);
    const auto marker = std::string("sensitive-fixture-value");
    log_out << "Authorization: Bearer " << marker << "\n"
            << "https://example.org/?access_token=" << marker << "\n"
            << "turn:user:" << marker << "@example.org\n"
            << json{{"clientSecret", "two words " + marker}}.dump() << "\n"
            << "[2026-12-20 18:00:00.000]: Info: line 1\n"
            << "[2026-12-20 18:00:01.000]: Info: X-Mizar-Local-Token: " << token << "\n"
            << "[2026-12-20 18:00:02.000]: Info: Cookie: mizar_session=deadbeef\n"
            << "[2026-12-20 18:00:03.000]: Info: line 4\n";
  }

  // Unauthenticated /api/auth/status works and reports none.
  {
    const auto resp = client->request("GET", "/api/auth/status");
    ASSERT_EQ(resp->status_code, "200 OK");
    const auto body = json::parse(resp->content.string());
    EXPECT_FALSE(body.at("authenticated").get<bool>());
    EXPECT_EQ(body.at("authMethod").get<std::string>(), "none");
    EXPECT_TRUE(body.at("credentialsConfigured").get<bool>());
    EXPECT_TRUE(body.at("isLoopback").get<bool>());
  }

  // Token in query param or cookie must NEVER authenticate.
  {
    const auto q_resp = client->request("GET", "/api/status?X-Mizar-Local-Token=" + token);
    EXPECT_EQ(q_resp->status_code, "401 Unauthorized");

    SimpleWeb::CaseInsensitiveMultimap cookie_hdr {{"Cookie", "X-Mizar-Local-Token=" + token}};
    const auto c_resp = client->request("GET", "/api/status", "", cookie_hdr);
    EXPECT_EQ(c_resp->status_code, "401 Unauthorized");
  }

  // Invalid local token header is rejected with 401 and no WWW-Authenticate prompt.
  {
    SimpleWeb::CaseInsensitiveMultimap bad_hdr {{"X-Mizar-Local-Token", std::string(64, '0')}};
    const auto resp = client->request("GET", "/api/status", "", bad_hdr);
    EXPECT_EQ(resp->status_code, "401 Unauthorized");
    EXPECT_EQ(resp->header.find("www-authenticate"), resp->header.end());
  }

  const std::string same_origin = std::format("https://localhost:{}", port);
  SimpleWeb::CaseInsensitiveMultimap token_hdr {
    {"X-Mizar-Local-Token", token},
    {"Origin", same_origin},
    {"Sec-Fetch-Site", "same-origin"},
  };

  // Valid loopback local token authenticates without issuing cookies.
  {
    const auto resp = client->request("GET", "/api/auth/status", "", token_hdr);
    ASSERT_EQ(resp->status_code, "200 OK");
    EXPECT_EQ(resp->header.find("set-cookie"), resp->header.end());
    const auto body = json::parse(resp->content.string());
    EXPECT_TRUE(body.at("authenticated").get<bool>());
    EXPECT_EQ(body.at("authMethod").get<std::string>(), "local-token");
    EXPECT_TRUE(body.at("isLoopback").get<bool>());
  }

  // Cross-origin POST with valid local token must still be blocked by CSRF check.
  {
    SimpleWeb::CaseInsensitiveMultimap xorigin_hdr {
      {"X-Mizar-Local-Token", token},
      {"Origin", "https://evil.example:47990"},
    };
    const auto resp = client->request("POST", "/api/sessions/disconnect-all", "", xorigin_hdr);
    EXPECT_EQ(resp->status_code, "403 Forbidden");
  }

  // A stale or malformed selection must never turn into a bulk disconnect.
  {
    auto headers = token_hdr;
    headers.emplace("Content-Type", "application/json");
    for (const char *bad : {"{", "{}", R"({"id":1})", R"({"id":"moonlight-1"})"}) {
      EXPECT_EQ(client->request("POST", "/api/sessions/disconnect", bad, headers)->status_code, "400 Bad Request");
    }
    const auto body = json {{"id", "00000000-0000-0000-0000-000000000001"}}.dump();
    EXPECT_EQ(client->request("POST", "/api/sessions/disconnect", body, headers)->status_code, "404 Not Found");
  }

  // GET /api/status returns expected Mizar schema.
  {
    const auto resp = client->request("GET", "/api/status", "", token_hdr);
    ASSERT_EQ(resp->status_code, "200 OK");
    EXPECT_EQ(resp->header.find("set-cookie"), resp->header.end());
    const auto body = json::parse(resp->content.string());
    EXPECT_EQ(body.at("product").get<std::string>(), "Mizar");
    EXPECT_EQ(body.at("platform").get<std::string>(), "macos");
    EXPECT_TRUE(body.contains("webPort") && body.contains("httpsPort") && body.contains("rtspPort"));
    EXPECT_TRUE(body.contains("activeSessions") && body.at("activeSessions").is_array());
#ifdef __APPLE__
    const auto &host = body.at("hostMetrics");
    EXPECT_GT(host.at("sampledAtMs").get<std::int64_t>(), 0);
    EXPECT_GT(host.at("cpuBusy").get<std::uint64_t>() + host.at("cpuIdle").get<std::uint64_t>(), 0u);
    EXPECT_GT(host.at("memoryBytes").get<std::uint64_t>(), 0u);
    EXPECT_GT(host.at("usedBytes").get<std::uint64_t>(), 0u);
    if (host.contains("gpuPercent")) {
      EXPECT_GE(host.at("gpuPercent").get<double>(), 0);
      EXPECT_LE(host.at("gpuPercent").get<double>(), 100);
    }
    if (host.contains("interfaces")) {
      for (const auto &iface : host.at("interfaces")) {
        EXPECT_TRUE(iface.at("sent").is_number_unsigned());
        EXPECT_TRUE(iface.at("received").is_number_unsigned());
      }
    }
#endif
    EXPECT_TRUE(body.contains("endpoints") && body.at("endpoints").is_array());
    const auto settings = client->request("GET", "/api/config", "", token_hdr);
    ASSERT_EQ(settings->status_code, "200 OK");
    const auto schema = json::parse(settings->content.string()).at("schema");
    const auto &startup = schema.at("startupValues");
    EXPECT_TRUE(startup.contains("hevc_mode"));
    EXPECT_FALSE(startup.contains("webrtc_ice_servers"));
    EXPECT_FALSE(startup.contains("webrtc_turn_secret"));
    EXPECT_FALSE(startup.contains("global_prep_cmd"));
    EXPECT_TRUE(schema.at("encoder").at("state").is_string());
    EXPECT_TRUE(schema.at("encoder").at("av1Disabled").is_boolean());
    const auto &pending = schema.at("pendingRestart");
    ASSERT_TRUE(pending.is_array());
    for (const auto &key : pending) {
      ASSERT_TRUE(key.is_string());
      EXPECT_NE(key, "max_bitrate");
      EXPECT_NE(key, "clipboard_sync");
    }
    EXPECT_GE(body.at("endpoints").size(), 1u);
  }

  // GET /api/doctor returns structured checks.
  {
    const auto previous_port = config::sunshine.port;
    auto restore_port = util::fail_guard([&]() { config::sunshine.port = previous_port; });
    config::sunshine.port = port - confighttp::PORT_HTTPS;
    const auto resp = client->request("GET", "/api/doctor", "", token_hdr);
    ASSERT_EQ(resp->status_code, "200 OK");
    const auto body = json::parse(resp->content.string());
    EXPECT_TRUE(body.contains("ok") && body.at("ok").is_boolean());
    EXPECT_TRUE(body.contains("generatedAt") && body.at("generatedAt").is_string());
    ASSERT_TRUE(body.contains("checks") && body.at("checks").is_array());
    EXPECT_FALSE(body.at("checks").empty());
    const auto &network = body.at("network");
    EXPECT_FALSE(network.at("interfaces").empty());
    ASSERT_EQ(network.at("listeners").size(), 8u);
    const auto &web = network.at("listeners").at(0);
    EXPECT_EQ(web.at("transport"), "TCP");
#ifdef __APPLE__
    ASSERT_EQ(web.at("port"), port);
    EXPECT_EQ(web.at("state"), "bound");
    EXPECT_FALSE(web.at("addresses").empty());
#endif
    const auto &ice = network.at("ice");
    EXPECT_EQ(ice.size(), 4u);
    EXPECT_TRUE(ice.at("turn").is_number());
    EXPECT_TRUE(ice.at("authenticated").is_number());
    EXPECT_FALSE(ice.contains("credential"));
  }

  // GET /api/diagnostics strictly redacts secrets, hashes, salts, private keys, cookies, and local-auth.token.
  {
    const auto resp = client->request("GET", "/api/diagnostics", "", token_hdr);
    ASSERT_EQ(resp->status_code, "200 OK");
    const std::string raw = resp->content.string();
    EXPECT_EQ(raw.find(token), std::string::npos);
    EXPECT_EQ(raw.find("sensitive-fixture-value"), std::string::npos);
    EXPECT_EQ(raw.find("super-secret-turn-pw"), std::string::npos);
    EXPECT_EQ(raw.find("super-secret-hmac"), std::string::npos);
    EXPECT_EQ(raw.find("inline-turn-pw"), std::string::npos);
    EXPECT_EQ(raw.find("deadbeef"), std::string::npos);
    EXPECT_EQ(raw.find(config::sunshine.password), std::string::npos);
    EXPECT_EQ(raw.find(config::sunshine.salt), std::string::npos);
    EXPECT_EQ(raw.find("/tmp/some-private-key.pem"), std::string::npos);
    const auto body = json::parse(raw);
    EXPECT_TRUE(body.at("crashes").is_array());
    EXPECT_TRUE(body.at("logs").at("previousLines").is_array());
    EXPECT_EQ(body.at("config").at("sunshine_name"), "MizarTestBox");
    EXPECT_EQ(body.at("config").at("webrtc_turn_password"), "********");
    EXPECT_EQ(body.at("config").at("web_pkey"), "********");
  }

  // GET /api/logs supports ?tail=N plain text and ?format=json&tail=N.
  {
    const auto plain = client->request("GET", "/api/logs?tail=2", "", token_hdr);
    ASSERT_EQ(plain->status_code, "200 OK");
    const std::string plain_body = plain->content.string();
    EXPECT_EQ(plain_body.find("line 1"), std::string::npos);
    EXPECT_NE(plain_body.find("line 4"), std::string::npos);
    EXPECT_EQ(plain_body.find("deadbeef"), std::string::npos);

    const auto whole_file = client->request("GET", "/api/logs", "", token_hdr)->content.string();
    EXPECT_NE(whole_file.find("line 1"), std::string::npos);
    EXPECT_NE(whole_file.find("line 4"), std::string::npos);
    EXPECT_EQ(whole_file.find("sensitive-fixture-value"), std::string::npos);
    EXPECT_EQ(whole_file.find(token), std::string::npos);

    const auto js = client->request("GET", "/api/logs?format=json&tail=2", "", token_hdr);
    ASSERT_EQ(js->status_code, "200 OK");
    const auto body = json::parse(js->content.string());
    ASSERT_EQ(body.at("lines").size(), 2u);
    EXPECT_EQ(body.at("logPath").get<std::string>(), mizar_diagnostics::redact_home_path(tmp_log.string()));
    EXPECT_TRUE(body.at("redacted").get<bool>());
    const auto full = client->request("GET", "/api/logs?format=json&tail=50", "", token_hdr);
    const auto safe_lines = json::parse(full->content.string()).at("lines").dump();
    EXPECT_EQ(safe_lines.find("sensitive-fixture-value"), std::string::npos);
    EXPECT_NE(safe_lines.find("[REDACTED]"), std::string::npos);

    // ?from=&until= returns what was written in that period, in local time like the log itself.
    std::tm local {};
    local.tm_year = 2026 - 1900;
    local.tm_mon = 11;
    local.tm_mday = 20;
    local.tm_hour = 18;
    local.tm_isdst = -1;
    const auto start_ms = static_cast<std::int64_t>(std::mktime(&local)) * 1000;
    const auto period = [&](std::int64_t from, std::int64_t until) {
      const auto resp = client->request("GET", std::format("/api/logs?format=json&from={}&until={}", from, until), "", token_hdr);
      return json::parse(resp->content.string()).at("lines");
    };
    const auto first_two = period(start_ms, start_ms + 1000);
    ASSERT_EQ(first_two.size(), 2u);
    EXPECT_NE(first_two[0].get<std::string>().find("line 1"), std::string::npos);
    EXPECT_EQ(first_two.dump().find(token), std::string::npos);
    EXPECT_TRUE(period(start_ms - 60'000, start_ms - 1).empty());
    EXPECT_TRUE(period(start_ms + 1000, start_ms).empty());
    // Anything that is not a time is ignored, like an invalid tail.
    const auto invalid = client->request("GET", "/api/logs?format=json&tail=2&from=x&until=99999999999999999999", "", token_hdr);
    EXPECT_EQ(json::parse(invalid->content.string()).at("lines").size(), 2u);
  }

  // Exported diagnostics carry what was logged shortly before this process started.
  {
    const auto diagnostics = [&]() {
      return json::parse(client->request("GET", "/api/diagnostics", "", token_hdr)->content.string());
    };
    const auto earlier = std::time(nullptr) - diagnostics().at("uptimeSeconds").get<std::int64_t>() - 60;
    const auto earlier_time = static_cast<std::time_t>(earlier);
    std::tm local {};
    localtime_r(&earlier_time, &local);
    std::ofstream(tmp_log, std::ios::app) << std::put_time(&local, "[%Y-%m-%d %H:%M:%S.000]: ") << "Error: before the restart\n";
    const auto previous = diagnostics().at("logs").at("previousLines");
    ASSERT_EQ(previous.size(), 1u);
    EXPECT_NE(previous[0].get<std::string>().find("before the restart"), std::string::npos);
  }

  // A long period keeps its beginning and its end.
  {
    const auto long_log = test_dir / "mizar_long_period.log";
    std::ofstream out(long_log);
    for (int i = 0; i < 20; ++i) {
      out << std::format("[2026-12-20 18:00:00.{:03}]: Info: entry {}\n", i, i) << "  detail\n";
    }
    out.close();
    std::tm local {};
    local.tm_year = 2026 - 1900;
    local.tm_mon = 11;
    local.tm_mday = 20;
    local.tm_hour = 18;
    local.tm_isdst = -1;
    const auto start_ms = static_cast<std::int64_t>(std::mktime(&local)) * 1000;
    const auto lines = mizar_diagnostics::read_log_lines_between(long_log.string(), start_ms, start_ms + 999, 11);
    ASSERT_EQ(lines.size(), 11u);
    EXPECT_NE(lines.front().find("entry 0"), std::string::npos);
    EXPECT_EQ(lines[5], "... 30 lines left out ...");
    EXPECT_EQ(lines.back(), "  detail");
    EXPECT_NE(lines[9].find("entry 19"), std::string::npos);
  }

  // SPA routes serve 200 without forced redirect to /login or /welcome even when unconfigured/unauthenticated.
  {
    const std::string saved_user = config::sunshine.username;
    config::sunshine.username.clear();
    auto restore_user = util::fail_guard([&]() {
      config::sunshine.username = saved_user;
    });
    for (const char *route : {"/", "/overview", "/devices", "/apps", "/settings", "/diagnostics", "/logs", "/setup", "/login", "/welcome"}) {
      const auto resp = client->request("GET", route);
      EXPECT_EQ(resp->status_code, "200 OK") << "route=" << route;
    }

    // Valid loopback local token remains authenticated even before password setup,
    // while accurately reporting remoteAccessEnabled=false until remote credentials exist.
    const auto auth_resp = client->request("GET", "/api/auth/status", "", token_hdr);
    ASSERT_EQ(auth_resp->status_code, "200 OK");
    const auto auth_body = json::parse(auth_resp->content.string());
    EXPECT_TRUE(auth_body.at("authenticated").get<bool>());
    EXPECT_EQ(auth_body.at("authMethod").get<std::string>(), "local-token");
    EXPECT_FALSE(auth_body.at("credentialsConfigured").get<bool>());
    EXPECT_FALSE(auth_body.at("remoteAccessEnabled").get<bool>());

    const auto status_resp = client->request("GET", "/api/status", "", token_hdr);
    ASSERT_EQ(status_resp->status_code, "200 OK");
    const auto status_body = json::parse(status_resp->content.string());
    EXPECT_FALSE(status_body.at("credentialsConfigured").get<bool>());
    EXPECT_FALSE(status_body.at("remoteAccessEnabled").get<bool>());

    // Unauthenticated login and /play stay closed while remote access is deferred.
    SimpleWeb::CaseInsensitiveMultimap login_hdr {
      {"Content-Type", "application/json"},
      {"Origin", same_origin},
      {"Sec-Fetch-Site", "same-origin"},
    };
    EXPECT_EQ(
      client->request("POST", "/api/login", json {{"username", "admin"}, {"password", "pass"}}.dump(), login_hdr)->status_code,
      "400 Bad Request"
    );
    EXPECT_EQ(client->request("GET", "/play")->status_code, "307 Temporary Redirect");
  }

  // Image route rejects path traversal cleanly.
  {
    const auto resp = client->request("GET", "/images/../index.html");
    EXPECT_TRUE(resp->status_code == "400 Bad Request" || resp->status_code == "404 Not Found");
  }
}

TEST_F(ConfigHttpTest, InitialAdminSetupRequiresTrustedLoopbackLocalToken) {
  using json = nlohmann::json;

  // Simulate a fresh unconfigured instance exposed to LAN/WAN so auth enforcement is tested independently of origin filter.
  http::origin_web_ui_allowed = net::WAN;
  config::sunshine.username.clear();
  config::sunshine.password.clear();
  config::sunshine.salt.clear();
  std::error_code rm_ec;
  std::filesystem::remove(config::sunshine.credentials_file, rm_ec);

  const auto token_file = test_dir / "initial-setup-local-auth.token";
  ::setenv("MIZAR_LOCAL_TOKEN_FILE", token_file.c_str(), 1);
  ASSERT_TRUE(confighttp::local_auth_token::initialize());
  auto cleanup_token = util::fail_guard([]() {
    confighttp::local_auth_token::cleanup();
    ::unsetenv("MIZAR_LOCAL_TOKEN_FILE");
  });

  std::ifstream token_in(token_file, std::ios::binary);
  const std::string token((std::istreambuf_iterator<char>(token_in)), std::istreambuf_iterator<char>());
  ASSERT_EQ(token.size(), 64u);

  const std::string same_origin = std::format("https://localhost:{}", port);
  const std::string setup_payload = json {
    {"currentUsername", ""},
    {"currentPassword", ""},
    {"newUsername", "firstadmin"},
    {"newPassword", "StrongPass!123"},
    {"confirmNewPassword", "StrongPass!123"},
  }
                                      .dump();

  // 1. Remote/LAN initial setup requests must be rejected regardless of missing token, spoofed forwarding headers, or even a leaked local token.
  {
    const SimpleWeb::CaseInsensitiveMultimap empty_hdrs;
    const SimpleWeb::CaseInsensitiveMultimap spoofed_hdrs {{"X-Forwarded-For", "127.0.0.1"}};
    const SimpleWeb::CaseInsensitiveMultimap valid_token_hdrs {{"X-Mizar-Local-Token", token}};
    const SimpleWeb::CaseInsensitiveMultimap spoofed_with_token {
      {"X-Forwarded-For", "127.0.0.1"},
      {"X-Mizar-Local-Token", token},
    };
    for (const char *remote_ip : {"192.168.1.50", "10.0.0.25", "172.16.0.10", "203.0.113.10", "::ffff:192.168.1.50", "fe80::1"}) {
      EXPECT_FALSE(confighttp::is_request_authorized_for_initial_setup(empty_hdrs, remote_ip)) << "remote_ip=" << remote_ip;
      EXPECT_FALSE(confighttp::is_request_authorized_for_initial_setup(spoofed_hdrs, remote_ip)) << "remote_ip=" << remote_ip;
      EXPECT_FALSE(confighttp::is_request_authorized_for_initial_setup(valid_token_hdrs, remote_ip)) << "remote_ip=" << remote_ip;
      EXPECT_FALSE(confighttp::is_request_authorized_for_initial_setup(spoofed_with_token, remote_ip)) << "remote_ip=" << remote_ip;
    }

    // Loopback addresses only pass when a single valid X-Mizar-Local-Token header is present.
    for (const char *loopback_ip : {"127.0.0.1", "::1", "::ffff:127.0.0.1"}) {
      EXPECT_FALSE(confighttp::is_request_authorized_for_initial_setup(empty_hdrs, loopback_ip)) << "loopback_ip=" << loopback_ip;
      EXPECT_TRUE(confighttp::is_request_authorized_for_initial_setup(valid_token_hdrs, loopback_ip)) << "loopback_ip=" << loopback_ip;
    }
  }

  // 2. Loopback initial setup WITHOUT X-Mizar-Local-Token header must be rejected with 401.
  {
    SimpleWeb::CaseInsensitiveMultimap headers {
      {"Content-Type", "application/json"},
      {"Origin", same_origin},
      {"Sec-Fetch-Site", "same-origin"},
    };
    const auto resp = client->request("POST", "/api/password", setup_payload, headers);
    EXPECT_EQ(resp->status_code, "401 Unauthorized");
    EXPECT_EQ(resp->header.find("www-authenticate"), resp->header.end());
    EXPECT_EQ(resp->header.find("set-cookie"), resp->header.end());
    EXPECT_TRUE(http::get_user_creds().username.empty());
  }

  // 3. Loopback initial setup with WRONG X-Mizar-Local-Token header must be rejected with 401.
  {
    SimpleWeb::CaseInsensitiveMultimap headers {
      {"Content-Type", "application/json"},
      {"Origin", same_origin},
      {"Sec-Fetch-Site", "same-origin"},
      {"X-Mizar-Local-Token", std::string(64, '0')},
    };
    const auto resp = client->request("POST", "/api/password", setup_payload, headers);
    EXPECT_EQ(resp->status_code, "401 Unauthorized");
    EXPECT_TRUE(http::get_user_creds().username.empty());
  }

  // 4. Loopback initial setup with DUPLICATE X-Mizar-Local-Token headers, query token, cookie token, or Basic auth must be rejected with 401.
  {
    SimpleWeb::CaseInsensitiveMultimap dup_headers {
      {"Content-Type", "application/json"},
      {"Origin", same_origin},
      {"Sec-Fetch-Site", "same-origin"},
      {"X-Mizar-Local-Token", token},
      {"X-Mizar-Local-Token", token},
    };
    EXPECT_EQ(client->request("POST", "/api/password", setup_payload, dup_headers)->status_code, "401 Unauthorized");

    SimpleWeb::CaseInsensitiveMultimap query_headers {
      {"Content-Type", "application/json"},
      {"Origin", same_origin},
      {"Sec-Fetch-Site", "same-origin"},
    };
    EXPECT_EQ(client->request("POST", "/api/password?X-Mizar-Local-Token=" + token, setup_payload, query_headers)->status_code, "401 Unauthorized");

    SimpleWeb::CaseInsensitiveMultimap cookie_headers {
      {"Content-Type", "application/json"},
      {"Origin", same_origin},
      {"Sec-Fetch-Site", "same-origin"},
      {"Cookie", "X-Mizar-Local-Token=" + token},
    };
    EXPECT_EQ(client->request("POST", "/api/password", setup_payload, cookie_headers)->status_code, "401 Unauthorized");

    SimpleWeb::CaseInsensitiveMultimap basic_headers {
      {"Content-Type", "application/json"},
      {"Origin", same_origin},
      {"Sec-Fetch-Site", "same-origin"},
      {"Authorization", create_auth_header("firstadmin", "StrongPass!123")},
    };
    EXPECT_EQ(client->request("POST", "/api/password", setup_payload, basic_headers)->status_code, "401 Unauthorized");
    EXPECT_TRUE(http::get_user_creds().username.empty());
  }

  // 5. Cross-origin POST with valid loopback local token must still be blocked by CSRF same-origin protection.
  {
    SimpleWeb::CaseInsensitiveMultimap xorigin_headers {
      {"Content-Type", "application/json"},
      {"Origin", "https://evil.example:47990"},
      {"X-Mizar-Local-Token", token},
    };
    EXPECT_EQ(client->request("POST", "/api/password", setup_payload, xorigin_headers)->status_code, "403 Forbidden");
    EXPECT_TRUE(http::get_user_creds().username.empty());
  }

  // 6. Whitespace-only username is rejected even with valid loopback local token.
  {
    SimpleWeb::CaseInsensitiveMultimap headers {
      {"Content-Type", "application/json"},
      {"Origin", same_origin},
      {"Sec-Fetch-Site", "same-origin"},
      {"X-Mizar-Local-Token", token},
    };
    const std::string bad_user_payload = json {
      {"currentUsername", ""},
      {"currentPassword", ""},
      {"newUsername", "   \t  "},
      {"newPassword", "StrongPass!123"},
      {"confirmNewPassword", "StrongPass!123"},
    }
                                           .dump();
    EXPECT_EQ(client->request("POST", "/api/password", bad_user_payload, headers)->status_code, "400 Bad Request");
    EXPECT_TRUE(http::get_user_creds().username.empty());
  }

  // 7. Loopback initial setup with valid X-Mizar-Local-Token succeeds without issuing a cookie.
  SimpleWeb::CaseInsensitiveMultimap valid_headers {
    {"Content-Type", "application/json"},
    {"Origin", same_origin},
    {"Sec-Fetch-Site", "same-origin"},
    {"X-Mizar-Local-Token", token},
  };
  {
    const auto resp = client->request("POST", "/api/password", setup_payload, valid_headers);
    ASSERT_EQ(resp->status_code, "200 OK");
    EXPECT_EQ(resp->header.find("set-cookie"), resp->header.end());
    const auto body = json::parse(resp->content.string());
    EXPECT_TRUE(body.at("status").get<bool>());
    EXPECT_EQ(http::get_user_creds().username, "firstadmin");
  }

  // 8. Duplicate initial setup attempts after credentials exist must be rejected (unauthenticated, local-token, and cookie).
  const std::string attacker_payload = json {
    {"currentUsername", ""},
    {"currentPassword", ""},
    {"newUsername", "attacker"},
    {"newPassword", "HijackPass!999"},
    {"confirmNewPassword", "HijackPass!999"},
  }
                                         .dump();
  {
    SimpleWeb::CaseInsensitiveMultimap unauth_headers {
      {"Content-Type", "application/json"},
      {"Origin", same_origin},
      {"Sec-Fetch-Site", "same-origin"},
    };
    EXPECT_EQ(client->request("POST", "/api/password", attacker_payload, unauth_headers)->status_code, "401 Unauthorized");

    const auto dup_local = client->request("POST", "/api/password", attacker_payload, valid_headers);
    EXPECT_EQ(dup_local->status_code, "400 Bad Request");
    EXPECT_EQ(http::get_user_creds().username, "firstadmin");

    // Verify original admin credentials log in cleanly while attacker credentials fail.
    const auto login_ok = client->request(
      "POST",
      "/api/login",
      json {{"username", "firstadmin"}, {"password", "StrongPass!123"}, {"rememberMe", false}}.dump(),
      unauth_headers
    );
    ASSERT_EQ(login_ok->status_code, "200 OK");
    const std::string session_token = extract_session_cookie_value(login_ok->header);
    ASSERT_EQ(session_token.size(), 64u);

    SimpleWeb::CaseInsensitiveMultimap cookie_headers = unauth_headers;
    cookie_headers.emplace("Cookie", "mizar_session=" + session_token);
    EXPECT_EQ(client->request("POST", "/api/password", attacker_payload, cookie_headers)->status_code, "400 Bad Request");
    EXPECT_EQ(http::get_user_creds().username, "firstadmin");

    const auto login_attacker = client->request(
      "POST",
      "/api/login",
      json {{"username", "attacker"}, {"password", "HijackPass!999"}, {"rememberMe", false}}.dump(),
      unauth_headers
    );
    EXPECT_EQ(login_attacker->status_code, "401 Unauthorized");
  }

  // 9. Legitimate password change via loopback local token with valid current credentials still works.
  {
    const std::string rotate_payload = json {
      {"currentUsername", "firstadmin"},
      {"currentPassword", "StrongPass!123"},
      {"newUsername", "firstadmin"},
      {"newPassword", "RotatedPass!456"},
      {"confirmNewPassword", "RotatedPass!456"},
    }
                                         .dump();
    const auto resp = client->request("POST", "/api/password", rotate_payload, valid_headers);
    ASSERT_EQ(resp->status_code, "200 OK");
    EXPECT_EQ(resp->header.find("set-cookie"), resp->header.end());
  }
}

TEST_F(ConfigHttpTest, InitialAdminSetupConcurrentRaceAllowsExactlyOneWinner) {
  using json = nlohmann::json;

  config::sunshine.username.clear();
  config::sunshine.password.clear();
  config::sunshine.salt.clear();
  std::error_code rm_ec;
  std::filesystem::remove(config::sunshine.credentials_file, rm_ec);

  const auto token_file = test_dir / "race-setup-local-auth.token";
  ::setenv("MIZAR_LOCAL_TOKEN_FILE", token_file.c_str(), 1);
  ASSERT_TRUE(confighttp::local_auth_token::initialize());
  auto cleanup_token = util::fail_guard([]() {
    confighttp::local_auth_token::cleanup();
    ::unsetenv("MIZAR_LOCAL_TOKEN_FILE");
  });

  std::ifstream token_in(token_file, std::ios::binary);
  const std::string token((std::istreambuf_iterator<char>(token_in)), std::istreambuf_iterator<char>());
  ASSERT_EQ(token.size(), 64u);

  const std::string same_origin = std::format("https://localhost:{}", port);
  constexpr int kRacers = 6;

  std::mutex start_mtx;
  std::condition_variable start_cv;
  int ready_count = 0;
  bool go = false;

  std::atomic<int> success_count {0};
  std::atomic<int> rejected_count {0};
  std::mutex winner_mtx;
  std::string winning_user;
  std::string winning_pass;

  std::vector<std::thread> workers;
  workers.reserve(kRacers);
  for (int i = 0; i < kRacers; ++i) {
    workers.emplace_back([&, i]() {
      SimpleWeb::Client<SimpleWeb::HTTPS> local_client(std::format("localhost:{}", port), false);
      const std::string user = std::format("racer_{}", i);
      const std::string pass = std::format("Pass_{}_!234", i);
      const std::string payload = json {
        {"currentUsername", ""},
        {"currentPassword", ""},
        {"newUsername", user},
        {"newPassword", pass},
        {"confirmNewPassword", pass},
      }
                                    .dump();
      SimpleWeb::CaseInsensitiveMultimap headers {
        {"Content-Type", "application/json"},
        {"Origin", same_origin},
        {"Sec-Fetch-Site", "same-origin"},
        {"X-Mizar-Local-Token", token},
      };

      {
        std::unique_lock<std::mutex> lk(start_mtx);
        ++ready_count;
        start_cv.notify_all();
        start_cv.wait(lk, [&]() {
          return go;
        });
      }

      const auto resp = local_client.request("POST", "/api/password", payload, headers);
      if (resp && resp->status_code == "200 OK") {
        const auto body = json::parse(resp->content.string());
        if (body.value("status", false)) {
          ++success_count;
          std::lock_guard<std::mutex> lk(winner_mtx);
          winning_user = user;
          winning_pass = pass;
        }
      } else if (resp && resp->status_code == "400 Bad Request") {
        ++rejected_count;
      }
    });
  }

  {
    std::unique_lock<std::mutex> lk(start_mtx);
    start_cv.wait(lk, [&]() {
      return ready_count == kRacers;
    });
    go = true;
    start_cv.notify_all();
  }

  for (auto &t : workers) {
    t.join();
  }

  EXPECT_EQ(success_count.load(), 1);
  EXPECT_EQ(rejected_count.load(), kRacers - 1);
  ASSERT_FALSE(winning_user.empty());
  EXPECT_EQ(http::get_user_creds().username, winning_user);

  // Confirm the winning credentials authenticate cleanly over /api/login.
  SimpleWeb::CaseInsensitiveMultimap login_headers {
    {"Content-Type", "application/json"},
    {"Origin", same_origin},
    {"Sec-Fetch-Site", "same-origin"},
  };
  const auto login_resp = client->request(
    "POST",
    "/api/login",
    json {{"username", winning_user}, {"password", winning_pass}, {"rememberMe", false}}.dump(),
    login_headers
  );
  EXPECT_EQ(login_resp->status_code, "200 OK");

#ifdef __APPLE__
  // Verify Unix socket IPC setup_credentials also rejects duplicate initial setup via the shared mutation lock.
  char dir_tpl[] = "/tmp/mizar-05a-ipc.XXXXXX";
  ASSERT_NE(::mkdtemp(dir_tpl), nullptr);
  const std::filesystem::path ipc_dir(dir_tpl);
  const std::string sock_path = (ipc_dir / "control.sock").string();
  auto cleanup_ipc = util::fail_guard([&]() {
    std::error_code ec;
    std::filesystem::remove_all(ipc_dir, ec);
  });

  auto ctrl_server = local_control::start_default(sock_path, "0.3.0-test", nullptr);
  ASSERT_NE(ctrl_server, nullptr);

  const int fd = ::socket(AF_UNIX, SOCK_STREAM, 0);
  ASSERT_GE(fd, 0);
  struct sockaddr_un addr {};
  addr.sun_family = AF_UNIX;
  std::memcpy(addr.sun_path, sock_path.c_str(), sock_path.size() + 1);
  ASSERT_EQ(::connect(fd, reinterpret_cast<struct sockaddr *>(&addr), sizeof(addr)), 0);
  const std::string ipc_req = R"({"cmd":"setup_credentials","username":"ipc_attacker","password":"ipc_password"})" "\n";
  ASSERT_EQ(::send(fd, ipc_req.data(), ipc_req.size(), 0), static_cast<ssize_t>(ipc_req.size()));
  std::string ipc_raw;
  char buf[512];
  for (;;) {
    const ssize_t n = ::recv(fd, buf, sizeof(buf), 0);
    if (n <= 0) {
      break;
    }
    ipc_raw.append(buf, static_cast<std::size_t>(n));
    if (ipc_raw.find('\n') != std::string::npos) {
      break;
    }
  }
  ::close(fd);
  ASSERT_FALSE(ipc_raw.empty());
  const auto ipc_reply = json::parse(ipc_raw);
  EXPECT_FALSE(ipc_reply.at("ok").get<bool>());
  EXPECT_EQ(http::get_user_creds().username, winning_user);
#endif
}

TEST_F(ConfigHttpTest, PlaySessionScopeIsIsolatedFromAdminRoutesAndRevokesImmediately) {
  using json = nlohmann::json;

  const std::string same_origin = std::format("https://localhost:{}", port);
  SimpleWeb::CaseInsensitiveMultimap json_headers {
    {"Content-Type", "application/json"},
    {"Origin", same_origin},
    {"Sec-Fetch-Site", "same-origin"},
  };

  // Unknown session scope is rejected with 400.
  {
    const auto resp = client->request(
      "POST",
      "/api/login",
      json {{"username", "testuser"}, {"password", "testpass"}, {"scope", "superuser"}}.dump(),
      json_headers
    );
    EXPECT_EQ(resp->status_code, "400 Bad Request");
  }

  // Acquire a streaming-only /play session cookie.
  std::string play_token;
  {
    const auto resp = client->request(
      "POST",
      "/api/login",
      json {{"username", "testuser"}, {"password", "testpass"}, {"rememberMe", true}, {"scope", "play"}}.dump(),
      json_headers
    );
    ASSERT_EQ(resp->status_code, "200 OK");
    const auto body = json::parse(resp->content.string());
    EXPECT_TRUE(body.at("status").get<bool>());
    EXPECT_EQ(body.at("scope").get<std::string>(), "play");
    play_token = extract_session_cookie_value(resp->header);
    ASSERT_EQ(play_token.size(), 64u);
  }

  SimpleWeb::CaseInsensitiveMultimap play_headers {
    {"Content-Type", "application/json"},
    {"Cookie", "mizar_session=" + play_token},
    {"Origin", same_origin},
    {"Sec-Fetch-Site", "same-origin"},
  };

  // Auth status accurately reports play scope with canAdmin=false and canStream=true.
  {
    const auto resp = client->request("GET", "/api/auth/status", "", play_headers);
    ASSERT_EQ(resp->status_code, "200 OK");
    const auto body = json::parse(resp->content.string());
    EXPECT_TRUE(body.at("authenticated").get<bool>());
    EXPECT_EQ(body.at("sessionScope").get<std::string>(), "play");
    EXPECT_FALSE(body.at("canAdmin").get<bool>());
    EXPECT_TRUE(body.at("canStream").get<bool>());
  }

  // Play session can access /play streaming endpoints and sandboxed file listing.
  {
    const auto cfg = client->request("GET", "/api/webrtc/config", "", play_headers);
    ASSERT_EQ(cfg->status_code, "200 OK");
    EXPECT_FALSE(json::parse(cfg->content.string()).at("capabilities").at("canConfigureUploadDir").get<bool>());
    EXPECT_EQ(client->request("GET", "/api/files/list", "", play_headers)->status_code, "200 OK");
  }

  // Play session MUST be strictly forbidden (403) from all admin config, pairing, app, password, diagnostics, and lifecycle endpoints.
  {
    for (const char *admin_get : {"/api/config", "/api/status", "/api/doctor", "/api/diagnostics", "/api/logs", "/api/history", "/api/clients/list", "/api/apps"}) {
      EXPECT_EQ(client->request("GET", admin_get, "", play_headers)->status_code, "403 Forbidden") << "GET " << admin_get;
    }

    const std::string empty_json = "{}";
    for (const char *admin_post : {
           "/api/config",
           "/api/pin",
           "/api/clients/unpair",
           "/api/clients/unpair-all",
           "/api/clients/scale",
           "/api/clients/update",
           "/api/apps",
           "/api/apps/close",
           "/api/history",
           "/api/apps/launch",
           "/api/apps/reorder",
           "/api/files/config",
           "/api/password",
           "/api/restart",
           "/api/shutdown",
           "/api/sessions/disconnect",
           "/api/sessions/disconnect-all",
           "/api/reset-display-device-persistence",
           "/api/auth/revoke-session",
           "/api/auth/rename-browser",
           "/api/auth/revoke-others",
           "/api/auth/revoke-sessions",
         }) {
      EXPECT_EQ(client->request("POST", admin_post, empty_json, play_headers)->status_code, "403 Forbidden") << "POST " << admin_post;
    }
    EXPECT_EQ(client->request("DELETE", "/api/apps/0", "", play_headers)->status_code, "403 Forbidden");
  }

  // Play session scope persists across session store reload from disk.
  confighttp::reload_web_sessions();
  EXPECT_EQ(client->request("GET", "/api/webrtc/config", "", play_headers)->status_code, "200 OK");
  EXPECT_EQ(client->request("GET", "/api/config", "", play_headers)->status_code, "403 Forbidden");

  // Acquire an admin session cookie and immediately revoke ALL browser sessions via /api/auth/revoke-sessions.
  std::string admin_token;
  {
    const auto resp = client->request(
      "POST",
      "/api/login",
      json {{"username", "testuser"}, {"password", "testpass"}, {"rememberMe", true}, {"scope", "admin"}}.dump(),
      json_headers
    );
    ASSERT_EQ(resp->status_code, "200 OK");
    admin_token = extract_session_cookie_value(resp->header);
    ASSERT_EQ(admin_token.size(), 64u);
  }
  SimpleWeb::CaseInsensitiveMultimap admin_headers {
    {"Content-Type", "application/json"},
    {"Cookie", "mizar_session=" + admin_token},
    {"Origin", same_origin},
    {"Sec-Fetch-Site", "same-origin"},
  };
  EXPECT_EQ(client->request("GET", "/api/config", "", admin_headers)->status_code, "200 OK");

  {
    const auto listing = client->request("GET", "/api/clients/list", "", admin_headers);
    ASSERT_EQ(listing->status_code, "200 OK");
    const auto rows = json::parse(listing->content.string()).at("browserSessions");
    ASSERT_EQ(rows.size(), 2u);
    EXPECT_EQ(rows.dump().find(admin_token), std::string::npos);
    EXPECT_EQ(rows.dump().find("token_hash"), std::string::npos);
    const auto play = std::ranges::find_if(rows, [](const auto &row) { return row.at("scope") == "play"; });
    ASSERT_NE(play, rows.end());
    EXPECT_FALSE(play->at("current").get<bool>());
    const auto target = json {{"id", play->at("id")}}.dump();
    EXPECT_EQ(client->request("POST", "/api/auth/revoke-session", target, admin_headers)->status_code, "200 OK");
    EXPECT_EQ(client->request("GET", "/api/webrtc/config", "", play_headers)->status_code, "401 Unauthorized");
    EXPECT_EQ(client->request("GET", "/api/config", "", admin_headers)->status_code, "200 OK");
    EXPECT_EQ(client->request("POST", "/api/auth/revoke-session", target, admin_headers)->status_code, "404 Not Found");
  }
  {
    const auto revoke_resp = client->request("POST", "/api/auth/revoke-sessions", "{}", admin_headers);
    ASSERT_EQ(revoke_resp->status_code, "200 OK");
    EXPECT_NE(revoke_resp->header.find("set-cookie"), revoke_resp->header.end());
  }

  // Both play and admin cookies are immediately rejected with 401 after revocation.
  EXPECT_EQ(client->request("GET", "/api/webrtc/config", "", play_headers)->status_code, "401 Unauthorized");
  EXPECT_EQ(client->request("GET", "/api/config", "", admin_headers)->status_code, "401 Unauthorized");
}

TEST_F(ConfigHttpTest, ClipboardAndFileTransferSwitchesEnforceImmediatelyAndBlockTraversal) {
  using json = nlohmann::json;

  const std::string saved_config_file = config::sunshine.config_file;
  const bool saved_clipboard_sync = config::input.clipboard_sync;
  const bool saved_web_file_transfer = config::sunshine.web_file_transfer;
  const bool saved_allow_home = config::sunshine.web_files_allow_home;
  const auto tmp_conf = test_dir / "security_switches_test.conf";
  config::sunshine.config_file = tmp_conf.string();
  config::input.clipboard_sync = true;
  config::sunshine.web_file_transfer = true;
  config::sunshine.web_files_allow_home = false;

  const auto token_file = test_dir / "switches-local-auth.token";
  ::setenv("MIZAR_LOCAL_TOKEN_FILE", token_file.c_str(), 1);
  ASSERT_TRUE(confighttp::local_auth_token::initialize());

  auto restore_state = util::fail_guard([&]() {
    config::sunshine.config_file = saved_config_file;
    config::input.clipboard_sync = saved_clipboard_sync;
    config::sunshine.web_file_transfer = saved_web_file_transfer;
    config::sunshine.web_files_allow_home = saved_allow_home;
    confighttp::local_auth_token::cleanup();
    ::unsetenv("MIZAR_LOCAL_TOKEN_FILE");
  });

  const std::string same_origin = std::format("https://localhost:{}", port);
  SimpleWeb::CaseInsensitiveMultimap admin_headers {
    {"Content-Type", "application/json"},
    {"Authorization", create_auth_header("testuser", "testpass")},
    {"Origin", same_origin},
    {"Sec-Fetch-Site", "same-origin"},
  };

  clipboard::bridge_t::instance().enqueue_outbound(clipboard::broadcast_session, {1, 2, 3});
  // 1. Disabling clipboard_sync and web_file_transfer via POST /api/config takes effect immediately in-memory.
  {
    const auto resp = client->request(
      "POST",
      "/api/config",
      json {{"clipboard_sync", "disabled"}, {"web_file_transfer", "disabled"}}.dump(),
      admin_headers
    );
    ASSERT_EQ(resp->status_code, "200 OK");
    EXPECT_FALSE(config::input.clipboard_sync);
    EXPECT_FALSE(clipboard::available());
    std::deque<clipboard::outbound_msg_t> pending;
    clipboard::bridge_t::instance().drain_outbound(pending);
    EXPECT_TRUE(pending.empty());
    EXPECT_FALSE(config::sunshine.web_file_transfer);
  }

  // /api/webrtc/config accurately advertises both features disabled.
  {
    const auto resp = client->request("GET", "/api/webrtc/config", "", admin_headers);
    ASSERT_EQ(resp->status_code, "200 OK");
    const auto body = json::parse(resp->content.string());
    EXPECT_FALSE(body.at("clipboardEnabled").get<bool>());
    EXPECT_FALSE(body.at("fileTransferEnabled").get<bool>());
    EXPECT_FALSE(body.at("capabilities").at("clipboard").get<bool>());
    EXPECT_FALSE(body.at("capabilities").at("fileTransfer").get<bool>());
    EXPECT_TRUE(body.at("capabilities").at("canConfigureUploadDir").get<bool>());
  }

  // Clipboard endpoints immediately return 403 clipboard_sync_disabled.
  {
    SimpleWeb::CaseInsensitiveMultimap png_headers = admin_headers;
    png_headers.erase("Content-Type");
    png_headers.emplace("Content-Type", "image/png");
    const auto post_resp = client->request("POST", "/api/webrtc/clipboard/blob", "fake-png", png_headers);
    EXPECT_EQ(post_resp->status_code, "403 Forbidden");
    EXPECT_EQ(json::parse(post_resp->content.string()).at("error").get<std::string>(), "clipboard_sync_disabled");

    const auto get_resp = client->request("GET", "/api/webrtc/clipboard/blob/nonexistent-id", "", admin_headers);
    EXPECT_EQ(get_resp->status_code, "403 Forbidden");
    EXPECT_EQ(json::parse(get_resp->content.string()).at("error").get<std::string>(), "clipboard_sync_disabled");
  }

  // ALL /api/files/* endpoints immediately return 403 file_transfer_disabled.
  {
    const auto list_resp = client->request("GET", "/api/files/list", "", admin_headers);
    EXPECT_EQ(list_resp->status_code, "403 Forbidden");
    EXPECT_EQ(json::parse(list_resp->content.string()).at("error").get<std::string>(), "file_transfer_disabled");

    const auto dl_resp = client->request("GET", "/api/files/download?path=test.txt", "", admin_headers);
    EXPECT_EQ(dl_resp->status_code, "403 Forbidden");

    const auto init_resp = client->request(
      "POST",
      "/api/files/upload/init",
      json {{"dir", ""}, {"filename", "a.txt"}, {"size", 4}}.dump(),
      admin_headers
    );
    EXPECT_EQ(init_resp->status_code, "403 Forbidden");

    SimpleWeb::CaseInsensitiveMultimap bin_headers = admin_headers;
    bin_headers.erase("Content-Type");
    bin_headers.emplace("Content-Type", "application/octet-stream");
    EXPECT_EQ(client->request("POST", "/api/files/upload/chunk?uploadId=u1&offset=0", "data", bin_headers)->status_code, "403 Forbidden");
    EXPECT_EQ(client->request("POST", "/api/files/upload/finish", json {{"uploadId", "u1"}}.dump(), admin_headers)->status_code, "403 Forbidden");
    EXPECT_EQ(client->request("POST", "/api/files/upload/abort", json {{"uploadId", "u1"}}.dump(), admin_headers)->status_code, "403 Forbidden");
    EXPECT_EQ(client->request("POST", "/api/files/config", json {{"defaultDir", ""}}.dump(), admin_headers)->status_code, "403 Forbidden");
  }

  // 2. Re-enabling web_file_transfer restores sandboxed listing while strictly rejecting path traversal outside sandbox.
  {
    const auto resp = client->request(
      "POST",
      "/api/config",
      json {{"web_file_transfer", "enabled"}}.dump(),
      admin_headers
    );
    ASSERT_EQ(resp->status_code, "200 OK");
    EXPECT_TRUE(config::sunshine.web_file_transfer);

    EXPECT_EQ(client->request("GET", "/api/files/list", "", admin_headers)->status_code, "200 OK");

    const auto trav_list = client->request("GET", "/api/files/list?path=..%2F..%2Fetc", "", admin_headers);
    EXPECT_TRUE(trav_list->status_code == "400 Bad Request" || trav_list->status_code == "403 Forbidden")
      << "status=" << trav_list->status_code;

    const auto trav_dl = client->request("GET", "/api/files/download?path=..%2F..%2Fetc%2Fpasswd", "", admin_headers);
    EXPECT_TRUE(trav_dl->status_code == "400 Bad Request" || trav_dl->status_code == "403 Forbidden")
      << "status=" << trav_dl->status_code;

    // Attempting to access local-auth.token or escape via absolute path is rejected.
    const auto abs_dl = client->request("GET", "/api/files/download?path=" + http::url_escape(token_file.string()), "", admin_headers);
    EXPECT_TRUE(abs_dl->status_code == "400 Bad Request" || abs_dl->status_code == "403 Forbidden")
      << "status=" << abs_dl->status_code;
  }
}

TEST(AssetsDirResolutionTest, BundledExecutableAlwaysUsesBundleResourcesWithoutFallback) {
  EXPECT_EQ(
    platf::assets_dir_for_executable("/Applications/Mizar.app/Contents/MacOS/mizar-core"),
    std::filesystem::path("/Applications/Mizar.app/Contents/Resources/assets")
  );
  EXPECT_EQ(
    platf::assets_dir_for_executable("/nonexistent/Custom.app/Contents/MacOS/mizar-core"),
    std::filesystem::path("/nonexistent/Custom.app/Contents/Resources/assets")
  );
  EXPECT_EQ(
    platf::assets_dir_for_executable("/tmp/mizar/build/mizar-core"),
    std::filesystem::path(SUNSHINE_ASSETS_DIR)
  );
}

TEST(MizarDiagnosticsTest, RedactionTailAndLoopbackEndpointsWorkDirectly) {
  EXPECT_TRUE(mizar_diagnostics::is_sensitive_diagnostic_config_key("webrtc_ice_servers"));
  EXPECT_TRUE(mizar_diagnostics::is_sensitive_diagnostic_config_key("API_KEY"));
  EXPECT_FALSE(mizar_diagnostics::is_sensitive_diagnostic_config_key("min_threads"));

  const std::string redacted = mizar_diagnostics::redact_diagnostic_text("prefix token=supersecret trailing");
  EXPECT_EQ(redacted, "prefix [REDACTED]");
  const std::string turn_redacted = mizar_diagnostics::redact_diagnostic_text("ice turns:user:pass@turn.example.com:443");
  EXPECT_EQ(turn_redacted, "ice [REDACTED]");

  const auto tmp_log = std::filesystem::temp_directory_path() / "mizar_diag_tail_test.log";
  {
    std::ofstream out(tmp_log, std::ios::binary);
    out << "line1\r\nline2\nline3\r\nline4\n";
  }
  const auto lines = mizar_diagnostics::read_log_lines_tail(tmp_log.string(), 2);
  std::error_code ec;
  std::filesystem::remove(tmp_log, ec);
  ASSERT_EQ(lines.size(), 2u);
  EXPECT_EQ(lines[0], "line3");
  EXPECT_EQ(lines[1], "line4");

  const auto endpoints = mizar_diagnostics::discover_endpoints(47990);
  ASSERT_TRUE(endpoints.is_array());
  ASSERT_FALSE(endpoints.empty());
  EXPECT_EQ(endpoints[0].at("kind"), "loopback");
  EXPECT_EQ(endpoints[0].at("playUrl"), "https://127.0.0.1:47990/play");
}

TEST(MizarDiagnosticsTest, SummarizesOnlyOwnCrashReportsNewestFirst) {
  const auto dir = std::filesystem::temp_directory_path() / "mizar_crash_reports_test";
  std::filesystem::remove_all(dir);
  std::filesystem::create_directories(dir);
  const auto now = std::filesystem::file_time_type::clock::now();
  const auto write = [&](const std::string &name, const std::string &process, std::chrono::hours age, const std::string &body) {
    std::ofstream(dir / name) << nlohmann::json {{"app_name", process}, {"app_version", "0.3.0"}, {"timestamp", "2026-12-25 23:10:04.00 +0800"}}.dump() << '\n'
                              << body;
    std::filesystem::last_write_time(dir / name, now - age);
  };
  const std::string body = R"({"userID":501,"procPath":"/Users/someone/mizar-core",
    "exception":{"type":"EXC_BAD_ACCESS","signal":"SIGSEGV","subtype":"KERN_INVALID_ADDRESS at 0x0"},"faultingThread":1,
    "threads":[{"frames":[{"symbol":"idle","imageOffset":1}]},{"frames":[{"symbol":"stream::send","imageOffset":2},{"imageOffset":255}]}]})";
  write("mizar-core-2026-12-25-231004.ips", "mizar-core", std::chrono::hours(2), body);
  write("Mizar-2026-12-25-231200.ips", "Mizar", std::chrono::hours(1), R"({"exception":{"type":"EXC_CRASH","signal":"SIGABRT"},"faultingThread":0,"threads":[{"frames":[]}]})");
  write("vd_helper-2026-12-25-231300.ips", "vd_helper", std::chrono::hours(0), "truncated {");
  write("Safari-2026-12-25-231400.ips", "Safari", std::chrono::hours(0), body);

  const auto crashes = mizar_diagnostics::recent_crashes(dir);
  EXPECT_EQ(mizar_diagnostics::recent_crashes(dir, 1).size(), 1u);
  std::filesystem::remove_all(dir);
  ASSERT_EQ(crashes.size(), 2u);
  EXPECT_EQ(crashes[0].at("process"), "Mizar");
  EXPECT_EQ(crashes[0].at("detail"), "");
  EXPECT_EQ(crashes[1].at("signal"), "SIGSEGV");
  EXPECT_EQ(crashes[1].at("frames"), nlohmann::json::array({"stream::send", "+0xff"}));
  EXPECT_EQ(crashes[1].dump().find("someone"), std::string::npos);
  EXPECT_TRUE(mizar_diagnostics::recent_crashes(dir).empty());
}

TEST(ConfigHttpWebDirTest, HonorsValidEnvOverrideAndFallsBackOtherwise) {
  struct EnvGuard {
    std::string key;
    std::optional<std::string> prev;
    explicit EnvGuard(std::string k):
        key(std::move(k)) {
      if (const char *v = std::getenv(key.c_str())) {
        prev = v;
      }
    }
    ~EnvGuard() {
      if (prev) {
        setenv(key.c_str(), prev->c_str(), 1);
      } else {
        unsetenv(key.c_str());
      }
    }
  } guard("MIZAR_WEB_DIR");

  unsetenv("MIZAR_WEB_DIR");
  const auto default_dir = confighttp::web_dir();
  EXPECT_EQ(default_dir.filename(), "web");

  const auto tmp_dir = std::filesystem::temp_directory_path() / "mizar_web_dir_override_test";
  std::error_code ec;
  std::filesystem::create_directories(tmp_dir, ec);
  ASSERT_FALSE(ec);
  setenv("MIZAR_WEB_DIR", tmp_dir.c_str(), 1);
  EXPECT_EQ(confighttp::web_dir(), std::filesystem::weakly_canonical(tmp_dir, ec));

  const auto missing_dir = tmp_dir / "does_not_exist";
  setenv("MIZAR_WEB_DIR", missing_dir.c_str(), 1);
  EXPECT_EQ(confighttp::web_dir(), default_dir);

  std::filesystem::remove_all(tmp_dir, ec);
}
