#import "DKGlassFloorView.h"
#import "DKIconAppearanceMonitor.h"
#import "DKDockThemeScene.h"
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

BOOL DKSetGlassEffectPath(NSView * _Nullable view, CGPathRef _Nullable path) {
    if (!view) return NO;
    SEL setter = sel_registerName("_setPath:");
    if (![view respondsToSelector:setter]) return NO;
    ((void (*)(id, SEL, CGPathRef))objc_msgSend)(view, setter, path);
    return YES;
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
    return [DKIconAppearanceMonitor defaultGlassTintAmountForEra:[DKIconAppearanceMonitor currentVisualEra]];
}

static BOOL DKTuneBackdropLayer(CALayer *layer, BOOL darkAppearance, DKGlassStyle style, CGFloat opticsDepthOverride) {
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
        CGFloat minDim = (opticsDepthOverride > 1.0)
            ? opticsDepthOverride
            : MIN(CGRectGetWidth(layer.bounds), CGRectGetHeight(layer.bounds));
        CGFloat tintAmount = DKSystemGlassTintAmount();
        BOOL clearGlass = (tintAmount <= 0.05);
        NSDictionary<NSString *, id> *optics = nil;

        if (style == DKGlassStyleDockPill) {
            // Sub-surface Liquid Glass carved inside the Dock floor (Messages, Weather, Calendar,
            // Mini Player): zero muddy double-blur, soft luminous lift + crisp shallow specular rim
            // so embedded pills unify into the Dock's crystal glass instead of reading like dark stickers.
            CGFloat dim = (minDim > 1.0) ? minDim : 52.0;
            CGFloat refractH = MIN(13.0, MAX(7.0, dim * 0.22));
            CGFloat refractAmt = MIN(22.0, MAX(12.0, dim * 0.38));
            CGFloat blurR = clearGlass ? 0.0 : (tintAmount * 1.4);
            CGFloat blurOp = clearGlass ? 0.0 : MIN(0.32, tintAmount * 0.35);
            CGColorRef fillColor = darkAppearance
                ? [NSColor colorWithSRGBRed:0.92 green:0.95 blue:1.00 alpha:0.095].CGColor
                : [NSColor colorWithSRGBRed:1.00 green:1.00 blue:1.00 alpha:0.24].CGColor;
            optics = @{
                @"inputBlurRadius": @(blurR),
                @"inputBlurOpacity0": @(blurOp),
                @"inputBlurOpacity1": @(blurOp),
                @"inputBlurOpacity2": @(blurOp),
                @"inputBlurOpacity3": @(blurOp),
                @"inputBlurFillBlurRadius": @0.0,
                @"inputBlurFillDarkenOpacity": @0.0,
                @"inputBlurFillLightenOpacity": @(darkAppearance ? 0.045 : 0.0),
                @"inputInnerRefractionAmount": @(-refractAmt),
                @"inputInnerRefractionHeight": @(refractH),
                @"inputRefractionOpacity": @0.72,
                @"inputFaceColorMatrixWhite": @1.00,
                @"inputFaceColorMatrixBlack": @(darkAppearance ? 0.045 : 0.14),
                @"inputFaceColorMatrixSaturation": @1.16,
                @"inputFaceColorMatrixMaxLuma": @1.00,
                @"inputFaceColorMatrixFillColor": (__bridge id)fillColor,
                @"inputShadowAmount": @0.0,
                @"inputShadowHeight": @0.0,
                @"inputShadowOpacity": @0.0,
                @"inputRingShadowOpacity": @0.0,
                @"inputKeyFillHighlightAmount": @0.38,
                @"inputKeyFillHighlightHeight": @0.50,
                @"inputKeyFillHighlightColorBias": @0.24,
                @"inputKeyFillHighlightAngle": @1.5707963,
                @"inputKeyFillHighlightEffectOffset": @0.0,
            };
        } else if (style == DKGlassStyleLiquidSquircle) {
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
    BOOL isPill = (style == DKGlassStyleDockPill);
    BOOL isSquircle = (style == DKGlassStyleLiquidSquircle);
    BOOL isTip = (style == DKGlassStyleTooltipPill);
    if (isPill) {
        layer.opacity = darkAppearance ? 0.58f : 0.68f;
        CGColorRef kc = [NSColor colorWithWhite:1.0 alpha:darkAppearance ? 0.72 : 0.88].CGColor;
        CGColorRef fc = [NSColor colorWithWhite:1.0 alpha:darkAppearance ? 0.36 : 0.52].CGColor;
        DKSetEffectPropertyIfPresent(eff, @"keyColor", (__bridge id)kc);
        DKSetEffectPropertyIfPresent(eff, @"fillColor", (__bridge id)fc);
        DKSetEffectPropertyIfPresent(eff, @"keyHeight", @0.9);
        DKSetEffectPropertyIfPresent(eff, @"fillHeight", @0.9);
        DKSetEffectPropertyIfPresent(eff, @"keyAmount", @0.40);
        DKSetEffectPropertyIfPresent(eff, @"fillAmount", @0.24);
        DKSetEffectPropertyIfPresent(eff, @"curvature", @0.82);
        DKSetEffectPropertyIfPresent(eff, @"keyAngle", @0.785398);
        DKSetEffectPropertyIfPresent(eff, @"fillAngle", @3.926991);
        DKSetEffectPropertyIfPresent(eff, @"keySpread", @1.85);
        DKSetEffectPropertyIfPresent(eff, @"fillSpread", @1.85);
        DKSetEffectPropertyIfPresent(eff, @"diffuseHeightScale", @3.6);
        DKSetEffectPropertyIfPresent(eff, @"diffuseAmountScale", @0.16);
        return;
    }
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

static BOOL DKVisitGlassLayerTree(CALayer *layer, BOOL darkAppearance, DKGlassStyle style, CGFloat opticsDepthOverride) {
    if (!layer) return NO;
    BOOL tuned = DKTuneBackdropLayer(layer, darkAppearance, style, opticsDepthOverride);
    DKTuneSDFHighlightLayer(layer, darkAppearance, style);
    for (CALayer *child in layer.sublayers) {
        if (DKVisitGlassLayerTree(child, darkAppearance, style, opticsDepthOverride)) {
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
@property (nonatomic, strong, nullable) DKAppIconForegroundView *finishOverlay;
@property (nonatomic, strong, nullable) CAShapeLayer *finishAmbientShadow;
@property (nonatomic, strong, nullable) CAShapeLayer *finishBodyMask;
@property (nonatomic, strong, nullable) CAGradientLayer *finishRim;
@property (nonatomic, strong, nullable) CAShapeLayer *finishRimMask;
@property (nonatomic, strong, nullable) DKDockThemeScene *themeScene;
@property (nonatomic, strong) CALayer *outerRimLayer;
@property (nonatomic, strong) CALayer *innerRimLayer;
@property (nonatomic, strong) CAShapeLayer *unifiedOuterRimLayer;
@property (nonatomic, strong) CAShapeLayer *unifiedInnerRimLayer;
@property (nonatomic, strong) CAShapeLayer *fallbackMaskLayer;
@property (nonatomic, strong) CAGradientLayer *rimGradientLayer;
@property (nonatomic, strong) CAShapeLayer *rimMaskLayer;
@property (nonatomic, strong, nullable) DKAppIconForegroundView *appIconForegroundView;
@property (nonatomic, assign) CGFloat appIconPadding;
@property (nonatomic, assign) BOOL foregroundMatchesColors;
@property (nonatomic, assign) BOOL foregroundPrefersHDR;
@property (nonatomic, assign, readwrite) BOOL usesNativeGlassEffectView;
@property (nonatomic, assign, readwrite) BOOL opticsTuned;
@property (nonatomic, assign) BOOL refreshQueued;
@property (nonatomic, assign) NSSize lastTunedSize;
@property (nonatomic, assign) BOOL customGlassPathActive;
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
    return [self tuneGlassOpticsInLayerTree:rootLayer darkAppearance:darkAppearance style:style opticsDepthOverride:0.0];
}

+ (BOOL)tuneGlassOpticsInLayerTree:(nullable CALayer *)rootLayer
                    darkAppearance:(BOOL)darkAppearance
                             style:(DKGlassStyle)style
               opticsDepthOverride:(CGFloat)opticsDepthOverride {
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
        result = DKVisitGlassLayerTree(rootLayer, darkAppearance, style, opticsDepthOverride);
    } @catch (NSException *ex) {
        (void)ex;
    } @finally {
        [CATransaction commit];
    }
    return result;
}

+ (CGPathRef)createUnifiedDockPathForSize:(CGSize)totalSize
                               dockHeight:(CGFloat)dockHeight
                         dockCornerRadius:(CGFloat)dockCornerRadius
                               earCenterX:(CGFloat)earCenterX
                                 earWidth:(CGFloat)earWidth
                                earHeight:(CGFloat)earHeight
                          earCornerRadius:(CGFloat)earCornerRadius
                          earFilletRadius:(CGFloat)earFilletRadius {
    CGMutablePathRef p = CGPathCreateMutable();
    CGFloat W = MAX(0.0, totalSize.width);
    CGFloat dockH = MAX(0.0, MIN(dockHeight, totalSize.height));
    if (W <= 1.0 || dockH <= 1.0) {
        return p;
    }
    CGFloat r = MIN(dockCornerRadius, MIN(W * 0.5, dockH * 0.5));
    if (earHeight <= 0.5 || earWidth <= 4.0) {
        CGPathAddRoundedRect(p, NULL, CGRectMake(0.0, 0.0, W, dockH), r, r);
        return p;
    }

    CGFloat effEarH = MIN(earHeight, MAX(0.0, totalSize.height - dockH));
    if (effEarH <= 0.5) {
        CGPathAddRoundedRect(p, NULL, CGRectMake(0.0, 0.0, W, dockH), r, r);
        return p;
    }

    CGFloat maxEarW = MAX(12.0, W - 2.0 * r - 8.0);
    CGFloat effEarW = MIN(earWidth, maxEarW);
    CGFloat availSide = MAX(0.0, (W - 2.0 * r - effEarW) * 0.45);
    CGFloat effFillet = MIN(earFilletRadius, MIN(effEarH * 0.48, availSide));
    if (effFillet < 0.0) effFillet = 0.0;
    CGFloat effTopR = MIN(earCornerRadius, MIN(effEarW * 0.45, MAX(1.0, effEarH - effFillet)));
    if (effTopR < 1.0) effTopR = 1.0;

    CGFloat cx = (earCenterX > 0.5) ? earCenterX : (W * 0.5);
    CGFloat earL = cx - effEarW * 0.5;
    CGFloat earR = cx + effEarW * 0.5;
    CGFloat minL = r + effFillet + 2.0;
    CGFloat maxR = W - r - effFillet - 2.0;
    if (minL + effEarW > maxR) {
        earL = (W - effEarW) * 0.5;
        earR = earL + effEarW;
        effFillet = MAX(0.0, MIN(effFillet, earL - r));
    } else {
        if (earL < minL) { earL = minL; earR = earL + effEarW; }
        if (earR > maxR) { earR = maxR; earL = earR - effEarW; }
    }
    CGFloat topY = dockH + effEarH;

    // Single closed contour (AppKit Y-up): rounded Dock floor seamlessly rising via
    // concave quad-Bezier fillet shoulders into the inverted-Notch HUD ear.
    CGPathMoveToPoint(p, NULL, r, 0.0);
    CGPathAddLineToPoint(p, NULL, W - r, 0.0);
    CGPathAddArcToPoint(p, NULL, W, 0.0, W, r, r);
    CGPathAddLineToPoint(p, NULL, W, dockH - r);
    CGPathAddArcToPoint(p, NULL, W, dockH, W - r, dockH, r);

    CGPathAddLineToPoint(p, NULL, earR + effFillet, dockH);
    CGPathAddQuadCurveToPoint(p, NULL, earR, dockH, earR, dockH + effFillet);
    CGPathAddLineToPoint(p, NULL, earR, topY - effTopR);
    CGPathAddQuadCurveToPoint(p, NULL, earR, topY, earR - effTopR, topY);
    CGPathAddLineToPoint(p, NULL, earL + effTopR, topY);
    CGPathAddQuadCurveToPoint(p, NULL, earL, topY, earL, topY - effTopR);
    CGPathAddLineToPoint(p, NULL, earL, dockH + effFillet);
    CGPathAddQuadCurveToPoint(p, NULL, earL, dockH, earL - effFillet, dockH);

    CGPathAddLineToPoint(p, NULL, r, dockH);
    CGPathAddArcToPoint(p, NULL, 0.0, dockH, 0.0, dockH - r, r);
    CGPathAddLineToPoint(p, NULL, 0.0, r);
    CGPathAddArcToPoint(p, NULL, 0.0, 0.0, r, 0.0, r);
    CGPathCloseSubpath(p);
    return p;
}

+ (CGPathRef)createStandaloneBezelNotchPathForSize:(CGSize)size
                                   topCornerRadius:(CGFloat)topRadius
                                      filletRadius:(CGFloat)filletRadius {
    CGMutablePathRef p = CGPathCreateMutable();
    CGFloat W = MAX(0.0, size.width);
    CGFloat H = MAX(0.0, size.height);
    if (W <= 4.0 || H <= 1.0) return p;

    CGFloat effFillet = MIN(filletRadius, MIN(H * 0.48, W * 0.16));
    if (effFillet < 0.0) effFillet = 0.0;
    CGFloat bodyW = MAX(8.0, W - 2.0 * effFillet);
    CGFloat effTopR = MIN(topRadius, MIN(bodyW * 0.45, MAX(1.0, H - effFillet)));

    CGPathMoveToPoint(p, NULL, 0.0, 0.0);
    CGPathAddQuadCurveToPoint(p, NULL, effFillet, 0.0, effFillet, effFillet);
    CGPathAddLineToPoint(p, NULL, effFillet, H - effTopR);
    CGPathAddQuadCurveToPoint(p, NULL, effFillet, H, effFillet + effTopR, H);
    CGPathAddLineToPoint(p, NULL, W - effFillet - effTopR, H);
    CGPathAddQuadCurveToPoint(p, NULL, W - effFillet, H, W - effFillet, H - effTopR);
    CGPathAddLineToPoint(p, NULL, W - effFillet, effFillet);
    CGPathAddQuadCurveToPoint(p, NULL, W - effFillet, 0.0, W, 0.0);
    CGPathCloseSubpath(p);
    return p;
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

        // Classic macOS 14/15 FloorLayer 6-layer chrome (Dock 14.6.1 @ 0x1001728a0..0x1001744f8):
        // _shadowLayer (on self.layer) + _outerRimLayer (_rim) + _innerRimLayer (1pt white 0.15/0.70)
        // Only active on pre-macOS-26 NSVisualEffectView fallback so NSGlassEffectView's native
        // Liquid Glass specular edge never suffers double-refraction halos.
        _outerRimLayer = [CALayer layer];
        _outerRimLayer.cornerCurve = kCACornerCurveContinuous;
        _outerRimLayer.backgroundColor = NSColor.clearColor.CGColor;
        _outerRimLayer.hidden = _usesNativeGlassEffectView;
        _outerRimLayer.actions = @{ @"bounds": NSNull.null, @"position": NSNull.null, @"frame": NSNull.null, @"cornerRadius": NSNull.null, @"borderColor": NSNull.null, @"borderWidth": NSNull.null, @"shadowPath": NSNull.null, @"shadowOpacity": NSNull.null, @"opacity": NSNull.null };

        _innerRimLayer = [CALayer layer];
        _innerRimLayer.cornerCurve = kCACornerCurveContinuous;
        _innerRimLayer.backgroundColor = NSColor.clearColor.CGColor;
        _innerRimLayer.borderWidth = 1.0;
        _innerRimLayer.borderColor = NSColor.whiteColor.CGColor;
        _innerRimLayer.hidden = _usesNativeGlassEffectView;
        _innerRimLayer.actions = @{ @"bounds": NSNull.null, @"position": NSNull.null, @"frame": NSNull.null, @"cornerRadius": NSNull.null, @"opacity": NSNull.null };

        _unifiedOuterRimLayer = [CAShapeLayer layer];
        _unifiedOuterRimLayer.fillColor = nil;
        _unifiedOuterRimLayer.hidden = YES;
        _unifiedOuterRimLayer.actions = @{ @"path": NSNull.null, @"bounds": NSNull.null, @"position": NSNull.null, @"frame": NSNull.null, @"strokeColor": NSNull.null, @"lineWidth": NSNull.null, @"opacity": NSNull.null, @"hidden": NSNull.null };

        _unifiedInnerRimLayer = [CAShapeLayer layer];
        _unifiedInnerRimLayer.fillColor = nil;
        _unifiedInnerRimLayer.hidden = YES;
        _unifiedInnerRimLayer.actions = @{ @"path": NSNull.null, @"bounds": NSNull.null, @"position": NSNull.null, @"frame": NSNull.null, @"strokeColor": NSNull.null, @"lineWidth": NSNull.null, @"opacity": NSNull.null, @"hidden": NSNull.null };

        _fallbackMaskLayer = [CAShapeLayer layer];
        _fallbackMaskLayer.fillColor = NSColor.whiteColor.CGColor;
        _fallbackMaskLayer.actions = @{ @"path": NSNull.null, @"bounds": NSNull.null, @"position": NSNull.null, @"frame": NSNull.null };

        _rimGradientLayer = [CAGradientLayer layer];
        _rimGradientLayer.startPoint = CGPointMake(0.5, 1.0);
        _rimGradientLayer.endPoint = CGPointMake(0.5, 0.0);
        _rimGradientLayer.hidden = YES;
        _rimGradientLayer.actions = @{ @"bounds": NSNull.null, @"position": NSNull.null, @"frame": NSNull.null };

        _rimMaskLayer = [CAShapeLayer layer];
        _rimMaskLayer.fillColor = nil;
        _rimMaskLayer.strokeColor = NSColor.whiteColor.CGColor;
        _rimMaskLayer.actions = @{ @"path": NSNull.null, @"lineWidth": NSNull.null };
        _rimGradientLayer.mask = _rimMaskLayer;

        if (_fallbackView) {
            _rimOverlayView = [[DKAppIconForegroundView alloc] initWithFrame:self.bounds];
            _rimOverlayView.wantsLayer = YES;
            _rimOverlayView.layer.masksToBounds = NO;
            _rimOverlayView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
            [_rimOverlayView.layer addSublayer:_outerRimLayer];
            [_rimOverlayView.layer addSublayer:_innerRimLayer];
            [_rimOverlayView.layer addSublayer:_unifiedOuterRimLayer];
            [_rimOverlayView.layer addSublayer:_unifiedInnerRimLayer];
            [_rimOverlayView.layer addSublayer:_rimGradientLayer];
            [self addSubview:_rimOverlayView positioned:NSWindowAbove relativeTo:_fallbackView];
        }
        [self updateRimColors];
    }
    return self;
}

- (BOOL)supportsUnifiedBezelEar {
    if (!self.usesNativeGlassEffectView) {
        return YES;
    }
    return (self.glassView != nil && [self.glassView respondsToSelector:sel_registerName("_setPath:")]);
}

- (void)setGlassViewForTesting:(nullable NSView *)glassView usesNative:(BOOL)usesNative {
    if (self.glassView && self.glassView != glassView) {
        [self.glassView removeFromSuperview];
    }
    self.glassView = glassView;
    self.usesNativeGlassEffectView = usesNative;
    if (glassView && glassView.superview != self) {
        glassView.frame = self.bounds;
        glassView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        [self addSubview:glassView];
    }
    self.fallbackView.hidden = usesNative;
    [self syncBezelEarShape];
}

- (BOOL)isOpaque {
    return NO;
}

- (nullable NSView *)hitTest:(NSPoint)point {
    (void)point;
    return nil;
}

#pragma mark - Dock Themes (living scenes)

+ (nullable NSImage *)grainTextureForFinish:(DKDockFinish)finish {
    switch (finish) {
        case DKDockFinishBloom: return [DKDockThemeScene textureNamed:@"linen"];
        case DKDockFinishTide:  return [DKDockThemeScene textureNamed:@"caustics"];
        case DKDockFinishSnow:  return [DKDockThemeScene textureNamed:@"frost"];
        default: return nil;
    }
}

+ (BOOL)finishHidesSystemGlass:(DKDockFinish)finish {
    // Paper and solid terrain are opaque. Avoid sampling the desktop behind them.
    return finish == DKDockFinishBloom || finish == DKDockFinishMinecraft;
}

static NSDictionary<NSString *, id> *DKFinishNoActions(void) {
    static NSDictionary *actions;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        actions = @{ @"bounds": NSNull.null, @"position": NSNull.null, @"frame": NSNull.null,
                     @"path": NSNull.null, @"shadowPath": NSNull.null, @"hidden": NSNull.null,
                     @"colors": NSNull.null, @"locations": NSNull.null, @"opacity": NSNull.null,
                     @"fillColor": NSNull.null, @"strokeColor": NSNull.null, @"lineWidth": NSNull.null,
                     @"shadowRadius": NSNull.null, @"shadowOpacity": NSNull.null,
                     @"shadowOffset": NSNull.null, @"shadowColor": NSNull.null };
    });
    return actions;
}

