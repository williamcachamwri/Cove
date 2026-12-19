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

