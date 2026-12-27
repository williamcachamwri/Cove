#import "DKActions.h"
#import "DKAppMenuProvider.h"
#import "DKSystemObserver.h"
#import <AudioToolbox/AudioToolbox.h>
#import <CoreServices/CoreServices.h>
#import <CoreGraphics/CoreGraphics.h>
#import <ApplicationServices/ApplicationServices.h>
#import <dlfcn.h>
#import <os/lock.h>
#import <signal.h>

typedef AXError (*DKActionAXGetWindowFn)(AXUIElementRef element, CGWindowID *windowID);

static NSURL * _Nullable DKResolveURLForTile(DKTile *tile) {
    if (!tile) return nil;
    if (tile.path.length > 0) {
        return [NSURL fileURLWithPath:tile.path];
    }
    if (tile.bundleIdentifier.length > 0) {
        return [NSWorkspace.sharedWorkspace URLForApplicationWithBundleIdentifier:tile.bundleIdentifier];
    }
    if (tile.running && tile.processPID > 0) {
        NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:tile.processPID];
        if (app.bundleURL) return app.bundleURL;
    }
    return nil;
}

static NSString * _Nullable DKCanonicalFilePath(NSURL * _Nullable url) {
    if (!url || !url.isFileURL) return nil;
    return [url.URLByStandardizingPath.URLByResolvingSymlinksInPath path];
}

typedef CFTypeRef (*DKLSSharedFileListCreateFn)(CFAllocatorRef allocator, CFStringRef listType, CFTypeRef listOptions);
typedef CFArrayRef (*DKLSSharedFileListCopySnapshotFn)(CFTypeRef list, UInt32 *outSeed);
typedef CFURLRef (*DKLSSharedFileListItemCopyResolvedURLFn)(CFTypeRef item, UInt32 flags, CFErrorRef *error);
typedef CFTypeRef (*DKLSSharedFileListInsertItemURLFn)(CFTypeRef list, CFTypeRef insertAfter, CFStringRef displayName, CFTypeRef iconRef, CFURLRef url, CFDictionaryRef propertiesToSet, CFArrayRef propertiesToClear);
typedef OSStatus (*DKLSSharedFileListItemRemoveFn)(CFTypeRef list, CFTypeRef item);

static BOOL DKPerformNativeAppExposeForBundleID(NSString * _Nullable bundleID, pid_t pid) {
    if (!AXIsProcessTrusted()) return NO;
    NSString *targetName = nil;
    if (pid > 0) {
        NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
        targetName = app.localizedName;
    }
    if (targetName.length == 0 && bundleID.length > 0) {
        NSRunningApplication *app = [NSRunningApplication runningApplicationsWithBundleIdentifier:bundleID].firstObject;
        targetName = app.localizedName;
    }
    if (targetName.length == 0) return NO;

    NSRunningApplication *dockApp = [NSRunningApplication runningApplicationsWithBundleIdentifier:@"com.apple.dock"].firstObject;
    if (!dockApp) return NO;

    AXUIElementRef dockEl = AXUIElementCreateApplication(dockApp.processIdentifier);
    if (!dockEl) return NO;
    AXUIElementSetMessagingTimeout(dockEl, 0.12f);

    BOOL performed = NO;
    CFTypeRef childrenVal = NULL;
    if (AXUIElementCopyAttributeValue(dockEl, kAXChildrenAttribute, &childrenVal) == kAXErrorSuccess && childrenVal) {
        if (CFGetTypeID(childrenVal) == CFArrayGetTypeID()) {
            CFArrayRef children = (CFArrayRef)childrenVal;
            for (CFIndex c = 0; c < CFArrayGetCount(children) && !performed; ++c) {
                AXUIElementRef listEl = (AXUIElementRef)CFArrayGetValueAtIndex(children, c);
                CFTypeRef itemsVal = NULL;
                if (AXUIElementCopyAttributeValue(listEl, kAXChildrenAttribute, &itemsVal) != kAXErrorSuccess || !itemsVal) continue;
                if (CFGetTypeID(itemsVal) == CFArrayGetTypeID()) {
                    CFArrayRef items = (CFArrayRef)itemsVal;
                    for (CFIndex i = 0; i < CFArrayGetCount(items); ++i) {
                        AXUIElementRef item = (AXUIElementRef)CFArrayGetValueAtIndex(items, i);
                        CFTypeRef subroleVal = NULL;
                        BOOL isAppItem = NO;
                        if (AXUIElementCopyAttributeValue(item, kAXSubroleAttribute, &subroleVal) == kAXErrorSuccess && subroleVal) {
                            if (CFGetTypeID(subroleVal) == CFStringGetTypeID()) {
                                isAppItem = [(__bridge NSString *)subroleVal isEqualToString:@"AXApplicationDockItem"];
                            }
                            CFRelease(subroleVal);
                        }
                        if (!isAppItem) continue;

                        BOOL matches = NO;
                        CFTypeRef urlVal = NULL;
                        if (bundleID.length > 0 && AXUIElementCopyAttributeValue(item, kAXURLAttribute, &urlVal) == kAXErrorSuccess && urlVal) {
                            NSURL *u = nil;
                            if (CFGetTypeID(urlVal) == CFURLGetTypeID()) {
                                u = (__bridge NSURL *)urlVal;
                            } else if (CFGetTypeID(urlVal) == CFStringGetTypeID()) {
                                u = [NSURL URLWithString:(__bridge NSString *)urlVal];
                            }
                            if (u.isFileURL) {
                                NSBundle *b = [NSBundle bundleWithURL:u];
                                if (b.bundleIdentifier && [b.bundleIdentifier isEqualToString:bundleID]) {
                                    matches = YES;
                                }
                            }
                            CFRelease(urlVal);
                        }
                        if (!matches) {
                            CFTypeRef titleVal = NULL;
                            if (AXUIElementCopyAttributeValue(item, kAXTitleAttribute, &titleVal) == kAXErrorSuccess && titleVal) {
                                if (CFGetTypeID(titleVal) == CFStringGetTypeID()) {
                                    matches = [(__bridge NSString *)titleVal isEqualToString:targetName];
                                }
                                CFRelease(titleVal);
                            }
                        }
                        if (matches) {
                            // Exact Dock.app AX action for DockMenus.plist cmd 1043 (SHOW_ALL_WINDOWS)
                            if (AXUIElementPerformAction(item, CFSTR("AXExposeShowAllWindows")) == kAXErrorSuccess) {
                                performed = YES;
                                break;
                            }
                        }
                    }
                }
                CFRelease(itemsVal);
            }
        }
        CFRelease(childrenVal);
    }
    CFRelease(dockEl);
    return performed;
}

static BOOL DKIsAppURLInLoginItems(NSURL * _Nullable appURL) {
    NSString *targetPath = DKCanonicalFilePath(appURL);
    if (targetPath.length == 0) return NO;

    DKLSSharedFileListCreateFn createFn = (DKLSSharedFileListCreateFn)dlsym(RTLD_DEFAULT, "LSSharedFileListCreate");
    DKLSSharedFileListCopySnapshotFn snapFn = (DKLSSharedFileListCopySnapshotFn)dlsym(RTLD_DEFAULT, "LSSharedFileListCopySnapshot");
    DKLSSharedFileListItemCopyResolvedURLFn resFn = (DKLSSharedFileListItemCopyResolvedURLFn)dlsym(RTLD_DEFAULT, "LSSharedFileListItemCopyResolvedURL");
    CFStringRef *listKeyPtr = (CFStringRef *)dlsym(RTLD_DEFAULT, "kLSSharedFileListSessionLoginItems");
    if (!createFn || !snapFn || !resFn || !listKeyPtr || !*listKeyPtr) return NO;

    CFTypeRef list = createFn(kCFAllocatorDefault, *listKeyPtr, NULL);
    if (!list) return NO;

    BOOL found = NO;
    UInt32 seed = 0;
    CFArrayRef items = snapFn(list, &seed);
    if (items) {
        for (CFIndex i = 0; i < CFArrayGetCount(items); ++i) {
            CFTypeRef item = CFArrayGetValueAtIndex(items, i);
            CFURLRef u = resFn(item, 0x3u, NULL);
            if (u) {
                NSString *cand = DKCanonicalFilePath((__bridge NSURL *)u);
                CFRelease(u);
                if (cand && [cand isEqualToString:targetPath]) {
                    found = YES;
                    break;
                }
            }
        }
        CFRelease(items);
    }
    CFRelease(list);
    return found;
}

static BOOL DKSetAppURLInLoginItems(NSURL * _Nullable appURL, BOOL enabled) {
    NSString *targetPath = DKCanonicalFilePath(appURL);
    if (targetPath.length == 0 || !appURL) return NO;

    DKLSSharedFileListCreateFn createFn = (DKLSSharedFileListCreateFn)dlsym(RTLD_DEFAULT, "LSSharedFileListCreate");
    DKLSSharedFileListCopySnapshotFn snapFn = (DKLSSharedFileListCopySnapshotFn)dlsym(RTLD_DEFAULT, "LSSharedFileListCopySnapshot");
    DKLSSharedFileListItemCopyResolvedURLFn resFn = (DKLSSharedFileListItemCopyResolvedURLFn)dlsym(RTLD_DEFAULT, "LSSharedFileListItemCopyResolvedURL");
    DKLSSharedFileListInsertItemURLFn insertFn = (DKLSSharedFileListInsertItemURLFn)dlsym(RTLD_DEFAULT, "LSSharedFileListInsertItemURL");
    DKLSSharedFileListItemRemoveFn removeFn = (DKLSSharedFileListItemRemoveFn)dlsym(RTLD_DEFAULT, "LSSharedFileListItemRemove");
    CFStringRef *listKeyPtr = (CFStringRef *)dlsym(RTLD_DEFAULT, "kLSSharedFileListSessionLoginItems");
    CFTypeRef *lastPtr = (CFTypeRef *)dlsym(RTLD_DEFAULT, "kLSSharedFileListItemLast");
    if (!createFn || !snapFn || !resFn || !insertFn || !removeFn || !listKeyPtr || !*listKeyPtr) return NO;

    CFTypeRef list = createFn(kCFAllocatorDefault, *listKeyPtr, NULL);
    if (!list) return NO;

    BOOL ok = NO;
    UInt32 seed = 0;
    CFArrayRef items = snapFn(list, &seed);
    CFTypeRef matchingItem = NULL;
    if (items) {
        for (CFIndex i = 0; i < CFArrayGetCount(items); ++i) {
            CFTypeRef item = CFArrayGetValueAtIndex(items, i);
            CFURLRef u = resFn(item, 0x3u, NULL);
            if (u) {
                NSString *cand = DKCanonicalFilePath((__bridge NSURL *)u);
                CFRelease(u);
                if (cand && [cand isEqualToString:targetPath]) {
                    matchingItem = CFRetain(item);
                    break;
                }
            }
        }
        CFRelease(items);
    }

    if (enabled) {
        if (matchingItem) {
            ok = YES;
        } else if (lastPtr && *lastPtr) {
            CFTypeRef inserted = insertFn(list, *lastPtr, NULL, NULL, (__bridge CFURLRef)appURL, NULL, NULL);
            if (inserted) {
                CFRelease(inserted);
                ok = YES;
            }
        }
    } else {
        if (matchingItem) {
            ok = (removeFn(list, matchingItem) == noErr);
        } else {
            ok = YES;
        }
    }

    if (matchingItem) CFRelease(matchingItem);
    CFRelease(list);
    return ok;
}

