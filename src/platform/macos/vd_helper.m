/**
 * @file src/platform/macos/vd_helper.m
 * @brief Helper process to create and hold a CGVirtualDisplay.
 *
 * Spawned by Mizar (mizar-core) to create virtual displays in a clean process context.
 * Usage: vd_helper <stream_width> <stream_height> <fps> <logical_width>
 *                    <logical_height> <backing_width> <backing_height> <product_id> [hdr:0|1]
 * Outputs: "<displayID> <potentialEDR>" on stdout (or "0" on failure)
 * Stays alive holding the display until SIGTERM is received.
 *
 * CGVirtualDisplay creates the display object, then we:
 *   1. SLSConfigureDisplayEnabled activates it in WindowServer's display list
 *   2. CGConfigureDisplayMirrorOfDisplay(kCGNullDirectDisplay) forces extend mode
 *      (macOS may auto-mirror new displays, hiding them from CGGetActiveDisplayList)
 * Compiled with ARC (-fobjc-arc).
 */
#import <Foundation/Foundation.h>
#import <AppKit/AppKit.h>
#import <CoreGraphics/CoreGraphics.h>
#include <signal.h>
#include <stdatomic.h>
#include <math.h>
#include <string.h>
#include <unistd.h>
#include "virtual_display_identity.h"

// Private CGVirtualDisplay API interface declarations (macOS 14+)
@interface CGVirtualDisplayMode : NSObject
- (instancetype)initWithWidth:(unsigned int)width height:(unsigned int)height refreshRate:(double)refreshRate;
- (instancetype)initWithWidth:(unsigned int)width
                       height:(unsigned int)height
                  refreshRate:(double)refreshRate
             transferFunction:(unsigned int)transferFunction;
@end

@interface CGVirtualDisplaySettings : NSObject
@property (nonatomic) unsigned int hiDPI;
@property (nonatomic) BOOL isReference;
@property (retain, nonatomic) NSArray *modes;
@end

@interface CGVirtualDisplayDescriptor : NSObject
@property (retain, nonatomic) NSString *name;
@property (nonatomic) unsigned int vendorID;
@property (nonatomic) unsigned int productID;
@property (nonatomic) unsigned int serialNum;
@property (nonatomic) unsigned int maxPixelsWide;
@property (nonatomic) unsigned int maxPixelsHigh;
@property (nonatomic) CGSize sizeInMillimeters;
@property (nonatomic) CGPoint whitePoint;
@property (nonatomic) CGPoint redPrimary;
@property (nonatomic) CGPoint greenPrimary;
@property (nonatomic) CGPoint bluePrimary;
@property (retain, nonatomic) dispatch_queue_t queue;
@property (copy, nonatomic) void (^terminationHandler)(id, id);
- (void)setDispatchQueue:(dispatch_queue_t)queue;
@end

@interface CGVirtualDisplay : NSObject
@property (readonly, nonatomic) unsigned int displayID;
- (instancetype)initWithDescriptor:(CGVirtualDisplayDescriptor *)descriptor;
- (BOOL)applySettings:(CGVirtualDisplaySettings *)settings;
@end

// SkyLight private C functions for display configuration (linked directly)
extern CGError SLSBeginDisplayConfiguration(CGDisplayConfigRef *);
extern CGError SLSConfigureDisplayEnabled(CGDisplayConfigRef, CGDirectDisplayID, bool);
extern CGError SLSConfigureDisplayOrigin(CGDisplayConfigRef, CGDirectDisplayID, int32_t, int32_t);
extern CGError SLSCompleteDisplayConfiguration(CGDisplayConfigRef, CGConfigureOption, uint32_t);

// Static storage to keep objects alive (ARC retains static references)
static CGVirtualDisplay *keepAlive = nil;
static CGVirtualDisplayDescriptor *keepDesc = nil;
static BOOL currentHidpi = NO;
static BOOL currentHDR = NO;
// YES when keepDesc reserves resize headroom, NO when it had to be sized exactly to one geometry.
static BOOL currentHeadroom = NO;

// Descriptor side (pixels) reserved in both dimensions so applySettings: can move between
// landscape, portrait, 1x and HiDPI geometries without destroying the display. Larger geometries
// raise it. Do not oversize this: 8192 made every WindowServer reconfiguration 2-4x slower than
// 4096 on macOS 26.6 / M4.
static const int kDescriptorHeadroomSide = 4096;
static dispatch_source_t stdin_src = nil;
static dispatch_queue_t ctrl_queue = nil;
static dispatch_semaphore_t displayReconfigSem = nil;
static _Atomic uint64_t displayReconfigSeq = 0;

static volatile sig_atomic_t shouldExit = 0;

static void displayReconfigCallback(CGDirectDisplayID display,
                                    CGDisplayChangeSummaryFlags flags,
                                    void *userInfo) {
  (void)display;
  (void)userInfo;
  if ((flags & kCGDisplayBeginConfigurationFlag) != 0) {
    return;
  }
  atomic_fetch_add_explicit(&displayReconfigSeq, 1, memory_order_release);
  if (displayReconfigSem) {
    dispatch_semaphore_signal(displayReconfigSem);
  }
  CFRunLoopStop(CFRunLoopGetMain());
}

static void waitForReconfigOrTimeoutMs(int timeoutMs, uint64_t observedSeq) {
  if (timeoutMs <= 0) {
    return;
  }
  if (atomic_load_explicit(&displayReconfigSeq, memory_order_acquire) != observedSeq) {
    return;
  }
  const double deadline = [[NSProcessInfo processInfo] systemUptime] + ((double)timeoutMs / 1000.0);
  if ([NSThread isMainThread]) {
    while (atomic_load_explicit(&displayReconfigSeq, memory_order_acquire) == observedSeq) {
      const double remaining = deadline - [[NSProcessInfo processInfo] systemUptime];
      if (remaining <= 0.0) {
        break;
      }
      CFRunLoopRunInMode(kCFRunLoopDefaultMode, remaining, true);
    }
    return;
  }
  if (displayReconfigSem) {
    while (atomic_load_explicit(&displayReconfigSeq, memory_order_acquire) == observedSeq) {
      const double remaining = deadline - [[NSProcessInfo processInfo] systemUptime];
      if (remaining <= 0.0) {
        break;
      }
      dispatch_semaphore_wait(displayReconfigSem,
                              dispatch_time(DISPATCH_TIME_NOW, (int64_t)(remaining * (double)NSEC_PER_SEC)));
    }
  } else {
    usleep((useconds_t)timeoutMs * 1000u);
  }
}

static BOOL handleInPlaceResize(int logicalWidth, int logicalHeight,
                                int backingWidth, int backingHeight,
                                int fps, BOOL hidpi, BOOL hdr,
                                char *reasonBuf, size_t reasonSize);
static CGDisplayModeRef copyMatchingDisplayMode(CGDirectDisplayID displayID,
                                                int expectedLogicalWidth, int expectedLogicalHeight,
                                                int expectedPixelWidth, int expectedPixelHeight,
                                                int expectedFPS,
                                                BOOL *outFoundUnusable);

static double vdStartUptime = 0.0;
static long long vdElapsedMs(void) {
  if (vdStartUptime <= 0.0) {
    return 0;
  }
  return (long long)llround(([[NSProcessInfo processInfo] systemUptime] - vdStartUptime) * 1000.0);
}

