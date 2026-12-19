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


@end
