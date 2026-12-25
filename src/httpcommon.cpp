/**
 * @file src/httpcommon.cpp
 * @brief Definitions for common HTTP.
 */
#define BOOST_BIND_GLOBAL_PLACEHOLDERS

// standard includes
#include <algorithm>
#include <array>
#include <chrono>
#include <cstdint>
#include <cstdio>
#include <filesystem>
#include <fstream>
#include <limits>
#include <mutex>
#include <shared_mutex>
#include <sstream>
#include <stdexcept>
#include <thread>
#include <utility>

#ifndef _WIN32
  #include <sys/stat.h>
#endif

// lib includes
#include <openssl/crypto.h>
#include <openssl/evp.h>
#include <boost/asio/error.hpp>
#include <boost/asio/ssl/context.hpp>
#include <boost/asio/ssl/context_base.hpp>
#include <boost/property_tree/json_parser.hpp>
#include <boost/property_tree/ptree.hpp>
#include <boost/property_tree/xml_parser.hpp>
#include <curl/curl.h>
#include <Simple-Web-Server/server_http.hpp>
#include <Simple-Web-Server/server_https.hpp>

// local includes
#include "config.h"
#include "crypto.h"
#include "file_handler.h"
#include "globals.h"
#include "httpcommon.h"
#include "logging.h"
#include "network.h"
#include "nvhttp.h"
#include "platform/common.h"
#include "process.h"
#include "rtsp.h"
#include "utility.h"
#include "uuid.h"

namespace http {
  using namespace std::literals;
  namespace fs = std::filesystem;
  namespace pt = boost::property_tree;

  int reload_user_creds(const std::string &file);
  bool user_creds_exist(const std::string &file);

  std::string unique_id;
  net::net_e origin_web_ui_allowed;

  namespace {
    std::shared_mutex g_user_creds_mutex;

    constexpr std::size_t kMaxDownloadBytes = 10ULL * 1024ULL * 1024ULL;  // 10 MiB

    struct download_write_ctx_t {
      FILE *fp = nullptr;
      std::size_t written = 0;
      std::size_t max_bytes = kMaxDownloadBytes;
      bool overflow = false;
    };

    std::size_t bounded_file_write_cb(char *ptr, std::size_t size, std::size_t nmemb, void *userdata) {
      auto *ctx = static_cast<download_write_ctx_t *>(userdata);
      if (!ctx || !ctx->fp) {
        return 0;
      }
      if (size > 0 && nmemb > (std::numeric_limits<std::size_t>::max() / size)) {
        ctx->overflow = true;
        return 0;
      }
      const std::size_t total = size * nmemb;
      if (total == 0) {
        return 0;
      }
      if (total > ctx->max_bytes || ctx->written > ctx->max_bytes - total) {
        ctx->overflow = true;
        return 0;
      }
      const std::size_t wrote = std::fwrite(ptr, 1, total, ctx->fp);
      ctx->written += wrote;
      return wrote;
    }

    std::string url_get_part(const std::string &url, CURLUPart part) {
      CURLU *curlu = curl_url();
      if (!curlu) {
        return "";
      }
      if (curl_url_set(curlu, CURLUPART_URL, url.c_str(), 0u) != CURLUE_OK) {
        curl_url_cleanup(curlu);
        return "";
      }
      char *value = nullptr;
      if (curl_url_get(curlu, part, &value, 0u) != CURLUE_OK || !value) {
        curl_url_cleanup(curlu);
        return "";
      }
      std::string result(value);
      curl_free(value);
      curl_url_cleanup(curlu);
      return result;
    }

    constexpr std::string_view scrypt_tag = "scrypt$32768$8$3$";

