#import "ZAAppScanner.h"
#import <CoreServices/CoreServices.h>
#import <malloc/malloc.h>

@interface ZAAppMetadata : NSObject
@property (nonatomic, copy) NSString *path;
@property (nonatomic, copy) NSString *bundleID;
@property (nonatomic, copy) NSString *displayName;
@property (nonatomic, copy) NSString *englishName;
@property (nonatomic, copy) NSString *categoryUTI;
@property (nonatomic, assign) BOOL isRunning;
@end

@implementation ZAAppMetadata
@end

@interface ZAAppScanner () {
    ZACore *_core;
    FSEventStreamRef _fsStream;
}
@property (nonatomic, strong) dispatch_queue_t scanQueue;
@property (nonatomic, assign) BOOL rescanQueued;
- (void)scheduleDebouncedRescan;
@end

static void ZADiscoverPathCallback(void *ctx, const char *app_path) {
    if (!ctx || !app_path) return;
    NSMutableArray<NSString *> *paths = (__bridge NSMutableArray<NSString *> *)ctx;
    NSString *s = [NSString stringWithUTF8String:app_path];
    if (s.length > 0) {
        [paths addObject:s];
    }
}

static void ZAFSEventsCallback(ConstFSEventStreamRef streamRef,
                               void *clientCallBackInfo,
                               size_t numEvents,
                               void *eventPaths,
                               const FSEventStreamEventFlags eventFlags[],
                               const FSEventStreamEventId eventIds[]) {
    (void)streamRef;
    (void)numEvents;
    (void)eventPaths;
    (void)eventFlags;
    (void)eventIds;
    ZAAppScanner *scanner = (__bridge ZAAppScanner *)clientCallBackInfo;
    if (!scanner) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        [scanner scheduleDebouncedRescan];
    });
}

@implementation ZAAppScanner

- (instancetype)initWithCore:(ZACore *)core {
    self = [super init];
    if (!self) return nil;
    _core = core;
    dispatch_queue_attr_t attr = dispatch_queue_attr_make_with_qos_class(
        DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INITIATED, 0);
    _scanQueue = dispatch_queue_create("com.william.zapps.scanner", attr);
    return self;
}

- (void)dealloc {
    [self stopWatching];
}

+ (NSSet<NSString *> *)excludedBundleIDs {
    static NSSet<NSString *> *set = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        // System launcher stubs excluded by macOS 27 Apps.app itself + ZApps itself
        set = [NSSet setWithArray:@[
            @"com.apple.apps.launcher",
            @"com.apple.launchpad.launcher",
            @"com.apple.exposelauncher",
            @"com.apple.Siri.launcher",
            @"com.apple.dock",
            @"com.apple.finder",
            @"com.william.zapps",
        ]];
    });
    return set;
}

static NSString *ZAStripAppExtension(NSString *name) {
    if (name.length > 4 && [name.lowercaseString hasSuffix:@".app"]) {
        return [name substringToIndex:name.length - 4];
    }
    return name;
}

static NSString * _Nullable ZALocalizedBundleNameForPreferredLanguages(NSString *bundlePath,
                                                                       NSArray<NSString *> *langKeys) {
    NSString *resDir = [bundlePath stringByAppendingPathComponent:@"Contents/Resources"];

    // 1. Modern macOS 13-27 apps store all localizations in a single binary plist: InfoPlist.loctable
    NSString *loctablePath = [resDir stringByAppendingPathComponent:@"InfoPlist.loctable"];
    NSDictionary *loctable = [NSDictionary dictionaryWithContentsOfFile:loctablePath];
    if ([loctable isKindOfClass:[NSDictionary class]]) {
        for (NSString *lang in langKeys) {
            NSDictionary *entry = loctable[lang];
            if (![entry isKindOfClass:[NSDictionary class]]) continue;
            NSString *disp = entry[@"CFBundleDisplayName"];
            if ([disp isKindOfClass:[NSString class]] && disp.length > 0) return disp;
            NSString *name = entry[@"CFBundleName"];
            if ([name isKindOfClass:[NSString class]] && name.length > 0) return name;
        }
    }

    // 2. Classic <lang>.lproj/InfoPlist.strings fallback
    for (NSString *lang in langKeys) {
        NSString *stringsPath = [[resDir stringByAppendingPathComponent:[lang stringByAppendingString:@".lproj"]]
                                 stringByAppendingPathComponent:@"InfoPlist.strings"];
        NSDictionary *dict = [NSDictionary dictionaryWithContentsOfFile:stringsPath];
        if (![dict isKindOfClass:[NSDictionary class]]) continue;
        NSString *disp = dict[@"CFBundleDisplayName"];
        if ([disp isKindOfClass:[NSString class]] && disp.length > 0) return disp;
        NSString *name = dict[@"CFBundleName"];
        if ([name isKindOfClass:[NSString class]] && name.length > 0) return name;
    }

    return nil;
}

