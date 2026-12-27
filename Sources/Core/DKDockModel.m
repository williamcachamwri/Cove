#import "DKDockModel.h"
#import "DKIconAppearanceMonitor.h"
#import <dlfcn.h>
#import <fcntl.h>
#import <unistd.h>

// Exact LaunchServices private notification ABI verified across macOS 14.6.1, 15.8.4, 26.7.4, and 27.2.1 Dock.app:
// - _LSScheduleNotificationOnQueueWithBlock(-2, NULL, queue, block)
// - _LSModifyNotification(notifID, addCount, addCodes, removeCount, removeCodes, NULL, NULL)
// - _LSUnscheduleNotificationFunction(notifID)  (1 argument!)
// - _LSCopyApplicationInformation(-2, asn, NULL)
typedef void *DKLSNotificationID;
typedef void (^DKLSNotificationBlock)(uint32_t code,
                                      double time,
                                      CFTypeRef _Nullable data,
                                      CFTypeRef _Nullable asn,
                                      void * _Nullable ctx,
                                      uint32_t notifID);
typedef DKLSNotificationID (*DKLSScheduleNotificationOnQueueWithBlockFn)(int32_t sessionID,
                                                                         void * _Nullable ctx,
                                                                         dispatch_queue_t queue,
                                                                         DKLSNotificationBlock block);
typedef int32_t (*DKLSModifyNotificationFn)(DKLSNotificationID notifID,
                                            uint32_t addCount,
                                            const uint32_t * _Nullable addCodes,
                                            uint32_t removeCount,
                                            const uint32_t * _Nullable removeCodes,
                                            CFTypeRef _Nullable asnFilter,
                                            void * _Nullable reserved);
typedef int32_t (*DKLSUnscheduleNotificationFn)(DKLSNotificationID notifID);
typedef CFDictionaryRef _Nullable (*DKLSCopyApplicationInformationFn)(int32_t sessionID,
                                                                      CFTypeRef asn,
                                                                      CFArrayRef _Nullable keys);

static const int32_t kDKLSDefaultSessionID = -2;
static const uint32_t kDKLSNotifyApplicationDeath = 0x102;
static const uint32_t kDKLSNotifyApplicationChildDeath = 0x10d;
static const uint32_t kDKLSNotifyApplicationTypeChanged = 0x231;

static void *DKLaunchServicesHandle(void) {
    static void *handle = NULL;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        handle = dlopen("/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/LaunchServices", RTLD_LAZY);
        if (!handle) {
            handle = dlopen("/System/Library/Frameworks/CoreServices.framework/CoreServices", RTLD_LAZY);
        }
    });
    return handle;
}

static NSString * _Nullable DKReadLSStringSymbol(const char *symName, NSString * _Nullable fallback) {
    void *h = DKLaunchServicesHandle();
    void *sym = h ? dlsym(h, symName) : dlsym(RTLD_DEFAULT, symName);
    if (sym) {
        CFTypeRef ref = *(CFTypeRef *)sym;
        if (ref && CFGetTypeID(ref) == CFStringGetTypeID()) {
            return (__bridge NSString *)ref;
        }
    }
    return fallback;
}

static BOOL DKPlistObjectIsTruthy(id _Nullable obj) {
    if (!obj) return NO;
    if ([obj isKindOfClass:NSNumber.class]) {
        return [(NSNumber *)obj boolValue];
    }
    if ([obj isKindOfClass:NSString.class]) {
        NSString *s = [(NSString *)obj stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].lowercaseString;
        return [s isEqualToString:@"1"] || [s isEqualToString:@"true"] || [s isEqualToString:@"yes"];
    }
    return NO;
}

static void *kDKRunningAppsKVOContext = &kDKRunningAppsKVOContext;
static void *kDKActivationPolicyKVOContext = &kDKActivationPolicyKVOContext;

static BOOL DKFilenameIsPartialDownload(NSString *name) {
    NSString *lower = name.lowercaseString;
    return [lower hasSuffix:@".download"] ||
           [lower hasSuffix:@".crdownload"] ||
           [lower hasSuffix:@".part"] ||
           [lower hasSuffix:@".tmp"] ||
           [lower hasSuffix:@".opdownload"];
}

static NSSet<NSString *> *DKSnapshotVisibleFilenamesAtPath(NSString *folderPath) {
    if (folderPath.length == 0) return [NSSet set];
    NSError *err = nil;
    NSArray<NSString *> *items = [NSFileManager.defaultManager contentsOfDirectoryAtPath:folderPath error:&err];
    if (err || !items) return [NSSet set];
    NSMutableSet<NSString *> *set = [NSMutableSet setWithCapacity:items.count];
    for (NSString *name in items) {
        if ([name hasPrefix:@"."]) continue;
        if (DKFilenameIsPartialDownload(name)) continue;
        [set addObject:name];
    }
    return set;
}

@interface DKFolderWatcherEntry : NSObject
@property (nonatomic, copy) NSString *path;
@property (nonatomic, copy) NSString *tileIdentifier;
@property (nonatomic, strong, nullable) dispatch_source_t source;
@property (nonatomic, strong) NSSet<NSString *> *knownFilenames;
@property (nonatomic, assign) BOOL debounceScheduled;
@end

@implementation DKFolderWatcherEntry
- (void)invalidate {
    if (self.source) {
        dispatch_source_cancel(self.source);
        self.source = nil;
    }
}
- (void)dealloc {
    [self invalidate];
}
@end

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
@property (nonatomic, strong) NSMutableArray<DKTile *> *exitingMiddleTiles;
@property (nonatomic, strong) NSMutableArray<DKTile *> *otherTiles;
@property (nonatomic, strong) NSMutableArray<DKTile *> *minimizedWindowTiles;
@property (nonatomic, strong) NSMutableSet<NSNumber *> *minimizedHiddenPIDs;
@property (nonatomic, strong) NSMutableSet<NSNumber *> *doNotAddToRecentsPIDs;
@property (nonatomic, copy) NSArray<DKTile *> *composedTiles;
@property (nonatomic, strong) NSMutableDictionary<NSString *, DKFolderWatcherEntry *> *folderWatchersByTileID;
@property (nonatomic, strong, nullable) NSTimer *calendarTimer;
@property (nonatomic, strong, nullable) NSTimer *clockTimer;
@property (nonatomic, strong, nullable) NSTimer *exitPruneTimer;
@property (nonatomic, assign) BOOL liveClockPaused;
@property (nonatomic, assign) BOOL started;
@property (nonatomic, assign) NSInteger lastCalendarDay;
@property (nonatomic, assign) DKLSNotificationID lsNotificationID;
@property (nonatomic, assign) BOOL observingWorkspaceRunningApps;
@property (nonatomic, strong) NSMutableArray<NSRunningApplication *> *observedRunningApps;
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
        _exitingMiddleTiles = [NSMutableArray array];
        _otherTiles = [NSMutableArray array];
        _minimizedWindowTiles = [NSMutableArray array];
        _minimizedHiddenPIDs = [NSMutableSet set];
        _doNotAddToRecentsPIDs = [NSMutableSet set];
        _composedTiles = @[];
        _folderWatchersByTileID = [NSMutableDictionary dictionary];
        _observedRunningApps = [NSMutableArray array];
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
    return self.composedTiles;
}

- (void)start {
    self.started = YES;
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
        [DKIconAppearanceMonitor.sharedMonitor start];
        [NSNotificationCenter.defaultCenter addObserver:self
                                               selector:@selector(iconAppearanceDidChange:)
                                                   name:DKIconAppearanceDidChangeNotification
                                                 object:nil];
        [self startApplicationTypeObservers];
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
    [self syncFolderWatchers];
    [self refreshAllIcons];

    // Quietly pre-warm Dark and Clear icon bitmaps 1.2s after launch so the user's first
    // style switch in System Settings flips instantaneously (<1ms cache hit).
    if (self.observeSystem) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1200 * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) s = weakSelf;
            if (!s || !s.started) return;
            NSArray<NSString *> *paths = [s allTileIconFilePaths];
            [DKIconAppearanceMonitor.sharedMonitor prewarmCommonStylesInBackgroundForPaths:paths size:256.0];
        });
    }
}

- (void)stop {
    self.started = NO;
    [self stopAllFolderWatchers];
    [self.trashMonitor stop];
    [self.calendarTimer invalidate];
    self.calendarTimer = nil;
    [self.clockTimer invalidate];
    self.clockTimer = nil;
    [self.exitPruneTimer invalidate];
    self.exitPruneTimer = nil;
    if (self.observeSystem) {
        [self stopApplicationTypeObservers];
        [NSWorkspace.sharedWorkspace.notificationCenter removeObserver:self];
        [NSNotificationCenter.defaultCenter removeObserver:self name:DKIconAppearanceDidChangeNotification object:nil];
    }
}

- (void)recoverAfterSystemWake {
    [self.trashMonitor recoverAfterSystemWake];
    [self stopAllFolderWatchers];
    [self syncFolderWatchers];
    NSInteger day = [NSCalendar.currentCalendar component:NSCalendarUnitDay fromDate:NSDate.date];
    if (day != self.lastCalendarDay) {
        self.lastCalendarDay = day;
    }
    [self refreshClockAndCalendarIcons];
    [self checkBrokenPinnedTiles];
    if (self.observeSystem) {
        [self syncRunningApplications];
    }
}

- (NSArray<NSString *> *)allTileIconFilePaths {
    NSMutableArray<NSString *> *paths = [NSMutableArray array];
    for (DKTile *t in self.composedTiles) {
        if (t.path.length > 0 && [NSFileManager.defaultManager fileExistsAtPath:t.path]) {
            [paths addObject:t.path];
        } else if (t.bundleIdentifier.length > 0 && (t.kind == DKTileKindApplication || t.kind == DKTileKindRecentApp)) {
            NSURL *u = [NSWorkspace.sharedWorkspace URLForApplicationWithBundleIdentifier:t.bundleIdentifier];
            if (u.path.length > 0) [paths addObject:u.path];
        }
        if (t.kind == DKTileKindAppGroup) {
            for (DKTileRecord *rec in t.groupItems) {
                if (rec.path.length > 0 && [NSFileManager.defaultManager fileExistsAtPath:rec.path]) {
                    [paths addObject:rec.path];
                } else if (rec.bundleIdentifier.length > 0) {
                    NSURL *u = [NSWorkspace.sharedWorkspace URLForApplicationWithBundleIdentifier:rec.bundleIdentifier];
                    if (u.path.length > 0) [paths addObject:u.path];
                }
            }
        }
    }
    return paths;
}

