#import <AppKit/AppKit.h>
#import <CoreGraphics/CoreGraphics.h>
#import "DKTypes.h"
#import "DKTile.h"
#import "DKWindowMinimizeManager.h"

NS_ASSUME_NONNULL_BEGIN

@interface DKPreviewWindowInfo : NSObject
@property (nonatomic, assign) CGWindowID windowID;
@property (nonatomic, assign) pid_t ownerPID;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *appName;
@property (nonatomic, assign) CGRect quartzBounds;
@property (nonatomic, assign) BOOL minimized;
@property (nonatomic, copy, nullable) NSString *spaceBadge;
@property (nonatomic, strong, nullable) NSImage *thumbnail;
@property (nonatomic, strong, nullable) NSImage *appIcon;
@end

// Live Exposé Hover Window Preview strip floating cleanly above a hovered running app tile.
// Pure Objective-C backed by native NSGlassEffectView (DKGlassFloorView) and SkyLight Retina capture.
@interface DKWindowPreviewController : NSObject

@property (nonatomic, readonly, getter=isVisible) BOOL visible;
@property (nonatomic, weak, readonly, nullable) DKTile *activeTile;
@property (nonatomic, readonly) BOOL pointerInsidePreview;
@property (nonatomic, readonly) NSRect panelFrame;
@property (nonatomic, readonly) NSUInteger displayedCardCount;

@property (nonatomic, copy, nullable) void (^onVisibilityChanged)(BOOL visible);
@property (nonatomic, copy, nullable) void (^onPointerEntered)(void);
@property (nonatomic, copy, nullable) void (^onPointerExited)(void);
@property (nonatomic, copy, nullable) BOOL (^onRestoreMinimizedWindow)(CGWindowID windowID);
@property (nonatomic, copy, nullable) void (^onCloseMinimizedWindow)(CGWindowID windowID);

// Show live window previews for a running app tile (enumerates CG/AX + Cove minimized windows).
- (void)showPreviewForTile:(DKTile *)tile
          anchorScreenRect:(NSRect)tileScreenRect
               orientation:(DKOrientation)orientation
                    screen:(NSScreen *)screen
           minimizeManager:(nullable DKWindowMinimizeManager *)minimizeManager;

// Deterministic presenter for tests & live preview inspection.
- (void)showPreviewForTile:(DKTile *)tile
          anchorScreenRect:(NSRect)tileScreenRect
               orientation:(DKOrientation)orientation
                    screen:(NSScreen *)screen
                   windows:(NSArray<DKPreviewWindowInfo *> *)windows;

// Returns YES if screenPt lies within the preview panel or the cursor bridge corridor from anchorRect.
- (BOOL)containsOrBridgesScreenPoint:(NSPoint)screenPt;

// Smoothly dismiss the preview strip.
- (void)dismissAnimated:(BOOL)animated;
- (void)dismiss;

// Enumerate active & minimized windows for a running process (shared helper & unit-testable).
+ (NSArray<DKPreviewWindowInfo *> *)enumerateWindowsForPID:(pid_t)pid
                                                   appName:(NSString *)appName
                                                   appIcon:(nullable NSImage *)appIcon
                                           minimizeManager:(nullable DKWindowMinimizeManager *)minimizeManager;

@end

NS_ASSUME_NONNULL_END
