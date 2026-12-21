#import "DKTrashMonitor.h"
#import "DKIconAppearanceMonitor.h"
#import <CoreImage/CoreImage.h>
#import <errno.h>
#import <fcntl.h>
#import <string.h>
#import <sys/attr.h>
#import <sys/mount.h>
#import <sys/stat.h>
#import <unistd.h>

typedef struct __attribute__((packed)) {
    uint32_t length;
    uint32_t entryCount;
} DKDirEntryCountBuf;

@interface DKTrashMonitor ()
@property (nonatomic, copy) NSString *trashPath;
@property (nonatomic, assign) BOOL readSystemDockFlag;
@property (nonatomic, strong) NSMutableDictionary<NSString *, dispatch_source_t> *volumeSources;
@property (nonatomic, assign, readwrite) BOOL trashFull;
@property (nonatomic, assign) int trashFD;
@property (nonatomic, strong, nullable) dispatch_source_t vnodeSource;
@property (nonatomic, strong, nullable) dispatch_source_t icloudVnodeSource;
@property (nonatomic, strong, nullable) dispatch_source_t pollTimer;
@property (nonatomic, assign) BOOL hasObservedState;
@property (nonatomic, assign) BOOL lastLocalTrashFull;
@property (nonatomic, assign) BOOL lastDockPrefTrashFull;
@property (nonatomic, assign) BOOL hasObservedDockPref;
@property (nonatomic, assign) BOOL externalTrashFull;
@property (nonatomic, assign) NSUInteger settleGeneration;
@end

@implementation DKTrashMonitor

- (instancetype)init {
    return [self initWithTrashPath:nil readSystemDockFlag:YES];
}

- (instancetype)initWithTrashPath:(nullable NSString *)trashPath readSystemDockFlag:(BOOL)readDockFlag {
    self = [super init];
    if (self) {
        _trashPath = trashPath.length > 0
            ? [trashPath copy]
            : [NSHomeDirectory() stringByAppendingPathComponent:@".Trash"];
        _readSystemDockFlag = readDockFlag;
        _volumeSources = [NSMutableDictionary dictionary];
        _trashFD = -1;
        _trashFull = NO;
        _hasObservedState = NO;
    }
    return self;
}

- (void)dealloc {
    [self stop];
}

- (BOOL)isMonitoringHomeTrash {
    NSString *homeTrash = [NSHomeDirectory() stringByAppendingPathComponent:@".Trash"];
    return self.readSystemDockFlag &&
           [self.trashPath.stringByStandardizingPath isEqualToString:homeTrash.stringByStandardizingPath];
}

- (nullable NSString *)iCloudTrashPath {
    if (![self isMonitoringHomeTrash]) return nil;
    return [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Mobile Documents/com~apple~CloudDocs/.Trash"];
}

- (NSArray<NSString *> *)mountedVolumeTrashPaths {
    if (![self isMonitoringHomeTrash]) return @[];
    NSArray<NSURL *> *volumes = [NSFileManager.defaultManager
        mountedVolumeURLsIncludingResourceValuesForKeys:@[NSURLVolumeIsLocalKey]
                                               options:NSVolumeEnumerationSkipHiddenVolumes];
    NSMutableArray<NSString *> *paths = [NSMutableArray array];
    NSString *uid = [NSString stringWithFormat:@"%u", (unsigned)getuid()];
    for (NSURL *volume in volumes) {
        NSNumber *local = nil;
        if (![volume getResourceValue:&local forKey:NSURLVolumeIsLocalKey error:NULL] ||
            !local.boolValue || ![volume.path hasPrefix:@"/Volumes/"]) continue;
        [paths addObject:[[volume.path stringByAppendingPathComponent:@".Trashes"] stringByAppendingPathComponent:uid]];
    }
    return paths;
}

+ (BOOL)probeDirectoryHasTrashItemsViaKernelMetadataAtPath:(NSString *)dirPath readable:(BOOL * _Nullable)outReadable {
    if (outReadable) *outReadable = NO;
    if (dirPath.length == 0) return NO;

    const char *cpath = dirPath.fileSystemRepresentation;
    if (!cpath || cpath[0] == '\0') return NO;

    uint32_t entryCount = 0;
    BOOL gotCount = NO;

    // 1. Primary kernel VFS probe (works on macOS 14-27 APFS/HFS+ even without TCC Full Disk Access!)
    struct attrlist al;
    memset(&al, 0, sizeof(al));
    al.bitmapcount = ATTR_BIT_MAP_COUNT;
    al.dirattr = ATTR_DIR_ENTRYCOUNT;
    DKDirEntryCountBuf buf;
    memset(&buf, 0, sizeof(buf));
    if (getattrlist(cpath, &al, &buf, sizeof(buf), FSOPT_NOFOLLOW) == 0 && buf.length >= sizeof(buf)) {
        entryCount = buf.entryCount;
        gotCount = YES;
    } else if (errno == ENOENT) {
        if (outReadable) *outReadable = YES;
        return NO;
    }

    // 2. Fallback for filesystems where ATTR_DIR_ENTRYCOUNT is unsupported: APFS/HFS+ st_nlink - 2
    if (!gotCount) {
        struct stat st;
        struct statfs sfs;
        if (lstat(cpath, &st) == 0) {
            if (!S_ISDIR(st.st_mode)) {
                if (outReadable) *outReadable = YES;
                return NO;
            }
            if (statfs(cpath, &sfs) == 0 &&
                (strcmp(sfs.f_fstypename, "apfs") == 0 || strcmp(sfs.f_fstypename, "hfs") == 0) &&
                st.st_nlink >= 2) {
                entryCount = (uint32_t)(st.st_nlink - 2);
                gotCount = YES;
            }
        } else if (errno == ENOENT) {
            if (outReadable) *outReadable = YES;
            return NO;
        }
    }

    if (!gotCount) {
        return NO;
    }

    if (outReadable) *outReadable = YES;
    if (entryCount == 0) {
        return NO;
    }

    // Subtract ignored Finder metadata files (.DS_Store and .localized).
    // lstat() on individual metadata names succeeds on macOS 14-27 without TCC Full Disk Access.
    uint32_t ignored = 0;
    struct stat metaSt;
    NSString *dsStore = [dirPath stringByAppendingPathComponent:@".DS_Store"];
    if (lstat(dsStore.fileSystemRepresentation, &metaSt) == 0) {
        ignored++;
    }
    NSString *localized = [dirPath stringByAppendingPathComponent:@".localized"];
    if (lstat(localized.fileSystemRepresentation, &metaSt) == 0) {
        ignored++;
    }
    return (entryCount > ignored);
}

+ (BOOL)probeDirectoryHasTrashItemsAtPath:(NSString *)dirPath readable:(BOOL * _Nullable)outReadable {
    if (outReadable) *outReadable = NO;
    if (dirPath.length == 0) return NO;

    NSError *err = nil;
    NSArray<NSString *> *items = [NSFileManager.defaultManager contentsOfDirectoryAtPath:dirPath error:&err];
    if (!err && items != nil) {
        if (outReadable) *outReadable = YES;
        for (NSString *name in items) {
            if (![name isEqualToString:@".DS_Store"] && ![name isEqualToString:@".localized"]) {
                return YES;
            }
        }
        return NO;
    }

    if (err && [err.domain isEqualToString:NSCocoaErrorDomain] && err.code == NSFileReadNoSuchFileError) {
        if (outReadable) *outReadable = YES;
        return NO;
    }

    // Without Full Disk Access, contentsOfDirectoryAtPath:~/.Trash returns EPERM on macOS 14-27.
    // Query exact directory entry count directly via Darwin kernel VFS metadata (0ms, zero TCC).
    return [self probeDirectoryHasTrashItemsViaKernelMetadataAtPath:dirPath readable:outReadable];
}

+ (BOOL)reconcileTrashFullWithLocalFull:(BOOL)localFull
                       allLocalReadable:(BOOL)allLocalReadable
                       hadLocalFullPrev:(BOOL)hadLocalFullPrev
                           dockPrefFull:(BOOL)dockPrefFull
                          dockPrefValid:(BOOL)dockPrefValid
                       prevDockPrefFull:(BOOL)prevDockPrefFull
                      prevDockPrefValid:(BOOL)prevDockPrefValid
                       prevExternalFull:(BOOL)prevExternalFull
                        outExternalFull:(BOOL * _Nullable)outExternalFull {
    if (localFull) {
        if (outExternalFull) *outExternalFull = NO;
        return YES;
    }

    if (allLocalReadable) {
        // Local Trash just transitioned FULL -> EMPTY: drop to empty immediately in realtime
        // without waiting for com.apple.dock's delayed/stale trash-full preference flush.
        if (hadLocalFullPrev) {
            if (outExternalFull) *outExternalFull = NO;
            return NO;
        }
        // Honor a fresh NO -> YES transition from com.apple.dock while all local Trashes remain
        // empty (e.g. third-party CloudStorage / FileProvider Trash managed by Finder).
        if (dockPrefValid && dockPrefFull) {
            BOOL freshExternalRise = (prevDockPrefValid && !prevDockPrefFull);
            BOOL keepExternal = (prevExternalFull || freshExternalRise);
            if (outExternalFull) *outExternalFull = keepExternal;
            return keepExternal;
        }
        if (outExternalFull) *outExternalFull = NO;
        return NO;
    }

    // Fallback when local Trash directory could not be inspected at all.
    if (outExternalFull) *outExternalFull = NO;
    return dockPrefValid ? dockPrefFull : NO;
}

- (void)scheduleCoalescedSettleChecks {
    NSUInteger gen = ++self.settleGeneration;
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(120 * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) s = weakSelf;
        if (!s || s.settleGeneration != gen) return;
        [s refreshNow];
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(500 * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) s = weakSelf;
        if (!s || s.settleGeneration != gen) return;
        [s refreshNow];
    });
}

