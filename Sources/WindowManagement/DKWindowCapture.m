#import "DKWindowCapture.h"
#import <ScreenCaptureKit/ScreenCaptureKit.h>
#import <dlfcn.h>
#import <math.h>
#import <os/lock.h>

typedef uint32_t DKCaptureSLSConnID;
typedef DKCaptureSLSConnID (*DKCaptureSLSMainConnFn)(void);
typedef CFArrayRef _Nullable (*DKCaptureSLSHWCaptureFn)(DKCaptureSLSConnID cid,
                                                        const uint32_t *wids,
                                                        int count,
                                                        uint32_t options);
typedef CGImageRef _Nullable (*DKCaptureCGWindowListCreateImageFn)(CGRect screenBounds,
                                                                   CGWindowListOption listOption,
                                                                   CGWindowID relativeToWindow,
                                                                   CGWindowImageOption imageOption);

static const double kDKShareableContentTTLSec = 1.5;
static const int64_t kDKSCKCaptureTimeoutNs = 90 * NSEC_PER_MSEC;

static os_unfair_lock gDKSCKCacheLock = OS_UNFAIR_LOCK_INIT;
static SCShareableContent * _Nullable gDKSCKContent = nil;
static CFAbsoluteTime gDKSCKContentTimeSec = 0.0;
static BOOL gDKSCKRefreshInFlight = NO;

static dispatch_queue_t DKCaptureSCKQueue(void) {
    static dispatch_queue_t q = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        q = dispatch_queue_create("com.william.cove.capture.sck", DISPATCH_QUEUE_SERIAL);
    });
    return q;
}

static DKCaptureCGWindowListCreateImageFn DKCaptureResolveCGCreateImage(void) {
    static DKCaptureCGWindowListCreateImageFn sFn = NULL;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        sFn = (DKCaptureCGWindowListCreateImageFn)dlsym(RTLD_DEFAULT, "CGWindowListCreateImage");
    });
    return sFn;
}

static CGFloat DKCaptureBackingScaleForPoint(CGPoint quartzPt) {
    CGDirectDisplayID display = CGMainDisplayID();
    uint32_t count = 0;
    if (CGGetDisplaysWithPoint(quartzPt, 1, &display, &count) != kCGErrorSuccess || count == 0) {
        display = CGMainDisplayID();
    }
    CGDisplayModeRef mode = CGDisplayCopyDisplayMode(display);
    if (!mode) return 2.0;
    size_t pw = CGDisplayModeGetPixelWidth(mode);
    size_t w = CGDisplayModeGetWidth(mode);
    CGDisplayModeRelease(mode);
    if (w == 0) return 2.0;
    CGFloat sc = (CGFloat)pw / (CGFloat)w;
    return (sc >= 1.0 && sc <= 4.0) ? sc : 2.0;
}

static void DKCaptureRefreshShareableContentAsync(void) {
    if (![DKWindowCapture isScreenCaptureKitAvailable]) return;
    os_unfair_lock_lock(&gDKSCKCacheLock);
    if (gDKSCKRefreshInFlight) {
        os_unfair_lock_unlock(&gDKSCKCacheLock);
        return;
    }
    gDKSCKRefreshInFlight = YES;
    os_unfair_lock_unlock(&gDKSCKCacheLock);

    dispatch_async(DKCaptureSCKQueue(), ^{
        if (@available(macOS 14.0, *)) {
            [SCShareableContent getShareableContentExcludingDesktopWindows:NO
                                                       onScreenWindowsOnly:NO
                                                         completionHandler:^(SCShareableContent * _Nullable content,
                                                                             NSError * _Nullable error) {
                (void)error;
                os_unfair_lock_lock(&gDKSCKCacheLock);
                if (content) {
                    gDKSCKContent = content;
                    gDKSCKContentTimeSec = CFAbsoluteTimeGetCurrent();
                }
                gDKSCKRefreshInFlight = NO;
                os_unfair_lock_unlock(&gDKSCKCacheLock);
            }];
        } else {
            os_unfair_lock_lock(&gDKSCKCacheLock);
            gDKSCKRefreshInFlight = NO;
            os_unfair_lock_unlock(&gDKSCKCacheLock);
        }
    });
}

