#import "DKDockBarController.h"
#import "DKGeometry.h"
#import "DKGenieOverlayController.h"
#import "DKAnimatedProperty.h"
#import "DKTrashMonitor.h"
#import "DKIconAppearanceMonitor.h"
#import "DKDockThemeScene.h"
#import <QuartzCore/QuartzCore.h>
#import <dlfcn.h>
#import <objc/message.h>
#import <math.h>

NS_ASSUME_NONNULL_BEGIN

extern void DKShowPoofAtScreenPoint(NSPoint screenPt);

#pragma mark - Interactive Dock Host View

@class DKDockHostView;

@protocol DKDockHostViewDelegate <NSObject>
- (void)dockViewMouseMovedAtScreenPoint:(NSPoint)screenPt;
- (void)dockViewMouseExited;
- (void)dockViewMouseDown:(NSEvent *)event;
- (void)dockViewMouseDragged:(NSEvent *)event;
- (void)dockViewMouseUp:(NSEvent *)event;
- (void)dockViewRightMouseDown:(NSEvent *)event;
- (void)dockViewScrollWheel:(NSEvent *)event;
- (NSDragOperation)dockViewDraggingUpdated:(id<NSDraggingInfo>)sender;
- (void)dockViewDraggingExited:(id<NSDraggingInfo>)sender;
- (BOOL)dockViewPerformDragOperation:(id<NSDraggingInfo>)sender;
- (NSArray *)dockViewAccessibilityChildren;
- (nullable id)dockViewAccessibilityFocusedElement;
- (BOOL)dockViewHandleKeyDown:(NSEvent *)event;
@end

@interface DKDockReflectionLayer : CALayer
// Returns YES only while the reflection is moving.
- (BOOL)advanceInFloor:(CGRect)floor
          cornerRadius:(CGFloat)radius
            anchorRect:(CGRect)anchor
           orientation:(DKOrientation)orientation
               pressed:(BOOL)pressed
                  dark:(BOOL)dark
                 scale:(CGFloat)scale
                 delta:(double)dt;
@end

// Dedicated NSView sitting strictly ABOVE DKGlassFloorView in AppKit's view z-order
// so NSGlassEffectView's CABackdropLayer NEVER samples or refracts the Dock icons.
@interface DKTilesOverlayView : NSView
@end

@interface DKDockHostView : NSView <NSDraggingDestination>
@property (nonatomic, weak, nullable) id<DKDockHostViewDelegate> delegate;
@property (nonatomic, strong) DKTilesOverlayView *tilesOverlayView;
@property (nonatomic, readonly) CALayer *tilesContainerLayer;
@property (nonatomic, weak, nullable) NSView *floorHitView;
@property (nonatomic, assign) NSRect interactiveHitRect;
@property (nonatomic, assign) NSRect bezelHUDHitRect;
@end

@protocol DKStandaloneBezelContentViewDelegate <NSObject>
- (void)standaloneBezelMouseMovedAtLocalPoint:(NSPoint)localPt screenPoint:(NSPoint)screenPt;
- (void)standaloneBezelMouseExited;
- (void)standaloneBezelMouseDown:(NSEvent *)event;
- (void)standaloneBezelMouseDragged:(NSEvent *)event;
- (void)standaloneBezelMouseUp:(NSEvent *)event;
@end

@interface DKStandaloneBezelContentView : NSView
@property (nonatomic, weak, nullable) id<DKStandaloneBezelContentViewDelegate> delegate;
@end


#pragma mark - DKDockBarController

typedef NS_ENUM(NSInteger, DKDraggedWidgetPill) {
    DKDraggedWidgetPillNone       = 0,
    DKDraggedWidgetPillMiniPlayer = 1,
    DKDraggedWidgetPillWeather    = 2,
    DKDraggedWidgetPillCalendar   = 3,
    DKDraggedWidgetPillMessages   = 4,
};

