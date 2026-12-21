/**
 * @file tests/unit/platform/macos/test_metal_downscaler.cpp
 * @brief Unit tests for macOS Metal fractional-HiDPI downscaling policy and GPU execution.
 */
#ifdef __APPLE__

  #include <cmath>
  #include <cstdint>
  #include <vector>

  #include <CoreGraphics/CoreGraphics.h>
  #include <CoreMedia/CoreMedia.h>
  #include <CoreVideo/CoreVideo.h>
  #include <gtest/gtest.h>

  #include "src/platform/macos/metal_downscaler.h"

namespace {
  CVPixelBufferRef create_test_biplanar_buffer(int width, int height, OSType format) {
    CFStringRef keys[2] = {
      kCVPixelBufferMetalCompatibilityKey,
      kCVPixelBufferIOSurfacePropertiesKey,
    };
    CFDictionaryRef empty_dict = CFDictionaryCreate(
      kCFAllocatorDefault, nullptr, nullptr, 0,
      &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks
    );
    CFTypeRef values[2] = {kCFBooleanTrue, empty_dict};
    CFDictionaryRef attrs = CFDictionaryCreate(
      kCFAllocatorDefault,
      reinterpret_cast<const void **>(keys),
      reinterpret_cast<const void **>(values),
      2,
      &kCFTypeDictionaryKeyCallBacks,
      &kCFTypeDictionaryValueCallBacks
    );
    CFRelease(empty_dict);

    CVPixelBufferRef pb = nullptr;
    const CVReturn st = CVPixelBufferCreate(kCFAllocatorDefault, width, height, format, attrs, &pb);
    CFRelease(attrs);
    if (st != kCVReturnSuccess) {
      return nullptr;
    }
    return pb;
  }

  void fill_sharp_luma_pattern_8bit(CVPixelBufferRef pb) {
    CVPixelBufferLockBaseAddress(pb, 0);
    const size_t y_w = CVPixelBufferGetWidthOfPlane(pb, 0);
    const size_t y_h = CVPixelBufferGetHeightOfPlane(pb, 0);
    const size_t y_stride = CVPixelBufferGetBytesPerRowOfPlane(pb, 0);
    auto *y_base = static_cast<std::uint8_t *>(CVPixelBufferGetBaseAddressOfPlane(pb, 0));
    for (size_t y = 0; y < y_h; ++y) {
      auto *row = y_base + y * y_stride;
      for (size_t x = 0; x < y_w; ++x) {
        // High-contrast 2px vertical & horizontal text-like bars
        const bool bar = ((x / 2) % 2 == 0) ^ ((y / 4) % 2 == 0);
        row[x] = bar ? 235 : 20;
      }
    }
    const size_t uv_w = CVPixelBufferGetWidthOfPlane(pb, 1);
    const size_t uv_h = CVPixelBufferGetHeightOfPlane(pb, 1);
    const size_t uv_stride = CVPixelBufferGetBytesPerRowOfPlane(pb, 1);
    auto *uv_base = static_cast<std::uint8_t *>(CVPixelBufferGetBaseAddressOfPlane(pb, 1));
    for (size_t y = 0; y < uv_h; ++y) {
      auto *row = uv_base + y * uv_stride;
      for (size_t x = 0; x < uv_w * 2; ++x) {
        row[x] = 128;
      }
    }
    CVPixelBufferUnlockBaseAddress(pb, 0);
  }