static CGColorRef DKRGBA(CGFloat r, CGFloat g, CGFloat b, CGFloat a) {
    return [NSColor colorWithSRGBRed:r green:g blue:b alpha:a].CGColor;
}

- (void)buildFinishLayers {
    if (self.finishOverlay) return;
    self.finishOverlay = [[DKAppIconForegroundView alloc] initWithFrame:self.bounds];
    self.finishOverlay.wantsLayer = YES;
    self.finishOverlay.layer.masksToBounds = NO;
    self.finishOverlay.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    CALayer *root = self.finishOverlay.layer;
    NSDictionary *noAnim = DKFinishNoActions();

    CAShapeLayer *ambient = [CAShapeLayer layer];
    ambient.actions = noAnim;
    ambient.shadowColor = NSColor.blackColor.CGColor;
    ambient.fillColor = DKRGBA(0, 0, 0, 1);
    [root addSublayer:ambient];
    self.finishAmbientShadow = ambient;

    CAShapeLayer *bodyMask = [CAShapeLayer layer];
    bodyMask.actions = noAnim;
    bodyMask.fillColor = NSColor.whiteColor.CGColor;
    self.finishBodyMask = bodyMask;

    CAGradientLayer *rim = [CAGradientLayer layer];
    rim.actions = noAnim;
    rim.startPoint = CGPointMake(0.5, 1.0);
    rim.endPoint = CGPointMake(0.5, 0.0);
    CAShapeLayer *rimMask = [CAShapeLayer layer];
    rimMask.actions = noAnim;
    rimMask.fillColor = nil;
    rimMask.strokeColor = NSColor.whiteColor.CGColor;
    rim.mask = rimMask;
    rim.zPosition = 10;
    [root addSublayer:rim];
    self.finishRim = rim;
    self.finishRimMask = rimMask;

    [self addSubview:self.finishOverlay positioned:NSWindowAbove relativeTo:nil];
}