@interface DKDockBarController ()
@property (nonatomic, strong, readwrite) DKDockModel *model;
@property (nonatomic, strong, readwrite) DKActions *actions;
@property (nonatomic, strong, readwrite) DKStackController *stackController;
@property (nonatomic, strong, readwrite) DKAppGroupController *appGroupController;
@property (nonatomic, strong, readwrite) DKWindowPreviewController *windowPreviewController;
@property (nonatomic, strong, readwrite) DKCalendarPeekController *calendarPeekController;
@property (nonatomic, strong, readwrite) DKWeatherMonitor *weatherMonitor;
@property (nonatomic, strong, readwrite) DKWeatherPeekController *weatherPeekController;
@property (nonatomic, strong, readwrite) DKDropShelfController *dropShelfController;
@property (nonatomic, strong, readwrite) DKSystemObserver *systemObserver;
@property (nonatomic, strong, readwrite) DKNowPlayingMonitor *nowPlayingMonitor;
@property (nonatomic, strong, readwrite) DKMiniPlayerLayer *miniPlayerLayer;
@property (nonatomic, strong, readwrite) DKMessagesMonitor *messagesMonitor;
@property (nonatomic, strong, readwrite) DKMessagesPillLayer *messagesPillLayer;
@property (nonatomic, strong, readwrite) DKCalendarPillLayer *calendarPillLayer;
@property (nonatomic, strong, readwrite) DKWeatherPillLayer *weatherPillLayer;
@property (nonatomic, strong, readwrite) DKSystemHUDMonitor *systemHUDMonitor;
@property (nonatomic, strong, readwrite) DKBezelHUDLayer *bezelHUDLayer;
@property (nonatomic, strong, readwrite) DKWindowMinimizeManager *windowMinimizeManager;
@property (nonatomic, strong, readwrite) DKStockDockSuppressor *stockDockSuppressor;
@property (nonatomic, strong, readwrite) DKZAppsController *zappsController;
@property (nonatomic, strong, readwrite) NSPanel *dockWindow;
@property (nonatomic, strong) DKDockHostView *hostView;
@property (nonatomic, strong, readwrite) DKGlassFloorView *floorView;
@property (nonatomic, strong) DKTilesOverlayView *widgetGlassHostView;
@property (nonatomic, strong, nullable) DKGlassFloorView *messagesGlassView;
@property (nonatomic, strong, nullable) DKGlassFloorView *calendarGlassView;
@property (nonatomic, strong, nullable) DKGlassFloorView *weatherGlassView;
@property (nonatomic, strong, nullable) DKGlassFloorView *miniPlayerGlassView;
@property (nonatomic, strong) NSMutableDictionary<NSString *, DKGlassFloorView *> *appGroupGlassViews;
@property (nonatomic, strong) NSMutableDictionary<NSString *, DKGlassFloorView *> *iconGlassViews;
@property (nonatomic, assign, readwrite) BOOL systemAsleepOrLocked;
@property (nonatomic, assign) BOOL wakeRecoveryQueued;
@property (nonatomic, strong, nullable) NSNotificationCenter *slsSleepCenter;
@property (nonatomic, copy, nullable) NSString *slsLockNotifName;
@property (nonatomic, copy, nullable) NSString *slsUnlockNotifName;
@property (nonatomic, strong) DKLabelWindow *labelWindow;
@property (nonatomic, strong, nullable) DKDockReflectionLayer *reflectionLayer;

// Inline Mini Player spring reveal/collapse & interaction state
@property (nonatomic, assign) double miniPlayerSpringPos;
@property (nonatomic, assign) double miniPlayerSpringVel;
@property (nonatomic, assign) double miniPlayerTarget;
@property (nonatomic, assign) double lastFrameTimeSec;
@property (nonatomic, strong, nullable) NSTimer *miniPlayerVisualTimer;
@property (nonatomic, assign) double lastMiniPlayerVisualTickSec;
@property (nonatomic, assign) BOOL miniPlayerVisualTimerHighRate;
@property (nonatomic, assign, readwrite) CGRect miniPlayerCurrentFrame;
@property (nonatomic, assign) BOOL pointerInsideMiniPlayer;
@property (nonatomic, assign) BOOL lastMiniPlayerWasPlaying;
@property (nonatomic, copy, nullable) NSString *lastMiniPlayerBundleID;
@property (nonatomic, assign) pid_t lastMiniPlayerPID;
@property (nonatomic, assign) BOOL lastMiniPlayerSourceObservedRunning;
@property (nonatomic, assign) DKMiniPlayerHitRegion miniPlayerPressedRegion;
@property (nonatomic, strong, nullable) NSTimer *miniPlayerHideTimer;

// Inline Messages unread avatars pill spring reveal/collapse & interaction state
@property (nonatomic, assign) double messagesPillSpringPos;
@property (nonatomic, assign) double messagesPillSpringVel;
@property (nonatomic, assign) double messagesPillTarget;
@property (nonatomic, assign, readwrite) CGRect messagesPillCurrentFrame;
@property (nonatomic, assign) BOOL pointerInsideMessagesPill;
@property (nonatomic, assign) NSInteger hoveredMessagesAvatarIndex;
@property (nonatomic, assign) NSInteger pressedMessagesAvatarIndex;
@property (nonatomic, assign) NSUInteger lastMessagesDisplayedCount;

// Inline Calendar capsule spring reveal/collapse & interaction state
@property (nonatomic, assign) double calendarPillSpringPos;
@property (nonatomic, assign) double calendarPillSpringVel;
@property (nonatomic, assign) double calendarPillTarget;
@property (nonatomic, assign, readwrite) CGRect calendarPillCurrentFrame;
@property (nonatomic, assign) BOOL pointerInsideCalendarPill;
@property (nonatomic, assign) BOOL calendarPillPressed;

// Inline Weather capsule spring reveal/collapse & interaction state
@property (nonatomic, assign) double weatherPillSpringPos;
@property (nonatomic, assign) double weatherPillSpringVel;
@property (nonatomic, assign) double weatherPillTarget;
@property (nonatomic, assign, readwrite) CGRect weatherPillCurrentFrame;
@property (nonatomic, assign) BOOL pointerInsideWeatherPill;
@property (nonatomic, assign) BOOL weatherPillPressed;

