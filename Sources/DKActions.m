#import "DKActions.h"
#import "DKSystemObserver.h"
#import <CoreServices/CoreServices.h>
#import <ApplicationServices/ApplicationServices.h>
#import <signal.h>

static OSStatus DKSendFinderEmptyTrashAppleEvent(BOOL askConfirmation, CGDirectDisplayID displayID) {
    // Exact disassembly of Dock.app 0x100086e54 -> 0x100086b14:
    // Sends AppleEvent ('fndr', 'empt') to com.apple.finder with optional 'disp' param.
    // Normal click sets sendMode = kAENoReply | kAECanInteract (0x21) so Finder displays
    // its native macOS 27 Liquid Glass confirmation modal; Option-click omits kAECanInteract.
    const char *finderBundleID = "com.apple.finder";
    AEAddressDesc targetDesc = { typeNull, NULL };
    OSStatus err = AECreateDesc(typeApplicationBundleID, finderBundleID, (Size)strlen(finderBundleID), &targetDesc);
    if (err != noErr) {
        return err;
    }

    // Check TCC Automation permission before sending (prompts user once if undecided)
    OSStatus perm = AEDeterminePermissionToAutomateTarget(&targetDesc, 'fndr', 'empt', true);
    if (perm != noErr) {
        AEDisposeDesc(&targetDesc);
        return perm;
    }

    AppleEvent ae = { typeNull, NULL };
    err = AECreateAppleEvent('fndr', 'empt', &targetDesc, kAutoGenerateReturnID, kAnyTransactionID, &ae);
    AEDisposeDesc(&targetDesc);
    if (err != noErr) {
        return err;
    }

    if (displayID != kCGNullDirectDisplay) {
        uint32_t dispVal = (uint32_t)displayID;
        AEPutParamPtr(&ae, 'disp', 'magn', &dispVal, sizeof(dispVal));
    }

    // Match 0x100086e98..0x100086ea0 & 0x100086d88: kAENoReply (0x1) | (askConfirmation ? kAECanInteract (0x20) : 0)
    AESendMode mode = (AESendMode)(kAENoReply | (askConfirmation ? kAECanInteract : kAENeverInteract));
    AppleEvent reply = { typeNull, NULL };
    err = AESendMessage(&ae, &reply, mode, kAEDefaultTimeout);
    AEDisposeDesc(&ae);
    if (reply.descriptorType != typeNull) {
        AEDisposeDesc(&reply);
    }
    return err;
}

@interface DKActions ()
@property (nonatomic, strong, readwrite) DKDockModel *model;
@property (nonatomic, weak, nullable) DKTile *activeMenuTile;
@end

@implementation DKActions

- (instancetype)initWithModel:(DKDockModel *)model {
    self = [super init];
    if (self) {
        _model = model;
    }
    return self;
}

#pragma mark - Helpers

- (NSMenuItem *)itemWithTitle:(NSString *)title tag:(DKMenuCommand)tag keyEquivalent:(NSString *)key alternate:(BOOL)alt {
    NSMenuItem *it = [[NSMenuItem alloc] initWithTitle:title action:@selector(menuItemClicked:) keyEquivalent:key ?: @""];
    it.target = self;
    it.tag = (NSInteger)tag;
    if (alt) {
        it.alternate = YES;
        it.keyEquivalentModifierMask = NSEventModifierFlagOption;
    }
    return it;
}

- (void)menuItemClicked:(NSMenuItem *)sender {
    [self executeCommand:(DKMenuCommand)sender.tag forTile:self.activeMenuTile];
}

#pragma mark - Context Menus Matching DockMenus.plist (ev_89cc609d...)