- (void)rebuildThemeScene {
    [self.themeScene removeFromSuperlayer];
    self.themeScene = nil;
    if (!self.finishOverlay || self.dockFinish == DKDockFinishGlass) return;
    DKDockThemeScene *scene = [[DKDockThemeScene alloc] initWithFinish:self.dockFinish];
    scene.bodyLayer.mask = self.finishBodyMask;
    scene.decorated = self.sceneDecorationsEnabled && self.glassStyle == DKGlassStyleDockFloor;
    scene.paused = self.scenePaused;
    [self.finishOverlay.layer insertSublayer:scene above:self.finishAmbientShadow];
    self.themeScene = scene;
}

- (void)teardownFinishLayers {
    [self.themeScene removeFromSuperlayer];
    self.themeScene = nil;
    [self.finishOverlay removeFromSuperview];
    self.finishOverlay = nil;
    self.finishAmbientShadow = nil;
    self.finishBodyMask = nil;
    self.finishRim = nil;
    self.finishRimMask = nil;
}

- (void)syncSystemGlassVisibilityForFinish {
    BOOL hide = [DKGlassFloorView finishHidesSystemGlass:self.dockFinish];
    BOOL custom = self.dockFinish != DKDockFinishGlass;
    if (self.glassView && self.glassView.hidden != hide) self.glassView.hidden = hide;
    if (self.fallbackView) {
        BOOL fallbackHidden = hide || self.usesNativeGlassEffectView;
        if (self.fallbackView.hidden != fallbackHidden) self.fallbackView.hidden = fallbackHidden;
    }
    if (self.rimOverlayView && self.rimOverlayView.hidden != custom) self.rimOverlayView.hidden = custom;
    if (custom) {
        self.layer.shadowOpacity = 0.0f;
        self.layer.shadowPath = NULL;
    }
}

