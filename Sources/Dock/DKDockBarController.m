#import "DKDockBarController+Private.h"

// The nonactivating Dock must accept keystrokes only after explicit focus.
// Merely making the host first responder does not make a borderless panel key.
@interface DKDockPanel : NSPanel
@property (nonatomic, weak) DKDockBarController *dock;
@end

@implementation DKDockPanel
- (BOOL)canBecomeKeyWindow { return self.dock.isKeyboardFocusActive; }
- (void)resignKeyWindow {
    [super resignKeyWindow];
    if (self.dock.isKeyboardFocusActive) [self.dock clearKeyboardFocus];
}
@end

@implementation DKDockBarController

- (DKFloatAnim *)fishAnimPtr {
    return &_fishAnim;
}

- (DKFloatAnim *)autoHideAnimPtr {
    return &_autoHideAnim;
}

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
                if (!s.isMagnificationFrozen && !s.handlingMouseMove) {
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
                if (!s.isMagnificationFrozen && !s.handlingMouseMove) {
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
                if (!s.isMagnificationFrozen && !s.handlingMouseMove) {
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
        _windowPreviewController.onCloseMinimizedWindow = ^(CGWindowID windowID) {
            __strong typeof(weakSelf) s = weakSelf;
            if (!s) return;
            DKMinimizedWindowEntry *entry = [s.windowMinimizeManager entryForWindowID:windowID];
            if (entry && entry.hiddenBySelfWindow && entry.selfWindow) {
                [s.windowMinimizeManager removeMinimizedEntryForInProcessWindow:entry.selfWindow animated:YES];
                [entry.selfWindow close];
            } else if (entry) {
                [s.model removeMinimizedWindowTileWithWindowID:windowID animated:YES];
            }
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
                if (!s.isMagnificationFrozen && !s.handlingMouseMove) {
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
                if (!s.isMagnificationFrozen && !s.handlingMouseMove) {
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
        _systemHUDMonitor = [[DKSystemHUDMonitor alloc] initWithObserveSystem:model.observeSystem];
        _systemHUDMonitor.delegate = self;
        _windowMinimizeManager = [[DKWindowMinimizeManager alloc] init];
        _windowMinimizeManager.delegate = self;
        _windowMinimizeManager.onInterceptToggleDockAutoHide = ^{
            __strong typeof(weakSelf) s = weakSelf;
            if (s) [s toggleAutoHide];
        };
        _windowMinimizeManager.onInterceptFocusDockWithKeyboard = ^{
            __strong typeof(weakSelf) s = weakSelf;
            if (s) [s focusDockWithKeyboard];
        };
        _stockDockSuppressor = [[DKStockDockSuppressor alloc] initWithDockDomain:@"com.apple.dock"
                                                                  backupFilePath:[DKStockDockSuppressor defaultBackupFilePath]
                                                          applyLiveSystemActions:model.observeSystem];
        _zappsController = [[DKZAppsController alloc] init];
        _zappsController.onRequestOpenSettings = ^{
            __strong typeof(weakSelf) s = weakSelf;
            if (s && s.onRequestOpenSettings) s.onRequestOpenSettings();
        };
        _zappsController.onTrackpadPinchToggled = ^(BOOL enabled) {
            __strong typeof(weakSelf) s = weakSelf;
            if (!s) return;
            s.model.preferences.zappsTrackpadPinchEnabled = enabled;
            [s.model.preferences save];
        };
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
        _bezelHUDLayer = [[DKBezelHUDLayer alloc] init];
        _bezelHUDLayer.hidden = YES;
        _bezelHUDLayer.zPosition = 3.0;
        _bezelHUDDismissDelay = 1.65;
        _activeCustomNotchActivities = [NSMutableDictionary dictionary];
        _activeCustomNotchOrder = [NSMutableArray array];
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
        [self.hostView.tilesContainerLayer addSublayer:_bezelHUDLayer];
        [self setupDisplayLink];
        [self syncCalendarWidgetState];
        [self syncWeatherWidgetState];
        [self syncPrivacyShieldState];
    }
    return self;
}

- (void)dealloc {
    [self stop];
    [self.displayLink invalidate];
    self.displayLink = nil;
}

- (void)createDockWindow {
    DKDockPanel *win = [[DKDockPanel alloc] initWithContentRect:NSMakeRect(0, 0, 600, 120)
                                              styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
                                                backing:NSBackingStoreBuffered
                                                  defer:NO];
    win.dock = self;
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
        msgGlass.glassStyle = DKGlassStyleDockPill;
        msgGlass.hidden = YES;
        [glassHost addSubview:msgGlass];
        self.messagesGlassView = msgGlass;
        self.messagesPillLayer.usesExternalLiquidGlass = YES;

        DKGlassFloorView *calGlass = [[DKGlassFloorView alloc] initWithFrame:NSZeroRect];
        calGlass.glassStyle = DKGlassStyleDockPill;
        calGlass.hidden = YES;
        [glassHost addSubview:calGlass];
        self.calendarGlassView = calGlass;
        self.calendarPillLayer.usesExternalLiquidGlass = YES;

        DKGlassFloorView *weatherGlass = [[DKGlassFloorView alloc] initWithFrame:NSZeroRect];
        weatherGlass.glassStyle = DKGlassStyleDockPill;
        weatherGlass.hidden = YES;
        [glassHost addSubview:weatherGlass];
        self.weatherGlassView = weatherGlass;
        self.weatherPillLayer.usesExternalLiquidGlass = YES;

        DKGlassFloorView *mpGlass = [[DKGlassFloorView alloc] initWithFrame:NSZeroRect];
        mpGlass.glassStyle = DKGlassStyleDockPill;
        mpGlass.hidden = YES;
        [glassHost addSubview:mpGlass];
        self.miniPlayerGlassView = mpGlass;
        self.miniPlayerLayer.usesExternalLiquidGlass = YES;
    }
}

- (void)setupDisplayLink {
    [self retargetDisplayLinkForScreen:[self targetScreen]];
}

- (void)retargetDisplayLinkForScreen:(nullable NSScreen *)screen {
    NSScreen *target = screen ?: self.dockWindow.screen ?: [self targetScreen];
    if (self.displayLink && target != nil && target == self.displayLinkScreen) {
        return;
    }
    BOOL wasRunning = (self.displayLink != nil && !self.displayLink.paused);
    if (self.displayLink) {
        [self.displayLink invalidate];
        self.displayLink = nil;
    }
    CADisplayLink *dl = target
        ? [target displayLinkWithTarget:self selector:@selector(onDisplayLinkTick:)]
        : [self.hostView displayLinkWithTarget:self selector:@selector(onDisplayLinkTick:)];
    dl.paused = !wasRunning;
    [dl addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
    self.displayLink = dl;
    self.displayLinkScreen = target;
}

- (void)dockWindowDidChangeScreen:(nullable NSNotification *)note {
    (void)note;
    [self retargetDisplayLinkForScreen:self.dockWindow.screen ?: [self targetScreen]];
    [self refreshFullscreenState];
    [self relayoutImmediate];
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

+ (nullable NSString *)displayUUIDForScreen:(NSScreen *)screen {
    if (!screen) return nil;
    NSNumber *num = screen.deviceDescription[@"NSScreenNumber"];
    if (!num) return nil;
    CGDirectDisplayID did = (CGDirectDisplayID)num.unsignedIntValue;
    CFUUIDRef uuid = CGDisplayCreateUUIDFromDisplayID(did);
    if (!uuid) return nil;
    CFStringRef strRef = CFUUIDCreateString(kCFAllocatorDefault, uuid);
    CFRelease(uuid);
    return strRef ? CFBridgingRelease(strRef) : nil;
}

+ (NSArray<NSDictionary<NSString *, NSString *> *> *)connectedDisplaysInfo {
    NSArray<NSScreen *> *screens = NSScreen.screens;
    NSMutableArray<NSDictionary<NSString *, NSString *> *> *out = [NSMutableArray arrayWithCapacity:screens.count];
    for (NSUInteger i = 0; i < screens.count; ++i) {
        NSScreen *s = screens[i];
        NSString *uuid = [self displayUUIDForScreen:s] ?: [NSString stringWithFormat:@"display-%lu", (unsigned long)i];
        NSString *name = (s.localizedName.length > 0)
            ? s.localizedName
            : [NSString stringWithFormat:@"Display %lu", (unsigned long)(i + 1)];
        [out addObject:@{
            @"uuid": uuid,
            @"name": name,
            @"primary": (i == 0) ? @"1" : @"0",
        }];
    }
    return out;
}

+ (BOOL)isScreenCurrentlyBeingShared {
    typedef bool (*DKScreenWatcherPresentFn)(void);
    static DKScreenWatcherPresentFn cgsFn = NULL;
    static DKScreenWatcherPresentFn slsFn = NULL;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        cgsFn = (DKScreenWatcherPresentFn)dlsym(RTLD_DEFAULT, "CGSIsScreenWatcherPresent");
        slsFn = (DKScreenWatcherPresentFn)dlsym(RTLD_DEFAULT, "SLSIsScreenWatcherPresent");
        if (!cgsFn && !slsFn) {
            void *sl = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY);
            if (sl) {
                slsFn = (DKScreenWatcherPresentFn)dlsym(sl, "SLSIsScreenWatcherPresent");
                cgsFn = (DKScreenWatcherPresentFn)dlsym(sl, "CGSIsScreenWatcherPresent");
            }
        }
    });
    if (cgsFn && cgsFn()) return YES;
    if (slsFn && slsFn()) return YES;

    // Fallback check for active macOS Screen Sharing / Screen Recording agents.
    NSArray<NSString *> *sharingAgents = @[
        @"com.apple.ScreenSharingAgent",
        @"com.apple.ScreenSharingViewService",
    ];
    for (NSString *bid in sharingAgents) {
        if ([NSRunningApplication runningApplicationsWithBundleIdentifier:bid].count > 0) {
            return YES;
        }
    }
    return NO;
}

- (void)syncPrivacyShieldState {
    DKPrivacyShieldMode mode = self.model.preferences.privacyShieldMode;
    BOOL shouldBeActive = NO;

    if (mode == DKPrivacyShieldModeAlwaysOn) {
        shouldBeActive = YES;
        [self.privacyShieldPollTimer invalidate];
        self.privacyShieldPollTimer = nil;
    } else if (mode == DKPrivacyShieldModeOff) {
        shouldBeActive = NO;
        [self.privacyShieldPollTimer invalidate];
        self.privacyShieldPollTimer = nil;
    } else {
        // Auto When Screen Shared: gently poll every 2.0s ONLY while Dock is visible & awake.
        if (!self.systemAsleepOrLocked && self.autoHideAnim.now < 0.85f) {
            shouldBeActive = [DKDockBarController isScreenCurrentlyBeingShared];
        } else {
            shouldBeActive = self.privacyShieldActive;
        }
        if (self.model.observeSystem && !self.systemAsleepOrLocked && !self.privacyShieldPollTimer) {
            __weak typeof(self) weakSelf = self;
            self.privacyShieldPollTimer = [NSTimer scheduledTimerWithTimeInterval:2.0 repeats:YES block:^(NSTimer * _Nonnull timer) {
                (void)timer;
                __strong typeof(weakSelf) s = weakSelf;
                if (!s) return;
                if (s.model.preferences.privacyShieldMode != DKPrivacyShieldModeAutoWhenScreenShared) {
                    [s.privacyShieldPollTimer invalidate];
                    s.privacyShieldPollTimer = nil;
                    return;
                }
                if (s.systemAsleepOrLocked || s.autoHideAnim.now >= 0.85f) return;
                BOOL sharing = [DKDockBarController isScreenCurrentlyBeingShared];
                if (sharing != s.privacyShieldActive) {
                    [s applyPrivacyShieldActive:sharing];
                }
            }];
            self.privacyShieldPollTimer.tolerance = 0.5;
        }
    }

    [self applyPrivacyShieldActive:shouldBeActive];
}

- (void)syncStockDockSuppressionState {
    BOOL want = self.model.observeSystem &&
                self.stockDockSuppressor.applyLiveSystemActions &&
                self.model.preferences.suppressStockDock;
    self.windowMinimizeManager.suppressStockDockShortcuts = want;
    if (want) {
        if (!self.stockDockSuppressor.isSuppressing) {
            [self.stockDockSuppressor startSuppressing];
        } else {
            [self.stockDockSuppressor verifyAndReassertIfNeeded];
        }
    } else if (self.stockDockSuppressor.isSuppressing) {
        [self.stockDockSuppressor stopSuppressingAndRestore];
    }
}

- (void)syncZAppsControllerState {
    DKPreferences *p = self.model.preferences;
    [self.zappsController syncWithEnabled:p.useZAppsLauncher
                     trackpadPinchEnabled:p.zappsTrackpadPinchEnabled
                            observeSystem:self.model.observeSystem];
    [self.model refreshAppsLauncherTileLabel];
}

- (void)applyPrivacyShieldActive:(BOOL)active {
    BOOL changed = (self.privacyShieldActive != active) ||
                   (self.messagesPillLayer.privacyShieldActive != active) ||
                   (self.calendarPillLayer.privacyShieldActive != active) ||
                   (self.calendarPeekController.privacyShieldActive != active);
    self.privacyShieldActive = active;
    self.messagesPillLayer.privacyShieldActive = active;
    self.calendarPillLayer.privacyShieldActive = active;
    self.calendarPeekController.privacyShieldActive = active;
    if (changed) {
        [self wakeupAnimationLoop];
        [self relayoutImmediate];
    }
}

- (BOOL)switchToDockProfileNamed:(NSString *)name {
    if (![self.model.preferences switchToProfileNamed:name]) {
        return NO;
    }
    [self.model rebuildFromPreferences];
    if (self.model.observeSystem) {
        [self.model syncRunningApplications];
    }
    [self.model refreshAllIcons];
    [self syncTileSublayers];
    [self actionsDidChangeDockPreferences:self.actions];
    return YES;
}

- (BOOL)handleCoveURL:(NSURL *)url {
    DKCoveURLCommand *cmd = [DKCoveURLCommand parseURL:url];
    if (!cmd) return NO;

    switch (cmd.kind) {
        case DKCoveURLCommandProfileSet:
            return [self switchToDockProfileNamed:cmd.profileName];

        case DKCoveURLCommandDropShelfAdd: {
            if (cmd.filePath.length == 0 || ![NSFileManager.defaultManager fileExistsAtPath:cmd.filePath]) {
                return NO;
            }
            NSURL *fileURL = [NSURL fileURLWithPath:cmd.filePath];
            [self.dropShelfController addFileURLs:@[fileURL]];
            return YES;
        }

        case DKCoveURLCommandPrivacyShield: {
            DKPreferences *p = self.model.preferences;
            if ([cmd.privacyShieldState isEqualToString:@"on"]) {
                p.privacyShieldMode = DKPrivacyShieldModeAlwaysOn;
            } else if ([cmd.privacyShieldState isEqualToString:@"off"]) {
                p.privacyShieldMode = DKPrivacyShieldModeOff;
            } else if ([cmd.privacyShieldState isEqualToString:@"auto"]) {
                p.privacyShieldMode = DKPrivacyShieldModeAutoWhenScreenShared;
            } else if ([cmd.privacyShieldState isEqualToString:@"toggle"]) {
                p.privacyShieldMode = (p.privacyShieldMode == DKPrivacyShieldModeAlwaysOn || self.privacyShieldActive)
                    ? DKPrivacyShieldModeOff
                    : DKPrivacyShieldModeAlwaysOn;
            } else {
                return NO;
            }
            [p save];
            [self syncPrivacyShieldState];
            [self relayoutImmediate];
            return YES;
        }

        case DKCoveURLCommandNotchActivity: {
            NSString *actID = cmd.activityID;
            if (actID.length == 0) return NO;
            if (cmd.clearActivity) {
                [self.activeCustomNotchActivities removeObjectForKey:actID];
                [self.activeCustomNotchOrder removeObject:actID];
            } else {
                DKSystemHUDEvent *ev = [[DKSystemHUDEvent alloc] init];
                ev.kind = DKSystemHUDKindCustomActivity;
                ev.titleText = cmd.activityTitle ?: @"Activity";
                ev.hasNumericValue = cmd.hasActivityProgress;
                ev.value = cmd.activityProgress;
                ev.persistent = YES;
                ev.activeFlag = YES;
                ev.direction = 1;
                self.activeCustomNotchActivities[actID] = ev;
                [self.activeCustomNotchOrder removeObject:actID];
                [self.activeCustomNotchOrder addObject:actID];
            }
            if (!self.showingTransientBezelEvent) {
                [self reconcileLiveBezelActivityAfterTransient];
            }
            return YES;
        }
    }
    return NO;
}

- (NSScreen *)targetScreen {
    NSArray<NSScreen *> *screens = NSScreen.screens;
    NSScreen *primary = screens.firstObject ?: NSScreen.mainScreen;
    DKDisplayPlacementMode mode = self.model.preferences.displayPlacementMode;
    switch (mode) {
        case DKDisplayPlacementPrimary:
            return primary;
        case DKDisplayPlacementActiveDisplay:
            return NSScreen.mainScreen ?: primary;
        case DKDisplayPlacementPinnedDisplay: {
            NSString *pinned = self.model.preferences.pinnedDisplayUUID;
            if (pinned.length > 0) {
                for (NSScreen *s in screens) {
                    NSString *uuid = [DKDockBarController displayUUIDForScreen:s];
                    if (uuid && [uuid caseInsensitiveCompare:pinned] == NSOrderedSame) {
                        return s;
                    }
                }
            }
            return primary;
        }
        case DKDisplayPlacementRoamBottomEdge:
        default:
            if (self.model.preferences.orientation == DKOrientationBottom &&
                self.preferredScreen && [screens containsObject:self.preferredScreen]) {
                return self.preferredScreen;
            }
            return primary;
    }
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
    [self syncBezelHUDMonitorState];
    [self syncPrivacyShieldState];
    [self syncStockDockSuppressionState];
    [self syncZAppsControllerState];
    [self syncTileSublayers];
    [self syncFolderProgressSubscribers];
    [self relayoutImmediate];
    [self.dockWindow orderFrontRegardless];

    // Observe screen changes, appearance, and accessibility
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(screenOrAppearanceChanged:) name:NSApplicationDidChangeScreenParametersNotification object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(dockWindowDidChangeScreen:) name:NSWindowDidChangeScreenNotification object:self.dockWindow];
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
    [self clearKeyboardFocus];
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
    [self.bezelHUDDismissTimer invalidate];
    self.bezelHUDDismissTimer = nil;
    [self.bezelFullscreenCompactTimer invalidate];
    self.bezelFullscreenCompactTimer = nil;
    [self.privacyShieldPollTimer invalidate];
    self.privacyShieldPollTimer = nil;
    [self.roamDwellTimer invalidate];
    self.roamDwellTimer = nil;
    self.roamCandidateScreen = nil;
    if (self.displayLink) {
        [self.displayLink invalidate];
        self.displayLink = nil;
    }
    self.displayLinkScreen = nil;
    self.pointerInsideBezelHUD = NO;
    self.scrubbingBezelHUD = NO;
    self.bezelHUDLayer.actionPillHovered = NO;
    self.activeLiveMicEvent = nil;
    self.activeLiveDownloadEvent = nil;
    [self.activeCustomNotchActivities removeAllObjects];
    [self.activeCustomNotchOrder removeAllObjects];
    self.showingTransientBezelEvent = NO;
    [self hideStandaloneBezelHUDWindow];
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
    [self.systemHUDMonitor stop];
    [self.windowMinimizeManager stop];
    [self.zappsController stop];
    [self.stockDockSuppressor stopSuppressingAndRestore];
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
    [self clearKeyboardFocus];
    [self cancelHoverOverlayTimers];
    [self.labelWindow hideTooltip];
    [self.windowPreviewController dismissAnimated:NO];
    [self.calendarPeekController dismissAnimated:NO];
    [self.weatherPeekController dismissAnimated:NO];
    [self.stackController dismiss];
    [self.appGroupController dismissAnimated:NO];
    [self.dropShelfController dismissAnimated:NO];
    [self.zappsController handleSystemWillSleep];
    [self sleepAnimationLoopIfIdle];
    [self stopMiniPlayerVisualTimer];
    [self.model setLiveClockPaused:YES];
    self.systemObserver.paused = YES;
    self.weatherMonitor.paused = YES;
    self.stockDockSuppressor.paused = YES;
    [self.systemHUDMonitor pauseForSleepOrLock];
    [self.bezelHUDDismissTimer invalidate];
    self.bezelHUDDismissTimer = nil;
    [self.bezelFullscreenCompactTimer invalidate];
    self.bezelFullscreenCompactTimer = nil;
    [self.privacyShieldPollTimer invalidate];
    self.privacyShieldPollTimer = nil;
    [self.roamDwellTimer invalidate];
    self.roamDwellTimer = nil;
    self.roamCandidateScreen = nil;
    if (self.displayLink) {
        [self.displayLink invalidate];
        self.displayLink = nil;
    }
    self.displayLinkScreen = nil;
    self.bezelHUDTarget = 0.0;
    self.bezelHUDSpringPos = 0.0;
    self.bezelHUDSpringVel = 0.0;
    self.bezelHUDLayer.actionPillHovered = NO;
    self.activeLiveMicEvent = nil;
    self.activeLiveDownloadEvent = nil;
    [self.activeCustomNotchActivities removeAllObjects];
    [self.activeCustomNotchOrder removeAllObjects];
    self.showingTransientBezelEvent = NO;
    self.bezelHUDLayer.hidden = YES;
    [self hideStandaloneBezelHUDWindow];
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
        [s.systemHUDMonitor resumeAfterWakeOrUnlock];
        [s.zappsController handleSystemDidWake];
        [DKIconAppearanceMonitor.sharedMonitor recoverAfterSystemWake];
        if (s.model.preferences.showCalendarWidget &&
            s.model.preferences.calendarDisplayStyle == DKCalendarDisplayStyleInlineDock) {
            [s.calendarPeekController refreshTodayEventsNow];
        }
        [s syncFolderProgressSubscribers];
        [s syncPrivacyShieldState];
        s.stockDockSuppressor.paused = NO;
        [s.stockDockSuppressor verifyAndReassertIfNeeded];
        [s screenOrAppearanceChanged:nil];
        [s syncMiniPlayerVisualTimer];
    });
}

