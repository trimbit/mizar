/**
 * @file tests/unit/test_mouse_confinement.cpp
 * @brief Unit tests for mouse_confine_to_stream_display configuration and real macOS confinement math.
 */
#include "../tests_common.h"

#include <limits>
#include <src/config.h>
#include <src/platform/macos/mouse_confinement.h>

using platf::macos_input::clamp_point_to_bounds;
using platf::macos_input::confine_mouse_location;
using platf::macos_input::display_bounds_t;
using platf::macos_input::map_abs_mouse_to_bounds;

TEST(MouseConfinementTest, ConfigDefaultValue) {
  // Requirement: Default value must be true (enabled)
  EXPECT_TRUE(config::input.mouse_confine_to_stream_display);
}

TEST(MouseConfinementTest, ConfigParsing) {
  // Test parse_config key-value parsing
  const std::string conf_disabled = "mouse_confine_to_stream_display = disabled\n";
  auto vars = config::parse_config(conf_disabled);
  EXPECT_EQ(vars["mouse_confine_to_stream_display"], "disabled");

  const std::string conf_enabled = "mouse_confine_to_stream_display = enabled\n";
  vars = config::parse_config(conf_enabled);
  EXPECT_EQ(vars["mouse_confine_to_stream_display"], "enabled");

  // Test full parse into config::input
  char arg0[] = "sunshine";
  char arg_dis[] = "mouse_confine_to_stream_display=disabled";
  char *argv_dis[] = {arg0, arg_dis};
  config::parse(2, argv_dis);
  EXPECT_FALSE(config::input.mouse_confine_to_stream_display);

  char arg_en[] = "mouse_confine_to_stream_display=enabled";
  char *argv_en[] = {arg0, arg_en};
  config::parse(2, argv_en);
  EXPECT_TRUE(config::input.mouse_confine_to_stream_display);
}

TEST(MouseConfinementTest, RelativeMovementConfined) {
  const display_bounds_t stream_display {0.0, 0.0, 1920.0, 1080.0};

  auto loc = confine_mouse_location({500.0, 400.0}, stream_display, true);
  EXPECT_DOUBLE_EQ(loc.x, 500.0);
  EXPECT_DOUBLE_EQ(loc.y, 400.0);

  loc = confine_mouse_location({1950.0, 500.0}, stream_display, true);
  EXPECT_DOUBLE_EQ(loc.x, stream_display.right());  // 1919.0
  EXPECT_DOUBLE_EQ(loc.y, 500.0);

  loc = confine_mouse_location({-50.0, 500.0}, stream_display, true);
  EXPECT_DOUBLE_EQ(loc.x, stream_display.left());  // 0.0
  EXPECT_DOUBLE_EQ(loc.y, 500.0);

  loc = confine_mouse_location({500.0, 1100.0}, stream_display, true);
  EXPECT_DOUBLE_EQ(loc.x, 500.0);
  EXPECT_DOUBLE_EQ(loc.y, stream_display.bottom());  // 1079.0

  loc = confine_mouse_location({500.0, -20.0}, stream_display, true);
  EXPECT_DOUBLE_EQ(loc.x, 500.0);
  EXPECT_DOUBLE_EQ(loc.y, stream_display.top());  // 0.0
}

TEST(MouseConfinementTest, RelativeMovementUnconfined) {
  const display_bounds_t stream_display {0.0, 0.0, 1920.0, 1080.0};

  auto loc = confine_mouse_location({500.0, 400.0}, stream_display, false);
  EXPECT_DOUBLE_EQ(loc.x, 500.0);
  EXPECT_DOUBLE_EQ(loc.y, 400.0);

  // Relative move crossing right edge moves freely to adjacent physical display
  loc = confine_mouse_location({1950.0, 500.0}, stream_display, false);
  EXPECT_DOUBLE_EQ(loc.x, 1950.0);
  EXPECT_DOUBLE_EQ(loc.y, 500.0);

  // Negative coordinates (e.g. secondary monitor to the left at x < 0)
  loc = confine_mouse_location({-200.0, 400.0}, stream_display, false);
  EXPECT_DOUBLE_EQ(loc.x, -200.0);
  EXPECT_DOUBLE_EQ(loc.y, 400.0);
}

TEST(MouseConfinementTest, AbsoluteTouchAlwaysConfined) {
  const display_bounds_t stream_display {100.0, 200.0, 1920.0, 1080.0};
  const double stream_w = 1920.0;
  const double stream_h = 1080.0;

  for (bool confine : {true, false}) {
    auto mapped = map_abs_mouse_to_bounds(960.0f, 540.0f, stream_w, stream_h, stream_display);
    auto loc = confine_mouse_location(mapped, stream_display, confine);
    EXPECT_DOUBLE_EQ(loc.x, 100.0 + 960.0);
    EXPECT_DOUBLE_EQ(loc.y, 200.0 + 540.0);

    mapped = map_abs_mouse_to_bounds(0.0f, 0.0f, stream_w, stream_h, stream_display);
    loc = confine_mouse_location(mapped, stream_display, confine);
    EXPECT_DOUBLE_EQ(loc.x, 100.0);
    EXPECT_DOUBLE_EQ(loc.y, 200.0);

    mapped = map_abs_mouse_to_bounds(2000.0f, 540.0f, stream_w, stream_h, stream_display);
    loc = confine_mouse_location(mapped, stream_display, confine);
    EXPECT_DOUBLE_EQ(loc.x, stream_display.right());
    EXPECT_DOUBLE_EQ(loc.y, 200.0 + 540.0);

    mapped = map_abs_mouse_to_bounds(-50.0f, -50.0f, stream_w, stream_h, stream_display);
    loc = confine_mouse_location(mapped, stream_display, confine);
    EXPECT_DOUBLE_EQ(loc.x, stream_display.left());
    EXPECT_DOUBLE_EQ(loc.y, stream_display.top());
  }
}

TEST(MouseConfinementTest, NonFiniteAndDegenerateBoundsFallBackToOrigin) {
  const display_bounds_t stream_display {100.0, 200.0, 1920.0, 1080.0};
  const double nan = std::numeric_limits<double>::quiet_NaN();
  const double inf = std::numeric_limits<double>::infinity();

  auto loc = clamp_point_to_bounds(nan, inf, stream_display);
  EXPECT_DOUBLE_EQ(loc.x, 100.0);
  EXPECT_DOUBLE_EQ(loc.y, 200.0);

  loc = confine_mouse_location({nan, -inf}, stream_display, false);
  EXPECT_DOUBLE_EQ(loc.x, 100.0);
  EXPECT_DOUBLE_EQ(loc.y, 200.0);

  const display_bounds_t degenerate {10.0, 20.0, 0.0, 0.0};
  loc = clamp_point_to_bounds(50.0, 60.0, degenerate);
  EXPECT_DOUBLE_EQ(loc.x, 10.0);
  EXPECT_DOUBLE_EQ(loc.y, 20.0);
}