- (NSMenu *)dockSettingsMenu {
    self.activeMenuTile = nil;
    DKPreferences *p = self.model.preferences;
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"Dock"];
    menu.autoenablesItems = NO;

    // 1009 / 1010: Turn Hiding On / Off
    [menu addItem:[self itemWithTitle:p.autohide
                                        ? NSLocalizedString(@"Turn Hiding Off", nil)
                                        : NSLocalizedString(@"Turn Hiding On", nil)
                                  tag:p.autohide ? DKMenuCommandTurnHidingOff : DKMenuCommandTurnHidingOn
                        keyEquivalent:@""
                            alternate:NO]];

    // 1011 / 1012: Turn Magnification On / Off
    [menu addItem:[self itemWithTitle:p.magnification
                                        ? NSLocalizedString(@"Turn Magnification Off", nil)
                                        : NSLocalizedString(@"Turn Magnification On", nil)
                                  tag:p.magnification ? DKMenuCommandTurnMagOff : DKMenuCommandTurnMagOn
                        keyEquivalent:@""
                            alternate:NO]];

    // 1013: Position on Screen -> 1018 Left, 1017 Bottom, 1019 Right
    NSMenuItem *posItem = [[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"Position on Screen", nil) action:nil keyEquivalent:@""];
    posItem.tag = DKMenuCommandPositionOnScreen;
    NSMenu *posSub = [[NSMenu alloc] initWithTitle:posItem.title];
    NSMenuItem *leftIt = [self itemWithTitle:NSLocalizedString(@"Left", nil) tag:DKMenuCommandPositionLeft keyEquivalent:@"" alternate:NO];
    leftIt.state = (p.orientation == DKOrientationLeft) ? NSControlStateValueOn : NSControlStateValueOff;
    NSMenuItem *botIt = [self itemWithTitle:NSLocalizedString(@"Bottom", nil) tag:DKMenuCommandPositionBottom keyEquivalent:@"" alternate:NO];
    botIt.state = (p.orientation == DKOrientationBottom) ? NSControlStateValueOn : NSControlStateValueOff;
    NSMenuItem *rightIt = [self itemWithTitle:NSLocalizedString(@"Right", nil) tag:DKMenuCommandPositionRight keyEquivalent:@"" alternate:NO];
    rightIt.state = (p.orientation == DKOrientationRight) ? NSControlStateValueOn : NSControlStateValueOff;
    [posSub addItem:leftIt];
    [posSub addItem:botIt];
    [posSub addItem:rightIt];
    posItem.submenu = posSub;
    [menu addItem:posItem];

    // 1029: Minimize Using -> 1030 Genie Effect, 1031 Scale Effect (+ Suck Effect)
    NSMenuItem *minItem = [[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"Minimize Using", nil) action:nil keyEquivalent:@""];
    minItem.tag = DKMenuCommandMinimizeUsing;
    NSMenu *minSub = [[NSMenu alloc] initWithTitle:minItem.title];
    NSMenuItem *genieIt = [self itemWithTitle:NSLocalizedString(@"Genie Effect", nil) tag:DKMenuCommandGenieEffect keyEquivalent:@"" alternate:NO];
    genieIt.state = (p.minimizeEffect == DKMinimizeEffectGenie) ? NSControlStateValueOn : NSControlStateValueOff;
    NSMenuItem *scaleIt = [self itemWithTitle:NSLocalizedString(@"Scale Effect", nil) tag:DKMenuCommandScaleEffect keyEquivalent:@"" alternate:NO];
    scaleIt.state = (p.minimizeEffect == DKMinimizeEffectScale) ? NSControlStateValueOn : NSControlStateValueOff;
    NSMenuItem *suckIt = [self itemWithTitle:NSLocalizedString(@"Suck Effect", nil) tag:DKMenuCommandSuckEffect keyEquivalent:@"" alternate:NO];
    suckIt.state = (p.minimizeEffect == DKMinimizeEffectSuck) ? NSControlStateValueOn : NSControlStateValueOff;
    [minSub addItem:genieIt];
    [minSub addItem:scaleIt];
    [minSub addItem:suckIt];
    minItem.submenu = minSub;
    [menu addItem:minItem];

    [menu addItem:NSMenuItem.separatorItem];

    // Extra toggles matching Dock Settings
    NSMenuItem *indIt = [self itemWithTitle:NSLocalizedString(@"Show Indicators for Open Applications", nil) tag:DKMenuCommandToggleIndicators keyEquivalent:@"" alternate:NO];
    indIt.state = p.showProcessIndicators ? NSControlStateValueOn : NSControlStateValueOff;
    [menu addItem:indIt];

    NSMenuItem *animIt = [self itemWithTitle:NSLocalizedString(@"Animate Opening Applications", nil) tag:DKMenuCommandToggleLaunchAnim keyEquivalent:@"" alternate:NO];
    animIt.state = p.launchAnimation ? NSControlStateValueOn : NSControlStateValueOff;
    [menu addItem:animIt];

    NSMenuItem *recIt = [self itemWithTitle:NSLocalizedString(@"Show Suggested and Recent Apps", nil) tag:DKMenuCommandToggleRecents keyEquivalent:@"" alternate:NO];
    recIt.state = p.showRecents ? NSControlStateValueOn : NSControlStateValueOff;
    [menu addItem:recIt];

    NSMenuItem *mpIt = [self itemWithTitle:NSLocalizedString(@"Show Mini Player in Dock", nil) tag:DKMenuCommandToggleMiniPlayer keyEquivalent:@"" alternate:NO];
    mpIt.state = p.showMiniPlayer ? NSControlStateValueOn : NSControlStateValueOff;
    [menu addItem:mpIt];

    NSMenuItem *msgIt = [self itemWithTitle:NSLocalizedString(@"Show Unread Messages Avatars", nil) tag:DKMenuCommandToggleMessagesPill keyEquivalent:@"" alternate:NO];
    msgIt.state = p.showMessagesPill ? NSControlStateValueOn : NSControlStateValueOff;
    [menu addItem:msgIt];

    NSMenuItem *prevIt = [self itemWithTitle:NSLocalizedString(@"Show Hover Window Previews", nil) tag:DKMenuCommandToggleWindowPreviews keyEquivalent:@"" alternate:NO];
    prevIt.state = p.showWindowPreviews ? NSControlStateValueOn : NSControlStateValueOff;
    [menu addItem:prevIt];

    NSMenuItem *shelfIt = [self itemWithTitle:NSLocalizedString(@"Show Drop Shelf on File Drag", nil) tag:DKMenuCommandToggleDropShelf keyEquivalent:@"" alternate:NO];
    shelfIt.state = p.showDropShelf ? NSControlStateValueOn : NSControlStateValueOff;
    [menu addItem:shelfIt];

    NSMenuItem *stackHoverIt = [self itemWithTitle:NSLocalizedString(@"Open Folder Stacks on Hover", nil) tag:DKMenuCommandToggleStackHover keyEquivalent:@"" alternate:NO];
    stackHoverIt.state = p.stackHoverToOpen ? NSControlStateValueOn : NSControlStateValueOff;
    [menu addItem:stackHoverIt];

    [menu addItem:NSMenuItem.separatorItem];
    if (!AXIsProcessTrusted()) {
        [menu addItem:[self itemWithTitle:NSLocalizedString(@"Enable Accessibility for Genie Minimize…", nil)
                                      tag:DKMenuCommandOpenAccessibility
                            keyEquivalent:@""
                                alternate:NO]];
    }
    if (!CGPreflightScreenCaptureAccess()) {
        [menu addItem:[self itemWithTitle:NSLocalizedString(@"Enable Screen Recording for Window Snapshots…", nil)
                                      tag:DKMenuCommandOpenScreenCapture
                            keyEquivalent:@""
                                alternate:NO]];
    }
    [menu addItem:[self itemWithTitle:NSLocalizedString(@"Add Spacer", nil) tag:DKMenuCommandAddSpacer keyEquivalent:@"" alternate:NO]];
    NSString *dlPath = [NSHomeDirectory() stringByAppendingPathComponent:@"Downloads"];
    BOOL hasDownloads = NO;
    for (DKTileRecord *rec in p.persistentOthers) {
        if ([rec.path isEqualToString:dlPath]) {
            hasDownloads = YES;
            break;
        }
    }
    if (!hasDownloads && [NSFileManager.defaultManager fileExistsAtPath:dlPath]) {
        [menu addItem:[self itemWithTitle:NSLocalizedString(@"Pin Downloads Stack", nil)
                                      tag:DKMenuCommandPinDownloadsStack
                            keyEquivalent:@""
                                alternate:NO]];
    }
    [menu addItem:[self itemWithTitle:NSLocalizedString(@"Import Layout from macOS Dock…", nil) tag:DKMenuCommandImportFromDock keyEquivalent:@"" alternate:NO]];
    [menu addItem:[self itemWithTitle:NSLocalizedString(@"Cove Settings…", nil) tag:DKMenuCommandOpenCoveSettings keyEquivalent:@"" alternate:NO]];
    [menu addItem:[self itemWithTitle:NSLocalizedString(@"Welcome Tour…", nil) tag:DKMenuCommandOpenOnboarding keyEquivalent:@"" alternate:NO]];
    [menu addItem:[self itemWithTitle:NSLocalizedString(@"System Dock Settings…", nil) tag:DKMenuCommandDockSettings keyEquivalent:@"" alternate:NO]];
    [menu addItem:NSMenuItem.separatorItem];
    [menu addItem:[self itemWithTitle:NSLocalizedString(@"Quit Cove", nil) tag:DKMenuCommandQuitDockClone keyEquivalent:@"" alternate:NO]];

    return menu;
}

- (BOOL)isTileNotResponding:(DKTile *)tile {
    if (!tile || (!tile.running && !tile.isFinder)) return NO;
    if (tile.notResponding) return YES;
    pid_t pid = tile.processPID;
    if (pid <= 0) {
        NSRunningApplication *app = [self runningAppForTile:tile];
        pid = app.processIdentifier;
    }
    return (pid > 0) ? [DKSystemObserver isProcessUnresponsiveForPID:pid] : NO;
}

