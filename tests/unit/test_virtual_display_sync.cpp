/**
 * @file tests/unit/test_virtual_display_sync.cpp
 * @brief Pure/mockable unit tests for the macOS headless virtual display anchor
 *        lifecycle state machine, CoreGraphics reconfiguration synchronization
 *        barrier, capture target guards, and capture quiesce barrier.
 *
 * SAFETY: Never spawns vd_helper or modifies host displays; safe to run on a
 * live headless Mac mini while streaming.
 */
#include "../tests_common.h"

#include <atomic>
#include <chrono>
#include <thread>
#include <vector>

#include <src/platform/macos/virtual_display.h>
#include <src/platform/macos/virtual_display_barrier.h>
#include <src/platform/macos/virtual_display_lifecycle.h>
#include <src/video.h>

namespace {
  using namespace std::chrono_literals;

  vd_lifecycle_env_t make_env(
    bool enabled,
    bool has_physical,
    int standby_sec = MIZAR_VD_DEFAULT_WARM_STANDBY_SECONDS,
    int grace_sec = MIZAR_VD_DEFAULT_PHYSICAL_ATTACH_GRACE_SECONDS
  ) {
    vd_lifecycle_env_t env {};
    env.virtual_display_enabled = enabled;
    env.has_physical_display = has_physical;
    env.warm_standby_seconds = standby_sec;
    env.physical_attach_grace_seconds = grace_sec;
    return env;
  }

  struct fake_barrier_clock_t {
    int64_t now_ms {0};
    std::vector<vd_display_geometry_probe_t> sequence;
    std::size_t idx {0};
    int wait_calls {0};
    int64_t total_waited_ms {0};
  };

  bool fake_probe(uint32_t /*display_id*/, vd_display_geometry_probe_t *out_probe, void *ctx) {
    auto *sim = static_cast<fake_barrier_clock_t *>(ctx);
    if (!sim || sim->sequence.empty()) {
      return false;
    }
    const std::size_t pick = (sim->idx < sim->sequence.size()) ? sim->idx : (sim->sequence.size() - 1);
    *out_probe = sim->sequence[pick];
    if (sim->idx + 1 < sim->sequence.size()) {
      ++sim->idx;
    }
    return true;
  }

  int64_t fake_now_ms(void *ctx) {
    return static_cast<fake_barrier_clock_t *>(ctx)->now_ms;
  }

  void fake_wait_step(int wait_ms, uint64_t /*observed_gen*/, void *ctx) {
    auto *sim = static_cast<fake_barrier_clock_t *>(ctx);
    ++sim->wait_calls;
    sim->now_ms += wait_ms;
    sim->total_waited_ms += wait_ms;
  }
}  // namespace

// ── Physical Display Detection (Headless Classification) ──────────────────

TEST(VirtualDisplayLifecycle, HeadlessDetectionExcludesOwnAndSyntheticDisplays) {
  // Pure headless Mac mini with only Mizar's active virtual display online.
  const vd_display_probe_t only_own[] {
    {.display_id = 9, .vendor_id = MIZAR_VD_VENDOR_ID, .model_id = 0x10000010u, .is_online = true, .is_builtin = false},
  };
  EXPECT_FALSE(vd_has_physical_display(only_own, 1, 9));
  EXPECT_FALSE(vd_has_physical_display(only_own, 1, 0));

  // macOS synthetic headless fallback ('unkn' vendor or 0/0 non-builtin) is NOT a physical display.
  const vd_display_probe_t synthetic[] {
    {.display_id = 1, .vendor_id = MIZAR_VD_MACOS_UNKNOWN_VENDOR_ID, .model_id = 0x717u, .is_online = true, .is_builtin = false},
    {.display_id = 2, .vendor_id = 0u, .model_id = 0u, .is_online = true, .is_builtin = false},
    {.display_id = 3, .vendor_id = 0x10acu, .model_id = 0xa0b0u, .is_online = false, .is_builtin = false},
    {.display_id = 0, .vendor_id = 0x10acu, .model_id = 0xa0b0u, .is_online = true, .is_builtin = false},
  };
  EXPECT_FALSE(vd_has_physical_display(synthetic, 4, 9));
  EXPECT_FALSE(vd_has_physical_display(nullptr, 0, 9));

  // External physical monitor alongside Mizar virtual display -> NOT headless.
  const vd_display_probe_t with_external[] {
    {.display_id = 9, .vendor_id = MIZAR_VD_VENDOR_ID, .model_id = MIZAR_VD_NATIVE_PRODUCT_ID, .is_online = true, .is_builtin = false},
    {.display_id = 2, .vendor_id = 0x1e6du, .model_id = 0x5b09u, .is_online = true, .is_builtin = false},
  };
  EXPECT_TRUE(vd_has_physical_display(with_external, 2, 9));

  // Built-in MacBook panel -> always physical even if vendor/model were 0.
  const vd_display_probe_t with_builtin[] {
    {.display_id = 1, .vendor_id = 0u, .model_id = 0u, .is_online = true, .is_builtin = true},
  };
  EXPECT_TRUE(vd_has_physical_display(with_builtin, 1, 9));
}

