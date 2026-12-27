// Fixed screen geometry for deterministic Dock layout, including headless CI.
#import "DKDockBarController+Private.h"

@interface DKTestScreen : NSObject
@end
@implementation DKTestScreen
- (NSRect)frame { return NSMakeRect(0, 0, 1512, 982); }
- (NSRect)visibleFrame { return self.frame; }
- (CGFloat)backingScaleFactor { return 2; }
@end

@interface DKTestDock : DKDockBarController
@end
@implementation DKTestDock
- (NSScreen *)targetScreen {
    static DKTestScreen *screen;
    if (!screen) screen = [DKTestScreen new];
    return (NSScreen *)screen;
}
// Tests supply frame times explicitly.
- (void)retargetDisplayLinkForScreen:(NSScreen *)screen { (void)screen; }
@end
