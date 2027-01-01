#import "ZATrackpadGestureMonitor.h"
#import "ZAMultitouch.h"
#import <AppKit/AppKit.h>
#import <dlfcn.h>
#import <objc/message.h>
#import <os/lock.h>

static NSString *const kZAPendingRestoreMultiFingerPinchKey = @"ZAPendingRestoreMultiFingerPinch";

// The framework can deliver a callback after unregistering. Pass a unique
// integer token, never a pointer into a device array that teardown can free.
@interface ZAMTDeviceContext : NSObject {
@public
    uintptr_t token;
    id device;
    __weak ZATrackpadGestureMonitor *monitor;
    ZACore *core;
    double aspectRatio;
    BOOL panelOpen;
    BOOL receivedFrame;
}
@end
@implementation ZAMTDeviceContext
@end

// Lookup, feeding the shared Zig recognizer and invalidation are one critical
// section. No framework start/stop call runs under this lock.
static os_unfair_lock ZAContactLock = OS_UNFAIR_LOCK_INIT;
static NSMutableDictionary<NSNumber *, ZAMTDeviceContext *> *ZAActiveContacts;
static uintptr_t ZANextContactToken;

@interface ZATrackpadGestureMonitor () {
    ZACore *_core;
    void *_mtHandle;
    void *_ppsHandle;
    ZAMultitouchAPI _api;
    NSMutableArray<ZAMTDeviceContext *> *_devices;
    uint64_t _connectionGeneration;
    BOOL _retryPending;
    BOOL _suppressedStockLaunchpad;
    BOOL _suppressedMultiFingerPinch;
    NSInteger _savedMultiFingerPinch;
    uint64_t _restoreGeneration;
}
@property (nonatomic, strong) dispatch_queue_t prefQueue;
- (void)suppressSystemMultiFingerPinchImmediately;
@end

static int ZAMTContactCallback(ZAMTDeviceRef device,
                               ZAMTTouch *touches,
                               int numTouches,
                               double timestamp,
                               int frame,
                               void *refcon) {
    (void)device;
    (void)frame;
    os_unfair_lock_lock(&ZAContactLock);
    ZAMTDeviceContext *ctx = ZAActiveContacts[@((uintptr_t)refcon)];
    if (!ctx) {
        os_unfair_lock_unlock(&ZAContactLock);
        return 0;
    }
    ctx->receivedFrame = YES;
    ZATouchPoint pts[16];
    uint32_t count = (numTouches > 0) ? (uint32_t)(numTouches < 16 ? numTouches : 16) : 0;
    for (uint32_t i = 0; i < count; i++) {
        pts[i].x = touches[i].normalized.pos.x;
        pts[i].y = touches[i].normalized.pos.y;
        pts[i].state = touches[i].state;
        pts[i].size = touches[i].size;
    }

    ZAGestureOutput out = za_gesture_feed_frame(ctx->core, pts, count, timestamp, ctx->aspectRatio, ctx->panelOpen);
    if (out.phase == ZAGesturePhaseCommitted) ctx->panelOpen = out.is_opening;
    if (out.phase == ZAGesturePhaseBegan && out.is_opening) {
        // Enqueue suppression before stop can enqueue restoration.
        [ctx->monitor suppressSystemMultiFingerPinchImmediately];
    }
    os_unfair_lock_unlock(&ZAContactLock);
    if (out.phase == ZAGesturePhaseIdle) return 0;

    dispatch_async(dispatch_get_main_queue(), ^{
        // Stop invalidates the weak link even if this output was already queued.
        ZATrackpadGestureMonitor *mon = ctx->monitor;
        if (mon.onGestureOutput) mon.onGestureOutput(out);
    });
    return 0;
}

@implementation ZATrackpadGestureMonitor

