#import "DKDockModel.h"

static const NSUInteger kMaxRecentApps = 3;

@interface DKDockModel ()
@property (nonatomic, strong, readwrite) DKPreferences *preferences;
@property (nonatomic, strong, readwrite) DKTrashMonitor *trashMonitor;
@property (nonatomic, assign, readwrite) BOOL observeSystem;

@property (nonatomic, strong, readwrite) DKTile *finderTile;
@property (nonatomic, strong, readwrite) DKTile *mainSeparatorTile;
@property (nonatomic, strong, readwrite, nullable) DKTile *recentSeparatorTile;
@property (nonatomic, strong, readwrite) DKTile *trashTile;

@property (nonatomic, strong) NSMutableArray<DKTile *> *pinnedAppTiles;
@property (nonatomic, strong) NSMutableArray<DKTile *> *runningUnpinnedTiles;
@property (nonatomic, strong) NSMutableArray<DKTile *> *recentAppTiles;
@property (nonatomic, strong) NSMutableArray<DKTile *> *otherTiles;
@property (nonatomic, strong) NSMutableArray<DKTile *> *minimizedWindowTiles;
@property (nonatomic, strong) NSMutableSet<NSNumber *> *minimizedHiddenPIDs;
@property (nonatomic, strong) NSMutableArray<DKTile *> *composedTiles;
@property (nonatomic, strong, nullable) NSTimer *calendarTimer;
@property (nonatomic, strong, nullable) NSTimer *clockTimer;
@property (nonatomic, assign) BOOL liveClockPaused;
@property (nonatomic, assign) NSInteger lastCalendarDay;
@end

@implementation DKDockModel

- (instancetype)initWithPreferences:(DKPreferences *)preferences
                       trashMonitor:(nullable DKTrashMonitor *)trashMonitor
                      observeSystem:(BOOL)observeSystem {
    self = [super init];
    if (self) {
        _preferences = preferences;
        _trashMonitor = trashMonitor ?: [[DKTrashMonitor alloc] initWithTrashPath:nil readSystemDockFlag:observeSystem];
        _observeSystem = observeSystem;

        _pinnedAppTiles = [NSMutableArray array];
        _runningUnpinnedTiles = [NSMutableArray array];
        _recentAppTiles = [NSMutableArray array];
        _otherTiles = [NSMutableArray array];
        _minimizedWindowTiles = [NSMutableArray array];
        _minimizedHiddenPIDs = [NSMutableSet set];
        _composedTiles = [NSMutableArray array];
        _lastCalendarDay = [NSCalendar.currentCalendar component:NSCalendarUnitDay fromDate:NSDate.date];

        // Finder tile (always index 0, non-removable, matching DOCKDesktopTile)
        _finderTile = [[DKTile alloc] initWithKind:DKTileKindApplication];
        _finderTile.identifier = @"com.apple.finder";
        _finderTile.bundleIdentifier = @"com.apple.finder";
        _finderTile.path = @"/System/Library/CoreServices/Finder.app";
        _finderTile.label = [NSFileManager.defaultManager displayNameAtPath:_finderTile.path] ?: @"Finder";
        _finderTile.isFinder = YES;
        _finderTile.pinned = YES;
        _finderTile.running = YES;
        _finderTile.festiveFinderEnabled = preferences.festiveFinderIcon;

        // Main separator (0.45 * tileSize)
        _mainSeparatorTile = [[DKTile alloc] initWithKind:DKTileKindSeparator];
        _mainSeparatorTile.identifier = @"dk.separator.main";

        // Trash tile (always last, non-removable, matching DOCKTrashTile)
        _trashTile = [[DKTile alloc] initWithKind:DKTileKindTrash];
        _trashTile.identifier = @"dk.trash";
        _trashTile.path = [NSHomeDirectory() stringByAppendingPathComponent:@".Trash"];
        _trashTile.label = NSLocalizedString(@"Trash", @"Trash tile tooltip");
        _trashTile.pinned = YES;

        [self rebuildFromPreferences];
    }
    return self;
}

- (void)dealloc {
    [self stop];
}

- (NSArray<DKTile *> *)allTiles {
    return [self.composedTiles copy];
}

- (void)start {
    __weak typeof(self) weakSelf = self;
    self.trashMonitor.onChange = ^(BOOL isFull) {
        __strong typeof(weakSelf) s = weakSelf;
        if (!s) return;
        [s.trashTile refreshIconForDarkAppearance:s.darkAppearance trashFull:isFull];
        if ([s.delegate respondsToSelector:@selector(dockModelDidUpdateIcons:)]) {
            [s.delegate dockModelDidUpdateIcons:s];
        }
    };
    [self.trashMonitor start];

    if (self.observeSystem) {
        NSNotificationCenter *wc = NSWorkspace.sharedWorkspace.notificationCenter;
        [wc addObserver:self selector:@selector(workspaceWillLaunch:) name:NSWorkspaceWillLaunchApplicationNotification object:nil];
        [wc addObserver:self selector:@selector(workspaceDidLaunch:) name:NSWorkspaceDidLaunchApplicationNotification object:nil];
        [wc addObserver:self selector:@selector(workspaceDidTerminate:) name:NSWorkspaceDidTerminateApplicationNotification object:nil];
        [wc addObserver:self selector:@selector(workspaceDidHideOrUnhide:) name:NSWorkspaceDidHideApplicationNotification object:nil];
        [wc addObserver:self selector:@selector(workspaceDidHideOrUnhide:) name:NSWorkspaceDidUnhideApplicationNotification object:nil];
        [wc addObserver:self selector:@selector(workspaceDidActivate:) name:NSWorkspaceDidActivateApplicationNotification object:nil];
        [wc addObserver:self selector:@selector(workspaceVolumesChanged:) name:NSWorkspaceDidMountNotification object:nil];
        [wc addObserver:self selector:@selector(workspaceVolumesChanged:) name:NSWorkspaceDidUnmountNotification object:nil];
        [self syncRunningApplications];
    }

    // Refresh live Calendar icon every 60s (immediate midnight rollover & locale changes) + broken tile check
    self.calendarTimer = [NSTimer scheduledTimerWithTimeInterval:60.0 repeats:YES block:^(NSTimer * _Nonnull timer) {
        (void)timer;
        __strong typeof(weakSelf) s = weakSelf;
        if (!s) return;
        NSInteger day = [NSCalendar.currentCalendar component:NSCalendarUnitDay fromDate:NSDate.date];
        if (day != s.lastCalendarDay) {
            s.lastCalendarDay = day;
            [s refreshClockAndCalendarIcons];
        }
        [s checkBrokenPinnedTiles];
    }];

    [self updateLiveClockTimer];
    [self refreshAllIcons];
}