static NSArray<NSURL *> *DKRecentDocumentURLsForBundleID(NSString * _Nullable bundleID, NSUInteger maxCount) {
    if (bundleID.length == 0 || maxCount == 0) return @[];

    DKLSSharedFileListCreateFn createFn = (DKLSSharedFileListCreateFn)dlsym(RTLD_DEFAULT, "LSSharedFileListCreate");
    DKLSSharedFileListCopySnapshotFn snapFn = (DKLSSharedFileListCopySnapshotFn)dlsym(RTLD_DEFAULT, "LSSharedFileListCopySnapshot");
    DKLSSharedFileListItemCopyResolvedURLFn resFn = (DKLSSharedFileListItemCopyResolvedURLFn)dlsym(RTLD_DEFAULT, "LSSharedFileListItemCopyResolvedURL");
    CFStringRef *recentKeyPtr = (CFStringRef *)dlsym(RTLD_DEFAULT, "kLSSharedFileListApplicationRecentDocuments");
    if (!createFn || !snapFn || !resFn || !recentKeyPtr || !*recentKeyPtr) return @[];

    // First try LSSharedFileList with bundle identifier options
    CFTypeRef list = createFn(kCFAllocatorDefault, *recentKeyPtr, (__bridge CFStringRef)bundleID);
    NSMutableArray<NSURL *> *urls = [NSMutableArray array];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    if (list) {
        UInt32 seed = 0;
        CFArrayRef items = snapFn(list, &seed);
        if (items) {
            for (CFIndex i = 0; i < CFArrayGetCount(items) && urls.count < maxCount; ++i) {
                CFTypeRef item = CFArrayGetValueAtIndex(items, i);
                CFURLRef u = resFn(item, 0x3u, NULL);
                if (!u) continue;
                NSURL *url = (__bridge_transfer NSURL *)u;
                NSString *path = url.path;
                if (url.isFileURL && path.length > 0 && ![seen containsObject:path] &&
                    [NSFileManager.defaultManager fileExistsAtPath:path]) {
                    [seen addObject:path];
                    [urls addObject:url];
                }
            }
            CFRelease(items);
        }
        CFRelease(list);
    }

    // Fallback: macOS .sfl3 / .sfl4 SharedFileList is managed by sharedfilelistd;
    // when LSSharedFileList returns empty (common on macOS 26 for sandboxed apps),
    // inspect the app's own sfl plist safely only for file URL bookmarks if present.
    if (urls.count == 0) {
        NSString *sflDir = [NSHomeDirectory() stringByAppendingPathComponent:
            @"Library/Application Support/com.apple.sharedfilelist/com.apple.LSSharedFileList.ApplicationRecentDocuments"];
        NSArray<NSString *> *candidates = @[
            [bundleID.lowercaseString stringByAppendingString:@".sfl4"],
            [bundleID.lowercaseString stringByAppendingString:@".sfl3"],
            [bundleID.lowercaseString stringByAppendingString:@".sfl2"],
        ];
        for (NSString *name in candidates) {
            NSString *p = [sflDir stringByAppendingPathComponent:name];
            NSData *data = [NSData dataWithContentsOfFile:p options:NSDataReadingMappedIfSafe error:nil];
            if (!data || data.length == 0 || data.length > 4 * 1024 * 1024) continue;
            NSDictionary *dict = [NSKeyedUnarchiver unarchivedObjectOfClasses:
                [NSSet setWithArray:@[NSDictionary.class, NSArray.class, NSString.class, NSData.class, NSNumber.class, NSUUID.class, NSURL.class]]
                                                                    fromData:data
                                                                       error:nil];
            NSArray *entries = [dict isKindOfClass:[NSDictionary class]] ? dict[@"items"] : nil;
            if (![entries isKindOfClass:[NSArray class]]) continue;
            for (id entry in entries) {
                if (urls.count >= maxCount) break;
                if (![entry isKindOfClass:[NSDictionary class]]) continue;
                NSData *bm = entry[@"Bookmark"];
                if (![bm isKindOfClass:[NSData class]] || bm.length == 0) continue;
                BOOL stale = NO;
                NSURL *u = [NSURL URLByResolvingBookmarkData:bm
                                                     options:NSURLBookmarkResolutionWithoutUI | NSURLBookmarkResolutionWithoutMounting
                                               relativeToURL:nil
                                         bookmarkDataIsStale:&stale
                                                       error:nil];
                NSString *path = u.path;
                if (u.isFileURL && path.length > 0 && ![seen containsObject:path] &&
                    [NSFileManager.defaultManager fileExistsAtPath:path]) {
                    [seen addObject:path];
                    [urls addObject:u];
                }
            }
            if (urls.count > 0) break;
        }
    }
    return urls;
}

static NSArray<NSDictionary *> *DKOpenWindowSummariesForPID(pid_t pid, NSUInteger maxCount) {
    if (pid <= 0 || maxCount == 0) return @[];
    NSMutableArray<NSDictionary *> *results = [NSMutableArray array];
    NSMutableSet<NSNumber *> *seenWIDs = [NSMutableSet set];

    if (AXIsProcessTrusted()) {
        AXUIElementRef appEl = AXUIElementCreateApplication(pid);
        if (appEl) {
            AXUIElementSetMessagingTimeout(appEl, 0.1f);
            DKActionAXGetWindowFn getWID = (DKActionAXGetWindowFn)dlsym(RTLD_DEFAULT, "_AXUIElementGetWindow");

            // Identify active/main window ID for exact Dock.app ✓ checkmark
            CGWindowID mainWID = kCGNullWindowID;
            NSString *mainTitle = nil;
            CFTypeRef mainWinVal = NULL;
            if (AXUIElementCopyAttributeValue(appEl, kAXMainWindowAttribute, &mainWinVal) != kAXErrorSuccess || !mainWinVal) {
                AXUIElementCopyAttributeValue(appEl, kAXFocusedWindowAttribute, &mainWinVal);
            }
            if (mainWinVal && CFGetTypeID(mainWinVal) == AXUIElementGetTypeID()) {
                if (getWID) getWID((AXUIElementRef)mainWinVal, &mainWID);
                CFTypeRef mtv = NULL;
                if (AXUIElementCopyAttributeValue((AXUIElementRef)mainWinVal, kAXTitleAttribute, &mtv) == kAXErrorSuccess && mtv) {
                    if (CFGetTypeID(mtv) == CFStringGetTypeID()) {
                        mainTitle = [(__bridge NSString *)mtv stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
                    }
                    CFRelease(mtv);
                }
            }
            if (mainWinVal) CFRelease(mainWinVal);

            CFTypeRef winsVal = NULL;
            if (AXUIElementCopyAttributeValue(appEl, kAXWindowsAttribute, &winsVal) == kAXErrorSuccess && winsVal) {
                if (CFGetTypeID(winsVal) == CFArrayGetTypeID()) {
                    CFArrayRef arr = (CFArrayRef)winsVal;
                    CFIndex count = MIN(CFArrayGetCount(arr), (CFIndex)(maxCount * 2));
                    for (CFIndex i = 0; i < count && results.count < maxCount; ++i) {
                        AXUIElementRef w = (AXUIElementRef)CFArrayGetValueAtIndex(arr, i);
                        CFTypeRef subroleVal = NULL;
                        if (AXUIElementCopyAttributeValue(w, kAXSubroleAttribute, &subroleVal) == kAXErrorSuccess && subroleVal) {
                            BOOL standard = YES;
                            if (CFGetTypeID(subroleVal) == CFStringGetTypeID()) {
                                NSString *sr = (__bridge NSString *)subroleVal;
                                if (![sr isEqualToString:@"AXStandardWindow"] &&
                                    ![sr isEqualToString:@"AXDialog"] &&
                                    ![sr isEqualToString:@"AXFloatingWindow"] &&
                                    ![sr isEqualToString:@"AXSystemFloatingWindow"] &&
                                    ![sr isEqualToString:@"AXUtilityWindow"]) {
                                    standard = NO;
                                }
                            }
                            CFRelease(subroleVal);
                            if (!standard) continue;
                        }
                        NSString *title = nil;
                        CFTypeRef tv = NULL;
                        if (AXUIElementCopyAttributeValue(w, kAXTitleAttribute, &tv) == kAXErrorSuccess && tv) {
                            if (CFGetTypeID(tv) == CFStringGetTypeID()) {
                                title = [(__bridge NSString *)tv stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
                            }
                            CFRelease(tv);
                        }
                        BOOL isMin = NO;
                        CFTypeRef mv = NULL;
                        if (AXUIElementCopyAttributeValue(w, kAXMinimizedAttribute, &mv) == kAXErrorSuccess && mv) {
                            if (CFGetTypeID(mv) == CFBooleanGetTypeID()) {
                                isMin = CFBooleanGetValue((CFBooleanRef)mv);
                            }
                            CFRelease(mv);
                        }
                        CGWindowID wid = kCGNullWindowID;
                        if (getWID) getWID(w, &wid);
                        if (wid != kCGNullWindowID) {
                            if ([seenWIDs containsObject:@(wid)]) continue;
                            [seenWIDs addObject:@(wid)];
                        }
                        if (title.length == 0) continue;
                        BOOL isActive = !isMin &&
                            ((mainWID != kCGNullWindowID && wid == mainWID) ||
                             (mainWID == kCGNullWindowID && mainTitle.length > 0 && [title isEqualToString:mainTitle]));
                        [results addObject:@{
                            @"title": title,
                            @"wid": @(wid),
                            @"minimized": @(isMin),
                            @"active": @(isActive),
                        }];
                    }
                }
                CFRelease(winsVal);
            }
            CFRelease(appEl);
        }
    }

    if (results.count == 0) {
        CFArrayRef list = CGWindowListCopyWindowInfo(kCGWindowListExcludeDesktopElements | kCGWindowListOptionOnScreenOnly, kCGNullWindowID);
        if (list) {
            for (CFIndex i = 0; i < CFArrayGetCount(list) && results.count < maxCount; ++i) {
                CFDictionaryRef info = (CFDictionaryRef)CFArrayGetValueAtIndex(list, i);
                if (CFGetTypeID(info) != CFDictionaryGetTypeID()) continue;
                NSDictionary *d = (__bridge NSDictionary *)info;
                if ([d[(__bridge NSString *)kCGWindowOwnerPID] intValue] != pid) continue;
                NSInteger wLayer = [d[(__bridge NSString *)kCGWindowLayer] intValue];
                if (wLayer < 0 || wLayer > 10) continue;
                NSString *name = d[(__bridge NSString *)kCGWindowName];
                if (![name isKindOfClass:[NSString class]] || name.length == 0) continue;
                CGWindowID wid = [d[(__bridge NSString *)kCGWindowNumber] unsignedIntValue];
                if (wid != kCGNullWindowID && [seenWIDs containsObject:@(wid)]) continue;
                if (wid != kCGNullWindowID) [seenWIDs addObject:@(wid)];
                [results addObject:@{
                    @"title": name,
                    @"wid": @(wid),
                    @"minimized": @NO,
                }];
            }
            CFRelease(list);
        }
    }
    return results;
}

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

    NSMenuItem *privacyIt = [self itemWithTitle:NSLocalizedString(@"Privacy Shield (Redact Messages & Calendar)", nil) tag:DKMenuCommandTogglePrivacyShield keyEquivalent:@"" alternate:NO];
    privacyIt.state = (p.privacyShieldMode != DKPrivacyShieldModeOff) ? NSControlStateValueOn : NSControlStateValueOff;
    [menu addItem:privacyIt];

    NSMenuItem *profileItem = [[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"Dock Profile", nil) action:nil keyEquivalent:@""];
    profileItem.tag = DKMenuCommandSelectProfile;
    NSMenu *profileSub = [[NSMenu alloc] initWithTitle:profileItem.title];
    profileSub.autoenablesItems = NO;
    NSString *activeProf = p.activeProfileName.length > 0 ? p.activeProfileName : @"Default";
    for (NSString *profName in [p availableProfileNames]) {
        NSMenuItem *pi = [[NSMenuItem alloc] initWithTitle:profName
                                                    action:@selector(menuSelectDockProfile:)
                                             keyEquivalent:@""];
        pi.target = self;
        pi.representedObject = profName;
        pi.state = ([profName caseInsensitiveCompare:activeProf] == NSOrderedSame)
            ? NSControlStateValueOn
            : NSControlStateValueOff;
        [profileSub addItem:pi];
    }
    profileItem.submenu = profileSub;
    [menu addItem:profileItem];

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
    return [self contextMenuForTile:tile includeHiddenNativeActions:NO];
}

- (void)appendCustomItems:(NSArray<DKAppCustomMenuItem *> *)customItems
                   toMenu:(NSMenu *)menu
               seenTitles:(NSMutableSet<NSString *> *)seenTitles {
    for (DKAppCustomMenuItem *ci in customItems) {
        if (ci.isSeparator) {
            if (menu.numberOfItems > 0 && !menu.itemArray.lastObject.isSeparatorItem) {
                [menu addItem:NSMenuItem.separatorItem];
            }
            continue;
        }
        if (ci.title.length == 0) continue;
        NSMenuItem *mi = [[NSMenuItem alloc] initWithTitle:ci.title
                                                    action:@selector(menuExecuteCustomAppItem:)
                                             keyEquivalent:@""];
        mi.target = self;
        mi.enabled = ci.isEnabled;
        mi.state = ci.state;
        if (ci.icon) mi.image = ci.icon;
        mi.representedObject = ci;
        [menu addItem:mi];
        [seenTitles addObject:ci.title];
    }
}

- (void)menuExecuteCustomAppItem:(NSMenuItem *)sender {
    DKAppCustomMenuItem *item = sender.representedObject;
    if (![item isKindOfClass:[DKAppCustomMenuItem class]]) return;
    [DKAppMenuProvider executeCustomMenuItem:item];
}

- (void)menuLoadHiddenAppActions:(NSMenuItem *)sender {
    DKTile *tile = [sender.representedObject isKindOfClass:[DKTile class]] ? sender.representedObject : self.activeMenuTile;
    if (!tile) return;
    if ([self.delegate respondsToSelector:@selector(actions:didRequestReloadMenuWithHiddenActionsForTile:)]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self.delegate actions:self didRequestReloadMenuWithHiddenActionsForTile:tile];
        });
    }
}

