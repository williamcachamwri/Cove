#import "DKSystemHUDMonitor.h"
#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
#import <AudioToolbox/AudioToolbox.h>
#import <Carbon/Carbon.h>
#import <CoreAudio/CoreAudio.h>
#import <IOKit/IOKitLib.h>
#import <IOKit/graphics/IOGraphicsLib.h>
#import <IOKit/ps/IOPowerSources.h>
#import <IOKit/ps/IOPSKeys.h>
#import <dlfcn.h>
#import <fcntl.h>
#import <libproc.h>
#import <math.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <os/lock.h>
#import <signal.h>
#import <spawn.h>
#import <stdatomic.h>
#import <sys/proc_info.h>
#import <sys/wait.h>
#import <unistd.h>

extern char **environ;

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
static os_unfair_lock gDKOSDWatchdogLock = OS_UNFAIR_LOCK_INIT;
static int gDKOSDWatchdogWriteFD = -1;
static pid_t gDKOSDWatchdogPID = -1;

typedef int32_t (*DKDisplayServicesGetBrightnessFn)(uint32_t displayID, float *outBrightness);
typedef int32_t (*DKDisplayServicesSetBrightnessFn)(uint32_t displayID, float brightness);
typedef BOOL (*DKDisplayServicesCanChangeBrightnessFn)(uint32_t displayID);
typedef float (*DKCBGetBrightnessFn)(id, SEL, uint64_t);
typedef BOOL (*DKCBSetBrightnessFn)(id, SEL, float, uint64_t);

// Apple Silicon external display DDC/CI over IOAVService (dynamically resolved via dlsym)
typedef CFTypeRef (*DKIOAVServiceCreateFn)(CFAllocatorRef allocator);
typedef CFTypeRef (*DKIOAVServiceCreateWithServiceFn)(CFAllocatorRef allocator, io_service_t service);
typedef IOReturn (*DKIOAVServiceWriteI2CFn)(CFTypeRef service, uint32_t chipAddress, uint32_t dataAddress, void *inputBuffer, uint32_t inputBufferSize);
typedef IOReturn (*DKIOAVServiceReadI2CFn)(CFTypeRef service, uint32_t chipAddress, uint32_t dataAddress, void *outputBuffer, uint32_t outputBufferSize);

static const uint32_t kDKDDCChipAddress = 0x37;
static const uint32_t kDKDDCDataAddress = 0x51;
static const uint8_t  kDKDDCVCPLuminance = 0x10;
static const uint8_t  kDKDDCVCPVolume    = 0x62;
static const double   kDKDDCMinWriteIntervalSec = 0.035;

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
    c.titleText = self.titleText;
    c.subtitleBadge = self.subtitleBadge;
    c.activeFlag = self.activeFlag;
    c.hasNumericValue = self.hasNumericValue;
    c.persistent = self.persistent;
    c.displayDuration = self.displayDuration;
    c.actionFileURL = self.actionFileURL;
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
@property (nonatomic, assign, readwrite) BOOL micActive;
@property (nonatomic, assign, readwrite) BOOL micMuted;
@property (nonatomic, strong, readwrite, nullable) DKSystemHUDEvent *lastEvent;
@property (nonatomic, assign) BOOL pausedForSleep;
@property (nonatomic, assign) BOOL lastCapsLockOn;
@property (nonatomic, assign) BOOL hasInitializedCapsLock;

// Input source & Battery observer state
@property (nonatomic, copy, nullable) NSString *lastInputSourceID;
@property (nonatomic, assign) BOOL inputSourceObserverInstalled;
@property (nonatomic, assign) CFRunLoopSourceRef powerRunLoopSource;
@property (nonatomic, assign) BOOL hasPowerBaseline;
@property (nonatomic, assign) BOOL lastPowerCharging;
@property (nonatomic, assign) NSInteger lastPowerPercent;
@property (nonatomic, assign) BOOL emittedLowBattery20;
@property (nonatomic, assign) BOOL emittedLowBattery10;

// Bluetooth device tracking
@property (nonatomic, copy, nullable) NSString *lastBluetoothDeviceName;
@property (nonatomic, assign) BOOL hasAudioRouteBaseline;

// CoreAudio Input (Live Mic privacy & quick mute)
@property (nonatomic, assign) AudioDeviceID currentInputDeviceID;
@property (nonatomic, assign) BOOL defaultInputListenerInstalled;
@property (nonatomic, copy, nullable) AudioObjectPropertyListenerBlock defaultInputBlock;
@property (nonatomic, strong) NSMutableArray<DKInstalledAudioListener *> *inputDeviceListeners;

// ~/Downloads VNODE live watcher & Finder copy progress feed
@property (nonatomic, strong) dispatch_queue_t downloadsQueue;
@property (nonatomic, strong, nullable) dispatch_source_t downloadsVnodeSource;
@property (nonatomic, assign) int downloadsFD;
@property (nonatomic, strong, nullable) dispatch_source_t downloadsPollTimer;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *trackedPartialDownloads;
@property (nonatomic, assign) BOOL finderCopyActive;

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
@property (nonatomic, assign) DKDisplayServicesCanChangeBrightnessFn dsCanChangeBrightness;
@property (nonatomic, assign) CGDirectDisplayID mainDisplayID;
@property (nonatomic, assign) BOOL hasConfirmedBrightness;
@property (nonatomic, assign) float confirmedBrightness;

// Tier-3 Apple Silicon external display DDC/CI state (serial queue, >= 35ms rate-limited)
@property (nonatomic, strong) dispatch_queue_t ddcQueue;
@property (nonatomic, assign) void *ioMobileFBHandle;
@property (nonatomic, assign) DKIOAVServiceCreateFn ioavCreate;
@property (nonatomic, assign) DKIOAVServiceCreateWithServiceFn ioavCreateWithService;
@property (nonatomic, assign) DKIOAVServiceWriteI2CFn ioavWriteI2C;
@property (nonatomic, assign) DKIOAVServiceReadI2CFn ioavReadI2C;
@property (nonatomic, assign) BOOL ddcSymbolsLoaded;
@property (nonatomic, assign) BOOL hasDDCBrightnessCache;
@property (nonatomic, assign) float ddcBrightnessCached;
@property (nonatomic, assign) BOOL ddcBrightnessWritePending;
@property (nonatomic, assign) float pendingDDCBrightness;
@property (nonatomic, assign) BOOL hasDDCVolumeCache;
@property (nonatomic, assign) float ddcVolumeCached;
@property (nonatomic, assign) BOOL ddcVolumeWritePending;
@property (nonatomic, assign) float pendingDDCVolume;
@property (nonatomic, assign) CFAbsoluteTime lastDDCWriteTimeSec;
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
        _downloadsQueue = dispatch_queue_create("com.william.cove.system-hud.downloads", DISPATCH_QUEUE_SERIAL);
        _ddcQueue = dispatch_queue_create("com.william.cove.system-hud.ddc", DISPATCH_QUEUE_SERIAL);
        _deviceListeners = [NSMutableArray array];
        _inputDeviceListeners = [NSMutableArray array];
        _volumeByDevice = [NSMutableDictionary dictionary];
        _trackedPartialDownloads = [NSMutableDictionary dictionary];
        _downloadsFD = -1;
        _mainDisplayID = CGMainDisplayID();
        _lastSuspendedOSDPID = -1;
        _monitorInputAndCapsLock = YES;
        _monitorBluetoothAndBattery = YES;
        _monitorLiveMic = YES;
        _monitorDownloadsActivity = YES;
        _externalDisplayDDCEnabled = YES;
        _ddcBrightnessCached = 0.75f;
        _ddcVolumeCached = 0.50f;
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
    if (_ioMobileFBHandle) {
        dlclose(_ioMobileFBHandle);
        _ioMobileFBHandle = NULL;
    }
}

#pragma mark - Lifecycle

- (void)start {
    if (self.active) return;
    self.active = YES;
    self.pausedForSleep = NO;
    if (!self.observeSystem) return;

    [self installAudioObservers];
    [self installInputSourceObserver];
    [self installPowerSourceObserver];
    [self startDownloadsWatcher];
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
    [self removeInputSourceObserver];
    [self removePowerSourceObserver];
    [self stopDownloadsWatcher];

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
    ev.hasNumericValue = (kind == DKSystemHUDKindVolume ||
                          kind == DKSystemHUDKindBrightness ||
                          kind == DKSystemHUDKindKeyboardBacklight ||
                          kind == DKSystemHUDKindBattery);
    [self emitEvent:ev];
}