- (void)screenOrAppearanceChanged:(NSNotification *)note {
    if (self.preferredScreen && ![NSScreen.screens containsObject:self.preferredScreen]) {
        self.preferredScreen = nil;
    }
    [self.stockDockSuppressor verifyAndReassertIfNeeded];
    BOOL dark = [self isDarkAppearance];
    BOOL floorDark = self.floorView.usesNativeGlassEffectView
        ? [DKIconAppearanceMonitor requiresDarkGlassFloorForStyle:DKIconAppearanceMonitor.sharedMonitor.style darkDock:dark]
        : dark;
    self.model.darkAppearance = dark;
    self.floorView.darkAppearance = floorDark;
    if ([note.name isEqualToString:NSWorkspaceAccessibilityDisplayOptionsDidChangeNotification]) {
        // A motion preference change does not necessarily resize the Dock.
        self.floorView.needsLayout = YES;
    }
    [self.floorView refreshOptics];
    self.messagesGlassView.darkAppearance = floorDark;
    [self.messagesGlassView refreshOptics];
    self.calendarGlassView.darkAppearance = floorDark;
    [self.calendarGlassView refreshOptics];
    self.weatherGlassView.darkAppearance = floorDark;
    [self.weatherGlassView refreshOptics];
    self.miniPlayerGlassView.darkAppearance = floorDark;
    [self.miniPlayerGlassView refreshOptics];
    self.bezelStandaloneGlassView.darkAppearance = floorDark;
    [self.bezelStandaloneGlassView refreshOptics];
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
    [self retargetDisplayLinkForScreen:[self targetScreen]];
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
    if (self.bezelHUDLayer) {
        [wanted addObject:self.bezelHUDLayer];
    }
    if (self.reflectionLayer) [wanted addObject:self.reflectionLayer];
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
    if (self.bezelHUDLayer && self.bezelHUDLayer.superlayer != self.hostView.tilesContainerLayer) {
        [self.hostView.tilesContainerLayer addSublayer:self.bezelHUDLayer];
    }
}

