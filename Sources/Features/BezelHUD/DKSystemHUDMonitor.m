#import "DKSystemHUDMonitor.h"
#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
#import <AudioToolbox/AudioToolbox.h>
#import <CoreAudio/CoreAudio.h>
#import <IOKit/IOKitLib.h>
#import <IOKit/graphics/IOGraphicsLib.h>
#import <dlfcn.h>
#import <libproc.h>
#import <math.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <os/lock.h>
#import <signal.h>
#import <stdatomic.h>
#import <sys/proc_info.h>

static const uint32_t kDKNXSysDefinedEventType = 14;
static const int32_t kDKNXKeySoundUp = 0;
static const int32_t kDKNXKeySoundDown = 1;
static const int32_t kDKNXKeyBrightnessUp = 2;
static const int32_t kDKNXKeyBrightnessDown = 3;
static const int32_t kDKNXKeyMute = 7;
static const int32_t kDKNXKeyIlluminationUp = 21;
static const int32_t kDKNXKeyIlluminationDown = 22;

static const float kDKStandardStep = 1.0f / 16.0f;
static const float kDKFineStep = 1.0f / 64.0f;
static const float kDKSilenceThreshold = 0.001f;
static const AudioObjectPropertySelector kDKVirtualMainVolumeSelector = 0x766D7663U; // 'vmvc'

static _Atomic BOOL gDKOSDSuppressionEverActive = NO;
static _Atomic BOOL gDKOSDSuppressionActive = NO;

typedef int32_t (*DKDisplayServicesGetBrightnessFn)(uint32_t displayID, float *outBrightness);
typedef int32_t (*DKDisplayServicesSetBrightnessFn)(uint32_t displayID, float brightness);
typedef float (*DKCBGetBrightnessFn)(id, SEL, uint64_t);
typedef BOOL (*DKCBSetBrightnessFn)(id, SEL, float, uint64_t);

static float DKClamp01(float v) {
    if (isnan(v) || isinf(v)) return 0.0f;
    return fminf(1.0f, fmaxf(0.0f, v));
}

static AudioObjectPropertyAddress DKAudioOutputAddress(AudioObjectPropertySelector selector,
                                                       AudioObjectPropertyElement element) {
    AudioObjectPropertyAddress addr;
    addr.mSelector = selector;
    addr.mScope = kAudioDevicePropertyScopeOutput;
    addr.mElement = element;
    return addr;
}

static pid_t DKFindNewestOSDUIHelperPID(void) {
    int byteCount = proc_listpids(PROC_ALL_PIDS, 0, NULL, 0);
    if (byteCount <= 0) return -1;

    size_t capacity = (size_t)byteCount / sizeof(pid_t) + 32;
    pid_t *pids = (pid_t *)calloc(capacity, sizeof(pid_t));
    if (!pids) return -1;

    int filled = proc_listpids(PROC_ALL_PIDS, 0, pids, (int)(capacity * sizeof(pid_t)));
    pid_t newestPID = -1;
    uint64_t newestSec = 0;
    uint64_t newestUsec = 0;

    if (filled > 0) {
        size_t count = (size_t)filled / sizeof(pid_t);
        char nameBuf[2 * MAXCOMLEN + 1];
        for (size_t i = 0; i < count; ++i) {
            pid_t pid = pids[i];
            if (pid <= 0) continue;
            memset(nameBuf, 0, sizeof(nameBuf));
            if (proc_name(pid, nameBuf, (uint32_t)sizeof(nameBuf)) <= 0) continue;
            if (strcmp(nameBuf, "OSDUIHelper") != 0) continue;

            struct proc_bsdinfo info;
            int sz = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, (int)sizeof(info));
            if (sz != (int)sizeof(info)) continue;

            uint64_t sec = info.pbi_start_tvsec;
            uint64_t usec = info.pbi_start_tvusec;
            if (newestPID <= 0 || sec > newestSec || (sec == newestSec && usec > newestUsec)) {
                newestPID = pid;
                newestSec = sec;
                newestUsec = usec;
            }
        }
    }

    free(pids);
    return newestPID;
}

static BOOL DKIsOSDUIHelperShowingWindow(pid_t pid) {
    if (pid <= 0) return NO;
    CFArrayRef list = CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly, kCGNullWindowID);
    if (!list) return NO;
    BOOL showing = NO;
    CFIndex count = CFArrayGetCount(list);
    for (CFIndex i = 0; i < count; ++i) {
        CFDictionaryRef dict = (CFDictionaryRef)CFArrayGetValueAtIndex(list, i);
        if (!dict || CFGetTypeID(dict) != CFDictionaryGetTypeID()) continue;
        CFNumberRef ownerNum = (CFNumberRef)CFDictionaryGetValue(dict, kCGWindowOwnerPID);
        int32_t ownerPID = 0;
        if (ownerNum && CFNumberGetValue(ownerNum, kCFNumberSInt32Type, &ownerPID) && ownerPID == (int32_t)pid) {
            showing = YES;
            break;
        }
    }
    CFRelease(list);
    return showing;
}

static BOOL DKShouldPlayVolumeFeedbackWithShiftHeld(BOOL shiftHeld) {
    CFPreferencesAppSynchronize(kCFPreferencesAnyApplication);
    CFPropertyListRef val = CFPreferencesCopyAppValue(CFSTR("com.apple.sound.beep.feedback"), kCFPreferencesAnyApplication);
    BOOL enabled = NO;
    if (val) {
        if (CFGetTypeID(val) == CFNumberGetTypeID()) {
            int iv = 0;
            if (CFNumberGetValue((CFNumberRef)val, kCFNumberIntType, &iv)) {
                enabled = (iv != 0);
            }
        } else if (CFGetTypeID(val) == CFBooleanGetTypeID()) {
            enabled = CFBooleanGetValue((CFBooleanRef)val);
        }
        CFRelease(val);
    }
    return shiftHeld ? !enabled : enabled;
}

static void DKPlayNativeVolumeFeedbackSound(void) {
    static NSSound *cachedSound = nil;
    static BOOL loaded = NO;
    if (!loaded) {
        loaded = YES;
        NSString *path = @"/System/Library/LoginPlugins/BezelServices.loginPlugin/Contents/Resources/volume.aiff";
        if ([NSFileManager.defaultManager fileExistsAtPath:path]) {
            cachedSound = [[NSSound alloc] initWithContentsOfFile:path byReference:YES];
        }
    }
    if (cachedSound) {
        [cachedSound stop];
        [cachedSound play];
    }
}

#pragma mark - DKSystemHUDEvent

@implementation DKSystemHUDEvent

- (id)copyWithZone:(nullable NSZone *)zone {
    DKSystemHUDEvent *c = [[DKSystemHUDEvent allocWithZone:zone] init];
    c.kind = self.kind;
    c.value = self.value;
    c.muted = self.muted;
    c.bluetoothOutput = self.bluetoothOutput;
    c.direction = self.direction;
    c.limitBump = self.limitBump;
    return c;
}

@end

#pragma mark - DKInstalledAudioListener

@interface DKInstalledAudioListener : NSObject
@property (nonatomic, assign) AudioDeviceID deviceID;
@property (nonatomic, assign) AudioObjectPropertyAddress address;
@property (nonatomic, copy) AudioObjectPropertyListenerBlock block;
@end

@implementation DKInstalledAudioListener
@end

#pragma mark - DKSystemHUDMonitor

@interface DKSystemHUDMonitor ()
@property (nonatomic, assign) BOOL observeSystem;
@property (nonatomic, assign, readwrite) BOOL active;
@property (nonatomic, assign, readwrite) BOOL interceptionAvailable;
@property (nonatomic, assign, readwrite) BOOL bluetoothOutput;
@property (nonatomic, strong, readwrite, nullable) DKSystemHUDEvent *lastEvent;
@property (nonatomic, assign) BOOL pausedForSleep;

// CGEventTap state
@property (nonatomic, assign) CFMachPortRef eventTap;
@property (nonatomic, assign) CFRunLoopSourceRef eventTapSource;
@property (nonatomic, strong, nullable) NSTimer *tapRetryTimer;
@property (nonatomic, assign) NSInteger tapRetryAttempts;
@property (nonatomic, assign) CFAbsoluteTime tapRetryStartedAt;