- (void)injectTestSystemEvent:(DKSystemHUDEvent *)event {
    if (!event) return;
    [self emitEvent:event];
}

#pragma mark - CGEventTap Media Key Interception

- (BOOL)installMediaKeyEventTap {
    if (self.eventTap) return YES;

    // Include passive kCGEventFlagsChanged for instant Caps Lock ON/OFF detection (NEVER swallowed!)
    CGEventMask mask = CGEventMaskBit(kDKNXSysDefinedEventType) | CGEventMaskBit(kCGEventFlagsChanged);
    self.lastCapsLockOn = ((NSEvent.modifierFlags & NSEventModifierFlagCapsLock) != 0);
    self.hasInitializedCapsLock = YES;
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

    if (!self.active || self.pausedForSleep) {
        return cgEvent;
    }

    // Passive Caps Lock transition detection (NEVER consumes kCGEventFlagsChanged!)
    if (type == kCGEventFlagsChanged) {
        if (self.monitorInputAndCapsLock) {
            BOOL capsOn = ((CGEventGetFlags(cgEvent) & kCGEventFlagMaskAlphaShift) != 0);
            if (!self.hasInitializedCapsLock) {
                self.lastCapsLockOn = capsOn;
                self.hasInitializedCapsLock = YES;
            } else if (capsOn != self.lastCapsLockOn) {
                self.lastCapsLockOn = capsOn;
                DKSystemHUDEvent *ev = [[DKSystemHUDEvent alloc] init];
                ev.kind = DKSystemHUDKindCapsLock;
                ev.titleText = NSLocalizedString(@"Caps Lock", nil);
                ev.subtitleBadge = capsOn ? @"ON" : @"OFF";
                ev.activeFlag = capsOn;
                ev.hasNumericValue = NO;
                ev.displayDuration = 1.65;
                [self emitEvent:ev];
            }
        }
        return cgEvent;
    }

    if (type != (CGEventType)kDKNXSysDefinedEventType) {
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
    if (self.externalDisplayDDCEnabled && [self isFixedVolumeDisplayAudioDevice:devID]) {
        os_unfair_lock_lock(&_stateLock);
        float ddcV = self.ddcVolumeCached;
        os_unfair_lock_unlock(&_stateLock);
        if (outVol) *outVol = ddcV;
        return YES;
    }
    return NO;
}

- (BOOL)isFixedVolumeDisplayAudioDevice:(AudioDeviceID)devID {
    if (devID == kAudioObjectUnknown) return NO;
    AudioObjectPropertyAddress addr = {
        kAudioDevicePropertyTransportType,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMain
    };
    UInt32 transport = 0;
    UInt32 sz = sizeof(transport);
    if (AudioObjectGetPropertyData(devID, &addr, 0, NULL, &sz, &transport) != noErr) return NO;
    return (transport == kAudioDeviceTransportTypeHDMI ||
            transport == kAudioDeviceTransportTypeDisplayPort ||
            transport == kAudioDeviceTransportTypeThunderbolt);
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
    if (!wrote && self.externalDisplayDDCEnabled && [self isFixedVolumeDisplayAudioDevice:devID]) {
        os_unfair_lock_lock(&_stateLock);
        self.ddcVolumeCached = clamped;
        self.hasDDCVolumeCache = YES;
        self.volumeByDevice[@(devID)] = @(clamped);
        self.mostRecentVolume = clamped;
        self.hasMostRecentVolume = YES;
        os_unfair_lock_unlock(&_stateLock);
        [self enqueueDDCWriteForVCP:kDKDDCVCPVolume normalizedValue:clamped];
        return YES;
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
        NSString *btName = bt ? [s queryDeviceName:devID] : nil;
        os_unfair_lock_lock(&s->_stateLock);
        s.currentAudioDeviceID = devID;
        s.lastBluetoothDeviceName = btName;
        s.hasAudioRouteBaseline = YES;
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
        [s installInputMicObserversOnAudioQueue];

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
                NSString *nextName = nextBT ? [ss queryDeviceName:nextDev] : nil;
                os_unfair_lock_lock(&ss->_stateLock);
                NSString *prevBTName = ss.lastBluetoothDeviceName;
                BOOL hadBaseline = ss.hasAudioRouteBaseline;
                ss.currentAudioDeviceID = nextDev;
                ss.lastBluetoothDeviceName = nextName;
                os_unfair_lock_unlock(&ss->_stateLock);
                dispatch_async(dispatch_get_main_queue(), ^{
                    ss.bluetoothOutput = nextBT;
                });
                [ss installDeviceAudioListenersOnAudioQueue:nextDev];
                float v = 0.0f;
                if ([ss readKnownVolume:&v onDevice:nextDev]) {
                    ss.lastEmittedVolume = v;
                    ss.lastEmittedMuted = [ss readMuteStateOnDevice:nextDev];
                    ss.hasLastEmittedVolume = YES;
                }
                // Emit sleek Bluetooth audio connect/disconnect HUD event when switching to/from BT!
                if (hadBaseline && ss.monitorBluetoothAndBattery && !ss.pausedForSleep) {
                    if (nextBT && nextName.length > 0 && ![nextName isEqualToString:prevBTName]) {
                        NSInteger btBattery = [ss queryBluetoothBatteryPercentForDeviceName:nextName];
                        DKSystemHUDEvent *btEv = [[DKSystemHUDEvent alloc] init];
                        btEv.kind = DKSystemHUDKindBluetooth;
                        btEv.titleText = nextName;
                        btEv.bluetoothOutput = YES;
                        btEv.activeFlag = YES;
                        btEv.displayDuration = 2.4;
                        if (btBattery >= 0 && btBattery <= 100) {
                            btEv.hasNumericValue = YES;
                            btEv.value = (float)btBattery / 100.0f;
                        } else {
                            btEv.hasNumericValue = NO;
                            btEv.subtitleBadge = NSLocalizedString(@"Connected", nil);
                        }
                        [ss emitEvent:btEv];
                    } else if (!nextBT && prevBTName.length > 0) {
                        DKSystemHUDEvent *btEv = [[DKSystemHUDEvent alloc] init];
                        btEv.kind = DKSystemHUDKindBluetooth;
                        btEv.titleText = prevBTName;
                        btEv.bluetoothOutput = NO;
                        btEv.activeFlag = NO;
                        btEv.hasNumericValue = NO;
                        btEv.subtitleBadge = NSLocalizedString(@"Disconnected", nil);
                        btEv.displayDuration = 2.0;
                        [ss emitEvent:btEv];
                    }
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
        [self removeInputMicObserversLockedOnAudioQueue];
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
        self.dsCanChangeBrightness = (DKDisplayServicesCanChangeBrightnessFn)dlsym(ds, "DisplayServicesCanChangeBrightness");
    }

    // Tier 3: Apple Silicon IOAVService DDC/CI (dynamically resolved, zero private link dependency)
    [self loadExternalDDCBackends];

    float initialB = 0.0f;
    if ([self readSystemBrightness:&initialB]) {
        self.confirmedBrightness = initialB;
        self.hasConfirmedBrightness = YES;
    }
}

+ (size_t)buildDDCWritePacketForVCP:(uint8_t)vcpCode
                              value:(uint16_t)value
                          outBuffer:(uint8_t[_Nonnull 6])outBuffer {
    outBuffer[0] = 0x84; // length (4) | 0x80
    outBuffer[1] = 0x03; // VCP Set Feature opcode
    outBuffer[2] = vcpCode;
    outBuffer[3] = (uint8_t)((value >> 8) & 0xFF);
    outBuffer[4] = (uint8_t)(value & 0xFF);
    outBuffer[5] = (uint8_t)(((kDKDDCChipAddress << 1) ^ kDKDDCDataAddress) ^
                             outBuffer[0] ^ outBuffer[1] ^ outBuffer[2] ^ outBuffer[3] ^ outBuffer[4]);
    return 6;
}

- (void)loadExternalDDCBackends {
    if (self.ddcSymbolsLoaded) return;
    self.ddcSymbolsLoaded = YES;
    void *fb = dlopen("/System/Library/PrivateFrameworks/IOMobileFramebuffer.framework/IOMobileFramebuffer", RTLD_LAZY);
    if (fb) self.ioMobileFBHandle = fb;

    void *lookup = fb ?: RTLD_DEFAULT;
    self.ioavCreate = (DKIOAVServiceCreateFn)(dlsym(RTLD_DEFAULT, "IOAVServiceCreate") ?: dlsym(lookup, "IOAVServiceCreate"));
    self.ioavCreateWithService = (DKIOAVServiceCreateWithServiceFn)(dlsym(RTLD_DEFAULT, "IOAVServiceCreateWithService") ?: dlsym(lookup, "IOAVServiceCreateWithService"));
    self.ioavWriteI2C = (DKIOAVServiceWriteI2CFn)(dlsym(RTLD_DEFAULT, "IOAVServiceWriteI2C") ?: dlsym(lookup, "IOAVServiceWriteI2C"));
    self.ioavReadI2C = (DKIOAVServiceReadI2CFn)(dlsym(RTLD_DEFAULT, "IOAVServiceReadI2C") ?: dlsym(lookup, "IOAVServiceReadI2C"));
}

- (nullable CFTypeRef)copyExternalDCPAVService CF_RETURNS_RETAINED {
    if (!self.ioavWriteI2C) return NULL;
    if (self.ioavCreateWithService) {
        io_iterator_t it = IO_OBJECT_NULL;
        if (IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("DCPAVServiceProxy"), &it) == KERN_SUCCESS) {
            io_service_t svc = IO_OBJECT_NULL;
            CFTypeRef found = NULL;
            while ((svc = IOIteratorNext(it)) != IO_OBJECT_NULL) {
                BOOL isEmbedded = NO;
                CFTypeRef loc = IORegistryEntryCreateCFProperty(svc, CFSTR("Location"), kCFAllocatorDefault, 0);
                if (loc) {
                    if (CFGetTypeID(loc) == CFStringGetTypeID() &&
                        CFStringCompare((CFStringRef)loc, CFSTR("Embedded"), kCFCompareCaseInsensitive) == kCFCompareEqualTo) {
                        isEmbedded = YES;
                    }
                    CFRelease(loc);
                }
                if (!isEmbedded) {
                    found = self.ioavCreateWithService(kCFAllocatorDefault, svc);
                    if (found) {
                        IOObjectRelease(svc);
                        break;
                    }
                }
                IOObjectRelease(svc);
            }
            IOObjectRelease(it);
            if (found) return found;
        }
    }
    if (self.ioavCreate && !CGDisplayIsBuiltin(self.mainDisplayID)) {
        return self.ioavCreate(kCFAllocatorDefault);
    }
    return NULL;
}

- (BOOL)hasExternalDDCDisplayCandidate {
    if (!self.externalDisplayDDCEnabled || !self.ioavWriteI2C) return NO;
    CGDirectDisplayID activeDisplay = CGMainDisplayID();
    if (!CGDisplayIsBuiltin(activeDisplay)) {
        if (!self.dsCanChangeBrightness || !self.dsCanChangeBrightness(activeDisplay)) {
            return YES;
        }
    }
    io_iterator_t it = IO_OBJECT_NULL;
    if (IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("DCPAVServiceProxy"), &it) != KERN_SUCCESS) {
        return NO;
    }
    BOOL foundExternal = NO;
    io_service_t svc = IO_OBJECT_NULL;
    while ((svc = IOIteratorNext(it)) != IO_OBJECT_NULL) {
        BOOL isEmbedded = NO;
        CFTypeRef loc = IORegistryEntryCreateCFProperty(svc, CFSTR("Location"), kCFAllocatorDefault, 0);
        if (loc) {
            if (CFGetTypeID(loc) == CFStringGetTypeID() &&
                CFStringCompare((CFStringRef)loc, CFSTR("Embedded"), kCFCompareCaseInsensitive) == kCFCompareEqualTo) {
                isEmbedded = YES;
            }
            CFRelease(loc);
        }
        IOObjectRelease(svc);
        if (!isEmbedded) {
            foundExternal = YES;
            break;
        }
    }
    IOObjectRelease(it);
    return foundExternal;
}

