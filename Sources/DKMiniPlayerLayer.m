#import "DKMiniPlayerLayer.h"
#import <CoreText/CoreText.h>
#import <math.h>

static CGFloat DKClampCG(CGFloat v, CGFloat lo, CGFloat hi) {
    return (v < lo) ? lo : ((v > hi) ? hi : v);
}

static CGFloat DKSmoothstep(CGFloat edge0, CGFloat edge1, CGFloat x) {
    if (edge1 <= edge0) return (x >= edge1) ? 1.0 : 0.0;
    CGFloat t = DKClampCG((x - edge0) / (edge1 - edge0), 0.0, 1.0);
    return t * t * (3.0 - 2.0 * t);
}

static NSString *DKFormatMediaTime(double seconds) {
    if (!isfinite(seconds) || seconds < 0.0) seconds = 0.0;
    long total = (long)floor(seconds + 0.05);
    long hrs = total / 3600;
    long mins = (total % 3600) / 60;
    long secs = total % 60;
    if (hrs > 0) {
        return [NSString stringWithFormat:@"%ld:%02ld:%02ld", hrs, mins, secs];
    }
    return [NSString stringWithFormat:@"%ld:%02ld", mins, secs];
}

static CGImageRef _Nullable DKCreateSymbolCGImage(NSString *symbolName,
                                                  CGFloat pointSize,
                                                  NSFontWeight weight,
                                                  NSColor *tintColor,
                                                  CGFloat scale) {
    NSImage *sym = [NSImage imageWithSystemSymbolName:symbolName accessibilityDescription:nil];
    if (!sym) return nil;
    NSImageSymbolConfiguration *cfg = [NSImageSymbolConfiguration configurationWithPointSize:pointSize
                                                                                      weight:weight];
    NSImage *configured = [sym imageWithSymbolConfiguration:cfg] ?: sym;
    NSSize sz = configured.size;
    if (sz.width < 1.0 || sz.height < 1.0) sz = NSMakeSize(pointSize, pointSize);

    CGFloat pxW = ceil(sz.width * scale);
    CGFloat pxH = ceil(sz.height * scale);
    if (pxW < 2.0 || pxH < 2.0) return nil;

    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(NULL, (size_t)pxW, (size_t)pxH, 8, 0, cs,
                                             kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Host);
    CGColorSpaceRelease(cs);
    if (!ctx) return nil;

    NSGraphicsContext *nsCtx = [NSGraphicsContext graphicsContextWithCGContext:ctx flipped:NO];
    [NSGraphicsContext saveGraphicsState];
    [NSGraphicsContext setCurrentContext:nsCtx];
    CGContextScaleCTM(ctx, scale, scale);

    NSRect drawRect = NSMakeRect(0, 0, sz.width, sz.height);
    [configured drawInRect:drawRect fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1.0];
    [tintColor setFill];
    NSRectFillUsingOperation(drawRect, NSCompositingOperationSourceAtop);

    [NSGraphicsContext restoreGraphicsState];
    CGImageRef out = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    return out;
}

static CGImageRef _Nullable DKCreateCrispArtworkCGImage(NSImage * _Nullable image, CGFloat targetPx) {
    if (!image) return nil;
    NSRect proposed = NSMakeRect(0, 0, targetPx, targetPx);
    CGImageRef cg = [image CGImageForProposedRect:&proposed context:nil hints:@{
        NSImageHintCTM: [NSAffineTransform transform]
    }];
    if (cg && CGImageGetWidth(cg) >= 64) {
        return CGImageRetain(cg);
    }
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(NULL, (size_t)targetPx, (size_t)targetPx, 8, 0, cs,
                                             kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Host);
    CGColorSpaceRelease(cs);
    if (!ctx) return NULL;
    NSGraphicsContext *nsCtx = [NSGraphicsContext graphicsContextWithCGContext:ctx flipped:NO];
    [NSGraphicsContext saveGraphicsState];
    [NSGraphicsContext setCurrentContext:nsCtx];
    [image drawInRect:NSMakeRect(0, 0, targetPx, targetPx) fromRect:NSZeroRect operation:NSCompositingOperationCopy fraction:1.0];
    [NSGraphicsContext restoreGraphicsState];
    CGImageRef out = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    return out;
}