// ── Headless Persistent Anchor State Machine ──────────────────────────────

TEST(VirtualDisplayLifecycle, HeadlessKeepsPersistentAnchorAcrossDisconnectAndReconnect) {
  vd_lifecycle_machine_t sm {};
  vd_lifecycle_init(&sm);
  EXPECT_EQ(sm.state, VD_STATE_INACTIVE);

  // First session activates display -> ACTIVE_STREAMING.
  auto tr = vd_lifecycle_step(&sm, VD_EVENT_DISPLAY_ACTIVATED, nullptr);
  EXPECT_EQ(tr.next_state, VD_STATE_ACTIVE_STREAMING);
  EXPECT_EQ(tr.action, VD_ACTION_CANCEL_DESTROY);

  // Disconnect on headless host with virtual_display enabled -> HEADLESS_ANCHOR (no destroy timer).
  const auto headless_enabled = make_env(true, false);
  tr = vd_lifecycle_step(&sm, VD_EVENT_STREAMING_STOPPED, &headless_enabled);
  EXPECT_EQ(tr.prev_state, VD_STATE_ACTIVE_STREAMING);
  EXPECT_EQ(tr.next_state, VD_STATE_HEADLESS_ANCHOR);
  EXPECT_EQ(tr.action, VD_ACTION_KEEP_ANCHOR);
  EXPECT_EQ(tr.delay_seconds, 0);

  // Spurious standby timeout while anchored must be ignored.
  tr = vd_lifecycle_step(&sm, VD_EVENT_STANDBY_TIMEOUT, &headless_enabled);
  EXPECT_EQ(tr.next_state, VD_STATE_HEADLESS_ANCHOR);
  EXPECT_EQ(tr.action, VD_ACTION_NONE);

  // Reconnect reuses anchor in-place -> ACTIVE_STREAMING.
  tr = vd_lifecycle_step(&sm, VD_EVENT_DISPLAY_ACTIVATED, &headless_enabled);
  EXPECT_EQ(tr.prev_state, VD_STATE_HEADLESS_ANCHOR);
  EXPECT_EQ(tr.next_state, VD_STATE_ACTIVE_STREAMING);
  EXPECT_EQ(tr.action, VD_ACTION_CANCEL_DESTROY);

  // Explicit teardown on mizar-core shutdown destroys immediately.
  tr = vd_lifecycle_step(&sm, VD_EVENT_EXPLICIT_DESTROY, &headless_enabled);
  EXPECT_EQ(tr.next_state, VD_STATE_INACTIVE);
  EXPECT_EQ(tr.action, VD_ACTION_DESTROY_NOW);
}