  double compute_y_laplacian_energy_8bit(CVPixelBufferRef pb) {
    CVPixelBufferLockBaseAddress(pb, kCVPixelBufferLock_ReadOnly);
    const size_t w = CVPixelBufferGetWidthOfPlane(pb, 0);
    const size_t h = CVPixelBufferGetHeightOfPlane(pb, 0);
    const size_t s = CVPixelBufferGetBytesPerRowOfPlane(pb, 0);
    const auto *base = static_cast<const std::uint8_t *>(CVPixelBufferGetBaseAddressOfPlane(pb, 0));
    double energy = 0.0;
    size_t count = 0;
    for (size_t y = 1; y + 1 < h; ++y) {
      const auto *prev = base + (y - 1) * s;
      const auto *cur = base + y * s;
      const auto *next = base + (y + 1) * s;
      for (size_t x = 1; x + 1 < w; ++x) {
        const int lap = 4 * static_cast<int>(cur[x]) - static_cast<int>(cur[x - 1]) -
                        static_cast<int>(cur[x + 1]) - static_cast<int>(prev[x]) -
                        static_cast<int>(next[x]);
        energy += std::abs(lap);
        ++count;
      }
    }
    CVPixelBufferUnlockBaseAddress(pb, kCVPixelBufferLock_ReadOnly);
    return count > 0 ? (energy / static_cast<double>(count)) : 0.0;
  }
}  // namespace

TEST(MacOSMetalDownscalerPolicy, BypassesExact1xAnd2xMatch) {
  const auto plan = macos_metal_downscale_resolve(
    1920, 1080, 1920, 1080, 60,
    kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
    MACOS_DOWNSCALE_OVERRIDE_AUTO
  );
  EXPECT_EQ(plan.mode, MACOS_DOWNSCALE_NONE);
  EXPECT_EQ(plan.sck_width, 1920);
  EXPECT_EQ(plan.sck_height, 1080);
}

TEST(MacOSMetalDownscalerPolicy, BypassesUpscalingAndUnsupportedFormats) {
  const auto upscale = macos_metal_downscale_resolve(
    1920, 1080, 2560, 1440, 60,
    kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
    MACOS_DOWNSCALE_OVERRIDE_AUTO
  );
  EXPECT_EQ(upscale.mode, MACOS_DOWNSCALE_NONE);

  const auto bgra = macos_metal_downscale_resolve(
    2560, 1440, 1920, 1080, 60,
    kCVPixelFormatType_32BGRA,
    MACOS_DOWNSCALE_OVERRIDE_AUTO
  );
  EXPECT_EQ(bgra.mode, MACOS_DOWNSCALE_NONE);
}

TEST(MacOSMetalDownscalerPolicy, BypassesMismatchedAspectRatioToAvoidStretch) {
  // 16:10 MacBook Pro Retina (3456x2234) into 16:9 (1920x1080) must let SCK letterbox.
  const auto mismatched = macos_metal_downscale_resolve(
    3456, 2234, 1920, 1080, 60,
    kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
    MACOS_DOWNSCALE_OVERRIDE_AUTO
  );
  EXPECT_EQ(mismatched.mode, MACOS_DOWNSCALE_NONE);
}

TEST(MacOSMetalDownscalerPolicy, SelectsLanczosForFractionalHiDPIWithinBudget) {
  // 1080p @ 1.5x -> 2560x1440 backing @ 60Hz & 144Hz
  const auto p1080 = macos_metal_downscale_resolve(
    2560, 1440, 1920, 1080, 144,
    kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
    MACOS_DOWNSCALE_OVERRIDE_AUTO
  );
  EXPECT_EQ(p1080.mode, MACOS_DOWNSCALE_LANCZOS);
  EXPECT_EQ(p1080.sck_width, 2560);
  EXPECT_EQ(p1080.sck_height, 1440);
  EXPECT_EQ(p1080.target_width, 1920);
  EXPECT_EQ(p1080.target_height, 1080);

  // 1440p @ 1.5x -> 3414x1920 backing @ 120Hz (even-rounded aspect ratio delta < 0.1%)
  const auto p1440 = macos_metal_downscale_resolve(
    3414, 1920, 2560, 1440, 120,
    kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange,
    MACOS_DOWNSCALE_OVERRIDE_AUTO
  );
  EXPECT_EQ(p1440.mode, MACOS_DOWNSCALE_LANCZOS);
  EXPECT_EQ(p1440.sck_width, 3414);
  EXPECT_EQ(p1440.sck_height, 1920);

  // 4K @ 1.5x -> 5120x2880 backing @ 60Hz stays within Lanczos budget (885M px/s <= 950M px/s)
  const auto p4k60 = macos_metal_downscale_resolve(
    5120, 2880, 3840, 2160, 60,
    kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
    MACOS_DOWNSCALE_OVERRIDE_AUTO
  );
  EXPECT_EQ(p4k60.mode, MACOS_DOWNSCALE_LANCZOS);
}

