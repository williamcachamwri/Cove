#import <AppKit/AppKit.h>
#import <signal.h>
#import "DKPreferences.h"
#import "DKDockModel.h"
#import "DKDockBarController.h"
#import "DKSystemHUDMonitor.h"
#import "DKSparkleUpdater.h"
#import "DKDockPerformanceRun.h"
#import "CoveSwiftUI-Swift.h"

static NSString * const kDKAutomationOpenURLNotification = @"com.william.cove.automation.openURL";

static NSArray<NSURL *> *DKAutomationURLsFromArguments(NSArray<NSString *> *args) {
    NSMutableArray<NSURL *> *urls = [NSMutableArray array];
    NSCharacterSet *qAllowed = NSCharacterSet.URLQueryAllowedCharacterSet;
    for (NSUInteger i = 1; i < args.count; ++i) {
        NSString *arg = args[i];
        if ([arg isEqualToString:@"--open-url"] && i + 1 < args.count) {
            NSURL *u = [NSURL URLWithString:args[++i]];
            if (u) [urls addObject:u];
        } else if ([arg hasPrefix:@"--open-url="]) {
            NSURL *u = [NSURL URLWithString:[arg substringFromIndex:@"--open-url=".length]];
            if (u) [urls addObject:u];
        } else if ([arg isEqualToString:@"--profile"] && i + 1 < args.count) {
            NSString *val = [args[++i] stringByAddingPercentEncodingWithAllowedCharacters:qAllowed] ?: @"";
            NSURL *u = [NSURL URLWithString:[NSString stringWithFormat:@"cove://profile/set?name=%@", val]];
            if (u) [urls addObject:u];
        } else if ([arg hasPrefix:@"--profile="]) {
            NSString *raw = [arg substringFromIndex:@"--profile=".length];
            NSString *val = [raw stringByAddingPercentEncodingWithAllowedCharacters:qAllowed] ?: @"";
            NSURL *u = [NSURL URLWithString:[NSString stringWithFormat:@"cove://profile/set?name=%@", val]];
            if (u) [urls addObject:u];
        } else if ([arg isEqualToString:@"--drop-shelf-add"] && i + 1 < args.count) {
            NSString *val = [args[++i] stringByAddingPercentEncodingWithAllowedCharacters:qAllowed] ?: @"";
            NSURL *u = [NSURL URLWithString:[NSString stringWithFormat:@"cove://dropshelf/add?path=%@", val]];
            if (u) [urls addObject:u];
        } else if ([arg hasPrefix:@"--drop-shelf-add="]) {
            NSString *raw = [arg substringFromIndex:@"--drop-shelf-add=".length];
            NSString *val = [raw stringByAddingPercentEncodingWithAllowedCharacters:qAllowed] ?: @"";
            NSURL *u = [NSURL URLWithString:[NSString stringWithFormat:@"cove://dropshelf/add?path=%@", val]];
            if (u) [urls addObject:u];
        }
    }
    return urls;
}

@interface DKAppDelegate : NSObject <NSApplicationDelegate>
@property (nonatomic, strong) DKPreferences *preferences;
@property (nonatomic, strong) DKDockModel *model;
@property (nonatomic, strong) DKDockBarController *controller;
@property (nonatomic, strong) NSMutableArray<NSURL *> *pendingOpenURLs;
@property (nonatomic, strong) dispatch_source_t sigtermSource;
@property (nonatomic, strong) dispatch_source_t sigintSource;
@end

@implementation DKAppDelegate

- (instancetype)init {
    self = [super init];
    if (self) {
        _pendingOpenURLs = [NSMutableArray array];
    }
    return self;
}

- (void)handleAutomationOpenURLNotification:(NSNotification *)note {
    NSString *urlStr = [note.userInfo[@"url"] isKindOfClass:[NSString class]] ? note.userInfo[@"url"] : nil;
    if (urlStr.length == 0) return;
    NSURL *u = [NSURL URLWithString:urlStr];
    if (!u) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self.controller) {
            [self.controller handleCoveURL:u];
        } else {
            [self.pendingOpenURLs addObject:u];
        }
    });
}