// Stable display identity for ColorSync / WindowServer persistence.
// Full contract lives in virtual_display_identity.h — read it before touching
// any line that sets vendorID / productID / serialNum.
//
// Short version: macOS keys the persistent virtual-display identity by
// (vendorID, productID, serialNum) and writes one ICC profile plus one
// Device.mntr.* ColorSync entry per identity. A serialNum that varies per
// creation (arc4random(), PID, timestamps, connection counters, session IDs)
// makes EVERY connection look like a brand-new physical monitor, so profiles
// and cache entries grow without bound and ColorSync queries
// (ColorSyncXPCProfileCacheQuery, ColorSyncDeviceRegistryCopyInfo,
// ColorSyncXPCDeviceRegistryCopyAnyUserInfo) stall Activity Monitor,
// System Settings > Displays, and BetterDisplay until the cache is deleted.
//
// Therefore serialNum MUST stay a fixed constant per logical slot
// (mizar_vd_serial_for_slot(MIZAR_VD_PRIMARY_SLOT) == 0x4D5A5201 today).
// productID stays deterministic per geometry (see virtual_display_geometry.cpp):
// native 1x uses MIZAR_VD_NATIVE_PRODUCT_ID (0x4D01), HiDPI gets a stable
// geometry hash, so the same client resolution reuses the same device while
// different geometries get isolated mode preferences. Same (vendor, product,
// serial) => same macOS device. CGDirectDisplayID is a volatile runtime handle
// and is NOT identity — never persist it, never compare it across connections.
//
// Mizar manages a single virtual display today, so the primary slot is the
// only one used. If concurrent virtual displays are ever added, give each
// stable logical slot its own stable serial via mizar_vd_serial_for_slot()
// (slot 1 -> 0x4D5A5202, slot 2 -> 0x4D5A5203, ...). Do NOT invent per-launch
// randomness to "avoid collisions".
static void logDisplayIdentity(const char *stage, CGVirtualDisplayDescriptor *desc,
                               int maxWidth, int maxHeight) {
  fprintf(stderr,
          "[vd_helper] Identity %s: name=\"%s\" vendor=0x%04X (%u) product=0x%08X (%u) serial=0x%08X (%u) "
          "maxPixels=%dx%d sizeMM=%.0fx%.0f\n",
          stage, [desc.name UTF8String], desc.vendorID, desc.vendorID,
          desc.productID, desc.productID, desc.serialNum, desc.serialNum,
          maxWidth, maxHeight, desc.sizeInMillimeters.width, desc.sizeInMillimeters.height);
}

static void logLiveDisplayIdentity(uint32_t displayID) {
  // CGDisplayVendorNumber/ModelNumber/SerialNumber reflect what WindowServer
  // and ColorSync actually use as the persistent device key. They must be
  // identical across connections for the same logical display.
  uint32_t liveVendor = CGDisplayVendorNumber(displayID);
  uint32_t liveProduct = CGDisplayModelNumber(displayID);
  uint32_t liveSerial = CGDisplaySerialNumber(displayID);
  fprintf(stderr,
          "[vd_helper] Identity live: displayID=%u vendor=0x%04X (%u) product=0x%08X (%u) serial=0x%08X (%u)\n",
          displayID, liveVendor, liveVendor, liveProduct, liveProduct, liveSerial, liveSerial);
}

static unsigned int roundToEven(double value) {
  unsigned int rounded = (unsigned int)floor(value / 2.0 + 0.5) * 2;
  return rounded < 2 ? 2 : rounded;
}

static void setupShutdownHandlers(void) {
  // ARC 下事件源必须保持强引用，确保函数返回后仍能处理信号和父进程退出。
  // Ignore standard signal termination so GCD sources can process them cleanly
  signal(SIGTERM, SIG_IGN);
  signal(SIGINT, SIG_IGN);
  signal(SIGHUP, SIG_IGN);

  dispatch_queue_t queue = dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_HIGH, 0);

  void (^handleShutdown)(const char *) = ^(const char *reason) {
    if (!shouldExit) {
      fprintf(stderr, "[vd_helper] Shutting down (%s)\n", reason);
      shouldExit = 1;
      CFRunLoopRef mainLoop = CFRunLoopGetMain();
      if (mainLoop) {
        CFRunLoopStop(mainLoop);
        CFRunLoopWakeUp(mainLoop);
      }
      // Safety fallback: force exit after 1.5s if main thread is blocked
      dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), queue, ^{
        fprintf(stderr, "[vd_helper] Forced exit timeout reached\n");
        _exit(0);
      });
    }
  };

  static dispatch_source_t sigterm_src;
  sigterm_src = dispatch_source_create(DISPATCH_SOURCE_TYPE_SIGNAL, SIGTERM, 0, queue);
  if (sigterm_src) {
    dispatch_source_set_event_handler(sigterm_src, ^{
      handleShutdown("SIGTERM");
    });
    dispatch_resume(sigterm_src);
  }

  static dispatch_source_t sigint_src;
  sigint_src = dispatch_source_create(DISPATCH_SOURCE_TYPE_SIGNAL, SIGINT, 0, queue);
  if (sigint_src) {
    dispatch_source_set_event_handler(sigint_src, ^{
      handleShutdown("SIGINT");
    });
    dispatch_resume(sigint_src);
  }

  static dispatch_source_t sighup_src;
  sighup_src = dispatch_source_create(DISPATCH_SOURCE_TYPE_SIGNAL, SIGHUP, 0, queue);
  if (sighup_src) {
    dispatch_source_set_event_handler(sighup_src, ^{
      handleShutdown("SIGHUP");
    });
    dispatch_resume(sighup_src);
  }

  // Watch parent process exit directly via kqueue (belt-and-suspenders alongside stdin EOF)
  // so vd_helper can never become an orphan even if another fd keeps stdin open.
  const pid_t parent_pid = getppid();
  if (parent_pid > 1) {
    static dispatch_source_t parent_exit_src;
    parent_exit_src = dispatch_source_create(DISPATCH_SOURCE_TYPE_PROC, (uintptr_t)parent_pid, DISPATCH_PROC_EXIT, queue);
    if (parent_exit_src) {
      dispatch_source_set_event_handler(parent_exit_src, ^{
        handleShutdown("parent process exited");
      });
      dispatch_resume(parent_exit_src);
    }
  }

  // Prepare stdin command/EOF source; resumed in main() only after initial display creation succeeds
  // so handleInPlaceResize never races with initial setup on keepAlive/keepDesc.
  ctrl_queue = dispatch_queue_create("io.github.trimbit.mizar.vd_helper.ctrl", DISPATCH_QUEUE_SERIAL);
  static char cmd_buf[512];
  static size_t cmd_len = 0;
  static BOOL cmd_overflow = NO;
  stdin_src = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, STDIN_FILENO, 0, ctrl_queue);
  if (stdin_src) {
    dispatch_source_set_event_handler(stdin_src, ^{
      char chunk[256];
      ssize_t n = read(STDIN_FILENO, chunk, sizeof(chunk));
      if (n <= 0) {
        handleShutdown("stdin EOF / parent closed pipe");
        return;
      }
      for (ssize_t i = 0; i < n; ++i) {
        char ch = chunk[i];
        if (ch == '\n') {
          cmd_buf[cmd_len] = '\0';
          if (cmd_overflow) {
            fprintf(stderr, "[vd_helper] Control command exceeded buffer limit\n");
            fprintf(stdout, "ERR\n");
            fflush(stdout);
          } else if (cmd_len > 0) {
            int logW = 0, logH = 0, backW = 0, backH = 0, reqFps = 0, reqHidpi = 0, reqHdr = 0;
            if (sscanf(cmd_buf, "RESIZE %d %d %d %d %d %d %d",
                       &logW, &logH, &backW, &backH, &reqFps, &reqHidpi, &reqHdr) == 7) {
              char reason[96] = {0};
              BOOL resized = handleInPlaceResize(logW, logH, backW, backH, reqFps, reqHidpi != 0, reqHdr != 0,
                                                 reason, sizeof(reason));
              if (resized && keepAlive && keepAlive.displayID != 0) {
                fprintf(stdout, "OK %u\n", keepAlive.displayID);
              } else if (reason[0] != '\0') {
                fprintf(stdout, "ERR %s\n", reason);
              } else {
                fprintf(stdout, "ERR unknown\n");
              }
            } else {
              fprintf(stderr, "[vd_helper] Malformed control command: %s\n", cmd_buf);
              fprintf(stdout, "ERR malformed\n");
            }
            fflush(stdout);
          }
          cmd_len = 0;
          cmd_overflow = NO;
        } else if (ch != '\r') {
          if (cmd_len + 1 < sizeof(cmd_buf)) {
            cmd_buf[cmd_len++] = ch;
          } else {
            cmd_overflow = YES;
          }
        }
      }
    });
  }
}

