#import "DKPreferences.h"

NSString * const DKPreferencesDomain = @"com.dockclone.Dock";
NSString * const DKPreferencesDidChangeNotification = @"DKPreferencesDidChangeNotification";

static NSString *DKPathFromDockFileData(NSDictionary *fileData) {
    if (![fileData isKindOfClass:[NSDictionary class]]) {
        return nil;
    }
    NSString *raw = fileData[@"_CFURLString"];
    if (![raw isKindOfClass:[NSString class]] || raw.length == 0) {
        return nil;
    }
    if ([raw hasPrefix:@"file://"]) {
        NSURL *u = [NSURL URLWithString:raw];
        return u.path;
    }
    return raw;
}

@implementation DKTileRecord

- (instancetype)init {
    self = [super init];
    if (self) {
        _identifier = NSUUID.UUID.UUIDString;
        _showAs = DKStackShowAsAutomatic;
        _displayAs = DKStackDisplayAsStack;
        _sortBy = DKStackSortByDateAdded;
        _pinned = YES;
    }
    return self;
}

- (id)copyWithZone:(nullable NSZone *)zone {
    DKTileRecord *c = [[DKTileRecord allocWithZone:zone] init];
    c.identifier = self.identifier;
    c.kind = self.kind;
    c.path = self.path;
    c.bundleIdentifier = self.bundleIdentifier;
    c.label = self.label;
    c.urlString = self.urlString;
    c.showAs = self.showAs;
    c.displayAs = self.displayAs;
    c.sortBy = self.sortBy;
    c.smallSpacer = self.smallSpacer;
    c.pinned = self.pinned;
    return c;
}

- (NSDictionary<NSString *, id> *)toDictionary {
    NSMutableDictionary *d = [NSMutableDictionary dictionary];
    d[@"id"] = self.identifier ?: NSUUID.UUID.UUIDString;
    d[@"kind"] = @(self.kind);
    if (self.path) d[@"path"] = self.path;
    if (self.bundleIdentifier) d[@"bundleID"] = self.bundleIdentifier;
    if (self.label) d[@"label"] = self.label;
    if (self.urlString) d[@"url"] = self.urlString;
    d[@"showAs"] = @(self.showAs);
    d[@"displayAs"] = @(self.displayAs);
    d[@"sortBy"] = @(self.sortBy);
    if (self.smallSpacer) d[@"smallSpacer"] = @YES;
    d[@"pinned"] = @(self.pinned);
    return d;
}

+ (nullable instancetype)fromDictionary:(NSDictionary<NSString *, id> *)dict {
    if (![dict isKindOfClass:[NSDictionary class]]) {
        return nil;
    }
    DKTileRecord *r = [[DKTileRecord alloc] init];
    if ([dict[@"id"] isKindOfClass:[NSString class]]) r.identifier = dict[@"id"];
    if ([dict[@"kind"] isKindOfClass:[NSNumber class]]) r.kind = (DKTileKind)[dict[@"kind"] integerValue];
    if ([dict[@"path"] isKindOfClass:[NSString class]]) r.path = dict[@"path"];
    if ([dict[@"bundleID"] isKindOfClass:[NSString class]]) r.bundleIdentifier = dict[@"bundleID"];
    if ([dict[@"label"] isKindOfClass:[NSString class]]) r.label = dict[@"label"];
    if ([dict[@"url"] isKindOfClass:[NSString class]]) r.urlString = dict[@"url"];
    if ([dict[@"showAs"] isKindOfClass:[NSNumber class]]) r.showAs = (DKStackShowAs)[dict[@"showAs"] integerValue];
    if ([dict[@"displayAs"] isKindOfClass:[NSNumber class]]) r.displayAs = (DKStackDisplayAs)[dict[@"displayAs"] integerValue];
    if ([dict[@"sortBy"] isKindOfClass:[NSNumber class]]) r.sortBy = (DKStackSortBy)[dict[@"sortBy"] integerValue];
    if ([dict[@"smallSpacer"] isKindOfClass:[NSNumber class]]) r.smallSpacer = [dict[@"smallSpacer"] boolValue];
    if ([dict[@"pinned"] isKindOfClass:[NSNumber class]]) r.pinned = [dict[@"pinned"] boolValue];
    return r;
}

@end

@interface DKPreferences ()
@property (nonatomic, copy) NSString *domain;
@property (nonatomic, strong) NSUserDefaults *defaults;
@end