- (void)stop {
    [self.trashMonitor stop];
    [self.calendarTimer invalidate];
    self.calendarTimer = nil;
    [self.clockTimer invalidate];
    self.clockTimer = nil;
    if (self.observeSystem) {
        [NSWorkspace.sharedWorkspace.notificationCenter removeObserver:self];
    }
}

- (void)workspaceVolumesChanged:(NSNotification *)note {
    (void)note;
    [self checkBrokenPinnedTiles];
}

- (BOOL)hasClockTilePresent {
    for (DKTile *t in self.composedTiles) {
        if ([t.bundleIdentifier isEqualToString:@"com.apple.clock"]) return YES;
        if (t.kind == DKTileKindAppGroup) {
            for (DKTileRecord *rec in t.groupItems) {
                if ([rec.bundleIdentifier isEqualToString:@"com.apple.clock"]) return YES;
            }
        }
    }
    return NO;
}

- (void)setLiveClockPaused:(BOOL)paused {
    if (_liveClockPaused == paused) return;
    _liveClockPaused = paused;
    [self updateLiveClockTimer];
    if (!paused) {
        [self refreshClockAndCalendarIcons];
    }
}

- (void)updateLiveClockTimer {
    BOOL shouldRun = !self.liveClockPaused && [self hasClockTilePresent];
    if (!shouldRun) {
        [self.clockTimer invalidate];
        self.clockTimer = nil;
        return;
    }
    if (self.clockTimer && self.clockTimer.isValid) return;
    __weak typeof(self) weakSelf = self;
    self.clockTimer = [NSTimer scheduledTimerWithTimeInterval:1.0 repeats:YES block:^(NSTimer * _Nonnull timer) {
        (void)timer;
        __strong typeof(weakSelf) s = weakSelf;
        if (!s || s.liveClockPaused) return;
        BOOL updated = NO;
        for (DKTile *t in s.composedTiles) {
            if ([t.bundleIdentifier isEqualToString:@"com.apple.clock"]) {
                [t refreshIconForDarkAppearance:s.darkAppearance trashFull:s.trashMonitor.isTrashFull];
                updated = YES;
            } else if (t.kind == DKTileKindAppGroup) {
                for (DKTileRecord *rec in t.groupItems) {
                    if ([rec.bundleIdentifier isEqualToString:@"com.apple.clock"]) {
                        [t refreshIconForDarkAppearance:s.darkAppearance trashFull:s.trashMonitor.isTrashFull];
                        updated = YES;
                        break;
                    }
                }
            }
        }
        if (updated && [s.delegate respondsToSelector:@selector(dockModelDidUpdateIcons:)]) {
            [s.delegate dockModelDidUpdateIcons:s];
        }
    }];
}

- (void)refreshClockAndCalendarIcons {
    BOOL updated = NO;
    for (DKTile *t in self.composedTiles) {
        if ([t.bundleIdentifier isEqualToString:@"com.apple.iCal"] ||
            [t.bundleIdentifier isEqualToString:@"com.apple.clock"]) {
            [t refreshIconForDarkAppearance:self.darkAppearance trashFull:self.trashMonitor.isTrashFull];
            updated = YES;
        }
    }
    if (updated && [self.delegate respondsToSelector:@selector(dockModelDidUpdateIcons:)]) {
        [self.delegate dockModelDidUpdateIcons:self];
    }
}

- (void)checkBrokenPinnedTiles {
    BOOL changed = NO;
    for (DKTile *t in self.composedTiles) {
        if (!t.pinned || t.isFinder) continue;
        if (t.kind != DKTileKindApplication && t.kind != DKTileKindFolder && t.kind != DKTileKindFile) continue;
        if (t.path.length == 0) continue;
        BOOL exists = [NSFileManager.defaultManager fileExistsAtPath:t.path];
        if (!exists && t.kind == DKTileKindApplication && t.bundleIdentifier.length > 0) {
            exists = ([NSWorkspace.sharedWorkspace URLForApplicationWithBundleIdentifier:t.bundleIdentifier] != nil);
        }
        BOOL shouldBeBroken = (!exists && !t.running);
        if (t.broken != shouldBeBroken) {
            [t refreshIconForDarkAppearance:self.darkAppearance trashFull:self.trashMonitor.isTrashFull];
            changed = YES;
        }
    }
    if (changed && [self.delegate respondsToSelector:@selector(dockModelDidUpdateIcons:)]) {
        [self.delegate dockModelDidUpdateIcons:self];
    }
}

- (void)rebuildFromPreferences {
    [self.pinnedAppTiles removeAllObjects];
    [self.otherTiles removeAllObjects];

    for (DKTileRecord *rec in self.preferences.persistentApps) {
        if ([rec.bundleIdentifier isEqualToString:@"com.apple.finder"]) continue;
        DKTile *t = [DKTile tileFromRecord:rec];
        t.pinned = YES;
        [self.pinnedAppTiles addObject:t];
    }

    for (DKTileRecord *rec in self.preferences.persistentOthers) {
        DKTile *t = [DKTile tileFromRecord:rec];
        t.pinned = YES;
        [self.otherTiles addObject:t];
    }

    if (self.observeSystem) {
        [self syncRunningApplications];
    } else {
        [self recomposeTilesAndNotifyAnimate:NO];
    }
}

- (void)recomposeTilesAndNotifyAnimate:(BOOL)animate {
    [self.composedTiles removeAllObjects];
    [self.composedTiles addObject:self.finderTile];
    [self.composedTiles addObjectsFromArray:self.pinnedAppTiles];

    // Running unpinned apps + recents section (when showRecents is ON or unpinned running apps exist)
    NSMutableArray<DKTile *> *middleApps = [NSMutableArray array];
    [middleApps addObjectsFromArray:self.runningUnpinnedTiles];
    if (self.preferences.showRecents) {
        for (DKTile *r in self.recentAppTiles) {
            if (middleApps.count >= kMaxRecentApps + self.runningUnpinnedTiles.count) break;
            [middleApps addObject:r];
        }
    }

    if (middleApps.count > 0) {
        if (!self.recentSeparatorTile) {
            self.recentSeparatorTile = [[DKTile alloc] initWithKind:DKTileKindRecentSeparator];
            self.recentSeparatorTile.identifier = @"dk.separator.recent";
        }
        [self.composedTiles addObject:self.recentSeparatorTile];
        [self.composedTiles addObjectsFromArray:middleApps];
    } else {
        self.recentSeparatorTile = nil;
    }

    [self.composedTiles addObject:self.mainSeparatorTile];
    [self.composedTiles addObjectsFromArray:self.otherTiles];
    [self.composedTiles addObjectsFromArray:self.minimizedWindowTiles];
    [self.composedTiles addObject:self.trashTile];

    // Update target positionUnit on every tile (cumulative scale * squeeze)
    float unit = 0.0f;
    double nowMs = CACurrentMediaTime() * 1000.0;
    for (DKTile *t in self.composedTiles) {
        if (animate && t.positionUnitAnim.now > 0.0f && fabsf(t.positionUnitAnim.now - unit) > 0.001f) {
            [t animatePositionUnitTo:unit atMs:nowMs durationMs:DK_MOVE_SPEED_MS];
        } else {
            [t setPositionUnitImmediate:unit];
        }
        unit += t.scaleAnim.to * t.squeezeAnim.to;
    }

    [self updateLiveClockTimer];

    if ([self.delegate respondsToSelector:@selector(dockModelDidChangeTiles:animate:)]) {
        [self.delegate dockModelDidChangeTiles:self animate:animate];
    }
}

