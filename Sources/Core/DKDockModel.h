#import <AppKit/AppKit.h>
#import "DKTypes.h"
#import "DKPreferences.h"
#import "DKTile.h"
#import "DKTrashMonitor.h"

NS_ASSUME_NONNULL_BEGIN

@class DKDockModel;

@protocol DKDockModelDelegate <NSObject>
@optional
- (void)dockModelDidChangeTiles:(DKDockModel *)model animate:(BOOL)animate;
- (void)dockModel:(DKDockModel *)model tileDidStartLaunching:(DKTile *)tile;
- (void)dockModel:(DKDockModel *)model tileDidFinishLaunching:(DKTile *)tile;
- (void)dockModelDidUpdateIcons:(DKDockModel *)model;
- (void)dockModel:(DKDockModel *)model folderTileDidReceiveNewFiles:(DKTile *)tile;
- (void)dockModel:(DKDockModel *)model applicationDidBecomeBackgroundWithPID:(pid_t)pid;
@end

// Mirrors DockBar's tile list management, ApplicationStateMonitor, DOCKRecentsController,
// separator/recentSeparator invariants, Finder (index 0) and Trash (last index).
@interface DKDockModel : NSObject

@property (nonatomic, strong, readonly) DKPreferences *preferences;
@property (nonatomic, strong, readonly) DKTrashMonitor *trashMonitor;
@property (nonatomic, weak, nullable) id<DKDockModelDelegate> delegate;
@property (nonatomic, assign) BOOL darkAppearance;

// Unified ordered tiles array ready for DKLayoutSolve:
// [Finder, pinnedApps..., (recentSeparator, recentApps...)?, mainSeparator, persistentOthers..., minimizedWindows..., Trash]
@property (nonatomic, copy, readonly) NSArray<DKTile *> *allTiles;
@property (nonatomic, strong, readonly) DKTile *finderTile;
@property (nonatomic, strong, readonly) DKTile *mainSeparatorTile;
@property (nonatomic, strong, readonly, nullable) DKTile *recentSeparatorTile;
@property (nonatomic, strong, readonly) DKTile *trashTile;
@property (nonatomic, assign, readonly) BOOL observeSystem;

- (instancetype)initWithPreferences:(DKPreferences *)preferences
                       trashMonitor:(nullable DKTrashMonitor *)trashMonitor
                     observeSystem:(BOOL)observeSystem;

- (void)start;
- (void)stop;
- (void)recoverAfterSystemWake;
- (void)rebuildFromPreferences;
// Save edited tile records without replacing the live tiles.
- (void)persistLayout;
- (void)syncRunningApplications;
- (void)refreshAllIcons;
- (BOOL)checkFolderTileForUpdates:(DKTile *)tile;

// Mutations (automatically persist to preferences & notify delegate)
- (BOOL)pinTile:(DKTile *)tile;
- (BOOL)removeTile:(DKTile *)tile;
- (BOOL)moveTile:(DKTile *)tile toOverallIndex:(NSUInteger)targetIndex;
- (nullable DKTile *)addFileURL:(NSURL *)url atOverallIndex:(NSUInteger)targetIndex;
- (nullable DKTile *)addWebURL:(NSURL *)url title:(nullable NSString *)title atOverallIndex:(NSUInteger)targetIndex;
- (DKTile *)addSpacerSmall:(BOOL)small inOthersSection:(BOOL)inOthers;

// Exact Dock.app unpinned launch/death & menu-bar (UIElement <-> Foreground) lifecycle helpers
+ (BOOL)isBackgroundApplicationTypeString:(nullable NSString *)typeString;
+ (BOOL)bundleAtPathIsBackgroundOrUIElement:(nullable NSString *)bundlePath;
+ (BOOL)bundlePathIsAllowedInRecentApps:(nullable NSString *)bundlePath;
+ (BOOL)shouldKeepUnpinnedTileAsRecentWithPath:(nullable NSString *)path
                              bundleIdentifier:(nullable NSString *)bundleID
                                   showRecents:(BOOL)showRecents
                        hasOtherRunningSameBID:(BOOL)hasOtherRunning
                       transformedToBackground:(BOOL)transformedToBackground
                             doNotAddToRecents:(BOOL)doNotAddToRecents
                        enforceRecentLocations:(BOOL)enforceRecentLocations;

- (BOOL)pruneCompletedExitingTilesAtMs:(double)nowMs;
- (BOOL)hasExitingTiles;
- (DKTile *)simulateUnpinnedAppWillLaunchWithBundleID:(NSString *)bundleID
                                                 path:(nullable NSString *)path
                                                label:(NSString *)label
                                                  pid:(pid_t)pid
                                                 atMs:(double)nowMs;
