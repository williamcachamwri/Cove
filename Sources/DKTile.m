#import "DKTile.h"
#import "DKGeometry.h"
#import "DKTrashMonitor.h"
#import <CoreText/CoreText.h>
#import <QuickLookThumbnailing/QuickLookThumbnailing.h>
#import <math.h>

#pragma mark - DKIndicatorLayer

@implementation DKIndicatorLayer

- (instancetype)init {
    self = [super init];
    if (self) {
        self.masksToBounds = YES;
        self.actions = @{
            @"bounds": NSNull.null,
            @"position": NSNull.null,
            @"cornerRadius": NSNull.null,
            @"backgroundColor": NSNull.null,
        };
    }
    return self;
}

- (void)updateIndicatorForTileSize:(float)tileSize darkAppearance:(BOOL)dark activeFrontmost:(BOOL)activeFrontmost {
    // Exact 0x10000ab48 threshold at 33.0f
    self.tier = DKIndicatorTierForSize(tileSize);
    CGFloat dot = (self.tier == DKIndicatorTierNormal) ? 4.0 : 3.0;
    self.bounds = CGRectMake(0, 0, dot, dot);
    self.cornerRadius = dot * 0.5;
    if (dark) {
        self.backgroundColor = [NSColor colorWithWhite:1.0 alpha:(activeFrontmost ? 0.96 : 0.48)].CGColor;
    } else {
        self.backgroundColor = [NSColor colorWithWhite:0.08 alpha:(activeFrontmost ? 0.88 : 0.44)].CGColor;
    }
}

@end

#pragma mark - DKProgressLayer

@interface DKProgressLayer ()
@property (nonatomic, strong) CALayer *trackLayer;
@property (nonatomic, strong) CALayer *fillLayer;
@end

@implementation DKProgressLayer

- (instancetype)init {
    self = [super init];
    if (self) {
        _progress = -2.0f;
        self.masksToBounds = NO;
        _trackLayer = [CALayer layer];
        _trackLayer.masksToBounds = YES;
        _trackLayer.borderWidth = 0.75;
        _trackLayer.actions = @{ @"bounds": NSNull.null, @"position": NSNull.null, @"frame": NSNull.null, @"cornerRadius": NSNull.null };
        [self addSublayer:_trackLayer];

        _fillLayer = [CALayer layer];
        _fillLayer.actions = @{ @"bounds": NSNull.null, @"position": NSNull.null, @"frame": NSNull.null, @"opacity": NSNull.null };
        [_trackLayer addSublayer:_fillLayer];

        [self updateAppearanceDark:NO];
    }
    return self;
}

- (void)setProgress:(float)progress {
    _progress = progress;
    self.hidden = (progress < 0.0f && progress != -2.0f) || progress < -1.5f;
    [self setNeedsLayout];
}

- (void)updateAppearanceDark:(BOOL)dark {
    if (dark) {
        self.trackLayer.backgroundColor = [NSColor colorWithWhite:0.10 alpha:0.72].CGColor;
        self.trackLayer.borderColor = [NSColor colorWithWhite:1.0 alpha:0.25].CGColor;
        self.fillLayer.backgroundColor = [NSColor colorWithWhite:0.96 alpha:0.95].CGColor;
    } else {
        self.trackLayer.backgroundColor = [NSColor colorWithWhite:0.0 alpha:0.26].CGColor;
        self.trackLayer.borderColor = [NSColor colorWithWhite:1.0 alpha:0.45].CGColor;
        self.fillLayer.backgroundColor = [NSColor colorWithWhite:1.0 alpha:0.95].CGColor;
    }
}

- (void)layoutSublayers {
    [super layoutSublayers];
    // Exact 0x100048c7c layout
    CGRect b = self.bounds;
    if (b.size.width <= 0 || b.size.height <= 0) return;

    self.trackLayer.frame = b;
    self.trackLayer.cornerRadius = b.size.height * 0.5;

    bool visible = false;
    float fillW = DKProgressFillWidth(self.progress, (float)b.size.width, (float)b.size.height, &visible);
    if (!visible) {
        self.fillLayer.opacity = 0.0f;
        return;
    }
    self.fillLayer.opacity = 1.0f;
    CGFloat x = self.isRTL ? (b.size.width - fillW) : 0.0;
    self.fillLayer.frame = CGRectMake(x, 0, fillW, b.size.height);
    self.fillLayer.cornerRadius = b.size.height * 0.5;
}

@end

#pragma mark - DKStatusLabelLayer

@interface DKStatusLabelLayer ()
@property (nonatomic, strong) CATextLayer *textLayer;
@end

@implementation DKStatusLabelLayer

- (instancetype)init {
    self = [super init];
    if (self) {
        self.hidden = YES;
        self.backgroundColor = [NSColor colorWithSRGBRed:1.0 green:0.23 blue:0.19 alpha:1.0].CGColor;
        self.shadowColor = [NSColor colorWithWhite:0.0 alpha:0.35].CGColor;
        self.shadowOffset = CGSizeMake(0, -1.0);
        self.shadowRadius = 2.0;
        self.shadowOpacity = 1.0;
        self.actions = @{ @"bounds": NSNull.null, @"position": NSNull.null, @"frame": NSNull.null };

        _textLayer = [CATextLayer layer];
        _textLayer.alignmentMode = kCAAlignmentCenter;
        _textLayer.foregroundColor = NSColor.whiteColor.CGColor;
        _textLayer.truncationMode = kCATruncationEnd;
        _textLayer.actions = @{ @"bounds": NSNull.null, @"position": NSNull.null, @"frame": NSNull.null };
        [self addSublayer:_textLayer];
    }
    return self;
}

