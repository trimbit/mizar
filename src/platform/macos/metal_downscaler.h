/**
 * @file src/platform/macos/metal_downscaler.h
 * @brief High-clarity Metal Performance Shaders (MPS) downscaler for macOS fractional HiDPI capture.
 *
 * When a macOS virtual or Retina display has a 2x backing framebuffer larger than the target stream
 * resolution (for example 1920x1080 @ 1.5x -> 2560x1440 backing -> 1920x1080 stream), letting
 * ScreenCaptureKit downscale internally produces visibly soft text edges. Capturing the native
 * backing BiPlanar YCbCr buffer (NV12/P010/4:4:4) and downscaling the luma plane with
 * `MPSImageLanczosScale` on Apple Silicon UMA preserves text sharpness while staying zero-copy
 * into VideoToolbox (no VTPixelTransfer pass).
 *
 * Exact 1.0x and 2.0x streams (`source == target`) bypass this path completely.
 */
#pragma once

#include <stdbool.h>
#include <stdint.h>

#include <CoreMedia/CoreMedia.h>
#include <CoreVideo/CoreVideo.h>

#ifdef __cplusplus
extern "C" {
#endif

/**
 * @brief Selected host-side downscale mode for a capture session.
 */
typedef enum macos_downscale_mode_e {
  MACOS_DOWNSCALE_NONE = 0,      ///< Bypass Metal downscale (source == target, unsupported format, or SCK direct fallback).
  MACOS_DOWNSCALE_LANCZOS = 1,   ///< MPSImageLanczosScale on luma (+ chroma for 4:4:4), MPSImageBilinearScale on 4:2:0 chroma.
  MACOS_DOWNSCALE_BILINEAR = 2,  ///< MPSImageBilinearScale on both planes (ultra-low GPU cost for high-fps 5K->4K).
} macos_downscale_mode_e;

/**
 * @brief Optional runtime override (typically parsed from `MIZAR_MACOS_DOWNSCALE`, falling back to `LUMEN_MACOS_DOWNSCALE`).
 */
typedef enum macos_downscale_override_e {
  MACOS_DOWNSCALE_OVERRIDE_AUTO = 0,
  MACOS_DOWNSCALE_OVERRIDE_OFF = 1,
  MACOS_DOWNSCALE_OVERRIDE_LANCZOS = 2,
  MACOS_DOWNSCALE_OVERRIDE_BILINEAR = 3,
} macos_downscale_override_e;

/**
 * @brief Resolved ScreenCaptureKit capture geometry and Metal downscaler plan.
 */
typedef struct macos_metal_downscale_plan_t {
  macos_downscale_mode_e mode;
  int sck_width;      ///< Width to pass to SCStreamConfiguration.width.
  int sck_height;     ///< Height to pass to SCStreamConfiguration.height.
  int target_width;   ///< Final stream width delivered downstream.
  int target_height;  ///< Final stream height delivered downstream.
} macos_metal_downscale_plan_t;

/**
 * @brief Parse `MIZAR_MACOS_DOWNSCALE` override string (`auto`, `off`, `lanczos`, `bilinear`).
 */
macos_downscale_override_e macos_metal_downscale_parse_override(const char *value);

/**
 * @brief Read `MIZAR_MACOS_DOWNSCALE` (or legacy `LUMEN_MACOS_DOWNSCALE`) from the process environment.
 */
macos_downscale_override_e macos_metal_downscale_env_override(void);

/**
 * @brief Human-readable short label for logging (`none`, `metal-lanczos`, `metal-bilinear`).
 */
const char *macos_metal_downscale_mode_name(macos_downscale_mode_e mode);

/**
 * @brief Check whether a CoreVideo pixel format is supported for zero-copy Metal BiPlanar downscaling.
 *
 * Supports 8-bit and 10-bit BiPlanar 4:2:0 and 4:4:4 (video range and full range).
 */
bool macos_metal_downscale_supports_format(OSType pixel_format);

/**
 * @brief Decide whether ScreenCaptureKit should capture at source backing size and downscale in Metal.
 *
 * Pure policy function with no GPU/OS side effects so it can be unit-tested deterministically.
 */
macos_metal_downscale_plan_t macos_metal_downscale_resolve(
  int source_width,
  int source_height,
  int target_width,
  int target_height,
  int fps,
  OSType pixel_format,
  macos_downscale_override_e override_mode
);

typedef struct macos_metal_downscaler_t macos_metal_downscaler_t;

/**
 * @brief Create a reference-counted Metal downscaler for the given target geometry and format.
 *
 * Returns NULL if Metal/MPS is unavailable, mode is MACOS_DOWNSCALE_NONE, or parameters are invalid.
 */
macos_metal_downscaler_t *macos_metal_downscaler_create(
  int target_width,
  int target_height,
  OSType pixel_format,
  macos_downscale_mode_e mode
);

/**
 * @brief Increment reference count (thread-safe). Returns the same pointer (or NULL).
 */
macos_metal_downscaler_t *macos_metal_downscaler_retain(macos_metal_downscaler_t *downscaler);

/**
 * @brief Decrement reference count and destroy when it reaches zero (thread-safe).
 */
void macos_metal_downscaler_release(macos_metal_downscaler_t *downscaler);

/**
 * @brief Downscale a CoreVideo BiPlanar pixel buffer into a pooled Metal-compatible target buffer.
 *
 * Propagates CoreVideo colorimetry attachments from `src_buffer` to the returned buffer.
 * Caller owns the returned `CVPixelBufferRef` and must release it with `CVPixelBufferRelease()`.
 * Returns NULL on failure.
 */
CVPixelBufferRef macos_metal_downscaler_scale_pixel_buffer(
  macos_metal_downscaler_t *downscaler,
  CVPixelBufferRef src_buffer
);

/**
 * @brief Downscale a ScreenCaptureKit `CMSampleBufferRef` into a new target-sized `CMSampleBufferRef`.
 *
 * Preserves original presentation timing info, propagates CoreVideo colorimetry attachments, and
 * rescales `SCStreamFrameInfoDirtyRects` into target pixel coordinates so downstream dirty-area
 * telemetry remains accurate.
 *
 * If `src_sample` already matches `(target_width, target_height)`, returns a retained reference to
 * `src_sample` directly. Caller owns the returned `CMSampleBufferRef` and must `CFRelease()` it.
 * Returns NULL on failure.
 */
CMSampleBufferRef macos_metal_downscaler_scale_sample_buffer(
  macos_metal_downscaler_t *downscaler,
  CMSampleBufferRef src_sample
);

#ifdef __cplusplus
}  // extern "C"
#endif