- (void)refreshAllIcons {
    BOOL dark = self.darkAppearance;
    BOOL full = self.trashMonitor.isTrashFull;
    self.finderTile.festiveFinderEnabled = self.preferences.festiveFinderIcon;
    for (DKTile *t in self.composedTiles) {
        [t refreshIconForDarkAppearance:dark trashFull:full];
    }
}

- (void)setDarkAppearance:(BOOL)darkAppearance {
    if (_darkAppearance == darkAppearance) return;
    _darkAppearance = darkAppearance;
    [self.trashTile refreshIconForDarkAppearance:darkAppearance trashFull:self.trashMonitor.isTrashFull];
    [self.finderTile refreshIconForDarkAppearance:darkAppearance trashFull:self.trashMonitor.isTrashFull];
    for (DKTile *t in self.pinnedAppTiles) {
        if (t.kind == DKTileKindAppGroup) {
            [t refreshIconForDarkAppearance:darkAppearance trashFull:self.trashMonitor.isTrashFull];
        }
    }
}

#pragma mark - Live NSWorkspace Process Tracking

- (BOOL)shouldDisplayRunningApplication:(NSRunningApplication *)app {
    if (!app || app.isTerminated) return NO;
    if (app.activationPolicy != NSApplicationActivationPolicyRegular) return NO;
    if ([app.bundleIdentifier isEqualToString:NSBundle.mainBundle.bundleIdentifier]) return NO;
    return YES;
}

- (BOOL)shouldDimTileForHiddenApp:(NSRunningApplication *)app {
    if (!app || !app.isHidden) return NO;
    // Matches Dock.app: hidden icons only dim when com.apple.dock showhidden=YES,
    // and never when DockClone hides an app strictly to animate window minimize.
    if (!self.preferences.showHidden) return NO;
    return ![self.minimizedHiddenPIDs containsObject:@(app.processIdentifier)];
}

- (void)setPID:(pid_t)pid hiddenByMinimize:(BOOL)hiddenByMinimize {
    if (pid <= 0) return;
    if (hiddenByMinimize) {
        [self.minimizedHiddenPIDs addObject:@(pid)];
    } else {
        [self.minimizedHiddenPIDs removeObject:@(pid)];
    }
    NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
    DKTile *tile = [self tileForPID:pid];
    if (!tile && app.bundleIdentifier.length > 0) {
        tile = [self tileForBundleIdentifier:app.bundleIdentifier];
    }
    if (tile) {
        tile.hiddenApp = (app && app.isHidden && ![self.minimizedHiddenPIDs containsObject:@(pid)]);
        tile.layer.dimmedForHiddenApp = [self shouldDimTileForHiddenApp:app];
    }
}

- (void)syncRunningApplications {
    NSArray<NSRunningApplication *> *running = NSWorkspace.sharedWorkspace.runningApplications;

    // Reset running flags on pinned apps
    self.finderTile.running = YES;
    self.finderTile.hiddenApp = NO;
    self.finderTile.layer.dimmedForHiddenApp = NO;
    for (DKTile *t in self.pinnedAppTiles) {
        t.running = NO;
        t.processPID = 0;
        t.hiddenApp = NO;
        t.layer.dimmedForHiddenApp = NO;
    }

    NSMutableDictionary<NSString *, DKTile *> *existingUnpinned = [NSMutableDictionary dictionary];
    for (DKTile *t in self.runningUnpinnedTiles) {
        if (t.bundleIdentifier) existingUnpinned[t.bundleIdentifier] = t;
    }
    NSMutableArray<DKTile *> *nextUnpinned = [NSMutableArray array];

    for (NSRunningApplication *app in running) {
        if (![self shouldDisplayRunningApplication:app]) continue;
        NSString *bid = app.bundleIdentifier;
        if ([bid isEqualToString:@"com.apple.finder"]) {
            self.finderTile.processPID = app.processIdentifier;
            self.finderTile.running = YES;
            self.finderTile.hiddenApp = app.isHidden && ![self.minimizedHiddenPIDs containsObject:@(app.processIdentifier)];
            self.finderTile.layer.dimmedForHiddenApp = [self shouldDimTileForHiddenApp:app];
            continue;
        }

        // Check pinned apps & App Groups (a running member app lights up its group's indicator dot!)
        DKTile *matched = nil;
        DKTile *matchedGroup = nil;
        for (DKTile *t in self.pinnedAppTiles) {
            if (t.kind == DKTileKindAppGroup) {
                for (DKTileRecord *member in t.groupItems) {
                    if ((bid.length > 0 && [member.bundleIdentifier isEqualToString:bid]) ||
                        (app.bundleURL.path.length > 0 && [member.path isEqualToString:app.bundleURL.path])) {
                        matchedGroup = t;
                        break;
                    }
                }
                continue;
            }
            if ((bid.length > 0 && [t.bundleIdentifier isEqualToString:bid]) ||
                (app.bundleURL.path.length > 0 && [t.path isEqualToString:app.bundleURL.path])) {
                matched = t;
                break;
            }
        }
        if (matched) {
            matched.running = YES;
            matched.processPID = app.processIdentifier;
            matched.hiddenApp = app.isHidden && ![self.minimizedHiddenPIDs containsObject:@(app.processIdentifier)];
            matched.layer.dimmedForHiddenApp = [self shouldDimTileForHiddenApp:app];
            continue;
        }
        if (matchedGroup) {
            matchedGroup.running = YES;
            if (matchedGroup.processPID <= 0) {
                matchedGroup.processPID = app.processIdentifier;
            }
            if (bid.length > 0) {
                [self removeRecentWithBundleID:bid];
            }
            continue;
        }

        // Remove from recents if now actively running
        if (bid.length > 0) {
            [self removeRecentWithBundleID:bid];
        }

        DKTile *unpinned = bid ? existingUnpinned[bid] : nil;
        if (!unpinned) {
            unpinned = [[DKTile alloc] initWithKind:DKTileKindApplication];
            unpinned.bundleIdentifier = bid;
            unpinned.path = app.bundleURL.path;
            unpinned.label = app.localizedName ?: (app.bundleURL.lastPathComponent.stringByDeletingPathExtension ?: @"App");
            unpinned.pinned = NO;
            [unpinned refreshIconForDarkAppearance:self.darkAppearance trashFull:self.trashMonitor.isTrashFull];
        }
        unpinned.running = YES;
        unpinned.processPID = app.processIdentifier;
        unpinned.hiddenApp = app.isHidden && ![self.minimizedHiddenPIDs containsObject:@(app.processIdentifier)];
        unpinned.layer.dimmedForHiddenApp = [self shouldDimTileForHiddenApp:app];
        [nextUnpinned addObject:unpinned];
    }

    self.runningUnpinnedTiles = nextUnpinned;
    [self applyFrontmostApplication:NSWorkspace.sharedWorkspace.frontmostApplication notify:NO];
    [self recomposeTilesAndNotifyAnimate:YES];
}

