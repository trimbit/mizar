/**
 * @file src/platform/macos/sc_capture.m
 * @brief ScreenCaptureKit-based capture implementation for macOS 12.3+.
 * @details Captures both video AND system audio using Apple's ScreenCaptureKit API.
 */
#import "sc_capture.h"
#import "macos_colorimetry.h"
#import "metal_downscaler.h"
#import "sc_capture_pacing.h"
#import "sc_capture_pipeline.h"
#import "virtual_display.h"
#import "virtual_display_barrier.h"
#import "virtual_display_identity.h"

// system includes
#import <dlfcn.h>
#import <math.h>
#import <os/lock.h>
#import <time.h>

static void resolveDisplayBackingGeometry(
    CGDirectDisplayID displayID,
    SCContentFilter *filter,
    SCDisplay *display,
    int *outWidth,
    int *outHeight,
    double *outDisplayHz
) {
    int resolvedW = 0;
    int resolvedH = 0;
    double displayHz = 0.0;

    // 1. Authoritative virtual display backing from vd_helper: in headless/child processes
    // (such as mizar-core) CGDisplayCopyDisplayMode can return NULL for newly recreated
    // virtual displays, and macOS 26 CGDisplayPixelsWide/High report logical points instead
    // of the 2x Retina backing size.
    if (displayID != 0 && displayID == virtual_display_get_id()) {
        int vdLogW = 0, vdLogH = 0, vdBackW = 0, vdBackH = 0;
        if (virtual_display_get_actual_mode(&vdLogW, &vdLogH, &vdBackW, &vdBackH) &&
            vdBackW > 0 && vdBackH > 0) {
            resolvedW = vdBackW;
            resolvedH = vdBackH;
        }
    }

    // 2. CoreGraphics display mode (also provides refresh rate when available).
    CGDisplayModeRef mode = CGDisplayCopyDisplayMode(displayID);
    if (mode) {
        displayHz = CGDisplayModeGetRefreshRate(mode);
        if (resolvedW <= 0 || resolvedH <= 0) {
            const int pixW = (int) CGDisplayModeGetPixelWidth(mode);
            const int pixH = (int) CGDisplayModeGetPixelHeight(mode);
            if (pixW > 0 && pixH > 0) {
                resolvedW = pixW;
                resolvedH = pixH;
            }
        }
        CFRelease(mode);
    }

    // 3. ScreenCaptureKit filter pointPixelScale fallback for physical Retina displays
    // when CGDisplayCopyDisplayMode is unavailable.
#if defined(__MAC_14_0) && __MAC_OS_X_VERSION_MAX_ALLOWED >= __MAC_14_0
    if (resolvedW <= 0 || resolvedH <= 0) {
        if (filter && display && display.width > 0 && display.height > 0) {
            const double pps = filter.pointPixelScale > 0.0f ? (double) filter.pointPixelScale : 1.0;
            const int scaledW = (int) llround((double) display.width * pps);
            const int scaledH = (int) llround((double) display.height * pps);
            if (scaledW > 0 && scaledH > 0) {
                resolvedW = scaledW;
                resolvedH = scaledH;
            }
        }
    }
#else
    (void) filter;
    (void) display;
#endif

    // 4. Final fallback to CGDisplayPixelsWide/High.
    if (resolvedW <= 0 || resolvedH <= 0) {
        resolvedW = (int) CGDisplayPixelsWide(displayID);
        resolvedH = (int) CGDisplayPixelsHigh(displayID);
    }

    if (outWidth) *outWidth = resolvedW;
    if (outHeight) *outHeight = resolvedH;
    if (outDisplayHz) *outDisplayHz = displayHz;
}

static BOOL isPrivacyIndicatorWindow(NSString *title, NSString *bundleIdentifier) {
    return [title isEqualToString:@"StatusIndicator"] && bundleIdentifier.length == 0;
}

// SCShareableContent queries take 0.5-2s right after WindowServer reconfigures displays. The content
// that confirmed a new virtual display is handed to the capture created next, so it is queried once.
static const NSTimeInterval kReadyContentMaxAgeSec = 3.0;
static os_unfair_lock readyContentLock = OS_UNFAIR_LOCK_INIT;
static SCShareableContent *readyContent = nil;
static CGDirectDisplayID readyContentDisplayID = kCGNullDirectDisplay;
static NSTimeInterval readyContentUptime = 0.0;

static void storeReadyContent(SCShareableContent *content, CGDirectDisplayID displayID) {
    os_unfair_lock_lock(&readyContentLock);
    SCShareableContent *previous = readyContent;
    readyContent = content;
    readyContentDisplayID = displayID;
    readyContentUptime = [[NSProcessInfo processInfo] systemUptime];
    os_unfair_lock_unlock(&readyContentLock);
    (void) previous;  // Released after unlocking.
}

static SCShareableContent *takeReadyContent(CGDirectDisplayID displayID) {
    os_unfair_lock_lock(&readyContentLock);
    SCShareableContent *content = readyContent;
    const BOOL usable = content && readyContentDisplayID == displayID &&
                        [[NSProcessInfo processInfo] systemUptime] - readyContentUptime <= kReadyContentMaxAgeSec;
    readyContent = nil;
    os_unfair_lock_unlock(&readyContentLock);
    return usable ? content : nil;
}

void macos_invalidate_sck_ready_content(void) {
    os_unfair_lock_lock(&readyContentLock);
    SCShareableContent *previous = readyContent;
    readyContent = nil;
    readyContentDisplayID = kCGNullDirectDisplay;
    readyContentUptime = 0.0;
    os_unfair_lock_unlock(&readyContentLock);
    (void) previous;  // Released after unlocking.
}

static BOOL isDisplayCaptureTargetValid(CGDirectDisplayID displayID, int targetWidth, int targetHeight) {
    const CGRect bounds = (displayID != kCGNullDirectDisplay) ? CGDisplayBounds(displayID) : CGRectZero;
    const vd_capture_target_check_t check = {
        .display_id = (uint32_t) displayID,
        .is_online = (displayID != kCGNullDirectDisplay) && (CGDisplayIsOnline(displayID) ? true : false),
        .bounds_width = (!CGRectIsEmpty(bounds) && isfinite(bounds.size.width)) ? (int) llround(bounds.size.width) : 0,
        .bounds_height = (!CGRectIsEmpty(bounds) && isfinite(bounds.size.height)) ? (int) llround(bounds.size.height) : 0,
        .target_width = targetWidth,
        .target_height = targetHeight,
        .reconfig_barrier_active = (displayID != kCGNullDirectDisplay &&
                                    displayID == virtual_display_get_id() &&
                                    virtual_display_is_reconfiguring()),
    };
    return vd_capture_target_is_valid(&check) ? YES : NO;
}

static NSArray<SCWindow *> *privacyIndicatorWindows(SCShareableContent *content) {
    NSMutableArray<SCWindow *> *windows = [NSMutableArray array];
    for (SCWindow *window in content.windows) {
        if (isPrivacyIndicatorWindow(window.title, window.owningApplication.bundleIdentifier)) {
            [windows addObject:window];
        }
    }
    return windows;
}

