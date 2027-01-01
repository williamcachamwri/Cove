#import "DKDockThemeScene.h"
#import <CoreImage/CoreImage.h>
#import <math.h>
#import <ImageIO/ImageIO.h>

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

// Small original paintings at 2x, or at native texel size for pixel art.
// The renderer and thumbnails share immutable images, not duplicated views.
static id DKSceneArt(NSString *name) {
    static NSMutableDictionary<NSString *, id> *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ cache = [NSMutableDictionary dictionary]; });
    id image = cache[name];
    if (image) return image;
    NSURL *url = [NSBundle.mainBundle URLForResource:name withExtension:@"png" subdirectory:@"DockScenes"];
    if (!url) return nil;
    CGImageSourceRef src = CGImageSourceCreateWithURL((__bridge CFURLRef)url, NULL);
    if (!src) return nil;
    image = CFBridgingRelease(CGImageSourceCreateImageAtIndex(src, 0, (__bridge CFDictionaryRef)@{
        (__bridge NSString *)kCGImageSourceShouldCacheImmediately: @YES
    }));
    CFRelease(src);
    if (image) cache[name] = image;
    return image;
}

static CALayer *DKScenePainting(NSString *name, CGSize size, BOOL pixels) {
    CALayer *layer = DKSceneLayer();
    layer.name = name;
    layer.contents = DKSceneArt(name);
    layer.bounds = (CGRect){CGPointZero, size};
    if (pixels) {
        layer.minificationFilter = kCAFilterNearest;
        layer.magnificationFilter = kCAFilterNearest;
    }
    return layer;
}

// A repeating strip has one bitmap, even on an ultrawide display. The clip
// expands with magnification, without stretching the art or resetting its clock.
@interface DKSceneStrip : CALayer
@property (nonatomic, strong) CAReplicatorLayer *tiles;
- (void)fit:(CGRect)frame;
@end

@implementation DKSceneStrip
- (void)fit:(CGRect)frame {
    self.frame = frame;
    CGFloat period = _tiles.bounds.size.width;
    if (self.mask) self.mask.frame = self.bounds;
    _tiles.instanceCount = (NSInteger)ceil(frame.size.width / period) + 1;
    _tiles.transform = CATransform3DMakeScale(1, frame.size.height / _tiles.bounds.size.height, 1);
}
@end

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
    BOOL _built;
    BOOL _reduced;
    CALayer *_interior;
    DKSceneStrip *_terrain;
    DKSceneStrip *_ground;
    DKSceneStrip *_sky;
    DKSceneStrip *_landscape;
    DKSceneStrip *_foreground;
    CALayer *_prop;
    CALayer *_train;
    NSUInteger _generation;
    CGFloat _scale;
    NSMutableArray<CALayer *> *_glows;
    NSMutableArray<CALayer *> *_plants;
    // Snow and Dusk props pinned to a fraction of the Dock width (key dkFrac).
    NSMutableArray<CALayer *> *_decor;
    CAGradientLayer *_base;
    CALayer *_causticA;
    CALayer *_causticB;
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
        case DKDockFinishMinecraft: return [NSColor colorWithSRGBRed:0.52 green:1 blue:0.49 alpha:1];
        case DKDockFinishSnow:  return [NSColor colorWithSRGBRed:0.86 green:0.95 blue:1.0 alpha:1];
        case DKDockFinishTide:  return [NSColor colorWithSRGBRed:0.78 green:0.98 blue:1.0 alpha:1];
        case DKDockFinishBloom: return [NSColor colorWithSRGBRed:0.34 green:0.46 blue:0.30 alpha:1];
        case DKDockFinishDusk:  return [NSColor colorWithSRGBRed:1.0 green:0.76 blue:0.42 alpha:1];
        default:                return NSColor.whiteColor;
    }
}