- (void)enqueueDDCWriteForVCP:(uint8_t)vcpCode normalizedValue:(float)normalized {
    if (!self.externalDisplayDDCEnabled || !self.ioavWriteI2C) return;
    float clamped = DKClamp01(normalized);
    os_unfair_lock_lock(&_stateLock);
    BOOL shouldSchedule = NO;
    if (vcpCode == kDKDDCVCPLuminance) {
        self.ddcBrightnessCached = clamped;
        self.hasDDCBrightnessCache = YES;
        self.pendingDDCBrightness = clamped;
        if (!self.ddcBrightnessWritePending) {
            self.ddcBrightnessWritePending = YES;
            shouldSchedule = YES;
        }
    } else if (vcpCode == kDKDDCVCPVolume) {
        self.ddcVolumeCached = clamped;
        self.hasDDCVolumeCache = YES;
        self.pendingDDCVolume = clamped;
        if (!self.ddcVolumeWritePending) {
            self.ddcVolumeWritePending = YES;
            shouldSchedule = YES;
        }
    }
    os_unfair_lock_unlock(&_stateLock);
    if (!shouldSchedule) return;

    __weak typeof(self) weakSelf = self;
    dispatch_async(self.ddcQueue, ^{
        __strong typeof(weakSelf) s = weakSelf;
        if (!s || !s.externalDisplayDDCEnabled || !s.ioavWriteI2C) return;

        CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
        double elapsed = now - s.lastDDCWriteTimeSec;
        if (s.lastDDCWriteTimeSec > 0.0 && elapsed < kDKDDCMinWriteIntervalSec) {
            double waitSec = kDKDDCMinWriteIntervalSec - elapsed;
            usleep((useconds_t)(waitSec * 1000000.0));
        }

        os_unfair_lock_lock(&s->_stateLock);
        float valueToWrite = clamped;
        if (vcpCode == kDKDDCVCPLuminance) {
            valueToWrite = s.pendingDDCBrightness;
            s.ddcBrightnessWritePending = NO;
        } else if (vcpCode == kDKDDCVCPVolume) {
            valueToWrite = s.pendingDDCVolume;
            s.ddcVolumeWritePending = NO;
        }
        os_unfair_lock_unlock(&s->_stateLock);

        CFTypeRef avSvc = [s copyExternalDCPAVService];
        if (!avSvc) return;
        uint16_t vcpVal = (uint16_t)lroundf(DKClamp01(valueToWrite) * 100.0f);
        uint8_t packet[6] = {0};
        [DKSystemHUDMonitor buildDDCWritePacketForVCP:vcpCode value:vcpVal outBuffer:packet];
        (void)s.ioavWriteI2C(avSvc, kDKDDCChipAddress, kDKDDCDataAddress, packet, (uint32_t)sizeof(packet));
        s.lastDDCWriteTimeSec = CFAbsoluteTimeGetCurrent();
        CFRelease(avSvc);
    });
}

- (void)refreshDDCCacheAsyncIfNeeded {
    if (!self.externalDisplayDDCEnabled || !self.ioavWriteI2C || !self.ioavReadI2C) return;
    __weak typeof(self) weakSelf = self;
    dispatch_async(self.ddcQueue, ^{
        __strong typeof(weakSelf) s = weakSelf;
        if (!s || !s.externalDisplayDDCEnabled) return;
        CFTypeRef avSvc = [s copyExternalDCPAVService];
        if (!avSvc) return;
        uint8_t req[4];
        req[0] = 0x82;
        req[1] = 0x01;
        req[2] = kDKDDCVCPLuminance;
        req[3] = (uint8_t)(((kDKDDCChipAddress << 1) ^ kDKDDCDataAddress) ^ req[0] ^ req[1] ^ req[2]);
        if (s.ioavWriteI2C(avSvc, kDKDDCChipAddress, kDKDDCDataAddress, req, (uint32_t)sizeof(req)) == kIOReturnSuccess) {
            usleep(40000);
            uint8_t reply[12] = {0};
            if (s.ioavReadI2C(avSvc, kDKDDCChipAddress, 0x00, reply, (uint32_t)sizeof(reply)) == kIOReturnSuccess) {
                uint16_t maxVal = (uint16_t)((reply[6] << 8) | reply[7]);
                uint16_t curVal = (uint16_t)((reply[8] << 8) | reply[9]);
                if (reply[2] == 0x02 && reply[4] == kDKDDCVCPLuminance && maxVal > 0 && curVal <= maxVal) {
                    float norm = DKClamp01((float)curVal / (float)maxVal);
                    os_unfair_lock_lock(&s->_stateLock);
                    s.ddcBrightnessCached = norm;
                    s.hasDDCBrightnessCache = YES;
                    os_unfair_lock_unlock(&s->_stateLock);
                }
            }
        }
        CFRelease(avSvc);
    });
}

