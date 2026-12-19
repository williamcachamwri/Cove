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
@property (nonatomic, strong) NSMutableArray<DKTile *> *composedTiles;
@property (nonatomic, strong, nullable) NSTimer *calendarTimer;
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
        _composedTiles = [NSMutableArray array];

        // Finder tile (always index 0, non-removable, matching DOCKDesktopTile)
        _finderTile = [[DKTile alloc] initWithKind:DKTileKindApplication];
        _finderTile.identifier = @"com.apple.finder";
        _finderTile.bundleIdentifier = @"com.apple.finder";
        _finderTile.path = @"/System/Library/CoreServices/Finder.app";
        _finderTile.label = [NSFileManager.defaultManager displayNameAtPath:_finderTile.path] ?: @"Finder";
        _finderTile.isFinder = YES;
        _finderTile.pinned = YES;
        _finderTile.running = YES;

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
        [self syncRunningApplications];
    }

    // Refresh live Calendar icon every 5 minutes (handles midnight rollover & locale changes)
    self.calendarTimer = [NSTimer scheduledTimerWithTimeInterval:300.0 repeats:YES block:^(NSTimer * _Nonnull timer) {
        (void)timer;
        __strong typeof(weakSelf) s = weakSelf;
        if (!s) return;
        DKTile *cal = [s tileForBundleIdentifier:@"com.apple.iCal"];
        if (cal) {
            [cal refreshIconForDarkAppearance:s.darkAppearance trashFull:s.trashMonitor.isTrashFull];
            if ([s.delegate respondsToSelector:@selector(dockModelDidUpdateIcons:)]) {
                [s.delegate dockModelDidUpdateIcons:s];
            }
        }
    }];

    [self refreshAllIcons];
}

- (void)stop {
    [self.trashMonitor stop];
    [self.calendarTimer invalidate];
    self.calendarTimer = nil;
    if (self.observeSystem) {
        [NSWorkspace.sharedWorkspace.notificationCenter removeObserver:self];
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

    if ([self.delegate respondsToSelector:@selector(dockModelDidChangeTiles:animate:)]) {
        [self.delegate dockModelDidChangeTiles:self animate:animate];
    }
}

- (void)refreshAllIcons {
    BOOL dark = self.darkAppearance;
    BOOL full = self.trashMonitor.isTrashFull;
    for (DKTile *t in self.composedTiles) {
        [t refreshIconForDarkAppearance:dark trashFull:full];
    }
}

- (void)setDarkAppearance:(BOOL)darkAppearance {
    if (_darkAppearance == darkAppearance) return;
    _darkAppearance = darkAppearance;
    [self.trashTile refreshIconForDarkAppearance:darkAppearance trashFull:self.trashMonitor.isTrashFull];
}

#pragma mark - Live NSWorkspace Process Tracking

- (BOOL)shouldDisplayRunningApplication:(NSRunningApplication *)app {
    if (!app || app.isTerminated) return NO;
    if (app.activationPolicy != NSApplicationActivationPolicyRegular) return NO;
    if ([app.bundleIdentifier isEqualToString:NSBundle.mainBundle.bundleIdentifier]) return NO;
    return YES;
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
            self.finderTile.hiddenApp = app.isHidden;
            self.finderTile.layer.dimmedForHiddenApp = app.isHidden;
            continue;
        }

        // Check pinned apps
        DKTile *matched = nil;
        for (DKTile *t in self.pinnedAppTiles) {
            if ((bid.length > 0 && [t.bundleIdentifier isEqualToString:bid]) ||
                (app.bundleURL.path.length > 0 && [t.path isEqualToString:app.bundleURL.path])) {
                matched = t;
                break;
            }
        }
        if (matched) {
            matched.running = YES;
            matched.processPID = app.processIdentifier;
            matched.hiddenApp = app.isHidden;
            matched.layer.dimmedForHiddenApp = app.isHidden;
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
        unpinned.hiddenApp = app.isHidden;
        unpinned.layer.dimmedForHiddenApp = app.isHidden;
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
    DKTile *tile = [self tileForPID:app.processIdentifier] ?: [self tileForBundleIdentifier:app.bundleIdentifier];
    if (tile) {
        tile.hiddenApp = app.isHidden;
        tile.layer.dimmedForHiddenApp = app.isHidden;
    }
}


@end
