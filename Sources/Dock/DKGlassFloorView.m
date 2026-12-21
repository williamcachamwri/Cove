#import "DKGlassFloorView.h"
#import <dlfcn.h>
#import <math.h>
#import <objc/message.h>

// Match the public AppKit NSInteger ABI without linking the macOS 26 class.
typedef NS_ENUM(NSInteger, DKRuntimeGlassEffectStyle) {
    DKRuntimeGlassEffectStyleRegular = 0,
    DKRuntimeGlassEffectStyleClear = 1,
};

static void DKSetGlassEffectStyle(NSView *view, DKRuntimeGlassEffectStyle style) {
    SEL setter = sel_registerName("setStyle:");
    if ([view respondsToSelector:setter]) {
        ((void (*)(id, SEL, NSInteger))objc_msgSend)(view, setter, (NSInteger)style);
    }
}

static void DKSetGlassEffectCornerRadius(NSView *view, CGFloat radius) {
    SEL setter = sel_registerName("setCornerRadius:");
    if ([view respondsToSelector:setter]) {
        ((void (*)(id, SEL, CGFloat))objc_msgSend)(view, setter, radius);
    }
}

static void DKSetGlassEffectTintColor(NSView *view, NSColor *tintColor) {
    SEL setter = sel_registerName("setTintColor:");
    if ([view respondsToSelector:setter]) {
        ((void (*)(id, SEL, NSColor *))objc_msgSend)(view, setter, tintColor);
    }
}

static void DKSetLayerDynamicRange(CALayer *layer, BOOL prefersHDR) {
    SEL setter = sel_registerName("setPreferredDynamicRange:");
    if (![layer respondsToSelector:setter]) return;

    // Read the framework's actual exported NSString values, not guessed literals.
    // Runtime lookup also works when an older linked SDK reports Tahoe as macOS 16.
    static NSString *standard;
    static NSString *constrainedHigh;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        const void * const *standardSymbol = dlsym(RTLD_DEFAULT, "CADynamicRangeStandard");
        const void * const *highSymbol = dlsym(RTLD_DEFAULT, "CADynamicRangeConstrainedHigh");
        if (standardSymbol) standard = [(__bridge NSString *)*standardSymbol copy];
        if (highSymbol) constrainedHigh = [(__bridge NSString *)*highSymbol copy];
    });
    NSString *range = prefersHDR ? constrainedHigh : standard;
    if (range) ((void (*)(id, SEL, NSString *))objc_msgSend)(layer, setter, range);
}

static CGFloat DKGlassBackingScale(NSWindow *window) {
    CGFloat scale = window.backingScaleFactor;
    if (scale <= 0.0) scale = NSScreen.mainScreen.backingScaleFactor;
    return scale > 0.0 ? scale : 2.0;
}

static NSString *DKAppIconMinificationFilter(void) {
    static NSString *filter = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        void *qc = dlopen("/System/Library/Frameworks/QuartzCore.framework/QuartzCore", RTLD_LAZY);
        void *sym = qc ? dlsym(qc, "kCAFilterLanczos") : NULL;
        if (sym) {
            CFTypeRef ref = *(CFTypeRef *)sym;
            if (ref && CFGetTypeID(ref) == CFStringGetTypeID()) {
                filter = [(__bridge NSString *)ref copy];
            }
        }
        if (!filter) filter = kCAFilterTrilinear;
    });
    return filter;
}

#pragma mark - Safe CABackdropLayer glassBackground & CASDFKeyFillHighlightEffect Optics Tuning

// Reads macOS 27's global Liquid Glass diffusion preference directly via CFPreferences
// (mirrors Dock.app @ 0x1001e561c..0x1001e56dc: 0.0 for Clear, 0.5..1.0 for Tinted)
// with immediate synchronization so live System Settings toggles apply on the very next frame!
static CGFloat DKSystemGlassTintAmount(void) {
    CFPreferencesAppSynchronize(kCFPreferencesAnyApplication);
    CFPropertyListRef val = CFPreferencesCopyAppValue(CFSTR("NSGlassTintAmount"), kCFPreferencesAnyApplication);
    if (val) {
        double d = 0.0;
        BOOL ok = NO;
        if (CFGetTypeID(val) == CFNumberGetTypeID()) {
            ok = CFNumberGetValue((CFNumberRef)val, kCFNumberDoubleType, &d);
        } else if (CFGetTypeID(val) == CFStringGetTypeID()) {
            d = [(__bridge NSString *)val doubleValue];
            ok = YES;
        }
        CFRelease(val);
        if (ok) {
            if (d < 0.0) d = 0.0;
            if (d > 1.0) d = 1.0;
            return (CGFloat)d;
        }
    }
    return 0.0;
}

