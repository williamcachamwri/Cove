#import "DKDockThemeScene.h"
#import <CoreImage/CoreImage.h>
#import <math.h>

#pragma mark - Deterministic randomness

static uint32_t DKSceneNext(uint32_t *s) {
    uint32_t x = *s;
    x ^= x << 13; x ^= x >> 17; x ^= x << 5;
    *s = x ? x : 0x6D2B79F5u;
    return *s;
}

static CGFloat DKSceneRand(uint32_t *s) {
    return (CGFloat)(DKSceneNext(s) & 0xFFFFFF) / (CGFloat)0xFFFFFF;
}

static CGColorRef DKSceneRGBA(CGFloat r, CGFloat g, CGFloat b, CGFloat a) {
    return [NSColor colorWithSRGBRed:r green:g blue:b alpha:a].CGColor;
}

static NSDictionary<NSString *, id> *DKSceneNoActions(void) {
    static NSDictionary *actions;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSArray *keys = @[@"bounds", @"position", @"frame", @"path", @"hidden", @"opacity",
                          @"contents", @"colors", @"locations", @"transform", @"sublayers",
                          @"emitterPosition", @"emitterSize", @"birthRate", @"instanceCount",
                          @"instanceTransform", @"backgroundColor", @"anchorPoint", @"speed"];
        NSMutableDictionary *d = [NSMutableDictionary dictionary];
        for (NSString *k in keys) d[k] = NSNull.null;
        actions = d;
    });
    return actions;
}

static void DKSceneQuiet(CALayer *layer) {
    layer.actions = DKSceneNoActions();
}

static CALayer *DKSceneLayer(void) {
    CALayer *l = [CALayer layer];
    DKSceneQuiet(l);
    return l;
}

static CAShapeLayer *DKSceneShape(CGPathRef path, CGColorRef fill) {
    CAShapeLayer *s = [CAShapeLayer layer];
    DKSceneQuiet(s);
    s.path = path;
    s.fillColor = fill;
    s.strokeColor = nil;
    return s;
}

#pragma mark - Procedural sprites & textures

static CGContextRef DKSceneBitmap(size_t w, size_t h) {
    CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef ctx = CGBitmapContextCreate(NULL, w, h, 8, w * 4, cs,
                                             kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(cs);
    return ctx;
}

static CGImageRef DKSceneFinish(CGContextRef ctx) CF_RETURNS_RETAINED {
    if (!ctx) return NULL;
    CGImageRef img = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    return img;
}

static void DKSceneLine(CGContextRef c, CGFloat x0, CGFloat y0, CGFloat x1, CGFloat y1) {
    CGContextMoveToPoint(c, x0, y0);
    CGContextAddLineToPoint(c, x1, y1);
    CGContextStrokePath(c);
}

static CGImageRef DKSceneCreateSprite(NSString *name) CF_RETURNS_RETAINED {
    if ([name isEqualToString:@"glow"]) {
        CGContextRef c = DKSceneBitmap(32, 32);
        CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
        CGFloat comps[] = {1, 1, 1, 1,  1, 1, 1, 0.35,  1, 1, 1, 0};
        CGFloat locs[] = {0, 0.25, 1};
        CGGradientRef g = CGGradientCreateWithColorComponents(cs, comps, locs, 3);
        CGContextDrawRadialGradient(c, g, CGPointMake(16, 16), 0, CGPointMake(16, 16), 16, 0);
        CGGradientRelease(g);
        CGColorSpaceRelease(cs);
        return DKSceneFinish(c);
    }
    if ([name isEqualToString:@"spark"]) {
        CGContextRef c = DKSceneBitmap(32, 32);
        CGContextSetRGBFillColor(c, 1, 1, 1, 1);
        CGMutablePathRef p = CGPathCreateMutable();
        CGPathMoveToPoint(p, NULL, 16, 1);
        CGPathAddQuadCurveToPoint(p, NULL, 17, 15, 31, 16);
        CGPathAddQuadCurveToPoint(p, NULL, 17, 17, 16, 31);
        CGPathAddQuadCurveToPoint(p, NULL, 15, 17, 1, 16);
        CGPathAddQuadCurveToPoint(p, NULL, 15, 15, 16, 1);
        CGContextAddPath(c, p);
        CGContextFillPath(c);
        CGPathRelease(p);
        return DKSceneFinish(c);
    }
    if ([name isEqualToString:@"bubble"]) {
        CGContextRef c = DKSceneBitmap(32, 32);
        CGContextSetRGBStrokeColor(c, 1, 1, 1, 0.85);
        CGContextSetLineWidth(c, 2.0);
        CGContextStrokeEllipseInRect(c, CGRectMake(3, 3, 26, 26));
        CGContextSetRGBFillColor(c, 1, 1, 1, 0.9);
        CGContextFillEllipseInRect(c, CGRectMake(17, 19, 6, 5));
        return DKSceneFinish(c);
    }
    if ([name isEqualToString:@"petal"]) {
        CGContextRef c = DKSceneBitmap(28, 20);
        CGMutablePathRef p = CGPathCreateMutable();
        CGPathMoveToPoint(p, NULL, 2, 10);
        CGPathAddCurveToPoint(p, NULL, 8, 19, 22, 18, 26, 10);
        CGPathAddCurveToPoint(p, NULL, 22, 3, 8, 1, 2, 10);
        CGContextAddPath(c, p);
        CGContextSetRGBFillColor(c, 1, 1, 1, 1);
        CGContextFillPath(c);
        CGContextSetRGBStrokeColor(c, 0, 0, 0, 0.12);
        CGContextSetLineWidth(c, 1);
        CGContextMoveToPoint(c, 4, 10);
        CGContextAddQuadCurveToPoint(c, 14, 12, 24, 10);
        CGContextStrokePath(c);
        CGPathRelease(p);
        return DKSceneFinish(c);
    }
    if ([name isEqualToString:@"flake"]) {
        // A real six-armed crystal around a soft core, so close flakes read as snow, not dots.
        CGContextRef c = DKSceneBitmap(32, 32);
        CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
        CGFloat comps[] = {1, 1, 1, 0.95,  1, 1, 1, 0};
        CGFloat locs[] = {0, 1};
        CGGradientRef g = CGGradientCreateWithColorComponents(cs, comps, locs, 2);
        CGContextDrawRadialGradient(c, g, CGPointMake(16, 16), 0, CGPointMake(16, 16), 7, 0);
        CGGradientRelease(g);
        CGColorSpaceRelease(cs);
        CGContextSetRGBStrokeColor(c, 1, 1, 1, 0.95);
        CGContextSetLineCap(c, kCGLineCapRound);
        CGContextSetLineWidth(c, 1.7);
        for (int k = 0; k < 6; ++k) {
            CGFloat a = k * M_PI / 3.0;
            CGFloat ex = 16 + cos(a) * 13, ey = 16 + sin(a) * 13;
            DKSceneLine(c, 16, 16, ex, ey);
            CGFloat bx = 16 + cos(a) * 8, by = 16 + sin(a) * 8;
            DKSceneLine(c, bx, by, bx + cos(a + 0.75) * 4, by + sin(a + 0.75) * 4);
            DKSceneLine(c, bx, by, bx + cos(a - 0.75) * 4, by + sin(a - 0.75) * 4);
        }
        return DKSceneFinish(c);
    }
    return NULL;
}

static CGImageRef DKCreatePixelSprite(NSString *name) CF_RETURNS_RETAINED;

// Tileable 256px textures, drawn with wrap-around so the seams vanish.
static CGImageRef DKSceneCreateTexture(NSString *name) CF_RETURNS_RETAINED {
    const size_t px = 256;
    CGFloat S = (CGFloat)px;
    CGContextRef c = DKSceneBitmap(px, px);
    if (!c) return NULL;
    uint32_t seed = (uint32_t)name.hash | 1u;
    if ([name isEqualToString:@"caustics"]) {
        // Underwater light web: bright wandering filaments with a soft halo.
        CGContextSetLineCap(c, kCGLineCapRound);
        for (int pass = 0; pass < 2; ++pass) {
            for (int i = 0; i < 34; ++i) {
                CGFloat x = DKSceneRand(&seed) * S, y = DKSceneRand(&seed) * S;
                CGFloat len = S * (0.18 + 0.30 * DKSceneRand(&seed));
                CGFloat a = DKSceneRand(&seed) * M_PI * 2;
                CGFloat bend = (DKSceneRand(&seed) - 0.5) * len * 0.9;
                CGContextSetRGBStrokeColor(c, 0.80, 1.0, 0.98, pass == 0 ? 0.16 : 0.75);
                CGContextSetLineWidth(c, pass == 0 ? 7.0 : 1.4 + DKSceneRand(&seed) * 1.2);
                for (int dx = -1; dx <= 1; ++dx) for (int dy = -1; dy <= 1; ++dy) {
                    CGFloat ox = x + dx * S, oy = y + dy * S;
                    CGFloat ex = ox + cos(a) * len, ey = oy + sin(a) * len;
                    CGContextMoveToPoint(c, ox, oy);
                    CGContextAddQuadCurveToPoint(c, (ox + ex) * 0.5 - sin(a) * bend, (oy + ey) * 0.5 + cos(a) * bend, ex, ey);
                    CGContextStrokePath(c);
                }
            }
        }
    } else if ([name isEqualToString:@"frost"]) {
        // Frosted window pane: soft breath clouds, fine rime, and a few crystals.
        for (int i = 0; i < 34; ++i) {
            CGFloat x = DKSceneRand(&seed) * S, y = DKSceneRand(&seed) * S;
            CGFloat r = S * (0.05 + 0.12 * DKSceneRand(&seed));
            CGContextSetRGBFillColor(c, 1, 1, 1, 0.022);
            for (int dx = -1; dx <= 1; ++dx) for (int dy = -1; dy <= 1; ++dy)
                CGContextFillEllipseInRect(c, CGRectMake(x - r + dx * S, y - r + dy * S, r * 2, r * 2));
        }
        for (int i = 0; i < (int)(px * px / 16); ++i) {
            CGFloat x = DKSceneRand(&seed) * S, y = DKSceneRand(&seed) * S;
            CGContextSetRGBFillColor(c, 1, 1, 1, 0.03 + 0.09 * DKSceneRand(&seed));
            CGContextFillRect(c, CGRectMake(x, y, 1, 1));
        }
        CGContextSetLineCap(c, kCGLineCapRound);
        for (int i = 0; i < 9; ++i) {
            CGFloat x = DKSceneRand(&seed) * S, y = DKSceneRand(&seed) * S;
            CGFloat r = 4.0 + DKSceneRand(&seed) * 6.0;
            CGFloat rot = DKSceneRand(&seed) * M_PI;
            CGContextSetRGBStrokeColor(c, 1, 1, 1, 0.14 + 0.12 * DKSceneRand(&seed));
            CGContextSetLineWidth(c, 0.7);
            for (int dx = -1; dx <= 1; ++dx) for (int dy = -1; dy <= 1; ++dy) {
                CGFloat ox = x + dx * S, oy = y + dy * S;
                for (int k = 0; k < 6; ++k) {
                    CGFloat a = rot + k * M_PI / 3.0;
                    DKSceneLine(c, ox, oy, ox + cos(a) * r, oy + sin(a) * r);
                    CGFloat bx = ox + cos(a) * r * 0.6, by = oy + sin(a) * r * 0.6;
                    DKSceneLine(c, bx, by, bx + cos(a + 0.8) * r * 0.3, by + sin(a + 0.8) * r * 0.3);
                    DKSceneLine(c, bx, by, bx + cos(a - 0.8) * r * 0.3, by + sin(a - 0.8) * r * 0.3);
                }
            }
        }
    } else if ([name isEqualToString:@"linen"]) {
        // Washi / linen grain for the Bloom card.
        for (int i = 0; i < 80; ++i) {
            CGFloat x = DKSceneRand(&seed) * S, y = DKSceneRand(&seed) * S;
            CGFloat r = S * (0.04 + 0.10 * DKSceneRand(&seed));
            CGContextSetRGBFillColor(c, 0.55, 0.45, 0.32, 0.018);
            for (int dx = -1; dx <= 1; ++dx) for (int dy = -1; dy <= 1; ++dy)
                CGContextFillEllipseInRect(c, CGRectMake(x - r + dx * S, y - r + dy * S, r * 2, r * 2));
        }
        for (int i = 0; i < (int)(px * px / 10); ++i) {
            CGFloat x = DKSceneRand(&seed) * S, y = DKSceneRand(&seed) * S;
            CGContextSetRGBFillColor(c, 0.36, 0.29, 0.20, 0.03 + 0.05 * DKSceneRand(&seed));
            CGContextFillRect(c, CGRectMake(x, y, 1, 1));
        }
        CGContextSetLineCap(c, kCGLineCapRound);
        for (int i = 0; i < 40; ++i) {
            CGFloat x = DKSceneRand(&seed) * S, y = DKSceneRand(&seed) * S;
            CGFloat len = S * (0.10 + 0.30 * DKSceneRand(&seed));
            CGFloat a = (DKSceneRand(&seed) - 0.5) * M_PI;
            BOOL light = DKSceneRand(&seed) > 0.55;
            CGContextSetRGBStrokeColor(c, light ? 1 : 0.42, light ? 1 : 0.34, light ? 0.98 : 0.24, light ? 0.32 : 0.09);
            CGContextSetLineWidth(c, 0.6 + 0.7 * DKSceneRand(&seed));
            for (int dx = -1; dx <= 1; ++dx) for (int dy = -1; dy <= 1; ++dy) {
                CGFloat ox = x + dx * S, oy = y + dy * S;
                CGContextMoveToPoint(c, ox, oy);
                CGContextAddLineToPoint(c, ox + cos(a) * len, oy + sin(a) * len);
                CGContextStrokePath(c);
            }
        }
    }
    return DKSceneFinish(c);
}

#pragma mark - Snow geometry

// Rounded floor ends: decorations taper out before the corner curve.
static CGFloat DKSceneEdgeInset(CGFloat w, CGFloat h) {
    return MIN(MIN(h * 0.34, 18.0), w * 0.08);
}

// Depth of the snow resting on the Dock at x. Stable in absolute x, so
// resizing the Dock never reshuffles the drift.
static CGFloat DKSnowDepth(CGFloat x, CGFloat w, CGFloat inset) {
    if (x <= inset || x >= w - inset) return 0;
    CGFloat e = MIN(1.0, MIN(x - inset, w - inset - x) / 16.0);
    e = e * e * (3.0 - 2.0 * e);
    CGFloat n = 0.55 * sin(x * 0.083 + 1.3) + 0.30 * sin(x * 0.191 + 0.4) + 0.15 * sin(x * 0.437 + 2.1);
    return e * (2.7 + 1.15 * n);
}

@implementation DKDockThemeScene {
    CGSize _lastSize;
    DKOrientation _lastOrientation;
    NSInteger _builtPlantCount;
    CGFloat _scale;
    NSMutableArray<CALayer *> *_glows;
    NSMutableArray<CALayer *> *_plants;
    // Snow and Dusk props pinned to a fraction of the Dock width (key dkFrac).
    NSMutableArray<CALayer *> *_decor;
    CAGradientLayer *_base;
    CALayer *_causticA;
    CALayer *_causticB;
    CAShapeLayer *_waveA;
    CAShapeLayer *_waveB;
    CAGradientLayer *_surfaceGlow;
    NSMutableArray<CAGradientLayer *> *_rays;
    CAShapeLayer *_snowCap;
    CAShapeLayer *_icicles;
    CAEmitterLayer *_glints;
    CALayer *_catTrack;
    CALayer *_cat;
    CGFloat _trackWidth;
    CALayer *_cityClip;
    CALayer *_pixelSky;
    CALayer *_city;
    CALayer *_cityLit;
    // Hover state.
    BOOL _hoverActive;
    CGFloat _hoverX;
    CGFloat _lastSpawnX;
    CFTimeInterval _lastSpawn;
    CFTimeInterval _lastFeature;
    CALayer *_butterfly;
    CAGradientLayer *_hoverGlow;
    CAEmitterLayer *_hoverBubbles;
    NSMutableArray<CALayer *> *_transients;
    int _skyCols;
    int _skyRows;
    CAEmitterLayer *_bodyEmitter;
    CAEmitterLayer *_edgeEmitter;
}

+ (nullable NSImage *)textureNamed:(NSString *)name {
    static NSMutableDictionary<NSString *, NSImage *> *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ cache = [NSMutableDictionary dictionary]; });
    @synchronized (cache) {
        NSImage *img = cache[name];
        if (img) return img;
        CGImageRef cg = DKSceneCreateTexture(name);
        if (!cg) return nil;
        img = [[NSImage alloc] initWithCGImage:cg size:NSMakeSize(128, 128)];
        CGImageRelease(cg);
        cache[name] = img;
        return img;
    }
}