- (void)applyFrontmostApplication:(nullable NSRunningApplication *)front notify:(BOOL)notify {
    pid_t frontPID = front.processIdentifier;
    NSString *frontBID = front.bundleIdentifier;
    BOOL changed = NO;

    NSArray<DKTile *> *candidates = self.composedTiles.count > 0 ? self.composedTiles : @[self.finderTile];
    for (DKTile *t in candidates) {
        if (t.kind == DKTileKindAppGroup) {
            BOOL memberFront = NO;
            if (t.running && frontBID.length > 0) {
                for (DKTileRecord *member in t.groupItems) {
                    if ([member.bundleIdentifier isEqualToString:frontBID]) {
                        memberFront = YES;
                        break;
                    }
                }
            }
            if (t.activeFrontmost != memberFront) {
                t.activeFrontmost = memberFront;
                t.layer.activeFrontmost = memberFront;
                changed = YES;
            }
            continue;
        }
        if (t.kind != DKTileKindApplication) {
            t.activeFrontmost = NO;
            continue;
        }
        BOOL isFront = t.running &&
            ((frontPID > 0 && t.processPID == frontPID) ||
             (frontBID.length > 0 && [t.bundleIdentifier isEqualToString:frontBID]));
        if (t.activeFrontmost != isFront) {
            t.activeFrontmost = isFront;
            t.layer.activeFrontmost = isFront;
            changed = YES;
        }
    }
    // Also update pinned + running unpinned arrays before recompose
    for (DKTile *t in self.pinnedAppTiles) {
        if (t.kind == DKTileKindAppGroup) {
            BOOL memberFront = NO;
            if (t.running && frontBID.length > 0) {
                for (DKTileRecord *member in t.groupItems) {
                    if ([member.bundleIdentifier isEqualToString:frontBID]) {
                        memberFront = YES;
                        break;
                    }
                }
            }
            t.activeFrontmost = memberFront;
            t.layer.activeFrontmost = memberFront;
            continue;
        }
        BOOL isFront = t.running &&
            ((frontPID > 0 && t.processPID == frontPID) ||
             (frontBID.length > 0 && [t.bundleIdentifier isEqualToString:frontBID]));
        t.activeFrontmost = isFront;
        t.layer.activeFrontmost = isFront;
    }
    for (DKTile *t in self.runningUnpinnedTiles) {
        BOOL isFront = t.running &&
            ((frontPID > 0 && t.processPID == frontPID) ||
             (frontBID.length > 0 && [t.bundleIdentifier isEqualToString:frontBID]));
        t.activeFrontmost = isFront;
        t.layer.activeFrontmost = isFront;
    }
    BOOL finderFront = self.finderTile.running &&
        ((frontPID > 0 && self.finderTile.processPID == frontPID) ||
         [frontBID isEqualToString:@"com.apple.finder"]);
    self.finderTile.activeFrontmost = finderFront;
    self.finderTile.layer.activeFrontmost = finderFront;

    if (notify && changed && [self.delegate respondsToSelector:@selector(dockModelDidUpdateIcons:)]) {
        [self.delegate dockModelDidUpdateIcons:self];
    }
}

- (void)workspaceDidActivate:(NSNotification *)note {
    NSRunningApplication *app = note.userInfo[NSWorkspaceApplicationKey] ?: NSWorkspace.sharedWorkspace.frontmostApplication;
    [self applyFrontmostApplication:app notify:YES];
}

- (void)removeRecentWithBundleID:(NSString *)bundleID {
    for (NSInteger i = (NSInteger)self.recentAppTiles.count - 1; i >= 0; --i) {
        if ([self.recentAppTiles[(NSUInteger)i].bundleIdentifier isEqualToString:bundleID]) {
            [self.recentAppTiles removeObjectAtIndex:(NSUInteger)i];
        }
    }
}

- (void)workspaceWillLaunch:(NSNotification *)note {
    NSRunningApplication *app = note.userInfo[NSWorkspaceApplicationKey];
    if (!app || app.activationPolicy != NSApplicationActivationPolicyRegular) return;
    if ([app.bundleIdentifier isEqualToString:NSBundle.mainBundle.bundleIdentifier]) return;

    DKTile *tile = [self tileForBundleIdentifier:app.bundleIdentifier];
    if (!tile && app.bundleIdentifier.length > 0) {
        // Mirror Dock.app: an unpinned app launched via Finder/Spotlight immediately appears
        // in the Dock's running section and bounces until launch completes.
        [self removeRecentWithBundleID:app.bundleIdentifier];
        tile = [[DKTile alloc] initWithKind:DKTileKindApplication];
        tile.bundleIdentifier = app.bundleIdentifier;
        tile.path = app.bundleURL.path;
        tile.label = app.localizedName ?: (app.bundleURL.lastPathComponent.stringByDeletingPathExtension ?: @"App");
        tile.pinned = NO;
        tile.running = NO;
        tile.processPID = app.processIdentifier;
        [tile refreshIconForDarkAppearance:self.darkAppearance trashFull:self.trashMonitor.isTrashFull];
        [self.runningUnpinnedTiles addObject:tile];
        [self recomposeTilesAndNotifyAnimate:YES];
    }
    if (tile && !tile.suppressesLaunchBounce &&
        [self.delegate respondsToSelector:@selector(dockModel:tileDidStartLaunching:)]) {
        [self.delegate dockModel:self tileDidStartLaunching:tile];
    }
}

