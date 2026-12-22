/**
 * @file src/platform/macos/virtual_display_geometry.cpp
 * @brief Shared virtual-display geometry calculation.
 */
#include "virtual_display_geometry.h"

#include <algorithm>
#include <cerrno>
#include <cctype>
#include <cmath>
#include <cstdlib>
#include <limits>
#include <string>

namespace virtual_display {
  namespace {
    constexpr double SCALE_EPSILON = 1e-9;
    constexpr double MIN_SCALE = 1.0;
    constexpr double MAX_SCALE = 2.0;
    constexpr std::uint64_t MAX_DISPLAY_DIMENSION = 32768;

    int round_to_even(double value) {
      auto rounded = static_cast<std::int64_t>(std::floor(value / 2.0 + 0.5)) * 2;
      rounded = std::max<std::int64_t>(2, rounded);
      if (rounded > std::numeric_limits<int>::max()) {
        return 0;
      }
      return static_cast<int>(rounded);
    }

    int ceil_to_even(int value) {
      if (value <= 2) {
        return 2;
      }
      return (value % 2 == 0) ? value : (value + 1);
    }

    bool safe_dimension(int value) {
      return value > 0 && static_cast<std::uint64_t>(value) <= MAX_DISPLAY_DIMENSION;
    }

    void hash_value(std::uint32_t &hash, std::uint32_t value) {
      // FNV-1a over four bytes keeps the identity deterministic across builds.
      for (int i = 0; i < 4; ++i) {
        hash ^= (value >> (i * 8)) & 0xffu;
        hash *= 16777619u;
      }
    }
  }  // namespace

  double normalize_scale(double scale) {
    if (!std::isfinite(scale) || scale < MIN_SCALE || scale > MAX_SCALE) {
      return MIN_SCALE;
    }
    return scale;
  }

  std::optional<double> parse_scale(std::string_view value) {
    const std::string owned_value {value};
    errno = 0;
    char *end = nullptr;
    const auto parsed = std::strtod(owned_value.c_str(), &end);
    while (end && *end && std::isspace(static_cast<unsigned char>(*end))) {
      ++end;
    }
    if (end == owned_value.c_str() || (end && *end != '\0') || errno == ERANGE ||
        !std::isfinite(parsed) || parsed < MIN_SCALE || parsed > MAX_SCALE) {
      return std::nullopt;
    }
    return parsed;
  }

  double max_hidpi_scale(int stream_width, int stream_height) {
    if (!safe_dimension(stream_width) || !safe_dimension(stream_height)) {
      return MIN_SCALE;
    }
    const bool landscape = stream_width >= stream_height;
    const int min_logical_w = landscape ? MIN_HIDPI_LOGICAL_LONG : MIN_HIDPI_LOGICAL_SHORT;
    const int min_logical_h = landscape ? MIN_HIDPI_LOGICAL_SHORT : MIN_HIDPI_LOGICAL_LONG;
    const int half_w = std::max(1, static_cast<int>(std::llround(static_cast<double>(stream_width) / MAX_SCALE)));
    const int half_h = std::max(1, static_cast<int>(std::llround(static_cast<double>(stream_height) / MAX_SCALE)));
    if (half_w >= min_logical_w && half_h >= min_logical_h) {
      return MAX_SCALE;
    }
    const int min_even_w = ceil_to_even(min_logical_w);
    const int min_even_h = ceil_to_even(min_logical_h);
    if (stream_width <= min_even_w || stream_height <= min_even_h) {
      return MIN_SCALE;
    }
    const double scale_w = static_cast<double>(stream_width) / static_cast<double>(min_even_w);
    const double scale_h = static_cast<double>(stream_height) / static_cast<double>(min_even_h);
    const double limit = std::min(scale_w, scale_h);
    if (!std::isfinite(limit) || limit <= MIN_SCALE + SCALE_EPSILON) {
      return MIN_SCALE;
    }
    return std::min(MAX_SCALE, limit);
  }

