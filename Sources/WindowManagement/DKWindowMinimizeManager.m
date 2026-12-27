#import "DKWindowMinimizeManager.h"
#import "DKGenieOverlayController.h"
#import "DKMinimizeStage.h"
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

static BOOL DKAXCopyExplicitBool(AXUIElementRef el, CFStringRef attr, BOOL *outVal) {
    if (!el || !outVal) return NO;
    CFTypeRef val = NULL;
    if (AXUIElementCopyAttributeValue(el, attr, &val) != kAXErrorSuccess || !val) return NO;
    BOOL ok = (CFGetTypeID(val) == CFBooleanGetTypeID());
    if (ok) {
        *outVal = CFBooleanGetValue((CFBooleanRef)val) ? YES : NO;
    }
    CFRelease(val);
    return ok;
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

static BOOL DKAXWindowHasAttachedSheet(AXUIElementRef window) {
    // AXSheets is not defined as a public constant in older SDKs.
    CFIndex count = 0;
    AXError result = AXUIElementGetAttributeValueCount(window, CFSTR("AXSheets"), &count);
    if (result == kAXErrorSuccess && count > 0) return YES;
    if (result == kAXErrorCannotComplete) return YES; // Let the application handle it on AX timeout.

    // Some applications expose the sheet only as a child of the window.
    CFArrayRef children = NULL;
    const CFIndex maxChildren = 8;
    result = AXUIElementCopyAttributeValues(window, kAXChildrenAttribute, 0, maxChildren, &children);
    if (result != kAXErrorSuccess || !children) {
        if (children) CFRelease(children);
        return result == kAXErrorCannotComplete;
    }
    BOOL hasSheet = NO;
    for (CFIndex i = 0; i < CFArrayGetCount(children); ++i) {
        AXUIElementRef child = (AXUIElementRef)CFArrayGetValueAtIndex(children, i);
        if (CFGetTypeID(child) != AXUIElementGetTypeID()) continue;
        CFTypeRef role = NULL;
        AXError roleResult = AXUIElementCopyAttributeValue(child, kAXRoleAttribute, &role);
        hasSheet = roleResult == kAXErrorCannotComplete ||
            (roleResult == kAXErrorSuccess && role && CFEqual(role, kAXSheetRole));
        if (role) CFRelease(role);
        if (hasSheet) break;
    }
    CFRelease(children);
    return hasSheet;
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

static AXUIElementRef _Nullable DKAXCopyDirectMinimizeButtonForWindow(AXUIElementRef winEl) CF_RETURNS_RETAINED {
    if (!winEl) return NULL;
    CFTypeRef btnVal = NULL;
    if (AXUIElementCopyAttributeValue(winEl, kAXMinimizeButtonAttribute, &btnVal) == kAXErrorSuccess && btnVal) {
        return (AXUIElementRef)btnVal;
    }
    return NULL;
}

static AXUIElementRef _Nullable DKAXCopyMinimizeButtonForWindow(AXUIElementRef winEl) CF_RETURNS_RETAINED {
    if (!winEl) return NULL;
    AXUIElementRef direct = DKAXCopyDirectMinimizeButtonForWindow(winEl);
    if (direct) return direct;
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

static BOOL DKIsMinimizableCGWindowLayer(NSInteger layer) {
    // Normal (0), Floating / TornOffMenu (3), and ModalPanel (8) cover both standard app windows
    // and menu-bar (LSUIElement / Accessory) Settings panels, while staying strictly below
    // DKMinimizeStage (kCGDockWindowLevel - 1 = 19) and Dock / MenuBar / PopUpMenu (20+).
    return (layer >= 0 && layer <= 10);
}

static BOOL DKIsMinimizableAXSubrole(NSString * _Nullable subrole) {
    if (subrole.length == 0) return YES;
    return [subrole isEqualToString:@"AXStandardWindow"] ||
           [subrole isEqualToString:@"AXDialog"] ||
           [subrole isEqualToString:@"AXFloatingWindow"] ||
           [subrole isEqualToString:@"AXSystemFloatingWindow"] ||
           [subrole isEqualToString:@"AXUtilityWindow"];
}

static BOOL DKShouldWindowOccludeMinimizableLayer(NSInteger layer,
                                                  NSString * _Nullable ownerName,
                                                  CGRect bounds) {
    // Strictly below kCGDockWindowLevel (20): on macOS 14-27, Dock.app hosts a full-screen
    // transparent layer=20 compositing window ("Dock", 0,0..screenW x screenH, alpha=1.0)
    // that sits above every Layer-0 app window and must NEVER occlude traffic-light hit-tests.
    if (layer <= 10 || layer >= 20) return NO;
    if (bounds.size.width < 200.0 || bounds.size.height < 120.0) return NO;
    if (ownerName.length > 0 &&
        ([ownerName isEqualToString:@"Dock"] ||
         [ownerName isEqualToString:@"Window Server"] ||
         [ownerName isEqualToString:@"WindowManager"] ||
         [ownerName isEqualToString:@"Wallpaper"])) {
        return NO;
    }
    return YES;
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
        if (!DKIsMinimizableCGWindowLayer([w[(id)kCGWindowLayer] integerValue])) continue;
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
                if (!DKIsMinimizableAXSubrole(subrole)) {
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


// Returns YES (and the CG-reported bounds) while the window is on screen. During the stock Dock's
// minimize/restore the WindowServer reports the WARPED frame here (measured: 520x352 -> 29x28 in ~230ms),
// and the window disappears from the list the moment the animation finishes.
static BOOL DKWindowOnScreenBounds(CGWindowID wid, CGRect *outBounds) {
    if (wid == kCGNullWindowID) return NO;
    CFArrayRef arr = CGWindowListCopyWindowInfo(kCGWindowListOptionIncludingWindow, wid);
    if (!arr) return NO;
    BOOL on = NO;
    if (CFArrayGetCount(arr) > 0) {
        NSDictionary *d = (__bridge NSDictionary *)CFArrayGetValueAtIndex(arr, 0);
        on = [d[(id)kCGWindowIsOnscreen] boolValue];
        if (on && outBounds) {
            CGRect r = CGRectZero;
            NSDictionary *bd = d[(id)kCGWindowBounds];
            if (bd && CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)bd, &r)) {
                *outBounds = r;
            } else {
                *outBounds = CGRectZero;
            }
        }
    }
    CFRelease(arr);
    return on;
}

static const CFTimeInterval kDKStockAnimationTimeoutSec = 1.6;

static BOOL DKRectMatchesExpectedSize(CGRect r, CGSize expectedSize) {
    if (expectedSize.width < 60.0 || expectedSize.height < 40.0) {
        return (r.size.width > 60.0 && r.size.height > 40.0);
    }
    CGFloat tolW = MAX(18.0, expectedSize.width * 0.08);
    CGFloat tolH = MAX(18.0, expectedSize.height * 0.08);
    return (fabs(r.size.width - expectedSize.width) <= tolW &&
            fabs(r.size.height - expectedSize.height) <= tolH);
}

static CGRect DKReconcileRectWithSnapshot(CGRect rect, CGImageRef _Nullable img, CGFloat scale) {
    if (!img) return rect;
    double iw = (double)CGImageGetWidth(img);
    double ih = (double)CGImageGetHeight(img);
    if (iw < 4.0 || ih < 4.0) return rect;
    double s = (scale > 0.5) ? (double)scale : 2.0;
    if (rect.size.width < 20.0 || rect.size.height < 20.0) {
        return CGRectMake(rect.origin.x, rect.origin.y, round(iw / s), round(ih / s));
    }
    double imgAspect = iw / ih;
    double rectAspect = (double)rect.size.width / (double)rect.size.height;
    if (fabs(imgAspect - rectAspect) / MAX(0.01, imgAspect) > 0.06) {
        return CGRectMake(rect.origin.x, rect.origin.y, round(iw / s), round(ih / s));
    }
    return rect;
}

// Blocks (background queue only) until the stock Dock has finished un-minimizing every tracked
// window: each is on screen, back at its full unwarped size (within tolerance), and has stopped
// changing for `stableNeeded` consecutive 16ms polls. Uses ONE WindowServer list call per tick.
static void DKWaitForBatchWindowsSettledOnScreen(const CGWindowID *wids,
                                                 const CGSize *expectedSizes,
                                                 const BOOL *activeMask,
                                                 NSUInteger count,
                                                 CFTimeInterval timeoutSec,
                                                 int stableNeeded,
                                                 BOOL *outSettled) {
    if (!wids || !expectedSizes || !activeMask || !outSettled || count == 0) return;
    CGRect *lastRects = (CGRect *)calloc(count, sizeof(CGRect));
    int *stableCounts = (int *)calloc(count, sizeof(int));
    if (!lastRects || !stableCounts) {
        free(lastRects);
        free(stableCounts);
        return;
    }
    for (NSUInteger i = 0; i < count; ++i) {
        lastRects[i] = CGRectNull;
        outSettled[i] = NO;
    }

    CFTimeInterval deadline = CACurrentMediaTime() + timeoutSec;
    while (CACurrentMediaTime() < deadline) {
        BOOL allDone = YES;
        for (NSUInteger i = 0; i < count; ++i) {
            if (activeMask[i] && !outSettled[i]) {
                allDone = NO;
                break;
            }
        }
        if (allDone) break;

        CFArrayRef list = CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly, kCGNullWindowID);
        BOOL *seenThisTick = (BOOL *)calloc(count, sizeof(BOOL));
        if (list && seenThisTick) {
            NSArray<NSDictionary *> *wins = (__bridge NSArray<NSDictionary *> *)list;
            for (NSDictionary *d in wins) {
                CGWindowID wid = (CGWindowID)[d[(id)kCGWindowNumber] unsignedIntValue];
                if (wid == kCGNullWindowID) continue;
                for (NSUInteger i = 0; i < count; ++i) {
                    if (!activeMask[i] || outSettled[i] || wids[i] != wid) continue;
                    if (![d[(id)kCGWindowIsOnscreen] boolValue]) continue;
                    CGRect r = CGRectZero;
                    NSDictionary *bd = d[(id)kCGWindowBounds];
                    if (bd && CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)bd, &r)) {
                        seenThisTick[i] = YES;
                        if (DKRectMatchesExpectedSize(r, expectedSizes[i])) {
                            if (CGRectEqualToRect(r, lastRects[i])) {
                                if (++stableCounts[i] >= stableNeeded) {
                                    outSettled[i] = YES;
                                }
                            } else {
                                stableCounts[i] = 0;
                                lastRects[i] = r;
                            }
                        } else {
                            stableCounts[i] = 0;
                            lastRects[i] = CGRectNull;
                        }
                    }
                }
            }
        }
        if (seenThisTick) {
            for (NSUInteger i = 0; i < count; ++i) {
                if (activeMask[i] && !outSettled[i] && !seenThisTick[i]) {
                    stableCounts[i] = 0;
                    lastRects[i] = CGRectNull;
                }
            }
            free(seenThisTick);
        }
        if (list) CFRelease(list);
        usleep(16000);
    }

    free(lastRects);
    free(stableCounts);
}

typedef NS_ENUM(NSInteger, DKMinimizeMode) {
    DKMinimizeModeAppHide = 0, // fallback without Screen Recording: sole visible window via [app hide]
    DKMinimizeModeStage   = 1, // primary mode: genuine AXMinimized, stock animation hidden by DKMinimizeStage
    DKMinimizeModePark    = 2, // last resort (no Screen Recording / AX refused): 1px outer-corner park
};

@interface DKMinimizeRequest : NSObject
@property (nonatomic, assign) CGWindowID wid;
@property (nonatomic, assign) pid_t pid;
@property (nonatomic, copy, nullable) NSString *title;
@property (nonatomic, assign) CGRect srcRectQ;
@property (nonatomic, assign) CGFloat screenScale;
@property (nonatomic, assign) BOOL shiftHeld;
@property (nonatomic, assign) BOOL controlHeld;
@property (nonatomic, assign) BOOL optionHeld;
@property (nonatomic, assign) BOOL commandHeld;
@property (nonatomic, assign) BOOL hasExistingParkedForPID;
@property (nonatomic, strong) NSSet<NSNumber *> *parkedSet;
@property (nonatomic, assign) CGWindowID dockWindowID;
@property (nonatomic, assign) CGRect dockRectQ;
@property (nonatomic, strong) NSRunningApplication *app;
@property (nonatomic, strong, nullable) DKMinimizedWindowEntry *entry; // set on main before the first-frame signal
@property (nonatomic, strong, nullable) id stageState;                 // DKMinimizeStageState*, main thread
@end

@implementation DKMinimizeRequest
@end

// Shared state of one stage-backed minimize (main thread only): the stage is dismissed only when
// BOTH Cove's Metal Genie and the hidden stock Dock minimize have finished, eliminating any
// mid-animation full-screen NSPanel teardown hitch.
@interface DKMinimizeStageState : NSObject
@property (nonatomic, strong) DKMinimizedWindowEntry *entry;
@property (nonatomic, strong, nullable) DKMinimizeStage *stage;
@property (nonatomic, strong, nullable) dispatch_semaphore_t stageDoneSignal;
@property (nonatomic, assign) BOOL overlayDone;
@property (nonatomic, assign) BOOL stockDone;
@property (nonatomic, assign) BOOL stockOK;
@property (nonatomic, assign) BOOL finished;
@end

@implementation DKMinimizeStageState
@end

// One window participating in a synchronized single- or multi-window restore batch.
@interface DKBatchRestoreItem : NSObject
@property (nonatomic, strong) DKMinimizedWindowEntry *entry;
@property (nonatomic, assign) CGRect origRectQ;
@property (nonatomic, assign) CGRect tileRectQ;
@property (nonatomic, assign, nullable) CGImageRef holdImage; // +1 retained, released in dealloc/finish
@property (nonatomic, strong, nullable) id<MTLTexture> preparedTexture;
@property (nonatomic, assign) BOOL overlayDone;
@property (nonatomic, assign) BOOL holdAdded;
@property (nonatomic, assign) BOOL axOK;
@end

@implementation DKBatchRestoreItem
- (void)dealloc {
    if (_holdImage) {
        CGImageRelease(_holdImage);
        _holdImage = NULL;
    }
}
@end

// Shared state of one synchronized restore batch (1 or N windows, main thread only):
// ONE shared DKMinimizeStage covers all N windows while Cove animates all N simultaneously on
// the exact same Metal frame, holding crisp Retina snapshots until all real windows settle.
@interface DKBatchRestoreState : NSObject
@property (nonatomic, copy) NSArray<DKBatchRestoreItem *> *items;
@property (nonatomic, strong, nullable) NSRunningApplication *app;
@property (nonatomic, strong, nullable) DKMinimizeStage *stage;
@property (nonatomic, strong, nullable) dispatch_semaphore_t stageDoneSignal;
@property (nonatomic, assign) BOOL stockDone;
@property (nonatomic, assign) BOOL finished;
@end

@implementation DKBatchRestoreState
@end

// One window participating in a synchronized batch minimize-all (Option+Click yellow / Opt+Cmd+M).
@interface DKBatchMinimizeItem : NSObject
@property (nonatomic, assign) CGWindowID wid;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, assign) CGRect srcRectQ;
@property (nonatomic, strong, nullable) id axWindow; // AXUIElementRef held via ARC
@property (nonatomic, assign, nullable) CGImageRef snapshotCG; // +1 retained
@property (nonatomic, strong, nullable) id<MTLTexture> preparedTexture;
@property (nonatomic, strong, nullable) DKMinimizedWindowEntry *entry;
@property (nonatomic, assign) BOOL overlayDone;
@end

@implementation DKBatchMinimizeItem
- (void)dealloc {
    if (_snapshotCG) {
        CGImageRelease(_snapshotCG);
        _snapshotCG = NULL;
    }
}
@end