// Dock-anchored Liquid Glass Bezel HUD (2-Layer Priority Scheduler:
// Layer 1 transient hardware/system events + Layer 2 persistent Live Activities)
@property (nonatomic, assign) double bezelHUDSpringPos;
@property (nonatomic, assign) double bezelHUDSpringVel;
@property (nonatomic, assign) double bezelHUDTarget;
@property (nonatomic, assign, readwrite) CGRect bezelHUDCurrentFrame;
@property (nonatomic, strong, nullable) NSTimer *bezelHUDDismissTimer;
@property (nonatomic, assign) BOOL pointerInsideBezelHUD;
@property (nonatomic, assign) BOOL scrubbingBezelHUD;
@property (nonatomic, strong, nullable) DKSystemHUDEvent *activeLiveMicEvent;
@property (nonatomic, strong, nullable) DKSystemHUDEvent *activeLiveDownloadEvent;
@property (nonatomic, strong) NSMutableDictionary<NSString *, DKSystemHUDEvent *> *activeCustomNotchActivities;
@property (nonatomic, strong) NSMutableArray<NSString *> *activeCustomNotchOrder;
@property (nonatomic, assign) BOOL showingTransientBezelEvent;
@property (nonatomic, assign, readwrite, getter=isPrivacyShieldActive) BOOL privacyShieldActive;
@property (nonatomic, strong, nullable) NSTimer *privacyShieldPollTimer;
@property (nonatomic, strong, nullable) NSPanel *bezelStandaloneWindow;
@property (nonatomic, strong, nullable) DKStandaloneBezelContentView *bezelStandaloneContentView;
@property (nonatomic, strong, nullable) DKGlassFloorView *bezelStandaloneGlassView;
@property (nonatomic, strong, nullable) DKBezelHUDLayer *bezelStandaloneHUDLayer;
@property (nonatomic, assign) CGRect bezelStandaloneHUDLocalFrame;
@property (nonatomic, assign) BOOL pointerInsideStandaloneBezelHUD;
@property (nonatomic, assign) BOOL scrubbingStandaloneBezelHUD;
@property (nonatomic, assign) double bezelLiveActivityAmbientStartSec;
@property (nonatomic, assign) CGFloat bezelFullscreenCompactAmount;
@property (nonatomic, strong, nullable) NSTimer *bezelFullscreenCompactTimer;
@property (nonatomic, assign) NSRect lastLocalDockBaseFloorRect;
@property (nonatomic, assign) BOOL messagesPillBodyPressed;
@property (nonatomic, assign) DKDraggedWidgetPill draggedWidgetPill;
@property (nonatomic, assign) BOOL draggingWidgetAttachedTile;
@property (nonatomic, assign) NSUInteger lastMPInsertIdx;
@property (nonatomic, assign) NSUInteger lastCalStandaloneInsertIdx;
@property (nonatomic, assign) NSUInteger lastWeatherStandaloneInsertIdx;
@property (nonatomic, assign) NSUInteger lastMsgStandaloneInsertIdx;
@property (nonatomic, assign) float lastMPUnits;
@property (nonatomic, assign) float lastCalUnits;
@property (nonatomic, assign) float lastWeatherUnits;
@property (nonatomic, assign) float lastMsgUnits;
@property (nonatomic, strong, nullable) NSMutableData *lastSteadyTileCenters; // CGFloat per tile, only during a drag
@property (nonatomic, assign) BOOL lastSteadyPrimaryIncreasing;

// Live system observer snapshots (badges + progress + modal/attention bounce PIDs)
@property (nonatomic, copy) NSDictionary<NSString *, NSString *> *liveBadgesByBundleID;
@property (nonatomic, copy) NSDictionary<NSString *, NSString *> *liveBadgesByTitle;
@property (nonatomic, copy) NSDictionary<NSString *, NSNumber *> *liveProgressByBundleID;
@property (nonatomic, copy) NSDictionary<NSString *, NSNumber *> *liveProgressByTitle;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *folderProgressByPath;
@property (nonatomic, strong) NSMutableDictionary<NSString *, id> *folderProgressTrackers;
@property (nonatomic, copy) NSSet<NSString *> *liveAttentionBundleIDs;
@property (nonatomic, copy) NSSet<NSNumber *> *liveAttentionPIDs;
@property (nonatomic, copy) NSSet<NSNumber *> *liveUnresponsivePIDs;
@property (nonatomic, copy) NSSet<NSString *> *liveUnresponsiveBundleIDs;
@property (nonatomic, strong, nullable) NSScreen *preferredScreen;
@property (nonatomic, weak, nullable) NSScreen *roamCandidateScreen;
@property (nonatomic, strong, nullable) NSTimer *roamDwellTimer;
@property (nonatomic, weak, nullable) NSScreen *displayLinkScreen;

// Exact Apple DockBar animated state
@property (nonatomic, assign) DKFloatAnim fishAnim;      // 0..1 fisheye strength
@property (nonatomic, assign) DKFloatAnim autoHideAnim;  // 0 visible .. 1 hidden
@property (nonatomic, assign) DKLayoutResult lastLayout;
@property (nonatomic, assign) BOOL pointerInsideDock;
@property (nonatomic, assign) BOOL handlingMouseMove;
@property (nonatomic, assign) NSPoint lastScreenMouse;
@property (nonatomic, assign) NSPoint frozenMouseScreenPt;
@property (nonatomic, assign) BOOL contextMenuOpen;
@property (nonatomic, assign) BOOL twoFingerTouchActive;
@property (nonatomic, assign) BOOL stackOpenFreeze;
@property (nonatomic, assign) BOOL appGroupOpenFreeze;
@property (nonatomic, weak, nullable) DKTile *menuTile;
@property (nonatomic, strong, nullable) NSTimer *twoFingerSafetyTimer;
@property (nonatomic, weak, nullable) DKTile *hoveredTile;
@property (nonatomic, weak, nullable) DKTile *pressedTile;
@property (nonatomic, assign) NSPoint mouseDownScreenPt;
@property (nonatomic, strong, nullable) NSEvent *mouseDownEvent;
@property (nonatomic, strong, nullable) NSTimer *longPressMenuTimer;
@property (nonatomic, assign) BOOL longPressMenuOpened;

