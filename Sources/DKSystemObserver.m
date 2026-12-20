#import "DKSystemObserver.h"
#import <ApplicationServices/ApplicationServices.h>
#import <CoreGraphics/CoreGraphics.h>
#import <dlfcn.h>
#import <math.h>
#import <math.h>

typedef int32_t (*DKCGSDefaultConnFn)(void);
typedef Boolean (*DKCGSEventIsAppUnresponsiveFn)(int32_t cid, const ProcessSerialNumber *psn);
typedef OSStatus (*DKGetProcessForPIDFn)(pid_t pid, ProcessSerialNumber *psn);

static BOOL DKCheckProcessUnresponsiveCGS(pid_t pid) {
    if (pid <= 0) return NO;
    static DKCGSDefaultConnFn sConnFn = NULL;
    static DKCGSEventIsAppUnresponsiveFn sUnrespFn = NULL;
    static DKGetProcessForPIDFn sPsnFn = NULL;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        sConnFn = (DKCGSDefaultConnFn)dlsym(RTLD_DEFAULT, "CGSDefaultConnectionForThread");
        if (!sConnFn) {
            sConnFn = (DKCGSDefaultConnFn)dlsym(RTLD_DEFAULT, "_CGSDefaultConnection");
        }
        sUnrespFn = (DKCGSEventIsAppUnresponsiveFn)dlsym(RTLD_DEFAULT, "CGSEventIsAppUnresponsive");
        sPsnFn = (DKGetProcessForPIDFn)dlsym(RTLD_DEFAULT, "GetProcessForPID");
    });
    if (!sConnFn || !sUnrespFn || !sPsnFn) return NO;
    ProcessSerialNumber psn = { 0, kNoProcess };
    if (sPsnFn(pid, &psn) != noErr) return NO;
    int32_t cid = sConnFn();
    if (cid == 0) return NO;
    return sUnrespFn(cid, &psn) ? YES : NO;
}

static float DKCopyAXFloatAttribute(AXUIElementRef element, CFStringRef attr, BOOL *outFound) {
    if (outFound) *outFound = NO;
    CFTypeRef val = NULL;
    if (AXUIElementCopyAttributeValue(element, attr, &val) != kAXErrorSuccess || !val) {
        return -1.0f;
    }
    float out = -1.0f;
    if (CFGetTypeID(val) == CFNumberGetTypeID()) {
        if (CFNumberGetValue((CFNumberRef)val, kCFNumberFloatType, &out) && isfinite(out)) {
            if (outFound) *outFound = YES;
        }
    }
    CFRelease(val);
    return out;
}

static NSString * _Nullable DKCopyAXStringAttribute(AXUIElementRef element, CFStringRef attr) {
    CFTypeRef val = NULL;
    if (AXUIElementCopyAttributeValue(element, attr, &val) != kAXErrorSuccess || !val) {
        return nil;
    }
    NSString *result = nil;
    if (CFGetTypeID(val) == CFStringGetTypeID()) {
        result = [(__bridge NSString *)val copy];
    }
    CFRelease(val);
    return result;
}

static BOOL DKCopyAXBoolAttribute(AXUIElementRef element, CFStringRef attr) {
    CFTypeRef val = NULL;
    if (AXUIElementCopyAttributeValue(element, attr, &val) != kAXErrorSuccess || !val) {
        return NO;
    }
    BOOL result = NO;
    if (CFGetTypeID(val) == CFBooleanGetTypeID()) {
        result = CFBooleanGetValue((CFBooleanRef)val);
    }
    CFRelease(val);
    return result;
}

static BOOL DKCopyAXPointAttribute(AXUIElementRef element, CFStringRef attr, CGPoint *outPt) {
    CFTypeRef val = NULL;
    if (AXUIElementCopyAttributeValue(element, attr, &val) != kAXErrorSuccess || !val) {
        return NO;
    }
    BOOL ok = NO;
    if (CFGetTypeID(val) == AXValueGetTypeID() && AXValueGetType((AXValueRef)val) == kAXValueTypeCGPoint) {
        ok = AXValueGetValue((AXValueRef)val, kAXValueTypeCGPoint, outPt);
    }
    CFRelease(val);
    return ok;
}

