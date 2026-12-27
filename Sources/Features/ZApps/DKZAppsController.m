#import "DKZAppsController.h"
#import "zapps_core.h"
#import "ZAAppScanner.h"
#import "ZALauncherPanel.h"
#import "ZATrackpadGestureMonitor.h"
#import <Carbon/Carbon.h>

static const OSType kDKZAppsHotKeySignature = 'CZAP';
static const UInt32 kDKZAppsHotKeyID = 1;

@interface DKZAppsController () {
    ZACore *_core;
    EventHotKeyRef _hotKeyRef;
    EventHandlerRef _hotKeyHandler;
}
@property (nonatomic, strong, nullable) ZAAppScanner *scanner;
@property (nonatomic, strong, nullable) ZALauncherPanelController *launcher;
@property (nonatomic, strong, nullable) ZATrackpadGestureMonitor *gestureMonitor;
@property (nonatomic, assign, readwrite) BOOL isActive;
@property (nonatomic, assign, readwrite) BOOL trackpadPinchEnabled;
@property (nonatomic, assign) BOOL preferVietnamese;
@property (nonatomic, assign) BOOL observeSystem;
@property (nonatomic, assign) BOOL initialScanCompleted;
@end

static OSStatus DKZAppsHotKeyHandler(EventHandlerCallRef nextHandler, EventRef theEvent, void *userData) {
    (void)nextHandler;
    (void)theEvent;
    DKZAppsController *ctrl = (__bridge DKZAppsController *)userData;
    if (ctrl) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [ctrl toggle];
        });
    }
    return noErr;
}

@implementation DKZAppsController

- (void)dealloc {
    [self stop];
}

+ (BOOL)systemPrefersVietnamese {
    NSString *lang = [NSLocale preferredLanguages].firstObject ?: @"en";
    return [lang.lowercaseString hasPrefix:@"vi"];
}

+ (NSString *)frecencyFilePath {
    NSString *appSupport = [NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES) firstObject]
        ?: [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support"];
    NSString *coveDir = [appSupport stringByAppendingPathComponent:@"Cove"];
    NSFileManager *fm = [NSFileManager defaultManager];
    [fm createDirectoryAtPath:coveDir withIntermediateDirectories:YES attributes:nil error:nil];

    NSString *dstPath = [coveDir stringByAppendingPathComponent:@"zapps_frecency.bin"];
    // One-time seamless carry-over from standalone ZApps frecency database if present.
    if (![fm fileExistsAtPath:dstPath]) {
        NSString *legacyPath = [[appSupport stringByAppendingPathComponent:@"ZApps"] stringByAppendingPathComponent:@"frecency.bin"];
        if ([fm fileExistsAtPath:legacyPath]) {
            [fm copyItemAtPath:legacyPath toPath:dstPath error:nil];
        }
    }
    return dstPath;
}

- (BOOL)isVisible {
    return self.launcher.isVisible;
}

- (void)syncWithEnabled:(BOOL)enabled
   trackpadPinchEnabled:(BOOL)pinchEnabled
          observeSystem:(BOOL)observeSystem {
    self.observeSystem = observeSystem;
    self.trackpadPinchEnabled = pinchEnabled;

    if (!enabled) {
        [self stop];
        return;
    }

    if (!self.isActive) {
        [self startEngineWithPinchEnabled:pinchEnabled observeSystem:observeSystem];
        return;
    }

    self.launcher.trackpadPinchEnabled = pinchEnabled;
    if (observeSystem) {
        if (pinchEnabled) {
            if (!self.gestureMonitor && _core) {
                [self setupGestureMonitor];
            }
            self.gestureMonitor.enabled = YES;
            [self.gestureMonitor start];
        } else {
            self.gestureMonitor.enabled = NO;
            [self.gestureMonitor stop];
        }
    }
}