@implementation SCCapture {
  /// Guards the scalar capture settings and the skipped-frame counter, which are written from
  /// the capture and encoder threads and read on the ScreenCaptureKit sample queues.
  os_unfair_lock _stateLock;

  /// ScreenCaptureKit deliveries that carried no image content and were not forwarded downstream.
  NSUInteger _idleSampleBuffersSkipped;
  NSUInteger _statusIdleSkipped;
  NSUInteger _statusOtherSkipped;
  NSUInteger _nullPixelBufferSkipped;
  NSUInteger _pacedSkipped;
  NSInteger _lastOtherStatus;
  NSString *_lastCaptureConfigSummary;
  SCStreamConfiguration *_activeConfig;
  int _expectedOutputWidth;
  int _expectedOutputHeight;

  /// Phase-preserving fractional pacer used only when target FPS is below display Hz.
  macos_sck_fractional_pacer_t _fractionalPacer;

  /// Optional Metal MPS downscaler used when source backing exceeds target stream size.
  macos_metal_downscaler_t *_downscaler;
}

+ (BOOL)isAvailable {
    return YES;
}

static NSString *extractPreferredProductName(NSDictionary *info) {
    if (![info isKindOfClass:[NSDictionary class]]) {
        return nil;
    }
    NSDictionary *names = info[@kDisplayProductName];
    if (![names isKindOfClass:[NSDictionary class]] || names.count == 0) {
        return nil;
    }
    NSString *localeId = [NSLocale currentLocale].localeIdentifier;
    NSArray<NSString *> *preferredKeys = localeId.length > 0
        ? @[localeId, @"en_US", @"en"]
        : @[@"en_US", @"en"];
    for (NSString *key in preferredKeys) {
        id val = names[key];
        if ([val isKindOfClass:[NSString class]]) {
            NSString *trimmed = [(NSString *)val stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
            if (trimmed.length > 0) {
                return trimmed;
            }
        }
    }
    for (id val in [names allValues]) {
        if ([val isKindOfClass:[NSString class]]) {
            NSString *trimmed = [(NSString *)val stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
            if (trimmed.length > 0) {
                return trimmed;
            }
        }
    }
    return nil;
}

static NSString *lookupDisplayNameFromCoreDisplay(CGDirectDisplayID displayID) {
    // CoreDisplay_DisplayCreateInfoDictionary is thread-safe and works reliably on Apple Silicon
    // (including headless/background threads where AppKit's [NSScreen screens] may lag or warn).
    typedef CFDictionaryRef (*CoreDisplayCreateInfoFn)(CGDirectDisplayID);
    static CoreDisplayCreateInfoFn createInfoFn = NULL;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        createInfoFn = (CoreDisplayCreateInfoFn)dlsym(RTLD_DEFAULT, "CoreDisplay_DisplayCreateInfoDictionary");
    });
    if (!createInfoFn) {
        return nil;
    }
    CFDictionaryRef info = createInfoFn(displayID);
    if (!info) {
        return nil;
    }
    NSString *name = extractPreferredProductName((__bridge NSDictionary *)info);
    CFRelease(info);
    return name.length > 0 ? name : nil;
}

static NSString *fallbackDisplayName(CGDirectDisplayID displayID) {
    if (CGDisplayIsBuiltin(displayID)) {
        return @"Built-in Display";
    }
    size_t w = CGDisplayPixelsWide(displayID);
    size_t h = CGDisplayPixelsHigh(displayID);
    CGDisplayModeRef mode = CGDisplayCopyDisplayMode(displayID);
    if (mode) {
        size_t pw = CGDisplayModeGetPixelWidth(mode);
        size_t ph = CGDisplayModeGetPixelHeight(mode);
        if (pw > 0 && ph > 0) {
            w = pw;
            h = ph;
        }
        CFRelease(mode);
    }
    if (w > 0 && h > 0) {
        return [NSString stringWithFormat:@"macOS Display (%zux%zu)", w, h];
    }
    return @"macOS Display";
}

+ (NSArray<NSDictionary *> *)displayNames {
    CGDirectDisplayID displays[kMaxDisplays];
    uint32_t count;
    if (CGGetActiveDisplayList(kMaxDisplays, displays, &count) != kCGErrorSuccess) {
        return [NSArray array];
    }

    NSMutableArray *result = [NSMutableArray array];

    for (uint32_t i = 0; i < count; i++) {
        NSString *displayName = [self getDisplayName:displays[i]];
        if (displayName.length == 0) {
            displayName = fallbackDisplayName(displays[i]);
        }
        [result addObject:@{
            @"id": [NSNumber numberWithUnsignedInt:displays[i]],
            @"name": [NSString stringWithFormat:@"%d", displays[i]],
            @"displayName": displayName,
        }];
    }

    return [NSArray arrayWithArray:result];
}

+ (NSString *)getDisplayName:(CGDirectDisplayID)displayID {
    if (displayID == 0) {
        return nil;
    }
    if (displayID == virtual_display_get_id()) {
        return @MIZAR_VD_DISPLAY_NAME;
    }
    NSString *edidName = lookupDisplayNameFromCoreDisplay(displayID);
    if (edidName.length > 0) {
        return edidName;
    }
    if ([NSThread isMainThread]) {
        for (NSScreen *screen in [NSScreen screens]) {
            if ([screen.deviceDescription[@"NSScreenNumber"] isEqualToNumber:[NSNumber numberWithUnsignedInt:displayID]]) {
                NSString *trimmed = [screen.localizedName stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
                if (trimmed.length > 0) {
                    return trimmed;
                }
            }
        }
    }
    return fallbackDisplayName(displayID);
}

- (instancetype)initWithDisplay:(CGDirectDisplayID)displayID
                      frameRate:(int)frameRate {
    if (displayID == kCGNullDirectDisplay) {
        NSLog(@"[SCCapture] Refusing to initialize capture for displayID=0");
        return nil;
    }
    const CGRect initialBounds = CGDisplayBounds(displayID);
    if (!CGDisplayIsOnline(displayID) || CGRectIsEmpty(initialBounds) ||
        initialBounds.size.width <= 0.0 || initialBounds.size.height <= 0.0) {
        NSLog(@"[SCCapture] Refusing to initialize capture for offline or zero-bounds display %u (online=%d, bounds=%.0fx%.0f)",
              displayID, CGDisplayIsOnline(displayID) ? 1 : 0,
              initialBounds.size.width, initialBounds.size.height);
        return nil;
    }
    self = [super init];
    if (self) {
        _stateLock = (os_unfair_lock) OS_UNFAIR_LOCK_INIT;

        self.displayID = displayID;
        self.frameRate = frameRate;
        self.pixelFormat = kCVPixelFormatType_32BGRA;

        int initialSrcW = 0;
        int initialSrcH = 0;
        resolveDisplayBackingGeometry(displayID, nil, nil, &initialSrcW, &initialSrcH, NULL);
        self.frameWidth = initialSrcW;
        self.frameHeight = initialSrcH;
        self.sourceWidth = initialSrcW;
        self.sourceHeight = initialSrcH;

        // Create dispatch queue for video processing.
        // Note: relative_priority must be in [QOS_MIN_RELATIVE_PRIORITY, 0]; positive values
        // cause dispatch_queue_attr_make_with_qos_class to return NULL (silently falling back
        // to default QoS). 0 is the highest relative priority within QOS_CLASS_USER_INTERACTIVE.
        dispatch_queue_attr_t qos = dispatch_queue_attr_make_with_qos_class(
            DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INTERACTIVE, 0);
        self.videoQueue = dispatch_queue_create("dev.lizardbyte.sunshine.videoQueue", qos);

        // Ensure display is awake before querying ScreenCaptureKit shareable content
        macos_wake_display();

        self.shareableContent = takeReadyContent(displayID);
        if (self.shareableContent) {
            return self;
        }

        // Initialize ScreenCaptureKit
        dispatch_semaphore_t initSemaphore = dispatch_semaphore_create(0);
        __block BOOL initSuccess = NO;

        [SCShareableContent getShareableContentWithCompletionHandler:^(SCShareableContent *content, NSError *error) {
            if (error) {
                NSLog(@"[SCCapture] Failed to get shareable content: %@", error.localizedDescription);
            } else {
                self.shareableContent = content;
                initSuccess = YES;
            }
            dispatch_semaphore_signal(initSemaphore);
        }];

        dispatch_semaphore_wait(initSemaphore, dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC));

        if (!initSuccess) {
            return nil;
        }
    }
    return self;
}

