#import "DKAppMenuProvider.h"
#import <ApplicationServices/ApplicationServices.h>
#import <CoreGraphics/CoreGraphics.h>

@implementation DKAppCustomMenuItem

- (instancetype)init {
    self = [super init];
    if (self) {
        _title = @"";
        _enabled = YES;
        _state = NSControlStateValueOff;
        _actionKind = @"";
        _hiddenItemIndex = -1;
    }
    return self;
}

+ (instancetype)separatorItem {
    DKAppCustomMenuItem *it = [[DKAppCustomMenuItem alloc] init];
    it.separator = YES;
    it.enabled = NO;
    return it;
}

@end

#pragma mark - AX Low-Level Helpers (Strictly Bounded Timeouts)

static NSString * _Nullable DKAMCopyStringAttr(AXUIElementRef el, CFStringRef attr) {
    if (!el) return nil;
    CFTypeRef val = NULL;
    if (AXUIElementCopyAttributeValue(el, attr, &val) != kAXErrorSuccess || !val) {
        return nil;
    }
    NSString *out = nil;
    if (CFGetTypeID(val) == CFStringGetTypeID()) {
        out = [(__bridge NSString *)val copy];
    }
    CFRelease(val);
    return out;
}

static BOOL DKAMCopyBoolAttr(AXUIElementRef el, CFStringRef attr, BOOL defaultVal) {
    if (!el) return defaultVal;
    CFTypeRef val = NULL;
    if (AXUIElementCopyAttributeValue(el, attr, &val) != kAXErrorSuccess || !val) {
        return defaultVal;
    }
    BOOL out = defaultVal;
    if (CFGetTypeID(val) == CFBooleanGetTypeID()) {
        out = CFBooleanGetValue((CFBooleanRef)val);
    }
    CFRelease(val);
    return out;
}

static NSInteger DKAMCopyIntAttr(AXUIElementRef el, CFStringRef attr, NSInteger defaultVal) {
    if (!el) return defaultVal;
    CFTypeRef val = NULL;
    if (AXUIElementCopyAttributeValue(el, attr, &val) != kAXErrorSuccess || !val) {
        return defaultVal;
    }
    NSInteger out = defaultVal;
    if (CFGetTypeID(val) == CFNumberGetTypeID()) {
        long long v = 0;
        if (CFNumberGetValue((CFNumberRef)val, kCFNumberLongLongType, &v)) {
            out = (NSInteger)v;
        }
    }
    CFRelease(val);
    return out;
}

// AXMenuItemCmdModifiers bitmask:
// 0 = Cmd only, 1 = Cmd+Shift, 2 = Cmd+Option, 4 = Cmd+Control, 8 = no Cmd
static NSString * _Nullable DKAMShortcutSignatureForMenuItem(AXUIElementRef item) {
    NSString *ch = DKAMCopyStringAttr(item, CFSTR("AXMenuItemCmdChar"));
    if (ch.length == 0) return nil;
    NSInteger mods = DKAMCopyIntAttr(item, CFSTR("AXMenuItemCmdModifiers"), 0);
    return [NSString stringWithFormat:@"%@:%ld", ch.uppercaseString, (long)mods];
}

// Finds first matching enabled AXMenuItem in app's AXMenuBar by shortcut signature (locale-independent)
// or exact title fallback. Returns retained AXUIElementRef (caller must CFRelease).
static AXUIElementRef _Nullable DKAMFindMenuBarItem(pid_t pid,
                                                    NSString * _Nullable shortcutSig,
                                                    NSArray<NSString *> * _Nullable menuPath,
                                                    NSString * _Nullable * _Nullable outMenuTitle,
                                                    NSString * _Nullable * _Nullable outItemTitle) {
    if (pid <= 0 || !AXIsProcessTrusted()) return NULL;
    AXUIElementRef appEl = AXUIElementCreateApplication(pid);
    if (!appEl) return NULL;
    AXUIElementSetMessagingTimeout(appEl, 0.08f);

    CFTypeRef mbVal = NULL;
    if (AXUIElementCopyAttributeValue(appEl, kAXMenuBarAttribute, &mbVal) != kAXErrorSuccess || !mbVal) {
        CFRelease(appEl);
        return NULL;
    }

    AXUIElementRef found = NULL;
    CFTypeRef topChildrenVal = NULL;
    if (AXUIElementCopyAttributeValue((AXUIElementRef)mbVal, kAXChildrenAttribute, &topChildrenVal) == kAXErrorSuccess && topChildrenVal) {
        if (CFGetTypeID(topChildrenVal) == CFArrayGetTypeID()) {
            CFArrayRef topItems = (CFArrayRef)topChildrenVal;
            CFIndex topCount = MIN(CFArrayGetCount(topItems), (CFIndex)10);
            // Index 0 is Apple menu, 1 is App menu, 2 is File, 3..9 are Edit/View/Go/Window/etc.
            for (CFIndex ti = 1; ti < topCount && !found; ++ti) {
                AXUIElementRef mbItem = (AXUIElementRef)CFArrayGetValueAtIndex(topItems, ti);
                NSString *topTitle = DKAMCopyStringAttr(mbItem, kAXTitleAttribute) ?: @"";
                if (menuPath.count >= 2 && menuPath[0].length > 0 && ![topTitle isEqualToString:menuPath[0]]) {
                    continue;
                }
                CFTypeRef subArrVal = NULL;
                if (AXUIElementCopyAttributeValue(mbItem, kAXChildrenAttribute, &subArrVal) != kAXErrorSuccess || !subArrVal) {
                    continue;
                }
                if (CFGetTypeID(subArrVal) == CFArrayGetTypeID() && CFArrayGetCount((CFArrayRef)subArrVal) > 0) {
                    AXUIElementRef subMenu = (AXUIElementRef)CFArrayGetValueAtIndex((CFArrayRef)subArrVal, 0);
                    CFTypeRef itemsVal = NULL;
                    if (AXUIElementCopyAttributeValue(subMenu, kAXChildrenAttribute, &itemsVal) == kAXErrorSuccess && itemsVal) {
                        if (CFGetTypeID(itemsVal) == CFArrayGetTypeID()) {
                            CFArrayRef items = (CFArrayRef)itemsVal;
                            CFIndex n = MIN(CFArrayGetCount(items), (CFIndex)36);
                            for (CFIndex j = 0; j < n; ++j) {
                                AXUIElementRef mi = (AXUIElementRef)CFArrayGetValueAtIndex(items, j);
                                NSString *title = DKAMCopyStringAttr(mi, kAXTitleAttribute);
                                if (title.length == 0) continue;
                                BOOL match = NO;
                                if (shortcutSig.length > 0) {
                                    NSString *sig = DKAMShortcutSignatureForMenuItem(mi);
                                    if (sig && [sig isEqualToString:shortcutSig]) {
                                        match = YES;
                                    }
                                }
                                if (!match && menuPath.count >= 2 && [title isEqualToString:menuPath[1]]) {
                                    match = YES;
                                }
                                if (match) {
                                    if (outMenuTitle) *outMenuTitle = topTitle;
                                    if (outItemTitle) *outItemTitle = title;
                                    found = (AXUIElementRef)CFRetain(mi);
                                    break;
                                }
                            }
                        }
                        CFRelease(itemsVal);
                    }
                }
                CFRelease(subArrVal);
            }
        }
        CFRelease(topChildrenVal);
    }

    CFRelease(mbVal);
    CFRelease(appEl);
    return found;
}