+ (BOOL)finishIsDark:(DKDockFinish)finish {
    return finish == DKDockFinishMinecraft || finish == DKDockFinishSnow || finish == DKDockFinishTide || finish == DKDockFinishDusk;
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
        _interior = DKSceneLayer();
        [_bodyLayer addSublayer:_interior];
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
    [_interior addSublayer:_base];

    switch (_finish) {
        case DKDockFinishMinecraft:
            _base.colors = @[(__bridge id)DKSceneRGBA(0.42, 0.63, 0.18, 1),
                             (__bridge id)DKSceneRGBA(0.38, 0.24, 0.20, 1),
                             (__bridge id)DKSceneRGBA(0.13, 0.11, 0.18, 1)];
            _terrain = [self strip:@"Strata" in:_interior width:384 height:54 pixels:YES drift:0];
            break;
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
            [_interior addSublayer:rime];
            [_glows addObject:rime];
            _surfaceGlow = [self gradient];
            _surfaceGlow.startPoint = CGPointMake(0.5, 1.0);
            _surfaceGlow.endPoint = CGPointMake(0.5, 0.0);
            _surfaceGlow.colors = @[(__bridge id)DKSceneRGBA(0.85, 0.93, 1.0, 0.20), (__bridge id)DKSceneRGBA(0.85, 0.93, 1.0, 0.0)];
            [_interior addSublayer:_surfaceGlow];
            break;
        }
        case DKDockFinishTide: {
            _base.colors = @[(__bridge id)DKSceneRGBA(0.035, 0.625, 0.692, 0.95),
                             (__bridge id)DKSceneRGBA(0.018, 0.272, 0.425, 0.96),
                             (__bridge id)DKSceneRGBA(0.024, 0.083, 0.215, 0.97)];
            _base.locations = @[@0.0, @0.5, @1.0];
            NSImage *caustics = [DKDockThemeScene textureNamed:@"caustics"];
            CGColorRef pattern = caustics ? [NSColor colorWithPatternImage:caustics].CGColor : NULL;
            _causticA = DKSceneLayer();
            _causticA.backgroundColor = pattern;
            _causticA.opacity = 0.20f;
            [_interior addSublayer:_causticA];
            _causticB = DKSceneLayer();
            _causticB.backgroundColor = pattern;
            _causticB.opacity = 0.11f;
            _causticB.transform = CATransform3DMakeScale(1.6, 1.6, 1);
            [_interior addSublayer:_causticB];
            for (int i = 0; i < 4; ++i) {
                CAGradientLayer *ray = [self gradient];
                ray.startPoint = CGPointMake(0.5, 1.0);
                ray.endPoint = CGPointMake(0.5, 0.0);
                ray.colors = @[(__bridge id)DKSceneRGBA(0.75, 1.0, 0.95, 0.16), (__bridge id)DKSceneRGBA(0.75, 1.0, 0.95, 0.0)];
                ray.anchorPoint = CGPointMake(0.5, 1.0);
                [_interior addSublayer:ray];
                [_rays addObject:ray];
            }
            _surfaceGlow = [self gradient];
            _surfaceGlow.startPoint = CGPointMake(0.5, 1.0);
            _surfaceGlow.endPoint = CGPointMake(0.5, 0.0);
            _surfaceGlow.colors = @[(__bridge id)DKSceneRGBA(0.55, 0.95, 0.92, 0.38), (__bridge id)DKSceneRGBA(0.55, 0.95, 0.92, 0.0)];
            [_interior addSublayer:_surfaceGlow];
            break;
        }
        case DKDockFinishBloom: {
            _base.colors = @[(__bridge id)DKSceneRGBA(1.000, 0.910, 0.758, 1.0),
                             (__bridge id)DKSceneRGBA(1.000, 0.943, 0.842, 1.0),
                             (__bridge id)DKSceneRGBA(0.992, 0.805, 0.710, 1.0)];
            _base.locations = @[@0.0, @0.6, @1.0];
            NSImage *linen = [DKDockThemeScene textureNamed:@"linen"];
            CALayer *grain = DKSceneLayer();
            grain.backgroundColor = linen ? [NSColor colorWithPatternImage:linen].CGColor : NULL;
            [_interior addSublayer:grain];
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
            [_interior addSublayer:_pixelSky];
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
    if (paused) {
        if (_hoverActive) [self pointerMovedTo:CGPointZero active:NO];
        _generation++; // Discard pending splashes or fireworks from this visit.
    }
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
    _built = NO;
    _generation++;
    _lastSpawn = _lastFeature = 0;
    _train = nil;
    [_ground removeFromSuperlayer];
    [_sky removeFromSuperlayer];
    [_landscape removeFromSuperlayer];
    [_foreground removeFromSuperlayer];
    [_prop removeFromSuperlayer];
    _ground = _sky = _landscape = _foreground = nil;
    _prop = nil;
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

#pragma mark - Painted scenery

- (DKSceneStrip *)strip:(NSString *)name in:(CALayer *)host width:(CGFloat)w height:(CGFloat)h
                 pixels:(BOOL)pixels drift:(CGFloat)drift {
    DKSceneStrip *clip = [DKSceneStrip layer];
    DKSceneQuiet(clip);
    clip.name = name;
    clip.masksToBounds = YES;
    CAReplicatorLayer *tiles = [CAReplicatorLayer layer];
    DKSceneQuiet(tiles);
    tiles.bounds = CGRectMake(0, 0, w, h);
    tiles.anchorPoint = CGPointZero;
    tiles.instanceTransform = CATransform3DMakeTranslation(w, 0, 0);
    CALayer *painting = DKScenePainting(name, CGSizeMake(w, h), pixels);
    painting.anchorPoint = CGPointZero;
    [tiles addSublayer:painting];
    clip.tiles = tiles;
    [clip addSublayer:tiles];
    if (host == _edgeLayer && !pixels) {
        // Feather the ends into the floor's rounded shoulders. Each strip
        // has its own mask so the icons and airborne particles stay crisp.
        CAGradientLayer *ends = [self gradient];
        ends.startPoint = CGPointMake(0, 0.5);
        ends.endPoint = CGPointMake(1, 0.5);
        id opaque = (__bridge id)NSColor.blackColor.CGColor;
        id clear = (__bridge id)NSColor.clearColor.CGColor;
        ends.colors = @[clear, opaque, opaque, clear];
        ends.locations = @[@0, @0.039, @0.961, @1];
        clip.mask = ends;
    }
    [host addSublayer:clip];
    if (drift && !_reduced) {
        // A full period per revolution, so the last frame joins the first.
        [painting addAnimation:[self loop:@"transform.translation.x" from:@(drift < 0 ? 0 : -w)
                                       to:@(drift < 0 ? -w : 0) duration:fabs(drift) reverses:NO phase:0.27] forKey:@"current"];
    }
    return clip;
}

- (CAGradientLayer *)light:(CGColorRef)color size:(CGSize)size {
    CAGradientLayer *light = [self gradient];
    light.type = kCAGradientLayerRadial;
    light.startPoint = CGPointMake(0.5, 0.5);
    light.endPoint = CGPointMake(1, 1);
    light.colors = @[(__bridge id)color, CFBridgingRelease(CGColorCreateCopyWithAlpha(color, 0))];
    light.bounds = (CGRect){CGPointZero, size};
    return light;
}

- (void)buildSceneryForWidth:(CGFloat)w height:(CGFloat)h {
    // The floor and its edge have separate masks. In particular, no landscape
    // should obscure a widget pill or appear outside a rounded floor corner.
    switch (_finish) {
        case DKDockFinishBloom:
            _landscape = [self strip:@"Garden" in:_edgeLayer width:430 height:32 pixels:NO drift:0];
            _ground = [self strip:@"Garden" in:_interior width:430 height:32 pixels:NO drift:0];
            _ground.opacity = 0.16;
            break;
        case DKDockFinishTide: {
            _landscape = [self strip:@"Swell" in:_edgeLayer width:264 height:24 pixels:NO drift:12];
            _prop = DKScenePainting(@"Sail", CGSizeMake(37, 34), NO);
            [_edgeLayer addSublayer:_prop];
            if (!_reduced) {
                [_prop addAnimation:[self loop:@"transform.rotation.z" from:@(-0.14) to:@0.13 duration:1.7 reverses:YES phase:0.4] forKey:@"heel"];
                [_prop addAnimation:[self loop:@"transform.translation.y" from:@(-2.5) to:@2.5 duration:1.65 reverses:YES phase:0.1] forKey:@"bob"];
                [_prop addAnimation:[self loop:@"transform.translation.x" from:@(-24) to:@24 duration:13 reverses:YES phase:0.6] forKey:@"sail"];
            }
            _foreground = [self strip:@"Surf" in:_edgeLayer width:198 height:18 pixels:NO drift:-8.8];
            break;
        }
        case DKDockFinishSnow: {
            _ground = [self strip:@"Aurora" in:_interior width:500 height:72 pixels:NO drift:-34];
            _sky = [self strip:@"Aurora" in:_edgeLayer width:500 height:72 pixels:NO drift:42];
            _sky.opacity = 0.76;
            _landscape = [self strip:@"Alps" in:_edgeLayer width:452 height:48 pixels:NO drift:0];
            _prop = DKScenePainting(@"Chalet", CGSizeMake(38, 28), NO);
            [_edgeLayer addSublayer:_prop];
            CAGradientLayer *fire = [self light:DKSceneRGBA(1, 0.66, 0.16, 0.72) size:CGSizeMake(46, 26)];
            fire.position = CGPointMake(18, 7);
            [_prop addSublayer:fire];
            if (!_reduced) {
                [fire addAnimation:[self loop:@"opacity" from:@0.45 to:@1 duration:1.9 reverses:YES phase:0] forKey:@"hearth"];
                [self chimneyIn:_prop at:CGPointMake(27, 23) pixels:NO];
            }
            break;
        }
        case DKDockFinishDusk: {
            _ground = [self strip:@"Rain" in:_interior width:468 height:60 pixels:YES drift:0];
            if (!_reduced) {
                [_ground.tiles addAnimation:[self loop:@"opacity" from:@0.56 to:@1 duration:2.7 reverses:YES phase:0] forKey:@"reflections"];
            }
            _prop = DKScenePainting(@"Sun", CGSizeMake(55.5, 55.5), YES);
            _prop.shadowOpacity = 0.8;
            _prop.shadowColor = DKSceneRGBA(1, 0.24, 0.49, 1);
            _prop.shadowRadius = 10;
            _prop.shadowOffset = CGSizeZero;
            [_edgeLayer addSublayer:_prop];
            break;
        }
        case DKDockFinishMinecraft: {
            _landscape = [self strip:@"Grove" in:_edgeLayer width:672 height:64.5 pixels:YES drift:0];
            if (_reduced) break;
            [self chimneyIn:_landscape.tiles at:CGPointMake(143, 45) pixels:YES];
            const CGPoint torches[] = {{93, 13.5}, {163.5, 21}, {276, 13.5}, {420, 13.5}, {576, 13.5}};
            for (size_t i = 0; i < sizeof(torches) / sizeof(torches[0]); i++) {
                CAGradientLayer *flame = [self light:DKSceneRGBA(1, 0.68, 0.06, 0.88) size:CGSizeMake(32, 33)];
                flame.position = torches[i];
                [flame addAnimation:[self loop:@"opacity" from:@0.45 to:@1 duration:0.22 + 0.05 * i reverses:YES phase:i * 0.3] forKey:@"torch"];
                [_landscape.tiles addSublayer:flame];
            }
            _prop = DKScenePainting(@"Honey", CGSizeMake(17.5, 11.25), YES);
            CALayer *wing = DKSceneLayer();
            wing.anchorPoint = CGPointMake(1, 0);
            wing.bounds = CGRectMake(0, 0, 7, 7);
            wing.position = CGPointMake(8, 9);
            wing.backgroundColor = DKSceneRGBA(0.86, 1, 1, 0.86);
            [wing addAnimation:[self loop:@"transform.scale.y" from:@0.12 to:@1 duration:0.067 reverses:YES phase:0] forKey:@"wings"];
            [_prop addSublayer:wing];
            [_prop addAnimation:[self loop:@"transform.translation.y" from:@(-4) to:@5 duration:0.83 reverses:YES phase:0] forKey:@"bob"];
            [_edgeLayer addSublayer:_prop];
            break;
        }
        default: break;
    }
    [self layoutSceneryForWidth:w height:h];
}

- (void)chimneyIn:(CALayer *)host at:(CGPoint)base pixels:(BOOL)pixels {
    for (int i = 0; i < 3; i++) {
        CALayer *puff = DKSceneLayer();
        puff.backgroundColor = DKSceneRGBA(1, 0.97, 0.94, 0.65);
        puff.bounds = CGRectMake(0, 0, 4, 4);
        puff.cornerRadius = pixels ? 0 : 2;
        puff.position = base;
        CGFloat phase = i / 3.0;
        [puff addAnimation:[self loop:@"position" from:[NSValue valueWithPoint:base]
                                   to:[NSValue valueWithPoint:CGPointMake(base.x + 8, base.y + 19)]
                             duration:2.8 reverses:NO phase:phase] forKey:@"rise"];
        [puff addAnimation:[self loop:@"opacity" from:@0.8 to:@0 duration:2.8 reverses:NO phase:phase] forKey:@"dissolve"];
        [puff addAnimation:[self loop:@"transform.scale" from:@0.5 to:@2.1 duration:2.8 reverses:NO phase:phase] forKey:@"expand"];
        [host addSublayer:puff];
    }
}

- (void)layoutSceneryForWidth:(CGFloat)w height:(CGFloat)h {
    CGFloat inset = _finish == DKDockFinishMinecraft ? 4 : DKSceneEdgeInset(w, h);
    CGFloat span = MAX(1, w - inset * 2);
    CGFloat lift = _finish == DKDockFinishTide ? 3 : 1;
    CGFloat paintedWidth = span;
    if (_finish == DKDockFinishMinecraft) {
        // Never slice the cabin or a tree down the middle at the right edge.
        // These clearings are in texels of the repeating 448-wide panorama.
        static const int gaps[] = {0, 12, 36, 58, 64, 105, 122, 135, 160, 178, 196, 209, 234,
                                   260, 274, 290, 307, 318, 363, 379, 398, 425, 448};
        CGFloat period = _landscape.tiles.bounds.size.width;
        CGFloat origin = floor(span / period) * period;
        CGFloat unit = period / 448;
        for (size_t i = 0; i < sizeof(gaps) / sizeof(gaps[0]); i++) {
            CGFloat cutoff = origin + gaps[i] * unit;
            if (cutoff > span) break;
            paintedWidth = cutoff;
        }
    }
    [_landscape fit:CGRectMake(inset, h - lift, paintedWidth, _landscape.tiles.bounds.size.height)];
    [_foreground fit:CGRectMake(inset, h - lift, span, 18)];
    [_sky fit:CGRectMake(inset, h, span, 74)];
    [_ground fit:CGRectMake(0, 0, w, _finish == DKDockFinishBloom ? MIN(24, h * 0.35) : h)];
    switch (_finish) {
        case DKDockFinishTide: _prop.position = CGPointMake(round(w * 0.31), h + 19); break;
        case DKDockFinishSnow: _prop.position = CGPointMake(round(w * 0.68), h + 14); break;
        case DKDockFinishDusk: _prop.position = CGPointMake(round(w * 0.26), h + 35); break;
        case DKDockFinishMinecraft:
            if (!_hoverActive) _prop.position = CGPointMake(round(w * 0.41), h + 40);
            break;
        default: break;
    }
}

- (void)buildLiveSceneForSize:(CGSize)size {
    _built = YES;
    BOOL motion = !_reduced;
    CGFloat w = size.width, h = size.height;
    [self buildSceneryForWidth:w height:h];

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
                                            to:[NSValue valueWithSize:NSMakeSize(-128, 128)] duration:26 reverses:YES phase:0] forKey:@"flow"];
            CATransform3D s = CATransform3DMakeScale(1.6, 1.6, 1);
            CABasicAnimation *flowB = [self loop:@"transform" from:[NSValue valueWithCATransform3D:CATransform3DTranslate(s, 0, 0, 0)]
                                              to:[NSValue valueWithCATransform3D:CATransform3DTranslate(s, 128, -128, 0)]
                                        duration:41 reverses:YES phase:0];
            [_causticB addAnimation:flowB forKey:@"flow"];
            for (NSUInteger i = 0; i < _rays.count; ++i) {
                [_rays[i] addAnimation:[self loop:@"opacity" from:@0.25 to:@1.0 duration:4.0 + i * 1.3 reverses:YES phase:0.37 * i] forKey:@"breathe"];
                [_rays[i] addAnimation:[self loop:@"transform.rotation.z" from:@(-0.42) to:@(-0.30) duration:9.0 + i * 2.1 reverses:YES phase:0.21 * i] forKey:@"sway"];
            }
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
            [_interior addSublayer:_bodyEmitter];
            break;
        }
        case DKDockFinishBloom: {
            [self layoutMeadowForWidth:w height:h];
            if (!motion) break;
            _edgeEmitter = [self emitter];
            _edgeEmitter.emitterShape = kCAEmitterLayerLine;
            CAEmitterCell *petal = [self cellWithSprite:@"petal"];
            petal.birthRate = MAX(0.24, w / 1250.0);
            petal.lifetime = 9.0;
            petal.velocity = 12;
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

    // A commuter train crosses the foreground. Clip the approach and exit
    // instead of animating over the desktop outside the skyline.
    if (motion) {
        _train = DKScenePainting(@"Express", CGSizeMake(85 * U, 10 * U), YES);
        _train.anchorPoint = CGPointMake(0, 0);
        _train.position = CGPointMake(-85 * U, 0);
        [_cityClip addSublayer:_train];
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
        if (_train && ![_train animationForKey:@"commute"]) {
            CGFloat start = -_train.bounds.size.width;
            CAKeyframeAnimation *ride = [CAKeyframeAnimation animationWithKeyPath:@"position.x"];
            ride.values = @[@(start), @(w + 160), @(w + 160)];
            ride.keyTimes = @[@0, @0.54, @1];
            ride.duration = 13;
            ride.timeOffset = 3;
            ride.repeatCount = HUGE_VALF;
            [_train addAnimation:ride forKey:@"commute"];
        }
    }
    if (_catTrack && _trackWidth > 0) {
        CGFloat sx = w / _trackWidth;
        _cat.position = CGPointMake(_cat.position.x, h - 0.5);
        _catTrack.transform = CATransform3DMakeScale(sx, 1, 1);
        _cat.transform = CATransform3DMakeScale(1.0 / MAX(0.01, sx), 1, 1);
    }
}