- (void)iconAppearanceDidChange:(NSNotification *)note {
    BOOL glassOnly = [note.userInfo[DKIconAppearanceGlassOnlyKey] boolValue];
    BOOL foldersOnly = [note.userInfo[DKIconAppearanceFoldersOnlyKey] boolValue];
    BOOL dark = self.darkAppearance;
    BOOL full = self.trashMonitor.isTrashFull;

    // 1. Folder color changed in Default/Dark/Clear mode -> ONLY refresh folders (0ms for apps!)
    if (foldersOnly) {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        for (DKTile *t in self.composedTiles) {
            if (t.kind == DKTileKindFolder) {
                [t refreshIconForDarkAppearance:dark trashFull:full];
            }
        }
        [CATransaction commit];
        if ([self.delegate respondsToSelector:@selector(dockModelDidUpdateIcons:)]) {
            [self.delegate dockModelDidUpdateIcons:self];
        }
        return;
    }

    // 2. ClearLight <-> ClearDark <-> TintedLight or TintedLight color pick:
    //    App foreground bg=1 glyphs are identical, so update live NSGlassEffectView tint/scheme in 0ms
    //    and refresh only dynamic/folder/group/trash tiles!
    if (glassOnly) {
        if ([self.delegate respondsToSelector:@selector(dockModelDidUpdateIcons:)]) {
            [self.delegate dockModelDidUpdateIcons:self];
        }
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        for (DKTile *t in self.composedTiles) {
            BOOL isCustomOrFolder = (t.kind == DKTileKindFolder ||
                                     t.kind == DKTileKindTrash ||
                                     t.kind == DKTileKindAppGroup ||
                                     t.kind == DKTileKindMinimizedWindow ||
                                     t.isFinder ||
                                     [t.bundleIdentifier isEqualToString:@"com.apple.iCal"] ||
                                     [t.bundleIdentifier isEqualToString:@"com.apple.clock"] ||
                                     t.glassForegroundIcon == nil);
            if (isCustomOrFolder) {
                [t refreshIconForDarkAppearance:dark trashFull:full];
            }
        }
        [CATransaction commit];
        if ([self.delegate respondsToSelector:@selector(dockModelDidUpdateIcons:)]) {
            [self.delegate dockModelDidUpdateIcons:self];
        }
        return;
    }

    // 3. Full style transition (Default <-> Dark <-> Clear <-> TintedDark, or TintedDark color change):
    //    Immediately update glass backdrops on frame 0, then parallel pre-render uncached icons
    //    across CPU cores and commit all updated tiles atomically in a single CATransaction!
    if ([self.delegate respondsToSelector:@selector(dockModelDidUpdateIcons:)]) {
        [self.delegate dockModelDidUpdateIcons:self];
    }
    NSArray<NSString *> *paths = [self allTileIconFilePaths];
    __weak typeof(self) weakSelf = self;
    [DKIconAppearanceMonitor.sharedMonitor prewarmIconsForFilePaths:paths size:256.0 completion:^{
        __strong typeof(weakSelf) s = weakSelf;
        if (!s) return;
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        [s refreshAllIcons];
        [CATransaction commit];
        if ([s.delegate respondsToSelector:@selector(dockModelDidUpdateIcons:)]) {
            [s.delegate dockModelDidUpdateIcons:s];
        }
    }];
}

#pragma mark - Live Downloads & Pinned Folder Stack Vnode Watchers

- (void)stopAllFolderWatchers {
    for (DKFolderWatcherEntry *e in self.folderWatchersByTileID.allValues) {
        [e invalidate];
    }
    [self.folderWatchersByTileID removeAllObjects];
}

- (void)syncFolderWatchers {
    if (!self.started) return;
    NSMutableSet<NSString *> *wantedIDs = [NSMutableSet set];
    for (DKTile *t in self.otherTiles) {
        if (t.kind != DKTileKindFolder || t.path.length == 0 || t.identifier.length == 0) continue;
        [wantedIDs addObject:t.identifier];
        DKFolderWatcherEntry *existing = self.folderWatchersByTileID[t.identifier];
        if (existing && [existing.path isEqualToString:t.path] && existing.source != nil) {
            continue;
        }
        [existing invalidate];
        [self.folderWatchersByTileID removeObjectForKey:t.identifier];

        int fd = open(t.path.fileSystemRepresentation, O_EVTONLY);
        if (fd < 0) continue;
        dispatch_source_t src = dispatch_source_create(
            DISPATCH_SOURCE_TYPE_VNODE,
            (uintptr_t)fd,
            DISPATCH_VNODE_WRITE | DISPATCH_VNODE_EXTEND | DISPATCH_VNODE_ATTRIB | DISPATCH_VNODE_RENAME | DISPATCH_VNODE_DELETE,
            dispatch_get_main_queue()
        );
        if (!src) {
            close(fd);
            continue;
        }

        DKFolderWatcherEntry *entry = [[DKFolderWatcherEntry alloc] init];
        entry.path = t.path;
        entry.tileIdentifier = t.identifier;
        entry.source = src;
        entry.knownFilenames = DKSnapshotVisibleFilenamesAtPath(t.path);
        self.folderWatchersByTileID[t.identifier] = entry;

        NSString *tileID = [t.identifier copy];
        __weak typeof(self) weakSelf = self;
        dispatch_source_set_event_handler(src, ^{
            __strong typeof(weakSelf) s = weakSelf;
            if (!s) return;
            DKFolderWatcherEntry *we = s.folderWatchersByTileID[tileID];
            if (!we || we.debounceScheduled) return;
            uintptr_t flags = dispatch_source_get_data(src);
            we.debounceScheduled = YES;
            // Coalesce multi-file copy/download bursts (180ms) before refreshing preview & bouncing
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(180 * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
                __strong typeof(weakSelf) strongS = weakSelf;
                if (!strongS) return;
                DKFolderWatcherEntry *cur = strongS.folderWatchersByTileID[tileID];
                if (!cur) return;
                cur.debounceScheduled = NO;
                DKTile *folderTile = [strongS tileWithIdentifier:tileID];
                if (!folderTile) return;
                if (flags & (DISPATCH_VNODE_DELETE | DISPATCH_VNODE_RENAME)) {
                    [strongS syncFolderWatchers];
                }
                [strongS checkFolderTileForUpdates:folderTile];
            });
        });
        int closeFD = fd;
        dispatch_source_set_cancel_handler(src, ^{
            close(closeFD);
        });
        dispatch_resume(src);
    }

    for (NSString *existingID in [self.folderWatchersByTileID.allKeys copy]) {
        if (![wantedIDs containsObject:existingID]) {
            [self.folderWatchersByTileID[existingID] invalidate];
            [self.folderWatchersByTileID removeObjectForKey:existingID];
        }
    }
}