// Fast single-pass AXMenuBar scan returning a map of shortcutSignature -> {menuTitle, itemTitle, enabled}
// Also detects Finder's "New Smart Folder" (no shortcut; sits right before Cmd+T in File menu) under key @"SMART_FOLDER".
static NSDictionary<NSString *, NSDictionary *> *DKAMScanAppMenuBarShortcuts(pid_t pid, NSSet<NSString *> *wantedSigs) {
    if (pid <= 0 || wantedSigs.count == 0 || !AXIsProcessTrusted()) return @{};
    AXUIElementRef appEl = AXUIElementCreateApplication(pid);
    if (!appEl) return @{};
    AXUIElementSetMessagingTimeout(appEl, 0.06f);

    BOOL wantSmartFolder = [wantedSigs containsObject:@"SMART_FOLDER"];
    NSMutableDictionary<NSString *, NSDictionary *> *result = [NSMutableDictionary dictionary];
    CFTypeRef mbVal = NULL;
    if (AXUIElementCopyAttributeValue(appEl, kAXMenuBarAttribute, &mbVal) == kAXErrorSuccess && mbVal) {
        CFTypeRef topChildrenVal = NULL;
        if (AXUIElementCopyAttributeValue((AXUIElementRef)mbVal, kAXChildrenAttribute, &topChildrenVal) == kAXErrorSuccess && topChildrenVal) {
            if (CFGetTypeID(topChildrenVal) == CFArrayGetTypeID()) {
                CFArrayRef topItems = (CFArrayRef)topChildrenVal;
                CFIndex topCount = MIN(CFArrayGetCount(topItems), (CFIndex)8);
                for (CFIndex ti = 2; ti < topCount && result.count < wantedSigs.count; ++ti) {
                    AXUIElementRef mbItem = (AXUIElementRef)CFArrayGetValueAtIndex(topItems, ti);
                    NSString *topTitle = DKAMCopyStringAttr(mbItem, kAXTitleAttribute) ?: @"";
                    CFTypeRef subArrVal = NULL;
                    if (AXUIElementCopyAttributeValue(mbItem, kAXChildrenAttribute, &subArrVal) != kAXErrorSuccess || !subArrVal) {
                        continue;
                    }
                    if (CFGetTypeID(subArrVal) == CFArrayGetTypeID() && CFArrayGetCount((CFArrayRef)subArrVal) > 0) {
                        AXUIElementRef subMenu = (AXUIElementRef)CFArrayGetValueAtIndex((CFArrayRef)subArrVal, 0);
                        CFTypeRef itemsVal = NULL;
                        if (AXUIElementCopyAttributeValue(subMenu, kAXChildrenAttribute, &itemsVal) == kAXErrorSuccess && itemsVal) {
                            if (CFGetTypeID(itemsVal) == CFArrayGetTypeID()) {
                                CFArrayRef items = (CFArrayRef)itemsVal;
                                CFIndex n = MIN(CFArrayGetCount(items), (CFIndex)28);
                                NSString *prevNoShortcutTitle = nil;
                                BOOL prevNoShortcutEnabled = YES;
                                for (CFIndex j = 0; j < n && result.count < wantedSigs.count; ++j) {
                                    AXUIElementRef mi = (AXUIElementRef)CFArrayGetValueAtIndex(items, j);
                                    NSString *title = DKAMCopyStringAttr(mi, kAXTitleAttribute);
                                    NSString *sig = DKAMShortcutSignatureForMenuItem(mi);
                                    BOOL enabled = DKAMCopyBoolAttr(mi, kAXEnabledAttribute, YES);

                                    if (wantSmartFolder && ti == 2 && !result[@"SMART_FOLDER"]) {
                                        if ([sig isEqualToString:@"T:0"] && prevNoShortcutTitle.length > 0) {
                                            result[@"SMART_FOLDER"] = @{
                                                @"menuTitle": topTitle,
                                                @"title": prevNoShortcutTitle,
                                                @"enabled": @(prevNoShortcutEnabled),
                                            };
                                        }
                                        if (sig.length == 0 && title.length > 0) {
                                            prevNoShortcutTitle = title;
                                            prevNoShortcutEnabled = enabled;
                                        } else {
                                            prevNoShortcutTitle = nil;
                                        }
                                    }

                                    if (!sig || ![wantedSigs containsObject:sig] || result[sig] != nil) continue;
                                    if (title.length == 0) continue;
                                    result[sig] = @{
                                        @"menuTitle": topTitle,
                                        @"title": title,
                                        @"enabled": @(enabled),
                                    };
                                }
                            }
                            CFRelease(itemsVal);
                        }
                    }
                    CFRelease(subArrVal);
                }
            }
            CFRelease(topChildrenVal);
        }
        CFRelease(mbVal);
    }
    CFRelease(appEl);
    return result;
}

