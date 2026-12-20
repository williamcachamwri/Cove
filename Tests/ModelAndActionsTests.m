#import <AppKit/AppKit.h>
#import <assert.h>
#import <stdio.h>
#import "DKPreferences.h"
#import "DKDockModel.h"
#import "DKAppMenuProvider.h"
#import "DKActions.h"

@interface DKTestActionsDelegate : NSObject <DKActionsDelegate>
@property (nonatomic, assign) BOOL restoredCalled;
@property (nonatomic, assign) CGWindowID restoredWID;
@property (nonatomic, assign) pid_t restoredPID;
@end

@implementation DKTestActionsDelegate
- (NSArray<NSDictionary *> *)actions:(DKActions *)actions minimizedWindowSummariesForPID:(pid_t)pid {
    (void)actions; (void)pid;
    return @[@{ @"title": @"Mock Minimized Doc", @"wid": @(987654), @"minimized": @YES }];
}
- (BOOL)actions:(DKActions *)actions didRequestRestoreWindowID:(CGWindowID)windowID forPID:(pid_t)pid {
    (void)actions;
    self.restoredCalled = YES;
    self.restoredWID = windowID;
    self.restoredPID = pid;
    return YES;
}
- (void)actions:(DKActions *)actions didRequestBounceForTile:(DKTile *)tile { (void)actions; (void)tile; }
- (void)actions:(DKActions *)actions didRequestStopBounceForTile:(DKTile *)tile { (void)actions; (void)tile; }
- (void)actions:(DKActions *)actions didRequestShowFolderStack:(DKTile *)tile { (void)actions; (void)tile; }
- (void)actions:(DKActions *)actions didRequestShowAppGroup:(DKTile *)tile { (void)actions; (void)tile; }
- (void)actions:(DKActions *)actions didRequestMinimizeWindowForTile:(DKTile *)tile { (void)actions; (void)tile; }
- (BOOL)actions:(DKActions *)actions didRequestRestoreMinimizedWindowForTile:(DKTile *)tile modifierFlags:(NSEventModifierFlags)flags { (void)actions; (void)tile; (void)flags; return NO; }
- (BOOL)actions:(DKActions *)actions didRequestRestoreHiddenAppForTile:(DKTile *)tile modifierFlags:(NSEventModifierFlags)flags { (void)actions; (void)tile; (void)flags; return NO; }
- (void)actionsDidChangeDockPreferences:(DKActions *)actions { (void)actions; }
- (void)actionsDidRequestOpenSettings:(DKActions *)actions { (void)actions; }
- (void)actionsDidRequestOpenAppGroupsSettings:(DKActions *)actions { (void)actions; }
@end

