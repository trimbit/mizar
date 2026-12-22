/**
 * @file src/confighttp.cpp
 * @brief Definitions for the Web UI Config HTTP server.
 *
 * @todo Authentication, better handling of routes common to nvhttp, cleanup
 */
#define BOOST_BIND_GLOBAL_PLACEHOLDERS

#include "mizar_build_version.h"

// standard includes
#include <algorithm>
#include <array>
#include <cctype>
#include <cerrno>
#include <charconv>
#include <chrono>
#include <cmath>
#include <cstring>
#include <ctime>
#include <deque>
#include <filesystem>
#include <format>
#include <fstream>
#include <iterator>
#include <limits>
#include <map>
#include <memory>
#include <mutex>
#include <shared_mutex>
#include <numeric>
#include <optional>
#include <regex>
#include <set>
#include <unordered_map>

#ifndef _WIN32
  #include <arpa/inet.h>
  #include <ifaddrs.h>
  #include <net/if.h>
  #include <netinet/in.h>
  #include <sys/stat.h>
  #include <unistd.h>
#endif
#ifdef __APPLE__
  #include <libproc.h>
  #include <mach-o/dyld.h>
  #include "platform/macos/host_metrics.h"
  #include "platform/macos/misc.h"
#endif

// lib includes
#include <boost/algorithm/string.hpp>
#include <boost/asio/ssl/context.hpp>
#include <boost/filesystem.hpp>
#include <nlohmann/json.hpp>
#include <openssl/crypto.h>
#include <Simple-Web-Server/crypto.hpp>
#include <Simple-Web-Server/server_https.hpp>

#ifdef _WIN32
  #include "platform/windows/misc.h"

  #include <vector>
  #include <Windows.h>
#endif

// local includes
#include "clipboard.h"
#include "clipboard_file_offer.h"
#include "config.h"
#include "config_schema.h"
#include "confighttp.h"
#include "crypto.h"
#include "display_device.h"
#include "entry_handler.h"
#include "file_handler.h"
#include "web_files/web_files.h"
#include "globals.h"
#include "httpcommon.h"
#include "local_auth_token.h"
#include "logging.h"
#include "network.h"
#include "nvhttp.h"
#include "platform/common.h"
#include "process.h"
#include "rtsp.h"
#include "browser_client.h"
#include "stream.h"
#include "utility.h"
#include "uuid.h"
#include "video.h"
#include "webrtc_transport.h"

using namespace std::literals;

namespace confighttp {
  namespace fs = std::filesystem;

  class ConfigHttpsServer: public SimpleWeb::Server<SimpleWeb::HTTPS> {
  public:
    using SimpleWeb::Server<SimpleWeb::HTTPS>::Server;

    SSL_CTX *native_ssl_ctx() noexcept {
      return context.native_handle();
    }
  };

  using https_server_t = ConfigHttpsServer;

  class sni_cert_manager_t {
  public:
    void attach(SSL_CTX *base_ctx) {
      if (!base_ctx) {
        return;
      }
      refresh_if_needed(true);
      SSL_CTX_set_tlsext_servername_arg(base_ctx, this);
      SSL_CTX_set_tlsext_servername_callback(base_ctx, &sni_cert_manager_t::sni_callback);
    }

  private:
    static int sni_callback(SSL *ssl, [[maybe_unused]] int *ad, void *arg) {
      auto *self = static_cast<sni_cert_manager_t *>(arg);
      if (!self || !ssl) {
        return SSL_TLSEXT_ERR_OK;
      }
      auto ctx = self->current_context();
      if (ctx) {
        SSL_set_SSL_CTX(ssl, ctx->native_handle());
      }
      return SSL_TLSEXT_ERR_OK;
    }

    std::shared_ptr<boost::asio::ssl::context> current_context() {
      refresh_if_needed(false);
      std::lock_guard lg {mutex_};
      return web_ctx_;
    }

    void refresh_if_needed(bool force) {
      const auto now = std::chrono::steady_clock::now();
      std::string cert_path;
      std::string pkey_path;
      {
        std::lock_guard lg {mutex_};
        if (!force && last_check_ != std::chrono::steady_clock::time_point {} && (now - last_check_) < 5s) {
          return;
        }
        last_check_ = now;
        cert_path = config::nvhttp.web_cert;
        pkey_path = config::nvhttp.web_pkey;
      }

      if (cert_path.empty() || pkey_path.empty()) {
        std::lock_guard lg {mutex_};
        web_ctx_.reset();
        loaded_cert_path_.clear();
        loaded_pkey_path_.clear();
        warned_cert_path_.clear();
        warned_pkey_path_.clear();
        return;
      }

      std::error_code ec_cert;
      std::error_code ec_pkey;
      const bool cert_is_file = fs::is_regular_file(cert_path, ec_cert);
      const bool pkey_is_file = fs::is_regular_file(pkey_path, ec_pkey);
      if (ec_cert || ec_pkey || !cert_is_file || !pkey_is_file) {
        std::lock_guard lg {mutex_};
        web_ctx_.reset();
        loaded_cert_path_.clear();
        loaded_pkey_path_.clear();
        if (warned_cert_path_ != cert_path || warned_pkey_path_ != pkey_path) {
          warned_cert_path_ = cert_path;
          warned_pkey_path_ = pkey_path;
          BOOST_LOG(warning) << "Web UI SNI certificate/key is not a readable regular file: cert="sv << cert_path << ", pkey="sv << pkey_path;
        }
        return;
      }

      const auto cert_mtime = fs::last_write_time(cert_path, ec_cert);
      const auto pkey_mtime = fs::last_write_time(pkey_path, ec_pkey);
      if (ec_cert || ec_pkey) {
        BOOST_LOG(warning) << "Web UI SNI certificate/key not readable: cert="sv << cert_path << ", pkey="sv << pkey_path;
        return;
      }

      {
        std::lock_guard lg {mutex_};
        if (web_ctx_ &&
            loaded_cert_path_ == cert_path &&
            loaded_pkey_path_ == pkey_path &&
            loaded_cert_mtime_ == cert_mtime &&
            loaded_pkey_mtime_ == pkey_mtime) {
          return;
        }
      }

      try {
        auto new_ctx = std::make_shared<boost::asio::ssl::context>(boost::asio::ssl::context::tls_server);
        new_ctx->set_options(boost::asio::ssl::context::no_tlsv1 | boost::asio::ssl::context::no_tlsv1_1);
        new_ctx->use_certificate_chain_file(cert_path);
        new_ctx->use_private_key_file(pkey_path, boost::asio::ssl::context::pem);

        std::lock_guard lg {mutex_};
        web_ctx_ = std::move(new_ctx);
        loaded_cert_path_ = cert_path;
        loaded_pkey_path_ = pkey_path;
        warned_cert_path_.clear();
        warned_pkey_path_.clear();
        loaded_cert_mtime_ = cert_mtime;
        loaded_pkey_mtime_ = pkey_mtime;
        BOOST_LOG(info) << "Loaded Web UI SNI certificate from ["sv << cert_path << ']';
      } catch (const std::exception &e) {
        BOOST_LOG(warning) << "Failed to load Web UI SNI certificate ["sv << cert_path << "]: "sv << e.what();
      }
    }

    std::mutex mutex_;
    std::shared_ptr<boost::asio::ssl::context> web_ctx_;
    std::string loaded_cert_path_;
    std::string loaded_pkey_path_;
    std::string warned_cert_path_;
    std::string warned_pkey_path_;
    fs::file_time_type loaded_cert_mtime_ {};
    fs::file_time_type loaded_pkey_mtime_ {};
    std::chrono::steady_clock::time_point last_check_ {};
  };

  using args_t = SimpleWeb::CaseInsensitiveMultimap;
  using resp_https_t = std::shared_ptr<typename SimpleWeb::ServerBase<SimpleWeb::HTTPS>::Response>;
  using req_https_t = std::shared_ptr<typename SimpleWeb::ServerBase<SimpleWeb::HTTPS>::Request>;

  /**
   * @brief Log the request details.
   * @param request The HTTP request object.
   */
  void print_req(const req_https_t &request) {
    BOOST_LOG(debug) << "METHOD :: "sv << request->method;
    BOOST_LOG(debug) << "DESTINATION :: "sv << request->path;

    for (auto &[name, val] : request->header) {
      if (boost::iequals(name, "Authorization")) {
        BOOST_LOG(debug) << name << " -- CREDENTIALS REDACTED"sv;
      } else if (boost::iequals(name, "Cookie") || boost::iequals(name, "X-Mizar-Browser-ID")) {
        BOOST_LOG(debug) << name << " -- COOKIE REDACTED"sv;
      } else if (boost::iequals(name, local_auth_token::header_name)) {
        BOOST_LOG(debug) << name << " -- LOCAL TOKEN REDACTED"sv;
      } else {
        BOOST_LOG(debug) << name << " -- " << val;
      }
    }

    BOOST_LOG(debug) << " [--] "sv;

    for (auto &[name, val] : request->parse_query_string()) {
      BOOST_LOG(debug) << name << " -- " << val;
    }

    BOOST_LOG(debug) << " [--] "sv;
  }

  /**
   * @brief Send a response.
   * @param response The HTTP response object.
   * @param output_tree The JSON tree to send.
   */
  void send_response(resp_https_t response, const nlohmann::json &output_tree) {
    SimpleWeb::CaseInsensitiveMultimap headers;
    headers.emplace("Content-Type", "application/json");
    headers.emplace("X-Frame-Options", "DENY");
    headers.emplace("Content-Security-Policy", "frame-ancestors 'none';");
    response->write(output_tree.dump(), headers);
  }

  bool check_same_origin(resp_https_t response, req_https_t request);
  // Writers take config_file_mutex first. A file operation sees one root and
  // permission policy from the enable check through the service call.
  std::shared_mutex file_policy_mutex;
  std::atomic<std::uint64_t> file_policy_generation {0};
  web_files::transfer_service_t &web_files_service();

  namespace {
    constexpr std::string_view SESSION_COOKIE_NAME = "mizar_session";
    // Browser storage has a finite lifetime. Refresh it on authenticated page loads.
    // The host grant itself has no time limit.
    constexpr std::int64_t COOKIE_MAX_AGE_SECONDS = 400LL * 24 * 60 * 60;
    constexpr int WEB_SESSION_STORE_VERSION = 3;
    constexpr std::size_t MAX_WEB_SESSIONS = 32;
    constexpr int LOGIN_RATE_LIMIT_WINDOW_SECONDS = 60;
    constexpr std::size_t LOGIN_RATE_LIMIT_MAX_FAILURES = 10;
    constexpr std::size_t LOGIN_RATE_LIMIT_MAX_TRACKED_IPS = 256;

    bool constant_time_equals(std::string_view lhs, std::string_view rhs) {
      if (lhs.size() != rhs.size()) {
        return false;
      }
      if (lhs.empty()) {
        return true;
      }
      return CRYPTO_memcmp(lhs.data(), rhs.data(), lhs.size()) == 0;
    }

    std::int64_t unix_now_seconds() {
      return std::chrono::duration_cast<std::chrono::seconds>(
               std::chrono::system_clock::now().time_since_epoch()
      )
        .count();
    }

    std::string current_creds_fingerprint(const http::user_creds_t &creds) {
      if (creds.username.empty() || creds.password.empty()) {
        return {};
      }
      const std::string material = std::to_string(creds.username.size()) + ":" +
                                   creds.username + ":" +
                                   creds.salt + ":" +
                                   creds.password;
      return util::hex(crypto::hash(material)).to_string();
    }

    std::string current_creds_fingerprint() {
      return current_creds_fingerprint(http::get_user_creds());
    }

    bool verify_user_credentials(
      std::string_view username,
      std::string_view password,
      std::string *matched_username = nullptr
    ) {
      const auto creds = http::get_user_creds();
      if (creds.username.empty() || creds.password.empty()) {
        return false;
      }
      if (username.empty() || password.empty()) {
        return false;
      }
      const auto hash = util::hex(crypto::hash(std::string(password) + creds.salt)).to_string();
      const bool ok = boost::iequals(username, creds.username) &&
                      constant_time_equals(hash, creds.password);
      if (ok && matched_username) {
        *matched_username = creds.username;
      }
      return ok;
    }

    std::string trim_ascii_whitespace(std::string_view value) {
      std::size_t start = 0;
      while (start < value.size() && std::isspace(static_cast<unsigned char>(value[start]))) {
        ++start;
      }
      std::size_t end = value.size();
      while (end > start && std::isspace(static_cast<unsigned char>(value[end - 1]))) {
        --end;
      }
      return std::string(value.substr(start, end - start));
    }

    std::optional<std::string> extract_cookie(const SimpleWeb::CaseInsensitiveMultimap &headers, std::string_view cookie_name) {
      const auto range = headers.equal_range("cookie");
      for (auto it = range.first; it != range.second; ++it) {
        const std::string_view header_val = it->second;
        std::size_t pos = 0;
        while (pos < header_val.size()) {
          const std::size_t semi = header_val.find(';', pos);
          const std::string_view part = (semi == std::string_view::npos)
                                          ? header_val.substr(pos)
                                          : header_val.substr(pos, semi - pos);
          const std::size_t eq = part.find('=');
          if (eq != std::string_view::npos) {
            const std::string name = trim_ascii_whitespace(part.substr(0, eq));
            if (name == cookie_name) {
              std::string val = trim_ascii_whitespace(part.substr(eq + 1));
              if (!val.empty()) {
                return val;
              }
            }
          }
          if (semi == std::string_view::npos) {
            break;
          }
          pos = semi + 1;
        }
      }
      return std::nullopt;
    }

    std::optional<std::string> extract_cookie(const req_https_t &request, std::string_view cookie_name) {
      return extract_cookie(request->header, cookie_name);
    }

    std::string make_session_set_cookie(const std::string &token) {
      std::string cookie = std::string(SESSION_COOKIE_NAME) + "=" + token + "; Path=/; HttpOnly; Secure; SameSite=Lax";
      cookie += "; Max-Age=" + std::to_string(COOKIE_MAX_AGE_SECONDS);
      return cookie;
    }

    std::string make_clear_session_set_cookie() {
      return std::string(SESSION_COOKIE_NAME) + "=; Path=/; HttpOnly; Secure; SameSite=Lax; Max-Age=0; Expires=Thu, 01 Jan 1970 00:00:00 GMT";
    }

    bool is_browser_navigation(const req_https_t &request) {
      const auto sec_fetch_mode = request->header.find("sec-fetch-mode");
      if (sec_fetch_mode != request->header.end()) {
        return boost::iequals(sec_fetch_mode->second, "navigate");
      }
      const auto accept = request->header.find("accept");
      if (accept != request->header.end()) {
        return boost::icontains(accept->second, "text/html");
      }
      return false;
    }

    bool is_browser_fetch(const req_https_t &request) {
      const auto sec_fetch_mode = request->header.find("sec-fetch-mode");
      if (sec_fetch_mode != request->header.end()) {
        return !boost::iequals(sec_fetch_mode->second, "navigate");
      }
      return request->header.find("origin") != request->header.end();
    }

    std::string url_encode_query_value(std::string_view value) {
      static constexpr char HEX[] = "0123456789ABCDEF";
      std::string out;
      out.reserve(value.size() * 3);
      for (const unsigned char ch : value) {
        if (std::isalnum(ch) || ch == '-' || ch == '_' || ch == '.' || ch == '~' || ch == '/') {
          out.push_back(static_cast<char>(ch));
        } else {
          out.push_back('%');
          out.push_back(HEX[(ch >> 4) & 0x0F]);
          out.push_back(HEX[ch & 0x0F]);
        }
      }
      return out;
    }

    std::string sanitize_next_path(std::string_view raw_next) {
      if (raw_next.empty() || raw_next.front() != '/') {
        return "/";
      }
      if (raw_next.size() >= 2 && (raw_next[1] == '/' || raw_next[1] == '\\')) {
        return "/";
      }
      for (const unsigned char ch : raw_next) {
        if (ch < 0x20 || ch == 0x7F || ch == '\\') {
          return "/";
        }
      }
      std::string_view path_only = raw_next;
      if (const auto q = path_only.find('?'); q != std::string_view::npos) {
        path_only = path_only.substr(0, q);
      }
      if (path_only == "/login" || path_only == "/login/" || path_only == "/welcome" || path_only == "/welcome/") {
        return "/";
      }
      return std::string(raw_next);
    }

    std::string build_login_redirect_location(const req_https_t &request) {
      std::string target = request->path;
      if (!request->query_string.empty()) {
        target += '?';
        target += request->query_string;
      }
      const std::string safe_next = sanitize_next_path(target);
      if (safe_next == "/") {
        return "/login";
      }
      return "/login?next=" + url_encode_query_value(safe_next);
    }

    enum class session_scope_e {
      admin,
      play,
    };

    std::string_view to_string(session_scope_e scope) {
      switch (scope) {
        case session_scope_e::admin:
          return "admin"sv;
        case session_scope_e::play:
          return "play"sv;
      }
      return "admin"sv;
    }

    std::optional<session_scope_e> parse_session_scope(std::string_view raw) {
      if (raw.empty() || boost::iequals(raw, "admin"sv)) {
        return session_scope_e::admin;
      }
      if (boost::iequals(raw, "play"sv)) {
        return session_scope_e::play;
      }
      return std::nullopt;
    }

    struct browser_device_t {
      std::string key;  // Random browser-local grouping key. Never used to authorize a request.
      std::string id;   // Independent public ID for UI, streams and history.
      std::string name;
      std::string alias;
    };

    browser_client::agent_t browser_agent(const SimpleWeb::CaseInsensitiveMultimap &headers) {
      const auto it = headers.find("user-agent");
      return it == headers.end() ? browser_client::agent_t {} : browser_client::describe(it->second);
    }

    std::string browser_network(const std::string &address) {
      if (address.empty()) return {};
      boost::system::error_code ec;
      const auto ip = boost::asio::ip::make_address(address, ec);
      if (ec) return {};
      if (ip.is_loopback()) return "loopback";
      if (ip.is_v4() && (ip.to_v4().to_uint() & 0xffc00000U) == 0x64400000U) return "shared";
      if (ip.is_v6()) {
        const auto b = ip.to_v6().to_bytes();
        if ((b[0] & 0xfe) == 0xfc || ip.to_v6().is_link_local()) return "lan";
      }
      return net::from_address(address) == net::LAN ? "lan" : "wan";
    }

    struct web_session_entry_t {
      std::string token_hash;
      std::string username;
      std::string creds_fingerprint;
      std::int64_t created_at = 0;
      session_scope_e scope = session_scope_e::admin;
      browser_client::agent_t agent;
      std::string public_id = uuid_util::uuid_t::generate().string();
      std::string device_id;
      std::string address;
      std::int64_t last_active = 0;
    };

    enum class grant_update_e { ok, missing, write_failed };

    class web_session_store_t {
    public:
      std::string create_session(const std::string &username, session_scope_e scope,
                                 const browser_client::agent_t &agent, const std::string &address,
                                 const std::string &key, const std::string &name) {
        std::lock_guard<std::mutex> lock(mutex_);
        ensure_loaded_locked();

        const std::int64_t now = unix_now_seconds();
        const std::string fingerprint = current_creds_fingerprint();
        prune_locked(fingerprint);

        std::array<std::uint8_t, 32> raw_bytes {};
        std::string raw_token;
        if (RAND_bytes(raw_bytes.data(), static_cast<int>(raw_bytes.size())) == 1) {
          raw_token = util::hex(raw_bytes).to_string();
        } else {
          raw_token = crypto::rand_alphabet(64, "0123456789abcdef"sv);
        }
        const std::string token_hash = util::hex(crypto::hash(raw_token)).to_string();

        sessions_.push_back(web_session_entry_t {
          token_hash,
          username,
          fingerprint,
          now,
          scope,
          agent,
        });
        auto &entry = sessions_.back();
        entry.address = address;
        entry.last_active = now;
        entry.device_id = device_locked(key, name.empty() ? agent.label() : name, !name.empty()).id;

        while (sessions_.size() > MAX_WEB_SESSIONS) {
          sessions_.erase(sessions_.begin());
        }

        persist_locked();
        return raw_token;
      }

      std::optional<session_scope_e> validate_session(std::string_view raw_token, const std::string &address,
                                                      const SimpleWeb::CaseInsensitiveMultimap &headers) {
        if (raw_token.size() != 64) {
          return std::nullopt;
        }
        const auto creds = http::get_user_creds();
        const std::string fingerprint = current_creds_fingerprint(creds);
        if (fingerprint.empty()) {
          return std::nullopt;
        }
        const std::string token_hash = util::hex(crypto::hash(raw_token)).to_string();

        std::lock_guard<std::mutex> lock(mutex_);
        ensure_loaded_locked();

        const std::int64_t now = unix_now_seconds();
        const bool pruned = prune_locked(fingerprint);
        std::optional<session_scope_e> matched_scope;

        bool updated = false;
        for (auto &entry : sessions_) {
          if (constant_time_equals(entry.token_hash, token_hash) &&
              boost::iequals(entry.username, creds.username) &&
              constant_time_equals(entry.creds_fingerprint, fingerprint)) {
            matched_scope = entry.scope;
            const auto key = headers.find("x-mizar-browser-id");
            if (entry.device_id.empty() && key != headers.end() && browser_client::valid_key(key->second)) {
              entry.device_id = device_locked(key->second, browser_agent(headers).label(), false, entry.public_id).id;
              updated = true;
            }
            if (entry.address != address || now - entry.last_active >= 60 || !entry.last_active || updated) {
              entry.address = address;
              auto agent = browser_agent(headers);
              if (!agent.browser.empty() || !agent.platform.empty()) entry.agent = std::move(agent);
              updated = updated || !entry.last_active;
            }
            entry.last_active = now;
            break;
          }
        }

        // Browser activity updates in memory on each authenticated request. Bound disk writes.
        if (pruned || updated || (matched_scope && now - last_write_ >= 300)) persist_locked();
        return matched_scope;
      }

      nlohmann::json list_sessions(std::string_view current_token) {
        const auto hash = util::hex(crypto::hash(current_token)).to_string();
        std::lock_guard<std::mutex> lock(mutex_);
        ensure_loaded_locked();
        if (prune_locked(current_creds_fingerprint())) {
          persist_locked();
        }
        nlohmann::json rows = nlohmann::json::array();
        for (const auto &entry : sessions_) {
          const auto &id = device_id(entry);
          const auto *device = find_device_locked(id);
          rows.push_back({
            {"id", entry.public_id},
            {"deviceId", id},
            {"name", device ? device->name : entry.agent.label()},
            {"alias", device ? device->alias : ""},
            {"browser", entry.agent.browser},
            {"browserVersion", entry.agent.major},
            {"platform", entry.agent.platform},
            {"kind", entry.agent.kind},
            {"address", entry.address},
            {"network", browser_network(entry.address)},
            {"lastActiveAt", entry.last_active * 1000},
            {"scope", to_string(entry.scope)},
            {"createdAt", entry.created_at * 1000},
            {"current", !current_token.empty() && constant_time_equals(entry.token_hash, hash)},
          });
        }
        return rows;
      }

      std::string device_for_session(std::string_view token) {
        const auto hash = util::hex(crypto::hash(token)).to_string();
        std::lock_guard<std::mutex> lock(mutex_);
        ensure_loaded_locked();
        for (const auto &entry : sessions_) {
          if (constant_time_equals(entry.token_hash, hash)) {
            return device_id(entry);
          }
        }
        return {};
      }

      std::string display_name(const std::string &id, const std::string &fallback) {
        if (id.empty()) return fallback;
        std::lock_guard lock(mutex_);
        ensure_loaded_locked();
        const auto *device = find_device_locked(id);
        if (device) return device->alias.empty() ? device->name : device->alias;
        for (const auto &entry : sessions_) {
          if (device_id(entry) == id) return entry.agent.label();
        }
        return fallback;
      }

      grant_update_e rename_device(const std::string &id, const std::string &name) {
        std::lock_guard lock(mutex_);
        ensure_loaded_locked();
        prune_locked(current_creds_fingerprint());
        const auto it = std::ranges::find_if(sessions_, [&](const auto &entry) { return device_id(entry) == id; });
        if (it == sessions_.end()) return grant_update_e::missing;
        auto previous = devices_;
        auto *device = find_device_locked(id);
        if (!device) device = &device_locked({}, it->agent.label(), false, id);
        device->alias = name;
        if (persist_locked()) return grant_update_e::ok;
        devices_.swap(previous);
        return grant_update_e::write_failed;
      }

      grant_update_e revoke_others(std::string_view token, bool local, std::size_t &count) {
        std::lock_guard lock(mutex_);
        ensure_loaded_locked();
        prune_locked(current_creds_fingerprint());
        const auto hash = util::hex(crypto::hash(token)).to_string();
        const auto keep = [&](const auto &entry) {
          return !token.empty() && constant_time_equals(entry.token_hash, hash);
        };
        if (!local && !std::ranges::any_of(sessions_, keep)) return grant_update_e::missing;
        auto previous = sessions_;
        count = std::erase_if(sessions_, [&](const auto &entry) { return !keep(entry); });
        if (!count || persist_locked()) return grant_update_e::ok;
        sessions_.swap(previous);
        return grant_update_e::write_failed;
      }

      grant_update_e revoke_by_id(const std::string &id) {
        std::lock_guard<std::mutex> lock(mutex_);
        ensure_loaded_locked();
        auto previous = sessions_;
        const auto removed = std::erase_if(sessions_, [&](const auto &entry) { return entry.public_id == id; });
        if (!removed) return grant_update_e::missing;
        if (persist_locked()) return grant_update_e::ok;
        sessions_.swap(previous);
        return grant_update_e::write_failed;
      }

      void revoke_session(std::string_view raw_token) {
        if (raw_token.empty()) {
          return;
        }
        const std::string token_hash = util::hex(crypto::hash(raw_token)).to_string();

        std::lock_guard<std::mutex> lock(mutex_);
        ensure_loaded_locked();

        const auto old_size = sessions_.size();
        sessions_.erase(
          std::remove_if(sessions_.begin(), sessions_.end(), [&](const web_session_entry_t &entry) {
            return constant_time_equals(entry.token_hash, token_hash);
          }),
          sessions_.end()
        );
        if (sessions_.size() != old_size) {
          persist_locked();
        }
      }

      void clear_all() {
        std::lock_guard<std::mutex> lock(mutex_);
        ensure_loaded_locked();
        sessions_.clear();
        persist_locked();
      }

      void reload_from_disk() {
        std::lock_guard<std::mutex> lock(mutex_);
        loaded_ = false;
        sessions_.clear();
        ensure_loaded_locked();
      }

    private:
      static const std::string &device_id(const web_session_entry_t &entry) {
        return entry.device_id.empty() ? entry.public_id : entry.device_id;
      }

      browser_device_t *find_device_locked(const std::string &id) {
        for (auto &device : devices_) if (device.id == id) return &device;
        return nullptr;
      }