#pragma mark - Stock Dock.app AXApplicationDockItem Locator (Tier 2 On-Demand)

static AXUIElementRef _Nullable DKAMFindStockDockItemForTile(DKTile *tile, pid_t pid, pid_t *outDockPID) {
    if (outDockPID) *outDockPID = 0;
    if (!AXIsProcessTrusted()) return NULL;
    NSRunningApplication *dockApp = [NSRunningApplication runningApplicationsWithBundleIdentifier:@"com.apple.dock"].firstObject;
    if (!dockApp || dockApp.isTerminated) return NULL;
    if (outDockPID) *outDockPID = dockApp.processIdentifier;

    NSString *bid = tile.bundleIdentifier;
    NSString *targetName = tile.label;
    if (pid > 0) {
        NSRunningApplication *r = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
        if (r.localizedName.length > 0) targetName = r.localizedName;
        if (bid.length == 0 && r.bundleIdentifier.length > 0) bid = r.bundleIdentifier;
    }

    AXUIElementRef dockEl = AXUIElementCreateApplication(dockApp.processIdentifier);
    if (!dockEl) return NULL;
    AXUIElementSetMessagingTimeout(dockEl, 0.15f);

    AXUIElementRef matched = NULL;
    CFTypeRef childrenVal = NULL;
    if (AXUIElementCopyAttributeValue(dockEl, kAXChildrenAttribute, &childrenVal) == kAXErrorSuccess && childrenVal) {
        if (CFGetTypeID(childrenVal) == CFArrayGetTypeID()) {
            CFArrayRef children = (CFArrayRef)childrenVal;
            for (CFIndex c = 0; c < CFArrayGetCount(children) && !matched; ++c) {
                AXUIElementRef listEl = (AXUIElementRef)CFArrayGetValueAtIndex(children, c);
                CFTypeRef itemsVal = NULL;
                if (AXUIElementCopyAttributeValue(listEl, kAXChildrenAttribute, &itemsVal) != kAXErrorSuccess || !itemsVal) continue;
                if (CFGetTypeID(itemsVal) == CFArrayGetTypeID()) {
                    CFArrayRef items = (CFArrayRef)itemsVal;
                    for (CFIndex i = 0; i < CFArrayGetCount(items); ++i) {
                        AXUIElementRef item = (AXUIElementRef)CFArrayGetValueAtIndex(items, i);
                        NSString *subrole = DKAMCopyStringAttr(item, kAXSubroleAttribute);
                        if (![subrole isEqualToString:@"AXApplicationDockItem"]) continue;

                        BOOL isMatch = NO;
                        CFTypeRef urlVal = NULL;
                        if (bid.length > 0 && AXUIElementCopyAttributeValue(item, kAXURLAttribute, &urlVal) == kAXErrorSuccess && urlVal) {
                            NSURL *u = nil;
                            if (CFGetTypeID(urlVal) == CFURLGetTypeID()) u = (__bridge NSURL *)urlVal;
                            else if (CFGetTypeID(urlVal) == CFStringGetTypeID()) u = [NSURL URLWithString:(__bridge NSString *)urlVal];
                            if (u.isFileURL) {
                                NSBundle *b = [NSBundle bundleWithURL:u];
                                if (b.bundleIdentifier && [b.bundleIdentifier isEqualToString:bid]) {
                                    isMatch = YES;
                                }
                            }
                            CFRelease(urlVal);
                        }
                        if (!isMatch && targetName.length > 0) {
                            NSString *t = DKAMCopyStringAttr(item, kAXTitleAttribute);
                            if (t && [t isEqualToString:targetName]) {
                                isMatch = YES;
                            }
                        }
                        if (isMatch) {
                            matched = (AXUIElementRef)CFRetain(item);
                            break;
                        }
                    }
                }
                CFRelease(itemsVal);
            }
        }
        CFRelease(childrenVal);
    }
    CFRelease(dockEl);
    return matched;
}

static void DKAMDismissStockDockMenu(pid_t dockPID) {
    if (dockPID <= 0) return;
    CGEventSourceRef src = CGEventSourceCreate(kCGEventSourceStateHIDSystemState);
    CGEventRef escDown = CGEventCreateKeyboardEvent(src, (CGKeyCode)53, true);
    CGEventRef escUp   = CGEventCreateKeyboardEvent(src, (CGKeyCode)53, false);
    if (escDown) {
        CGEventPostToPid(dockPID, escDown);
        CFRelease(escDown);
    }
    if (escUp) {
        CGEventPostToPid(dockPID, escUp);
        CFRelease(escUp);
    }
    if (src) CFRelease(src);
}

#pragma mark - DKAppMenuProvider

