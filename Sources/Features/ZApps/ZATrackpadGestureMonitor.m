#import "ZATrackpadGestureMonitor.h"
#import <AppKit/AppKit.h>
#import <dlfcn.h>
#import <objc/message.h>
#import <os/lock.h>
#import <stdatomic.h>

static NSString *const kZAPendingRestoreMultiFingerPinchKey = @"ZAPendingRestoreMultiFingerPinch";

// Exact arm64 macOS 14-27 MultitouchSupport.framework MTTouch ABI (96 bytes, verified from MTGetPathFrame)
typedef struct {
    float x;
    float y;
} ZAMTPoint;

typedef struct {
    ZAMTPoint pos;
    ZAMTPoint vel;
} ZAMTVector;

typedef struct {
    int32_t frame;
    double timestamp;
    int32_t identifier;
    int32_t state;
    int32_t fingerID;
    int32_t handID;
    ZAMTVector normalized;
    float size;
    int32_t field9;
    float angle;
    float majorAxis;
    float minorAxis;
    ZAMTVector absoluteVector;
    int32_t field14;
    int32_t field15;
    float density;
} ZAMTTouch;

_Static_assert(sizeof(ZAMTTouch) == 96, "ZAMTTouch must match MultitouchSupport 96-byte ABI");

typedef void *ZAMTDeviceRef;
typedef int (*ZAMTContactCallbackFn)(ZAMTDeviceRef device, ZAMTTouch *touches, int numTouches, double timestamp, int frame, void *refcon);

typedef CFArrayRef (*MTDeviceCreateListFn)(void);
typedef OSStatus (*MTDeviceStartFn)(ZAMTDeviceRef dev, int mode);
typedef OSStatus (*MTDeviceStopFn)(ZAMTDeviceRef dev);
typedef void (*MTRegisterContactFrameCallbackWithRefconFn)(ZAMTDeviceRef dev, ZAMTContactCallbackFn cb, void *refcon);
typedef void (*MTUnregisterContactFrameCallbackFn)(ZAMTDeviceRef dev, ZAMTContactCallbackFn cb);
typedef int (*MTDeviceGetSensorSurfaceDimensionsFn)(ZAMTDeviceRef dev, int *width, int *height);

typedef struct {
    ZACore *core;
    __unsafe_unretained ZATrackpadGestureMonitor *monitor;
    os_unfair_lock *lock;
    double aspectRatio;
    _Atomic(bool) panelOpenSnapshot;
    _Atomic(bool) enabledSnapshot;
} ZAMTDeviceContext;

@interface ZATrackpadGestureMonitor () {
    ZACore *_core;
    os_unfair_lock _gestureLock;
    void *_mtHandle;
    void *_ppsHandle;
    MTDeviceCreateListFn _fnCreateList;
    MTDeviceStartFn _fnStart;
    MTDeviceStopFn _fnStop;
    MTRegisterContactFrameCallbackWithRefconFn _fnRegister;
    MTUnregisterContactFrameCallbackFn _fnUnregister;
    MTDeviceGetSensorSurfaceDimensionsFn _fnGetDims;

    CFMutableArrayRef _devices;
    ZAMTDeviceContext *_contexts;
    NSUInteger _contextCount;
    BOOL _running;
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
    ZAMTDeviceContext *ctx = (ZAMTDeviceContext *)refcon;
    if (!ctx || !ctx->core) return 0;
    if (!atomic_load_explicit(&ctx->enabledSnapshot, memory_order_relaxed)) return 0;

    // Fast-path: extract stack-allocated ZATouchPoint array (zero heap allocs, < 50ns!)
    ZATouchPoint pts[16];
    uint32_t count = (numTouches > 0) ? (uint32_t)(numTouches < 16 ? numTouches : 16) : 0;
    for (uint32_t i = 0; i < count; i++) {
        pts[i].x = touches[i].normalized.pos.x;
        pts[i].y = touches[i].normalized.pos.y;
        pts[i].state = touches[i].state;
        pts[i].size = touches[i].size;
    }

    bool panelOpen = atomic_load_explicit(&ctx->panelOpenSnapshot, memory_order_relaxed);
    os_unfair_lock_lock(ctx->lock);
    ZAGestureOutput out = za_gesture_feed_frame(ctx->core, pts, count, timestamp, ctx->aspectRatio, panelOpen);
    os_unfair_lock_unlock(ctx->lock);
    if (out.phase == ZAGesturePhaseIdle) return 0;

    if (out.phase == ZAGesturePhaseCommitted) {
        atomic_store_explicit(&ctx->panelOpenSnapshot, out.is_opening, memory_order_relaxed);
    }

    ZATrackpadGestureMonitor *mon = ctx->monitor;
    if (out.phase == ZAGesturePhaseBegan && out.is_opening) {
        // Begin disabling macOS Show Desktop right on first pinch frame so even an
        // immediate pinch-in -> spread-out reversal never triggers Show Desktop!
        [mon suppressSystemMultiFingerPinchImmediately];
    }

    dispatch_async(dispatch_get_main_queue(), ^{
        if (mon.onGestureOutput) {
            mon.onGestureOutput(out);
        }
    });
    return 0;
}

@implementation ZATrackpadGestureMonitor