- (NSMenu *)contextMenuForTile:(DKTile *)tile {
    self.activeMenuTile = tile;

    if (tile.kind == DKTileKindSeparator || tile.kind == DKTileKindRecentSeparator) {
        return [self dockSettingsMenu];
    }

    NSMenu *menu = [[NSMenu alloc] initWithTitle:tile.label ?: @""];
    menu.autoenablesItems = NO;

    if (tile.kind == DKTileKindSpacer) {
        [menu addItem:[self itemWithTitle:NSLocalizedString(@"Remove from Dock", nil) tag:DKMenuCommandRemoveFromDock keyEquivalent:@"" alternate:NO]];
        return menu;
    }

    if (tile.kind == DKTileKindTrash) {
        // Exact DockMenus.plist "trash": 1000 OPEN, 2000 sep, 1001 EMPTY_TRASH
        [menu addItem:[self itemWithTitle:NSLocalizedString(@"Open", nil) tag:DKMenuCommandOpen keyEquivalent:@"" alternate:NO]];
        [menu addItem:NSMenuItem.separatorItem];
        NSMenuItem *emptyIt = [self itemWithTitle:NSLocalizedString(@"Empty Trash", nil) tag:DKMenuCommandEmptyTrash keyEquivalent:@"" alternate:NO];
        emptyIt.enabled = self.model.trashMonitor.isTrashFull;
        [menu addItem:emptyIt];
        return menu;
    }

    if (tile.kind == DKTileKindAppGroup) {
        [menu addItem:[self itemWithTitle:NSLocalizedString(@"Open Group", nil) tag:DKMenuCommandOpenAppGroup keyEquivalent:@"" alternate:NO]];
        [menu addItem:NSMenuItem.separatorItem];

        NSMenuItem *styleHdr = [[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"Open Style", nil) action:nil keyEquivalent:@""];
        styleHdr.enabled = NO;
        [menu addItem:styleHdr];

        NSMenuItem *stDef = [self itemWithTitle:NSLocalizedString(@"Default Style", nil) tag:DKMenuCommandGroupStyleDefault keyEquivalent:@"" alternate:NO];
        stDef.state = (tile.groupStyle == DKAppGroupOpenStyleDefault) ? NSControlStateValueOn : NSControlStateValueOff;
        NSMenuItem *stGrid = [self itemWithTitle:NSLocalizedString(@"Glass Grid", nil) tag:DKMenuCommandGroupStyleGlassGrid keyEquivalent:@"" alternate:NO];
        stGrid.state = (tile.groupStyle == DKAppGroupOpenStyleGlassGrid) ? NSControlStateValueOn : NSControlStateValueOff;
        NSMenuItem *stArc = [self itemWithTitle:NSLocalizedString(@"Radial Arc", nil) tag:DKMenuCommandGroupStyleRadialArc keyEquivalent:@"" alternate:NO];
        stArc.state = (tile.groupStyle == DKAppGroupOpenStyleRadialArc) ? NSControlStateValueOn : NSControlStateValueOff;
        [menu addItem:stDef];
        [menu addItem:stGrid];
        [menu addItem:stArc];

        [menu addItem:NSMenuItem.separatorItem];
        [menu addItem:[self itemWithTitle:NSLocalizedString(@"Rename Group…", nil) tag:DKMenuCommandRenameAppGroup keyEquivalent:@"" alternate:NO]];
        [menu addItem:[self itemWithTitle:NSLocalizedString(@"Manage Groups in Settings…", nil) tag:DKMenuCommandEditAppGroups keyEquivalent:@"" alternate:NO]];
        [menu addItem:[self itemWithTitle:NSLocalizedString(@"Ungroup Apps to Dock", nil) tag:DKMenuCommandUngroupApps keyEquivalent:@"" alternate:NO]];
        [menu addItem:NSMenuItem.separatorItem];
        [menu addItem:[self itemWithTitle:NSLocalizedString(@"Remove from Dock", nil) tag:DKMenuCommandRemoveFromDock keyEquivalent:@"" alternate:NO]];
        return menu;
    }

    if (tile.kind == DKTileKindFolder) {
        // Exact DockMenus.plist "directory" template:
        // 3000 SORT_BY (3001..3006), 7000 DISPLAY_AS (7001..7002), 6000 SHOW_AS (6002..6001), 10000 OPTIONS, 1000 OPEN
        NSMenuItem *sortHdr = [[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"Sort by", nil) action:nil keyEquivalent:@""];
        sortHdr.enabled = NO;
        sortHdr.tag = DKMenuCommandSortHeader;
        [menu addItem:sortHdr];

        struct { NSString *title; DKMenuCommand cmd; DKStackSortBy sort; } sortRows[] = {
            { NSLocalizedString(@"Name", nil),          DKMenuCommandSortName,         DKStackSortByName },
            { NSLocalizedString(@"Date Added", nil),    DKMenuCommandSortDateAdded,    DKStackSortByDateAdded },
            { NSLocalizedString(@"Date Modified", nil), DKMenuCommandSortDateModified, DKStackSortByDateModified },
            { NSLocalizedString(@"Date Created", nil),  DKMenuCommandSortDateCreated,  DKStackSortByDateCreated },
            { NSLocalizedString(@"Kind", nil),          DKMenuCommandSortKind,         DKStackSortByKind },
        };
        for (size_t i = 0; i < sizeof(sortRows) / sizeof(sortRows[0]); ++i) {
            NSMenuItem *it = [self itemWithTitle:sortRows[i].title tag:sortRows[i].cmd keyEquivalent:@"" alternate:NO];
            it.state = (tile.sortBy == sortRows[i].sort) ? NSControlStateValueOn : NSControlStateValueOff;
            [menu addItem:it];
        }

        [menu addItem:NSMenuItem.separatorItem];
        NSMenuItem *dispHdr = [[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"Display as", nil) action:nil keyEquivalent:@""];
        dispHdr.enabled = NO;
        dispHdr.tag = DKMenuCommandDisplayAsHeader;
        [menu addItem:dispHdr];

        NSMenuItem *asFolder = [self itemWithTitle:NSLocalizedString(@"Folder", nil) tag:DKMenuCommandDisplayAsFolder keyEquivalent:@"" alternate:NO];
        asFolder.state = (tile.displayAs == DKStackDisplayAsFolder) ? NSControlStateValueOn : NSControlStateValueOff;
        NSMenuItem *asStack = [self itemWithTitle:NSLocalizedString(@"Stack", nil) tag:DKMenuCommandDisplayAsStack keyEquivalent:@"" alternate:NO];
        asStack.state = (tile.displayAs == DKStackDisplayAsStack) ? NSControlStateValueOn : NSControlStateValueOff;
        [menu addItem:asFolder];
        [menu addItem:asStack];

        [menu addItem:NSMenuItem.separatorItem];
        NSMenuItem *viewHdr = [[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"View content as", nil) action:nil keyEquivalent:@""];
        viewHdr.enabled = NO;
        viewHdr.tag = DKMenuCommandShowAsHeader;
        [menu addItem:viewHdr];

        struct { NSString *title; DKMenuCommand cmd; DKStackShowAs mode; } viewRows[] = {
            { NSLocalizedString(@"Fan", nil),       DKMenuCommandShowAsFan,       DKStackShowAsFan },
            { NSLocalizedString(@"Grid", nil),      DKMenuCommandShowAsGrid,      DKStackShowAsGrid },
            { NSLocalizedString(@"List", nil),      DKMenuCommandShowAsList,      DKStackShowAsList },
            { NSLocalizedString(@"Automatic", nil), DKMenuCommandShowAsAutomatic, DKStackShowAsAutomatic },
        };
        for (size_t i = 0; i < sizeof(viewRows) / sizeof(viewRows[0]); ++i) {
            NSMenuItem *it = [self itemWithTitle:viewRows[i].title tag:viewRows[i].cmd keyEquivalent:@"" alternate:NO];
            it.state = (tile.showAs == viewRows[i].mode) ? NSControlStateValueOn : NSControlStateValueOff;
            [menu addItem:it];
        }

        [menu addItem:NSMenuItem.separatorItem];
        NSMenuItem *optItem = [[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"Options", nil) action:nil keyEquivalent:@""];
        optItem.tag = DKMenuCommandOptions;
        NSMenu *optSub = [[NSMenu alloc] initWithTitle:optItem.title];
        [optSub addItem:[self itemWithTitle:NSLocalizedString(@"Remove from Dock", nil) tag:DKMenuCommandRemoveFromDock keyEquivalent:@"" alternate:NO]];
        [optSub addItem:[self itemWithTitle:NSLocalizedString(@"Show in Finder", nil) tag:DKMenuCommandShowInFinder keyEquivalent:@"" alternate:NO]];
        optItem.submenu = optSub;
        [menu addItem:optItem];

        [menu addItem:NSMenuItem.separatorItem];
        [menu addItem:[self itemWithTitle:[NSString stringWithFormat:NSLocalizedString(@"Open \"%@\"", nil), tile.label] tag:DKMenuCommandOpen keyEquivalent:@"" alternate:NO]];
        return menu;
    }

    if (tile.kind == DKTileKindMinimizedWindow) {
        [menu addItem:[self itemWithTitle:NSLocalizedString(@"Open", nil) tag:DKMenuCommandRestoreMinWindow keyEquivalent:@"" alternate:NO]];
        return menu;
    }

    if (tile.kind == DKTileKindFile || tile.kind == DKTileKindURL) {
        NSMenuItem *optItem = [[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"Options", nil) action:nil keyEquivalent:@""];
        optItem.tag = DKMenuCommandOptions;
        NSMenu *optSub = [[NSMenu alloc] initWithTitle:optItem.title];
        [optSub addItem:[self itemWithTitle:NSLocalizedString(@"Remove from Dock", nil) tag:DKMenuCommandRemoveFromDock keyEquivalent:@"" alternate:NO]];
        if (tile.kind == DKTileKindFile) {
            [optSub addItem:[self itemWithTitle:NSLocalizedString(@"Show in Finder", nil) tag:DKMenuCommandShowInFinder keyEquivalent:@"" alternate:NO]];
        }
        optItem.submenu = optSub;
        [menu addItem:optItem];
        [menu addItem:NSMenuItem.separatorItem];
        [menu addItem:[self itemWithTitle:NSLocalizedString(@"Open", nil) tag:DKMenuCommandOpen keyEquivalent:@"" alternate:NO]];
        return menu;
    }

    // Application / Process / Finder menus (matching DockMenus.plist "process", "fileapp", "finder-running")
    BOOL notResponding = [self isTileNotResponding:tile];

    if (tile.isFinder) {
        if (notResponding) {
            NSMenuItem *nr = [[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"Application Not Responding", nil) action:nil keyEquivalent:@""];
            nr.tag = DKMenuCommandAppNotResponding;
            nr.enabled = NO;
            [menu addItem:nr];
            [menu addItem:NSMenuItem.separatorItem];
        }
        [menu addItem:[self itemWithTitle:NSLocalizedString(@"Show All Windows", nil) tag:DKMenuCommandShowAllWindows keyEquivalent:@"" alternate:NO]];
        if (!notResponding) {
            [menu addItem:[self itemWithTitle:NSLocalizedString(@"Minimize", nil) tag:DKMenuCommandMinimizeWindow keyEquivalent:@"" alternate:NO]];
        }
        [menu addItem:[self itemWithTitle:NSLocalizedString(@"Hide", nil) tag:DKMenuCommandHide keyEquivalent:@"" alternate:NO]];
        [menu addItem:[self itemWithTitle:NSLocalizedString(@"Hide Others", nil) tag:DKMenuCommandHideOthers keyEquivalent:@"" alternate:YES]];
        // Exact Dock.app behavior: when Finder is not responding, promote Relaunch to a primary item (no Option key)
        [menu addItem:[self itemWithTitle:NSLocalizedString(@"Relaunch", nil) tag:DKMenuCommandForceQuitOrRelaunch keyEquivalent:@"" alternate:!notResponding]];
        return menu;
    }

    if (tile.running && notResponding) {
        // Exact DockMenus.plist "process" template (command 2002 + separator 2000)
        NSMenuItem *nr = [[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"Application Not Responding", nil) action:nil keyEquivalent:@""];
        nr.tag = DKMenuCommandAppNotResponding;
        nr.enabled = NO;
        [menu addItem:nr];
        [menu addItem:NSMenuItem.separatorItem];
    }

    // Options submenu (10000)
    NSMenuItem *optItem = [[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"Options", nil) action:nil keyEquivalent:@""];
    optItem.tag = DKMenuCommandOptions;
    NSMenu *optSub = [[NSMenu alloc] initWithTitle:optItem.title];
    if (tile.pinned) {
        [optSub addItem:[self itemWithTitle:NSLocalizedString(@"Remove from Dock", nil) tag:DKMenuCommandRemoveFromDock keyEquivalent:@"" alternate:NO]];
    } else {
        [optSub addItem:[self itemWithTitle:NSLocalizedString(@"Keep in Dock", nil) tag:DKMenuCommandKeepInDock keyEquivalent:@"" alternate:NO]];
    }
    [optSub addItem:[self itemWithTitle:NSLocalizedString(@"Show in Finder", nil) tag:DKMenuCommandShowInFinder keyEquivalent:@"" alternate:NO]];
    optItem.submenu = optSub;
    [menu addItem:optItem];
    [menu addItem:NSMenuItem.separatorItem];

    if (tile.running) {
        [menu addItem:[self itemWithTitle:NSLocalizedString(@"Show All Windows", nil) tag:DKMenuCommandShowAllWindows keyEquivalent:@"" alternate:NO]];
        if (!tile.hiddenApp && !notResponding) {
            [menu addItem:[self itemWithTitle:NSLocalizedString(@"Minimize", nil) tag:DKMenuCommandMinimizeWindow keyEquivalent:@"" alternate:NO]];
        }
        if (tile.hiddenApp) {
            [menu addItem:[self itemWithTitle:NSLocalizedString(@"Show", nil) tag:DKMenuCommandShow keyEquivalent:@"" alternate:NO]];
        } else {
            [menu addItem:[self itemWithTitle:NSLocalizedString(@"Hide", nil) tag:DKMenuCommandHide keyEquivalent:@"" alternate:NO]];
            [menu addItem:[self itemWithTitle:NSLocalizedString(@"Hide Others", nil) tag:DKMenuCommandHideOthers keyEquivalent:@"" alternate:YES]];
        }
        if (notResponding) {
            // Exact Dock.app behavior (0x100040c68..0x100040ca4): promote Force Quit (1024) directly, replacing Quit (1003)
            [menu addItem:[self itemWithTitle:NSLocalizedString(@"Force Quit", nil) tag:DKMenuCommandForceQuitOrRelaunch keyEquivalent:@"" alternate:NO]];
        } else {
            [menu addItem:[self itemWithTitle:NSLocalizedString(@"Quit", nil) tag:DKMenuCommandQuit keyEquivalent:@"" alternate:NO]];
            [menu addItem:[self itemWithTitle:NSLocalizedString(@"Force Quit", nil) tag:DKMenuCommandForceQuitOrRelaunch keyEquivalent:@"" alternate:YES]];
        }
    } else {
        [menu addItem:[self itemWithTitle:NSLocalizedString(@"Open", nil) tag:DKMenuCommandOpen keyEquivalent:@"" alternate:NO]];
    }

    return menu;
}