static BOOL checkDisplayInList(uint32_t targetID, uint32_t *outCount) {
  CGDirectDisplayID activeDisplays[32];
  uint32_t displayCount = 0;
  if (CGGetActiveDisplayList(32, activeDisplays, &displayCount) == kCGErrorSuccess) {
    if (outCount) *outCount = displayCount;
    for (uint32_t i = 0; i < displayCount; i++) {
      if (activeDisplays[i] == targetID) return YES;
    }
  }
  return NO;
}

/**
 * Force the virtual display into "extend" mode (not mirrored).
 * macOS may auto-mirror new displays, which hides them from CGGetActiveDisplayList.
 * This un-mirrors the display and positions it to the right of the main display.
 */
static void forceExtendMode(CGDirectDisplayID virtualID) {
  const CGDirectDisplayID mainDisplay = CGMainDisplayID();
  const BOOL mainMirrorsVirtual = (CGDisplayMirrorsDisplay(mainDisplay) == virtualID);
  const BOOL virtualInMirrorSet = CGDisplayIsInMirrorSet(virtualID);
  const BOOL virtualMirrorsOther = (CGDisplayMirrorsDisplay(virtualID) != kCGNullDirectDisplay);
  const BOOL virtualBecameMain = (mainDisplay == virtualID);

  CGDirectDisplayID restoreMainID = kCGNullDirectDisplay;
  if (virtualBecameMain) {
    CGDirectDisplayID activeDisplays[32];
    uint32_t displayCount = 0;
    if (CGGetActiveDisplayList(32, activeDisplays, &displayCount) == kCGErrorSuccess) {
      for (uint32_t i = 0; i < displayCount; i++) {
        if (activeDisplays[i] != virtualID) {
          restoreMainID = activeDisplays[i];
          break;
        }
      }
    }
  }

  CGDisplayConfigRef config = NULL;
  if (CGBeginDisplayConfiguration(&config) != kCGErrorSuccess || !config) {
    return;
  }

  if (mainMirrorsVirtual) {
    fprintf(stderr, "[vd_helper] Main display %u is mirroring us (%u), un-mirroring main\n",
            mainDisplay, virtualID);
    CGConfigureDisplayMirrorOfDisplay(config, mainDisplay, kCGNullDirectDisplay);
  }

  if (virtualInMirrorSet || virtualMirrorsOther) {
    fprintf(stderr, "[vd_helper] Display %u is mirrored, un-mirroring\n", virtualID);
    CGConfigureDisplayMirrorOfDisplay(config, virtualID, kCGNullDirectDisplay);
  }

  const CGDirectDisplayID anchorDisplay = (restoreMainID != kCGNullDirectDisplay) ? restoreMainID : mainDisplay;
  if (restoreMainID != kCGNullDirectDisplay) {
    fprintf(stderr, "[vd_helper] Virtual display %u became main, restoring display %u to origin (0,0)\n",
            virtualID, restoreMainID);
    CGConfigureDisplayOrigin(config, restoreMainID, 0, 0);
  }

  if (anchorDisplay != virtualID) {
    const CGRect anchorBounds = CGDisplayBounds(anchorDisplay);
    const int32_t originX = (restoreMainID != kCGNullDirectDisplay)
                              ? (int32_t)llround(anchorBounds.size.width)
                              : (int32_t)llround(anchorBounds.origin.x + anchorBounds.size.width);
    const int32_t originY = (restoreMainID != kCGNullDirectDisplay)
                              ? 0
                              : (int32_t)llround(anchorBounds.origin.y);
    CGConfigureDisplayOrigin(config, virtualID, originX, originY);
  }

  const CGError completeErr = CGCompleteDisplayConfiguration(config, kCGConfigureForSession);
  if (completeErr != kCGErrorSuccess) {
    fprintf(stderr, "[vd_helper] forceExtendMode CGCompleteDisplayConfiguration failed: %d\n", completeErr);
  }
}

static CGVirtualDisplay *createDisplay(CGVirtualDisplayDescriptor *desc, CGVirtualDisplaySettings *settings) {
  CGVirtualDisplay *display = [[CGVirtualDisplay alloc] initWithDescriptor:desc];
  if (!display) {
    fprintf(stderr, "[vd_helper] initWithDescriptor returned nil (trying background thread)\n");
    __block CGVirtualDisplay *bgDisplay = nil;
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    dispatch_async(dispatch_get_global_queue(0, 0), ^{
      bgDisplay = [[CGVirtualDisplay alloc] initWithDescriptor:desc];
      if (bgDisplay && ![bgDisplay applySettings:settings]) {
        bgDisplay = nil;
      }
      dispatch_semaphore_signal(sem);
    });
    dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, 5LL * NSEC_PER_SEC));
    display = bgDisplay;
  } else if (![display applySettings:settings]) {
    fprintf(stderr, "[vd_helper] applySettings returned failure\n");
    display = nil;
  }
  return display;
}

static void deactivateDisplay(CGDirectDisplayID displayID) {
  CGDisplayConfigRef config = NULL;
  if (SLSBeginDisplayConfiguration(&config) == kCGErrorSuccess && config) {
    SLSConfigureDisplayEnabled(config, displayID, false);
    SLSCompleteDisplayConfiguration(config, kCGConfigureForSession, 0);
  }
}

static BOOL validateDisplay(CGDirectDisplayID displayID, int expectedLogicalWidth, int expectedLogicalHeight,
                            int expectedPixelWidth, int expectedPixelHeight, int expectedFPS, BOOL hidpi,
                            BOOL logDetails) {
  if (!CGDisplayIsOnline(displayID)) {
    if (logDetails) {
      fprintf(stderr, "[vd_helper] Virtual display %u is not online\n", displayID);
    }
    return NO;
  }
  const CGRect bounds = CGDisplayBounds(displayID);
  if (CGRectIsEmpty(bounds) || bounds.size.width <= 0.0 || bounds.size.height <= 0.0) {
    if (logDetails) {
      fprintf(stderr, "[vd_helper] Virtual display %u has empty bounds (%.0fx%.0f)\n",
              displayID, bounds.size.width, bounds.size.height);
    }
    return NO;
  }
  CGDisplayModeRef mode = CGDisplayCopyDisplayMode(displayID);
  if (!mode) {
    if (logDetails) {
      fprintf(stderr, "[vd_helper] Virtual display actual: no current display mode\n");
    }
    return NO;
  }

  const size_t logicalWidth = CGDisplayModeGetWidth(mode);
  const size_t logicalHeight = CGDisplayModeGetHeight(mode);
  const size_t pixelWidth = CGDisplayModeGetPixelWidth(mode);
  const size_t pixelHeight = CGDisplayModeGetPixelHeight(mode);
  const double refresh = CGDisplayModeGetRefreshRate(mode);
  const size_t pixelsWide = CGDisplayPixelsWide(displayID);
  const size_t pixelsHigh = CGDisplayPixelsHigh(displayID);
  if (logDetails) {
    fprintf(stderr, "[vd_helper] Virtual display actual: logical=%zux%zu pixel=%zux%zu CGDisplayPixels=%zux%zu refresh=%.3f hidpi=%s\n",
            logicalWidth, logicalHeight, pixelWidth, pixelHeight, pixelsWide, pixelsHigh, refresh, hidpi ? "yes" : "no");
  }
  CFRelease(mode);

  // On macOS 26, CGDisplayPixelsWide/High report the logical drawable size
  // for a HiDPI virtual display even though the current mode correctly
  // reports the 2x backing size. The mode's pixel dimensions are therefore
  // authoritative; keep CGDisplayPixels in the diagnostic log above.
  const BOOL modeDimensionsMatch = logicalWidth == (size_t)expectedLogicalWidth &&
                                   logicalHeight == (size_t)expectedLogicalHeight &&
                                   pixelWidth == (size_t)expectedPixelWidth &&
                                   pixelHeight == (size_t)expectedPixelHeight;
  const BOOL displayPixelsMatch = pixelsWide == (size_t)expectedPixelWidth &&
                                  pixelsHigh == (size_t)expectedPixelHeight;
  if (logDetails && !displayPixelsMatch && !(hidpi && pixelsWide == (size_t)expectedLogicalWidth &&
                                             pixelsHigh == (size_t)expectedLogicalHeight)) {
    fprintf(stderr, "[vd_helper] CGDisplayPixels dimensions are neither logical nor backing size\n");
  }
  const BOOL dimensionsMatch = modeDimensionsMatch && (hidpi || displayPixelsMatch);
  const BOOL refreshMatches = refresh <= 0.0 || fabs(refresh - expectedFPS) < 0.5;
  if (!dimensionsMatch || !refreshMatches) {
    if (logDetails) {
      fprintf(stderr, "[vd_helper] Virtual display mode validation failed: requested logical=%dx%d pixel=%dx%d refresh=%d\n",
              expectedLogicalWidth, expectedLogicalHeight, expectedPixelWidth, expectedPixelHeight, expectedFPS);
    }
    return NO;
  }
  return hidpi ? (pixelWidth != logicalWidth) : (pixelWidth == logicalWidth);
}

