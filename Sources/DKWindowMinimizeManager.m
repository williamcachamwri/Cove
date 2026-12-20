#import "DKWindowMinimizeManager.h"
#import "DKGenieOverlayController.h"
#import <ApplicationServices/ApplicationServices.h>
#import <Carbon/Carbon.h>
#import <dlfcn.h>
#import <math.h>
#import <os/lock.h>
#import <stdatomic.h>

typedef AXError (*DKAXUIElementGetWindowFn)(AXUIElementRef element, CGWindowID *outWindowID);

static DKAXUIElementGetWindowFn DKResolveAXGetWindowFn(void) {
    static DKAXUIElementGetWindowFn sFn = NULL;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        sFn = (DKAXUIElementGetWindowFn)dlsym(RTLD_DEFAULT, "_AXUIElementGetWindow");
    });
    return sFn;
}

static CGWindowID DKWindowIDFromAXWindow(AXUIElementRef axWin) {
    if (!axWin) return kCGNullWindowID;
    DKAXUIElementGetWindowFn fn = DKResolveAXGetWindowFn();
    if (!fn) return kCGNullWindowID;
    CGWindowID wid = kCGNullWindowID;
    if (fn(axWin, &wid) == kAXErrorSuccess) {
        return wid;
    }
    return kCGNullWindowID;
}

static NSString * _Nullable DKAXCopyString(AXUIElementRef el, CFStringRef attr) {
    if (!el) return nil;
    CFTypeRef val = NULL;
    if (AXUIElementCopyAttributeValue(el, attr, &val) != kAXErrorSuccess || !val) return nil;
    NSString *s = (CFGetTypeID(val) == CFStringGetTypeID()) ? [(__bridge NSString *)val copy] : nil;
    CFRelease(val);
    return s;
}

static BOOL DKAXCopyBoolDefault(AXUIElementRef el, CFStringRef attr, BOOL defaultVal) {
    if (!el) return defaultVal;
    CFTypeRef val = NULL;
    if (AXUIElementCopyAttributeValue(el, attr, &val) != kAXErrorSuccess || !val) return defaultVal;
    BOOL b = (CFGetTypeID(val) == CFBooleanGetTypeID()) ? CFBooleanGetValue((CFBooleanRef)val) : defaultVal;
    CFRelease(val);
    return b;
}

static BOOL DKAXCopyBool(AXUIElementRef el, CFStringRef attr) {
    return DKAXCopyBoolDefault(el, attr, NO);
}

static BOOL DKAXCopyRectMinSize(AXUIElementRef el, CGRect *outRect, CGFloat minDim) {
    if (!el || !outRect) return NO;
    CFTypeRef posVal = NULL, szVal = NULL;
    CGPoint pt = CGPointZero;
    CGSize sz = CGSizeZero;
    BOOL ok = NO;
    if (AXUIElementCopyAttributeValue(el, kAXPositionAttribute, &posVal) == kAXErrorSuccess && posVal) {
        if (CFGetTypeID(posVal) == AXValueGetTypeID() && AXValueGetType((AXValueRef)posVal) == kAXValueTypeCGPoint) {
            ok = AXValueGetValue((AXValueRef)posVal, kAXValueTypeCGPoint, &pt);
        }
        CFRelease(posVal);
    }
    if (!ok) return NO;
    ok = NO;
    if (AXUIElementCopyAttributeValue(el, kAXSizeAttribute, &szVal) == kAXErrorSuccess && szVal) {
        if (CFGetTypeID(szVal) == AXValueGetTypeID() && AXValueGetType((AXValueRef)szVal) == kAXValueTypeCGSize) {
            ok = AXValueGetValue((AXValueRef)szVal, kAXValueTypeCGSize, &sz);
        }
        CFRelease(szVal);
    }
    if (!ok || sz.width < minDim || sz.height < minDim) return NO;
    *outRect = CGRectMake(pt.x, pt.y, sz.width, sz.height);
    return YES;
}

static BOOL DKAXCopyRect(AXUIElementRef el, CGRect *outRect) {
    return DKAXCopyRectMinSize(el, outRect, 10.0);
}

static BOOL DKAXSetPosition(AXUIElementRef el, CGPoint pt) {
    if (!el) return NO;
    AXValueRef val = AXValueCreate(kAXValueTypeCGPoint, &pt);
    if (!val) return NO;
    AXError err = AXUIElementSetAttributeValue(el, kAXPositionAttribute, val);
    CFRelease(val);
    return (err == kAXErrorSuccess);
}

static NSArray<NSValue *> *DKCurrentQuartzScreens(void) {
    NSArray<NSScreen *> *screens = NSScreen.screens;
    if (screens.count == 0) {
        return @[[NSValue valueWithRect:NSMakeRect(0.0, 0.0, 1440.0, 900.0)]];
    }
    CGFloat primaryH = screens.firstObject.frame.size.height;
    NSMutableArray<NSValue *> *out = [NSMutableArray arrayWithCapacity:screens.count];
    for (NSScreen *s in screens) {
        NSRect f = s.frame;
        CGRect q = CGRectMake(f.origin.x, primaryH - (f.origin.y + f.size.height), f.size.width, f.size.height);
        [out addObject:[NSValue valueWithRect:NSRectFromCGRect(q)]];
    }
    return out;
}

// Returns YES when the window's horizontal overlap with EVERY active display is <= 8pt
// (on macOS 27, parking at (maxX - 1, maxY - 1) leaves a 1px sliver tucked behind the rounded corner).
static BOOL DKIsRectOffscreenParked(CGRect winRect, NSArray<NSValue *> *screensQuartz) {
    if (winRect.size.width < 10.0 || winRect.size.height < 10.0 || screensQuartz.count == 0) {
        return NO;
    }
    CGFloat maxVisibleAreaW = 0.0;
    for (NSValue *v in screensQuartz) {
        CGRect sr = NSRectToCGRect(v.rectValue);
        CGRect inter = CGRectIntersection(winRect, sr);
        if (!CGRectIsNull(inter) && !CGRectIsEmpty(inter)) {
            CGFloat minDim = MIN(inter.size.width, inter.size.height);
            if (minDim > maxVisibleAreaW) {
                maxVisibleAreaW = minDim;
            }
        }
    }
    return (maxVisibleAreaW <= 8.0);
}

static NSString * const kDKParkedWindowsRecoveryKey = @"dk.parked-windows-recovery";
static NSString * const kDKHiddenAppsRecoveryKey = @"dk.hidden-apps-recovery";
static const NSInteger kDKMaxRestoreRetries = 5;
static const NSInteger kDKMaxWindowCountScan = 32;

static BOOL DKVerifyOriginNearTarget(CGPoint actual, CGPoint target, CGFloat tol) {
    return (fabs(actual.x - target.x) <= tol && fabs(actual.y - target.y) <= tol);
}

static CGPoint DKClampOriginToVisibleScreens(CGRect origRect, NSArray<NSValue *> *screensQuartz) {
    if (screensQuartz.count == 0) return origRect.origin;
    CGFloat minVisible = 40.0;
    for (NSValue *v in screensQuartz) {
        CGRect sr = NSRectToCGRect(v.rectValue);
        CGRect inter = CGRectIntersection(origRect, sr);
        if (!CGRectIsNull(inter) && inter.size.width >= minVisible && inter.size.height >= minVisible) {
            return origRect.origin;
        }
    }
    CGRect primary = NSRectToCGRect(screensQuartz.firstObject.rectValue);
    CGFloat maxX = MAX(primary.origin.x, CGRectGetMaxX(primary) - MIN(origRect.size.width, primary.size.width));
    CGFloat maxY = MAX(primary.origin.y, CGRectGetMaxY(primary) - MIN(origRect.size.height, primary.size.height));
    CGFloat x = MIN(MAX(origRect.origin.x, primary.origin.x), maxX);
    CGFloat y = MIN(MAX(origRect.origin.y, primary.origin.y), maxY);
    return CGPointMake(x, y);
}

static BOOL DKAXIsMinimizeButtonElement(AXUIElementRef el) {
    if (!el) return NO;
    NSString *subrole = DKAXCopyString(el, kAXSubroleAttribute);
    return [subrole isEqualToString:(__bridge NSString *)kAXMinimizeButtonSubrole];
}

static AXUIElementRef _Nullable DKAXCopyMinimizeButtonForWindow(AXUIElementRef winEl) CF_RETURNS_RETAINED {
    if (!winEl) return NULL;
    CFTypeRef btnVal = NULL;
    if (AXUIElementCopyAttributeValue(winEl, kAXMinimizeButtonAttribute, &btnVal) == kAXErrorSuccess && btnVal) {
        return (AXUIElementRef)btnVal;
    }
    // Fallback for Catalyst / SwiftUI / CoreServices windows exposing AXMinimizeButton inside children/toolbar
    CFTypeRef childrenVal = NULL;
    AXUIElementRef found = NULL;
    if (AXUIElementCopyAttributeValue(winEl, kAXChildrenAttribute, &childrenVal) == kAXErrorSuccess && childrenVal) {
        if (CFGetTypeID(childrenVal) == CFArrayGetTypeID()) {
            CFArrayRef arr = (CFArrayRef)childrenVal;
            CFIndex n = MIN(CFArrayGetCount(arr), (CFIndex)16);
            for (CFIndex i = 0; i < n && !found; ++i) {
                AXUIElementRef child = (AXUIElementRef)CFArrayGetValueAtIndex(arr, i);
                if (DKAXIsMinimizeButtonElement(child)) {
                    found = (AXUIElementRef)CFRetain(child);
                    break;
                }
                NSString *role = DKAXCopyString(child, kAXRoleAttribute);
                if ([role isEqualToString:@"AXToolbar"] || [role isEqualToString:@"AXGroup"]) {
                    CFTypeRef subVal = NULL;
                    if (AXUIElementCopyAttributeValue(child, kAXChildrenAttribute, &subVal) == kAXErrorSuccess && subVal) {
                        if (CFGetTypeID(subVal) == CFArrayGetTypeID()) {
                            CFArrayRef sarr = (CFArrayRef)subVal;
                            CFIndex sn = MIN(CFArrayGetCount(sarr), (CFIndex)12);
                            for (CFIndex j = 0; j < sn; ++j) {
                                AXUIElementRef sc = (AXUIElementRef)CFArrayGetValueAtIndex(sarr, j);
                                if (DKAXIsMinimizeButtonElement(sc)) {
                                    found = (AXUIElementRef)CFRetain(sc);
                                    break;
                                }
                            }
                        }
                        CFRelease(subVal);
                    }
                }
            }
        }
        CFRelease(childrenVal);
    }
    return found;
}

static AXUIElementRef _Nullable DKAXCopyWindowFromElement(AXUIElementRef el) CF_RETURNS_RETAINED {
    if (!el) return NULL;
    CFTypeRef winVal = NULL;
    if (AXUIElementCopyAttributeValue(el, kAXWindowAttribute, &winVal) == kAXErrorSuccess && winVal) {
        return (AXUIElementRef)winVal;
    }
    AXUIElementRef cur = (AXUIElementRef)CFRetain(el);
    for (int depth = 0; depth < 6 && cur; ++depth) {
        NSString *role = DKAXCopyString(cur, kAXRoleAttribute);
        if ([role isEqualToString:(__bridge NSString *)kAXWindowRole]) {
            return cur;
        }
        CFTypeRef parentVal = NULL;
        if (AXUIElementCopyAttributeValue(cur, kAXParentAttribute, &parentVal) != kAXErrorSuccess || !parentVal) {
            CFRelease(cur);
            return NULL;
        }
        CFRelease(cur);
        cur = (AXUIElementRef)parentVal;
    }
    if (cur) CFRelease(cur);
    return NULL;
}

static BOOL DKShouldDoubleClickTitlebarMinimize(void) {
    CFPropertyListRef val = CFPreferencesCopyAppValue(CFSTR("AppleActionOnDoubleClick"), kCFPreferencesAnyApplication);
    if (!val) return NO;
    BOOL isMin = NO;
    if (CFGetTypeID(val) == CFStringGetTypeID()) {
        isMin = [(__bridge NSString *)val isEqualToString:@"Minimize"];
    }
    CFRelease(val);
    return isMin;
}

static BOOL DKIsProtectedSystemProcess(NSRunningApplication * _Nullable app) {
    if (!app) return YES;
    NSString *bid = app.bundleIdentifier;
    if (bid.length == 0) return NO;
    return [bid isEqualToString:@"com.apple.dock"] ||
           [bid isEqualToString:@"com.apple.loginwindow"] ||
           [bid isEqualToString:@"com.apple.WindowManager"] ||
           [bid isEqualToString:@"com.apple.systemuiserver"] ||
           [bid isEqualToString:@"com.apple.controlcenter"] ||
           [bid isEqualToString:@"com.apple.notificationcenterui"];
}

static BOOL DKWindowBoundsFromCGList(CGWindowID wid, CGRect *outRect) {
    if (wid == kCGNullWindowID || !outRect) return NO;
    CFArrayRef arr = CGWindowListCopyWindowInfo(kCGWindowListOptionIncludingWindow, wid);
    if (!arr) return NO;
    BOOL found = NO;
    if (CFArrayGetCount(arr) > 0) {
        NSDictionary *d = (__bridge NSDictionary *)CFArrayGetValueAtIndex(arr, 0);
        NSDictionary *bd = d[(id)kCGWindowBounds];
        if (bd) {
            CGRect r = CGRectZero;
            if (CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)bd, &r) &&
                r.size.width > 10.0 && r.size.height > 10.0) {
                *outRect = r;
                found = YES;
            }
        }
    }
    CFRelease(arr);
    return found;
}

