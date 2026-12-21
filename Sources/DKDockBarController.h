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
#import "DKWindowMinimizeManager.h"

NS_ASSUME_NONNULL_BEGIN

// Mirrors DockBar + DockAnimationThread + DockVisibility + DragController + TileDragWindow.
@interface DKDockBarController : NSObject <DKDockModelDelegate, DKActionsDelegate, DKSystemObserverDelegate, DKNowPlayingMonitorDelegate, DKMessagesMonitorDelegate, DKWeatherMonitorDelegate, DKWindowMinimizeManagerDelegate, NSMenuDelegate>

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
@property (nonatomic, strong, readonly) DKWindowMinimizeManager *windowMinimizeManager;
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
@property (nonatomic, copy, nullable) void (^onRequestOpenSettings)(void);
@property (nonatomic, copy, nullable) void (^onRequestOpenAppGroupsSettings)(void);
@property (nonatomic, copy, nullable) void (^onRequestOpenOnboarding)(void);

- (instancetype)initWithModel:(DKDockModel *)model;
- (void)start;
- (void)stop;
- (void)relayoutImmediate;

// Explicit freeze lifecycle (matches DockBar.menuTile @ 0x10002fd2c & touch magnification freeze)
- (void)beginContextMenuFreezeForTile:(nullable DKTile *)tile atScreenPoint:(NSPoint)screenPt;
- (void)endContextMenuFreeze;
- (void)reconcilePointerAtScreenPoint:(NSPoint)screenPt;
- (void)setAutoHideEnabled:(BOOL)enabled;
- (void)toggleAutoHide;
- (void)presentHoverWindowPreviewForTile:(DKTile *)tile;
- (void)presentCalendarPeekForTile:(DKTile *)tile;
- (void)presentWeatherPeekForTile:(nullable DKTile *)tile;
- (BOOL)moveWidgetPillWithKey:(NSString *)pillKey toDockIndex:(NSInteger)dockIndex;
- (NSRect)dockInteractiveScreenRect;
- (void)syncDockWindowMouseCaptureForScreenPoint:(NSPoint)screenPt;
- (NSTimeInterval)menuPopupInterval;
- (BOOL)hasPendingLongPressMenuTimer;

// Dock.app 1:1 Spring-Loading (com.apple.springing.*), Trash->Eject, & Keyboard Focus (Control+F3)
@property (nonatomic, readonly, getter=isKeyboardFocusActive) BOOL keyboardFocusActive;
@property (nonatomic, readonly, getter=isTrashShowingEject) BOOL trashShowingEject;
@property (nonatomic, readonly) BOOL springingEnabled;
@property (nonatomic, readonly) NSTimeInterval springingDelay;
- (void)focusDockWithKeyboard;
- (void)clearKeyboardFocus;
- (BOOL)handleKeyboardEvent:(NSEvent *)event;

// System sleep / wake / lock-screen recovery & responsive multi-pill layout compression (unit-testable)
@property (nonatomic, readonly, getter=isSystemAsleepOrLocked) BOOL systemAsleepOrLocked;
- (void)handleSystemWillSleep:(nullable NSNotification *)note;
- (void)handleSystemDidWake:(nullable NSNotification *)note;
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

@end

NS_ASSUME_NONNULL_END