- (void)startEngineWithPinchEnabled:(BOOL)pinchEnabled observeSystem:(BOOL)observeSystem {
    self.preferVietnamese = [DKZAppsController systemPrefersVietnamese];
    NSString *frecPath = [DKZAppsController frecencyFilePath];
    _core = za_core_create(frecPath.UTF8String, self.preferVietnamese);
    if (!_core) return;

    self.isActive = YES;
    self.initialScanCompleted = NO;
    self.scanner = [[ZAAppScanner alloc] initWithCore:_core];
    self.launcher = [[ZALauncherPanelController alloc] initWithCore:_core preferVietnamese:self.preferVietnamese];
    self.launcher.trackpadPinchEnabled = pinchEnabled;

    __weak typeof(self) weakSelf = self;
    self.launcher.onRequestRescan = ^{
        __strong typeof(weakSelf) s = weakSelf;
        if (s) [s.scanner rescanAsyncWithCompletion:nil];
    };
    self.launcher.onRequestOpenSettings = ^{
        __strong typeof(weakSelf) s = weakSelf;
        if (s && s.onRequestOpenSettings) s.onRequestOpenSettings();
    };
    self.launcher.onVisibilityChanged = ^(BOOL visible) {
        __strong typeof(weakSelf) s = weakSelf;
        if (s) [s.gestureMonitor syncPanelOpenState:visible];
    };
    self.launcher.onTrackpadPinchToggled = ^(BOOL enabled) {
        __strong typeof(weakSelf) s = weakSelf;
        if (!s) return;
        s.trackpadPinchEnabled = enabled;
        if (s.observeSystem) {
            if (enabled) {
                if (!s.gestureMonitor && s->_core) [s setupGestureMonitor];
                s.gestureMonitor.enabled = YES;
                [s.gestureMonitor start];
            } else {
                s.gestureMonitor.enabled = NO;
                [s.gestureMonitor stop];
            }
        }
        if (s.onTrackpadPinchToggled) s.onTrackpadPinchToggled(enabled);
    };

    self.scanner.onIndexUpdated = ^{
        __strong typeof(weakSelf) s = weakSelf;
        if (!s) return;
        s.initialScanCompleted = YES;
        if (s.launcher.isVisible) {
            [s.launcher reloadDataKeepingQuery:YES];
        }
    };

    if (observeSystem) {
        // Scan off the main thread at startup so Cove's Dock appears instantaneously,
        // then pre-warm the 28 first-page icons so the very first ZApps open has 0ms icon pop-in.
        [self.scanner rescanAsyncWithCompletion:^{
            __strong typeof(weakSelf) s = weakSelf;
            if (!s || !s.isActive) return;
            s.initialScanCompleted = YES;
            if (s.launcher.isVisible) {
                [s.launcher reloadDataKeepingQuery:YES];
            } else {
                [s.launcher prewarmFirstPageIcons];
            }
        }];
        [self.scanner startWatching];
        [self registerGlobalHotKey];
        if (pinchEnabled) {
            [self setupGestureMonitor];
            self.gestureMonitor.enabled = YES;
            [self.gestureMonitor start];
        }
    }
}

- (void)setupGestureMonitor {
    if (!_core || self.gestureMonitor) return;
    __weak typeof(self) weakSelf = self;
    self.gestureMonitor = [[ZATrackpadGestureMonitor alloc] initWithCore:_core];
    self.gestureMonitor.queryIsPanelOpen = ^BOOL {
        __strong typeof(weakSelf) s = weakSelf;
        return s ? s.launcher.isVisible : NO;
    };
    self.gestureMonitor.onGestureOutput = ^(ZAGestureOutput out) {
        __strong typeof(weakSelf) s = weakSelf;
        if (!s || !s.isActive) return;
        if (!s.initialScanCompleted) {
            [s.scanner rescanSynchronously];
            s.initialScanCompleted = YES;
        }
        [s.launcher handleTrackpadGestureOutput:out];
    };
}

- (void)registerGlobalHotKey {
    if (_hotKeyRef || _hotKeyHandler) return;
    EventTypeSpec spec = { kEventClassKeyboard, kEventHotKeyPressed };
    InstallApplicationEventHandler(&DKZAppsHotKeyHandler, 1, &spec, (__bridge void *)self, &_hotKeyHandler);

    EventHotKeyID hotKeyID = { kDKZAppsHotKeySignature, kDKZAppsHotKeyID };
    // Option + Space (keyCode 49 = Space, optionKey = Option) — zero Accessibility permission needed.
    RegisterEventHotKey(49, optionKey, hotKeyID, GetApplicationEventTarget(), 0, &_hotKeyRef);
}

- (void)unregisterGlobalHotKey {
    if (_hotKeyRef) {
        UnregisterEventHotKey(_hotKeyRef);
        _hotKeyRef = NULL;
    }
    if (_hotKeyHandler) {
        RemoveEventHandler(_hotKeyHandler);
        _hotKeyHandler = NULL;
    }
}

- (void)ensureReadyForPresentation {
    if (!self.isActive) {
        [self startEngineWithPinchEnabled:self.trackpadPinchEnabled observeSystem:self.observeSystem];
    }
    if (self.isActive && !self.initialScanCompleted && self.scanner) {
        [self.scanner rescanSynchronously];
        self.initialScanCompleted = YES;
    }
}

- (void)toggleFromDockClick {
    [self ensureReadyForPresentation];
    [self.launcher toggleFromDockReopen];
}

- (void)toggle {
    [self ensureReadyForPresentation];
    [self.launcher toggle];
}

- (void)showWithInitialQuery:(nullable NSString *)initialQuery {
    [self ensureReadyForPresentation];
    [self.launcher showWithInitialQuery:initialQuery];
}

- (void)dismissAnimated:(BOOL)animated {
    [self.launcher dismissAnimated:animated];
}

- (void)handleSystemWillSleep {
    [self.launcher dismissAnimated:NO];
    [self.gestureMonitor syncPanelOpenState:NO];
}

- (void)handleSystemDidWake {
    if (self.isActive && self.observeSystem && self.trackpadPinchEnabled) {
        [self.gestureMonitor start];
    }
}

- (void)stop {
    self.isActive = NO;
    self.initialScanCompleted = NO;
    [self unregisterGlobalHotKey];
    [self.launcher dismissAnimated:NO];
    [self.gestureMonitor stop];
    self.gestureMonitor = nil;
    [self.scanner stopWatching];
    self.scanner = nil;
    self.launcher = nil;
    if (_core) {
        za_core_destroy(_core);
        _core = NULL;
    }
}

@end
