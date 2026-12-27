#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN

/// Owns Cove's integrated Zig-backed ZApps launcher engine, Liquid Glass panel,
/// global Option+Space hotkey, and 4-5 finger trackpad pinch gesture recognizer.
/// Zero background overhead when disabled (`enabled == NO`).
@interface DKZAppsController : NSObject

@property (nonatomic, readonly) BOOL isActive;
@property (nonatomic, readonly) BOOL isVisible;
@property (nonatomic, readonly) BOOL trackpadPinchEnabled;
@property (nonatomic, copy, nullable) void (^onRequestOpenSettings)(void);
@property (nonatomic, copy, nullable) void (^onTrackpadPinchToggled)(BOOL enabled);

/// Synchronizes engine/hotkey/trackpad lifecycle with Cove preferences.
/// Pass observeSystem=NO in headless unit tests so global hotkeys & multitouch hooks stay inactive.
- (void)syncWithEnabled:(BOOL)enabled
   trackpadPinchEnabled:(BOOL)pinchEnabled
          observeSystem:(BOOL)observeSystem;

- (void)toggleFromDockClick;
- (void)toggle;
- (void)showWithInitialQuery:(nullable NSString *)initialQuery;
- (void)dismissAnimated:(BOOL)animated;
- (void)handleSystemWillSleep;
- (void)handleSystemDidWake;
- (void)stop;

@end

NS_ASSUME_NONNULL_END
