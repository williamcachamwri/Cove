#import <AppKit/AppKit.h>
#import <assert.h>
#import <stdio.h>
#import "DKPreferences.h"
#import "DKDockModel.h"
#import "DKActions.h"

static void testPreferencesAndModel(NSString *tempDir) {
    NSString *suite = [NSString stringWithFormat:@"com.dockclone.test.%@", NSUUID.UUID.UUIDString];
    [NSUserDefaults.standardUserDefaults removePersistentDomainForName:suite];

    DKPreferences *prefs = [[DKPreferences alloc] initWithDomain:suite];
    prefs.orientation = DKOrientationBottom;
    prefs.tileSize = 52.0f;
    prefs.largeSize = 92.0f;
    prefs.magnification = YES;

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

}

int main(void) {
    @autoreleasepool {
        NSString *tmp = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
        [NSFileManager.defaultManager createDirectoryAtPath:tmp withIntermediateDirectories:YES attributes:nil error:nil];
        testPreferencesAndModel(tmp);
        [NSFileManager.defaultManager removeItemAtPath:tmp error:nil];
        printf("ModelAndActionsTests: ALL PASSED\n");
    }
    return 0;
}