      browser_device_t &device_locked(const std::string &key, const std::string &name, bool supplied,
                                      const std::string &legacy = {}) {
        // A legacy grant already renamed by the administrator keeps its alias when first identified.
        if (!key.empty()) {
          for (auto &device : devices_) {
            if (device.key != key) continue;
            if (supplied) device.name = name;
            if (!legacy.empty() && device.alias.empty()) {
              if (const auto *prev = find_device_locked(legacy)) device.alias = prev->alias;
            }
            return device;
          }
        }
        if (!legacy.empty()) {
          if (auto *device = find_device_locked(legacy)) {
            device->key = key;
            if (device->name == "WebRTC") device->name = name;
            return *device;
          }
        }
        // Retain a bounded number of names across sign-outs, without evicting live grants.
        if (devices_.size() >= MAX_WEB_SESSIONS * 2) {
          const auto old = std::ranges::find_if(devices_, [&](const auto &device) {
            return std::ranges::none_of(sessions_, [&](const auto &s) { return device_id(s) == device.id; });
          });
          if (old != devices_.end()) devices_.erase(old);
        }
        devices_.push_back({key, legacy.empty() ? uuid_util::uuid_t::generate().string() : legacy, name, {}});
        return devices_.back();
      }

      bool prune_locked(const std::string &fingerprint) {
        const auto old_size = sessions_.size();
        sessions_.erase(
          std::remove_if(sessions_.begin(), sessions_.end(), [&](const web_session_entry_t &entry) {
            if (entry.token_hash.size() != 64) {
              return true;
            }
            if (!fingerprint.empty() && !constant_time_equals(entry.creds_fingerprint, fingerprint)) {
              return true;
            }
            return false;
          }),
          sessions_.end()
        );
        return sessions_.size() != old_size;
      }

      void ensure_loaded_locked() {
        const fs::path target_path = session_store_path();
        if (loaded_ && loaded_path_ == target_path) {
          return;
        }
        loaded_ = true;
        loaded_path_ = target_path;
        sessions_.clear();
        devices_.clear();
        last_write_ = 0;

        if (target_path.empty()) {
          return;
        }
        std::error_code ec;
        if (!fs::exists(target_path, ec) || ec) {
          return;
        }

        try {
          std::ifstream in(target_path);
          if (!in) {
            return;
          }
          const auto doc = nlohmann::json::parse(in);
          if (!doc.is_object() || !doc.contains("sessions") || !doc["sessions"].is_array()) {
            return;
          }
          if (doc.contains("devices") && doc["devices"].is_array()) {
            for (const auto &item : doc["devices"]) {
              if (devices_.size() >= MAX_WEB_SESSIONS * 2) break;
              if (!item.is_object() || !item.contains("id") || !item["id"].is_string()) continue;
              const auto field = [&](const char *key) {
                return item.contains(key) && item[key].is_string() ? item[key].get<std::string>() : std::string {};
              };
              browser_device_t device {field("key"), field("id"), field("name"), field("alias")};
              if (browser_client::valid_key(device.id) && (device.key.empty() || browser_client::valid_key(device.key)) &&
                  browser_client::valid_name(device.name) && browser_client::valid_name(device.alias)) {
                devices_.push_back(std::move(device));
              }
            }
          }
          const int version = doc.value("version", 1);
          if (version < 1 || version > WEB_SESSION_STORE_VERSION) return;
          const bool migrate = version < WEB_SESSION_STORE_VERSION;
          const auto now = unix_now_seconds();
          for (const auto &item : doc["sessions"]) {
            if (!item.is_object()) {
              continue;
            }
            // Old stores require a valid future expiration. Never resurrect an expired grant.
            if (migrate && (!item.contains("expires_at") || !item["expires_at"].is_number_integer() ||
                            item["expires_at"].get<std::int64_t>() <= now || !item.value("persistent", true))) {
              continue;
            }
            web_session_entry_t entry;
            entry.token_hash = item.value("token_hash", std::string {});
            entry.username = item.value("username", std::string {});
            entry.creds_fingerprint = item.value("creds_fingerprint", std::string {});
            entry.created_at = item.value("created_at", std::int64_t {0});
            entry.agent.browser = item.value("browser", std::string {});
            entry.agent.major = item.value("browser_version", std::string {});
            entry.agent.platform = item.value("platform", std::string {});
            entry.agent.kind = item.value("kind", std::string {});
            entry.address = item.value("address", std::string {});
            entry.last_active = item.value("last_active", std::int64_t {0});
            const auto id = item.value("public_id", std::string {});
            if (browser_client::valid_key(id)) entry.public_id = id;
            const auto device = item.value("device_id", std::string {});
            if (find_device_locked(device)) entry.device_id = device;
            const auto parsed_scope = parse_session_scope(item.value("scope", std::string("admin")));
            entry.scope = parsed_scope.value_or(session_scope_e::admin);
            if (entry.token_hash.size() == 64 && !entry.username.empty() && !entry.creds_fingerprint.empty()) {
              sessions_.push_back(std::move(entry));
            }
          }
          const std::string fingerprint = current_creds_fingerprint();
          if (prune_locked(fingerprint) || migrate) {
            persist_locked();
          }
        } catch (const std::exception &e) {
          BOOST_LOG(warning) << "Web UI: failed to load session store ["sv << target_path.string() << "]: "sv << e.what();
        }
      }

      bool persist_locked() {
        if (loaded_path_.empty()) return false;
        try {
          std::error_code ec;
          const auto parent = loaded_path_.parent_path();
          if (!parent.empty()) {
            fs::create_directories(parent, ec);
          }

          nlohmann::json sessions_json = nlohmann::json::array();
          for (const auto &entry : sessions_) {
            sessions_json.push_back({
              {"token_hash", entry.token_hash},
              {"username", entry.username},
              {"creds_fingerprint", entry.creds_fingerprint},
              {"created_at", entry.created_at},
              {"public_id", entry.public_id},
              {"device_id", entry.device_id},
              {"browser", entry.agent.browser},
              {"browser_version", entry.agent.major},
              {"platform", entry.agent.platform},
              {"kind", entry.agent.kind},
              {"address", entry.address},
              {"last_active", entry.last_active},
              {"scope", to_string(entry.scope)},
            });
          }

          nlohmann::json devices = nlohmann::json::array();
          for (const auto &device : devices_) {
            if (!device.key.empty() || !device.alias.empty() ||
                std::ranges::any_of(sessions_, [&](const auto &s) { return device_id(s) == device.id; })) {
              devices.push_back({{"key", device.key}, {"id", device.id}, {"name", device.name}, {"alias", device.alias}});
            }
          }
          const nlohmann::json doc {
            {"version", WEB_SESSION_STORE_VERSION},
            {"sessions", std::move(sessions_json)},
            {"devices", std::move(devices)},
          };
          file_handler::write_file_atomic(loaded_path_.string(), doc.dump(2));
          last_write_ = unix_now_seconds();
          return true;
        } catch (const std::exception &e) {
          BOOST_LOG(warning) << "Web UI: failed to persist session store ["sv << loaded_path_.string() << "]: "sv << e.what();
          return false;
        }
      }

      std::mutex mutex_;
      bool loaded_ = false;
      fs::path loaded_path_;
      std::vector<web_session_entry_t> sessions_;
      std::vector<browser_device_t> devices_;
      std::int64_t last_write_ = 0;
    };

    class login_rate_limiter_t {
    public:
      bool is_rate_limited(const std::string &ip) {
        std::lock_guard<std::mutex> lock(mutex_);
        const auto now = std::chrono::steady_clock::now();
        auto it = failures_.find(ip);
        if (it == failures_.end()) {
          return false;
        }
        prune_queue(it->second, now);
        if (it->second.empty()) {
          failures_.erase(it);
          return false;
        }
        return it->second.size() >= LOGIN_RATE_LIMIT_MAX_FAILURES;
      }

      void record_failure(const std::string &ip) {
        std::lock_guard<std::mutex> lock(mutex_);
        const auto now = std::chrono::steady_clock::now();
        if (failures_.size() >= LOGIN_RATE_LIMIT_MAX_TRACKED_IPS && failures_.find(ip) == failures_.end()) {
          for (auto it = failures_.begin(); it != failures_.end();) {
            prune_queue(it->second, now);
            if (it->second.empty()) {
              it = failures_.erase(it);
            } else {
              ++it;
            }
          }
          if (failures_.size() >= LOGIN_RATE_LIMIT_MAX_TRACKED_IPS) {
            failures_.erase(failures_.begin());
          }
        }
        auto &q = failures_[ip];
        prune_queue(q, now);
        q.push_back(now);
      }

      void record_success(const std::string &ip) {
        std::lock_guard<std::mutex> lock(mutex_);
        failures_.erase(ip);
      }

      void reset() {
        std::lock_guard<std::mutex> lock(mutex_);
        failures_.clear();
      }

    private:
      static void prune_queue(
        std::deque<std::chrono::steady_clock::time_point> &q,
        std::chrono::steady_clock::time_point now
      ) {
        const auto cutoff = now - std::chrono::seconds(LOGIN_RATE_LIMIT_WINDOW_SECONDS);
        while (!q.empty() && q.front() < cutoff) {
          q.pop_front();
        }
      }

      std::mutex mutex_;
      std::unordered_map<std::string, std::deque<std::chrono::steady_clock::time_point>> failures_;
    };

    web_session_store_t &web_session_store() {
      static web_session_store_t store;
      return store;
    }

    login_rate_limiter_t &login_rate_limiter() {
      static login_rate_limiter_t limiter;
      return limiter;
    }
  }  // namespace

  std::string browser_display_name(const std::string &id, const std::string &fallback) {
    return web_session_store().display_name(id, fallback);
  }

  std::filesystem::path session_store_path() {
    if (config::sunshine.flags[config::flag::FRESH_STATE]) {
      return {};
    }
    if (!config::sunshine.credentials_file.empty()) {
      const fs::path creds_path(config::sunshine.credentials_file);
      const fs::path parent = creds_path.parent_path();
      if (!parent.empty()) {
        return parent / "web_sessions.json";
      }
    }
    const fs::path appdata = platf::appdata();
    if (!appdata.empty()) {
      return appdata / "web_sessions.json";
    }
    return {};
  }

  void clear_web_sessions() {
    web_session_store().clear_all();
  }

  void reload_web_sessions() {
    web_session_store().reload_from_disk();
  }

  void reset_login_rate_limits() {
    login_rate_limiter().reset();
  }

  /**
   * @brief Send a 401 Unauthorized response.
   * @param response The HTTP response object.
   * @param request The HTTP request object.
   * @param include_basic_challenge Whether to send WWW-Authenticate: Basic header.
   */
  void send_unauthorized(resp_https_t response, req_https_t request, bool include_basic_challenge = true) {
    auto address = net::addr_to_normalized_string(request->remote_endpoint().address());
    BOOST_LOG(info) << "Web UI: ["sv << address << "] -- not authorized"sv;

    constexpr SimpleWeb::StatusCode code = SimpleWeb::StatusCode::client_error_unauthorized;

    nlohmann::json tree;
    tree["status_code"] = code;
    tree["status"] = false;
    tree["error"] = "Unauthorized";

    SimpleWeb::CaseInsensitiveMultimap headers {
      {"Content-Type", "application/json"},
      {"Cache-Control", "no-store"},
      {"X-Frame-Options", "DENY"},
      {"Content-Security-Policy", "frame-ancestors 'none';"}
    };
    if (include_basic_challenge) {
      headers.emplace("WWW-Authenticate", R"(Basic realm="Mizar Gamestream Host", charset="UTF-8")");
    }

    response->write(code, tree.dump(), headers);
  }

  /**
   * @brief Send a redirect response.
   * @param response The HTTP response object.
   * @param request The HTTP request object.
   * @param path The path to redirect to.
   */
  void send_redirect(resp_https_t response, req_https_t request, const char *path) {
    auto address = net::addr_to_normalized_string(request->remote_endpoint().address());
    BOOST_LOG(info) << "Web UI: ["sv << address << "] -- redirecting to "sv << path;
    const SimpleWeb::CaseInsensitiveMultimap headers {
      {"Location", path},
      {"Cache-Control", "no-store"},
      {"X-Frame-Options", "DENY"},
      {"Content-Security-Policy", "frame-ancestors 'none';"}
    };
    response->write(SimpleWeb::StatusCode::redirection_temporary_redirect, headers);
  }

  void send_rate_limited(resp_https_t response, req_https_t request) {
    auto address = net::addr_to_normalized_string(request->remote_endpoint().address());
    BOOST_LOG(info) << "Web UI: ["sv << address << "] -- rate limited"sv;

    nlohmann::json err {
      {"status", false},
      {"error", "Too many failed login attempts. Please try again later."},
    };
    SimpleWeb::CaseInsensitiveMultimap headers {
      {"Content-Type", "application/json"},
      {"Cache-Control", "no-store"},
      {"X-Frame-Options", "DENY"},
      {"Content-Security-Policy", "frame-ancestors 'none';"},
    };
    response->write(SimpleWeb::StatusCode::client_error_too_many_requests, err.dump(), headers);
  }

  bool check_origin_web_ui_allowed(resp_https_t response, req_https_t request) {
    auto address = net::addr_to_normalized_string(request->remote_endpoint().address());
    auto ip_type = net::from_address(address);
    if (ip_type > http::origin_web_ui_allowed) {
      BOOST_LOG(info) << "Web UI: ["sv << address << "] -- denied"sv;
      response->write(SimpleWeb::StatusCode::client_error_forbidden);
      return false;
    }
    return true;
  }

  bool is_loopback_address(std::string_view raw_address) {
    boost::system::error_code ec;
    const auto addr = boost::asio::ip::make_address(raw_address, ec);
    if (ec) {
      return false;
    }
    const auto normalized = net::normalize_address(addr);
    if (normalized.is_v4()) {
      return normalized.to_v4() == boost::asio::ip::address_v4::loopback();
    }
    if (normalized.is_v6()) {
      return normalized.to_v6() == boost::asio::ip::address_v6::loopback();
    }
    return false;
  }

  bool needs_loopback_listener(std::string_view bind_address) {
    if (bind_address.empty()) {
      return false;
    }
    boost::system::error_code ec;
    const auto addr = boost::asio::ip::make_address(bind_address, ec);
    if (ec) {
      return false;
    }
    const auto normalized = net::normalize_address(addr);
    if (normalized.is_v4()) {
      const auto v4 = normalized.to_v4();
      return !v4.is_unspecified() && v4 != boost::asio::ip::address_v4::loopback();
    }
    if (normalized.is_v6()) {
      // macOS uses dual-stack sockets (IPV6_V6ONLY=0), so "::" already serves 127.0.0.1.
      // Any specific IPv6 address (including "::1") does not bind 127.0.0.1.
      return !normalized.to_v6().is_unspecified();
    }
    return false;
  }

  namespace {
    const auto g_process_started = std::chrono::steady_clock::now();

    bool is_host_managed() {
      const char *env = std::getenv("MIZAR_HOST_MANAGED");
      return env != nullptr && std::string_view(env) == "1";
    }

    std::string iso_utc_now() {
      const auto now = std::chrono::system_clock::now();
      const std::time_t tt = std::chrono::system_clock::to_time_t(now);
      std::tm utc {};
#ifdef _WIN32
      gmtime_s(&utc, &tt);
#else
      gmtime_r(&tt, &utc);
#endif
      char buf[32] = {};
      std::strftime(buf, sizeof(buf), "%Y-%m-%dT%H:%M:%SZ", &utc);
      return std::string(buf);
    }

    std::int64_t uptime_seconds() {
      const auto elapsed = std::chrono::steady_clock::now() - g_process_started;
      return std::max<std::int64_t>(0, std::chrono::duration_cast<std::chrono::seconds>(elapsed).count());
    }

    enum class auth_check_result_e {
      ok,
      unauthorized,
      rate_limited,
    };

    enum class auth_method_e {
      none,
      local_token,
      cookie,
      basic,
    };

    std::string_view to_string(auth_method_e method) {
      switch (method) {
        case auth_method_e::local_token:
          return "local-token"sv;
        case auth_method_e::cookie:
          return "cookie"sv;
        case auth_method_e::basic:
          return "basic"sv;
        case auth_method_e::none:
          return "none"sv;
      }
      return "none"sv;
    }

    struct auth_inspection_t {
      auth_check_result_e result = auth_check_result_e::unauthorized;
      auth_method_e method = auth_method_e::none;
      session_scope_e scope = session_scope_e::admin;
      bool credentials_configured = false;
      bool is_loopback = false;
      bool has_local_token_header = false;
    };

    auth_inspection_t inspect_request_auth(const SimpleWeb::CaseInsensitiveMultimap &headers, const std::string &address) {
      auth_inspection_t info;
      info.credentials_configured = !http::get_user_creds().username.empty();
      info.is_loopback = is_loopback_address(address);

      const auto token_range = headers.equal_range(std::string(local_auth_token::header_name));
      const auto token_count = std::distance(token_range.first, token_range.second);
      if (token_count > 0) {
        info.has_local_token_header = true;
        if (token_count == 1 && info.is_loopback && local_auth_token::matches(token_range.first->second)) {
          info.result = auth_check_result_e::ok;
          info.method = auth_method_e::local_token;
        }
        return info;
      }

      if (!info.credentials_configured) {
        return info;
      }

      const auto auth = headers.find("authorization");
      if (auth != headers.end()) {
        const auto &rawAuth = auth->second;
        if (!boost::istarts_with(rawAuth, "Basic "sv)) {
          return info;
        }
        if (!address.empty() && login_rate_limiter().is_rate_limited(address)) {
          info.result = auth_check_result_e::rate_limited;
          return info;
        }
        const auto authData = SimpleWeb::Crypto::Base64::decode(rawAuth.substr("Basic "sv.length()));
        const auto index = authData.find(':');
        if (index == std::string::npos || index + 1 >= authData.size()) {
          if (!address.empty()) {
            login_rate_limiter().record_failure(address);
          }
          return info;
        }
        if (!verify_user_credentials(
              std::string_view(authData).substr(0, index),
              std::string_view(authData).substr(index + 1)
            )) {
          if (!address.empty()) {
            login_rate_limiter().record_failure(address);
          }
          return info;
        }
        if (!address.empty()) {
          login_rate_limiter().record_success(address);
        }
        info.result = auth_check_result_e::ok;
        info.method = auth_method_e::basic;
        return info;
      }

      if (const auto session_token = extract_cookie(headers, SESSION_COOKIE_NAME)) {
        if (const auto scope = web_session_store().validate_session(*session_token, address, headers)) {
          info.result = auth_check_result_e::ok;
          info.method = auth_method_e::cookie;
          info.scope = *scope;
          return info;
        }
      }

      return info;
    }

    auth_inspection_t inspect_request_auth(const req_https_t &request, const std::string &address) {
      return inspect_request_auth(request->header, address);
    }
  }  // namespace

  bool is_request_authorized_for_initial_setup(
    const SimpleWeb::CaseInsensitiveMultimap &headers,
    const std::string &remote_address
  ) {
    const auto auth = inspect_request_auth(headers, remote_address);
    return auth.result == auth_check_result_e::ok && auth.method == auth_method_e::local_token;
  }

  /**
   * @brief Check if a request carries valid loopback local-token, Basic, or Session Cookie credentials.
   */
  bool is_request_authenticated(const req_https_t &request) {
    std::string address;
    try {
      address = net::addr_to_normalized_string(request->remote_endpoint().address());
    } catch (...) {
    }
    return inspect_request_auth(request, address).result == auth_check_result_e::ok;
  }

  void send_forbidden_scope(resp_https_t response, req_https_t request) {
    auto address = net::addr_to_normalized_string(request->remote_endpoint().address());
    BOOST_LOG(info) << "Web UI: ["sv << address << "] -- forbidden for streaming-only session"sv;

    constexpr SimpleWeb::StatusCode code = SimpleWeb::StatusCode::client_error_forbidden;
    nlohmann::json tree {
      {"status_code", code},
      {"status", false},
      {"error", "Streaming session cannot access administrative endpoints"},
    };
    SimpleWeb::CaseInsensitiveMultimap headers {
      {"Content-Type", "application/json"},
      {"Cache-Control", "no-store"},
      {"X-Content-Type-Options", "nosniff"},
      {"X-Frame-Options", "DENY"},
      {"Content-Security-Policy", "frame-ancestors 'none';"},
    };
    response->write(code, tree.dump(), headers);
  }

  /**
   * @brief Authenticate the user.
   * @param response The HTTP response object.
   * @param request The HTTP request object.
   * @param allow_login_redirect Redirect browser navigation requests to /login instead of returning 401.
   * @param require_admin Require administrative session scope (reject /play streaming-only sessions).
   * @param scope Optional result of the same authentication used for this request.
   * @return True if the user is authenticated and authorized for the route scope, false otherwise.
   */
  bool authenticate(resp_https_t response, req_https_t request, bool allow_login_redirect = false, bool require_admin = true, session_scope_e *scope = nullptr) {
    auto address = net::addr_to_normalized_string(request->remote_endpoint().address());
    auto ip_type = net::from_address(address);

    if (ip_type > http::origin_web_ui_allowed) {
      BOOST_LOG(info) << "Web UI: ["sv << address << "] -- denied"sv;
      response->write(SimpleWeb::StatusCode::client_error_forbidden);
      return false;
    }

    const bool has_authorization_header = request->header.find("authorization") != request->header.end();
    const auto auth = inspect_request_auth(request, address);
    if (auth.result == auth_check_result_e::rate_limited) {
      send_rate_limited(response, request);
      return false;
    }
    if (auth.result != auth_check_result_e::ok) {
      if (!auth.credentials_configured) {
        if (allow_login_redirect && !auth.has_local_token_header) {
          send_redirect(response, request, "/welcome");
        } else {
          send_unauthorized(response, request, false);
        }
        return false;
      }
      if (allow_login_redirect && !has_authorization_header && !auth.has_local_token_header && is_browser_navigation(request)) {
        const std::string login_url = build_login_redirect_location(request);
        send_redirect(response, request, login_url.c_str());
        return false;
      }
      const bool include_basic = !auth.has_local_token_header && (has_authorization_header || !is_browser_fetch(request));
      send_unauthorized(response, request, include_basic);
      return false;
    }

    if (require_admin && auth.scope != session_scope_e::admin) {
      if (allow_login_redirect && is_browser_navigation(request)) {
        const std::string login_url = build_login_redirect_location(request);
        send_redirect(response, request, login_url.c_str());
      } else {
        send_forbidden_scope(response, request);
      }
      return false;
    }

    // Enforce same-origin checks on all state-changing HTTP methods to protect cookie and local-token auth against CSRF.
    if (!boost::iequals(request->method, "GET") && !boost::iequals(request->method, "HEAD")) {
      if (!check_same_origin(response, request)) {
        return false;
      }
    }

    if (scope) {
      *scope = auth.scope;
    }
    return true;
  }

  /**
   * @brief Send a 404 Not Found response.
   * @param response The HTTP response object.
   * @param request The HTTP request object.
   * @param error_message The error message to include in the response.
   */
  void not_found(resp_https_t response, [[maybe_unused]] req_https_t request, const std::string &error_message = "Not Found") {
    constexpr SimpleWeb::StatusCode code = SimpleWeb::StatusCode::client_error_not_found;

    nlohmann::json tree;
    tree["status_code"] = code;
    tree["error"] = error_message;

    SimpleWeb::CaseInsensitiveMultimap headers;
    headers.emplace("Content-Type", "application/json");
    headers.emplace("X-Frame-Options", "DENY");
    headers.emplace("Content-Security-Policy", "frame-ancestors 'none';");

    response->write(code, tree.dump(), headers);
  }

  /**
   * @brief Send a 400 Bad Request response.
   * @param response The HTTP response object.
   * @param request The HTTP request object.
   * @param error_message The error message to include in the response.
   */
  void bad_request(resp_https_t response, [[maybe_unused]] req_https_t request, const std::string &error_message = "Bad Request") {
    constexpr SimpleWeb::StatusCode code = SimpleWeb::StatusCode::client_error_bad_request;

    nlohmann::json tree;
    tree["status_code"] = code;
    tree["status"] = false;
    tree["error"] = error_message;

    SimpleWeb::CaseInsensitiveMultimap headers;
    headers.emplace("Content-Type", "application/json");
    headers.emplace("X-Frame-Options", "DENY");
    headers.emplace("Content-Security-Policy", "frame-ancestors 'none';");

    response->write(code, tree.dump(), headers);
  }

  /**
   * @brief Validate the request content type and send bad request when mismatch.
   * @param response The HTTP response object.
   * @param request The HTTP request object.
   * @param contentType The expected content type
   */
  bool check_content_type(resp_https_t response, req_https_t request, const std::string_view &contentType) {
    auto requestContentType = request->header.find("content-type");
    if (requestContentType == request->header.end()) {
      bad_request(response, request, "Content type not provided");
      return false;
    }
    // Extract the media type part before any parameters (e.g., charset)
    std::string actualContentType = requestContentType->second;
    size_t semicolonPos = actualContentType.find(';');
    if (semicolonPos != std::string::npos) {
      actualContentType = actualContentType.substr(0, semicolonPos);
    }

    // Trim whitespace and convert to lowercase for case-insensitive comparison
    boost::algorithm::trim(actualContentType);
    boost::algorithm::to_lower(actualContentType);

    std::string expectedContentType(contentType);
    boost::algorithm::to_lower(expectedContentType);

    if (actualContentType != expectedContentType) {
      bad_request(response, request, "Content type mismatch");
      return false;
    }
    return true;
  }

  SimpleWeb::CaseInsensitiveMultimap make_json_security_headers() {
    SimpleWeb::CaseInsensitiveMultimap headers;
    headers.emplace("Content-Type", "application/json");
    headers.emplace("Cache-Control", "no-store");
    headers.emplace("X-Content-Type-Options", "nosniff");
    headers.emplace("X-Frame-Options", "DENY");
    headers.emplace("Content-Security-Policy", "frame-ancestors 'none';");
    return headers;
  }

  bool check_max_body_bytes(resp_https_t response, req_https_t request, std::size_t max_bytes) {
    if (max_bytes == 0) {
      return true;
    }
    bool too_large = (request->content.size() > max_bytes);
    if (!too_large) {
      if (const auto cl_it = request->header.find("Content-Length"); cl_it != request->header.end()) {
        std::uint64_t declared = 0;
        const auto &val = cl_it->second;
        const auto [end, ec] = std::from_chars(val.data(), val.data() + val.size(), declared);
        if (ec == std::errc::result_out_of_range || (ec == std::errc {} && end == val.data() + val.size() && declared > max_bytes)) {
          too_large = true;
        }
      }
    }
    if (too_large) {
      nlohmann::json err {
        {"status", false},
        {"error", "Request body too large"},
      };
      response->write(SimpleWeb::StatusCode::client_error_payload_too_large, err.dump(), make_json_security_headers());
      return false;
    }
    return true;
  }

  enum class route_auth_e {
    origin_only,
    play_api,
    session_api,
    session_page,
  };