@interface DKBatchMinimizeState : NSObject
@property (nonatomic, copy) NSArray<DKBatchMinimizeItem *> *items;
@property (nonatomic, strong, nullable) DKMinimizeStage *stage;
@property (nonatomic, strong, nullable) dispatch_semaphore_t stageDoneSignal;
@property (nonatomic, assign) BOOL stockDone;
@property (nonatomic, assign) BOOL finished;
@end

@implementation DKBatchMinimizeState
@end

@implementation DKMinimizedWindowEntry
@end

@interface DKCachedMinButtonInfo : NSObject
@property (nonatomic, assign) CGWindowID windowID;
@property (nonatomic, assign) pid_t ownerPID;
@property (nonatomic, assign) CGRect windowBounds;
@property (nonatomic, assign) CGRect buttonRect;
@property (nonatomic, assign) BOOL enabled;
@property (nonatomic, assign) BOOL resolvedButton;
@property (nonatomic, assign) BOOL fullScreen;
@property (nonatomic, assign) BOOL minimized;
@property (nonatomic, copy, nullable) NSString *title;
@property (nonatomic, assign) CFTimeInterval cachedAt;
@end

@implementation DKCachedMinButtonInfo
@end

typedef struct {
    BOOL armed;
    CGWindowID windowID;
    pid_t pid;
    CGRect windowBounds;
    CGRect buttonBounds;
    CGEventFlags flags;
} DKArmedMinimizePress;

@interface DKWindowMinimizeManager () {
    _Atomic(BOOL) _tapActive;
    _Atomic(BOOL) _suppressStockDockShortcutsAtomic;
    os_unfair_lock _tapLock;
    os_unfair_lock _cacheLock;
    os_unfair_lock _recoveryLock;
    CFMachPortRef _eventTap;
    CFRunLoopRef _tapRunLoop;
    DKArmedMinimizePress _armedMinimizePress;
    NSString *_armedMinimizeTitle;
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
@property (nonatomic, strong) dispatch_queue_t minimizeQueue; // serial: heavy AX + stage capture NEVER run on the main thread
@property (nonatomic, strong) NSMutableSet<DKMinimizeStage *> *liveStages; // main thread only
@property (nonatomic, strong, nullable) dispatch_source_t syncTimer;
@property (nonatomic, strong) NSMutableDictionary<NSNumber *, id> *parkedFocusObserversByPID; // main thread: pid -> AXObserverRef
- (void)clearArmedMinimizePress;
@end

static void DKParkedWindowAXFocusCallback(AXObserverRef observer,
                                          AXUIElementRef element,
                                          CFStringRef notification,
                                          void *refcon) {
    (void)observer;
    (void)notification;
    if (!element || !refcon) return;
    DKWindowMinimizeManager *mgr = (__bridge DKWindowMinimizeManager *)refcon;
    if (!mgr || !mgr.running) return;
    pid_t pid = 0;
    (void)AXUIElementGetPid(element, &pid);
    CGWindowID wid = DKWindowIDFromAXWindow(element);
    if (wid == kCGNullWindowID) return;
    [mgr handleFocusedWindowChangedForPID:pid focusedWindowID:wid];
}

static CGEventRef _Nullable DKMinimizeEventTapCallback(CGEventTapProxy proxy,
                                                       CGEventType type,
                                                       CGEventRef event,
                                                       void *refcon);

@implementation DKWindowMinimizeManager

+ (BOOL)isMinimizableWindowLayer:(NSInteger)layer {
    return DKIsMinimizableCGWindowLayer(layer);
}

+ (BOOL)isMinimizableAXSubrole:(nullable NSString *)subrole {
    return DKIsMinimizableAXSubrole(subrole);
}

+ (BOOL)shouldWindowLayer:(NSInteger)layer
                ownerName:(nullable NSString *)ownerName
occludeMinimizableWindowWithBounds:(CGRect)bounds {
    return DKShouldWindowOccludeMinimizableLayer(layer, ownerName, bounds);
}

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
        dispatch_queue_attr_t minAttr = dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INTERACTIVE, 0);
        _minimizeQueue = dispatch_queue_create("com.william.cove.minimize-run", minAttr);
        _liveStages = [NSMutableSet set];
        _parkedFocusObserversByPID = [NSMutableDictionary dictionary];
        _tapLock = OS_UNFAIR_LOCK_INIT;
        _cacheLock = OS_UNFAIR_LOCK_INIT;
        _recoveryLock = OS_UNFAIR_LOCK_INIT;
        atomic_init(&_tapActive, NO);
        atomic_init(&_suppressStockDockShortcutsAtomic, NO);
    }
    return self;
}

- (BOOL)suppressStockDockShortcuts {
    return atomic_load(&_suppressStockDockShortcutsAtomic);
}

- (void)setSuppressStockDockShortcuts:(BOOL)suppress {
    atomic_store(&_suppressStockDockShortcutsAtomic, suppress);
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
        [DKMinimizeStage prewarm];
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

    // Light background sync (2000ms with 400ms leeway): catches externally-minimized windows and
    // watches AXIsProcessTrusted() so EventTap starts as soon as Accessibility is granted.
    dispatch_source_t timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, self.syncQueue);
    dispatch_source_set_timer(timer,
                              dispatch_time(DISPATCH_TIME_NOW, 350 * NSEC_PER_MSEC),
                              2000 * NSEC_PER_MSEC,
                              400 * NSEC_PER_MSEC);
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
    for (DKMinimizeStage *liveStage in [self.liveStages copy]) {
        [liveStage dismiss];
    }
    [self.liveStages removeAllObjects];

    // Safety guarantee: restore ALL apps hidden or windows parked by Cove.
    // Only discard recovery records after verified restoration (or when target is conclusively gone);
    // retain any failed records in NSUserDefaults so next launch / AX regain can retry!
    NSArray<NSValue *> *screens = DKCurrentQuartzScreens();
    for (DKMinimizedWindowEntry *entry in [self.entries copy]) {
        if (entry.hiddenBySelfWindow) {
            NSWindow *sw = entry.selfWindow;
            if (sw && !sw.isVisible) {
                [sw orderFront:nil];
            }
            continue;
        }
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
    [self removeAllParkedFocusObserversOnMain];
    [self persistParkedWindowsRecovery];
}

- (void)removeAllParkedFocusObserversOnMain {
    for (NSNumber *pidNum in [self.parkedFocusObserversByPID.allKeys copy]) {
        AXObserverRef obs = (__bridge AXObserverRef)self.parkedFocusObserversByPID[pidNum];
        if (obs) {
            CFRunLoopSourceRef src = AXObserverGetRunLoopSource(obs);
            if (src) CFRunLoopRemoveSource(CFRunLoopGetMain(), src, kCFRunLoopCommonModes);
        }
    }
    [self.parkedFocusObserversByPID removeAllObjects];
}

- (void)syncParkedFocusObserversOnMain {
    if (!self.running || !AXIsProcessTrusted()) {
        if (self.parkedFocusObserversByPID.count > 0) {
            [self removeAllParkedFocusObserversOnMain];
        }
        return;
    }
    NSMutableSet<NSNumber *> *wantedPIDs = [NSMutableSet set];
    for (DKMinimizedWindowEntry *e in self.entries) {
        if (e.hiddenByOffscreenPark && e.ownerPID > 0) {
            [wantedPIDs addObject:@(e.ownerPID)];
        }
    }
    for (NSNumber *existingPID in [self.parkedFocusObserversByPID.allKeys copy]) {
        if (![wantedPIDs containsObject:existingPID]) {
            AXObserverRef obs = (__bridge AXObserverRef)self.parkedFocusObserversByPID[existingPID];
            if (obs) {
                CFRunLoopSourceRef src = AXObserverGetRunLoopSource(obs);
                if (src) CFRunLoopRemoveSource(CFRunLoopGetMain(), src, kCFRunLoopCommonModes);
            }
            [self.parkedFocusObserversByPID removeObjectForKey:existingPID];
        }
    }
    for (NSNumber *pidNum in wantedPIDs) {
        if (self.parkedFocusObserversByPID[pidNum]) continue;
        pid_t pid = (pid_t)pidNum.intValue;
        AXObserverRef obs = NULL;
        if (AXObserverCreate(pid, DKParkedWindowAXFocusCallback, &obs) == kAXErrorSuccess && obs) {
            AXUIElementRef appEl = AXUIElementCreateApplication(pid);
            if (appEl) {
                AXError err = AXObserverAddNotification(obs, appEl, kAXFocusedWindowChangedNotification, (__bridge void *)self);
                CFRelease(appEl);
                if (err == kAXErrorSuccess || err == kAXErrorNotificationAlreadyRegistered) {
                    CFRunLoopSourceRef src = AXObserverGetRunLoopSource(obs);
                    if (src) CFRunLoopAddSource(CFRunLoopGetMain(), src, kCFRunLoopCommonModes);
                    self.parkedFocusObserversByPID[pidNum] = CFBridgingRelease(obs);
                    continue;
                }
            }
            CFRelease(obs);
        }
    }
}

- (void)handleFocusedWindowChangedForPID:(pid_t)pid focusedWindowID:(CGWindowID)focusedWID {
    if (focusedWID == kCGNullWindowID) return;
    void (^checkAndRestore)(void) = ^{
        DKMinimizedWindowEntry *entry = [self entryForWindowID:focusedWID];
        if (!entry || !entry.hiddenByOffscreenPark || entry.animating) return;
        if (pid > 0 && entry.ownerPID > 0 && entry.ownerPID != pid) return;
        if ([self isWindowIDInFlight:focusedWID]) return;
        if ((CACurrentMediaTime() - entry.parkedAt) < 0.45) return;
        [self restoreMinimizedWindowWithID:entry.windowID shiftHeld:NO controlHeld:NO];
    };
    if (NSThread.isMainThread) {
        checkAndRestore();
    } else {
        dispatch_async(dispatch_get_main_queue(), checkAndRestore);
    }
}

