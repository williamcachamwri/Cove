#import <QuartzCore/QuartzCore.h>
#import <AppKit/AppKit.h>
#import "DKSystemHUDMonitor.h"

NS_ASSUME_NONNULL_BEGIN

// 1:1 Dock-anchored Liquid Glass HUD content layer (Volume / Brightness / Keyboard Backlight):
// - Animated speaker + 3 independent acoustic wave arcs + directional kick + mute slash + Bluetooth headphones
// - Animated 8-dot sun rotating smoothly proportional to display brightness
// - Compact rounded capsule progress bar (sage green Volume, warm amber Brightness) with elastic limit bump & drag scrubbing
// - True per-digit clipped vertical Rolling Odometer counter (rolls UP on increase, DOWN on decrease)
@interface DKBezelHUDLayer : CALayer

@property (nonatomic, assign, readonly) DKSystemHUDKind currentKind;
@property (nonatomic, assign, readonly) float targetValue;          // 0.0..1.0
@property (nonatomic, assign, readonly) float displayedValue;       // Smoothly interpolated 0.0..1.0
@property (nonatomic, assign, readonly) BOOL muted;
@property (nonatomic, assign, readonly) BOOL bluetoothOutput;
@property (nonatomic, assign) CGFloat revealProgress;               // 0..1 from Dock ear spring
@property (nonatomic, assign) BOOL darkAppearance;
@property (nonatomic, assign) BOOL barInteractiveActive;            // Hover/drag state for subtle bar emphasis

// Deterministic inspection properties for unit & visual regression tests
@property (nonatomic, copy, readonly) NSString *displayedTitle;
@property (nonatomic, copy, readonly) NSString *displayedNumericString;
@property (nonatomic, assign, readonly) NSInteger displayedPercent;
@property (nonatomic, assign, readonly) CGFloat sunRotationRadians;
@property (nonatomic, assign, readonly) BOOL isRollingDigits;
@property (nonatomic, assign, readonly) CGRect progressTrackFrame;

+ (CGFloat)preferredEarWidthForDockWidth:(CGFloat)dockWidth;
+ (CGFloat)preferredEarHeight;

- (void)applyEvent:(DKSystemHUDEvent *)event animated:(BOOL)animated;
- (BOOL)tickVisualsWithDeltaSeconds:(double)dt;
- (void)layoutForEarRect:(CGRect)earRect
          darkAppearance:(BOOL)darkAppearance
                   scale:(CGFloat)backingScale;

// Interactive scrub bar hit-testing in local DKBezelHUDLayer coordinates
- (BOOL)containsProgressBarLocalPoint:(CGPoint)localPt;
- (float)progressFractionAtLocalPoint:(CGPoint)localPt;

@end

NS_ASSUME_NONNULL_END