- (void)setText:(nullable NSString *)text {
    _text = [text copy];
    self.hidden = (text.length == 0);
    self.textLayer.string = text ?: @"";
}

- (void)layoutForTileSize:(CGFloat)tileSize scale:(CGFloat)scale {
    if (self.hidden || self.text.length == 0) return;
    CGFloat h = MAX(14.0, round(tileSize * 0.30));
    CGFloat fontSize = MAX(9.5, round(h * 0.64));
    NSFont *font = [NSFont systemFontOfSize:fontSize weight:NSFontWeightMedium];
    NSSize textSz = [self.text sizeWithAttributes:@{ NSFontAttributeName: font }];
    CGFloat w = MAX(h, ceil(textSz.width) + h * 0.55);

    self.contentsScale = scale;
    self.textLayer.contentsScale = scale;
    self.textLayer.font = (__bridge CFTypeRef)font;
    self.textLayer.fontSize = fontSize;
    self.bounds = CGRectMake(0, 0, w, h);
    self.cornerRadius = h * 0.5;
    CGFloat ty = floor((h - textSz.height) * 0.5);
    self.textLayer.frame = CGRectMake(0, ty, w, ceil(textSz.height));
}

@end

#pragma mark - DKTileLayer

@implementation DKTileLayer

- (instancetype)init {
    self = [super init];
    if (self) {
        self.masksToBounds = NO;
        self.actions = @{
            @"bounds": NSNull.null,
            @"position": NSNull.null,
            @"frame": NSNull.null,
            @"opacity": NSNull.null,
            @"sublayerTransform": NSNull.null,
        };

        _contentLayer = [CALayer layer];
        _contentLayer.masksToBounds = NO;
        _contentLayer.actions = @{
            @"bounds": NSNull.null,
            @"position": NSNull.null,
            @"frame": NSNull.null,
            @"opacity": NSNull.null,
            @"sublayerTransform": NSNull.null,
        };
        [self addSublayer:_contentLayer];

        _imageLayer = [CALayer layer];
        _imageLayer.contentsGravity = kCAGravityResizeAspect;
        _imageLayer.minificationFilter = kCAFilterTrilinear;
        _imageLayer.magnificationFilter = kCAFilterLinear;
        _imageLayer.contentsScale = 2.0;
        _imageLayer.actions = @{
            @"bounds": NSNull.null,
            @"position": NSNull.null,
            @"frame": NSNull.null,
            @"contents": NSNull.null,
            @"opacity": NSNull.null,
        };
        [_contentLayer addSublayer:_imageLayer];

        _indicatorLayer = [[DKIndicatorLayer alloc] init];
        _indicatorLayer.hidden = YES;
        [self addSublayer:_indicatorLayer];

        _progressLayer = [[DKProgressLayer alloc] init];
        _progressLayer.hidden = YES;
        [_contentLayer addSublayer:_progressLayer];

        _statusLabelLayer = [[DKStatusLabelLayer alloc] init];
        [_contentLayer addSublayer:_statusLabelLayer];

        _separatorLineLayer = [CALayer layer];
        _separatorLineLayer.hidden = YES;
        _separatorLineLayer.actions = @{
            @"bounds": NSNull.null,
            @"position": NSNull.null,
            @"frame": NSNull.null,
            @"backgroundColor": NSNull.null,
        };
        [self addSublayer:_separatorLineLayer];
    }
    return self;
}

- (void)setIconImage:(nullable NSImage *)image {
    if (!image) {
        self.imageLayer.contents = nil;
        return;
    }
    // Request crisp 256pt @2x (512x512 px) representation instead of NULL (which defaults to blurry 32x32!)
    NSRect proposed = NSMakeRect(0, 0, 256, 256);
    NSAffineTransform *scale2x = [NSAffineTransform transform];
    [scale2x scaleBy:2.0];
    CGImageRef cg = [image CGImageForProposedRect:&proposed
                                          context:nil
                                            hints:@{ NSImageHintCTM: scale2x }];
    if (!cg) {
        cg = [image CGImageForProposedRect:&proposed context:nil hints:nil];
    }
    if (cg) {
        self.imageLayer.contents = (__bridge id)cg;
    } else {
        self.imageLayer.contents = image;
    }
}

- (void)setPressScale:(CGFloat)scale liftFraction:(CGFloat)liftFraction orientation:(DKOrientation)orientation {
    // Exact 0x10007faf0: CATransform3DConcat(Scale(s, s, 1), Translation(tx, ty, 0))
    if (fabs(scale - 1.0) < 1e-4 && fabs(liftFraction) < 1e-4) {
        self.contentLayer.sublayerTransform = CATransform3DIdentity;
        return;
    }
    CGRect b = self.bounds;
    CGFloat tx = 0.0, ty = 0.0;
    if (orientation == DKOrientationBottom) {
        ty = liftFraction * b.size.height;
    } else if (orientation == DKOrientationLeft) {
        tx = liftFraction * b.size.width;
    } else {
        tx = -liftFraction * b.size.width;
    }
    CATransform3D sc = CATransform3DMakeScale(scale, scale, 1.0);
    CATransform3D tr = CATransform3DMakeTranslation(tx, ty, 0.0);
    self.contentLayer.sublayerTransform = CATransform3DConcat(sc, tr);
}