- (void)application:(NSApplication *)application openURLs:(NSArray<NSURL *> *)urls {
    (void)application;
    for (NSURL *u in urls) {
        if (self.controller) {
            [self.controller handleCoveURL:u];
        } else {
            [self.pendingOpenURLs addObject:u];
        }
    }
}

- (void)installSignalHandlers {
    signal(SIGTERM, SIG_IGN);
    signal(SIGINT, SIG_IGN);
    self.sigtermSource = dispatch_source_create(DISPATCH_SOURCE_TYPE_SIGNAL, SIGTERM, 0, dispatch_get_main_queue());
    dispatch_source_set_event_handler(self.sigtermSource, ^{
        [NSApp terminate:nil];
    });
    dispatch_resume(self.sigtermSource);

    self.sigintSource = dispatch_source_create(DISPATCH_SOURCE_TYPE_SIGNAL, SIGINT, 0, dispatch_get_main_queue());
    dispatch_source_set_event_handler(self.sigintSource, ^{
        [NSApp terminate:nil];
    });
    dispatch_resume(self.sigintSource);
}

- (void)buildMainMenu {
    NSMenu *mainMenu = [[NSMenu alloc] initWithTitle:@"MainMenu"];
    NSMenuItem *appItem = [[NSMenuItem alloc] initWithTitle:@"Cove" action:nil keyEquivalent:@""];
    NSMenu *appMenu = [[NSMenu alloc] initWithTitle:@"Cove"];

    NSMenuItem *settingsItem = [[NSMenuItem alloc] initWithTitle:@"Cove Settings…"
                                                          action:@selector(openSettingsMenuAction:)
                                                   keyEquivalent:@","];
    settingsItem.target = self;
    [appMenu addItem:settingsItem];

    NSMenuItem *updateItem = [[NSMenuItem alloc] initWithTitle:@"Check for Updates…"
                                                        action:@selector(checkForUpdatesMenuAction:)
                                                 keyEquivalent:@""];
    updateItem.target = self;
    [appMenu addItem:updateItem];

    NSMenuItem *tourItem = [[NSMenuItem alloc] initWithTitle:@"Welcome Tour…"
                                                      action:@selector(openOnboardingMenuAction:)
                                               keyEquivalent:@""];
    tourItem.target = self;
    [appMenu addItem:tourItem];

    NSMenuItem *autoHideItem = [[NSMenuItem alloc] initWithTitle:@"Toggle Auto-Hide Dock"
                                                          action:@selector(toggleAutoHideMenuAction:)
                                                   keyEquivalent:@"d"];
    autoHideItem.keyEquivalentModifierMask = NSEventModifierFlagOption | NSEventModifierFlagCommand;
    autoHideItem.target = self;
    [appMenu addItem:autoHideItem];

    NSMenuItem *measure = [[NSMenuItem alloc] initWithTitle:@"Measure Dock Performance…"
                                                     action:@selector(measureDockPerformance:)
                                              keyEquivalent:@"p"];
    measure.keyEquivalentModifierMask = NSEventModifierFlagShift | NSEventModifierFlagCommand;
    measure.target = self;
    [appMenu addItem:measure];

    [appMenu addItem:NSMenuItem.separatorItem];
    NSMenuItem *minItem = [[NSMenuItem alloc] initWithTitle:@"Minimize"
                                                     action:@selector(performMiniaturize:)
                                              keyEquivalent:@"m"];
    [appMenu addItem:minItem];
    NSMenuItem *closeItem = [[NSMenuItem alloc] initWithTitle:@"Close Window"
                                                       action:@selector(performClose:)
                                                keyEquivalent:@"w"];
    [appMenu addItem:closeItem];
    NSMenuItem *quitItem = [[NSMenuItem alloc] initWithTitle:@"Quit Cove"
                                                      action:@selector(terminate:)
                                               keyEquivalent:@"q"];
    [appMenu addItem:quitItem];

    appItem.submenu = appMenu;
    [mainMenu addItem:appItem];
    NSApp.mainMenu = mainMenu;
}

- (void)showSettingsWindow {
    [CoveSettingsBridge.shared showWithDockController:self.controller];
}

