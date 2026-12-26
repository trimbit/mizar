/**
 * @file src/encoder_watchdog.cpp
 * @brief Notices when the hardware video encoder stops answering.
 */
#include "encoder_watchdog.h"

#include <atomic>
#include <condition_variable>
#include <fstream>
#include <mutex>
#include <thread>

#include <sys/sysctl.h>
#include <sys/time.h>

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

  bool restart_allowed(time_point_t last_restart, time_point_t mac_started, time_point_t now) {
    return last_restart < mac_started || last_restart > now || now - last_restart > 1h;
  }

  bool claim_restart(const std::filesystem::path &record) {
    const auto now = std::chrono::system_clock::now();
    timeval boot {};
    std::size_t size = sizeof(boot);
    sysctlbyname("kern.boottime", &boot, &size, nullptr, 0);

    std::int64_t last = 0;
    std::ifstream {record} >> last;
    if (last > 0 && !restart_allowed(time_point_t {std::chrono::seconds {last}}, std::chrono::system_clock::from_time_t(boot.tv_sec), now)) {
      return false;
    }
    std::ofstream out {record, std::ios::trunc};
    out << std::chrono::duration_cast<std::chrono::seconds>(now.time_since_epoch()).count() << '\n';
    out.close();
    return !out.fail();
  }
}  // namespace encoder_watchdog