+ (CGImageRef)spriteNamed:(NSString *)name {
    static NSMutableDictionary<NSString *, id> *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ cache = [NSMutableDictionary dictionary]; });
    @synchronized (cache) {
        id obj = cache[name];
        if (!obj) {
            CGImageRef cg = DKSceneCreateSprite(name);
            if (!cg) cg = DKCreatePixelSprite(name);
            if (!cg) return NULL;
            obj = (__bridge_transfer id)cg;
            cache[name] = obj;
        }
        return (__bridge CGImageRef)obj;
    }
}

+ (NSColor *)accentColorForFinish:(DKDockFinish)finish {
    switch (finish) {
        case DKDockFinishSnow:  return [NSColor colorWithSRGBRed:0.86 green:0.95 blue:1.0 alpha:1];
        case DKDockFinishTide:  return [NSColor colorWithSRGBRed:0.78 green:0.98 blue:1.0 alpha:1];
        case DKDockFinishBloom: return [NSColor colorWithSRGBRed:0.34 green:0.46 blue:0.30 alpha:1];
        case DKDockFinishDusk:  return [NSColor colorWithSRGBRed:1.0 green:0.76 blue:0.42 alpha:1];
        default:                return NSColor.whiteColor;
    }
}

+ (BOOL)finishIsDark:(DKDockFinish)finish {
    return finish == DKDockFinishSnow || finish == DKDockFinishTide || finish == DKDockFinishDusk;
}

+ (nullable NSArray *)iconFiltersForFinish:(DKDockFinish)finish {
    if (finish == DKDockFinishGlass) return nil;
    CIColor *tone;
    CGFloat amount, saturation;
    switch (finish) {
        case DKDockFinishSnow:  tone = [CIColor colorWithRed:0.72 green:0.84 blue:1.0]; amount = 0.08; saturation = 0.90; break;
        case DKDockFinishTide:  tone = [CIColor colorWithRed:0.45 green:0.88 blue:0.92]; amount = 0.10; saturation = 0.92; break;
        case DKDockFinishBloom: tone = [CIColor colorWithRed:0.96 green:0.84 blue:0.66]; amount = 0.13; saturation = 0.86; break;
        case DKDockFinishDusk:  tone = [CIColor colorWithRed:1.0 green:0.72 blue:0.58]; amount = 0.10; saturation = 0.90; break;
        default: return nil;
    }
    CIFilter *controls = [CIFilter filterWithName:@"CIColorControls"];
    [controls setDefaults];
    [controls setValue:@(saturation) forKey:kCIInputSaturationKey];
    CIFilter *mono = [CIFilter filterWithName:@"CIColorMonochrome"];
    [mono setDefaults];
    [mono setValue:tone forKey:kCIInputColorKey];
    [mono setValue:@(amount) forKey:kCIInputIntensityKey];
    if (!controls || !mono) return nil;
    return @[controls, mono];
}

- (instancetype)initWithFinish:(DKDockFinish)finish {
    self = [super init];
    if (self) {
        _finish = finish;
        _scale = 2.0;
        _glows = [NSMutableArray array];
        _plants = [NSMutableArray array];
        _decor = [NSMutableArray array];
        _rays = [NSMutableArray array];
        _transients = [NSMutableArray array];
        DKSceneQuiet(self);
        self.masksToBounds = NO;
        _bodyLayer = DKSceneLayer();
        _bodyLayer.masksToBounds = NO;
        [self addSublayer:_bodyLayer];
        _edgeLayer = DKSceneLayer();
        _edgeLayer.masksToBounds = NO;
        [self addSublayer:_edgeLayer];
        [self buildStaticScene];
    }
    return self;
}

- (BOOL)reduceMotion {
    return NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
}

- (CAGradientLayer *)gradient {
    CAGradientLayer *g = [CAGradientLayer layer];
    DKSceneQuiet(g);
    return g;
}

#pragma mark - Static parts (shared by Dock floor and widget pills)

- (void)buildStaticScene {
    _base = [self gradient];
    _base.startPoint = CGPointMake(0.5, 1.0);
    _base.endPoint = CGPointMake(0.5, 0.0);
    [_bodyLayer addSublayer:_base];

    switch (_finish) {
        case DKDockFinishSnow: {
            // A frosted winter-night pane.
            _base.colors = @[(__bridge id)DKSceneRGBA(0.235, 0.315, 0.465, 0.94),
                             (__bridge id)DKSceneRGBA(0.125, 0.175, 0.295, 0.95),
                             (__bridge id)DKSceneRGBA(0.065, 0.085, 0.165, 0.96)];
            _base.locations = @[@0.0, @0.5, @1.0];
            NSImage *frost = [DKDockThemeScene textureNamed:@"frost"];
            CALayer *rime = DKSceneLayer();
            rime.backgroundColor = frost ? [NSColor colorWithPatternImage:frost].CGColor : NULL;
            rime.opacity = 0.75f;
            [_bodyLayer addSublayer:rime];
            [_glows addObject:rime];
            _surfaceGlow = [self gradient];
            _surfaceGlow.startPoint = CGPointMake(0.5, 1.0);
            _surfaceGlow.endPoint = CGPointMake(0.5, 0.0);
            _surfaceGlow.colors = @[(__bridge id)DKSceneRGBA(0.85, 0.93, 1.0, 0.20), (__bridge id)DKSceneRGBA(0.85, 0.93, 1.0, 0.0)];
            [_bodyLayer addSublayer:_surfaceGlow];
            break;
        }
        case DKDockFinishTide: {
            _base.colors = @[(__bridge id)DKSceneRGBA(0.070, 0.300, 0.360, 0.95),
                             (__bridge id)DKSceneRGBA(0.024, 0.135, 0.190, 0.96),
                             (__bridge id)DKSceneRGBA(0.010, 0.055, 0.090, 0.97)];
            _base.locations = @[@0.0, @0.5, @1.0];
            NSImage *caustics = [DKDockThemeScene textureNamed:@"caustics"];
            CGColorRef pattern = caustics ? [NSColor colorWithPatternImage:caustics].CGColor : NULL;
            _causticA = DKSceneLayer();
            _causticA.backgroundColor = pattern;
            _causticA.opacity = 0.20f;
            [_bodyLayer addSublayer:_causticA];
            _causticB = DKSceneLayer();
            _causticB.backgroundColor = pattern;
            _causticB.opacity = 0.11f;
            _causticB.transform = CATransform3DMakeScale(1.6, 1.6, 1);
            [_bodyLayer addSublayer:_causticB];
            for (int i = 0; i < 4; ++i) {
                CAGradientLayer *ray = [self gradient];
                ray.startPoint = CGPointMake(0.5, 1.0);
                ray.endPoint = CGPointMake(0.5, 0.0);
                ray.colors = @[(__bridge id)DKSceneRGBA(0.75, 1.0, 0.95, 0.16), (__bridge id)DKSceneRGBA(0.75, 1.0, 0.95, 0.0)];
                ray.anchorPoint = CGPointMake(0.5, 1.0);
                [_bodyLayer addSublayer:ray];
                [_rays addObject:ray];
            }
            _surfaceGlow = [self gradient];
            _surfaceGlow.startPoint = CGPointMake(0.5, 1.0);
            _surfaceGlow.endPoint = CGPointMake(0.5, 0.0);
            _surfaceGlow.colors = @[(__bridge id)DKSceneRGBA(0.55, 0.95, 0.92, 0.38), (__bridge id)DKSceneRGBA(0.55, 0.95, 0.92, 0.0)];
            [_bodyLayer addSublayer:_surfaceGlow];
            _waveA = [CAShapeLayer layer];
            DKSceneQuiet(_waveA);
            _waveA.fillColor = nil;
            _waveA.strokeColor = DKSceneRGBA(0.92, 1.0, 1.0, 0.70);
            _waveA.lineWidth = 0.9;
            [_bodyLayer addSublayer:_waveA];
            _waveB = [CAShapeLayer layer];
            DKSceneQuiet(_waveB);
            _waveB.fillColor = nil;
            _waveB.strokeColor = DKSceneRGBA(0.80, 1.0, 1.0, 0.30);
            _waveB.lineWidth = 0.7;
            [_bodyLayer addSublayer:_waveB];
            break;
        }
        case DKDockFinishBloom: {
            _base.colors = @[(__bridge id)DKSceneRGBA(0.972, 0.958, 0.926, 1.0),
                             (__bridge id)DKSceneRGBA(0.948, 0.930, 0.890, 1.0),
                             (__bridge id)DKSceneRGBA(0.918, 0.895, 0.848, 1.0)];
            _base.locations = @[@0.0, @0.6, @1.0];
            NSImage *linen = [DKDockThemeScene textureNamed:@"linen"];
            CALayer *grain = DKSceneLayer();
            grain.backgroundColor = linen ? [NSColor colorWithPatternImage:linen].CGColor : NULL;
            [_bodyLayer addSublayer:grain];
            [_glows addObject:grain];
            break;
        }
        case DKDockFinishDusk: {
            // Pixel night sky, dithered like an old console palette.
            _base.colors = @[(__bridge id)DKSceneRGBA(0.150, 0.125, 0.290, 0.94),
                             (__bridge id)DKSceneRGBA(0.215, 0.140, 0.315, 0.95),
                             (__bridge id)DKSceneRGBA(0.390, 0.205, 0.320, 0.96)];
            _base.locations = @[@0.0, @0.55, @1.0];
            _pixelSky = [self pixelLayer];
            [_bodyLayer addSublayer:_pixelSky];
            break;
        }
        default:
            break;
    }
}

#pragma mark - Live parts (Dock floor only)

- (void)setDecorated:(BOOL)decorated {
    if (_decorated == decorated) return;
    _decorated = decorated;
    [self removeLiveScene];
    _lastSize = CGSizeZero;
}

- (void)setPaused:(BOOL)paused {
    if (_paused == paused) return;
    _paused = paused;
    [self applyPause];
}

- (void)applyPause {
    // Freezing the layer clock stops every timeline and emitter in the render server.
    if (_paused) {
        CFTimeInterval t = [self convertTime:CACurrentMediaTime() fromLayer:nil];
        self.speed = 0.0f;
        self.timeOffset = t;
    } else if (self.speed == 0.0f) {
        CFTimeInterval paused = self.timeOffset;
        self.speed = 1.0f;
        self.timeOffset = 0.0;
        self.beginTime = 0.0;
        CFTimeInterval since = [self convertTime:CACurrentMediaTime() fromLayer:nil] - paused;
        self.beginTime = since;
    }
}

- (void)removeLiveScene {
    for (CALayer *p in _plants) [p removeFromSuperlayer];
    [_plants removeAllObjects];
    for (CALayer *p in _decor) [p removeFromSuperlayer];
    [_decor removeAllObjects];
    _builtPlantCount = 0;
    [_bodyEmitter removeFromSuperlayer];
    _bodyEmitter = nil;
    [_edgeEmitter removeFromSuperlayer];
    _edgeEmitter = nil;
    [_glints removeFromSuperlayer];
    _glints = nil;
    [_snowCap removeFromSuperlayer];
    _snowCap = nil;
    [_icicles removeFromSuperlayer];
    _icicles = nil;
    [_catTrack removeFromSuperlayer];
    _catTrack = nil;
    [_cityClip removeFromSuperlayer];
    _cityClip = nil;
    _city = nil;
    _cityLit = nil;
    [_butterfly removeFromSuperlayer];
    _butterfly = nil;
    [_hoverGlow removeFromSuperlayer];
    _hoverGlow = nil;
    [_hoverBubbles removeFromSuperlayer];
    _hoverBubbles = nil;
    for (CALayer *l in _transients) [l removeFromSuperlayer];
    [_transients removeAllObjects];
    _hoverActive = NO;
    _cat = nil;
    for (CALayer *l in _rays) [l removeAllAnimations];
    [_causticA removeAllAnimations];
    [_causticB removeAllAnimations];
    [_waveA removeAllAnimations];
    [_waveB removeAllAnimations];
}

- (CABasicAnimation *)loop:(NSString *)key from:(id)from to:(id)to duration:(CFTimeInterval)d reverses:(BOOL)rev phase:(CGFloat)phase {
    CABasicAnimation *a = [CABasicAnimation animationWithKeyPath:key];
    a.fromValue = from;
    a.toValue = to;
    a.duration = d;
    a.autoreverses = rev;
    a.repeatCount = HUGE_VALF;
    a.timeOffset = d * phase;
    a.removedOnCompletion = NO;
    a.timingFunction = [CAMediaTimingFunction functionWithName:rev ? kCAMediaTimingFunctionEaseInEaseOut : kCAMediaTimingFunctionLinear];
    return a;
}