- (void)showOnboardingWindow {
    __weak typeof(self) weakSelf = self;
    [CoveOnboardingBridge.shared showWithDockController:self.controller onFinish:^(BOOL openSettings) {
        if (openSettings) {
            [weakSelf showSettingsWindow];
        }
    }];
}

- (void)openSettingsMenuAction:(id)sender   { (void)sender; [self showSettingsWindow]; }
- (void)checkForUpdatesMenuAction:(id)sender { (void)sender; [DKSparkleUpdater.sharedUpdater checkForUpdates]; }
- (void)openOnboardingMenuAction:(id)sender { (void)sender; [self showOnboardingWindow]; }
- (void)toggleAutoHideMenuAction:(id)sender { (void)sender; [self.controller toggleAutoHide]; }

- (void)measureDockPerformance:(id)sender {
    (void)sender;
    [DKDockPerformanceRun showForDock:self.controller];
}

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    (void)notification;
    [self installSignalHandlers];
    [self buildMainMenu];

    NSArray<NSString *> *args = NSProcessInfo.processInfo.arguments;
    BOOL allowSecondary = [args containsObject:@"--open-settings"] ||
                          [args containsObject:@"--open-onboarding"] ||
                          [args containsObject:@"--open-zapps"] ||
                          [args containsObject:@"--preview-messages"] ||
                          [args containsObject:@"--preview-miniplayer"] ||
                          [args containsObject:@"--preview-window-strip"] ||
                          [args containsObject:@"--preview-drop-shelf"] ||
                          [args containsObject:@"--preview-downloads-fan"] ||
                          [args containsObject:@"--preview-downloads-grid"] ||
                          [args containsObject:@"--preview-app-group-grid"] ||
                          [args containsObject:@"--preview-app-group-arc"] ||
                          [args containsObject:@"--preview-bezel-volume"] ||
                          [args containsObject:@"--preview-bezel-brightness"] ||
                          [args containsObject:@"--preview-bezel-brightness-low"] ||
                          [args containsObject:@"--preview-bezel-brightness-high"] ||
                          [args containsObject:@"--preview-bezel-input"] ||
                          [args containsObject:@"--preview-bezel-mic"] ||
                          [args containsObject:@"--preview-bezel-download"] ||
                          [args containsObject:@"--preview-bezel-download-done"];

    NSArray<NSURL *> *cliURLs = DKAutomationURLsFromArguments(args);
    NSString *bid = NSBundle.mainBundle.bundleIdentifier;
    if (bid.length > 0 && !allowSecondary) {
        NSArray<NSRunningApplication *> *others = [NSRunningApplication runningApplicationsWithBundleIdentifier:bid];
        pid_t me = NSProcessInfo.processInfo.processIdentifier;
        for (NSRunningApplication *app in others) {
            if (app.processIdentifier != me) {
                for (NSURL *u in cliURLs) {
                    if ([DKCoveURLCommand parseURL:u] != nil) {
                        [NSDistributedNotificationCenter.defaultCenter postNotificationName:kDKAutomationOpenURLNotification
                                                                                     object:nil
                                                                                   userInfo:@{ @"url": u.absoluteString }
                                                                         deliverImmediately:YES];
                    }
                }
                [NSApp terminate:nil];
                return;
            }
        }
    }

    self.preferences = [[DKPreferences alloc] initWithDomain:DKPreferencesDomain];
    [self.preferences load];

    self.model = [[DKDockModel alloc] initWithPreferences:self.preferences trashMonitor:nil observeSystem:YES];
    // One-time migration when upgrading into unified Cove + ZApps:
    // remove any legacy standalone /Applications/ZApps.app duplicate and place ZApps right beside Finder.
    if (![NSUserDefaults.standardUserDefaults boolForKey:@"dk.migrated-integrated-zapps-v1"]) {
        [self.model ensureAppsLauncherTileBesideFinder];
        [NSUserDefaults.standardUserDefaults setBool:YES forKey:@"dk.migrated-integrated-zapps-v1"];
    }
    self.controller = [[DKDockBarController alloc] initWithModel:self.model];
    __weak typeof(self) weakSelf = self;
    self.controller.onRequestOpenSettings = ^{
        [weakSelf showSettingsWindow];
    };
    self.controller.onRequestOpenAppGroupsSettings = ^{
        [weakSelf showSettingsWindow];
        [CoveSettingsBridge.shared selectTabIndex:2];
    };
    self.controller.onRequestOpenOnboarding = ^{
        [weakSelf showOnboardingWindow];
    };
    if (allowSecondary) {
        self.controller.stockDockSuppressor.applyLiveSystemActions = NO;
    }
    [self.controller start];
    [DKSparkleUpdater.sharedUpdater startUpdaterIfNeeded];
    [NSDistributedNotificationCenter.defaultCenter addObserver:self
                                                      selector:@selector(handleAutomationOpenURLNotification:)
                                                          name:kDKAutomationOpenURLNotification
                                                        object:nil];
    if (cliURLs.count > 0) {
        [self.pendingOpenURLs addObjectsFromArray:cliURLs];
    }
    if (self.pendingOpenURLs.count > 0) {
        NSArray<NSURL *> *queued = [self.pendingOpenURLs copy];
        [self.pendingOpenURLs removeAllObjects];
        for (NSURL *u in queued) {
            [self.controller handleCoveURL:u];
        }
    }

    if ([args containsObject:@"--preview-messages"]) {
        self.preferences.showMessagesPill = YES;
        [self.controller.messagesMonitor injectTestThreads:[DKMessagesMonitor samplePreviewThreads]];
    }
    if ([args containsObject:@"--preview-miniplayer"]) {
        self.preferences.showMiniPlayer = YES;
        DKNowPlayingSnapshot *snap = [[DKNowPlayingSnapshot alloc] init];
        snap.title = @"Midnight Liquid Glass";
        snap.artist = @"Cove Orchestra";
        snap.album = @"macOS 27";
        snap.playing = YES;
        snap.playbackRate = 1.0;
        snap.duration = 214.0;
        snap.elapsedTime = 64.0;
        snap.refreshedAt = CFAbsoluteTimeGetCurrent();
        snap.artworkImage = [NSWorkspace.sharedWorkspace iconForFile:@"/System/Applications/Music.app"];
        [self.controller.nowPlayingMonitor injectTestSnapshot:snap direction:1];
    }
    if ([args containsObject:@"--preview-window-strip"]) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(350 * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
            DKTile *target = nil;
            for (DKTile *t in weakSelf.model.allTiles) {
                if (t.kind == DKTileKindApplication && t.running && t.processPID > 0) {
                    NSArray<DKPreviewWindowInfo *> *wins = [DKWindowPreviewController enumerateWindowsForPID:t.processPID
                                                                                                     appName:t.label ?: @""
                                                                                                     appIcon:t.icon
                                                                                             minimizeManager:weakSelf.controller.windowMinimizeManager];
                    if (wins.count > 0) {
                        target = t;
                        break;
                    }
                }
            }
            if (target) {
                [weakSelf.controller presentHoverWindowPreviewForTile:target];
            }
        });
    }
    if ([args containsObject:@"--preview-drop-shelf"]) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(350 * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
            NSString *dl = [NSHomeDirectory() stringByAppendingPathComponent:@"Downloads"];
            NSArray<NSURL *> *files = [DKActions sortedContentsOfFolderAtPath:dl sortBy:DKStackSortByDateAdded];
            if (files.count > 0) {
                NSUInteger n = MIN((NSUInteger)3, files.count);
                [weakSelf.controller.dropShelfController addFileURLs:[files subarrayWithRange:NSMakeRange(0, n)]];
            } else {
                [weakSelf.controller.dropShelfController presentEmptyDropZone];
            }
        });
    }
    if ([args containsObject:@"--preview-downloads-fan"] || [args containsObject:@"--preview-downloads-grid"]) {
        BOOL forceGrid = [args containsObject:@"--preview-downloads-grid"];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(350 * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
            DKTile *folder = nil;
            for (DKTile *t in weakSelf.model.allTiles) {
                if (t.kind == DKTileKindFolder && t.path.length > 0) {
                    folder = t;
                    break;
                }
            }
            if (!folder) {
                DKTileRecord *tmpRec = [[DKTileRecord alloc] init];
                tmpRec.kind = DKTileKindFolder;
                tmpRec.path = [NSHomeDirectory() stringByAppendingPathComponent:@"Downloads"];
                tmpRec.label = @"Downloads";
                tmpRec.sortBy = DKStackSortByDateAdded;
                folder = [DKTile tileFromRecord:tmpRec];
            }
            if (folder) {
                folder.showAs = forceGrid ? DKStackShowAsGrid : DKStackShowAsFan;
                NSScreen *sc = NSScreen.mainScreen ?: NSScreen.screens.firstObject;
                NSRect wf = weakSelf.controller.dockWindow.frame;
                NSRect sr = NSIsEmptyRect(folder.currentFrame)
                    ? NSMakeRect(NSMaxX(sc.visibleFrame) - 140.0, sc.visibleFrame.origin.y + 12.0, 56.0, 56.0)
                    : NSOffsetRect(folder.currentFrame, wf.origin.x, wf.origin.y);
                [weakSelf.controller.stackController openStackForTile:folder
                                                     anchorScreenRect:sr
                                                          orientation:weakSelf.preferences.orientation
                                                               screen:sc
                                                        pinnedByClick:YES];
            }
        });
    }

    if ([args containsObject:@"--preview-app-group-grid"] || [args containsObject:@"--preview-app-group-arc"]) {
        BOOL useArc = [args containsObject:@"--preview-app-group-arc"];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(420 * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
            DKTile *grp = weakSelf.model.appGroupTiles.firstObject;
            NSRect sr = NSZeroRect;
            NSScreen *sc = NSScreen.mainScreen ?: NSScreen.screens.firstObject;
            if (!grp) {
                // Build a non-persisted preview group from real installed macOS apps
                NSArray<NSString *> *paths = useArc
                    ? @[@"/System/Applications/Notes.app",
                        @"/System/Applications/TextEdit.app",
                        @"/System/Applications/Reminders.app",
                        @"/System/Applications/Calendar.app",
                        @"/System/Applications/Mail.app"]
                    : @[@"/System/Applications/Calendar.app",
                        @"/System/Applications/Notes.app",
                        @"/System/Applications/Reminders.app",
                        @"/System/Applications/Mail.app",
                        @"/System/Applications/TextEdit.app",
                        @"/System/Applications/Photos.app",
                        @"/System/Applications/Music.app",
                        @"/System/Applications/Maps.app",
                        @"/System/Applications/Calculator.app"];
                NSMutableArray<DKTileRecord *> *recs = [NSMutableArray array];
                for (NSString *p in paths) {
                    if ([NSFileManager.defaultManager fileExistsAtPath:p]) {
                        DKTileRecord *r = [[DKTileRecord alloc] init];
                        r.kind = DKTileKindApplication;
                        r.path = p;
                        NSBundle *b = [NSBundle bundleWithPath:p];
                        r.bundleIdentifier = b.bundleIdentifier ?: @"";
                        r.label = [[p lastPathComponent] stringByDeletingPathExtension];
                        [recs addObject:r];
                    }
                }
                DKTileRecord *gRec = [[DKTileRecord alloc] init];
                gRec.kind = DKTileKindAppGroup;
                gRec.label = useArc ? @"Productivity" : @"Essentials";
                gRec.groupItems = recs;
                gRec.groupStyle = useArc ? DKAppGroupOpenStyleRadialArc : DKAppGroupOpenStyleGlassGrid;
                grp = [DKTile tileFromRecord:gRec];
                [grp refreshIconForDarkAppearance:weakSelf.model.darkAppearance trashFull:NO];
                // Anchor directly over the 3rd pinned Dock tile so the screenshot shows the Dock seamlessly below
                NSArray<DKTile *> *all = weakSelf.model.allTiles;
                DKTile *anchorTile = (all.count > 4) ? all[all.count / 2] : all.firstObject;
                NSRect wf = weakSelf.controller.dockWindow.frame;
                sr = anchorTile ? NSOffsetRect(anchorTile.currentFrame, wf.origin.x, wf.origin.y)
                                : NSMakeRect(NSMidX(sc.visibleFrame) - 28.0, sc.visibleFrame.origin.y + 12.0, 56.0, 56.0);
            } else {
                NSRect wf = weakSelf.controller.dockWindow.frame;
                sr = NSOffsetRect(grp.currentFrame, wf.origin.x, wf.origin.y);
            }
            if (grp && sc) {
                [weakSelf.controller.appGroupController openGroupTile:grp
                                                     anchorScreenRect:sr
                                                          orientation:weakSelf.preferences.orientation
                                                               screen:sc
                                                         defaultStyle:useArc ? DKAppGroupOpenStyleRadialArc : DKAppGroupOpenStyleGlassGrid];
                if ([args containsObject:@"--preview-app-group-page2"] && weakSelf.controller.appGroupController.totalPages > 1) {
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(260 * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
                        [weakSelf.controller.appGroupController goToPage:1 animated:YES];
                    });
                }
            }
        });
    }

    if ([args containsObject:@"--preview-bezel-volume"]) {
        self.preferences.showBezelHUD = YES;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(280 * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
            weakSelf.controller.bezelHUDDismissDelay = 30.0;
            [weakSelf.controller previewBezelHUDKind:DKSystemHUDKindVolume value:0.85f muted:NO direction:1];
        });
    }
    if ([args containsObject:@"--preview-bezel-brightness"]) {
        self.preferences.showBezelHUD = YES;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(280 * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
            weakSelf.controller.bezelHUDDismissDelay = 30.0;
            [weakSelf.controller previewBezelHUDKind:DKSystemHUDKindBrightness value:0.35f muted:NO direction:1];
        });
    }
    if ([args containsObject:@"--preview-bezel-brightness-low"]) {
        self.preferences.showBezelHUD = YES;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(280 * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
            weakSelf.controller.bezelHUDDismissDelay = 30.0;
            [weakSelf.controller previewBezelHUDKind:DKSystemHUDKindBrightness value:0.12f muted:NO direction:-1];
        });
    }
    if ([args containsObject:@"--preview-bezel-brightness-high"]) {
        self.preferences.showBezelHUD = YES;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(280 * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
            weakSelf.controller.bezelHUDDismissDelay = 30.0;
            [weakSelf.controller previewBezelHUDKind:DKSystemHUDKindBrightness value:0.95f muted:NO direction:1];
        });
    }
    if ([args containsObject:@"--preview-bezel-input"]) {
        self.preferences.showBezelHUD = YES;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(280 * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
            DKSystemHUDEvent *ev = [[DKSystemHUDEvent alloc] init];
            ev.kind = DKSystemHUDKindInputSource;
            ev.titleText = @"Vietnamese Telex";
            ev.subtitleBadge = @"VI";
            ev.hasNumericValue = NO;
            ev.displayDuration = 30.0;
            [weakSelf.controller.systemHUDMonitor injectTestSystemEvent:ev];
        });
    }
    if ([args containsObject:@"--preview-bezel-mic"]) {
        self.preferences.showBezelHUD = YES;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(280 * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
            DKSystemHUDEvent *ev = [[DKSystemHUDEvent alloc] init];
            ev.kind = DKSystemHUDKindMicActivity;
            ev.titleText = @"Mic Active";
            ev.subtitleBadge = @"Mute";
            ev.activeFlag = YES;
            ev.muted = NO;
            ev.hasNumericValue = NO;
            ev.persistent = YES;
            [weakSelf.controller.systemHUDMonitor injectTestSystemEvent:ev];
        });
    }
    if ([args containsObject:@"--preview-bezel-download"]) {
        self.preferences.showBezelHUD = YES;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(280 * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
            DKSystemHUDEvent *ev = [[DKSystemHUDEvent alloc] init];
            ev.kind = DKSystemHUDKindDownloadActivity;
            ev.titleText = @"Cove-1.6.dmg";
            ev.value = 0.68f;
            ev.hasNumericValue = YES;
            ev.activeFlag = NO;
            ev.persistent = YES;
            [weakSelf.controller.systemHUDMonitor injectTestSystemEvent:ev];
        });
    }
    if ([args containsObject:@"--preview-bezel-download-done"]) {
        self.preferences.showBezelHUD = YES;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(280 * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
            DKSystemHUDEvent *ev = [[DKSystemHUDEvent alloc] init];
            ev.kind = DKSystemHUDKindDownloadActivity;
            ev.titleText = @"Cove-1.6.dmg";
            ev.subtitleBadge = @"Drop Shelf";
            ev.activeFlag = YES;
            ev.hasNumericValue = NO;
            ev.persistent = NO;
            ev.displayDuration = 30.0;
            ev.actionFileURL = [NSURL fileURLWithPath:@"/System/Applications/Calculator.app"];
            [weakSelf.controller.systemHUDMonitor injectTestSystemEvent:ev];
        });
    }

    if ([args containsObject:@"--open-zapps"]) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(300 * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
            [weakSelf.controller.zappsController showWithInitialQuery:nil];
        });
    }

    if ([args containsObject:@"--measure-dock"]) {
        dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf measureDockPerformance:nil]; });
    } else if ([args containsObject:@"--open-settings"]) {
        [self showSettingsWindow];
        for (NSString *a in args) {
            if ([a hasPrefix:@"--settings-tab="]) {
                NSInteger idx = [[a substringFromIndex:@"--settings-tab=".length] integerValue];
                [CoveSettingsBridge.shared selectTabIndex:idx];
            }
        }
    } else if ([args containsObject:@"--open-onboarding"] ||
               (!self.preferences.hasCompletedOnboarding && ![args containsObject:@"--skip-onboarding"])) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(240 * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
            [weakSelf showOnboardingWindow];
            for (NSString *a in args) {
                if ([a hasPrefix:@"--onboarding-step="]) {
                    NSInteger idx = [[a substringFromIndex:@"--onboarding-step=".length] integerValue];
                    [CoveOnboardingBridge.shared jumpToStepForTesting:idx];
                }
            }
        });
    }
}