- (void)setPressedDimmed:(BOOL)pressed animated:(BOOL)animated {
    _pressed = pressed;
    float targetOpacity = pressed ? 0.72f : (self.dimmedForHiddenApp ? 0.52f : 1.0f);
    if (animated && !NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) {
        CABasicAnimation *anim = [CABasicAnimation animationWithKeyPath:@"opacity"];
        anim.fromValue = @(self.imageLayer.presentationLayer ? self.imageLayer.presentationLayer.opacity : self.imageLayer.opacity);
        anim.toValue = @(targetOpacity);
        anim.duration = pressed ? 0.04 : 0.085;
        self.imageLayer.opacity = targetOpacity;
        [self.imageLayer addAnimation:anim forKey:@"dkPressDim"];
    } else {
        [self.imageLayer removeAnimationForKey:@"dkPressDim"];
        self.imageLayer.opacity = targetOpacity;
    }
}

- (void)setDimmedForHiddenApp:(BOOL)dimmedForHiddenApp {
    if (_dimmedForHiddenApp == dimmedForHiddenApp) return;
    _dimmedForHiddenApp = dimmedForHiddenApp;
    if (!self.pressed) {
        self.imageLayer.opacity = dimmedForHiddenApp ? 0.52f : 1.0f;
    }
}

- (void)layoutForTileRect:(CGRect)rect
                tileInset:(CGFloat)inset
             baseTileSize:(float)baseTileSize
              orientation:(DKOrientation)orientation
           darkAppearance:(BOOL)dark
                    scale:(CGFloat)scale {
    self.orientation = orientation;
    self.contentsScale = scale;
    self.frame = rect;

    if (self.isSeparator) {
        self.contentLayer.hidden = YES;
        self.indicatorLayer.hidden = YES;
        self.separatorLineLayer.hidden = NO;
        self.separatorLineLayer.contentsScale = scale;
        self.separatorLineLayer.backgroundColor = dark
            ? [NSColor colorWithWhite:1.0 alpha:0.24].CGColor
            : [NSColor colorWithWhite:0.0 alpha:0.20].CGColor;

        CGFloat thickness = 1.0;
        if (orientation == DKOrientationBottom) {
            CGFloat lineH = MAX(14.0, rect.size.height * 0.74);
            CGFloat x = round((rect.size.width - thickness) * 0.5);
            CGFloat y = round((rect.size.height - lineH) * 0.5);
            self.separatorLineLayer.frame = CGRectMake(x, y, thickness, lineH);
        } else {
            CGFloat lineW = MAX(14.0, rect.size.width * 0.74);
            CGFloat x = round((rect.size.width - lineW) * 0.5);
            CGFloat y = round((rect.size.height - thickness) * 0.5);
            self.separatorLineLayer.frame = CGRectMake(x, y, lineW, thickness);
        }
        self.separatorLineLayer.cornerRadius = 0.5;
        return;
    }

    self.separatorLineLayer.hidden = YES;
    if (self.isSpacer) {
        self.contentLayer.hidden = YES;
        self.indicatorLayer.hidden = YES;
        return;
    }

    self.contentLayer.hidden = NO;
    CGRect localBounds = CGRectMake(0, 0, rect.size.width, rect.size.height);
    self.contentLayer.frame = localBounds;

    CGFloat iconInset = MIN(inset, MIN(rect.size.width, rect.size.height) * 0.15);
    CGRect iconRect = CGRectInset(localBounds, iconInset, iconInset);
    self.imageLayer.contentsScale = scale;
    self.imageLayer.frame = iconRect;

    // Running process indicator dot centered neatly inside the floor's bottom/side margin
    // (distanceBottom is 7pt for <=47pt tiles, 10pt for >47pt tiles; keep dot well clear of the glass border)
    self.indicatorLayer.hidden = !self.showsIndicator;
    if (self.showsIndicator) {
        [self.indicatorLayer updateIndicatorForTileSize:baseTileSize darkAppearance:dark activeFrontmost:self.activeFrontmost];
        self.indicatorLayer.contentsScale = scale;
        CGFloat dotOffset = (baseTileSize > 127.0f) ? 4.0 : ((baseTileSize > 47.0f) ? 3.5 : 2.0);
        if (orientation == DKOrientationBottom) {
            self.indicatorLayer.position = CGPointMake(rect.size.width * 0.5, -dotOffset);
        } else if (orientation == DKOrientationLeft) {
            self.indicatorLayer.position = CGPointMake(-dotOffset, rect.size.height * 0.5);
        } else {
            self.indicatorLayer.position = CGPointMake(rect.size.width + dotOffset, rect.size.height * 0.5);
        }
    }

    // Progress bar capsule at lower edge of icon
    if (!self.progressLayer.hidden) {
        [self.progressLayer updateAppearanceDark:dark];
        CGFloat pw = MAX(16.0, iconRect.size.width * 0.76);
        CGFloat ph = MAX(4.0, round(iconRect.size.height * 0.11));
        CGFloat px = iconRect.origin.x + (iconRect.size.width - pw) * 0.5;
        CGFloat py = iconRect.origin.y + iconRect.size.height * 0.08;
        self.progressLayer.frame = CGRectMake(px, py, pw, ph);
        [self.progressLayer setNeedsLayout];
    }

    // Status label badge at top-right corner of icon
    if (!self.statusLabelLayer.hidden) {
        [self.statusLabelLayer layoutForTileSize:iconRect.size.width scale:scale];
        CGSize bs = self.statusLabelLayer.bounds.size;
        self.statusLabelLayer.position = CGPointMake(
            CGRectGetMaxX(iconRect) - bs.width * 0.36,
            CGRectGetMaxY(iconRect) - bs.height * 0.36
        );
    }
}