  std::optional<geometry_t> calculate(int stream_width, int stream_height, int refresh_rate, double scale) {
    if (!safe_dimension(stream_width) || !safe_dimension(stream_height) || refresh_rate <= 0) {
      return std::nullopt;
    }

    const auto normalized_scale = normalize_scale(scale);
    geometry_t geometry {
      stream_width,
      stream_height,
      stream_width,
      stream_height,
      stream_width,
      stream_height,
      refresh_rate,
      normalized_scale,
      1.0,
      false,
      false,
    };

    // Native mode is deliberately not made into a 2x framebuffer. This is
    // the compatibility/performance path used when the setting is 1.0.
    if (normalized_scale <= MIN_SCALE + SCALE_EPSILON) {
      return geometry;
    }

    geometry.hidpi = true;
    // Exact 2.0x integer Retina: halving even stream dimensions produces exact
    // integer logical sizes (even when odd, e.g. 1170x2390 -> 585x1195) whose
    // 2x backing matches the stream 1:1 with zero ScreenCaptureKit resampling.
    // Rounding logical sizes to even here inflates the backing by 2-6 px for
    // any stream where width or height is not divisible by 4 (iPhone, iPad
    // mini, MacBook Pro 16", WebRTC viewports).
    if (normalized_scale >= MAX_SCALE - SCALE_EPSILON) {
      geometry.logical_width = std::max(1, static_cast<int>(std::llround(static_cast<double>(stream_width) / MAX_SCALE)));
      geometry.logical_height = std::max(1, static_cast<int>(std::llround(static_cast<double>(stream_height) / MAX_SCALE)));
    } else {
      geometry.logical_width = round_to_even(static_cast<double>(stream_width) / normalized_scale);
      // Derive height from the width anchor and the original aspect ratio.
      geometry.logical_height = round_to_even(
        static_cast<double>(geometry.logical_width) * static_cast<double>(stream_height) / static_cast<double>(stream_width)
      );
    }

    // macOS WindowServer rejects CGVirtualDisplay 2x HiDPI modes with
    // kCGErrorIllegalArgument (1001, CGDisplayModeIsUsableForDesktopGUI == false)
    // whenever max(logicalW, logicalH) < 800 or min(logicalW, logicalH) < 525.
    // Clamp up to the smallest valid aspect-preserving even logical size rather
    // than letting vd_helper fail validation and fall all the way back to 1x.
    const bool landscape = stream_width >= stream_height;
    const int min_logical_w = landscape ? MIN_HIDPI_LOGICAL_LONG : MIN_HIDPI_LOGICAL_SHORT;
    const int min_logical_h = landscape ? MIN_HIDPI_LOGICAL_SHORT : MIN_HIDPI_LOGICAL_LONG;
    if (geometry.logical_width < min_logical_w || geometry.logical_height < min_logical_h) {
      geometry.clamped = true;
      const int min_even_w = ceil_to_even(min_logical_w);
      const int min_even_h = ceil_to_even(min_logical_h);
      if (stream_width <= min_even_w || stream_height <= min_even_h) {
        geometry.logical_width = stream_width;
        geometry.logical_height = stream_height;
        geometry.backing_width = stream_width;
        geometry.backing_height = stream_height;
        geometry.effective_scale = 1.0;
        geometry.hidpi = false;
        return geometry;
      }
      const double scale_w = static_cast<double>(stream_width) / static_cast<double>(min_even_w);
      const double scale_h = static_cast<double>(stream_height) / static_cast<double>(min_even_h);
      if (scale_h < scale_w) {
        geometry.logical_height = min_even_h;
        geometry.logical_width = std::max(
          min_even_w,
          round_to_even(static_cast<double>(geometry.logical_height) * static_cast<double>(stream_width) / static_cast<double>(stream_height))
        );
      } else {
        geometry.logical_width = min_even_w;
        geometry.logical_height = std::max(
          min_even_h,
          round_to_even(static_cast<double>(geometry.logical_width) * static_cast<double>(stream_height) / static_cast<double>(stream_width))
        );
      }
      if (geometry.logical_width >= stream_width || geometry.logical_height >= stream_height) {
        geometry.logical_width = stream_width;
        geometry.logical_height = stream_height;
        geometry.backing_width = stream_width;
        geometry.backing_height = stream_height;
        geometry.effective_scale = 1.0;
        geometry.hidpi = false;
        return geometry;
      }
    }

    if (!safe_dimension(geometry.logical_width) || !safe_dimension(geometry.logical_height)) {
      return std::nullopt;
    }

    const auto backing_width = static_cast<std::uint64_t>(geometry.logical_width) * 2;
    const auto backing_height = static_cast<std::uint64_t>(geometry.logical_height) * 2;
    if (backing_width > MAX_DISPLAY_DIMENSION || backing_height > MAX_DISPLAY_DIMENSION) {
      return std::nullopt;
    }
    geometry.backing_width = static_cast<int>(backing_width);
    geometry.backing_height = static_cast<int>(backing_height);

    // Rounding can make the two axis ratios differ by a fraction of a pixel.
    // Report the area-preserving effective scale rather than hiding that fact.
    const auto width_scale = static_cast<double>(stream_width) / geometry.logical_width;
    const auto height_scale = static_cast<double>(stream_height) / geometry.logical_height;
    geometry.effective_scale = std::sqrt(width_scale * height_scale);
    return geometry;
  }