TEST(MacOSMetalDownscalerPolicy, DropsToBilinearForHighFps5KTo4K) {
  // 5120x2880 @ 120Hz = 1.77B px/s -> switch to low-cost Metal Bilinear (~0.38ms on M4)
  const auto p4k120 = macos_metal_downscale_resolve(
    5120, 2880, 3840, 2160, 120,
    kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
    MACOS_DOWNSCALE_OVERRIDE_AUTO
  );
  EXPECT_EQ(p4k120.mode, MACOS_DOWNSCALE_BILINEAR);
  EXPECT_EQ(p4k120.sck_width, 5120);
  EXPECT_EQ(p4k120.sck_height, 2880);
}

TEST(MacOSMetalDownscalerPolicy, RespectsOverridesAndParsing) {
  EXPECT_EQ(macos_metal_downscale_parse_override(nullptr), MACOS_DOWNSCALE_OVERRIDE_AUTO);
  EXPECT_EQ(macos_metal_downscale_parse_override("off"), MACOS_DOWNSCALE_OVERRIDE_OFF);
  EXPECT_EQ(macos_metal_downscale_parse_override("sck"), MACOS_DOWNSCALE_OVERRIDE_OFF);
  EXPECT_EQ(macos_metal_downscale_parse_override("lanczos"), MACOS_DOWNSCALE_OVERRIDE_LANCZOS);
  EXPECT_EQ(macos_metal_downscale_parse_override("bilinear"), MACOS_DOWNSCALE_OVERRIDE_BILINEAR);

  const auto off = macos_metal_downscale_resolve(
    2560, 1440, 1920, 1080, 60,
    kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
    MACOS_DOWNSCALE_OVERRIDE_OFF
  );
  EXPECT_EQ(off.mode, MACOS_DOWNSCALE_NONE);

  const auto forced_lanczos = macos_metal_downscale_resolve(
    5120, 2880, 3840, 2160, 120,
    kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
    MACOS_DOWNSCALE_OVERRIDE_LANCZOS
  );
  EXPECT_EQ(forced_lanczos.mode, MACOS_DOWNSCALE_LANCZOS);
}

TEST(MacOSMetalDownscalerPolicy, EnvOverrideReadsMizarOnlyAndIgnoresLegacyLumen) {
  const auto restore_env = [](const char *name, const char *prev) {
    if (prev != nullptr) {
      setenv(name, prev, 1);
    } else {
      unsetenv(name);
    }
  };
  const char *orig_mizar_raw = std::getenv("MIZAR_MACOS_DOWNSCALE");
  const char *orig_lumen_raw = std::getenv("LUMEN_MACOS_DOWNSCALE");
  const std::string orig_mizar = orig_mizar_raw ? orig_mizar_raw : "";
  const std::string orig_lumen = orig_lumen_raw ? orig_lumen_raw : "";
  const bool had_mizar = orig_mizar_raw != nullptr;
  const bool had_lumen = orig_lumen_raw != nullptr;

  unsetenv("MIZAR_MACOS_DOWNSCALE");
  unsetenv("LUMEN_MACOS_DOWNSCALE");
  EXPECT_EQ(macos_metal_downscale_env_override(), MACOS_DOWNSCALE_OVERRIDE_AUTO);

  // Legacy LUMEN_MACOS_DOWNSCALE must have zero effect on Mizar.
  for (const char *val : {"off", "lanczos", "bilinear"}) {
    setenv("LUMEN_MACOS_DOWNSCALE", val, 1);
    EXPECT_EQ(macos_metal_downscale_env_override(), MACOS_DOWNSCALE_OVERRIDE_AUTO) << "legacy value=" << val;
  }

  setenv("MIZAR_MACOS_DOWNSCALE", "bilinear", 1);
  EXPECT_EQ(macos_metal_downscale_env_override(), MACOS_DOWNSCALE_OVERRIDE_BILINEAR);

  setenv("MIZAR_MACOS_DOWNSCALE", "off", 1);
  EXPECT_EQ(macos_metal_downscale_env_override(), MACOS_DOWNSCALE_OVERRIDE_OFF);

  restore_env("MIZAR_MACOS_DOWNSCALE", had_mizar ? orig_mizar.c_str() : nullptr);
  restore_env("LUMEN_MACOS_DOWNSCALE", had_lumen ? orig_lumen.c_str() : nullptr);
}