- (BOOL)checkFolderTileForUpdates:(DKTile *)tile {
    if (!tile || tile.kind != DKTileKindFolder || tile.path.length == 0) return NO;
    DKFolderWatcherEntry *entry = self.folderWatchersByTileID[tile.identifier];
    NSSet<NSString *> *prev = entry ? entry.knownFilenames : nil;
    NSSet<NSString *> *curr = DKSnapshotVisibleFilenamesAtPath(tile.path);

    BOOL addedNewFile = NO;
    if (prev != nil) {
        for (NSString *name in curr) {
            if (![prev containsObject:name]) {
                addedNewFile = YES;
                break;
            }
        }
    }
    if (entry) {
        entry.knownFilenames = curr;
    }

    // Evict cached folder icon so Finder custom color/emoji/SF Symbol changes and new files show immediately!
    [DKIconAppearanceMonitor.sharedMonitor invalidateCacheForFilePath:tile.path];
    [tile refreshIconForDarkAppearance:self.darkAppearance trashFull:self.trashMonitor.isTrashFull];

    if (addedNewFile) {
        [tile startAttentionBounceCritical:NO atMs:CACurrentMediaTime() * 1000.0];
        if ([self.delegate respondsToSelector:@selector(dockModel:folderTileDidReceiveNewFiles:)]) {
            [self.delegate dockModel:self folderTileDidReceiveNewFiles:tile];
        }
    }
    if ([self.delegate respondsToSelector:@selector(dockModelDidUpdateIcons:)]) {
        [self.delegate dockModelDidUpdateIcons:self];
    }
    return addedNewFile;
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
    __block NSInteger lastClockMinuteKey = -1;
    self.clockTimer = [NSTimer scheduledTimerWithTimeInterval:1.0 repeats:YES block:^(NSTimer * _Nonnull timer) {
        (void)timer;
        __strong typeof(weakSelf) s = weakSelf;
        if (!s || s.liveClockPaused) return;
        // On macOS 26/27 Solarium without second hand enabled, only re-render Clock when the minute rolls over!
        BOOL showSec = [DKIconAppearanceMonitor clockShowsSecondHand];
        if (!showSec && DKIconAppearanceMonitor.sharedMonitor.supportsSystemIconAppearance) {
            NSDateComponents *c = [NSCalendar.currentCalendar components:(NSCalendarUnitHour | NSCalendarUnitMinute) fromDate:NSDate.date];
            NSInteger minuteKey = c.hour * 60 + c.minute;
            if (minuteKey == lastClockMinuteKey) return;
            lastClockMinuteKey = minuteKey;
        }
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

- (NSUInteger)effectiveMaxRecentApps {
    NSInteger c = self.preferences.showRecentCount;
    return (NSUInteger)MIN(10, MAX(1, c > 0 ? c : 3));
}

- (BOOL)hasExitingTiles {
    return self.exitingMiddleTiles.count > 0 || (self.recentSeparatorTile != nil && self.recentSeparatorTile.exiting);
}

- (void)scheduleExitPruneTimer {
    [self.exitPruneTimer invalidate];
    __weak typeof(self) weakSelf = self;
    self.exitPruneTimer = [NSTimer scheduledTimerWithTimeInterval:(DK_APP_DEATH_ANIM_MS + 45.0) / 1000.0
                                                          repeats:NO
                                                            block:^(NSTimer * _Nonnull timer) {
        (void)timer;
        __strong typeof(weakSelf) s = weakSelf;
        if (!s) return;
        s.exitPruneTimer = nil;
        [s pruneCompletedExitingTilesAtMs:CACurrentMediaTime() * 1000.0];
    }];
}

- (BOOL)pruneCompletedExitingTilesAtMs:(double)nowMs {
    BOOL prunedAny = NO;
    for (NSInteger i = (NSInteger)self.exitingMiddleTiles.count - 1; i >= 0; --i) {
        DKTile *t = self.exitingMiddleTiles[(NSUInteger)i];
        DKFloatAnim sa = t.scaleAnim;
        DKFloatAnim ba = t.blendAnim;
        DKFloatAnim qa = t.squeezeAnim;
        BOOL done = DKFloatAnimUpdate(&sa, nowMs) && DKFloatAnimUpdate(&ba, nowMs) && DKFloatAnimUpdate(&qa, nowMs);
        if (done || (sa.now <= 0.002f && ba.now <= 0.002f)) {
            [self.exitingMiddleTiles removeObjectAtIndex:(NSUInteger)i];
            prunedAny = YES;
        }
    }
    if (self.recentSeparatorTile && self.recentSeparatorTile.exiting) {
        DKFloatAnim sa = self.recentSeparatorTile.scaleAnim;
        DKFloatAnim ba = self.recentSeparatorTile.blendAnim;
        BOOL done = DKFloatAnimUpdate(&sa, nowMs) && DKFloatAnimUpdate(&ba, nowMs);
        if ((done || sa.now <= 0.002f) && self.runningUnpinnedTiles.count == 0 &&
            (!self.preferences.showRecents || self.recentAppTiles.count == 0) &&
            self.exitingMiddleTiles.count == 0) {
            self.recentSeparatorTile = nil;
            prunedAny = YES;
        }
    }
    if (prunedAny) {
        [self recomposeTilesAndNotifyAnimate:NO slidePositions:NO];
    }
    return prunedAny;
}

static BOOL DKTileIsAppsLauncher(DKTile * _Nullable tile) {
    if (!tile) return NO;
    NSString *bid = tile.bundleIdentifier;
    if ([bid isEqualToString:@"com.apple.apps.launcher"] ||
        [bid isEqualToString:@"com.apple.launchpad.launcher"]) {
        return YES;
    }
    NSString *p = tile.path;
    return ([p isEqualToString:@"/System/Applications/Apps.app"] ||
            [p isEqualToString:@"/System/Applications/Launchpad.app"]);
}

static BOOL DKTileIsLegacyStandaloneZApps(DKTile * _Nullable tile) {
    if (!tile) return NO;
    if ([tile.bundleIdentifier isEqualToString:@"com.william.zapps"]) return YES;
    if ([tile.path isEqualToString:@"/Applications/ZApps.app"]) return YES;
    return NO;
}

static NSString *DKPreferredSystemAppsLauncherPath(void) {
    NSFileManager *fm = NSFileManager.defaultManager;
    if ([fm fileExistsAtPath:@"/System/Applications/Apps.app"]) {
        return @"/System/Applications/Apps.app";
    }
    if ([fm fileExistsAtPath:@"/System/Applications/Launchpad.app"]) {
        return @"/System/Applications/Launchpad.app";
    }
    return @"/System/Applications/Apps.app";
}

- (void)rebuildFromPreferences {
    [self.pinnedAppTiles removeAllObjects];
    [self.otherTiles removeAllObjects];

    for (DKTileRecord *rec in self.preferences.persistentApps) {
        if ([rec.bundleIdentifier isEqualToString:@"com.apple.finder"]) continue;
        DKTile *t = [DKTile tileFromRecord:rec];
        t.pinned = YES;
        if (DKTileIsAppsLauncher(t)) {
            if (self.preferences.useZAppsLauncher) {
                t.label = @"ZApps";
            } else if (t.path.length > 0 && [NSFileManager.defaultManager fileExistsAtPath:t.path]) {
                t.label = [NSFileManager.defaultManager displayNameAtPath:t.path] ?: @"Apps";
            }
        }
        [self.pinnedAppTiles addObject:t];
    }

    for (DKTileRecord *rec in self.preferences.persistentOthers) {
        DKTile *t = [DKTile tileFromRecord:rec];
        t.pinned = YES;
        if (t.recentsListType > 0) {
            __weak typeof(self) weakSelf = self;
            t.recentApplicationURLsProvider = ^NSArray<NSURL *> *{
                NSMutableArray<NSURL *> *urls = [NSMutableArray array];
                for (DKTile *recent in weakSelf.recentAppTiles) {
                    if (recent.path.length > 0) [urls addObject:[NSURL fileURLWithPath:recent.path]];
                }
                return urls;
            };
        }
        [self.otherTiles addObject:t];
    }

    if (self.observeSystem) {
        [self syncRunningApplications];
    } else {
        [self recomposeTilesAndNotifyAnimate:NO];
    }
    [self refreshAllIcons];
    // Recomposition already synchronizes folder watchers and guards on self.started.
    if ([self.delegate respondsToSelector:@selector(dockModelDidUpdateIcons:)]) {
        [self.delegate dockModelDidUpdateIcons:self];
    }
}

- (void)recomposeTilesAndNotifyAnimate:(BOOL)animate {
    [self recomposeTilesAndNotifyAnimate:animate slidePositions:NO];
}

- (void)refreshRecentsVisibilityAnimated:(BOOL)animate {
    BOOL showingAnyRecent = NO;
    for (DKTile *t in self.composedTiles) {
        if (t.kind == DKTileKindRecentApp) {
            showingAnyRecent = YES;
            break;
        }
    }
    BOOL shouldShowRecents = self.preferences.showRecents && (self.recentAppTiles.count > 0);
    if (showingAnyRecent != shouldShowRecents) {
        [self recomposeTilesAndNotifyAnimate:animate slidePositions:NO];
    }
}

- (void)recomposeTilesAndNotifyAnimate:(BOOL)animate slidePositions:(BOOL)slidePositions {
    NSMutableArray<DKTile *> *composition = [NSMutableArray array];
    [composition addObject:self.finderTile];
    [composition addObjectsFromArray:self.pinnedAppTiles];

    // Running unpinned apps + recents section + exiting middle tiles (animating 500ms Dock.app collapse)
    NSMutableArray<DKTile *> *middleApps = [NSMutableArray array];
    [middleApps addObjectsFromArray:self.runningUnpinnedTiles];
    if (self.preferences.showRecents) {
        NSUInteger maxRec = [self effectiveMaxRecentApps];
        NSUInteger addedRec = 0;
        for (DKTile *r in self.recentAppTiles) {
            if (addedRec >= maxRec) break;
            [middleApps addObject:r];
            addedRec++;
        }
    }
    BOOL hasLiveMiddle = (middleApps.count > 0);
    if (self.exitingMiddleTiles.count > 0) {
        [middleApps addObjectsFromArray:self.exitingMiddleTiles];
    }

    double nowMs = CACurrentMediaTime() * 1000.0;
    if (middleApps.count > 0) {
        if (!self.recentSeparatorTile) {
            self.recentSeparatorTile = [[DKTile alloc] initWithKind:DKTileKindRecentSeparator];
            self.recentSeparatorTile.identifier = @"dk.separator.recent";
            if (animate && hasLiveMiddle && !NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) {
                [self.recentSeparatorTile animateScaleFrom:0.0f to:DK_SEPARATOR_SCALE atMs:nowMs durationMs:DK_APP_LAUNCH_ANIM_MS];
                [self.recentSeparatorTile animateBlendFrom:0.0f to:1.0f atMs:nowMs durationMs:DK_APP_LAUNCH_ANIM_MS];
            } else {
                [self.recentSeparatorTile setScaleImmediate:DK_SEPARATOR_SCALE];
                [self.recentSeparatorTile setBlendImmediate:1.0f];
            }
        } else if (hasLiveMiddle && self.recentSeparatorTile.exiting) {
            // Cancel collapse if a new unpinned/recent app appeared before 500ms completed
            self.recentSeparatorTile.exiting = NO;
            [self.recentSeparatorTile animateScaleTo:DK_SEPARATOR_SCALE atMs:nowMs durationMs:DK_APP_LAUNCH_ANIM_MS];
            [self.recentSeparatorTile animateBlendTo:1.0f atMs:nowMs durationMs:DK_APP_LAUNCH_ANIM_MS];
        } else if (!hasLiveMiddle && !self.recentSeparatorTile.exiting) {
            self.recentSeparatorTile.exiting = YES;
            [self.recentSeparatorTile animateScaleTo:0.0f atMs:nowMs durationMs:DK_APP_DEATH_ANIM_MS];
            [self.recentSeparatorTile animateBlendTo:0.0f atMs:nowMs durationMs:DK_APP_DEATH_ANIM_MS];
        }
        [composition addObject:self.recentSeparatorTile];
        [composition addObjectsFromArray:middleApps];
    } else {
        self.recentSeparatorTile = nil;
    }

    [composition addObject:self.mainSeparatorTile];
    [composition addObjectsFromArray:self.otherTiles];
    [composition addObjectsFromArray:self.minimizedWindowTiles];
    [composition addObject:self.trashTile];
    // Publish one immutable snapshot per composition. Layout, hit testing and
    // accessibility can all read it without copying the array on every frame.
    self.composedTiles = composition;

    // Update target steady-state positionUnit on every tile (cumulative steady scale * squeeze).
    // For reorders (slidePositions == YES), slide positionUnitAnim over DK_MOVE_SPEED_MS (270ms).
    // For grow/shrink insertions & collapses, set steady positionUnit immediately so
    // DKDockBarController's live (liveW - steadyW) offset expands/collapses slots with 0.0px jump!
    float unit = 0.0f;
    for (DKTile *t in self.composedTiles) {
        if (animate && slidePositions && t.positionUnitAnim.now > 0.0f && fabsf(t.positionUnitAnim.now - unit) > 0.001f) {
            [t animatePositionUnitTo:unit atMs:nowMs durationMs:DK_MOVE_SPEED_MS];
        } else {
            [t setPositionUnitImmediate:unit];
        }
        unit += t.scaleAnim.to * t.squeezeAnim.to;
    }

    [self updateLiveClockTimer];
    [self syncFolderWatchers];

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

#pragma mark - Exact Dock.app LaunchServices & Menu-Bar App Lifecycle (macOS 14-27)

+ (BOOL)isBackgroundApplicationTypeString:(nullable NSString *)typeString {
    // Exact -[DockBar _isBackgroundString:] across Dock 14.6.1, 15.8.4, 26.7.4, and 27.2.1:
    // Anything other than _kLSApplicationForegroundTypeKey ("Foreground") is treated as background/UIElement.
    if (typeString.length == 0) return YES;
    static NSString *fgKey = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        fgKey = [DKReadLSStringSymbol("_kLSApplicationForegroundTypeKey", @"Foreground") copy];
    });
    return ![typeString isEqualToString:fgKey];
}

+ (BOOL)bundleAtPathIsBackgroundOrUIElement:(nullable NSString *)bundlePath {
    if (bundlePath.length == 0) return NO;
    static NSCache<NSString *, NSNumber *> *plistCache = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        plistCache = [[NSCache alloc] init];
        plistCache.countLimit = 256;
    });
    NSString *infoPath = [bundlePath stringByAppendingPathComponent:@"Contents/Info.plist"];
    NSDictionary *attrs = [NSFileManager.defaultManager attributesOfItemAtPath:infoPath error:nil];
    if (!attrs) return NO;
    NSDate *modDate = attrs[NSFileModificationDate];
    long long ts = modDate ? (long long)llround(modDate.timeIntervalSince1970) : 0;
    NSString *cacheKey = [NSString stringWithFormat:@"%@|%lld", infoPath, ts];
    NSNumber *cached = [plistCache objectForKey:cacheKey];
    if (cached != nil) return cached.boolValue;

    NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:infoPath];
    // Exact 4 keys checked by Dock 14.6.1 / 15.8.4 (@ 0x1000e3568) / 26.7.4 (@ 0x1000f1a70):
    BOOL isBG = DKPlistObjectIsTruthy(info[@"NSBGOnly"]) ||
                DKPlistObjectIsTruthy(info[@"LSBackgroundOnly"]) ||
                DKPlistObjectIsTruthy(info[@"LSUIElement"]) ||
                DKPlistObjectIsTruthy(info[@"NSUIElement"]);
    [plistCache setObject:@(isBG) forKey:cacheKey];
    return isBG;
}