@implementation DKAppMenuProvider

+ (BOOL)isStandardDockSystemMenuTitle:(NSString *)title {
    if (title.length == 0) return YES;
    static NSSet<NSString *> *sStandardTitles = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        sStandardTitles = [NSSet setWithArray:@[
            // English DockMenus.plist items
            @"Options", @"Show All Windows", @"Hide", @"Hide Others", @"Show",
            @"Quit", @"Force Quit", @"Relaunch", @"Open",
            @"Keep in Dock", @"Remove from Dock", @"Open at Login", @"Show in Finder",
            @"Application Not Responding", @"Assign To",
            // Vietnamese macOS DockMenus.plist items
            @"Tùy chọn", @"Tuỳ chọn", @"Hiển thị tất cả cửa sổ", @"Ẩn", @"Ẩn các mục khác",
            @"Hiển thị", @"Thoát", @"Bắt buộc thoát", @"Khởi chạy lại", @"Mở",
            @"Giữ trong Dock", @"Xóa khỏi Dock", @"Mở khi đăng nhập", @"Hiển thị trong Finder",
            @"Ứng dụng không phản hồi", @"Gán cho",
        ]];
    });
    return [sStandardTitles containsObject:title];
}

+ (NSArray<NSDictionary<NSString *, id> *> *)finderRecentFoldersFromPlistPath:(nullable NSString *)plistPath
                                                                     maxCount:(NSUInteger)maxCount {
    if (maxCount == 0) return @[];
    NSArray *rawList = nil;
    if (plistPath.length > 0) {
        NSDictionary *pl = [NSDictionary dictionaryWithContentsOfFile:plistPath];
        if ([pl isKindOfClass:[NSDictionary class]] && [pl[@"FXRecentFolders"] isKindOfClass:[NSArray class]]) {
            rawList = pl[@"FXRecentFolders"];
        }
    } else {
        CFPropertyListRef val = CFPreferencesCopyAppValue(CFSTR("FXRecentFolders"), CFSTR("com.apple.finder"));
        if (val) {
            if (CFGetTypeID(val) == CFArrayGetTypeID()) {
                rawList = (__bridge_transfer NSArray *)val;
            } else {
                CFRelease(val);
            }
        }
        if (rawList.count == 0) {
            NSString *defPath = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Preferences/com.apple.finder.plist"];
            NSDictionary *pl = [NSDictionary dictionaryWithContentsOfFile:defPath];
            if ([pl isKindOfClass:[NSDictionary class]] && [pl[@"FXRecentFolders"] isKindOfClass:[NSArray class]]) {
                rawList = pl[@"FXRecentFolders"];
            }
        }
    }
    if (rawList.count == 0) return @[];

    NSMutableArray<NSDictionary<NSString *, id> *> *folders = [NSMutableArray array];
    NSMutableSet<NSString *> *seenPaths = [NSMutableSet set];
    for (id entry in rawList) {
        if (![entry isKindOfClass:[NSDictionary class]]) continue;
        NSDictionary *d = (NSDictionary *)entry;
        NSString *name = [d[@"name"] isKindOfClass:[NSString class]] ? d[@"name"] : nil;
        NSURL *url = nil;
        NSData *bm = [d[@"file-bookmark"] isKindOfClass:[NSData class]] ? d[@"file-bookmark"] : nil;
        if (bm.length > 0) {
            BOOL stale = NO;
            url = [NSURL URLByResolvingBookmarkData:bm
                                            options:(NSURLBookmarkResolutionWithoutUI | NSURLBookmarkResolutionWithoutMounting)
                                      relativeToURL:nil
                                bookmarkDataIsStale:&stale
                                              error:nil];
        }
        if (!url && [d[@"path"] isKindOfClass:[NSString class]]) {
            NSString *p = d[@"path"];
            if (p.length > 0) url = [NSURL fileURLWithPath:p];
        }
        if (!url || !url.isFileURL) continue;
        NSString *stdPath = url.path;
        if (stdPath.length == 0 || [seenPaths containsObject:stdPath]) continue;
        if (![NSFileManager.defaultManager fileExistsAtPath:stdPath]) continue;
        [seenPaths addObject:stdPath];
        NSString *display = (name.length > 0) ? name : ([NSFileManager.defaultManager displayNameAtPath:stdPath] ?: url.lastPathComponent);
        if (display.length == 0) continue;
        [folders addObject:@{ @"name": display, @"url": url }];
    }

    // Match Dock.app Finder menu alphabetical localized sorting (e.g. asan, build, CoreServices, Gần đây...)
    [folders sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        return [a[@"name"] localizedStandardCompare:b[@"name"]];
    }];
    if (folders.count > maxCount) {
        return [folders subarrayWithRange:NSMakeRange(0, maxCount)];
    }
    return folders;
}