- (void)setFinishOrientation:(DKOrientation)finishOrientation {
    if (_finishOrientation == finishOrientation) return;
    _finishOrientation = finishOrientation;
    if (self.finishOverlay) [self setNeedsLayout:YES];
}

- (void)setSceneDecorationsEnabled:(BOOL)enabled {
    if (_sceneDecorationsEnabled == enabled) return;
    _sceneDecorationsEnabled = enabled;
    self.themeScene.decorated = enabled && self.glassStyle == DKGlassStyleDockFloor;
    if (self.finishOverlay) [self setNeedsLayout:YES];
}

- (void)updateScenePointer:(NSPoint)point active:(BOOL)active {
    DKDockThemeScene *scene = self.themeScene;
    if (!scene || !scene.decorated) return;
    NSView *host = self.finishOverlay;
    NSPoint local = host ? [host convertPoint:point fromView:self] : point;
    [scene pointerMovedTo:NSPointToCGPoint(local) active:active];
}

- (void)setScenePaused:(BOOL)paused {
    if (_scenePaused == paused) return;
    _scenePaused = paused;
    self.themeScene.paused = paused;
}

// One non-interactive layer tree above the backdrop. Tooltips, app icons and
// the classic Glass Dock allocate nothing extra.
- (void)setDockFinish:(DKDockFinish)finish {
    if (_dockFinish == finish) return;
    _dockFinish = finish;
    if (finish == DKDockFinishGlass) {
        [self teardownFinishLayers];
        [self syncSystemGlassVisibilityForFinish];
        [self updateRimColors];
        [self updateRimGeometry];
        [self scheduleOpticsRefresh];
        return;
    }
    [self buildFinishLayers];
    [self rebuildThemeScene];
    [self syncSystemGlassVisibilityForFinish];
    [self updateFinishColors];
    [self setNeedsLayout:YES];
}

- (void)updateFinishColors {
    if (!self.finishOverlay) return;
    BOOL contrast = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldIncreaseContrast;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    switch (self.dockFinish) {
        case DKDockFinishSnow:
            self.finishRim.colors = @[(__bridge id)DKRGBA(0.92, 0.97, 1.0, contrast ? 0.9 : 0.50),
                                      (__bridge id)DKRGBA(0.80, 0.90, 1.0, 0.10),
                                      (__bridge id)DKRGBA(0, 0, 0, 0),
                                      (__bridge id)DKRGBA(0, 0, 0, 0.6)];
            self.finishAmbientShadow.shadowOpacity = 0.40f;
            break;
        case DKDockFinishTide:
            self.finishRim.colors = @[(__bridge id)DKRGBA(0.85, 1.0, 1.0, contrast ? 0.9 : 0.46),
                                      (__bridge id)DKRGBA(0.6, 1.0, 1.0, 0.08),
                                      (__bridge id)DKRGBA(0, 0, 0, 0),
                                      (__bridge id)DKRGBA(0, 0.05, 0.08, 0.6)];
            self.finishAmbientShadow.shadowOpacity = 0.38f;
            break;
        case DKDockFinishBloom:
            self.finishRim.colors = @[(__bridge id)DKRGBA(1, 1, 1, 0.9),
                                      (__bridge id)DKRGBA(1, 1, 1, 0.0),
                                      (__bridge id)DKRGBA(0.45, 0.37, 0.27, 0.0),
                                      (__bridge id)DKRGBA(0.45, 0.37, 0.27, contrast ? 0.85 : 0.34)];
            self.finishAmbientShadow.shadowOpacity = 0.22f;
            break;
        case DKDockFinishMinecraft:
            self.finishRim.colors = @[(__bridge id)DKRGBA(0.92, 1, 0.70, contrast ? 1 : 0.75),
                                      (__bridge id)DKRGBA(0.46, 0.76, 0.2, 0.1),
                                      (__bridge id)DKRGBA(0, 0, 0, 0.12),
                                      (__bridge id)DKRGBA(0.08, 0.04, 0.1, 0.8)];
            self.finishAmbientShadow.shadowOpacity = 0.34f;
            break;
        case DKDockFinishDusk:
            self.finishRim.colors = @[(__bridge id)DKRGBA(0.86, 0.74, 1.0, contrast ? 0.85 : 0.40),
                                      (__bridge id)DKRGBA(1.0, 0.70, 0.50, 0.06),
                                      (__bridge id)DKRGBA(0, 0, 0, 0),
                                      (__bridge id)DKRGBA(0, 0, 0, 0.5)];
            self.finishAmbientShadow.shadowOpacity = 0.34f;
            break;
        default:
            break;
    }
    self.finishRim.locations = @[@0.0, @0.25, @0.6, @1.0];
    [CATransaction commit];
}