  std::uint32_t product_id(const geometry_t &geometry) {
    if (!geometry.hidpi) {
      // Single identity for ALL native geometries. Same-identity recreation
      // restores the remembered mode on macOS 26, but the native 1x
      // CGDisplaySetDisplayMode fallback in vd_helper is reliable, so every
      // native resolution (720p/1080p/1440p/4K) and refresh rate reuses this
      // one device. Verified on Tahoe 26.6.2.
      return MIZAR_VD_NATIVE_PRODUCT_ID;
    }

    // One BOUNDED identity per distinct HiDPI (logical, backing) geometry.
    // Same-identity recreation with a different geometry restores the
    // REMEMBERED mode instead of the new preferred mode on macOS 26
    // (verified on Tahoe 26.6.2: recreating a single native identity for
    // 2560x1440 after 1920x1080 came up at 1920x1080), and post-hoc HiDPI mode
    // switching is the fragile path vd_helper deliberately avoids as
    // primary. A fresh deterministic identity per geometry has nothing
    // remembered, so WindowServer honors the requested preferred mode on
    // first creation and reuses the same record on every reconnect.
    //
    // PRODUCT-ID DESIGN CONTRACT (changing inputs ORPHANS existing
    // ColorSync records — one new Device.mntr.* + ICC per geometry):
    // - ALLOWED inputs: MODE_LIST_VERSION, logical_width, logical_height,
    //   backing_width, backing_height.
    // - FORBIDDEN inputs: refresh_rate (a mode attribute, not device
    //   identity — 60/90/120Hz must share one device), scale floats,
    //   timestamps, PIDs, random values, session counters, HDR/depth flags.
    //   Refresh is honored through the mode list (verified 60/90/120Hz on
    //   the same identity), never through the identity.
    // - BOUND: at most one persistent identity per canonical HiDPI
    //   (logical, backing) pair. Native geometries always share
    //   MIZAR_VD_NATIVE_PRODUCT_ID (0x4D01), so long-term growth is
    //   O(distinct HiDPI geometries ever used), and each is reused forever —
    //   never O(connections).
    std::uint32_t hash = 2166136261u;
    // Bump this when the CGVirtualDisplay mode-list construction changes.
    // macOS caches the selected mode by vendor/product, so reusing the old
    // identity could resurrect a stale LoDPI preference. Keep the identity
    // deterministic for a given geometry and mode-list implementation.
    constexpr std::uint32_t MODE_LIST_VERSION = 4;
    hash_value(hash, MODE_LIST_VERSION);
    hash_value(hash, static_cast<std::uint32_t>(geometry.logical_width));
    hash_value(hash, static_cast<std::uint32_t>(geometry.logical_height));
    hash_value(hash, static_cast<std::uint32_t>(geometry.backing_width));
    hash_value(hash, static_cast<std::uint32_t>(geometry.backing_height));

    // Keep the value strictly disjoint from MIZAR_VD_NATIVE_PRODUCT_ID and
    // hard-bounded to MIZAR_VD_HIDPI_PRODUCT_ID_POOL_SIZE slots so ColorSync
    // ICC files cannot grow unboundedly under arbitrary resize/scale changes.
    return MIZAR_VD_HIDPI_PRODUCT_ID_BASE + (hash % MIZAR_VD_HIDPI_PRODUCT_ID_POOL_SIZE);
  }

  identity_t identity_for_geometry(const geometry_t &geometry, std::uint32_t slot) {
    return identity_t {
      MIZAR_VD_VENDOR_ID,
      product_id(geometry),
      mizar_vd_serial_for_slot(slot),
    };
  }

}  // namespace virtual_display
