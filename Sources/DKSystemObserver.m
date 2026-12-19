#import "DKSystemObserver.h"
#import <ApplicationServices/ApplicationServices.h>
#import <CoreGraphics/CoreGraphics.h>
#import <math.h>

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
@property (nonatomic, copy) NSSet<NSString *> *lastAttentionBundleIDs;
@property (nonatomic, copy) NSSet<NSNumber *> *lastAttentionPIDs;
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
        _lastAttentionBundleIDs = [NSSet set];
        _lastAttentionPIDs = [NSSet set];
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


@end