- (void)simulateUnpinnedAppDidLaunchWithPID:(pid_t)pid bundleID:(NSString *)bundleID;
- (void)simulateUnpinnedAppDidTerminateWithPID:(pid_t)pid bundleID:(NSString *)bundleID atMs:(double)nowMs;
- (nullable DKTile *)handleApplicationBecameForegroundWithPID:(pid_t)pid
                                             bundleIdentifier:(nullable NSString *)bundleID
                                                         path:(nullable NSString *)path
                                                        label:(nullable NSString *)label
                                            doNotAddToRecents:(BOOL)doNotAdd
                                                         atMs:(double)nowMs;
- (void)handleApplicationBecameBackgroundWithPID:(pid_t)pid
                                bundleIdentifier:(nullable NSString *)bundleID
                                            atMs:(double)nowMs;
- (void)handleApplicationTypeChangedFromType:(nullable NSString *)previousType
                                      toType:(nullable NSString *)currentType
                                         pid:(pid_t)pid
                            bundleIdentifier:(nullable NSString *)bundleID
                                        path:(nullable NSString *)path
                                       label:(nullable NSString *)label
                           doNotAddToRecents:(BOOL)doNotAdd
                                        atMs:(double)nowMs;

// Live Clock / Calendar & Broken (?) pinned-tile recovery helpers
- (void)setLiveClockPaused:(BOOL)paused;
- (void)refreshClockAndCalendarIcons;
- (void)refreshRecentsVisibilityAnimated:(BOOL)animate;
- (void)checkBrokenPinnedTiles;

// Integrated ZApps / Apps launcher tile helpers (keeps launcher beside Finder at pinnedApps[0])
- (BOOL)ensureAppsLauncherTileBesideFinder;
- (void)refreshAppsLauncherTileLabel;

// App Group management (drag-to-group on Dock + Settings CRUD)
- (NSArray<DKTile *> *)appGroupTiles;
- (nullable DKTile *)createAppGroupNamed:(NSString *)name
                                withApps:(NSArray<DKTileRecord *> *)apps
                           atPinnedIndex:(NSUInteger)pinnedIdx
                                   style:(DKAppGroupOpenStyle)style;
- (nullable DKTile *)mergeTile:(DKTile *)sourceTile intoTargetTile:(DKTile *)targetTile;
- (BOOL)addAppRecord:(DKTileRecord *)appRecord toGroupTile:(DKTile *)groupTile;
- (BOOL)removeAppAtIndex:(NSUInteger)index fromGroupTile:(DKTile *)groupTile pinBackToDock:(BOOL)pinBack;
- (nullable DKTile *)moveAppAtIndex:(NSUInteger)index
                      fromGroupTile:(DKTile *)groupTile
                 toDockOverallIndex:(NSUInteger)targetIndex;
- (BOOL)moveAppAtIndex:(NSUInteger)index
         fromGroupTile:(DKTile *)sourceGroup
           toGroupTile:(DKTile *)targetGroup;
- (BOOL)moveAppInGroupTile:(DKTile *)groupTile fromIndex:(NSUInteger)fromIdx toIndex:(NSUInteger)toIdx;
- (BOOL)renameGroupTile:(DKTile *)groupTile toName:(NSString *)name;
- (BOOL)setOpenStyle:(DKAppGroupOpenStyle)style forGroupTile:(DKTile *)groupTile;
- (BOOL)ungroupTileToDock:(DKTile *)groupTile;

// Minimized window tiles (DOCKWindowTile) between others/mainSeparator and Trash
- (DKTile *)addOrUpdateMinimizedWindowTileWithWindowID:(uint32_t)windowID
                                              ownerPID:(pid_t)ownerPID
                                      bundleIdentifier:(NSString *)bundleID
                                                 title:(NSString *)title
                                             thumbnail:(nullable NSImage *)thumbnail
                                               appIcon:(nullable NSImage *)appIcon
                                  hiddenWhileAnimating:(BOOL)hidden
                                              animated:(BOOL)animated;
- (void)setMinimizedWindowTileHidden:(BOOL)hidden forWindowID:(uint32_t)windowID;
- (BOOL)removeMinimizedWindowTileWithWindowID:(uint32_t)windowID animated:(BOOL)animated;
- (nullable DKTile *)minimizedWindowTileForWindowID:(uint32_t)windowID;
- (void)setPID:(pid_t)pid hiddenByMinimize:(BOOL)hiddenByMinimize;

// Lookup helpers
- (nullable DKTile *)tileWithIdentifier:(NSString *)identifier;
- (nullable DKTile *)tileForBundleIdentifier:(NSString *)bundleID;
- (nullable DKTile *)tileForPID:(pid_t)pid;
- (NSUInteger)indexOfTile:(DKTile *)tile;
- (BOOL)tileIsInAppsSection:(DKTile *)tile;
- (BOOL)tileIsInOthersSection:(DKTile *)tile;

// Section bounds in allTiles
- (NSRange)appsSectionRange;
- (NSRange)othersSectionRange;

@end

NS_ASSUME_NONNULL_END