@implementation DKPreferences

- (instancetype)init {
    return [self initWithDomain:DKPreferencesDomain];
}

- (instancetype)initWithDomain:(nullable NSString *)domain {
    self = [super init];
    if (self) {
        _domain = (domain.length > 0) ? [domain copy] : DKPreferencesDomain;
        NSString *mainBID = NSBundle.mainBundle.bundleIdentifier;
        if (mainBID.length > 0 && [_domain isEqualToString:mainBID]) {
            _defaults = NSUserDefaults.standardUserDefaults;
        } else {
            _defaults = [[NSUserDefaults alloc] initWithSuiteName:_domain];
        }
        _orientation = DKOrientationBottom;
        _tileSize = 54.0f;
        _largeSize = 96.0f;
        _magnification = YES;
        _autohide = NO;
        _autohideDelay = 0.2f;
        _autohideTimeModifier = 1.0f;
        _minimizeEffect = DKMinimizeEffectGenie;
        _launchAnimation = YES;
        _showProcessIndicators = YES;
        _showRecents = YES;
        _showMiniPlayer = YES;
        _minimizeToApplication = NO;
        _enablePressScale = NO;
        _persistentApps = @[];
        _persistentOthers = @[];
    }
    return self;
}

- (float)effectiveAutoHideSpeedMs {
    float mod = self.autohideTimeModifier;
    if (mod <= 0.0f) {
        return 0.0f;
    }
    return 60.0f * mod;
}

- (void)load {
    NSUserDefaults *d = self.defaults;
    BOOL initialized = [d boolForKey:@"dk.initialized"];
    if (!initialized) {
        // First run: import live macOS Dock layout and preferences (read-only)
        if (![self importFromSystemDockReplacingLayout:YES]) {
            [self populateFallbackDefaults];
        }
        [d setBool:YES forKey:@"dk.initialized"];
        [self save];
        return;
    }

    if ([d objectForKey:@"orientation"]) {
        NSInteger o = [d integerForKey:@"orientation"];
        self.orientation = (o >= DKOrientationBottom && o <= DKOrientationRight) ? (DKOrientation)o : DKOrientationBottom;
    }
    if ([d objectForKey:@"tilesize"]) {
        float s = [d floatForKey:@"tilesize"];
        self.tileSize = fminf(DK_TILE_SIZE_MAX, fmaxf(DK_TILE_SIZE_MIN, s));
    }
    if ([d objectForKey:@"largesize"]) {
        float ls = [d floatForKey:@"largesize"];
        self.largeSize = fminf(DK_LARGE_SIZE_MAX, fmaxf(DK_TILE_SIZE_MIN, ls));
    }
    if ([d objectForKey:@"magnification"]) self.magnification = [d boolForKey:@"magnification"];
    if ([d objectForKey:@"autohide"]) self.autohide = [d boolForKey:@"autohide"];
    if ([d objectForKey:@"autohide-delay"]) self.autohideDelay = fmaxf(0.0f, [d floatForKey:@"autohide-delay"]);
    if ([d objectForKey:@"autohide-time-modifier"]) self.autohideTimeModifier = fmaxf(0.0f, [d floatForKey:@"autohide-time-modifier"]);
    if ([d objectForKey:@"mineffect"]) self.minimizeEffect = (DKMinimizeEffect)[d integerForKey:@"mineffect"];
    if ([d objectForKey:@"launchanim"]) self.launchAnimation = [d boolForKey:@"launchanim"];
    if ([d objectForKey:@"show-process-indicators"]) self.showProcessIndicators = [d boolForKey:@"show-process-indicators"];
    if ([d objectForKey:@"show-recents"]) self.showRecents = [d boolForKey:@"show-recents"];
    if ([d objectForKey:@"show-mini-player"]) self.showMiniPlayer = [d boolForKey:@"show-mini-player"];
    if ([d objectForKey:@"minimize-to-application"]) self.minimizeToApplication = [d boolForKey:@"minimize-to-application"];
    if ([d objectForKey:@"press-scale"]) self.enablePressScale = [d boolForKey:@"press-scale"];

    NSArray *rawApps = [d arrayForKey:@"persistent-apps"];
    NSMutableArray<DKTileRecord *> *apps = [NSMutableArray array];
    for (id item in rawApps) {
        DKTileRecord *r = [DKTileRecord fromDictionary:item];
        if (r) [apps addObject:r];
    }
    self.persistentApps = apps;

    NSArray *rawOthers = [d arrayForKey:@"persistent-others"];
    NSMutableArray<DKTileRecord *> *others = [NSMutableArray array];
    for (id item in rawOthers) {
        DKTileRecord *r = [DKTileRecord fromDictionary:item];
        if (r) [others addObject:r];
    }
    self.persistentOthers = others;
}