- (void)workspaceDidLaunch:(NSNotification *)note {
    NSRunningApplication *app = note.userInfo[NSWorkspaceApplicationKey];
    [self syncRunningApplications];
    if (app) {
        DKTile *tile = [self tileForBundleIdentifier:app.bundleIdentifier] ?: [self tileForPID:app.processIdentifier];
        if (tile && [self.delegate respondsToSelector:@selector(dockModel:tileDidFinishLaunching:)]) {
            [self.delegate dockModel:self tileDidFinishLaunching:tile];
        }
    }
}

- (void)workspaceDidTerminate:(NSNotification *)note {
    NSRunningApplication *app = note.userInfo[NSWorkspaceApplicationKey];
    if (app && app.bundleIdentifier.length > 0 && self.preferences.showRecents) {
        // If unpinned regular app quit, move it to Recent Apps (max 3)
        BOOL isPinned = [app.bundleIdentifier isEqualToString:@"com.apple.finder"];
        for (DKTile *t in self.pinnedAppTiles) {
            if (t.kind == DKTileKindAppGroup) {
                for (DKTileRecord *member in t.groupItems) {
                    if ([member.bundleIdentifier isEqualToString:app.bundleIdentifier]) {
                        isPinned = YES;
                        break;
                    }
                }
                if (isPinned) break;
                continue;
            }
            if ([t.bundleIdentifier isEqualToString:app.bundleIdentifier]) {
                isPinned = YES;
                break;
            }
        }
        if (!isPinned && app.bundleURL.path.length > 0 && ![app.bundleIdentifier isEqualToString:NSBundle.mainBundle.bundleIdentifier]) {
            [self removeRecentWithBundleID:app.bundleIdentifier];
            DKTile *recent = [[DKTile alloc] initWithKind:DKTileKindRecentApp];
            recent.bundleIdentifier = app.bundleIdentifier;
            recent.path = app.bundleURL.path;
            recent.label = app.localizedName ?: [NSFileManager.defaultManager displayNameAtPath:recent.path];
            recent.pinned = NO;
            recent.running = NO;
            [recent refreshIconForDarkAppearance:self.darkAppearance trashFull:self.trashMonitor.isTrashFull];
            [self.recentAppTiles insertObject:recent atIndex:0];
            while (self.recentAppTiles.count > kMaxRecentApps) {
                [self.recentAppTiles removeLastObject];
            }
        }
    }
    [self syncRunningApplications];
}

- (void)workspaceDidHideOrUnhide:(NSNotification *)note {
    NSRunningApplication *app = note.userInfo[NSWorkspaceApplicationKey];
    if (!app) return;
    if (!app.isHidden) {
        [self.minimizedHiddenPIDs removeObject:@(app.processIdentifier)];
    }
    DKTile *tile = [self tileForPID:app.processIdentifier] ?: [self tileForBundleIdentifier:app.bundleIdentifier];
    if (tile) {
        tile.hiddenApp = app.isHidden && ![self.minimizedHiddenPIDs containsObject:@(app.processIdentifier)];
        tile.layer.dimmedForHiddenApp = [self shouldDimTileForHiddenApp:app];
    }
}

#pragma mark - Persistence & Mutations

- (void)persistLayout {
    NSMutableArray<DKTileRecord *> *apps = [NSMutableArray arrayWithCapacity:self.pinnedAppTiles.count];
    for (DKTile *t in self.pinnedAppTiles) {
        [apps addObject:[t toRecord]];
    }
    self.preferences.persistentApps = apps;

    NSMutableArray<DKTileRecord *> *others = [NSMutableArray arrayWithCapacity:self.otherTiles.count];
    for (DKTile *t in self.otherTiles) {
        [others addObject:[t toRecord]];
    }
    self.preferences.persistentOthers = others;
    [self.preferences save];
}

- (BOOL)pinTile:(DKTile *)tile {
    if (!tile || tile.pinned) return NO;
    if (tile.kind == DKTileKindApplication || tile.kind == DKTileKindRecentApp) {
        [self.runningUnpinnedTiles removeObject:tile];
        [self.recentAppTiles removeObject:tile];
        tile.kind = DKTileKindApplication;
        tile.pinned = YES;
        [self.pinnedAppTiles addObject:tile];
        [self persistLayout];
        [self recomposeTilesAndNotifyAnimate:YES];
        return YES;
    }
    return NO;
}

- (BOOL)removeTile:(DKTile *)tile {
    if (!tile || !tile.isRemovable) return NO;
    BOOL changed = NO;
    if ([self.pinnedAppTiles containsObject:tile]) {
        [self.pinnedAppTiles removeObject:tile];
        tile.pinned = NO;
        if (tile.running) {
            [self.runningUnpinnedTiles addObject:tile];
        }
        changed = YES;
    } else if ([self.recentAppTiles containsObject:tile]) {
        [self.recentAppTiles removeObject:tile];
        changed = YES;
    } else if ([self.otherTiles containsObject:tile]) {
        [self.otherTiles removeObject:tile];
        changed = YES;
    }
    if (changed) {
        [self persistLayout];
        [self recomposeTilesAndNotifyAnimate:YES];
    }
    return changed;
}

- (NSRange)appsSectionRange {
    // Index 0 is Finder; pinned apps occupy [1, pinnedAppTiles.count]
    return NSMakeRange(1, self.pinnedAppTiles.count);
}

- (NSRange)othersSectionRange {
    NSUInteger sepIdx = [self.composedTiles indexOfObjectIdenticalTo:self.mainSeparatorTile];
    if (sepIdx == NSNotFound) return NSMakeRange(0, 0);
    return NSMakeRange(sepIdx + 1, self.otherTiles.count);
}

- (BOOL)tileIsInAppsSection:(DKTile *)tile {
    return [self.pinnedAppTiles containsObject:tile];
}

- (BOOL)tileIsInOthersSection:(DKTile *)tile {
    return [self.otherTiles containsObject:tile];
}

