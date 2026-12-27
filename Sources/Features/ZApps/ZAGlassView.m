#import "ZAGlassView.h"
#import <QuartzCore/QuartzCore.h>
#import <objc/message.h>

typedef NS_ENUM(NSInteger, ZAGlassEffectStyle) {
    ZAGlassEffectStyleRegular = 0,
    ZAGlassEffectStyleClear   = 1,
};

@interface ZAGlassView ()
@property (nonatomic, strong, nullable) NSView *nativeGlassView;
@property (nonatomic, strong, nullable) NSVisualEffectView *fallbackVisualEffectView;
@property (nonatomic, strong) CALayer *rimBorderLayer;
@property (nonatomic, assign) BOOL usesNativeLiquidGlass;
@end

@implementation ZAGlassView

- (instancetype)initWithFrame:(NSRect)frameRect cornerRadius:(CGFloat)cornerRadius {
    self = [super initWithFrame:frameRect];
    if (!self) return nil;

    _cornerRadius = cornerRadius;
    self.wantsLayer = YES;
    self.layer.masksToBounds = YES;
    self.layer.cornerRadius = cornerRadius;
    self.layer.cornerCurve = kCACornerCurveContinuous;

    Class glassClass = NSClassFromString(@"NSGlassEffectView");
    if (glassClass) {
        NSView *gv = [[glassClass alloc] initWithFrame:self.bounds];
        gv.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;

        SEL setStyleSel = sel_registerName("setStyle:");
        if ([gv respondsToSelector:setStyleSel]) {
            ((void (*)(id, SEL, NSInteger))objc_msgSend)(gv, setStyleSel, (NSInteger)ZAGlassEffectStyleRegular);
        }
        SEL setRadiusSel = sel_registerName("setCornerRadius:");
        if ([gv respondsToSelector:setRadiusSel]) {
            ((void (*)(id, SEL, CGFloat))objc_msgSend)(gv, setRadiusSel, cornerRadius);
        }

        [self addSubview:gv];
        _nativeGlassView = gv;
        _usesNativeLiquidGlass = YES;
    } else {
        NSVisualEffectView *vev = [[NSVisualEffectView alloc] initWithFrame:self.bounds];
        vev.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        vev.blendingMode = NSVisualEffectBlendingModeBehindWindow;
        vev.material = NSVisualEffectMaterialHUDWindow;
        vev.state = NSVisualEffectStateActive;
        vev.wantsLayer = YES;
        vev.layer.cornerRadius = cornerRadius;
        vev.layer.cornerCurve = kCACornerCurveContinuous;
        vev.layer.masksToBounds = YES;
        [self addSubview:vev];
        _fallbackVisualEffectView = vev;
        _usesNativeLiquidGlass = NO;
    }

    // Subtle crisp 0.75pt continuous specular perimeter rim (enhances fallback; stays ultra-light on native glass)
    _rimBorderLayer = [CALayer layer];
    _rimBorderLayer.frame = self.bounds;
    _rimBorderLayer.cornerRadius = cornerRadius;
    _rimBorderLayer.cornerCurve = kCACornerCurveContinuous;
    _rimBorderLayer.borderWidth = _usesNativeLiquidGlass ? 0.5 : 1.0;
    _rimBorderLayer.zPosition = 999.0;
    [self.layer addSublayer:_rimBorderLayer];

    [self refreshAppearance];
    return self;
}

- (BOOL)isDarkAppearance {
    NSAppearance *app = self.effectiveAppearance ?: NSApp.effectiveAppearance;
    NSAppearanceName best = [app bestMatchFromAppearancesWithNames:@[
        NSAppearanceNameDarkAqua,
        NSAppearanceNameAqua,
    ]];
    return [best isEqualToString:NSAppearanceNameDarkAqua];
}

- (void)setCornerRadius:(CGFloat)cornerRadius {
    _cornerRadius = cornerRadius;
    self.layer.cornerRadius = cornerRadius;
    self.rimBorderLayer.cornerRadius = cornerRadius;
    if (self.nativeGlassView) {
        SEL setRadiusSel = sel_registerName("setCornerRadius:");
        if ([self.nativeGlassView respondsToSelector:setRadiusSel]) {
            ((void (*)(id, SEL, CGFloat))objc_msgSend)(self.nativeGlassView, setRadiusSel, cornerRadius);
        }
    }
    if (self.fallbackVisualEffectView.layer) {
        self.fallbackVisualEffectView.layer.cornerRadius = cornerRadius;
    }
}