  struct route_policy_t {
    route_auth_e auth = route_auth_e::session_api;
    bool require_same_origin = false;
    std::string_view content_type {};
    std::size_t max_body_bytes = 0;
  };

  /**
   * @brief Declarative route guard enforcing origin/auth -> same-origin -> body limit -> content-type in strict order.
   */
  template<class Handler>
  auto with_route_guard(route_policy_t policy, Handler &&handler) {
    return [policy, fn = std::forward<Handler>(handler)](resp_https_t response, req_https_t request) {
      switch (policy.auth) {
        case route_auth_e::play_api:
          if (!authenticate(response, request, false, false)) {
            return;
          }
          break;
        case route_auth_e::session_api:
          if (!authenticate(response, request, false, true)) {
            return;
          }
          break;
        case route_auth_e::session_page:
          if (!authenticate(response, request, true, true)) {
            return;
          }
          break;
        case route_auth_e::origin_only:
          if (!check_origin_web_ui_allowed(response, request)) {
            return;
          }
          break;
      }
      if (policy.require_same_origin) {
        const bool already_checked =
          policy.auth != route_auth_e::origin_only &&
          !boost::iequals(request->method, "GET") &&
          !boost::iequals(request->method, "HEAD");
        if (!already_checked && !check_same_origin(response, request)) {
          return;
        }
      }
      if (!check_max_body_bytes(response, request, policy.max_body_bytes)) {
        return;
      }
      if (!policy.content_type.empty() && !check_content_type(response, request, policy.content_type)) {
        return;
      }
      fn(std::move(response), std::move(request));
    };
  }

  /**
   * @brief Validates the application index and sends error response if invalid.
   * @param response The HTTP response object.
   * @param request The HTTP request object.
   * @param apps The same catalog snapshot used by the caller.
   * @param index The application index.
   */
  bool check_app_index(resp_https_t response, req_https_t request, const nlohmann::json &apps, int index) {
    if (index < 0 || index >= static_cast<int>(apps.size())) {
      std::string error;
      if (const int max_index = static_cast<int>(apps.size()) - 1; max_index < 0) {
        error = "No applications found";
      } else {
        error = std::format("'index' {} out of range, max index is {}", index, max_index);
      }
      bad_request(std::move(response), std::move(request), error);
      return false;
    }
    return true;
  }

  /**
   * @brief Get the index page.
   * @param response The HTTP response object.
   * @param request The HTTP request object.
   * @todo combine these functions into a single function that accepts the page, i.e "index", "pin", "apps"
   */
  std::filesystem::path web_dir() {
    return platf::assets_dir() / "web";
  }

  namespace {
    void serve_html_asset(resp_https_t response, std::string_view filename, bool no_store) {
      const auto asset_path = web_dir() / filename;
      std::error_code ec;
      if (!fs::is_regular_file(asset_path, ec) || ec) {
        BOOST_LOG(error) << "Web UI asset missing: "sv << asset_path;
        SimpleWeb::CaseInsensitiveMultimap headers;
        headers.emplace("Content-Type", "text/plain; charset=utf-8");
        headers.emplace("Cache-Control", "no-store");
        headers.emplace("X-Frame-Options", "DENY");
        headers.emplace("Content-Security-Policy", "frame-ancestors 'none';");
        response->write(SimpleWeb::StatusCode::server_error_internal_server_error, "Web UI asset missing", headers);
        return;
      }

      std::string content = file_handler::read_file(asset_path.c_str());
      if (content.empty()) {
        BOOST_LOG(error) << "Web UI asset is empty or unreadable: "sv << asset_path;
        SimpleWeb::CaseInsensitiveMultimap headers;
        headers.emplace("Content-Type", "text/plain; charset=utf-8");
        headers.emplace("Cache-Control", "no-store");
        headers.emplace("X-Frame-Options", "DENY");
        headers.emplace("Content-Security-Policy", "frame-ancestors 'none';");
        response->write(SimpleWeb::StatusCode::server_error_internal_server_error, "Web UI asset unreadable", headers);
        return;
      }

      SimpleWeb::CaseInsensitiveMultimap headers;
      headers.emplace("Content-Type", "text/html; charset=utf-8");
      if (no_store) {
        headers.emplace("Cache-Control", "no-store");
      }
      headers.emplace("X-Frame-Options", "DENY");
      headers.emplace("Content-Security-Policy", "frame-ancestors 'none';");
      response->write(content, headers);
    }
  }  // namespace

  void serve_spa_index(resp_https_t response, req_https_t request) {
    if (!check_origin_web_ui_allowed(response, request)) {
      return;
    }

    print_req(request);
    serve_html_asset(std::move(response), "index.html", true);
  }

  void getIndexPage(resp_https_t response, req_https_t request) {
    serve_spa_index(std::move(response), std::move(request));
  }

  void getPlayPage(resp_https_t response, req_https_t request) {
    if (!authenticate(response, request, true, false)) {
      return;
    }

    print_req(request);
    serve_html_asset(std::move(response), "index.html", true);
  }

  void redirectPlayTrailingSlash(resp_https_t response, req_https_t request) {
    if (!authenticate(response, request, true, false)) {
      return;
    }

    print_req(request);

    const SimpleWeb::CaseInsensitiveMultimap headers {
      {"Location", "/play"},
      {"X-Frame-Options", "DENY"},
      {"Content-Security-Policy", "frame-ancestors 'none';"}
    };
    response->write(SimpleWeb::StatusCode::redirection_temporary_redirect, headers);
  }

  void getManifest(resp_https_t response, req_https_t request) {
    auto address = net::addr_to_normalized_string(request->remote_endpoint().address());
    auto ip_type = net::from_address(address);
    if (ip_type > http::origin_web_ui_allowed) {
      BOOST_LOG(info) << "Web UI: ["sv << address << "] -- denied"sv;
      response->write(SimpleWeb::StatusCode::client_error_forbidden);
      return;
    }

    print_req(request);

    std::string content = file_handler::read_file((web_dir() / "manifest.webmanifest").c_str());
    if (content.empty()) {
      not_found(response, request, "Manifest not found");
      return;
    }
    SimpleWeb::CaseInsensitiveMultimap headers;
    headers.emplace("Content-Type", "application/manifest+json");
    headers.emplace("X-Frame-Options", "DENY");
    headers.emplace("Content-Security-Policy", "frame-ancestors 'none';");
    response->write(content, headers);
  }

  bool check_same_origin(resp_https_t response, req_https_t request) {
    auto reject_forbidden = [&](std::string_view message) {
      nlohmann::json err {
        {"status", false},
        {"error", message},
      };
      SimpleWeb::CaseInsensitiveMultimap headers {
        {"Content-Type", "application/json"},
        {"X-Content-Type-Options", "nosniff"},
        {"X-Frame-Options", "DENY"},
        {"Content-Security-Policy", "frame-ancestors 'none';"},
      };
      response->write(SimpleWeb::StatusCode::client_error_forbidden, err.dump(), headers);
    };

    const auto origin_range = request->header.equal_range("origin");
    const auto origin_count = std::distance(origin_range.first, origin_range.second);
    if (origin_count > 1) {
      reject_forbidden("Duplicate Origin header rejected");
      return false;
    }
    if (origin_count == 1) {
      const auto host_range = request->header.equal_range("host");
      const auto host_count = std::distance(host_range.first, host_range.second);
      if (host_count != 1) {
        reject_forbidden("Invalid Host header");
        return false;
      }
      if (!webrtc::is_same_origin(origin_range.first->second, host_range.first->second)) {
        reject_forbidden("Cross-origin request rejected");
        return false;
      }
    }

    const auto sec_fetch_range = request->header.equal_range("sec-fetch-site");
    const auto sec_fetch_count = std::distance(sec_fetch_range.first, sec_fetch_range.second);
    if (sec_fetch_count > 1) {
      reject_forbidden("Duplicate Sec-Fetch-Site header rejected");
      return false;
    }
    if (sec_fetch_count == 1 &&
        !boost::iequals(sec_fetch_range.first->second, "same-origin") &&
        !boost::iequals(sec_fetch_range.first->second, "none")) {
      reject_forbidden("Cross-site request rejected");
      return false;
    }

    return true;
  }