- (void)save {
    NSUserDefaults *d = self.defaults;
    [d setBool:YES forKey:@"dk.initialized"];
    [d setInteger:self.orientation forKey:@"orientation"];
    [d setFloat:self.tileSize forKey:@"tilesize"];
    [d setFloat:self.largeSize forKey:@"largesize"];
    [d setBool:self.magnification forKey:@"magnification"];
    [d setBool:self.autohide forKey:@"autohide"];
    [d setFloat:self.autohideDelay forKey:@"autohide-delay"];
    [d setFloat:self.autohideTimeModifier forKey:@"autohide-time-modifier"];
    [d setInteger:self.minimizeEffect forKey:@"mineffect"];
    [d setBool:self.launchAnimation forKey:@"launchanim"];
    [d setBool:self.showProcessIndicators forKey:@"show-process-indicators"];
    [d setBool:self.showRecents forKey:@"show-recents"];
    [d setBool:self.showMiniPlayer forKey:@"show-mini-player"];
    [d setBool:self.minimizeToApplication forKey:@"minimize-to-application"];
    [d setBool:self.enablePressScale forKey:@"press-scale"];

    NSMutableArray *apps = [NSMutableArray arrayWithCapacity:self.persistentApps.count];
    for (DKTileRecord *r in self.persistentApps) {
        [apps addObject:[r toDictionary]];
    }
    [d setObject:apps forKey:@"persistent-apps"];

    NSMutableArray *others = [NSMutableArray arrayWithCapacity:self.persistentOthers.count];
    for (DKTileRecord *r in self.persistentOthers) {
        [others addObject:[r toDictionary]];
    }
    [d setObject:others forKey:@"persistent-others"];
    [d synchronize];

    [NSNotificationCenter.defaultCenter postNotificationName:DKPreferencesDidChangeNotification object:self];
}

- (void)populateFallbackDefaults {
    // Matches default.plist from Dock.app (ev_ddfd55386d56856c...)
    NSArray<NSString *> *paths = @[
        @"/System/Applications/Apps.app",
        @"/System/Cryptexes/App/System/Applications/Safari.app",
        @"/System/Applications/Messages.app",
        @"/System/Applications/Mail.app",
        @"/System/Applications/Maps.app",
        @"/System/Applications/Photos.app",
        @"/System/Applications/Calendar.app",
        @"/System/Applications/Notes.app",
        @"/System/Applications/Music.app",
        @"/System/Applications/App Store.app",
        @"/System/Applications/System Settings.app",
    ];
    NSFileManager *fm = NSFileManager.defaultManager;
    NSMutableArray<DKTileRecord *> *apps = [NSMutableArray array];
    for (NSString *p in paths) {
        if (![fm fileExistsAtPath:p]) continue;
        DKTileRecord *r = [[DKTileRecord alloc] init];
        r.kind = DKTileKindApplication;
        r.path = p;
        NSBundle *b = [NSBundle bundleWithPath:p];
        r.bundleIdentifier = b.bundleIdentifier;
        r.label = [fm displayNameAtPath:p];
        r.pinned = YES;
        [apps addObject:r];
    }
    self.persistentApps = apps;

    NSString *downloads = [NSHomeDirectory() stringByAppendingPathComponent:@"Downloads"];
    NSMutableArray<DKTileRecord *> *others = [NSMutableArray array];
    if ([fm fileExistsAtPath:downloads]) {
        DKTileRecord *r = [[DKTileRecord alloc] init];
        r.kind = DKTileKindFolder;
        r.path = downloads;
        r.label = [fm displayNameAtPath:downloads];
        r.showAs = DKStackShowAsAutomatic;
        r.displayAs = DKStackDisplayAsStack;
        r.sortBy = DKStackSortByDateAdded;
        r.pinned = YES;
        [others addObject:r];
    }
    self.persistentOthers = others;
}

@end
