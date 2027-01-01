#import "DKPreferences.h"
#import "DKStockDockSuppressor.h"
#import <unistd.h>

NSString * const DKPreferencesDomain = @"com.william.cove";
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

static void DKNormalizeSystemAppRecord(DKTileRecord *record, NSFileManager *fm) {
    if (record.kind == DKTileKindAppGroup) {
        for (DKTileRecord *member in record.groupItems) DKNormalizeSystemAppRecord(member, fm);
        return;
    }
    if (record.kind != DKTileKindApplication || record.path.length == 0 || [fm fileExistsAtPath:record.path]) return;
    NSString *path = nil;
    NSString *identifier = nil;
    if ([record.path isEqualToString:@"/System/Applications/Launchpad.app"]) {
        path = @"/System/Applications/Apps.app";
        identifier = @"com.apple.apps.launcher";
    } else if ([record.path isEqualToString:@"/System/Applications/Apps.app"]) {
        path = @"/System/Applications/Launchpad.app";
        identifier = @"com.apple.launchpad.launcher";
    } else if ([record.path isEqualToString:@"/Applications/Safari.app"]) {
        path = @"/System/Cryptexes/App/System/Applications/Safari.app";
        identifier = @"com.apple.Safari";
    } else if ([record.path isEqualToString:@"/System/Cryptexes/App/System/Applications/Safari.app"]) {
        path = @"/Applications/Safari.app";
        identifier = @"com.apple.Safari";
    }
    if (!path || ![fm fileExistsAtPath:path]) return;
    record.path = path;
    record.bundleIdentifier = [NSBundle bundleWithPath:path].bundleIdentifier ?: identifier;
    record.label = [fm displayNameAtPath:path];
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
        _groupItems = @[];
        _groupStyle = DKAppGroupOpenStyleDefault;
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
    c.recentsListType = self.recentsListType;
    c.smallSpacer = self.smallSpacer;
    c.pinned = self.pinned;
    if (self.groupItems.count > 0) {
        NSMutableArray<DKTileRecord *> *copiedItems = [NSMutableArray arrayWithCapacity:self.groupItems.count];
        for (DKTileRecord *sub in self.groupItems) {
            [copiedItems addObject:[sub copyWithZone:zone]];
        }
        c.groupItems = copiedItems;
    } else {
        c.groupItems = @[];
    }
    c.groupStyle = self.groupStyle;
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
    if (self.recentsListType > 0) d[@"recentsListType"] = @(self.recentsListType);
    if (self.smallSpacer) d[@"smallSpacer"] = @YES;
    d[@"pinned"] = @(self.pinned);
    if (self.kind == DKTileKindAppGroup || self.groupItems.count > 0) {
        NSMutableArray<NSDictionary *> *arr = [NSMutableArray arrayWithCapacity:self.groupItems.count];
        for (DKTileRecord *sub in self.groupItems) {
            [arr addObject:[sub toDictionary]];
        }
        d[@"groupItems"] = arr;
        d[@"groupStyle"] = @(self.groupStyle);
    }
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
    id listType = dict[@"recentsListType"];
    if (r.kind == DKTileKindFolder && [listType isKindOfClass:[NSNumber class]]) {
        NSInteger value = [listType integerValue];
        if (value >= 1 && value <= 5) {
            r.recentsListType = value;
            r.path = @"";
        }
    }
    if ([dict[@"smallSpacer"] isKindOfClass:[NSNumber class]]) r.smallSpacer = [dict[@"smallSpacer"] boolValue];
    if ([dict[@"pinned"] isKindOfClass:[NSNumber class]]) r.pinned = [dict[@"pinned"] boolValue];
    if ([dict[@"groupStyle"] isKindOfClass:[NSNumber class]]) {
        NSInteger gs = [dict[@"groupStyle"] integerValue];
        if (gs >= DKAppGroupOpenStyleDefault && gs <= DKAppGroupOpenStyleRadialArc) {
            r.groupStyle = (DKAppGroupOpenStyle)gs;
        }
    }
    if ([dict[@"groupItems"] isKindOfClass:[NSArray class]]) {
        NSMutableArray<DKTileRecord *> *items = [NSMutableArray array];
        for (id subDict in (NSArray *)dict[@"groupItems"]) {
            DKTileRecord *sub = [DKTileRecord fromDictionary:subDict];
            if (sub) [items addObject:sub];
        }
        r.groupItems = items;
    }
    return r;
}

@end

@interface DKPreferences ()
@property (nonatomic, copy) NSString *domain;
@property (nonatomic, strong) NSUserDefaults *defaults;
@end