- (void)ensurePrimaryVnodeSource {
    if (self.vnodeSource) return;
    int fd = open(self.trashPath.fileSystemRepresentation, O_EVTONLY | O_CLOEXEC);
    if (fd < 0) return;

    self.trashFD = fd;
    dispatch_source_t src = dispatch_source_create(
        DISPATCH_SOURCE_TYPE_VNODE,
        (uintptr_t)fd,
        DISPATCH_VNODE_WRITE | DISPATCH_VNODE_EXTEND | DISPATCH_VNODE_LINK |
        DISPATCH_VNODE_ATTRIB | DISPATCH_VNODE_DELETE | DISPATCH_VNODE_RENAME | DISPATCH_VNODE_REVOKE,
        dispatch_get_main_queue()
    );
    if (!src) {
        close(fd);
        self.trashFD = -1;
        return;
    }
    __weak typeof(self) weakSelf = self;
    dispatch_source_set_event_handler(src, ^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf || strongSelf.vnodeSource != src) return;
        unsigned long flags = dispatch_source_get_data(src);
        if (flags & (DISPATCH_VNODE_DELETE | DISPATCH_VNODE_RENAME | DISPATCH_VNODE_REVOKE)) {
            dispatch_source_cancel(src);
            strongSelf.vnodeSource = nil;
            strongSelf.trashFD = -1;
            [strongSelf ensurePrimaryVnodeSource];
        }
        [strongSelf refreshNow];
        [strongSelf scheduleCoalescedSettleChecks];
    });
    int closeFD = fd;
    dispatch_source_set_cancel_handler(src, ^{
        close(closeFD);
    });
    self.vnodeSource = src;
    dispatch_resume(src);
}

- (void)ensureICloudTrashVnodeSource {
    if (self.icloudVnodeSource) return;
    NSString *icPath = [self iCloudTrashPath];
    if (icPath.length == 0) return;
    int fd = open(icPath.fileSystemRepresentation, O_EVTONLY | O_CLOEXEC);
    if (fd < 0) return;

    dispatch_source_t src = dispatch_source_create(
        DISPATCH_SOURCE_TYPE_VNODE,
        (uintptr_t)fd,
        DISPATCH_VNODE_WRITE | DISPATCH_VNODE_EXTEND | DISPATCH_VNODE_LINK |
        DISPATCH_VNODE_ATTRIB | DISPATCH_VNODE_DELETE | DISPATCH_VNODE_RENAME | DISPATCH_VNODE_REVOKE,
        dispatch_get_main_queue()
    );
    if (!src) {
        close(fd);
        return;
    }
    __weak typeof(self) weakSelf = self;
    dispatch_source_set_event_handler(src, ^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf || strongSelf.icloudVnodeSource != src) return;
        unsigned long flags = dispatch_source_get_data(src);
        if (flags & (DISPATCH_VNODE_DELETE | DISPATCH_VNODE_RENAME | DISPATCH_VNODE_REVOKE)) {
            dispatch_source_cancel(src);
            strongSelf.icloudVnodeSource = nil;
            [strongSelf ensureICloudTrashVnodeSource];
        }
        [strongSelf refreshNow];
        [strongSelf scheduleCoalescedSettleChecks];
    });
    int closeFD = fd;
    dispatch_source_set_cancel_handler(src, ^{
        close(closeFD);
    });
    self.icloudVnodeSource = src;
    dispatch_resume(src);
}

- (void)syncMountedVolumeSources {
    NSArray<NSString *> *paths = [self mountedVolumeTrashPaths];
    for (NSString *path in self.volumeSources.allKeys) {
        if (![paths containsObject:path]) {
            dispatch_source_cancel(self.volumeSources[path]);
            [self.volumeSources removeObjectForKey:path];
        }
    }
    for (NSString *path in paths) {
        if (self.volumeSources[path]) continue;
        int fd = open(path.fileSystemRepresentation, O_EVTONLY | O_CLOEXEC);
        if (fd < 0) continue;
        dispatch_source_t source = dispatch_source_create(DISPATCH_SOURCE_TYPE_VNODE, (uintptr_t)fd,
            DISPATCH_VNODE_WRITE | DISPATCH_VNODE_EXTEND | DISPATCH_VNODE_LINK | DISPATCH_VNODE_ATTRIB |
            DISPATCH_VNODE_DELETE | DISPATCH_VNODE_RENAME | DISPATCH_VNODE_REVOKE, dispatch_get_main_queue());
        if (!source) {
            close(fd);
            continue;
        }
        __weak typeof(self) weakSelf = self;
        dispatch_source_set_event_handler(source, ^{
            __strong typeof(weakSelf) strongSelf = weakSelf;
            dispatch_source_t current = strongSelf.volumeSources[path];
            if (!current) return;
            unsigned long flags = dispatch_source_get_data(current);
            if (flags & (DISPATCH_VNODE_DELETE | DISPATCH_VNODE_RENAME | DISPATCH_VNODE_REVOKE)) {
                dispatch_source_cancel(current);
                [strongSelf.volumeSources removeObjectForKey:path];
            }
            [strongSelf refreshNow];
            [strongSelf scheduleCoalescedSettleChecks];
        });
        dispatch_source_set_cancel_handler(source, ^{ close(fd); });
        self.volumeSources[path] = source;
        dispatch_resume(source);
    }
}

- (void)mountedVolumesDidChange:(NSNotification *)notification {
    (void)notification;
    [self syncMountedVolumeSources];
    [self refreshNow];
}