static NSInteger DKCountVisibleStandardWindowsForPIDLimit(pid_t pid,
                                                            NSSet<NSNumber *> * _Nullable excludedWIDs,
                                                            NSInteger limit) {
    if (pid <= 0 || limit <= 0) return 0;
    CFArrayRef list = CGWindowListCopyWindowInfo(
        kCGWindowListOptionOnScreenOnly | kCGWindowListExcludeDesktopElements,
        kCGNullWindowID
    );
    if (!list) return 0;

    NSMutableSet<NSNumber *> *onScreenWIDs = [NSMutableSet set];
    NSArray<NSDictionary *> *wins = (__bridge NSArray<NSDictionary *> *)list;
    for (NSDictionary *w in wins) {
        if ([w[(id)kCGWindowOwnerPID] intValue] != pid) continue;
        if ([w[(id)kCGWindowLayer] integerValue] != 0) continue;
        if ([w[(id)kCGWindowAlpha] doubleValue] < 0.05) continue;
        CGRect r = CGRectZero;
        if (w[(id)kCGWindowBounds]) {
            CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)w[(id)kCGWindowBounds], &r);
        }
        if (r.size.width >= 120.0 && r.size.height >= 80.0) {
            CGWindowID wid = [w[(id)kCGWindowNumber] unsignedIntValue];
            if (wid != kCGNullWindowID && ![excludedWIDs containsObject:@(wid)]) {
                [onScreenWIDs addObject:@(wid)];
            }
        }
    }
    CFRelease(list);

    if (onScreenWIDs.count <= 1) {
        return (NSInteger)onScreenWIDs.count;
    }

    // Intersect live on-screen CGWindowIDs with real non-minimized AXWindows so auxiliary
    // Apple helper/backdrop windows never inflate a single-window app into multi-window mode.
    // Cap scan count and early-exit once `limit` is reached to keep main-thread AX IPC bounded.
    AXUIElementRef appEl = AXUIElementCreateApplication(pid);
    AXUIElementSetMessagingTimeout(appEl, 0.12f);
    CFTypeRef winsVal = NULL;
    NSInteger axCount = -1;
    if (AXUIElementCopyAttributeValue(appEl, kAXWindowsAttribute, &winsVal) == kAXErrorSuccess && winsVal) {
        if (CFGetTypeID(winsVal) == CFArrayGetTypeID()) {
            axCount = 0;
            CFArrayRef arr = (CFArrayRef)winsVal;
            CFIndex n = MIN(CFArrayGetCount(arr), (CFIndex)kDKMaxWindowCountScan);
            for (CFIndex i = 0; i < n; ++i) {
                AXUIElementRef w = (AXUIElementRef)CFArrayGetValueAtIndex(arr, i);
                CGWindowID wid = DKWindowIDFromAXWindow(w);
                if (wid == kCGNullWindowID || ![onScreenWIDs containsObject:@(wid)]) continue;
                if (DKAXCopyBool(w, kAXMinimizedAttribute)) continue;
                NSString *subrole = DKAXCopyString(w, kAXSubroleAttribute);
                if (subrole.length > 0 &&
                    ![subrole isEqualToString:@"AXStandardWindow"] &&
                    ![subrole isEqualToString:@"AXDialog"]) {
                    continue;
                }
                axCount++;
                if (axCount >= limit) {
                    break;
                }
            }
        }
        CFRelease(winsVal);
    }
    CFRelease(appEl);

    if (axCount >= 0) {
        return axCount;
    }
    return MIN((NSInteger)onScreenWIDs.count, limit);
}

static NSInteger DKCountVisibleStandardWindowsForPID(pid_t pid, NSSet<NSNumber *> * _Nullable excludedWIDs) {
    return DKCountVisibleStandardWindowsForPIDLimit(pid, excludedWIDs, 2);
}

@implementation DKMinimizedWindowEntry
@end

@interface DKCachedMinButtonInfo : NSObject
@property (nonatomic, assign) CGWindowID windowID;
@property (nonatomic, assign) pid_t ownerPID;
@property (nonatomic, assign) CGRect windowBounds;
@property (nonatomic, assign) CGRect buttonRect;
@property (nonatomic, assign) BOOL enabled;
@property (nonatomic, assign) BOOL fullScreen;
@property (nonatomic, assign) BOOL minimized;
@property (nonatomic, copy, nullable) NSString *title;
@property (nonatomic, assign) CFTimeInterval cachedAt;
@end

@implementation DKCachedMinButtonInfo
@end

@interface DKWindowMinimizeManager () {
    _Atomic(BOOL) _tapActive;
    os_unfair_lock _tapLock;
    os_unfair_lock _cacheLock;
    os_unfair_lock _recoveryLock;
    CFMachPortRef _eventTap;
    CFRunLoopRef _tapRunLoop;
    CFTimeInterval _swallowMouseUpUntil;
    CFTimeInterval _lastHoverProbeTime;
}
@property (nonatomic, assign, readwrite, getter=isRunning) BOOL running;
@property (nonatomic, strong) DKGenieOverlayController *genieOverlay;
@property (nonatomic, strong) NSMutableArray<DKMinimizedWindowEntry *> *entries;
@property (nonatomic, strong) NSMutableSet<NSNumber *> *inFlightWindowIDs;
@property (nonatomic, strong) NSMutableSet<NSNumber *> *parkedWindowIDs;
@property (nonatomic, strong) NSMutableDictionary<NSNumber *, NSDictionary *> *pendingRecoveryByWID;
@property (nonatomic, strong) NSMutableDictionary<NSNumber *, NSDictionary *> *hiddenAppsRecoveryByPID;
@property (nonatomic, strong) NSMutableDictionary<NSNumber *, NSNumber *> *restoreRetryCountByWID;
@property (nonatomic, strong) NSMutableDictionary<NSNumber *, DKCachedMinButtonInfo *> *buttonCacheByWID;
@property (nonatomic, strong) NSMutableDictionary<NSNumber *, NSValue *> *recentBoundsByWID;
@property (nonatomic, strong) NSThread *tapThread;
@property (nonatomic, strong, nullable) id hoverPrefetchMonitor;
@property (nonatomic, strong) dispatch_queue_t syncQueue;
@property (nonatomic, strong, nullable) dispatch_source_t syncTimer;
@end

static CGEventRef _Nullable DKMinimizeEventTapCallback(CGEventTapProxy proxy,
                                                       CGEventType type,
                                                       CGEventRef event,
                                                       void *refcon);

@implementation DKWindowMinimizeManager

- (instancetype)init {
    self = [super init];
    if (self) {
        _genieOverlay = [[DKGenieOverlayController alloc] init];
        _entries = [NSMutableArray array];
        _inFlightWindowIDs = [NSMutableSet set];
        _parkedWindowIDs = [NSMutableSet set];
        _pendingRecoveryByWID = [NSMutableDictionary dictionary];
        _hiddenAppsRecoveryByPID = [NSMutableDictionary dictionary];
        _restoreRetryCountByWID = [NSMutableDictionary dictionary];
        _buttonCacheByWID = [NSMutableDictionary dictionary];
        _recentBoundsByWID = [NSMutableDictionary dictionary];
        _syncQueue = dispatch_queue_create("com.william.cove.minimize-sync", DISPATCH_QUEUE_SERIAL);
        _tapLock = OS_UNFAIR_LOCK_INIT;
        _cacheLock = OS_UNFAIR_LOCK_INIT;
        _recoveryLock = OS_UNFAIR_LOCK_INIT;
        atomic_init(&_tapActive, NO);
    }
    return self;
}

- (id)overlayController {
    return self.genieOverlay;
}

- (void)dealloc {
    [self stop];
}

- (void)start {
    if (self.running) return;
    self.running = YES;

    NSNotificationCenter *wc = NSWorkspace.sharedWorkspace.notificationCenter;
    [wc addObserver:self
           selector:@selector(workspaceDidUnhideApp:)
               name:NSWorkspaceDidUnhideApplicationNotification
             object:nil];
    [wc addObserver:self
           selector:@selector(workspaceDidTerminateApp:)
               name:NSWorkspaceDidTerminateApplicationNotification
             object:nil];
    [wc addObserver:self
           selector:@selector(workspaceDidActivateApp:)
               name:NSWorkspaceDidActivateApplicationNotification
             object:nil];

    if (AXIsProcessTrusted()) {
        [self startEventTapThread];
        if (!CGPreflightScreenCaptureAccess()) {
            CGRequestScreenCaptureAccess();
        }
        // Recover any off-screen parked windows stranded by a prior crashed Cove process
        __weak typeof(self) weakRec = self;
        dispatch_async(self.syncQueue, ^{
            [weakRec recoverOrphanedParkedWindowsOnQueue];
        });
    } else {
        // Prompt macOS to add DockClone to System Settings -> Privacy & Security -> Accessibility
        // so the user can toggle it ON once; our watcher auto-starts the tap without restart!
        [self promptForAccessibilityIfNeeded];
    }

    // Passive MouseMoved monitor for zero-HID-blocking traffic-light AX prefetch (never stalls OS mouse moves)
    if (!self.hoverPrefetchMonitor) {
        __weak typeof(self) weakPrefetch = self;
        self.hoverPrefetchMonitor = [NSEvent addGlobalMonitorForEventsMatchingMask:NSEventMaskMouseMoved
                                                                           handler:^(NSEvent *event) {
            (void)event;
            __strong typeof(weakPrefetch) s = weakPrefetch;
            if (!s || !s.running) return;
            NSPoint ap = NSEvent.mouseLocation;
            NSScreen *primary = NSScreen.screens.firstObject;
            CGFloat mainH = primary ? primary.frame.size.height : 1080.0;
            CGPoint qpt = CGPointMake(ap.x, mainH - ap.y);
            [s scheduleHoverButtonPrefetchAtPoint:qpt];
        }];
    }

    // Light background sync (900ms): also watches AXIsProcessTrusted() so EventTap starts
    // immediately the moment the user grants Accessibility in System Settings!
    dispatch_source_t timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, self.syncQueue);
    dispatch_source_set_timer(timer,
                              dispatch_time(DISPATCH_TIME_NOW, 350 * NSEC_PER_MSEC),
                              900 * NSEC_PER_MSEC,
                              150 * NSEC_PER_MSEC);
    __weak typeof(self) weakSelf = self;
    dispatch_source_set_event_handler(timer, ^{
        __strong typeof(weakSelf) s = weakSelf;
        if (!s || !s.running) return;
        if (AXIsProcessTrusted() && !atomic_load(&s->_tapActive)) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (s.running && !s.isEventTapActive) {
                    [s startEventTapThread];
                }
            });
            [s recoverOrphanedParkedWindowsOnQueue];
        }
        [s syncExternalMinimizedWindowsOnQueue];
    });
    self.syncTimer = timer;
    dispatch_resume(timer);
}

- (BOOL)isEventTapActive {
    return atomic_load(&_tapActive);
}

- (void)promptForAccessibilityIfNeeded {
    if (AXIsProcessTrusted()) return;
    NSDictionary *opts = @{ (__bridge id)kAXTrustedCheckOptionPrompt: @YES };
    AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef)opts);
}

- (void)stop {
    if (!self.running) return;
    self.running = NO;

    [NSWorkspace.sharedWorkspace.notificationCenter removeObserver:self];

    if (self.syncTimer) {
        dispatch_source_cancel(self.syncTimer);
        self.syncTimer = nil;
    }

    if (self.hoverPrefetchMonitor) {
        [NSEvent removeMonitor:self.hoverPrefetchMonitor];
        self.hoverPrefetchMonitor = nil;
    }

    [self stopEventTapThread];
    [self.genieOverlay cancelAll];

    // Safety guarantee: restore ALL apps hidden or windows parked by Cove.
    // Only discard recovery records after verified restoration (or when target is conclusively gone);
    // retain any failed records in NSUserDefaults so next launch / AX regain can retry!
    NSArray<NSValue *> *screens = DKCurrentQuartzScreens();
    for (DKMinimizedWindowEntry *entry in [self.entries copy]) {
        if (entry.hiddenByAppHide && entry.ownerPID > 0) {
            if ([self.delegate respondsToSelector:@selector(windowMinimizeManager:didChangeHiddenByMinimize:forPID:)]) {
                [self.delegate windowMinimizeManager:self didChangeHiddenByMinimize:NO forPID:entry.ownerPID];
            }
            NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:entry.ownerPID];
            BOOL bundleMatches = (entry.bundleIdentifier.length == 0 ||
                                  [app.bundleIdentifier ?: @"" isEqualToString:entry.bundleIdentifier]);
            BOOL cleared = NO;
            if (!app || app.isTerminated || !bundleMatches || !app.isHidden) {
                cleared = YES;
            } else if ([app unhide]) {
                cleared = YES;
            }
            if (cleared) {
                os_unfair_lock_lock(&_recoveryLock);
                [self.hiddenAppsRecoveryByPID removeObjectForKey:@(entry.ownerPID)];
                os_unfair_lock_unlock(&_recoveryLock);
            }
        } else if (entry.hiddenByOffscreenPark && entry.ownerPID > 0 && entry.windowID != kCGNullWindowID) {
            BOOL gone = NO;
            BOOL restored = [self restoreParkedWindowVerifiedWithPID:entry.ownerPID
                                                            windowID:entry.windowID
                                                    bundleIdentifier:entry.bundleIdentifier
                                                        originalRect:entry.originalQuartzRect
                                                          parkedPoint:entry.parkedQuartzPoint
                                                             screens:screens
                                                  outConclusiveGone:&gone];
            if (restored || gone) {
                [self markWindowID:entry.windowID parked:NO];
                os_unfair_lock_lock(&_recoveryLock);
                [self.pendingRecoveryByWID removeObjectForKey:@(entry.windowID)];
                [self.restoreRetryCountByWID removeObjectForKey:@(entry.windowID)];
                os_unfair_lock_unlock(&_recoveryLock);
            } else {
                // Keep recovery record persisted for next launch!
                [self recordPendingRecoveryForWindowID:entry.windowID
                                                   pid:entry.ownerPID
                                      bundleIdentifier:entry.bundleIdentifier
                                          originalRect:entry.originalQuartzRect
                                           parkedPoint:entry.parkedQuartzPoint
                                               retries:0];
            }
        }
    }
    [self.entries removeAllObjects];
    [self persistParkedWindowsRecovery];
}

#pragma mark - Lightweight Dedicated EventTap Thread

- (void)startEventTapThread {
    if (self.tapThread) return;
    atomic_store(&_tapActive, YES);
    self.tapThread = [[NSThread alloc] initWithTarget:self selector:@selector(eventTapThreadMain) object:nil];
    self.tapThread.name = @"com.william.cove.minimize-eventtap";
    self.tapThread.qualityOfService = NSQualityOfServiceUserInteractive;
    [self.tapThread start];
}

- (void)stopEventTapThread {
    atomic_store(&_tapActive, NO);
    os_unfair_lock_lock(&_tapLock);
    CFMachPortRef tap = _eventTap ? (CFMachPortRef)CFRetain(_eventTap) : NULL;
    CFRunLoopRef rl = _tapRunLoop ? (CFRunLoopRef)CFRetain(_tapRunLoop) : NULL;
    os_unfair_lock_unlock(&_tapLock);

    if (tap) {
        CGEventTapEnable(tap, false);
        CFRelease(tap);
    }
    if (rl) {
        CFRunLoopStop(rl);
        CFRelease(rl);
    }
    self.tapThread = nil;
}

- (void)eventTapThreadMain {
    @autoreleasepool {
        // Tap ONLY click & Cmd+M keys in active HID tap (MouseMoved prefetch runs passively via NSEvent monitor!)
        CGEventMask mask = CGEventMaskBit(kCGEventLeftMouseDown) |
                           CGEventMaskBit(kCGEventLeftMouseUp) |
                           CGEventMaskBit(kCGEventKeyDown);
        CFMachPortRef tap = CGEventTapCreate(kCGHIDEventTap,
                                             kCGHeadInsertEventTap,
                                             kCGEventTapOptionDefault,
                                             mask,
                                             DKMinimizeEventTapCallback,
                                             (__bridge void *)self);
        if (!tap) {
            tap = CGEventTapCreate(kCGSessionEventTap,
                                   kCGHeadInsertEventTap,
                                   kCGEventTapOptionDefault,
                                   mask,
                                   DKMinimizeEventTapCallback,
                                   (__bridge void *)self);
        }
        if (!tap) {
            atomic_store(&_tapActive, NO);
            dispatch_async(dispatch_get_main_queue(), ^{
                self.tapThread = nil;
            });
            return;
        }
        CFRunLoopSourceRef src = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0);
        CFRunLoopRef rl = CFRunLoopGetCurrent();

        os_unfair_lock_lock(&_tapLock);
        _eventTap = tap;
        _tapRunLoop = (CFRunLoopRef)CFRetain(rl);
        os_unfair_lock_unlock(&_tapLock);

        CFRunLoopAddSource(rl, src, kCFRunLoopCommonModes);
        CGEventTapEnable(tap, true);

        while (atomic_load(&_tapActive)) {
            CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.25, false);
        }

        os_unfair_lock_lock(&_tapLock);
        _eventTap = NULL;
        CFRunLoopRef savedRL = _tapRunLoop;
        _tapRunLoop = NULL;
        os_unfair_lock_unlock(&_tapLock);

        CGEventTapEnable(tap, false);
        CFRunLoopRemoveSource(rl, src, kCFRunLoopCommonModes);
        CFRelease(src);
        CFMachPortInvalidate(tap);
        CFRelease(tap);
        if (savedRL) CFRelease(savedRL);
    }
}