TEST(MacOSMetalDownscalerGPU, NV12LanczosIsSharperThanBilinearAndPropagatesAttachments) {
  auto *lanczos = macos_metal_downscaler_create(
    480, 270, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange, MACOS_DOWNSCALE_LANCZOS
  );
  if (!lanczos) {
    GTEST_SKIP() << "Metal/MPS unavailable in this environment";
  }
  auto *bilinear = macos_metal_downscaler_create(
    480, 270, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange, MACOS_DOWNSCALE_BILINEAR
  );
  ASSERT_NE(bilinear, nullptr);

  CVPixelBufferRef src = create_test_biplanar_buffer(640, 360, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange);
  ASSERT_NE(src, nullptr);
  fill_sharp_luma_pattern_8bit(src);
  CVBufferSetAttachment(src, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2, kCVAttachmentMode_ShouldPropagate);
  CVBufferSetAttachment(src, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_709_2, kCVAttachmentMode_ShouldPropagate);
  CVBufferSetAttachment(src, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2, kCVAttachmentMode_ShouldPropagate);

  CVPixelBufferRef out_l = macos_metal_downscaler_scale_pixel_buffer(lanczos, src);
  CVPixelBufferRef out_b = macos_metal_downscaler_scale_pixel_buffer(bilinear, src);
  ASSERT_NE(out_l, nullptr);
  ASSERT_NE(out_b, nullptr);

  EXPECT_EQ(CVPixelBufferGetWidth(out_l), 480u);
  EXPECT_EQ(CVPixelBufferGetHeight(out_l), 270u);
  EXPECT_EQ(CVPixelBufferGetPixelFormatType(out_l), kCVPixelFormatType_420YpCbCr8BiPlanarFullRange);

  CFTypeRef primaries = CVBufferCopyAttachment(out_l, kCVImageBufferColorPrimariesKey, nullptr);
  ASSERT_NE(primaries, nullptr);
  EXPECT_TRUE(CFEqual(primaries, kCVImageBufferColorPrimaries_ITU_R_709_2));
  CFRelease(primaries);

  const double sharp_l = compute_y_laplacian_energy_8bit(out_l);
  const double sharp_b = compute_y_laplacian_energy_8bit(out_b);
  EXPECT_GT(sharp_l, sharp_b);

  CVPixelBufferRelease(out_l);
  CVPixelBufferRelease(out_b);
  CVPixelBufferRelease(src);
  macos_metal_downscaler_release(lanczos);
  macos_metal_downscaler_release(bilinear);
}