static SCShareableContent * _Nullable DKCaptureCachedOrFetchShareableContent(BOOL forceRefreshOnMiss) {
    if (![DKWindowCapture isScreenCaptureKitAvailable]) return nil;
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    os_unfair_lock_lock(&gDKSCKCacheLock);
    SCShareableContent *cached = gDKSCKContent;
    double age = (cached != nil) ? (now - gDKSCKContentTimeSec) : 1e9;
    os_unfair_lock_unlock(&gDKSCKCacheLock);

    if (cached && age <= kDKShareableContentTTLSec) {
        return cached;
    }
    if (cached && !forceRefreshOnMiss) {
        DKCaptureRefreshShareableContentAsync();
        return cached;
    }

    __block SCShareableContent *fetched = nil;
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    if (@available(macOS 14.0, *)) {
        [SCShareableContent getShareableContentExcludingDesktopWindows:NO
                                                   onScreenWindowsOnly:NO
                                                     completionHandler:^(SCShareableContent * _Nullable content,
                                                                         NSError * _Nullable error) {
            (void)error;
            fetched = content;
            if (content) {
                os_unfair_lock_lock(&gDKSCKCacheLock);
                gDKSCKContent = content;
                gDKSCKContentTimeSec = CFAbsoluteTimeGetCurrent();
                os_unfair_lock_unlock(&gDKSCKCacheLock);
            }
            dispatch_semaphore_signal(sem);
        }];
    } else {
        return nil;
    }
    long waited = dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, kDKSCKCaptureTimeoutNs));
    if (waited == 0 && fetched) {
        return fetched;
    }
    return cached;
}

static CGImageRef _Nullable DKCaptureFallbackWindowSnapshot(CGWindowID windowID) CF_RETURNS_RETAINED {
    static DKCaptureSLSMainConnFn sMainConn = NULL;
    static DKCaptureSLSHWCaptureFn sHWCapture = NULL;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        void *sl = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY);
        if (sl) {
            sMainConn = (DKCaptureSLSMainConnFn)dlsym(sl, "SLSMainConnectionID");
            sHWCapture = (DKCaptureSLSHWCaptureFn)dlsym(sl, "SLSHWCaptureWindowList");
        }
    });

    if (sMainConn && sHWCapture) {
        uint32_t wids[1] = { (uint32_t)windowID };
        CFArrayRef imgs = sHWCapture(sMainConn(), wids, 1, 0x008);
        if (imgs) {
            CGImageRef out = NULL;
            if (CFArrayGetCount(imgs) > 0) {
                CGImageRef first = (CGImageRef)CFArrayGetValueAtIndex(imgs, 0);
                if (first && CGImageGetWidth(first) > 0 && CGImageGetHeight(first) > 0) {
                    out = CGImageRetain(first);
                }
            }
            CFRelease(imgs);
            if (out) return out;
        }
    }

    DKCaptureCGWindowListCreateImageFn cgCreate = DKCaptureResolveCGCreateImage();
    if (cgCreate) {
        CGImageRef img = cgCreate(CGRectNull,
                                  kCGWindowListOptionIncludingWindow,
                                  windowID,
                                  kCGWindowImageBoundsIgnoreFraming | kCGWindowImageBestResolution);
        if (img && CGImageGetWidth(img) > 0 && CGImageGetHeight(img) > 0) {
            return img;
        }
        if (img) CGImageRelease(img);
    }
    return NULL;
}

@implementation DKWindowCapture

+ (BOOL)isScreenCaptureKitAvailable {
    if (!CGPreflightScreenCaptureAccess()) return NO;
    if (@available(macOS 14.0, *)) {
        Class mgr = NSClassFromString(@"SCScreenshotManager");
        Class contentCls = NSClassFromString(@"SCShareableContent");
        if (mgr && contentCls &&
            [mgr respondsToSelector:@selector(captureImageWithFilter:configuration:completionHandler:)]) {
            return YES;
        }
    }
    return NO;
}