- (BOOL)handleTappedKeyEvent:(CGEventRef)event {
    if (CGEventGetIntegerValueField(event, kCGKeyboardEventAutorepeat) != 0) return NO;
    int64_t keycode = CGEventGetIntegerValueField(event, kCGKeyboardEventKeycode);
    if (keycode != kVK_ANSI_M) return NO;

    CGEventFlags flags = CGEventGetFlags(event);
    BOOL cmd = (flags & kCGEventFlagMaskCommand) != 0;
    BOOL opt = (flags & kCGEventFlagMaskAlternate) != 0;
    BOOL ctrl = (flags & kCGEventFlagMaskControl) != 0;
    BOOL shift = (flags & kCGEventFlagMaskShift) != 0;
    // Intercept standard Cmd+M (with optional Shift slow-mo; leave Opt/Ctrl shortcuts alone)
    if (!cmd || opt || ctrl) return NO;

    NSRunningApplication *front = NSWorkspace.sharedWorkspace.frontmostApplication;
    if (!front || DKIsProtectedSystemProcess(front)) return NO;
    pid_t pid = front.processIdentifier;
    if (pid <= 0 || pid == NSProcessInfo.processInfo.processIdentifier) return NO;

    NSSet<NSNumber *> *parked = [self snapshotParkedWindowIDs];
    AXUIElementRef appEl = AXUIElementCreateApplication(pid);
    AXUIElementSetMessagingTimeout(appEl, 0.055f);
    AXUIElementRef winEl = NULL;
    CFTypeRef val = NULL;

    // Fallback chain catches Finder, System Settings, Messages, and CoreServices AXDialog windows,
    // skipping any sibling window already parked off-screen by Cove (supports rapid double Cmd+M!).
    if (AXUIElementCopyAttributeValue(appEl, kAXFocusedWindowAttribute, &val) == kAXErrorSuccess && val) {
        CGWindowID fw = DKWindowIDFromAXWindow((AXUIElementRef)val);
        if (fw != kCGNullWindowID && ![parked containsObject:@(fw)]) {
            winEl = (AXUIElementRef)val;
        } else {
            CFRelease(val);
        }
        val = NULL;
    }
    if (!winEl && AXUIElementCopyAttributeValue(appEl, kAXMainWindowAttribute, &val) == kAXErrorSuccess && val) {
        CGWindowID mw = DKWindowIDFromAXWindow((AXUIElementRef)val);
        if (mw != kCGNullWindowID && ![parked containsObject:@(mw)]) {
            winEl = (AXUIElementRef)val;
        } else {
            CFRelease(val);
        }
        val = NULL;
    }
    if (!winEl && AXUIElementCopyAttributeValue(appEl, kAXWindowsAttribute, &val) == kAXErrorSuccess && val) {
        if (CFGetTypeID(val) == CFArrayGetTypeID()) {
            CFArrayRef arr = (CFArrayRef)val;
            CFIndex n = MIN(CFArrayGetCount(arr), (CFIndex)12);
            for (CFIndex i = 0; i < n; ++i) {
                AXUIElementRef cand = (AXUIElementRef)CFArrayGetValueAtIndex(arr, i);
                CGWindowID cw = DKWindowIDFromAXWindow(cand);
                if (cw != kCGNullWindowID && [parked containsObject:@(cw)]) continue;
                if (!DKAXCopyBool(cand, kAXMinimizedAttribute) && !DKAXCopyBool(cand, CFSTR("AXFullScreen"))) {
                    winEl = (AXUIElementRef)CFRetain(cand);
                    break;
                }
            }
        }
        CFRelease(val);
    }

    BOOL canMinimize = NO;
    CGWindowID wid = kCGNullWindowID;
    CGRect axRect = CGRectZero;
    NSString *title = nil;

    if (winEl) {
        BOOL isFullScreen = DKAXCopyBool(winEl, CFSTR("AXFullScreen"));
        BOOL isMinimized = DKAXCopyBool(winEl, kAXMinimizedAttribute);
        AXUIElementRef minBtn = DKAXCopyMinimizeButtonForWindow(winEl);
        BOOL btnEnabled = minBtn ? DKAXCopyBoolDefault(minBtn, kAXEnabledAttribute, YES) : NO;
        if (minBtn) CFRelease(minBtn);
        if (!isFullScreen && !isMinimized && btnEnabled) {
            wid = DKWindowIDFromAXWindow(winEl);
            DKAXCopyRect(winEl, &axRect);
            title = DKAXCopyString(winEl, kAXTitleAttribute);
            canMinimize = (wid != kCGNullWindowID && axRect.size.width >= 80.0 && axRect.size.height >= 60.0);
        }
        CFRelease(winEl);
    }
    CFRelease(appEl);

    if (!canMinimize) return NO;

    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        [weakSelf minimizeWindowWithID:wid
                                   pid:pid
                                 title:title
                           fallbackRect:axRect
                             shiftHeld:shift
                           controlHeld:ctrl
                            optionHeld:NO
                           commandHeld:NO];
    });
    return YES;
}

- (NSSet<NSNumber *> *)snapshotParkedWindowIDs {
    os_unfair_lock_lock(&_cacheLock);
    NSSet<NSNumber *> *copy = [self.parkedWindowIDs copy];
    os_unfair_lock_unlock(&_cacheLock);
    return copy;
}

- (void)markWindowID:(CGWindowID)wid parked:(BOOL)parked {
    if (wid == kCGNullWindowID) return;
    os_unfair_lock_lock(&_cacheLock);
    if (parked) {
        [self.parkedWindowIDs addObject:@(wid)];
    } else {
        [self.parkedWindowIDs removeObject:@(wid)];
    }
    os_unfair_lock_unlock(&_cacheLock);
}

- (NSDictionary *)recoveryDictForWindowID:(CGWindowID)wid
                                      pid:(pid_t)pid
                         bundleIdentifier:(nullable NSString *)bid
                             originalRect:(CGRect)origRect
                              parkedPoint:(CGPoint)parkPt
                                  retries:(NSInteger)retries {
    return @{
        @"wid": @(wid),
        @"pid": @(pid),
        @"bid": bid ?: @"",
        @"origX": @(origRect.origin.x),
        @"origY": @(origRect.origin.y),
        @"origW": @(origRect.size.width),
        @"origH": @(origRect.size.height),
        @"parkX": @(parkPt.x),
        @"parkY": @(parkPt.y),
        @"retries": @(MAX(0, retries)),
    };
}

- (void)recordPendingRecoveryForWindowID:(CGWindowID)wid
                                     pid:(pid_t)pid
                        bundleIdentifier:(nullable NSString *)bid
                            originalRect:(CGRect)origRect
                             parkedPoint:(CGPoint)parkPt
                                 retries:(NSInteger)retries {
    if (wid == kCGNullWindowID || pid <= 0) return;
    NSDictionary *rec = [self recoveryDictForWindowID:wid
                                                  pid:pid
                                     bundleIdentifier:bid
                                         originalRect:origRect
                                          parkedPoint:parkPt
                                              retries:retries];
    os_unfair_lock_lock(&_recoveryLock);
    self.pendingRecoveryByWID[@(wid)] = rec;
    os_unfair_lock_unlock(&_recoveryLock);
}

- (void)recordHiddenAppRecoveryForPID:(pid_t)pid bundleIdentifier:(nullable NSString *)bid {
    if (pid <= 0) return;
    os_unfair_lock_lock(&_recoveryLock);
    self.hiddenAppsRecoveryByPID[@(pid)] = @{
        @"pid": @(pid),
        @"bid": bid ?: @"",
        @"hiddenAt": @(CFAbsoluteTimeGetCurrent()),
    };
    os_unfair_lock_unlock(&_recoveryLock);
    [self persistParkedWindowsRecovery];
}

- (void)clearHiddenAppRecoveryForPID:(pid_t)pid {
    if (pid <= 0) return;
    os_unfair_lock_lock(&_recoveryLock);
    BOOL had = (self.hiddenAppsRecoveryByPID[@(pid)] != nil);
    [self.hiddenAppsRecoveryByPID removeObjectForKey:@(pid)];
    os_unfair_lock_unlock(&_recoveryLock);
    if (had) {
        [self persistParkedWindowsRecovery];
    }
}

- (BOOL)restoreParkedWindowVerifiedWithPID:(pid_t)pid
                                  windowID:(CGWindowID)wid
                          bundleIdentifier:(nullable NSString *)bid
                              originalRect:(CGRect)origRect
                               parkedPoint:(CGPoint)parkPt
                                   screens:(NSArray<NSValue *> *)screens
                         outConclusiveGone:(BOOL *)outGone {
    if (outGone) *outGone = NO;
    if (wid == kCGNullWindowID || pid <= 0) {
        if (outGone) *outGone = YES;
        return NO;
    }

    NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
    if (!app || app.isTerminated) {
        if (outGone) *outGone = YES;
        return NO;
    }
    if (bid.length > 0 && app.bundleIdentifier.length > 0 && ![app.bundleIdentifier isEqualToString:bid]) {
        // PID was reused by a different process after termination/relaunch.
        if (outGone) *outGone = YES;
        return NO;
    }

    CGRect curB = CGRectZero;
    BOOL hasCGBounds = DKWindowBoundsFromCGList(wid, &curB);
    if (!AXIsProcessTrusted()) {
        // Permission revoked: keep recovery record intact for later retry.
        return NO;
    }

    if (hasCGBounds &&
        !DKIsRectOffscreenParked(curB, screens) &&
        (fabs(curB.origin.x - parkPt.x) > 32.0 || fabs(curB.origin.y - parkPt.y) > 48.0)) {
        // Already moved back onto a visible screen outside the parked corner.
        return YES;
    }

    AXUIElementRef axWin = [self copyAXWindowForPID:pid windowID:wid expectedBounds:CGRectZero timeout:0.15f];
    if (!axWin) {
        if (!hasCGBounds) {
            // Confirm whether the window actually still exists; if neither CG nor AX sees it, it was closed.
            if (outGone) *outGone = YES;
        }
        return NO;
    }

    CGRect effectiveRect = origRect;
    if (effectiveRect.size.width < 10.0 || effectiveRect.size.height < 10.0) {
        if (hasCGBounds) {
            effectiveRect.size = curB.size;
        } else {
            effectiveRect.size = CGSizeMake(640.0, 480.0);
        }
    }
    CGPoint targetOrigin = DKClampOriginToVisibleScreens(effectiveRect, screens);
    BOOL setOK = DKAXSetPosition(axWin, targetOrigin);
    BOOL verified = NO;
    if (setOK) {
        CGRect readBack = CGRectZero;
        BOOL gotActual = DKAXCopyRect(axWin, &readBack);
        if (!gotActual) {
            gotActual = DKWindowBoundsFromCGList(wid, &readBack);
        }
        if (gotActual) {
            verified = DKVerifyOriginNearTarget(readBack.origin, targetOrigin, 24.0) ||
                       !DKIsRectOffscreenParked(readBack, screens);
        }
    }
    if (verified) {
        AXUIElementSetAttributeValue(axWin, kAXMainAttribute, kCFBooleanTrue);
        AXUIElementPerformAction(axWin, kAXRaiseAction);
    }
    CFRelease(axWin);
    return (setOK && verified);
}

- (void)persistParkedWindowsRecovery {
    NSMutableDictionary<NSNumber *, NSDictionary *> *mergedParked = [NSMutableDictionary dictionary];
    NSMutableArray<NSDictionary *> *hiddenList = [NSMutableArray array];

    NSArray<DKMinimizedWindowEntry *> *entrySnapshot = nil;
    if (NSThread.isMainThread) {
        entrySnapshot = [self.entries copy];
    }

    os_unfair_lock_lock(&_recoveryLock);
    // Start with any pending/in-flight recovery records (including failed restores retained for retry)
    [mergedParked addEntriesFromDictionary:self.pendingRecoveryByWID];
    if (entrySnapshot) {
        for (DKMinimizedWindowEntry *e in entrySnapshot) {
            if (!e.hiddenByOffscreenPark || e.windowID == kCGNullWindowID || e.ownerPID <= 0) continue;
            NSInteger retries = [self.restoreRetryCountByWID[@(e.windowID)] integerValue];
            mergedParked[@(e.windowID)] = [self recoveryDictForWindowID:e.windowID
                                                                    pid:e.ownerPID
                                                       bundleIdentifier:e.bundleIdentifier
                                                           originalRect:e.originalQuartzRect
                                                            parkedPoint:e.parkedQuartzPoint
                                                                retries:retries];
        }
    }
    [hiddenList addObjectsFromArray:self.hiddenAppsRecoveryByPID.allValues];

    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    if (mergedParked.count > 0) {
        [defaults setObject:mergedParked.allValues forKey:kDKParkedWindowsRecoveryKey];
    } else {
        [defaults removeObjectForKey:kDKParkedWindowsRecoveryKey];
    }
    if (hiddenList.count > 0) {
        [defaults setObject:hiddenList forKey:kDKHiddenAppsRecoveryKey];
    } else {
        [defaults removeObjectForKey:kDKHiddenAppsRecoveryKey];
    }
    os_unfair_lock_unlock(&_recoveryLock);
}

