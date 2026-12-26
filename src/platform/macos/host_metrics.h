#pragma once

#include <cstdint>
#include <map>
#include <optional>

namespace platf {
  struct host_metrics_t {
    std::int64_t sampled_at_ms = 0;
    std::uint64_t cpu_busy = 0;
    std::uint64_t cpu_idle = 0;
    std::optional<double> gpu_percent;
    std::uint64_t used_bytes = 0;
    std::uint64_t memory_bytes = 0;
    struct traffic_t {
      std::uint64_t sent;
      std::uint64_t received;
    };
    std::map<unsigned, traffic_t> interfaces;
  };

  host_metrics_t sample_host_metrics();
}  // namespace platf