- (CGFloat)miniPlayerRevealProgress {
    return (CGFloat)self.miniPlayerSpringPos;
}

- (CGFloat)messagesPillRevealProgress {
    return (CGFloat)self.messagesPillSpringPos;
}

- (CGFloat)calendarPillRevealProgress {
    return (CGFloat)self.calendarPillSpringPos;
}

- (CGFloat)weatherPillRevealProgress {
    return (CGFloat)self.weatherPillSpringPos;
}

- (CGFloat)bezelHUDRevealProgress {
    return (CGFloat)self.bezelHUDSpringPos;
}

- (NSRect)bezelHUDScreenRect {
    if (self.bezelHUDSpringPos <= 0.12 || CGRectIsEmpty(self.bezelHUDCurrentFrame)) {
        return NSZeroRect;
    }
    NSRect winF = self.dockWindow.frame;
    return NSOffsetRect(NSRectFromCGRect(self.bezelHUDCurrentFrame), winF.origin.x, winF.origin.y);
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
        if (tile.identifier) self.iconGlassViews[tile.identifier].appIconPressed = YES;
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
        if (prevTile.identifier) self.iconGlassViews[prevTile.identifier].appIconPressed = NO;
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
        if (self.reflectionLayer && !self.reflectionLayer.hidden) [self wakeupAnimationLoop];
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
    return [self shouldDockWindowCaptureMouseAtScreenPoint:screenPt hitRect:[self dockInteractiveScreenRect]];
}