    /// Tagged so that a later change of cost can still read older entries.
    std::string hash_password(std::string_view password, std::string_view salt) {
      constexpr std::uint64_t cost = 32768;
      constexpr std::uint64_t block_size = 8;
      constexpr std::uint64_t parallelization = 3;
      constexpr std::uint64_t max_memory = 64 * 1024 * 1024;
      std::array<std::uint8_t, 32> key {};
      if (EVP_PBE_scrypt(password.data(), password.size(), reinterpret_cast<const unsigned char *>(salt.data()), salt.size(), cost, block_size, parallelization, max_memory, key.data(), key.size()) != 1) {
        throw std::runtime_error("scrypt failed");
      }
      return std::string(scrypt_tag) + util::hex(key).to_string();
    }
  }  // namespace

  bool password_long_enough(std::string_view password) {
    // Count UTF-8 characters, not bytes.
    return static_cast<std::size_t>(std::ranges::count_if(password, [](char c) {
      return (static_cast<unsigned char>(c) & 0xC0) != 0x80;
    })) >= min_password_length;
  }

  bool has_legacy_password_hash(const user_creds_t &creds) {
    return !creds.password.empty() && !creds.password.starts_with(scrypt_tag);
  }

  bool password_matches(const user_creds_t &creds, std::string_view password) {
    if (creds.password.empty() || password.empty()) {
      return false;
    }
    const auto hash = has_legacy_password_hash(creds) ?
                        util::hex(crypto::hash(std::string(password) + creds.salt)).to_string() :
                        hash_password(password, creds.salt);
    return hash.size() == creds.password.size() && CRYPTO_memcmp(hash.data(), creds.password.data(), hash.size()) == 0;
  }

  std::mutex &state_file_mutex() {
    static std::mutex mutex;
    return mutex;
  }

  int init() {
    bool clean_slate = config::sunshine.flags[config::flag::FRESH_STATE];
    origin_web_ui_allowed = net::from_enum_string(config::nvhttp.origin_web_ui_allowed);

    if (clean_slate) {
      unique_id = uuid_util::uuid_t::generate().string();
      auto dir = std::filesystem::temp_directory_path() / "Mizar"sv;
      config::nvhttp.cert = (dir / ("cert-"s + unique_id)).string();
      config::nvhttp.pkey = (dir / ("pkey-"s + unique_id)).string();
    }

    if ((!fs::exists(config::nvhttp.pkey) || !fs::exists(config::nvhttp.cert)) &&
        create_creds(config::nvhttp.pkey, config::nvhttp.cert)) {
      return -1;
    }
    if (!user_creds_exist(config::sunshine.credentials_file)) {
      BOOST_LOG(info) << "Open the Web UI to set your new username and password and getting started";
    } else if (reload_user_creds(config::sunshine.credentials_file)) {
      return -1;
    }
    return 0;
  }

  int save_user_creds(const std::string &file, const std::string &username, const std::string &password, bool run_our_mouth) {
    std::lock_guard file_lock {state_file_mutex()};
    pt::ptree outputTree;

    if (fs::exists(file)) {
      try {
        pt::read_json(file, outputTree);
      } catch (std::exception &e) {
        BOOST_LOG(error) << "Couldn't read user credentials: "sv << e.what();
        return -1;
      }
    }

    auto salt = crypto::rand_alphabet(16);
    outputTree.put("username", username);
    outputTree.put("salt", salt);
    try {
      outputTree.put("password", hash_password(password, salt));
      std::ostringstream json_out;
      pt::write_json(json_out, outputTree);

      const fs::path target_path(file);
      const fs::path parent_dir = target_path.parent_path();
      std::error_code ec;
      if (!parent_dir.empty()) {
        fs::create_directories(parent_dir, ec);
        if (ec) {
          BOOST_LOG(error) << "Couldn't create directory for credentials file ["sv << parent_dir << "]: "sv << ec.message();
          return -1;
        }
      }

      const fs::path tmp_path(file + ".tmp");
      {
        std::ofstream out(tmp_path, std::ios::binary | std::ios::trunc);
        if (!out) {
          BOOST_LOG(error) << "error opening temporary credentials file ["sv << tmp_path.string() << ']';
          return -1;
        }
        out << json_out.str();
        out.flush();
        if (!out.good()) {
          BOOST_LOG(error) << "error writing temporary credentials file ["sv << tmp_path.string() << ']';
          out.close();
          fs::remove(tmp_path, ec);
          return -1;
        }
      }
#ifndef _WIN32
      if (::chmod(tmp_path.c_str(), S_IRUSR | S_IWUSR) != 0) {
        BOOST_LOG(error) << "error setting permissions on credentials file ["sv << tmp_path.string() << ']';
        fs::remove(tmp_path, ec);
        return -1;
      }
#endif
      fs::rename(tmp_path, target_path, ec);
      if (ec) {
        BOOST_LOG(error) << "error replacing credentials file ["sv << file << "]: "sv << ec.message();
        std::error_code rm_ec;
        fs::remove(tmp_path, rm_ec);
        return -1;
      }
    } catch (std::exception &e) {
      BOOST_LOG(error) << "error writing to the credentials file, perhaps try this again as an administrator? Details: "sv << e.what();
      return -1;
    }

    BOOST_LOG(info) << "New credentials have been created"sv;
    return 0;
  }

