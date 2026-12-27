#import <QuartzCore/QuartzCore.h>
#import <AppKit/AppKit.h>
#import "DKSystemHUDMonitor.h"

NS_ASSUME_NONNULL_BEGIN

// 1:1 Dock-anchored Liquid Glass HUD content layer (Volume / Brightness / Backlight +
// Unified System Event Ear [Input Source, Caps Lock, Bluetooth, Battery] +
// Persistent Live Activities [Live Mic Mute, Downloads / Finder Copy -> Drop Shelf]):
// - Animated speaker + 3 independent acoustic wave arcs + directional kick + mute slash + Bluetooth headphones
// - Animated 8-ray elongating sun (1:1 Atoll sun.min dots -> sun.max radiating rays + smooth rotation)
// - Compact rounded capsule progress bar with elastic limit bump & drag scrubbing
// - True per-digit clipped vertical Rolling Odometer counter (rolls UP on increase, DOWN on decrease)
// - Interactive right-side badge / action pill (Mic Mute/Unmute & Download -> Drop Shelf handoff)
@interface DKBezelHUDLayer : CALayer

@property (nonatomic, assign, readonly) DKSystemHUDKind currentKind;
@property (nonatomic, assign, readonly) float targetValue;          // 0.0..1.0
@property (nonatomic, assign, readonly) float displayedValue;       // Smoothly interpolated 0.0..1.0
@property (nonatomic, assign, readonly) BOOL muted;
@property (nonatomic, assign, readonly) BOOL bluetoothOutput;
@property (nonatomic, assign, readonly) BOOL activeFlag;
@property (nonatomic, strong, readonly, nullable) NSURL *currentActionFileURL;
@property (nonatomic, assign) CGFloat revealProgress;               // 0..1 from Dock ear spring
@property (nonatomic, assign) BOOL darkAppearance;
@property (nonatomic, assign) BOOL barInteractiveActive;            // Hover/drag state for subtle bar emphasis
@property (nonatomic, assign) BOOL actionPillHovered;               // Hover highlight on clickable action pill (Mute / Drop Shelf)

// Deterministic inspection properties for unit & visual regression tests
@property (nonatomic, copy, readonly) NSString *displayedTitle;
@property (nonatomic, copy, readonly) NSString *displayedBadgeText;
@property (nonatomic, copy, readonly) NSString *displayedNumericString;
@property (nonatomic, assign, readonly) NSInteger displayedPercent;
@property (nonatomic, assign, readonly) CGFloat sunRotationRadians;
@property (nonatomic, assign, readonly) CGFloat sunRayLength;       // 0.05pt (sun.min) .. 2.85pt (sun.max)
@property (nonatomic, assign, readonly) BOOL isRollingDigits;
@property (nonatomic, assign, readonly) CGRect progressTrackFrame;
@property (nonatomic, assign, readonly) CGRect actionPillFrame;

+ (CGFloat)preferredEarWidthForDockWidth:(CGFloat)dockWidth;
+ (CGFloat)preferredEarHeight;

- (void)applyEvent:(DKSystemHUDEvent *)event animated:(BOOL)animated;
- (BOOL)tickVisualsWithDeltaSeconds:(double)dt;
- (void)layoutForEarRect:(CGRect)earRect
          darkAppearance:(BOOL)darkAppearance
                   scale:(CGFloat)backingScale;

// Interactive scrub bar & action pill hit-testing in local DKBezelHUDLayer coordinates
// Preview a pointer position without changing the hardware level.
- (void)trackBarAtLocalPoint:(CGPoint)point dragging:(BOOL)dragging;
- (BOOL)hasInteractiveControl;
- (BOOL)containsProgressBarLocalPoint:(CGPoint)localPt;
- (float)progressFractionAtLocalPoint:(CGPoint)localPt;
- (BOOL)containsActionPillLocalPoint:(CGPoint)localPt;

@end

NS_ASSUME_NONNULL_END