- (void)dealloc {
    [self stopCapture];
}

- (void)setFrameWidth:(int)frameWidth {
    os_unfair_lock_lock(&_stateLock);
    _frameWidth = frameWidth;
    os_unfair_lock_unlock(&_stateLock);
}

- (void)setFrameHeight:(int)frameHeight {
    os_unfair_lock_lock(&_stateLock);
    _frameHeight = frameHeight;
    os_unfair_lock_unlock(&_stateLock);
}

- (void)setPixelFormat:(OSType)pixelFormat {
    os_unfair_lock_lock(&_stateLock);
    _pixelFormat = pixelFormat;
    os_unfair_lock_unlock(&_stateLock);
}

- (void)setCaptureDynamicRange:(NSInteger)captureDynamicRange {
    os_unfair_lock_lock(&_stateLock);
    _captureDynamicRange = captureDynamicRange;
    os_unfair_lock_unlock(&_stateLock);
}

- (void)setSdrColorMatrix:(NSString *)sdrColorMatrix {
    NSString *copied = [sdrColorMatrix copy];
    os_unfair_lock_lock(&_stateLock);
    _sdrColorMatrix = copied;
    os_unfair_lock_unlock(&_stateLock);
}

- (void)setSdrColorSpaceName:(NSString *)sdrColorSpaceName {
    NSString *copied = [sdrColorSpaceName copy];
    os_unfair_lock_lock(&_stateLock);
    _sdrColorSpaceName = copied;
    os_unfair_lock_unlock(&_stateLock);
}

- (void)setStopping:(BOOL)stopping {
    os_unfair_lock_lock(&_stateLock);
    _stopping = stopping;
    os_unfair_lock_unlock(&_stateLock);
}

- (void)setFrameWidth:(int)frameWidth frameHeight:(int)frameHeight {
    // Write the pair as one update: vt_encode_device_t calls this from the encoder thread while the
    // capture thread may be building an SCStreamConfiguration.
    os_unfair_lock_lock(&_stateLock);
    _frameWidth = frameWidth;
    _frameHeight = frameHeight;
    os_unfair_lock_unlock(&_stateLock);
}

- (NSUInteger)idleSampleBuffersSkipped {
    os_unfair_lock_lock(&_stateLock);
    NSUInteger skipped = _idleSampleBuffersSkipped;
    os_unfair_lock_unlock(&_stateLock);
    return skipped;
}

- (void)getSkipStatsIdle:(NSUInteger *)idleCount
             otherStatus:(NSUInteger *)otherStatusCount
                  nullPb:(NSUInteger *)nullPbCount
                   paced:(NSUInteger *)pacedCount
         lastOtherStatus:(NSInteger *)lastOtherStatus {
    os_unfair_lock_lock(&_stateLock);
    if (idleCount) *idleCount = _statusIdleSkipped;
    if (otherStatusCount) *otherStatusCount = _statusOtherSkipped;
    if (nullPbCount) *nullPbCount = _nullPixelBufferSkipped;
    if (pacedCount) *pacedCount = _pacedSkipped;
    if (lastOtherStatus) *lastOtherStatus = _lastOtherStatus;
    os_unfair_lock_unlock(&_stateLock);
}

- (NSString *)lastCaptureConfigSummary {
    os_unfair_lock_lock(&_stateLock);
    NSString *copy = [_lastCaptureConfigSummary copy];
    os_unfair_lock_unlock(&_stateLock);
    return copy;
}

- (SCDisplay *)findDisplayWithID:(CGDirectDisplayID)displayID {
    for (SCDisplay *display in self.shareableContent.displays) {
        if (display.displayID == displayID) {
            return display;
        }
    }
    return nil;
}

- (SCDisplay *)findDisplayWithIDRetrying:(CGDirectDisplayID)displayID {
    // First try with cached content
    SCDisplay *display = [self findDisplayWithID:displayID];
    if (display) return display;

    // Refresh SCShareableContent immediately before sleeping, then retry inside one bounded 1.2s window.
    const NSTimeInterval deadline = [[NSProcessInfo processInfo] systemUptime] + 1.2;
    BOOL woke = NO;
    int attempt = 0;

    while (YES) {
        ++attempt;
        if (!woke) {
            NSLog(@"[SCCapture] Display %u not in cached SCShareableContent, waking display and refreshing", displayID);
            macos_wake_display();
            woke = YES;
        }

        dispatch_semaphore_t sem = dispatch_semaphore_create(0);
        __block BOOL success = NO;

        [SCShareableContent getShareableContentWithCompletionHandler:^(SCShareableContent *content, NSError *error) {
            if (!error && content) {
                self.shareableContent = content;
                success = YES;
            }
            dispatch_semaphore_signal(sem);
        }];

        const NSTimeInterval remaining = deadline - [[NSProcessInfo processInfo] systemUptime];
        const NSTimeInterval waitSec = remaining > 0.2 ? (remaining < 2.0 ? remaining : 2.0) : 0.5;
        dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(waitSec * (NSTimeInterval)NSEC_PER_SEC)));

        if (success) {
            display = [self findDisplayWithID:displayID];
            if (display) {
                NSLog(@"[SCCapture] Found display %u after refresh (attempt %d)", displayID, attempt);
                return display;
            }
        }

        const NSTimeInterval after = [[NSProcessInfo processInfo] systemUptime];
        if (after >= deadline) {
            break;
        }
        const NSTimeInterval sleepSec = (deadline - after) < 0.1 ? (deadline - after) : 0.1;
        [NSThread sleepForTimeInterval:sleepSec];
    }

    return nil;
}