// A light that switches state now and then (window lamps, tree bulbs).
- (CAKeyframeAnimation *)blinkFrom:(CGFloat)a to:(CGFloat)b duration:(CFTimeInterval)d at:(CGFloat)t0 length:(CGFloat)len phase:(CGFloat)phase {
    CAKeyframeAnimation *k = [CAKeyframeAnimation animationWithKeyPath:@"opacity"];
    k.values = @[@(a), @(b), @(a), @(a)];
    k.keyTimes = @[@0.0, @(t0), @(MIN(0.99, t0 + len)), @1.0];
    k.calculationMode = kCAAnimationDiscrete;
    k.duration = d;
    k.repeatCount = HUGE_VALF;
    k.timeOffset = d * phase;
    k.removedOnCompletion = NO;
    return k;
}

- (CAEmitterCell *)cellWithSprite:(NSString *)sprite {
    CAEmitterCell *cell = [CAEmitterCell emitterCell];
    cell.contents = (__bridge id)[DKDockThemeScene spriteNamed:sprite];
    return cell;
}

- (CAEmitterLayer *)emitter {
    CAEmitterLayer *e = [CAEmitterLayer layer];
    DKSceneQuiet(e);
    e.seed = 0x5EED;
    return e;
}

- (void)pin:(CALayer *)layer at:(CGFloat)frac lift:(CGFloat)lift {
    [layer setValue:@(frac) forKey:@"dkFrac"];
    [layer setValue:@(lift) forKey:@"dkLift"];
    [_decor addObject:layer];
}

- (void)buildLiveSceneForSize:(CGSize)size {
    if (!_decorated || _lastOrientation != DKOrientationBottom) return;
    BOOL motion = ![self reduceMotion];
    CGFloat w = size.width, h = size.height;

    switch (_finish) {
        case DKDockFinishSnow:
            [self buildSnowForWidth:w height:h motion:motion];
            break;
        case DKDockFinishDusk:
            [self buildDuskForWidth:w height:h motion:motion];
            break;
        case DKDockFinishTide: {
            if (!motion) break;
            [_causticA addAnimation:[self loop:@"transform.translation" from:[NSValue valueWithSize:NSZeroSize]
                                            to:[NSValue valueWithSize:NSMakeSize(-128, 64)] duration:26 reverses:NO phase:0] forKey:@"flow"];
            CATransform3D s = CATransform3DMakeScale(1.6, 1.6, 1);
            CABasicAnimation *flowB = [self loop:@"transform" from:[NSValue valueWithCATransform3D:CATransform3DTranslate(s, 0, 0, 0)]
                                              to:[NSValue valueWithCATransform3D:CATransform3DTranslate(s, 128, -128, 0)]
                                        duration:41 reverses:NO phase:0];
            [_causticB addAnimation:flowB forKey:@"flow"];
            for (NSUInteger i = 0; i < _rays.count; ++i) {
                [_rays[i] addAnimation:[self loop:@"opacity" from:@0.25 to:@1.0 duration:4.0 + i * 1.3 reverses:YES phase:0.37 * i] forKey:@"breathe"];
                [_rays[i] addAnimation:[self loop:@"transform.rotation.z" from:@(-0.42) to:@(-0.30) duration:9.0 + i * 2.1 reverses:YES phase:0.21 * i] forKey:@"sway"];
            }
            CGFloat lambda = 26.0;
            [_waveA addAnimation:[self loop:@"transform.translation.x" from:@0 to:@(-lambda) duration:3.4 reverses:NO phase:0] forKey:@"roll"];
            [_waveB addAnimation:[self loop:@"transform.translation.x" from:@(-lambda) to:@0 duration:5.2 reverses:NO phase:0] forKey:@"roll"];

            _bodyEmitter = [self emitter];
            _bodyEmitter.emitterShape = kCAEmitterLayerLine;
            CAEmitterCell *bubble = [self cellWithSprite:@"bubble"];
            bubble.birthRate = MAX(0.5, w / 520.0);
            bubble.lifetime = h / 7.0;
            bubble.velocity = 7;
            bubble.velocityRange = 3;
            bubble.yAcceleration = 2.0;
            bubble.emissionLongitude = M_PI_2;
            bubble.emissionRange = 0.25;
            bubble.scale = 0.20;
            bubble.scaleRange = 0.10;
            bubble.alphaSpeed = -0.08;
            bubble.color = DKSceneRGBA(0.85, 1.0, 1.0, 0.75);
            _bodyEmitter.emitterCells = @[bubble];
            [_bodyLayer addSublayer:_bodyEmitter];
            break;
        }
        case DKDockFinishBloom: {
            if (!motion) break;
            [self buildMeadowForWidth:w height:h];
            _edgeEmitter = [self emitter];
            _edgeEmitter.emitterShape = kCAEmitterLayerLine;
            CAEmitterCell *petal = [self cellWithSprite:@"petal"];
            petal.birthRate = MAX(0.08, w / 9000.0);
            petal.lifetime = 9.0;
            petal.velocity = 6;
            petal.velocityRange = 3;
            petal.emissionLongitude = -M_PI_2;
            petal.emissionRange = 0.3;
            petal.xAcceleration = 1.6;
            petal.yAcceleration = -1.0;
            petal.spin = 0.9;
            petal.spinRange = 1.8;
            petal.scale = 0.34;
            petal.scaleRange = 0.10;
            petal.alphaSpeed = -0.06;
            petal.color = DKSceneRGBA(0.90, 0.62, 0.62, 0.95);
            petal.redRange = 0.08;
            petal.greenRange = 0.12;
            _edgeEmitter.emitterCells = @[petal];
            [_edgeLayer addSublayer:_edgeEmitter];
            break;
        }
        default:
            break;
    }
}

#pragma mark - Snow: a drift on the Dock, pines, a snowman, falling flakes

- (CALayer *)pineWithHeight:(CGFloat)th lights:(BOOL)lights motion:(BOOL)motion seed:(uint32_t)seed {
    CGFloat tw = th * 0.74;
    CALayer *tree = DKSceneLayer();
    tree.anchorPoint = CGPointMake(0.5, 0.0);
    tree.bounds = CGRectMake(0, 0, tw + 2, th + 3);
    CGFloat cx = (tw + 2) * 0.5;

    CGMutablePathRef trunk = CGPathCreateMutable();
    CGPathAddRect(trunk, NULL, CGRectMake(cx - 0.75, 0, 1.5, 2.2));
    [tree addSublayer:DKSceneShape(trunk, DKSceneRGBA(0.32, 0.22, 0.18, 1))];
    CGPathRelease(trunk);

    CGMutablePathRef green = CGPathCreateMutable();
    CGMutablePathRef shade = CGPathCreateMutable();
    CGMutablePathRef snow = CGPathCreateMutable();
    NSMutableArray<NSValue *> *bulbs = [NSMutableArray array];
    for (int i = 0; i < 3; ++i) {
        CGFloat tierW = tw * (1.0 - i * 0.25);
        CGFloat y0 = 1.6 + i * th * 0.25;
        CGFloat y1 = y0 + th * 0.46;
        CGPathMoveToPoint(green, NULL, cx - tierW * 0.5, y0);
        CGPathAddQuadCurveToPoint(green, NULL, cx, y0 - 0.9, cx + tierW * 0.5, y0);
        CGPathAddLineToPoint(green, NULL, cx, y1);
        CGPathCloseSubpath(green);
        // Shadow side of each tier.
        CGPathMoveToPoint(shade, NULL, cx, y0 - 0.6);
        CGPathAddQuadCurveToPoint(shade, NULL, cx + tierW * 0.25, y0 - 0.6, cx + tierW * 0.5, y0);
        CGPathAddLineToPoint(shade, NULL, cx, y1);
        CGPathCloseSubpath(shade);
        // Snow lying on the tier: scalloped lower edge.
        CGFloat t = 0.48;
        CGFloat ly = y1 - (y1 - y0) * t;
        CGFloat lx = tierW * 0.5 * t;
        CGPathMoveToPoint(snow, NULL, cx, y1 + 0.2);
        CGPathAddLineToPoint(snow, NULL, cx - lx - 0.5, ly);
        CGPathAddQuadCurveToPoint(snow, NULL, cx - lx * 0.5, ly - 1.3, cx - lx * 0.1, ly + 0.1);
        CGPathAddQuadCurveToPoint(snow, NULL, cx + lx * 0.4, ly - 1.1, cx + lx + 0.5, ly + 0.2);
        CGPathCloseSubpath(snow);
        if (lights) {
            for (int k = 0; k < 3; ++k) {
                CGFloat f = (k + 0.5) / 3.0;
                [bulbs addObject:[NSValue valueWithPoint:NSMakePoint(cx - tierW * 0.42 + tierW * 0.84 * f, y0 + 1.0 + (k % 2) * 0.8)]];
            }
        }
    }
    [tree addSublayer:DKSceneShape(green, DKSceneRGBA(0.15, 0.31, 0.28, 1))];
    [tree addSublayer:DKSceneShape(shade, DKSceneRGBA(0.09, 0.21, 0.20, 1))];
    CAShapeLayer *snowLayer = DKSceneShape(snow, DKSceneRGBA(0.96, 0.98, 1.0, 1));
    [tree addSublayer:snowLayer];
    CGPathRelease(green);
    CGPathRelease(shade);
    CGPathRelease(snow);

    if (lights) {
        CGColorRef tones[3] = { DKSceneRGBA(1.0, 0.42, 0.36, 1), DKSceneRGBA(1.0, 0.82, 0.36, 1), DKSceneRGBA(0.45, 0.82, 1.0, 1) };
        for (NSUInteger k = 0; k < bulbs.count; ++k) {
            CALayer *bulb = DKSceneLayer();
            NSPoint p = bulbs[k].pointValue;
            bulb.bounds = CGRectMake(0, 0, 1.5, 1.5);
            bulb.cornerRadius = 0.75;
            bulb.position = p;
            bulb.backgroundColor = tones[k % 3];
            bulb.shadowColor = tones[k % 3];
            bulb.shadowOpacity = 1.0f;
            bulb.shadowRadius = 1.4;
            bulb.shadowOffset = CGSizeZero;
            if (motion) {
                [bulb addAnimation:[self loop:@"opacity" from:@0.35 to:@1.0 duration:1.1 + (k % 3) * 0.35 reverses:YES phase:DKSceneRand(&seed)] forKey:@"twinkle"];
            }
            [tree addSublayer:bulb];
        }
        CALayer *star = DKSceneLayer();
        star.contents = (__bridge id)[DKDockThemeScene spriteNamed:@"spark"];
        star.bounds = CGRectMake(0, 0, 4.2, 4.2);
        star.position = CGPointMake(cx, th + 1.6);
        star.backgroundColor = NULL;
        star.shadowColor = DKSceneRGBA(1.0, 0.85, 0.4, 1);
        star.shadowOpacity = 1.0f;
        star.shadowRadius = 2.0;
        star.shadowOffset = CGSizeZero;
        [tree addSublayer:star];
    }
    return tree;
}

- (CALayer *)snowman {
    CALayer *man = DKSceneLayer();
    man.anchorPoint = CGPointMake(0.5, 0.0);
    man.bounds = CGRectMake(0, 0, 14, 17);
    CGFloat cx = 7;
    CGColorRef white = DKSceneRGBA(0.97, 0.98, 1.0, 1);
    CGColorRef shadeC = DKSceneRGBA(0.72, 0.80, 0.94, 1);
    struct { CGFloat y, r; } balls[3] = { {3.4, 3.4}, {8.5, 2.5}, {12.3, 1.9} };
    for (int i = 0; i < 3; ++i) {
        CGMutablePathRef p = CGPathCreateMutable();
        CGPathAddEllipseInRect(p, NULL, CGRectMake(cx - balls[i].r, balls[i].y - balls[i].r, balls[i].r * 2, balls[i].r * 2));
        CAShapeLayer *s = DKSceneShape(p, white);
        s.strokeColor = shadeC;
        s.lineWidth = 0.4;
        [man addSublayer:s];
        CGPathRelease(p);
    }
    CGMutablePathRef arms = CGPathCreateMutable();
    CGPathMoveToPoint(arms, NULL, cx - 2.2, 8.9); CGPathAddLineToPoint(arms, NULL, cx - 5.6, 11.0);
    CGPathMoveToPoint(arms, NULL, cx - 4.6, 10.4); CGPathAddLineToPoint(arms, NULL, cx - 5.0, 11.7);
    CGPathMoveToPoint(arms, NULL, cx + 2.2, 8.9); CGPathAddLineToPoint(arms, NULL, cx + 5.4, 10.2);
    CAShapeLayer *armL = DKSceneShape(arms, nil);
    armL.strokeColor = DKSceneRGBA(0.36, 0.25, 0.18, 1);
    armL.lineWidth = 0.6;
    armL.lineCap = kCALineCapRound;
    [man addSublayer:armL];
    CGPathRelease(arms);
    CGMutablePathRef scarf = CGPathCreateMutable();
    CGPathAddRoundedRect(scarf, NULL, CGRectMake(cx - 2.1, 10.3, 4.2, 1.1), 0.5, 0.5);
    CGPathAddRoundedRect(scarf, NULL, CGRectMake(cx + 0.6, 7.9, 1.1, 2.8), 0.5, 0.5);
    [man addSublayer:DKSceneShape(scarf, DKSceneRGBA(0.86, 0.28, 0.26, 1))];
    CGPathRelease(scarf);
    CGMutablePathRef nose = CGPathCreateMutable();
    CGPathMoveToPoint(nose, NULL, cx + 0.3, 12.6);
    CGPathAddLineToPoint(nose, NULL, cx + 2.9, 12.2);
    CGPathAddLineToPoint(nose, NULL, cx + 0.3, 11.9);
    CGPathCloseSubpath(nose);
    [man addSublayer:DKSceneShape(nose, DKSceneRGBA(0.98, 0.55, 0.20, 1))];
    CGPathRelease(nose);
    CGMutablePathRef face = CGPathCreateMutable();
    CGPathAddEllipseInRect(face, NULL, CGRectMake(cx - 0.9, 12.9, 0.6, 0.6));
    CGPathAddEllipseInRect(face, NULL, CGRectMake(cx + 0.5, 12.9, 0.6, 0.6));
    CGPathAddEllipseInRect(face, NULL, CGRectMake(cx - 0.3, 7.6, 0.55, 0.55));
    CGPathAddEllipseInRect(face, NULL, CGRectMake(cx - 0.3, 5.9, 0.55, 0.55));
    [man addSublayer:DKSceneShape(face, DKSceneRGBA(0.12, 0.12, 0.16, 1))];
    CGPathRelease(face);
    CGMutablePathRef hat = CGPathCreateMutable();
    CGPathAddRect(hat, NULL, CGRectMake(cx - 2.2, 13.9, 4.4, 0.6));
    CGPathAddRect(hat, NULL, CGRectMake(cx - 1.3, 14.4, 2.6, 2.4));
    [man addSublayer:DKSceneShape(hat, DKSceneRGBA(0.14, 0.14, 0.20, 1))];
    CGPathRelease(hat);
    return man;
}

