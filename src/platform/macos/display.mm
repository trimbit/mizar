/**
 * @file src/platform/macos/display.mm
 * @brief Definitions for display capture on macOS.
 */
// system includes
#include <atomic>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <iomanip>
#include <thread>

// local includes
#include "src/config.h"
#include "src/globals.h"
#include "src/logging.h"
#include "src/platform/common.h"
#include "src/platform/macos/av_img_t.h"
#include "src/platform/macos/capture_guard.h"
#include "src/platform/macos/hdr_capture.h"
#include "src/platform/macos/macos_colorimetry.h"
#include "src/platform/macos/metal_downscaler.h"
#include "src/platform/macos/misc.h"
#include "src/utility.h"
#import "src/platform/macos/sc_capture.h"
#include "src/platform/macos/sc_capture_pacing.h"
#include "src/platform/macos/virtual_display.h"
#include "src/platform/macos/virtual_display_barrier.h"
#include "src/platform/macos/virtual_display_identity.h"

// Avoid conflict between AVFoundation and libavutil both defining AVMediaType
#define AVMediaType AVMediaType_FFmpeg
#include "src/video.h"
#undef AVMediaType

namespace fs = std::filesystem;

namespace platf {
  using namespace std::literals;

  namespace {
    void fill_bgra_opaque_black(void *base, size_t bytes_per_row, int width, int height) {
      if (!base || width <= 0 || height <= 0) {
        return;
      }
      // Fill 32BGRA with opaque black (B=0, G=0, R=0, A=0xFF -> 0xFF000000 little-endian)
      // to prevent transparent/white-screen artifacts on Direct3D 11 / client decoders.
      constexpr uint32_t OPAQUE_BLACK_BGRA = 0xFF000000U;
      for (int row = 0; row < height; ++row) {
        auto *row_pixels = reinterpret_cast<uint32_t *>(static_cast<uint8_t *>(base) + row * bytes_per_row);
        std::fill_n(row_pixels, width, OPAQUE_BLACK_BGRA);
      }
    }

    void fill_planar_black(CVPixelBufferRef pixelBuffer, OSType pixelFormat) {
      const size_t planeCount = CVPixelBufferGetPlaneCount(pixelBuffer);
      const bool is_10bit = pixel_pitch_for_format(pixelFormat) == 2;
      void *yBase = CVPixelBufferGetBaseAddressOfPlane(pixelBuffer, 0);
      const size_t yBytes = CVPixelBufferGetBytesPerRowOfPlane(pixelBuffer, 0) * CVPixelBufferGetHeightOfPlane(pixelBuffer, 0);
      if (yBase && yBytes > 0) {
        std::memset(yBase, 0, yBytes);
      }
      if (planeCount > 1) {
        void *uvBase = CVPixelBufferGetBaseAddressOfPlane(pixelBuffer, 1);
        const size_t uvRowBytes = CVPixelBufferGetBytesPerRowOfPlane(pixelBuffer, 1);
        const size_t uvHeight = CVPixelBufferGetHeightOfPlane(pixelBuffer, 1);
        if (uvBase && uvRowBytes > 0 && uvHeight > 0) {
          if (is_10bit) {
            constexpr uint16_t NEUTRAL_CHROMA_10BIT = 0x8000U;
            const size_t elementsPerRow = uvRowBytes / sizeof(uint16_t);
            for (size_t row = 0; row < uvHeight; ++row) {
              auto *row_samples = reinterpret_cast<uint16_t *>(static_cast<uint8_t *>(uvBase) + row * uvRowBytes);
              std::fill_n(row_samples, elementsPerRow, NEUTRAL_CHROMA_10BIT);
            }
          } else {
            std::memset(uvBase, 0x80, uvRowBytes * uvHeight);
          }
        }
      }
    }

    bool is_supported_vt_pix_fmt(pix_fmt_e pix_fmt) {
      return pix_fmt == pix_fmt_e::nv12 ||
             pix_fmt == pix_fmt_e::p010 ||
             pix_fmt == pix_fmt_e::ayuv ||
             pix_fmt == pix_fmt_e::yuv444p16;
    }
  }