- (dispatch_semaphore_t)captureVideo:(VideoFrameCallbackBlock)videoCallback {
    @synchronized(self) {
        // Hot-resume path: reuse the already-running SCStream after an in-place resolution update
        // without stopping/restarting capture or re-querying SCShareableContent. A cursor change made
        // while the capture was paused needs a restart, because a live stream cannot turn the cursor on.
        if (self.stream && !self.stopping && _activeConfig && _activeConfig.showsCursor == _showsCursor) {
            self.videoCallback = videoCallback;
            self.captureSignal = dispatch_semaphore_create(0);
            return self.captureSignal;
        }

        // Stop any existing capture before starting a new one
        if (self.stream) {
            dispatch_semaphore_t stopSem = dispatch_semaphore_create(0);
            [self.stream stopCaptureWithCompletionHandler:^(NSError *error) {
                dispatch_semaphore_signal(stopSem);
            }];
            dispatch_semaphore_wait(stopSem, dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC));
            self.stream = nil;
            _activeConfig = nil;
        }

        self.stopping = NO;  // Reset stopping flag for new capture cycle
        self.videoCallback = videoCallback;
        self.captureSignal = dispatch_semaphore_create(0);

        if (self.displayID == kCGNullDirectDisplay) {
            NSLog(@"[SCCapture] Refusing to start capture for displayID=0");
            self.captureSignal = nil;
            self.videoCallback = nil;
            return nil;
        }
        if (self.displayID == virtual_display_get_id() && virtual_display_is_reconfiguring()) {
            (void) virtual_display_wait_for_barrier(self.displayID, 1500);
        }
        const CGRect preStartBounds = CGDisplayBounds(self.displayID);
        if (!CGDisplayIsOnline(self.displayID) || CGRectIsEmpty(preStartBounds) ||
            preStartBounds.size.width <= 0.0 || preStartBounds.size.height <= 0.0) {
            NSLog(@"[SCCapture] Refusing to start capture for offline/zero-bounds display %u (online=%d, bounds=%.0fx%.0f)",
                  self.displayID, CGDisplayIsOnline(self.displayID) ? 1 : 0,
                  preStartBounds.size.width, preStartBounds.size.height);
            self.captureSignal = nil;
            self.videoCallback = nil;
            return nil;
        }

        SCDisplay *display = [self findDisplayWithIDRetrying:self.displayID];
        if (!display || display.width <= 0 || display.height <= 0) {
            NSLog(@"[SCCapture] Display not found or zero-sized after retries: %u", self.displayID);
            self.captureSignal = nil;
            self.videoCallback = nil;
            return nil;
        }

        // Start with a full-display filter to inspect display backing scale and refresh rate.
        SCContentFilter *filter = [[SCContentFilter alloc] initWithDisplay:display excludingWindows:@[]];

        // Configure the stream
        SCStreamConfiguration *config = [[SCStreamConfiguration alloc] init];

        // Snapshot the settings as one consistent set: vt_encode_device_t can change the capture
        // size/format from the encoder thread while the capture thread starts a new stream.
        int captureWidth;
        int captureHeight;
        int captureSourceWidth;
        int captureSourceHeight;
        int captureFrameRate;
        OSType capturePixelFormat;
        BOOL captureShowsCursor;
        NSInteger captureDynamicRange;
        NSString *captureSdrColorMatrix = nil;
        NSString *captureSdrColorSpaceName = nil;

        os_unfair_lock_lock(&_stateLock);
        captureWidth = _frameWidth;
        captureHeight = _frameHeight;
        captureSourceWidth = _sourceWidth;
        captureSourceHeight = _sourceHeight;
        captureFrameRate = _frameRate;
        capturePixelFormat = _pixelFormat;
        captureShowsCursor = _showsCursor;
        captureDynamicRange = _captureDynamicRange;
        captureSdrColorMatrix = [_sdrColorMatrix copy];
        captureSdrColorSpaceName = [_sdrColorSpaceName copy];
        os_unfair_lock_unlock(&_stateLock);

        double displayHz = 0.0;
        int resolvedSourceW = 0;
        int resolvedSourceH = 0;
        resolveDisplayBackingGeometry(self.displayID, filter, display, &resolvedSourceW, &resolvedSourceH, &displayHz);
        if (resolvedSourceW > 0 && resolvedSourceH > 0) {
            captureSourceWidth = resolvedSourceW;
            captureSourceHeight = resolvedSourceH;
            os_unfair_lock_lock(&_stateLock);
            _sourceWidth = resolvedSourceW;
            _sourceHeight = resolvedSourceH;
            os_unfair_lock_unlock(&_stateLock);
        }
        if (displayHz <= 0.0) {
            for (NSScreen *screen in [NSScreen screens]) {
                NSNumber *screenNumber = screen.deviceDescription[@"NSScreenNumber"];
                if (screenNumber && screenNumber.unsignedIntValue == self.displayID) {
                    displayHz = (double) screen.maximumFramesPerSecond;
                    break;
                }
            }
        }

        const macos_sck_pipeline_plan_t pipelinePlan = macos_sck_pipeline_resolve(
            captureFrameRate,
            displayHz,
            macos_sck_pipeline_env_override()
        );
        if (pipelinePlan.exclude_privacy_indicator) {
            NSArray<SCWindow *> *excludedWindows = privacyIndicatorWindows(self.shareableContent);
            filter = [[SCContentFilter alloc] initWithDisplay:display excludingWindows:excludedWindows];
        }

        const macos_sck_pacing_plan_t pacingPlan = macos_sck_resolve_pacing(captureFrameRate, displayHz);
        os_unfair_lock_lock(&_stateLock);
        if (pacingPlan.mode == MACOS_SCK_PACING_FRACTIONAL) {
            macos_sck_fractional_pacer_reset(&_fractionalPacer, pacingPlan.target_interval_ns, pacingPlan.tolerance_ns);
        } else {
            macos_sck_fractional_pacer_reset(&_fractionalPacer, 0, 0);
        }
        os_unfair_lock_unlock(&_stateLock);

        const macos_metal_downscale_plan_t downscalePlan = macos_metal_downscale_resolve(
            captureSourceWidth,
            captureSourceHeight,
            captureWidth,
            captureHeight,
            captureFrameRate,
            capturePixelFormat,
            macos_metal_downscale_env_override()
        );
        macos_metal_downscaler_t *newDownscaler = NULL;
        macos_downscale_mode_e activeDownscaleMode = MACOS_DOWNSCALE_NONE;
        if (downscalePlan.mode != MACOS_DOWNSCALE_NONE) {
            newDownscaler = macos_metal_downscaler_create(
                downscalePlan.target_width,
                downscalePlan.target_height,
                capturePixelFormat,
                downscalePlan.mode
            );
            if (newDownscaler) {
                activeDownscaleMode = downscalePlan.mode;
            } else {
                NSLog(@"[SCCapture] Metal downscaler init failed (%dx%d -> %dx%d); falling back to SCK downscale",
                      downscalePlan.sck_width, downscalePlan.sck_height,
                      downscalePlan.target_width, downscalePlan.target_height);
            }
        }
        os_unfair_lock_lock(&_stateLock);
        macos_metal_downscaler_t *oldDownscaler = _downscaler;
        _downscaler = newDownscaler;
        _expectedOutputWidth = captureWidth;
        _expectedOutputHeight = captureHeight;
        os_unfair_lock_unlock(&_stateLock);
        macos_metal_downscaler_release(oldDownscaler);

        config.width = newDownscaler ? downscalePlan.sck_width : captureWidth;
        config.height = newDownscaler ? downscalePlan.sck_height : captureHeight;
        if (config.width == 0 || config.height == 0 ||
            !isDisplayCaptureTargetValid(self.displayID, (int) config.width, (int) config.height)) {
            NSLog(@"[SCCapture] Aborting stream start: invalid display %u or zero capture size (%lux%lu)",
                  self.displayID, (unsigned long) config.width, (unsigned long) config.height);
            os_unfair_lock_lock(&_stateLock);
            macos_metal_downscaler_t *staleDownscaler = _downscaler;
            _downscaler = NULL;
            os_unfair_lock_unlock(&_stateLock);
            macos_metal_downscaler_release(staleDownscaler);
            self.captureSignal = nil;
            self.videoCallback = nil;
            return nil;
        }
#if defined(__MAC_14_0) && __MAC_OS_X_VERSION_MAX_ALLOWED >= __MAC_14_0
        if (newDownscaler) {
            config.captureResolution = SCCaptureResolutionBest;
        }
#endif
        if (pipelinePlan.ignore_shadows_display || pipelinePlan.should_be_opaque) {
#if defined(__MAC_14_0) && __MAC_OS_X_VERSION_MAX_ALLOWED >= __MAC_14_0
            if (pipelinePlan.ignore_shadows_display) {
                config.ignoreShadowsDisplay = YES;
            }
            if (pipelinePlan.should_be_opaque) {
                config.shouldBeOpaque = YES;
            }
#else
            NSLog(@"[SCCapture] Pipeline mode %s requires macOS 14 SDK; using direct display capture",
                  macos_sck_pipeline_mode_name(pipelinePlan.mode));
#endif
        }
        // Always use kCMTimeZero: prevents vblank jitter drops on native-rate displays and
        // avoids SCK's hardware timer counting SCFrameStatusIdle callbacks on sub-native rates
        // (which are paced in software after filtering idle frames).
        config.minimumFrameInterval = kCMTimeZero;
        config.pixelFormat = capturePixelFormat;
        // A stream with another shape than the display gets borders. The property does not retain its
        // value, so it has to be a constant.
        config.backgroundColor = CGColorGetConstantColor(kCGColorBlack);
        // Apple's SCStreamConfiguration.queueDepth header specifies a maximum of 8 frames.
        // Idle capture-pool slots release their CMSampleBufferRef immediately (via av_img_t::release_backing),
        // keeping simultaneously retained SCK IOSurfaces <= 4 (well within queueDepth=8).
        config.queueDepth = 8;
        config.showsCursor = captureShowsCursor;

        // An HDR picture needs the dynamic range and an explicit Rec.2100 color space together. Asking
        // for the dynamic range alone leaves ScreenCaptureKit tagging frames with the display's SDR ICC
        // profile, which is a silent failure: the stream would carry SDR pixels under HDR labels. Only
        // Apple Silicon on macOS 15 or newer can deliver an HDR capture at all, which the caller has
        // already checked.
        const char *appliedColorSpace = "<display>";
        const char *appliedColorMatrix = "<default>";
        if (captureDynamicRange != 0) {
#if defined(__MAC_15_0) && __MAC_OS_X_VERSION_MAX_ALLOWED >= __MAC_15_0
            config.captureDynamicRange = (SCCaptureDynamicRange) captureDynamicRange;
            if (self.hdrColorSpaceName.length > 0) {
                config.colorSpaceName = (__bridge CFStringRef) self.hdrColorSpaceName;
                appliedColorSpace = self.hdrColorSpaceName.UTF8String ?: "<unset>";
            }
            NSLog(@"[SCCapture] HDR capture requested: dynamicRange=%ld colorSpace=%s", (long) captureDynamicRange,
                  self.hdrColorSpaceName.UTF8String ?: "<unset>");
#else
            NSLog(@"[SCCapture] HDR capture requested, but built without macOS 15 SDK; capturing SDR");
#endif
        } else {
            // SCStreamConfiguration.colorMatrix is documented for 420v/420f only; align it with the
            // session's negotiated YCbCr matrix so ScreenCaptureKit converts on the GPU in one pass
            // instead of forcing VideoToolbox to run a per-frame VTPixelTransfer matrix conversion.
            const BOOL is420_8bit = (capturePixelFormat == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange ||
                                     capturePixelFormat == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange);
            if (is420_8bit && captureSdrColorMatrix.length > 0) {
                config.colorMatrix = (__bridge CFStringRef) captureSdrColorMatrix;
                appliedColorMatrix = captureSdrColorMatrix.UTF8String ?: "<default>";
            }
            if (captureSdrColorSpaceName.length > 0) {
                config.colorSpaceName = (__bridge CFStringRef) captureSdrColorSpaceName;
                appliedColorSpace = captureSdrColorSpaceName.UTF8String ?: "<display>";
            }
        }
        const char *pacingLabel = (pacingPlan.mode == MACOS_SCK_PACING_NATIVE_ZERO) ? "zero" : "fractional";
        const char fourcc[5] = {
            (char) ((capturePixelFormat >> 24) & 0xFF),
            (char) ((capturePixelFormat >> 16) & 0xFF),
            (char) ((capturePixelFormat >> 8) & 0xFF),
            (char) (capturePixelFormat & 0xFF),
            '\0',
        };
        NSString *summary = [NSString stringWithFormat:
            @"source=%dx%d -> sck=%lux%lu -> target=%dx%d at %dHz (display=%.2fHz, pacing=%s, pipeline=%s, downscale=%s, qdepth=%ld, pixfmt=%s, colorSpace=%s, colorMatrix=%s)",
            captureSourceWidth, captureSourceHeight,
            (unsigned long) config.width, (unsigned long) config.height,
            captureWidth, captureHeight, captureFrameRate,
            displayHz, pacingLabel, macos_sck_pipeline_mode_name(pipelinePlan.mode),
            macos_metal_downscale_mode_name(activeDownscaleMode),
            (long) config.queueDepth,
            fourcc, appliedColorSpace, appliedColorMatrix];
        NSString *summaryCopy = [summary copy];
        os_unfair_lock_lock(&_stateLock);
        _lastCaptureConfigSummary = summaryCopy;
        os_unfair_lock_unlock(&_stateLock);
        NSLog(@"[SCCapture] %@", summary);

        // Create and configure the stream
        NSError *error = nil;
        SCStream *newStream = [[SCStream alloc] initWithFilter:filter configuration:config delegate:self];
        _activeConfig = config;
        self.stream = newStream;

        if (!self.stream) {
            NSLog(@"[SCCapture] Failed to create SCStream");
            _activeConfig = nil;
            os_unfair_lock_lock(&_stateLock);
            macos_metal_downscaler_t *staleDownscaler = _downscaler;
            _downscaler = NULL;
            os_unfair_lock_unlock(&_stateLock);
            macos_metal_downscaler_release(staleDownscaler);
            self.captureSignal = nil;
            self.videoCallback = nil;
            return nil;
        }

        // Add video output
        if (![self.stream addStreamOutput:self type:SCStreamOutputTypeScreen sampleHandlerQueue:self.videoQueue error:&error]) {
            NSLog(@"[SCCapture] Failed to add video output: %@", error.localizedDescription);
            self.stream = nil;
            _activeConfig = nil;
            os_unfair_lock_lock(&_stateLock);
            macos_metal_downscaler_t *staleDownscaler = _downscaler;
            _downscaler = NULL;
            os_unfair_lock_unlock(&_stateLock);
            macos_metal_downscaler_release(staleDownscaler);
            self.captureSignal = nil;
            self.videoCallback = nil;
            return nil;
        }

        // Start capture
        dispatch_semaphore_t startSemaphore = dispatch_semaphore_create(0);
        __block BOOL startSuccess = NO;

        [self.stream startCaptureWithCompletionHandler:^(NSError *startError) {
            if (startError) {
                NSLog(@"[SCCapture] Failed to start capture: %@", startError.localizedDescription);
            } else {
                NSLog(@"[SCCapture] Video capture started successfully");
                startSuccess = YES;
            }
            dispatch_semaphore_signal(startSemaphore);
        }];

        dispatch_semaphore_wait(startSemaphore, dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC));

        if (!startSuccess) {
            self.stream = nil;
            _activeConfig = nil;
            os_unfair_lock_lock(&_stateLock);
            macos_metal_downscaler_t *staleDownscaler = _downscaler;
            _downscaler = NULL;
            os_unfair_lock_unlock(&_stateLock);
            macos_metal_downscaler_release(staleDownscaler);
            self.captureSignal = nil;
            self.videoCallback = nil;
            return nil;
        }

        if (pipelinePlan.exclude_privacy_indicator) {
            [self schedulePrivacyIndicatorRefreshForStream:self.stream
                                                 displayID:self.displayID
                                                   delayMs:500
                                                allowRetry:YES];
        }

        return self.captureSignal;
    }
}