- (BOOL)shouldDockWindowCaptureMouseAtScreenPoint:(NSPoint)screenPt hitRect:(NSRect)hitRect {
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
        self.scrubbingBezelHUD ||
        self.contextMenuOpen) {
        return YES;
    }
    NSRect bezelRect = [self bezelHUDScreenRect];
    if (!NSIsEmptyRect(bezelRect) && NSPointInRect(screenPt, bezelRect)) {
        return YES;
    }
    if (NSIsEmptyRect(hitRect)) {
        return NO;
    }
    return NSPointInRect(screenPt, hitRect);
}

- (void)syncDockWindowMouseCaptureForScreenPoint:(NSPoint)screenPt {
    [self syncDockWindowMouseCaptureForScreenPoint:screenPt hitRect:[self dockInteractiveScreenRect]];
}

- (void)syncDockWindowMouseCaptureForScreenPoint:(NSPoint)screenPt hitRect:(NSRect)hitRect {
    BOOL shouldIgnore = ![self shouldDockWindowCaptureMouseAtScreenPoint:screenPt hitRect:hitRect];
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
    if (self.fishAnim.to <= 0.001f) return;
    double nowMs = CACurrentMediaTime() * 1000.0;
    double dur = DKFisheyeDurationMs(self.lastLayout.tileSize, self.lastLayout.tileSize, self.lastLayout.currentFish, self.draggedTile != nil);
    DKFloatAnimAnimateTo(&_fishAnim, 0.0f, nowMs, dur);
    [self wakeupAnimationLoop];
}

