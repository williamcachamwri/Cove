#import <AppKit/AppKit.h>
#import <signal.h>
#import "DKPreferences.h"
#import "DKDockModel.h"
#import "DKDockBarController.h"
#import "DKSettingsWindowController.h"
#import "DKOnboardingWindowController.h"

@interface DKAppDelegate : NSObject <NSApplicationDelegate>
@property (nonatomic, strong) DKPreferences *preferences;
@property (nonatomic, strong) DKDockModel *model;
@property (nonatomic, strong) DKDockBarController *controller;
@property (nonatomic, strong, nullable) DKSettingsWindowController *settingsController;
@property (nonatomic, strong, nullable) DKOnboardingWindowController *onboardingController;
@property (nonatomic, strong) dispatch_source_t sigtermSource;
@property (nonatomic, strong) dispatch_source_t sigintSource;
@end

@implementation DKAppDelegate

- (void)installSignalHandlers {
    signal(SIGTERM, SIG_IGN);
    signal(SIGINT, SIG_IGN);
    self.sigtermSource = dispatch_source_create(DISPATCH_SOURCE_TYPE_SIGNAL, SIGTERM, 0, dispatch_get_main_queue());
    dispatch_source_set_event_handler(self.sigtermSource, ^{
        [NSApp terminate:nil];
    });
    dispatch_resume(self.sigtermSource);

    self.sigintSource = dispatch_source_create(DISPATCH_SOURCE_TYPE_SIGNAL, SIGINT, 0, dispatch_get_main_queue());
    dispatch_source_set_event_handler(self.sigintSource, ^{
        [NSApp terminate:nil];
    });
    dispatch_resume(self.sigintSource);
}

- (void)buildMainMenu {
    NSMenu *mainMenu = [[NSMenu alloc] initWithTitle:@"MainMenu"];
    NSMenuItem *appItem = [[NSMenuItem alloc] initWithTitle:@"Cove" action:nil keyEquivalent:@""];
    NSMenu *appMenu = [[NSMenu alloc] initWithTitle:@"Cove"];

    NSMenuItem *settingsItem = [[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"Cove Settings…", nil)
                                                          action:@selector(openSettingsMenuAction:)
                                                   keyEquivalent:@","];
    settingsItem.target = self;
    [appMenu addItem:settingsItem];

    NSMenuItem *tourItem = [[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"Welcome Tour…", nil)
                                                      action:@selector(openOnboardingMenuAction:)
                                               keyEquivalent:@""];
    tourItem.target = self;
    [appMenu addItem:tourItem];

    [appMenu addItem:NSMenuItem.separatorItem];
    NSMenuItem *closeItem = [[NSMenuItem alloc] initWithTitle:@"Close Window"
                                                       action:@selector(performClose:)
                                                keyEquivalent:@"w"];
    [appMenu addItem:closeItem];
    NSMenuItem *quitItem = [[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"Quit Cove", nil)
                                                      action:@selector(terminate:)
                                               keyEquivalent:@"q"];
    [appMenu addItem:quitItem];

    appItem.submenu = appMenu;
    [mainMenu addItem:appItem];
    NSApp.mainMenu = mainMenu;
}

- (void)showSettingsWindow {
    if (!self.settingsController) {
        self.settingsController = [[DKSettingsWindowController alloc] initWithDockController:self.controller];
    }
    [self.settingsController showSettingsWindowSelectingTab:self.settingsController.selectedTab];
}

- (void)showOnboardingWindow {
    if (!self.onboardingController) {
        self.onboardingController = [[DKOnboardingWindowController alloc] initWithDockController:self.controller];
        __weak typeof(self) weakSelf = self;
        self.onboardingController.onFinish = ^(BOOL openSettings) {
            if (openSettings) {
                [weakSelf showSettingsWindow];
            }
        };
    }
    [self.onboardingController showOnboardingFromStart];
}

- (void)openSettingsMenuAction:(id)sender   { (void)sender; [self showSettingsWindow]; }
- (void)openOnboardingMenuAction:(id)sender { (void)sender; [self showOnboardingWindow]; }

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    (void)notification;
    [self installSignalHandlers];
    [self buildMainMenu];

    NSArray<NSString *> *args = NSProcessInfo.processInfo.arguments;
    BOOL allowSecondary = [args containsObject:@"--open-settings"] ||
                          [args containsObject:@"--open-onboarding"] ||
                          [args containsObject:@"--preview-messages"];

    // Enforce single running instance cleanly (unless opened with helper UI flag to bring existing instance forward)
    NSString *bid = NSBundle.mainBundle.bundleIdentifier;
    if (bid.length > 0 && !allowSecondary) {
        NSArray<NSRunningApplication *> *others = [NSRunningApplication runningApplicationsWithBundleIdentifier:bid];
        pid_t me = NSProcessInfo.processInfo.processIdentifier;
        for (NSRunningApplication *app in others) {
            if (app.processIdentifier != me) {
                [NSApp terminate:nil];
                return;
            }
        }
    }

    self.preferences = [[DKPreferences alloc] initWithDomain:DKPreferencesDomain];
    [self.preferences load];

    self.model = [[DKDockModel alloc] initWithPreferences:self.preferences trashMonitor:nil observeSystem:YES];
    self.controller = [[DKDockBarController alloc] initWithModel:self.model];
    __weak typeof(self) weakSelf = self;
    self.controller.onRequestOpenSettings = ^{
        [weakSelf showSettingsWindow];
    };
    self.controller.onRequestOpenOnboarding = ^{
        [weakSelf showOnboardingWindow];
    };
    [self.controller start];

    if ([args containsObject:@"--preview-messages"]) {
        self.preferences.showMessagesPill = YES;
        [self.controller.messagesMonitor injectTestThreads:[DKMessagesMonitor samplePreviewThreads]];
    }

    if ([args containsObject:@"--open-settings"]) {
        [self showSettingsWindow];
    } else if ([args containsObject:@"--open-onboarding"] ||
               (!self.preferences.hasCompletedOnboarding && ![args containsObject:@"--skip-onboarding"])) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(280 * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
            [weakSelf showOnboardingWindow];
        });
    }
}

- (void)applicationWillTerminate:(NSNotification *)notification {
    (void)notification;
    [self.controller stop];
}

@end

int main(int argc, const char * argv[]) {
    (void)argc;
    (void)argv;
    @autoreleasepool {
        NSApplication *app = [NSApplication sharedApplication];
        app.activationPolicy = NSApplicationActivationPolicyAccessory;
        DKAppDelegate *delegate = [[DKAppDelegate alloc] init];
        app.delegate = delegate;
        [app run];
    }
    return 0;
}
