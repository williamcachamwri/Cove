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

- (BOOL)restoreMinimizedWindowWithID:(CGWindowID)windowID
                           shiftHeld:(BOOL)shiftHeld
                         controlHeld:(BOOL)controlHeld;

- (BOOL)restoreAllMinimizedWindowsForPID:(pid_t)pid
                               shiftHeld:(BOOL)shiftHeld
                             controlHeld:(BOOL)controlHeld;

- (NSArray<DKMinimizedWindowEntry *> *)entriesForPID:(pid_t)pid;
- (nullable DKMinimizedWindowEntry *)entryForWindowID:(CGWindowID)windowID;
- (BOOL)hasVisibleUnminimizedWindowForPID:(pid_t)pid;

// Pure geometry helper for safe outer-corner off-screen parking (multi-monitor aware, unit-testable)
+ (CGPoint)computeOffscreenParkPointForWindowRect:(CGRect)winRect
                                    screensQuartz:(NSArray<NSValue *> *)screensQuartz;

// Exposed for headless verification / testing
@property (nonatomic, strong, readonly) id overlayController;

@end

NS_ASSUME_NONNULL_END