- (void)applicationWillTerminate:(NSNotification *)notification {
    (void)notification;
    [NSDistributedNotificationCenter.defaultCenter removeObserver:self];
    [self.controller stop];
    [DKSystemHUDMonitor restoreSystemOSDOnTermination];
}

@end

int main(int argc, const char * argv[]) {
    @autoreleasepool {
        NSMutableArray<NSString *> *rawArgs = [NSMutableArray arrayWithCapacity:(NSUInteger)MAX(0, argc)];
        for (int i = 0; i < argc; ++i) {
            if (argv[i]) [rawArgs addObject:[NSString stringWithUTF8String:argv[i]]];
        }
        NSArray<NSURL *> *cliURLs = DKAutomationURLsFromArguments(rawArgs);
        if (cliURLs.count > 0) {
            NSString *bid = NSBundle.mainBundle.bundleIdentifier ?: @"com.william.cove";
            NSArray<NSRunningApplication *> *others = [NSRunningApplication runningApplicationsWithBundleIdentifier:bid];
            pid_t me = NSProcessInfo.processInfo.processIdentifier;
            BOOL hasRunning = NO;
            for (NSRunningApplication *a in others) {
                if (a.processIdentifier != me) {
                    hasRunning = YES;
                    break;
                }
            }
            if (hasRunning) {
                BOOL forwarded = NO;
                for (NSURL *u in cliURLs) {
                    if ([DKCoveURLCommand parseURL:u] != nil) {
                        [NSDistributedNotificationCenter.defaultCenter postNotificationName:kDKAutomationOpenURLNotification
                                                                                     object:nil
                                                                                   userInfo:@{ @"url": u.absoluteString }
                                                                         deliverImmediately:YES];
                        forwarded = YES;
                    }
                }
                return forwarded ? 0 : 1;
            }
        }
        NSApplication *app = [NSApplication sharedApplication];
        app.activationPolicy = NSApplicationActivationPolicyAccessory;
        DKAppDelegate *delegate = [[DKAppDelegate alloc] init];
        app.delegate = delegate;
        [app run];
    }
    return 0;
}
