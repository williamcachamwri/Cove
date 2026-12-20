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

static NSInteger DKCountVisibleStandardWindowsForPID(pid_t pid) {
    if (pid <= 0) return 0;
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
            if (wid != kCGNullWindowID) {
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
    AXUIElementRef appEl = AXUIElementCreateApplication(pid);
    AXUIElementSetMessagingTimeout(appEl, 0.12f);
    CFTypeRef winsVal = NULL;
    NSInteger axCount = -1;
    if (AXUIElementCopyAttributeValue(appEl, kAXWindowsAttribute, &winsVal) == kAXErrorSuccess && winsVal) {
        if (CFGetTypeID(winsVal) == CFArrayGetTypeID()) {
            axCount = 0;
            CFArrayRef arr = (CFArrayRef)winsVal;
            CFIndex n = CFArrayGetCount(arr);
            for (CFIndex i = 0; i < n; ++i) {
                AXUIElementRef w = (AXUIElementRef)CFArrayGetValueAtIndex(arr, i);
                if (DKAXCopyBool(w, kAXMinimizedAttribute)) continue;
                NSString *subrole = DKAXCopyString(w, kAXSubroleAttribute);
                if (subrole.length > 0 &&
                    ![subrole isEqualToString:@"AXStandardWindow"] &&
                    ![subrole isEqualToString:@"AXDialog"]) {
                    continue;
                }
                CGWindowID wid = DKWindowIDFromAXWindow(w);
                if (wid != kCGNullWindowID && [onScreenWIDs containsObject:@(wid)]) {
                    axCount++;
                }
            }
        }
        CFRelease(winsVal);
    }
    CFRelease(appEl);

    if (axCount >= 0) {
        return axCount;
    }
    return (NSInteger)onScreenWIDs.count;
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
    CFMachPortRef _eventTap;
    CFRunLoopRef _tapRunLoop;
    CFTimeInterval _swallowMouseUpUntil;
    CFTimeInterval _lastHoverProbeTime;
}
@property (nonatomic, assign, readwrite, getter=isRunning) BOOL running;
@property (nonatomic, strong) DKGenieOverlayController *genieOverlay;
@property (nonatomic, strong) NSMutableArray<DKMinimizedWindowEntry *> *entries;
@property (nonatomic, strong) NSMutableSet<NSNumber *> *inFlightWindowIDs;
@property (nonatomic, strong) NSMutableDictionary<NSNumber *, DKCachedMinButtonInfo *> *buttonCacheByWID;
@property (nonatomic, strong) NSMutableDictionary<NSNumber *, NSValue *> *recentBoundsByWID;
@property (nonatomic, strong) NSThread *tapThread;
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
        _buttonCacheByWID = [NSMutableDictionary dictionary];
        _recentBoundsByWID = [NSMutableDictionary dictionary];
        _syncQueue = dispatch_queue_create("com.william.cove.minimize-sync", DISPATCH_QUEUE_SERIAL);
        _tapLock = OS_UNFAIR_LOCK_INIT;
        _cacheLock = OS_UNFAIR_LOCK_INIT;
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
    } else {
        // Prompt macOS to add DockClone to System Settings -> Privacy & Security -> Accessibility
        // so the user can toggle it ON once; our watcher auto-starts the tap without restart!
        [self promptForAccessibilityIfNeeded];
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

    [self stopEventTapThread];
    [self.genieOverlay cancelAll];

    // Safety guarantee: unhide any apps hidden solely for DockClone's Genie minimize
    // so quitting DockClone NEVER leaves a user's window hidden!
    for (DKMinimizedWindowEntry *entry in [self.entries copy]) {
        if (entry.hiddenByAppHide && entry.ownerPID > 0) {
            if ([self.delegate respondsToSelector:@selector(windowMinimizeManager:didChangeHiddenByMinimize:forPID:)]) {
                [self.delegate windowMinimizeManager:self didChangeHiddenByMinimize:NO forPID:entry.ownerPID];
            }
            NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:entry.ownerPID];
            if (app && !app.isTerminated && app.isHidden) {
                [app unhide];
            }
        }
    }
    [self.entries removeAllObjects];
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
        CGEventMask mask = CGEventMaskBit(kCGEventLeftMouseDown) |
                           CGEventMaskBit(kCGEventLeftMouseUp) |
                           CGEventMaskBit(kCGEventMouseMoved) |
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

    AXUIElementRef appEl = AXUIElementCreateApplication(pid);
    AXUIElementSetMessagingTimeout(appEl, 0.035f);
    AXUIElementRef winEl = NULL;
    CFTypeRef val = NULL;

    // Fallback chain catches Finder, System Settings, Messages, and CoreServices AXDialog windows
    if (AXUIElementCopyAttributeValue(appEl, kAXFocusedWindowAttribute, &val) == kAXErrorSuccess && val) {
        winEl = (AXUIElementRef)val;
    } else if (AXUIElementCopyAttributeValue(appEl, kAXMainWindowAttribute, &val) == kAXErrorSuccess && val) {
        winEl = (AXUIElementRef)val;
    } else if (AXUIElementCopyAttributeValue(appEl, kAXWindowsAttribute, &val) == kAXErrorSuccess && val) {
        if (CFGetTypeID(val) == CFArrayGetTypeID()) {
            CFArrayRef arr = (CFArrayRef)val;
            CFIndex n = MIN(CFArrayGetCount(arr), (CFIndex)12);
            for (CFIndex i = 0; i < n; ++i) {
                AXUIElementRef cand = (AXUIElementRef)CFArrayGetValueAtIndex(arr, i);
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

- (BOOL)lookupTopLayer0WindowAtPoint:(CGPoint)pt
                              outPID:(pid_t *)outPID
                              outWID:(CGWindowID *)outWID
                           outBounds:(CGRect *)outBounds {
    pid_t selfPID = NSProcessInfo.processInfo.processIdentifier;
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
                break;
            }
            if (layer == 0) {
                if (b.size.width >= 100.0 && b.size.height >= 60.0) {
                    topPID = ownerPID;
                    topWID = (CGWindowID)[w[(id)kCGWindowNumber] unsignedIntValue];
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

    // Fast reject if click is outside top 88pt titlebar/Liquid Glass toolbar zone (0.01ms)
    if (pt.y < topBounds.origin.y - 4.0 || pt.y > topBounds.origin.y + 88.0) {
        return NO;
    }

    BOOL matchedMinimize = NO;
    BOOL cacheDecided = NO;
    NSString *title = nil;
    pid_t resolvedPID = topPID;
    CGWindowID resolvedWID = topWID;
    CGRect resolvedBounds = topBounds;

    // 1b. Zero-IPC RAM cache hit-test (< 0.001ms inside HID EventTap -> ZERO WindowServer timeout race!).
    os_unfair_lock_lock(&_cacheLock);
    DKCachedMinButtonInfo *cached = self.buttonCacheByWID[@(topWID)];
    if (cached &&
        (CACurrentMediaTime() - cached.cachedAt) < 4.5 &&
        fabs(cached.windowBounds.origin.x - topBounds.origin.x) <= 4.0 &&
        fabs(cached.windowBounds.origin.y - topBounds.origin.y) <= 4.0 &&
        fabs(cached.windowBounds.size.width - topBounds.size.width) <= 6.0) {
        if (cached.enabled && !cached.fullScreen && !cached.minimized && !CGRectIsEmpty(cached.buttonRect)) {
            if (CGRectContainsPoint(CGRectInset(cached.buttonRect, -5.0, -5.0), pt)) {
                matchedMinimize = YES;
                title = cached.title;
            }
            if (clickState != 2) {
                cacheDecided = YES;
            }
        }
    }
    os_unfair_lock_unlock(&_cacheLock);

    // 2. Cold cache miss ONLY within the left 150pt traffic-light band (or titlebar double-click),
    //    capped at 30ms AX timeout so WindowServer NEVER times out our HID tap and leaks the click to Stock Dock!
    BOOL inTrafficZone = (pt.x >= topBounds.origin.x - 4.0 && pt.x <= topBounds.origin.x + 150.0);
    BOOL isTitleDoubleClick = (clickState == 2 &&
                               pt.y <= topBounds.origin.y + 42.0 &&
                               pt.x >= topBounds.origin.x + 74.0 &&
                               DKShouldDoubleClickTitlebarMinimize());
    if (!matchedMinimize && !cacheDecided && inTrafficZone) {
        AXUIElementRef winEl = [self copyAXWindowForPID:topPID windowID:topWID expectedBounds:topBounds timeout:0.030f];
        if (winEl) {
            BOOL isFullScreen = DKAXCopyBool(winEl, CFSTR("AXFullScreen"));
            BOOL isMinimized = DKAXCopyBool(winEl, kAXMinimizedAttribute);
            if (!isFullScreen && !isMinimized) {
                AXUIElementRef minBtn = DKAXCopyMinimizeButtonForWindow(winEl);
                if (minBtn) {
                    CGRect btnRect = CGRectZero;
                    if (DKAXCopyBoolDefault(minBtn, kAXEnabledAttribute, YES) &&
                        DKAXCopyRectMinSize(minBtn, &btnRect, 6.0)) {
                        if (CGRectContainsPoint(CGRectInset(btnRect, -4.0, -4.0), pt)) {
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

    AXUIElementRef appEl = AXUIElementCreateApplication(pid);
    AXUIElementSetMessagingTimeout(appEl, 0.15f);
    CFTypeRef winVal = NULL;
    AXUIElementRef targetWin = NULL;

    if (AXUIElementCopyAttributeValue(appEl, kAXFocusedWindowAttribute, &winVal) == kAXErrorSuccess && winVal) {
        targetWin = (AXUIElementRef)winVal;
    } else if (AXUIElementCopyAttributeValue(appEl, kAXWindowsAttribute, &winVal) == kAXErrorSuccess && winVal) {
        if (CFGetTypeID(winVal) == CFArrayGetTypeID() && CFArrayGetCount((CFArrayRef)winVal) > 0) {
            CFArrayRef arr = (CFArrayRef)winVal;
            for (CFIndex i = 0; i < CFArrayGetCount(arr); ++i) {
                AXUIElementRef candidate = (AXUIElementRef)CFArrayGetValueAtIndex(arr, i);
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

    // 2. Strict Single-Owner Animation Rule (guarantees 0% double Genie/Scale/Suck across all 3 effects):
    //    - Single visible standard window (useAppHide == YES): [app hide] vanishes it with ZERO
    //      Stock Dock animation -> Cove owns 100% of BOTH minimize and restore Metal animations!
    //    - Multi-window app (useAppHide == NO): AXMinimized=true triggers WindowServer's native
    //      per-window transition, so Cove MUST NOT stack a second Metal animation on top of it!
    NSInteger visibleCount = DKCountVisibleStandardWindowsForPID(pid);
    BOOL useAppHide = (visibleCount <= 1);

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
    entry.animating = useAppHide;
    [self.entries addObject:entry];

    if (!useAppHide) {
        // Multi-window single-owner path: let WindowServer animate once without stacking Metal overlay
        CGImageRelease(snapshotCG);
        if ([self.delegate respondsToSelector:@selector(windowMinimizeManager:didAddEntry:animated:)]) {
            [self.delegate windowMinimizeManager:self didAddEntry:entry animated:YES];
        }
        AXUIElementRef axWin = [self copyAXWindowForPID:pid windowID:wid expectedBounds:srcRectQ];
        if (axWin) {
            if (!DKAXCopyBool(axWin, kAXMinimizedAttribute)) {
                AXUIElementSetAttributeValue(axWin, kAXMinimizedAttribute, kCFBooleanTrue);
            }
            CFRelease(axWin);
        }
        return YES;
    }

    [self.inFlightWindowIDs addObject:@(wid)];

    // 3. Mark PID as hidden-by-minimize BEFORE hiding so its Dock icon NEVER dims (0ms flash)
    if ([self.delegate respondsToSelector:@selector(windowMinimizeManager:didChangeHiddenByMinimize:forPID:)]) {
        [self.delegate windowMinimizeManager:self didChangeHiddenByMinimize:YES forPID:pid];
    }

    // 4. Add tile to Cove immediately (Dock smoothly opens space via squeezeAnim 0->1!)
    if ([self.delegate respondsToSelector:@selector(windowMinimizeManager:didAddEntry:animated:)]) {
        [self.delegate windowMinimizeManager:self didAddEntry:entry animated:YES];
    }

    // 5. Launch 1:1 reverse-engineered Apple Genie / Scale / Suck GPU animation!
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
        BOOL hid = [app hide];
        if (!hid) {
            AXUIElementRef appEl = AXUIElementCreateApplication(pid);
            AXUIElementSetMessagingTimeout(appEl, 0.12f);
            hid = (AXUIElementSetAttributeValue(appEl, kAXHiddenAttribute, kCFBooleanTrue) == kAXErrorSuccess);
            CFRelease(appEl);
        }
        if (!hid && !app.isHidden) {
            // macOS refused hiding the sole remaining visible app: cancel Metal overlay BEFORE
            // falling back to AXMinimized so Stock Dock and Cove NEVER animate at the same time!
            [s.genieOverlay cancelAll];
            [s.inFlightWindowIDs removeObject:@(wid)];
            entry.hiddenByAppHide = NO;
            entry.animating = NO;
            if ([s.delegate respondsToSelector:@selector(windowMinimizeManager:didChangeHiddenByMinimize:forPID:)]) {
                [s.delegate windowMinimizeManager:s didChangeHiddenByMinimize:NO forPID:pid];
            }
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
    // If this window is AXMinimized in WindowServer (hiddenByAppHide == NO, or externally minimized),
    // un-minimizing it triggers WindowServer's own transition -> NEVER play a second Metal overlay
    // before setting AXMinimized = false!
    BOOL coveOwnsRestore = entry.hiddenByAppHide;
    if (coveOwnsRestore) {
        AXUIElementRef checkWin = [self copyAXWindowForPID:entry.ownerPID windowID:entry.windowID expectedBounds:entry.originalQuartzRect timeout:0.06f];
        if (checkWin) {
            if (DKAXCopyBool(checkWin, kAXMinimizedAttribute)) {
                entry.hiddenByAppHide = NO;
                coveOwnsRestore = NO;
            }
            CFRelease(checkWin);
        }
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

    // Remove tile smoothly as window restores
    [self removeEntryLocally:entry animated:YES];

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
    if (!app || app.isTerminated) return;
    if (entry.hiddenByAppHide) {
        [app unhide];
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
    if ([self.delegate respondsToSelector:@selector(windowMinimizeManager:didChangeHiddenByMinimize:forPID:)]) {
        [self.delegate windowMinimizeManager:self didChangeHiddenByMinimize:NO forPID:pid];
    }
    for (DKMinimizedWindowEntry *e in [self.entries copy]) {
        if (e.ownerPID == pid && e.hiddenByAppHide) {
            [self removeEntryLocally:e animated:YES];
        }
    }
}

- (void)workspaceDidActivateApp:(NSNotification *)note {
    NSRunningApplication *app = note.userInfo[NSWorkspaceApplicationKey];
    if (!app || app.isTerminated || DKIsProtectedSystemProcess(app)) return;
    pid_t pid = app.processIdentifier;
    if (pid <= 0 || pid == NSProcessInfo.processInfo.processIdentifier) return;
    __weak typeof(self) weakSelf = self;
    dispatch_async(self.syncQueue, ^{
        __strong typeof(weakSelf) s = weakSelf;
        if (!s || !s.running || !AXIsProcessTrusted()) return;
        AXUIElementRef appEl = AXUIElementCreateApplication(pid);
        AXUIElementSetMessagingTimeout(appEl, 0.12f);
        CFTypeRef wVal = NULL;
        if (AXUIElementCopyAttributeValue(appEl, kAXFocusedWindowAttribute, &wVal) == kAXErrorSuccess && wVal) {
            AXUIElementRef w = (AXUIElementRef)wVal;
            CGWindowID wid = DKWindowIDFromAXWindow(w);
            CGRect wb = CGRectZero;
            if (wid != kCGNullWindowID && (DKWindowBoundsFromCGList(wid, &wb) || DKAXCopyRect(w, &wb))) {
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
                os_unfair_lock_lock(&s->_cacheLock);
                s.buttonCacheByWID[@(wid)] = info;
                os_unfair_lock_unlock(&s->_cacheLock);
            }
            CFRelease(wVal);
        }
        CFRelease(appEl);
    });
}

- (void)workspaceDidTerminateApp:(NSNotification *)note {
    NSRunningApplication *app = note.userInfo[NSWorkspaceApplicationKey];
    if (!app) return;
    pid_t pid = app.processIdentifier;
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
    [self.entries removeObject:entry];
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
            pid_t ownerPID = (pid_t)[w[(id)kCGWindowOwnerPID] intValue];
            if (ownerPID > 0 && ownerPID != selfPID) {
                [windowedPIDs addObject:@(ownerPID)];
            }
            if ([w[(id)kCGWindowIsOnscreen] boolValue]) {
                CGWindowID wid = [w[(id)kCGWindowNumber] unsignedIntValue];
                if (wid != kCGNullWindowID) {
                    self.recentBoundsByWID[@(wid)] = [NSValue valueWithRect:NSRectFromCGRect(b)];
                }
            }
        }
        CFRelease(allWins);
    }

    // 2. Discover all currently AXMinimized windows across regular + windowed CoreServices apps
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
                    if (!DKAXCopyBool(w, kAXMinimizedAttribute)) continue;
                    CGWindowID wid = DKWindowIDFromAXWindow(w);
                    if (wid == kCGNullWindowID) continue;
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
                }
            }
            CFRelease(winsVal);
        }
        CFRelease(appEl);
    }

    NSDictionary<NSNumber *, NSDictionary *> *snapshot = [axMinMap copy];
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) s = weakSelf;
        if (!s || !s.running) return;
        [s reconcileExternalMinimizedSnapshotOnMain:snapshot];
    });
}

- (void)reconcileExternalMinimizedSnapshotOnMain:(NSDictionary<NSNumber *, NSDictionary *> *)axMinMap {
    // Remove non-app-hidden entries that are no longer AXMinimized
    for (DKMinimizedWindowEntry *e in [self.entries copy]) {
        if (e.hiddenByAppHide || e.animating) continue;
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

@end