// CoreAudio state (accessed on audioQueue + protected by stateLock)
@property (nonatomic, strong) dispatch_queue_t audioQueue;
@property (nonatomic, assign) AudioDeviceID currentAudioDeviceID;
@property (nonatomic, assign) BOOL defaultDeviceListenerInstalled;
@property (nonatomic, copy, nullable) AudioObjectPropertyListenerBlock defaultDeviceBlock;
@property (nonatomic, strong) NSMutableArray<DKInstalledAudioListener *> *deviceListeners;
@property (nonatomic, strong) NSMutableDictionary<NSNumber *, NSNumber *> *volumeByDevice;
@property (nonatomic, assign) BOOL hasMostRecentVolume;
@property (nonatomic, assign) float mostRecentVolume;
@property (nonatomic, assign) float pendingVolumeDelta;
@property (nonatomic, assign) BOOL volumeAdjustScheduled;
@property (nonatomic, assign) BOOL pendingVolumePlayFeedback;
@property (nonatomic, assign) BOOL hasLastEmittedVolume;
@property (nonatomic, assign) float lastEmittedVolume;
@property (nonatomic, assign) BOOL lastEmittedMuted;
@property (nonatomic, assign) CFAbsoluteTime suppressExternalVolumeUntil;

// Brightness 3-tier state
@property (nonatomic, strong, nullable) id cbDisplayClient;
@property (nonatomic, assign) DKCBGetBrightnessFn cbDisplayGetter;
@property (nonatomic, assign) DKCBSetBrightnessFn cbDisplaySetter;
@property (nonatomic, assign) void *displayServicesHandle;
@property (nonatomic, assign) DKDisplayServicesGetBrightnessFn dsGetBrightness;
@property (nonatomic, assign) DKDisplayServicesSetBrightnessFn dsSetBrightness;
@property (nonatomic, assign) CGDirectDisplayID mainDisplayID;
@property (nonatomic, assign) BOOL hasConfirmedBrightness;
@property (nonatomic, assign) float confirmedBrightness;
@property (nonatomic, assign) float brightnessAnimStart;
@property (nonatomic, assign) float brightnessAnimTarget;
@property (nonatomic, assign) CFAbsoluteTime brightnessAnimStartTime;
@property (nonatomic, assign) NSTimeInterval brightnessAnimDuration;
@property (nonatomic, strong, nullable) NSTimer *brightnessAnimTimer;
@property (nonatomic, assign) float pendingBrightnessDelta;
@property (nonatomic, assign) BOOL brightnessAdjustScheduled;
@property (nonatomic, assign) NSInteger brightnessLastDirection;

// Keyboard backlight state
@property (nonatomic, strong, nullable) id cbKeyboardClient;
@property (nonatomic, assign) DKCBGetBrightnessFn cbKeyboardGetter;
@property (nonatomic, assign) DKCBSetBrightnessFn cbKeyboardSetter;
@property (nonatomic, assign) BOOL hasConfirmedBacklight;
@property (nonatomic, assign) float confirmedBacklight;

// OSDUIHelper suppression state
@property (nonatomic, strong) dispatch_queue_t osdQueue;
@property (nonatomic, strong, nullable) dispatch_source_t osdWatcherTimer;
@property (nonatomic, assign) pid_t lastSuspendedOSDPID;
@property (nonatomic, assign) NSInteger osdStableChecks;
@end

static CGEventRef DKMediaKeyTapCallback(CGEventTapProxy proxy,
                                        CGEventType type,
                                        CGEventRef cgEvent,
                                        void *userInfo);

@implementation DKSystemHUDMonitor {
    os_unfair_lock _stateLock;
    void *_audioQueueKey;
}

- (instancetype)init {
    return [self initWithObserveSystem:YES];
}

- (instancetype)initWithObserveSystem:(BOOL)observeSystem {
    self = [super init];
    if (self) {
        _observeSystem = observeSystem;
        _stateLock = OS_UNFAIR_LOCK_INIT;
        _audioQueue = dispatch_queue_create("com.william.cove.system-hud.audio", DISPATCH_QUEUE_SERIAL);
        _audioQueueKey = &_audioQueueKey;
        dispatch_queue_set_specific(_audioQueue, _audioQueueKey, _audioQueueKey, NULL);
        _osdQueue = dispatch_queue_create("com.william.cove.system-hud.osd", DISPATCH_QUEUE_SERIAL);
        _deviceListeners = [NSMutableArray array];
        _volumeByDevice = [NSMutableDictionary dictionary];
        _mainDisplayID = CGMainDisplayID();
        _lastSuspendedOSDPID = -1;
        if (observeSystem) {
            [self loadBrightnessBackends];
        }
    }
    return self;
}

- (void)dealloc {
    [self stop];
    if (_displayServicesHandle) {
        dlclose(_displayServicesHandle);
        _displayServicesHandle = NULL;
    }
}

#pragma mark - Lifecycle

- (void)start {
    if (self.active) return;
    self.active = YES;
    self.pausedForSleep = NO;
    if (!self.observeSystem) return;

    [self installAudioObservers];
    if (![self installMediaKeyEventTap]) {
        [self scheduleTapRetry];
    }
    [self startOSDSuppression];
}

- (void)stop {
    if (!self.active && !self.eventTap && !self.osdWatcherTimer) return;
    self.active = NO;

    [self cancelTapRetry];
    [self teardownMediaKeyEventTap];

    [self.brightnessAnimTimer invalidate];
    self.brightnessAnimTimer = nil;
    self.pendingBrightnessDelta = 0.0f;
    self.brightnessAdjustScheduled = NO;

    if (self.observeSystem) {
        [self removeAudioObservers];
        [self stopOSDSuppressionAndRestore:YES];
    }
}

- (void)pauseForSleepOrLock {
    self.pausedForSleep = YES;
    if (!self.observeSystem || !self.active) return;
    [self stopOSDSuppressionAndRestore:NO];
}

- (void)resumeAfterWakeOrUnlock {
    self.pausedForSleep = NO;
    if (!self.observeSystem || !self.active) return;

    if (self.eventTap) {
        CGEventTapEnable(self.eventTap, true);
    } else if (!self.tapRetryTimer) {
        if (![self installMediaKeyEventTap]) {
            [self scheduleTapRetry];
        }
    }
    self.lastSuspendedOSDPID = -1;
    [self startOSDSuppression];
}

#pragma mark - Event Dispatch

- (void)emitEvent:(DKSystemHUDEvent *)event {
    if (!event) return;
    DKSystemHUDEvent *copy = [event copy];
    void (^deliver)(void) = ^{
        self.lastEvent = copy;
        id<DKSystemHUDMonitorDelegate> del = self.delegate;
        if (del) {
            [del systemHUDMonitor:self didReceiveEvent:copy];
        }
    };
    if (NSThread.isMainThread) {
        deliver();
    } else {
        dispatch_async(dispatch_get_main_queue(), deliver);
    }
}

- (void)injectTestEventOfKind:(DKSystemHUDKind)kind
                        value:(float)value
                        muted:(BOOL)muted
                    direction:(NSInteger)direction {
    [self injectTestEventOfKind:kind
                          value:value
                          muted:muted
                      direction:direction
                bluetoothOutput:NO
                      limitBump:NO];
}

- (void)injectTestEventOfKind:(DKSystemHUDKind)kind
                        value:(float)value
                        muted:(BOOL)muted
                    direction:(NSInteger)direction
              bluetoothOutput:(BOOL)bluetoothOutput
                    limitBump:(BOOL)limitBump {
    DKSystemHUDEvent *ev = [[DKSystemHUDEvent alloc] init];
    ev.kind = kind;
    ev.value = DKClamp01(value);
    ev.muted = muted;
    ev.bluetoothOutput = bluetoothOutput;
    ev.direction = (direction > 0) ? 1 : ((direction < 0) ? -1 : 0);
    ev.limitBump = limitBump;
    [self emitEvent:ev];
}

#pragma mark - CGEventTap Media Key Interception

- (BOOL)installMediaKeyEventTap {
    if (self.eventTap) return YES;

    CGEventMask mask = CGEventMaskBit(kDKNXSysDefinedEventType);
    CGEventTapLocation locations[2] = { kCGHIDEventTap, kCGSessionEventTap };
    CFMachPortRef tap = NULL;
    for (int i = 0; i < 2; ++i) {
        tap = CGEventTapCreate(locations[i],
                               kCGHeadInsertEventTap,
                               kCGEventTapOptionDefault,
                               mask,
                               DKMediaKeyTapCallback,
                               (__bridge void *)self);
        if (tap) break;
    }
    if (!tap) {
        self.interceptionAvailable = NO;
        return NO;
    }

    CFRunLoopSourceRef source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0);
    if (!source) {
        CFMachPortInvalidate(tap);
        CFRelease(tap);
        self.interceptionAvailable = NO;
        return NO;
    }

    self.eventTap = tap;
    self.eventTapSource = source;
    CFRunLoopAddSource(CFRunLoopGetMain(), source, kCFRunLoopCommonModes);
    CGEventTapEnable(tap, true);
    self.interceptionAvailable = YES;
    [self cancelTapRetry];
    return YES;
}