+ (BOOL)bundlePathIsAllowedInRecentApps:(nullable NSString *)bundlePath {
    if (bundlePath.length == 0) return NO;
    NSString *std = bundlePath.stringByStandardizingPath;
    NSMutableArray<NSString *> *prefixes = [NSMutableArray arrayWithObjects:
        @"/Applications/",
        @"/System/Applications/",
        @"/System/Volumes/Preboot/Cryptexes/App/System/Applications/",
        @"/AppleInternal/Applications/",
        [NSHomeDirectory() stringByAppendingPathComponent:@"Applications/"],
        nil];

    // Respect user/enterprise com.apple.dock recent-locs override (Dock 27.2.1 @ 0x1000fe84c)
    CFPropertyListRef customLocs = CFPreferencesCopyAppValue(CFSTR("recent-locs"), CFSTR("com.apple.dock"));
    if (customLocs) {
        if (CFGetTypeID(customLocs) == CFArrayGetTypeID()) {
            for (id item in (__bridge NSArray *)customLocs) {
                if ([item isKindOfClass:NSString.class] && [(NSString *)item length] > 0) {
                    NSString *p = [(NSString *)item stringByExpandingTildeInPath].stringByStandardizingPath;
                    if (![p hasSuffix:@"/"]) p = [p stringByAppendingString:@"/"];
                    [prefixes addObject:p];
                }
            }
        }
        CFRelease(customLocs);
    }

    for (NSString *prefix in prefixes) {
        if ([std hasPrefix:prefix]) {
            return YES;
        }
    }
    return NO;
}

+ (BOOL)shouldKeepUnpinnedTileAsRecentWithPath:(nullable NSString *)path
                              bundleIdentifier:(nullable NSString *)bundleID
                                   showRecents:(BOOL)showRecents
                        hasOtherRunningSameBID:(BOOL)hasOtherRunning
                       transformedToBackground:(BOOL)transformedToBackground
                             doNotAddToRecents:(BOOL)doNotAddToRecents
                        enforceRecentLocations:(BOOL)enforceRecentLocations {
    if (!showRecents || hasOtherRunning || transformedToBackground || doNotAddToRecents) return NO;
    if (path.length == 0) return NO;
    if ([bundleID isEqualToString:@"com.apple.dock"]) return NO;
    NSString *mainBID = NSBundle.mainBundle.bundleIdentifier;
    if (mainBID.length > 0 && [bundleID isEqualToString:mainBID]) return NO;
    // Menu-bar-only (LSUIElement / LSBackgroundOnly) apps are "Just a process tile" on stock Dock.app
    // and must never pollute the Recent Applications section when closed or returned to the menu bar.
    if ([self bundleAtPathIsBackgroundOrUIElement:path]) return NO;
    if (enforceRecentLocations && ![self bundlePathIsAllowedInRecentApps:path]) return NO;
    return YES;
}

- (void)startApplicationTypeObservers {
    // 1. Primary (1:1 Dock.app macOS 14-27): Subscribe to LaunchServices notifications for
    //    kLSNotifyApplicationTypeChanged (0x231), kLSNotifyApplicationDeath (0x102), and
    //    kLSNotifyApplicationChildDeath (0x10d) on the main queue.
    if (!self.lsNotificationID) {
        void *h = DKLaunchServicesHandle();
        DKLSScheduleNotificationOnQueueWithBlockFn scheduleFn = (DKLSScheduleNotificationOnQueueWithBlockFn)(h ? dlsym(h, "_LSScheduleNotificationOnQueueWithBlock") : dlsym(RTLD_DEFAULT, "_LSScheduleNotificationOnQueueWithBlock"));
        DKLSModifyNotificationFn modifyFn = (DKLSModifyNotificationFn)(h ? dlsym(h, "_LSModifyNotification") : dlsym(RTLD_DEFAULT, "_LSModifyNotification"));
        if (scheduleFn && modifyFn) {
            __weak typeof(self) weakSelf = self;
            DKLSNotificationID nid = scheduleFn(kDKLSDefaultSessionID, NULL, dispatch_get_main_queue(),
                ^(uint32_t code, double time, CFTypeRef _Nullable data, CFTypeRef _Nullable asn, void * _Nullable ctx, uint32_t notifID) {
                    (void)time; (void)ctx; (void)notifID;
                    __strong typeof(weakSelf) s = weakSelf;
                    if (!s || !s.started) return;
                    [s handleLaunchServicesNotificationCode:code data:data asn:asn];
                });
            if (nid) {
                const uint32_t codes[3] = {
                    kDKLSNotifyApplicationTypeChanged,
                    kDKLSNotifyApplicationDeath,
                    kDKLSNotifyApplicationChildDeath,
                };
                modifyFn(nid, 3, codes, 0, NULL, NULL, NULL);
                self.lsNotificationID = nid;
            }
        }
    }

    // 2. Public AppKit KVO fallback: observe NSWorkspace.runningApplications + each app's activationPolicy
    //    so menu-bar Accessory <-> Regular transitions fire immediately even without private LS symbols.
    if (!self.observingWorkspaceRunningApps) {
        self.observingWorkspaceRunningApps = YES;
        [NSWorkspace.sharedWorkspace addObserver:self
                                      forKeyPath:@"runningApplications"
                                         options:(NSKeyValueObservingOptionInitial | NSKeyValueObservingOptionNew)
                                         context:kDKRunningAppsKVOContext];
    }
}

- (void)stopApplicationTypeObservers {
    if (self.lsNotificationID) {
        void *h = DKLaunchServicesHandle();
        DKLSUnscheduleNotificationFn unschedFn = (DKLSUnscheduleNotificationFn)(h ? dlsym(h, "_LSUnscheduleNotificationFunction") : dlsym(RTLD_DEFAULT, "_LSUnscheduleNotificationFunction"));
        if (unschedFn) {
            unschedFn(self.lsNotificationID);
        }
        self.lsNotificationID = NULL;
    }
    if (self.observingWorkspaceRunningApps) {
        self.observingWorkspaceRunningApps = NO;
        @try {
            [NSWorkspace.sharedWorkspace removeObserver:self forKeyPath:@"runningApplications" context:kDKRunningAppsKVOContext];
        } @catch (NSException *ex) { (void)ex; }
    }
    for (NSRunningApplication *app in [self.observedRunningApps copy]) {
        @try {
            [app removeObserver:self forKeyPath:@"activationPolicy" context:kDKActivationPolicyKVOContext];
        } @catch (NSException *ex) { (void)ex; }
    }
    [self.observedRunningApps removeAllObjects];
}

- (void)syncActivationPolicyKVOForRunningApplications:(NSArray<NSRunningApplication *> *)running {
    if (!self.observingWorkspaceRunningApps) return;
    NSSet<NSRunningApplication *> *liveSet = [NSSet setWithArray:(running ?: @[])];
    for (NSInteger i = (NSInteger)self.observedRunningApps.count - 1; i >= 0; --i) {
        NSRunningApplication *existing = self.observedRunningApps[(NSUInteger)i];
        if (![liveSet containsObject:existing]) {
            @try {
                [existing removeObserver:self forKeyPath:@"activationPolicy" context:kDKActivationPolicyKVOContext];
            } @catch (NSException *ex) { (void)ex; }
            [self.observedRunningApps removeObjectAtIndex:(NSUInteger)i];
        }
    }
    NSSet<NSRunningApplication *> *currentlyObserved = [NSSet setWithArray:self.observedRunningApps];
    for (NSRunningApplication *app in running) {
        if (![currentlyObserved containsObject:app]) {
            [self.observedRunningApps addObject:app];
            [app addObserver:self
                  forKeyPath:@"activationPolicy"
                     options:(NSKeyValueObservingOptionOld | NSKeyValueObservingOptionNew)
                     context:kDKActivationPolicyKVOContext];
        }
    }
}

- (void)observeValueForKeyPath:(nullable NSString *)keyPath
                      ofObject:(nullable id)object
                        change:(nullable NSDictionary<NSKeyValueChangeKey, id> *)change
                       context:(nullable void *)context {
    if (context == kDKRunningAppsKVOContext) {
        NSArray<NSRunningApplication *> *apps = NSWorkspace.sharedWorkspace.runningApplications;
        if ([NSThread isMainThread]) {
            [self syncActivationPolicyKVOForRunningApplications:apps];
        } else {
            __weak typeof(self) weakSelf = self;
            dispatch_async(dispatch_get_main_queue(), ^{
                __strong typeof(weakSelf) s = weakSelf;
                if (s && s.started) {
                    [s syncActivationPolicyKVOForRunningApplications:NSWorkspace.sharedWorkspace.runningApplications];
                }
            });
        }
        return;
    }
    if (context == kDKActivationPolicyKVOContext) {
        NSRunningApplication *app = [object isKindOfClass:NSRunningApplication.class] ? (NSRunningApplication *)object : nil;
        if (!app) return;
        NSApplicationActivationPolicy oldPol = [change[NSKeyValueChangeOldKey] isKindOfClass:NSNumber.class]
            ? (NSApplicationActivationPolicy)[change[NSKeyValueChangeOldKey] integerValue]
            : app.activationPolicy;
        NSApplicationActivationPolicy newPol = [change[NSKeyValueChangeNewKey] isKindOfClass:NSNumber.class]
            ? (NSApplicationActivationPolicy)[change[NSKeyValueChangeNewKey] integerValue]
            : app.activationPolicy;
        if (oldPol == newPol) return;

        BOOL wasRegular = (oldPol == NSApplicationActivationPolicyRegular);
        BOOL isRegular = (newPol == NSApplicationActivationPolicyRegular);
        if (wasRegular == isRegular) return;

        pid_t pid = app.processIdentifier;
        NSString *bid = app.bundleIdentifier;
        NSString *path = app.bundleURL.path;
        NSString *label = app.localizedName ?: app.bundleURL.lastPathComponent.stringByDeletingPathExtension;
        __weak typeof(self) weakSelf = self;
        dispatch_block_t applyBlock = ^{
            __strong typeof(weakSelf) s = weakSelf;
            if (!s || !s.started) return;
            double nowMs = CACurrentMediaTime() * 1000.0;
            if (isRegular) {
                [s handleApplicationBecameForegroundWithPID:pid
                                           bundleIdentifier:bid
                                                       path:path
                                                      label:label
                                          doNotAddToRecents:NO
                                                       atMs:nowMs];
                [s applyFrontmostApplication:NSWorkspace.sharedWorkspace.frontmostApplication notify:YES];
            } else {
                [s handleApplicationBecameBackgroundWithPID:pid
                                           bundleIdentifier:bid
                                                       atMs:nowMs];
            }
        };
        if ([NSThread isMainThread]) {
            applyBlock();
        } else {
            dispatch_async(dispatch_get_main_queue(), applyBlock);
        }
        return;
    }
    [super observeValueForKeyPath:keyPath ofObject:object change:change context:context];
}

