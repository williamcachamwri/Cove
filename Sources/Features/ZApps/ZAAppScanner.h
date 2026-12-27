#import <AppKit/AppKit.h>
#import "zapps_core.h"

NS_ASSUME_NONNULL_BEGIN

/// Bridges Zig's fast POSIX `.app` scanner with AppKit localized metadata + FSEvents live watching.
@interface ZAAppScanner : NSObject

@property (nonatomic, copy, nullable) void (^onIndexUpdated)(void);

- (instancetype)initWithCore:(ZACore *)core;
- (void)rescanAsyncWithCompletion:(nullable void (^)(void))completion;
- (void)rescanSynchronously;
- (void)startWatching;
- (void)stopWatching;

@end

NS_ASSUME_NONNULL_END