+ (NSArray<NSDictionary<NSString *, NSString *> *> *)chromiumProfilesFromLocalStatePath:(NSString *)localStatePath
                                                                               maxCount:(NSUInteger)maxCount {
    if (localStatePath.length == 0 || maxCount == 0) return @[];
    NSData *data = [NSData dataWithContentsOfFile:localStatePath options:NSDataReadingMappedIfSafe error:nil];
    if (!data || data.length == 0 || data.length > 4 * 1024 * 1024) return @[];
    NSDictionary *json = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if (![json isKindOfClass:[NSDictionary class]]) return @[];
    NSDictionary *profileDict = [json[@"profile"] isKindOfClass:[NSDictionary class]] ? json[@"profile"] : nil;
    NSDictionary *infoCache = [profileDict[@"info_cache"] isKindOfClass:[NSDictionary class]] ? profileDict[@"info_cache"] : nil;
    if (infoCache.count <= 1) return @[]; // Only show profile switcher when multiple profiles exist

    NSMutableArray<NSDictionary<NSString *, NSString *> *> *out = [NSMutableArray array];
    for (NSString *dirName in infoCache) {
        if (![dirName isKindOfClass:[NSString class]] || dirName.length == 0) continue;
        NSDictionary *meta = [infoCache[dirName] isKindOfClass:[NSDictionary class]] ? infoCache[dirName] : nil;
        NSString *name = [meta[@"name"] isKindOfClass:[NSString class]] ? meta[@"name"] : dirName;
        if (name.length == 0) name = dirName;
        [out addObject:@{ @"dir": dirName, @"name": name }];
    }
    [out sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        return [a[@"name"] localizedStandardCompare:b[@"name"]];
    }];
    if (out.count > maxCount) {
        return [out subarrayWithRange:NSMakeRange(0, maxCount)];
    }
    return out;
}

+ (NSArray<NSURL *> *)vscodeRecentWorkspacesFromStoragePath:(NSString *)storagePath
                                                   maxCount:(NSUInteger)maxCount {
    if (storagePath.length == 0 || maxCount == 0) return @[];
    NSData *data = [NSData dataWithContentsOfFile:storagePath options:NSDataReadingMappedIfSafe error:nil];
    if (!data || data.length == 0 || data.length > 8 * 1024 * 1024) return @[];
    NSDictionary *json = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if (![json isKindOfClass:[NSDictionary class]]) return @[];

    NSMutableArray<NSString *> *uriStrings = [NSMutableArray array];
    NSDictionary *opened = [json[@"openedPathsList"] isKindOfClass:[NSDictionary class]] ? json[@"openedPathsList"] : nil;
    if ([opened[@"entries"] isKindOfClass:[NSArray class]]) {
        for (id e in (NSArray *)opened[@"entries"]) {
            if (![e isKindOfClass:[NSDictionary class]]) continue;
            NSString *u = [e[@"folderUri"] isKindOfClass:[NSString class]] ? e[@"folderUri"] : nil;
            if (!u && [e[@"workspace"] isKindOfClass:[NSDictionary class]]) {
                u = [e[@"workspace"][@"configPath"] isKindOfClass:[NSString class]] ? e[@"workspace"][@"configPath"] : nil;
            }
            if (u.length > 0) [uriStrings addObject:u];
        }
    }
    if (uriStrings.count == 0 && [opened[@"workspaces3"] isKindOfClass:[NSArray class]]) {
        for (id w in (NSArray *)opened[@"workspaces3"]) {
            if ([w isKindOfClass:[NSString class]]) {
                [uriStrings addObject:(NSString *)w];
            } else if ([w isKindOfClass:[NSDictionary class]] && [w[@"configURIPath"] isKindOfClass:[NSString class]]) {
                [uriStrings addObject:w[@"configURIPath"]];
            }
        }
    }

    NSMutableArray<NSURL *> *urls = [NSMutableArray array];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    for (NSString *raw in uriStrings) {
        if (urls.count >= maxCount) break;
        if (![raw hasPrefix:@"file://"]) continue;
        NSURL *u = [NSURL URLWithString:raw];
        if (!u || !u.isFileURL || u.path.length == 0) continue;
        if ([seen containsObject:u.path]) continue;
        if (![NSFileManager.defaultManager fileExistsAtPath:u.path]) continue;
        [seen addObject:u.path];
        [urls addObject:u];
    }
    return urls;
}

+ (NSArray<DKAppCustomMenuItem *> *)finderTier1ItemsForPID:(pid_t)pid notResponding:(BOOL)notResponding {
    NSMutableArray<DKAppCustomMenuItem *> *items = [NSMutableArray array];

    // 1. Exact macOS Finder Dock menu commands (localized directly from Finder's live AXMenuBar!)
    // Group A: Cmd+N (New Finder Window), SMART_FOLDER (New Smart Folder, right before Cmd+T), Cmd+F (Find…)
    // Group B: Cmd+Shift+G (Go to Folder…), Cmd+K (Connect to Server…)
    NSDictionary<NSString *, NSDictionary *> *scanned = (!notResponding && pid > 0)
        ? DKAMScanAppMenuBarShortcuts(pid, [NSSet setWithArray:@[@"N:0", @"SMART_FOLDER", @"F:0", @"G:1", @"K:0"]])
        : @{};

    struct { NSString *sig; NSString *fallback; NSString *menuHint; } groupA[] = {
        { @"N:0",          NSLocalizedString(@"New Finder Window", nil), @"File" },
        { @"SMART_FOLDER", NSLocalizedString(@"New Smart Folder", nil),  @"File" },
        { @"F:0",          NSLocalizedString(@"Find…", nil),             @"File" },
    };
    struct { NSString *sig; NSString *fallback; NSString *menuHint; } groupB[] = {
        { @"G:1", NSLocalizedString(@"Go to Folder…", nil),      @"Go" },
        { @"K:0", NSLocalizedString(@"Connect to Server…", nil), @"Go" },
    };

    for (size_t i = 0; i < sizeof(groupA) / sizeof(groupA[0]); ++i) {
        NSDictionary *info = scanned[groupA[i].sig];
        DKAppCustomMenuItem *it = [[DKAppCustomMenuItem alloc] init];
        it.title = [info[@"title"] isKindOfClass:[NSString class]] ? info[@"title"] : groupA[i].fallback;
        it.enabled = info ? [info[@"enabled"] boolValue] : !notResponding;
        it.actionKind = @"ax-menubar";
        it.targetPID = pid;
        it.targetBundleIdentifier = @"com.apple.finder";
        it.axShortcutKey = [groupA[i].sig isEqualToString:@"SMART_FOLDER"] ? nil : groupA[i].sig;
        it.axMenuPath = @[ info[@"menuTitle"] ?: groupA[i].menuHint, it.title ];
        [items addObject:it];
    }

    [items addObject:[DKAppCustomMenuItem separatorItem]];

    for (size_t i = 0; i < sizeof(groupB) / sizeof(groupB[0]); ++i) {
        NSDictionary *info = scanned[groupB[i].sig];
        DKAppCustomMenuItem *it = [[DKAppCustomMenuItem alloc] init];
        it.title = [info[@"title"] isKindOfClass:[NSString class]] ? info[@"title"] : groupB[i].fallback;
        it.enabled = info ? [info[@"enabled"] boolValue] : !notResponding;
        it.actionKind = @"ax-menubar";
        it.targetPID = pid;
        it.targetBundleIdentifier = @"com.apple.finder";
        it.axShortcutKey = groupB[i].sig;
        it.axMenuPath = @[ info[@"menuTitle"] ?: groupB[i].menuHint, it.title ];
        [items addObject:it];
    }

    // 2. Real Finder Recent Folders from com.apple.finder.plist -> FXRecentFolders
    NSArray<NSDictionary<NSString *, id> *> *recents = [self finderRecentFoldersFromPlistPath:nil maxCount:10];
    if (recents.count > 0) {
        [items addObject:[DKAppCustomMenuItem separatorItem]];
        for (NSDictionary<NSString *, id> *rf in recents) {
            NSURL *u = rf[@"url"];
            NSString *name = rf[@"name"];
            if (!u || name.length == 0) continue;
            DKAppCustomMenuItem *it = [[DKAppCustomMenuItem alloc] init];
            it.title = name;
            it.actionKind = @"open-url-with-app";
            it.fileURL = u;
            it.targetBundleIdentifier = @"com.apple.finder";
            it.targetAppPath = @"/System/Library/CoreServices/Finder.app";
            [items addObject:it];
        }
    }

    return items;
}

