/**
 * @file tests/unit/test_display_device.cpp
 * @brief Test src/display_device.*.
 */
#include "../tests_common.h"

#include <src/config.h>
#include <src/display_device.h>
#include <src/platform/common.h>
#include <src/rtsp.h>
#include <src/video.h>

TEST(DisplayDeviceTests, MapOutputNamePassthrough) {
  EXPECT_EQ(display_device::map_output_name(""), "");
  EXPECT_EQ(display_device::map_output_name("0"), "0");
  EXPECT_EQ(display_device::map_output_name("69733248"), "69733248");
}

TEST(DisplayDeviceTests, EnumerateDevicesReturnsEmpty) {
  const auto devices = display_device::enumerate_devices();
  EXPECT_TRUE(devices.empty());
}

TEST(DisplayDeviceTests, ResetPersistenceReturnsTrue) {
  EXPECT_TRUE(display_device::reset_persistence());
}

TEST(DisplayDeviceTests, InitReturnsValidGuard) {
  config::video_t video_config {};
  auto guard = display_device::init("", video_config);
  ASSERT_NE(guard, nullptr);
  EXPECT_NO_THROW(guard.reset());
}

TEST(DisplayDeviceTests, ConfigureAndRevertAreSafeNoOps) {
  config::video_t video_config {};
  rtsp_stream::launch_session_t session {};
  EXPECT_NO_THROW(display_device::configure_display(video_config, session));
  EXPECT_NO_THROW(display_device::revert_configuration());
}

TEST(DisplayDeviceTests, CreateVirtualDisplayDisabledOrInvalidInput) {
  config::video_t video_config {};
  video_config.virtual_display = "disabled";
  rtsp_stream::launch_session_t session {};
  session.width = 1920;
  session.height = 1080;
  session.fps = 60;
  EXPECT_NO_THROW(display_device::create_virtual_display(video_config, session));

  video_config.virtual_display = "enabled";
  session.width = 0;
  session.height = 1080;
  session.fps = 60;
  EXPECT_NO_THROW(display_device::create_virtual_display(video_config, session));
}

TEST(DisplayDeviceTests, ResizeVirtualDisplayRejectsDisabledOrInvalidParams) {
  config::video_t video_config {};
  video_config.virtual_display = "disabled";
  EXPECT_FALSE(display_device::resize_virtual_display(video_config, 1920, 1080, 60, 1.0, false));

  video_config.virtual_display = "enabled";
  EXPECT_FALSE(display_device::resize_virtual_display(video_config, 0, 1080, 60, 1.0, false));
  EXPECT_FALSE(display_device::resize_virtual_display(video_config, 1920, 0, 60, 1.0, false));
  EXPECT_FALSE(display_device::resize_virtual_display(video_config, 1920, 1080, 0, 1.0, false));
  // No active virtual display created in unit tests, so resize must return false cleanly.
  EXPECT_FALSE(display_device::resize_virtual_display(video_config, 1920, 1080, 60, 2.0, false));
}

TEST(DisplayDeviceTests, ShouldUseVirtualDisplayRespectsPrecedence) {
  config::video_t video_config {};
  rtsp_stream::launch_session_t session {};

  // Host default virtual display enabled with no output_name -> true.
  video_config.virtual_display = "enabled";
  video_config.output_name = "";
  EXPECT_TRUE(display_device::should_use_virtual_display(video_config, session));

  // Host default explicit physical output_name suppresses virtual display creation.
  video_config.output_name = "69733248";
  EXPECT_FALSE(display_device::should_use_virtual_display(video_config, session));

  // Explicit per-session use_vdd=true overrides host physical output_name and virtual_display=disabled.
  video_config.virtual_display = "disabled";
  session.use_vdd = true;
  EXPECT_TRUE(display_device::should_use_virtual_display(video_config, session));

  // Explicit per-session use_vdd=false overrides host virtual_display=enabled.
  video_config.virtual_display = "enabled";
  video_config.output_name = "";
  session.use_vdd = false;
  EXPECT_FALSE(display_device::should_use_virtual_display(video_config, session));

  // Explicit per-session display_name without use_vdd targets that display instead of virtual display.
  session.use_vdd = std::nullopt;
  session.display_name = "69733248";
  EXPECT_FALSE(display_device::should_use_virtual_display(video_config, session));
}

TEST(DisplayDeviceTests, ResolveInitialDisplayOutputHandlesAutoAndOverrides) {
  video::config_t cfg {};

  // Follow host default: active virtual display wins when host output_name is empty.
  EXPECT_EQ(video::resolve_initial_display_output(cfg, "", 99u), "99");

  // Follow host default: explicit host output_name wins over stale virtual display ID.
  EXPECT_EQ(video::resolve_initial_display_output(cfg, "1", 99u), "1");

  // Explicit per-session useVdd=true targets virtual display even when host output_name is set.
  cfg.useVdd = true;
  EXPECT_EQ(video::resolve_initial_display_output(cfg, "1", 99u), "99");

  // Explicit per-session useVdd=false + empty outputName targets primary physical display (empty string).
  cfg.useVdd = false;
  cfg.outputName = "";
  EXPECT_EQ(video::resolve_initial_display_output(cfg, "1", 99u), "");

  // Explicit per-session useVdd=false + specific outputName targets that physical display.
  cfg.outputName = "2";
  EXPECT_EQ(video::resolve_initial_display_output(cfg, "1", 99u), "2");
}

TEST(DisplayDeviceTests, EnumerateDisplaysProvidesReadableFriendlyNames) {
  const auto displays = platf::enumerate_displays(platf::mem_type_e::unknown);
  for (const auto &d : displays) {
    EXPECT_FALSE(d.display_name.empty());
    EXPECT_FALSE(d.friendly_name.empty());
    EXPECT_NE(d.friendly_name, "Unknown Display");
    EXPECT_NE(d.friendly_name, d.display_name);
    if (d.is_virtual) {
      EXPECT_EQ(d.friendly_name, "Mizar Virtual Display");
    }
  }
}

TEST(DisplayDeviceTests, DisplayRuntimeConfigUpdatesAtomicallyAndSnapshotIsConsistent) {
  const auto orig = config::display_runtime_config();
  config::update_display_runtime_config(false, "69733248", 1.5);
  const auto updated = config::display_runtime_config();
  EXPECT_FALSE(updated.virtual_display_enabled);
  EXPECT_EQ(updated.output_name, "69733248");
  EXPECT_DOUBLE_EQ(updated.virtual_display_scale, 1.5);
  EXPECT_DOUBLE_EQ(config::virtual_display_scale_for_client("unknown-client-id"), 1.5);

  config::update_display_runtime_config(orig.virtual_display_enabled, orig.output_name, orig.virtual_display_scale);

  const auto snap = display_device::snapshot_displays();
  if (!snap.has_virtual_display) {
    EXPECT_TRUE(snap.virtual_display_id.empty());
    const auto destroy_res = display_device::destroy_virtual_display_safely("unit_test");
    EXPECT_TRUE(destroy_res.ok);
    EXPECT_FALSE(destroy_res.existed);
  }
}