  /**
   * @brief Compute total dirty-rect area fraction from ScreenCaptureKit sample attachments.
   *
   * @return Area ratio clamped to [0.0, 1.0], or -1.0 when dirty-rect metadata is unavailable.
   */
  static float compute_dirty_area_ratio(CMSampleBufferRef sampleBuffer, std::int32_t width, std::int32_t height) {
    if (!sampleBuffer || width <= 0 || height <= 0) {
      return -1.0f;
    }
    CFArrayRef attachmentsArray = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, false);
    if (!attachmentsArray || CFArrayGetCount(attachmentsArray) <= 0) {
      return -1.0f;
    }
    CFDictionaryRef attachments = (CFDictionaryRef) CFArrayGetValueAtIndex(attachmentsArray, 0);
    if (!attachments || CFGetTypeID(attachments) != CFDictionaryGetTypeID()) {
      return -1.0f;
    }
    CFTypeRef dirtyRef = CFDictionaryGetValue(attachments, (__bridge const void *) SCStreamFrameInfoDirtyRects);
    if (!dirtyRef || CFGetTypeID(dirtyRef) != CFArrayGetTypeID()) {
      return -1.0f;
    }
    CFArrayRef dirtyRects = (CFArrayRef) dirtyRef;
    const CFIndex count = CFArrayGetCount(dirtyRects);
    double dirtyArea = 0.0;
    for (CFIndex i = 0; i < count; ++i) {
      CFTypeRef entry = CFArrayGetValueAtIndex(dirtyRects, i);
      if (!entry) {
        continue;
      }
      CGRect rect = CGRectZero;
      bool parsed = false;
      if (CFGetTypeID(entry) == CFDictionaryGetTypeID()) {
        parsed = CGRectMakeWithDictionaryRepresentation((CFDictionaryRef) entry, &rect);
      } else if ([(__bridge id) entry isKindOfClass:[NSValue class]]) {
        NSValue *val = (__bridge NSValue *) entry;
        if (std::strcmp([val objCType], @encode(CGRect)) == 0) {
          [val getValue:&rect];
          parsed = true;
        }
      }
      if (parsed && rect.size.width > 0.0 && rect.size.height > 0.0) {
        dirtyArea += static_cast<double>(rect.size.width) * static_cast<double>(rect.size.height);
      }
    }
    const double totalArea = static_cast<double>(width) * static_cast<double>(height);
    return static_cast<float>(std::clamp(dirtyArea / totalArea, 0.0, 1.0));
  }

  /**
   * @brief Process a CMSampleBuffer frame into an img_t for the encoder pipeline.
   * Shared between AVFoundation and ScreenCaptureKit capture backends.
   */
  static bool process_frame(CMSampleBufferRef sampleBuffer, img_t *img, int64_t *out_age_ns = nullptr) {
    // Check for valid pixel data before processing (SCK can deliver status frames without image content)
    CVPixelBufferRef pixBuf = CMSampleBufferGetImageBuffer(sampleBuffer);
    if (!pixBuf) {
      return false;
    }

    auto new_sample_buffer = std::make_shared<av_sample_buf_t>(sampleBuffer);
    auto new_pixel_buffer = std::make_shared<av_pixel_buf_t>(new_sample_buffer->buf);

    auto av_img = (av_img_t *) img;

    auto old_data_retainer = std::make_shared<temp_retain_av_img_t>(
      av_img->sample_buffer,
      av_img->pixel_buffer,
      img->data
    );

    av_img->sample_buffer = new_sample_buffer;
    av_img->pixel_buffer = new_pixel_buffer;

    // The zero copy encode path reads the CVPixelBufferRef itself, so taking the CPU base address
    // here would lock the IOSurface on every captured frame for nothing.
    img->data = requires_cpu_copy(new_pixel_buffer->buf) ? new_pixel_buffer->data() : nullptr;

    fill_img_geometry(img, new_pixel_buffer->buf);
    img->dirty_area_ratio = compute_dirty_area_ratio(sampleBuffer, img->width, img->height);
    const auto steady_now = std::chrono::steady_clock::now();
    const CMTime host_now = CMClockGetTime(CMClockGetHostTimeClock());
    const CMTime sample_pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer);
    const bool pts_valid = CMTIME_IS_NUMERIC(host_now) && CMTIME_IS_NUMERIC(sample_pts);
    const int64_t age_ns = macos_sck_pts_age_ns(
      pts_valid ? CMTimeGetSeconds(host_now) : 0.0,
      pts_valid ? CMTimeGetSeconds(sample_pts) : 0.0,
      pts_valid
    );
    if (out_age_ns) {
      *out_age_ns = age_ns;
    }
    img->frame_timestamp = steady_now - std::chrono::nanoseconds(age_ns);

    old_data_retainer = nullptr;
    return true;
  }

  // ── ScreenCaptureKit capture backend (macOS 14+) ────────────────────

  /**
   * @brief Look up how much EDR headroom the screen being captured can reach.
   *
   * Queries AppKit `NSScreen.screens` (with a brief retry for newly activated virtual displays)
   * without calling `dispatch_sync(main_queue)` so headless/no-tray runs never deadlock. When the
   * target is Mizar's active virtual display and AppKit has not refreshed yet (or no tray runloop
   * is running), falls back to the EDR headroom measured directly by `vd_helper`.
   *
   * @param display_id The CoreGraphics display being captured.
   * @return The screen's maximum potential EDR headroom, or 1.0 when SDR-only.
   */
  static double display_potential_edr(CGDirectDisplayID display_id) {
    const bool is_virtual_display = (display_id != 0 && display_id == platf::virtual_display_get_id());
    if (is_virtual_display) {
      const double vd_edr = platf::virtual_display_get_edr_headroom();
      if (vd_edr > 1.0) {
        BOOST_LOG(info) << "Using vd_helper-measured EDR headroom ("sv << vd_edr
                        << "x) for virtual display "sv << display_id;
        return vd_edr;
      }
      return 1.0;
    }

    double found_edr = 1.0;
    bool found_screen = false;
    for (NSScreen *screen in [NSScreen screens]) {
      const NSNumber *screen_number = screen.deviceDescription[@"NSScreenNumber"];
      if (screen_number.unsignedIntValue == display_id) {
        found_screen = true;
        found_edr = screen.maximumPotentialExtendedDynamicRangeColorComponentValue;
        break;
      }
    }

    if (!found_screen) {
      BOOST_LOG(warning) << "Display "sv << display_id << " has no AppKit screen; assuming it cannot display HDR"sv;
      return 1.0;
    }

    return found_edr;
  }

  struct sc_display_t: public display_t {
    SCCapture *sc_capture {};  ///< ScreenCaptureKit capture object driving this display backend.
    CGDirectDisplayID display_id {};  ///< Output display being captured.
    bool virtual_display {};  ///< Whether `display_id` is the virtual display.

    /**
     * @brief True when the captured picture is an HDR one.
     *
     * Set once while the capture is configured, because the screen's capability and the configured
     * dynamic range are both settled there. See `is_hdr()`.
     */
    bool hdr_capture {};

    /**
     * @brief The captured screen's potential EDR headroom when the capture was configured.
     */
    double maximum_potential_edr {1.0};

    /**
     * @brief Report whether the captured picture carries HDR.
     *
     * macOS has no HDR display mode to query, so this is the decision taken when the capture was
     * configured: an HDR dynamic range was asked for, the machine can deliver one, the screen reports
     * EDR headroom above unity, and the client negotiated a 10 bit dynamic range.
     *
     * @return True when captured frames are PQ-encoded Rec.2100 samples.
     */
    bool is_hdr() override {
      return hdr_capture;
    }

    [[nodiscard]] std::uint32_t native_display_id() const override {
      return static_cast<std::uint32_t>(display_id);
    }

    [[nodiscard]] bool is_virtual_display() const override {
      return virtual_display;
    }

    /**
     * @brief Find out whether the picture has borders in a frame of this size.
     *
     * The Metal downscaler fills the frame, as it only takes sizes of nearly the same shape.
     * ScreenCaptureKit keeps the shape of the display and centers it.
     */
    void update_picture_size() {
      const int source_width = sc_capture.sourceWidth;
      const int source_height = sc_capture.sourceHeight;
      const auto downscale = macos_metal_downscale_resolve(
        source_width,
        source_height,
        width,
        height,
        sc_capture.frameRate,
        sc_capture.pixelFormat,
        macos_metal_downscale_env_override()
      );
      const auto picture = video::fit_source_in_frame(source_width, source_height, width, height);
      const bool borders = downscale.mode == MACOS_DOWNSCALE_NONE && (picture.width != width || picture.height != height);
      picture_width = borders ? picture.width : 0;
      picture_height = borders ? picture.height : 0;
    }

    bool try_live_resize(int target_width, int target_height) override {
      if (!sc_capture || display_id == 0 || target_width <= 0 || target_height <= 0) {
        return false;
      }
      if (display_id == platf::virtual_display_get_id()) {
        if (!::virtual_display_wait_for_barrier(display_id, 1500)) {
          BOOST_LOG(warning) << "Virtual display "sv << display_id
                             << " did not confirm CoreGraphics reconfiguration before live resize; falling back to full reinit"sv;
          return false;
        }
      }
      const CGRect bounds = CGDisplayBounds(display_id);
      const vd_capture_target_check_t check {
        .display_id = static_cast<std::uint32_t>(display_id),
        .is_online = CGDisplayIsOnline(display_id) ? true : false,
        .bounds_width = (!CGRectIsEmpty(bounds) && std::isfinite(bounds.size.width)) ? (int) std::llround(bounds.size.width) : 0,
        .bounds_height = (!CGRectIsEmpty(bounds) && std::isfinite(bounds.size.height)) ? (int) std::llround(bounds.size.height) : 0,
        .target_width = target_width,
        .target_height = target_height,
        .reconfig_barrier_active = (display_id == platf::virtual_display_get_id() && ::virtual_display_is_reconfiguring()),
      };
      if (![sc_capture isStreamActive] || !vd_capture_target_is_valid(&check)) {
        return false;
      }
      if (![sc_capture updateCaptureWidth:target_width height:target_height]) {
        BOOST_LOG(warning) << "ScreenCaptureKit live resize to "sv << target_width << 'x' << target_height
                           << " failed for display "sv << display_id << "; falling back to full reinit"sv;
        return false;
      }
      width = target_width;
      height = target_height;
      env_width = target_width;
      env_height = target_height;
      update_picture_size();
      // vd_helper has validated the new mode, while CoreGraphics in this process may still report the
      // previous one right after an in-place resize, which would skew pointer mapping.
      int vd_log_w = 0, vd_log_h = 0, vd_back_w = 0, vd_back_h = 0;
      if (display_id != 0 && display_id == platf::virtual_display_get_id() &&
          ::virtual_display_get_actual_mode(&vd_log_w, &vd_log_h, &vd_back_w, &vd_back_h) &&
          vd_log_w > 0 && vd_log_h > 0) {
        logical_width = vd_log_w;
        logical_height = vd_log_h;
      } else if (auto mode = CGDisplayCopyDisplayMode(display_id)) {
        logical_width = (int) CGDisplayModeGetWidth(mode);
        logical_height = (int) CGDisplayModeGetHeight(mode);
        CFRelease(mode);
      }
      BOOST_LOG(info) << "ScreenCaptureKit live resized display "sv << display_id
                      << " to "sv << target_width << 'x' << target_height
                      << " (logical="sv << logical_width << 'x' << logical_height << ')';
      return true;
    }

    /**
     * @brief Fill in the HDR10 metadata for a captured macOS screen.
     *
     * macOS publishes no mastering display or content light level metadata for a screen, so the
     * mastering block is written from the BT.2020 specification and the luminances come from
     * `macos_hdr::mastering_defaults()`.
     *
     * @param metadata The metadata to fill in, in the units `video.cpp` writes into the encoder.
     * @return True, because the synthesised values are always usable.
     */
    bool get_hdr_metadata(SS_HDR_METADATA &metadata) override {
      const auto defaults = macos_hdr::mastering_defaults(maximum_potential_edr, macos_hdr::mastering_config_t {
                                                                   .max_luminance_nits = config::video.vt.hdr_max_luminance_macos,
                                                                   .min_luminance_nits = config::video.vt.hdr_min_luminance_macos,
                                                                   .max_cll_nits = config::video.vt.hdr_max_cll_macos,
                                                                   .max_fall_nits = config::video.vt.hdr_max_fall_macos,
                                                                 });

      // Chromaticities travel as integers normalised to 50000, the peak luminance in nits and the
      // black luminance in ten-thousandths of a nit, which is what `video.cpp` turns back into the
      // rational values the encoder expects.
      macos_hdr::scale_chromaticity(macos_hdr::kBt2020RedX, macos_hdr::kBt2020RedY, metadata.displayPrimaries[0].x, metadata.displayPrimaries[0].y);
      macos_hdr::scale_chromaticity(macos_hdr::kBt2020GreenX, macos_hdr::kBt2020GreenY, metadata.displayPrimaries[1].x, metadata.displayPrimaries[1].y);
      macos_hdr::scale_chromaticity(macos_hdr::kBt2020BlueX, macos_hdr::kBt2020BlueY, metadata.displayPrimaries[2].x, metadata.displayPrimaries[2].y);
      macos_hdr::scale_chromaticity(macos_hdr::kWhitePointX, macos_hdr::kWhitePointY, metadata.whitePoint.x, metadata.whitePoint.y);

      metadata.maxDisplayLuminance = (std::uint16_t) std::llround(defaults.max_luminance_nits);
      metadata.minDisplayLuminance = (std::uint16_t) std::llround(defaults.min_luminance_nits * 10000.0);
      metadata.maxContentLightLevel = defaults.max_cll_nits;
      metadata.maxFrameAverageLightLevel = defaults.max_fall_nits;
      metadata.maxFullFrameLuminance = metadata.maxDisplayLuminance;

      BOOST_LOG(info) << "Synthesised HDR10 metadata for a macOS screen: peak "sv << defaults.max_luminance_nits << " nits, black "sv << defaults.min_luminance_nits << " nits, maxCLL "sv << defaults.max_cll_nits << " nits, maxFALL "sv << defaults.max_fall_nits << " nits"sv;
      return true;
    }

    /**
     * @brief Spacing between reports of skipped idle ScreenCaptureKit deliveries.
     */
    static constexpr std::chrono::seconds idle_report_interval {20};

    bool has_cold_start_delay() const override {
      return true;
    }

    ~sc_display_t() override {
      [sc_capture stopCapture];
    }

    capture_e capture(const push_captured_image_cb_t &push_captured_image_cb, const pull_free_image_cb_t &pull_free_image_cb, bool *cursor) override {
      sc_capture.showsCursor = *cursor;

      // ScreenCaptureKit delivers frames on its sample handler queue while the polling loop below
      // runs on the capture thread. Both paths touch the image pool owned by
      // video::captureThread(), so every callback goes through the guard to keep that pool single
      // threaded. The guard is owned by an object retained by the capture block, so a frame that
      // arrives after this function returns cannot call into destroyed callbacks.
      auto guard = [[SunshineCaptureCallbackGuard alloc] initWithPushCallback:push_captured_image_cb pullCallback:pull_free_image_cb];
      auto guard_detach = util::fail_guard([guard]() {
        [guard detach];
      });

      SCCapture *quiesce_capture = sc_capture;
      const int quiesce_cb = video::register_virtual_display_quiesce_callback([quiesce_capture]() {
        [quiesce_capture pauseCaptureCallbacks];
      });
      auto clear_quiesce_cb = util::fail_guard([quiesce_cb]() {
        video::remove_virtual_display_quiesce_callback(quiesce_cb);
      });

      struct sck_perf_stats_t {
        std::atomic<std::uint64_t> frames {0};
        std::atomic<std::int64_t> age_sum_us {0};
        std::atomic<std::int64_t> age_max_us {0};
      };
      auto perf_stats = std::make_shared<sck_perf_stats_t>();

      auto signal = [sc_capture captureVideo:^(CMSampleBufferRef sampleBuffer) {
        std::shared_ptr<img_t> img_out;
        if (![guard pullImage:&img_out]) {
          return false;
        }
        int64_t age_ns = 0;
        if (!process_frame(sampleBuffer, img_out.get(), &age_ns)) {
          return true;  // skip this frame but continue capturing
        }
        const int64_t age_us = age_ns / 1000;
        perf_stats->frames.fetch_add(1, std::memory_order_relaxed);
        perf_stats->age_sum_us.fetch_add(age_us, std::memory_order_relaxed);
        int64_t prev_max = perf_stats->age_max_us.load(std::memory_order_relaxed);
        while (age_us > prev_max && !perf_stats->age_max_us.compare_exchange_weak(prev_max, age_us, std::memory_order_relaxed)) {}
        if (![guard pushImage:&img_out captured:YES]) {
          return false;
        }
        return true;
      }];

      if (!signal) {
        BOOST_LOG(warning) << "SCCapture failed to start video capture; waking display and requesting reinitialization..."sv;
        platf::wake_display();
        std::this_thread::sleep_for(std::chrono::milliseconds(500));
        return capture_e::reinit;
      }

      if (NSString *cfgSummary = [sc_capture lastCaptureConfigSummary]) {
        if (const char *utf8 = cfgSummary.UTF8String) {
          BOOST_LOG(info) << "ScreenCaptureKit: active "sv << utf8;
        }
      }

      bool was_locked = platf::is_screen_locked();
      std::size_t expected_mode_w = 0;
      std::size_t expected_mode_h = 0;
      int vd_log_w = 0, vd_log_h = 0, vd_back_w = 0, vd_back_h = 0;
      if (display_id != 0 && display_id == platf::virtual_display_get_id() &&
          ::virtual_display_get_actual_mode(&vd_log_w, &vd_log_h, &vd_back_w, &vd_back_h) &&
          vd_back_w > 0 && vd_back_h > 0) {
        expected_mode_w = static_cast<std::size_t>(vd_back_w);
        expected_mode_h = static_cast<std::size_t>(vd_back_h);
      } else if (CGDisplayModeRef initial_mode = CGDisplayCopyDisplayMode(display_id)) {
        expected_mode_w = CGDisplayModeGetPixelWidth(initial_mode);
        expected_mode_h = CGDisplayModeGetPixelHeight(initial_mode);
        CFRelease(initial_mode);
      }
      std::uint64_t reported_idle_skips {};
      auto next_idle_report = std::chrono::steady_clock::now() + idle_report_interval;
      auto perf_window_start = std::chrono::steady_clock::now();
      std::uint64_t prev_perf_idle_skips = 0;
      std::uint64_t prev_perf_status_idle = 0;
      std::uint64_t prev_perf_status_other = 0;
      std::uint64_t prev_perf_null_pb = 0;
      std::uint64_t prev_perf_paced = 0;

      while (dispatch_semaphore_wait(signal, dispatch_time(DISPATCH_TIME_NOW, 50 * NSEC_PER_MSEC)) != 0) {
        // Immediately yield to the quiesce barrier before touching CoreGraphics or SCStream config.
        if (video::is_virtual_display_resize_in_flight()) {
          [sc_capture pauseCaptureCallbacks];
          return capture_e::reinit;
        }

        // ScreenCaptureKit keeps running across display mode changes; detect pixel-geometry changes
        // explicitly so the pipeline rebuilds against the new mode.
        if (expected_mode_w > 0 && expected_mode_h > 0) {
          if (CGDisplayModeRef cur_mode = CGDisplayCopyDisplayMode(display_id)) {
            const std::size_t cur_w = CGDisplayModeGetPixelWidth(cur_mode);
            const std::size_t cur_h = CGDisplayModeGetPixelHeight(cur_mode);
            CFRelease(cur_mode);
            if (cur_w != expected_mode_w || cur_h != expected_mode_h) {
              BOOST_LOG(info) << "macOS display mode changed to "sv << cur_w << 'x' << cur_h
                              << " (expected "sv << expected_mode_w << 'x' << expected_mode_h
                              << "); reinitializing capture"sv;
              [sc_capture pauseCaptureCallbacks];
              return capture_e::reinit;
            }
          }
        }

        // Check session shutdown before applying any live cursor/mode transitions so teardown
        // (e.g. restoring host cursor=on during disconnect) never triggers an unnecessary
        // ScreenCaptureKit reconfiguration or capture reinitialization.
        std::shared_ptr<img_t> probe_img;
        if (![guard pullImage:&probe_img]) {
          // Detach per-call frame callbacks while keeping SCStream lifetime owned by sc_display_t RAII.
          // Live-resize reuses the active stream; display switch or teardown destroys sc_display_t and stops it.
          [sc_capture pauseCaptureCallbacks];
          return capture_e::ok;
        }

        // Handle live cursor toggle. On macOS ScreenCaptureKit (especially virtual displays),
        // disabling the cursor live (YES -> NO) via updateConfiguration: succeeds cleanly,
        // whereas re-enabling it (NO -> YES) on a running stream causes SCStream to terminate
        // asynchronously via stream:didStopWithError: ~10-20ms later. Cleanly reinitialize
        // immediately on NO -> YES to avoid spurious stream-stop warnings and the 500ms retry stall.
        bool desired_cursor = *cursor;
        {
          std::lock_guard lg {display_cursor_mutex};
          desired_cursor = display_cursor;
        }
        if (sc_capture.showsCursor != desired_cursor) {
          *cursor = desired_cursor;
          if (desired_cursor) {
            BOOST_LOG(info) << "ScreenCaptureKit: reinitializing capture to enable host cursor"sv;
            [sc_capture stopCapture];
            return capture_e::reinit;
          }
          if (![sc_capture updateShowsCursor:NO]) {
            BOOST_LOG(warning) << "ScreenCaptureKit live cursor hide failed; reinitializing capture"sv;
            [sc_capture stopCapture];
            return capture_e::reinit;
          }
          BOOST_LOG(info) << "ScreenCaptureKit: hid host cursor live"sv;
        }

        const auto poll_now = std::chrono::steady_clock::now();
        const auto perf_elapsed_ms = std::chrono::duration_cast<std::chrono::milliseconds>(poll_now - perf_window_start).count();
        if (perf_elapsed_ms >= 5000) {
          const std::uint64_t delivered = perf_stats->frames.exchange(0, std::memory_order_relaxed);
          const int64_t age_sum = perf_stats->age_sum_us.exchange(0, std::memory_order_relaxed);
          const int64_t age_max = perf_stats->age_max_us.exchange(0, std::memory_order_relaxed);
          const auto total_idle_skips = (std::uint64_t) [sc_capture idleSampleBuffersSkipped];
          NSUInteger cur_status_idle = 0;
          NSUInteger cur_status_other = 0;
          NSUInteger cur_null_pb = 0;
          NSUInteger cur_paced = 0;
          NSInteger last_other_status = 0;
          [sc_capture getSkipStatsIdle:&cur_status_idle
                           otherStatus:&cur_status_other
                                nullPb:&cur_null_pb
                                 paced:&cur_paced
                       lastOtherStatus:&last_other_status];
          const auto window_idle_skips = total_idle_skips - prev_perf_idle_skips;
          const auto win_status_idle = (std::uint64_t) cur_status_idle - prev_perf_status_idle;
          const auto win_status_other = (std::uint64_t) cur_status_other - prev_perf_status_other;
          const auto win_null_pb = (std::uint64_t) cur_null_pb - prev_perf_null_pb;
          const auto win_paced = (std::uint64_t) cur_paced - prev_perf_paced;
          prev_perf_idle_skips = total_idle_skips;
          prev_perf_status_idle = (std::uint64_t) cur_status_idle;
          prev_perf_status_other = (std::uint64_t) cur_status_other;
          prev_perf_null_pb = (std::uint64_t) cur_null_pb;
          prev_perf_paced = (std::uint64_t) cur_paced;
          perf_window_start = poll_now;
          if (delivered >= 10) {
            const double sec = static_cast<double>(perf_elapsed_ms) / 1000.0;
            const double fps = static_cast<double>(delivered) / sec;
            const double avg_ms = static_cast<double>(age_sum) / static_cast<double>(delivered) / 1000.0;
            const double max_ms = static_cast<double>(age_max) / 1000.0;
            BOOST_LOG(info) << "ScreenCaptureKit: stats "sv
                            << std::fixed << std::setprecision(1) << sec << "s delivered="sv << delivered
                            << " ("sv << fps << " fps) sck_age="sv
                            << std::setprecision(2) << avg_ms << '/' << max_ms << "ms skipped_idle="sv << window_idle_skips
                            << " (idle="sv << win_status_idle
                            << " other="sv << win_status_other << '/' << static_cast<long>(last_other_status)
                            << " null_pb="sv << win_null_pb
                            << " paced="sv << win_paced
                            << " live_sbuf="sv << av_sample_buf_live_count() << ')';
          }
        }

        // Report how many status deliveries were skipped, so the effect of not re-delivering the
        // cached frame is visible in the log instead of inferred from the client's frame rate.
        if (poll_now >= next_idle_report) {
          next_idle_report = poll_now + idle_report_interval;
          const auto skipped = (std::uint64_t) [sc_capture idleSampleBuffersSkipped];
          if (skipped != reported_idle_skips) {
            BOOST_LOG(debug) << "Video: skipped "sv << (skipped - reported_idle_skips) << " idle sample buffers, "sv << skipped << " total"sv;
            reported_idle_skips = skipped;
          }
        }

        bool currently_locked = platf::is_screen_locked();
        if (currently_locked && !was_locked) {
          BOOST_LOG(info) << "Screen lock detected; waking display to maintain streaming..."sv;
          platf::wake_display();
          was_locked = currently_locked;
        } else if (!currently_locked && was_locked) {
          BOOST_LOG(info) << "Screen unlocked; maintaining stream..."sv;
          was_locked = currently_locked;
        }
      }

      // If woken intentionally by the virtual display resize quiesce barrier while SCStream is
      // still healthy, pause callbacks without stopping SCStream so try_live_resize can reuse it.
      if (video::is_virtual_display_resize_in_flight()) {
        if ([sc_capture isStreamActive]) {
          [sc_capture pauseCaptureCallbacks];
        } else {
          [sc_capture stopCapture];
          BOOST_LOG(info) << "SCCapture stream stopped during virtual display resize; reinitializing..."sv;
        }
        return capture_e::reinit;
      }

      // Detach per-call callbacks on clean capture exit; SCStream teardown is owned by ~sc_display_t().
      std::shared_ptr<img_t> probe_img;
      if (![guard pullImage:&probe_img]) {
        [sc_capture pauseCaptureCallbacks];
        return capture_e::ok;
      }

      // Always stop the stream before returning on unexpected stops so no new frame callback
      // can be scheduled once the capture thread's callbacks go out of scope.
      [sc_capture stopCapture];

      BOOST_LOG(warning) << "SCCapture stream stopped unexpectedly while session is active; waking display and requesting reinitialization..."sv;
      platf::wake_display();
      std::this_thread::sleep_for(std::chrono::milliseconds(500));
      return capture_e::reinit;
    }

    std::shared_ptr<img_t> alloc_img() override {
      return std::make_shared<av_img_t>();
    }

    std::unique_ptr<avcodec_encode_device_t> make_avcodec_encode_device(pix_fmt_e pix_fmt) override {
      if (pix_fmt == pix_fmt_e::yuv420p) {
        sc_capture.pixelFormat = kCVPixelFormatType_32BGRA;
        return std::make_unique<avcodec_encode_device_t>();
      }
      BOOST_LOG(error) << "Unsupported Pixel Format."sv;
      return nullptr;
    }

    std::unique_ptr<vt_encode_device_t> make_vt_encode_device(pix_fmt_e pix_fmt) override {
      if (is_supported_vt_pix_fmt(pix_fmt)) {
        auto device = std::make_unique<vt_encode_device_t>();
        device->init((__bridge void *) sc_capture, pix_fmt, setResolution, setPixelFormat);
        return device;
      }
      BOOST_LOG(error) << "Unsupported VideoToolbox Pixel Format."sv;
      return nullptr;
    }

    int dummy_img(img_t *img) override {
      if (!platf::is_screen_capture_allowed()) {
        return 1;
      }

      // Create a synthetic dummy frame instead of starting a separate capture.
      // Starting and stopping a capture just for dummy_img causes SCK to
      // not deliver frames to the subsequent main capture stream.
      int w = sc_capture.frameWidth;
      int h = sc_capture.frameHeight;

      CVPixelBufferRef pixelBuffer = NULL;
      NSDictionary *attrs = @{
        (__bridge NSString *) kCVPixelBufferIOSurfacePropertiesKey: @{},
      };
      OSType pixelFormat = sc_capture.pixelFormat ? sc_capture.pixelFormat : kCVPixelFormatType_32BGRA;
      CVReturn status = CVPixelBufferCreate(
        kCFAllocatorDefault, w, h,
        pixelFormat,
        (__bridge CFDictionaryRef)attrs,
        &pixelBuffer);

      if (status != kCVReturnSuccess || !pixelBuffer) {
        BOOST_LOG(error) << "SCCapture dummy_img: failed to create pixel buffer"sv;
        return 1;
      }

      // Fill with black (or neutral chroma for YUV)
      CVPixelBufferLockBaseAddress(pixelBuffer, 0);
      if (CVPixelBufferIsPlanar(pixelBuffer)) {
        fill_planar_black(pixelBuffer, pixelFormat);
      } else {
        fill_bgra_opaque_black(CVPixelBufferGetBaseAddress(pixelBuffer), CVPixelBufferGetBytesPerRow(pixelBuffer), w, h);
      }
      CVPixelBufferUnlockBaseAddress(pixelBuffer, 0);

      auto av_img = (av_img_t *)img;
      // Wrap in a CMSampleBuffer for the av_img pipeline
      CMVideoFormatDescriptionRef formatDesc = NULL;
      CMVideoFormatDescriptionCreateForImageBuffer(kCFAllocatorDefault, pixelBuffer, &formatDesc);

      CMSampleTimingInfo timing = {kCMTimeInvalid, kCMTimeInvalid, kCMTimeInvalid};
      CMSampleBufferRef sampleBuffer = NULL;
      CMSampleBufferCreateForImageBuffer(kCFAllocatorDefault, pixelBuffer, YES, NULL, NULL, formatDesc, &timing, &sampleBuffer);

      if (formatDesc) CFRelease(formatDesc);

      if (sampleBuffer) {
        auto new_sample = std::make_shared<av_sample_buf_t>(sampleBuffer);
        auto new_pixel = std::make_shared<av_pixel_buf_t>(new_sample->buf);
        av_img->sample_buffer = new_sample;
        av_img->pixel_buffer = new_pixel;
        img->data = requires_cpu_copy(new_pixel->buf) ? new_pixel->data() : nullptr;
        CFRelease(sampleBuffer);
      }

      // Read the geometry before dropping our reference to the pixel buffer
      fill_img_geometry(img, pixelBuffer);

      CVPixelBufferRelease(pixelBuffer);
      return 0;
    }

    /**
     * @brief Update the ScreenCaptureKit capture resolution.
     *
     * Called by vt_encode_device_t on the encoder thread, so the backend stores the value under its
     * own lock.
     */
    static void setResolution(void *display, int width, int height) {
      [(__bridge SCCapture *) display setFrameWidth:width frameHeight:height];
    }

    /**
     * @brief Update the ScreenCaptureKit capture pixel format.
     *
     * Called by vt_encode_device_t on the encoder thread.
     */
    static void setPixelFormat(void *display, OSType pixelFormat) {
      ((__bridge SCCapture *) display).pixelFormat = pixelFormat;
    }
  };

  // ── Display factory ─────────────────────────────────────────────────

  std::shared_ptr<display_t> display(platf::mem_type_e hwdevice_type, const std::string &display_name, const video::config_t &config) {
    if (hwdevice_type != platf::mem_type_e::system && hwdevice_type != platf::mem_type_e::videotoolbox) {
      BOOST_LOG(error) << "Could not initialize display with the given hw device type."sv;
      return nullptr;
    }

    // Ensure display is awake (not in display sleep) before initializing capture
    platf::wake_display();

    CGDirectDisplayID selected_display_id;

    // Check if a virtual display is active — use it preferentially unless the caller
    // explicitly requested a different display by ID or friendly name.
    auto vd_id = platf::virtual_display_get_id();
    auto display_array = [SCCapture displayNames];
    std::optional<CGDirectDisplayID> requested_display_id;
    if (!display_name.empty()) {
      for (NSDictionary *item in display_array) {
        NSNumber *display_id = item[@"id"];
        NSString *id_str = item[@"name"];
        NSString *friendly = item[@"displayName"];
        const auto candidate_id = [display_id unsignedIntValue];
        const bool id_match = (id_str && display_name == id_str.UTF8String) ||
                              (std::atoi(display_name.c_str()) > 0 &&
                               static_cast<uint32_t>(std::atoi(display_name.c_str())) == candidate_id);
        const bool name_match = friendly && display_name == friendly.UTF8String;
        if (id_match || name_match) {
          requested_display_id = candidate_id;
          break;
        }
      }
      if (!requested_display_id) {
        BOOST_LOG(warning) << "Requested display '"sv << display_name
                           << "' not found among active displays; falling back to default"sv;
      }
    }

    if (requested_display_id) {
      selected_display_id = *requested_display_id;
      BOOST_LOG(info) << "Using explicitly requested display (id: "sv << selected_display_id
                      << ", request: '"sv << display_name << "') for capture"sv;
    } else if (vd_id != 0) {
      BOOST_LOG(info) << "Using virtual display (id: "sv << vd_id << ") for capture"sv;
      selected_display_id = (CGDirectDisplayID) vd_id;
    } else {
      // Default to main display
      selected_display_id = CGMainDisplayID();

      // Print all displays available with its name and id
      BOOST_LOG(info) << "Detecting displays"sv;
      for (NSDictionary *item in display_array) {
        NSNumber *display_id = item[@"id"];
        NSString *name = item[@"displayName"];
        BOOST_LOG(info) << "Detected display: "sv << name.UTF8String << " (id: "sv << [NSString stringWithFormat:@"%@", display_id].UTF8String << ") connected: true"sv;
      }
    }
    BOOST_LOG(info) << "Configuring selected display ("sv << selected_display_id << ") to stream"sv;

    if (selected_display_id == kCGNullDirectDisplay) {
      BOOST_LOG(error) << "Refusing to initialize capture: selected display ID is 0"sv;
      return nullptr;
    }

    if (vd_id != 0 && selected_display_id == static_cast<CGDirectDisplayID>(vd_id)) {
      if (!::virtual_display_wait_for_barrier(vd_id, 1500)) {
        BOOST_LOG(warning) << "Virtual display "sv << vd_id
                           << " did not pass CoreGraphics readiness barrier before capture start"sv;
      }
    }

    const CGRect selected_bounds = CGDisplayBounds(selected_display_id);
    const vd_capture_target_check_t target_check {
      .display_id = static_cast<std::uint32_t>(selected_display_id),
      .is_online = CGDisplayIsOnline(selected_display_id) ? true : false,
      .bounds_width = (!CGRectIsEmpty(selected_bounds) && std::isfinite(selected_bounds.size.width))
                        ? (int) std::llround(selected_bounds.size.width)
                        : 0,
      .bounds_height = (!CGRectIsEmpty(selected_bounds) && std::isfinite(selected_bounds.size.height))
                         ? (int) std::llround(selected_bounds.size.height)
                         : 0,
      .target_width = config.width > 0 ? config.width : 1,
      .target_height = config.height > 0 ? config.height : 1,
      .reconfig_barrier_active = (vd_id != 0 && selected_display_id == static_cast<CGDirectDisplayID>(vd_id) &&
                                  ::virtual_display_is_reconfiguring()),
    };
    if (!vd_capture_target_is_valid(&target_check)) {
      BOOST_LOG(warning) << "Selected display "sv << selected_display_id
                         << " is offline, empty-bounded, or mid-reconfiguration (online="sv
                         << (target_check.is_online ? "yes"sv : "no"sv)
                         << ", bounds="sv << target_check.bounds_width << 'x' << target_check.bounds_height
                         << "); deferring capture init"sv;
      return nullptr;
    }

    // ScreenCaptureKit capture backend (macOS 15+ native capture path).
    auto disp = std::make_shared<sc_display_t>();
    disp->display_id = selected_display_id;
    disp->virtual_display = vd_id != 0 && selected_display_id == static_cast<CGDirectDisplayID>(vd_id);
    disp->sc_capture = [[SCCapture alloc] initWithDisplay:selected_display_id frameRate:config.framerate];

    if (!disp->sc_capture) {
      BOOST_LOG(error) << "SCCapture setup failed for display "sv << selected_display_id;
      return nullptr;
    }

    // macOS never switches a display into HDR mode, so the dynamic range has to be requested
    // from ScreenCaptureKit for every stream. The screen's capability and the machine's are
    // settled here, once, because the capture cannot change underneath a running encoder and
    // `is_hdr()` is what the encoder's colorspace decision reads.
    const auto requested_range = macos_hdr::dynamic_range_from_view(config::video.vt.capture_dynamic_range_macos);
    disp->maximum_potential_edr = display_potential_edr(selected_display_id);
    const bool platform_supports_hdr = platf::macos_platform_supports_hdr_capture();
    disp->hdr_capture = macos_hdr::hdr_capture_enabled(macos_hdr::hdr_capture_request_t {
      .range = requested_range,
      .maximum_potential_edr = disp->maximum_potential_edr,
      .platform_supports_hdr = platform_supports_hdr,
      .session_requests_10bit = config.requests_10bit(),
      .session_requests_hdr = config.requests_hdr(),
    });

    if (disp->hdr_capture) {
      // Raw SCCaptureDynamicRange values: 1 is the picture tuned to the host panel, 2 is the
      // canonical Rec.2100 one a remote client wants. The color space is not optional next to
      // the dynamic range, see sc_capture.h.
      disp->sc_capture.captureDynamicRange = macos_hdr::sck_dynamic_range_value(requested_range);
      const bool is_hlg = (config.dynamicRange == 2);
      disp->sc_capture.hdrColorSpaceName = is_hlg ?
                                             (__bridge NSString *) kCGColorSpaceITUR_2100_HLG :
                                             (__bridge NSString *) kCGColorSpaceITUR_2100_PQ;

      BOOST_LOG(info) << "Capturing "sv << macos_hdr::to_string(requested_range)
                      << (is_hlg ? " HLG"sv : " PQ"sv) << " HDR from display "sv << selected_display_id
                      << ", screen headroom "sv << disp->maximum_potential_edr << "x"sv;
    } else if (requested_range != macos_hdr::capture_dynamic_range_e::sdr && config.requests_hdr()) {
      BOOST_LOG(warning) << "capture_dynamic_range_macos = "sv << macos_hdr::to_string(requested_range) << " but capturing SDR: screen headroom "sv << disp->maximum_potential_edr << "x, this machine can capture HDR: "sv << (platform_supports_hdr ? "yes"sv : "no"sv) << ", the client negotiated 10 bit HDR: "sv << (config.requests_hdr() ? "yes"sv : "no"sv);
    }

    // Target stream dimensions. When the display's native pixel backing is larger than the
    // target (e.g. fractional HiDPI 1.25x/1.5x/1.75x), SCCapture captures the native backing
    // and downscales luma with Metal MPSImageLanczosScale to preserve text clarity without
    // incurring a VideoToolbox VTPixelTransfer pass. Exact 1.0x and 2.0x streams bypass Metal.
    [disp->sc_capture setFrameWidth:config.width frameHeight:config.height];
    if (hwdevice_type == platf::mem_type_e::videotoolbox) {
      const auto initial_cs = video::colorspace_from_client_config(config, disp->is_hdr());
      disp->sc_capture.pixelFormat = cv_pixel_format_for_stream(
        config.chromaSamplingType == 1,
        initial_cs.bit_depth == 10,
        initial_cs.full_range
      );
      if (!disp->hdr_capture) {
        const auto cm = macos_colorimetry::from_colorspace(initial_cs.colorspace);
        disp->sc_capture.sdrColorMatrix = (__bridge NSString *) cm.sck_sdr_color_matrix;
        disp->sc_capture.sdrColorSpaceName =
          video::colorspace_is_hdr(initial_cs) ? nil : (__bridge NSString *) cm.sck_color_space_name;
      }
    }
    disp->width = config.width;
    disp->height = config.height;
    disp->env_width = disp->width;
    disp->env_height = disp->height;
    disp->update_picture_size();
    disp->offset_x = 0;
    disp->offset_y = 0;
    disp->env_logical_width = 0;
    disp->env_logical_height = 0;
    if (auto mode = CGDisplayCopyDisplayMode(selected_display_id)) {
      disp->logical_width = (int)CGDisplayModeGetWidth(mode);
      disp->logical_height = (int)CGDisplayModeGetHeight(mode);
      CFRelease(mode);
    }
    BOOST_LOG(info) << "ScreenCaptureKit target resolution: " << config.width << "x" << config.height
                    << "; display source pixel resolution: " << disp->sc_capture.sourceWidth << "x" << disp->sc_capture.sourceHeight;
    return disp;
  }

  std::vector<std::string> display_names(mem_type_e hwdevice_type) {
    __block std::vector<std::string> display_names;

    auto display_array = [SCCapture displayNames];

    display_names.reserve([display_array count]);
    [display_array enumerateObjectsUsingBlock:^(NSDictionary *_Nonnull obj, NSUInteger idx, BOOL *_Nonnull stop) {
      NSString *name = obj[@"name"];
      display_names.emplace_back(name.UTF8String);
    }];

    return display_names;
  }

  std::vector<display_info_t> enumerate_displays(mem_type_e /*hwdevice_type*/) {
    std::vector<display_info_t> result;
    const auto main_id = CGMainDisplayID();
    const auto vd_id = platf::virtual_display_get_id();
    auto display_array = [SCCapture displayNames];
    result.reserve([display_array count]);

    for (NSDictionary *item in display_array) {
      NSNumber *id_num = item[@"id"];
      NSString *id_str = item[@"name"];
      NSString *friendly = item[@"displayName"];
      const auto display_id = static_cast<CGDirectDisplayID>([id_num unsignedIntValue]);

      display_info_t info;
      info.display_name = id_str ? id_str.UTF8String : std::to_string(display_id);
      info.device_id = info.display_name;
      info.is_primary = (display_id == main_id);
      info.is_virtual = (vd_id != 0 && display_id == vd_id);
      info.friendly_name = info.is_virtual
        ? std::string(MIZAR_VD_DISPLAY_NAME)
        : ((friendly && friendly.length > 0) ? friendly.UTF8String : info.display_name);

      if (auto mode = CGDisplayCopyDisplayMode(display_id)) {
        const auto logical_w = CGDisplayModeGetWidth(mode);
        const auto pixel_w = CGDisplayModeGetPixelWidth(mode);
        CFRelease(mode);
        if (logical_w > 0 && pixel_w > 0) {
          info.current_scale_percent = static_cast<int>(std::llround(static_cast<double>(pixel_w) * 100.0 / static_cast<double>(logical_w)));
        }
      }
      result.push_back(std::move(info));
    }

    return result;
  }

  /**
   * @brief Returns if GPUs/drivers have changed since the last call to this function.
   * @return `true` if a change has occurred or if it is unknown whether a change occurred.
   */
  bool needs_encoder_reenumeration() {
    // VideoToolbox hardware capabilities on macOS are fixed for the lifetime of the process
    // once initial startup probing has selected a working hardware encoder. Skipping redundant
    // 7-pass re-probes on every fresh stream saves ~250ms per cold start.
    return false;
  }
}  // namespace platf