  void getWebRtcConfig(resp_https_t response, req_https_t request) {
    auto scope = session_scope_e::play;
    if (!authenticate(response, request, false, false, &scope)) {
      return;
    }
    if (!check_same_origin(response, request)) {
      return;
    }

    print_req(request);

    nlohmann::json apps_json = nlohmann::json::array();
    const auto &apps = proc::proc.get_apps();
    for (std::size_t i = 0; i < apps.size(); ++i) {
      nlohmann::json app_obj {
        {"name", apps[i].name},
        {"index", static_cast<int>(i)},
      };
      try {
        std::size_t pos = 0;
        const int parsed_id = std::stoi(apps[i].id, &pos);
        if (pos == apps[i].id.size()) {
          app_obj["id"] = parsed_id;
        }
      } catch (...) {
      }
      apps_json.push_back(std::move(app_obj));
    }

    const auto codec_caps = webrtc::probe_host_codec_capabilities();
    nlohmann::json codecs = nlohmann::json::array();
    if (codec_caps.hevc_enabled) {
      codecs.push_back("hevc");
    }
    if (codec_caps.av1_enabled) {
      codecs.push_back("av1");
    }
    codecs.push_back("h264");

    nlohmann::json displays = nlohmann::json::array();
    const auto disp_names = platf::display_names(platf::mem_type_e::unknown);
    const auto active_disp_name = video::active_display_name();
    int active_display_index = -1;
    for (std::size_t i = 0; i < disp_names.size(); ++i) {
      if (!active_disp_name.empty() && disp_names[i] == active_disp_name) {
        active_display_index = static_cast<int>(i);
      }
      displays.push_back({
        {"index", static_cast<int>(i)},
        {"name", disp_names[i]},
      });
    }

    nlohmann::json ice_servers_json = nlohmann::json::array();
    bool has_turn_relay = false;
    for (const auto &entry : webrtc::configured_ice_servers()) {
      nlohmann::json ice_obj {
        {"urls", entry.url},
      };
      if (entry.is_turn) {
        has_turn_relay = true;
        if (!entry.username.empty()) {
          ice_obj["username"] = entry.username;
        }
        if (!entry.credential.empty()) {
          ice_obj["credential"] = entry.credential;
        }
      }
      ice_servers_json.push_back(std::move(ice_obj));
    }

    const bool mic_enabled = config::audio.stream_mic;
    const bool clipboard_enabled = config::input.clipboard_sync && clipboard::available();
    const bool file_transfer_enabled = config::sunshine.web_file_transfer.load();

    const int running_app_id = proc::proc.running();
    std::string running_app_name;
    if (running_app_id > 0) {
      for (const auto &app : apps) {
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
    nlohmann::json active_resolution = nullptr;
    for (const auto &s : running_sessions) {
      sessions_json.push_back({
        {"clientName", s.client_name},
        {"address", s.client_address},
        {"transport", s.transport},
        {"width", s.width},
        {"height", s.height},
        {"fps", s.fps},
        {"scale", s.scale},
        {"bitrateKbps", s.total_bitrate_kbps},
      });
      if (active_resolution.is_null() && s.width > 0 && s.height > 0) {
        active_resolution = {
          {"width", s.width},
          {"height", s.height},
          {"fps", s.fps},
          {"scale", s.scale},
        };
      }
    }

    const std::string host_name = !config::nvhttp.sunshine_name.empty() ?
                                    config::nvhttp.sunshine_name :
                                    platf::get_host_name();

    nlohmann::json capabilities {
      {"hidpiScale", true},
      {"localCursor", true},
      {"adaptiveResolution", true},
      {"virtualDisplay", false},
      {"mic", mic_enabled},
      {"clipboard", clipboard_enabled},
      {"clipboardBlob", clipboard_enabled},
      {"clipboardAck", clipboard_enabled},
      {"clipboardFiles", clipboard_enabled},
      {"fileTransfer", file_transfer_enabled},
      {"canConfigureUploadDir", scope == session_scope_e::admin},
      {"disconnectAll", true},
      {"displayP3", true},
      {"tenBit", {
                   {"h264", codec_caps.h264.supports_10bit},
                   {"hevc", codec_caps.hevc.supports_10bit},
                   {"av1", codec_caps.av1.supports_10bit},
                 }},
      {"yuv444", {
                   {"h264", codec_caps.h264.supports_yuv444},
                   {"hevc", codec_caps.hevc.supports_yuv444},
                   {"av1", codec_caps.av1.supports_yuv444},
                 }},
      {"tenBitYuv444", {
                         {"h264", codec_caps.h264.supports_10bit_yuv444},
                         {"hevc", codec_caps.hevc.supports_10bit_yuv444},
                         {"av1", codec_caps.av1.supports_10bit_yuv444},
                       }},
      {"hdr", codec_caps.hevc.supports_10bit || codec_caps.av1.supports_10bit},
      {"maxFps", webrtc::max_stream_fps},
      {"minBitrateKbps", webrtc::min_bitrate_kbps},
      {"maxBitrateKbps", webrtc::effective_max_bitrate_kbps(config::host_max_bitrate_kbps())},
    };

    nlohmann::json out {
      {"status", true},
      {"hostName", host_name},
#ifdef SUNSHINE_PLATFORM
      {"platform", SUNSHINE_PLATFORM},
#else
      {"platform", "unknown"},
#endif
      {"apps", std::move(apps_json)},
      {"codecs", std::move(codecs)},
      {"displays", std::move(displays)},
      {"activeDisplayIndex", active_display_index},
      {"hostCursor", display_cursor},
      {"activeSessions", stream::total_active_session_count()},
      {"runningAppId", running_app_id},
      {"runningAppName", running_app_name},
      {"sessions", std::move(sessions_json)},
      {"activeResolution", std::move(active_resolution)},
      {"micEnabled", mic_enabled},
      {"clipboardEnabled", clipboard_enabled},
      {"fileTransferEnabled", file_transfer_enabled},
      {"defaultPacketsize", webrtc::kDefaultPacketsize},
      {"iceServers", std::move(ice_servers_json)},
      {"hasTurnRelay", has_turn_relay},
      {"capabilities", std::move(capabilities)},
    };
    send_response(response, out);
  }

  namespace {
    int terminate_all_host_sessions() {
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
    }
  }  // namespace

  void postWebRtcDisconnectAll(resp_https_t response, req_https_t request) {
    print_req(request);

    const int disconnected = terminate_all_host_sessions();
    nlohmann::json out {
      {"status", true},
      {"disconnected", disconnected},
      {"activeSessions", stream::total_active_session_count()},
    };
    send_response(response, out);
  }

  void postWebRtcOffer(resp_https_t response, req_https_t request) {
    print_req(request);

    nlohmann::json body;
    try {
      body = nlohmann::json::parse(request->content.string());
    } catch (const std::exception &e) {
      bad_request(response, request, std::string("Invalid JSON body: ") + e.what());
      return;
    }

    webrtc::offer_request_t offer_req {};
    if (const auto token = extract_cookie(request, SESSION_COOKIE_NAME)) {
      offer_req.browser_id = web_session_store().device_for_session(*token);
    }
    try {
      offer_req.sdp = body.value("sdp", std::string {});
      offer_req.type = body.value("type", std::string("offer"));
      offer_req.client_id = webrtc::json_string_or(body, "clientId", {});
      offer_req.width = body.value("width", 1920);
      offer_req.height = body.value("height", 1080);
      offer_req.fps = body.value("fps", 60);
      offer_req.bitrate_kbps = body.value("bitrateKbps", 20000);
      offer_req.scale = body.value("scale", 1.0);
      offer_req.codec = body.value("codec", std::string("auto"));
      offer_req.appid = body.value("appid", 0);
      offer_req.enable_mic = body.value("enableMic", false);
      offer_req.enable_clipboard = config::input.clipboard_sync && body.value("enableClipboard", true);
      offer_req.host_audio = body.value("hostAudio", false);
      offer_req.audio_bitrate_kbps = body.value("audioBitrateKbps", 64);
      offer_req.audio_packet_duration_ms = body.value("audioPacketDurationMs", 20);
      offer_req.audio_vbr = body.value("audioVbr", true);
      offer_req.audio_silence_suppression = body.value("audioSilenceSuppression", true);
      offer_req.full_range = body.value("fullRange", false);
      offer_req.bit_depth = body.value("bitDepth", 8);
      offer_req.chroma_subsampling = body.value("chromaSubsampling", std::string("420"));
      offer_req.color_space = body.value("colorSpace", std::string("bt709"));
      offer_req.hdr_mode = body.value("hdrMode", std::string("sdr"));
      offer_req.jitter_mode = body.value("jitterMode", std::string("ultra"));
      offer_req.enable_abr = body.value("enableAbr", false);
      offer_req.enable_adaptive_resolution = body.value("enableAdaptiveResolution", false);
      offer_req.force_relay = body.value("forceRelay", false);
      offer_req.packetsize = body.value("packetsize", 0);
    } catch (const std::exception &e) {
      bad_request(response, request, std::string("Invalid WebRTC offer field: ") + e.what());
      return;
    }
    try {
      offer_req.remote_address = net::addr_to_normalized_string(request->remote_endpoint().address());
    } catch (...) {
    }
    try {
      offer_req.local_address = net::addr_to_normalized_string(request->local_endpoint().address());
    } catch (...) {
    }

    webrtc::offer_response_t result {};
    try {
      result = webrtc::create_session(offer_req);
    } catch (const std::exception &e) {
      BOOST_LOG(error) << "WebRTC offer handler exception: "sv << e.what();
      result.ok = false;
      result.status_code = 500;
      result.error = std::string("WebRTC internal error: ") + e.what();
    }
    if (!result.ok) {
      SimpleWeb::StatusCode status = SimpleWeb::StatusCode::server_error_internal_server_error;
      if (result.status_code == 400) {
        status = SimpleWeb::StatusCode::client_error_bad_request;
      } else if (result.status_code == 403) {
        status = SimpleWeb::StatusCode::client_error_forbidden;
      } else if (result.status_code == 404) {
        status = SimpleWeb::StatusCode::client_error_not_found;
      } else if (result.status_code == 429) {
        status = SimpleWeb::StatusCode::client_error_too_many_requests;
      } else if (result.status_code == 503) {
        status = SimpleWeb::StatusCode::server_error_service_unavailable;
      }

      nlohmann::json err {
        {"status", false},
        {"error", result.error},
      };
      SimpleWeb::CaseInsensitiveMultimap headers {
        {"Content-Type", "application/json"},
        {"X-Frame-Options", "DENY"},
        {"Content-Security-Policy", "frame-ancestors 'none';"},
      };
      response->write(status, err.dump(), headers);
      return;
    }

    nlohmann::json out {
      {"sessionId", result.session_id},
      {"sdp", result.sdp},
      {"type", result.type},
      {"negotiated", {
                       {"codec", result.negotiated.codec},
                       {"width", result.negotiated.width},
                       {"height", result.negotiated.height},
                       {"fps", result.negotiated.fps},
                       {"scale", result.negotiated.scale},
                       {"packetsize", result.negotiated.packetsize},
                       {"remb", result.negotiated.remb},
                       {"forceRelay", result.negotiated.force_relay},
                       {"audioBitrateKbps", result.negotiated.audio_bitrate_kbps},
                       {"audioPacketDurationMs", result.negotiated.audio_packet_duration_ms},
                       {"audioVbr", result.negotiated.audio_vbr},
                       {"audioSilenceSuppression", result.negotiated.audio_silence_suppression},
                       {"bitDepth", result.negotiated.bit_depth},
                       {"chromaSubsampling", result.negotiated.chroma_subsampling},
                       {"colorSpace", result.negotiated.color_space},
                       {"hdrMode", result.negotiated.hdr_mode},
                       {"fullRange", result.negotiated.full_range},
                       {"hevcProfileId", result.negotiated.hevc_profile_id},
                     }},
    };
    send_response(response, out);
  }

  void postWebRtcStop(resp_https_t response, req_https_t request) {
    print_req(request);

    std::string session_id;
    try {
      const auto raw = request->content.string();
      if (!raw.empty()) {
        const auto body = nlohmann::json::parse(raw);
        session_id = body.value("sessionId", std::string {});
      }
    } catch (const std::exception &e) {
      bad_request(response, request, std::string("Invalid JSON body: ") + e.what());
      return;
    }

    if (session_id.empty()) {
      bad_request(response, request, "Missing sessionId");
      return;
    }

    webrtc::stop_session(session_id);

    nlohmann::json out {
      {"status", true},
    };
    send_response(response, out);
  }

  void postWebRtcClipboardBlob(resp_https_t response, req_https_t request) {
    const auto content_length_it = request->header.find("Content-Length");
    const auto mime_it = request->header.find("X-Clipboard-Mime");
    const auto validation = clipboard::validate_blob_upload_headers(
      config::input.clipboard_sync,
      content_length_it == request->header.end() ? std::nullopt : std::optional<std::string_view>(content_length_it->second),
      mime_it == request->header.end() ? std::nullopt : std::optional<std::string_view>(mime_it->second)
    );
    if (validation != clipboard::blob_upload_error_e::none) {
      auto status = SimpleWeb::StatusCode::client_error_bad_request;
      std::string_view error = "bad_content_length";
      switch (validation) {
        case clipboard::blob_upload_error_e::disabled:
          status = SimpleWeb::StatusCode::client_error_forbidden;
          error = "clipboard_sync_disabled";
          break;
        case clipboard::blob_upload_error_e::payload_too_large:
          status = SimpleWeb::StatusCode::client_error_payload_too_large;
          error = "payload_too_large";
          break;
        case clipboard::blob_upload_error_e::missing_mime:
          error = "missing_mime";
          break;
        case clipboard::blob_upload_error_e::bad_mime:
          error = "bad_mime";
          break;
        case clipboard::blob_upload_error_e::bad_content_length:
        case clipboard::blob_upload_error_e::none:
          break;
      }
      response->write(status, nlohmann::json({{"error", error}}).dump(), make_json_security_headers());
      return;
    }

    std::stringstream stream;
    stream << request->content.rdbuf();
    auto body = stream.str();
    if (body.empty()) {
      response->write(SimpleWeb::StatusCode::client_error_bad_request, R"({"error":"empty_body"})", make_json_security_headers());
      return;
    }
    if (body.size() > clipboard::max_blob_bytes) {
      response->write(SimpleWeb::StatusCode::client_error_payload_too_large, R"({"error":"payload_too_large"})", make_json_security_headers());
      return;
    }

    clipboard::payload_t bytes(body.begin(), body.end());
    auto result = clipboard::put_blob(std::move(bytes), mime_it->second);
    if (!result.ok) {
      response->write(SimpleWeb::StatusCode::server_error_internal_server_error, R"({"error":"blob_store_failed"})", make_json_security_headers());
      return;
    }

    nlohmann::json reply {
      {"id", result.id},
      {"size", body.size()},
      {"expires_in", clipboard::blob_ttl_seconds},
    };
    response->write(SimpleWeb::StatusCode::success_ok, reply.dump(), make_json_security_headers());
  }

  void getWebRtcClipboardBlob(resp_https_t response, req_https_t request) {
    if (!authenticate(response, request, false, false)) {
      return;
    }
    if (!check_same_origin(response, request)) {
      return;
    }
    if (!config::input.clipboard_sync) {
      SimpleWeb::CaseInsensitiveMultimap headers;
      headers.emplace("Content-Type", "application/json");
      headers.emplace("X-Content-Type-Options", "nosniff");
      headers.emplace("X-Frame-Options", "DENY");
      headers.emplace("Content-Security-Policy", "frame-ancestors 'none';");
      headers.emplace("Cache-Control", "no-store");
      response->write(SimpleWeb::StatusCode::client_error_forbidden, R"({"error":"clipboard_sync_disabled"})", headers);
      return;
    }

    const auto id = request->path_match.size() >= 2 ? request->path_match[1].str() : std::string {};
    auto result = clipboard::get_blob(id);
    if (!result.found) {
      SimpleWeb::CaseInsensitiveMultimap headers;
      headers.emplace("Content-Type", "application/json");
      headers.emplace("X-Content-Type-Options", "nosniff");
      headers.emplace("X-Frame-Options", "DENY");
      headers.emplace("Content-Security-Policy", "frame-ancestors 'none';");
      headers.emplace("Cache-Control", "no-store");
      response->write(SimpleWeb::StatusCode::client_error_not_found, R"({"error":"not_found"})", headers);
      return;
    }

    SimpleWeb::CaseInsensitiveMultimap headers;
    headers.emplace("Content-Type", result.mime);
    headers.emplace("Content-Disposition", "attachment");
    headers.emplace("Content-Security-Policy", "default-src 'none'; sandbox; frame-ancestors 'none';");
    headers.emplace("X-Content-Type-Options", "nosniff");
    headers.emplace("X-Frame-Options", "DENY");
    headers.emplace("Cache-Control", "no-store");
    const std::string body(result.bytes.begin(), result.bytes.end());
    response->write(SimpleWeb::StatusCode::success_ok, body, headers);
  }

  void getWebRtcClipboardFileDownload(resp_https_t response, req_https_t request) {
    if (!authenticate(response, request, false, false)) {
      return;
    }
    if (!check_same_origin(response, request)) {
      return;
    }
    if (!request || request->path_match.size() < 2) {
      static constexpr auto kNotFound = "{\"error\":\"not_found\"}";
      *response << "HTTP/1.1 404 Not Found\r\n"
                << "Content-Type: application/json\r\n"
                << "X-Content-Type-Options: nosniff\r\n"
                << "X-Frame-Options: DENY\r\n"
                << "Content-Security-Policy: frame-ancestors 'none';\r\n"
                << "Cache-Control: no-store\r\n"
                << "Content-Length: " << std::char_traits<char>::length(kNotFound) << "\r\n"
                << "\r\n"
                << kNotFound;
      return;
    }

    const std::string id = request->path_match[1].str();
    std::optional<std::string> index_storage;
    std::optional<std::string_view> index_view;
    if (request->path_match.size() >= 3 && request->path_match[2].matched) {
      index_storage = request->path_match[2].str();
      index_view = *index_storage;
    }

    std::optional<std::string_view> range_view;
    if (const auto range_it = request->header.find("Range"); range_it != request->header.end()) {
      range_view = range_it->second;
    }

    auto prep = clipboard_file_offer::prepare_http_download(id, index_view, range_view);
    if (!prep.ready) {
      *response << "HTTP/1.1 " << prep.status_text << "\r\n"
                << "Content-Type: application/json\r\n"
                << "X-Content-Type-Options: nosniff\r\n"
                << "X-Frame-Options: DENY\r\n"
                << "Content-Security-Policy: frame-ancestors 'none';\r\n"
                << "Cache-Control: no-store\r\n";
      if (prep.status_code == 416) {
        *response << "Content-Range: bytes */" << prep.total_size << "\r\n";
      }
      *response << "Content-Length: " << prep.error_body.size() << "\r\n"
                << "\r\n"
                << prep.error_body;
      return;
    }

    *response << "HTTP/1.1 " << prep.status_text << "\r\n"
              << "Content-Type: application/octet-stream\r\n"
              << "Content-Disposition: attachment\r\n"
              << "Content-Security-Policy: default-src 'none'; sandbox; frame-ancestors 'none';\r\n"
              << "X-Content-Type-Options: nosniff\r\n"
              << "X-Frame-Options: DENY\r\n"
              << "Content-Length: " << prep.remaining << "\r\n"
              << "Accept-Ranges: bytes\r\n"
              << "Cache-Control: no-store\r\n";
    if (prep.status_code == 206 && prep.remaining > 0) {
      const std::uint64_t range_end = prep.offset + prep.remaining - 1;
      *response << "Content-Range: bytes " << prep.offset << "-" << range_end << "/" << prep.total_size << "\r\n";
    }
    *response << "\r\n";

    if (prep.remaining == 0) {
      return;
    }

    auto state = std::make_shared<clipboard_file_offer::detail::download_stream_state_t>();
    state->file = std::move(prep.file);
    state->buffer.resize(clipboard_file_offer::kDownloadChunkBytes);
    state->offset = prep.offset;
    state->remaining = prep.remaining;

    auto sender = std::make_shared<clipboard_file_offer::detail::download_chunk_sender_t<resp_https_t>>();
    sender->weak_response = response;
    sender->state = std::move(state);
    response->send([sender](const auto &ec) {
      sender->on_sent(ec);
    });
  }

  /**
   * @brief Get the PIN page.
   * @param response The HTTP response object.
   * @param request The HTTP request object.
   */
  void getPinPage(resp_https_t response, req_https_t request) {
    serve_spa_index(std::move(response), std::move(request));
  }

  void getAppsPage(resp_https_t response, req_https_t request) {
    serve_spa_index(std::move(response), std::move(request));
  }

  void getClientsPage(resp_https_t response, req_https_t request) {
    serve_spa_index(std::move(response), std::move(request));
  }

  void getConfigPage(resp_https_t response, req_https_t request) {
    serve_spa_index(std::move(response), std::move(request));
  }

  void getFeaturedPage(resp_https_t response, req_https_t request) {
    serve_spa_index(std::move(response), std::move(request));
  }

  void getPasswordPage(resp_https_t response, req_https_t request) {
    serve_spa_index(std::move(response), std::move(request));
  }

  void getLoginPage(resp_https_t response, req_https_t request) {
    if (!check_origin_web_ui_allowed(response, request)) {
      return;
    }

    print_req(request);
    const auto query = request->parse_query_string();
    std::string address;
    try {
      address = net::addr_to_normalized_string(request->remote_endpoint().address());
    } catch (...) {
    }
    const auto auth = inspect_request_auth(request, address);
    if (auth.credentials_configured && auth.result == auth_check_result_e::ok) {
      if (const auto it = query.find("next"); it != query.end()) {
        const std::string next = sanitize_next_path(it->second);
        const bool is_play_target = (next == "/play" || next.starts_with("/play?"));
        if (auth.scope == session_scope_e::admin || is_play_target) {
          send_redirect(response, request, next.c_str());
          return;
        }
      }
    }

    serve_html_asset(std::move(response), "index.html", true);
  }

  /**
   * @brief Authenticate via JSON body and issue a persistent cookie for a revocable grant.
   */
  void postLogin(resp_https_t response, req_https_t request) {
    auto address = net::addr_to_normalized_string(request->remote_endpoint().address());
    if (http::get_user_creds().username.empty()) {
      bad_request(response, request, "Credentials are not configured yet");
      return;
    }
    if (login_rate_limiter().is_rate_limited(address)) {
      send_rate_limited(response, request);
      return;
    }

    std::stringstream ss;
    ss << request->content.rdbuf();
    try {
      const nlohmann::json body = nlohmann::json::parse(ss);
      if (!body.is_object()) {
        bad_request(response, request, "Invalid login payload");
        return;
      }
      const std::string username = body.value("username", std::string {});
      const std::string password = body.value("password", std::string {});
      const std::string raw_scope = body.value("scope", std::string("admin"));
      const auto parsed_scope = parse_session_scope(raw_scope);
      if (!parsed_scope) {
        bad_request(response, request, "Invalid session scope");
        return;
      }

      std::string verified_username;
      if (!verify_user_credentials(username, password, &verified_username)) {
        login_rate_limiter().record_failure(address);
        BOOST_LOG(info) << "Web UI: ["sv << address << "] -- login failed"sv;
        nlohmann::json err {
          {"status", false},
          {"error", "Invalid username or password"},
        };
        SimpleWeb::CaseInsensitiveMultimap headers {
          {"Content-Type", "application/json"},
          {"Cache-Control", "no-store"},
          {"X-Frame-Options", "DENY"},
          {"Content-Security-Policy", "frame-ancestors 'none';"},
        };
        response->write(SimpleWeb::StatusCode::client_error_unauthorized, err.dump(), headers);
        return;
      }

      login_rate_limiter().record_success(address);
      if ((body.contains("deviceName") && !body["deviceName"].is_string()) ||
          (body.contains("browserKey") && !body["browserKey"].is_string())) {
        return bad_request(response, request, "Invalid browser details");
      }
      const auto key = body.value("browserKey", std::string {});
      auto name = body.value("deviceName", std::string {});
      boost::trim(name);
      if ((!key.empty() && !browser_client::valid_key(key)) || !browser_client::valid_name(name)) {
        return bad_request(response, request, "Invalid browser details");
      }
      const std::string token = web_session_store().create_session(
        verified_username, *parsed_scope, browser_agent(request->header), address, key, name);
      BOOST_LOG(info) << "Web UI: ["sv << address << "] -- login succeeded (scope="sv << to_string(*parsed_scope)
                      << ")"sv;

      nlohmann::json ok {
        {"status", true},
        {"scope", to_string(*parsed_scope)},
      };
      SimpleWeb::CaseInsensitiveMultimap headers {
        {"Content-Type", "application/json"},
        {"Cache-Control", "no-store"},
        {"Set-Cookie", make_session_set_cookie(token)},
        {"X-Frame-Options", "DENY"},
        {"Content-Security-Policy", "frame-ancestors 'none';"},
      };
      response->write(SimpleWeb::StatusCode::success_ok, ok.dump(), headers);
    } catch (const std::exception &e) {
      BOOST_LOG(warning) << "PostLogin: "sv << e.what();
      bad_request(response, request, "Invalid JSON payload");
    }
  }

  /**
   * @brief Revoke the current session cookie and clear it from the browser.
   */
  void postLogout(resp_https_t response, req_https_t request) {
    if (const auto session_token = extract_cookie(request, SESSION_COOKIE_NAME)) {
      web_session_store().revoke_session(*session_token);
    }

    nlohmann::json ok {
      {"status", true},
    };
    SimpleWeb::CaseInsensitiveMultimap headers {
      {"Content-Type", "application/json"},
      {"Cache-Control", "no-store"},
      {"Set-Cookie", make_clear_session_set_cookie()},
      {"X-Frame-Options", "DENY"},
      {"Content-Security-Policy", "frame-ancestors 'none';"},
    };
    response->write(SimpleWeb::StatusCode::success_ok, ok.dump(), headers);
  }

  static void grant_write_failed(resp_https_t response) {
    response->write(SimpleWeb::StatusCode::server_error_internal_server_error,
                    R"({"error":"Failed to save browser sessions"})", make_json_security_headers());
  }

  void postRenameBrowser(resp_https_t response, req_https_t request) {
    const auto body = nlohmann::json::parse(request->content.string(), nullptr, false);
    if (!body.is_object() || !body.contains("id") || !body.at("id").is_string() ||
        !body.contains("name") || !body.at("name").is_string()) {
      return bad_request(response, request, "Missing browser details");
    }
    auto name = body.at("name").get<std::string>();
    boost::trim(name);
    if (!browser_client::valid_name(name)) return bad_request(response, request, "Invalid browser name");
    const auto result = web_session_store().rename_device(body.at("id").get<std::string>(), name);
    if (result == grant_update_e::write_failed) return grant_write_failed(response);
    if (result == grant_update_e::missing) {
      return not_found(response, request, "Browser session not found");
    }
    send_response(response, {{"status", true}});
  }

  void postRevokeOtherSessions(resp_https_t response, req_https_t request) {
    const auto address = net::addr_to_normalized_string(request->remote_endpoint().address());
    const auto auth = inspect_request_auth(request, address);
    const auto token = extract_cookie(request, SESSION_COOKIE_NAME).value_or("");
    std::size_t count = 0;
    const auto result = web_session_store().revoke_others(token, auth.method == auth_method_e::local_token, count);
    if (result == grant_update_e::write_failed) return grant_write_failed(response);
    if (result == grant_update_e::missing) return bad_request(response, request, "Current browser session required");
    send_response(response, {{"status", true}, {"revoked", count}});
  }

  void postRevokeSession(resp_https_t response, req_https_t request) {
    const auto body = nlohmann::json::parse(request->content.string(), nullptr, false);
    if (!body.is_object() || !body.contains("id") || !body["id"].is_string()) {
      return bad_request(response, request, "Missing browser id");
    }
    const auto &id = body["id"].get_ref<const std::string &>();
    const auto result = web_session_store().revoke_by_id(id);
    if (result == grant_update_e::write_failed) return grant_write_failed(response);
    if (result == grant_update_e::missing) {
      return not_found(response, request, "Browser session not found");
    }
    response->write(SimpleWeb::StatusCode::success_ok, R"({"status":true})", make_json_security_headers());
  }

  void postRevokeAllSessions(resp_https_t response, req_https_t request) {
    print_req(request);
    web_session_store().clear_all();
    nlohmann::json ok {
      {"status", true},
    };
    SimpleWeb::CaseInsensitiveMultimap headers = make_json_security_headers();
    if (extract_cookie(request, SESSION_COOKIE_NAME).has_value()) {
      headers.emplace("Set-Cookie", make_clear_session_set_cookie());
    }
    response->write(SimpleWeb::StatusCode::success_ok, ok.dump(), headers);
  }

  /**
   * @brief Get the welcome page.
   * @param response The HTTP response object.
   * @param request The HTTP request object.
   */
  void getWelcomePage(resp_https_t response, req_https_t request) {
    serve_spa_index(std::move(response), std::move(request));
  }

  void getTroubleshootingPage(resp_https_t response, req_https_t request) {
    serve_spa_index(std::move(response), std::move(request));
  }

  /**
   * @brief Get the favicon image.
   * @param response The HTTP response object.
   * @param request The HTTP request object.
   * @todo combine function with getSunshineLogoImage and possibly getNodeModules
   * @todo use mime_types map
   */
  bool isChildPath(fs::path const &base, fs::path const &query);

  void serve_image_file(resp_https_t response, req_https_t request, const std::string &filename, const std::vector<std::string> &fallbacks = {}) {
    if (!check_origin_web_ui_allowed(response, request)) {
      return;
    }
    print_req(request);

    std::error_code ec;
    const auto baseWebDir = web_dir();
    fs::path webDirPath = fs::weakly_canonical(baseWebDir, ec);
    if (ec) {
      webDirPath = baseWebDir;
      ec.clear();
    }
    fs::path imagesDirPath = fs::weakly_canonical(webDirPath / "images", ec);
    if (ec) {
      imagesDirPath = webDirPath / "images";
      ec.clear();
    }

    auto try_candidate = [&](const std::string &candidate) -> std::optional<fs::path> {
      if (candidate.empty() || candidate.find('/') != std::string::npos ||
          candidate.find('\\') != std::string::npos || candidate.find("..") != std::string::npos) {
        return std::nullopt;
      }
      std::error_code cand_ec;
      const auto resolved = fs::weakly_canonical(imagesDirPath / candidate, cand_ec);
      if (cand_ec || !isChildPath(resolved, imagesDirPath)) {
        return std::nullopt;
      }
      if (!fs::exists(resolved, cand_ec) || cand_ec || !fs::is_regular_file(resolved, cand_ec) || cand_ec) {
        return std::nullopt;
      }
      return resolved;
    };

    std::optional<fs::path> target = try_candidate(filename);
    if (!target) {
      for (const auto &fb : fallbacks) {
        target = try_candidate(fb);
        if (target) {
          break;
        }
      }
    }
    if (!target) {
      not_found(response, request);
      return;
    }

    std::string ext = target->extension().string();
    if (ext.size() <= 1 || ext[0] != '.') {
      bad_request(response, request);
      return;
    }
    ext = ext.substr(1);
    boost::algorithm::to_lower(ext);
    static const std::set<std::string> kAllowedImageExts {"ico", "png", "svg", "jpg", "jpeg", "gif", "webp"};
    if (!kAllowedImageExts.contains(ext)) {
      bad_request(response, request);
      return;
    }
    const auto mime_it = mime_types.find(ext);
    if (mime_it == mime_types.end()) {
      bad_request(response, request);
      return;
    }

    std::ifstream in(target->string(), std::ios::binary);
    if (!in) {
      not_found(response, request);
      return;
    }
    SimpleWeb::CaseInsensitiveMultimap headers;
    headers.emplace("Content-Type", mime_it->second);
    headers.emplace("X-Content-Type-Options", "nosniff");
    headers.emplace("X-Frame-Options", "DENY");
    headers.emplace("Content-Security-Policy", "frame-ancestors 'none';");
    response->write(SimpleWeb::StatusCode::success_ok, in, headers);
  }

  void getImageAsset(resp_https_t response, req_https_t request) {
    const std::string filename = request->path_match.size() >= 2 ? request->path_match[1].str() : std::string {};
    serve_image_file(std::move(response), std::move(request), filename);
  }

  void getFaviconImage(resp_https_t response, req_https_t request) {
    serve_image_file(std::move(response), std::move(request), "sunshine.ico", {"mizar.ico", "mizar-logo.svg", "mizar-icon.svg"});
  }

  void getSunshineLogoImage(resp_https_t response, req_https_t request) {
    serve_image_file(std::move(response), std::move(request), "logo-sunshine-45.png", {"mizar-logo.png", "mizar-logo.svg", "mizar-icon.svg"});
  }

  void getSunshinePlayingSvg(resp_https_t response, req_https_t request) {
    serve_image_file(std::move(response), std::move(request), "sunshine-playing.svg", {"mizar-playing.svg", "mizar-logo.svg"});
  }

  void getSunshinePlayingPng(resp_https_t response, req_https_t request) {
    serve_image_file(std::move(response), std::move(request), "sunshine-playing.png", {"mizar-playing.png", "mizar-logo.png", "mizar-logo.svg"});
  }

  /**
   * @brief Check if a path is a child of another path.
   * @param base The base path.
   * @param query The path to check.
   * @return True if the path is a child of the base path, false otherwise.
   */
  bool isChildPath(fs::path const &base, fs::path const &query) {
    std::error_code ec;
    auto relPath = fs::relative(base, query, ec);
    return !ec && !relPath.empty() && *(relPath.begin()) != fs::path("..");
  }

  /**
   * @brief Get an asset from the node_modules directory.
   * @param response The HTTP response object.
   * @param request The HTTP request object.
   */
  void getNodeModules(resp_https_t response, req_https_t request) {
    if (!check_origin_web_ui_allowed(response, request)) {
      return;
    }
    print_req(request);
    std::error_code ec;
    const auto baseWebDir = web_dir();
    fs::path webDirPath = fs::weakly_canonical(baseWebDir, ec);
    if (ec) {
      webDirPath = baseWebDir;
      ec.clear();
    }
    fs::path nodeModulesPath = fs::weakly_canonical(webDirPath / "assets", ec);
    if (ec) {
      nodeModulesPath = webDirPath / "assets";
      ec.clear();
    }

    // .relative_path is needed to shed any leading slash that might exist in the request path
    auto filePath = fs::weakly_canonical(webDirPath / fs::path(request->path).relative_path(), ec);

    // Don't do anything if file does not exist or is outside the assets directory
    if (ec || !isChildPath(filePath, nodeModulesPath)) {
      BOOST_LOG(warning) << "Someone requested a path " << filePath << " that is outside the assets folder";
      bad_request(response, request);
      return;
    }
    if (!fs::exists(filePath, ec) || ec) {
      not_found(response, request);
      return;
    }
    if (!fs::is_regular_file(filePath, ec) || ec) {
      bad_request(response, request);
      return;
    }

    auto relPath = fs::relative(filePath, webDirPath, ec);
    // get the mime type from the file extension mime_types map
    // remove the leading period from the extension safely
    const std::string ext = relPath.extension().string();
    if (ec || ext.size() <= 1 || ext[0] != '.') {
      bad_request(response, request);
      return;
    }
    auto mimeType = mime_types.find(ext.substr(1));
    // check if the extension is in the map at the x position
    if (mimeType == mime_types.end()) {
      bad_request(response, request);
      return;
    }

    // if it is, set the content type to the mime type
    SimpleWeb::CaseInsensitiveMultimap headers;
    headers.emplace("Content-Type", mimeType->second);
    headers.emplace("X-Content-Type-Options", "nosniff");
    headers.emplace("X-Frame-Options", "DENY");
    headers.emplace("Content-Security-Policy", "frame-ancestors 'none';");
    std::ifstream in(filePath.string(), std::ios::binary);
    response->write(SimpleWeb::StatusCode::success_ok, in, headers);
  }

  namespace {
    std::mutex apps_mutex;

    std::string apps_version(const std::string &content) {
      return "\"" + util::hex(crypto::hash(content)).to_string() + "\"";
    }

    bool apps_changed(resp_https_t response, req_https_t request, const std::string &content) {
      const auto version = request->header.find("If-Match");
      if (version == request->header.end() || version->second == apps_version(content)) {
        return false;
      }
      response->write(SimpleWeb::StatusCode::client_error_precondition_failed,
                      R"({"error":"Application list changed. Reload the page and try again."})", make_json_security_headers());
      return true;
    }

    void commit_apps(const nlohmann::json &tree) {
      const auto content = tree.dump(4);
      std::istringstream input(content);
      auto catalog = proc::parse_catalog(input);
      file_handler::write_file_atomic(config::stream.file_apps, content);
      proc::proc.replace_catalog(std::move(catalog));
    }
  }  // namespace

  /**
   * @brief Get the list of available applications.
   * @param response The HTTP response object.
   * @param request The HTTP request object.
   *
   * @api_examples{/api/apps| GET| null}
   */
  void getApps(resp_https_t response, req_https_t request) {
    if (!authenticate(response, request)) {
      return;
    }

    print_req(request);

    try {
      std::lock_guard lock(apps_mutex);
      std::string content = file_handler::read_file(config::stream.file_apps.c_str());
      nlohmann::json file_tree = nlohmann::json::parse(content);
      file_tree["appIds"] = nlohmann::json::array();
      std::istringstream input(content);
      const auto catalog = proc::parse_catalog(input);
      for (const auto &entry : catalog.apps) {
        file_tree["appIds"].push_back(entry.id);
      }

      // Legacy versions of Sunshine used strings for boolean and integers, let's convert them
      // List of keys to convert to boolean
      std::vector<std::string> boolean_keys = {
        "exclude-global-prep-cmd",
        "elevated",
        "auto-detach",
        "wait-all"
      };

      // List of keys to convert to integers
      std::vector<std::string> integer_keys = {
        "exit-timeout"
      };

      // Walk fileTree and convert true/false strings to boolean or integer values
      for (auto &app : file_tree["apps"]) {
        for (const auto &key : boolean_keys) {
          if (app.contains(key) && app[key].is_string()) {
            app[key] = app[key] == "true";
          }
        }
        for (const auto &key : integer_keys) {
          if (app.contains(key) && app[key].is_string()) {
            app[key] = std::stoi(app[key].get<std::string>());
          }
        }
        if (app.contains("prep-cmd")) {
          for (auto &prep : app["prep-cmd"]) {
            if (prep.contains("elevated") && prep["elevated"].is_string()) {
              prep["elevated"] = prep["elevated"] == "true";
            }
          }
        }
      }

      auto headers = make_json_security_headers();
      headers.emplace("ETag", apps_version(content));
      response->write(file_tree.dump(), headers);
    } catch (std::exception &e) {
      BOOST_LOG(warning) << "GetApps: "sv << e.what();
      bad_request(response, request, e.what());
    }
  }

  /**
   * @brief Remove object members whose values are JSON null.
   *
   * @param object JSON object to mutate.
   * @param members Member names to inspect.
   */
  void erase_null_members(nlohmann::json &object, std::initializer_list<const char *> members) {
    for (const char *member : members) {
      if (object.contains(member) && object[member].is_null()) {
        object.erase(member);
      }
    }
  }

  /**
   * @brief Drop empty or invalid prep-cmd arrays and null prep-command members.
   *
   * @param input_tree Application JSON from the save request, mutated in place.
   */
  void normalize_prep_cmd_field(nlohmann::json &input_tree) {
    if (!input_tree.contains("prep-cmd")) {
      return;
    }
    if (!input_tree["prep-cmd"].is_array() || input_tree["prep-cmd"].empty()) {
      input_tree.erase("prep-cmd");
      return;
    }

    for (auto &cmd : input_tree["prep-cmd"]) {
      if (!cmd.is_object()) {
        continue;
      }
      erase_null_members(cmd, {"do", "undo", "elevated"});
    }
  }

  /**
   * @brief Drop empty or invalid detached command arrays.
   *
   * @param input_tree Application JSON from the save request, mutated in place.
   */
  void normalize_detached_field(nlohmann::json &input_tree) {
    if (!input_tree.contains("detached")) {
      return;
    }
    if (!input_tree["detached"].is_array() || input_tree["detached"].empty()) {
      input_tree.erase("detached");
    }
  }

  /**
   * @brief Trim cover paths and omit missing, non-string, empty, or whitespace-only values.
   *
   * @param input_tree Application JSON from the save request, mutated in place.
   */
  void normalize_image_path_field(nlohmann::json &input_tree) {
    std::string image_path;
    if (input_tree.contains("image-path") && input_tree["image-path"].is_string()) {
      image_path = input_tree["image-path"].get<std::string>();
    }
    boost::trim(image_path);
    if (image_path.empty()) {
      input_tree.erase("image-path");
      return;
    }
    input_tree["image-path"] = image_path;
  }

  /**
   * @brief Omit null optional application fields and normalize empty collections and cover paths.
   *
   * Required `name`/`index` handling stays with the caller. Explicit `false` and `0` values are kept.
   * Null `do`, `undo`, and `elevated` members are removed from preparation-command objects.
   * Missing, non-string, empty, or whitespace-only image-path values are omitted from the saved
   * application. Nonempty string values are trimmed before saving.
   *
   * @param input_tree Application JSON from the save request, mutated in place.
   */
  void normalize_optional_app_fields(nlohmann::json &input_tree) {
    erase_null_members(input_tree, {
                                     "prep-cmd",
                                     "detached",
                                     "exclude-global-prep-cmd",
                                     "elevated",
                                     "auto-detach",
                                     "wait-all",
                                     "exit-timeout",
                                     "cmd",
                                     "output",
                                     "working-dir",
                                     "image-path",
                                   });
    normalize_prep_cmd_field(input_tree);
    normalize_detached_field(input_tree);
    normalize_image_path_field(input_tree);
  }

  /**
   * @brief Save an application. To save a new application the index must be `-1`. To update an existing application, you must provide the current index of the application.
   * @param response The HTTP response object.
   * @param request The HTTP request object.
   * The body for the post request should be JSON serialized in the following format:
   * @code{.json}
   * {
   *   "name": "Application Name",
   *   "output": "Log Output Path",
   *   "cmd": "Command to run the application",
   *   "index": -1,
   *   "exclude-global-prep-cmd": false,
   *   "elevated": false,
   *   "auto-detach": true,
   *   "wait-all": true,
   *   "exit-timeout": 5,
   *   "prep-cmd": [
   *     {
   *       "do": "Command to prepare",
   *       "undo": "Command to undo preparation",
   *       "elevated": false
   *     }
   *   ],
   *   "detached": [
   *     "Detached command"
   *   ],
   *   "image-path": "Full path to the application image. Must be a png file."
   * }
   * @endcode
   *
   * Missing, non-string, empty, or whitespace-only image-path values are omitted
   * from the saved application. Nonempty string values are trimmed before saving.
   * Null optional fields are omitted before persistence; explicit `false` and `0` are preserved.
   *
   * @api_examples{/api/apps| POST| {"name":"Hello, World!","index":-1}}
   */
  void saveApp(resp_https_t response, req_https_t request) {
    print_req(request);

    std::stringstream ss;
    ss << request->content.rdbuf();
    try {
      nlohmann::json output_tree;
      auto input_tree = nlohmann::json::parse(ss);
      std::lock_guard lock(apps_mutex);
      const auto file = file_handler::read_file(config::stream.file_apps.c_str());
      if (apps_changed(response, request, file)) return;
      nlohmann::json file_tree = nlohmann::json::parse(file);

      normalize_optional_app_fields(input_tree);

      auto &apps_node = file_tree["apps"];
      int index = input_tree["index"].get<int>();  // this will intentionally cause exception if the provided value is the wrong type

      input_tree.erase("index");

      if (index == -1) {
        apps_node.push_back(input_tree);
      } else {
        if (!check_app_index(response, request, apps_node, index)) return;
        apps_node[index] = std::move(input_tree);
      }

      // Sort the apps array by name
      commit_apps(file_tree);

      output_tree["status"] = true;
      send_response(response, output_tree);
    } catch (const std::system_error &e) {
      BOOST_LOG(error) << "Saving applications failed: "sv << e.what();
      response->write(SimpleWeb::StatusCode::server_error_internal_server_error, R"({"error":"Failed to write applications"})", make_json_security_headers());
    } catch (std::exception &e) {
      BOOST_LOG(warning) << "SaveApp: "sv << e.what();
      bad_request(response, request, e.what());
    }
  }

  /**
   * @brief Close the currently running application.
   * @param response The HTTP response object.
   * @param request The HTTP request object.
   *
   * @api_examples{/api/apps/close| POST| null}
   */
  void closeApp(resp_https_t response, req_https_t request) {
    print_req(request);
    const auto raw = request->content.string();
    if (!raw.empty()) {
      const auto body = nlohmann::json::parse(raw, nullptr, false);
      if (!body.is_object()) return bad_request(response, request, "Invalid application");
      if (body.contains("id")) {
        const auto running = proc::proc.running();
        if (running <= 0 || body.at("id") != std::to_string(running)) {
          return response->write(SimpleWeb::StatusCode::client_error_conflict, R"({"error":"app_changed"})", make_json_security_headers());
        }
      }
    }

    terminate_all_host_sessions();

    nlohmann::json output_tree;
    output_tree["status"] = true;
    send_response(response, output_tree);
  }

  /**
   * @brief Delete an application.
   * @param response The HTTP response object.
   * @param request The HTTP request object.
   *
   * @api_examples{/api/apps/9999| DELETE| null}
   */
  void deleteApp(resp_https_t response, req_https_t request) {
    print_req(request);

    try {
      nlohmann::json output_tree;
      const int index = std::stoi(request->path_match[1]);
      std::lock_guard lock(apps_mutex);
      const auto file = file_handler::read_file(config::stream.file_apps.c_str());
      if (apps_changed(response, request, file)) return;
      auto file_tree = nlohmann::json::parse(file);
      auto &apps = file_tree.at("apps");
      if (!check_app_index(response, request, apps, index)) return;
      apps.erase(index);
      commit_apps(file_tree);

      output_tree["status"] = true;
      output_tree["result"] = std::format("application {} deleted", index);
      send_response(response, output_tree);
    } catch (const std::system_error &e) {
      BOOST_LOG(error) << "Saving applications failed: "sv << e.what();
      response->write(SimpleWeb::StatusCode::server_error_internal_server_error, R"({"error":"Failed to write applications"})", make_json_security_headers());
    } catch (std::exception &e) {
      BOOST_LOG(warning) << "DeleteApp: "sv << e.what();
      bad_request(response, request, e.what());
    }
  }

  /**
   * @brief Get the list of paired clients.
   * @param response The HTTP response object.
   * @param request The HTTP request object.
   *
   * @api_examples{/api/clients/list| GET| null}
   */
  void getClients(resp_https_t response, req_https_t request) {
    if (!authenticate(response, request)) {
      return;
    }

    print_req(request);

    const nlohmann::json named_certs = nvhttp::get_all_clients();

    nlohmann::json output_tree;
    output_tree["named_certs"] = named_certs;
    output_tree["browserSessions"] = web_session_store().list_sessions(extract_cookie(request, SESSION_COOKIE_NAME).value_or(""));
    output_tree["status"] = true;
    send_response(response, output_tree);
  }

  /**
   * @brief Unpair a client.
   * @param response The HTTP response object.
   * @param request The HTTP request object.
   * The body for the post request should be JSON serialized in the following format:
   * @code{.json}
   * {
   *  "uuid": "<uuid>"
   * }
   * @endcode
   *
   * @api_examples{/api/unpair| POST| {"uuid":"1234"}}
   */
  void unpair(resp_https_t response, req_https_t request) {
    print_req(request);

    std::stringstream ss;
    ss << request->content.rdbuf();

    try {
      // TODO: Input Validation
      nlohmann::json output_tree;
      const nlohmann::json input_tree = nlohmann::json::parse(ss);
      const std::string uuid = input_tree.value("uuid", "");
      output_tree["status"] = nvhttp::unpair_client(uuid);
      send_response(response, output_tree);
    } catch (std::exception &e) {
      BOOST_LOG(warning) << "Unpair: "sv << e.what();
      bad_request(response, request, e.what());
    }
  }

  /**
   * @brief Set client UI scale factor.
   * @param response The HTTP response object.
   * @param request The HTTP request object.
   * The body for the post request should be JSON serialized in the following format:
   * @code{.json}
   * {
   *  "uuid": "<uuid>",
   *  "scale": 1.5
   * }
   * @endcode
   *
   * @api_examples{/api/clients/scale| POST| {"uuid":"1234","scale":1.5}}
   */
  void setClientScale(resp_https_t response, req_https_t request) {
    print_req(request);

    std::stringstream ss;
    ss << request->content.rdbuf();

    try {
      nlohmann::json output_tree;
      const nlohmann::json input_tree = nlohmann::json::parse(ss);
      const std::string uuid = input_tree.value("uuid", "");
      const double scale = input_tree.value("scale", 0.0);
      output_tree["status"] = nvhttp::set_client_scale(uuid, scale);
      send_response(response, output_tree);
    } catch (std::exception &e) {
      BOOST_LOG(warning) << "Set client scale: "sv << e.what();
      bad_request(response, request, e.what());
    }
  }

  /**
   * @brief Unpair all clients.
   * @param response The HTTP response object.
   * @param request The HTTP request object.
   *
   * @api_examples{/api/clients/unpair-all| POST| null}
   */
  void unpairAll(resp_https_t response, req_https_t request) {
    print_req(request);

    nvhttp::erase_all_clients();
    terminate_all_host_sessions();

    nlohmann::json output_tree;
    output_tree["status"] = true;
    send_response(response, output_tree);
  }

  namespace {
    constexpr std::string_view CONFIG_SECRET_MASK = "********";

    bool is_masked_config_key(std::string_view key) {
      return key == "webrtc_turn_password"sv || key == "webrtc_turn_secret"sv;
    }

    std::string mask_webrtc_ice_servers(std::string_view spec) {
      std::string out;
      out.reserve(spec.size());
      auto is_delim = [](unsigned char c) {
        return c == ',' || c == ';' || std::isspace(c);
      };

      std::size_t pos = 0;
      while (pos < spec.size()) {
        if (is_delim(static_cast<unsigned char>(spec[pos]))) {
          out.push_back(spec[pos]);
          ++pos;
          continue;
        }
        std::size_t end = pos;
        while (end < spec.size() && !is_delim(static_cast<unsigned char>(spec[end]))) {
          ++end;
        }
        const std::string_view token = spec.substr(pos, end - pos);
        pos = end;

        const auto colon = token.find(':');
        if (colon == std::string_view::npos || colon == 0 || colon + 1 >= token.size()) {
          out.append(token);
          continue;
        }
        std::string scheme;
        scheme.reserve(colon);
        for (std::size_t i = 0; i < colon; ++i) {
          scheme.push_back(static_cast<char>(std::tolower(static_cast<unsigned char>(token[i]))));
        }
        if (scheme != "turn" && scheme != "turns") {
          out.append(token);
          continue;
        }

        std::size_t rest_offset = colon + 1;
        if (rest_offset + 2 <= token.size() && token[rest_offset] == '/' && token[rest_offset + 1] == '/') {
          rest_offset += 2;
        }
        const std::string_view rest = token.substr(rest_offset);
        const auto query_pos = rest.find('?');
        const std::string_view authority = (query_pos == std::string_view::npos) ? rest : rest.substr(0, query_pos);
        const auto at_pos = authority.rfind('@');
        if (at_pos == std::string_view::npos) {
          out.append(token);
          continue;
        }
        const std::string_view userinfo = authority.substr(0, at_pos);
        const auto pass_sep = userinfo.find(':');
        if (pass_sep == std::string_view::npos) {
          out.append(token);
          continue;
        }
        out.append(token.substr(0, rest_offset));
        out.append(userinfo.substr(0, pass_sep + 1));
        out.append(CONFIG_SECRET_MASK);
        out.append(rest.substr(at_pos));
      }
      return out;
    }

    bool has_control_chars(std::string_view input) {
      for (unsigned char c : input) {
        if (c < 0x20 || c == 0x7F) {
          return true;
        }
      }
      return false;
    }

    bool is_valid_config_key(std::string_view key) {
      if (key.empty() || has_control_chars(key)) {
        return false;
      }
      if (std::isspace(static_cast<unsigned char>(key.front())) || std::isspace(static_cast<unsigned char>(key.back()))) {
        return false;
      }
      return key.find('=') == std::string_view::npos && key.find('#') == std::string_view::npos;
    }

    bool has_config_value_injection(std::string_view value) {
      return has_control_chars(value) || value.find('#') != std::string_view::npos;
    }

    void write_config_vars_atomic(const std::string &path, const std::unordered_map<std::string, std::string> &vars) {
      std::stringstream config_stream;
      for (const auto &[k, v] : vars) {
        if (v.empty() || !is_valid_config_key(k) || has_control_chars(v)) {
          continue;
        }
        config_stream << k << " = " << v << std::endl;
      }
      file_handler::write_file_atomic(path, config_stream.str());
    }
  }  // namespace

  /**
   * @brief Get the configuration settings.
   * @param response The HTTP response object.
   * @param request The HTTP request object.
   *
   * @api_examples{/api/config| GET| null}
   */
  namespace {
    nlohmann::json discover_endpoints(std::uint16_t web_port);
  }  // namespace

  void getConfig(resp_https_t response, req_https_t request) {
    if (!authenticate(response, request)) {
      return;
    }

    print_req(request);

    nlohmann::json output_tree;
    output_tree["status"] = true;
    output_tree["platform"] = SUNSHINE_PLATFORM;
    output_tree["version"] = PROJECT_VERSION;
    output_tree["schema"] = config::config_schema_to_json();

    std::unordered_map<std::string, std::string> vars;
    {
      std::lock_guard<std::mutex> lock(config::config_file_mutex());
      vars = config::parse_config(file_handler::read_file(config::sunshine.config_file.c_str()));
    }

    output_tree["schema"]["pendingRestart"] = config::pending_restart_fields(vars);
    output_tree["schema"]["startupValues"] = config::startup_display_values();
    const auto encoder = video::encoder_status();
    output_tree["schema"]["encoder"] = {
      {"state", encoder.state}, {"name", encoder.name},
      {"hevc", encoder.hevc_mode}, {"av1", encoder.av1_mode},
      {"hevcDisabled", config::video.hevc_mode == 1}, {"av1Disabled", config::video.av1_mode == 1},
    };

    // Enrich machine-specific enum fields with live detected displays, audio devices, and network interfaces.
    if (output_tree["schema"].contains("fields") && output_tree["schema"]["fields"].is_array()) {
      auto append_unique_opt = [](nlohmann::json &opts, const std::string &value, const std::string &label) {
        if (value.empty()) {
          return;
        }
        for (const auto &existing : opts) {
          if (existing.value("value", std::string {}) == value) {
            return;
          }
        }
        opts.push_back({
          {"value", value},
          {"fallbackLabel", label.empty() ? value : label},
        });
      };

      const auto displays = platf::enumerate_displays(platf::mem_type_e::unknown);
      const auto audio_devices = platf::enumerate_audio_devices();
      const auto endpoints = discover_endpoints(net::map_port(PORT_HTTPS));

      for (auto &field : output_tree["schema"]["fields"]) {
        const auto key = field.value("key", std::string {});
        if (key == "output_name") {
          auto &opts = field["options"];
          std::unordered_map<std::string, int> name_counts;
          for (const auto &d : displays) {
            ++name_counts[d.friendly_name.empty() ? d.display_name : d.friendly_name];
          }
          for (const auto &d : displays) {
            std::string label = d.friendly_name.empty() ? d.display_name : d.friendly_name;
            if (name_counts[label] > 1 && d.display_name != label) {
              label += " (" + d.display_name + ")";
            }
            if (d.is_primary) {
              label += " · Main";
            }
            append_unique_opt(opts, d.display_name, label);
          }
          if (const auto it = vars.find("output_name"); it != vars.end() && !it->second.empty()) {
            append_unique_opt(opts, it->second, it->second);
          }
        } else if (key == "audio_sink") {
          auto &opts = field["options"];
          for (const auto &dev : audio_devices) {
            if (dev.input_channels > 0) {
              append_unique_opt(opts, dev.name, dev.name);
            }
          }
          if (const auto it = vars.find("audio_sink"); it != vars.end() && !it->second.empty()) {
            append_unique_opt(opts, it->second, it->second);
          }
        } else if (key == "virtual_sink") {
          auto &opts = field["options"];
          for (const auto &dev : audio_devices) {
            if (dev.output_channels > 0 && dev.input_channels > 0) {
              append_unique_opt(opts, dev.name, dev.name);
            }
          }
          for (const auto &dev : audio_devices) {
            if (dev.output_channels > 0 && dev.input_channels == 0) {
              append_unique_opt(opts, dev.name, dev.name);
            }
          }
          if (const auto it = vars.find("virtual_sink"); it != vars.end() && !it->second.empty()) {
            append_unique_opt(opts, it->second, it->second);
          }
        } else if (key == "bind_address") {
          auto &opts = field["options"];
          for (const auto &ep : endpoints) {
            const auto addr = ep.value("address", std::string {});
            const auto iface = ep.value("name", std::string {});
            const std::string label = (!iface.empty() && iface != addr) ? (addr + " (" + iface + ")") : addr;
            append_unique_opt(opts, addr, label);
          }
          if (const auto it = vars.find("bind_address"); it != vars.end() && !it->second.empty()) {
            append_unique_opt(opts, it->second, it->second);
          }
        }
      }
    }
    for (auto &[name, value] : vars) {
      if (is_masked_config_key(name) && !value.empty()) {
        output_tree[name] = std::string(CONFIG_SECRET_MASK);
      } else if (name == "webrtc_ice_servers"sv && !value.empty()) {
        output_tree[name] = mask_webrtc_ice_servers(value);
      } else {
        output_tree[name] = std::move(value);
      }
    }

    send_response(response, output_tree);
  }

  /**
   * @brief Save the configuration settings.
   * @param response The HTTP response object.
   * @param request The HTTP request object.
   * The body for the post request should be JSON serialized in the following format:
   * @code{.json}
   * {
   *   "key": "value"
   * }
   * @endcode
   *
   * @attention{It is recommended to ONLY save the config settings that differ from the default behavior.}
   *
   * @api_examples{/api/config| POST| {"key":"value"}}
   */
  void saveConfig(resp_https_t response, req_https_t request) {
    print_req(request);

    std::stringstream ss;
    ss << request->content.rdbuf();
    try {
      nlohmann::json output_tree;
      nlohmann::json input_tree = nlohmann::json::parse(ss);
      if (!input_tree.is_object()) {
        bad_request(response, request, "Configuration payload must be a JSON object");
        return;
      }

      for (const auto &[k, v] : input_tree.items()) {
        if (!is_valid_config_key(k)) {
          bad_request(response, request, "Invalid configuration key");
          return;
        }
        if (v.is_null()) {
          continue;
        }
        if (v.is_string()) {
          const auto str_val = v.get<std::string>();
          if (!str_val.empty() && has_config_value_injection(str_val)) {
            bad_request(response, request, "Invalid characters in configuration value");
            return;
          }
        } else {
          const auto dumped = v.dump();
          if (has_control_chars(dumped)) {
            bad_request(response, request, "Invalid control characters in configuration value");
            return;
          }
        }
      }

      const bool has_ft_dir = input_tree.contains("web_file_transfer_dir");
      std::string requested_ft_dir;
      if (has_ft_dir && !input_tree["web_file_transfer_dir"].is_null()) {
        if (!input_tree["web_file_transfer_dir"].is_string()) {
          bad_request(response, request, "web_file_transfer_dir must be a string");
          return;
        }
        requested_ft_dir = input_tree["web_file_transfer_dir"].get<std::string>();
      }

      int next_max_bitrate = 0;
      if (auto it = input_tree.find("max_bitrate"); it != input_tree.end() && !it->is_null()) {
        if (it->is_string()) {
          next_max_bitrate = config::parse_max_bitrate(it->get_ref<const std::string &>());
        } else if (it->is_number()) {
          const double kbps = it->get<double>();
          if (kbps > 0 && std::trunc(kbps) == kbps) {
            next_max_bitrate = static_cast<int>(std::min<double>(kbps, std::numeric_limits<int>::max()));
          }
        }
        *it = next_max_bitrate;
      }
      bool bitrate_cap_changed = false;
      {
        std::lock_guard<std::mutex> lock(config::config_file_mutex());
        const auto existing_vars = config::parse_config(file_handler::read_file(config::sunshine.config_file.c_str()));

        std::unique_lock policy_lock(file_policy_mutex);
        const bool update_dir = has_ft_dir && requested_ft_dir != config::stream.web_file_transfer_dir;
        std::string effective_ft_dir = config::stream.web_file_transfer_dir;
        if (update_dir) {
          auto &wf_svc = web_files_service();
          const auto ft_res = wf_svc.prepare_default_dir(requested_ft_dir);
          if (ft_res.http_status != 200) {
            bad_request(response, request, ft_res.body.value("error", "Invalid web_file_transfer_dir"));
            return;
          }
          effective_ft_dir = ft_res.body.value("configValue", std::string {});
          if (has_config_value_injection(effective_ft_dir)) {
            bad_request(response, request, "Invalid characters in web_file_transfer_dir");
            return;
          }
        }

        std::stringstream config_stream;
        for (const auto &[k, v] : input_tree.items()) {
          if (k == "web_file_transfer_dir") {
            continue;
          }
          if (v.is_null()) {
            continue;
          }
          if (v.is_string()) {
            std::string val = v.get<std::string>();
            if (val.empty()) {
              continue;
            }
            if (is_masked_config_key(k) && val == CONFIG_SECRET_MASK) {
              auto it = existing_vars.find(k);
              if (it == existing_vars.end() || it->second.empty() || has_config_value_injection(it->second)) {
                continue;
              }
              val = it->second;
            } else if (k == "webrtc_ice_servers"sv) {
              auto it = existing_vars.find(k);
              if (it != existing_vars.end() && !it->second.empty() &&
                  !has_config_value_injection(it->second) &&
                  val == mask_webrtc_ice_servers(it->second)) {
                val = it->second;
              }
            }
            config_stream << k << " = " << val << std::endl;
          } else {
            config_stream << k << " = " << v.dump() << std::endl;
          }
        }
        if (!effective_ft_dir.empty()) {
          config_stream << "web_file_transfer_dir = " << effective_ft_dir << std::endl;
        }

        file_handler::write_file_atomic(config::sunshine.config_file, config_stream.str());
        auto parse_runtime_bool = [](const nlohmann::json &val, bool fallback) -> bool {
          if (val.is_boolean()) {
            return val.get<bool>();
          }
          if (val.is_number_integer()) {
            const auto n = val.get<std::int64_t>();
            if (n == 1) {
              return true;
            }
            if (n == 0) {
              return false;
            }
            return fallback;
          }
          if (val.is_string()) {
            if (const auto parsed = config::parse_bool_strict(val.get<std::string>())) {
              return *parsed;
            }
          }
          return fallback;
        };
        if (auto it = input_tree.find("web_file_transfer"); it != input_tree.end() && !it->is_null()) {
          const bool prev_ft = config::sunshine.web_file_transfer;
          config::sunshine.web_file_transfer = parse_runtime_bool(*it, prev_ft);
          if (prev_ft && !config::sunshine.web_file_transfer) {
            ++file_policy_generation;
            web_files_service().cleanup_all();
          }
        }
        if (auto it = input_tree.find("web_files_allow_home"); it != input_tree.end() && !it->is_null()) {
          const bool previous = config::sunshine.web_files_allow_home.load();
          const bool next = parse_runtime_bool(*it, previous);
          if (next != previous) {
            ++file_policy_generation;
            web_files_service().cleanup_all();
            config::sunshine.web_files_allow_home = next;
            web_files_service();  // Reinitialize the root before admitting new operations.
          }
        }
        if (update_dir) {
          web_files_service().restore_configured_default_dir(effective_ft_dir);
          config::stream.web_file_transfer_dir = effective_ft_dir;
        }
        policy_lock.unlock();

        // Serialize worker transitions with the persisted configuration. Publish
        // disabled before draining, and enabled only once the worker is ready.
        if (auto it = input_tree.find("clipboard_sync"); it != input_tree.end() && !it->is_null()) {
          const bool enabled = parse_runtime_bool(*it, config::input.clipboard_sync);
          if (!enabled && config::input.clipboard_sync) {
            config::input.clipboard_sync = false;
            clipboard::stop();
          } else if (enabled && !config::input.clipboard_sync) {
            clipboard::start();
            config::input.clipboard_sync = true;
          }
        }
        if (next_max_bitrate != config::host_max_bitrate_kbps()) {
          BOOST_LOG(info) << "Host bitrate ceiling updated: "sv << config::host_max_bitrate_kbps()
                          << " -> "sv << next_max_bitrate << " Kbps (0 = none)"sv;
          config::set_host_max_bitrate_kbps(next_max_bitrate);
          bitrate_cap_changed = true;
        }
      }

      if (bitrate_cap_changed) {
        stream::session::apply_host_bitrate_cap();
      }

      output_tree["status"] = true;
      send_response(response, output_tree);
    } catch (const std::system_error &e) {
      BOOST_LOG(error) << "Saving configuration failed: "sv << e.what();
      response->write(SimpleWeb::StatusCode::server_error_internal_server_error, R"({"error":"Failed to write configuration"})", make_json_security_headers());
    } catch (std::exception &e) {
      BOOST_LOG(warning) << "SaveConfig: "sv << e.what();
      bad_request(response, request, e.what());
    }
  }

  /**
   * @brief Get an application's image.
   * @param response The HTTP response object.
   * @param request The HTTP request object.
   *
   * @note{The index in the url path is the application index.}
   *
   * @api_examples{/api/covers/9999 | GET| null}
   */
  void getCover(resp_https_t response, req_https_t request) {
    if (!authenticate(response, request, false, false)) {
      return;
    }

    print_req(request);

    try {
      const int index = std::stoi(request->path_match[1]);
      std::string file = file_handler::read_file(config::stream.file_apps.c_str());
      nlohmann::json file_tree = nlohmann::json::parse(file);
      auto &apps = file_tree["apps"];

      if (!check_app_index(response, request, apps, index)) return;
      auto &app = apps[index];

      // Get the image path from the app configuration
      std::string app_image_path;
      if (app.contains("image-path") && !app["image-path"].is_null()) {
        app_image_path = app["image-path"];
      }

      // Use validate_app_image_path to resolve and validate the path
      // This handles extension validation, PNG signature validation, and path resolution
      std::string validated_path = proc::validate_app_image_path(app_image_path);

      // Check if we got the default image path (means validation failed or no image configured)
      if (validated_path == DEFAULT_APP_IMAGE_PATH) {
        BOOST_LOG(debug) << "Application at index " << index << " does not have a valid cover image";
        not_found(response, request, "Cover image not found");
        return;
      }

      // Open and stream the validated file
      std::ifstream in(validated_path, std::ios::binary);
      if (!in) {
        BOOST_LOG(warning) << "Unable to read cover image file: " << validated_path;
        bad_request(response, request, "Unable to read cover image file");
        return;
      }

      SimpleWeb::CaseInsensitiveMultimap headers;
      headers.emplace("Content-Type", "image/png");
      headers.emplace("X-Frame-Options", "DENY");
      headers.emplace("Content-Security-Policy", "frame-ancestors 'none';");

      response->write(SimpleWeb::StatusCode::success_ok, in, headers);
    } catch (std::exception &e) {
      BOOST_LOG(warning) << "GetCover: "sv << e.what();
      bad_request(response, request, e.what());
    }
  }

  /**
   * @brief Upload a cover image.
   * @param response The HTTP response object.
   * @param request The HTTP request object.
   * The body for the post request should be JSON serialized in the following format:
   * @code{.json}
   * {
   *   "key": "igdb_<game_id>",
   *   "url": "https://images.igdb.com/igdb/image/upload/t_cover_big_2x/<slug>.png"
   * }
   * @endcode
   *
   * @api_examples{/api/covers/upload| POST| {"key":"igdb_1234","url":"https://images.igdb.com/igdb/image/upload/t_cover_big_2x/abc123.png"}}
   */
  void uploadCover(resp_https_t response, req_https_t request) {
    std::stringstream ss;
    ss << request->content.rdbuf();
    try {
      nlohmann::json output_tree;
      nlohmann::json input_tree = nlohmann::json::parse(ss);

      std::string key = input_tree.value("key", "");
      if (key.empty()) {
        bad_request(response, request, "Cover key is required");
        return;
      }
      std::string url = input_tree.value("url", "");

      const std::string coverdir = platf::appdata().string() + "/covers/";
      file_handler::make_directory(coverdir);

      const std::string escaped_key = http::url_escape(key);
      if (escaped_key.empty()) {
        bad_request(response, request, "Invalid cover key");
        return;
      }
      std::string path = coverdir + escaped_key + ".png";
      if (!url.empty()) {
        if (http::url_get_scheme(url) != "https" || http::url_get_host(url) != "images.igdb.com") {
          bad_request(response, request, "Only https://images.igdb.com is allowed");
          return;
        }
        if (!http::download_file(url, path)) {
          bad_request(response, request, "Failed to download cover");
          return;
        }
      } else {
        auto data = SimpleWeb::Crypto::Base64::decode(input_tree.value("data", ""));
        constexpr std::size_t kMaxCoverBytes = 10ULL * 1024ULL * 1024ULL;
        static constexpr std::array<unsigned char, 8> kPngMagic {0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A};
        if (data.size() < kPngMagic.size() || data.size() > kMaxCoverBytes ||
            std::memcmp(data.data(), kPngMagic.data(), kPngMagic.size()) != 0) {
          bad_request(response, request, "Invalid PNG cover image");
          return;
        }

        const fs::path target_path(path);
        const fs::path tmp_path(path + ".tmp");
        std::error_code ec;
        {
          std::ofstream imgfile(tmp_path, std::ios::binary | std::ios::trunc);
          if (!imgfile) {
            bad_request(response, request, "Failed to open cover file for writing");
            return;
          }
          imgfile.write(data.data(), static_cast<std::streamsize>(data.size()));
          imgfile.flush();
          if (!imgfile.good()) {
            imgfile.close();
            fs::remove(tmp_path, ec);
            bad_request(response, request, "Failed to write cover file");
            return;
          }
        }
        fs::rename(tmp_path, target_path, ec);
        if (ec) {
          std::error_code rm_ec;
          fs::remove(tmp_path, rm_ec);
          bad_request(response, request, "Failed to save cover file");
          return;
        }
      }
      output_tree["status"] = true;
      output_tree["path"] = path;
      send_response(response, output_tree);
    } catch (std::exception &e) {
      BOOST_LOG(warning) << "UploadCover: "sv << e.what();
      bad_request(response, request, e.what());
    }
  }

  namespace {
    constexpr std::size_t kDefaultJsonLogTail = 500;
    constexpr std::size_t kMaxLogTail = 5000;
    constexpr std::size_t kDiagnosticsLogTail = 200;

    std::string resolve_host_display_name() {
      return !config::nvhttp.sunshine_name.empty() ?
               config::nvhttp.sunshine_name :
               platf::get_host_name();
    }

    std::string resolve_running_app_name(int running_app_id) {
      if (running_app_id <= 0) {
        return {};
      }
      for (const auto &app : proc::proc.get_apps()) {
        try {
          if (std::stoi(app.id) == running_app_id) {
            return app.name;
          }
        } catch (...) {
        }
      }
      return {};
    }

    std::string format_url_host(const std::string &address) {
      return address.find(':') == std::string::npos ? address : '[' + address + ']';
    }

    nlohmann::json make_endpoint_entry(
      std::string name,
      std::string kind,
      std::string address,
      std::uint16_t web_port,
      bool is_primary
    ) {
      const std::string host = format_url_host(address);
      const std::string base = std::format("https://{}:{}", host, web_port);
      return nlohmann::json {
        {"name", std::move(name)},
        {"kind", std::move(kind)},
        {"address", std::move(address)},
        {"adminUrl", base + "/"},
        {"playUrl", base + "/play"},
        {"isPrimary", is_primary},
      };
    }

    bool is_tailscale_ipv4(const boost::asio::ip::address_v4::bytes_type &bytes) {
      // CGNAT 100.64.0.0/10 used by Tailscale.
      return bytes[0] == 100 && bytes[1] >= 64 && bytes[1] <= 127;
    }

    bool is_vpn_interface_name(std::string_view ifname) {
      for (const auto prefix : {"utun"sv, "tun"sv, "tap"sv, "ppp"sv, "wg"sv, "ipsec"sv}) {
        if (ifname.starts_with(prefix)) {
          return true;
        }
      }
      return false;
    }

    nlohmann::json discover_endpoints(std::uint16_t web_port) {
      nlohmann::json endpoints = nlohmann::json::array();
      endpoints.push_back(make_endpoint_entry("localhost", "loopback", "127.0.0.1", web_port, false));

#ifndef _WIN32
      std::set<std::string> seen {"127.0.0.1", "::1"};
      struct ifaddrs *raw_ifaddrs = nullptr;
      if (::getifaddrs(&raw_ifaddrs) == 0 && raw_ifaddrs != nullptr) {
        auto guard = util::fail_guard([raw_ifaddrs]() {
          ::freeifaddrs(raw_ifaddrs);
        });
        for (struct ifaddrs *ifa = raw_ifaddrs; ifa != nullptr; ifa = ifa->ifa_next) {
          if (!ifa->ifa_addr || !ifa->ifa_name) {
            continue;
          }
          if ((ifa->ifa_flags & IFF_UP) == 0 || (ifa->ifa_flags & IFF_LOOPBACK) != 0) {
            continue;
          }
          const int family = ifa->ifa_addr->sa_family;
          if (family != AF_INET && family != AF_INET6) {
            continue;
          }
          char buf[INET6_ADDRSTRLEN] = {};
          const void *src = family == AF_INET ?
                              static_cast<const void *>(&reinterpret_cast<struct sockaddr_in *>(ifa->ifa_addr)->sin_addr) :
                              static_cast<const void *>(&reinterpret_cast<struct sockaddr_in6 *>(ifa->ifa_addr)->sin6_addr);
          if (!::inet_ntop(family, src, buf, sizeof(buf))) {
            continue;
          }
          const std::string addr_str(buf);
          if (addr_str.empty() || seen.contains(addr_str)) {
            continue;
          }
          boost::system::error_code ec;
          const auto addr = boost::asio::ip::make_address(addr_str, ec);
          if (ec) {
            continue;
          }
          const std::string ifname(ifa->ifa_name);
          std::string kind;
          if (addr.is_v4()) {
            const auto bytes = addr.to_v4().to_bytes();
            if (bytes[0] == 169 && bytes[1] == 254) {
              continue;  // link-local
            }
            if (is_tailscale_ipv4(bytes)) {
              kind = "tailscale";
            } else if (is_vpn_interface_name(ifname)) {
              kind = "vpn";
            } else {
              kind = "lan";
            }
          } else {
            const auto v6 = addr.to_v6();
            if (v6.is_link_local() || v6.is_multicast() || v6.is_unspecified()) {
              continue;
            }
            std::string lower_addr = addr_str;
            boost::algorithm::to_lower(lower_addr);
            if (lower_addr.starts_with("fd7a:115c:a1e0:"sv)) {
              kind = "tailscale";
            } else if (is_vpn_interface_name(ifname)) {
              kind = "vpn";
            } else {
              kind = "ipv6";
            }
          }
          seen.insert(addr_str);
          endpoints.push_back(make_endpoint_entry(ifname, std::move(kind), addr_str, web_port, false));
        }
      }
#endif

      // Prefer primary en* LAN IPv4, then any LAN IPv4, then Tailscale, then VPN, then loopback.
      int primary_idx = 0;
      int best_score = 0;
      for (std::size_t i = 0; i < endpoints.size(); ++i) {
        const auto &ep = endpoints[i];
        const std::string kind = ep.value("kind", std::string {});
        const std::string name = ep.value("name", std::string {});
        const std::string address = ep.value("address", std::string {});
        const bool is_v4 = address.find(':') == std::string::npos;
        int score = 0;
        if (kind == "lan" && is_v4 && name.starts_with("en")) {
          score = 50;
        } else if (kind == "lan" && is_v4) {
          score = 40;
        } else if (kind == "tailscale" && is_v4) {
          score = 30;
        } else if (kind == "vpn" && is_v4) {
          score = 20;
        } else if (kind == "loopback") {
          score = 10;
        }
        if (score > best_score) {
          best_score = score;
          primary_idx = static_cast<int>(i);
        }
      }
      if (!endpoints.empty()) {
        endpoints[static_cast<std::size_t>(primary_idx)]["isPrimary"] = true;
      }
      return endpoints;
    }

    nlohmann::json build_active_sessions_json() {
      const auto running_sessions = stream::session::list_running_sessions();
      const std::string running_app_name = resolve_running_app_name(proc::proc.running());
      nlohmann::json sessions = nlohmann::json::array();
      for (const auto &s : running_sessions) {
        sessions.push_back({
          {"id", s.id},
          {"type", s.transport},
          {"clientName", s.transport == "webrtc" ? browser_display_name(s.device_id, s.client_name) : s.client_name},
          {"deviceId", s.device_id},
          {"address", s.client_address},
          {"network", browser_network(s.client_address)},
          {"appName", running_app_name},
          {"width", s.width},
          {"height", s.height},
          {"fps", s.fps},
          {"startedAt", s.started_at_ms},
          {"elapsedMs", s.elapsed_ms},
          {"targetKbps", s.total_bitrate_kbps},
          {"codec", s.video_format == 2 ? "AV1" : s.video_format == 1 ? "HEVC" : "H.264"},
          {"videoFrames", s.metrics.video_frames},
          {"videoBytes", s.metrics.video_bytes},
          {"timedFrames", s.metrics.timed_frames},
          {"encodeUs", s.metrics.encode_us},
        });
        auto &row = sessions.back();
        if (s.metrics.encoder) {
          row["encoder"] = s.metrics.encoder;
        }
        if (s.metrics.rtt_ms) {
          row["rttMs"] = *s.metrics.rtt_ms;
        }
        if (s.metrics.loss_pct) {
          row["lossPct"] = *s.metrics.loss_pct;
        }
      }
      return sessions;
    }

    std::size_t parse_tail_param(const SimpleWeb::CaseInsensitiveMultimap &query, std::size_t default_val) {
      const auto it = query.find("tail");
      if (it == query.end() || it->second.empty()) {
        return default_val;
      }
      std::size_t parsed = 0;
      const auto &raw = it->second;
      const auto [end, ec] = std::from_chars(raw.data(), raw.data() + raw.size(), parsed);
      if (ec != std::errc {} || end != raw.data() + raw.size() || parsed == 0) {
        return default_val;
      }
      return std::min(parsed, kMaxLogTail);
    }

    std::vector<std::string> read_log_lines_tail(const std::string &path, std::size_t max_lines) {
      std::vector<std::string> out;
      if (path.empty() || max_lines == 0) {
        return out;
      }
      std::ifstream file(path, std::ios::binary);
      if (!file) {
        return out;
      }
      std::deque<std::string> ring;
      std::string line;
      while (std::getline(file, line)) {
        if (!line.empty() && line.back() == '\r') {
          line.pop_back();
        }
        ring.push_back(std::move(line));
        if (ring.size() > max_lines) {
          ring.pop_front();
        }
      }
      out.assign(std::make_move_iterator(ring.begin()), std::make_move_iterator(ring.end()));
      return out;
    }

    std::string redact_home_path(std::string_view text) {
      std::string out(text);
      if (const char *home = std::getenv("HOME"); home != nullptr && std::strlen(home) > 1) {
        const std::string_view home_sv(home);
        std::size_t pos = 0;
        while ((pos = out.find(home_sv, pos)) != std::string::npos) {
          out.replace(pos, home_sv.size(), "~");
          pos += 1;
        }
      }
      return out;
    }

    std::string redact_diagnostic_text(std::string_view text) {
      std::string out = local_auth_token::redact(text);
      out = redact_home_path(out);
      // Keep the useful prefix, but never guess where a quoted value or header ends.
      static const std::regex secret(
        R"((password|passwd|secret|token|authorization|cookie|credential|api[_-]?key|pkey|private[_-]?key|salt|mizar_session|webrtc_ice_servers)["']?\s*[:=]|\bbearer\s+|\b(https?://|turns?:|stun:)[^\s/]*@)",
        std::regex::ECMAScript | std::regex::icase
      );
      std::smatch match;
      if (std::regex_search(out, match, secret)) {
        out.replace(match.position(), std::string::npos, "[REDACTED]");
      }
      return out;
    }

    bool is_sensitive_diagnostic_config_key(std::string_view key) {
      std::string lower(key);
      boost::algorithm::to_lower(lower);
      for (const auto needle : {"password"sv, "passwd"sv, "salt"sv, "secret"sv, "token"sv, "pkey"sv, "private_key"sv,
                                "cookie"sv, "credential"sv, "auth"sv, "api_key"sv, "apikey"sv, "webrtc_ice_servers"sv}) {
        if (lower.find(needle) != std::string::npos) {
          return true;
        }
      }
      return false;
    }

    nlohmann::json redact_config_for_diagnostics() {
      nlohmann::json out = nlohmann::json::object();
      std::unordered_map<std::string, std::string> vars;
      {
        std::lock_guard<std::mutex> lock(config::config_file_mutex());
        vars = config::parse_config(file_handler::read_file(config::sunshine.config_file.c_str()));
      }
      for (const auto &[k, v] : vars) {
        if (is_sensitive_diagnostic_config_key(k)) {
          out[k] = std::string(CONFIG_SECRET_MASK);
        } else {
          out[k] = redact_diagnostic_text(v);
        }
      }
      return out;
    }

    bool is_regular_readable_file(const std::string &path) {
      if (path.empty()) {
        return false;
      }
      std::error_code ec;
      const fs::path p(path);
      if (!fs::exists(p, ec) || ec || !fs::is_regular_file(p, ec) || ec) {
        return false;
      }
      return ::access(path.c_str(), R_OK) == 0;
    }

    std::optional<fs::path> find_sibling_vd_helper() {
#ifdef __APPLE__
      uint32_t size = 0;
      _NSGetExecutablePath(nullptr, &size);
      if (size == 0) {
        return std::nullopt;
      }
      std::string buf(size, '\0');
      if (_NSGetExecutablePath(buf.data(), &size) != 0) {
        return std::nullopt;
      }
      std::error_code ec;
      const auto exe_path = fs::weakly_canonical(fs::path(buf.c_str()), ec);
      if (ec) {
        return std::nullopt;
      }
      const auto helper_path = exe_path.parent_path() / "vd_helper";
      if (fs::exists(helper_path, ec) && !ec && ::access(helper_path.c_str(), X_OK) == 0) {
        return helper_path;
      }
#endif
      return std::nullopt;
    }

    nlohmann::json make_doctor_check(
      std::string id,
      std::string category,
      std::string status,
      std::string title,
      std::string detail,
      std::string remediation = {}
    ) {
      return nlohmann::json {
        {"id", std::move(id)},
        {"category", std::move(category)},
        {"status", std::move(status)},
        {"title", std::move(title)},
        {"detail", std::move(detail)},
        {"remediation", std::move(remediation)},
      };
    }

    // Only inspect this process's descriptors. A bound socket says nothing about
    // a client's route, firewall, NAT or ability to authenticate.
    using listener_map_t = std::map<std::pair<int, std::uint16_t>, std::set<std::string>>;

    std::optional<listener_map_t> local_listeners() {
#ifdef __APPLE__
      const auto pid = ::getpid();
      const int bytes = ::proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nullptr, 0);
      if (bytes <= 0) return std::nullopt;
      std::vector<proc_fdinfo> fds(bytes / sizeof(proc_fdinfo) + 32);
      const int used = ::proc_pidinfo(pid, PROC_PIDLISTFDS, 0, fds.data(), static_cast<int>(fds.size() * sizeof(proc_fdinfo)));
      if (used <= 0 || static_cast<std::size_t>(used) >= fds.size() * sizeof(proc_fdinfo)) return std::nullopt;
      fds.resize(used / sizeof(proc_fdinfo));
      listener_map_t sockets;
      for (const auto &fd : fds) {
        if (fd.proc_fdtype != PROX_FDTYPE_SOCKET) continue;
        // Darwin exposes the listen state via libproc. SO_ACCEPTCONN may return ENOPROTOOPT.
        socket_fdinfo info {};
        if (::proc_pidfdinfo(pid, fd.proc_fd, PROC_PIDFDSOCKETINFO, &info, sizeof(info)) != sizeof(info)) continue;
        const int type = info.psi.soi_type;
        if (type == SOCK_STREAM) {
          if (info.psi.soi_kind != SOCKINFO_TCP || info.psi.soi_proto.pri_tcp.tcpsi_state != TSI_S_LISTEN) continue;
        } else if (type != SOCK_DGRAM) {
          continue;
        }
        sockaddr_storage address {};
        socklen_t size = sizeof(address);
        if (::getsockname(fd.proc_fd, reinterpret_cast<sockaddr *>(&address), &size)) continue;
        const bool ipv4 = address.ss_family == AF_INET;
        if (!ipv4 && address.ss_family != AF_INET6) continue;
        const auto *v4 = reinterpret_cast<const sockaddr_in *>(&address);
        const auto *v6 = reinterpret_cast<const sockaddr_in6 *>(&address);
        const auto port = ntohs(ipv4 ? v4->sin_port : v6->sin6_port);
        char host[INET6_ADDRSTRLEN];
        const void *ip = ipv4 ? static_cast<const void *>(&v4->sin_addr) : static_cast<const void *>(&v6->sin6_addr);
        if (port && ::inet_ntop(address.ss_family, ip, host, sizeof(host))) sockets[{type, port}].insert(host);
      }
      return sockets;
#else
      return std::nullopt;
#endif
    }

    nlohmann::json doctor_network(nlohmann::json &checks, const nlohmann::json &endpoints, const std::string &bind) {
      const auto sockets = local_listeners();
      auto listeners = nlohmann::json::array();
      int missing = 0;
      const auto add = [&](const char *service, int type, std::uint16_t port) {
        const auto key = std::make_pair(type, port);
        const auto addresses = sockets && sockets->contains(key) ? sockets->at(key) : std::set<std::string> {};
        const bool tcp = type == SOCK_STREAM;
        if (sockets && tcp && addresses.empty()) ++missing;
        listeners.push_back({
          {"service", service}, {"transport", tcp ? "TCP" : "UDP"}, {"port", port}, {"addresses", addresses},
          {"state", !sockets ? "unknown" : !addresses.empty() ? "bound" : tcp ? "missing" : "idle"},
        });
      };
      add("web", SOCK_STREAM, net::map_port(PORT_HTTPS));
      add("moonlight", SOCK_STREAM, net::map_port(nvhttp::PORT_HTTP));
      add("moonlightTls", SOCK_STREAM, net::map_port(nvhttp::PORT_HTTPS));
      add("rtsp", SOCK_STREAM, net::map_port(rtsp_stream::RTSP_SETUP_PORT));
      add("video", SOCK_DGRAM, net::map_port(stream::VIDEO_STREAM_PORT));
      add("control", SOCK_DGRAM, net::map_port(stream::CONTROL_PORT));
      add("audio", SOCK_DGRAM, net::map_port(stream::AUDIO_STREAM_PORT));
      add("microphone", SOCK_DGRAM, net::map_port(stream::MIC_STREAM_PORT));
      checks.push_back(make_doctor_check(
        "network.listeners", "network", !sockets || missing ? "warn" : "pass", "Local TCP listeners",
        !sockets ? "Listener state is unavailable." : std::format("Missing TCP listeners: {}", missing),
        "Check the bind address and port conflicts. UDP ports can stay idle until streaming starts."
      ));

      int stun = 0, turn = 0, authenticated = 0;
      for (const auto &server : webrtc::configured_ice_servers()) {
        if (server.is_turn) {
          ++turn;
          if (!server.username.empty() && !server.credential.empty()) ++authenticated;
        } else {
          ++stun;
        }
      }
      const auto &range = config::stream.webrtc_port_range;
      const auto parsed = webrtc::parse_port_range(range);
      const bool invalid = (!range.empty() && !parsed) || (!config::stream.webrtc_ice_servers.empty() && !stun && !turn);
      checks.push_back(make_doctor_check(
        "network.ice", "network", invalid ? "warn" : "pass", "WebRTC ICE configuration",
        std::format("STUN={}, TURN={}, authenticated={}", stun, turn, authenticated),
        "Check the ICE server URLs and UDP port range in network settings."
      ));
      return {
        {"bind", bind}, {"interfaces", endpoints}, {"listeners", std::move(listeners)},
        {"ice", {
          {"stun", stun}, {"turn", turn}, {"authenticated", authenticated},
          {"udpRange", parsed ? std::format("{}-{}", parsed->begin, parsed->end) : range.empty() ? "auto" : "invalid"},
        }},
      };
    }

    nlohmann::json build_doctor_report() {
      nlohmann::json checks = nlohmann::json::array();

      const bool creds_ok = !http::get_user_creds().username.empty();
      checks.push_back(make_doctor_check(
        "security.credentials",
        "security",
        creds_ok ? "pass" : "warn",
        "Remote administrator credentials",
        creds_ok
          ? "Remote administrator credentials are configured for browser login and /play."
          : "Local console is protected by local-auth.token; remote browser access is disabled until remote credentials are configured.",
        creds_ok ? "" : "Configure remote administrator credentials in Settings -> Security to enable LAN or remote browser access."
      ));

      const std::string token_file = local_auth_token::current_path();
      if (!local_auth_token::is_initialized() || token_file.empty()) {
        checks.push_back(make_doctor_check(
          "security.local_token",
          "security",
          "warn",
          "Local loopback auth token",
          "Local authentication token is not currently active.",
          "Ensure Mizar can write local-auth.token inside its configuration directory."
        ));
      } else {
#ifndef _WIN32
        struct stat st {};
        const bool stat_ok = (::stat(token_file.c_str(), &st) == 0);
        const mode_t mode = stat_ok ? (st.st_mode & 0777) : 0;
        const bool mode_ok = stat_ok && S_ISREG(st.st_mode) && mode == 0600;
        checks.push_back(make_doctor_check(
          "security.local_token",
          "security",
          mode_ok ? "pass" : "fail",
          "Local loopback auth token",
          mode_ok ? "Active with owner-only permissions (0600)." : "Token file permissions are not 0600 or file is missing.",
          mode_ok ? "" : "Restart Mizar so it can regenerate local-auth.token with 0600 permissions."
        ));
#else
        checks.push_back(make_doctor_check("security.local_token", "security", "pass", "Local loopback auth token", "Active.", ""));
#endif
      }

      const bool wan_ui = (http::origin_web_ui_allowed == net::WAN);
      checks.push_back(make_doctor_check(
        "security.origin_policy",
        "security",
        wan_ui ? "warn" : "pass",
        "Web UI origin access policy",
        std::string("origin_web_ui_allowed is set to '") + std::string(net::to_enum_string(http::origin_web_ui_allowed)) + "'.",
        wan_ui ? "Restrict origin_web_ui_allowed to 'lan' or 'pc' unless remote HTTPS access is intentionally required." : ""
      ));

      const bool custom_tls_configured = !config::nvhttp.web_cert.empty() || !config::nvhttp.web_pkey.empty();
      if (custom_tls_configured) {
        const bool custom_tls_ok = is_regular_readable_file(config::nvhttp.web_cert) && is_regular_readable_file(config::nvhttp.web_pkey);
        checks.push_back(make_doctor_check(
          "security.tls_cert",
          "security",
          custom_tls_ok ? "pass" : "warn",
          "Custom Web UI TLS certificate",
          custom_tls_ok ? "Custom SNI certificate and private key are readable." : "Custom web_cert or web_pkey is missing or unreadable; falling back to default self-signed cert.",
          custom_tls_ok ? "" : "Verify web_cert and web_pkey paths in settings."
        ));
      } else {
        const bool default_tls_ok = is_regular_readable_file(config::nvhttp.cert) && is_regular_readable_file(config::nvhttp.pkey);
        checks.push_back(make_doctor_check(
          "security.tls_cert",
          "security",
          default_tls_ok ? "pass" : "fail",
          "Host TLS certificate",
          default_tls_ok ? "Default TLS certificate and key are present." : "Default TLS certificate or key is missing.",
          default_tls_ok ? "" : "Restart Mizar to regenerate TLS credentials."
        ));
      }

#ifdef __APPLE__
      const bool screen_ok = platf::is_screen_capture_allowed();
      checks.push_back(make_doctor_check(
        "permissions.screen_recording",
        "permissions",
        screen_ok ? "pass" : "fail",
        "Screen Recording permission",
        screen_ok ? "Screen Recording permission is granted." : "Screen Recording permission is not granted.",
        screen_ok ? "" : "Enable Mizar in System Settings -> Privacy & Security -> Screen Recording and restart."
      ));
#endif

      const auto displays = platf::display_names(platf::mem_type_e::unknown);
      checks.push_back(make_doctor_check(
        "capture.displays",
        "capture",
        displays.empty() ? "warn" : "pass",
        "Display enumeration",
        displays.empty() ? "No active displays detected." : std::format("{} display(s) detected.", displays.size()),
        displays.empty() ? "Connect a display or enable virtual display support." : ""
      ));

      const auto vd_helper = find_sibling_vd_helper();
      checks.push_back(make_doctor_check(
        "vdd.helper",
        "capture",
        vd_helper.has_value() ? "pass" : "warn",
        "Virtual display helper",
        vd_helper.has_value() ? "vd_helper binary is present and executable." : "vd_helper was not found beside the running executable.",
        vd_helper.has_value() ? "" : "Rebuild or reinstall Mizar.app so vd_helper is bundled alongside mizar-core."
      ));

      const auto encoder = video::encoder_status();
      const bool ready = encoder.state == "ready";
      checks.push_back(make_doctor_check(
        "encoder.hardware",
        "encoder",
        ready ? "pass" : encoder.state == "pending" ? "warn" : "fail",
        "Video encoder capabilities",
        ready ? std::format("encoder={}, H.264=available, HEVC={}, AV1={}", encoder.name,
                            encoder.hevc_mode >= 2 ? "enabled" : "disabled", encoder.av1_mode >= 2 ? "enabled" : "disabled") :
        encoder.state == "display" ? "No active display." :
        encoder.state == "pending" ? "Encoder probe pending." : "No usable display or encoder.",
        ready ? "" : "Check for an active display and Screen Recording access, then check the encoder settings."
      ));

      checks.push_back(make_doctor_check(
        "audio.streaming",
        "audio",
        config::audio.stream ? "pass" : "warn",
        "Audio streaming",
        std::format(
          "system_audio={}, microphone_redirect={}",
          config::audio.stream ? "enabled" : "disabled",
          config::audio.stream_mic ? "enabled" : "disabled"
        ),
        config::audio.stream ? "" : "Enable audio streaming in settings if remote audio is desired."
      ));

      const std::uint16_t web_port = net::map_port(PORT_HTTPS);
      const std::uint16_t https_port = net::map_port(nvhttp::PORT_HTTPS);
      const std::uint16_t rtsp_port = net::map_port(rtsp_stream::RTSP_SETUP_PORT);
      const bool ports_ok = web_port >= 1024 && https_port >= 1024 && rtsp_port >= 1024;
      const std::string bind_addr = net::get_bind_address(net::af_from_enum_string(config::sunshine.address_family));
      checks.push_back(make_doctor_check(
        "network.ports",
        "network",
        ports_ok ? "pass" : "warn",
        "Streaming and Web UI ports",
        std::format(
          "web={}, nvhttp_https={}, rtsp={}, bind={}{}",
          web_port,
          https_port,
          rtsp_port,
          bind_addr,
          needs_loopback_listener(bind_addr) ? " (+ loopback 127.0.0.1 companion)" : ""
        ),
        ports_ok ? "" : "Choose a base port >= 1029 so all mapped ports remain above 1023."
      ));

      const auto endpoints = discover_endpoints(web_port);
      auto network = doctor_network(checks, endpoints, bind_addr);
      const bool has_non_loopback = std::any_of(endpoints.begin(), endpoints.end(), [](const nlohmann::json &ep) {
        return ep.value("kind", std::string {}) != "loopback";
      });
      checks.push_back(make_doctor_check(
        "network.endpoints",
        "network",
        has_non_loopback ? "pass" : "warn",
        "Reachable network interfaces",
        std::format("{} endpoint(s) discovered.", endpoints.size()),
        has_non_loopback ? "" : "Connect to Wi-Fi, Ethernet, or Tailscale to stream from other devices."
      ));

      const bool wan_unencrypted = config::stream.wan_encryption_mode == config::ENCRYPTION_MODE_NEVER;
      checks.push_back(make_doctor_check(
        "network.encryption",
        "network",
        wan_unencrypted ? "warn" : "pass",
        "Stream encryption",
        std::format("lan_encryption_mode={}, wan_encryption_mode={}", config::stream.lan_encryption_mode, config::stream.wan_encryption_mode),
        wan_unencrypted ? "Set wan_encryption_mode to opportunistic or mandatory for safer remote streaming. Not needed if your remote connection already uses an encrypted tunnel (e.g., Tailscale, WireGuard, or VPN)." : ""
      ));

      const fs::path config_dir = !config::sunshine.config_file.empty() && fs::path(config::sunshine.config_file).has_parent_path() ?
                                    fs::path(config::sunshine.config_file).parent_path() :
                                    platf::appdata();
      std::error_code ec;
      const auto space = fs::space(config_dir, ec);
      const bool dir_writable = !config_dir.empty() && ::access(config_dir.c_str(), W_OK) == 0;
      if (!dir_writable) {
        checks.push_back(make_doctor_check(
          "storage.config_dir",
          "storage",
          "fail",
          "Configuration directory storage",
          "Configuration directory is not writable.",
          "Check filesystem ownership and permissions on the Mizar config directory."
        ));
      } else if (!ec) {
        constexpr std::uint64_t kMiB = 1024ULL * 1024ULL;
        const std::uint64_t free_mb = space.available / kMiB;
        const std::string st = free_mb < 256 ? "fail" : (free_mb < 1024 ? "warn" : "pass");
        checks.push_back(make_doctor_check(
          "storage.config_dir",
          "storage",
          st,
          "Configuration directory storage",
          std::format("{} MiB free and writable.", free_mb),
          st == "pass" ? "" : "Free up disk space to avoid config or log write failures."
        ));
      } else {
        checks.push_back(make_doctor_check(
          "storage.config_dir",
          "storage",
          "pass",
          "Configuration directory storage",
          "Configuration directory is writable.",
          ""
        ));
      }

      const auto log_tail = read_log_lines_tail(config::sunshine.log_file, 200);
      int fatal_count = 0;
      for (const auto &line : log_tail) {
        if (line.find("Fatal:") != std::string::npos) {
          ++fatal_count;
        }
      }
      checks.push_back(make_doctor_check(
        "storage.log_file",
        "storage",
        fatal_count > 0 ? "warn" : "pass",
        "Runtime log health",
        config::sunshine.log_file.empty() ?
          "File logging is disabled." :
          std::format("{} recent line(s) checked, {} fatal entry/entries.", log_tail.size(), fatal_count),
        fatal_count > 0 ? "Inspect recent errors in the Logs view." : ""
      ));

      const bool apps_ok = is_regular_readable_file(config::stream.file_apps);
      checks.push_back(make_doctor_check(
        "host.config_files",
        "host",
        apps_ok ? "pass" : "warn",
        "Application catalog",
        apps_ok ? "apps.json is present and readable." : "apps.json could not be read.",
        apps_ok ? "" : "Open Apps or restart Mizar to initialize apps.json."
      ));

      const auto paired = nvhttp::get_all_clients();
      const std::size_t paired_count = paired.is_array() ? paired.size() : 0;
      checks.push_back(make_doctor_check(
        "host.runtime",
        "host",
        "pass",
        "Host runtime summary",
        std::format(
          "Mizar {}, uptime {}s, {} paired device(s), {} active session(s).",
          PROJECT_VERSION,
          uptime_seconds(),
          paired_count,
          stream::total_active_session_count()
        ),
        ""
      ));

      const bool ok = std::none_of(checks.begin(), checks.end(), [](const nlohmann::json &item) {
        return item.value("status", std::string {}) == "fail";
      });
      return nlohmann::json {
        {"ok", ok},
        {"generatedAt", iso_utc_now()},
        {"checks", std::move(checks)},
        {"network", std::move(network)},
      };
    }
  }  // namespace

  void getAuthStatus(resp_https_t response, req_https_t request) {
    if (!check_origin_web_ui_allowed(response, request)) {
      return;
    }

    print_req(request);

    std::string address;
    try {
      address = net::addr_to_normalized_string(request->remote_endpoint().address());
    } catch (...) {
    }
    const auto auth = inspect_request_auth(request, address);
    const bool authenticated = (auth.result == auth_check_result_e::ok);
    const auto remote = remote_access(auth.credentials_configured);

    nlohmann::json out {
      {"authenticated", authenticated},
      {"authMethod", authenticated ? to_string(auth.method) : "none"sv},
      {"sessionScope", authenticated ? to_string(auth.scope) : "none"sv},
      {"canAdmin", authenticated && auth.scope == session_scope_e::admin},
      {"canStream", authenticated},
      {"credentialsConfigured", auth.credentials_configured},
      {"remoteAccessAllowed", remote.allowed},
      {"networkListening", remote.listening},
      {"remoteAccessEnabled", remote.enabled},
      {"isLoopback", auth.is_loopback},
    };
    if (authenticated && auth.scope == session_scope_e::admin && auth.credentials_configured) {
      out["adminUsername"] = http::get_user_creds().username;
    }
    auto headers = make_json_security_headers();
    if (authenticated && auth.method == auth_method_e::cookie) {
      if (const auto token = extract_cookie(request, SESSION_COOKIE_NAME)) {
        headers.emplace("Set-Cookie", make_session_set_cookie(*token));
      }
    }
    response->write(SimpleWeb::StatusCode::success_ok, out.dump(), headers);
  }

  void getStatus(resp_https_t response, req_https_t request) {
    if (!authenticate(response, request)) {
      return;
    }

    print_req(request);

    const std::uint16_t web_port = net::map_port(PORT_HTTPS);
    const std::uint16_t https_port = net::map_port(nvhttp::PORT_HTTPS);
    const std::uint16_t rtsp_port = net::map_port(rtsp_stream::RTSP_SETUP_PORT);
    const auto user_creds = http::get_user_creds();
    const bool credentials_configured = !user_creds.username.empty();
    const auto remote = remote_access(credentials_configured);
    auto active_sessions = build_active_sessions_json();
    const auto running_app = proc::proc.running();
    const auto paired_clients = nvhttp::get_all_clients();
    const std::size_t paired_count = paired_clients.is_array() ? paired_clients.size() : 0;
    const std::size_t app_count = proc::proc.get_apps().size();
    const std::string pending_pairing_name = nvhttp::suggested_pairing_name();

    nlohmann::json out {
      {"product", "Mizar"},
      {"version", PROJECT_VERSION},
      {"hostName", resolve_host_display_name()},
#ifdef SUNSHINE_PLATFORM
      {"platform", SUNSHINE_PLATFORM},
#else
      {"platform", "unknown"},
#endif
      {"webPort", static_cast<int>(web_port)},
      {"httpsPort", static_cast<int>(https_port)},
      {"rtspPort", static_cast<int>(rtsp_port)},
      {"state", active_sessions.empty() ? "idle" : "streaming"},
      {"credentialsConfigured", credentials_configured},
      {"adminUsername", credentials_configured ? user_creds.username : ""},
      {"remoteAccessAllowed", remote.allowed},
      {"networkListening", remote.listening},
      {"remoteAccessEnabled", remote.enabled},
      {"uptimeSeconds", uptime_seconds()},
      {"hostManaged", is_host_managed()},
      {"activeSessions", std::move(active_sessions)},
      {"pairedClientCount", paired_count},
      {"pairingPending", nvhttp::pairing_pending()},
      {"pendingPairingName", pending_pairing_name},
      {"appCount", app_count},
      {"runningAppId", running_app > 0 ? std::to_string(running_app) : ""},
      {"runningAppName", resolve_running_app_name(running_app)},
      {"endpoints", discover_endpoints(web_port)},
    };
#ifdef __APPLE__
    const auto metrics = platf::sample_host_metrics();
    auto &host = out["hostMetrics"];
    host["sampledAtMs"] = metrics.sampled_at_ms;
    if (metrics.cpu_busy || metrics.cpu_idle) {
      host["cpuBusy"] = metrics.cpu_busy;
      host["cpuIdle"] = metrics.cpu_idle;
    }
    if (metrics.memory_bytes && metrics.used_bytes) {
      host["usedBytes"] = metrics.used_bytes;
      host["memoryBytes"] = metrics.memory_bytes;
    }
    if (metrics.gpu_percent) {
      host["gpuPercent"] = *metrics.gpu_percent;
    }
    for (const auto &[index, traffic] : metrics.interfaces) {
      host["interfaces"][std::to_string(index)] = {
        {"sent", traffic.sent},
        {"received", traffic.received},
      };
    }
#endif
    response->write(SimpleWeb::StatusCode::success_ok, out.dump(), make_json_security_headers());
  }

  void sessionHistory(resp_https_t response, req_https_t request) {
    try {
      if (request->method == "GET") {
        if (!authenticate(response, request)) return;
        auto history = session_history::list();
        for (auto &row : history["entries"]) {
          if (row.at("transport") == "webrtc") {
            row["name"] = browser_display_name(row.at("deviceId").get_ref<const std::string &>(),
                                               row.at("name").get_ref<const std::string &>());
          }
        }
        return send_response(response, history);
      }
      const auto body = nlohmann::json::parse(request->content.string(), nullptr, false);
      if (!body.is_object() || !body.contains("enabled") || !body["enabled"].is_boolean() ||
          !body.contains("retentionDays") || !body["retentionDays"].is_number_unsigned() ||
          body["retentionDays"] < 1 || body["retentionDays"] > 90) {
        return bad_request(response, request, "Invalid history settings");
      }
      send_response(response, session_history::configure(body["enabled"].get<bool>(), body["retentionDays"].get<int>()));
    } catch (const std::exception &) {
      response->write(SimpleWeb::StatusCode::server_error_internal_server_error,
                      R"({"error":"Session history unavailable"})", make_json_security_headers());
    }
  }

  void reorderApps(resp_https_t response, req_https_t request) {
    try {
      const auto body = nlohmann::json::parse(request->content.string());
      std::lock_guard lock(apps_mutex);
      const auto file = file_handler::read_file(config::stream.file_apps.c_str());
      if (apps_changed(response, request, file)) return;
      auto tree = nlohmann::json::parse(file);
      auto &apps = tree.at("apps");
      const auto &order = body.at("order");
      if (request->header.find("If-Match") == request->header.end() || !order.is_array() ||
          !apps.is_array() || order.size() != apps.size()) {
        return bad_request(response, request, "Invalid application order");
      }
      std::vector<bool> seen(apps.size());
      nlohmann::json arranged = nlohmann::json::array();
      for (const auto &i : order) {
        if (!i.is_number_unsigned() || i >= apps.size() || seen[i.get<std::size_t>()]) {
          return bad_request(response, request, "Expected each application exactly once");
        }
        const auto index = i.get<std::size_t>();
        seen[index] = true;
        arranged.push_back(std::move(apps[index]));
      }
      apps = std::move(arranged);
      commit_apps(tree);
      response->write(SimpleWeb::StatusCode::success_ok, R"({"status":true})", make_json_security_headers());
    } catch (const std::exception &) {
      bad_request(response, request, "Unable to save application order");
    }
  }

  void launchApp(resp_https_t response, req_https_t request) {
    try {
      const auto body = nlohmann::json::parse(request->content.string());
      std::lock_guard lock(apps_mutex);
      const auto file = file_handler::read_file(config::stream.file_apps.c_str());
      if (apps_changed(response, request, file)) return;
      std::istringstream input(file);
      auto catalog = proc::parse_catalog(input);
      const auto index = body.at("index");
      if (request->header.find("If-Match") == request->header.end() || !index.is_number_unsigned() ||
          index >= catalog.apps.size() || !body.at("restart").is_boolean()) {
        return bad_request(response, request, "Invalid application selection");
      }
      const auto &entry = catalog.apps[index.get<std::size_t>()];
      if (entry.id != body.at("id").get<std::string>() || std::stoi(entry.id) <= 0) {
        return bad_request(response, request, "Application ID changed");
      }
      // A manually edited apps.json can differ from the engine's in-memory catalog.
      const int id = std::stoi(entry.id);
      proc::proc.replace_catalog(std::move(catalog));
      const int result = stream::test_launch_app(id, body.at("restart").get<bool>());
      if (result == 409) {
        return response->write(SimpleWeb::StatusCode::client_error_conflict, R"({"error":"busy"})", make_json_security_headers());
      }
      if (result) {
        return response->write(SimpleWeb::StatusCode::server_error_internal_server_error, R"({"error":"launch_failed"})", make_json_security_headers());
      }
      response->write(SimpleWeb::StatusCode::success_ok, R"({"status":true})", make_json_security_headers());
    } catch (const std::exception &) {
      bad_request(response, request, "Unable to launch application");
    }
  }

  void updateClient(resp_https_t response, req_https_t request) {
    const auto body = nlohmann::json::parse(request->content.string(), nullptr, false);
    if (!nvhttp::update_client(body)) {
      return bad_request(response, request, "Unable to update device profile");
    }
    response->write(SimpleWeb::StatusCode::success_ok, R"({"status":true})", make_json_security_headers());
  }

  void postDisconnectSession(resp_https_t response, req_https_t request) {
    const auto body = nlohmann::json::parse(request->content.string(), nullptr, false);
    if (!body.is_object() || !body.contains("id") || !body["id"].is_string()) {
      return bad_request(response, request, "Missing session id");
    }
    const auto &id = body["id"].get_ref<const std::string &>();
    if (id.size() != 36) {
      return bad_request(response, request, "Invalid session id");
    }
    if (!stream::session::disconnect(id)) {
      return not_found(response, request, "Session already ended");
    }
    response->write(SimpleWeb::StatusCode::success_ok, R"({"status":true})", make_json_security_headers());
  }

  void postDisconnectAllSessions(resp_https_t response, req_https_t request) {
    print_req(request);

    const int disconnected = terminate_all_host_sessions();
    nlohmann::json out {
      {"status", true},
      {"disconnected", disconnected},
      {"activeSessions", stream::total_active_session_count()},
    };
    response->write(SimpleWeb::StatusCode::success_ok, out.dump(), make_json_security_headers());
  }

  void getDoctor(resp_https_t response, req_https_t request) {
    if (!authenticate(response, request)) {
      return;
    }

    print_req(request);
    response->write(SimpleWeb::StatusCode::success_ok, build_doctor_report().dump(), make_json_security_headers());
  }

  void getDiagnostics(resp_https_t response, req_https_t request) {
    if (!authenticate(response, request)) {
      return;
    }

    print_req(request);

    const std::uint16_t web_port = net::map_port(PORT_HTTPS);
    const std::uint16_t https_port = net::map_port(nvhttp::PORT_HTTPS);
    const std::uint16_t rtsp_port = net::map_port(rtsp_stream::RTSP_SETUP_PORT);
    const auto paired_clients = nvhttp::get_all_clients();
    const std::size_t paired_count = paired_clients.is_array() ? paired_clients.size() : 0;

    nlohmann::json log_lines = nlohmann::json::array();
    const auto raw_lines = read_log_lines_tail(config::sunshine.log_file, kDiagnosticsLogTail);
    for (const auto &line : raw_lines) {
      log_lines.push_back(redact_diagnostic_text(line));
    }

    nlohmann::json out {
      {"product", "Mizar"},
      {"version", PROJECT_VERSION},
#ifdef SUNSHINE_PLATFORM
      {"platform", SUNSHINE_PLATFORM},
#else
      {"platform", "unknown"},
#endif
      {"generatedAt", iso_utc_now()},
      {"hostName", redact_diagnostic_text(resolve_host_display_name())},
      {"hostManaged", is_host_managed()},
      {"uptimeSeconds", uptime_seconds()},
      {"ports", {
        {"webPort", static_cast<int>(web_port)},
        {"httpsPort", static_cast<int>(https_port)},
        {"rtspPort", static_cast<int>(rtsp_port)},
      }},
      {"counts", {
        {"activeSessions", stream::total_active_session_count()},
        {"pairedClients", paired_count},
        {"apps", proc::proc.get_apps().size()},
      }},
      {"endpoints", discover_endpoints(web_port)},
      {"config", redact_config_for_diagnostics()},
      {"doctor", build_doctor_report()},
      {"logs", {
        {"logPath", redact_home_path(config::sunshine.log_file)},
        {"lines", std::move(log_lines)},
      }},
    };
    response->write(SimpleWeb::StatusCode::success_ok, out.dump(), make_json_security_headers());
  }

  void postShutdown(resp_https_t response, req_https_t request) {
    print_req(request);

    nlohmann::json out {
      {"status", true},
    };
    response->write(SimpleWeb::StatusCode::success_ok, out.dump(), make_json_security_headers());

    auto shutdown_event = mail::man ? mail::man->event<bool>(mail::shutdown) : nullptr;
    if (shutdown_event) {
      std::thread([shutdown_event]() {
        std::this_thread::sleep_for(150ms);
        shutdown_event->raise(true);
      }).detach();
    }
  }

  /**
   * @brief Get the logs from the log file (plain text by default; supports ?tail=N and ?format=json).
   * @param response The HTTP response object.
   * @param request The HTTP request object.
   *
   * @api_examples{/api/logs| GET| null}
   */
  void getLogs(resp_https_t response, req_https_t request) {
    if (!authenticate(response, request)) {
      return;
    }

    print_req(request);

    const auto query = request->parse_query_string();
    const auto format_it = query.find("format");
    const bool wants_json = (format_it != query.end() && boost::iequals(format_it->second, "json"));
    const bool has_tail = (query.find("tail") != query.end());

    if (wants_json) {
      const std::size_t tail = parse_tail_param(query, kDefaultJsonLogTail);
      auto lines = read_log_lines_tail(config::sunshine.log_file, tail);
      for (auto &line : lines) line = redact_diagnostic_text(line);
      nlohmann::json out {
        {"redacted", true},
        {"lines", std::move(lines)},
        {"logPath", config::sunshine.log_file},
      };
      response->write(SimpleWeb::StatusCode::success_ok, out.dump(), make_json_security_headers());
      return;
    }

    std::string content;
    if (has_tail) {
      const std::size_t tail = parse_tail_param(query, kDefaultJsonLogTail);
      const auto lines = read_log_lines_tail(config::sunshine.log_file, tail);
      for (std::size_t i = 0; i < lines.size(); ++i) {
        if (i > 0) {
          content.push_back('\n');
        }
        content.append(lines[i]);
      }
    } else {
      content = file_handler::read_file(config::sunshine.log_file.c_str());
    }

    SimpleWeb::CaseInsensitiveMultimap headers;
    headers.emplace("Content-Type", "text/plain; charset=utf-8");
    headers.emplace("Cache-Control", "no-store");
    headers.emplace("X-Frame-Options", "DENY");
    headers.emplace("Content-Security-Policy", "frame-ancestors 'none';");
    response->write(SimpleWeb::StatusCode::success_ok, content, headers);
  }

  /**
   * @brief Update existing credentials.
   * @param response The HTTP response object.
   * @param request The HTTP request object.
   * The body for the post request should be JSON serialized in the following format:
   * @code{.json}
   * {
   *   "currentUsername": "Current Username",
   *   "currentPassword": "Current Password",
   *   "newUsername": "New Username",
   *   "newPassword": "New Password",
   *   "confirmNewPassword": "Confirm New Password"
   * }
   * @endcode
   *
   * @api_examples{/api/password| POST| {"currentUsername":"admin","currentPassword":"admin","newUsername":"admin","newPassword":"admin","confirmNewPassword":"admin"}}
   */
  void savePassword(resp_https_t response, req_https_t request) {
    std::string address;
    try {
      address = net::addr_to_normalized_string(request->remote_endpoint().address());
    } catch (...) {
    }
    const auto auth = inspect_request_auth(request, address);
    const bool initial_setup = !auth.credentials_configured;
    const bool via_local_token = (auth.result == auth_check_result_e::ok && auth.method == auth_method_e::local_token);
    if (initial_setup) {
      if (!via_local_token) {
        send_unauthorized(response, request, false);
        return;
      }
    } else if (auth.result != auth_check_result_e::ok && !authenticate(response, request)) {
      return;
    }
    if (!check_content_type(response, request, "application/json")) {
      return;
    }

    print_req(request);

    std::vector<std::string> errors = {};
    std::stringstream ss;
    ss << request->content.rdbuf();
    try {
      // TODO: Input Validation
      nlohmann::json output_tree;
      nlohmann::json input_tree = nlohmann::json::parse(ss);
      if (!input_tree.is_object()) {
        bad_request(response, request, "Invalid password payload");
        return;
      }
      std::string username = input_tree.value("currentUsername", "");
      std::string newUsername = input_tree.value("newUsername", "");
      std::string password = input_tree.value("currentPassword", "");
      std::string newPassword = input_tree.value("newPassword", "");
      std::string confirmPassword = input_tree.value("confirmNewPassword", "");
      if (newUsername.empty()) {
        newUsername = username;
      }
      std::lock_guard<std::mutex> pw_lock(http::user_creds_mutation_mutex());
      const auto creds = http::get_user_creds();
      const bool effective_initial_setup = creds.username.empty();
      if (effective_initial_setup && !via_local_token) {
        send_unauthorized(response, request, false);
        return;
      }
      if (initial_setup && !effective_initial_setup) {
        errors.emplace_back("Credentials are already configured");
      } else if (newUsername.empty() || newUsername.find_first_not_of(" \t\r\n") == std::string::npos) {
        errors.emplace_back("Invalid Username");
      } else {
        auto hash = util::hex(crypto::hash(password + creds.salt)).to_string();
        if (effective_initial_setup || (boost::iequals(username, creds.username) && constant_time_equals(hash, creds.password))) {
          if (newPassword.empty() || newPassword != confirmPassword) {
            errors.emplace_back("Password Mismatch");
          } else {
            if (http::save_user_creds(config::sunshine.credentials_file, newUsername, newPassword) != 0 ||
                http::reload_user_creds(config::sunshine.credentials_file) != 0) {
              errors.emplace_back("Failed to save credentials");
            } else {
              web_session_store().clear_all();
              output_tree["status"] = true;
            }
          }
        } else {
          errors.emplace_back("Invalid Current Credentials");
        }
      }

      if (!errors.empty()) {
        // join the errors array
        std::string error = std::accumulate(errors.begin(), errors.end(), std::string(), [](const std::string &a, const std::string &b) {
          return a.empty() ? b : a + ", " + b;
        });
        bad_request(response, request, error);
        return;
      }

      SimpleWeb::CaseInsensitiveMultimap headers;
      headers.emplace("Content-Type", "application/json");
      headers.emplace("Cache-Control", "no-store");
      headers.emplace("X-Frame-Options", "DENY");
      headers.emplace("Content-Security-Policy", "frame-ancestors 'none';");
      if (!via_local_token) {
        headers.emplace("Set-Cookie", make_clear_session_set_cookie());
      }
      response->write(output_tree.dump(), headers);
    } catch (std::exception &e) {
      BOOST_LOG(warning) << "SavePassword: "sv << e.what();
      bad_request(response, request, e.what());
    }
  }

  /**
   * @brief Send a pin code to the host. The pin is generated from the Moonlight client during the pairing process.
   * @param response The HTTP response object.
   * @param request The HTTP request object.
   * The body for the post request should be JSON serialized in the following format:
   * @code{.json}
   * {
   *   "pin": "<pin>",
   *   "name": "Friendly Client Name"
   * }
   * @endcode
   *
   * @api_examples{/api/pin| POST| {"pin":"1234","name":"My PC"}}
   */
  void savePin(resp_https_t response, req_https_t request) {
    print_req(request);

    std::stringstream ss;
    ss << request->content.rdbuf();
    try {
      nlohmann::json output_tree;
      nlohmann::json input_tree = nlohmann::json::parse(ss);
      const std::string name = input_tree.value("name", "");
      const std::string pin = input_tree.value("pin", "");

      int _pin = 0;
      _pin = std::stoi(pin);
      if (_pin < 0 || _pin > 9999) {
        bad_request(response, request, "PIN must be between 0000 and 9999");
        return;
      }

      output_tree["status"] = nvhttp::pin(pin, name);
      send_response(response, output_tree);
    } catch (std::exception &e) {
      BOOST_LOG(warning) << "SavePin: "sv << e.what();
      bad_request(response, request, e.what());
    }
  }

  /**
   * @brief Reset the display device persistence.
   * @param response The HTTP response object.
   * @param request The HTTP request object.
   *
   * @api_examples{/api/reset-display-device-persistence| POST| null}
   */
  void resetDisplayDevicePersistence(resp_https_t response, req_https_t request) {
    print_req(request);

    nlohmann::json output_tree;
    output_tree["status"] = display_device::reset_persistence();
    send_response(response, output_tree);
  }

  /**
   * @brief Restart Sunshine.
   * @param response The HTTP response object.
   * @param request The HTTP request object.
   *
   * @api_examples{/api/restart| POST| null}
   */
  void restart(resp_https_t response, req_https_t request) {
    print_req(request);

    nlohmann::json out {
      {"status", true},
      {"restarting", true},
    };
    response->write(SimpleWeb::StatusCode::success_ok, out.dump(), make_json_security_headers());

    static std::atomic<bool> restart_scheduled {false};
    if (restart_scheduled.exchange(true, std::memory_order_acq_rel)) {
      return;
    }

    std::thread([]() {
      std::this_thread::sleep_for(150ms);
      platf::restart();
    }).detach();
  }

  SimpleWeb::StatusCode status_code_from_int(int code) {
    switch (code) {
      case 200:
        return SimpleWeb::StatusCode::success_ok;
      case 400:
        return SimpleWeb::StatusCode::client_error_bad_request;
      case 401:
        return SimpleWeb::StatusCode::client_error_unauthorized;
      case 403:
        return SimpleWeb::StatusCode::client_error_forbidden;
      case 404:
        return SimpleWeb::StatusCode::client_error_not_found;
      case 409:
        return SimpleWeb::StatusCode::client_error_conflict;
      case 413:
        return SimpleWeb::StatusCode::client_error_payload_too_large;
      case 429:
        return SimpleWeb::StatusCode::client_error_too_many_requests;
      case 507:
        return SimpleWeb::StatusCode::server_error_insufficient_storage;
      default:
        return SimpleWeb::StatusCode::server_error_internal_server_error;
    }
  }

  std::vector<std::filesystem::path> host_web_files_blocked_paths() {
    std::vector<std::filesystem::path> blocked {
      web_files::path_from_utf8(config::sunshine.credentials_file),
      session_store_path(),
      local_auth_token::token_path(),
      web_files::path_from_utf8(local_auth_token::current_path()),
      web_files::path_from_utf8(config::sunshine.config_file),
      web_files::path_from_utf8(config::nvhttp.file_state),
      web_files::path_from_utf8(config::nvhttp.pkey),
      web_files::path_from_utf8(config::nvhttp.cert),
      web_files::path_from_utf8(config::nvhttp.web_pkey),
      web_files::path_from_utf8(config::nvhttp.web_cert),
    };
    return blocked;
  }

  bool require_file_transfer_enabled(resp_https_t &response) {
    if (config::sunshine.web_file_transfer) {
      return true;
    }
    nlohmann::json err {
      {"status", false},
      {"error", "file_transfer_disabled"},
    };
    response->write(SimpleWeb::StatusCode::client_error_forbidden, err.dump(), make_json_security_headers());
    return false;
  }

  std::mutex g_web_files_init_mutex;
  std::atomic<int> g_web_files_init_mode {-1};  // -1 = uninitialized, 0 = Downloads-only, 1 = allow_home

  web_files::transfer_service_t &web_files_service() {
    auto &svc = web_files::default_service();
    const bool allow_home = config::sunshine.web_files_allow_home;
    const int desired_mode = allow_home ? 1 : 0;
    const auto desired_root = web_files::default_root_dir(allow_home);
    // Lazily initialize on first /api/files/* access (avoiding macOS ~/Downloads TCC prompts during startup),
    // and dynamically re-apply root + default dir whenever web_files_allow_home is toggled at runtime.
    if (g_web_files_init_mode.load(std::memory_order_acquire) != desired_mode ||
        svc.root_dir() != desired_root ||
        !svc.has_extra_blocked_paths_provider()) {
      std::lock_guard<std::mutex> lock(g_web_files_init_mutex);
      const int prev_mode = g_web_files_init_mode.load(std::memory_order_relaxed);
      if (prev_mode != desired_mode || svc.root_dir() != desired_root || !svc.has_extra_blocked_paths_provider()) {
        if (svc.root_dir() != desired_root) {
          svc.set_root_dir(
            desired_root,
            allow_home ? std::string(web_files::DEFAULT_SUBDIR) : std::string {}
          );
        }
        if (!svc.has_extra_blocked_paths_provider()) {
          svc.set_extra_blocked_paths_provider(host_web_files_blocked_paths);
        }
        if (!config::stream.web_file_transfer_dir.empty()) {
          const auto init_dir_res = svc.set_default_dir(config::stream.web_file_transfer_dir);
          if (init_dir_res.http_status != 200) {
            BOOST_LOG(warning) << "FileTransfer: ignoring invalid web_file_transfer_dir ["sv
                               << config::stream.web_file_transfer_dir << "]: "sv
                               << init_dir_res.body.value("error", "unknown error");
          }
        }
        if (prev_mode < 0) {
          const auto orphans_removed = svc.cleanup_orphaned_part_files();
          if (orphans_removed > 0) {
            BOOST_LOG(info) << "FileTransfer: cleaned up "sv << orphans_removed << " orphaned .part staging file(s)"sv;
          }
        }
        g_web_files_init_mode.store(desired_mode, std::memory_order_release);
      }
    }
    return svc;
  }

  void send_file_transfer_result(resp_https_t response, const web_files::api_result_t &result) {
    response->write(
      status_code_from_int(result.http_status),
      result.body.dump(-1, ' ', false, nlohmann::json::error_handler_t::replace),
      make_json_security_headers()
    );
  }

  void setFileTransferConfig(resp_https_t response, req_https_t request) {
    try {
      std::lock_guard<std::mutex> lock(config::config_file_mutex());
      std::unique_lock policy_lock(file_policy_mutex);
      if (!require_file_transfer_enabled(response)) {
        return;
      }
      std::stringstream ss;
      ss << request->content.rdbuf();
      const auto input = nlohmann::json::parse(ss);
      if (!input.is_object()) {
        bad_request(response, request, "Request body must be a JSON object");
        return;
      }
      const std::string requested_dir = input.value("defaultDir", "");
      if (has_config_value_injection(requested_dir)) {
        bad_request(response, request, "Invalid characters in directory path");
        return;
      }

      auto &svc = web_files_service();
      const auto res = svc.prepare_default_dir(requested_dir);
      if (res.http_status == 200) {
        const std::string config_val = res.body.value("configValue", std::string {});
        if (has_config_value_injection(config_val)) {
          bad_request(response, request, "Invalid characters in resolved directory path");
          return;
        }

        auto vars = config::parse_config(file_handler::read_file(config::sunshine.config_file.c_str()));
        if (config_val.empty()) {
          vars.erase("web_file_transfer_dir");
        } else {
          vars["web_file_transfer_dir"] = config_val;
        }
        write_config_vars_atomic(config::sunshine.config_file, vars);
        svc.restore_configured_default_dir(config_val);
        config::stream.web_file_transfer_dir = config_val;
      }
      send_file_transfer_result(response, res);
    } catch (const std::system_error &e) {
      BOOST_LOG(error) << "Saving configuration failed: "sv << e.what();
      response->write(SimpleWeb::StatusCode::server_error_internal_server_error, R"({"error":"Failed to write configuration"})", make_json_security_headers());
    } catch (const std::exception &e) {
      bad_request(response, request, e.what());
    }
  }

  void listFiles(resp_https_t response, req_https_t request) {
    std::shared_lock policy_lock(file_policy_mutex);
    if (!require_file_transfer_enabled(response)) {
      return;
    }
    try {
      const auto query = request->parse_query_string();
      std::string raw_path;
      if (auto it = query.find("path"); it != query.end()) {
        raw_path = it->second;
      }
      bool include_hidden = false;
      if (auto it = query.find("hidden"); it != query.end()) {
        include_hidden = (it->second == "1" || it->second == "true");
      }
      send_file_transfer_result(response, web_files_service().list_directory(raw_path, include_hidden));
    } catch (const std::exception &e) {
      bad_request(response, request, e.what());
    }
  }

  void downloadFile(resp_https_t response, req_https_t request) {
    std::shared_lock policy_lock(file_policy_mutex);
    if (!require_file_transfer_enabled(response)) {
      return;
    }
    const auto query = request->parse_query_string();
    std::string raw_path;
    if (auto it = query.find("path"); it != query.end()) {
      raw_path = it->second;
    }

    auto info = web_files_service().prepare_download(raw_path);
    if (!info.ok) {
      send_file_transfer_result(
        response,
        web_files::api_result_t {
          info.http_status,
          nlohmann::json {
            {"status", false},
            {"error", info.error},
          },
        }
      );
      return;
    }

    struct stream_state_t {
#ifndef _WIN32
      std::shared_ptr<int> fd;
#else
      std::ifstream ifs;
#endif
      std::vector<char> buffer;
      std::uint64_t remaining = 0;
    };

    auto state = std::make_shared<stream_state_t>();
#ifndef _WIN32
    const int raw_fd = info.release_native_handle();
    if (raw_fd < 0) {
      send_file_transfer_result(
        response,
        web_files::api_result_t {
          500,
          nlohmann::json {
            {"status", false},
            {"error", "Failed to open file for reading"},
          },
        }
      );
      return;
    }
    state->fd = std::shared_ptr<int>(new int(raw_fd), [](int *fd_ptr) {
      if (fd_ptr) {
        if (*fd_ptr >= 0) {
          ::close(*fd_ptr);
        }
        delete fd_ptr;
      }
    });
#else
    state->ifs.open(info.full_path, std::ios::binary);
    if (!state->ifs.is_open()) {
      send_file_transfer_result(
        response,
        web_files::api_result_t {
          500,
          nlohmann::json {
            {"status", false},
            {"error", "Failed to open file for reading"},
          },
        }
      );
      return;
    }
#endif
    state->buffer.resize(web_files::DOWNLOAD_CHUNK_SIZE);
    state->remaining = info.size;

    *response << "HTTP/1.1 200 OK\r\n"
              << "Content-Type: application/octet-stream\r\n"
              << "Content-Length: " << info.size << "\r\n"
              << "Content-Disposition: " << web_files::content_disposition_attachment(info.filename) << "\r\n"
              << "X-Content-Type-Options: nosniff\r\n"
              << "Cache-Control: no-store\r\n"
              << "X-Frame-Options: DENY\r\n"
              << "Content-Security-Policy: frame-ancestors 'none';\r\n"
              << "\r\n";

    struct chunk_sender_t: std::enable_shared_from_this<chunk_sender_t> {
      // Asynchronous sends outlive the request's shared policy lock.
      const std::uint64_t policy_generation = file_policy_generation.load();
      std::weak_ptr<typename SimpleWeb::ServerBase<SimpleWeb::HTTPS>::Response> weak_response;
      std::shared_ptr<stream_state_t> state;

      void on_sent(const SimpleWeb::error_code &ec) {
        auto resp = weak_response.lock();
        if (!resp) {
          return;
        }
        if (ec || policy_generation != file_policy_generation.load()) {
          resp->close_connection_after_response = true;
          return;
        }
        if (state->remaining == 0) {
          return;
        }

        resp->reset_timeout();

        const auto to_read = static_cast<std::size_t>(
          std::min<std::uint64_t>(state->remaining, state->buffer.size())
        );
        std::streamsize bytes_read = 0;
#ifndef _WIN32
        ssize_t n = -1;
        do {
          n = ::read(*state->fd, state->buffer.data(), to_read);
        } while (n < 0 && errno == EINTR);
        bytes_read = (n > 0) ? static_cast<std::streamsize>(n) : 0;
#else
        state->ifs.read(state->buffer.data(), static_cast<std::streamsize>(to_read));
        bytes_read = state->ifs.gcount();
#endif
        if (bytes_read <= 0) {
          resp->close_connection_after_response = true;
          return;
        }
        state->remaining -= static_cast<std::uint64_t>(bytes_read);
        resp->write(state->buffer.data(), bytes_read);
        auto self = shared_from_this();
        resp->send([self](const SimpleWeb::error_code &next_ec) {
          self->on_sent(next_ec);
        });
      }
    };

    auto sender = std::make_shared<chunk_sender_t>();
    sender->weak_response = response;
    sender->state = std::move(state);
    response->send([sender](const SimpleWeb::error_code &ec) {
      sender->on_sent(ec);
    });
  }

  void initFileUpload(resp_https_t response, req_https_t request) {
    std::shared_lock policy_lock(file_policy_mutex);
    if (!require_file_transfer_enabled(response)) {
      return;
    }
    try {
      std::stringstream ss;
      ss << request->content.rdbuf();
      const auto input = nlohmann::json::parse(ss);

      const std::string dir = input.value("dir", "");
      const std::string filename = input.value("filename", "");
      if (!input.contains("size") || !input["size"].is_number_unsigned()) {
        bad_request(response, request, "Valid unsigned size is required");
        return;
      }
      const auto size = input["size"].get<std::uint64_t>();
      send_file_transfer_result(response, web_files_service().init_upload(dir, filename, size));
    } catch (const std::exception &e) {
      bad_request(response, request, e.what());
    }
  }

  void uploadFileChunk(resp_https_t response, req_https_t request) {
    std::shared_lock policy_lock(file_policy_mutex);
    if (!require_file_transfer_enabled(response)) {
      return;
    }
    const auto query = request->parse_query_string();
    auto id_it = query.find("uploadId");
    auto offset_it = query.find("offset");
    if (id_it == query.end() || offset_it == query.end()) {
      bad_request(response, request, "uploadId and offset query parameters are required");
      return;
    }

    const std::string &offset_str = offset_it->second;
    if (offset_str.empty() || !std::all_of(offset_str.begin(), offset_str.end(), [](unsigned char c) {
          return std::isdigit(c) != 0;
        })) {
      bad_request(response, request, "Invalid offset");
      return;
    }

    std::uint64_t offset = 0;
    try {
      std::size_t pos = 0;
      offset = std::stoull(offset_str, &pos);
      if (pos != offset_str.size()) {
        bad_request(response, request, "Invalid offset");
        return;
      }
    } catch (const std::exception &) {
      bad_request(response, request, "Invalid offset");
      return;
    }

    const auto content_size = request->content.size();
    if (content_size > web_files::MAX_CHUNK_SIZE) {
      send_file_transfer_result(
        response,
        web_files::api_result_t {
          413,
          nlohmann::json {
            {"status", false},
            {"error", "Chunk exceeds maximum allowed size"},
          },
        }
      );
      return;
    }

    std::string chunk;
    chunk.resize(content_size);
    if (content_size > 0) {
      request->content.read(chunk.data(), static_cast<std::streamsize>(content_size));
      const auto actually_read = static_cast<std::size_t>(request->content.gcount());
      chunk.resize(actually_read);
    }

    send_file_transfer_result(
      response,
      web_files_service().write_chunk(id_it->second, offset, chunk.data(), chunk.size())
    );
  }

  void finishFileUpload(resp_https_t response, req_https_t request) {
    std::shared_lock policy_lock(file_policy_mutex);
    if (!require_file_transfer_enabled(response)) {
      return;
    }
    try {
      std::stringstream ss;
      ss << request->content.rdbuf();
      const auto input = nlohmann::json::parse(ss);
      const std::string upload_id = input.value("uploadId", "");
      send_file_transfer_result(response, web_files_service().finish_upload(upload_id));
    } catch (const std::exception &e) {
      bad_request(response, request, e.what());
    }
  }

  void abortFileUpload(resp_https_t response, req_https_t request) {
    std::shared_lock policy_lock(file_policy_mutex);
    if (!require_file_transfer_enabled(response)) {
      return;
    }
    try {
      std::stringstream ss;
      ss << request->content.rdbuf();
      const auto input = nlohmann::json::parse(ss);
      const std::string upload_id = input.value("uploadId", "");
      send_file_transfer_result(response, web_files_service().abort_upload(upload_id));
    } catch (const std::exception &e) {
      bad_request(response, request, e.what());
    }
  }

  void register_routes(SimpleWeb::Server<SimpleWeb::HTTPS> &server) {
    server.default_resource["DELETE"] = [](resp_https_t response, req_https_t request) {
      bad_request(response, request);
    };
    server.default_resource["PATCH"] = [](resp_https_t response, req_https_t request) {
      bad_request(response, request);
    };
    server.default_resource["POST"] = [](resp_https_t response, req_https_t request) {
      bad_request(response, request);
    };
    server.default_resource["PUT"] = [](resp_https_t response, req_https_t request) {
      bad_request(response, request);
    };
    server.default_resource["GET"] = [](resp_https_t response, req_https_t request) {
      not_found(response, request);
    };
    server.resource["^/$"]["GET"] = getIndexPage;
    server.resource["^/overview/?$"]["GET"] = getIndexPage;
    server.resource["^/devices/?$"]["GET"] = getIndexPage;
    server.resource["^/apps/?$"]["GET"] = getAppsPage;
    server.resource["^/settings/?$"]["GET"] = getIndexPage;
    server.resource["^/settings/network/?$"]["GET"] = getIndexPage;
    server.resource["^/diagnostics/?$"]["GET"] = getIndexPage;
    server.resource["^/logs/?$"]["GET"] = getIndexPage;
    server.resource["^/setup/?$"]["GET"] = getIndexPage;
    server.resource["^/play$"]["GET"] = getPlayPage;
    server.resource["^/play/$"]["GET"] = redirectPlayTrailingSlash;
    server.resource["^/manifest\\.webmanifest$"]["GET"] = getManifest;
    server.resource["^/pin/?$"]["GET"] = getPinPage;
    server.resource["^/clients/?$"]["GET"] = getClientsPage;
    server.resource["^/config/?$"]["GET"] = getConfigPage;
    server.resource["^/featured/?$"]["GET"] = getFeaturedPage;
    server.resource["^/password/?$"]["GET"] = getPasswordPage;
    server.resource["^/login/?$"]["GET"] = getLoginPage;
    server.resource["^/welcome/?$"]["GET"] = getWelcomePage;
    server.resource["^/troubleshooting/?$"]["GET"] = getTroubleshootingPage;
    constexpr std::size_t kLoginBodyCap = 4 * 1024;
    constexpr std::size_t kSmallJsonCap = 64 * 1024;
    constexpr std::size_t kLargeJsonCap = 1024 * 1024;
    constexpr std::size_t kCoverUploadCap = 16 * 1024 * 1024;

    const route_policy_t kLoginPostPolicy {route_auth_e::origin_only, true, "application/json"sv, kLoginBodyCap};
    const route_policy_t kLogoutPostPolicy {route_auth_e::origin_only, true, {}, kLoginBodyCap};
    const route_policy_t kPasswordPostPolicy {route_auth_e::session_api, true, "application/json"sv, kSmallJsonCap};
    const route_policy_t kSmallJsonMutate {route_auth_e::session_api, true, "application/json"sv, kSmallJsonCap};
    const route_policy_t kLargeJsonMutate {route_auth_e::session_api, true, "application/json"sv, kLargeJsonCap};
    const route_policy_t kCoverMutate {route_auth_e::session_api, true, "application/json"sv, kCoverUploadCap};
    const route_policy_t kEmptyBodyMutate {route_auth_e::session_api, true, {}, kSmallJsonCap};
    const route_policy_t kPlaySmallJsonMutate {route_auth_e::play_api, true, "application/json"sv, kSmallJsonCap};
    const route_policy_t kPlayLargeJsonMutate {route_auth_e::play_api, true, "application/json"sv, kLargeJsonCap};
    const route_policy_t kPlayEmptyBodyMutate {route_auth_e::play_api, true, {}, kSmallJsonCap};
    const route_policy_t kPlaySameOriginGet {route_auth_e::play_api, true, {}, 0};
    const route_policy_t kPlayBinaryChunkMutate {route_auth_e::play_api, true, "application/octet-stream"sv, web_files::MAX_CHUNK_SIZE};
    const route_policy_t kPlayClipboardBlobMutate {route_auth_e::play_api, true, {}, 0};

    server.resource["^/api/auth/status$"]["GET"] = getAuthStatus;
    server.resource["^/api/auth/rename-browser$"]["POST"] = with_route_guard(kSmallJsonMutate, postRenameBrowser);
    server.resource["^/api/auth/revoke-others$"]["POST"] = with_route_guard(kSmallJsonMutate, postRevokeOtherSessions);
    server.resource["^/api/auth/revoke-session$"]["POST"] = with_route_guard(kSmallJsonMutate, postRevokeSession);
    server.resource["^/api/auth/revoke-sessions$"]["POST"] = with_route_guard(kEmptyBodyMutate, postRevokeAllSessions);
    server.resource["^/api/status$"]["GET"] = getStatus;
    server.resource["^/api/doctor$"]["GET"] = getDoctor;
    server.resource["^/api/diagnostics$"]["GET"] = getDiagnostics;
    server.resource["^/api/sessions/disconnect$"]["POST"] = with_route_guard(kSmallJsonMutate, postDisconnectSession);
    server.resource["^/api/sessions/disconnect-all$"]["POST"] = with_route_guard(kEmptyBodyMutate, postDisconnectAllSessions);
    server.resource["^/api/shutdown$"]["POST"] = with_route_guard(kEmptyBodyMutate, postShutdown);
    server.resource["^/api/login$"]["POST"] = with_route_guard(kLoginPostPolicy, postLogin);
    server.resource["^/api/logout$"]["POST"] = with_route_guard(kLogoutPostPolicy, postLogout);
    server.resource["^/api/pin$"]["POST"] = with_route_guard(kSmallJsonMutate, savePin);
    server.resource["^/api/apps$"]["GET"] = getApps;
    server.resource["^/api/logs$"]["GET"] = getLogs;
    server.resource["^/api/history$"]["GET"] = sessionHistory;
    server.resource["^/api/history$"]["POST"] = with_route_guard(kSmallJsonMutate, sessionHistory);
    server.resource["^/api/apps$"]["POST"] = with_route_guard(kLargeJsonMutate, saveApp);
    server.resource["^/api/config$"]["GET"] = getConfig;
    server.resource["^/api/config$"]["POST"] = with_route_guard(kLargeJsonMutate, saveConfig);
    server.resource["^/api/restart$"]["POST"] = with_route_guard(kSmallJsonMutate, restart);
    server.resource["^/api/reset-display-device-persistence$"]["POST"] = with_route_guard(kSmallJsonMutate, resetDisplayDevicePersistence);
    server.resource["^/api/password$"]["POST"] = with_route_guard(kPasswordPostPolicy, savePassword);
    server.resource["^/api/apps/([0-9]+)$"]["DELETE"] = with_route_guard(kEmptyBodyMutate, deleteApp);
    server.resource["^/api/clients/unpair-all$"]["POST"] = with_route_guard(kSmallJsonMutate, unpairAll);
    server.resource["^/api/clients/list$"]["GET"] = getClients;
    server.resource["^/api/clients/update$"]["POST"] = with_route_guard(kSmallJsonMutate, updateClient);
    server.resource["^/api/clients/scale$"]["POST"] = with_route_guard(kSmallJsonMutate, setClientScale);
    server.resource["^/api/clients/unpair$"]["POST"] = with_route_guard(kSmallJsonMutate, unpair);
    server.resource["^/api/apps/reorder$"]["POST"] = with_route_guard(kLargeJsonMutate, reorderApps);
    server.resource["^/api/apps/launch$"]["POST"] = with_route_guard(kSmallJsonMutate, launchApp);
    server.resource["^/api/apps/close$"]["POST"] = with_route_guard(kSmallJsonMutate, closeApp);
    server.resource["^/api/covers/upload$"]["POST"] = with_route_guard(kCoverMutate, uploadCover);
    server.resource["^/api/covers/([0-9]+)$"]["GET"] = getCover;
    server.resource["^/api/webrtc/config$"]["GET"] = getWebRtcConfig;
    server.resource["^/api/webrtc/offer$"]["POST"] = with_route_guard(kPlayLargeJsonMutate, postWebRtcOffer);
    server.resource["^/api/webrtc/stop$"]["POST"] = with_route_guard(kPlayEmptyBodyMutate, postWebRtcStop);
    server.resource["^/api/webrtc/disconnect-all$"]["POST"] = with_route_guard(kPlaySmallJsonMutate, postWebRtcDisconnectAll);
    server.resource["^/api/webrtc/clipboard/blob$"]["POST"] = with_route_guard(kPlayClipboardBlobMutate, postWebRtcClipboardBlob);
    server.resource["^/api/webrtc/clipboard/blob/([A-Za-z0-9_\\-]{1,128})$"]["GET"] = getWebRtcClipboardBlob;
    server.resource["^/api/webrtc/clipboard/file-transfer/([0-9a-f]{64})/([0-9]{1,6})$"]["GET"] = getWebRtcClipboardFileDownload;
    server.resource["^/api/webrtc/clipboard/file-transfer/([0-9a-f]{64})$"]["GET"] = getWebRtcClipboardFileDownload;
    server.resource["^/api/files/config$"]["POST"] = with_route_guard(kSmallJsonMutate, setFileTransferConfig);
    server.resource["^/api/files/list$"]["GET"] = with_route_guard(kPlaySameOriginGet, listFiles);
    server.resource["^/api/files/download$"]["GET"] = with_route_guard(kPlaySameOriginGet, downloadFile);
    server.resource["^/api/files/upload/init$"]["POST"] = with_route_guard(kPlaySmallJsonMutate, initFileUpload);
    server.resource["^/api/files/upload/chunk$"]["POST"] = with_route_guard(kPlayBinaryChunkMutate, uploadFileChunk);
    server.resource["^/api/files/upload/finish$"]["POST"] = with_route_guard(kPlaySmallJsonMutate, finishFileUpload);
    server.resource["^/api/files/upload/abort$"]["POST"] = with_route_guard(kPlaySmallJsonMutate, abortFileUpload);

    server.resource["^/images/sunshine.ico$"]["GET"] = getFaviconImage;
    server.resource["^/images/logo-sunshine-45.png$"]["GET"] = getSunshineLogoImage;
    server.resource["^/images/sunshine-playing.svg$"]["GET"] = getSunshinePlayingSvg;
    server.resource["^/images/sunshine-playing.png$"]["GET"] = getSunshinePlayingPng;
    server.resource["^/images/([A-Za-z0-9._-]+)$"]["GET"] = getImageAsset;
    server.resource["^/assets\\/.+$"]["GET"] = getNodeModules;
  }

  namespace {
    std::atomic<bool> g_http_ready {false};
    std::atomic<bool> g_network_listening {false};
  }  // namespace

  remote_access_t remote_access(bool credentials_configured) {
    const bool allowed = http::origin_web_ui_allowed != net::PC;
    const bool listening = g_network_listening.load();
    return {allowed, listening, credentials_configured && allowed && listening};
  }

  bool is_http_ready() {
    return g_http_ready.load(std::memory_order_acquire);
  }

  void start() {
    platf::set_thread_name("confighttp");
    g_http_ready.store(false, std::memory_order_release);
    g_network_listening.store(false);
    auto http_ready_guard = util::fail_guard([]() {
      g_network_listening.store(false);
      g_http_ready.store(false, std::memory_order_release);
    });
    try {
      session_history::list();  // Expire old records even when the console stays closed.
    } catch (const std::exception &) {
      BOOST_LOG(warning) << "Could not read session history";
    }
    const auto resolved_web_dir = web_dir();
    BOOST_LOG(info) << "Web UI assets directory: "sv << resolved_web_dir;
    {
      std::error_code ec;
      for (const char *required : {"index.html"}) {
        const auto required_path = resolved_web_dir / required;
        if (!fs::is_regular_file(required_path, ec) || ec) {
          BOOST_LOG(error) << "Required Web UI asset missing at startup: "sv << required_path;
          ec.clear();
        }
      }
    }
    auto shutdown_event = mail::man->event<bool>(mail::shutdown);

    const bool owns_local_token = !local_auth_token::is_initialized();
    if (owns_local_token) {
      local_auth_token::initialize();
    }
    auto local_token_guard = util::fail_guard([owns_local_token]() {
      if (owns_local_token) {
        local_auth_token::cleanup();
      }
    });

    auto port_https = net::map_port(PORT_HTTPS);
    auto address_family = net::af_from_enum_string(config::sunshine.address_family);
    const auto bind_address = net::get_bind_address(address_family);
    const auto max_streambuf = std::max<std::size_t>(
      web_files::MAX_CHUNK_SIZE + 64 * 1024,
      clipboard::max_blob_bytes
    );

    auto configure_server = [&](https_server_t &srv, sni_cert_manager_t &sni, const std::string &addr, std::size_t threads) {
      srv.on_error = [](req_https_t request, const SimpleWeb::error_code &ec) {
        if (ec == boost::asio::error::eof ||
            ec == boost::asio::error::operation_aborted ||
            ec == boost::asio::ssl::error::stream_truncated) {
          return;
        }
        const auto msg = ec.message();
        if (msg.find("certificate unknown") != std::string::npos ||
            msg.find("tlsv1 alert") != std::string::npos) {
          BOOST_LOG(debug) << "Web UI HTTPS client TLS alert on ["sv << (request ? request->path : std::string {}) << "]: "sv << msg;
          return;
        }
        BOOST_LOG(warning) << "Web UI HTTPS error on ["sv << (request ? request->path : std::string {}) << "]: "sv << msg;
      };
      sni.attach(srv.native_ssl_ctx());
      register_routes(srv);
      srv.config.reuse_address = true;
      srv.config.thread_pool_size = threads;
      srv.config.max_request_streambuf_size = max_streambuf;
      srv.config.address = addr;
      srv.config.port = port_https;
    };

    sni_cert_manager_t sni_cert_manager;
    https_server_t server {config::nvhttp.cert, config::nvhttp.pkey};
    configure_server(server, sni_cert_manager, bind_address, 4);

    std::unique_ptr<https_server_t> loopback_server;
    const bool spawn_loopback = needs_loopback_listener(bind_address);
    if (spawn_loopback) {
      loopback_server = std::make_unique<https_server_t>(config::nvhttp.cert, config::nvhttp.pkey);
      configure_server(*loopback_server, sni_cert_manager, "127.0.0.1", 2);
    }

    auto accept_and_run = [&](https_server_t *srv, std::string addr, const char *label, const char *thread_name, bool marks_http_ready) {
      platf::set_thread_name(thread_name);
      http::run_server_with_bind_retry(
        label,
        port_https,
        [srv, addr, marks_http_ready]() {
          srv->start([addr, marks_http_ready](unsigned short port) {
            const auto url_host = addr.find(':') == std::string::npos ? addr : '[' + addr + ']';
            BOOST_LOG(info) << "Configuration UI listening at [https://"sv << url_host << ':' << port << ']';
            // A companion loopback socket never makes the host remotely accessible.
            boost::system::error_code ec;
            const auto bound = boost::asio::ip::make_address(addr, ec);
            if (!ec && !net::normalize_address(bound).is_loopback()) {
              g_network_listening.store(true);
            }
            if (marks_http_ready) {
              g_http_ready.store(true, std::memory_order_release);
            }
          });
        },
        [srv]() { srv->stop(); },
        [&shutdown_event]() { return static_cast<bool>(shutdown_event->peek()); },
        [&shutdown_event]() { shutdown_event->raise(true); }
      );
    };
    std::thread tcp {accept_and_run, &server, bind_address, "Configuration HTTPS server", "confighttp::tcp", !spawn_loopback};
    std::thread loopback_tcp;
    if (loopback_server) {
      loopback_tcp = std::thread {accept_and_run, loopback_server.get(), std::string("127.0.0.1"), "Configuration loopback HTTPS server", "confighttp::lo", true};
    }

    // Wait for any event
    shutdown_event->view();
    g_network_listening.store(false);
    g_http_ready.store(false, std::memory_order_release);

    webrtc::terminate_sessions();
    if (g_web_files_init_mode.load(std::memory_order_acquire) >= 0) {
      web_files::default_service().cleanup_all();
    }
    server.stop();
    if (loopback_server) {
      loopback_server->stop();
    }

    tcp.join();
    if (loopback_tcp.joinable()) {
      loopback_tcp.join();
    }
  }
}  // namespace confighttp