// Drag-reorder / drag-to-group / drag-remove / separator resize state
@property (nonatomic, strong, nullable) DKTile *draggedTile;
@property (nonatomic, strong, nullable) NSPanel *tileDragWindow;
@property (nonatomic, strong, nullable) NSView *tileDragBadgeView;
@property (nonatomic, strong, nullable) NSTextField *tileDragBadgeLabel;
@property (nonatomic, assign) CGFloat tileDragIconSize;
@property (nonatomic, strong, nullable) id dragFlagsMonitor;
@property (nonatomic, weak, nullable) DKTile *pendingMergeCandidate;
@property (nonatomic, weak, nullable) DKTile *mergeTargetTile;
@property (nonatomic, strong, nullable) NSTimer *mergeDwellTimer;
@property (nonatomic, assign) BOOL draggingSeparatorResize;
@property (nonatomic, assign) float resizeStartTileSize;
@property (nonatomic, assign) NSPoint lastDragScreenPt;
@property (nonatomic, assign) double lastDragTimestampSec;
@property (nonatomic, assign) CGFloat smoothedDragSpeed;

// External drag-to-pin live gap preview & drop-target highlight state
@property (nonatomic, assign) BOOL externalDragGapActive;
@property (nonatomic, assign) NSUInteger externalDragGapIndex;
@property (nonatomic, assign) double externalDragGapSpringPos;
@property (nonatomic, assign) double externalDragGapSpringVel;
@property (nonatomic, assign) double externalDragGapTarget;
@property (nonatomic, weak, nullable) DKTile *externalDragHighlightTile;
@property (nonatomic, assign) BOOL externalDragOverTrash;
@property (nonatomic, assign) BOOL internalDragOverTrash;

// Trackpad/mouse scroll-to-open gesture state (App Exposé / Stack / App Group)
@property (nonatomic, assign) CGFloat scrollToOpenAccumDelta;
@property (nonatomic, assign) BOOL scrollToOpenTriggered;
@property (nonatomic, assign) double scrollToOpenLastTriggerSec;

// Autohide delay, hover dwell/dismiss & global mouse tracking
@property (nonatomic, strong, nullable) NSTimer *autoShowDelayTimer;
@property (nonatomic, strong, nullable) NSTimer *autoHideGraceTimer;
@property (nonatomic, strong, nullable) NSTimer *hoverPreviewDwellTimer;
@property (nonatomic, strong, nullable) NSTimer *hoverPreviewDismissTimer;
@property (nonatomic, strong, nullable) NSTimer *stackHoverDwellTimer;
@property (nonatomic, strong, nullable) NSTimer *stackHoverDismissTimer;
@property (nonatomic, strong, nullable) NSTimer *calendarPeekDwellTimer;
@property (nonatomic, strong, nullable) NSTimer *calendarPeekDismissTimer;
@property (nonatomic, strong, nullable) NSTimer *weatherPeekDwellTimer;
@property (nonatomic, strong, nullable) NSTimer *weatherPeekDismissTimer;
@property (nonatomic, strong, nullable) id globalMouseMonitor;
@property (nonatomic, strong, nullable) id localMouseMonitor;
@property (nonatomic, assign) BOOL autoHideRevealed;
@property (nonatomic, assign) BOOL fullscreenActive;
@property (nonatomic, strong, nullable) NSMutableDictionary<NSNumber *, NSDictionary *> *fullscreenAXCache;
@property (nonatomic, strong, nullable) NSTimer *fullscreenPollTimer;
@property (nonatomic, assign) BOOL previewOpenFreeze;
@property (nonatomic, assign) BOOL calendarPeekOpenFreeze;
@property (nonatomic, assign) BOOL weatherPeekOpenFreeze;

// Spring-loading (Dock.app DragController + DRAGTimerInfo + SystemSpringingPreferencesMonitor)
@property (nonatomic, assign, readwrite) BOOL springingEnabled;
@property (nonatomic, assign, readwrite) NSTimeInterval springingDelay;
@property (nonatomic, weak, nullable) DKTile *springTargetTile;
@property (nonatomic, weak, nullable) DKTile *springCompletedTile;
@property (nonatomic, assign) NSPoint springEnteredScreenPt;
@property (nonatomic, strong, nullable) NSTimer *springHoverTimer;
@property (nonatomic, strong, nullable) NSTimer *springBlinkTimer;
@property (nonatomic, assign) NSUInteger springBlinkStep;
@property (nonatomic, assign, readwrite, getter=isTrashShowingEject) BOOL trashShowingEject;

