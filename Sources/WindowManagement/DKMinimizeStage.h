#import <AppKit/AppKit.h>
#import <CoreGraphics/CoreGraphics.h>

NS_ASSUME_NONNULL_BEGIN

// Dock.app (reverse engineered: -[DockBar handleDockEventMinimizeWindow:context:] ->
// _handleMinimizeWindow:animate:duration:) animates a minimize by warping the REAL window in place
// through CGSSetWindowWarp / SLSTransaction* calls that only the Dock's privileged WindowServer
// connection may issue, and the "animate" flag is chosen by the sender. Cove can neither veto nor
// retarget that animation for a window that is genuinely minimized (AXMinimized).
//
// DKMinimizeStage hides it instead. It captures a pixel-exact still of every display WITHOUT the
// window being minimized (CGWindowList "below" + "above" captures composited by the GPU as two
// layers, so there is no CPU blend), and presents it in a click-through panel at Dock level - 1.
// The warped real window animates beneath the still and is never visible; Cove's own Metal genie
// plays on top of it. The stage is dismissed as soon as the real window has settled.
@interface DKMinimizeStage : NSObject

// YES when Screen Recording access is granted and the CoreGraphics capture entry point resolved.
+ (BOOL)isAvailable;

// Warms the capture pipeline (the very first capture costs ~115ms, later ones ~20ms).
+ (void)prewarm;

// Pure geometry helper (unit-testable): Quartz (top-left origin) rect of an NSScreen frame.
+ (CGRect)quartzRectForScreenFrame:(NSRect)screenFrame primaryScreenHeight:(CGFloat)primaryHeight;

// Pure geometry helper (unit-testable): converts a Quartz rect that lies inside `screenQuartz`
// into the bottom-left-origin coordinate space of a layer-backed view covering that screen.
+ (CGRect)layerRectForQuartzRect:(CGRect)rectQuartz inScreenQuartz:(CGRect)screenQuartz;

// Synchronous capture - call from a background queue. Returns nil when any display fails to
// capture or the result looks blank (the caller must then fall back to a non-stage path).
//   excludedWID    window to leave out of the still (kCGNullWindowID: capture everything on screen)
//   excludedRect   Quartz rect of that window; the dock patch never paints over it
//   dockWindowID   Cove's own dock window (its baked pixels would double-blur the live dock glass)
//   dockPatchRect  Quartz rect covering the visible dock; re-captured WITHOUT the dock window
+ (nullable instancetype)captureExcludingWindowID:(CGWindowID)excludedWID
                                     excludedRect:(CGRect)excludedRect
                                     dockWindowID:(CGWindowID)dockWindowID
                                    dockPatchRect:(CGRect)dockPatchRect;

// Multi-window batch capture (for Option+Click / Opt+Cmd+M synchronized batch minimize):
// captures ONLY displays intersecting union(excludedRect, dockPatchRect) excluding every listed window ID.
+ (nullable instancetype)captureExcludingWindowIDs:(nullable NSArray<NSNumber *> *)excludedWIDs
                                      excludedRect:(CGRect)excludedRect
                                      dockWindowID:(CGWindowID)dockWindowID
                                     dockPatchRect:(CGRect)dockPatchRect;

@property (nonatomic, readonly, getter=isPresented) BOOL presented;

// Main thread. Orders the click-through panels in front. Idempotent.
- (void)present;

// Main thread. Keeps a still of a window visible above the stage (used at the end of a restore so
// there is no gap between Cove's animation ending and the real window being on screen).
- (void)holdSnapshot:(CGImageRef)image atQuartzRect:(CGRect)rectQuartz;

// Main thread. Removes every panel. Idempotent.
- (void)dismiss;

@end

NS_ASSUME_NONNULL_END