- (void)recoverOrphanedParkedWindowsOnQueue {
    os_unfair_lock_lock(&_recoveryLock);
    NSArray<NSDictionary *> *savedParked = [[NSUserDefaults.standardUserDefaults arrayForKey:kDKParkedWindowsRecoveryKey] copy];
    NSArray<NSDictionary *> *savedHidden = [[NSUserDefaults.standardUserDefaults arrayForKey:kDKHiddenAppsRecoveryKey] copy];
    // Hydrate in-memory dictionaries only for entries not already tracked
    for (NSDictionary *rec in savedParked) {
        if (![rec isKindOfClass:[NSDictionary class]]) continue;
        CGWindowID wid = (CGWindowID)[rec[@"wid"] unsignedIntValue];
        if (wid != kCGNullWindowID && !self.pendingRecoveryByWID[@(wid)]) {
            self.pendingRecoveryByWID[@(wid)] = rec;
        }
    }
    for (NSDictionary *rec in savedHidden) {
        if (![rec isKindOfClass:[NSDictionary class]]) continue;
        pid_t pid = (pid_t)[rec[@"pid"] intValue];
        if (pid > 0 && !self.hiddenAppsRecoveryByPID[@(pid)]) {
            self.hiddenAppsRecoveryByPID[@(pid)] = rec;
        }
    }
    os_unfair_lock_unlock(&_recoveryLock);

    if (savedParked.count == 0 && savedHidden.count == 0) return;

    NSArray<NSValue *> *screens = DKCurrentQuartzScreens();
    BOOL needsRetry = NO;

    for (NSDictionary *rec in savedParked) {
        if (![rec isKindOfClass:[NSDictionary class]]) continue;
        CGWindowID wid = (CGWindowID)[rec[@"wid"] unsignedIntValue];
        pid_t pid = (pid_t)[rec[@"pid"] intValue];
        NSString *bid = [rec[@"bid"] isKindOfClass:[NSString class]] ? rec[@"bid"] : @"";
        CGFloat origX = [rec[@"origX"] doubleValue];
        CGFloat origY = [rec[@"origY"] doubleValue];
        CGFloat origW = [rec[@"origW"] doubleValue];
        CGFloat origH = [rec[@"origH"] doubleValue];
        CGFloat parkX = [rec[@"parkX"] doubleValue];
        CGFloat parkY = [rec[@"parkY"] doubleValue];
        NSInteger retries = [rec[@"retries"] integerValue];
        if (wid == kCGNullWindowID || pid <= 0) continue;

        CGRect origRect = CGRectMake(origX, origY, MAX(0.0, origW), MAX(0.0, origH));
        BOOL gone = NO;
        BOOL restored = [self restoreParkedWindowVerifiedWithPID:pid
                                                        windowID:wid
                                                bundleIdentifier:bid
                                                    originalRect:origRect
                                                     parkedPoint:CGPointMake(parkX, parkY)
                                                         screens:screens
                                               outConclusiveGone:&gone];
        os_unfair_lock_lock(&_recoveryLock);
        if (restored || gone) {
            [self.pendingRecoveryByWID removeObjectForKey:@(wid)];
            [self.restoreRetryCountByWID removeObjectForKey:@(wid)];
        } else {
            NSInteger nextRetries = retries + 1;
            NSMutableDictionary *updated = [rec mutableCopy];
            updated[@"retries"] = @(nextRetries);
            self.pendingRecoveryByWID[@(wid)] = updated;
            self.restoreRetryCountByWID[@(wid)] = @(nextRetries);
            if (nextRetries < kDKMaxRestoreRetries) {
                needsRetry = YES;
            }
        }
        os_unfair_lock_unlock(&_recoveryLock);
    }

    for (NSDictionary *rec in savedHidden) {
        if (![rec isKindOfClass:[NSDictionary class]]) continue;
        pid_t pid = (pid_t)[rec[@"pid"] intValue];
        NSString *bid = [rec[@"bid"] isKindOfClass:[NSString class]] ? rec[@"bid"] : @"";
        if (pid <= 0) continue;

        NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
        BOOL cleared = NO;
        if (!app || app.isTerminated) {
            cleared = YES;
        } else if (bid.length > 0 && app.bundleIdentifier.length > 0 && ![app.bundleIdentifier isEqualToString:bid]) {
            cleared = YES; // PID reused by another app
        } else if (!app.isHidden) {
            cleared = YES; // Already unhidden externally
        } else if ([app unhide]) {
            cleared = YES;
        }
        if (cleared) {
            os_unfair_lock_lock(&_recoveryLock);
            [self.hiddenAppsRecoveryByPID removeObjectForKey:@(pid)];
            os_unfair_lock_unlock(&_recoveryLock);
        }
    }

    [self persistParkedWindowsRecovery];

    if (needsRetry && self.running && AXIsProcessTrusted()) {
        __weak typeof(self) weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1200 * NSEC_PER_MSEC)), self.syncQueue, ^{
            __strong typeof(weakSelf) s = weakSelf;
            if (!s || !s.running) return;
            [s recoverOrphanedParkedWindowsOnQueue];
        });
    }
}

+ (CGPoint)computeOffscreenParkPointForWindowRect:(CGRect)winRect
                                    screensQuartz:(NSArray<NSValue *> *)screensQuartz {
    if (screensQuartz.count == 0) {
        return CGPointMake(1439.0, 899.0);
    }
    // 1. Find the rightmost outer display (breaking ties by bottom-most) so the parked window
    //    extends rightward off the outer bezel and NEVER spills into an adjacent monitor!
    CGRect rightScreen = NSRectToCGRect(screensQuartz.firstObject.rectValue);
    CGRect leftScreen = rightScreen;
    for (NSValue *v in screensQuartz) {
        CGRect r = NSRectToCGRect(v.rectValue);
        if (CGRectGetMaxX(r) > CGRectGetMaxX(rightScreen) ||
            (fabs(CGRectGetMaxX(r) - CGRectGetMaxX(rightScreen)) < 1.0 && CGRectGetMaxY(r) > CGRectGetMaxY(rightScreen))) {
            rightScreen = r;
        }
        if (CGRectGetMinX(r) < CGRectGetMinX(leftScreen) ||
            (fabs(CGRectGetMinX(r) - CGRectGetMinX(leftScreen)) < 1.0 && CGRectGetMaxY(r) > CGRectGetMaxY(leftScreen))) {
            leftScreen = r;
        }
    }

    // Candidate A: bottom-right outer corner (x = maxX - 1 -> macOS leaves exactly 1px wide at bottom-right bezel!)
    CGPoint candRight = CGPointMake(CGRectGetMaxX(rightScreen) - 1.0, CGRectGetMaxY(rightScreen) - 1.0);
    CGRect rightBody = CGRectMake(candRight.x + 2.0, candRight.y - 32.0,
                                  MAX(100.0, winRect.size.width), MAX(100.0, winRect.size.height));
    BOOL rightSpills = NO;
    for (NSValue *v in screensQuartz) {
        CGRect sr = NSRectToCGRect(v.rectValue);
        if (!CGRectIsEmpty(CGRectIntersection(rightBody, sr))) {
            rightSpills = YES;
            break;
        }
    }
    if (!rightSpills) {
        return candRight;
    }

    // Candidate B: bottom-left outer corner (window body extends leftward off the leftmost display)
    CGFloat w = MAX(100.0, winRect.size.width);
    return CGPointMake(CGRectGetMinX(leftScreen) - w + 1.0, CGRectGetMaxY(leftScreen) - 1.0);
}

- (void)raiseNextVisibleWindowForPID:(pid_t)pid excludingWindowID:(CGWindowID)excludedWID {
    if (pid <= 0 || !AXIsProcessTrusted()) return;
    NSSet<NSNumber *> *parked = [self snapshotParkedWindowIDs];
    AXUIElementRef appEl = AXUIElementCreateApplication(pid);
    AXUIElementSetMessagingTimeout(appEl, 0.10f);
    CFTypeRef winsVal = NULL;
    if (AXUIElementCopyAttributeValue(appEl, kAXWindowsAttribute, &winsVal) == kAXErrorSuccess && winsVal) {
        if (CFGetTypeID(winsVal) == CFArrayGetTypeID()) {
            CFArrayRef arr = (CFArrayRef)winsVal;
            CFIndex n = CFArrayGetCount(arr);
            for (CFIndex i = 0; i < n; ++i) {
                AXUIElementRef w = (AXUIElementRef)CFArrayGetValueAtIndex(arr, i);
                CGWindowID wid = DKWindowIDFromAXWindow(w);
                if (wid == kCGNullWindowID || wid == excludedWID || [parked containsObject:@(wid)]) continue;
                if (DKAXCopyBool(w, kAXMinimizedAttribute)) continue;
                NSString *subrole = DKAXCopyString(w, kAXSubroleAttribute);
                if (subrole.length > 0 &&
                    ![subrole isEqualToString:@"AXStandardWindow"] &&
                    ![subrole isEqualToString:@"AXDialog"]) {
                    continue;
                }
                AXUIElementSetAttributeValue(w, kAXMainAttribute, kCFBooleanTrue);
                AXUIElementPerformAction(w, kAXRaiseAction);
                break;
            }
        }
        CFRelease(winsVal);
    }
    CFRelease(appEl);
}

- (BOOL)parkWindowOffscreenWithID:(CGWindowID)wid
                              pid:(pid_t)pid
                         origRect:(CGRect)origRect
               outActualParkPoint:(CGPoint *)outParkPt {
    if (wid == kCGNullWindowID || pid <= 0 || !AXIsProcessTrusted()) return NO;
    AXUIElementRef axWin = [self copyAXWindowForPID:pid windowID:wid expectedBounds:origRect timeout:0.15f];
    if (!axWin) return NO;

    NSArray<NSValue *> *screens = DKCurrentQuartzScreens();
    CGPoint primaryPark = [DKWindowMinimizeManager computeOffscreenParkPointForWindowRect:origRect screensQuartz:screens];

    // Also prepare opposite outer corner as fallback if an app clamps the right edge differently
    CGRect leftScreen = NSRectToCGRect(screens.firstObject.rectValue);
    for (NSValue *v in screens) {
        CGRect r = NSRectToCGRect(v.rectValue);
        if (CGRectGetMinX(r) < CGRectGetMinX(leftScreen)) leftScreen = r;
    }
    CGPoint altPark = CGPointMake(CGRectGetMinX(leftScreen) - MAX(100.0, origRect.size.width) + 1.0,
                                  CGRectGetMaxY(leftScreen) - 1.0);

    CGPoint candidates[2] = { primaryPark, altPark };
    BOOL parked = NO;
    CGPoint settledPt = primaryPark;
    NSRunningApplication *targetApp = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
    NSString *targetBID = targetApp.bundleIdentifier ?: @"";

    for (int i = 0; i < 2; ++i) {
        // Persist recovery record BEFORE moving the window off-screen so a crash
        // mid-AXSetPosition never strands the window without recovery metadata.
        [self recordPendingRecoveryForWindowID:wid
                                           pid:pid
                              bundleIdentifier:targetBID
                                  originalRect:origRect
                                   parkedPoint:candidates[i]
                                       retries:0];
        [self persistParkedWindowsRecovery];

        if (DKAXSetPosition(axWin, candidates[i])) {
            CGRect actualRect = CGRectZero;
            if (!DKAXCopyRect(axWin, &actualRect)) {
                DKWindowBoundsFromCGList(wid, &actualRect);
            }
            if (DKIsRectOffscreenParked(actualRect, screens)) {
                settledPt = actualRect.origin;
                parked = YES;
                [self recordPendingRecoveryForWindowID:wid
                                                   pid:pid
                                      bundleIdentifier:targetBID
                                          originalRect:origRect
                                           parkedPoint:settledPt
                                               retries:0];
                [self persistParkedWindowsRecovery];
                break;
            }
        }
    }

    if (!parked) {
        // Restore cleanly if neither corner was accepted by this non-standard window.
        // Only clear the planned recovery record after verifying the window is back on-screen.
        BOOL backOK = DKAXSetPosition(axWin, origRect.origin);
        CGRect readBack = CGRectZero;
        BOOL verifiedBack = backOK && ((DKAXCopyRect(axWin, &readBack) || DKWindowBoundsFromCGList(wid, &readBack)) &&
                                       (DKVerifyOriginNearTarget(readBack.origin, origRect.origin, 24.0) ||
                                        !DKIsRectOffscreenParked(readBack, screens)));
        if (verifiedBack) {
            os_unfair_lock_lock(&_recoveryLock);
            [self.pendingRecoveryByWID removeObjectForKey:@(wid)];
            os_unfair_lock_unlock(&_recoveryLock);
            [self persistParkedWindowsRecovery];
        }
    }
    CFRelease(axWin);

    if (parked) {
        if (outParkPt) *outParkPt = settledPt;
        [self markWindowID:wid parked:YES];
        [self raiseNextVisibleWindowForPID:pid excludingWindowID:wid];
    }
    return parked;
}

- (BOOL)lookupTopLayer0WindowAtPoint:(CGPoint)pt
                              outPID:(pid_t *)outPID
                              outWID:(CGWindowID *)outWID
                           outBounds:(CGRect *)outBounds {
    pid_t selfPID = NSProcessInfo.processInfo.processIdentifier;
    NSSet<NSNumber *> *parked = [self snapshotParkedWindowIDs];
    pid_t topPID = 0;
    CGWindowID topWID = kCGNullWindowID;
    CGRect topBounds = CGRectZero;
    CFArrayRef list = CGWindowListCopyWindowInfo(
        kCGWindowListOptionOnScreenOnly | kCGWindowListExcludeDesktopElements,
        kCGNullWindowID
    );
    if (list) {
        NSArray<NSDictionary *> *wins = (__bridge NSArray<NSDictionary *> *)list;
        for (NSDictionary *w in wins) {
            NSInteger layer = [w[(id)kCGWindowLayer] integerValue];
            if (layer < 0) continue;
            CGRect b = CGRectZero;
            if (!w[(id)kCGWindowBounds] ||
                !CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)w[(id)kCGWindowBounds], &b)) {
                continue;
            }
            if (!CGRectContainsPoint(b, pt)) continue;
            if ([w[(id)kCGWindowAlpha] doubleValue] < 0.02) continue;

            pid_t ownerPID = (pid_t)[w[(id)kCGWindowOwnerPID] intValue];
            if (ownerPID == selfPID) {
                // Skip Cove's own transparent overlays (Genie layer 32, Tooltip layer 22, transparent Fan)
                if (layer == 21 || layer == 24) {
                    break;
                }
                continue;
            }
            if (layer == 0) {
                CGWindowID wid = (CGWindowID)[w[(id)kCGWindowNumber] unsignedIntValue];
                if ([parked containsObject:@(wid)]) continue;
                if (b.size.width >= 100.0 && b.size.height >= 60.0) {
                    topPID = ownerPID;
                    topWID = wid;
                    topBounds = b;
                    break;
                }
                continue;
            }
            if (layer >= 3 && layer <= 20 && b.size.width >= 200.0 && b.size.height >= 120.0) {
                break;
            }
        }
        CFRelease(list);
    }
    if (topPID <= 0 || topPID == selfPID || topWID == kCGNullWindowID) return NO;
    if (outPID) *outPID = topPID;
    if (outWID) *outWID = topWID;
    if (outBounds) *outBounds = topBounds;
    return YES;
}

