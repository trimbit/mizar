/**
 * @file tests/unit/test_encoder_watchdog.cpp
 * @brief Tests for noticing a hung video encoder.
 */
#include "../tests_common.h"

#include <src/encoder_watchdog.h>

#include <filesystem>
#include <fstream>
#include <thread>

#include <unistd.h>

using namespace std::literals;

TEST(EncoderWatchdog, OnlyACallThatNeverReturnsCounts) {
  encoder_watchdog::calls_t calls;
  // Many short calls keep the encoder busy, but each one returns.
  for (int i = 0; i < 100; ++i) {
    const auto id = calls.begin();
    EXPECT_FALSE(calls.tick(3));
    calls.end(id);
  }
  EXPECT_TRUE(calls.empty());

  calls.begin();
  const auto returns = calls.begin();
  EXPECT_FALSE(calls.tick(3));
  calls.end(returns);
  EXPECT_FALSE(calls.tick(3));
  EXPECT_TRUE(calls.tick(3));
}

TEST(EncoderWatchdog, RestartsOnceUntilTheMacRestarts) {
  const auto record = std::filesystem::temp_directory_path() / ("mizar-encoder-hung-" + std::to_string(getpid()));
  std::filesystem::remove(record);
  EXPECT_FALSE(encoder_watchdog::hung_since_boot(record));
  EXPECT_TRUE(encoder_watchdog::record_hang(record));
  EXPECT_TRUE(encoder_watchdog::hung_since_boot(record));
  EXPECT_FALSE(encoder_watchdog::record_hang(record));

  // Recorded before the Mac was restarted.
  std::ofstream {record} << "00000000-0000-0000-0000-000000000000\n";
  EXPECT_FALSE(encoder_watchdog::hung_since_boot(record));
  EXPECT_TRUE(encoder_watchdog::record_hang(record));
  std::filesystem::remove(record);

  // Without a record it could restart over and over.
  EXPECT_FALSE(encoder_watchdog::record_hang(record / "missing" / "file"));
}

TEST(EncoderWatchdogDeathTest, AHungCallEndsTheProcessThroughTheHandler) {
  GTEST_FLAG_SET(death_test_style, "threadsafe");
  EXPECT_EXIT(
    {
      encoder_watchdog::set_handler([]() {
        _exit(encoder_watchdog::failed() ? 87 : 1);
      });
      const encoder_watchdog::call_guard_t hung;
      std::this_thread::sleep_for(20s);
      _exit(2);
    },
    testing::ExitedWithCode(87),
    ""
  );
}
