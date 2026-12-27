#import <AppKit/AppKit.h>
#import "DKTypes.h"
#import "DKDockModel.h"
#import "DKActions.h"
#import "DKGlassFloorView.h"
#import "DKStackController.h"
#import "DKAppGroupController.h"
#import "DKWindowPreviewController.h"
#import "DKCalendarPeekController.h"
#import "DKCalendarPillLayer.h"
#import "DKWeatherMonitor.h"
#import "DKWeatherPeekController.h"
#import "DKWeatherPillLayer.h"
#import "DKDropShelfController.h"
#import "DKSystemObserver.h"
#import "DKNowPlayingMonitor.h"
#import "DKMiniPlayerLayer.h"
#import "DKMessagesMonitor.h"
#import "DKMessagesPillLayer.h"
#import "DKSystemHUDMonitor.h"
#import "DKBezelHUDLayer.h"
#import "DKWindowMinimizeManager.h"
#import "DKStockDockSuppressor.h"
#import "DKZAppsController.h"

NS_ASSUME_NONNULL_BEGIN

// Mirrors DockBar + DockAnimationThread + DockVisibility + DragController + TileDragWindow.
@interface DKDockBarController : NSObject <NSMenuDelegate>

// AX state: -1 unknown, 0 confirmed desktop window, 1 confirmed fullscreen.
+ (BOOL)windowBounds:(CGRect)window
coversFullscreenStageOnScreenQuartz:(CGRect)screen
       topSafeInset:(CGFloat)topSafeInset
      menuBarHeight:(CGFloat)menuBarHeight
     isAXFullScreen:(NSInteger)axState
hasVisibleDesktopLayerOnScreen:(BOOL)hasVisibleDesktop;

@property (nonatomic, strong, readonly) DKDockModel *model;
@property (nonatomic, strong, readonly) DKActions *actions;
@property (nonatomic, strong, readonly) DKStackController *stackController;
@property (nonatomic, strong, readonly) DKAppGroupController *appGroupController;
@property (nonatomic, strong, readonly) DKWindowPreviewController *windowPreviewController;
@property (nonatomic, strong, readonly) DKCalendarPeekController *calendarPeekController;
@property (nonatomic, strong, readonly) DKWeatherMonitor *weatherMonitor;
@property (nonatomic, strong, readonly) DKWeatherPeekController *weatherPeekController;
@property (nonatomic, strong, readonly) DKDropShelfController *dropShelfController;
@property (nonatomic, strong, readonly) DKSystemObserver *systemObserver;
@property (nonatomic, strong, readonly) DKNowPlayingMonitor *nowPlayingMonitor;
@property (nonatomic, strong, readonly) DKMiniPlayerLayer *miniPlayerLayer;
@property (nonatomic, strong, readonly) DKMessagesMonitor *messagesMonitor;
@property (nonatomic, strong, readonly) DKMessagesPillLayer *messagesPillLayer;
@property (nonatomic, strong, readonly) DKCalendarPillLayer *calendarPillLayer;
@property (nonatomic, strong, readonly) DKWeatherPillLayer *weatherPillLayer;
@property (nonatomic, strong, readonly) DKSystemHUDMonitor *systemHUDMonitor;
@property (nonatomic, strong, readonly) DKBezelHUDLayer *bezelHUDLayer;
@property (nonatomic, strong, readonly) DKWindowMinimizeManager *windowMinimizeManager;
@property (nonatomic, strong, readonly) DKStockDockSuppressor *stockDockSuppressor;
@property (nonatomic, strong, readonly) DKZAppsController *zappsController;
@property (nonatomic, strong, readonly) NSPanel *dockWindow;
@property (nonatomic, strong, readonly) DKGlassFloorView *floorView;
@property (nonatomic, readonly, getter=isMagnificationFrozen) BOOL magnificationFrozen;
@property (nonatomic, readonly) float currentFishStrength;
@property (nonatomic, readonly) float currentFishCenter;
@property (nonatomic, readonly) CGFloat miniPlayerRevealProgress;
@property (nonatomic, readonly) CGRect miniPlayerCurrentFrame;
@property (nonatomic, assign) NSTimeInterval miniPlayerEmptyGraceDelay;
@property (nonatomic, readonly) CGFloat messagesPillRevealProgress;
@property (nonatomic, readonly) CGRect messagesPillCurrentFrame;
@property (nonatomic, readonly) CGFloat calendarPillRevealProgress;
@property (nonatomic, readonly) CGRect calendarPillCurrentFrame;
@property (nonatomic, readonly) CGFloat weatherPillRevealProgress;
@property (nonatomic, readonly) CGRect weatherPillCurrentFrame;
@property (nonatomic, readonly) CGFloat bezelHUDRevealProgress;
@property (nonatomic, readonly) CGRect bezelHUDCurrentFrame;
@property (nonatomic, assign) NSTimeInterval bezelHUDDismissDelay;
@property (nonatomic, copy, nullable) void (^onRequestOpenSettings)(void);
@property (nonatomic, copy, nullable) void (^onRequestOpenAppGroupsSettings)(void);
@property (nonatomic, copy, nullable) void (^onRequestOpenOnboarding)(void);