- (void)handleLaunchServicesNotificationCode:(uint32_t)code
                                        data:(CFTypeRef _Nullable)dataRef
                                         asn:(CFTypeRef _Nullable)asnRef {
    NSDictionary *data = (dataRef && CFGetTypeID(dataRef) == CFDictionaryGetTypeID())
        ? (__bridge NSDictionary *)dataRef
        : nil;
    double nowMs = CACurrentMediaTime() * 1000.0;

    if (code == kDKLSNotifyApplicationTypeChanged) {
        if (!data || !asnRef) return;
        NSString *prevKey = DKReadLSStringSymbol("_kLSPreviousValueKey", @"LSPreviousValue");
        NSString *typeKey = DKReadLSStringSymbol("_kLSApplicationTypeKey", @"ApplicationType");
        NSString *prevType = [data[prevKey] isKindOfClass:NSString.class] ? data[prevKey] : nil;
        NSString *currType = [data[typeKey] isKindOfClass:NSString.class] ? data[typeKey] : nil;
        if (!prevType || !currType) return;
        if ([DKDockModel isBackgroundApplicationTypeString:prevType] ==
            [DKDockModel isBackgroundApplicationTypeString:currType]) {
            return;
        }

        // Exact Dock.app 0x10004c6ac: query full application info dictionary for this ASN
        NSDictionary *info = nil;
        void *h = DKLaunchServicesHandle();
        DKLSCopyApplicationInformationFn copyInfoFn = (DKLSCopyApplicationInformationFn)(h ? dlsym(h, "_LSCopyApplicationInformation") : dlsym(RTLD_DEFAULT, "_LSCopyApplicationInformation"));
        if (copyInfoFn) {
            CFDictionaryRef rawInfo = copyInfoFn(kDKLSDefaultSessionID, asnRef, NULL);
            if (rawInfo) {
                info = CFBridgingRelease(rawInfo);
            }
        }
        if (!info) return;

        NSString *pidKey = DKReadLSStringSymbol("_kLSPIDKey", @"pid");
        NSString *pathKey = DKReadLSStringSymbol("_kLSBundlePathKey", @"LSBundlePath");
        NSString *nameKey = DKReadLSStringSymbol("_kLSDisplayNameKey", @"LSDisplayName");
        NSString *modsKey = DKReadLSStringSymbol("_kLSNotifyLaunchRequestLaunchModifiersKey", @"LSLaunchModifiers");
        NSString *noRecentKey = DKReadLSStringSymbol("_kLSLaunchModifierDoNotAddToRecentApplicationsKey", @"LSLaunchModifierDoNotAddToRecentApplications");

        pid_t pid = [info[pidKey] isKindOfClass:NSNumber.class] ? (pid_t)[info[pidKey] intValue] : 0;
        NSString *bid = [info[@"CFBundleIdentifier"] isKindOfClass:NSString.class] ? info[@"CFBundleIdentifier"] : nil;
        NSString *path = [info[pathKey] isKindOfClass:NSString.class] ? info[pathKey] : nil;
        NSString *label = [info[nameKey] isKindOfClass:NSString.class] ? info[nameKey] : nil;
        NSDictionary *mods = [info[modsKey] isKindOfClass:NSDictionary.class] ? info[modsKey] : nil;
        BOOL doNotAdd = DKPlistObjectIsTruthy(mods[noRecentKey]);

        if (pid > 0 && (bid.length == 0 || path.length == 0 || label.length == 0)) {
            NSRunningApplication *ra = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
            if (ra) {
                if (bid.length == 0) bid = ra.bundleIdentifier;
                if (path.length == 0) path = ra.bundleURL.path;
                if (label.length == 0) label = ra.localizedName;
            }
        }
        [self handleApplicationTypeChangedFromType:prevType
                                            toType:currType
                                               pid:pid
                                  bundleIdentifier:bid
                                              path:path
                                             label:label
                                 doNotAddToRecents:doNotAdd
                                              atMs:nowMs];
        return;
    }

    if (code == kDKLSNotifyApplicationDeath || code == kDKLSNotifyApplicationChildDeath) {
        if (!data) return;
        // Exact Dock 26/27 _handleDeathNotification (0x10004e198): defer cleanup while coalition children survive.
        BOOL hasRemainingChildren = DKPlistObjectIsTruthy(
            data[@"LSApplicationExitedButHasRemainingCoalitionPIDsOrNonForegroundChildrenApplicationsKey"]);
        if (hasRemainingChildren) return;

        NSString *pidKey = DKReadLSStringSymbol("_kLSPIDKey", @"pid");
        pid_t pid = [data[pidKey] isKindOfClass:NSNumber.class] ? (pid_t)[data[pidKey] intValue] : 0;
        if (pid <= 0) return;

        // Exact Dock.app 0x10004e498: clean up minimized window tiles even for dead UIElement/background apps.
        [self removeMinimizedWindowTilesForPID:pid];
        if (code == kDKLSNotifyApplicationChildDeath) {
            [self syncRunningApplications];
        }
    }
}

- (void)removeMinimizedWindowTilesForPID:(pid_t)pid {
    if (pid <= 0) return;
    BOOL removedAny = NO;
    for (NSInteger i = (NSInteger)self.minimizedWindowTiles.count - 1; i >= 0; --i) {
        DKTile *mw = self.minimizedWindowTiles[(NSUInteger)i];
        if (mw.windowOwnerPID == pid) {
            [self.minimizedWindowTiles removeObjectAtIndex:(NSUInteger)i];
            removedAny = YES;
        }
    }
    if (removedAny) {
        [self recomposeTilesAndNotifyAnimate:YES slidePositions:NO];
    }
}

- (void)handleApplicationTypeChangedFromType:(nullable NSString *)previousType
                                      toType:(nullable NSString *)currentType
                                         pid:(pid_t)pid
                            bundleIdentifier:(nullable NSString *)bundleID
                                        path:(nullable NSString *)path
                                       label:(nullable NSString *)label
                           doNotAddToRecents:(BOOL)doNotAdd
                                        atMs:(double)nowMs {
    BOOL prevBG = [DKDockModel isBackgroundApplicationTypeString:previousType];
    BOOL currBG = [DKDockModel isBackgroundApplicationTypeString:currentType];
    if (prevBG == currBG) return;

    if (!currBG) {
        [self handleApplicationBecameForegroundWithPID:pid
                                      bundleIdentifier:bundleID
                                                  path:path
                                                 label:label
                                     doNotAddToRecents:doNotAdd
                                                  atMs:nowMs];
    } else {
        [self handleApplicationBecameBackgroundWithPID:pid
                                      bundleIdentifier:bundleID
                                                  atMs:nowMs];
    }
}

- (nullable DKTile *)handleApplicationBecameForegroundWithPID:(pid_t)pid
                                             bundleIdentifier:(nullable NSString *)bundleID
                                                         path:(nullable NSString *)path
                                                        label:(nullable NSString *)label
                                            doNotAddToRecents:(BOOL)doNotAdd
                                                         atMs:(double)nowMs {
    if ([bundleID isEqualToString:@"com.apple.dock"]) return nil;
    if (doNotAdd && pid > 0) {
        [self.doNotAddToRecentsPIDs addObject:@(pid)];
    }

    if ([bundleID isEqualToString:@"com.apple.finder"]) {
        self.finderTile.running = YES;
        if (pid > 0) self.finderTile.processPID = pid;
        if ([self.delegate respondsToSelector:@selector(dockModelDidUpdateIcons:)]) {
            [self.delegate dockModelDidUpdateIcons:self];
        }
        return self.finderTile;
    }

    // 1. Pinned tile or App Group member: light up indicator immediately with ZERO launch bounce
    //    (exact DockBar._handleLaunchNotification:0x231 @ 0x10004d87c -> addIndicator).
    DKTile *pinned = [self pinnedTileForBundleID:bundleID path:path];
    if (pinned) {
        if (pinned.kind == DKTileKindAppGroup) {
            pinned.running = YES;
            if (pinned.processPID <= 0 && pid > 0) pinned.processPID = pid;
            if (bundleID.length > 0) [self removeRecentWithBundleID:bundleID];
            if ([self.delegate respondsToSelector:@selector(dockModelDidUpdateIcons:)]) {
                [self.delegate dockModelDidUpdateIcons:self];
            }
            return pinned;
        }
        if (pinned.processPID == 0 || pinned.processPID == pid) {
            pinned.launching = NO;
            pinned.running = YES;
            if (pid > 0) pinned.processPID = pid;
            if ([self.delegate respondsToSelector:@selector(dockModelDidUpdateIcons:)]) {
                [self.delegate dockModelDidUpdateIcons:self];
            }
            return pinned;
        }
    }

    // 2. Existing running unpinned tile for this PID -> idempotent refresh
    if (pid > 0) {
        for (DKTile *t in self.runningUnpinnedTiles) {
            if (t.processPID == pid) {
                t.launching = NO;
                t.running = YES;
                if ([self.delegate respondsToSelector:@selector(dockModelDidUpdateIcons:)]) {
                    [self.delegate dockModelDidUpdateIcons:self];
                }
                return t;
            }
        }
    }

    // 3. Promote from recentAppTiles or revive from exitingMiddleTiles, or create transient running tile
    //    (smooth 350ms grow-in, indicator ON immediately, NO launch bounce — app was already running!).
    DKTile *tile = nil;
    for (NSUInteger i = 0; i < self.recentAppTiles.count; ++i) {
        DKTile *cand = self.recentAppTiles[i];
        if ((bundleID.length > 0 && [cand.bundleIdentifier isEqualToString:bundleID]) ||
            (path.length > 0 && [cand.path isEqualToString:path])) {
            tile = cand;
            [self.recentAppTiles removeObjectAtIndex:i];
            break;
        }
    }
    BOOL wasInRecents = (tile != nil);
    if (!tile) {
        for (NSUInteger i = 0; i < self.exitingMiddleTiles.count; ++i) {
            DKTile *cand = self.exitingMiddleTiles[i];
            if ((pid > 0 && cand.processPID == pid) ||
                (bundleID.length > 0 && [cand.bundleIdentifier isEqualToString:bundleID]) ||
                (path.length > 0 && [cand.path isEqualToString:path])) {
                tile = cand;
                [self.exitingMiddleTiles removeObjectAtIndex:i];
                break;
            }
        }
    }
    if (!tile) {
        tile = [[DKTile alloc] initWithKind:DKTileKindApplication];
        tile.bundleIdentifier = bundleID;
        tile.path = path;
        tile.label = label.length > 0 ? label : (path.lastPathComponent.stringByDeletingPathExtension ?: @"App");
        tile.pinned = NO;
        [tile refreshIconForDarkAppearance:self.darkAppearance trashFull:self.trashMonitor.isTrashFull];
    }
    tile.kind = DKTileKindApplication;
    tile.exiting = NO;
    tile.launching = NO;
    tile.running = YES;
    tile.processPID = pid;
    if (!wasInRecents) {
        [tile beginUnpinnedLaunchAnimationAtMs:nowMs];
    }
    [self.runningUnpinnedTiles addObject:tile];
    if (bundleID.length > 0) {
        [self removeRecentWithBundleID:bundleID];
    }
    [self recomposeTilesAndNotifyAnimate:YES slidePositions:NO];
    return tile;
}

