#import <AppKit/AppKit.h>
#import <QuartzCore/QuartzCore.h>
#import "DKTypes.h"
#import "DKWeatherMonitor.h"

NS_ASSUME_NONNULL_BEGIN

// Creative 1:1 Liquid Glass inline Weather pill inside Cove's Dock (matching DKCalendarPillLayer,
// Messages pill & Mini Player): pairs either the pinned Weather.app icon or a luminous atmospheric
// sky aperture holding a multicolor SF Symbol with a live 2.5pt thermal-spectrum gradient bar
// (with current-temperature position dot) and two crisp tabular typographic rows.
@interface DKWeatherPillLayer : CALayer

@property (nonatomic, strong, nullable) DKWeatherSnapshot *snapshot;
@property (nonatomic, assign) DKWeatherTempUnit tempUnit;
@property (nonatomic, assign) BOOL standaloneMode;           // YES when Weather.app is not separately pinned
@property (nonatomic, assign) CGFloat revealProgress;        // 0..1 smooth critically-damped spring expansion
@property (nonatomic, assign) BOOL hovered;
@property (nonatomic, assign) BOOL pressed;
@property (nonatomic, assign) BOOL usesExternalLiquidGlass;  // YES when backed by real NSGlassEffectView
@property (nonatomic, assign) BOOL locationAuthorizationRequired; // YES when Automatic mode awaits CoreLocation permission
@property (nonatomic, assign, readonly) CGRect capsuleFrameInSuperlayer;
@property (nonatomic, assign, readonly) CGFloat capsuleCornerRadius;
@property (nonatomic, copy, readonly) NSString *displayedPrimaryLine;
@property (nonatomic, copy, readonly) NSString *displayedSecondaryLine;

- (void)layoutForPillRect:(CGRect)pillRect
         weatherTileFrame:(CGRect)weatherTileRect
                tileInset:(CGFloat)inset
              orientation:(DKOrientation)orientation
           darkAppearance:(BOOL)dark
                    scale:(CGFloat)scale;

- (CGFloat)preferredHorizontalWidthForTileSize:(CGFloat)effectiveTileSize
                                     tileInset:(CGFloat)inset
                                    standalone:(BOOL)standalone;

- (BOOL)containsContentHitLocalPoint:(CGPoint)localPoint;

@end

NS_ASSUME_NONNULL_END
