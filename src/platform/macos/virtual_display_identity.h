/**
 * @file src/platform/macos/virtual_display_identity.h
 * @brief Permanent CGVirtualDisplay identity contract for Mizar (C, usable from ObjC/C/C++).
 *
 * macOS derives the persistent identity of a CGVirtualDisplay from
 * (vendorID, productID, serialNum):
 * - WindowServer remembers per-identity mode/arrangement choices.
 * - ColorSync writes one ICC profile per identity into
 *   /Library/ColorSync/Profiles/Displays and one Device.mntr.* entry per
 *   identity into /Library/Caches/ColorSync/com.apple.colorsync.devices.
 *
 * PERMANENT STABILITY CONTRACT (locked before first public release — do not change):
 * - vendorID / productID / serialNum MUST be identical across sessions,
 *   process restarts, and macOS reboots for the same logical display.
 * - FORBIDDEN sources: arc4random()/rand(), PID, timestamps, connection
 *   sequence numbers, temporary session IDs, pointer values, HDR/depth flags.
 *   Any of these mints a brand-new "physical monitor" per connection, so
 *   ColorSync entries accumulate unboundedly and queries such as
 *   ColorSyncXPCProfileCacheQuery / ColorSyncDeviceRegistryCopyInfo stall
 *   Activity Monitor, System Settings > Displays, and BetterDisplay.
 * - CGDirectDisplayID (displayID) is a VOLATILE runtime handle. It changes
 *   on every creation by design and MUST NOT be treated as persistent
 *   identity or persisted anywhere.
 *
 * MULTI-DISPLAY NOTE: Mizar currently supports a single concurrent virtual
 * display, so every display uses MIZAR_VD_PRIMARY_SLOT. If concurrent
 * virtual displays are ever added, each stable logical slot MUST map to a
 * distinct stable serial via mizar_vd_serial_for_slot(slot) — same slot
 * after reconnect MUST yield the same serial, still with no randomness.
 */
#pragma once

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/** Display name shown by macOS WindowServer / System Settings / ColorSync. */
#define MIZAR_VD_DISPLAY_NAME "Mizar Virtual Display"

/** Fixed vendor ID stamped on every Mizar virtual display ("MZ" = 0x4D5A). */
#define MIZAR_VD_VENDOR_ID 0x4D5Au

/** Fixed product ID shared by all native 1x Mizar virtual display geometries. */
#define MIZAR_VD_NATIVE_PRODUCT_ID 0x4D01u

/**
 * @brief Bounded deterministic product-ID pool for HiDPI virtual displays.
 * @details Maps all HiDPI (logical, backing) geometries into a fixed pool so
 * ColorSync entries stay strictly capped (at most POOL_SIZE HiDPI records + 1
 * native record) even under arbitrary window resizing or scale sweeps.
 */
#define MIZAR_VD_HIDPI_PRODUCT_ID_BASE 0x10000000u
#define MIZAR_VD_HIDPI_PRODUCT_ID_POOL_SIZE 32u

/**
 * @brief Serial-number base ("MZR\0" = 0x4D5A5200). Slot N maps to (BASE + 1 + N).
 * @details Slot 0 (MIZAR_VD_PRIMARY_SLOT) yields 0x4D5A5201 ("MZR\x01").
 * This value is permanently locked for Mizar so ColorSync / WindowServer reuse
 * a single persistent record per logical slot across restarts and reboots.
 */
#define MIZAR_VD_SERIAL_BASE 0x4D5A5200u

/** Logical slot of the single virtual display Mizar manages today. */
#define MIZAR_VD_PRIMARY_SLOT 0u

/** Maximum logical slot index this scheme supports (base + 1 + slot must not wrap). */
#define MIZAR_VD_MAX_SLOT 0xFEu

/**
 * @brief Map a stable logical display slot to a stable serial number.
 * @param slot Stable logical slot (0 for the primary display). Must be
 *        <= MIZAR_VD_MAX_SLOT. Callers must pass a value that is stable
 *        across reconnects/restarts for the same logical display.
 * @return Deterministic serial number. Pure function of slot: no randomness,
 *         no PID, no clock. Out-of-range slots saturate at the max serial.
 */
static inline uint32_t mizar_vd_serial_for_slot(uint32_t slot) {
  if (slot > MIZAR_VD_MAX_SLOT) {
    slot = MIZAR_VD_MAX_SLOT;
  }
  return MIZAR_VD_SERIAL_BASE + 1u + slot;
}

#ifdef __cplusplus
}
#endif