- (BOOL)moveTile:(DKTile *)tile toOverallIndex:(NSUInteger)targetIndex {
    if (!tile || !tile.isDraggable) return NO;

    // Pinned apps stay inside pinnedAppTiles; running unpinned apps dragged into pinned area become pinned!
    if ([self.pinnedAppTiles containsObject:tile] ||
        [self.runningUnpinnedTiles containsObject:tile] ||
        [self.recentAppTiles containsObject:tile]) {
        if (!tile.pinned) {
            [self.runningUnpinnedTiles removeObject:tile];
            [self.recentAppTiles removeObject:tile];
            tile.kind = DKTileKindApplication;
            tile.pinned = YES;
            [self.pinnedAppTiles addObject:tile];
        }
        NSUInteger from = [self.pinnedAppTiles indexOfObjectIdenticalTo:tile];
        if (from == NSNotFound) return NO;
        // Convert overall index (1..pinnedCount) to local index
        NSInteger localTarget = (NSInteger)targetIndex - 1;
        if (localTarget < 0) localTarget = 0;
        if (localTarget >= (NSInteger)self.pinnedAppTiles.count) {
            localTarget = (NSInteger)self.pinnedAppTiles.count - 1;
        }
        if ((NSUInteger)localTarget == from) return NO;
        [self.pinnedAppTiles removeObjectAtIndex:from];
        [self.pinnedAppTiles insertObject:tile atIndex:(NSUInteger)localTarget];
        [self persistLayout];
        [self recomposeTilesAndNotifyAnimate:YES];
        return YES;
    }

    if ([self.otherTiles containsObject:tile]) {
        NSUInteger sepIdx = [self.composedTiles indexOfObjectIdenticalTo:self.mainSeparatorTile];
        if (sepIdx == NSNotFound) return NO;
        NSUInteger from = [self.otherTiles indexOfObjectIdenticalTo:tile];
        NSInteger localTarget = (NSInteger)targetIndex - (NSInteger)(sepIdx + 1);
        if (localTarget < 0) localTarget = 0;
        if (localTarget >= (NSInteger)self.otherTiles.count) {
            localTarget = (NSInteger)self.otherTiles.count - 1;
        }
        if ((NSUInteger)localTarget == from) return NO;
        [self.otherTiles removeObjectAtIndex:from];
        [self.otherTiles insertObject:tile atIndex:(NSUInteger)localTarget];
        [self persistLayout];
        [self recomposeTilesAndNotifyAnimate:YES];
        return YES;
    }

    return NO;
}

- (nullable DKTile *)addFileURL:(NSURL *)url atOverallIndex:(NSUInteger)targetIndex {
    if (!url.isFileURL) return nil;
    NSString *path = url.path;
    if (path.length == 0) return nil;

    BOOL isDir = NO;
    if (![NSFileManager.defaultManager fileExistsAtPath:path isDirectory:&isDir]) {
        return nil;
    }
    BOOL isApp = [path.pathExtension.lowercaseString isEqualToString:@"app"];

    if (isApp) {
        NSString *bid = [NSBundle bundleWithPath:path].bundleIdentifier;
        for (DKTile *t in self.pinnedAppTiles) {
            if ([t.path isEqualToString:path] || (bid.length > 0 && [t.bundleIdentifier isEqualToString:bid])) {
                return t; // already pinned
            }
        }
        DKTile *t = [[DKTile alloc] initWithKind:DKTileKindApplication];
        t.path = path;
        t.bundleIdentifier = bid;
        t.label = [NSFileManager.defaultManager displayNameAtPath:path];
        t.pinned = YES;
        [t refreshIconForDarkAppearance:self.darkAppearance trashFull:self.trashMonitor.isTrashFull];
        NSInteger localIdx = (NSInteger)targetIndex - 1;
        if (localIdx < 0) localIdx = 0;
        if (localIdx > (NSInteger)self.pinnedAppTiles.count) localIdx = (NSInteger)self.pinnedAppTiles.count;
        [self.pinnedAppTiles insertObject:t atIndex:(NSUInteger)localIdx];
        [self persistLayout];
        if (self.observeSystem) [self syncRunningApplications];
        else [self recomposeTilesAndNotifyAnimate:YES];
        return t;
    } else {
        for (DKTile *t in self.otherTiles) {
            if ([t.path isEqualToString:path]) {
                return t;
            }
        }
        DKTile *t = [[DKTile alloc] initWithKind:isDir ? DKTileKindFolder : DKTileKindFile];
        t.path = path;
        t.label = [NSFileManager.defaultManager displayNameAtPath:path];
        t.pinned = YES;
        t.showAs = DKStackShowAsAutomatic;
        t.displayAs = DKStackDisplayAsStack;
        t.sortBy = DKStackSortByDateAdded;
        [t refreshIconForDarkAppearance:self.darkAppearance trashFull:self.trashMonitor.isTrashFull];

        NSUInteger sepIdx = [self.composedTiles indexOfObjectIdenticalTo:self.mainSeparatorTile];
        NSInteger localIdx = (sepIdx == NSNotFound) ? (NSInteger)self.otherTiles.count : ((NSInteger)targetIndex - (NSInteger)(sepIdx + 1));
        if (localIdx < 0) localIdx = 0;
        if (localIdx > (NSInteger)self.otherTiles.count) localIdx = (NSInteger)self.otherTiles.count;
        [self.otherTiles insertObject:t atIndex:(NSUInteger)localIdx];
        [self persistLayout];
        [self recomposeTilesAndNotifyAnimate:YES];
        return t;
    }
}

- (DKTile *)addSpacerSmall:(BOOL)small inOthersSection:(BOOL)inOthers {
    DKTile *sp = [[DKTile alloc] initWithKind:DKTileKindSpacer];
    sp.smallSpacer = small;
    sp.pinned = YES;
    if (small) {
        [sp setScaleImmediate:0.5f];
    }
    if (inOthers) {
        [self.otherTiles addObject:sp];
    } else {
        [self.pinnedAppTiles addObject:sp];
    }
    [self persistLayout];
    [self recomposeTilesAndNotifyAnimate:YES];
    return sp;
}

#pragma mark - App Groups (iOS-style Drag-to-Group + Settings CRUD)

- (NSArray<DKTile *> *)appGroupTiles {
    NSMutableArray<DKTile *> *groups = [NSMutableArray array];
    for (DKTile *t in self.pinnedAppTiles) {
        if (t.kind == DKTileKindAppGroup) {
            [groups addObject:t];
        }
    }
    return groups;
}

static BOOL DKGroupRecordMatches(DKTileRecord *a, DKTileRecord *b) {
    if (a.bundleIdentifier.length > 0 && b.bundleIdentifier.length > 0 &&
        [a.bundleIdentifier isEqualToString:b.bundleIdentifier]) {
        return YES;
    }
    if (a.path.length > 0 && b.path.length > 0 &&
        [a.path isEqualToString:b.path]) {
        return YES;
    }
    return NO;
}

