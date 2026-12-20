#import <AppKit/AppKit.h>
#import <assert.h>
#import <stdio.h>
#import "DKPreferences.h"
#import "DKDockModel.h"
#import "DKActions.h"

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