#pragma mark - Primary Click & File Drops

- (void)performPrimaryActionForTile:(DKTile *)tile modifierFlags:(NSEventModifierFlags)flags {
    if (!tile) return;

    // Command-Click reveals app/file/folder in Finder (matching Dock behavior)
    if ((flags & NSEventModifierFlagCommand) && tile.path.length > 0 && tile.kind != DKTileKindTrash) {
        [NSWorkspace.sharedWorkspace activateFileViewerSelectingURLs:@[[NSURL fileURLWithPath:tile.path]]];
        return;
    }

    if (tile.kind == DKTileKindFolder) {
        if ([self.delegate respondsToSelector:@selector(actions:didRequestShowFolderStack:)]) {
            [self.delegate actions:self didRequestShowFolderStack:tile];
        } else if (tile.path.length > 0) {
            [NSWorkspace.sharedWorkspace openURL:[NSURL fileURLWithPath:tile.path]];
        }
        return;
    }

    if (tile.kind == DKTileKindTrash) {
        [self executeCommand:DKMenuCommandOpen forTile:tile];
        return;
    }

    if (tile.kind == DKTileKindURL && tile.urlString.length > 0) {
        NSURL *u = [NSURL URLWithString:tile.urlString];
        if (u) [NSWorkspace.sharedWorkspace openURL:u];
        return;
    }

    if (tile.kind == DKTileKindFile && tile.path.length > 0) {
        [NSWorkspace.sharedWorkspace openURL:[NSURL fileURLWithPath:tile.path]];
        return;
    }

    if (tile.kind == DKTileKindAppGroup) {
        if ([self.delegate respondsToSelector:@selector(actions:didRequestShowAppGroup:)]) {
            [self.delegate actions:self didRequestShowAppGroup:tile];
        }
        return;
    }

    if (tile.kind == DKTileKindMinimizedWindow) {
        if ([self.delegate respondsToSelector:@selector(actions:didRequestRestoreMinimizedWindowForTile:modifierFlags:)]) {
            [self.delegate actions:self didRequestRestoreMinimizedWindowForTile:tile modifierFlags:flags];
        }
        return;
    }

    if (tile.kind == DKTileKindApplication || tile.kind == DKTileKindRecentApp) {
        if ([self.delegate respondsToSelector:@selector(actions:didRequestRestoreHiddenAppForTile:modifierFlags:)] &&
            [self.delegate actions:self didRequestRestoreHiddenAppForTile:tile modifierFlags:flags]) {
            return;
        }
        [self openOrActivateApplicationTile:tile];
    }
}

- (void)launchOrActivateAppRecord:(DKTileRecord *)record {
    if (!record) return;
    DKTile *tmp = [DKTile tileFromRecord:record];
    tmp.kind = DKTileKindApplication;
    if (tmp.bundleIdentifier.length > 0) {
        NSRunningApplication *app = [NSRunningApplication runningApplicationsWithBundleIdentifier:tmp.bundleIdentifier].firstObject;
        if (app && !app.isTerminated) {
            tmp.running = YES;
            tmp.processPID = app.processIdentifier;
        }
    }
    [self openOrActivateApplicationTile:tmp];
}

- (nullable NSRunningApplication *)runningAppForTile:(DKTile *)tile {
    if (tile.processPID > 0) {
        NSRunningApplication *a = [NSRunningApplication runningApplicationWithProcessIdentifier:tile.processPID];
        if (a && !a.isTerminated) return a;
    }
    if (tile.bundleIdentifier.length > 0) {
        NSArray<NSRunningApplication *> *list = [NSRunningApplication runningApplicationsWithBundleIdentifier:tile.bundleIdentifier];
        if (list.count > 0) return list.firstObject;
    }
    return nil;
}

static BOOL DKHasVisibleStandardWindowForPID(pid_t pid) {
    if (pid <= 0) return NO;
    CFArrayRef list = CGWindowListCopyWindowInfo(
        kCGWindowListOptionOnScreenOnly | kCGWindowListExcludeDesktopElements,
        kCGNullWindowID
    );
    if (!list) return NO;
    BOOL found = NO;
    NSArray<NSDictionary *> *wins = (__bridge NSArray<NSDictionary *> *)list;
    for (NSDictionary *w in wins) {
        if ([w[(id)kCGWindowOwnerPID] intValue] != pid) continue;
        if ([w[(id)kCGWindowLayer] integerValue] != 0) continue;
        if ([w[(id)kCGWindowAlpha] doubleValue] < 0.05) continue;
        CGRect b = CGRectZero;
        if (w[(id)kCGWindowBounds] &&
            CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)w[(id)kCGWindowBounds], &b) &&
            b.size.width >= 120.0 && b.size.height >= 80.0) {
            found = YES;
            break;
        }
    }
    CFRelease(list);
    return found;
}