- (BOOL)hasDisplayBrightnessBackend {
    if (self.cbDisplayClient && self.cbDisplayGetter && self.cbDisplaySetter) return YES;
    if (self.dsGetBrightness && self.dsSetBrightness) return YES;
    if ([self hasExternalDDCDisplayCandidate]) return YES;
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
    // Tier 3b: Apple Silicon external display DDC/CI cache (zero main-thread I/O)
    if (self.externalDisplayDDCEnabled && [self hasExternalDDCDisplayCandidate]) {
        os_unfair_lock_lock(&_stateLock);
        BOOL hadCache = self.hasDDCBrightnessCache;
        float cached = self.ddcBrightnessCached;
        os_unfair_lock_unlock(&_stateLock);
        if (!hadCache) {
            [self refreshDDCCacheAsyncIfNeeded];
        }
        self.confirmedBrightness = cached;
        self.hasConfirmedBrightness = YES;
        *outValue = cached;
        return YES;
    }
    if (self.hasConfirmedBrightness) {
        *outValue = self.confirmedBrightness;
        return YES;
    }
    return NO;
}

- (BOOL)writeSystemBrightness:(float)value {
    float c = DKClamp01(value);
    CGDirectDisplayID targetDisplay = CGMainDisplayID();
    BOOL targetSupportsNative = CGDisplayIsBuiltin(targetDisplay) ||
        (self.dsCanChangeBrightness != NULL && self.dsCanChangeBrightness(targetDisplay));

    if (targetSupportsNative && self.cbDisplayClient && self.cbDisplaySetter) {
        SEL sel = sel_registerName("setBrightness:forDisplay:");
        if (self.cbDisplaySetter(self.cbDisplayClient, sel, c, 0ULL)) {
            self.confirmedBrightness = c;
            self.hasConfirmedBrightness = YES;
            return YES;
        }
    }
    if (targetSupportsNative && self.dsSetBrightness) {
        if (self.dsSetBrightness(self.mainDisplayID, c) == kIOReturnSuccess) {
            self.confirmedBrightness = c;
            self.hasConfirmedBrightness = YES;
            return YES;
        }
        self.mainDisplayID = targetDisplay;
        if (self.dsSetBrightness(self.mainDisplayID, c) == kIOReturnSuccess) {
            self.confirmedBrightness = c;
            self.hasConfirmedBrightness = YES;
            return YES;
        }
    }
    if (targetSupportsNative) {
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
    }
    // Tier 3b: Apple Silicon IOAVService DDC/CI fallback for external HDMI/DP/USB-C monitors
    if (self.externalDisplayDDCEnabled && [self hasExternalDDCDisplayCandidate]) {
        [self enqueueDDCWriteForVCP:kDKDDCVCPLuminance normalizedValue:c];
        self.confirmedBrightness = c;
        self.hasConfirmedBrightness = YES;
        return YES;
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

#pragma mark - Crash-Safe OSDUIHelper Suppression & Kernel-Guaranteed Pipe Watchdog

+ (BOOL)startPipeWatchdogWithCommand:(NSString *)shellCommand
                          outWriteFD:(int *)outWriteFD
                              outPID:(pid_t *)outPID {
    if (shellCommand.length == 0 || !outWriteFD || !outPID) return NO;
    int fds[2] = { -1, -1 };
    if (pipe(fds) != 0) return NO;

    // Set FD_CLOEXEC on both ends in parent so no other child process inherits our write end
    // (if another child inherited fds[1], a SIGKILL on Cove wouldn't produce EOF!).
    (void)fcntl(fds[0], F_SETFD, FD_CLOEXEC);
    (void)fcntl(fds[1], F_SETFD, FD_CLOEXEC);

    posix_spawn_file_actions_t actions;
    if (posix_spawn_file_actions_init(&actions) != 0) {
        close(fds[0]);
        close(fds[1]);
        return NO;
    }
    posix_spawn_file_actions_adddup2(&actions, fds[0], STDIN_FILENO);
    posix_spawn_file_actions_addclose(&actions, fds[0]);
    posix_spawn_file_actions_addclose(&actions, fds[1]);
    posix_spawn_file_actions_addopen(&actions, STDOUT_FILENO, "/dev/null", O_WRONLY, 0);
    posix_spawn_file_actions_addopen(&actions, STDERR_FILENO, "/dev/null", O_WRONLY, 0);

    const char *cmdC = shellCommand.UTF8String;
    char *argv[] = { (char *)"/bin/sh", (char *)"-c", (char *)cmdC, NULL };
    pid_t childPID = -1;
    int rc = posix_spawn(&childPID, "/bin/sh", &actions, NULL, argv, environ);
    posix_spawn_file_actions_destroy(&actions);
    close(fds[0]);

    if (rc != 0 || childPID <= 0) {
        close(fds[1]);
        return NO;
    }
    *outWriteFD = fds[1];
    *outPID = childPID;
    return YES;
}

+ (BOOL)teardownPipeWatchdogWriteFD:(int *)ioWriteFD
                                pid:(pid_t *)ioPID
                             disarm:(BOOL)disarm
                          timeoutMs:(int)timeoutMs {
    int fd = ioWriteFD ? *ioWriteFD : -1;
    pid_t pid = ioPID ? *ioPID : -1;
    if (ioWriteFD) *ioWriteFD = -1;
    if (ioPID) *ioPID = -1;

    if (fd >= 0) {
        if (disarm) {
            const char msg[] = "disarm\n";
            ssize_t ignored = write(fd, msg, sizeof(msg) - 1);
            (void)ignored;
        }
        close(fd);
    }
    if (pid <= 0) return YES;

    int status = 0;
    int waitedMs = 0;
    int maxWait = MAX(50, timeoutMs);
    while (waitedMs < maxWait) {
        pid_t r = waitpid(pid, &status, WNOHANG);
        if (r == pid || (r < 0 && errno == ECHILD)) {
            return YES;
        }
        usleep(5000);
        waitedMs += 5;
    }
    kill(pid, SIGKILL);
    (void)waitpid(pid, &status, 0);
    return YES;
}

+ (void)ensureOSDUIHelperWatchdogRunning {
    os_unfair_lock_lock(&gDKOSDWatchdogLock);
    BOOL alive = (gDKOSDWatchdogWriteFD >= 0 && gDKOSDWatchdogPID > 0 && kill(gDKOSDWatchdogPID, 0) == 0);
    if (!alive) {
        if (gDKOSDWatchdogWriteFD >= 0) {
            close(gDKOSDWatchdogWriteFD);
            gDKOSDWatchdogWriteFD = -1;
        }
        if (gDKOSDWatchdogPID > 0) {
            int st = 0;
            (void)waitpid(gDKOSDWatchdogPID, &st, WNOHANG);
            gDKOSDWatchdogPID = -1;
        }
        int wfd = -1;
        pid_t wpid = -1;
        NSString *cmd = @"IFS= read -r c || true; [ \"$c\" = \"disarm\" ] && exit 0; /usr/bin/killall -CONT OSDUIHelper 2>/dev/null; /usr/bin/killall -KILL OSDUIHelper 2>/dev/null";
        if ([self startPipeWatchdogWithCommand:cmd outWriteFD:&wfd outPID:&wpid]) {
            gDKOSDWatchdogWriteFD = wfd;
            gDKOSDWatchdogPID = wpid;
        }
    }
    os_unfair_lock_unlock(&gDKOSDWatchdogLock);
}

+ (void)teardownOSDUIHelperWatchdogDisarm:(BOOL)disarm {
    os_unfair_lock_lock(&gDKOSDWatchdogLock);
    int fd = gDKOSDWatchdogWriteFD;
    pid_t pid = gDKOSDWatchdogPID;
    gDKOSDWatchdogWriteFD = -1;
    gDKOSDWatchdogPID = -1;
    os_unfair_lock_unlock(&gDKOSDWatchdogLock);

    if (fd >= 0 || pid > 0) {
        [self teardownPipeWatchdogWriteFD:&fd pid:&pid disarm:disarm timeoutMs:1000];
    }
}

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

    // Lazily spawn the kernel-guaranteed pipe watchdog BEFORE sending SIGSTOP so even
    // a sudden SIGKILL on Cove immediately sends SIGCONT + SIGKILL to OSDUIHelper.
    [DKSystemHUDMonitor ensureOSDUIHelperWatchdogRunning];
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
    if (!restoreHelper) {
        dispatch_async(self.osdQueue, ^{
            [DKSystemHUDMonitor teardownOSDUIHelperWatchdogDisarm:YES];
        });
        return;
    }

    dispatch_async(self.osdQueue, ^{
        pid_t pid = DKFindNewestOSDUIHelperPID();
        if (pid > 0) {
            // Kill a previously frozen helper instead of SIGCONT so launchd spawns a clean
            // instance with fresh display geometry and no stale queued HUD frames.
            kill(pid, SIGKILL);
        }
        self.lastSuspendedOSDPID = -1;
        [DKSystemHUDMonitor teardownOSDUIHelperWatchdogDisarm:YES];
    });
}

+ (void)restoreSystemOSDOnTermination {
    BOOL wasActive = atomic_exchange(&gDKOSDSuppressionActive, NO);
    BOOL everActive = atomic_load(&gDKOSDSuppressionEverActive);
    if (wasActive || everActive) {
        pid_t pid = DKFindNewestOSDUIHelperPID();
        if (pid > 0) {
            kill(pid, wasActive ? SIGKILL : SIGCONT);
        }
    }
    [self teardownOSDUIHelperWatchdogDisarm:YES];
}

#pragma mark - Bluetooth Device Name, Battery, Live Mic Privacy & Quick Mute

- (nullable NSString *)queryDeviceName:(AudioDeviceID)devID {
    if (devID == kAudioObjectUnknown) return nil;
    CFStringRef nameRef = NULL;
    UInt32 sz = sizeof(nameRef);
    AudioObjectPropertyAddress addr = {
        kAudioObjectPropertyName,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMain
    };
    if (AudioObjectGetPropertyData(devID, &addr, 0, NULL, &sz, &nameRef) == noErr && nameRef) {
        NSString *s = [(__bridge NSString *)nameRef copy];
        CFRelease(nameRef);
        return s;
    }
    return nil;
}

- (NSInteger)queryBluetoothBatteryPercentForDeviceName:(NSString *)deviceName {
    if (deviceName.length == 0) return -1;
    io_iterator_t it = IO_OBJECT_NULL;
    if (IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AppleDeviceManagementHIDEventService"), &it) != KERN_SUCCESS) {
        return -1;
    }
    NSInteger found = -1;
    io_service_t svc = IO_OBJECT_NULL;
    while ((svc = IOIteratorNext(it)) != IO_OBJECT_NULL) {
        CFTypeRef prod = IORegistryEntryCreateCFProperty(svc, CFSTR("Product"), kCFAllocatorDefault, 0);
        CFTypeRef batt = IORegistryEntryCreateCFProperty(svc, CFSTR("BatteryPercent"), kCFAllocatorDefault, 0);
        if (prod && CFGetTypeID(prod) == CFStringGetTypeID() &&
            batt && CFGetTypeID(batt) == CFNumberGetTypeID()) {
            NSString *prodStr = (__bridge NSString *)prod;
            if ([prodStr localizedCaseInsensitiveContainsString:deviceName] ||
                [deviceName localizedCaseInsensitiveContainsString:prodStr]) {
                int pct = -1;
                if (CFNumberGetValue((CFNumberRef)batt, kCFNumberIntType, &pct) && pct >= 0 && pct <= 100) {
                    found = pct;
                }
            }
        }
        if (prod) CFRelease(prod);
        if (batt) CFRelease(batt);
        IOObjectRelease(svc);
        if (found >= 0) break;
    }
    IOObjectRelease(it);
    return found;
}

- (AudioDeviceID)resolveDefaultInputDevice {
    AudioDeviceID devID = kAudioObjectUnknown;
    UInt32 sz = sizeof(devID);
    AudioObjectPropertyAddress addr = {
        kAudioHardwarePropertyDefaultInputDevice,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMain
    };
    OSStatus st = AudioObjectGetPropertyData(kAudioObjectSystemObject, &addr, 0, NULL, &sz, &devID);
    return (st == noErr) ? devID : kAudioObjectUnknown;
}

- (BOOL)queryIsInputDeviceRunning:(AudioDeviceID)devID {
    if (devID == kAudioObjectUnknown) return NO;
    UInt32 running = 0;
    UInt32 sz = sizeof(running);
    AudioObjectPropertyAddress addr = {
        kAudioDevicePropertyDeviceIsRunningSomewhere,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMain
    };
    if (AudioObjectGetPropertyData(devID, &addr, 0, NULL, &sz, &running) == noErr) {
        return (running != 0);
    }
    return NO;
}

- (BOOL)readInputMuteOnDevice:(AudioDeviceID)devID {
    if (devID == kAudioObjectUnknown) return NO;
    AudioObjectPropertyElement elems[3] = { kAudioObjectPropertyElementMain, 1, 2 };
    for (int i = 0; i < 3; ++i) {
        AudioObjectPropertyAddress addr = { kAudioDevicePropertyMute, kAudioDevicePropertyScopeInput, elems[i] };
        if (!AudioObjectHasProperty(devID, &addr)) continue;
        UInt32 m = 0;
        UInt32 sz = sizeof(m);
        if (AudioObjectGetPropertyData(devID, &addr, 0, NULL, &sz, &m) == noErr) {
            return (m != 0);
        }
    }
    return NO;
}

- (BOOL)writeInputMute:(BOOL)muted onDevice:(AudioDeviceID)devID {
    if (devID == kAudioObjectUnknown) return NO;
    AudioObjectPropertyElement elems[3] = { kAudioObjectPropertyElementMain, 1, 2 };
    UInt32 flag = muted ? 1 : 0;
    BOOL wrote = NO;
    for (int i = 0; i < 3; ++i) {
        AudioObjectPropertyAddress addr = { kAudioDevicePropertyMute, kAudioDevicePropertyScopeInput, elems[i] };
        if (!AudioObjectHasProperty(devID, &addr)) continue;
        Boolean settable = false;
        if (AudioObjectIsPropertySettable(devID, &addr, &settable) != noErr || !settable) continue;
        if (AudioObjectSetPropertyData(devID, &addr, 0, NULL, sizeof(flag), &flag) == noErr) {
            wrote = YES;
        }
    }
    return wrote;
}

- (void)removeInputDeviceListenersLockedOnAudioQueue {
    for (DKInstalledAudioListener *l in self.inputDeviceListeners) {
        AudioObjectPropertyAddress addr = l.address;
        AudioObjectRemovePropertyListenerBlock(l.deviceID, &addr, self.audioQueue, l.block);
    }
    [self.inputDeviceListeners removeAllObjects];
}

- (void)handleInputMicStateChangeOnAudioQueue {
    if (!self.active || self.pausedForSleep || !self.monitorLiveMic) return;
    AudioDeviceID inID = self.currentInputDeviceID;
    BOOL running = [self queryIsInputDeviceRunning:inID];
    BOOL muted = running ? [self readInputMuteOnDevice:inID] : NO;

    BOOL prevRunning = self.micActive;
    BOOL prevMuted = self.micMuted;
    if (running == prevRunning && muted == prevMuted) return;

    dispatch_async(dispatch_get_main_queue(), ^{
        self.micActive = running;
        self.micMuted = muted;
    });

    DKSystemHUDEvent *ev = [[DKSystemHUDEvent alloc] init];
    ev.kind = DKSystemHUDKindMicActivity;
    ev.activeFlag = running;
    ev.muted = muted;
    ev.persistent = running;
    ev.hasNumericValue = NO;
    ev.titleText = muted ? NSLocalizedString(@"Mic Muted", nil) : NSLocalizedString(@"Mic Active", nil);
    ev.subtitleBadge = muted ? NSLocalizedString(@"Unmute", nil) : NSLocalizedString(@"Mute", nil);
    [self emitEvent:ev];
}

- (void)attachInputDeviceListenersOnAudioQueue:(AudioDeviceID)devID {
    [self removeInputDeviceListenersLockedOnAudioQueue];
    if (devID == kAudioObjectUnknown) return;

    AudioObjectPropertyAddress addrs[2] = {
        { kAudioDevicePropertyDeviceIsRunningSomewhere, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain },
        { kAudioDevicePropertyMute, kAudioDevicePropertyScopeInput, kAudioObjectPropertyElementMain },
    };
    __weak typeof(self) weakSelf = self;
    for (int i = 0; i < 2; ++i) {
        if (!AudioObjectHasProperty(devID, &addrs[i])) continue;
        AudioObjectPropertyListenerBlock blk = ^(UInt32 inCount, const AudioObjectPropertyAddress *inAddrs) {
            (void)inCount; (void)inAddrs;
            [weakSelf handleInputMicStateChangeOnAudioQueue];
        };
        if (AudioObjectAddPropertyListenerBlock(devID, &addrs[i], self.audioQueue, blk) == noErr) {
            DKInstalledAudioListener *entry = [[DKInstalledAudioListener alloc] init];
            entry.deviceID = devID;
            entry.address = addrs[i];
            entry.block = blk;
            [self.inputDeviceListeners addObject:entry];
        }
    }
}

- (void)installInputMicObserversOnAudioQueue {
    AudioDeviceID inID = [self resolveDefaultInputDevice];
    self.currentInputDeviceID = inID;
    [self attachInputDeviceListenersOnAudioQueue:inID];
    [self handleInputMicStateChangeOnAudioQueue];

    if (!self.defaultInputListenerInstalled) {
        AudioObjectPropertyAddress addr = {
            kAudioHardwarePropertyDefaultInputDevice,
            kAudioObjectPropertyScopeGlobal,
            kAudioObjectPropertyElementMain
        };
        __weak typeof(self) weakSelf = self;
        AudioObjectPropertyListenerBlock blk = ^(UInt32 inCount, const AudioObjectPropertyAddress *inAddrs) {
            (void)inCount; (void)inAddrs;
            __strong typeof(weakSelf) s = weakSelf;
            if (!s || !s.active) return;
            AudioDeviceID nextIn = [s resolveDefaultInputDevice];
            s.currentInputDeviceID = nextIn;
            [s attachInputDeviceListenersOnAudioQueue:nextIn];
            [s handleInputMicStateChangeOnAudioQueue];
        };
        if (AudioObjectAddPropertyListenerBlock(kAudioObjectSystemObject, &addr, self.audioQueue, blk) == noErr) {
            self.defaultInputBlock = blk;
            self.defaultInputListenerInstalled = YES;
        }
    }
}

- (void)removeInputMicObserversLockedOnAudioQueue {
    [self removeInputDeviceListenersLockedOnAudioQueue];
    if (self.defaultInputListenerInstalled && self.defaultInputBlock) {
        AudioObjectPropertyAddress addr = {
            kAudioHardwarePropertyDefaultInputDevice,
            kAudioObjectPropertyScopeGlobal,
            kAudioObjectPropertyElementMain
        };
        AudioObjectRemovePropertyListenerBlock(kAudioObjectSystemObject, &addr, self.audioQueue, self.defaultInputBlock);
        self.defaultInputBlock = nil;
        self.defaultInputListenerInstalled = NO;
    }
}

- (void)toggleInputMicMute {
    if (!self.observeSystem) {
        BOOL nextMuted = !self.micMuted;
        self.micMuted = nextMuted;
        DKSystemHUDEvent *ev = [[DKSystemHUDEvent alloc] init];
        ev.kind = DKSystemHUDKindMicActivity;
        ev.activeFlag = YES;
        ev.muted = nextMuted;
        ev.persistent = YES;
        ev.hasNumericValue = NO;
        ev.titleText = nextMuted ? NSLocalizedString(@"Mic Muted", nil) : NSLocalizedString(@"Mic Active", nil);
        ev.subtitleBadge = nextMuted ? NSLocalizedString(@"Unmute", nil) : NSLocalizedString(@"Mute", nil);
        [self emitEvent:ev];
        return;
    }
    __weak typeof(self) weakSelf = self;
    dispatch_async(self.audioQueue, ^{
        __strong typeof(weakSelf) s = weakSelf;
        if (!s) return;
        AudioDeviceID inID = s.currentInputDeviceID;
        if (inID == kAudioObjectUnknown) inID = [s resolveDefaultInputDevice];
        BOOL curMuted = [s readInputMuteOnDevice:inID];
        BOOL nextMuted = !curMuted;
        [s writeInputMute:nextMuted onDevice:inID];
        BOOL confirmed = [s readInputMuteOnDevice:inID];
        BOOL running = [s queryIsInputDeviceRunning:inID];
        dispatch_async(dispatch_get_main_queue(), ^{
            s.micActive = running;
            s.micMuted = confirmed;
        });
        DKSystemHUDEvent *ev = [[DKSystemHUDEvent alloc] init];
        ev.kind = DKSystemHUDKindMicActivity;
        ev.activeFlag = running;
        ev.muted = confirmed;
        ev.persistent = running;
        ev.hasNumericValue = NO;
        ev.titleText = confirmed ? NSLocalizedString(@"Mic Muted", nil) : NSLocalizedString(@"Mic Active", nil);
        ev.subtitleBadge = confirmed ? NSLocalizedString(@"Unmute", nil) : NSLocalizedString(@"Mute", nil);
        [s emitEvent:ev];
    });
}

#pragma mark - Input Source (VN Telex <-> EN ABC) Observer

+ (NSString *)shortLanguageCodeForInputSourceID:(nullable NSString *)sourceID
                                  localizedName:(nullable NSString *)localizedName
                                      languages:(nullable NSArray<NSString *> *)languages {
    NSString *lowID = sourceID.lowercaseString ?: @"";
    NSString *lowName = localizedName.lowercaseString ?: @"";
    if ([lowID containsString:@"viet"] || [lowID containsString:@"telex"] || [lowID containsString:@"vni"] ||
        [lowName containsString:@"telex"] || [lowName containsString:@"viet"] || [lowName containsString:@"vni"]) {
        return @"VI";
    }
    NSString *lang = [languages.firstObject isKindOfClass:[NSString class]] ? languages.firstObject : nil;
    if (lang.length >= 2) {
        NSString *prefix = [[lang componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"-_"]].firstObject uppercaseString];
        if (prefix.length >= 2 && prefix.length <= 3) return prefix;
    }
    if ([lowName containsString:@"abc"] || [lowName containsString:@"u.s."] || [lowName containsString:@"english"]) {
        return @"EN";
    }
    return @"KB";
}

