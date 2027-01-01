#import "DKTile.h"
#import "DKActions.h"
#import "DKGeometry.h"
#import "DKTrashMonitor.h"
#import "DKIconAppearanceMonitor.h"
#import "DKDockThemeScene.h"
#import <CoreText/CoreText.h>
#import <QuickLookThumbnailing/QuickLookThumbnailing.h>
#import <dlfcn.h>
#import <math.h>
#import <objc/message.h>

#pragma mark - DKIndicatorLayer

@implementation DKIndicatorLayer {
    BOOL _wasFrontmost;
    BOOL _wasDark;
    BOOL _wasExtended;
    DKOrientation _lastEdge;
    DKDockFinish _lastFinish;
    BOOL _configured;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        self.masksToBounds = YES;
        self.actions = @{
            @"bounds": NSNull.null,
            @"position": NSNull.null,
            @"cornerRadius": NSNull.null,
            @"backgroundColor": NSNull.null,
            @"shadowOpacity": NSNull.null,
            @"shadowColor": NSNull.null,
            @"shadowRadius": NSNull.null,
            @"shadowOffset": NSNull.null,
            @"borderColor": NSNull.null,
            @"borderWidth": NSNull.null,
        };
    }
    return self;
}

- (void)updateIndicatorForTileSize:(float)tileSize darkAppearance:(BOOL)dark activeFrontmost:(BOOL)activeFrontmost {
    [self updateIndicatorForTileSize:tileSize darkAppearance:dark activeFrontmost:activeFrontmost
                        orientation:DKOrientationBottom glassRipple:NO finish:DKDockFinishGlass];
}

- (void)updateIndicatorForTileSize:(float)tileSize darkAppearance:(BOOL)dark activeFrontmost:(BOOL)active
                      orientation:(DKOrientation)edge glassRipple:(BOOL)ripple finish:(DKDockFinish)finish {
    DKIndicatorTier tier = DKIndicatorTierForSize(tileSize);
    BOOL extended = ripple && active;
    if (_configured && _tier == tier && _wasDark == dark && _wasFrontmost == active &&
        _wasExtended == extended && _lastEdge == edge && _lastFinish == finish) return;

    CGFloat dot = tier == DKIndicatorTierNormal ? 4.0 : 3.0;
    // Bloom swaps the dot for a seed; the night themes light their dots from within.
    BOOL seedShape = finish == DKDockFinishBloom;
    CGFloat thin = seedShape ? MAX(1.5, round(dot * 0.6 * 2.0) / 2.0) : dot;
    CGFloat restLength = seedShape ? dot * 1.7 : dot;
    CGFloat length = extended ? dot * 2.75 : restLength;
    CGSize size = edge == DKOrientationBottom ? CGSizeMake(length, thin) : CGSizeMake(thin, length);
    if (ripple && _configured && _tier == tier && _lastEdge == edge && _lastFinish == finish && _wasExtended != extended) {
        // Animate only the long axis so the end caps stay round, even on reversal.
        CABasicAnimation *stretch = [CABasicAnimation animationWithKeyPath:@"bounds.size"];
        stretch.fromValue = [NSValue valueWithSize:(self.presentationLayer ?: self).bounds.size];
        stretch.toValue = [NSValue valueWithSize:size];
        stretch.duration = 0.18;
        stretch.timingFunction = [CAMediaTimingFunction functionWithControlPoints:0.18 :0.85 :0.24 :1];
        [self addAnimation:stretch forKey:@"dkActiveIndicator"];
    } else {
        [self removeAnimationForKey:@"dkActiveIndicator"];
    }
    self.bounds = (CGRect){CGPointZero, size};
    self.cornerRadius = finish == DKDockFinishMinecraft ? 0 : thin * 0.5;

    NSColor *fill;
    self.masksToBounds = NO;
    self.shadowOpacity = 0.0f;
    self.borderWidth = 0.0;
    self.borderColor = NULL;
    switch (finish) {
        case DKDockFinishSnow:
        case DKDockFinishTide:
        case DKDockFinishMinecraft:
        case DKDockFinishDusk: {
            NSColor *accent = [DKDockThemeScene accentColorForFinish:finish];
            fill = [accent colorWithAlphaComponent:active ? 1.0 : 0.66];
            self.shadowColor = accent.CGColor;
            self.shadowOffset = CGSizeZero;
            self.shadowRadius = active ? 3.4 : 2.2;
            self.shadowOpacity = active ? 0.95f : 0.50f;
            break;
        }
        case DKDockFinishBloom:
            fill = [[DKDockThemeScene accentColorForFinish:finish] colorWithAlphaComponent:active ? 0.92 : 0.50];
            break;
        default:
            self.masksToBounds = YES;
            fill = [NSColor colorWithWhite:dark ? 1.0 : 0.08
                                     alpha:dark ? (active ? 0.96 : 0.48) : (active ? 0.88 : 0.44)];
            break;
    }
    self.backgroundColor = fill.CGColor;
    _tier = tier;
    _wasDark = dark;
    _wasFrontmost = active;
    _wasExtended = extended;
    _lastEdge = edge;
    _lastFinish = finish;
    _configured = YES;
}

@end

#pragma mark - DKProgressLayer

@interface DKProgressLayer ()
@property (nonatomic, strong) CALayer *trackLayer;
@property (nonatomic, strong) CALayer *fillLayer;
@end

@implementation DKProgressLayer {
    BOOL _trackDark;
}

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
    if (_progress == progress && (progress >= 0 || self.hidden)) return;
    _progress = progress;
    self.hidden = (progress < 0.0f && progress != -2.0f) || progress < -1.5f;
    [self setNeedsLayout];
}