- (void)recoverAfterSystemWake {
    if (!self.running) return;
    os_unfair_lock_lock(&_tapLock);
    CFMachPortRef tap = _eventTap ? (CFMachPortRef)CFRetain(_eventTap) : NULL;
    os_unfair_lock_unlock(&_tapLock);
    if (tap) {
        if (CFMachPortIsValid(tap)) {
            CGEventTapEnable(tap, true);
        } else {
            [self stopEventTapThread];
            if (AXIsProcessTrusted()) {
                [self startEventTapThread];
            }
        }
        CFRelease(tap);
    } else if (AXIsProcessTrusted()) {
        [self stopEventTapThread];
        [self startEventTapThread];
    }
    __weak typeof(self) weakSelf = self;
    dispatch_async(self.syncQueue, ^{
        __strong typeof(weakSelf) s = weakSelf;
        if (!s || !s.running) return;
        [s syncExternalMinimizedWindowsOnQueue];
    });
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
    [self clearArmedMinimizePress];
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
                           CGEventMaskBit(kCGEventLeftMouseDragged) |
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
    CGEventFlags flags = CGEventGetFlags(event);
    BOOL cmd = (flags & kCGEventFlagMaskCommand) != 0;
    BOOL opt = (flags & kCGEventFlagMaskAlternate) != 0;
    BOOL ctrl = (flags & kCGEventFlagMaskControl) != 0;
    BOOL shift = (flags & kCGEventFlagMaskShift) != 0;

    if (atomic_load(&_suppressStockDockShortcutsAtomic)) {
        // Intercept Option+Cmd+D (Toggle macOS Dock Hiding) so stock Dock.app never unhides;
        // redirect cleanly to toggle Cove's own Auto-Hide instead.
        if (keycode == kVK_ANSI_D && cmd && opt && !ctrl && !shift) {
            void (^cb)(void) = self.onInterceptToggleDockAutoHide;
            if (cb) {
                dispatch_async(dispatch_get_main_queue(), cb);
            }
            return YES;
        }
        // Intercept Control+F3 (Move Focus to Dock) so stock Dock.app never wakes/reveals;
        // redirect cleanly to focus Cove via keyboard instead.
        if (keycode == kVK_F3 && ctrl && !cmd && !opt && !shift) {
            void (^cb)(void) = self.onInterceptFocusDockWithKeyboard;
            if (cb) {
                dispatch_async(dispatch_get_main_queue(), cb);
            }
            return YES;
        }
    }

    if (keycode != kVK_ANSI_M) return NO;

    // Intercept standard Cmd+M (single window) AND Opt+Cmd+M (synchronized batch minimize all;
    // Shift+Opt+Cmd+M optional slow-mo). Reserve other modified shortcuts for the foreground app.
    if (!cmd || ctrl) return NO;
    if (!opt && shift) return NO;

    // Resolve the actual AX-focused application first so Cmd+M also catches Accessory (menu-bar)
    // apps whose Settings window holds keyboard focus without becoming NSWorkspace.frontmostApplication.
    pid_t selfPID = NSProcessInfo.processInfo.processIdentifier;
    pid_t pid = 0;
    NSRunningApplication *front = nil;
    AXUIElementRef sysWide = AXUIElementCreateSystemWide();
    if (sysWide) {
        AXUIElementSetMessagingTimeout(sysWide, 0.025f);
        CFTypeRef focusedAppVal = NULL;
        if (AXUIElementCopyAttributeValue(sysWide, kAXFocusedApplicationAttribute, &focusedAppVal) == kAXErrorSuccess && focusedAppVal) {
            pid_t axPID = 0;
            if (CFGetTypeID(focusedAppVal) == AXUIElementGetTypeID() &&
                AXUIElementGetPid((AXUIElementRef)focusedAppVal, &axPID) == kAXErrorSuccess &&
                axPID > 0) {
                pid = axPID;
                front = [NSRunningApplication runningApplicationWithProcessIdentifier:axPID];
            }
            CFRelease(focusedAppVal);
        }
        CFRelease(sysWide);
    }
    if (pid <= 0 || !front) {
        front = NSWorkspace.sharedWorkspace.frontmostApplication;
        pid = front ? front.processIdentifier : 0;
    }
    if (!front || DKIsProtectedSystemProcess(front)) return NO;
    if (pid <= 0 || pid == selfPID) return NO;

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
        BOOL sheetOrModal = !isFullScreen && !isMinimized &&
            (DKAXCopyBool(winEl, kAXModalAttribute) ||
             [DKAXCopyString(winEl, kAXRoleAttribute) isEqualToString:(__bridge NSString *)kAXSheetRole] ||
             DKAXWindowHasAttachedSheet(winEl));
        AXUIElementRef minBtn = (!isFullScreen && !isMinimized && !sheetOrModal)
            ? DKAXCopyMinimizeButtonForWindow(winEl) : NULL;
        BOOL btnEnabled = minBtn ? DKAXCopyBoolDefault(minBtn, kAXEnabledAttribute, YES) : NO;
        if (minBtn) CFRelease(minBtn);
        if (btnEnabled) {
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
        if (opt) {
            [weakSelf minimizeAllWindowsForPID:pid
                               primaryWindowID:wid
                                     shiftHeld:shift
                                   controlHeld:NO];
        } else {
            [weakSelf minimizeWindowWithID:wid
                                       pid:pid
                                     title:title
                               fallbackRect:axRect
                                 shiftHeld:NO
                               controlHeld:NO
                                optionHeld:NO
                               commandHeld:NO];
        }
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

- (NSSet<NSNumber *> *)snapshotInFlightWindowIDs {
    os_unfair_lock_lock(&_cacheLock);
    NSSet<NSNumber *> *copy = [self.inFlightWindowIDs copy];
    os_unfair_lock_unlock(&_cacheLock);
    return copy;
}

- (BOOL)isWindowIDInFlight:(CGWindowID)wid {
    if (wid == kCGNullWindowID) return NO;
    os_unfair_lock_lock(&_cacheLock);
    BOOL res = [self.inFlightWindowIDs containsObject:@(wid)];
    os_unfair_lock_unlock(&_cacheLock);
    return res;
}

- (void)markWindowID:(CGWindowID)wid inFlight:(BOOL)inFlight {
    if (wid == kCGNullWindowID) return;
    os_unfair_lock_lock(&_cacheLock);
    if (inFlight) {
        [self.inFlightWindowIDs addObject:@(wid)];
    } else {
        [self.inFlightWindowIDs removeObject:@(wid)];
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
                if (!DKIsMinimizableAXSubrole(subrole)) {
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
                // Only opaque Cove popups/previews (layer 24) occlude app windows underneath;
                // Cove's 337pt-tall Dock host window (layer 21) is largely click-through transparent headroom.
                if (layer == 24) {
                    break;
                }
                continue;
            }
            if (DKIsMinimizableCGWindowLayer(layer)) {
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
            NSString *ownerName = [w[(id)kCGWindowOwnerName] isKindOfClass:[NSString class]] ? w[(id)kCGWindowOwnerName] : nil;
            if (DKShouldWindowOccludeMinimizableLayer(layer, ownerName, b)) {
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
        AXUIElementSetMessagingTimeout(winEl, 0.12f);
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
            AXUIElementSetMessagingTimeout(minBtn, 0.12f);
            BOOL explicitEnabled = YES;
            BOOL gotEnabled = DKAXCopyExplicitBool(minBtn, kAXEnabledAttribute, &explicitEnabled);
            CGRect br = CGRectZero;
            if (gotEnabled && !explicitEnabled) {
                info.resolvedButton = YES;
                info.enabled = NO;
            } else if (DKAXCopyRectMinSize(minBtn, &br, 6.0)) {
                info.buttonRect = br;
                info.enabled = YES;
                info.resolvedButton = YES;
            }
            CFRelease(minBtn);
        } else if (info.fullScreen || info.minimized) {
            info.resolvedButton = YES;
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

- (void)clearArmedMinimizePress {
    os_unfair_lock_lock(&_cacheLock);
    _armedMinimizePress = (DKArmedMinimizePress){0};
    _armedMinimizeTitle = nil;
    os_unfair_lock_unlock(&_cacheLock);
}

- (void)armMinimizePressForWindowID:(CGWindowID)windowID
                                pid:(pid_t)pid
                              title:(nullable NSString *)title
                       windowBounds:(CGRect)windowBounds
                       buttonBounds:(CGRect)buttonBounds
                              flags:(CGEventFlags)flags {
    os_unfair_lock_lock(&_cacheLock);
    _armedMinimizePress = (DKArmedMinimizePress){YES, windowID, pid, windowBounds, buttonBounds, flags};
    _armedMinimizeTitle = [title copy];
    os_unfair_lock_unlock(&_cacheLock);
}

- (BOOL)hasArmedMinimizePress {
    os_unfair_lock_lock(&_cacheLock);
    BOOL armed = _armedMinimizePress.armed;
    os_unfair_lock_unlock(&_cacheLock);
    return armed;
}

- (BOOL)handleTappedMouseUpEvent:(CGEventRef)event {
    os_unfair_lock_lock(&_cacheLock);
    DKArmedMinimizePress press = _armedMinimizePress;
    NSString *title = _armedMinimizeTitle;
    _armedMinimizePress = (DKArmedMinimizePress){0};
    _armedMinimizeTitle = nil;
    os_unfair_lock_unlock(&_cacheLock);
    if (!press.armed) return NO;

    if (!CGRectIsEmpty(press.buttonBounds) &&
        CGRectContainsPoint(CGRectInset(press.buttonBounds, -6.0, -6.0), CGEventGetLocation(event))) {
        BOOL optHeld = (press.flags & kCGEventFlagMaskAlternate) != 0;
        BOOL cmdHeld = (press.flags & kCGEventFlagMaskCommand) != 0;
        BOOL shiftHeld = (press.flags & kCGEventFlagMaskShift) != 0;
        BOOL ctrlHeld = (press.flags & kCGEventFlagMaskControl) != 0;
        __weak typeof(self) weakSelf = self;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (optHeld && !cmdHeld) {
                [weakSelf minimizeAllWindowsForPID:press.pid
                                   primaryWindowID:press.windowID
                                         shiftHeld:shiftHeld
                                       controlHeld:ctrlHeld];
            } else {
                [weakSelf minimizeWindowWithID:press.windowID
                                           pid:press.pid
                                         title:title
                                   fallbackRect:press.windowBounds
                                     shiftHeld:shiftHeld
                                   controlHeld:ctrlHeld
                                    optionHeld:optHeld
                                   commandHeld:cmdHeld];
            }
        });
    }
    // Even on cancellation or a long hold, the application never sees an orphan mouse-up.
    return YES;
}

- (BOOL)handleTappedMouseDownEvent:(CGEventRef)event {
    // A new down can follow a missed up after the system temporarily disabled the tap.
    [self clearArmedMinimizePress];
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

    // Fast reject if click is outside top 72pt titlebar/toolbar zone (0.01ms)
    if (pt.y < topBounds.origin.y - 2.0 || pt.y > topBounds.origin.y + 72.0) {
        return NO;
    }

    CFTimeInterval tapStart = CACurrentMediaTime();
    BOOL matchedMinimize = NO;
    BOOL cacheDecided = NO;
    NSString *title = nil;
    pid_t resolvedPID = topPID;
    CGWindowID resolvedWID = topWID;
    CGRect resolvedBounds = topBounds;
    CGRect releaseBounds = CGRectZero;

    // 1b. Zero-IPC RAM cache hit-test (< 0.001ms inside HID EventTap -> ZERO WindowServer timeout race!).
    //     Tight -2.0pt radius around the 12x12pt yellow dot prevents bleed into Safari Close/Zoom/Sidebar buttons.
    //     Valid for 30s as long as the window hasn't moved/resized!
    os_unfair_lock_lock(&_cacheLock);
    DKCachedMinButtonInfo *cached = self.buttonCacheByWID[@(topWID)];
    if (cached &&
        (tapStart - cached.cachedAt) < 30.0 &&
        fabs(cached.windowBounds.origin.x - topBounds.origin.x) <= 4.0 &&
        fabs(cached.windowBounds.origin.y - topBounds.origin.y) <= 4.0 &&
        fabs(cached.windowBounds.size.width - topBounds.size.width) <= 6.0) {
        if (cached.enabled && !cached.fullScreen && !cached.minimized && !CGRectIsEmpty(cached.buttonRect)) {
            if (CGRectContainsPoint(CGRectInset(cached.buttonRect, -2.0, -2.0), pt)) {
                matchedMinimize = YES;
                releaseBounds = cached.buttonRect;
                title = cached.title;
            }
            BOOL verticallyAlignedWithMinBtn = (!matchedMinimize &&
                                                fabs(pt.x - CGRectGetMidX(cached.buttonRect)) <= 10.0 &&
                                                pt.y <= topBounds.origin.y + 56.0);
            if (clickState != 2 && !verticallyAlignedWithMinBtn) {
                cacheDecided = YES;
            }
        } else if (cached.resolvedButton && clickState != 2) {
            // Known fullscreen / minimized / disabled minimize button: skip synchronous AX IPC on Close/Zoom!
            cacheDecided = YES;
        }
    }
    os_unfair_lock_unlock(&_cacheLock);

    // 2. Cold cache miss ONLY within the compact left 124x72pt traffic-light band (or titlebar double-click),
    //    strictly bounded to single-hop AXMinimizeButton with short per-element timeouts so clicks on
    //    Red Close / Green Zoom / slow apps NEVER stall the HID EventTap!
    BOOL inTrafficZone = (pt.x >= topBounds.origin.x - 2.0 && pt.x <= topBounds.origin.x + 124.0 &&
                          pt.y <= topBounds.origin.y + 72.0);
    BOOL isTitleDoubleClick = (clickState == 2 &&
                               pt.y <= topBounds.origin.y + 56.0 &&
                               pt.x >= topBounds.origin.x + 74.0 &&
                               DKShouldDoubleClickTitlebarMinimize());
    if (!matchedMinimize && !cacheDecided && inTrafficZone) {
        AXUIElementRef winEl = [self copyAXWindowForPID:topPID windowID:topWID expectedBounds:topBounds timeout:0.060f];
        if (winEl) {
            AXUIElementSetMessagingTimeout(winEl, 0.035f);
            BOOL isFullScreen = DKAXCopyBool(winEl, CFSTR("AXFullScreen"));
            BOOL isMinimized = DKAXCopyBool(winEl, kAXMinimizedAttribute);
            DKCachedMinButtonInfo *freshInfo = [[DKCachedMinButtonInfo alloc] init];
            freshInfo.windowID = topWID;
            freshInfo.ownerPID = topPID;
            freshInfo.windowBounds = topBounds;
            freshInfo.fullScreen = isFullScreen;
            freshInfo.minimized = isMinimized;
            freshInfo.cachedAt = CACurrentMediaTime();

            if (isFullScreen || isMinimized) {
                freshInfo.resolvedButton = YES;
                if (clickState != 2) cacheDecided = YES;
            } else {
                // Single-hop direct kAXMinimizeButtonAttribute only inside HID EventTap (never deep child crawl!)
                AXUIElementRef minBtn = DKAXCopyDirectMinimizeButtonForWindow(winEl);
                if (minBtn) {
                    AXUIElementSetMessagingTimeout(minBtn, 0.035f);
                    BOOL explicitEnabled = YES;
                    BOOL gotEnabled = DKAXCopyExplicitBool(minBtn, kAXEnabledAttribute, &explicitEnabled);
                    CGRect btnRect = CGRectZero;
                    if (gotEnabled && !explicitEnabled) {
                        freshInfo.resolvedButton = YES;
                        freshInfo.enabled = NO;
                    } else if (DKAXCopyRectMinSize(minBtn, &btnRect, 6.0)) {
                        freshInfo.resolvedButton = YES;
                        freshInfo.buttonRect = btnRect;
                        freshInfo.enabled = YES;
                        if (CGRectContainsPoint(CGRectInset(btnRect, -2.0, -2.0), pt)) {
                            matchedMinimize = YES;
                            releaseBounds = btnRect;
                        }
                    }
                    CFRelease(minBtn);
                    // Only decide & skip Step 3 when we definitively resolved the button rect or disabled state!
                    if (freshInfo.resolvedButton && !matchedMinimize && clickState != 2) {
                        cacheDecided = YES;
                    }
                }
                if (matchedMinimize) {
                    title = DKAXCopyString(winEl, kAXTitleAttribute);
                    freshInfo.title = title;
                }
            }
            if (freshInfo.resolvedButton) {
                os_unfair_lock_lock(&_cacheLock);
                if (self.buttonCacheByWID.count > 24) {
                    [self.buttonCacheByWID removeAllObjects];
                }
                self.buttonCacheByWID[@(topWID)] = freshInfo;
                os_unfair_lock_unlock(&_cacheLock);
            }
            CFRelease(winEl);
        }
    }

    // 3. Fast fallback AX element hit-test (35ms cap + 90ms total HID tap budget) for ViewBridge / Catalyst / titlebar double-click.
    //    Never chain slow timeouts inside kCGHIDEventTap so WindowServer never disables the tap or drops clicks!
    if (!matchedMinimize && !cacheDecided && (inTrafficZone || isTitleDoubleClick) &&
        (CACurrentMediaTime() - tapStart) < 0.090) {
        AXUIElementRef hitEl = NULL;
        AXUIElementRef appEl = AXUIElementCreateApplication(topPID);
        AXUIElementSetMessagingTimeout(appEl, 0.035f);
        AXError err = AXUIElementCopyElementAtPosition(appEl, (float)pt.x, (float)pt.y, &hitEl);
        CFRelease(appEl);

        if ((err != kAXErrorSuccess || !hitEl) && err != kAXErrorCannotComplete &&
            (CACurrentMediaTime() - tapStart) < 0.090) {
            AXUIElementRef sysWide = AXUIElementCreateSystemWide();
            AXUIElementSetMessagingTimeout(sysWide, 0.025f);
            err = AXUIElementCopyElementAtPosition(sysWide, (float)pt.x, (float)pt.y, &hitEl);
            CFRelease(sysWide);
        }

        if (err == kAXErrorSuccess && hitEl) {
            AXUIElementSetMessagingTimeout(hitEl, 0.030f);
            AXUIElementRef btnCand = NULL;
            if (DKAXIsMinimizeButtonElement(hitEl)) {
                btnCand = (AXUIElementRef)CFRetain(hitEl);
            } else {
                CFTypeRef parentVal = NULL;
                if (AXUIElementCopyAttributeValue(hitEl, kAXParentAttribute, &parentVal) == kAXErrorSuccess && parentVal) {
                    AXUIElementSetMessagingTimeout((AXUIElementRef)parentVal, 0.030f);
                    if (DKAXIsMinimizeButtonElement((AXUIElementRef)parentVal)) {
                        btnCand = (AXUIElementRef)parentVal;
                    } else {
                        CFRelease(parentVal);
                    }
                }
            }

            if (btnCand) {
                AXUIElementSetMessagingTimeout(btnCand, 0.030f);
                CGRect btnRect = CGRectZero;
                if (DKAXCopyBoolDefault(btnCand, kAXEnabledAttribute, YES) &&
                    DKAXCopyRectMinSize(btnCand, &btnRect, 6.0) &&
                    CGRectContainsPoint(CGRectInset(btnRect, -2.0, -2.0), pt)) {
                    AXUIElementRef hitWin = DKAXCopyWindowFromElement(btnCand);
                    if (hitWin) {
                        AXUIElementSetMessagingTimeout(hitWin, 0.030f);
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
                            releaseBounds = btnRect;
                        }
                        CFRelease(hitWin);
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
                        AXUIElementSetMessagingTimeout(hitWin, 0.020f);
                        BOOL isFS = DKAXCopyBool(hitWin, CFSTR("AXFullScreen"));
                        BOOL isMin = DKAXCopyBool(hitWin, kAXMinimizedAttribute);
                        AXUIElementRef mb = DKAXCopyDirectMinimizeButtonForWindow(hitWin);
                        BOOL canMin = (mb != NULL) && DKAXCopyBoolDefault(mb, kAXEnabledAttribute, YES);
                        if (mb) CFRelease(mb);
                        if (!isFS && !isMin && canMin) {
                            title = DKAXCopyString(hitWin, kAXTitleAttribute);
                            matchedMinimize = YES;
                            // There is no button for a titlebar double click: use its press point.
                            releaseBounds = CGRectMake(pt.x - 0.5, pt.y - 0.5, 1.0, 1.0);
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

    [self armMinimizePressForWindowID:resolvedWID
                                  pid:resolvedPID
                                title:title
                         windowBounds:resolvedBounds
                         buttonBounds:releaseBounds
                                flags:flags];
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

    @autoreleasepool {
        if (type == kCGEventLeftMouseUp) {
            if ([mgr handleTappedMouseUpEvent:event]) {
                return NULL;
            }
        } else if (type == kCGEventLeftMouseDragged) {
            if ([mgr hasArmedMinimizePress]) {
                return NULL;
            }
        } else if (type == kCGEventKeyDown) {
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


// Everything that can block (window snapshots, Metal texture upload, screen captures, AX IPC,
// NSUserDefaults recovery writes) runs off the main thread. The main thread only presents Frame 0
// of the pre-uploaded Metal overlay and coordinates the stage lifecycle, eliminating all stutter.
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
    if ([self isWindowIDInFlight:wid]) return NO;

    NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
    if (!app || app.isTerminated) return NO;

    // Exact Quartz window bounds (single CG call, ~0.3ms, no AX IPC).
    CGRect srcRectQ = fallbackRect;
    DKWindowBoundsFromCGList(wid, &srcRectQ);
    if (srcRectQ.size.width < 20.0 || srcRectQ.size.height < 20.0) return NO;

    NSScreen *scr = NSScreen.mainScreen ?: NSScreen.screens.firstObject;
    CGFloat screenScale = (scr && scr.backingScaleFactor > 0.0) ? scr.backingScaleFactor : 2.0;

    DKMinimizeRequest *req = [[DKMinimizeRequest alloc] init];
    req.wid = wid;
    req.pid = pid;
    req.title = title;
    req.srcRectQ = srcRectQ;
    req.screenScale = screenScale;
    req.shiftHeld = shiftHeld;
    req.controlHeld = controlHeld;
    req.optionHeld = optionHeld;
    req.commandHeld = commandHeld;
    req.app = app;
    req.parkedSet = [self snapshotParkedWindowIDs];
    for (DKMinimizedWindowEntry *existing in self.entries) {
        if (existing.ownerPID == pid && existing.hiddenByOffscreenPark) {
            req.hasExistingParkedForPID = YES;
            break;
        }
    }
    [self fillDockInfoForRequest:req];

    [self markWindowID:wid inFlight:YES];
    __weak typeof(self) weakSelf = self;
    dispatch_async(self.minimizeQueue, ^{
        [weakSelf runMinimizeRequestOnQueue:req];
    });
    return YES;
}

#pragma mark - Synchronized Batch Minimize All (Option+Click Yellow / Opt+Cmd+M)

- (void)maybeFinishBatchMinimize:(DKBatchMinimizeState *)state {
    if (!state || state.finished) return;
    BOOL allOverlaysDone = YES;
    for (DKBatchMinimizeItem *item in state.items) {
        if (!item.overlayDone) {
            allOverlaysDone = NO;
            break;
        }
    }
    if (!allOverlaysDone || !state.stockDone) return;
    state.finished = YES;

    [self releaseStage:state.stage];
    state.stage = nil;

    for (DKBatchMinimizeItem *item in state.items) {
        DKMinimizedWindowEntry *e = item.entry;
        [self markWindowID:item.wid inFlight:NO];
        if (!e) continue;
        e.pendingAXMinimize = NO;
        e.animating = NO;
        if ([self.delegate respondsToSelector:@selector(windowMinimizeManager:didUpdateEntry:)]) {
            [self.delegate windowMinimizeManager:self didUpdateEntry:e];
        }
    }
    [self syncParkedFocusObserversOnMain];
    if (state.stageDoneSignal) {
        dispatch_semaphore_signal(state.stageDoneSignal);
    }
}

- (BOOL)minimizeAllWindowsForPID:(pid_t)pid
                 primaryWindowID:(CGWindowID)primaryWID
                       shiftHeld:(BOOL)shiftHeld
                     controlHeld:(BOOL)controlHeld {
    if (pid <= 0) return NO;
    NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
    if (!app || app.isTerminated || DKIsProtectedSystemProcess(app)) return NO;

    NSScreen *scr = NSScreen.mainScreen ?: NSScreen.screens.firstObject;
    CGFloat screenScale = (scr && scr.backingScaleFactor > 0.0) ? scr.backingScaleFactor : 2.0;

    DKMinimizeRequest *dockInfo = [[DKMinimizeRequest alloc] init];
    [self fillDockInfoForRequest:dockInfo];
    CGWindowID dockWID = dockInfo.dockWindowID;
    CGRect dockRectQ = dockInfo.dockRectQ;

    NSSet<NSNumber *> *parked = [self snapshotParkedWindowIDs];
    NSSet<NSNumber *> *inFlight = [self snapshotInFlightWindowIDs];
    NSMutableSet<NSNumber *> *existingEntries = [NSMutableSet set];
    for (DKMinimizedWindowEntry *e in self.entries) {
        [existingEntries addObject:@(e.windowID)];
    }

    __weak typeof(self) weakSelf = self;
    dispatch_async(self.minimizeQueue, ^{
        __strong typeof(weakSelf) s = weakSelf;
        if (!s || !s.running) return;

        // 1. Enumerate all visible on-screen Layer-0..10 windows of `pid` on current Space
        NSMutableDictionary<NSNumber *, NSValue *> *onScreenBounds = [NSMutableDictionary dictionary];
        NSMutableArray<NSNumber *> *zOrderWIDs = [NSMutableArray array];
        CFArrayRef list = CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly | kCGWindowListExcludeDesktopElements,
                                                     kCGNullWindowID);
        if (list) {
            NSArray<NSDictionary *> *wins = (__bridge NSArray<NSDictionary *> *)list;
            for (NSDictionary *w in wins) {
                if ([w[(id)kCGWindowOwnerPID] intValue] != pid) continue;
                NSInteger layer = [w[(id)kCGWindowLayer] integerValue];
                if (!DKIsMinimizableCGWindowLayer(layer)) continue;
                if ([w[(id)kCGWindowAlpha] doubleValue] < 0.05) continue;
                NSNumber *wn = w[(id)kCGWindowNumber];
                if (!wn) continue;
                CGWindowID wid = (CGWindowID)wn.unsignedIntValue;
                if ([parked containsObject:@(wid)] || [inFlight containsObject:@(wid)] || [existingEntries containsObject:@(wid)]) {
                    continue;
                }
                CGRect b = CGRectZero;
                if (!w[(id)kCGWindowBounds] ||
                    !CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)w[(id)kCGWindowBounds], &b) ||
                    b.size.width < 80.0 || b.size.height < 60.0) {
                    continue;
                }
                onScreenBounds[@(wid)] = [NSValue valueWithRect:NSRectFromCGRect(b)];
                [zOrderWIDs addObject:@(wid)];
            }
            CFRelease(list);
        }
        if (onScreenBounds.count == 0) return;

        // 2. Match against AXWindows to ensure each window is standard, non-fullscreen, non-sheet,
        //    and has an enabled AXMinimizeButton.
        NSMutableDictionary<NSNumber *, DKBatchMinimizeItem *> *itemsByWID = [NSMutableDictionary dictionary];
        if (AXIsProcessTrusted()) {
            AXUIElementRef appEl = AXUIElementCreateApplication(pid);
            if (appEl) {
                AXUIElementSetMessagingTimeout(appEl, 0.25f);
                CFTypeRef winsVal = NULL;
                if (AXUIElementCopyAttributeValue(appEl, kAXWindowsAttribute, &winsVal) == kAXErrorSuccess && winsVal) {
                    if (CFGetTypeID(winsVal) == CFArrayGetTypeID()) {
                        CFArrayRef arr = (CFArrayRef)winsVal;
                        CFIndex n = MIN(CFArrayGetCount(arr), (CFIndex)32);
                        for (CFIndex i = 0; i < n; ++i) {
                            AXUIElementRef w = (AXUIElementRef)CFArrayGetValueAtIndex(arr, i);
                            CGWindowID wid = DKWindowIDFromAXWindow(w);
                            if (wid == kCGNullWindowID || !onScreenBounds[@(wid)] || itemsByWID[@(wid)]) continue;
                            if (DKAXCopyBool(w, kAXMinimizedAttribute) || DKAXCopyBool(w, CFSTR("AXFullScreen"))) continue;
                            NSString *role = DKAXCopyString(w, kAXRoleAttribute);
                            NSString *subrole = DKAXCopyString(w, kAXSubroleAttribute);
                            if ([role isEqualToString:(__bridge NSString *)kAXSheetRole] ||
                                !DKIsMinimizableAXSubrole(subrole) ||
                                DKAXCopyBool(w, kAXModalAttribute) ||
                                DKAXWindowHasAttachedSheet(w)) {
                                continue;
                            }
                            AXUIElementRef minBtn = DKAXCopyMinimizeButtonForWindow(w);
                            BOOL enabled = minBtn ? DKAXCopyBoolDefault(minBtn, kAXEnabledAttribute, YES) : NO;
                            if (minBtn) CFRelease(minBtn);
                            if (!enabled) continue;

                            DKBatchMinimizeItem *it = [[DKBatchMinimizeItem alloc] init];
                            it.wid = wid;
                            it.title = DKAXCopyString(w, kAXTitleAttribute) ?: (app.localizedName ?: @"Window");
                            it.srcRectQ = NSRectToCGRect(onScreenBounds[@(wid)].rectValue);
                            it.axWindow = (__bridge id)w;
                            itemsByWID[@(wid)] = it;
                        }
                    }
                    CFRelease(winsVal);
                }
                CFRelease(appEl);
            }
        }

        // Order: primaryWID first, then front-to-back CGWindowList z-order
        NSMutableArray<DKBatchMinimizeItem *> *items = [NSMutableArray array];
        if (primaryWID != kCGNullWindowID && itemsByWID[@(primaryWID)]) {
            [items addObject:itemsByWID[@(primaryWID)]];
        }
        for (NSNumber *wn in zOrderWIDs) {
            if ((CGWindowID)wn.unsignedIntValue == primaryWID) continue;
            DKBatchMinimizeItem *it = itemsByWID[wn];
            if (it) [items addObject:it];
        }
        if (items.count == 0) return;

        // If only 1 eligible window exists, delegate to the standard fast single-window path!
        if (items.count == 1) {
            DKBatchMinimizeItem *only = items.firstObject;
            dispatch_async(dispatch_get_main_queue(), ^{
                [s minimizeWindowWithID:only.wid
                                    pid:pid
                                  title:only.title
                           fallbackRect:only.srcRectQ
                              shiftHeld:shiftHeld
                            controlHeld:controlHeld
                             optionHeld:NO
                            commandHeld:NO];
            });
            return;
        }

        // 3. Mark all windows in-flight and capture snapshots + textures + ONE scoped stage in parallel
        NSMutableArray<NSNumber *> *allWIDs = [NSMutableArray arrayWithCapacity:items.count];
        CGRect unionRectQ = CGRectNull;
        for (DKBatchMinimizeItem *it in items) {
            [s markWindowID:it.wid inFlight:YES];
            [allWIDs addObject:@(it.wid)];
            unionRectQ = CGRectIsNull(unionRectQ) ? it.srcRectQ : CGRectUnion(unionRectQ, it.srcRectQ);
        }

        __block DKMinimizeStage *stage = nil;
        dispatch_group_t prepGrp = dispatch_group_create();
        dispatch_queue_t concQ = dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0);

        if ([DKMinimizeStage isAvailable]) {
            dispatch_group_async(prepGrp, concQ, ^{
                stage = [DKMinimizeStage captureExcludingWindowIDs:allWIDs
                                                      excludedRect:unionRectQ
                                                      dockWindowID:dockWID
                                                     dockPatchRect:dockRectQ];
            });
        }
        for (DKBatchMinimizeItem *it in items) {
            dispatch_group_async(prepGrp, concQ, ^{
                CGImageRef cg = [DKGenieOverlayController copyWindowSnapshotForWindowID:it.wid];
                if (cg) {
                    it.snapshotCG = cg;
                    it.srcRectQ = DKReconcileRectWithSnapshot(it.srcRectQ, cg, screenScale);
                    it.preparedTexture = [s.genieOverlay prepareTextureFromCGImage:cg];
                }
            });
        }
        dispatch_group_wait(prepGrp, DISPATCH_TIME_FOREVER);

        DKBatchMinimizeState *state = [[DKBatchMinimizeState alloc] init];
        state.items = items;
        state.stage = stage;
        dispatch_semaphore_t stageDoneSignal = stage ? dispatch_semaphore_create(0) : nil;
        state.stageDoneSignal = stageDoneSignal;
        dispatch_semaphore_t firstFrame = dispatch_semaphore_create(0);

        __block double resolvedDurMs = DK_MINIMIZE_EFFECT_DURATION_MS;
        dispatch_async(dispatch_get_main_queue(), ^{
            DKOrientation orient = [s.delegate respondsToSelector:@selector(windowMinimizeManagerDockOrientation:)]
                ? [s.delegate windowMinimizeManagerDockOrientation:s]
                : DKOrientationBottom;
            DKMinimizeEffect effect = [s.delegate respondsToSelector:@selector(windowMinimizeManagerEffect:)]
                ? [s.delegate windowMinimizeManagerEffect:s]
                : DKMinimizeEffectGenie;
            // Preserve exact DKResolveMinimizeDurationForEffectMs contract (optionHeld=NO, commandHeld=NO)
            double durMs = DKResolveMinimizeDurationForEffectMs(effect, shiftHeld, controlHeld, NO, NO);
            resolvedDurMs = durMs;

            NSMutableArray<DKGenieAnimationSpec *> *specs = [NSMutableArray arrayWithCapacity:items.count];
            for (DKBatchMinimizeItem *it in items) {
                DKMinimizedWindowEntry *entry = [[DKMinimizedWindowEntry alloc] init];
                entry.windowID = it.wid;
                entry.ownerPID = pid;
                entry.bundleIdentifier = app.bundleIdentifier ?: @"";
                entry.appName = app.localizedName ?: @"App";
                entry.windowTitle = it.title ?: entry.appName;
                entry.originalQuartzRect = it.srcRectQ;
                if (it.snapshotCG) {
                    entry.thumbnailImage = [[NSImage alloc] initWithCGImage:it.snapshotCG size:it.srcRectQ.size];
                }
                entry.appIcon = app.icon;
                entry.hiddenByAppHide = NO;
                entry.hiddenByOffscreenPark = (stage == nil);
                entry.minimizedByAX = (stage != nil);
                entry.pendingAXMinimize = (stage != nil);
                entry.animating = YES;
                it.entry = entry;
                [s.entries addObject:entry];

                if ([s.delegate respondsToSelector:@selector(windowMinimizeManager:didAddEntry:animated:)]) {
                    [s.delegate windowMinimizeManager:s didAddEntry:entry animated:YES];
                }

                BOOL minToApp = [s.delegate respondsToSelector:@selector(windowMinimizeManager:minimizesIntoAppTileForEntry:)]
                    ? [s.delegate windowMinimizeManager:s minimizesIntoAppTileForEntry:entry]
                    : ([s.delegate respondsToSelector:@selector(windowMinimizeManagerMinimizeToApp:)]
                       ? [s.delegate windowMinimizeManagerMinimizeToApp:s]
                       : NO);

                if (it.preparedTexture || it.snapshotCG) {
                    DKGenieAnimationSpec *spec = [[DKGenieAnimationSpec alloc] init];
                    spec.preparedTexture = it.preparedTexture;
                    spec.windowImage = it.preparedTexture ? NULL : it.snapshotCG;
                    spec.srcRectQuartz = it.srcRectQ;
                    spec.dstRectProvider = ^CGRect{
                        __strong typeof(weakSelf) ss = weakSelf;
                        if (!ss || ![ss.delegate respondsToSelector:@selector(windowMinimizeManager:targetQuartzRectForEntry:)]) {
                            return CGRectZero;
                        }
                        return [ss.delegate windowMinimizeManager:ss targetQuartzRectForEntry:entry];
                    };
                    spec.orientation = orient;
                    spec.effect = effect;
                    spec.minimizing = YES;
                    spec.fadeOutAtEnd = minToApp;
                    spec.durationMs = durMs;
                    spec.onProgress = ^(float progress) {
                        __strong typeof(weakSelf) ss = weakSelf;
                        if (ss && [ss.delegate respondsToSelector:@selector(windowMinimizeManager:didUpdateAnimationProgress:forWindowID:)]) {
                            [ss.delegate windowMinimizeManager:ss didUpdateAnimationProgress:progress forWindowID:it.wid];
                        }
                    };
                    spec.completion = ^{
                        it.overlayDone = YES;
                        [weakSelf maybeFinishBatchMinimize:state];
                    };
                    [specs addObject:spec];
                } else {
                    it.overlayDone = YES;
                }
            }

            if (specs.count == 0) {
                if (stage) {
                    [stage present];
                    [s.liveStages addObject:stage];
                }
                dispatch_semaphore_signal(firstFrame);
                [s maybeFinishBatchMinimize:state];
                return;
            }
            [s.genieOverlay playBatchAnimations:specs onFirstFrame:^{
                if (stage && !state.finished) {
                    [stage present];
                    [s.liveStages addObject:stage];
                }
                dispatch_semaphore_signal(firstFrame);
            }];
        });

        dispatch_semaphore_wait(firstFrame, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)));

        // 4. Behind the presented stage, minimize all target windows simultaneously via AXMinimized
        //    (or park off-screen if stage capture wasn't available).
        for (DKBatchMinimizeItem *it in items) {
            if (stage && it.axWindow) {
                AXUIElementRef axWin = (__bridge AXUIElementRef)it.axWindow;
                AXUIElementSetAttributeValue(axWin, kAXMinimizedAttribute, kCFBooleanTrue);
            } else {
                CGPoint actualPark = CGPointZero;
                BOOL parkedOK = [s parkWindowOffscreenWithID:it.wid pid:pid origRect:it.srcRectQ outActualParkPoint:&actualPark];
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (parkedOK && it.entry) {
                        it.entry.hiddenByOffscreenPark = YES;
                        it.entry.minimizedByAX = NO;
                        it.entry.parkedQuartzPoint = actualPark;
                        it.entry.parkedAt = CACurrentMediaTime();
                    }
                });
            }
        }

        if (stage) {
            // Poll until all windows have finished leaving the on-screen CGWindowList (bounded budget)
            CFTimeInterval waitBudget = MIN(5.0, MAX(1.2, (resolvedDurMs / 1000.0) + 0.65));
            CFTimeInterval deadline = CACurrentMediaTime() + waitBudget;
            while (CACurrentMediaTime() < deadline) {
                BOOL anyOnScreen = NO;
                CFArrayRef cur = CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly | kCGWindowListExcludeDesktopElements,
                                                            kCGNullWindowID);
                if (cur) {
                    NSMutableSet<NSNumber *> *curSet = [NSMutableSet set];
                    for (NSDictionary *w in (__bridge NSArray<NSDictionary *> *)cur) {
                        NSNumber *wn = w[(id)kCGWindowNumber];
                        if (wn) [curSet addObject:wn];
                    }
                    CFRelease(cur);
                    for (DKBatchMinimizeItem *it in items) {
                        if ([curSet containsObject:@(it.wid)]) {
                            anyOnScreen = YES;
                            break;
                        }
                    }
                }
                if (!anyOnScreen) break;
                usleep(25000);
            }
        }

        dispatch_async(dispatch_get_main_queue(), ^{
            state.stockDone = YES;
            if (!stage) {
                [s persistParkedWindowsRecovery];
            }
            [s maybeFinishBatchMinimize:state];
        });

        if (stageDoneSignal) {
            dispatch_semaphore_wait(stageDoneSignal, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(6.0 * NSEC_PER_SEC)));
        }
    });
    return YES;
}

- (void)fillDockInfoForRequest:(DKMinimizeRequest *)req {
    req.dockWindowID = kCGNullWindowID;
    req.dockRectQ = CGRectZero;
    if ([self.delegate respondsToSelector:@selector(windowMinimizeManagerDockWindowID:)]) {
        req.dockWindowID = [self.delegate windowMinimizeManagerDockWindowID:self];
    }
    if ([self.delegate respondsToSelector:@selector(windowMinimizeManagerDockCoverRectQuartz:)]) {
        req.dockRectQ = [self.delegate windowMinimizeManagerDockCoverRectQuartz:self];
    }
}

- (void)releaseStage:(nullable DKMinimizeStage *)stage {
    if (!stage) return;
    [stage dismiss];
    [self.liveStages removeObject:stage];
}

// Single-IPC batch AX lookup for all target window IDs belonging to `pid` (avoids N * ~67ms
// repeated kAXWindowsAttribute round-trips on Finder when restoring multiple windows at once).
- (NSDictionary<NSNumber *, id> *)copyAXWindowsForPID:(pid_t)pid
                                            windowIDs:(NSArray<NSNumber *> *)windowIDs
                                        expectedRects:(NSDictionary<NSNumber *, NSValue *> *)expectedRects
                                              timeout:(float)timeoutSec {
    if (pid <= 0 || windowIDs.count == 0 || !AXIsProcessTrusted()) return @{};
    NSMutableSet<NSNumber *> *wanted = [NSMutableSet setWithArray:windowIDs];
    NSMutableDictionary<NSNumber *, id> *found = [NSMutableDictionary dictionaryWithCapacity:windowIDs.count];

    AXUIElementRef appEl = AXUIElementCreateApplication(pid);
    AXUIElementSetMessagingTimeout(appEl, timeoutSec);

    // Fast path for single-window lookup (0.2ms even on Finder)
    if (wanted.count == 1) {
        CGWindowID onlyWID = (CGWindowID)windowIDs.firstObject.unsignedIntValue;
        CFStringRef fastAttrs[2] = { kAXFocusedWindowAttribute, kAXMainWindowAttribute };
        for (int i = 0; i < 2 && found.count == 0; ++i) {
            CFTypeRef v = NULL;
            if (AXUIElementCopyAttributeValue(appEl, fastAttrs[i], &v) == kAXErrorSuccess && v) {
                AXUIElementRef w = (AXUIElementRef)v;
                if (DKWindowIDFromAXWindow(w) == onlyWID) {
                    found[@(onlyWID)] = CFBridgingRelease(w);
                } else {
                    CFRelease(w);
                }
            }
        }
    }

    if (found.count < wanted.count) {
        CFTypeRef winsVal = NULL;
        if (AXUIElementCopyAttributeValue(appEl, kAXWindowsAttribute, &winsVal) == kAXErrorSuccess && winsVal) {
            if (CFGetTypeID(winsVal) == CFArrayGetTypeID()) {
                CFArrayRef arr = (CFArrayRef)winsVal;
                CFIndex n = CFArrayGetCount(arr);
                for (CFIndex i = 0; i < n && found.count < wanted.count; ++i) {
                    AXUIElementRef w = (AXUIElementRef)CFArrayGetValueAtIndex(arr, i);
                    CGWindowID cw = DKWindowIDFromAXWindow(w);
                    if (cw != kCGNullWindowID && [wanted containsObject:@(cw)] && !found[@(cw)]) {
                        found[@(cw)] = (__bridge id)w;
                        continue;
                    }
                    // Fallback rect match for apps whose window IDs are not immediately bridged
                    CGRect wr = CGRectZero;
                    if (expectedRects.count > 0 && DKAXCopyRect(w, &wr)) {
                        for (NSNumber *wKey in wanted) {
                            if (found[wKey]) continue;
                            NSValue *ev = expectedRects[wKey];
                            if (!ev) continue;
                            CGRect er = NSRectToCGRect(ev.rectValue);
                            if (er.size.width > 10.0 &&
                                fabs(wr.origin.x - er.origin.x) <= 6.0 &&
                                fabs(wr.origin.y - er.origin.y) <= 6.0 &&
                                fabs(wr.size.width - er.size.width) <= 8.0 &&
                                fabs(wr.size.height - er.size.height) <= 8.0) {
                                found[wKey] = (__bridge id)w;
                                break;
                            }
                        }
                    }
                }
            }
            CFRelease(winsVal);
        }
    }

    CFRelease(appEl);
    return found;
}

// minimizeQueue: prepares snapshot, Metal texture, AX handle and DKMinimizeStage in parallel,
// then hands off to main with zero CPU image decoding on the main thread.
- (void)runMinimizeRequestOnQueue:(DKMinimizeRequest *)req {
    BOOL stageAvailable = [DKMinimizeStage isAvailable];
    BOOL isFinder = [req.app.bundleIdentifier isEqualToString:@"com.apple.finder"];

    __block CGImageRef snapshotCG = NULL;
    __block id<MTLTexture> preparedTex = nil;
    __block AXUIElementRef axWin = NULL;
    __block DKMinimizeStage *stage = nil;
    __block BOOL useAppHide = NO;

    dispatch_queue_t prepQ = dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0);
    dispatch_group_t grp = dispatch_group_create();

    // 1. Capture crisp 2x window snapshot + upload Metal texture + mipmaps OFF the main thread (~16ms).
    dispatch_group_async(grp, prepQ, ^{
        CGImageRef img = [DKGenieOverlayController copyWindowSnapshotForWindowID:req.wid];
        if (img) {
            id<MTLTexture> tex = [self.genieOverlay prepareTextureFromCGImage:img];
            snapshotCG = img;
            preparedTex = tex;
        }
    });

    // Fallback when Screen Recording is not granted: never hide Finder or Accessory (menu-bar) apps via [app hide].
    BOOL allowAppHide = (!isFinder &&
                         !req.hasExistingParkedForPID &&
                         req.app.activationPolicy == NSApplicationActivationPolicyRegular);
    if (stageAvailable) {
        // Universal genuine AXMinimized path for BOTH single-window and multi-window apps
        // (including Finder): skips slow ~67ms kAXWindowsAttribute enumeration, eliminates mixed
        // hiddenByAppHide + AXMinimized states, and never leaks windows to screen corners.
        dispatch_group_async(grp, prepQ, ^{
            axWin = [self copyAXWindowForPID:req.pid windowID:req.wid expectedBounds:req.srcRectQ timeout:0.25f];
        });
        dispatch_group_async(grp, prepQ, ^{
            stage = [DKMinimizeStage captureExcludingWindowID:req.wid
                                                 excludedRect:req.srcRectQ
                                                 dockWindowID:req.dockWindowID
                                                dockPatchRect:req.dockRectQ];
        });
    } else {
        dispatch_group_async(grp, prepQ, ^{
            if (allowAppHide) {
                NSInteger visibleCount = DKCountVisibleStandardWindowsForPID(req.pid, req.parkedSet);
                useAppHide = (visibleCount <= 1);
            }
        });
    }

    dispatch_group_wait(grp, DISPATCH_TIME_FOREVER);

    // Ensure srcRectQ matches the captured snapshot's aspect ratio so the window is never stretched.
    if (snapshotCG) {
        CGRect reconciled = DKReconcileRectWithSnapshot(req.srcRectQ, snapshotCG, req.screenScale);
        if (!CGRectEqualToRect(reconciled, req.srcRectQ)) {
            CGRect fresh = CGRectZero;
            if (DKWindowBoundsFromCGList(req.wid, &fresh)) {
                reconciled = DKReconcileRectWithSnapshot(fresh, snapshotCG, req.screenScale);
            }
            req.srcRectQ = reconciled;
        }
    }

    DKMinimizeMode mode = DKMinimizeModePark;
    if (stageAvailable && snapshotCG && axWin && stage) {
        mode = DKMinimizeModeStage;
    } else {
        if (axWin) {
            CFRelease(axWin);
            axWin = NULL;
        }
        stage = nil;
        if (!stageAvailable && useAppHide) {
            mode = DKMinimizeModeAppHide;
        } else if (allowAppHide &&
                   DKCountVisibleStandardWindowsForPID(req.pid, req.parkedSet) <= 1) {
            mode = DKMinimizeModeAppHide;
        } else {
            mode = DKMinimizeModePark;
        }
    }

    dispatch_semaphore_t firstFrame = (mode == DKMinimizeModeStage) ? dispatch_semaphore_create(0) : nil;
    dispatch_semaphore_t stageDone = (mode == DKMinimizeModeStage) ? dispatch_semaphore_create(0) : nil;

    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) s = weakSelf;
        if (!s) {
            if (snapshotCG) CGImageRelease(snapshotCG);
            if (firstFrame) dispatch_semaphore_signal(firstFrame);
            if (stageDone) dispatch_semaphore_signal(stageDone);
            return;
        }
        [s beginMinimizeOnMain:req
                      snapshot:snapshotCG
               preparedTexture:preparedTex
                          mode:mode
                         stage:stage
              firstFrameSignal:firstFrame
               stageDoneSignal:stageDone];
    });

    if (mode == DKMinimizeModeStage) {
        // Wait until Frame 0 of the Metal overlay is scheduled AND the stage is presented beneath it.
        dispatch_semaphore_wait(firstFrame, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)));
        [self driveStageMinimizeOnQueue:req stage:stage axWindow:axWin stageDoneSignal:stageDone];
    }
}