// Keyboard Focus & VoiceOver AX (Dock.app DockKeyFocusController + DockBarKeyboardEventHandler)
@property (nonatomic, assign, readwrite, getter=isKeyboardFocusActive) BOOL keyboardFocusActive;
@property (nonatomic, assign) BOOL dontAcceptMouseEnterExit;
@property (nonatomic, weak, nullable) DKTile *focusedTile;
@property (nonatomic, assign) NSPoint pointerAtKeyboardFocus;
@property (nonatomic, copy, nullable) NSString *typeAhead;
@property (nonatomic, assign) NSTimeInterval lastTypeTime;
@property (nonatomic, strong, nullable) CALayer *keyboardFocusRingLayer;
@property (nonatomic, strong, nullable) id globalKeyMonitor;
@property (nonatomic, strong, nullable) id localKeyMonitor;
@property (nonatomic, strong) NSMutableDictionary<NSString *, id> *axElementCache;

// CADisplayLink frame-synchronized animation pump (mirrors DockAnimationThread)
@property (nonatomic, strong, nullable) CADisplayLink *displayLink;
@property (nonatomic, assign) uint64_t completedDisplayTicks;
@property (nonatomic, assign) BOOL framePending;
- (DKFloatAnim *)fishAnimPtr;
- (DKFloatAnim *)autoHideAnimPtr;

// Internal methods implemented in DKDockBarController.m
- (void)createDockWindow;
- (void)setupDisplayLink;
- (void)retargetDisplayLinkForScreen:(nullable NSScreen *)screen;
- (void)dockWindowDidChangeScreen:(nullable NSNotification *)note;
- (void)wakeupAnimationLoop;
- (void)sleepAnimationLoopIfIdle;
- (void)stopMiniPlayerVisualTimer;
- (void)syncMiniPlayerVisualTimer;
- (nullable NSScreen *)screenAtPoint:(NSPoint)screenPt;
- (NSScreen *)targetScreen;
- (BOOL)isDarkAppearance;
- (void)start;
- (void)stop;
- (void)handleSystemWillSleep:(nullable NSNotification *)note;
- (void)handleSystemDidWake:(nullable NSNotification *)note;
- (void)screenOrAppearanceChanged:(nullable NSNotification *)note;
- (void)syncTileSublayers;
- (CGFloat)miniPlayerRevealProgress;
- (CGFloat)messagesPillRevealProgress;
- (BOOL)isMagnificationFrozen;
- (float)currentFishStrength;
- (float)currentFishCenter;
- (void)freezeFisheyeInPlaceAtScreenPoint:(NSPoint)screenPt;
- (void)beginContextMenuFreezeForTile:(nullable DKTile *)tile atScreenPoint:(NSPoint)screenPt;
- (void)endContextMenuFreeze;
- (void)reconcilePointerAtScreenPoint:(NSPoint)screenPt;
- (NSRect)dockInteractiveScreenRect;
- (BOOL)shouldDockWindowCaptureMouseAtScreenPoint:(NSPoint)screenPt;
- (void)syncDockWindowMouseCaptureForScreenPoint:(NSPoint)screenPt;
- (void)syncDockWindowMouseCaptureForScreenPoint:(NSPoint)screenPt hitRect:(NSRect)hitRect;
- (void)menuDidClose:(NSMenu *)menu;
- (void)startFishing;
- (void)stopFishing;
- (BOOL)effectiveAutoHideEnabled;
- (BOOL)detectFullscreenWindowOnScreen:(NSScreen *)screen;
- (void)spaceOrAppChangedForFullscreen:(nullable NSNotification *)note;
- (void)refreshFullscreenState;
- (void)startAutoShow;
- (void)startAutoHide;
- (void)setAutoHideEnabled:(BOOL)enabled;
- (void)toggleAutoHide;
- (void)scheduleAutoHideIfNeeded;
- (CGFloat)calendarPillRevealProgress;
- (CGFloat)weatherPillRevealProgress;
- (CGFloat)bezelHUDRevealProgress;
- (NSRect)bezelHUDScreenRect;
@end

// Mirrors Dock.app's AXDockItem subclasses (AXApplicationDockItem, AXFolderDockItem,
// AXTrashDockItem, AXMinimizedWindowDockItem, AXSeparatorDockItem) with AXPress / AXShowMenu.
@interface DKTileAccessibilityElement : NSAccessibilityElement
@property (nonatomic, weak, nullable) DKTile *tile;
@property (nonatomic, weak, nullable) DKDockBarController *controller;
- (instancetype)initWithTile:(DKTile *)tile controller:(DKDockBarController *)controller;
@end


@interface DKFolderProgressTracker : NSObject
@property (nonatomic, copy, readonly) NSString *folderPath;
@property (nonatomic, strong, nullable) id subscriber;
@property (nonatomic, strong) NSMutableSet<NSProgress *> *activeProgresses;
@property (nonatomic, copy, nullable) void (^onChange)(NSString *path, float progress);
@property (nonatomic, assign) BOOL stopped;
- (instancetype)initWithFolderPath:(NSString *)folderPath
                          onChange:(void (^)(NSString *path, float progress))onChange;
- (void)stop;
@end


@interface DKDockBarController (WidgetsInternal)
- (void)setMessagesPillVisible:(BOOL)visible;
- (void)messagesMonitor:(DKMessagesMonitor *)monitor
 didUpdateUnreadThreads:(NSArray<DKUnreadMessageThread *> *)threads;
