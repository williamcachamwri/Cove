#import <AppKit/AppKit.h>
#import "DKDockBarController.h"

NS_ASSUME_NONNULL_BEGIN

// Atoll-styled Guided First Launch Onboarding window (580x640, UnderWindowBackground glass,
// 5 horizontally sliding steps, visual schematic layout cards, live permission checks, and animated pill-dot footer).
@interface DKOnboardingWindowController : NSWindowController

@property (nonatomic, weak, readonly) DKDockBarController *dockController;
@property (nonatomic, assign, readonly) NSInteger currentStep;
@property (nonatomic, copy, nullable) void (^onFinish)(BOOL openSettings);

- (instancetype)initWithDockController:(DKDockBarController *)dockController;
- (void)showOnboardingFromStart;
- (void)goToStep:(NSInteger)step animated:(BOOL)animated;

@end

NS_ASSUME_NONNULL_END
