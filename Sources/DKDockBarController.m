#import "DKDockBarController.h"
#import "DKGeometry.h"
#import "DKGenieOverlayController.h"
#import "DKAnimatedProperty.h"
#import "DKTrashMonitor.h"
#import "DKIconAppearanceMonitor.h"
#import <QuartzCore/QuartzCore.h>
#import <dlfcn.h>
#import <objc/message.h>
#import <math.h>

#pragma mark - Poof Cloud Removal Window

static void DKShowPoofAtScreenPoint(NSPoint screenPt) {
    if (NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) {
        return;
    }
    CGFloat sz = 88.0;
    NSPanel *poof = [[NSPanel alloc] initWithContentRect:NSMakeRect(screenPt.x - sz * 0.5, screenPt.y - sz * 0.5, sz, sz)
                                               styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
                                                 backing:NSBackingStoreBuffered
                                                   defer:NO];
    poof.opaque = NO;
    poof.backgroundColor = NSColor.clearColor;
    poof.ignoresMouseEvents = YES;
    poof.level = kCGDockWindowLevel + 5;

    NSView *v = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, sz, sz)];
    v.wantsLayer = YES;
    poof.contentView = v;

    // 7 puff lobes expanding radially & fading out over 360ms
    for (int i = 0; i < 7; ++i) {
        double ang = (double)i * (2.0 * M_PI / 7.0);
        CALayer *puff = [CALayer layer];
        CGFloat d = (i == 0) ? 30.0 : 22.0;
        puff.bounds = CGRectMake(0, 0, d, d);
        puff.cornerRadius = d * 0.5;
        puff.backgroundColor = [NSColor colorWithWhite:0.94 alpha:0.82].CGColor;
        puff.position = CGPointMake(sz * 0.5, sz * 0.5);
        [v.layer addSublayer:puff];

        CGFloat dist = (i == 0) ? 0.0 : 24.0;
        CGPoint dst = CGPointMake(sz * 0.5 + cos(ang) * dist, sz * 0.5 + sin(ang) * dist);

        CABasicAnimation *pos = [CABasicAnimation animationWithKeyPath:@"position"];
        pos.fromValue = [NSValue valueWithPoint:puff.position];
        pos.toValue = [NSValue valueWithPoint:dst];
        pos.duration = 0.34;
        pos.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];

        CABasicAnimation *sc = [CABasicAnimation animationWithKeyPath:@"transform.scale"];
        sc.fromValue = @0.45;
        sc.toValue = @1.55;
        sc.duration = 0.34;

        CABasicAnimation *op = [CABasicAnimation animationWithKeyPath:@"opacity"];
        op.fromValue = @0.85;
        op.toValue = @0.0;
        op.duration = 0.34;

        CAAnimationGroup *grp = [CAAnimationGroup animation];
        grp.animations = @[pos, sc, op];
        grp.duration = 0.34;
        grp.fillMode = kCAFillModeForwards;
        grp.removedOnCompletion = NO;
        [puff addAnimation:grp forKey:@"poof"];
    }

    [poof orderFrontRegardless];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(380 * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
        [poof orderOut:nil];
    });
}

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

// Dedicated NSView sitting strictly ABOVE DKGlassFloorView in AppKit's view z-order
// so NSGlassEffectView's CABackdropLayer NEVER samples or refracts the Dock icons.
@interface DKTilesOverlayView : NSView
@end

@implementation DKTilesOverlayView
- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        self.wantsLayer = YES;
        self.layer.masksToBounds = NO;
        self.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    }
    return self;
}
- (BOOL)isOpaque { return NO; }
- (nullable NSView *)hitTest:(NSPoint)point { (void)point; return nil; }
@end

@interface DKDockHostView : NSView <NSDraggingDestination>
@property (nonatomic, weak, nullable) id<DKDockHostViewDelegate> delegate;
@property (nonatomic, strong) DKTilesOverlayView *tilesOverlayView;
@property (nonatomic, readonly) CALayer *tilesContainerLayer;
@property (nonatomic, weak, nullable) NSView *floorHitView;
@property (nonatomic, assign) NSRect interactiveHitRect;
@end

@implementation DKDockHostView

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        self.wantsLayer = YES;
        self.layer.masksToBounds = NO;
        _tilesOverlayView = [[DKTilesOverlayView alloc] initWithFrame:self.bounds];
        [self registerForDraggedTypes:@[NSPasteboardTypeFileURL, NSPasteboardTypeURL]];
    }
    return self;
}

- (CALayer *)tilesContainerLayer {
    return self.tilesOverlayView.layer;
}

- (BOOL)isOpaque { return NO; }
- (BOOL)acceptsFirstMouse:(nullable NSEvent *)event { (void)event; return YES; }

- (nullable NSView *)hitTest:(NSPoint)point {
    // Pass clicks through transparent empty area above/around the Dock bar,
    // while covering the full enlarged icon height during magnification/bounce.
    if (!NSIsEmptyRect(self.interactiveHitRect)) {
        if (!NSPointInRect(point, self.interactiveHitRect)) {
            return nil;
        }
    } else if (self.floorHitView) {
        NSRect hitZone = NSInsetRect(self.floorHitView.frame, -12.0, -32.0);
        if (!NSPointInRect(point, hitZone)) {
            return nil;
        }
    }
    return [super hitTest:point];
}

- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    for (NSTrackingArea *ta in self.trackingAreas) {
        [self removeTrackingArea:ta];
    }
    NSTrackingArea *area = [[NSTrackingArea alloc] initWithRect:self.bounds
                                                        options:NSTrackingMouseEnteredAndExited | NSTrackingMouseMoved | NSTrackingActiveAlways | NSTrackingInVisibleRect
                                                          owner:self
                                                       userInfo:nil];
    [self addTrackingArea:area];
}

- (void)mouseMoved:(NSEvent *)event {
    NSPoint sp = [self.window convertPointToScreen:event.locationInWindow];
    [self.delegate dockViewMouseMovedAtScreenPoint:sp];
}

- (void)mouseEntered:(NSEvent *)event {
    NSPoint sp = [self.window convertPointToScreen:event.locationInWindow];
    [self.delegate dockViewMouseMovedAtScreenPoint:sp];
}

- (void)mouseExited:(NSEvent *)event {
    (void)event;
    [self.delegate dockViewMouseExited];
}

- (void)mouseDown:(NSEvent *)event { [self.delegate dockViewMouseDown:event]; }
- (void)mouseDragged:(NSEvent *)event { [self.delegate dockViewMouseDragged:event]; }
- (void)mouseUp:(NSEvent *)event { [self.delegate dockViewMouseUp:event]; }
- (void)rightMouseDown:(NSEvent *)event { [self.delegate dockViewRightMouseDown:event]; }
- (void)scrollWheel:(NSEvent *)event { [self.delegate dockViewScrollWheel:event]; }

- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)sender { return [self.delegate dockViewDraggingUpdated:sender]; }
- (NSDragOperation)draggingUpdated:(id<NSDraggingInfo>)sender { return [self.delegate dockViewDraggingUpdated:sender]; }
- (void)draggingExited:(id<NSDraggingInfo>)sender { [self.delegate dockViewDraggingExited:sender]; }
- (BOOL)performDragOperation:(id<NSDraggingInfo>)sender { return [self.delegate dockViewPerformDragOperation:sender]; }

- (BOOL)acceptsFirstResponder { return YES; }
- (void)keyDown:(NSEvent *)event {
    if (![self.delegate dockViewHandleKeyDown:event]) {
        [super keyDown:event];
    }
}

- (BOOL)isAccessibilityElement { return NO; }
- (NSAccessibilityRole)accessibilityRole { return NSAccessibilityListRole; }
- (NSAccessibilitySubrole)accessibilitySubrole { return @"AXDockList"; }
- (NSString *)accessibilityLabel { return @"Dock"; }
- (NSArray *)accessibilityChildren { return [self.delegate dockViewAccessibilityChildren] ?: @[]; }
- (id)accessibilityFocusedUIElement { return [self.delegate dockViewAccessibilityFocusedElement] ?: [super accessibilityFocusedUIElement]; }

@end

#pragma mark - DKDockBarController

typedef NS_ENUM(NSInteger, DKDraggedWidgetPill) {
    DKDraggedWidgetPillNone       = 0,
    DKDraggedWidgetPillMiniPlayer = 1,
    DKDraggedWidgetPillWeather    = 2,
    DKDraggedWidgetPillCalendar   = 3,
};

@interface DKDockBarController () <DKDockHostViewDelegate>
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
@property (nonatomic, strong, readwrite) DKWindowMinimizeManager *windowMinimizeManager;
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
@property (nonatomic, assign) BOOL messagesPillBodyPressed;
@property (nonatomic, assign) DKDraggedWidgetPill draggedWidgetPill;
@property (nonatomic, assign) BOOL draggingWidgetAttachedTile;
@property (nonatomic, assign) NSUInteger lastMPInsertIdx;
@property (nonatomic, assign) NSUInteger lastCalStandaloneInsertIdx;
@property (nonatomic, assign) NSUInteger lastWeatherStandaloneInsertIdx;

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

// Exact Apple DockBar animated state
@property (nonatomic, assign) DKFloatAnim fishAnim;      // 0..1 fisheye strength
@property (nonatomic, assign) DKFloatAnim autoHideAnim;  // 0 visible .. 1 hidden
@property (nonatomic, assign) DKLayoutResult lastLayout;
@property (nonatomic, assign) BOOL pointerInsideDock;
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

// External drag-to-pin live gap preview & drop-target highlight state
@property (nonatomic, assign) BOOL externalDragGapActive;
@property (nonatomic, assign) NSUInteger externalDragGapIndex;
@property (nonatomic, assign) double externalDragGapSpringPos;
@property (nonatomic, assign) double externalDragGapSpringVel;
@property (nonatomic, assign) double externalDragGapTarget;
@property (nonatomic, weak, nullable) DKTile *externalDragHighlightTile;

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
@property (nonatomic, strong, nullable) CALayer *keyboardFocusRingLayer;
@property (nonatomic, strong, nullable) id globalKeyMonitor;
@property (nonatomic, strong, nullable) id localKeyMonitor;
@property (nonatomic, strong) NSMutableDictionary<NSString *, id> *axElementCache;

// CADisplayLink frame-synchronized animation pump (mirrors DockAnimationThread)
@property (nonatomic, strong, nullable) CADisplayLink *displayLink;
@property (nonatomic, assign) BOOL framePending;
- (void)onDisplayLinkTick:(CADisplayLink *)link;
@end

// Mirrors Dock.app's AXDockItem subclasses (AXApplicationDockItem, AXFolderDockItem,
// AXTrashDockItem, AXMinimizedWindowDockItem, AXSeparatorDockItem) with AXPress / AXShowMenu.
@interface DKTileAccessibilityElement : NSAccessibilityElement
@property (nonatomic, weak, nullable) DKTile *tile;
@property (nonatomic, weak, nullable) DKDockBarController *controller;
- (instancetype)initWithTile:(DKTile *)tile controller:(DKDockBarController *)controller;
@end

@implementation DKTileAccessibilityElement

- (instancetype)initWithTile:(DKTile *)tile controller:(DKDockBarController *)controller {
    self = [super init];
    if (self) {
        _tile = tile;
        _controller = controller;
        self.accessibilityParent = controller.dockWindow.contentView;
    }
    return self;
}

- (NSAccessibilityRole)accessibilityRole {
    DKTile *t = self.tile;
    if (!t) return NSAccessibilityUnknownRole;
    if (t.kind == DKTileKindSeparator || t.kind == DKTileKindRecentSeparator || t.kind == DKTileKindSpacer) {
        return NSAccessibilitySplitterRole;
    }
    return @"AXDockItem";
}

- (NSAccessibilitySubrole)accessibilitySubrole {
    DKTile *t = self.tile;
    if (!t) return nil;
    switch (t.kind) {
        case DKTileKindApplication:
        case DKTileKindRecentApp:       return @"AXApplicationDockItem";
        case DKTileKindFolder:
        case DKTileKindAppGroup:        return @"AXFolderDockItem";
        case DKTileKindTrash:           return @"AXTrashDockItem";
        case DKTileKindMinimizedWindow: return @"AXMinimizedWindowDockItem";
        case DKTileKindFile:            return @"AXFileDockItem";
        case DKTileKindURL:             return @"AXURLDockItem";
        case DKTileKindSeparator:
        case DKTileKindRecentSeparator:
        case DKTileKindSpacer:          return @"AXSeparatorDockItem";
        default:                        return nil;
    }
}

- (NSString *)accessibilityTitle {
    return self.tile.label ?: @"";
}

- (NSString *)accessibilityLabel {
    DKTile *t = self.tile;
    if (!t) return @"";
    if (t.statusLabel.length > 0) {
        return [NSString stringWithFormat:@"%@, %@", t.label ?: @"", t.statusLabel];
    }
    return t.label ?: @"";
}

- (NSRect)accessibilityFrame {
    DKTile *t = self.tile;
    DKDockBarController *c = self.controller;
    if (!t || !c || !c.dockWindow) return NSZeroRect;
    NSRect wf = c.dockWindow.frame;
    return NSOffsetRect(t.currentFrame, wf.origin.x, wf.origin.y);
}

- (id)accessibilityValue {
    DKTile *t = self.tile;
    if (!t) return nil;
    if (t.progress >= 0.0f && t.progress < 1.0f) {
        return @(t.progress);
    }
    return t.statusLabel;
}

- (BOOL)isAccessibilityEnabled { return self.tile != nil; }

- (BOOL)isAccessibilityFocused {
    DKDockBarController *c = self.controller;
    return (c && c.isKeyboardFocusActive && c.focusedTile == self.tile);
}

- (BOOL)accessibilityPerformPress {
    DKTile *t = self.tile;
    DKDockBarController *c = self.controller;
    if (!t || !c) return NO;
    [c.actions performPrimaryActionForTile:t modifierFlags:0];
    return YES;
}

- (BOOL)accessibilityPerformShowMenu {
    DKTile *t = self.tile;
    DKDockBarController *c = self.controller;
    if (!t || !c) return NO;
    NSMenu *menu = [c.actions contextMenuForTile:t];
    if (!menu) return NO;
    NSRect wf = c.dockWindow.frame;
    NSPoint pt = NSMakePoint(NSMidX(t.currentFrame), NSMaxY(t.currentFrame) + 6.0);
    [menu popUpMenuPositioningItem:nil atLocation:NSMakePoint(pt.x, pt.y) inView:c.dockWindow.contentView];
    (void)wf;
    return YES;
}

- (NSArray *)accessibilityAttributeNames {
    NSMutableArray *names = [NSMutableArray arrayWithArray:(@[
        NSAccessibilityRoleAttribute,
        NSAccessibilitySubroleAttribute,
        NSAccessibilityTitleAttribute,
        NSAccessibilityDescriptionAttribute,
        NSAccessibilityParentAttribute,
        NSAccessibilityEnabledAttribute,
        NSAccessibilityFocusedAttribute,
        @"AXStatusLabel",
        @"AXIsApplicationRunning",
        @"AXProgressValue",
    ])];
    return names;
}

- (id)accessibilityAttributeValue:(NSAccessibilityAttributeName)attribute {
    DKTile *t = self.tile;
    if ([attribute isEqualToString:@"AXIsApplicationRunning"]) {
        return @(t ? t.running : NO);
    }
    if ([attribute isEqualToString:@"AXStatusLabel"]) {
        return t.statusLabel;
    }
    if ([attribute isEqualToString:@"AXProgressValue"]) {
        if (t && t.progress >= 0.0f && t.progress < 1.0f) return @(t.progress);
        return nil;
    }
    if ([attribute isEqualToString:NSAccessibilityTitleAttribute]) return [self accessibilityTitle];
    if ([attribute isEqualToString:NSAccessibilityDescriptionAttribute]) return [self accessibilityLabel];
    if ([attribute isEqualToString:NSAccessibilityRoleAttribute]) return [self accessibilityRole];
    if ([attribute isEqualToString:NSAccessibilitySubroleAttribute]) return [self accessibilitySubrole];
    if ([attribute isEqualToString:NSAccessibilityEnabledAttribute]) return @([self isAccessibilityEnabled]);
    if ([attribute isEqualToString:NSAccessibilityFocusedAttribute]) return @([self isAccessibilityFocused]);
    if ([attribute isEqualToString:NSAccessibilityParentAttribute]) return self.accessibilityParent;
    return nil;
}

@end

// Mirrors Dock.app's DOCKDownloadDirectory NSProgress file-URL subscriber so folder
// stacks (e.g. ~/Downloads) display aggregate download progress cleanly.
static void *kDKFolderProgressKVOContext = &kDKFolderProgressKVOContext;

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

@implementation DKFolderProgressTracker

- (instancetype)initWithFolderPath:(NSString *)folderPath
                          onChange:(void (^)(NSString *path, float progress))onChange {
    self = [super init];
    if (self) {
        _folderPath = [folderPath copy];
        _activeProgresses = [NSMutableSet set];
        _onChange = [onChange copy];
        NSURL *folderURL = [NSURL fileURLWithPath:folderPath isDirectory:YES];
        __weak typeof(self) weakSelf = self;
        _subscriber = [NSProgress addSubscriberForFileURL:folderURL
                                    withPublishingHandler:^NSProgressUnpublishingHandler _Nullable(NSProgress * _Nonnull progress) {
            dispatch_async(dispatch_get_main_queue(), ^{
                __strong typeof(weakSelf) s = weakSelf;
                if (!s || s.stopped) return;
                [s attachProgress:progress];
            });
            return ^{
                dispatch_async(dispatch_get_main_queue(), ^{
                    __strong typeof(weakSelf) s = weakSelf;
                    if (!s || s.stopped) return;
                    [s detachProgress:progress];
                });
            };
        }];
    }
    return self;
}

- (void)dealloc {
    [self stop];
}

- (void)attachProgress:(NSProgress *)progress {
    if (!progress || [self.activeProgresses containsObject:progress]) return;
    [self.activeProgresses addObject:progress];
    [progress addObserver:self forKeyPath:@"fractionCompleted" options:NSKeyValueObservingOptionNew context:kDKFolderProgressKVOContext];
    [progress addObserver:self forKeyPath:@"finished" options:NSKeyValueObservingOptionNew context:kDKFolderProgressKVOContext];
    [progress addObserver:self forKeyPath:@"cancelled" options:NSKeyValueObservingOptionNew context:kDKFolderProgressKVOContext];
    [self emitAggregate];
}

- (void)detachProgress:(NSProgress *)progress {
    if (!progress || ![self.activeProgresses containsObject:progress]) return;
    [self.activeProgresses removeObject:progress];
    [progress removeObserver:self forKeyPath:@"fractionCompleted" context:kDKFolderProgressKVOContext];
    [progress removeObserver:self forKeyPath:@"finished" context:kDKFolderProgressKVOContext];
    [progress removeObserver:self forKeyPath:@"cancelled" context:kDKFolderProgressKVOContext];
    [self emitAggregate];
}

- (void)observeValueForKeyPath:(nullable NSString *)keyPath
                      ofObject:(nullable id)object
                        change:(nullable NSDictionary<NSKeyValueChangeKey,id> *)change
                       context:(nullable void *)context {
    if (context != kDKFolderProgressKVOContext) {
        [super observeValueForKeyPath:keyPath ofObject:object change:change context:context];
        return;
    }
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) s = weakSelf;
        if (!s || s.stopped) return;
        [s emitAggregate];
    });
}

- (void)emitAggregate {
    if (self.stopped || !self.onChange) return;
    double sum = 0.0;
    NSUInteger activeCount = 0;
    for (NSProgress *p in [self.activeProgresses copy]) {
        if (p.isCancelled || p.isFinished) continue;
        double f = p.fractionCompleted;
        if (isnan(f) || isinf(f) || f < 0.0) continue;
        if (f >= 1.0) continue;
        sum += f;
        activeCount++;
    }
    float out = (activeCount > 0) ? (float)(sum / (double)activeCount) : -2.0f;
    self.onChange(self.folderPath, out);
}

- (void)stop {
    if (self.stopped) return;
    self.stopped = YES;
    self.onChange = nil;
    if (self.subscriber) {
        [NSProgress removeSubscriber:self.subscriber];
        self.subscriber = nil;
    }
    NSArray<NSProgress *> *all = [self.activeProgresses allObjects];
    [self.activeProgresses removeAllObjects];
    for (NSProgress *p in all) {
        [p removeObserver:self forKeyPath:@"fractionCompleted" context:kDKFolderProgressKVOContext];
        [p removeObserver:self forKeyPath:@"finished" context:kDKFolderProgressKVOContext];
        [p removeObserver:self forKeyPath:@"cancelled" context:kDKFolderProgressKVOContext];
    }
}

@end

@implementation DKDockBarController

- (instancetype)initWithModel:(DKDockModel *)model {
    self = [super init];
    if (self) {
        _model = model;
        _model.delegate = self;

        _actions = [[DKActions alloc] initWithModel:model];
        _actions.delegate = self;

        _stackController = [[DKStackController alloc] init];
        __weak typeof(self) weakSelf = self;
        _stackController.onDismiss = ^{
            __strong typeof(weakSelf) s = weakSelf;
            if (!s) return;
            [s.stackHoverDismissTimer invalidate];
            s.stackHoverDismissTimer = nil;
            if (s.stackOpenFreeze) {
                s.stackOpenFreeze = NO;
                if (!s.isMagnificationFrozen) {
                    [s reconcilePointerAtScreenPoint:NSEvent.mouseLocation];
                }
            } else if (s.model.preferences.autohide && !s.pointerInsideDock) {
                [s scheduleAutoHideIfNeeded];
            }
        };
        _stackController.onPointerEntered = ^{
            __strong typeof(weakSelf) s = weakSelf;
            if (!s) return;
            [s.stackHoverDismissTimer invalidate];
            s.stackHoverDismissTimer = nil;
            [s.autoHideGraceTimer invalidate];
            s.autoHideGraceTimer = nil;
        };
        _stackController.onPointerExited = ^{
            __strong typeof(weakSelf) s = weakSelf;
            if (!s) return;
            if (s.stackController.isExpanded && s.stackController.openedByHover) {
                [s scheduleHoverStackDismiss];
            }
        };

        _appGroupController = [[DKAppGroupController alloc] init];
        _appGroupController.onDismiss = ^{
            __strong typeof(weakSelf) s = weakSelf;
            if (!s) return;
            if (s.appGroupOpenFreeze) {
                s.appGroupOpenFreeze = NO;
                if (!s.isMagnificationFrozen) {
                    [s reconcilePointerAtScreenPoint:NSEvent.mouseLocation];
                }
            } else if (s.model.preferences.autohide && !s.pointerInsideDock) {
                [s scheduleAutoHideIfNeeded];
            }
        };
        _appGroupController.onLaunchAppRecord = ^(DKTileRecord *record) {
            __strong typeof(weakSelf) s = weakSelf;
            if (!s) return;
            [s.actions launchOrActivateAppRecord:record];
        };
        _appGroupController.onRemoveAppAtIndex = ^(DKTile *groupTile, NSUInteger idx, BOOL pinBack) {
            __strong typeof(weakSelf) s = weakSelf;
            if (!s) return;
            [s.model removeAppAtIndex:idx fromGroupTile:groupTile pinBackToDock:pinBack];
            if (s.appGroupController.isExpanded) {
                if (groupTile.groupItems.count == 0) {
                    [s.appGroupController dismissAnimated:YES];
                } else {
                    NSScreen *screen = [s targetScreen];
                    if (screen) {
                        NSRect wf = s.dockWindow.frame;
                        NSRect sr = NSOffsetRect(groupTile.currentFrame, wf.origin.x, wf.origin.y);
                        [s.appGroupController openGroupTile:groupTile
                                           anchorScreenRect:sr
                                                orientation:s.model.preferences.orientation
                                                     screen:screen
                                               defaultStyle:s.model.preferences.appGroupStyle];
                    }
                }
            }
        };
        _appGroupController.onMoveAppInGroup = ^(DKTile *groupTile, NSUInteger fromIdx, NSUInteger toIdx) {
            __strong typeof(weakSelf) s = weakSelf;
            if (!s) return;
            [s.model moveAppInGroupTile:groupTile fromIndex:fromIdx toIndex:toIdx];
            [s relayoutImmediate];
        };
        _appGroupController.onBeginDragOutAppAtIndex = ^BOOL(DKTile *groupTile, NSUInteger index, DKTileRecord *record, NSPoint screenPt) {
            __strong typeof(weakSelf) s = weakSelf;
            if (!s) return NO;
            return [s beginDragOutOfAppRecord:record fromGroupTile:groupTile atIndex:index atScreenPoint:screenPt];
        };
        _appGroupController.onDropFilesOntoApp = ^(DKTileRecord *record, NSArray<NSURL *> *fileURLs) {
            __strong typeof(weakSelf) s = weakSelf;
            if (!s || !record || fileURLs.count == 0) return;
            NSURL *appURL = nil;
            if (record.path.length > 0) {
                appURL = [NSURL fileURLWithPath:record.path];
            } else if (record.bundleIdentifier.length > 0) {
                appURL = [NSWorkspace.sharedWorkspace URLForApplicationWithBundleIdentifier:record.bundleIdentifier];
            }
            if (appURL) {
                NSWorkspaceOpenConfiguration *cfg = [NSWorkspaceOpenConfiguration configuration];
                cfg.activates = YES;
                [NSWorkspace.sharedWorkspace openURLs:fileURLs
                                 withApplicationAtURL:appURL
                                        configuration:cfg
                                    completionHandler:nil];
                [s.appGroupController dismissAnimated:YES];
            }
        };
        _appGroupController.onRequestEditGroup = ^(DKTile *groupTile) {
            (void)groupTile;
            __strong typeof(weakSelf) s = weakSelf;
            if (!s) return;
            if (s.onRequestOpenAppGroupsSettings) {
                s.onRequestOpenAppGroupsSettings();
            } else if (s.onRequestOpenSettings) {
                s.onRequestOpenSettings();
            }
        };
        _appGroupController.onHoverTooltip = ^(NSString * _Nullable title, NSRect itemScreenRect, NSScreen * _Nullable screen) {
            __strong typeof(weakSelf) s = weakSelf;
            if (!s) return;
            if (title.length > 0 && !NSIsEmptyRect(itemScreenRect) && screen) {
                [s.labelWindow showLabel:title
                          secondaryLabel:nil
                             forTileRect:itemScreenRect
                             orientation:DKOrientationBottom
                                  screen:screen];
            } else {
                [s.labelWindow hideTooltip];
            }
        };
        _appGroupController.badgeProvider = ^NSString * _Nullable(DKTileRecord *rec) {
            __strong typeof(weakSelf) s = weakSelf;
            if (!s || !rec) return nil;
            return [s resolvedBadgeForBundleID:rec.bundleIdentifier label:rec.label];
        };

        _windowPreviewController = [[DKWindowPreviewController alloc] init];
        _windowPreviewController.onVisibilityChanged = ^(BOOL visible) {
            __strong typeof(weakSelf) s = weakSelf;
            if (!s) return;
            if (visible) {
                [s.labelWindow hideTooltip];
                [s.autoHideGraceTimer invalidate];
                s.autoHideGraceTimer = nil;
            } else {
                s.previewOpenFreeze = NO;
                if (!s.isMagnificationFrozen) {
                    [s reconcilePointerAtScreenPoint:NSEvent.mouseLocation];
                }
            }
        };
        _windowPreviewController.onPointerEntered = ^{
            __strong typeof(weakSelf) s = weakSelf;
            if (!s) return;
            [s.hoverPreviewDismissTimer invalidate];
            s.hoverPreviewDismissTimer = nil;
            [s.autoHideGraceTimer invalidate];
            s.autoHideGraceTimer = nil;
            if (!s.previewOpenFreeze) {
                s.previewOpenFreeze = YES;
                [s freezeFisheyeInPlaceAtScreenPoint:s.lastScreenMouse];
            }
        };
        _windowPreviewController.onPointerExited = ^{
            __strong typeof(weakSelf) s = weakSelf;
            if (!s) return;
            s.previewOpenFreeze = NO;
            [s scheduleHoverPreviewDismiss];
        };
        _windowPreviewController.onRestoreMinimizedWindow = ^BOOL(CGWindowID windowID) {
            __strong typeof(weakSelf) s = weakSelf;
            if (!s) return NO;
            return [s.windowMinimizeManager restoreMinimizedWindowWithID:windowID shiftHeld:NO controlHeld:NO];
        };

        _calendarPeekController = [[DKCalendarPeekController alloc] init];
        _calendarPeekController.onVisibilityChanged = ^(BOOL visible) {
            __strong typeof(weakSelf) s = weakSelf;
            if (!s) return;
            if (visible) {
                [s.labelWindow hideTooltip];
                [s.autoHideGraceTimer invalidate];
                s.autoHideGraceTimer = nil;
            } else {
                s.calendarPeekOpenFreeze = NO;
                if (!s.isMagnificationFrozen) {
                    [s reconcilePointerAtScreenPoint:NSEvent.mouseLocation];
                } else if (s.model.preferences.autohide && !s.pointerInsideDock) {
                    [s scheduleAutoHideIfNeeded];
                }
            }
        };
        _calendarPeekController.onPointerEntered = ^{
            __strong typeof(weakSelf) s = weakSelf;
            if (!s) return;
            [s.calendarPeekDismissTimer invalidate];
            s.calendarPeekDismissTimer = nil;
            [s.autoHideGraceTimer invalidate];
            s.autoHideGraceTimer = nil;
            if (!s.calendarPeekOpenFreeze) {
                s.calendarPeekOpenFreeze = YES;
                [s freezeFisheyeInPlaceAtScreenPoint:s.lastScreenMouse];
            }
        };
        _calendarPeekController.onPointerExited = ^{
            __strong typeof(weakSelf) s = weakSelf;
            if (!s) return;
            s.calendarPeekOpenFreeze = NO;
            [s scheduleCalendarPeekDismiss];
        };
        _calendarPeekController.onTodayEventsUpdated = ^(NSArray<DKCalendarEventSummary *> *events) {
            __strong typeof(weakSelf) s = weakSelf;
            if (!s) return;
            s.calendarPillLayer.referenceDate = NSDate.date;
            s.calendarPillLayer.hasCalendarAccess = ([DKCalendarPeekController hasCalendarAccess] || s.calendarPeekController.hasInjectedTestEvents);
            s.calendarPillLayer.todayEvents = events ?: @[];
            [s relayoutImmediate];
        };

        _weatherMonitor = [[DKWeatherMonitor alloc] init];
        _weatherMonitor.delegate = self;
        _weatherMonitor.tempUnit = model.preferences.weatherTempUnit;
        [_weatherMonitor applyCustomCity:(model.preferences.weatherCustomCity ?: @"")
                                latitude:model.preferences.weatherCustomLatitude
                               longitude:model.preferences.weatherCustomLongitude];

        _weatherPeekController = [[DKWeatherPeekController alloc] init];
        _weatherPeekController.tempUnit = model.preferences.weatherTempUnit;
        _weatherPeekController.onVisibilityChanged = ^(BOOL visible) {
            __strong typeof(weakSelf) s = weakSelf;
            if (!s) return;
            if (visible) {
                [s.labelWindow hideTooltip];
                [s.autoHideGraceTimer invalidate];
                s.autoHideGraceTimer = nil;
            } else {
                s.weatherPeekOpenFreeze = NO;
                if (!s.isMagnificationFrozen) {
                    [s reconcilePointerAtScreenPoint:NSEvent.mouseLocation];
                } else if (s.model.preferences.autohide && !s.pointerInsideDock) {
                    [s scheduleAutoHideIfNeeded];
                }
            }
        };
        _weatherPeekController.onPointerEntered = ^{
            __strong typeof(weakSelf) s = weakSelf;
            if (!s) return;
            [s.weatherPeekDismissTimer invalidate];
            s.weatherPeekDismissTimer = nil;
            [s.autoHideGraceTimer invalidate];
            s.autoHideGraceTimer = nil;
            if (!s.weatherPeekOpenFreeze) {
                s.weatherPeekOpenFreeze = YES;
                [s freezeFisheyeInPlaceAtScreenPoint:s.lastScreenMouse];
            }
        };
        _weatherPeekController.onPointerExited = ^{
            __strong typeof(weakSelf) s = weakSelf;
            if (!s) return;
            s.weatherPeekOpenFreeze = NO;
            [s scheduleWeatherPeekDismiss];
        };
        _weatherPeekController.onRequestRefresh = ^{
            __strong typeof(weakSelf) s = weakSelf;
            if (!s) return;
            [s.weatherMonitor refreshNow];
        };

        _dropShelfController = [[DKDropShelfController alloc] init];
        _dropShelfController.enabled = model.preferences.showDropShelf;
        _dropShelfController.dockFloorScreenRectProvider = ^NSRect {
            __strong typeof(weakSelf) s = weakSelf;
            if (!s) return NSZeroRect;
            DKFloatRect ff = s.lastLayout.floorFrame;
            return NSMakeRect(ff.x0, ff.y0, DKFloatRectWidth(ff), DKFloatRectHeight(ff));
        };
        _dropShelfController.dockOrientationProvider = ^DKOrientation {
            __strong typeof(weakSelf) s = weakSelf;
            return s ? s.model.preferences.orientation : DKOrientationBottom;
        };
        _dropShelfController.dockScreenProvider = ^NSScreen * _Nullable {
            __strong typeof(weakSelf) s = weakSelf;
            return s ? [s targetScreen] : NSScreen.mainScreen;
        };
        _dropShelfController.onVisibilityChanged = ^(BOOL visible) {
            __strong typeof(weakSelf) s = weakSelf;
            if (!s) return;
            if (visible) {
                [s.autoHideGraceTimer invalidate];
                s.autoHideGraceTimer = nil;
            } else if (s.model.preferences.autohide && !s.pointerInsideDock) {
                [s scheduleAutoHideIfNeeded];
            }
        };
        _systemObserver = [[DKSystemObserver alloc] init];
        _systemObserver.delegate = self;
        _nowPlayingMonitor = [[DKNowPlayingMonitor alloc] init];
        _nowPlayingMonitor.delegate = self;
        _messagesMonitor = [[DKMessagesMonitor alloc] init];
        _messagesMonitor.delegate = self;
        _messagesMonitor.maxThreads = (NSUInteger)MAX(1, MIN(3, model.preferences.maxMessagesAvatars));
        _windowMinimizeManager = [[DKWindowMinimizeManager alloc] init];
        _windowMinimizeManager.delegate = self;
        _miniPlayerLayer = [[DKMiniPlayerLayer alloc] init];
        _miniPlayerLayer.hidden = YES;
        _miniPlayerLayer.zPosition = 2.0;
        _miniPlayerEmptyGraceDelay = 2.8;
        _messagesPillLayer = [[DKMessagesPillLayer alloc] init];
        _messagesPillLayer.hidden = YES;
        _messagesPillLayer.zPosition = -1.0;
        _calendarPillLayer = [[DKCalendarPillLayer alloc] init];
        _calendarPillLayer.hidden = YES;
        _calendarPillLayer.zPosition = -1.0;
        _weatherPillLayer = [[DKWeatherPillLayer alloc] init];
        _weatherPillLayer.hidden = YES;
        _weatherPillLayer.zPosition = -1.0;
        _hoveredMessagesAvatarIndex = -1;
        _pressedMessagesAvatarIndex = -1;
        _labelWindow = [[DKLabelWindow alloc] init];
        _liveBadgesByBundleID = @{};
        _liveBadgesByTitle = @{};
        _liveProgressByBundleID = @{};
        _liveProgressByTitle = @{};
        _folderProgressByPath = [NSMutableDictionary dictionary];
        _folderProgressTrackers = [NSMutableDictionary dictionary];
        _liveAttentionBundleIDs = [NSSet set];
        _liveAttentionPIDs = [NSSet set];
        _liveUnresponsivePIDs = [NSSet set];
        _liveUnresponsiveBundleIDs = [NSSet set];
        _axElementCache = [NSMutableDictionary dictionary];
        _springingEnabled = YES;
        _springingDelay = 0.5;
        [self reloadSpringingPreferences];

        DKFloatAnimInit(&_fishAnim, 0.0f, DKAnimCurveCosine);
        DKFloatAnimInit(&_autoHideAnim, model.preferences.autohide ? 1.0f : 0.0f, DKAnimCurveCosine);
        _autoHideRevealed = !model.preferences.autohide;

        [self createDockWindow];
        [self.hostView.tilesContainerLayer addSublayer:_messagesPillLayer];
        [self.hostView.tilesContainerLayer addSublayer:_calendarPillLayer];
        [self.hostView.tilesContainerLayer addSublayer:_weatherPillLayer];
        [self.hostView.tilesContainerLayer addSublayer:_miniPlayerLayer];
        [self setupDisplayLink];
        [self syncCalendarWidgetState];
        [self syncWeatherWidgetState];
    }
    return self;
}

- (void)dealloc {
    [self stop];
    [self.displayLink invalidate];
    self.displayLink = nil;
}

- (void)createDockWindow {
    NSPanel *win = [[NSPanel alloc] initWithContentRect:NSMakeRect(0, 0, 600, 120)
                                              styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
                                                backing:NSBackingStoreBuffered
                                                  defer:NO];
    win.opaque = NO;
    win.backgroundColor = NSColor.clearColor;
    win.hasShadow = NO;
    // Start click-through so the generous 337pt bounce/magnification host window NEVER steals
    // clicks, hovers, or scrolls from apps behind the transparent area above/beside the Dock.
    win.ignoresMouseEvents = YES;
    win.level = kCGDockWindowLevel + 1;
    win.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces |
                             NSWindowCollectionBehaviorStationary |
                             NSWindowCollectionBehaviorIgnoresCycle;

    DKDockHostView *host = [[DKDockHostView alloc] initWithFrame:NSMakeRect(0, 0, 600, 120)];
    host.delegate = self;
    win.contentView = host;

    DKGlassFloorView *floor = [[DKGlassFloorView alloc] initWithFrame:NSZeroRect];
    [host addSubview:floor];

    // Mount dedicated 1:1 Image 2 Liquid Glass host strictly ABOVE floor and STRICTLY BELOW tilesOverlayView
    // so Messages pill, Mini Player, and App Group 2x2 Dock icons each get real NSGlassEffectView refraction!
    DKTilesOverlayView *glassHost = [[DKTilesOverlayView alloc] initWithFrame:host.bounds];
    [host addSubview:glassHost positioned:NSWindowAbove relativeTo:floor];

    // Mount tilesOverlayView as a real sibling NSView STRICTLY ABOVE widgetGlassHost so AppKit
    // never reorders any NSGlassEffectView backing layer on top of the icons!
    host.tilesOverlayView.frame = host.bounds;
    [host addSubview:host.tilesOverlayView positioned:NSWindowAbove relativeTo:glassHost];
    host.floorHitView = floor;

    self.dockWindow = win;
    self.hostView = host;
    self.floorView = floor;
    self.widgetGlassHostView = glassHost;
    self.appGroupGlassViews = [NSMutableDictionary dictionary];
    self.iconGlassViews = [NSMutableDictionary dictionary];

    if (floor.usesNativeGlassEffectView) {
        DKGlassFloorView *msgGlass = [[DKGlassFloorView alloc] initWithFrame:NSZeroRect];
        msgGlass.glassStyle = DKGlassStyleLiquidSquircle;
        msgGlass.hidden = YES;
        [glassHost addSubview:msgGlass];
        self.messagesGlassView = msgGlass;
        self.messagesPillLayer.usesExternalLiquidGlass = YES;

        DKGlassFloorView *calGlass = [[DKGlassFloorView alloc] initWithFrame:NSZeroRect];
        calGlass.glassStyle = DKGlassStyleLiquidSquircle;
        calGlass.hidden = YES;
        [glassHost addSubview:calGlass];
        self.calendarGlassView = calGlass;
        self.calendarPillLayer.usesExternalLiquidGlass = YES;

        DKGlassFloorView *weatherGlass = [[DKGlassFloorView alloc] initWithFrame:NSZeroRect];
        weatherGlass.glassStyle = DKGlassStyleLiquidSquircle;
        weatherGlass.hidden = YES;
        [glassHost addSubview:weatherGlass];
        self.weatherGlassView = weatherGlass;
        self.weatherPillLayer.usesExternalLiquidGlass = YES;

        DKGlassFloorView *mpGlass = [[DKGlassFloorView alloc] initWithFrame:NSZeroRect];
        mpGlass.glassStyle = DKGlassStyleLiquidSquircle;
        mpGlass.hidden = YES;
        [glassHost addSubview:mpGlass];
        self.miniPlayerGlassView = mpGlass;
        self.miniPlayerLayer.usesExternalLiquidGlass = YES;
    }
}