- (void)handleApplicationBecameBackgroundWithPID:(pid_t)pid
                                bundleIdentifier:(nullable NSString *)bundleID
                                            atMs:(double)nowMs {
    if (pid > 0) {
        [self.minimizedHiddenPIDs removeObject:@(pid)];
        [self.doNotAddToRecentsPIDs removeObject:@(pid)];
    }

    // 1. If unpinned tile exists for this PID/bundleID -> collapse & vanish smoothly (500ms),
    //    NEVER converting to Recent Applications (app returned to Menu Bar, did not quit as a normal app).
    DKTile *dying = nil;
    for (NSUInteger i = 0; i < self.runningUnpinnedTiles.count; ++i) {
        DKTile *cand = self.runningUnpinnedTiles[i];
        if ((pid > 0 && cand.processPID == pid) ||
            (pid <= 0 && bundleID.length > 0 && [cand.bundleIdentifier isEqualToString:bundleID])) {
            dying = cand;
            [self.runningUnpinnedTiles removeObjectAtIndex:i];
            break;
        }
    }
    if (dying) {
        dying.running = NO;
        dying.launching = NO;
        dying.activeFrontmost = NO;
        dying.layer.activeFrontmost = NO;
        dying.progress = -1.0f;
        dying.statusLabel = nil;
        [dying cancelBounceImmediately];
        [dying beginDeathCollapseAnimationAtMs:nowMs];
        [self.exitingMiddleTiles addObject:dying];
        [self scheduleExitPruneTimer];
        // Preserve any minimized window tiles for this PID: menu-bar apps often demote back to Accessory
        // when their Settings window minimizes while the window itself remains alive and minimized!
        [self recomposeTilesAndNotifyAnimate:YES slidePositions:NO];
        if (pid > 0 && [self.delegate respondsToSelector:@selector(dockModel:applicationDidBecomeBackgroundWithPID:)]) {
            [self.delegate dockModel:self applicationDidBecomeBackgroundWithPID:pid];
        }
        return;
    }

    // 2. Pinned app or App Group member returned to Menu Bar -> stopActingAsProcess cleanly
    BOOL changed = NO;
    for (DKTile *t in self.pinnedAppTiles) {
        if (t.kind == DKTileKindAppGroup) {
            BOOL matchesMember = NO;
            if (bundleID.length > 0) {
                for (DKTileRecord *member in t.groupItems) {
                    if ([member.bundleIdentifier isEqualToString:bundleID]) {
                        matchesMember = YES;
                        break;
                    }
                }
            }
            if (matchesMember || (pid > 0 && t.processPID == pid)) {
                if (self.observeSystem) {
                    [self syncRunningApplications];
                    if (pid > 0 && [self.delegate respondsToSelector:@selector(dockModel:applicationDidBecomeBackgroundWithPID:)]) {
                        [self.delegate dockModel:self applicationDidBecomeBackgroundWithPID:pid];
                    }
                    return;
                }
                t.running = NO;
                t.processPID = 0;
                t.activeFrontmost = NO;
                t.layer.activeFrontmost = NO;
                changed = YES;
            }
            continue;
        }
        if ((pid > 0 && t.processPID == pid) ||
            (pid <= 0 && bundleID.length > 0 && [t.bundleIdentifier isEqualToString:bundleID])) {
            if (self.observeSystem) {
                [self syncRunningApplications];
                if (pid > 0 && [self.delegate respondsToSelector:@selector(dockModel:applicationDidBecomeBackgroundWithPID:)]) {
                    [self.delegate dockModel:self applicationDidBecomeBackgroundWithPID:pid];
                }
                return;
            }
            t.running = NO;
            t.launching = NO;
            t.processPID = 0;
            t.activeFrontmost = NO;
            t.layer.activeFrontmost = NO;
            t.progress = -1.0f;
            t.statusLabel = nil;
            [t cancelBounceImmediately];
            changed = YES;
        }
    }
    // Keep minimized window tiles intact when a menu-bar app returns to background/Accessory while windows are minimized.
    if (changed && [self.delegate respondsToSelector:@selector(dockModelDidUpdateIcons:)]) {
        [self.delegate dockModelDidUpdateIcons:self];
    }
    if (pid > 0 && [self.delegate respondsToSelector:@selector(dockModel:applicationDidBecomeBackgroundWithPID:)]) {
        [self.delegate dockModel:self applicationDidBecomeBackgroundWithPID:pid];
    }
}

#pragma mark - Live NSWorkspace Process Tracking

- (BOOL)shouldDisplayRunningApplication:(NSRunningApplication *)app {
    if (!app || app.isTerminated) return NO;
    // Exact Dock.app policy (14/15/26/27): ONLY Foreground (Regular) apps appear on the Dock.
    // Pure menu-bar (Accessory / LSUIElement) apps stay hidden until they promote to Regular
    // (e.g. when opening their Settings window), at which point they appear and disappear cleanly.
    if (app.activationPolicy != NSApplicationActivationPolicyRegular) return NO;
    if ([app.bundleIdentifier isEqualToString:@"com.apple.dock"]) return NO;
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

    // Match existing unpinned tiles by PID first (supports multiple instances of the same app!),
    // with bundleID fallback for pre-launch stubs that didn't have a PID yet.
    NSMutableDictionary<NSNumber *, DKTile *> *existingByPID = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSString *, DKTile *> *existingStubByBID = [NSMutableDictionary dictionary];
    for (DKTile *t in self.runningUnpinnedTiles) {
        if (t.processPID > 0) {
            existingByPID[@(t.processPID)] = t;
        } else if (t.bundleIdentifier.length > 0 && !existingStubByBID[t.bundleIdentifier]) {
            existingStubByBID[t.bundleIdentifier] = t;
        }
    }
    NSMutableArray<DKTile *> *nextUnpinned = [NSMutableArray array];
    NSMutableSet<NSNumber *> *matchedPinnedPIDs = [NSMutableSet set];
    double nowMs = CACurrentMediaTime() * 1000.0;

    for (NSRunningApplication *app in running) {
        if (![self shouldDisplayRunningApplication:app]) continue;
        NSString *bid = app.bundleIdentifier;
        pid_t pid = app.processIdentifier;
        if ([bid isEqualToString:@"com.apple.finder"]) {
            self.finderTile.processPID = pid;
            self.finderTile.running = YES;
            self.finderTile.hiddenApp = app.isHidden && ![self.minimizedHiddenPIDs containsObject:@(pid)];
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
                // Only claim the pinned tile if another instance hasn't already claimed it
                if (t.processPID == 0 || t.processPID == pid) {
                    matched = t;
                    break;
                }
            }
        }
        if (matched) {
            matched.running = YES;
            matched.processPID = pid;
            matched.hiddenApp = app.isHidden && ![self.minimizedHiddenPIDs containsObject:@(pid)];
            matched.layer.dimmedForHiddenApp = [self shouldDimTileForHiddenApp:app];
            [matchedPinnedPIDs addObject:@(pid)];
            continue;
        }
        if (matchedGroup) {
            matchedGroup.running = YES;
            if (matchedGroup.processPID <= 0) {
                matchedGroup.processPID = pid;
            }
            if (bid.length > 0) {
                [self removeRecentWithBundleID:bid];
            }
            continue;
        }

        // 1. Existing unpinned tile by exact PID (preserves multi-instance tiles cleanly)
        DKTile *unpinned = existingByPID[@(pid)];
        if (unpinned) {
            [existingByPID removeObjectForKey:@(pid)];
        }
        // 2. Pre-launch stub by bundleID (or promoted in-place from recentAppTiles!)
        if (!unpinned && bid.length > 0) {
            unpinned = existingStubByBID[bid];
            if (unpinned) {
                [existingStubByBID removeObjectForKey:bid];
            }
        }
        if (!unpinned && bid.length > 0) {
            // In-place promote from recentAppTiles (0x10004593c convertFromRecentTile)
            for (NSUInteger ri = 0; ri < self.recentAppTiles.count; ++ri) {
                if ([self.recentAppTiles[ri].bundleIdentifier isEqualToString:bid]) {
                    unpinned = self.recentAppTiles[ri];
                    [self.recentAppTiles removeObjectAtIndex:ri];
                    unpinned.kind = DKTileKindApplication;
                    break;
                }
            }
        }
        if (!unpinned) {
            unpinned = [[DKTile alloc] initWithKind:DKTileKindApplication];
            unpinned.bundleIdentifier = bid;
            unpinned.path = app.bundleURL.path;
            unpinned.label = app.localizedName ?: (app.bundleURL.lastPathComponent.stringByDeletingPathExtension ?: @"App");
            unpinned.pinned = NO;
            [unpinned refreshIconForDarkAppearance:self.darkAppearance trashFull:self.trashMonitor.isTrashFull];
            // If sync discovered a newly appeared unpinned app after start, animate 350ms Dock.app grow-in
            if (self.composedTiles.count > 0) {
                [unpinned beginUnpinnedLaunchAnimationAtMs:nowMs];
            }
        }
        // Remove any lingering duplicate in recentAppTiles or exitingMiddleTiles
        if (bid.length > 0) {
            [self removeRecentWithBundleID:bid];
        }
        if (unpinned.exiting) {
            [self.exitingMiddleTiles removeObjectIdenticalTo:unpinned];
            [unpinned beginUnpinnedLaunchAnimationAtMs:nowMs];
        }
        unpinned.running = !unpinned.launching || !self.preferences.launchAnimation;
        unpinned.processPID = pid;
        unpinned.hiddenApp = app.isHidden && ![self.minimizedHiddenPIDs containsObject:@(pid)];
        unpinned.layer.dimmedForHiddenApp = [self shouldDimTileForHiddenApp:app];
        [nextUnpinned addObject:unpinned];
    }

    (void)matchedPinnedPIDs;
    self.runningUnpinnedTiles = nextUnpinned;
    [self applyFrontmostApplication:NSWorkspace.sharedWorkspace.frontmostApplication notify:NO];
    [self recomposeTilesAndNotifyAnimate:YES slidePositions:NO];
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
    // Catch any menu-bar app that promoted to Regular just before activating
    if (app && [self shouldDisplayRunningApplication:app]) {
        pid_t pid = app.processIdentifier;
        DKTile *existing = (pid > 0 ? [self tileForPID:pid] : nil);
        if (!existing || !existing.running) {
            [self handleApplicationBecameForegroundWithPID:pid
                                          bundleIdentifier:app.bundleIdentifier
                                                      path:app.bundleURL.path
                                                     label:app.localizedName
                                         doNotAddToRecents:NO
                                                      atMs:CACurrentMediaTime() * 1000.0];
        }
    }
    [self applyFrontmostApplication:app notify:YES];
}

- (void)removeRecentWithBundleID:(NSString *)bundleID {
    for (NSInteger i = (NSInteger)self.recentAppTiles.count - 1; i >= 0; --i) {
        if ([self.recentAppTiles[(NSUInteger)i].bundleIdentifier isEqualToString:bundleID]) {
            [self.recentAppTiles removeObjectAtIndex:(NSUInteger)i];
        }
    }
}