@end

#pragma mark - DKTile

@implementation DKTile

- (instancetype)initWithKind:(DKTileKind)kind {
    self = [super init];
    if (self) {
        _identifier = NSUUID.UUID.UUIDString;
        _kind = kind;
        _label = @"";
        _progress = -2.0f;
        _minimizeRevealOpacity = 1.0f;
        _showAs = DKStackShowAsAutomatic;
        _displayAs = DKStackDisplayAsStack;
        _sortBy = DKStackSortByDateAdded;
        _layer = [[DKTileLayer alloc] init];

        float initialScale = 1.0f;
        if (kind == DKTileKindSeparator || kind == DKTileKindRecentSeparator) {
            initialScale = DK_SEPARATOR_SCALE; // exact 0.45f
            _layer.isSeparator = YES;
        } else if (kind == DKTileKindSpacer) {
            _layer.isSpacer = YES;
        }

        DKFloatAnimInit(&_scaleAnim, initialScale, DKAnimCurveCosine);
        DKFloatAnimInit(&_blendAnim, 1.0f, DKAnimCurveCosine);
        DKFloatAnimInit(&_squeezeAnim, 1.0f, DKAnimCurveCosine);
        DKFloatAnimInit(&_positionUnitAnim, 0.0f, DKAnimCurveCosine);
        DKFloatAnimInit(&_pressScaleAnim, 1.0f, DKAnimCurveCosine);
        DKFloatRectAnimInit(&_rectAnim, (DKFloatRect){0, 0, 0, 0}, DKAnimCurveCosine);
    }
    return self;
}

+ (instancetype)tileFromRecord:(DKTileRecord *)record {
    DKTile *t = [[DKTile alloc] initWithKind:record.kind];
    t.identifier = record.identifier ?: NSUUID.UUID.UUIDString;
    t.path = record.path;
    t.bundleIdentifier = record.bundleIdentifier;
    t.label = record.label ?: @"";
    t.urlString = record.urlString;
    t.showAs = record.showAs;
    t.displayAs = record.displayAs;
    t.sortBy = record.sortBy;
    t.smallSpacer = record.smallSpacer;
    t.pinned = record.pinned;
    if (record.kind == DKTileKindSpacer && record.smallSpacer) {
        DKFloatAnimSetImmediate(&t->_scaleAnim, 0.5f);
    }
    return t;
}

- (DKTileRecord *)toRecord {
    DKTileRecord *r = [[DKTileRecord alloc] init];
    r.identifier = self.identifier;
    r.kind = self.kind;
    r.path = self.path;
    r.bundleIdentifier = self.bundleIdentifier;
    r.label = self.label;
    r.urlString = self.urlString;
    r.showAs = self.showAs;
    r.displayAs = self.displayAs;
    r.sortBy = self.sortBy;
    r.smallSpacer = self.smallSpacer;
    r.pinned = self.pinned;
    return r;
}

- (void)setStatusLabel:(nullable NSString *)statusLabel {
    _statusLabel = [statusLabel copy];
    self.layer.statusLabelLayer.text = statusLabel;
}

- (void)setProgress:(float)progress {
    _progress = progress;
    self.layer.progressLayer.progress = progress;
}

#pragma mark - Bounce Lifecycle (0x10002d9f4)

- (void)startLaunchBounceAtMs:(double)nowMs {
    if (NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) {
        return;
    }
    self.bounceMode = DKBounceModeLaunch;
    self.bounceStartMs = nowMs;
    self.bounceMaxDurationMs = DK_LAUNCH_BOUNCE_MAX_MS; // exact 120000ms (0x10008e15c)
    self.bounceStopRequested = NO;
    self.launching = YES;
}

- (void)startAttentionBounceCritical:(BOOL)critical atMs:(double)nowMs {
    if (NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) {
        return;
    }
    self.bounceMode = critical ? DKBounceModeCritical : DKBounceModeInformational;
    self.bounceStartMs = nowMs;
    self.bounceMaxDurationMs = critical ? DK_LAUNCH_BOUNCE_MAX_MS : 1038.0;
    self.bounceStopRequested = !critical;
}