// Keep a reserve of blossoms and reveal them as the floor expands. The old
// every-10pt rebuild replaced hundreds of layers during a single magnification.
- (void)layoutMeadowForWidth:(CGFloat)w height:(CGFloat)h {
    CGFloat inset = DKSceneEdgeInset(w, h);
    CGFloat span = w - 2 * inset;
    NSInteger count = MAX(1, (NSInteger)ceil(span / 31));
    while (_plants.count < (NSUInteger)count) {
        NSUInteger i = _plants.count;
        uint32_t seed = 0x4AC28u + (uint32_t)i * 40503u;
        CGFloat size = 21 + round(11 * DKSceneRand(&seed));
        CALayer *holder = DKSceneLayer();
        holder.anchorPoint = CGPointMake(0.5, 0);
        holder.bounds = CGRectMake(0, 0, size, size);
        CALayer *flower = DKScenePainting(@"Blossoms", holder.bounds.size, NO);
        flower.contentsRect = CGRectMake(((i * 5 + i / 4) % 6) / 6.0, 0, 1.0 / 6, 1);
        flower.anchorPoint = CGPointMake(0.5, 0);
        flower.position = CGPointMake(size * 0.5, 0);
        if (!_reduced) {
            [flower addAnimation:[self loop:@"transform.rotation.z" from:@(-0.16) to:@0.17
                                      duration:1.6 + DKSceneRand(&seed) reverses:YES phase:fmod(i * 0.27, 2)] forKey:@"sway"];
        }
        [holder addSublayer:flower];
        [_edgeLayer addSublayer:holder];
        [_plants addObject:holder];
    }
    for (NSInteger i = 0; i < (NSInteger)_plants.count; i++) {
        CALayer *holder = _plants[i];
        CGFloat x = 15 + i * 31;
        holder.hidden = x > span - 5;
        holder.position = CGPointMake(inset + x, h - 1);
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
    // A restarted spring loses velocity on every mouse event. Ease toward
    // a moving target and let the spring take over only on release.
    CABasicAnimation *motion;
    if (CATransform3DIsIdentity(target)) {
        CASpringAnimation *spring = [CASpringAnimation animationWithKeyPath:@"transform"];
        spring.damping = 14;
        spring.stiffness = 360;
        spring.mass = 0.7;
        spring.duration = spring.settlingDuration;
        motion = spring;
    } else {
        motion = [CABasicAnimation animationWithKeyPath:@"transform"];
        motion.duration = 0.1;
        motion.timingFunction = [CAMediaTimingFunction functionWithControlPoints:0.16 :0.85 :0.28 :1];
    }
    motion.fromValue = [NSValue valueWithCATransform3D:from];
    motion.toValue = [NSValue valueWithCATransform3D:target];
    [layer addAnimation:motion forKey:@"hover"];
    layer.transform = target;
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

// Follow the contact with light reflected inside the floor, behind the icons.
// Reuse one halo and retarget it from presentation state on quick reversals.
- (void)illuminateAt:(CGFloat)x height:(CGFloat)h entered:(BOOL)entered left:(BOOL)left {
    if (!_hoverGlow) {
        CGColorRef tint;
        switch (_finish) {
            case DKDockFinishBloom: tint = DKSceneRGBA(1, 0.56, 0.28, 0.66); break;
            case DKDockFinishSnow: tint = DKSceneRGBA(0.38, 1, 0.87, 0.72); break;
            case DKDockFinishDusk: tint = DKSceneRGBA(1, 0.23, 0.55, 0.8); break;
            case DKDockFinishMinecraft: tint = DKSceneRGBA(0.1, 1, 0.89, 0.8); break;
            default: tint = DKSceneRGBA(0.34, 1, 0.91, 0.68); break;
        }
        _hoverGlow = [self light:tint size:CGSizeMake(178, h * 2.3)];
        _hoverGlow.opacity = 0;
        [_interior addSublayer:_hoverGlow];
    }
    if (left) {
        [self fade:_hoverGlow to:0 duration:0.36];
    } else {
        CGPoint target = CGPointMake(x, h * 0.65);
        if (entered) {
            _hoverGlow.position = target;
            [self fade:_hoverGlow to:1 duration:0.16];
        } else {
            [self glide:_hoverGlow to:target duration:0.11];
        }
    }
}

- (void)liftAt:(CGPoint)position layer:(CALayer *)layer drift:(CGFloat)drift
        height:(CGFloat)rise spin:(CGFloat)turn duration:(CFTimeInterval)d {
    layer.position = position;
    layer.opacity = 0;
    [_edgeLayer addSublayer:layer];
    CAKeyframeAnimation *floatUp = [CAKeyframeAnimation animationWithKeyPath:@"position.y"];
    floatUp.additive = YES;
    floatUp.values = @[@0, @(rise * 0.83), @(rise), @(rise * 0.93)];
    floatUp.keyTimes = @[@0, @0.30, @0.61, @1];
    floatUp.calculationMode = kCAAnimationCubic;
    CABasicAnimation *carry = [CABasicAnimation animationWithKeyPath:@"position.x"];
    carry.additive = YES;
    carry.fromValue = @0;
    carry.toValue = @(drift);
    CAKeyframeAnimation *fade = [CAKeyframeAnimation animationWithKeyPath:@"opacity"];
    fade.values = @[@0, @1, @1, @0];
    fade.keyTimes = @[@0, @0.13, @0.61, @1];
    CAKeyframeAnimation *grow = [CAKeyframeAnimation animationWithKeyPath:@"transform.scale"];
    grow.values = @[@0.52, @1.08, @1, @0.74];
    grow.keyTimes = @[@0, @0.24, @0.55, @1];
    CABasicAnimation *rotation = [CABasicAnimation animationWithKeyPath:@"transform.rotation.z"];
    rotation.fromValue = @(-turn * 0.25);
    rotation.toValue = @(turn);
    CAAnimationGroup *group = [CAAnimationGroup animation];
    group.animations = @[floatUp, carry, fade, grow, rotation];
    group.duration = d;
    [layer addAnimation:group forKey:@"lift"];
    [self track:layer for:d + 0.05];
}

- (void)voxelHoverAt:(CGFloat)x width:(CGFloat)w height:(CGFloat)h entered:(BOOL)entered left:(BOOL)left now:(CFTimeInterval)now {
    if (left) {
        [self glide:_prop to:CGPointMake(round(w * 0.41), h + 40) duration:0.72];
        return;
    }
    CGFloat dir = x < _hoverX ? -1 : 1;
    if (entered || now - _lastFeature > 0.04) {
        _lastFeature = now;
        _prop.transform = CATransform3DMakeScale(dir, 1, 1);
        [self glide:_prop to:CGPointMake(MAX(10, MIN(w - 10, x - dir * 17)), h + 58) duration:0.29];
    }
    if (!entered && (fabs(x - _lastSpawnX) < 32 || now - _lastSpawn < 0.095)) return;
    _lastSpawn = now;
    _lastSpawnX = x;
    CGFloat anchor = MAX(14, MIN(w - 14, round(x / 12) * 12));
    CALayer *block = DKScenePainting(@"CrystalBlock", CGSizeMake(19, 20), YES);
    [self liftAt:CGPointMake(anchor, h + 10) layer:block drift:-dir * 9 height:44 spin:0 duration:0.86];
    CAEmitterCell *chips = [self cellWithSprite:@"pxdot"];
    chips.birthRate = 145;
    chips.lifetime = 0.64;
    chips.velocity = 49;
    chips.velocityRange = 18;
    chips.emissionLongitude = M_PI_2;
    chips.emissionRange = 1.24;
    chips.xAcceleration = -dir * 30;
    chips.yAcceleration = -147;
    chips.scale = 2.3;
    chips.scaleRange = 0.7;
    chips.alphaSpeed = -1.25;
    chips.color = DKSceneRGBA(0.42, 1, 0.85, 1);
    chips.redRange = 0.55;
    chips.blueRange = 0.44;
    [self burstIn:_edgeLayer at:CGPointMake(anchor, h + 12) cell:chips emit:0.055];
}

- (void)pointerMovedTo:(CGPoint)point active:(BOOL)active {
    if (!_decorated || !_built || _paused || _reduced) active = NO;
    if (!active && !_hoverActive) return;
    BOOL entered = active && !_hoverActive;
    BOOL left = !active && _hoverActive;
    _hoverActive = active;
    CGFloat w = _lastSize.width, h = _lastSize.height;
    if (w < 4 || h < 4) return;
    CGFloat x = MAX(0, MIN(w, [_edgeLayer convertPoint:point fromLayer:self].x));
    if (!entered && !left && fabs(x - _hoverX) < 0.5) return;
    CFTimeInterval now = CACurrentMediaTime();
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [self illuminateAt:x height:h entered:entered left:left];
    switch (_finish) {
        case DKDockFinishMinecraft: [self voxelHoverAt:x width:w height:h entered:entered left:left now:now]; break;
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
    CALayer *b = DKScenePainting(@"Monarch", CGSizeMake(43, 23), NO);
    CABasicAnimation *flap = [self loop:@"transform.scale.x" from:@1.0 to:@0.38 duration:0.14 reverses:YES phase:0];
    [b addAnimation:flap forKey:@"flap"];
    CABasicAnimation *bob = [self loop:@"transform.translation.y" from:@(-1.5) to:@(1.5) duration:0.42 reverses:YES phase:0];
    [b addAnimation:bob forKey:@"bob"];
    b.opacity = 0.0f;
    return b;
}

- (void)bloomHoverAt:(CGFloat)x width:(CGFloat)w height:(CGFloat)h entered:(BOOL)entered left:(BOOL)left now:(CFTimeInterval)now {
    (void)w;
    const CGFloat R = 64.0;
    for (CALayer *holder in _plants) {
        if (holder.hidden) continue;
        CGFloat dx = holder.position.x - x;
        CGFloat d = fabs(dx);
        CATransform3D target = CATransform3DIdentity;
        if (!left && d < R) {
            CGFloat f = 1.0 - d / R;
            f = f * f * (3.0 - 2.0 * f);
            CGFloat angle = -tanh(dx / 13.0) * 0.66 * f;
            target = CATransform3DMakeRotation(angle, 0, 0, 1);
            target = CATransform3DScale(target, 1.0 + 0.44 * f, 1.0 + 0.70 * f, 1);
        }
        [self spring:holder to:target];
    }
    if (!_butterfly && !left) {
        _butterfly = [self makeButterfly];
        _butterfly.position = CGPointMake(x - 38, h + 47);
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
    if (entered || (now - _lastFeature > 0.09 && fabs(x - _lastSpawnX) > 27)) {
        _lastFeature = now;
        _lastSpawnX = x;
        CAEmitterCell *dust = [self cellWithSprite:@"spark"];
        dust.birthRate = 58;
        dust.lifetime = 0.88;
        dust.velocity = 29;
        dust.emissionLongitude = M_PI_2;
        dust.emissionRange = 1.1;
        dust.scale = 0.23;
        dust.spin = 2;
        dust.color = DKSceneRGBA(1, 0.86, 0.29, 1);
        dust.alphaSpeed = -1.15;
        [self burstIn:_edgeLayer at:CGPointMake(x, h + 16) cell:dust emit:0.06];
    }
    if (entered || now - _lastSpawn > 0.055) {
        _lastSpawn = now;
        CGFloat side = sin(now * 1.7) * 16.0;
        [self glide:_butterfly to:CGPointMake(x + side, h + 46 + 6 * sin(now * 2.3)) duration:0.24];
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
    CGFloat dir = x < _hoverX ? -1 : 1;
    CALayer *fish = DKSceneLayer();
    CALayer *fins = DKScenePainting(@"ReefFish", CGSizeMake(20, 10), NO);
    fins.transform = CATransform3DMakeScale(1, dir, 1);
    [fish addSublayer:fins];
    CGPoint start = CGPointMake(x - 32 * dir, h + 5), end = CGPointMake(x + 32 * dir, h + 5);
    fish.position = end;
    fish.opacity = 0.0f;
    CGMutablePathRef arc = CGPathCreateMutable();
    CGPathMoveToPoint(arc, NULL, start.x, start.y);
    CGPathAddQuadCurveToPoint(arc, NULL, x, h + 68, end.x, end.y);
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
    NSUInteger generation = _generation;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.88 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        typeof(self) strongSelf = weakSelf;
        if (!strongSelf || generation != strongSelf->_generation || strongSelf->_paused) return;
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        [strongSelf burstIn:strongSelf->_edgeLayer at:end cell:drop emit:0.07];
        [strongSelf rippleAt:end width:34];
        [CATransaction commit];
    });
}

- (void)tideHoverAt:(CGFloat)x width:(CGFloat)w height:(CGFloat)h entered:(BOOL)entered left:(BOOL)left now:(CFTimeInterval)now {
    if (!_hoverBubbles) {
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
        [_interior addSublayer:_hoverBubbles];
    }
    _hoverBubbles.frame = _interior.bounds;
    if (left) {
        _hoverBubbles.birthRate = 0;
        return;
    }
    if (entered) {
        _hoverBubbles.beginTime = [_bodyLayer convertTime:CACurrentMediaTime() fromLayer:nil];
        _hoverBubbles.birthRate = 1;
        if (now - _lastFeature > 0.9) {
            [self leapFishAt:MAX(34, MIN(w - 34, x)) height:h];
            _lastFeature = now;
        }
    }
    _hoverBubbles.emitterPosition = CGPointMake(x, 0);
    _hoverBubbles.emitterSize = CGSizeMake(26, 1);
    if (entered || (now - _lastSpawn > 0.07 && fabs(x - _lastSpawnX) > 22) || now - _lastSpawn > 0.45) {
        _lastSpawn = now;
        _lastSpawnX = x;
        [self rippleAt:CGPointMake(x, h + 4.0) width:44];
        if (entered) [self rippleAt:CGPointMake(x, h + 4.0) width:24];
        // A spray fan leans into the wake and falls back under gravity.
        CAEmitterCell *spray = [self cellWithSprite:@"bubble"];
        spray.birthRate = 110;
        spray.lifetime = 0.57;
        spray.velocity = 69;
        spray.velocityRange = 16;
        spray.emissionLongitude = M_PI_2 + (x < _hoverX ? -0.36 : 0.36);
        spray.emissionRange = 0.53;
        spray.yAcceleration = -204;
        spray.scale = 0.12;
        spray.scaleRange = 0.06;
        spray.alphaSpeed = -1.42;
        spray.color = DKSceneRGBA(0.76, 1, 1, 1);
        [self burstIn:_edgeLayer at:CGPointMake(x, h + 9) cell:spray emit:0.05];
    }
    if (now - _lastFeature > 3.6) {
        _lastFeature = now;
        [self leapFishAt:MAX(34, MIN(w - 34, x)) height:h];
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
    if (entered || (fabs(x - _lastSpawnX) > 18 && now - _lastSpawn > 0.065) || now - _lastSpawn > 0.42) {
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
        _lastSpawn = now;
        _lastSpawnX = x;
        [self burstIn:_edgeLayer at:CGPointMake(x, h + DKSnowDepth(x, w, inset) + 0.5) cell:powder emit:0.06];
    }
    if (entered || now - _lastFeature > 0.23) {
        _lastFeature = now;
        CALayer *ice = DKSceneLayer();
        ice.contents = (__bridge id)[DKDockThemeScene spriteNamed:@"flake"];
        ice.bounds = CGRectMake(0, 0, 17, 17);
        [self liftAt:CGPointMake(x, h + 6) layer:ice drift:x < _hoverX ? 16 : -16 height:37 spin:1.4 duration:1.05];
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
    NSUInteger generation = _generation;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.52 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        typeof(self) strongSelf = weakSelf;
        if (!strongSelf || generation != strongSelf->_generation || strongSelf->_paused) return;
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        [strongSelf burstIn:strongSelf->_edgeLayer at:CGPointMake(apexX, apexY) cell:spark emit:0.08];
        [CATransaction commit];
    });
}

- (void)cityHoverAt:(CGFloat)x width:(CGFloat)w height:(CGFloat)h entered:(BOOL)entered left:(BOOL)left now:(CFTimeInterval)now {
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
    if (entered || (now - _lastSpawn > 0.09 && fabs(x - _lastSpawnX) > 36)) {
        _lastSpawn = now;
        _lastSpawnX = x;
        CALayer *star = [self pixelLayer];
        star.contents = (__bridge id)[DKDockThemeScene spriteNamed:@"pxstar"];
        star.bounds = CGRectMake(0, 0, 6, 6);
        CGFloat dir = x < _hoverX ? -1 : 1;
        for (NSInteger i = 0; i < 4; i++) {
            CALayer *tail = [self pixelLayer];
            tail.backgroundColor = i % 2 ? DKSceneRGBA(1, 0.4, 0.77, 1) : DKSceneRGBA(0.37, 0.88, 1, 1);
            tail.opacity = 0.9 - 0.19 * i;
            tail.bounds = CGRectMake(0, 0, 4, 1.5);
            tail.position = CGPointMake(3 - dir * (5 + 5 * i), 2 - 1.5 * i);
            [star addSublayer:tail];
        }
        [self liftAt:CGPointMake(x, h + 32) layer:star drift:dir * 68 height:19 spin:0 duration:0.61];
    }
    if ((entered && now - _lastFeature > 0.9) || now - _lastFeature > 2.7) {
        _lastFeature = now;
        [self launchFireworkAt:MAX(42, MIN(w - 42, x)) height:h];
    }
}

#pragma mark - Geometry

- (void)layoutInBounds:(CGRect)bounds bodyHeight:(CGFloat)bodyHeight orientation:(DKOrientation)orientation scale:(CGFloat)scale {
    if (bounds.size.width < 4 || bounds.size.height < 4) return;
    self.frame = bounds;
    // All art uses a horizontal local coordinate system. Keep the floor mask
    // in the caller's space, including the volume HUD's raised bezel.
    BOOL side = orientation != DKOrientationBottom;
    CGSize size = side ? CGSizeMake(bounds.size.height, bounds.size.width) : bounds.size;
    CGFloat w = size.width, h = size.height;
    BOOL reduced = [self reduceMotion];
    BOOL rebuild = orientation != _lastOrientation || reduced != _reduced;
    CGRect body = CGRectMake(0, 0, bounds.size.width, MAX(bounds.size.height, bodyHeight));
    if (!rebuild && CGSizeEqualToSize(size, _lastSize) && CGRectEqualToRect(body, _bodyLayer.bounds) && _scale == scale) return;
    if (rebuild) [self removeLiveScene];
    _lastOrientation = orientation;
    _scale = MAX(1, scale);
    _reduced = reduced;
    _bodyLayer.frame = body;
    _interior.bounds = CGRectMake(0, 0, w, side ? h : body.size.height);
    _interior.position = CGPointMake(CGRectGetMidX(body), CGRectGetMidY(body));
    _edgeLayer.bounds = CGRectMake(0, 0, w, h);
    _edgeLayer.position = CGPointMake(bounds.size.width * 0.5, bounds.size.height * 0.5);
    CGFloat angle = !side ? 0 : (orientation == DKOrientationLeft ? -M_PI_2 : M_PI_2);
    _edgeLayer.transform = _interior.transform = CATransform3DMakeRotation(angle, 0, 0, 1);
    _base.frame = _interior.bounds;
    if (_hoverGlow) _hoverGlow.bounds = CGRectMake(0, 0, 178, h * 2.3);
    for (CALayer *g in _glows) g.frame = _interior.bounds;
    [_terrain fit:CGRectMake(0, 0, w, h)];

    switch (_finish) {
        case DKDockFinishSnow:
            _surfaceGlow.frame = CGRectMake(0, h * 0.6, w, h * 0.4);
            break;
        case DKDockFinishDusk:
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
                _rays[i].transform = CATransform3DMakeRotation(-0.36, 0, 0, 1);
            }
            _surfaceGlow.frame = CGRectMake(0, h * 0.55, w, h * 0.45);
            break;
        }
        default:
            break;
    }

    if (_decorated) {
        if (!_built) {
            [self buildLiveSceneForSize:size];
        } else {
            [self layoutSceneryForWidth:w height:h];
            if (_finish == DKDockFinishBloom) [self layoutMeadowForWidth:w height:h];
            if (_finish == DKDockFinishSnow || _finish == DKDockFinishDusk) [self layoutDecorForWidth:w height:h];
        }
    }

    // Emitters follow the floor every frame (cheap property sets, no rebuild).
    if (_bodyEmitter && _finish == DKDockFinishTide) {
        _bodyEmitter.frame = _interior.bounds;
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
    _lastSize = size;
}

@end