- (void)schedulePrivacyIndicatorRefreshForStream:(SCStream *)startedStream
                                       displayID:(CGDirectDisplayID)targetDisplayID
                                         delayMs:(int64_t)delayMs
                                      allowRetry:(BOOL)allowRetry {
    __weak SCCapture *weakSelf = self;
    dispatch_after(
        dispatch_time(DISPATCH_TIME_NOW, delayMs * NSEC_PER_MSEC),
        dispatch_get_global_queue(QOS_CLASS_UTILITY, 0),
        ^{
            SCCapture *strongSelf = weakSelf;
            if (!strongSelf) {
                return;
            }
            @synchronized(strongSelf) {
                if (strongSelf.stopping || strongSelf.stream != startedStream) {
                    return;
                }
            }
            [SCShareableContent getShareableContentWithCompletionHandler:^(SCShareableContent *content, NSError *contentError) {
                if (contentError || !content) {
                    return;
                }
                NSArray<SCWindow *> *lateExcluded = privacyIndicatorWindows(content);
                if (lateExcluded.count == 0) {
                    if (allowRetry) {
                        [strongSelf schedulePrivacyIndicatorRefreshForStream:startedStream
                                                                   displayID:targetDisplayID
                                                                     delayMs:1000
                                                                  allowRetry:NO];
                    }
                    return;
                }
                SCDisplay *refreshedDisplay = nil;
                for (SCDisplay *candidate in content.displays) {
                    if (candidate.displayID == targetDisplayID) {
                        refreshedDisplay = candidate;
                        break;
                    }
                }
                if (!refreshedDisplay) {
                    return;
                }
                SCContentFilter *updatedFilter = [[SCContentFilter alloc] initWithDisplay:refreshedDisplay
                                                                         excludingWindows:lateExcluded];
                @synchronized(strongSelf) {
                    if (strongSelf.stopping || strongSelf.stream != startedStream) {
                        return;
                    }
                    [startedStream updateContentFilter:updatedFilter completionHandler:^(NSError *updateError) {
                        if (updateError) {
                            NSLog(@"[SCCapture] Failed to exclude privacy indicator window: %@",
                                  updateError.localizedDescription);
                        }
                    }];
                }
            }];
        }
    );
}

