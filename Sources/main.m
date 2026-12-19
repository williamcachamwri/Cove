#import <AppKit/AppKit.h>
#import <signal.h>
#import "DKPreferences.h"
#import "DKDockModel.h"
#import "DKDockBarController.h"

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

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    (void)notification;
    [self installSignalHandlers];
    // Enforce single running instance cleanly
    NSString *bid = NSBundle.mainBundle.bundleIdentifier;
    if (bid.length > 0) {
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
    [self.controller start];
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
