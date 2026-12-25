/**
 * @file src/httpcommon.h
 * @brief Declarations for common HTTP.
 */
#pragma once

// standard includes
#include <cstdint>
#include <functional>
#include <mutex>
#include <string>
#include <string_view>

// lib includes
#include <curl/curl.h>

// local includes
#include "network.h"
#include "thread_safe.h"

namespace http {

  struct user_creds_t {
    std::string username;
    std::string password;
    std::string salt;
  };

  int init();
  int create_creds(const std::string &pkey, const std::string &cert);
  int save_user_creds(
    const std::string &file,
    const std::string &username,
    const std::string &password,
    bool run_our_mouth = false
  );

  /// Shortest password accepted for new web credentials, in characters.
  inline constexpr std::size_t min_password_length = 8;
  bool password_long_enough(std::string_view password);

  /**
   * @brief Check a password against stored credentials, in the current scrypt format or the older SHA-256 one.
   */
  bool password_matches(const user_creds_t &creds, std::string_view password);
  bool has_legacy_password_hash(const user_creds_t &creds);

  /// Credentials and paired clients share one state file; hold this while rewriting it.
  std::mutex &state_file_mutex();

  int reload_user_creds(const std::string &file);
  user_creds_t get_user_creds();
  std::mutex &user_creds_mutation_mutex();
  bool download_file(const std::string &url, const std::string &file, long ssl_version = CURL_SSLVERSION_TLSv1_2);
  std::string url_escape(const std::string &url);
  std::string url_get_host(const std::string &url);
  std::string url_get_scheme(const std::string &url);

  /**
   * @brief Start an HTTP/HTTPS server with bounded EADDRINUSE retry and clean fatal shutdown handling.
   */
  void run_server_with_bind_retry(
    std::string_view server_label,
    std::uint16_t port,
    const std::function<void()> &start_fn,
    const std::function<void()> &stop_fn,
    const std::function<bool()> &is_shutting_down,
    const std::function<void()> &trigger_shutdown,
    int max_attempts = 11
  );

  extern std::string unique_id;
  extern net::net_e origin_web_ui_allowed;

}  // namespace http