static BOOL DKAXRaiseOrUnminimizeWindowForPID(pid_t pid, BOOL *outHasAnyVisibleWindow) {
    if (outHasAnyVisibleWindow) *outHasAnyVisibleWindow = NO;
    if (pid <= 0 || !AXIsProcessTrusted()) return NO;

    AXUIElementRef appEl = AXUIElementCreateApplication(pid);
    if (!appEl) return NO;
    AXUIElementSetMessagingTimeout(appEl, 0.08f);
    AXUIElementSetAttributeValue(appEl, kAXFrontmostAttribute, kCFBooleanTrue);

    // Fast path: check AXFocusedWindow / AXMainWindow first (avoids slow AXWindows enumeration on Finder)
    CFTypeRef fastWin = NULL;
    if (AXUIElementCopyAttributeValue(appEl, kAXFocusedWindowAttribute, &fastWin) != kAXErrorSuccess || !fastWin) {
        AXUIElementCopyAttributeValue(appEl, kAXMainWindowAttribute, &fastWin);
    }
    if (fastWin && CFGetTypeID(fastWin) == AXUIElementGetTypeID()) {
        AXUIElementRef axWin = (AXUIElementRef)fastWin;
        CFTypeRef minVal = NULL;
        BOOL isMin = NO;
        if (AXUIElementCopyAttributeValue(axWin, kAXMinimizedAttribute, &minVal) == kAXErrorSuccess && minVal) {
            if (CFGetTypeID(minVal) == CFBooleanGetTypeID()) {
                isMin = CFBooleanGetValue((CFBooleanRef)minVal);
            }
            CFRelease(minVal);
        }
        if (isMin) {
            AXUIElementSetAttributeValue(axWin, kAXMinimizedAttribute, kCFBooleanFalse);
        }
        AXUIElementPerformAction(axWin, kAXRaiseAction);
        if (outHasAnyVisibleWindow) *outHasAnyVisibleWindow = YES;
        CFRelease(fastWin);
        CFRelease(appEl);
        return YES;
    }
    if (fastWin) CFRelease(fastWin);

    // Fallback: inspect AXWindows to raise the first open window or unminimize if all are minimized
    CFTypeRef winsRef = NULL;
    BOOL raised = NO;
    if (AXUIElementCopyAttributeValue(appEl, kAXWindowsAttribute, &winsRef) == kAXErrorSuccess && winsRef) {
        if (CFGetTypeID(winsRef) == CFArrayGetTypeID()) {
            NSArray *wins = (__bridge NSArray *)winsRef;
            AXUIElementRef firstMinimized = NULL;
            for (id obj in wins) {
                AXUIElementRef axWin = (__bridge AXUIElementRef)obj;
                CFTypeRef minVal = NULL;
                BOOL isMin = NO;
                if (AXUIElementCopyAttributeValue(axWin, kAXMinimizedAttribute, &minVal) == kAXErrorSuccess && minVal) {
                    if (CFGetTypeID(minVal) == CFBooleanGetTypeID()) {
                        isMin = CFBooleanGetValue((CFBooleanRef)minVal);
                    }
                    CFRelease(minVal);
                }
                if (!isMin) {
                    AXUIElementPerformAction(axWin, kAXRaiseAction);
                    if (outHasAnyVisibleWindow) *outHasAnyVisibleWindow = YES;
                    raised = YES;
                    break;
                } else if (!firstMinimized) {
                    firstMinimized = axWin;
                }
            }
            if (!raised && firstMinimized) {
                AXUIElementSetAttributeValue(firstMinimized, kAXMinimizedAttribute, kCFBooleanFalse);
                AXUIElementPerformAction(firstMinimized, kAXRaiseAction);
                if (outHasAnyVisibleWindow) *outHasAnyVisibleWindow = YES;
                raised = YES;
            }
        }
        CFRelease(winsRef);
    }
    CFRelease(appEl);
    return raised;
}

- (void)openOrActivateApplicationTile:(DKTile *)tile {
    NSRunningApplication *running = [self runningAppForTile:tile];
    if (running) {
        if (tile.bounceMode != DKBounceModeNone &&
            [self.delegate respondsToSelector:@selector(actions:didRequestStopBounceForTile:)]) {
            [self.delegate actions:self didRequestStopBounceForTile:tile];
        }
        BOOL wasHidden = running.isHidden;
        if (wasHidden) {
            [running unhide];
        }
        // Cove's Dock is a non-activating accessory panel, so macOS 14+ cooperative activation
        // ignores plain activateWithOptions: unless NSApplicationActivateIgnoringOtherApps is set
        // and the target app's frontmost window is explicitly raised via Accessibility.
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
        [running activateWithOptions:(NSApplicationActivateAllWindows | NSApplicationActivateIgnoringOtherApps)];
#pragma clang diagnostic pop

        // Never stall Cove's main thread on Accessibility IPC for an unresponsive application
        if ([self isTileNotResponding:tile]) {
            return;
        }

        BOOL axRaised = NO;
        BOOL hasVisible = DKHasVisibleStandardWindowForPID(running.processIdentifier);
        BOOL axHasVisible = NO;
        axRaised = DKAXRaiseOrUnminimizeWindowForPID(running.processIdentifier, &axHasVisible);
        if (axHasVisible) hasVisible = YES;

        // Send reopen via NSWorkspace only when the app truly has no visible/raised window
        // (or non-Finder apps without Accessibility raise), so background apps ALWAYS come
        // forward cleanly while Finder never spawns or re-animates a duplicate window.
        BOOL isFinder = tile.isFinder || [running.bundleIdentifier isEqualToString:@"com.apple.finder"];
        if (!wasHidden && !hasVisible && !axRaised) {
            NSURL *appURL = running.bundleURL ?: (tile.path.length > 0 ? [NSURL fileURLWithPath:tile.path] : nil);
            if (appURL) {
                NSWorkspaceOpenConfiguration *cfg = [NSWorkspaceOpenConfiguration configuration];
                cfg.activates = YES;
                [NSWorkspace.sharedWorkspace openApplicationAtURL:appURL configuration:cfg completionHandler:nil];
            }
        } else if (!isFinder && !axRaised) {
            // Without Accessibility trust, NSWorkspace openApplicationAtURL ensures Space switch & window raise.
            NSURL *appURL = running.bundleURL ?: (tile.path.length > 0 ? [NSURL fileURLWithPath:tile.path] : nil);
            if (appURL) {
                NSWorkspaceOpenConfiguration *cfg = [NSWorkspaceOpenConfiguration configuration];
                cfg.activates = YES;
                [NSWorkspace.sharedWorkspace openApplicationAtURL:appURL configuration:cfg completionHandler:nil];
            }
        }
        return;
    }

    NSURL *appURL = (tile.path.length > 0)
        ? [NSURL fileURLWithPath:tile.path]
        : (tile.bundleIdentifier.length > 0 ? [NSWorkspace.sharedWorkspace URLForApplicationWithBundleIdentifier:tile.bundleIdentifier] : nil);
    if (!appURL) return;

    BOOL shouldBounce = self.model.preferences.launchAnimation && !tile.suppressesLaunchBounce;
    if (shouldBounce &&
        [self.delegate respondsToSelector:@selector(actions:didRequestBounceForTile:)]) {
        [self.delegate actions:self didRequestBounceForTile:tile];
    }

    NSWorkspaceOpenConfiguration *cfg = [NSWorkspaceOpenConfiguration configuration];
    cfg.activates = YES;
    __weak typeof(self) weakSelf = self;
    [NSWorkspace.sharedWorkspace openApplicationAtURL:appURL configuration:cfg completionHandler:^(NSRunningApplication * _Nullable app, NSError * _Nullable error) {
        (void)app;
        (void)error;
        if (!shouldBounce) return;
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) s = weakSelf;
            if (s && [s.delegate respondsToSelector:@selector(actions:didRequestStopBounceForTile:)]) {
                [s.delegate actions:s didRequestStopBounceForTile:tile];
            }
        });
    }];
}