static DKDockFinish DKReadDockFinish(id value) {
    if (![value isKindOfClass:NSNumber.class]) return DKDockFinishGlass;
    NSInteger raw = [value integerValue];
    return raw >= DKDockFinishGlass && raw <= DKDockFinishMinecraft ? (DKDockFinish)raw : DKDockFinishGlass;
}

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
        _suppressStockDock = YES;
        _hideInFullscreen = YES;
        _autohideDelay = 0.2f;
        _autohideTimeModifier = 1.0f;
        _minimizeEffect = DKMinimizeEffectGenie;
        _launchAnimation = YES;
        _showProcessIndicators = YES;
        _showRecents = YES;
        _showRecentCount = 3;
        _showMiniPlayer = YES;
        _showMessagesPill = YES;
        _maxMessagesAvatars = 2;
        _showCalendarWidget = YES;
        _calendarDisplayStyle = DKCalendarDisplayStylePopover;
        _calendarShowCountdown = YES;
        NSString *langCode = [NSLocale.currentLocale objectForKey:NSLocaleLanguageCode];
        _calendarShowLunarDate = [langCode.lowercaseString isEqualToString:@"vi"];
        _showWeatherWidget = NO;
        _weatherDisplayStyle = DKWeatherDisplayStyleInlineDock;
        _weatherTempUnit = DKWeatherTempUnitAuto;
        _weatherCustomCity = @"";
        _weatherCustomLatitude = 0.0;
        _weatherCustomLongitude = 0.0;
        _miniPlayerDockIndex = -1;
        _weatherPillDockIndex = -1;
        _calendarPillDockIndex = -1;
        _messagesPillDockIndex = -1;
        _widgetPillOrder = @[@"messages", @"calendar", @"weather", @"miniplayer"];
        _showWindowPreviews = YES;
        _showDropShelf = YES;
        _stackHoverToOpen = YES;
        _showBezelHUD = YES;
        _bezelHUDInputAndCapsLock = YES;
        _bezelHUDBluetoothAndBattery = YES;
        _bezelHUDLiveMic = YES;
        _bezelHUDDownloadsActivity = YES;
        _externalDisplayDDCEnabled = YES;
        _displayPlacementMode = DKDisplayPlacementRoamBottomEdge;
        _pinnedDisplayUUID = nil;
        _privacyShieldMode = DKPrivacyShieldModeOff;
        _activeProfileName = @"Default";
        _appGroupStyle = DKAppGroupOpenStyleGlassGrid;
        _festiveFinderIcon = YES;
        _useZAppsLauncher = YES;
        _zappsTrackpadPinchEnabled = YES;
        _hasCompletedOnboarding = NO;
        _minimizeToApplication = NO;
        _showHidden = NO;
        _enablePressScale = NO;
        _dockFinish = DKDockFinishGlass;
        _glassRipple = YES;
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
        // Seamless one-time migration when upgrading from legacy com.dockclone.Dock domain
        NSDictionary<NSString *, id> *legacy = ([self.domain isEqualToString:DKPreferencesDomain])
            ? [NSUserDefaults.standardUserDefaults persistentDomainForName:@"com.dockclone.Dock"]
            : nil;
        if ([legacy isKindOfClass:[NSDictionary class]] && [legacy[@"dk.initialized"] boolValue]) {
            for (NSString *k in legacy) {
                if ([k isEqualToString:@"has-completed-onboarding"]) continue;
                [d setObject:legacy[k] forKey:k];
            }
            [d setBool:YES forKey:@"dk.initialized"];
            [d synchronize];
        } else {
            // First run: import live macOS Dock layout and preferences (read-only)
            if (![self importFromSystemDockReplacingLayout:YES]) {
                [self populateFallbackDefaults];
            }
            [d setBool:YES forKey:@"dk.initialized"];
            [self save];
            return;
        }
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
    if ([d objectForKey:@"suppress-stock-dock"]) self.suppressStockDock = [d boolForKey:@"suppress-stock-dock"];
    if ([d objectForKey:@"hide-in-fullscreen"]) self.hideInFullscreen = [d boolForKey:@"hide-in-fullscreen"];
    if ([d objectForKey:@"autohide-delay"]) self.autohideDelay = fmaxf(0.0f, [d floatForKey:@"autohide-delay"]);
    if ([d objectForKey:@"autohide-time-modifier"]) self.autohideTimeModifier = fmaxf(0.0f, [d floatForKey:@"autohide-time-modifier"]);
    if ([d objectForKey:@"mineffect"]) self.minimizeEffect = (DKMinimizeEffect)[d integerForKey:@"mineffect"];
    if ([d objectForKey:@"launchanim"]) self.launchAnimation = [d boolForKey:@"launchanim"];
    if ([d objectForKey:@"show-process-indicators"]) self.showProcessIndicators = [d boolForKey:@"show-process-indicators"];
    if ([d objectForKey:@"show-recents"]) self.showRecents = [d boolForKey:@"show-recents"];
    if ([d objectForKey:@"show-recent-count"]) {
        NSInteger rc = [d integerForKey:@"show-recent-count"];
        self.showRecentCount = MIN(10, MAX(1, rc));
    }
    if ([d objectForKey:@"show-mini-player"]) self.showMiniPlayer = [d boolForKey:@"show-mini-player"];
    if ([d objectForKey:@"show-messages-pill"]) self.showMessagesPill = [d boolForKey:@"show-messages-pill"];
    if ([d objectForKey:@"max-messages-avatars"]) {
        NSInteger m = [d integerForKey:@"max-messages-avatars"];
        self.maxMessagesAvatars = MIN(3, MAX(1, m));
    }
    if ([d objectForKey:@"show-calendar-widget"]) self.showCalendarWidget = [d boolForKey:@"show-calendar-widget"];
    if ([d objectForKey:@"calendar-display-style"]) {
        NSInteger cs = [d integerForKey:@"calendar-display-style"];
        self.calendarDisplayStyle = (cs == DKCalendarDisplayStyleInlineDock)
            ? DKCalendarDisplayStyleInlineDock
            : DKCalendarDisplayStylePopover;
    }
    if ([d objectForKey:@"calendar-show-countdown"]) self.calendarShowCountdown = [d boolForKey:@"calendar-show-countdown"];
    if ([d objectForKey:@"calendar-show-lunar-date"]) self.calendarShowLunarDate = [d boolForKey:@"calendar-show-lunar-date"];
    // Older releases persisted YES by default; that is not an opt-in.
    self.showWeatherWidget = [d boolForKey:@"show-weather-widget"] && [d boolForKey:@"weather-network-opt-in"];
    if ([d objectForKey:@"weather-display-style"]) {
        NSInteger ws = [d integerForKey:@"weather-display-style"];
        self.weatherDisplayStyle = (ws == DKWeatherDisplayStylePopover)
            ? DKWeatherDisplayStylePopover
            : DKWeatherDisplayStyleInlineDock;
    }
    if ([d objectForKey:@"weather-temp-unit"]) {
        NSInteger wu = [d integerForKey:@"weather-temp-unit"];
        if (wu >= DKWeatherTempUnitAuto && wu <= DKWeatherTempUnitFahrenheit) {
            self.weatherTempUnit = (DKWeatherTempUnit)wu;
        }
    }
    NSString *customCity = [d stringForKey:@"weather-custom-city"];
    if ([customCity isKindOfClass:[NSString class]]) {
        self.weatherCustomCity = customCity;
    }
    if ([d objectForKey:@"weather-custom-lat"]) self.weatherCustomLatitude = [d doubleForKey:@"weather-custom-lat"];
    if ([d objectForKey:@"weather-custom-lon"]) self.weatherCustomLongitude = [d doubleForKey:@"weather-custom-lon"];
    if ([d objectForKey:@"mini-player-dock-index"]) self.miniPlayerDockIndex = [d integerForKey:@"mini-player-dock-index"];
    if ([d objectForKey:@"weather-pill-dock-index"]) self.weatherPillDockIndex = [d integerForKey:@"weather-pill-dock-index"];
    if ([d objectForKey:@"calendar-pill-dock-index"]) self.calendarPillDockIndex = [d integerForKey:@"calendar-pill-dock-index"];
    if ([d objectForKey:@"messages-pill-dock-index"]) self.messagesPillDockIndex = [d integerForKey:@"messages-pill-dock-index"];
    NSArray *rawOrder = [d arrayForKey:@"widget-pill-order"];
    if ([rawOrder isKindOfClass:[NSArray class]] && rawOrder.count > 0) {
        NSMutableArray<NSString *> *clean = [NSMutableArray array];
        for (id item in rawOrder) {
            if ([item isKindOfClass:[NSString class]] && ![clean containsObject:item]) {
                [clean addObject:item];
            }
        }
        for (NSString *fallback in @[@"messages", @"calendar", @"weather", @"miniplayer"]) {
            if (![clean containsObject:fallback]) [clean addObject:fallback];
        }
        self.widgetPillOrder = clean;
    }
    if ([d objectForKey:@"show-window-previews"]) self.showWindowPreviews = [d boolForKey:@"show-window-previews"];
    if ([d objectForKey:@"show-drop-shelf"]) self.showDropShelf = [d boolForKey:@"show-drop-shelf"];
    if ([d objectForKey:@"stack-hover-to-open"]) self.stackHoverToOpen = [d boolForKey:@"stack-hover-to-open"];
    if ([d objectForKey:@"show-bezel-hud"]) self.showBezelHUD = [d boolForKey:@"show-bezel-hud"];
    if ([d objectForKey:@"bezel-hud-input-capslock"]) self.bezelHUDInputAndCapsLock = [d boolForKey:@"bezel-hud-input-capslock"];
    if ([d objectForKey:@"bezel-hud-bluetooth-battery"]) self.bezelHUDBluetoothAndBattery = [d boolForKey:@"bezel-hud-bluetooth-battery"];
    if ([d objectForKey:@"bezel-hud-live-mic"]) self.bezelHUDLiveMic = [d boolForKey:@"bezel-hud-live-mic"];
    if ([d objectForKey:@"bezel-hud-downloads-activity"]) self.bezelHUDDownloadsActivity = [d boolForKey:@"bezel-hud-downloads-activity"];
    if ([d objectForKey:@"external-display-ddc-enabled"]) self.externalDisplayDDCEnabled = [d boolForKey:@"external-display-ddc-enabled"];
    if ([d objectForKey:@"display-placement-mode"]) {
        NSInteger pm = [d integerForKey:@"display-placement-mode"];
        if (pm >= DKDisplayPlacementPrimary && pm <= DKDisplayPlacementPinnedDisplay) {
            self.displayPlacementMode = (DKDisplayPlacementMode)pm;
        }
    }
    NSString *pinnedUUID = [d stringForKey:@"pinned-display-uuid"];
    self.pinnedDisplayUUID = ([pinnedUUID isKindOfClass:[NSString class]] && pinnedUUID.length > 0) ? pinnedUUID : nil;
    if ([d objectForKey:@"privacy-shield-mode"]) {
        NSInteger psm = [d integerForKey:@"privacy-shield-mode"];
        if (psm >= DKPrivacyShieldModeOff && psm <= DKPrivacyShieldModeAlwaysOn) {
            self.privacyShieldMode = (DKPrivacyShieldMode)psm;
        }
    }
    NSString *profName = [d stringForKey:@"active-profile-name"];
    if ([profName isKindOfClass:[NSString class]] && profName.length > 0) {
        self.activeProfileName = profName;
    }
    if ([d objectForKey:@"app-group-style"]) {
        NSInteger st = [d integerForKey:@"app-group-style"];
        self.appGroupStyle = (st == DKAppGroupOpenStyleRadialArc) ? DKAppGroupOpenStyleRadialArc : DKAppGroupOpenStyleGlassGrid;
    }
    if ([d objectForKey:@"festive-finder-icon"]) self.festiveFinderIcon = [d boolForKey:@"festive-finder-icon"];
    if ([d objectForKey:@"use-zapps-launcher"]) self.useZAppsLauncher = [d boolForKey:@"use-zapps-launcher"];
    if ([d objectForKey:@"zapps-trackpad-pinch"]) self.zappsTrackpadPinchEnabled = [d boolForKey:@"zapps-trackpad-pinch"];
    if ([d objectForKey:@"has-completed-onboarding"]) self.hasCompletedOnboarding = [d boolForKey:@"has-completed-onboarding"];
    if ([d objectForKey:@"minimize-to-application"]) self.minimizeToApplication = [d boolForKey:@"minimize-to-application"];
    if ([d objectForKey:@"showhidden"]) self.showHidden = [d boolForKey:@"showhidden"];
    self.dockFinish = DKReadDockFinish([d objectForKey:@"dock-finish"]);
    self.glassRipple = ![d objectForKey:@"glass-ripple"] || [d boolForKey:@"glass-ripple"];
    if ([d objectForKey:@"press-scale"]) self.enablePressScale = [d boolForKey:@"press-scale"];

    NSArray *rawApps = [d arrayForKey:@"persistent-apps"];
    NSMutableArray<DKTileRecord *> *apps = [NSMutableArray array];
    for (id item in rawApps) {
        DKTileRecord *r = [DKTileRecord fromDictionary:item];
        if (r) {
            DKNormalizeSystemAppRecord(r, NSFileManager.defaultManager);
            [apps addObject:r];
        }
    }
    self.persistentApps = apps;

    NSArray *rawOthers = [d arrayForKey:@"persistent-others"];
    NSMutableArray<DKTileRecord *> *others = [NSMutableArray array];
    for (id item in rawOthers) {
        DKTileRecord *r = [DKTileRecord fromDictionary:item];
        if (r) [others addObject:r];
    }
    if (others.count == 0 && ![d boolForKey:@"dk.ensured-downloads-stack-v2"] &&
        [self.domain isEqualToString:DKPreferencesDomain]) {
        NSString *dlPath = [NSHomeDirectory() stringByAppendingPathComponent:@"Downloads"];
        BOOL isDir = NO;
        if ([NSFileManager.defaultManager fileExistsAtPath:dlPath isDirectory:&isDir] && isDir) {
            DKTileRecord *dl = [[DKTileRecord alloc] init];
            dl.kind = DKTileKindFolder;
            dl.path = dlPath;
            dl.label = @"Downloads";
            dl.showAs = DKStackShowAsFan;
            dl.displayAs = DKStackDisplayAsStack;
            dl.sortBy = DKStackSortByDateAdded;
            dl.pinned = YES;
            [others addObject:dl];
            [d setBool:YES forKey:@"dk.ensured-downloads-stack-v2"];
            self.persistentOthers = others;
            [self save];
            return;
        }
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
    [d setBool:self.suppressStockDock forKey:@"suppress-stock-dock"];
    [d setBool:self.hideInFullscreen forKey:@"hide-in-fullscreen"];
    [d setFloat:self.autohideDelay forKey:@"autohide-delay"];
    [d setFloat:self.autohideTimeModifier forKey:@"autohide-time-modifier"];
    [d setInteger:self.minimizeEffect forKey:@"mineffect"];
    [d setBool:self.launchAnimation forKey:@"launchanim"];
    [d setBool:self.showProcessIndicators forKey:@"show-process-indicators"];
    [d setBool:self.showRecents forKey:@"show-recents"];
    [d setInteger:MIN(10, MAX(1, self.showRecentCount)) forKey:@"show-recent-count"];
    [d setBool:self.showMiniPlayer forKey:@"show-mini-player"];
    [d setBool:self.showMessagesPill forKey:@"show-messages-pill"];
    [d setInteger:MIN(3, MAX(1, self.maxMessagesAvatars)) forKey:@"max-messages-avatars"];
    [d setBool:self.showCalendarWidget forKey:@"show-calendar-widget"];
    [d setInteger:self.calendarDisplayStyle forKey:@"calendar-display-style"];
    [d setBool:self.calendarShowCountdown forKey:@"calendar-show-countdown"];
    [d setBool:self.calendarShowLunarDate forKey:@"calendar-show-lunar-date"];
    [d setBool:self.showWeatherWidget forKey:@"show-weather-widget"];
    [d setBool:self.showWeatherWidget forKey:@"weather-network-opt-in"];
    [d setInteger:self.weatherDisplayStyle forKey:@"weather-display-style"];
    [d setInteger:self.weatherTempUnit forKey:@"weather-temp-unit"];
    [d setObject:(self.weatherCustomCity ?: @"") forKey:@"weather-custom-city"];
    [d setDouble:self.weatherCustomLatitude forKey:@"weather-custom-lat"];
    [d setDouble:self.weatherCustomLongitude forKey:@"weather-custom-lon"];
    [d setInteger:self.miniPlayerDockIndex forKey:@"mini-player-dock-index"];
    [d setInteger:self.weatherPillDockIndex forKey:@"weather-pill-dock-index"];
    [d setInteger:self.calendarPillDockIndex forKey:@"calendar-pill-dock-index"];
    [d setInteger:self.messagesPillDockIndex forKey:@"messages-pill-dock-index"];
    [d setObject:(self.widgetPillOrder ?: @[@"messages", @"calendar", @"weather", @"miniplayer"]) forKey:@"widget-pill-order"];
    [d setBool:self.showWindowPreviews forKey:@"show-window-previews"];
    [d setBool:self.showDropShelf forKey:@"show-drop-shelf"];
    [d setBool:self.stackHoverToOpen forKey:@"stack-hover-to-open"];
    [d setBool:self.showBezelHUD forKey:@"show-bezel-hud"];
    [d setBool:self.bezelHUDInputAndCapsLock forKey:@"bezel-hud-input-capslock"];
    [d setBool:self.bezelHUDBluetoothAndBattery forKey:@"bezel-hud-bluetooth-battery"];
    [d setBool:self.bezelHUDLiveMic forKey:@"bezel-hud-live-mic"];
    [d setBool:self.bezelHUDDownloadsActivity forKey:@"bezel-hud-downloads-activity"];
    [d setBool:self.externalDisplayDDCEnabled forKey:@"external-display-ddc-enabled"];
    [d setInteger:self.displayPlacementMode forKey:@"display-placement-mode"];
    if (self.pinnedDisplayUUID.length > 0) {
        [d setObject:self.pinnedDisplayUUID forKey:@"pinned-display-uuid"];
    } else {
        [d removeObjectForKey:@"pinned-display-uuid"];
    }
    [d setInteger:self.privacyShieldMode forKey:@"privacy-shield-mode"];
    [d setObject:(self.activeProfileName.length > 0 ? self.activeProfileName : @"Default") forKey:@"active-profile-name"];
    [d setInteger:self.appGroupStyle forKey:@"app-group-style"];
    [d setBool:self.festiveFinderIcon forKey:@"festive-finder-icon"];
    [d setBool:self.useZAppsLauncher forKey:@"use-zapps-launcher"];
    [d setBool:self.zappsTrackpadPinchEnabled forKey:@"zapps-trackpad-pinch"];
    [d setBool:self.hasCompletedOnboarding forKey:@"has-completed-onboarding"];
    [d setBool:self.minimizeToApplication forKey:@"minimize-to-application"];
    [d setBool:self.showHidden forKey:@"showhidden"];
    [d setInteger:self.dockFinish forKey:@"dock-finish"];
    [d setBool:self.glassRipple forKey:@"glass-ripple"];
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
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *launcher = [fm fileExistsAtPath:@"/System/Applications/Apps.app"]
        ? @"/System/Applications/Apps.app" : @"/System/Applications/Launchpad.app";
    NSString *safari = [fm fileExistsAtPath:@"/Applications/Safari.app"]
        ? @"/Applications/Safari.app" : @"/System/Cryptexes/App/System/Applications/Safari.app";
    NSArray<NSString *> *paths = @[
        launcher,
        safari,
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

- (BOOL)importFromSystemDockReplacingLayout:(BOOL)replaceLayout {
    NSDictionary<NSString *, id> *sys = [NSUserDefaults.standardUserDefaults persistentDomainForName:@"com.apple.dock"];
    if (!sys) return NO;
    // If Cove is currently suppressing stock Dock.app, overlay original backed-up autohide values
    // so "Import from macOS Dock" never imports Cove's extreme 1,000,000s suppression sentinels.
    if ([DKStockDockSuppressor isPreferenceDictionarySuppressedByCove:sys]) {
        NSMutableDictionary<NSString *, id> *merged = [sys mutableCopy];
        for (NSString *k in [DKStockDockSuppressor managedDockPreferenceKeys]) {
            [merged removeObjectForKey:k];
        }
        NSDictionary<NSString *, id> *orig = [DKStockDockSuppressor loadOriginalBackupValuesAtPath:[DKStockDockSuppressor defaultBackupFilePath]];
        if (orig) {
            [merged addEntriesFromDictionary:orig];
        }
        sys = merged;
    }
    return [self importDockDictionary:sys replacingLayout:replaceLayout];
}

+ (NSString *)labelForRecentsListType:(NSInteger)type {
    switch (type) {
        case 1: return NSLocalizedString(@"Recent Applications", nil);
        case 2: return NSLocalizedString(@"Recent Documents", nil);
        case 3: return NSLocalizedString(@"Recent Servers", nil);
        case 4: return NSLocalizedString(@"Favorite Volumes", nil);
        case 5: return NSLocalizedString(@"Favorite Items", nil);
        default: return @"";
    }
}

- (BOOL)importDockDictionary:(NSDictionary<NSString *, id> *)sys replacingLayout:(BOOL)replaceLayout {
    if (![sys isKindOfClass:[NSDictionary class]] || sys.count == 0) {
        return NO;
    }

    NSString *orient = sys[@"orientation"];
    if ([orient isKindOfClass:[NSString class]]) {
        if ([orient isEqualToString:@"left"]) self.orientation = DKOrientationLeft;
        else if ([orient isEqualToString:@"right"]) self.orientation = DKOrientationRight;
        else self.orientation = DKOrientationBottom;
    }

    NSNumber *ts = sys[@"tilesize"];
    if ([ts isKindOfClass:[NSNumber class]]) {
        self.tileSize = fminf(DK_TILE_SIZE_MAX, fmaxf(DK_TILE_SIZE_MIN, ts.floatValue));
    }

    NSNumber *ls = sys[@"largesize"];
    if ([ls isKindOfClass:[NSNumber class]] && ls.floatValue > self.tileSize) {
        self.largeSize = fminf(DK_LARGE_SIZE_MAX, ls.floatValue);
    } else {
        // Fallback when com.apple.dock largesize <= tilesize
        self.largeSize = fminf(DK_LARGE_SIZE_MAX, roundf(self.tileSize * 1.65f));
    }

    if ([sys[@"magnification"] isKindOfClass:[NSNumber class]]) {
        self.magnification = [sys[@"magnification"] boolValue];
    }
    BOOL sysSuppressedByCove = [DKStockDockSuppressor isPreferenceDictionarySuppressedByCove:sys];
    if (!sysSuppressedByCove && [sys[@"autohide"] isKindOfClass:[NSNumber class]]) {
        self.autohide = [sys[@"autohide"] boolValue];
    }
    if ([sys[@"autohide-delay"] isKindOfClass:[NSNumber class]]) {
        float delayVal = [sys[@"autohide-delay"] floatValue];
        if (isfinite(delayVal) && delayVal >= 0.0f && delayVal <= 10.0f) {
            self.autohideDelay = delayVal;
        }
    }
    if ([sys[@"autohide-time-modifier"] isKindOfClass:[NSNumber class]]) {
        float modVal = [sys[@"autohide-time-modifier"] floatValue];
        if (isfinite(modVal) && modVal >= 0.0f && modVal <= 10.0f) {
            self.autohideTimeModifier = modVal;
        }
    }
    if ([sys[@"mineffect"] isKindOfClass:[NSString class]]) {
        NSString *eff = sys[@"mineffect"];
        if ([eff isEqualToString:@"scale"]) {
            self.minimizeEffect = DKMinimizeEffectScale;
        } else if ([eff isEqualToString:@"suck"]) {
            self.minimizeEffect = DKMinimizeEffectSuck;
        } else {
            self.minimizeEffect = DKMinimizeEffectGenie;
        }
    }
    // Mirror com.apple.dock's exact launchanim setting (note: modal/attention bounces remain active even when launchanim=0)
    if ([sys[@"launchanim"] isKindOfClass:[NSNumber class]]) {
        self.launchAnimation = [sys[@"launchanim"] boolValue];
    }
    if ([sys[@"show-process-indicators"] isKindOfClass:[NSNumber class]]) {
        self.showProcessIndicators = [sys[@"show-process-indicators"] boolValue];
    }
    if ([sys[@"show-recents"] isKindOfClass:[NSNumber class]]) {
        self.showRecents = [sys[@"show-recents"] boolValue];
    }
    if ([sys[@"show-recent-count"] isKindOfClass:[NSNumber class]]) {
        NSInteger rc = [sys[@"show-recent-count"] integerValue];
        if (rc >= 1 && rc <= 10) {
            self.showRecentCount = rc;
        }
    }
    if ([sys[@"minimize-to-application"] isKindOfClass:[NSNumber class]]) {
        self.minimizeToApplication = [sys[@"minimize-to-application"] boolValue];
    }
    if ([sys[@"showhidden"] isKindOfClass:[NSNumber class]]) {
        self.showHidden = [sys[@"showhidden"] boolValue];
    }

    if (!replaceLayout) {
        return YES;
    }

    NSFileManager *fm = NSFileManager.defaultManager;
    NSMutableArray<DKTileRecord *> *apps = [NSMutableArray array];
    NSArray *rawApps = sys[@"persistent-apps"];
    if ([rawApps isKindOfClass:[NSArray class]]) {
        for (id entry in rawApps) {
            if (![entry isKindOfClass:[NSDictionary class]]) continue;
            NSString *tileType = entry[@"tile-type"];
            if ([tileType isEqualToString:@"spacer-tile"] || [tileType isEqualToString:@"small-spacer-tile"]) {
                DKTileRecord *sp = [[DKTileRecord alloc] init];
                sp.kind = DKTileKindSpacer;
                sp.smallSpacer = [tileType isEqualToString:@"small-spacer-tile"];
                sp.label = @"";
                [apps addObject:sp];
                continue;
            }
            NSDictionary *td = entry[@"tile-data"];
            if (![td isKindOfClass:[NSDictionary class]]) continue;
            NSString *path = DKPathFromDockFileData(td[@"file-data"]);
            if (path.length == 0) continue;
            DKTileRecord *r = [[DKTileRecord alloc] init];
            r.kind = DKTileKindApplication;
            r.path = path;
            r.bundleIdentifier = [td[@"bundle-identifier"] isKindOfClass:[NSString class]]
                ? td[@"bundle-identifier"]
                : [NSBundle bundleWithPath:path].bundleIdentifier;
            r.label = [td[@"file-label"] isKindOfClass:[NSString class]]
                ? td[@"file-label"]
                : [fm displayNameAtPath:path];
            r.pinned = YES;
            DKNormalizeSystemAppRecord(r, fm);
            [apps addObject:r];
        }
    }

    NSMutableArray<DKTileRecord *> *others = [NSMutableArray array];
    NSArray *rawOthers = sys[@"persistent-others"];
    if ([rawOthers isKindOfClass:[NSArray class]]) {
        for (id entry in rawOthers) {
            if (![entry isKindOfClass:[NSDictionary class]]) continue;
            NSString *tileType = entry[@"tile-type"];
            if ([tileType isEqualToString:@"spacer-tile"] || [tileType isEqualToString:@"small-spacer-tile"]) {
                DKTileRecord *sp = [[DKTileRecord alloc] init];
                sp.kind = DKTileKindSpacer;
                sp.smallSpacer = [tileType isEqualToString:@"small-spacer-tile"];
                sp.label = @"";
                [others addObject:sp];
                continue;
            }
            NSDictionary *td = entry[@"tile-data"];
            if (![td isKindOfClass:[NSDictionary class]]) continue;
            if ([tileType isEqualToString:@"recents-tile"]) {
                id rawType = td[@"list-type"];
                NSInteger type = [rawType respondsToSelector:@selector(integerValue)] ? [rawType integerValue] : 1;
                DKTileRecord *r = [[DKTileRecord alloc] init];
                r.kind = DKTileKindFolder;
                r.recentsListType = MAX(1, MIN(5, type));
                r.path = @"";
                r.label = [DKPreferences labelForRecentsListType:r.recentsListType];
                id rawMode = td[@"showas"];
                NSInteger mode = [rawMode respondsToSelector:@selector(integerValue)] ? [rawMode integerValue] : 0;
                if (mode == 1) r.showAs = DKStackShowAsFan;
                if (mode == 2) r.showAs = DKStackShowAsGrid;
                if (mode == 3) r.showAs = DKStackShowAsList;
                [others addObject:r];
                continue;
            }
            if ([tileType isEqualToString:@"url-tile"]) {
                NSString *urlStr = DKPathFromDockFileData(td[@"url"]);
                if (urlStr.length == 0) continue;
                DKTileRecord *r = [[DKTileRecord alloc] init];
                r.kind = DKTileKindURL;
                r.urlString = urlStr;
                r.label = [td[@"label"] isKindOfClass:[NSString class]] ? td[@"label"] : urlStr;
                [others addObject:r];
                continue;
            }
            NSString *path = DKPathFromDockFileData(td[@"file-data"]);
            if (path.length == 0) continue;
            BOOL isDir = NO;
            [fm fileExistsAtPath:path isDirectory:&isDir];
            DKTileRecord *r = [[DKTileRecord alloc] init];
            r.kind = ([tileType isEqualToString:@"directory-tile"] || isDir) ? DKTileKindFolder : DKTileKindFile;
            r.path = path;
            r.label = [td[@"file-label"] isKindOfClass:[NSString class]] ? td[@"file-label"] : [fm displayNameAtPath:path];
            NSNumber *showas = td[@"showas"];
            if ([showas isKindOfClass:[NSNumber class]]) {
                NSInteger v = showas.integerValue;
                if (v == 1) r.showAs = DKStackShowAsFan;
                else if (v == 2) r.showAs = DKStackShowAsGrid;
                else if (v == 3) r.showAs = DKStackShowAsList;
                else r.showAs = DKStackShowAsAutomatic;
            }
            NSNumber *displayas = td[@"displayas"];
            if ([displayas isKindOfClass:[NSNumber class]]) {
                r.displayAs = (displayas.integerValue == 1) ? DKStackDisplayAsFolder : DKStackDisplayAsStack;
            }
            NSNumber *arr = td[@"arrangement"];
            if ([arr isKindOfClass:[NSNumber class]]) {
                NSInteger a = arr.integerValue;
                if (a >= 1 && a <= 5) r.sortBy = (DKStackSortBy)a;
            }
            [others addObject:r];
        }
    }

    if (apps.count > 0 || others.count > 0) {
        self.persistentApps = apps;
        self.persistentOthers = others;
    }
    return YES;
}

#pragma mark - Launch at Login (launchd LaunchAgent)

static NSString * const kDKLaunchAgentLabel = @"com.william.cove";

+ (NSString *)launchAgentPlistPath {
    NSString *dir = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/LaunchAgents"];
    return [dir stringByAppendingPathComponent:[NSString stringWithFormat:@"%@.plist", kDKLaunchAgentLabel]];
}

+ (nullable NSString *)resolvedLaunchExecutablePath {
    NSString *appsExec = @"/Applications/Cove.app/Contents/MacOS/Cove";
    if ([NSFileManager.defaultManager isExecutableFileAtPath:appsExec]) {
        return appsExec;
    }
    NSString *bundlePath = NSBundle.mainBundle.bundlePath;
    if ([bundlePath hasSuffix:@".app"]) {
        NSString *execPath = NSBundle.mainBundle.executablePath;
        if (execPath.length > 0 && [NSFileManager.defaultManager isExecutableFileAtPath:execPath]) {
            return execPath;
        }
    }
    return nil;
}

+ (BOOL)runLaunchctlWithArguments:(NSArray<NSString *> *)args exitStatus:(int *)outStatus {
    if (args.count == 0) return NO;
    NSTask *task = [[NSTask alloc] init];
    task.executableURL = [NSURL fileURLWithPath:@"/bin/launchctl"];
    task.arguments = args;
    task.standardOutput = [NSPipe pipe];
    task.standardError = [NSPipe pipe];
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    task.terminationHandler = ^(NSTask * _Nonnull finished) {
        (void)finished;
        dispatch_semaphore_signal(done);
    };
    NSError *launchErr = nil;
    if (![task launchAndReturnError:&launchErr]) {
        task.terminationHandler = nil;
        return NO;
    }
    long waited = dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3000 * NSEC_PER_MSEC)));
    if (waited != 0) {
        task.terminationHandler = nil;
        if (task.isRunning) [task terminate];
        return NO;
    }
    if (outStatus) *outStatus = task.terminationStatus;
    return YES;
}