TEST(VirtualDisplayLifecycle, PhysicalHostUsesWarmStandbyAndExpiresCleanly) {
  vd_lifecycle_machine_t sm {};
  vd_lifecycle_init(&sm);

  const auto with_physical = make_env(true, true, 1800, 3);
  (void) vd_lifecycle_step(&sm, VD_EVENT_DISPLAY_ACTIVATED, &with_physical);

  auto tr = vd_lifecycle_step(&sm, VD_EVENT_STREAMING_STOPPED, &with_physical);
  EXPECT_EQ(tr.next_state, VD_STATE_WARM_STANDBY);
  EXPECT_EQ(tr.action, VD_ACTION_SCHEDULE_DESTROY);
  EXPECT_EQ(tr.delay_seconds, 1800);

  // Standby timeout with physical display still attached -> DESTROY_NOW.
  tr = vd_lifecycle_step(&sm, VD_EVENT_STANDBY_TIMEOUT, &with_physical);
  EXPECT_EQ(tr.next_state, VD_STATE_INACTIVE);
  EXPECT_EQ(tr.action, VD_ACTION_DESTROY_NOW);
}

TEST(VirtualDisplayLifecycle, PhysicalAttachAndTransientBounceDuringHeadlessAnchor) {
  vd_lifecycle_machine_t sm {};
  vd_lifecycle_init(&sm);

  const auto headless_env = make_env(true, false, 1800, 3);
  const auto physical_env = make_env(true, true, 1800, 3);

  (void) vd_lifecycle_step(&sm, VD_EVENT_DISPLAY_ACTIVATED, &headless_env);
  (void) vd_lifecycle_step(&sm, VD_EVENT_STREAMING_STOPPED, &headless_env);
  ASSERT_EQ(sm.state, VD_STATE_HEADLESS_ANCHOR);

  // Physical monitor hot-plugged while idle -> grace period in WARM_STANDBY.
  auto tr = vd_lifecycle_step(&sm, VD_EVENT_TOPOLOGY_CHANGED, &physical_env);
  EXPECT_EQ(tr.next_state, VD_STATE_WARM_STANDBY);
  EXPECT_EQ(tr.action, VD_ACTION_SCHEDULE_DESTROY);
  EXPECT_EQ(tr.delay_seconds, 3);

  // Transient bounce: physical monitor vanishes before grace expires -> back to HEADLESS_ANCHOR!
  tr = vd_lifecycle_step(&sm, VD_EVENT_TOPOLOGY_CHANGED, &headless_env);
  EXPECT_EQ(tr.next_state, VD_STATE_HEADLESS_ANCHOR);
  EXPECT_EQ(tr.action, VD_ACTION_KEEP_ANCHOR);

  // Stable physical attach + grace expiry -> clean teardown.
  tr = vd_lifecycle_step(&sm, VD_EVENT_TOPOLOGY_CHANGED, &physical_env);
  EXPECT_EQ(tr.next_state, VD_STATE_WARM_STANDBY);
  tr = vd_lifecycle_step(&sm, VD_EVENT_STANDBY_TIMEOUT, &physical_env);
  EXPECT_EQ(tr.next_state, VD_STATE_INACTIVE);
  EXPECT_EQ(tr.action, VD_ACTION_DESTROY_NOW);
}

TEST(VirtualDisplayLifecycle, StandbyTimeoutPromotesToAnchorIfPhysicalUnpluggedBeforeExpiry) {
  vd_lifecycle_machine_t sm {};
  vd_lifecycle_init(&sm);

  const auto physical_env = make_env(true, true, 1800, 3);
  const auto headless_env = make_env(true, false, 1800, 3);

  (void) vd_lifecycle_step(&sm, VD_EVENT_DISPLAY_ACTIVATED, &physical_env);
  (void) vd_lifecycle_step(&sm, VD_EVENT_STREAMING_STOPPED, &physical_env);
  ASSERT_EQ(sm.state, VD_STATE_WARM_STANDBY);

  // Physical display was unplugged right before timeout ran -> keep alive as anchor instead of leaving 0 displays.
  const auto tr = vd_lifecycle_step(&sm, VD_EVENT_STANDBY_TIMEOUT, &headless_env);
  EXPECT_EQ(tr.next_state, VD_STATE_HEADLESS_ANCHOR);
  EXPECT_EQ(tr.action, VD_ACTION_KEEP_ANCHOR);
}