- (BOOL)effectiveAutoHideEnabled {
    DKPreferences *p = self.model.preferences;
    return p.autohide || (p.hideInFullscreen && self.fullscreenActive);
}

static BOOL DKWindowCoversFullscreenStage(CGRect window, CGRect screen, CGFloat topInset, CGFloat menuBarHeight) {
    if (CGRectIsEmpty(window) || CGRectIsEmpty(screen)) return NO;
    const CGFloat edgeTolerance = 2.0;
    const CGFloat topOffset = CGRectGetMinY(window) - CGRectGetMinY(screen);
    return fabs(CGRectGetMinX(window) - CGRectGetMinX(screen)) <= edgeTolerance &&
           fabs(CGRectGetMaxX(window) - CGRectGetMaxX(screen)) <= edgeTolerance &&
           fabs(CGRectGetMaxY(window) - CGRectGetMaxY(screen)) <= edgeTolerance &&
           topOffset >= -edgeTolerance && topOffset <= MAX(topInset, menuBarHeight) + 4.0;
}

+ (BOOL)windowBounds:(CGRect)window
coversFullscreenStageOnScreenQuartz:(CGRect)screen
       topSafeInset:(CGFloat)topSafeInset
      menuBarHeight:(CGFloat)menuBarHeight
     isAXFullScreen:(NSInteger)axState