- (BOOL)handleFileDrop:(NSArray<NSURL *> *)fileURLs ontoTile:(DKTile *)tile confirmTrash:(BOOL)confirmTrash {
    if (fileURLs.count == 0 || !tile) return NO;

    if (tile.kind == DKTileKindTrash) {
        if (confirmTrash) {
            NSAlert *alert = [[NSAlert alloc] init];
            alert.alertStyle = NSAlertStyleWarning;
            alert.messageText = NSLocalizedString(@"Move to Trash?", nil);
            alert.informativeText = [NSString stringWithFormat:NSLocalizedString(@"Move %lu item(s) to the Trash?", nil), (unsigned long)fileURLs.count];
            [alert addButtonWithTitle:NSLocalizedString(@"Move to Trash", nil)];
            [alert addButtonWithTitle:NSLocalizedString(@"Cancel", nil)];
            if ([alert runModal] != NSAlertFirstButtonReturn) {
                return NO;
            }
        }
        [NSWorkspace.sharedWorkspace recycleURLs:fileURLs completionHandler:^(NSDictionary<NSURL *, NSURL *> *newURLs, NSError * _Nullable error) {
            (void)newURLs;
            (void)error;
            dispatch_async(dispatch_get_main_queue(), ^{
                [self.model.trashMonitor refreshNow];
            });
        }];
        return YES;
    }

    if (tile.kind == DKTileKindApplication || tile.kind == DKTileKindRecentApp) {
        NSURL *appURL = (tile.path.length > 0)
            ? [NSURL fileURLWithPath:tile.path]
            : (tile.bundleIdentifier.length > 0 ? [NSWorkspace.sharedWorkspace URLForApplicationWithBundleIdentifier:tile.bundleIdentifier] : nil);
        if (!appURL) return NO;
        NSWorkspaceOpenConfiguration *cfg = [NSWorkspaceOpenConfiguration configuration];
        cfg.activates = YES;
        [NSWorkspace.sharedWorkspace openURLs:fileURLs withApplicationAtURL:appURL configuration:cfg completionHandler:nil];
        return YES;
    }

    if (tile.kind == DKTileKindFolder && tile.path.length > 0) {
        NSFileManager *fm = NSFileManager.defaultManager;
        BOOL anyMoved = NO;
        for (NSURL *src in fileURLs) {
            NSURL *dst = [[NSURL fileURLWithPath:tile.path] URLByAppendingPathComponent:src.lastPathComponent];
            if ([fm moveItemAtURL:src toURL:dst error:nil]) {
                anyMoved = YES;
            }
        }
        return anyMoved;
    }

    return NO;
}

#pragma mark - Execute Exact DockMenus.plist Commands