static void DKInputSourceChangedCallback(CFNotificationCenterRef center,
                                         void *observer,
                                         CFNotificationName name,
                                         const void *object,
                                         CFDictionaryRef userInfo) {
    (void)center; (void)name; (void)object; (void)userInfo;
    DKSystemHUDMonitor *mon = (__bridge DKSystemHUDMonitor *)observer;
    if (!mon) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        [mon handleInputSourceChangedOnMain];
    });
}

- (void)installInputSourceObserver {
    if (self.inputSourceObserverInstalled || !self.observeSystem) return;
    TISInputSourceRef cur = TISCopyCurrentKeyboardInputSource();
    if (cur) {
        CFStringRef sid = (CFStringRef)TISGetInputSourceProperty(cur, kTISPropertyInputSourceID);
        if (sid) self.lastInputSourceID = [(__bridge NSString *)sid copy];
        CFRelease(cur);
    }
    CFNotificationCenterAddObserver(CFNotificationCenterGetDistributedCenter(),
                                    (__bridge const void *)self,
                                    DKInputSourceChangedCallback,
                                    kTISNotifySelectedKeyboardInputSourceChanged,
                                    NULL,
                                    CFNotificationSuspensionBehaviorDeliverImmediately);
    self.inputSourceObserverInstalled = YES;
}