- (nullable DKTile *)pinnedTileForBundleID:(nullable NSString *)bundleID path:(nullable NSString *)path {
    if ([bundleID isEqualToString:@"com.apple.finder"]) return self.finderTile;
    for (DKTile *t in self.pinnedAppTiles) {
        if (t.kind == DKTileKindAppGroup) {
            for (DKTileRecord *member in t.groupItems) {
                if ((bundleID.length > 0 && [member.bundleIdentifier isEqualToString:bundleID]) ||
                    (path.length > 0 && [member.path isEqualToString:path])) {
                    return t;
                }
            }
            continue;
        }
        if ((bundleID.length > 0 && [t.bundleIdentifier isEqualToString:bundleID]) ||
            (path.length > 0 && [t.path isEqualToString:path])) {
            return t;
        }
    }
    return nil;
}

- (DKTile *)simulateUnpinnedAppWillLaunchWithBundleID:(NSString *)bundleID
                                                 path:(nullable NSString *)path
                                                label:(NSString *)label
                                                  pid:(pid_t)pid
                                                 atMs:(double)nowMs {
    // 1. Check if already in recentAppTiles -> in-place promote (0x10004593c convertFromRecentTile)
    DKTile *tile = nil;
    for (NSUInteger i = 0; i < self.recentAppTiles.count; ++i) {
        DKTile *cand = self.recentAppTiles[i];
        if ((bundleID.length > 0 && [cand.bundleIdentifier isEqualToString:bundleID]) ||
            (path.length > 0 && [cand.path isEqualToString:path])) {
            tile = cand;
            [self.recentAppTiles removeObjectAtIndex:i];
            break;
        }
    }

    if (tile) {
        tile.kind = DKTileKindApplication;
        tile.exiting = NO;
        tile.launching = YES;
        tile.running = !self.preferences.launchAnimation;
        tile.processPID = pid;
        [self.runningUnpinnedTiles addObject:tile];
        [self recomposeTilesAndNotifyAnimate:YES slidePositions:NO];
    } else {
        // 2. Check if already mid-exit in exitingMiddleTiles -> revive smoothly in place
        for (NSUInteger i = 0; i < self.exitingMiddleTiles.count; ++i) {
            DKTile *cand = self.exitingMiddleTiles[i];
            if ((bundleID.length > 0 && [cand.bundleIdentifier isEqualToString:bundleID]) ||
                (path.length > 0 && [cand.path isEqualToString:path])) {
                tile = cand;
                [self.exitingMiddleTiles removeObjectAtIndex:i];
                break;
            }
        }
        if (!tile) {
            tile = [[DKTile alloc] initWithKind:DKTileKindApplication];
            tile.bundleIdentifier = bundleID;
            tile.path = path;
            tile.label = label.length > 0 ? label : @"App";
            tile.pinned = NO;
            [tile refreshIconForDarkAppearance:self.darkAppearance trashFull:self.trashMonitor.isTrashFull];
        }
        tile.kind = DKTileKindApplication;
        tile.launching = YES;
        tile.running = !self.preferences.launchAnimation; // Indicator added on AppLaunchComplete (0x10008e6e4)
        tile.processPID = pid;
        [tile beginUnpinnedLaunchAnimationAtMs:nowMs];
        [self.runningUnpinnedTiles addObject:tile];
        [self recomposeTilesAndNotifyAnimate:YES slidePositions:NO];
    }

    if (tile && !tile.suppressesLaunchBounce &&
        [self.delegate respondsToSelector:@selector(dockModel:tileDidStartLaunching:)]) {
        [self.delegate dockModel:self tileDidStartLaunching:tile];
    }
    return tile;
}

- (void)simulateUnpinnedAppDidLaunchWithPID:(pid_t)pid bundleID:(NSString *)bundleID {
    DKTile *tile = (pid > 0 ? [self tileForPID:pid] : nil) ?: [self tileForBundleIdentifier:bundleID];
    if (tile) {
        tile.launching = NO;
        tile.running = YES;
        if (pid > 0) tile.processPID = pid;
        if ([self.delegate respondsToSelector:@selector(dockModel:tileDidFinishLaunching:)]) {
            [self.delegate dockModel:self tileDidFinishLaunching:tile];
        }
        if ([self.delegate respondsToSelector:@selector(dockModelDidUpdateIcons:)]) {
            [self.delegate dockModelDidUpdateIcons:self];
        }
    }
}

- (void)simulateUnpinnedAppDidTerminateWithPID:(pid_t)pid bundleID:(NSString *)bundleID atMs:(double)nowMs {
    DKTile *dying = nil;
    for (NSUInteger i = 0; i < self.runningUnpinnedTiles.count; ++i) {
        DKTile *cand = self.runningUnpinnedTiles[i];
        if ((pid > 0 && cand.processPID == pid) ||
            (pid <= 0 && bundleID.length > 0 && [cand.bundleIdentifier isEqualToString:bundleID])) {
            dying = cand;
            [self.runningUnpinnedTiles removeObjectAtIndex:i];
            break;
        }
    }
    if (!dying && bundleID.length > 0) {
        for (NSUInteger i = 0; i < self.runningUnpinnedTiles.count; ++i) {
            DKTile *cand = self.runningUnpinnedTiles[i];
            if ([cand.bundleIdentifier isEqualToString:bundleID]) {
                dying = cand;
                [self.runningUnpinnedTiles removeObjectAtIndex:i];
                break;
            }
        }
    }
    if (!dying) return;

    BOOL hasOtherRunningSameBID = NO;
    if (dying.bundleIdentifier.length > 0) {
        for (DKTile *other in self.runningUnpinnedTiles) {
            if ([other.bundleIdentifier isEqualToString:dying.bundleIdentifier]) {
                hasOtherRunningSameBID = YES;
                break;
            }
        }
    }

    BOOL doNotAdd = (dying.processPID > 0 && [self.doNotAddToRecentsPIDs containsObject:@(dying.processPID)]);
    if (dying.processPID > 0) {
        [self.doNotAddToRecentsPIDs removeObject:@(dying.processPID)];
    }

    BOOL keepAsRecent = [DKDockModel shouldKeepUnpinnedTileAsRecentWithPath:dying.path
                                                           bundleIdentifier:dying.bundleIdentifier
                                                                showRecents:self.preferences.showRecents
                                                     hasOtherRunningSameBID:hasOtherRunningSameBID
                                                    transformedToBackground:NO
                                                          doNotAddToRecents:doNotAdd
                                                     enforceRecentLocations:self.observeSystem];

    if (keepAsRecent) {
        // Exact Dock.app 0x10005b604 -> 0x100045b50: in-place convertToRecentTile (zero pop/flicker!)
        if (dying.bundleIdentifier.length > 0) {
            [self removeRecentWithBundleID:dying.bundleIdentifier];
        }
        dying.kind = DKTileKindRecentApp;
        dying.running = NO;
        dying.launching = NO;
        dying.processPID = 0;
        dying.activeFrontmost = NO;
        dying.layer.activeFrontmost = NO;
        [dying cancelBounceImmediately];
        [self.recentAppTiles insertObject:dying atIndex:0];

        NSUInteger maxRec = [self effectiveMaxRecentApps];
        while (self.recentAppTiles.count > maxRec) {
            // Exact Dock.app 0x1000911f0 handleDockEventRecentFileTileRemoved: 500ms shrink + fade
            DKTile *evicted = self.recentAppTiles.lastObject;
            [self.recentAppTiles removeLastObject];
            [evicted beginDeathCollapseAnimationAtMs:nowMs];
            [self.exitingMiddleTiles addObject:evicted];
            [self scheduleExitPruneTimer];
        }
        [self recomposeTilesAndNotifyAnimate:YES slidePositions:NO];
    } else {
        // Exact Dock.app 0x10008e968 handleDockEventAppDeath: 500ms shrink + fade + collapse
        [dying beginDeathCollapseAnimationAtMs:nowMs];
        [self.exitingMiddleTiles addObject:dying];
        [self scheduleExitPruneTimer];
        [self recomposeTilesAndNotifyAnimate:YES slidePositions:NO];
    }
}

- (void)workspaceWillLaunch:(NSNotification *)note {
    NSRunningApplication *app = note.userInfo[NSWorkspaceApplicationKey];
    if (!app || app.activationPolicy != NSApplicationActivationPolicyRegular) return;
    if ([app.bundleIdentifier isEqualToString:@"com.apple.dock"]) return;

    DKTile *pinned = [self pinnedTileForBundleID:app.bundleIdentifier path:app.bundleURL.path];
    if (pinned && (!pinned.running || pinned.processPID == app.processIdentifier)) {
        pinned.launching = YES;
        if (!pinned.suppressesLaunchBounce &&
            [self.delegate respondsToSelector:@selector(dockModel:tileDidStartLaunching:)]) {
            [self.delegate dockModel:self tileDidStartLaunching:pinned];
        }
        return;
    }

    // Check if an unpinned tile for this exact PID already exists
    if (app.processIdentifier > 0 && [self tileForPID:app.processIdentifier] != nil) {
        return;
    }

    NSString *label = app.localizedName ?: (app.bundleURL.lastPathComponent.stringByDeletingPathExtension ?: @"App");
    [self simulateUnpinnedAppWillLaunchWithBundleID:(app.bundleIdentifier ?: @"")
                                               path:app.bundleURL.path
                                              label:label
                                                pid:app.processIdentifier
                                               atMs:CACurrentMediaTime() * 1000.0];
}

- (void)workspaceDidLaunch:(NSNotification *)note {
    NSRunningApplication *app = note.userInfo[NSWorkspaceApplicationKey];
    if (app) {
        DKTile *tile = (app.processIdentifier > 0 ? [self tileForPID:app.processIdentifier] : nil)
            ?: [self tileForBundleIdentifier:app.bundleIdentifier];
        if (tile) {
            tile.launching = NO;
            tile.running = YES;
            tile.processPID = app.processIdentifier;
        }
    }
    [self syncRunningApplications];
    if (app) {
        DKTile *tile = (app.processIdentifier > 0 ? [self tileForPID:app.processIdentifier] : nil)
            ?: [self tileForBundleIdentifier:app.bundleIdentifier];
        if (tile && [self.delegate respondsToSelector:@selector(dockModel:tileDidFinishLaunching:)]) {
            [self.delegate dockModel:self tileDidFinishLaunching:tile];
        }
    }
}

