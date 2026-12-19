#import "DKBackdropBlurFallback.h"

@implementation DKBackdropBlurFallback

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        self.wantsLayer = YES;
        self.blendingMode = NSVisualEffectBlendingModeBehindWindow;
        self.state = NSVisualEffectStateActive;
        self.material = NSVisualEffectMaterialHUDWindow;
        self.layer.masksToBounds = YES;
        self.layer.cornerCurve = kCACornerCurveContinuous;
    }
    return self;
}

- (void)setCornerRadius:(CGFloat)cornerRadius {
    _cornerRadius = cornerRadius;
    self.layer.cornerRadius = cornerRadius;
}

- (void)applyDarkAppearance:(BOOL)dark {
    self.material = dark ? NSVisualEffectMaterialHUDWindow : NSVisualEffectMaterialLight;
    self.layer.borderWidth = 0.75;
    self.layer.borderColor = [NSColor colorWithWhite:(dark ? 1.0 : 0.0) alpha:(dark ? 0.18 : 0.12)].CGColor;
}

@end