- (void)layoutFinishSurface {
    if (!self.finishOverlay || NSIsEmptyRect(self.bounds)) return;
    CGRect b = self.bounds;
    CGFloat scale = DKGlassBackingScale(self.window);
    CGFloat hairline = 1.0 / MAX(1.0, scale);
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self.finishOverlay.frame = b;

    CGPathRef path = [self copyActiveUnifiedGlassPathForBounds:b];
    if (!path) {
        CGFloat r = MIN(self.cornerRadius, MIN(NSWidth(b), NSHeight(b)) * 0.5);
        path = CGPathCreateWithRoundedRect(b, r, r, NULL);
    }
    CGFloat thick = MIN(b.size.width, b.size.height);
    CGFloat depth = MAX(0.35, MIN(1.0, thick / 64.0));

    self.finishBodyMask.frame = b;
    self.finishBodyMask.path = path;
    self.finishRim.frame = b;
    self.finishRimMask.frame = b;
    self.finishRimMask.path = path;
    self.finishRimMask.lineWidth = 1.5 * hairline;
    self.finishAmbientShadow.frame = b;
    self.finishAmbientShadow.path = path;
    self.finishAmbientShadow.shadowPath = path;
    self.finishAmbientShadow.shadowRadius = 14.0 * depth;
    self.finishAmbientShadow.shadowOffset = CGSizeMake(0, -5.0 * depth);

    // The scene keeps the full floor height (minus a bezel ear) for its own art.
    CGFloat sceneH = b.size.height;
    if (self.bezelEarHeight > 0.5 && !self.bezelEarStandaloneMode) sceneH = MAX(4.0, sceneH - self.bezelEarHeight);
    [self.themeScene layoutInBounds:CGRectMake(0, 0, b.size.width, sceneH)
                         bodyHeight:b.size.height
                        orientation:self.finishOrientation
                              scale:scale];
    CGPathRelease(path);
    [CATransaction commit];
}

- (void)setCornerRadius:(CGFloat)cornerRadius {
    if (fabs(_cornerRadius - cornerRadius) < 0.01) return;
    _cornerRadius = cornerRadius;
    if (self.finishOverlay) [self setNeedsLayout:YES];
    if (self.glassView) {
        if (!self.customGlassPathActive) {
            DKSetGlassEffectCornerRadius(self.glassView, cornerRadius);
        }
    } else if (self.fallbackView.layer && !self.customGlassPathActive) {
        self.fallbackView.layer.cornerRadius = cornerRadius;
    }
    [self syncBezelEarShape];
    [self updateRimGeometry];
    [self scheduleOpticsRefresh];
}

- (void)setBezelEarWidth:(CGFloat)bezelEarWidth {
    if (fabs(_bezelEarWidth - bezelEarWidth) < 0.05) return;
    _bezelEarWidth = bezelEarWidth;
    [self syncBezelEarShape];
}

- (void)setBezelEarHeight:(CGFloat)bezelEarHeight {
    CGFloat clamped = MAX(0.0, bezelEarHeight);
    if (fabs(_bezelEarHeight - clamped) < 0.05) return;
    _bezelEarHeight = clamped;
    [self syncBezelEarShape];
}

- (void)setBezelEarCenterX:(CGFloat)bezelEarCenterX {
    if (fabs(_bezelEarCenterX - bezelEarCenterX) < 0.05) return;
    _bezelEarCenterX = bezelEarCenterX;
    [self syncBezelEarShape];
}

- (void)setBezelEarCornerRadius:(CGFloat)bezelEarCornerRadius {
    if (fabs(_bezelEarCornerRadius - bezelEarCornerRadius) < 0.05) return;
    _bezelEarCornerRadius = bezelEarCornerRadius;
    [self syncBezelEarShape];
}

- (void)setBezelEarFilletRadius:(CGFloat)bezelEarFilletRadius {
    if (fabs(_bezelEarFilletRadius - bezelEarFilletRadius) < 0.05) return;
    _bezelEarFilletRadius = bezelEarFilletRadius;
    [self syncBezelEarShape];
}

- (void)setBezelEarStandaloneMode:(BOOL)bezelEarStandaloneMode {
    if (_bezelEarStandaloneMode == bezelEarStandaloneMode) return;
    _bezelEarStandaloneMode = bezelEarStandaloneMode;
    [self syncBezelEarShape];
}

- (nullable CGPathRef)copyActiveUnifiedGlassPathForBounds:(CGRect)b CF_RETURNS_RETAINED {
    if (b.size.width <= 2.0 || b.size.height <= 2.0) return NULL;
    if (self.bezelEarStandaloneMode) {
        CGFloat topR = (self.bezelEarCornerRadius > 0.5) ? self.bezelEarCornerRadius : 13.0;
        CGFloat filletR = (self.bezelEarFilletRadius > 0.5) ? self.bezelEarFilletRadius : 12.0;
        return [DKGlassFloorView createStandaloneBezelNotchPathForSize:b.size
                                                       topCornerRadius:topR
                                                          filletRadius:filletR];
    }
    if (self.bezelEarHeight > 0.5 && self.bezelEarWidth > 4.0) {
        CGFloat dockH = MAX(1.0, b.size.height - self.bezelEarHeight);
        CGFloat topR = (self.bezelEarCornerRadius > 0.5) ? self.bezelEarCornerRadius : 13.0;
        CGFloat filletR = (self.bezelEarFilletRadius > 0.0) ? self.bezelEarFilletRadius : 12.0;
        return [DKGlassFloorView createUnifiedDockPathForSize:b.size
                                                   dockHeight:dockH
                                             dockCornerRadius:self.cornerRadius
                                                   earCenterX:self.bezelEarCenterX
                                                     earWidth:self.bezelEarWidth
                                                    earHeight:self.bezelEarHeight
                                              earCornerRadius:topR
                                              earFilletRadius:filletR];
    }
    return NULL;
}

