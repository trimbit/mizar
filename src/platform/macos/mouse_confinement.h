/**
 * @file src/platform/macos/mouse_confinement.h
 * @brief Pure C++ display-bounds clamping and confinement helpers shared by macOS input and unit tests.
 */
#pragma once

// standard includes
#include <algorithm>
#include <cmath>

// local includes
#include "src/utility.h"

namespace platf::macos_input {
  struct display_bounds_t {
    double x {0.0};
    double y {0.0};
    double width {0.0};
    double height {0.0};

    [[nodiscard]] double left() const {
      return x;
    }

    [[nodiscard]] double right() const {
      return width >= 1.0 ? (x + width - 1.0) : x;
    }

    [[nodiscard]] double top() const {
      return y;
    }

    [[nodiscard]] double bottom() const {
      return height >= 1.0 ? (y + height - 1.0) : y;
    }
  };

  /**
   * @brief Clamp a point to the inclusive pixel/point range of `bounds`, replacing non-finite values with origin.
   */
  inline util::point_t clamp_point_to_bounds(double x, double y, const display_bounds_t &bounds) {
    const double min_x = bounds.left();
    const double min_y = bounds.top();
    const double max_x = bounds.right();
    const double max_y = bounds.bottom();
    const double safe_x = std::isfinite(x) ? x : min_x;
    const double safe_y = std::isfinite(y) ? y : min_y;
    return util::point_t {
      std::clamp(safe_x, min_x, max_x),
      std::clamp(safe_y, min_y, max_y),
    };
  }

  /**
   * @brief Resolve the final cursor location for `post_mouse()` according to `confine_to_stream_display`.
   */
  inline util::point_t confine_mouse_location(
    util::point_t raw_location,
    const display_bounds_t &bounds,
    bool confine_to_stream_display
  ) {
    if (confine_to_stream_display) {
      return clamp_point_to_bounds(raw_location.x, raw_location.y, bounds);
    }
    return util::point_t {
      std::isfinite(raw_location.x) ? raw_location.x : bounds.left(),
      std::isfinite(raw_location.y) ? raw_location.y : bounds.top(),
    };
  }

  /**
   * @brief Map stream-space absolute coordinates into `bounds` and always clamp inside the stream display.
   */
  inline util::point_t map_abs_mouse_to_bounds(
    float client_x,
    float client_y,
    double stream_width,
    double stream_height,
    const display_bounds_t &bounds
  ) {
    const double effective_w = stream_width > 0.0 ? stream_width : bounds.width;
    const double effective_h = stream_height > 0.0 ? stream_height : bounds.height;
    const double mapped_x =
      effective_w > 0.0 ? (bounds.x + (static_cast<double>(client_x) / effective_w) * bounds.width) : bounds.x;
    const double mapped_y =
      effective_h > 0.0 ? (bounds.y + (static_cast<double>(client_y) / effective_h) * bounds.height) : bounds.y;
    return clamp_point_to_bounds(mapped_x, mapped_y, bounds);
  }
}  // namespace platf::macos_input