- (void)updateAppearanceDark:(BOOL)dark {
    if (_trackDark == dark && self.trackLayer.backgroundColor) return;
    _trackDark = dark;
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
@property (nonatomic, assign) BOOL rollsCounts;
@property (nonatomic, strong) CATextLayer *textLayer;
@end

@implementation DKStatusLabelLayer {
    CGFloat _measuredHeight;
    BOOL _hasAppearance;
    DKIconAppearanceStyle _style;
    NSColor *_tint;
    BOOL _dark, _highContrast, _reduceTransparency;
}

+ (NSColor *)badgeBackgroundColorForStyle:(DKIconAppearanceStyle)style
                                tintColor:(nullable NSColor *)tintColor
                           darkAppearance:(BOOL)dark
                             highContrast:(BOOL)highContrast
                       reduceTransparency:(BOOL)reduceTransparency
                             outTextColor:(NSColor * _Nullable * _Nullable)outTextColor {
    // Exact disassembly of -[ECStatusLabelLayer updateBadgeColor] (Dock 27.2.1 @ 0x1000a1ae0):
    // - ClearLight (2) / ClearDark (3): pure crisp white gray(1.0, 1.0)
    // - TintedLight (4): tintColor Brightness(-0.5) + SourceOver(white @ 0.90)
    // - TintedDark (5):  tintColor Brightness(+0.1)
    // - IncreaseContrast || ReduceTransparency: Light sRGB(1.0, 0.259, 0.212, 1.0) / Dark sRGB(0.843, 0.0, 0.082, 1.0)
    // - Default (0/1):   sRGB(1.0, 0.2314, 0.1882, 0.92)
    if (style == DKIconAppearanceStyleClearLight || style == DKIconAppearanceStyleClearDark) {
        if (outTextColor) *outTextColor = [NSColor colorWithSRGBRed:0.08 green:0.08 blue:0.10 alpha:0.94];
        return [NSColor colorWithSRGBRed:1.0 green:1.0 blue:1.0 alpha:1.0];
    }

    if (style == DKIconAppearanceStyleTintedLight) {
        NSColor *s = [tintColor colorUsingColorSpace:NSColorSpace.sRGBColorSpace]
            ?: [NSColor colorWithSRGBRed:0.55 green:0.55 blue:0.58 alpha:1.0];
        CGFloat dr = fmax(0.0, s.redComponent - 0.5);
        CGFloat dg = fmax(0.0, s.greenComponent - 0.5);
        CGFloat db = fmax(0.0, s.blueComponent - 0.5);
        // SourceOver white @ 0.90 over darkened tint
        CGFloat outR = 0.90 + 0.10 * dr;
        CGFloat outG = 0.90 + 0.10 * dg;
        CGFloat outB = 0.90 + 0.10 * db;
        if (outTextColor) {
            CGFloat tr = fmax(0.06, s.redComponent * 0.42);
            CGFloat tg = fmax(0.06, s.greenComponent * 0.42);
            CGFloat tb = fmax(0.06, s.blueComponent * 0.42);
            *outTextColor = [NSColor colorWithSRGBRed:tr green:tg blue:tb alpha:0.96];
        }
        return [NSColor colorWithSRGBRed:outR green:outG blue:outB alpha:1.0];
    }

    if (style == DKIconAppearanceStyleTintedDark) {
        NSColor *s = [tintColor colorUsingColorSpace:NSColorSpace.sRGBColorSpace]
            ?: [NSColor colorWithSRGBRed:0.55 green:0.55 blue:0.58 alpha:1.0];
        CGFloat outR = fmin(1.0, s.redComponent + 0.1);
        CGFloat outG = fmin(1.0, s.greenComponent + 0.1);
        CGFloat outB = fmin(1.0, s.blueComponent + 0.1);
        CGFloat luma = 0.2126 * outR + 0.7152 * outG + 0.0722 * outB;
        if (outTextColor) {
            *outTextColor = (luma > 0.62)
                ? [NSColor colorWithSRGBRed:0.08 green:0.08 blue:0.10 alpha:0.94]
                : NSColor.whiteColor;
        }
        return [NSColor colorWithSRGBRed:outR green:outG blue:outB alpha:1.0];
    }

    if (outTextColor) *outTextColor = NSColor.whiteColor;
    if (highContrast || reduceTransparency) {
        return dark
            ? [NSColor colorWithSRGBRed:0.843 green:0.000 blue:0.082 alpha:1.0]
            : [NSColor colorWithSRGBRed:1.000 green:0.259 blue:0.212 alpha:1.0];
    }
    return [NSColor colorWithSRGBRed:1.0 green:0.2314 blue:0.1882 alpha:0.92];
}

- (instancetype)init {
    self = [super init];
    if (self) {
        self.hidden = YES;
        self.backgroundColor = [NSColor colorWithSRGBRed:1.0 green:0.2314 blue:0.1882 alpha:0.92].CGColor;
        self.shadowColor = [NSColor colorWithWhite:0.0 alpha:0.35].CGColor;
        self.shadowOffset = CGSizeMake(0, -1.0);
        self.shadowRadius = 2.0;
        self.shadowOpacity = 1.0;
        self.actions = @{ @"bounds": NSNull.null, @"position": NSNull.null, @"frame": NSNull.null, @"backgroundColor": NSNull.null };

        _textLayer = [CATextLayer layer];
        _textLayer.alignmentMode = kCAAlignmentCenter;
        _textLayer.foregroundColor = NSColor.whiteColor.CGColor;
        _textLayer.truncationMode = kCATruncationEnd;
        _textLayer.actions = @{ @"bounds": NSNull.null, @"position": NSNull.null, @"frame": NSNull.null, @"foregroundColor": NSNull.null };
        [self addSublayer:_textLayer];
    }
    return self;
}

- (void)updateAppearanceForStyle:(DKIconAppearanceStyle)style
                       tintColor:(nullable NSColor *)tintColor
                  darkAppearance:(BOOL)dark
                    highContrast:(BOOL)highContrast
              reduceTransparency:(BOOL)reduceTransparency {
    if (_hasAppearance && _style == style && (_tint == tintColor || [_tint isEqual:tintColor]) &&
        _dark == dark && _highContrast == highContrast && _reduceTransparency == reduceTransparency) return;
    _hasAppearance = YES;
    _style = style;
    _tint = tintColor;
    _dark = dark;
    _highContrast = highContrast;
    _reduceTransparency = reduceTransparency;
    NSColor *textColor = NSColor.whiteColor;
    NSColor *bgColor = [DKStatusLabelLayer badgeBackgroundColorForStyle:style
                                                              tintColor:tintColor
                                                         darkAppearance:dark
                                                           highContrast:highContrast
                                                     reduceTransparency:reduceTransparency
                                                           outTextColor:&textColor];
    self.backgroundColor = bgColor.CGColor;
    self.textLayer.foregroundColor = (textColor ?: NSColor.whiteColor).CGColor;
}

- (void)setText:(nullable NSString *)text {
    if (_text == text || [_text isEqualToString:text]) return;
    // Core Animation stores CATransition under its reserved "transition" key.
    [self.textLayer removeAnimationForKey:@"transition"];
    if (self.rollsCounts && _text.integerValue > 0 && text.integerValue > 0 &&
        _text.integerValue != text.integerValue && !NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) {
        CATransition *roll = [CATransition animation];
        roll.type = kCATransitionPush;
        roll.subtype = text.integerValue > _text.integerValue ? kCATransitionFromBottom : kCATransitionFromTop;
        roll.duration = 0.16;
        roll.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
        [self.textLayer addAnimation:roll forKey:@"transition"];
    }
    _measuredHeight = 0;
    _text = [text copy];
    self.hidden = (text.length == 0);
    self.textLayer.string = text ?: @"";
}

- (void)layoutForTileSize:(CGFloat)tileSize scale:(CGFloat)scale {
    if (self.hidden || self.text.length == 0) return;
    CGFloat h = MAX(14.0, round(tileSize * 0.30));
    if (_measuredHeight == h && self.contentsScale == scale) return;
    _measuredHeight = h;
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

@interface DKTileLayer ()
@property (nonatomic, strong) CALayer *mergeHaloLayer;
@end

@implementation DKTileLayer {
    CALayer *_pixelSlot;
    CALayer *_pixelRim;
    CAShapeLayer *_springOutline;
    BOOL _hasPressTransform;
    CGFloat _lastIconInset;
}

- (void)setGlassRipple:(BOOL)glassRipple {
    if (_glassRipple == glassRipple) return;
    _glassRipple = glassRipple;
    _statusLabelLayer.rollsCounts = glassRipple;
    if (!glassRipple) {
        [self clearSpringLoadProgress];
        [_statusLabelLayer.textLayer removeAnimationForKey:@"transition"];
        [_indicatorLayer removeAnimationForKey:@"dkActiveIndicator"];
    }
}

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

        _mergeHaloLayer = [CALayer layer];
        _mergeHaloLayer.actions = @{@"hidden": NSNull.null, @"opacity": NSNull.null};
        _mergeHaloLayer.hidden = YES;
        _mergeHaloLayer.opacity = 0.0f;
        _mergeHaloLayer.cornerCurve = kCACornerCurveContinuous;
        _mergeHaloLayer.backgroundColor = [NSColor colorWithSRGBRed:0.75 green:0.88 blue:1.0 alpha:0.22].CGColor;
        _mergeHaloLayer.borderWidth = 2.0;
        _mergeHaloLayer.borderColor = [NSColor colorWithWhite:1.0 alpha:0.78].CGColor;
        _mergeHaloLayer.shadowColor = [NSColor colorWithSRGBRed:0.32 green:0.64 blue:1.0 alpha:1.0].CGColor;
        _mergeHaloLayer.shadowOpacity = 0.55f;
        _mergeHaloLayer.shadowRadius = 10.0;
        _mergeHaloLayer.shadowOffset = CGSizeZero;
        [_contentLayer addSublayer:_mergeHaloLayer];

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
            @"transform": NSNull.null,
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
            @"shadowOpacity": NSNull.null,
            @"shadowColor": NSNull.null,
            @"shadowRadius": NSNull.null,
            @"shadowOffset": NSNull.null,
            @"borderColor": NSNull.null,
            @"borderWidth": NSNull.null,
        };
        [self addSublayer:_separatorLineLayer];
    }
    return self;
}

- (void)layoutSpringOutline {
    // The halo border is painted above its children. Inset the stroke to
    // leave the full countdown visible without changing the target bounds.
    CGFloat inset = _mergeHaloLayer.borderWidth + _springOutline.lineWidth * 0.5;
    CGRect rect = CGRectInset(_mergeHaloLayer.bounds, inset, inset);
    if (CGRectIsEmpty(rect)) return;
    CGFloat r = MAX(0, MIN(_mergeHaloLayer.cornerRadius - inset, MIN(rect.size.width, rect.size.height) * 0.5));
    CGPathRef path = CGPathCreateWithRoundedRect(rect, r, r, NULL);
    _springOutline.frame = _mergeHaloLayer.bounds;
    _springOutline.contentsScale = _mergeHaloLayer.contentsScale;
    _springOutline.path = path;
    CGPathRelease(path);
}

- (void)showSpringLoadProgressForDuration:(NSTimeInterval)duration {
    if (!self.glassRipple || duration <= 0 || _springOutline) return;
    _springOutline = [CAShapeLayer layer];
    _springOutline.name = @"Spring load countdown";
    _springOutline.fillColor = nil;
    _springOutline.strokeColor = NSColor.controlAccentColor.CGColor;
    _springOutline.lineWidth = 2;
    _springOutline.lineCap = kCALineCapRound;
    _springOutline.actions = @{@"path": NSNull.null, @"bounds": NSNull.null, @"position": NSNull.null};
    [_mergeHaloLayer addSublayer:_springOutline];
    [self layoutSpringOutline];
    CABasicAnimation *draw = [CABasicAnimation animationWithKeyPath:@"strokeEnd"];
    draw.fromValue = @0;
    draw.toValue = @1;
    draw.duration = duration;
    draw.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionLinear];
    [_springOutline addAnimation:draw forKey:@"dkSpringLoad"];
}

- (void)clearSpringLoadProgress {
    [_springOutline removeFromSuperlayer];
    _springOutline = nil;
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
        if (_hasPressTransform) self.contentLayer.sublayerTransform = CATransform3DIdentity;
        _hasPressTransform = NO;
        return;
    }
    _hasPressTransform = YES;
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

static id _Nullable DKCreatePressDarkenCAFilter(void) {
    // Exact -[DOCKTileLayer setSelected:] across macOS 14.6.1, 15.8.4, 26.7.4, and 27.2.1:
    // CAFilter(type: kCAFilterMultiplyColor), inputColor = CGColorCreateGenericGray(0.4, 1.0), name = @"darken".
    Class caFilterCls = NSClassFromString(@"CAFilter");
    SEL filterWithTypeSel = sel_registerName("filterWithType:");
    if (!caFilterCls || ![caFilterCls respondsToSelector:filterWithTypeSel]) return nil;

    static NSString *multiplyName = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        void *qc = dlopen("/System/Library/Frameworks/QuartzCore.framework/QuartzCore", RTLD_LAZY);
        void *sym = qc ? dlsym(qc, "kCAFilterMultiplyColor") : NULL;
        if (sym) {
            CFTypeRef ref = *(CFTypeRef *)sym;
            if (ref && CFGetTypeID(ref) == CFStringGetTypeID()) {
                multiplyName = [(__bridge NSString *)ref copy];
            }
        }
        if (!multiplyName) multiplyName = @"multiplyColor";
    });

    id filter = ((id (*)(id, SEL, NSString *))objc_msgSend)(caFilterCls, filterWithTypeSel, multiplyName);
    if (!filter) return nil;
    @try {
        [filter setValue:@"darken" forKey:@"name"];
        CGColorRef gray40 = CGColorCreateGenericGray(0.4, 1.0);
        if (gray40) {
            [filter setValue:(__bridge id)gray40 forKey:@"inputColor"];
            CGColorRelease(gray40);
        }
    } @catch (NSException *ex) {
        (void)ex;
        return nil;
    }
    return filter;
}