- (BOOL)probeTrashFullWithValidFlag:(BOOL *)outValid {
    if (outValid) *outValid = NO;

    BOOL primaryReadable = NO;
    BOOL localFull = [DKTrashMonitor probeDirectoryHasTrashItemsAtPath:self.trashPath readable:&primaryReadable];

    if (!localFull && [self isMonitoringHomeTrash]) {
        for (NSString *path in [self mountedVolumeTrashPaths]) {
            BOOL volReadable = NO;
            if ([DKTrashMonitor probeDirectoryHasTrashItemsAtPath:path readable:&volReadable]) {
                localFull = YES;
                break;
            }
        }
    }

    if (!localFull) {
        NSString *icPath = [self iCloudTrashPath];
        if (icPath.length > 0) {
            BOOL icReadable = NO;
            if ([DKTrashMonitor probeDirectoryHasTrashItemsAtPath:icPath readable:&icReadable]) {
                localFull = YES;
            }
        }
    }

    BOOL dockPrefValid = NO;
    BOOL dockPrefFull = NO;
    if (self.readSystemDockFlag) {
        // Synchronize com.apple.dock before reading so cfprefsd never serves a stale in-process cached value.
        CFPreferencesAppSynchronize(CFSTR("com.apple.dock"));
        CFPropertyListRef val = CFPreferencesCopyAppValue(CFSTR("trash-full"), CFSTR("com.apple.dock"));
        if (val != NULL) {
            if (CFGetTypeID(val) == CFBooleanGetTypeID()) {
                dockPrefFull = CFBooleanGetValue((CFBooleanRef)val);
                dockPrefValid = YES;
            }
            CFRelease(val);
        }
    }

    if (!primaryReadable && !dockPrefValid && !localFull) {
        return self.trashFull;
    }

    BOOL nextExternal = NO;
    BOOL result = [DKTrashMonitor reconcileTrashFullWithLocalFull:localFull
                                                 allLocalReadable:primaryReadable
                                                 hadLocalFullPrev:self.lastLocalTrashFull
                                                     dockPrefFull:dockPrefFull
                                                    dockPrefValid:dockPrefValid
                                                 prevDockPrefFull:self.lastDockPrefTrashFull
                                                prevDockPrefValid:self.hasObservedDockPref
                                                 prevExternalFull:self.externalTrashFull
                                                  outExternalFull:&nextExternal];

    if (primaryReadable || localFull) {
        self.lastLocalTrashFull = localFull;
    }
    if (dockPrefValid) {
        self.lastDockPrefTrashFull = dockPrefFull;
        self.hasObservedDockPref = YES;
    }
    self.externalTrashFull = nextExternal;

    if (outValid) *outValid = YES;
    return result;
}

- (BOOL)refreshNow {
    BOOL valid = NO;
    BOOL next = [self probeTrashFullWithValidFlag:&valid];
    if (!valid && self.hasObservedState) {
        return NO;
    }
    BOOL changed = (!self.hasObservedState || next != self.trashFull);
    self.hasObservedState = YES;
    self.trashFull = next;
    if (changed && self.onChange) {
        self.onChange(next);
    }
    return changed;
}

- (void)start {
    [self stop];
    if (self.readSystemDockFlag) {
        NSNotificationCenter *center = NSWorkspace.sharedWorkspace.notificationCenter;
        [center addObserver:self selector:@selector(mountedVolumesDidChange:) name:NSWorkspaceDidMountNotification object:nil];
        [center addObserver:self selector:@selector(mountedVolumesDidChange:) name:NSWorkspaceDidUnmountNotification object:nil];
        [self syncMountedVolumeSources];
        [self ensureICloudTrashVnodeSource];
    }
    [self ensurePrimaryVnodeSource];
    [self refreshNow];

    // Low-cost fallback timer (2s with real-time vnode watcher active, 750ms otherwise)
    // catches newly created volume/iCloud .Trash folders & third-party FileProvider Trash updates.
    uint64_t intervalNs = self.vnodeSource ? (2ULL * NSEC_PER_SEC) : (750ULL * NSEC_PER_MSEC);
    uint64_t leewayNs = self.vnodeSource ? (300ULL * NSEC_PER_MSEC) : (150ULL * NSEC_PER_MSEC);
    dispatch_source_t timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
    dispatch_source_set_timer(timer, dispatch_time(DISPATCH_TIME_NOW, (int64_t)intervalNs), intervalNs, leewayNs);
    __weak typeof(self) weakSelf = self;
    dispatch_source_set_event_handler(timer, ^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) return;
        [strongSelf ensurePrimaryVnodeSource];
        if (strongSelf.readSystemDockFlag) {
            [strongSelf ensureICloudTrashVnodeSource];
            [strongSelf syncMountedVolumeSources];
        }
        [strongSelf refreshNow];
    });
    self.pollTimer = timer;
    dispatch_resume(timer);
}

- (void)stop {
    self.settleGeneration++;
    if (self.readSystemDockFlag) {
        NSNotificationCenter *center = NSWorkspace.sharedWorkspace.notificationCenter;
        [center removeObserver:self name:NSWorkspaceDidMountNotification object:nil];
        [center removeObserver:self name:NSWorkspaceDidUnmountNotification object:nil];
    }
    for (dispatch_source_t source in self.volumeSources.allValues) dispatch_source_cancel(source);
    [self.volumeSources removeAllObjects];
    if (self.icloudVnodeSource) {
        dispatch_source_cancel(self.icloudVnodeSource);
        self.icloudVnodeSource = nil;
    }
    if (self.vnodeSource) {
        dispatch_source_cancel(self.vnodeSource);
        self.vnodeSource = nil;
        self.trashFD = -1;
    } else if (self.trashFD >= 0) {
        close(self.trashFD);
        self.trashFD = -1;
    }
    if (self.pollTimer) {
        dispatch_source_cancel(self.pollTimer);
        self.pollTimer = nil;
    }
}

- (void)recoverAfterSystemWake {
    BOOL wasActive = (self.vnodeSource != nil || self.pollTimer != nil);
    if (wasActive) {
        [self start];
    } else {
        [self refreshNow];
    }
}

+ (nullable NSString *)resolvedAssetPathInDirectory:(NSString *)resourcesDir
                                              bases:(NSArray<NSString *> *)bases
                                     darkAppearance:(BOOL)dark {
    if (resourcesDir.length == 0 || bases.count == 0) return nil;
    NSArray<NSString *> *suffixes = dark ? @[@"2@2x.png", @"2.png", @"@2x.png", @".png"] : @[@"@2x.png", @".png"];
    NSFileManager *fm = NSFileManager.defaultManager;
    for (NSString *base in bases) {
        for (NSString *suffix in suffixes) {
            NSString *path = [resourcesDir stringByAppendingPathComponent:[base stringByAppendingString:suffix]];
            if ([fm fileExistsAtPath:path]) {
                return path;
            }
        }
    }
    return nil;
}

+ (nullable NSString *)resolvedTrashIconPathInDirectory:(NSString *)resourcesDir
                                                   full:(BOOL)full
                                         darkAppearance:(BOOL)dark {
    return [self resolvedTrashIconPathInDirectory:resourcesDir
                                             full:full
                                            style:(dark ? DKIconAppearanceStyleDefaultDark : DKIconAppearanceStyleDefaultLight)
                                   darkAppearance:dark];
}

+ (nullable NSString *)resolvedTrashIconPathInDirectory:(NSString *)resourcesDir
                                                   full:(BOOL)full
                                                  style:(DKIconAppearanceStyle)style
                                         darkAppearance:(BOOL)dark {
    if (resourcesDir.length == 0) return nil;
    // Verified across macOS 14.6.1, 15.8.4, 26.7.4, and 27.2.1 Dock.app:
    // - Dark Mode Trash assets use suffix "2" (s-trashfull2@2x.png / trashfull2@2x.png), never "-dark".
    // - macOS 26/27 ClearLight (2) & ClearDark (3) full Trash use s-trashfull-clear / s-trashfull-clear2.
    BOOL isClear = (style == DKIconAppearanceStyleClearLight || style == DKIconAppearanceStyleClearDark);
    BOOL effectiveDark = dark || (style == DKIconAppearanceStyleDefaultDark ||
                                  style == DKIconAppearanceStyleClearDark ||
                                  style == DKIconAppearanceStyleTintedDark);
    if (full && isClear) {
        NSString *clearPath = [self resolvedAssetPathInDirectory:resourcesDir
                                                           bases:@[@"s-trashfull-clear"]
                                                  darkAppearance:effectiveDark];
        if (clearPath.length > 0) return clearPath;
    }
    NSArray<NSString *> *bases = full ? @[@"s-trashfull", @"trashfull"] : @[@"s-trashempty", @"trashempty"];
    return [self resolvedAssetPathInDirectory:resourcesDir bases:bases darkAppearance:effectiveDark];
}