static BOOL DKTuneBackdropLayer(CALayer *layer, BOOL darkAppearance, DKGlassStyle style) {
    if (![NSStringFromClass(layer.class) isEqualToString:@"CABackdropLayer"]) {
        return NO;
    }
    NSArray *filters = layer.filters;
    for (NSUInteger i = 0; i < filters.count; ++i) {
        NSObject *filter = filters[i];
        if (![filter respondsToSelector:NSSelectorFromString(@"type")] ||
            ![filter respondsToSelector:NSSelectorFromString(@"inputKeys")] ||
            ![[filter valueForKey:@"type"] isEqual:@"glassBackground"]) {
            continue;
        }
        NSArray *keys = [filter valueForKey:@"inputKeys"];
        CGFloat minDim = MIN(CGRectGetWidth(layer.bounds), CGRectGetHeight(layer.bounds));
        CGFloat tintAmount = DKSystemGlassTintAmount();
        BOOL clearGlass = (tintAmount <= 0.05);
        NSDictionary<NSString *, id> *optics = nil;

        if (style == DKGlassStyleLiquidSquircle) {
            // 1:1 Image 2 thick-bevel prismatic Liquid Glass (shared by App Group 3x3 grid,
            // App Group 2x2 Dock tile, Messages pill, and Mini Player):
            // crystal lens refraction along the rounded bezel, vibrant saturation, zero muddy fog!
            CGFloat dim = (minDim > 1.0) ? minDim : 64.0;
            CGFloat refractH = MIN(26.0, MAX(12.0, dim * 0.36));
            CGFloat refractAmt = MIN(48.0, MAX(24.0, dim * 0.72));
            CGColorRef fillColor = darkAppearance
                ? [NSColor colorWithSRGBRed:0.86 green:0.92 blue:1.00 alpha:0.06].CGColor
                : [NSColor colorWithSRGBRed:0.98 green:0.99 blue:1.00 alpha:0.14].CGColor;
            optics = @{
                @"inputBlurRadius": @3.6,
                @"inputBlurOpacity0": @0.52,
                @"inputBlurOpacity1": @0.52,
                @"inputBlurOpacity2": @0.52,
                @"inputBlurOpacity3": @0.52,
                @"inputBlurFillBlurRadius": @3.2,
                @"inputBlurFillDarkenOpacity": @0.0,
                @"inputBlurFillLightenOpacity": @0.0,
                @"inputInnerRefractionAmount": @(-refractAmt),
                @"inputInnerRefractionHeight": @(refractH),
                @"inputRefractionOpacity": @1.0,
                @"inputFaceColorMatrixWhite": @1.00,
                @"inputFaceColorMatrixBlack": @(darkAppearance ? 0.00 : 0.08),
                @"inputFaceColorMatrixSaturation": @1.52,
                @"inputFaceColorMatrixMaxLuma": @1.00,
                @"inputFaceColorMatrixFillColor": (__bridge id)fillColor,
                @"inputShadowAmount": @0.0,
                @"inputShadowHeight": @0.0,
                @"inputShadowOpacity": @0.0,
                @"inputRingShadowOpacity": @0.0,
                @"inputKeyFillHighlightAmount": @0.56,
                @"inputKeyFillHighlightHeight": @0.72,
                @"inputKeyFillHighlightColorBias": @0.24,
                @"inputKeyFillHighlightAngle": @1.5707963,
                @"inputKeyFillHighlightEffectOffset": @0.0,
            };
        } else if (style == DKGlassStyleTooltipPill) {
            // Calibrated 1:1 against macOS 27.2.1 ECCartoucheGlassLayerController
            // (DesignLibrary.GlassMaterialProvider.Configuration.cartouchePopover + NSGlassTintAmount):
            // Pure zero-blur refracting Liquid Glass in Clear mode, soft luminous lift, ZERO black shadow stroke.
            CGFloat depth = MAX(24.0, MIN(48.0, minDim > 1.0 ? minDim : 28.0));
            CGFloat blurR = clearGlass ? 0.0 : (tintAmount * 4.5);
            CGFloat blurOp = clearGlass ? 0.0 : MIN(1.0, tintAmount * 1.2);
            CGColorRef fillColor = darkAppearance
                ? [NSColor colorWithSRGBRed:0.76 green:0.84 blue:0.97 alpha:0.12].CGColor
                : [NSColor colorWithSRGBRed:0.97 green:0.98 blue:1.00 alpha:0.34].CGColor;
            optics = @{
                @"inputBlurRadius": @(blurR),
                @"inputBlurOpacity0": @(blurOp),
                @"inputBlurOpacity1": @(blurOp),
                @"inputBlurOpacity2": @(blurOp),
                @"inputBlurOpacity3": @(blurOp),
                @"inputBlurFillBlurRadius": @(clearGlass ? 0.0 : (tintAmount * 6.0)),
                @"inputBlurFillDarkenOpacity": @(clearGlass ? 0.0 : (darkAppearance ? tintAmount * 0.45 : 0.0)),
                @"inputBlurFillLightenOpacity": @0.0,
                @"inputInnerRefractionAmount": @(-depth * 0.92),
                @"inputInnerRefractionHeight": @(depth * 0.41),
                @"inputRefractionOpacity": @0.90,
                @"inputFaceColorMatrixWhite": @(darkAppearance ? 0.96 : 1.00),
                @"inputFaceColorMatrixBlack": @(darkAppearance ? 0.08 : 0.24),
                @"inputFaceColorMatrixSaturation": @1.14,
                @"inputFaceColorMatrixMaxLuma": @(darkAppearance ? 0.96 : 1.00),
                @"inputFaceColorMatrixFillColor": (__bridge id)fillColor,
                @"inputShadowAmount": @0.0,
                @"inputShadowHeight": @0.0,
                @"inputShadowOpacity": @0.0,
                @"inputRingShadowOpacity": @0.0,
                @"inputKeyFillHighlightAmount": @0.42,
                @"inputKeyFillHighlightHeight": @0.55,
                @"inputKeyFillHighlightColorBias": @0.28,
                @"inputKeyFillHighlightAngle": @1.5707963,
                @"inputKeyFillHighlightEffectOffset": @0.0,
            };
        } else {
            // Calibrated 1:1 against macOS 27.2.1 ModernFloorLayer
            // (DesignLibrary.GlassMaterialProvider.Configuration.dock + NSGlassTintAmount):
            // Pure zero-blur crystal-clear Liquid Glass refraction + subtle dark/light glass tint + ZERO black stroke.
            CGFloat depth = MAX(42.0, MIN(84.0, minDim > 1.0 ? minDim : 58.0));
            CGFloat blurR = clearGlass ? 0.0 : (tintAmount * 5.2);
            CGFloat blurOp = clearGlass ? 0.0 : MIN(1.0, tintAmount * 1.2);
            CGColorRef fillColor = darkAppearance
                ? [NSColor colorWithSRGBRed:0.03 green:0.04 blue:0.07 alpha:0.24].CGColor
                : [NSColor colorWithSRGBRed:0.96 green:0.98 blue:1.00 alpha:0.28].CGColor;
            optics = @{
                @"inputBlurRadius": @(blurR),
                @"inputBlurOpacity0": @(blurOp),
                @"inputBlurOpacity1": @(blurOp),
                @"inputBlurOpacity2": @(blurOp),
                @"inputBlurOpacity3": @(blurOp),
                @"inputBlurFillBlurRadius": @(clearGlass ? 0.0 : (tintAmount * 5.0)),
                @"inputBlurFillDarkenOpacity": @(clearGlass ? 0.0 : (darkAppearance ? tintAmount * 0.35 : 0.0)),
                @"inputBlurFillLightenOpacity": @0.0,
                @"inputInnerRefractionAmount": @(-depth * 0.72),
                @"inputInnerRefractionHeight": @(depth * 0.30),
                @"inputRefractionOpacity": @0.90,
                @"inputFaceColorMatrixWhite": @(darkAppearance ? 0.85 : 0.98),
                @"inputFaceColorMatrixBlack": @(darkAppearance ? 0.02 : 0.14),
                @"inputFaceColorMatrixSaturation": @(darkAppearance ? 1.26 : 1.15),
                @"inputFaceColorMatrixMaxLuma": @(darkAppearance ? 0.88 : 0.98),
                @"inputFaceColorMatrixFillColor": (__bridge id)fillColor,
                @"inputShadowAmount": @0.0,
                @"inputShadowHeight": @0.0,
                @"inputShadowOpacity": @0.0,
                @"inputRingShadowOpacity": @0.0,
                @"inputKeyFillHighlightAmount": @0.45,
                @"inputKeyFillHighlightHeight": @0.60,
                @"inputKeyFillHighlightColorBias": @0.30,
                @"inputKeyFillHighlightAngle": @1.5707963,
                @"inputKeyFillHighlightEffectOffset": @0.0,
            };
        }

        NSObject *copy = [filter mutableCopy];
        if (!copy) {
            return NO;
        }
        BOOL appliedAny = NO;
        for (NSString *key in optics) {
            if ([keys containsObject:key]) {
                [copy setValue:optics[key] forKey:key];
                appliedAny = YES;
            }
        }
        if (appliedAny) {
            NSMutableArray *replaced = [filters mutableCopy];
            replaced[i] = copy;
            layer.filters = replaced;
        }
        if ([layer respondsToSelector:NSSelectorFromString(@"scale")] &&
            [layer respondsToSelector:NSSelectorFromString(@"setScale:")] &&
            [[layer valueForKey:@"scale"] doubleValue] < 0.999) {
            [layer setValue:@1.0 forKey:@"scale"];
        }
        return appliedAny;
    }
    return NO;
}