static BOOL waitForDisplayValidation(CGDirectDisplayID displayID, int expectedLogicalWidth, int expectedLogicalHeight,
                                     int expectedPixelWidth, int expectedPixelHeight, int expectedFPS, BOOL hidpi,
                                     int minSettleMs, int maxWaitMs, BOOL checkMirror) {
  const double start = [[NSProcessInfo processInfo] systemUptime];
  const double minSettleUntil = start + ((double)minSettleMs / 1000.0);
  const double deadline = start + ((double)maxWaitMs / 1000.0);
  double unmirrorSettleUntil = 0.0;
  int unmirrorAttempts = 0;

  while (YES) {
    const uint64_t seq = atomic_load_explicit(&displayReconfigSeq, memory_order_acquire);
    const double now = [[NSProcessInfo processInfo] systemUptime];

    BOOL mirrored = NO;
    if (checkMirror && (CGDisplayIsInMirrorSet(displayID) || CGDisplayMirrorsDisplay(displayID) != 0)) {
      mirrored = YES;
      if (unmirrorAttempts < 2 && now >= unmirrorSettleUntil) {
        const int elapsedMs = (int)((now - start) * 1000.0);
        fprintf(stderr, "[vd_helper +%lldms] Mirror detected at %dms, forcing extend mode\n", vdElapsedMs(), elapsedMs);
        forceExtendMode(displayID);
        unmirrorAttempts++;
        unmirrorSettleUntil = [[NSProcessInfo processInfo] systemUptime] + 0.15;
      }
    }

    // The settle window also gates the LoDPI-twin exit below: WindowServer is still applying its own
    // configuration right after activation and can revert a mode switch issued that early.
    if (!mirrored && now >= minSettleUntil && now >= unmirrorSettleUntil && checkDisplayInList(displayID, NULL)) {
      if (validateDisplay(displayID, expectedLogicalWidth, expectedLogicalHeight,
                          expectedPixelWidth, expectedPixelHeight, expectedFPS, hidpi, NO)) {
        return validateDisplay(displayID, expectedLogicalWidth, expectedLogicalHeight,
                               expectedPixelWidth, expectedPixelHeight, expectedFPS, hidpi, YES);
      }

      // On macOS versions that initialize a HiDPI virtual display in its LoDPI twin
      // (logical == backing) even when HiDPI was requested in settings, break out as soon
      // as WindowServer has synthesized the target HiDPI mode so tryLegacyModeSelection()
      // can switch immediately instead of burning the remaining wait budget.
      if (hidpi) {
        CGDisplayModeRef cur = CGDisplayCopyDisplayMode(displayID);
        BOOL inLodpiTwin = NO;
        if (cur) {
          inLodpiTwin = (CGDisplayModeGetWidth(cur) == (size_t)expectedPixelWidth &&
                         CGDisplayModeGetHeight(cur) == (size_t)expectedPixelHeight &&
                         CGDisplayModeGetPixelWidth(cur) == (size_t)expectedPixelWidth &&
                         CGDisplayModeGetPixelHeight(cur) == (size_t)expectedPixelHeight);
          CFRelease(cur);
        }
        if (inLodpiTwin) {
          BOOL foundUnusable = NO;
          CGDisplayModeRef synthesized = copyMatchingDisplayMode(
            displayID, expectedLogicalWidth, expectedLogicalHeight,
            expectedPixelWidth, expectedPixelHeight, expectedFPS, &foundUnusable
          );
          if (synthesized) {
            CFRelease(synthesized);
            fprintf(stderr, "[vd_helper +%lldms] Display active in LoDPI twin with HiDPI mode ready; switching early\n",
                    vdElapsedMs());
            return NO;
          }
          if (foundUnusable) {
            fprintf(stderr, "[vd_helper +%lldms] Display active in LoDPI twin but matching HiDPI mode %dx%d (pix %dx%d) is not usable for desktop GUI; aborting wait\n",
                    vdElapsedMs(), expectedLogicalWidth, expectedLogicalHeight, expectedPixelWidth, expectedPixelHeight);
            return NO;
          }
        }
      }
    }

    const double remainingSec = deadline - [[NSProcessInfo processInfo] systemUptime];
    if (remainingSec <= 0.0) {
      break;
    }
    int waitMs = (int)(remainingSec * 1000.0);
    if (waitMs > 100) {
      waitMs = 100;
    }
    if (waitMs < 1) {
      waitMs = 1;
    }
    waitForReconfigOrTimeoutMs(waitMs, seq);
  }

  return validateDisplay(displayID, expectedLogicalWidth, expectedLogicalHeight,
                         expectedPixelWidth, expectedPixelHeight, expectedFPS, hidpi, YES);
}

// Compatibility fallback for WindowServer versions that create a HiDPI
// display in its LoDPI twin even when the preferred entry was supplied in
// the settings array. Retries across both direct and transactional CG display
// configuration so cold-boot / post-wake WindowServer delays do not prematurely
// downgrade a requested HiDPI session to 1x SDR.
static CGDisplayModeRef copyMatchingDisplayMode(CGDirectDisplayID displayID,
                                                int expectedLogicalWidth, int expectedLogicalHeight,
                                                int expectedPixelWidth, int expectedPixelHeight,
                                                int expectedFPS,
                                                BOOL *outFoundUnusable) {
  if (outFoundUnusable) {
    *outFoundUnusable = NO;
  }
  NSDictionary *opts = @{(NSString *)kCGDisplayShowDuplicateLowResolutionModes: @YES};
  CFArrayRef allModes = CGDisplayCopyAllDisplayModes(displayID, (CFDictionaryRef)opts);
  if (!allModes) return NULL;

  CGDisplayModeRef best = NULL;
  for (CFIndex i = 0; i < CFArrayGetCount(allModes); ++i) {
    CGDisplayModeRef mode = (CGDisplayModeRef)CFArrayGetValueAtIndex(allModes, i);
    if (CGDisplayModeGetWidth(mode) == (size_t)expectedLogicalWidth &&
        CGDisplayModeGetHeight(mode) == (size_t)expectedLogicalHeight &&
        CGDisplayModeGetPixelWidth(mode) == (size_t)expectedPixelWidth &&
        CGDisplayModeGetPixelHeight(mode) == (size_t)expectedPixelHeight) {
      if (!CGDisplayModeIsUsableForDesktopGUI(mode)) {
        if (outFoundUnusable) {
          *outFoundUnusable = YES;
        }
        continue;
      }
      const double rate = CGDisplayModeGetRefreshRate(mode);
      if (!best) {
        best = (CGDisplayModeRef)CFRetain(mode);
      }
      if (expectedFPS <= 0 || rate <= 0.0 || fabs(rate - (double)expectedFPS) <= 1.5) {
        if (best != mode) {
          CFRelease(best);
          best = (CGDisplayModeRef)CFRetain(mode);
        }
        break;
      }
    }
  }
  CFRelease(allModes);
  return best;
}

