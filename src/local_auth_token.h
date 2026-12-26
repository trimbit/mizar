/**
 * @file src/local_auth_token.h
 * @brief Per-process local authentication credential for the Mizar Web UI surface.
 */
#pragma once

#include <cstdint>
#include <filesystem>
#include <string>
#include <string_view>

namespace confighttp::local_auth_token {
  // Deliberately carried in a dedicated header rather than browser cookies.
  // Only the local host shell reads the 0600 file and injects it on loopback.
  constexpr std::string_view header_name = "X-Mizar-Local-Token";

  /** Resolve the token file path (MIZAR_LOCAL_TOKEN_FILE override, else <config_dir>/local-auth.token). */
  std::filesystem::path token_path();

  /** Generate a new 32-byte hex credential and atomically publish it with 0600 permissions. */
  bool initialize();

  /** Whether an in-memory credential is currently active. */
  bool is_initialized();

  /** Monotonic generation counter incremented on each successful token publish/rotation. */
  std::uint64_t generation();

  /** Return the path of the currently published token file, or empty if inactive. */
  std::string current_path();

  /** Constant-time comparison against the active in-memory credential. */
  bool matches(std::string_view candidate);

  /** Replace any occurrence of the active token value in text (for diagnostics/log redaction). */
  std::string redact(std::string_view text);

  /** Cleanse the in-memory credential and remove the token file if published by this process. */
  void cleanup();
}  // namespace confighttp::local_auth_token
