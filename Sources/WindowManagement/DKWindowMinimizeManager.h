#import <AppKit/AppKit.h>
#import <CoreGraphics/CoreGraphics.h>
#import "DKGenieEffect.h"

NS_ASSUME_NONNULL_BEGIN

@interface DKMinimizedWindowEntry : NSObject
@property (nonatomic, assign) CGWindowID windowID;
@property (nonatomic, assign) pid_t ownerPID;
@property (nonatomic, copy) NSString *bundleIdentifier;
@property (nonatomic, copy) NSString *appName;
@property (nonatomic, copy) NSString *windowTitle;
@property (nonatomic, assign) CGRect originalQuartzRect;
@property (nonatomic, strong, nullable) NSImage *thumbnailImage;
@property (nonatomic, strong, nullable) NSImage *appIcon;
@property (nonatomic, assign) BOOL hiddenByAppHide;       // YES when hidden via [app hide] (0 system Dock animation!)
@property (nonatomic, assign) BOOL hiddenByOffscreenPark; // YES when single window of multi-window app is corner-parked (0 system Dock animation!)
@property (nonatomic, assign) BOOL hiddenBySelfWindow;    // YES when hiding an in-process Cove NSWindow via orderOut: (0 system Dock animation!)
@property (nonatomic, weak, nullable) NSWindow *selfWindow;
@property (nonatomic, assign) BOOL minimizedByAX;          // YES when the window is genuinely AXMinimized; the stock Dock's own animation was hidden by DKMinimizeStage
@property (nonatomic, assign) BOOL pendingAXMinimize;      // YES while Cove is still driving AXMinimized for this window (sync must not touch the entry)
@property (nonatomic, assign) CGPoint parkedQuartzPoint;
@property (nonatomic, assign) CFTimeInterval parkedAt;
@property (nonatomic, assign) BOOL animating;
@end

@class DKWindowMinimizeManager;

@protocol DKWindowMinimizeManagerDelegate <NSObject>
- (void)windowMinimizeManager:(DKWindowMinimizeManager *)manager
                  didAddEntry:(DKMinimizedWindowEntry *)entry
                     animated:(BOOL)animated;
- (void)windowMinimizeManager:(DKWindowMinimizeManager *)manager
    didRemoveEntryWithWindowID:(CGWindowID)windowID
                     animated:(BOOL)animated;
- (void)windowMinimizeManager:(DKWindowMinimizeManager *)manager
               didUpdateEntry:(DKMinimizedWindowEntry *)entry;
- (CGRect)windowMinimizeManager:(DKWindowMinimizeManager *)manager
       targetQuartzRectForEntry:(DKMinimizedWindowEntry *)entry;
- (DKOrientation)windowMinimizeManagerDockOrientation:(DKWindowMinimizeManager *)manager;
- (DKMinimizeEffect)windowMinimizeManagerEffect:(DKWindowMinimizeManager *)manager;
- (BOOL)windowMinimizeManagerMinimizeToApp:(DKWindowMinimizeManager *)manager;
@optional
// Cove's own dock window and the Quartz rect of its visible glass. DKMinimizeStage re-captures that
// band without the dock window so the live dock never blurs a baked copy of itself.
- (CGWindowID)windowMinimizeManagerDockWindowID:(DKWindowMinimizeManager *)manager;
- (CGRect)windowMinimizeManagerDockCoverRectQuartz:(DKWindowMinimizeManager *)manager;
- (void)windowMinimizeManager:(DKWindowMinimizeManager *)manager
     didChangeHiddenByMinimize:(BOOL)hiddenByMinimize
                        forPID:(pid_t)pid;
- (void)windowMinimizeManager:(DKWindowMinimizeManager *)manager
    didUpdateAnimationProgress:(float)progress
                   forWindowID:(CGWindowID)windowID;
// Returns YES when `entry` minimizes into an existing app tile (fade out at end);
// returns NO when a dedicated minimized window thumbnail tile is created (e.g. menu-bar Accessory apps without a Dock icon).
- (BOOL)windowMinimizeManager:(DKWindowMinimizeManager *)manager
    minimizesIntoAppTileForEntry:(DKMinimizedWindowEntry *)entry;
@end