// main thread: coordinates stage teardown so the full-screen panel is NEVER ordered out mid-Genie.
- (void)maybeFinishStageMinimize:(DKMinimizeStageState *)state {
    if (!state || state.finished) return;
    if (!state.overlayDone || !state.stockDone) return;

    state.finished = YES;
    [self releaseStage:state.stage];
    state.stage = nil;

    DKMinimizedWindowEntry *entry = state.entry;
    entry.animating = NO;
    [self markWindowID:entry.windowID inFlight:NO];
    if ([self.delegate respondsToSelector:@selector(windowMinimizeManager:didUpdateEntry:)]) {
        [self.delegate windowMinimizeManager:self didUpdateEntry:entry];
    }
    if (state.stageDoneSignal) {
        dispatch_semaphore_signal(state.stageDoneSignal);
    }
}

// main thread
- (void)beginMinimizeOnMain:(DKMinimizeRequest *)req
                   snapshot:(CGImageRef)snapshotCG
            preparedTexture:(nullable id<MTLTexture>)preparedTexture
                       mode:(DKMinimizeMode)mode
                      stage:(nullable DKMinimizeStage *)stage
           firstFrameSignal:(nullable dispatch_semaphore_t)firstFrameSignal
            stageDoneSignal:(nullable dispatch_semaphore_t)stageDoneSignal {
    CGWindowID wid = req.wid;
    pid_t pid = req.pid;
    NSRunningApplication *app = req.app;

    if (!snapshotCG && mode != DKMinimizeModeStage) {
        snapshotCG = DKCreateFallbackWindowSnapshot(req.srcRectQ, app.icon, req.title ?: app.localizedName);
    }
    if (!self.running || app.isTerminated || !snapshotCG) {
        if (snapshotCG) CGImageRelease(snapshotCG);
        [self markWindowID:wid inFlight:NO];
        [self releaseStage:stage];
        if (firstFrameSignal) dispatch_semaphore_signal(firstFrameSignal);
        if (stageDoneSignal) dispatch_semaphore_signal(stageDoneSignal);
        return;
    }

    CGRect srcRectQ = req.srcRectQ;
    NSImage *thumbImg = [[NSImage alloc] initWithCGImage:snapshotCG
                                                    size:NSMakeSize(srcRectQ.size.width, srcRectQ.size.height)];

    DKMinimizedWindowEntry *entry = [[DKMinimizedWindowEntry alloc] init];
    entry.windowID = wid;
    entry.ownerPID = pid;
    entry.bundleIdentifier = app.bundleIdentifier ?: @"";
    entry.appName = app.localizedName ?: @"Window";
    entry.windowTitle = (req.title.length > 0) ? req.title : entry.appName;
    entry.originalQuartzRect = srcRectQ;
    entry.thumbnailImage = thumbImg;
    entry.appIcon = app.icon;
    entry.hiddenByAppHide = (mode == DKMinimizeModeAppHide);
    entry.hiddenByOffscreenPark = (mode == DKMinimizeModePark);
    entry.pendingAXMinimize = (mode == DKMinimizeModeStage);
    entry.animating = YES;
    req.entry = entry;
    [self.entries addObject:entry];

    DKMinimizeStageState *stageState = nil;
    if (mode == DKMinimizeModeStage) {
        stageState = [[DKMinimizeStageState alloc] init];
        stageState.entry = entry;
        stageState.stage = stage;
        stageState.stageDoneSignal = stageDoneSignal;
        req.stageState = stageState;
    }

    // Mark the PID hidden-by-minimize BEFORE hiding so its Dock icon never dims for a frame.
    if (mode == DKMinimizeModeAppHide &&
        [self.delegate respondsToSelector:@selector(windowMinimizeManager:didChangeHiddenByMinimize:forPID:)]) {
        [self.delegate windowMinimizeManager:self didChangeHiddenByMinimize:YES forPID:pid];
    }
    if ([self.delegate respondsToSelector:@selector(windowMinimizeManager:didAddEntry:animated:)]) {
        [self.delegate windowMinimizeManager:self didAddEntry:entry animated:YES];
    }

    DKOrientation orient = [self.delegate respondsToSelector:@selector(windowMinimizeManagerDockOrientation:)]
        ? [self.delegate windowMinimizeManagerDockOrientation:self]
        : DKOrientationBottom;
    DKMinimizeEffect effect = [self.delegate respondsToSelector:@selector(windowMinimizeManagerEffect:)]
        ? [self.delegate windowMinimizeManagerEffect:self]
        : DKMinimizeEffectGenie;
    BOOL minimizeToApp = [self.delegate respondsToSelector:@selector(windowMinimizeManager:minimizesIntoAppTileForEntry:)]
        ? [self.delegate windowMinimizeManager:self minimizesIntoAppTileForEntry:entry]
        : ([self.delegate respondsToSelector:@selector(windowMinimizeManagerMinimizeToApp:)]
           ? [self.delegate windowMinimizeManagerMinimizeToApp:self]
           : NO);
    double durMs = DKResolveMinimizeDurationForEffectMs(effect, req.shiftHeld, req.controlHeld, req.optionHeld, req.commandHeld);

    __weak typeof(self) weakSelf = self;
    DKGenieAnimationSpec *spec = [[DKGenieAnimationSpec alloc] init];
    spec.preparedTexture = preparedTexture;
    spec.windowImage = preparedTexture ? NULL : snapshotCG;
    spec.srcRectQuartz = srcRectQ;
    spec.dstRectProvider = ^CGRect{
        __strong typeof(weakSelf) s = weakSelf;
        if (!s || ![s.delegate respondsToSelector:@selector(windowMinimizeManager:targetQuartzRectForEntry:)]) {
            return CGRectZero;
        }
        return [s.delegate windowMinimizeManager:s targetQuartzRectForEntry:entry];
    };
    spec.orientation = orient;
    spec.effect = effect;
    spec.minimizing = YES;
    spec.fadeOutAtEnd = minimizeToApp;
    spec.durationMs = durMs;
    spec.onProgress = ^(float progress) {
        __strong typeof(weakSelf) s = weakSelf;
        if (s && [s.delegate respondsToSelector:@selector(windowMinimizeManager:didUpdateAnimationProgress:forWindowID:)]) {
            [s.delegate windowMinimizeManager:s didUpdateAnimationProgress:progress forWindowID:wid];
        }
    };
    spec.completion = ^{
        __strong typeof(weakSelf) s = weakSelf;
        if (!s) return;
        if (stageState) {
            stageState.overlayDone = YES;
            [s maybeFinishStageMinimize:stageState];
        } else {
            [s markWindowID:wid inFlight:NO];
            entry.animating = NO;
            if ([s.delegate respondsToSelector:@selector(windowMinimizeManager:didUpdateEntry:)]) {
                [s.delegate windowMinimizeManager:s didUpdateEntry:entry];
            }
        }
    };

    // Start the Metal overlay FIRST so Frame 0 already covers the real window 1:1 BEFORE the
    // stage (which excludes that window) is presented underneath in onFirstFrame — zero blink!
    [self.genieOverlay playBatchAnimations:@[spec] onFirstFrame:^{
        __strong typeof(weakSelf) s = weakSelf;
        if (!s) {
            if (firstFrameSignal) dispatch_semaphore_signal(firstFrameSignal);
            return;
        }
        switch (mode) {
            case DKMinimizeModeStage:
                if (stage && !stageState.finished) {
                    [stage present];
                    [s.liveStages addObject:stage];
                }
                if (firstFrameSignal) dispatch_semaphore_signal(firstFrameSignal);
                break;
            case DKMinimizeModeAppHide: {
                [s recordHiddenAppRecoveryForPID:pid bundleIdentifier:entry.bundleIdentifier];
                BOOL hid = [app hide];
                if (!hid) {
                    AXUIElementRef appEl = AXUIElementCreateApplication(pid);
                    AXUIElementSetMessagingTimeout(appEl, 0.12f);
                    hid = (AXUIElementSetAttributeValue(appEl, kAXHiddenAttribute, kCFBooleanTrue) == kAXErrorSuccess);
                    CFRelease(appEl);
                }
                if (!(hid || app.isHidden)) {
                    [s clearHiddenAppRecoveryForPID:pid];
                    entry.hiddenByAppHide = NO;
                    if ([s.delegate respondsToSelector:@selector(windowMinimizeManager:didChangeHiddenByMinimize:forPID:)]) {
                        [s.delegate windowMinimizeManager:s didChangeHiddenByMinimize:NO forPID:pid];
                    }
                    entry.hiddenByOffscreenPark = YES;
                    [s parkEntryOnQueue:entry request:req];
                }
                break;
            }
            case DKMinimizeModePark:
                [s parkEntryOnQueue:entry request:req];
                break;
        }
    }];

    CGImageRelease(snapshotCG);
}