- (nullable DKTile *)createAppGroupNamed:(NSString *)name
                                withApps:(NSArray<DKTileRecord *> *)apps
                           atPinnedIndex:(NSUInteger)pinnedIdx
                                   style:(DKAppGroupOpenStyle)style {
    NSMutableArray<DKTileRecord *> *dedup = [NSMutableArray array];
    for (DKTileRecord *r in apps) {
        if (!r || (r.path.length == 0 && r.bundleIdentifier.length == 0)) continue;
        BOOL dup = NO;
        for (DKTileRecord *ex in dedup) {
            if (DKGroupRecordMatches(ex, r)) { dup = YES; break; }
        }
        if (!dup) {
            DKTileRecord *cp = [r copy];
            cp.kind = DKTileKindApplication;
            cp.pinned = YES;
            if (cp.label.length == 0 && cp.path.length > 0) {
                cp.label = [NSFileManager.defaultManager displayNameAtPath:cp.path];
            }
            [dedup addObject:cp];
        }
    }

    DKTile *group = [[DKTile alloc] initWithKind:DKTileKindAppGroup];
    group.label = (name.length > 0) ? [name copy] : NSLocalizedString(@"App Group", nil);
    group.groupItems = dedup;
    group.groupStyle = style;
    group.pinned = YES;
    [group refreshIconForDarkAppearance:self.darkAppearance trashFull:self.trashMonitor.isTrashFull];

    NSUInteger insertAt = MIN(pinnedIdx, self.pinnedAppTiles.count);
    [self.pinnedAppTiles insertObject:group atIndex:insertAt];
    [self persistLayout];
    if (self.observeSystem) {
        [self syncRunningApplications];
    } else {
        [self recomposeTilesAndNotifyAnimate:YES];
    }
    return group;
}

- (nullable DKTile *)mergeTile:(DKTile *)sourceTile intoTargetTile:(DKTile *)targetTile {
    if (!sourceTile || !targetTile || sourceTile == targetTile) return nil;
    if (sourceTile.isFinder || targetTile.isFinder) return nil;
    if (sourceTile.kind != DKTileKindApplication && sourceTile.kind != DKTileKindRecentApp) return nil;
    if (targetTile.kind != DKTileKindApplication && targetTile.kind != DKTileKindAppGroup) return nil;

    DKTileRecord *srcRec = [sourceTile toRecord];
    srcRec.kind = DKTileKindApplication;
    srcRec.pinned = YES;

    if (targetTile.kind == DKTileKindAppGroup) {
        // Drop an app directly into an existing App Group
        [self.pinnedAppTiles removeObjectIdenticalTo:sourceTile];
        [self.runningUnpinnedTiles removeObjectIdenticalTo:sourceTile];
        [self.recentAppTiles removeObjectIdenticalTo:sourceTile];
        [self addAppRecord:srcRec toGroupTile:targetTile];
        return targetTile;
    }

    // App dropped onto another App -> auto-create a brand new App Group at targetTile's exact Dock slot!
    NSUInteger targetIdx = [self.pinnedAppTiles indexOfObjectIdenticalTo:targetTile];
    if (targetIdx == NSNotFound) return nil;

    DKTileRecord *tgtRec = [targetTile toRecord];
    tgtRec.kind = DKTileKindApplication;
    tgtRec.pinned = YES;

    // Remove source & target before inserting group at adjusted slot
    NSUInteger srcIdx = [self.pinnedAppTiles indexOfObjectIdenticalTo:sourceTile];
    [self.pinnedAppTiles removeObjectIdenticalTo:targetTile];
    if (srcIdx != NSNotFound) {
        [self.pinnedAppTiles removeObjectIdenticalTo:sourceTile];
        if (srcIdx < targetIdx && targetIdx > 0) {
            targetIdx -= 1;
        }
    } else {
        [self.runningUnpinnedTiles removeObjectIdenticalTo:sourceTile];
        [self.recentAppTiles removeObjectIdenticalTo:sourceTile];
    }

    return [self createAppGroupNamed:NSLocalizedString(@"App Group", nil)
                            withApps:@[tgtRec, srcRec]
                       atPinnedIndex:targetIdx
                               style:DKAppGroupOpenStyleDefault];
}

- (BOOL)addAppRecord:(DKTileRecord *)appRecord toGroupTile:(DKTile *)groupTile {
    if (!appRecord || !groupTile || groupTile.kind != DKTileKindAppGroup) return NO;
    NSMutableArray<DKTileRecord *> *items = [groupTile.groupItems mutableCopy] ?: [NSMutableArray array];
    for (DKTileRecord *ex in items) {
        if (DKGroupRecordMatches(ex, appRecord)) return NO;
    }
    DKTileRecord *cp = [appRecord copy];
    cp.kind = DKTileKindApplication;
    cp.pinned = YES;
    if (cp.label.length == 0 && cp.path.length > 0) {
        cp.label = [NSFileManager.defaultManager displayNameAtPath:cp.path];
    }
    [items addObject:cp];
    groupTile.groupItems = items;
    [groupTile refreshIconForDarkAppearance:self.darkAppearance trashFull:self.trashMonitor.isTrashFull];
    [self persistLayout];
    if (self.observeSystem) {
        [self syncRunningApplications];
    } else {
        [self recomposeTilesAndNotifyAnimate:YES];
    }
    return YES;
}

- (BOOL)removeAppAtIndex:(NSUInteger)index fromGroupTile:(DKTile *)groupTile pinBackToDock:(BOOL)pinBack {
    if (!groupTile || groupTile.kind != DKTileKindAppGroup) return NO;
    if (index >= groupTile.groupItems.count) return NO;
    NSMutableArray<DKTileRecord *> *items = [groupTile.groupItems mutableCopy];
    DKTileRecord *removed = items[index];
    [items removeObjectAtIndex:index];
    groupTile.groupItems = items;

    NSUInteger groupIdx = [self.pinnedAppTiles indexOfObjectIdenticalTo:groupTile];
    if (pinBack && removed) {
        DKTile *restored = [DKTile tileFromRecord:removed];
        restored.kind = DKTileKindApplication;
        restored.pinned = YES;
        [restored refreshIconForDarkAppearance:self.darkAppearance trashFull:self.trashMonitor.isTrashFull];
        NSUInteger insertAt = (groupIdx != NSNotFound) ? MIN(groupIdx + 1, self.pinnedAppTiles.count) : self.pinnedAppTiles.count;
        [self.pinnedAppTiles insertObject:restored atIndex:insertAt];
    }

    [groupTile refreshIconForDarkAppearance:self.darkAppearance trashFull:self.trashMonitor.isTrashFull];
    [self persistLayout];
    if (self.observeSystem) {
        [self syncRunningApplications];
    } else {
        [self recomposeTilesAndNotifyAnimate:YES];
    }
    return YES;
}