- (void)scheduleHoverButtonPrefetchAtPoint:(CGPoint)pt {
    CFTimeInterval now = CACurrentMediaTime();
    os_unfair_lock_lock(&_cacheLock);
    if ((now - _lastHoverProbeTime) < 0.045) {
        os_unfair_lock_unlock(&_cacheLock);
        return;
    }
    _lastHoverProbeTime = now;
    os_unfair_lock_unlock(&_cacheLock);

    __weak typeof(self) weakSelf = self;
    dispatch_async(self.syncQueue, ^{
        __strong typeof(weakSelf) s = weakSelf;
        if (!s || !s.running) return;
        pid_t pid = 0;
        CGWindowID wid = kCGNullWindowID;
        CGRect bounds = CGRectZero;
        if (![s lookupTopLayer0WindowAtPoint:pt outPID:&pid outWID:&wid outBounds:&bounds]) return;
        // Only query AX when pointer approaches top-left traffic-light zone
        if (pt.y < bounds.origin.y - 6.0 || pt.y > bounds.origin.y + 92.0 ||
            pt.x < bounds.origin.x - 6.0 || pt.x > bounds.origin.x + 170.0) {
            return;
        }
        os_unfair_lock_lock(&s->_cacheLock);
        DKCachedMinButtonInfo *existing = s.buttonCacheByWID[@(wid)];
        BOOL fresh = (existing != nil &&
                      (CACurrentMediaTime() - existing.cachedAt) < 1.2 &&
                      fabs(existing.windowBounds.origin.x - bounds.origin.x) <= 2.0 &&
                      fabs(existing.windowBounds.origin.y - bounds.origin.y) <= 2.0 &&
                      fabs(existing.windowBounds.size.width - bounds.size.width) <= 2.0);
        os_unfair_lock_unlock(&s->_cacheLock);
        if (fresh) return;

        AXUIElementRef winEl = [s copyAXWindowForPID:pid windowID:wid expectedBounds:bounds timeout:0.12f];
        if (!winEl) return;
        DKCachedMinButtonInfo *info = [[DKCachedMinButtonInfo alloc] init];
        info.windowID = wid;
        info.ownerPID = pid;
        info.windowBounds = bounds;
        info.fullScreen = DKAXCopyBool(winEl, CFSTR("AXFullScreen"));
        info.minimized = DKAXCopyBool(winEl, kAXMinimizedAttribute);
        info.title = DKAXCopyString(winEl, kAXTitleAttribute);
        info.cachedAt = CACurrentMediaTime();
        AXUIElementRef minBtn = DKAXCopyMinimizeButtonForWindow(winEl);
        if (minBtn) {
            CGRect br = CGRectZero;
            if (DKAXCopyBoolDefault(minBtn, kAXEnabledAttribute, YES) &&
                DKAXCopyRectMinSize(minBtn, &br, 6.0)) {
                info.buttonRect = br;
                info.enabled = YES;
            }
            CFRelease(minBtn);
        }
        CFRelease(winEl);

        os_unfair_lock_lock(&s->_cacheLock);
        if (s.buttonCacheByWID.count > 24) {
            [s.buttonCacheByWID removeAllObjects];
        }
        s.buttonCacheByWID[@(wid)] = info;
        os_unfair_lock_unlock(&s->_cacheLock);
    });
}

- (BOOL)handleTappedMouseDownEvent:(CGEventRef)event {
    CGPoint pt = CGEventGetLocation(event);
    CGEventFlags flags = CGEventGetFlags(event);
    int64_t clickState = CGEventGetIntegerValueField(event, kCGMouseEventClickState);
    pid_t selfPID = NSProcessInfo.processInfo.processIdentifier;

    // 1. Z-order-accurate search for topmost on-screen Layer-0 window containing pt (~0.15ms, zero AX IPC).
    pid_t topPID = 0;
    CGWindowID topWID = kCGNullWindowID;
    CGRect topBounds = CGRectZero;
    if (![self lookupTopLayer0WindowAtPoint:pt outPID:&topPID outWID:&topWID outBounds:&topBounds]) {
        return NO;
    }

    // Fast reject if click is outside top 64pt titlebar/toolbar zone (0.01ms)
    if (pt.y < topBounds.origin.y - 2.0 || pt.y > topBounds.origin.y + 64.0) {
        return NO;
    }

    BOOL matchedMinimize = NO;
    BOOL cacheDecided = NO;
    NSString *title = nil;
    pid_t resolvedPID = topPID;
    CGWindowID resolvedWID = topWID;
    CGRect resolvedBounds = topBounds;

    // 1b. Zero-IPC RAM cache hit-test (< 0.001ms inside HID EventTap -> ZERO WindowServer timeout race!).
    //     Tight -1.5pt radius around the 12x12pt yellow dot prevents bleed into Safari Close/Zoom/Sidebar buttons.
    //     Valid for 30s as long as the window hasn't moved/resized!
    os_unfair_lock_lock(&_cacheLock);
    DKCachedMinButtonInfo *cached = self.buttonCacheByWID[@(topWID)];
    if (cached &&
        (CACurrentMediaTime() - cached.cachedAt) < 30.0 &&
        fabs(cached.windowBounds.origin.x - topBounds.origin.x) <= 4.0 &&
        fabs(cached.windowBounds.origin.y - topBounds.origin.y) <= 4.0 &&
        fabs(cached.windowBounds.size.width - topBounds.size.width) <= 6.0) {
        if (cached.enabled && !cached.fullScreen && !cached.minimized && !CGRectIsEmpty(cached.buttonRect)) {
            if (CGRectContainsPoint(CGRectInset(cached.buttonRect, -1.5, -1.5), pt)) {
                matchedMinimize = YES;
                title = cached.title;
            }
            if (clickState != 2) {
                cacheDecided = YES;
            }
        }
    }
    os_unfair_lock_unlock(&_cacheLock);

    // 2. Cold cache miss ONLY within the compact left 110x60pt traffic-light band (or titlebar double-click),
    //    never stalling clicks on Safari Back/Forward/Sidebar/Bookmarks or Qishui top navigation!
    BOOL inTrafficZone = (pt.x >= topBounds.origin.x - 2.0 && pt.x <= topBounds.origin.x + 110.0 &&
                          pt.y <= topBounds.origin.y + 60.0);
    BOOL isTitleDoubleClick = (clickState == 2 &&
                               pt.y <= topBounds.origin.y + 42.0 &&
                               pt.x >= topBounds.origin.x + 74.0 &&
                               DKShouldDoubleClickTitlebarMinimize());
    if (!matchedMinimize && !cacheDecided && inTrafficZone) {
        AXUIElementRef winEl = [self copyAXWindowForPID:topPID windowID:topWID expectedBounds:topBounds timeout:0.055f];
        if (winEl) {
            BOOL isFullScreen = DKAXCopyBool(winEl, CFSTR("AXFullScreen"));
            BOOL isMinimized = DKAXCopyBool(winEl, kAXMinimizedAttribute);
            if (!isFullScreen && !isMinimized) {
                AXUIElementRef minBtn = DKAXCopyMinimizeButtonForWindow(winEl);
                if (minBtn) {
                    CGRect btnRect = CGRectZero;
                    if (DKAXCopyBoolDefault(minBtn, kAXEnabledAttribute, YES) &&
                        DKAXCopyRectMinSize(minBtn, &btnRect, 6.0)) {
                        if (CGRectContainsPoint(CGRectInset(btnRect, -1.5, -1.5), pt)) {
                            matchedMinimize = YES;
                        }
                    }
                    CFRelease(minBtn);
                }
                if (matchedMinimize) {
                    title = DKAXCopyString(winEl, kAXTitleAttribute);
                }
            }
            CFRelease(winEl);
        }
    }

    // 3. Fast fallback AX element hit-test (30ms cap) for ViewBridge / Catalyst / titlebar double-click.
    //    Never chain a second sysWide timeout if appEl timed out (keeps total tap latency far below WindowServer limit).
    if (!matchedMinimize && !cacheDecided && (inTrafficZone || isTitleDoubleClick)) {
        AXUIElementRef hitEl = NULL;
        AXUIElementRef appEl = AXUIElementCreateApplication(topPID);
        AXUIElementSetMessagingTimeout(appEl, 0.030f);
        AXError err = AXUIElementCopyElementAtPosition(appEl, (float)pt.x, (float)pt.y, &hitEl);
        CFRelease(appEl);

        if ((err != kAXErrorSuccess || !hitEl) && err != kAXErrorCannotComplete) {
            AXUIElementRef sysWide = AXUIElementCreateSystemWide();
            AXUIElementSetMessagingTimeout(sysWide, 0.025f);
            err = AXUIElementCopyElementAtPosition(sysWide, (float)pt.x, (float)pt.y, &hitEl);
            CFRelease(sysWide);
        }

        if (err == kAXErrorSuccess && hitEl) {
            AXUIElementRef btnCand = NULL;
            if (DKAXIsMinimizeButtonElement(hitEl)) {
                btnCand = (AXUIElementRef)CFRetain(hitEl);
            } else {
                CFTypeRef parentVal = NULL;
                if (AXUIElementCopyAttributeValue(hitEl, kAXParentAttribute, &parentVal) == kAXErrorSuccess && parentVal) {
                    if (DKAXIsMinimizeButtonElement((AXUIElementRef)parentVal)) {
                        btnCand = (AXUIElementRef)parentVal;
                    } else {
                        CFRelease(parentVal);
                    }
                }
            }

            if (btnCand) {
                if (DKAXCopyBoolDefault(btnCand, kAXEnabledAttribute, YES)) {
                    AXUIElementRef hitWin = DKAXCopyWindowFromElement(btnCand);
                    if (hitWin) {
                        BOOL isFS = DKAXCopyBool(hitWin, CFSTR("AXFullScreen"));
                        BOOL isMin = DKAXCopyBool(hitWin, kAXMinimizedAttribute);
                        if (!isFS && !isMin) {
                            CGWindowID hw = DKWindowIDFromAXWindow(hitWin);
                            if (hw != kCGNullWindowID) resolvedWID = hw;
                            pid_t hp = 0;
                            if (AXUIElementGetPid(hitWin, &hp) == kAXErrorSuccess && hp > 0 && hp != selfPID) {
                                resolvedPID = hp;
                            }
                            CGRect hr = CGRectZero;
                            if (DKAXCopyRect(hitWin, &hr)) resolvedBounds = hr;
                            title = DKAXCopyString(hitWin, kAXTitleAttribute);
                            matchedMinimize = YES;
                        }
                        CFRelease(hitWin);
                    } else {
                        matchedMinimize = YES;
                    }
                }
                CFRelease(btnCand);
            } else if (isTitleDoubleClick) {
                NSString *role = DKAXCopyString(hitEl, kAXRoleAttribute);
                if ([role isEqualToString:@"AXWindow"] ||
                    [role isEqualToString:@"AXToolbar"] ||
                    [role isEqualToString:@"AXGroup"] ||
                    [role isEqualToString:@"AXStaticText"]) {
                    AXUIElementRef hitWin = DKAXCopyWindowFromElement(hitEl);
                    if (hitWin) {
                        BOOL isFS = DKAXCopyBool(hitWin, CFSTR("AXFullScreen"));
                        BOOL isMin = DKAXCopyBool(hitWin, kAXMinimizedAttribute);
                        AXUIElementRef mb = DKAXCopyMinimizeButtonForWindow(hitWin);
                        BOOL canMin = (mb != NULL) && DKAXCopyBoolDefault(mb, kAXEnabledAttribute, YES);
                        if (mb) CFRelease(mb);
                        if (!isFS && !isMin && canMin) {
                            title = DKAXCopyString(hitWin, kAXTitleAttribute);
                            matchedMinimize = YES;
                        }
                        CFRelease(hitWin);
                    }
                }
            }
            CFRelease(hitEl);
        }
    }

    if (!matchedMinimize) {
        return NO;
    }

    // Swallow the matching LeftMouseUp so the app never sees an orphan click release
    os_unfair_lock_lock(&_cacheLock);
    _swallowMouseUpUntil = CACurrentMediaTime() + 0.60;
    os_unfair_lock_unlock(&_cacheLock);

    BOOL shift = (flags & kCGEventFlagMaskShift) != 0;
    BOOL ctrl = (flags & kCGEventFlagMaskControl) != 0;
    BOOL opt = (flags & kCGEventFlagMaskAlternate) != 0;
    BOOL cmd = (flags & kCGEventFlagMaskCommand) != 0;

    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        [weakSelf minimizeWindowWithID:resolvedWID
                                   pid:resolvedPID
                                 title:title
                           fallbackRect:resolvedBounds
                             shiftHeld:shift
                           controlHeld:ctrl
                            optionHeld:opt
                           commandHeld:cmd];
    });
    return YES;
}

static CGEventRef _Nullable DKMinimizeEventTapCallback(CGEventTapProxy proxy,
                                                       CGEventType type,
                                                       CGEventRef event,
                                                       void *refcon) {
    (void)proxy;
    DKWindowMinimizeManager *mgr = (__bridge DKWindowMinimizeManager *)refcon;
    if (!mgr) return event;

    if (type == kCGEventTapDisabledByTimeout || type == kCGEventTapDisabledByUserInput) {
        os_unfair_lock_lock(&mgr->_tapLock);
        CFMachPortRef tap = mgr->_eventTap ? (CFMachPortRef)CFRetain(mgr->_eventTap) : NULL;
        os_unfair_lock_unlock(&mgr->_tapLock);
        if (tap) {
            if (atomic_load(&mgr->_tapActive)) {
                CGEventTapEnable(tap, true);
            }
            CFRelease(tap);
        }
        return event;
    }

    if (type == kCGEventMouseMoved) {
        @autoreleasepool {
            [mgr scheduleHoverButtonPrefetchAtPoint:CGEventGetLocation(event)];
        }
        return event;
    }

    if (type == kCGEventLeftMouseUp) {
        BOOL swallow = NO;
        os_unfair_lock_lock(&mgr->_cacheLock);
        if (mgr->_swallowMouseUpUntil > 0.0 && CACurrentMediaTime() < mgr->_swallowMouseUpUntil) {
            mgr->_swallowMouseUpUntil = 0.0;
            swallow = YES;
        }
        os_unfair_lock_unlock(&mgr->_cacheLock);
        return swallow ? NULL : event;
    }

    @autoreleasepool {
        if (type == kCGEventKeyDown) {
            if ([mgr handleTappedKeyEvent:event]) {
                return NULL;
            }
        } else if (type == kCGEventLeftMouseDown) {
            if ([mgr handleTappedMouseDownEvent:event]) {
                return NULL;
            }
        }
    }
    return event;
}

#pragma mark - Minimize Flow (1:1 Genie Into DockClone)

- (BOOL)minimizeFrontWindowForPID:(pid_t)pid
                        shiftHeld:(BOOL)shiftHeld
                      controlHeld:(BOOL)controlHeld
                       optionHeld:(BOOL)optionHeld
                      commandHeld:(BOOL)commandHeld {
    if (pid <= 0 || pid == NSProcessInfo.processInfo.processIdentifier) return NO;
    if (!AXIsProcessTrusted()) return NO;

    NSSet<NSNumber *> *parked = [self snapshotParkedWindowIDs];
    AXUIElementRef appEl = AXUIElementCreateApplication(pid);
    AXUIElementSetMessagingTimeout(appEl, 0.15f);
    CFTypeRef winVal = NULL;
    AXUIElementRef targetWin = NULL;

    if (AXUIElementCopyAttributeValue(appEl, kAXFocusedWindowAttribute, &winVal) == kAXErrorSuccess && winVal) {
        CGWindowID fw = DKWindowIDFromAXWindow((AXUIElementRef)winVal);
        if (fw != kCGNullWindowID && ![parked containsObject:@(fw)]) {
            targetWin = (AXUIElementRef)winVal;
        } else {
            CFRelease(winVal);
        }
        winVal = NULL;
    }
    if (!targetWin && AXUIElementCopyAttributeValue(appEl, kAXWindowsAttribute, &winVal) == kAXErrorSuccess && winVal) {
        if (CFGetTypeID(winVal) == CFArrayGetTypeID() && CFArrayGetCount((CFArrayRef)winVal) > 0) {
            CFArrayRef arr = (CFArrayRef)winVal;
            for (CFIndex i = 0; i < CFArrayGetCount(arr); ++i) {
                AXUIElementRef candidate = (AXUIElementRef)CFArrayGetValueAtIndex(arr, i);
                CGWindowID cw = DKWindowIDFromAXWindow(candidate);
                if (cw != kCGNullWindowID && [parked containsObject:@(cw)]) continue;
                if (!DKAXCopyBool(candidate, kAXMinimizedAttribute) &&
                    !DKAXCopyBool(candidate, CFSTR("AXFullScreen"))) {
                    targetWin = (AXUIElementRef)CFRetain(candidate);
                    break;
                }
            }
        }
        CFRelease(winVal);
    }
    CFRelease(appEl);

    if (!targetWin) return NO;
    CGWindowID wid = DKWindowIDFromAXWindow(targetWin);
    CGRect axRect = CGRectZero;
    DKAXCopyRect(targetWin, &axRect);
    NSString *title = DKAXCopyString(targetWin, kAXTitleAttribute);
    CFRelease(targetWin);

    if (wid == kCGNullWindowID || axRect.size.width < 80.0 || axRect.size.height < 60.0) {
        return NO;
    }
    return [self minimizeWindowWithID:wid
                                  pid:pid
                                title:title
                          fallbackRect:axRect
                            shiftHeld:shiftHeld
                          controlHeld:controlHeld
                           optionHeld:optionHeld
                          commandHeld:commandHeld];
}