// main thread -> minimizeQueue -> main: corner-parks the window (legacy, last resort) without
// blocking the animation on Finder's ~70ms AX enumeration or the two recovery writes.
- (void)parkEntryOnQueue:(DKMinimizedWindowEntry *)entry request:(DKMinimizeRequest *)req {
    __weak typeof(self) weakSelf = self;
    dispatch_async(self.minimizeQueue, ^{
        __strong typeof(weakSelf) s = weakSelf;
        if (!s) return;
        CGPoint actualPark = CGPointZero;
        BOOL parked = [s parkWindowOffscreenWithID:req.wid pid:req.pid origRect:req.srcRectQ outActualParkPoint:&actualPark];
        dispatch_async(dispatch_get_main_queue(), ^{
            [s finishParkForEntry:entry request:req parked:parked parkPoint:actualPark stage:nil];
        });
    });
}

// main thread
- (void)finishParkForEntry:(DKMinimizedWindowEntry *)entry
                   request:(DKMinimizeRequest *)req
                    parked:(BOOL)parked
                 parkPoint:(CGPoint)parkPoint
                     stage:(nullable DKMinimizeStage *)stage {
    DKMinimizeStageState *st = (DKMinimizeStageState *)req.stageState;
    if (st) {
        st.finished = YES;
        st.stage = nil;
    }
    [self releaseStage:stage];
    entry.pendingAXMinimize = NO;
    if (parked) {
        entry.hiddenByAppHide = NO;
        entry.hiddenByOffscreenPark = YES;
        entry.parkedQuartzPoint = parkPoint;
        entry.parkedAt = CACurrentMediaTime();
        [self persistParkedWindowsRecovery];
        [self syncParkedFocusObserversOnMain];
        if (!entry.animating) {
            [self markWindowID:req.wid inFlight:NO];
        }
        if (st.stageDoneSignal) dispatch_semaphore_signal(st.stageDoneSignal);
        return;
    }
    // Rare: a non-movable window rejected every strategy. Cancel Cove's overlay first so the stock Dock
    // and Cove never double-animate, then let the system minimize it.
    [self.genieOverlay cancelAll];
    [self markWindowID:req.wid inFlight:NO];
    entry.hiddenByAppHide = NO;
    entry.hiddenByOffscreenPark = NO;
    entry.animating = NO;
    if ([self.delegate respondsToSelector:@selector(windowMinimizeManager:didUpdateEntry:)]) {
        [self.delegate windowMinimizeManager:self didUpdateEntry:entry];
    }
    if (st.stageDoneSignal) dispatch_semaphore_signal(st.stageDoneSignal);
    AXUIElementRef axWin = [self copyAXWindowForPID:req.pid windowID:req.wid expectedBounds:req.srcRectQ];
    if (axWin) {
        AXUIElementSetAttributeValue(axWin, kAXMinimizedAttribute, kCFBooleanTrue);
        CFRelease(axWin);
    }
}