- (void)setMiniPlayerVisible:(BOOL)visible;
- (BOOL)isLastMiniPlayerSourceRunningNow;
- (void)scheduleMiniPlayerHideAfterDelay:(NSTimeInterval)delay;
- (void)nowPlayingMonitor:(DKNowPlayingMonitor *)monitor
        didUpdateSnapshot:(nullable DKNowPlayingSnapshot *)snapshot
             trackChanged:(BOOL)trackChanged
                direction:(NSInteger)direction;
- (void)miniPlayerMenuPlayPause:(id)sender;
- (void)miniPlayerMenuNext:(id)sender;
- (void)miniPlayerMenuPrev:(id)sender;
- (void)miniPlayerMenuOpenApp:(id)sender;
- (void)miniPlayerMenuHide:(id)sender;
- (NSMenu *)contextMenuForMiniPlayer;
- (void)cancelHoverOverlayTimers;
- (BOOL)isCalendarTile:(nullable DKTile *)tile;
- (void)setCalendarPillVisible:(BOOL)visible;
- (void)syncCalendarWidgetState;
- (void)presentCalendarPeekForTile:(DKTile *)tile;
- (void)presentCalendarPeekAtScreenRect:(NSRect)anchorRect tile:(nullable DKTile *)tile;
- (void)scheduleCalendarPeekForTile:(DKTile *)tile;
- (void)scheduleCalendarPeekDismiss;
- (BOOL)isWeatherTile:(nullable DKTile *)tile;
- (void)setWeatherPillVisible:(BOOL)visible;
- (void)syncWeatherWidgetState;
- (void)weatherMonitor:(DKWeatherMonitor *)monitor didUpdateSnapshot:(nullable DKWeatherSnapshot *)snapshot;
- (void)presentWeatherPeekAtScreenRect:(NSRect)anchorRect tile:(nullable DKTile *)tile;
- (void)presentWeatherPeekForTile:(nullable DKTile *)tile;
- (void)scheduleWeatherPeekForTile:(DKTile *)tile;
- (void)scheduleWeatherPeekDismiss;
- (void)presentHoverWindowPreviewForTile:(DKTile *)tile;
- (void)scheduleHoverPreviewForTile:(DKTile *)tile;
- (void)scheduleHoverPreviewDismiss;
- (void)scheduleHoverStackForTile:(DKTile *)tile;
- (void)scheduleHoverStackDismiss;
- (void)syncBezelHUDMonitorState;
- (void)setBezelHUDVisible:(BOOL)visible;
- (void)scheduleBezelHUDDismissAfterDelay:(NSTimeInterval)delay;
- (nullable DKSystemHUDEvent *)highestPriorityLiveBezelEvent;
- (void)reconcileLiveBezelActivityAfterTransient;
- (void)updateStandaloneBezelHUDWithProgress:(CGFloat)progress
                                      screen:(NSScreen *)screen
                              darkAppearance:(BOOL)darkAppearance
                                       scale:(CGFloat)scale
                                    useFused:(BOOL)useFused
                     dockBaseFloorScreenRect:(NSRect)dockBaseFloorScreenRect;
- (void)hideStandaloneBezelHUDWindow;
- (void)scheduleFullscreenBezelCompactionTimerIfNeeded;
- (void)systemHUDMonitor:(DKSystemHUDMonitor *)monitor didReceiveEvent:(DKSystemHUDEvent *)event;
- (BOOL)isPointAtAutohideTriggerEdge:(NSPoint)screenPt screen:(NSScreen *)screen;
- (void)handleGlobalMouseMoved:(NSPoint)screenPt;
@end

@interface DKDockBarController (LayoutInternal)
- (void)onDisplayLinkTick:(CADisplayLink *)link;
- (void)relayoutImmediate;
- (void)renderFrameAtMs:(double)nowMs;
- (nullable DKTile *)tileAtLocalPoint:(NSPoint)localPt;
- (BOOL)isLocalPointInFloor:(NSPoint)localPt;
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
                                  preferredCalScale:(float)preferredCalScale
                              preferredWeatherScale:(float)preferredWeatherScale
                                         outMPScale:(float *)outMPScale
                                        outMsgScale:(float *)outMsgScale
                                        outCalScale:(float *)outCalScale
                                    outWeatherScale:(float * _Nullable)outWeatherScale;
@end

@interface DKDockBarController (InteractionInternal) <DKDockHostViewDelegate, DKStandaloneBezelContentViewDelegate>
- (void)dockViewMouseMovedAtScreenPoint:(NSPoint)screenPt;
- (void)dockViewMouseExited;
- (NSTimeInterval)menuPopupInterval;
- (BOOL)hasPendingLongPressMenuTimer;
- (void)cancelLongPressMenuTimer;
- (void)presentContextMenuForTile:(nullable DKTile *)hit
                     inMiniPlayer:(BOOL)inMiniPlayer
                    atScreenPoint:(NSPoint)screenPt
                         localPt:(NSPoint)localPt
                    fallbackEvent:(nullable NSEvent *)event;
- (void)presentContextMenuForTile:(nullable DKTile *)hit
                     inMiniPlayer:(BOOL)inMiniPlayer
                    atScreenPoint:(NSPoint)screenPt
                         localPt:(NSPoint)localPt
                    fallbackEvent:(nullable NSEvent *)event
       includeHiddenNativeActions:(BOOL)includeHidden;
