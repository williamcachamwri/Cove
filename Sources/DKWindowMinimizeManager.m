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
    (void)defaultVal;
    if (!el) return NO;
    CFTypeRef val = NULL;
    if (AXUIElementCopyAttributeValue(el, attr, &val) != kAXErrorSuccess || !val) return NO;
    BOOL b = (CFGetTypeID(val) == CFBooleanGetTypeID()) ? CFBooleanGetValue((CFBooleanRef)val) : NO;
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

    return (NSInteger)onScreenWIDs.count;
}