// Dock.app 1:1 Spring-Loading (com.apple.springing.*), Trash->Eject, & Keyboard Focus (Control+F3)
@property (nonatomic, readonly, getter=isKeyboardFocusActive) BOOL keyboardFocusActive;
@property (nonatomic, readonly, getter=isTrashShowingEject) BOOL trashShowingEject;
@property (nonatomic, readonly) BOOL springingEnabled;
@property (nonatomic, readonly) NSTimeInterval springingDelay;

// System sleep / wake / lock-screen recovery state
@property (nonatomic, readonly, getter=isSystemAsleepOrLocked) BOOL systemAsleepOrLocked;

- (instancetype)initWithModel:(DKDockModel *)model;
- (void)start;
- (void)stop;

// Explicit freeze lifecycle (matches DockBar.menuTile @ 0x10002fd2c & touch magnification freeze)
- (void)beginContextMenuFreezeForTile:(nullable DKTile *)tile atScreenPoint:(NSPoint)screenPt;
- (void)endContextMenuFreeze;
- (void)reconcilePointerAtScreenPoint:(NSPoint)screenPt;
- (void)setAutoHideEnabled:(BOOL)enabled;
- (void)toggleAutoHide;
- (NSRect)dockInteractiveScreenRect;
- (BOOL)shouldDockWindowCaptureMouseAtScreenPoint:(NSPoint)screenPt;
- (void)syncDockWindowMouseCaptureForScreenPoint:(NSPoint)screenPt;
- (void)handleSystemWillSleep:(nullable NSNotification *)note;
- (void)handleSystemDidWake:(nullable NSNotification *)note;

// Multi-monitor display identification helpers (used by SwiftUI Settings Display picker & roaming)
+ (nullable NSString *)displayUUIDForScreen:(NSScreen *)screen;
+ (NSArray<NSDictionary<NSString *, NSString *> *> *)connectedDisplaysInfo;

// Privacy Shield, Dock Profiles & cove:// automation bridge
@property (nonatomic, readonly, getter=isPrivacyShieldActive) BOOL privacyShieldActive;
+ (BOOL)isScreenCurrentlyBeingShared;
- (void)syncPrivacyShieldState;
- (void)syncStockDockSuppressionState;
- (void)syncZAppsControllerState;
- (BOOL)switchToDockProfileNamed:(NSString *)name;
- (BOOL)handleCoveURL:(NSURL *)url;

@end

@interface DKDockBarController (Widgets) <DKNowPlayingMonitorDelegate, DKMessagesMonitorDelegate, DKWeatherMonitorDelegate, DKSystemHUDMonitorDelegate>
- (void)presentHoverWindowPreviewForTile:(DKTile *)tile;
- (void)presentCalendarPeekForTile:(DKTile *)tile;
- (void)presentWeatherPeekForTile:(nullable DKTile *)tile;
- (void)previewBezelHUDKind:(DKSystemHUDKind)kind
                      value:(float)value
                      muted:(BOOL)muted
                  direction:(NSInteger)direction;