- (void)removeInputSourceObserver {
    if (!self.inputSourceObserverInstalled) return;
    CFNotificationCenterRemoveObserver(CFNotificationCenterGetDistributedCenter(),
                                       (__bridge const void *)self,
                                       kTISNotifySelectedKeyboardInputSourceChanged,
                                       NULL);
    self.inputSourceObserverInstalled = NO;
}

- (void)handleInputSourceChangedOnMain {
    if (!self.active || self.pausedForSleep || !self.monitorInputAndCapsLock) return;
    TISInputSourceRef cur = TISCopyCurrentKeyboardInputSource();
    if (!cur) return;
    CFStringRef sidRef = (CFStringRef)TISGetInputSourceProperty(cur, kTISPropertyInputSourceID);
    CFStringRef nameRef = (CFStringRef)TISGetInputSourceProperty(cur, kTISPropertyLocalizedName);
    CFArrayRef langsRef = (CFArrayRef)TISGetInputSourceProperty(cur, kTISPropertyInputSourceLanguages);
    NSString *sid = sidRef ? [(__bridge NSString *)sidRef copy] : @"";
    NSString *name = nameRef ? [(__bridge NSString *)nameRef copy] : @"Input";
    NSArray<NSString *> *langs = langsRef ? [(__bridge NSArray<NSString *> *)langsRef copy] : nil;
    CFRelease(cur);

    if (sid.length == 0 || [sid isEqualToString:self.lastInputSourceID]) return;
    self.lastInputSourceID = sid;

    DKSystemHUDEvent *ev = [[DKSystemHUDEvent alloc] init];
    ev.kind = DKSystemHUDKindInputSource;
    ev.titleText = name;
    ev.subtitleBadge = [DKSystemHUDMonitor shortLanguageCodeForInputSourceID:sid localizedName:name languages:langs];
    ev.activeFlag = YES;
    ev.hasNumericValue = NO;
    ev.displayDuration = 1.65;
    [self emitEvent:ev];
}

