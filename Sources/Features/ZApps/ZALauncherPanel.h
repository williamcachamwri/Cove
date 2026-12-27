#import <AppKit/AppKit.h>
#import "zapps_core.h"

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, ZALauncherViewMode) {
    ZALauncherViewModeGrid = 0,
    ZALauncherViewModeList = 1,
};

@interface ZALauncherPanelController : NSObject

@property (nonatomic, readonly, nullable) NSPanel *panel;
@property (nonatomic, readonly) BOOL isVisible;
@property (nonatomic, assign) ZALauncherViewMode viewMode;
@property (nonatomic, assign) BOOL showSuggestions;
@property (nonatomic, assign) BOOL trackpadPinchEnabled;
@property (nonatomic, copy, nullable) void (^onVisibilityChanged)(BOOL visible);
@property (nonatomic, copy, nullable) void (^onTrackpadPinchToggled)(BOOL enabled);
@property (nonatomic, copy, nullable) void (^onRequestRescan)(void);
@property (nonatomic, copy, nullable) void (^onRequestOpenSettings)(void);
@property (nonatomic, copy, nullable) void (^onRequestQuit)(void);

- (instancetype)initWithCore:(ZACore *)core preferVietnamese:(BOOL)preferVietnamese;

- (void)toggle;
- (void)toggleFromDockReopen;
- (void)showWithInitialQuery:(nullable NSString *)initialQuery;
- (void)dismissAnimated:(BOOL)animated;
- (void)handleTrackpadGestureOutput:(ZAGestureOutput)output;
- (void)reloadDataKeepingQuery:(BOOL)keepQuery;
- (void)prewarmFirstPageIcons;

@end

NS_ASSUME_NONNULL_END
