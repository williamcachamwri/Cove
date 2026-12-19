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


@end