- (void)setupDisplayLink {
    CADisplayLink *dl = [self.hostView displayLinkWithTarget:self selector:@selector(onDisplayLinkTick:)];
    dl.paused = YES;
    [dl addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
    self.displayLink = dl;
}

- (void)wakeupAnimationLoop {
    [self stopMiniPlayerVisualTimer];
    if (self.displayLink && self.displayLink.paused) {
        self.lastFrameTimeSec = CACurrentMediaTime() - (1.0 / 120.0);
        self.displayLink.paused = NO;
    }
}

- (void)sleepAnimationLoopIfIdle {
    if (self.displayLink && !self.displayLink.paused) {
        self.displayLink.paused = YES;
    }
}

- (void)stopMiniPlayerVisualTimer {
    [self.miniPlayerVisualTimer invalidate];
    self.miniPlayerVisualTimer = nil;
    self.miniPlayerVisualTimerHighRate = NO;
}

// Lightweight passive Mini Player visual ticker decoupled from 120Hz Dock layout:
// runs at 30fps ONLY while a long title marquee is actively translating pixels, drops to 2Hz
// during marquee loop pauses or short titles, and stops completely (0Hz) when paused or asleep.
- (void)syncMiniPlayerVisualTimer {
    if (self.systemAsleepOrLocked ||
        (self.displayLink && !self.displayLink.paused) ||
        ![self.miniPlayerLayer needsPeriodicVisualTick]) {
        [self stopMiniPlayerVisualTimer];
        return;
    }
    BOOL highRate = [self.miniPlayerLayer isActivelyScrollingMarquee];
    if (self.miniPlayerVisualTimer && self.miniPlayerVisualTimerHighRate == highRate) {
        return;
    }
    [self.miniPlayerVisualTimer invalidate];
    self.miniPlayerVisualTimer = nil;
    self.miniPlayerVisualTimerHighRate = highRate;
    self.lastMiniPlayerVisualTickSec = CACurrentMediaTime();

    NSTimeInterval interval = highRate ? (1.0 / 30.0) : 0.50;
    __weak typeof(self) weakSelf = self;
    NSTimer *timer = [NSTimer scheduledTimerWithTimeInterval:interval repeats:YES block:^(NSTimer * _Nonnull t) {
        (void)t;
        __strong typeof(weakSelf) s = weakSelf;
        if (!s || s.systemAsleepOrLocked) {
            [s stopMiniPlayerVisualTimer];
            return;
        }
        if (s.displayLink && !s.displayLink.paused) {
            [s stopMiniPlayerVisualTimer];
            return;
        }
        double nowSec = CACurrentMediaTime();
        double dt = (s.lastMiniPlayerVisualTickSec > 0.0) ? (nowSec - s.lastMiniPlayerVisualTickSec) : interval;
        s.lastMiniPlayerVisualTickSec = nowSec;
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        BOOL stillNeeds = [s.miniPlayerLayer tickVisualsWithDeltaSeconds:dt];
        [CATransaction commit];
        if (!stillNeeds) {
            [s stopMiniPlayerVisualTimer];
        } else if ([s.miniPlayerLayer isActivelyScrollingMarquee] != s.miniPlayerVisualTimerHighRate) {
            [s syncMiniPlayerVisualTimer];
        }
    }];
    timer.tolerance = highRate ? 0.008 : 0.12;
    self.miniPlayerVisualTimer = timer;
}

- (nullable NSScreen *)screenAtPoint:(NSPoint)screenPt {
    for (NSScreen *s in NSScreen.screens) {
        if (NSPointInRect(screenPt, s.frame)) {
            return s;
        }
    }
    for (NSScreen *s in NSScreen.screens) {
        if (NSPointInRect(screenPt, NSInsetRect(s.frame, -0.5, -0.5))) {
            return s;
        }
    }
    return nil;
}

- (NSScreen *)targetScreen {
    if (self.preferredScreen && [NSScreen.screens containsObject:self.preferredScreen]) {
        return self.preferredScreen;
    }
    return NSScreen.mainScreen ?: NSScreen.screens.firstObject;
}

- (BOOL)isDarkAppearance {
    NSAppearance *app = self.dockWindow.effectiveAppearance ?: NSApp.effectiveAppearance;
    return [[app bestMatchFromAppearancesWithNames:@[NSAppearanceNameDarkAqua, NSAppearanceNameAqua]]
            isEqualToString:NSAppearanceNameDarkAqua];
}

- (void)start {
    self.model.darkAppearance = [self isDarkAppearance];
    [self.model start];
    [self.systemObserver start];
    [self.nowPlayingMonitor startMonitoring];
    if (self.model.observeSystem) {
        [self.messagesMonitor startMonitoring];
        [self.windowMinimizeManager start];
        [self.dropShelfController startMonitoring];
    }
    [self syncCalendarWidgetState];
    [self syncWeatherWidgetState];
    [self syncTileSublayers];
    [self syncFolderProgressSubscribers];
    [self relayoutImmediate];
    [self.dockWindow orderFrontRegardless];

    // Observe screen changes, appearance, and accessibility
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(screenOrAppearanceChanged:) name:NSApplicationDidChangeScreenParametersNotification object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(screenOrAppearanceChanged:) name:DKGlassAppearanceDidChangeNotification object:nil];
    [NSDistributedNotificationCenter.defaultCenter addObserver:self selector:@selector(screenOrAppearanceChanged:) name:@"AppleInterfaceThemeChangedNotification" object:nil];
    [NSDistributedNotificationCenter.defaultCenter addObserver:self selector:@selector(springingPreferencesDidChange:) name:@"com.apple.springing.prefchanged" object:nil];
    [NSWorkspace.sharedWorkspace.notificationCenter addObserver:self selector:@selector(screenOrAppearanceChanged:) name:NSWorkspaceAccessibilityDisplayOptionsDidChangeNotification object:nil];

    // Sleep / Wake / Display-Sleep / Session / Lock-Screen recovery (mirrors DockCore.SystemDisplaySleepMonitor)
    if (self.model.observeSystem) {
        NSNotificationCenter *wc = NSWorkspace.sharedWorkspace.notificationCenter;
        [wc addObserver:self selector:@selector(handleSystemWillSleep:) name:NSWorkspaceWillSleepNotification object:nil];
        [wc addObserver:self selector:@selector(handleSystemDidWake:) name:NSWorkspaceDidWakeNotification object:nil];
        [wc addObserver:self selector:@selector(handleSystemWillSleep:) name:NSWorkspaceScreensDidSleepNotification object:nil];
        [wc addObserver:self selector:@selector(handleSystemDidWake:) name:NSWorkspaceScreensDidWakeNotification object:nil];
        [wc addObserver:self selector:@selector(handleSystemWillSleep:) name:NSWorkspaceSessionDidResignActiveNotification object:nil];
        [wc addObserver:self selector:@selector(handleSystemDidWake:) name:NSWorkspaceSessionDidBecomeActiveNotification object:nil];

        NSDistributedNotificationCenter *dnc = NSDistributedNotificationCenter.defaultCenter;
        [dnc addObserver:self selector:@selector(handleSystemWillSleep:) name:@"com.apple.screenIsLocked" object:nil];
        [dnc addObserver:self selector:@selector(handleSystemDidWake:) name:@"com.apple.screenIsUnlocked" object:nil];

        // Exact Dock.app SkyLight screen lock/unlock coordinated notifications
        void *sl = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY);
        if (sl) {
            typedef NSNotificationCenter * _Nullable (*SLSCenterFn)(void);
            SLSCenterFn getCenter = (SLSCenterFn)dlsym(sl, "SLSCoordinatedLocalNotificationCenter");
            NSNotificationCenter *slsCenter = getCenter ? getCenter() : nil;
            void *lockSym = dlsym(sl, "kSLSCoordinatedScreenLockNotificationName");
            void *unlockSym = dlsym(sl, "kSLSCoordinatedScreenUnlockNotificationName");
            NSString *lockName = (lockSym && *(CFTypeRef *)lockSym) ? [(__bridge NSString *)(*(CFTypeRef *)lockSym) copy] : nil;
            NSString *unlockName = (unlockSym && *(CFTypeRef *)unlockSym) ? [(__bridge NSString *)(*(CFTypeRef *)unlockSym) copy] : nil;
            if (slsCenter && [slsCenter isKindOfClass:[NSNotificationCenter class]]) {
                self.slsSleepCenter = slsCenter;
                if (lockName.length > 0) {
                    self.slsLockNotifName = lockName;
                    [slsCenter addObserver:self selector:@selector(handleSystemWillSleep:) name:lockName object:nil];
                }
                if (unlockName.length > 0) {
                    self.slsUnlockNotifName = unlockName;
                    [slsCenter addObserver:self selector:@selector(handleSystemDidWake:) name:unlockName object:nil];
                }
            }
        }
    }
    if (self.model.observeSystem) {
        [NSWorkspace.sharedWorkspace.notificationCenter addObserver:self selector:@selector(spaceOrAppChangedForFullscreen:) name:NSWorkspaceActiveSpaceDidChangeNotification object:nil];
        [NSWorkspace.sharedWorkspace.notificationCenter addObserver:self selector:@selector(spaceOrAppChangedForFullscreen:) name:NSWorkspaceDidActivateApplicationNotification object:nil];
        __weak typeof(self) weakFS = self;
        // Event-driven via ActiveSpaceDidChange / DidActivateApplication with a low-power 3.0s safety fallback.
        self.fullscreenPollTimer = [NSTimer scheduledTimerWithTimeInterval:3.0 repeats:YES block:^(NSTimer * _Nonnull timer) {
            (void)timer;
            __strong typeof(weakFS) s = weakFS;
            if (!s || s.systemAsleepOrLocked || !s.model.preferences.hideInFullscreen) return;
            [s refreshFullscreenState];
        }];
        self.fullscreenPollTimer.tolerance = 0.6;
        [self refreshFullscreenState];
    }

    // Global + local pointer monitors for autohide edge trigger, external file drag entry,
    // and exact 1:1 click-through outside the visible Dock glass & live tiles.
    NSEventMask pointerMask = NSEventMaskMouseMoved |
                              NSEventMaskLeftMouseDragged |
                              NSEventMaskRightMouseDragged |
                              NSEventMaskOtherMouseDragged;
    __weak typeof(self) weakSelf = self;
    self.globalMouseMonitor = [NSEvent addGlobalMonitorForEventsMatchingMask:pointerMask
                                                                     handler:^(NSEvent *event) {
        (void)event;
        [weakSelf handleGlobalMouseMoved:NSEvent.mouseLocation];
    }];
    self.localMouseMonitor = [NSEvent addLocalMonitorForEventsMatchingMask:pointerMask
                                                                   handler:^NSEvent * _Nullable(NSEvent *event) {
        [weakSelf handleGlobalMouseMoved:NSEvent.mouseLocation];
        return event;
    }];
    // Control+F3 focuses Dock via keyboard (exact macOS DockKeyFocusController shortcut).
    self.globalKeyMonitor = [NSEvent addGlobalMonitorForEventsMatchingMask:NSEventMaskKeyDown
                                                                   handler:^(NSEvent *event) {
        __strong typeof(weakSelf) s = weakSelf;
        if (!s) return;
        NSEventModifierFlags mods = event.modifierFlags & NSEventModifierFlagDeviceIndependentFlagsMask;
        if (event.keyCode == 99 && (mods & NSEventModifierFlagControl) && !(mods & (NSEventModifierFlagCommand | NSEventModifierFlagOption))) {
            [s focusDockWithKeyboard];
        }
    }];
    self.localKeyMonitor = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown
                                                                 handler:^NSEvent * _Nullable(NSEvent *event) {
        __strong typeof(weakSelf) s = weakSelf;
        if (!s) return event;
        NSEventModifierFlags mods = event.modifierFlags & NSEventModifierFlagDeviceIndependentFlagsMask;
        if (event.keyCode == 99 && (mods & NSEventModifierFlagControl) && !(mods & (NSEventModifierFlagCommand | NSEventModifierFlagOption))) {
            [s focusDockWithKeyboard];
            return nil;
        }
        // Spacebar during file drag triggers immediate spring-loading (Dock.app 0x10006d280)
        if (event.keyCode == 49 && s.springTargetTile != nil && s.springHoverTimer != nil) {
            [s triggerSpringActionImmediately];
            return nil;
        }
        if (s.keyboardFocusActive && [s handleKeyboardEvent:event]) {
            return nil;
        }
        return event;
    }];
}

- (void)stop {
    [self sleepAnimationLoopIfIdle];
    [self stopMiniPlayerVisualTimer];
    [self.autoShowDelayTimer invalidate];
    self.autoShowDelayTimer = nil;
    [self.autoHideGraceTimer invalidate];
    self.autoHideGraceTimer = nil;
    [self.fullscreenPollTimer invalidate];
    self.fullscreenPollTimer = nil;
    [self.hoverPreviewDwellTimer invalidate];
    self.hoverPreviewDwellTimer = nil;
    [self.hoverPreviewDismissTimer invalidate];
    self.hoverPreviewDismissTimer = nil;
    [self.stackHoverDwellTimer invalidate];
    self.stackHoverDwellTimer = nil;
    [self.stackHoverDismissTimer invalidate];
    self.stackHoverDismissTimer = nil;
    [self.calendarPeekDwellTimer invalidate];
    self.calendarPeekDwellTimer = nil;
    [self.calendarPeekDismissTimer invalidate];
    self.calendarPeekDismissTimer = nil;
    [self.weatherPeekDwellTimer invalidate];
    self.weatherPeekDwellTimer = nil;
    [self.weatherPeekDismissTimer invalidate];
    self.weatherPeekDismissTimer = nil;
    [self.twoFingerSafetyTimer invalidate];
    self.twoFingerSafetyTimer = nil;
    [self.longPressMenuTimer invalidate];
    self.longPressMenuTimer = nil;
    self.mouseDownEvent = nil;
    self.longPressMenuOpened = NO;
    [self.mergeDwellTimer invalidate];
    self.mergeDwellTimer = nil;
    self.mergeTargetTile.layer.mergeTargetHighlighted = NO;
    self.mergeTargetTile = nil;
    self.pendingMergeCandidate = nil;
    [self.miniPlayerHideTimer invalidate];
    self.miniPlayerHideTimer = nil;
    self.contextMenuOpen = NO;
    self.twoFingerTouchActive = NO;
    self.stackOpenFreeze = NO;
    self.appGroupOpenFreeze = NO;
    self.previewOpenFreeze = NO;
    self.calendarPeekOpenFreeze = NO;
    self.weatherPeekOpenFreeze = NO;
    self.draggedWidgetPill = DKDraggedWidgetPillNone;
    self.draggingWidgetAttachedTile = NO;
    self.messagesPillBodyPressed = NO;
    [self teardownTileDragWindow];
    if (self.globalMouseMonitor) {
        [NSEvent removeMonitor:self.globalMouseMonitor];
        self.globalMouseMonitor = nil;
    }
    if (self.localMouseMonitor) {
        [NSEvent removeMonitor:self.localMouseMonitor];
        self.localMouseMonitor = nil;
    }
    if (self.globalKeyMonitor) {
        [NSEvent removeMonitor:self.globalKeyMonitor];
        self.globalKeyMonitor = nil;
    }
    if (self.localKeyMonitor) {
        [NSEvent removeMonitor:self.localKeyMonitor];
        self.localKeyMonitor = nil;
    }
    [self cancelSpringLoading];
    [self clearExternalDragVisualState];
    [self setTrashShowingEjectState:NO];
    [self clearKeyboardFocus];
    [self.windowPreviewController dismissAnimated:NO];
    [self.calendarPeekController stopInlineMonitoring];
    [self.calendarPeekController dismissAnimated:NO];
    [self.weatherMonitor stop];
    [self.weatherPeekController dismissAnimated:NO];
    [self.dropShelfController stopMonitoring];
    [self.dropShelfController dismissAnimated:NO];
    [self.stackController dismiss];
    [self.appGroupController dismiss];
    [self.labelWindow hideTooltip];
    [self.nowPlayingMonitor stopMonitoring];
    [self.messagesMonitor stopMonitoring];
    [self.windowMinimizeManager stop];
    [self.systemObserver stop];
    [self stopAllFolderProgressSubscribers];
    [self.model stop];
    if (self.slsSleepCenter) {
        if (self.slsLockNotifName) [self.slsSleepCenter removeObserver:self name:self.slsLockNotifName object:nil];
        if (self.slsUnlockNotifName) [self.slsSleepCenter removeObserver:self name:self.slsUnlockNotifName object:nil];
    }
    self.slsSleepCenter = nil;
    self.slsLockNotifName = nil;
    self.slsUnlockNotifName = nil;
    [NSNotificationCenter.defaultCenter removeObserver:self];
    [NSDistributedNotificationCenter.defaultCenter removeObserver:self];
    [NSWorkspace.sharedWorkspace.notificationCenter removeObserver:self];
    [self.dockWindow orderOut:nil];
}

- (void)handleSystemWillSleep:(nullable NSNotification *)note {
    (void)note;
    self.systemAsleepOrLocked = YES;
    [self cancelHoverOverlayTimers];
    [self.labelWindow hideTooltip];
    [self.windowPreviewController dismissAnimated:NO];
    [self.calendarPeekController dismissAnimated:NO];
    [self.weatherPeekController dismissAnimated:NO];
    [self.stackController dismiss];
    [self.appGroupController dismissAnimated:NO];
    [self.dropShelfController dismissAnimated:NO];
    [self sleepAnimationLoopIfIdle];
    [self stopMiniPlayerVisualTimer];
    [self.model setLiveClockPaused:YES];
    self.systemObserver.paused = YES;
    self.weatherMonitor.paused = YES;
}

- (void)handleSystemDidWake:(nullable NSNotification *)note {
    (void)note;
    self.systemAsleepOrLocked = NO;
    if (self.wakeRecoveryQueued) return;
    self.wakeRecoveryQueued = YES;
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(120 * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) s = weakSelf;
        if (!s) return;
        s.wakeRecoveryQueued = NO;
        if (s.systemAsleepOrLocked) return;
        s.systemObserver.paused = NO;
        [s.model setLiveClockPaused:NO];
        [s.model recoverAfterSystemWake];
        [s.windowMinimizeManager recoverAfterSystemWake];
        [s.nowPlayingMonitor recoverAfterSystemWake];
        [s.messagesMonitor recoverAfterSystemWake];
        [s.weatherMonitor recoverAfterSystemWake];
        [DKIconAppearanceMonitor.sharedMonitor recoverAfterSystemWake];
        if (s.model.preferences.showCalendarWidget &&
            s.model.preferences.calendarDisplayStyle == DKCalendarDisplayStyleInlineDock) {
            [s.calendarPeekController refreshTodayEventsNow];
        }
        [s syncFolderProgressSubscribers];
        [s screenOrAppearanceChanged:nil];
        [s syncMiniPlayerVisualTimer];
    });
}

- (void)screenOrAppearanceChanged:(NSNotification *)note {
    (void)note;
    if (self.preferredScreen && ![NSScreen.screens containsObject:self.preferredScreen]) {
        self.preferredScreen = nil;
    }
    BOOL dark = [self isDarkAppearance];
    self.model.darkAppearance = dark;
    self.floorView.darkAppearance = dark;
    [self.floorView refreshOptics];
    self.messagesGlassView.darkAppearance = dark;
    [self.messagesGlassView refreshOptics];
    self.calendarGlassView.darkAppearance = dark;
    [self.calendarGlassView refreshOptics];
    self.weatherGlassView.darkAppearance = dark;
    [self.weatherGlassView refreshOptics];
    self.miniPlayerGlassView.darkAppearance = dark;
    [self.miniPlayerGlassView refreshOptics];
    DKIconAppearanceMonitor *iconMon = DKIconAppearanceMonitor.sharedMonitor;
    for (DKGlassFloorView *gv in self.appGroupGlassViews.allValues) {
        gv.darkAppearance = iconMon.requiresGlassBackground ? iconMon.glassUsesDarkColorScheme : dark;
        gv.glassTintColor = iconMon.glassTintColor;
        [gv refreshOptics];
    }
    for (DKGlassFloorView *igv in self.iconGlassViews.allValues) {
        igv.darkAppearance = iconMon.glassUsesDarkColorScheme;
        igv.glassTintColor = iconMon.glassTintColor;
        [igv refreshOptics];
    }
    [self refreshFullscreenState];
    [self relayoutImmediate];
}

- (void)syncTileSublayers {
    NSArray<DKTile *> *tiles = self.model.allTiles;
    NSMutableSet<CALayer *> *wanted = [NSMutableSet setWithArray:[tiles valueForKey:@"layer"]];
    if (self.miniPlayerLayer) {
        [wanted addObject:self.miniPlayerLayer];
    }
    if (self.messagesPillLayer) {
        [wanted addObject:self.messagesPillLayer];
    }
    if (self.calendarPillLayer) {
        [wanted addObject:self.calendarPillLayer];
    }
    if (self.weatherPillLayer) {
        [wanted addObject:self.weatherPillLayer];
    }
    if (self.keyboardFocusRingLayer) {
        [wanted addObject:self.keyboardFocusRingLayer];
    }
    NSArray<CALayer *> *existing = [self.hostView.tilesContainerLayer.sublayers copy];
    for (CALayer *sub in existing) {
        if (![wanted containsObject:sub]) {
            [sub removeFromSuperlayer];
        }
    }
    if (self.messagesPillLayer && self.messagesPillLayer.superlayer != self.hostView.tilesContainerLayer) {
        [self.hostView.tilesContainerLayer addSublayer:self.messagesPillLayer];
    }
    if (self.calendarPillLayer && self.calendarPillLayer.superlayer != self.hostView.tilesContainerLayer) {
        [self.hostView.tilesContainerLayer addSublayer:self.calendarPillLayer];
    }
    if (self.weatherPillLayer && self.weatherPillLayer.superlayer != self.hostView.tilesContainerLayer) {
        [self.hostView.tilesContainerLayer addSublayer:self.weatherPillLayer];
    }
    BOOL dark = [self isDarkAppearance];
    BOOL nativeGlass = self.floorView.usesNativeGlassEffectView;
    for (DKTile *t in tiles) {
        if (t.kind == DKTileKindAppGroup && t.usesExternalLiquidGlass != nativeGlass) {
            t.usesExternalLiquidGlass = nativeGlass;
            [t refreshIconForDarkAppearance:dark trashFull:NO];
        }
        if (t.layer.superlayer != self.hostView.tilesContainerLayer) {
            [self.hostView.tilesContainerLayer addSublayer:t.layer];
        }
    }
    if (self.miniPlayerLayer && self.miniPlayerLayer.superlayer != self.hostView.tilesContainerLayer) {
        [self.hostView.tilesContainerLayer addSublayer:self.miniPlayerLayer];
    }
}

- (CGFloat)miniPlayerRevealProgress {
    return (CGFloat)self.miniPlayerSpringPos;
}

- (CGFloat)messagesPillRevealProgress {
    return (CGFloat)self.messagesPillSpringPos;
}

#pragma mark - Inline Messages Unread Avatars Pill Lifecycle

- (void)setMessagesPillVisible:(BOOL)visible {
    double nextTarget = (visible && self.model.preferences.showMessagesPill) ? 1.0 : 0.0;
    if (fabs(self.messagesPillTarget - nextTarget) < 0.001) return;
    self.messagesPillTarget = nextTarget;
    if (NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) {
        self.messagesPillSpringPos = nextTarget;
        self.messagesPillSpringVel = 0.0;
        self.messagesPillLayer.revealProgress = (CGFloat)nextTarget;
        [self applyLiveBadgesAndLayout:NO];
        [self relayoutImmediate];
        return;
    }
    self.lastFrameTimeSec = CACurrentMediaTime();
    [self applyLiveBadgesAndLayout:NO];
    [self wakeupAnimationLoop];
}

- (void)messagesMonitor:(DKMessagesMonitor *)monitor
 didUpdateUnreadThreads:(NSArray<DKUnreadMessageThread *> *)threads {
    (void)monitor;
    self.messagesPillLayer.threads = threads;
    if (threads.count > 0) {
        self.lastMessagesDisplayedCount = threads.count;
    }
    BOOL shouldShow = self.model.preferences.showMessagesPill && (threads.count > 0);
    [self setMessagesPillVisible:shouldShow];
    [self applyLiveBadgesAndLayout:NO];
    [self relayoutImmediate];
}

#pragma mark - Inline Mini Player Lifecycle (Now Playing Show / Track Switch / Smooth Hide)

- (void)setMiniPlayerVisible:(BOOL)visible {
    double nextTarget = (visible && self.model.preferences.showMiniPlayer) ? 1.0 : 0.0;
    if (fabs(self.miniPlayerTarget - nextTarget) < 0.001) return;
    self.miniPlayerTarget = nextTarget;
    self.miniPlayerLayer.closingTransition = (nextTarget < 0.5);
    if (NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) {
        self.miniPlayerSpringPos = nextTarget;
        self.miniPlayerSpringVel = 0.0;
        self.miniPlayerLayer.revealProgress = (CGFloat)nextTarget;
        [self relayoutImmediate];
        return;
    }
    self.lastFrameTimeSec = CACurrentMediaTime();
    [self wakeupAnimationLoop];
}

- (BOOL)isLastMiniPlayerSourceRunningNow {
    if (self.lastMiniPlayerPID > 0) {
        NSRunningApplication *byPID = [NSRunningApplication runningApplicationWithProcessIdentifier:self.lastMiniPlayerPID];
        if (byPID && !byPID.isTerminated) return YES;
    }
    if (self.lastMiniPlayerBundleID.length > 0) {
        NSArray<NSRunningApplication *> *apps = [NSRunningApplication runningApplicationsWithBundleIdentifier:self.lastMiniPlayerBundleID];
        for (NSRunningApplication *a in apps) {
            if (!a.isTerminated) return YES;
        }
    }
    return NO;
}

- (void)scheduleMiniPlayerHideAfterDelay:(NSTimeInterval)delay {
    [self.miniPlayerHideTimer invalidate];
    __weak typeof(self) weakSelf = self;
    self.miniPlayerHideTimer = [NSTimer scheduledTimerWithTimeInterval:MAX(0.05, delay) repeats:NO block:^(NSTimer * _Nonnull timer) {
        (void)timer;
        __strong typeof(weakSelf) s = weakSelf;
        if (!s) return;
        s.miniPlayerHideTimer = nil;
        // Only hide when there is genuinely NO active media item anymore.
        // Paused tracks with valid metadata stay visible so pausing never hides the Mini Player.
        if (!s.nowPlayingMonitor.currentSnapshot || !s.nowPlayingMonitor.currentSnapshot.hasVisibleMetadata) {
            s.lastMiniPlayerBundleID = nil;
            s.lastMiniPlayerPID = 0;
            s.lastMiniPlayerSourceObservedRunning = NO;
            [s setMiniPlayerVisible:NO];
        }
    }];
}

- (void)nowPlayingMonitor:(DKNowPlayingMonitor *)monitor
        didUpdateSnapshot:(nullable DKNowPlayingSnapshot *)snapshot
             trackChanged:(BOOL)trackChanged
                direction:(NSInteger)direction {
    (void)monitor;
    if (!self.model.preferences.showMiniPlayer) {
        [self.miniPlayerHideTimer invalidate];
        self.miniPlayerHideTimer = nil;
        [self setMiniPlayerVisible:NO];
        return;
    }

    if (snapshot && snapshot.hasVisibleMetadata) {
        // Cancel any pending empty-gap hide timer immediately so track switches NEVER flicker!
        [self.miniPlayerHideTimer invalidate];
        self.miniPlayerHideTimer = nil;

        BOOL wasVisible = (self.miniPlayerSpringPos > 0.15);
        BOOL playingChanged = (self.lastMiniPlayerWasPlaying != snapshot.playing);
        self.lastMiniPlayerWasPlaying = snapshot.playing;
        self.lastMiniPlayerBundleID = snapshot.preferredBundleIdentifier;
        self.lastMiniPlayerPID = snapshot.processIdentifier;
        self.lastMiniPlayerSourceObservedRunning = [self isLastMiniPlayerSourceRunningNow];

        [self.miniPlayerLayer applySnapshot:snapshot
                               trackChanged:trackChanged
                                  direction:direction
                                   animated:wasVisible];

        // Keep Mini Player visible for any active media session (both playing AND paused).
        // Only reveal automatically when playing or already visible/resumed with real track data.
        if (snapshot.playing || self.miniPlayerTarget > 0.5 || wasVisible || snapshot.duration > 0.0 || snapshot.elapsedTime > 0.0) {
            [self setMiniPlayerVisible:YES];
        }
        if (snapshot.playing || playingChanged || trackChanged) {
            [self wakeupAnimationLoop];
        }
    } else {
        self.lastMiniPlayerWasPlaying = NO;
        if (self.miniPlayerTarget > 0.5 && !self.miniPlayerHideTimer) {
            // Only fast-collapse if a previously-running player app genuinely terminated;
            // otherwise always hold through track-switch / buffering empty payloads for
            // miniPlayerEmptyGraceDelay (2.8s) so switching tracks never hides & re-appears.
            BOOL sourceDidQuit = (self.lastMiniPlayerSourceObservedRunning && ![self isLastMiniPlayerSourceRunningNow]);
            NSTimeInterval delay = sourceDidQuit ? 0.18 : MAX(0.15, self.miniPlayerEmptyGraceDelay);
            [self scheduleMiniPlayerHideAfterDelay:delay];
        }
    }
}

- (void)miniPlayerMenuPlayPause:(id)sender { (void)sender; [self.nowPlayingMonitor sendCommand:DKMediaCommandTogglePlayPause]; }
- (void)miniPlayerMenuNext:(id)sender      { (void)sender; [self.nowPlayingMonitor sendCommand:DKMediaCommandNextTrack]; }
- (void)miniPlayerMenuPrev:(id)sender      { (void)sender; [self.nowPlayingMonitor sendCommand:DKMediaCommandPreviousTrack]; }
- (void)miniPlayerMenuOpenApp:(id)sender   { (void)sender; [self.nowPlayingMonitor activateSourceApplication]; }
- (void)miniPlayerMenuHide:(id)sender      {
    (void)sender;
    self.model.preferences.showMiniPlayer = NO;
    [self.model.preferences save];
    [self setMiniPlayerVisible:NO];
}

- (NSMenu *)contextMenuForMiniPlayer {
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"Mini Player"];
    DKNowPlayingSnapshot *snap = self.nowPlayingMonitor.currentSnapshot;
    NSString *playTitle = snap.playing ? NSLocalizedString(@"Pause", nil) : NSLocalizedString(@"Play", nil);
    NSMenuItem *pp = [[NSMenuItem alloc] initWithTitle:playTitle action:@selector(miniPlayerMenuPlayPause:) keyEquivalent:@""];
    pp.target = self;
    [menu addItem:pp];

    NSMenuItem *nxt = [[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"Next Track", nil) action:@selector(miniPlayerMenuNext:) keyEquivalent:@""];
    nxt.target = self;
    [menu addItem:nxt];

    NSMenuItem *prv = [[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"Previous Track", nil) action:@selector(miniPlayerMenuPrev:) keyEquivalent:@""];
    prv.target = self;
    [menu addItem:prv];

    if (snap.preferredBundleIdentifier.length > 0) {
        [menu addItem:NSMenuItem.separatorItem];
        NSMenuItem *openIt = [[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"Open", nil) action:@selector(miniPlayerMenuOpenApp:) keyEquivalent:@""];
        openIt.target = self;
        [menu addItem:openIt];
    }

    [menu addItem:NSMenuItem.separatorItem];
    NSMenuItem *hideIt = [[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"Hide Mini Player", nil) action:@selector(miniPlayerMenuHide:) keyEquivalent:@""];
    hideIt.target = self;
    [menu addItem:hideIt];
    return menu;
}

#pragma mark - Exact Apple Fisheye, Freeze & Autohide Transitions

- (BOOL)isMagnificationFrozen {
    return self.contextMenuOpen || self.twoFingerTouchActive || self.stackOpenFreeze || self.appGroupOpenFreeze || self.previewOpenFreeze || self.calendarPeekOpenFreeze || self.weatherPeekOpenFreeze;
}

- (float)currentFishStrength {
    return self.fishAnim.now;
}

- (float)currentFishCenter {
    return self.lastLayout.fishCenter;
}

- (void)freezeFisheyeInPlaceAtScreenPoint:(NSPoint)screenPt {
    double nowMs = CACurrentMediaTime() * 1000.0;
    // Capture exact in-progress scale animation frame and lock it dead still
    DKFloatAnimUpdate(&_fishAnim, nowMs);
    DKFloatAnimSetImmediate(&_fishAnim, _fishAnim.now);
    self.frozenMouseScreenPt = self.pointerInsideDock ? self.lastScreenMouse : screenPt;
    [self.autoHideGraceTimer invalidate];
    self.autoHideGraceTimer = nil;
    [self.autoShowDelayTimer invalidate];
    self.autoShowDelayTimer = nil;
}

- (void)beginContextMenuFreezeForTile:(nullable DKTile *)tile atScreenPoint:(NSPoint)screenPt {
    [self.longPressMenuTimer invalidate];
    self.longPressMenuTimer = nil;
    [self.twoFingerSafetyTimer invalidate];
    self.twoFingerSafetyTimer = nil;
    self.twoFingerTouchActive = NO;

    self.contextMenuOpen = YES;
    self.menuTile = tile;
    [self cancelHoverOverlayTimers];
    [self.windowPreviewController dismissAnimated:NO];
    [self.calendarPeekController dismissAnimated:NO];
    [self.weatherPeekController dismissAnimated:NO];
    [self freezeFisheyeInPlaceAtScreenPoint:screenPt];
    [self.labelWindow hideTooltip];
    self.hoveredTile = nil;
    if (self.stackController.isExpanded) {
        self.stackOpenFreeze = NO;
        [self.stackController dismiss];
    }
    if (self.appGroupController.isExpanded) {
        self.appGroupOpenFreeze = NO;
        [self.appGroupController dismiss];
    }
    if (tile) {
        [tile.layer setPressedDimmed:YES animated:YES];
    }
    [self relayoutImmediate];
}

- (void)endContextMenuFreeze {
    if (!self.contextMenuOpen) return;
    self.contextMenuOpen = NO;
    DKTile *prevTile = self.menuTile;
    self.menuTile = nil;
    if (prevTile) {
        [prevTile.layer setPressedDimmed:NO animated:YES];
    }
    [self reconcilePointerAtScreenPoint:NSEvent.mouseLocation];
}

- (void)reconcilePointerAtScreenPoint:(NSPoint)screenPt {
    [self syncDockWindowMouseCaptureForScreenPoint:screenPt];
    if (self.isMagnificationFrozen) return;
    self.lastScreenMouse = screenPt;
    NSPoint localPt = [self.dockWindow convertPointFromScreen:screenPt];
    BOOL inFloor = [self isLocalPointInFloor:localPt];
    DKTile *hit = [self tileAtLocalPoint:localPt];

    if (inFloor || hit != nil) {
        self.pointerInsideDock = YES;
        [self startFishing];
        [self dockViewMouseMovedAtScreenPoint:screenPt];
    } else {
        self.pointerInsideDock = NO;
        self.hoveredTile = nil;
        [NSCursor.arrowCursor set];
        [self.labelWindow hideTooltip];
        [self stopFishing];
        if (self.model.preferences.autohide) {
            [self startAutoHide];
        }
    }
}

#pragma mark - Exact Dock Click-Through State Machine (Zero Invisible Dead Zones Over Other Apps)