@end

@interface DKDockBarController (Layout)
- (void)relayoutImmediate;
+ (void)computeResponsivePillScalesForScreenPrimary:(CGFloat)screenPrimary
                                    desiredTileSize:(float)desiredTileSize
                                      baseTileUnits:(float)baseTileUnits
                                        orientation:(DKOrientation)orientation
                                  includeMiniPlayer:(BOOL)includeMiniPlayer
                                includeMessagesPill:(BOOL)includeMessagesPill
                                     msgAvatarCount:(NSUInteger)msgAvatarCount
                                includeCalendarPill:(BOOL)includeCalendarPill
                             calendarPillStandalone:(BOOL)calendarPillStandalone
                                         outMPScale:(float *)outMPScale
                                        outMsgScale:(float *)outMsgScale
                                        outCalScale:(float *)outCalScale;
+ (void)computeResponsivePillScalesForScreenPrimary:(CGFloat)screenPrimary
                                    desiredTileSize:(float)desiredTileSize
                                      baseTileUnits:(float)baseTileUnits
                                        orientation:(DKOrientation)orientation
                                  includeMiniPlayer:(BOOL)includeMiniPlayer
                                includeMessagesPill:(BOOL)includeMessagesPill
                                     msgAvatarCount:(NSUInteger)msgAvatarCount
                                includeCalendarPill:(BOOL)includeCalendarPill
                             calendarPillStandalone:(BOOL)calendarPillStandalone
                                 includeWeatherPill:(BOOL)includeWeatherPill
                              weatherPillStandalone:(BOOL)weatherPillStandalone
                                         outMPScale:(float *)outMPScale
                                        outMsgScale:(float *)outMsgScale
                                        outCalScale:(float *)outCalScale
                                    outWeatherScale:(float * _Nullable)outWeatherScale;

// Exact Dock.app separator drag-resize & interactive bounds:
// - Minimum interactive size: 28pt for standard Dock, 40pt when inline pills are active.
// - Maximum interactive size: min(128pt, screen-fit ceiling for current total tile units).
// - Option-drag snaps to 16pt multiples (Dock 15.8/26.7/27.2 @ 0x1000833a4).
+ (float)minimumInteractiveTileSizeWithInlinePills:(BOOL)hasInlinePills;
+ (float)maximumFitTileSizeForScreenPrimary:(CGFloat)screenPrimary
                                 totalUnits:(float)totalUnits
                                modernGlass:(BOOL)modernGlass;
+ (float)clampedInteractiveResizeTileSizeForRawSize:(float)rawSize
                                     hasInlinePills:(BOOL)hasInlinePills
                                      screenPrimary:(CGFloat)screenPrimary
                                         totalUnits:(float)totalUnits
                                        modernGlass:(BOOL)modernGlass
                                         optionHeld:(BOOL)optionHeld;
@end

@interface DKDockBarController (Interaction)
- (BOOL)moveWidgetPillWithKey:(NSString *)pillKey toDockIndex:(NSInteger)dockIndex;
- (NSTimeInterval)menuPopupInterval;
- (BOOL)hasPendingLongPressMenuTimer;
+ (NSUInteger)steadyDragReorderTargetIndexForCurrentIndex:(NSUInteger)curIdx
                                           pointerPrimary:(CGFloat)pointerPrimary
                                              slotCenters:(const CGFloat *)centers
                                                    count:(NSUInteger)count
                                                 minIndex:(NSUInteger)minIdx
                                                 maxIndex:(NSUInteger)maxIdx
                                               hysteresis:(CGFloat)hysteresis
                                        primaryIncreasing:(BOOL)primaryIncreasing;
@end

@interface DKDockBarController (SystemDelegates) <DKDockModelDelegate, DKActionsDelegate, DKSystemObserverDelegate, DKWindowMinimizeManagerDelegate>
- (void)focusDockWithKeyboard;
- (void)clearKeyboardFocus;
- (BOOL)handleKeyboardEvent:(NSEvent *)event;
@end

NS_ASSUME_NONNULL_END
