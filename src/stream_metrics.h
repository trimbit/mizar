#pragma once

#include <chrono>
#include <cmath>
#include <cstdint>
#include <mutex>
#include <optional>

namespace stream::session {
  struct metrics_snapshot_t {
    std::uint64_t video_frames = 0;
    std::uint64_t video_bytes = 0;
    std::uint64_t timed_frames = 0;
    std::uint64_t encode_us = 0;
    const char *encoder = nullptr;
    std::optional<double> rtt_ms;
    std::optional<double> loss_pct;
  };

  // Counters are cumulative so two independent consoles never reset each
  // other's interval. No allocation or clock query in the video hot path.
  class metrics_t {
  public:
    using clock = std::chrono::steady_clock;

    void frame(std::size_t size, const char *encoder, std::int64_t encode_us) {
      std::lock_guard lock {mutex_};
      ++data_.video_frames;
      data_.video_bytes += size;
      data_.encoder = encoder;
      if (encode_us >= 0) {
        ++data_.timed_frames;
        data_.encode_us += encode_us;
      }
    }

    void network(double rtt_ms, double loss_pct, clock::time_point now) {
      std::lock_guard lock {mutex_};
      data_.rtt_ms = rtt_ms > 0 && std::isfinite(rtt_ms) ? std::optional {rtt_ms} : std::nullopt;
      data_.loss_pct = loss_pct >= 0 && loss_pct <= 100 ? std::optional {loss_pct} : std::nullopt;
      last_report_ = now;
    }

    metrics_snapshot_t snapshot(clock::time_point now) const {
      std::lock_guard lock {mutex_};
      auto sample = data_;
      if (now - last_report_ > std::chrono::seconds(10)) {
        sample.rtt_ms.reset();
        sample.loss_pct.reset();
      }
      return sample;
    }

  private:
    mutable std::mutex mutex_;
    metrics_snapshot_t data_;
    clock::time_point last_report_ {};
  };
}  // namespace stream::session