static void testPreferencesAndModel(NSString *tempDir) {
    assert([DKPreferencesDomain isEqualToString:@"com.william.cove"]);
    NSString *suite = [NSString stringWithFormat:@"com.william.cove.test.%@", NSUUID.UUID.UUIDString];
    [NSUserDefaults.standardUserDefaults removePersistentDomainForName:suite];

    DKPreferences *prefs = [[DKPreferences alloc] initWithDomain:suite];
    prefs.orientation = DKOrientationBottom;
    prefs.tileSize = 52.0f;
    prefs.largeSize = 92.0f;
    prefs.magnification = YES;
    assert(prefs.hideInFullscreen == YES);
    prefs.hideInFullscreen = NO;
    assert([DKPreferences.launchAgentPlistPath hasSuffix:@"/Library/LaunchAgents/com.william.cove.plist"]);

    DKTileRecord *a1 = [[DKTileRecord alloc] init];
    a1.kind = DKTileKindApplication;
    a1.path = @"/System/Applications/Notes.app";
    a1.bundleIdentifier = @"com.apple.Notes";
    a1.label = @"Notes";

    DKTileRecord *a2 = [[DKTileRecord alloc] init];
    a2.kind = DKTileKindApplication;
    a2.path = @"/System/Applications/Calendar.app";
    a2.bundleIdentifier = @"com.apple.iCal";
    a2.label = @"Calendar";

    DKTileRecord *f1 = [[DKTileRecord alloc] init];
    f1.kind = DKTileKindFolder;
    f1.path = tempDir;
    f1.label = @"TempFolder";
    f1.showAs = DKStackShowAsFan;
    f1.displayAs = DKStackDisplayAsStack;
    f1.sortBy = DKStackSortByName;

    prefs.persistentApps = @[a1, a2];
    prefs.persistentOthers = @[f1];
    [prefs save];

    // Reload in fresh DKPreferences instance
    DKPreferences *reloaded = [[DKPreferences alloc] initWithDomain:suite];
    [reloaded load];
    assert(reloaded.persistentApps.count == 2);
    assert(reloaded.persistentOthers.count == 1);
    assert(fabsf(reloaded.tileSize - 52.0f) < 0.01f);
    assert(reloaded.hideInFullscreen == NO);

    // Model invariants: Finder first, main separator 0.45x, Trash last
    DKTrashMonitor *tm = [[DKTrashMonitor alloc] initWithTrashPath:tempDir readSystemDockFlag:NO];
    DKDockModel *model = [[DKDockModel alloc] initWithPreferences:reloaded trashMonitor:tm observeSystem:NO];
    NSArray<DKTile *> *tiles = model.allTiles;
    assert(tiles.count == 6); // Finder, Notes, Calendar, Separator, TempFolder, Trash
    assert(tiles.firstObject.isFinder);
    assert(tiles.lastObject.kind == DKTileKindTrash);
    assert(tiles[3].kind == DKTileKindSeparator);
    assert(fabsf(tiles[3].scaleAnim.now - DK_SEPARATOR_SCALE) < 1e-4f);

    // Reorder Calendar before Notes
    DKTile *cal = tiles[2];
    assert([model moveTile:cal toOverallIndex:1]);
    assert([model.allTiles[1].bundleIdentifier isEqualToString:@"com.apple.iCal"]);

    // Add spacer & remove it
    DKTile *sp = [model addSpacerSmall:YES inOthersSection:NO];
    assert(sp.kind == DKTileKindSpacer);
    assert(fabsf(sp.scaleAnim.now - 0.5f) < 1e-4f);
    assert([model removeTile:sp]);
    assert(model.allTiles.count == 6);

    // Verify DockMenus.plist command tags and Option-key dynamic alternates
    DKActions *actions = [[DKActions alloc] initWithModel:model];
    NSMenu *dockMenu = [actions dockSettingsMenu];
    assert([dockMenu itemWithTag:DKMenuCommandTurnHidingOn] != nil);
    assert([dockMenu itemWithTag:DKMenuCommandTurnMagOff] != nil);
    assert([dockMenu itemWithTag:DKMenuCommandPositionOnScreen] != nil);
    assert([dockMenu itemWithTag:DKMenuCommandMinimizeUsing] != nil);

    // Execute menu toggles
    assert([actions executeCommand:DKMenuCommandPositionLeft forTile:nil]);
    assert(reloaded.orientation == DKOrientationLeft);
    assert([actions executeCommand:DKMenuCommandTurnHidingOn forTile:nil]);
    assert(reloaded.autohide == YES);
    assert([actions executeCommand:DKMenuCommandTurnMagOff forTile:nil]);
    assert(reloaded.magnification == NO);
    assert(reloaded.showMessagesPill == YES);
    assert([actions executeCommand:DKMenuCommandToggleMessagesPill forTile:nil]);
    assert(reloaded.showMessagesPill == NO);
    assert([actions executeCommand:DKMenuCommandToggleMessagesPill forTile:nil]);
    assert(reloaded.showMessagesPill == YES);

    // Folder context menu has all exact DockMenus.plist tags
    DKTile *folderTile = model.allTiles[4];
    NSMenu *fMenu = [actions contextMenuForTile:folderTile];
    assert([fMenu itemWithTag:DKMenuCommandSortName] != nil);
    assert([fMenu itemWithTag:DKMenuCommandDisplayAsFolder] != nil);
    assert([fMenu itemWithTag:DKMenuCommandShowAsGrid] != nil);
    assert([actions executeCommand:DKMenuCommandShowAsGrid forTile:folderTile]);
    assert(folderTile.showAs == DKStackShowAsGrid);

    // Running app context menu has Quit (1003) + Option-alternate Force Quit (1024)
    cal.running = YES;
    cal.notResponding = NO;
    NSMenu *appMenu = [actions contextMenuForTile:cal];
    NSMenuItem *quitIt = [appMenu itemWithTag:DKMenuCommandQuit];
    NSMenuItem *forceIt = [appMenu itemWithTag:DKMenuCommandForceQuitOrRelaunch];
    assert([appMenu itemWithTag:DKMenuCommandAppNotResponding] == nil);
    assert(quitIt != nil && !quitIt.isAlternate);
    assert(forceIt != nil && forceIt.isAlternate);

    // Unresponsive (Application Not Responding) app menu: disabled 2002 header + primary Force Quit (1024) replacing Quit
    cal.notResponding = YES;
    NSMenu *hungMenu = [actions contextMenuForTile:cal];
    NSMenuItem *nrIt = [hungMenu itemWithTag:DKMenuCommandAppNotResponding];
    NSMenuItem *hungForceIt = [hungMenu itemWithTag:DKMenuCommandForceQuitOrRelaunch];
    assert(nrIt != nil && !nrIt.enabled && hungMenu.itemArray.firstObject == nrIt);
    assert([hungMenu itemWithTag:DKMenuCommandQuit] == nil);
    assert(hungForceIt != nil && !hungForceIt.isAlternate);
    cal.notResponding = NO;

    // Unresponsive Finder menu promotes Relaunch to primary item with disabled Application Not Responding header
    model.finderTile.notResponding = YES;
    NSMenu *hungFinder = [actions contextMenuForTile:model.finderTile];
    NSMenuItem *fnr = [hungFinder itemWithTag:DKMenuCommandAppNotResponding];
    NSMenuItem *frel = [hungFinder itemWithTag:DKMenuCommandForceQuitOrRelaunch];
    assert(fnr != nil && !fnr.enabled);
    assert(frel != nil && !frel.isAlternate);
    model.finderTile.notResponding = NO;

    // Test App Groups: drag-merge app+app -> group, app+group -> append, 11 apps -> 2 pages (9+2),
    // style switch, rename, reorder, remove/pin-back, persistence round-trip, and ungroup
    assert(reloaded.festiveFinderIcon == YES);
    assert(reloaded.appGroupStyle == DKAppGroupOpenStyleGlassGrid);

    DKTile *notesTile = [model tileForBundleIdentifier:@"com.apple.Notes"];
    DKTile *calTile = [model tileForBundleIdentifier:@"com.apple.iCal"];
    assert(notesTile != nil && calTile != nil);
    DKTile *merged = [model mergeTile:notesTile intoTargetTile:calTile];
    assert(merged != nil && merged.kind == DKTileKindAppGroup);
    assert(merged.groupItems.count == 2);
    assert(model.appGroupTiles.count == 1);

    // Rename & override style to Radial Arc
    assert([model renameGroupTile:merged toName:@"Productivity"]);
    assert([merged.label isEqualToString:@"Productivity"]);
    assert([model setOpenStyle:DKAppGroupOpenStyleRadialArc forGroupTile:merged]);
    assert(merged.groupStyle == DKAppGroupOpenStyleRadialArc);

    // Add 9 more apps -> 11 total (2 iOS pages: 9 + 2) & verify reorder + persistence round-trip
    for (int i = 0; i < 9; ++i) {
        DKTileRecord *extra = [[DKTileRecord alloc] init];
        extra.kind = DKTileKindApplication;
        extra.path = [NSString stringWithFormat:@"/Applications/ExtraApp%d.app", i];
        extra.bundleIdentifier = [NSString stringWithFormat:@"com.example.extra.%d", i];
        extra.label = [NSString stringWithFormat:@"Extra %d", i];
        assert([model addAppRecord:extra toGroupTile:merged]);
    }
    assert(merged.groupItems.count == 11);
    assert([model moveAppInGroupTile:merged fromIndex:10 toIndex:0]);
    assert([merged.groupItems.firstObject.label isEqualToString:@"Extra 8"]);

    // Verify full persistence round-trip for App Groups + preferences
    DKPreferences *reloadedGroups = [[DKPreferences alloc] initWithDomain:suite];
    [reloadedGroups load];
    BOOL foundPersistedGroup = NO;
    for (DKTileRecord *r in reloadedGroups.persistentApps) {
        if (r.kind == DKTileKindAppGroup) {
            foundPersistedGroup = YES;
            assert([r.label isEqualToString:@"Productivity"]);
            assert(r.groupStyle == DKAppGroupOpenStyleRadialArc);
            assert(r.groupItems.count == 11);
        }
    }
    assert(foundPersistedGroup);

    // Verify group context menu commands
    NSMenu *gMenu = [actions contextMenuForTile:merged];
    assert([gMenu itemWithTag:DKMenuCommandOpenAppGroup] != nil);
    assert([gMenu itemWithTag:DKMenuCommandUngroupApps] != nil);
    assert([actions executeCommand:DKMenuCommandGroupStyleGlassGrid forTile:merged]);
    assert(merged.groupStyle == DKAppGroupOpenStyleGlassGrid);

    // Remove 1 app back to Dock, then ungroup the rest back to Dock
    assert([model removeAppAtIndex:0 fromGroupTile:merged pinBackToDock:YES]);
    assert(merged.groupItems.count == 10);
    assert([model ungroupTileToDock:merged]);
    assert(model.appGroupTiles.count == 0);

    // Test folder sorting on temp files
    [@"a" writeToFile:[tempDir stringByAppendingPathComponent:@"b.txt"] atomically:YES encoding:NSUTF8StringEncoding error:nil];
    [@"b" writeToFile:[tempDir stringByAppendingPathComponent:@"a.png"] atomically:YES encoding:NSUTF8StringEncoding error:nil];
    NSArray<NSURL *> *byName = [DKActions sortedContentsOfFolderAtPath:tempDir sortBy:DKStackSortByName];
    assert(byName.count == 2);
    assert([byName[0].lastPathComponent isEqualToString:@"a.png"]);
    assert([byName[1].lastPathComponent isEqualToString:@"b.txt"]);

    // Verify Dock.app Options -> Open at Login (1034) and minimized window menu restore
    DKTestActionsDelegate *actDel = [[DKTestActionsDelegate alloc] init];
    actions.delegate = actDel;
    DKTile *appTile = [[DKTile alloc] initWithKind:DKTileKindApplication];
    appTile.label = @"TestApp";
    appTile.bundleIdentifier = @"com.example.nonexistent.testapp";
    appTile.running = YES;
    appTile.processPID = 424242;
    NSMenu *loginMenu = [actions contextMenuForTile:appTile];
    NSMenuItem *loginOptItem = [loginMenu itemWithTag:DKMenuCommandOptions];
    assert(loginOptItem != nil && loginOptItem.submenu != nil);
    assert([loginOptItem.submenu itemWithTag:DKMenuCommandOpenAtLogin] != nil);
    NSMenuItem *minItem = nil;
    for (NSMenuItem *it in loginMenu.itemArray) {
        if ([it.title isEqualToString:@"◇ Mock Minimized Doc"]) {
            minItem = it;
            break;
        }
    }
    assert(minItem != nil);
    // Exact DockMenus.plist fidelity: non-standard Minimize item is omitted from app menus
    assert([loginMenu itemWithTag:DKMenuCommandMinimizeWindow] == nil);
    #pragma clang diagnostic push
    #pragma clang diagnostic ignored "-Warc-performSelector-leaks"
    [minItem.target performSelector:minItem.action withObject:minItem];
    #pragma clang diagnostic pop
    assert(actDel.restoredCalled == YES);
    assert(actDel.restoredWID == 987654);
    assert(actDel.restoredPID == 424242);
    actions.delegate = nil;

    // Verify Finder menu includes Finder Options submenu + Tier 1 Finder actions + no Minimize item
    NSMenu *finderMenu = [actions contextMenuForTile:model.finderTile];
    assert([finderMenu itemWithTag:DKMenuCommandOptions] != nil);
    assert([finderMenu itemWithTag:DKMenuCommandShowAllWindows] != nil);
    assert([finderMenu itemWithTag:DKMenuCommandHide] != nil);
    assert([finderMenu itemWithTag:DKMenuCommandMinimizeWindow] == nil);
    assert(finderMenu.numberOfItems >= 8);

    // Block 1: Hybrid Per-App Custom Menu Engine parsers (Finder FXRecentFolders, Chromium Profiles, VS Code Workspaces, Standard Title Filter)
    NSString *rfDirB = [tempDir stringByAppendingPathComponent:@"zFolder"];
    NSString *rfDirA = [tempDir stringByAppendingPathComponent:@"aFolder"];
    [NSFileManager.defaultManager createDirectoryAtPath:rfDirB withIntermediateDirectories:YES attributes:nil error:nil];
    [NSFileManager.defaultManager createDirectoryAtPath:rfDirA withIntermediateDirectories:YES attributes:nil error:nil];
    NSData *bmA = [[NSURL fileURLWithPath:rfDirA] bookmarkDataWithOptions:0 includingResourceValuesForKeys:nil relativeToURL:nil error:nil];
    NSData *bmB = [[NSURL fileURLWithPath:rfDirB] bookmarkDataWithOptions:0 includingResourceValuesForKeys:nil relativeToURL:nil error:nil];
    NSString *mockFinderPlist = [tempDir stringByAppendingPathComponent:@"mock_finder.plist"];
    NSDictionary *finderPlistDict = @{
        @"FXRecentFolders": @[
            @{ @"name": @"zFolder", @"file-bookmark": bmB ?: [NSData data] },
            @{ @"name": @"aFolder", @"file-bookmark": bmA ?: [NSData data] },
            @{ @"name": @"GhostMissing", @"path": [tempDir stringByAppendingPathComponent:@"does_not_exist_999"] },
        ],
    };
    [finderPlistDict writeToFile:mockFinderPlist atomically:YES];
    NSArray<NSDictionary<NSString *, id> *> *parsedRF = [DKAppMenuProvider finderRecentFoldersFromPlistPath:mockFinderPlist maxCount:10];
    assert(parsedRF.count == 2);
    assert([parsedRF[0][@"name"] isEqualToString:@"aFolder"]);
    assert([parsedRF[1][@"name"] isEqualToString:@"zFolder"]);

    NSString *mockLocalState = [tempDir stringByAppendingPathComponent:@"Local State"];
    NSString *lsJSON = @"{\"profile\":{\"info_cache\":{\"Profile 1\":{\"name\":\"Work\"},\"Default\":{\"name\":\"Personal\"}}}}";
    [lsJSON writeToFile:mockLocalState atomically:YES encoding:NSUTF8StringEncoding error:nil];
    NSArray<NSDictionary<NSString *, NSString *> *> *profiles = [DKAppMenuProvider chromiumProfilesFromLocalStatePath:mockLocalState maxCount:6];
    assert(profiles.count == 2);
    assert([profiles[0][@"name"] isEqualToString:@"Personal"]);
    assert([profiles[1][@"name"] isEqualToString:@"Work"]);

    NSString *mockStorage = [tempDir stringByAppendingPathComponent:@"storage.json"];
    NSString *stJSON = [NSString stringWithFormat:@"{\"openedPathsList\":{\"entries\":[{\"folderUri\":\"%@\"}]}}",
                        [NSURL fileURLWithPath:rfDirA].absoluteString];
    [stJSON writeToFile:mockStorage atomically:YES encoding:NSUTF8StringEncoding error:nil];
    NSArray<NSURL *> *wsList = [DKAppMenuProvider vscodeRecentWorkspacesFromStoragePath:mockStorage maxCount:6];
    assert(wsList.count == 1);
    assert([wsList[0].lastPathComponent isEqualToString:@"aFolder"]);

    assert([DKAppMenuProvider isStandardDockSystemMenuTitle:@"Options"] == YES);
    assert([DKAppMenuProvider isStandardDockSystemMenuTitle:@"Tùy chọn"] == YES);
    assert([DKAppMenuProvider isStandardDockSystemMenuTitle:@"New Incognito Window"] == NO);

    // Block 2: Exact 1:1 Unpinned App Launch (350ms 0.1->1.0 grow/fade), In-Place Recent <-> Running, 500ms Death Collapse, Multi-Instance & showRecentCount
    reloaded.showRecents = YES;
    reloaded.showRecentCount = 2;
    reloaded.launchAnimation = YES;
    double t0 = 10000.0;
    DKTile *u1 = [model simulateUnpinnedAppWillLaunchWithBundleID:@"com.test.unpinned1"
                                                             path:rfDirA
                                                            label:@"Unpinned1"
                                                              pid:70001
                                                             atMs:t0];
    assert(u1 != nil);
    assert(u1.launching == YES);
    assert(u1.running == NO); // indicator withheld until AppLaunchComplete
    assert(fabsf(u1.scaleAnim.to - 1.0f) < 1e-4f);
    assert(fabsf(u1.blendAnim.to - 1.0f) < 1e-4f);
    if (!NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) {
        assert(fabsf(u1.scaleAnim.from - DK_APP_LAUNCH_START_SCALE) < 1e-4f);
        assert(fabs(u1.scaleAnim.durationMs - DK_APP_LAUNCH_ANIM_MS) < 1e-3);
        assert(fabsf(u1.blendAnim.from - 0.0f) < 1e-4f);
    }
    assert(model.recentSeparatorTile != nil);

    // Complete launch -> indicator turns ON
    [model simulateUnpinnedAppDidLaunchWithPID:70001 bundleID:@"com.test.unpinned1"];
    assert(u1.running == YES);
    assert(u1.launching == NO);

    // Multi-instance: second PID with same bundleID gets its own live tile
    DKTile *u1Second = [model simulateUnpinnedAppWillLaunchWithBundleID:@"com.test.unpinned1"
                                                                   path:rfDirA
                                                                  label:@"Unpinned1"
                                                                    pid:70002
                                                                   atMs:t0 + 50.0];
    assert(u1Second != nil && u1Second != u1);
    [model simulateUnpinnedAppDidLaunchWithPID:70002 bundleID:@"com.test.unpinned1"];
    // Terminate 2nd instance -> collapses in 500ms while 1st stays running
    [model simulateUnpinnedAppDidTerminateWithPID:70002 bundleID:@"com.test.unpinned1" atMs:t0 + 100.0];
    assert(u1Second.exiting == YES);
    assert(fabsf(u1Second.scaleAnim.to - 0.0f) < 1e-4f);
    assert([model hasExitingTiles] == YES);
    assert([model pruneCompletedExitingTilesAtMs:t0 + 700.0] == YES);
    assert([model indexOfTile:u1Second] == NSNotFound);

    // Terminate last running instance with showRecents=YES -> in-place convert to RecentApp (exact same tile object!)
    [model simulateUnpinnedAppDidTerminateWithPID:70001 bundleID:@"com.test.unpinned1" atMs:t0 + 800.0];
    assert(u1.kind == DKTileKindRecentApp);
    assert(u1.running == NO);
    assert([model indexOfTile:u1] != NSNotFound);

    // Re-launch from Recent -> promotes exact same tile object back in-place!
    DKTile *u1Re = [model simulateUnpinnedAppWillLaunchWithBundleID:@"com.test.unpinned1"
                                                               path:rfDirA
                                                              label:@"Unpinned1"
                                                                pid:70003
                                                               atMs:t0 + 900.0];
    assert(u1Re == u1);
    assert(u1.kind == DKTileKindApplication);
    [model simulateUnpinnedAppDidLaunchWithPID:70003 bundleID:@"com.test.unpinned1"];
    [model simulateUnpinnedAppDidTerminateWithPID:70003 bundleID:@"com.test.unpinned1" atMs:t0 + 1000.0];

    // Exceed showRecentCount=2 -> oldest recent (u1) evicts via 500ms death collapse!
    DKTile *u2 = [model simulateUnpinnedAppWillLaunchWithBundleID:@"com.test.unpinned2" path:rfDirB label:@"U2" pid:70004 atMs:t0 + 1100.0];
    [model simulateUnpinnedAppDidLaunchWithPID:70004 bundleID:@"com.test.unpinned2"];
    [model simulateUnpinnedAppDidTerminateWithPID:70004 bundleID:@"com.test.unpinned2" atMs:t0 + 1200.0];
    DKTile *u3 = [model simulateUnpinnedAppWillLaunchWithBundleID:@"com.test.unpinned3" path:tempDir label:@"U3" pid:70005 atMs:t0 + 1300.0];
    [model simulateUnpinnedAppDidLaunchWithPID:70005 bundleID:@"com.test.unpinned3"];
    [model simulateUnpinnedAppDidTerminateWithPID:70005 bundleID:@"com.test.unpinned3" atMs:t0 + 1400.0];
    (void)u2; (void)u3;
    assert(u1.exiting == YES);
    assert([model pruneCompletedExitingTilesAtMs:t0 + 2000.0] == YES);
    assert([model indexOfTile:u1] == NSNotFound);

    // With showRecents = NO, terminating last unpinned app collapses both tile & recentSeparator over 500ms
    reloaded.showRecents = NO;
    DKTile *u4 = [model simulateUnpinnedAppWillLaunchWithBundleID:@"com.test.unpinned4" path:rfDirA label:@"U4" pid:70006 atMs:t0 + 2100.0];
    [model simulateUnpinnedAppDidLaunchWithPID:70006 bundleID:@"com.test.unpinned4"];
    [model simulateUnpinnedAppDidTerminateWithPID:70006 bundleID:@"com.test.unpinned4" atMs:t0 + 2200.0];
    assert(u4.exiting == YES);
    assert(model.recentSeparatorTile != nil && model.recentSeparatorTile.exiting == YES);
    assert([model pruneCompletedExitingTilesAtMs:t0 + 2800.0] == YES);
    assert([model indexOfTile:u4] == NSNotFound);
    assert(model.recentSeparatorTile == nil);
    reloaded.showRecents = YES;

    // Block 3: Web URL pinning (DKTileKindURL) & .app-onto-.app pin protection
    NSURL *webURL = [NSURL URLWithString:@"https://apple.com"];
    DKTile *urlTile = [model addWebURL:webURL title:@"Apple" atOverallIndex:model.allTiles.count];
    assert(urlTile != nil && urlTile.kind == DKTileKindURL);
    assert([urlTile.label isEqualToString:@"Apple"]);
    assert([model addWebURL:[NSURL URLWithString:@"ftp://example.com"] title:@"Bad" atOverallIndex:0] == nil);
    assert([DKActions applicationAtURL:[NSURL fileURLWithPath:@"/System/Applications/TextEdit.app"]
                       canOpenFileURLs:@[[NSURL fileURLWithPath:@"/System/Applications/Calculator.app"]]] == NO);

    // Block 4: Live Clock icon & Broken (?) tile detection + automatic recovery
    NSImage *clockImg = [DKTrashMonitor clockIconForDate:NSDate.date size:256.0 darkAppearance:YES];
    assert(clockImg != nil && clockImg.size.width >= 256.0 && clockImg.size.height >= 256.0);
    DKTile *clockTile = [[DKTile alloc] initWithKind:DKTileKindApplication];
    clockTile.bundleIdentifier = @"com.apple.clock";
    clockTile.path = @"/System/Applications/Clock.app";
    [clockTile refreshIconForDarkAppearance:YES trashFull:NO];
    assert(clockTile.icon != nil && clockTile.broken == NO);

    NSString *ephemeralPath = [tempDir stringByAppendingPathComponent:@"ephemeral_target.txt"];
    [@"ok" writeToFile:ephemeralPath atomically:YES encoding:NSUTF8StringEncoding error:nil];
    DKTile *docTile = [model addFileURL:[NSURL fileURLWithPath:ephemeralPath] atOverallIndex:model.allTiles.count];
    assert(docTile != nil && docTile.broken == NO);
    [NSFileManager.defaultManager removeItemAtPath:ephemeralPath error:nil];
    [model checkBrokenPinnedTiles];
    assert(docTile.broken == YES);
    [@"back" writeToFile:ephemeralPath atomically:YES encoding:NSUTF8StringEncoding error:nil];
    [model checkBrokenPinnedTiles];
    assert(docTile.broken == NO);

    // Verify removable volume guard rejects root, system volumes, and ordinary temp dirs
    assert([DKActions isRemovableVolumeURL:[NSURL fileURLWithPath:@"/"]] == NO);
    assert([DKActions isRemovableVolumeURL:[NSURL fileURLWithPath:@"/System/Volumes/Data"]] == NO);
    assert([DKActions isRemovableVolumeURL:[NSURL fileURLWithPath:tempDir]] == NO);

    [NSUserDefaults.standardUserDefaults removePersistentDomainForName:suite];
    printf("ModelAndActionsTests: ALL PASSED\n");
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        NSString *dir = (argc > 1)
            ? [NSString stringWithUTF8String:argv[1]]
            : [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
        [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
        testPreferencesAndModel(dir);
    }
    return 0;
}