static void DKSetEffectPropertyIfPresent(id effect, NSString *key, id value) {
    if (![effect respondsToSelector:NSSelectorFromString(key)] || key.length == 0) return;
    NSString *firstLetter = [[key substringToIndex:1] uppercaseString];
    SEL setter = NSSelectorFromString([NSString stringWithFormat:@"set%@%@:", firstLetter, [key substringFromIndex:1]]);
    if (![effect respondsToSelector:setter]) return;
    @try {
        [effect setValue:value forKey:key];
    } @catch (NSException *exception) {
        // A changed setter ABI must not prevent the remaining optics from applying.
        (void)exception;
    }
}

// Drives native CoreAnimation CASDFKeyFillHighlightEffect properties
// (exact mechanism used by Dock.app @ 0x1000c1a80 "effect.diffuseAmountScale" / "effect.diffuseSpreadScale")
// so the outer rim is a soft luminous glass sheen with zero harsh black border.
static void DKTuneSDFHighlightLayer(CALayer *layer, BOOL darkAppearance, DKGlassStyle style) {
    if (![NSStringFromClass(layer.class) isEqualToString:@"CASDFLayer"] ||
        ![layer respondsToSelector:NSSelectorFromString(@"effect")]) {
        return;
    }
    id eff = [layer valueForKey:@"effect"];
    if (!eff || ![NSStringFromClass([eff class]) isEqualToString:@"CASDFKeyFillHighlightEffect"]) {
        return;
    }
    BOOL isSquircle = (style == DKGlassStyleLiquidSquircle);
    BOOL isTip = (style == DKGlassStyleTooltipPill);
    if (isSquircle) {
        layer.opacity = darkAppearance ? 0.72f : 0.78f;
        CGColorRef kc = [NSColor colorWithWhite:1.0 alpha:darkAppearance ? 0.72 : 0.88].CGColor;
        CGColorRef fc = [NSColor colorWithWhite:1.0 alpha:darkAppearance ? 0.42 : 0.56].CGColor;
        DKSetEffectPropertyIfPresent(eff, @"keyColor", (__bridge id)kc);
        DKSetEffectPropertyIfPresent(eff, @"fillColor", (__bridge id)fc);
        DKSetEffectPropertyIfPresent(eff, @"keyHeight", @1.0);
        DKSetEffectPropertyIfPresent(eff, @"fillHeight", @1.0);
        DKSetEffectPropertyIfPresent(eff, @"keyAmount", @0.48);
        DKSetEffectPropertyIfPresent(eff, @"fillAmount", @0.34);
        DKSetEffectPropertyIfPresent(eff, @"curvature", @0.86);
        DKSetEffectPropertyIfPresent(eff, @"keyAngle", @0.785398);
        DKSetEffectPropertyIfPresent(eff, @"fillAngle", @3.926991);
        DKSetEffectPropertyIfPresent(eff, @"keySpread", @2.00);
        DKSetEffectPropertyIfPresent(eff, @"fillSpread", @2.00);
        DKSetEffectPropertyIfPresent(eff, @"diffuseHeightScale", @4.4);
        DKSetEffectPropertyIfPresent(eff, @"diffuseAmountScale", @0.22);
        return;
    }

    layer.opacity = isTip
        ? (darkAppearance ? 0.52f : 0.58f)
        : (darkAppearance ? 0.56f : 0.62f);

    CGFloat keyAlpha = darkAppearance ? (isTip ? 0.56 : 0.54) : 0.72;
    CGFloat fillAlpha = darkAppearance ? (isTip ? 0.36 : 0.34) : 0.48;
    CGColorRef kc = [NSColor colorWithWhite:1.0 alpha:keyAlpha].CGColor;
    CGColorRef fc = [NSColor colorWithWhite:1.0 alpha:fillAlpha].CGColor;

    DKSetEffectPropertyIfPresent(eff, @"keyColor", (__bridge id)kc);
    DKSetEffectPropertyIfPresent(eff, @"fillColor", (__bridge id)fc);
    DKSetEffectPropertyIfPresent(eff, @"keyHeight", @1.0);
    DKSetEffectPropertyIfPresent(eff, @"fillHeight", @1.0);
    DKSetEffectPropertyIfPresent(eff, @"keyAmount", @(isTip ? 0.38 : 0.42));
    DKSetEffectPropertyIfPresent(eff, @"fillAmount", @(isTip ? 0.28 : 0.32));
    DKSetEffectPropertyIfPresent(eff, @"curvature", @0.80);
    DKSetEffectPropertyIfPresent(eff, @"keyAngle", @0.785398);
    DKSetEffectPropertyIfPresent(eff, @"fillAngle", @3.926991);
    DKSetEffectPropertyIfPresent(eff, @"keySpread", @1.90);
    DKSetEffectPropertyIfPresent(eff, @"fillSpread", @1.90);
    DKSetEffectPropertyIfPresent(eff, @"diffuseHeightScale", @4.0);
    DKSetEffectPropertyIfPresent(eff, @"diffuseAmountScale", @0.18);
}