@interface DKMiniPlayerLayer ()
@property (nonatomic, strong, readwrite, nullable) DKNowPlayingSnapshot *snapshot;
@property (nonatomic, strong) CALayer *cardLayer;
@property (nonatomic, strong) CAGradientLayer *ambientTintLayer;
@property (nonatomic, strong) CALayer *pauseCalmScrimLayer;
@property (nonatomic, strong) CALayer *contentRootLayer;

// Concentric inset continuous-squircle album artwork (crisp, zero smear)
@property (nonatomic, strong) CALayer *artworkContainer;
@property (nonatomic, strong) CALayer *artworkLayer;
@property (nonatomic, strong) CALayer *outgoingArtworkLayer;

// Marquee Title · Artist stack
@property (nonatomic, strong) CALayer *marqueeClipLayer;
@property (nonatomic, strong) CAGradientLayer *marqueeFadeMask;
@property (nonatomic, strong) CALayer *titleTrackLayer;
@property (nonatomic, strong) CATextLayer *titlePrimaryLayer;
@property (nonatomic, strong) CATextLayer *titleCloneLayer;
@property (nonatomic, strong) CATextLayer *outgoingTitleLayer;

// Top-right tabular elapsed timestamp ("1:00")
@property (nonatomic, strong) CATextLayer *timeLabelLayer;
@property (nonatomic, assign) long lastFormattedSecond;
@property (nonatomic, assign) BOOL showsTimestamp;

// Cohesive Medium-weight controls (Previous, Play/Pause, Next, Like Heart)
@property (nonatomic, strong) CALayer *prevBgLayer;
@property (nonatomic, strong) CALayer *prevIconLayer;
@property (nonatomic, strong) CALayer *playBgLayer;
@property (nonatomic, strong) CALayer *playIconLayer;
@property (nonatomic, strong) CALayer *nextBgLayer;
@property (nonatomic, strong) CALayer *nextIconLayer;
@property (nonatomic, strong) CALayer *likeBgLayer;
@property (nonatomic, strong) CALayer *likeIconLayer;

// Architectural hairline scrub bar aligned strictly under the right content column
@property (nonatomic, strong) CALayer *progressTrackLayer;
@property (nonatomic, strong) CALayer *progressFillLayer;
@property (nonatomic, assign) CGRect progressTrackHitRect;
@property (nonatomic, assign) CGRect progressTrackFrameLocal;

// Layout hit rects (in self local coords)
@property (nonatomic, assign) CGRect artworkHitRect;
@property (nonatomic, assign) CGRect prevHitRect;
@property (nonatomic, assign) CGRect playHitRect;
@property (nonatomic, assign) CGRect nextHitRect;
@property (nonatomic, assign) CGRect likeHitRect;

// Appearance & marquee state
@property (nonatomic, assign) BOOL darkAppearance;
@property (nonatomic, assign) CGFloat backingScale;
@property (nonatomic, assign) DKOrientation orientation;
@property (nonatomic, assign) CGFloat lastIconPointSize;
@property (nonatomic, assign) BOOL lastSymbolDark;
@property (nonatomic, assign) BOOL lastSymbolPlaying;
@property (nonatomic, assign) BOOL lastSymbolFavorite;
@property (nonatomic, assign) BOOL symbolsBuilt;

@property (nonatomic, assign) CGFloat titleTextWidth;
@property (nonatomic, assign) CGFloat marqueeAvailableWidth;
@property (nonatomic, assign) BOOL marqueeNeeded;
@property (nonatomic, assign) double marqueePauseRemaining;
@property (nonatomic, assign) CGFloat marqueeOffset;
@property (nonatomic, assign) double marqueeSpeedFactor; // smoothly eases 1.0 <-> 0.0 on pause (zero snap)
@property (nonatomic, assign) CGFloat lastCardHeight;
@property (nonatomic, assign) CGFloat lastTitleFontSize;
@end

