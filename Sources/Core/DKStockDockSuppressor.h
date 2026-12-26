#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN

// Reverse-engineered extreme visual suppressor for Apple's stock Dock.app
// (verified on macOS 14-27 /System/Library/CoreServices/Dock.app):
//
// Keeps Dock.app alive and responsive in the background (so Spaces, Mission Control,
// Wallpaper, Cmd+Tab, Hot Corners, and Cove's AXStatusLabel badge observer keep working 100%)
// while eliminating every Dock bar reveal trigger:
//   1. autohide = YES                      (initializes autoHide = 1.0 off-screen)
//   2. autohide-delay = 1000000.0          (DockBarMouseEventHandler @ 0x100082bb4: 11.5-day edge dwell, safe vs int64 ns overflow)
//   3. digduration-duration = 1000000.0    (DIGDURATION @ 0x100084864 / 0x1000849f0: fullscreen/edge dig timer)
//   4. digduration-perframe = -1.0         (DIGDURATION @ 0x100084b50: delta_time <= -1.0 is mathematically impossible -> 365-day reset)
//   5. digduration-angle = 0.0             (DIGDURATION @ 0x100084858: rejects all cursor approach vectors)
//   6. autohide-time-modifier = 1000000.0  (autoHideSpeed = mod * 60 @ 0x1001bb63c -> startAutoShow takes ~7.6 years = 0.00000000003 px!)
//   7. autohide-immutable = YES            (0x100006454: locks autohide against Opt+Cmd+D, System Settings & CoreDockSetAutoHideEnabled(false))
//   8. no-bouncing = YES                   (0x10004c8ec: prevents "Tile is bouncing; will NOT hide" @ 0x10005ac4c)
//
// Plus:
//   - Live CoreDockGetRect + CoreDockGetAutoHideEnabled drift monitor & Dock relaunch observer
//   - Atomic persistent backup of original com.apple.dock keys (~/Library/Application Support/Cove/stock_dock_backup.plist)
//   - Kernel-guaranteed out-of-process pipe watchdog (pure /bin/sh + /usr/bin/defaults, zero Xcode CLT dependency):
//     if Cove ever crashes or receives SIGKILL, EOF triggers automatic <5ms restoration of the user's original Dock.
@interface DKStockDockSuppressor : NSObject

@property (nonatomic, copy) NSString *dockDomain;               // default @"com.apple.dock"
@property (nonatomic, copy) NSString *backupFilePath;           // default ~/Library/Application Support/Cove/stock_dock_backup.plist
@property (nonatomic, assign) BOOL applyLiveSystemActions;      // YES in production; NO in isolated unit tests
@property (nonatomic, assign) BOOL paused;                      // pauses periodic drift guard during sleep/lock
@property (nonatomic, readonly, getter=isSuppressing) BOOL suppressing;

+ (NSString *)defaultBackupFilePath;
+ (NSArray<NSString *> *)managedDockPreferenceKeys;
+ (BOOL)isPreferenceDictionarySuppressedByCove:(nullable NSDictionary<NSString *, id> *)dict;
+ (nullable NSDictionary<NSString *, id> *)loadOriginalBackupValuesAtPath:(NSString *)backupPath;

// Safe live CoreDock queries (resolved via dlsym; returns conservative fallback if unavailable)
+ (BOOL)liveCoreDockAutoHideEnabled;
+ (CGRect)liveCoreDockRect;
+ (BOOL)isCoreDockRectVisibleOnScreen:(CGRect)dockRect;

- (instancetype)init;
- (instancetype)initWithDockDomain:(NSString *)dockDomain
                    backupFilePath:(NSString *)backupFilePath
            applyLiveSystemActions:(BOOL)applyLiveSystemActions;

- (BOOL)startSuppressing;
- (BOOL)stopSuppressingAndRestore;
- (BOOL)verifyAndReassertIfNeeded;

// Exposed for deterministic crash-recovery unit testing (disarm vs simulated EOF restore)
- (BOOL)armCrashRestoreWatchdogWithOutWriteFD:(int * _Nullable)outWriteFD
                                       outPID:(pid_t * _Nullable)outPID;
- (void)disarmCrashRestoreWatchdog;
- (pid_t)simulateCrashCloseWatchdogFDForTesting;
@property (nonatomic, readonly) pid_t activeWatchdogPID;

@end

NS_ASSUME_NONNULL_END