static BOOL DKVisitGlassLayerTree(CALayer *layer, BOOL darkAppearance, DKGlassStyle style) {
    if (!layer) return NO;
    BOOL tuned = DKTuneBackdropLayer(layer, darkAppearance, style);
    DKTuneSDFHighlightLayer(layer, darkAppearance, style);
    for (CALayer *child in layer.sublayers) {
        if (DKVisitGlassLayerTree(child, darkAppearance, style)) {
            tuned = YES;
        }
    }
    return tuned;
}

#pragma mark - DKAppIconForegroundView (Always Ordered Above NSGlassEffectView)

@interface DKAppIconForegroundView : NSView
@end

@implementation DKAppIconForegroundView

- (BOOL)isOpaque {
    return NO;
}

- (nullable NSView *)hitTest:(NSPoint)point {
    (void)point;
    return nil;
}

@end

#pragma mark - DKGlassFloorView

@interface DKGlassFloorView ()
@property (nonatomic, strong, nullable) NSView *glassView;
@property (nonatomic, strong, nullable) NSVisualEffectView *fallbackView;
@property (nonatomic, strong, nullable) DKAppIconForegroundView *rimOverlayView;
@property (nonatomic, strong) CAGradientLayer *rimGradientLayer;
@property (nonatomic, strong) CAShapeLayer *rimMaskLayer;
@property (nonatomic, strong, nullable) DKAppIconForegroundView *appIconForegroundView;
@property (nonatomic, assign) CGFloat appIconPadding;
@property (nonatomic, assign, readwrite) BOOL usesNativeGlassEffectView;
@property (nonatomic, assign, readwrite) BOOL opticsTuned;
@property (nonatomic, assign) BOOL refreshQueued;
@property (nonatomic, assign) NSSize lastTunedSize;
@end

@implementation DKGlassFloorView

+ (BOOL)tuneGlassOpticsInLayerTree:(nullable CALayer *)rootLayer {
    NSAppearance *app = NSApp.effectiveAppearance;
    BOOL dark = [[app bestMatchFromAppearancesWithNames:@[NSAppearanceNameDarkAqua, NSAppearanceNameAqua]]
                 isEqualToString:NSAppearanceNameDarkAqua];
    return [self tuneGlassOpticsInLayerTree:rootLayer darkAppearance:dark style:DKGlassStyleDockFloor];
}

+ (BOOL)tuneGlassOpticsInLayerTree:(nullable CALayer *)rootLayer darkAppearance:(BOOL)darkAppearance {
    return [self tuneGlassOpticsInLayerTree:rootLayer darkAppearance:darkAppearance style:DKGlassStyleDockFloor];
}