- (nullable AXUIElementRef)copyAXWindowForPID:(pid_t)pid windowID:(CGWindowID)wid expectedBounds:(CGRect)expectedBounds timeout:(float)timeoutSec CF_RETURNS_RETAINED {
    AXUIElementRef appEl = AXUIElementCreateApplication(pid);
    AXUIElementSetMessagingTimeout(appEl, timeoutSec);
    AXUIElementRef match = NULL;
    AXUIElementRef rectMatch = NULL;

    // Fast path first: kAXFocusedWindowAttribute / kAXMainWindowAttribute resolve in ~0.2ms even on Finder
    // (whereas kAXWindowsAttribute on Finder takes ~67ms and would miss a 30ms HID EventTap budget!).
    CFStringRef fastAttrs[2] = { kAXFocusedWindowAttribute, kAXMainWindowAttribute };
    for (int i = 0; i < 2 && !match; ++i) {
        CFTypeRef v = NULL;
        if (AXUIElementCopyAttributeValue(appEl, fastAttrs[i], &v) == kAXErrorSuccess && v) {
            AXUIElementRef w = (AXUIElementRef)v;
            if (DKWindowIDFromAXWindow(w) == wid) {
                match = w;
            } else {
                if (!rectMatch && expectedBounds.size.width > 10.0) {
                    CGRect r = CGRectZero;
                    if (DKAXCopyRect(w, &r) &&
                        fabs(r.origin.x - expectedBounds.origin.x) <= 6.0 &&
                        fabs(r.origin.y - expectedBounds.origin.y) <= 6.0 &&
                        fabs(r.size.width - expectedBounds.size.width) <= 8.0 &&
                        fabs(r.size.height - expectedBounds.size.height) <= 8.0) {
                        rectMatch = w;
                        w = NULL;
                    }
                }
                if (w) CFRelease(w);
            }
        }
    }

    if (!match) {
        CFTypeRef winsVal = NULL;
        if (AXUIElementCopyAttributeValue(appEl, kAXWindowsAttribute, &winsVal) == kAXErrorSuccess && winsVal) {
            if (CFGetTypeID(winsVal) == CFArrayGetTypeID()) {
                CFArrayRef arr = (CFArrayRef)winsVal;
                CFIndex n = CFArrayGetCount(arr);
                for (CFIndex i = 0; i < n; ++i) {
                    AXUIElementRef w = (AXUIElementRef)CFArrayGetValueAtIndex(arr, i);
                    if (DKWindowIDFromAXWindow(w) == wid) {
                        match = (AXUIElementRef)CFRetain(w);
                        break;
                    }
                    if (!rectMatch && expectedBounds.size.width > 10.0) {
                        CGRect r = CGRectZero;
                        if (DKAXCopyRect(w, &r) &&
                            fabs(r.origin.x - expectedBounds.origin.x) <= 6.0 &&
                            fabs(r.origin.y - expectedBounds.origin.y) <= 6.0 &&
                            fabs(r.size.width - expectedBounds.size.width) <= 8.0 &&
                            fabs(r.size.height - expectedBounds.size.height) <= 8.0) {
                            rectMatch = (AXUIElementRef)CFRetain(w);
                        }
                    }
                }
            }
            CFRelease(winsVal);
        }
    }

    CFRelease(appEl);
    if (match) {
        if (rectMatch) CFRelease(rectMatch);
        return match;
    }
    return rectMatch;
}

- (nullable AXUIElementRef)copyAXWindowForPID:(pid_t)pid windowID:(CGWindowID)wid expectedBounds:(CGRect)expectedBounds CF_RETURNS_RETAINED {
    return [self copyAXWindowForPID:pid windowID:wid expectedBounds:expectedBounds timeout:0.15f];
}

- (nullable AXUIElementRef)copyAXWindowForPID:(pid_t)pid windowID:(CGWindowID)wid CF_RETURNS_RETAINED {
    return [self copyAXWindowForPID:pid windowID:wid expectedBounds:CGRectZero timeout:0.15f];
}

static CGImageRef _Nullable DKCreateFallbackWindowSnapshot(CGRect srcRect, NSImage * _Nullable appIcon, NSString * _Nullable title) {
    CGFloat w = MAX(320.0, MIN(960.0, round(srcRect.size.width)));
    CGFloat h = MAX(220.0, MIN(640.0, round(srcRect.size.height)));
    NSImage *img = [[NSImage alloc] initWithSize:NSMakeSize(w, h)];
    [img lockFocus];
    NSRect full = NSMakeRect(0, 0, w, h);
    NSBezierPath *clip = [NSBezierPath bezierPathWithRoundedRect:full xRadius:12.0 yRadius:12.0];
    [clip addClip];
    NSGradient *bg = [[NSGradient alloc] initWithStartingColor:[NSColor colorWithSRGBRed:0.15 green:0.16 blue:0.20 alpha:0.96]
                                                   endingColor:[NSColor colorWithSRGBRed:0.10 green:0.11 blue:0.14 alpha:0.96]];
    [bg drawInRect:full angle:270.0];
    [[NSColor colorWithWhite:1.0 alpha:0.08] setFill];
    NSRectFill(NSMakeRect(0, h - 30.0, w, 30.0));
    if (appIcon) {
        CGFloat isz = MIN(128.0, MIN(w, h) * 0.35);
        [appIcon drawInRect:NSMakeRect((w - isz) * 0.5, (h - isz) * 0.5, isz, isz)
                   fromRect:NSZeroRect
                  operation:NSCompositingOperationSourceOver
                   fraction:0.95];
    }
    if (title.length > 0) {
        NSMutableParagraphStyle *ps = [[NSMutableParagraphStyle alloc] init];
        ps.alignment = NSTextAlignmentCenter;
        ps.lineBreakMode = NSLineBreakByTruncatingTail;
        [title drawInRect:NSMakeRect(48.0, h - 24.0, w - 96.0, 18.0) withAttributes:@{
            NSFontAttributeName: [NSFont systemFontOfSize:13.0 weight:NSFontWeightSemibold],
            NSForegroundColorAttributeName: [NSColor colorWithWhite:1.0 alpha:0.85],
            NSParagraphStyleAttributeName: ps,
        }];
    }
    clip.lineWidth = 1.5;
    [[NSColor colorWithWhite:1.0 alpha:0.22] setStroke];
    [clip stroke];
    [img unlockFocus];
    NSRect r = full;
    CGImageRef cg = [img CGImageForProposedRect:&r context:nil hints:nil];
    return cg ? CGImageRetain(cg) : NULL;
}

- (BOOL)minimizeWindowWithID:(CGWindowID)wid
                         pid:(pid_t)pid
                       title:(nullable NSString *)title
                 fallbackRect:(CGRect)fallbackRect
                   shiftHeld:(BOOL)shiftHeld
                 controlHeld:(BOOL)controlHeld
                  optionHeld:(BOOL)optionHeld
                 commandHeld:(BOOL)commandHeld {
    if (wid == kCGNullWindowID || pid <= 0) return NO;
    if ([self entryForWindowID:wid] != nil) return NO;
    if ([self.inFlightWindowIDs containsObject:@(wid)]) return NO;

    NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
    if (!app || app.isTerminated) return NO;

    // 1. Exact Quartz window bounds & crisp 2x Retina snapshot BEFORE hiding/minimizing
    CGRect srcRectQ = fallbackRect;
    DKWindowBoundsFromCGList(wid, &srcRectQ);
    if (srcRectQ.size.width < 20.0 || srcRectQ.size.height < 20.0) return NO;

    CGImageRef snapshotCG = [DKGenieOverlayController copyWindowSnapshotForWindowID:wid];
    if (!snapshotCG) {
        snapshotCG = DKCreateFallbackWindowSnapshot(srcRectQ, app.icon, title ?: app.localizedName);
    }
    if (!snapshotCG) return NO;

    NSImage *thumbImg = [[NSImage alloc] initWithCGImage:snapshotCG
                                                    size:NSMakeSize(srcRectQ.size.width, srcRectQ.size.height)];

    // 2. 100% Cove-Owned Animation Rule (ALL apps, BOTH single-window AND multi-window, 0% Stock Dock!):
    //    - Single-window app with no already-parked sibling windows: [app hide] (0px on screen, 0 Stock Dock)
    //    - Multi-window app (2+ windows, or sibling window already parked): 1px outer-corner AX parking
    //      (ZERO kAXMinimizedAttribute -> Stock Dock NEVER animates or steals the window, Cove owns 100%
    //      of BOTH minimize and restore Metal Genie/Scale/Suck animations for EVERY window independently!)
    NSSet<NSNumber *> *parkedSet = [self snapshotParkedWindowIDs];
    NSInteger visibleCount = DKCountVisibleStandardWindowsForPID(pid, parkedSet);
    BOOL hasExistingParkedForPID = NO;
    for (DKMinimizedWindowEntry *existing in self.entries) {
        if (existing.ownerPID == pid && existing.hiddenByOffscreenPark) {
            hasExistingParkedForPID = YES;
            break;
        }
    }
    BOOL useAppHide = (visibleCount <= 1 && !hasExistingParkedForPID);
    BOOL useOffscreenPark = !useAppHide;

    DKMinimizedWindowEntry *entry = [[DKMinimizedWindowEntry alloc] init];
    entry.windowID = wid;
    entry.ownerPID = pid;
    entry.bundleIdentifier = app.bundleIdentifier ?: @"";
    entry.appName = app.localizedName ?: @"Window";
    entry.windowTitle = (title.length > 0) ? title : entry.appName;
    entry.originalQuartzRect = srcRectQ;
    entry.thumbnailImage = thumbImg;
    entry.appIcon = app.icon;
    entry.hiddenByAppHide = useAppHide;
    entry.hiddenByOffscreenPark = useOffscreenPark;
    entry.animating = YES;
    [self.entries addObject:entry];
    [self.inFlightWindowIDs addObject:@(wid)];

    // 3. Mark PID as hidden-by-minimize BEFORE hiding so its Dock icon NEVER dims (0ms flash)
    if (useAppHide && [self.delegate respondsToSelector:@selector(windowMinimizeManager:didChangeHiddenByMinimize:forPID:)]) {
        [self.delegate windowMinimizeManager:self didChangeHiddenByMinimize:YES forPID:pid];
    }

    // 4. Add tile to Cove immediately (Dock smoothly opens space via squeezeAnim 0->1!)
    if ([self.delegate respondsToSelector:@selector(windowMinimizeManager:didAddEntry:animated:)]) {
        [self.delegate windowMinimizeManager:self didAddEntry:entry animated:YES];
    }

    // 5. Launch 1:1 reverse-engineered Apple Genie / Scale / Suck GPU animation into Cove!
    DKOrientation orient = [self.delegate respondsToSelector:@selector(windowMinimizeManagerDockOrientation:)]
        ? [self.delegate windowMinimizeManagerDockOrientation:self]
        : DKOrientationBottom;
    DKMinimizeEffect effect = [self.delegate respondsToSelector:@selector(windowMinimizeManagerEffect:)]
        ? [self.delegate windowMinimizeManagerEffect:self]
        : DKMinimizeEffectGenie;
    BOOL minimizeToApp = [self.delegate respondsToSelector:@selector(windowMinimizeManagerMinimizeToApp:)]
        ? [self.delegate windowMinimizeManagerMinimizeToApp:self]
        : NO;
    double durMs = DKResolveMinimizeDurationForEffectMs(effect, shiftHeld, controlHeld, optionHeld, commandHeld);

    __weak typeof(self) weakSelf = self;
    [self.genieOverlay playAnimationWithWindowImage:snapshotCG
                                      srcRectQuartz:srcRectQ
                               dstRectQuartzProvider:^CGRect{
        __strong typeof(weakSelf) s = weakSelf;
        if (!s || ![s.delegate respondsToSelector:@selector(windowMinimizeManager:targetQuartzRectForEntry:)]) {
            return CGRectZero;
        }
        return [s.delegate windowMinimizeManager:s targetQuartzRectForEntry:entry];
    }
                                        orientation:orient
                                             effect:effect
                                         minimizing:YES
                                       fadeOutAtEnd:minimizeToApp
                                         durationMs:durMs
                                       onFirstFrame:^{
        __strong typeof(weakSelf) s = weakSelf;
        if (!s) return;

        BOOL hiddenCleanly = NO;
        if (useAppHide) {
            [s recordHiddenAppRecoveryForPID:pid bundleIdentifier:entry.bundleIdentifier];
            BOOL hid = [app hide];
            if (!hid) {
                AXUIElementRef appEl = AXUIElementCreateApplication(pid);
                AXUIElementSetMessagingTimeout(appEl, 0.12f);
                hid = (AXUIElementSetAttributeValue(appEl, kAXHiddenAttribute, kCFBooleanTrue) == kAXErrorSuccess);
                CFRelease(appEl);
            }
            if (hid || app.isHidden) {
                hiddenCleanly = YES;
            } else {
                [s clearHiddenAppRecoveryForPID:pid];
                // macOS refused hiding the sole remaining visible app on the desktop -> seamlessly
                // promote to 1px outer-corner AX parking so Cove STILL finishes Metal Genie without Stock Dock!
                entry.hiddenByAppHide = NO;
                if ([s.delegate respondsToSelector:@selector(windowMinimizeManager:didChangeHiddenByMinimize:forPID:)]) {
                    [s.delegate windowMinimizeManager:s didChangeHiddenByMinimize:NO forPID:pid];
                }
                CGPoint actualPark = CGPointZero;
                if ([s parkWindowOffscreenWithID:wid pid:pid origRect:srcRectQ outActualParkPoint:&actualPark]) {
                    entry.hiddenByOffscreenPark = YES;
                    entry.parkedQuartzPoint = actualPark;
                    entry.parkedAt = CACurrentMediaTime();
                    [s persistParkedWindowsRecovery];
                    hiddenCleanly = YES;
                }
            }
        } else {
            // Multi-window app: park JUST this window at the 1px outer display bezel & raise its sibling window!
            CGPoint actualPark = CGPointZero;
            if ([s parkWindowOffscreenWithID:wid pid:pid origRect:srcRectQ outActualParkPoint:&actualPark]) {
                entry.hiddenByOffscreenPark = YES;
                entry.parkedQuartzPoint = actualPark;
                entry.parkedAt = CACurrentMediaTime();
                [s persistParkedWindowsRecovery];
                hiddenCleanly = YES;
            }
        }

        if (!hiddenCleanly) {
            // Rare fallback ONLY if a non-movable window rejected both hide and AXPosition:
            // cancel Metal overlay first so Stock Dock and Cove NEVER double-animate!
            [s.genieOverlay cancelAll];
            [s.inFlightWindowIDs removeObject:@(wid)];
            entry.hiddenByAppHide = NO;
            entry.hiddenByOffscreenPark = NO;
            entry.animating = NO;
            if ([s.delegate respondsToSelector:@selector(windowMinimizeManager:didUpdateEntry:)]) {
                [s.delegate windowMinimizeManager:s didUpdateEntry:entry];
            }
            AXUIElementRef axWin = [s copyAXWindowForPID:pid windowID:wid expectedBounds:srcRectQ];
            if (axWin) {
                AXUIElementSetAttributeValue(axWin, kAXMinimizedAttribute, kCFBooleanTrue);
                CFRelease(axWin);
            }
        }
    }
                                         onProgress:^(float progress) {
        __strong typeof(weakSelf) s = weakSelf;
        if (s && [s.delegate respondsToSelector:@selector(windowMinimizeManager:didUpdateAnimationProgress:forWindowID:)]) {
            [s.delegate windowMinimizeManager:s didUpdateAnimationProgress:progress forWindowID:wid];
        }
    }
                                         completion:^{
        __strong typeof(weakSelf) s = weakSelf;
        if (!s) return;
        [s.inFlightWindowIDs removeObject:@(wid)];
        entry.animating = NO;
        if ([s.delegate respondsToSelector:@selector(windowMinimizeManager:didUpdateEntry:)]) {
            [s.delegate windowMinimizeManager:s didUpdateEntry:entry];
        }
    }];

    CGImageRelease(snapshotCG);
    return YES;
}

