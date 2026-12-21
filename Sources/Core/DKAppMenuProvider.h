#import <AppKit/AppKit.h>
#import "DKTile.h"

NS_ASSUME_NONNULL_BEGIN

// Descriptor for a single custom app menu item (Tier 1 or Tier 2)
@interface DKAppCustomMenuItem : NSObject
@property (nonatomic, copy) NSString *title;
@property (nonatomic, assign, getter=isSeparator) BOOL separator;
@property (nonatomic, assign, getter=isEnabled) BOOL enabled;
@property (nonatomic, assign) NSControlStateValue state;
@property (nonatomic, strong, nullable) NSImage *icon;
@property (nonatomic, copy, nullable) NSArray<DKAppCustomMenuItem *> *submenuItems;
// Execution payload (kept lightweight — never holds stale AXUIElementRef across menu lifetimes)
@property (nonatomic, copy) NSString *actionKind; // @"ax-menubar", @"open-url", @"open-url-with-app", @"chrome-profile", @"media-cmd", @"dock-ax-hidden"
@property (nonatomic, assign) pid_t targetPID;
@property (nonatomic, copy, nullable) NSString *targetBundleIdentifier;
@property (nonatomic, copy, nullable) NSString *targetAppPath;
@property (nonatomic, copy, nullable) NSArray<NSString *> *axMenuPath;   // e.g. @[topMenuTitle, itemTitle]
@property (nonatomic, copy, nullable) NSString *axShortcutKey;           // e.g. @"N:0", @"G:1"
@property (nonatomic, strong, nullable) NSURL *fileURL;
@property (nonatomic, copy, nullable) NSString *profileDirectory;
@property (nonatomic, assign) NSInteger mediaCommand;
@property (nonatomic, assign) NSInteger hiddenItemIndex;
@end

// Hybrid 2-Tier Per-App Custom Dock Menu Engine:
// - Tier 1 (default, zero stock-Dock flash): Finder FXRecentFolders + live AXMenuBar
//   shortcut/title extractor + Chromium Profiles + IDE Recent Workspaces.
// - Tier 2 (on-demand via Shift+Right-Click or "More App Actions…"): queries stock
//   com.apple.dock AXShowMenu / AXShownMenuUIElement to harvest exclusive hidden
//   applicationDockMenu: items and execute them cleanly.
@interface DKAppMenuProvider : NSObject

// Tier 1: fast, zero-flash custom menu items for a tile (Finder, browsers, terminals, IDEs, any running app)
+ (NSArray<DKAppCustomMenuItem *> *)tier1MenuItemsForTile:(DKTile *)tile
                                               runningPID:(pid_t)pid
                                            notResponding:(BOOL)notResponding;

// Tier 2: on-demand extraction of exclusive hidden applicationDockMenu: items via com.apple.dock AXShowMenu.
// Excludes items already covered by Cove (Options, Hide, Quit, Show All Windows, existing window/Tier-1 titles).
+ (NSArray<DKAppCustomMenuItem *> *)tier2HiddenDockMenuItemsForTile:(DKTile *)tile
                                                         runningPID:(pid_t)pid
                                                     excludingTitles:(NSSet<NSString *> *)excludedTitles;

// Executes a selected DKAppCustomMenuItem
+ (BOOL)executeCustomMenuItem:(DKAppCustomMenuItem *)item;

// Testable parsers (exposed for unit tests with synthetic fixtures)
+ (NSArray<NSDictionary<NSString *, id> *> *)finderRecentFoldersFromPlistPath:(nullable NSString *)plistPath
                                                                     maxCount:(NSUInteger)maxCount;
+ (NSArray<NSDictionary<NSString *, NSString *> *> *)chromiumProfilesFromLocalStatePath:(NSString *)localStatePath
                                                                               maxCount:(NSUInteger)maxCount;
+ (NSArray<NSURL *> *)vscodeRecentWorkspacesFromStoragePath:(NSString *)storagePath
                                                   maxCount:(NSUInteger)maxCount;
+ (BOOL)isStandardDockSystemMenuTitle:(NSString *)title;

@end

NS_ASSUME_NONNULL_END
