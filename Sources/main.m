#import <AppKit/AppKit.h>
#import <signal.h>
#import "DKPreferences.h"
#import "DKDockModel.h"
#import "DKDockBarController.h"
#import "CoveSwiftUI-Swift.h"

@interface DKAppDelegate : NSObject <NSApplicationDelegate>
@property (nonatomic, strong) DKPreferences *preferences;
@property (nonatomic, strong) DKDockModel *model;
@property (nonatomic, strong) DKDockBarController *controller;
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

    NSMenuItem *settingsItem = [[NSMenuItem alloc] initWithTitle:@"Cove Settings…"
                                                          action:@selector(openSettingsMenuAction:)
                                                   keyEquivalent:@","];
    settingsItem.target = self;
    [appMenu addItem:settingsItem];

    NSMenuItem *tourItem = [[NSMenuItem alloc] initWithTitle:@"Welcome Tour…"
                                                      action:@selector(openOnboardingMenuAction:)
                                               keyEquivalent:@""];
    tourItem.target = self;
    [appMenu addItem:tourItem];

    [appMenu addItem:NSMenuItem.separatorItem];
    NSMenuItem *closeItem = [[NSMenuItem alloc] initWithTitle:@"Close Window"
                                                       action:@selector(performClose:)
                                                keyEquivalent:@"w"];
    [appMenu addItem:closeItem];
    NSMenuItem *quitItem = [[NSMenuItem alloc] initWithTitle:@"Quit Cove"
                                                      action:@selector(terminate:)
                                               keyEquivalent:@"q"];
    [appMenu addItem:quitItem];

    appItem.submenu = appMenu;
    [mainMenu addItem:appItem];
    NSApp.mainMenu = mainMenu;
}

- (void)showSettingsWindow {
    [CoveSettingsBridge.shared showWithDockController:self.controller];
}

- (void)showOnboardingWindow {
    __weak typeof(self) weakSelf = self;
    [CoveOnboardingBridge.shared showWithDockController:self.controller onFinish:^(BOOL openSettings) {
        if (openSettings) {
            [weakSelf showSettingsWindow];
        }
    }];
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
        for (NSString *a in args) {
            if ([a hasPrefix:@"--settings-tab="]) {
                NSInteger idx = [[a substringFromIndex:@"--settings-tab=".length] integerValue];
                [CoveSettingsBridge.shared selectTabIndex:idx];
            }
        }
    } else if ([args containsObject:@"--open-onboarding"] ||
               (!self.preferences.hasCompletedOnboarding && ![args containsObject:@"--skip-onboarding"])) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(240 * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
            [weakSelf showOnboardingWindow];
            for (NSString *a in args) {
                if ([a hasPrefix:@"--onboarding-step="]) {
                    NSInteger idx = [[a substringFromIndex:@"--onboarding-step=".length] integerValue];
                    [CoveOnboardingBridge.shared jumpToStepForTesting:idx];
                }
            }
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