static BOOL waitForModeMatch(CGDirectDisplayID displayID,
                             int expectedLogicalWidth, int expectedLogicalHeight,
                             int expectedPixelWidth, int expectedPixelHeight,
                             int maxWaitMs) {
  const double deadline = [[NSProcessInfo processInfo] systemUptime] + ((double)maxWaitMs / 1000.0);
  while (YES) {
    const uint64_t seq = atomic_load_explicit(&displayReconfigSeq, memory_order_acquire);
    CGDisplayModeRef cur = CGDisplayCopyDisplayMode(displayID);
    if (cur) {
      const BOOL matched =
        CGDisplayModeGetWidth(cur) == (size_t)expectedLogicalWidth &&
        CGDisplayModeGetHeight(cur) == (size_t)expectedLogicalHeight &&
        CGDisplayModeGetPixelWidth(cur) == (size_t)expectedPixelWidth &&
        CGDisplayModeGetPixelHeight(cur) == (size_t)expectedPixelHeight;
      CFRelease(cur);
      if (matched) {
        return YES;
      }
    }
    const double remainingSec = deadline - [[NSProcessInfo processInfo] systemUptime];
    if (remainingSec <= 0.0) {
      break;
    }
    int waitMs = (int)(remainingSec * 1000.0);
    if (waitMs > 100) {
      waitMs = 100;
    }
    waitForReconfigOrTimeoutMs(waitMs > 0 ? waitMs : 1, seq);
  }
  return NO;
}

static BOOL tryLegacyModeSelection(CGDirectDisplayID displayID,
                                   int expectedLogicalWidth, int expectedLogicalHeight,
                                   int expectedPixelWidth, int expectedPixelHeight,
                                   int expectedFPS) {
  for (int attempt = 1; attempt <= 3; ++attempt) {
    const uint64_t seq = atomic_load_explicit(&displayReconfigSeq, memory_order_acquire);
    BOOL foundUnusable = NO;
    CGDisplayModeRef wanted = copyMatchingDisplayMode(
      displayID, expectedLogicalWidth, expectedLogicalHeight,
      expectedPixelWidth, expectedPixelHeight, expectedFPS, &foundUnusable
    );
    if (!wanted) {
      if (foundUnusable) {
        fprintf(stderr, "[vd_helper] Skipping HiDPI mode switch retries: %dx%d (pix %dx%d) is marked unusable for desktop GUI by WindowServer\n",
                expectedLogicalWidth, expectedLogicalHeight, expectedPixelWidth, expectedPixelHeight);
        return NO;
      }
      waitForReconfigOrTimeoutMs(150, seq);
      continue;
    }

    CGError modeErr = kCGErrorFailure;
    if (attempt == 2) {
      CGDisplayConfigRef cfg = NULL;
      modeErr = CGBeginDisplayConfiguration(&cfg);
      if (modeErr == kCGErrorSuccess && cfg) {
        modeErr = CGConfigureDisplayWithDisplayMode(cfg, displayID, wanted, NULL);
        if (modeErr == kCGErrorSuccess) {
          modeErr = CGCompleteDisplayConfiguration(cfg, kCGConfigureForSession);
        } else {
          CGCancelDisplayConfiguration(cfg);
        }
      }
      fprintf(stderr, "[vd_helper] HiDPI transactional mode switch (attempt %d): %d\n", attempt, modeErr);
    } else {
      modeErr = CGDisplaySetDisplayMode(displayID, wanted, NULL);
      fprintf(stderr, "[vd_helper] HiDPI compatibility mode switch (attempt %d): %d\n", attempt, modeErr);
    }
    CFRelease(wanted);

    // The switch above is synchronous. If WindowServer reverted the first one, move on to the
    // transactional switch quickly instead of waiting for a mode that will not come back.
    if (waitForModeMatch(displayID, expectedLogicalWidth, expectedLogicalHeight,
                         expectedPixelWidth, expectedPixelHeight, attempt == 1 ? 250 : 800)) {
      return YES;
    }
  }
  return NO;
}

static id makeDisplayMode(Class modeClass, unsigned int width, unsigned int height, double fps, BOOL hdr) {
  if (hdr && [modeClass instancesRespondToSelector:@selector(initWithWidth:height:refreshRate:transferFunction:)]) {
    // SkyLight virtualDisplayApplyWithDictionary maps transferFunction=1 to Depth=12, Colorimetry=16, EOTF=2 (ST 2084 PQ).
    // Note: this replaces SDR color modes on the virtual display, so it MUST ONLY be used when hdr == YES.
    return [[modeClass alloc] initWithWidth:width height:height refreshRate:fps transferFunction:1];
  }
  return [[modeClass alloc] initWithWidth:width height:height refreshRate:fps];
}

static CGVirtualDisplaySettings *makeSettings(int logicalWidth, int logicalHeight,
                                              int backingWidth, int backingHeight,
                                              int maxPixelsWidth, int maxPixelsHeight,
                                              int fps, BOOL hidpi, BOOL hdr) {
  CGVirtualDisplaySettings *settings = [[CGVirtualDisplaySettings alloc] init];
  settings.hiDPI = hidpi ? 1 : 0;
  if (hdr && [settings respondsToSelector:@selector(setIsReference:)]) {
    // Reference mode unlocks full 10x (1000-nit) reference EDR headroom instead of 5x (500-nit).
    settings.isReference = YES;
  }
  Class modeClass = NSClassFromString(@"CGVirtualDisplayMode");
  NSMutableArray *modes = [NSMutableArray array];

  // The desired backing mode is normally first: on macOS 26 this is the
  // preferred mode and programmatic mode changes are unreliable/no-op.
  [modes addObject:makeDisplayMode(modeClass, (unsigned int)backingWidth, (unsigned int)backingHeight, (double)fps, hdr)];
  if (hidpi) {
    // With an exactly sized descriptor, keep a rich, geometry-derived list so
    // WindowServer synthesizes the HiDPI variants. This has no resolution
    // whitelist; every entry derives from this session's pixel geometry.
    // A descriptor with headroom synthesizes them from the entries below alone.
    if (maxPixelsWidth == backingWidth && maxPixelsHeight == backingHeight) {
      const double ratios[] = {0.9, 0.8, 0.75, 2.0 / 3.0, 0.5};
      for (size_t i = 0; i < sizeof(ratios) / sizeof(ratios[0]); ++i) {
        [modes addObject:makeDisplayMode(modeClass, roundToEven(maxPixelsWidth * ratios[i]),
                                         roundToEven(maxPixelsHeight * ratios[i]), (double)fps, hdr)];
      }
    }
    // Explicitly include the logical-size entry. Besides documenting the
    // requested desktop geometry, this is needed for some fractional sizes
    // (for example 854x480) where WindowServer will not synthesize the 2x
    // pair from the generic ratio list alone.
    [modes addObject:makeDisplayMode(modeClass, (unsigned int)logicalWidth, (unsigned int)logicalHeight, (double)fps, hdr)];
  }
  settings.modes = modes;
  return settings;
}