+ (nullable NSString *)chromiumLocalStatePathForBundleID:(NSString *)bundleID {
    NSString *appSup = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support"];
    static NSDictionary<NSString *, NSString *> *sMap = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        sMap = @{
            @"com.google.Chrome":            @"Google/Chrome/Local State",
            @"com.google.Chrome.canary":     @"Google/Chrome Canary/Local State",
            @"com.brave.Browser":            @"BraveSoftware/Brave-Browser/Local State",
            @"com.microsoft.edgemac":        @"Microsoft Edge/Local State",
            @"company.thebrowser.Browser":   @"Arc/User Data/Local State",
            @"com.vivaldi.Vivaldi":          @"Vivaldi/Local State",
        };
    });
    NSString *rel = sMap[bundleID];
    return rel ? [appSup stringByAppendingPathComponent:rel] : nil;
}

+ (nullable NSString *)vscodeStoragePathForBundleID:(NSString *)bundleID {
    NSString *appSup = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support"];
    static NSDictionary<NSString *, NSString *> *sMap = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        sMap = @{
            @"com.microsoft.VSCode":         @"Code/User/globalStorage/storage.json",
            @"com.todesktop.230313mzl4w4u92": @"Cursor/User/globalStorage/storage.json",
            @"com.google.antigravity":       @"Antigravity/User/globalStorage/storage.json",
        };
    });
    NSString *rel = sMap[bundleID];
    return rel ? [appSup stringByAppendingPathComponent:rel] : nil;
}

+ (NSArray<DKAppCustomMenuItem *> *)tier1MenuItemsForTile:(DKTile *)tile
                                               runningPID:(pid_t)pid
                                            notResponding:(BOOL)notResponding {
    if (!tile) return @[];
    if (tile.isFinder || [tile.bundleIdentifier isEqualToString:@"com.apple.finder"]) {
        return [self finderTier1ItemsForPID:pid notResponding:notResponding];
    }

    NSMutableArray<DKAppCustomMenuItem *> *items = [NSMutableArray array];
    NSString *bid = tile.bundleIdentifier ?: @"";

    // 1. Live AXMenuBar quick actions for any running app (locale-independent via shortcut keys)
    if (pid > 0 && !notResponding && AXIsProcessTrusted()) {
        // Common File/Window Dock actions: Cmd+N (New Window/Doc), Cmd+Shift+N (Private/Incognito/New Folder)
        NSSet<NSString *> *wanted = [NSSet setWithArray:@[@"N:0", @"N:1"]];
        NSDictionary<NSString *, NSDictionary *> *scanned = DKAMScanAppMenuBarShortcuts(pid, wanted);
        NSArray<NSString *> *order = @[@"N:0", @"N:1"];
        for (NSString *sig in order) {
            NSDictionary *info = scanned[sig];
            if (!info) continue;
            NSString *title = info[@"title"];
            BOOL enabled = [info[@"enabled"] boolValue];
            if (title.length == 0 || !enabled) continue;
            // Filter out Finder-like "New Folder" on unrelated apps unless it clearly relates to Window/Private/Incognito/Document/Note/Command/Message
            DKAppCustomMenuItem *it = [[DKAppCustomMenuItem alloc] init];
            it.title = title;
            it.enabled = YES;
            it.actionKind = @"ax-menubar";
            it.targetPID = pid;
            it.targetBundleIdentifier = bid;
            it.axShortcutKey = sig;
            it.axMenuPath = @[ info[@"menuTitle"] ?: @"", title ];
            [items addObject:it];
        }
    }

    // 2. Chromium browser profiles (even when app is not running!)
    NSString *localState = [self chromiumLocalStatePathForBundleID:bid];
    if (localState.length > 0) {
        NSArray<NSDictionary<NSString *, NSString *> *> *profiles = [self chromiumProfilesFromLocalStatePath:localState maxCount:6];
        if (profiles.count > 1) {
            if (items.count > 0) [items addObject:[DKAppCustomMenuItem separatorItem]];
            for (NSDictionary<NSString *, NSString *> *prof in profiles) {
                DKAppCustomMenuItem *it = [[DKAppCustomMenuItem alloc] init];
                it.title = [NSString stringWithFormat:NSLocalizedString(@"New Window (%@)", nil), prof[@"name"]];
                it.actionKind = @"chrome-profile";
                it.targetBundleIdentifier = bid;
                it.targetAppPath = tile.path;
                it.profileDirectory = prof[@"dir"];
                [items addObject:it];
            }
        }
    }

    // 3. VS Code / Cursor / Antigravity recent workspaces
    NSString *vsPath = [self vscodeStoragePathForBundleID:bid];
    if (vsPath.length > 0) {
        NSArray<NSURL *> *workspaces = [self vscodeRecentWorkspacesFromStoragePath:vsPath maxCount:6];
        if (workspaces.count > 0) {
            if (items.count > 0) [items addObject:[DKAppCustomMenuItem separatorItem]];
            for (NSURL *wsURL in workspaces) {
                DKAppCustomMenuItem *it = [[DKAppCustomMenuItem alloc] init];
                it.title = wsURL.lastPathComponent;
                it.actionKind = @"open-url-with-app";
                it.fileURL = wsURL;
                it.targetBundleIdentifier = bid;
                it.targetAppPath = tile.path;
                NSImage *ic = [NSWorkspace.sharedWorkspace iconForFile:wsURL.path];
                if (ic) {
                    ic.size = NSMakeSize(16.0, 16.0);
                    it.icon = ic;
                }
                [items addObject:it];
            }
        }
    }

    return items;
}

