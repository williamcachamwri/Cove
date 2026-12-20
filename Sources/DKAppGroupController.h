#import <AppKit/AppKit.h>
#import "DKTypes.h"
#import "DKTile.h"
#import "DKPreferences.h"

NS_ASSUME_NONNULL_BEGIN

// Presents iOS-style App Groups above Cove's Dock with 9 apps per page and two native styles:
//   1. DKAppGroupOpenStyleGlassGrid — Liquid Glass squircle container + frosted glass sub-cards
//      (top-left app icon, bottom-left title, iOS page dots, horizontal swipe/arrow paging)
//   2. DKAppGroupOpenStyleRadialArc — Curved radial fan of tangentially angled app icons with
//      translucent tapered light beams and a dark frosted title callout pill with downward beak.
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
@property (nonatomic, copy, nullable) void (^onRequestEditGroup)(DKTile *groupTile);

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

@end

NS_ASSUME_NONNULL_END
