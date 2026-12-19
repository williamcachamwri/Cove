#import <QuartzCore/QuartzCore.h>

NS_ASSUME_NONNULL_BEGIN

// Prototype glossy specular top sheen overlay later removed during the
// restrained macOS 27 Liquid Glass Mini Player redesign.
@interface DKMiniPlayerSheenOverlay : CAGradientLayer
- (void)configureForDarkAppearance:(BOOL)dark;
@end

NS_ASSUME_NONNULL_END
