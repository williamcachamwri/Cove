#import <AppKit/AppKit.h>
#import <assert.h>
#import <stdio.h>
#import <sys/stat.h>
#import "DKPreferences.h"
#import "DKIconAppearanceMonitor.h"
#import "DKTrashMonitor.h"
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
    assert(prefs.dockFinish == DKDockFinishGlass);
    prefs.dockFinish = DKDockFinishBloom;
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
    assert(reloaded.dockFinish == DKDockFinishBloom);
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
    assert([actions executeCommand:DKMenuCommandSortDateModified forTile:folderTile]);
    assert([actions executeCommand:DKMenuCommandDisplayAsFolder forTile:folderTile]);
    assert([actions executeCommand:DKMenuCommandShowAsGrid forTile:folderTile]);

    void (^assertFolderPreferencesAndIcons)(DKDockModel *) = ^(DKDockModel *checked) {
        DKTile *folder = nil;
        for (DKTile *t in checked.allTiles) {
            if (t.kind == DKTileKindApplication || t.kind == DKTileKindFolder) {
                assert(t.layer.imageLayer.contents != nil);
            }
            if (t.kind == DKTileKindFolder && [t.path isEqualToString:tempDir]) folder = t;
        }
        assert(folder != nil);
        assert(folder.sortBy == DKStackSortByDateModified);
        assert(folder.displayAs == DKStackDisplayAsFolder);
        assert(folder.showAs == DKStackShowAsGrid);
    };
    assertFolderPreferencesAndIcons(model);
    [model rebuildFromPreferences];
    assertFolderPreferencesAndIcons(model);
    cal = model.allTiles[1];
    assert([cal.bundleIdentifier isEqualToString:@"com.apple.iCal"]);

    DKPreferences *restoredFolderPrefs = [[DKPreferences alloc] initWithDomain:suite];
    [restoredFolderPrefs load];
    DKDockModel *restoredFolderModel = [[DKDockModel alloc] initWithPreferences:restoredFolderPrefs
                                                                 trashMonitor:tm observeSystem:NO];
    assertFolderPreferencesAndIcons(restoredFolderModel);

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

    // Block 5: App Group removal (must NOT resurface into runningUnpinnedTiles), cross-page move,
    // exact-slot drag-out to Dock, group-to-group transfer, and Option-drag ungroup.
    DKTileRecord *ga1 = [[DKTileRecord alloc] init];
    ga1.kind = DKTileKindApplication; ga1.bundleIdentifier = @"com.test.grp.a1"; ga1.path = @"/Applications/MockGrpA1.app"; ga1.label = @"Calc"; ga1.pinned = YES;
    DKTileRecord *ga2 = [[DKTileRecord alloc] init];
    ga2.kind = DKTileKindApplication; ga2.bundleIdentifier = @"com.test.grp.a2"; ga2.path = @"/Applications/MockGrpA2.app"; ga2.label = @"Notes"; ga2.pinned = YES;
    DKTileRecord *ga3 = [[DKTileRecord alloc] init];
    ga3.kind = DKTileKindApplication; ga3.bundleIdentifier = @"com.test.grp.a3"; ga3.path = @"/Applications/MockGrpA3.app"; ga3.label = @"Music"; ga3.pinned = YES;

    DKTile *runningGrp = [model createAppGroupNamed:@"RunningGrp" withApps:@[ga1, ga2] atPinnedIndex:0 style:DKAppGroupOpenStyleGlassGrid];
    assert(runningGrp != nil);
    runningGrp.running = YES; // Simulates an active member app inside the group
    assert([model removeTile:runningGrp] == YES);
    assert([model indexOfTile:runningGrp] == NSNotFound); // Must NEVER leak into runningUnpinnedTiles!

    // Cross-page reorder inside a 10-app group (Page 0 slot 1 -> Page 1 slot 0 = index 9)
    NSMutableArray<DKTileRecord *> *tenApps = [NSMutableArray arrayWithCapacity:10];
    for (int i = 0; i < 10; ++i) {
        DKTileRecord *r = [[DKTileRecord alloc] init];
        r.kind = DKTileKindApplication;
        r.bundleIdentifier = [NSString stringWithFormat:@"com.test.p.%d", i];
        r.path = [NSString stringWithFormat:@"/Applications/MockPagedApp%d.app", i];
        r.label = [NSString stringWithFormat:@"App%d", i];
        r.pinned = YES;
        [tenApps addObject:r];
    }
    DKTile *pagedGrp = [model createAppGroupNamed:@"Paged" withApps:tenApps atPinnedIndex:0 style:DKAppGroupOpenStyleGlassGrid];
    assert(pagedGrp.groupItems.count == 10);
    assert([model moveAppInGroupTile:pagedGrp fromIndex:1 toIndex:9] == YES);
    assert([pagedGrp.groupItems[9].bundleIdentifier isEqualToString:@"com.test.p.1"]);
    assert([pagedGrp.groupItems[8].bundleIdentifier isEqualToString:@"com.test.p.9"]);
    // Move back from Page 1 -> Page 0 slot 0
    assert([model moveAppInGroupTile:pagedGrp fromIndex:9 toIndex:0] == YES);
    assert([pagedGrp.groupItems[0].bundleIdentifier isEqualToString:@"com.test.p.1"]);
    assert([model removeTile:pagedGrp] == YES);

    // Drag-out from group to exact Dock slot + auto-cleanup when source group becomes empty
    DKTile *srcGrp = [model createAppGroupNamed:@"Src" withApps:@[ga1, ga2] atPinnedIndex:0 style:DKAppGroupOpenStyleGlassGrid];
    DKTile *dstGrp = [model createAppGroupNamed:@"Dst" withApps:@[ga3] atPinnedIndex:1 style:DKAppGroupOpenStyleGlassGrid];
    assert([model moveAppAtIndex:0 fromGroupTile:srcGrp toGroupTile:dstGrp] == YES);
    assert(srcGrp.groupItems.count == 1);
    assert(dstGrp.groupItems.count == 2);
    // Moving last remaining app out of srcGrp onto Dock slot 1 removes empty srcGrp automatically
    DKTile *pinnedOut = [model moveAppAtIndex:0 fromGroupTile:srcGrp toDockOverallIndex:1];
    assert(pinnedOut != nil && [pinnedOut.bundleIdentifier isEqualToString:@"com.test.grp.a2"]);
    assert([model indexOfTile:pinnedOut] == 1);
    assert([model indexOfTile:srcGrp] == NSNotFound);
    assert([model removeTile:pinnedOut] == YES);

    // Option-drag ungroup unpacks all member apps back onto the Dock
    assert([model ungroupTileToDock:dstGrp] == YES);
    assert([model indexOfTile:dstGrp] == NSNotFound);
    assert([model tileForBundleIdentifier:@"com.test.grp.a3"] != nil);
    assert([model tileForBundleIdentifier:@"com.test.grp.a1"] != nil);

    // Block 6: Calendar widget preferences persistence (Hover Popover vs Inline in Dock)
    prefs.showCalendarWidget = YES;
    prefs.calendarDisplayStyle = DKCalendarDisplayStyleInlineDock;
    prefs.calendarShowCountdown = NO;
    prefs.calendarShowLunarDate = YES;
    [prefs save];
    DKPreferences *reloadedCalPrefs = [[DKPreferences alloc] initWithDomain:suite];
    [reloadedCalPrefs load];
    assert(reloadedCalPrefs.showCalendarWidget == YES);
    assert(reloadedCalPrefs.calendarDisplayStyle == DKCalendarDisplayStyleInlineDock);
    assert(reloadedCalPrefs.calendarShowCountdown == NO);
    assert(reloadedCalPrefs.calendarShowLunarDate == YES);

    // Block 7: macOS 26 Dock.app 1:1 IconAppearance mapping & IconServices rendering
    assert([DKIconAppearanceMonitor styleForIconAppearanceTheme:0 appearanceTheme:0] == DKIconAppearanceStyleDefaultLight);
    assert([DKIconAppearanceMonitor styleForIconAppearanceTheme:0 appearanceTheme:1] == DKIconAppearanceStyleDefaultDark);
    assert([DKIconAppearanceMonitor styleForIconAppearanceTheme:1 appearanceTheme:1] == DKIconAppearanceStyleDefaultLight);
    assert([DKIconAppearanceMonitor styleForIconAppearanceTheme:2 appearanceTheme:0] == DKIconAppearanceStyleDefaultDark);
    assert([DKIconAppearanceMonitor styleForIconAppearanceTheme:3 appearanceTheme:0] == DKIconAppearanceStyleClearLight);
    assert([DKIconAppearanceMonitor styleForIconAppearanceTheme:3 appearanceTheme:1] == DKIconAppearanceStyleClearDark);
    assert([DKIconAppearanceMonitor styleForIconAppearanceTheme:4 appearanceTheme:1] == DKIconAppearanceStyleClearLight);
    assert([DKIconAppearanceMonitor styleForIconAppearanceTheme:5 appearanceTheme:0] == DKIconAppearanceStyleClearDark);
    assert([DKIconAppearanceMonitor styleForIconAppearanceTheme:6 appearanceTheme:0] == DKIconAppearanceStyleTintedLight);
    assert([DKIconAppearanceMonitor styleForIconAppearanceTheme:6 appearanceTheme:1] == DKIconAppearanceStyleTintedDark);
    assert([DKIconAppearanceMonitor styleForIconAppearanceTheme:7 appearanceTheme:1] == DKIconAppearanceStyleTintedLight);
    assert([DKIconAppearanceMonitor styleForIconAppearanceTheme:8 appearanceTheme:0] == DKIconAppearanceStyleTintedDark);

    // Descriptor mapping parity (Dock.app 0x100262a88 / 0x100262ab0 / 0x10016aa6c)
    assert([DKIconAppearanceMonitor descriptorAppearanceVariantForStyle:DKIconAppearanceStyleTintedLight forGlassBackdrop:YES] == 3);
    assert([DKIconAppearanceMonitor descriptorAppearanceVariantForStyle:DKIconAppearanceStyleTintedLight forGlassBackdrop:NO] == 2);
    assert([DKIconAppearanceMonitor descriptorAppearanceVariantForStyle:DKIconAppearanceStyleTintedDark forGlassBackdrop:YES] == 2);
    assert([DKIconAppearanceMonitor descriptorBackgroundForStyle:DKIconAppearanceStyleClearLight forGlassBackdrop:YES] == 1);
    assert([DKIconAppearanceMonitor descriptorBackgroundForStyle:DKIconAppearanceStyleClearLight forGlassBackdrop:NO] == 0);

    DKIconAppearanceMonitor *testIconMon = [[DKIconAppearanceMonitor alloc] init];
    // Default Light + Graphite folder color (exact screenshot 1 state!)
    [testIconMon applyIconAppearanceTheme:1 tintColorName:9 otherTintColor:NULL appearanceTheme:1];
    assert(testIconMon.style == DKIconAppearanceStyleDefaultLight);
    assert(testIconMon.requiresGlassBackground == NO);
    assert(testIconMon.tintColor == nil);
    assert(testIconMon.folderTintColor != nil);
    assert(testIconMon.glassTintColor == nil);
    assert(testIconMon.iconCompositingFilterName == nil);

    // Clear Light (glass backdrop + clearIconBlendMode on macOS 27+, screenBlendMode on macOS 26)
    NSString *expectedClearFilter = [DKIconAppearanceMonitor supportsClearIconBlendMode]
        ? @"clearIconBlendMode"
        : @"screenBlendMode";
    [testIconMon applyIconAppearanceTheme:4 tintColorName:9 otherTintColor:NULL appearanceTheme:1];
    assert(testIconMon.style == DKIconAppearanceStyleClearLight);
    assert(testIconMon.requiresGlassBackground == YES);
    assert(testIconMon.glassUsesDarkColorScheme == NO);
    assert(testIconMon.glassTintColor == nil);
    assert([testIconMon.iconCompositingFilterName isEqualToString:expectedClearFilter]);
    assert(testIconMon.allowsColorMatchingForGlassIcon == NO);

    // Tinted Light + Blue (glassTintColor non-nil + clearIconBlendMode on macOS 27+, screenBlendMode on macOS 26)
    [testIconMon applyIconAppearanceTheme:7 tintColorName:6 otherTintColor:NULL appearanceTheme:1];
    assert(testIconMon.style == DKIconAppearanceStyleTintedLight);
    assert(testIconMon.requiresGlassBackground == YES);
    assert(testIconMon.glassUsesDarkColorScheme == NO);
    assert(testIconMon.tintColor != nil);
    assert(testIconMon.glassTintColor != nil);
    assert([testIconMon.iconCompositingFilterName isEqualToString:expectedClearFilter]);

    // Deterministic macOS 26 (no kCAFilterClearIconBlendMode) vs macOS 27 compositing filter mapping
    assert([[DKIconAppearanceMonitor compositingFilterNameForStyle:DKIconAppearanceStyleClearLight supportsClearIconBlendMode:YES] isEqualToString:@"clearIconBlendMode"]);
    assert([[DKIconAppearanceMonitor compositingFilterNameForStyle:DKIconAppearanceStyleClearDark supportsClearIconBlendMode:YES] isEqualToString:@"clearIconBlendMode"]);
    assert([[DKIconAppearanceMonitor compositingFilterNameForStyle:DKIconAppearanceStyleTintedLight supportsClearIconBlendMode:YES] isEqualToString:@"clearIconBlendMode"]);
    assert([[DKIconAppearanceMonitor compositingFilterNameForStyle:DKIconAppearanceStyleClearLight supportsClearIconBlendMode:NO] isEqualToString:@"screenBlendMode"]);
    assert([[DKIconAppearanceMonitor compositingFilterNameForStyle:DKIconAppearanceStyleClearDark supportsClearIconBlendMode:NO] isEqualToString:@"screenBlendMode"]);
    assert([[DKIconAppearanceMonitor compositingFilterNameForStyle:DKIconAppearanceStyleTintedLight supportsClearIconBlendMode:NO] isEqualToString:@"screenBlendMode"]);
    assert([[DKIconAppearanceMonitor compositingFilterNameForStyle:DKIconAppearanceStyleTintedDark supportsClearIconBlendMode:NO] isEqualToString:@"screenBlendMode"]);
    assert([DKIconAppearanceMonitor compositingFilterNameForStyle:DKIconAppearanceStyleDefaultLight supportsClearIconBlendMode:NO] == nil);
    assert([DKIconAppearanceMonitor compositingFilterNameForStyle:DKIconAppearanceStyleDefaultDark supportsClearIconBlendMode:YES] == nil);

    // macOS 14/15 fallback must stay Default Light (1) in both Light and Dark Mode
    assert([DKIconAppearanceMonitor fallbackIconAppearanceThemeForDarkAppearance:NO supportsSystemIconAppearance:NO] == 1);
    assert([DKIconAppearanceMonitor fallbackIconAppearanceThemeForDarkAppearance:YES supportsSystemIconAppearance:NO] == 1);
    assert([DKIconAppearanceMonitor fallbackIconAppearanceThemeForDarkAppearance:YES supportsSystemIconAppearance:YES] == 2);

    // Trash Dark Mode asset resolution across simulated macOS 14/15 (trash*2) and 26/27 (s-trash*2) directories
    NSFileManager *trashFM = NSFileManager.defaultManager;
    NSString *trashDir14 = [tempDir stringByAppendingPathComponent:@"dock-res-14"];
    NSString *trashDir26 = [tempDir stringByAppendingPathComponent:@"dock-res-26"];
    [trashFM createDirectoryAtPath:trashDir14 withIntermediateDirectories:YES attributes:nil error:nil];
    [trashFM createDirectoryAtPath:trashDir26 withIntermediateDirectories:YES attributes:nil error:nil];
    for (NSString *fn in @[@"trashempty@2x.png", @"trashempty2@2x.png", @"trashfull@2x.png", @"trashfull2@2x.png"]) {
        [@"" writeToFile:[trashDir14 stringByAppendingPathComponent:fn] atomically:YES encoding:NSUTF8StringEncoding error:nil];
        [@"" writeToFile:[trashDir26 stringByAppendingPathComponent:fn] atomically:YES encoding:NSUTF8StringEncoding error:nil];
    }
    for (NSString *fn in @[@"s-trashempty@2x.png", @"s-trashempty2@2x.png", @"s-trashfull@2x.png", @"s-trashfull2@2x.png"]) {
        [@"" writeToFile:[trashDir26 stringByAppendingPathComponent:fn] atomically:YES encoding:NSUTF8StringEncoding error:nil];
    }
    assert([[DKTrashMonitor resolvedTrashIconPathInDirectory:trashDir14 full:NO darkAppearance:NO].lastPathComponent isEqualToString:@"trashempty@2x.png"]);
    assert([[DKTrashMonitor resolvedTrashIconPathInDirectory:trashDir14 full:NO darkAppearance:YES].lastPathComponent isEqualToString:@"trashempty2@2x.png"]);
    assert([[DKTrashMonitor resolvedTrashIconPathInDirectory:trashDir14 full:YES darkAppearance:NO].lastPathComponent isEqualToString:@"trashfull@2x.png"]);
    assert([[DKTrashMonitor resolvedTrashIconPathInDirectory:trashDir14 full:YES darkAppearance:YES].lastPathComponent isEqualToString:@"trashfull2@2x.png"]);
    assert([[DKTrashMonitor resolvedTrashIconPathInDirectory:trashDir26 full:NO darkAppearance:NO].lastPathComponent isEqualToString:@"s-trashempty@2x.png"]);
    assert([[DKTrashMonitor resolvedTrashIconPathInDirectory:trashDir26 full:NO darkAppearance:YES].lastPathComponent isEqualToString:@"s-trashempty2@2x.png"]);
    assert([[DKTrashMonitor resolvedTrashIconPathInDirectory:trashDir26 full:YES darkAppearance:NO].lastPathComponent isEqualToString:@"s-trashfull@2x.png"]);
    assert([[DKTrashMonitor resolvedTrashIconPathInDirectory:trashDir26 full:YES darkAppearance:YES].lastPathComponent isEqualToString:@"s-trashfull2@2x.png"]);

    // Tinted Dark + custom CGColor (glassTintColor nil + screenBlendMode + HDR)
    CGColorRef customPurple = CGColorCreateSRGB(0.58, 0.24, 0.92, 1.0);
    [testIconMon applyIconAppearanceTheme:8 tintColorName:10 otherTintColor:customPurple appearanceTheme:0];
    CGColorRelease(customPurple);
    assert(testIconMon.style == DKIconAppearanceStyleTintedDark);
    assert(testIconMon.requiresGlassBackground == YES);
    assert(testIconMon.glassUsesDarkColorScheme == YES);
    assert(testIconMon.tintColor != nil);
    assert(testIconMon.glassTintColor == nil);
    assert([testIconMon.iconCompositingFilterName isEqualToString:@"screenBlendMode"]);
    assert(testIconMon.allowsColorMatchingForGlassIcon == YES);
    assert(testIconMon.prefersHighDynamicRangeForGlassIcon == YES);

    // Live IconServices render test on Notes.app (both mitigated bg=0 and glass bg=1),
    // verifying ISIcon class-cluster dispatch renders distinct Light vs Dark vs Tinted CGImages on macOS 26+.
    NSImage *notesMit = [testIconMon iconForFilePath:@"/System/Applications/Notes.app" size:128.0 forGlassBackdrop:NO];
    NSImage *notesGlass = [testIconMon iconForFilePath:@"/System/Applications/Notes.app" size:128.0 forGlassBackdrop:YES];
    assert(notesMit != nil && notesMit.size.width >= 120.0);
    assert(notesGlass != nil && notesGlass.size.width >= 120.0);
    if (testIconMon.supportsSystemIconAppearance) {
        [testIconMon applyIconAppearanceTheme:1 tintColorName:0 otherTintColor:NULL appearanceTheme:0];
        CGImageRef notesLightCG = [testIconMon copyCGImageForFilePath:@"/System/Applications/Notes.app" size:128.0 forGlassBackdrop:NO];
        [testIconMon applyIconAppearanceTheme:2 tintColorName:0 otherTintColor:NULL appearanceTheme:1];
        CGImageRef notesDarkCG = [testIconMon copyCGImageForFilePath:@"/System/Applications/Notes.app" size:128.0 forGlassBackdrop:NO];
        [testIconMon applyIconAppearanceTheme:8 tintColorName:6 otherTintColor:NULL appearanceTheme:1];
        CGImageRef notesTintedCG = [testIconMon copyCGImageForFilePath:@"/System/Applications/Notes.app" size:128.0 forGlassBackdrop:NO];
        assert(notesLightCG != NULL && notesDarkCG != NULL && notesTintedCG != NULL);
        assert(notesLightCG != notesDarkCG);
        assert(notesLightCG != notesTintedCG);
        CGImageRelease(notesLightCG);
        CGImageRelease(notesDarkCG);
        CGImageRelease(notesTintedCG);
    }

    // Calendar & Clock custom renderers across Classic (macOS 14/15) and Solarium (macOS 26/27) styles
    DKIconAppearanceMonitor *sharedMon = DKIconAppearanceMonitor.sharedMonitor;
    void (^sampleRGB)(NSImage *, NSInteger, NSInteger, unsigned char[4]) = ^(NSImage *img, NSInteger sx, NSInteger sy, unsigned char outRGBA[4]) {
        const size_t dim = 256;
        unsigned char *buf = calloc(dim * dim * 4, 1);
        CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
        CGContextRef ctx = CGBitmapContextCreate(buf, dim, dim, 8, dim * 4, cs,
                                                 kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
        NSRect proposed = NSMakeRect(0, 0, dim, dim);
        CGImageRef cg = [img CGImageForProposedRect:&proposed context:nil hints:nil];
        assert(cg != NULL);
        CGContextDrawImage(ctx, CGRectMake(0, 0, dim, dim), cg);
        size_t off = ((size_t)sy * dim + (size_t)sx) * 4;
        outRGBA[0] = buf[off];
        outRGBA[1] = buf[off + 1];
        outRGBA[2] = buf[off + 2];
        outRGBA[3] = buf[off + 3];
        CGContextRelease(ctx);
        CGColorSpaceRelease(cs);
        free(buf);
    };

    NSCalendar *fixedCal = [[NSCalendar alloc] initWithCalendarIdentifier:NSCalendarIdentifierGregorian];
    NSDateComponents *fixedComps = [[NSDateComponents alloc] init];
    fixedComps.year = 2026; fixedComps.month = 12; fixedComps.day = 21;
    fixedComps.hour = 10; fixedComps.minute = 10; fixedComps.second = 30;
    NSDate *fixedDate = [fixedCal dateFromComponents:fixedComps];

    // Even under Default Dark theme, classic macOS 14/15 Calendar has a red top header & white body,
    // and classic macOS 14/15 Clock keeps a bright white dial.
    [sharedMon applyIconAppearanceTheme:2 tintColorName:0 otherTintColor:NULL appearanceTheme:1];
    NSImage *calClassic = [DKTrashMonitor calendarIconForDate:fixedDate size:256.0 modernStyle:NO];
    NSImage *calModernDark = [DKTrashMonitor calendarIconForDate:fixedDate size:256.0 modernStyle:YES];
    NSImage *clkClassic = [DKTrashMonitor clockIconForDate:fixedDate size:256.0 darkAppearance:YES modernStyle:NO];
    NSImage *clkModernDark = [DKTrashMonitor clockIconForDate:fixedDate size:256.0 darkAppearance:YES modernStyle:YES];
    unsigned char px[4] = {0};
    sampleRGB(calClassic, 50, 42, px);
    assert(px[0] > 180 && px[1] < 100 && px[2] < 100); // Classic Calendar red header bar
    sampleRGB(calClassic, 46, 150, px);
    assert(px[0] > 220 && px[1] > 220 && px[2] > 220); // Classic Calendar white lower body
    sampleRGB(calModernDark, 50, 42, px);
    assert(px[0] < 70 && px[1] < 70 && px[2] < 70); // Solarium Dark Calendar dark card
    sampleRGB(clkClassic, 156, 148, px);
    assert(px[0] > 220 && px[1] > 220 && px[2] > 220); // Classic Clock white dial
    sampleRGB(clkModernDark, 156, 148, px);
    assert(px[0] < 80 && px[1] < 80 && px[2] < 80); // Solarium Dark Clock dark dial

    [sharedMon applyIconAppearanceTheme:1 tintColorName:0 otherTintColor:NULL appearanceTheme:0];
    NSImage *calModernLight = [DKTrashMonitor calendarIconForDate:fixedDate size:256.0 modernStyle:YES];
    sampleRGB(calModernLight, 50, 42, px);
    assert(px[0] > 220 && px[1] > 220 && px[2] > 220); // Solarium Light Calendar white borderless header

    [sharedMon applyIconAppearanceTheme:8 tintColorName:6 otherTintColor:NULL appearanceTheme:1];
    NSImage *calTintedDark = [DKTrashMonitor calendarIconForDate:NSDate.date size:256.0];
    NSImage *clkTintedDark = [DKTrashMonitor clockIconForDate:NSDate.date size:256.0 darkAppearance:YES];
    assert(calTintedDark != nil && calTintedDark.size.width >= 250.0);
    assert(clkTintedDark != nil && clkTintedDark.size.width >= 250.0);

    // Feature #6: glassOnlyNeedsToChange fast path, canonical NSCache hit/invalidation & parallel prewarm
    assert([DKIconAppearanceMonitor transitionNeedsGlassOnlyFromStyle:DKIconAppearanceStyleClearLight toStyle:DKIconAppearanceStyleTintedLight] == YES);
    assert([DKIconAppearanceMonitor transitionNeedsGlassOnlyFromStyle:DKIconAppearanceStyleTintedLight toStyle:DKIconAppearanceStyleTintedLight] == YES);
    assert([DKIconAppearanceMonitor transitionNeedsGlassOnlyFromStyle:DKIconAppearanceStyleClearLight toStyle:DKIconAppearanceStyleClearDark] == YES);
    assert([DKIconAppearanceMonitor transitionNeedsGlassOnlyFromStyle:DKIconAppearanceStyleDefaultLight toStyle:DKIconAppearanceStyleClearLight] == NO);
    assert([DKIconAppearanceMonitor transitionNeedsGlassOnlyFromStyle:DKIconAppearanceStyleTintedLight toStyle:DKIconAppearanceStyleTintedDark] == NO);

    // macOS 14-27 capability-driven Era Profile, forced Dark Glass Floor, 1x/2x squircle insets,
    // real Apple ISIcon Calendar & ISLayeredIcon Clock, 10-asset Trash pipeline, & adaptive badges
    {
        // 1. Era profile & default NSGlassTintAmount (0.0 on Classic/Tahoe 26, 0.5 on macOS 27)
        assert([DKIconAppearanceMonitor eraForNativeGlass:NO systemIconAppearance:NO clearIconBlendMode:NO glassTintSetting:NO] == DKDockVisualEraClassic);
        assert([DKIconAppearanceMonitor eraForNativeGlass:YES systemIconAppearance:YES clearIconBlendMode:NO glassTintSetting:NO] == DKDockVisualEraTahoe26);
        assert([DKIconAppearanceMonitor eraForNativeGlass:YES systemIconAppearance:YES clearIconBlendMode:YES glassTintSetting:YES] == DKDockVisualEraMacOS27);
        assert([DKIconAppearanceMonitor eraForNativeGlass:YES systemIconAppearance:YES clearIconBlendMode:YES glassTintSetting:NO] == DKDockVisualEraMacOS27);
        assert(fabs([DKIconAppearanceMonitor defaultGlassTintAmountForEra:DKDockVisualEraClassic] - 0.0) < 1e-4);
        assert(fabs([DKIconAppearanceMonitor defaultGlassTintAmountForEra:DKDockVisualEraTahoe26] - 0.0) < 1e-4);
        assert(fabs([DKIconAppearanceMonitor defaultGlassTintAmountForEra:DKDockVisualEraMacOS27] - 0.5) < 1e-4);

        // 2. Forced Dark Glass Floor for all 4 Clear/Tinted styles (Dock.app @ 0x10016a7f8: unsigned(style - 2) < 4)
        assert([DKIconAppearanceMonitor requiresDarkGlassBackgroundForStyle:DKIconAppearanceStyleClearLight] == YES);
        assert([DKIconAppearanceMonitor requiresDarkGlassBackgroundForStyle:DKIconAppearanceStyleClearDark] == YES);
        assert([DKIconAppearanceMonitor requiresDarkGlassBackgroundForStyle:DKIconAppearanceStyleTintedLight] == YES);
        assert([DKIconAppearanceMonitor requiresDarkGlassBackgroundForStyle:DKIconAppearanceStyleTintedDark] == YES);
        assert([DKIconAppearanceMonitor requiresDarkGlassBackgroundForStyle:DKIconAppearanceStyleDefaultLight] == NO);
        assert([DKIconAppearanceMonitor requiresDarkGlassBackgroundForStyle:DKIconAppearanceStyleDefaultDark] == NO);
        assert([DKIconAppearanceMonitor requiresDarkGlassFloorForStyle:DKIconAppearanceStyleClearLight darkDock:NO] == YES);
        assert([DKIconAppearanceMonitor requiresDarkGlassFloorForStyle:DKIconAppearanceStyleTintedLight darkDock:NO] == YES);
        assert([DKIconAppearanceMonitor requiresDarkGlassFloorForStyle:DKIconAppearanceStyleClearDark darkDock:NO] == YES);
        assert([DKIconAppearanceMonitor requiresDarkGlassFloorForStyle:DKIconAppearanceStyleTintedDark darkDock:NO] == YES);
        assert([DKIconAppearanceMonitor requiresDarkGlassFloorForStyle:DKIconAppearanceStyleDefaultLight darkDock:NO] == NO);
        assert([DKIconAppearanceMonitor requiresDarkGlassFloorForStyle:DKIconAppearanceStyleDefaultLight darkDock:YES] == YES);
        assert([DKIconAppearanceMonitor requiresDarkGlassFloorForStyle:DKIconAppearanceStyleDefaultDark darkDock:NO] == NO);
        assert([DKIconAppearanceMonitor requiresDarkGlassFloorForStyle:DKIconAppearanceStyleDefaultDark darkDock:YES] == YES);

        [testIconMon applyIconAppearanceTheme:4 tintColorName:0 otherTintColor:NULL appearanceTheme:0]; // ClearLight
        assert(testIconMon.requiresDarkGlassBackground == YES);
        [testIconMon applyIconAppearanceTheme:7 tintColorName:6 otherTintColor:NULL appearanceTheme:0]; // TintedLight
        assert(testIconMon.requiresDarkGlassBackground == YES);
        [testIconMon applyIconAppearanceTheme:1 tintColorName:0 otherTintColor:NULL appearanceTheme:0]; // DefaultLight
        assert(testIconMon.requiresDarkGlassBackground == NO);

        // 3. Exact 1x (0.09375) vs Retina 2x (0.09765625) live glass squircle inset (snapped to device pixels)
        assert(fabs([DKIconAppearanceMonitor glassSquircleInsetForIconSide:128.0 backingScale:1.0] - 12.0) < 1e-4);
        assert(fabs([DKIconAppearanceMonitor glassSquircleInsetForIconSide:128.0 backingScale:2.0] - 12.5) < 1e-4);
        assert(fabs([DKIconAppearanceMonitor glassSquircleInsetForIconSide:64.0 backingScale:1.0] - 6.0) < 1e-4);
        assert(fabs([DKIconAppearanceMonitor glassSquircleInsetForIconSide:64.0 backingScale:2.0] - 6.5) < 1e-4);
        assert(fabs([DKIconAppearanceMonitor glassSquircleInsetForIconSide:128.0 backingScale:0.0] - 12.5) < 1e-4);

        // 4. Calendar & Clock live glass backdrop eligibility + native ISIcon/ISLayeredIcon rendering
        [testIconMon applyIconAppearanceTheme:4 tintColorName:0 otherTintColor:NULL appearanceTheme:0]; // ClearLight
        assert([testIconMon shouldUseLiveGlassBackdropForTileKind:DKTileKindApplication bundleIdentifier:@"com.apple.iCal" isBroken:NO festiveFinder:NO] == YES);
        assert([testIconMon shouldUseLiveGlassBackdropForTileKind:DKTileKindApplication bundleIdentifier:@"com.apple.clock" isBroken:NO festiveFinder:NO] == YES);
        assert([testIconMon shouldUseLiveGlassBackdropForTileKind:DKTileKindTrash bundleIdentifier:nil isBroken:NO festiveFinder:NO] == NO);
        [testIconMon applyIconAppearanceTheme:1 tintColorName:0 otherTintColor:NULL appearanceTheme:0]; // DefaultLight
        assert([testIconMon shouldUseLiveGlassBackdropForTileKind:DKTileKindApplication bundleIdentifier:@"com.apple.iCal" isBroken:NO festiveFinder:NO] == NO);
        assert([testIconMon shouldUseLiveGlassBackdropForTileKind:DKTileKindApplication bundleIdentifier:@"com.apple.clock" isBroken:NO festiveFinder:NO] == NO);

        if (testIconMon.supportsSystemIconAppearance) {
            [testIconMon applyIconAppearanceTheme:4 tintColorName:0 otherTintColor:NULL appearanceTheme:0];
            NSImage *calGlassImg = [testIconMon calendarIconForDate:fixedDate size:128.0 forGlassBackdrop:YES];
            NSImage *calMitImg = [testIconMon calendarIconForDate:fixedDate size:128.0 forGlassBackdrop:NO];
            assert(calGlassImg != nil && calGlassImg.size.width >= 120.0);
            assert(calMitImg != nil && calMitImg.size.width >= 120.0);

            [testIconMon applyIconAppearanceTheme:2 tintColorName:0 otherTintColor:NULL appearanceTheme:1];
            NSImage *clkNoSec = [testIconMon clockIconForDate:fixedDate size:128.0 showSecondHand:NO forGlassBackdrop:NO];
            NSImage *clkWithSec = [testIconMon clockIconForDate:fixedDate size:128.0 showSecondHand:YES forGlassBackdrop:NO];
            NSImage *clkGlass = [testIconMon clockIconForDate:fixedDate size:128.0 showSecondHand:NO forGlassBackdrop:YES];
            assert(clkNoSec != nil && clkWithSec != nil && clkGlass != nil);
            assert(clkGlass.size.width >= 120.0);
        }

        // 5. Full 10-asset Trash pipeline (s-trashfull-clear* + Rec.709 tinted paper inside untinted foreground basket)
        NSString *modernTrashDir = [tempDir stringByAppendingPathComponent:@"dock-trash-modern"];
        NSString *classicTrashDir = [tempDir stringByAppendingPathComponent:@"dock-trash-classic"];
        [NSFileManager.defaultManager createDirectoryAtPath:modernTrashDir withIntermediateDirectories:YES attributes:nil error:nil];
        [NSFileManager.defaultManager createDirectoryAtPath:classicTrashDir withIntermediateDirectories:YES attributes:nil error:nil];

        NSArray<NSString *> *modernAssets = @[
            @"s-trashempty@2x.png", @"s-trashempty2@2x.png",
            @"s-trashfull@2x.png", @"s-trashfull2@2x.png",
            @"s-trashfull-clear@2x.png", @"s-trashfull-clear2@2x.png",
            @"s-trashfull-background@2x.png",
            @"s-trashfull-foreground@2x.png", @"s-trashfull-foreground2@2x.png"
        ];
        NSArray<NSString *> *classicAssets = @[
            @"trashempty@2x.png", @"trashempty2@2x.png",
            @"trashfull@2x.png", @"trashfull2@2x.png"
        ];
        NSData *tinyPNG = [[NSImage imageWithSize:NSMakeSize(16, 16) flipped:NO drawingHandler:^BOOL(NSRect r) {
            [NSColor.grayColor setFill];
            NSRectFill(r);
            return YES;
        }] TIFFRepresentation];
        NSBitmapImageRep *tinyRep = [NSBitmapImageRep imageRepWithData:tinyPNG];
        NSData *pngBytes = [tinyRep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
        assert(pngBytes.length > 0);
        for (NSString *fn in modernAssets) {
            [pngBytes writeToFile:[modernTrashDir stringByAppendingPathComponent:fn] atomically:YES];
        }
        for (NSString *fn in classicAssets) {
            [pngBytes writeToFile:[classicTrashDir stringByAppendingPathComponent:fn] atomically:YES];
        }

        assert([[[DKTrashMonitor resolvedTrashIconPathInDirectory:modernTrashDir full:NO style:DKIconAppearanceStyleTintedLight darkAppearance:NO] lastPathComponent] isEqualToString:@"s-trashempty@2x.png"]);
        assert([[[DKTrashMonitor resolvedTrashIconPathInDirectory:modernTrashDir full:NO style:DKIconAppearanceStyleTintedDark darkAppearance:YES] lastPathComponent] isEqualToString:@"s-trashempty2@2x.png"]);
        assert([[[DKTrashMonitor resolvedTrashIconPathInDirectory:modernTrashDir full:YES style:DKIconAppearanceStyleClearLight darkAppearance:NO] lastPathComponent] isEqualToString:@"s-trashfull-clear@2x.png"]);
        assert([[[DKTrashMonitor resolvedTrashIconPathInDirectory:modernTrashDir full:YES style:DKIconAppearanceStyleClearDark darkAppearance:YES] lastPathComponent] isEqualToString:@"s-trashfull-clear2@2x.png"]);
        assert([[[DKTrashMonitor resolvedTrashIconPathInDirectory:modernTrashDir full:YES style:DKIconAppearanceStyleDefaultLight darkAppearance:NO] lastPathComponent] isEqualToString:@"s-trashfull@2x.png"]);
        assert([[[DKTrashMonitor resolvedTrashIconPathInDirectory:modernTrashDir full:YES style:DKIconAppearanceStyleDefaultDark darkAppearance:YES] lastPathComponent] isEqualToString:@"s-trashfull2@2x.png"]);
        assert([[[DKTrashMonitor resolvedTrashIconPathInDirectory:classicTrashDir full:NO style:DKIconAppearanceStyleDefaultLight darkAppearance:NO] lastPathComponent] isEqualToString:@"trashempty@2x.png"]);
        assert([[[DKTrashMonitor resolvedTrashIconPathInDirectory:classicTrashDir full:YES style:DKIconAppearanceStyleDefaultDark darkAppearance:YES] lastPathComponent] isEqualToString:@"trashfull2@2x.png"]);

        // Synthetic Rec.709 tinted paper + untinted white foreground basket verification
        NSImage *paperBg = [NSImage imageWithSize:NSMakeSize(128, 128) flipped:NO drawingHandler:^BOOL(NSRect r) {
            [[NSColor colorWithSRGBRed:0.65 green:0.65 blue:0.65 alpha:1.0] setFill];
            NSRectFill(NSInsetRect(r, 24, 24));
            return YES;
        }];
        NSImage *basketFg = [NSImage imageWithSize:NSMakeSize(128, 128) flipped:NO drawingHandler:^BOOL(NSRect r) {
            [[NSColor colorWithSRGBRed:0.95 green:0.95 blue:0.95 alpha:1.0] setFill];
            NSRectFill(NSMakeRect(0, 0, r.size.width, 20)); // untinted bottom basket rim
            return YES;
        }];
        NSColor *vividBlue = [NSColor colorWithSRGBRed:0.05 green:0.42 blue:1.0 alpha:1.0];
        NSImage *tintedTrash = [DKTrashMonitor tintedTrashPaperFromBackground:paperBg
                                                                   foreground:basketFg
                                                                    tintColor:vividBlue
                                                               darkAppearance:NO];
        assert(tintedTrash != nil);
        unsigned char paperPx[4] = {0}, rimPx[4] = {0};
        sampleRGB(tintedTrash, 128, 128, paperPx); // center: tinted paper
        sampleRGB(tintedTrash, 128, 244, rimPx);   // bottom rim (y flipped in CG bitmap): untinted neutral foreground
        assert((int)paperPx[2] - (int)paperPx[0] > 35); // paper tinted strongly blue
        assert(abs((int)rimPx[0] - (int)rimPx[2]) < 15 && rimPx[0] > 210); // foreground basket stays neutral bright!

        NSImage *dirTintedTrash = [DKTrashMonitor trashIconInDirectory:modernTrashDir
                                                                  full:YES
                                                                 style:DKIconAppearanceStyleTintedLight
                                                             tintColor:vividBlue
                                                        darkAppearance:NO];
        assert(dirTintedTrash != nil);

        // 6. Adaptive ECStatusLabelLayer badge colors across all 6 styles + IncreaseContrast/ReduceTransparency
        NSColor *txtCol = nil;
        NSColor *defBg = [[DKStatusLabelLayer badgeBackgroundColorForStyle:DKIconAppearanceStyleDefaultLight
                                                                 tintColor:nil
                                                            darkAppearance:NO
                                                              highContrast:NO
                                                        reduceTransparency:NO
                                                              outTextColor:&txtCol] colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
        assert(defBg.redComponent > 0.90 && defBg.greenComponent < 0.35 && defBg.blueComponent < 0.30);
        assert([[txtCol colorUsingColorSpace:NSColorSpace.sRGBColorSpace] redComponent] > 0.95);

        NSColor *clrBg = [[DKStatusLabelLayer badgeBackgroundColorForStyle:DKIconAppearanceStyleClearLight
                                                                 tintColor:nil
                                                            darkAppearance:NO
                                                              highContrast:NO
                                                        reduceTransparency:NO
                                                              outTextColor:&txtCol] colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
        assert(clrBg.redComponent > 0.90 && clrBg.greenComponent > 0.90 && clrBg.blueComponent > 0.90);
        assert([[txtCol colorUsingColorSpace:NSColorSpace.sRGBColorSpace] redComponent] < 0.25);

        NSColor *tintLightBg = [[DKStatusLabelLayer badgeBackgroundColorForStyle:DKIconAppearanceStyleTintedLight
                                                                       tintColor:vividBlue
                                                                  darkAppearance:NO
                                                                    highContrast:NO
                                                              reduceTransparency:NO
                                                                    outTextColor:&txtCol] colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
        NSColor *tintLightTxt = [txtCol colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
        assert(tintLightBg.redComponent >= 0.89 && tintLightBg.blueComponent > tintLightBg.redComponent);
        assert(tintLightTxt.blueComponent > tintLightTxt.redComponent && tintLightTxt.redComponent < 0.25);

        NSColor *tintDarkBg = [[DKStatusLabelLayer badgeBackgroundColorForStyle:DKIconAppearanceStyleTintedDark
                                                                      tintColor:vividBlue
                                                                 darkAppearance:YES
                                                                   highContrast:NO
                                                             reduceTransparency:NO
                                                                   outTextColor:&txtCol] colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
        assert(tintDarkBg.blueComponent > tintDarkBg.redComponent && tintDarkBg.blueComponent > 0.95);
        assert([[txtCol colorUsingColorSpace:NSColorSpace.sRGBColorSpace] redComponent] > 0.95);

        NSColor *hcLightBg = [[DKStatusLabelLayer badgeBackgroundColorForStyle:DKIconAppearanceStyleDefaultLight
                                                                     tintColor:nil
                                                                darkAppearance:NO
                                                                  highContrast:YES
                                                            reduceTransparency:NO
                                                                  outTextColor:&txtCol] colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
        assert(hcLightBg.redComponent > 0.95 && hcLightBg.greenComponent < 0.30 && hcLightBg.alphaComponent > 0.99);

        NSColor *rtDarkBg = [[DKStatusLabelLayer badgeBackgroundColorForStyle:DKIconAppearanceStyleDefaultDark
                                                                    tintColor:nil
                                                               darkAppearance:YES
                                                                 highContrast:NO
                                                           reduceTransparency:YES
                                                                 outTextColor:&txtCol] colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
        assert(rtDarkBg.redComponent > 0.80 && rtDarkBg.redComponent < 0.88 && rtDarkBg.greenComponent < 0.02 && rtDarkBg.alphaComponent > 0.99);
    }

    CGImageRef cgA = [testIconMon copyCGImageForFilePath:@"/System/Applications/Notes.app" size:128.0 forGlassBackdrop:YES];
    CGImageRef cgB = [testIconMon copyCGImageForFilePath:@"/System/Applications/Notes.app" size:128.0 forGlassBackdrop:YES];
    assert(cgA != NULL && cgB != NULL && cgA == cgB); // Canonical NSCache hit!
    CGImageRelease(cgA);
    CGImageRelease(cgB);
    [testIconMon invalidateCacheForFilePath:@"/System/Applications/Notes.app"];

    // Feature #3: Live pinned folder vnode watcher ignores partial downloads & bounces on completed file
    NSString *watchDir = [tempDir stringByAppendingPathComponent:@"watch-downloads"];
    [NSFileManager.defaultManager createDirectoryAtPath:watchDir withIntermediateDirectories:YES attributes:nil error:nil];
    DKTile *watchFolderTile = [model addFileURL:[NSURL fileURLWithPath:watchDir] atOverallIndex:model.allTiles.count - 1];
    assert(watchFolderTile != nil && watchFolderTile.kind == DKTileKindFolder);
    [model start];
    // Partial browser download (.crdownload) must NOT trigger completion bounce
    NSString *partialPath = [watchDir stringByAppendingPathComponent:@"archive.zip.crdownload"];
    [@"partial" writeToFile:partialPath atomically:YES encoding:NSUTF8StringEncoding error:nil];
    assert([model checkFolderTileForUpdates:watchFolderTile] == NO);
    assert(watchFolderTile.bounceMode == DKBounceModeNone);
    // Completed file triggers 1-hop completion bounce (when Reduce Motion is off) & icon refresh
    NSString *donePath = [watchDir stringByAppendingPathComponent:@"report.pdf"];
    [@"done" writeToFile:donePath atomically:YES encoding:NSUTF8StringEncoding error:nil];
    assert([model checkFolderTileForUpdates:watchFolderTile] == YES);
    if (!NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) {
        assert(watchFolderTile.bounceMode == DKBounceModeInformational);
    }
    // Second scan with no additional files must not re-trigger
    assert([model checkFolderTileForUpdates:watchFolderTile] == NO);
    [model stop];
    [sharedMon refreshNow];

    NSString *weatherSuite = [@"com.william.cove.tests.weather." stringByAppendingString:NSUUID.UUID.UUIDString];
    DKPreferences *freshWeather = [[DKPreferences alloc] initWithDomain:weatherSuite];
    [freshWeather load];
    assert(!freshWeather.showWeatherWidget);
    NSUserDefaults *legacyWeather = [[NSUserDefaults alloc] initWithSuiteName:weatherSuite];
    [legacyWeather setBool:YES forKey:@"show-weather-widget"];
    [freshWeather load];
    assert(!freshWeather.showWeatherWidget);
    [legacyWeather removePersistentDomainForName:weatherSuite];

    // Weather preferences persistence round-trip
    prefs.showWeatherWidget = YES;
    prefs.weatherDisplayStyle = DKWeatherDisplayStylePopover;
    prefs.weatherTempUnit = DKWeatherTempUnitFahrenheit;
    prefs.weatherCustomCity = @"Tokyo";
    prefs.weatherCustomLatitude = 35.6762;
    prefs.weatherCustomLongitude = 139.6503;
    prefs.miniPlayerDockIndex = 2;
    prefs.weatherPillDockIndex = 4;
    prefs.calendarPillDockIndex = 1;
    prefs.widgetPillOrder = @[@"miniplayer", @"weather", @"calendar"];
    [prefs save];

    DKPreferences *reloadedWeather = [[DKPreferences alloc] initWithDomain:suite];
    [reloadedWeather load];
    assert(reloadedWeather.showWeatherWidget == YES);
    assert(reloadedWeather.weatherDisplayStyle == DKWeatherDisplayStylePopover);
    assert(reloadedWeather.weatherTempUnit == DKWeatherTempUnitFahrenheit);
    assert([reloadedWeather.weatherCustomCity isEqualToString:@"Tokyo"]);
    assert(fabs(reloadedWeather.weatherCustomLatitude - 35.6762) < 1e-4);
    assert(fabs(reloadedWeather.weatherCustomLongitude - 139.6503) < 1e-4);
    assert(reloadedWeather.miniPlayerDockIndex == 2);
    assert(reloadedWeather.weatherPillDockIndex == 4);
    assert(reloadedWeather.calendarPillDockIndex == 1);
    assert([reloadedWeather.widgetPillOrder.firstObject isEqualToString:@"miniplayer"]);

    [NSUserDefaults.standardUserDefaults removePersistentDomainForName:suite];
    printf("ModelAndActionsTests: ALL PASSED\n");
}

static void testImportedRecentsAndLauncher(void) {
    DKPreferences *prefs = [[DKPreferences alloc] initWithDomain:@"com.william.cove.tests.recents"];
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *apps = @"/System/Applications/Apps.app";
    NSString *launchpad = @"/System/Applications/Launchpad.app";
    NSString *source = [fm fileExistsAtPath:apps] ? launchpad : apps;
    NSString *alternate = [source isEqualToString:apps] ? launchpad : apps;
    NSString *expected = (![fm fileExistsAtPath:source] && [fm fileExistsAtPath:alternate]) ? alternate : source;
    NSDictionary *dockFixture = @{
        @"persistent-apps": @[@{@"tile-type": @"file-tile", @"tile-data": @{
            @"file-data": @{@"_CFURLString": source}
        }}],
        @"persistent-others": @[@{@"tile-type": @"recents-tile", @"tile-data": @{
            @"list-type": @2, @"showas": @2
        }}]
    };
    assert([prefs importDockDictionary:dockFixture replacingLayout:YES]);
    assert([prefs.persistentApps.firstObject.path isEqualToString:expected]);
    DKTileRecord *record = prefs.persistentOthers.firstObject;
    assert(record.recentsListType == 2);
    assert(record.showAs == DKStackShowAsGrid);
    DKTileRecord *roundTrip = [DKTileRecord fromDictionary:[[DKTile tileFromRecord:record] toRecord].toDictionary];
    assert(roundTrip.recentsListType == 2 && roundTrip.showAs == DKStackShowAsGrid);
    assert([DKActions resolvedItemsForStackTile:[DKTile tileFromRecord:roundTrip]] != nil);
}

static void testMenuBarAndDockLifecycle(NSString *tempDir) {
    NSString *suite = [@"com.william.cove.tests.menubar." stringByAppendingString:NSUUID.UUID.UUIDString];
    DKPreferences *prefs = [[DKPreferences alloc] initWithDomain:suite];
    [prefs load];
    prefs.showRecents = YES;
    prefs.persistentApps = @[];
    prefs.persistentOthers = @[];
    [prefs save];

    // 1. Verify exact -[DockBar _isBackgroundString:] parity (Dock 14/15/26/27)
    assert([DKDockModel isBackgroundApplicationTypeString:@"Foreground"] == NO);
    assert([DKDockModel isBackgroundApplicationTypeString:@"UIElement"] == YES);
    assert([DKDockModel isBackgroundApplicationTypeString:@"BackgroundOnly"] == YES);
    assert([DKDockModel isBackgroundApplicationTypeString:@""] == YES);
    assert([DKDockModel isBackgroundApplicationTypeString:nil] == YES);

    // 2. Verify Info.plist 4-key background/UIElement inspection (NSBGOnly, LSBackgroundOnly, LSUIElement, NSUIElement)
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *bundlesRoot = [tempDir stringByAppendingPathComponent:@"menubar-bundles"];
    [fm createDirectoryAtPath:bundlesRoot withIntermediateDirectories:YES attributes:nil error:nil];

    NSString *(^makeBundle)(NSString *, NSDictionary *) = ^NSString *(NSString *name, NSDictionary *plist) {
        NSString *appPath = [bundlesRoot stringByAppendingPathComponent:name];
        NSString *contents = [appPath stringByAppendingPathComponent:@"Contents"];
        [fm createDirectoryAtPath:contents withIntermediateDirectories:YES attributes:nil error:nil];
        [plist writeToFile:[contents stringByAppendingPathComponent:@"Info.plist"] atomically:YES];
        return appPath;
    };

    NSString *uiElemApp = makeBundle(@"Snapzy.app", @{ @"CFBundleIdentifier": @"com.test.snapzy", @"LSUIElement": @YES });
    NSString *bgOnlyApp = makeBundle(@"Daemon.app", @{ @"CFBundleIdentifier": @"com.test.daemon", @"LSBackgroundOnly": @"1" });
    NSString *nsUIApp   = makeBundle(@"LegacyUI.app", @{ @"CFBundleIdentifier": @"com.test.nsui", @"NSUIElement": @"true" });
    NSString *nsBGApp   = makeBundle(@"LegacyBG.app", @{ @"CFBundleIdentifier": @"com.test.nsbg", @"NSBGOnly": @YES });
    NSString *regularApp = makeBundle(@"Regular.app", @{ @"CFBundleIdentifier": @"com.test.regular", @"LSUIElement": @NO });

    assert([DKDockModel bundleAtPathIsBackgroundOrUIElement:uiElemApp] == YES);
    assert([DKDockModel bundleAtPathIsBackgroundOrUIElement:bgOnlyApp] == YES);
    assert([DKDockModel bundleAtPathIsBackgroundOrUIElement:nsUIApp] == YES);
    assert([DKDockModel bundleAtPathIsBackgroundOrUIElement:nsBGApp] == YES);
    assert([DKDockModel bundleAtPathIsBackgroundOrUIElement:regularApp] == NO);

    // 3. Verify stock Dock recent-locs filtering & menu-bar Recents exclusion
    assert([DKDockModel bundlePathIsAllowedInRecentApps:@"/Applications/Safari.app"] == YES);
    assert([DKDockModel bundlePathIsAllowedInRecentApps:@"/System/Applications/Notes.app"] == YES);
    assert([DKDockModel bundlePathIsAllowedInRecentApps:@"/System/Applications/Utilities/Terminal.app"] == YES);
    assert([DKDockModel bundlePathIsAllowedInRecentApps:@"/System/Library/CoreServices/Finder.app"] == NO);
    assert([DKDockModel bundlePathIsAllowedInRecentApps:@"/tmp/NotInApps.app"] == NO);

    assert([DKDockModel shouldKeepUnpinnedTileAsRecentWithPath:uiElemApp
                                              bundleIdentifier:@"com.test.snapzy"
                                                   showRecents:YES
                                       hasOtherRunningSameBID:NO
                                      transformedToBackground:NO
                                            doNotAddToRecents:NO
                                         enforceRecentLocations:NO] == NO);
    assert([DKDockModel shouldKeepUnpinnedTileAsRecentWithPath:regularApp
                                              bundleIdentifier:@"com.test.regular"
                                                   showRecents:YES
                                       hasOtherRunningSameBID:NO
                                      transformedToBackground:YES
                                            doNotAddToRecents:NO
                                         enforceRecentLocations:NO] == NO);
    assert([DKDockModel shouldKeepUnpinnedTileAsRecentWithPath:regularApp
                                              bundleIdentifier:@"com.test.regular"
                                                   showRecents:YES
                                       hasOtherRunningSameBID:NO
                                      transformedToBackground:NO
                                            doNotAddToRecents:YES
                                         enforceRecentLocations:NO] == NO);
    assert([DKDockModel shouldKeepUnpinnedTileAsRecentWithPath:regularApp
                                              bundleIdentifier:@"com.test.regular"
                                                   showRecents:YES
                                       hasOtherRunningSameBID:NO
                                      transformedToBackground:NO
                                            doNotAddToRecents:NO
                                         enforceRecentLocations:NO] == YES);

    // 4. Verify live UIElement <-> Foreground transitions on DKDockModel (1:1 Dock 14-27)
    DKDockModel *model = [[DKDockModel alloc] initWithPreferences:prefs trashMonitor:nil observeSystem:NO];
    [model rebuildFromPreferences];

    // Background <-> Background (UIElement -> BackgroundOnly) is a strict no-op
    [model handleApplicationTypeChangedFromType:@"UIElement"
                                         toType:@"BackgroundOnly"
                                            pid:42420
                               bundleIdentifier:@"com.test.snapzy"
                                           path:uiElemApp
                                          label:@"Snapzy"
                              doNotAddToRecents:NO
                                           atMs:1000.0];
    assert([model tileForBundleIdentifier:@"com.test.snapzy"] == nil);

    // Menu-bar app opens Settings -> UIElement -> Foreground: appears immediately, running=YES, NO launch bounce!
    [model handleApplicationTypeChangedFromType:@"UIElement"
                                         toType:@"Foreground"
                                            pid:42421
                               bundleIdentifier:@"com.test.snapzy"
                                           path:uiElemApp
                                          label:@"Snapzy"
                              doNotAddToRecents:NO
                                           atMs:1100.0];
    DKTile *transient = [model tileForBundleIdentifier:@"com.test.snapzy"];
    assert(transient != nil);
    assert(transient.pinned == NO);
    assert(transient.running == YES);
    assert(transient.launching == NO);
    assert(transient.bounceMode == DKBounceModeNone);
    assert(transient.processPID == 42421);
    assert(transient.kind == DKTileKindApplication);

    // Duplicate Foreground notification does not duplicate the Dock tile
    NSUInteger countBeforeDup = model.allTiles.count;
    [model handleApplicationTypeChangedFromType:@"UIElement"
                                         toType:@"Foreground"
                                            pid:42421
                               bundleIdentifier:@"com.test.snapzy"
                                           path:uiElemApp
                                          label:@"Snapzy"
                              doNotAddToRecents:NO
                                           atMs:1150.0];
    assert(model.allTiles.count == countBeforeDup);

    // Menu-bar app closes Settings -> Foreground -> UIElement: smoothly exits and NEVER pollutes Recents!
    [model handleApplicationTypeChangedFromType:@"Foreground"
                                         toType:@"UIElement"
                                            pid:42421
                               bundleIdentifier:@"com.test.snapzy"
                                           path:uiElemApp
                                          label:@"Snapzy"
                              doNotAddToRecents:NO
                                           atMs:1500.0];
    assert([model hasExitingTiles] == YES);
    assert([model pruneCompletedExitingTilesAtMs:2200.0] == YES);
    assert([model tileForBundleIdentifier:@"com.test.snapzy"] == nil);
    NSUInteger recentCount = 0;
    for (DKTile *t in model.allTiles) {
        if (t.kind == DKTileKindRecentApp) recentCount++;
    }
    assert(recentCount == 0);

    // 5. Pinned menu-bar app lights up indicator on Foreground and clears indicator on UIElement without removing tile
    DKTile *pinnedMenuApp = [model addFileURL:[NSURL fileURLWithPath:uiElemApp] atOverallIndex:0];
    assert(pinnedMenuApp != nil && pinnedMenuApp.pinned == YES);
    assert(pinnedMenuApp.running == NO);
    [model handleApplicationTypeChangedFromType:@"UIElement"
                                         toType:@"Foreground"
                                            pid:42422
                               bundleIdentifier:@"com.test.snapzy"
                                           path:uiElemApp
                                          label:@"Snapzy"
                              doNotAddToRecents:NO
                                           atMs:2500.0];
    assert(pinnedMenuApp.running == YES);
    assert(pinnedMenuApp.processPID == 42422);
    assert(pinnedMenuApp.bounceMode == DKBounceModeNone);
    [model handleApplicationTypeChangedFromType:@"Foreground"
                                         toType:@"UIElement"
                                            pid:42422
                               bundleIdentifier:@"com.test.snapzy"
                                           path:uiElemApp
                                          label:@"Snapzy"
                              doNotAddToRecents:NO
                                           atMs:2600.0];
    assert(pinnedMenuApp.running == NO);
    assert(pinnedMenuApp.processPID == 0);
    assert([model tileForBundleIdentifier:@"com.test.snapzy"] == pinnedMenuApp);

    // 6. App Group containing a menu-bar app lights up & clears running indicator cleanly
    assert([model removeTile:pinnedMenuApp]);
    DKTileRecord *grpRec = [[DKTileRecord alloc] init];
    grpRec.kind = DKTileKindApplication;
    grpRec.path = uiElemApp;
    grpRec.bundleIdentifier = @"com.test.snapzy";
    grpRec.label = @"Snapzy";
    DKTile *grp = [model createAppGroupNamed:@"Menu Bar Tools" withApps:@[grpRec] atPinnedIndex:0 style:DKAppGroupOpenStyleDefault];
    assert(grp != nil && grp.running == NO);
    [model handleApplicationTypeChangedFromType:@"UIElement"
                                         toType:@"Foreground"
                                            pid:42423
                               bundleIdentifier:@"com.test.snapzy"
                                           path:uiElemApp
                                          label:@"Snapzy"
                              doNotAddToRecents:NO
                                           atMs:2700.0];
    assert(grp.running == YES);
    [model handleApplicationTypeChangedFromType:@"Foreground"
                                         toType:@"UIElement"
                                            pid:42423
                               bundleIdentifier:@"com.test.snapzy"
                                           path:uiElemApp
                                          label:@"Snapzy"
                              doNotAddToRecents:NO
                                           atMs:2800.0];
    assert(grp.running == NO);

    [NSUserDefaults.standardUserDefaults removePersistentDomainForName:suite];
    printf("MenuBarAndDockLifecycleTests: ALL PASSED\n");
}

static void testTrashDropAndAntiTrashAppGroup(NSString *tempDir) {
    NSString *suite = [NSString stringWithFormat:@"com.dockclone.test.trash.%@", NSUUID.UUID.UUIDString];
    DKPreferences *prefs = [[DKPreferences alloc] initWithDomain:suite];
    [prefs populateFallbackDefaults];
    [prefs save];

    DKTrashMonitor *tm = [[DKTrashMonitor alloc] initWithTrashPath:[tempDir stringByAppendingPathComponent:@"EmptyTrash"] readSystemDockFlag:NO];
    DKDockModel *model = [[DKDockModel alloc] initWithPreferences:prefs trashMonitor:tm observeSystem:NO];
    DKActions *actions = [[DKActions alloc] initWithModel:model];

    // 1. Trash can NEVER be merged into or form an App Group
    DKTile *firstApp = nil;
    for (DKTile *t in model.allTiles) {
        if (t.kind == DKTileKindApplication && !t.isFinder) { firstApp = t; break; }
    }
    assert(firstApp != nil);
    assert(model.trashTile != nil);
    assert([model mergeTile:firstApp intoTargetTile:model.trashTile] == nil);
    assert([model mergeTile:model.trashTile intoTargetTile:firstApp] == nil);

    DKTileRecord *trashRec = [[DKTileRecord alloc] init];
    trashRec.kind = DKTileKindTrash;
    trashRec.label = @"Trash";
    trashRec.path = [NSHomeDirectory() stringByAppendingPathComponent:@".Trash"];
    DKTileRecord *appRec = [firstApp toRecord];
    DKTile *grp = [model createAppGroupNamed:@"Safe Group" withApps:@[appRec, trashRec] atPinnedIndex:0 style:DKAppGroupOpenStyleDefault];
    assert(grp != nil && grp.groupItems.count == 1);
    assert([model addAppRecord:trashRec toGroupTile:grp] == NO);
    assert(grp.groupItems.count == 1);
    assert([model mergeTile:model.trashTile intoTargetTile:grp] == nil);

    // 2. System/OS protected URL guards vs trashable user files & .app bundles
    assert([DKActions isProtectedTrashURL:[NSURL fileURLWithPath:@"/"]] == YES);
    assert([DKActions isProtectedTrashURL:[NSURL fileURLWithPath:@"/System/Applications/Safari.app"]] == YES);
    assert([DKActions isProtectedTrashURL:[NSURL fileURLWithPath:@"/Applications"]] == YES);
    assert([DKActions isProtectedTrashURL:[NSURL fileURLWithPath:[NSHomeDirectory() stringByAppendingPathComponent:@".Trash"]]] == YES);

    NSString *fakeFile = [tempDir stringByAppendingPathComponent:[NSString stringWithFormat:@"cove-trash-test-%@.txt", NSUUID.UUID.UUIDString]];
    NSString *fakeApp = [tempDir stringByAppendingPathComponent:[NSString stringWithFormat:@"CoveTrashDummy-%@.app", NSUUID.UUID.UUIDString]];
    [@"hello trash" writeToFile:fakeFile atomically:YES encoding:NSUTF8StringEncoding error:nil];
    [NSFileManager.defaultManager createDirectoryAtPath:[fakeApp stringByAppendingPathComponent:@"Contents"]
                            withIntermediateDirectories:YES attributes:nil error:nil];
    assert([DKActions isProtectedTrashURL:[NSURL fileURLWithPath:fakeFile]] == NO);
    assert([DKActions isProtectedTrashURL:[NSURL fileURLWithPath:fakeApp]] == NO);

    // Pin the fake app first so we also verify trashing removes its Dock tile!
    DKTile *pinnedFakeApp = [model addFileURL:[NSURL fileURLWithPath:fakeApp] atOverallIndex:1];
    assert(pinnedFakeApp != nil);

    // 3. Dropping both a regular file AND a .app bundle onto Trash moves them to Trash (confirmTrash:NO)
    NSURL *fileURL = [NSURL fileURLWithPath:fakeFile];
    NSURL *appURL = [NSURL fileURLWithPath:fakeApp];
    BOOL handled = [actions handleFileDrop:@[fileURL, appURL] ontoTile:model.trashTile confirmTrash:NO];
    assert(handled == YES);
    assert(![NSFileManager.defaultManager fileExistsAtPath:fakeFile]);
    assert(![NSFileManager.defaultManager fileExistsAtPath:fakeApp]);

    // Pump main run loop briefly so completion removes trashed pinned tile cleanly
    [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
    assert([model.allTiles indexOfObjectIdenticalTo:pinnedFakeApp] == NSNotFound);

    // Protected system URL dropped alone must be rejected cleanly
    assert([actions handleFileDrop:@[[NSURL fileURLWithPath:@"/System/Applications/Safari.app"]] ontoTile:model.trashTile confirmTrash:NO] == NO);

    // Clean up our two synthetic test files from ~/.Trash so user's Trash stays spotless
    NSString *userTrash = [NSHomeDirectory() stringByAppendingPathComponent:@".Trash"];
    for (NSString *base in @[fakeFile.lastPathComponent, fakeApp.lastPathComponent]) {
        NSString *trashed = [userTrash stringByAppendingPathComponent:base];
        if ([NSFileManager.defaultManager fileExistsAtPath:trashed]) {
            [NSFileManager.defaultManager removeItemAtPath:trashed error:nil];
        }
    }

    [NSUserDefaults.standardUserDefaults removePersistentDomainForName:suite];
    // Verify workspaces-auto-swoosh helper & SymbolicHotKey desktop mapping (1..16 -> 118..133)
    assert([DKActions symbolicHotKeyIDForDesktopIndex:1] == 118);
    assert([DKActions symbolicHotKeyIDForDesktopIndex:8] == 125);
    assert([DKActions symbolicHotKeyIDForDesktopIndex:16] == 133);
    assert([DKActions symbolicHotKeyIDForDesktopIndex:0] == -1);
    assert([DKActions symbolicHotKeyIDForDesktopIndex:17] == -1);
    (void)[DKActions systemAutoSwooshSpacesEnabled];

    // Verify 2-layer Dock Notch preference defaults & round-trip persistence
    NSString *hudSuite = [NSString stringWithFormat:@"com.dockclone.hudprefs.%@", NSUUID.UUID.UUIDString];
    DKPreferences *hp1 = [[DKPreferences alloc] initWithDomain:hudSuite];
    assert(hp1.showBezelHUD == YES);
    assert(hp1.bezelHUDInputAndCapsLock == YES);
    assert(hp1.bezelHUDBluetoothAndBattery == YES);
    assert(hp1.bezelHUDLiveMic == YES);
    assert(hp1.bezelHUDDownloadsActivity == YES);
    hp1.bezelHUDInputAndCapsLock = NO;
    hp1.bezelHUDLiveMic = NO;
    [hp1 save];
    DKPreferences *hp2 = [[DKPreferences alloc] initWithDomain:hudSuite];
    [hp2 load];
    assert(hp2.bezelHUDInputAndCapsLock == NO);
    assert(hp2.bezelHUDBluetoothAndBattery == YES);
    assert(hp2.bezelHUDLiveMic == NO);
    assert(hp2.bezelHUDDownloadsActivity == YES);
    [NSUserDefaults.standardUserDefaults removePersistentDomainForName:hudSuite];

    // 4. Realtime Trash monitoring across macOS 14-27 (TCC-denied chmod 0111 kernel metadata probe,
    //    live VNODE empty->full->empty transitions, stale com.apple.dock reconciliation & 14-27 icon assets)
    {
        NSString *rtTrash = [tempDir stringByAppendingPathComponent:[NSString stringWithFormat:@"rt-trash-%@", NSUUID.UUID.UUIDString]];
        NSFileManager *fm = NSFileManager.defaultManager;
        [fm createDirectoryAtPath:rtTrash withIntermediateDirectories:YES attributes:nil error:nil];

        // 4a. Kernel metadata probe (getattrlist ATTR_DIR_ENTRYCOUNT) on unreadable chmod 0111 directory (simulates no-FDA ~/.Trash)
        NSString *dsFile = [rtTrash stringByAppendingPathComponent:@".DS_Store"];
        NSString *locFile = [rtTrash stringByAppendingPathComponent:@".localized"];
        NSString *realFile = [rtTrash stringByAppendingPathComponent:@"deleted-photo.png"];

        BOOL readable = NO;
        chmod(rtTrash.fileSystemRepresentation, 0111);
        assert([DKTrashMonitor probeDirectoryHasTrashItemsAtPath:rtTrash readable:&readable] == NO && readable == YES);

        chmod(rtTrash.fileSystemRepresentation, 0700);
        [@"meta" writeToFile:dsFile atomically:YES encoding:NSUTF8StringEncoding error:nil];
        [@"loc" writeToFile:locFile atomically:YES encoding:NSUTF8StringEncoding error:nil];
        chmod(rtTrash.fileSystemRepresentation, 0111);
        assert([DKTrashMonitor probeDirectoryHasTrashItemsViaKernelMetadataAtPath:rtTrash readable:&readable] == NO && readable == YES);
        assert([DKTrashMonitor probeDirectoryHasTrashItemsAtPath:rtTrash readable:&readable] == NO && readable == YES);

        chmod(rtTrash.fileSystemRepresentation, 0700);
        [@"payload" writeToFile:realFile atomically:YES encoding:NSUTF8StringEncoding error:nil];
        chmod(rtTrash.fileSystemRepresentation, 0111);
        assert([DKTrashMonitor probeDirectoryHasTrashItemsViaKernelMetadataAtPath:rtTrash readable:&readable] == YES && readable == YES);
        assert([DKTrashMonitor probeDirectoryHasTrashItemsAtPath:rtTrash readable:&readable] == YES && readable == YES);

        chmod(rtTrash.fileSystemRepresentation, 0700);
        [fm removeItemAtPath:realFile error:nil];
        chmod(rtTrash.fileSystemRepresentation, 0111);
        assert([DKTrashMonitor probeDirectoryHasTrashItemsViaKernelMetadataAtPath:rtTrash readable:&readable] == NO && readable == YES);
        chmod(rtTrash.fileSystemRepresentation, 0700);

        // 4b. Reconciliation truth table: local beats stale com.apple.dock, yet fresh external rise still surfaces
        BOOL extOut = NO;
        // Local full beats stale dockPref=NO
        assert([DKTrashMonitor reconcileTrashFullWithLocalFull:YES allLocalReadable:YES hadLocalFullPrev:NO
                                                  dockPrefFull:NO dockPrefValid:YES prevDockPrefFull:NO prevDockPrefValid:YES
                                              prevExternalFull:NO outExternalFull:&extOut] == YES && extOut == NO);
        // Local just emptied (YES -> NO) beats stale dockPref=YES immediately (0ms!)
        assert([DKTrashMonitor reconcileTrashFullWithLocalFull:NO allLocalReadable:YES hadLocalFullPrev:YES
                                                  dockPrefFull:YES dockPrefValid:YES prevDockPrefFull:YES prevDockPrefValid:YES
                                              prevExternalFull:NO outExternalFull:&extOut] == NO && extOut == NO);
        // Cold start with verified empty local Trash ignores stale dockPref=YES
        assert([DKTrashMonitor reconcileTrashFullWithLocalFull:NO allLocalReadable:YES hadLocalFullPrev:NO
                                                  dockPrefFull:YES dockPrefValid:YES prevDockPrefFull:NO prevDockPrefValid:NO
                                              prevExternalFull:NO outExternalFull:&extOut] == NO && extOut == NO);
        // Fresh external/FileProvider Trash rise (dockPref NO -> YES while local empty) surfaces YES until dockPref clears
        assert([DKTrashMonitor reconcileTrashFullWithLocalFull:NO allLocalReadable:YES hadLocalFullPrev:NO
                                                  dockPrefFull:YES dockPrefValid:YES prevDockPrefFull:NO prevDockPrefValid:YES
                                              prevExternalFull:NO outExternalFull:&extOut] == YES && extOut == YES);
        assert([DKTrashMonitor reconcileTrashFullWithLocalFull:NO allLocalReadable:YES hadLocalFullPrev:NO
                                                  dockPrefFull:NO dockPrefValid:YES prevDockPrefFull:YES prevDockPrefValid:YES
                                              prevExternalFull:YES outExternalFull:&extOut] == NO && extOut == NO);
        // Unreadable local Trash falls back cleanly to com.apple.dock trash-full
        assert([DKTrashMonitor reconcileTrashFullWithLocalFull:NO allLocalReadable:NO hadLocalFullPrev:NO
                                                  dockPrefFull:YES dockPrefValid:YES prevDockPrefFull:NO prevDockPrefValid:NO
                                              prevExternalFull:NO outExternalFull:&extOut] == YES);

        // 4c. Live VNODE realtime delivery (empty -> full -> empty without manual refreshNow!)
        DKTrashMonitor *rtMon = [[DKTrashMonitor alloc] initWithTrashPath:rtTrash readSystemDockFlag:NO];
        __block NSMutableArray<NSNumber *> *transitions = [NSMutableArray array];
        rtMon.onChange = ^(BOOL isFull) {
            [transitions addObject:@(isFull)];
        };
        [rtMon start];
        assert(rtMon.isTrashFull == NO);
        assert(transitions.count == 1 && transitions.lastObject.boolValue == NO);

        // Drop a file into monitored Trash -> VNODE must flip to YES in realtime (< 300ms)
        [@"live item" writeToFile:realFile atomically:YES encoding:NSUTF8StringEncoding error:nil];
        NSDate *deadlineFull = [NSDate dateWithTimeIntervalSinceNow:0.5];
        while (!rtMon.isTrashFull && [deadlineFull timeIntervalSinceNow] > 0) {
            [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
        }
        assert(rtMon.isTrashFull == YES);
        assert(transitions.lastObject.boolValue == YES);

        // Empty monitored Trash (leaving .DS_Store & .localized) -> VNODE must flip to NO in realtime (< 300ms)
        [fm removeItemAtPath:realFile error:nil];
        NSDate *deadlineEmpty = [NSDate dateWithTimeIntervalSinceNow:0.5];
        while (rtMon.isTrashFull && [deadlineEmpty timeIntervalSinceNow] > 0) {
            [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
        }
        assert(rtMon.isTrashFull == NO);
        assert(transitions.lastObject.boolValue == NO);
        [rtMon stop];

        // 4d. Verify macOS 14/15 classic & macOS 26/27 Solarium Trash asset resolution across empty/full
        NSString *res14 = [tempDir stringByAppendingPathComponent:@"dock14-res"];
        NSString *res26 = [tempDir stringByAppendingPathComponent:@"dock26-res"];
        [fm createDirectoryAtPath:res14 withIntermediateDirectories:YES attributes:nil error:nil];
        [fm createDirectoryAtPath:res26 withIntermediateDirectories:YES attributes:nil error:nil];
        for (NSString *f in @[@"trashempty@2x.png", @"trashempty2@2x.png", @"trashfull@2x.png", @"trashfull2@2x.png"]) {
            [@"x" writeToFile:[res14 stringByAppendingPathComponent:f] atomically:YES encoding:NSUTF8StringEncoding error:nil];
        }
        for (NSString *f in @[@"s-trashempty@2x.png", @"s-trashempty2@2x.png", @"s-trashfull@2x.png", @"s-trashfull2@2x.png", @"s-trashfull-clear2@2x.png"]) {
            [@"x" writeToFile:[res26 stringByAppendingPathComponent:f] atomically:YES encoding:NSUTF8StringEncoding error:nil];
        }
        assert([[[DKTrashMonitor resolvedTrashIconPathInDirectory:res14 full:NO darkAppearance:NO] lastPathComponent] isEqualToString:@"trashempty@2x.png"]);
        assert([[[DKTrashMonitor resolvedTrashIconPathInDirectory:res14 full:YES darkAppearance:YES] lastPathComponent] isEqualToString:@"trashfull2@2x.png"]);
        assert([[[DKTrashMonitor resolvedTrashIconPathInDirectory:res26 full:NO darkAppearance:YES] lastPathComponent] isEqualToString:@"s-trashempty2@2x.png"]);
        assert([[[DKTrashMonitor resolvedTrashIconPathInDirectory:res26 full:YES darkAppearance:YES] lastPathComponent] isEqualToString:@"s-trashfull2@2x.png"]);
        assert([[[DKTrashMonitor resolvedTrashIconPathInDirectory:res26 full:YES style:DKIconAppearanceStyleClearDark darkAppearance:YES] lastPathComponent] isEqualToString:@"s-trashfull-clear2@2x.png"]);

        [fm removeItemAtPath:rtTrash error:nil];
        [fm removeItemAtPath:res14 error:nil];
        [fm removeItemAtPath:res26 error:nil];
    }

    printf("TrashDropAndAntiTrashAppGroupTests: ALL PASSED\n");
}

static void testMultiMonitorSpacePlanAndAutomationBridge(NSString *tempDir) {
    // 1. Multi-monitor Space-switch planning (scoped strictly per Display Identifier!)
    NSArray<NSDictionary *> *displays = @[
        @{
            @"Display Identifier": @"UUID-DISPLAY-PRIMARY",
            @"Current Space": @{ @"ManagedSpaceID": @(101) },
            @"Spaces": @[
                @{ @"ManagedSpaceID": @(101), @"type": @0 },
                @{ @"ManagedSpaceID": @(102), @"type": @0 },
                @{ @"ManagedSpaceID": @(103), @"type": @4 },
            ],
        },
        @{
            @"Display Identifier": @"UUID-DISPLAY-SECONDARY",
            @"Current Space": @{ @"ManagedSpaceID": @(202) },
            @"Spaces": @[
                @{ @"ManagedSpaceID": @(201), @"type": @0 },
                @{ @"ManagedSpaceID": @(202), @"type": @0 },
                @{ @"ManagedSpaceID": @(203), @"type": @0 },
                @{ @"ManagedSpaceID": @(204), @"type": @4 },
            ],
        },
    ];

    NSDictionary *planSecFS = [DKActions spaceSwitchPlanForDisplays:displays targetSpaceID:204];
    assert(planSecFS != nil);
    assert([planSecFS[@"displayIdentifier"] isEqualToString:@"UUID-DISPLAY-SECONDARY"]);
    assert([planSecFS[@"currentSlot"] integerValue] == 1);
    assert([planSecFS[@"targetSlot"] integerValue] == 3);
    assert([planSecFS[@"delta"] integerValue] == 2);
    assert([planSecFS[@"isFS"] boolValue] == YES);

    NSDictionary *planSecLeft = [DKActions spaceSwitchPlanForDisplays:displays targetSpaceID:201];
    assert(planSecLeft != nil);
    assert([planSecLeft[@"displayIdentifier"] isEqualToString:@"UUID-DISPLAY-SECONDARY"]);
    assert([planSecLeft[@"delta"] integerValue] == -1);
    assert([planSecLeft[@"desktopIndex"] integerValue] == 1);

    NSDictionary *planPriSame = [DKActions spaceSwitchPlanForDisplays:displays targetSpaceID:101];
    assert(planPriSame != nil);
    assert([planPriSame[@"displayIdentifier"] isEqualToString:@"UUID-DISPLAY-PRIMARY"]);
    assert([planPriSame[@"delta"] integerValue] == 0);

    assert([DKActions spaceSwitchPlanForDisplays:displays targetSpaceID:999] == nil);

    // Parked CGWindowIDs must be skipped by candidate window lookup
    NSSet<NSNumber *> *parked = [NSSet setWithObjects:@(4001), @(4002), nil];
    assert([DKActions shouldSkipCandidateWindowID:4001 parkedWindowIDs:parked] == YES);
    assert([DKActions shouldSkipCandidateWindowID:4003 parkedWindowIDs:parked] == NO);
    assert([DKActions shouldSkipCandidateWindowID:kCGNullWindowID parkedWindowIDs:parked] == YES);

    // 2. Strict cove:// URL parser validation
    DKCoveURLCommand *cProf = [DKCoveURLCommand parseURL:[NSURL URLWithString:@"cove://profile/set?name=Work"]];
    assert(cProf != nil && cProf.kind == DKCoveURLCommandProfileSet && [cProf.profileName isEqualToString:@"Work"]);

    DKCoveURLCommand *cDrop = [DKCoveURLCommand parseURL:[NSURL URLWithString:@"cove://dropshelf/add?path=%2Ftmp%2Fdemo%20file.txt"]];
    assert(cDrop != nil && cDrop.kind == DKCoveURLCommandDropShelfAdd && [cDrop.filePath isEqualToString:@"/tmp/demo file.txt"]);

    DKCoveURLCommand *cShield = [DKCoveURLCommand parseURL:[NSURL URLWithString:@"cove://privacy-shield?state=auto"]];
    assert(cShield != nil && cShield.kind == DKCoveURLCommandPrivacyShield && [cShield.privacyShieldState isEqualToString:@"auto"]);

    DKCoveURLCommand *cActClampHi = [DKCoveURLCommand parseURL:[NSURL URLWithString:@"cove://notch/activity?id=xcode.build&title=Building%20Cove&progress=1.8"]];
    assert(cActClampHi != nil && cActClampHi.kind == DKCoveURLCommandNotchActivity);
    assert([cActClampHi.activityID isEqualToString:@"xcode.build"]);
    assert([cActClampHi.activityTitle isEqualToString:@"Building Cove"]);
    assert(cActClampHi.hasActivityProgress == YES && fabsf(cActClampHi.activityProgress - 1.0f) < 1e-5f);
    assert(cActClampHi.clearActivity == NO);

    DKCoveURLCommand *cActClampLo = [DKCoveURLCommand parseURL:[NSURL URLWithString:@"cove://notch/activity?id=ci_1&title=Test&progress=-0.4"]];
    assert(cActClampLo != nil && cActClampLo.hasActivityProgress == YES && fabsf(cActClampLo.activityProgress - 0.0f) < 1e-5f);

    DKCoveURLCommand *cActClear = [DKCoveURLCommand parseURL:[NSURL URLWithString:@"cove://notch/activity?id=xcode.build&progress=clear"]];
    assert(cActClear != nil && cActClear.kind == DKCoveURLCommandNotchActivity && cActClear.clearActivity == YES);

    // Reject malformed schemes, path traversal, NUL bytes, invalid profile names, and invalid progress/states
    NSArray<NSString *> *badURLs = @[
        @"https://profile/set?name=Work",
        @"file:///etc/passwd",
        @"cove://profile/set?name=../../evil",
        @"cove://profile/set?name=bad/slash",
        @"cove://profile/set?name=",
        @"cove://dropshelf/add?path=%2Ftmp%2F..%2Fetc%2Fpasswd",
        @"cove://dropshelf/add?path=relative/file.txt",
        @"cove://dropshelf/add?path=%2Ftmp%2Fbad%00name.txt",
        @"cove://privacy-shield?state=invalid",
        @"cove://notch/activity?id=../bad&title=Hi",
        @"cove://notch/activity?id=ok&title=Hi&progress=NaN",
        @"cove://notch/activity?id=ok&title=Hi&progress=notanumber",
        @"cove://notch/activity?id=ok",
    ];
    for (NSString *raw in badURLs) {
        NSURL *u = [NSURL URLWithString:raw];
        assert([DKCoveURLCommand parseURL:u] == nil);
    }

    // 3. Named Dock Profiles persistence round-trip in isolated profiles.json
    NSString *suite = [NSString stringWithFormat:@"com.william.cove.prof-test.%@", NSUUID.UUID.UUIDString];
    [NSUserDefaults.standardUserDefaults removePersistentDomainForName:suite];
    NSString *profFile = [tempDir stringByAppendingPathComponent:@"profiles.json"];

    DKPreferences *p = [[DKPreferences alloc] initWithDomain:suite];
    p.showMessagesPill = YES;
    p.showMiniPlayer = YES;
    p.privacyShieldMode = DKPrivacyShieldModeOff;
    DKTileRecord *recA = [[DKTileRecord alloc] init];
    recA.kind = DKTileKindApplication;
    recA.path = @"/System/Applications/Notes.app";
    recA.bundleIdentifier = @"com.apple.Notes";
    recA.label = @"Notes";
    p.dockFinish = DKDockFinishMinecraft;
    p.persistentApps = @[recA];
    [p save];

    // Switch to built-in Presentation preset -> turns on Privacy Shield & hides Messages pill
    assert([p switchToProfileNamed:@"Presentation" atPath:profFile]);
    assert([p.activeProfileName isEqualToString:@"Presentation"]);
    assert(p.privacyShieldMode == DKPrivacyShieldModeAlwaysOn);
    assert(p.showMessagesPill == NO);

    // Save custom profile "Coding" with empty persistentApps and switch back to Default -> Default restored losslessly!
    p.persistentApps = @[];
    p.dockFinish = DKDockFinishDusk;
    assert([p saveCurrentStateAsProfileNamed:@"Coding" atPath:profFile]);
    assert([p.activeProfileName isEqualToString:@"Coding"]);
    assert([[p availableProfileNamesAtPath:profFile] containsObject:@"Coding"]);

    assert([p switchToProfileNamed:@"Default" atPath:profFile]);
    assert([p.activeProfileName isEqualToString:@"Default"]);
    assert(p.dockFinish == DKDockFinishMinecraft);
    assert(p.privacyShieldMode == DKPrivacyShieldModeOff);
    assert(p.showMessagesPill == YES);
    assert(p.persistentApps.count == 1);
    assert([p.persistentApps.firstObject.bundleIdentifier isEqualToString:@"com.apple.Notes"]);

    // Delete custom profile "Coding" succeeds; deleting "Default" is refused
    assert([p deleteProfileNamed:@"Default" atPath:profFile] == NO);
    assert([p deleteProfileNamed:@"Coding" atPath:profFile] == YES);
    assert(![[p availableProfileNamesAtPath:profFile] containsObject:@"Coding"]);

    [NSUserDefaults.standardUserDefaults removePersistentDomainForName:suite];
    printf("MultiMonitorSpacePlanAndAutomationBridgeTests: ALL PASSED\n");
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        NSString *dir = (argc > 1)
            ? [NSString stringWithUTF8String:argv[1]]
            : [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
        [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
        testPreferencesAndModel(dir);
        testImportedRecentsAndLauncher();
        testMenuBarAndDockLifecycle(dir);
        testTrashDropAndAntiTrashAppGroup(dir);
        testMultiMonitorSpacePlanAndAutomationBridge(dir);
    }
    return 0;
}