+ (BOOL)isAnyCaptureAvailable {
    if ([self isScreenCaptureKitAvailable]) return YES;
    return (DKCaptureResolveCGCreateImage() != NULL && CGPreflightScreenCaptureAccess());
}

+ (void)prewarm {
    if ([self isScreenCaptureKitAvailable]) {
        DKCaptureRefreshShareableContentAsync();
    }
    DKCaptureCGWindowListCreateImageFn ci = DKCaptureResolveCGCreateImage();
    if (ci && CGPreflightScreenCaptureAccess()) {
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            CGImageRef img = ci(CGRectMake(0.0, 0.0, 16.0, 16.0),
                                kCGWindowListOptionOnScreenOnly,
                                kCGNullWindowID,
                                kCGWindowImageDefault);
            if (img) CGImageRelease(img);
        });
    }
}

+ (nullable CGImageRef)copyWindowImageForWindowID:(CGWindowID)windowID {
    if (windowID == kCGNullWindowID) return NULL;

    if ([self isScreenCaptureKitAvailable]) {
        if (@available(macOS 14.0, *)) {
            SCShareableContent *content = DKCaptureCachedOrFetchShareableContent(NO);
            SCWindow *targetWin = nil;
            for (SCWindow *w in content.windows) {
                if (w.windowID == windowID) {
                    targetWin = w;
                    break;
                }
            }
            if (!targetWin) {
                // One bounded on-demand refresh in case a brand-new window appeared within the 1.5s TTL
                content = DKCaptureCachedOrFetchShareableContent(YES);
                for (SCWindow *w in content.windows) {
                    if (w.windowID == windowID) {
                        targetWin = w;
                        break;
                    }
                }
            }
            if (targetWin && targetWin.frame.size.width >= 2.0 && targetWin.frame.size.height >= 2.0) {
                SCContentFilter *filter = [[SCContentFilter alloc] initWithDesktopIndependentWindow:targetWin];
                SCStreamConfiguration *cfg = [[SCStreamConfiguration alloc] init];
                cfg.capturesAudio = NO;
                cfg.showsCursor = NO;
                CGPoint mid = CGPointMake(CGRectGetMidX(targetWin.frame), CGRectGetMidY(targetWin.frame));
                CGFloat scale = DKCaptureBackingScaleForPoint(mid);
                cfg.width = (size_t)MAX(2L, llround(targetWin.frame.size.width * scale));
                cfg.height = (size_t)MAX(2L, llround(targetWin.frame.size.height * scale));
                cfg.scalesToFit = YES;

                __block CGImageRef captured = NULL;
                dispatch_semaphore_t sem = dispatch_semaphore_create(0);
                [SCScreenshotManager captureImageWithFilter:filter
                                              configuration:cfg
                                          completionHandler:^(CGImageRef _Nullable sampleImage,
                                                              NSError * _Nullable error) {
                    (void)error;
                    if (sampleImage && CGImageGetWidth(sampleImage) > 0 && CGImageGetHeight(sampleImage) > 0) {
                        captured = CGImageRetain(sampleImage);
                    }
                    dispatch_semaphore_signal(sem);
                }];
                if (dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, kDKSCKCaptureTimeoutNs)) == 0 &&
                    captured != NULL) {
                    return captured;
                }
                if (captured) CGImageRelease(captured);
            }
        }
    }

    return DKCaptureFallbackWindowSnapshot(windowID);
}