+ (BOOL)tuneGlassOpticsInLayerTree:(nullable CALayer *)rootLayer darkAppearance:(BOOL)darkAppearance style:(DKGlassStyle)style {
    NSWorkspace *ws = NSWorkspace.sharedWorkspace;
    if (!rootLayer ||
        ws.accessibilityDisplayShouldReduceTransparency ||
        ws.accessibilityDisplayShouldIncreaseContrast ||
        NSClassFromString(@"NSGlassEffectView") == Nil) {
        return NO;
    }
    BOOL result = NO;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    @try {
        result = DKVisitGlassLayerTree(rootLayer, darkAppearance, style);
    } @catch (NSException *ex) {
        (void)ex;
    } @finally {
        [CATransaction commit];
    }
    return result;
}

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        self.wantsLayer = YES;
        self.layer.masksToBounds = NO;
        _cornerRadius = 22.0;
        _glassStyle = DKGlassStyleDockFloor;

        Class glassClass = NSClassFromString(@"NSGlassEffectView");
        NSView *gv = glassClass ? [[glassClass alloc] initWithFrame:self.bounds] : nil;
        if (gv) {
            gv.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
            DKSetGlassEffectStyle(gv, DKRuntimeGlassEffectStyleClear);
            DKSetGlassEffectCornerRadius(gv, _cornerRadius);
            SEL interactiveSel = sel_registerName("setEffectIsInteractive:");
            if ([gv respondsToSelector:interactiveSel]) {
                ((void (*)(id, SEL, BOOL))objc_msgSend)(gv, interactiveSel, NO);
            }
            [self addSubview:gv];
            _glassView = gv;
            _usesNativeGlassEffectView = YES;
        } else {
            NSVisualEffectView *vev = [[NSVisualEffectView alloc] initWithFrame:self.bounds];
            vev.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
            vev.material = NSVisualEffectMaterialHUDWindow;
            vev.blendingMode = NSVisualEffectBlendingModeBehindWindow;
            vev.state = NSVisualEffectStateActive;
            vev.wantsLayer = YES;
            vev.layer.cornerRadius = _cornerRadius;
            vev.layer.cornerCurve = kCACornerCurveContinuous;
            vev.layer.masksToBounds = YES;
            [self addSubview:vev];
            _fallbackView = vev;
            _usesNativeGlassEffectView = NO;
        }

        // Only draw a manual rim on pre-macOS-26 NSVisualEffectView fallback (NSGlassEffectView
        // already renders its own native Liquid Glass specular edge; a raw sublayer under it
        // gets refracted as a double halo).
        _rimGradientLayer = [CAGradientLayer layer];
        _rimGradientLayer.startPoint = CGPointMake(0.5, 1.0);
        _rimGradientLayer.endPoint = CGPointMake(0.5, 0.0);
        _rimGradientLayer.hidden = _usesNativeGlassEffectView;
        _rimGradientLayer.actions = @{ @"bounds": NSNull.null, @"position": NSNull.null, @"frame": NSNull.null };

        _rimMaskLayer = [CAShapeLayer layer];
        _rimMaskLayer.fillColor = nil;
        _rimMaskLayer.strokeColor = NSColor.whiteColor.CGColor;
        _rimMaskLayer.actions = @{ @"path": NSNull.null, @"lineWidth": NSNull.null };
        _rimGradientLayer.mask = _rimMaskLayer;

        if (_fallbackView) {
            _rimOverlayView = [[DKAppIconForegroundView alloc] initWithFrame:self.bounds];
            _rimOverlayView.wantsLayer = YES;
            _rimOverlayView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
            [_rimOverlayView.layer addSublayer:_rimGradientLayer];
            [self addSubview:_rimOverlayView positioned:NSWindowAbove relativeTo:_fallbackView];
        }
        [self updateRimColors];
    }
    return self;
}

- (BOOL)isOpaque {
    return NO;
}

- (nullable NSView *)hitTest:(NSPoint)point {
    (void)point;
    return nil;
}

- (void)setCornerRadius:(CGFloat)cornerRadius {
    if (fabs(_cornerRadius - cornerRadius) < 0.01) return;
    _cornerRadius = cornerRadius;
    if (self.glassView) {
        DKSetGlassEffectCornerRadius(self.glassView, cornerRadius);
    } else if (self.fallbackView.layer) {
        self.fallbackView.layer.cornerRadius = cornerRadius;
    }
    [self updateRimGeometry];
    [self scheduleOpticsRefresh];
}

- (void)setDarkAppearance:(BOOL)darkAppearance {
    if (_darkAppearance == darkAppearance) return;
    _darkAppearance = darkAppearance;
    [self syncAppIconGlassAppearance];
    [self updateRimColors];
    [self scheduleOpticsRefresh];
}

- (void)setGlassTintColor:(nullable NSColor *)glassTintColor {
    if (_glassTintColor == glassTintColor || [_glassTintColor isEqual:glassTintColor]) return;
    _glassTintColor = glassTintColor;
    [self syncAppIconGlassAppearance];
}

- (void)syncAppIconGlassAppearance {
    if (!self.glassView) return;
    if (self.glassStyle == DKGlassStyleAppIcon) {
        DKSetGlassEffectStyle(self.glassView, DKRuntimeGlassEffectStyleClear);
        NSAppearance *app = [NSAppearance appearanceNamed:(self.darkAppearance ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua)];
        self.glassView.appearance = app;
        NSColor *effectiveTint = self.glassTintColor;
        if (!effectiveTint && self.darkAppearance) {
            effectiveTint = [NSColor colorWithSRGBRed:0.055 green:0.062 blue:0.080 alpha:0.60];
        }
        DKSetGlassEffectTintColor(self.glassView, effectiveTint);
    } else if (self.glassStyle == DKGlassStyleLiquidSquircle) {
        // App Group tiles & pills harmonize seamlessly with Tinted Light icon glassTintColor when set!
        self.glassView.appearance = self.glassTintColor
            ? [NSAppearance appearanceNamed:(self.darkAppearance ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua)]
            : nil;
        DKSetGlassEffectTintColor(self.glassView, self.glassTintColor);
    } else {
        if (self.glassView.appearance != nil) {
            self.glassView.appearance = nil;
        }
        DKSetGlassEffectTintColor(self.glassView, nil);
    }
}