// minimizeQueue: issues the real AXMinimized while the stage hides the stock Dock's animation,
// and waits until the stage is cleanly dismissed before starting any subsequent capture.
- (void)driveStageMinimizeOnQueue:(DKMinimizeRequest *)req
                            stage:(DKMinimizeStage *)stage
                         axWindow:(AXUIElementRef)axWin
                  stageDoneSignal:(nullable dispatch_semaphore_t)stageDoneSignal {
    DKMinimizedWindowEntry *entry = req.entry;
    DKMinimizeStageState *stageState = (DKMinimizeStageState *)req.stageState;
    double durSec = DKResolveMinimizeDurationForEffectMs(DKMinimizeEffectGenie,
                                                         req.shiftHeld,
                                                         req.controlHeld,
                                                         req.optionHeld,
                                                         req.commandHeld) / 1000.0;
    BOOL ok = NO;
    if (entry && axWin) {
        AXError err = AXUIElementSetAttributeValue(axWin, kAXMinimizedAttribute, kCFBooleanTrue);
        if (err == kAXErrorSuccess) {
            CFTimeInterval timeout = MAX(kDKStockAnimationTimeoutSec, durSec + 1.0);
            CFTimeInterval deadline = CACurrentMediaTime() + timeout;
            while (CACurrentMediaTime() < deadline) {
                if (!DKWindowOnScreenBounds(req.wid, NULL)) break;
                usleep(8000);
            }
            ok = DKAXCopyBool(axWin, kAXMinimizedAttribute);
        }
    }
    BOOL parked = NO;
    CGPoint parkPoint = CGPointZero;
    if (!ok && entry) {
        parked = [self parkWindowOffscreenWithID:req.wid pid:req.pid origRect:req.srcRectQ outActualParkPoint:&parkPoint];
    }
    if (axWin) CFRelease(axWin);

    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) s = weakSelf;
        if (!s) {
            if (stageDoneSignal) dispatch_semaphore_signal(stageDoneSignal);
            return;
        }
        if (!entry) {
            [s releaseStage:stage];
            [s markWindowID:req.wid inFlight:NO];
            if (stageDoneSignal) dispatch_semaphore_signal(stageDoneSignal);
            return;
        }
        if (ok) {
            entry.pendingAXMinimize = NO;
            entry.minimizedByAX = YES;
            if (stageState) {
                stageState.stockOK = YES;
                stageState.stockDone = YES;
                [s maybeFinishStageMinimize:stageState];
            } else {
                [s releaseStage:stage];
                [s markWindowID:req.wid inFlight:NO];
                if (stageDoneSignal) dispatch_semaphore_signal(stageDoneSignal);
            }
        } else {
            [s finishParkForEntry:entry request:req parked:parked parkPoint:parkPoint stage:stage];
        }
    });

    // Keep minimizeQueue synchronized with the active stage dismissal so a rapid second minimize
    // never captures this stage panel as part of the desktop still.
    if (stageDoneSignal) {
        double waitSec = MAX(1.2, durSec + 0.8);
        dispatch_semaphore_wait(stageDoneSignal, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(waitSec * NSEC_PER_SEC)));
    }
}


#pragma mark - In-Process Window Minimize (Cove Settings / Own NSWindows)

- (BOOL)minimizeInProcessWindow:(NSWindow *)window
                      shiftHeld:(BOOL)shiftHeld
                    controlHeld:(BOOL)controlHeld
                     optionHeld:(BOOL)optionHeld
                    commandHeld:(BOOL)commandHeld {
    if (!window) return NO;
    NSInteger wn = window.windowNumber;
    if (wn <= 0) return NO;
    CGWindowID wid = (CGWindowID)wn;
    if ([self entryForWindowID:wid] != nil) return YES;
    if ([self isWindowIDInFlight:wid]) return YES;

    NSRect wf = window.frame;
    if (wf.size.width < 20.0 || wf.size.height < 20.0) return NO;
    NSScreen *primary = NSScreen.screens.firstObject;
    CGFloat mainH = primary ? primary.frame.size.height : 1080.0;
    CGRect srcRectQ = CGRectMake(wf.origin.x, mainH - NSMaxY(wf), wf.size.width, wf.size.height);

    // Capture crisp 2x snapshot of Cove's own window (SLSHWCaptureWindowList first, view bitmap/fallback if headless).
    CGImageRef snapshotCG = [DKGenieOverlayController copyWindowSnapshotForWindowID:wid];
    if (!snapshotCG) {
        NSView *frameView = window.contentView.superview ?: window.contentView;
        if (frameView && frameView.bounds.size.width >= 20.0 && frameView.bounds.size.height >= 20.0) {
            NSBitmapImageRep *rep = [frameView bitmapImageRepForCachingDisplayInRect:frameView.bounds];
            if (rep) {
                [frameView cacheDisplayInRect:frameView.bounds toBitmapImageRep:rep];
                CGImageRef cg = rep.CGImage;
                if (cg) snapshotCG = CGImageRetain(cg);
            }
        }
    }
    NSRunningApplication *selfApp = NSRunningApplication.currentApplication;
    NSImage *appIcon = NSApp.applicationIconImage ?: selfApp.icon;
    NSString *appName = selfApp.localizedName ?: @"Cove";
    NSString *winTitle = (window.title.length > 0) ? window.title : appName;
    if (!snapshotCG) {
        snapshotCG = DKCreateFallbackWindowSnapshot(srcRectQ, appIcon, winTitle);
    }
    if (!snapshotCG) return NO;

    NSImage *thumbImg = [[NSImage alloc] initWithCGImage:snapshotCG
                                                    size:NSMakeSize(srcRectQ.size.width, srcRectQ.size.height)];
    DKMinimizedWindowEntry *entry = [[DKMinimizedWindowEntry alloc] init];
    entry.windowID = wid;
    entry.ownerPID = NSProcessInfo.processInfo.processIdentifier;
    entry.bundleIdentifier = selfApp.bundleIdentifier ?: @"com.william.cove";
    entry.appName = appName;
    entry.windowTitle = winTitle;
    entry.originalQuartzRect = srcRectQ;
    entry.thumbnailImage = thumbImg;
    entry.appIcon = appIcon;
    entry.hiddenBySelfWindow = YES;
    entry.selfWindow = window;
    entry.animating = YES;
    [self.entries addObject:entry];
    [self markWindowID:wid inFlight:YES];

    if ([self.delegate respondsToSelector:@selector(windowMinimizeManager:didAddEntry:animated:)]) {
        [self.delegate windowMinimizeManager:self didAddEntry:entry animated:YES];
    }

    DKOrientation orient = [self.delegate respondsToSelector:@selector(windowMinimizeManagerDockOrientation:)]
        ? [self.delegate windowMinimizeManagerDockOrientation:self]
        : DKOrientationBottom;
    DKMinimizeEffect effect = [self.delegate respondsToSelector:@selector(windowMinimizeManagerEffect:)]
        ? [self.delegate windowMinimizeManagerEffect:self]
        : DKMinimizeEffectGenie;
    BOOL fadesIntoAppTile = [self.delegate respondsToSelector:@selector(windowMinimizeManager:minimizesIntoAppTileForEntry:)]
        ? [self.delegate windowMinimizeManager:self minimizesIntoAppTileForEntry:entry]
        : ([self.delegate respondsToSelector:@selector(windowMinimizeManagerMinimizeToApp:)]
           ? [self.delegate windowMinimizeManagerMinimizeToApp:self]
           : NO);
    double durMs = DKResolveMinimizeDurationForEffectMs(effect, shiftHeld, controlHeld, optionHeld, commandHeld);

    CGRect initialDstQ = [self.delegate respondsToSelector:@selector(windowMinimizeManager:targetQuartzRectForEntry:)]
        ? [self.delegate windowMinimizeManager:self targetQuartzRectForEntry:entry]
        : CGRectZero;
    if (!self.running || initialDstQ.size.width < 2.0 || initialDstQ.size.height < 2.0) {
        [window orderOut:nil];
        [self markWindowID:wid inFlight:NO];
        entry.animating = NO;
        if ([self.delegate respondsToSelector:@selector(windowMinimizeManager:didUpdateEntry:)]) {
            [self.delegate windowMinimizeManager:self didUpdateEntry:entry];
        }
        CGImageRelease(snapshotCG);
        return YES;
    }

    __weak typeof(self) weakSelf = self;
    __weak NSWindow *weakWin = window;
    DKGenieAnimationSpec *spec = [[DKGenieAnimationSpec alloc] init];
    spec.windowImage = snapshotCG;
    spec.srcRectQuartz = srcRectQ;
    spec.dstRectProvider = ^CGRect{
        __strong typeof(weakSelf) s = weakSelf;
        if (!s || ![s.delegate respondsToSelector:@selector(windowMinimizeManager:targetQuartzRectForEntry:)]) {
            return CGRectZero;
        }
        return [s.delegate windowMinimizeManager:s targetQuartzRectForEntry:entry];
    };
    spec.orientation = orient;
    spec.effect = effect;
    spec.minimizing = YES;
    spec.fadeOutAtEnd = fadesIntoAppTile;
    spec.durationMs = durMs;
    spec.onProgress = ^(float progress) {
        __strong typeof(weakSelf) s = weakSelf;
        if (s && [s.delegate respondsToSelector:@selector(windowMinimizeManager:didUpdateAnimationProgress:forWindowID:)]) {
            [s.delegate windowMinimizeManager:s didUpdateAnimationProgress:progress forWindowID:wid];
        }
    };
    spec.completion = ^{
        __strong typeof(weakSelf) s = weakSelf;
        if (!s) return;
        [s markWindowID:wid inFlight:NO];
        entry.animating = NO;
        if ([s.delegate respondsToSelector:@selector(windowMinimizeManager:didUpdateEntry:)]) {
            [s.delegate windowMinimizeManager:s didUpdateEntry:entry];
        }
    };

    [self.genieOverlay playBatchAnimations:@[spec] onFirstFrame:^{
        [weakWin orderOut:nil];
    }];
    CGImageRelease(snapshotCG);
    return YES;
}