- (void)workspaceDidTerminate:(NSNotification *)note {
    NSRunningApplication *app = note.userInfo[NSWorkspaceApplicationKey];
    if (app) {
        BOOL handledUnpinned = NO;
        for (DKTile *t in self.runningUnpinnedTiles) {
            if ((app.processIdentifier > 0 && t.processPID == app.processIdentifier) ||
                (app.bundleIdentifier.length > 0 && [t.bundleIdentifier isEqualToString:app.bundleIdentifier])) {
                handledUnpinned = YES;
                break;
            }
        }
        if (handledUnpinned) {
            [self simulateUnpinnedAppDidTerminateWithPID:app.processIdentifier
                                                bundleID:(app.bundleIdentifier ?: @"")
                                                    atMs:CACurrentMediaTime() * 1000.0];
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
    BOOL removedGroup = (tile.kind == DKTileKindAppGroup);
    if ([self.pinnedAppTiles containsObject:tile]) {
        [self.pinnedAppTiles removeObject:tile];
        tile.pinned = NO;
        // Only single app tiles transition to running-unpinned on unpin; App Groups must be
        // removed cleanly so running member apps resurface individually via syncRunningApplications.
        if (tile.kind == DKTileKindApplication && tile.running) {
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
        if (removedGroup && self.observeSystem) {
            [self syncRunningApplications];
        } else {
            [self recomposeTilesAndNotifyAnimate:YES];
        }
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
        [self recomposeTilesAndNotifyAnimate:YES slidePositions:YES];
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
        [self recomposeTilesAndNotifyAnimate:YES slidePositions:YES];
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

- (nullable DKTile *)addWebURL:(NSURL *)url title:(nullable NSString *)title atOverallIndex:(NSUInteger)targetIndex {
    if (!url || url.isFileURL) return nil;
    NSString *scheme = url.scheme.lowercaseString;
    if (![scheme isEqualToString:@"http"] && ![scheme isEqualToString:@"https"]) return nil;
    NSString *urlStr = url.absoluteString;
    if (urlStr.length == 0) return nil;

    for (DKTile *t in self.otherTiles) {
        if (t.kind == DKTileKindURL && [t.urlString isEqualToString:urlStr]) {
            return t;
        }
    }

    DKTile *t = [[DKTile alloc] initWithKind:DKTileKindURL];
    t.urlString = urlStr;
    NSString *cleanTitle = [title stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    t.label = (cleanTitle.length > 0) ? cleanTitle : (url.host.length > 0 ? url.host : urlStr);
    t.pinned = YES;
    [t refreshIconForDarkAppearance:self.darkAppearance trashFull:self.trashMonitor.isTrashFull];

    NSUInteger sepIdx = [self.composedTiles indexOfObjectIdenticalTo:self.mainSeparatorTile];
    NSInteger localIdx = (sepIdx == NSNotFound)
        ? (NSInteger)self.otherTiles.count
        : ((NSInteger)targetIndex - (NSInteger)(sepIdx + 1));
    if (localIdx < 0) localIdx = 0;
    if (localIdx > (NSInteger)self.otherTiles.count) localIdx = (NSInteger)self.otherTiles.count;
    [self.otherTiles insertObject:t atIndex:(NSUInteger)localIdx];
    [self persistLayout];
    [self recomposeTilesAndNotifyAnimate:YES slidePositions:NO];
    return t;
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

static BOOL DKTileRecordIsTrash(DKTileRecord * _Nullable r) {
    if (!r) return NO;
    if (r.kind == DKTileKindTrash) return YES;
    NSString *p = r.path ?: @"";
    if ([p hasSuffix:@"/.Trash"] || [p containsString:@"/.Trash/"] || [p containsString:@"/.Trashes"]) {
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
        if (!r || DKTileRecordIsTrash(r) || (r.path.length == 0 && r.bundleIdentifier.length == 0)) continue;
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
    if (sourceTile.kind == DKTileKindTrash || targetTile.kind == DKTileKindTrash) return nil;
    if (sourceTile == self.trashTile || targetTile == self.trashTile) return nil;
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
    if (DKTileRecordIsTrash(appRecord)) return NO;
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

- (nullable DKTile *)moveAppAtIndex:(NSUInteger)index
                      fromGroupTile:(DKTile *)groupTile
                 toDockOverallIndex:(NSUInteger)targetIndex {
    if (!groupTile || groupTile.kind != DKTileKindAppGroup) return nil;
    if (index >= groupTile.groupItems.count) return nil;

    NSMutableArray<DKTileRecord *> *items = [groupTile.groupItems mutableCopy];
    DKTileRecord *removed = items[index];
    [items removeObjectAtIndex:index];
    groupTile.groupItems = items;

    // Avoid duplicating an already-pinned tile for the exact same app
    DKTile *existing = nil;
    for (DKTile *t in self.pinnedAppTiles) {
        if (t.kind != DKTileKindApplication) continue;
        if ((removed.bundleIdentifier.length > 0 && [t.bundleIdentifier isEqualToString:removed.bundleIdentifier]) ||
            (removed.path.length > 0 && [t.path isEqualToString:removed.path])) {
            existing = t;
            break;
        }
    }

    NSInteger localTarget = (NSInteger)targetIndex - 1;
    if (localTarget < 0) localTarget = 0;

    DKTile *resultTile = existing;
    if (resultTile) {
        NSUInteger from = [self.pinnedAppTiles indexOfObjectIdenticalTo:resultTile];
        if (from != NSNotFound) {
            [self.pinnedAppTiles removeObjectAtIndex:from];
            if ((NSInteger)from < localTarget && localTarget > 0) {
                localTarget -= 1;
            }
        }
    } else {
        resultTile = [DKTile tileFromRecord:removed];
        resultTile.kind = DKTileKindApplication;
        resultTile.pinned = YES;
        [resultTile refreshIconForDarkAppearance:self.darkAppearance trashFull:self.trashMonitor.isTrashFull];
    }

    if (localTarget > (NSInteger)self.pinnedAppTiles.count) {
        localTarget = (NSInteger)self.pinnedAppTiles.count;
    }
    [self.pinnedAppTiles insertObject:resultTile atIndex:(NSUInteger)localTarget];

    if (groupTile.groupItems.count == 0) {
        [self.pinnedAppTiles removeObjectIdenticalTo:groupTile];
    } else {
        [groupTile refreshIconForDarkAppearance:self.darkAppearance trashFull:self.trashMonitor.isTrashFull];
    }

    [self persistLayout];
    if (self.observeSystem) {
        [self syncRunningApplications];
    } else {
        [self recomposeTilesAndNotifyAnimate:YES slidePositions:YES];
    }
    return resultTile;
}

- (BOOL)moveAppAtIndex:(NSUInteger)index
         fromGroupTile:(DKTile *)sourceGroup
           toGroupTile:(DKTile *)targetGroup {
    if (!sourceGroup || !targetGroup || sourceGroup == targetGroup) return NO;
    if (sourceGroup.kind != DKTileKindAppGroup || targetGroup.kind != DKTileKindAppGroup) return NO;
    if (index >= sourceGroup.groupItems.count) return NO;

    NSMutableArray<DKTileRecord *> *srcItems = [sourceGroup.groupItems mutableCopy];
    DKTileRecord *moved = srcItems[index];
    [srcItems removeObjectAtIndex:index];
    sourceGroup.groupItems = srcItems;

    NSMutableArray<DKTileRecord *> *dstItems = [targetGroup.groupItems mutableCopy] ?: [NSMutableArray array];
    BOOL dup = NO;
    for (DKTileRecord *ex in dstItems) {
        if (DKGroupRecordMatches(ex, moved)) { dup = YES; break; }
    }
    if (!dup) {
        DKTileRecord *cp = [moved copy];
        cp.kind = DKTileKindApplication;
        cp.pinned = YES;
        [dstItems addObject:cp];
        targetGroup.groupItems = dstItems;
    }

    if (sourceGroup.groupItems.count == 0) {
        [self.pinnedAppTiles removeObjectIdenticalTo:sourceGroup];
    } else {
        [sourceGroup refreshIconForDarkAppearance:self.darkAppearance trashFull:self.trashMonitor.isTrashFull];
    }
    [targetGroup refreshIconForDarkAppearance:self.darkAppearance trashFull:self.trashMonitor.isTrashFull];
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

- (void)refreshAppsLauncherTileLabel {
    BOOL changed = NO;
    NSFileManager *fm = NSFileManager.defaultManager;
    for (DKTile *t in self.pinnedAppTiles) {
        if (!DKTileIsAppsLauncher(t)) continue;
        NSString *want = self.preferences.useZAppsLauncher
            ? @"ZApps"
            : ((t.path.length > 0 && [fm fileExistsAtPath:t.path])
                ? ([fm displayNameAtPath:t.path] ?: @"Apps")
                : @"Apps");
        if (![t.label isEqualToString:want]) {
            t.label = want;
            changed = YES;
        }
    }
    if (changed && [self.delegate respondsToSelector:@selector(dockModelDidUpdateIcons:)]) {
        [self.delegate dockModelDidUpdateIcons:self];
    }
}

- (BOOL)ensureAppsLauncherTileBesideFinder {
    BOOL changed = NO;

    // 1. Drop any legacy standalone /Applications/ZApps.app tile so there is never a duplicate launcher.
    for (NSInteger i = (NSInteger)self.pinnedAppTiles.count - 1; i >= 0; --i) {
        if (DKTileIsLegacyStandaloneZApps(self.pinnedAppTiles[(NSUInteger)i])) {
            [self.pinnedAppTiles removeObjectAtIndex:(NSUInteger)i];
            changed = YES;
        }
    }

    // 2. Find existing Apps.app / Launchpad.app tile or create one, then place at pinnedAppTiles[0] (right beside Finder).
    NSUInteger foundIdx = NSNotFound;
    for (NSUInteger i = 0; i < self.pinnedAppTiles.count; ++i) {
        if (DKTileIsAppsLauncher(self.pinnedAppTiles[i])) {
            foundIdx = i;
            break;
        }
    }

    NSString *launcherPath = DKPreferredSystemAppsLauncherPath();
    NSString *launcherBID = [NSBundle bundleWithPath:launcherPath].bundleIdentifier
        ?: ([launcherPath hasSuffix:@"Launchpad.app"] ? @"com.apple.launchpad.launcher" : @"com.apple.apps.launcher");
    NSString *wantLabel = self.preferences.useZAppsLauncher
        ? @"ZApps"
        : ([NSFileManager.defaultManager displayNameAtPath:launcherPath] ?: @"Apps");

    DKTile *launcherTile = nil;
    if (foundIdx != NSNotFound) {
        launcherTile = self.pinnedAppTiles[foundIdx];
        if (foundIdx != 0) {
            [self.pinnedAppTiles removeObjectAtIndex:foundIdx];
            [self.pinnedAppTiles insertObject:launcherTile atIndex:0];
            changed = YES;
        }
        if (![launcherTile.label isEqualToString:wantLabel]) {
            launcherTile.label = wantLabel;
            changed = YES;
        }
    } else {
        DKTileRecord *rec = [[DKTileRecord alloc] init];
        rec.kind = DKTileKindApplication;
        rec.path = launcherPath;
        rec.bundleIdentifier = launcherBID;
        rec.label = wantLabel;
        rec.pinned = YES;
        launcherTile = [DKTile tileFromRecord:rec];
        launcherTile.pinned = YES;
        [launcherTile refreshIconForDarkAppearance:self.darkAppearance trashFull:self.trashMonitor.isTrashFull];
        [self.pinnedAppTiles insertObject:launcherTile atIndex:0];
        changed = YES;
    }

    if (changed) {
        [self persistLayout];
        [self recomposeTilesAndNotifyAnimate:YES slidePositions:YES];
        if ([self.delegate respondsToSelector:@selector(dockModelDidUpdateIcons:)]) {
            [self.delegate dockModelDidUpdateIcons:self];
        }
    }
    return changed;
}

@end