- (BOOL)executeCommand:(DKMenuCommand)command forTile:(nullable DKTile *)tile {
    DKPreferences *p = self.model.preferences;

    switch (command) {
        case DKMenuCommandOpen:
            if (!tile) return NO;
            if (tile.kind == DKTileKindTrash) {
                NSURL *trashURL = [NSURL fileURLWithPath:[NSHomeDirectory() stringByAppendingPathComponent:@".Trash"]];
                [NSWorkspace.sharedWorkspace openURL:trashURL];
                return YES;
            }
            if (tile.kind == DKTileKindFolder || tile.kind == DKTileKindFile) {
                if (tile.path.length > 0) {
                    [NSWorkspace.sharedWorkspace openURL:[NSURL fileURLWithPath:tile.path]];
                    return YES;
                }
                return NO;
            }
            if (tile.kind == DKTileKindURL && tile.urlString.length > 0) {
                NSURL *u = [NSURL URLWithString:tile.urlString];
                if (u) [NSWorkspace.sharedWorkspace openURL:u];
                return u != nil;
            }
            [self openOrActivateApplicationTile:tile];
            return YES;

        case DKMenuCommandEmptyTrash: {
            // Exact Dock.app 0x10002f40c -> 0x100086e54 behavior:
            // Option held -> empty without prompt; otherwise delegate to Finder ('fndr'/'empt')
            // so Finder presents its native Liquid Glass Empty Trash dialog.
            BOOL optionHeld = (NSEvent.modifierFlags & NSEventModifierFlagOption) != 0;
            BOOL askConfirm = !optionHeld;
            NSScreen *mainScreen = NSScreen.mainScreen ?: NSScreen.screens.firstObject;
            NSNumber *screenNum = mainScreen.deviceDescription[@"NSScreenNumber"];
            CGDirectDisplayID dispID = screenNum ? (CGDirectDisplayID)screenNum.unsignedIntValue : CGMainDisplayID();
            BOOL dark = self.model.darkAppearance;
            __weak typeof(self) weakSelf = self;

            dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
                OSStatus aeErr = DKSendFinderEmptyTrashAppleEvent(askConfirm, dispID);
                if (aeErr == noErr) {
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(400 * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
                        [weakSelf.model.trashMonitor refreshNow];
                    });
                    return;
                }
                // Fallback if Automation permission was denied: show native macOS 27 Liquid Glass
                // NSAlert matching Finder's Empty Trash modal word-for-word & icon-for-icon.
                dispatch_async(dispatch_get_main_queue(), ^{
                    __strong typeof(weakSelf) s = weakSelf;
                    if (!s) return;
                    BOOL proceed = !askConfirm;
                    if (askConfirm) {
                        NSAlert *alert = [[NSAlert alloc] init];
                        alert.alertStyle = NSAlertStyleInformational;
                        alert.icon = [DKTrashMonitor trashIconForFull:YES darkAppearance:dark];
                        alert.messageText = NSLocalizedString(@"Are you sure you want to permanently erase the items in the Trash?", nil);
                        alert.informativeText = NSLocalizedString(@"You can’t undo this action.", nil);
                        [alert addButtonWithTitle:NSLocalizedString(@"Empty Trash", nil)];
                        [alert addButtonWithTitle:NSLocalizedString(@"Cancel", nil)];
                        [NSApp activate];
                        proceed = ([alert runModal] == NSAlertFirstButtonReturn);
                    }
                    if (proceed) {
                        NSString *trashDir = [NSHomeDirectory() stringByAppendingPathComponent:@".Trash"];
                        NSFileManager *fm = NSFileManager.defaultManager;
                        NSArray<NSString *> *items = [fm contentsOfDirectoryAtPath:trashDir error:nil];
                        for (NSString *name in items) {
                            if ([name isEqualToString:@".DS_Store"] || [name isEqualToString:@".localized"]) continue;
                            [fm removeItemAtPath:[trashDir stringByAppendingPathComponent:name] error:nil];
                        }
                        [s.model.trashMonitor refreshNow];
                    }
                });
            });
            return YES;
        }

        case DKMenuCommandKeepInDock:
            return tile ? [self.model pinTile:tile] : NO;

        case DKMenuCommandRemoveFromDock:
            return tile ? [self.model removeTile:tile] : NO;

        case DKMenuCommandShowInFinder:
            if (tile.path.length > 0) {
                [NSWorkspace.sharedWorkspace activateFileViewerSelectingURLs:@[[NSURL fileURLWithPath:tile.path]]];
                return YES;
            }
            return NO;

        case DKMenuCommandHide: {
            NSRunningApplication *app = tile ? [self runningAppForTile:tile] : nil;
            return app ? [app hide] : NO;
        }

        case DKMenuCommandShow: {
            NSRunningApplication *app = tile ? [self runningAppForTile:tile] : nil;
            if (!app) return NO;
            [app unhide];
            [app activateWithOptions:NSApplicationActivateAllWindows];
            return YES;
        }

        case DKMenuCommandHideOthers: {
            NSRunningApplication *target = tile ? [self runningAppForTile:tile] : nil;
            for (NSRunningApplication *app in NSWorkspace.sharedWorkspace.runningApplications) {
                if (app.activationPolicy == NSApplicationActivationPolicyRegular &&
                    app.processIdentifier != target.processIdentifier &&
                    app.processIdentifier != NSProcessInfo.processInfo.processIdentifier) {
                    [app hide];
                }
            }
            if (target) [target activateWithOptions:NSApplicationActivateAllWindows];
            return YES;
        }

        case DKMenuCommandShowAllWindows: {
            NSRunningApplication *app = tile ? [self runningAppForTile:tile] : nil;
            if (!app) return NO;
            [app unhide];
            [app activateWithOptions:NSApplicationActivateAllWindows];
            return YES;
        }

        case DKMenuCommandQuit: {
            NSRunningApplication *app = tile ? [self runningAppForTile:tile] : nil;
            return app ? [app terminate] : NO;
        }

        case DKMenuCommandForceQuitOrRelaunch: {
            NSRunningApplication *app = tile ? [self runningAppForTile:tile] : nil;
            pid_t pid = app ? app.processIdentifier : (tile ? tile.processPID : 0);
            if (!app && pid <= 1) return NO;
            BOOL wasUnresp = tile ? [self isTileNotResponding:tile] : NO;
            BOOL ok = app ? [app forceTerminate] : NO;
            pid_t selfPID = NSProcessInfo.processInfo.processIdentifier;
            // Exact Dock.app _alreadyForceQuit escalation: if forceTerminate fails, or app is hung/already force-quit,
            // deliver SIGKILL directly so genuinely frozen processes exit immediately.
            if (pid > 1 && pid != selfPID && (!ok || wasUnresp || tile.alreadyForceQuit)) {
                kill(pid, SIGKILL);
                ok = YES;
            }
            if (tile) {
                tile.alreadyForceQuit = YES;
                tile.notResponding = NO;
            }
            if (tile.isFinder) {
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(300 * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
                    NSURL *fURL = [NSURL fileURLWithPath:@"/System/Library/CoreServices/Finder.app"];
                    [NSWorkspace.sharedWorkspace openApplicationAtURL:fURL configuration:[NSWorkspaceOpenConfiguration configuration] completionHandler:nil];
                });
            }
            return ok;
        }

        case DKMenuCommandTurnHidingOn:
            p.autohide = YES;
            [p save];
            if ([self.delegate respondsToSelector:@selector(actionsDidChangeDockPreferences:)]) [self.delegate actionsDidChangeDockPreferences:self];
            return YES;

        case DKMenuCommandTurnHidingOff:
            p.autohide = NO;
            [p save];
            if ([self.delegate respondsToSelector:@selector(actionsDidChangeDockPreferences:)]) [self.delegate actionsDidChangeDockPreferences:self];
            return YES;

        case DKMenuCommandTurnMagOn:
            p.magnification = YES;
            if (p.largeSize <= p.tileSize) {
                p.largeSize = fminf(DK_LARGE_SIZE_MAX, roundf(p.tileSize * 1.65f));
            }
            [p save];
            if ([self.delegate respondsToSelector:@selector(actionsDidChangeDockPreferences:)]) [self.delegate actionsDidChangeDockPreferences:self];
            return YES;

        case DKMenuCommandTurnMagOff:
            p.magnification = NO;
            [p save];
            if ([self.delegate respondsToSelector:@selector(actionsDidChangeDockPreferences:)]) [self.delegate actionsDidChangeDockPreferences:self];
            return YES;

        case DKMenuCommandPositionBottom:
            p.orientation = DKOrientationBottom;
            [p save];
            if ([self.delegate respondsToSelector:@selector(actionsDidChangeDockPreferences:)]) [self.delegate actionsDidChangeDockPreferences:self];
            return YES;

        case DKMenuCommandPositionLeft:
            p.orientation = DKOrientationLeft;
            [p save];
            if ([self.delegate respondsToSelector:@selector(actionsDidChangeDockPreferences:)]) [self.delegate actionsDidChangeDockPreferences:self];
            return YES;

        case DKMenuCommandPositionRight:
            p.orientation = DKOrientationRight;
            [p save];
            if ([self.delegate respondsToSelector:@selector(actionsDidChangeDockPreferences:)]) [self.delegate actionsDidChangeDockPreferences:self];
            return YES;

        case DKMenuCommandGenieEffect:
            p.minimizeEffect = DKMinimizeEffectGenie;
            [p save];
            return YES;

        case DKMenuCommandScaleEffect:
            p.minimizeEffect = DKMinimizeEffectScale;
            [p save];
            return YES;

        case DKMenuCommandSuckEffect:
            p.minimizeEffect = DKMinimizeEffectSuck;
            [p save];
            return YES;

        case DKMenuCommandRestoreMinWindow:
            if (!tile || tile.kind != DKTileKindMinimizedWindow) return NO;
            if ([self.delegate respondsToSelector:@selector(actions:didRequestRestoreMinimizedWindowForTile:modifierFlags:)]) {
                return [self.delegate actions:self didRequestRestoreMinimizedWindowForTile:tile modifierFlags:NSEvent.modifierFlags];
            }
            return NO;

        case DKMenuCommandMinimizeWindow:
            if (!tile) return NO;
            if ([self.delegate respondsToSelector:@selector(actions:didRequestMinimizeWindowForTile:)]) {
                [self.delegate actions:self didRequestMinimizeWindowForTile:tile];
                return YES;
            }
            return NO;

        case DKMenuCommandDockSettings:
            [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:@"x-apple.systempreferences:com.apple.Desktop-Settings.extension"]];
            return YES;

        case DKMenuCommandSortName:
        case DKMenuCommandSortDateAdded:
        case DKMenuCommandSortDateCreated:
        case DKMenuCommandSortDateModified:
        case DKMenuCommandSortKind:
            if (!tile || tile.kind != DKTileKindFolder) return NO;
            if (command == DKMenuCommandSortName) tile.sortBy = DKStackSortByName;
            else if (command == DKMenuCommandSortDateAdded) tile.sortBy = DKStackSortByDateAdded;
            else if (command == DKMenuCommandSortDateCreated) tile.sortBy = DKStackSortByDateCreated;
            else if (command == DKMenuCommandSortDateModified) tile.sortBy = DKStackSortByDateModified;
            else if (command == DKMenuCommandSortKind) tile.sortBy = DKStackSortByKind;
            [tile refreshIconForDarkAppearance:self.model.darkAppearance trashFull:self.model.trashMonitor.isTrashFull];
            [self.model rebuildFromPreferences];
            return YES;

        case DKMenuCommandDisplayAsFolder:
        case DKMenuCommandDisplayAsStack:
            if (!tile || tile.kind != DKTileKindFolder) return NO;
            tile.displayAs = (command == DKMenuCommandDisplayAsFolder) ? DKStackDisplayAsFolder : DKStackDisplayAsStack;
            [tile refreshIconForDarkAppearance:self.model.darkAppearance trashFull:self.model.trashMonitor.isTrashFull];
            return YES;

        case DKMenuCommandShowAsAutomatic:
        case DKMenuCommandShowAsFan:
        case DKMenuCommandShowAsGrid:
        case DKMenuCommandShowAsList:
            if (!tile || tile.kind != DKTileKindFolder) return NO;
            if (command == DKMenuCommandShowAsAutomatic) tile.showAs = DKStackShowAsAutomatic;
            else if (command == DKMenuCommandShowAsFan) tile.showAs = DKStackShowAsFan;
            else if (command == DKMenuCommandShowAsGrid) tile.showAs = DKStackShowAsGrid;
            else if (command == DKMenuCommandShowAsList) tile.showAs = DKStackShowAsList;
            return YES;

        case DKMenuCommandToggleIndicators:
            p.showProcessIndicators = !p.showProcessIndicators;
            [p save];
            if ([self.delegate respondsToSelector:@selector(actionsDidChangeDockPreferences:)]) [self.delegate actionsDidChangeDockPreferences:self];
            return YES;

        case DKMenuCommandToggleLaunchAnim:
            p.launchAnimation = !p.launchAnimation;
            [p save];
            return YES;

        case DKMenuCommandToggleRecents:
            p.showRecents = !p.showRecents;
            [p save];
            [self.model syncRunningApplications];
            return YES;

        case DKMenuCommandToggleMiniPlayer:
            p.showMiniPlayer = !p.showMiniPlayer;
            [p save];
            if ([self.delegate respondsToSelector:@selector(actionsDidChangeDockPreferences:)]) [self.delegate actionsDidChangeDockPreferences:self];
            return YES;

        case DKMenuCommandToggleMessagesPill:
            p.showMessagesPill = !p.showMessagesPill;
            [p save];
            if ([self.delegate respondsToSelector:@selector(actionsDidChangeDockPreferences:)]) [self.delegate actionsDidChangeDockPreferences:self];
            return YES;

        case DKMenuCommandToggleWindowPreviews:
            p.showWindowPreviews = !p.showWindowPreviews;
            [p save];
            if ([self.delegate respondsToSelector:@selector(actionsDidChangeDockPreferences:)]) [self.delegate actionsDidChangeDockPreferences:self];
            return YES;

        case DKMenuCommandToggleDropShelf:
            p.showDropShelf = !p.showDropShelf;
            [p save];
            if ([self.delegate respondsToSelector:@selector(actionsDidChangeDockPreferences:)]) [self.delegate actionsDidChangeDockPreferences:self];
            return YES;

        case DKMenuCommandToggleStackHover:
            p.stackHoverToOpen = !p.stackHoverToOpen;
            [p save];
            if ([self.delegate respondsToSelector:@selector(actionsDidChangeDockPreferences:)]) [self.delegate actionsDidChangeDockPreferences:self];
            return YES;

        case DKMenuCommandOpenCoveSettings:
            if ([self.delegate respondsToSelector:@selector(actionsDidRequestOpenSettings:)]) {
                [self.delegate actionsDidRequestOpenSettings:self];
            }
            return YES;

        case DKMenuCommandOpenOnboarding:
            if ([self.delegate respondsToSelector:@selector(actionsDidRequestOpenOnboarding:)]) {
                [self.delegate actionsDidRequestOpenOnboarding:self];
            }
            return YES;

        case DKMenuCommandAddSpacer:
            [self.model addSpacerSmall:NO inOthersSection:NO];
            return YES;

        case DKMenuCommandOpenAppGroup:
            if (tile && tile.kind == DKTileKindAppGroup &&
                [self.delegate respondsToSelector:@selector(actions:didRequestShowAppGroup:)]) {
                [self.delegate actions:self didRequestShowAppGroup:tile];
                return YES;
            }
            return NO;

        case DKMenuCommandGroupStyleDefault:
            return tile ? [self.model setOpenStyle:DKAppGroupOpenStyleDefault forGroupTile:tile] : NO;

        case DKMenuCommandGroupStyleGlassGrid:
            return tile ? [self.model setOpenStyle:DKAppGroupOpenStyleGlassGrid forGroupTile:tile] : NO;

        case DKMenuCommandGroupStyleRadialArc:
            return tile ? [self.model setOpenStyle:DKAppGroupOpenStyleRadialArc forGroupTile:tile] : NO;

        case DKMenuCommandUngroupApps:
            return tile ? [self.model ungroupTileToDock:tile] : NO;

        case DKMenuCommandRenameAppGroup: {
            if (!tile || tile.kind != DKTileKindAppGroup) return NO;
            NSAlert *alert = [[NSAlert alloc] init];
            alert.messageText = NSLocalizedString(@"Rename App Group", nil);
            alert.informativeText = NSLocalizedString(@"Choose a name for this Dock group.", nil);
            [alert addButtonWithTitle:NSLocalizedString(@"Save", nil)];
            [alert addButtonWithTitle:NSLocalizedString(@"Cancel", nil)];
            NSTextField *fld = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 0, 240, 24)];
            fld.stringValue = tile.label ?: @"";
            alert.accessoryView = fld;
            [NSApp activate];
            if ([alert runModal] == NSAlertFirstButtonReturn) {
                [self.model renameGroupTile:tile toName:fld.stringValue];
            }
            return YES;
        }

        case DKMenuCommandEditAppGroups:
            if ([self.delegate respondsToSelector:@selector(actionsDidRequestOpenAppGroupsSettings:)]) {
                [self.delegate actionsDidRequestOpenAppGroupsSettings:self];
            } else if ([self.delegate respondsToSelector:@selector(actionsDidRequestOpenSettings:)]) {
                [self.delegate actionsDidRequestOpenSettings:self];
            }
            return YES;

        case DKMenuCommandToggleFestiveFinder:
            p.festiveFinderIcon = !p.festiveFinderIcon;
            [p save];
            if ([self.delegate respondsToSelector:@selector(actionsDidChangeDockPreferences:)]) [self.delegate actionsDidChangeDockPreferences:self];
            return YES;

        case DKMenuCommandPinDownloadsStack: {
            NSString *dlPath = [NSHomeDirectory() stringByAppendingPathComponent:@"Downloads"];
            if ([NSFileManager.defaultManager fileExistsAtPath:dlPath]) {
                [self.model addFileURL:[NSURL fileURLWithPath:dlPath] atOverallIndex:self.model.allTiles.count];
            }
            return YES;
        }

        case DKMenuCommandImportFromDock: {
            NSAlert *alert = [[NSAlert alloc] init];
            alert.messageText = NSLocalizedString(@"Import Layout from macOS Dock?", nil);
            alert.informativeText = NSLocalizedString(@"This replaces Cove's pinned items with your current macOS Dock layout without modifying com.apple.dock.", nil);
            [alert addButtonWithTitle:NSLocalizedString(@"Import", nil)];
            [alert addButtonWithTitle:NSLocalizedString(@"Cancel", nil)];
            if ([alert runModal] == NSAlertFirstButtonReturn) {
                [p importFromSystemDockReplacingLayout:YES];
                [p save];
                [self.model rebuildFromPreferences];
                [self.model refreshAllIcons];
                if ([self.delegate respondsToSelector:@selector(actionsDidChangeDockPreferences:)]) {
                    [self.delegate actionsDidChangeDockPreferences:self];
                }
            }
            return YES;
        }

        case DKMenuCommandOpenAccessibility:
            [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:@"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"]];
            return YES;

        case DKMenuCommandOpenScreenCapture:
            CGRequestScreenCaptureAccess();
            [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:@"x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"]];
            return YES;

        case DKMenuCommandQuitDockClone:
            if ([self.delegate respondsToSelector:@selector(actionsDidRequestQuitApp:)]) {
                [self.delegate actionsDidRequestQuitApp:self];
            } else {
                [NSApp terminate:nil];
            }
            return YES;

        default:
            return NO;
    }
}

