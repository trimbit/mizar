/**
 * @file tests/unit/test_login_rate_limiter.cpp
 * @brief Test src/login_rate_limiter.h.
 */
#include "../tests_common.h"

#include <src/login_rate_limiter.h>

using namespace std::chrono_literals;

TEST(LoginRateLimiterTest, WaitsDoubleUpToFifteenMinutes) {
  login_rate_limiter_t limiter;
  auto now = login_rate_limiter_t::clock::time_point {} + 100h;
  for (int i = 0; i < 9; ++i) {
    limiter.record_failure("192.0.2.1", now);
    EXPECT_EQ(limiter.retry_after("192.0.2.1", now), 0s);
  }
  for (const auto wait : {60s, 120s, 240s, 480s, 900s, 900s, 900s, 900s, 900s, 900s, 900s}) {
    limiter.record_failure("192.0.2.1", now);
    EXPECT_EQ(limiter.retry_after("192.0.2.1", now), wait);
    EXPECT_EQ(limiter.retry_after("192.0.2.2", now), 0s);
    now += wait;
    EXPECT_EQ(limiter.retry_after("192.0.2.1", now), 0s);
  }
}

TEST(LoginRateLimiterTest, SuccessOrAQuietDayClearsTheCount) {
  login_rate_limiter_t limiter;
  auto now = login_rate_limiter_t::clock::time_point {} + 100h;
  const auto fail_ten_times = [&]() {
    for (int i = 0; i < 10; ++i) {
      limiter.record_failure("192.0.2.1", now);
    }
  };
  fail_ten_times();
  limiter.record_success("192.0.2.1");
  EXPECT_EQ(limiter.retry_after("192.0.2.1", now), 0s);
  fail_ten_times();
  now += 24h;
  limiter.record_failure("192.0.2.1", now);
  EXPECT_EQ(limiter.retry_after("192.0.2.1", now), 0s);
}

TEST(LoginRateLimiterTest, ForgetsTheOldestAddressWhenFull) {
  login_rate_limiter_t limiter;
  auto now = login_rate_limiter_t::clock::time_point {} + 100h;
  for (int i = 0; i < 10; ++i) {
    limiter.record_failure("192.0.2.1", now);
  }
  for (std::size_t i = 0; i < login_rate_limiter_t::max_tracked; ++i) {
    now += 1ms;
    limiter.record_failure(std::format("198.51.{}.{}", i / 250, i % 250), now);
  }
  EXPECT_EQ(limiter.retry_after("192.0.2.1", now), 0s);
}