hasVisibleDesktopLayerOnScreen:(BOOL)hasVisibleDesktop {
    if (axState == 0 || !DKWindowCoversFullscreenStage(window, screen, topSafeInset, menuBarHeight)) return NO;
    if (axState == 1 || !hasVisibleDesktop) return YES;
    return menuBarHeight <= 2.0 && fabs(CGRectGetMinY(window) - CGRectGetMinY(screen)) <= 2.0;
}

- (NSInteger)fullscreenAXStateForWindowID:(CGWindowID)windowID pid:(pid_t)pid bounds:(CGRect)bounds {
    typedef AXError (*DKFullscreenAXGetWindowFn)(AXUIElementRef, CGWindowID *);
    static DKFullscreenAXGetWindowFn getWindowID;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        getWindowID = (DKFullscreenAXGetWindowFn)dlsym(RTLD_DEFAULT, "_AXUIElementGetWindow");
    });
    if (!getWindowID || windowID == kCGNullWindowID) return -1;

    CFTimeInterval now = CACurrentMediaTime();
    NSNumber *key = @(windowID);
    NSDictionary *cached = self.fullscreenAXCache[key];
    if ([cached[@"pid"] intValue] == pid && now - [cached[@"time"] doubleValue] < 0.25 &&
        CGRectEqualToRect([cached[@"bounds"] rectValue], bounds)) {
        return [cached[@"state"] integerValue];
    }

    NSInteger state = -1;
    AXUIElementRef app = AXUIElementCreateApplication(pid);
    if (app) {
        AXUIElementSetMessagingTimeout(app, 0.08f);
        CFTypeRef value = NULL;
        if (AXUIElementCopyAttributeValue(app, kAXWindowsAttribute, &value) == kAXErrorSuccess &&
            value && CFGetTypeID(value) == CFArrayGetTypeID()) {
            CFArrayRef windows = (CFArrayRef)value;
            for (CFIndex i = 0, count = MIN(CFArrayGetCount(windows), (CFIndex)24); i < count; ++i) {
                AXUIElementRef window = (AXUIElementRef)CFArrayGetValueAtIndex(windows, i);
                CGWindowID candidateID = kCGNullWindowID;
                if (getWindowID(window, &candidateID) != kAXErrorSuccess || candidateID != windowID) continue;
                CFTypeRef fullscreen = NULL;
                AXUIElementSetMessagingTimeout(window, 0.08f);
                if (AXUIElementCopyAttributeValue(window, CFSTR("AXFullScreen"), &fullscreen) == kAXErrorSuccess &&
                    fullscreen && CFGetTypeID(fullscreen) == CFBooleanGetTypeID()) {
                    state = CFBooleanGetValue((CFBooleanRef)fullscreen) ? 1 : 0;
                }
                if (fullscreen) CFRelease(fullscreen);
                break;
            }
        }
        if (value) CFRelease(value);
        CFRelease(app);
    }

    if (!self.fullscreenAXCache) self.fullscreenAXCache = [NSMutableDictionary dictionary];
    if (self.fullscreenAXCache.count >= 32) [self.fullscreenAXCache removeAllObjects];
    self.fullscreenAXCache[key] = @{ @"pid": @(pid), @"time": @(now),
                                      @"bounds": [NSValue valueWithRect:bounds], @"state": @(state) };
    return state;
}

