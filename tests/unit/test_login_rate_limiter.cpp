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

TEST(LoginRateLimiterTest, OneIpv6NetworkSharesACount) {
  using limiter = login_rate_limiter_t;
  EXPECT_EQ(limiter::group("2001:db8:1:2:aaaa::1"), limiter::group("2001:db8:1:2:bbbb::2"));
  EXPECT_NE(limiter::group("2001:db8:1:2::1"), limiter::group("2001:db8:1:3::1"));
  // Every device on a LAN shares the link-local prefix.
  EXPECT_NE(limiter::group("fe80::1"), limiter::group("fe80::2"));
  for (const char *address : {"192.0.2.1", "::1", "::ffff:192.0.2.1", "not an address"}) {
    EXPECT_EQ(limiter::group(address), address);
  }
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
