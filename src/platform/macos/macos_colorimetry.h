/**
 * @file src/platform/macos/macos_colorimetry.h
 * @brief Single source of truth for macOS CoreVideo pixel formats, colorimetry tags,
 *        ScreenCaptureKit color spaces, and HLG attachment alignment.
 * @details Pure C helpers are shared by Objective-C (`sc_capture.m`) and C++/Obj-C++
 *          (`av_img_t.h`, `display.mm`, `vt_encoder.mm`).
 */
#pragma once

#include <stdbool.h>
#include <CoreGraphics/CoreGraphics.h>
#include <CoreVideo/CoreVideo.h>

#ifdef __cplusplus
extern "C" {
#endif

/**
 * @brief Map (chroma 4:4:4, 10-bit depth, full range) onto the matching CoreVideo BiPlanar format.
 */
static inline OSType macos_cv_pixel_format_for_stream(bool is_yuv444, bool is_10bit, bool full_range) {
  if (is_yuv444) {
    if (is_10bit) {
      return full_range ? kCVPixelFormatType_444YpCbCr10BiPlanarFullRange :
                          kCVPixelFormatType_444YpCbCr10BiPlanarVideoRange;
    }
    return full_range ? kCVPixelFormatType_444YpCbCr8BiPlanarFullRange :
                        kCVPixelFormatType_444YpCbCr8BiPlanarVideoRange;
  }
  if (is_10bit) {
    return full_range ? kCVPixelFormatType_420YpCbCr10BiPlanarFullRange :
                        kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange;
  }
  return full_range ? kCVPixelFormatType_420YpCbCr8BiPlanarFullRange :
                      kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange;
}

/**
 * @brief Stamp missing Rec.2020/HLG colorimetry attachments on ScreenCaptureKit HLG buffers.
 *
 * ScreenCaptureKit applies the HLG OETF accurately on Apple Silicon while omitting
 * ColorPrimaries and TransferFunction and tagging YCbCrMatrix=ITU_R_709_2. Preserving
 * an existing YCbCrMatrix attachment lets VideoToolbox convert 709->2020 cleanly and
 * lets the Metal luminance analyzer inspect the buffer's actual matrix.
 *
 * @param pixel_buffer Buffer to tag when attachments are missing.
 * @param fill_missing_ycbcr_matrix When true, also sets YCbCrMatrix=ITU_R_2020 if absent.
 */
static inline void macos_tag_hlg_pixel_buffer(CVPixelBufferRef pixel_buffer, bool fill_missing_ycbcr_matrix) {
  if (!pixel_buffer) {
    return;
  }
  CFTypeRef existing = CVBufferCopyAttachment(pixel_buffer, kCVImageBufferColorPrimariesKey, NULL);
  if (existing) {
    CFRelease(existing);
  } else {
    CVBufferSetAttachment(
      pixel_buffer,
      kCVImageBufferColorPrimariesKey,
      kCVImageBufferColorPrimaries_ITU_R_2020,
      kCVAttachmentMode_ShouldPropagate
    );
  }

  existing = CVBufferCopyAttachment(pixel_buffer, kCVImageBufferTransferFunctionKey, NULL);
  if (existing) {
    CFRelease(existing);
  } else {
    CVBufferSetAttachment(
      pixel_buffer,
      kCVImageBufferTransferFunctionKey,
      kCVImageBufferTransferFunction_ITU_R_2100_HLG,
      kCVAttachmentMode_ShouldPropagate
    );
  }

  if (fill_missing_ycbcr_matrix) {
    existing = CVBufferCopyAttachment(pixel_buffer, kCVImageBufferYCbCrMatrixKey, NULL);
    if (existing) {
      CFRelease(existing);
    } else {
      CVBufferSetAttachment(
        pixel_buffer,
        kCVImageBufferYCbCrMatrixKey,
        kCVImageBufferYCbCrMatrix_ITU_R_2020,
        kCVAttachmentMode_ShouldPropagate
      );
    }
  }
}

#ifdef __cplusplus
}  // extern "C"

#include "src/video_colorspace.h"

namespace platf::macos_colorimetry {
  /**
   * @brief Unified CoreVideo / ScreenCaptureKit colorimetry descriptors for a video::colorspace_e.
   */
  struct colorimetry_t {
    CFStringRef cv_primaries;
    CFStringRef cv_transfer;
    CFStringRef cv_matrix;
    CFStringRef sck_color_space_name;  ///< CGColorSpace name for SCStreamConfiguration.colorSpaceName
    CFStringRef sck_sdr_color_matrix;  ///< YCbCr matrix for SDR 4:2:0 SCStreamConfiguration.colorMatrix (or nullptr)
  };

  inline colorimetry_t from_colorspace(video::colorspace_e cs) {
    switch (cs) {
      case video::colorspace_e::rec601:
        return {
          kCVImageBufferColorPrimaries_SMPTE_C,
          kCVImageBufferTransferFunction_ITU_R_709_2,
          kCVImageBufferYCbCrMatrix_ITU_R_601_4,
          kCGColorSpaceSRGB,
          kCGDisplayStreamYCbCrMatrix_ITU_R_601_4,
        };
      case video::colorspace_e::rec709:
        return {
          kCVImageBufferColorPrimaries_ITU_R_709_2,
          kCVImageBufferTransferFunction_ITU_R_709_2,
          kCVImageBufferYCbCrMatrix_ITU_R_709_2,
          kCGColorSpaceSRGB,
          kCGDisplayStreamYCbCrMatrix_ITU_R_709_2,
        };
      case video::colorspace_e::display_p3:
        return {
          kCVImageBufferColorPrimaries_P3_D65,
          kCVImageBufferTransferFunction_sRGB,
          kCVImageBufferYCbCrMatrix_ITU_R_709_2,
          kCGColorSpaceDisplayP3,
          kCGDisplayStreamYCbCrMatrix_ITU_R_709_2,
        };
      case video::colorspace_e::bt2020sdr:
        return {
          kCVImageBufferColorPrimaries_ITU_R_2020,
          kCVImageBufferTransferFunction_ITU_R_2020,
          kCVImageBufferYCbCrMatrix_ITU_R_2020,
          kCGColorSpaceITUR_2020,
          nullptr,
        };
      case video::colorspace_e::bt2020:
        return {
          kCVImageBufferColorPrimaries_ITU_R_2020,
          kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ,
          kCVImageBufferYCbCrMatrix_ITU_R_2020,
          kCGColorSpaceITUR_2100_PQ,
          nullptr,
        };
      case video::colorspace_e::bt2020hlg:
        return {
          kCVImageBufferColorPrimaries_ITU_R_2020,
          kCVImageBufferTransferFunction_ITU_R_2100_HLG,
          kCVImageBufferYCbCrMatrix_ITU_R_2020,
          kCGColorSpaceITUR_2100_HLG,
          nullptr,
        };
    }
    return {
      kCVImageBufferColorPrimaries_ITU_R_709_2,
      kCVImageBufferTransferFunction_ITU_R_709_2,
      kCVImageBufferYCbCrMatrix_ITU_R_709_2,
      kCGColorSpaceSRGB,
      kCGDisplayStreamYCbCrMatrix_ITU_R_709_2,
    };
  }
}  // namespace platf::macos_colorimetry
#endif