- (void)menuSelectDockProfile:(NSMenuItem *)sender {
    NSString *profName = [sender.representedObject isKindOfClass:[NSString class]] ? sender.representedObject : sender.title;
    if (profName.length == 0) return;
    DKPreferences *p = self.model.preferences;
    if ([p switchToProfileNamed:profName]) {
        [self.model rebuildFromPreferences];
        if (self.model.observeSystem) {
            [self.model syncRunningApplications];
        }
        [self.model refreshAllIcons];
        if ([self.delegate respondsToSelector:@selector(actionsDidChangeDockPreferences:)]) {
            [self.delegate actionsDidChangeDockPreferences:self];
        }
    }
}

- (NSMenu *)contextMenuForTile:(DKTile *)tile includeHiddenNativeActions:(BOOL)includeHidden {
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
        // Probe live Trash state right before constructing the menu so Empty Trash is always accurate in realtime.
        [self.model.trashMonitor refreshNow];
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
        if (tile.recentsListType > 0) {
            for (NSInteger type = 1; type <= 5; ++type) {
                DKMenuCommand cmd = (DKMenuCommand)(DKMenuCommandRecentsApplications + type - 1);
                NSMenuItem *choice = [self itemWithTitle:[DKPreferences labelForRecentsListType:type]
                    tag:cmd keyEquivalent:@"" alternate:NO];
                choice.state = type == tile.recentsListType ? NSControlStateValueOn : NSControlStateValueOff;
                [menu addItem:choice];
            }
            [menu addItem:NSMenuItem.separatorItem];
            NSArray<NSString *> *viewNames = @[NSLocalizedString(@"Automatic", nil), NSLocalizedString(@"Fan", nil),
                NSLocalizedString(@"Grid", nil), NSLocalizedString(@"List", nil)];
            const DKMenuCommand commands[] = {DKMenuCommandShowAsAutomatic, DKMenuCommandShowAsFan,
                DKMenuCommandShowAsGrid, DKMenuCommandShowAsList};
            const DKStackShowAs modes[] = {DKStackShowAsAutomatic, DKStackShowAsFan, DKStackShowAsGrid, DKStackShowAsList};
            for (NSUInteger i = 0; i < viewNames.count; ++i) {
                NSMenuItem *choice = [self itemWithTitle:viewNames[i] tag:commands[i] keyEquivalent:@"" alternate:NO];
                choice.state = tile.showAs == modes[i] ? NSControlStateValueOn : NSControlStateValueOff;
                [menu addItem:choice];
            }
            [menu addItem:NSMenuItem.separatorItem];
            [menu addItem:[self itemWithTitle:NSLocalizedString(@"Remove from Dock", nil)
                tag:DKMenuCommandRemoveFromDock keyEquivalent:@"" alternate:NO]];
            return menu;
        }
        // Exact DockMenus.plist "volume" template when folder points to a removable/ejectable volume:
        // 10000 OPTIONS (1004 REMOVE_FROM_DOCK, 1005 SHOW_IN_FINDER), 1033 EJECT, 2000 sep, 1000 OPEN
        if (tile.path.length > 0 && [DKActions isRemovableVolumeURL:[NSURL fileURLWithPath:tile.path]]) {
            NSMenuItem *optItem = [[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"Options", nil) action:nil keyEquivalent:@""];
            optItem.tag = DKMenuCommandOptions;
            NSMenu *optSub = [[NSMenu alloc] initWithTitle:NSLocalizedString(@"Options", nil)];
            optSub.autoenablesItems = NO;
            [optSub addItem:[self itemWithTitle:NSLocalizedString(@"Remove from Dock", nil) tag:DKMenuCommandRemoveFromDock keyEquivalent:@"" alternate:NO]];
            [optSub addItem:[self itemWithTitle:NSLocalizedString(@"Show in Finder", nil) tag:DKMenuCommandShowInFinder keyEquivalent:@"" alternate:NO]];
            optItem.submenu = optSub;
            [menu addItem:optItem];
            [menu addItem:[self itemWithTitle:NSLocalizedString(@"Eject", nil) tag:DKMenuCommandEject keyEquivalent:@"" alternate:NO]];
            [menu addItem:NSMenuItem.separatorItem];
            [menu addItem:[self itemWithTitle:NSLocalizedString(@"Open", nil) tag:DKMenuCommandOpen keyEquivalent:@"" alternate:NO]];
            return menu;
        }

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
    NSRunningApplication *runApp = tile.running ? [self runningAppForTile:tile] : nil;
    pid_t appPID = runApp ? runApp.processIdentifier : tile.processPID;
    NSMutableSet<NSString *> *seenMenuTitles = [NSMutableSet set];

    // 1. Live open windows + Cove-minimized windows list at top (exact macOS Dock behavior:
    //    hollow diamond ◇ for minimized, ✓ checkmark for frontmost active window)
    if (tile.running && !notResponding) {
        NSMutableArray<NSDictionary *> *winEntries = [NSMutableArray array];
        NSMutableSet<NSNumber *> *addedWIDs = [NSMutableSet set];
        if (appPID > 0) {
            for (NSDictionary *w in DKOpenWindowSummariesForPID(appPID, 10)) {
                [winEntries addObject:w];
                uint32_t wid = [w[@"wid"] unsignedIntValue];
                if (wid != kCGNullWindowID) [addedWIDs addObject:@(wid)];
            }
            if ([self.delegate respondsToSelector:@selector(actions:minimizedWindowSummariesForPID:)]) {
                for (NSDictionary *m in [self.delegate actions:self minimizedWindowSummariesForPID:appPID]) {
                    uint32_t wid = [m[@"wid"] unsignedIntValue];
                    if (wid != kCGNullWindowID && [addedWIDs containsObject:@(wid)]) continue;
                    if (wid != kCGNullWindowID) [addedWIDs addObject:@(wid)];
                    [winEntries addObject:m];
                }
            }
        }
        if (winEntries.count > 0) {
            for (NSDictionary *w in winEntries) {
                NSString *wTitle = [w[@"title"] isKindOfClass:[NSString class]] ? w[@"title"] : @"Window";
                BOOL isMin = [w[@"minimized"] boolValue];
                BOOL isActive = [w[@"active"] boolValue] && !isMin && tile.activeFrontmost;
                NSString *display = isMin ? [NSString stringWithFormat:@"◇ %@", wTitle] : wTitle;
                if (display.length > 52) {
                    display = [[display substringToIndex:51] stringByAppendingString:@"…"];
                }
                NSMenuItem *wi = [[NSMenuItem alloc] initWithTitle:display
                                                            action:@selector(menuOpenSpecificWindow:)
                                                     keyEquivalent:@""];
                wi.target = self;
                wi.state = isActive ? NSControlStateValueOn : NSControlStateValueOff;
                wi.representedObject = @{
                    @"pid": @(appPID),
                    @"wid": w[@"wid"] ?: @0,
                    @"title": wTitle,
                    @"tile": tile,
                };
                [menu addItem:wi];
                [seenMenuTitles addObject:wTitle];
                [seenMenuTitles addObject:display];
            }
            [menu addItem:NSMenuItem.separatorItem];
        }
    }

    // 1b. Hybrid Per-App Custom Dock Menu Engine (Tier 1 default + Tier 2 on-demand via Shift+Right-Click)
    if (!notResponding) {
        NSArray<DKAppCustomMenuItem *> *tier1 = [DKAppMenuProvider tier1MenuItemsForTile:tile
                                                                              runningPID:appPID
                                                                           notResponding:notResponding];
        if (tier1.count > 0) {
            [self appendCustomItems:tier1 toMenu:menu seenTitles:seenMenuTitles];
            if (menu.numberOfItems > 0 && !menu.itemArray.lastObject.isSeparatorItem) {
                [menu addItem:NSMenuItem.separatorItem];
            }
        }

        if (includeHidden && tile.running && AXIsProcessTrusted()) {
            NSArray<DKAppCustomMenuItem *> *tier2 = [DKAppMenuProvider tier2HiddenDockMenuItemsForTile:tile
                                                                                            runningPID:appPID
                                                                                        excludingTitles:seenMenuTitles];
            if (tier2.count > 0) {
                [self appendCustomItems:tier2 toMenu:menu seenTitles:seenMenuTitles];
                if (menu.numberOfItems > 0 && !menu.itemArray.lastObject.isSeparatorItem) {
                    [menu addItem:NSMenuItem.separatorItem];
                }
            }
        }
    }

    // 2. Recent Documents (from Dock.app's exact kLSSharedFileListApplicationRecentDocuments)
    if (!tile.isFinder && !notResponding && tile.bundleIdentifier.length > 0) {
        NSArray<NSURL *> *recents = DKRecentDocumentURLsForBundleID(tile.bundleIdentifier, 6);
        if (recents.count > 0) {
            NSMenuItem *recHdr = [[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"Recent Documents", nil) action:nil keyEquivalent:@""];
            recHdr.enabled = NO;
            [menu addItem:recHdr];
            for (NSURL *docURL in recents) {
                NSMenuItem *di = [[NSMenuItem alloc] initWithTitle:docURL.lastPathComponent
                                                            action:@selector(menuOpenRecentDocument:)
                                                     keyEquivalent:@""];
                di.target = self;
                NSImage *ic = [NSWorkspace.sharedWorkspace iconForFile:docURL.path];
                if (ic) {
                    ic.size = NSMakeSize(16.0, 16.0);
                    di.image = ic;
                }
                di.representedObject = @{
                    @"url": docURL,
                    @"tile": tile,
                };
                [menu addItem:di];
                [seenMenuTitles addObject:docURL.lastPathComponent];
            }
            [menu addItem:NSMenuItem.separatorItem];
        }
    }

    // Tier 2 on-demand trigger for non-Finder running apps (zero stock-Dock flash unless user invokes it)
    if (!tile.isFinder && tile.running && !notResponding && !includeHidden && AXIsProcessTrusted()) {
        NSMenuItem *moreIt = [[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"More App Actions…", nil)
                                                        action:@selector(menuLoadHiddenAppActions:)
                                                 keyEquivalent:@""];
        moreIt.target = self;
        moreIt.tag = DKMenuCommandLoadHiddenAppMenu;
        moreIt.representedObject = tile;
        [menu addItem:moreIt];
        [menu addItem:NSMenuItem.separatorItem];
    }

    if (tile.isFinder) {
        if (notResponding) {
            NSMenuItem *nr = [[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"Application Not Responding", nil) action:nil keyEquivalent:@""];
            nr.tag = DKMenuCommandAppNotResponding;
            nr.enabled = NO;
            [menu addItem:nr];
            [menu addItem:NSMenuItem.separatorItem];
        }
        // Exact macOS 26/27 Finder Options submenu above Show All Windows & Hide
        NSMenuItem *optItem = [[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"Options", nil) action:nil keyEquivalent:@""];
        optItem.tag = DKMenuCommandOptions;
        NSMenu *optSub = [[NSMenu alloc] initWithTitle:optItem.title];
        [optSub addItem:[self itemWithTitle:NSLocalizedString(@"System Dock & Spaces Settings…", nil) tag:DKMenuCommandDockSettings keyEquivalent:@"" alternate:NO]];
        optItem.submenu = optSub;
        [menu addItem:optItem];
        [menu addItem:NSMenuItem.separatorItem];

        [menu addItem:[self itemWithTitle:NSLocalizedString(@"Show All Windows", nil) tag:DKMenuCommandShowAllWindows keyEquivalent:@"" alternate:NO]];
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
    NSMenuItem *loginIt = [self itemWithTitle:NSLocalizedString(@"Open at Login", nil) tag:DKMenuCommandOpenAtLogin keyEquivalent:@"" alternate:NO];
    loginIt.state = DKIsAppURLInLoginItems(DKResolveURLForTile(tile)) ? NSControlStateValueOn : NSControlStateValueOff;
    [optSub addItem:loginIt];
    [optSub addItem:[self itemWithTitle:NSLocalizedString(@"Show in Finder", nil) tag:DKMenuCommandShowInFinder keyEquivalent:@"" alternate:NO]];
    optItem.submenu = optSub;
    [menu addItem:optItem];
    [menu addItem:NSMenuItem.separatorItem];

    if (tile.running) {
        [menu addItem:[self itemWithTitle:NSLocalizedString(@"Show All Windows", nil) tag:DKMenuCommandShowAllWindows keyEquivalent:@"" alternate:NO]];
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

- (void)menuOpenSpecificWindow:(NSMenuItem *)sender {
    NSDictionary *info = sender.representedObject;
    if (![info isKindOfClass:[NSDictionary class]]) return;
    pid_t pid = (pid_t)[info[@"pid"] intValue];
    CGWindowID wid = (CGWindowID)[info[@"wid"] unsignedIntValue];
    NSString *title = [info[@"title"] isKindOfClass:[NSString class]] ? info[@"title"] : nil;
    if (pid <= 0) return;

    if (wid != kCGNullWindowID &&
        [self.delegate respondsToSelector:@selector(actions:didRequestRestoreWindowID:forPID:)] &&
        [self.delegate actions:self didRequestRestoreWindowID:wid forPID:pid]) {
        return;
    }

    NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
    if (app && !app.isTerminated) {
        [app unhide];
        [app activateWithOptions:0];
    }
    if (!AXIsProcessTrusted()) return;
    AXUIElementRef appEl = AXUIElementCreateApplication(pid);
    AXUIElementSetMessagingTimeout(appEl, 0.12f);
    CFTypeRef winsVal = NULL;
    DKActionAXGetWindowFn getWID = (DKActionAXGetWindowFn)dlsym(RTLD_DEFAULT, "_AXUIElementGetWindow");
    if (AXUIElementCopyAttributeValue(appEl, kAXWindowsAttribute, &winsVal) == kAXErrorSuccess && winsVal) {
        if (CFGetTypeID(winsVal) == CFArrayGetTypeID()) {
            CFArrayRef arr = (CFArrayRef)winsVal;
            for (CFIndex i = 0; i < CFArrayGetCount(arr); ++i) {
                AXUIElementRef w = (AXUIElementRef)CFArrayGetValueAtIndex(arr, i);
                BOOL match = NO;
                if (wid != kCGNullWindowID && getWID) {
                    CGWindowID cand = kCGNullWindowID;
                    if (getWID(w, &cand) == kAXErrorSuccess && cand == wid) match = YES;
                }
                if (!match && title.length > 0) {
                    CFTypeRef tv = NULL;
                    if (AXUIElementCopyAttributeValue(w, kAXTitleAttribute, &tv) == kAXErrorSuccess && tv) {
                        if (CFGetTypeID(tv) == CFStringGetTypeID()) {
                            match = [(__bridge NSString *)tv isEqualToString:title];
                        }
                        CFRelease(tv);
                    }
                }
                if (match) {
                    AXUIElementSetAttributeValue(w, kAXMinimizedAttribute, kCFBooleanFalse);
                    AXUIElementSetAttributeValue(w, kAXMainAttribute, kCFBooleanTrue);
                    AXUIElementPerformAction(w, kAXRaiseAction);
                    break;
                }
            }
        }
        CFRelease(winsVal);
    }
    CFRelease(appEl);
}

- (void)menuOpenRecentDocument:(NSMenuItem *)sender {
    NSDictionary *info = sender.representedObject;
    if (![info isKindOfClass:[NSDictionary class]]) return;
    NSURL *docURL = info[@"url"];
    DKTile *tile = info[@"tile"];
    if (![docURL isKindOfClass:[NSURL class]] || !tile) return;
    NSURL *appURL = DKResolveURLForTile(tile);
    if (appURL) {
        NSWorkspaceOpenConfiguration *cfg = [NSWorkspaceOpenConfiguration configuration];
        cfg.activates = YES;
        [NSWorkspace.sharedWorkspace openURLs:@[docURL] withApplicationAtURL:appURL configuration:cfg completionHandler:nil];
    } else {
        [NSWorkspace.sharedWorkspace openURL:docURL];
    }
}

static BOOL DKTileIsAppsLauncherTile(DKTile * _Nullable tile) {
    if (!tile) return NO;
    NSString *bid = tile.bundleIdentifier;
    if ([bid isEqualToString:@"com.apple.apps.launcher"] ||
        [bid isEqualToString:@"com.apple.launchpad.launcher"] ||
        [bid isEqualToString:@"com.william.zapps"]) {
        return YES;
    }
    NSString *p = tile.path;
    return (p.length > 0 &&
            ([p isEqualToString:@"/System/Applications/Apps.app"] ||
             [p isEqualToString:@"/System/Applications/Launchpad.app"] ||
             [p isEqualToString:@"/Applications/ZApps.app"]));
}

#pragma mark - Primary Click & File Drops

- (void)performPrimaryActionForTile:(DKTile *)tile modifierFlags:(NSEventModifierFlags)flags {
    if (!tile) return;

    BOOL cmdHeld = (flags & NSEventModifierFlagCommand) != 0;
    BOOL optHeld = (flags & NSEventModifierFlagOption) != 0;

    // Clicking the Apps/ZApps tile toggles Cove's integrated in-process Zig ZApps launcher (<10ms)
    // when useZAppsLauncher is enabled, instead of spawning Apple's Spotlight Apps.app.
    if (!cmdHeld && !optHeld &&
        (tile.kind == DKTileKindApplication || tile.kind == DKTileKindRecentApp) &&
        DKTileIsAppsLauncherTile(tile) &&
        self.model.preferences.useZAppsLauncher) {
        if ([self.delegate respondsToSelector:@selector(actionsDidRequestToggleZAppsLauncher:)] &&
            [self.delegate actionsDidRequestToggleZAppsLauncher:self]) {
            return;
        }
    }

    if ([self.delegate respondsToSelector:@selector(actionsWillActivateOtherTile:)]) {
        [self.delegate actionsWillActivateOtherTile:self];
    }

    // Pure Command-Click (without Option) reveals app/file/folder in Finder (matching Dock.app)
    if (cmdHeld && !optHeld && tile.path.length > 0 && tile.kind != DKTileKindTrash) {
        [NSWorkspace.sharedWorkspace activateFileViewerSelectingURLs:@[[NSURL fileURLWithPath:tile.path]]];
        return;
    }

    // Broken tile (? overlay): attempt recovery check before ignoring click
    if (tile.broken && tile.path.length > 0) {
        if ([NSFileManager.defaultManager fileExistsAtPath:tile.path]) {
            tile.broken = NO;
            [tile refreshIconForDarkAppearance:self.model.darkAppearance trashFull:self.model.trashMonitor.isTrashFull];
        } else {
            NSBeep();
            return;
        }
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
        // Clicking Mission Control.app on Cove's Dock invokes Cove's custom Mission Control when enabled
        // instead of launching /System/Applications/Mission Control.app (which wakes stock Dock/WVExpose).
        if (!cmdHeld && !optHeld &&
            ([tile.bundleIdentifier isEqualToString:@"com.apple.exposelauncher"] ||
             [tile.path isEqualToString:@"/System/Applications/Mission Control.app"])) {
            if ([self.delegate respondsToSelector:@selector(actionsDidRequestToggleMissionControl:)] &&
                [self.delegate actionsDidRequestToggleMissionControl:self]) {
                return;
            }
        }
        // Exact Dock.app modifier-click muscle memory:
        // - Cmd + Option + Click -> Single-App Focus (activate clicked app & hide all others)
        // - Option + Click frontmost app -> Hide it
        // - Option + Click another app -> Hide current frontmost app & switch to clicked app
        if (cmdHeld && optHeld) {
            NSRunningApplication *target = [self runningAppForTile:tile];
            pid_t targetPID = target ? target.processIdentifier : 0;
            pid_t selfPID = NSProcessInfo.processInfo.processIdentifier;
            for (NSRunningApplication *a in NSWorkspace.sharedWorkspace.runningApplications) {
                if (a.activationPolicy == NSApplicationActivationPolicyRegular &&
                    a.processIdentifier != selfPID &&
                    a.processIdentifier != targetPID &&
                    !(tile.bundleIdentifier.length > 0 && [a.bundleIdentifier isEqualToString:tile.bundleIdentifier])) {
                    [a hide];
                }
            }
            if ([self.delegate respondsToSelector:@selector(actions:didRequestRestoreHiddenAppForTile:modifierFlags:)] &&
                [self.delegate actions:self didRequestRestoreHiddenAppForTile:tile modifierFlags:flags]) {
                return;
            }
            [self openOrActivateApplicationTile:tile];
            return;
        }
        if (optHeld && !cmdHeld) {
            NSRunningApplication *front = NSWorkspace.sharedWorkspace.frontmostApplication;
            NSRunningApplication *target = [self runningAppForTile:tile];
            BOOL clickedIsFront = (front != nil && target != nil && front.processIdentifier == target.processIdentifier);
            if (clickedIsFront) {
                [target hide];
                return;
            }
            if (front && front.activationPolicy == NSApplicationActivationPolicyRegular &&
                front.processIdentifier != NSProcessInfo.processInfo.processIdentifier) {
                [front hide];
            }
        }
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

static BOOL DKHasVisibleStandardWindowForPID(pid_t pid, NSSet<NSNumber *> * _Nullable parkedWindowIDs) {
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
        CGWindowID wid = (CGWindowID)[w[(id)kCGWindowNumber] unsignedIntValue];
        if ([DKActions shouldSkipCandidateWindowID:wid parkedWindowIDs:parkedWindowIDs]) continue;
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

#pragma mark - macOS Dock workspaces-auto-swoosh Space Switcher (Runtime SkyLight + SymbolicHotKeys)

typedef uint32_t DKActionsSLSConnID;
typedef uint64_t DKActionsSLSSpaceID;
typedef DKActionsSLSConnID (*DKActionsSLSMainConnFn)(void);
typedef CFArrayRef (*DKActionsSLSCopyManagedDisplaySpacesFn)(DKActionsSLSConnID cid);
typedef CFArrayRef (*DKActionsSLSCopySpacesForWindowsFn)(DKActionsSLSConnID cid, uint32_t mask, CFArrayRef wids);
typedef Boolean (*DKActionsSLSIsSymbolicHKFn)(int32_t hk);
typedef CGError (*DKActionsSLSSetSymbolicHKFn)(int32_t hk, Boolean enabled);
typedef CGError (*DKActionsSLSGetSymbolicHKValFn)(int32_t hk, uint16_t *outCh, uint16_t *outVK, uint32_t *outMods);

typedef struct {
    DKActionsSLSMainConnFn mainConn;
    DKActionsSLSCopyManagedDisplaySpacesFn copyDisplaySpaces;
    DKActionsSLSCopySpacesForWindowsFn copySpacesForWindows;
    DKActionsSLSIsSymbolicHKFn isHKEnabled;
    DKActionsSLSSetSymbolicHKFn setHKEnabled;
    DKActionsSLSGetSymbolicHKValFn getHKValue;
} DKActionsSLSSyms;

static const DKActionsSLSSyms *DKGetActionsSLSSyms(void) {
    static DKActionsSLSSyms s;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        void *sl = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY);
        if (sl) {
            s.mainConn = (DKActionsSLSMainConnFn)dlsym(sl, "SLSMainConnectionID");
            if (!s.mainConn) s.mainConn = (DKActionsSLSMainConnFn)dlsym(sl, "CGSMainConnectionID");
            s.copyDisplaySpaces = (DKActionsSLSCopyManagedDisplaySpacesFn)dlsym(sl, "SLSCopyManagedDisplaySpaces");
            if (!s.copyDisplaySpaces) s.copyDisplaySpaces = (DKActionsSLSCopyManagedDisplaySpacesFn)dlsym(sl, "CGSCopyManagedDisplaySpaces");
            s.copySpacesForWindows = (DKActionsSLSCopySpacesForWindowsFn)dlsym(sl, "SLSCopySpacesForWindows");
            if (!s.copySpacesForWindows) s.copySpacesForWindows = (DKActionsSLSCopySpacesForWindowsFn)dlsym(sl, "CGSCopySpacesForWindows");
            s.isHKEnabled = (DKActionsSLSIsSymbolicHKFn)dlsym(sl, "SLSIsSymbolicHotKeyEnabled");
            if (!s.isHKEnabled) s.isHKEnabled = (DKActionsSLSIsSymbolicHKFn)dlsym(sl, "CGSIsSymbolicHotKeyEnabled");
            s.setHKEnabled = (DKActionsSLSSetSymbolicHKFn)dlsym(sl, "SLSSetSymbolicHotKeyEnabled");
            if (!s.setHKEnabled) s.setHKEnabled = (DKActionsSLSSetSymbolicHKFn)dlsym(sl, "CGSSetSymbolicHotKeyEnabled");
            s.getHKValue = (DKActionsSLSGetSymbolicHKValFn)dlsym(sl, "SLSGetSymbolicHotKeyValue");
            if (!s.getHKValue) s.getHKValue = (DKActionsSLSGetSymbolicHKValFn)dlsym(sl, "CGSGetSymbolicHotKeyValue");
        }
    });
    return &s;
}

static os_unfair_lock gDKActionsSpaceSwitchLock = OS_UNFAIR_LOCK_INIT;

static BOOL DKActionsPostSymbolicHotKey(int32_t hotKeyID) {
    const DKActionsSLSSyms *sls = DKGetActionsSLSSyms();
    if (!sls->isHKEnabled || !sls->setHKEnabled || !sls->getHKValue) return NO;
    uint16_t ch = 0, vkey = 0xFFFF;
    uint32_t mods = 0;
    if (sls->getHKValue(hotKeyID, &ch, &vkey, &mods) != kCGErrorSuccess || vkey == 0xFFFF) return NO;

    os_unfair_lock_lock(&gDKActionsSpaceSwitchLock);
    BOOL wasEnabled = sls->isHKEnabled(hotKeyID) ? YES : NO;
    if (!wasEnabled) {
        sls->setHKEnabled(hotKeyID, true);
    }
    os_unfair_lock_unlock(&gDKActionsSpaceSwitchLock);

    if (!wasEnabled) {
        usleep(12000);
    }

    CGEventSourceRef src = CGEventSourceCreate(kCGEventSourceStateHIDSystemState);
    CGEventRef down = CGEventCreateKeyboardEvent(src, (CGKeyCode)vkey, true);
    CGEventRef up = CGEventCreateKeyboardEvent(src, (CGKeyCode)vkey, false);
    if (down && up) {
        CGEventSetFlags(down, (CGEventFlags)mods);
        CGEventSetFlags(up, (CGEventFlags)mods);
        CGEventPost(kCGHIDEventTap, down);
        CGEventPost(kCGHIDEventTap, up);
    }
    if (down) CFRelease(down);
    if (up) CFRelease(up);
    if (src) CFRelease(src);

    if (!wasEnabled) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(180 * NSEC_PER_MSEC)),
                       dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            os_unfair_lock_lock(&gDKActionsSpaceSwitchLock);
            sls->setHKEnabled(hotKeyID, false);
            os_unfair_lock_unlock(&gDKActionsSpaceSwitchLock);
        });
    }
    return YES;
}