- (NSRect)dockInteractiveScreenRect {
    if (self.autoHideAnim.now > 0.98f) {
        return NSZeroRect;
    }
    DKFloatRect ff = self.lastLayout.floorFrame;
    CGFloat fw = (CGFloat)DKFloatRectWidth(ff);
    CGFloat fh = (CGFloat)DKFloatRectHeight(ff);
    if (fw <= 1.0 || fh <= 1.0) {
        return NSZeroRect;
    }
    NSRect winF = self.dockWindow.frame;
    NSScreen *screen = [self targetScreen];
    NSRect sf = screen ? screen.frame : winF;
    DKOrientation o = self.model.preferences.orientation;

    // Tightly bound the actual visible Liquid Glass bar (tiny 3pt rim tolerance)
    CGFloat x0 = (CGFloat)ff.x0 - 3.0;
    CGFloat x1 = (CGFloat)ff.x1 + 3.0;
    CGFloat y0 = (CGFloat)ff.y0 - 3.0;
    CGFloat y1 = (CGFloat)ff.y1 + 3.0;

    // Flush to docked screen edge for Fitts's Law edge clicks
    if (o == DKOrientationBottom) {
        y0 = MIN(y0, sf.origin.y);
    } else if (o == DKOrientationLeft) {
        x0 = MIN(x0, sf.origin.x);
    } else {
        x1 = MAX(x1, NSMaxX(sf));
    }

    // Expand strictly to enclose live magnified/bouncing tiles & inline pills (NEVER the 337pt empty host box!)
    for (DKTile *t in self.model.allTiles) {
        CGRect tf = t.currentFrame;
        if (CGRectIsEmpty(tf) || tf.size.width < 1.0 || tf.size.height < 1.0) continue;
        CGFloat tx0 = winF.origin.x + CGRectGetMinX(tf) - 2.0;
        CGFloat tx1 = winF.origin.x + CGRectGetMaxX(tf) + 2.0;
        CGFloat ty0 = winF.origin.y + CGRectGetMinY(tf) - 2.0;
        CGFloat ty1 = winF.origin.y + CGRectGetMaxY(tf) + 2.0;
        if (tx0 < x0) x0 = tx0;
        if (tx1 > x1) x1 = tx1;
        if (ty0 < y0) y0 = ty0;
        if (ty1 > y1) y1 = ty1;
    }
    if (self.miniPlayerSpringPos > 0.1 && !CGRectIsEmpty(self.miniPlayerCurrentFrame)) {
        CGRect mf = self.miniPlayerCurrentFrame;
        x0 = MIN(x0, winF.origin.x + CGRectGetMinX(mf) - 2.0);
        x1 = MAX(x1, winF.origin.x + CGRectGetMaxX(mf) + 2.0);
        y0 = MIN(y0, winF.origin.y + CGRectGetMinY(mf) - 2.0);
        y1 = MAX(y1, winF.origin.y + CGRectGetMaxY(mf) + 2.0);
    }
    if (self.messagesPillSpringPos > 0.1 && !CGRectIsEmpty(self.messagesPillCurrentFrame)) {
        CGRect pf = self.messagesPillCurrentFrame;
        x0 = MIN(x0, winF.origin.x + CGRectGetMinX(pf) - 2.0);
        x1 = MAX(x1, winF.origin.x + CGRectGetMaxX(pf) + 2.0);
        y0 = MIN(y0, winF.origin.y + CGRectGetMinY(pf) - 2.0);
        y1 = MAX(y1, winF.origin.y + CGRectGetMaxY(pf) + 2.0);
    }
    if (self.calendarPillSpringPos > 0.1 && !CGRectIsEmpty(self.calendarPillCurrentFrame)) {
        CGRect cf = self.calendarPillCurrentFrame;
        x0 = MIN(x0, winF.origin.x + CGRectGetMinX(cf) - 2.0);
        x1 = MAX(x1, winF.origin.x + CGRectGetMaxX(cf) + 2.0);
        y0 = MIN(y0, winF.origin.y + CGRectGetMinY(cf) - 2.0);
        y1 = MAX(y1, winF.origin.y + CGRectGetMaxY(cf) + 2.0);
    }
    if (self.weatherPillSpringPos > 0.1 && !CGRectIsEmpty(self.weatherPillCurrentFrame)) {
        CGRect wf = self.weatherPillCurrentFrame;
        x0 = MIN(x0, winF.origin.x + CGRectGetMinX(wf) - 2.0);
        x1 = MAX(x1, winF.origin.x + CGRectGetMaxX(wf) + 2.0);
        y0 = MIN(y0, winF.origin.y + CGRectGetMinY(wf) - 2.0);
        y1 = MAX(y1, winF.origin.y + CGRectGetMaxY(wf) + 2.0);
    }
    return NSMakeRect(x0, y0, MAX(0.0, x1 - x0), MAX(0.0, y1 - y0));
}

- (BOOL)shouldDockWindowCaptureMouseAtScreenPoint:(NSPoint)screenPt {
    if (self.autoHideAnim.now > 0.98f) {
        return NO;
    }
    if (self.draggedTile != nil ||
        self.draggedWidgetPill != DKDraggedWidgetPillNone ||
        self.draggingSeparatorResize ||
        self.pressedTile != nil ||
        self.miniPlayerPressedRegion != DKMiniPlayerHitNone ||
        self.pressedMessagesAvatarIndex >= 0 ||
        self.messagesPillBodyPressed ||
        self.calendarPillPressed ||
        self.weatherPillPressed ||
        self.contextMenuOpen) {
        return YES;
    }
    NSRect hitRect = [self dockInteractiveScreenRect];
    if (NSIsEmptyRect(hitRect)) {
        return NO;
    }
    return NSPointInRect(screenPt, hitRect);
}

- (void)syncDockWindowMouseCaptureForScreenPoint:(NSPoint)screenPt {
    BOOL shouldIgnore = ![self shouldDockWindowCaptureMouseAtScreenPoint:screenPt];
    if (self.dockWindow.ignoresMouseEvents != shouldIgnore) {
        self.dockWindow.ignoresMouseEvents = shouldIgnore;
    }
}

- (void)menuDidClose:(NSMenu *)menu {
    (void)menu;
    [self endContextMenuFreeze];
}

- (void)startFishing {
    if (self.isMagnificationFrozen) return;
    DKPreferences *p = self.model.preferences;
    if (!p.magnification || p.largeSize <= p.tileSize || NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) {
        return;
    }
    if (self.fishAnim.to >= 0.999f) return;
    double nowMs = CACurrentMediaTime() * 1000.0;
    double dur = DKFisheyeDurationMs(self.lastLayout.largeSize, self.lastLayout.tileSize, self.lastLayout.currentFish, self.draggedTile != nil);
    DKFloatAnimAnimateTo(&_fishAnim, 1.0f, nowMs, dur);
    [self wakeupAnimationLoop];
}

- (void)stopFishing {
    if (self.isMagnificationFrozen) return;
    if (self.fishAnim.to <= 0.001f && self.fishAnim.now <= 0.001f) return;
    double nowMs = CACurrentMediaTime() * 1000.0;
    double dur = DKFisheyeDurationMs(self.lastLayout.tileSize, self.lastLayout.tileSize, self.lastLayout.currentFish, self.draggedTile != nil);
    DKFloatAnimAnimateTo(&_fishAnim, 0.0f, nowMs, dur);
    [self wakeupAnimationLoop];
}

- (BOOL)effectiveAutoHideEnabled {
    DKPreferences *p = self.model.preferences;
    return p.autohide || (p.hideInFullscreen && self.fullscreenActive);
}

- (BOOL)detectFullscreenWindowOnScreen:(NSScreen *)screen {
    if (!screen) return NO;
    NSScreen *primary = NSScreen.screens.firstObject ?: screen;
    CGFloat primaryH = primary.frame.size.height;
    NSRect sf = screen.frame;
    CGRect screenQ = CGRectMake(sf.origin.x, primaryH - (sf.origin.y + sf.size.height), sf.size.width, sf.size.height);
    pid_t selfPID = NSProcessInfo.processInfo.processIdentifier;

    CFArrayRef list = CGWindowListCopyWindowInfo(
        kCGWindowListOptionOnScreenOnly | kCGWindowListExcludeDesktopElements,
        kCGNullWindowID
    );
    if (!list) return NO;

    NSRunningApplication *front = NSWorkspace.sharedWorkspace.frontmostApplication;
    BOOL found = NO;
    NSArray<NSDictionary *> *wins = (__bridge NSArray<NSDictionary *> *)list;
    for (NSDictionary *w in wins) {
        pid_t ownerPID = (pid_t)[w[(id)kCGWindowOwnerPID] intValue];
        if (ownerPID <= 0 || ownerPID == selfPID) continue;
        if ([w[(id)kCGWindowLayer] integerValue] != 0) continue;
        if ([w[(id)kCGWindowAlpha] doubleValue] < 0.9) continue;

        CGRect b = CGRectZero;
        if (!w[(id)kCGWindowBounds] ||
            !CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)w[(id)kCGWindowBounds], &b)) {
            continue;
        }
        BOOL coversScreen = (fabs(b.origin.x - screenQ.origin.x) <= 2.0 &&
                             fabs(b.origin.y - screenQ.origin.y) <= 2.0 &&
                             fabs(b.size.width - screenQ.size.width) <= 2.0 &&
                             fabs(b.size.height - screenQ.size.height) <= 2.0);
        if (!coversScreen) continue;

        // Filter stock WindowServer/system shells by kCGWindowOwnerName first (zero LaunchServices IPC!)
        NSString *ownerName = [w[(id)kCGWindowOwnerName] isKindOfClass:[NSString class]] ? w[(id)kCGWindowOwnerName] : @"";
        if ([ownerName isEqualToString:@"Dock"] ||
            [ownerName isEqualToString:@"Window Server"] ||
            [ownerName isEqualToString:@"WindowManager"] ||
            [ownerName isEqualToString:@"Control Center"] ||
            [ownerName isEqualToString:@"SystemUIServer"] ||
            [ownerName isEqualToString:@"Notification Center"] ||
            [ownerName isEqualToString:@"loginwindow"] ||
            [ownerName isEqualToString:@"ScreenCapture"]) {
            continue;
        }
        if ([ownerName isEqualToString:@"Finder"]) {
            NSString *winName = [w[(id)kCGWindowName] isKindOfClass:[NSString class]] ? w[(id)kCGWindowName] : @"";
            if (!front || front.processIdentifier != ownerPID || winName.length == 0) {
                continue;
            }
        }
        // Only fall back to NSRunningApplication for non-frontmost ambiguous processes
        if (!front || front.processIdentifier != ownerPID) {
            NSRunningApplication *owner = [NSRunningApplication runningApplicationWithProcessIdentifier:ownerPID];
            NSString *bid = owner.bundleIdentifier ?: @"";
            if ([bid isEqualToString:@"com.apple.dock"] ||
                [bid isEqualToString:@"com.apple.loginwindow"] ||
                [bid isEqualToString:@"com.apple.WindowManager"] ||
                [bid isEqualToString:@"com.apple.controlcenter"] ||
                [bid isEqualToString:@"com.apple.systemuiserver"] ||
                [bid isEqualToString:@"com.apple.notificationcenterui"] ||
                [bid isEqualToString:@"com.apple.screencaptureui"]) {
                continue;
            }
            if ([bid isEqualToString:@"com.apple.finder"]) {
                continue;
            }
        }
        found = YES;
        break;
    }
    CFRelease(list);
    return found;
}

- (void)spaceOrAppChangedForFullscreen:(NSNotification *)note {
    (void)note;
    [self refreshFullscreenState];
    // One follow-up check catches macOS animated Space fullscreen transitions without tight polling
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(350 * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) s = weakSelf;
        if (!s || s.systemAsleepOrLocked || !s.model.preferences.hideInFullscreen) return;
        [s refreshFullscreenState];
    });
}

- (void)refreshFullscreenState {
    BOOL shouldHide = NO;
    if (self.model.observeSystem && self.model.preferences.hideInFullscreen) {
        shouldHide = [self detectFullscreenWindowOnScreen:[self targetScreen]];
    }
    if (shouldHide == self.fullscreenActive) return;
    self.fullscreenActive = shouldHide;

    if (shouldHide) {
        [self.autoShowDelayTimer invalidate];
        self.autoShowDelayTimer = nil;
        [self.labelWindow hideTooltip];
        if (self.windowPreviewController.isVisible) {
            [self.windowPreviewController dismissAnimated:NO];
        }
        if (self.calendarPeekController.isVisible) {
            [self.calendarPeekController dismissAnimated:NO];
        }
        if (self.stackController.isExpanded && self.stackController.openedByHover) {
            [self.stackController dismissAnimated:NO];
        }
        if (!self.pointerInsideDock) {
            [self startAutoHide];
        } else {
            [self scheduleAutoHideIfNeeded];
        }
    } else if (!self.model.preferences.autohide) {
        [self.autoHideGraceTimer invalidate];
        self.autoHideGraceTimer = nil;
        [self startAutoShow];
    }
}

- (void)startAutoShow {
    if (self.autoHideRevealed && self.autoHideAnim.to <= 0.001f) return;
    self.autoHideRevealed = YES;
    double nowMs = CACurrentMediaTime() * 1000.0;
    float totalTravel = self.lastLayout.insets.distanceTop + self.lastLayout.tileSize + self.lastLayout.insets.distanceBottom + self.lastLayout.currentFish;
    double dur = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion
        ? 0.0
        : DKAutoHideDurationMs(self.lastLayout.autoHideOffset, 0.0f, [self.model.preferences effectiveAutoHideSpeedMs]);
    if (totalTravel <= 0.0f) dur = 220.0;
    DKFloatAnimAnimateTo(&_autoHideAnim, 0.0f, nowMs, dur);
    [self wakeupAnimationLoop];
}

- (void)startAutoHide {
    if (![self effectiveAutoHideEnabled]) return;
    if (self.isMagnificationFrozen ||
        self.stackController.isExpanded ||
        self.appGroupController.isExpanded ||
        self.windowPreviewController.isVisible ||
        self.calendarPeekController.isVisible ||
        self.dropShelfController.isVisible ||
        self.draggedTile != nil ||
        self.draggingSeparatorResize) {
        return;
    }
    self.autoHideRevealed = NO;
    double nowMs = CACurrentMediaTime() * 1000.0;
    float totalTravel = self.lastLayout.insets.distanceTop + self.lastLayout.tileSize + self.lastLayout.insets.distanceBottom + self.lastLayout.currentFish;
    double dur = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion
        ? 0.0
        : DKAutoHideDurationMs(self.lastLayout.autoHideOffset, totalTravel, [self.model.preferences effectiveAutoHideSpeedMs]);
    DKFloatAnimAnimateTo(&_autoHideAnim, 1.0f, nowMs, dur);
    [self stopFishing];
    [self.labelWindow hideTooltip];
    [self wakeupAnimationLoop];
}

- (void)setAutoHideEnabled:(BOOL)enabled {
    DKPreferences *p = self.model.preferences;
    if (p.autohide == enabled) return;
    p.autohide = enabled;
    [p save];
    [self actionsDidChangeDockPreferences:self.actions];
}

- (void)toggleAutoHide {
    [self setAutoHideEnabled:!self.model.preferences.autohide];
}

- (void)scheduleAutoHideIfNeeded {
    if (![self effectiveAutoHideEnabled] || !self.autoHideRevealed) return;
    if (self.autoHideGraceTimer) return;
    __weak typeof(self) weakSelf = self;
    self.autoHideGraceTimer = [NSTimer scheduledTimerWithTimeInterval:0.25 repeats:NO block:^(NSTimer * _Nonnull timer) {
        (void)timer;
        __strong typeof(weakSelf) s = weakSelf;
        if (!s) return;
        s.autoHideGraceTimer = nil;
        [s startAutoHide];
    }];
}

- (void)cancelHoverOverlayTimers {
    [self.hoverPreviewDwellTimer invalidate];
    self.hoverPreviewDwellTimer = nil;
    [self.hoverPreviewDismissTimer invalidate];
    self.hoverPreviewDismissTimer = nil;
    [self.stackHoverDwellTimer invalidate];
    self.stackHoverDwellTimer = nil;
    [self.stackHoverDismissTimer invalidate];
    self.stackHoverDismissTimer = nil;
    [self.calendarPeekDwellTimer invalidate];
    self.calendarPeekDwellTimer = nil;
    [self.calendarPeekDismissTimer invalidate];
    self.calendarPeekDismissTimer = nil;
    [self.weatherPeekDwellTimer invalidate];
    self.weatherPeekDwellTimer = nil;
    [self.weatherPeekDismissTimer invalidate];
    self.weatherPeekDismissTimer = nil;
}

- (BOOL)isCalendarTile:(nullable DKTile *)tile {
    if (!tile) return NO;
    if (tile.kind != DKTileKindApplication && tile.kind != DKTileKindRecentApp) return NO;
    if ([tile.bundleIdentifier isEqualToString:@"com.apple.iCal"]) return YES;
    return [tile.path.lastPathComponent isEqualToString:@"Calendar.app"];
}

- (CGFloat)calendarPillRevealProgress {
    return (CGFloat)self.calendarPillSpringPos;
}

- (void)setCalendarPillVisible:(BOOL)visible {
    double target = visible ? 1.0 : 0.0;
    BOOL changed = (fabs(self.calendarPillTarget - target) > 0.01);
    self.calendarPillTarget = target;
    if (NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) {
        self.calendarPillSpringPos = target;
        self.calendarPillSpringVel = 0.0;
        [self relayoutImmediate];
        return;
    }
    if (changed || fabs(self.calendarPillSpringPos - target) > 0.002) {
        [self wakeupAnimationLoop];
        [self relayoutImmediate];
    }
}

- (void)syncCalendarWidgetState {
    DKPreferences *p = self.model.preferences;
    self.calendarPeekController.showCountdown = p.calendarShowCountdown;
    self.calendarPeekController.showLunarDate = p.calendarShowLunarDate;

    self.calendarPillLayer.showCountdown = p.calendarShowCountdown;
    self.calendarPillLayer.showLunarDate = p.calendarShowLunarDate;
    self.calendarPillLayer.referenceDate = NSDate.date;
    self.calendarPillLayer.hasCalendarAccess = ([DKCalendarPeekController hasCalendarAccess] || self.calendarPeekController.hasInjectedTestEvents);
    self.calendarPillLayer.todayEvents = self.calendarPeekController.todayEvents;

    BOOL wantInline = p.showCalendarWidget && (p.calendarDisplayStyle == DKCalendarDisplayStyleInlineDock);
    if (!p.showCalendarWidget && self.calendarPeekController.isVisible) {
        [self.calendarPeekController dismissAnimated:YES];
    }
    if (wantInline && self.model.observeSystem) {
        [self.calendarPeekController startInlineMonitoring];
    } else if (!wantInline) {
        [self.calendarPeekController stopInlineMonitoring];
    }
    [self setCalendarPillVisible:wantInline];
}

- (void)presentCalendarPeekForTile:(DKTile *)tile {
    if (![self isCalendarTile:tile]) return;
    if (!self.model.preferences.showCalendarWidget) return;
    if (self.appGroupController.isExpanded) return;
    NSScreen *screen = [self targetScreen];
    if (!screen) return;
    self.calendarPeekController.showCountdown = self.model.preferences.calendarShowCountdown;
    self.calendarPeekController.showLunarDate = self.model.preferences.calendarShowLunarDate;
    if (self.windowPreviewController.isVisible) {
        [self.windowPreviewController dismissAnimated:NO];
    }
    if (self.weatherPeekController.isVisible) {
        [self.weatherPeekController dismissAnimated:NO];
    }
    if (self.stackController.isExpanded && self.stackController.openedByHover) {
        [self.stackController dismissAnimated:YES];
    }
    [self.labelWindow hideTooltip];
    NSRect winF = self.dockWindow.frame;
    NSRect screenTile = NSOffsetRect(tile.currentFrame, winF.origin.x, winF.origin.y);
    [self.calendarPeekController showForTile:tile
                            anchorScreenRect:screenTile
                                 orientation:self.model.preferences.orientation
                                      screen:screen];
}

- (void)presentCalendarPeekAtScreenRect:(NSRect)anchorRect tile:(nullable DKTile *)tile {
    if (!self.model.preferences.showCalendarWidget) return;
    if (self.appGroupController.isExpanded) return;
    NSScreen *screen = [self targetScreen];
    if (!screen) return;
    self.calendarPeekController.showCountdown = self.model.preferences.calendarShowCountdown;
    self.calendarPeekController.showLunarDate = self.model.preferences.calendarShowLunarDate;
    if (self.windowPreviewController.isVisible) {
        [self.windowPreviewController dismissAnimated:NO];
    }
    if (self.weatherPeekController.isVisible) {
        [self.weatherPeekController dismissAnimated:NO];
    }
    [self.labelWindow hideTooltip];
    [self.calendarPeekController showForTile:tile
                            anchorScreenRect:anchorRect
                                 orientation:self.model.preferences.orientation
                                      screen:screen];
}

- (void)scheduleCalendarPeekForTile:(DKTile *)tile {
    [self.calendarPeekDwellTimer invalidate];
    self.calendarPeekDwellTimer = nil;
    if (!self.model.preferences.showCalendarWidget) return;
    if (self.model.preferences.calendarDisplayStyle != DKCalendarDisplayStylePopover) return;
    if (![self isCalendarTile:tile]) return;
    if (self.stackController.isExpanded && !self.stackController.openedByHover) return;
    if (self.appGroupController.isExpanded) return;
    if (self.calendarPeekController.isVisible && self.calendarPeekController.activeTile == tile) {
        [self.calendarPeekDismissTimer invalidate];
        self.calendarPeekDismissTimer = nil;
        return;
    }

    __weak typeof(self) weakSelf = self;
    __weak DKTile *weakTile = tile;
    self.calendarPeekDwellTimer = [NSTimer scheduledTimerWithTimeInterval:0.28 repeats:NO block:^(NSTimer * _Nonnull timer) {
        (void)timer;
        __strong typeof(weakSelf) s = weakSelf;
        DKTile *t = weakTile;
        if (!s || !t) return;
        s.calendarPeekDwellTimer = nil;
        if (s.hoveredTile != t || s.isMagnificationFrozen || s.draggedTile != nil || s.autoHideAnim.now > 0.2f) {
            return;
        }
        [s presentCalendarPeekForTile:t];
    }];
}

- (void)scheduleCalendarPeekDismiss {
    if (!self.calendarPeekController.isVisible) return;
    [self.calendarPeekDismissTimer invalidate];
    __weak typeof(self) weakSelf = self;
    self.calendarPeekDismissTimer = [NSTimer scheduledTimerWithTimeInterval:0.22 repeats:NO block:^(NSTimer * _Nonnull timer) {
        (void)timer;
        __strong typeof(weakSelf) s = weakSelf;
        if (!s) return;
        s.calendarPeekDismissTimer = nil;
        NSPoint loc = NSEvent.mouseLocation;
        if ([s.calendarPeekController containsOrBridgesScreenPoint:loc]) {
            return;
        }
        if (s.hoveredTile && s.hoveredTile == s.calendarPeekController.activeTile && s.pointerInsideDock) {
            return;
        }
        [s.calendarPeekController dismissAnimated:YES];
    }];
}

#pragma mark - Weather Inline Pill & Liquid Glass Popover

- (BOOL)isWeatherTile:(nullable DKTile *)tile {
    if (!tile) return NO;
    if (tile.kind != DKTileKindApplication && tile.kind != DKTileKindRecentApp) return NO;
    if ([tile.bundleIdentifier isEqualToString:@"com.apple.weather"]) return YES;
    return [tile.path.lastPathComponent isEqualToString:@"Weather.app"];
}

- (CGFloat)weatherPillRevealProgress {
    return (CGFloat)self.weatherPillSpringPos;
}

- (void)setWeatherPillVisible:(BOOL)visible {
    double target = visible ? 1.0 : 0.0;
    BOOL changed = (fabs(self.weatherPillTarget - target) > 0.01);
    self.weatherPillTarget = target;
    if (NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) {
        self.weatherPillSpringPos = target;
        self.weatherPillSpringVel = 0.0;
        [self relayoutImmediate];
        return;
    }
    if (changed || fabs(self.weatherPillSpringPos - target) > 0.002) {
        [self wakeupAnimationLoop];
        [self relayoutImmediate];
    }
}

- (void)syncWeatherWidgetState {
    DKPreferences *p = self.model.preferences;
    self.weatherMonitor.tempUnit = p.weatherTempUnit;
    [self.weatherMonitor applyCustomCity:(p.weatherCustomCity ?: @"")
                                latitude:p.weatherCustomLatitude
                               longitude:p.weatherCustomLongitude];
    self.weatherPeekController.tempUnit = p.weatherTempUnit;
    self.weatherPillLayer.tempUnit = p.weatherTempUnit;
    self.weatherPillLayer.snapshot = self.weatherMonitor.currentSnapshot;
    if (self.weatherPeekController.isVisible) {
        [self.weatherPeekController updateWithSnapshot:self.weatherMonitor.currentSnapshot];
    }

    BOOL wantInline = p.showWeatherWidget && (p.weatherDisplayStyle == DKWeatherDisplayStyleInlineDock);
    if (!p.showWeatherWidget && self.weatherPeekController.isVisible) {
        [self.weatherPeekController dismissAnimated:YES];
    }
    if (p.showWeatherWidget && self.model.observeSystem) {
        [self.weatherMonitor start];
    } else if (!p.showWeatherWidget) {
        [self.weatherMonitor stop];
    }
    [self setWeatherPillVisible:wantInline];
}

- (void)weatherMonitor:(DKWeatherMonitor *)monitor didUpdateSnapshot:(nullable DKWeatherSnapshot *)snapshot {
    (void)monitor;
    self.weatherPillLayer.tempUnit = self.model.preferences.weatherTempUnit;
    self.weatherPillLayer.snapshot = snapshot;
    if (self.weatherPeekController.isVisible) {
        self.weatherPeekController.tempUnit = self.model.preferences.weatherTempUnit;
        [self.weatherPeekController updateWithSnapshot:snapshot];
    }
    [self relayoutImmediate];
}

- (void)presentWeatherPeekAtScreenRect:(NSRect)anchorRect tile:(nullable DKTile *)tile {
    if (!self.model.preferences.showWeatherWidget) return;
    if (self.appGroupController.isExpanded) return;
    NSScreen *screen = [self targetScreen];
    if (!screen) return;
    self.weatherPeekController.tempUnit = self.model.preferences.weatherTempUnit;
    if (self.windowPreviewController.isVisible) {
        [self.windowPreviewController dismissAnimated:NO];
    }
    if (self.calendarPeekController.isVisible) {
        [self.calendarPeekController dismissAnimated:NO];
    }
    if (self.weatherPeekController.isVisible) {
        [self.weatherPeekController dismissAnimated:NO];
    }
    if (self.stackController.isExpanded && self.stackController.openedByHover) {
        [self.stackController dismissAnimated:YES];
    }
    [self.labelWindow hideTooltip];
    [self.weatherPeekController showForTile:tile
                           anchorScreenRect:anchorRect
                                orientation:self.model.preferences.orientation
                                     screen:screen
                                   snapshot:self.weatherMonitor.currentSnapshot];
}

- (void)presentWeatherPeekForTile:(nullable DKTile *)tile {
    if (!self.model.preferences.showWeatherWidget) return;
    NSRect winF = self.dockWindow.frame;
    if (tile && !CGRectIsEmpty(tile.currentFrame)) {
        NSRect screenTile = NSOffsetRect(tile.currentFrame, winF.origin.x, winF.origin.y);
        [self presentWeatherPeekAtScreenRect:screenTile tile:tile];
    } else if (self.weatherPillSpringPos > 0.35 && !CGRectIsEmpty(self.weatherPillCurrentFrame)) {
        NSRect pillScr = NSOffsetRect(NSRectFromCGRect(self.weatherPillCurrentFrame), winF.origin.x, winF.origin.y);
        [self presentWeatherPeekAtScreenRect:pillScr tile:[self.model tileForBundleIdentifier:@"com.apple.weather"]];
    } else {
        NSScreen *screen = [self targetScreen];
        if (!screen) return;
        NSRect fallbackAnchor = NSMakeRect(NSMidX(winF) - 30.0, NSMinY(winF), 60.0, 60.0);
        [self presentWeatherPeekAtScreenRect:fallbackAnchor tile:tile];
    }
}

- (void)scheduleWeatherPeekForTile:(DKTile *)tile {
    [self.weatherPeekDwellTimer invalidate];
    self.weatherPeekDwellTimer = nil;
    if (!self.model.preferences.showWeatherWidget) return;
    if (self.model.preferences.weatherDisplayStyle != DKWeatherDisplayStylePopover) return;
    if (![self isWeatherTile:tile]) return;
    if (self.stackController.isExpanded && !self.stackController.openedByHover) return;
    if (self.appGroupController.isExpanded) return;
    if (self.weatherPeekController.isVisible && self.weatherPeekController.activeTile == tile) {
        [self.weatherPeekDismissTimer invalidate];
        self.weatherPeekDismissTimer = nil;
        return;
    }

    __weak typeof(self) weakSelf = self;
    __weak DKTile *weakTile = tile;
    self.weatherPeekDwellTimer = [NSTimer scheduledTimerWithTimeInterval:0.28 repeats:NO block:^(NSTimer * _Nonnull timer) {
        (void)timer;
        __strong typeof(weakSelf) s = weakSelf;
        DKTile *t = weakTile;
        if (!s || !t) return;
        s.weatherPeekDwellTimer = nil;
        if (s.hoveredTile != t || s.isMagnificationFrozen || s.draggedTile != nil || s.autoHideAnim.now > 0.2f) {
            return;
        }
        [s presentWeatherPeekForTile:t];
    }];
}

- (void)scheduleWeatherPeekDismiss {
    if (!self.weatherPeekController.isVisible) return;
    [self.weatherPeekDismissTimer invalidate];
    __weak typeof(self) weakSelf = self;
    self.weatherPeekDismissTimer = [NSTimer scheduledTimerWithTimeInterval:0.22 repeats:NO block:^(NSTimer * _Nonnull timer) {
        (void)timer;
        __strong typeof(weakSelf) s = weakSelf;
        if (!s) return;
        s.weatherPeekDismissTimer = nil;
        NSPoint loc = NSEvent.mouseLocation;
        if ([s.weatherPeekController containsOrBridgesScreenPoint:loc]) {
            return;
        }
        if (s.hoveredTile && s.hoveredTile == s.weatherPeekController.activeTile && s.pointerInsideDock) {
            return;
        }
        [s.weatherPeekController dismissAnimated:YES];
    }];
}

- (void)presentHoverWindowPreviewForTile:(DKTile *)tile {
    if (!tile || tile.kind != DKTileKindApplication || !tile.running || tile.processPID <= 0) return;
    if (self.appGroupController.isExpanded) return;
    NSScreen *screen = [self targetScreen];
    if (!screen) return;
    if (self.stackController.isExpanded && self.stackController.openedByHover) {
        [self.stackController dismissAnimated:YES];
    }
    NSRect winF = self.dockWindow.frame;
    NSRect screenTile = NSOffsetRect(tile.currentFrame, winF.origin.x, winF.origin.y);
    [self.windowPreviewController showPreviewForTile:tile
                                    anchorScreenRect:screenTile
                                         orientation:self.model.preferences.orientation
                                              screen:screen
                                     minimizeManager:self.windowMinimizeManager];
}

- (void)scheduleHoverPreviewForTile:(DKTile *)tile {
    [self.hoverPreviewDwellTimer invalidate];
    self.hoverPreviewDwellTimer = nil;
    if (!self.model.preferences.showWindowPreviews) return;
    if (!tile || tile.kind != DKTileKindApplication || !tile.running || tile.processPID <= 0) return;
    if (self.stackController.isExpanded && !self.stackController.openedByHover) return;
    if (self.windowPreviewController.isVisible && self.windowPreviewController.activeTile == tile) {
        [self.hoverPreviewDismissTimer invalidate];
        self.hoverPreviewDismissTimer = nil;
        return;
    }

    NSTimeInterval delay = self.windowPreviewController.isVisible ? 0.06 : 0.24;
    __weak typeof(self) weakSelf = self;
    __weak DKTile *weakTile = tile;
    self.hoverPreviewDwellTimer = [NSTimer scheduledTimerWithTimeInterval:delay repeats:NO block:^(NSTimer * _Nonnull timer) {
        (void)timer;
        __strong typeof(weakSelf) s = weakSelf;
        DKTile *t = weakTile;
        if (!s || !t) return;
        s.hoverPreviewDwellTimer = nil;
        if (s.hoveredTile != t || s.isMagnificationFrozen || s.draggedTile != nil || s.autoHideAnim.now > 0.2f) {
            return;
        }
        [s presentHoverWindowPreviewForTile:t];
    }];
}

- (void)scheduleHoverPreviewDismiss {
    if (!self.windowPreviewController.isVisible) return;
    [self.hoverPreviewDismissTimer invalidate];
    __weak typeof(self) weakSelf = self;
    self.hoverPreviewDismissTimer = [NSTimer scheduledTimerWithTimeInterval:0.18 repeats:NO block:^(NSTimer * _Nonnull timer) {
        (void)timer;
        __strong typeof(weakSelf) s = weakSelf;
        if (!s) return;
        s.hoverPreviewDismissTimer = nil;
        NSPoint loc = NSEvent.mouseLocation;
        if ([s.windowPreviewController containsOrBridgesScreenPoint:loc]) {
            return;
        }
        if (s.hoveredTile && s.hoveredTile == s.windowPreviewController.activeTile && s.pointerInsideDock) {
            return;
        }
        [s.windowPreviewController dismissAnimated:YES];
    }];
}

- (void)scheduleHoverStackForTile:(DKTile *)tile {
    [self.stackHoverDwellTimer invalidate];
    self.stackHoverDwellTimer = nil;
    if (!self.model.preferences.stackHoverToOpen) return;
    if (!tile || tile.kind != DKTileKindFolder || tile.path.length == 0) return;
    if (self.stackController.isExpanded && self.stackController.activeTile == tile) {
        [self.stackHoverDismissTimer invalidate];
        self.stackHoverDismissTimer = nil;
        return;
    }

    __weak typeof(self) weakSelf = self;
    __weak DKTile *weakTile = tile;
    self.stackHoverDwellTimer = [NSTimer scheduledTimerWithTimeInterval:0.36 repeats:NO block:^(NSTimer * _Nonnull timer) {
        (void)timer;
        __strong typeof(weakSelf) s = weakSelf;
        DKTile *t = weakTile;
        if (!s || !t) return;
        s.stackHoverDwellTimer = nil;
        if (s.hoveredTile != t || s.isMagnificationFrozen || s.draggedTile != nil || s.autoHideAnim.now > 0.2f) {
            return;
        }
        NSScreen *screen = [s targetScreen];
        if (!screen) return;
        [s.windowPreviewController dismissAnimated:NO];
        [s.labelWindow hideTooltip];
        NSRect wf = s.dockWindow.frame;
        NSRect sr = NSOffsetRect(t.currentFrame, wf.origin.x, wf.origin.y);
        [s.stackController openStackForTile:t
                           anchorScreenRect:sr
                                orientation:s.model.preferences.orientation
                                     screen:screen
                              pinnedByClick:NO];
    }];
}

- (void)scheduleHoverStackDismiss {
    if (!self.stackController.isExpanded || !self.stackController.openedByHover) return;
    [self.stackHoverDismissTimer invalidate];
    __weak typeof(self) weakSelf = self;
    self.stackHoverDismissTimer = [NSTimer scheduledTimerWithTimeInterval:0.24 repeats:NO block:^(NSTimer * _Nonnull timer) {
        (void)timer;
        __strong typeof(weakSelf) s = weakSelf;
        if (!s) return;
        s.stackHoverDismissTimer = nil;
        if (!s.stackController.isExpanded || !s.stackController.openedByHover) return;
        NSPoint loc = NSEvent.mouseLocation;
        if ([s.stackController containsOrBridgesScreenPoint:loc]) {
            return;
        }
        if (s.hoveredTile && s.hoveredTile == s.stackController.activeTile && s.pointerInsideDock) {
            return;
        }
        [s.stackController dismissAnimated:YES];
    }];
}

- (BOOL)isPointAtAutohideTriggerEdge:(NSPoint)screenPt screen:(NSScreen *)screen {
    NSRect sf = screen.frame;
    DKOrientation o = self.model.preferences.orientation;
    CGFloat edgeTol = 4.0;
    if (o == DKOrientationBottom) {
        return (screenPt.y <= sf.origin.y + edgeTol) && (screenPt.x >= sf.origin.x && screenPt.x <= NSMaxX(sf));
    } else if (o == DKOrientationLeft) {
        return (screenPt.x <= sf.origin.x + edgeTol) && (screenPt.y >= sf.origin.y && screenPt.y <= NSMaxY(sf));
    } else {
        return (screenPt.x >= NSMaxX(sf) - edgeTol) && (screenPt.y >= sf.origin.y && screenPt.y <= NSMaxY(sf));
    }
}

- (void)handleGlobalMouseMoved:(NSPoint)screenPt {
    // Always sync click-through FIRST (even while magnification is frozen for Fan Stack / Hover Preview!)
    // so transparent regions above/beside the Dock NEVER block clicks in Qishui, Safari, or other apps.
    [self syncDockWindowMouseCaptureForScreenPoint:screenPt];
    if (self.appGroupController.isExpanded) {
        [self.appGroupController updateRadialMousePassthroughAtScreenPoint:screenPt];
    }

    if (self.isMagnificationFrozen) {
        if (self.previewOpenFreeze && ![self.windowPreviewController containsOrBridgesScreenPoint:screenPt]) {
            self.previewOpenFreeze = NO;
            [self scheduleHoverPreviewDismiss];
        } else if (self.calendarPeekOpenFreeze && ![self.calendarPeekController containsOrBridgesScreenPoint:screenPt]) {
            self.calendarPeekOpenFreeze = NO;
            [self scheduleCalendarPeekDismiss];
        } else if (self.weatherPeekOpenFreeze && ![self.weatherPeekController containsOrBridgesScreenPoint:screenPt]) {
            self.weatherPeekOpenFreeze = NO;
            [self scheduleWeatherPeekDismiss];
        } else {
            return;
        }
    }
    self.lastScreenMouse = screenPt;
    NSScreen *screen = [self targetScreen];
    if (!screen) return;

    // Multi-monitor Dock switching: pushing the pointer against the trigger edge of another
    // display moves Cove there and immediately re-evaluates per-display fullscreen state.
    if (NSScreen.screens.count > 1 &&
        !self.draggedTile &&
        !self.draggingSeparatorResize &&
        !self.stackController.isExpanded &&
        !self.appGroupController.isExpanded &&
        !self.windowPreviewController.isVisible &&
        !self.calendarPeekController.isVisible &&
        !self.weatherPeekController.isVisible &&
        !self.dropShelfController.isVisible) {
        NSScreen *pointerScreen = [self screenAtPoint:screenPt];
        if (pointerScreen && pointerScreen != screen &&
            [self isPointAtAutohideTriggerEdge:screenPt screen:pointerScreen]) {
            self.preferredScreen = pointerScreen;
            screen = pointerScreen;
            [self refreshFullscreenState];
            [self relayoutImmediate];
            if ([self effectiveAutoHideEnabled] && !self.autoHideRevealed) {
                [self startAutoShow];
            }
        }
    }

    NSRect interactiveRect = [self dockInteractiveScreenRect];
    BOOL inPreviewBridge = [self.windowPreviewController containsOrBridgesScreenPoint:screenPt];
    BOOL inStackBridge = [self.stackController containsOrBridgesScreenPoint:screenPt];
    BOOL inCalendarBridge = [self.calendarPeekController containsOrBridgesScreenPoint:screenPt];
    BOOL inWeatherBridge = [self.weatherPeekController containsOrBridgesScreenPoint:screenPt];

    if ([self effectiveAutoHideEnabled]) {
        if (!self.autoHideRevealed) {
            if ([self isPointAtAutohideTriggerEdge:screenPt screen:screen]) {
                if (!self.autoShowDelayTimer) {
                    NSTimeInterval delay = MAX(0.0, (NSTimeInterval)self.model.preferences.autohideDelay);
                    __weak typeof(self) weakSelf = self;
                    self.autoShowDelayTimer = [NSTimer scheduledTimerWithTimeInterval:delay repeats:NO block:^(NSTimer * _Nonnull timer) {
                        (void)timer;
                        __strong typeof(weakSelf) s = weakSelf;
                        if (!s) return;
                        s.autoShowDelayTimer = nil;
                        if ([s isPointAtAutohideTriggerEdge:NSEvent.mouseLocation screen:s.targetScreen]) {
                            [s startAutoShow];
                        }
                    }];
                }
            } else {
                [self.autoShowDelayTimer invalidate];
                self.autoShowDelayTimer = nil;
            }
            return;
        } else {
            if (NSPointInRect(screenPt, interactiveRect) ||
                [self isPointAtAutohideTriggerEdge:screenPt screen:screen] ||
                inPreviewBridge ||
                inStackBridge ||
                inCalendarBridge ||
                inWeatherBridge ||
                self.dropShelfController.isVisible) {
                [self.autoHideGraceTimer invalidate];
                self.autoHideGraceTimer = nil;
            } else {
                [self scheduleAutoHideIfNeeded];
            }
        }
    }

    if (NSPointInRect(screenPt, interactiveRect)) {
        [self dockViewMouseMovedAtScreenPoint:screenPt];
    } else if (inPreviewBridge || inStackBridge || inCalendarBridge || inWeatherBridge) {
        // Keep preview/stack/calendar/weather alive smoothly across the pointer bridge without jittering Dock icons
        [self.labelWindow hideTooltip];
    } else {
        if (self.windowPreviewController.isVisible) {
            [self scheduleHoverPreviewDismiss];
        }
        if (self.calendarPeekController.isVisible) {
            [self scheduleCalendarPeekDismiss];
        }
        if (self.weatherPeekController.isVisible) {
            [self scheduleWeatherPeekDismiss];
        }
        if (self.stackController.isExpanded && self.stackController.openedByHover) {
            [self scheduleHoverStackDismiss];
        }
        if (self.pointerInsideDock) {
            [self dockViewMouseExited];
        }
    }
}

