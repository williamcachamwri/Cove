#import <Foundation/Foundation.h>
#import "zapps_core.h"

NS_ASSUME_NONNULL_BEGIN

/// Hardware-level 120Hz Multitouch trackpad monitor feeding directly into Zig's
/// zero-allocation 4/5-finger pinch recognizer (zero Accessibility permission required).
@interface ZATrackpadGestureMonitor : NSObject

@property (nonatomic, copy, nullable) BOOL (^queryIsPanelOpen)(void);
@property (nonatomic, copy, nullable) void (^onGestureOutput)(ZAGestureOutput output);

- (instancetype)initWithCore:(ZACore *)core;
// Lifecycle calls run on the main thread. Stopping cancels pending reconnects.
- (void)start;
- (void)restartAfterWake;
- (void)stop;
- (void)syncPanelOpenState:(BOOL)isOpen;

@end

NS_ASSUME_NONNULL_END