+ (nullable NSImage *)tintedTrashPaperFromBackground:(NSImage *)background
                                          foreground:(NSImage *)foreground
                                           tintColor:(NSColor *)tintColor
                                      darkAppearance:(BOOL)dark {
    if (!background || !foreground || !tintColor) return nil;
    NSRect proposed = NSMakeRect(0.0, 0.0, 256.0, 256.0);
    NSAffineTransform *scale2x = [NSAffineTransform transform];
    [scale2x scaleBy:2.0];
    CGImageRef bgCG = [background CGImageForProposedRect:&proposed context:nil hints:@{ NSImageHintCTM: scale2x }];
    if (!bgCG) bgCG = [background CGImageForProposedRect:&proposed context:nil hints:nil];
    CGImageRef fgCG = [foreground CGImageForProposedRect:&proposed context:nil hints:@{ NSImageHintCTM: scale2x }];
    if (!fgCG) fgCG = [foreground CGImageForProposedRect:&proposed context:nil hints:nil];
    if (!bgCG || !fgCG) return nil;

    // Exact Dock 26.7.4 / 27.2.1 DOCKTrashTile pipeline (0x1000090ac & 0x1000e255c):
    // Rec.709 luminance (0.2126, 0.7152, 0.0722) + 1.5x saturation tint applied ONLY to
    // s-trashfull-background (the crumpled paper inside), then untinted s-trashfull-foreground[2]
    // glass basket composited strictly on top!
    NSColor *srgb = [tintColor colorUsingColorSpace:NSColorSpace.sRGBColorSpace] ?: tintColor;
    CGFloat tr = srgb.redComponent;
    CGFloat tg = srgb.greenComponent;
    CGFloat tb = srgb.blueComponent;
    // Slight dark/light luminance lift matching Apple's YCbCr saturation 1.5 tint curve
    CGFloat gain = dark ? 1.12 : 1.05;
    CGFloat bias = dark ? 0.04 : 0.14;

    CIImage *bgCI = [CIImage imageWithCGImage:bgCG];
    CIFilter *mat = [CIFilter filterWithName:@"CIColorMatrix"];
    [mat setValue:bgCI forKey:kCIInputImageKey];
    [mat setValue:[CIVector vectorWithX:0.2126 * tr * gain Y:0.7152 * tr * gain Z:0.0722 * tr * gain W:0.0] forKey:@"inputRVector"];
    [mat setValue:[CIVector vectorWithX:0.2126 * tg * gain Y:0.7152 * tg * gain Z:0.0722 * tg * gain W:0.0] forKey:@"inputGVector"];
    [mat setValue:[CIVector vectorWithX:0.2126 * tb * gain Y:0.7152 * tb * gain Z:0.0722 * tb * gain W:0.0] forKey:@"inputBVector"];
    [mat setValue:[CIVector vectorWithX:0.0 Y:0.0 Z:0.0 W:1.0] forKey:@"inputAVector"];
    [mat setValue:[CIVector vectorWithX:tr * bias Y:tg * bias Z:tb * bias W:0.0] forKey:@"inputBiasVector"];

    CIImage *tintedPaper = mat.outputImage ?: bgCI;
    CIFilter *sat = [CIFilter filterWithName:@"CIColorControls"];
    [sat setValue:tintedPaper forKey:kCIInputImageKey];
    [sat setValue:@1.5 forKey:kCIInputSaturationKey];
    if (sat.outputImage) tintedPaper = sat.outputImage;

    CIImage *fgCI = [CIImage imageWithCGImage:fgCG];
    CIFilter *over = [CIFilter filterWithName:@"CISourceOverCompositing"];
    [over setValue:fgCI forKey:kCIInputImageKey];
    [over setValue:tintedPaper forKey:kCIInputBackgroundImageKey];
    CIImage *composed = over.outputImage ?: fgCI;

    static CIContext *trashCIContext = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        trashCIContext = [CIContext contextWithOptions:@{ kCIContextUseSoftwareRenderer: @NO }];
    });
    CGRect extent = CGRectUnion(bgCI.extent, fgCI.extent);
    CGImageRef outCG = [trashCIContext createCGImage:composed fromRect:extent];
    if (!outCG) return nil;

    NSSize logicalSz = background.size.width > 1.0 ? background.size : NSMakeSize(128.0, 128.0);
    NSImage *result = [[NSImage alloc] initWithCGImage:outCG size:logicalSz];
    CGImageRelease(outCG);
    return result;
}

+ (nullable NSImage *)trashIconInDirectory:(NSString *)resourcesDir
                                      full:(BOOL)full
                                     style:(DKIconAppearanceStyle)style
                                 tintColor:(nullable NSColor *)tintColor
                            darkAppearance:(BOOL)dark {
    if (resourcesDir.length == 0) return nil;
    BOOL isTinted = (style == DKIconAppearanceStyleTintedLight || style == DKIconAppearanceStyleTintedDark);
    BOOL effectiveDark = dark || (style == DKIconAppearanceStyleDefaultDark ||
                                  style == DKIconAppearanceStyleClearDark ||
                                  style == DKIconAppearanceStyleTintedDark);

    // Full Trash in TintedLight / TintedDark: tint ONLY s-trashfull-background paper, keep basket untinted!
    if (full && isTinted && tintColor != nil) {
        NSString *bgPath = [self resolvedAssetPathInDirectory:resourcesDir
                                                        bases:@[@"s-trashfull-background"]
                                               darkAppearance:NO];
        NSString *fgPath = [self resolvedAssetPathInDirectory:resourcesDir
                                                        bases:@[@"s-trashfull-foreground"]
                                               darkAppearance:effectiveDark];
        if (bgPath.length > 0 && fgPath.length > 0) {
            NSImage *bgImg = [[NSImage alloc] initWithContentsOfFile:bgPath];
            NSImage *fgImg = [[NSImage alloc] initWithContentsOfFile:fgPath];
            NSImage *composed = [self tintedTrashPaperFromBackground:bgImg
                                                          foreground:fgImg
                                                           tintColor:tintColor
                                                      darkAppearance:effectiveDark];
            if (composed && composed.size.width > 0) {
                return composed;
            }
        }
    }

    NSString *path = [self resolvedTrashIconPathInDirectory:resourcesDir
                                                       full:full
                                                      style:style
                                             darkAppearance:effectiveDark];
    if (path.length > 0) {
        NSImage *img = [[NSImage alloc] initWithContentsOfFile:path];
        if (img.size.width > 0) return img;
    }
    return nil;
}

+ (NSImage *)trashIconForFull:(BOOL)full darkAppearance:(BOOL)dark {
    return [self trashIconForFull:full
                            style:(dark ? DKIconAppearanceStyleDefaultDark : DKIconAppearanceStyleDefaultLight)
                        tintColor:nil
                   darkAppearance:dark];
}

