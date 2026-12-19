#import "DKSimpleFadeMinimize.h"

@implementation DKSimpleFadeMinimize

+ (void)playFadeFromRect:(NSRect)srcRect toRect:(NSRect)dstRect completion:(nullable void (^)(void))completion {
    (void)srcRect;
    (void)dstRect;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(160 * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
        if (completion) completion();
    });
}

@end
