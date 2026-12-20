#import <AppKit/AppKit.h>
#import "DKTypes.h"
#import "DKTile.h"
#import "DKPreferences.h"

NS_ASSUME_NONNULL_BEGIN

// Presents iOS-style App Groups above Cove's Dock with 9 apps per page and two native styles:
//   1. DKAppGroupOpenStyleGlassGrid — Compact square iOS 3x3 Liquid Glass squircle with crisp
//      floating Retina app icons, thick prismatic glass refraction, iOS page dots, and swipe paging.
//   2. DKAppGroupOpenStyleRadialArc — Curved radial fan of razor-sharp 256px Retina rotated icons
//      with translucent tapered light beams and Cove's native Liquid Glass hover tooltip.
@interface DKAppGroupController : NSObject

@property (nonatomic, readonly, getter=isExpanded) BOOL expanded;
@property (nonatomic, weak, readonly, nullable) DKTile *activeTile;
@property (nonatomic, readonly) DKAppGroupOpenStyle activeStyle;
@property (nonatomic, readonly) NSInteger currentPage;
@property (nonatomic, readonly) NSInteger totalPages;
@property (nonatomic, readonly) NSRect panelFrame;
@property (nonatomic, readonly) BOOL panelIgnoresMouseEvents;

@property (nonatomic, copy, nullable) void (^onDismiss)(void);
@property (nonatomic, copy, nullable) void (^onLaunchAppRecord)(DKTileRecord *record);
@property (nonatomic, copy, nullable) void (^onRemoveAppAtIndex)(DKTile *groupTile, NSUInteger index, BOOL pinBackToDock);
@property (nonatomic, copy, nullable) BOOL (^onBeginDragOutAppAtIndex)(DKTile *groupTile, NSUInteger index, DKTileRecord *record, NSPoint screenPt);
@property (nonatomic, copy, nullable) void (^onMoveAppInGroup)(DKTile *groupTile, NSUInteger fromIndex, NSUInteger toIndex);
@property (nonatomic, copy, nullable) void (^onDropFilesOntoApp)(DKTileRecord *record, NSArray<NSURL *> *fileURLs);
@property (nonatomic, copy, nullable) void (^onRequestEditGroup)(DKTile *groupTile);
@property (nonatomic, copy, nullable) void (^onHoverTooltip)(NSString * _Nullable title, NSRect itemScreenRect, NSScreen * _Nullable screen);
@property (nonatomic, copy, nullable) NSString * _Nullable (^badgeProvider)(DKTileRecord *record);

- (void)refreshDisplayedBadges;

- (void)toggleGroupTile:(DKTile *)groupTile
       anchorScreenRect:(NSRect)tileScreenRect
            orientation:(DKOrientation)orientation
                 screen:(NSScreen *)screen
           defaultStyle:(DKAppGroupOpenStyle)defaultStyle;

- (void)openGroupTile:(DKTile *)groupTile
     anchorScreenRect:(NSRect)tileScreenRect
          orientation:(DKOrientation)orientation
               screen:(NSScreen *)screen
         defaultStyle:(DKAppGroupOpenStyle)defaultStyle;

- (void)goToPage:(NSInteger)page animated:(BOOL)animated;
- (void)updateRadialMousePassthroughAtScreenPoint:(NSPoint)screenPt;
- (void)dismissAnimated:(BOOL)animated;
- (void)dismiss;

// Pure geometry helper for cross-page iOS 3x3 grid slot mapping (unit-testable).
+ (NSUInteger)crossPageTargetIndexForPointInGrid:(NSPoint)ptInGrid
                                      gridHeight:(CGFloat)gridHeight
                                            page:(NSInteger)page
                                      totalCount:(NSUInteger)totalCount
                                        iconSize:(CGFloat)iconSize
                                             gap:(CGFloat)gap;

@end

NS_ASSUME_NONNULL_END
