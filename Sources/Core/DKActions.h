#import <AppKit/AppKit.h>
#import "DKTypes.h"
#import "DKTile.h"
#import "DKDockModel.h"

NS_ASSUME_NONNULL_BEGIN

@class DKActions;

@protocol DKActionsDelegate <NSObject>
@optional
- (void)actions:(DKActions *)actions didRequestBounceForTile:(DKTile *)tile;
- (void)actions:(DKActions *)actions didRequestStopBounceForTile:(DKTile *)tile;
- (void)actions:(DKActions *)actions didRequestShowFolderStack:(DKTile *)tile;
- (void)actions:(DKActions *)actions didRequestShowAppGroup:(DKTile *)tile;
- (void)actions:(DKActions *)actions didRequestMinimizeWindowForTile:(DKTile *)tile;
- (BOOL)actions:(DKActions *)actions didRequestRestoreMinimizedWindowForTile:(DKTile *)tile modifierFlags:(NSEventModifierFlags)flags;
- (BOOL)actions:(DKActions *)actions didRequestRestoreHiddenAppForTile:(DKTile *)tile modifierFlags:(NSEventModifierFlags)flags;
- (BOOL)actions:(DKActions *)actions didRequestRestoreWindowID:(CGWindowID)windowID forPID:(pid_t)pid;
- (NSArray<NSDictionary *> *)actions:(DKActions *)actions minimizedWindowSummariesForPID:(pid_t)pid;
- (void)actionsDidChangeDockPreferences:(DKActions *)actions;
- (void)actionsDidRequestOpenSettings:(DKActions *)actions;
- (void)actionsDidRequestOpenAppGroupsSettings:(DKActions *)actions;
- (void)actionsDidRequestOpenOnboarding:(DKActions *)actions;
- (void)actionsDidRequestQuitApp:(DKActions *)actions;
- (void)actions:(DKActions *)actions didRequestReloadMenuWithHiddenActionsForTile:(DKTile *)tile;
- (BOOL)actionsDidRequestToggleMissionControl:(DKActions *)actions;
- (BOOL)actionsDidRequestToggleZAppsLauncher:(DKActions *)actions;
- (void)actionsWillActivateOtherTile:(DKActions *)actions;
- (BOOL)actions:(DKActions *)actions didRequestAppExposeForTile:(DKTile *)tile;
- (NSSet<NSNumber *> *)actionsParkedWindowIDs:(DKActions *)actions;
@end

// Mirrors DockMenus.plist (ev_89cc609d...) command IDs 1000..10000 and all tile click/drop/menu actions.
@interface DKActions : NSObject

@property (nonatomic, strong, readonly) DKDockModel *model;
@property (nonatomic, weak, nullable) id<DKActionsDelegate> delegate;

- (instancetype)initWithModel:(DKDockModel *)model;

// Builds exact context menu matching DockMenus.plist templates & command tags (with Option-key dynamic alternates)
- (NSMenu *)contextMenuForTile:(DKTile *)tile;
- (NSMenu *)contextMenuForTile:(DKTile *)tile includeHiddenNativeActions:(BOOL)includeHidden;
- (NSMenu *)dockSettingsMenu;

// Primary click action (Cmd+Click reveals in Finder, regular click activates/launches/opens folder stack/opens app group/opens trash)
- (void)performPrimaryActionForTile:(DKTile *)tile modifierFlags:(NSEventModifierFlags)flags;
- (void)launchOrActivateAppRecord:(DKTileRecord *)record;

// File drop action onto a tile (app: open files with app; folder: move/open; trash: eject volume or move to Trash)
- (BOOL)handleFileDrop:(NSArray<NSURL *> *)fileURLs ontoTile:(DKTile *)tile confirmTrash:(BOOL)confirmTrash;
+ (BOOL)isProtectedTrashURL:(NSURL *)url;
+ (BOOL)applicationAtURL:(NSURL *)appURL canOpenFileURLs:(NSArray<NSURL *> *)fileURLs;
+ (BOOL)systemAutoSwooshSpacesEnabled;
+ (int32_t)symbolicHotKeyIDForDesktopIndex:(NSInteger)desktopIndex;

// Multi-monitor Space-switch planning & parked-window filtering (pure, unit-testable)
+ (nullable NSDictionary<NSString *, id> *)spaceSwitchPlanForDisplays:(NSArray<NSDictionary *> *)displays
                                                        targetSpaceID:(uint64_t)targetSpaceID;
+ (BOOL)shouldSkipCandidateWindowID:(CGWindowID)windowID
                    parkedWindowIDs:(nullable NSSet<NSNumber *> *)parkedWindowIDs;

// Execute any DKMenuCommand tag directly (also used by unit tests)
- (BOOL)executeCommand:(DKMenuCommand)command forTile:(nullable DKTile *)tile;

// Live Dock.app 1:1 responsiveness check (tile flag OR CGSEventIsAppUnresponsive)
- (BOOL)isTileNotResponding:(DKTile *)tile;

// Folder enumeration sorted by DKStackSortBy (shared by Stack Fan/Grid/List & tests)
+ (NSArray<NSURL *> *)resolvedItemsForStackTile:(DKTile *)tile;
+ (NSArray<NSURL *> *)sortedContentsOfFolderAtPath:(NSString *)path sortBy:(DKStackSortBy)sortBy;

// Removable volume detection & exact Dock.app DiskArbitration unmount+eject pipeline
+ (BOOL)isRemovableVolumeURL:(NSURL *)url;
+ (void)ejectVolumeAtURL:(NSURL *)volumeURL
              completion:(void (^ _Nullable)(BOOL success, NSString * _Nullable errorMessage))completion;

@end

NS_ASSUME_NONNULL_END
