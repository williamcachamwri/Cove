#import <AppKit/AppKit.h>
#import "DKTypes.h"
#import "DKTile.h"

NS_ASSUME_NONNULL_BEGIN

// Mirrors DOCKStack, DOCKStackFanLayer (R=3000 arc), DOCKStackGridLayer (128pt+28pt balanced grid + drill-down),
// and List cascading menu.
@interface DKStackController : NSObject

@property (nonatomic, readonly, getter=isExpanded) BOOL expanded;
@property (nonatomic, weak, readonly, nullable) DKTile *activeTile;
@property (nonatomic, copy, nullable) void (^onDismiss)(void);

- (void)toggleStackForTile:(DKTile *)tile
            anchorScreenRect:(NSRect)tileScreenRect
                 orientation:(DKOrientation)orientation
                      screen:(NSScreen *)screen;
- (void)dismiss;

@end

NS_ASSUME_NONNULL_END