+ (BOOL)isLaunchAtLoginEnabled {
    NSString *plistPath = [self launchAgentPlistPath];
    NSDictionary *dict = [NSDictionary dictionaryWithContentsOfFile:plistPath];
    if (![dict isKindOfClass:[NSDictionary class]]) {
        return NO;
    }
    NSString *label = dict[@"Label"];
    NSNumber *runAtLoad = dict[@"RunAtLoad"];
    NSArray *progArgs = dict[@"ProgramArguments"];
    if (![label isEqualToString:kDKLaunchAgentLabel] || ![runAtLoad boolValue]) {
        return NO;
    }
    if (![progArgs isKindOfClass:[NSArray class]] || progArgs.count == 0) {
        return NO;
    }
    NSString *execPath = progArgs.firstObject;
    return ([execPath isKindOfClass:[NSString class]] && execPath.length > 0);
}

+ (BOOL)setLaunchAtLoginEnabled:(BOOL)enabled error:(NSError * _Nullable * _Nullable)outError {
    NSString *plistPath = [self launchAgentPlistPath];
    NSString *domainTarget = [NSString stringWithFormat:@"gui/%u", (unsigned int)getuid()];
    NSString *serviceTarget = [NSString stringWithFormat:@"%@/%@", domainTarget, kDKLaunchAgentLabel];
    NSFileManager *fm = NSFileManager.defaultManager;

    if (!enabled) {
        int ignored = 0;
        [self runLaunchctlWithArguments:@[@"bootout", serviceTarget] exitStatus:&ignored];
        if ([fm fileExistsAtPath:plistPath]) {
            return [fm removeItemAtPath:plistPath error:outError];
        }
        return YES;
    }

    NSString *execPath = [self resolvedLaunchExecutablePath];
    if (execPath.length == 0) {
        if (outError) {
            *outError = [NSError errorWithDomain:@"com.william.cove.launchagent"
                                            code:1
                                        userInfo:@{ NSLocalizedDescriptionKey: @"Cove.app must be installed in /Applications (or run from an app bundle) to enable Launch at Login." }];
        }
        return NO;
    }

    NSString *dir = plistPath.stringByDeletingLastPathComponent;
    if (![fm fileExistsAtPath:dir]) {
        if (![fm createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:outError]) {
            return NO;
        }
    }

    NSDictionary *plist = @{
        @"Label": kDKLaunchAgentLabel,
        @"ProgramArguments": @[execPath],
        @"RunAtLoad": @YES,
        @"KeepAlive": @NO,
        @"LimitLoadToSessionType": @"Aqua",
        @"ProcessType": @"Interactive",
    };
    NSError *serErr = nil;
    NSData *xmlData = [NSPropertyListSerialization dataWithPropertyList:plist
                                                                 format:NSPropertyListXMLFormat_v1_0
                                                                options:0
                                                                  error:&serErr];
    if (!xmlData) {
        if (outError) *outError = serErr;
        return NO;
    }
    if (![xmlData writeToFile:plistPath options:NSDataWritingAtomic error:outError]) {
        return NO;
    }

    // Boot out any stale registration before bootstrapping the updated plist.
    int bootoutStatus = 0;
    [self runLaunchctlWithArguments:@[@"bootout", serviceTarget] exitStatus:&bootoutStatus];
    int bootstrapStatus = 0;
    BOOL ran = [self runLaunchctlWithArguments:@[@"bootstrap", domainTarget, plistPath] exitStatus:&bootstrapStatus];
    // Note: if already loaded inside the same login session or run headless, keep the valid plist on disk.
    (void)ran;
    (void)bootstrapStatus;
    return [self isLaunchAtLoginEnabled];
}