- (void)dockViewMouseDown:(NSEvent *)event;
- (void)clearDragMergeCandidate;
- (BOOL)isTileHostingExpandedWidgetPill:(nullable DKTile *)tile;
- (BOOL)isLocalPointInTrashDropZone:(NSPoint)localPt;
- (void)setTrashDropTargetActive:(BOOL)active isInternalDrag:(BOOL)isInternalDrag commandHeld:(BOOL)commandHeld;
- (nullable DKTile *)mergeCandidateForDraggedTile:(DKTile *)dragged atLocalPoint:(NSPoint)localPt;
- (void)showTileDragWindowWithImage:(nullable NSImage *)image iconSize:(CGFloat)iconSize atScreenPoint:(NSPoint)screenPt;
- (void)moveTileDragWindowToScreenPoint:(NSPoint)screenPt;
- (void)updateTileDragActionBadgeTitle:(nullable NSString *)title;
- (void)updateDraggedTileBadgeAtScreenPoint:(NSPoint)screenPt modifierFlags:(NSEventModifierFlags)mods;
- (void)teardownTileDragWindow;
- (BOOL)beginDragOutOfAppRecord:(DKTileRecord *)record
                  fromGroupTile:(DKTile *)sourceGroup
                        atIndex:(NSUInteger)index
                  atScreenPoint:(NSPoint)startScreenPt;
- (void)beginDraggingTile:(DKTile *)tile atScreenPoint:(NSPoint)screenPt;
- (NSString *)prefKeyForWidgetPill:(DKDraggedWidgetPill)pill;
- (BOOL)moveWidgetPillWithKey:(NSString *)pillKey toDockIndex:(NSInteger)dockIndex;
- (void)showWidgetPillDragWindowForPill:(DKDraggedWidgetPill)pill atScreenPoint:(NSPoint)screenPt;
- (void)beginDraggingWidgetPill:(DKDraggedWidgetPill)pill atScreenPoint:(NSPoint)screenPt;
- (void)updateDraggedWidgetPillAtScreenPoint:(NSPoint)screenPt;
- (void)dockViewMouseDragged:(NSEvent *)event;
- (void)dockViewMouseUp:(NSEvent *)event;
- (void)presentMenu:(NSMenu *)menu relativeToAnchorRect:(NSRect)anchorRect fallbackEvent:(NSEvent *)event;
- (void)dockViewRightMouseDown:(NSEvent *)event;
- (void)dockViewScrollWheel:(NSEvent *)event;
- (void)setExternalDragHighlightTileInternal:(nullable DKTile *)tile;
- (void)setExternalDragGapOpen:(BOOL)open atIndex:(NSUInteger)index;
- (void)clearExternalDragVisualState;
- (NSArray<NSURL *> *)fileURLsFromDraggingInfo:(id<NSDraggingInfo>)sender;
- (nullable NSURL *)webURLFromDraggingInfo:(id<NSDraggingInfo>)sender outTitle:(NSString * _Nullable * _Nullable)outTitle;
- (NSUInteger)externalPinIndexForLocalPoint:(NSPoint)localPt inAppsSection:(BOOL)inApps;
- (nullable DKTile *)dropTargetTileForFileURLs:(NSArray<NSURL *> *)urls
                                  atLocalPoint:(NSPoint)localPt
                                 allAppBundles:(BOOL)allApps
                                    allVolumes:(BOOL)allVolumes;
- (NSDragOperation)dockViewDraggingUpdated:(id<NSDraggingInfo>)sender;
- (void)dockViewDraggingExited:(id<NSDraggingInfo>)sender;
- (BOOL)dockViewPerformDragOperation:(id<NSDraggingInfo>)sender;
- (NSArray *)dockViewAccessibilityChildren;
- (nullable id)dockViewAccessibilityFocusedElement;
- (BOOL)dockViewHandleKeyDown:(NSEvent *)event;
@end

@interface DKDockBarController (SystemDelegatesInternal)
- (void)dockModelDidChangeTiles:(DKDockModel *)model animate:(BOOL)animate;
- (void)dockModel:(DKDockModel *)model tileDidStartLaunching:(DKTile *)tile;
- (void)dockModel:(DKDockModel *)model tileDidFinishLaunching:(DKTile *)tile;
- (void)dockModelDidUpdateIcons:(DKDockModel *)model;
- (void)dockModel:(DKDockModel *)model folderTileDidReceiveNewFiles:(DKTile *)tile;
- (void)dockModel:(DKDockModel *)model applicationDidBecomeBackgroundWithPID:(pid_t)pid;
- (void)actions:(DKActions *)actions didRequestBounceForTile:(DKTile *)tile;
- (void)actions:(DKActions *)actions didRequestStopBounceForTile:(DKTile *)tile;
- (nullable NSString *)resolvedBadgeForBundleID:(nullable NSString *)bundleID
                                          label:(nullable NSString *)label;
- (void)applyLiveBadgesAndLayout:(BOOL)shouldLayout;
- (void)applyLiveAttention;
- (void)stopAllFolderProgressSubscribers;
- (void)syncFolderProgressSubscribers;
- (void)applyLiveProgressAndLayout:(BOOL)shouldLayout;
- (void)systemObserver:(DKSystemObserver *)observer
    didUpdateProgressByBundleID:(NSDictionary<NSString *, NSNumber *> *)progressByBundleID
                        byTitle:(NSDictionary<NSString *, NSNumber *> *)progressByTitle;