static NSArray<NSString *> *ZASystemPreferredLanguageKeys(void) {
    NSMutableOrderedSet<NSString *> *keys = [NSMutableOrderedSet orderedSet];
    for (NSString *raw in [NSLocale preferredLanguages]) {
        if (raw.length == 0) continue;
        [keys addObject:raw];
        NSString *underscored = [raw stringByReplacingOccurrencesOfString:@"-" withString:@"_"];
        [keys addObject:underscored];
        NSRange dash = [raw rangeOfString:@"-"];
        if (dash.location != NSNotFound && dash.location > 0) {
            [keys addObject:[raw substringToIndex:dash.location]];
        }
        if (keys.count >= 6) break;
    }
    return keys.array;
}

- (NSArray<ZAAppMetadata *> *)collectAppMetadataOffMainThreadWithRunningSet:(NSSet<NSString *> *)runningBundles {
    NSMutableArray<NSString *> *rawPaths = [NSMutableArray arrayWithCapacity:192];
    const char *home = [NSHomeDirectory() UTF8String];
    za_scan_application_directories(home, true, ZADiscoverPathCallback, (__bridge void *)rawPaths);

    NSFileManager *fm = [NSFileManager defaultManager];
    NSSet<NSString *> *excluded = [ZAAppScanner excludedBundleIDs];
    NSArray<NSString *> *langKeys = ZASystemPreferredLanguageKeys();
    BOOL systemNonEnglish = (langKeys.count > 0 && ![langKeys.firstObject.lowercaseString hasPrefix:@"en"]);
    NSMutableArray<ZAAppMetadata *> *records = [NSMutableArray arrayWithCapacity:rawPaths.count];

    for (NSString *rawPath in rawPaths) {
        @autoreleasepool {
            // Resolve symlinks (e.g. /Applications/Safari.app -> Cryptex Safari.app) so icons never show alias arrows
            NSString *path = [rawPath stringByResolvingSymlinksInPath] ?: rawPath;
            BOOL isDir = NO;
            if (![fm fileExistsAtPath:path isDirectory:&isDir] || !isDir) continue;

            NSString *plistPath = [path stringByAppendingPathComponent:@"Contents/Info.plist"];
            NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:plistPath];
            if (![info isKindOfClass:[NSDictionary class]]) continue;

            // Skip pure background-only daemons & unlaunchable helpers
            id bgOnly = info[@"LSBackgroundOnly"];
            if ([bgOnly respondsToSelector:@selector(boolValue)] && [bgOnly boolValue]) continue;

            NSString *bundleID = [info[@"CFBundleIdentifier"] isKindOfClass:[NSString class]]
                ? info[@"CFBundleIdentifier"] : @"";
            if (bundleID.length > 0 && [excluded containsObject:bundleID]) continue;

            // Resolve user's macOS system localized app name directly from InfoPlist.loctable / .lproj
            // so even inside an English-lproj host app (Cove), system apps display in the user's macOS language!
            NSString *display = nil;
            if (systemNonEnglish) {
                display = ZALocalizedBundleNameForPreferredLanguages(path, langKeys);
            }
            if (display.length == 0) {
                NSURL *url = [NSURL fileURLWithPath:path];
                id localizedVal = nil;
                if ([url getResourceValue:&localizedVal forKey:NSURLLocalizedNameKey error:nil] &&
                    [localizedVal isKindOfClass:[NSString class]] &&
                    [localizedVal length] > 0) {
                    display = localizedVal;
                }
            }
            if (display.length == 0) {
                display = [fm displayNameAtPath:path];
            }
            display = ZAStripAppExtension(display ?: @"");
            if (display.length == 0) {
                display = ZAStripAppExtension(path.lastPathComponent);
            }

            // English / canonical bundle name for bilingual search ("System Settings" <-> "Cài đặt hệ thống")
            NSString *english = nil;
            if ([info[@"CFBundleDisplayName"] isKindOfClass:[NSString class]] && [info[@"CFBundleDisplayName"] length] > 0) {
                english = info[@"CFBundleDisplayName"];
            } else if ([info[@"CFBundleName"] isKindOfClass:[NSString class]] && [info[@"CFBundleName"] length] > 0) {
                english = info[@"CFBundleName"];
            } else {
                english = ZAStripAppExtension(path.lastPathComponent);
            }
            english = ZAStripAppExtension(english);

            NSString *catUTI = [info[@"LSApplicationCategoryType"] isKindOfClass:[NSString class]]
                ? info[@"LSApplicationCategoryType"] : @"";

            ZAAppMetadata *m = [[ZAAppMetadata alloc] init];
            m.path = path;
            m.bundleID = bundleID;
            m.displayName = display;
            m.englishName = english;
            m.categoryUTI = catUTI;
            m.isRunning = (bundleID.length > 0 && [runningBundles containsObject:bundleID]);
            [records addObject:m];
        }
    }
    return records;
}

