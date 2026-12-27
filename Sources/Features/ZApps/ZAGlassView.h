#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN

/// Genuine macOS 26/27 Liquid Glass surface (`NSGlassEffectView` style = Regular)
/// with automatic macOS 14/15 `NSVisualEffectView` HUDWindow fallback.
@interface ZAGlassView : NSView

@property (nonatomic, assign) CGFloat cornerRadius;
@property (nonatomic, readonly) BOOL usesNativeLiquidGlass;
@property (nonatomic, readonly) BOOL isDarkAppearance;

- (instancetype)initWithFrame:(NSRect)frameRect cornerRadius:(CGFloat)cornerRadius;
- (void)refreshAppearance;

/// Draws the monochrome Apple Apps 'A' glyph used in Spotlight Apps header & menu bar.
+ (NSImage *)appsMonochromeGlyphWithSize:(NSSize)size color:(NSColor *)color;

@end

NS_ASSUME_NONNULL_END
