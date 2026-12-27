/**
 * @file src/encoder_watchdog.h
 * @brief Notices when the hardware video encoder stops answering.
 *
 * A hung encoder never returns from the call that waits for it, so the thread cannot be recovered
 * and every later stream stays black. The engine is restarted then, but the new process must stay
 * away from the hardware until the Mac restarts: in all observed cases the kernel panicked in
 * dart-ave seconds after a new engine had opened the hung encoder.
 */
#pragma once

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

  /**
   * @brief Record in this file that the encoder hangs until the Mac is restarted.
   * @return Whether to restart the engine. Not if a hang since the last start of the Mac is already
   * recorded or cannot be recorded, as the restart could repeat.
   */
  bool record_hang(const std::filesystem::path &record);

  /// Whether this file records a hang since the last start of the Mac.
  bool hung_since_boot(const std::filesystem::path &record);

  /// Keep this process away from the hardware encoder, see hardware_blocked().
  void block_hardware();

  /// Whether only software encoders may be used, because the hardware hangs until the Mac restarts.
  bool hardware_blocked();
}  // namespace encoder_watchdog