- (void)buildSnowForWidth:(CGFloat)w height:(CGFloat)h motion:(BOOL)motion {
    _snowCap = [CAShapeLayer layer];
    DKSceneQuiet(_snowCap);
    _snowCap.fillColor = DKSceneRGBA(0.965, 0.980, 1.0, 1.0);
    _snowCap.shadowColor = DKSceneRGBA(0.30, 0.42, 0.66, 1.0);
    _snowCap.shadowOpacity = 0.55f;
    _snowCap.shadowRadius = 1.2;
    _snowCap.shadowOffset = CGSizeMake(0, -0.8);
    [_edgeLayer addSublayer:_snowCap];

    _icicles = [CAShapeLayer layer];
    DKSceneQuiet(_icicles);
    _icicles.fillColor = DKSceneRGBA(0.86, 0.93, 1.0, 0.78);
    [_edgeLayer addSublayer:_icicles];

    struct { CGFloat frac, height; BOOL lights; } pines[] = {
        {0.040, 12, NO}, {0.068, 17, NO}, {0.094, 10, NO},
        {0.505, 16, YES}, {0.530, 10, NO},
        {0.792, 11, NO}, {0.818, 15, NO}, {0.842, 9, NO},
        {0.962, 12, NO},
    };
    for (size_t i = 0; i < sizeof(pines) / sizeof(pines[0]); ++i) {
        CALayer *tree = [self pineWithHeight:pines[i].height lights:pines[i].lights motion:motion seed:0x9E37u + (uint32_t)i * 977u];
        [self pin:tree at:pines[i].frac lift:-0.6];
        [_edgeLayer addSublayer:tree];
    }
    CALayer *man = [self snowman];
    [man setValue:@YES forKey:@"dkSnowman"];
    [self pin:man at:0.285 lift:-0.8];
    [_edgeLayer addSublayer:man];

    if (motion) {
        _glints = [self emitter];
        _glints.emitterShape = kCAEmitterLayerLine;
        _glints.renderMode = kCAEmitterLayerAdditive;
        CAEmitterCell *glint = [self cellWithSprite:@"spark"];
        glint.birthRate = MAX(1.0, w / 110.0);
        glint.lifetime = 0.9;
        glint.lifetimeRange = 0.4;
        glint.scale = 0.11;
        glint.scaleRange = 0.05;
        glint.alphaSpeed = -1.1;
        glint.spin = 1.2;
        glint.color = DKSceneRGBA(0.9, 0.96, 1.0, 1.0);
        _glints.emitterCells = @[glint];
        [_edgeLayer addSublayer:_glints];

        _edgeEmitter = [self emitter];
        _edgeEmitter.emitterShape = kCAEmitterLayerLine;
        CAEmitterCell *flake = [self cellWithSprite:@"flake"];
        flake.birthRate = MAX(2.0, w / 60.0);
        flake.lifetime = 8.5;
        flake.lifetimeRange = 1.5;
        flake.velocity = 7;
        flake.velocityRange = 3;
        flake.emissionLongitude = -M_PI_2;
        flake.emissionRange = 0.35;
        flake.yAcceleration = -0.9;
        flake.xAcceleration = 0.5;
        flake.spin = 0.3;
        flake.spinRange = 0.9;
        flake.scale = 0.16;
        flake.scaleRange = 0.09;
        flake.alphaSpeed = -0.10;
        flake.color = DKSceneRGBA(1, 1, 1, 0.92);
        flake.alphaRange = 0.30;
        _edgeEmitter.emitterCells = @[flake];
        [_edgeLayer addSublayer:_edgeEmitter];
    }
    [self layoutDecorForWidth:w height:h];
}

- (void)layoutSnowForWidth:(CGFloat)w height:(CGFloat)h {
    CGFloat inset = DKSceneEdgeInset(w, h);
    CGMutablePathRef cap = CGPathCreateMutable();
    CGFloat base = h - 1.2;
    CGPathMoveToPoint(cap, NULL, inset - 1, base);
    CGPathAddLineToPoint(cap, NULL, w - inset + 1, base);
    for (CGFloat x = w - inset; x >= inset; x -= 2.0) {
        CGPathAddLineToPoint(cap, NULL, x, h + DKSnowDepth(x, w, inset) - 0.4);
    }
    CGPathCloseSubpath(cap);
    _snowCap.frame = _edgeLayer.bounds;
    _snowCap.path = cap;
    _snowCap.shadowPath = cap;
    CGPathRelease(cap);

    CGMutablePathRef ice = CGPathCreateMutable();
    uint32_t seed = 0x1C1Cu;
    CGFloat x = inset + 10;
    while (x < w - inset - 10) {
        CGFloat len = 1.6 + DKSceneRand(&seed) * 3.6;
        CGFloat iw = 1.3 + DKSceneRand(&seed) * 1.0;
        CGPathMoveToPoint(ice, NULL, x - iw * 0.5, base + 0.2);
        CGPathAddLineToPoint(ice, NULL, x + iw * 0.5, base + 0.2);
        CGPathAddLineToPoint(ice, NULL, x + 0.1, base - len);
        CGPathCloseSubpath(ice);
        x += 12 + DKSceneRand(&seed) * 36;
    }
    _icicles.frame = _edgeLayer.bounds;
    _icicles.path = ice;
    CGPathRelease(ice);

    if (_glints) {
        _glints.frame = _edgeLayer.bounds;
        _glints.emitterPosition = CGPointMake(w * 0.5, h + 2.4);
        _glints.emitterSize = CGSizeMake(MAX(1, w - inset * 2 - 16), 1);
    }
}

#pragma mark - Night City: a pixel-art skyline living on the Dock

static const CGFloat DKPixelUnit = 1.5;      // one art pixel = 3 device pixels on Retina
static const int DKPixelCityUnits = 1480;    // ~2200 pt of skyline, cropped to the Dock width
static const int DKPixelCityRows = 26;

static void DKPx(CGContextRef c, int x, int y, int w, int h, CGFloat r, CGFloat g, CGFloat b, CGFloat a) {
    CGContextSetRGBFillColor(c, r, g, b, a);
    CGContextFillRect(c, CGRectMake(x, y, w, h));
}

// Sprites written as rows of characters, top row first.
static CGImageRef DKPixelArt(const char *const *rows, int n) CF_RETURNS_RETAINED {
    int h = n, w = (int)strlen(rows[0]);
    CGContextRef c = DKSceneBitmap((size_t)w, (size_t)h);
    if (!c) return NULL;
    for (int r = 0; r < h; ++r) {
        for (int x = 0; x < w; ++x) {
            int y = h - 1 - r;
            switch (rows[r][x]) {
                case 'o': DKPx(c, x, y, 1, 1, 0.97, 0.63, 0.30, 1); break;
                case 'd': DKPx(c, x, y, 1, 1, 0.80, 0.42, 0.18, 1); break;
                case 'k': DKPx(c, x, y, 1, 1, 0.16, 0.10, 0.10, 1); break;
                case 'w': DKPx(c, x, y, 1, 1, 1.00, 0.95, 0.88, 1); break;
                case 'm': DKPx(c, x, y, 1, 1, 1.00, 0.94, 0.78, 1); break;
                case 'n': DKPx(c, x, y, 1, 1, 0.92, 0.80, 0.58, 1); break;
                case 's': DKPx(c, x, y, 1, 1, 1.00, 1.00, 1.00, 1); break;
                case 'S': DKPx(c, x, y, 1, 1, 0.78, 0.82, 1.00, 0.75); break;
                default: break;
            }
        }
    }
    return DKSceneFinish(c);
}

static CGImageRef DKCreatePixelSprite(NSString *name) CF_RETURNS_RETAINED {
    if ([name isEqualToString:@"pxcat0"]) {
        static const char *const rows[] = {
            "o.........o..o", "o.........oooo", ".o........okoo", ".oooooooooooo.", "..ooddoddooo..",
            "..oooooooooo..", "..o.o....o.o..", ".o...o..o...o.", ".w...w..w...w." };
        return DKPixelArt(rows, 9);
    }
    if ([name isEqualToString:@"pxcat1"]) {
        static const char *const rows[] = {
            ".o........o..o", "o.........oooo", ".o........okoo", ".oooooooooooo.", "..ooddoddooo..",
            "..oooooooooo..", "...oo....oo...", "...oo....oo...", "...ww....ww..." };
        return DKPixelArt(rows, 9);
    }
    if ([name isEqualToString:@"pxcatSit"]) {
        static const char *const rows[] = {
            ".......o..o...", ".......oooo...", ".......ooko...", "......oooooo..", ".....ooddooo..",
            ".....ooooooo..", ".....oodoooo..", "oo...ooooooo..", ".ooooooowwow.." };
        return DKPixelArt(rows, 9);
    }
    if ([name isEqualToString:@"pxmoon"]) {
        static const char *const rows[] = {
            "...mmm...", ".mmmn....", ".mmn.....", "mmmn.....", "mmmn.....",
            "mmmn.....", ".mmmn....", ".mmmmmn..", "...mmm..." };
        return DKPixelArt(rows, 9);
    }
    if ([name isEqualToString:@"pxdot"]) {
        static const char *const rows[] = { "s" };
        return DKPixelArt(rows, 1);
    }
    if ([name isEqualToString:@"pxstar"]) {
        static const char *const rows[] = { ".S.", "SsS", ".S." };
        return DKPixelArt(rows, 3);
    }
    return NULL;
}

// One deterministic city, generated once. Lights that change state are kept
// out of the bitmap and returned as descriptors so they can live as layers.
static CGImageRef DKPixelCityImage(NSArray<NSDictionary *> **outLights, CGImageRef *outLit) {
    static CGImageRef image;
    static CGImageRef litImage;
    static NSArray<NSDictionary *> *lights;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        const int W = DKPixelCityUnits, H = DKPixelCityRows;
        NSMutableArray *list = [NSMutableArray array];
        CGContextRef c = DKSceneBitmap((size_t)W, (size_t)H);
        if (!c) return;
        CGContextSetShouldAntialias(c, false);
        // Every window that is dark in the base art, lit: revealed around the pointer.
        CGContextRef lit = DKSceneBitmap((size_t)W, (size_t)H);
        uint32_t seed = 0xC17E5u;

        // Far skyline: tall, hazy towers with a few dim windows.
        int x = 0;
        while (x < W) {
            int bw = 5 + (int)(DKSceneRand(&seed) * 8);
            int bh = 10 + (int)(DKSceneRand(&seed) * (H - 13));
            DKPx(c, x, 0, bw, bh, 0.200, 0.155, 0.340, 1);
            DKPx(c, x, bh - 1, bw, 1, 0.255, 0.200, 0.410, 1);
            for (int yy = 3; yy < bh - 2; yy += 2)
                for (int xx = x + 1; xx < x + bw - 1; xx += 2)
                    if (DKSceneRand(&seed) < 0.10) DKPx(c, xx, yy, 1, 1, 0.50, 0.40, 0.70, 1);
            if (DKSceneRand(&seed) < 0.22 && bh < H - 4) DKPx(c, x + bw / 2, bh, 1, 3, 0.200, 0.155, 0.340, 1);
            x += bw;
        }

        // Near street: darker blocks, roof lines, windows, signs, lamps, trees.
        const CGFloat F[3] = {0.072, 0.056, 0.125};
        x = 0;
        while (x < W) {
            if (DKSceneRand(&seed) < 0.09) {
                int gw = 4 + (int)(DKSceneRand(&seed) * 5);
                if (DKSceneRand(&seed) < 0.55) {
                    int lx = x + gw / 2 - 1;
                    DKPx(c, lx, 0, 1, 7, F[0], F[1], F[2], 1);
                    DKPx(c, lx, 6, 3, 1, F[0], F[1], F[2], 1);
                    DKPx(c, lx + 2, 5, 1, 1, 1.0, 0.88, 0.58, 1);
                    [list addObject:@{@"k": @"lamp", @"x": @(lx + 2), @"y": @5}];
                } else {
                    int tx = x + gw / 2 - 1;
                    DKPx(c, tx + 1, 0, 1, 2, 0.12, 0.08, 0.10, 1);
                    DKPx(c, tx, 2, 3, 3, 0.07, 0.15, 0.15, 1);
                    DKPx(c, tx + 1, 5, 1, 1, 0.07, 0.15, 0.15, 1);
                    DKPx(c, tx + 2, 4, 1, 1, 0.12, 0.24, 0.22, 1);
                }
                x += gw;
                continue;
            }
            int bw = 4 + (int)(DKSceneRand(&seed) * 8);
            int bh = 5 + (int)(DKSceneRand(&seed) * 12);
            DKPx(c, x, 0, bw, bh, F[0], F[1], F[2], 1);
            CGFloat kind = DKSceneRand(&seed);
            if (kind < 0.18 && bw >= 6) {
                DKPx(c, x + 1, bh, bw - 2, 2, F[0], F[1], F[2], 1);
                DKPx(c, x + 1, bh + 1, bw - 2, 1, 0.24, 0.18, 0.40, 1);
                if (bw >= 8) {
                    DKPx(c, x + 3, bh + 2, bw - 6, 2, F[0], F[1], F[2], 1);
                    DKPx(c, x + 3, bh + 3, bw - 6, 1, 0.24, 0.18, 0.40, 1);
                }
            } else if (kind < 0.32) {
                int ax = x + bw / 2;
                int ah = 3 + (int)(DKSceneRand(&seed) * 4);
                DKPx(c, ax, bh, 1, ah, F[0], F[1], F[2], 1);
                [list addObject:@{@"k": @"beacon", @"x": @(ax), @"y": @(bh + ah)}];
            } else if (kind < 0.42) {
                for (int s = 0; s < (bw + 1) / 2; ++s) {
                    DKPx(c, x + s, bh + s, bw - 2 * s, 1, F[0], F[1], F[2], 1);
                    DKPx(c, x + s, bh + s, 1, 1, 0.24, 0.18, 0.40, 1);
                    DKPx(c, x + bw - 1 - s, bh + s, 1, 1, 0.24, 0.18, 0.40, 1);
                }
            } else if (kind < 0.52 && bw >= 5) {
                int tx = x + 1;
                DKPx(c, tx, bh, 1, 1, F[0], F[1], F[2], 1);
                DKPx(c, tx + 2, bh, 1, 1, F[0], F[1], F[2], 1);
                DKPx(c, tx, bh + 1, 3, 2, F[0], F[1], F[2], 1);
                DKPx(c, tx, bh + 2, 3, 1, 0.24, 0.18, 0.40, 1);
            }
            DKPx(c, x, bh - 1, bw, 1, 0.27, 0.20, 0.44, 1);   // moonlit roof line
            DKPx(c, x + bw - 1, 0, 1, bh - 1, 0.12, 0.09, 0.20, 1); // shaded side

            BOOL sign = bw >= 6 && bh >= 10 && DKSceneRand(&seed) < 0.18;
            int signY = bh - 5;
            for (int yy = 1; yy < bh - 2; yy += 2) {
                for (int xx = x + 1; xx < x + bw - 1; xx += 2) {
                    if (sign && yy >= signY - 1 && yy <= signY + 2) continue;
                    CGFloat r = DKSceneRand(&seed);
                    int tone = DKSceneRand(&seed) < 0.12 ? 2 : (DKSceneRand(&seed) < 0.3 ? 1 : 0);
                    if (r < 0.36) {
                        if (DKSceneRand(&seed) < 0.05) {
                            [list addObject:@{@"k": @"win", @"x": @(xx), @"y": @(yy), @"t": @(tone), @"on": @YES}];
                        } else if (tone == 2) {
                            DKPx(c, xx, yy, 1, 1, 0.56, 0.78, 1.0, 1);
                        } else if (tone == 1) {
                            DKPx(c, xx, yy, 1, 1, 0.86, 0.58, 0.32, 1);
                        } else {
                            DKPx(c, xx, yy, 1, 1, 1.0, 0.82, 0.44, 1);
                        }
                    } else if (r < 0.385) {
                        [list addObject:@{@"k": @"win", @"x": @(xx), @"y": @(yy), @"t": @(tone), @"on": @NO}];
                    }
                    if (lit) {
                        if (tone == 2) DKPx(lit, xx, yy, 1, 1, 0.70, 0.90, 1.0, 1);
                        else DKPx(lit, xx, yy, 1, 1, 1.0, 0.93, 0.62, 1);
                    }
                }
            }
            if (sign) {
                int sw = MIN(6, bw - 2);
                [list addObject:@{@"k": @"sign", @"x": @(x + 1), @"y": @(signY), @"w": @(sw),
                                  @"c": @(DKSceneRand(&seed) < 0.5 ? 0 : 1), @"s": @(DKSceneNext(&seed))}];
            }
            x += bw + (DKSceneRand(&seed) < 0.22 ? 1 : 0);
        }
        image = DKSceneFinish(c);
        litImage = DKSceneFinish(lit);
        lights = list;
    });
    if (outLights) *outLights = lights;
    if (outLit) *outLit = litImage;
    return image;
}