#pragma mark - Master Frame Update & Render (Mirrors DockBar.updateWithContext)

- (void)onDisplayLinkTick:(CADisplayLink *)link {
    (void)link;
    [self renderFrameAtMs:CACurrentMediaTime() * 1000.0];
}

- (void)relayoutImmediate {
    [self renderFrameAtMs:CACurrentMediaTime() * 1000.0];
}

- (void)renderFrameAtMs:(double)nowMs {
    NSScreen *screen = [self targetScreen];
    if (!screen) return;

    double nowSec = nowMs / 1000.0;
    double dt = (self.lastFrameTimeSec > 0.0) ? (nowSec - self.lastFrameTimeSec) : (1.0 / 60.0);
    if (dt < 0.001 || dt > 0.05) dt = 1.0 / 60.0;
    self.lastFrameTimeSec = nowSec;

    BOOL anyAnimating = NO;
    if (!DKFloatAnimUpdate(&_fishAnim, nowMs)) anyAnimating = YES;
    if (!DKFloatAnimUpdate(&_autoHideAnim, nowMs)) anyAnimating = YES;

    // Advance silky critically-damped 2nd-order spring for Mini Player reveal / collapse (zero overshoot, zero jitter!)
    if (fabs(self.miniPlayerSpringPos - self.miniPlayerTarget) > 0.0008 || fabs(self.miniPlayerSpringVel) > 0.002) {
        BOOL opening = (self.miniPlayerTarget > 0.5);
        double stiffness = opening ? 210.0 : 185.0;
        double damping   = opening ? 28.5  : 28.0; // critically damped: silky smooth glide with zero back-and-forth jitter
        double subDt = dt / 4.0;
        for (int step = 0; step < 4; ++step) {
            double force = -stiffness * (self.miniPlayerSpringPos - self.miniPlayerTarget) - damping * self.miniPlayerSpringVel;
            self.miniPlayerSpringVel += force * subDt;
            self.miniPlayerSpringPos += self.miniPlayerSpringVel * subDt;
        }
        if (self.miniPlayerSpringPos < 0.0) {
            self.miniPlayerSpringPos = 0.0;
            if (self.miniPlayerTarget <= 0.001) self.miniPlayerSpringVel = 0.0;
        } else if (self.miniPlayerSpringPos > 1.0) {
            self.miniPlayerSpringPos = 1.0;
            if (self.miniPlayerTarget >= 0.999) self.miniPlayerSpringVel = 0.0;
        }
        if (fabs(self.miniPlayerSpringPos - self.miniPlayerTarget) < 0.0012 && fabs(self.miniPlayerSpringVel) < 0.003) {
            self.miniPlayerSpringPos = self.miniPlayerTarget;
            self.miniPlayerSpringVel = 0.0;
        } else {
            anyAnimating = YES;
        }
    }

    // Passive Mini Player visual ticks (marquee scroll, 1s timestamp, scrub bar) are decoupled from
    // the 120Hz full-Dock layout loop so playing music never forces 120fps Dock geometry rebuilds!
    BOOL miniPlayerNeedsVisualTick = [self.miniPlayerLayer tickVisualsWithDeltaSeconds:dt];
    self.lastMiniPlayerVisualTickSec = nowSec;

    // Advance critically-damped spring for inline Messages unread avatars pill
    if (fabs(self.messagesPillSpringPos - self.messagesPillTarget) > 0.0008 || fabs(self.messagesPillSpringVel) > 0.002) {
        BOOL opening = (self.messagesPillTarget > 0.5);
        double stiffness = opening ? 210.0 : 185.0;
        double damping   = opening ? 28.5  : 28.0;
        double subDt = dt / 4.0;
        for (int step = 0; step < 4; ++step) {
            double force = -stiffness * (self.messagesPillSpringPos - self.messagesPillTarget) - damping * self.messagesPillSpringVel;
            self.messagesPillSpringVel += force * subDt;
            self.messagesPillSpringPos += self.messagesPillSpringVel * subDt;
        }
        if (self.messagesPillSpringPos < 0.0) {
            self.messagesPillSpringPos = 0.0;
            if (self.messagesPillTarget <= 0.001) self.messagesPillSpringVel = 0.0;
        } else if (self.messagesPillSpringPos > 1.0) {
            self.messagesPillSpringPos = 1.0;
            if (self.messagesPillTarget >= 0.999) self.messagesPillSpringVel = 0.0;
        }
        if (fabs(self.messagesPillSpringPos - self.messagesPillTarget) < 0.0012 && fabs(self.messagesPillSpringVel) < 0.003) {
            self.messagesPillSpringPos = self.messagesPillTarget;
            self.messagesPillSpringVel = 0.0;
        } else {
            anyAnimating = YES;
        }
    }

    // Advance critically-damped spring for inline Calendar Liquid Glass capsule
    if (fabs(self.calendarPillSpringPos - self.calendarPillTarget) > 0.0008 || fabs(self.calendarPillSpringVel) > 0.002) {
        BOOL opening = (self.calendarPillTarget > 0.5);
        double stiffness = opening ? 210.0 : 185.0;
        double damping   = opening ? 28.5  : 28.0;
        double subDt = dt / 4.0;
        for (int step = 0; step < 4; ++step) {
            double force = -stiffness * (self.calendarPillSpringPos - self.calendarPillTarget) - damping * self.calendarPillSpringVel;
            self.calendarPillSpringVel += force * subDt;
            self.calendarPillSpringPos += self.calendarPillSpringVel * subDt;
        }
        if (self.calendarPillSpringPos < 0.0) {
            self.calendarPillSpringPos = 0.0;
            if (self.calendarPillTarget <= 0.001) self.calendarPillSpringVel = 0.0;
        } else if (self.calendarPillSpringPos > 1.0) {
            self.calendarPillSpringPos = 1.0;
            if (self.calendarPillTarget >= 0.999) self.calendarPillSpringVel = 0.0;
        }
        if (fabs(self.calendarPillSpringPos - self.calendarPillTarget) < 0.0012 && fabs(self.calendarPillSpringVel) < 0.003) {
            self.calendarPillSpringPos = self.calendarPillTarget;
            self.calendarPillSpringVel = 0.0;
        } else {
            anyAnimating = YES;
        }
    }

    // Advance critically-damped spring for inline Weather Liquid Glass pill
    if (fabs(self.weatherPillSpringPos - self.weatherPillTarget) > 0.0008 || fabs(self.weatherPillSpringVel) > 0.002) {
        BOOL opening = (self.weatherPillTarget > 0.5);
        double stiffness = opening ? 210.0 : 185.0;
        double damping   = opening ? 28.5  : 28.0;
        double subDt = dt / 4.0;
        for (int step = 0; step < 4; ++step) {
            double force = -stiffness * (self.weatherPillSpringPos - self.weatherPillTarget) - damping * self.weatherPillSpringVel;
            self.weatherPillSpringVel += force * subDt;
            self.weatherPillSpringPos += self.weatherPillSpringVel * subDt;
        }
        if (self.weatherPillSpringPos < 0.0) {
            self.weatherPillSpringPos = 0.0;
            if (self.weatherPillTarget <= 0.001) self.weatherPillSpringVel = 0.0;
        } else if (self.weatherPillSpringPos > 1.0) {
            self.weatherPillSpringPos = 1.0;
            if (self.weatherPillTarget >= 0.999) self.weatherPillSpringVel = 0.0;
        }
        if (fabs(self.weatherPillSpringPos - self.weatherPillTarget) < 0.0012 && fabs(self.weatherPillSpringVel) < 0.003) {
            self.weatherPillSpringPos = self.weatherPillTarget;
            self.weatherPillSpringVel = 0.0;
        } else {
            anyAnimating = YES;
        }
    }

    // Advance critically-damped spring for live external drag-to-pin gap opening
    if (fabs(self.externalDragGapSpringPos - self.externalDragGapTarget) > 0.0008 || fabs(self.externalDragGapSpringVel) > 0.002) {
        double stiffness = 240.0;
        double damping   = 30.0;
        double subDt = dt / 4.0;
        for (int step = 0; step < 4; ++step) {
            double force = -stiffness * (self.externalDragGapSpringPos - self.externalDragGapTarget) - damping * self.externalDragGapSpringVel;
            self.externalDragGapSpringVel += force * subDt;
            self.externalDragGapSpringPos += self.externalDragGapSpringVel * subDt;
        }
        if (self.externalDragGapSpringPos < 0.0) {
            self.externalDragGapSpringPos = 0.0;
            if (self.externalDragGapTarget <= 0.001) self.externalDragGapSpringVel = 0.0;
        } else if (self.externalDragGapSpringPos > 1.0) {
            self.externalDragGapSpringPos = 1.0;
            if (self.externalDragGapTarget >= 0.999) self.externalDragGapSpringVel = 0.0;
        }
        if (fabs(self.externalDragGapSpringPos - self.externalDragGapTarget) < 0.0012 && fabs(self.externalDragGapSpringVel) < 0.003) {
            self.externalDragGapSpringPos = self.externalDragGapTarget;
            self.externalDragGapSpringVel = 0.0;
            if (self.externalDragGapTarget <= 0.001) {
                self.externalDragGapActive = NO;
            }
        } else {
            anyAnimating = YES;
        }
    }

    // Pause live 1-second Clock updates while asleep/locked or completely auto-hidden to keep 0% idle CPU
    [self.model setLiveClockPaused:(self.systemAsleepOrLocked || self.autoHideAnim.now >= 0.99f)];

    NSArray<DKTile *> *tiles = self.model.allTiles;
    size_t count = tiles.count;
    if (count == 0) return;

    DKPreferences *prefs = self.model.preferences;
    BOOL includeMiniPlayer = prefs.showMiniPlayer && (self.miniPlayerSpringPos > 0.002 || self.miniPlayerTarget > 0.5);
    float mpSqueeze = (float)fmin(1.0, fmax(0.0, self.miniPlayerSpringPos));

    BOOL includeDragGap = (self.externalDragGapActive || self.externalDragGapSpringPos > 0.004) &&
                          (self.externalDragGapIndex <= count);
    float dragGapSqueeze = (float)fmin(1.0, fmax(0.0, self.externalDragGapSpringPos));
    float dragGapUnits = includeDragGap ? dragGapSqueeze : 0.0f;
    size_t dragGapIdx = includeDragGap ? (size_t)self.externalDragGapIndex : SIZE_MAX;

    NSUInteger msgTileIdx = NSNotFound;
    NSUInteger calTileIdx = NSNotFound;
    NSUInteger weatherTileIdx = NSNotFound;
    float baseSteadyUnits = dragGapUnits;
    for (NSUInteger i = 0; i < count; ++i) {
        DKTile *t = tiles[i];
        baseSteadyUnits += t.scaleAnim.to * t.squeezeAnim.to;
        if (msgTileIdx == NSNotFound && [t.bundleIdentifier isEqualToString:@"com.apple.MobileSMS"]) {
            msgTileIdx = i;
        }
        if (calTileIdx == NSNotFound && [self isCalendarTile:t]) {
            calTileIdx = i;
        }
        if (weatherTileIdx == NSNotFound && [self isWeatherTile:t]) {
            weatherTileIdx = i;
        }
    }
    NSUInteger msgAvatarCount = self.messagesPillLayer.threads.count > 0
        ? self.messagesPillLayer.threads.count
        : self.lastMessagesDisplayedCount;
    BOOL includeMessagesPill = prefs.showMessagesPill &&
                               (msgTileIdx != NSNotFound) &&
                               (msgAvatarCount > 0) &&
                               (self.messagesPillSpringPos > 0.002 || self.messagesPillTarget > 0.5);
    float msgSqueeze = (float)fmin(1.0, fmax(0.0, self.messagesPillSpringPos));

    BOOL includeCalendarPill = (self.calendarPillSpringPos > 0.002 || self.calendarPillTarget > 0.5);
    BOOL calendarPillStandalone = (calTileIdx == NSNotFound);
    float calSqueeze = (float)fmin(1.0, fmax(0.0, self.calendarPillSpringPos));

    BOOL includeWeatherPill = (self.weatherPillSpringPos > 0.002 || self.weatherPillTarget > 0.5);
    BOOL weatherPillStandalone = (weatherTileIdx == NSNotFound);
    float weatherSqueeze = (float)fmin(1.0, fmax(0.0, self.weatherPillSpringPos));

    CGFloat screenPrimary = (prefs.orientation == DKOrientationBottom) ? screen.frame.size.width : screen.frame.size.height;
    float prefCalScale = 0.0f, prefWeatherScale = 0.0f;
    if (prefs.orientation == DKOrientationBottom && (includeCalendarPill || includeWeatherPill)) {
        DKFloorInsets estInsets = DKComputeInsetsAndTileSize(prefs.tileSize, true);
        float estEffTileF = estInsets.effectiveTileSize;
        float roughUnits = baseSteadyUnits + 2.0f +
                           (includeMiniPlayer ? DK_MINI_PLAYER_SCALE_H : 0.0f) +
                           (includeMessagesPill ? ((float)MIN((NSUInteger)3, MAX((NSUInteger)1, msgAvatarCount)) * 0.96f + 0.28f) : 0.0f) +
                           (includeCalendarPill ? (calendarPillStandalone ? (DK_CALENDAR_PILL_SCALE_H + 0.95f) : DK_CALENDAR_PILL_SCALE_H) : 0.0f) +
                           (includeWeatherPill ? (weatherPillStandalone ? (DK_WEATHER_PILL_SCALE_H + 0.95f) : DK_WEATHER_PILL_SCALE_H) : 0.0f);
        if (roughUnits > 0.0f && roughUnits * estEffTileF > (float)screenPrimary + 12.0f) {
            estEffTileF = fmaxf(DK_TILE_SIZE_MIN, ((float)screenPrimary + 12.0f) / roughUnits);
            float baseTile = fmaxf(12.0f, estEffTileF - 2.0f * estInsets.tileInset);
            estInsets = DKComputeInsetsAndTileSize(baseTile, true);
        }
        CGFloat estEffTile = MAX(32.0, (CGFloat)estEffTileF);
        if (includeCalendarPill) {
            CGFloat calW = [self.calendarPillLayer preferredHorizontalWidthForTileSize:estEffTile
                                                                           tileInset:estInsets.tileInset
                                                                          standalone:calendarPillStandalone];
            prefCalScale = (float)(calW / estEffTile);
        }
        if (includeWeatherPill) {
            CGFloat wW = [self.weatherPillLayer preferredHorizontalWidthForTileSize:estEffTile
                                                                        tileInset:estInsets.tileInset
                                                                       standalone:weatherPillStandalone];
            prefWeatherScale = (float)(wW / estEffTile);
        }
    }
    float mpScale = 0.0f, msgScale = 0.0f, calBaseScale = 0.0f, weatherBaseScale = 0.0f;
    [DKDockBarController computeResponsivePillScalesForScreenPrimary:screenPrimary
                                                     desiredTileSize:prefs.tileSize
                                                       baseTileUnits:baseSteadyUnits
                                                         orientation:prefs.orientation
                                                   includeMiniPlayer:includeMiniPlayer
                                                 includeMessagesPill:includeMessagesPill
                                                      msgAvatarCount:msgAvatarCount
                                                 includeCalendarPill:includeCalendarPill
                                              calendarPillStandalone:calendarPillStandalone
                                                  includeWeatherPill:includeWeatherPill
                                               weatherPillStandalone:weatherPillStandalone
                                                   preferredCalScale:prefCalScale
                                               preferredWeatherScale:prefWeatherScale
                                                          outMPScale:&mpScale
                                                         outMsgScale:&msgScale
                                                         outCalScale:&calBaseScale
                                                     outWeatherScale:&weatherBaseScale];
    float mpLiveUnits = includeMiniPlayer ? (mpScale * mpSqueeze) : 0.0f;
    float msgLiveUnits = includeMessagesPill ? (msgScale * msgSqueeze) : 0.0f;
    float calLiveUnits = includeCalendarPill ? (calBaseScale * calSqueeze) : 0.0f;
    float weatherLiveUnits = includeWeatherPill ? (weatherBaseScale * weatherSqueeze) : 0.0f;

    // Resolve user-draggable Dock insertion indices for standalone widget pills (Calendar, Weather, Mini Player)
    NSUInteger sepIdx = [tiles indexOfObject:self.model.mainSeparatorTile];
    size_t defaultPreSepIdx = (sepIdx != NSNotFound) ? (size_t)sepIdx : (count > 1 ? count - 1 : count);
    size_t maxInsertIdx = (count > 1) ? (count - 1) : count;

    size_t (^resolveStandaloneIdx)(NSInteger) = ^size_t(NSInteger prefIdx) {
        if (prefIdx < 0) return defaultPreSepIdx;
        size_t clamped = (size_t)prefIdx;
        if (clamped < 1 && count > 1) clamped = 1;
        if (clamped > maxInsertIdx) clamped = maxInsertIdx;
        return clamped;
    };

    NSArray<NSString *> *pillOrder = prefs.widgetPillOrder;
    NSUInteger (^orderRankForKey)(NSString *) = ^NSUInteger(NSString *key) {
        NSUInteger idx = [pillOrder indexOfObject:key];
        return (idx != NSNotFound) ? idx : 99;
    };

    typedef struct DKStandalonePillSlot {
        DKDraggedWidgetPill kind;
        size_t insertIdx;
        NSUInteger orderRank;
        float scale;
        float squeeze;
        float liveUnits;
    } DKStandalonePillSlot;

    DKStandalonePillSlot standaloneSlots[3];
    size_t standaloneCount = 0;

    if (includeCalendarPill && calendarPillStandalone) {
        size_t idx = resolveStandaloneIdx(prefs.calendarPillDockIndex);
        self.lastCalStandaloneInsertIdx = idx;
        standaloneSlots[standaloneCount++] = (DKStandalonePillSlot){
            DKDraggedWidgetPillCalendar, idx, orderRankForKey(@"calendar"), calBaseScale, calSqueeze, calLiveUnits
        };
    } else {
        self.lastCalStandaloneInsertIdx = NSNotFound;
    }
    if (includeWeatherPill && weatherPillStandalone) {
        size_t idx = resolveStandaloneIdx(prefs.weatherPillDockIndex);
        self.lastWeatherStandaloneInsertIdx = idx;
        standaloneSlots[standaloneCount++] = (DKStandalonePillSlot){
            DKDraggedWidgetPillWeather, idx, orderRankForKey(@"weather"), weatherBaseScale, weatherSqueeze, weatherLiveUnits
        };
    } else {
        self.lastWeatherStandaloneInsertIdx = NSNotFound;
    }
    if (includeMiniPlayer) {
        size_t idx = resolveStandaloneIdx(prefs.miniPlayerDockIndex);
        self.lastMPInsertIdx = idx;
        standaloneSlots[standaloneCount++] = (DKStandalonePillSlot){
            DKDraggedWidgetPillMiniPlayer, idx, orderRankForKey(@"miniplayer"), mpScale, mpSqueeze, mpLiveUnits
        };
    } else {
        self.lastMPInsertIdx = NSNotFound;
    }

    // Insertion-sort up to 3 standalone pills by (insertIdx, widgetPillOrder rank)
    for (size_t a = 1; a < standaloneCount; ++a) {
        DKStandalonePillSlot keySlot = standaloneSlots[a];
        size_t b = a;
        while (b > 0 && (standaloneSlots[b - 1].insertIdx > keySlot.insertIdx ||
                         (standaloneSlots[b - 1].insertIdx == keySlot.insertIdx &&
                          standaloneSlots[b - 1].orderRank > keySlot.orderRank))) {
            standaloneSlots[b] = standaloneSlots[b - 1];
            b--;
        }
        standaloneSlots[b] = keySlot;
    }

    size_t totalSlots = count + (includeMiniPlayer ? 1 : 0) + (includeMessagesPill ? 1 : 0) + (includeCalendarPill ? 1 : 0) + (includeWeatherPill ? 1 : 0) + (includeDragGap ? 1 : 0);

    DKTileLayoutInput *inputs = (DKTileLayoutInput *)calloc(totalSlots, sizeof(DKTileLayoutInput));
    DKTileLayoutOutput *outputs = (DKTileLayoutOutput *)calloc(totalSlots, sizeof(DKTileLayoutOutput));
    if (!inputs || !outputs) {
        free(inputs);
        free(outputs);
        return;
    }

    size_t slot = 0;
    float extraUnitsSoFar = 0.0f;
    float insertUnitPos = 0.0f;
    for (size_t i = 0; i < count; ++i) {
        if (includeDragGap && i == dragGapIdx) {
            DKTile *refTile = tiles[i];
            inputs[slot].scale = 1.0f;
            inputs[slot].squeeze = dragGapSqueeze;
            inputs[slot].positionUnit = refTile.positionUnitAnim.now + extraUnitsSoFar;
            inputs[slot].bounceHeight = 0.0f;
            inputs[slot].notifyBounce = false;
            inputs[slot].fixedCrossSize = false;
            slot++;
            extraUnitsSoFar += dragGapUnits;
        }
        for (size_t sp = 0; sp < standaloneCount; ++sp) {
            if (standaloneSlots[sp].insertIdx != i) continue;
            DKTile *refTile = tiles[i];
            insertUnitPos = refTile.positionUnitAnim.now + extraUnitsSoFar;
            inputs[slot].scale = standaloneSlots[sp].scale;
            inputs[slot].squeeze = standaloneSlots[sp].squeeze;
            inputs[slot].positionUnit = insertUnitPos;
            inputs[slot].bounceHeight = 0.0f;
            inputs[slot].notifyBounce = false;
            inputs[slot].fixedCrossSize = true;
            slot++;
            extraUnitsSoFar += standaloneSlots[sp].liveUnits;
        }
        DKTile *t = tiles[i];
        if ([t tickAnimationsAtMs:nowMs]) {
            anyAnimating = YES;
        }
        float tilePosUnit = t.positionUnitAnim.now + extraUnitsSoFar;
        float liveW = t.scaleAnim.now * t.squeezeAnim.now;
        float steadyW = t.scaleAnim.to * t.squeezeAnim.to;
        inputs[slot].scale = t.scaleAnim.now;
        inputs[slot].squeeze = t.squeezeAnim.now;
        inputs[slot].positionUnit = tilePosUnit;
        inputs[slot].bounceHeight = t.bounceHeight;
        inputs[slot].notifyBounce = (t.bounceMode == DKBounceModeInformational || t.bounceMode == DKBounceModeCritical);
        inputs[slot].fixedCrossSize = false;
        slot++;
        // Seamless 0.0px-jump offset for growing (350ms launch) & shrinking (500ms death/evict) tiles
        extraUnitsSoFar += (liveW - steadyW);

        if (includeMessagesPill && i == (size_t)msgTileIdx) {
            float msgAvPos = tilePosUnit + liveW;
            inputs[slot].scale = msgScale;
            inputs[slot].squeeze = msgSqueeze;
            inputs[slot].positionUnit = msgAvPos;
            inputs[slot].bounceHeight = 0.0f;
            inputs[slot].notifyBounce = false;
            inputs[slot].fixedCrossSize = true;
            slot++;
            extraUnitsSoFar += msgLiveUnits;
        }
        if (includeCalendarPill && !calendarPillStandalone && i == (size_t)calTileIdx) {
            float calPos = tilePosUnit + liveW;
            inputs[slot].scale = calBaseScale;
            inputs[slot].squeeze = calSqueeze;
            inputs[slot].positionUnit = calPos;
            inputs[slot].bounceHeight = 0.0f;
            inputs[slot].notifyBounce = false;
            inputs[slot].fixedCrossSize = true;
            slot++;
            extraUnitsSoFar += calLiveUnits;
        }
        if (includeWeatherPill && !weatherPillStandalone && i == (size_t)weatherTileIdx) {
            float wPos = tilePosUnit + liveW;
            inputs[slot].scale = weatherBaseScale;
            inputs[slot].squeeze = weatherSqueeze;
            inputs[slot].positionUnit = wPos;
            inputs[slot].bounceHeight = 0.0f;
            inputs[slot].notifyBounce = false;
            inputs[slot].fixedCrossSize = true;
            slot++;
            extraUnitsSoFar += weatherLiveUnits;
        }
    }
    if (includeDragGap && dragGapIdx == count) {
        inputs[slot].scale = 1.0f;
        inputs[slot].squeeze = dragGapSqueeze;
        inputs[slot].positionUnit = insertUnitPos + extraUnitsSoFar;
        inputs[slot].fixedCrossSize = false;
        slot++;
    }
    for (size_t sp = 0; sp < standaloneCount; ++sp) {
        if (standaloneSlots[sp].insertIdx != count) continue;
        inputs[slot].scale = standaloneSlots[sp].scale;
        inputs[slot].squeeze = standaloneSlots[sp].squeeze;
        inputs[slot].positionUnit = insertUnitPos + extraUnitsSoFar;
        inputs[slot].fixedCrossSize = true;
        slot++;
        extraUnitsSoFar += standaloneSlots[sp].liveUnits;
    }

    NSRect sf = screen.frame;
    DKLayoutParams lp;
    lp.orientation = prefs.orientation;
    lp.screenX = (float)sf.origin.x;
    lp.screenY = (float)sf.origin.y;
    lp.screenWidth = (float)sf.size.width;
    lp.screenHeight = (float)sf.size.height;
    lp.desiredTileSize = prefs.tileSize;
    lp.actualLargeSize = prefs.largeSize;
    lp.magnificationOn = prefs.magnification && !NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
    BOOL frozen = self.isMagnificationFrozen;
    NSPoint effectiveMouse = frozen ? self.frozenMouseScreenPt : self.lastScreenMouse;
    lp.fishNow = self.fishAnim.now;
    lp.cursorPrimary = (prefs.orientation == DKOrientationBottom) ? (float)effectiveMouse.x : (float)effectiveMouse.y;
    lp.cursorValid = frozen ? (self.fishAnim.now > 0.001f) : (self.pointerInsideDock || (self.fishAnim.now > 0.001f));
    lp.autoHideNow = self.autoHideAnim.now;
    lp.modernGlass = YES;
    lp.isRTL = (NSApp.userInterfaceLayoutDirection == NSUserInterfaceLayoutDirectionRightToLeft);

    DKLayoutResult res;
    DKLayoutSolve(&lp, inputs, totalSlots, outputs, &res);
    self.lastLayout = res;

    // Position transparent host window if frame changed
    NSRect winRect = NSMakeRect(
        floor(res.windowFrame.x0),
        floor(res.windowFrame.y0),
        ceil(DKFloatRectWidth(res.windowFrame)),
        ceil(DKFloatRectHeight(res.windowFrame))
    );
    if (!NSEqualRects(self.dockWindow.frame, winRect)) {
        [self.dockWindow setFrame:winRect display:NO];
    }

    // Update Liquid Glass floor view in host-local coordinates
    NSRect localFloor = NSMakeRect(
        res.floorFrame.x0 - winRect.origin.x,
        res.floorFrame.y0 - winRect.origin.y,
        DKFloatRectWidth(res.floorFrame),
        DKFloatRectHeight(res.floorFrame)
    );

    BOOL dark = [self isDarkAppearance];
    CGFloat scale = screen.backingScaleFactor > 0 ? screen.backingScaleFactor : 2.0;

    [CATransaction begin];
    [CATransaction setDisableActions:YES];

    self.floorView.darkAppearance = dark;
    self.floorView.cornerRadius = res.floorCornerRadius;
    self.floorView.frame = localFloor;
    self.widgetGlassHostView.frame = self.hostView.bounds;
    self.hostView.tilesOverlayView.frame = self.hostView.bounds;

    size_t outIdx = 0;
    BOOL laidOutMiniPlayer = NO;
    BOOL laidOutMessagesPill = NO;
    BOOL laidOutCalendarPill = NO;
    BOOL laidOutWeatherPill = NO;
    BOOL useNativeGlass = self.floorView.usesNativeGlassEffectView;
    DKIconAppearanceMonitor *iconMon = DKIconAppearanceMonitor.sharedMonitor;
    BOOL useLiveGlassIcons = useNativeGlass && iconMon.requiresGlassBackground;
    NSMutableSet<NSString *> *activeGroupTileIDs = useNativeGlass ? [NSMutableSet set] : nil;
    NSMutableSet<NSString *> *activeIconGlassIDs = useLiveGlassIcons ? [NSMutableSet set] : nil;
    for (size_t i = 0; i < count; ++i) {
        if (includeDragGap && i == dragGapIdx) {
            outIdx++; // Skip empty live drag-to-pin gap slot
        }
        for (size_t sp = 0; sp < standaloneCount; ++sp) {
            if (standaloneSlots[sp].insertIdx != i) continue;
            DKFloatRect sfr = outputs[outIdx].frame;
            CGRect localSlotRect = CGRectMake(
                sfr.x0 - winRect.origin.x,
                sfr.y0 - winRect.origin.y,
                DKFloatRectWidth(sfr),
                DKFloatRectHeight(sfr)
            );
            if (standaloneSlots[sp].kind == DKDraggedWidgetPillCalendar) {
                self.calendarPillCurrentFrame = localSlotRect;
                self.calendarPillLayer.standaloneMode = YES;
                self.calendarPillLayer.revealProgress = (CGFloat)self.calendarPillSpringPos;
                [self.calendarPillLayer layoutForPillRect:localSlotRect
                                        calendarTileFrame:CGRectZero
                                                tileInset:outputs[outIdx].tileInset
                                              orientation:prefs.orientation
                                           darkAppearance:dark
                                                    scale:scale];
                if (self.draggedWidgetPill == DKDraggedWidgetPillCalendar) {
                    self.calendarPillLayer.opacity *= 0.24f;
                }
                laidOutCalendarPill = YES;
            } else if (standaloneSlots[sp].kind == DKDraggedWidgetPillWeather) {
                self.weatherPillCurrentFrame = localSlotRect;
                self.weatherPillLayer.standaloneMode = YES;
                self.weatherPillLayer.revealProgress = (CGFloat)self.weatherPillSpringPos;
                [self.weatherPillLayer layoutForPillRect:localSlotRect
                                        weatherTileFrame:CGRectZero
                                               tileInset:outputs[outIdx].tileInset
                                             orientation:prefs.orientation
                                          darkAppearance:dark
                                                   scale:scale];
                if (self.draggedWidgetPill == DKDraggedWidgetPillWeather) {
                    self.weatherPillLayer.opacity *= 0.24f;
                }
                laidOutWeatherPill = YES;
            } else if (standaloneSlots[sp].kind == DKDraggedWidgetPillMiniPlayer) {
                self.miniPlayerCurrentFrame = localSlotRect;
                self.miniPlayerLayer.revealProgress = (CGFloat)self.miniPlayerSpringPos;
                [self.miniPlayerLayer layoutForCardRect:localSlotRect
                                              tileInset:outputs[outIdx].tileInset
                                            orientation:prefs.orientation
                                         darkAppearance:dark
                                                  scale:scale];
                if (self.draggedWidgetPill == DKDraggedWidgetPillMiniPlayer) {
                    self.miniPlayerLayer.opacity *= 0.24f;
                }
                laidOutMiniPlayer = YES;
            }
            outIdx++;
        }

        DKTile *t = tiles[i];
        DKFloatRect fr = outputs[outIdx].frame;
        CGRect localTileRect = CGRectMake(
            fr.x0 - winRect.origin.x,
            fr.y0 - winRect.origin.y,
            DKFloatRectWidth(fr),
            DKFloatRectHeight(fr)
        );
        t.currentFrame = localTileRect;
        t.layer.showsIndicator = prefs.showProcessIndicators && t.running && !t.exiting &&
                                 (t.kind == DKTileKindApplication || t.kind == DKTileKindAppGroup);
        t.layer.activeFrontmost = t.activeFrontmost;
        t.layer.opacity = (t == self.draggedTile) ? 0.18f : t.blendAnim.now;

        CGFloat tileInsetVal = outputs[outIdx].tileInset;
        [t.layer layoutForTileRect:localTileRect
                         tileInset:tileInsetVal
                      baseTileSize:res.tileSize
                       orientation:prefs.orientation
                    darkAppearance:dark
                             scale:scale];

        float ps = prefs.enablePressScale ? t.pressScaleAnim.now : 1.0f;
        float liftFrac = (prefs.enablePressScale && ps > 1.0f) ? (ps - 1.0f) * 0.4f : 0.0f;
        if (prefs.enablePressScale) {
            [t.layer setPressScale:ps liftFraction:liftFrac orientation:prefs.orientation];
        } else {
            [t.layer setPressScale:1.0 liftFraction:0.0 orientation:prefs.orientation];
        }

        // Sync live 1:1 Image 2 Liquid Glass squircle underneath each App Group Dock tile's 2x2 icons
        if (useNativeGlass && t.kind == DKTileKindAppGroup && t.identifier.length > 0) {
            t.layer.imageLayer.hidden = NO;
            if (!t.usesExternalLiquidGlass) {
                t.usesExternalLiquidGlass = YES;
                [t refreshIconForDarkAppearance:dark trashFull:NO];
            }
            [activeGroupTileIDs addObject:t.identifier];
            DKGlassFloorView *gv = self.appGroupGlassViews[t.identifier];
            if (!gv) {
                gv = [[DKGlassFloorView alloc] initWithFrame:NSZeroRect];
                gv.glassStyle = DKGlassStyleLiquidSquircle;
                [self.widgetGlassHostView addSubview:gv];
                self.appGroupGlassViews[t.identifier] = gv;
            }
            CGFloat iconInset = MIN(tileInsetVal, MIN(localTileRect.size.width, localTileRect.size.height) * 0.15);
            CGRect iconRect = CGRectInset(localTileRect, iconInset, iconInset);
            CGFloat iconSide = MIN(iconRect.size.width, iconRect.size.height);
            CGFloat mergeMul = t.layer.mergeTargetHighlighted ? 1.12 : 1.0;
            CGFloat pocketSide = iconSide * (412.0 / 512.0) * (CGFloat)ps * mergeMul;
            CGFloat cx = CGRectGetMidX(iconRect);
            CGFloat cy = CGRectGetMidY(iconRect);
            if (fabsf(liftFrac) > 1e-4f) {
                if (prefs.orientation == DKOrientationBottom) cy += liftFrac * localTileRect.size.height;
                else if (prefs.orientation == DKOrientationLeft) cx += liftFrac * localTileRect.size.width;
                else cx -= liftFrac * localTileRect.size.width;
            }
            CGRect pocketFrame = CGRectMake(cx - pocketSide * 0.5, cy - pocketSide * 0.5, pocketSide, pocketSide);
            gv.darkAppearance = iconMon.requiresGlassBackground ? iconMon.glassUsesDarkColorScheme : dark;
            gv.glassTintColor = iconMon.glassTintColor;
            gv.cornerRadius = pocketSide * (94.0 / 412.0);
            gv.frame = NSRectFromCGRect(pocketFrame);
            gv.alphaValue = t.layer.opacity;
            gv.hidden = (pocketSide < 6.0 || t.layer.opacity <= 0.01f);
        } else if (useLiveGlassIcons && t.glassForegroundIcon && t.identifier.length > 0) {
            // Exact 1:1 macOS 26 Dock.app live Clear / Tinted Liquid Glass app icon (0x1000a0f90..0x1000a1560):
            // NSGlassEffectView (variant=3, cornerRadius=0.26*w, inset=round(0.09765625*side)-0.5) +
            // sibling foreground CALayer composited via kCAFilterClearIconBlendMode / kCAFilterScreenBlendMode.
            [activeIconGlassIDs addObject:t.identifier];
            DKGlassFloorView *igv = self.iconGlassViews[t.identifier];
            if (!igv) {
                igv = [[DKGlassFloorView alloc] initWithFrame:NSZeroRect];
                igv.glassStyle = DKGlassStyleAppIcon;
                [self.widgetGlassHostView addSubview:igv];
                self.iconGlassViews[t.identifier] = igv;
            }
            CGFloat iconInset = MIN(tileInsetVal, MIN(localTileRect.size.width, localTileRect.size.height) * 0.15);
            CGRect iconRect = CGRectInset(localTileRect, iconInset, iconInset);
            CGFloat mergeMul = t.layer.mergeTargetHighlighted ? 1.12 : 1.0;
            CGFloat iconSide = MIN(iconRect.size.width, iconRect.size.height) * (CGFloat)ps * mergeMul;
            CGFloat glassPad = MAX(0.0, round(iconSide * 0.09765625) - 0.5);
            CGFloat glassSide = MAX(4.0, iconSide - 2.0 * glassPad);
            CGFloat cx = CGRectGetMidX(iconRect);
            CGFloat cy = CGRectGetMidY(iconRect);
            if (fabsf(liftFrac) > 1e-4f) {
                if (prefs.orientation == DKOrientationBottom) cy += liftFrac * localTileRect.size.height;
                else if (prefs.orientation == DKOrientationLeft) cx += liftFrac * localTileRect.size.width;
                else cx -= liftFrac * localTileRect.size.width;
            }
            CGRect glassFrame = CGRectMake(cx - glassSide * 0.5, cy - glassSide * 0.5, glassSide, glassSide);
            igv.darkAppearance = iconMon.glassUsesDarkColorScheme;
            igv.glassTintColor = iconMon.glassTintColor;
            igv.cornerRadius = glassSide * 0.26;
            igv.frame = NSRectFromCGRect(glassFrame);
            CGFloat combinedAlpha = (CGFloat)t.layer.opacity * (CGFloat)t.layer.imageLayer.opacity;
            igv.alphaValue = combinedAlpha;
            igv.hidden = (glassSide < 6.0 || combinedAlpha <= 0.01);

            NSRect proposed = NSMakeRect(0.0, 0.0, 256.0, 256.0);
            NSAffineTransform *scale2x = [NSAffineTransform transform];
            [scale2x scaleBy:2.0];
            CGImageRef fgCG = [t.glassForegroundIcon CGImageForProposedRect:&proposed
                                                                    context:nil
                                                                      hints:@{ NSImageHintCTM: scale2x }];
            if (!fgCG) {
                fgCG = [t.glassForegroundIcon CGImageForProposedRect:&proposed context:nil hints:nil];
            }
            [igv setAppIconForegroundImage:fgCG
                         compositingFilter:iconMon.iconCompositingFilterName
                       allowsColorMatching:iconMon.allowsColorMatchingForGlassIcon
                        prefersHighDynamic:iconMon.prefersHighDynamicRangeForGlassIcon
                               iconPadding:glassPad];
            t.layer.imageLayer.hidden = (fgCG != NULL);
        } else {
            t.layer.imageLayer.hidden = NO;
        }
        outIdx++;

        if (includeMessagesPill && i == (size_t)msgTileIdx) {
            DKFloatRect afr = outputs[outIdx].frame;
            CGRect localAvRect = CGRectMake(
                afr.x0 - winRect.origin.x,
                afr.y0 - winRect.origin.y,
                DKFloatRectWidth(afr),
                DKFloatRectHeight(afr)
            );
            CGRect pillUnion = CGRectUnion(localTileRect, localAvRect);
            self.messagesPillCurrentFrame = pillUnion;
            self.messagesPillLayer.revealProgress = (CGFloat)self.messagesPillSpringPos;
            [self.messagesPillLayer layoutForPillRect:pillUnion
                                    messagesTileFrame:localTileRect
                                            tileInset:outputs[outIdx].tileInset
                                          orientation:prefs.orientation
                                       darkAppearance:dark
                                                scale:scale];
            laidOutMessagesPill = YES;
            outIdx++;
        }

        if (includeCalendarPill && !calendarPillStandalone && i == (size_t)calTileIdx) {
            DKFloatRect cfr = outputs[outIdx].frame;
            CGRect localCalSlot = CGRectMake(
                cfr.x0 - winRect.origin.x,
                cfr.y0 - winRect.origin.y,
                DKFloatRectWidth(cfr),
                DKFloatRectHeight(cfr)
            );
            CGRect pillUnion = CGRectUnion(localTileRect, localCalSlot);
            self.calendarPillCurrentFrame = pillUnion;
            self.calendarPillLayer.standaloneMode = NO;
            self.calendarPillLayer.revealProgress = (CGFloat)self.calendarPillSpringPos;
            [self.calendarPillLayer layoutForPillRect:pillUnion
                                    calendarTileFrame:localTileRect
                                            tileInset:outputs[outIdx].tileInset
                                          orientation:prefs.orientation
                                       darkAppearance:dark
                                                scale:scale];
            laidOutCalendarPill = YES;
            outIdx++;
        }

        if (includeWeatherPill && !weatherPillStandalone && i == (size_t)weatherTileIdx) {
            DKFloatRect wfr = outputs[outIdx].frame;
            CGRect localWeatherSlot = CGRectMake(
                wfr.x0 - winRect.origin.x,
                wfr.y0 - winRect.origin.y,
                DKFloatRectWidth(wfr),
                DKFloatRectHeight(wfr)
            );
            CGRect pillUnion = CGRectUnion(localTileRect, localWeatherSlot);
            self.weatherPillCurrentFrame = pillUnion;
            self.weatherPillLayer.standaloneMode = NO;
            self.weatherPillLayer.revealProgress = (CGFloat)self.weatherPillSpringPos;
            [self.weatherPillLayer layoutForPillRect:pillUnion
                                    weatherTileFrame:localTileRect
                                           tileInset:outputs[outIdx].tileInset
                                         orientation:prefs.orientation
                                      darkAppearance:dark
                                               scale:scale];
            laidOutWeatherPill = YES;
            outIdx++;
        }
    }
    if (includeDragGap && dragGapIdx == count) {
        outIdx++;
    }
    for (size_t sp = 0; sp < standaloneCount; ++sp) {
        if (standaloneSlots[sp].insertIdx != count) continue;
        DKFloatRect sfr = outputs[outIdx].frame;
        CGRect localSlotRect = CGRectMake(
            sfr.x0 - winRect.origin.x,
            sfr.y0 - winRect.origin.y,
            DKFloatRectWidth(sfr),
            DKFloatRectHeight(sfr)
        );
        if (standaloneSlots[sp].kind == DKDraggedWidgetPillCalendar) {
            self.calendarPillCurrentFrame = localSlotRect;
            self.calendarPillLayer.standaloneMode = YES;
            self.calendarPillLayer.revealProgress = (CGFloat)self.calendarPillSpringPos;
            [self.calendarPillLayer layoutForPillRect:localSlotRect
                                    calendarTileFrame:CGRectZero
                                            tileInset:outputs[outIdx].tileInset
                                          orientation:prefs.orientation
                                       darkAppearance:dark
                                                scale:scale];
            if (self.draggedWidgetPill == DKDraggedWidgetPillCalendar) self.calendarPillLayer.opacity *= 0.24f;
            laidOutCalendarPill = YES;
        } else if (standaloneSlots[sp].kind == DKDraggedWidgetPillWeather) {
            self.weatherPillCurrentFrame = localSlotRect;
            self.weatherPillLayer.standaloneMode = YES;
            self.weatherPillLayer.revealProgress = (CGFloat)self.weatherPillSpringPos;
            [self.weatherPillLayer layoutForPillRect:localSlotRect
                                    weatherTileFrame:CGRectZero
                                           tileInset:outputs[outIdx].tileInset
                                         orientation:prefs.orientation
                                      darkAppearance:dark
                                               scale:scale];
            if (self.draggedWidgetPill == DKDraggedWidgetPillWeather) self.weatherPillLayer.opacity *= 0.24f;
            laidOutWeatherPill = YES;
        } else if (standaloneSlots[sp].kind == DKDraggedWidgetPillMiniPlayer) {
            self.miniPlayerCurrentFrame = localSlotRect;
            self.miniPlayerLayer.revealProgress = (CGFloat)self.miniPlayerSpringPos;
            [self.miniPlayerLayer layoutForCardRect:localSlotRect
                                          tileInset:outputs[outIdx].tileInset
                                        orientation:prefs.orientation
                                     darkAppearance:dark
                                              scale:scale];
            if (self.draggedWidgetPill == DKDraggedWidgetPillMiniPlayer) self.miniPlayerLayer.opacity *= 0.24f;
            laidOutMiniPlayer = YES;
        }
        outIdx++;
    }

    if (!laidOutMiniPlayer) {
        self.miniPlayerCurrentFrame = CGRectZero;
        self.miniPlayerLayer.revealProgress = 0.0;
        self.miniPlayerLayer.hidden = YES;
    }
    if (!laidOutMessagesPill) {
        self.messagesPillCurrentFrame = CGRectZero;
        self.messagesPillLayer.revealProgress = 0.0;
        self.messagesPillLayer.hidden = YES;
    }
    if (!laidOutCalendarPill) {
        self.calendarPillCurrentFrame = CGRectZero;
        self.calendarPillLayer.revealProgress = 0.0;
        self.calendarPillLayer.hidden = YES;
    }
    if (!laidOutWeatherPill) {
        self.weatherPillCurrentFrame = CGRectZero;
        self.weatherPillLayer.revealProgress = 0.0;
        self.weatherPillLayer.hidden = YES;
    }

    // Sync live 1:1 Image 2 Liquid Glass capsules for Messages pill, Calendar pill & Mini Player, and prune removed App Groups
    if (self.messagesGlassView) {
        CGRect msgBox = self.messagesPillLayer.capsuleFrameInSuperlayer;
        BOOL showMsgGlass = laidOutMessagesPill && !self.messagesPillLayer.hidden &&
                            msgBox.size.width >= 6.0 && msgBox.size.height >= 6.0;
        self.messagesGlassView.hidden = !showMsgGlass;
        if (showMsgGlass) {
            self.messagesGlassView.darkAppearance = dark;
            self.messagesGlassView.cornerRadius = self.messagesPillLayer.capsuleCornerRadius;
            self.messagesGlassView.frame = NSRectFromCGRect(msgBox);
            self.messagesGlassView.alphaValue = self.messagesPillLayer.opacity;
        }
    }
    if (self.calendarGlassView) {
        CGRect calBox = self.calendarPillLayer.capsuleFrameInSuperlayer;
        BOOL showCalGlass = laidOutCalendarPill && !self.calendarPillLayer.hidden &&
                            calBox.size.width >= 6.0 && calBox.size.height >= 6.0;
        self.calendarGlassView.hidden = !showCalGlass;
        if (showCalGlass) {
            self.calendarGlassView.darkAppearance = dark;
            self.calendarGlassView.cornerRadius = self.calendarPillLayer.capsuleCornerRadius;
            self.calendarGlassView.frame = NSRectFromCGRect(calBox);
            self.calendarGlassView.alphaValue = self.calendarPillLayer.opacity;
        }
    }
    if (self.weatherGlassView) {
        CGRect wBox = self.weatherPillLayer.capsuleFrameInSuperlayer;
        BOOL showWeatherGlass = laidOutWeatherPill && !self.weatherPillLayer.hidden &&
                                wBox.size.width >= 6.0 && wBox.size.height >= 6.0;
        self.weatherGlassView.hidden = !showWeatherGlass;
        if (showWeatherGlass) {
            self.weatherGlassView.darkAppearance = dark;
            self.weatherGlassView.cornerRadius = self.weatherPillLayer.capsuleCornerRadius;
            self.weatherGlassView.frame = NSRectFromCGRect(wBox);
            self.weatherGlassView.alphaValue = self.weatherPillLayer.opacity;
        }
    }
    if (self.miniPlayerGlassView) {
        CGRect mpBox = self.miniPlayerLayer.cardFrameInSuperlayer;
        BOOL showMpGlass = laidOutMiniPlayer && !self.miniPlayerLayer.hidden &&
                           mpBox.size.width >= 6.0 && mpBox.size.height >= 6.0;
        self.miniPlayerGlassView.hidden = !showMpGlass;
        if (showMpGlass) {
            self.miniPlayerGlassView.darkAppearance = dark;
            self.miniPlayerGlassView.cornerRadius = self.miniPlayerLayer.cardCornerRadius;
            self.miniPlayerGlassView.frame = NSRectFromCGRect(mpBox);
            self.miniPlayerGlassView.alphaValue = self.miniPlayerLayer.opacity;
        }
    }
    if (useNativeGlass && self.appGroupGlassViews.count > 0) {
        for (NSString *existingID in [self.appGroupGlassViews.allKeys copy]) {
            if (![activeGroupTileIDs containsObject:existingID]) {
                [self.appGroupGlassViews[existingID] removeFromSuperview];
                [self.appGroupGlassViews removeObjectForKey:existingID];
            }
        }
    }
    if (self.iconGlassViews.count > 0) {
        for (NSString *existingID in [self.iconGlassViews.allKeys copy]) {
            if (!activeIconGlassIDs || ![activeIconGlassIDs containsObject:existingID]) {
                [self.iconGlassViews[existingID] removeFromSuperview];
                [self.iconGlassViews removeObjectForKey:existingID];
            }
        }
    }

    [CATransaction commit];

    // Sync exact local hit rect + dynamic WindowServer click-through AFTER fresh tile frames are laid out
    NSRect screenHit = [self dockInteractiveScreenRect];
    self.hostView.interactiveHitRect = NSIsEmptyRect(screenHit)
        ? NSZeroRect
        : NSOffsetRect(screenHit, -winRect.origin.x, -winRect.origin.y);
    [self syncDockWindowMouseCaptureForScreenPoint:NSEvent.mouseLocation];

    // Keep tooltip pinned to hovered tile, hovered unread Messages avatar, or vertical Mini Player
    if (self.hoveredMessagesAvatarIndex >= 0 &&
        (NSUInteger)self.hoveredMessagesAvatarIndex < self.messagesPillLayer.threads.count &&
        self.messagesPillSpringPos > 0.5 && !self.isMagnificationFrozen && !self.draggedTile && !self.stackController.isExpanded && self.autoHideAnim.now < 0.2f) {
        DKUnreadMessageThread *th = self.messagesPillLayer.threads[(NSUInteger)self.hoveredMessagesAvatarIndex];
        CGRect avLocal = [self.messagesPillLayer avatarFrameInSuperlayerForIndex:self.hoveredMessagesAvatarIndex];
        NSRect screenAv = NSOffsetRect(NSRectFromCGRect(avLocal), winRect.origin.x, winRect.origin.y);
        [self.labelWindow showLabel:th.displayName
                     secondaryLabel:th.previewText
                        forTileRect:screenAv
                        orientation:prefs.orientation
                             screen:screen];
    } else if (self.pointerInsideMiniPlayer && self.miniPlayerSpringPos > 0.5 && !self.isMagnificationFrozen && !self.draggedTile && !self.stackController.isExpanded && self.autoHideAnim.now < 0.2f) {
        if (prefs.orientation == DKOrientationBottom) {
            [self.labelWindow hideTooltip];
        } else {
            DKNowPlayingSnapshot *snap = self.nowPlayingMonitor.currentSnapshot;
            if (snap.displayTitle.length > 0) {
                NSString *singleLine = (snap.artist.length > 0 && ![snap.artist isEqualToString:snap.displayTitle])
                    ? [NSString stringWithFormat:@"%@ — %@", snap.displayTitle, snap.artist]
                    : snap.displayTitle;
                NSRect screenMp = NSOffsetRect(self.miniPlayerCurrentFrame, winRect.origin.x, winRect.origin.y);
                [self.labelWindow showLabel:singleLine
                             secondaryLabel:nil
                                forTileRect:screenMp
                                orientation:prefs.orientation
                                     screen:screen];
            }
        }
    } else if (self.hoveredTile && self.pointerInsideDock && !self.isMagnificationFrozen && !self.draggedTile && !self.stackController.isExpanded && !self.appGroupController.isExpanded && !self.windowPreviewController.isVisible && !self.calendarPeekController.isVisible && !self.weatherPeekController.isVisible && self.autoHideAnim.now < 0.2f) {
        NSRect screenTile = NSOffsetRect(self.hoveredTile.currentFrame, winRect.origin.x, winRect.origin.y);
        [self.labelWindow showLabel:self.hoveredTile.label
                     secondaryLabel:self.hoveredTile.secondaryLabel
                        forTileRect:screenTile
                        orientation:prefs.orientation
                             screen:screen];
    } else if (self.windowPreviewController.isVisible || self.calendarPeekController.isVisible || self.weatherPeekController.isVisible || self.stackController.isExpanded) {
        [self.labelWindow hideTooltip];
    }

    free(inputs);
    free(outputs);

    // Prune any unpinned/recent tiles whose 500ms Dock.app death collapse just finished
    if ([self.model hasExitingTiles]) {
        if ([self.model pruneCompletedExitingTilesAtMs:nowMs]) {
            [self syncTileSublayers];
            anyAnimating = YES;
        } else {
            anyAnimating = YES;
        }
    }

    if (!anyAnimating) {
        [self sleepAnimationLoopIfIdle];
        if (miniPlayerNeedsVisualTick && !self.systemAsleepOrLocked) {
            [self syncMiniPlayerVisualTimer];
        } else {
            [self stopMiniPlayerVisualTimer];
        }
    } else {
        [self stopMiniPlayerVisualTimer];
    }
}

