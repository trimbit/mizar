/**
 * @file src/mizar_diagnostics.h
 * @brief Mizar-specific non-realtime diagnostics, endpoint discovery, log redaction,
 *        and host health checks extracted from confighttp.cpp.
 */
#pragma once

// standard includes
#include <cstddef>
#include <cstdint>
#include <filesystem>
#include <string>
#include <string_view>
#include <vector>

// lib includes
#include <nlohmann/json.hpp>

namespace mizar_diagnostics {
  nlohmann::json discover_endpoints(std::uint16_t web_port);
  std::vector<std::string> read_log_lines_tail(const std::string &path, std::size_t max_lines);

  /**
   * @brief Log lines written in a period, for example during one stream.
   * @param from_ms,until_ms Unix time in milliseconds, both included.
   * @param max_lines When there are more, lines in the middle are replaced by one that says how many.
   */
  std::vector<std::string> read_log_lines_between(const std::string &path, std::int64_t from_ms, std::int64_t until_ms, std::size_t max_lines);

  /// Where macOS writes this user's crash reports; empty when unknown.
  std::filesystem::path crash_report_dir();
  /**
   * @brief Summarize the newest macOS crash reports of Mizar's own processes, newest first.
   * Only the exception and the crashed thread's function names are kept.
   */
  nlohmann::json recent_crashes(const std::filesystem::path &directory, std::size_t max_reports = 3);
  std::string redact_home_path(std::string_view text);
  std::string redact_diagnostic_text(std::string_view text);
  bool is_sensitive_diagnostic_config_key(std::string_view key);
  nlohmann::json redact_config_for_diagnostics(std::string_view secret_mask);
  nlohmann::json build_doctor_report(
    std::int64_t uptime_sec,
    std::string generated_at_iso,
    bool has_loopback_companion
  );
}  // namespace mizar_diagnostics