static CGVirtualDisplayDescriptor *makeDescriptor(int maxWidth, int maxHeight, uint32_t productID, BOOL hdr) {
  CGVirtualDisplayDescriptor *desc = [[CGVirtualDisplayDescriptor alloc] init];
  desc.name = @MIZAR_VD_DISPLAY_NAME;
  desc.vendorID = MIZAR_VD_VENDOR_ID;
  desc.productID = productID;
  // Stable serial — see the identity contract above. Do NOT replace with
  // arc4random()/PID/time or incorporate HDR/depth flags. Mizar owns a single
  // display: primary slot only.
  desc.serialNum = mizar_vd_serial_for_slot(MIZAR_VD_PRIMARY_SLOT);
  desc.maxPixelsWide = (unsigned int)maxWidth;
  desc.maxPixelsHigh = (unsigned int)maxHeight;
  // Fixed 27" monitor physical size is metadata only. It prevents the
  // density validation from rejecting normal 4K/8K virtual framebuffers.
  desc.sizeInMillimeters = CGSizeMake(597, 336);
  desc.whitePoint = CGPointMake(0.3127, 0.3290);
  if (hdr) {
    // Display P3 primaries for wide-gamut HDR/EDR virtual display.
    desc.redPrimary = CGPointMake(0.680, 0.320);
    desc.greenPrimary = CGPointMake(0.265, 0.690);
    desc.bluePrimary = CGPointMake(0.150, 0.060);
  } else {
    // Standard sRGB primaries (untouched SDR path).
    desc.redPrimary = CGPointMake(0.64, 0.33);
    desc.greenPrimary = CGPointMake(0.30, 0.60);
    desc.bluePrimary = CGPointMake(0.15, 0.06);
  }
  [desc setDispatchQueue:dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_HIGH, 0)];
  desc.terminationHandler = ^(id s, id d) {
    fprintf(stderr, "[vd_helper] Virtual display terminated by system\n");
  };
  return desc;
}

static double measurePotentialEDR(CGDirectDisplayID displayID, BOOL expectHDR) {
  double potEDR = 1.0;
  double curEDR = 1.0;
  double refEDR = 0.0;
  BOOL foundScreen = NO;

  // Pump the main runloop briefly so AppKit processes display reconfiguration notifications
  // and populates NSScreen.screens with accurate EDR headroom values.
  for (int attempt = 0; attempt < 15; ++attempt) {
    CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.1, false);
    for (NSScreen *screen in [NSScreen screens]) {
      NSNumber *num = screen.deviceDescription[@"NSScreenNumber"];
      if (num && num.unsignedIntValue == displayID) {
        foundScreen = YES;
        potEDR = screen.maximumPotentialExtendedDynamicRangeColorComponentValue;
        curEDR = screen.maximumExtendedDynamicRangeColorComponentValue;
        refEDR = screen.maximumReferenceExtendedDynamicRangeColorComponentValue;
        break;
      }
    }
    if (foundScreen && (!expectHDR || potEDR > 1.0)) {
      break;
    }
  }

  if (!isfinite(potEDR) || potEDR < 1.0) {
    potEDR = 1.0;
  }
  fprintf(stderr,
          "[vd_helper] Display %u NSScreen=%s expectHDR=%s potEDR=%.2f curEDR=%.2f refEDR=%.2f\n",
          displayID, foundScreen ? "found" : "missing", expectHDR ? "yes" : "no", potEDR, curEDR, refEDR);
  return potEDR;
}

static BOOL tryCreateActivateAndValidate(const char *stage,
                                         int streamWidth, int streamHeight, int fps,
                                         int logicalWidth, int logicalHeight,
                                         int backingWidth, int backingHeight,
                                         uint32_t productID, BOOL hidpi, BOOL hdr, BOOL headroom,
                                         uint32_t *outDisplayID, double *outPotentialEDR) {
  const int headroomSide = MAX(kDescriptorHeadroomSide, MAX(backingWidth, backingHeight));
  const int maxPixelsWidth = headroom ? headroomSide : backingWidth;
  const int maxPixelsHeight = headroom ? headroomSide : backingHeight;
  CGVirtualDisplayDescriptor *desc = makeDescriptor(maxPixelsWidth, maxPixelsHeight, productID, hdr);
  CGVirtualDisplaySettings *settings = makeSettings(logicalWidth, logicalHeight, backingWidth, backingHeight,
                                                    maxPixelsWidth, maxPixelsHeight, fps, hidpi, hdr);
  logDisplayIdentity(stage, desc, maxPixelsWidth, maxPixelsHeight);
  fprintf(stderr,
          "[vd_helper] Geometry (%s): stream=%dx%d@%d logical=%dx%d backing=%dx%d hidpi=%s hdr=%s modes=%lu\n",
          stage, streamWidth, streamHeight, fps, logicalWidth, logicalHeight,
          backingWidth, backingHeight, hidpi ? "yes" : "no", hdr ? "yes" : "no",
          (unsigned long)[settings.modes count]);

  CGVirtualDisplay *display = createDisplay(desc, settings);
  if (!display || display.displayID == 0) {
    return NO;
  }

  keepAlive = display;
  keepDesc = desc;
  uint32_t resultID = display.displayID;
  fprintf(stderr, "[vd_helper +%lldms] Display %u created (%s), activating...\n", vdElapsedMs(), resultID, stage);
  logLiveDisplayIdentity(resultID);

  CGDisplayConfigRef cgConfig = NULL;
  CGError err = SLSBeginDisplayConfiguration(&cgConfig);
  fprintf(stderr, "[vd_helper +%lldms] SLSBeginDisplayConfiguration: %d\n", vdElapsedMs(), err);
  if (err == kCGErrorSuccess && cgConfig) {
    err = SLSConfigureDisplayEnabled(cgConfig, resultID, true);
    fprintf(stderr, "[vd_helper +%lldms] SLSConfigureDisplayEnabled(%u, true): %d\n", vdElapsedMs(), resultID, err);
    CGDirectDisplayID mainDisplay = CGMainDisplayID();
    CGRect mainBounds = CGDisplayBounds(mainDisplay);
    SLSConfigureDisplayOrigin(cgConfig, resultID,
                              (int32_t)llround(mainBounds.origin.x + mainBounds.size.width),
                              (int32_t)llround(mainBounds.origin.y));
    CGError completeErr = SLSCompleteDisplayConfiguration(cgConfig, kCGConfigureForSession, 0);
    fprintf(stderr, "[vd_helper +%lldms] SLSCompleteDisplayConfiguration: %d\n", vdElapsedMs(), completeErr);
  }

  BOOL valid = waitForDisplayValidation(resultID, logicalWidth, logicalHeight,
                                        backingWidth, backingHeight, fps, hidpi,
                                        100, 1000, YES);
  if (hidpi && !valid) {
    tryLegacyModeSelection(resultID, logicalWidth, logicalHeight, backingWidth, backingHeight, fps);
    // The mode switch can change the arrangement, so re-check mirroring as well.
    valid = waitForDisplayValidation(resultID, logicalWidth, logicalHeight,
                                     backingWidth, backingHeight, fps, hidpi,
                                     0, 300, YES);
  }
  if (!valid && !hidpi) {
    // Compatibility fallback for older WindowServer versions. Never use
    // this path for HiDPI: macOS 26 ignores/rejects virtual-display mode
    // switching, so HiDPI must be selected during creation.
    CGDisplayModeRef wanted = copyMatchingDisplayMode(
      resultID, logicalWidth, logicalHeight, backingWidth, backingHeight, fps, NULL
    );
    if (wanted) {
      CGError modeErr = CGDisplaySetDisplayMode(resultID, wanted, NULL);
      fprintf(stderr, "[vd_helper] Native 1x compatibility mode switch: %d\n", modeErr);
      CFRelease(wanted);
    }
    valid = waitForDisplayValidation(resultID, logicalWidth, logicalHeight,
                                     backingWidth, backingHeight, fps, NO,
                                     50, 500, NO);
  }

  if (valid) {
    currentHidpi = hidpi;
    currentHDR = hdr;
    currentHeadroom = headroom;
    uint32_t count = 0;
    BOOL found = checkDisplayInList(resultID, &count);
    fprintf(stderr, "[vd_helper] Display %u - %s in active list (%u total)\n", resultID, found ? "FOUND" : "NOT found", count);
    double potEDR = hdr ? measurePotentialEDR(resultID, YES) : 1.0;
    if (outDisplayID) *outDisplayID = resultID;
    if (outPotentialEDR) *outPotentialEDR = potEDR;
    return YES;
  }

  fprintf(stderr, "[vd_helper] Requested display mode validation failed (%s)\n", stage);
  deactivateDisplay(resultID);
  keepAlive = nil;
  keepDesc = nil;
  return NO;
}

