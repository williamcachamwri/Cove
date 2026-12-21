#import "DKSparkleUpdater.h"
#import <AppKit/AppKit.h>
#import <Sparkle/Sparkle.h>

@interface DKSparkleUpdater () <SPUUpdaterDelegate>
@property (nonatomic, strong, nullable) SPUStandardUpdaterController *updaterController;
@property (nonatomic, assign) BOOL started;
@end

@implementation DKSparkleUpdater

+ (instancetype)sharedUpdater {
    static DKSparkleUpdater *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[DKSparkleUpdater alloc] init];
    });
    return instance;
}

- (BOOL)isRunningInsideAppBundle {
    NSString *bundlePath = NSBundle.mainBundle.bundlePath;
    if (![bundlePath hasSuffix:@".app"]) {
        return NO;
    }
    NSString *feedURL = [NSBundle.mainBundle objectForInfoDictionaryKey:@"SUFeedURL"];
    NSString *pubKey = [NSBundle.mainBundle objectForInfoDictionaryKey:@"SUPublicEDKey"];
    return (feedURL.length > 0 && pubKey.length > 0);
}

- (void)startUpdaterIfNeeded {
    if (self.started) return;
    self.started = YES;
    if (![self isRunningInsideAppBundle]) {
        return;
    }
    // Skip interactive update prompts during automated screenshot/preview runs
    NSArray<NSString *> *args = NSProcessInfo.processInfo.arguments;
    for (NSString *a in args) {
        if ([a hasPrefix:@"--preview-"] || [a isEqualToString:@"--skip-onboarding"]) {
            self.updaterController = [[SPUStandardUpdaterController alloc] initWithStartingUpdater:NO
                                                                                   updaterDelegate:self
                                                                                userDriverDelegate:nil];
            return;
        }
    }
    self.updaterController = [[SPUStandardUpdaterController alloc] initWithStartingUpdater:YES
                                                                           updaterDelegate:self
                                                                        userDriverDelegate:nil];
}

- (BOOL)isUpdaterAvailable {
    return (self.updaterController != nil);
}

- (BOOL)canCheckForUpdates {
    return self.updaterController.updater.canCheckForUpdates;
}

- (void)checkForUpdates {
    if (!self.started) {
        [self startUpdaterIfNeeded];
    }
    if (!self.updaterController) {
        return;
    }
    // Bring Cove temporarily into regular activation policy so Sparkle's update sheet is visible
    NSApp.activationPolicy = NSApplicationActivationPolicyRegular;
    [NSApp activateIgnoringOtherApps:YES];
    [self.updaterController checkForUpdates:nil];
}

- (BOOL)automaticallyChecksForUpdates {
    if (!self.updaterController) {
        return YES;
    }
    return self.updaterController.updater.automaticallyChecksForUpdates;
}

- (void)setAutomaticallyChecksForUpdates:(BOOL)automaticallyChecksForUpdates {
    if (!self.started) {
        [self startUpdaterIfNeeded];
    }
    if (self.updaterController) {
        self.updaterController.updater.automaticallyChecksForUpdates = automaticallyChecksForUpdates;
    }
}

- (BOOL)automaticallyDownloadsUpdates {
    if (!self.updaterController) {
        return NO;
    }
    return self.updaterController.updater.automaticallyDownloadsUpdates;
}

- (void)setAutomaticallyDownloadsUpdates:(BOOL)automaticallyDownloadsUpdates {
    if (!self.started) {
        [self startUpdaterIfNeeded];
    }
    if (self.updaterController) {
        self.updaterController.updater.automaticallyDownloadsUpdates = automaticallyDownloadsUpdates;
    }
}

- (nullable NSDate *)lastUpdateCheckDate {
    return self.updaterController.updater.lastUpdateCheckDate;
}

#pragma mark - SPUUpdaterDelegate

- (NSSet<NSString *> *)allowedChannelsForUpdater:(SPUUpdater *)updater {
    (void)updater;
    BOOL allowBeta = [NSUserDefaults.standardUserDefaults boolForKey:@"CoveAllowBetaUpdates"];
    return allowBeta ? [NSSet setWithObject:@"beta"] : [NSSet set];
}

@end