- (void)teardownMediaKeyEventTap {
    self.interceptionAvailable = NO;
    if (self.eventTap) {
        CGEventTapEnable(self.eventTap, false);
        CFMachPortInvalidate(self.eventTap);
    }
    if (self.eventTapSource) {
        CFRunLoopRemoveSource(CFRunLoopGetMain(), self.eventTapSource, kCFRunLoopCommonModes);
        CFRelease(self.eventTapSource);
        self.eventTapSource = NULL;
    }
    if (self.eventTap) {
        CFRelease(self.eventTap);
        self.eventTap = NULL;
    }
}

- (void)scheduleTapRetry {
    if (self.tapRetryTimer || !self.active) return;
    self.tapRetryStartedAt = CFAbsoluteTimeGetCurrent();
    self.tapRetryAttempts = 0;
    [self installTapRetryTimerWithInterval:2.0];
}

- (void)installTapRetryTimerWithInterval:(NSTimeInterval)interval {
    [self.tapRetryTimer invalidate];
    __weak typeof(self) weakSelf = self;
    NSTimer *timer = [NSTimer scheduledTimerWithTimeInterval:interval repeats:YES block:^(NSTimer * _Nonnull t) {
        __strong typeof(weakSelf) s = weakSelf;
        if (!s || !s.active || s.eventTap) {
            [t invalidate];
            if (s) s.tapRetryTimer = nil;
            return;
        }
        s.tapRetryAttempts += 1;
        CFAbsoluteTime elapsed = CFAbsoluteTimeGetCurrent() - s.tapRetryStartedAt;
        if (elapsed >= 3600.0) {
            [s cancelTapRetry];
            return;
        }
        if (s.tapRetryAttempts == 30) {
            [s installTapRetryTimerWithInterval:15.0];
        }
        if (!AXIsProcessTrusted()) return;
        if ([s installMediaKeyEventTap]) {
            [s suppressOSDUIHelperNow];
        }
    }];
    timer.tolerance = interval * 0.2;
    self.tapRetryTimer = timer;
}

- (void)cancelTapRetry {
    [self.tapRetryTimer invalidate];
    self.tapRetryTimer = nil;
    self.tapRetryAttempts = 0;
}

- (BOOL)shouldInterceptKeyCode:(int32_t)keyCode modifiers:(NSEventModifierFlags)mods {
    NSEventModifierFlags clean = mods & NSEventModifierFlagDeviceIndependentFlagsMask;
    BOOL hasOption = (clean & NSEventModifierFlagOption) != 0;
    BOOL hasShift = (clean & NSEventModifierFlagShift) != 0;
    BOOL hasCommand = (clean & NSEventModifierFlagCommand) != 0;

    // Preserve native macOS Option+Volume -> Sound Settings & Option+Brightness -> Display Settings
    // while allowing Option+Shift fine 1/64 steps!
    if (hasOption && !hasShift) {
        return NO;
    }

    switch (keyCode) {
        case kDKNXKeySoundUp:
        case kDKNXKeySoundDown:
        case kDKNXKeyMute:
            return YES;
        case kDKNXKeyBrightnessUp:
        case kDKNXKeyBrightnessDown:
            if (hasCommand) {
                return [self hasKeyboardBacklightBackend];
            }
            return [self hasDisplayBrightnessBackend];
        case kDKNXKeyIlluminationUp:
        case kDKNXKeyIlluminationDown:
            return [self hasKeyboardBacklightBackend];
        default:
            return NO;
    }
}

- (CGEventRef)handleTapEvent:(CGEventRef)cgEvent type:(CGEventType)type {
    if (type == kCGEventTapDisabledByTimeout || type == kCGEventTapDisabledByUserInput) {
        if (self.active && self.eventTap) {
            CGEventTapEnable(self.eventTap, true);
            [self suppressOSDUIHelperNow];
        }
        return cgEvent;
    }

    if (!self.active || self.pausedForSleep || type != (CGEventType)kDKNXSysDefinedEventType) {
        return cgEvent;
    }

    NSEvent *nsEvent = [NSEvent eventWithCGEvent:cgEvent];
    if (!nsEvent || nsEvent.subtype != 8) {
        return cgEvent;
    }

    NSInteger data1 = nsEvent.data1;
    int32_t keyCode = (int32_t)((data1 & 0xFFFF0000L) >> 16);
    NSInteger keyFlags = data1 & 0x0000FFFFL;
    BOOL isKeyDown = (((keyFlags & 0xFF00L) >> 8) == 0xAL);
    NSEventModifierFlags mods = nsEvent.modifierFlags & NSEventModifierFlagDeviceIndependentFlagsMask;

    if (![self shouldInterceptKeyCode:keyCode modifiers:mods]) {
        return cgEvent;
    }
    if (!isKeyDown) {
        return NULL; // Swallow matching key-up for intercepted media keys
    }

    BOOL fine = ((mods & NSEventModifierFlagOption) != 0) && ((mods & NSEventModifierFlagShift) != 0);
    BOOL shiftOnly = ((mods & NSEventModifierFlagShift) != 0) && ((mods & NSEventModifierFlagOption) == 0);
    BOOL hasCommand = (mods & NSEventModifierFlagCommand) != 0;
    float step = fine ? kDKFineStep : kDKStandardStep;

    __weak typeof(self) weakSelf = self;
    switch (keyCode) {
        case kDKNXKeySoundUp: {
            dispatch_async(dispatch_get_main_queue(), ^{
                [weakSelf enqueueVolumeDelta:step shiftHeld:shiftOnly];
            });
            return NULL;
        }
        case kDKNXKeySoundDown: {
            dispatch_async(dispatch_get_main_queue(), ^{
                [weakSelf enqueueVolumeDelta:-step shiftHeld:shiftOnly];
            });
            return NULL;
        }
        case kDKNXKeyMute: {
            dispatch_async(dispatch_get_main_queue(), ^{
                [weakSelf toggleMute];
            });
            return NULL;
        }
        case kDKNXKeyBrightnessUp: {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (hasCommand) {
                    [weakSelf adjustKeyboardBacklightBy:step];
                } else {
                    [weakSelf enqueueBrightnessDelta:step];
                }
            });
            return NULL;
        }
        case kDKNXKeyBrightnessDown: {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (hasCommand) {
                    [weakSelf adjustKeyboardBacklightBy:-step];
                } else {
                    [weakSelf enqueueBrightnessDelta:-step];
                }
            });
            return NULL;
        }
        case kDKNXKeyIlluminationUp: {
            dispatch_async(dispatch_get_main_queue(), ^{
                [weakSelf adjustKeyboardBacklightBy:step];
            });
            return NULL;
        }
        case kDKNXKeyIlluminationDown: {
            dispatch_async(dispatch_get_main_queue(), ^{
                [weakSelf adjustKeyboardBacklightBy:-step];
            });
            return NULL;
        }
        default:
            return cgEvent;
    }
}

static CGEventRef DKMediaKeyTapCallback(CGEventTapProxy proxy,
                                        CGEventType type,
                                        CGEventRef cgEvent,
                                        void *userInfo) {
    (void)proxy;
    if (!userInfo) return cgEvent;
    DKSystemHUDMonitor *monitor = (__bridge DKSystemHUDMonitor *)userInfo;
    return [monitor handleTapEvent:cgEvent type:type];
}

#pragma mark - CoreAudio Volume Engine

- (AudioDeviceID)resolveDefaultOutputDevice {
    AudioDeviceID devID = kAudioObjectUnknown;
    UInt32 sz = sizeof(devID);
    AudioObjectPropertyAddress addr = {
        kAudioHardwarePropertyDefaultOutputDevice,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMain
    };
    OSStatus st = AudioObjectGetPropertyData(kAudioObjectSystemObject, &addr, 0, NULL, &sz, &devID);
    return (st == noErr) ? devID : kAudioObjectUnknown;
}

