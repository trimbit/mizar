/**
 * @file src/platform/macos/sc_capture_pipeline.h
 * @brief Pure C capture-pipeline selection policy for macOS ScreenCaptureKit.
 * @details Shared by Objective-C (`sc_capture.m`) and C++ unit tests so high-refresh
 *          WindowServer pipeline selection and backend overrides are deterministic
 *          and unit-tested.
 */
#pragma once

#include <ctype.h>
#include <math.h>
#include <stdbool.h>
#include <stdlib.h>

#ifdef __cplusplus
extern "C" {
#endif

/**
 * Displays and streams at or below 300 Hz stay on ScreenCaptureKit's direct full-display
 * capture path (zero extra WindowServer composition, preserving GPU headroom at 4K120).
 * Above 300 Hz, full-display direct scanout enters a 2-VBlank half-rate lockstep with
 * fullscreen CAMetalDisplayLink surfaces on macOS, so Mizar defaults to `ignoreShadowsDisplay`.
 */
#define MACOS_SCK_HIGH_HZ_DIRECT_LIMIT 300.5

typedef enum macos_sck_pipeline_mode {
  MACOS_SCK_PIPELINE_DIRECT = 0,
  MACOS_SCK_PIPELINE_IGNORE_SHADOWS = 1,
  MACOS_SCK_PIPELINE_OPAQUE = 2,
  MACOS_SCK_PIPELINE_OPAQUE_IGNORE_SHADOWS = 3,
  MACOS_SCK_PIPELINE_EXCLUDE_INDICATOR = 4,
} macos_sck_pipeline_mode_e;

typedef enum macos_sck_pipeline_override {
  MACOS_SCK_PIPELINE_OVERRIDE_AUTO = 0,
  MACOS_SCK_PIPELINE_OVERRIDE_DIRECT = 1,
  MACOS_SCK_PIPELINE_OVERRIDE_IGNORE_SHADOWS = 2,
  MACOS_SCK_PIPELINE_OVERRIDE_OPAQUE = 3,
  MACOS_SCK_PIPELINE_OVERRIDE_OPAQUE_IGNORE_SHADOWS = 4,
  MACOS_SCK_PIPELINE_OVERRIDE_EXCLUDE_INDICATOR = 5,
} macos_sck_pipeline_override_e;

typedef struct macos_sck_pipeline_plan {
  macos_sck_pipeline_mode_e mode;
  bool ignore_shadows_display;
  bool should_be_opaque;
  bool exclude_privacy_indicator;
} macos_sck_pipeline_plan_t;

static inline bool macos_sck_pipeline_ieq(const char *a, const char *b) {
  if (!a || !b) {
    return false;
  }
  while (*a && *b) {
    if (tolower((unsigned char) *a) != tolower((unsigned char) *b)) {
      return false;
    }
    ++a;
    ++b;
  }
  return *a == '\0' && *b == '\0';
}

static inline macos_sck_pipeline_override_e macos_sck_pipeline_parse_override(const char *value) {
  if (!value || *value == '\0' || macos_sck_pipeline_ieq(value, "auto")) {
    return MACOS_SCK_PIPELINE_OVERRIDE_AUTO;
  }
  if (macos_sck_pipeline_ieq(value, "direct") ||
      macos_sck_pipeline_ieq(value, "off") ||
      macos_sck_pipeline_ieq(value, "none")) {
    return MACOS_SCK_PIPELINE_OVERRIDE_DIRECT;
  }
  if (macos_sck_pipeline_ieq(value, "ignore_shadows") ||
      macos_sck_pipeline_ieq(value, "ignore-shadows") ||
      macos_sck_pipeline_ieq(value, "noshadow")) {
    return MACOS_SCK_PIPELINE_OVERRIDE_IGNORE_SHADOWS;
  }
  if (macos_sck_pipeline_ieq(value, "opaque") ||
      macos_sck_pipeline_ieq(value, "should_be_opaque") ||
      macos_sck_pipeline_ieq(value, "should-be-opaque")) {
    return MACOS_SCK_PIPELINE_OVERRIDE_OPAQUE;
  }
  if (macos_sck_pipeline_ieq(value, "opaque_noshadow") ||
      macos_sck_pipeline_ieq(value, "opaque-noshadow") ||
      macos_sck_pipeline_ieq(value, "opaque_ignore_shadows") ||
      macos_sck_pipeline_ieq(value, "both")) {
    return MACOS_SCK_PIPELINE_OVERRIDE_OPAQUE_IGNORE_SHADOWS;
  }
  if (macos_sck_pipeline_ieq(value, "exclude_indicator") ||
      macos_sck_pipeline_ieq(value, "exclude-indicator") ||
      macos_sck_pipeline_ieq(value, "status_indicator") ||
      macos_sck_pipeline_ieq(value, "indicator")) {
    return MACOS_SCK_PIPELINE_OVERRIDE_EXCLUDE_INDICATOR;
  }
  return MACOS_SCK_PIPELINE_OVERRIDE_AUTO;
}

static inline macos_sck_pipeline_override_e macos_sck_pipeline_env_override(void) {
  return macos_sck_pipeline_parse_override(getenv("MIZAR_MACOS_SCK_PIPELINE"));
}

static inline const char *macos_sck_pipeline_mode_name(macos_sck_pipeline_mode_e mode) {
  switch (mode) {
    case MACOS_SCK_PIPELINE_DIRECT:
      return "direct";
    case MACOS_SCK_PIPELINE_IGNORE_SHADOWS:
      return "ignore_shadows";
    case MACOS_SCK_PIPELINE_OPAQUE:
      return "opaque";
    case MACOS_SCK_PIPELINE_OPAQUE_IGNORE_SHADOWS:
      return "opaque_noshadow";
    case MACOS_SCK_PIPELINE_EXCLUDE_INDICATOR:
      return "exclude_indicator";
  }
  return "direct";
}

static inline macos_sck_pipeline_plan_t macos_sck_pipeline_make_plan(macos_sck_pipeline_mode_e mode) {
  macos_sck_pipeline_plan_t plan;
  plan.mode = mode;
  plan.ignore_shadows_display = (mode == MACOS_SCK_PIPELINE_IGNORE_SHADOWS ||
                                 mode == MACOS_SCK_PIPELINE_OPAQUE_IGNORE_SHADOWS);
  plan.should_be_opaque = (mode == MACOS_SCK_PIPELINE_OPAQUE ||
                           mode == MACOS_SCK_PIPELINE_OPAQUE_IGNORE_SHADOWS);
  plan.exclude_privacy_indicator = (mode == MACOS_SCK_PIPELINE_EXCLUDE_INDICATOR);
  return plan;
}

static inline macos_sck_pipeline_plan_t macos_sck_pipeline_resolve(
  int target_fps,
  double display_hz,
  macos_sck_pipeline_override_e override_mode
) {
  switch (override_mode) {
    case MACOS_SCK_PIPELINE_OVERRIDE_DIRECT:
      return macos_sck_pipeline_make_plan(MACOS_SCK_PIPELINE_DIRECT);
    case MACOS_SCK_PIPELINE_OVERRIDE_IGNORE_SHADOWS:
      return macos_sck_pipeline_make_plan(MACOS_SCK_PIPELINE_IGNORE_SHADOWS);
    case MACOS_SCK_PIPELINE_OVERRIDE_OPAQUE:
      return macos_sck_pipeline_make_plan(MACOS_SCK_PIPELINE_OPAQUE);
    case MACOS_SCK_PIPELINE_OVERRIDE_OPAQUE_IGNORE_SHADOWS:
      return macos_sck_pipeline_make_plan(MACOS_SCK_PIPELINE_OPAQUE_IGNORE_SHADOWS);
    case MACOS_SCK_PIPELINE_OVERRIDE_EXCLUDE_INDICATOR:
      return macos_sck_pipeline_make_plan(MACOS_SCK_PIPELINE_EXCLUDE_INDICATOR);
    case MACOS_SCK_PIPELINE_OVERRIDE_AUTO:
      break;
  }

  const double sanitized_display_hz = (isfinite(display_hz) && display_hz > 0.0) ? display_hz : 0.0;
  const double sanitized_target_fps = target_fps > 0 ? (double) target_fps : 0.0;
  const double effective_hz = sanitized_display_hz > sanitized_target_fps
                                ? sanitized_display_hz
                                : sanitized_target_fps;
  if (effective_hz > MACOS_SCK_HIGH_HZ_DIRECT_LIMIT) {
    return macos_sck_pipeline_make_plan(MACOS_SCK_PIPELINE_IGNORE_SHADOWS);
  }
  return macos_sck_pipeline_make_plan(MACOS_SCK_PIPELINE_DIRECT);
}

#ifdef __cplusplus
}
#endif