- (void)requestStopBounceAtMs:(double)nowMs {
    self.launching = NO;
    if (self.bounceMode == DKBounceModeNone) {
        return;
    }
    if (self.bounceMode == DKBounceModeLaunch) {
        // Exact 0x10002db48..0x10002db7c: snap maxDuration to end of current full 700ms cycle
        // so the icon lands smoothly at bottom instead of teleporting!
        double fullPeriod = 2.0 * (double)DK_LAUNCH_BOUNCE_HALF_MS;
        double elapsed = fmax(0.0, nowMs - self.bounceStartMs);
        double completedCycles = trunc(elapsed / fullPeriod);
        self.bounceMaxDurationMs = (completedCycles + 1.0) * fullPeriod;
        self.bounceStopRequested = YES;
    } else {
        self.bounceStopRequested = YES;
    }
}

- (void)cancelBounceImmediately {
    self.bounceMode = DKBounceModeNone;
    self.bounceHeight = 0.0f;
    self.bounceStopRequested = NO;
    self.launching = NO;
}

- (BOOL)updateBounceAtMs:(double)nowMs {
    if (self.bounceMode == DKBounceModeNone) {
        self.bounceHeight = 0.0f;
        return NO;
    }
    double elapsed = nowMs - self.bounceStartMs;
    if (elapsed < 0.0) elapsed = 0.0;

    if (self.bounceMode == DKBounceModeLaunch) {
        if (elapsed >= self.bounceMaxDurationMs) {
            self.bounceMode = DKBounceModeNone;
            self.bounceHeight = 0.0f;
            self.bounceStopRequested = NO;
            self.launching = NO;
            return NO;
        }
        self.bounceHeight = DKBounceEvaluateLaunch(elapsed, DK_LAUNCH_BOUNCE_HALF_MS);
        return YES;
    }

    // Attention / notification bounce (0x10002dc3c..0x10002dda8)
    bool inRest = false;
    float h = DKBounceEvaluateAttention(elapsed, 2000.0, &inRest);
    if (inRest && (self.bounceStopRequested || elapsed >= self.bounceMaxDurationMs)) {
        self.bounceMode = DKBounceModeNone;
        self.bounceHeight = 0.0f;
        self.bounceStopRequested = NO;
        return NO;
    }
    self.bounceHeight = h;
    return YES;
}

#pragma mark - Press Scale (0x10002e544 / 0x10002e600)

- (void)beginPressScaleAtMs:(double)nowMs {
    if (self.kind == DKTileKindSeparator || self.kind == DKTileKindRecentSeparator || self.kind == DKTileKindSpacer) {
        return;
    }
    DKFloatAnimAnimateTo(&_pressScaleAnim, DK_PRESS_SCALE_TARGET, nowMs, DK_PRESS_SCALE_DURATION_MS);
}

- (void)endPressScaleAtMs:(double)nowMs {
    DKFloatAnimAnimateTo(&_pressScaleAnim, 1.0f, nowMs, DK_PRESS_SCALE_DURATION_MS);
}

- (void)animatePositionUnitTo:(float)unit atMs:(double)nowMs durationMs:(double)durationMs {
    DKFloatAnimAnimateTo(&_positionUnitAnim, unit, nowMs, durationMs);
}

- (void)setPositionUnitImmediate:(float)unit {
    DKFloatAnimSetImmediate(&_positionUnitAnim, unit);
}

- (void)setScaleImmediate:(float)scale {
    DKFloatAnimSetImmediate(&_scaleAnim, scale);
}

- (void)setSqueezeImmediate:(float)squeeze {
    DKFloatAnimSetImmediate(&_squeezeAnim, squeeze);
}

- (void)animateSqueezeTo:(float)squeeze atMs:(double)nowMs durationMs:(double)durationMs {
    DKFloatAnimAnimateTo(&_squeezeAnim, squeeze, nowMs, durationMs);
}

- (void)setHiddenForMinimizeAnimation:(BOOL)hiddenForMinimizeAnimation {
    _hiddenForMinimizeAnimation = hiddenForMinimizeAnimation;
    _minimizeRevealOpacity = hiddenForMinimizeAnimation ? 0.0f : 1.0f;
    self.layer.imageLayer.opacity = _minimizeRevealOpacity;
}

- (void)setMinimizeRevealOpacity:(float)minimizeRevealOpacity {
    float clamped = fminf(1.0f, fmaxf(0.0f, minimizeRevealOpacity));
    _minimizeRevealOpacity = clamped;
    _hiddenForMinimizeAnimation = (clamped < 0.02f);
    self.layer.imageLayer.opacity = clamped;
}

- (BOOL)tickAnimationsAtMs:(double)nowMs {
    BOOL active = NO;
    if (!DKFloatAnimUpdate(&_scaleAnim, nowMs)) active = YES;
    if (!DKFloatAnimUpdate(&_blendAnim, nowMs)) active = YES;
    if (!DKFloatAnimUpdate(&_squeezeAnim, nowMs)) active = YES;
    if (!DKFloatAnimUpdate(&_positionUnitAnim, nowMs)) active = YES;
    if (!DKFloatAnimUpdate(&_pressScaleAnim, nowMs)) active = YES;
    if (!DKFloatRectAnimUpdate(&_rectAnim, nowMs)) active = YES;
    if ([self updateBounceAtMs:nowMs]) active = YES;
    return active;
}