+ (NSImage *)trashIconForFull:(BOOL)full
                        style:(DKIconAppearanceStyle)style
                    tintColor:(nullable NSColor *)tintColor
               darkAppearance:(BOOL)dark {
    // Load system Dock.app runtime assets (never bundled inside Cove)
    NSString *resDir = @"/System/Library/CoreServices/Dock.app/Contents/Resources";
    NSImage *native = [self trashIconInDirectory:resDir
                                            full:full
                                           style:style
                                       tintColor:tintColor
                                  darkAppearance:dark];
    if (native && native.size.width > 0) {
        return native;
    }

    NSString *coreTypes = @"/System/Library/CoreServices/CoreTypes.bundle/Contents/Resources";
    NSString *coreIcon = full ? @"FullTrashIcon.icns" : @"TrashIcon.icns";
    NSImage *systemImage = [[NSImage alloc] initWithContentsOfFile:[coreTypes stringByAppendingPathComponent:coreIcon]];
    if (systemImage.size.width > 0) return systemImage;

    NSImageName fallbackName = full ? NSImageNameTrashFull : NSImageNameTrashEmpty;
    NSImage *fallback = [NSImage imageNamed:fallbackName];
    return fallback ?: [[NSImage alloc] initWithSize:NSMakeSize(128, 128)];
}

+ (NSImage *)ejectIconForDarkAppearance:(BOOL)dark {
    (void)dark;
    NSString *resDir = @"/System/Library/CoreServices/Dock.app/Contents/Resources";
    NSArray<NSString *> *candidates = @[ @"ejectmedia@2x.png", @"ejectmedia.png" ];
    for (NSString *file in candidates) {
        NSString *fullPath = [resDir stringByAppendingPathComponent:file];
        if ([NSFileManager.defaultManager fileExistsAtPath:fullPath]) {
            NSImage *img = [[NSImage alloc] initWithContentsOfFile:fullPath];
            if (img && img.size.width > 0) {
                return img;
            }
        }
    }
    if (@available(macOS 11.0, *)) {
        NSImage *sym = [NSImage imageWithSystemSymbolName:@"eject.fill" accessibilityDescription:@"Eject"];
        if (sym) {
            NSImageSymbolConfiguration *cfg = [NSImageSymbolConfiguration configurationWithPointSize:72.0 weight:NSFontWeightMedium];
            NSImage *configured = [sym imageWithSymbolConfiguration:cfg];
            if (configured) return configured;
        }
    }
    return [[NSImage alloc] initWithSize:NSMakeSize(128, 128)];
}

+ (NSImage *)calendarIconForDate:(NSDate *)date size:(CGFloat)size {
    return [self calendarIconForDate:date
                                size:size
                         modernStyle:DKIconAppearanceMonitor.sharedMonitor.supportsSystemIconAppearance];
}

