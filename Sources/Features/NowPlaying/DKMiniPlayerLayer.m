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
@property (nonatomic, assign) NSInteger marqueeMaskState; // -1=uninitialized, 0=none, 1=rightOnly, 2=leftAndRight
@property (nonatomic, assign) CGFloat lastCardHeight;
@property (nonatomic, assign) CGFloat lastTitleFontSize;
@property (nonatomic, assign) BOOL compactHideTimestamp;
@property (nonatomic, assign) BOOL compactHideProgress;
@property (nonatomic, assign, readwrite) CGRect cardFrameInSuperlayer;
@property (nonatomic, assign, readwrite) CGFloat cardCornerRadius;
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
        _cardLayer.borderWidth = 0.5;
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
        _marqueeMaskState = -1;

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
        _progressTrackLayer.masksToBounds = YES;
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

- (void)setUsesExternalLiquidGlass:(BOOL)usesExternalLiquidGlass {
    if (_usesExternalLiquidGlass == usesExternalLiquidGlass) return;
    _usesExternalLiquidGlass = usesExternalLiquidGlass;
    [self updateAppearanceColorsAnimated:NO];
}

- (void)updateAppearanceColorsAnimated:(BOOL)animated {
    NSColor *dom = self.snapshot.dominantColor;
    NSColor *sec = self.snapshot.secondaryColor;

    NSColor *c0, *c1, *c2;
    if (self.darkAppearance) {
        // Keep base whisper-translucent so real NSGlassEffectView optics remain visible underneath
        NSColor *tint = dom ?: sec;
        if (self.usesExternalLiquidGlass) {
            c0 = tint ? [tint colorWithAlphaComponent:0.08] : [NSColor colorWithWhite:1.0 alpha:0.0];
            c1 = tint ? [tint colorWithAlphaComponent:0.025] : [NSColor colorWithWhite:1.0 alpha:0.0];
            c2 = [NSColor colorWithWhite:0.0 alpha:0.0];
            self.cardLayer.backgroundColor = NSColor.clearColor.CGColor;
            self.cardLayer.borderWidth = 0.0;
            self.cardLayer.borderColor = NSColor.clearColor.CGColor;
        } else {
            c0 = tint ? [tint colorWithAlphaComponent:0.15] : [NSColor colorWithWhite:1.0 alpha:0.04];
            c1 = tint ? [tint colorWithAlphaComponent:0.05] : [NSColor colorWithWhite:1.0 alpha:0.015];
            c2 = [NSColor colorWithWhite:0.0 alpha:0.0];
            self.cardLayer.backgroundColor = [NSColor colorWithWhite:1.0 alpha:0.085].CGColor;
            self.cardLayer.borderWidth = 0.5;
            self.cardLayer.borderColor = [NSColor colorWithWhite:1.0 alpha:0.22].CGColor;
        }
        self.artworkContainer.borderColor = [NSColor colorWithWhite:1.0 alpha:0.18].CGColor;
        self.artworkContainer.backgroundColor = [NSColor colorWithWhite:1.0 alpha:0.06].CGColor;
        self.progressTrackLayer.backgroundColor = [NSColor colorWithWhite:1.0 alpha:0.18].CGColor;
        self.progressFillLayer.backgroundColor = [NSColor colorWithWhite:1.0 alpha:0.86].CGColor;
        self.timeLabelLayer.foregroundColor = [NSColor colorWithWhite:1.0 alpha:0.58].CGColor;
    } else {
        NSColor *tint = dom ?: sec;
        if (self.usesExternalLiquidGlass) {
            c0 = tint ? [tint colorWithAlphaComponent:0.06] : [NSColor colorWithWhite:0.0 alpha:0.0];
            c1 = tint ? [tint colorWithAlphaComponent:0.02] : [NSColor colorWithWhite:0.0 alpha:0.0];
            c2 = [NSColor colorWithWhite:1.0 alpha:0.0];
            self.cardLayer.backgroundColor = NSColor.clearColor.CGColor;
            self.cardLayer.borderWidth = 0.0;
            self.cardLayer.borderColor = NSColor.clearColor.CGColor;
        } else {
            c0 = tint ? [tint colorWithAlphaComponent:0.11] : [NSColor colorWithWhite:0.0 alpha:0.02];
            c1 = tint ? [tint colorWithAlphaComponent:0.04] : [NSColor colorWithWhite:0.0 alpha:0.01];
            c2 = [NSColor colorWithWhite:1.0 alpha:0.0];
            self.cardLayer.backgroundColor = [NSColor colorWithWhite:1.0 alpha:0.42].CGColor;
            self.cardLayer.borderWidth = 0.5;
            self.cardLayer.borderColor = [NSColor colorWithWhite:0.0 alpha:0.10].CGColor;
        }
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

    NSFont *titleFont = [NSFont systemFontOfSize:fontSize weight:NSFontWeightMedium];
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
    CGFloat clampedPt = round(DKClampCG(ptSize, 8.0, 14.5) * 2.0) * 0.5;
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
        CGImageRef prevCG = DKCreateSymbolCGImage(@"backward.fill", clampedPt * 0.90, NSFontWeightMedium, secondaryTint, sc);
        self.prevIconLayer.contents = (__bridge_transfer id)prevCG;
        self.prevIconLayer.contentsScale = sc;

        CGImageRef nextCG = DKCreateSymbolCGImage(@"forward.fill", clampedPt * 0.90, NSFontWeightMedium, secondaryTint, sc);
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

#pragma mark - Snapshot & Smooth Directional Track Transitions

- (nullable CGImageRef)resolvedArtworkCGImageForSnapshot:(nullable DKNowPlayingSnapshot *)snapshot {
    if (snapshot.artworkImage) {
        return DKCreateCrispArtworkCGImage(snapshot.artworkImage, 256.0);
    }
    NSString *bid = snapshot.preferredBundleIdentifier;
    if (bid.length > 0) {
        NSURL *appURL = [NSWorkspace.sharedWorkspace URLForApplicationWithBundleIdentifier:bid];
        if (appURL) {
            NSImage *appIcon = [NSWorkspace.sharedWorkspace iconForFile:appURL.path];
            if (appIcon) {
                return DKCreateCrispArtworkCGImage(appIcon, 256.0);
            }
        }
    }
    NSColor *tint = self.darkAppearance
        ? [NSColor colorWithWhite:1.0 alpha:0.72]
        : [NSColor colorWithWhite:0.15 alpha:0.65];
    return DKCreateSymbolCGImage(@"music.note", 20.0, NSFontWeightMedium, tint, MAX(2.0, self.backingScale));
}

- (void)applySnapshot:(nullable DKNowPlayingSnapshot *)snapshot
         trackChanged:(BOOL)trackChanged
            direction:(NSInteger)direction
             animated:(BOOL)animated {
    DKNowPlayingSnapshot *prev = self.snapshot;
    BOOL wasPlaying = prev.playing;
    BOOL wasFavorite = prev.favorite;
    NSString *prevTitle = prev.displayTitle ?: @"";
    NSString *prevArtist = prev.artist ?: @"";
    id prevArtContents = self.artworkLayer.contents;

    self.snapshot = [snapshot copy];
    if (!snapshot) return;

    NSString *newTitle = snapshot.displayTitle;
    NSString *newArtist = snapshot.artist ?: @"";
    BOOL playingChanged = (prev != nil && wasPlaying != snapshot.playing);
    BOOL favoriteChanged = (prev != nil && wasFavorite != snapshot.favorite);
    NSInteger dir = (direction < 0) ? -1 : 1;

    CGFloat iconPt = (self.lastIconPointSize > 1.0) ? self.lastIconPointSize : 12.0;
    [self rebuildControlSymbolsForPointSize:iconPt
                                    playing:snapshot.playing
                                   favorite:snapshot.favorite
                          animatedPlayMorph:(animated && playingChanged)
                          animatedLikeMorph:(animated && favoriteChanged && !trackChanged)];

    // Calm pause scrim (0px movement -> zero jitter)
    float targetScrim = snapshot.playing ? 0.0f : (self.darkAppearance ? 0.10f : 0.04f);
    if (animated && playingChanged) {
        CABasicAnimation *scrimAnim = [CABasicAnimation animationWithKeyPath:@"opacity"];
        scrimAnim.duration = 0.22;
        scrimAnim.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
        [self.pauseCalmScrimLayer addAnimation:scrimAnim forKey:@"pauseScrim"];
    }
    self.pauseCalmScrimLayer.opacity = targetScrim;

    BOOL artUpdated = (prev == nil || trackChanged ||
                       (snapshot.artworkData.length > 0 && ![snapshot.artworkData isEqualToData:prev.artworkData]));
    if (artUpdated) {
        [self updateAppearanceColorsAnimated:(animated && self.revealProgress > 0.25)];

        CGImageRef newArtCG = [self resolvedArtworkCGImageForSnapshot:snapshot];
        if (animated && trackChanged && prevArtContents && self.revealProgress > 0.25) {
            [CATransaction begin];
            [CATransaction setDisableActions:YES];
            self.outgoingArtworkLayer.contents = prevArtContents;
            self.outgoingArtworkLayer.opacity = 1.0f;
            self.outgoingArtworkLayer.transform = CATransform3DIdentity;
            [CATransaction commit];

            CAMediaTimingFunction *easeOut = [CAMediaTimingFunction functionWithControlPoints:0.22f :1.0f :0.36f :1.0f];

            CABasicAnimation *outSlide = [CABasicAnimation animationWithKeyPath:@"transform.translation.x"];
            outSlide.fromValue = @0.0;
            outSlide.toValue = @((double)(-dir * 10.0));
            outSlide.duration = 0.26;
            outSlide.timingFunction = easeOut;

            CABasicAnimation *outFade = [CABasicAnimation animationWithKeyPath:@"opacity"];
            outFade.fromValue = @1.0;
            outFade.toValue = @0.0;
            outFade.duration = 0.24;
            outFade.timingFunction = easeOut;

            CAAnimationGroup *outGrp = [CAAnimationGroup animation];
            outGrp.animations = @[outSlide, outFade];
            outGrp.duration = 0.26;
            self.outgoingArtworkLayer.opacity = 0.0f;
            [self.outgoingArtworkLayer addAnimation:outGrp forKey:@"trackOutArt"];

            self.artworkLayer.contents = (__bridge_transfer id)newArtCG;

            CASpringAnimation *inSlide = [CASpringAnimation animationWithKeyPath:@"transform.translation.x"];
            inSlide.mass = 1.0;
            inSlide.stiffness = 280.0;
            inSlide.damping = 30.0;
            inSlide.fromValue = @((double)(dir * 12.0));
            inSlide.toValue = @0.0;
            inSlide.duration = inSlide.settlingDuration;

            CABasicAnimation *inFade = [CABasicAnimation animationWithKeyPath:@"opacity"];
            inFade.fromValue = @0.0;
            inFade.toValue = @1.0;
            inFade.duration = 0.22;
            inFade.timingFunction = easeOut;

            [self.artworkLayer addAnimation:inSlide forKey:@"trackInSlide"];
            [self.artworkLayer addAnimation:inFade forKey:@"trackInFade"];
        } else {
            self.artworkLayer.contents = (__bridge_transfer id)newArtCG;
        }
    }

    BOOL textChanged = (![newTitle isEqualToString:prevTitle] || ![newArtist isEqualToString:prevArtist] || trackChanged);
    if (textChanged) {
        if (animated && trackChanged && prevTitle.length > 0 && self.revealProgress > 0.25) {
            [CATransaction begin];
            [CATransaction setDisableActions:YES];
            self.outgoingTitleLayer.string = self.titlePrimaryLayer.string;
            self.outgoingTitleLayer.frame = CGRectOffset(self.titlePrimaryLayer.frame, -self.marqueeOffset, 0);
            self.outgoingTitleLayer.opacity = 1.0f;
            [CATransaction commit];

            CAMediaTimingFunction *easeOut = [CAMediaTimingFunction functionWithControlPoints:0.22f :1.0f :0.36f :1.0f];

            CABasicAnimation *tOutSlide = [CABasicAnimation animationWithKeyPath:@"transform.translation.x"];
            tOutSlide.fromValue = @0.0;
            tOutSlide.toValue = @((double)(-dir * 14.0));
            tOutSlide.duration = 0.22;
            tOutSlide.timingFunction = easeOut;

            CABasicAnimation *tOutFade = [CABasicAnimation animationWithKeyPath:@"opacity"];
            tOutFade.fromValue = @1.0;
            tOutFade.toValue = @0.0;
            tOutFade.duration = 0.20;
            tOutFade.timingFunction = easeOut;

            CAAnimationGroup *tOutGrp = [CAAnimationGroup animation];
            tOutGrp.animations = @[tOutSlide, tOutFade];
            tOutGrp.duration = 0.22;
            self.outgoingTitleLayer.opacity = 0.0f;
            [self.outgoingTitleLayer addAnimation:tOutGrp forKey:@"trackOutTitle"];

            CASpringAnimation *tInSlide = [CASpringAnimation animationWithKeyPath:@"transform.translation.x"];
            tInSlide.mass = 0.95;
            tInSlide.stiffness = 280.0;
            tInSlide.damping = 30.0;
            tInSlide.fromValue = @((double)(dir * 16.0));
            tInSlide.toValue = @0.0;
            tInSlide.duration = tInSlide.settlingDuration;

            CABasicAnimation *tInFade = [CABasicAnimation animationWithKeyPath:@"opacity"];
            tInFade.fromValue = @0.0;
            tInFade.toValue = @1.0;
            tInFade.duration = 0.22;
            tInFade.timingFunction = easeOut;

            [self.titleTrackLayer addAnimation:tInSlide forKey:@"trackInTitleSlide"];
            [self.titleTrackLayer addAnimation:tInFade forKey:@"trackInTitleFade"];
        }

        self.marqueeOffset = 0.0;
        self.marqueePauseRemaining = 1.6;
        [self recomputeTitleMetrics];
    }

    self.lastFormattedSecond = -1;
    [self updateLivePlaybackProgressAndTimestamp];
}

#pragma mark - Restrained Hover & Press Button Feedback

- (void)setHoveredRegion:(DKMiniPlayerHitRegion)hoveredRegion {
    if (_hoveredRegion == hoveredRegion) return;
    _hoveredRegion = hoveredRegion;
    [self updateButtonVisualStates];
}

- (void)setPressedRegion:(DKMiniPlayerHitRegion)pressedRegion {
    if (_pressedRegion == pressedRegion) return;
    _pressedRegion = pressedRegion;
    [self updateButtonVisualStates];
}

- (void)updateButtonVisualStates {
    CALayer *bgs[4] = { self.prevBgLayer, self.playBgLayer, self.nextBgLayer, self.likeBgLayer };
    CALayer *ics[4] = { self.prevIconLayer, self.playIconLayer, self.nextIconLayer, self.likeIconLayer };
    DKMiniPlayerHitRegion regs[4] = { DKMiniPlayerHitPrevious, DKMiniPlayerHitPlayPause, DKMiniPlayerHitNext, DKMiniPlayerHitLike };

    CGFloat hoverAlpha = self.darkAppearance ? 0.12 : 0.08;
    CGFloat pressAlpha = self.darkAppearance ? 0.20 : 0.14;
    CGFloat baseWhite  = self.darkAppearance ? 1.0  : 0.0;

    for (int i = 0; i < 4; ++i) {
        BOOL isHover = (self.hoveredRegion == regs[i]);
        BOOL isPress = (self.pressedRegion == regs[i]);
        CGFloat bgAlpha = isPress ? pressAlpha : (isHover ? hoverAlpha : 0.0);
        bgs[i].backgroundColor = [NSColor colorWithWhite:baseWhite alpha:bgAlpha].CGColor;
        CGFloat sc = isPress ? 0.90 : (isHover ? 1.04 : 1.0);
        ics[i].transform = CATransform3DMakeScale(sc, sc, 1.0);
    }

    if (!CGRectIsEmpty(self.progressTrackFrameLocal)) {
        BOOL progHover = (self.hoveredRegion == DKMiniPlayerHitProgressBar || self.pressedRegion == DKMiniPlayerHitProgressBar);
        CGRect r = self.progressTrackFrameLocal;
        CGFloat h = progHover ? 3.0 : 2.0;
        r.size.height = h;
        self.progressTrackLayer.frame = r;
        self.progressTrackLayer.cornerRadius = h * 0.5;
        CGRect pf = self.progressFillLayer.frame;
        pf.size.height = h;
        self.progressFillLayer.frame = pf;
        self.progressFillLayer.cornerRadius = h * 0.5;
    }
}

#pragma mark - Reveal Progress (Staggered Depth + Width)

- (void)setRevealProgress:(CGFloat)revealProgress {
    _revealProgress = DKClampCG(revealProgress, 0.0, 1.0);
    [self applyRevealVisuals];
}

- (void)applyRevealVisuals {
    CGFloat p = self.revealProgress;
    if (p <= 0.002) {
        self.opacity = 0.0f;
        self.hidden = YES;
        return;
    }
    self.hidden = NO;
    CGFloat cardAlpha = self.closingTransition
        ? DKSmoothstep(0.05, 0.50, p)
        : DKSmoothstep(0.02, 0.36, p);
    CGFloat contentAlpha = self.closingTransition
        ? DKSmoothstep(0.30, 0.80, p)
        : DKSmoothstep(0.14, 0.58, p);

    CGFloat contentScale = 0.90 + 0.10 * p;
    CGFloat liftY = (1.0 - p) * -2.0;

    self.opacity = (float)cardAlpha;
    self.contentRootLayer.opacity = (float)contentAlpha;
    CATransform3D t = CATransform3DMakeTranslation(0.0, liftY, 0.0);
    t = CATransform3DScale(t, contentScale, contentScale, 1.0);
    self.contentRootLayer.transform = t;
}

#pragma mark - Live Scrub Bar, Timestamp & Marquee 120fps Tick

- (void)updateLivePlaybackProgressAndTimestamp {
    DKNowPlayingSnapshot *snap = self.snapshot;
    BOOL isHorizontal = (self.orientation == DKOrientationBottom);
    if (!snap || !isHorizontal) {
        self.timeLabelLayer.hidden = YES;
        self.progressTrackLayer.hidden = YES;
        return;
    }

    double elapsed = [snap interpolatedElapsedTime];
    double dur = snap.duration;
    BOOL hasTime = (dur > 0.5 || elapsed > 0.5);
    self.showsTimestamp = hasTime && !self.compactHideTimestamp;
    self.timeLabelLayer.hidden = !self.showsTimestamp;

    if (hasTime) {
        long sec = (long)floor(elapsed + 0.05);
        if (sec != self.lastFormattedSecond) {
            self.lastFormattedSecond = sec;
            self.timeLabelLayer.string = DKFormatMediaTime(elapsed);
        }
    }

    BOOL hasDuration = (dur > 0.5) && !self.compactHideProgress;
    self.progressTrackLayer.hidden = !hasDuration;
    if (hasDuration && CGRectGetWidth(self.progressTrackLayer.bounds) > 4.0) {
        CGFloat frac = (CGFloat)DKClampCG(elapsed / dur, 0.0, 1.0);
        CGFloat trackW = CGRectGetWidth(self.progressTrackLayer.bounds);
        CGFloat trackH = CGRectGetHeight(self.progressTrackLayer.bounds);
        CGFloat rawFillW = (frac > 0.002) ? MAX(trackH, trackW * frac) : 0.0;
        CGFloat fillW = round(rawFillW * 2.0) * 0.5;
        CGRect curFrame = self.progressFillLayer.frame;
        if (fabs(curFrame.size.width - fillW) >= 0.49 || fabs(curFrame.size.height - trackH) >= 0.25) {
            self.progressFillLayer.frame = CGRectMake(0, 0, fillW, trackH);
            self.progressFillLayer.cornerRadius = trackH * 0.5;
        }
    }
}

- (void)recomputeTitleMetrics {
    NSAttributedString *attr = [self attributedTitleAndArtistForSnapshot:self.snapshot];
    self.titlePrimaryLayer.string = attr;
    self.titleCloneLayer.string = attr;

    NSSize sz = [attr size];
    self.titleTextWidth = ceil(sz.width) + 2.0;
    self.marqueeNeeded = (self.marqueeAvailableWidth > 8.0 && self.titleTextWidth > self.marqueeAvailableWidth + 2.0);
    self.titleCloneLayer.hidden = !self.marqueeNeeded;
    self.marqueeMaskState = -1;

    [self updateMarqueePositionsAndMask];
}

- (void)updateMarqueePositionsAndMask {
    CGFloat availW = self.marqueeAvailableWidth;
    CGFloat h = CGRectGetHeight(self.marqueeClipLayer.bounds);
    if (availW <= 1.0 || h <= 1.0) return;

    CGFloat textH = ceil(self.lastTitleFontSize * 1.28);
    CGFloat textY = floor((h - textH) * 0.5);
    CGFloat w = MAX(availW, self.titleTextWidth);
    CGFloat gap = 26.0;

    self.titlePrimaryLayer.frame = CGRectMake(-self.marqueeOffset, textY, w, textH);
    if (self.marqueeNeeded) {
        self.titleCloneLayer.frame = CGRectMake(-self.marqueeOffset + self.titleTextWidth + gap, textY, w, textH);
        if (!CGRectEqualToRect(self.marqueeFadeMask.frame, self.marqueeClipLayer.bounds)) {
            self.marqueeFadeMask.frame = self.marqueeClipLayer.bounds;
        }

        CGFloat leftFade = (self.marqueeOffset > 1.0) ? MIN(0.08, 8.0 / MAX(1.0, availW)) : 0.0;
        CGFloat rightFade = MIN(0.14, 11.0 / MAX(1.0, availW));
        NSInteger nextMaskState = (leftFade > 0.0) ? 2 : 1;
        if (nextMaskState != self.marqueeMaskState) {
            self.marqueeMaskState = nextMaskState;
            CGColorRef clearC = [NSColor colorWithWhite:1.0 alpha:0.0].CGColor;
            CGColorRef solidC = [NSColor colorWithWhite:1.0 alpha:1.0].CGColor;
            if (nextMaskState == 2) {
                self.marqueeFadeMask.colors = @[(__bridge id)clearC, (__bridge id)solidC, (__bridge id)solidC, (__bridge id)clearC];
                self.marqueeFadeMask.locations = @[@0.0, @(leftFade), @(1.0 - rightFade), @1.0];
            } else {
                self.marqueeFadeMask.colors = @[(__bridge id)solidC, (__bridge id)solidC, (__bridge id)clearC];
                self.marqueeFadeMask.locations = @[@0.0, @(1.0 - rightFade), @1.0];
            }
        }
        if (self.marqueeClipLayer.mask != self.marqueeFadeMask) {
            self.marqueeClipLayer.mask = self.marqueeFadeMask;
        }
    } else {
        self.marqueeOffset = 0.0;
        self.marqueeMaskState = 0;
        if (self.marqueeClipLayer.mask != nil) {
            self.marqueeClipLayer.mask = nil;
        }
    }
}

- (BOOL)isActivelyScrollingMarquee {
    if (self.revealProgress < 0.85 || !self.snapshot || !self.marqueeNeeded) return NO;
    BOOL isPlaying = self.snapshot.playing;
    if (!isPlaying && self.marqueeSpeedFactor <= 0.005) return NO;
    if (isPlaying && self.marqueePauseRemaining > 0.0 && self.marqueeSpeedFactor >= 0.995) return NO;
    return YES;
}

- (BOOL)needsPeriodicVisualTick {
    if (self.revealProgress < 0.05 || !self.snapshot) return NO;
    BOOL isPlaying = self.snapshot.playing;
    if (isPlaying) {
        if (self.marqueeNeeded && self.revealProgress >= 0.85) return YES;
        if (self.snapshot.duration > 0.5 || self.snapshot.elapsedTime > 0.5) return YES;
    }
    return (self.marqueeSpeedFactor > 0.005);
}

- (BOOL)tickVisualsWithDeltaSeconds:(double)dt {
    if (self.revealProgress < 0.05 || !self.snapshot) return NO;
    if (dt <= 0.0 || dt > 1.0) dt = 1.0 / 30.0;

    BOOL isPlaying = self.snapshot.playing;
    BOOL needsMoreFrames = NO;

    double targetMarqueeSpeed = (isPlaying && self.marqueeNeeded && self.revealProgress > 0.85) ? 1.0 : 0.0;
    if (fabs(self.marqueeSpeedFactor - targetMarqueeSpeed) > 0.005) {
        self.marqueeSpeedFactor += (targetMarqueeSpeed - self.marqueeSpeedFactor) * fmin(1.0, dt * 6.0);
        if (fabs(self.marqueeSpeedFactor - targetMarqueeSpeed) <= 0.005) self.marqueeSpeedFactor = targetMarqueeSpeed;
        needsMoreFrames = YES;
    }
    if (self.marqueeNeeded && self.revealProgress >= 0.85 && (isPlaying || self.marqueeSpeedFactor > 0.005)) {
        if (self.marqueePauseRemaining > 0.0 && isPlaying) {
            self.marqueePauseRemaining -= dt;
            needsMoreFrames = YES;
        } else if (self.marqueeSpeedFactor > 0.005) {
            const CGFloat speedPtsPerSec = 24.0;
            const CGFloat gap = 26.0;
            CGFloat cycle = self.titleTextWidth + gap;
            self.marqueeOffset += (CGFloat)(speedPtsPerSec * self.marqueeSpeedFactor * dt);
            if (self.marqueeOffset >= cycle) {
                self.marqueeOffset = 0.0;
                self.marqueePauseRemaining = 1.8;
            }
            [self updateMarqueePositionsAndMask];
            needsMoreFrames = YES;
        }
    }

    if (isPlaying && (self.snapshot.duration > 0.5 || self.snapshot.elapsedTime > 0.5)) {
        [self updateLivePlaybackProgressAndTimestamp];
        needsMoreFrames = YES;
    }

    return needsMoreFrames;
}

#pragma mark - Architectural Layout & Hit Testing

- (void)layoutForCardRect:(CGRect)rect
                tileInset:(CGFloat)inset
              orientation:(DKOrientation)orientation
           darkAppearance:(BOOL)dark
                    scale:(CGFloat)scale {
    BOOL appearanceChanged = (self.darkAppearance != dark);
    self.darkAppearance = dark;
    self.backingScale = MAX(1.0, scale);
    self.orientation = orientation;
    if (appearanceChanged) {
        [self updateAppearanceColorsAnimated:NO];
        [self updateButtonVisualStates];
    }

    self.bounds = CGRectMake(0, 0, rect.size.width, rect.size.height);
    self.position = CGPointMake(CGRectGetMidX(rect), CGRectGetMidY(rect));
    self.contentsScale = self.backingScale;

    BOOL isHorizontal = (orientation == DKOrientationBottom);
    // Match DKWeatherPillLayer, DKCalendarPillLayer & DKMessagesPillLayer vertical height, corner
    // curvature, and outer inter-pill edge inset 1:1 so adjacent pills never touch or fuse.
    CGFloat pad = MAX(2.0, round(inset * 0.45));
    CGFloat edgeIn = MIN(4.5, (isHorizontal ? rect.size.width : rect.size.height) * 0.12);
    CGRect cardRect = isHorizontal
        ? CGRectMake(edgeIn, -pad * 0.10, MAX(2.0, rect.size.width - 2.0 * edgeIn), rect.size.height + pad * 0.20)
        : CGRectMake(-pad * 0.10, edgeIn, rect.size.width + pad * 0.20, MAX(2.0, rect.size.height - 2.0 * edgeIn));
    if (cardRect.size.width < 2.0 || cardRect.size.height < 2.0) {
        self.cardLayer.frame = CGRectZero;
        self.cardFrameInSuperlayer = CGRectZero;
        self.cardCornerRadius = 0.0;
        return;
    }

    self.cardLayer.frame = cardRect;
    self.cardLayer.contentsScale = self.backingScale;
    CGFloat minDim = MIN(cardRect.size.width, cardRect.size.height);
    CGFloat cardRadius = round(MIN(minDim * 0.5, DKClampCG(minDim * 0.28, 8.0, 18.0)));
    self.cardLayer.cornerRadius = cardRadius;
    self.cardFrameInSuperlayer = CGRectOffset(cardRect, rect.origin.x, rect.origin.y);
    self.cardCornerRadius = cardRadius;

    CGRect cardLocal = CGRectMake(0, 0, cardRect.size.width, cardRect.size.height);
    self.ambientTintLayer.frame = cardLocal;
    self.pauseCalmScrimLayer.frame = cardLocal;

    // Anchor contentRootLayer during spring reveal so opening/closing never squishes artwork or text,
    // while settled cards match cardRect 1:1 so compressed widths never clip timestamp or heart icon.
    CGFloat minRevealW = (self.revealProgress < 0.98) ? round(cardRect.size.height * 3.15) : 0.0;
    CGFloat minRevealH = (self.revealProgress < 0.98) ? round(cardRect.size.width * 2.25) : 0.0;
    CGFloat fullW = isHorizontal ? MAX(cardRect.size.width, minRevealW) : cardRect.size.width;
    CGFloat fullH = isHorizontal ? cardRect.size.height : MAX(cardRect.size.height, minRevealH);
    CGRect rootRect = CGRectMake(floor((cardRect.size.width - fullW) * 0.5),
                                 floor((cardRect.size.height - fullH) * 0.5),
                                 fullW, fullH);
    self.contentRootLayer.bounds = CGRectMake(0, 0, fullW, fullH);
    self.contentRootLayer.position = CGPointMake(CGRectGetMidX(rootRect), CGRectGetMidY(rootRect));

    CGFloat rootOriginX = cardRect.origin.x + rootRect.origin.x;
    CGFloat rootOriginY = cardRect.origin.y + rootRect.origin.y;

    if (isHorizontal) {
        // 1. Concentric inset continuous-squircle album cover strictly bounded inside fullH (zero top clip!)
        CGFloat artInset = round(DKClampCG(fullH * 0.10, 3.0, 6.5));
        CGFloat artSize = MAX(10.0, floor(fullH - 2.0 * artInset));
        CGRect artFrame = CGRectMake(artInset, floor((fullH - artSize) * 0.5), artSize, artSize);
        self.artworkContainer.frame = artFrame;
        self.artworkContainer.cornerRadius = MAX(4.0, MIN(artSize * 0.28, cardRadius - artInset));
        self.artworkContainer.contentsScale = self.backingScale;
        self.artworkLayer.frame = self.artworkContainer.bounds;
        self.artworkLayer.contentsScale = self.backingScale;
        self.outgoingArtworkLayer.frame = self.artworkContainer.bounds;
        self.outgoingArtworkLayer.contentsScale = self.backingScale;

        CGFloat contentX = CGRectGetMaxX(artFrame) + round(DKClampCG(fullH * 0.15, 5.0, 10.0));
        CGFloat rightPad = round(DKClampCG(fullH * 0.17, 5.0, 11.0));
        CGFloat contentRight = MAX(contentX + 8.0, fullW - rightPad);
        CGFloat availW = contentRight - contentX;

        if (fullH >= 42.0) {
            // Standard 2-row architectural layout (Title + Timestamp top, Controls middle, Scrub bar bottom)
            self.compactHideProgress = NO;
            CGFloat titleFontSz = round(DKClampCG(fullH * 0.245, 9.5, 12.5) * 2.0) * 0.5;
            CGFloat timeFontSz = round(DKClampCG(fullH * 0.205, 8.5, 10.5) * 2.0) * 0.5;
            CGFloat titleBandH = ceil(titleFontSz * 1.28);
            CGFloat topY = fullH - artInset - titleBandH + 1.0;

            NSFont *timeFont = [NSFont monospacedDigitSystemFontOfSize:timeFontSz weight:NSFontWeightRegular];
            self.timeLabelLayer.font = (__bridge CFTypeRef)timeFont;
            self.timeLabelLayer.fontSize = timeFontSz;
            self.timeLabelLayer.contentsScale = self.backingScale;
            CGFloat timeW = round(timeFontSz * 3.15);
            BOOL canFitTime = (availW >= timeW + 38.0);
            self.compactHideTimestamp = !canFitTime;
            CGFloat usedTimeW = (canFitTime && (self.snapshot.duration > 0.5 || self.snapshot.elapsedTime > 0.5)) ? timeW : 0.0;
            CGFloat timeH = ceil(timeFontSz * 1.25);
            self.timeLabelLayer.frame = CGRectMake(contentRight - usedTimeW,
                                                   topY + floor((titleBandH - timeH) * 0.5),
                                                   usedTimeW, timeH);

            CGFloat titleGap = (usedTimeW > 0.0) ? 9.0 : 0.0;
            CGFloat titleW = MAX(12.0, availW - (usedTimeW + titleGap));
            self.marqueeClipLayer.hidden = NO;
            self.marqueeClipLayer.frame = CGRectMake(contentX, topY, titleW, titleBandH);
            self.titleTrackLayer.frame = self.marqueeClipLayer.bounds;
            self.titlePrimaryLayer.contentsScale = self.backingScale;
            self.titleCloneLayer.contentsScale = self.backingScale;
            self.outgoingTitleLayer.contentsScale = self.backingScale;

            BOOL metricsDirty = (fabs(self.marqueeAvailableWidth - titleW) > 0.5 ||
                                 fabs(self.lastTitleFontSize - titleFontSz) > 0.1 ||
                                 fabs(self.lastCardHeight - fullH) > 0.5);
            self.marqueeAvailableWidth = titleW;
            self.lastTitleFontSize = titleFontSz;
            self.lastCardHeight = fullH;
            if (metricsDirty) {
                [self recomputeTitleMetrics];
            }

            CGFloat progH = (self.hoveredRegion == DKMiniPlayerHitProgressBar || self.pressedRegion == DKMiniPlayerHitProgressBar) ? 3.0 : 2.0;
            CGFloat progY = artInset;
            CGRect progFrame = CGRectMake(contentX, progY, MAX(12.0, availW), progH);
            self.progressTrackFrameLocal = progFrame;
            self.progressTrackLayer.frame = progFrame;
            self.progressTrackLayer.cornerRadius = progH * 0.5;
            self.progressTrackLayer.contentsScale = self.backingScale;

            // Strictly bound controls between scrub bar and topY so buttons NEVER overlap the title!
            CGFloat controlsBottom = progY + progH + 2.0;
            CGFloat controlsAvailH = MAX(10.0, topY - controlsBottom);
            CGFloat btnSize = floor(MIN(controlsAvailH, DKClampCG(fullH * 0.42, 13.0, 23.0)));
            CGFloat maxGap = (availW > 3.0 * btnSize) ? floor((availW - 3.0 * btnSize) * 0.5) : 1.0;
            CGFloat btnGap = round(DKClampCG(MIN(maxGap, fullH * 0.12), 1.5, 7.0));
            CGFloat btnY = controlsBottom + floor((controlsAvailH - btnSize) * 0.5);

            CGFloat bx0 = contentX - 2.0;
            CGFloat bx1 = bx0 + btnSize + btnGap;
            CGFloat bx2 = bx1 + btnSize + btnGap;
            CGRect fPrev = CGRectMake(bx0, btnY, btnSize, btnSize);
            CGRect fPlay = CGRectMake(bx1, btnY, btnSize, btnSize);
            CGRect fNext = CGRectMake(bx2, btnY, btnSize, btnSize);
            self.prevBgLayer.hidden = NO;
            self.playBgLayer.hidden = NO;
            self.nextBgLayer.hidden = NO;
            [self placeButtonBg:self.prevBgLayer icon:self.prevIconLayer inRect:fPrev];
            [self placeButtonBg:self.playBgLayer icon:self.playIconLayer inRect:fPlay];
            [self placeButtonBg:self.nextBgLayer icon:self.nextIconLayer inRect:fNext];

            CGFloat likeX = contentRight - btnSize + 2.0;
            CGRect fLike = CGRectMake(likeX, btnY, btnSize, btnSize);
            self.likeBgLayer.hidden = (likeX < CGRectGetMaxX(fNext) + 3.0);
            [self placeButtonBg:self.likeBgLayer icon:self.likeIconLayer inRect:fLike];

            CGFloat symPt = DKClampCG(btnSize * 0.58, 9.0, 13.5);
            [self rebuildControlSymbolsForPointSize:symPt
                                            playing:self.snapshot.playing
                                           favorite:self.snapshot.favorite
                                  animatedPlayMorph:NO
                                  animatedLikeMorph:NO];
            [self updateLivePlaybackProgressAndTimestamp];

            self.artworkHitRect = CGRectOffset(artFrame, rootOriginX, rootOriginY);
            self.prevHitRect = CGRectOffset(fPrev, rootOriginX, rootOriginY);
            self.playHitRect = CGRectOffset(fPlay, rootOriginX, rootOriginY);
            self.nextHitRect = CGRectOffset(fNext, rootOriginX, rootOriginY);
            self.likeHitRect = self.likeBgLayer.hidden ? CGRectZero : CGRectOffset(fLike, rootOriginX, rootOriginY);
            self.progressTrackHitRect = CGRectOffset(CGRectMake(progFrame.origin.x, 0.0, progFrame.size.width, progY + 7.0), rootOriginX, rootOriginY);
        } else {
            // Compact single-row adaptation (fullH < 42pt): Artwork | Title | Compact Controls (zero vertical collision!)
            self.compactHideTimestamp = YES;
            self.compactHideProgress = (fullH < 28.0);
            self.likeBgLayer.hidden = YES;
            self.likeHitRect = CGRectZero;

            CGFloat progH = 1.5;
            CGFloat progY = 1.5;
            CGFloat rowBottom = self.compactHideProgress ? 2.0 : (progY + progH + 1.5);
            CGFloat rowH = MAX(10.0, fullH - rowBottom - 2.0);
            CGFloat btnSize = floor(DKClampCG(rowH - 1.0, 12.0, 18.0));
            CGFloat btnGap = 1.5;
            CGFloat btnY = rowBottom + floor((rowH - btnSize) * 0.5);

            // Fit 3 buttons (prev/play/next), or 2 (play/next), or 1 (play) depending on width,
            // leaving room for a crisp centered single-line title on the left of the controls.
            BOOL showPrev = (availW >= 3.0 * btnSize + 2.0 * btnGap + 26.0);
            BOOL showNext = (availW >= 2.0 * btnSize + btnGap + 18.0);
            NSInteger btnCount = showPrev ? 3 : (showNext ? 2 : 1);
            CGFloat controlsW = btnCount * btnSize + MAX(0, btnCount - 1) * btnGap;
            CGFloat controlsStartX = contentRight - controlsW;

            CGRect fPrev = CGRectZero, fPlay = CGRectZero, fNext = CGRectZero;
            CGFloat cx = controlsStartX;
            if (showPrev) {
                fPrev = CGRectMake(cx, btnY, btnSize, btnSize);
                cx += btnSize + btnGap;
            }
            fPlay = CGRectMake(cx, btnY, btnSize, btnSize);
            cx += btnSize + btnGap;
            if (showNext) {
                fNext = CGRectMake(cx, btnY, btnSize, btnSize);
            }
            self.prevBgLayer.hidden = !showPrev;
            self.playBgLayer.hidden = NO;
            self.nextBgLayer.hidden = !showNext;
            if (showPrev) [self placeButtonBg:self.prevBgLayer icon:self.prevIconLayer inRect:fPrev];
            [self placeButtonBg:self.playBgLayer icon:self.playIconLayer inRect:fPlay];
            if (showNext) [self placeButtonBg:self.nextBgLayer icon:self.nextIconLayer inRect:fNext];

            CGFloat titleFontSz = round(DKClampCG(rowH * 0.44, 9.0, 11.0) * 2.0) * 0.5;
            CGFloat titleBandH = MIN(rowH, ceil(titleFontSz * 1.28));
            CGFloat titleW = controlsStartX - contentX - 4.0;
            if (titleW >= 14.0) {
                self.marqueeClipLayer.hidden = NO;
                self.marqueeClipLayer.frame = CGRectMake(contentX, rowBottom + floor((rowH - titleBandH) * 0.5), titleW, titleBandH);
                self.titleTrackLayer.frame = self.marqueeClipLayer.bounds;
                self.titlePrimaryLayer.contentsScale = self.backingScale;
                self.titleCloneLayer.contentsScale = self.backingScale;
                self.outgoingTitleLayer.contentsScale = self.backingScale;

                BOOL metricsDirty = (fabs(self.marqueeAvailableWidth - titleW) > 0.5 ||
                                     fabs(self.lastTitleFontSize - titleFontSz) > 0.1 ||
                                     fabs(self.lastCardHeight - fullH) > 0.5);
                self.marqueeAvailableWidth = titleW;
                self.lastTitleFontSize = titleFontSz;
                self.lastCardHeight = fullH;
                if (metricsDirty) {
                    [self recomputeTitleMetrics];
                }
            } else {
                self.marqueeClipLayer.hidden = YES;
                self.marqueeAvailableWidth = 0.0;
                self.marqueeNeeded = NO;
            }

            if (!self.compactHideProgress) {
                CGRect progFrame = CGRectMake(contentX, progY, MAX(10.0, availW), progH);
                self.progressTrackFrameLocal = progFrame;
                self.progressTrackLayer.frame = progFrame;
                self.progressTrackLayer.cornerRadius = progH * 0.5;
                self.progressTrackLayer.contentsScale = self.backingScale;
                self.progressTrackHitRect = CGRectOffset(CGRectMake(progFrame.origin.x, 0.0, progFrame.size.width, progY + 5.0), rootOriginX, rootOriginY);
            } else {
                self.progressTrackFrameLocal = CGRectZero;
                self.progressTrackHitRect = CGRectZero;
            }

            CGFloat symPt = DKClampCG(btnSize * 0.56, 8.5, 11.5);
            [self rebuildControlSymbolsForPointSize:symPt
                                            playing:self.snapshot.playing
                                           favorite:self.snapshot.favorite
                                  animatedPlayMorph:NO
                                  animatedLikeMorph:NO];
            [self updateLivePlaybackProgressAndTimestamp];

            self.artworkHitRect = CGRectOffset(artFrame, rootOriginX, rootOriginY);
            self.prevHitRect = showPrev ? CGRectOffset(fPrev, rootOriginX, rootOriginY) : CGRectZero;
            self.playHitRect = CGRectOffset(fPlay, rootOriginX, rootOriginY);
            self.nextHitRect = showNext ? CGRectOffset(fNext, rootOriginX, rootOriginY) : CGRectZero;
        }
    } else {
        // Compact vertical adaptation for Left / Right Dock: concentric inset top artwork + controls below
        self.compactHideTimestamp = YES;
        self.compactHideProgress = YES;
        self.prevBgLayer.hidden = NO;
        self.playBgLayer.hidden = NO;
        self.nextBgLayer.hidden = NO;
        CGFloat artInset = round(DKClampCG(fullW * 0.09, 2.5, 4.5));
        CGFloat artSize = MAX(12.0, floor(fullW - 2.0 * artInset));
        CGRect artFrame = CGRectMake(artInset, fullH - artInset - artSize, artSize, artSize);
        self.artworkContainer.frame = artFrame;
        self.artworkContainer.cornerRadius = MAX(4.0, MIN(artSize * 0.28, cardRadius - artInset));
        self.artworkContainer.contentsScale = self.backingScale;
        self.artworkLayer.frame = self.artworkContainer.bounds;
        self.artworkLayer.contentsScale = self.backingScale;
        self.outgoingArtworkLayer.frame = self.artworkContainer.bounds;
        self.outgoingArtworkLayer.contentsScale = self.backingScale;

        self.marqueeClipLayer.frame = CGRectZero;
        self.marqueeClipLayer.hidden = YES;
        self.marqueeNeeded = NO;
        self.timeLabelLayer.hidden = YES;
        self.likeBgLayer.hidden = YES;
        self.likeHitRect = CGRectZero;
        self.progressTrackLayer.hidden = YES;
        self.progressTrackHitRect = CGRectZero;

        CGFloat availH = MAX(18.0, CGRectGetMinY(artFrame) - 4.0);
        CGFloat btnSize = floor(DKClampCG(MIN(fullW * 0.44, availH * 0.46), 12.0, 22.0));
        CGFloat playY = CGRectGetMinY(artFrame) - btnSize - 2.5;
        CGFloat navY = MAX(2.5, playY - btnSize - 2.0);
        CGRect fPlay = CGRectMake(floor((fullW - btnSize) * 0.5), playY, btnSize, btnSize);
        CGRect fPrev = CGRectMake(2.5, navY, btnSize, btnSize);
        CGRect fNext = CGRectMake(fullW - 2.5 - btnSize, navY, btnSize, btnSize);

        [self placeButtonBg:self.prevBgLayer icon:self.prevIconLayer inRect:fPrev];
        [self placeButtonBg:self.playBgLayer icon:self.playIconLayer inRect:fPlay];
        [self placeButtonBg:self.nextBgLayer icon:self.nextIconLayer inRect:fNext];

        CGFloat symPt = DKClampCG(btnSize * 0.56, 8.5, 13.0);
        [self rebuildControlSymbolsForPointSize:symPt
                                        playing:self.snapshot.playing
                                       favorite:self.snapshot.favorite
                              animatedPlayMorph:NO
                              animatedLikeMorph:NO];

        self.artworkHitRect = CGRectOffset(artFrame, rootOriginX, rootOriginY);
        self.prevHitRect = CGRectOffset(fPrev, rootOriginX, rootOriginY);
        self.playHitRect = CGRectOffset(fPlay, rootOriginX, rootOriginY);
        self.nextHitRect = CGRectOffset(fNext, rootOriginX, rootOriginY);
    }

    [self applyRevealVisuals];
}

- (void)placeButtonBg:(CALayer *)bg icon:(CALayer *)icon inRect:(CGRect)r {
    bg.frame = r;
    bg.cornerRadius = MIN(r.size.width, r.size.height) * 0.5;
    bg.contentsScale = self.backingScale;
    CGFloat iconInset = round(MIN(r.size.width, r.size.height) * 0.20);
    CGRect ir = CGRectInset(CGRectMake(0, 0, r.size.width, r.size.height), iconInset, iconInset);
    icon.bounds = CGRectMake(0, 0, ir.size.width, ir.size.height);
    icon.position = CGPointMake(r.size.width * 0.5, r.size.height * 0.5);
}

- (DKMiniPlayerHitRegion)hitRegionAtLocalPoint:(CGPoint)pt {
    if (self.revealProgress < 0.35) return DKMiniPlayerHitNone;
    if (self.snapshot.duration > 0.5 && !CGRectIsEmpty(self.progressTrackHitRect) &&
        CGRectContainsPoint(self.progressTrackHitRect, pt)) {
        return DKMiniPlayerHitProgressBar;
    }
    if (CGRectContainsPoint(CGRectInset(self.prevHitRect, -2.5, -3.5), pt)) return DKMiniPlayerHitPrevious;
    if (CGRectContainsPoint(CGRectInset(self.playHitRect, -2.5, -3.5), pt)) return DKMiniPlayerHitPlayPause;
    if (CGRectContainsPoint(CGRectInset(self.nextHitRect, -2.5, -3.5), pt)) return DKMiniPlayerHitNext;
    if (!CGRectIsEmpty(self.likeHitRect) && CGRectContainsPoint(CGRectInset(self.likeHitRect, -4.0, -4.0), pt)) return DKMiniPlayerHitLike;
    if (CGRectContainsPoint(self.bounds, pt)) return DKMiniPlayerHitArtwork;
    return DKMiniPlayerHitNone;
}

- (double)progressFractionAtLocalPoint:(CGPoint)pt {
    CGFloat w = CGRectGetWidth(self.progressTrackHitRect);
    if (w <= 1.0) return 0.0;
    return (double)DKClampCG((pt.x - CGRectGetMinX(self.progressTrackHitRect)) / w, 0.0, 1.0);
}

@end