- (BOOL)moveAppInGroupTile:(DKTile *)groupTile fromIndex:(NSUInteger)fromIdx toIndex:(NSUInteger)toIdx {
    if (!groupTile || groupTile.kind != DKTileKindAppGroup) return NO;
    if (fromIdx >= groupTile.groupItems.count || toIdx >= groupTile.groupItems.count || fromIdx == toIdx) return NO;
    NSMutableArray<DKTileRecord *> *items = [groupTile.groupItems mutableCopy];
    DKTileRecord *item = items[fromIdx];
    [items removeObjectAtIndex:fromIdx];
    [items insertObject:item atIndex:toIdx];
    groupTile.groupItems = items;
    [groupTile refreshIconForDarkAppearance:self.darkAppearance trashFull:self.trashMonitor.isTrashFull];
    [self persistLayout];
    if ([self.delegate respondsToSelector:@selector(dockModelDidUpdateIcons:)]) {
        [self.delegate dockModelDidUpdateIcons:self];
    }
    return YES;
}

- (BOOL)renameGroupTile:(DKTile *)groupTile toName:(NSString *)name {
    if (!groupTile || groupTile.kind != DKTileKindAppGroup) return NO;
    NSString *trimmed = [name stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (trimmed.length == 0) return NO;
    groupTile.label = trimmed;
    [self persistLayout];
    if ([self.delegate respondsToSelector:@selector(dockModelDidUpdateIcons:)]) {
        [self.delegate dockModelDidUpdateIcons:self];
    }
    return YES;
}

- (BOOL)setOpenStyle:(DKAppGroupOpenStyle)style forGroupTile:(DKTile *)groupTile {
    if (!groupTile || groupTile.kind != DKTileKindAppGroup) return NO;
    groupTile.groupStyle = style;
    [self persistLayout];
    return YES;
}

- (BOOL)ungroupTileToDock:(DKTile *)groupTile {
    if (!groupTile || groupTile.kind != DKTileKindAppGroup) return NO;
    NSUInteger idx = [self.pinnedAppTiles indexOfObjectIdenticalTo:groupTile];
    if (idx == NSNotFound) return NO;
    NSArray<DKTileRecord *> *members = [groupTile.groupItems copy];
    [self.pinnedAppTiles removeObjectAtIndex:idx];
    NSUInteger cursor = idx;
    for (DKTileRecord *rec in members) {
        DKTile *t = [DKTile tileFromRecord:rec];
        t.kind = DKTileKindApplication;
        t.pinned = YES;
        [t refreshIconForDarkAppearance:self.darkAppearance trashFull:self.trashMonitor.isTrashFull];
        [self.pinnedAppTiles insertObject:t atIndex:cursor++];
    }
    [self persistLayout];
    if (self.observeSystem) {
        [self syncRunningApplications];
    } else {
        [self recomposeTilesAndNotifyAnimate:YES];
    }
    return YES;
}

#pragma mark - Minimized Window Tiles (DOCKWindowTile)

- (nullable DKTile *)minimizedWindowTileForWindowID:(uint32_t)windowID {
    if (windowID == 0) return nil;
    for (DKTile *t in self.minimizedWindowTiles) {
        if (t.windowID == windowID) return t;
    }
    return nil;
}

- (DKTile *)addOrUpdateMinimizedWindowTileWithWindowID:(uint32_t)windowID
                                              ownerPID:(pid_t)ownerPID
                                      bundleIdentifier:(NSString *)bundleID
                                                 title:(NSString *)title
                                             thumbnail:(nullable NSImage *)thumbnail
                                               appIcon:(nullable NSImage *)appIcon
                                  hiddenWhileAnimating:(BOOL)hidden
                                              animated:(BOOL)animated {
    DKTile *tile = [self minimizedWindowTileForWindowID:windowID];
    BOOL isNew = (tile == nil);
    if (!tile) {
        tile = [[DKTile alloc] initWithKind:DKTileKindMinimizedWindow];
        tile.identifier = [NSString stringWithFormat:@"dk.minwin.%u", windowID];
        tile.windowID = windowID;
        tile.pinned = NO;
        [self.minimizedWindowTiles addObject:tile];
    }

    tile.windowOwnerPID = ownerPID;
    tile.bundleIdentifier = bundleID;
    tile.label = (title.length > 0) ? title : @"Window";
    if (thumbnail) tile.windowThumbnail = thumbnail;
    if (appIcon) tile.appBadgeIcon = appIcon;
    tile.hiddenForMinimizeAnimation = hidden;
    [tile refreshIconForDarkAppearance:self.darkAppearance trashFull:self.trashMonitor.isTrashFull];

    if (isNew) {
        if (animated) {
            double nowMs = CACurrentMediaTime() * 1000.0;
            [tile setSqueezeImmediate:0.01f];
            [tile animateSqueezeTo:1.0f atMs:nowMs durationMs:DK_MOVE_SPEED_MS];
        } else {
            [tile setSqueezeImmediate:1.0f];
        }
    }

    [self recomposeTilesAndNotifyAnimate:animated];
    return tile;
}

- (void)setMinimizedWindowTileHidden:(BOOL)hidden forWindowID:(uint32_t)windowID {
    DKTile *tile = [self minimizedWindowTileForWindowID:windowID];
    if (!tile) return;
    tile.hiddenForMinimizeAnimation = hidden;
    if ([self.delegate respondsToSelector:@selector(dockModelDidUpdateIcons:)]) {
        [self.delegate dockModelDidUpdateIcons:self];
    }
}

- (BOOL)removeMinimizedWindowTileWithWindowID:(uint32_t)windowID animated:(BOOL)animated {
    DKTile *tile = [self minimizedWindowTileForWindowID:windowID];
    if (!tile) return NO;
    [self.minimizedWindowTiles removeObject:tile];
    [self recomposeTilesAndNotifyAnimate:animated];
    return YES;
}

#pragma mark - Lookup Helpers

- (nullable DKTile *)tileWithIdentifier:(NSString *)identifier {
    for (DKTile *t in self.composedTiles) {
        if ([t.identifier isEqualToString:identifier]) return t;
    }
    return nil;
}

- (nullable DKTile *)tileForBundleIdentifier:(NSString *)bundleID {
    if (bundleID.length == 0) return nil;
    DKTile *fallback = nil;
    for (DKTile *t in self.composedTiles) {
        if (![t.bundleIdentifier isEqualToString:bundleID]) continue;
        if (t.kind == DKTileKindApplication || t.kind == DKTileKindRecentApp) {
            return t;
        }
        if (!fallback) fallback = t;
    }
    return fallback;
}

- (nullable DKTile *)tileForPID:(pid_t)pid {
    if (pid <= 0) return nil;
    for (DKTile *t in self.composedTiles) {
        if (t.processPID == pid) return t;
    }
    return nil;
}

- (NSUInteger)indexOfTile:(DKTile *)tile {
    return [self.composedTiles indexOfObjectIdenticalTo:tile];
}

@end