static CGDirectDisplayID DKDisplayIDForManagedDisplayIdentifier(NSString * _Nullable displayIdentifier) {
    if (displayIdentifier.length == 0 || [displayIdentifier isEqualToString:@"Main"]) {
        return CGMainDisplayID();
    }
    CGDirectDisplayID displays[16];
    uint32_t count = 0;
    if (CGGetActiveDisplayList(16, displays, &count) == kCGErrorSuccess && count > 0) {
        for (uint32_t i = 0; i < count; ++i) {
            CFUUIDRef uuid = CGDisplayCreateUUIDFromDisplayID(displays[i]);
            if (!uuid) continue;
            CFStringRef strRef = CFUUIDCreateString(kCFAllocatorDefault, uuid);
            CFRelease(uuid);
            if (!strRef) continue;
            NSString *uuidStr = CFBridgingRelease(strRef);
            if ([uuidStr caseInsensitiveCompare:displayIdentifier] == NSOrderedSame) {
                return displays[i];
            }
        }
    }
    return CGMainDisplayID();
}

static uint64_t DKCurrentSpaceIDForDisplayIdentifier(const DKActionsSLSSyms *sls,
                                                     DKActionsSLSConnID cid,
                                                     NSString * _Nullable displayIdentifier) {
    if (!sls || !sls->copyDisplaySpaces || !cid) return 0;
    CFArrayRef displaysRef = sls->copyDisplaySpaces(cid);
    if (!displaysRef) return 0;
    NSArray<NSDictionary *> *displays = (__bridge NSArray<NSDictionary *> *)displaysRef;
    uint64_t found = 0;
    for (NSDictionary *d in displays) {
        NSString *ident = [d[@"Display Identifier"] isKindOfClass:[NSString class]] ? d[@"Display Identifier"] : @"Main";
        BOOL match = (displayIdentifier.length == 0 || [ident caseInsensitiveCompare:displayIdentifier] == NSOrderedSame);
        if (!match) continue;
        NSDictionary *curD = d[@"Current Space"];
        found = [curD[@"ManagedSpaceID"] unsignedLongLongValue] ?: [curD[@"id64"] unsignedLongLongValue];
        break;
    }
    CFRelease(displaysRef);
    return found;
}