- (NSSet<NSString *> *)snapshotRunningBundleIDs {
    NSMutableSet<NSString *> *set = [NSMutableSet setWithCapacity:32];
    for (NSRunningApplication *app in [NSWorkspace sharedWorkspace].runningApplications) {
        if (app.activationPolicy == NSApplicationActivationPolicyProhibited) continue;
        if (app.bundleIdentifier.length > 0) {
            [set addObject:app.bundleIdentifier];
        }
    }
    return set;
}

- (void)commitMetadataToZigCore:(NSArray<ZAAppMetadata *> *)records {
    za_core_begin_rebuild(_core);
    for (ZAAppMetadata *m in records) {
        za_core_add_app(_core,
                        m.path.UTF8String,
                        m.bundleID.UTF8String,
                        m.displayName.UTF8String,
                        m.englishName.UTF8String,
                        m.categoryUTI.UTF8String,
                        m.isRunning);
    }
    za_core_finish_rebuild(_core);
}

- (void)rescanSynchronously {
    @autoreleasepool {
        NSSet<NSString *> *running = [self snapshotRunningBundleIDs];
        NSArray<ZAAppMetadata *> *records = [self collectAppMetadataOffMainThreadWithRunningSet:running];
        [self commitMetadataToZigCore:records];
    }
    malloc_zone_pressure_relief(NULL, 0);
}

- (void)rescanAsyncWithCompletion:(nullable void (^)(void))completion {
    NSSet<NSString *> *running = [self snapshotRunningBundleIDs];
    __weak typeof(self) weakSelf = self;
    dispatch_async(self.scanQueue, ^{
        @autoreleasepool {
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf) return;
            NSArray<ZAAppMetadata *> *records = [strongSelf collectAppMetadataOffMainThreadWithRunningSet:running];
            dispatch_async(dispatch_get_main_queue(), ^{
                __strong typeof(weakSelf) s2 = weakSelf;
                if (!s2) return;
                [s2 commitMetadataToZigCore:records];
                if (s2.onIndexUpdated) s2.onIndexUpdated();
                if (completion) completion();
            });
        }
    });
}

- (void)scheduleDebouncedRescan {
    if (self.rescanQueued) return;
    self.rescanQueued = YES;
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) return;
        strongSelf.rescanQueued = NO;
        [strongSelf rescanAsyncWithCompletion:nil];
    });
}

- (void)handleWorkspaceRunningAppsChanged:(NSNotification *)note {
    (void)note;
    za_core_clear_running(_core);
    for (NSRunningApplication *app in [NSWorkspace sharedWorkspace].runningApplications) {
        if (app.activationPolicy == NSApplicationActivationPolicyProhibited) continue;
        if (app.bundleIdentifier.length > 0) {
            za_core_mark_running_bundle(_core, app.bundleIdentifier.UTF8String);
        }
    }
    if (self.onIndexUpdated) self.onIndexUpdated();
}

- (void)startWatching {
    if (_fsStream) return;

    NSMutableArray<NSString *> *dirs = [NSMutableArray arrayWithObjects:
                                        @"/Applications",
                                        @"/System/Applications",
                                        nil];
    NSString *userApps = [NSHomeDirectory() stringByAppendingPathComponent:@"Applications"];
    if ([[NSFileManager defaultManager] fileExistsAtPath:userApps]) {
        [dirs addObject:userApps];
    }

    FSEventStreamContext ctx = {0, (__bridge void *)self, NULL, NULL, NULL};
    _fsStream = FSEventStreamCreate(
        kCFAllocatorDefault,
        ZAFSEventsCallback,
        &ctx,
        (__bridge CFArrayRef)dirs,
        kFSEventStreamEventIdSinceNow,
        1.0,
        kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagNoDefer);
    if (_fsStream) {
        FSEventStreamSetDispatchQueue(_fsStream, self.scanQueue);
        FSEventStreamStart(_fsStream);
    }

    NSNotificationCenter *wsNC = [NSWorkspace sharedWorkspace].notificationCenter;
    [wsNC addObserver:self selector:@selector(handleWorkspaceRunningAppsChanged:) name:NSWorkspaceDidLaunchApplicationNotification object:nil];
    [wsNC addObserver:self selector:@selector(handleWorkspaceRunningAppsChanged:) name:NSWorkspaceDidTerminateApplicationNotification object:nil];
}

- (void)stopWatching {
    if (_fsStream) {
        FSEventStreamStop(_fsStream);
        FSEventStreamInvalidate(_fsStream);
        FSEventStreamRelease(_fsStream);
        _fsStream = NULL;
    }
    [[NSWorkspace sharedWorkspace].notificationCenter removeObserver:self];
}

@end
