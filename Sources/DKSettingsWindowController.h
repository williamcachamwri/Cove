#import <AppKit/AppKit.h>
#import "DKDockBarController.h"

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, DKSettingsTab) {
    DKSettingsTabAppearance  = 0,
    DKSettingsTabBehavior    = 1,
    DKSettingsTabMiniPlayer  = 2,
    DKSettingsTabMessages    = 3,
    DKSettingsTabPermissions = 4,
    DKSettingsTabAbout       = 5,
};

// Snapzy-styled native AppKit Settings window (800x620, 220pt glass sidebar with search & profile header,
// duotone page heroes, grouped continuous-rounded settings cards, and back/forward history toolbar).
@interface DKSettingsWindowController : NSWindowController <NSToolbarDelegate, NSSearchFieldDelegate>

@property (nonatomic, weak, readonly) DKDockBarController *dockController;
@property (nonatomic, assign, readonly) DKSettingsTab selectedTab;

- (instancetype)initWithDockController:(DKDockBarController *)dockController;
- (void)showSettingsWindowSelectingTab:(DKSettingsTab)tab;
- (void)selectTab:(DKSettingsTab)tab recordHistory:(BOOL)recordHistory;
- (void)refreshLiveState;

@end

NS_ASSUME_NONNULL_END
