#import "DKActions.h"
#import <CoreServices/CoreServices.h>
#import <ApplicationServices/ApplicationServices.h>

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
    [menu addItem:[self itemWithTitle:NSLocalizedString(@"Import Layout from macOS Dock…", nil) tag:DKMenuCommandImportFromDock keyEquivalent:@"" alternate:NO]];
    [menu addItem:[self itemWithTitle:NSLocalizedString(@"Dock Settings…", nil) tag:DKMenuCommandDockSettings keyEquivalent:@"" alternate:NO]];
    [menu addItem:NSMenuItem.separatorItem];
    [menu addItem:[self itemWithTitle:NSLocalizedString(@"Quit DockClone", nil) tag:DKMenuCommandQuitDockClone keyEquivalent:@"" alternate:NO]];

    return menu;
}


@end