static CGImageRef DKCreateNeonSign(int w, int colorIndex, uint32_t seed) CF_RETURNS_RETAINED {
    CGContextRef c = DKSceneBitmap((size_t)w, 2);
    if (!c) return NULL;
    CGFloat r = colorIndex ? 0.35 : 1.0, g = colorIndex ? 0.92 : 0.36, b = colorIndex ? 1.0 : 0.66;
    seed |= 1u;
    for (int x = 0; x < w; ++x) {
        for (int y = 0; y < 2; ++y) {
            BOOL lit = DKSceneRand(&seed) < 0.72;
            DKPx(c, x, y, 1, 1, r, g, b, lit ? 1.0 : 0.35);
        }
    }
    return DKSceneFinish(c);
}

// Night sky with ordered (Bayer) dithering between four palette steps.
static CGImageRef DKCreatePixelSky(int W, int H) CF_RETURNS_RETAINED {
    if (W < 1 || H < 1) return NULL;
    CGContextRef c = DKSceneBitmap((size_t)W, (size_t)H);
    if (!c) return NULL;
    uint8_t *data = CGBitmapContextGetData(c);
    size_t stride = CGBitmapContextGetBytesPerRow(c);
    static const CGFloat pal[4][3] = { {0.125, 0.105, 0.265}, {0.180, 0.125, 0.310}, {0.270, 0.150, 0.345}, {0.400, 0.200, 0.360} };
    static const int bayer[4][4] = { {0, 8, 2, 10}, {12, 4, 14, 6}, {3, 11, 1, 9}, {15, 7, 13, 5} };
    const CGFloat alpha = 0.95;
    for (int row = 0; row < H; ++row) {
        CGFloat t = H > 1 ? (CGFloat)row / (CGFloat)(H - 1) * 3.0 : 0;
        int idx = MIN(2, (int)floor(t));
        CGFloat frac = t - idx;
        uint8_t *line = data + stride * (size_t)row;
        for (int x = 0; x < W; ++x) {
            CGFloat threshold = (bayer[row & 3][x & 3] + 0.5) / 16.0;
            const CGFloat *col = frac > threshold ? pal[idx + 1] : pal[idx];
            CGFloat cr = col[0], cg = col[1], cb = col[2];
            uint32_t h = (uint32_t)x * 73856093u ^ (uint32_t)row * 19349663u;
            h ^= h >> 13; h *= 0x5bd1e995u; h ^= h >> 15;
            if (row < H * 0.45 && (h % 1000u) < 5u) { cr = 0.85; cg = 0.85; cb = 1.0; }
            line[x * 4 + 0] = (uint8_t)lround(cr * alpha * 255.0);
            line[x * 4 + 1] = (uint8_t)lround(cg * alpha * 255.0);
            line[x * 4 + 2] = (uint8_t)lround(cb * alpha * 255.0);
            line[x * 4 + 3] = (uint8_t)lround(alpha * 255.0);
        }
    }
    return DKSceneFinish(c);
}

- (CALayer *)pixelLayer {
    CALayer *l = DKSceneLayer();
    l.magnificationFilter = kCAFilterNearest;
    l.minificationFilter = kCAFilterNearest;
    return l;
}

- (CAKeyframeAnimation *)catWalkContents {
    // 52 s loop: walk in, sit and look around, walk out, stay away a while.
    const CFTimeInterval D = 52.0, walk1 = 14.0, sitEnd = 24.0, walk2 = 40.0, step = 0.2;
    id f0 = (__bridge id)[DKDockThemeScene spriteNamed:@"pxcat0"];
    id f1 = (__bridge id)[DKDockThemeScene spriteNamed:@"pxcat1"];
    id sit = (__bridge id)[DKDockThemeScene spriteNamed:@"pxcatSit"];
    NSMutableArray *values = [NSMutableArray array];
    NSMutableArray *times = [NSMutableArray array];
    NSInteger n = 0;
    for (CFTimeInterval t = 0; t < walk1; t += step, ++n) { [values addObject:(n % 2) ? f1 : f0]; [times addObject:@(t / D)]; }
    [values addObject:sit]; [times addObject:@(walk1 / D)];
    for (CFTimeInterval t = sitEnd; t < walk2; t += step, ++n) { [values addObject:(n % 2) ? f1 : f0]; [times addObject:@(t / D)]; }
    [values addObject:f0]; [times addObject:@(walk2 / D)];
    [values addObject:f0]; [times addObject:@1.0];
    CAKeyframeAnimation *k = [CAKeyframeAnimation animationWithKeyPath:@"contents"];
    k.values = values;
    k.keyTimes = times;
    k.calculationMode = kCAAnimationDiscrete;
    k.duration = D;
    k.repeatCount = HUGE_VALF;
    k.timeOffset = 4.0;
    k.removedOnCompletion = NO;
    return k;
}

- (void)buildDuskForWidth:(CGFloat)w height:(CGFloat)h motion:(BOOL)motion {
    const CGFloat U = DKPixelUnit;
    NSArray<NSDictionary *> *lights = nil;
    CGImageRef cityImage = DKPixelCityImage(&lights, NULL);

    // Stars and moon in the sky above the city.
    NSUInteger starCount = w < 640 ? 9 : 18;
    uint32_t sseed = 0x5A17u;
    for (NSUInteger i = 0; i < starCount; ++i) {
        CALayer *star = [self pixelLayer];
        BOOL big = DKSceneRand(&sseed) < 0.35;
        if (big) {
            star.contents = (__bridge id)[DKDockThemeScene spriteNamed:@"pxstar"];
            star.bounds = CGRectMake(0, 0, U * 3, U * 3);
        } else {
            star.backgroundColor = DKSceneRGBA(0.90, 0.90, 1.0, 1);
            star.bounds = CGRectMake(0, 0, U, U);
        }
        if (motion) {
            CFTimeInterval d = 2.0 + DKSceneRand(&sseed) * 4.0;
            [star addAnimation:[self blinkFrom:1 to:0.25 duration:d at:0.4 + DKSceneRand(&sseed) * 0.3 length:0.25 phase:DKSceneRand(&sseed)] forKey:@"twinkle"];
        }
        [self pin:star at:0.03 + 0.94 * DKSceneRand(&sseed) lift:DKPixelCityRows * U + 6 + DKSceneRand(&sseed) * 34];
        [_edgeLayer addSublayer:star];
    }
    CALayer *moon = [self pixelLayer];
    moon.contents = (__bridge id)[DKDockThemeScene spriteNamed:@"pxmoon"];
    moon.bounds = CGRectMake(0, 0, U * 9, U * 9);
    moon.anchorPoint = CGPointMake(0.5, 0.0);
    moon.shadowColor = DKSceneRGBA(1.0, 0.88, 0.62, 1);
    moon.shadowOpacity = 0.7f;
    moon.shadowRadius = 6.0;
    moon.shadowOffset = CGSizeZero;
    [self pin:moon at:0.93 lift:DKPixelCityRows * U + 14];
    [_edgeLayer addSublayer:moon];

    // The skyline is a single crisp bitmap cropped to the Dock width.
    _cityClip = DKSceneLayer();
    _cityClip.masksToBounds = YES;
    _cityClip.anchorPoint = CGPointZero;
    [_edgeLayer addSublayer:_cityClip];
    CALayer *city = [self pixelLayer];
    _city = city;
    city.anchorPoint = CGPointZero;
    city.position = CGPointZero;
    city.bounds = CGRectMake(0, 0, DKPixelCityUnits * U, DKPixelCityRows * U);
    city.contents = (__bridge id)cityImage;
    [_cityClip addSublayer:city];
    CGImageRef litImage = NULL;
    DKPixelCityImage(NULL, &litImage);
    if (litImage && motion) {
        _cityLit = [CALayer layer];
        _cityLit.magnificationFilter = kCAFilterNearest;
        _cityLit.anchorPoint = CGPointZero;
        _cityLit.position = CGPointZero;
        _cityLit.bounds = city.bounds;
        _cityLit.contents = (__bridge id)litImage;
        _cityLit.opacity = 0.0f;
        CAGradientLayer *lamp = [CAGradientLayer layer];
        lamp.type = kCAGradientLayerRadial;
        lamp.startPoint = CGPointMake(0.5, 0.5);
        lamp.endPoint = CGPointMake(1.0, 1.0);
        lamp.colors = @[(__bridge id)DKSceneRGBA(0, 0, 0, 1), (__bridge id)DKSceneRGBA(0, 0, 0, 0.85), (__bridge id)DKSceneRGBA(0, 0, 0, 0)];
        lamp.locations = @[@0.0, @0.45, @1.0];
        lamp.bounds = CGRectMake(0, 0, 230, 110);
        lamp.position = CGPointMake(-200, 0);
        _cityLit.mask = lamp;
        [city addSublayer:_cityLit];
    }

    CGFloat maxX = MAX(w, 1400.0) + 400.0;
    uint32_t lseed = 0x11EEu;
    for (NSDictionary *d in lights) {
        CGFloat lx = [d[@"x"] doubleValue] * U, ly = [d[@"y"] doubleValue] * U;
        if (lx > maxX) continue;
        NSString *kind = d[@"k"];
        if ([kind isEqualToString:@"win"]) {
            CALayer *win = DKSceneLayer();
            win.frame = CGRectMake(lx, ly, U, U);
            int tone = [d[@"t"] intValue];
            win.backgroundColor = tone == 2 ? DKSceneRGBA(0.56, 0.78, 1.0, 1) : (tone == 1 ? DKSceneRGBA(0.86, 0.58, 0.32, 1) : DKSceneRGBA(1.0, 0.82, 0.44, 1));
            BOOL on = [d[@"on"] boolValue];
            win.opacity = on ? 1.0f : 0.0f;
            if (motion) {
                CFTimeInterval dur = 12.0 + DKSceneRand(&lseed) * 30.0;
                [win addAnimation:[self blinkFrom:on ? 1 : 0 to:on ? 0 : 1 duration:dur at:0.2 + DKSceneRand(&lseed) * 0.4
                                           length:0.2 + DKSceneRand(&lseed) * 0.35 phase:DKSceneRand(&lseed)] forKey:@"life"];
            }
            [city addSublayer:win];
        } else if ([kind isEqualToString:@"beacon"]) {
            CALayer *beacon = DKSceneLayer();
            beacon.frame = CGRectMake(lx, ly, U, U);
            beacon.backgroundColor = DKSceneRGBA(1.0, 0.28, 0.28, 1);
            beacon.shadowColor = beacon.backgroundColor;
            beacon.shadowOpacity = 0.9f;
            beacon.shadowRadius = 1.8;
            beacon.shadowOffset = CGSizeZero;
            if (motion) {
                [beacon addAnimation:[self blinkFrom:1 to:0.15 duration:1.6 + DKSceneRand(&lseed) * 0.8 at:0.5 length:0.45 phase:DKSceneRand(&lseed)] forKey:@"blink"];
            }
            [city addSublayer:beacon];
        } else if ([kind isEqualToString:@"lamp"]) {
            CAGradientLayer *halo = [self gradient];
            halo.type = kCAGradientLayerRadial;
            halo.startPoint = CGPointMake(0.5, 0.5);
            halo.endPoint = CGPointMake(1.0, 1.0);
            halo.colors = @[(__bridge id)DKSceneRGBA(1.0, 0.80, 0.48, 0.50), (__bridge id)DKSceneRGBA(1.0, 0.80, 0.48, 0.0)];
            halo.bounds = CGRectMake(0, 0, U * 10, U * 10);
            halo.position = CGPointMake(lx + U * 0.5, ly + U * 0.5);
            if (motion) {
                CAKeyframeAnimation *flicker = [CAKeyframeAnimation animationWithKeyPath:@"opacity"];
                flicker.values = @[@1, @1, @0.3, @1, @0.55, @1, @1];
                flicker.keyTimes = @[@0, @0.80, @0.815, @0.83, @0.845, @0.86, @1];
                flicker.duration = 9.0 + DKSceneRand(&lseed) * 6.0;
                flicker.repeatCount = HUGE_VALF;
                flicker.timeOffset = flicker.duration * DKSceneRand(&lseed);
                flicker.removedOnCompletion = NO;
                [halo addAnimation:flicker forKey:@"flicker"];
            }
            [city addSublayer:halo];
        } else if ([kind isEqualToString:@"sign"]) {
            int sw = [d[@"w"] intValue];
            int ci = [d[@"c"] intValue];
            CGImageRef img = DKCreateNeonSign(sw, ci, (uint32_t)[d[@"s"] unsignedIntValue]);
            CALayer *sign = [self pixelLayer];
            sign.frame = CGRectMake(lx, ly, sw * U, 2 * U);
            sign.contents = (__bridge_transfer id)img;
            sign.shadowColor = ci ? DKSceneRGBA(0.35, 0.92, 1.0, 1) : DKSceneRGBA(1.0, 0.36, 0.66, 1);
            sign.shadowOpacity = 0.95f;
            sign.shadowRadius = 2.6;
            sign.shadowOffset = CGSizeZero;
            if (motion) {
                CAKeyframeAnimation *buzz = [CAKeyframeAnimation animationWithKeyPath:@"opacity"];
                buzz.values = @[@1, @1, @0.2, @1, @0.2, @1, @1];
                buzz.keyTimes = @[@0, @0.70, @0.71, @0.72, @0.735, @0.75, @1];
                buzz.calculationMode = kCAAnimationDiscrete;
                buzz.duration = 6.0 + DKSceneRand(&lseed) * 8.0;
                buzz.repeatCount = HUGE_VALF;
                buzz.timeOffset = buzz.duration * DKSceneRand(&lseed);
                buzz.removedOnCompletion = NO;
                [sign addAnimation:buzz forKey:@"buzz"];
            }
            [city addSublayer:sign];
        }
    }

    // A ginger pixel cat strolls along the Dock edge in front of the city. Its
    // track stretches with the Dock; the cat is counter-scaled so it never distorts.
    _trackWidth = MAX(40.0, w);
    _catTrack = DKSceneLayer();
    _catTrack.anchorPoint = CGPointZero;
    _catTrack.bounds = CGRectMake(0, 0, _trackWidth, h + 20);
    _catTrack.position = CGPointZero;
    [_edgeLayer addSublayer:_catTrack];
    _cat = [self pixelLayer];
    _cat.anchorPoint = CGPointMake(0.5, 0.0);
    _cat.bounds = CGRectMake(0, 0, 14 * U, 9 * U);
    _cat.position = CGPointMake(_trackWidth * 0.42, h - 0.5);
    _cat.contents = (__bridge id)[DKDockThemeScene spriteNamed:@"pxcatSit"];
    [_catTrack addSublayer:_cat];
    if (motion) {
        CGFloat inset = DKSceneEdgeInset(w, h) + 10;
        const CFTimeInterval D = 52.0;
        CAKeyframeAnimation *walk = [CAKeyframeAnimation animationWithKeyPath:@"position.x"];
        walk.values = @[@(inset), @(_trackWidth * 0.42), @(_trackWidth * 0.42), @(_trackWidth - inset), @(_trackWidth - inset)];
        walk.keyTimes = @[@0, @(14.0 / D), @(24.0 / D), @(40.0 / D), @1];
        walk.duration = D;
        walk.repeatCount = HUGE_VALF;
        walk.timeOffset = 4.0;
        walk.removedOnCompletion = NO;
        [_cat addAnimation:walk forKey:@"walk"];
        [_cat addAnimation:[self catWalkContents] forKey:@"gait"];
        CAKeyframeAnimation *fade = [CAKeyframeAnimation animationWithKeyPath:@"opacity"];
        fade.values = @[@0, @1, @1, @0, @0];
        fade.keyTimes = @[@0, @(1.2 / D), @(38.8 / D), @(40.0 / D), @1];
        fade.duration = D;
        fade.repeatCount = HUGE_VALF;
        fade.timeOffset = 4.0;
        fade.removedOnCompletion = NO;
        [_cat addAnimation:fade forKey:@"fade"];
    }
    [self layoutDecorForWidth:w height:h];
}