+ (NSImage *)calendarIconForDate:(NSDate *)date size:(CGFloat)size modernStyle:(BOOL)modernStyle {
    CGFloat pt = (size >= 128.0) ? size : 256.0;
    NSDate *targetDate = date ?: NSDate.date;

    // When requested era matches the running OS, prefer Apple's genuine CalendarUIKit CUIKIcon
    // (Calendar.docktileplugin @ 0xec8: [[ISIcon alloc] initWithDate:calendar:format:0]) so
    // macOS 14/15 and 26/27 render 100% authentic Apple Calendar typography, shading, and themes.
    DKIconAppearanceMonitor *mon = DKIconAppearanceMonitor.sharedMonitor;
    if (modernStyle == mon.supportsSystemIconAppearance) {
        NSImage *nativeCal = [mon calendarIconForDate:targetDate size:pt forGlassBackdrop:NO];
        if (nativeCal && nativeCal.size.width > 0) {
            return nativeCal;
        }
    }

    if (!modernStyle) {
        // Authentic macOS 14 Sonoma / 15 Sequoia Calendar icon:
        // White squircle with solid crimson-red top month bar + bold white abbreviated month + dark day numeral.
        return [NSImage imageWithSize:NSMakeSize(pt, pt) flipped:NO drawingHandler:^BOOL(NSRect dstRect) {
            CGFloat w = dstRect.size.width;
            CGFloat h = dstRect.size.height;
            CGFloat pad = w * 0.095;
            NSRect card = NSMakeRect(pad, pad, w - 2.0 * pad, h - 2.0 * pad);
            CGFloat radius = card.size.width * 0.225;
            NSBezierPath *cardPath = [NSBezierPath bezierPathWithRoundedRect:card xRadius:radius yRadius:radius];

            [NSGraphicsContext saveGraphicsState];
            NSShadow *shadow = [[NSShadow alloc] init];
            shadow.shadowColor = [NSColor colorWithWhite:0.0 alpha:0.24];
            shadow.shadowOffset = NSMakeSize(0.0, -w * 0.018);
            shadow.shadowBlurRadius = w * 0.035;
            [shadow set];

            NSGradient *bodyGrad = [[NSGradient alloc]
                initWithStartingColor:[NSColor colorWithSRGBRed:1.0 green:1.0 blue:1.0 alpha:1.0]
                          endingColor:[NSColor colorWithSRGBRed:0.945 green:0.948 blue:0.960 alpha:1.0]];
            [bodyGrad drawInBezierPath:cardPath angle:-90.0];
            [NSGraphicsContext restoreGraphicsState];

            [NSGraphicsContext saveGraphicsState];
            [cardPath addClip];

            CGFloat headerH = card.size.height * 0.295;
            NSRect headerRect = NSMakeRect(card.origin.x, NSMaxY(card) - headerH, card.size.width, headerH);
            NSGradient *headerGrad = [[NSGradient alloc]
                initWithStartingColor:[NSColor colorWithSRGBRed:0.945 green:0.275 blue:0.243 alpha:1.0]
                          endingColor:[NSColor colorWithSRGBRed:0.845 green:0.155 blue:0.130 alpha:1.0]];
            [headerGrad drawInRect:headerRect angle:-90.0];

            [[NSColor colorWithSRGBRed:0.60 green:0.08 blue:0.07 alpha:0.24] setFill];
            NSRectFillUsingOperation(NSMakeRect(card.origin.x, NSMinY(headerRect), card.size.width, MAX(1.0, w * 0.006)),
                                     NSCompositingOperationSourceOver);

            NSDateFormatter *mf = [[NSDateFormatter alloc] init];
            mf.locale = NSLocale.currentLocale;
            mf.dateFormat = @"MMM";
            NSString *monthStr = [[mf stringFromDate:targetDate] uppercaseStringWithLocale:NSLocale.currentLocale];

            NSDateFormatter *df = [[NSDateFormatter alloc] init];
            df.locale = NSLocale.currentLocale;
            df.dateFormat = @"d";
            NSString *dayStr = [df stringFromDate:targetDate];

            NSMutableParagraphStyle *para = [[NSMutableParagraphStyle alloc] init];
            para.alignment = NSTextAlignmentCenter;

            CGFloat maxMonthW = card.size.width * 0.82;
            CGFloat monthFontSize = headerH * 0.56;
            NSDictionary *monthAttrs = nil;
            NSSize msz = NSZeroSize;
            for (int tries = 0; tries < 6; ++tries) {
                monthAttrs = @{
                    NSFontAttributeName: [NSFont systemFontOfSize:monthFontSize weight:NSFontWeightBold],
                    NSForegroundColorAttributeName: NSColor.whiteColor,
                    NSParagraphStyleAttributeName: para,
                };
                msz = [monthStr sizeWithAttributes:monthAttrs];
                if (msz.width <= maxMonthW) break;
                monthFontSize *= (maxMonthW / msz.width) * 0.96;
            }
            NSRect mRect = NSMakeRect(card.origin.x + (card.size.width - maxMonthW) * 0.5,
                                      NSMinY(headerRect) + (headerH - msz.height) * 0.46,
                                      maxMonthW,
                                      msz.height + 2.0);
            [monthStr drawInRect:mRect withAttributes:monthAttrs];

            CGFloat bodyH = card.size.height - headerH;
            NSDictionary *dayAttrs = @{
                NSFontAttributeName: [NSFont systemFontOfSize:card.size.height * 0.50 weight:NSFontWeightRegular],
                NSForegroundColorAttributeName: [NSColor colorWithWhite:0.12 alpha:1.0],
                NSParagraphStyleAttributeName: para,
            };
            NSSize dsz = [dayStr sizeWithAttributes:dayAttrs];
            NSRect dRect = NSMakeRect(card.origin.x,
                                      card.origin.y + (bodyH - dsz.height) * 0.52,
                                      card.size.width,
                                      dsz.height);
            [dayStr drawInRect:dRect withAttributes:dayAttrs];

            [[NSColor colorWithWhite:0.0 alpha:0.10] setStroke];
            cardPath.lineWidth = MAX(1.0, w * 0.008);
            [cardPath stroke];

            [NSGraphicsContext restoreGraphicsState];
            return YES;
        }];
    }

    DKIconAppearanceStyle style = mon.style;
    NSColor *tint = mon.tintColor;
    NSImage *image = [NSImage imageWithSize:NSMakeSize(pt, pt) flipped:NO drawingHandler:^BOOL(NSRect dstRect) {
        CGFloat w = dstRect.size.width;
        CGFloat h = dstRect.size.height;
        CGFloat pad = w * 0.095;
        NSRect card = NSMakeRect(pad, pad, w - 2.0 * pad, h - 2.0 * pad);
        CGFloat radius = card.size.width * 0.225;

        [NSGraphicsContext saveGraphicsState];

        NSShadow *shadow = [[NSShadow alloc] init];
        shadow.shadowColor = [NSColor colorWithWhite:0.0 alpha:0.24];
        shadow.shadowOffset = NSMakeSize(0, -w * 0.018);
        shadow.shadowBlurRadius = w * 0.035;
        [shadow set];

        // macOS 26/27 Calendar icon adapting 1:1 across Default Light, Dark, Clear, and Tinted icon styles
        NSBezierPath *cardPath = [NSBezierPath bezierPathWithRoundedRect:card xRadius:radius yRadius:radius];
        NSColor *weekdayColor = [NSColor colorWithSRGBRed:0.92 green:0.22 blue:0.20 alpha:1.0];
        NSColor *dayColor = [NSColor colorWithWhite:0.08 alpha:1.0];
        NSColor *rimColor = [NSColor colorWithWhite:0.0 alpha:0.08];
        NSGradient *bgGrad = nil;

        if (style == DKIconAppearanceStyleDefaultDark) {
            bgGrad = [[NSGradient alloc]
                initWithStartingColor:[NSColor colorWithSRGBRed:0.165 green:0.168 blue:0.184 alpha:1.0]
                          endingColor:[NSColor colorWithSRGBRed:0.095 green:0.098 blue:0.112 alpha:1.0]];
            weekdayColor = [NSColor colorWithSRGBRed:1.0 green:0.29 blue:0.25 alpha:1.0];
            dayColor = [NSColor colorWithWhite:0.97 alpha:1.0];
            rimColor = [NSColor colorWithWhite:1.0 alpha:0.16];
        } else if (style == DKIconAppearanceStyleClearLight) {
            bgGrad = [[NSGradient alloc]
                initWithStartingColor:[NSColor colorWithSRGBRed:0.86 green:0.88 blue:0.91 alpha:0.62]
                          endingColor:[NSColor colorWithSRGBRed:0.66 green:0.68 blue:0.72 alpha:0.56]];
            weekdayColor = [NSColor colorWithWhite:1.0 alpha:0.95];
            dayColor = [NSColor colorWithWhite:1.0 alpha:0.98];
            rimColor = [NSColor colorWithWhite:1.0 alpha:0.55];
        } else if (style == DKIconAppearanceStyleClearDark) {
            bgGrad = [[NSGradient alloc]
                initWithStartingColor:[NSColor colorWithSRGBRed:0.26 green:0.28 blue:0.32 alpha:0.68]
                          endingColor:[NSColor colorWithSRGBRed:0.12 green:0.13 blue:0.16 alpha:0.72]];
            weekdayColor = [NSColor colorWithWhite:0.96 alpha:0.88];
            dayColor = [NSColor colorWithWhite:1.0 alpha:0.96];
            rimColor = [NSColor colorWithWhite:1.0 alpha:0.36];
        } else if (style == DKIconAppearanceStyleTintedLight) {
            NSColor *t = [tint colorUsingColorSpace:NSColorSpace.sRGBColorSpace]
                ?: [NSColor colorWithSRGBRed:0.55 green:0.55 blue:0.58 alpha:1.0];
            NSColor *topC = [t blendedColorWithFraction:0.30 ofColor:NSColor.whiteColor] ?: t;
            NSColor *botC = [t blendedColorWithFraction:0.18 ofColor:NSColor.blackColor] ?: t;
            bgGrad = [[NSGradient alloc] initWithStartingColor:[topC colorWithAlphaComponent:0.88]
                                                   endingColor:[botC colorWithAlphaComponent:0.84]];
            weekdayColor = [NSColor colorWithWhite:1.0 alpha:0.90];
            dayColor = [NSColor colorWithWhite:1.0 alpha:0.98];
            rimColor = [NSColor colorWithWhite:1.0 alpha:0.46];
        } else if (style == DKIconAppearanceStyleTintedDark) {
            NSColor *t = [tint colorUsingColorSpace:NSColorSpace.sRGBColorSpace]
                ?: [NSColor colorWithSRGBRed:0.55 green:0.55 blue:0.58 alpha:1.0];
            NSColor *hi = [t blendedColorWithFraction:0.24 ofColor:NSColor.whiteColor] ?: t;
            bgGrad = [[NSGradient alloc]
                initWithStartingColor:[NSColor colorWithSRGBRed:0.15 green:0.155 blue:0.17 alpha:0.96]
                          endingColor:[NSColor colorWithSRGBRed:0.085 green:0.09 blue:0.10 alpha:0.98]];
            weekdayColor = hi;
            dayColor = hi;
            rimColor = [hi colorWithAlphaComponent:0.32];
        } else {
            bgGrad = [[NSGradient alloc]
                initWithStartingColor:[NSColor colorWithSRGBRed:1.0 green:1.0 blue:1.0 alpha:1.0]
                          endingColor:[NSColor colorWithSRGBRed:0.945 green:0.948 blue:0.96 alpha:1.0]];
        }
        [bgGrad drawInBezierPath:cardPath angle:-90.0];

        [NSGraphicsContext restoreGraphicsState];

        [NSGraphicsContext saveGraphicsState];
        [cardPath addClip];

        // Subtle glass rim around icon card
        [rimColor setStroke];
        cardPath.lineWidth = MAX(1.0, w * 0.008);
        [cardPath stroke];

        // Full localized weekday name (e.g. "Chủ Nhật" / "Sunday") like macOS 27 Calendar
        NSDateFormatter *wf = [[NSDateFormatter alloc] init];
        wf.locale = NSLocale.currentLocale;
        wf.dateFormat = @"EEEE";
        NSString *weekday = [wf stringFromDate:date];
        if (weekday.length > 0) {
            weekday = [weekday capitalizedStringWithLocale:NSLocale.currentLocale];
        }

        NSDateFormatter *df = [[NSDateFormatter alloc] init];
        df.locale = NSLocale.currentLocale;
        df.dateFormat = @"d";
        NSString *dayStr = [df stringFromDate:date];

        NSMutableParagraphStyle *para = [[NSMutableParagraphStyle alloc] init];
        para.alignment = NSTextAlignmentCenter;

        // Fit weekday font cleanly inside card width
        CGFloat maxTextW = card.size.width * 0.86;
        CGFloat headerFontSize = card.size.height * 0.175;
        NSDictionary *headerAttrs = nil;
        NSSize hsz = NSZeroSize;
        for (int tries = 0; tries < 6; ++tries) {
            headerAttrs = @{
                NSFontAttributeName: [NSFont systemFontOfSize:headerFontSize weight:NSFontWeightSemibold],
                NSForegroundColorAttributeName: weekdayColor,
                NSParagraphStyleAttributeName: para,
            };
            hsz = [weekday sizeWithAttributes:headerAttrs];
            if (hsz.width <= maxTextW) break;
            headerFontSize *= (maxTextW / hsz.width) * 0.96;
        }

        NSRect hRect = NSMakeRect(card.origin.x + (card.size.width - maxTextW) * 0.5,
                                  NSMaxY(card) - card.size.height * 0.11 - hsz.height,
                                  maxTextW,
                                  hsz.height + 4.0);
        [weekday drawInRect:hRect withAttributes:headerAttrs];

        NSDictionary *dayAttrs = @{
            NSFontAttributeName: [NSFont systemFontOfSize:card.size.height * 0.56 weight:NSFontWeightRegular],
            NSForegroundColorAttributeName: dayColor,
            NSParagraphStyleAttributeName: para,
        };
        NSSize dsz = [dayStr sizeWithAttributes:dayAttrs];
        NSRect dRect = NSMakeRect(card.origin.x,
                                  card.origin.y + card.size.height * 0.08,
                                  card.size.width,
                                  dsz.height);
        [dayStr drawInRect:dRect withAttributes:dayAttrs];

        [NSGraphicsContext restoreGraphicsState];
        return YES;
    }];
    return image;
}

