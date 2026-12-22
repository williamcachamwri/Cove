#import <AppKit/AppKit.h>
#import "DKTypes.h"
#import "DKTile.h"

NS_ASSUME_NONNULL_BEGIN

// Mirrors Dock.app's DOCKStackFanLayer (R=3000 circular arc + CGPathAddArc expand/collapse + horizontal
// glass pills), DOCKStackGridLayer (128pt+28pt balanced scrollable grid + subfolder drill-down),
// and List cascading menu — upgraded with async QuickLook thumbnails and direct NSDraggingSource drag-out.
@interface DKStackController : NSObject

@property (nonatomic, readonly, getter=isExpanded) BOOL expanded;
@property (nonatomic, readonly) BOOL openedByHover;
@property (nonatomic, readonly) BOOL pointerInsideStack;
@property (nonatomic, readonly) NSRect panelFrame;
@property (nonatomic, readonly) BOOL panelIgnoresMouseEvents;
@property (nonatomic, weak, readonly, nullable) DKTile *activeTile;
@property (nonatomic, copy, nullable) void (^onDismiss)(void);
@property (nonatomic, copy, nullable) void (^onPointerEntered)(void);
@property (nonatomic, copy, nullable) void (^onPointerExited)(void);

// Click toggle (pins stack open until outside click / Escape / item open).
- (void)toggleStackForTile:(DKTile *)tile
          anchorScreenRect:(NSRect)tileScreenRect
               orientation:(DKOrientation)orientation
                    screen:(NSScreen *)screen;

// Explicit open supporting either click-pinned or hover-triggered Smart Stack expansion.
- (void)openStackForTile:(DKTile *)tile
        anchorScreenRect:(NSRect)tileScreenRect
             orientation:(DKOrientation)orientation
                  screen:(NSScreen *)screen
           pinnedByClick:(BOOL)pinnedByClick;

// Promote an already-open hover stack to click-pinned without re-animating.
- (void)pinActiveStack;

// Returns YES if screenPt lies inside the expanded stack panel or bridge corridor from the Dock tile.
- (BOOL)containsOrBridgesScreenPoint:(NSPoint)screenPt;

// Syncs Fan panel click-through for empty transparent canvas space around the curved arc.
- (void)updateFanMousePassthroughAtScreenPoint:(NSPoint)screenPt;

// Grid instant type-to-filter state & pure testable helpers
@property (nonatomic, readonly, copy) NSString *gridFilterQuery;
@property (nonatomic, readonly, copy) NSArray<NSURL *> *displayedGridURLs;
+ (NSArray<NSURL *> *)filterURLs:(NSArray<NSURL *> *)urls matchingQuery:(nullable NSString *)query;
- (BOOL)handleGridFilterKeyDownCharacter:(nullable NSString *)chars keyCode:(unsigned short)keyCode;

// Dismiss (animated reverse-arc collapse for Fan, smooth fade for Grid).
- (void)dismissAnimated:(BOOL)animated;
- (void)dismiss;

@end

NS_ASSUME_NONNULL_END