- (instancetype)initWithCore:(ZACore *)core {
    self = [super init];
    if (!self) return nil;
    _core = core;
    _devices = [NSMutableArray array];
    _savedMultiFingerPinch = 2;

    dispatch_queue_attr_t attr = dispatch_queue_attr_make_with_qos_class(
        DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INTERACTIVE, 0);
    _prefQueue = dispatch_queue_create("com.william.zapps.trackpadpref", attr);

    _api = [self loadMultitouchAPI];
    [self recoverInterruptedMultiFingerPinchIfNeeded];

    return self;
}

- (void)dealloc {
    [self stop];
    if (_mtHandle) {
        dlclose(_mtHandle);
        _mtHandle = NULL;
    }
    if (_ppsHandle) {
        dlclose(_ppsHandle);
        _ppsHandle = NULL;
    }
}

- (ZAMultitouchAPI)loadMultitouchAPI {
    ZAMultitouchAPI api = {0};
    _mtHandle = dlopen("/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport", RTLD_LAZY);
    if (_mtHandle) {
        api.createList = (MTDeviceCreateListFn)dlsym(_mtHandle, "MTDeviceCreateList");
        api.start = (MTDeviceStartFn)dlsym(_mtHandle, "MTDeviceStart");
        api.stop = (MTDeviceStopFn)dlsym(_mtHandle, "MTDeviceStop");
        api.registerCallback = (MTRegisterContactFrameCallbackWithRefconFn)dlsym(_mtHandle, "MTRegisterContactFrameCallbackWithRefcon");
        api.unregisterCallback = (MTUnregisterContactFrameCallbackFn)dlsym(_mtHandle, "MTUnregisterContactFrameCallback");
        api.getDimensions = (MTDeviceGetSensorSurfaceDimensionsFn)dlsym(_mtHandle, "MTDeviceGetSensorSurfaceDimensions");
    }
    return api;
}

#pragma mark - Live WindowServer MultiFingerPinch (Show Desktop) Arbitration

- (id)sharedMTTGestureBackEnd {
    if (!_ppsHandle) {
        _ppsHandle = dlopen("/System/Library/PrivateFrameworks/PreferencePanesSupport.framework/PreferencePanesSupport", RTLD_LAZY);
    }
    Class cls = NSClassFromString(@"MTTGestureBackEnd");
    SEL sharedSel = sel_registerName("sharedInstance");
    if (!cls || ![cls respondsToSelector:sharedSel]) return nil;
    return ((id (*)(id, SEL))objc_msgSend)(cls, sharedSel);
}

- (NSInteger)readMultiFingerPinchOnPrefQueue {
    id be = [self sharedMTTGestureBackEnd];
    SEL getter = sel_registerName("multiFingerPinch");
    if (!be || ![be respondsToSelector:getter]) return 0;
    return ((NSInteger (*)(id, SEL))objc_msgSend)(be, getter);
}

- (void)writeMultiFingerPinchOnPrefQueue:(NSInteger)value {
    id be = [self sharedMTTGestureBackEnd];
    SEL setter = sel_registerName("setMultiFingerPinch:");
    if (!be || ![be respondsToSelector:setter]) return;
    ((void (*)(id, SEL, NSInteger))objc_msgSend)(be, setter, value);
}

- (void)recoverInterruptedMultiFingerPinchIfNeeded {
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    id pending = [ud objectForKey:kZAPendingRestoreMultiFingerPinchKey];
    if (![pending respondsToSelector:@selector(integerValue)]) return;
    NSInteger saved = [pending integerValue];
    [ud removeObjectForKey:kZAPendingRestoreMultiFingerPinchKey];
    if (saved > 0) {
        dispatch_async(self.prefQueue, ^{
            if ([self readMultiFingerPinchOnPrefQueue] == 0) {
                [self writeMultiFingerPinchOnPrefQueue:saved];
            }
        });
    }
}

- (void)suppressSystemMultiFingerPinchImmediately {
    __weak typeof(self) weakSelf = self;
    dispatch_async(self.prefQueue, ^{
        __strong typeof(weakSelf) s = weakSelf;
        if (!s || s->_suppressedMultiFingerPinch) return;
        NSInteger cur = [s readMultiFingerPinchOnPrefQueue];
        if (cur > 0) {
            s->_savedMultiFingerPinch = cur;
            [[NSUserDefaults standardUserDefaults] setInteger:cur forKey:kZAPendingRestoreMultiFingerPinchKey];
            [s writeMultiFingerPinchOnPrefQueue:0];
            s->_suppressedMultiFingerPinch = YES;
        }
    });
}