- (BOOL)detectFullscreenWindowOnScreen:(NSScreen *)screen {
    if (!screen) return NO;
    NSScreen *primary = NSScreen.screens.firstObject ?: screen;
    CGFloat primaryH = primary.frame.size.height;
    NSRect sf = screen.frame;
    CGRect screenQ = CGRectMake(sf.origin.x, primaryH - (sf.origin.y + sf.size.height), sf.size.width, sf.size.height);
    pid_t selfPID = NSProcessInfo.processInfo.processIdentifier;
    CGFloat topInset = screen.safeAreaInsets.top;
    CGFloat menuBarHeight = MAX(0.0, NSMaxY(sf) - NSMaxY(screen.visibleFrame));
    BOOL axTrusted = AXIsProcessTrusted();

    // The desktop layer is needed as a conservative signal when AX cannot classify a window.
    CFArrayRef list = CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly, kCGNullWindowID);
    if (!list) return NO;

    NSRunningApplication *front = NSWorkspace.sharedWorkspace.frontmostApplication;
    BOOL found = NO;
    NSArray<NSDictionary *> *wins = (__bridge NSArray<NSDictionary *> *)list;
    BOOL hasVisibleDesktop = NO;
    const NSInteger desktopLevel = CGWindowLevelForKey(kCGDesktopWindowLevelKey);
    const NSInteger desktopIconLevel = CGWindowLevelForKey(kCGDesktopIconWindowLevelKey);
    for (NSDictionary *w in wins) {
        NSInteger level = [w[(id)kCGWindowLayer] integerValue];
        if ((level != desktopLevel && level != desktopIconLevel) ||
            ![w[(id)kCGWindowOwnerName] isEqual:@"Finder"] ||
            [w[(id)kCGWindowAlpha] doubleValue] <= 0.1) continue;
        NSDictionary *bounds = w[(id)kCGWindowBounds];
        CGRect desktopBounds;
        if (bounds && CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)bounds, &desktopBounds) &&
            CGRectIntersectsRect(desktopBounds, screenQ)) {
            hasVisibleDesktop = YES;
            break;
        }
    }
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
        if (!DKWindowCoversFullscreenStage(b, screenQ, topInset, menuBarHeight)) continue;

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
        CGWindowID windowID = [w[(id)kCGWindowNumber] unsignedIntValue];
        NSInteger axState = axTrusted ? [self fullscreenAXStateForWindowID:windowID pid:ownerPID bounds:b] : -1;
        if ([DKDockBarController windowBounds:b coversFullscreenStageOnScreenQuartz:screenQ topSafeInset:topInset
                              menuBarHeight:menuBarHeight isAXFullScreen:axState
              hasVisibleDesktopLayerOnScreen:hasVisibleDesktop]) {
            found = YES;
            break;
        }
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
        [self cancelHoverOverlayTimers];
        [self.windowPreviewController dismissAnimated:NO];
        [self.calendarPeekController dismissAnimated:NO];
        [self.weatherPeekController dismissAnimated:NO];
        [self.appGroupController dismissAnimated:NO];
        [self.dropShelfController dismissAnimated:NO];
        [self.stackController dismissAnimated:NO];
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
    if (![self effectiveAutoHideEnabled] || self.keyboardFocusActive) return;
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
    if (![self effectiveAutoHideEnabled] || !self.autoHideRevealed || self.keyboardFocusActive) return;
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

@end
