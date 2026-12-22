#import <AppKit/AppKit.h>
#import <QuartzCore/QuartzCore.h>
#import "DKTypes.h"
#import "DKCalendarPeekController.h"

NS_ASSUME_NONNULL_BEGIN

// Translucent 1:1 Liquid Glass inline Calendar capsule inside Cove's Dock (matching Messages pill
// & Mini Player): wraps the live Calendar icon (or renders a crisp mini Calendar badge if Calendar
// is not pinned) alongside the next upcoming event, tabular countdown, or clean today date.
@interface DKCalendarPillLayer : CALayer

@property (nonatomic, copy) NSArray<DKCalendarEventSummary *> *todayEvents;
@property (nonatomic, strong) NSDate *referenceDate;
@property (nonatomic, assign) BOOL hasCalendarAccess;
@property (nonatomic, assign) BOOL showCountdown;
@property (nonatomic, assign) BOOL showLunarDate;
@property (nonatomic, assign) BOOL standaloneMode;           // YES when Calendar icon is not separately pinned
@property (nonatomic, assign) CGFloat revealProgress;        // 0..1 smooth critically-damped spring expansion
@property (nonatomic, assign) BOOL hovered;
@property (nonatomic, assign) BOOL pressed;
@property (nonatomic, assign) BOOL usesExternalLiquidGlass;  // YES when backed by real NSGlassEffectView
@property (nonatomic, assign) BOOL privacyShieldActive;      // Masks event titles ("Busy • in Xm") while keeping countdowns
@property (nonatomic, assign) BOOL temporarilyUnmasked;      // Option+hover on-demand unmasking while Privacy Shield is active
@property (nonatomic, assign, readonly) CGRect capsuleFrameInSuperlayer;
@property (nonatomic, assign, readonly) CGFloat capsuleCornerRadius;
@property (nonatomic, strong, readonly, nullable) DKCalendarEventSummary *activeEvent;
@property (nonatomic, copy, readonly) NSString *displayedTitle;
@property (nonatomic, copy, readonly) NSString *displayedSubtitle;

- (void)layoutForPillRect:(CGRect)pillRect
        calendarTileFrame:(CGRect)calendarTileRect
                tileInset:(CGFloat)inset
              orientation:(DKOrientation)orientation
           darkAppearance:(BOOL)dark
                    scale:(CGFloat)scale;

- (CGFloat)preferredHorizontalWidthForTileSize:(CGFloat)effectiveTileSize
                                     tileInset:(CGFloat)inset
                                    standalone:(BOOL)standalone;

- (BOOL)containsContentHitLocalPoint:(CGPoint)localPoint;
- (BOOL)containsIconHitLocalPoint:(CGPoint)localPoint;

@end

NS_ASSUME_NONNULL_END
