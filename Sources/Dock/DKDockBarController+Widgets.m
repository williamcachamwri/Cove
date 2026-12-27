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
    self.weatherPeekController.locationAuthorizationRequired = self.weatherMonitor.locationAuthorizationRequired;
    self.weatherPillLayer.tempUnit = p.weatherTempUnit;
    self.weatherPillLayer.locationAuthorizationRequired = self.weatherMonitor.locationAuthorizationRequired;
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
    self.weatherPillLayer.tempUnit = self.model.preferences.weatherTempUnit;
    self.weatherPillLayer.locationAuthorizationRequired = monitor.locationAuthorizationRequired;
    self.weatherPillLayer.snapshot = snapshot;
    if (self.weatherPeekController.isVisible) {
        self.weatherPeekController.tempUnit = self.model.preferences.weatherTempUnit;
        self.weatherPeekController.locationAuthorizationRequired = monitor.locationAuthorizationRequired;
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
    self.weatherPeekController.locationAuthorizationRequired = self.weatherMonitor.locationAuthorizationRequired;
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
    NSRect interactiveRect = [self dockInteractiveScreenRect];
    [self syncDockWindowMouseCaptureForScreenPoint:screenPt hitRect:interactiveRect];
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

    // Authentic Dock.app Bottom-Edge Roaming: when displayPlacementMode == RoamBottomEdge
    // and orientation == Bottom, pushing into the bottom 2pt edge of another monitor and
    // dwelling for 180ms (with no mouse button held and no drag/popup active) migrates Cove
    // cleanly to that display and re-targets CADisplayLink to its native refresh rate.
    BOOL canRoam = (self.model.preferences.displayPlacementMode == DKDisplayPlacementRoamBottomEdge &&
                    self.model.preferences.orientation == DKOrientationBottom &&
                    NSScreen.screens.count > 1 &&
                    NSEvent.pressedMouseButtons == 0 &&
                    !self.draggedTile &&
                    self.draggedWidgetPill == DKDraggedWidgetPillNone &&
                    !self.draggingSeparatorResize &&
                    !self.stackController.isExpanded &&
                    !self.appGroupController.isExpanded &&
                    !self.windowPreviewController.isVisible &&
                    !self.calendarPeekController.isVisible &&
                    !self.weatherPeekController.isVisible &&
                    !self.dropShelfController.isVisible);
    if (canRoam) {
        NSScreen *pointerScreen = [self screenAtPoint:screenPt];
        BOOL atBottomTwoPtEdge = (pointerScreen != nil &&
                                  pointerScreen != screen &&
                                  screenPt.y <= pointerScreen.frame.origin.y + 2.0 &&
                                  screenPt.x >= pointerScreen.frame.origin.x &&
                                  screenPt.x <= NSMaxX(pointerScreen.frame));
        if (atBottomTwoPtEdge) {
            if (self.roamCandidateScreen != pointerScreen || !self.roamDwellTimer) {
                [self.roamDwellTimer invalidate];
                self.roamDwellTimer = nil;
                self.roamCandidateScreen = pointerScreen;
                __weak typeof(self) weakSelf = self;
                __weak NSScreen *weakTarget = pointerScreen;
                self.roamDwellTimer = [NSTimer scheduledTimerWithTimeInterval:0.18 repeats:NO block:^(NSTimer * _Nonnull timer) {
                    (void)timer;
                    __strong typeof(weakSelf) s = weakSelf;
                    NSScreen *dst = weakTarget;
                    if (!s || !dst || ![NSScreen.screens containsObject:dst]) return;
                    s.roamDwellTimer = nil;
                    s.roamCandidateScreen = nil;
                    if (NSEvent.pressedMouseButtons != 0 || s.draggedTile || s.draggingSeparatorResize ||
                        s.stackController.isExpanded || s.appGroupController.isExpanded) {
                        return;
                    }
                    NSPoint curPt = NSEvent.mouseLocation;
                    if (curPt.y <= dst.frame.origin.y + 4.0 &&
                        curPt.x >= dst.frame.origin.x && curPt.x <= NSMaxX(dst.frame)) {
                        s.preferredScreen = dst;
                        [s retargetDisplayLinkForScreen:dst];
                        [s refreshFullscreenState];
                        [s relayoutImmediate];
                        if ([s effectiveAutoHideEnabled] && !s.autoHideRevealed) {
                            [s startAutoShow];
                        }
                    }
                }];
            }
        } else if (self.roamDwellTimer) {
            [self.roamDwellTimer invalidate];
            self.roamDwellTimer = nil;
            self.roamCandidateScreen = nil;
        }
    } else if (self.roamDwellTimer) {
        [self.roamDwellTimer invalidate];
        self.roamDwellTimer = nil;
        self.roamCandidateScreen = nil;
    }

    BOOL inPreviewBridge = [self.windowPreviewController containsOrBridgesScreenPoint:screenPt];
    BOOL inStackBridge = [self.stackController containsOrBridgesScreenPoint:screenPt];
    BOOL inCalendarBridge = [self.calendarPeekController containsOrBridgesScreenPoint:screenPt];
    BOOL inWeatherBridge = [self.weatherPeekController containsOrBridgesScreenPoint:screenPt];

    // Track pointer hover over the standalone Bezel Notch even when passive (ignoresMouseEvents == YES)
    // so compacted fullscreen Layer-2 capsules smoothly expand on hover without stealing clicks.
    if (self.bezelStandaloneWindow.isVisible) {
        BOOL inStandalone = NSPointInRect(screenPt, self.bezelStandaloneWindow.frame);
        if (inStandalone) {
            NSPoint stLocal = [self.bezelStandaloneWindow convertPointFromScreen:screenPt];
            [self standaloneBezelMouseMovedAtLocalPoint:stLocal screenPoint:screenPt];
        } else if (self.pointerInsideStandaloneBezelHUD && !self.scrubbingStandaloneBezelHUD) {
            [self standaloneBezelMouseExited];
        }
    }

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

    if (NSPointInRect(screenPt, interactiveRect) ||
        (!NSIsEmptyRect([self bezelHUDScreenRect]) && NSPointInRect(screenPt, [self bezelHUDScreenRect]))) {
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

#pragma mark - Dock-Anchored Liquid Glass Bezel HUD (2-Layer Priority Scheduler)

- (nullable DKSystemHUDEvent *)highestPriorityLiveBezelEvent {
    // Active Downloads / Finder copy takes precedence, then scriptable custom notch activities, then Live Mic.
    if (self.activeLiveDownloadEvent) return self.activeLiveDownloadEvent;
    for (NSInteger i = (NSInteger)self.activeCustomNotchOrder.count - 1; i >= 0; --i) {
        NSString *key = self.activeCustomNotchOrder[(NSUInteger)i];
        DKSystemHUDEvent *custom = self.activeCustomNotchActivities[key];
        if (custom) return custom;
    }
    if (self.activeLiveMicEvent) return self.activeLiveMicEvent;
    return nil;
}

- (void)applyBezelHUDEventToLayers:(DKSystemHUDEvent *)event {
    if (!event) return;
    BOOL alreadyVisible = (self.bezelHUDSpringPos > 0.15);
    [self.bezelHUDLayer applyEvent:event animated:alreadyVisible];
    if (self.bezelStandaloneHUDLayer) {
        [self.bezelStandaloneHUDLayer applyEvent:event animated:alreadyVisible];
    }
}

- (void)scheduleFullscreenBezelCompactionTimerIfNeeded {
    [self.bezelFullscreenCompactTimer invalidate];
    self.bezelFullscreenCompactTimer = nil;
    if (!self.fullscreenActive || self.showingTransientBezelEvent || ![self highestPriorityLiveBezelEvent]) {
        return;
    }
    if (self.bezelLiveActivityAmbientStartSec <= 0.0) {
        self.bezelLiveActivityAmbientStartSec = CACurrentMediaTime();
    }
    NSTimeInterval elapsed = CACurrentMediaTime() - self.bezelLiveActivityAmbientStartSec;
    NSTimeInterval remaining = MAX(0.05, 4.05 - elapsed);
    __weak typeof(self) weakSelf = self;
    self.bezelFullscreenCompactTimer = [NSTimer scheduledTimerWithTimeInterval:remaining repeats:NO block:^(NSTimer * _Nonnull timer) {
        (void)timer;
        __strong typeof(weakSelf) s = weakSelf;
        if (!s) return;
        s.bezelFullscreenCompactTimer = nil;
        [s wakeupAnimationLoop];
    }];
}

- (void)reconcileLiveBezelActivityAfterTransient {
    self.showingTransientBezelEvent = NO;
    DKSystemHUDEvent *live = [self highestPriorityLiveBezelEvent];
    if (live && self.model.preferences.showBezelHUD && !self.systemAsleepOrLocked) {
        self.bezelLiveActivityAmbientStartSec = CACurrentMediaTime();
        [self applyBezelHUDEventToLayers:live];
        [self setBezelHUDVisible:YES];
        [self scheduleFullscreenBezelCompactionTimerIfNeeded];
        [self wakeupAnimationLoop];
    } else {
        self.bezelLiveActivityAmbientStartSec = 0.0;
        [self.bezelFullscreenCompactTimer invalidate];
        self.bezelFullscreenCompactTimer = nil;
        [self setBezelHUDVisible:NO];
    }
}

- (void)syncBezelHUDMonitorState {
    DKPreferences *p = self.model.preferences;
    self.systemHUDMonitor.monitorInputAndCapsLock = p.bezelHUDInputAndCapsLock;
    self.systemHUDMonitor.monitorBluetoothAndBattery = p.bezelHUDBluetoothAndBattery;
    self.systemHUDMonitor.monitorLiveMic = p.bezelHUDLiveMic;
    self.systemHUDMonitor.monitorDownloadsActivity = p.bezelHUDDownloadsActivity;
    self.systemHUDMonitor.externalDisplayDDCEnabled = p.externalDisplayDDCEnabled;

    if (!p.showBezelHUD) {
        [self.systemHUDMonitor stop];
        [self.bezelHUDDismissTimer invalidate];
        self.bezelHUDDismissTimer = nil;
        self.activeLiveMicEvent = nil;
        self.activeLiveDownloadEvent = nil;
        [self.activeCustomNotchActivities removeAllObjects];
        [self.activeCustomNotchOrder removeAllObjects];
        self.showingTransientBezelEvent = NO;
        [self setBezelHUDVisible:NO];
        return;
    }

    BOOL clearedLive = NO;
    if (!p.bezelHUDLiveMic && self.activeLiveMicEvent) {
        self.activeLiveMicEvent = nil;
        clearedLive = YES;
    }
    if (!p.bezelHUDDownloadsActivity && self.activeLiveDownloadEvent) {
        self.activeLiveDownloadEvent = nil;
        clearedLive = YES;
    }
    if (clearedLive && !self.showingTransientBezelEvent) {
        [self reconcileLiveBezelActivityAfterTransient];
    }

    if (self.model.observeSystem && !self.systemAsleepOrLocked) {
        [self.systemHUDMonitor start];
    }
}

- (void)setBezelHUDVisible:(BOOL)visible {
    double nextTarget = (visible && self.model.preferences.showBezelHUD) ? 1.0 : 0.0;
    BOOL changed = (fabs(self.bezelHUDTarget - nextTarget) > 0.001);
    self.bezelHUDTarget = nextTarget;
    if (NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) {
        self.bezelHUDSpringPos = nextTarget;
        self.bezelHUDSpringVel = 0.0;
        self.bezelHUDLayer.revealProgress = (CGFloat)nextTarget;
        self.bezelStandaloneHUDLayer.revealProgress = (CGFloat)nextTarget;
        [self relayoutImmediate];
        return;
    }
    if (changed || fabs(self.bezelHUDSpringPos - nextTarget) > 0.002) {
        self.lastFrameTimeSec = CACurrentMediaTime();
        [self wakeupAnimationLoop];
        [self relayoutImmediate];
    }
}

- (void)scheduleBezelHUDDismissAfterDelay:(NSTimeInterval)delay {
    [self.bezelHUDDismissTimer invalidate];
    self.bezelHUDDismissTimer = nil;
    __weak typeof(self) weakSelf = self;
    self.bezelHUDDismissTimer = [NSTimer scheduledTimerWithTimeInterval:MAX(0.15, delay) repeats:NO block:^(NSTimer * _Nonnull timer) {
        (void)timer;
        __strong typeof(weakSelf) s = weakSelf;
        if (!s) return;
        s.bezelHUDDismissTimer = nil;
        if (s.pointerInsideBezelHUD || s.scrubbingBezelHUD ||
            s.pointerInsideStandaloneBezelHUD || s.scrubbingStandaloneBezelHUD) {
            return;
        }
        [s reconcileLiveBezelActivityAfterTransient];
    }];
}

- (void)ensureStandaloneBezelHUDWindow {
    if (self.bezelStandaloneWindow) return;
    NSPanel *win = [[NSPanel alloc] initWithContentRect:NSMakeRect(0, 0, 316, 40)
                                              styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
                                                backing:NSBackingStoreBuffered
                                                  defer:NO];
    win.opaque = NO;
    win.backgroundColor = NSColor.clearColor;
    win.hasShadow = NO;
    win.ignoresMouseEvents = YES;
    win.level = kCGDockWindowLevel + 4;
    win.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces |
                             NSWindowCollectionBehaviorStationary |
                             NSWindowCollectionBehaviorIgnoresCycle;

    DKStandaloneBezelContentView *root = [[DKStandaloneBezelContentView alloc] initWithFrame:NSMakeRect(0, 0, 316, 40)];
    root.delegate = self;
    win.contentView = root;

    DKGlassFloorView *glass = [[DKGlassFloorView alloc] initWithFrame:root.bounds];
    glass.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    glass.glassStyle = DKGlassStyleDockFloor;
    glass.bezelEarStandaloneMode = NO;
    glass.cornerRadius = 20.0;
    [root addSubview:glass];

    DKTilesOverlayView *overlay = [[DKTilesOverlayView alloc] initWithFrame:root.bounds];
    [root addSubview:overlay positioned:NSWindowAbove relativeTo:glass];

    DKBezelHUDLayer *hud = [[DKBezelHUDLayer alloc] init];
    hud.zPosition = 2.0;
    [overlay.layer addSublayer:hud];

    self.bezelStandaloneWindow = win;
    self.bezelStandaloneContentView = root;
    self.bezelStandaloneGlassView = glass;
    self.bezelStandaloneHUDLayer = hud;
    DKSystemHUDEvent *seed = self.showingTransientBezelEvent
        ? self.systemHUDMonitor.lastEvent
        : ([self highestPriorityLiveBezelEvent] ?: self.systemHUDMonitor.lastEvent);
    if (seed) {
        [hud applyEvent:seed animated:NO];
    }
}

- (void)hideStandaloneBezelHUDWindow {
    self.bezelStandaloneWindow.ignoresMouseEvents = YES;
    self.pointerInsideStandaloneBezelHUD = NO;
    self.scrubbingStandaloneBezelHUD = NO;
    self.bezelStandaloneHUDLocalFrame = CGRectZero;
    if (self.bezelStandaloneWindow.isVisible) {
        [self.bezelStandaloneWindow orderOut:nil];
    }
    self.bezelStandaloneHUDLayer.hidden = YES;
}

- (void)updateStandaloneBezelHUDWithProgress:(CGFloat)progress
                                      screen:(NSScreen *)screen
                              darkAppearance:(BOOL)darkAppearance
                                       scale:(CGFloat)scale
                                    useFused:(BOOL)useFused
                     dockBaseFloorScreenRect:(NSRect)dockBaseFloorScreenRect {
    if (useFused || progress <= 0.004 || !screen) {
        [self hideStandaloneBezelHUDWindow];
        return;
    }
    [self ensureStandaloneBezelHUDWindow];
    DKPreferences *prefs = self.model.preferences;
    BOOL dockVisibleOnBottom = (prefs.orientation == DKOrientationBottom && self.autoHideAnim.now < 0.35f);
    BOOL detachedCapsule = !dockVisibleOnBottom;

    CGFloat compact = detachedCapsule ? MAX(0.0, MIN(1.0, self.bezelFullscreenCompactAmount)) : 0.0;
    CGFloat baseEarW = [DKBezelHUDLayer preferredEarWidthForDockWidth:screen.frame.size.width];
    CGFloat earW = baseEarW * (1.0 - 0.18 * compact);
    CGFloat baseEarH = [DKBezelHUDLayer preferredEarHeight] * (1.0 - 0.32 * compact);
    CGFloat totalH = MAX(2.0, baseEarH * progress);

    BOOL useFlatFilletShape = (!detachedCapsule && [self.bezelStandaloneGlassView supportsUnifiedBezelEar]);
    CGFloat filletR = useFlatFilletShape ? (13.0 * MIN(1.0, progress * 1.45)) : 0.0;
    CGFloat topR = useFlatFilletShape ? (13.0 * MIN(1.0, progress * 1.35)) : (totalH * 0.5);
    CGFloat totalW = earW + 2.0 * filletR;

    NSRect sf = screen.frame;
    CGFloat winY = 0.0;
    CGFloat winX = 0.0;
    if (dockVisibleOnBottom && !NSIsEmptyRect(dockBaseFloorScreenRect)) {
        // Fallback when NSGlassEffectView lacks _setPath: -> flush seamlessly above the Dock floor
        winX = round(NSMidX(dockBaseFloorScreenRect) - totalW * 0.5);
        winY = floor(NSMaxY(dockBaseFloorScreenRect));
    } else {
        // Detached floating rounded glass capsule offset +8pt above sf.origin.y so bottom edge
        // interaction NEVER triggers macOS's hidden com.apple.dock edge strip at y = 0..2.
        winX = round(NSMidX(sf) - totalW * 0.5);
        winY = floor(sf.origin.y) + 8.0;
    }
    NSRect winF = NSMakeRect(winX, winY, ceil(totalW), ceil(totalH));
    if (!NSEqualRects(self.bezelStandaloneWindow.frame, winF)) {
        [self.bezelStandaloneWindow setFrame:winF display:NO];
    }
    self.bezelStandaloneWindow.alphaValue = 1.0 - 0.42 * compact;

    self.bezelStandaloneGlassView.darkAppearance = darkAppearance;
    self.bezelStandaloneGlassView.dockFinish = prefs.dockFinish;
    self.bezelStandaloneGlassView.bezelEarStandaloneMode = useFlatFilletShape;
    self.bezelStandaloneGlassView.bezelEarHeight = 0.0;
    self.bezelStandaloneGlassView.cornerRadius = useFlatFilletShape ? topR : (totalH * 0.5);
    self.bezelStandaloneGlassView.bezelEarCornerRadius = topR;
    self.bezelStandaloneGlassView.bezelEarFilletRadius = filletR;
    self.bezelStandaloneGlassView.frame = NSMakeRect(0.0, 0.0, winF.size.width, winF.size.height);

    CGRect hudRect = CGRectMake(filletR, 0.0, earW, totalH);
    self.bezelStandaloneHUDLocalFrame = hudRect;
    self.bezelStandaloneHUDLayer.revealProgress = progress;
    [self.bezelStandaloneHUDLayer layoutForEarRect:hudRect darkAppearance:darkAppearance scale:scale];

    // Dynamically enable mouse events ONLY while visible (> 0.05) AND hosting an interactive control
    // (Volume/Brightness/Backlight scrub bar or Mic Mute / Download -> Drop Shelf action pill).
    BOOL interactiveNow = (progress > 0.05 && [self.bezelStandaloneHUDLayer hasInteractiveControl]);
    if (self.bezelStandaloneWindow.ignoresMouseEvents == interactiveNow) {
        self.bezelStandaloneWindow.ignoresMouseEvents = !interactiveNow;
    }

    if (!self.bezelStandaloneWindow.isVisible) {
        [self.bezelStandaloneWindow orderFrontRegardless];
        [self.bezelStandaloneGlassView refreshOptics];
    }
}

- (void)systemHUDMonitor:(DKSystemHUDMonitor *)monitor didReceiveEvent:(DKSystemHUDEvent *)event {
    (void)monitor;
    if (!event || !self.model.preferences.showBezelHUD || self.systemAsleepOrLocked) return;

    // Layer 2: Persistent Live Activities (Live Mic privacy indicator & Active Downloads / Finder copy).
    // Layer 2 yields immediately to any Layer 1 transient event (Volume / Brightness / Input / Bluetooth / Battery)
    // and smoothly resumes as soon as the transient dismiss timer expires.
    if (event.kind == DKSystemHUDKindMicActivity) {
        if (event.persistent || event.displayDuration <= 0.05) {
            self.activeLiveMicEvent = event.persistent ? [event copy] : nil;
            if (!self.showingTransientBezelEvent) {
                [self reconcileLiveBezelActivityAfterTransient];
            }
            return;
        }
        // Timed Settings preview of Mic HUD -> fall through to Layer 1 transient banner
    }

    if (event.kind == DKSystemHUDKindDownloadActivity) {
        if (event.persistent) {
            self.activeLiveDownloadEvent = [event copy];
            if (!self.showingTransientBezelEvent) {
                if (self.bezelLiveActivityAmbientStartSec <= 0.0) {
                    self.bezelLiveActivityAmbientStartSec = CACurrentMediaTime();
                }
                [self applyBezelHUDEventToLayers:self.activeLiveDownloadEvent];
                [self setBezelHUDVisible:YES];
                [self scheduleFullscreenBezelCompactionTimerIfNeeded];
                [self wakeupAnimationLoop];
            }
            return;
        }
        self.activeLiveDownloadEvent = nil;
        if (!event.activeFlag && event.displayDuration <= 0.01) {
            // Cancelled / ended without a completion banner
            if (!self.showingTransientBezelEvent) {
                [self reconcileLiveBezelActivityAfterTransient];
            }
            return;
        }
        // Download completed -> fall through to Layer 1 transient 5s banner with clickable Drop Shelf pill!
    }

    // Layer 1: Transient Events (Volume, Brightness, Backlight, Input Source, Caps Lock, Bluetooth, Battery, Download Done)
    self.showingTransientBezelEvent = YES;
    self.bezelLiveActivityAmbientStartSec = 0.0;
    [self.bezelFullscreenCompactTimer invalidate];
    self.bezelFullscreenCompactTimer = nil;
    [self applyBezelHUDEventToLayers:event];
    [self setBezelHUDVisible:YES];
    [self wakeupAnimationLoop];
    NSTimeInterval delay = (event.displayDuration > 0.05) ? event.displayDuration : MAX(0.2, self.bezelHUDDismissDelay);
    [self scheduleBezelHUDDismissAfterDelay:delay];
}

- (void)previewBezelHUDKind:(DKSystemHUDKind)kind
                      value:(float)value
                      muted:(BOOL)muted
                  direction:(NSInteger)direction {
    if (!self.model.preferences.showBezelHUD) {
        self.model.preferences.showBezelHUD = YES;
        [self.model.preferences save];
    }
    [self.systemHUDMonitor injectTestEventOfKind:kind value:value muted:muted direction:direction];
}

@end
