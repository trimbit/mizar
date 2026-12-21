/**
 * @file src/platform/macos/metal_downscaler.mm
 * @brief Metal Performance Shaders (MPS) BiPlanar YCbCr downscaler for macOS fractional HiDPI capture.
 */
#import "src/platform/macos/metal_downscaler.h"

#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <MetalPerformanceShaders/MetalPerformanceShaders.h>
#import <ScreenCaptureKit/ScreenCaptureKit.h>

#include <atomic>
#include <cmath>
#include <cstdlib>
#include <cstring>
#include <mutex>

namespace {
  // Maximum source dimensions accepted for Metal downscaling (protects memory bandwidth on extreme 8K+ buffers).
  constexpr int kMaxMetalSourceWidth = 8192;
  constexpr int kMaxMetalSourceHeight = 4608;

  // Pixel-throughput thresholds calibrated on Apple Silicon (M4):
  // - <= 950M px/s covers 1080p@1.5x@144Hz (531M), 1440p@1.5x@120Hz (787M), and 4K@1.5x@60Hz (885M)
  //   within ~0.67-2.42ms GPU time for MPSImageLanczosScale(Y) + MPSImageBilinearScale(UV).
  // - Above 950M up to 2.0B px/s (e.g. 4K@1.5x@90/120Hz) switches to MPSImageBilinearScale (~0.38ms at 5K->4K),
  //   which is still significantly sharper than ScreenCaptureKit's built-in downscaler.
  constexpr std::uint64_t kLanczosMaxPixelsPerSec = 950000000ULL;
  constexpr std::uint64_t kBilinearMaxPixelsPerSec = 2000000000ULL;

  // Allow up to 2% aspect-ratio tolerance for even-rounded HiDPI virtual display geometries while
  // avoiding stretching mismatched physical displays (e.g., 16:10 built-in screen -> 16:9 stream).
  constexpr double kMaxAspectRatioDelta = 0.02;

  constexpr int kPixelBufferPoolMinCount = 6;
  constexpr std::uint64_t kTextureCacheFlushInterval = 60;

  struct metal_plane_formats_t {
    MTLPixelFormat y_format;
    MTLPixelFormat uv_format;
    bool is_444;
  };

  bool lookup_plane_formats(OSType pixel_format, metal_plane_formats_t *out) {
    switch (pixel_format) {
      case kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange:
      case kCVPixelFormatType_420YpCbCr8BiPlanarFullRange:
        if (out) {
          *out = {MTLPixelFormatR8Unorm, MTLPixelFormatRG8Unorm, false};
        }
        return true;

      case kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange:
      case kCVPixelFormatType_420YpCbCr10BiPlanarFullRange:
        if (out) {
          *out = {MTLPixelFormatR16Unorm, MTLPixelFormatRG16Unorm, false};
        }
        return true;

      case kCVPixelFormatType_444YpCbCr8BiPlanarVideoRange:
      case kCVPixelFormatType_444YpCbCr8BiPlanarFullRange:
        if (out) {
          *out = {MTLPixelFormatR8Unorm, MTLPixelFormatRG8Unorm, true};
        }
        return true;

      case kCVPixelFormatType_444YpCbCr10BiPlanarVideoRange:
      case kCVPixelFormatType_444YpCbCr10BiPlanarFullRange:
        if (out) {
          *out = {MTLPixelFormatR16Unorm, MTLPixelFormatRG16Unorm, true};
        }
        return true;

      default:
        return false;
    }
  }

  bool aspect_ratios_match(int src_w, int src_h, int dst_w, int dst_h) {
    const double src_aspect = static_cast<double>(src_w) / static_cast<double>(src_h);
    const double dst_aspect = static_cast<double>(dst_w) / static_cast<double>(dst_h);
    const double rel_diff = std::fabs(src_aspect - dst_aspect) / std::fmax(dst_aspect, 1e-9);
    return rel_diff <= kMaxAspectRatioDelta;
  }