#pragma mark - Un-Minimize Flow (Reverse 1:1 Genie Out Of Cove)

- (BOOL)restoreMinimizedWindowWithID:(CGWindowID)windowID
                           shiftHeld:(BOOL)shiftHeld
                         controlHeld:(BOOL)controlHeld {
    DKMinimizedWindowEntry *entry = [self entryForWindowID:windowID];
    if (!entry) return NO;
    if ([self.inFlightWindowIDs containsObject:@(windowID)]) return NO;

    NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:entry.ownerPID];
    if (!app || app.isTerminated) {
        [self removeEntryLocally:entry animated:YES];
        return NO;
    }

    // Strict Single-Owner Restore Rule:
    // Both [app hide] and 1px outer-corner AX parked windows are 100% owned by Cove ->
    // Cove plays the exact 1:1 Reverse Metal Genie / Scale / Suck animation out of the Dock!
    BOOL coveOwnsRestore = (entry.hiddenByAppHide || entry.hiddenByOffscreenPark);
    if (coveOwnsRestore) {
        AXUIElementRef checkWin = [self copyAXWindowForPID:entry.ownerPID windowID:entry.windowID expectedBounds:CGRectZero timeout:0.06f];
        if (checkWin) {
            if (DKAXCopyBool(checkWin, kAXMinimizedAttribute)) {
                entry.hiddenByAppHide = NO;
                entry.hiddenByOffscreenPark = NO;
                [self markWindowID:entry.windowID parked:NO];
                os_unfair_lock_lock(&_recoveryLock);
                [self.pendingRecoveryByWID removeObjectForKey:@(entry.windowID)];
                [self.restoreRetryCountByWID removeObjectForKey:@(entry.windowID)];
                os_unfair_lock_unlock(&_recoveryLock);
                [self persistParkedWindowsRecovery];
                coveOwnsRestore = NO;
            }
            CFRelease(checkWin);
        }
    }

    // Retain recovery metadata until revealRealWindowForEntry:app: confirms restoration
    // so a crash during the reverse animation NEVER discards recovery coordinates.
    if (entry.hiddenByOffscreenPark) {
        [self recordPendingRecoveryForWindowID:entry.windowID
                                           pid:entry.ownerPID
                              bundleIdentifier:entry.bundleIdentifier
                                  originalRect:entry.originalQuartzRect
                                   parkedPoint:entry.parkedQuartzPoint
                                       retries:0];
        [self persistParkedWindowsRecovery];
    }

    CGRect tileRectQ = [self.delegate respondsToSelector:@selector(windowMinimizeManager:targetQuartzRectForEntry:)]
        ? [self.delegate windowMinimizeManager:self targetQuartzRectForEntry:entry]
        : CGRectZero;

    CGImageRef imgCG = NULL;
    if (coveOwnsRestore && entry.thumbnailImage) {
        NSRect r = NSMakeRect(0, 0, entry.originalQuartzRect.size.width, entry.originalQuartzRect.size.height);
        CGImageRef tmp = [entry.thumbnailImage CGImageForProposedRect:&r context:nil hints:nil];
        if (tmp) imgCG = CGImageRetain(tmp);
    }

    // Remove tile smoothly as window restores (keep recovery persisted until verified!)
    [self.entries removeObject:entry];
    if (!entry.hiddenByOffscreenPark && !entry.hiddenByAppHide) {
        [self persistParkedWindowsRecovery];
    }
    if ([self.delegate respondsToSelector:@selector(windowMinimizeManager:didRemoveEntryWithWindowID:animated:)]) {
        [self.delegate windowMinimizeManager:self didRemoveEntryWithWindowID:entry.windowID animated:YES];
    }

    if (!coveOwnsRestore || !imgCG || tileRectQ.size.width < 2.0 || entry.originalQuartzRect.size.width < 20.0) {
        if (imgCG) CGImageRelease(imgCG);
        [self revealRealWindowForEntry:entry app:app];
        return YES;
    }

    [self.inFlightWindowIDs addObject:@(windowID)];

    DKOrientation orient = [self.delegate respondsToSelector:@selector(windowMinimizeManagerDockOrientation:)]
        ? [self.delegate windowMinimizeManagerDockOrientation:self]
        : DKOrientationBottom;
    DKMinimizeEffect effect = [self.delegate respondsToSelector:@selector(windowMinimizeManagerEffect:)]
        ? [self.delegate windowMinimizeManagerEffect:self]
        : DKMinimizeEffectGenie;
    BOOL minimizeToApp = [self.delegate respondsToSelector:@selector(windowMinimizeManagerMinimizeToApp:)]
        ? [self.delegate windowMinimizeManagerMinimizeToApp:self]
        : NO;
    double durMs = DKResolveMinimizeDurationForEffectMs(effect, shiftHeld, controlHeld, NO, NO);

    __weak typeof(self) weakSelf = self;
    [self.genieOverlay playAnimationWithWindowImage:imgCG
                                      srcRectQuartz:entry.originalQuartzRect
                               dstRectQuartzProvider:^CGRect{
        return tileRectQ;
    }
                                        orientation:orient
                                             effect:effect
                                         minimizing:NO
                                       fadeOutAtEnd:minimizeToApp
                                         durationMs:durMs
                                       onFirstFrame:nil
                                         onProgress:nil
                                         completion:^{
        __strong typeof(weakSelf) s = weakSelf;
        if (!s) return;
        [s.inFlightWindowIDs removeObject:@(windowID)];
        [s revealRealWindowForEntry:entry app:app];
    }];

    CGImageRelease(imgCG);
    return YES;
}

- (void)revealRealWindowForEntry:(DKMinimizedWindowEntry *)entry app:(NSRunningApplication *)app {
    if (entry.hiddenByAppHide && entry.ownerPID > 0 &&
        [self.delegate respondsToSelector:@selector(windowMinimizeManager:didChangeHiddenByMinimize:forPID:)]) {
        [self.delegate windowMinimizeManager:self didChangeHiddenByMinimize:NO forPID:entry.ownerPID];
    }
    if (!app || app.isTerminated) {
        if (entry.hiddenByOffscreenPark) {
            [self markWindowID:entry.windowID parked:NO];
            os_unfair_lock_lock(&_recoveryLock);
            [self.pendingRecoveryByWID removeObjectForKey:@(entry.windowID)];
            [self.restoreRetryCountByWID removeObjectForKey:@(entry.windowID)];
            os_unfair_lock_unlock(&_recoveryLock);
            [self persistParkedWindowsRecovery];
        } else if (entry.hiddenByAppHide) {
            [self clearHiddenAppRecoveryForPID:entry.ownerPID];
        }
        return;
    }
    if (entry.hiddenByAppHide) {
        BOOL bundleMatches = (entry.bundleIdentifier.length == 0 ||
                              app.bundleIdentifier.length == 0 ||
                              [app.bundleIdentifier isEqualToString:entry.bundleIdentifier]);
        BOOL cleared = (!bundleMatches || !app.isHidden);
        if (!cleared) {
            cleared = [app unhide];
        }
        if (cleared) {
            [self clearHiddenAppRecoveryForPID:entry.ownerPID];
        }
    } else if (entry.hiddenByOffscreenPark) {
        NSArray<NSValue *> *screens = DKCurrentQuartzScreens();
        BOOL gone = NO;
        BOOL restored = [self restoreParkedWindowVerifiedWithPID:entry.ownerPID
                                                        windowID:entry.windowID
                                                bundleIdentifier:entry.bundleIdentifier
                                                    originalRect:entry.originalQuartzRect
                                                     parkedPoint:entry.parkedQuartzPoint
                                                         screens:screens
                                               outConclusiveGone:&gone];
        if (restored || gone) {
            [self markWindowID:entry.windowID parked:NO];
            os_unfair_lock_lock(&_recoveryLock);
            [self.pendingRecoveryByWID removeObjectForKey:@(entry.windowID)];
            [self.restoreRetryCountByWID removeObjectForKey:@(entry.windowID)];
            os_unfair_lock_unlock(&_recoveryLock);
            [self persistParkedWindowsRecovery];
        } else {
            // Preserve recovery record and retry with bounded exponential backoff
            os_unfair_lock_lock(&_recoveryLock);
            NSInteger retries = [self.restoreRetryCountByWID[@(entry.windowID)] integerValue] + 1;
            self.restoreRetryCountByWID[@(entry.windowID)] = @(retries);
            os_unfair_lock_unlock(&_recoveryLock);
            [self recordPendingRecoveryForWindowID:entry.windowID
                                               pid:entry.ownerPID
                                  bundleIdentifier:entry.bundleIdentifier
                                      originalRect:entry.originalQuartzRect
                                       parkedPoint:entry.parkedQuartzPoint
                                           retries:retries];
            [self persistParkedWindowsRecovery];
            if (retries < kDKMaxRestoreRetries && self.running) {
                int64_t delayMs = (int64_t)(300 * (1 << MIN(retries - 1, 4)));
                __weak typeof(self) weakSelf = self;
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, delayMs * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
                    __strong typeof(weakSelf) s = weakSelf;
                    if (!s || !s.running) return;
                    NSRunningApplication *retryApp = [NSRunningApplication runningApplicationWithProcessIdentifier:entry.ownerPID];
                    [s revealRealWindowForEntry:entry app:retryApp];
                });
            }
            return;
        }
    } else {
        AXUIElementRef axWin = [self copyAXWindowForPID:entry.ownerPID windowID:entry.windowID expectedBounds:entry.originalQuartzRect];
        if (axWin) {
            AXUIElementSetAttributeValue(axWin, kAXMinimizedAttribute, kCFBooleanFalse);
            AXUIElementPerformAction(axWin, kAXRaiseAction);
            CFRelease(axWin);
        }
    }
    [app activateWithOptions:0];
    if (entry.hiddenByAppHide) {
        AXUIElementRef axWin = [self copyAXWindowForPID:entry.ownerPID windowID:entry.windowID expectedBounds:entry.originalQuartzRect];
        if (axWin) {
            AXUIElementPerformAction(axWin, kAXRaiseAction);
            CFRelease(axWin);
        }
    }
}

- (BOOL)restoreAllMinimizedWindowsForPID:(pid_t)pid
                               shiftHeld:(BOOL)shiftHeld
                             controlHeld:(BOOL)controlHeld {
    NSArray<DKMinimizedWindowEntry *> *matches = [self entriesForPID:pid];
    if (matches.count == 0) return NO;
    BOOL any = NO;
    for (DKMinimizedWindowEntry *e in matches) {
        if ([self restoreMinimizedWindowWithID:e.windowID shiftHeld:shiftHeld controlHeld:controlHeld]) {
            any = YES;
        }
    }
    return any;
}

#pragma mark - Workspace & External AXMinimized Sync

- (void)workspaceDidUnhideApp:(NSNotification *)note {
    NSRunningApplication *app = note.userInfo[NSWorkspaceApplicationKey];
    if (!app) return;
    pid_t pid = app.processIdentifier;
    [self clearHiddenAppRecoveryForPID:pid];
    if ([self.delegate respondsToSelector:@selector(windowMinimizeManager:didChangeHiddenByMinimize:forPID:)]) {
        [self.delegate windowMinimizeManager:self didChangeHiddenByMinimize:NO forPID:pid];
    }
    for (DKMinimizedWindowEntry *e in [self.entries copy]) {
        if (e.ownerPID == pid && e.hiddenByAppHide) {
            [self removeEntryLocally:e animated:YES];
        }
    }
}

- (void)prefetchMinimizeButtonsForPIDOnQueue:(pid_t)pid {
    if (pid <= 0 || pid == NSProcessInfo.processInfo.processIdentifier || !AXIsProcessTrusted()) return;
    AXUIElementRef appEl = AXUIElementCreateApplication(pid);
    AXUIElementSetMessagingTimeout(appEl, 0.14f);
    CFTypeRef winsVal = NULL;
    if (AXUIElementCopyAttributeValue(appEl, kAXWindowsAttribute, &winsVal) == kAXErrorSuccess && winsVal) {
        if (CFGetTypeID(winsVal) == CFArrayGetTypeID()) {
            CFArrayRef arr = (CFArrayRef)winsVal;
            CFIndex n = MIN(CFArrayGetCount(arr), (CFIndex)12);
            NSSet<NSNumber *> *parked = [self snapshotParkedWindowIDs];
            for (CFIndex i = 0; i < n; ++i) {
                AXUIElementRef w = (AXUIElementRef)CFArrayGetValueAtIndex(arr, i);
                CGWindowID wid = DKWindowIDFromAXWindow(w);
                if (wid == kCGNullWindowID || [parked containsObject:@(wid)]) continue;
                CGRect wb = CGRectZero;
                if (!DKWindowBoundsFromCGList(wid, &wb) && !DKAXCopyRect(w, &wb)) continue;
                DKCachedMinButtonInfo *info = [[DKCachedMinButtonInfo alloc] init];
                info.windowID = wid;
                info.ownerPID = pid;
                info.windowBounds = wb;
                info.fullScreen = DKAXCopyBool(w, CFSTR("AXFullScreen"));
                info.minimized = DKAXCopyBool(w, kAXMinimizedAttribute);
                info.title = DKAXCopyString(w, kAXTitleAttribute);
                info.cachedAt = CACurrentMediaTime();
                AXUIElementRef minBtn = DKAXCopyMinimizeButtonForWindow(w);
                if (minBtn) {
                    CGRect br = CGRectZero;
                    if (DKAXCopyBoolDefault(minBtn, kAXEnabledAttribute, YES) &&
                        DKAXCopyRectMinSize(minBtn, &br, 6.0)) {
                        info.buttonRect = br;
                        info.enabled = YES;
                    }
                    CFRelease(minBtn);
                }
                os_unfair_lock_lock(&_cacheLock);
                if (self.buttonCacheByWID.count > 48) {
                    [self.buttonCacheByWID removeAllObjects];
                }
                self.buttonCacheByWID[@(wid)] = info;
                os_unfair_lock_unlock(&_cacheLock);
            }
        }
        CFRelease(winsVal);
    }
    CFRelease(appEl);
}