static BOOL DKAXRaiseOrUnminimizeWindowForPID(pid_t pid, BOOL *outHasAnyVisibleWindow);

static void DKFocusSpecificWindow(pid_t pid, CGWindowID targetWID) {
    if (pid <= 0) return;
    NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
    if (!app || app.isTerminated) return;
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    [app activateWithOptions:(NSApplicationActivateAllWindows | NSApplicationActivateIgnoringOtherApps)];
#pragma clang diagnostic pop

    if (targetWID != kCGNullWindowID && AXIsProcessTrusted()) {
        typedef AXError (*DKActionsAXGetWinFn)(AXUIElementRef, CGWindowID *);
        static DKActionsAXGetWinFn sAXGetWin = NULL;
        static dispatch_once_t axOnce;
        dispatch_once(&axOnce, ^{
            sAXGetWin = (DKActionsAXGetWinFn)dlsym(RTLD_DEFAULT, "_AXUIElementGetWindow");
        });
        if (sAXGetWin) {
            AXUIElementRef appEl = AXUIElementCreateApplication(pid);
            if (appEl) {
                AXUIElementSetMessagingTimeout(appEl, 0.12f);
                CFTypeRef winsRef = NULL;
                BOOL raisedSpecific = NO;
                if (AXUIElementCopyAttributeValue(appEl, kAXWindowsAttribute, &winsRef) == kAXErrorSuccess && winsRef) {
                    if (CFGetTypeID(winsRef) == CFArrayGetTypeID()) {
                        for (id obj in (__bridge NSArray *)winsRef) {
                            AXUIElementRef axWin = (__bridge AXUIElementRef)obj;
                            CGWindowID wid = kCGNullWindowID;
                            if (sAXGetWin(axWin, &wid) == kAXErrorSuccess && wid == targetWID) {
                                AXUIElementSetAttributeValue(axWin, kAXMainAttribute, kCFBooleanTrue);
                                AXUIElementPerformAction(axWin, kAXRaiseAction);
                                raisedSpecific = YES;
                                break;
                            }
                        }
                    }
                    CFRelease(winsRef);
                }
                CFRelease(appEl);
                if (raisedSpecific) return;
            }
        }
    }
    BOOL dummy = NO;
    DKAXRaiseOrUnminimizeWindowForPID(pid, &dummy);
}