- (void)setAppIconForegroundImage:(nullable CGImageRef)cgImage
                compositingFilter:(nullable NSString *)filterName
              allowsColorMatching:(BOOL)allowsColorMatching
               prefersHighDynamic:(BOOL)prefersHDR
                      iconPadding:(CGFloat)iconPadding {
    self.appIconPadding = MAX(0.0, iconPadding);
    if (!cgImage) {
        self.appIconForegroundView.hidden = YES;
        self.appIconForegroundView.layer.contents = nil;
        return;
    }
    if (!self.appIconForegroundView) {
        DKAppIconForegroundView *fgv = [[DKAppIconForegroundView alloc] initWithFrame:NSInsetRect(self.bounds, -self.appIconPadding, -self.appIconPadding)];
        fgv.wantsLayer = YES;
        fgv.layer.masksToBounds = NO;
        fgv.layer.contentsGravity = kCAGravityResizeAspect;
        fgv.layer.minificationFilter = DKAppIconMinificationFilter();
        fgv.layer.magnificationFilter = kCAFilterLinear;
        fgv.layer.contentsScale = DKGlassBackingScale(self.window);
        fgv.layer.actions = @{
            @"bounds": NSNull.null,
            @"position": NSNull.null,
            @"frame": NSNull.null,
            @"contents": NSNull.null,
            @"contentsScale": NSNull.null,
            @"opacity": NSNull.null,
            @"hidden": NSNull.null,
            @"compositingFilter": NSNull.null,
        };
        NSView *anchor = self.glassView ?: self.rimOverlayView ?: (NSView *)self.fallbackView;
        if (anchor) {
            [self addSubview:fgv positioned:NSWindowAbove relativeTo:anchor];
        } else {
            [self addSubview:fgv];
        }
        self.appIconForegroundView = fgv;
    }
    DKAppIconForegroundView *fgv = self.appIconForegroundView;
    fgv.hidden = NO;
    fgv.frame = NSInsetRect(self.bounds, -self.appIconPadding, -self.appIconPadding);

    CALayer *fg = fgv.layer;
    fg.contents = (__bridge id)cgImage;
    fg.compositingFilter = filterName;
    if ([fg respondsToSelector:sel_registerName("setAllowsColorMatching:")]) {
        ((void (*)(id, SEL, BOOL))objc_msgSend)(fg, sel_registerName("setAllowsColorMatching:"), allowsColorMatching);
    }
    DKSetLayerDynamicRange(fg, prefersHDR);
    fg.contentsScale = DKGlassBackingScale(self.window);
}

- (void)updateRimColors {
    if (self.usesNativeGlassEffectView) {
        self.rimGradientLayer.hidden = YES;
        self.layer.shadowOpacity = 0.0f;
        self.layer.shadowPath = NULL;
        return;
    }
    if (self.glassStyle == DKGlassStyleDockFloor) {
        // Classic macOS 14/15 FloorLayer soft elevation shadow (dock host NSWindow has hasShadow=NO).
        self.layer.shadowColor = NSColor.blackColor.CGColor;
        self.layer.shadowOpacity = self.darkAppearance ? 0.36f : 0.22f;
        self.layer.shadowRadius = 12.0;
        self.layer.shadowOffset = CGSizeMake(0.0, -4.0);
    } else {
        self.layer.shadowOpacity = 0.0f;
        self.layer.shadowPath = NULL;
    }
    self.rimGradientLayer.hidden = NO;
    BOOL highContrast = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldIncreaseContrast;
    if (highContrast) {
        CGColorRef c = self.darkAppearance
            ? [NSColor colorWithWhite:1.0 alpha:0.55].CGColor
            : [NSColor colorWithWhite:0.0 alpha:0.45].CGColor;
        self.rimGradientLayer.colors = @[(__bridge id)c, (__bridge id)c];
        self.rimGradientLayer.locations = @[@0.0, @1.0];
        return;
    }

    CGFloat topAlpha = self.darkAppearance ? 0.24 : 0.30;
    CGFloat midAlpha = self.darkAppearance ? 0.06 : 0.05;
    CGFloat botAlpha = self.darkAppearance ? 0.12 : 0.14;
    self.rimGradientLayer.colors = @[
        (__bridge id)[NSColor colorWithWhite:1.0 alpha:topAlpha].CGColor,
        (__bridge id)[NSColor colorWithWhite:1.0 alpha:midAlpha].CGColor,
        (__bridge id)[NSColor colorWithWhite:1.0 alpha:midAlpha * 0.7].CGColor,
        (__bridge id)[NSColor colorWithWhite:1.0 alpha:botAlpha].CGColor,
    ];
    self.rimGradientLayer.locations = @[@0.0, @0.22, @0.80, @1.0];
}