@implementation DKMiniPlayerLayer

- (instancetype)init {
    self = [super init];
    if (self) {
        _backingScale = 2.0;
        _darkAppearance = YES;
        _revealProgress = 0.0;
        _marqueePauseRemaining = 1.6;
        _marqueeSpeedFactor = 1.0;
        _lastFormattedSecond = -1;
        self.masksToBounds = NO;
        self.actions = @{
            @"bounds": NSNull.null,
            @"position": NSNull.null,
            @"frame": NSNull.null,
            @"opacity": NSNull.null,
            @"transform": NSNull.null,
        };

        NSDictionary *noAnim = @{
            @"bounds": NSNull.null,
            @"position": NSNull.null,
            @"frame": NSNull.null,
            @"cornerRadius": NSNull.null,
            @"contents": NSNull.null,
            @"sublayerTransform": NSNull.null,
            @"locations": NSNull.null,
            @"startPoint": NSNull.null,
            @"endPoint": NSNull.null,
        };

        // 1. Recessed translucent glass pill harmonizing with macOS 27 Clear Liquid Glass
        _cardLayer = [CALayer layer];
        _cardLayer.masksToBounds = YES;
        _cardLayer.cornerCurve = kCACornerCurveContinuous;
        _cardLayer.borderWidth = 0.75;
        _cardLayer.actions = noAnim;
        [self addSublayer:_cardLayer];

        // 2. Whisper-subtle ambient album color wash (low alpha so real Liquid Glass stays live)
        _ambientTintLayer = [CAGradientLayer layer];
        _ambientTintLayer.startPoint = CGPointMake(0.0, 0.5);
        _ambientTintLayer.endPoint = CGPointMake(1.0, 0.5);
        _ambientTintLayer.locations = @[@0.0, @0.48, @1.0];
        _ambientTintLayer.actions = @{
            @"bounds": NSNull.null,
            @"position": NSNull.null,
            @"frame": NSNull.null,
            @"locations": NSNull.null,
        };
        [_cardLayer addSublayer:_ambientTintLayer];

        // 3. Calm pause scrim (0px movement on pause -> zero jitter)
        _pauseCalmScrimLayer = [CALayer layer];
        _pauseCalmScrimLayer.backgroundColor = [NSColor colorWithWhite:0.0 alpha:1.0].CGColor;
        _pauseCalmScrimLayer.opacity = 0.0f;
        _pauseCalmScrimLayer.actions = @{ @"bounds": NSNull.null, @"position": NSNull.null, @"frame": NSNull.null };
        [_cardLayer addSublayer:_pauseCalmScrimLayer];

        _contentRootLayer = [CALayer layer];
        _contentRootLayer.masksToBounds = NO;
        _contentRootLayer.actions = noAnim;
        [_cardLayer addSublayer:_contentRootLayer];

        // 4. Concentric inset continuous-squircle album cover (razor sharp, hairline edge)
        _artworkContainer = [CALayer layer];
        _artworkContainer.masksToBounds = YES;
        _artworkContainer.cornerCurve = kCACornerCurveContinuous;
        _artworkContainer.borderWidth = 0.5;
        _artworkContainer.actions = noAnim;
        [_contentRootLayer addSublayer:_artworkContainer];

        _outgoingArtworkLayer = [CALayer layer];
        _outgoingArtworkLayer.contentsGravity = kCAGravityResizeAspectFill;
        _outgoingArtworkLayer.minificationFilter = kCAFilterTrilinear;
        _outgoingArtworkLayer.magnificationFilter = kCAFilterTrilinear;
        _outgoingArtworkLayer.opacity = 0.0f;
        _outgoingArtworkLayer.actions = noAnim;
        [_artworkContainer addSublayer:_outgoingArtworkLayer];

        _artworkLayer = [CALayer layer];
        _artworkLayer.contentsGravity = kCAGravityResizeAspectFill;
        _artworkLayer.minificationFilter = kCAFilterTrilinear;
        _artworkLayer.magnificationFilter = kCAFilterTrilinear;
        _artworkLayer.actions = noAnim;
        [_artworkContainer addSublayer:_artworkLayer];

        // 5. Marquee Title · Artist stack
        _marqueeClipLayer = [CALayer layer];
        _marqueeClipLayer.masksToBounds = YES;
        _marqueeClipLayer.actions = noAnim;
        [_contentRootLayer addSublayer:_marqueeClipLayer];

        _marqueeFadeMask = [CAGradientLayer layer];
        _marqueeFadeMask.startPoint = CGPointMake(0.0, 0.5);
        _marqueeFadeMask.endPoint = CGPointMake(1.0, 0.5);
        _marqueeFadeMask.actions = noAnim;

        _titleTrackLayer = [CALayer layer];
        _titleTrackLayer.actions = noAnim;
        [_marqueeClipLayer addSublayer:_titleTrackLayer];

        _outgoingTitleLayer = [self makeTitleTextLayer];
        _outgoingTitleLayer.opacity = 0.0f;
        [_marqueeClipLayer addSublayer:_outgoingTitleLayer];

        _titlePrimaryLayer = [self makeTitleTextLayer];
        [_titleTrackLayer addSublayer:_titlePrimaryLayer];

        _titleCloneLayer = [self makeTitleTextLayer];
        _titleCloneLayer.hidden = YES;
        [_titleTrackLayer addSublayer:_titleCloneLayer];

        // 6. Quiet tabular elapsed timestamp ("1:00")
        _timeLabelLayer = [CATextLayer layer];
        _timeLabelLayer.alignmentMode = kCAAlignmentRight;
        _timeLabelLayer.wrapped = NO;
        _timeLabelLayer.contentsScale = 2.0;
        _timeLabelLayer.actions = @{
            @"bounds": NSNull.null, @"position": NSNull.null, @"frame": NSNull.null,
            @"string": NSNull.null, @"foregroundColor": NSNull.null, @"fontSize": NSNull.null,
        };
        [_contentRootLayer addSublayer:_timeLabelLayer];

        // 7. Cohesive Medium-weight controls (⏮ ⏸ ⏭ + ♡)
        _prevBgLayer = [self makeButtonBgLayer];
        _prevIconLayer = [self makeButtonIconLayer];
        [_prevBgLayer addSublayer:_prevIconLayer];
        [_contentRootLayer addSublayer:_prevBgLayer];

        _playBgLayer = [self makeButtonBgLayer];
        _playIconLayer = [self makeButtonIconLayer];
        [_playBgLayer addSublayer:_playIconLayer];
        [_contentRootLayer addSublayer:_playBgLayer];

        _nextBgLayer = [self makeButtonBgLayer];
        _nextIconLayer = [self makeButtonIconLayer];
        [_nextBgLayer addSublayer:_nextIconLayer];
        [_contentRootLayer addSublayer:_nextBgLayer];

        _likeBgLayer = [self makeButtonBgLayer];
        _likeIconLayer = [self makeButtonIconLayer];
        [_likeBgLayer addSublayer:_likeIconLayer];
        [_contentRootLayer addSublayer:_likeBgLayer];

        // 8. Architectural hairline scrub bar (zero neon glow)
        _progressTrackLayer = [CALayer layer];
        _progressTrackLayer.cornerCurve = kCACornerCurveContinuous;
        _progressTrackLayer.masksToBounds = NO;
        _progressTrackLayer.actions = noAnim;
        [_contentRootLayer addSublayer:_progressTrackLayer];

        _progressFillLayer = [CALayer layer];
        _progressFillLayer.cornerCurve = kCACornerCurveContinuous;
        _progressFillLayer.actions = noAnim;
        [_progressTrackLayer addSublayer:_progressFillLayer];

        [self updateAppearanceColorsAnimated:NO];
    }
    return self;
}