// Finds if `pid` has a visible window (or fullscreen Space) on a NON-current Space and transitions
// cleanly via macOS's native Space switcher (1:1 Dock.app `workspaces-auto-swoosh`), strictly scoped
// per display dictionary with parked-window exclusion, display cursor targeting, modifier guard,
// and closed-loop Space transition polling.
static BOOL DKAutoSwooshToSpaceWithWindowForPID(pid_t pid,
                                                BOOL isFinder,
                                                NSSet<NSNumber *> * _Nullable parkedWindowIDs) {
    if (pid <= 0 || ![DKActions systemAutoSwooshSpacesEnabled]) return NO;
    const DKActionsSLSSyms *sls = DKGetActionsSLSSyms();
    if (!sls->mainConn || !sls->copyDisplaySpaces || !sls->copySpacesForWindows) return NO;
    DKActionsSLSConnID cid = sls->mainConn();
    if (!cid) return NO;

    CFArrayRef displaysRef = sls->copyDisplaySpaces(cid);
    if (!displaysRef) return NO;
    NSArray<NSDictionary *> *displays = [(__bridge NSArray<NSDictionary *> *)displaysRef copy];
    CFRelease(displaysRef);

    NSMutableSet<NSNumber *> *currentSpaceIDs = [NSMutableSet set];
    NSMutableSet<NSNumber *> *knownSpaceIDs = [NSMutableSet set];
    uint64_t fullscreenTargetSID = 0;

    for (NSDictionary *d in displays) {
        NSDictionary *curD = d[@"Current Space"];
        uint64_t curSID = [curD[@"ManagedSpaceID"] unsignedLongLongValue] ?: [curD[@"id64"] unsignedLongLongValue];
        if (curSID != 0) [currentSpaceIDs addObject:@(curSID)];

        NSArray<NSDictionary *> *rawSpaces = d[@"Spaces"];
        for (NSDictionary *sd in rawSpaces) {
            uint64_t sid = [sd[@"ManagedSpaceID"] unsignedLongLongValue] ?: [sd[@"id64"] unsignedLongLongValue];
            if (sid == 0) continue;
            [knownSpaceIDs addObject:@(sid)];
            BOOL isFS = ([sd[@"type"] integerValue] == 4);
            pid_t fsPID = (pid_t)[sd[@"pid"] intValue];
            if (isFS && fsPID == pid && sid != curSID && fullscreenTargetSID == 0) {
                fullscreenTargetSID = sid;
            }
        }
    }

    uint64_t targetSID = 0;
    CGWindowID bestWID = kCGNullWindowID;
    NSScreen *primary = NSScreen.screens.firstObject ?: NSScreen.mainScreen;
    CGSize screenSz = primary ? primary.frame.size : CGSizeMake(1440.0, 900.0);

    CFArrayRef allWinsRef = CGWindowListCopyWindowInfo(kCGWindowListExcludeDesktopElements, kCGNullWindowID);
    if (allWinsRef) {
        NSArray<NSDictionary *> *wins = (__bridge NSArray<NSDictionary *> *)allWinsRef;
        for (NSDictionary *w in wins) {
            if ([w[(id)kCGWindowOwnerPID] intValue] != pid) continue;
            if ([w[(id)kCGWindowLayer] integerValue] != 0) continue;
            if ([w[(id)kCGWindowAlpha] doubleValue] < 0.05) continue;

            NSNumber *widNum = w[(id)kCGWindowNumber];
            if (!widNum) continue;
            CGWindowID wid = (CGWindowID)widNum.unsignedIntValue;
            if ([DKActions shouldSkipCandidateWindowID:wid parkedWindowIDs:parkedWindowIDs]) continue;

            CGRect b = CGRectZero;
            if (!w[(id)kCGWindowBounds] ||
                !CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)w[(id)kCGWindowBounds], &b) ||
                b.size.width < 120.0 || b.size.height < 80.0) {
                continue;
            }
            if (isFinder) {
                NSString *t = [w[(id)kCGWindowName] isKindOfClass:[NSString class]] ? w[(id)kCGWindowName] : @"";
                if (t.length == 0 &&
                    fabs(b.size.width - screenSz.width) <= 2.0 &&
                    fabs(b.size.height - screenSz.height) <= 2.0) {
                    continue;
                }
            }
            BOOL onScreenBounds = NO;
            for (NSScreen *sc in NSScreen.screens) {
                if (b.origin.x < NSMaxX(sc.frame) - 20.0 && (b.origin.x + b.size.width) > sc.frame.origin.x + 20.0) {
                    onScreenBounds = YES;
                    break;
                }
            }
            if (!onScreenBounds) continue;

            CFArrayRef winSpacesRef = sls->copySpacesForWindows(cid, 0x7u, (__bridge CFArrayRef)@[widNum]);
            if (!winSpacesRef) continue;
            NSArray<NSNumber *> *winSpaces = (__bridge NSArray<NSNumber *> *)winSpacesRef;
            BOOL alreadyOnCurrent = NO;
            for (NSNumber *s in winSpaces) {
                if ([currentSpaceIDs containsObject:s]) { alreadyOnCurrent = YES; break; }
            }
            if (alreadyOnCurrent) {
                CFRelease(winSpacesRef);
                CFRelease(allWinsRef);
                return NO;
            }
            for (NSNumber *s in winSpaces) {
                if ([knownSpaceIDs containsObject:s]) {
                    targetSID = s.unsignedLongLongValue;
                    bestWID = wid;
                    break;
                }
            }
            CFRelease(winSpacesRef);
            if (targetSID != 0) break;
        }
        CFRelease(allWinsRef);
    }

    if (targetSID == 0) targetSID = fullscreenTargetSID;
    if (targetSID == 0) return NO;

    NSDictionary<NSString *, id> *plan = [DKActions spaceSwitchPlanForDisplays:displays targetSpaceID:targetSID];
    if (!plan) return NO;

    // Never synthesize HID Space-switch events if the user is actively holding conflicting modifiers
    CGEventFlags liveMods = CGEventSourceFlagsState(kCGEventSourceStateHIDSystemState);
    CGEventFlags conflictMask = (kCGEventFlagMaskCommand | kCGEventFlagMaskAlternate |
                                 kCGEventFlagMaskShift | kCGEventFlagMaskControl);
    if ((liveMods & conflictMask) != 0) {
        return NO;
    }

    BOOL isFS = [plan[@"isFS"] boolValue];
    NSInteger desktopIdx = [plan[@"desktopIndex"] integerValue];
    NSInteger delta = [plan[@"delta"] integerValue];
    NSString *displayIdent = plan[@"displayIdentifier"];
    if (delta == 0) return NO;

    // Warp cursor to owning display center if cursor currently rests on another monitor
    CGDirectDisplayID targetDisplay = DKDisplayIDForManagedDisplayIdentifier(displayIdent);
    CGRect targetBounds = CGDisplayBounds(targetDisplay);
    CGPoint savedCursorPt = CGPointZero;
    BOOL warpedCursor = NO;
    CGEventRef curEv = CGEventCreate(NULL);
    if (curEv) {
        savedCursorPt = CGEventGetLocation(curEv);
        CFRelease(curEv);
        if (!CGRectIsEmpty(targetBounds) && !CGRectContainsPoint(targetBounds, savedCursorPt)) {
            CGPoint center = CGPointMake(CGRectGetMidX(targetBounds), CGRectGetMidY(targetBounds));
            CGWarpMouseCursorPosition(center);
            warpedCursor = YES;
        }
    }

    if (!isFS && desktopIdx >= 1 && desktopIdx <= 16 && displays.count <= 1) {
        int32_t hk = [DKActions symbolicHotKeyIDForDesktopIndex:desktopIdx];
        if (hk > 0 && DKActionsPostSymbolicHotKey(hk)) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(220 * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
                DKFocusSpecificWindow(pid, bestWID);
            });
            return YES;
        }
    }

    int32_t stepHK = (delta > 0) ? 81 : 79;
    NSInteger steps = MIN((NSInteger)16, labs(delta));
    NSString *identCopy = [displayIdent copy];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0), ^{
        for (NSInteger i = 0; i < steps; ++i) {
            uint64_t beforeSID = DKCurrentSpaceIDForDisplayIdentifier(sls, cid, identCopy);
            if (beforeSID == targetSID) break;
            if (!DKActionsPostSymbolicHotKey(stepHK)) break;

            // Closed-loop Space-transition poll (40ms intervals, up to 480ms timeout per swipe)
            for (int poll = 0; poll < 12; ++poll) {
                usleep(40000);
                uint64_t curSID = DKCurrentSpaceIDForDisplayIdentifier(sls, cid, identCopy);
                if (curSID != 0 && curSID != beforeSID) {
                    break;
                }
            }
        }
        (void)warpedCursor;
        dispatch_async(dispatch_get_main_queue(), ^{
            DKFocusSpecificWindow(pid, bestWID);
        });
    });
    return YES;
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

+ (BOOL)systemAutoSwooshSpacesEnabled {
    Boolean exists = false;
    Boolean dockVal = CFPreferencesGetAppBooleanValue(CFSTR("workspaces-auto-swoosh"), CFSTR("com.apple.dock"), &exists);
    if (exists) return (dockVal != false);
    Boolean globalExists = false;
    Boolean globalVal = CFPreferencesGetAppBooleanValue(CFSTR("AppleSpacesSwitchOnActivate"), kCFPreferencesAnyApplication, &globalExists);
    return globalExists ? (globalVal != false) : YES;
}

+ (int32_t)symbolicHotKeyIDForDesktopIndex:(NSInteger)desktopIndex {
    if (desktopIndex < 1 || desktopIndex > 16) return -1;
    return (int32_t)(118 + (desktopIndex - 1));
}

+ (BOOL)shouldSkipCandidateWindowID:(CGWindowID)windowID
                    parkedWindowIDs:(nullable NSSet<NSNumber *> *)parkedWindowIDs {
    if (windowID == kCGNullWindowID) return YES;
    if (parkedWindowIDs.count == 0) return NO;
    return [parkedWindowIDs containsObject:@(windowID)];
}