- (void)syncBezelEarShape {
    CGRect b = self.bounds;
    BOOL wantsCustom = (self.bezelEarStandaloneMode || (self.bezelEarHeight > 0.5 && self.bezelEarWidth > 4.0));
    if (!wantsCustom) {
        if (self.customGlassPathActive) {
            self.customGlassPathActive = NO;
            if (self.glassView) {
                DKSetGlassEffectPath(self.glassView, NULL);
                DKSetGlassEffectCornerRadius(self.glassView, self.cornerRadius);
            } else if (self.fallbackView.layer) {
                self.fallbackView.layer.mask = nil;
                self.fallbackView.layer.cornerRadius = self.cornerRadius;
            }
            [self updateRimGeometry];
        }
        return;
    }

    CGPathRef path = [self copyActiveUnifiedGlassPathForBounds:b];
    if (!path) return;
    if (self.glassView) {
        if (!DKSetGlassEffectPath(self.glassView, path)) {
            self.customGlassPathActive = NO;
            CGFloat safeR = MIN(MIN(b.size.width, b.size.height) * 0.5, MAX(self.cornerRadius, self.bezelEarCornerRadius));
            DKSetGlassEffectCornerRadius(self.glassView, safeR);
            CGPathRelease(path);
            return;
        }
        self.customGlassPathActive = YES;
    } else if (self.fallbackView.layer) {
        self.customGlassPathActive = YES;
        self.fallbackView.layer.cornerRadius = 0.0;
        self.fallbackMaskLayer.frame = b;
        self.fallbackMaskLayer.path = path;
        if (self.fallbackView.layer.mask != self.fallbackMaskLayer) {
            self.fallbackView.layer.mask = self.fallbackMaskLayer;
        }
        [self updateRimGeometry];
    }
    CGPathRelease(path);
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
    } else if (self.glassStyle == DKGlassStyleDockPill) {
        DKSetGlassEffectStyle(self.glassView, DKRuntimeGlassEffectStyleClear);
        self.glassView.appearance = [NSAppearance appearanceNamed:(self.darkAppearance ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua)];
        DKSetGlassEffectTintColor(self.glassView, self.glassTintColor);
    } else if (self.glassStyle == DKGlassStyleLiquidSquircle) {
        // App Group tiles & pills harmonize seamlessly with Tinted Light icon glassTintColor when set!
        self.glassView.appearance = self.glassTintColor
            ? [NSAppearance appearanceNamed:(self.darkAppearance ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua)]
            : nil;
        DKSetGlassEffectTintColor(self.glassView, self.glassTintColor);
    } else if (self.glassStyle == DKGlassStyleDockFloor) {
        // Exact ModernFloorLayer (26.7.4 @ 0x1001aca74 & 27.2.1 @ 0x1000ea3b8):
        // Explicit appearance ensures Dark Glass Floor is genuinely enforced when ClearLight or
        // TintedLight icons are active under Light Mode!
        self.glassView.appearance = [NSAppearance appearanceNamed:(self.darkAppearance ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua)];
        DKSetGlassEffectTintColor(self.glassView, nil);
    } else {
        if (self.glassView.appearance != nil) {
            self.glassView.appearance = nil;
        }
        DKSetGlassEffectTintColor(self.glassView, nil);
    }
}

- (void)applyAppIconPressedFilter {
    if (!self.appIconForegroundView.layer) return;
    if (!self.appIconPressed) {
        self.appIconForegroundView.layer.filters = nil;
        return;
    }
    Class caFilterCls = NSClassFromString(@"CAFilter");
    SEL sel = sel_registerName("filterWithType:");
    if (!caFilterCls || ![caFilterCls respondsToSelector:sel]) return;
    id filter = ((id (*)(id, SEL, NSString *))objc_msgSend)(caFilterCls, sel, @"multiplyColor");
    if (!filter) return;
    @try {
        [filter setValue:@"darken" forKey:@"name"];
        CGColorRef gray40 = CGColorCreateGenericGray(0.4, 1.0);
        if (gray40) {
            [filter setValue:(__bridge id)gray40 forKey:@"inputColor"];
            CGColorRelease(gray40);
        }
        self.appIconForegroundView.layer.filters = @[filter];
    } @catch (NSException *ex) {
        (void)ex;
    }
}

- (void)setAppIconPressed:(BOOL)appIconPressed {
    if (_appIconPressed == appIconPressed) return;
    _appIconPressed = appIconPressed;
    [self applyAppIconPressedFilter];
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
        self.appIconForegroundView.layer.filters = nil;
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
    NSRect frame = NSInsetRect(self.bounds, -self.appIconPadding, -self.appIconPadding);
    if (!NSEqualRects(fgv.frame, frame)) fgv.frame = frame;

    // A fisheye sweep changes the foreground's size, not its color pipeline.
    // Backing scale and the pressed filter have dedicated change handlers.
    CALayer *fg = fgv.layer;
    if (!fgv.hidden && fg.contents == (__bridge id)cgImage &&
        (fg.compositingFilter == filterName || [filterName isEqual:fg.compositingFilter]) &&
        self.foregroundMatchesColors == allowsColorMatching && self.foregroundPrefersHDR == prefersHDR) {
        return;
    }
    fgv.hidden = NO;
    self.foregroundMatchesColors = allowsColorMatching;
    self.foregroundPrefersHDR = prefersHDR;
    fg.contents = (__bridge id)cgImage;
    fg.compositingFilter = filterName;
    if ([fg respondsToSelector:sel_registerName("setAllowsColorMatching:")]) {
        ((void (*)(id, SEL, BOOL))objc_msgSend)(fg, sel_registerName("setAllowsColorMatching:"), allowsColorMatching);
    }
    DKSetLayerDynamicRange(fg, prefersHDR);
    fg.contentsScale = DKGlassBackingScale(self.window);
    [self applyAppIconPressedFilter];
}