- (void)stopCapture {
    @synchronized(self) {
        // Reject queued frame deliveries before tearing anything down
        self.stopping = YES;

        if (self.stream) {
            dispatch_semaphore_t stopSemaphore = dispatch_semaphore_create(0);

            [self.stream stopCaptureWithCompletionHandler:^(NSError *error) {
                if (error) {
                    NSLog(@"[SCCapture] Error stopping capture: %@", error.localizedDescription);
                }
                dispatch_semaphore_signal(stopSemaphore);
            }];

            dispatch_semaphore_wait(stopSemaphore, dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC));
            self.stream = nil;
        }

        _activeConfig = nil;
        os_unfair_lock_lock(&_stateLock);
        macos_metal_downscaler_t *staleDownscaler = _downscaler;
        _downscaler = NULL;
        os_unfair_lock_unlock(&_stateLock);
        macos_metal_downscaler_release(staleDownscaler);

        if (self.captureSignal) {
            dispatch_semaphore_signal(self.captureSignal);
            self.captureSignal = nil;
        }

        self.videoCallback = nil;
    }
}

- (void)pauseCaptureCallbacks {
    @synchronized(self) {
        self.videoCallback = nil;
        if (self.captureSignal) {
            dispatch_semaphore_signal(self.captureSignal);
        }
    }
}

- (BOOL)isStreamActive {
    @synchronized(self) {
        return !self.stopping && self.stream != nil && _activeConfig != nil;
    }
}

