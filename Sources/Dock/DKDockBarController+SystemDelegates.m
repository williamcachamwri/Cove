#import "DKDockBarController+Private.h"

@implementation DKDockBarController (SystemDelegates)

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

- (void)dockModelDidUpdateIcons:(DKDockModel *)model {
    (void)model;
    [self relayoutImmediate];
}

- (void)dockModel:(DKDockModel *)model folderTileDidReceiveNewFiles:(DKTile *)tile {
    (void)model;
    (void)tile;
    [self wakeupAnimationLoop];
}

- (void)dockModel:(DKDockModel *)model applicationDidBecomeBackgroundWithPID:(pid_t)pid {
    (void)model;
    if (pid <= 0) return;
    // If a menu-bar app demoted Regular -> Accessory right after minimizing its Settings window
    // while minimizeToApplication is ON, its Dock icon vanished: immediately materialize minimized
    // window thumbnail tiles on Cove's Dock so the window is never stranded or lost!
    NSArray<DKMinimizedWindowEntry *> *entries = [self.windowMinimizeManager entriesForPID:pid];
    if (entries.count == 0) return;
    NSString *bid = entries.firstObject.bundleIdentifier;
    DKTile *appTile = [self activeDockAppTileForPID:pid bundleIdentifier:bid];
    if (appTile != nil) return;
    BOOL addedAny = NO;
    for (DKMinimizedWindowEntry *entry in entries) {
        if ([self.model minimizedWindowTileForWindowID:entry.windowID]) continue;
        [self.model addOrUpdateMinimizedWindowTileWithWindowID:entry.windowID
                                                      ownerPID:entry.ownerPID
                                              bundleIdentifier:entry.bundleIdentifier
                                                         title:entry.windowTitle
                                                     thumbnail:entry.thumbnailImage
                                                       appIcon:entry.appIcon
                                          hiddenWhileAnimating:entry.animating
                                                      animated:YES];
        addedAny = YES;
    }
    if (addedAny) {
        [self wakeupAnimationLoop];
        [self relayoutImmediate];
    }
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

    // Feed live Finder AXProgressValue copy/transfer progress into the Dock Notch Layer 2 Download/Copy Activity
    NSNumber *finderProg = self.liveProgressByBundleID[@"com.apple.finder"] ?: self.liveProgressByTitle[@"Finder"];
    if (finderProg) {
        double v = finderProg.doubleValue;
        BOOL valid = (!isnan(v) && !isinf(v) && v >= 0.0 && v < 1.0);
        [self.systemHUDMonitor updateFinderCopyProgress:(valid ? v : 0.0) active:valid];
    } else {
        [self.systemHUDMonitor updateFinderCopyProgress:0.0 active:NO];
    }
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

- (NSSet<NSNumber *> *)actionsParkedWindowIDs:(DKActions *)actions {
    (void)actions;
    return [self.windowMinimizeManager snapshotParkedWindowIDs];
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

- (nullable DKTile *)activeDockAppTileForPID:(pid_t)pid bundleIdentifier:(nullable NSString *)bundleID {
    DKTile *byPID = (pid > 0) ? [self.model tileForPID:pid] : nil;
    if (byPID && !byPID.exiting &&
        (byPID.kind == DKTileKindApplication || byPID.kind == DKTileKindAppGroup)) {
        return byPID;
    }
    if (bundleID.length > 0) {
        DKTile *byBID = [self.model tileForBundleIdentifier:bundleID];
        if (byBID && !byBID.exiting &&
            (byBID.kind == DKTileKindApplication || byBID.kind == DKTileKindAppGroup)) {
            return byBID;
        }
    }
    return nil;
}

- (BOOL)shouldUseMinimizedWindowTileForEntry:(DKMinimizedWindowEntry *)entry {
    if (!entry) return NO;
    if (!self.model.preferences.minimizeToApplication) return YES;
    // Even with minimizeToApplication ON, menu-bar (Accessory) apps have no icon on the Dock:
    // always materialize a dedicated minimized window thumbnail tile (matching Dock.app!).
    DKTile *appTile = [self activeDockAppTileForPID:entry.ownerPID bundleIdentifier:entry.bundleIdentifier];
    return (appTile == nil);
}

- (BOOL)windowMinimizeManager:(DKWindowMinimizeManager *)manager
    minimizesIntoAppTileForEntry:(DKMinimizedWindowEntry *)entry {
    (void)manager;
    return ![self shouldUseMinimizedWindowTileForEntry:entry];
}

- (void)windowMinimizeManager:(DKWindowMinimizeManager *)manager
    didUpdateAnimationProgress:(float)progress
                   forWindowID:(CGWindowID)windowID {
    (void)manager;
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
    if ([self shouldUseMinimizedWindowTileForEntry:entry]) {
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
    BOOL useMinimizedTile = [self shouldUseMinimizedWindowTileForEntry:entry];
    DKTile *targetTile = nil;
    if (useMinimizedTile) {
        targetTile = [self.model minimizedWindowTileForWindowID:entry.windowID];
    } else {
        targetTile = [self activeDockAppTileForPID:entry.ownerPID bundleIdentifier:entry.bundleIdentifier];
        if (!targetTile) {
            targetTile = [self.model minimizedWindowTileForWindowID:entry.windowID];
        }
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

    if (targetTile.kind == DKTileKindMinimizedWindow) {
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
    [self syncBezelHUDMonitorState];
    [self syncPrivacyShieldState];
    [self syncStockDockSuppressionState];
    [self syncZAppsControllerState];
    [self retargetDisplayLinkForScreen:[self targetScreen]];
    [self.model refreshRecentsVisibilityAnimated:YES];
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

- (BOOL)actionsDidRequestToggleZAppsLauncher:(DKActions *)actions {
    (void)actions;
    [self.windowPreviewController dismissAnimated:YES];
    [self.calendarPeekController dismissAnimated:YES];
    [self.weatherPeekController dismissAnimated:YES];
    [self.stackController dismiss];
    [self.appGroupController dismissAnimated:YES];
    [self.labelWindow hideTooltip];
    [self.zappsController toggleFromDockClick];
    return YES;
}

- (void)actionsWillActivateOtherTile:(DKActions *)actions {
    (void)actions;
    if (self.zappsController.isVisible) {
        [self.zappsController dismissAnimated:YES];
    }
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

static const NSTimeInterval DKSpringBlinkInterval = 0.075;
static const NSUInteger DKSpringBlinkSteps = 6;

- (void)cancelSpringLoading {
    [self.springTargetTile.layer clearSpringLoadProgress];
    [self.springHoverTimer invalidate];
    self.springHoverTimer = nil;
    [self.springBlinkTimer invalidate];
    self.springBlinkTimer = nil;
    if (self.springTargetTile) {
        [self.springTargetTile.layer setPressedDimmed:NO animated:NO];
        if (self.springTargetTile.identifier) self.iconGlassViews[self.springTargetTile.identifier].appIconPressed = NO;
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
    // Follow the existing dwell and three blinks without another timer.
    [tile.layer showSpringLoadProgressForDuration:delay + DKSpringBlinkSteps * DKSpringBlinkInterval];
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
    self.springBlinkTimer = [NSTimer scheduledTimerWithTimeInterval:DKSpringBlinkInterval repeats:YES block:^(NSTimer * _Nonnull timer) {
        __strong typeof(weakSelf) s = weakSelf;
        __strong DKTile *t = weakTile;
        if (!s || !t || t != s.springTargetTile) {
            [timer invalidate];
            return;
        }
        s.springBlinkStep++;
        BOOL dim = (s.springBlinkStep % 2 == 1);
        [t.layer setPressedDimmed:dim animated:NO];
        if (t.identifier) s.iconGlassViews[t.identifier].appIconPressed = dim;
        if (s.springBlinkStep >= DKSpringBlinkSteps) { // 3 full on/off blinks
            [timer invalidate];
            s.springBlinkTimer = nil;
            [t.layer setPressedDimmed:NO animated:NO];
            if (t.identifier) s.iconGlassViews[t.identifier].appIconPressed = NO;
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
    [tile.layer clearSpringLoadProgress];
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
        if (t.layer.hidden || t.exiting || t.hiddenForMinimizeAnimation) continue;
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
    BOOL ripple = self.model.preferences.glassRipple && !NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
    [self layoutKeyboardFocusForTile:t animate:ripple];
    if (ripple) [self wakeupAnimationLoop];
    DKTileAccessibilityElement *axEl = [self accessibilityElementForTile:t];
    NSAccessibilityPostNotification(axEl, NSAccessibilityFocusedUIElementChangedNotification);
}

// Auto-show, bounce and widget reveals can move a focused tile without changing
// focus. Track its live frame without posting repeated VoiceOver notifications.
- (void)layoutKeyboardFocusForTile:(DKTile *)t animate:(BOOL)animate {
    CALayer *ring = self.keyboardFocusRingLayer;
    CGRect f = CGRectInset(t.currentFrame, -3.0, -3.0);
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (animate && !ring.hidden && !CGRectIsEmpty(t.currentFrame)) {
        CGPoint current = (ring.presentationLayer ?: ring).position;
        CGPoint target = CGPointMake(CGRectGetMidX(f), CGRectGetMidY(f));
        // An additive offset preserves tracking when the tile itself moves.
        CABasicAnimation *slide = [CABasicAnimation animationWithKeyPath:@"position"];
        slide.additive = YES;
        slide.fromValue = [NSValue valueWithPoint:NSMakePoint(current.x - target.x, current.y - target.y)];
        slide.toValue = [NSValue valueWithPoint:NSZeroPoint];
        slide.duration = 0.16;
        slide.timingFunction = [CAMediaTimingFunction functionWithControlPoints:0.18 :0.85 :0.24 :1];
        [ring addAnimation:slide forKey:@"dkFocusSlide"];
    }
    ring.frame = f;
    ring.cornerRadius = MAX(8.0, MIN(f.size.width, f.size.height) * 0.24);
    ring.hidden = CGRectIsEmpty(t.currentFrame);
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
}

- (void)focusDockWithKeyboard {
    NSArray<DKTile *> *tiles = [self focusableTiles];
    if (tiles.count == 0) return;

    [self.autoHideGraceTimer invalidate];
    self.autoHideGraceTimer = nil;
    [self cancelHoverOverlayTimers];
    self.pointerAtKeyboardFocus = NSEvent.mouseLocation;
    self.typeAhead = nil;
    self.keyboardFocusActive = YES;
    self.dontAcceptMouseEnterExit = YES;
    if ([self effectiveAutoHideEnabled] && !self.autoHideRevealed) {
        [self startAutoShow];
    }
    if (!self.focusedTile || ![tiles containsObject:self.focusedTile]) {
        self.focusedTile = tiles.firstObject;
    }
    [self.dockWindow makeFirstResponder:self.hostView];
    if (self.dockWindow.isVisible) [self.dockWindow makeKeyWindow];
    [self updateKeyboardFocusVisual];
}

- (void)clearKeyboardFocus {
    if (!self.keyboardFocusActive && !self.focusedTile) return;
    self.keyboardFocusActive = NO;
    self.dontAcceptMouseEnterExit = NO;
    self.focusedTile = nil;
    self.typeAhead = nil;
    self.keyboardFocusRingLayer.hidden = YES;
    [self.keyboardFocusRingLayer removeAnimationForKey:@"dkFocusSlide"];
    if (self.dockWindow.isKeyWindow) [self.dockWindow resignKeyWindow];
    if (self.reflectionLayer && !self.systemAsleepOrLocked) [self wakeupAnimationLoop];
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
    BOOL previous = isBottom ? kc == 123 : kc == 126;
    BOOL next = isBottom ? kc == 124 : kc == 125;
    BOOL tab = kc == 48 && !(mods & (NSEventModifierFlagControl | NSEventModifierFlagCommand | NSEventModifierFlagOption));
    if (previous || next || tab || kc == 115 || kc == 119) {
        self.typeAhead = nil;
        if (kc == 115 || kc == 119) {
            self.focusedTile = kc == 115 ? tiles.firstObject : tiles.lastObject;
        } else {
            BOOL reverse = tab ? (mods & NSEventModifierFlagShift) != 0 : previous;
            if (!tab && isBottom && NSApp.userInterfaceLayoutDirection == NSUserInterfaceLayoutDirectionRightToLeft) {
                reverse = !reverse;
            }
            NSUInteger step = reverse ? tiles.count - 1 : 1;
            for (NSUInteger i = 0; i < tiles.count; ++i) {
                idx = (idx + step) % tiles.count;
                if ((mods & NSEventModifierFlagOption) && !tiles[idx].running) continue;
                self.focusedTile = tiles[idx];
                break;
            }
        }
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
    if (mods & (NSEventModifierFlagCommand | NSEventModifierFlagControl | NSEventModifierFlagOption)) return NO;
    NSString *key = event.charactersIgnoringModifiers;
    if (event.timestamp - self.lastTypeTime > 0.85) self.typeAhead = nil;
    NSString *prefix = self.typeAhead ?: @"";
    if (kc == 51) {
        if (!prefix.length) return NO;
        NSRange last = [prefix rangeOfComposedCharacterSequenceAtIndex:prefix.length - 1];
        prefix = [prefix substringToIndex:last.location];
    } else if (key.length && [key rangeOfCharacterFromSet:NSCharacterSet.alphanumericCharacterSet].location != NSNotFound) {
        // A repeated initial cycles through matches, e.g. Safari → Settings.
        if ([prefix caseInsensitiveCompare:key] != NSOrderedSame) {
            prefix = [prefix stringByAppendingString:key];
        }
    } else {
        return NO;
    }
    self.lastTypeTime = event.timestamp;
    self.typeAhead = prefix;
    if (!prefix.length) return YES;
    BOOL cycle = kc != 51 && [prefix caseInsensitiveCompare:key] == NSOrderedSame;
    for (NSUInteger i = 0; i < tiles.count; ++i) {
        DKTile *candidate = tiles[(idx + i + (cycle ? 1 : 0)) % tiles.count];
        if ([candidate.label rangeOfString:prefix options:NSAnchoredSearch | NSCaseInsensitiveSearch |
                                                  NSDiacriticInsensitiveSearch | NSWidthInsensitiveSearch].location != NSNotFound) {
            self.focusedTile = candidate;
            [self updateKeyboardFocusVisual];
            break;
        }
    }
    return YES;
}

@end