- (void)systemObserver:(DKSystemObserver *)observer
    didUpdateBadgesByBundleID:(NSDictionary<NSString *, NSString *> *)badgesByBundleID
                      byTitle:(NSDictionary<NSString *, NSString *> *)badgesByTitle;
- (void)applyLiveUnresponsive;
- (void)systemObserver:(DKSystemObserver *)observer
    didUpdateAttentionBundleIDs:(NSSet<NSString *> *)attentionBundleIDs
                 attentionPIDs:(NSSet<NSNumber *> *)attentionPIDs;
- (void)systemObserver:(DKSystemObserver *)observer
    didUpdateUnresponsivePIDs:(NSSet<NSNumber *> *)unresponsivePIDs
            bundleIdentifiers:(NSSet<NSString *> *)unresponsiveBundleIDs;
- (void)actions:(DKActions *)actions didRequestReloadMenuWithHiddenActionsForTile:(DKTile *)tile;
- (void)actions:(DKActions *)actions didRequestShowFolderStack:(DKTile *)tile;
- (void)actions:(DKActions *)actions didRequestShowAppGroup:(DKTile *)tile;
- (void)actions:(DKActions *)actions didRequestMinimizeWindowForTile:(DKTile *)tile;
- (BOOL)actions:(DKActions *)actions didRequestRestoreWindowID:(CGWindowID)windowID forPID:(pid_t)pid;
- (NSArray<NSDictionary *> *)actions:(DKActions *)actions minimizedWindowSummariesForPID:(pid_t)pid;
- (BOOL)actions:(DKActions *)actions didRequestRestoreMinimizedWindowForTile:(DKTile *)tile modifierFlags:(NSEventModifierFlags)flags;
- (BOOL)actions:(DKActions *)actions didRequestRestoreHiddenAppForTile:(DKTile *)tile modifierFlags:(NSEventModifierFlags)flags;
- (nullable DKTile *)activeDockAppTileForPID:(pid_t)pid bundleIdentifier:(nullable NSString *)bundleID;
- (BOOL)shouldUseMinimizedWindowTileForEntry:(DKMinimizedWindowEntry *)entry;
- (BOOL)windowMinimizeManager:(DKWindowMinimizeManager *)manager
    minimizesIntoAppTileForEntry:(DKMinimizedWindowEntry *)entry;
- (void)windowMinimizeManager:(DKWindowMinimizeManager *)manager
      didChangeHiddenByMinimize:(BOOL)hiddenByMinimize
                         forPID:(pid_t)pid;
- (void)windowMinimizeManager:(DKWindowMinimizeManager *)manager
    didUpdateAnimationProgress:(float)progress
                   forWindowID:(CGWindowID)windowID;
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
- (CGWindowID)windowMinimizeManagerDockWindowID:(DKWindowMinimizeManager *)manager;
- (CGRect)windowMinimizeManagerDockCoverRectQuartz:(DKWindowMinimizeManager *)manager;
- (DKOrientation)windowMinimizeManagerDockOrientation:(DKWindowMinimizeManager *)manager;
- (DKMinimizeEffect)windowMinimizeManagerEffect:(DKWindowMinimizeManager *)manager;
- (BOOL)windowMinimizeManagerMinimizeToApp:(DKWindowMinimizeManager *)manager;
- (void)actionsDidChangeDockPreferences:(DKActions *)actions;
- (void)actionsDidRequestOpenSettings:(DKActions *)actions;
- (void)actionsDidRequestOpenAppGroupsSettings:(DKActions *)actions;
- (void)actionsDidRequestOpenOnboarding:(DKActions *)actions;
- (void)actionsDidRequestQuitApp:(DKActions *)actions;
- (BOOL)actionsDidRequestToggleZAppsLauncher:(DKActions *)actions;
- (void)actionsWillActivateOtherTile:(DKActions *)actions;
- (void)reloadSpringingPreferences;
- (void)springingPreferencesDidChange:(nullable NSNotification *)note;
- (BOOL)isTileSpringable:(nullable DKTile *)tile;
- (void)cancelSpringLoading;
- (void)updateSpringLoadingForTile:(nullable DKTile *)tile atScreenPoint:(NSPoint)screenPt;
- (void)startSpringBlinkForTile:(DKTile *)tile;
- (void)triggerSpringActionImmediately;
- (void)executeSpringActionForTile:(DKTile *)tile;
- (void)setTrashShowingEjectState:(BOOL)showingEject;
- (NSArray<DKTile *> *)focusableTiles;
- (DKTileAccessibilityElement *)accessibilityElementForTile:(DKTile *)tile;
- (void)ensureKeyboardFocusRingLayer;
- (void)updateKeyboardFocusVisual;
- (void)layoutKeyboardFocusForTile:(DKTile *)tile animate:(BOOL)animate;
- (void)focusDockWithKeyboard;
- (void)clearKeyboardFocus;
- (BOOL)handleKeyboardEvent:(NSEvent *)event;
@end

NS_ASSUME_NONNULL_END