  bool user_creds_exist(const std::string &file) {
    if (!fs::exists(file)) {
      return false;
    }

    pt::ptree inputTree;
    try {
      pt::read_json(file, inputTree);
      return inputTree.find("username") != inputTree.not_found() &&
             inputTree.find("password") != inputTree.not_found() &&
             inputTree.find("salt") != inputTree.not_found();
    } catch (std::exception &e) {
      BOOST_LOG(error) << "validating user credentials: "sv << e.what();
    }

    return false;
  }

  int reload_user_creds(const std::string &file) {
    pt::ptree inputTree;
    std::string username;
    std::string password;
    std::string salt;
    try {
      pt::read_json(file, inputTree);
      username = inputTree.get<std::string>("username");
      password = inputTree.get<std::string>("password");
      salt = inputTree.get<std::string>("salt");
    } catch (std::exception &e) {
      BOOST_LOG(error) << "loading user credentials: "sv << e.what();
      return -1;
    }
    {
      std::unique_lock lock {g_user_creds_mutex};
      config::sunshine.username = std::move(username);
      config::sunshine.password = std::move(password);
      config::sunshine.salt = std::move(salt);
    }
    return 0;
  }

  user_creds_t get_user_creds() {
    std::shared_lock lock {g_user_creds_mutex};
    return user_creds_t {
      config::sunshine.username,
      config::sunshine.password,
      config::sunshine.salt,
    };
  }

  std::mutex &user_creds_mutation_mutex() {
    static std::mutex mutation_mutex;
    return mutation_mutex;
  }

  int create_creds(const std::string &pkey, const std::string &cert) {
    fs::path pkey_path = pkey;
    fs::path cert_path = cert;

    auto creds = crypto::gen_creds("Mizar Gamestream Host"sv, 2048);

    auto pkey_dir = pkey_path;
    auto cert_dir = cert_path;
    pkey_dir.remove_filename();
    cert_dir.remove_filename();

    std::error_code err_code {};
    fs::create_directories(pkey_dir, err_code);
    if (err_code) {
      BOOST_LOG(error) << "Couldn't create directory ["sv << pkey_dir << "] :"sv << err_code.message();
      return -1;
    }

    fs::create_directories(cert_dir, err_code);
    if (err_code) {
      BOOST_LOG(error) << "Couldn't create directory ["sv << cert_dir << "] :"sv << err_code.message();
      return -1;
    }

    if (file_handler::write_file(pkey.c_str(), creds.pkey)) {
      BOOST_LOG(error) << "Couldn't open ["sv << config::nvhttp.pkey << ']';
      return -1;
    }

    if (file_handler::write_file(cert.c_str(), creds.x509)) {
      BOOST_LOG(error) << "Couldn't open ["sv << config::nvhttp.cert << ']';
      return -1;
    }

    fs::permissions(pkey_path, fs::perms::owner_read | fs::perms::owner_write, fs::perm_options::replace, err_code);

    if (err_code) {
      BOOST_LOG(error) << "Couldn't change permissions of ["sv << config::nvhttp.pkey << "] :"sv << err_code.message();
      return -1;
    }

    fs::permissions(cert_path, fs::perms::owner_read | fs::perms::group_read | fs::perms::others_read | fs::perms::owner_write, fs::perm_options::replace, err_code);

    if (err_code) {
      BOOST_LOG(error) << "Couldn't change permissions of ["sv << config::nvhttp.cert << "] :"sv << err_code.message();
      return -1;
    }

    return 0;
  }