- (void)updateRimGeometry {
    if (!self.rimOverlayView) return;
    CGRect b = self.rimOverlayView.bounds;
    if (b.size.width <= 2 || b.size.height <= 2) return;
    CGFloat scale = DKGlassBackingScale(self.window);
    CGFloat lw = 1.5 / scale;
    self.rimGradientLayer.frame = b;
    self.rimGradientLayer.contentsScale = scale;
    self.rimMaskLayer.lineWidth = lw;
    CGFloat clampedR = MIN(self.cornerRadius, MIN(b.size.width, b.size.height) * 0.5);
    CGRect inset = CGRectInset(b, lw * 0.5, lw * 0.5);
    CGPathRef p = CGPathCreateWithRoundedRect(inset, clampedR, clampedR, NULL);
    self.rimMaskLayer.path = p;
    CGPathRelease(p);
    if (!self.usesNativeGlassEffectView && self.glassStyle == DKGlassStyleDockFloor) {
        CGPathRef sp = CGPathCreateWithRoundedRect(b, clampedR, clampedR, NULL);
        self.layer.shadowPath = sp;
        CGPathRelease(sp);
    } else {
        self.layer.shadowPath = NULL;
    }
}

- (void)layout {
    [super layout];
    if (self.glassView) {
        self.glassView.frame = self.bounds;
    } else if (self.fallbackView) {
        self.fallbackView.frame = self.bounds;
    }
    if (self.rimOverlayView) self.rimOverlayView.frame = self.bounds;
    if (self.appIconForegroundView && !self.appIconForegroundView.hidden) {
        self.appIconForegroundView.frame = NSInsetRect(self.bounds, -self.appIconPadding, -self.appIconPadding);
        self.appIconForegroundView.layer.contentsScale = DKGlassBackingScale(self.window);
    }
    [self updateRimGeometry];
    if (self.glassStyle != DKGlassStyleAppIcon &&
        (!self.opticsTuned || !NSEqualSizes(self.bounds.size, self.lastTunedSize))) {
        [self scheduleOpticsRefresh];
    }
}

- (void)viewDidChangeBackingProperties {
    [super viewDidChangeBackingProperties];
    [self updateRimGeometry];
    self.appIconForegroundView.layer.contentsScale = DKGlassBackingScale(self.window);
}

- (void)viewDidMoveToWindow {
    [super viewDidMoveToWindow];
    [self updateRimGeometry];
    [self scheduleOpticsRefresh];
    if (self.window) {
        __weak typeof(self) weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(120 * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
            [weakSelf refreshOptics];
        });
    }
}

- (void)viewDidChangeEffectiveAppearance {
    [super viewDidChangeEffectiveAppearance];
    if (self.glassStyle == DKGlassStyleAppIcon) {
        [self syncAppIconGlassAppearance];
        return;
    }
    BOOL dark = [[self.effectiveAppearance bestMatchFromAppearancesWithNames:@[NSAppearanceNameDarkAqua, NSAppearanceNameAqua]]
                 isEqualToString:NSAppearanceNameDarkAqua];
    self.darkAppearance = dark;
    [self scheduleOpticsRefresh];
}

- (void)scheduleOpticsRefresh {
    if (!self.window || !self.glassView || self.refreshQueued) return;
    self.refreshQueued = YES;
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) return;
        strongSelf.refreshQueued = NO;
        [strongSelf refreshOptics];
    });
}

- (void)setGlassStyle:(DKGlassStyle)glassStyle {
    if (_glassStyle == glassStyle) return;
    _glassStyle = glassStyle;
    [self syncAppIconGlassAppearance];
    [self updateRimColors];
    [self updateRimGeometry];
    [self scheduleOpticsRefresh];
}

- (void)refreshOptics {
    if (self.glassStyle == DKGlassStyleAppIcon) {
        [self syncAppIconGlassAppearance];
        self.opticsTuned = YES;
        return;
    }
    if (!self.window || !self.glassView.layer) {
        self.opticsTuned = NO;
        return;
    }
    BOOL dark = [[self.effectiveAppearance bestMatchFromAppearancesWithNames:@[NSAppearanceNameDarkAqua, NSAppearanceNameAqua]]
                 isEqualToString:NSAppearanceNameDarkAqua];
    self.opticsTuned = [DKGlassFloorView tuneGlassOpticsInLayerTree:self.glassView.layer darkAppearance:dark style:self.glassStyle];
    if (self.opticsTuned) self.lastTunedSize = self.bounds.size;
}

@end

#pragma mark - DKLabelWindow (Exact DOCKLabelLayer 14pt + 11pt Glass Pill)

@interface DKLabelWindow ()
@property (nonatomic, strong) DKGlassFloorView *glassBg;
@property (nonatomic, strong, readwrite) NSTextField *titleField;
@property (nonatomic, strong, readwrite) NSTextField *subtitleField;
@end

@implementation DKLabelWindow

