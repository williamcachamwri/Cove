#import <AppKit/AppKit.h>
#import <QuartzCore/QuartzCore.h>
#import "DKTypes.h"

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, DKGlassStyle) {
    DKGlassStyleDockFloor = 0,
    DKGlassStyleTooltipPill = 1,
    DKGlassStyleLiquidSquircle = 2,
    DKGlassStyleAppIcon = 3,
    DKGlassStyleDockPill = 4,
};

// 100% Pure Objective-C Liquid Glass floor using AppKit NSGlassEffectView (macOS 26+/27)
// + calibrated CABackdropLayer glassBackground optics mirroring ModernFloorLayer
// (GlassMaterialProvider.Configuration.dock) & ECCartoucheGlassLayerController
// (GlassMaterialProvider.Configuration.cartouchePopover).
extern BOOL DKSetGlassEffectPath(NSView * _Nullable view, CGPathRef _Nullable path);

@interface DKGlassFloorView : NSView

@property (nonatomic, assign) DKDockFinish dockFinish;
// Screen edge the Dock sits on, so Horizon draws its line under the icons.
@property (nonatomic, assign) DKOrientation finishOrientation;
// Particles, timelines and edge art (Dock floor only). Pills stay static.
@property (nonatomic, assign) BOOL sceneDecorationsEnabled;
// Freezes the scene clock, e.g. while the Dock is hidden or the Mac sleeps.
@property (nonatomic, assign) BOOL scenePaused;
// Forwards the pointer (in this view's coordinates) to the living scene.
- (void)updateScenePointer:(NSPoint)point active:(BOOL)active;
// Physical material grain for Settings previews (nil for finishes without grain).
+ (nullable NSImage *)grainTextureForFinish:(DKDockFinish)finish;
// YES when the finish draws its own opaque body and hides the system glass.
+ (BOOL)finishHidesSystemGlass:(DKDockFinish)finish;
@property (nonatomic, assign) CGFloat cornerRadius;
@property (nonatomic, assign) BOOL darkAppearance;
@property (nonatomic, assign) DKGlassStyle glassStyle;
@property (nonatomic, strong, nullable) NSColor *glassTintColor;
@property (nonatomic, readonly) BOOL usesNativeGlassEffectView;
@property (nonatomic, readonly) BOOL opticsTuned;
- (BOOL)supportsUnifiedBezelEar;
- (void)setGlassViewForTesting:(nullable NSView *)glassView usesNative:(BOOL)usesNative;

@property (nonatomic, assign) BOOL appIconPressed;

// Seamless top-center bezel-anchored ear (inverted NotchShape fused monolithically into Dock glass)
@property (nonatomic, assign) CGFloat bezelEarWidth;
@property (nonatomic, assign) CGFloat bezelEarHeight;
@property (nonatomic, assign) CGFloat bezelEarCenterX;
@property (nonatomic, assign) CGFloat bezelEarCornerRadius;
@property (nonatomic, assign) CGFloat bezelEarFilletRadius;
// When YES, renders a standalone inverted-Notch ear anchored flush to the bottom screen bezel (y = 0)
@property (nonatomic, assign) BOOL bezelEarStandaloneMode;

+ (CGPathRef)createUnifiedDockPathForSize:(CGSize)totalSize
                               dockHeight:(CGFloat)dockHeight
                         dockCornerRadius:(CGFloat)dockCornerRadius
                               earCenterX:(CGFloat)earCenterX
                                 earWidth:(CGFloat)earWidth
                                earHeight:(CGFloat)earHeight
                          earCornerRadius:(CGFloat)earCornerRadius
                          earFilletRadius:(CGFloat)earFilletRadius CF_RETURNS_RETAINED;

+ (CGPathRef)createStandaloneBezelNotchPathForSize:(CGSize)size
                                   topCornerRadius:(CGFloat)topRadius
                                      filletRadius:(CGFloat)filletRadius CF_RETURNS_RETAINED;

- (void)setAppIconForegroundImage:(nullable CGImageRef)cgImage
                compositingFilter:(nullable NSString *)filterName
              allowsColorMatching:(BOOL)allowsColorMatching
               prefersHighDynamic:(BOOL)prefersHDR
                      iconPadding:(CGFloat)iconPadding;

- (void)refreshOptics;
+ (BOOL)tuneGlassOpticsInLayerTree:(nullable CALayer *)rootLayer;
+ (BOOL)tuneGlassOpticsInLayerTree:(nullable CALayer *)rootLayer darkAppearance:(BOOL)darkAppearance;
+ (BOOL)tuneGlassOpticsInLayerTree:(nullable CALayer *)rootLayer darkAppearance:(BOOL)darkAppearance style:(DKGlassStyle)style;

@end

// Mirrors DOCKLabelLayer (0x10003ec8c / 0x100014588) & ECCartoucheGlassLayerController:
// Floating glass pill tooltip positioned above/beside the hovered tile.
@interface DKLabelWindow : NSPanel

@property (nonatomic, readonly) NSTextField *titleField;
@property (nonatomic, readonly) NSTextField *subtitleField;

// Exact era-calibrated tooltip metrics:
// - macOS 26/27 (ECCartoucheGlassLayerController): minHeight 26pt, cornerRadius 13pt capsule
// - macOS 14/15 (ECCartoucheBackdropLayerController @ 0x10007a3bc): minHeight 24pt, cornerRadius 4pt cartouche
+ (CGFloat)minimumHeightForNativeGlass:(BOOL)nativeGlass;
+ (CGFloat)preferredCornerRadiusForHeight:(CGFloat)height
                              hasSubtitle:(BOOL)hasSubtitle
                              nativeGlass:(BOOL)nativeGlass;

- (void)showLabel:(NSString *)title
   secondaryLabel:(nullable NSString *)subtitle
      forTileRect:(NSRect)tileScreenRect
      orientation:(DKOrientation)orientation
           screen:(NSScreen *)screen;
- (void)hideTooltip;

@end

NS_ASSUME_NONNULL_END