+ (NSArray<DKAppCustomMenuItem *> *)tier2HiddenDockMenuItemsForTile:(DKTile *)tile
                                                         runningPID:(pid_t)pid
                                                     excludingTitles:(NSSet<NSString *> *)excludedTitles {
    if (!tile || !AXIsProcessTrusted()) return @[];

    pid_t dockPID = 0;
    AXUIElementRef dockItem = DKAMFindStockDockItemForTile(tile, pid, &dockPID);
    if (!dockItem || dockPID <= 0) {
        if (dockItem) CFRelease(dockItem);
        return @[];
    }

    // Trigger stock Dock.app's AXShowMenu briefly to read its AXShownMenuUIElement
    // (only called on-demand via Shift+Right-Click or "More App Actions…", NEVER on normal right-click).
    if (AXUIElementPerformAction(dockItem, CFSTR("AXShowMenu")) != kAXErrorSuccess) {
        CFRelease(dockItem);
        return @[];
    }

    CFTypeRef menuVal = NULL;
    for (int attempt = 0; attempt < 10; ++attempt) {
        if (AXUIElementCopyAttributeValue(dockItem, CFSTR("AXShownMenuUIElement"), &menuVal) == kAXErrorSuccess && menuVal) {
            break;
        }
        usleep(15000); // 15ms poll, max ~150ms
    }

    NSMutableArray<DKAppCustomMenuItem *> *collected = [NSMutableArray array];
    if (menuVal) {
        CFTypeRef kidsVal = NULL;
        if (AXUIElementCopyAttributeValue((AXUIElementRef)menuVal, kAXChildrenAttribute, &kidsVal) == kAXErrorSuccess && kidsVal) {
            if (CFGetTypeID(kidsVal) == CFArrayGetTypeID()) {
                CFArrayRef arr = (CFArrayRef)kidsVal;
                CFIndex count = MIN(CFArrayGetCount(arr), (CFIndex)40);
                for (CFIndex i = 0; i < count; ++i) {
                    AXUIElementRef mi = (AXUIElementRef)CFArrayGetValueAtIndex(arr, i);
                    NSString *title = DKAMCopyStringAttr(mi, kAXTitleAttribute);
                    if (title.length == 0) continue;
                    if ([self isStandardDockSystemMenuTitle:title]) continue;
                    if ([excludedTitles containsObject:title]) continue;
                    // Skip diamond/checkmark window rows if already in Cove's window list
                    NSString *stripped = [title stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
                    if ([excludedTitles containsObject:stripped]) continue;

                    BOOL enabled = DKAMCopyBoolAttr(mi, kAXEnabledAttribute, YES);
                    NSString *mark = DKAMCopyStringAttr(mi, CFSTR("AXMenuItemMarkChar"));

                    DKAppCustomMenuItem *custom = [[DKAppCustomMenuItem alloc] init];
                    custom.title = title;
                    custom.enabled = enabled;
                    custom.state = ([mark isEqualToString:@"✓"]) ? NSControlStateValueOn : NSControlStateValueOff;
                    custom.actionKind = @"dock-ax-hidden";
                    custom.targetPID = pid;
                    custom.targetBundleIdentifier = tile.bundleIdentifier;
                    custom.targetAppPath = tile.path;
                    custom.axMenuPath = @[ title ];
                    custom.hiddenItemIndex = (NSInteger)i;
                    [collected addObject:custom];
                }
            }
            CFRelease(kidsVal);
        }
        CFRelease(menuVal);
    }

    // Dismiss the stock Dock menu immediately
    DKAMDismissStockDockMenu(dockPID);
    CFRelease(dockItem);
    return collected;
}

+ (BOOL)executeCustomMenuItem:(DKAppCustomMenuItem *)item {
    if (!item || item.isSeparator) return NO;

    if ([item.actionKind isEqualToString:@"ax-menubar"]) {
        pid_t pid = item.targetPID;
        if (pid <= 0 && item.targetBundleIdentifier.length > 0) {
            NSRunningApplication *r = [NSRunningApplication runningApplicationsWithBundleIdentifier:item.targetBundleIdentifier].firstObject;
            pid = r.processIdentifier;
        }
        if (pid <= 0) return NO;

        NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
        if (app && !app.isTerminated) {
            [app unhide];
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
            [app activateWithOptions:(NSApplicationActivateAllWindows | NSApplicationActivateIgnoringOtherApps)];
#pragma clang diagnostic pop
        }

        AXUIElementRef mi = DKAMFindMenuBarItem(pid, item.axShortcutKey, item.axMenuPath, NULL, NULL);
        if (mi) {
            AXError err = AXUIElementPerformAction(mi, kAXPressAction);
            CFRelease(mi);
            return (err == kAXErrorSuccess);
        }
        return NO;
    }

    if ([item.actionKind isEqualToString:@"open-url-with-app"]) {
        if (!item.fileURL) return NO;
        NSURL *appURL = (item.targetAppPath.length > 0)
            ? [NSURL fileURLWithPath:item.targetAppPath]
            : (item.targetBundleIdentifier.length > 0 ? [NSWorkspace.sharedWorkspace URLForApplicationWithBundleIdentifier:item.targetBundleIdentifier] : nil);
        if (appURL) {
            NSWorkspaceOpenConfiguration *cfg = [NSWorkspaceOpenConfiguration configuration];
            cfg.activates = YES;
            [NSWorkspace.sharedWorkspace openURLs:@[item.fileURL] withApplicationAtURL:appURL configuration:cfg completionHandler:nil];
            return YES;
        }
        return [NSWorkspace.sharedWorkspace openURL:item.fileURL];
    }

    if ([item.actionKind isEqualToString:@"chrome-profile"]) {
        if (item.profileDirectory.length == 0) return NO;
        NSURL *appURL = (item.targetAppPath.length > 0)
            ? [NSURL fileURLWithPath:item.targetAppPath]
            : (item.targetBundleIdentifier.length > 0 ? [NSWorkspace.sharedWorkspace URLForApplicationWithBundleIdentifier:item.targetBundleIdentifier] : nil);
        if (!appURL) return NO;
        NSWorkspaceOpenConfiguration *cfg = [NSWorkspaceOpenConfiguration configuration];
        cfg.activates = YES;
        cfg.createsNewApplicationInstance = NO;
        cfg.arguments = @[ [NSString stringWithFormat:@"--profile-directory=%@", item.profileDirectory] ];
        [NSWorkspace.sharedWorkspace openApplicationAtURL:appURL configuration:cfg completionHandler:nil];
        return YES;
    }

    if ([item.actionKind isEqualToString:@"dock-ax-hidden"]) {
        // Re-open stock Dock item's menu briefly and press the exact matching item, then clean up
        DKTile *proxy = [[DKTile alloc] initWithKind:DKTileKindApplication];
        proxy.bundleIdentifier = item.targetBundleIdentifier;
        proxy.path = item.targetAppPath;
        pid_t dockPID = 0;
        AXUIElementRef dockItem = DKAMFindStockDockItemForTile(proxy, item.targetPID, &dockPID);
        if (!dockItem || dockPID <= 0) {
            if (dockItem) CFRelease(dockItem);
            return NO;
        }
        BOOL pressed = NO;
        if (AXUIElementPerformAction(dockItem, CFSTR("AXShowMenu")) == kAXErrorSuccess) {
            CFTypeRef menuVal = NULL;
            for (int attempt = 0; attempt < 10; ++attempt) {
                if (AXUIElementCopyAttributeValue(dockItem, CFSTR("AXShownMenuUIElement"), &menuVal) == kAXErrorSuccess && menuVal) {
                    break;
                }
                usleep(15000);
            }
            if (menuVal) {
                CFTypeRef kidsVal = NULL;
                if (AXUIElementCopyAttributeValue((AXUIElementRef)menuVal, kAXChildrenAttribute, &kidsVal) == kAXErrorSuccess && kidsVal) {
                    if (CFGetTypeID(kidsVal) == CFArrayGetTypeID()) {
                        CFArrayRef arr = (CFArrayRef)kidsVal;
                        CFIndex n = CFArrayGetCount(arr);
                        AXUIElementRef targetEl = NULL;
                        for (CFIndex i = 0; i < n; ++i) {
                            AXUIElementRef mi = (AXUIElementRef)CFArrayGetValueAtIndex(arr, i);
                            NSString *t = DKAMCopyStringAttr(mi, kAXTitleAttribute);
                            if (t && [t isEqualToString:item.title]) {
                                targetEl = mi;
                                break;
                            }
                        }
                        if (!targetEl && item.hiddenItemIndex >= 0 && item.hiddenItemIndex < n) {
                            targetEl = (AXUIElementRef)CFArrayGetValueAtIndex(arr, (CFIndex)item.hiddenItemIndex);
                        }
                        if (targetEl) {
                            pressed = (AXUIElementPerformAction(targetEl, kAXPressAction) == kAXErrorSuccess);
                        }
                    }
                    CFRelease(kidsVal);
                }
                CFRelease(menuVal);
            }
            if (!pressed) {
                DKAMDismissStockDockMenu(dockPID);
            }
        }
        CFRelease(dockItem);
        return pressed;
    }

    return NO;
}

@end