- (void)updateRimColors {
    if (self.usesNativeGlassEffectView) {
        self.outerRimLayer.hidden = YES;
        self.innerRimLayer.hidden = YES;
        self.rimGradientLayer.hidden = YES;
        self.layer.shadowOpacity = 0.0f;
        self.layer.shadowPath = NULL;
        return;
    }

    NSWorkspace *ws = NSWorkspace.sharedWorkspace;
    BOOL highContrast = ws.accessibilityDisplayShouldIncreaseContrast;
    BOOL reduceTransparency = ws.accessibilityDisplayShouldReduceTransparency;

    if (self.fallbackView) {
        self.fallbackView.appearance = [NSAppearance appearanceNamed:(self.darkAppearance ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua)];
        self.fallbackView.material = self.darkAppearance ? NSVisualEffectMaterialHUDWindow : NSVisualEffectMaterialPopover;
        self.fallbackView.layer.backgroundColor = reduceTransparency
            ? [NSColor colorWithWhite:(self.darkAppearance ? 0.14 : 0.90) alpha:1.0].CGColor
            : NSColor.clearColor.CGColor;
    }

    if (self.glassStyle == DKGlassStyleDockFloor && self.dockFinish == DKDockFinishGlass) {
        // Exact macOS 14.6.1 / 15.8.4 FloorLayer._shadowLayer (0x1001728a0):
        // shadowOpacity = 0.25f, shadowRadius = 20.0, shadowOffset = (0, 0).
        self.layer.shadowColor = NSColor.blackColor.CGColor;
        self.layer.shadowOpacity = 0.25f;
        self.layer.shadowRadius = 20.0;
        self.layer.shadowOffset = CGSizeZero;
    } else {
        self.layer.shadowOpacity = 0.0f;
        self.layer.shadowPath = NULL;
    }

    // Exact macOS 14.6.1 / 15.8.4 FloorLayer._innerRimLayer (0x100172948, 0x10017397c):
    // 1.0pt solid white border at opacity 0.15 (normal & ReduceTransparency) or 0.70 (IncreaseContrast).
    self.innerRimLayer.hidden = NO;
    self.innerRimLayer.borderWidth = 1.0;
    self.innerRimLayer.borderColor = NSColor.whiteColor.CGColor;
    self.innerRimLayer.opacity = highContrast ? 0.70f : 0.15f;

    // Exact macOS 14.6.1 / 15.8.4 FloorLayer._rim outer dark rim (0x1001729dc):
    // - IncreaseContrast: solid black opacity 0.70, inset -1.0pt, cornerRadius r + 1.0
    // - Dark normal:      solid black opacity 0.50, inset -0.5pt, cornerRadius r + 0.5
    // - Light normal:     shadowOpacity 0.35, shadowRadius 0.625, inset 0
    self.outerRimLayer.hidden = NO;
    if (highContrast) {
        self.outerRimLayer.borderWidth = 1.0;
        self.outerRimLayer.borderColor = NSColor.blackColor.CGColor;
        self.outerRimLayer.opacity = 0.70f;
        self.outerRimLayer.shadowOpacity = 0.0f;
    } else if (self.darkAppearance) {
        self.outerRimLayer.borderWidth = 0.5;
        self.outerRimLayer.borderColor = NSColor.blackColor.CGColor;
        self.outerRimLayer.opacity = 0.50f;
        self.outerRimLayer.shadowOpacity = 0.0f;
    } else {
        self.outerRimLayer.borderWidth = 0.5;
        self.outerRimLayer.borderColor = [NSColor colorWithWhite:0.0 alpha:0.22].CGColor;
        self.outerRimLayer.opacity = 1.0f;
        self.outerRimLayer.shadowColor = NSColor.blackColor.CGColor;
        self.outerRimLayer.shadowOpacity = 0.35f;
        self.outerRimLayer.shadowRadius = 0.625;
        self.outerRimLayer.shadowOffset = CGSizeZero;
    }
    self.rimGradientLayer.hidden = YES;
}

- (void)updateRimGeometry {
    if (!self.rimOverlayView) return;
    CGRect b = self.rimOverlayView.bounds;
    if (b.size.width <= 2 || b.size.height <= 2) return;
    CGFloat scale = DKGlassBackingScale(self.window);
    CGFloat clampedR = MIN(self.cornerRadius, MIN(b.size.width, b.size.height) * 0.5);
    BOOL highContrast = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldIncreaseContrast;

    if (self.customGlassPathActive) {
        CGPathRef unified = [self copyActiveUnifiedGlassPathForBounds:b];
        if (unified) {
            self.outerRimLayer.hidden = YES;
            self.innerRimLayer.hidden = YES;
            self.unifiedOuterRimLayer.hidden = NO;
            self.unifiedInnerRimLayer.hidden = NO;

            self.unifiedInnerRimLayer.contentsScale = scale;
            self.unifiedInnerRimLayer.frame = b;
            self.unifiedInnerRimLayer.path = unified;
            self.unifiedInnerRimLayer.strokeColor = NSColor.whiteColor.CGColor;
            self.unifiedInnerRimLayer.lineWidth = 1.0;
            self.unifiedInnerRimLayer.opacity = highContrast ? 0.70f : 0.16f;

            self.unifiedOuterRimLayer.contentsScale = scale;
            self.unifiedOuterRimLayer.frame = b;
            self.unifiedOuterRimLayer.path = unified;
            self.unifiedOuterRimLayer.strokeColor = NSColor.blackColor.CGColor;
            self.unifiedOuterRimLayer.lineWidth = highContrast ? 1.5 : 0.8;
            self.unifiedOuterRimLayer.opacity = highContrast ? 0.70f : (self.darkAppearance ? 0.45f : 0.22f);

            if (!self.usesNativeGlassEffectView && self.glassStyle == DKGlassStyleDockFloor) {
                self.layer.shadowPath = unified;
            } else {
                self.layer.shadowPath = NULL;
            }
            CGPathRelease(unified);
            return;
        }
    }

    self.unifiedOuterRimLayer.hidden = YES;
    self.unifiedInnerRimLayer.hidden = YES;
    if (!self.usesNativeGlassEffectView) {
        self.outerRimLayer.hidden = NO;
        self.innerRimLayer.hidden = NO;
    }

    self.innerRimLayer.contentsScale = scale;
    self.innerRimLayer.frame = b;
    self.innerRimLayer.cornerRadius = clampedR;

    CGFloat outerExpand = highContrast ? 1.0 : (self.darkAppearance ? 0.5 : 0.0);
    self.outerRimLayer.contentsScale = scale;
    self.outerRimLayer.frame = CGRectInset(b, -outerExpand, -outerExpand);
    self.outerRimLayer.cornerRadius = clampedR + outerExpand;
    if (!highContrast && !self.darkAppearance) {
        CGPathRef op = CGPathCreateWithRoundedRect(self.outerRimLayer.bounds, clampedR, clampedR, NULL);
        self.outerRimLayer.shadowPath = op;
        CGPathRelease(op);
    } else {
        self.outerRimLayer.shadowPath = NULL;
    }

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
    [self syncBezelEarShape];
    [self layoutFinishSurface];
    [self updateRimGeometry];
    if (self.glassStyle != DKGlassStyleAppIcon &&
        (!self.opticsTuned || !NSEqualSizes(self.bounds.size, self.lastTunedSize))) {
        [self scheduleOpticsRefresh];
    }
}

- (void)viewDidChangeBackingProperties {
    [super viewDidChangeBackingProperties];
    [self layoutFinishSurface];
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
    if (self.glassStyle == DKGlassStyleDockFloor && self.usesNativeGlassEffectView) {
        dark = [DKIconAppearanceMonitor requiresDarkGlassFloorForStyle:DKIconAppearanceMonitor.sharedMonitor.style
                                                              darkDock:dark];
    }
    if (self.dockFinish != DKDockFinishGlass) dark = [DKDockThemeScene finishIsDark:self.dockFinish];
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
    [self updateFinishColors];
    if (self.glassStyle == DKGlassStyleAppIcon) {
        [self syncAppIconGlassAppearance];
        self.opticsTuned = YES;
        return;
    }
    if (!self.window || !self.glassView.layer) {
        self.opticsTuned = NO;
        return;
    }
    // Honor self.darkAppearance directly so forced Dark Glass Floor (ClearLight / TintedLight on Light Mode)
    // tunes backdrop optics to dark glass rather than clobbering back to the window's Aqua Light appearance.
    // Hold nominal Dock floor depth steady while the bezel ear grows upward so refraction never shifts!
    CGFloat depthOverride = 0.0;
    if (self.glassStyle == DKGlassStyleDockFloor && self.bezelEarHeight > 0.5 && !self.bezelEarStandaloneMode) {
        depthOverride = MAX(42.0, self.bounds.size.height - self.bezelEarHeight);
    }
    self.opticsTuned = [DKGlassFloorView tuneGlassOpticsInLayerTree:self.glassView.layer
                                                     darkAppearance:self.darkAppearance
                                                              style:self.glassStyle
                                                opticsDepthOverride:depthOverride];
    if (self.opticsTuned) self.lastTunedSize = self.bounds.size;
}