// Manages macOS window minimization into DockClone with 1:1 reverse-engineered
// Apple Genie / Scale / Suck effects:
//  - Intercepts yellow AXMinimizeButton clicks & Cmd+M via a lightweight CGEventTap
//  - Captures crisp 2x Retina window snapshots via SLSHWCaptureWindowList
//  - Drives DKGenieOverlayController (120fps Metal WAGenieAnimation)
//  - Syncs externally minimized AXWindows and cleanly restores any DockClone-hidden apps on quit
@interface DKWindowMinimizeManager : NSObject

@property (nonatomic, weak, nullable) id<DKWindowMinimizeManagerDelegate> delegate;
@property (nonatomic, readonly, getter=isRunning) BOOL running;
@property (nonatomic, readonly, getter=isEventTapActive) BOOL eventTapActive;
@property (nonatomic, assign) BOOL suppressStockDockShortcuts;
@property (nonatomic, copy, nullable) void (^onInterceptToggleDockAutoHide)(void);
@property (nonatomic, copy, nullable) void (^onInterceptFocusDockWithKeyboard)(void);

- (void)start;
- (void)stop;
- (void)recoverAfterSystemWake;
- (void)promptForAccessibilityIfNeeded;

// Programmatic triggers (used by DockClone context menu, tile clicks, and EventTap)
- (BOOL)minimizeFrontWindowForPID:(pid_t)pid
                        shiftHeld:(BOOL)shiftHeld
                      controlHeld:(BOOL)controlHeld
                       optionHeld:(BOOL)optionHeld
                      commandHeld:(BOOL)commandHeld;

// Synchronized Batch Minimize All (Option+Click yellow button & Opt+Cmd+M):
// captures all visible standard windows of `pid` on the current Space, presents one scoped
// DKMinimizeStage covering their display union, and plays all Genie/Scale/Suck funnels simultaneously.
- (BOOL)minimizeAllWindowsForPID:(pid_t)pid
                 primaryWindowID:(CGWindowID)primaryWID
                       shiftHeld:(BOOL)shiftHeld
                     controlHeld:(BOOL)controlHeld;

// Handles Cmd+~ / external AX focus landing on a Cove off-screen parked window by auto-restoring it.
- (void)handleFocusedWindowChangedForPID:(pid_t)pid focusedWindowID:(CGWindowID)focusedWID;

// In-process minimize for Cove's own NSWindow instances (e.g. Cove Settings) without touching stock Dock.app
- (BOOL)minimizeInProcessWindow:(NSWindow *)window
                      shiftHeld:(BOOL)shiftHeld
                    controlHeld:(BOOL)controlHeld
                     optionHeld:(BOOL)optionHeld
                    commandHeld:(BOOL)commandHeld;
- (void)removeMinimizedEntryForInProcessWindow:(NSWindow *)window
                                      animated:(BOOL)animated
    NS_SWIFT_NAME(removeMinimizedEntry(forInProcessWindow:animated:));

// Pure layer/subrole classification helpers (includes floating/modal Settings windows of menu-bar apps)
+ (BOOL)isMinimizableWindowLayer:(NSInteger)layer;
+ (BOOL)isMinimizableAXSubrole:(nullable NSString *)subrole;
+ (BOOL)shouldWindowLayer:(NSInteger)layer
                ownerName:(nullable NSString *)ownerName
occludeMinimizableWindowWithBounds:(CGRect)bounds;

- (BOOL)restoreMinimizedWindowWithID:(CGWindowID)windowID
                           shiftHeld:(BOOL)shiftHeld
                         controlHeld:(BOOL)controlHeld;

- (BOOL)restoreAllMinimizedWindowsForPID:(pid_t)pid
                               shiftHeld:(BOOL)shiftHeld
                             controlHeld:(BOOL)controlHeld;

- (NSArray<DKMinimizedWindowEntry *> *)entriesForPID:(pid_t)pid;
- (nullable DKMinimizedWindowEntry *)entryForWindowID:(CGWindowID)windowID;
- (NSSet<NSNumber *> *)snapshotParkedWindowIDs;
- (BOOL)hasVisibleUnminimizedWindowForPID:(pid_t)pid;

// Pure geometry helper for safe outer-corner off-screen parking (multi-monitor aware, unit-testable)
+ (CGPoint)computeOffscreenParkPointForWindowRect:(CGRect)winRect
                                    screensQuartz:(NSArray<NSValue *> *)screensQuartz;

// Exposed for headless verification / testing
@property (nonatomic, strong, readonly) id overlayController;

@end

NS_ASSUME_NONNULL_END