+ (nullable NSDictionary<NSString *, id> *)spaceSwitchPlanForDisplays:(NSArray<NSDictionary *> *)displays
                                                        targetSpaceID:(uint64_t)targetSpaceID {
    if (targetSpaceID == 0 || displays.count == 0) return nil;
    for (NSDictionary *d in displays) {
        if (![d isKindOfClass:[NSDictionary class]]) continue;
        NSString *displayIdent = [d[@"Display Identifier"] isKindOfClass:[NSString class]]
            ? d[@"Display Identifier"]
            : @"Main";
        NSDictionary *curD = [d[@"Current Space"] isKindOfClass:[NSDictionary class]] ? d[@"Current Space"] : nil;
        uint64_t curSID = [curD[@"ManagedSpaceID"] unsignedLongLongValue] ?: [curD[@"id64"] unsignedLongLongValue];
        NSArray<NSDictionary *> *rawSpaces = [d[@"Spaces"] isKindOfClass:[NSArray class]] ? d[@"Spaces"] : @[];

        NSInteger curSlot = -1;
        NSInteger targetSlot = -1;
        NSInteger targetDesktopIdx = 0;
        BOOL targetIsFS = NO;
        NSInteger desktopCounter = 0;

        for (NSUInteger i = 0; i < rawSpaces.count; ++i) {
            NSDictionary *sd = rawSpaces[i];
            if (![sd isKindOfClass:[NSDictionary class]]) continue;
            uint64_t sid = [sd[@"ManagedSpaceID"] unsignedLongLongValue] ?: [sd[@"id64"] unsignedLongLongValue];
            if (sid == 0) continue;
            BOOL isFS = ([sd[@"type"] integerValue] == 4);
            if (!isFS) desktopCounter++;
            if (sid == curSID) {
                curSlot = (NSInteger)i;
            }
            if (sid == targetSpaceID) {
                targetSlot = (NSInteger)i;
                targetIsFS = isFS;
                targetDesktopIdx = isFS ? 0 : desktopCounter;
            }
        }

        if (targetSlot >= 0) {
            NSInteger delta = (curSlot >= 0) ? (targetSlot - curSlot) : 0;
            return @{
                @"displayIdentifier": displayIdent,
                @"currentSpaceID": @(curSID),
                @"targetSpaceID": @(targetSpaceID),
                @"currentSlot": @(curSlot),
                @"targetSlot": @(targetSlot),
                @"delta": @(delta),
                @"desktopIndex": @(targetDesktopIdx),
                @"isFS": @(targetIsFS),
            };
        }
    }
    return nil;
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

        BOOL isFinder = tile.isFinder || [running.bundleIdentifier isEqualToString:@"com.apple.finder"];
        NSSet<NSNumber *> *parkedIDs = [self.delegate respondsToSelector:@selector(actionsParkedWindowIDs:)]
            ? [self.delegate actionsParkedWindowIDs:self]
            : nil;
        BOOL hasVisibleOnCurrentSpace = DKHasVisibleStandardWindowForPID(running.processIdentifier, parkedIDs);

        // 1:1 macOS Dock `workspaces-auto-swoosh`:
        // If this running app has NO visible window on the current Space, check if it owns an open
        // window or Fullscreen Space on another Desktop Space and swoosh back to that Space cleanly!
        BOOL swooshedSpace = NO;
        if (!hasVisibleOnCurrentSpace) {
            swooshedSpace = DKAutoSwooshToSpaceWithWindowForPID(running.processIdentifier, isFinder, parkedIDs);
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

        if (swooshedSpace) {
            pid_t targetPID = running.processIdentifier;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(140 * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
                NSRunningApplication *stillRunning = [NSRunningApplication runningApplicationWithProcessIdentifier:targetPID];
                if (stillRunning && !stillRunning.isTerminated) {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
                    [stillRunning activateWithOptions:(NSApplicationActivateAllWindows | NSApplicationActivateIgnoringOtherApps)];
#pragma clang diagnostic pop
                    BOOL dummy = NO;
                    DKAXRaiseOrUnminimizeWindowForPID(targetPID, &dummy);
                }
            });
            return;
        }

        BOOL axRaised = NO;
        BOOL hasVisible = hasVisibleOnCurrentSpace;
        BOOL axHasVisible = NO;
        axRaised = DKAXRaiseOrUnminimizeWindowForPID(running.processIdentifier, &axHasVisible);
        if (axHasVisible) hasVisible = YES;

        // Send reopen via NSWorkspace only when the app truly has no visible/raised window
        // (or non-Finder apps without Accessibility raise), so background apps ALWAYS come
        // forward cleanly while Finder never spawns or re-animates a duplicate window.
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

+ (BOOL)isProtectedTrashURL:(NSURL *)url {
    if (!url || !url.isFileURL) return YES;
    NSString *stdPath = [[url.URLByStandardizingPath path] stringByStandardizingPath];
    if (stdPath.length == 0 || [stdPath isEqualToString:@"/"]) return YES;

    // Never allow trashing macOS core system roots, Trash itself, or the running Cove app bundle.
    NSArray<NSString *> *protectedExact = @[
        @"/", @"/System", @"/Applications", @"/Library", @"/Users", @"/Volumes",
        @"/usr", @"/bin", @"/sbin", @"/private", @"/etc", @"/var", @"/tmp",
        NSHomeDirectory(),
        [NSHomeDirectory() stringByAppendingPathComponent:@".Trash"],
    ];
    for (NSString *exact in protectedExact) {
        if ([stdPath isEqualToString:exact]) return YES;
    }
    if ([stdPath hasPrefix:@"/System/"] ||
        [stdPath hasPrefix:@"/usr/"] ||
        [stdPath hasPrefix:@"/bin/"] ||
        [stdPath hasPrefix:@"/sbin/"] ||
        [stdPath hasPrefix:@"/Library/Apple/"]) {
        return YES;
    }
    NSString *trashRoot = [NSHomeDirectory() stringByAppendingPathComponent:@".Trash/"];
    if ([stdPath hasPrefix:trashRoot]) return YES;

    NSString *selfBundlePath = [NSBundle.mainBundle.bundlePath stringByStandardizingPath];
    if (selfBundlePath.length > 1 && [selfBundlePath hasSuffix:@".app"] &&
        ([stdPath isEqualToString:selfBundlePath] || [stdPath hasPrefix:[selfBundlePath stringByAppendingString:@"/"]])) {
        return YES;
    }
    return NO;
}

- (BOOL)handleFileDrop:(NSArray<NSURL *> *)fileURLs ontoTile:(DKTile *)tile confirmTrash:(BOOL)confirmTrash {
    if (fileURLs.count == 0 || !tile) return NO;

    if (tile.kind == DKTileKindTrash) {
        // Exact macOS 14-27 Dock.app DOCKTrashTile dragDrop: behavior:
        // 1. Removable volumes / DMGs -> DiskArbitration unmount + eject (0x100051980).
        BOOL allVolumes = YES;
        for (NSURL *u in fileURLs) {
            if (![DKActions isRemovableVolumeURL:u]) {
                allVolumes = NO;
                break;
            }
        }
        if (allVolumes) {
            for (NSURL *volURL in fileURLs) {
                [DKActions ejectVolumeAtURL:volURL completion:nil];
            }
            return YES;
        }

        // 2. Files, folders, and non-system .app bundles -> filter protected OS roots & move to Trash.
        NSMutableArray<NSURL *> *trashableURLs = [NSMutableArray arrayWithCapacity:fileURLs.count];
        for (NSURL *u in fileURLs) {
            if (!u.isFileURL) continue;
            if ([DKActions isProtectedTrashURL:u]) continue;
            if (![NSFileManager.defaultManager fileExistsAtPath:u.path]) continue;
            [trashableURLs addObject:u];
        }
        if (trashableURLs.count == 0) {
            if (self.model.observeSystem) {
                NSBeep();
            }
            return NO;
        }

        if (confirmTrash) {
            NSAlert *alert = [[NSAlert alloc] init];
            alert.alertStyle = NSAlertStyleWarning;
            alert.messageText = NSLocalizedString(@"Move to Trash?", nil);
            alert.informativeText = [NSString stringWithFormat:NSLocalizedString(@"Move %lu item(s) to the Trash?", nil), (unsigned long)trashableURLs.count];
            [alert addButtonWithTitle:NSLocalizedString(@"Move to Trash", nil)];
            [alert addButtonWithTitle:NSLocalizedString(@"Cancel", nil)];
            if ([alert runModal] != NSAlertFirstButtonReturn) {
                return NO;
            }
        }

        // Exact Dock.app 14.6.1 / 15.8.4 / 26.7.4 / 27.2.1 (0x1000518f4):
        // Move to Trash directly on background queue with Finder Put-Back support (NSWorkspace recycleURLs:)
        // plus NSFileManager trashItemAtURL: fallback for any item recycleURLs: cannot handle,
        // then play SystemSoundID 0x10 (drag-to-trash paper crumple) and refresh Trash full icon.
        NSArray<NSURL *> *urlsToTrash = [trashableURLs copy];
        BOOL playSound = self.model.observeSystem;
        __weak typeof(self) weakSelf = self;

        void (^finishTrash)(BOOL) = ^(BOOL anyTrashed) {
            if (anyTrashed && playSound) {
                AudioServicesPlaySystemSound((SystemSoundID)0x10);
            }
            dispatch_async(dispatch_get_main_queue(), ^{
                __strong typeof(weakSelf) s = weakSelf;
                if (!s) return;
                if (anyTrashed) {
                    // Remove any pinned Dock tile whose underlying file/app was just trashed
                    NSMutableSet<NSString *> *trashedPaths = [NSMutableSet setWithCapacity:urlsToTrash.count];
                    for (NSURL *u in urlsToTrash) {
                        if (u.path.length > 0) [trashedPaths addObject:u.path.stringByStandardizingPath];
                    }
                    NSArray<DKTile *> *snapshot = [s.model.allTiles copy];
                    for (DKTile *t in snapshot) {
                        if (!t.isRemovable || t.path.length == 0) continue;
                        if ([trashedPaths containsObject:t.path.stringByStandardizingPath] &&
                            ![NSFileManager.defaultManager fileExistsAtPath:t.path]) {
                            [s.model removeTile:t];
                        }
                    }
                    [s.model.trashMonitor refreshNow];
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(200 * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
                        [weakSelf.model.trashMonitor refreshNow];
                    });
                    [s.model checkBrokenPinnedTiles];
                } else if (playSound) {
                    NSBeep();
                }
            });
        };

        if (!self.model.observeSystem) {
            // Deterministic synchronous path for unit tests (NSWorkspace recycleURLs: requires live Finder IPC)
            NSFileManager *fm = NSFileManager.defaultManager;
            BOOL anyTrashed = NO;
            for (NSURL *u in urlsToTrash) {
                if ([fm trashItemAtURL:u resultingItemURL:NULL error:nil]) {
                    anyTrashed = YES;
                }
            }
            finishTrash(anyTrashed);
            return anyTrashed;
        }

        [NSWorkspace.sharedWorkspace recycleURLs:urlsToTrash
                               completionHandler:^(NSDictionary<NSURL *, NSURL *> *newURLs, NSError * _Nullable error) {
            BOOL anyTrashed = (newURLs.count > 0);
            if (error != nil || newURLs.count < urlsToTrash.count) {
                dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
                    NSFileManager *fm = NSFileManager.defaultManager;
                    BOOL fallbackOk = anyTrashed;
                    for (NSURL *u in urlsToTrash) {
                        if (newURLs[u] != nil) continue;
                        if (![fm fileExistsAtPath:u.path]) {
                            fallbackOk = YES;
                            continue;
                        }
                        if ([fm trashItemAtURL:u resultingItemURL:NULL error:nil]) {
                            fallbackOk = YES;
                        }
                    }
                    finishTrash(fallbackOk);
                });
                return;
            }
            finishTrash(anyTrashed);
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
            if (DKTileIsAppsLauncherTile(tile) && self.model.preferences.useZAppsLauncher &&
                [self.delegate respondsToSelector:@selector(actionsDidRequestToggleZAppsLauncher:)] &&
                [self.delegate actionsDidRequestToggleZAppsLauncher:self]) {
                return YES;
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
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(200 * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
                        [weakSelf.model.trashMonitor refreshNow];
                    });
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(750 * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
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

        case DKMenuCommandOpenAtLogin: {
            NSURL *appURL = tile ? DKResolveURLForTile(tile) : nil;
            if (!appURL) return NO;
            BOOL cur = DKIsAppURLInLoginItems(appURL);
            return DKSetAppURLInLoginItems(appURL, !cur);
        }

        case DKMenuCommandShowAllWindows: {
            NSRunningApplication *app = tile ? [self runningAppForTile:tile] : nil;
            if (!app) return NO;
            [app unhide];
            if ([self.delegate respondsToSelector:@selector(actions:didRequestAppExposeForTile:)] &&
                [self.delegate actions:self didRequestAppExposeForTile:tile]) {
                return YES;
            }
            // Exact Dock.app action: AXExposeShowAllWindows on com.apple.dock AXApplicationDockItem
            if (DKPerformNativeAppExposeForBundleID(tile.bundleIdentifier ?: app.bundleIdentifier, app.processIdentifier)) {
                return YES;
            }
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

        case DKMenuCommandRecentsApplications:
        case DKMenuCommandRecentsDocuments:
        case DKMenuCommandRecentsServers:
        case DKMenuCommandRecentsVolumes:
        case DKMenuCommandRecentsItems: {
            if (!tile || tile.kind != DKTileKindFolder || tile.recentsListType == 0) return NO;
            tile.recentsListType = command - DKMenuCommandRecentsApplications + 1;
            tile.label = [DKPreferences labelForRecentsListType:tile.recentsListType];
            [self.model persistLayout];
            [tile refreshIconForDarkAppearance:self.model.darkAppearance trashFull:self.model.trashMonitor.isTrashFull];
            if ([self.model.delegate respondsToSelector:@selector(dockModelDidUpdateIcons:)]) {
                [self.model.delegate dockModelDidUpdateIcons:self.model];
            }
            return YES;
        }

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
            [self.model persistLayout];
            [tile refreshIconForDarkAppearance:self.model.darkAppearance trashFull:self.model.trashMonitor.isTrashFull];
            if ([self.model.delegate respondsToSelector:@selector(dockModelDidUpdateIcons:)]) {
                [self.model.delegate dockModelDidUpdateIcons:self.model];
            }
            return YES;

        case DKMenuCommandDisplayAsFolder:
        case DKMenuCommandDisplayAsStack:
            if (!tile || tile.kind != DKTileKindFolder) return NO;
            tile.displayAs = (command == DKMenuCommandDisplayAsFolder) ? DKStackDisplayAsFolder : DKStackDisplayAsStack;
            [self.model persistLayout];
            [tile refreshIconForDarkAppearance:self.model.darkAppearance trashFull:self.model.trashMonitor.isTrashFull];
            if ([self.model.delegate respondsToSelector:@selector(dockModelDidUpdateIcons:)]) {
                [self.model.delegate dockModelDidUpdateIcons:self.model];
            }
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
            [self.model persistLayout];
            [tile refreshIconForDarkAppearance:self.model.darkAppearance trashFull:self.model.trashMonitor.isTrashFull];
            if ([self.model.delegate respondsToSelector:@selector(dockModelDidUpdateIcons:)]) {
                [self.model.delegate dockModelDidUpdateIcons:self.model];
            }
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
            if (self.model.observeSystem) {
                [self.model syncRunningApplications];
            }
            [self.model refreshRecentsVisibilityAnimated:YES];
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

        case DKMenuCommandTogglePrivacyShield:
            p.privacyShieldMode = (p.privacyShieldMode == DKPrivacyShieldModeOff)
                ? DKPrivacyShieldModeAlwaysOn
                : DKPrivacyShieldModeOff;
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

        case DKMenuCommandEject: {
            if (!tile || tile.path.length == 0) return NO;
            NSURL *volURL = [NSURL fileURLWithPath:tile.path];
            if (![DKActions isRemovableVolumeURL:volURL]) return NO;
            __weak typeof(self) weakSelf = self;
            [DKActions ejectVolumeAtURL:volURL completion:^(BOOL success, NSString * _Nullable errorMessage) {
                __strong typeof(weakSelf) s = weakSelf;
                if (success && s) {
                    [s.model removeTile:tile];
                } else if (!success && errorMessage.length > 0) {
                    NSAlert *alert = [[NSAlert alloc] init];
                    alert.alertStyle = NSAlertStyleWarning;
                    alert.messageText = [NSString stringWithFormat:NSLocalizedString(@"The disk “%@” wasn’t ejected because one or more programs may be using it.", nil), tile.label ?: volURL.lastPathComponent];
                    alert.informativeText = errorMessage;
                    [alert addButtonWithTitle:NSLocalizedString(@"OK", nil)];
                    [alert runModal];
                }
            }];
            return YES;
        }

        default:
            return NO;
    }
}

#pragma mark - Removable Volumes & Exact Dock.app DiskArbitration Eject (0x100051980)

typedef CFTypeRef DKDASessionRef;
typedef CFTypeRef DKDADiskRef;
typedef CFTypeRef DKDADissenterRef;
typedef void (*DKDADiskCB)(DKDADiskRef disk, DKDADissenterRef dissenter, void *context);
typedef DKDASessionRef (*DKDASessionCreateFn)(CFAllocatorRef allocator);
typedef void (*DKDASessionSetDispatchQueueFn)(DKDASessionRef session, dispatch_queue_t queue);
typedef DKDADiskRef (*DKDADiskCreateFromVolumePathFn)(CFAllocatorRef allocator, DKDASessionRef session, CFURLRef path);
typedef DKDADiskRef (*DKDADiskCopyWholeDiskFn)(DKDADiskRef disk);
typedef void (*DKDADiskUnmountFn)(DKDADiskRef disk, uint32_t options, DKDADiskCB callback, void *context);
typedef void (*DKDADiskEjectFn)(DKDADiskRef disk, uint32_t options, DKDADiskCB callback, void *context);
typedef CFStringRef (*DKDADissenterGetStatusStringFn)(DKDADissenterRef dissenter);

typedef struct {
    DKDASessionRef session;
    DKDADiskRef targetDisk;
    DKDADiskEjectFn ejectFn;
    DKDASessionSetDispatchQueueFn setQueueFn;
    DKDADissenterGetStatusStringFn statusStringFn;
    CFTypeRef completionBlock;
} DKEjectContext;

static void DKEjectFinishContext(DKEjectContext *ctx, BOOL ok, NSString * _Nullable msg) {
    if (!ctx) return;
    if (ctx->setQueueFn && ctx->session) {
        ctx->setQueueFn(ctx->session, NULL);
    }
    void (^cb)(BOOL, NSString * _Nullable) = ctx->completionBlock
        ? (__bridge_transfer void (^)(BOOL, NSString * _Nullable))ctx->completionBlock
        : nil;
    ctx->completionBlock = NULL;
    if (ctx->targetDisk) CFRelease(ctx->targetDisk);
    if (ctx->session) CFRelease(ctx->session);
    free(ctx);
    if (cb) {
        dispatch_async(dispatch_get_main_queue(), ^{
            cb(ok, msg);
        });
    }
}

static void DKEjectDoneCallback(DKDADiskRef disk, DKDADissenterRef dissenter, void *context) {
    (void)disk;
    DKEjectContext *ctx = (DKEjectContext *)context;
    if (!ctx) return;
    NSString *errStr = nil;
    if (dissenter && ctx->statusStringFn) {
        CFStringRef s = ctx->statusStringFn(dissenter);
        if (s) errStr = [(__bridge NSString *)s copy];
    }
    DKEjectFinishContext(ctx, (dissenter == NULL), errStr);
}

static void DKUnmountDoneCallback(DKDADiskRef disk, DKDADissenterRef dissenter, void *context) {
    DKEjectContext *ctx = (DKEjectContext *)context;
    if (!ctx) return;
    if (dissenter != NULL) {
        NSString *errStr = nil;
        if (ctx->statusStringFn) {
            CFStringRef s = ctx->statusStringFn(dissenter);
            if (s) errStr = [(__bridge NSString *)s copy];
        }
        DKEjectFinishContext(ctx, NO, errStr);
        return;
    }
    // Mirror Dock.app 0x100051ac8: unmount succeeded -> DADiskEject(wholeDisk, 0, cb, ctx)
    if (ctx->ejectFn && disk) {
        ctx->ejectFn(disk, 0u, DKEjectDoneCallback, ctx);
    } else {
        DKEjectFinishContext(ctx, YES, nil);
    }
}

+ (BOOL)isRemovableVolumeURL:(NSURL *)url {
    if (!url || !url.isFileURL) return NO;
    NSString *stdPath = [url.URLByStandardizingPath path];
    if (stdPath.length == 0 || [stdPath isEqualToString:@"/"]) return NO;
    if ([stdPath hasPrefix:@"/System/Volumes/"]) return NO;

    NSNumber *isVolume = nil;
    [url getResourceValue:&isVolume forKey:NSURLIsVolumeKey error:nil];
    if (!isVolume.boolValue) return NO;

    NSNumber *isEjectable = nil;
    NSNumber *isRemovable = nil;
    NSNumber *isInternal = nil;
    [url getResourceValue:&isEjectable forKey:NSURLVolumeIsEjectableKey error:nil];
    [url getResourceValue:&isRemovable forKey:NSURLVolumeIsRemovableKey error:nil];
    [url getResourceValue:&isInternal forKey:NSURLVolumeIsInternalKey error:nil];

    if (isEjectable.boolValue || isRemovable.boolValue) return YES;
    if (isInternal != nil && !isInternal.boolValue) return YES;
    // Disk images mounted under /Volumes that aren't marked internal
    if ([stdPath hasPrefix:@"/Volumes/"] && isInternal == nil) return YES;
    return NO;
}

+ (void)ejectVolumeAtURL:(NSURL *)volumeURL
              completion:(void (^ _Nullable)(BOOL success, NSString * _Nullable errorMessage))completion {
    if (!volumeURL || !volumeURL.isFileURL) {
        if (completion) {
            dispatch_async(dispatch_get_main_queue(), ^{
                completion(NO, @"Invalid volume URL");
            });
        }
        return;
    }

    static void *sDA = NULL;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        sDA = dlopen("/System/Library/Frameworks/DiskArbitration.framework/DiskArbitration", RTLD_LAZY);
    });

    DKDASessionCreateFn createSession = sDA ? (DKDASessionCreateFn)dlsym(sDA, "DASessionCreate") : NULL;
    DKDASessionSetDispatchQueueFn setQueue = sDA ? (DKDASessionSetDispatchQueueFn)dlsym(sDA, "DASessionSetDispatchQueue") : NULL;
    DKDADiskCreateFromVolumePathFn createDisk = sDA ? (DKDADiskCreateFromVolumePathFn)dlsym(sDA, "DADiskCreateFromVolumePath") : NULL;
    DKDADiskCopyWholeDiskFn copyWhole = sDA ? (DKDADiskCopyWholeDiskFn)dlsym(sDA, "DADiskCopyWholeDisk") : NULL;
    DKDADiskUnmountFn unmountFn = sDA ? (DKDADiskUnmountFn)dlsym(sDA, "DADiskUnmount") : NULL;
    DKDADiskEjectFn ejectFn = sDA ? (DKDADiskEjectFn)dlsym(sDA, "DADiskEject") : NULL;
    DKDADissenterGetStatusStringFn statusStrFn = sDA ? (DKDADissenterGetStatusStringFn)dlsym(sDA, "DADissenterGetStatusString") : NULL;

    if (!createSession || !setQueue || !createDisk || !unmountFn) {
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            NSError *err = nil;
            BOOL ok = [NSWorkspace.sharedWorkspace unmountAndEjectDeviceAtURL:volumeURL error:&err];
            if (completion) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    completion(ok, err.localizedDescription);
                });
            }
        });
        return;
    }

    // Exact Dock.app 0x1000519a0: dedicated "eject-queue" serial queue
    static dispatch_queue_t sEjectQueue = nil;
    static dispatch_once_t qOnce;
    dispatch_once(&qOnce, ^{
        sEjectQueue = dispatch_queue_create("eject-queue", DISPATCH_QUEUE_SERIAL);
    });

    dispatch_async(sEjectQueue, ^{
        DKDASessionRef session = createSession(kCFAllocatorDefault);
        if (!session) {
            if (completion) {
                dispatch_async(dispatch_get_main_queue(), ^{ completion(NO, @"Unable to create DiskArbitration session"); });
            }
            return;
        }
        DKDADiskRef disk = createDisk(kCFAllocatorDefault, session, (__bridge CFURLRef)volumeURL);
        if (!disk) {
            CFRelease(session);
            NSError *err = nil;
            BOOL ok = [NSWorkspace.sharedWorkspace unmountAndEjectDeviceAtURL:volumeURL error:&err];
            if (completion) {
                dispatch_async(dispatch_get_main_queue(), ^{ completion(ok, err.localizedDescription); });
            }
            return;
        }
        DKDADiskRef whole = copyWhole ? copyWhole(disk) : NULL;
        DKDADiskRef target = whole ? whole : (DKDADiskRef)CFRetain(disk);
        CFRelease(disk);

        DKEjectContext *ctx = (DKEjectContext *)calloc(1, sizeof(DKEjectContext));
        ctx->session = session;
        ctx->targetDisk = target;
        ctx->ejectFn = ejectFn;
        ctx->setQueueFn = setQueue;
        ctx->statusStringFn = statusStrFn;
        ctx->completionBlock = completion ? CFBridgingRetain([completion copy]) : NULL;

        setQueue(session, sEjectQueue);
        // Exact Dock.app 0x100051a6c: kDADiskUnmountOptionWhole (0x1)
        unmountFn(target, 0x1u, DKUnmountDoneCallback, ctx);
    });
}

