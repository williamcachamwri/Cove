#import <AppKit/AppKit.h>
#import <QuartzCore/QuartzCore.h>
#import "DKTypes.h"
#import "DKNowPlayingMonitor.h"

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, DKMiniPlayerHitRegion) {
    DKMiniPlayerHitNone        = 0,
    DKMiniPlayerHitArtwork     = 1,
    DKMiniPlayerHitPrevious    = 2,
    DKMiniPlayerHitPlayPause   = 3,
    DKMiniPlayerHitNext        = 4,
    DKMiniPlayerHitProgressBar = 5,
    DKMiniPlayerHitLike        = 6,
};

/// Native macOS 27 Liquid Glass Mini Player embedded inline in the Dock:
///  - Whisper-translucent recessed glass pill that lets the Dock's Clear Liquid Glass shine through
///  - Concentric inset continuous-squircle album artwork with 0.5pt hairline edge
///  - Restrained SF Pro Medium/Regular Title · Artist marquee and tabular elapsed timestamp
///  - Cohesive Medium-weight SF Symbols (backward.fill, play/pause, forward.fill, heart)
///  - Architectural 2pt hairline scrub bar aligned strictly under the right content column
@interface DKMiniPlayerLayer : CALayer

@property (nonatomic, strong, readonly, nullable) DKNowPlayingSnapshot *snapshot;
@property (nonatomic, assign) CGFloat revealProgress; // 0.0 = collapsed, 1.0 = fully visible
@property (nonatomic, assign) BOOL closingTransition;
@property (nonatomic, assign) DKMiniPlayerHitRegion hoveredRegion;
@property (nonatomic, assign) DKMiniPlayerHitRegion pressedRegion;
@property (nonatomic, assign) BOOL usesExternalLiquidGlass;
@property (nonatomic, assign, readonly) CGRect cardFrameInSuperlayer;
@property (nonatomic, assign, readonly) CGFloat cardCornerRadius;

- (void)applySnapshot:(nullable DKNowPlayingSnapshot *)snapshot
         trackChanged:(BOOL)trackChanged
            direction:(NSInteger)direction
             animated:(BOOL)animated;

- (void)layoutForCardRect:(CGRect)rect
                tileInset:(CGFloat)inset
              orientation:(DKOrientation)orientation
           darkAppearance:(BOOL)dark
                    scale:(CGFloat)scale;

/// Advances marquee (with smooth ease-to-stop on pause), live elapsed timestamp,
/// and bottom scrub bar. Returns YES while periodic visual updates are needed.
- (BOOL)tickVisualsWithDeltaSeconds:(double)dt;

/// YES when the title marquee is actively translating pixels (needs ~30fps ticks);
/// NO during marquee loop pause or short titles (only 2Hz timestamp/progress updates needed).
- (BOOL)isActivelyScrollingMarquee;

/// YES when playback or marquee deceleration requires periodic visual ticks.
- (BOOL)needsPeriodicVisualTick;

/// Hit-tests a point in the layer's local coordinate space (origin bottom-left of tile frame).
- (DKMiniPlayerHitRegion)hitRegionAtLocalPoint:(CGPoint)pt;

/// Returns normalized [0..1] seek fraction for a local point along the scrub bar.
- (double)progressFractionAtLocalPoint:(CGPoint)pt;

@end

NS_ASSUME_NONNULL_END