TEST(VirtualDisplayLifecycle, PolicyDisabledTearsDownIdleAnchorButNeverInterruptsActiveStream) {
  vd_lifecycle_machine_t sm {};
  vd_lifecycle_init(&sm);

  const auto headless_enabled = make_env(true, false);
  const auto headless_disabled = make_env(false, false);

  // 1. Disabling policy while streaming must NOT destroy mid-stream; destroy on disconnect.
  (void) vd_lifecycle_step(&sm, VD_EVENT_DISPLAY_ACTIVATED, &headless_enabled);
  auto tr = vd_lifecycle_step(&sm, VD_EVENT_POLICY_CHANGED, &headless_disabled);
  EXPECT_EQ(tr.next_state, VD_STATE_ACTIVE_STREAMING);
  EXPECT_EQ(tr.action, VD_ACTION_NONE);

  tr = vd_lifecycle_step(&sm, VD_EVENT_STREAMING_STOPPED, &headless_disabled);
  EXPECT_EQ(tr.next_state, VD_STATE_INACTIVE);
  EXPECT_EQ(tr.action, VD_ACTION_DESTROY_NOW);

  // 2. Disabling policy while idle in HEADLESS_ANCHOR tears down immediately.
  (void) vd_lifecycle_step(&sm, VD_EVENT_DISPLAY_ACTIVATED, &headless_enabled);
  (void) vd_lifecycle_step(&sm, VD_EVENT_STREAMING_STOPPED, &headless_enabled);
  ASSERT_EQ(sm.state, VD_STATE_HEADLESS_ANCHOR);

  tr = vd_lifecycle_step(&sm, VD_EVENT_POLICY_CHANGED, &headless_disabled);
  EXPECT_EQ(tr.next_state, VD_STATE_INACTIVE);
  EXPECT_EQ(tr.action, VD_ACTION_DESTROY_NOW);

  // 3. Unexpected helper exit cleans up dead helper state cleanly.
  (void) vd_lifecycle_step(&sm, VD_EVENT_DISPLAY_ACTIVATED, &headless_enabled);
  (void) vd_lifecycle_step(&sm, VD_EVENT_STREAMING_STOPPED, &headless_enabled);
  tr = vd_lifecycle_step(&sm, VD_EVENT_HELPER_EXITED, &headless_enabled);
  EXPECT_EQ(tr.next_state, VD_STATE_INACTIVE);
  EXPECT_EQ(tr.action, VD_ACTION_CLEANUP_DEAD_HELPER);
}

// ── Display Reconfiguration Synchronization Barrier ───────────────────────

TEST(VirtualDisplayBarrier, CaptureTargetGuardRejectsZeroDisplayZeroRectOfflineAndActiveFence) {
  vd_capture_target_check_t valid {
    .display_id = 9,
    .is_online = true,
    .bounds_width = 1280,
    .bounds_height = 720,
    .target_width = 2560,
    .target_height = 1440,
    .reconfig_barrier_active = false,
  };
  EXPECT_TRUE(vd_capture_target_is_valid(&valid));

  auto bad = valid;
  bad.display_id = 0;
  EXPECT_FALSE(vd_capture_target_is_valid(&bad));

  bad = valid;
  bad.is_online = false;
  EXPECT_FALSE(vd_capture_target_is_valid(&bad));

  bad = valid;
  bad.bounds_width = 0;
  EXPECT_FALSE(vd_capture_target_is_valid(&bad));

  bad = valid;
  bad.bounds_height = -1;
  EXPECT_FALSE(vd_capture_target_is_valid(&bad));

  bad = valid;
  bad.target_width = 0;
  EXPECT_FALSE(vd_capture_target_is_valid(&bad));

  bad = valid;
  bad.reconfig_barrier_active = true;
  EXPECT_FALSE(vd_capture_target_is_valid(&bad));

  EXPECT_FALSE(vd_capture_target_is_valid(nullptr));
  EXPECT_FALSE(virtual_display_wait_for_barrier(0, 50));
}

