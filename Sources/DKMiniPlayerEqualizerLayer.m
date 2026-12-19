#import "DKMiniPlayerEqualizerLayer.h"
#import <AppKit/AppKit.h>
#import <math.h>

@interface DKMiniPlayerEqualizerLayer ()
@property (nonatomic, strong) NSArray<CALayer *> *bars;
@property (nonatomic, assign) double phase;
@property (nonatomic, assign) double energy;
@end

@implementation DKMiniPlayerEqualizerLayer

- (instancetype)init {
    self = [super init];
    if (self) {
        NSMutableArray<CALayer *> *arr = [NSMutableArray arrayWithCapacity:4];
        for (int i = 0; i < 4; ++i) {
            CALayer *bar = [CALayer layer];
            bar.backgroundColor = [NSColor colorWithWhite:1.0 alpha:0.86].CGColor;
            bar.cornerRadius = 1.25;
            [self addSublayer:bar];
            [arr addObject:bar];
        }
        _bars = arr;
    }
    return self;
}

- (BOOL)tickWithDeltaSeconds:(double)dt {
    double target = self.playing ? 1.0 : 0.0;
    self.energy += (target - self.energy) * fmin(1.0, dt * 8.0);
    if (self.energy < 0.005 && !self.playing) {
        self.energy = 0.0;
        return NO;
    }
    self.phase += dt * 7.5;
    CGFloat h = CGRectGetHeight(self.bounds);
    CGFloat w = 2.5;
    for (NSUInteger i = 0; i < self.bars.count; ++i) {
        double wave = 0.25 + 0.75 * (0.5 + 0.5 * sin(self.phase + (double)i * 1.35));
        CGFloat bh = MAX(3.0, h * (CGFloat)(0.20 + 0.80 * wave * self.energy));
        self.bars[i].frame = CGRectMake((CGFloat)i * 4.5, (h - bh) * 0.5, w, bh);
    }
    return YES;
}

@end