@end

#pragma mark - DKLabelWindow (Exact DOCKLabelLayer 14pt + 11pt Glass Pill)

@interface DKLabelWindow ()
@property (nonatomic, strong) DKGlassFloorView *glassBg;
@property (nonatomic, strong, readwrite) NSTextField *titleField;
@property (nonatomic, strong, readwrite) NSTextField *subtitleField;
@property (nonatomic, assign) NSSize measuredSize;
@property (nonatomic, assign) BOOL opticsRefreshPending;
@end

@implementation DKLabelWindow

+ (CGFloat)minimumHeightForNativeGlass:(BOOL)nativeGlass {
    // Exact ECCartoucheGlassLayerController (26/27: 26pt) vs ECCartoucheBackdropLayerController (14/15: 24pt).
    return nativeGlass ? 26.0 : 24.0;
}

+ (CGFloat)preferredCornerRadiusForHeight:(CGFloat)height
                              hasSubtitle:(BOOL)hasSubtitle
                              nativeGlass:(BOOL)nativeGlass {
    if (!nativeGlass) {
        // Exact Dock 14.6.1 / 15.8.4 LabelBackdropFactory @ 0x10007a420 (fmov d0, 4.0).
        return 4.0;
    }
    // Exact Dock 26.7.4 / 27.2.1 ECCartoucheGlassLayerController size=1 (fmov d0, 13.0).
    return hasSubtitle ? 13.0 : MIN(13.0, height * 0.5);
}

- (instancetype)init {
    self = [super initWithContentRect:NSMakeRect(0, 0, 120, 26)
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

        NSView *root = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 120, 26)];
        root.wantsLayer = YES;
        self.contentView = root;

        _glassBg = [[DKGlassFloorView alloc] initWithFrame:root.bounds];
        _glassBg.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        _glassBg.glassStyle = DKGlassStyleTooltipPill;
        _glassBg.cornerRadius = [DKLabelWindow preferredCornerRadiusForHeight:26.0
                                                                  hasSubtitle:NO
                                                                  nativeGlass:_glassBg.usesNativeGlassEffectView];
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
    BOOL nativeGlass = self.glassBg.usesNativeGlassEffectView;
    BOOL shadow = !nativeGlass || NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceTransparency;
    BOOL showing = self.isVisible;
    BOOL appearanceChanged = !showing || self.glassBg.darkAppearance != dark || self.hasShadow != shadow;
    if (appearanceChanged) {
        self.glassBg.darkAppearance = dark;
        self.hasShadow = shadow;
        self.titleField.textColor = dark
            ? [NSColor colorWithWhite:1.0 alpha:0.95]
            : [NSColor colorWithWhite:0.08 alpha:0.94];
        self.subtitleField.textColor = dark
            ? [NSColor colorWithWhite:1.0 alpha:0.70]
            : [NSColor colorWithWhite:0.08 alpha:0.65];
    }

    // Only the anchor normally changes while magnifying. Reuse text metrics
    // and move the panel without forcing display or reordering it every frame.
    BOOL hasSub = subtitle.length > 0;
    BOOL contentChanged = NSIsEmptyRect(self.glassBg.frame) || self.measuredSize.width == 0 ||
                          ![self.titleField.stringValue isEqualToString:title] ||
                          ![self.subtitleField.stringValue isEqualToString:subtitle ?: @""];
    CGFloat textH = 0, subH = 0;
    CGFloat padX = nativeGlass ? 13.0 : 10.0;
    CGFloat padY = hasSub ? 5.0 : 4.0;
    if (contentChanged) {
        self.titleField.stringValue = title;
        [self.titleField sizeToFit];
        NSSize titleSz = self.titleField.frame.size;
        CGFloat maxW = 420.0;
        CGFloat textW = MIN(maxW, ceil(titleSz.width) + 4.0);
        textH = ceil(titleSz.height);

        if (hasSub) {
            self.subtitleField.hidden = NO;
            self.subtitleField.stringValue = subtitle;
            [self.subtitleField sizeToFit];
            NSSize subSz = self.subtitleField.frame.size;
            textW = MIN(maxW, MAX(textW, ceil(subSz.width) + 4.0));
            subH = ceil(subSz.height) + 1.0;
        } else {
            self.subtitleField.hidden = YES;
            self.subtitleField.stringValue = @"";
        }

        // Exact era-calibrated tooltip geometry:
        // - macOS 26/27 (ECCartoucheGlassLayerController): minH=26pt, radius=13pt capsule
        // - macOS 14/15 (ECCartoucheBackdropLayerController @ 0x10007a420): minH=24pt, radius=4pt
        CGFloat minH = [DKLabelWindow minimumHeightForNativeGlass:nativeGlass];
        CGFloat w = ceil(textW + 2.0 * padX);
        CGFloat h = MAX(minH, ceil(textH + subH + 2.0 * padY));
        self.measuredSize = NSMakeSize(w, h);
    }
    CGFloat w = self.measuredSize.width;
    CGFloat h = self.measuredSize.height;
    CGFloat gap = nativeGlass ? 16.0 : 12.0;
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

    // A new label changes size and position together. Send one window update.
    NSRect target = NSMakeRect(x, y, w, h);
    if (!NSEqualRects(self.frame, target)) [self setFrame:target display:NO];
    if (contentChanged) {
        self.glassBg.cornerRadius = [DKLabelWindow preferredCornerRadiusForHeight:h
                                                                      hasSubtitle:hasSub
                                                                      nativeGlass:nativeGlass];
        self.glassBg.frame = NSMakeRect(0, 0, w, h);

        if (hasSub) {
            self.titleField.frame = NSMakeRect(padX, padY + subH, w - 2.0 * padX, textH);
            self.subtitleField.frame = NSMakeRect(padX, padY, w - 2.0 * padX, subH);
        } else {
            self.titleField.frame = NSMakeRect(padX, floor((h - textH) * 0.5) - 0.5, w - 2.0 * padX, textH);
        }
    }
    if (!showing) [self orderFrontRegardless];
    if (!appearanceChanged && !contentChanged) return;
    [self.glassBg refreshOptics];
    [self invalidateShadow];
    if (self.opticsRefreshPending) return;
    self.opticsRefreshPending = YES;
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(40 * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
        DKLabelWindow *panel = weakSelf;
        panel.opticsRefreshPending = NO;
        if (panel.isVisible) [panel.glassBg refreshOptics];
    });
}

- (void)hideTooltip {
    if (self.isVisible) [self orderOut:nil];
}

@end