- (BOOL)queryIsBluetoothDevice:(AudioDeviceID)devID {
    if (devID == kAudioObjectUnknown) return NO;
    UInt32 transport = 0;
    UInt32 sz = sizeof(transport);
    AudioObjectPropertyAddress addr = {
        kAudioDevicePropertyTransportType,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMain
    };
    OSStatus st = AudioObjectGetPropertyData(devID, &addr, 0, NULL, &sz, &transport);
    if (st != noErr) return NO;
    return (transport == kAudioDeviceTransportTypeBluetooth ||
            transport == kAudioDeviceTransportTypeBluetoothLE);
}

- (BOOL)readScalarVolume:(float *)outVol onDevice:(AudioDeviceID)devID {
    if (devID == kAudioObjectUnknown || !outVol) return NO;
    AudioObjectPropertyElement elems[3] = { kAudioObjectPropertyElementMain, 1, 2 };
    BOOL gotMain = NO;
    float mainVal = 0.0f;
    float sum = 0.0f;
    int count = 0;

    for (int i = 0; i < 3; ++i) {
        AudioObjectPropertyAddress addr = DKAudioOutputAddress(kAudioDevicePropertyVolumeScalar, elems[i]);
        if (!AudioObjectHasProperty(devID, &addr)) continue;
        Float32 v = 0.0f;
        UInt32 sz = sizeof(v);
        if (AudioObjectGetPropertyData(devID, &addr, 0, NULL, &sz, &v) == noErr) {
            if (elems[i] == kAudioObjectPropertyElementMain) {
                gotMain = YES;
                mainVal = v;
            }
            sum += v;
            count++;
        }
    }
    if (gotMain) {
        *outVol = DKClamp01(mainVal);
        return YES;
    }
    if (count > 0) {
        *outVol = DKClamp01(sum / (float)count);
        return YES;
    }
    return NO;
}

- (BOOL)readVirtualMainVolume:(float *)outVol onDevice:(AudioDeviceID)devID {
    if (devID == kAudioObjectUnknown || !outVol) return NO;
    AudioObjectPropertyAddress addr = DKAudioOutputAddress(kDKVirtualMainVolumeSelector, kAudioObjectPropertyElementMain);
    if (!AudioObjectHasProperty(devID, &addr)) return NO;
    Float32 v = 0.0f;
    UInt32 sz = sizeof(v);
    if (AudioObjectGetPropertyData(devID, &addr, 0, NULL, &sz, &v) == noErr) {
        *outVol = DKClamp01(v);
        return YES;
    }
    return NO;
}

- (BOOL)readKnownVolume:(float *)outVol onDevice:(AudioDeviceID)devID {
    float v = 0.0f;
    if ([self readScalarVolume:&v onDevice:devID] || [self readVirtualMainVolume:&v onDevice:devID]) {
        os_unfair_lock_lock(&_stateLock);
        self.volumeByDevice[@(devID)] = @(v);
        self.mostRecentVolume = v;
        self.hasMostRecentVolume = YES;
        os_unfair_lock_unlock(&_stateLock);
        if (outVol) *outVol = v;
        return YES;
    }
    os_unfair_lock_lock(&_stateLock);
    NSNumber *cached = self.volumeByDevice[@(devID)];
    BOOL hasFallback = (cached != nil) || self.hasMostRecentVolume;
    float fallback = cached ? cached.floatValue : self.mostRecentVolume;
    os_unfair_lock_unlock(&_stateLock);
    if (hasFallback && outVol) {
        *outVol = fallback;
        return YES;
    }
    return NO;
}

- (BOOL)readMuteStateOnDevice:(AudioDeviceID)devID {
    if (devID == kAudioObjectUnknown) return NO;
    AudioObjectPropertyElement elems[3] = { kAudioObjectPropertyElementMain, 1, 2 };
    BOOL gotAny = NO;
    BOOL allMuted = YES;
    for (int i = 0; i < 3; ++i) {
        AudioObjectPropertyAddress addr = DKAudioOutputAddress(kAudioDevicePropertyMute, elems[i]);
        if (!AudioObjectHasProperty(devID, &addr)) continue;
        UInt32 m = 0;
        UInt32 sz = sizeof(m);
        if (AudioObjectGetPropertyData(devID, &addr, 0, NULL, &sz, &m) == noErr) {
            gotAny = YES;
            if (m == 0) allMuted = NO;
        }
    }
    return gotAny ? allMuted : NO;
}

- (BOOL)writeMuteState:(BOOL)muted onDevice:(AudioDeviceID)devID {
    if (devID == kAudioObjectUnknown) return NO;
    AudioObjectPropertyElement elems[3] = { kAudioObjectPropertyElementMain, 1, 2 };
    UInt32 flag = muted ? 1 : 0;
    BOOL wrote = NO;
    for (int i = 0; i < 3; ++i) {
        AudioObjectPropertyAddress addr = DKAudioOutputAddress(kAudioDevicePropertyMute, elems[i]);
        if (!AudioObjectHasProperty(devID, &addr)) continue;
        Boolean settable = false;
        if (AudioObjectIsPropertySettable(devID, &addr, &settable) != noErr || !settable) continue;
        UInt32 v = flag;
        if (AudioObjectSetPropertyData(devID, &addr, 0, NULL, sizeof(v), &v) == noErr) {
            wrote = YES;
        }
    }
    return wrote;
}

- (BOOL)writeVolume:(float)value onDevice:(AudioDeviceID)devID {
    if (devID == kAudioObjectUnknown) return NO;
    float clamped = DKClamp01(value);
    BOOL currentlyMuted = [self readMuteStateOnDevice:devID];
    if (clamped <= kDKSilenceThreshold) {
        if (!currentlyMuted) [self writeMuteState:YES onDevice:devID];
    } else if (currentlyMuted) {
        [self writeMuteState:NO onDevice:devID];
    }

    AudioObjectPropertyElement elems[3] = { kAudioObjectPropertyElementMain, 1, 2 };
    BOOL wrote = NO;
    for (int i = 0; i < 3; ++i) {
        AudioObjectPropertyAddress addr = DKAudioOutputAddress(kAudioDevicePropertyVolumeScalar, elems[i]);
        if (!AudioObjectHasProperty(devID, &addr)) continue;
        Boolean settable = false;
        if (AudioObjectIsPropertySettable(devID, &addr, &settable) != noErr || !settable) continue;
        Float32 v = clamped;
        if (AudioObjectSetPropertyData(devID, &addr, 0, NULL, sizeof(v), &v) == noErr) {
            wrote = YES;
        }
    }
    if (!wrote) {
        AudioObjectPropertyAddress vAddr = DKAudioOutputAddress(kDKVirtualMainVolumeSelector, kAudioObjectPropertyElementMain);
        if (AudioObjectHasProperty(devID, &vAddr)) {
            Float32 v = clamped;
            if (AudioObjectSetPropertyData(devID, &vAddr, 0, NULL, sizeof(v), &v) == noErr) {
                wrote = YES;
            }
        }
    }
    if (wrote) {
        os_unfair_lock_lock(&_stateLock);
        self.volumeByDevice[@(devID)] = @(clamped);
        self.mostRecentVolume = clamped;
        self.hasMostRecentVolume = YES;
        os_unfair_lock_unlock(&_stateLock);
    }
    return wrote;
}

- (void)removeDeviceAudioListenersLockedOnAudioQueue {
    for (DKInstalledAudioListener *listener in self.deviceListeners) {
        AudioObjectPropertyAddress addr = listener.address;
        AudioObjectRemovePropertyListenerBlock(listener.deviceID, &addr, self.audioQueue, listener.block);
    }
    [self.deviceListeners removeAllObjects];
}

- (void)attachAudioListenerSelector:(AudioObjectPropertySelector)selector
                            element:(AudioObjectPropertyElement)element
                           toDevice:(AudioDeviceID)devID {
    AudioObjectPropertyAddress addr = DKAudioOutputAddress(selector, element);
    if (!AudioObjectHasProperty(devID, &addr)) return;
    __weak typeof(self) weakSelf = self;
    AudioObjectPropertyListenerBlock blk = ^(UInt32 inNumberAddresses, const AudioObjectPropertyAddress *inAddresses) {
        (void)inNumberAddresses;
        (void)inAddresses;
        [weakSelf handleExternalAudioChangeOnAudioQueue];
    };
    if (AudioObjectAddPropertyListenerBlock(devID, &addr, self.audioQueue, blk) == noErr) {
        DKInstalledAudioListener *entry = [[DKInstalledAudioListener alloc] init];
        entry.deviceID = devID;
        entry.address = addr;
        entry.block = blk;
        [self.deviceListeners addObject:entry];
    }
}