- (CATextLayer *)makeTitleTextLayer {
    CATextLayer *tl = [CATextLayer layer];
    tl.alignmentMode = kCAAlignmentLeft;
    tl.truncationMode = kCATruncationNone;
    tl.wrapped = NO;
    tl.contentsScale = 2.0;
    tl.actions = @{
        @"bounds": NSNull.null,
        @"position": NSNull.null,
        @"frame": NSNull.null,
        @"string": NSNull.null,
        @"foregroundColor": NSNull.null,
        @"fontSize": NSNull.null,
    };
    return tl;
}

- (CALayer *)makeButtonBgLayer {
    CALayer *bg = [CALayer layer];
    bg.cornerCurve = kCACornerCurveContinuous;
    bg.backgroundColor = [NSColor colorWithWhite:1.0 alpha:0.0].CGColor;
    bg.actions = @{ @"bounds": NSNull.null, @"position": NSNull.null, @"frame": NSNull.null, @"cornerRadius": NSNull.null };
    return bg;
}

- (CALayer *)makeButtonIconLayer {
    CALayer *ic = [CALayer layer];
    ic.contentsGravity = kCAGravityResizeAspect;
    ic.minificationFilter = kCAFilterTrilinear;
    ic.magnificationFilter = kCAFilterTrilinear;
    ic.actions = @{ @"bounds": NSNull.null, @"position": NSNull.null, @"frame": NSNull.null, @"contents": NSNull.null };
    return ic;
}