  void copy_scaled_dirty_rects(
    CMSampleBufferRef src_sample,
    CMSampleBufferRef dst_sample,
    int src_w,
    int src_h,
    int dst_w,
    int dst_h
  ) {
    if (@available(macOS 12.3, *)) {
      if (!src_sample || !dst_sample || src_w <= 0 || src_h <= 0 || dst_w <= 0 || dst_h <= 0) {
        return;
      }
      CFArrayRef src_attachments = CMSampleBufferGetSampleAttachmentsArray(src_sample, false);
      if (!src_attachments || CFArrayGetCount(src_attachments) <= 0) {
        return;
      }
      CFDictionaryRef src_dict = (CFDictionaryRef) CFArrayGetValueAtIndex(src_attachments, 0);
      if (!src_dict || CFGetTypeID(src_dict) != CFDictionaryGetTypeID()) {
        return;
      }
      CFTypeRef dirty_ref = CFDictionaryGetValue(src_dict, (__bridge const void *) SCStreamFrameInfoDirtyRects);
      if (!dirty_ref || CFGetTypeID(dirty_ref) != CFArrayGetTypeID()) {
        return;
      }
      CFArrayRef src_rects = (CFArrayRef) dirty_ref;
      const CFIndex count = CFArrayGetCount(src_rects);
      NSMutableArray *scaled_rects = [NSMutableArray arrayWithCapacity:(NSUInteger) count];
      const double sx = static_cast<double>(dst_w) / static_cast<double>(src_w);
      const double sy = static_cast<double>(dst_h) / static_cast<double>(src_h);

      for (CFIndex i = 0; i < count; ++i) {
        CFTypeRef entry = CFArrayGetValueAtIndex(src_rects, i);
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
          CGRect scaled = CGRectMake(
            rect.origin.x * sx,
            rect.origin.y * sy,
            rect.size.width * sx,
            rect.size.height * sy
          );
          CFDictionaryRef dict_rep = CGRectCreateDictionaryRepresentation(scaled);
          if (dict_rep) {
            [scaled_rects addObject:(__bridge_transfer id) dict_rep];
          }
        }
      }

      CFArrayRef dst_attachments = CMSampleBufferGetSampleAttachmentsArray(dst_sample, true);
      if (dst_attachments && CFArrayGetCount(dst_attachments) > 0) {
        CFMutableDictionaryRef dst_dict = (CFMutableDictionaryRef) CFArrayGetValueAtIndex(dst_attachments, 0);
        if (dst_dict && CFGetTypeID(dst_dict) == CFDictionaryGetTypeID()) {
          CFDictionarySetValue(
            dst_dict,
            (__bridge const void *) SCStreamFrameInfoDirtyRects,
            (__bridge const void *) scaled_rects
          );
        }
      }
    }
  }
}  // namespace

struct macos_metal_downscaler_t {
  std::atomic<int> ref_count {1};
  std::mutex encode_mutex;

  int target_width {0};
  int target_height {0};
  OSType pixel_format {0};
  macos_downscale_mode_e mode {MACOS_DOWNSCALE_NONE};
  metal_plane_formats_t plane_formats {};

  id<MTLDevice> device {nil};
  id<MTLCommandQueue> command_queue {nil};
  MPSImageLanczosScale *lanczos_scale {nil};
  MPSImageBilinearScale *bilinear_scale {nil};
  CVMetalTextureCacheRef texture_cache {nullptr};
  CVPixelBufferPoolRef pixel_buffer_pool {nullptr};
  CMVideoFormatDescriptionRef format_desc {nullptr};
  std::uint64_t frames_scaled {0};

  ~macos_metal_downscaler_t() {
    if (format_desc) {
      CFRelease(format_desc);
      format_desc = nullptr;
    }
    if (pixel_buffer_pool) {
      CVPixelBufferPoolFlush(pixel_buffer_pool, kCVPixelBufferPoolFlushExcessBuffers);
      CVPixelBufferPoolRelease(pixel_buffer_pool);
      pixel_buffer_pool = nullptr;
    }
    if (texture_cache) {
      CVMetalTextureCacheFlush(texture_cache, 0);
      CFRelease(texture_cache);
      texture_cache = nullptr;
    }
    lanczos_scale = nil;
    bilinear_scale = nil;
    command_queue = nil;
    device = nil;
  }
};