- (instancetype)init {
    self = [super initWithContentRect:NSMakeRect(0, 0, 120, 28)
                            styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
                              backing:NSBackingStoreBuffered
                                defer:YES];
    if (self) {
        self.opaque = NO;
        self.backgroundColor = NSColor.clearColor;
        self.ignoresMouseEvents = YES;
        self.level = kCGDockWindowLevel + 6;
        self.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces |
                                  NSWindowCollectionBehaviorStationary |
                                  NSWindowCollectionBehaviorIgnoresCycle;

        NSView *root = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 120, 28)];
        root.wantsLayer = YES;
        self.contentView = root;

        _glassBg = [[DKGlassFloorView alloc] initWithFrame:root.bounds];
        _glassBg.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        _glassBg.glassStyle = DKGlassStyleTooltipPill;
        _glassBg.cornerRadius = 14.0;
        self.hasShadow = (!_glassBg.usesNativeGlassEffectView ||
                          NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceTransparency);
        [root addSubview:_glassBg];

        // Exact fonts from -[DOCKLabelLayer initWithOrientation:display:] @ 0x10003ee14..0x10003ee28:
        // CTFontCreateUIFontForLanguage(kCTFontUIFontSystem /* Regular */, 14.0 / 11.0, NULL)
        _titleField = [NSTextField labelWithString:@""];
        _titleField.font = [NSFont systemFontOfSize:14.0 weight:NSFontWeightRegular];
        _titleField.textColor = NSColor.labelColor;
        _titleField.alignment = NSTextAlignmentCenter;
        _titleField.usesSingleLineMode = YES;
        _titleField.lineBreakMode = NSLineBreakByTruncatingTail;
        [root addSubview:_titleField positioned:NSWindowAbove relativeTo:_glassBg];

        _subtitleField = [NSTextField labelWithString:@""];
        _subtitleField.font = [NSFont systemFontOfSize:11.0 weight:NSFontWeightRegular];
        _subtitleField.textColor = NSColor.secondaryLabelColor;
        _subtitleField.alignment = NSTextAlignmentCenter;
        _subtitleField.usesSingleLineMode = YES;
        _subtitleField.lineBreakMode = NSLineBreakByTruncatingTail;
        _subtitleField.hidden = YES;
        [root addSubview:_subtitleField positioned:NSWindowAbove relativeTo:_glassBg];
    }
    return self;
}

- (void)showLabel:(NSString *)title
   secondaryLabel:(nullable NSString *)subtitle
      forTileRect:(NSRect)tileScreenRect
      orientation:(DKOrientation)orientation
           screen:(NSScreen *)screen {
    if (title.length == 0) {
        [self hideTooltip];
        return;
    }

    BOOL dark = [[(self.effectiveAppearance ?: NSApp.effectiveAppearance)
                  bestMatchFromAppearancesWithNames:@[NSAppearanceNameDarkAqua, NSAppearanceNameAqua]]
                 isEqualToString:NSAppearanceNameDarkAqua];
    self.glassBg.darkAppearance = dark;
    self.hasShadow = (!self.glassBg.usesNativeGlassEffectView ||
                      NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceTransparency);
    self.titleField.textColor = dark
        ? [NSColor colorWithWhite:1.0 alpha:0.95]
        : [NSColor colorWithWhite:0.08 alpha:0.94];
    self.subtitleField.textColor = dark
        ? [NSColor colorWithWhite:1.0 alpha:0.70]
        : [NSColor colorWithWhite:0.08 alpha:0.65];

    self.titleField.stringValue = title;
    [self.titleField sizeToFit];
    NSSize titleSz = self.titleField.frame.size;
    CGFloat maxW = 420.0;
    CGFloat textW = MIN(maxW, ceil(titleSz.width) + 4.0);
    CGFloat textH = ceil(titleSz.height);

    BOOL hasSub = (subtitle.length > 0);
    CGFloat subH = 0.0;
    if (hasSub) {
        self.subtitleField.hidden = NO;
        self.subtitleField.stringValue = subtitle;
        [self.subtitleField sizeToFit];
        NSSize subSz = self.subtitleField.frame.size;
        textW = MIN(maxW, MAX(textW, ceil(subSz.width) + 4.0));
        subH = ceil(subSz.height) + 1.0;
    } else {
        self.subtitleField.hidden = YES;
    }

    // Exact ECCartoucheGlassLayerController capsule geometry: 28pt single-line pill (radius 14pt)
    CGFloat padX = 14.0;
    CGFloat padY = hasSub ? 6.0 : 5.0;
    CGFloat w = ceil(textW + 2.0 * padX);
    CGFloat h = MAX(28.0, ceil(textH + subH + 2.0 * padY));

    CGFloat gap = 16.0;
    CGFloat x = 0.0, y = 0.0;
    if (orientation == DKOrientationBottom) {
        x = round(NSMidX(tileScreenRect) - w * 0.5);
        y = round(NSMaxY(tileScreenRect) + gap);
    } else if (orientation == DKOrientationLeft) {
        x = round(NSMaxX(tileScreenRect) + gap);
        y = round(NSMidY(tileScreenRect) - h * 0.5);
    } else {
        x = round(NSMinX(tileScreenRect) - gap - w);
        y = round(NSMidY(tileScreenRect) - h * 0.5);
    }

    // Clamp to screen bounds
    NSRect sf = screen.frame;
    if (x < sf.origin.x + 8.0) x = sf.origin.x + 8.0;
    if (x + w > NSMaxX(sf) - 8.0) x = NSMaxX(sf) - 8.0 - w;
    if (y < sf.origin.y + 8.0) y = sf.origin.y + 8.0;
    if (y + h > NSMaxY(sf) - 32.0) y = NSMaxY(sf) - 32.0 - h;

    [self setFrame:NSMakeRect(x, y, w, h) display:YES];
    self.glassBg.cornerRadius = hasSub ? 14.0 : h * 0.5;
    self.glassBg.frame = NSMakeRect(0, 0, w, h);

    if (hasSub) {
        self.titleField.frame = NSMakeRect(padX, padY + subH, w - 2.0 * padX, textH);
        self.subtitleField.frame = NSMakeRect(padX, padY, w - 2.0 * padX, subH);
    } else {
        self.titleField.frame = NSMakeRect(padX, floor((h - textH) * 0.5) - 0.5, w - 2.0 * padX, textH);
    }

    [self orderFrontRegardless];
    [self.glassBg refreshOptics];
    [self invalidateShadow];
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(40 * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
        [weakSelf.glassBg refreshOptics];
    });
}

- (void)hideTooltip {
    [self orderOut:nil];
}

@end
