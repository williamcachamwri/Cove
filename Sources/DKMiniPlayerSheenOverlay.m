#import "DKMiniPlayerSheenOverlay.h"
#import <AppKit/AppKit.h>

@implementation DKMiniPlayerSheenOverlay

- (instancetype)init {
    self = [super init];
    if (self) {
        self.startPoint = CGPointMake(0.5, 1.0);
        self.endPoint = CGPointMake(0.5, 0.0);
        self.locations = @[@0.0, @0.32, @0.60];
        [self configureForDarkAppearance:YES];
    }
    return self;
}

- (void)configureForDarkAppearance:(BOOL)dark {
    CGFloat topAlpha = dark ? 0.18 : 0.34;
    self.colors = @[
        (__bridge id)[NSColor colorWithWhite:1.0 alpha:topAlpha].CGColor,
        (__bridge id)[NSColor colorWithWhite:1.0 alpha:0.04].CGColor,
        (__bridge id)[NSColor colorWithWhite:1.0 alpha:0.0].CGColor,
    ];
}

@end
