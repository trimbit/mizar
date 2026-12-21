#include "src/stream_metrics.h"

#include <gtest/gtest.h>

using namespace std::chrono_literals;

TEST(StreamMetrics, IndependentReadersAndUntimedFrames) {
  stream::session::metrics_t metrics;
  auto now = stream::session::metrics_t::clock::now();
  metrics.frame(512, "VideoToolbox", 2000);
  const auto first = metrics.snapshot(now);
  metrics.frame(1024, "VideoToolbox", -1);
  const auto next = metrics.snapshot(now + 1s);
  EXPECT_EQ(first.video_frames, 1);
  EXPECT_EQ(next.video_frames, 2);
  EXPECT_EQ(next.video_bytes, 1536);
  EXPECT_EQ(next.timed_frames, 1);
  EXPECT_EQ(next.encode_us, 2000);
  EXPECT_STREQ(next.encoder, "VideoToolbox");
}

TEST(StreamMetrics, MissingAndExpiredNetworkReportsAreNotZero) {
  stream::session::metrics_t metrics;
  auto now = stream::session::metrics_t::clock::now();
  EXPECT_FALSE(metrics.snapshot(now).loss_pct);
  metrics.network(12.5, 0, now);
  EXPECT_EQ(metrics.snapshot(now + 1s).loss_pct, 0.0);
  EXPECT_EQ(metrics.snapshot(now + 1s).rtt_ms, 12.5);
  EXPECT_FALSE(metrics.snapshot(now + 11s).loss_pct);
  EXPECT_FALSE(metrics.snapshot(now + 11s).rtt_ms);
  metrics.network(0, 120, now + 12s);
  EXPECT_FALSE(metrics.snapshot(now + 12s).rtt_ms);
  EXPECT_FALSE(metrics.snapshot(now + 12s).loss_pct);
}