#pragma mark - Battery / MagSafe Charging & Low Battery Alerts (IOKit IOPowerSources)

static void DKPowerSourceChangedCallback(void *context) {
    DKSystemHUDMonitor *mon = (__bridge DKSystemHUDMonitor *)context;
    if (!mon) return;
    [mon handlePowerSourceUpdateOnMain];
}

- (void)installPowerSourceObserver {
    if (self.powerRunLoopSource || !self.observeSystem) return;
    [self handlePowerSourceUpdateOnMain]; // Establish silent baseline first
    CFRunLoopSourceRef src = IOPSNotificationCreateRunLoopSource(DKPowerSourceChangedCallback, (__bridge void *)self);
    if (src) {
        CFRunLoopAddSource(CFRunLoopGetMain(), src, kCFRunLoopCommonModes);
        self.powerRunLoopSource = src;
    }
}

- (void)removePowerSourceObserver {
    if (!self.powerRunLoopSource) return;
    CFRunLoopRemoveSource(CFRunLoopGetMain(), self.powerRunLoopSource, kCFRunLoopCommonModes);
    CFRelease(self.powerRunLoopSource);
    self.powerRunLoopSource = NULL;
}

- (void)handlePowerSourceUpdateOnMain {
    CFTypeRef blob = IOPSCopyPowerSourcesInfo();
    if (!blob) return;
    CFArrayRef list = IOPSCopyPowerSourcesList(blob);
    if (!list) { CFRelease(blob); return; }

    BOOL foundBattery = NO;
    BOOL isCharging = NO;
    BOOL isPluggedAC = NO;
    NSInteger percent = -1;

    CFIndex n = CFArrayGetCount(list);
    for (CFIndex i = 0; i < n; ++i) {
        CFDictionaryRef desc = IOPSGetPowerSourceDescription(blob, CFArrayGetValueAtIndex(list, i));
        if (!desc) continue;
        NSDictionary *d = (__bridge NSDictionary *)desc;
        NSString *type = d[@kIOPSTypeKey];
        if (![type isEqualToString:@kIOPSInternalBatteryType]) continue;
        foundBattery = YES;
        NSNumber *cur = d[@kIOPSCurrentCapacityKey];
        NSNumber *max = d[@kIOPSMaxCapacityKey];
        if (cur && max && max.integerValue > 0) {
            percent = (NSInteger)llround(((double)cur.doubleValue / (double)max.doubleValue) * 100.0);
            percent = MAX(0, MIN(100, percent));
        }
        NSString *ps = d[@kIOPSPowerSourceStateKey];
        isPluggedAC = [ps isEqualToString:@kIOPSACPowerValue];
        isCharging = [d[@kIOPSIsChargingKey] boolValue] || isPluggedAC;
        break;
    }
    CFRelease(list);
    CFRelease(blob);

    if (!foundBattery || percent < 0) return;

    if (!self.hasPowerBaseline) {
        self.hasPowerBaseline = YES;
        self.lastPowerCharging = isCharging;
        self.lastPowerPercent = percent;
        self.emittedLowBattery20 = (percent <= 20);
        self.emittedLowBattery10 = (percent <= 10);
        return;
    }

    BOOL prevCharging = self.lastPowerCharging;
    NSInteger prevPct = self.lastPowerPercent;
    self.lastPowerCharging = isCharging;
    self.lastPowerPercent = percent;

    if (isCharging) {
        self.emittedLowBattery20 = NO;
        self.emittedLowBattery10 = NO;
    }

    if (!self.active || self.pausedForSleep || !self.monitorBluetoothAndBattery) return;

    NSString *title = nil;
    if (isCharging != prevCharging) {
        title = isCharging
            ? ((percent >= 100) ? NSLocalizedString(@"Charged", nil) : NSLocalizedString(@"Charging", nil))
            : NSLocalizedString(@"On Battery", nil);
    } else if (isCharging && prevPct < 100 && percent >= 100) {
        title = NSLocalizedString(@"Charged", nil);
    } else if (!isCharging && percent <= 10 && !self.emittedLowBattery10) {
        self.emittedLowBattery10 = YES;
        title = NSLocalizedString(@"Low Battery", nil);
    } else if (!isCharging && percent <= 20 && !self.emittedLowBattery20) {
        self.emittedLowBattery20 = YES;
        title = NSLocalizedString(@"Low Battery", nil);
    }

    if (title.length > 0) {
        DKSystemHUDEvent *ev = [[DKSystemHUDEvent alloc] init];
        ev.kind = DKSystemHUDKindBattery;
        ev.titleText = title;
        ev.value = (float)percent / 100.0f;
        ev.activeFlag = isCharging;
        ev.hasNumericValue = YES;
        ev.direction = (percent >= prevPct) ? 1 : -1;
        ev.displayDuration = 2.4;
        [self emitEvent:ev];
    }
}

#pragma mark - ~/Downloads Live Activity Watcher & Finder Copy Progress Feed

+ (BOOL)isPartialDownloadFilename:(NSString *)filename {
    if (filename.length == 0 || [filename hasPrefix:@"."]) return NO;
    NSString *low = filename.lowercaseString;
    return [low hasSuffix:@".crdownload"] ||
           [low hasSuffix:@".download"] ||
           [low hasSuffix:@".part"] ||
           [low hasSuffix:@".opdownload"] ||
           [low hasSuffix:@".tmpdownload"];
}

+ (NSString *)displayFilenameForPartialDownload:(NSString *)filename {
    if (filename.length == 0) return @"Download";
    NSArray<NSString *> *suffixes = @[@".crdownload", @".download", @".part", @".opdownload", @".tmpdownload"];
    NSString *low = filename.lowercaseString;
    for (NSString *suf in suffixes) {
        if ([low hasSuffix:suf] && filename.length > suf.length) {
            return [filename substringToIndex:(filename.length - suf.length)];
        }
    }
    return filename;
}