- (void)installDeviceAudioListenersOnAudioQueue:(AudioDeviceID)devID {
    [self removeDeviceAudioListenersLockedOnAudioQueue];
    if (devID == kAudioObjectUnknown) return;

    AudioObjectPropertyElement elems[3] = { kAudioObjectPropertyElementMain, 1, 2 };
    for (int i = 0; i < 3; ++i) {
        AudioObjectPropertyAddress va = DKAudioOutputAddress(kAudioDevicePropertyVolumeScalar, elems[i]);
        if (AudioObjectHasProperty(devID, &va)) {
            [self attachAudioListenerSelector:kAudioDevicePropertyVolumeScalar element:elems[i] toDevice:devID];
            break;
        }
    }
    for (int i = 0; i < 3; ++i) {
        AudioObjectPropertyAddress ma = DKAudioOutputAddress(kAudioDevicePropertyMute, elems[i]);
        if (AudioObjectHasProperty(devID, &ma)) {
            [self attachAudioListenerSelector:kAudioDevicePropertyMute element:elems[i] toDevice:devID];
            break;
        }
    }
    [self attachAudioListenerSelector:kDKVirtualMainVolumeSelector
                              element:kAudioObjectPropertyElementMain
                             toDevice:devID];
}

- (void)installAudioObservers {
    __weak typeof(self) weakSelf = self;
    dispatch_async(self.audioQueue, ^{
        __strong typeof(weakSelf) s = weakSelf;
        if (!s || !s.active) return;

        AudioDeviceID devID = [s resolveDefaultOutputDevice];
        BOOL bt = [s queryIsBluetoothDevice:devID];
        os_unfair_lock_lock(&s->_stateLock);
        s.currentAudioDeviceID = devID;
        os_unfair_lock_unlock(&s->_stateLock);
        dispatch_async(dispatch_get_main_queue(), ^{
            s.bluetoothOutput = bt;
        });

        float initVol = 0.0f;
        if ([s readKnownVolume:&initVol onDevice:devID]) {
            s.lastEmittedVolume = initVol;
            s.lastEmittedMuted = [s readMuteStateOnDevice:devID];
            s.hasLastEmittedVolume = YES;
        }

        [s installDeviceAudioListenersOnAudioQueue:devID];

        if (!s.defaultDeviceListenerInstalled) {
            AudioObjectPropertyAddress addr = {
                kAudioHardwarePropertyDefaultOutputDevice,
                kAudioObjectPropertyScopeGlobal,
                kAudioObjectPropertyElementMain
            };
            AudioObjectPropertyListenerBlock blk = ^(UInt32 inNumberAddresses, const AudioObjectPropertyAddress *inAddresses) {
                (void)inNumberAddresses;
                (void)inAddresses;
                __strong typeof(weakSelf) ss = weakSelf;
                if (!ss || !ss.active) return;
                AudioDeviceID nextDev = [ss resolveDefaultOutputDevice];
                BOOL nextBT = [ss queryIsBluetoothDevice:nextDev];
                os_unfair_lock_lock(&ss->_stateLock);
                ss.currentAudioDeviceID = nextDev;
                os_unfair_lock_unlock(&ss->_stateLock);
                dispatch_async(dispatch_get_main_queue(), ^{
                    ss.bluetoothOutput = nextBT;
                });
                [ss installDeviceAudioListenersOnAudioQueue:nextDev];
                // Sync baseline silently on route switch (plugging in headphones should not flash HUD).
                float v = 0.0f;
                if ([ss readKnownVolume:&v onDevice:nextDev]) {
                    ss.lastEmittedVolume = v;
                    ss.lastEmittedMuted = [ss readMuteStateOnDevice:nextDev];
                    ss.hasLastEmittedVolume = YES;
                }
            };
            if (AudioObjectAddPropertyListenerBlock(kAudioObjectSystemObject, &addr, s.audioQueue, blk) == noErr) {
                s.defaultDeviceBlock = blk;
                s.defaultDeviceListenerInstalled = YES;
            }
        }
    });
}

- (void)removeAudioObservers {
    void (^cleanup)(void) = ^{
        [self removeDeviceAudioListenersLockedOnAudioQueue];
        if (self.defaultDeviceListenerInstalled && self.defaultDeviceBlock) {
            AudioObjectPropertyAddress addr = {
                kAudioHardwarePropertyDefaultOutputDevice,
                kAudioObjectPropertyScopeGlobal,
                kAudioObjectPropertyElementMain
            };
            AudioObjectRemovePropertyListenerBlock(kAudioObjectSystemObject, &addr, self.audioQueue, self.defaultDeviceBlock);
            self.defaultDeviceBlock = nil;
            self.defaultDeviceListenerInstalled = NO;
        }
    };
    if (dispatch_get_specific(_audioQueueKey) == _audioQueueKey) {
        cleanup();
    } else {
        dispatch_sync(self.audioQueue, cleanup);
    }
}

- (void)handleExternalAudioChangeOnAudioQueue {
    if (!self.active || self.pausedForSleep) return;
    if (CFAbsoluteTimeGetCurrent() < self.suppressExternalVolumeUntil) return;

    os_unfair_lock_lock(&_stateLock);
    AudioDeviceID devID = self.currentAudioDeviceID;
    os_unfair_lock_unlock(&_stateLock);

    float vol = 0.0f;
    if (![self readKnownVolume:&vol onDevice:devID]) return;
    BOOL muted = [self readMuteStateOnDevice:devID];
    BOOL bt = [self queryIsBluetoothDevice:devID];

    if (self.hasLastEmittedVolume &&
        fabsf(vol - self.lastEmittedVolume) < 0.004f &&
        muted == self.lastEmittedMuted) {
        return;
    }

    NSInteger dir = 0;
    if (self.hasLastEmittedVolume) {
        if (vol > self.lastEmittedVolume + 0.002f) dir = 1;
        else if (vol < self.lastEmittedVolume - 0.002f) dir = -1;
    }
    self.lastEmittedVolume = vol;
    self.lastEmittedMuted = muted;
    self.hasLastEmittedVolume = YES;

    DKSystemHUDEvent *ev = [[DKSystemHUDEvent alloc] init];
    ev.kind = DKSystemHUDKindVolume;
    ev.value = muted ? 0.0f : vol;
    ev.muted = muted || (vol <= kDKSilenceThreshold);
    ev.bluetoothOutput = bt;
    ev.direction = dir;
    ev.limitBump = NO;
    [self emitEvent:ev];
}

- (void)enqueueVolumeDelta:(float)delta shiftHeld:(BOOL)shiftHeld {
    if (!self.observeSystem || fabsf(delta) < 1e-6f) return;
    [self suppressOSDUIHelperNow];

    BOOL playFeedback = DKShouldPlayVolumeFeedbackWithShiftHeld(shiftHeld);
    os_unfair_lock_lock(&_stateLock);
    self.pendingVolumeDelta += delta;
    self.pendingVolumePlayFeedback = playFeedback;
    BOOL shouldSchedule = !self.volumeAdjustScheduled;
    if (shouldSchedule) self.volumeAdjustScheduled = YES;
    os_unfair_lock_unlock(&_stateLock);
    if (!shouldSchedule) return;

    __weak typeof(self) weakSelf = self;
    dispatch_async(self.audioQueue, ^{
        __strong typeof(weakSelf) s = weakSelf;
        if (!s || !s.active) return;

        os_unfair_lock_lock(&s->_stateLock);
        float d = s.pendingVolumeDelta;
        BOOL wantSound = s.pendingVolumePlayFeedback;
        AudioDeviceID devID = s.currentAudioDeviceID;
        s.pendingVolumeDelta = 0.0f;
        s.volumeAdjustScheduled = NO;
        os_unfair_lock_unlock(&s->_stateLock);

        if (devID == kAudioObjectUnknown) {
            devID = [s resolveDefaultOutputDevice];
            os_unfair_lock_lock(&s->_stateLock);
            s.currentAudioDeviceID = devID;
            os_unfair_lock_unlock(&s->_stateLock);
        }

        float cur = 0.0f;
        if (![s readKnownVolume:&cur onDevice:devID]) return;
        BOOL wasMuted = [s readMuteStateOnDevice:devID];
        float target = DKClamp01(cur + d);
        BOOL limitBump = ((d > 0.0f && cur >= 0.995f && !wasMuted) ||
                          (d < 0.0f && (cur <= 0.005f || wasMuted)));

        s.suppressExternalVolumeUntil = CFAbsoluteTimeGetCurrent() + 0.14;
        [s writeVolume:target onDevice:devID];

        BOOL nowMuted = [s readMuteStateOnDevice:devID] || (target <= kDKSilenceThreshold);
        BOOL bt = [s queryIsBluetoothDevice:devID];
        s.lastEmittedVolume = target;
        s.lastEmittedMuted = nowMuted;
        s.hasLastEmittedVolume = YES;

        DKSystemHUDEvent *ev = [[DKSystemHUDEvent alloc] init];
        ev.kind = DKSystemHUDKindVolume;
        ev.value = nowMuted ? 0.0f : target;
        ev.muted = nowMuted;
        ev.bluetoothOutput = bt;
        ev.direction = (d > 0.0f) ? 1 : -1;
        ev.limitBump = limitBump;
        [s emitEvent:ev];

        if (wantSound && !nowMuted) {
            dispatch_async(dispatch_get_main_queue(), ^{
                DKPlayNativeVolumeFeedbackSound();
            });
        }
    });
}