#pragma mark - Restrained Translucent Palette & Appearance

- (void)updateAppearanceColorsAnimated:(BOOL)animated {
    NSColor *dom = self.snapshot.dominantColor;
    NSColor *sec = self.snapshot.secondaryColor;

    NSColor *c0, *c1, *c2;
    if (self.darkAppearance) {
        // Keep base whisper-translucent so real NSGlassEffectView optics remain visible underneath
        NSColor *tint = dom ?: sec;
        c0 = tint ? [tint colorWithAlphaComponent:0.86] : [NSColor colorWithSRGBRed:0.14 green:0.15 blue:0.20 alpha:0.78];
        c1 = tint ? [tint colorWithAlphaComponent:0.68] : [NSColor colorWithSRGBRed:0.20 green:0.21 blue:0.27 alpha:0.68];
        c2 = [NSColor colorWithWhite:0.0 alpha:0.0];
        self.cardLayer.backgroundColor = [NSColor colorWithWhite:0.08 alpha:0.42].CGColor;
        self.cardLayer.borderColor = [NSColor colorWithWhite:1.0 alpha:0.17].CGColor;
        self.artworkContainer.borderColor = [NSColor colorWithWhite:1.0 alpha:0.14].CGColor;
        self.artworkContainer.backgroundColor = [NSColor colorWithWhite:1.0 alpha:0.06].CGColor;
        self.progressTrackLayer.backgroundColor = [NSColor colorWithWhite:1.0 alpha:0.18].CGColor;
        self.progressFillLayer.backgroundColor = [NSColor colorWithWhite:1.0 alpha:0.86].CGColor;
        self.timeLabelLayer.foregroundColor = [NSColor colorWithWhite:1.0 alpha:0.58].CGColor;
    } else {
        NSColor *tint = dom ?: sec;
        c0 = tint ? [tint colorWithAlphaComponent:0.11] : [NSColor colorWithWhite:0.0 alpha:0.02];
        c1 = tint ? [tint colorWithAlphaComponent:0.04] : [NSColor colorWithWhite:0.0 alpha:0.01];
        c2 = [NSColor colorWithWhite:1.0 alpha:0.0];
        self.cardLayer.backgroundColor = [NSColor colorWithWhite:1.0 alpha:0.42].CGColor;
        self.cardLayer.borderColor = [NSColor colorWithWhite:0.0 alpha:0.10].CGColor;
        self.artworkContainer.borderColor = [NSColor colorWithWhite:0.0 alpha:0.10].CGColor;
        self.artworkContainer.backgroundColor = [NSColor colorWithWhite:0.0 alpha:0.04].CGColor;
        self.progressTrackLayer.backgroundColor = [NSColor colorWithWhite:0.0 alpha:0.12].CGColor;
        self.progressFillLayer.backgroundColor = [NSColor colorWithWhite:0.0 alpha:0.72].CGColor;
        self.timeLabelLayer.foregroundColor = [NSColor colorWithWhite:0.0 alpha:0.46].CGColor;
    }

    NSArray *nextColors = @[(__bridge id)c0.CGColor, (__bridge id)c1.CGColor, (__bridge id)c2.CGColor];
    if (animated && self.ambientTintLayer.colors != nil) {
        CABasicAnimation *ca = [CABasicAnimation animationWithKeyPath:@"colors"];
        ca.fromValue = self.ambientTintLayer.colors;
        ca.toValue = nextColors;
        ca.duration = 0.42;
        ca.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
        [self.ambientTintLayer addAnimation:ca forKey:@"paletteCrossfade"];
    }
    self.ambientTintLayer.colors = nextColors;

    if (self.snapshot) {
        [self recomputeTitleMetrics];
    }
}