- (BOOL)isDraggable {
    return self.kind != DKTileKindSeparator &&
           self.kind != DKTileKindRecentSeparator &&
           self.kind != DKTileKindTrash &&
           !self.isFinder;
}

- (BOOL)isRemovable {
    return self.kind != DKTileKindSeparator &&
           self.kind != DKTileKindRecentSeparator &&
           self.kind != DKTileKindTrash &&
           !self.isFinder;
}

- (BOOL)acceptsFileDrop {
    return self.kind == DKTileKindApplication ||
           self.kind == DKTileKindRecentApp ||
           self.kind == DKTileKindFolder ||
           self.kind == DKTileKindTrash;
}

- (BOOL)suppressesLaunchBounce {
    // Matches -[DOCKFileTile doAction:fromKeyboard:] @ 0x100015048..0x10001517c:
    // Apps.app / Launchpad (tileType 3 -> sendLaunchAppsBrowsing), Mission Control (tileType 4),
    // Finder (DOCKDesktopTile), and non-app tiles never bounce on click.
    if (self.isFinder) return YES;
    if (self.kind != DKTileKindApplication && self.kind != DKTileKindRecentApp) return YES;
    NSString *bid = self.bundleIdentifier;
    if ([bid isEqualToString:@"com.apple.apps.launcher"] ||
        [bid isEqualToString:@"com.apple.launchpad.launcher"] ||
        [bid isEqualToString:@"com.apple.exposelauncher"] ||
        [bid isEqualToString:@"com.apple.finder"]) {
        return YES;
    }
    NSString *p = self.path;
    if (p.length > 0 &&
        ([p isEqualToString:@"/System/Applications/Apps.app"] ||
         [p isEqualToString:@"/System/Applications/Launchpad.app"] ||
         [p isEqualToString:@"/System/Applications/Mission Control.app"])) {
        return YES;
    }
    return NO;
}

#pragma mark - Icon Loading (Calendar, Trash, Stack Fan Thumbnail, App/File)

- (nullable NSImage *)renderStackPreviewForFolder:(NSString *)folderPath {
    NSError *err = nil;
    NSArray<NSURL *> *urls = [NSFileManager.defaultManager
        contentsOfDirectoryAtURL:[NSURL fileURLWithPath:folderPath]
      includingPropertiesForKeys:@[NSURLCreationDateKey, NSURLContentModificationDateKey, NSURLAddedToDirectoryDateKey, NSURLIsHiddenKey]
                         options:NSDirectoryEnumerationSkipsHiddenFiles
                           error:&err];
    if (err || urls.count == 0) {
        return [NSWorkspace.sharedWorkspace iconForFile:folderPath];
    }

    // Sort matching tile.sortBy
    NSArray<NSURL *> *sorted = [urls sortedArrayUsingComparator:^NSComparisonResult(NSURL *a, NSURL *b) {
        switch (self.sortBy) {
            case DKStackSortByName:
                return [a.lastPathComponent localizedStandardCompare:b.lastPathComponent];
            case DKStackSortByDateCreated: {
                NSDate *da = nil, *db = nil;
                [a getResourceValue:&da forKey:NSURLCreationDateKey error:nil];
                [b getResourceValue:&db forKey:NSURLCreationDateKey error:nil];
                return [db compare:da ?: NSDate.distantPast];
            }
            case DKStackSortByDateModified: {
                NSDate *da = nil, *db = nil;
                [a getResourceValue:&da forKey:NSURLContentModificationDateKey error:nil];
                [b getResourceValue:&db forKey:NSURLContentModificationDateKey error:nil];
                return [db compare:da ?: NSDate.distantPast];
            }
            case DKStackSortByDateAdded: {
                NSDate *da = nil, *db = nil;
                [a getResourceValue:&da forKey:NSURLAddedToDirectoryDateKey error:nil];
                [b getResourceValue:&db forKey:NSURLAddedToDirectoryDateKey error:nil];
                return [db compare:da ?: NSDate.distantPast];
            }
            case DKStackSortByKind:
                return [a.pathExtension localizedCaseInsensitiveCompare:b.pathExtension];
        }
        return NSOrderedSame;
    }];

    NSUInteger count = MIN((NSUInteger)3, sorted.count);
    NSMutableArray<NSURL *> *topURLs = [NSMutableArray arrayWithCapacity:count];
    NSMutableArray<NSImage *> *icons = [NSMutableArray arrayWithCapacity:count];
    for (NSUInteger i = 0; i < count; ++i) {
        [topURLs addObject:sorted[i]];
        NSImage *ic = [NSWorkspace.sharedWorkspace iconForFile:sorted[i].path];
        if (ic) [icons addObject:ic];
    }
    if (icons.count == 0) {
        return [NSWorkspace.sharedWorkspace iconForFile:folderPath];
    }

    NSImage * (^composeFan)(NSArray<NSImage *> *) = ^NSImage *(NSArray<NSImage *> *imgs) {
        return [NSImage imageWithSize:NSMakeSize(256, 256) flipped:NO drawingHandler:^BOOL(NSRect dst) {
            const CGFloat angles[3] = { 0.0, -7.5, 7.5 };
            const CGFloat yOffs[3]  = { -2.0, 9.0, 17.0 };
            const CGFloat scales[3] = { 0.84, 0.78, 0.72 };
            for (NSInteger i = (NSInteger)imgs.count - 1; i >= 0; --i) {
                NSImage *ic = imgs[(NSUInteger)i];
                CGFloat maxSz = dst.size.width * scales[i];
                CGFloat aspect = (ic.size.width > 1.0 && ic.size.height > 1.0) ? (ic.size.width / ic.size.height) : 1.0;
                CGFloat drawW = (aspect >= 1.0) ? maxSz : maxSz * aspect;
                CGFloat drawH = (aspect >= 1.0) ? (maxSz / aspect) : maxSz;
                [NSGraphicsContext saveGraphicsState];
                NSShadow *sh = [[NSShadow alloc] init];
                sh.shadowColor = [NSColor colorWithWhite:0.0 alpha:0.30];
                sh.shadowOffset = NSMakeSize(0.0, -4.0);
                sh.shadowBlurRadius = 10.0;
                [sh set];
                NSAffineTransform *xf = [NSAffineTransform transform];
                [xf translateXBy:dst.size.width * 0.5 yBy:dst.size.height * 0.48 + yOffs[i]];
                [xf rotateByDegrees:angles[i]];
                [xf translateXBy:-drawW * 0.5 yBy:-drawH * 0.5];
                [xf concat];
                [ic drawInRect:NSMakeRect(0, 0, drawW, drawH) fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1.0];
                [NSGraphicsContext restoreGraphicsState];
            }
            return YES;
        }];
    };

    // Upgrade the 3 stacked preview cards asynchronously with real QuickLook thumbnails
    NSMutableArray<NSImage *> *liveCards = [icons mutableCopy];
    __weak typeof(self) weakSelf = self;
    NSString *expectedPath = [folderPath copy];
    for (NSUInteger i = 0; i < topURLs.count; ++i) {
        QLThumbnailGenerationRequest *req = [[QLThumbnailGenerationRequest alloc]
            initWithFileAtURL:topURLs[i]
                         size:CGSizeMake(180.0, 180.0)
                        scale:2.0
          representationTypes:QLThumbnailGenerationRequestRepresentationTypeAll];
        req.iconMode = YES;
        [QLThumbnailGenerator.sharedGenerator generateBestRepresentationForRequest:req
                                                                 completionHandler:^(QLThumbnailRepresentation * _Nullable rep, NSError * _Nullable error) {
            (void)error;
            if (!rep) return;
            NSImage *qlImg = rep.NSImage;
            if (!qlImg) return;
            dispatch_async(dispatch_get_main_queue(), ^{
                __strong typeof(weakSelf) s = weakSelf;
                if (!s || s.kind != DKTileKindFolder || s.displayAs != DKStackDisplayAsStack) return;
                if (![s.path isEqualToString:expectedPath] || i >= liveCards.count) return;
                liveCards[i] = qlImg;
                NSImage *composed = composeFan(liveCards);
                s.icon = composed;
                [s.layer setIconImage:composed];
            });
        }];
    }

    return composeFan(icons);
}