static BOOL DKCopyAXSizeAttribute(AXUIElementRef element, CFStringRef attr, CGSize *outSz) {
    CFTypeRef val = NULL;
    if (AXUIElementCopyAttributeValue(element, attr, &val) != kAXErrorSuccess || !val) {
        return NO;
    }
    BOOL ok = NO;
    if (CFGetTypeID(val) == AXValueGetTypeID() && AXValueGetType((AXValueRef)val) == kAXValueTypeCGSize) {
        ok = AXValueGetValue((AXValueRef)val, kAXValueTypeCGSize, outSz);
    }
    CFRelease(val);
    return ok;
}

static NSURL * _Nullable DKCopyAXURLAttribute(AXUIElementRef element, CFStringRef attr) {
    CFTypeRef val = NULL;
    if (AXUIElementCopyAttributeValue(element, attr, &val) != kAXErrorSuccess || !val) {
        return nil;
    }
    NSURL *result = nil;
    if (CFGetTypeID(val) == CFURLGetTypeID()) {
        result = [(__bridge NSURL *)val copy];
    } else if (CFGetTypeID(val) == CFStringGetTypeID()) {
        result = [NSURL URLWithString:(__bridge NSString *)val];
    }
    CFRelease(val);
    return result;
}

static NSString * _Nullable DKBundleIDFromURL(NSURL * _Nullable url) {
    if (!url || !url.isFileURL) return nil;
    NSBundle *b = [NSBundle bundleWithURL:url];
    return b.bundleIdentifier;
}

@interface DKSystemObserver ()
@property (nonatomic, assign, readwrite, getter=isRunning) BOOL running;
@property (nonatomic, strong) dispatch_queue_t pollQueue;
@property (nonatomic, strong, nullable) dispatch_source_t pollTimer;

// Guarded by pollQueue
@property (nonatomic, copy) NSDictionary<NSString *, NSString *> *lastBadgesByBundleID;
@property (nonatomic, copy) NSDictionary<NSString *, NSString *> *lastBadgesByTitle;
@property (nonatomic, copy) NSDictionary<NSString *, NSNumber *> *lastProgressByBundleID;
@property (nonatomic, copy) NSDictionary<NSString *, NSNumber *> *lastProgressByTitle;
@property (nonatomic, copy) NSSet<NSString *> *lastAttentionBundleIDs;
@property (nonatomic, copy) NSSet<NSNumber *> *lastAttentionPIDs;
@property (nonatomic, copy) NSSet<NSNumber *> *lastUnresponsivePIDs;
@property (nonatomic, copy) NSSet<NSString *> *lastUnresponsiveBundleIDs;
@property (nonatomic, strong) NSMutableDictionary<NSNumber *, NSNumber *> *acknowledgedModalCountByPID;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *lastDockBounceTimeByBID;
@property (nonatomic, assign) pid_t frontmostPID;
@property (nonatomic, assign) NSInteger pollTick;
@end

@implementation DKSystemObserver

- (instancetype)init {
    self = [super init];
    if (self) {
        _pollQueue = dispatch_queue_create("com.dockclone.system-observer", DISPATCH_QUEUE_SERIAL);
        _lastBadgesByBundleID = @{};
        _lastBadgesByTitle = @{};
        _lastProgressByBundleID = @{};
        _lastProgressByTitle = @{};
        _lastAttentionBundleIDs = [NSSet set];
        _lastAttentionPIDs = [NSSet set];
        _lastUnresponsivePIDs = [NSSet set];
        _lastUnresponsiveBundleIDs = [NSSet set];
        _acknowledgedModalCountByPID = [NSMutableDictionary dictionary];
        _lastDockBounceTimeByBID = [NSMutableDictionary dictionary];
        _frontmostPID = NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier;
    }
    return self;
}

- (void)dealloc {
    [self stop];
}