- (NSAttributedString *)attributedTitleAndArtistForSnapshot:(nullable DKNowPlayingSnapshot *)snapshot {
    NSString *title = snapshot.displayTitle ?: @"";
    NSString *artist = snapshot.artist ?: @"";
    CGFloat fontSize = (self.lastTitleFontSize > 1.0) ? self.lastTitleFontSize : 11.5;

    NSFont *titleFont = [NSFont systemFontOfSize:fontSize weight:NSFontWeightBold];
    NSColor *titleColor = self.darkAppearance
        ? [NSColor colorWithWhite:1.0 alpha:0.94]
        : [NSColor colorWithWhite:0.06 alpha:0.90];

    NSMutableAttributedString *attr = [[NSMutableAttributedString alloc] initWithString:title attributes:@{
        NSFontAttributeName: titleFont,
        NSForegroundColorAttributeName: titleColor,
        NSKernAttributeName: @(-0.12),
    }];

    if (artist.length > 0 && ![artist isEqualToString:title]) {
        NSFont *artistFont = [NSFont systemFontOfSize:MAX(9.5, fontSize - 0.5) weight:NSFontWeightRegular];
        NSColor *dotColor = self.darkAppearance
            ? [NSColor colorWithWhite:1.0 alpha:0.32]
            : [NSColor colorWithWhite:0.0 alpha:0.30];
        NSColor *artistColor = self.darkAppearance
            ? [NSColor colorWithWhite:1.0 alpha:0.54]
            : [NSColor colorWithWhite:0.08 alpha:0.52];
        [attr appendAttributedString:[[NSAttributedString alloc] initWithString:@" · " attributes:@{
            NSFontAttributeName: artistFont,
            NSForegroundColorAttributeName: dotColor,
        }]];
        [attr appendAttributedString:[[NSAttributedString alloc] initWithString:artist attributes:@{
            NSFontAttributeName: artistFont,
            NSForegroundColorAttributeName: artistColor,
        }]];
    }
    return attr;
}