+ (nullable CGImageRef)copyDisplayImageForDisplayID:(CGDirectDisplayID)displayID
                                     cropRectQuartz:(CGRect)cropRectQuartz
                                displayQuartzBounds:(CGRect)displayQuartzBounds
                                              scale:(CGFloat)scale
                                 excludingWindowIDs:(nullable NSArray<NSNumber *> *)excludedWindowIDs {
    if (displayID == kCGNullDirectDisplay || CGRectIsEmpty(cropRectQuartz) || ![self isScreenCaptureKitAvailable]) {
        return NULL;
    }
    if (@available(macOS 14.0, *)) {
        SCShareableContent *content = DKCaptureCachedOrFetchShareableContent(NO);
        SCDisplay *targetDisplay = nil;
        for (SCDisplay *d in content.displays) {
            if (d.displayID == displayID) {
                targetDisplay = d;
                break;
            }
        }
        if (!targetDisplay) {
            content = DKCaptureCachedOrFetchShareableContent(YES);
            for (SCDisplay *d in content.displays) {
                if (d.displayID == displayID) {
                    targetDisplay = d;
                    break;
                }
            }
        }
        if (!targetDisplay) return NULL;

        NSMutableSet<NSNumber *> *wantedExcludes = [NSMutableSet set];
        for (NSNumber *num in excludedWindowIDs) {
            CGWindowID wid = (CGWindowID)num.unsignedIntValue;
            if (wid != kCGNullWindowID) [wantedExcludes addObject:@(wid)];
        }
        NSMutableArray<SCWindow *> *excludedSCWindows = [NSMutableArray array];
        if (wantedExcludes.count > 0) {
            for (SCWindow *w in content.windows) {
                if ([wantedExcludes containsObject:@(w.windowID)]) {
                    [excludedSCWindows addObject:w];
                }
            }
            if (excludedSCWindows.count < wantedExcludes.count) {
                // One bounded refresh so newly created/active windows are definitely excluded!
                SCShareableContent *fresh = DKCaptureCachedOrFetchShareableContent(YES);
                if (fresh) {
                    [excludedSCWindows removeAllObjects];
                    for (SCDisplay *d in fresh.displays) {
                        if (d.displayID == displayID) { targetDisplay = d; break; }
                    }
                    for (SCWindow *w in fresh.windows) {
                        if ([wantedExcludes containsObject:@(w.windowID)]) {
                            [excludedSCWindows addObject:w];
                        }
                    }
                }
            }
        }

        SCContentFilter *filter = [[SCContentFilter alloc] initWithDisplay:targetDisplay
                                                          excludingWindows:excludedSCWindows];
        SCStreamConfiguration *cfg = [[SCStreamConfiguration alloc] init];
        cfg.capturesAudio = NO;
        cfg.showsCursor = NO;
        CGFloat effScale = (scale >= 1.0 && scale <= 4.0) ? scale : 2.0;
        CGRect localCrop = CGRectMake(cropRectQuartz.origin.x - displayQuartzBounds.origin.x,
                                      cropRectQuartz.origin.y - displayQuartzBounds.origin.y,
                                      cropRectQuartz.size.width,
                                      cropRectQuartz.size.height);
        CGRect displayLocalBounds = CGRectMake(0.0, 0.0, displayQuartzBounds.size.width, displayQuartzBounds.size.height);
        localCrop = CGRectIntersection(localCrop, displayLocalBounds);
        if (CGRectIsNull(localCrop) || CGRectIsEmpty(localCrop)) return NULL;

        cfg.sourceRect = localCrop;
        cfg.width = (size_t)MAX(2L, llround(localCrop.size.width * effScale));
        cfg.height = (size_t)MAX(2L, llround(localCrop.size.height * effScale));
        cfg.scalesToFit = YES;

        __block CGImageRef captured = NULL;
        dispatch_semaphore_t sem = dispatch_semaphore_create(0);
        [SCScreenshotManager captureImageWithFilter:filter
                                      configuration:cfg
                                  completionHandler:^(CGImageRef _Nullable sampleImage,
                                                      NSError * _Nullable error) {
            (void)error;
            if (sampleImage && CGImageGetWidth(sampleImage) > 0 && CGImageGetHeight(sampleImage) > 0) {
                captured = CGImageRetain(sampleImage);
            }
            dispatch_semaphore_signal(sem);
        }];
        if (dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, kDKSCKCaptureTimeoutNs)) == 0 &&
            captured != NULL) {
            return captured;
        }
        if (captured) CGImageRelease(captured);
    }
    return NULL;
}

@end
