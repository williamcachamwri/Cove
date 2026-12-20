#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Native Sparkle 2 auto-update controller for Cove (Ed25519 verified via SUPublicEDKey).
@interface DKSparkleUpdater : NSObject

+ (instancetype)sharedUpdater;

/// Starts Sparkle's SPUStandardUpdaterController when running inside Cove.app.
/// Safe no-op inside headless test executables.
- (void)startUpdaterIfNeeded;

/// Triggers an interactive user-initiated update check.
- (void)checkForUpdates;

@property (nonatomic, readonly) BOOL isUpdaterAvailable;
@property (nonatomic, readonly) BOOL canCheckForUpdates;
@property (nonatomic, assign) BOOL automaticallyChecksForUpdates;
@property (nonatomic, assign) BOOL automaticallyDownloadsUpdates;
@property (nonatomic, readonly, nullable) NSDate *lastUpdateCheckDate;

@end

NS_ASSUME_NONNULL_END