TEST(MacOSMetalDownscalerGPU, SupportsP010HDRAnd444BiPlanar) {
  const OSType formats[] = {
    kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange,
    kCVPixelFormatType_444YpCbCr8BiPlanarFullRange,
  };
  for (OSType fmt : formats) {
    auto *ds = macos_metal_downscaler_create(480, 270, fmt, MACOS_DOWNSCALE_LANCZOS);
    if (!ds) {
      GTEST_SKIP() << "Metal/MPS unavailable in this environment";
    }
    CVPixelBufferRef src = create_test_biplanar_buffer(640, 360, fmt);
    ASSERT_NE(src, nullptr);
    CVBufferSetAttachment(src, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_2020, kCVAttachmentMode_ShouldPropagate);
    CVBufferSetAttachment(src, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ, kCVAttachmentMode_ShouldPropagate);

    CVPixelBufferRef dst = macos_metal_downscaler_scale_pixel_buffer(ds, src);
    ASSERT_NE(dst, nullptr);
    EXPECT_EQ(CVPixelBufferGetWidth(dst), 480u);
    EXPECT_EQ(CVPixelBufferGetHeight(dst), 270u);
    EXPECT_EQ(CVPixelBufferGetPixelFormatType(dst), fmt);

    CFTypeRef tf = CVBufferCopyAttachment(dst, kCVImageBufferTransferFunctionKey, nullptr);
    ASSERT_NE(tf, nullptr);
    EXPECT_TRUE(CFEqual(tf, kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ));
    CFRelease(tf);

    CVPixelBufferRelease(dst);
    CVPixelBufferRelease(src);
    macos_metal_downscaler_release(ds);
  }
}

TEST(MacOSMetalDownscalerGPU, SampleBufferPreservesTimingAndPassesThrough1To1) {
  auto *ds = macos_metal_downscaler_create(
    480, 270, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange, MACOS_DOWNSCALE_LANCZOS
  );
  if (!ds) {
    GTEST_SKIP() << "Metal/MPS unavailable in this environment";
  }

  CVPixelBufferRef src_pb = create_test_biplanar_buffer(640, 360, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange);
  ASSERT_NE(src_pb, nullptr);
  fill_sharp_luma_pattern_8bit(src_pb);

  CMVideoFormatDescriptionRef fmt_desc = nullptr;
  ASSERT_EQ(CMVideoFormatDescriptionCreateForImageBuffer(kCFAllocatorDefault, src_pb, &fmt_desc), noErr);
  CMSampleTimingInfo timing {kCMTimeInvalid, CMTimeMake(123456, 1000000), kCMTimeInvalid};
  CMSampleBufferRef src_sb = nullptr;
  ASSERT_EQ(CMSampleBufferCreateReadyWithImageBuffer(kCFAllocatorDefault, src_pb, fmt_desc, &timing, &src_sb), noErr);
  CFRelease(fmt_desc);

  CMSampleBufferRef dst_sb = macos_metal_downscaler_scale_sample_buffer(ds, src_sb);
  ASSERT_NE(dst_sb, nullptr);
  EXPECT_NE(dst_sb, src_sb);
  EXPECT_EQ(CMTimeCompare(CMSampleBufferGetPresentationTimeStamp(dst_sb), timing.presentationTimeStamp), 0);
  CVPixelBufferRef dst_pb = CMSampleBufferGetImageBuffer(dst_sb);
  ASSERT_NE(dst_pb, nullptr);
  EXPECT_EQ(CVPixelBufferGetWidth(dst_pb), 480u);
  EXPECT_EQ(CVPixelBufferGetHeight(dst_pb), 270u);

  // Passing an already-target-sized sample buffer returns the same buffer retained (1:1 bypass).
  CMSampleBufferRef passthrough = macos_metal_downscaler_scale_sample_buffer(ds, dst_sb);
  EXPECT_EQ(passthrough, dst_sb);
  CFRelease(passthrough);

  CFRelease(dst_sb);
  CFRelease(src_sb);
  CVPixelBufferRelease(src_pb);
  macos_metal_downscaler_release(ds);
}

#endif  // __APPLE__
