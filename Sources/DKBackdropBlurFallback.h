#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN

// Early prototype floor backdrop using NSVisualEffectView before NSGlassEffectView
// Clear Liquid Glass optics were reverse engineered from Dock.app.
@interface DKBackdropBlurFallback : NSVisualEffectView
@property (nonatomic, assign) CGFloat cornerRadius;
- (void)applyDarkAppearance:(BOOL)dark;
@end

NS_ASSUME_NONNULL_END
