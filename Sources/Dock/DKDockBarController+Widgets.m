#import "DKDockBarController+Private.h"

@implementation DKDockBarController (Widgets)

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
        if (s.pointerInsideDock && s.hoveredTile) {
            [s relayoutImmediate];
        }
    }];
}

#pragma mark - Weather Inline Pill & Liquid Glass Popover

- (BOOL)isWeatherTile:(nullable DKTile *)tile {
    if (!tile) return NO;
    if (tile.kind != DKTileKindApplication && tile.kind != DKTileKindRecentApp) return NO;
    if ([tile.bundleIdentifier isEqualToString:@"com.apple.weather"]) return YES;
    return [tile.path.lastPathComponent isEqualToString:@"Weather.app"];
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
        if (s.pointerInsideDock && s.hoveredTile) {
            [s relayoutImmediate];
        }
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
        if (s.pointerInsideDock && s.hoveredTile) {
            [s relayoutImmediate];
        }
    }];
}

- (void)scheduleHoverStackForTile:(DKTile *)tile {
    [self.stackHoverDwellTimer invalidate];
    self.stackHoverDwellTimer = nil;
    if (!self.model.preferences.stackHoverToOpen) return;
    if (!tile || tile.kind != DKTileKindFolder || (tile.recentsListType == 0 && tile.path.length == 0)) return;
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
        if (s.pointerInsideDock && s.hoveredTile) {
            [s relayoutImmediate];
        }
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

@end
