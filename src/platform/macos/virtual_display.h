/**
 * @file src/platform/macos/virtual_display.h
 * @brief Declarations for CGVirtualDisplay-based virtual display management on macOS.
 */
#pragma once

#ifdef __cplusplus
extern "C" {
#endif

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#include "virtual_display_lifecycle.h"

/**
 * @brief Create a virtual display with the specified resolution, refresh rate, and optional HDR/EDR mode.
 * @param stream_width Client stream width in pixels.
 * @param stream_height Client stream height in pixels.
 * @param fps Refresh rate in Hz.
 * @param logical_width Logical desktop width in points.
 * @param logical_height Logical desktop height in points.
 * @param backing_width Retina backing width in pixels.
 * @param backing_height Retina backing height in pixels.
 * @param product_id Stable vendor/product identity for mode preference isolation.
 * @param enable_hdr When true, configure PQ/EDR HDR modes (transferFunction=1, P3 primaries, isReference=YES).
 * @return The CGDirectDisplayID of the created display, or 0 on failure.
 */
uint32_t virtual_display_create(int stream_width, int stream_height, int fps,
                                int logical_width, int logical_height,
                                int backing_width, int backing_height,
                                uint32_t product_id, bool enable_hdr);

/**
 * @brief Create or reuse a warm virtual display matching the requested parameters.
 * @param out_reused Optional output set to true when an existing healthy warm display was reused.
 * @return The CGDirectDisplayID of the active display, or 0 on failure.
 */
uint32_t virtual_display_create_ex(int stream_width, int stream_height, int fps,
                                   int logical_width, int logical_height,
                                   int backing_width, int backing_height,
                                   uint32_t product_id, bool enable_hdr,
                                   bool *out_reused);

/**
 * @brief Create, reuse, or reshape an existing warm/anchored virtual display in-place.
 * @param out_reused Optional output set to true when an existing healthy virtual display was reused.
 * @param out_reshaped Optional output set to true when the reused display was reshaped in-place
 *                     to a new geometry or refresh rate (requiring SCK geometry confirmation).
 * @return The CGDirectDisplayID of the active display, or 0 on failure.
 */
uint32_t virtual_display_create_ex2(int stream_width, int stream_height, int fps,
                                    int logical_width, int logical_height,
                                    int backing_width, int backing_height,
                                    uint32_t product_id, bool enable_hdr,
                                    bool *out_reused,
                                    bool *out_reshaped);

/**
 * @brief Resize the active virtual display in-place when possible, falling back to recreation.
 * @return The CGDirectDisplayID of the resized display, or 0 on failure.
 */
uint32_t virtual_display_resize(int stream_width, int stream_height, int fps,
                                int logical_width, int logical_height,
                                int backing_width, int backing_height,
                                uint32_t product_id, bool enable_hdr);

/**
 * @brief Resize the active virtual display in-place when possible, falling back to in-lock recreation.
 * @param out_recreated Optional output set to true when recreation was used instead of in-place resize.
 * @param out_fallback_reason Optional buffer receiving a short ASCII reason when recreation was required.
 * @param fallback_reason_size Size of out_fallback_reason buffer in bytes.
 * @return The CGDirectDisplayID of the resized display, or 0 if inactive or on failure.
 */
uint32_t virtual_display_resize_ex(int stream_width, int stream_height, int fps,
                                   int logical_width, int logical_height,
                                   int backing_width, int backing_height,
                                   uint32_t product_id, bool enable_hdr,
                                   bool *out_recreated,
                                   char *out_fallback_reason,
                                   size_t fallback_reason_size);

/**
 * @brief Destroy the currently active virtual display immediately.
 */
void virtual_display_destroy(void);

/**
 * @brief Schedule destruction of the active virtual display after delay_seconds of inactivity,
 *        or retain it as a persistent headless anchor when no physical display is online and
 *        virtual_display policy is enabled.
 */
void virtual_display_schedule_destroy(int delay_seconds);

/**
 * @brief Cancel any pending delayed destruction timer and mark the display active for streaming.
 */
void virtual_display_cancel_destroy(void);

/**
 * @brief Update the runtime virtual display policy (enabled & no explicit physical output).
 *        When disabled while idle (headless anchor or warm standby), tears down immediately.
 */
void virtual_display_set_policy(bool virtual_display_enabled);

/**
 * @brief Notify the virtual display lifecycle state machine that streaming has started.
 */
void virtual_display_on_streaming_started(void);

/**
 * @brief Notify the virtual display lifecycle state machine that the last stream stopped.
 *        On a headless host with virtual_display enabled, keeps the display alive persistently
 *        as an anchor for in-place reuse; otherwise arms a bounded warm-standby destroy timer
 *        (or destroys immediately when disabled).
 */
void virtual_display_on_streaming_stopped(bool virtual_display_enabled, int warm_standby_seconds);

/**
 * @brief Return the current virtual display lifecycle state.
 */
vd_lifecycle_state_t virtual_display_get_lifecycle_state(void);

/**
 * @brief Return true if a virtual display creation or in-place reconfiguration is actively running
 *        or CoreGraphics has a display reconfiguration transaction in progress.
 */
bool virtual_display_is_reconfiguring(void);

/**
 * @brief Wait for any in-flight virtual display reconfiguration to complete and confirm
 *        CoreGraphics reports `display_id` as online with non-empty bounds matching its active mode.
 * @param display_id The CGDirectDisplayID to validate (0 returns false immediately).
 * @param timeout_ms Maximum bounded wait in milliseconds.
 * @return true when CoreGraphics confirmed the display is ready, false on invalid ID or timeout.
 */
bool virtual_display_wait_for_barrier(uint32_t display_id, int timeout_ms);

/**
 * @brief Invalidate any cached ScreenCaptureKit shareable content after display reshape/destroy.
 */
void macos_invalidate_sck_ready_content(void);

/**
 * @brief Poll ScreenCaptureKit until display_id is present with non-empty bounds matching the
 *        requested logical geometry (when expected_logical_w/h > 0).
 */
bool macos_wait_for_display_in_sck_geometry(uint32_t display_id,
                                            int expected_logical_w,
                                            int expected_logical_h,
                                            int timeout_ms);

/**
 * @brief Get the display ID of the currently active virtual display.
 * @return The CGDirectDisplayID, or 0 if no virtual display is active.
 */
uint32_t virtual_display_get_id(void);

/**
 * @brief Get the potential EDR headroom measured by vd_helper for the active virtual display.
 * @return Measured maximumPotentialExtendedDynamicRangeColorComponentValue, or 1.0 when SDR or inactive.
 */
double virtual_display_get_edr_headroom(void);

/**
 * @brief Get the actual active mode geometry created by vd_helper (reflects any 1x fallback).
 * @return true when a virtual display is active and outputs were populated, false otherwise.
 */
bool virtual_display_get_actual_mode(int *out_logical_width, int *out_logical_height,
                                     int *out_backing_width, int *out_backing_height);

/**
 * @brief Resolve the runtime config directory used for virtual display helper state files.
 *
 * Honors `MIZAR_CONFIG_DIR` when non-empty; otherwise defaults to
 * `$HOME/Library/Application Support/Mizar`.
 *
 * @return true if a non-empty path was written to out_buf, false otherwise.
 */
bool virtual_display_resolve_config_dir(char *out_buf, size_t out_buf_size);

#ifdef __cplusplus
}
#endif