- (void)workspaceDidActivateApp:(NSNotification *)note {
    NSRunningApplication *app = note.userInfo[NSWorkspaceApplicationKey];
    if (!app || app.isTerminated || DKIsProtectedSystemProcess(app)) return;
    pid_t pid = app.processIdentifier;
    if (pid <= 0 || pid == NSProcessInfo.processInfo.processIdentifier) return;
    __weak typeof(self) weakSelf = self;
    dispatch_async(self.syncQueue, ^{
        __strong typeof(weakSelf) s = weakSelf;
        if (!s || !s.running) return;
        [s prefetchMinimizeButtonsForPIDOnQueue:pid];
    });
}

- (void)workspaceDidTerminateApp:(NSNotification *)note {
    NSRunningApplication *app = note.userInfo[NSWorkspaceApplicationKey];
    if (!app) return;
    pid_t pid = app.processIdentifier;
    os_unfair_lock_lock(&_recoveryLock);
    [self.hiddenAppsRecoveryByPID removeObjectForKey:@(pid)];
    for (NSNumber *widKey in [self.pendingRecoveryByWID.allKeys copy]) {
        NSDictionary *rec = self.pendingRecoveryByWID[widKey];
        if ((pid_t)[rec[@"pid"] intValue] == pid) {
            [self.pendingRecoveryByWID removeObjectForKey:widKey];
            [self.restoreRetryCountByWID removeObjectForKey:widKey];
        }
    }
    os_unfair_lock_unlock(&_recoveryLock);
    [self persistParkedWindowsRecovery];
    if ([self.delegate respondsToSelector:@selector(windowMinimizeManager:didChangeHiddenByMinimize:forPID:)]) {
        [self.delegate windowMinimizeManager:self didChangeHiddenByMinimize:NO forPID:pid];
    }
    for (DKMinimizedWindowEntry *e in [self.entries copy]) {
        if (e.ownerPID == pid) {
            [self removeEntryLocally:e animated:YES];
        }
    }
}

- (void)removeEntryLocally:(DKMinimizedWindowEntry *)entry animated:(BOOL)animated {
    CGWindowID wid = entry.windowID;
    BOOL wasParked = entry.hiddenByOffscreenPark;
    [self.entries removeObject:entry];
    if (wasParked) {
        [self markWindowID:wid parked:NO];
        os_unfair_lock_lock(&_recoveryLock);
        [self.pendingRecoveryByWID removeObjectForKey:@(wid)];
        [self.restoreRetryCountByWID removeObjectForKey:@(wid)];
        os_unfair_lock_unlock(&_recoveryLock);
        [self persistParkedWindowsRecovery];
    }
    if ([self.delegate respondsToSelector:@selector(windowMinimizeManager:didRemoveEntryWithWindowID:animated:)]) {
        [self.delegate windowMinimizeManager:self didRemoveEntryWithWindowID:wid animated:animated];
    }
}

- (void)syncExternalMinimizedWindowsOnQueue {
    if (!AXIsProcessTrusted()) return;
    pid_t selfPID = NSProcessInfo.processInfo.processIdentifier;

    // 1. Cache visible window rects & discover PIDs that actually own Layer-0 windows
    //    (prevents issuing AX IPC timeouts to dozens of windowless background Accessory daemons).
    NSMutableSet<NSNumber *> *windowedPIDs = [NSMutableSet set];
    NSMutableDictionary<NSNumber *, NSValue *> *liveLayer0BoundsByWID = [NSMutableDictionary dictionary];
    CFArrayRef allWins = CGWindowListCopyWindowInfo(kCGWindowListOptionAll, kCGNullWindowID);
    if (allWins) {
        NSArray<NSDictionary *> *wins = (__bridge NSArray<NSDictionary *> *)allWins;
        for (NSDictionary *w in wins) {
            if ([w[(id)kCGWindowLayer] integerValue] != 0) continue;
            CGRect b = CGRectZero;
            if (!w[(id)kCGWindowBounds] ||
                !CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)w[(id)kCGWindowBounds], &b)) {
                continue;
            }
            if (b.size.width < 100.0 || b.size.height < 80.0) continue;
            CGWindowID wid = [w[(id)kCGWindowNumber] unsignedIntValue];
            if (wid != kCGNullWindowID) {
                liveLayer0BoundsByWID[@(wid)] = [NSValue valueWithRect:NSRectFromCGRect(b)];
            }
            pid_t ownerPID = (pid_t)[w[(id)kCGWindowOwnerPID] intValue];
            if (ownerPID > 0 && ownerPID != selfPID) {
                [windowedPIDs addObject:@(ownerPID)];
            }
            if ([w[(id)kCGWindowIsOnscreen] boolValue] && wid != kCGNullWindowID) {
                self.recentBoundsByWID[@(wid)] = [NSValue valueWithRect:NSRectFromCGRect(b)];
            }
        }
        CFRelease(allWins);
    }

    // 2. Discover all currently AXMinimized windows across regular + windowed CoreServices apps,
    //    AND keep yellow-button RAM cache warm for ALL visible windows of multi-window apps!
    NSSet<NSNumber *> *parked = [self snapshotParkedWindowIDs];
    NSMutableDictionary<NSNumber *, NSDictionary *> *axMinMap = [NSMutableDictionary dictionary];
    for (NSRunningApplication *app in NSWorkspace.sharedWorkspace.runningApplications) {
        if (app.isTerminated || DKIsProtectedSystemProcess(app)) continue;
        if (app.activationPolicy == NSApplicationActivationPolicyProhibited) continue;
        pid_t pid = app.processIdentifier;
        if (pid == selfPID) continue;
        if (app.activationPolicy != NSApplicationActivationPolicyRegular &&
            ![windowedPIDs containsObject:@(pid)]) {
            continue;
        }

        AXUIElementRef appEl = AXUIElementCreateApplication(pid);
        AXUIElementSetMessagingTimeout(appEl, 0.12f);
        CFTypeRef winsVal = NULL;
        if (AXUIElementCopyAttributeValue(appEl, kAXWindowsAttribute, &winsVal) == kAXErrorSuccess && winsVal) {
            if (CFGetTypeID(winsVal) == CFArrayGetTypeID()) {
                CFArrayRef arr = (CFArrayRef)winsVal;
                CFIndex n = MIN(CFArrayGetCount(arr), (CFIndex)16);
                for (CFIndex i = 0; i < n; ++i) {
                    AXUIElementRef w = (AXUIElementRef)CFArrayGetValueAtIndex(arr, i);
                    CGWindowID wid = DKWindowIDFromAXWindow(w);
                    if (wid == kCGNullWindowID) continue;
                    BOOL isMin = DKAXCopyBool(w, kAXMinimizedAttribute);
                    if (isMin) {
                        NSString *title = DKAXCopyString(w, kAXTitleAttribute) ?: (app.localizedName ?: @"Window");
                        CGRect rect = CGRectZero;
                        if (!DKAXCopyRect(w, &rect) && self.recentBoundsByWID[@(wid)]) {
                            rect = NSRectToCGRect(self.recentBoundsByWID[@(wid)].rectValue);
                        }
                        axMinMap[@(wid)] = @{
                            @"wid": @(wid),
                            @"pid": @(pid),
                            @"bid": app.bundleIdentifier ?: @"",
                            @"appName": app.localizedName ?: @"App",
                            @"title": title,
                            @"rect": [NSValue valueWithRect:NSRectFromCGRect(rect)],
                        };
                    } else if (![parked containsObject:@(wid)] && liveLayer0BoundsByWID[@(wid)] != nil) {
                        // Refresh yellow minimize button cache for every visible window (especially 2nd/3rd windows!)
                        CGRect wb = NSRectToCGRect(liveLayer0BoundsByWID[@(wid)].rectValue);
                        os_unfair_lock_lock(&_cacheLock);
                        DKCachedMinButtonInfo *ex = self.buttonCacheByWID[@(wid)];
                        BOOL fresh = (ex != nil &&
                                      (CACurrentMediaTime() - ex.cachedAt) < 12.0 &&
                                      fabs(ex.windowBounds.origin.x - wb.origin.x) <= 2.0 &&
                                      fabs(ex.windowBounds.origin.y - wb.origin.y) <= 2.0 &&
                                      fabs(ex.windowBounds.size.width - wb.size.width) <= 2.0);
                        os_unfair_lock_unlock(&_cacheLock);
                        if (!fresh) {
                            DKCachedMinButtonInfo *info = [[DKCachedMinButtonInfo alloc] init];
                            info.windowID = wid;
                            info.ownerPID = pid;
                            info.windowBounds = wb;
                            info.fullScreen = DKAXCopyBool(w, CFSTR("AXFullScreen"));
                            info.minimized = NO;
                            info.title = DKAXCopyString(w, kAXTitleAttribute);
                            info.cachedAt = CACurrentMediaTime();
                            AXUIElementRef minBtn = DKAXCopyMinimizeButtonForWindow(w);
                            if (minBtn) {
                                CGRect br = CGRectZero;
                                if (DKAXCopyBoolDefault(minBtn, kAXEnabledAttribute, YES) &&
                                    DKAXCopyRectMinSize(minBtn, &br, 6.0)) {
                                    info.buttonRect = br;
                                    info.enabled = YES;
                                }
                                CFRelease(minBtn);
                            }
                            os_unfair_lock_lock(&_cacheLock);
                            if (self.buttonCacheByWID.count > 64) {
                                [self.buttonCacheByWID removeAllObjects];
                            }
                            self.buttonCacheByWID[@(wid)] = info;
                            os_unfair_lock_unlock(&_cacheLock);
                        }
                    }
                }
            }
            CFRelease(winsVal);
        }
        CFRelease(appEl);
    }

    NSDictionary<NSNumber *, NSDictionary *> *snapshot = [axMinMap copy];
    NSDictionary<NSNumber *, NSValue *> *boundsSnap = [liveLayer0BoundsByWID copy];
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) s = weakSelf;
        if (!s || !s.running) return;
        [s reconcileExternalMinimizedSnapshotOnMain:snapshot liveBoundsByWID:boundsSnap];
    });
}

- (void)reconcileExternalMinimizedSnapshotOnMain:(NSDictionary<NSNumber *, NSDictionary *> *)axMinMap
                                 liveBoundsByWID:(NSDictionary<NSNumber *, NSValue *> *)liveBoundsByWID {
    NSArray<NSValue *> *screens = DKCurrentQuartzScreens();
    CFTimeInterval now = CACurrentMediaTime();

    // Remove entries that are closed, restored on-screen, or no longer AXMinimized
    for (DKMinimizedWindowEntry *e in [self.entries copy]) {
        if (e.hiddenByAppHide || e.animating) continue;
        if (e.hiddenByOffscreenPark) {
            if ((now - e.parkedAt) < 1.2) continue;
            NSValue *bv = liveBoundsByWID[@(e.windowID)];
            if (!bv) {
                CGRect directB = CGRectZero;
                NSRunningApplication *owner = [NSRunningApplication runningApplicationWithProcessIdentifier:e.ownerPID];
                if (owner && !owner.isTerminated && DKWindowBoundsFromCGList(e.windowID, &directB)) {
                    // Window still exists in WindowServer (transient CGWindowListOptionAll omission)
                    if (!DKIsRectOffscreenParked(directB, screens)) {
                        [self removeEntryLocally:e animated:YES];
                    }
                    continue;
                }
                // Window was closed or app quit while parked
                [self removeEntryLocally:e animated:YES];
                continue;
            }
            CGRect curB = NSRectToCGRect(bv.rectValue);
            if (!DKIsRectOffscreenParked(curB, screens)) {
                // Window was moved back onto screen externally (e.g. Bring All to Front)
                [self removeEntryLocally:e animated:YES];
            }
            continue;
        }
        if (axMinMap[@(e.windowID)] == nil) {
            [self removeEntryLocally:e animated:YES];
        }
    }

    // Add newly discovered externally-minimized windows
    for (NSNumber *widNum in axMinMap) {
        CGWindowID wid = (CGWindowID)widNum.unsignedIntValue;
        if ([self entryForWindowID:wid] != nil) continue;

        NSDictionary *info = axMinMap[widNum];
        pid_t pid = (pid_t)[info[@"pid"] intValue];
        NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];

        CGImageRef snapCG = [DKGenieOverlayController copyWindowSnapshotForWindowID:wid];
        NSImage *thumb = nil;
        if (snapCG) {
            thumb = [[NSImage alloc] initWithCGImage:snapCG
                                                size:NSMakeSize(CGImageGetWidth(snapCG) * 0.5, CGImageGetHeight(snapCG) * 0.5)];
            CGImageRelease(snapCG);
        }

        DKMinimizedWindowEntry *entry = [[DKMinimizedWindowEntry alloc] init];
        entry.windowID = wid;
        entry.ownerPID = pid;
        entry.bundleIdentifier = info[@"bid"] ?: @"";
        entry.appName = info[@"appName"] ?: @"App";
        entry.windowTitle = info[@"title"] ?: entry.appName;
        entry.originalQuartzRect = NSRectToCGRect([info[@"rect"] rectValue]);
        entry.thumbnailImage = thumb;
        entry.appIcon = app.icon;
        entry.hiddenByAppHide = NO;
        entry.animating = NO;
        [self.entries addObject:entry];

        if ([self.delegate respondsToSelector:@selector(windowMinimizeManager:didAddEntry:animated:)]) {
            [self.delegate windowMinimizeManager:self didAddEntry:entry animated:YES];
        }
    }
}

#pragma mark - Queries

- (NSArray<DKMinimizedWindowEntry *> *)entriesForPID:(pid_t)pid {
    if (pid <= 0) return @[];
    NSMutableArray<DKMinimizedWindowEntry *> *out = [NSMutableArray array];
    for (DKMinimizedWindowEntry *e in self.entries) {
        if (e.ownerPID == pid) [out addObject:e];
    }
    return out;
}

- (nullable DKMinimizedWindowEntry *)entryForWindowID:(CGWindowID)windowID {
    for (DKMinimizedWindowEntry *e in self.entries) {
        if (e.windowID == windowID) return e;
    }
    return nil;
}

- (BOOL)hasVisibleUnminimizedWindowForPID:(pid_t)pid {
    if (pid <= 0) return NO;
    NSSet<NSNumber *> *parked = [self snapshotParkedWindowIDs];
    return DKCountVisibleStandardWindowsForPIDLimit(pid, parked, 1) > 0;
}

@end