+ (CGRect)minimizedThumbnailNormalizedRectForSourceSize:(CGSize)srcSize {
    const CGFloat dim = 256.0;
    CGFloat maxW = dim - 28.0;
    CGFloat maxH = dim - 34.0;
    CGSize thumbSz = (srcSize.width > 1.0 && srcSize.height > 1.0)
        ? srcSize
        : CGSizeMake(16.0, 10.0);
    CGFloat aspect = thumbSz.width / MAX(1.0, thumbSz.height);
    CGFloat drawW = maxW;
    CGFloat drawH = drawW / aspect;
    if (drawH > maxH) {
        drawH = maxH;
        drawW = drawH * aspect;
    }
    if (drawW < 96.0) drawW = 96.0;
    if (drawH < 72.0) drawH = 72.0;

    CGFloat x = round((dim - drawW) * 0.5);
    CGFloat y = round((dim - drawH) * 0.5 + 4.0);
    return CGRectMake(x / dim, y / dim, round(drawW) / dim, round(drawH) / dim);
}

- (NSImage *)renderMinimizedWindowIconForDarkAppearance:(BOOL)dark {
    const CGFloat dim = 256.0;
    NSImage *canvas = [[NSImage alloc] initWithSize:NSMakeSize(dim, dim)];
    [canvas lockFocus];
    NSGraphicsContext.currentContext.imageInterpolation = NSImageInterpolationHigh;

    // Aspect-fit crisp Retina window thumbnail inside Dock tile bounds (matching DOCKWindowTile)
    NSImage *thumb = self.windowThumbnail;
    CGSize thumbSz = (thumb && thumb.size.width > 1.0 && thumb.size.height > 1.0)
        ? CGSizeMake(thumb.size.width, thumb.size.height)
        : CGSizeMake(16.0, 10.0);
    CGRect norm = [DKTile minimizedThumbnailNormalizedRectForSourceSize:thumbSz];
    NSRect winRect = NSMakeRect(round(norm.origin.x * dim),
                                round(norm.origin.y * dim),
                                round(norm.size.width * dim),
                                round(norm.size.height * dim));
    CGFloat cornerR = 14.0;

    // Subtle elevation drop shadow behind window preview
    [NSGraphicsContext saveGraphicsState];
    NSShadow *sh = [[NSShadow alloc] init];
    sh.shadowColor = [NSColor colorWithWhite:0.0 alpha:dark ? 0.55 : 0.35];
    sh.shadowOffset = NSMakeSize(0.0, -6.0);
    sh.shadowBlurRadius = 14.0;
    [sh set];
    NSBezierPath *winPath = [NSBezierPath bezierPathWithRoundedRect:winRect xRadius:cornerR yRadius:cornerR];
    [(dark ? [NSColor colorWithWhite:0.16 alpha:0.95] : [NSColor colorWithWhite:0.95 alpha:0.96]) setFill];
    [winPath fill];
    [NSGraphicsContext restoreGraphicsState];

    // Clipped high-res window snapshot
    [NSGraphicsContext saveGraphicsState];
    [winPath addClip];
    if (thumb) {
        [thumb drawInRect:winRect fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1.0];
    } else {
        // Clean macOS window placeholder if snapshot unavailable
        NSGradient *bg = [[NSGradient alloc] initWithStartingColor:[NSColor colorWithWhite:dark ? 0.22 : 0.94 alpha:1.0]
                                                       endingColor:[NSColor colorWithWhite:dark ? 0.14 : 0.85 alpha:1.0]];
        [bg drawInRect:winRect angle:270.0];
        NSRect tb = NSMakeRect(winRect.origin.x, NSMaxY(winRect) - 24.0, winRect.size.width, 24.0);
        [[NSColor colorWithWhite:dark ? 0.28 : 0.90 alpha:1.0] setFill];
        NSRectFill(tb);
    }
    [NSGraphicsContext restoreGraphicsState];

    // Soft glass hairline stroke around window frame
    winPath.lineWidth = 2.0;
    [[NSColor colorWithWhite:1.0 alpha:dark ? 0.26 : 0.65] setStroke];
    [winPath stroke];

    // Bottom-right application badge icon (exact macOS DOCKWindowTile miniature badge!)
    NSImage *badge = self.appBadgeIcon;
    if (!badge && self.bundleIdentifier.length > 0) {
        NSURL *u = [NSWorkspace.sharedWorkspace URLForApplicationWithBundleIdentifier:self.bundleIdentifier];
        if (u) badge = [NSWorkspace.sharedWorkspace iconForFile:u.path];
    }
    if (badge) {
        CGFloat badgeSz = 108.0;
        NSRect badgeRect = NSMakeRect(dim - badgeSz - 4.0, 4.0, badgeSz, badgeSz);
        [NSGraphicsContext saveGraphicsState];
        NSShadow *bsh = [[NSShadow alloc] init];
        bsh.shadowColor = [NSColor colorWithWhite:0.0 alpha:0.42];
        bsh.shadowOffset = NSMakeSize(0.0, -3.0);
        bsh.shadowBlurRadius = 8.0;
        [bsh set];
        [badge drawInRect:badgeRect fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1.0];
        [NSGraphicsContext restoreGraphicsState];
    }

    [canvas unlockFocus];
    return canvas;
}