- (void)restoreSystemMultiFingerPinchSync:(BOOL)sync {
    dispatch_block_t work = ^{
        if (!self->_suppressedMultiFingerPinch) return;
        NSInteger restoreVal = self->_savedMultiFingerPinch > 0 ? self->_savedMultiFingerPinch : 2;
        [self writeMultiFingerPinchOnPrefQueue:restoreVal];
        self->_suppressedMultiFingerPinch = NO;
        [[NSUserDefaults standardUserDefaults] removeObjectForKey:kZAPendingRestoreMultiFingerPinchKey];
    };
    if (sync) {
        dispatch_sync(self.prefQueue, work);
    } else {
        dispatch_async(self.prefQueue, work);
    }
}

static OSStatus ZACoreDockSetPref(NSString *key, BOOL value) {
    typedef OSStatus (*CoreDockSetPreferencesFn)(CFDictionaryRef prefs);
    static CoreDockSetPreferencesFn fnSetPrefs = NULL;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        void *h = dlopen("/System/Library/Frameworks/ApplicationServices.framework/ApplicationServices", RTLD_LAZY);
        if (h) fnSetPrefs = (CoreDockSetPreferencesFn)dlsym(h, "CoreDockSetPreferences");
        if (!fnSetPrefs) fnSetPrefs = (CoreDockSetPreferencesFn)dlsym(RTLD_DEFAULT, "CoreDockSetPreferences");
    });
    if (!fnSetPrefs) return -1;
    NSDictionary *dict = @{key: @(value)};
    return fnSetPrefs((__bridge CFDictionaryRef)dict);
}

- (void)setStockLaunchpadGestureSuppressed:(BOOL)suppress {
    // On macOS 14/15, suppress stock Launchpad pinch while keeping Show Desktop intact when closed.
    // On macOS 26/27, Dock.app removed showLaunchpadGestureEnabled, so skip cleanly.
    if (suppress == _suppressedStockLaunchpad) return;
    NSOperatingSystemVersion v = [NSProcessInfo processInfo].operatingSystemVersion;
    if (v.majorVersion >= 26) return;

    if (ZACoreDockSetPref(@"showLaunchpadGestureEnabled", !suppress) == 0) {
        _suppressedStockLaunchpad = suppress;
    }
}

#pragma mark - Panel State Sync & Lifecycle

- (void)syncPanelOpenState:(BOOL)isOpen {
    if (!_devices.count) return;
    os_unfair_lock_lock(&ZAContactLock);
    for (ZAMTDeviceContext *ctx in _devices) ctx->panelOpen = isOpen;
    os_unfair_lock_unlock(&ZAContactLock);

    // While ZApps is visible, push MultiFingerPinch=0 live into WindowServer via
    // MTTGestureBackEnd (on background queue so zero main-thread hitch!).
    // Spreading 4-5 fingers out then closes ONLY ZApps without triggering macOS Show Desktop.
    // 450ms after ZApps closes (once fingers lift), MultiFingerPinch is restored so normal
    // Show Desktop on the desktop keeps working 100%!
    _restoreGeneration++;
    uint64_t gen = _restoreGeneration;
    if (isOpen) {
        [self suppressSystemMultiFingerPinchImmediately];
    } else {
        __weak typeof(self) weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.45 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) s = weakSelf;
            if (!s || s->_restoreGeneration != gen) return;
            BOOL stillOpen = s.queryIsPanelOpen ? s.queryIsPanelOpen() : NO;
            if (!stillOpen) {
                [s restoreSystemMultiFingerPinchSync:NO];
            }
        });
    }
}

- (void)start {
    if (_devices.count || _retryPending) return;
    [self connectAttempt:0 afterWake:NO];
}

