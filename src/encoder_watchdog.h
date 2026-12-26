/**
 * @file src/encoder_watchdog.h
 * @brief Notices when the hardware video encoder stops answering.
 *
 * A hung encoder never returns from the call that waits for it, so the thread cannot be recovered
 * and every later stream stays black. Only a new process can use the encoder again.
 */
#pragma once

#include <chrono>
#include <cstdint>
#include <filesystem>
#include <functional>
#include <map>

namespace encoder_watchdog {
  /**
   * @brief The encoder calls in progress.
   *
   * Time is counted in ticks of the watchdog thread. They stop while the Mac sleeps, so a call that
   * was interrupted by sleep does not look hung after waking up.
   */
  class calls_t {
  public:
    std::uint64_t begin();
    void end(std::uint64_t id);

    /// Count one tick. Returns true when a call has been in progress for this many ticks.
    bool tick(int limit);

    [[nodiscard]] bool empty() const {
      return calls_.empty();
    }

  private:
    std::uint64_t next_id_ {1};
    std::map<std::uint64_t, int> calls_;
  };

  /// Marks a call into the encoder that has to return within a few seconds.
  class call_guard_t {
  public:
    call_guard_t();
    ~call_guard_t();
    call_guard_t(const call_guard_t &) = delete;
    call_guard_t &operator=(const call_guard_t &) = delete;

  private:
    std::uint64_t id_;
  };

  /// Called once, on the watchdog thread, after the encoder has stopped answering.
  void set_handler(std::function<void()> handler);

  /// Whether the encoder has stopped answering in this process. New streams would stay black.
  bool failed();

  using time_point_t = std::chrono::system_clock::time_point;

  /**
   * @brief Whether restarting the engine is worth another try.
   *
   * One restart is tried. If the encoder hangs again within an hour, only a restart of the Mac helps.
   */
  bool restart_allowed(time_point_t last_restart, time_point_t mac_started, time_point_t now);

  /**
   * @brief Record a restart in this file if one is allowed.
   * @return Whether to restart. A restart that cannot be recorded is not allowed, as it could repeat.
   */
  bool claim_restart(const std::filesystem::path &record);
}  // namespace encoder_watchdog