- (void)start {
    if (self.running) return;
    self.running = YES;

    pid_t initialFront = NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier;
    dispatch_async(self.pollQueue, ^{
        self.frontmostPID = initialFront;
    });

    NSNotificationCenter *wc = NSWorkspace.sharedWorkspace.notificationCenter;
    [wc addObserver:self
           selector:@selector(workspaceDidActivate:)
               name:NSWorkspaceDidActivateApplicationNotification
             object:nil];
    [wc addObserver:self
           selector:@selector(workspaceDidTerminate:)
               name:NSWorkspaceDidTerminateApplicationNotification
             object:nil];

    // 450ms cadence: responsive enough for modal alerts & bounce mirroring while staying <0.2% CPU
    dispatch_source_t timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, self.pollQueue);
    dispatch_source_set_timer(timer,
                              dispatch_time(DISPATCH_TIME_NOW, 150 * NSEC_PER_MSEC),
                              450 * NSEC_PER_MSEC,
                              80 * NSEC_PER_MSEC);
    __weak typeof(self) weakSelf = self;
    dispatch_source_set_event_handler(timer, ^{
        __strong typeof(weakSelf) s = weakSelf;
        if (!s || !s.running) return;
        [s pollOnceOnQueue];
    });
    self.pollTimer = timer;
    dispatch_resume(timer);
}

- (void)stop {
    if (!self.running) return;
    self.running = NO;
    [NSWorkspace.sharedWorkspace.notificationCenter removeObserver:self];
    if (self.pollTimer) {
        dispatch_source_cancel(self.pollTimer);
        self.pollTimer = nil;
    }
}

- (void)workspaceDidActivate:(NSNotification *)note {
    NSRunningApplication *app = note.userInfo[NSWorkspaceApplicationKey];
    if (!app) return;
    pid_t pid = app.processIdentifier;
    NSString *bid = app.bundleIdentifier;
    [self acknowledgeAttentionForPID:pid bundleIdentifier:bid];
    dispatch_async(self.pollQueue, ^{
        self.frontmostPID = pid;
    });
}

- (void)workspaceDidTerminate:(NSNotification *)note {
    NSRunningApplication *app = note.userInfo[NSWorkspaceApplicationKey];
    if (!app) return;
    NSNumber *pidNum = @(app.processIdentifier);
    dispatch_async(self.pollQueue, ^{
        [self.acknowledgedModalCountByPID removeObjectForKey:pidNum];
    });
}

- (void)acknowledgeAttentionForPID:(pid_t)pid bundleIdentifier:(nullable NSString *)bundleID {
    dispatch_async(self.pollQueue, ^{
        if (pid > 0) {
            self.acknowledgedModalCountByPID[@(pid)] = @(-1);
        }
        if (bundleID.length > 0) {
            [self.lastDockBounceTimeByBID removeObjectForKey:bundleID];
        }
        BOOL changed = NO;
        NSMutableSet<NSNumber *> *nextPIDs = [self.lastAttentionPIDs mutableCopy];
        NSMutableSet<NSString *> *nextBIDs = [self.lastAttentionBundleIDs mutableCopy];
        if (pid > 0 && [nextPIDs containsObject:@(pid)]) {
            [nextPIDs removeObject:@(pid)];
            changed = YES;
        }
        if (bundleID.length > 0 && [nextBIDs containsObject:bundleID]) {
            [nextBIDs removeObject:bundleID];
            changed = YES;
        }
        if (changed) {
            self.lastAttentionPIDs = [nextPIDs copy];
            self.lastAttentionBundleIDs = [nextBIDs copy];
            NSSet<NSString *> *bidsSnap = self.lastAttentionBundleIDs;
            NSSet<NSNumber *> *pidsSnap = self.lastAttentionPIDs;
            dispatch_async(dispatch_get_main_queue(), ^{
                if ([self.delegate respondsToSelector:@selector(systemObserver:didUpdateAttentionBundleIDs:attentionPIDs:)]) {
                    [self.delegate systemObserver:self didUpdateAttentionBundleIDs:bidsSnap attentionPIDs:pidsSnap];
                }
            });
        }
    });
}

+ (BOOL)isProcessUnresponsiveForPID:(pid_t)pid {
    return DKCheckProcessUnresponsiveCGS(pid);
}

#pragma mark - Poll Worker (Runs Strictly on pollQueue)