- (void)setVolumeLevel:(float)level {
    float clamped = DKClamp01(level);
    if (!self.observeSystem) {
        NSInteger dir = 0;
        if (self.lastEvent && self.lastEvent.kind == DKSystemHUDKindVolume) {
            if (clamped > self.lastEvent.value + 0.002f) dir = 1;
            else if (clamped < self.lastEvent.value - 0.002f) dir = -1;
        }
        [self injectTestEventOfKind:DKSystemHUDKindVolume
                              value:clamped
                              muted:(clamped <= kDKSilenceThreshold)
                          direction:dir];
        return;
    }

    [self suppressOSDUIHelperNow];
    __weak typeof(self) weakSelf = self;
    dispatch_async(self.audioQueue, ^{
        __strong typeof(weakSelf) s = weakSelf;
        if (!s) return;
        os_unfair_lock_lock(&s->_stateLock);
        AudioDeviceID devID = s.currentAudioDeviceID;
        os_unfair_lock_unlock(&s->_stateLock);
        if (devID == kAudioObjectUnknown) devID = [s resolveDefaultOutputDevice];

        float prev = s.hasLastEmittedVolume ? s.lastEmittedVolume : clamped;
        s.suppressExternalVolumeUntil = CFAbsoluteTimeGetCurrent() + 0.14;
        [s writeVolume:clamped onDevice:devID];

        BOOL nowMuted = [s readMuteStateOnDevice:devID] || (clamped <= kDKSilenceThreshold);
        BOOL bt = [s queryIsBluetoothDevice:devID];
        s.lastEmittedVolume = clamped;
        s.lastEmittedMuted = nowMuted;
        s.hasLastEmittedVolume = YES;

        DKSystemHUDEvent *ev = [[DKSystemHUDEvent alloc] init];
        ev.kind = DKSystemHUDKindVolume;
        ev.value = nowMuted ? 0.0f : clamped;
        ev.muted = nowMuted;
        ev.bluetoothOutput = bt;
        ev.direction = (clamped > prev + 0.002f) ? 1 : ((clamped < prev - 0.002f) ? -1 : 0);
        ev.limitBump = NO;
        [s emitEvent:ev];
    });
}

- (void)toggleMute {
    if (!self.observeSystem) {
        BOOL nextMuted = !(self.lastEvent && self.lastEvent.muted);
        float val = self.lastEvent ? self.lastEvent.value : 0.5f;
        [self injectTestEventOfKind:DKSystemHUDKindVolume
                              value:(nextMuted ? 0.0f : MAX(0.1f, val))
                              muted:nextMuted
                          direction:(nextMuted ? -1 : 1)];
        return;
    }

    [self suppressOSDUIHelperNow];
    __weak typeof(self) weakSelf = self;
    dispatch_async(self.audioQueue, ^{
        __strong typeof(weakSelf) s = weakSelf;
        if (!s) return;
        os_unfair_lock_lock(&s->_stateLock);
        AudioDeviceID devID = s.currentAudioDeviceID;
        os_unfair_lock_unlock(&s->_stateLock);
        if (devID == kAudioObjectUnknown) devID = [s resolveDefaultOutputDevice];

        BOOL nextMuted = ![s readMuteStateOnDevice:devID];
        s.suppressExternalVolumeUntil = CFAbsoluteTimeGetCurrent() + 0.14;
        [s writeMuteState:nextMuted onDevice:devID];

        float vol = 0.0f;
        [s readKnownVolume:&vol onDevice:devID];
        BOOL bt = [s queryIsBluetoothDevice:devID];
        s.lastEmittedVolume = vol;
        s.lastEmittedMuted = nextMuted;
        s.hasLastEmittedVolume = YES;

        DKSystemHUDEvent *ev = [[DKSystemHUDEvent alloc] init];
        ev.kind = DKSystemHUDKindVolume;
        ev.value = nextMuted ? 0.0f : vol;
        ev.muted = nextMuted;
        ev.bluetoothOutput = bt;
        ev.direction = nextMuted ? -1 : 1;
        ev.limitBump = NO;
        [s emitEvent:ev];
    });
}

#pragma mark - 3-Tier Display Brightness & Keyboard Backlight Backends

- (void)loadBrightnessBackends {
    // Tier 1: CoreBrightness.framework (display + keyboard backlight)
    NSArray<NSString *> *cbPaths = @[
        @"/System/Library/PrivateFrameworks/CoreBrightness.framework",
        @"/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness",
    ];
    BOOL cbLoaded = NO;
    for (NSString *path in cbPaths) {
        NSBundle *b = [NSBundle bundleWithPath:path];
        if (b && [b load]) {
            cbLoaded = YES;
            break;
        }
    }
    if (cbLoaded) {
        SEL dispGetSel = sel_registerName("brightnessForDisplay:");
        SEL dispSetSel = sel_registerName("setBrightness:forDisplay:");
        NSArray<NSString *> *dispNames = @[
            @"CBBrightnessProxy",
            @"CBDisplayBrightnessClient",
            @"BrightnessSystemClient",
            @"DisplayBrightnessClient",
        ];
        for (NSString *name in dispNames) {
            Class cls = NSClassFromString(name);
            if (cls && [cls instancesRespondToSelector:dispGetSel] && [cls instancesRespondToSelector:dispSetSel]) {
                id inst = [[cls alloc] init];
                if (inst) {
                    Method gm = class_getInstanceMethod(object_getClass(inst), dispGetSel);
                    Method sm = class_getInstanceMethod(object_getClass(inst), dispSetSel);
                    if (gm && sm) {
                        self.cbDisplayClient = inst;
                        self.cbDisplayGetter = (DKCBGetBrightnessFn)method_getImplementation(gm);
                        self.cbDisplaySetter = (DKCBSetBrightnessFn)method_getImplementation(sm);
                        break;
                    }
                }
            }
        }

        SEL kbGetSel = sel_registerName("brightnessForKeyboard:");
        SEL kbSetSel = sel_registerName("setBrightness:forKeyboard:");
        Class kbCls = NSClassFromString(@"KeyboardBrightnessClient");
        if (kbCls && [kbCls instancesRespondToSelector:kbGetSel] && [kbCls instancesRespondToSelector:kbSetSel]) {
            id inst = [[kbCls alloc] init];
            if (inst) {
                Method gm = class_getInstanceMethod(object_getClass(inst), kbGetSel);
                Method sm = class_getInstanceMethod(object_getClass(inst), kbSetSel);
                if (gm && sm) {
                    self.cbKeyboardClient = inst;
                    self.cbKeyboardGetter = (DKCBGetBrightnessFn)method_getImplementation(gm);
                    self.cbKeyboardSetter = (DKCBSetBrightnessFn)method_getImplementation(sm);
                }
            }
        }
    }

    // Tier 2: DisplayServices.framework
    void *ds = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_NOW);
    if (ds) {
        self.displayServicesHandle = ds;
        self.dsGetBrightness = (DKDisplayServicesGetBrightnessFn)dlsym(ds, "DisplayServicesGetBrightness");
        self.dsSetBrightness = (DKDisplayServicesSetBrightnessFn)dlsym(ds, "DisplayServicesSetBrightness");
    }

    float initialB = 0.0f;
    if ([self readSystemBrightness:&initialB]) {
        self.confirmedBrightness = initialB;
        self.hasConfirmedBrightness = YES;
    }
}

