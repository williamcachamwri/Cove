#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN

// Reverse-engineered extreme visual suppressor for Apple's stock Dock.app
// (verified on macOS 14-27 /System/Library/CoreServices/Dock.app):
//
// Keeps Dock.app alive, idle (0.0% CPU), and responsive in the background (so Spaces,
// Mission Control, Wallpaper, Cmd+Tab, Hot Corners, and Cove's AXStatusLabel badges
// keep working 100%) while eliminating Dock bar reveal triggers:
//   1. autohide = YES                    (initializes autoHide = 1.0 off-screen)
//   2. autohide-delay = 1000000.0        (DockBarMouseEventHandler @ 0x100082bb4: 11.5-day edge dwell, zero animation loop)
//   3. digduration-duration = 1000000.0  (DIGDURATION @ 0x100084864 / 0x1000849f0: fullscreen/edge dig timer)
//   4. digduration-perframe = -1.0       (DIGDURATION @ 0x100084b50: delta_time <= -1.0 is impossible -> 365-day reset)
//   5. digduration-angle = 0.0           (DIGDURATION @ 0x100084858: rejects all cursor approach vectors)
//   6. autohide-immutable = YES          (0x100006454: locks autohide against Opt+Cmd+D, System Settings & CoreDockSetAutoHideEnabled)
//   7. no-bouncing = YES                 (0x10004c8ec: prevents "Tile is bouncing; will NOT hide" @ 0x10005ac4c)
//
// IMPORTANT: Never sets autohide-time-modifier to a huge value — verified via live `sample`
// on macOS 27.2.1 Dock.app that a huge autohide-time-modifier keeps com.apple.dock.animation
// spinning 60fps for years and deadlocks Dock.app's main thread inside _pthread_join on SIGTERM,
// hanging CoreDock IPC for 3000ms+ per call.
//
// All live CoreDock IPC, CFPreferences synchronization, and Dock reload calls run strictly
// on a dedicated serial background utility queue — ZERO blocking on Cove's main thread or HID EventTap.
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

// Safe live CoreDock queries (resolved via dlsym; call off main thread!)
+ (BOOL)liveCoreDockAutoHideEnabledWithTimedOut:(BOOL * _Nullable)outTimedOut;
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