#pragma mark - Hit Testing

- (nullable DKTile *)tileAtLocalPoint:(NSPoint)localPt {
    for (DKTile *t in self.model.allTiles) {
        if (NSPointInRect(localPt, t.currentFrame)) {
            return t;
        }
    }
    return nil;
}

- (BOOL)isLocalPointInFloor:(NSPoint)localPt {
    return NSPointInRect(localPt, self.floorView.frame);
}

#pragma mark - DKDockHostViewDelegate (Mouse, Drag Reorder, Resize, External DnD)

- (void)dockViewMouseMovedAtScreenPoint:(NSPoint)screenPt {
    if (self.dontAcceptMouseEnterExit && self.keyboardFocusActive) {
        if (hypot(screenPt.x - self.lastScreenMouse.x, screenPt.y - self.lastScreenMouse.y) < 12.0) {
            return;
        }
        [self clearKeyboardFocus];
    }
    [self syncDockWindowMouseCaptureForScreenPoint:screenPt];
    if (self.isMagnificationFrozen) {
        return;
    }
    self.lastScreenMouse = screenPt;
    NSPoint localPt = [self.dockWindow convertPointFromScreen:screenPt];

    BOOL inFloor = [self isLocalPointInFloor:localPt];
    BOOL inMiniPlayer = (self.miniPlayerSpringPos > 0.35 && NSPointInRect(localPt, self.miniPlayerCurrentFrame));
    BOOL inMessagesPill = (!inMiniPlayer && self.messagesPillSpringPos > 0.35 &&
                           !CGRectIsEmpty(self.messagesPillLayer.frame) &&
                           CGRectContainsPoint(self.messagesPillLayer.frame, localPt));
    BOOL inCalendarPill = (!inMiniPlayer && !inMessagesPill && self.calendarPillSpringPos > 0.35 &&
                           !CGRectIsEmpty(self.calendarPillLayer.frame) &&
                           CGRectContainsPoint(self.calendarPillLayer.frame, localPt));
    BOOL inCalendarPillContent = NO;
    if (inCalendarPill) {
        CGPoint calLocal = CGPointMake(localPt.x - self.calendarPillLayer.frame.origin.x,
                                       localPt.y - self.calendarPillLayer.frame.origin.y);
        inCalendarPillContent = [self.calendarPillLayer containsContentHitLocalPoint:calLocal];
        self.pointerInsideCalendarPill = YES;
        [self stopFishing];
    } else if (self.pointerInsideCalendarPill) {
        self.pointerInsideCalendarPill = NO;
        if (inFloor && !inMiniPlayer && !inMessagesPill) {
            [self startFishing];
        }
    }
    self.calendarPillLayer.hovered = inCalendarPillContent;

    BOOL inWeatherPill = (!inMiniPlayer && !inMessagesPill && !inCalendarPill && self.weatherPillSpringPos > 0.35 &&
                          !CGRectIsEmpty(self.weatherPillLayer.frame) &&
                          CGRectContainsPoint(self.weatherPillLayer.frame, localPt));
    BOOL inWeatherPillContent = NO;
    if (inWeatherPill) {
        CGPoint wLocal = CGPointMake(localPt.x - self.weatherPillLayer.frame.origin.x,
                                     localPt.y - self.weatherPillLayer.frame.origin.y);
        inWeatherPillContent = [self.weatherPillLayer containsContentHitLocalPoint:wLocal];
        self.pointerInsideWeatherPill = YES;
        [self stopFishing];
    } else if (self.pointerInsideWeatherPill) {
        self.pointerInsideWeatherPill = NO;
        if (inFloor && !inMiniPlayer && !inMessagesPill && !inCalendarPill) {
            [self startFishing];
        }
    }
    self.weatherPillLayer.hovered = inWeatherPillContent;

    NSInteger msgAvatarIdx = -1;
    if (inMessagesPill) {
        CGPoint pillLocal = CGPointMake(localPt.x - self.messagesPillLayer.frame.origin.x,
                                        localPt.y - self.messagesPillLayer.frame.origin.y);
        msgAvatarIdx = [self.messagesPillLayer avatarIndexAtLocalPoint:pillLocal];
        self.pointerInsideMessagesPill = YES;
        // Calm fisheye over the expanded Messages pill (matching Mini Player behavior) so circular avatars
        // and captions never collide or jump under the cursor!
        [self stopFishing];
    } else if (self.pointerInsideMessagesPill) {
        self.pointerInsideMessagesPill = NO;
        if (inFloor && !inMiniPlayer && !inCalendarPill && !inWeatherPill) {
            [self startFishing];
        }
    }
    self.hoveredMessagesAvatarIndex = msgAvatarIdx;
    self.messagesPillLayer.hoveredAvatarIndex = msgAvatarIdx;
    DKTile *hit = (inMiniPlayer || msgAvatarIdx >= 0 || inCalendarPillContent || inWeatherPillContent) ? nil : [self tileAtLocalPoint:localPt];

    if (inMiniPlayer) {
        self.pointerInsideMiniPlayer = YES;
        [self.miniPlayerHideTimer invalidate];
        self.miniPlayerHideTimer = nil;
        // Calm fisheye smoothly while pointer is inside the Mini Player so ⏮ ⏸ ⏭ stay rock-steady under the cursor
        [self stopFishing];
        if (self.model.preferences.orientation == DKOrientationBottom) {
            [self.labelWindow hideTooltip];
        }
        CGPoint mpLocal = CGPointMake(localPt.x - self.miniPlayerCurrentFrame.origin.x,
                                      localPt.y - self.miniPlayerCurrentFrame.origin.y);
        DKMiniPlayerHitRegion reg = [self.miniPlayerLayer hitRegionAtLocalPoint:mpLocal];
        self.miniPlayerLayer.hoveredRegion = reg;
        if (reg == DKMiniPlayerHitPrevious || reg == DKMiniPlayerHitPlayPause || reg == DKMiniPlayerHitNext || reg == DKMiniPlayerHitLike || reg == DKMiniPlayerHitProgressBar) {
            [NSCursor.pointingHandCursor set];
        } else {
            [NSCursor.arrowCursor set];
        }
    } else if (self.pointerInsideMiniPlayer) {
        self.pointerInsideMiniPlayer = NO;
        self.miniPlayerLayer.hoveredRegion = DKMiniPlayerHitNone;
        if (inFloor || hit != nil) {
            [self startFishing];
        }
        // Only hide after pointer leaves if there is genuinely no active media item left
        if (self.miniPlayerTarget > 0.5 &&
            (!self.nowPlayingMonitor.currentSnapshot || !self.nowPlayingMonitor.currentSnapshot.hasVisibleMetadata) &&
            !self.miniPlayerHideTimer) {
            [self scheduleMiniPlayerHideAfterDelay:MAX(0.25, self.miniPlayerEmptyGraceDelay * 0.5)];
        }
    }

    if (inFloor || hit != nil || inMiniPlayer || msgAvatarIdx >= 0 || inCalendarPillContent || inWeatherPillContent) {
        if (!self.pointerInsideDock) {
            self.pointerInsideDock = YES;
            if (!inMiniPlayer && !inMessagesPill && !inCalendarPill && !inWeatherPill) {
                [self startFishing];
            }
        }
        if (!inMiniPlayer) {
            if (msgAvatarIdx >= 0 || inCalendarPillContent || inWeatherPillContent) {
                [NSCursor.pointingHandCursor set];
            } else if (hit && (hit.kind == DKTileKindSeparator || hit.kind == DKTileKindRecentSeparator)) {
                if (self.model.preferences.orientation == DKOrientationBottom) {
                    [NSCursor.resizeUpDownCursor set];
                } else {
                    [NSCursor.resizeLeftRightCursor set];
                }
            } else {
                [NSCursor.arrowCursor set];
            }
        }

        DKTile *labelTile = (hit && hit.kind != DKTileKindSeparator && hit.kind != DKTileKindRecentSeparator && hit.kind != DKTileKindSpacer) ? hit : nil;
        if (labelTile != self.hoveredTile) {
            self.hoveredTile = labelTile;
            [self.hoverPreviewDwellTimer invalidate];
            self.hoverPreviewDwellTimer = nil;
            [self.stackHoverDwellTimer invalidate];
            self.stackHoverDwellTimer = nil;
            [self.calendarPeekDwellTimer invalidate];
            self.calendarPeekDwellTimer = nil;
            [self.weatherPeekDwellTimer invalidate];
            self.weatherPeekDwellTimer = nil;

            if (!labelTile && !inMiniPlayer && msgAvatarIdx < 0) {
                [self.labelWindow hideTooltip];
            }

            if (labelTile && [self isCalendarTile:labelTile]) {
                if (self.windowPreviewController.isVisible) {
                    [self.windowPreviewController dismissAnimated:YES];
                }
                if (self.weatherPeekController.isVisible) {
                    [self scheduleWeatherPeekDismiss];
                }
                if (self.stackController.isExpanded && self.stackController.openedByHover) {
                    [self scheduleHoverStackDismiss];
                }
                [self scheduleCalendarPeekForTile:labelTile];
            } else if (labelTile && [self isWeatherTile:labelTile]) {
                if (self.windowPreviewController.isVisible) {
                    [self.windowPreviewController dismissAnimated:YES];
                }
                if (self.calendarPeekController.isVisible) {
                    [self scheduleCalendarPeekDismiss];
                }
                if (self.stackController.isExpanded && self.stackController.openedByHover) {
                    [self scheduleHoverStackDismiss];
                }
                [self scheduleWeatherPeekForTile:labelTile];
            } else if (labelTile && labelTile.kind == DKTileKindApplication && labelTile.running && labelTile.processPID > 0) {
                if (self.calendarPeekController.isVisible) {
                    [self scheduleCalendarPeekDismiss];
                }
                if (self.weatherPeekController.isVisible) {
                    [self scheduleWeatherPeekDismiss];
                }
                [self scheduleHoverPreviewForTile:labelTile];
                if (self.stackController.isExpanded && self.stackController.openedByHover) {
                    [self scheduleHoverStackDismiss];
                }
            } else if (labelTile && labelTile.kind == DKTileKindFolder && labelTile.path.length > 0) {
                if (self.windowPreviewController.isVisible) {
                    [self.windowPreviewController dismissAnimated:YES];
                }
                if (self.calendarPeekController.isVisible) {
                    [self scheduleCalendarPeekDismiss];
                }
                if (self.weatherPeekController.isVisible) {
                    [self scheduleWeatherPeekDismiss];
                }
                [self scheduleHoverStackForTile:labelTile];
            } else {
                if (self.windowPreviewController.isVisible) {
                    [self scheduleHoverPreviewDismiss];
                }
                if (self.calendarPeekController.isVisible) {
                    [self scheduleCalendarPeekDismiss];
                }
                if (self.weatherPeekController.isVisible) {
                    [self scheduleWeatherPeekDismiss];
                }
                if (self.stackController.isExpanded && self.stackController.openedByHover) {
                    [self scheduleHoverStackDismiss];
                }
            }
        }
        [self relayoutImmediate];
    } else if (self.pointerInsideDock) {
        [self dockViewMouseExited];
    }
}

- (void)dockViewMouseExited {
    [self syncDockWindowMouseCaptureForScreenPoint:NSEvent.mouseLocation];
    if (self.isMagnificationFrozen || self.draggedTile || self.draggedWidgetPill != DKDraggedWidgetPillNone || self.draggingSeparatorResize) return;
    self.pointerInsideDock = NO;
    self.pointerInsideMessagesPill = NO;
    self.pointerInsideCalendarPill = NO;
    self.calendarPillLayer.hovered = NO;
    self.pointerInsideWeatherPill = NO;
    self.weatherPillLayer.hovered = NO;
    self.hoveredMessagesAvatarIndex = -1;
    self.messagesPillLayer.hoveredAvatarIndex = -1;
    if (self.pointerInsideMiniPlayer) {
        self.pointerInsideMiniPlayer = NO;
        self.miniPlayerLayer.hoveredRegion = DKMiniPlayerHitNone;
        if (self.miniPlayerTarget > 0.5 &&
            (!self.nowPlayingMonitor.currentSnapshot || !self.nowPlayingMonitor.currentSnapshot.playing)) {
            [self scheduleMiniPlayerHideAfterDelay:0.9];
        }
    }
    self.hoveredTile = nil;
    [self.hoverPreviewDwellTimer invalidate];
    self.hoverPreviewDwellTimer = nil;
    [self.stackHoverDwellTimer invalidate];
    self.stackHoverDwellTimer = nil;
    [self.calendarPeekDwellTimer invalidate];
    self.calendarPeekDwellTimer = nil;
    [self.weatherPeekDwellTimer invalidate];
    self.weatherPeekDwellTimer = nil;
    if (self.windowPreviewController.isVisible) {
        [self scheduleHoverPreviewDismiss];
    }
    if (self.calendarPeekController.isVisible) {
        [self scheduleCalendarPeekDismiss];
    }
    if (self.weatherPeekController.isVisible) {
        [self scheduleWeatherPeekDismiss];
    }
    if (self.stackController.isExpanded && self.stackController.openedByHover) {
        [self scheduleHoverStackDismiss];
    }
    [NSCursor.arrowCursor set];
    [self.labelWindow hideTooltip];
    [self stopFishing];
}

- (NSTimeInterval)menuPopupInterval {
    // Exact Dock.app DockBarMouseEventHandler._menuPopupInterval (0x100083790):
    // reads @"popup-delay", defaulting to 0.50 seconds (500ms).
    id custom = [NSUserDefaults.standardUserDefaults objectForKey:@"popup-delay"];
    if ([custom respondsToSelector:@selector(doubleValue)]) {
        double v = [custom doubleValue];
        if (v > 0.05 && v < 5.0) return v;
    }
    return 0.50;
}

- (BOOL)hasPendingLongPressMenuTimer {
    return (self.longPressMenuTimer != nil && self.longPressMenuTimer.isValid);
}

- (void)cancelLongPressMenuTimer {
    [self.longPressMenuTimer invalidate];
    self.longPressMenuTimer = nil;
}

- (void)presentContextMenuForTile:(nullable DKTile *)hit
                     inMiniPlayer:(BOOL)inMiniPlayer
                    atScreenPoint:(NSPoint)screenPt
                         localPt:(NSPoint)localPt
                    fallbackEvent:(nullable NSEvent *)event {
    [self presentContextMenuForTile:hit
                       inMiniPlayer:inMiniPlayer
                      atScreenPoint:screenPt
                           localPt:localPt
                      fallbackEvent:event
         includeHiddenNativeActions:NO];
}

- (void)presentContextMenuForTile:(nullable DKTile *)hit
                     inMiniPlayer:(BOOL)inMiniPlayer
                    atScreenPoint:(NSPoint)screenPt
                         localPt:(NSPoint)localPt
                    fallbackEvent:(nullable NSEvent *)event
       includeHiddenNativeActions:(BOOL)includeHidden {
    // Freeze magnification animation, fishCenter, hover & autohide right where they are
    // (mirrors -[Tile showMenu:fromKeyboard:options:] @ 0x10002fd2c + DockBar.menuTile).
    [self beginContextMenuFreezeForTile:hit atScreenPoint:screenPt];

    NSMenu *menu = inMiniPlayer
        ? [self contextMenuForMiniPlayer]
        : (hit ? [self.actions contextMenuForTile:hit includeHiddenNativeActions:includeHidden] : [self.actions dockSettingsMenu]);
    menu.delegate = self;
    [menu update];

    NSRect anchorRect = inMiniPlayer
        ? self.miniPlayerCurrentFrame
        : (hit ? hit.currentFrame : NSMakeRect(localPt.x - 12.0, localPt.y - 12.0, 24.0, 24.0));
    [self presentMenu:menu relativeToAnchorRect:anchorRect fallbackEvent:event];

    // Guarantees unfreeze immediately upon dismissal even if NSMenu skips menuDidClose:
    [self endContextMenuFreeze];
}

- (void)dockViewMouseDown:(NSEvent *)event {
    [self cancelLongPressMenuTimer];
    self.longPressMenuOpened = NO;
    self.mouseDownEvent = nil;

    // Control + Click opens the same context menu and freezes the Dock just like two-finger tap/click
    if ((event.modifierFlags & NSEventModifierFlagControl) != 0) {
        [self dockViewRightMouseDown:event];
        return;
    }
    NSPoint localPt = event.locationInWindow;
    NSPoint screenPt = [self.dockWindow convertPointToScreen:localPt];
    self.mouseDownScreenPt = screenPt;

    // Interactive Mini Player controls (Previous / Play-Pause / Next / Like / Artwork click -> open app)
    if (self.miniPlayerSpringPos > 0.35 && NSPointInRect(localPt, self.miniPlayerCurrentFrame)) {
        CGPoint mpLocal = CGPointMake(localPt.x - self.miniPlayerCurrentFrame.origin.x,
                                      localPt.y - self.miniPlayerCurrentFrame.origin.y);
        DKMiniPlayerHitRegion reg = [self.miniPlayerLayer hitRegionAtLocalPoint:mpLocal];
        self.miniPlayerPressedRegion = reg;
        self.miniPlayerLayer.pressedRegion = reg;
        return;
    }

    // Interactive Messages unread contact avatars (click opens thread; drag >= 6pt reorders Messages pill)
    if (self.messagesPillSpringPos > 0.35 && !CGRectIsEmpty(self.messagesPillLayer.frame) &&
        CGRectContainsPoint(self.messagesPillLayer.frame, localPt)) {
        CGPoint pillLocal = CGPointMake(localPt.x - self.messagesPillLayer.frame.origin.x,
                                        localPt.y - self.messagesPillLayer.frame.origin.y);
        NSInteger avIdx = [self.messagesPillLayer avatarIndexAtLocalPoint:pillLocal];
        if (avIdx >= 0) {
            self.pressedMessagesAvatarIndex = avIdx;
            self.messagesPillLayer.pressedAvatarIndex = avIdx;
            return;
        }
        // Pressing on empty glass area of Messages pill (not the Messages app icon) prepares pill drag
        DKTile *msgTile = [self.model tileForBundleIdentifier:@"com.apple.MobileSMS"];
        if (!msgTile || !NSPointInRect(localPt, msgTile.currentFrame)) {
            self.messagesPillBodyPressed = YES;
            return;
        }
    }

    // Interactive Inline Calendar capsule content region (click opens meeting URL, grants access, or toggles month popover)
    if (self.calendarPillSpringPos > 0.35 && !CGRectIsEmpty(self.calendarPillLayer.frame) &&
        CGRectContainsPoint(self.calendarPillLayer.frame, localPt)) {
        CGPoint calLocal = CGPointMake(localPt.x - self.calendarPillLayer.frame.origin.x,
                                       localPt.y - self.calendarPillLayer.frame.origin.y);
        if ([self.calendarPillLayer containsContentHitLocalPoint:calLocal]) {
            self.calendarPillPressed = YES;
            self.calendarPillLayer.pressed = YES;
            return;
        }
    }

    // Interactive Inline Weather capsule content region (click toggles 1:1 Liquid Glass forecast popover)
    if (self.weatherPillSpringPos > 0.35 && !CGRectIsEmpty(self.weatherPillLayer.frame) &&
        CGRectContainsPoint(self.weatherPillLayer.frame, localPt)) {
        CGPoint wLocal = CGPointMake(localPt.x - self.weatherPillLayer.frame.origin.x,
                                     localPt.y - self.weatherPillLayer.frame.origin.y);
        if ([self.weatherPillLayer containsContentHitLocalPoint:wLocal]) {
            self.weatherPillPressed = YES;
            self.weatherPillLayer.pressed = YES;
            return;
        }
    }

    DKTile *hit = [self tileAtLocalPoint:localPt];
    if (!hit) return;

    if (hit.kind == DKTileKindSeparator || hit.kind == DKTileKindRecentSeparator) {
        self.draggingSeparatorResize = YES;
        self.resizeStartTileSize = self.model.preferences.tileSize;
        [self.labelWindow hideTooltip];
        return;
    }

    self.pressedTile = hit;
    self.mouseDownEvent = event;
    [self cancelHoverOverlayTimers];
    if (self.windowPreviewController.isVisible) {
        [self.windowPreviewController dismissAnimated:NO];
    }
    if (self.calendarPeekController.isVisible) {
        [self.calendarPeekController dismissAnimated:NO];
    }
    if (self.weatherPeekController.isVisible) {
        [self.weatherPeekController dismissAnimated:NO];
    }
    [hit.layer setPressedDimmed:YES animated:YES];
    if (self.model.preferences.enablePressScale) {
        [hit beginPressScaleAtMs:CACurrentMediaTime() * 1000.0];
        [self wakeupAnimationLoop];
    }

    // Exact Dock.app 1:1 press-and-hold (popup-delay = 0.50s) opens the speech-bubble context menu!
    if (hit.kind != DKTileKindSpacer) {
        __weak typeof(self) weakSelf = self;
        __weak DKTile *weakTile = hit;
        NSPoint downLocal = localPt;
        NSPoint downScreen = screenPt;
        self.longPressMenuTimer = [NSTimer scheduledTimerWithTimeInterval:[self menuPopupInterval]
                                                                  repeats:NO
                                                                    block:^(NSTimer * _Nonnull timer) {
            (void)timer;
            __strong typeof(weakSelf) s = weakSelf;
            DKTile *t = weakTile;
            if (!s || !t) return;
            s.longPressMenuTimer = nil;
            if (s.pressedTile != t || s.draggedTile != nil || s.contextMenuOpen) return;
            // Confirm pointer has not moved beyond Dock.app's 5pt Chebyshev drag threshold
            NSPoint cur = NSEvent.mouseLocation;
            if (MAX(fabs(cur.x - downScreen.x), fabs(cur.y - downScreen.y)) > 5.0) return;

            s.longPressMenuOpened = YES;
            s.pressedTile = nil;
            if (s.model.preferences.enablePressScale) {
                [t endPressScaleAtMs:CACurrentMediaTime() * 1000.0];
            }
            NSEvent *ev = s.mouseDownEvent;
            s.mouseDownEvent = nil;
            [s presentContextMenuForTile:t inMiniPlayer:NO atScreenPoint:downScreen localPt:downLocal fallbackEvent:ev];
        }];
    }
}

- (void)clearDragMergeCandidate {
    [self.mergeDwellTimer invalidate];
    self.mergeDwellTimer = nil;
    if (self.mergeTargetTile) {
        self.mergeTargetTile.layer.mergeTargetHighlighted = NO;
        self.mergeTargetTile = nil;
    }
    self.pendingMergeCandidate = nil;
    if (self.tileDragWindow) {
        self.tileDragWindow.alphaValue = 1.0;
    }
}

- (BOOL)isTileHostingExpandedWidgetPill:(nullable DKTile *)tile {
    if (!tile) return NO;
    if ([tile.bundleIdentifier isEqualToString:@"com.apple.MobileSMS"] &&
        self.model.preferences.showMessagesPill && self.messagesPillSpringPos > 0.25) {
        return YES;
    }
    if ([self isCalendarTile:tile] &&
        self.model.preferences.showCalendarWidget &&
        self.model.preferences.calendarDisplayStyle == DKCalendarDisplayStyleInlineDock &&
        self.calendarPillSpringPos > 0.25) {
        return YES;
    }
    if ([self isWeatherTile:tile] &&
        self.model.preferences.showWeatherWidget &&
        self.model.preferences.weatherDisplayStyle == DKWeatherDisplayStyleInlineDock &&
        self.weatherPillSpringPos > 0.25) {
        return YES;
    }
    return NO;
}

- (nullable DKTile *)mergeCandidateForDraggedTile:(DKTile *)dragged atLocalPoint:(NSPoint)localPt {
    if (!dragged || dragged.kind != DKTileKindApplication || dragged == self.model.finderTile) {
        return nil;
    }
    // Widget Dock pills (Messages, Calendar, Weather, Mini Player) reorder freely across the Dock
    // and NEVER merge into an App Group!
    if (self.draggingWidgetAttachedTile || [self isTileHostingExpandedWidgetPill:dragged]) {
        return nil;
    }
    for (DKTile *cand in self.model.allTiles) {
        if (cand == dragged || cand == self.model.finderTile) continue;
        if ([self isTileHostingExpandedWidgetPill:cand]) continue;
        BOOL eligible = (cand.kind == DKTileKindAppGroup) ||
                        (cand.kind == DKTileKindApplication && [self.model tileIsInAppsSection:cand]);
        if (!eligible) continue;
        NSRect frame = cand.currentFrame;
        if (NSIsEmptyRect(frame)) continue;
        // Inner 56% horizontal / 72% vertical center pocket triggers iOS-style folder merge;
        // outer edges stay dedicated to smooth Dock reordering.
        NSRect centerPocket = NSInsetRect(frame, frame.size.width * 0.22, frame.size.height * 0.14);
        if (NSPointInRect(localPt, centerPocket)) {
            return cand;
        }
    }
    return nil;
}