static BOOL handleInPlaceResize(int logicalWidth, int logicalHeight,
                                int backingWidth, int backingHeight,
                                int fps, BOOL hidpi, BOOL hdr,
                                char *reasonBuf, size_t reasonSize) {
  if (reasonBuf && reasonSize > 0) {
    reasonBuf[0] = '\0';
  }
  if (shouldExit || !keepAlive || !keepDesc || keepAlive.displayID == 0) {
    if (reasonBuf && reasonSize > 0) {
      snprintf(reasonBuf, reasonSize, "not_ready");
    }
    return NO;
  }
  if (hdr != currentHDR || ((hidpi || currentHidpi) && !currentHeadroom)) {
    fprintf(stderr, "[vd_helper] In-place resize skipped (hdr change or exact-size HiDPI descriptor requires recreate)\n");
    if (reasonBuf && reasonSize > 0) {
      snprintf(reasonBuf, reasonSize, hdr != currentHDR ? "hdr_change" : "exact_descriptor");
    }
    return NO;
  }
  if (logicalWidth <= 0 || logicalHeight <= 0 ||
      backingWidth <= 0 || backingHeight <= 0 || fps <= 0 ||
      (unsigned int)backingWidth > keepDesc.maxPixelsWide ||
      (unsigned int)backingHeight > keepDesc.maxPixelsHigh) {
    fprintf(stderr, "[vd_helper] In-place resize logical=%dx%d backing=%dx%d invalid or exceeds descriptor max %ux%u\n",
            logicalWidth, logicalHeight, backingWidth, backingHeight, keepDesc.maxPixelsWide, keepDesc.maxPixelsHigh);
    if (reasonBuf && reasonSize > 0) {
      snprintf(reasonBuf, reasonSize, "bounds_%dx%d_max_%ux%u",
               backingWidth, backingHeight, keepDesc.maxPixelsWide, keepDesc.maxPixelsHigh);
    }
    return NO;
  }

  const double startUptime = [[NSProcessInfo processInfo] systemUptime];
  CGVirtualDisplaySettings *settings = makeSettings(logicalWidth, logicalHeight,
                                                    backingWidth, backingHeight,
                                                    (int)keepDesc.maxPixelsWide, (int)keepDesc.maxPixelsHigh,
                                                    fps, hidpi, hdr);
  if (![keepAlive applySettings:settings]) {
    fprintf(stderr, "[vd_helper] In-place applySettings failed for %dx%d@%d\n", backingWidth, backingHeight, fps);
    if (reasonBuf && reasonSize > 0) {
      snprintf(reasonBuf, reasonSize, "apply_settings_failed");
    }
    return NO;
  }

  const CGDirectDisplayID displayID = keepAlive.displayID;
  // On macOS 26, CGVirtualDisplay applySettings: pushes the updated mode list to the driver
  // asynchronously, but WindowServer does not refresh its active mode table until a display
  // configuration transaction is committed. Commit a zero-move origin configuration on the
  // existing display so WindowServer activates the new mode in-place without disabling the
  // display or interrupting ScreenCaptureKit.
  const uint64_t beforeCommitSeq = atomic_load_explicit(&displayReconfigSeq, memory_order_acquire);
  const CGRect currentBounds = CGDisplayBounds(displayID);
  CGDisplayConfigRef commitCfg = NULL;
  if (CGBeginDisplayConfiguration(&commitCfg) == kCGErrorSuccess && commitCfg) {
    CGConfigureDisplayOrigin(commitCfg, displayID,
                             (int32_t)llround(currentBounds.origin.x),
                             (int32_t)llround(currentBounds.origin.y));
    const CGError commitErr = CGCompleteDisplayConfiguration(commitCfg, kCGConfigureForSession);
    if (commitErr != kCGErrorSuccess) {
      fprintf(stderr, "[vd_helper] In-place display config commit returned %d\n", commitErr);
    }
  }
  waitForReconfigOrTimeoutMs(150, beforeCommitSeq);

  BOOL valid = validateDisplay(displayID, logicalWidth, logicalHeight,
                               backingWidth, backingHeight, fps, hidpi, YES);
  if (!valid) {
    // If WindowServer kept a previously remembered mode instead of auto-activating the new
    // preferred mode, switch explicitly via transactional display configuration.
    CGDisplayModeRef wanted = copyMatchingDisplayMode(
      displayID, logicalWidth, logicalHeight, backingWidth, backingHeight, fps, NULL
    );
    if (!wanted) {
      valid = waitForDisplayValidation(displayID, logicalWidth, logicalHeight,
                                       backingWidth, backingHeight, fps, hidpi,
                                       0, 200, NO);
      if (!valid) {
        wanted = copyMatchingDisplayMode(
          displayID, logicalWidth, logicalHeight, backingWidth, backingHeight, fps, NULL
        );
      }
    }
    if (!valid && wanted) {
      CGDisplayConfigRef modeCfg = NULL;
      CGError modeErr = CGBeginDisplayConfiguration(&modeCfg);
      if (modeErr == kCGErrorSuccess && modeCfg) {
        modeErr = CGConfigureDisplayWithDisplayMode(modeCfg, displayID, wanted, NULL);
        if (modeErr == kCGErrorSuccess) {
          modeErr = CGCompleteDisplayConfiguration(modeCfg, kCGConfigureForSession);
        } else {
          CGCancelDisplayConfiguration(modeCfg);
        }
      }
      if (modeErr != kCGErrorSuccess) {
        CGDisplaySetDisplayMode(displayID, wanted, NULL);
      }
      CFRelease(wanted);
      valid = validateDisplay(displayID, logicalWidth, logicalHeight,
                              backingWidth, backingHeight, fps, hidpi, YES);
      if (!valid) {
        valid = waitForDisplayValidation(displayID, logicalWidth, logicalHeight,
                                         backingWidth, backingHeight, fps, hidpi,
                                         0, 200, NO);
      }
    }
  }

  if (valid) {
    currentHidpi = hidpi;
    fprintf(stderr, "[vd_helper] In-place resize succeeded in %.0fms: display=%u logical=%dx%d backing=%dx%d@%d\n",
            ([[NSProcessInfo processInfo] systemUptime] - startUptime) * 1000.0,
            displayID, logicalWidth, logicalHeight, backingWidth, backingHeight, fps);
  } else if (reasonBuf && reasonSize > 0) {
    if (!checkDisplayInList(displayID, NULL)) {
      snprintf(reasonBuf, reasonSize, "validation_not_in_list");
    } else {
      CGDisplayModeRef mode = CGDisplayCopyDisplayMode(displayID);
      if (!mode) {
        snprintf(reasonBuf, reasonSize, "validation_null_mode");
      } else {
        const size_t lw = CGDisplayModeGetWidth(mode);
        const size_t lh = CGDisplayModeGetHeight(mode);
        const size_t pw = CGDisplayModeGetPixelWidth(mode);
        const size_t ph = CGDisplayModeGetPixelHeight(mode);
        const double rf = CGDisplayModeGetRefreshRate(mode);
        CFRelease(mode);
        const size_t dw = CGDisplayPixelsWide(displayID);
        const size_t dh = CGDisplayPixelsHigh(displayID);
        snprintf(reasonBuf, reasonSize, "validation_mode_%zux%zu_px_%zux%zu_dp_%zux%zu_rf_%.0f",
                 lw, lh, pw, ph, dw, dh, rf);
      }
    }
  }
  return valid;
}