  bool download_file(const std::string &url, const std::string &file, long ssl_version) {
    const std::string scheme = url_get_scheme(url);
    const std::string expected_host = url_get_host(url);
#ifdef SUNSHINE_BUILD_FLATPAK
    const bool scheme_ok = (scheme == "https" || scheme == "http");
#else
    const bool scheme_ok = (scheme == "https");
#endif
    if (!scheme_ok || expected_host.empty()) {
      BOOST_LOG(error) << "Refusing to download from invalid or disallowed URL ["sv << url << ']';
      return false;
    }

    // sonar complains about weak ssl and tls versions; however sonar cannot detect the fix
    CURL *curl = curl_easy_init();  // NOSONAR
    if (!curl) {
      BOOST_LOG(error) << "Couldn't create CURL instance";
      return false;
    }

    if (std::string file_dir = file_handler::get_parent_directory(file); !file_handler::make_directory(file_dir)) {
      BOOST_LOG(error) << "Couldn't create directory ["sv << file_dir << ']';
      curl_easy_cleanup(curl);
      return false;
    }

    const fs::path tmp_path(file + ".tmp");
    FILE *fp = fopen(tmp_path.string().c_str(), "wb");
    if (!fp) {
      BOOST_LOG(error) << "Couldn't open ["sv << tmp_path.string() << ']';
      curl_easy_cleanup(curl);
      return false;
    }

    download_write_ctx_t write_ctx {fp, 0, kMaxDownloadBytes, false};

    curl_easy_setopt(curl, CURLOPT_SSLVERSION, ssl_version);  // NOSONAR
    curl_easy_setopt(curl, CURLOPT_URL, url.c_str());
    curl_easy_setopt(curl, CURLOPT_FAILONERROR, 1L);
    curl_easy_setopt(curl, CURLOPT_CONNECTTIMEOUT, 10L);
    curl_easy_setopt(curl, CURLOPT_TIMEOUT, 30L);
    curl_easy_setopt(curl, CURLOPT_NOSIGNAL, 1L);
    curl_easy_setopt(curl, CURLOPT_FOLLOWLOCATION, 0L);
    curl_easy_setopt(curl, CURLOPT_MAXREDIRS, 3L);
    curl_easy_setopt(curl, CURLOPT_MAXFILESIZE_LARGE, static_cast<curl_off_t>(kMaxDownloadBytes));
#if LIBCURL_VERSION_NUM >= 0x075500
  #ifdef SUNSHINE_BUILD_FLATPAK
    curl_easy_setopt(curl, CURLOPT_PROTOCOLS_STR, "http,https");
    curl_easy_setopt(curl, CURLOPT_REDIR_PROTOCOLS_STR, "http,https");
  #else
    curl_easy_setopt(curl, CURLOPT_PROTOCOLS_STR, "https");
    curl_easy_setopt(curl, CURLOPT_REDIR_PROTOCOLS_STR, "https");
  #endif
#else
  #ifdef SUNSHINE_BUILD_FLATPAK
    curl_easy_setopt(curl, CURLOPT_PROTOCOLS, CURLPROTO_HTTP | CURLPROTO_HTTPS);
    curl_easy_setopt(curl, CURLOPT_REDIR_PROTOCOLS, CURLPROTO_HTTP | CURLPROTO_HTTPS);
  #else
    curl_easy_setopt(curl, CURLOPT_PROTOCOLS, CURLPROTO_HTTPS);
    curl_easy_setopt(curl, CURLOPT_REDIR_PROTOCOLS, CURLPROTO_HTTPS);
  #endif
#endif
    curl_easy_setopt(curl, CURLOPT_WRITEFUNCTION, bounded_file_write_cb);
    curl_easy_setopt(curl, CURLOPT_WRITEDATA, &write_ctx);

    CURLcode result = curl_easy_perform(curl);
    bool host_valid = true;
    if (result == CURLE_OK) {
      char *effective_url = nullptr;
      if (curl_easy_getinfo(curl, CURLINFO_EFFECTIVE_URL, &effective_url) == CURLE_OK && effective_url) {
        const std::string eff_scheme = url_get_scheme(effective_url);
        const std::string eff_host = url_get_host(effective_url);
#ifdef SUNSHINE_BUILD_FLATPAK
        const bool eff_scheme_ok = (eff_scheme == "https" || eff_scheme == "http");
#else
        const bool eff_scheme_ok = (eff_scheme == "https");
#endif
        if (!eff_scheme_ok || eff_host != expected_host) {
          BOOST_LOG(error) << "Download redirected to disallowed target ["sv << effective_url << ']';
          host_valid = false;
        }
      }
    } else if (write_ctx.overflow) {
      BOOST_LOG(error) << "Download exceeded maximum size ("sv << kMaxDownloadBytes << " bytes) for ["sv << url << ']';
    } else {
      BOOST_LOG(error) << "Couldn't download ["sv << url << ", code:" << result << ']';
    }

    curl_easy_cleanup(curl);
    const int close_rc = fclose(fp);

    std::error_code ec;
    if (result != CURLE_OK || write_ctx.overflow || !host_valid || close_rc != 0) {
      fs::remove(tmp_path, ec);
      return false;
    }

    fs::rename(tmp_path, fs::path(file), ec);
    if (ec) {
      BOOST_LOG(error) << "Couldn't finalize downloaded file ["sv << file << "]: "sv << ec.message();
      std::error_code rm_ec;
      fs::remove(tmp_path, rm_ec);
      return false;
    }
    return true;
  }