- (void)layoutPixelSkyForWidth:(CGFloat)w height:(CGFloat)h {
    if (!_pixelSky) return;
    const CGFloat U = DKPixelUnit;
    int wU = (int)ceil(w / U), hU = (int)ceil(h / U);
    if (wU < 1 || hU < 1) return;
    if (hU != _skyRows || wU > _skyCols) {
        _skyCols = wU + 96;
        _skyRows = hU;
        CGImageRef img = DKCreatePixelSky(_skyCols, _skyRows);
        _pixelSky.contents = (__bridge_transfer id)img;
    }
    _pixelSky.frame = CGRectMake(0, h - hU * U, wU * U, hU * U);
    _pixelSky.contentsRect = CGRectMake(0, 0, (CGFloat)wU / (CGFloat)_skyCols, 1);
}

- (void)layoutDecorForWidth:(CGFloat)w height:(CGFloat)h {
    if (_finish == DKDockFinishSnow && _snowCap) [self layoutSnowForWidth:w height:h];
    CGFloat inset = DKSceneEdgeInset(w, h);
    for (CALayer *l in _decor) {
        CGFloat frac = [[l valueForKey:@"dkFrac"] doubleValue];
        CGFloat lift = [[l valueForKey:@"dkLift"] doubleValue];
        CGFloat x = round(w * frac);
        CGFloat y = h + lift;
        if (_finish == DKDockFinishSnow) y += DKSnowDepth(x, w, inset);
        l.position = CGPointMake(x, round(y * _scale) / _scale);
    }
    if (_cityClip) {
        CGFloat left = round(inset * _scale) / _scale;
        _cityClip.bounds = CGRectMake(0, 0, MAX(1, w - left * 2), DKPixelCityRows * DKPixelUnit);
        _cityClip.position = CGPointMake(left, h - 0.5);
    }
    if (_catTrack && _trackWidth > 0) {
        CGFloat sx = w / _trackWidth;
        _catTrack.transform = CATransform3DMakeScale(sx, 1, 1);
        _cat.transform = CATransform3DMakeScale(1.0 / MAX(0.01, sx), 1, 1);
    }
}

// A hand-planted meadow along the Dock's top edge. Every stem is seeded by its
// index, so the same Dock always grows the same garden.
- (void)buildMeadowForWidth:(CGFloat)w height:(CGFloat)h {
    NSInteger count = MAX(8, (NSInteger)floor(w / 10.0));
    _builtPlantCount = count;
    CGColorRef stemC = DKSceneRGBA(0.42, 0.54, 0.36, 0.95);
    CGColorRef leafC = DKSceneRGBA(0.50, 0.64, 0.42, 0.95);
    CGColorRef leafD = DKSceneRGBA(0.36, 0.48, 0.31, 0.95);
    CGColorRef petals[5] = { DKSceneRGBA(0.82, 0.46, 0.38, 1), DKSceneRGBA(0.88, 0.70, 0.36, 1),
                             DKSceneRGBA(0.88, 0.60, 0.64, 1), DKSceneRGBA(0.64, 0.57, 0.80, 1),
                             DKSceneRGBA(0.98, 0.96, 0.92, 1) };
    for (NSInteger i = 0; i < count; ++i) {
        uint32_t seed = 0xA5A5u + (uint32_t)i * 2654435761u;
        DKSceneNext(&seed);
        CGFloat stemH = 5.0 + DKSceneRand(&seed) * 11.0;
        CGFloat lean = (DKSceneRand(&seed) - 0.5) * 4.0;
        // holder bends away from the pointer; the plant inside keeps its own sway.
        CALayer *holder = DKSceneLayer();
        holder.anchorPoint = CGPointMake(0.5, 0.0);
        holder.bounds = CGRectMake(0, 0, 14, stemH + 6);
        CALayer *plant = DKSceneLayer();
        plant.anchorPoint = CGPointMake(0.5, 0.0);
        plant.bounds = CGRectMake(0, 0, 14, stemH + 6);
        plant.position = CGPointMake(7, 0);
        [holder addSublayer:plant];
        CGFloat cx = 7.0;

        CAShapeLayer *stem = [CAShapeLayer layer];
        DKSceneQuiet(stem);
        CGMutablePathRef sp = CGPathCreateMutable();
        CGPathMoveToPoint(sp, NULL, cx, 0);
        CGPathAddQuadCurveToPoint(sp, NULL, cx + lean * 0.2, stemH * 0.6, cx + lean, stemH);
        stem.path = sp;
        CGPathRelease(sp);
        stem.strokeColor = stemC;
        stem.fillColor = nil;
        stem.lineWidth = 0.8;
        stem.lineCap = kCALineCapRound;
        [plant addSublayer:stem];

        NSInteger leaves = 1 + (NSInteger)(DKSceneRand(&seed) * 2.2);
        for (NSInteger l = 0; l < leaves; ++l) {
            CGFloat t = 0.30 + 0.35 * (CGFloat)l / MAX(1, leaves) + DKSceneRand(&seed) * 0.1;
            CGFloat side = (l % 2) ? -1 : 1;
            CAShapeLayer *leaf = [CAShapeLayer layer];
            DKSceneQuiet(leaf);
            CGFloat lw = 3.2 + DKSceneRand(&seed) * 1.6;
            CGMutablePathRef lp = CGPathCreateMutable();
            CGPathMoveToPoint(lp, NULL, 0, 0);
            CGPathAddQuadCurveToPoint(lp, NULL, lw * 0.5, lw * 0.55, lw, 0);
            CGPathAddQuadCurveToPoint(lp, NULL, lw * 0.5, -lw * 0.25, 0, 0);
            leaf.path = lp;
            CGPathRelease(lp);
            leaf.fillColor = (l % 2) ? leafD : leafC;
            leaf.position = CGPointMake(cx + lean * t * t, stemH * t);
            leaf.transform = CATransform3DMakeRotation(side > 0 ? 0.55 : M_PI - 0.55, 0, 0, 1);
            [plant addSublayer:leaf];
        }

        if (DKSceneRand(&seed) < 0.42) {
            CGColorRef pc = petals[(NSInteger)(DKSceneRand(&seed) * 5) % 5];
            CGFloat r = 1.5 + DKSceneRand(&seed) * 1.0;
            CGPoint top = CGPointMake(cx + lean, stemH);
            NSInteger n = 5;
            for (NSInteger k = 0; k < n; ++k) {
                CGFloat a = (CGFloat)k / n * M_PI * 2 + DKSceneRand(&seed) * 0.2;
                CALayer *petal = DKSceneLayer();
                petal.backgroundColor = pc;
                petal.bounds = CGRectMake(0, 0, r * 1.25, r * 1.25);
                petal.cornerRadius = r * 0.62;
                petal.position = CGPointMake(top.x + cos(a) * r * 0.85, top.y + sin(a) * r * 0.85);
                [plant addSublayer:petal];
            }
            CALayer *heart = DKSceneLayer();
            heart.backgroundColor = DKSceneRGBA(0.86, 0.66, 0.26, 1);
            heart.bounds = CGRectMake(0, 0, r * 0.9, r * 0.9);
            heart.cornerRadius = r * 0.45;
            heart.position = top;
            [plant addSublayer:heart];
        } else if (DKSceneRand(&seed) < 0.35) {
            for (NSInteger k = 0; k < 3; ++k) {
                CALayer *g = DKSceneLayer();
                g.backgroundColor = DKSceneRGBA(0.72, 0.62, 0.40, 1);
                g.bounds = CGRectMake(0, 0, 1.4, 2.6);
                g.cornerRadius = 0.7;
                g.position = CGPointMake(cx + lean + (k - 1) * 1.1, stemH - k * 1.2 + 1.5);
                g.transform = CATransform3DMakeRotation((k - 1) * 0.5, 0, 0, 1);
                [plant addSublayer:g];
            }
        }

        CGFloat sway = 0.035 + DKSceneRand(&seed) * 0.05;
        CABasicAnimation *a = [self loop:@"transform.rotation.z" from:@(-sway) to:@(sway)
                                duration:2.6 + DKSceneRand(&seed) * 2.2 reverses:YES phase:DKSceneRand(&seed)];
        [plant addAnimation:a forKey:@"sway"];
        [_edgeLayer addSublayer:holder];
        [_plants addObject:holder];
    }
    [self layoutMeadowForWidth:w height:h];
}

- (void)layoutMeadowForWidth:(CGFloat)w height:(CGFloat)h {
    NSInteger count = (NSInteger)_plants.count;
    if (count == 0) return;
    CGFloat inset = MIN(18.0, w * 0.04);
    CGFloat span = MAX(1.0, w - inset * 2.0);
    for (NSInteger i = 0; i < count; ++i) {
        uint32_t seed = 0x77u + (uint32_t)i * 40503u;
        CGFloat jitter = (DKSceneRand(&seed) - 0.5) * (span / count) * 0.6;
        CGFloat x = inset + span * ((CGFloat)i + 0.5) / count + jitter;
        _plants[i].position = CGPointMake(round(x), h - 0.5);
    }
}

#pragma mark - Hover: each scene answers the pointer

- (void)track:(CALayer *)layer for:(CFTimeInterval)seconds {
    [_transients addObject:layer];
    while (_transients.count > 24) {
        [_transients.firstObject removeFromSuperlayer];
        [_transients removeObjectAtIndex:0];
    }
    __weak typeof(self) weakSelf = self;
    __weak CALayer *weakLayer = layer;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(seconds * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        CALayer *l = weakLayer;
        typeof(self) strongSelf = weakSelf;
        if (!l) return;
        [l removeFromSuperlayer];
        if (strongSelf) [strongSelf->_transients removeObject:l];
    });
}

// One-shot particle burst. The emitter stops emitting after `emit` seconds and
// is removed once its last particle has faded.
- (CAEmitterLayer *)burstIn:(CALayer *)host at:(CGPoint)p cell:(CAEmitterCell *)cell emit:(CFTimeInterval)emit {
    CAEmitterLayer *e = [self emitter];
    e.seed = (uint32_t)arc4random();
    e.emitterShape = kCAEmitterLayerPoint;
    e.emitterPosition = p;
    e.frame = host.bounds;
    e.emitterCells = @[cell];
    e.beginTime = [host convertTime:CACurrentMediaTime() fromLayer:nil];
    [host addSublayer:e];
    __weak CAEmitterLayer *weakEmitter = e;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(emit * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        weakEmitter.birthRate = 0;
    });
    [self track:e for:emit + cell.lifetime + cell.lifetimeRange + 0.2];
    return e;
}