+ (BOOL)applicationAtURL:(NSURL *)appURL canOpenFileURLs:(NSArray<NSURL *> *)fileURLs {
    if (!appURL.isFileURL || fileURLs.count == 0) return NO;
    for (NSURL *f in fileURLs) {
        if (!f.isFileURL) return NO;
        // Never treat dropping a .app onto another .app as "open with" unless forced with Cmd+Option
        if ([f.pathExtension.lowercaseString isEqualToString:@"app"]) {
            return NO;
        }
        Boolean accepts = false;
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
        OSStatus err = LSCanURLAcceptURL((__bridge CFURLRef)f,
                                         (__bridge CFURLRef)appURL,
                                         kLSRolesAll,
                                         kLSAcceptDefault,
                                         &accepts);
#pragma clang diagnostic pop
        if (err == noErr && accepts) {
            return YES;
        }
    }
    return NO;
}

#pragma mark - Stack Contents

+ (NSArray<NSURL *> *)resolvedItemsForStackTile:(DKTile *)tile {
    NSInteger type = tile.recentsListType;
    if (type == 0) return [self sortedContentsOfFolderAtPath:tile.path ?: @"" sortBy:tile.sortBy];
    if (type == 4) {
        return [NSFileManager.defaultManager mountedVolumeURLsIncludingResourceValuesForKeys:nil
            options:NSVolumeEnumerationSkipHiddenVolumes] ?: @[];
    }

    const char *key = NULL;
    switch (type) {
        case 1: key = "kLSSharedFileListRecentApplicationItems"; break;
        case 2: key = "kLSSharedFileListRecentDocumentItems"; break;
        case 3: key = "kLSSharedFileListRecentServerItems"; break;
        case 5: key = "kLSSharedFileListFavoriteItems"; break;
        default: return @[];
    }
    DKLSSharedFileListCreateFn create = (DKLSSharedFileListCreateFn)dlsym(RTLD_DEFAULT, "LSSharedFileListCreate");
    DKLSSharedFileListCopySnapshotFn snapshot = (DKLSSharedFileListCopySnapshotFn)dlsym(RTLD_DEFAULT, "LSSharedFileListCopySnapshot");
    DKLSSharedFileListItemCopyResolvedURLFn resolve = (DKLSSharedFileListItemCopyResolvedURLFn)dlsym(RTLD_DEFAULT, "LSSharedFileListItemCopyResolvedURL");
    const CFStringRef *listKey = (const CFStringRef *)dlsym(RTLD_DEFAULT, key);
    if (create && snapshot && resolve && listKey && *listKey) {
        CFTypeRef list = create(kCFAllocatorDefault, *listKey, NULL);
        if (list) {
            CFArrayRef items = snapshot(list, NULL);
            CFRelease(list);
            if (items) {
                NSMutableOrderedSet<NSURL *> *urls = [NSMutableOrderedSet orderedSet];
                const UInt32 noInteractionOrMount = 0x3u; // Same resolve flags as per-app recent documents.
                for (CFIndex i = 0; i < CFArrayGetCount(items) && urls.count < 60; ++i) {
                    CFURLRef resolved = resolve(CFArrayGetValueAtIndex(items, i), noInteractionOrMount, NULL);
                    if (resolved) [urls addObject:CFBridgingRelease(resolved)];
                }
                CFRelease(items);
                if (urls.count > 0) return urls.array;
            }
        }
    }

    if (type == 2) return NSDocumentController.sharedDocumentController.recentDocumentURLs ?: @[];
    if (type == 1 && tile.recentApplicationURLsProvider) return tile.recentApplicationURLsProvider();
    return @[];
}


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