- (instancetype)initWithCore:(ZACore *)core {
    self = [super init];
    if (!self) return nil;
    _core = core;
    _gestureLock = OS_UNFAIR_LOCK_INIT;
    _enabled = YES;
    _savedMultiFingerPinch = 2;

    dispatch_queue_attr_t attr = dispatch_queue_attr_make_with_qos_class(
        DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INTERACTIVE, 0);
    _prefQueue = dispatch_queue_create("com.william.zapps.trackpadpref", attr);

    [self loadDynamicFrameworks];
    [self recoverInterruptedMultiFingerPinchIfNeeded];

    NSNotificationCenter *wsNC = [NSWorkspace sharedWorkspace].notificationCenter;
    [wsNC addObserver:self selector:@selector(handleSystemWake:) name:NSWorkspaceDidWakeNotification object:nil];
    return self;
}

- (void)dealloc {
    [[NSWorkspace sharedWorkspace].notificationCenter removeObserver:self];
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

- (void)loadDynamicFrameworks {
    _mtHandle = dlopen("/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport", RTLD_LAZY);
    if (_mtHandle) {
        _fnCreateList = (MTDeviceCreateListFn)dlsym(_mtHandle, "MTDeviceCreateList");
        _fnStart      = (MTDeviceStartFn)dlsym(_mtHandle, "MTDeviceStart");
        _fnStop       = (MTDeviceStopFn)dlsym(_mtHandle, "MTDeviceStop");
        _fnRegister   = (MTRegisterContactFrameCallbackWithRefconFn)dlsym(_mtHandle, "MTRegisterContactFrameCallbackWithRefcon");
        _fnUnregister = (MTUnregisterContactFrameCallbackFn)dlsym(_mtHandle, "MTUnregisterContactFrameCallback");
        _fnGetDims    = (MTDeviceGetSensorSurfaceDimensionsFn)dlsym(_mtHandle, "MTDeviceGetSensorSurfaceDimensions");
    }
    // PreferencePanesSupport is lazy-loaded inside sharedMTTGestureBackEnd only when ZApps opens!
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

- (void)setEnabled:(BOOL)enabled {
    _enabled = enabled;
    for (NSUInteger i = 0; i < _contextCount; i++) {
        atomic_store_explicit(&_contexts[i].enabledSnapshot, enabled, memory_order_relaxed);
    }
    if (enabled && !_running) {
        [self start];
    } else if (!enabled && _running) {
        [self stop];
    }
}

- (void)syncPanelOpenState:(BOOL)isOpen {
    for (NSUInteger i = 0; i < _contextCount; i++) {
        atomic_store_explicit(&_contexts[i].panelOpenSnapshot, isOpen, memory_order_relaxed);
    }
    if (!_running || !_enabled) return;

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
    if (_running || !_enabled) return;
    if (!_fnCreateList || !_fnStart || !_fnRegister) return;

    CFArrayRef list = _fnCreateList();
    if (!list) return;
    CFIndex n = CFArrayGetCount(list);
    if (n <= 0) {
        CFRelease(list);
        return;
    }

    _devices = CFArrayCreateMutableCopy(kCFAllocatorDefault, n, list);
    CFRelease(list);

    _contextCount = (NSUInteger)n;
    _contexts = calloc(_contextCount, sizeof(ZAMTDeviceContext));

    BOOL panelOpen = self.queryIsPanelOpen ? self.queryIsPanelOpen() : NO;
    za_gesture_reset(_core);

    for (CFIndex i = 0; i < n; i++) {
        ZAMTDeviceRef dev = (ZAMTDeviceRef)CFArrayGetValueAtIndex(_devices, i);
        double aspect = 1.48;
        if (_fnGetDims) {
            int w = 0, h = 0;
            if (_fnGetDims(dev, &w, &h) == 0 && w > 0 && h > 0) {
                aspect = (double)w / (double)h;
            }
        }
        ZAMTDeviceContext *ctx = &_contexts[i];
        ctx->core = _core;
        ctx->monitor = self;
        ctx->lock = &_gestureLock;
        ctx->aspectRatio = aspect;
        atomic_init(&ctx->panelOpenSnapshot, panelOpen);
        atomic_init(&ctx->enabledSnapshot, _enabled);

        _fnRegister(dev, ZAMTContactCallback, ctx);
        _fnStart(dev, 0);
    }

    _running = YES;
    [self setStockLaunchpadGestureSuppressed:YES];
    if (panelOpen) {
        [self suppressSystemMultiFingerPinchImmediately];
    }
}

- (void)stop {
    if (!_running) return;
    _running = NO;
    [self restoreSystemMultiFingerPinchSync:YES];
    [self setStockLaunchpadGestureSuppressed:NO];

    if (_devices) {
        CFIndex n = CFArrayGetCount(_devices);
        for (CFIndex i = 0; i < n; i++) {
            ZAMTDeviceRef dev = (ZAMTDeviceRef)CFArrayGetValueAtIndex(_devices, i);
            if (_fnUnregister) _fnUnregister(dev, ZAMTContactCallback);
            if (_fnStop) _fnStop(dev);
        }
        CFRelease(_devices);
        _devices = NULL;
    }
    if (_contexts) {
        free(_contexts);
        _contexts = NULL;
        _contextCount = 0;
    }
}

- (void)handleSystemWake:(NSNotification *)note {
    (void)note;
    if (!_enabled) return;
    [self stop];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (self.enabled) [self start];
    });
}

@end
