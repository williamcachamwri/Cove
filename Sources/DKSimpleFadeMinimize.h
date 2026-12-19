#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN

// Temporary cross-fade minimize placeholder used before reverse engineering
// WAGenieAnimation and building the 120fps Metal overlay renderer.
@interface DKSimpleFadeMinimize : NSObject
+ (void)playFadeFromRect:(NSRect)srcRect toRect:(NSRect)dstRect completion:(nullable void (^)(void))completion;
@end

NS_ASSUME_NONNULL_END