TEST(VirtualDisplayBarrier, WaitsOutBeginReconfigAndStaleBoundsUntilNewGeometryConfirmed) {
  fake_barrier_clock_t sim {};
  // Poll 0: WindowServer mid-reconfig (BeginConfiguration active) with old landscape bounds.
  // Poll 1: Reconfig cleared, but zero/empty bounds transiently reported.
  // Poll 2: Old bounds still visible (1280x720 instead of portrait 585x1195).
  // Poll 3: New portrait bounds online + CG completion event arrived!
  sim.sequence = {
    {.display_id = 9, .is_online = true, .in_active_list = true, .has_bounds = true, .bounds_width = 1280, .bounds_height = 720, .has_mode = false, .reconfig_in_progress = true, .reconfig_in_progress_ms = 10, .reconfig_completed_gen = 5},
    {.display_id = 9, .is_online = true, .in_active_list = true, .has_bounds = false, .bounds_width = 0, .bounds_height = 0, .has_mode = false, .reconfig_in_progress = false, .reconfig_completed_gen = 5},
    {.display_id = 9, .is_online = true, .in_active_list = true, .has_bounds = true, .bounds_width = 1280, .bounds_height = 720, .has_mode = false, .reconfig_in_progress = false, .reconfig_completed_gen = 5},
    {.display_id = 9, .is_online = true, .in_active_list = true, .has_bounds = true, .bounds_width = 585, .bounds_height = 1195, .has_mode = false, .reconfig_in_progress = false, .reconfig_completed_gen = 6},
  };

  const vd_barrier_expectation_t expect {
    .display_id = 9,
    .expected_logical_width = 585,
    .expected_logical_height = 1195,
    .expected_backing_width = 1170,
    .expected_backing_height = 2390,
    .min_reconfig_gen = 5,
    .require_geometry_match = true,
    .require_reconfig_event = false,
    .event_grace_ms = 150,
  };

  const auto res = vd_barrier_wait_with_hooks(&expect, 1000, 15, fake_probe, fake_now_ms, fake_wait_step, &sim);
  EXPECT_EQ(res.status, VD_BARRIER_CONFIRMED_EVENT);
  EXPECT_TRUE(vd_barrier_status_is_confirmed(res.status));
  EXPECT_EQ(res.polls, 4);
  EXPECT_EQ(sim.wait_calls, 3);
  EXPECT_EQ(res.elapsed_ms, 45);
}

TEST(VirtualDisplayBarrier, RejectsStaleBackingPixelsWhenModeIsAvailable) {
  // Logical bounds match 1280x720, but CGDisplayCopyDisplayMode still shows LoDPI 1280x720
  // instead of expected 2x backing 2560x1440 until the final poll.
  fake_barrier_clock_t sim {};
  sim.sequence = {
    {.display_id = 9, .is_online = true, .in_active_list = true, .has_bounds = true, .bounds_width = 1280, .bounds_height = 720, .has_mode = true, .mode_logical_width = 1280, .mode_logical_height = 720, .mode_pixel_width = 1280, .mode_pixel_height = 720, .reconfig_in_progress = false, .reconfig_completed_gen = 2},
    {.display_id = 9, .is_online = true, .in_active_list = true, .has_bounds = true, .bounds_width = 1280, .bounds_height = 720, .has_mode = true, .mode_logical_width = 1280, .mode_logical_height = 720, .mode_pixel_width = 2560, .mode_pixel_height = 1440, .reconfig_in_progress = false, .reconfig_completed_gen = 2},
  };

  const vd_barrier_expectation_t expect {
    .display_id = 9,
    .expected_logical_width = 1280,
    .expected_logical_height = 720,
    .expected_backing_width = 2560,
    .expected_backing_height = 1440,
    .min_reconfig_gen = 2,
    .require_geometry_match = true,
    .require_reconfig_event = false,
    .event_grace_ms = 150,
  };

  const auto res = vd_barrier_wait_with_hooks(&expect, 500, 15, fake_probe, fake_now_ms, fake_wait_step, &sim);
  EXPECT_EQ(res.status, VD_BARRIER_CONFIRMED_GEOMETRY);
  EXPECT_EQ(res.polls, 2);
}