- (void)restartAfterWake {
    [self stop];
    // The built-in trackpad can appear after the display and user session.
    [self scheduleAttempt:0 afterWake:YES delay:0.35];
}

- (void)scheduleAttempt:(NSUInteger)attempt afterWake:(BOOL)waking delay:(NSTimeInterval)delay {
    _retryPending = YES;
    uint64_t generation = _connectionGeneration;
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) s = weakSelf;
        if (!s || generation != s->_connectionGeneration) return;
        s->_retryPending = NO;
        if (s->_devices.count) {
            // A handle can start successfully before it can deliver contacts.
            // Leave a working session alone, especially during an active pinch.
            os_unfair_lock_lock(&ZAContactLock);
            BOOL live = NO;
            for (ZAMTDeviceContext *ctx in s->_devices) live |= ctx->receivedFrame;
            os_unfair_lock_unlock(&ZAContactLock);
            if (live) return;
            [s stop];
        }
        [s connectAttempt:attempt afterWake:waking];
    });
}

- (void)connectAttempt:(NSUInteger)attempt afterWake:(BOOL)waking {
    if (!_api.createList || !_api.start || !_api.stop || !_api.registerCallback || !_api.unregisterCallback) return;
    NSArray *list = CFBridgingRelease(_api.createList());
    BOOL panelOpen = self.queryIsPanelOpen && self.queryIsPanelOpen();
    za_gesture_reset(_core);
    for (id device in list) {
        ZAMTDeviceRef dev = (__bridge void *)device;
        ZAMTDeviceContext *ctx = [ZAMTDeviceContext new];
        ctx->token = ++ZANextContactToken;
        ctx->device = device;
        ctx->core = _core;
        ctx->monitor = self;
        ctx->panelOpen = panelOpen;
        int w = 0, h = 0;
        ctx->aspectRatio = (_api.getDimensions && _api.getDimensions(dev, &w, &h) == 0 && w > 0 && h > 0)
            ? (double)w / (double)h : 1.48;

        _api.registerCallback(dev, ZAMTContactCallback, (void *)ctx->token);
        if (_api.start(dev, 0) != noErr) {
            _api.unregisterCallback(dev, ZAMTContactCallback);
            continue;
        }
        [_devices addObject:ctx];
        os_unfair_lock_lock(&ZAContactLock);
        if (!ZAActiveContacts) ZAActiveContacts = [NSMutableDictionary dictionary];
        ZAActiveContacts[@(ctx->token)] = ctx;
        os_unfair_lock_unlock(&ZAContactLock);
    }

    if (_devices.count) {
        [self setStockLaunchpadGestureSuppressed:YES];
        if (panelOpen) [self suppressSystemMultiFingerPinchImmediately];
    }
    // Bounded recovery, with no background polling once the session is live.
    static const NSTimeInterval delays[] = {0.5, 1.5, 3, 6};
    if (attempt < sizeof(delays) / sizeof(delays[0]) && (!_devices.count || (waking && attempt < 3))) {
        [self scheduleAttempt:attempt + 1 afterWake:waking delay:delays[attempt]];
    }
}

- (void)stop {
    ++_connectionGeneration;
    ++_restoreGeneration;
    _retryPending = NO;
    if (!_devices.count) return;

    os_unfair_lock_lock(&ZAContactLock);
    for (ZAMTDeviceContext *ctx in _devices) {
        [ZAActiveContacts removeObjectForKey:@(ctx->token)];
        ctx->monitor = nil;
    }
    os_unfair_lock_unlock(&ZAContactLock);

    for (ZAMTDeviceContext *ctx in _devices) {
        ZAMTDeviceRef dev = (__bridge void *)ctx->device;
        _api.unregisterCallback(dev, ZAMTContactCallback);
        _api.stop(dev);
    }
    [_devices removeAllObjects];
    [self restoreSystemMultiFingerPinchSync:YES];
    [self setStockLaunchpadGestureSuppressed:NO];
}

@end
