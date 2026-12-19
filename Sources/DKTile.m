#import "DKTile.h"
#import "DKGeometry.h"
#import "DKTrashMonitor.h"
#import <CoreText/CoreText.h>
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
        CGFloat dotOffset = (baseTileSize > 127.0f) ? 6.0 : ((baseTileSize > 47.0f) ? 6.5 : 4.5);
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