  std::string url_escape(const std::string &url) {
    char *string = curl_easy_escape(nullptr, url.c_str(), static_cast<int>(url.length()));
    if (!string) {
      return {};
    }
    std::string result(string);
    curl_free(string);
    return result;
  }

  std::string url_get_host(const std::string &url) {
    return url_get_part(url, CURLUPART_HOST);
  }

  std::string url_get_scheme(const std::string &url) {
    return url_get_part(url, CURLUPART_SCHEME);
  }

  void run_server_with_bind_retry(
    std::string_view server_label,
    std::uint16_t port,
    const std::function<void()> &start_fn,
    const std::function<void()> &stop_fn,
    const std::function<bool()> &is_shutting_down,
    const std::function<void()> &trigger_shutdown,
    int max_attempts
  ) {
    using namespace std::chrono_literals;
    const int attempts = std::max(1, max_attempts);
    for (int attempt = 1; attempt <= attempts; ++attempt) {
      try {
        start_fn();
        return;
      } catch (const boost::system::system_error &err) {
        if (is_shutting_down && is_shutting_down()) {
          return;
        }
        if (err.code() == boost::asio::error::address_in_use && attempt < attempts) {
          BOOST_LOG(warning) << server_label << " port ["sv << port
                             << "] temporarily in use ("sv << err.what()
                             << "), retrying ("sv << attempt << '/' << (attempts - 1) << ')';
          if (stop_fn) {
            stop_fn();
          }
          std::this_thread::sleep_for(300ms);
          continue;
        }
        BOOST_LOG(fatal) << "Couldn't start "sv << server_label << " on port ["sv << port << "]: "sv << err.what();
        int zero = 0;
        lifetime::desired_exit_code.compare_exchange_strong(zero, 1);
        if (trigger_shutdown) {
          trigger_shutdown();
        }
        return;
      }
    }
  }
}  // namespace http