- (void)setPressedDimmed:(BOOL)pressed animated:(BOOL)animated {
    _pressed = pressed;
    float baseOpacity = self.dimmedForHiddenApp ? 0.52f : 1.0f;

    id darkenFilter = pressed ? DKCreatePressDarkenCAFilter() : nil;
    if (pressed && darkenFilter) {
        [self.imageLayer removeAnimationForKey:@"dkPressDim"];
        self.imageLayer.opacity = baseOpacity;
        self.imageLayer.filters = @[darkenFilter];
        return;
    }
    if (!pressed && self.imageLayer.filters.count > 0) {
        self.imageLayer.filters = nil;
        self.imageLayer.opacity = baseOpacity;
        return;
    }

    // Fallback when CAFilter is unavailable
    float targetOpacity = pressed ? 0.72f : baseOpacity;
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

- (void)setMergeTargetHighlighted:(BOOL)mergeTargetHighlighted {
    if (_mergeTargetHighlighted == mergeTargetHighlighted) return;
    _mergeTargetHighlighted = mergeTargetHighlighted;
    BOOL reduceMotion = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
    if (mergeTargetHighlighted) {
        self.mergeHaloLayer.hidden = NO;
    }
    if (!reduceMotion) {
        CASpringAnimation *sc = [CASpringAnimation animationWithKeyPath:@"transform.scale"];
        sc.fromValue = @((self.imageLayer.presentationLayer ?: self.imageLayer).transform.m11);
        sc.toValue = @(mergeTargetHighlighted ? 1.12 : 1.0);
        sc.stiffness = 380.0;
        sc.damping = 24.0;
        sc.mass = 1.0;
        sc.duration = sc.settlingDuration;
        self.imageLayer.transform = mergeTargetHighlighted
            ? CATransform3DMakeScale(1.12, 1.12, 1.0)
            : CATransform3DIdentity;
        [self.imageLayer addAnimation:sc forKey:@"dkMergeScale"];

        CABasicAnimation *op = [CABasicAnimation animationWithKeyPath:@"opacity"];
        op.fromValue = @((self.mergeHaloLayer.presentationLayer ?: self.mergeHaloLayer).opacity);
        op.toValue = @(mergeTargetHighlighted ? 1.0 : 0.0);
        op.duration = 0.16;
        self.mergeHaloLayer.opacity = mergeTargetHighlighted ? 1.0f : 0.0f;
        [self.mergeHaloLayer addAnimation:op forKey:@"dkMergeHaloOp"];
    } else {
        [self.imageLayer removeAnimationForKey:@"dkMergeScale"];
        [self.mergeHaloLayer removeAnimationForKey:@"dkMergeHaloOp"];
        self.imageLayer.transform = mergeTargetHighlighted ? CATransform3DMakeScale(1.08, 1.08, 1.0) : CATransform3DIdentity;
        self.mergeHaloLayer.opacity = mergeTargetHighlighted ? 1.0f : 0.0f;
    }
    // During the fade-out, opacity alone hides the halo once the animation ends.
    if (!mergeTargetHighlighted && reduceMotion) self.mergeHaloLayer.hidden = YES;
}

// Follow the actual magnified tile, including press and bounce. A slot is
// allocated only for icons the pointer has visited in the block theme.
- (void)setPixelSlotHighlighted:(BOOL)highlighted {
    if (_pixelSlotHighlighted == highlighted) return;
    _pixelSlotHighlighted = highlighted;
    if (!_pixelSlot && highlighted) {
        _pixelSlot = [CALayer layer];
        _pixelSlot.name = @"Block selection";
        _pixelSlot.actions = @{@"bounds": NSNull.null, @"position": NSNull.null, @"opacity": NSNull.null};
        _pixelSlot.borderWidth = 1.5;
        _pixelSlot.borderColor = [NSColor colorWithWhite:0.07 alpha:0.84].CGColor;
        _pixelSlot.opacity = 0;
        _pixelRim = [CALayer layer];
        _pixelRim.actions = _pixelSlot.actions;
        _pixelRim.borderWidth = 2;
        _pixelRim.borderColor = NSColor.whiteColor.CGColor;
        _pixelRim.backgroundColor = [NSColor colorWithWhite:0.08 alpha:0.48].CGColor;
        [_pixelSlot addSublayer:_pixelRim];
        [self layoutPixelSlot];
        [self.contentLayer insertSublayer:_pixelSlot below:self.imageLayer];
    }
    float target = highlighted ? 1 : 0;
    if (!NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion && self.dockFinish == DKDockFinishMinecraft) {
        CABasicAnimation *fade = [CABasicAnimation animationWithKeyPath:@"opacity"];
        fade.fromValue = @((_pixelSlot.presentationLayer ?: _pixelSlot).opacity);
        fade.toValue = @(target);
        fade.duration = highlighted ? 0.08 : 0.13;
        [_pixelSlot addAnimation:fade forKey:@"select"];
    } else {
        [_pixelSlot removeAnimationForKey:@"select"];
    }
    _pixelSlot.opacity = target;
}

- (void)layoutPixelSlot {
    // CALayer autoresizing rounds each fractional resize. Derive both frames
    // from the tile every time so the border cannot drift on repeated sweeps.
    _pixelSlot.frame = self.contentLayer.bounds;
    if (MIN(_pixelSlot.bounds.size.width, _pixelSlot.bounds.size.height) > 3) {
        _pixelRim.frame = CGRectInset(_pixelSlot.bounds, 1.5, 1.5);
    } else {
        _pixelRim.frame = CGRectZero;
    }
}

- (void)setDockFinish:(DKDockFinish)dockFinish {
    if (_dockFinish == dockFinish) return;
    _dockFinish = dockFinish;
    if (_pixelSlot && dockFinish != DKDockFinishMinecraft) {
        [_pixelSlot removeFromSuperlayer];
        _pixelSlot = _pixelRim = nil;
        _pixelSlotHighlighted = NO;
    }
    // A light color grade so every icon belongs to the scene without losing its identity.
    self.imageLayer.filters = [DKDockThemeScene iconFiltersForFinish:dockFinish];
}

- (void)layoutForTileRect:(CGRect)rect
                tileInset:(CGFloat)inset
             baseTileSize:(float)baseTileSize
              orientation:(DKOrientation)orientation
           darkAppearance:(BOOL)dark
                    scale:(CGFloat)scale {
    self.orientation = orientation;
    self.contentsScale = scale;
    if (!CGRectEqualToRect(self.frame, rect)) self.frame = rect;

    if (self.isSeparator) {
        self.contentLayer.hidden = YES;
        self.indicatorLayer.hidden = YES;
        self.separatorLineLayer.hidden = NO;
        self.separatorLineLayer.contentsScale = scale;
        self.separatorLineLayer.backgroundColor = dark
            ? [NSColor colorWithWhite:1.0 alpha:0.24].CGColor
            : [NSColor colorWithWhite:0.0 alpha:0.20].CGColor;

        // Exact FloorLayer (14/15) & ModernFloorLayer (26/27) separator geometry:
        // thickness = 1.0pt, vertical/cross inset = ceil(floorThickness * 0.125) top & bottom.
        CGFloat thickness = 1.0;
        CGFloat refSpan = (self.floorThickness > 4.0)
            ? self.floorThickness
            : ((orientation == DKOrientationBottom) ? rect.size.height : rect.size.width);
        CGFloat sepInset = ceil(refSpan * 0.125);
        CGFloat sepSpan = MAX(14.0, refSpan - 2.0 * sepInset);
        if (orientation == DKOrientationBottom) {
            CGFloat lineH = MIN(rect.size.height, sepSpan);
            CGFloat x = round((rect.size.width - thickness) * 0.5);
            CGFloat y = round((rect.size.height - lineH) * 0.5);
            self.separatorLineLayer.frame = CGRectMake(x, y, thickness, lineH);
        } else {
            CGFloat lineW = MIN(rect.size.width, sepSpan);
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
    CGFloat iconInset = MIN(inset, MIN(rect.size.width, rect.size.height) * 0.15);
    CGRect iconRect = CGRectInset(localBounds, iconInset, iconInset);
    if (!CGSizeEqualToSize(self.contentLayer.bounds.size, rect.size) ||
        _lastIconInset != iconInset || self.imageLayer.contentsScale != scale) {
        _lastIconInset = iconInset;
        self.contentLayer.frame = localBounds;
        if (_pixelSlot) [self layoutPixelSlot];
        self.imageLayer.contentsScale = scale;
        // Never set frame on a scaled merge target. It would cancel its zoom.
        self.imageLayer.bounds = (CGRect){CGPointZero, iconRect.size};
        self.imageLayer.position = CGPointMake(CGRectGetMidX(iconRect), CGRectGetMidY(iconRect));
        CGRect haloRect = CGRectInset(iconRect, -4.0, -4.0);
        self.mergeHaloLayer.frame = haloRect;
        self.mergeHaloLayer.cornerRadius = round(MIN(haloRect.size.width, haloRect.size.height) * 0.25);
        self.mergeHaloLayer.contentsScale = scale;
        if (_springOutline) [self layoutSpringOutline];
    }

    // Running process indicator dot centered neatly inside the floor's bottom/side margin
    // (distanceBottom is 7pt for <=47pt tiles, 10pt for >47pt tiles; keep dot well clear of the glass border)
    self.indicatorLayer.hidden = !self.showsIndicator;
    if (self.showsIndicator) {
        [self.indicatorLayer updateIndicatorForTileSize:baseTileSize darkAppearance:dark activeFrontmost:self.activeFrontmost
                                           orientation:orientation glassRipple:self.glassRipple finish:self.dockFinish];
        self.indicatorLayer.contentsScale = scale;
        CGFloat dotOffset = (baseTileSize > 127.0f) ? 4.0 : ((baseTileSize > 47.0f) ? 3.5 : 2.0);
        dotOffset += self.indicatorLift;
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
        CGRect progressRect = CGRectMake(px, py, pw, ph);
        if (!CGRectEqualToRect(self.progressLayer.frame, progressRect)) {
            self.progressLayer.frame = progressRect;
            [self.progressLayer setNeedsLayout];
        }
    }

    // Status label badge at top-right corner of icon (adapts to IconAppearance + Accessibility)
    if (!self.statusLabelLayer.hidden) {
        DKIconAppearanceMonitor *iconMon = DKIconAppearanceMonitor.sharedMonitor;
        NSWorkspace *ws = NSWorkspace.sharedWorkspace;
        [self.statusLabelLayer updateAppearanceForStyle:iconMon.style
                                              tintColor:iconMon.tintColor
                                         darkAppearance:dark
                                           highContrast:ws.accessibilityDisplayShouldIncreaseContrast
                                     reduceTransparency:ws.accessibilityDisplayShouldReduceTransparency];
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

@synthesize glassForegroundIcon = _glassForegroundIcon;

- (void)setGlassForegroundIcon:(NSImage *)image {
    if (_glassForegroundIcon == image) return;
    NSRect proposed = NSMakeRect(0.0, 0.0, 256.0, 256.0);
    CGImageRef cgImage = [image CGImageForProposedRect:&proposed context:nil hints:nil];
    if (cgImage) CGImageRetain(cgImage);
    if (_glassForegroundCGImage) CGImageRelease(_glassForegroundCGImage);
    _glassForegroundCGImage = cgImage;
    _glassForegroundIcon = image;
}

- (void)dealloc {
    if (_glassForegroundCGImage) CGImageRelease(_glassForegroundCGImage);
}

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
        _groupItems = @[];
        _groupStyle = DKAppGroupOpenStyleDefault;
        _festiveFinderEnabled = YES;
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
    t.recentsListType = record.recentsListType;
    t.smallSpacer = record.smallSpacer;
    t.pinned = record.pinned;
    t.groupItems = record.groupItems ?: @[];
    t.groupStyle = record.groupStyle;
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
    r.recentsListType = self.recentsListType;
    r.smallSpacer = self.smallSpacer;
    r.pinned = self.pinned;
    r.groupItems = self.groupItems ?: @[];
    r.groupStyle = self.groupStyle;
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

- (void)animateScaleFrom:(float)fromScale to:(float)toScale atMs:(double)nowMs durationMs:(double)durationMs {
    DKFloatAnimSetImmediate(&_scaleAnim, fromScale);
    DKFloatAnimAnimateTo(&_scaleAnim, toScale, nowMs, durationMs);
}

- (void)animateScaleTo:(float)toScale atMs:(double)nowMs durationMs:(double)durationMs {
    DKFloatAnimAnimateTo(&_scaleAnim, toScale, nowMs, durationMs);
}

- (void)setBlendImmediate:(float)blend {
    DKFloatAnimSetImmediate(&_blendAnim, blend);
}

- (void)animateBlendFrom:(float)fromBlend to:(float)toBlend atMs:(double)nowMs durationMs:(double)durationMs {
    DKFloatAnimSetImmediate(&_blendAnim, fromBlend);
    DKFloatAnimAnimateTo(&_blendAnim, toBlend, nowMs, durationMs);
}

- (void)animateBlendTo:(float)toBlend atMs:(double)nowMs durationMs:(double)durationMs {
    DKFloatAnimAnimateTo(&_blendAnim, toBlend, nowMs, durationMs);
}

- (void)setSqueezeImmediate:(float)squeeze {
    DKFloatAnimSetImmediate(&_squeezeAnim, squeeze);
}

- (void)animateSqueezeTo:(float)squeeze atMs:(double)nowMs durationMs:(double)durationMs {
    DKFloatAnimAnimateTo(&_squeezeAnim, squeeze, nowMs, durationMs);
}

- (void)beginUnpinnedLaunchAnimationAtMs:(double)nowMs {
    // Exact disassembly of -[DockBar handleDockEventAppLaunch:alreadyExists:appLaunch:context:] @ 0x10008dfd8:
    // scaleAnim 0.1f -> 1.0f over 350.0ms, blendAnim 0.0f -> 1.0f over 350.0ms.
    self.exiting = NO;
    [self setSqueezeImmediate:1.0f];
    if (NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) {
        [self setScaleImmediate:1.0f];
        [self setBlendImmediate:1.0f];
        return;
    }
    [self animateScaleFrom:DK_APP_LAUNCH_START_SCALE to:1.0f atMs:nowMs durationMs:DK_APP_LAUNCH_ANIM_MS];
    [self animateBlendFrom:0.0f to:1.0f atMs:nowMs durationMs:DK_APP_LAUNCH_ANIM_MS];
}

- (void)beginDeathCollapseAnimationAtMs:(double)nowMs {
    // Exact disassembly of -[DockBar handleDockEventAppDeath:context:] @ 0x10008e968 &
    // -[DockBar handleDockEventRecentFileTileRemoved:context:] @ 0x1000911f0:
    // scaleAnim -> 0.0f, blendAnim -> 0.0f, squeezeAnim -> 0.0f over 500.0ms.
    self.exiting = YES;
    self.running = NO;
    self.launching = NO;
    [self cancelBounceImmediately];
    if (NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) {
        [self setScaleImmediate:0.0f];
        [self setBlendImmediate:0.0f];
        [self setSqueezeImmediate:0.0f];
        return;
    }
    [self animateScaleTo:0.0f atMs:nowMs durationMs:DK_APP_DEATH_ANIM_MS];
    [self animateBlendTo:0.0f atMs:nowMs durationMs:DK_APP_DEATH_ANIM_MS];
    [self animateSqueezeTo:0.0f atMs:nowMs durationMs:DK_APP_DEATH_ANIM_MS];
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
        [bid isEqualToString:@"com.william.zapps"] ||
        [bid isEqualToString:@"com.apple.exposelauncher"] ||
        [bid isEqualToString:@"com.apple.finder"]) {
        return YES;
    }
    NSString *p = self.path;
    if (p.length > 0 &&
        ([p isEqualToString:@"/System/Applications/Apps.app"] ||
         [p isEqualToString:@"/System/Applications/Launchpad.app"] ||
         [p isEqualToString:@"/Applications/ZApps.app"] ||
         [p isEqualToString:@"/System/Applications/Mission Control.app"])) {
        return YES;
    }
    return NO;
}

#pragma mark - Icon Loading (Calendar, Trash, Stack Fan Thumbnail, App/File)

- (nullable NSImage *)renderStackPreviewForFolder:(NSString *)folderPath {
    NSInteger listType = self.recentsListType;
    NSError *err = nil;
    NSArray<NSURL *> *urls = listType > 0 ? [DKActions resolvedItemsForStackTile:self] : [NSFileManager.defaultManager
        contentsOfDirectoryAtURL:[NSURL fileURLWithPath:folderPath]
      includingPropertiesForKeys:@[NSURLCreationDateKey, NSURLContentModificationDateKey, NSURLAddedToDirectoryDateKey, NSURLIsHiddenKey]
                         options:NSDirectoryEnumerationSkipsHiddenFiles
                           error:&err];
    if (err || urls.count == 0) {
        if (listType > 0) return [NSImage imageNamed:NSImageNameFolder];
        return [DKIconAppearanceMonitor.sharedMonitor iconForFilePath:folderPath size:256.0 forGlassBackdrop:NO]
            ?: [NSWorkspace.sharedWorkspace iconForFile:folderPath];
    }

    // Sort matching tile.sortBy
    NSArray<NSURL *> *sorted = listType > 0 ? urls : [urls sortedArrayUsingComparator:^NSComparisonResult(NSURL *a, NSURL *b) {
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
        NSURL *url = sorted[i];
        NSImage *ic = url.isFileURL
            ? ([DKIconAppearanceMonitor.sharedMonitor iconForFilePath:url.path size:256.0 forGlassBackdrop:NO]
                ?: [NSWorkspace.sharedWorkspace iconForFile:url.path])
            : [NSImage imageNamed:NSImageNameNetwork];
        if (ic) [topURLs addObject:url];
        if (ic) [icons addObject:ic];
    }
    if (icons.count == 0) {
        if (listType > 0) return [NSImage imageNamed:NSImageNameFolder];
        return [DKIconAppearanceMonitor.sharedMonitor iconForFilePath:folderPath size:256.0 forGlassBackdrop:NO]
            ?: [NSWorkspace.sharedWorkspace iconForFile:folderPath];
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
    if (listType > 0) return composeFan(icons);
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
    if (self.bundleIdentifier.length > 0) {
        NSURL *u = [NSWorkspace.sharedWorkspace URLForApplicationWithBundleIdentifier:self.bundleIdentifier];
        if (u) {
            NSImage *styledBadge = [DKIconAppearanceMonitor.sharedMonitor iconForFilePath:u.path size:128.0 forGlassBackdrop:NO];
            if (styledBadge) badge = styledBadge;
            else if (!badge) badge = [NSWorkspace.sharedWorkspace iconForFile:u.path];
        }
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

#pragma mark - Festive Christmas Finder Icon (Santa Hat + Knitted Christmas Scarf)

+ (NSImage *)renderFestiveFinderIconFromBase:(NSImage *)baseIcon {
    const CGFloat dim = 256.0;
    return [NSImage imageWithSize:NSMakeSize(dim, dim) flipped:NO drawingHandler:^BOOL(NSRect dst) {
        (void)dst;
        NSGraphicsContext.currentContext.imageInterpolation = NSImageInterpolationHigh;
        CGFloat s = dim;

        // 1. Draw the authentic macOS Finder icon centered (slightly tucked so hat & scarf frame naturally)
        NSRect iconRect = NSMakeRect(s * 0.015, s * 0.01, s * 0.97, s * 0.97);
        [baseIcon drawInRect:iconRect fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1.0];

        // Exact Finder squircle body clip (measured from Finder.app 512px render: inset ~10%, radius ~18%)
        NSRect bodyRect = NSMakeRect(iconRect.origin.x + iconRect.size.width * 0.098,
                                     iconRect.origin.y + iconRect.size.height * 0.098,
                                     iconRect.size.width * 0.804,
                                     iconRect.size.height * 0.804);
        NSBezierPath *bodyClip = [NSBezierPath bezierPathWithRoundedRect:bodyRect
                                                                 xRadius:bodyRect.size.width * 0.228
                                                                 yRadius:bodyRect.size.height * 0.228];

        // =========================================================================
        // 2. COZY KNITTED CHRISTMAS SCARF wrapped across Finder's chin/collar
        //    (Positioned safely below Finder's smile at y ~ 0.285 so the smile beams!)
        // =========================================================================
        [NSGraphicsContext saveGraphicsState];
        [bodyClip addClip];

        // Curved horizontal wrap band following Finder's lower cheek/chin contour
        NSBezierPath *scarfBand = [NSBezierPath bezierPath];
        [scarfBand moveToPoint:NSMakePoint(s * 0.06, s * 0.250)];
        [scarfBand curveToPoint:NSMakePoint(s * 0.94, s * 0.250)
                  controlPoint1:NSMakePoint(s * 0.34, s * 0.195)
                  controlPoint2:NSMakePoint(s * 0.66, s * 0.195)];
        [scarfBand lineToPoint:NSMakePoint(s * 0.94, s * 0.070)];
        [scarfBand curveToPoint:NSMakePoint(s * 0.06, s * 0.070)
                  controlPoint1:NSMakePoint(s * 0.66, s * 0.035)
                  controlPoint2:NSMakePoint(s * 0.34, s * 0.035)];
        [scarfBand closePath];

        // Soft ambient shadow cast onto Finder's blue/white lower face right above the scarf
        [NSGraphicsContext saveGraphicsState];
        NSShadow *scarfShadow = [[NSShadow alloc] init];
        scarfShadow.shadowColor = [NSColor colorWithSRGBRed:0.04 green:0.10 blue:0.22 alpha:0.34];
        scarfShadow.shadowOffset = NSMakeSize(0.0, s * 0.012);
        scarfShadow.shadowBlurRadius = s * 0.028;
        [scarfShadow set];
        [[NSColor colorWithSRGBRed:0.78 green:0.11 blue:0.16 alpha:1.0] setFill];
        [scarfBand fill];
        [NSGraphicsContext restoreGraphicsState];

        // Rich ruby wool base gradient + knit stripes clipped inside the scarf band
        [NSGraphicsContext saveGraphicsState];
        [scarfBand addClip];

        NSGradient *scarfBaseGrad = [[NSGradient alloc] initWithColorsAndLocations:
            [NSColor colorWithSRGBRed:0.64 green:0.07 blue:0.12 alpha:1.0], 0.0,
            [NSColor colorWithSRGBRed:0.86 green:0.14 blue:0.19 alpha:1.0], 0.36,
            [NSColor colorWithSRGBRed:0.92 green:0.20 blue:0.24 alpha:1.0], 0.54,
            [NSColor colorWithSRGBRed:0.78 green:0.11 blue:0.16 alpha:1.0], 0.80,
            [NSColor colorWithSRGBRed:0.56 green:0.06 blue:0.10 alpha:1.0], 1.0,
            nil];
        [scarfBaseGrad drawInRect:NSMakeRect(s * 0.08, s * 0.06, s * 0.84, s * 0.22) angle:0.0];

        // Holiday cream & forest pine woven stripes following the curved wrap
        void (^drawCurvedStripe)(CGFloat yTop, CGFloat thickness, NSColor *col) = ^(CGFloat yTop, CGFloat thickness, NSColor *col) {
            NSBezierPath *st = [NSBezierPath bezierPath];
            [st moveToPoint:NSMakePoint(s * 0.06, s * yTop)];
            [st curveToPoint:NSMakePoint(s * 0.94, s * yTop)
               controlPoint1:NSMakePoint(s * 0.34, s * (yTop - 0.052))
               controlPoint2:NSMakePoint(s * 0.66, s * (yTop - 0.052))];
            st.lineWidth = s * thickness;
            st.lineCapStyle = NSLineCapStyleButt;
            [col setStroke];
            [st stroke];
        };

        drawCurvedStripe(0.214, 0.020, [NSColor colorWithSRGBRed:0.99 green:0.96 blue:0.90 alpha:0.94]);
        drawCurvedStripe(0.184, 0.026, [NSColor colorWithSRGBRed:0.11 green:0.46 blue:0.25 alpha:0.94]);
        drawCurvedStripe(0.154, 0.018, [NSColor colorWithSRGBRed:0.99 green:0.96 blue:0.90 alpha:0.92]);

        // Delicate knit ribbing texture lines for authentic woven wool warmth
        for (CGFloat rx = 0.11; rx <= 0.89; rx += 0.026) {
            NSBezierPath *rib = [NSBezierPath bezierPath];
            [rib moveToPoint:NSMakePoint(s * rx, s * 0.08)];
            [rib lineToPoint:NSMakePoint(s * (rx + 0.012), s * 0.26)];
            rib.lineWidth = s * 0.0045;
            [[NSColor colorWithWhite:0.0 alpha:0.09] setStroke];
            [rib stroke];
        }

        // Top soft specular sheen along the upper rolled collar of the scarf
        drawCurvedStripe(0.244, 0.014, [NSColor colorWithWhite:1.0 alpha:0.24]);
        // Bottom cylindrical shading along the lower chin edge
        drawCurvedStripe(0.108, 0.030, [NSColor colorWithWhite:0.0 alpha:0.18]);
        [NSGraphicsContext restoreGraphicsState];
        [NSGraphicsContext restoreGraphicsState];

        // Draped front scarf knot & overlapping tails on the lower-right side (extending slightly over squircle!)
        // Back draped tail
        [NSGraphicsContext saveGraphicsState];
        NSShadow *tailShadow = [[NSShadow alloc] init];
        tailShadow.shadowColor = [NSColor colorWithWhite:0.0 alpha:0.30];
        tailShadow.shadowOffset = NSMakeSize(0.0, -s * 0.012);
        tailShadow.shadowBlurRadius = s * 0.024;
        [tailShadow set];

        NSBezierPath *backTail = [NSBezierPath bezierPath];
        [backTail moveToPoint:NSMakePoint(s * 0.65, s * 0.195)];
        [backTail curveToPoint:NSMakePoint(s * 0.77, s * 0.045)
                 controlPoint1:NSMakePoint(s * 0.71, s * 0.145)
                 controlPoint2:NSMakePoint(s * 0.75, s * 0.095)];
        [backTail lineToPoint:NSMakePoint(s * 0.64, s * 0.032)];
        [backTail curveToPoint:NSMakePoint(s * 0.58, s * 0.175)
                 controlPoint1:NSMakePoint(s * 0.62, s * 0.085)
                 controlPoint2:NSMakePoint(s * 0.59, s * 0.130)];
        [backTail closePath];
        [[NSColor colorWithSRGBRed:0.70 green:0.08 blue:0.13 alpha:1.0] setFill];
        [backTail fill];
        [NSGraphicsContext restoreGraphicsState];

        // Cream fringe tassels at bottom of back tail
        for (int f = 0; f < 5; ++f) {
            CGFloat t = (CGFloat)f / 4.0;
            CGFloat fx = s * (0.648 + t * 0.112);
            CGFloat fy = s * (0.036 + t * 0.011);
            NSBezierPath *fr = [NSBezierPath bezierPath];
            [fr moveToPoint:NSMakePoint(fx, fy)];
            [fr lineToPoint:NSMakePoint(fx + s * 0.008, fy - s * 0.025)];
            fr.lineWidth = s * 0.011;
            fr.lineCapStyle = NSLineCapStyleRound;
            [[NSColor colorWithSRGBRed:0.98 green:0.94 blue:0.86 alpha:0.96] setStroke];
            [fr stroke];
        }

        // Front draped tail (brighter crimson + cream/green cuff band)
        [NSGraphicsContext saveGraphicsState];
        [tailShadow set];
        NSBezierPath *frontTail = [NSBezierPath bezierPath];
        [frontTail moveToPoint:NSMakePoint(s * 0.60, s * 0.205)];
        [frontTail curveToPoint:NSMakePoint(s * 0.685, s * 0.042)
                  controlPoint1:NSMakePoint(s * 0.66, s * 0.155)
                  controlPoint2:NSMakePoint(s * 0.685, s * 0.095)];
        [frontTail lineToPoint:NSMakePoint(s * 0.545, s * 0.046)];
        [frontTail curveToPoint:NSMakePoint(s * 0.515, s * 0.195)
                  controlPoint1:NSMakePoint(s * 0.538, s * 0.100)
                  controlPoint2:NSMakePoint(s * 0.515, s * 0.150)];
        [frontTail closePath];

        NSGradient *tailGrad = [[NSGradient alloc] initWithStartingColor:[NSColor colorWithSRGBRed:0.91 green:0.18 blue:0.23 alpha:1.0]
                                                             endingColor:[NSColor colorWithSRGBRed:0.70 green:0.08 blue:0.13 alpha:1.0]];
        [tailGrad drawInBezierPath:frontTail angle:-75.0];
        [NSGraphicsContext restoreGraphicsState];

        // Stripe details on front tail
        [NSGraphicsContext saveGraphicsState];
        [frontTail addClip];
        NSBezierPath *ftGreen = [NSBezierPath bezierPath];
        [ftGreen moveToPoint:NSMakePoint(s * 0.53, s * 0.092)];
        [ftGreen lineToPoint:NSMakePoint(s * 0.70, s * 0.086)];
        ftGreen.lineWidth = s * 0.022;
        [[NSColor colorWithSRGBRed:0.12 green:0.48 blue:0.26 alpha:0.95] setStroke];
        [ftGreen stroke];

        NSBezierPath *ftCream = [NSBezierPath bezierPath];
        [ftCream moveToPoint:NSMakePoint(s * 0.53, s * 0.068)];
        [ftCream lineToPoint:NSMakePoint(s * 0.70, s * 0.062)];
        ftCream.lineWidth = s * 0.012;
        [[NSColor colorWithSRGBRed:0.99 green:0.96 blue:0.90 alpha:0.95] setStroke];
        [ftCream stroke];
        [NSGraphicsContext restoreGraphicsState];

        // Cream fringe tassels on front tail
        for (int f = 0; f < 5; ++f) {
            CGFloat t = (CGFloat)f / 4.0;
            CGFloat fx = s * (0.554 + t * 0.122);
            CGFloat fy = s * (0.046 - t * 0.004);
            NSBezierPath *fr = [NSBezierPath bezierPath];
            [fr moveToPoint:NSMakePoint(fx, fy)];
            [fr lineToPoint:NSMakePoint(fx + s * 0.004, fy - s * 0.028)];
            fr.lineWidth = s * 0.012;
            fr.lineCapStyle = NSLineCapStyleRound;
            [[NSColor colorWithSRGBRed:0.99 green:0.96 blue:0.90 alpha:0.98] setStroke];
            [fr stroke];
        }

        // Dimensional folded scarf knot resting over the tail join
        [NSGraphicsContext saveGraphicsState];
        NSShadow *knotShadow = [[NSShadow alloc] init];
        knotShadow.shadowColor = [NSColor colorWithWhite:0.0 alpha:0.32];
        knotShadow.shadowOffset = NSMakeSize(0.0, -s * 0.010);
        knotShadow.shadowBlurRadius = s * 0.020;
        [knotShadow set];
        NSBezierPath *knot = [NSBezierPath bezierPathWithRoundedRect:NSMakeRect(s * 0.515, s * 0.145, s * 0.155, s * 0.095)
                                                             xRadius:s * 0.044
                                                             yRadius:s * 0.044];
        NSGradient *knotGrad = [[NSGradient alloc] initWithStartingColor:[NSColor colorWithSRGBRed:0.95 green:0.23 blue:0.27 alpha:1.0]
                                                             endingColor:[NSColor colorWithSRGBRed:0.72 green:0.09 blue:0.14 alpha:1.0]];
        [knotGrad drawInBezierPath:knot angle:-65.0];
        [NSGraphicsContext restoreGraphicsState];

        knot.lineWidth = s * 0.006;
        [[NSColor colorWithWhite:1.0 alpha:0.20] setStroke];
        [knot stroke];

        // =========================================================================
        // 3. PLUSH TILTED SANTA HAT perched jauntily across Finder's top crown
        //    (Velvet red sweeping body, fluffy shearling fur cuff, dimensional pom-pom)
        // =========================================================================

        // Soft cast shadow on Finder's upper forehead directly under the white fur cuff
        [NSGraphicsContext saveGraphicsState];
        [bodyClip addClip];
        NSBezierPath *browShadow = [NSBezierPath bezierPath];
        [browShadow moveToPoint:NSMakePoint(s * 0.11, s * 0.805)];
        [browShadow curveToPoint:NSMakePoint(s * 0.87, s * 0.780)
                   controlPoint1:NSMakePoint(s * 0.36, s * 0.845)
                   controlPoint2:NSMakePoint(s * 0.65, s * 0.835)];
        browShadow.lineWidth = s * 0.055;
        browShadow.lineCapStyle = NSLineCapStyleRound;
        [[NSColor colorWithSRGBRed:0.02 green:0.14 blue:0.30 alpha:0.26] setStroke];
        [browShadow stroke];
        [NSGraphicsContext restoreGraphicsState];

        // Drooping Santa Hat velvet red cone sweeping up from left brow and curving gracefully down the right edge
        [NSGraphicsContext saveGraphicsState];
        NSShadow *hatShadow = [[NSShadow alloc] init];
        hatShadow.shadowColor = [NSColor colorWithWhite:0.0 alpha:0.30];
        hatShadow.shadowOffset = NSMakeSize(0.0, -s * 0.015);
        hatShadow.shadowBlurRadius = s * 0.030;
        [hatShadow set];

        NSBezierPath *hatBody = [NSBezierPath bezierPath];
        [hatBody moveToPoint:NSMakePoint(s * 0.16, s * 0.845)];
        // Smooth tall dome arc rising to peak near top-center-left and sweeping gracefully to drooping right tip
        [hatBody curveToPoint:NSMakePoint(s * 0.56, s * 0.992)
                controlPoint1:NSMakePoint(s * 0.20, s * 0.965)
                controlPoint2:NSMakePoint(s * 0.38, s * 1.005)];
        [hatBody curveToPoint:NSMakePoint(s * 0.915, s * 0.755)
                controlPoint1:NSMakePoint(s * 0.76, s * 0.978)
                controlPoint2:NSMakePoint(s * 0.92, s * 0.885)];
        // Inner curved fold back into the right side of the fur cuff
        [hatBody curveToPoint:NSMakePoint(s * 0.785, s * 0.820)
                controlPoint1:NSMakePoint(s * 0.865, s * 0.745)
                controlPoint2:NSMakePoint(s * 0.820, s * 0.785)];
        [hatBody lineToPoint:NSMakePoint(s * 0.16, s * 0.845)];
        [hatBody closePath];

        NSGradient *hatVelvetGrad = [[NSGradient alloc] initWithColorsAndLocations:
            [NSColor colorWithSRGBRed:0.96 green:0.24 blue:0.28 alpha:1.0], 0.0,
            [NSColor colorWithSRGBRed:0.86 green:0.13 blue:0.18 alpha:1.0], 0.45,
            [NSColor colorWithSRGBRed:0.68 green:0.07 blue:0.12 alpha:1.0], 0.85,
            [NSColor colorWithSRGBRed:0.52 green:0.04 blue:0.09 alpha:1.0], 1.0,
            nil];
        [hatVelvetGrad drawInBezierPath:hatBody angle:-58.0];
        [NSGraphicsContext restoreGraphicsState];

        // Subtle sunlit velvet highlight crest along the top-left crown of the hat
        [NSGraphicsContext saveGraphicsState];
        [hatBody addClip];
        NSBezierPath *hatHighlight = [NSBezierPath bezierPath];
        [hatHighlight moveToPoint:NSMakePoint(s * 0.24, s * 0.895)];
        [hatHighlight curveToPoint:NSMakePoint(s * 0.65, s * 0.955)
                     controlPoint1:NSMakePoint(s * 0.34, s * 0.968)
                     controlPoint2:NSMakePoint(s * 0.50, s * 0.978)];
        hatHighlight.lineWidth = s * 0.032;
        hatHighlight.lineCapStyle = NSLineCapStyleRound;
        [[NSColor colorWithSRGBRed:1.0 green:0.62 blue:0.60 alpha:0.28] setStroke];
        [hatHighlight stroke];

        // Soft velvet crease fold shadow where the tip droops over the right shoulder
        NSBezierPath *hatFold = [NSBezierPath bezierPath];
        [hatFold moveToPoint:NSMakePoint(s * 0.66, s * 0.875)];
        [hatFold curveToPoint:NSMakePoint(s * 0.84, s * 0.785)
                controlPoint1:NSMakePoint(s * 0.75, s * 0.875)
                controlPoint2:NSMakePoint(s * 0.81, s * 0.835)];
        hatFold.lineWidth = s * 0.028;
        hatFold.lineCapStyle = NSLineCapStyleRound;
        [[NSColor colorWithSRGBRed:0.38 green:0.02 blue:0.06 alpha:0.35] setStroke];
        [hatFold stroke];
        [NSGraphicsContext restoreGraphicsState];

        // Fluffy dimensional white shearling fur cuff hugging Finder's brow
        [NSGraphicsContext saveGraphicsState];
        NSShadow *furShadow = [[NSShadow alloc] init];
        furShadow.shadowColor = [NSColor colorWithWhite:0.0 alpha:0.24];
        furShadow.shadowOffset = NSMakeSize(0.0, -s * 0.012);
        furShadow.shadowBlurRadius = s * 0.024;
        [furShadow set];

        // Build organic cloud-soft scalloped fur cuff from overlapping circles along the curved brow arch
        NSBezierPath *furCuff = [NSBezierPath bezierPath];
        const int puffCount = 11;
        for (int i = 0; i < puffCount; ++i) {
            CGFloat t = (CGFloat)i / (CGFloat)(puffCount - 1);
            CGFloat px = s * (0.145 + t * 0.690);
            CGFloat arch = sin(t * M_PI) * 0.032;
            CGFloat py = s * (0.832 + arch - t * 0.022);
            CGFloat pr = s * (0.044 + sin(t * M_PI) * 0.012 + ((i % 2 == 0) ? 0.004 : -0.002));
            [furCuff appendBezierPathWithOvalInRect:NSMakeRect(px - pr, py - pr, pr * 2.0, pr * 2.0)];
        }
        NSGradient *furGrad = [[NSGradient alloc] initWithColorsAndLocations:
            [NSColor colorWithSRGBRed:1.00 green:1.00 blue:1.00 alpha:1.0], 0.0,
            [NSColor colorWithSRGBRed:0.96 green:0.97 blue:0.99 alpha:1.0], 0.58,
            [NSColor colorWithSRGBRed:0.86 green:0.89 blue:0.94 alpha:1.0], 1.0,
            nil];
        [furGrad drawInBezierPath:furCuff angle:-85.0];
        [NSGraphicsContext restoreGraphicsState];

        // Soft snowy top highlight along fur rim
        [NSGraphicsContext saveGraphicsState];
        [furCuff addClip];
        NSBezierPath *furRim = [NSBezierPath bezierPath];
        [furRim moveToPoint:NSMakePoint(s * 0.14, s * 0.875)];
        [furRim curveToPoint:NSMakePoint(s * 0.84, s * 0.855)
               controlPoint1:NSMakePoint(s * 0.38, s * 0.915)
               controlPoint2:NSMakePoint(s * 0.62, s * 0.905)];
        furRim.lineWidth = s * 0.020;
        [[NSColor colorWithWhite:1.0 alpha:0.65] setStroke];
        [furRim stroke];
        [NSGraphicsContext restoreGraphicsState];

        // Plump 3D snowy pom-pom at the drooping right tip
        CGFloat pomR = s * 0.068;
        CGFloat pomCX = s * 0.905;
        CGFloat pomCY = s * 0.728;
        NSRect pomRect = NSMakeRect(pomCX - pomR, pomCY - pomR, pomR * 2.0, pomR * 2.0);
        [NSGraphicsContext saveGraphicsState];
        NSShadow *pomShadow = [[NSShadow alloc] init];
        pomShadow.shadowColor = [NSColor colorWithWhite:0.0 alpha:0.28];
        pomShadow.shadowOffset = NSMakeSize(-s * 0.006, -s * 0.012);
        pomShadow.shadowBlurRadius = s * 0.022;
        [pomShadow set];
        NSBezierPath *pomPath = [NSBezierPath bezierPathWithOvalInRect:pomRect];
        NSGradient *pomGrad = [[NSGradient alloc] initWithColorsAndLocations:
            [NSColor colorWithSRGBRed:1.00 green:1.00 blue:1.00 alpha:1.0], 0.0,
            [NSColor colorWithSRGBRed:0.95 green:0.97 blue:0.99 alpha:1.0], 0.55,
            [NSColor colorWithSRGBRed:0.82 green:0.86 blue:0.92 alpha:1.0], 1.0,
            nil];
        [pomGrad drawInBezierPath:pomPath relativeCenterPosition:NSMakePoint(-0.28, 0.30)];
        [NSGraphicsContext restoreGraphicsState];

        return YES;
    }];
}

#pragma mark - Crisp Retina Liquid Glass 2x2 App Group Dock Icon

static CGImageRef _Nullable DKTileHighResCGImageForRecord(DKTileRecord *rec, CGFloat pxSize) {
    NSImage *appIcon = nil;
    DKIconAppearanceMonitor *iconMon = DKIconAppearanceMonitor.sharedMonitor;
    if ([rec.bundleIdentifier isEqualToString:@"com.apple.iCal"]) {
        appIcon = [DKTrashMonitor calendarIconForDate:NSDate.date size:pxSize];
    } else if ([rec.bundleIdentifier isEqualToString:@"com.apple.clock"]) {
        appIcon = [DKTrashMonitor clockIconForDate:NSDate.date size:pxSize darkAppearance:YES];
    } else if (rec.path.length > 0 && [NSFileManager.defaultManager fileExistsAtPath:rec.path]) {
        CGImageRef styledCG = [iconMon copyCGImageForFilePath:rec.path size:pxSize forGlassBackdrop:NO];
        if (styledCG) return styledCG;
        appIcon = [NSWorkspace.sharedWorkspace iconForFile:rec.path];
    } else if (rec.bundleIdentifier.length > 0) {
        NSURL *u = [NSWorkspace.sharedWorkspace URLForApplicationWithBundleIdentifier:rec.bundleIdentifier];
        if (u) {
            CGImageRef styledCG = [iconMon copyCGImageForFilePath:u.path size:pxSize forGlassBackdrop:NO];
            if (styledCG) return styledCG;
            appIcon = [NSWorkspace.sharedWorkspace iconForFile:u.path];
        }
    }
    if (!appIcon) appIcon = [NSImage imageNamed:NSImageNameApplicationIcon];
    if (!appIcon) return NULL;

    // Request an explicit high-resolution representation (256px) instead of NSWorkspace's default 32pt rep
    NSRect proposed = NSMakeRect(0.0, 0.0, pxSize, pxSize);
    CGImageRef cg = [appIcon CGImageForProposedRect:&proposed
                                            context:nil
                                              hints:@{ NSImageHintInterpolation: @(NSImageInterpolationHigh) }];
    if (cg && CGImageGetWidth(cg) >= (size_t)(pxSize * 0.5)) {
        CGImageRetain(cg);
        return cg;
    }

    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
                                                                    pixelsWide:(NSInteger)pxSize
                                                                    pixelsHigh:(NSInteger)pxSize
                                                                 bitsPerSample:8
                                                               samplesPerPixel:4
                                                                      hasAlpha:YES
                                                                      isPlanar:NO
                                                                colorSpaceName:NSCalibratedRGBColorSpace
                                                                   bytesPerRow:0
                                                                  bitsPerPixel:0];
    if (!rep) return NULL;
    NSGraphicsContext *gc = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
    [NSGraphicsContext saveGraphicsState];
    [NSGraphicsContext setCurrentContext:gc];
    gc.imageInterpolation = NSImageInterpolationHigh;
    [appIcon drawInRect:NSMakeRect(0.0, 0.0, pxSize, pxSize)
               fromRect:NSZeroRect
              operation:NSCompositingOperationSourceOver
               fraction:1.0];
    [NSGraphicsContext restoreGraphicsState];
    CGImageRef out = rep.CGImage;
    if (out) CGImageRetain(out);
    return out;
}

+ (NSImage *)renderAppGroupIconForItems:(NSArray<DKTileRecord *> *)items darkAppearance:(BOOL)dark {
    return [self renderAppGroupIconForItems:items darkAppearance:dark includeGlassBackdrop:YES];
}

+ (NSImage *)renderAppGroupIconForItems:(NSArray<DKTileRecord *> *)items
                         darkAppearance:(BOOL)dark
                   includeGlassBackdrop:(BOOL)includeBackdrop {
    // True 512x512 pixel Retina backing displayed at 256x256pt so 2x2 mini-icons stay razor-sharp
    const CGFloat px = 512.0;
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
                                                                    pixelsWide:(NSInteger)px
                                                                    pixelsHigh:(NSInteger)px
                                                                 bitsPerSample:8
                                                               samplesPerPixel:4
                                                                      hasAlpha:YES
                                                                      isPlanar:NO
                                                                colorSpaceName:NSCalibratedRGBColorSpace
                                                                   bytesPerRow:0
                                                                  bitsPerPixel:0];
    if (!rep) {
        return [NSImage imageNamed:NSImageNameFolder];
    }

    NSGraphicsContext *gc = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
    [NSGraphicsContext saveGraphicsState];
    [NSGraphicsContext setCurrentContext:gc];
    gc.imageInterpolation = NSImageInterpolationHigh;
    CGContextRef ctx = gc.CGContext;
    CGContextSetShouldAntialias(ctx, true);
    CGContextSetAllowsAntialiasing(ctx, true);

    // Exact Apple macOS 824/1024 Dock icon squircle footprint (412x412 inside 512x512, cornerR = 94px)
    CGRect pocketRect = CGRectMake(50.0, 50.0, px - 100.0, px - 100.0);
    CGFloat cornerR = 94.0;
    NSBezierPath *pocket = [NSBezierPath bezierPathWithRoundedRect:NSRectFromCGRect(pocketRect)
                                                           xRadius:cornerR
                                                           yRadius:cornerR];

    if (includeBackdrop) {
        // Grounded soft ambient shadow behind the Liquid Glass squircle (used for Settings/drag ghost/fallback)
        [NSGraphicsContext saveGraphicsState];
        NSShadow *sh = [[NSShadow alloc] init];
        sh.shadowColor = [NSColor colorWithWhite:0.0 alpha:dark ? 0.44 : 0.22];
        sh.shadowOffset = NSMakeSize(0.0, -8.0);
        sh.shadowBlurRadius = 22.0;
        [sh set];

        // Airy, neutral crystalline Liquid Glass body (ZERO muddy grey tint, ZERO fake curved Aqua sheen!)
        NSGradient *glassFill = nil;
        if (dark) {
            glassFill = [[NSGradient alloc] initWithColorsAndLocations:
                [NSColor colorWithSRGBRed:0.96 green:0.98 blue:1.00 alpha:0.20], 0.0,
                [NSColor colorWithSRGBRed:0.74 green:0.82 blue:0.96 alpha:0.11], 0.50,
                [NSColor colorWithSRGBRed:0.90 green:0.95 blue:1.00 alpha:0.18], 1.0,
                nil];
        } else {
            glassFill = [[NSGradient alloc] initWithColorsAndLocations:
                [NSColor colorWithSRGBRed:1.00 green:1.00 blue:1.00 alpha:0.62], 0.0,
                [NSColor colorWithSRGBRed:0.88 green:0.93 blue:1.00 alpha:0.42], 0.50,
                [NSColor colorWithSRGBRed:0.96 green:0.98 blue:1.00 alpha:0.56], 1.0,
                nil];
        }
        [glassFill drawInBezierPath:pocket angle:-45.0];
        [NSGraphicsContext restoreGraphicsState];
    }

    [NSGraphicsContext saveGraphicsState];
    [pocket addClip];
    if (includeBackdrop) {
        NSBezierPath *innerGlowPath = [NSBezierPath bezierPathWithRoundedRect:NSRectFromCGRect(CGRectInset(pocketRect, 4.0, 4.0))
                                                                      xRadius:cornerR - 4.0
                                                                      yRadius:cornerR - 4.0];
        innerGlowPath.lineWidth = 7.0;
        [[NSColor colorWithWhite:1.0 alpha:dark ? 0.14 : 0.28] setStroke];
        [innerGlowPath stroke];
    }

    // Razor-sharp 2x2 miniature grid of up to the first 4 apps (256px CGImage per app!)
    // Accounts for Apple's baked ~10% .icns icon margin so the 4 icons fill the squircle cleanly.
    NSUInteger count = MIN((NSUInteger)4, items.count);
    CGFloat pad = 22.0;
    CGFloat gap = 4.0;
    CGFloat innerW = pocketRect.size.width - 2.0 * pad;
    CGFloat cellSz = floor((innerW - gap) * 0.5);

    for (NSUInteger i = 0; i < count; ++i) {
        CGImageRef cgIcon = DKTileHighResCGImageForRecord(items[i], 256.0);
        if (!cgIcon) continue;

        NSUInteger col = i % 2;
        NSUInteger row = i / 2; // 0 = top row, 1 = bottom row
        CGFloat cx = pocketRect.origin.x + pad + col * (cellSz + gap);
        CGFloat cy = CGRectGetMaxY(pocketRect) - pad - (row + 1) * cellSz - row * gap;
        CGRect cellRect = CGRectMake(cx, cy, cellSz, cellSz);

        CGContextSaveGState(ctx);
        CGContextSetShadowWithColor(ctx, CGSizeMake(0.0, -5.0), 10.0, [NSColor colorWithWhite:0.0 alpha:0.28].CGColor);
        CGContextSetInterpolationQuality(ctx, kCGInterpolationHigh);
        CGContextDrawImage(ctx, cellRect, cgIcon);
        CGContextRestoreGState(ctx);
        CGImageRelease(cgIcon);
    }
    [NSGraphicsContext restoreGraphicsState];

    if (includeBackdrop) {
        // Authentic 4-stop diagonal Liquid Glass specular rim (bright top-left & bottom-right prism catch-light)
        CGContextSaveGState(ctx);
        CGFloat rimW = 3.5;
        CGRect rimRect = CGRectInset(pocketRect, rimW * 0.5, rimW * 0.5);
        CGPathRef rimPath = CGPathCreateWithRoundedRect(rimRect, cornerR - rimW * 0.5, cornerR - rimW * 0.5, NULL);
        CGContextAddPath(ctx, rimPath);
        CGContextSetLineWidth(ctx, rimW);
        CGContextReplacePathWithStrokedPath(ctx);
        CGContextClip(ctx);
        CGPathRelease(rimPath);

        CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
        CGFloat locs[4] = { 0.0, 0.34, 0.66, 1.0 };
        NSArray *rimColors = @[
            (__bridge id)[NSColor colorWithWhite:1.0 alpha:dark ? 0.72 : 0.94].CGColor,
            (__bridge id)[NSColor colorWithWhite:1.0 alpha:dark ? 0.16 : 0.28].CGColor,
            (__bridge id)[NSColor colorWithWhite:1.0 alpha:dark ? 0.10 : 0.20].CGColor,
            (__bridge id)[NSColor colorWithWhite:1.0 alpha:dark ? 0.52 : 0.78].CGColor,
        ];
        CGGradientRef rimGrad = CGGradientCreateWithColors(cs, (__bridge CFArrayRef)rimColors, locs);
        CGContextDrawLinearGradient(ctx,
                                    rimGrad,
                                    CGPointMake(CGRectGetMinX(pocketRect), CGRectGetMaxY(pocketRect)),
                                    CGPointMake(CGRectGetMaxX(pocketRect), CGRectGetMinY(pocketRect)),
                                    0);
        CGGradientRelease(rimGrad);
        CGColorSpaceRelease(cs);
        CGContextRestoreGState(ctx);
    }

    [NSGraphicsContext restoreGraphicsState];

    NSImage *img = [[NSImage alloc] initWithSize:NSMakeSize(256.0, 256.0)];
    [img addRepresentation:rep];
    return img;
}

+ (NSImage *)renderBrokenTileIconForDarkAppearance:(BOOL)dark {
    // Mirrors DOCKFileTile convertToBroken (0x10004581c): translucent frosted squircle with bold '?'
    const CGFloat dim = 256.0;
    return [NSImage imageWithSize:NSMakeSize(dim, dim) flipped:NO drawingHandler:^BOOL(NSRect dst) {
        (void)dst;
        CGFloat pad = dim * 0.11;
        NSRect card = NSMakeRect(pad, pad, dim - 2.0 * pad, dim - 2.0 * pad);
        CGFloat r = card.size.width * 0.225;
        NSBezierPath *path = [NSBezierPath bezierPathWithRoundedRect:card xRadius:r yRadius:r];

        [NSGraphicsContext saveGraphicsState];
        NSShadow *sh = [[NSShadow alloc] init];
        sh.shadowColor = [NSColor colorWithWhite:0.0 alpha:0.25];
        sh.shadowOffset = NSMakeSize(0.0, -4.0);
        sh.shadowBlurRadius = 10.0;
        [sh set];
        [(dark ? [NSColor colorWithWhite:0.30 alpha:0.62] : [NSColor colorWithWhite:0.86 alpha:0.74]) setFill];
        [path fill];
        [NSGraphicsContext restoreGraphicsState];

        path.lineWidth = 3.0;
        [(dark ? [NSColor colorWithWhite:1.0 alpha:0.30] : [NSColor colorWithWhite:0.0 alpha:0.18]) setStroke];
        [path stroke];

        NSMutableParagraphStyle *para = [[NSMutableParagraphStyle alloc] init];
        para.alignment = NSTextAlignmentCenter;
        NSDictionary *attrs = @{
            NSFontAttributeName: [NSFont systemFontOfSize:card.size.height * 0.62 weight:NSFontWeightBold],
            NSForegroundColorAttributeName: dark ? [NSColor colorWithWhite:1.0 alpha:0.88] : [NSColor colorWithWhite:0.16 alpha:0.84],
            NSParagraphStyleAttributeName: para,
        };
        NSString *q = @"?";
        NSSize sz = [q sizeWithAttributes:attrs];
        [q drawInRect:NSMakeRect(card.origin.x, NSMidY(card) - sz.height * 0.54, card.size.width, sz.height) withAttributes:attrs];
        return YES;
    }];
}

- (void)refreshIconForDarkAppearance:(BOOL)dark trashFull:(BOOL)trashFull {
    NSImage *img = nil;
    self.glassForegroundIcon = nil;
    DKIconAppearanceMonitor *iconMon = DKIconAppearanceMonitor.sharedMonitor;
    if (self.kind == DKTileKindSeparator || self.kind == DKTileKindRecentSeparator || self.kind == DKTileKindSpacer) {
        return;
    } else if (self.kind == DKTileKindTrash) {
        // Native macOS 26/27 Dock keeps the Trash basket untinted, uses s-trashfull-clear* in Clear modes,
        // and tints only the paper inside (s-trashfull-background) under an untinted foreground basket in Tinted modes.
        BOOL darkTrash = dark || iconMon.isDarkIconAppearance;
        img = [DKTrashMonitor trashIconForFull:trashFull
                                         style:iconMon.style
                                     tintColor:iconMon.tintColor
                                darkAppearance:darkTrash];
    } else if (self.kind == DKTileKindAppGroup) {
        img = [DKTile renderAppGroupIconForItems:self.groupItems
                                  darkAppearance:dark
                            includeGlassBackdrop:!self.usesExternalLiquidGlass];
    } else if (self.kind == DKTileKindApplication || self.kind == DKTileKindRecentApp) {
        BOOL pathExists = (self.path.length > 0 && [NSFileManager.defaultManager fileExistsAtPath:self.path]);
        NSURL *resolvedByBID = (!pathExists && self.bundleIdentifier.length > 0)
            ? [NSWorkspace.sharedWorkspace URLForApplicationWithBundleIdentifier:self.bundleIdentifier]
            : nil;
        NSString *resolvedPath = pathExists ? self.path : resolvedByBID.path;
        BOOL isBroken = (self.pinned && !self.isFinder && !self.running && self.path.length > 0 && !pathExists && !resolvedByBID);
        self.broken = isBroken;

        if (isBroken) {
            img = [DKTile renderBrokenTileIconForDarkAppearance:dark];
        } else if ([self.bundleIdentifier isEqualToString:@"com.apple.iCal"]) {
            img = [DKTrashMonitor calendarIconForDate:NSDate.date size:256.0];
            if ([iconMon shouldUseLiveGlassBackdropForTileKind:self.kind
                                              bundleIdentifier:self.bundleIdentifier
                                                      isBroken:isBroken
                                                 festiveFinder:self.festiveFinderEnabled]) {
                self.glassForegroundIcon = [iconMon calendarIconForDate:NSDate.date size:256.0 forGlassBackdrop:YES];
            }
        } else if ([self.bundleIdentifier isEqualToString:@"com.apple.clock"]) {
            img = [DKTrashMonitor clockIconForDate:NSDate.date size:256.0 darkAppearance:dark];
            if ([iconMon shouldUseLiveGlassBackdropForTileKind:self.kind
                                              bundleIdentifier:self.bundleIdentifier
                                                      isBroken:isBroken
                                                 festiveFinder:self.festiveFinderEnabled]) {
                BOOL showSec = [DKIconAppearanceMonitor clockShowsSecondHand];
                self.glassForegroundIcon = [iconMon clockIconForDate:NSDate.date
                                                                size:256.0
                                                      showSecondHand:showSec
                                                    forGlassBackdrop:YES];
            }
        } else if (resolvedPath.length > 0) {
            img = [iconMon iconForFilePath:resolvedPath size:256.0 forGlassBackdrop:NO];
            if ([iconMon shouldUseLiveGlassBackdropForTileKind:self.kind
                                              bundleIdentifier:self.bundleIdentifier
                                                      isBroken:isBroken
                                                 festiveFinder:self.festiveFinderEnabled]) {
                self.glassForegroundIcon = [iconMon iconForFilePath:resolvedPath size:256.0 forGlassBackdrop:YES];
            }
        }
        if (img && (self.isFinder || [self.bundleIdentifier isEqualToString:@"com.apple.finder"]) && self.festiveFinderEnabled) {
            NSURL *compiledURL = [NSBundle.mainBundle URLForResource:@"FestiveFinder" withExtension:@"png"];
            NSImage *compiled = compiledURL ? [[NSImage alloc] initWithContentsOfURL:compiledURL] : nil;
            if (compiled && compiled.size.width > 1.0) {
                compiled.size = NSMakeSize(256.0, 256.0);
                img = compiled;
            } else {
                img = [DKTile renderFestiveFinderIconFromBase:img];
            }
            img = [iconMon styledCustomIconFromImage:img size:256.0];
            self.glassForegroundIcon = nil;
        }
    } else if (self.kind == DKTileKindFolder && self.recentsListType > 0) {
        self.broken = NO;
        img = [self renderStackPreviewForFolder:@""];
    } else if (self.kind == DKTileKindFolder) {
        BOOL exists = (self.path.length > 0 && [NSFileManager.defaultManager fileExistsAtPath:self.path]);
        self.broken = (self.pinned && self.path.length > 0 && !exists);
        if (self.broken) {
            img = [DKTile renderBrokenTileIconForDarkAppearance:dark];
        } else if (exists) {
            img = (self.displayAs == DKStackDisplayAsStack)
                ? [self renderStackPreviewForFolder:self.path]
                : ([iconMon iconForFilePath:self.path size:256.0 forGlassBackdrop:NO]
                   ?: [NSWorkspace.sharedWorkspace iconForFile:self.path]);
        }
    } else if (self.kind == DKTileKindFile) {
        BOOL exists = (self.path.length > 0 && [NSFileManager.defaultManager fileExistsAtPath:self.path]);
        self.broken = (self.pinned && self.path.length > 0 && !exists);
        if (self.broken) {
            img = [DKTile renderBrokenTileIconForDarkAppearance:dark];
        } else if (exists) {
            img = [iconMon iconForFilePath:self.path size:256.0 forGlassBackdrop:NO]
                ?: [NSWorkspace.sharedWorkspace iconForFile:self.path];
        }
    } else if (self.kind == DKTileKindURL) {
        self.broken = NO;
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