- (BOOL)hasDisplayBrightnessBackend {
    if (self.cbDisplayClient && self.cbDisplayGetter && self.cbDisplaySetter) return YES;
    if (self.dsGetBrightness && self.dsSetBrightness) return YES;
    float tmp = 0.0f;
    return [self readSystemBrightness:&tmp];
}

- (BOOL)hasKeyboardBacklightBackend {
    if (self.cbKeyboardClient && self.cbKeyboardGetter && self.cbKeyboardSetter) return YES;
    io_service_t svc = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleHIDKeyboardEventDriverV2"));
    if (svc != IO_OBJECT_NULL) {
        IOObjectRelease(svc);
        return YES;
    }
    return NO;
}

- (BOOL)readSystemBrightness:(float *)outValue {
    if (!outValue) return NO;
    // Tier 1: CoreBrightness
    if (self.cbDisplayClient && self.cbDisplayGetter) {
        SEL sel = sel_registerName("brightnessForDisplay:");
        float v = self.cbDisplayGetter(self.cbDisplayClient, sel, 0ULL);
        if (!isnan(v) && v >= 0.0f && v <= 1.0f) {
            float c = DKClamp01(v);
            self.confirmedBrightness = c;
            self.hasConfirmedBrightness = YES;
            *outValue = c;
            return YES;
        }
    }
    // Tier 2: DisplayServices
    if (self.dsGetBrightness) {
        float v = 0.0f;
        if (self.dsGetBrightness(self.mainDisplayID, &v) == kIOReturnSuccess) {
            float c = DKClamp01(v);
            self.confirmedBrightness = c;
            self.hasConfirmedBrightness = YES;
            *outValue = c;
            return YES;
        }
        self.mainDisplayID = CGMainDisplayID();
        if (self.dsGetBrightness(self.mainDisplayID, &v) == kIOReturnSuccess) {
            float c = DKClamp01(v);
            self.confirmedBrightness = c;
            self.hasConfirmedBrightness = YES;
            *outValue = c;
            return YES;
        }
    }
    // Tier 3: IOKit IODisplayConnect
    io_iterator_t it = IO_OBJECT_NULL;
    if (IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IODisplayConnect"), &it) == KERN_SUCCESS) {
        io_service_t svc = IOIteratorNext(it);
        IOObjectRelease(it);
        if (svc != IO_OBJECT_NULL) {
            float v = 0.0f;
            IOReturn r = IODisplayGetFloatParameter(svc, kNilOptions, CFSTR(kIODisplayBrightnessKey), &v);
            IOObjectRelease(svc);
            if (r == kIOReturnSuccess) {
                float c = DKClamp01(v);
                self.confirmedBrightness = c;
                self.hasConfirmedBrightness = YES;
                *outValue = c;
                return YES;
            }
        }
    }
    if (self.hasConfirmedBrightness) {
        *outValue = self.confirmedBrightness;
        return YES;
    }
    return NO;
}

- (BOOL)writeSystemBrightness:(float)value {
    float c = DKClamp01(value);
    if (self.cbDisplayClient && self.cbDisplaySetter) {
        SEL sel = sel_registerName("setBrightness:forDisplay:");
        if (self.cbDisplaySetter(self.cbDisplayClient, sel, c, 0ULL)) {
            self.confirmedBrightness = c;
            self.hasConfirmedBrightness = YES;
            return YES;
        }
    }
    if (self.dsSetBrightness) {
        if (self.dsSetBrightness(self.mainDisplayID, c) == kIOReturnSuccess) {
            self.confirmedBrightness = c;
            self.hasConfirmedBrightness = YES;
            return YES;
        }
        self.mainDisplayID = CGMainDisplayID();
        if (self.dsSetBrightness(self.mainDisplayID, c) == kIOReturnSuccess) {
            self.confirmedBrightness = c;
            self.hasConfirmedBrightness = YES;
            return YES;
        }
    }
    io_iterator_t it = IO_OBJECT_NULL;
    if (IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IODisplayConnect"), &it) == KERN_SUCCESS) {
        io_service_t svc = IOIteratorNext(it);
        IOObjectRelease(it);
        if (svc != IO_OBJECT_NULL) {
            IOReturn r = IODisplaySetFloatParameter(svc, kNilOptions, CFSTR(kIODisplayBrightnessKey), c);
            IOObjectRelease(svc);
            if (r == kIOReturnSuccess) {
                self.confirmedBrightness = c;
                self.hasConfirmedBrightness = YES;
                return YES;
            }
        }
    }
    return NO;
}

- (void)enqueueBrightnessDelta:(float)delta {
    if (!self.observeSystem || fabsf(delta) < 1e-6f) return;
    self.pendingBrightnessDelta += delta;
    if (self.brightnessAdjustScheduled) return;
    self.brightnessAdjustScheduled = YES;

    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) s = weakSelf;
        if (!s || !s.active) return;
        s.brightnessAdjustScheduled = NO;
        float d = s.pendingBrightnessDelta;
        s.pendingBrightnessDelta = 0.0f;
        if (fabsf(d) < 1e-6f) return;

        float current = 0.0f;
        if (![s readSystemBrightness:&current]) return;
        float base = (s.brightnessAnimTimer != nil) ? s.brightnessAnimTarget : current;
        float target = DKClamp01(base + d);
        NSInteger dir = (d > 0.0f) ? 1 : -1;
        BOOL limitBump = ((d > 0.0f && base >= 0.995f) || (d < 0.0f && base <= 0.005f));

        s.brightnessLastDirection = dir;
        if (limitBump || fabsf(target - current) <= 0.0005f) {
            [s writeSystemBrightness:target];
            DKSystemHUDEvent *ev = [[DKSystemHUDEvent alloc] init];
            ev.kind = DKSystemHUDKindBrightness;
            ev.value = target;
            ev.direction = dir;
            ev.limitBump = limitBump;
            [s emitEvent:ev];
            return;
        }
        [s beginBrightnessAnimationFrom:current to:target direction:dir];
    });
}

- (void)beginBrightnessAnimationFrom:(float)start to:(float)target direction:(NSInteger)direction {
    [self.brightnessAnimTimer invalidate];
    self.brightnessAnimTimer = nil;

    // Immediately emit the target to the HUD so roll-digits & bar respond with zero latency
    // while display backlight eases smoothly over ~110ms (matches macOS native feeling!).
    DKSystemHUDEvent *hudEv = [[DKSystemHUDEvent alloc] init];
    hudEv.kind = DKSystemHUDKindBrightness;
    hudEv.value = target;
    hudEv.direction = direction;
    hudEv.limitBump = NO;
    [self emitEvent:hudEv];

    self.brightnessAnimStart = start;
    self.brightnessAnimTarget = target;
    self.brightnessAnimStartTime = CFAbsoluteTimeGetCurrent();
    self.brightnessAnimDuration = fmin(0.22, fmax(0.08, 0.08 + (double)fabsf(target - start) * 1.2));

    __weak typeof(self) weakSelf = self;
    NSTimer *timer = [NSTimer scheduledTimerWithTimeInterval:0.014 repeats:YES block:^(NSTimer * _Nonnull t) {
        __strong typeof(weakSelf) s = weakSelf;
        if (!s || !s.active) {
            [t invalidate];
            return;
        }
        double elapsed = CFAbsoluteTimeGetCurrent() - s.brightnessAnimStartTime;
        double progress = fmin(1.0, fmax(0.0, elapsed / s.brightnessAnimDuration));
        double eased = 1.0 - pow(1.0 - progress, 3.0);
        float val = s.brightnessAnimStart + (s.brightnessAnimTarget - s.brightnessAnimStart) * (float)eased;
        [s writeSystemBrightness:val];
        if (progress >= 1.0) {
            [t invalidate];
            s.brightnessAnimTimer = nil;
        }
    }];
    self.brightnessAnimTimer = timer;
    [NSRunLoop.mainRunLoop addTimer:timer forMode:NSRunLoopCommonModes];
    [timer fire];
}

- (void)setBrightnessLevel:(float)level {
    float clamped = DKClamp01(level);
    NSInteger dir = 0;
    if (self.lastEvent && self.lastEvent.kind == DKSystemHUDKindBrightness) {
        if (clamped > self.lastEvent.value + 0.002f) dir = 1;
        else if (clamped < self.lastEvent.value - 0.002f) dir = -1;
    }
    if (!self.observeSystem) {
        [self injectTestEventOfKind:DKSystemHUDKindBrightness value:clamped muted:NO direction:dir];
        return;
    }
    [self.brightnessAnimTimer invalidate];
    self.brightnessAnimTimer = nil;
    [self writeSystemBrightness:clamped];
    DKSystemHUDEvent *ev = [[DKSystemHUDEvent alloc] init];
    ev.kind = DKSystemHUDKindBrightness;
    ev.value = clamped;
    ev.direction = dir;
    ev.limitBump = NO;
    [self emitEvent:ev];
}

