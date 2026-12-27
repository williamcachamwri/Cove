#import <Foundation/Foundation.h>
#import "zapps_core.h"

NS_ASSUME_NONNULL_BEGIN

/// Hardware-level 120Hz Multitouch trackpad monitor feeding directly into Zig's
/// zero-allocation 4/5-finger pinch recognizer (zero Accessibility permission required).
@interface ZATrackpadGestureMonitor : NSObject

@property (nonatomic, assign) BOOL enabled;
@property (nonatomic, copy, nullable) BOOL (^queryIsPanelOpen)(void);
@property (nonatomic, copy, nullable) void (^onGestureOutput)(ZAGestureOutput output);

- (instancetype)initWithCore:(ZACore *)core;
- (void)start;
- (void)stop;
- (void)syncPanelOpenState:(BOOL)isOpen;

@end

NS_ASSUME_NONNULL_END