- (void)removeMinimizedEntryForInProcessWindow:(NSWindow *)window animated:(BOOL)animated {
    if (!window) return;
    NSInteger wn = window.windowNumber;
    if (wn <= 0) return;
    DKMinimizedWindowEntry *entry = [self entryForWindowID:(CGWindowID)wn];
    if (entry && entry.hiddenBySelfWindow) {
        [self markWindowID:entry.windowID inFlight:NO];
        [self removeEntryLocally:entry animated:animated];
    }
}

#pragma mark - Un-Minimize Flow (Synchronized Single & Simultaneous Multi-Window Reverse Genie)

- (BOOL)restoreMinimizedWindowWithID:(CGWindowID)windowID
                           shiftHeld:(BOOL)shiftHeld
                         controlHeld:(BOOL)controlHeld {
    DKMinimizedWindowEntry *entry = [self entryForWindowID:windowID];
    if (!entry) return NO;
    if ([self isWindowIDInFlight:windowID]) return NO;
    if (entry.pendingAXMinimize) return NO;

    NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:entry.ownerPID];
    if (!app || app.isTerminated) {
        [self removeEntryLocally:entry animated:YES];
        return NO;
    }
    return [self restoreBatchEntries:@[entry] forApp:app shiftHeld:shiftHeld controlHeld:controlHeld];
}

// Restores 1 or N minimized windows of `app` simultaneously on the exact same Metal frame & VSync.
// When any window uses AXMinimized and DKMinimizeStage is available, ONE shared stage covers all N
// windows while Cove plays all N reverse Genie animations together in 500ms, holding crisp Retina
// snapshots until the hidden stock Dock finishes restoring every real window.
- (BOOL)restoreBatchEntries:(NSArray<DKMinimizedWindowEntry *> *)rawEntries
                     forApp:(NSRunningApplication *)app
                  shiftHeld:(BOOL)shiftHeld
                controlHeld:(BOOL)controlHeld {
    if (rawEntries.count == 0 || !app || app.isTerminated) return NO;

    NSScreen *scr = NSScreen.mainScreen ?: NSScreen.screens.firstObject;
    CGFloat screenScale = (scr && scr.backingScaleFactor > 0.0) ? scr.backingScaleFactor : 2.0;

    NSMutableArray<DKBatchRestoreItem *> *items = [NSMutableArray arrayWithCapacity:rawEntries.count];
    BOOL anyAX = NO;
    BOOL anyAppHide = NO;
    BOOL anyParked = NO;
    BOOL anySelfWindow = NO;

    for (DKMinimizedWindowEntry *entry in rawEntries) {
        if (entry.pendingAXMinimize || [self isWindowIDInFlight:entry.windowID]) continue;

        CGRect tileRectQ = [self.delegate respondsToSelector:@selector(windowMinimizeManager:targetQuartzRectForEntry:)]
            ? [self.delegate windowMinimizeManager:self targetQuartzRectForEntry:entry]
            : CGRectZero;

        CGImageRef imgCG = NULL;
        if (entry.thumbnailImage) {
            NSRect r = NSMakeRect(0, 0,
                                  MAX(1.0, entry.originalQuartzRect.size.width),
                                  MAX(1.0, entry.originalQuartzRect.size.height));
            CGImageRef tmp = [entry.thumbnailImage CGImageForProposedRect:&r context:nil hints:nil];
            if (tmp) imgCG = CGImageRetain(tmp);
        }

        CGRect origRect = DKReconcileRectWithSnapshot(entry.originalQuartzRect, imgCG, screenScale);
        entry.originalQuartzRect = origRect;

        if (entry.hiddenBySelfWindow) {
            anySelfWindow = YES;
        } else if (entry.hiddenByOffscreenPark) {
            anyParked = YES;
            [self recordPendingRecoveryForWindowID:entry.windowID
                                               pid:entry.ownerPID
                                  bundleIdentifier:entry.bundleIdentifier
                                      originalRect:origRect
                                       parkedPoint:entry.parkedQuartzPoint
                                           retries:0];
        } else if (entry.hiddenByAppHide) {
            anyAppHide = YES;
        } else {
            anyAX = YES;
        }

        DKBatchRestoreItem *item = [[DKBatchRestoreItem alloc] init];
        item.entry = entry;
        item.origRectQ = origRect;
        item.tileRectQ = tileRectQ;
        item.holdImage = imgCG; // transfers +1 ownership to DKBatchRestoreItem
        [items addObject:item];
    }

    if (items.count == 0) return NO;
    if (anyParked) {
        [self persistParkedWindowsRecovery];
    }

    // Resolve fadeOutAtEnd BEFORE removing the minimized tiles (while tile presence is known).
    DKMinimizedWindowEntry *firstEntry = items.firstObject.entry;
    BOOL minimizeToApp = [self.delegate respondsToSelector:@selector(windowMinimizeManager:minimizesIntoAppTileForEntry:)]
        ? [self.delegate windowMinimizeManager:self minimizesIntoAppTileForEntry:firstEntry]
        : ([self.delegate respondsToSelector:@selector(windowMinimizeManagerMinimizeToApp:)]
           ? [self.delegate windowMinimizeManagerMinimizeToApp:self]
           : NO);

    // Mark ALL N windows in-flight and remove their tiles cleanly BEFORE kicking off background work.
    for (DKBatchRestoreItem *item in items) {
        [self markWindowID:item.entry.windowID inFlight:YES];
        [self.entries removeObject:item.entry];
        if ([self.delegate respondsToSelector:@selector(windowMinimizeManager:didRemoveEntryWithWindowID:animated:)]) {
            [self.delegate windowMinimizeManager:self didRemoveEntryWithWindowID:item.entry.windowID animated:YES];
        }
    }

    DKOrientation orient = [self.delegate respondsToSelector:@selector(windowMinimizeManagerDockOrientation:)]
        ? [self.delegate windowMinimizeManagerDockOrientation:self]
        : DKOrientationBottom;
    DKMinimizeEffect effect = [self.delegate respondsToSelector:@selector(windowMinimizeManagerEffect:)]
        ? [self.delegate windowMinimizeManagerEffect:self]
        : DKMinimizeEffectGenie;
    double durMs = DKResolveMinimizeDurationForEffectMs(effect, shiftHeld, controlHeld, NO, NO);
    double durSec = durMs / 1000.0;

    // Legacy non-AX pure Cove-owned batch (in-process Cove windows, or app-hide / parked when Screen Recording is off)
    if (!anyAX && (anyAppHide || anyParked || anySelfWindow)) {
        return [self restorePureLegacyBatchItems:items
                                          forApp:app
                                     orientation:orient
                                          effect:effect
                                   minimizeToApp:minimizeToApp
                                      durationMs:durMs];
    }

    DKMinimizeRequest *dockInfo = [[DKMinimizeRequest alloc] init];
    [self fillDockInfoForRequest:dockInfo];

    pid_t pid = app.processIdentifier;
    dispatch_semaphore_t stageDone = dispatch_semaphore_create(0);

    DKBatchRestoreState *state = [[DKBatchRestoreState alloc] init];
    state.items = items;
    state.app = app;
    state.stageDoneSignal = stageDone;

    __weak typeof(self) weakSelf = self;
    dispatch_async(self.minimizeQueue, ^{
        __strong typeof(weakSelf) s = weakSelf;
        if (!s) {
            dispatch_semaphore_signal(stageDone);
            return;
        }

        // Prepare stage, ONE batch AX lookup, and ALL N Metal textures IN PARALLEL (~22ms total!).
        NSMutableArray<NSNumber *> *axWIDs = [NSMutableArray arrayWithCapacity:items.count];
        NSMutableDictionary<NSNumber *, NSValue *> *expectedRects = [NSMutableDictionary dictionaryWithCapacity:items.count];
        for (DKBatchRestoreItem *item in items) {
            if (!item.entry.hiddenByAppHide && !item.entry.hiddenByOffscreenPark) {
                [axWIDs addObject:@(item.entry.windowID)];
                expectedRects[@(item.entry.windowID)] = [NSValue valueWithRect:NSRectFromCGRect(item.origRectQ)];
            }
        }

        __block NSDictionary<NSNumber *, id> *axMap = @{};
        __block DKMinimizeStage *stage = nil;
        dispatch_queue_t prepQ = dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0);
        dispatch_group_t prepGrp = dispatch_group_create();

        if (axWIDs.count > 0) {
            dispatch_group_async(prepGrp, prepQ, ^{
                axMap = [s copyAXWindowsForPID:pid windowIDs:axWIDs expectedRects:expectedRects timeout:0.35f];
            });
        }
        if ([DKMinimizeStage isAvailable]) {
            dispatch_group_async(prepGrp, prepQ, ^{
                stage = [DKMinimizeStage captureExcludingWindowID:kCGNullWindowID
                                                     excludedRect:CGRectZero
                                                     dockWindowID:dockInfo.dockWindowID
                                                    dockPatchRect:dockInfo.dockRectQ];
            });
        }
        for (DKBatchRestoreItem *item in items) {
            if (item.holdImage) {
                dispatch_group_async(prepGrp, prepQ, ^{
                    item.preparedTexture = [s.genieOverlay prepareTextureFromCGImage:item.holdImage];
                });
            }
        }
        dispatch_group_wait(prepGrp, DISPATCH_TIME_FOREVER);

        dispatch_semaphore_t firstFrame = dispatch_semaphore_create(0);

        dispatch_async(dispatch_get_main_queue(), ^{
            state.stage = stage;
            if (stage) {
                [stage present];
                [s.liveStages addObject:stage];
            }

            NSMutableArray<DKGenieAnimationSpec *> *specs = [NSMutableArray arrayWithCapacity:items.count];
            for (DKBatchRestoreItem *item in items) {
                BOOL canAnim = (stage != nil &&
                                (item.preparedTexture != nil || item.holdImage != NULL) &&
                                item.tileRectQ.size.width >= 2.0 &&
                                item.origRectQ.size.width >= 20.0);
                if (!canAnim) {
                    item.overlayDone = YES;
                    continue;
                }
                CGRect fixedTileQ = item.tileRectQ;
                DKGenieAnimationSpec *spec = [[DKGenieAnimationSpec alloc] init];
                spec.preparedTexture = item.preparedTexture;
                spec.windowImage = item.preparedTexture ? NULL : item.holdImage;
                spec.srcRectQuartz = item.origRectQ;
                spec.dstRectProvider = ^CGRect{ return fixedTileQ; };
                spec.orientation = orient;
                spec.effect = effect;
                spec.minimizing = NO;
                spec.fadeOutAtEnd = minimizeToApp;
                spec.durationMs = durMs;
                spec.completion = ^{
                    item.overlayDone = YES;
                    if (!state.stockDone && !item.holdAdded && state.stage.presented && item.holdImage) {
                        [state.stage holdSnapshot:item.holdImage atQuartzRect:item.origRectQ];
                        item.holdAdded = YES;
                    }
                    [s maybeFinishBatchRestore:state];
                };
                [specs addObject:spec];
            }

            if (specs.count == 0) {
                dispatch_semaphore_signal(firstFrame);
                [s maybeFinishBatchRestore:state];
                return;
            }
            [s.genieOverlay playBatchAnimations:specs onFirstFrame:^{
                dispatch_semaphore_signal(firstFrame);
            }];
        });

        dispatch_semaphore_wait(firstFrame, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)));

        // Unhide if the app was hidden (handles mixed legacy hiddenByAppHide or external hide)
        if (anyAppHide || app.isHidden) {
            if ([app unhide] || !app.isHidden) {
                [s clearHiddenAppRecoveryForPID:pid];
            }
        }

        // Restore any mixed legacy parked windows cleanly behind the stage
        NSArray<NSValue *> *screens = anyParked ? DKCurrentQuartzScreens() : nil;
        NSUInteger count = items.count;
        CGWindowID *wids = (CGWindowID *)calloc(count, sizeof(CGWindowID));
        CGSize *expSizes = (CGSize *)calloc(count, sizeof(CGSize));
        BOOL *waitMask = (BOOL *)calloc(count, sizeof(BOOL));
        BOOL *settled = (BOOL *)calloc(count, sizeof(BOOL));
        BOOL *axOKs = (BOOL *)calloc(count, sizeof(BOOL));
        NSUInteger activeAXCount = 0;

        for (NSUInteger i = 0; i < count; ++i) {
            DKBatchRestoreItem *item = items[i];
            DKMinimizedWindowEntry *e = item.entry;
            wids[i] = e.windowID;
            expSizes[i] = item.origRectQ.size;

            if (e.hiddenByAppHide) {
                axOKs[i] = !app.isHidden;
                continue;
            }
            if (e.hiddenByOffscreenPark) {
                BOOL gone = NO;
                BOOL ok = [s restoreParkedWindowVerifiedWithPID:e.ownerPID
                                                       windowID:e.windowID
                                               bundleIdentifier:e.bundleIdentifier
                                                   originalRect:item.origRectQ
                                                    parkedPoint:e.parkedQuartzPoint
                                                        screens:screens
                                              outConclusiveGone:&gone];
                axOKs[i] = (ok || gone);
                if (ok || gone) {
                    [s markWindowID:e.windowID parked:NO];
                    os_unfair_lock_lock(&s->_recoveryLock);
                    [s.pendingRecoveryByWID removeObjectForKey:@(e.windowID)];
                    [s.restoreRetryCountByWID removeObjectForKey:@(e.windowID)];
                    os_unfair_lock_unlock(&s->_recoveryLock);
                }
                continue;
            }

            id axObj = axMap[@(e.windowID)];
            if (axObj) {
                AXUIElementRef axWin = (__bridge AXUIElementRef)axObj;
                if (!DKAXCopyBool(axWin, kAXMinimizedAttribute)) {
                    axOKs[i] = YES;
                } else if (AXUIElementSetAttributeValue(axWin, kAXMinimizedAttribute, kCFBooleanFalse) == kAXErrorSuccess) {
                    waitMask[i] = YES;
                    activeAXCount++;
                }
            }
        }

        if (activeAXCount > 0) {
            CFTimeInterval waitBudget = MIN(6.5, MAX(kDKStockAnimationTimeoutSec,
                                                     MAX(durSec + 1.0, 0.9 + 0.55 * (double)activeAXCount)));
            DKWaitForBatchWindowsSettledOnScreen(wids, expSizes, waitMask, count, waitBudget, 3, settled);
        }

        // Raise all restored windows in exact back-to-front Z-order matching the Genie & hold layers.
        AXUIElementRef appEl = AXUIElementCreateApplication(pid);
        AXUIElementSetMessagingTimeout(appEl, 0.15f);
        AXUIElementSetAttributeValue(appEl, kAXFrontmostAttribute, kCFBooleanTrue);
        CFRelease(appEl);

        AXUIElementRef topAX = NULL;
        for (NSUInteger i = 0; i < count; ++i) {
            DKBatchRestoreItem *item = items[i];
            id axObj = axMap[@(item.entry.windowID)];
            if (waitMask[i]) {
                BOOL ok = settled[i] || (axObj && !DKAXCopyBool((__bridge AXUIElementRef)axObj, kAXMinimizedAttribute));
                axOKs[i] = ok;
            }
            if (axOKs[i] && axObj) {
                AXUIElementRef axWin = (__bridge AXUIElementRef)axObj;
                AXUIElementPerformAction(axWin, kAXRaiseAction);
                topAX = axWin;
            }
        }
        if (topAX) {
            AXUIElementSetAttributeValue(topAX, kAXMainAttribute, kCFBooleanTrue);
            AXUIElementPerformAction(topAX, kAXRaiseAction);
        }

        NSMutableArray<NSNumber *> *okFlags = [NSMutableArray arrayWithCapacity:count];
        for (NSUInteger i = 0; i < count; ++i) {
            [okFlags addObject:@(axOKs[i])];
        }
        free(wids);
        free(expSizes);
        free(waitMask);
        free(settled);
        free(axOKs);

        if (anyParked) {
            [s persistParkedWindowsRecovery];
        }

        dispatch_async(dispatch_get_main_queue(), ^{
            for (NSUInteger i = 0; i < items.count && i < okFlags.count; ++i) {
                items[i].axOK = okFlags[i].boolValue;
            }
            state.stockDone = YES;
            [s maybeFinishBatchRestore:state];
        });

        double doneWait = MAX(1.5, durSec + 0.8);
        dispatch_semaphore_wait(stageDone, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(doneWait * NSEC_PER_SEC)));
    });
    return YES;
}