TEST(VirtualDisplayBarrier, SameSizeModeChangeSettlesGracefullyWithoutCallbackAndEnforcesTimeout) {
  // Case 1: Same-size change (e.g. 60Hz -> 120Hz) where CG callback does not fire settles after grace window.
  fake_barrier_clock_t settle_sim {};
  settle_sim.sequence = {
    {.display_id = 9, .is_online = true, .in_active_list = true, .has_bounds = true, .bounds_width = 1920, .bounds_height = 1080, .has_mode = false, .reconfig_in_progress = false, .reconfig_completed_gen = 10},
  };
  const vd_barrier_expectation_t same_size_expect {
    .display_id = 9,
    .expected_logical_width = 1920,
    .expected_logical_height = 1080,
    .expected_backing_width = 1920,
    .expected_backing_height = 1080,
    .min_reconfig_gen = 10,
    .require_geometry_match = true,
    .require_reconfig_event = true,
    .event_grace_ms = 60,
  };
  const auto settled = vd_barrier_wait_with_hooks(&same_size_expect, 500, 20, fake_probe, fake_now_ms, fake_wait_step, &settle_sim);
  EXPECT_EQ(settled.status, VD_BARRIER_CONFIRMED_SETTLED);
  EXPECT_EQ(settled.elapsed_ms, 60);

  // Case 2: Display never comes online -> bounded timeout (never spins past timeout_ms).
  fake_barrier_clock_t timeout_sim {};
  timeout_sim.sequence = {
    {.display_id = 9, .is_online = false, .in_active_list = false, .has_bounds = false, .reconfig_in_progress = false, .reconfig_completed_gen = 0},
  };
  const auto timed_out = vd_barrier_wait_with_hooks(&same_size_expect, 100, 25, fake_probe, fake_now_ms, fake_wait_step, &timeout_sim);
  EXPECT_EQ(timed_out.status, VD_BARRIER_TIMED_OUT);
  EXPECT_FALSE(vd_barrier_status_is_confirmed(timed_out.status));
  EXPECT_EQ(timed_out.elapsed_ms, 100);

  // Case 3: display_id == 0 is rejected immediately with zero polls.
  auto zero_expect = same_size_expect;
  zero_expect.display_id = 0;
  const auto invalid = vd_barrier_wait_with_hooks(&zero_expect, 100, 25, fake_probe, fake_now_ms, fake_wait_step, &timeout_sim);
  EXPECT_EQ(invalid.status, VD_BARRIER_INVALID_DISPLAY);
  EXPECT_EQ(invalid.polls, 0);
}

TEST(VirtualDisplayBarrier, StaleBeginFlagDoesNotWedgeBarrierForever) {
  vd_display_geometry_probe_t probe {
    .display_id = 9,
    .is_online = true,
    .in_active_list = true,
    .has_bounds = true,
    .bounds_width = 1920,
    .bounds_height = 1080,
    .has_mode = false,
    .reconfig_in_progress = true,
    .reconfig_in_progress_ms = MIZAR_VD_BARRIER_STALE_BEGIN_MS - 1,
    .reconfig_completed_gen = 1,
  };
  const vd_barrier_expectation_t expect {
    .display_id = 9,
    .expected_logical_width = 1920,
    .expected_logical_height = 1080,
    .expected_backing_width = 1920,
    .expected_backing_height = 1080,
    .min_reconfig_gen = 0,
    .require_geometry_match = true,
    .require_reconfig_event = false,
    .event_grace_ms = 150,
  };
  EXPECT_EQ(vd_barrier_probe_evaluate(&probe, &expect, 10), VD_BARRIER_PENDING);

  probe.reconfig_in_progress_ms = MIZAR_VD_BARRIER_STALE_BEGIN_MS;
  EXPECT_EQ(vd_barrier_probe_evaluate(&probe, &expect, 500), VD_BARRIER_CONFIRMED_EVENT);
}

// ── Capture Quiesce Barrier (Multi-Threaded Synchronization) ──────────────