extern "C" {

macos_downscale_override_e macos_metal_downscale_parse_override(const char *value) {
  if (!value || value[0] == '\0') {
    return MACOS_DOWNSCALE_OVERRIDE_AUTO;
  }
  if (strcasecmp(value, "off") == 0 || strcasecmp(value, "0") == 0 || strcasecmp(value, "sck") == 0 ||
      strcasecmp(value, "none") == 0 || strcasecmp(value, "false") == 0) {
    return MACOS_DOWNSCALE_OVERRIDE_OFF;
  }
  if (strcasecmp(value, "lanczos") == 0 || strcasecmp(value, "mps") == 0) {
    return MACOS_DOWNSCALE_OVERRIDE_LANCZOS;
  }
  if (strcasecmp(value, "bilinear") == 0) {
    return MACOS_DOWNSCALE_OVERRIDE_BILINEAR;
  }
  return MACOS_DOWNSCALE_OVERRIDE_AUTO;
}

macos_downscale_override_e macos_metal_downscale_env_override(void) {
  const char *value = std::getenv("MIZAR_MACOS_DOWNSCALE");
  if (value == nullptr || value[0] == '\0') {
    value = std::getenv("LUMEN_MACOS_DOWNSCALE");
  }
  return macos_metal_downscale_parse_override(value);
}

const char *macos_metal_downscale_mode_name(macos_downscale_mode_e mode) {
  switch (mode) {
    case MACOS_DOWNSCALE_LANCZOS:
      return "metal-lanczos";
    case MACOS_DOWNSCALE_BILINEAR:
      return "metal-bilinear";
    case MACOS_DOWNSCALE_NONE:
    default:
      return "sck";
  }
}

bool macos_metal_downscale_supports_format(OSType pixel_format) {
  return lookup_plane_formats(pixel_format, nullptr);
}

macos_metal_downscale_plan_t macos_metal_downscale_resolve(
  int source_width,
  int source_height,
  int target_width,
  int target_height,
  int fps,
  OSType pixel_format,
  macos_downscale_override_e override_mode
) {
  macos_metal_downscale_plan_t plan {
    MACOS_DOWNSCALE_NONE,
    target_width,
    target_height,
    target_width,
    target_height,
  };

  if (override_mode == MACOS_DOWNSCALE_OVERRIDE_OFF) {
    return plan;
  }
  if (source_width <= 0 || source_height <= 0 || target_width <= 0 || target_height <= 0) {
    return plan;
  }
  // Exact 1:1 (including 1.0x native and 2.0x integer Retina) and upscaling bypass Metal completely.
  if (source_width < target_width || source_height < target_height ||
      (source_width == target_width && source_height == target_height)) {
    return plan;
  }
  if (source_width > kMaxMetalSourceWidth || source_height > kMaxMetalSourceHeight) {
    return plan;
  }
  if (!macos_metal_downscale_supports_format(pixel_format)) {
    return plan;
  }
  if (!aspect_ratios_match(source_width, source_height, target_width, target_height)) {
    return plan;
  }

  macos_downscale_mode_e mode = MACOS_DOWNSCALE_NONE;
  if (override_mode == MACOS_DOWNSCALE_OVERRIDE_LANCZOS) {
    mode = MACOS_DOWNSCALE_LANCZOS;
  } else if (override_mode == MACOS_DOWNSCALE_OVERRIDE_BILINEAR) {
    mode = MACOS_DOWNSCALE_BILINEAR;
  } else {
    const std::uint64_t effective_fps = static_cast<std::uint64_t>(fps > 0 ? fps : 60);
    const std::uint64_t px_per_sec =
      static_cast<std::uint64_t>(source_width) * static_cast<std::uint64_t>(source_height) * effective_fps;
    if (px_per_sec <= kLanczosMaxPixelsPerSec) {
      mode = MACOS_DOWNSCALE_LANCZOS;
    } else if (px_per_sec <= kBilinearMaxPixelsPerSec) {
      mode = MACOS_DOWNSCALE_BILINEAR;
    } else {
      return plan;
    }
  }

  plan.mode = mode;
  plan.sck_width = source_width;
  plan.sck_height = source_height;
  return plan;
}

macos_metal_downscaler_t *macos_metal_downscaler_create(
  int target_width,
  int target_height,
  OSType pixel_format,
  macos_downscale_mode_e mode
) {
  if (mode == MACOS_DOWNSCALE_NONE || target_width <= 0 || target_height <= 0) {
    return nullptr;
  }
  metal_plane_formats_t plane_formats {};
  if (!lookup_plane_formats(pixel_format, &plane_formats)) {
    return nullptr;
  }

  @autoreleasepool {
    id<MTLDevice> device = MTLCreateSystemDefaultDevice();
    if (!device || !MPSSupportsMTLDevice(device)) {
      return nullptr;
    }
    id<MTLCommandQueue> queue = [device newCommandQueue];
    if (!queue) {
      return nullptr;
    }

    CVMetalTextureCacheRef cache = nullptr;
    const CVReturn cache_status = CVMetalTextureCacheCreate(
      kCFAllocatorDefault,
      nullptr,
      device,
      nullptr,
      &cache
    );
    if (cache_status != kCVReturnSuccess || !cache) {
      return nullptr;
    }

    NSDictionary *pool_attrs = @{
      (__bridge NSString *) kCVPixelBufferPoolMinimumBufferCountKey: @(kPixelBufferPoolMinCount),
    };
    NSDictionary *pb_attrs = @{
      (__bridge NSString *) kCVPixelBufferPixelFormatTypeKey: @(pixel_format),
      (__bridge NSString *) kCVPixelBufferWidthKey: @(target_width),
      (__bridge NSString *) kCVPixelBufferHeightKey: @(target_height),
      (__bridge NSString *) kCVPixelBufferMetalCompatibilityKey: @YES,
      (__bridge NSString *) kCVPixelBufferIOSurfacePropertiesKey: @{},
    };
    CVPixelBufferPoolRef pool = nullptr;
    const CVReturn pool_status = CVPixelBufferPoolCreate(
      kCFAllocatorDefault,
      (__bridge CFDictionaryRef) pool_attrs,
      (__bridge CFDictionaryRef) pb_attrs,
      &pool
    );
    if (pool_status != kCVReturnSuccess || !pool) {
      CFRelease(cache);
      return nullptr;
    }

    auto *ds = new macos_metal_downscaler_t();
    ds->target_width = target_width;
    ds->target_height = target_height;
    ds->pixel_format = pixel_format;
    ds->mode = mode;
    ds->plane_formats = plane_formats;
    ds->device = device;
    ds->command_queue = queue;
    ds->bilinear_scale = [[MPSImageBilinearScale alloc] initWithDevice:device];
    if (mode == MACOS_DOWNSCALE_LANCZOS) {
      ds->lanczos_scale = [[MPSImageLanczosScale alloc] initWithDevice:device];
    }
    ds->texture_cache = cache;
    ds->pixel_buffer_pool = pool;
    return ds;
  }
}

macos_metal_downscaler_t *macos_metal_downscaler_retain(macos_metal_downscaler_t *downscaler) {
  if (!downscaler) {
    return nullptr;
  }
  downscaler->ref_count.fetch_add(1, std::memory_order_relaxed);
  return downscaler;
}

void macos_metal_downscaler_release(macos_metal_downscaler_t *downscaler) {
  if (!downscaler) {
    return;
  }
  if (downscaler->ref_count.fetch_sub(1, std::memory_order_acq_rel) == 1) {
    delete downscaler;
  }
}

CVPixelBufferRef macos_metal_downscaler_scale_pixel_buffer(
  macos_metal_downscaler_t *downscaler,
  CVPixelBufferRef src_buffer
) {
  if (!downscaler || !src_buffer) {
    return nullptr;
  }
  if (CVPixelBufferGetPixelFormatType(src_buffer) != downscaler->pixel_format ||
      CVPixelBufferGetPlaneCount(src_buffer) < 2) {
    return nullptr;
  }

  std::lock_guard<std::mutex> lock(downscaler->encode_mutex);

  @autoreleasepool {
    CVPixelBufferRef dst_buffer = nullptr;
    const CVReturn alloc_status = CVPixelBufferPoolCreatePixelBuffer(
      kCFAllocatorDefault,
      downscaler->pixel_buffer_pool,
      &dst_buffer
    );
    if (alloc_status != kCVReturnSuccess || !dst_buffer) {
      return nullptr;
    }

    const size_t src_y_w = CVPixelBufferGetWidthOfPlane(src_buffer, 0);
    const size_t src_y_h = CVPixelBufferGetHeightOfPlane(src_buffer, 0);
    const size_t src_uv_w = CVPixelBufferGetWidthOfPlane(src_buffer, 1);
    const size_t src_uv_h = CVPixelBufferGetHeightOfPlane(src_buffer, 1);

    const size_t dst_y_w = CVPixelBufferGetWidthOfPlane(dst_buffer, 0);
    const size_t dst_y_h = CVPixelBufferGetHeightOfPlane(dst_buffer, 0);
    const size_t dst_uv_w = CVPixelBufferGetWidthOfPlane(dst_buffer, 1);
    const size_t dst_uv_h = CVPixelBufferGetHeightOfPlane(dst_buffer, 1);

    if (src_y_w == 0 || src_y_h == 0 || src_uv_w == 0 || src_uv_h == 0 ||
        dst_y_w == 0 || dst_y_h == 0 || dst_uv_w == 0 || dst_uv_h == 0) {
      CVPixelBufferRelease(dst_buffer);
      return nullptr;
    }

    CVMetalTextureRef src_y_cv = nullptr;
    CVMetalTextureRef src_uv_cv = nullptr;
    CVMetalTextureRef dst_y_cv = nullptr;
    CVMetalTextureRef dst_uv_cv = nullptr;

    const CVReturn r0 = CVMetalTextureCacheCreateTextureFromImage(
      kCFAllocatorDefault, downscaler->texture_cache, src_buffer, nullptr,
      downscaler->plane_formats.y_format, src_y_w, src_y_h, 0, &src_y_cv
    );
    const CVReturn r1 = CVMetalTextureCacheCreateTextureFromImage(
      kCFAllocatorDefault, downscaler->texture_cache, src_buffer, nullptr,
      downscaler->plane_formats.uv_format, src_uv_w, src_uv_h, 1, &src_uv_cv
    );
    const CVReturn r2 = CVMetalTextureCacheCreateTextureFromImage(
      kCFAllocatorDefault, downscaler->texture_cache, dst_buffer, nullptr,
      downscaler->plane_formats.y_format, dst_y_w, dst_y_h, 0, &dst_y_cv
    );
    const CVReturn r3 = CVMetalTextureCacheCreateTextureFromImage(
      kCFAllocatorDefault, downscaler->texture_cache, dst_buffer, nullptr,
      downscaler->plane_formats.uv_format, dst_uv_w, dst_uv_h, 1, &dst_uv_cv
    );

    if (r0 != kCVReturnSuccess || r1 != kCVReturnSuccess ||
        r2 != kCVReturnSuccess || r3 != kCVReturnSuccess ||
        !src_y_cv || !src_uv_cv || !dst_y_cv || !dst_uv_cv) {
      if (src_y_cv) CFRelease(src_y_cv);
      if (src_uv_cv) CFRelease(src_uv_cv);
      if (dst_y_cv) CFRelease(dst_y_cv);
      if (dst_uv_cv) CFRelease(dst_uv_cv);
      CVPixelBufferRelease(dst_buffer);
      return nullptr;
    }

    id<MTLTexture> src_y_tex = CVMetalTextureGetTexture(src_y_cv);
    id<MTLTexture> src_uv_tex = CVMetalTextureGetTexture(src_uv_cv);
    id<MTLTexture> dst_y_tex = CVMetalTextureGetTexture(dst_y_cv);
    id<MTLTexture> dst_uv_tex = CVMetalTextureGetTexture(dst_uv_cv);

    id<MTLCommandBuffer> cmd_buf = [downscaler->command_queue commandBuffer];
    if (!cmd_buf || !src_y_tex || !src_uv_tex || !dst_y_tex || !dst_uv_tex) {
      CFRelease(src_y_cv);
      CFRelease(src_uv_cv);
      CFRelease(dst_y_cv);
      CFRelease(dst_uv_cv);
      CVPixelBufferRelease(dst_buffer);
      return nullptr;
    }

    if (downscaler->mode == MACOS_DOWNSCALE_LANCZOS && downscaler->lanczos_scale) {
      [downscaler->lanczos_scale encodeToCommandBuffer:cmd_buf
                                         sourceTexture:src_y_tex
                                    destinationTexture:dst_y_tex];
      if (downscaler->plane_formats.is_444) {
        [downscaler->lanczos_scale encodeToCommandBuffer:cmd_buf
                                           sourceTexture:src_uv_tex
                                      destinationTexture:dst_uv_tex];
      } else {
        [downscaler->bilinear_scale encodeToCommandBuffer:cmd_buf
                                            sourceTexture:src_uv_tex
                                       destinationTexture:dst_uv_tex];
      }
    } else {
      [downscaler->bilinear_scale encodeToCommandBuffer:cmd_buf
                                          sourceTexture:src_y_tex
                                     destinationTexture:dst_y_tex];
      [downscaler->bilinear_scale encodeToCommandBuffer:cmd_buf
                                          sourceTexture:src_uv_tex
                                     destinationTexture:dst_uv_tex];
    }

    [cmd_buf commit];
    [cmd_buf waitUntilCompleted];
    const bool ok = (cmd_buf.status == MTLCommandBufferStatusCompleted);

    CFRelease(src_y_cv);
    CFRelease(src_uv_cv);
    CFRelease(dst_y_cv);
    CFRelease(dst_uv_cv);

    if (++downscaler->frames_scaled % kTextureCacheFlushInterval == 0) {
      CVMetalTextureCacheFlush(downscaler->texture_cache, 0);
    }

    if (!ok) {
      CVPixelBufferRelease(dst_buffer);
      return nullptr;
    }

    CVBufferPropagateAttachments(src_buffer, dst_buffer);
    return dst_buffer;
  }
}

CMSampleBufferRef macos_metal_downscaler_scale_sample_buffer(
  macos_metal_downscaler_t *downscaler,
  CMSampleBufferRef src_sample
) {
  if (!downscaler || !src_sample) {
    return nullptr;
  }
  CVPixelBufferRef src_pb = CMSampleBufferGetImageBuffer(src_sample);
  if (!src_pb) {
    return nullptr;
  }

  const int src_w = static_cast<int>(CVPixelBufferGetWidth(src_pb));
  const int src_h = static_cast<int>(CVPixelBufferGetHeight(src_pb));
  if (src_w == downscaler->target_width && src_h == downscaler->target_height) {
    return (CMSampleBufferRef) CFRetain(src_sample);
  }

  CVPixelBufferRef dst_pb = macos_metal_downscaler_scale_pixel_buffer(downscaler, src_pb);
  if (!dst_pb) {
    return nullptr;
  }

  // Create or reuse CMVideoFormatDescription matching the scaled pixel buffer (including attachments).
  CMVideoFormatDescriptionRef format_desc = nullptr;
  const OSStatus fmt_status = CMVideoFormatDescriptionCreateForImageBuffer(
    kCFAllocatorDefault,
    dst_pb,
    &format_desc
  );
  if (fmt_status != noErr || !format_desc) {
    CVPixelBufferRelease(dst_pb);
    return nullptr;
  }

  CMSampleTimingInfo timing = kCMTimingInfoInvalid;
  if (CMSampleBufferGetSampleTimingInfo(src_sample, 0, &timing) != noErr) {
    timing.duration = kCMTimeInvalid;
    timing.presentationTimeStamp = CMSampleBufferGetPresentationTimeStamp(src_sample);
    timing.decodeTimeStamp = kCMTimeInvalid;
  }

  CMSampleBufferRef dst_sample = nullptr;
  const OSStatus sb_status = CMSampleBufferCreateReadyWithImageBuffer(
    kCFAllocatorDefault,
    dst_pb,
    format_desc,
    &timing,
    &dst_sample
  );
  CFRelease(format_desc);
  CVPixelBufferRelease(dst_pb);

  if (sb_status != noErr || !dst_sample) {
    return nullptr;
  }

  copy_scaled_dirty_rects(src_sample, dst_sample, src_w, src_h, downscaler->target_width, downscaler->target_height);
  return dst_sample;
}

}  // extern "C"