#pragma mark - Folder Sorting

+ (NSArray<NSURL *> *)sortedContentsOfFolderAtPath:(NSString *)path sortBy:(DKStackSortBy)sortBy {
    if (path.length == 0) return @[];
    NSURL *dirURL = [NSURL fileURLWithPath:path];
    NSArray<NSURL *> *urls = [NSFileManager.defaultManager
        contentsOfDirectoryAtURL:dirURL
      includingPropertiesForKeys:@[NSURLCreationDateKey, NSURLContentModificationDateKey, NSURLAddedToDirectoryDateKey, NSURLIsDirectoryKey]
                         options:NSDirectoryEnumerationSkipsHiddenFiles
                           error:nil];
    if (urls.count == 0) return @[];

    return [urls sortedArrayUsingComparator:^NSComparisonResult(NSURL *a, NSURL *b) {
        switch (sortBy) {
            case DKStackSortByName:
                return [a.lastPathComponent localizedStandardCompare:b.lastPathComponent];
            case DKStackSortByDateAdded: {
                NSDate *da = nil, *db = nil;
                [a getResourceValue:&da forKey:NSURLAddedToDirectoryDateKey error:nil];
                [b getResourceValue:&db forKey:NSURLAddedToDirectoryDateKey error:nil];
                NSComparisonResult r = [db compare:da ?: NSDate.distantPast];
                return r != NSOrderedSame ? r : [a.lastPathComponent localizedStandardCompare:b.lastPathComponent];
            }
            case DKStackSortByDateModified: {
                NSDate *da = nil, *db = nil;
                [a getResourceValue:&da forKey:NSURLContentModificationDateKey error:nil];
                [b getResourceValue:&db forKey:NSURLContentModificationDateKey error:nil];
                NSComparisonResult r = [db compare:da ?: NSDate.distantPast];
                return r != NSOrderedSame ? r : [a.lastPathComponent localizedStandardCompare:b.lastPathComponent];
            }
            case DKStackSortByDateCreated: {
                NSDate *da = nil, *db = nil;
                [a getResourceValue:&da forKey:NSURLCreationDateKey error:nil];
                [b getResourceValue:&db forKey:NSURLCreationDateKey error:nil];
                NSComparisonResult r = [db compare:da ?: NSDate.distantPast];
                return r != NSOrderedSame ? r : [a.lastPathComponent localizedStandardCompare:b.lastPathComponent];
            }
            case DKStackSortByKind: {
                NSComparisonResult r = [a.pathExtension localizedCaseInsensitiveCompare:b.pathExtension];
                return r != NSOrderedSame ? r : [a.lastPathComponent localizedStandardCompare:b.lastPathComponent];
            }
        }
        return NSOrderedSame;
    }];
}

@end
