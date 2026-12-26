/**
 * @file src/platform/macos/virtual_display_lifecycle.h
 * @brief Pure C/C++ lifecycle state machine and physical-display detection for
 *        macOS virtual displays (headless persistent anchor vs warm standby).
 *
 * Shared by Objective-C (`virtual_display.m`) and C++ unit tests so every
 * headless-anchor transition, physical hot-plug grace window, policy toggle,
 * and teardown path is deterministic and unit-tested without touching live displays.
 */
#pragma once

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#include "virtual_display_identity.h"

#ifdef __cplusplus
extern "C" {
#endif

/** Default keep-alive duration when a physical display is present (30 minutes). */
#define MIZAR_VD_DEFAULT_WARM_STANDBY_SECONDS (30 * 60)

/** Default grace period before tearing down an idle headless anchor after a physical display attaches. */
#define MIZAR_VD_DEFAULT_PHYSICAL_ATTACH_GRACE_SECONDS 3

/** macOS synthetic/unknown display vendor ID ('unkn'). */
#define MIZAR_VD_MACOS_UNKNOWN_VENDOR_ID 0x756e6b6eu

typedef enum vd_lifecycle_state {
  VD_STATE_INACTIVE = 0,          ///< No vd_helper / virtual display is active.
  VD_STATE_ACTIVE_STREAMING = 1,  ///< Virtual display is bound to an active stream session.
  VD_STATE_HEADLESS_ANCHOR = 2,   ///< Idle on a headless host; kept alive persistently for in-place reuse.
  VD_STATE_WARM_STANDBY = 3,      ///< Idle with a bounded destroy timer (physical display present or grace period).
} vd_lifecycle_state_t;

typedef enum vd_lifecycle_event {
  VD_EVENT_DISPLAY_ACTIVATED = 0,  ///< Virtual display created or reused for a session.
  VD_EVENT_STREAMING_STARTED = 1,  ///< First streaming session started.
  VD_EVENT_STREAMING_STOPPED = 2,  ///< Last streaming session disconnected.
  VD_EVENT_STANDBY_TIMEOUT = 3,    ///< Warm-standby or physical-attach grace timer expired.
  VD_EVENT_POLICY_CHANGED = 4,     ///< Runtime virtual_display policy changed (enabled/disabled).
  VD_EVENT_TOPOLOGY_CHANGED = 5,   ///< Display topology changed (physical monitor attached/detached).
  VD_EVENT_EXPLICIT_DESTROY = 6,   ///< Explicit teardown (process exit, admin destroy, non-VDD session).
  VD_EVENT_HELPER_EXITED = 7,      ///< vd_helper subprocess unexpectedly exited or vanished.
} vd_lifecycle_event_t;

typedef enum vd_lifecycle_action {
  VD_ACTION_NONE = 0,                 ///< No timer or process action required.
  VD_ACTION_CANCEL_DESTROY = 1,       ///< Cancel any pending destroy timer.
  VD_ACTION_KEEP_ANCHOR = 2,          ///< Cancel any destroy timer and hold display persistently as headless anchor.
  VD_ACTION_SCHEDULE_DESTROY = 3,     ///< Arm destroy timer for `delay_seconds`.
  VD_ACTION_DESTROY_NOW = 4,          ///< Cancel any timer and terminate vd_helper immediately.
  VD_ACTION_CLEANUP_DEAD_HELPER = 5,  ///< Cancel any timer and clear dead helper state/pipes.
} vd_lifecycle_action_t;

typedef struct vd_display_probe {
  uint32_t display_id;
  uint32_t vendor_id;
  uint32_t model_id;
  bool is_online;
  bool is_builtin;
} vd_display_probe_t;

typedef struct vd_lifecycle_env {
  bool virtual_display_enabled;     ///< True when host policy allows virtual display anchor.
  bool has_physical_display;        ///< True when at least one non-virtual physical display is online.
  int warm_standby_seconds;         ///< Keep-alive delay when non-headless (<=0 destroys immediately).
  int physical_attach_grace_seconds; ///< Grace delay when physical display attaches while anchored (<=0 destroys immediately).
} vd_lifecycle_env_t;

typedef struct vd_lifecycle_transition {
  vd_lifecycle_state_t prev_state;
  vd_lifecycle_state_t next_state;
  vd_lifecycle_action_t action;
  int delay_seconds;
} vd_lifecycle_transition_t;

typedef struct vd_lifecycle_machine {
  vd_lifecycle_state_t state;
  bool virtual_display_enabled;
  int warm_standby_seconds;
  int physical_attach_grace_seconds;
} vd_lifecycle_machine_t;

static inline const char *vd_lifecycle_state_name(vd_lifecycle_state_t state) {
  switch (state) {
    case VD_STATE_INACTIVE:
      return "inactive";
    case VD_STATE_ACTIVE_STREAMING:
      return "active_streaming";
    case VD_STATE_HEADLESS_ANCHOR:
      return "headless_anchor";
    case VD_STATE_WARM_STANDBY:
      return "warm_standby";
    default:
      return "unknown";
  }
}

static inline const char *vd_lifecycle_action_name(vd_lifecycle_action_t action) {
  switch (action) {
    case VD_ACTION_NONE:
      return "none";
    case VD_ACTION_CANCEL_DESTROY:
      return "cancel_destroy";
    case VD_ACTION_KEEP_ANCHOR:
      return "keep_anchor";
    case VD_ACTION_SCHEDULE_DESTROY:
      return "schedule_destroy";
    case VD_ACTION_DESTROY_NOW:
      return "destroy_now";
    case VD_ACTION_CLEANUP_DEAD_HELPER:
      return "cleanup_dead_helper";
    default:
      return "unknown";
  }
}

/**
 * @brief Classify whether a single online CoreGraphics display is a physical non-virtual monitor.
 */
static inline bool vd_is_physical_display(const vd_display_probe_t *probe, uint32_t own_virtual_display_id) {
  if (!probe || probe->display_id == 0 || !probe->is_online) {
    return false;
  }
  if (own_virtual_display_id != 0 && probe->display_id == own_virtual_display_id) {
    return false;
  }
  // Exclude Mizar's own virtual displays by fixed vendor ID.
  if (probe->vendor_id == MIZAR_VD_VENDOR_ID) {
    return false;
  }
  // Built-in displays (MacBook / iMac panels) are always physical.
  if (probe->is_builtin) {
    return true;
  }
  // Exclude macOS headless synthetic/unknown fallback framebuffers.
  if (probe->vendor_id == MIZAR_VD_MACOS_UNKNOWN_VENDOR_ID ||
      (probe->vendor_id == 0u && probe->model_id == 0u)) {
    return false;
  }
  return true;
}

/**
 * @brief Return true if any probed display is a physical non-virtual display.
 */
static inline bool vd_has_physical_display(
  const vd_display_probe_t *probes,
  size_t count,
  uint32_t own_virtual_display_id
) {
  if (!probes || count == 0) {
    return false;
  }
  for (size_t i = 0; i < count; ++i) {
    if (vd_is_physical_display(&probes[i], own_virtual_display_id)) {
      return true;
    }
  }
  return false;
}

/**
 * @brief Initialize the virtual display lifecycle state machine with default settings.
 */
static inline void vd_lifecycle_init(vd_lifecycle_machine_t *machine) {
  if (!machine) {
    return;
  }
  machine->state = VD_STATE_INACTIVE;
  machine->virtual_display_enabled = true;
  machine->warm_standby_seconds = MIZAR_VD_DEFAULT_WARM_STANDBY_SECONDS;
  machine->physical_attach_grace_seconds = MIZAR_VD_DEFAULT_PHYSICAL_ATTACH_GRACE_SECONDS;
}

/**
 * @brief Advance the virtual display lifecycle state machine for one event and environment snapshot.
 */
static inline vd_lifecycle_transition_t vd_lifecycle_step(
  vd_lifecycle_machine_t *machine,
  vd_lifecycle_event_t event,
  const vd_lifecycle_env_t *env_in
) {
  vd_lifecycle_transition_t result;
  result.prev_state = machine ? machine->state : VD_STATE_INACTIVE;
  result.next_state = result.prev_state;
  result.action = VD_ACTION_NONE;
  result.delay_seconds = 0;

  if (!machine) {
    return result;
  }

  vd_lifecycle_env_t env;
  if (env_in) {
    env = *env_in;
    machine->virtual_display_enabled = env.virtual_display_enabled;
    if (env.warm_standby_seconds >= 0) {
      machine->warm_standby_seconds = env.warm_standby_seconds;
    }
    if (env.physical_attach_grace_seconds >= 0) {
      machine->physical_attach_grace_seconds = env.physical_attach_grace_seconds;
    }
  } else {
    env.virtual_display_enabled = machine->virtual_display_enabled;
    env.has_physical_display = false;
    env.warm_standby_seconds = machine->warm_standby_seconds;
    env.physical_attach_grace_seconds = machine->physical_attach_grace_seconds;
  }

  switch (event) {
    case VD_EVENT_DISPLAY_ACTIVATED:
      machine->state = VD_STATE_ACTIVE_STREAMING;
      result.next_state = machine->state;
      result.action = VD_ACTION_CANCEL_DESTROY;
      return result;

    case VD_EVENT_STREAMING_STARTED:
      if (machine->state == VD_STATE_INACTIVE) {
        result.action = VD_ACTION_NONE;
        return result;
      }
      machine->state = VD_STATE_ACTIVE_STREAMING;
      result.next_state = machine->state;
      result.action = VD_ACTION_CANCEL_DESTROY;
      return result;

    case VD_EVENT_STREAMING_STOPPED:
      if (machine->state == VD_STATE_INACTIVE) {
        result.action = VD_ACTION_NONE;
        return result;
      }
      if (!env.virtual_display_enabled) {
        machine->state = VD_STATE_INACTIVE;
        result.next_state = machine->state;
        result.action = VD_ACTION_DESTROY_NOW;
        return result;
      }
      if (!env.has_physical_display) {
        machine->state = VD_STATE_HEADLESS_ANCHOR;
        result.next_state = machine->state;
        result.action = VD_ACTION_KEEP_ANCHOR;
        return result;
      }
      if (env.warm_standby_seconds > 0) {
        machine->state = VD_STATE_WARM_STANDBY;
        result.next_state = machine->state;
        result.action = VD_ACTION_SCHEDULE_DESTROY;
        result.delay_seconds = env.warm_standby_seconds;
        return result;
      }
      machine->state = VD_STATE_INACTIVE;
      result.next_state = machine->state;
      result.action = VD_ACTION_DESTROY_NOW;
      return result;

    case VD_EVENT_STANDBY_TIMEOUT:
      if (machine->state != VD_STATE_WARM_STANDBY) {
        result.action = VD_ACTION_NONE;
        return result;
      }
      // If the physical display was unplugged before the timer fired and policy allows it,
      // promote to headless anchor rather than dropping the host to zero displays.
      if (env.virtual_display_enabled && !env.has_physical_display) {
        machine->state = VD_STATE_HEADLESS_ANCHOR;
        result.next_state = machine->state;
        result.action = VD_ACTION_KEEP_ANCHOR;
        return result;
      }
      machine->state = VD_STATE_INACTIVE;
      result.next_state = machine->state;
      result.action = VD_ACTION_DESTROY_NOW;
      return result;

    case VD_EVENT_POLICY_CHANGED:
      if (machine->state == VD_STATE_INACTIVE || machine->state == VD_STATE_ACTIVE_STREAMING) {
        // Never tear down an active stream mid-flight; new policy applies on disconnect.
        result.action = VD_ACTION_NONE;
        return result;
      }
      if (!env.virtual_display_enabled) {
        machine->state = VD_STATE_INACTIVE;
        result.next_state = machine->state;
        result.action = VD_ACTION_DESTROY_NOW;
        return result;
      }
      if (machine->state == VD_STATE_WARM_STANDBY && !env.has_physical_display) {
        machine->state = VD_STATE_HEADLESS_ANCHOR;
        result.next_state = machine->state;
        result.action = VD_ACTION_KEEP_ANCHOR;
        return result;
      }
      result.action = VD_ACTION_NONE;
      return result;

    case VD_EVENT_TOPOLOGY_CHANGED:
      if (machine->state == VD_STATE_HEADLESS_ANCHOR) {
        if (!env.virtual_display_enabled) {
          machine->state = VD_STATE_INACTIVE;
          result.next_state = machine->state;
          result.action = VD_ACTION_DESTROY_NOW;
          return result;
        }
        if (env.has_physical_display) {
          if (env.physical_attach_grace_seconds > 0) {
            machine->state = VD_STATE_WARM_STANDBY;
            result.next_state = machine->state;
            result.action = VD_ACTION_SCHEDULE_DESTROY;
            result.delay_seconds = env.physical_attach_grace_seconds;
            return result;
          }
          machine->state = VD_STATE_INACTIVE;
          result.next_state = machine->state;
          result.action = VD_ACTION_DESTROY_NOW;
          return result;
        }
      } else if (machine->state == VD_STATE_WARM_STANDBY) {
        if (env.virtual_display_enabled && !env.has_physical_display) {
          machine->state = VD_STATE_HEADLESS_ANCHOR;
          result.next_state = machine->state;
          result.action = VD_ACTION_KEEP_ANCHOR;
          return result;
        }
      }
      result.action = VD_ACTION_NONE;
      return result;

    case VD_EVENT_EXPLICIT_DESTROY:
      machine->state = VD_STATE_INACTIVE;
      result.next_state = machine->state;
      result.action = (result.prev_state == VD_STATE_INACTIVE) ? VD_ACTION_NONE : VD_ACTION_DESTROY_NOW;
      return result;

    case VD_EVENT_HELPER_EXITED:
      machine->state = VD_STATE_INACTIVE;
      result.next_state = machine->state;
      result.action = (result.prev_state == VD_STATE_INACTIVE) ? VD_ACTION_NONE : VD_ACTION_CLEANUP_DEAD_HELPER;
      return result;
  }

  return result;
}

#ifdef __cplusplus
}
#endif
