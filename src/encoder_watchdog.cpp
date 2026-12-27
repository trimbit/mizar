/**
 * @file src/encoder_watchdog.cpp
 * @brief Notices when the hardware video encoder stops answering.
 */
#include "encoder_watchdog.h"

#include <atomic>
#include <condition_variable>
#include <fstream>
#include <mutex>
#include <string>
#include <thread>

#include <sys/sysctl.h>

#include "logging.h"
#include "platform/common.h"

using namespace std::literals;

namespace encoder_watchdog {
  namespace {
    constexpr auto tick_interval = 500ms;
    // The longest normal call finishes the frames in flight and takes well under a second.
    constexpr int hung_ticks = 10;
    constexpr int idle_ticks = 20;

    struct state_t {
      std::mutex mutex;
      std::condition_variable wake;
      calls_t calls;
      std::function<void()> handler;
      bool started = false;
      bool sleeping = false;
    };

    // Never destroyed, because the thread and hung calls outlive main().
    state_t &state() {
      static auto *instance = new state_t;
      return *instance;
    }

    std::atomic<bool> encoder_failed {false};
    std::atomic<bool> hardware_is_blocked {false};

    /// Changes with every start of the Mac.
    std::string boot_session() {
      char id[64] {};
      std::size_t size = sizeof(id) - 1;
      return sysctlbyname("kern.bootsessionuuid", id, &size, nullptr, 0) == 0 ? id : std::string {};
    }

    void watch() {
      platf::set_thread_name("encoder::watchdog");
      auto &s = state();
      int idle = 0;
      std::unique_lock lock {s.mutex};
      while (true) {
        lock.unlock();
        std::this_thread::sleep_for(tick_interval);
        lock.lock();
        if (s.calls.tick(hung_ticks)) {
          break;
        }
        idle = s.calls.empty() ? idle + 1 : 0;
        if (idle >= idle_ticks) {
          s.sleeping = true;
          s.wake.wait(lock, [&s]() {
            return !s.calls.empty();
          });
          s.sleeping = false;
          idle = 0;
        }
      }
      encoder_failed.store(true, std::memory_order_release);
      const auto handler = s.handler;
      lock.unlock();
      BOOST_LOG(error) << "The hardware video encoder has not answered for 5 seconds"sv;
      if (handler) {
        handler();
      }
    }
  }  // namespace

  std::uint64_t calls_t::begin() {
    const auto id = next_id_++;
    calls_.emplace(id, 0);
    return id;
  }

  void calls_t::end(std::uint64_t id) {
    calls_.erase(id);
  }

  bool calls_t::tick(int limit) {
    bool hung = false;
    for (auto &[_, ticks] : calls_) {
      hung |= ++ticks >= limit;
    }
    return hung;
  }

  call_guard_t::call_guard_t() {
    auto &s = state();
    std::lock_guard lock {s.mutex};
    id_ = s.calls.begin();
    if (!s.started) {
      s.started = true;
      std::thread {watch}.detach();
    } else if (s.sleeping) {
      s.wake.notify_one();
    }
  }

  call_guard_t::~call_guard_t() {
    auto &s = state();
    std::lock_guard lock {s.mutex};
    s.calls.end(id_);
  }

  void set_handler(std::function<void()> handler) {
    auto &s = state();
    std::lock_guard lock {s.mutex};
    s.handler = std::move(handler);
  }

  bool failed() {
    return encoder_failed.load(std::memory_order_acquire);
  }

  bool record_hang(const std::filesystem::path &record) {
    const auto session = boot_session();
    if (session.empty() || hung_since_boot(record)) {
      return false;
    }
    std::ofstream out {record, std::ios::trunc};
    out << session << '\n';
    out.close();
    return !out.fail();
  }

  bool hung_since_boot(const std::filesystem::path &record) {
    std::string recorded;
    std::ifstream {record} >> recorded;
    return !recorded.empty() && recorded == boot_session();
  }

  void block_hardware() {
    hardware_is_blocked.store(true, std::memory_order_release);
  }

  bool hardware_blocked() {
    return hardware_is_blocked.load(std::memory_order_acquire);
  }
}  // namespace encoder_watchdog
