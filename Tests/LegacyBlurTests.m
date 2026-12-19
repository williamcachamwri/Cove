#import <AppKit/AppKit.h>
#import <assert.h>
#import "DKBackdropBlurFallback.h"

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        DKBackdropBlurFallback *v = [[DKBackdropBlurFallback alloc] initWithFrame:NSMakeRect(0, 0, 420, 68)];
        v.cornerRadius = 18.0;
        [v applyDarkAppearance:YES];
        assert(v.material == NSVisualEffectMaterialHUDWindow);
        assert(v.layer.cornerRadius == 18.0);
        [v applyDarkAppearance:NO];
        assert(v.material == NSVisualEffectMaterialLight);
    }
    return 0;
}