- (void)showTileDragWindowWithImage:(nullable NSImage *)image iconSize:(CGFloat)iconSize atScreenPoint:(NSPoint)screenPt {
    [self teardownTileDragWindow];
    CGFloat sz = MAX(48.0, MIN(96.0, iconSize));
    const CGFloat badgeBandH = 26.0;
    CGFloat winW = MAX(sz, 132.0);
    CGFloat winH = sz + badgeBandH;
    NSRect frame = NSMakeRect(screenPt.x - winW * 0.5,
                              screenPt.y - badgeBandH - sz * 0.5,
                              winW,
                              winH);
    NSPanel *dw = [[NSPanel alloc] initWithContentRect:frame
                                             styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
                                               backing:NSBackingStoreBuffered
                                                 defer:NO];
    dw.opaque = NO;
    dw.backgroundColor = NSColor.clearColor;
    dw.ignoresMouseEvents = YES;
    dw.level = kCGDockWindowLevel + 5;

    NSView *root = [[NSView alloc] initWithFrame:NSMakeRect(0.0, 0.0, winW, winH)];
    root.wantsLayer = YES;
    root.layer.masksToBounds = NO;

    NSImageView *iv = [[NSImageView alloc] initWithFrame:NSMakeRect((winW - sz) * 0.5, badgeBandH, sz, sz)];
    iv.image = image;
    iv.imageScaling = NSImageScaleProportionallyUpOrDown;
    [root addSubview:iv];

    // Quiet macOS-native frosted action pill ("Remove" / "Remove Group" / "Ungroup") shown only when far off Dock
    NSView *badge = [[NSView alloc] initWithFrame:NSMakeRect((winW - 76.0) * 0.5, 2.0, 76.0, 20.0)];
    badge.wantsLayer = YES;
    badge.layer.cornerRadius = 10.0;
    badge.layer.cornerCurve = kCACornerCurveContinuous;
    badge.layer.backgroundColor = [NSColor colorWithSRGBRed:0.10 green:0.11 blue:0.13 alpha:0.84].CGColor;
    badge.layer.borderWidth = 0.5;
    badge.layer.borderColor = [NSColor colorWithWhite:1.0 alpha:0.20].CGColor;
    badge.alphaValue = 0.0;

    NSTextField *lbl = [NSTextField labelWithString:@""];
    lbl.font = [NSFont systemFontOfSize:11.0 weight:NSFontWeightMedium];
    lbl.textColor = [NSColor colorWithWhite:1.0 alpha:0.96];
    lbl.alignment = NSTextAlignmentCenter;
    lbl.frame = badge.bounds;
    [badge addSubview:lbl];
    [root addSubview:badge];

    dw.contentView = root;
    [dw orderFrontRegardless];
    self.tileDragWindow = dw;
    self.tileDragBadgeView = badge;
    self.tileDragBadgeLabel = lbl;
    self.tileDragIconSize = sz;
}

- (void)moveTileDragWindowToScreenPoint:(NSPoint)screenPt {
    if (!self.tileDragWindow) return;
    const CGFloat badgeBandH = 26.0;
    CGFloat winW = self.tileDragWindow.frame.size.width;
    CGFloat sz = (self.tileDragIconSize > 1.0) ? self.tileDragIconSize : 60.0;
    [self.tileDragWindow setFrameOrigin:NSMakePoint(screenPt.x - winW * 0.5,
                                                    screenPt.y - badgeBandH - sz * 0.5)];
}

- (void)updateTileDragActionBadgeTitle:(nullable NSString *)title {
    NSView *badge = self.tileDragBadgeView;
    NSTextField *lbl = self.tileDragBadgeLabel;
    if (!badge || !lbl || !self.tileDragWindow) return;

    if (title.length == 0) {
        if (badge.alphaValue > 0.01) {
            badge.alphaValue = 0.0;
        }
        return;
    }

    if (![lbl.stringValue isEqualToString:title]) {
        lbl.stringValue = title;
        NSSize tsz = [title sizeWithAttributes:@{ NSFontAttributeName: lbl.font }];
        CGFloat pillW = MIN(self.tileDragWindow.frame.size.width - 4.0, MAX(64.0, ceil(tsz.width) + 18.0));
        CGFloat pillH = 20.0;
        CGFloat winW = self.tileDragWindow.frame.size.width;
        badge.frame = NSMakeRect(round((winW - pillW) * 0.5), 2.0, pillW, pillH);
        lbl.frame = NSMakeRect(0.0, floor((pillH - ceil(tsz.height)) * 0.5) - 0.5, pillW, ceil(tsz.height) + 1.0);
    }
    if (badge.alphaValue < 0.99) {
        badge.alphaValue = 1.0;
    }
}

- (void)updateDraggedTileBadgeAtScreenPoint:(NSPoint)screenPt modifierFlags:(NSEventModifierFlags)mods {
    if (!self.draggedTile || !self.draggedTile.isRemovable || self.draggingWidgetAttachedTile) {
        [self updateTileDragActionBadgeTitle:nil];
        return;
    }
    DKFloatRect ff = self.lastLayout.floorFrame;
    NSRect floorRect = NSMakeRect(ff.x0, ff.y0, DKFloatRectWidth(ff), DKFloatRectHeight(ff));
    NSRect keepZone = NSInsetRect(floorRect, -110.0, -110.0);
    if (NSPointInRect(screenPt, keepZone)) {
        [self updateTileDragActionBadgeTitle:nil];
        return;
    }
    if (self.draggedTile.kind == DKTileKindAppGroup) {
        BOOL optHeld = ((mods & NSEventModifierFlagOption) != 0);
        [self updateTileDragActionBadgeTitle:optHeld
            ? NSLocalizedString(@"Ungroup", nil)
            : NSLocalizedString(@"Remove Group", nil)];
    } else {
        [self updateTileDragActionBadgeTitle:NSLocalizedString(@"Remove", nil)];
    }
}

- (void)teardownTileDragWindow {
    if (self.dragFlagsMonitor) {
        [NSEvent removeMonitor:self.dragFlagsMonitor];
        self.dragFlagsMonitor = nil;
    }
    if (self.tileDragWindow) {
        [self.tileDragWindow orderOut:nil];
        self.tileDragWindow = nil;
    }
    self.tileDragBadgeView = nil;
    self.tileDragBadgeLabel = nil;
    self.tileDragIconSize = 0.0;
}

- (BOOL)beginDragOutOfAppRecord:(DKTileRecord *)record
                  fromGroupTile:(DKTile *)sourceGroup
                        atIndex:(NSUInteger)index
                  atScreenPoint:(NSPoint)startScreenPt {
    if (!record || !sourceGroup || sourceGroup.kind != DKTileKindAppGroup) return NO;
    if (index >= sourceGroup.groupItems.count) return NO;

    [self.appGroupController dismissAnimated:YES];
    self.appGroupOpenFreeze = NO;
    [self.labelWindow hideTooltip];

    NSImage *ic = nil;
    if ([record.bundleIdentifier isEqualToString:@"com.apple.iCal"]) {
        ic = [DKTrashMonitor calendarIconForDate:NSDate.date size:128.0];
    } else if (record.path.length > 0 && [NSFileManager.defaultManager fileExistsAtPath:record.path]) {
        ic = [NSWorkspace.sharedWorkspace iconForFile:record.path];
    } else if (record.bundleIdentifier.length > 0) {
        NSURL *u = [NSWorkspace.sharedWorkspace URLForApplicationWithBundleIdentifier:record.bundleIdentifier];
        if (u) ic = [NSWorkspace.sharedWorkspace iconForFile:u.path];
    }
    if (!ic) ic = [NSImage imageNamed:NSImageNameApplicationIcon];

    CGFloat iconSz = MAX(52.0, MIN(84.0, (CGFloat)self.model.preferences.tileSize));
    [self showTileDragWindowWithImage:ic iconSize:iconSz atScreenPoint:startScreenPt];

    __block DKTile *targetGroupTile = nil;
    __block NSUInteger plannedGapIdx = NSNotFound;
    __block BOOL inDockZone = NO;
    __block BOOL farOffDock = NO;
    __block BOOL cancelled = NO;
    NSPoint curPt = startScreenPt;

    void (^updateAtPoint)(NSPoint) = ^(NSPoint sp) {
        [self moveTileDragWindowToScreenPoint:sp];
        DKFloatRect ff = self.lastLayout.floorFrame;
        NSRect floorRect = NSMakeRect(ff.x0, ff.y0, DKFloatRectWidth(ff), DKFloatRectHeight(ff));
        NSRect dockZone = NSInsetRect(floorRect, -64.0, -64.0);
        NSRect keepZone = NSInsetRect(floorRect, -110.0, -110.0);

        if (NSPointInRect(sp, dockZone)) {
            inDockZone = YES;
            farOffDock = NO;
            [self updateTileDragActionBadgeTitle:nil];
            NSPoint localPt = [self.dockWindow convertPointFromScreen:sp];

            // Allow dropping directly into a different App Group tile on the Dock
            DKTile *groupHit = nil;
            for (DKTile *cand in self.model.allTiles) {
                if (cand.kind != DKTileKindAppGroup || cand == sourceGroup) continue;
                NSRect pocket = NSInsetRect(cand.currentFrame, cand.currentFrame.size.width * 0.20, cand.currentFrame.size.height * 0.14);
                if (NSPointInRect(localPt, pocket)) {
                    groupHit = cand;
                    break;
                }
            }
            if (groupHit) {
                targetGroupTile = groupHit;
                plannedGapIdx = NSNotFound;
                [self setExternalDragGapOpen:NO atIndex:0];
                [self setExternalDragHighlightTileInternal:groupHit];
            } else {
                targetGroupTile = nil;
                [self setExternalDragHighlightTileInternal:nil];
                plannedGapIdx = [self externalPinIndexForLocalPoint:localPt inAppsSection:YES];
                [self setExternalDragGapOpen:YES atIndex:plannedGapIdx];
            }
        } else {
            inDockZone = NO;
            targetGroupTile = nil;
            plannedGapIdx = NSNotFound;
            [self setExternalDragHighlightTileInternal:nil];
            [self setExternalDragGapOpen:NO atIndex:0];
            farOffDock = !NSPointInRect(sp, keepZone);
            [self updateTileDragActionBadgeTitle:farOffDock ? NSLocalizedString(@"Remove", nil) : nil];
        }
        [self renderFrameAtMs:CACurrentMediaTime() * 1000.0];
    };

    updateAtPoint(curPt);

    NSEventMask trackMask = NSEventMaskLeftMouseDragged | NSEventMaskLeftMouseUp | NSEventMaskFlagsChanged | NSEventMaskKeyDown;
    BOOL tracking = YES;
    while (tracking) {
        NSEvent *ev = [NSApp nextEventMatchingMask:trackMask
                                         untilDate:[NSDate dateWithTimeIntervalSinceNow:1.0 / 60.0]
                                            inMode:NSEventTrackingRunLoopMode
                                           dequeue:YES];
        curPt = NSEvent.mouseLocation;
        if (!ev) {
            if (!CGEventSourceButtonState(kCGEventSourceStateCombinedSessionState, kCGMouseButtonLeft)) {
                tracking = NO;
            } else {
                updateAtPoint(curPt);
            }
            continue;
        }
        if (ev.type == NSEventTypeKeyDown) {
            if (ev.keyCode == 53) { // Escape cancels cleanly
                cancelled = YES;
                tracking = NO;
            }
        } else if (ev.type == NSEventTypeLeftMouseUp) {
            updateAtPoint(curPt);
            tracking = NO;
        } else {
            updateAtPoint(curPt);
        }
    }

    [self clearExternalDragVisualState];
    [self teardownTileDragWindow];

    if (!cancelled) {
        if (targetGroupTile && targetGroupTile != sourceGroup) {
            [self.model moveAppAtIndex:index fromGroupTile:sourceGroup toGroupTile:targetGroupTile];
        } else if (inDockZone && plannedGapIdx != NSNotFound) {
            [self.model moveAppAtIndex:index fromGroupTile:sourceGroup toDockOverallIndex:plannedGapIdx];
        } else if (farOffDock) {
            if ([self.model removeAppAtIndex:index fromGroupTile:sourceGroup pinBackToDock:NO]) {
                if (sourceGroup.groupItems.count == 0) {
                    [self.model removeTile:sourceGroup];
                }
                DKShowPoofAtScreenPoint(curPt);
            }
        }
    }

    [self relayoutImmediate];
    [self reconcilePointerAtScreenPoint:NSEvent.mouseLocation];
    return YES;
}

- (void)beginDraggingTile:(DKTile *)tile atScreenPoint:(NSPoint)screenPt {
    self.draggedTile = tile;
    if ([self isTileHostingExpandedWidgetPill:tile]) {
        self.draggingWidgetAttachedTile = YES;
    }
    [self clearDragMergeCandidate];
    [self.labelWindow hideTooltip];
    [self.stackController dismiss];
    [self.appGroupController dismiss];
    [self.calendarPeekController dismissAnimated:NO];
    [self.weatherPeekController dismissAnimated:NO];

    CGFloat sz = MAX(48.0, MIN(96.0, tile.currentFrame.size.width));
    NSImage *dragImg = (tile.kind == DKTileKindAppGroup)
        ? [DKTile renderAppGroupIconForItems:tile.groupItems darkAppearance:[self isDarkAppearance]]
        : tile.icon;
    [self showTileDragWindowWithImage:dragImg iconSize:sz atScreenPoint:screenPt];

    __weak typeof(self) weakSelf = self;
    self.dragFlagsMonitor = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskFlagsChanged handler:^NSEvent * _Nullable(NSEvent *ev) {
        __strong typeof(weakSelf) s = weakSelf;
        if (s && s.draggedTile) {
            [s updateDraggedTileBadgeAtScreenPoint:NSEvent.mouseLocation modifierFlags:ev.modifierFlags];
        }
        return ev;
    }];
}

#pragma mark - Draggable Widget Dock Pills (Mini Player, Weather, Calendar, Messages)

- (NSString *)prefKeyForWidgetPill:(DKDraggedWidgetPill)pill {
    switch (pill) {
        case DKDraggedWidgetPillMiniPlayer: return @"miniplayer";
        case DKDraggedWidgetPillWeather:    return @"weather";
        case DKDraggedWidgetPillCalendar:   return @"calendar";
        default: return @"";
    }
}

- (BOOL)moveWidgetPillWithKey:(NSString *)pillKey toDockIndex:(NSInteger)dockIndex {
    DKPreferences *p = self.model.preferences;
    NSUInteger count = self.model.allTiles.count;
    NSInteger clamped = dockIndex;
    if (clamped >= 0) {
        NSInteger maxIdx = (count > 1) ? (NSInteger)(count - 1) : (NSInteger)count;
        if (clamped < 1 && count > 1) clamped = 1;
        if (clamped > maxIdx) clamped = maxIdx;
    }
    if ([pillKey isEqualToString:@"miniplayer"]) {
        p.miniPlayerDockIndex = clamped;
    } else if ([pillKey isEqualToString:@"weather"]) {
        p.weatherPillDockIndex = clamped;
    } else if ([pillKey isEqualToString:@"calendar"]) {
        p.calendarPillDockIndex = clamped;
    } else {
        return NO;
    }
    [p save];
    [self relayoutImmediate];
    return YES;
}

- (void)showWidgetPillDragWindowForPill:(DKDraggedWidgetPill)pill atScreenPoint:(NSPoint)screenPt {
    [self teardownTileDragWindow];
    CALayer *srcLayer = nil;
    CGFloat radius = 16.0;
    if (pill == DKDraggedWidgetPillMiniPlayer) {
        srcLayer = self.miniPlayerLayer;
        radius = MAX(12.0, self.miniPlayerLayer.cardCornerRadius);
    } else if (pill == DKDraggedWidgetPillWeather) {
        srcLayer = self.weatherPillLayer;
        radius = MAX(12.0, self.weatherPillLayer.capsuleCornerRadius);
    } else if (pill == DKDraggedWidgetPillCalendar) {
        srcLayer = self.calendarPillLayer;
        radius = MAX(12.0, self.calendarPillLayer.capsuleCornerRadius);
    }
    if (!srcLayer || srcLayer.bounds.size.width < 12.0 || srcLayer.bounds.size.height < 12.0) return;

    CGSize sz = srcLayer.bounds.size;
    CGFloat scale = 2.0;
    size_t pw = (size_t)ceil(sz.width * scale);
    size_t ph = (size_t)ceil(sz.height * scale);
    CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef ctx = CGBitmapContextCreate(NULL, pw, ph, 8, pw * 4, cs,
                                             kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(cs);
    NSImage *snapImg = nil;
    if (ctx) {
        CGContextScaleCTM(ctx, scale, scale);
        float prevOp = srcLayer.opacity;
        srcLayer.opacity = 1.0f;
        [srcLayer renderInContext:ctx];
        srcLayer.opacity = prevOp;
        CGImageRef cg = CGBitmapContextCreateImage(ctx);
        CGContextRelease(ctx);
        if (cg) {
            snapImg = [[NSImage alloc] initWithCGImage:cg size:sz];
            CGImageRelease(cg);
        }
    }

    CGFloat pad = 10.0;
    CGFloat winW = sz.width + pad * 2.0;
    CGFloat winH = sz.height + pad * 2.0;
    NSRect frame = NSMakeRect(screenPt.x - winW * 0.5, screenPt.y - winH * 0.5, winW, winH);
    NSPanel *dw = [[NSPanel alloc] initWithContentRect:frame
                                             styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
                                               backing:NSBackingStoreBuffered
                                                 defer:NO];
    dw.opaque = NO;
    dw.backgroundColor = NSColor.clearColor;
    dw.ignoresMouseEvents = YES;
    dw.hasShadow = YES;
    dw.level = kCGDockWindowLevel + 5;

    NSView *root = [[NSView alloc] initWithFrame:NSMakeRect(0.0, 0.0, winW, winH)];
    root.wantsLayer = YES;
    root.layer.masksToBounds = NO;

    DKGlassFloorView *glass = [[DKGlassFloorView alloc] initWithFrame:NSMakeRect(pad, pad, sz.width, sz.height)];
    glass.glassStyle = DKGlassStyleLiquidSquircle;
    glass.darkAppearance = [self isDarkAppearance];
    glass.cornerRadius = radius;
    [root addSubview:glass];

    if (snapImg) {
        NSImageView *iv = [[NSImageView alloc] initWithFrame:NSMakeRect(pad, pad, sz.width, sz.height)];
        iv.image = snapImg;
        iv.imageScaling = NSImageScaleAxesIndependently;
        [root addSubview:iv positioned:NSWindowAbove relativeTo:glass];
    }

    dw.contentView = root;
    [dw orderFrontRegardless];
    self.tileDragWindow = dw;
    self.tileDragIconSize = sz.height;
}

- (void)beginDraggingWidgetPill:(DKDraggedWidgetPill)pill atScreenPoint:(NSPoint)screenPt {
    if (pill == DKDraggedWidgetPillNone) return;
    self.draggedWidgetPill = pill;
    [self cancelHoverOverlayTimers];
    [self.labelWindow hideTooltip];
    [self.stackController dismiss];
    [self.appGroupController dismiss];
    [self.windowPreviewController dismissAnimated:NO];
    [self.calendarPeekController dismissAnimated:NO];
    [self.weatherPeekController dismissAnimated:NO];
    [self showWidgetPillDragWindowForPill:pill atScreenPoint:screenPt];
    [NSCursor.closedHandCursor set];
    [self relayoutImmediate];
}

- (void)updateDraggedWidgetPillAtScreenPoint:(NSPoint)screenPt {
    if (self.draggedWidgetPill == DKDraggedWidgetPillNone) return;
    if (self.tileDragWindow) {
        NSSize ws = self.tileDragWindow.frame.size;
        [self.tileDragWindow setFrameOrigin:NSMakePoint(screenPt.x - ws.width * 0.5,
                                                        screenPt.y - ws.height * 0.5)];
    }

    DKPreferences *prefs = self.model.preferences;
    NSArray<DKTile *> *tiles = self.model.allTiles;
    NSUInteger count = tiles.count;
    if (count < 2) return;

    NSPoint localPt = [self.dockWindow convertPointFromScreen:screenPt];
    BOOL isHoriz = (prefs.orientation == DKOrientationBottom);
    CGFloat pointerPrimary = isHoriz ? localPt.x : localPt.y;

    // Pick insertion index in [1 .. count - 1] (Finder locked at 0, Trash locked at last)
    NSUInteger maxIdx = count - 1;
    NSUInteger targetIdx = maxIdx;
    for (NSUInteger i = 1; i < count; ++i) {
        DKTile *t = tiles[i];
        CGFloat mid = isHoriz ? CGRectGetMidX(t.currentFrame) : CGRectGetMidY(t.currentFrame);
        if (isHoriz) {
            if (pointerPrimary < mid) {
                targetIdx = i;
                break;
            }
        } else {
            // Vertical Dock tiles flow top-to-bottom (higher Y = lower index)
            if (pointerPrimary > mid) {
                targetIdx = i;
                break;
            }
        }
    }
    if (targetIdx < 1) targetIdx = 1;
    if (targetIdx > maxIdx) targetIdx = maxIdx;

    // Also allow smoothly swapping relative order with any co-located standalone pill at targetIdx
    NSString *dragKey = [self prefKeyForWidgetPill:self.draggedWidgetPill];
    NSMutableArray<NSString *> *order = [prefs.widgetPillOrder mutableCopy] ?: [NSMutableArray arrayWithArray:@[@"calendar", @"weather", @"miniplayer"]];
    for (NSString *otherKey in @[@"calendar", @"weather", @"miniplayer"]) {
        if ([otherKey isEqualToString:dragKey]) continue;
        NSUInteger otherIdx = NSNotFound;
        CGRect otherFrame = CGRectZero;
        if ([otherKey isEqualToString:@"calendar"] && self.lastCalStandaloneInsertIdx != NSNotFound) {
            otherIdx = self.lastCalStandaloneInsertIdx;
            otherFrame = self.calendarPillCurrentFrame;
        } else if ([otherKey isEqualToString:@"weather"] && self.lastWeatherStandaloneInsertIdx != NSNotFound) {
            otherIdx = self.lastWeatherStandaloneInsertIdx;
            otherFrame = self.weatherPillCurrentFrame;
        } else if ([otherKey isEqualToString:@"miniplayer"] && self.lastMPInsertIdx != NSNotFound) {
            otherIdx = self.lastMPInsertIdx;
            otherFrame = self.miniPlayerCurrentFrame;
        }
        if (otherIdx == targetIdx && !CGRectIsEmpty(otherFrame)) {
            CGFloat otherMid = isHoriz ? CGRectGetMidX(otherFrame) : CGRectGetMidY(otherFrame);
            BOOL wantBefore = isHoriz ? (pointerPrimary < otherMid) : (pointerPrimary > otherMid);
            NSUInteger dragPos = [order indexOfObject:dragKey];
            NSUInteger otherPos = [order indexOfObject:otherKey];
            if (dragPos != NSNotFound && otherPos != NSNotFound) {
                if (wantBefore && dragPos > otherPos) {
                    [order removeObjectAtIndex:dragPos];
                    [order insertObject:dragKey atIndex:otherPos];
                    prefs.widgetPillOrder = order;
                } else if (!wantBefore && dragPos < otherPos) {
                    [order removeObjectAtIndex:dragPos];
                    [order insertObject:dragKey atIndex:otherPos];
                    prefs.widgetPillOrder = order;
                }
            }
        }
    }

    if (self.draggedWidgetPill == DKDraggedWidgetPillMiniPlayer) {
        prefs.miniPlayerDockIndex = (NSInteger)targetIdx;
    } else if (self.draggedWidgetPill == DKDraggedWidgetPillWeather) {
        prefs.weatherPillDockIndex = (NSInteger)targetIdx;
    } else if (self.draggedWidgetPill == DKDraggedWidgetPillCalendar) {
        prefs.calendarPillDockIndex = (NSInteger)targetIdx;
    }
    [self relayoutImmediate];
}

- (void)dockViewMouseDragged:(NSEvent *)event {
    NSPoint screenPt = [self.dockWindow convertPointToScreen:event.locationInWindow];
    self.lastScreenMouse = screenPt;

    if (self.draggedWidgetPill != DKDraggedWidgetPillNone) {
        [self updateDraggedWidgetPillAtScreenPoint:screenPt];
        return;
    }

    CGFloat dragDistFromDown = hypot(screenPt.x - self.mouseDownScreenPt.x, screenPt.y - self.mouseDownScreenPt.y);

    if (self.miniPlayerPressedRegion != DKMiniPlayerHitNone) {
        NSPoint localPt = event.locationInWindow;
        CGPoint mpLocal = CGPointMake(localPt.x - self.miniPlayerCurrentFrame.origin.x,
                                      localPt.y - self.miniPlayerCurrentFrame.origin.y);
        if (self.miniPlayerPressedRegion == DKMiniPlayerHitProgressBar) {
            DKNowPlayingSnapshot *snap = self.nowPlayingMonitor.currentSnapshot;
            if (snap && snap.duration > 0.5) {
                double frac = [self.miniPlayerLayer progressFractionAtLocalPoint:mpLocal];
                [self.nowPlayingMonitor seekToSeconds:frac * snap.duration];
            }
            return;
        }
        // Dragging >= 6pt anywhere on Mini Player (outside scrub bar) smoothly reorders it along the Dock
        if (dragDistFromDown >= 6.0) {
            self.miniPlayerPressedRegion = DKMiniPlayerHitNone;
            self.miniPlayerLayer.pressedRegion = DKMiniPlayerHitNone;
            [self beginDraggingWidgetPill:DKDraggedWidgetPillMiniPlayer atScreenPoint:screenPt];
            [self updateDraggedWidgetPillAtScreenPoint:screenPt];
            return;
        }
        if (NSPointInRect(localPt, self.miniPlayerCurrentFrame)) {
            DKMiniPlayerHitRegion cur = [self.miniPlayerLayer hitRegionAtLocalPoint:mpLocal];
            self.miniPlayerLayer.pressedRegion = (cur == self.miniPlayerPressedRegion) ? cur : DKMiniPlayerHitNone;
        } else {
            self.miniPlayerLayer.pressedRegion = DKMiniPlayerHitNone;
        }
        return;
    }

    // Dragging >= 6pt on Weather Pill reorders it along the Dock (never merging into an App Group)
    if (self.weatherPillPressed) {
        if (dragDistFromDown >= 6.0) {
            self.weatherPillPressed = NO;
            self.weatherPillLayer.pressed = NO;
            DKTile *wTile = (!self.weatherPillLayer.standaloneMode) ? [self.model tileForBundleIdentifier:@"com.apple.weather"] : nil;
            if (wTile && wTile.isDraggable) {
                self.draggingWidgetAttachedTile = YES;
                self.pressedTile = wTile;
                [self beginDraggingTile:wTile atScreenPoint:screenPt];
            } else {
                [self beginDraggingWidgetPill:DKDraggedWidgetPillWeather atScreenPoint:screenPt];
                [self updateDraggedWidgetPillAtScreenPoint:screenPt];
                return;
            }
        } else {
            return;
        }
    }

    // Dragging >= 6pt on Calendar Pill reorders it along the Dock (never merging into an App Group)
    if (self.calendarPillPressed) {
        if (dragDistFromDown >= 6.0) {
            self.calendarPillPressed = NO;
            self.calendarPillLayer.pressed = NO;
            DKTile *cTile = (!self.calendarPillLayer.standaloneMode) ? [self.model tileForBundleIdentifier:@"com.apple.iCal"] : nil;
            if (cTile && cTile.isDraggable) {
                self.draggingWidgetAttachedTile = YES;
                self.pressedTile = cTile;
                [self beginDraggingTile:cTile atScreenPoint:screenPt];
            } else {
                [self beginDraggingWidgetPill:DKDraggedWidgetPillCalendar atScreenPoint:screenPt];
                [self updateDraggedWidgetPillAtScreenPoint:screenPt];
                return;
            }
        } else {
            return;
        }
    }

    // Dragging >= 6pt anywhere on Messages Pill reorders Messages + unread avatars along the Dock (never into App Group)
    if (self.pressedMessagesAvatarIndex >= 0 || self.messagesPillBodyPressed) {
        if (dragDistFromDown >= 6.0) {
            self.pressedMessagesAvatarIndex = -1;
            self.messagesPillLayer.pressedAvatarIndex = -1;
            self.messagesPillBodyPressed = NO;
            DKTile *msgTile = [self.model tileForBundleIdentifier:@"com.apple.MobileSMS"];
            if (msgTile && msgTile.isDraggable) {
                self.draggingWidgetAttachedTile = YES;
                self.pressedTile = msgTile;
                [self beginDraggingTile:msgTile atScreenPoint:screenPt];
            } else {
                return;
            }
        } else {
            return;
        }
    }

    // 1. Live separator drag-to-resize (exact Dock behavior)
    if (self.draggingSeparatorResize) {
        DKOrientation o = self.model.preferences.orientation;
        CGFloat delta = 0.0;
        if (o == DKOrientationBottom) delta = screenPt.y - self.mouseDownScreenPt.y;
        else if (o == DKOrientationLeft) delta = screenPt.x - self.mouseDownScreenPt.x;
        else delta = self.mouseDownScreenPt.x - screenPt.x;

        float nextSize = roundf(fminf(DK_TILE_SIZE_MAX, fmaxf(DK_TILE_SIZE_MIN, self.resizeStartTileSize + (float)delta)));
        if (fabsf(nextSize - self.model.preferences.tileSize) >= 0.5f) {
            self.model.preferences.tileSize = nextSize;
            [self relayoutImmediate];
        }
        return;
    }

    // 2. Tile drag-reorder / drag-out-to-remove (matches Dock.app 0x100083a80 5pt Chebyshev threshold)
    if (!self.pressedTile) return;
    CGFloat chebDist = MAX(fabs(screenPt.x - self.mouseDownScreenPt.x), fabs(screenPt.y - self.mouseDownScreenPt.y));
    if (chebDist > 5.0) {
        [self cancelLongPressMenuTimer];
    }
    if (!self.pressedTile.isDraggable) return;
    CGFloat moveDist = hypot(screenPt.x - self.mouseDownScreenPt.x, screenPt.y - self.mouseDownScreenPt.y);
    if (!self.draggedTile && moveDist >= 6.0) {
        [self cancelLongPressMenuTimer];
        [self beginDraggingTile:self.pressedTile atScreenPoint:screenPt];
    }

    if (self.draggedTile) {
        [self moveTileDragWindowToScreenPoint:screenPt];
        [self updateDraggedTileBadgeAtScreenPoint:screenPt modifierFlags:event.modifierFlags];

        // Determine if cursor is still close to bar -> merge-to-group (center pocket) or live reorder
        DKFloatRect ff = self.lastLayout.floorFrame;
        NSRect floorRect = NSMakeRect(ff.x0, ff.y0, DKFloatRectWidth(ff), DKFloatRectHeight(ff));
        NSRect reorderZone = NSInsetRect(floorRect, -64.0, -64.0);
        if (NSPointInRect(screenPt, reorderZone)) {
            NSPoint localPt = [self.dockWindow convertPointFromScreen:screenPt];
            DKTile *mergeCand = [self mergeCandidateForDraggedTile:self.draggedTile atLocalPoint:localPt];
            if (mergeCand) {
                if (mergeCand != self.pendingMergeCandidate) {
                    [self clearDragMergeCandidate];
                    self.pendingMergeCandidate = mergeCand;
                    NSTimeInterval dwell = (mergeCand.kind == DKTileKindAppGroup) ? 0.10 : 0.22;
                    __weak typeof(self) weakSelf = self;
                    __weak DKTile *weakCand = mergeCand;
                    self.mergeDwellTimer = [NSTimer scheduledTimerWithTimeInterval:dwell repeats:NO block:^(NSTimer * _Nonnull timer) {
                        (void)timer;
                        __strong typeof(weakSelf) s = weakSelf;
                        DKTile *c = weakCand;
                        if (!s || !c || !s.draggedTile || s.pendingMergeCandidate != c) return;
                        s.mergeDwellTimer = nil;
                        s.mergeTargetTile = c;
                        c.layer.mergeTargetHighlighted = YES;
                        if (s.tileDragWindow) {
                            s.tileDragWindow.alphaValue = 0.86;
                        }
                        [s relayoutImmediate];
                    }];
                }
            } else {
                [self clearDragMergeCandidate];
                NSArray<DKTile *> *tiles = self.model.allTiles;
                NSUInteger bestIdx = NSNotFound;
                CGFloat bestDist = CGFLOAT_MAX;
                for (NSUInteger i = 0; i < tiles.count; ++i) {
                    DKTile *cand = tiles[i];
                    if (cand == self.draggedTile) continue;
                    CGFloat d = (self.model.preferences.orientation == DKOrientationBottom)
                        ? fabs(localPt.x - NSMidX(cand.currentFrame))
                        : fabs(localPt.y - NSMidY(cand.currentFrame));
                    if (d < bestDist) {
                        bestDist = d;
                        bestIdx = i;
                    }
                }
                if (bestIdx != NSNotFound) {
                    [self.model moveTile:self.draggedTile toOverallIndex:bestIdx];
                }
            }
        } else {
            [self clearDragMergeCandidate];
        }
        [self relayoutImmediate];
    }
}

- (void)dockViewMouseUp:(NSEvent *)event {
    [self cancelLongPressMenuTimer];
    self.mouseDownEvent = nil;
    NSPoint localPt = event.locationInWindow;
    NSPoint screenPt = [self.dockWindow convertPointToScreen:localPt];

    if (self.longPressMenuOpened) {
        self.longPressMenuOpened = NO;
        [self syncDockWindowMouseCaptureForScreenPoint:NSEvent.mouseLocation];
        return;
    }

    if (self.draggedWidgetPill != DKDraggedWidgetPillNone) {
        self.draggedWidgetPill = DKDraggedWidgetPillNone;
        [self teardownTileDragWindow];
        [NSCursor.arrowCursor set];
        [self.model.preferences save];
        [self relayoutImmediate];
        [self reconcilePointerAtScreenPoint:screenPt];
        return;
    }

    if (self.messagesPillBodyPressed) {
        self.messagesPillBodyPressed = NO;
        [self syncDockWindowMouseCaptureForScreenPoint:screenPt];
        return;
    }

    if (self.miniPlayerPressedRegion != DKMiniPlayerHitNone) {
        DKMiniPlayerHitRegion pressedReg = self.miniPlayerPressedRegion;
        self.miniPlayerPressedRegion = DKMiniPlayerHitNone;
        self.miniPlayerLayer.pressedRegion = DKMiniPlayerHitNone;

        if (self.miniPlayerSpringPos > 0.35 && NSPointInRect(localPt, NSInsetRect(self.miniPlayerCurrentFrame, -6.0, -6.0))) {
            CGPoint mpLocal = CGPointMake(localPt.x - self.miniPlayerCurrentFrame.origin.x,
                                          localPt.y - self.miniPlayerCurrentFrame.origin.y);
            if (pressedReg == DKMiniPlayerHitProgressBar) {
                DKNowPlayingSnapshot *snap = self.nowPlayingMonitor.currentSnapshot;
                if (snap && snap.duration > 0.5) {
                    double frac = [self.miniPlayerLayer progressFractionAtLocalPoint:mpLocal];
                    [self.nowPlayingMonitor seekToSeconds:frac * snap.duration];
                }
                [self syncDockWindowMouseCaptureForScreenPoint:screenPt];
                return;
            }
            DKMiniPlayerHitRegion upReg = [self.miniPlayerLayer hitRegionAtLocalPoint:mpLocal];
            if (upReg == pressedReg) {
                if (pressedReg == DKMiniPlayerHitPrevious) {
                    [self.nowPlayingMonitor sendCommand:DKMediaCommandPreviousTrack];
                } else if (pressedReg == DKMiniPlayerHitPlayPause) {
                    [self.nowPlayingMonitor sendCommand:DKMediaCommandTogglePlayPause];
                } else if (pressedReg == DKMiniPlayerHitNext) {
                    [self.nowPlayingMonitor sendCommand:DKMediaCommandNextTrack];
                } else if (pressedReg == DKMiniPlayerHitLike) {
                    [self.nowPlayingMonitor toggleFavorite];
                    [self relayoutImmediate];
                    [self wakeupAnimationLoop];
                } else if (pressedReg == DKMiniPlayerHitArtwork) {
                    [self.nowPlayingMonitor activateSourceApplication];
                }
            }
        }
        [self syncDockWindowMouseCaptureForScreenPoint:screenPt];
        return;
    }

    if (self.pressedMessagesAvatarIndex >= 0) {
        NSInteger pressedAv = self.pressedMessagesAvatarIndex;
        self.pressedMessagesAvatarIndex = -1;
        self.messagesPillLayer.pressedAvatarIndex = -1;
        if (self.messagesPillSpringPos > 0.35 && !CGRectIsEmpty(self.messagesPillLayer.frame)) {
            CGPoint pillLocal = CGPointMake(localPt.x - self.messagesPillLayer.frame.origin.x,
                                            localPt.y - self.messagesPillLayer.frame.origin.y);
            NSInteger upAv = [self.messagesPillLayer avatarIndexAtLocalPoint:pillLocal];
            if (upAv == pressedAv && (NSUInteger)upAv < self.messagesPillLayer.threads.count) {
                [self.messagesMonitor openConversationForThread:self.messagesPillLayer.threads[(NSUInteger)upAv]];
            }
        }
        [self syncDockWindowMouseCaptureForScreenPoint:screenPt];
        return;
    }

    if (self.calendarPillPressed) {
        self.calendarPillPressed = NO;
        self.calendarPillLayer.pressed = NO;
        if (self.calendarPillSpringPos > 0.35 && !CGRectIsEmpty(self.calendarPillLayer.frame)) {
            CGPoint calLocal = CGPointMake(localPt.x - self.calendarPillLayer.frame.origin.x,
                                           localPt.y - self.calendarPillLayer.frame.origin.y);
            if ([self.calendarPillLayer containsContentHitLocalPoint:calLocal]) {
                if (![DKCalendarPeekController hasCalendarAccess] && !self.calendarPeekController.hasInjectedTestEvents) {
                    __weak typeof(self) weakSelf = self;
                    [DKCalendarPeekController requestCalendarAccessWithCompletion:^(BOOL granted) {
                        __strong typeof(weakSelf) s = weakSelf;
                        if (!s) return;
                        [s syncCalendarWidgetState];
                        if (granted) {
                            [s.calendarPeekController refreshTodayEventsNow];
                        }
                    }];
                } else if (self.calendarPillLayer.activeEvent.meetingURL) {
                    [self.calendarPeekController openEventItem:self.calendarPillLayer.activeEvent];
                } else if (self.calendarPeekController.isVisible) {
                    [self.calendarPeekController dismissAnimated:YES];
                } else {
                    NSRect winF = self.dockWindow.frame;
                    NSRect pillScr = NSOffsetRect(NSRectFromCGRect(self.calendarPillCurrentFrame), winF.origin.x, winF.origin.y);
                    [self presentCalendarPeekAtScreenRect:pillScr tile:[self.model tileForBundleIdentifier:@"com.apple.iCal"]];
                }
            }
        }
        [self syncDockWindowMouseCaptureForScreenPoint:screenPt];
        return;
    }

    if (self.weatherPillPressed) {
        self.weatherPillPressed = NO;
        self.weatherPillLayer.pressed = NO;
        if (self.weatherPillSpringPos > 0.35 && !CGRectIsEmpty(self.weatherPillLayer.frame)) {
            CGPoint wLocal = CGPointMake(localPt.x - self.weatherPillLayer.frame.origin.x,
                                         localPt.y - self.weatherPillLayer.frame.origin.y);
            if ([self.weatherPillLayer containsContentHitLocalPoint:wLocal]) {
                if (self.weatherPeekController.isVisible) {
                    [self.weatherPeekController dismissAnimated:YES];
                } else {
                    NSRect winF = self.dockWindow.frame;
                    NSRect pillScr = NSOffsetRect(NSRectFromCGRect(self.weatherPillCurrentFrame), winF.origin.x, winF.origin.y);
                    [self presentWeatherPeekAtScreenRect:pillScr tile:[self.model tileForBundleIdentifier:@"com.apple.weather"]];
                }
            }
        }
        [self syncDockWindowMouseCaptureForScreenPoint:screenPt];
        return;
    }

    if (self.draggingSeparatorResize) {
        self.draggingSeparatorResize = NO;
        [self.model.preferences save];
        [NSCursor.arrowCursor set];
        [self syncDockWindowMouseCaptureForScreenPoint:screenPt];
        return;
    }

    DKTile *pressed = self.pressedTile;
    self.pressedTile = nil;

    if (pressed) {
        [pressed.layer setPressedDimmed:NO animated:YES];
        if (self.model.preferences.enablePressScale) {
            [pressed endPressScaleAtMs:CACurrentMediaTime() * 1000.0];
            [self wakeupAnimationLoop];
        }
    }

    if (self.draggedTile) {
        DKTile *dragged = self.draggedTile;
        DKTile *mergeTarget = self.mergeTargetTile;
        BOOL wasWidgetPillDrag = self.draggingWidgetAttachedTile;
        self.draggedTile = nil;
        self.draggingWidgetAttachedTile = NO;
        [self clearDragMergeCandidate];
        [self teardownTileDragWindow];

        // iOS-style Drag-to-Group merge when dropped onto a glowing target tile/group (never for widget pills)
        if (!wasWidgetPillDrag && mergeTarget && mergeTarget != dragged) {
            DKTile *mergedGroup = [self.model mergeTile:dragged intoTargetTile:mergeTarget];
            if (mergedGroup) {
                [mergedGroup beginPressScaleAtMs:CACurrentMediaTime() * 1000.0];
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(95 * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
                    [mergedGroup endPressScaleAtMs:CACurrentMediaTime() * 1000.0];
                });
                [self wakeupAnimationLoop];
                [self relayoutImmediate];
                return;
            }
        }

        // If dragged far enough from the Dock floor, remove with Poof (never delete an active widget pill)
        DKFloatRect ff = self.lastLayout.floorFrame;
        NSRect floorRect = NSMakeRect(ff.x0, ff.y0, DKFloatRectWidth(ff), DKFloatRectHeight(ff));
        NSRect keepZone = NSInsetRect(floorRect, -110.0, -110.0);
        if (!wasWidgetPillDrag && !NSPointInRect(screenPt, keepZone) && dragged.isRemovable) {
            BOOL optHeld = ((event.modifierFlags & NSEventModifierFlagOption) != 0);
            if (dragged.kind == DKTileKindAppGroup && optHeld) {
                [self.model ungroupTileToDock:dragged];
            } else if ([self.model removeTile:dragged]) {
                DKShowPoofAtScreenPoint(screenPt);
            }
        }
        [self relayoutImmediate];
        return;
    }

    // Normal click on the same tile
    if (pressed && NSPointInRect(localPt, NSInsetRect(pressed.currentFrame, -6.0, -6.0))) {
        [self.actions performPrimaryActionForTile:pressed modifierFlags:event.modifierFlags];
    }
    [self syncDockWindowMouseCaptureForScreenPoint:NSEvent.mouseLocation];
}