- (void)spring:(CALayer *)layer to:(CATransform3D)target {
    if (CATransform3DEqualToTransform(layer.transform, target)) return;
    CALayer *pres = layer.presentationLayer;
    CATransform3D from = pres ? pres.transform : layer.transform;
    CASpringAnimation *s = [CASpringAnimation animationWithKeyPath:@"transform"];
    s.fromValue = [NSValue valueWithCATransform3D:from];
    s.toValue = [NSValue valueWithCATransform3D:target];
    s.damping = 9.0;
    s.stiffness = 170.0;
    s.mass = 0.7;
    s.duration = s.settlingDuration;
    layer.transform = target;
    [layer addAnimation:s forKey:@"hover"];
}

- (void)glide:(CALayer *)layer to:(CGPoint)target duration:(CFTimeInterval)d {
    CALayer *pres = layer.presentationLayer;
    CABasicAnimation *a = [CABasicAnimation animationWithKeyPath:@"position"];
    a.fromValue = [NSValue valueWithPoint:NSPointFromCGPoint(pres ? pres.position : layer.position)];
    a.toValue = [NSValue valueWithPoint:NSPointFromCGPoint(target)];
    a.duration = d;
    a.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
    layer.position = target;
    [layer addAnimation:a forKey:@"glide"];
}

- (void)fade:(CALayer *)layer to:(float)opacity duration:(CFTimeInterval)d {
    CALayer *pres = layer.presentationLayer;
    CABasicAnimation *a = [CABasicAnimation animationWithKeyPath:@"opacity"];
    a.fromValue = @(pres ? pres.opacity : layer.opacity);
    a.toValue = @(opacity);
    a.duration = d;
    layer.opacity = opacity;
    [layer addAnimation:a forKey:@"fade"];
}

- (void)pointerMovedTo:(CGPoint)point active:(BOOL)active {
    if (!_decorated || _paused || _lastOrientation != DKOrientationBottom || [self reduceMotion]) active = NO;
    if (!active && !_hoverActive) return;
    BOOL entered = active && !_hoverActive;
    BOOL left = !active && _hoverActive;
    _hoverActive = active;
    CGFloat w = _lastSize.width, h = _lastSize.height;
    if (w < 4 || h < 4) return;
    CGFloat x = MAX(0, MIN(w, point.x));
    CFTimeInterval now = CACurrentMediaTime();
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    switch (_finish) {
        case DKDockFinishBloom: [self bloomHoverAt:x width:w height:h entered:entered left:left now:now]; break;
        case DKDockFinishTide:  [self tideHoverAt:x width:w height:h entered:entered left:left now:now]; break;
        case DKDockFinishSnow:  [self snowHoverAt:x width:w height:h entered:entered left:left now:now]; break;
        case DKDockFinishDusk:  [self cityHoverAt:x width:w height:h entered:entered left:left now:now]; break;
        default: break;
    }
    [CATransaction commit];
    _hoverX = x;
}

#pragma mark Bloom: stems part around your hand, a butterfly follows

- (CALayer *)makeButterfly {
    CALayer *b = DKSceneLayer();
    b.bounds = CGRectMake(0, 0, 12, 9);
    CALayer *wings = DKSceneLayer();
    wings.frame = b.bounds;
    CGColorRef wingC = DKSceneRGBA(0.96, 0.70, 0.34, 1);
    CGColorRef wingD = DKSceneRGBA(0.86, 0.48, 0.36, 1);
    CGMutablePathRef upper = CGPathCreateMutable();
    CGPathAddEllipseInRect(upper, NULL, CGRectMake(0.6, 4.0, 5.2, 4.6));
    CGPathAddEllipseInRect(upper, NULL, CGRectMake(6.2, 4.0, 5.2, 4.6));
    [wings addSublayer:DKSceneShape(upper, wingC)];
    CGPathRelease(upper);
    CGMutablePathRef lower = CGPathCreateMutable();
    CGPathAddEllipseInRect(lower, NULL, CGRectMake(1.8, 1.0, 3.8, 3.6));
    CGPathAddEllipseInRect(lower, NULL, CGRectMake(6.4, 1.0, 3.8, 3.6));
    [wings addSublayer:DKSceneShape(lower, wingD)];
    CGPathRelease(lower);
    CGMutablePathRef dots = CGPathCreateMutable();
    CGPathAddEllipseInRect(dots, NULL, CGRectMake(2.2, 5.8, 1.2, 1.2));
    CGPathAddEllipseInRect(dots, NULL, CGRectMake(8.6, 5.8, 1.2, 1.2));
    [wings addSublayer:DKSceneShape(dots, DKSceneRGBA(1, 0.96, 0.9, 1))];
    CGPathRelease(dots);
    [b addSublayer:wings];
    CGMutablePathRef body = CGPathCreateMutable();
    CGPathAddRoundedRect(body, NULL, CGRectMake(5.4, 1.2, 1.2, 6.6), 0.6, 0.6);
    CAShapeLayer *bodyL = DKSceneShape(body, DKSceneRGBA(0.30, 0.24, 0.20, 1));
    [b addSublayer:bodyL];
    CGPathRelease(body);
    CABasicAnimation *flap = [self loop:@"transform.scale.x" from:@1.0 to:@0.18 duration:0.11 reverses:YES phase:0];
    [wings addAnimation:flap forKey:@"flap"];
    CABasicAnimation *bob = [self loop:@"transform.translation.y" from:@(-1.5) to:@(1.5) duration:0.42 reverses:YES phase:0];
    [b addAnimation:bob forKey:@"bob"];
    b.opacity = 0.0f;
    return b;
}

- (void)bloomHoverAt:(CGFloat)x width:(CGFloat)w height:(CGFloat)h entered:(BOOL)entered left:(BOOL)left now:(CFTimeInterval)now {
    (void)w;
    const CGFloat R = 64.0;
    for (CALayer *holder in _plants) {
        CGFloat dx = holder.position.x - x;
        CGFloat d = fabs(dx);
        CATransform3D target = CATransform3DIdentity;
        if (!left && d < R) {
            CGFloat f = 1.0 - d / R;
            f = f * f * (3.0 - 2.0 * f);
            CGFloat angle = (dx >= 0 ? -1.0 : 1.0) * 0.62 * f;
            target = CATransform3DMakeRotation(angle, 0, 0, 1);
            target = CATransform3DScale(target, 1.0 + 0.24 * f, 1.0 + 0.24 * f, 1);
        }
        [self spring:holder to:target];
    }
    if (!_butterfly && !left) {
        _butterfly = [self makeButterfly];
        _butterfly.position = CGPointMake(x - 70, h + 70);
        [_edgeLayer addSublayer:_butterfly];
    }
    if (entered) {
        [self fade:_butterfly to:1.0f duration:0.4];
        CAEmitterCell *petal = [self cellWithSprite:@"petal"];
        petal.birthRate = 70;
        petal.lifetime = 2.6;
        petal.lifetimeRange = 0.8;
        petal.velocity = 22;
        petal.velocityRange = 10;
        petal.emissionLongitude = M_PI_2;
        petal.emissionRange = 1.0;
        petal.yAcceleration = -14;
        petal.spin = 2.0;
        petal.spinRange = 3.0;
        petal.scale = 0.30;
        petal.scaleRange = 0.10;
        petal.alphaSpeed = -0.35;
        petal.color = DKSceneRGBA(0.92, 0.66, 0.66, 1);
        petal.redRange = 0.08;
        petal.greenRange = 0.16;
        petal.blueRange = 0.10;
        [self burstIn:_edgeLayer at:CGPointMake(x, h + 8) cell:petal emit:0.09];
    }
    if (left) {
        [self glide:_butterfly to:CGPointMake(_hoverX + 90, h + 110) duration:1.4];
        [self fade:_butterfly to:0.0f duration:1.3];
        return;
    }
    if (now - _lastSpawn > 0.12) {
        _lastSpawn = now;
        CGFloat side = sin(now * 1.7) * 16.0;
        [self glide:_butterfly to:CGPointMake(x + side, h + 24 + 7 * sin(now * 2.3)) duration:0.6];
    }
}

#pragma mark Tide: ripples, a light in the water, a fish that leaps

- (CAShapeLayer *)rippleAt:(CGPoint)p width:(CGFloat)rw {
    CAShapeLayer *ring = [CAShapeLayer layer];
    DKSceneQuiet(ring);
    CGMutablePathRef path = CGPathCreateMutable();
    CGPathAddEllipseInRect(path, NULL, CGRectMake(-rw * 0.5, -rw * 0.1, rw, rw * 0.2));
    ring.path = path;
    CGPathRelease(path);
    ring.fillColor = nil;
    ring.strokeColor = DKSceneRGBA(0.92, 1.0, 1.0, 1.0);
    ring.lineWidth = 1.1;
    ring.shadowColor = DKSceneRGBA(0.6, 1.0, 0.95, 1);
    ring.shadowOpacity = 0.8f;
    ring.shadowRadius = 1.5;
    ring.shadowOffset = CGSizeZero;
    ring.position = p;
    ring.opacity = 0.0f;
    CABasicAnimation *grow = [CABasicAnimation animationWithKeyPath:@"transform"];
    grow.fromValue = [NSValue valueWithCATransform3D:CATransform3DMakeScale(0.2, 0.2, 1)];
    grow.toValue = [NSValue valueWithCATransform3D:CATransform3DMakeScale(1.7, 1.4, 1)];
    CABasicAnimation *fadeOut = [CABasicAnimation animationWithKeyPath:@"opacity"];
    fadeOut.fromValue = @0.9;
    fadeOut.toValue = @0.0;
    CAAnimationGroup *g = [CAAnimationGroup animation];
    g.animations = @[grow, fadeOut];
    g.duration = 1.4;
    g.timingFunction = [CAMediaTimingFunction functionWithControlPoints:0.2 :0.7 :0.3 :1.0];
    [ring addAnimation:g forKey:@"ripple"];
    [_edgeLayer addSublayer:ring];
    [self track:ring for:1.45];
    return ring;
}

- (void)leapFishAt:(CGFloat)x height:(CGFloat)h {
    CGFloat dir = (arc4random_uniform(2) == 0) ? 1.0 : -1.0;
    CAShapeLayer *fish = [CAShapeLayer layer];
    DKSceneQuiet(fish);
    CGMutablePathRef path = CGPathCreateMutable();
    CGPathAddEllipseInRect(path, NULL, CGRectMake(-4.5, -1.8, 9, 3.6));
    CGPathMoveToPoint(path, NULL, -3.6, 0);
    CGPathAddLineToPoint(path, NULL, -7.6, 2.4);
    CGPathAddLineToPoint(path, NULL, -7.0, 0);
    CGPathAddLineToPoint(path, NULL, -7.6, -2.4);
    CGPathCloseSubpath(path);
    fish.path = path;
    CGPathRelease(path);
    fish.fillColor = DKSceneRGBA(0.78, 0.96, 0.98, 1);
    fish.strokeColor = DKSceneRGBA(0.25, 0.55, 0.62, 0.9);
    fish.lineWidth = 0.5;
    CALayer *eye = DKSceneLayer();
    eye.frame = CGRectMake(2.2, 0.2, 0.9, 0.9);
    eye.cornerRadius = 0.45;
    eye.backgroundColor = DKSceneRGBA(0.1, 0.2, 0.25, 1);
    [fish addSublayer:eye];
    fish.transform = CATransform3DMakeScale(dir, 1, 1);
    CGPoint start = CGPointMake(x - 18 * dir, h - 4), end = CGPointMake(x + 18 * dir, h - 4);
    fish.position = end;
    fish.opacity = 0.0f;
    CGMutablePathRef arc = CGPathCreateMutable();
    CGPathMoveToPoint(arc, NULL, start.x, start.y);
    CGPathAddQuadCurveToPoint(arc, NULL, x, h + 46, end.x, end.y);
    CAKeyframeAnimation *fly = [CAKeyframeAnimation animationWithKeyPath:@"position"];
    fly.path = arc;
    CGPathRelease(arc);
    fly.rotationMode = kCAAnimationRotateAuto;
    CAKeyframeAnimation *show = [CAKeyframeAnimation animationWithKeyPath:@"opacity"];
    show.values = @[@0, @1, @1, @0];
    show.keyTimes = @[@0, @0.08, @0.9, @1];
    CAAnimationGroup *g = [CAAnimationGroup animation];
    g.animations = @[fly, show];
    g.duration = 0.95;
    [fish addAnimation:g forKey:@"leap"];
    [_edgeLayer addSublayer:fish];
    [self track:fish for:1.0];

    CAEmitterCell *drop = [self cellWithSprite:@"bubble"];
    drop.birthRate = 90;
    drop.lifetime = 0.7;
    drop.lifetimeRange = 0.2;
    drop.velocity = 26;
    drop.velocityRange = 10;
    drop.emissionLongitude = M_PI_2;
    drop.emissionRange = 0.8;
    drop.yAcceleration = -90;
    drop.scale = 0.08;
    drop.scaleRange = 0.04;
    drop.color = DKSceneRGBA(0.9, 1.0, 1.0, 0.9);
    [self burstIn:_edgeLayer at:start cell:drop emit:0.06];
    [self rippleAt:start width:26];
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.88 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        typeof(self) strongSelf = weakSelf;
        if (!strongSelf || !strongSelf->_decorated || strongSelf->_paused) return;
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        [strongSelf burstIn:strongSelf->_edgeLayer at:end cell:drop emit:0.07];
        [strongSelf rippleAt:end width:34];
        [CATransaction commit];
    });
}