- (void)rebuildControlSymbolsForPointSize:(CGFloat)ptSize
                                  playing:(BOOL)playing
                                 favorite:(BOOL)favorite
                        animatedPlayMorph:(BOOL)animatedPlay
                        animatedLikeMorph:(BOOL)animatedLike {
    CGFloat clampedPt = round(DKClampCG(ptSize, 10.5, 14.5) * 2.0) * 0.5;
    BOOL needAll = (!self.symbolsBuilt ||
                    fabs(self.lastIconPointSize - clampedPt) > 0.25 ||
                    self.lastSymbolDark != self.darkAppearance);
    BOOL needPlay = needAll || (self.lastSymbolPlaying != playing);
    BOOL needLike = needAll || (self.lastSymbolFavorite != favorite);
    if (!needAll && !needPlay && !needLike) return;

    NSColor *primaryTint = self.darkAppearance
        ? [NSColor colorWithWhite:1.0 alpha:0.92]
        : [NSColor colorWithWhite:0.06 alpha:0.86];
    NSColor *secondaryTint = self.darkAppearance
        ? [NSColor colorWithWhite:1.0 alpha:0.78]
        : [NSColor colorWithWhite:0.08 alpha:0.72];
    CGFloat sc = MAX(2.0, self.backingScale);

    if (needAll) {
        CGImageRef prevCG = DKCreateSymbolCGImage(@"backward.end.fill", clampedPt * 0.90, NSFontWeightBold, primaryTint, sc);
        self.prevIconLayer.contents = (__bridge_transfer id)prevCG;
        self.prevIconLayer.contentsScale = sc;

        CGImageRef nextCG = DKCreateSymbolCGImage(@"forward.end.fill", clampedPt * 0.90, NSFontWeightBold, primaryTint, sc);
        self.nextIconLayer.contents = (__bridge_transfer id)nextCG;
        self.nextIconLayer.contentsScale = sc;
    }

    if (needPlay) {
        NSString *symName = playing ? @"pause.fill" : @"play.fill";
        CGImageRef playCG = DKCreateSymbolCGImage(symName, clampedPt * 1.08, NSFontWeightSemibold, primaryTint, sc);
        self.playIconLayer.contents = (__bridge_transfer id)playCG;
        self.playIconLayer.contentsScale = sc;

        if (animatedPlay && self.symbolsBuilt) {
            CAMediaTimingFunction *ease = [CAMediaTimingFunction functionWithControlPoints:0.25f :0.1f :0.25f :1.0f];
            CABasicAnimation *scale = [CABasicAnimation animationWithKeyPath:@"transform.scale"];
            scale.fromValue = @0.90;
            scale.toValue = @1.0;
            scale.duration = 0.14;
            scale.timingFunction = ease;
            [self.playIconLayer addAnimation:scale forKey:@"playSmoothScale"];

            CABasicAnimation *fade = [CABasicAnimation animationWithKeyPath:@"opacity"];
            fade.fromValue = @0.60;
            fade.toValue = @1.0;
            fade.duration = 0.14;
            fade.timingFunction = ease;
            [self.playIconLayer addAnimation:fade forKey:@"playSmoothFade"];
        }
    }

    if (needLike) {
        NSColor *heartColor = favorite
            ? [NSColor colorWithSRGBRed:1.0 green:0.18 blue:0.33 alpha:0.96]
            : (self.darkAppearance ? [NSColor colorWithWhite:1.0 alpha:0.54]
                                   : [NSColor colorWithWhite:0.08 alpha:0.46]);
        NSString *heartSym = favorite ? @"heart.fill" : @"heart";
        CGImageRef heartCG = DKCreateSymbolCGImage(heartSym, clampedPt * 0.92, NSFontWeightMedium, heartColor, sc);
        self.likeIconLayer.contents = (__bridge_transfer id)heartCG;
        self.likeIconLayer.contentsScale = sc;

        if (animatedLike && self.symbolsBuilt) {
            CASpringAnimation *pop = [CASpringAnimation animationWithKeyPath:@"transform.scale"];
            pop.mass = 0.8;
            pop.stiffness = 420.0;
            pop.damping = 24.0;
            pop.fromValue = favorite ? @0.80 : @1.08;
            pop.toValue = @1.0;
            pop.duration = pop.settlingDuration;
            [self.likeIconLayer addAnimation:pop forKey:@"heartPop"];
        }
    }

    self.lastIconPointSize = clampedPt;
    self.lastSymbolDark = self.darkAppearance;
    self.lastSymbolPlaying = playing;
    self.lastSymbolFavorite = favorite;
    self.symbolsBuilt = YES;
}


@end
