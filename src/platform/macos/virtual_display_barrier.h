/**
 * @file src/platform/macos/virtual_display_barrier.h
 * @brief Pure C/C++ display reconfiguration synchronization barrier and capture
 *        target validation for macOS virtual displays.
 *
 * Shared by Objective-C (`virtual_display.m`, `sc_capture.m`), Objective-C++
 * (`display.mm`), and C++ unit tests so reconfiguration confirmation, bounded
 * timeout behavior, stale-bounds rejection, and zero-display/zero-rect guards
 * are deterministic and unit-tested without disrupting live host displays.
 */
#pragma once

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdlib.h>

#ifdef __cplusplus
extern "C" {
#endif

/** Maximum age (ms) a kCGDisplayBeginConfigurationFlag may block before being treated as stale. */
#define MIZAR_VD_BARRIER_STALE_BEGIN_MS 500

/** Grace window (ms) to wait for an explicit CG reconfig callback when geometry did not change. */
#define MIZAR_VD_BARRIER_EVENT_GRACE_MS 150

/** Default poll cadence (ms) when waiting for CG confirmation without callback wakeup. */
#define MIZAR_VD_BARRIER_POLL_STEP_MS 15

typedef enum vd_barrier_status {
  VD_BARRIER_PENDING = 0,             ///< Display not yet online/valid/settled.
  VD_BARRIER_CONFIRMED_EVENT = 1,     ///< Confirmed by CG reconfiguration completion + valid geometry.
  VD_BARRIER_CONFIRMED_GEOMETRY = 2,  ///< Confirmed by online display + matching target geometry.
  VD_BARRIER_CONFIRMED_SETTLED = 3,   ///< Same-size mode settled after event grace window with valid display.
  VD_BARRIER_INVALID_DISPLAY = 4,     ///< Rejected immediately (display_id == 0).
  VD_BARRIER_TIMED_OUT = 5,           ///< Bounded timeout elapsed before confirmation.
} vd_barrier_status_t;

typedef struct vd_display_geometry_probe {
  uint32_t display_id;
  bool is_online;
  bool in_active_list;
  bool has_bounds;
  int bounds_width;
  int bounds_height;
  bool has_mode;
  int mode_logical_width;
  int mode_logical_height;
  int mode_pixel_width;
  int mode_pixel_height;
  bool reconfig_in_progress;
  int64_t reconfig_in_progress_ms;
  uint64_t reconfig_completed_gen;
} vd_display_geometry_probe_t;

typedef struct vd_barrier_expectation {
  uint32_t display_id;
  int expected_logical_width;
  int expected_logical_height;
  int expected_backing_width;
  int expected_backing_height;
  uint64_t min_reconfig_gen;
  bool require_geometry_match;
  bool require_reconfig_event;
  int event_grace_ms;
} vd_barrier_expectation_t;

typedef struct vd_barrier_result {
  vd_barrier_status_t status;
  int64_t elapsed_ms;
  int polls;
  vd_display_geometry_probe_t last_probe;
} vd_barrier_result_t;

typedef struct vd_capture_target_check {
  uint32_t display_id;
  bool is_online;
  int bounds_width;
  int bounds_height;
  int target_width;
  int target_height;
  bool reconfig_barrier_active;
} vd_capture_target_check_t;

static inline const char *vd_barrier_status_name(vd_barrier_status_t status) {
  switch (status) {
    case VD_BARRIER_PENDING:
      return "pending";
    case VD_BARRIER_CONFIRMED_EVENT:
      return "confirmed_event";
    case VD_BARRIER_CONFIRMED_GEOMETRY:
      return "confirmed_geometry";
    case VD_BARRIER_CONFIRMED_SETTLED:
      return "confirmed_settled";
    case VD_BARRIER_INVALID_DISPLAY:
      return "invalid_display";
    case VD_BARRIER_TIMED_OUT:
      return "timed_out";
    default:
      return "unknown";
  }
}

static inline bool vd_barrier_status_is_confirmed(vd_barrier_status_t status) {
  return status == VD_BARRIER_CONFIRMED_EVENT ||
         status == VD_BARRIER_CONFIRMED_GEOMETRY ||
         status == VD_BARRIER_CONFIRMED_SETTLED;
}

static inline bool vd_dims_match_within_one(int actual_w, int actual_h, int expected_w, int expected_h) {
  if (actual_w <= 0 || actual_h <= 0 || expected_w <= 0 || expected_h <= 0) {
    return false;
  }
  return abs(actual_w - expected_w) <= 1 && abs(actual_h - expected_h) <= 1;
}

/**
 * @brief Guard ScreenCaptureKit start/update calls against stale displayID=0, offline displays,
 *        zero/empty bounds, invalid output dimensions, or an active reconfiguration barrier.
 */
static inline bool vd_capture_target_is_valid(const vd_capture_target_check_t *check) {
  if (!check) {
    return false;
  }
  if (check->reconfig_barrier_active) {
    return false;
  }
  if (check->display_id == 0 || !check->is_online) {
    return false;
  }
  if (check->bounds_width <= 0 || check->bounds_height <= 0) {
    return false;
  }
  if (check->target_width <= 0 || check->target_height <= 0) {
    return false;
  }
  return true;
}

/**
 * @brief Evaluate one CoreGraphics display probe against a reconfiguration barrier expectation.
 */
static inline vd_barrier_status_t vd_barrier_probe_evaluate(
  const vd_display_geometry_probe_t *probe,
  const vd_barrier_expectation_t *expect,
  int64_t elapsed_ms
) {
  if (!expect || expect->display_id == 0) {
    return VD_BARRIER_INVALID_DISPLAY;
  }
  if (!probe || probe->display_id != expect->display_id) {
    return VD_BARRIER_PENDING;
  }
  if (!probe->is_online || !probe->in_active_list) {
    return VD_BARRIER_PENDING;
  }
  // Never pass while WindowServer has an active BeginConfiguration transaction in flight
  // (guarded against stale/unmatched Begin flags past MIZAR_VD_BARRIER_STALE_BEGIN_MS).
  if (probe->reconfig_in_progress && probe->reconfig_in_progress_ms < MIZAR_VD_BARRIER_STALE_BEGIN_MS) {
    return VD_BARRIER_PENDING;
  }
  // Never allow zero/empty display bounds through to ScreenCaptureKit.
  if (!probe->has_bounds || probe->bounds_width <= 0 || probe->bounds_height <= 0) {
    return VD_BARRIER_PENDING;
  }

  if (expect->require_geometry_match &&
      expect->expected_logical_width > 0 &&
      expect->expected_logical_height > 0) {
    if (!vd_dims_match_within_one(
          probe->bounds_width, probe->bounds_height,
          expect->expected_logical_width, expect->expected_logical_height)) {
      return VD_BARRIER_PENDING;
    }
    if (probe->has_mode) {
      if (probe->mode_logical_width != expect->expected_logical_width ||
          probe->mode_logical_height != expect->expected_logical_height) {
        return VD_BARRIER_PENDING;
      }
      if (expect->expected_backing_width > 0 && expect->expected_backing_height > 0 &&
          (probe->mode_pixel_width != expect->expected_backing_width ||
           probe->mode_pixel_height != expect->expected_backing_height)) {
        return VD_BARRIER_PENDING;
      }
    }
  }

  if (probe->reconfig_completed_gen > expect->min_reconfig_gen) {
    return VD_BARRIER_CONFIRMED_EVENT;
  }
  if (!expect->require_reconfig_event) {
    return VD_BARRIER_CONFIRMED_GEOMETRY;
  }
  const int grace_ms = expect->event_grace_ms > 0
                         ? expect->event_grace_ms
                         : MIZAR_VD_BARRIER_EVENT_GRACE_MS;
  if (elapsed_ms >= grace_ms) {
    return VD_BARRIER_CONFIRMED_SETTLED;
  }
  return VD_BARRIER_PENDING;
}

typedef bool (*vd_barrier_probe_fn)(uint32_t display_id, vd_display_geometry_probe_t *out_probe, void *ctx);
typedef int64_t (*vd_barrier_now_ms_fn)(void *ctx);
typedef void (*vd_barrier_wait_step_fn)(int wait_ms, uint64_t observed_gen, void *ctx);

/**
 * @brief Run a bounded reconfiguration barrier wait using injectable probe, clock, and wait hooks.
 */
static inline vd_barrier_result_t vd_barrier_wait_with_hooks(
  const vd_barrier_expectation_t *expect,
  int timeout_ms,
  int poll_step_ms,
  vd_barrier_probe_fn probe_fn,
  vd_barrier_now_ms_fn now_ms_fn,
  vd_barrier_wait_step_fn wait_fn,
  void *ctx
) {
  vd_barrier_result_t res;
  res.status = VD_BARRIER_TIMED_OUT;
  res.elapsed_ms = 0;
  res.polls = 0;
  vd_display_geometry_probe_t zero_probe = {0};
  res.last_probe = zero_probe;

  if (!expect || expect->display_id == 0) {
    res.status = VD_BARRIER_INVALID_DISPLAY;
    return res;
  }
  if (!probe_fn || !now_ms_fn) {
    res.status = VD_BARRIER_TIMED_OUT;
    return res;
  }

  const int step_ms = poll_step_ms > 0 ? poll_step_ms : MIZAR_VD_BARRIER_POLL_STEP_MS;
  const int bounded_timeout_ms = timeout_ms > 0 ? timeout_ms : 0;
  const int64_t start_ms = now_ms_fn(ctx);
  const int64_t deadline_ms = start_ms + bounded_timeout_ms;

  while (true) {
    const int64_t now_ms = now_ms_fn(ctx);
    const int64_t elapsed_ms = now_ms >= start_ms ? (now_ms - start_ms) : 0;

    vd_display_geometry_probe_t probe = {0};
    if (probe_fn(expect->display_id, &probe, ctx)) {
      res.last_probe = probe;
      ++res.polls;
      const vd_barrier_status_t eval = vd_barrier_probe_evaluate(&probe, expect, elapsed_ms);
      if (vd_barrier_status_is_confirmed(eval) || eval == VD_BARRIER_INVALID_DISPLAY) {
        res.status = eval;
        res.elapsed_ms = elapsed_ms;
        return res;
      }
    } else {
      ++res.polls;
    }

    const int64_t after_ms = now_ms_fn(ctx);
    if (after_ms >= deadline_ms) {
      res.elapsed_ms = after_ms >= start_ms ? (after_ms - start_ms) : 0;
      res.status = VD_BARRIER_TIMED_OUT;
      return res;
    }

    const int64_t remaining_ms = deadline_ms - after_ms;
    const int wait_ms = (remaining_ms < step_ms) ? (int) remaining_ms : step_ms;
    if (wait_fn) {
      wait_fn(wait_ms > 0 ? wait_ms : 1, res.last_probe.reconfig_completed_gen, ctx);
    } else {
      res.elapsed_ms = after_ms >= start_ms ? (after_ms - start_ms) : 0;
      res.status = VD_BARRIER_TIMED_OUT;
      return res;
    }
  }
}

#ifdef __cplusplus
}
#endif