#pragma mark - Named Dock Profiles (profiles.json)

static NSArray<NSString *> *DKBuiltinProfileNames(void) {
    return @[@"Default", @"Work", @"Focus", @"Presentation"];
}

+ (NSString *)defaultProfilesFilePath {
    NSString *appSupport = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/Cove"];
    return [appSupport stringByAppendingPathComponent:@"profiles.json"];
}

+ (nullable NSString *)sanitizedProfileName:(nullable NSString *)rawName {
    if (![rawName isKindOfClass:[NSString class]]) return nil;
    NSString *trimmed = [rawName stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (trimmed.length == 0 || trimmed.length > 48) return nil;
    if ([trimmed containsString:@"/"] || [trimmed containsString:@"\\"] || [trimmed containsString:@".."]) {
        return nil;
    }
    NSCharacterSet *ctrl = NSCharacterSet.controlCharacterSet;
    if ([trimmed rangeOfCharacterFromSet:ctrl].location != NSNotFound) {
        return nil;
    }
    return trimmed;
}

- (NSDictionary<NSString *, id> *)serializedCurrentProfileSnapshot {
    NSMutableArray *apps = [NSMutableArray arrayWithCapacity:self.persistentApps.count];
    for (DKTileRecord *r in self.persistentApps) {
        [apps addObject:[r toDictionary]];
    }
    NSMutableArray *others = [NSMutableArray arrayWithCapacity:self.persistentOthers.count];
    for (DKTileRecord *r in self.persistentOthers) {
        [others addObject:[r toDictionary]];
    }
    return @{
        @"persistentApps": apps,
        @"persistentOthers": others,
        @"showMiniPlayer": @(self.showMiniPlayer),
        @"showMessagesPill": @(self.showMessagesPill),
        @"showCalendarWidget": @(self.showCalendarWidget),
        @"showWeatherWidget": @(self.showWeatherWidget),
        @"showRecents": @(self.showRecents),
        @"privacyShieldMode": @(self.privacyShieldMode),
        @"autohide": @(self.autohide),
        @"dockFinish": @(self.dockFinish),
        @"glassRipple": @(self.glassRipple),
    };
}

- (void)applyProfileSnapshot:(NSDictionary<NSString *, id> *)snap {
    if (![snap isKindOfClass:[NSDictionary class]]) return;
    NSFileManager *fm = NSFileManager.defaultManager;
    NSArray *rawApps = snap[@"persistentApps"];
    if ([rawApps isKindOfClass:[NSArray class]]) {
        NSMutableArray<DKTileRecord *> *apps = [NSMutableArray arrayWithCapacity:rawApps.count];
        for (id item in rawApps) {
            DKTileRecord *r = [DKTileRecord fromDictionary:item];
            if (r) {
                DKNormalizeSystemAppRecord(r, fm);
                [apps addObject:r];
            }
        }
        self.persistentApps = apps;
    }
    NSArray *rawOthers = snap[@"persistentOthers"];
    if ([rawOthers isKindOfClass:[NSArray class]]) {
        NSMutableArray<DKTileRecord *> *others = [NSMutableArray arrayWithCapacity:rawOthers.count];
        for (id item in rawOthers) {
            DKTileRecord *r = [DKTileRecord fromDictionary:item];
            if (r) [others addObject:r];
        }
        self.persistentOthers = others;
    }
    if (snap[@"dockFinish"]) self.dockFinish = DKReadDockFinish(snap[@"dockFinish"]);
    if ([snap[@"glassRipple"] isKindOfClass:[NSNumber class]]) self.glassRipple = [snap[@"glassRipple"] boolValue];
    if ([snap[@"showMiniPlayer"] isKindOfClass:[NSNumber class]]) self.showMiniPlayer = [snap[@"showMiniPlayer"] boolValue];
    if ([snap[@"showMessagesPill"] isKindOfClass:[NSNumber class]]) self.showMessagesPill = [snap[@"showMessagesPill"] boolValue];
    if ([snap[@"showCalendarWidget"] isKindOfClass:[NSNumber class]]) self.showCalendarWidget = [snap[@"showCalendarWidget"] boolValue];
    if ([snap[@"showWeatherWidget"] isKindOfClass:[NSNumber class]]) self.showWeatherWidget = [snap[@"showWeatherWidget"] boolValue];
    if ([snap[@"showRecents"] isKindOfClass:[NSNumber class]]) self.showRecents = [snap[@"showRecents"] boolValue];
    if ([snap[@"privacyShieldMode"] isKindOfClass:[NSNumber class]]) {
        NSInteger m = [snap[@"privacyShieldMode"] integerValue];
        if (m >= DKPrivacyShieldModeOff && m <= DKPrivacyShieldModeAlwaysOn) {
            self.privacyShieldMode = (DKPrivacyShieldMode)m;
        }
    }
    if ([snap[@"autohide"] isKindOfClass:[NSNumber class]]) self.autohide = [snap[@"autohide"] boolValue];
}

+ (NSMutableDictionary<NSString *, NSDictionary<NSString *, id> *> *)loadProfilesStoreAtPath:(NSString *)filePath {
    NSMutableDictionary<NSString *, NSDictionary<NSString *, id> *> *out = [NSMutableDictionary dictionary];
    if (filePath.length == 0) return out;
    NSData *data = [NSData dataWithContentsOfFile:filePath];
    if (data.length == 0) return out;
    id parsed = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if (![parsed isKindOfClass:[NSDictionary class]]) return out;
    NSDictionary *profiles = ((NSDictionary *)parsed)[@"profiles"];
    if (![profiles isKindOfClass:[NSDictionary class]]) return out;
    for (id key in profiles) {
        if ([key isKindOfClass:[NSString class]] && [profiles[key] isKindOfClass:[NSDictionary class]]) {
            NSString *clean = [self sanitizedProfileName:key];
            if (clean.length > 0) {
                out[clean] = profiles[key];
            }
        }
    }
    return out;
}

+ (BOOL)writeProfilesStore:(NSDictionary<NSString *, NSDictionary<NSString *, id> *> *)profiles toPath:(NSString *)filePath {
    if (filePath.length == 0) return NO;
    NSString *dir = filePath.stringByDeletingLastPathComponent;
    NSFileManager *fm = NSFileManager.defaultManager;
    if (dir.length > 0 && ![fm fileExistsAtPath:dir]) {
        if (![fm createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil]) {
            return NO;
        }
    }
    NSDictionary *root = @{
        @"version": @1,
        @"profiles": profiles ?: @{},
    };
    NSError *err = nil;
    NSData *json = [NSJSONSerialization dataWithJSONObject:root
                                                   options:NSJSONWritingPrettyPrinted | NSJSONWritingSortedKeys
                                                     error:&err];
    if (!json || err) return NO;
    return [json writeToFile:filePath options:NSDataWritingAtomic error:nil];
}

- (NSArray<NSString *> *)availableProfileNames {
    return [self availableProfileNamesAtPath:[DKPreferences defaultProfilesFilePath]];
}

- (NSArray<NSString *> *)availableProfileNamesAtPath:(NSString *)filePath {
    NSMutableOrderedSet<NSString *> *names = [NSMutableOrderedSet orderedSetWithArray:DKBuiltinProfileNames()];
    NSDictionary *stored = [DKPreferences loadProfilesStoreAtPath:filePath];
    NSArray<NSString *> *sortedKeys = [stored.allKeys sortedArrayUsingSelector:@selector(localizedCaseInsensitiveCompare:)];
    for (NSString *k in sortedKeys) {
        [names addObject:k];
    }
    if (self.activeProfileName.length > 0) {
        NSString *active = [DKPreferences sanitizedProfileName:self.activeProfileName];
        if (active.length > 0) [names addObject:active];
    }
    return names.array;
}

- (BOOL)saveCurrentStateAsProfileNamed:(NSString *)name {
    return [self saveCurrentStateAsProfileNamed:name atPath:[DKPreferences defaultProfilesFilePath]];
}

- (BOOL)saveCurrentStateAsProfileNamed:(NSString *)name atPath:(NSString *)filePath {
    NSString *clean = [DKPreferences sanitizedProfileName:name];
    if (clean.length == 0) return NO;
    NSMutableDictionary<NSString *, NSDictionary<NSString *, id> *> *store = [DKPreferences loadProfilesStoreAtPath:filePath];
    // Preserve previous Default profile snapshot before saving under a brand-new profile name
    NSString *prevActive = [DKPreferences sanitizedProfileName:self.activeProfileName] ?: @"Default";
    if (![prevActive isEqualToString:clean] && !store[prevActive]) {
        store[prevActive] = [self serializedCurrentProfileSnapshot];
    }
    store[clean] = [self serializedCurrentProfileSnapshot];
    if (![DKPreferences writeProfilesStore:store toPath:filePath]) {
        return NO;
    }
    self.activeProfileName = clean;
    [self save];
    return YES;
}

- (BOOL)switchToProfileNamed:(NSString *)name {
    return [self switchToProfileNamed:name atPath:[DKPreferences defaultProfilesFilePath]];
}

- (BOOL)switchToProfileNamed:(NSString *)name atPath:(NSString *)filePath {
    NSString *clean = [DKPreferences sanitizedProfileName:name];
    if (clean.length == 0) return NO;

    NSMutableDictionary<NSString *, NSDictionary<NSString *, id> *> *store = [DKPreferences loadProfilesStoreAtPath:filePath];
    NSString *matchedKey = nil;
    for (NSString *k in store) {
        if ([k caseInsensitiveCompare:clean] == NSOrderedSame) {
            matchedKey = k;
            break;
        }
    }
    NSString *builtinMatch = nil;
    for (NSString *b in DKBuiltinProfileNames()) {
        if ([b caseInsensitiveCompare:clean] == NSOrderedSame) {
            builtinMatch = b;
            break;
        }
    }
    NSString *targetName = matchedKey ?: builtinMatch;
    if (targetName.length == 0) {
        return NO;
    }

    NSString *currentActive = [DKPreferences sanitizedProfileName:self.activeProfileName] ?: @"Default";
    if ([currentActive caseInsensitiveCompare:targetName] == NSOrderedSame) {
        if (!store[currentActive]) {
            store[currentActive] = [self serializedCurrentProfileSnapshot];
            [DKPreferences writeProfilesStore:store toPath:filePath];
        }
        return YES;
    }

    // Snapshot current active profile before switching so switching back is lossless.
    store[currentActive] = [self serializedCurrentProfileSnapshot];

    NSDictionary<NSString *, id> *targetSnap = store[targetName];
    if (targetSnap) {
        [self applyProfileSnapshot:targetSnap];
    } else if ([targetName isEqualToString:@"Focus"]) {
        self.showMessagesPill = NO;
        self.showMiniPlayer = NO;
        self.showWeatherWidget = NO;
        self.showRecents = NO;
        self.showCalendarWidget = YES;
        store[targetName] = [self serializedCurrentProfileSnapshot];
    } else if ([targetName isEqualToString:@"Presentation"]) {
        self.privacyShieldMode = DKPrivacyShieldModeAlwaysOn;
        self.showMessagesPill = NO;
        self.showWeatherWidget = NO;
        self.showRecents = NO;
        store[targetName] = [self serializedCurrentProfileSnapshot];
    } else if ([targetName isEqualToString:@"Work"]) {
        self.privacyShieldMode = DKPrivacyShieldModeAutoWhenScreenShared;
        self.showCalendarWidget = YES;
        self.showMessagesPill = YES;
        self.showMiniPlayer = YES;
        store[targetName] = [self serializedCurrentProfileSnapshot];
    } else {
        // Default profile not yet persisted: keep current layout and save it cleanly.
        store[targetName] = [self serializedCurrentProfileSnapshot];
    }

    [DKPreferences writeProfilesStore:store toPath:filePath];
    self.activeProfileName = targetName;
    [self save];
    return YES;
}

- (BOOL)deleteProfileNamed:(NSString *)name {
    return [self deleteProfileNamed:name atPath:[DKPreferences defaultProfilesFilePath]];
}

- (BOOL)deleteProfileNamed:(NSString *)name atPath:(NSString *)filePath {
    NSString *clean = [DKPreferences sanitizedProfileName:name];
    if (clean.length == 0 || [clean caseInsensitiveCompare:@"Default"] == NSOrderedSame) {
        return NO;
    }
    NSMutableDictionary<NSString *, NSDictionary<NSString *, id> *> *store = [DKPreferences loadProfilesStoreAtPath:filePath];
    NSString *matchedKey = nil;
    for (NSString *k in store) {
        if ([k caseInsensitiveCompare:clean] == NSOrderedSame) {
            matchedKey = k;
            break;
        }
    }
    if (!matchedKey) return NO;
    [store removeObjectForKey:matchedKey];
    if (![DKPreferences writeProfilesStore:store toPath:filePath]) {
        return NO;
    }
    if ([self.activeProfileName caseInsensitiveCompare:matchedKey] == NSOrderedSame) {
        [self switchToProfileNamed:@"Default" atPath:filePath];
    }
    return YES;
}

@end

#pragma mark - cove:// Automation URL Parser & Strict Validator

@interface DKCoveURLCommand ()
@property (nonatomic, assign, readwrite) DKCoveURLCommandKind kind;
@property (nonatomic, copy, readwrite, nullable) NSString *profileName;
@property (nonatomic, copy, readwrite, nullable) NSString *filePath;
@property (nonatomic, copy, readwrite, nullable) NSString *privacyShieldState;
@property (nonatomic, copy, readwrite, nullable) NSString *activityID;
@property (nonatomic, copy, readwrite, nullable) NSString *activityTitle;
@property (nonatomic, assign, readwrite) float activityProgress;
@property (nonatomic, assign, readwrite) BOOL hasActivityProgress;
@property (nonatomic, assign, readwrite) BOOL clearActivity;
@end

@implementation DKCoveURLCommand

static NSString * _Nullable DKQueryValue(NSArray<NSURLQueryItem *> *items, NSString *key) {
    for (NSURLQueryItem *item in items) {
        if ([item.name caseInsensitiveCompare:key] == NSOrderedSame) {
            return item.value;
        }
    }
    return nil;
}

static BOOL DKIsValidActivityID(NSString *raw) {
    if (raw.length == 0 || raw.length > 64) return NO;
    for (NSUInteger i = 0; i < raw.length; ++i) {
        unichar c = [raw characterAtIndex:i];
        BOOL ok = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') ||
                  (c >= '0' && c <= '9') || c == '.' || c == '_' || c == '-';
        if (!ok) return NO;
    }
    if ([raw isEqualToString:@"."] || [raw isEqualToString:@".."]) return NO;
    return YES;
}

static NSString * _Nullable DKSanitizeActivityTitle(NSString * _Nullable raw) {
    if (![raw isKindOfClass:[NSString class]]) return nil;
    NSMutableString *out = [NSMutableString stringWithCapacity:MIN((NSUInteger)64, raw.length)];
    for (NSUInteger i = 0; i < raw.length; ++i) {
        unichar c = [raw characterAtIndex:i];
        if (c < 0x20 || c == 0x7F) {
            [out appendString:@" "];
        } else {
            [out appendFormat:@"%C", c];
        }
    }
    NSString *trimmed = [out stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (trimmed.length == 0) return nil;
    if (trimmed.length > 64) {
        trimmed = [trimmed substringToIndex:64];
    }
    return trimmed;
}

static BOOL DKValidateAbsoluteNoTraversalPath(NSString *rawPath, NSString * _Nullable * _Nullable outCleanPath) {
    if (![rawPath isKindOfClass:[NSString class]] || rawPath.length == 0 || rawPath.length > 4096) return NO;
    if (![rawPath hasPrefix:@"/"]) return NO;
    for (NSUInteger i = 0; i < rawPath.length; ++i) {
        unichar c = [rawPath characterAtIndex:i];
        if (c == 0 || c < 0x20 || c == 0x7F) return NO;
    }
    NSArray<NSString *> *components = [rawPath pathComponents];
    for (NSString *comp in components) {
        if ([comp isEqualToString:@".."]) {
            return NO;
        }
    }
    NSString *standardized = [rawPath stringByStandardizingPath];
    if (![standardized hasPrefix:@"/"]) return NO;
    if (outCleanPath) *outCleanPath = standardized;
    return YES;
}

+ (nullable instancetype)parseURL:(nullable NSURL *)url {
    if (![url isKindOfClass:[NSURL class]]) return nil;
    if (!url.scheme || [url.scheme caseInsensitiveCompare:@"cove"] != NSOrderedSame) {
        return nil;
    }
    NSURLComponents *comps = [NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:NO];
    if (!comps) return nil;

    NSString *host = comps.host.lowercaseString ?: @"";
    NSString *path = comps.path.lowercaseString ?: @"";
    if ([path hasSuffix:@"/"] && path.length > 1) {
        path = [path substringToIndex:path.length - 1];
    }
    NSArray<NSURLQueryItem *> *q = comps.queryItems ?: @[];

    if ([host isEqualToString:@"profile"] && [path isEqualToString:@"/set"]) {
        NSString *name = [DKPreferences sanitizedProfileName:DKQueryValue(q, @"name")];
        if (name.length == 0) return nil;
        DKCoveURLCommand *cmd = [[DKCoveURLCommand alloc] init];
        cmd.kind = DKCoveURLCommandProfileSet;
        cmd.profileName = name;
        return cmd;
    }

    if ([host isEqualToString:@"dropshelf"] && [path isEqualToString:@"/add"]) {
        // Also reject raw percent-encoded NUL bytes (%00) before decoding
        NSString *rawPercentQuery = comps.percentEncodedQuery ?: @"";
        if ([rawPercentQuery.lowercaseString containsString:@"%00"]) return nil;
        NSString *rawPath = DKQueryValue(q, @"path");
        NSString *cleanPath = nil;
        if (!DKValidateAbsoluteNoTraversalPath(rawPath, &cleanPath)) {
            return nil;
        }
        DKCoveURLCommand *cmd = [[DKCoveURLCommand alloc] init];
        cmd.kind = DKCoveURLCommandDropShelfAdd;
        cmd.filePath = cleanPath;
        return cmd;
    }

    if ([host isEqualToString:@"privacy-shield"] && (path.length == 0 || [path isEqualToString:@"/"])) {
        NSString *state = DKQueryValue(q, @"state").lowercaseString;
        if (!([state isEqualToString:@"on"] ||
              [state isEqualToString:@"off"] ||
              [state isEqualToString:@"auto"] ||
              [state isEqualToString:@"toggle"])) {
            return nil;
        }
        DKCoveURLCommand *cmd = [[DKCoveURLCommand alloc] init];
        cmd.kind = DKCoveURLCommandPrivacyShield;
        cmd.privacyShieldState = state;
        return cmd;
    }

    if ([host isEqualToString:@"notch"] && [path isEqualToString:@"/activity"]) {
        NSString *actID = DKQueryValue(q, @"id");
        if (!DKIsValidActivityID(actID)) return nil;

        NSString *progressStr = [DKQueryValue(q, @"progress") stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        BOOL isClear = (progressStr.length > 0 && [progressStr caseInsensitiveCompare:@"clear"] == NSOrderedSame);
        DKCoveURLCommand *cmd = [[DKCoveURLCommand alloc] init];
        cmd.kind = DKCoveURLCommandNotchActivity;
        cmd.activityID = actID;
        cmd.clearActivity = isClear;

        if (!isClear) {
            NSString *title = DKSanitizeActivityTitle(DKQueryValue(q, @"title"));
            if (title.length == 0) return nil;
            cmd.activityTitle = title;

            if (progressStr.length > 0) {
                NSScanner *sc = [NSScanner scannerWithString:progressStr];
                double val = 0.0;
                if (![sc scanDouble:&val] || !sc.isAtEnd || !isfinite(val)) {
                    return nil;
                }
                if (val < 0.0) val = 0.0;
                if (val > 1.0) val = 1.0;
                cmd.activityProgress = (float)val;
                cmd.hasActivityProgress = YES;
            }
        }
        return cmd;
    }

    return nil;
}

@end
