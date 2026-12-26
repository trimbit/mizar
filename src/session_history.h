#pragma once

#include <cstdint>
#include <string>

#include <nlohmann/json_fwd.hpp>

namespace session_history {
  enum class end_reason { ended, administrator, peer, timeout, transport, protocol };

  struct record_t {
    std::string id;
    std::string device_id;
    std::string name;
    std::string transport;
    std::int64_t started_ms;
    std::int64_t duration_ms;
    int width;
    int height;
    std::uint64_t video_bytes;
    end_reason reason;
  };

  const char *reason_name(end_reason reason);
  void record(const record_t &entry) noexcept;
  nlohmann::json list();
  nlohmann::json configure(bool enabled, int days);
}  // namespace session_history
