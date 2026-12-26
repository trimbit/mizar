/**
 * @file src/confighttp.h
 * @brief Declarations for the Web UI Config HTTP server.
 */
#pragma once

// standard includes
#include <filesystem>
#include <map>
#include <string>

// lib includes
#include <Simple-Web-Server/server_https.hpp>

// local includes
#include "thread_safe.h"

namespace confighttp {
  constexpr auto PORT_HTTPS = 1;
  void start();

  /**
   * @brief Return true once the loopback-reachable Admin HTTPS server is bound and accepting requests.
   */
  bool is_http_ready();

  struct remote_access_t {
    bool allowed;
    bool listening;
    bool enabled;
  };

  remote_access_t remote_access(bool credentials_configured);

  /**
   * @brief Return the resolved Web UI assets directory (`MIZAR_WEB_DIR` override when valid, else `<assets_dir>/web`).
   */
  std::filesystem::path web_dir();

  /**
   * @brief Return the path where persistent Web UI sessions are stored, or empty when FRESH_STATE is enabled.
   */
  std::filesystem::path session_store_path();
  std::string browser_display_name(const std::string &id, const std::string &fallback);

  /**
   * @brief Strictly test whether a numeric IP string is loopback (`127.0.0.1`, `::1`, or `::ffff:127.0.0.1`).
   */
  bool is_loopback_address(std::string_view raw_address);

  /**
   * @brief Return true when a companion `127.0.0.1` listener is required alongside `bind_address`.
   */
  bool needs_loopback_listener(std::string_view bind_address);

  /**
   * @brief Save an application with optional fields normalized before persistence.
   */
  void saveApp(
    std::shared_ptr<typename SimpleWeb::ServerBase<SimpleWeb::HTTPS>::Response> response,
    std::shared_ptr<typename SimpleWeb::ServerBase<SimpleWeb::HTTPS>::Request> request
  );
}  // namespace confighttp

// mime types map
const std::map<std::string, std::string> mime_types = {
  {"css", "text/css"},
  {"gif", "image/gif"},
  {"htm", "text/html"},
  {"html", "text/html"},
  {"ico", "image/x-icon"},
  {"jpeg", "image/jpeg"},
  {"jpg", "image/jpeg"},
  {"js", "application/javascript"},
  {"json", "application/json"},
  {"png", "image/png"},
  {"svg", "image/svg+xml"},
  {"ttf", "font/ttf"},
  {"txt", "text/plain"},
  {"webp", "image/webp"},
  {"woff2", "font/woff2"},
  {"xml", "text/xml"},
};