- (void)layout {
    [super layout];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self.rimBorderLayer.frame = self.bounds;
    [CATransaction commit];
}

- (void)viewDidChangeEffectiveAppearance {
    [super viewDidChangeEffectiveAppearance];
    [self refreshAppearance];
}

- (void)refreshAppearance {
    BOOL dark = self.isDarkAppearance;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (self.usesNativeLiquidGlass) {
        // Pure authentic macOS 26/27 Regular Liquid Glass matching Spotlight FluidWindow 1:1
        // (zero muddy tint override — lets native refractive glass edge & wallpaper diffusion shine through!)
        SEL setTintSel = sel_registerName("setTintColor:");
        if ([self.nativeGlassView respondsToSelector:setTintSel]) {
            NSColor *tint = dark
                ? [NSColor colorWithSRGBRed:0.06 green:0.07 blue:0.09 alpha:0.10]
                : [NSColor colorWithSRGBRed:0.98 green:0.99 blue:1.00 alpha:0.08];
            ((void (*)(id, SEL, NSColor *))objc_msgSend)(self.nativeGlassView, setTintSel, tint);
        }
        self.rimBorderLayer.borderColor = dark
            ? [NSColor colorWithWhite:1.0 alpha:0.22].CGColor
            : [NSColor colorWithWhite:1.0 alpha:0.55].CGColor;
    } else {
        self.fallbackVisualEffectView.material = dark
            ? NSVisualEffectMaterialHUDWindow
            : NSVisualEffectMaterialPopover;
        self.rimBorderLayer.borderColor = dark
            ? [NSColor colorWithWhite:1.0 alpha:0.22].CGColor
            : [NSColor colorWithWhite:0.0 alpha:0.12].CGColor;
    }
    [CATransaction commit];
}

+ (NSImage *)appsMonochromeGlyphWithSize:(NSSize)size color:(NSColor *)color {
    NSImage *img = [NSImage imageWithSize:size flipped:NO drawingHandler:^BOOL(NSRect dstRect) {
        CGFloat w = dstRect.size.width;
        CGFloat h = dstRect.size.height;
        CGFloat lw = MAX(1.55, w * 0.085);

        [color setStroke];

        // Exact Apple App Store / Apps monochrome 'A' tripod sticks with rounded caps
        // Left diagonal leg (top-center-right -> bottom-left)
        NSBezierPath *leftLeg = [NSBezierPath bezierPath];
        leftLeg.lineWidth = lw;
        leftLeg.lineCapStyle = NSLineCapStyleRound;
        [leftLeg moveToPoint:NSMakePoint(w * 0.56, h * 0.86)];
        [leftLeg lineToPoint:NSMakePoint(w * 0.18, h * 0.16)];
        [leftLeg stroke];

        // Right diagonal leg (top-center-left -> bottom-right, crossing left leg at apex)
        NSBezierPath *rightLeg = [NSBezierPath bezierPath];
        rightLeg.lineWidth = lw;
        rightLeg.lineCapStyle = NSLineCapStyleRound;
        [rightLeg moveToPoint:NSMakePoint(w * 0.44, h * 0.86)];
        [rightLeg lineToPoint:NSMakePoint(w * 0.82, h * 0.16)];
        [rightLeg stroke];

        // Horizontal crossbar (broken slightly before right leg just like Apple's Apps glyph)
        NSBezierPath *barLeft = [NSBezierPath bezierPath];
        barLeft.lineWidth = lw;
        barLeft.lineCapStyle = NSLineCapStyleRound;
        [barLeft moveToPoint:NSMakePoint(w * 0.14, h * 0.36)];
        [barLeft lineToPoint:NSMakePoint(w * 0.62, h * 0.36)];
        [barLeft stroke];

        NSBezierPath *barRight = [NSBezierPath bezierPath];
        barRight.lineWidth = lw;
        barRight.lineCapStyle = NSLineCapStyleRound;
        [barRight moveToPoint:NSMakePoint(w * 0.77, h * 0.36)];
        [barRight lineToPoint:NSMakePoint(w * 0.86, h * 0.36)];
        [barRight stroke];

        return YES;
    }];
    img.template = NO;
    return img;
}

@end