- (BOOL)updateCaptureWidth:(int)frameWidth height:(int)frameHeight {
    if (frameWidth <= 0 || frameHeight <= 0) {
        return NO;
    }
    if (!isDisplayCaptureTargetValid(self.displayID, frameWidth, frameHeight)) {
        NSLog(@"[SCCapture] Refusing live updateConfiguration(%dx%d): display %u not ready/valid",
              frameWidth, frameHeight, self.displayID);
        return NO;
    }

    SCStream *activeStream = nil;
    SCStreamConfiguration *configToApply = nil;
    macos_metal_downscaler_t *oldDownscaler = NULL;
    macos_metal_downscaler_t *newDownscaler = NULL;
    int captureSourceWidth = frameWidth;
    int captureSourceHeight = frameHeight;
    int captureFrameRate = 60;
    OSType capturePixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarFullRange;
    macos_downscale_mode_e activeDownscaleMode = MACOS_DOWNSCALE_NONE;

    @synchronized(self) {
        if (self.stopping || !self.stream || !_activeConfig) {
            return NO;
        }

        os_unfair_lock_lock(&_stateLock);
        _frameWidth = frameWidth;
        _frameHeight = frameHeight;
        captureFrameRate = _frameRate;
        capturePixelFormat = _pixelFormat;
        os_unfair_lock_unlock(&_stateLock);

        int resolvedSourceW = 0;
        int resolvedSourceH = 0;
        double displayHz = 0.0;
        resolveDisplayBackingGeometry(self.displayID, nil, nil, &resolvedSourceW, &resolvedSourceH, &displayHz);
        if (resolvedSourceW > 0 && resolvedSourceH > 0) {
            captureSourceWidth = resolvedSourceW;
            captureSourceHeight = resolvedSourceH;
        }

        const macos_metal_downscale_plan_t downscalePlan = macos_metal_downscale_resolve(
            captureSourceWidth,
            captureSourceHeight,
            frameWidth,
            frameHeight,
            captureFrameRate,
            capturePixelFormat,
            macos_metal_downscale_env_override()
        );
        if (downscalePlan.mode != MACOS_DOWNSCALE_NONE) {
            newDownscaler = macos_metal_downscaler_create(
                downscalePlan.target_width,
                downscalePlan.target_height,
                capturePixelFormat,
                downscalePlan.mode
            );
            if (newDownscaler) {
                activeDownscaleMode = downscalePlan.mode;
            }
        }

        _activeConfig.width = newDownscaler ? downscalePlan.sck_width : frameWidth;
        _activeConfig.height = newDownscaler ? downscalePlan.sck_height : frameHeight;
#if defined(__MAC_14_0) && __MAC_OS_X_VERSION_MAX_ALLOWED >= __MAC_14_0
        _activeConfig.captureResolution = newDownscaler ? SCCaptureResolutionBest : SCCaptureResolutionAutomatic;
#endif

        NSString *summary = [NSString stringWithFormat:
            @"source=%dx%d -> sck=%lux%lu -> target=%dx%d at %dHz (live-update, downscale=%s, qdepth=%ld)",
            captureSourceWidth, captureSourceHeight,
            (unsigned long) _activeConfig.width, (unsigned long) _activeConfig.height,
            frameWidth, frameHeight, captureFrameRate,
            macos_metal_downscale_mode_name(activeDownscaleMode),
            (long) _activeConfig.queueDepth];
        NSString *summaryCopy = [summary copy];

        os_unfair_lock_lock(&_stateLock);
        _sourceWidth = captureSourceWidth;
        _sourceHeight = captureSourceHeight;
        oldDownscaler = _downscaler;
        _downscaler = newDownscaler;
        _expectedOutputWidth = frameWidth;
        _expectedOutputHeight = frameHeight;
        _lastCaptureConfigSummary = summaryCopy;
        os_unfair_lock_unlock(&_stateLock);

        activeStream = self.stream;
        configToApply = _activeConfig;
    }

    macos_metal_downscaler_release(oldDownscaler);

    dispatch_semaphore_t updateSem = dispatch_semaphore_create(0);
    __block BOOL updated = NO;

    [activeStream updateConfiguration:configToApply completionHandler:^(NSError *error) {
        if (error) {
            NSLog(@"[SCCapture] Live updateConfiguration(%dx%d) failed: %@",
                  frameWidth, frameHeight, error.localizedDescription);
        } else {
            updated = YES;
        }
        dispatch_semaphore_signal(updateSem);
    }];

    const long waitRes = dispatch_semaphore_wait(updateSem, dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC));
    if (waitRes != 0 || !updated) {
        return NO;
    }

    @synchronized(self) {
        return !self.stopping && self.stream == activeStream;
    }
}

- (BOOL)updateShowsCursor:(BOOL)showsCursor {
    SCStream *activeStream = nil;
    SCStreamConfiguration *configToApply = nil;
    @synchronized(self) {
        os_unfair_lock_lock(&_stateLock);
        _showsCursor = showsCursor;
        os_unfair_lock_unlock(&_stateLock);

        if (self.stopping || !self.stream) {
            return !self.stopping;
        }
        if (!_activeConfig) {
            return NO;
        }

        _activeConfig.showsCursor = showsCursor;
        activeStream = self.stream;
        configToApply = _activeConfig;
    }

    dispatch_semaphore_t updateSem = dispatch_semaphore_create(0);
    __block BOOL updated = NO;

    [activeStream updateConfiguration:configToApply completionHandler:^(NSError *error) {
        if (error) {
            NSLog(@"[SCCapture] Live updateConfiguration(showsCursor=%d) failed: %@",
                  showsCursor ? 1 : 0, error.localizedDescription);
        } else {
            updated = YES;
        }
        dispatch_semaphore_signal(updateSem);
    }];

    const long waitRes = dispatch_semaphore_wait(updateSem, dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC));
    return (waitRes == 0 && updated);
}

#pragma mark - SCStreamDelegate

- (void)stream:(SCStream *)stream didStopWithError:(NSError *)error {
    NSLog(@"[SCCapture] Stream stopped with error: %@", error.localizedDescription);
    @synchronized(self) {
        if (self.stream == stream) {
            self.stopping = YES;
        }
        if (self.captureSignal) {
            dispatch_semaphore_signal(self.captureSignal);
        }
    }
    const BOOL isPermissionError =
        (error != nil &&
         [error.domain isEqualToString:SCStreamErrorDomain] &&
         (error.code == SCStreamErrorUserDeclined || error.code == SCStreamErrorMissingEntitlements));
    if (isPermissionError || !CGPreflightScreenCaptureAccess()) {
        const char *reason = (error.localizedDescription.length > 0)
            ? error.localizedDescription.UTF8String
            : "Screen Recording permission revoked";
        macos_report_screen_capture_permission_revoked(reason);
    }
    macos_wake_display();
}

#pragma mark - SCStreamOutput