- (void)tideHoverAt:(CGFloat)x width:(CGFloat)w height:(CGFloat)h entered:(BOOL)entered left:(BOOL)left now:(CFTimeInterval)now {
    (void)w;
    if (!_hoverGlow) {
        _hoverGlow = [self gradient];
        _hoverGlow.type = kCAGradientLayerRadial;
        _hoverGlow.startPoint = CGPointMake(0.5, 0.5);
        _hoverGlow.endPoint = CGPointMake(1.0, 1.0);
        _hoverGlow.colors = @[(__bridge id)DKSceneRGBA(0.62, 1.0, 0.95, 0.50), (__bridge id)DKSceneRGBA(0.62, 1.0, 0.95, 0.0)];
        _hoverGlow.opacity = 0.0f;
        [_bodyLayer addSublayer:_hoverGlow];
        _hoverBubbles = [self emitter];
        _hoverBubbles.emitterShape = kCAEmitterLayerLine;
        CAEmitterCell *bubble = [self cellWithSprite:@"bubble"];
        bubble.birthRate = 9;
        bubble.lifetime = 3.2;
        bubble.velocity = 12;
        bubble.velocityRange = 5;
        bubble.yAcceleration = 4;
        bubble.emissionLongitude = M_PI_2;
        bubble.emissionRange = 0.3;
        bubble.scale = 0.16;
        bubble.scaleRange = 0.08;
        bubble.alphaSpeed = -0.2;
        bubble.color = DKSceneRGBA(0.9, 1.0, 1.0, 0.85);
        _hoverBubbles.emitterCells = @[bubble];
        _hoverBubbles.birthRate = 0;
        [_bodyLayer addSublayer:_hoverBubbles];
    }
    _hoverGlow.bounds = CGRectMake(0, 0, 190, h * 2.2);
    _hoverBubbles.frame = _bodyLayer.bounds;
    if (left) {
        [self fade:_hoverGlow to:0.0f duration:0.9];
        _hoverBubbles.birthRate = 0;
        return;
    }
    if (entered) {
        _hoverGlow.position = CGPointMake(x, h * 0.8);
        [self fade:_hoverGlow to:1.0f duration:0.35];
        _hoverBubbles.beginTime = [_bodyLayer convertTime:CACurrentMediaTime() fromLayer:nil];
        _hoverBubbles.birthRate = 1;
        [self leapFishAt:x height:h];
        _lastFeature = now;
    } else {
        [self glide:_hoverGlow to:CGPointMake(x, h * 0.8) duration:0.3];
    }
    _hoverBubbles.emitterPosition = CGPointMake(x, 0);
    _hoverBubbles.emitterSize = CGSizeMake(26, 1);
    if (fabs(x - _lastSpawnX) > 22 || now - _lastSpawn > 0.45) {
        _lastSpawn = now;
        _lastSpawnX = x;
        [self rippleAt:CGPointMake(x, h - 3.0) width:44];
        [self rippleAt:CGPointMake(x, h - 3.0) width:24];
    }
    if (now - _lastFeature > 3.6) {
        _lastFeature = now;
        [self leapFishAt:x height:h];
    }
}

#pragma mark Snow: kick up powder, shake the pines, the snowman watches you

- (void)snowHoverAt:(CGFloat)x width:(CGFloat)w height:(CGFloat)h entered:(BOOL)entered left:(BOOL)left now:(CFTimeInterval)now {
    if (left) {
        for (CALayer *l in _decor) {
            if ([[l valueForKey:@"dkSnowman"] boolValue]) [self spring:l to:CATransform3DIdentity];
        }
        return;
    }
    CGFloat inset = DKSceneEdgeInset(w, h);
    CAEmitterCell *powder = [self cellWithSprite:@"flake"];
    powder.birthRate = 110;
    powder.lifetime = 1.5;
    powder.lifetimeRange = 0.5;
    powder.velocity = 20;
    powder.velocityRange = 9;
    powder.emissionLongitude = M_PI_2;
    powder.emissionRange = 1.0;
    powder.yAcceleration = -16;
    powder.xAcceleration = 3;
    powder.spin = 1.2;
    powder.spinRange = 2.0;
    powder.scale = 0.12;
    powder.scaleRange = 0.06;
    powder.alphaSpeed = -0.55;
    powder.color = DKSceneRGBA(1, 1, 1, 0.95);
    if (entered || fabs(x - _lastSpawnX) > 18 || now - _lastSpawn > 0.35) {
        _lastSpawn = now;
        _lastSpawnX = x;
        [self burstIn:_edgeLayer at:CGPointMake(x, h + DKSnowDepth(x, w, inset) + 0.5) cell:powder emit:0.06];
    }
    for (CALayer *l in _decor) {
        CGFloat dx = x - l.position.x;
        if ([[l valueForKey:@"dkSnowman"] boolValue]) {
            // The snowman's nose points right by default; he turns to face you.
            CATransform3D face = fabs(dx) < 150 && dx < 0 ? CATransform3DMakeScale(-1, 1, 1) : CATransform3DIdentity;
            [self spring:l to:face];
            CFTimeInterval last = [[l valueForKey:@"dkHop"] doubleValue];
            if (fabs(dx) < 24 && now - last > 1.0) {
                [l setValue:@(now) forKey:@"dkHop"];
                CAKeyframeAnimation *hop = [CAKeyframeAnimation animationWithKeyPath:@"position.y"];
                hop.values = @[@0, @6, @0, @2, @0];
                hop.keyTimes = @[@0, @0.35, @0.7, @0.85, @1];
                hop.additive = YES;
                hop.duration = 0.55;
                hop.timingFunctions = @[[CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut],
                                        [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseIn],
                                        [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut],
                                        [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseIn]];
                [l addAnimation:hop forKey:@"hop"];
            }
            continue;
        }
        if (fabs(dx) > 14) continue;
        CFTimeInterval last = [[l valueForKey:@"dkShake"] doubleValue];
        if (now - last < 1.1) continue;
        [l setValue:@(now) forKey:@"dkShake"];
        CAKeyframeAnimation *shake = [CAKeyframeAnimation animationWithKeyPath:@"transform.rotation.z"];
        shake.values = @[@0, @0.16, @-0.13, @0.09, @-0.05, @0.02, @0];
        shake.duration = 0.8;
        [l addAnimation:shake forKey:@"shake"];
        CAEmitterCell *shed = [self cellWithSprite:@"flake"];
        shed.birthRate = 140;
        shed.lifetime = 1.6;
        shed.velocity = 8;
        shed.velocityRange = 6;
        shed.emissionLongitude = -M_PI_2;
        shed.emissionRange = 1.4;
        shed.yAcceleration = -22;
        shed.scale = 0.10;
        shed.scaleRange = 0.05;
        shed.alphaSpeed = -0.5;
        shed.color = DKSceneRGBA(1, 1, 1, 0.95);
        [self burstIn:_edgeLayer at:CGPointMake(l.position.x, l.position.y + l.bounds.size.height * 0.75) cell:shed emit:0.08];
    }
}

#pragma mark Night City: windows wake up around you, fireworks over the roofs

- (void)launchFireworkAt:(CGFloat)x height:(CGFloat)h {
    const CGFloat U = DKPixelUnit;
    CGFloat top = h + DKPixelCityRows * U * 0.7;
    CGFloat apexY = h + DKPixelCityRows * U + 12 + (CGFloat)arc4random_uniform(22);
    CGFloat apexX = round((x + ((CGFloat)arc4random_uniform(40) - 20.0)) / U) * U;
    CALayer *rocket = [self pixelLayer];
    rocket.bounds = CGRectMake(0, 0, U, U * 2);
    rocket.backgroundColor = DKSceneRGBA(1.0, 0.92, 0.72, 1);
    rocket.position = CGPointMake(apexX, apexY);
    rocket.opacity = 0.0f;
    CABasicAnimation *rise = [CABasicAnimation animationWithKeyPath:@"position.y"];
    rise.fromValue = @(top);
    rise.toValue = @(apexY);
    rise.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
    CAKeyframeAnimation *show = [CAKeyframeAnimation animationWithKeyPath:@"opacity"];
    show.values = @[@1, @1, @0];
    show.keyTimes = @[@0, @0.9, @1];
    show.calculationMode = kCAAnimationDiscrete;
    CAAnimationGroup *g = [CAAnimationGroup animation];
    g.animations = @[rise, show];
    g.duration = 0.55;
    [rocket addAnimation:g forKey:@"rise"];
    [_edgeLayer addSublayer:rocket];
    [self track:rocket for:0.6];

    static const CGFloat palette[4][3] = { {1.0, 0.40, 0.70}, {0.40, 0.92, 1.0}, {1.0, 0.84, 0.40}, {0.55, 1.0, 0.70} };
    const CGFloat *c = palette[arc4random_uniform(4)];
    CAEmitterCell *spark = [self cellWithSprite:@"pxdot"];
    spark.magnificationFilter = kCAFilterNearest;
    spark.birthRate = 620;
    spark.lifetime = 1.1;
    spark.lifetimeRange = 0.3;
    spark.velocity = 34;
    spark.velocityRange = 5;
    spark.emissionRange = M_PI * 2;
    spark.yAcceleration = -18;
    spark.scale = U;
    spark.alphaSpeed = -0.75;
    spark.color = DKSceneRGBA(c[0], c[1], c[2], 1);
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.52 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        typeof(self) strongSelf = weakSelf;
        if (!strongSelf || !strongSelf->_decorated || strongSelf->_paused) return;
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        [strongSelf burstIn:strongSelf->_edgeLayer at:CGPointMake(apexX, apexY) cell:spark emit:0.08];
        [CATransaction commit];
    });
}

- (void)cityHoverAt:(CGFloat)x width:(CGFloat)w height:(CGFloat)h entered:(BOOL)entered left:(BOOL)left now:(CFTimeInterval)now {
    (void)w;
    if (_cityLit) {
        if (left) {
            [self fade:_cityLit to:0.0f duration:0.9];
        } else {
            CGFloat cityX = x - _cityClip.position.x;
            CALayer *lamp = _cityLit.mask;
            if (entered) {
                lamp.position = CGPointMake(cityX, 6);
                [self fade:_cityLit to:1.0f duration:0.35];
            } else {
                [self glide:lamp to:CGPointMake(cityX, 6) duration:0.22];
            }
        }
    }
    if (left) return;
    if (entered || now - _lastFeature > 1.25) {
        _lastFeature = now;
        [self launchFireworkAt:x height:h];
    }
}

#pragma mark - Geometry

- (void)layoutInBounds:(CGRect)bounds bodyHeight:(CGFloat)bodyHeight orientation:(DKOrientation)orientation scale:(CGFloat)scale {
    CGSize size = bounds.size;
    if (size.width < 4 || size.height < 4) return;
    _scale = MAX(1.0, scale);
    BOOL orientationChanged = orientation != _lastOrientation;
    _lastOrientation = orientation;
    CGFloat w = size.width, h = size.height;
    self.frame = bounds;
    _bodyLayer.frame = CGRectMake(0, 0, w, MAX(h, bodyHeight));
    _edgeLayer.frame = CGRectMake(0, 0, w, h);
    _base.frame = _bodyLayer.bounds;
    for (CALayer *g in _glows) g.frame = _bodyLayer.bounds;

    switch (_finish) {
        case DKDockFinishSnow:
            _surfaceGlow.frame = CGRectMake(0, h * 0.6, w, h * 0.4);
            break;
        case DKDockFinishDusk:
            _surfaceGlow.frame = CGRectMake(0, 0, w, h * 0.55);
            [self layoutPixelSkyForWidth:w height:h];
            break;
        case DKDockFinishTide: {
            CGRect big = CGRectMake(-128, -128, w + 384, h + 384);
            _causticA.frame = big;
            _causticB.bounds = CGRectMake(0, 0, w + 384, h + 384);
            _causticB.position = CGPointMake(w * 0.5, h * 0.5);
            for (NSUInteger i = 0; i < _rays.count; ++i) {
                _rays[i].bounds = CGRectMake(0, 0, MAX(10, h * 0.42), h * 1.6);
                _rays[i].position = CGPointMake(w * (0.16 + 0.23 * i), h + 2);
                if (!_decorated || [self reduceMotion]) _rays[i].transform = CATransform3DMakeRotation(-0.36, 0, 0, 1);
            }
            CGFloat surface = h - 3.0;
            _surfaceGlow.frame = CGRectMake(0, h * 0.55, w, h * 0.45);
            CGFloat lambda = 26.0;
            CGMutablePathRef a = CGPathCreateMutable();
            CGMutablePathRef b = CGPathCreateMutable();
            for (CGFloat x = -lambda; x <= w + lambda * 2; x += 1.0) {
                CGFloat ya = surface + 1.1 * sin(x / lambda * M_PI * 2);
                CGFloat yb = surface - 2.4 + 0.8 * sin(x / lambda * M_PI * 2 + 1.7);
                if (x == -lambda) { CGPathMoveToPoint(a, NULL, x, ya); CGPathMoveToPoint(b, NULL, x, yb); }
                else { CGPathAddLineToPoint(a, NULL, x, ya); CGPathAddLineToPoint(b, NULL, x, yb); }
            }
            _waveA.frame = _bodyLayer.bounds;
            _waveB.frame = _bodyLayer.bounds;
            _waveA.path = a;
            _waveB.path = b;
            CGPathRelease(a);
            CGPathRelease(b);
            break;
        }
        default:
            break;
    }

    BOOL sizeChanged = fabs(size.width - _lastSize.width) > 0.5 || fabs(size.height - _lastSize.height) > 0.5;
    if (orientationChanged) {
        [self removeLiveScene];
    }
    BOOL needsBuild = _decorated && !_bodyEmitter && !_edgeEmitter && _plants.count == 0 && _decor.count == 0 &&
                      !_snowCap && !_waveA.animationKeys.count;
    if (needsBuild) {
        [self buildLiveSceneForSize:size];
    } else if (sizeChanged && _decorated) {
        if (_finish == DKDockFinishBloom) {
            NSInteger want = MAX(8, (NSInteger)floor(w / 10.0));
            if (labs(want - _builtPlantCount) > 2) {
                for (CALayer *p in _plants) [p removeFromSuperlayer];
                [_plants removeAllObjects];
                [_edgeEmitter removeFromSuperlayer];
                _edgeEmitter = nil;
                [self buildLiveSceneForSize:size];
            } else {
                [self layoutMeadowForWidth:w height:h];
            }
        } else if (_finish == DKDockFinishSnow || _finish == DKDockFinishDusk) {
            [self layoutDecorForWidth:w height:h];
        }
    }

    // Emitters follow the floor every frame (cheap property sets, no rebuild).
    if (_bodyEmitter && _finish == DKDockFinishTide) {
        _bodyEmitter.frame = _bodyLayer.bounds;
        _bodyEmitter.emitterPosition = CGPointMake(w * 0.5, -2);
        _bodyEmitter.emitterSize = CGSizeMake(w * 0.94, 1);
    }
    if (_edgeEmitter) {
        _edgeEmitter.frame = _edgeLayer.bounds;
        if (_finish == DKDockFinishBloom) {
            _edgeEmitter.emitterPosition = CGPointMake(w * 0.5, h + 54);
            _edgeEmitter.emitterSize = CGSizeMake(w * 0.92, 1);
        } else if (_finish == DKDockFinishSnow) {
            _edgeEmitter.emitterPosition = CGPointMake(w * 0.5, h + 74);
            _edgeEmitter.emitterSize = CGSizeMake(w * 0.98, 1);
        }
    }
    if (sizeChanged) _lastSize = size;
}

@end