- (void)presentMenu:(NSMenu *)menu relativeToAnchorRect:(NSRect)anchorRect fallbackEvent:(NSEvent *)event {
    DKOrientation o = self.model.preferences.orientation;
    SEL beakSel = NSSelectorFromString(@"_popUpMenuRelativeToRect:inView:preferredEdge:");
    if (!NSIsEmptyRect(anchorRect) && [menu respondsToSelector:beakSel]) {
        // Exact macOS 27 native _NSPopupMenuWindowPopoverFrame speech-bubble menu with rounded pointer beak!
        NSRectEdge edge = NSRectEdgeMaxY;
        NSRect padded = anchorRect;
        if (o == DKOrientationBottom) {
            edge = NSRectEdgeMaxY;
            padded = NSInsetRect(anchorRect, 0.0, -4.0);
        } else if (o == DKOrientationLeft) {
            edge = NSRectEdgeMaxX;
            padded = NSInsetRect(anchorRect, -4.0, 0.0);
        } else {
            edge = NSRectEdgeMinX;
            padded = NSInsetRect(anchorRect, -4.0, 0.0);
        }
        ((BOOL (*)(id, SEL, NSRect, NSView *, NSRectEdge))objc_msgSend)(menu, beakSel, padded, self.hostView, edge);
        return;
    }

    NSSize msz = menu.size;
    if (!NSIsEmptyRect(anchorRect) && msz.height > 10.0) {
        NSRect winF = self.dockWindow.frame;
        NSRect scrF = (self.dockWindow.screen ?: NSScreen.mainScreen).visibleFrame;
        NSPoint anchor = event ? event.locationInWindow : NSMakePoint(NSMidX(anchorRect), NSMidY(anchorRect));
        if (o == DKOrientationBottom) {
            CGFloat sx = round(winF.origin.x + NSMidX(anchorRect) - msz.width * 0.5);
            if (sx < scrF.origin.x + 8.0) sx = scrF.origin.x + 8.0;
            if (sx + msz.width > NSMaxX(scrF) - 8.0) sx = NSMaxX(scrF) - 8.0 - msz.width;
            anchor = NSMakePoint(sx - winF.origin.x, round(NSMaxY(anchorRect) + 8.0));
        } else if (o == DKOrientationLeft) {
            CGFloat sy = round(winF.origin.y + NSMidY(anchorRect) - msz.height * 0.5);
            if (sy < scrF.origin.y + 8.0) sy = scrF.origin.y + 8.0;
            if (sy + msz.height > NSMaxY(scrF) - 8.0) sy = NSMaxY(scrF) - 8.0 - msz.height;
            anchor = NSMakePoint(round(NSMaxX(anchorRect) + 10.0), sy - winF.origin.y);
        } else {
            CGFloat sy = round(winF.origin.y + NSMidY(anchorRect) - msz.height * 0.5);
            if (sy < scrF.origin.y + 8.0) sy = scrF.origin.y + 8.0;
            if (sy + msz.height > NSMaxY(scrF) - 8.0) sy = NSMaxY(scrF) - 8.0 - msz.height;
            anchor = NSMakePoint(round(NSMinX(anchorRect) - 10.0 - msz.width), sy - winF.origin.y);
        }
        [menu popUpMenuPositioningItem:nil atLocation:anchor inView:self.hostView];
    } else if (event) {
        [NSMenu popUpContextMenu:menu withEvent:event forView:self.hostView];
    }
}

- (void)dockViewRightMouseDown:(NSEvent *)event {
    [self cancelLongPressMenuTimer];
    NSPoint localPt = event.locationInWindow;
    NSPoint screenPt = [self.dockWindow convertPointToScreen:localPt];
    BOOL inMiniPlayer = (self.miniPlayerSpringPos > 0.35 && NSPointInRect(localPt, self.miniPlayerCurrentFrame));
    DKTile *hit = inMiniPlayer ? nil : [self tileAtLocalPoint:localPt];
    // Shift + Right-Click invokes Tier 2 on-demand hidden native Dock menu merge (0% flash on normal right-click!)
    BOOL includeHidden = ((event.modifierFlags & NSEventModifierFlagShift) != 0);
    [self presentContextMenuForTile:hit
                       inMiniPlayer:inMiniPlayer
                      atScreenPoint:screenPt
                           localPt:localPt
                      fallbackEvent:event
         includeHiddenNativeActions:includeHidden];
}

- (void)dockViewScrollWheel:(NSEvent *)event {
    if (self.contextMenuOpen) return;
    NSEventPhase phase = event.phase;
    BOOL isTrackpad = (phase != NSEventPhaseNone || event.momentumPhase != NSEventPhaseNone);

    if (phase == NSEventPhaseMayBegin || phase == NSEventPhaseBegan) {
        self.scrollToOpenAccumDelta = 0.0;
        self.scrollToOpenTriggered = NO;
    }

    // 1. Exact Dock.app scroll-to-open gesture: intentional swipe/scroll away from Dock edge
    //    triggers App Exposé on running apps, opens Folder Stacks, or opens App Groups.
    if (!self.scrollToOpenTriggered && event.momentumPhase == NSEventPhaseNone) {
        DKOrientation orient = self.model.preferences.orientation;
        CGFloat rawDelta = (orient == DKOrientationBottom)
            ? event.scrollingDeltaY
            : ((orient == DKOrientationLeft) ? event.scrollingDeltaX : -event.scrollingDeltaX);
        // Trackpad natural scroll ("directionInvertedFromDevice"): upward finger swipe produces negative Y
        // (non-inverted produces positive Y); accept strong upward swipe cleanly along open normal.
        CGFloat openAxisDelta = event.isDirectionInvertedFromDevice ? -rawDelta : rawDelta;
        if (!event.hasPreciseScrollingDeltas) {
            openAxisDelta *= 10.0;
        }
        if (openAxisDelta > 0.0) {
            self.scrollToOpenAccumDelta += openAxisDelta;
        } else if (openAxisDelta < -4.0) {
            self.scrollToOpenAccumDelta = 0.0;
        }
        double nowSec = CACurrentMediaTime();
        CGFloat threshold = isTrackpad ? 26.0 : 18.0;
        if (self.scrollToOpenAccumDelta >= threshold && (nowSec - self.scrollToOpenLastTriggerSec) > 0.45) {
            DKTile *hit = [self tileAtLocalPoint:event.locationInWindow];
            if (hit) {
                if (hit.kind == DKTileKindFolder) {
                    self.scrollToOpenTriggered = YES;
                    self.scrollToOpenLastTriggerSec = nowSec;
                    self.scrollToOpenAccumDelta = 0.0;
                    [self actions:self.actions didRequestShowFolderStack:hit];
                    return;
                } else if (hit.kind == DKTileKindAppGroup) {
                    self.scrollToOpenTriggered = YES;
                    self.scrollToOpenLastTriggerSec = nowSec;
                    self.scrollToOpenAccumDelta = 0.0;
                    [self actions:self.actions didRequestShowAppGroup:hit];
                    return;
                } else if ([self isCalendarTile:hit]) {
                    self.scrollToOpenTriggered = YES;
                    self.scrollToOpenLastTriggerSec = nowSec;
                    self.scrollToOpenAccumDelta = 0.0;
                    [self presentCalendarPeekForTile:hit];
                    return;
                } else if ([self isWeatherTile:hit]) {
                    self.scrollToOpenTriggered = YES;
                    self.scrollToOpenLastTriggerSec = nowSec;
                    self.scrollToOpenAccumDelta = 0.0;
                    [self presentWeatherPeekForTile:hit];
                    return;
                } else if (hit.kind == DKTileKindApplication && hit.running && !hit.notResponding) {
                    self.scrollToOpenTriggered = YES;
                    self.scrollToOpenLastTriggerSec = nowSec;
                    self.scrollToOpenAccumDelta = 0.0;
                    [self.actions executeCommand:DKMenuCommandShowAllWindows forTile:hit];
                    return;
                }
            }
        }
    }

    // 2. Preserve 1:1 two-finger touch magnification freeze
    if (phase == NSEventPhaseMayBegin || phase == NSEventPhaseBegan || phase == NSEventPhaseChanged) {
        if (!self.twoFingerTouchActive) {
            NSPoint screenPt = [self.dockWindow convertPointToScreen:event.locationInWindow];
            self.twoFingerTouchActive = YES;
            [self freezeFisheyeInPlaceAtScreenPoint:screenPt];
            [self relayoutImmediate];
        }
        // Reset safety timeout so a swallowed NSEventPhaseCancelled never leaves the Dock stuck frozen
        [self.twoFingerSafetyTimer invalidate];
        __weak typeof(self) weakSelf = self;
        self.twoFingerSafetyTimer = [NSTimer scheduledTimerWithTimeInterval:0.85 repeats:NO block:^(NSTimer * _Nonnull timer) {
            (void)timer;
            __strong typeof(weakSelf) s = weakSelf;
            if (!s) return;
            s.twoFingerSafetyTimer = nil;
            if (s.twoFingerTouchActive) {
                s.twoFingerTouchActive = NO;
                if (!s.isMagnificationFrozen) {
                    [s reconcilePointerAtScreenPoint:NSEvent.mouseLocation];
                }
            }
        }];
    } else if (phase == NSEventPhaseEnded || phase == NSEventPhaseCancelled) {
        self.scrollToOpenAccumDelta = 0.0;
        self.scrollToOpenTriggered = NO;
        [self.twoFingerSafetyTimer invalidate];
        self.twoFingerSafetyTimer = nil;
        if (self.twoFingerTouchActive) {
            self.twoFingerTouchActive = NO;
            if (!self.isMagnificationFrozen) {
                [self reconcilePointerAtScreenPoint:NSEvent.mouseLocation];
            }
        }
    }
}

#pragma mark - External Drag and Drop (NSDraggingDestination)

- (void)setExternalDragHighlightTileInternal:(nullable DKTile *)tile {
    if (self.externalDragHighlightTile == tile) return;
    if (self.externalDragHighlightTile) {
        self.externalDragHighlightTile.layer.mergeTargetHighlighted = NO;
    }
    self.externalDragHighlightTile = tile;
    if (tile) {
        tile.layer.mergeTargetHighlighted = YES;
    }
}

- (void)setExternalDragGapOpen:(BOOL)open atIndex:(NSUInteger)index {
    if (open) {
        self.externalDragGapActive = YES;
        self.externalDragGapIndex = index;
        self.externalDragGapTarget = 1.0;
    } else {
        self.externalDragGapTarget = 0.0;
    }
    if (NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) {
        self.externalDragGapSpringPos = self.externalDragGapTarget;
        self.externalDragGapSpringVel = 0.0;
        if (!open) self.externalDragGapActive = NO;
    } else {
        [self wakeupAnimationLoop];
    }
}

- (void)clearExternalDragVisualState {
    [self setExternalDragHighlightTileInternal:nil];
    [self setExternalDragGapOpen:NO atIndex:0];
}

- (NSArray<NSURL *> *)fileURLsFromDraggingInfo:(id<NSDraggingInfo>)sender {
    NSPasteboard *pb = sender.draggingPasteboard;
    NSArray<NSURL *> *urls = [pb readObjectsForClasses:@[[NSURL class]] options:@{ NSPasteboardURLReadingFileURLsOnlyKey: @YES }];
    return urls ?: @[];
}

- (nullable NSURL *)webURLFromDraggingInfo:(id<NSDraggingInfo>)sender outTitle:(NSString * _Nullable * _Nullable)outTitle {
    if (outTitle) *outTitle = nil;
    NSPasteboard *pb = sender.draggingPasteboard;
    NSArray<NSURL *> *urls = [pb readObjectsForClasses:@[[NSURL class]] options:nil];
    for (NSURL *u in urls) {
        if (!u.isFileURL) {
            NSString *scheme = u.scheme.lowercaseString;
            if ([scheme isEqualToString:@"http"] || [scheme isEqualToString:@"https"]) {
                if (outTitle) {
                    NSString *t = [pb stringForType:@"public.url-name"];
                    if (t.length == 0) t = [pb stringForType:NSPasteboardTypeString];
                    if ([t isEqualToString:u.absoluteString]) t = nil;
                    *outTitle = t;
                }
                return u;
            }
        }
    }
    return nil;
}

- (NSUInteger)externalPinIndexForLocalPoint:(NSPoint)localPt inAppsSection:(BOOL)inApps {
    NSArray<DKTile *> *tiles = self.model.allTiles;
    DKOrientation orient = self.model.preferences.orientation;
    NSRange range = inApps ? [self.model appsSectionRange] : [self.model othersSectionRange];
    NSUInteger minIdx = range.location;
    NSUInteger maxIdx = range.location + range.length;
    if (maxIdx > tiles.count) maxIdx = tiles.count;
    if (minIdx > maxIdx) minIdx = maxIdx;

    NSUInteger insertIdx = maxIdx;
    for (NSUInteger i = minIdx; i < maxIdx; ++i) {
        NSRect f = tiles[i].currentFrame;
        if (NSIsEmptyRect(f)) continue;
        if (orient == DKOrientationBottom) {
            if (NSMidX(f) > localPt.x) {
                insertIdx = i;
                break;
            }
        } else {
            // Vertical docks lay out index 0 at the TOP (highest AppKit Y) downward
            if (NSMidY(f) < localPt.y) {
                insertIdx = i;
                break;
            }
        }
    }
    return insertIdx;
}

- (nullable DKTile *)dropTargetTileForFileURLs:(NSArray<NSURL *> *)urls
                                  atLocalPoint:(NSPoint)localPt
                                 allAppBundles:(BOOL)allApps
                                    allVolumes:(BOOL)allVolumes {
    DKTile *hit = [self tileAtLocalPoint:localPt];
    if (!hit || !hit.acceptsFileDrop) return nil;

    if (hit.kind == DKTileKindTrash) {
        return hit;
    }

    // Dragging an .app bundle over the Dock should ALWAYS pin into the Apps section (never open an app with another app!)
    if (allApps) {
        return nil;
    }

    // Only accept file drop onto a Folder or App when hovering its inner pocket (outer edges part to pin!)
    NSRect f = hit.currentFrame;
    NSRect dropPocket = NSInsetRect(f, f.size.width * 0.18, f.size.height * 0.14);
    if (!NSPointInRect(localPt, dropPocket)) {
        return nil;
    }

    if (hit.kind == DKTileKindFolder) {
        return allVolumes ? nil : hit;
    }

    if (hit.kind == DKTileKindApplication || hit.kind == DKTileKindRecentApp) {
        // Exact Dock.app behavior: accept if app supports file UTType OR user holds Cmd+Option to force-open!
        NSEventModifierFlags mods = NSEvent.modifierFlags;
        BOOL forceOpen = ((mods & (NSEventModifierFlagCommand | NSEventModifierFlagOption)) ==
                          (NSEventModifierFlagCommand | NSEventModifierFlagOption));
        if (forceOpen) return hit;

        NSURL *appURL = (hit.path.length > 0)
            ? [NSURL fileURLWithPath:hit.path]
            : (hit.bundleIdentifier.length > 0 ? [NSWorkspace.sharedWorkspace URLForApplicationWithBundleIdentifier:hit.bundleIdentifier] : nil);
        if (appURL && [DKActions applicationAtURL:appURL canOpenFileURLs:urls]) {
            return hit;
        }
    }
    return nil;
}

- (NSDragOperation)dockViewDraggingUpdated:(id<NSDraggingInfo>)sender {
    NSPoint localPt = sender.draggingLocation;
    NSPoint screenPt = [self.dockWindow convertPointToScreen:localPt];
    if ([self effectiveAutoHideEnabled] && !self.autoHideRevealed) {
        [self startAutoShow];
    }
    [self dockViewMouseMovedAtScreenPoint:screenPt];

    NSArray<NSURL *> *urls = [self fileURLsFromDraggingInfo:sender];
    NSString *webTitle = nil;
    NSURL *webURL = (urls.count == 0) ? [self webURLFromDraggingInfo:sender outTitle:&webTitle] : nil;

    if (urls.count == 0 && !webURL) {
        [self cancelSpringLoading];
        [self clearExternalDragVisualState];
        [self setTrashShowingEjectState:NO];
        return NSDragOperationNone;
    }

    // Web URL drag -> live gap preview in Others section (creates DKTileKindURL)
    if (webURL) {
        [self cancelSpringLoading];
        [self setTrashShowingEjectState:NO];
        [self setExternalDragHighlightTileInternal:nil];
        NSUInteger gapIdx = [self externalPinIndexForLocalPoint:localPt inAppsSection:NO];
        [self setExternalDragGapOpen:YES atIndex:gapIdx];
        [self relayoutImmediate];
        return NSDragOperationCopy;
    }

    [self.dropShelfController notifyExternalFileDragNearDock];

    BOOL allVolumes = YES;
    BOOL allApps = YES;
    for (NSURL *u in urls) {
        if (![DKActions isRemovableVolumeURL:u]) allVolumes = NO;
        if (![u.pathExtension.lowercaseString isEqualToString:@"app"]) allApps = NO;
    }
    [self setTrashShowingEjectState:allVolumes];

    DKTile *dropTarget = [self dropTargetTileForFileURLs:urls
                                            atLocalPoint:localPt
                                           allAppBundles:allApps
                                              allVolumes:allVolumes];
    [self updateSpringLoadingForTile:dropTarget atScreenPoint:screenPt];

    // Check live Spacebar press during drag (Dock.app 0x10006d280 CGSInputModifierKeyState)
    if (dropTarget && self.springTargetTile == dropTarget && CGEventSourceKeyState(kCGEventSourceStateCombinedSessionState, 49)) {
        [self triggerSpringActionImmediately];
    }

    if (dropTarget) {
        [self setExternalDragGapOpen:NO atIndex:0];
        [self setExternalDragHighlightTileInternal:dropTarget];
        [self relayoutImmediate];
        if (dropTarget.kind == DKTileKindTrash && allVolumes) {
            return NSDragOperationMove;
        }
        return (dropTarget.kind == DKTileKindTrash || dropTarget.kind == DKTileKindFolder) ? NSDragOperationMove : NSDragOperationCopy;
    }

    // Pin mode: open live insertion gap in Apps section (for .app) or Others section (for files/folders)
    [self setExternalDragHighlightTileInternal:nil];
    NSUInteger gapIdx = [self externalPinIndexForLocalPoint:localPt inAppsSection:allApps];
    [self setExternalDragGapOpen:YES atIndex:gapIdx];
    [self relayoutImmediate];
    return NSDragOperationCopy;
}

- (void)dockViewDraggingExited:(id<NSDraggingInfo>)sender {
    (void)sender;
    [self cancelSpringLoading];
    self.springCompletedTile = nil;
    [self clearExternalDragVisualState];
    [self setTrashShowingEjectState:NO];
    [self dockViewMouseExited];
}

- (BOOL)dockViewPerformDragOperation:(id<NSDraggingInfo>)sender {
    [self cancelSpringLoading];
    self.springCompletedTile = nil;
    NSPoint localPt = sender.draggingLocation;
    NSUInteger plannedGapIdx = self.externalDragGapActive ? self.externalDragGapIndex : NSNotFound;

    NSArray<NSURL *> *urls = [self fileURLsFromDraggingInfo:sender];
    NSString *webTitle = nil;
    NSURL *webURL = (urls.count == 0) ? [self webURLFromDraggingInfo:sender outTitle:&webTitle] : nil;

    [self clearExternalDragVisualState];
    [self setTrashShowingEjectState:NO];

    if (webURL) {
        NSUInteger insertIdx = (plannedGapIdx != NSNotFound)
            ? plannedGapIdx
            : [self externalPinIndexForLocalPoint:localPt inAppsSection:NO];
        DKTile *added = [self.model addWebURL:webURL title:webTitle atOverallIndex:insertIdx];
        [self dockViewMouseExited];
        return added != nil;
    }

    if (urls.count == 0) {
        return NO;
    }

    BOOL allVolumes = YES;
    BOOL allApps = YES;
    for (NSURL *u in urls) {
        if (![DKActions isRemovableVolumeURL:u]) allVolumes = NO;
        if (![u.pathExtension.lowercaseString isEqualToString:@"app"]) allApps = NO;
    }

    DKTile *dropTarget = [self dropTargetTileForFileURLs:urls
                                            atLocalPoint:localPt
                                           allAppBundles:allApps
                                              allVolumes:allVolumes];
    if (dropTarget) {
        BOOL handled = [self.actions handleFileDrop:urls ontoTile:dropTarget confirmTrash:YES];
        [self dockViewMouseExited];
        return handled;
    }

    // Pin dropped URLs into Dock at exact gap slot
    NSUInteger insertIdx = (plannedGapIdx != NSNotFound)
        ? plannedGapIdx
        : [self externalPinIndexForLocalPoint:localPt inAppsSection:allApps];
    BOOL anyAdded = NO;
    for (NSURL *u in urls) {
        if ([self.model addFileURL:u atOverallIndex:insertIdx]) {
            anyAdded = YES;
            insertIdx++;
        }
    }
    [self dockViewMouseExited];
    return anyAdded;
}

#pragma mark - DKDockModelDelegate & DKActionsDelegate

- (void)dockModelDidChangeTiles:(DKDockModel *)model animate:(BOOL)animate {
    (void)model;
    [self syncTileSublayers];
    [self syncFolderProgressSubscribers];
    [self applyLiveBadgesAndLayout:NO];
    [self applyLiveProgressAndLayout:NO];
    [self applyLiveAttention];
    [self applyLiveUnresponsive];
    if (animate) {
        [self wakeupAnimationLoop];
    }
    [self relayoutImmediate];
}

- (void)dockModel:(DKDockModel *)model tileDidStartLaunching:(DKTile *)tile {
    (void)model;
    if (self.model.preferences.launchAnimation) {
        [tile startLaunchBounceAtMs:CACurrentMediaTime() * 1000.0];
        [self wakeupAnimationLoop];
    }
}

- (void)dockModel:(DKDockModel *)model tileDidFinishLaunching:(DKTile *)tile {
    (void)model;
    [tile requestStopBounceAtMs:CACurrentMediaTime() * 1000.0];
    [self wakeupAnimationLoop];
}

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
                                        outCalScale:(float *)outCalScale {
    [self computeResponsivePillScalesForScreenPrimary:screenPrimary
                                      desiredTileSize:desiredTileSize
                                        baseTileUnits:baseTileUnits
                                          orientation:orientation
                                    includeMiniPlayer:includeMiniPlayer
                                  includeMessagesPill:includeMessagesPill
                                       msgAvatarCount:msgAvatarCount
                                  includeCalendarPill:includeCalendarPill
                               calendarPillStandalone:calendarPillStandalone
                                   includeWeatherPill:NO
                                weatherPillStandalone:NO
                                           outMPScale:outMPScale
                                          outMsgScale:outMsgScale
                                          outCalScale:outCalScale
                                      outWeatherScale:NULL];
}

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
                                    outWeatherScale:(float * _Nullable)outWeatherScale {
    [self computeResponsivePillScalesForScreenPrimary:screenPrimary
                                      desiredTileSize:desiredTileSize
                                        baseTileUnits:baseTileUnits
                                          orientation:orientation
                                    includeMiniPlayer:includeMiniPlayer
                                  includeMessagesPill:includeMessagesPill
                                       msgAvatarCount:msgAvatarCount
                                  includeCalendarPill:includeCalendarPill
                               calendarPillStandalone:calendarPillStandalone
                                   includeWeatherPill:includeWeatherPill
                                weatherPillStandalone:weatherPillStandalone
                                    preferredCalScale:0.0f
                                preferredWeatherScale:0.0f
                                           outMPScale:outMPScale
                                          outMsgScale:outMsgScale
                                          outCalScale:outCalScale
                                      outWeatherScale:outWeatherScale];
}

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
                                    outWeatherScale:(float * _Nullable)outWeatherScale {
    float mpScale = (orientation == DKOrientationBottom) ? DK_MINI_PLAYER_SCALE_H : DK_MINI_PLAYER_SCALE_V;
    float msgScale = (float)MIN((NSUInteger)3, MAX((NSUInteger)1, msgAvatarCount)) * 0.96f + 0.28f;
    float defaultCalScale = (orientation == DKOrientationBottom)
        ? (calendarPillStandalone ? (DK_CALENDAR_PILL_SCALE_H + 0.95f) : DK_CALENDAR_PILL_SCALE_H)
        : DK_CALENDAR_PILL_SCALE_V;
    float defaultWeatherScale = (orientation == DKOrientationBottom)
        ? (weatherPillStandalone ? (DK_WEATHER_PILL_SCALE_H + 0.95f) : DK_WEATHER_PILL_SCALE_H)
        : DK_WEATHER_PILL_SCALE_V;
    float calScale = (orientation == DKOrientationBottom && preferredCalScale > 0.1f) ? preferredCalScale : defaultCalScale;
    float weatherScale = (orientation == DKOrientationBottom && preferredWeatherScale > 0.1f) ? preferredWeatherScale : defaultWeatherScale;

    // Smooth continuous compression when multiple inline pills compete with many pinned apps on
    // compact displays (13"/14" MacBook), preserving comfortable app tile size instead of crushing icons.
    if (orientation == DKOrientationBottom && screenPrimary > 320.0) {
        float naturalPillUnits = (includeMiniPlayer ? mpScale : 0.0f) +
                                 (includeMessagesPill ? msgScale : 0.0f) +
                                 (includeCalendarPill ? calScale : 0.0f) +
                                 (includeWeatherPill ? weatherScale : 0.0f);
        if (naturalPillUnits > 0.1f) {
            float comfortableTilePx = fmaxf(38.0f, desiredTileSize * 0.78f);
            float availUnits = ((float)screenPrimary - 40.0f) / comfortableTilePx;
            float totalUnits = baseTileUnits + naturalPillUnits;
            if (totalUnits > availUnits) {
                float excess = totalUnits - availUnits;
                float t = fminf(1.0f, fmaxf(0.0f, excess / 4.5f));
                if (includeMiniPlayer) {
                    mpScale = DK_MINI_PLAYER_SCALE_H - (DK_MINI_PLAYER_SCALE_H - 2.38f) * t;
                }
                if (includeCalendarPill) {
                    float minCal = (preferredCalScale > 0.1f)
                        ? fminf(calScale, calendarPillStandalone ? 2.75f : 1.90f)
                        : (calendarPillStandalone ? 2.40f : 1.58f);
                    calScale = calScale - (calScale - minCal) * t;
                }
                if (includeWeatherPill) {
                    float minW = (preferredWeatherScale > 0.1f)
                        ? fminf(weatherScale, weatherPillStandalone ? 2.85f : 1.95f)
                        : (weatherPillStandalone ? 2.40f : 1.58f);
                    weatherScale = weatherScale - (weatherScale - minW) * t;
                }
                if (includeMessagesPill && msgAvatarCount >= 2 && t > 0.50f) {
                    float mt = (t - 0.50f) * 2.0f;
                    float tightened = 0.96f - 0.12f * mt;
                    msgScale = (float)MIN((NSUInteger)3, msgAvatarCount) * tightened + 0.24f;
                }
            }
        }
    }

    if (outMPScale) *outMPScale = mpScale;
    if (outMsgScale) *outMsgScale = msgScale;
    if (outCalScale) *outCalScale = calScale;
    if (outWeatherScale) *outWeatherScale = weatherScale;
}

- (void)dockModelDidUpdateIcons:(DKDockModel *)model {
    (void)model;
    [self relayoutImmediate];
}

- (void)dockModel:(DKDockModel *)model folderTileDidReceiveNewFiles:(DKTile *)tile {
    (void)model;
    (void)tile;
    [self wakeupAnimationLoop];
}

- (void)actions:(DKActions *)actions didRequestBounceForTile:(DKTile *)tile {
    (void)actions;
    [tile startLaunchBounceAtMs:CACurrentMediaTime() * 1000.0];
    [self wakeupAnimationLoop];
}

- (void)actions:(DKActions *)actions didRequestStopBounceForTile:(DKTile *)tile {
    (void)actions;
    [self.systemObserver acknowledgeAttentionForPID:tile.processPID bundleIdentifier:tile.bundleIdentifier];
    [tile requestStopBounceAtMs:CACurrentMediaTime() * 1000.0];
    [self wakeupAnimationLoop];
}

#pragma mark - DKSystemObserverDelegate (Live Badges & Background Modal Attention Bounce)

- (nullable NSString *)resolvedBadgeForBundleID:(nullable NSString *)bundleID
                                          label:(nullable NSString *)label {
    NSString *badge = nil;
    if (bundleID.length > 0) {
        badge = self.liveBadgesByBundleID[bundleID];
    }
    if (badge.length == 0 && label.length > 0) {
        badge = self.liveBadgesByTitle[label];
    }
    // Direct resilient fallback for Messages via chat.db unread threads when Messages is not on stock Dock
    if (badge.length == 0 && [bundleID isEqualToString:@"com.apple.MobileSMS"]) {
        NSUInteger unreadSum = 0;
        for (DKUnreadMessageThread *th in self.messagesMonitor.unreadThreads) {
            unreadSum += MAX((NSUInteger)1, (NSUInteger)th.unreadCount);
        }
        if (unreadSum > 0) {
            badge = (unreadSum > 99) ? @"99+" : [NSString stringWithFormat:@"%lu", (unsigned long)unreadSum];
        }
    }
    return (badge.length > 0) ? badge : nil;
}

- (void)applyLiveBadgesAndLayout:(BOOL)shouldLayout {
    BOOL changed = NO;
    for (DKTile *t in self.model.allTiles) {
        NSString *badge = nil;
        if (t.kind == DKTileKindApplication || t.kind == DKTileKindRecentApp) {
            badge = [self resolvedBadgeForBundleID:t.bundleIdentifier label:t.label];
            // When the inline Messages unread avatars pill is active, each circular avatar carries
            // its own crisp red unread dot so suppress the redundant corner badge on the Messages icon.
            if ([t.bundleIdentifier isEqualToString:@"com.apple.MobileSMS"] &&
                self.model.preferences.showMessagesPill &&
                self.messagesPillTarget > 0.5) {
                badge = nil;
            }
        } else if (t.kind == DKTileKindAppGroup) {
            // iOS-style App Group badge aggregation: sum unread counts across all apps inside the group
            NSInteger numericSum = 0;
            BOOL sawNonNumeric = NO;
            for (DKTileRecord *member in t.groupItems) {
                NSString *mb = [self resolvedBadgeForBundleID:member.bundleIdentifier label:member.label];
                if (mb.length == 0) continue;
                NSInteger parsed = mb.integerValue;
                if (parsed > 0) {
                    numericSum += parsed;
                } else {
                    sawNonNumeric = YES;
                }
            }
            if (numericSum > 99) {
                badge = @"99+";
            } else if (numericSum > 0) {
                badge = [NSString stringWithFormat:@"%ld", (long)numericSum];
            } else if (sawNonNumeric) {
                badge = @"•";
            }
        } else {
            continue;
        }
        BOOL same = (badge == nil && t.statusLabel == nil) ||
                    (badge != nil && [badge isEqualToString:t.statusLabel]);
        if (!same) {
            t.statusLabel = badge;
            changed = YES;
        }
    }
    if (self.appGroupController.isExpanded) {
        [self.appGroupController refreshDisplayedBadges];
    }
    if (changed && shouldLayout) {
        [self relayoutImmediate];
    }
}

- (void)applyLiveAttention {
    double nowMs = CACurrentMediaTime() * 1000.0;
    BOOL shouldWake = NO;
    for (DKTile *t in self.model.allTiles) {
        if (t.kind != DKTileKindApplication) continue;
        BOOL needsAttention = t.running && !t.activeFrontmost &&
            ((t.processPID > 0 && [self.liveAttentionPIDs containsObject:@(t.processPID)]) ||
             (t.bundleIdentifier.length > 0 && [self.liveAttentionBundleIDs containsObject:t.bundleIdentifier]));
        if (needsAttention) {
            if (t.bounceMode != DKBounceModeCritical) {
                [t startAttentionBounceCritical:YES atMs:nowMs];
                shouldWake = YES;
            }
        } else if (t.bounceMode == DKBounceModeCritical || t.bounceMode == DKBounceModeInformational) {
            [t requestStopBounceAtMs:nowMs];
            shouldWake = YES;
        }
    }
    if (shouldWake) {
        [self wakeupAnimationLoop];
    }
}

- (void)stopAllFolderProgressSubscribers {
    for (DKFolderProgressTracker *tracker in self.folderProgressTrackers.allValues) {
        [tracker stop];
    }
    [self.folderProgressTrackers removeAllObjects];
    [self.folderProgressByPath removeAllObjects];
}

- (void)syncFolderProgressSubscribers {
    if (!self.model.observeSystem) {
        [self stopAllFolderProgressSubscribers];
        return;
    }
    NSMutableSet<NSString *> *wantedPaths = [NSMutableSet set];
    for (DKTile *t in self.model.allTiles) {
        if (t.kind != DKTileKindFolder || t.path.length == 0) continue;
        NSString *stdPath = [[t.path stringByStandardizingPath] stringByResolvingSymlinksInPath];
        if (stdPath.length > 0) [wantedPaths addObject:stdPath];
    }
    for (NSString *existingPath in [self.folderProgressTrackers.allKeys copy]) {
        if (![wantedPaths containsObject:existingPath]) {
            DKFolderProgressTracker *tracker = self.folderProgressTrackers[existingPath];
            [tracker stop];
            [self.folderProgressTrackers removeObjectForKey:existingPath];
            [self.folderProgressByPath removeObjectForKey:existingPath];
        }
    }
    __weak typeof(self) weakSelf = self;
    for (NSString *path in wantedPaths) {
        if (self.folderProgressTrackers[path]) continue;
        DKFolderProgressTracker *tracker = [[DKFolderProgressTracker alloc] initWithFolderPath:path onChange:^(NSString *p, float prog) {
            __strong typeof(weakSelf) s = weakSelf;
            if (!s) return;
            if (prog >= 0.0f && prog < 1.0f) {
                s.folderProgressByPath[p] = @(prog);
            } else {
                [s.folderProgressByPath removeObjectForKey:p];
            }
            [s applyLiveProgressAndLayout:YES];
        }];
        self.folderProgressTrackers[path] = tracker;
    }
}