- (void)refreshIconForDarkAppearance:(BOOL)dark trashFull:(BOOL)trashFull {
    NSImage *img = nil;
    if (self.kind == DKTileKindSeparator || self.kind == DKTileKindRecentSeparator || self.kind == DKTileKindSpacer) {
        return;
    } else if (self.kind == DKTileKindTrash) {
        img = [DKTrashMonitor trashIconForFull:trashFull darkAppearance:dark];
    } else if (self.kind == DKTileKindApplication || self.kind == DKTileKindRecentApp) {
        if ([self.bundleIdentifier isEqualToString:@"com.apple.iCal"]) {
            img = [DKTrashMonitor calendarIconForDate:NSDate.date size:256.0];
        } else if (self.path.length > 0 && [NSFileManager.defaultManager fileExistsAtPath:self.path]) {
            img = [NSWorkspace.sharedWorkspace iconForFile:self.path];
        } else if (self.bundleIdentifier.length > 0) {
            NSURL *appURL = [NSWorkspace.sharedWorkspace URLForApplicationWithBundleIdentifier:self.bundleIdentifier];
            if (appURL) {
                img = [NSWorkspace.sharedWorkspace iconForFile:appURL.path];
            }
        }
    } else if (self.kind == DKTileKindFolder) {
        if (self.path.length > 0) {
            img = (self.displayAs == DKStackDisplayAsStack)
                ? [self renderStackPreviewForFolder:self.path]
                : [NSWorkspace.sharedWorkspace iconForFile:self.path];
        }
    } else if (self.kind == DKTileKindFile) {
        if (self.path.length > 0) {
            img = [NSWorkspace.sharedWorkspace iconForFile:self.path];
        }
    } else if (self.kind == DKTileKindURL) {
        img = [NSImage imageWithSystemSymbolName:@"globe" accessibilityDescription:@"URL"]
            ?: [NSImage imageNamed:NSImageNameNetwork];
    } else if (self.kind == DKTileKindMinimizedWindow) {
        img = [self renderMinimizedWindowIconForDarkAppearance:dark];
    }

    if (!img) {
        img = [NSImage imageNamed:NSImageNameApplicationIcon];
    }
    self.icon = img;
    [self.layer setIconImage:img];
}

@end