+ (NSImage *)clockIconForDate:(NSDate *)date size:(CGFloat)size darkAppearance:(BOOL)dark {
    return [self clockIconForDate:date
                             size:size
                   darkAppearance:dark
                      modernStyle:DKIconAppearanceMonitor.sharedMonitor.supportsSystemIconAppearance];
}

+ (NSImage *)clockIconForDate:(NSDate *)date size:(CGFloat)size darkAppearance:(BOOL)dark modernStyle:(BOOL)modernStyle {
    (void)dark;
    CGFloat pt = (size >= 128.0) ? size : 256.0;
    NSDate *targetDate = date ?: NSDate.date;
    DKIconAppearanceMonitor *mon = DKIconAppearanceMonitor.sharedMonitor;

    // On macOS 26/27 Solarium, render Apple's genuine ISLayeredIcon ("com.apple.application-icon.clock.base")
    // with real HourHand/MinuteHand assets from ClockDockTile.docktileplugin (matching Dock.app 1:1).
    if (modernStyle && mon.supportsSystemIconAppearance) {
        BOOL showSec = [DKIconAppearanceMonitor clockShowsSecondHand];
        NSImage *nativeClk = [mon clockIconForDate:targetDate size:pt showSecondHand:showSec forGlassBackdrop:NO];
        if (nativeClk && nativeClk.size.width > 0) {
            return nativeClk;
        }
    }

    // On macOS 14/15 Classic, prefer Apple's real ClockFace.icns from ClockDockTile.docktileplugin
    // as the dial backdrop and overlay crisp analog hour/minute/second hands.
    NSImage *classicClockFace = nil;
    if (!modernStyle) {
        static NSImage *cachedClassicFace = nil;
        static BOOL classicFaceChecked = NO;
        if (!classicFaceChecked) {
            classicFaceChecked = YES;
            NSString *resPath = @"/System/Applications/Clock.app/Contents/PlugIns/ClockDockTile.docktileplugin/Contents/Resources";
            NSString *facePath = [resPath stringByAppendingPathComponent:@"ClockFace.icns"];
            if ([NSFileManager.defaultManager fileExistsAtPath:facePath]) {
                NSImage *loaded = [[NSImage alloc] initWithContentsOfFile:facePath];
                if (loaded && loaded.size.width > 0) cachedClassicFace = loaded;
            }
        }
        classicClockFace = cachedClassicFace;
    }

    DKIconAppearanceStyle style = modernStyle ? mon.style : DKIconAppearanceStyleDefaultLight;
    NSColor *tint = modernStyle ? mon.tintColor : nil;
    NSCalendar *cal = NSCalendar.currentCalendar;
    NSDateComponents *comps = [cal components:(NSCalendarUnitHour | NSCalendarUnitMinute | NSCalendarUnitSecond | NSCalendarUnitNanosecond)
                                     fromDate:targetDate];
    double sec  = (double)comps.second + (double)comps.nanosecond / 1e9;
    double min  = (double)comps.minute + sec / 60.0;
    double hour = (double)(comps.hour % 12) + min / 60.0;

    return [NSImage imageWithSize:NSMakeSize(pt, pt) flipped:NO drawingHandler:^BOOL(NSRect dstRect) {
        CGFloat w = dstRect.size.width;
        CGFloat h = dstRect.size.height;
        CGFloat pad = w * 0.095;
        NSRect card = NSMakeRect(pad, pad, w - 2.0 * pad, h - 2.0 * pad);
        CGFloat radius = card.size.width * 0.225;
        CGFloat cx = NSMidX(card);
        CGFloat cy = NSMidY(card);
        CGFloat dialR = card.size.width * 0.43;

        NSGradient *bezelGrad = nil;
        NSGradient *faceGrad = nil;
        NSColor *rimColor = [NSColor colorWithWhite:1.0 alpha:0.14];
        NSColor *numColor = [NSColor colorWithWhite:0.10 alpha:1.0];
        NSColor *handColor = [NSColor colorWithWhite:0.08 alpha:1.0];
        NSColor *secondColor = [NSColor colorWithSRGBRed:1.0 green:0.58 blue:0.0 alpha:1.0];

        if (classicClockFace) {
            [classicClockFace drawInRect:dstRect fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1.0];
        } else {
        if (style == DKIconAppearanceStyleDefaultDark) {
            bezelGrad = [[NSGradient alloc]
                initWithStartingColor:[NSColor colorWithSRGBRed:0.15 green:0.155 blue:0.17 alpha:1.0]
                          endingColor:[NSColor colorWithSRGBRed:0.07 green:0.075 blue:0.09 alpha:1.0]];
            faceGrad = [[NSGradient alloc]
                initWithStartingColor:[NSColor colorWithSRGBRed:0.20 green:0.205 blue:0.22 alpha:1.0]
                          endingColor:[NSColor colorWithSRGBRed:0.13 green:0.135 blue:0.15 alpha:1.0]];
            numColor = [NSColor colorWithWhite:0.95 alpha:1.0];
            handColor = [NSColor colorWithWhite:0.97 alpha:1.0];
            rimColor = [NSColor colorWithWhite:1.0 alpha:0.18];
        } else if (style == DKIconAppearanceStyleClearLight) {
            bezelGrad = [[NSGradient alloc]
                initWithStartingColor:[NSColor colorWithSRGBRed:0.84 green:0.86 blue:0.90 alpha:0.58]
                          endingColor:[NSColor colorWithSRGBRed:0.64 green:0.66 blue:0.70 alpha:0.52]];
            faceGrad = [[NSGradient alloc]
                initWithStartingColor:[NSColor colorWithWhite:1.0 alpha:0.32]
                          endingColor:[NSColor colorWithWhite:0.90 alpha:0.22]];
            numColor = [NSColor colorWithWhite:1.0 alpha:0.95];
            handColor = [NSColor colorWithWhite:1.0 alpha:0.98];
            secondColor = [NSColor colorWithWhite:1.0 alpha:0.82];
            rimColor = [NSColor colorWithWhite:1.0 alpha:0.55];
        } else if (style == DKIconAppearanceStyleClearDark) {
            bezelGrad = [[NSGradient alloc]
                initWithStartingColor:[NSColor colorWithSRGBRed:0.24 green:0.26 blue:0.30 alpha:0.66]
                          endingColor:[NSColor colorWithSRGBRed:0.11 green:0.12 blue:0.15 alpha:0.72]];
            faceGrad = [[NSGradient alloc]
                initWithStartingColor:[NSColor colorWithWhite:1.0 alpha:0.14]
                          endingColor:[NSColor colorWithWhite:0.70 alpha:0.08]];
            numColor = [NSColor colorWithWhite:0.96 alpha:0.92];
            handColor = [NSColor colorWithWhite:1.0 alpha:0.96];
            secondColor = [NSColor colorWithWhite:0.92 alpha:0.78];
            rimColor = [NSColor colorWithWhite:1.0 alpha:0.34];
        } else if (style == DKIconAppearanceStyleTintedLight) {
            NSColor *t = [tint colorUsingColorSpace:NSColorSpace.sRGBColorSpace]
                ?: [NSColor colorWithSRGBRed:0.55 green:0.55 blue:0.58 alpha:1.0];
            NSColor *topC = [t blendedColorWithFraction:0.25 ofColor:NSColor.whiteColor] ?: t;
            NSColor *botC = [t blendedColorWithFraction:0.22 ofColor:NSColor.blackColor] ?: t;
            bezelGrad = [[NSGradient alloc] initWithStartingColor:[topC colorWithAlphaComponent:0.88]
                                                      endingColor:[botC colorWithAlphaComponent:0.84]];
            faceGrad = [[NSGradient alloc] initWithStartingColor:[NSColor colorWithWhite:1.0 alpha:0.28]
                                                     endingColor:[NSColor colorWithWhite:1.0 alpha:0.16]];
            numColor = [NSColor colorWithWhite:1.0 alpha:0.95];
            handColor = [NSColor colorWithWhite:1.0 alpha:0.98];
            secondColor = [NSColor colorWithWhite:1.0 alpha:0.82];
            rimColor = [NSColor colorWithWhite:1.0 alpha:0.46];
        } else if (style == DKIconAppearanceStyleTintedDark) {
            NSColor *t = [tint colorUsingColorSpace:NSColorSpace.sRGBColorSpace]
                ?: [NSColor colorWithSRGBRed:0.55 green:0.55 blue:0.58 alpha:1.0];
            NSColor *hi = [t blendedColorWithFraction:0.24 ofColor:NSColor.whiteColor] ?: t;
            bezelGrad = [[NSGradient alloc]
                initWithStartingColor:[NSColor colorWithSRGBRed:0.15 green:0.155 blue:0.17 alpha:0.96]
                          endingColor:[NSColor colorWithSRGBRed:0.08 green:0.085 blue:0.10 alpha:0.98]];
            faceGrad = [[NSGradient alloc]
                initWithStartingColor:[t colorWithAlphaComponent:0.20]
                          endingColor:[t colorWithAlphaComponent:0.10]];
            numColor = hi;
            handColor = hi;
            secondColor = [hi blendedColorWithFraction:0.35 ofColor:NSColor.whiteColor] ?: hi;
            rimColor = [hi colorWithAlphaComponent:0.32];
        } else {
            bezelGrad = [[NSGradient alloc]
                initWithStartingColor:[NSColor colorWithSRGBRed:0.17 green:0.175 blue:0.19 alpha:1.0]
                          endingColor:[NSColor colorWithSRGBRed:0.08 green:0.085 blue:0.10 alpha:1.0]];
            faceGrad = [[NSGradient alloc]
                initWithStartingColor:[NSColor colorWithSRGBRed:1.0 green:1.0 blue:1.0 alpha:1.0]
                          endingColor:[NSColor colorWithSRGBRed:0.955 green:0.958 blue:0.97 alpha:1.0]];
        }

        // 1. Squircle bezel body
        [NSGraphicsContext saveGraphicsState];
        NSShadow *shadow = [[NSShadow alloc] init];
        shadow.shadowColor = [NSColor colorWithWhite:0.0 alpha:0.28];
        shadow.shadowOffset = NSMakeSize(0.0, -w * 0.018);
        shadow.shadowBlurRadius = w * 0.035;
        [shadow set];

        NSBezierPath *cardPath = [NSBezierPath bezierPathWithRoundedRect:card xRadius:radius yRadius:radius];
        [bezelGrad drawInBezierPath:cardPath angle:-90.0];
        [NSGraphicsContext restoreGraphicsState];

        [rimColor setStroke];
        cardPath.lineWidth = MAX(1.0, w * 0.008);
        [cardPath stroke];

        // 2. Circular clock face
        NSRect dialRect = NSMakeRect(cx - dialR, cy - dialR, dialR * 2.0, dialR * 2.0);
        NSBezierPath *dialPath = [NSBezierPath bezierPathWithOvalInRect:dialRect];
        [faceGrad drawInBezierPath:dialPath angle:-90.0];

        // 3. Hour numerals 1..12 cleanly positioned inside dial
        NSFont *numFont = [NSFont systemFontOfSize:dialR * 0.265 weight:NSFontWeightMedium];
        NSMutableParagraphStyle *para = [[NSMutableParagraphStyle alloc] init];
        para.alignment = NSTextAlignmentCenter;
        NSDictionary *numAttrs = @{
            NSFontAttributeName: numFont,
            NSForegroundColorAttributeName: numColor,
            NSParagraphStyleAttributeName: para,
        };
        CGFloat numR = dialR * 0.77;
        for (int n = 1; n <= 12; ++n) {
            double ang = M_PI_2 - (double)n * (M_PI / 6.0);
            NSString *s = [NSString stringWithFormat:@"%d", n];
            NSSize sz = [s sizeWithAttributes:numAttrs];
            CGFloat nx = cx + (CGFloat)cos(ang) * numR - sz.width * 0.5;
            CGFloat ny = cy + (CGFloat)sin(ang) * numR - sz.height * 0.5;
            [s drawAtPoint:NSMakePoint(nx, ny) withAttributes:numAttrs];
        }
        } // end synthetic dial fallback when classicClockFace is absent

        // Helper to draw a rounded hand from center at clockwise angle (0 = 12 o'clock)
        void (^drawHand)(double angleRad, CGFloat length, CGFloat tail, CGFloat width, NSColor *color) =
            ^(double angleRad, CGFloat length, CGFloat tail, CGFloat width, NSColor *color) {
                double mathRad = M_PI_2 - angleRad;
                CGFloat dx = (CGFloat)cos(mathRad);
                CGFloat dy = (CGFloat)sin(mathRad);
                NSBezierPath *p = [NSBezierPath bezierPath];
                [p moveToPoint:NSMakePoint(cx - dx * tail, cy - dy * tail)];
                [p lineToPoint:NSMakePoint(cx + dx * length, cy + dy * length)];
                p.lineWidth = width;
                p.lineCapStyle = NSLineCapStyleRound;
                [color setStroke];
                [p stroke];
            };

        double hourAngle = (hour / 12.0) * 2.0 * M_PI;
        double minAngle  = (min  / 60.0) * 2.0 * M_PI;
        double secAngle  = (sec  / 60.0) * 2.0 * M_PI;

        // 4. Hour & minute hands
        drawHand(hourAngle, dialR * 0.50, 0.0, dialR * 0.085, handColor);
        drawHand(minAngle,  dialR * 0.78, 0.0, dialR * 0.062, handColor);

        // Center hub
        CGFloat hubR = dialR * 0.075;
        [handColor setFill];
        [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(cx - hubR, cy - hubR, hubR * 2.0, hubR * 2.0)] fill];

        // 5. Sweeping second hand + center pin
        drawHand(secAngle, dialR * 0.86, dialR * 0.19, MAX(1.5, dialR * 0.028), secondColor);

        CGFloat pinOuterR = dialR * 0.052;
        [secondColor setFill];
        [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(cx - pinOuterR, cy - pinOuterR, pinOuterR * 2.0, pinOuterR * 2.0)] fill];

        CGFloat pinInnerR = dialR * 0.022;
        [NSColor.whiteColor setFill];
        [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(cx - pinInnerR, cy - pinInnerR, pinInnerR * 2.0, pinInnerR * 2.0)] fill];

        return YES;
    }];
}

@end