- (void)applyLiveProgressAndLayout:(BOOL)shouldLayout {
    BOOL changed = NO;
    for (DKTile *t in self.model.allTiles) {
        if (t.kind != DKTileKindApplication &&
            t.kind != DKTileKindRecentApp &&
            t.kind != DKTileKindFolder &&
            t.kind != DKTileKindAppGroup) {
            continue;
        }
        NSNumber *progNum = nil;
        if (t.kind == DKTileKindFolder) {
            if (t.path.length > 0) {
                NSString *stdPath = [[t.path stringByStandardizingPath] stringByResolvingSymlinksInPath];
                progNum = self.folderProgressByPath[stdPath];
            }
            if (!progNum && t.label.length > 0) {
                progNum = self.liveProgressByTitle[t.label];
            }
        } else if (t.kind == DKTileKindAppGroup) {
            double sum = 0.0;
            NSUInteger activeCount = 0;
            for (DKTileRecord *member in t.groupItems) {
                NSNumber *mp = (member.bundleIdentifier.length > 0) ? self.liveProgressByBundleID[member.bundleIdentifier] : nil;
                if (!mp && member.label.length > 0) mp = self.liveProgressByTitle[member.label];
                if (mp) {
                    float v = mp.floatValue;
                    if (!isnan(v) && !isinf(v) && v >= 0.0f && v < 1.0f) {
                        sum += (double)v;
                        activeCount++;
                    }
                }
            }
            if (activeCount > 0) {
                progNum = @(sum / (double)activeCount);
            }
        } else {
            if (t.bundleIdentifier.length > 0) {
                progNum = self.liveProgressByBundleID[t.bundleIdentifier];
            }
            if (!progNum && t.label.length > 0) {
                progNum = self.liveProgressByTitle[t.label];
            }
        }
        float next = -2.0f;
        if (progNum) {
            float v = progNum.floatValue;
            if (!isnan(v) && !isinf(v) && v >= 0.0f && v < 1.0f) {
                next = v;
            }
        }
        BOOL curHidden = (t.progress < 0.0f || t.progress >= 1.0f);
        BOOL nextHidden = (next < 0.0f || next >= 1.0f);
        if (curHidden != nextHidden || (!nextHidden && fabsf(t.progress - next) > 0.002f)) {
            t.progress = next;
            changed = YES;
        }
    }
    if (changed && shouldLayout) {
        [self relayoutImmediate];
    }
}

- (void)systemObserver:(DKSystemObserver *)observer
    didUpdateProgressByBundleID:(NSDictionary<NSString *, NSNumber *> *)progressByBundleID
                        byTitle:(NSDictionary<NSString *, NSNumber *> *)progressByTitle {
    (void)observer;
    self.liveProgressByBundleID = progressByBundleID ?: @{};
    self.liveProgressByTitle = progressByTitle ?: @{};
    [self applyLiveProgressAndLayout:YES];
}

- (void)systemObserver:(DKSystemObserver *)observer
    didUpdateBadgesByBundleID:(NSDictionary<NSString *, NSString *> *)badgesByBundleID
                      byTitle:(NSDictionary<NSString *, NSString *> *)badgesByTitle {
    (void)observer;
    self.liveBadgesByBundleID = badgesByBundleID ?: @{};
    self.liveBadgesByTitle = badgesByTitle ?: @{};
    [self applyLiveBadgesAndLayout:YES];
}

- (void)applyLiveUnresponsive {
    for (DKTile *t in self.model.allTiles) {
        if (t.kind != DKTileKindApplication) continue;
        BOOL unresp = t.running &&
            ((t.processPID > 0 && [self.liveUnresponsivePIDs containsObject:@(t.processPID)]) ||
             (t.bundleIdentifier.length > 0 && [self.liveUnresponsiveBundleIDs containsObject:t.bundleIdentifier]));
        t.notResponding = unresp;
        if (!t.running) {
            t.alreadyForceQuit = NO;
        }
    }
}

- (void)systemObserver:(DKSystemObserver *)observer
    didUpdateAttentionBundleIDs:(NSSet<NSString *> *)attentionBundleIDs
                 attentionPIDs:(NSSet<NSNumber *> *)attentionPIDs {
    (void)observer;
    self.liveAttentionBundleIDs = attentionBundleIDs ?: [NSSet set];
    self.liveAttentionPIDs = attentionPIDs ?: [NSSet set];
    [self applyLiveAttention];
}

- (void)systemObserver:(DKSystemObserver *)observer
    didUpdateUnresponsivePIDs:(NSSet<NSNumber *> *)unresponsivePIDs
            bundleIdentifiers:(NSSet<NSString *> *)unresponsiveBundleIDs {
    (void)observer;
    self.liveUnresponsivePIDs = unresponsivePIDs ?: [NSSet set];
    self.liveUnresponsiveBundleIDs = unresponsiveBundleIDs ?: [NSSet set];
    [self applyLiveUnresponsive];
}

- (void)actions:(DKActions *)actions didRequestReloadMenuWithHiddenActionsForTile:(DKTile *)tile {
    (void)actions;
    if (!tile) return;
    NSPoint localPt = NSMakePoint(NSMidX(tile.currentFrame), NSMidY(tile.currentFrame));
    NSPoint screenPt = [self.dockWindow convertPointToScreen:localPt];
    [self presentContextMenuForTile:tile
                       inMiniPlayer:NO
                      atScreenPoint:screenPt
                           localPt:localPt
                      fallbackEvent:nil
         includeHiddenNativeActions:YES];
}

- (void)actions:(DKActions *)actions didRequestShowFolderStack:(DKTile *)tile {
    (void)actions;
    [self cancelHoverOverlayTimers];
    [self.windowPreviewController dismissAnimated:NO];
    [self.appGroupController dismissAnimated:NO];
    self.appGroupOpenFreeze = NO;
    [self.labelWindow hideTooltip];
    NSScreen *screen = [self targetScreen];
    if (!screen) return;
    NSRect winFrame = self.dockWindow.frame;
    NSRect screenTile = NSOffsetRect(tile.currentFrame, winFrame.origin.x, winFrame.origin.y);
    [self.stackController toggleStackForTile:tile
                            anchorScreenRect:screenTile
                                 orientation:self.model.preferences.orientation
                                      screen:screen];
    if (self.stackController.isExpanded) {
        self.stackOpenFreeze = YES;
        [self freezeFisheyeInPlaceAtScreenPoint:NSMakePoint(NSMidX(screenTile), NSMidY(screenTile))];
        [self relayoutImmediate];
    } else {
        self.stackOpenFreeze = NO;
        [self reconcilePointerAtScreenPoint:NSEvent.mouseLocation];
    }
}

- (void)actions:(DKActions *)actions didRequestShowAppGroup:(DKTile *)tile {
    (void)actions;
    if (!tile || tile.kind != DKTileKindAppGroup) return;
    [self cancelHoverOverlayTimers];
    [self.windowPreviewController dismissAnimated:NO];
    [self.stackController dismissAnimated:NO];
    self.stackOpenFreeze = NO;
    [self.labelWindow hideTooltip];
    NSScreen *screen = [self targetScreen];
    if (!screen) return;
    NSRect winFrame = self.dockWindow.frame;
    NSRect screenTile = NSOffsetRect(tile.currentFrame, winFrame.origin.x, winFrame.origin.y);
    [self.appGroupController toggleGroupTile:tile
                            anchorScreenRect:screenTile
                                 orientation:self.model.preferences.orientation
                                      screen:screen
                                defaultStyle:self.model.preferences.appGroupStyle];
    if (self.appGroupController.isExpanded) {
        self.appGroupOpenFreeze = YES;
        [self freezeFisheyeInPlaceAtScreenPoint:NSMakePoint(NSMidX(screenTile), NSMidY(screenTile))];
        [self relayoutImmediate];
    } else {
        self.appGroupOpenFreeze = NO;
        [self reconcilePointerAtScreenPoint:NSEvent.mouseLocation];
    }
}

- (void)actions:(DKActions *)actions didRequestMinimizeWindowForTile:(DKTile *)tile {
    (void)actions;
    if (!tile) return;
    pid_t pid = tile.processPID;
    if (pid <= 0 && tile.bundleIdentifier.length > 0) {
        NSRunningApplication *a = [NSRunningApplication runningApplicationsWithBundleIdentifier:tile.bundleIdentifier].firstObject;
        pid = a.processIdentifier;
    }
    if (pid <= 0) return;
    NSEventModifierFlags flags = NSEvent.modifierFlags;
    [self.windowMinimizeManager minimizeFrontWindowForPID:pid
                                                shiftHeld:(flags & NSEventModifierFlagShift) != 0
                                              controlHeld:(flags & NSEventModifierFlagControl) != 0
                                               optionHeld:(flags & NSEventModifierFlagOption) != 0
                                              commandHeld:(flags & NSEventModifierFlagCommand) != 0];
}

- (BOOL)actions:(DKActions *)actions didRequestRestoreWindowID:(CGWindowID)windowID forPID:(pid_t)pid {
    (void)actions;
    if (windowID == kCGNullWindowID) return NO;
    DKMinimizedWindowEntry *entry = [self.windowMinimizeManager entryForWindowID:windowID];
    if (!entry) return NO;
    if (pid > 0 && entry.ownerPID > 0 && entry.ownerPID != pid) return NO;
    return [self.windowMinimizeManager restoreMinimizedWindowWithID:windowID
                                                          shiftHeld:NO
                                                        controlHeld:NO];
}

- (NSArray<NSDictionary *> *)actions:(DKActions *)actions minimizedWindowSummariesForPID:(pid_t)pid {
    (void)actions;
    if (pid <= 0) return @[];
    NSArray<DKMinimizedWindowEntry *> *entries = [self.windowMinimizeManager entriesForPID:pid];
    if (entries.count == 0) return @[];
    NSMutableArray<NSDictionary *> *out = [NSMutableArray arrayWithCapacity:entries.count];
    for (DKMinimizedWindowEntry *e in entries) {
        NSString *title = e.windowTitle.length > 0 ? e.windowTitle : (e.appName.length > 0 ? e.appName : @"Window");
        [out addObject:@{
            @"title": title,
            @"wid": @(e.windowID),
            @"minimized": @YES,
        }];
    }
    return out;
}

- (BOOL)actions:(DKActions *)actions didRequestRestoreMinimizedWindowForTile:(DKTile *)tile modifierFlags:(NSEventModifierFlags)flags {
    (void)actions;
    if (!tile || tile.kind != DKTileKindMinimizedWindow || tile.windowID == 0) return NO;
    return [self.windowMinimizeManager restoreMinimizedWindowWithID:(CGWindowID)tile.windowID
                                                          shiftHeld:(flags & NSEventModifierFlagShift) != 0
                                                        controlHeld:(flags & NSEventModifierFlagControl) != 0];
}

- (BOOL)actions:(DKActions *)actions didRequestRestoreHiddenAppForTile:(DKTile *)tile modifierFlags:(NSEventModifierFlags)flags {
    (void)actions;
    if (!tile) return NO;
    pid_t pid = tile.processPID;
    if (pid <= 0 && tile.bundleIdentifier.length > 0) {
        NSRunningApplication *a = [NSRunningApplication runningApplicationsWithBundleIdentifier:tile.bundleIdentifier].firstObject;
        pid = a.processIdentifier;
    }
    if (pid <= 0) return NO;
    NSArray<DKMinimizedWindowEntry *> *entries = [self.windowMinimizeManager entriesForPID:pid];
    if (entries.count == 0) return NO;
    BOOL shiftHeld = (flags & NSEventModifierFlagShift) != 0;
    BOOL ctrlHeld = (flags & NSEventModifierFlagControl) != 0;
    if (self.model.preferences.minimizeToApplication) {
        return [self.windowMinimizeManager restoreAllMinimizedWindowsForPID:pid
                                                                  shiftHeld:shiftHeld
                                                                controlHeld:ctrlHeld];
    }
    for (DKMinimizedWindowEntry *e in entries) {
        if (e.hiddenByAppHide) {
            return [self.windowMinimizeManager restoreAllMinimizedWindowsForPID:pid
                                                                      shiftHeld:shiftHeld
                                                                    controlHeld:ctrlHeld];
        }
    }
    // If ALL windows of a multi-window app are currently minimized/parked in Cove,
    // clicking the app's main Dock icon restores the most recently minimized window via Reverse Genie!
    if (![self.windowMinimizeManager hasVisibleUnminimizedWindowForPID:pid]) {
        DKMinimizedWindowEntry *lastEntry = entries.lastObject;
        if (lastEntry) {
            return [self.windowMinimizeManager restoreMinimizedWindowWithID:lastEntry.windowID
                                                                  shiftHeld:shiftHeld
                                                                controlHeld:ctrlHeld];
        }
    }
    return NO;
}

#pragma mark - DKWindowMinimizeManagerDelegate (1:1 Genie Minimize / Unminimize Tiles)

- (void)windowMinimizeManager:(DKWindowMinimizeManager *)manager
     didChangeHiddenByMinimize:(BOOL)hiddenByMinimize
                        forPID:(pid_t)pid {
    (void)manager;
    [self.model setPID:pid hiddenByMinimize:hiddenByMinimize];
}

- (void)windowMinimizeManager:(DKWindowMinimizeManager *)manager
    didUpdateAnimationProgress:(float)progress
                   forWindowID:(CGWindowID)windowID {
    (void)manager;
    if (self.model.preferences.minimizeToApplication) return;
    DKTile *tile = [self.model minimizedWindowTileForWindowID:windowID];
    if (!tile) return;
    float reveal = 0.0f;
    if (progress > 0.86f) {
        float f = fminf(1.0f, fmaxf(0.0f, (progress - 0.86f) / 0.12f));
        reveal = f * f * (3.0f - 2.0f * f);
    }
    tile.minimizeRevealOpacity = reveal;
}

- (void)windowMinimizeManager:(DKWindowMinimizeManager *)manager
                  didAddEntry:(DKMinimizedWindowEntry *)entry
                     animated:(BOOL)animated {
    (void)manager;
    if (!self.model.preferences.minimizeToApplication) {
        [self.model addOrUpdateMinimizedWindowTileWithWindowID:entry.windowID
                                                      ownerPID:entry.ownerPID
                                              bundleIdentifier:entry.bundleIdentifier
                                                         title:entry.windowTitle
                                                     thumbnail:entry.thumbnailImage
                                                       appIcon:entry.appIcon
                                          hiddenWhileAnimating:entry.animating
                                                      animated:animated];
    }
    if ([self effectiveAutoHideEnabled] && !self.autoHideRevealed) {
        [self startAutoShow];
    }
    [self wakeupAnimationLoop];
    [self relayoutImmediate];
}

- (void)windowMinimizeManager:(DKWindowMinimizeManager *)manager
    didRemoveEntryWithWindowID:(CGWindowID)windowID
                     animated:(BOOL)animated {
    (void)manager;
    [self.model removeMinimizedWindowTileWithWindowID:windowID animated:animated];
    [self wakeupAnimationLoop];
}

- (void)windowMinimizeManager:(DKWindowMinimizeManager *)manager
               didUpdateEntry:(DKMinimizedWindowEntry *)entry {
    (void)manager;
    [self.model setMinimizedWindowTileHidden:entry.animating forWindowID:entry.windowID];
}

- (CGRect)windowMinimizeManager:(DKWindowMinimizeManager *)manager
       targetQuartzRectForEntry:(DKMinimizedWindowEntry *)entry {
    (void)manager;
    BOOL minimizeToApp = self.model.preferences.minimizeToApplication;
    DKTile *targetTile = nil;
    if (minimizeToApp) {
        targetTile = [self.model tileForPID:entry.ownerPID] ?: [self.model tileForBundleIdentifier:entry.bundleIdentifier];
    } else {
        targetTile = [self.model minimizedWindowTileForWindowID:entry.windowID];
    }
    if (!targetTile) {
        targetTile = self.model.trashTile;
    }

    NSRect winF = self.dockWindow.frame;
    NSRect localF = targetTile.currentFrame;
    CGFloat settledSz = MAX(24.0, (CGFloat)(self.lastLayout.tileSize > 1.0f ? self.lastLayout.tileSize : self.model.preferences.tileSize));
    if (localF.size.width < settledSz * 0.85 || localF.size.height < settledSz * 0.85) {
        CGFloat cx = NSMidX(localF);
        CGFloat cy = NSMidY(localF);
        localF = NSMakeRect(cx - settledSz * 0.5, cy - settledSz * 0.5, settledSz, settledSz);
    }

    CGFloat inset = MIN((CGFloat)self.lastLayout.insets.tileInset, MIN(localF.size.width, localF.size.height) * 0.15);
    NSRect iconRect = NSInsetRect(localF, inset, inset);
    CGSize srcSz = entry.originalQuartzRect.size;
    NSRect dstLocal = iconRect;

    if (!minimizeToApp && targetTile.kind == DKTileKindMinimizedWindow) {
        // Align pixel-for-pixel with DKTile.renderMinimizedWindowIconForDarkAppearance:
        CGRect norm = [DKTile minimizedThumbnailNormalizedRectForSourceSize:srcSz];
        dstLocal = NSMakeRect(iconRect.origin.x + norm.origin.x * iconRect.size.width,
                              iconRect.origin.y + norm.origin.y * iconRect.size.height,
                              norm.size.width * iconRect.size.width,
                              norm.size.height * iconRect.size.height);
    } else if (srcSz.width > 1.0 && srcSz.height > 1.0) {
        // Aspect-fit into the app icon bounds so wide windows funnel naturally without square squish
        CGFloat aspect = srcSz.width / srcSz.height;
        CGFloat maxW = iconRect.size.width * 0.86;
        CGFloat maxH = iconRect.size.height * 0.86;
        CGFloat w = maxW;
        CGFloat h = w / aspect;
        if (h > maxH) {
            h = maxH;
            w = h * aspect;
        }
        w = MAX(w, iconRect.size.width * 0.38);
        h = MAX(h, iconRect.size.height * 0.34);
        dstLocal = NSMakeRect(NSMidX(iconRect) - w * 0.5, NSMidY(iconRect) - h * 0.5, w, h);
    }

    NSRect appKitScreenRect = NSOffsetRect(dstLocal, winF.origin.x, winF.origin.y);
    return [DKGenieOverlayController quartzRectFromAppKitRect:appKitScreenRect];
}

- (CGWindowID)windowMinimizeManagerDockWindowID:(DKWindowMinimizeManager *)manager {
    (void)manager;
    NSInteger n = self.dockWindow.windowNumber;
    return (n > 0 && self.dockWindow.isVisible) ? (CGWindowID)n : kCGNullWindowID;
}

- (CGRect)windowMinimizeManagerDockCoverRectQuartz:(DKWindowMinimizeManager *)manager {
    (void)manager;
    if (!self.dockWindow.isVisible) return CGRectZero;
    NSRect winF = self.dockWindow.frame;
    DKFloatRect ff = self.lastLayout.floorFrame;
    if (DKFloatRectWidth(ff) > 10.0f && DKFloatRectHeight(ff) > 10.0f) {
        // Cover only the visible Liquid Glass floor + shadow/magnification band instead of the
        // full 345pt transparent host window so the stage patch avoids overlapping desktop windows.
        NSRect cover = NSMakeRect(ff.x0, ff.y0, DKFloatRectWidth(ff), DKFloatRectHeight(ff));
        CGFloat pad = 28.0;
        CGFloat magExtra = (self.lastLayout.currentFish > 1.0f) ? MIN(96.0, (CGFloat)self.lastLayout.currentFish + 12.0) : 16.0;
        cover = NSInsetRect(cover, -pad, -pad);
        DKOrientation orient = self.model.preferences.orientation;
        if (orient == DKOrientationBottom) {
            cover.size.height += magExtra;
        } else if (orient == DKOrientationLeft) {
            cover.size.width += magExtra;
        } else if (orient == DKOrientationRight) {
            cover.origin.x -= magExtra;
            cover.size.width += magExtra;
        }
        cover = NSIntersectionRect(cover, winF);
        if (!NSIsEmptyRect(cover)) {
            return [DKGenieOverlayController quartzRectFromAppKitRect:cover];
        }
    }
    return [DKGenieOverlayController quartzRectFromAppKitRect:winF];
}

- (DKOrientation)windowMinimizeManagerDockOrientation:(DKWindowMinimizeManager *)manager {
    (void)manager;
    return self.model.preferences.orientation;
}

- (DKMinimizeEffect)windowMinimizeManagerEffect:(DKWindowMinimizeManager *)manager {
    (void)manager;
    return self.model.preferences.minimizeEffect;
}

- (BOOL)windowMinimizeManagerMinimizeToApp:(DKWindowMinimizeManager *)manager {
    (void)manager;
    return self.model.preferences.minimizeToApplication;
}

- (void)actionsDidChangeDockPreferences:(DKActions *)actions {
    (void)actions;
    DKPreferences *p = self.model.preferences;
    if (self.model.observeSystem && p.hideInFullscreen) {
        self.fullscreenActive = [self detectFullscreenWindowOnScreen:[self targetScreen]];
    } else {
        self.fullscreenActive = NO;
    }
    if (![self effectiveAutoHideEnabled]) {
        [self.autoHideGraceTimer invalidate];
        self.autoHideGraceTimer = nil;
        [self.autoShowDelayTimer invalidate];
        self.autoShowDelayTimer = nil;
        [self startAutoShow];
    } else {
        [self.autoShowDelayTimer invalidate];
        self.autoShowDelayTimer = nil;
        if (!self.pointerInsideDock &&
            !self.isMagnificationFrozen &&
            !self.stackController.isExpanded &&
            !self.appGroupController.isExpanded &&
            !self.windowPreviewController.isVisible &&
            !self.dropShelfController.isVisible) {
            [self startAutoHide];
        } else {
            [self scheduleAutoHideIfNeeded];
        }
    }
    if (self.model.finderTile.festiveFinderEnabled != p.festiveFinderIcon) {
        self.model.finderTile.festiveFinderEnabled = p.festiveFinderIcon;
        [self.model.finderTile refreshIconForDarkAppearance:self.model.darkAppearance trashFull:NO];
    }
    if (!p.showWindowPreviews && self.windowPreviewController.isVisible) {
        [self.windowPreviewController dismissAnimated:YES];
    }
    self.dropShelfController.enabled = p.showDropShelf;
    if (!p.showDropShelf && self.dropShelfController.isVisible && self.dropShelfController.itemCount == 0) {
        [self.dropShelfController dismissAnimated:YES];
    }
    if (!p.showMiniPlayer) {
        [self setMiniPlayerVisible:NO];
    } else if (self.nowPlayingMonitor.currentSnapshot.hasVisibleMetadata) {
        [self setMiniPlayerVisible:YES];
    }
    self.messagesMonitor.maxThreads = (NSUInteger)MAX(1, MIN(3, p.maxMessagesAvatars));
    if (!p.showMessagesPill) {
        [self setMessagesPillVisible:NO];
    } else if (self.messagesMonitor.unreadThreads.count > 0) {
        [self setMessagesPillVisible:YES];
    }
    [self syncCalendarWidgetState];
    [self syncWeatherWidgetState];
    [self applyLiveBadgesAndLayout:NO];
    [self relayoutImmediate];
}

- (void)actionsDidRequestOpenSettings:(DKActions *)actions {
    (void)actions;
    if (self.onRequestOpenSettings) {
        self.onRequestOpenSettings();
    }
}

- (void)actionsDidRequestOpenAppGroupsSettings:(DKActions *)actions {
    (void)actions;
    if (self.onRequestOpenAppGroupsSettings) {
        self.onRequestOpenAppGroupsSettings();
    } else if (self.onRequestOpenSettings) {
        self.onRequestOpenSettings();
    }
}

- (void)actionsDidRequestOpenOnboarding:(DKActions *)actions {
    (void)actions;
    if (self.onRequestOpenOnboarding) {
        self.onRequestOpenOnboarding();
    }
}

- (void)actionsDidRequestQuitApp:(DKActions *)actions {
    (void)actions;
    [self stop];
    [NSApp terminate:nil];
}

#pragma mark - Spring-Loading (Dock.app DragController + DRAGTimerInfo + SystemSpringingPreferencesMonitor)

- (void)reloadSpringingPreferences {
    CFBooleanRef enabledRef = (CFBooleanRef)CFPreferencesCopyValue(CFSTR("com.apple.springing.enabled"),
                                                                     kCFPreferencesAnyApplication,
                                                                     kCFPreferencesCurrentUser,
                                                                     kCFPreferencesAnyHost);
    BOOL enabled = YES;
    if (enabledRef) {
        if (CFGetTypeID(enabledRef) == CFBooleanGetTypeID()) {
            enabled = CFBooleanGetValue(enabledRef);
        }
        CFRelease(enabledRef);
    }

    CFPropertyListRef delayRef = CFPreferencesCopyValue(CFSTR("com.apple.springing.delay"),
                                                        kCFPreferencesAnyApplication,
                                                        kCFPreferencesCurrentUser,
                                                        kCFPreferencesAnyHost);
    double delay = 0.5;
    if (delayRef) {
        if (CFGetTypeID(delayRef) == CFNumberGetTypeID()) {
            double v = 0.5;
            if (CFNumberGetValue((CFNumberRef)delayRef, kCFNumberDoubleType, &v) && !isnan(v) && !isinf(v)) {
                delay = MAX(0.15, MIN(2.0, v));
            }
        }
        CFRelease(delayRef);
    }

    self.springingEnabled = enabled;
    self.springingDelay = delay;
}

- (void)springingPreferencesDidChange:(NSNotification *)note {
    (void)note;
    [self reloadSpringingPreferences];
}

- (BOOL)isTileSpringable:(nullable DKTile *)tile {
    if (!tile) return NO;
    return (tile.kind == DKTileKindApplication ||
            tile.kind == DKTileKindRecentApp ||
            tile.kind == DKTileKindFolder ||
            tile.kind == DKTileKindAppGroup);
}

- (void)cancelSpringLoading {
    [self.springHoverTimer invalidate];
    self.springHoverTimer = nil;
    [self.springBlinkTimer invalidate];
    self.springBlinkTimer = nil;
    if (self.springTargetTile) {
        [self.springTargetTile.layer setPressedDimmed:NO animated:NO];
    }
    self.springTargetTile = nil;
    self.springBlinkStep = 0;
}

- (void)updateSpringLoadingForTile:(nullable DKTile *)tile atScreenPoint:(NSPoint)screenPt {
    if (!self.springingEnabled || ![self isTileSpringable:tile]) {
        if (self.springTargetTile) {
            [self cancelSpringLoading];
        }
        if (tile != self.springCompletedTile) {
            self.springCompletedTile = nil;
        }
        return;
    }
    if (tile == self.springCompletedTile) {
        return;
    }
    if (tile == self.springTargetTile) {
        self.springEnteredScreenPt = screenPt;
        return;
    }

    [self cancelSpringLoading];
    self.springTargetTile = tile;
    self.springEnteredScreenPt = screenPt;
    self.springCompletedTile = nil;

    __weak typeof(self) weakSelf = self;
    NSTimeInterval delay = MAX(0.15, MIN(2.0, self.springingDelay));
    self.springHoverTimer = [NSTimer scheduledTimerWithTimeInterval:delay repeats:NO block:^(NSTimer * _Nonnull timer) {
        (void)timer;
        __strong typeof(weakSelf) s = weakSelf;
        if (!s || !s.springTargetTile) return;
        s.springHoverTimer = nil;
        [s startSpringBlinkForTile:s.springTargetTile];
    }];
}

- (void)startSpringBlinkForTile:(DKTile *)tile {
    if (!tile || tile != self.springTargetTile) return;
    [self.springBlinkTimer invalidate];
    self.springBlinkStep = 0;
    if (NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) {
        [self executeSpringActionForTile:tile];
        return;
    }
    // Exact Dock.app DRAGTimerInfo (0x10006d204 cmp w0, #0x3): 3 visual blink cycles before spring open.
    __weak typeof(self) weakSelf = self;
    __weak DKTile *weakTile = tile;
    self.springBlinkTimer = [NSTimer scheduledTimerWithTimeInterval:0.075 repeats:YES block:^(NSTimer * _Nonnull timer) {
        __strong typeof(weakSelf) s = weakSelf;
        __strong DKTile *t = weakTile;
        if (!s || !t || t != s.springTargetTile) {
            [timer invalidate];
            return;
        }
        s.springBlinkStep++;
        BOOL dim = (s.springBlinkStep % 2 == 1);
        [t.layer setPressedDimmed:dim animated:NO];
        if (s.springBlinkStep >= 6) { // 3 full on/off blinks
            [timer invalidate];
            s.springBlinkTimer = nil;
            [t.layer setPressedDimmed:NO animated:NO];
            [s executeSpringActionForTile:t];
        }
    }];
}

- (void)triggerSpringActionImmediately {
    DKTile *tile = self.springTargetTile;
    if (!tile) return;
    [self cancelSpringLoading];
    [self executeSpringActionForTile:tile];
}

- (void)executeSpringActionForTile:(DKTile *)tile {
    if (!tile) return;
    self.springCompletedTile = tile;
    self.springTargetTile = nil;

    if (tile.kind == DKTileKindFolder) {
        [self actions:self.actions didRequestShowFolderStack:tile];
        return;
    }
    if (tile.kind == DKTileKindAppGroup) {
        [self actions:self.actions didRequestShowAppGroup:tile];
        return;
    }
    if (tile.kind == DKTileKindApplication || tile.kind == DKTileKindRecentApp) {
        NSRunningApplication *app = nil;
        if (tile.processPID > 0) {
            app = [NSRunningApplication runningApplicationWithProcessIdentifier:tile.processPID];
        }
        if (!app && tile.bundleIdentifier.length > 0) {
            app = [NSRunningApplication runningApplicationsWithBundleIdentifier:tile.bundleIdentifier].firstObject;
        }
        if (app && !app.isTerminated) {
            [app unhide];
            [app activateWithOptions:NSApplicationActivateAllWindows];
        } else if (tile.path.length > 0) {
            NSWorkspaceOpenConfiguration *cfg = [NSWorkspaceOpenConfiguration configuration];
            cfg.activates = YES;
            [NSWorkspace.sharedWorkspace openApplicationAtURL:[NSURL fileURLWithPath:tile.path]
                                                configuration:cfg
                                            completionHandler:nil];
        }
    }
}

#pragma mark - Trash <-> Eject Media Icon Swap (Dock.app DOCKTrashTile + ejectmedia@2x.png)

- (void)setTrashShowingEjectState:(BOOL)showingEject {
    if (self.trashShowingEject == showingEject) return;
    self.trashShowingEject = showingEject;
    DKTile *trash = nil;
    for (DKTile *t in self.model.allTiles) {
        if (t.kind == DKTileKindTrash) {
            trash = t;
            break;
        }
    }
    if (!trash) return;
    BOOL dark = [self isDarkAppearance];
    if (showingEject) {
        trash.label = NSLocalizedString(@"Eject", nil);
        NSImage *ejectImg = [DKTrashMonitor ejectIconForDarkAppearance:dark];
        [trash.layer setIconImage:ejectImg];
    } else {
        trash.label = NSLocalizedString(@"Trash", nil);
        [trash refreshIconForDarkAppearance:dark trashFull:self.model.trashMonitor.isTrashFull];
    }
    if (self.hoveredTile == trash) {
        NSScreen *screen = [self targetScreen];
        if (screen) {
            NSRect wf = self.dockWindow.frame;
            NSRect sr = NSOffsetRect(trash.currentFrame, wf.origin.x, wf.origin.y);
            [self.labelWindow showLabel:trash.label
                         secondaryLabel:nil
                            forTileRect:sr
                            orientation:self.model.preferences.orientation
                                 screen:screen];
        }
    }
}

#pragma mark - Accessibility (AXDockItem) & Keyboard Navigation (Dock.app DockKeyFocusController)

- (NSArray<DKTile *> *)focusableTiles {
    NSMutableArray<DKTile *> *list = [NSMutableArray array];
    for (DKTile *t in self.model.allTiles) {
        if (t.kind == DKTileKindSeparator ||
            t.kind == DKTileKindRecentSeparator ||
            t.kind == DKTileKindSpacer) {
            continue;
        }
        if (t.layer.hidden) continue;
        [list addObject:t];
    }
    return list;
}

- (DKTileAccessibilityElement *)accessibilityElementForTile:(DKTile *)tile {
    NSString *key = tile.identifier.length > 0 ? tile.identifier : [NSString stringWithFormat:@"%p", tile];
    DKTileAccessibilityElement *el = self.axElementCache[key];
    if (!el || el.tile != tile) {
        el = [[DKTileAccessibilityElement alloc] initWithTile:tile controller:self];
        self.axElementCache[key] = el;
    }
    return el;
}

- (NSArray *)dockViewAccessibilityChildren {
    NSMutableArray *children = [NSMutableArray array];
    NSMutableSet<NSString *> *aliveKeys = [NSMutableSet set];
    for (DKTile *t in self.model.allTiles) {
        if (t.layer.hidden) continue;
        DKTileAccessibilityElement *el = [self accessibilityElementForTile:t];
        [children addObject:el];
        NSString *key = t.identifier.length > 0 ? t.identifier : [NSString stringWithFormat:@"%p", t];
        [aliveKeys addObject:key];
    }
    for (NSString *k in [self.axElementCache.allKeys copy]) {
        if (![aliveKeys containsObject:k]) {
            [self.axElementCache removeObjectForKey:k];
        }
    }
    return children;
}

- (nullable id)dockViewAccessibilityFocusedElement {
    if (!self.keyboardFocusActive || !self.focusedTile) return nil;
    return [self accessibilityElementForTile:self.focusedTile];
}

- (BOOL)dockViewHandleKeyDown:(NSEvent *)event {
    return [self handleKeyboardEvent:event];
}

- (void)ensureKeyboardFocusRingLayer {
    if (self.keyboardFocusRingLayer) return;
    CALayer *ring = [CALayer layer];
    ring.borderWidth = 2.0;
    ring.borderColor = [NSColor colorWithWhite:1.0 alpha:0.90].CGColor;
    ring.backgroundColor = [NSColor colorWithWhite:1.0 alpha:0.08].CGColor;
    ring.cornerCurve = kCACornerCurveContinuous;
    ring.shadowColor = NSColor.blackColor.CGColor;
    ring.shadowOpacity = 0.25f;
    ring.shadowRadius = 4.0;
    ring.shadowOffset = CGSizeZero;
    ring.hidden = YES;
    ring.zPosition = 5.0;
    [self.hostView.tilesContainerLayer addSublayer:ring];
    self.keyboardFocusRingLayer = ring;
}

- (void)updateKeyboardFocusVisual {
    if (!self.keyboardFocusActive || !self.focusedTile) {
        self.keyboardFocusRingLayer.hidden = YES;
        [self.labelWindow hideTooltip];
        return;
    }
    DKTile *t = self.focusedTile;
    [self ensureKeyboardFocusRingLayer];
    CGRect f = CGRectInset(t.currentFrame, -3.0, -3.0);
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self.keyboardFocusRingLayer.frame = f;
    self.keyboardFocusRingLayer.cornerRadius = MAX(8.0, MIN(f.size.width, f.size.height) * 0.24);
    self.keyboardFocusRingLayer.hidden = CGRectIsEmpty(t.currentFrame);
    [CATransaction commit];

    NSScreen *screen = [self targetScreen];
    if (screen && !CGRectIsEmpty(t.currentFrame)) {
        NSRect wf = self.dockWindow.frame;
        NSRect sr = NSOffsetRect(t.currentFrame, wf.origin.x, wf.origin.y);
        [self.labelWindow showLabel:t.label
                     secondaryLabel:t.secondaryLabel
                        forTileRect:sr
                        orientation:self.model.preferences.orientation
                             screen:screen];
    }
    DKTileAccessibilityElement *axEl = [self accessibilityElementForTile:t];
    NSAccessibilityPostNotification(axEl, NSAccessibilityFocusedUIElementChangedNotification);
}

- (void)focusDockWithKeyboard {
    NSArray<DKTile *> *tiles = [self focusableTiles];
    if (tiles.count == 0) return;

    self.keyboardFocusActive = YES;
    self.dontAcceptMouseEnterExit = YES;
    if ([self effectiveAutoHideEnabled] && !self.autoHideRevealed) {
        [self startAutoShow];
    }
    if (!self.focusedTile || ![tiles containsObject:self.focusedTile]) {
        self.focusedTile = tiles.firstObject;
    }
    [self.dockWindow makeFirstResponder:self.hostView];
    [self updateKeyboardFocusVisual];
}

- (void)clearKeyboardFocus {
    if (!self.keyboardFocusActive && !self.focusedTile) return;
    self.keyboardFocusActive = NO;
    self.dontAcceptMouseEnterExit = NO;
    self.focusedTile = nil;
    self.keyboardFocusRingLayer.hidden = YES;
    [self.labelWindow hideTooltip];
    if ([self effectiveAutoHideEnabled] && !self.pointerInsideDock) {
        [self scheduleAutoHideIfNeeded];
    }
}

- (BOOL)handleKeyboardEvent:(NSEvent *)event {
    if (!self.keyboardFocusActive) return NO;
    NSArray<DKTile *> *tiles = [self focusableTiles];
    if (tiles.count == 0) {
        [self clearKeyboardFocus];
        return NO;
    }
    NSUInteger idx = self.focusedTile ? [tiles indexOfObject:self.focusedTile] : NSNotFound;
    if (idx == NSNotFound) idx = 0;

    unsigned short kc = event.keyCode;
    NSEventModifierFlags mods = event.modifierFlags & NSEventModifierFlagDeviceIndependentFlagsMask;
    BOOL isBottom = (self.model.preferences.orientation == DKOrientationBottom);

    // Exact Dock.app 0x10008278c..0x100082794: Escape (0x35) or Cmd+. (0x2f + Cmd) cancels focus
    if (kc == 53 || (kc == 47 && (mods & NSEventModifierFlagCommand))) {
        [self clearKeyboardFocus];
        return YES;
    }
    // Navigation arrows matching Dock orientation
    if ((isBottom && kc == 123) || (!isBottom && kc == 126)) { // Prev (Left / Up)
        NSUInteger next = (idx == 0) ? (tiles.count - 1) : (idx - 1);
        self.focusedTile = tiles[next];
        [self updateKeyboardFocusVisual];
        return YES;
    }
    if ((isBottom && kc == 124) || (!isBottom && kc == 125)) { // Next (Right / Down)
        NSUInteger next = (idx + 1) % tiles.count;
        self.focusedTile = tiles[next];
        [self updateKeyboardFocusVisual];
        return YES;
    }
    if (kc == 115) { // Home
        self.focusedTile = tiles.firstObject;
        [self updateKeyboardFocusVisual];
        return YES;
    }
    if (kc == 119) { // End
        self.focusedTile = tiles.lastObject;
        [self updateKeyboardFocusVisual];
        return YES;
    }
    // Open context menu: Up/Down on bottom Dock, or Ctrl+Return, or Shift+F10 (109)
    if ((isBottom && (kc == 125 || kc == 126)) ||
        (kc == 36 && (mods & NSEventModifierFlagControl)) ||
        (kc == 109 && (mods & NSEventModifierFlagShift))) {
        DKTile *t = tiles[idx];
        DKTileAccessibilityElement *axEl = [self accessibilityElementForTile:t];
        [self clearKeyboardFocus];
        [axEl accessibilityPerformShowMenu];
        return YES;
    }
    // Exact Dock.app 0x1000827d8: Space (0x31) / Return (36) / Enter (76) triggers primary action
    if (kc == 49 || kc == 36 || kc == 76) {
        DKTile *t = tiles[idx];
        [self clearKeyboardFocus];
        [self.actions performPrimaryActionForTile:t modifierFlags:mods];
        return YES;
    }
    return NO;
}

@end