int main(int argc, const char *argv[]) {
  @autoreleasepool {
    vdStartUptime = [[NSProcessInfo processInfo] systemUptime];
    if (argc != 9 && argc != 10) {
      fprintf(stdout, "0\n");
      fflush(stdout);
      return 1;
    }

    int streamWidth = atoi(argv[1]);
    int streamHeight = atoi(argv[2]);
    int fps = atoi(argv[3]);
    int logicalWidth = atoi(argv[4]);
    int logicalHeight = atoi(argv[5]);
    int backingWidth = atoi(argv[6]);
    int backingHeight = atoi(argv[7]);
    uint32_t productID = (uint32_t)strtoul(argv[8], NULL, 10);
    BOOL enableHDR = NO;
    if (argc == 10) {
      if (strcmp(argv[9], "1") == 0) {
        enableHDR = YES;
      } else if (strcmp(argv[9], "0") != 0) {
        fprintf(stderr, "[vd_helper] Invalid hdr argument: %s (expected 0 or 1)\n", argv[9]);
        fprintf(stdout, "0\n");
        fflush(stdout);
        return 1;
      }
    }

    if (streamWidth <= 0 || streamHeight <= 0 || logicalWidth <= 0 || logicalHeight <= 0 ||
        backingWidth <= 0 || backingHeight <= 0 || fps <= 0 || productID == 0) {
      fprintf(stdout, "0\n");
      fflush(stdout);
      return 1;
    }

    // Runtime availability check
    if (!NSClassFromString(@"CGVirtualDisplay")) {
      fprintf(stderr, "[vd_helper] CGVirtualDisplay API not available\n");
      fprintf(stdout, "0\n");
      fflush(stdout);
      return 1;
    }

    Class modeClass = NSClassFromString(@"CGVirtualDisplayMode");
    if (enableHDR && ![modeClass instancesRespondToSelector:@selector(initWithWidth:height:refreshRate:transferFunction:)]) {
      fprintf(stderr, "[vd_helper] CGVirtualDisplayMode transferFunction selector unavailable; falling back to SDR\n");
      enableHDR = NO;
    }

    // Initialize NSApplication
    [NSApplication sharedApplication];
    [NSApp setActivationPolicy:NSApplicationActivationPolicyProhibited];

    // Set up shutdown handlers (GCD signal sources & stdin EOF monitoring)
    setupShutdownHandlers();

    displayReconfigSem = dispatch_semaphore_create(0);
    CGDisplayRegisterReconfigurationCallback(displayReconfigCallback, NULL);

    const BOOL hidpi = (logicalWidth != streamWidth || logicalHeight != streamHeight) ||
                       (backingWidth != logicalWidth || backingHeight != logicalHeight);

    uint32_t resultID = 0;
    double potEDR = 1.0;
    int actualLogicalW = logicalWidth;
    int actualLogicalH = logicalHeight;
    int actualBackingW = backingWidth;
    int actualBackingH = backingHeight;
    uint32_t actualProductID = productID;

    // Attempt 1: requested (hidpi, enableHDR)
    BOOL ok = tryCreateActivateAndValidate("descriptor",
                                           streamWidth, streamHeight, fps,
                                           logicalWidth, logicalHeight,
                                           backingWidth, backingHeight,
                                           productID, hidpi, enableHDR, YES,
                                           &resultID, &potEDR);

    // Compatibility: WindowServer versions that refuse to synthesize the HiDPI mode below the
    // descriptor maximum need a descriptor sized exactly to this geometry (no in-place resize).
    if (!ok && hidpi) {
      fprintf(stderr, "[vd_helper] HiDPI creation with resize headroom failed; retrying with exact descriptor\n");
      ok = tryCreateActivateAndValidate("descriptor-exact",
                                        streamWidth, streamHeight, fps,
                                        logicalWidth, logicalHeight,
                                        backingWidth, backingHeight,
                                        productID, YES, enableHDR, NO,
                                        &resultID, &potEDR);
    }

    // Attempt 2: if HiDPI + HDR failed, try native 1x HDR on MIZAR_VD_NATIVE_PRODUCT_ID
    if (!ok && hidpi && enableHDR) {
      fprintf(stderr, "[vd_helper] HiDPI HDR creation failed; falling back to native %dx%d 1x HDR\n",
              streamWidth, streamHeight);
      ok = tryCreateActivateAndValidate("fallback-1x-hdr",
                                        streamWidth, streamHeight, fps,
                                        streamWidth, streamHeight,
                                        streamWidth, streamHeight,
                                        MIZAR_VD_NATIVE_PRODUCT_ID, NO, YES, YES,
                                        &resultID, &potEDR);
      if (ok) {
        actualLogicalW = streamWidth;
        actualLogicalH = streamHeight;
        actualBackingW = streamWidth;
        actualBackingH = streamHeight;
        actualProductID = MIZAR_VD_NATIVE_PRODUCT_ID;
      }
    }

    // Attempt 3: if HiDPI or HDR failed, fall back to guaranteed native 1x SDR on MIZAR_VD_NATIVE_PRODUCT_ID
    if (!ok && (hidpi || enableHDR)) {
      fprintf(stderr, "[vd_helper] Falling back to native %dx%d 1x SDR\n", streamWidth, streamHeight);
      ok = tryCreateActivateAndValidate("fallback-1x-sdr",
                                        streamWidth, streamHeight, fps,
                                        streamWidth, streamHeight,
                                        streamWidth, streamHeight,
                                        MIZAR_VD_NATIVE_PRODUCT_ID, NO, NO, YES,
                                        &resultID, &potEDR);
      if (ok) {
        actualLogicalW = streamWidth;
        actualLogicalH = streamHeight;
        actualBackingW = streamWidth;
        actualBackingH = streamHeight;
        actualProductID = MIZAR_VD_NATIVE_PRODUCT_ID;
      }
    }

    if (ok && resultID != 0) {
      if (stdin_src) {
        dispatch_resume(stdin_src);
      }
      fprintf(stdout, "%u %.4f %d %d %d %d %u\n",
              resultID, potEDR, actualLogicalW, actualLogicalH,
              actualBackingW, actualBackingH, actualProductID);
      fflush(stdout);

      while (!shouldExit) {
        CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.5, false);
      }
      // Cancel stdin control source and drain any in-flight handleInPlaceResize before releasing display objects.
      if (stdin_src) {
        dispatch_source_cancel(stdin_src);
      }
      if (ctrl_queue) {
        dispatch_sync(ctrl_queue, ^{});
      }
      CGDisplayRemoveReconfigurationCallback(displayReconfigCallback, NULL);
      fprintf(stderr, "[vd_helper] Shutting down, releasing display %u\n", resultID);
      keepAlive = nil;
      keepDesc = nil;
      return 0;
    }

    CGDisplayRemoveReconfigurationCallback(displayReconfigCallback, NULL);
    fprintf(stderr, "[vd_helper] Failed to create a validated virtual display\n");
    fprintf(stdout, "0\n");
    fflush(stdout);
    return 1;
  }
  return 0;
}