#pragma mark - Keyboard Backlight

- (BOOL)readKeyboardBacklight:(float *)outValue {
    if (!outValue) return NO;
    if (self.cbKeyboardClient && self.cbKeyboardGetter) {
        SEL sel = sel_registerName("brightnessForKeyboard:");
        float v = self.cbKeyboardGetter(self.cbKeyboardClient, sel, 1ULL);
        if (!isnan(v) && v >= 0.0f && v <= 1.0f) {
            float c = DKClamp01(v);
            self.confirmedBacklight = c;
            self.hasConfirmedBacklight = YES;
            *outValue = c;
            return YES;
        }
    }
    io_service_t svc = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleHIDKeyboardEventDriverV2"));
    if (svc != IO_OBJECT_NULL) {
        CFTypeRef prop = IORegistryEntryCreateCFProperty(svc, CFSTR("KeyboardBacklightBrightness"), kCFAllocatorDefault, 0);
        IOObjectRelease(svc);
        if (prop) {
            float raw = 0.0f;
            BOOL ok = (CFGetTypeID(prop) == CFNumberGetTypeID() && CFNumberGetValue((CFNumberRef)prop, kCFNumberFloatType, &raw));
            CFRelease(prop);
            if (ok) {
                float c = DKClamp01(raw / 342.0f);
                self.confirmedBacklight = c;
                self.hasConfirmedBacklight = YES;
                *outValue = c;
                return YES;
            }
        }
    }
    if (self.hasConfirmedBacklight) {
        *outValue = self.confirmedBacklight;
        return YES;
    }
    return NO;
}

- (BOOL)writeKeyboardBacklight:(float)value {
    float c = DKClamp01(value);
    if (self.cbKeyboardClient && self.cbKeyboardSetter) {
        SEL sel = sel_registerName("setBrightness:forKeyboard:");
        if (self.cbKeyboardSetter(self.cbKeyboardClient, sel, c, 1ULL)) {
            self.confirmedBacklight = c;
            self.hasConfirmedBacklight = YES;
            return YES;
        }
    }
    io_service_t svc = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleHIDKeyboardEventDriverV2"));
    if (svc != IO_OBJECT_NULL) {
        float scaled = c * 342.0f;
        CFNumberRef num = CFNumberCreate(kCFAllocatorDefault, kCFNumberFloatType, &scaled);
        BOOL ok = NO;
        if (num) {
            ok = (IORegistryEntrySetCFProperty(svc, CFSTR("KeyboardBacklightBrightness"), num) == KERN_SUCCESS);
            CFRelease(num);
        }
        IOObjectRelease(svc);
        if (ok) {
            self.confirmedBacklight = c;
            self.hasConfirmedBacklight = YES;
            return YES;
        }
    }
    return NO;
}

- (void)adjustKeyboardBacklightBy:(float)delta {
    if (!self.observeSystem || fabsf(delta) < 1e-6f) return;
    float cur = 0.0f;
    if (![self readKeyboardBacklight:&cur]) return;
    float target = DKClamp01(cur + delta);
    BOOL limitBump = ((delta > 0.0f && cur >= 0.995f) || (delta < 0.0f && cur <= 0.005f));
    [self writeKeyboardBacklight:target];

    DKSystemHUDEvent *ev = [[DKSystemHUDEvent alloc] init];
    ev.kind = DKSystemHUDKindKeyboardBacklight;
    ev.value = target;
    ev.direction = (delta > 0.0f) ? 1 : -1;
    ev.limitBump = limitBump;
    [self emitEvent:ev];
}

- (void)setKeyboardBacklightLevel:(float)level {
    float clamped = DKClamp01(level);
    NSInteger dir = 0;
    if (self.lastEvent && self.lastEvent.kind == DKSystemHUDKindKeyboardBacklight) {
        if (clamped > self.lastEvent.value + 0.002f) dir = 1;
        else if (clamped < self.lastEvent.value - 0.002f) dir = -1;
    }
    if (!self.observeSystem) {
        [self injectTestEventOfKind:DKSystemHUDKindKeyboardBacklight value:clamped muted:NO direction:dir];
        return;
    }
    [self writeKeyboardBacklight:clamped];
    DKSystemHUDEvent *ev = [[DKSystemHUDEvent alloc] init];
    ev.kind = DKSystemHUDKindKeyboardBacklight;
    ev.value = clamped;
    ev.direction = dir;
    ev.limitBump = NO;
    [self emitEvent:ev];
}

#pragma mark - Crash-Safe OSDUIHelper Suppression

- (void)freezeOSDUIHelperOnQueueIfRunning {
    if (!atomic_load(&gDKOSDSuppressionActive)) return;
    pid_t pid = DKFindNewestOSDUIHelperPID();
    if (pid <= 0) {
        self.lastSuspendedOSDPID = -1;
        return;
    }
    if (pid == self.lastSuspendedOSDPID) {
        self.osdStableChecks += 1;
        return;
    }

    if (DKIsOSDUIHelperShowingWindow(pid)) {
        // Never SIGSTOP a helper mid-HUD (that freezes the stock HUD on screen).
        // Kill it cleanly so its window disappears immediately; watcher will freeze any respawn.
        kill(pid, SIGKILL);
        self.lastSuspendedOSDPID = -1;
        self.osdStableChecks = 0;
        return;
    }

    if (kill(pid, SIGSTOP) == 0) {
        self.lastSuspendedOSDPID = pid;
        self.osdStableChecks = 0;
    }
}

- (void)suppressOSDUIHelperNow {
    if (!self.observeSystem || !self.active || self.pausedForSleep) return;
    __weak typeof(self) weakSelf = self;
    dispatch_async(self.osdQueue, ^{
        [weakSelf freezeOSDUIHelperOnQueueIfRunning];
    });
}

- (void)startOSDSuppression {
    if (!self.observeSystem || self.pausedForSleep) return;
    atomic_store(&gDKOSDSuppressionEverActive, YES);
    atomic_store(&gDKOSDSuppressionActive, YES);

    if (self.osdWatcherTimer) {
        dispatch_source_cancel(self.osdWatcherTimer);
        self.osdWatcherTimer = nil;
    }

    self.osdStableChecks = 0;
    __weak typeof(self) weakSelf = self;
    dispatch_async(self.osdQueue, ^{
        [weakSelf freezeOSDUIHelperOnQueueIfRunning];
    });

    dispatch_source_t timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, self.osdQueue);
    dispatch_source_set_timer(timer,
                              dispatch_time(DISPATCH_TIME_NOW, (int64_t)(300 * NSEC_PER_MSEC)),
                              (uint64_t)(1200 * NSEC_PER_MSEC),
                              (uint64_t)(250 * NSEC_PER_MSEC));
    dispatch_source_set_event_handler(timer, ^{
        __strong typeof(weakSelf) s = weakSelf;
        if (!s || !atomic_load(&gDKOSDSuppressionActive)) return;
        [s freezeOSDUIHelperOnQueueIfRunning];
    });
    self.osdWatcherTimer = timer;
    dispatch_resume(timer);
}

- (void)stopOSDSuppressionAndRestore:(BOOL)restoreHelper {
    atomic_store(&gDKOSDSuppressionActive, NO);
    if (self.osdWatcherTimer) {
        dispatch_source_cancel(self.osdWatcherTimer);
        self.osdWatcherTimer = nil;
    }
    if (!restoreHelper) return;

    dispatch_async(self.osdQueue, ^{
        pid_t pid = DKFindNewestOSDUIHelperPID();
        if (pid > 0) {
            // Kill a previously frozen helper instead of SIGCONT so launchd spawns a clean
            // instance with fresh display geometry and no stale queued HUD frames.
            kill(pid, SIGKILL);
        }
        self.lastSuspendedOSDPID = -1;
    });
}

+ (void)restoreSystemOSDOnTermination {
    BOOL wasActive = atomic_exchange(&gDKOSDSuppressionActive, NO);
    BOOL everActive = atomic_load(&gDKOSDSuppressionEverActive);
    if (!wasActive && !everActive) return;

    pid_t pid = DKFindNewestOSDUIHelperPID();
    if (pid > 0) {
        kill(pid, wasActive ? SIGKILL : SIGCONT);
    }
}

@end
