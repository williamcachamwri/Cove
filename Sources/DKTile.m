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