- (BOOL)windowElementHasModalOrSheet:(AXUIElementRef)winEl {
    if (DKCopyAXBoolAttribute(winEl, CFSTR("AXModal"))) {
        return YES;
    }
    NSString *subrole = DKCopyAXStringAttribute(winEl, kAXSubroleAttribute);
    if ([subrole isEqualToString:(__bridge NSString *)kAXSystemDialogSubrole] ||
        [subrole isEqualToString:@"AXSheet"]) {
        return YES;
    }
    if ([subrole isEqualToString:(__bridge NSString *)kAXDialogSubrole]) {
        // Distinguish real alert/prompt dialogs from tiny helper popovers
        CGSize sz = CGSizeZero;
        if (DKCopyAXSizeAttribute(winEl, kAXSizeAttribute, &sz) && sz.width >= 180.0 && sz.height >= 90.0) {
            // Confirm it carries an alert/dialog default or cancel button
            CFTypeRef defBtn = NULL;
            if (AXUIElementCopyAttributeValue(winEl, kAXDefaultButtonAttribute, &defBtn) == kAXErrorSuccess && defBtn) {
                CFRelease(defBtn);
                return YES;
            }
        }
    }

    // Check immediate children for an attached AXSheet (e.g. NSAlert beginSheetModalForWindow)
    CFTypeRef kidsVal = NULL;
    if (AXUIElementCopyAttributeValue(winEl, kAXChildrenAttribute, &kidsVal) == kAXErrorSuccess && kidsVal) {
        if (CFGetTypeID(kidsVal) == CFArrayGetTypeID()) {
            CFArrayRef kids = (CFArrayRef)kidsVal;
            CFIndex n = MIN(CFArrayGetCount(kids), (CFIndex)12);
            for (CFIndex i = 0; i < n; ++i) {
                AXUIElementRef child = (AXUIElementRef)CFArrayGetValueAtIndex(kids, i);
                NSString *role = DKCopyAXStringAttribute(child, kAXRoleAttribute);
                if ([role isEqualToString:(__bridge NSString *)kAXSheetRole]) {
                    CFRelease(kidsVal);
                    return YES;
                }
            }
        }
        CFRelease(kidsVal);
    }
    return NO;
}