TEST(VirtualDisplayBarrier, CaptureQuiesceBarrierParksCaptureBeforeApplyAndResumesAfter) {
  video::capture_quiesce_barrier_t barrier;

  // When capture is inactive, begin_reconfig returns immediately without blocking.
  EXPECT_TRUE(barrier.begin_reconfig(100ms));
  EXPECT_TRUE(barrier.is_reconfig_in_flight());
  barrier.end_reconfig();
  EXPECT_FALSE(barrier.is_reconfig_in_flight());

  // Multi-threaded quiesce -> park -> apply -> release sequence.
  std::atomic<bool> wake_called {false};
  std::atomic<bool> capture_running {true};
  std::atomic<bool> resumed_after_end {false};
  std::atomic<bool> applied_while_parked {false};

  barrier.set_capture_active(true);
  barrier.add_wake_callback([&]() {
    wake_called.store(true, std::memory_order_release);
  });

  std::thread fake_capture([&]() {
    // Wait until wake callback fires (simulating SCStream pauseCaptureCallbacks waking capture()).
    while (!wake_called.load(std::memory_order_acquire) && capture_running.load(std::memory_order_acquire)) {
      std::this_thread::sleep_for(1ms);
    }
    const bool done = barrier.park_until_reconfig_done(2000ms, [&]() {
      return capture_running.load(std::memory_order_acquire);
    });
    resumed_after_end.store(done && !barrier.is_reconfig_in_flight(), std::memory_order_release);
    barrier.set_capture_active(false);
  });

  ASSERT_TRUE(barrier.begin_reconfig(1000ms));
  EXPECT_TRUE(wake_called.load(std::memory_order_acquire));
  EXPECT_TRUE(barrier.is_capture_parked());
  EXPECT_FALSE(resumed_after_end.load(std::memory_order_acquire));

  // Simulate vd_helper apply + CG confirmation while capture is parked.
  std::this_thread::sleep_for(15ms);
  applied_while_parked.store(barrier.is_capture_parked(), std::memory_order_release);
  barrier.end_reconfig();

  fake_capture.join();
  EXPECT_TRUE(applied_while_parked.load(std::memory_order_acquire));
  EXPECT_TRUE(resumed_after_end.load(std::memory_order_acquire));
  EXPECT_FALSE(barrier.is_capture_parked());
}

TEST(VirtualDisplayBarrier, CaptureQuiesceBarrierWaitsForEveryCapture) {
  video::capture_quiesce_barrier_t barrier;
  std::atomic<int> woken {0};
  std::atomic<bool> second_may_park {false};
  barrier.set_capture_active(true);
  barrier.set_capture_active(true);
  barrier.add_wake_callback([&]() {
    ++woken;
  });
  const int second = barrier.add_wake_callback([&]() {
    ++woken;
  });

  const auto capture = [&](bool wait) {
    while (woken < 2 || (wait && !second_may_park)) {
      std::this_thread::sleep_for(1ms);
    }
    barrier.park_until_reconfig_done(5000ms, {});
    barrier.set_capture_active(false);
  };
  std::thread first_capture(capture, false);
  std::thread second_capture(capture, true);

  // One parked capture is not enough.
  EXPECT_FALSE(barrier.begin_reconfig(50ms));
  EXPECT_FALSE(barrier.is_capture_parked());
  second_may_park = true;
  EXPECT_TRUE(barrier.begin_reconfig(4000ms));
  EXPECT_TRUE(barrier.is_capture_parked());
  barrier.end_reconfig();
  barrier.end_reconfig();
  first_capture.join();
  second_capture.join();

  barrier.remove_wake_callback(second);
  const int before = woken;
  EXPECT_TRUE(barrier.begin_reconfig(100ms));
  EXPECT_EQ(woken, before + 1);
  barrier.end_reconfig();
}

TEST(VirtualDisplayBarrier, CaptureQuiesceBarrierEnforcesBoundedTimeoutIfCaptureNeverParks) {
  video::capture_quiesce_barrier_t barrier;
  barrier.set_capture_active(true);

  const auto start = std::chrono::steady_clock::now();
  const bool parked = barrier.begin_reconfig(40ms);
  const auto elapsed = std::chrono::duration_cast<std::chrono::milliseconds>(
    std::chrono::steady_clock::now() - start
  );
  EXPECT_FALSE(parked);
  EXPECT_GE(elapsed.count(), 30);
  EXPECT_LT(elapsed.count(), 400);

  barrier.end_reconfig();
  barrier.set_capture_active(false);
}