// Fallback simultaneous batch restore when Screen Recording is off (pure app-hide / parked windows).
- (BOOL)restorePureLegacyBatchItems:(NSArray<DKBatchRestoreItem *> *)items
                             forApp:(NSRunningApplication *)app
                        orientation:(DKOrientation)orient
                             effect:(DKMinimizeEffect)effect
                      minimizeToApp:(BOOL)minimizeToApp
                         durationMs:(double)durMs {
    if (!self.running) {
        for (DKBatchRestoreItem *item in items) {
            [self markWindowID:item.entry.windowID inFlight:NO];
            [self revealRealWindowForEntry:item.entry app:app];
        }
        return YES;
    }
    __weak typeof(self) weakSelf = self;
    dispatch_queue_t prepQ = dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0);
    dispatch_async(prepQ, ^{
        __strong typeof(weakSelf) s = weakSelf;
        if (!s) return;
        dispatch_group_t grp = dispatch_group_create();
        for (DKBatchRestoreItem *item in items) {
            if (item.holdImage) {
                dispatch_group_async(grp, prepQ, ^{
                    item.preparedTexture = [s.genieOverlay prepareTextureFromCGImage:item.holdImage];
                });
            }
        }
        dispatch_group_wait(grp, DISPATCH_TIME_FOREVER);

        dispatch_async(dispatch_get_main_queue(), ^{
            NSMutableArray<DKGenieAnimationSpec *> *specs = [NSMutableArray arrayWithCapacity:items.count];
            for (DKBatchRestoreItem *item in items) {
                if ((!item.preparedTexture && !item.holdImage) ||
                    item.tileRectQ.size.width < 2.0 ||
                    item.origRectQ.size.width < 20.0) {
                    [s markWindowID:item.entry.windowID inFlight:NO];
                    [s revealRealWindowForEntry:item.entry app:app];
                    continue;
                }
                CGRect fixedTileQ = item.tileRectQ;
                DKGenieAnimationSpec *spec = [[DKGenieAnimationSpec alloc] init];
                spec.preparedTexture = item.preparedTexture;
                spec.windowImage = item.preparedTexture ? NULL : item.holdImage;
                spec.srcRectQuartz = item.origRectQ;
                spec.dstRectProvider = ^CGRect{ return fixedTileQ; };
                spec.orientation = orient;
                spec.effect = effect;
                spec.minimizing = NO;
                spec.fadeOutAtEnd = minimizeToApp;
                spec.durationMs = durMs;
                spec.completion = ^{
                    [s markWindowID:item.entry.windowID inFlight:NO];
                    [s revealRealWindowForEntry:item.entry app:app];
                };
                [specs addObject:spec];
            }
            if (specs.count > 0) {
                [s.genieOverlay playBatchAnimations:specs onFirstFrame:nil];
            }
        });
    });
    return YES;
}

// main thread
- (void)maybeFinishBatchRestore:(DKBatchRestoreState *)state {
    if (!state || state.finished) return;
    if (!state.stockDone) return;
    for (DKBatchRestoreItem *item in state.items) {
        if (!item.overlayDone) return;
    }

    state.finished = YES;
    [self releaseStage:state.stage];
    state.stage = nil;

    NSRunningApplication *app = state.app;
    BOOL anyOK = NO;
    for (DKBatchRestoreItem *item in state.items) {
        DKMinimizedWindowEntry *entry = item.entry;
        if (entry.hiddenByAppHide && entry.ownerPID > 0 &&
            [self.delegate respondsToSelector:@selector(windowMinimizeManager:didChangeHiddenByMinimize:forPID:)]) {
            [self.delegate windowMinimizeManager:self didChangeHiddenByMinimize:NO forPID:entry.ownerPID];
        }
        [self markWindowID:entry.windowID inFlight:NO];
        if (item.holdImage) {
            CGImageRelease(item.holdImage);
            item.holdImage = NULL;
        }
        item.preparedTexture = nil;

        if (item.axOK) {
            anyOK = YES;
        } else if (app && !app.isTerminated && entry.minimizedByAX) {
            // Only re-add if the window truly refused unminimize and is still minimized.
            AXUIElementRef check = [self copyAXWindowForPID:entry.ownerPID
                                                   windowID:entry.windowID
                                             expectedBounds:CGRectZero
                                                    timeout:0.06f];
            BOOL stillMin = (check != NULL) && DKAXCopyBool(check, kAXMinimizedAttribute);
            if (check) CFRelease(check);
            if (stillMin) {
                entry.animating = NO;
                [self.entries addObject:entry];
                if ([self.delegate respondsToSelector:@selector(windowMinimizeManager:didAddEntry:animated:)]) {
                    [self.delegate windowMinimizeManager:self didAddEntry:entry animated:YES];
                }
            }
        }
    }

    if (anyOK && app && !app.isTerminated) {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
        [app activateWithOptions:(NSApplicationActivateAllWindows | NSApplicationActivateIgnoringOtherApps)];
#pragma clang diagnostic pop
    }

    if (state.stageDoneSignal) {
        dispatch_semaphore_signal(state.stageDoneSignal);
    }
}

- (void)revealRealWindowForEntry:(DKMinimizedWindowEntry *)entry app:(NSRunningApplication *)app {
    if (entry.hiddenBySelfWindow) {
        NSWindow *sw = entry.selfWindow;
        if (sw) {
            if (sw.isMiniaturized) {
                [sw deminiaturize:nil];
            }
            [NSApp activateIgnoringOtherApps:YES];
            [sw makeKeyAndOrderFront:nil];
        }
        return;
    }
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
    NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
    if (!app || app.isTerminated) {
        for (DKMinimizedWindowEntry *e in matches) {
            [self removeEntryLocally:e animated:YES];
        }
        return NO;
    }
    return [self restoreBatchEntries:matches forApp:app shiftHeld:shiftHeld controlHeld:controlHeld];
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

    // 1. Cache visible window rects & classify PIDs that either have off-screen Layer-0 windows
    //    (candidates for external AXMinimized) or stale yellow-button caches (avoiding idle AX IPC!).
    NSSet<NSNumber *> *inFlight = [self snapshotInFlightWindowIDs];
    NSSet<NSNumber *> *parked = [self snapshotParkedWindowIDs];
    NSMutableSet<NSNumber *> *offscreenLayer0PIDs = [NSMutableSet set];
    NSMutableSet<NSNumber *> *staleButtonCachePIDs = [NSMutableSet set];
    NSMutableDictionary<NSNumber *, NSValue *> *liveLayer0BoundsByWID = [NSMutableDictionary dictionary];
    double nowMedia = CACurrentMediaTime();
    CFArrayRef allWins = CGWindowListCopyWindowInfo(kCGWindowListOptionAll, kCGNullWindowID);
    if (allWins) {
        NSArray<NSDictionary *> *wins = (__bridge NSArray<NSDictionary *> *)allWins;
        for (NSDictionary *w in wins) {
            if (!DKIsMinimizableCGWindowLayer([w[(id)kCGWindowLayer] integerValue])) continue;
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
            BOOL isOnscreen = [w[(id)kCGWindowIsOnscreen] boolValue];
            if (ownerPID > 0 && ownerPID != selfPID) {
                if (!isOnscreen) {
                    [offscreenLayer0PIDs addObject:@(ownerPID)];
                } else if (wid != kCGNullWindowID && ![parked containsObject:@(wid)]) {
                    os_unfair_lock_lock(&_cacheLock);
                    DKCachedMinButtonInfo *ex = self.buttonCacheByWID[@(wid)];
                    BOOL fresh = (ex != nil &&
                                  (nowMedia - ex.cachedAt) < 30.0 &&
                                  fabs(ex.windowBounds.origin.x - b.origin.x) <= 2.0 &&
                                  fabs(ex.windowBounds.origin.y - b.origin.y) <= 2.0 &&
                                  fabs(ex.windowBounds.size.width - b.size.width) <= 2.0);
                    os_unfair_lock_unlock(&_cacheLock);
                    if (!fresh) {
                        [staleButtonCachePIDs addObject:@(ownerPID)];
                    }
                }
            }
            // Never cache warped mid-animation CGWindowBounds while Cove is minimizing/restoring wid.
            if (isOnscreen &&
                wid != kCGNullWindowID &&
                ![inFlight containsObject:@(wid)]) {
                self.recentBoundsByWID[@(wid)] = [NSValue valueWithRect:NSRectFromCGRect(b)];
            }
        }
        CFRelease(allWins);
    }

    // 2. Discover AXMinimized windows & refresh stale yellow-button caches ONLY for PIDs that
    //    actually have offscreen windows or moved/expired button caches (avoids enumerating all
    //    runningApplications through LaunchServices when idle!).
    NSMutableDictionary<NSNumber *, NSDictionary *> *axMinMap = [NSMutableDictionary dictionary];
    NSMutableSet<NSNumber *> *candidatePIDs = [offscreenLayer0PIDs mutableCopy];
    [candidatePIDs unionSet:staleButtonCachePIDs];
    for (NSNumber *pidNum in candidatePIDs) {
        pid_t pid = (pid_t)pidNum.intValue;
        if (pid <= 0 || pid == selfPID) continue;
        NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
        if (!app || app.isTerminated || DKIsProtectedSystemProcess(app)) continue;
        if (app.activationPolicy == NSApplicationActivationPolicyProhibited) continue;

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
                                      (CACurrentMediaTime() - ex.cachedAt) < 30.0 &&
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
        // Belt-and-suspenders Cmd+~ check: if AXFocusedWindow landed on a Cove off-screen parked window,
        // auto-restore it back to its original frame so keyboard focus is never trapped off-screen.
        if (parked.count > 0) {
            CFTypeRef focusedVal = NULL;
            if (AXUIElementCopyAttributeValue(appEl, kAXFocusedWindowAttribute, &focusedVal) == kAXErrorSuccess && focusedVal) {
                CGWindowID fwid = DKWindowIDFromAXWindow((AXUIElementRef)focusedVal);
                CFRelease(focusedVal);
                if (fwid != kCGNullWindowID && [parked containsObject:@(fwid)]) {
                    [self handleFocusedWindowChangedForPID:pid focusedWindowID:fwid];
                }
            }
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
        if (e.hiddenBySelfWindow) {
            NSWindow *sw = e.selfWindow;
            if (!sw || sw.isVisible) {
                [self removeEntryLocally:e animated:YES];
            }
            continue;
        }
        if (e.hiddenByAppHide || e.animating || e.pendingAXMinimize) continue;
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
    NSScreen *scr = NSScreen.mainScreen ?: NSScreen.screens.firstObject;
    CGFloat screenScale = (scr && scr.backingScaleFactor > 0.0) ? scr.backingScaleFactor : 2.0;
    for (NSNumber *widNum in axMinMap) {
        CGWindowID wid = (CGWindowID)widNum.unsignedIntValue;
        if ([self entryForWindowID:wid] != nil) continue;
        if ([self isWindowIDInFlight:wid]) continue;

        NSDictionary *info = axMinMap[widNum];
        pid_t pid = (pid_t)[info[@"pid"] intValue];
        NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];

        CGImageRef snapCG = [DKGenieOverlayController copyWindowSnapshotForWindowID:wid];
        CGRect origRect = DKReconcileRectWithSnapshot(NSRectToCGRect([info[@"rect"] rectValue]), snapCG, screenScale);
        NSImage *thumb = nil;
        if (snapCG) {
            CGSize thumbSz = (origRect.size.width >= 20.0 && origRect.size.height >= 20.0)
                ? origRect.size
                : NSMakeSize(CGImageGetWidth(snapCG) / screenScale, CGImageGetHeight(snapCG) / screenScale);
            thumb = [[NSImage alloc] initWithCGImage:snapCG size:thumbSz];
            CGImageRelease(snapCG);
        }

        DKMinimizedWindowEntry *entry = [[DKMinimizedWindowEntry alloc] init];
        entry.windowID = wid;
        entry.ownerPID = pid;
        entry.bundleIdentifier = info[@"bid"] ?: @"";
        entry.appName = info[@"appName"] ?: @"App";
        entry.windowTitle = info[@"title"] ?: entry.appName;
        entry.originalQuartzRect = origRect;
        entry.thumbnailImage = thumb;
        entry.appIcon = app.icon;
        entry.hiddenByAppHide = NO;
        entry.minimizedByAX = YES;
        entry.animating = NO;
        [self.entries addObject:entry];

        if ([self.delegate respondsToSelector:@selector(windowMinimizeManager:didAddEntry:animated:)]) {
            [self.delegate windowMinimizeManager:self didAddEntry:entry animated:YES];
        }
    }
    [self syncParkedFocusObserversOnMain];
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