- (void)startDownloadsWatcher {
    if (self.downloadsVnodeSource || !self.observeSystem) return;
    NSString *dlPath = [NSHomeDirectory() stringByAppendingPathComponent:@"Downloads"];
    int fd = open(dlPath.fileSystemRepresentation, O_EVTONLY);
    if (fd < 0) return;
    self.downloadsFD = fd;

    dispatch_source_t src = dispatch_source_create(DISPATCH_SOURCE_TYPE_VNODE,
                                                   (uintptr_t)fd,
                                                   DISPATCH_VNODE_WRITE | DISPATCH_VNODE_RENAME,
                                                   self.downloadsQueue);
    __weak typeof(self) weakSelf = self;
    dispatch_source_set_event_handler(src, ^{
        [weakSelf scanDownloadsDirectoryOnQueue];
    });
    dispatch_source_set_cancel_handler(src, ^{
        close(fd);
    });
    self.downloadsVnodeSource = src;
    dispatch_resume(src);
}

- (void)stopDownloadsWatcher {
    if (self.downloadsPollTimer) {
        dispatch_source_cancel(self.downloadsPollTimer);
        self.downloadsPollTimer = nil;
    }
    if (self.downloadsVnodeSource) {
        dispatch_source_cancel(self.downloadsVnodeSource);
        self.downloadsVnodeSource = nil;
        self.downloadsFD = -1;
    }
    dispatch_async(self.downloadsQueue, ^{
        [self.trackedPartialDownloads removeAllObjects];
    });
}

- (void)ensureDownloadsPollTimerOnQueue:(BOOL)running {
    if (running) {
        if (self.downloadsPollTimer) return;
        dispatch_source_t t = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, self.downloadsQueue);
        dispatch_source_set_timer(t, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(450 * NSEC_PER_MSEC)),
                                  (uint64_t)(450 * NSEC_PER_MSEC), (uint64_t)(100 * NSEC_PER_MSEC));
        __weak typeof(self) weakSelf = self;
        dispatch_source_set_event_handler(t, ^{
            [weakSelf scanDownloadsDirectoryOnQueue];
        });
        self.downloadsPollTimer = t;
        dispatch_resume(t);
    } else if (self.downloadsPollTimer) {
        dispatch_source_cancel(self.downloadsPollTimer);
        self.downloadsPollTimer = nil;
    }
}

- (void)scanDownloadsDirectoryOnQueue {
    if (!self.active || self.pausedForSleep || !self.monitorDownloadsActivity) {
        [self ensureDownloadsPollTimerOnQueue:NO];
        return;
    }
    NSString *dlDir = [NSHomeDirectory() stringByAppendingPathComponent:@"Downloads"];
    NSFileManager *fm = NSFileManager.defaultManager;
    NSArray<NSString *> *entries = [fm contentsOfDirectoryAtPath:dlDir error:nil];
    if (!entries) return;

    NSMutableSet<NSString *> *activePartials = [NSMutableSet set];
    NSString *primaryPartial = nil;
    float primaryProgress = -1.0f;

    for (NSString *name in entries) {
        if (![DKSystemHUDMonitor isPartialDownloadFilename:name]) continue;
        NSString *fullPath = [dlDir stringByAppendingPathComponent:name];
        NSDictionary *attrs = [fm attributesOfItemAtPath:fullPath error:nil];
        NSDate *modDate = attrs[NSFileModificationDate];
        // Ignore stale orphaned .crdownload/.part files untouched for > 2 minutes so they never stick the Live Activity.
        if (modDate && fabs(modDate.timeIntervalSinceNow) > 120.0 && !self.trackedPartialDownloads[name]) {
            continue;
        }
        [activePartials addObject:name];
        if (!primaryPartial) {
            primaryPartial = name;
            // Read Safari .download bundle Info.plist for exact byte progress when available!
            if ([name.lowercaseString hasSuffix:@".download"]) {
                NSString *plistPath = [fullPath stringByAppendingPathComponent:@"Info.plist"];
                NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:plistPath];
                double soFar = [info[@"DownloadEntryProgressBytesSoFar"] doubleValue];
                double total = [info[@"DownloadEntryProgressTotalToLoad"] doubleValue];
                if (total > 0.0 && soFar >= 0.0) {
                    primaryProgress = DKClamp01((float)(soFar / total));
                }
            }
            if (primaryProgress < 0.0f) {
                unsigned long long bytes = [attrs fileSize];
                NSNumber *prevBytes = self.trackedPartialDownloads[name];
                if (prevBytes && bytes > prevBytes.unsignedLongLongValue) {
                    // Smooth asymptotic activity indicator when total size isn't exposed by Chrome/Firefox
                    primaryProgress = fminf(0.92f, 0.18f + 0.74f * (1.0f - expf(-(float)bytes / 28000000.0f)));
                } else {
                    primaryProgress = 0.20f;
                }
                self.trackedPartialDownloads[name] = @(bytes);
            } else {
                self.trackedPartialDownloads[name] = @(1);
            }
        }
    }

    // Detect completed downloads: previously tracked partial disappeared and target file now exists!
    NSMutableArray<NSString *> *finishedNames = [NSMutableArray array];
    for (NSString *tracked in [self.trackedPartialDownloads.allKeys copy]) {
        if (![activePartials containsObject:tracked]) {
            [finishedNames addObject:tracked];
            [self.trackedPartialDownloads removeObjectForKey:tracked];
        }
    }

    if (primaryPartial) {
        [self ensureDownloadsPollTimerOnQueue:YES];
        DKSystemHUDEvent *ev = [[DKSystemHUDEvent alloc] init];
        ev.kind = DKSystemHUDKindDownloadActivity;
        ev.titleText = [DKSystemHUDMonitor displayFilenameForPartialDownload:primaryPartial];
        ev.value = (primaryProgress >= 0.0f) ? primaryProgress : 0.25f;
        ev.hasNumericValue = YES;
        ev.activeFlag = NO;
        ev.persistent = YES;
        [self emitEvent:ev];
        return;
    }

    [self ensureDownloadsPollTimerOnQueue:NO];
    for (NSString *donePartial in finishedNames) {
        NSString *finalName = [DKSystemHUDMonitor displayFilenameForPartialDownload:donePartial];
        NSString *finalPath = [dlDir stringByAppendingPathComponent:finalName];
        if ([fm fileExistsAtPath:finalPath]) {
            DKSystemHUDEvent *ev = [[DKSystemHUDEvent alloc] init];
            ev.kind = DKSystemHUDKindDownloadActivity;
            ev.titleText = finalName;
            ev.subtitleBadge = NSLocalizedString(@"Drop Shelf", nil);
            ev.value = 1.0f;
            ev.hasNumericValue = NO;
            ev.activeFlag = YES; // Completed!
            ev.persistent = NO;  // Transient 5s completion banner -> clickable to Drop Shelf!
            ev.displayDuration = 5.0;
            ev.actionFileURL = [NSURL fileURLWithPath:finalPath];
            [self emitEvent:ev];
            return;
        }
    }

    // If a download was cancelled without creating a final file, clear persistent download activity cleanly
    if (finishedNames.count > 0) {
        DKSystemHUDEvent *clearEv = [[DKSystemHUDEvent alloc] init];
        clearEv.kind = DKSystemHUDKindDownloadActivity;
        clearEv.activeFlag = NO;
        clearEv.persistent = NO;
        clearEv.displayDuration = 0.0;
        [self emitEvent:clearEv];
    }
}

- (void)updateFinderCopyProgress:(double)progress active:(BOOL)active {
    if (!self.monitorDownloadsActivity) return;
    if (active) {
        self.finderCopyActive = YES;
        DKSystemHUDEvent *ev = [[DKSystemHUDEvent alloc] init];
        ev.kind = DKSystemHUDKindDownloadActivity;
        ev.titleText = NSLocalizedString(@"Finder Transfer", nil);
        ev.value = DKClamp01((float)progress);
        ev.hasNumericValue = YES;
        ev.activeFlag = NO;
        ev.persistent = YES;
        [self emitEvent:ev];
    } else if (self.finderCopyActive) {
        self.finderCopyActive = NO;
        DKSystemHUDEvent *ev = [[DKSystemHUDEvent alloc] init];
        ev.kind = DKSystemHUDKindDownloadActivity;
        ev.titleText = NSLocalizedString(@"Transfer Complete", nil);
        ev.subtitleBadge = NSLocalizedString(@"Done", nil);
        ev.value = 1.0f;
        ev.hasNumericValue = NO;
        ev.activeFlag = YES;
        ev.persistent = NO;
        ev.displayDuration = 2.2;
        [self emitEvent:ev];
    }
}

@end
