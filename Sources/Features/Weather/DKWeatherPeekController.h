#import <AppKit/AppKit.h>
#import "DKTypes.h"
#import "DKTile.h"
#import "DKGlassFloorView.h"
#import "DKWeatherMonitor.h"

NS_ASSUME_NONNULL_BEGIN

// Floating Liquid Glass Weather Quick-Peek popover anchored above Cove's Weather Dock Pill
// or Weather.app icon. Uses the exact 1:1 NSGlassEffectView (DKGlassStyleLiquidSquircle)
// optical material, continuous 32pt squircle curvature, and quiet two-column editorial rhythm
// of DKCalendarPeekController & DKAppGroupController (zero muddy opaque blue slop).
@interface DKWeatherPeekController : NSObject

@property (nonatomic, readonly, getter=isVisible) BOOL visible;
@property (nonatomic, weak, readonly, nullable) DKTile *activeTile;
@property (nonatomic, readonly) BOOL pointerInsidePanel;
@property (nonatomic, readonly) NSRect panelFrame;
@property (nonatomic, readonly) BOOL usesNativeGlassEffectView;
@property (nonatomic, readonly) DKGlassStyle glassStyle;
@property (nonatomic, assign) DKWeatherTempUnit tempUnit;
@property (nonatomic, assign) BOOL locationAuthorizationRequired;
@property (nonatomic, strong, readonly, nullable) DKWeatherSnapshot *displayedSnapshot;

@property (nonatomic, copy, nullable) void (^onVisibilityChanged)(BOOL visible);
@property (nonatomic, copy, nullable) void (^onPointerEntered)(void);
@property (nonatomic, copy, nullable) void (^onPointerExited)(void);
@property (nonatomic, copy, nullable) void (^onRequestRefresh)(void);

- (void)showForTile:(nullable DKTile *)tile
   anchorScreenRect:(NSRect)tileScreenRect
        orientation:(DKOrientation)orientation
             screen:(NSScreen *)screen
           snapshot:(nullable DKWeatherSnapshot *)snapshot;

- (void)updateWithSnapshot:(nullable DKWeatherSnapshot *)snapshot;
- (BOOL)containsOrBridgesScreenPoint:(NSPoint)screenPt;
- (void)dismissAnimated:(BOOL)animated;
- (void)dismiss;
- (void)openWeatherApplication;

@end

NS_ASSUME_NONNULL_END