- (void)pollOnceOnQueue {
    self.pollTick++;
    pid_t selfPID = NSProcessInfo.processInfo.processIdentifier;
    pid_t frontPID = self.frontmostPID;
    BOOL axTrusted = AXIsProcessTrusted();

    // Snapshot running regular applications
    NSArray<NSRunningApplication *> *runningApps = NSWorkspace.sharedWorkspace.runningApplications;
    NSMutableDictionary<NSNumber *, NSRunningApplication *> *regularByPID = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSString *, NSRunningApplication *> *regularByBundleID = [NSMutableDictionary dictionary];
    pid_t dockPID = 0;

    for (NSRunningApplication *app in runningApps) {
        if (app.isTerminated) continue;
        if ([app.bundleIdentifier isEqualToString:@"com.apple.dock"]) {
            dockPID = app.processIdentifier;
        }
        if (app.activationPolicy == NSApplicationActivationPolicyRegular &&
            app.processIdentifier != selfPID) {
            regularByPID[@(app.processIdentifier)] = app;
            if (app.bundleIdentifier.length > 0) {
                regularByBundleID[app.bundleIdentifier] = app;
            }
        }
    }

    NSMutableDictionary<NSString *, NSString *> *badgesByBID = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSString *, NSString *> *badgesByTitle = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSString *, NSNumber *> *progressByBID = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSString *, NSNumber *> *progressByTitle = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSNumber *, NSNumber *> *modalCountByPID = [NSMutableDictionary dictionary];
    NSMutableSet<NSString *> *dockBouncingBIDs = [NSMutableSet set];
    NSMutableSet<NSNumber *> *unrespPIDs = [NSMutableSet set];
    NSMutableSet<NSString *> *unrespBIDs = [NSMutableSet set];

    // 0. Exact Dock.app 1:1 responsiveness poll via CGSEventIsAppUnresponsive(CGSDefaultConnection, &psn)
    for (NSNumber *pidNum in regularByPID) {
        pid_t pid = (pid_t)pidNum.intValue;
        if (DKCheckProcessUnresponsiveCGS(pid)) {
            [unrespPIDs addObject:pidNum];
            NSRunningApplication *app = regularByPID[pidNum];
            if (app.bundleIdentifier.length > 0) {
                [unrespBIDs addObject:app.bundleIdentifier];
            }
        }
    }

    // 1. Inspect com.apple.dock AX list for live AXStatusLabel badges + active bounce mirroring
    if (axTrusted && dockPID > 0) {
        AXUIElementRef dockApp = AXUIElementCreateApplication(dockPID);
        AXUIElementSetMessagingTimeout(dockApp, 0.25f);
        CFTypeRef childrenVal = NULL;
        if (AXUIElementCopyAttributeValue(dockApp, kAXChildrenAttribute, &childrenVal) == kAXErrorSuccess && childrenVal) {
            if (CFGetTypeID(childrenVal) == CFArrayGetTypeID()) {
                CFArrayRef children = (CFArrayRef)childrenVal;
                CFIndex count = CFArrayGetCount(children);
                for (CFIndex i = 0; i < count; ++i) {
                    AXUIElementRef child = (AXUIElementRef)CFArrayGetValueAtIndex(children, i);
                    NSString *role = DKCopyAXStringAttribute(child, kAXRoleAttribute);
                    if (![role isEqualToString:(__bridge NSString *)kAXListRole]) continue;

                    // Get Dock list bounding box so we skip bounce-mirroring while mouse is over Apple's Dock
                    CGPoint listPos = CGPointZero;
                    CGSize listSz = CGSizeZero;
                    BOOL haveListBounds = DKCopyAXPointAttribute(child, kAXPositionAttribute, &listPos) &&
                                          DKCopyAXSizeAttribute(child, kAXSizeAttribute, &listSz);
                    BOOL isHorizontalDock = (listSz.width >= listSz.height);

                    CFTypeRef itemsVal = NULL;
                    if (AXUIElementCopyAttributeValue(child, kAXChildrenAttribute, &itemsVal) == kAXErrorSuccess && itemsVal) {
                        if (CFGetTypeID(itemsVal) == CFArrayGetTypeID()) {
                            CFArrayRef items = (CFArrayRef)itemsVal;
                            CFIndex itemCount = CFArrayGetCount(items);

                            // Collect positions to compute baseline axis median (for bounce detection)
                            NSMutableArray<NSNumber *> *crossCoords = [NSMutableArray arrayWithCapacity:(NSUInteger)itemCount];
                            NSMutableArray<NSDictionary *> *itemMeta = [NSMutableArray arrayWithCapacity:(NSUInteger)itemCount];

                            for (CFIndex j = 0; j < itemCount; ++j) {
                                AXUIElementRef item = (AXUIElementRef)CFArrayGetValueAtIndex(items, j);
                                NSString *subrole = DKCopyAXStringAttribute(item, kAXSubroleAttribute);
                                BOOL isAppDockItem = [subrole isEqualToString:@"AXApplicationDockItem"];
                                BOOL isFolderDockItem = [subrole isEqualToString:@"AXFolderDockItem"] ||
                                                        [subrole isEqualToString:@"AXDirectoryDockItem"];
                                if (!isAppDockItem && !isFolderDockItem) continue;

                                NSString *title = DKCopyAXStringAttribute(item, kAXTitleAttribute);
                                NSURL *url = DKCopyAXURLAttribute(item, kAXURLAttribute);
                                NSString *bid = isAppDockItem ? DKBundleIDFromURL(url) : nil;

                                // Read Dock.app's exact AXProgressValue float (0.0..1.0) on both app & folder tiles
                                BOOL hasProg = NO;
                                float prog = DKCopyAXFloatAttribute(item, CFSTR("AXProgressValue"), &hasProg);
                                if (hasProg && prog >= 0.0f && prog < 1.0f) {
                                    NSNumber *pVal = @(fminf(1.0f, fmaxf(0.0f, prog)));
                                    if (bid.length > 0) progressByBID[bid] = pVal;
                                    if (title.length > 0) progressByTitle[title] = pVal;
                                }

                                if (!isAppDockItem) continue;

                                NSString *status = DKCopyAXStringAttribute(item, CFSTR("AXStatusLabel"));
                                if (status.length > 0) {
                                    if (bid.length > 0) badgesByBID[bid] = status;
                                    if (title.length > 0) badgesByTitle[title] = status;
                                }

                                CGPoint pt = CGPointZero;
                                if (haveListBounds && DKCopyAXPointAttribute(item, kAXPositionAttribute, &pt)) {
                                    CGFloat cross = isHorizontalDock ? pt.y : pt.x;
                                    [crossCoords addObject:@(cross)];
                                    if (bid.length > 0) {
                                        [itemMeta addObject:@{ @"bid": bid, @"cross": @(cross) }];
                                    }
                                }
                            }

                            // Detect single tile jumping off the Dock baseline (real macOS requestUserAttention bounce!)
                            if (crossCoords.count >= 5) {
                                NSArray<NSNumber *> *sorted = [crossCoords sortedArrayUsingSelector:@selector(compare:)];
                                double median = sorted[sorted.count / 2].doubleValue;
                                // Ensure baseline is calm (not magnified/animating all tiles at once)
                                NSUInteger displacedCount = 0;
                                NSMutableArray<NSString *> *outliers = [NSMutableArray array];
                                for (NSDictionary *m in itemMeta) {
                                    double diff = fabs([m[@"cross"] doubleValue] - median);
                                    if (diff >= 5.0) {
                                        displacedCount++;
                                        [outliers addObject:m[@"bid"]];
                                    }
                                }
                                if (displacedCount > 0 && displacedCount <= 2) {
                                    for (NSString *bid in outliers) {
                                        NSRunningApplication *app = regularByBundleID[bid];
                                        if (app && app.processIdentifier != frontPID) {
                                            [dockBouncingBIDs addObject:bid];
                                        }
                                    }
                                }
                            }
                        }
                        CFRelease(itemsVal);
                    }
                    break;
                }
            }
            CFRelease(childrenVal);
        }
        CFRelease(dockApp);
    }

    // 1b. Zero-permission fallback for System Settings badge count (AttentionPrefBundleIDs)
    //     so System Settings shows its red badge (e.g. "1") even before Accessibility is granted.
    if (badgesByBID[@"com.apple.systempreferences"] == nil) {
        CFPropertyListRef prefVal = CFPreferencesCopyAppValue(CFSTR("AttentionPrefBundleIDs"), CFSTR("com.apple.systempreferences"));
        if (prefVal) {
            if (CFGetTypeID(prefVal) == CFDictionaryGetTypeID()) {
                NSDictionary *dict = (__bridge NSDictionary *)prefVal;
                NSInteger total = 0;
                for (id v in dict.allValues) {
                    if ([v isKindOfClass:[NSNumber class]]) {
                        total += [v integerValue];
                    }
                }
                if (total > 0) {
                    badgesByBID[@"com.apple.systempreferences"] = [NSString stringWithFormat:@"%ld", (long)total];
                }
            }
            CFRelease(prefVal);
        }
    }

    // 2. CGWindowList modal alert detector (catches NSModalPanelWindowLevel 8..20 alerts on background apps)
    CFArrayRef winInfoList = CGWindowListCopyWindowInfo(
        kCGWindowListOptionOnScreenOnly | kCGWindowListExcludeDesktopElements,
        kCGNullWindowID
    );
    if (winInfoList) {
        NSArray<NSDictionary *> *wins = (__bridge NSArray<NSDictionary *> *)winInfoList;
        for (NSDictionary *w in wins) {
            NSNumber *pidNum = w[(id)kCGWindowOwnerPID];
            if (!pidNum) continue;
            pid_t pid = (pid_t)pidNum.intValue;
            if (pid == frontPID || pid == selfPID) continue;
            NSRunningApplication *app = regularByPID[pidNum];
            if (!app || [app.bundleIdentifier isEqualToString:@"com.apple.finder"]) continue;

            NSInteger layer = [w[(id)kCGWindowLayer] integerValue];
            double alpha = [w[(id)kCGWindowAlpha] doubleValue];
            NSDictionary *boundsDict = w[(id)kCGWindowBounds];
            CGRect bounds = CGRectZero;
            if (boundsDict) {
                CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)boundsDict, &bounds);
            }
            if (layer >= 8 && layer <= 20 && alpha > 0.5 && bounds.size.width >= 140.0 && bounds.size.height >= 80.0) {
                NSInteger prev = [modalCountByPID[pidNum] integerValue];
                modalCountByPID[pidNum] = @(prev + 1);
            }
        }
        CFRelease(winInfoList);
    }

    // 3. AXUIElement modal/sheet detector on background apps (catches layer-0 AXModal/AXSheet alerts
    //    such as Hopper's "Demo period has expired" alert!). Checked every 2nd tick (~900ms) for ultra-low CPU.
    if (axTrusted && (self.pollTick % 2 == 1)) {
        for (NSNumber *pidNum in regularByPID) {
            pid_t pid = (pid_t)pidNum.intValue;
            if (pid == frontPID) continue;
            NSRunningApplication *app = regularByPID[pidNum];
            if ([app.bundleIdentifier isEqualToString:@"com.apple.finder"]) continue;
            if ([unrespPIDs containsObject:pidNum]) continue; // never block AX on an unresponsive app
            if ([modalCountByPID[pidNum] integerValue] > 0) continue; // already detected by CGWindowList

            AXUIElementRef appEl = AXUIElementCreateApplication(pid);
            AXUIElementSetMessagingTimeout(appEl, 0.12f);
            CFTypeRef winsVal = NULL;
            if (AXUIElementCopyAttributeValue(appEl, kAXWindowsAttribute, &winsVal) == kAXErrorSuccess && winsVal) {
                if (CFGetTypeID(winsVal) == CFArrayGetTypeID()) {
                    CFArrayRef axWins = (CFArrayRef)winsVal;
                    CFIndex wCount = MIN(CFArrayGetCount(axWins), (CFIndex)6);
                    NSInteger modals = 0;
                    for (CFIndex i = 0; i < wCount; ++i) {
                        AXUIElementRef wEl = (AXUIElementRef)CFArrayGetValueAtIndex(axWins, i);
                        if ([self windowElementHasModalOrSheet:wEl]) {
                            modals++;
                        }
                    }
                    if (modals > 0) {
                        modalCountByPID[pidNum] = @(modals);
                    }
                }
                CFRelease(winsVal);
            }
            CFRelease(appEl);
        }
    } else if (self.pollTick % 2 == 0) {
        // Carry over active non-frontmost attention PIDs between AX ticks so bounce doesn't flicker off
        for (NSNumber *pidNum in self.lastAttentionPIDs) {
            pid_t pid = (pid_t)pidNum.intValue;
            if (pid != frontPID && regularByPID[pidNum] != nil && modalCountByPID[pidNum] == nil) {
                modalCountByPID[pidNum] = @1;
            }
        }
    }

    // Reconcile attention set with acknowledgment state
    NSMutableSet<NSNumber *> *nextAttnPIDs = [NSMutableSet set];
    NSMutableSet<NSString *> *nextAttnBIDs = [NSMutableSet set];

    // Clear acknowledgment once an app has zero modals left so a future modal bounces again
    for (NSNumber *ackPID in [self.acknowledgedModalCountByPID.allKeys copy]) {
        NSInteger curCount = [modalCountByPID[ackPID] integerValue];
        NSInteger ackVal = [self.acknowledgedModalCountByPID[ackPID] integerValue];
        if (curCount == 0 && ackPID.intValue != frontPID) {
            [self.acknowledgedModalCountByPID removeObjectForKey:ackPID];
        } else if (ackVal == -1 && curCount > 0) {
            // Snapshot modal count right after user switched to that app
            self.acknowledgedModalCountByPID[ackPID] = @(curCount);
        }
    }

    for (NSNumber *pidNum in modalCountByPID) {
        pid_t pid = (pid_t)pidNum.intValue;
        if (pid == frontPID) continue;
        NSInteger curCount = [modalCountByPID[pidNum] integerValue];
        NSNumber *ackNum = self.acknowledgedModalCountByPID[pidNum];
        if (ackNum && ackNum.integerValue >= curCount) {
            continue; // user already acknowledged this exact modal
        }
        [nextAttnPIDs addObject:pidNum];
        NSRunningApplication *app = regularByPID[pidNum];
        if (app.bundleIdentifier.length > 0) {
            [nextAttnBIDs addObject:app.bundleIdentifier];
        }
    }

    // Merge real macOS Dock bounce mirroring with 2.6s hold across damped bounce rest intervals
    CFAbsoluteTime nowAbs = CFAbsoluteTimeGetCurrent();
    for (NSString *bid in dockBouncingBIDs) {
        self.lastDockBounceTimeByBID[bid] = @(nowAbs);
    }
    for (NSString *bid in [self.lastDockBounceTimeByBID.allKeys copy]) {
        NSRunningApplication *app = regularByBundleID[bid];
        double ts = [self.lastDockBounceTimeByBID[bid] doubleValue];
        if (!app || app.processIdentifier == frontPID || (nowAbs - ts) > 2.6) {
            [self.lastDockBounceTimeByBID removeObjectForKey:bid];
            continue;
        }
        [nextAttnBIDs addObject:bid];
        [nextAttnPIDs addObject:@(app.processIdentifier)];
    }

    // Dispatch progress updates only on diff (Dock.app AXProgressValue)
    if (![progressByBID isEqualToDictionary:self.lastProgressByBundleID] ||
        ![progressByTitle isEqualToDictionary:self.lastProgressByTitle]) {
        self.lastProgressByBundleID = [progressByBID copy];
        self.lastProgressByTitle = [progressByTitle copy];
        NSDictionary<NSString *, NSNumber *> *pBidCopy = self.lastProgressByBundleID;
        NSDictionary<NSString *, NSNumber *> *pTitleCopy = self.lastProgressByTitle;
        dispatch_async(dispatch_get_main_queue(), ^{
            if ([self.delegate respondsToSelector:@selector(systemObserver:didUpdateProgressByBundleID:byTitle:)]) {
                [self.delegate systemObserver:self didUpdateProgressByBundleID:pBidCopy byTitle:pTitleCopy];
            }
        });
    }

    // Dispatch badge updates only on diff
    if (![badgesByBID isEqualToDictionary:self.lastBadgesByBundleID] ||
        ![badgesByTitle isEqualToDictionary:self.lastBadgesByTitle]) {
        self.lastBadgesByBundleID = [badgesByBID copy];
        self.lastBadgesByTitle = [badgesByTitle copy];
        NSDictionary<NSString *, NSString *> *bidCopy = self.lastBadgesByBundleID;
        NSDictionary<NSString *, NSString *> *titleCopy = self.lastBadgesByTitle;
        dispatch_async(dispatch_get_main_queue(), ^{
            if ([self.delegate respondsToSelector:@selector(systemObserver:didUpdateBadgesByBundleID:byTitle:)]) {
                [self.delegate systemObserver:self didUpdateBadgesByBundleID:bidCopy byTitle:titleCopy];
            }
        });
    }

    // Dispatch attention updates only on diff
    if (![nextAttnPIDs isEqualToSet:self.lastAttentionPIDs] ||
        ![nextAttnBIDs isEqualToSet:self.lastAttentionBundleIDs]) {
        self.lastAttentionPIDs = [nextAttnPIDs copy];
        self.lastAttentionBundleIDs = [nextAttnBIDs copy];
        NSSet<NSString *> *bidsCopy = self.lastAttentionBundleIDs;
        NSSet<NSNumber *> *pidsCopy = self.lastAttentionPIDs;
        dispatch_async(dispatch_get_main_queue(), ^{
            if ([self.delegate respondsToSelector:@selector(systemObserver:didUpdateAttentionBundleIDs:attentionPIDs:)]) {
                [self.delegate systemObserver:self didUpdateAttentionBundleIDs:bidsCopy attentionPIDs:pidsCopy];
            }
        });
    }

    // Dispatch unresponsive (Application Not Responding) updates only on diff
    if (![unrespPIDs isEqualToSet:self.lastUnresponsivePIDs] ||
        ![unrespBIDs isEqualToSet:self.lastUnresponsiveBundleIDs]) {
        self.lastUnresponsivePIDs = [unrespPIDs copy];
        self.lastUnresponsiveBundleIDs = [unrespBIDs copy];
        NSSet<NSNumber *> *uPIDs = self.lastUnresponsivePIDs;
        NSSet<NSString *> *uBIDs = self.lastUnresponsiveBundleIDs;
        dispatch_async(dispatch_get_main_queue(), ^{
            if ([self.delegate respondsToSelector:@selector(systemObserver:didUpdateUnresponsivePIDs:bundleIdentifiers:)]) {
                [self.delegate systemObserver:self didUpdateUnresponsivePIDs:uPIDs bundleIdentifiers:uBIDs];
            }
        });
    }
}

@end