- (void)stream:(SCStream *)stream
    didOutputSampleBuffer:(CMSampleBufferRef)sampleBuffer
                   ofType:(SCStreamOutputType)type {

    if (type == SCStreamOutputTypeScreen) {
        NSInteger frameStatus = SCFrameStatusComplete;
        CFArrayRef attachmentsArray = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, false);
        if (attachmentsArray && CFArrayGetCount(attachmentsArray) > 0) {
            CFDictionaryRef attachments = (CFDictionaryRef) CFArrayGetValueAtIndex(attachmentsArray, 0);
            if (attachments && CFGetTypeID(attachments) == CFDictionaryGetTypeID()) {
                NSNumber *statusValue = (__bridge NSNumber *) CFDictionaryGetValue(attachments, (__bridge const void *) SCStreamFrameInfoStatus);
                if (statusValue && [statusValue isKindOfClass:[NSNumber class]]) {
                    frameStatus = statusValue.integerValue;
                }
            }
        }

        if (frameStatus != SCFrameStatusComplete) {
            os_unfair_lock_lock(&_stateLock);
            ++_idleSampleBuffersSkipped;
            if (frameStatus == SCFrameStatusIdle) {
                ++_statusIdleSkipped;
            } else {
                ++_statusOtherSkipped;
                _lastOtherStatus = frameStatus;
            }
            os_unfair_lock_unlock(&_stateLock);
            return;
        }

        CVPixelBufferRef pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer);
        if (!pixelBuffer) {
            os_unfair_lock_lock(&_stateLock);
            ++_idleSampleBuffersSkipped;
            ++_nullPixelBufferSkipped;
            os_unfair_lock_unlock(&_stateLock);
            return;
        }

        os_unfair_lock_lock(&_stateLock);
        if (_fractionalPacer.interval_ns > 0) {
            const int64_t uptimeNs = (int64_t) clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
            const CMTime hostNow = CMClockGetTime(CMClockGetHostTimeClock());
            const CMTime samplePts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer);
            const bool ptsValid = CMTIME_IS_NUMERIC(hostNow) && CMTIME_IS_NUMERIC(samplePts);
            const int64_t ptsAgeNs = macos_sck_pts_age_ns(
                ptsValid ? CMTimeGetSeconds(hostNow) : 0.0,
                ptsValid ? CMTimeGetSeconds(samplePts) : 0.0,
                ptsValid);
            const int64_t frameNs = uptimeNs - ptsAgeNs;
            const bool shouldForward = macos_sck_fractional_pacer_should_accept(
                &_fractionalPacer,
                frameNs);
            if (!shouldForward) {
                ++_pacedSkipped;
                os_unfair_lock_unlock(&_stateLock);
                return;
            }
        }
        os_unfair_lock_unlock(&_stateLock);

        // ScreenCaptureKit HLG quirk (macOS 26 Apple Silicon): SCK applies the HLG OETF accurately
        // but leaves ColorPrimaries and TransferFunction unset while tagging YCbCrMatrix as ITU_R_709_2
        // (matching the actual 709 YCbCr coefficients it wrote). Tag CP=ITU_R_2020 and TF=ITU_R_2100_HLG
        // while deliberately preserving YCbCrMatrix=ITU_R_709_2 so VideoToolbox's pixel transfer converts
        // 709->2020 cleanly and the Metal luminance analyzer reads the buffer's actual YCbCr matrix.
        if (self.hdrColorSpaceName.length > 0 &&
            [self.hdrColorSpaceName isEqualToString:(__bridge NSString *) kCGColorSpaceITUR_2100_HLG]) {
            macos_tag_hlg_pixel_buffer(pixelBuffer, false);
        }

        os_unfair_lock_lock(&_stateLock);
        macos_metal_downscaler_t *activeDownscaler = macos_metal_downscaler_retain(_downscaler);
        os_unfair_lock_unlock(&_stateLock);

        CMSampleBufferRef scaledSample = NULL;
        if (activeDownscaler) {
            scaledSample = macos_metal_downscaler_scale_sample_buffer(activeDownscaler, sampleBuffer);
            macos_metal_downscaler_release(activeDownscaler);
            if (!scaledSample) {
                os_unfair_lock_lock(&_stateLock);
                ++_idleSampleBuffersSkipped;
                ++_nullPixelBufferSkipped;
                os_unfair_lock_unlock(&_stateLock);
                return;
            }
        }

        os_unfair_lock_lock(&_stateLock);
        const int expectW = _expectedOutputWidth;
        const int expectH = _expectedOutputHeight;
        os_unfair_lock_unlock(&_stateLock);

        // Take our own reference to the callback under the lock, then deliver outside of it:
        // stopCapture/pauseCaptureCallbacks can be called from another thread at any point.
        VideoFrameCallbackBlock callback = nil;
        CMSampleBufferRef delivered = NULL;

        @synchronized(self) {
            if (!self.stopping && self.videoCallback) {
                callback = self.videoCallback;
                if (scaledSample) {
                    delivered = scaledSample;
                    scaledSample = NULL;
                } else {
                    delivered = (CMSampleBufferRef) CFRetain(sampleBuffer);
                }
            }
        }

        if (scaledSample) {
            CFRelease(scaledSample);
        }

        if (!callback || !delivered) {
            return;
        }

        if (expectW > 0 && expectH > 0) {
            CVPixelBufferRef deliveredPb = CMSampleBufferGetImageBuffer(delivered);
            if (deliveredPb &&
                ((int) CVPixelBufferGetWidth(deliveredPb) != expectW ||
                 (int) CVPixelBufferGetHeight(deliveredPb) != expectH)) {
                // Drop stale transition frames emitted while live updateConfiguration: is taking effect.
                CFRelease(delivered);
                return;
            }
        }

        bool continueCapture = callback(delivered) ? true : false;

        CFRelease(delivered);

        if (!continueCapture) {
            @synchronized(self) {
                self.videoCallback = nil;
                if (self.captureSignal) {
                    dispatch_semaphore_signal(self.captureSignal);
                }
            }
        }
    }
}

@end

bool macos_wait_for_display_in_sck_geometry(uint32_t display_id,
                                            int expected_logical_w,
                                            int expected_logical_h,
                                            int timeout_ms) {
    if (display_id == 0) {
        return false;
    }
    if (timeout_ms <= 0) {
        return isDisplayCaptureTargetValid((CGDirectDisplayID) display_id,
                                           expected_logical_w > 0 ? expected_logical_w : 1,
                                           expected_logical_h > 0 ? expected_logical_h : 1) ? true : false;
    }

    @autoreleasepool {
        const NSTimeInterval startTime = [[NSProcessInfo processInfo] systemUptime];
        const NSTimeInterval deadline = startTime + ((NSTimeInterval) timeout_ms / 1000.0);
        NSTimeInterval lastWakeTime = startTime;

        while (YES) {
            const NSTimeInterval now = [[NSProcessInfo processInfo] systemUptime];
            const NSTimeInterval remaining = deadline - now;
            if (remaining <= 0.0) {
                break;
            }

            if (!CGDisplayIsOnline((CGDirectDisplayID) display_id) ||
                CGRectIsEmpty(CGDisplayBounds((CGDirectDisplayID) display_id)) ||
                (display_id == virtual_display_get_id() && virtual_display_is_reconfiguring())) {
                const NSTimeInterval sleepSec = remaining < 0.03 ? remaining : 0.03;
                if (sleepSec > 0.0) {
                    [NSThread sleepForTimeInterval:sleepSec];
                }
                continue;
            }

            dispatch_semaphore_t sem = dispatch_semaphore_create(0);
            __block BOOL found = NO;
            [SCShareableContent getShareableContentWithCompletionHandler:^(SCShareableContent *content, NSError *error) {
                if (!error && content) {
                    for (SCDisplay *display in content.displays) {
                        if (display.displayID == (CGDirectDisplayID) display_id &&
                            display.width > 0 && display.height > 0) {
                            const BOOL geometryMatches =
                                (expected_logical_w <= 0 || expected_logical_h <= 0) ||
                                vd_dims_match_within_one((int) display.width, (int) display.height,
                                                         expected_logical_w, expected_logical_h);
                            if (geometryMatches) {
                                storeReadyContent(content, display.displayID);
                                found = YES;
                                break;
                            }
                        }
                    }
                }
                dispatch_semaphore_signal(sem);
            }];

            const NSTimeInterval waitSec = remaining < 2.0 ? remaining : 2.0;
            const long waitRes = dispatch_semaphore_wait(
                sem,
                dispatch_time(DISPATCH_TIME_NOW, (int64_t) (waitSec * (NSTimeInterval) NSEC_PER_SEC)));

            if (waitRes == 0 && found) {
                const long long elapsedMs = (long long) ((([[NSProcessInfo processInfo] systemUptime] - startTime) * 1000.0) + 0.5);
                NSLog(@"[SCCapture] Virtual display %u ready in SCShareableContent after %lldms (expected=%dx%d)",
                      display_id, elapsedMs, expected_logical_w, expected_logical_h);
                return true;
            }

            const NSTimeInterval after = [[NSProcessInfo processInfo] systemUptime];
            if (after >= deadline) {
                break;
            }
            if (after - lastWakeTime >= 0.5) {
                macos_wake_display();
                lastWakeTime = after;
            }
            const NSTimeInterval sleepSec = (deadline - after) < 0.08 ? (deadline - after) : 0.08;
            if (sleepSec > 0.0) {
                [NSThread sleepForTimeInterval:sleepSec];
            }
        }
        return false;
    }
}

bool macos_wait_for_display_in_sck(uint32_t display_id, int timeout_ms) {
    return macos_wait_for_display_in_sck_geometry(display_id, 0, 0, timeout_ms);
}
