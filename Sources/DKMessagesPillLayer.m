#import "DKMessagesPillLayer.h"
#import <math.h>

static inline CGFloat DKMsgClamp(CGFloat v, CGFloat lo, CGFloat hi) {
    return (v < lo) ? lo : ((v > hi) ? hi : v);
}

static inline CGFloat DKMsgSmoothstep(CGFloat edge0, CGFloat edge1, CGFloat x) {
    CGFloat t = DKMsgClamp((x - edge0) / MAX(0.0001, edge1 - edge0), 0.0, 1.0);
    return t * t * (3.0 - 2.0 * t);
}

@interface DKMessagesAvatarSlot : NSObject
@property (nonatomic, strong) CALayer *containerLayer;
@property (nonatomic, strong) CALayer *photoLayer;
@property (nonatomic, strong) CALayer *rimLayer;
@property (nonatomic, strong) CALayer *unreadDotLayer;
@property (nonatomic, assign) CGRect hitRectLocal;
@end

@implementation DKMessagesAvatarSlot
@end

@interface DKMessagesPillLayer ()
@property (nonatomic, strong) CALayer *capsuleLayer;
@property (nonatomic, strong) NSArray<DKMessagesAvatarSlot *> *slots;
@property (nonatomic, assign) BOOL darkAppearance;
@property (nonatomic, assign) CGFloat backingScale;
@end

@implementation DKMessagesPillLayer

- (instancetype)init {
    self = [super init];
    if (self) {
        _threads = @[];
        _hoveredAvatarIndex = -1;
        _pressedAvatarIndex = -1;
        _backingScale = 2.0;
        self.masksToBounds = NO;

        _capsuleLayer = [CALayer layer];
        _capsuleLayer.cornerCurve = kCACornerCurveContinuous;
        _capsuleLayer.masksToBounds = NO;
        _capsuleLayer.borderWidth = 0.75;
        [self addSublayer:_capsuleLayer];

        NSMutableArray<DKMessagesAvatarSlot *> *arr = [NSMutableArray arrayWithCapacity:3];
        for (NSInteger i = 0; i < 3; ++i) {
            DKMessagesAvatarSlot *slot = [[DKMessagesAvatarSlot alloc] init];

            CALayer *cont = [CALayer layer];
            cont.masksToBounds = NO;
            cont.shadowColor = NSColor.blackColor.CGColor;
            cont.shadowOpacity = 0.24f;
            cont.shadowRadius = 3.5;
            cont.shadowOffset = CGSizeMake(0.0, -1.0);
            cont.hidden = YES;

            CALayer *photo = [CALayer layer];
            photo.masksToBounds = YES;
            photo.contentsGravity = kCAGravityResizeAspectFill;
            [cont addSublayer:photo];

            CALayer *rim = [CALayer layer];
            rim.borderWidth = 0.75;
            rim.backgroundColor = NSColor.clearColor.CGColor;
            [cont addSublayer:rim];

            CALayer *dot = [CALayer layer];
            dot.backgroundColor = [NSColor colorWithSRGBRed:1.0 green:0.231 blue:0.188 alpha:1.0].CGColor; // Apple #FF3B30
            dot.borderWidth = 0.5;
            dot.borderColor = [NSColor colorWithWhite:1.0 alpha:0.25].CGColor;
            dot.shadowColor = NSColor.blackColor.CGColor;
            dot.shadowOpacity = 0.32f;
            dot.shadowRadius = 2.0;
            dot.shadowOffset = CGSizeMake(0.0, -0.5);
            [cont addSublayer:dot];

            [_capsuleLayer addSublayer:cont];
            slot.containerLayer = cont;
            slot.photoLayer = photo;
            slot.rimLayer = rim;
            slot.unreadDotLayer = dot;
            [arr addObject:slot];
        }
        _slots = [arr copy];
        [self updateAppearanceColors];
    }
    return self;
}

- (void)setThreads:(NSArray<DKUnreadMessageThread *> *)threads {
    _threads = [threads copy] ?: @[];
    for (NSUInteger i = 0; i < self.slots.count; ++i) {
        DKMessagesAvatarSlot *slot = self.slots[i];
        if (i < _threads.count) {
            NSImage *img = _threads[i].avatarImage;
            CGImageRef cg = [img CGImageForProposedRect:NULL context:nil hints:nil];
            slot.photoLayer.contents = (__bridge id)cg;
        } else {
            slot.photoLayer.contents = nil;
        }
    }
}

- (void)setHoveredAvatarIndex:(NSInteger)hoveredAvatarIndex {
    if (_hoveredAvatarIndex == hoveredAvatarIndex) return;
    _hoveredAvatarIndex = hoveredAvatarIndex;
    [self updateSlotInteractionVisuals];
}

- (void)setPressedAvatarIndex:(NSInteger)pressedAvatarIndex {
    if (_pressedAvatarIndex == pressedAvatarIndex) return;
    _pressedAvatarIndex = pressedAvatarIndex;
    [self updateSlotInteractionVisuals];
}

- (void)updateAppearanceColors {
    if (self.darkAppearance) {
        self.capsuleLayer.backgroundColor = [NSColor colorWithWhite:1.0 alpha:0.13].CGColor;
        self.capsuleLayer.borderColor = [NSColor colorWithWhite:1.0 alpha:0.22].CGColor;
    } else {
        self.capsuleLayer.backgroundColor = [NSColor colorWithWhite:1.0 alpha:0.28].CGColor;
        self.capsuleLayer.borderColor = [NSColor colorWithWhite:1.0 alpha:0.46].CGColor;
    }
    CGColorRef rimC = self.darkAppearance
        ? [NSColor colorWithWhite:1.0 alpha:0.28].CGColor
        : [NSColor colorWithWhite:1.0 alpha:0.55].CGColor;
    for (DKMessagesAvatarSlot *slot in self.slots) {
        slot.rimLayer.borderColor = rimC;
    }
}

- (void)updateSlotInteractionVisuals {
    CGFloat p = self.revealProgress;
    CGFloat baseScale = 0.80 + 0.20 * DKMsgSmoothstep(0.10, 0.90, p);
    [CATransaction begin];
    [CATransaction setAnimationDuration:0.14];
    for (NSUInteger i = 0; i < self.slots.count; ++i) {
        DKMessagesAvatarSlot *slot = self.slots[i];
        BOOL hovered = ((NSInteger)i == self.hoveredAvatarIndex);
        BOOL pressed = ((NSInteger)i == self.pressedAvatarIndex);
        CGFloat mul = pressed ? 0.92 : (hovered ? 1.07 : 1.0);
        slot.containerLayer.transform = CATransform3DMakeScale(baseScale * mul, baseScale * mul, 1.0);
        slot.photoLayer.opacity = pressed ? 0.78f : 1.0f;
    }
    [CATransaction commit];
}

- (void)layoutForPillRect:(CGRect)pillRect
        messagesTileFrame:(CGRect)messagesTileRect
                tileInset:(CGFloat)inset
              orientation:(DKOrientation)orientation
           darkAppearance:(BOOL)dark
                    scale:(CGFloat)scale {
    BOOL appearanceChanged = (self.darkAppearance != dark);
    self.darkAppearance = dark;
    self.backingScale = MAX(1.0, scale);
    if (appearanceChanged) {
        [self updateAppearanceColors];
    }

    CGFloat p = DKMsgClamp(self.revealProgress, 0.0, 1.0);
    if (p <= 0.002 || self.threads.count == 0 || pillRect.size.width < 8.0 || pillRect.size.height < 8.0) {
        self.opacity = 0.0f;
        self.hidden = YES;
        return;
    }
    self.hidden = NO;
    self.opacity = (float)DKMsgSmoothstep(0.02, 0.35, p);

    BOOL isHorizontal = (orientation == DKOrientationBottom);
    CGFloat pad = MAX(2.0, round(inset * 0.55));
    CGRect box = CGRectInset(pillRect, -pad * 0.4, -pad * 0.15);
    if (!isHorizontal) {
        box = CGRectInset(pillRect, -pad * 0.15, -pad * 0.4);
    }

    self.bounds = CGRectMake(0, 0, box.size.width, box.size.height);
    self.position = CGPointMake(CGRectGetMidX(box), CGRectGetMidY(box));
    self.contentsScale = self.backingScale;

    self.capsuleLayer.frame = self.bounds;
    self.capsuleLayer.contentsScale = self.backingScale;
    CGFloat minDim = MIN(box.size.width, box.size.height);
    self.capsuleLayer.cornerRadius = round(DKMsgClamp(minDim * 0.28, 10.0, 16.0));

    NSUInteger count = MIN(self.threads.count, self.slots.count);
    CGFloat iconSide = MAX(20.0, (isHorizontal ? messagesTileRect.size.height : messagesTileRect.size.width) - 2.0 * inset);
    CGFloat avatarDia = round(DKMsgClamp(iconSide * 0.78, 22.0, 60.0));
    CGFloat dotDia = round(DKMsgClamp(avatarDia * 0.28, 8.0, 13.0));

    // Avatars region sits right of Messages tile (Bottom) or below Messages tile (Left/Right)
    CGRect localMsg = CGRectOffset(messagesTileRect, -box.origin.x, -box.origin.y);

    for (NSUInteger i = 0; i < self.slots.count; ++i) {
        DKMessagesAvatarSlot *slot = self.slots[i];
        if (i >= count) {
            slot.containerLayer.hidden = YES;
            slot.hitRectLocal = CGRectZero;
            continue;
        }

        CGFloat itemOpacity = DKMsgSmoothstep(0.12 + (CGFloat)i * 0.08, 0.62 + (CGFloat)i * 0.10, p);
        slot.containerLayer.hidden = (itemOpacity <= 0.01);
        slot.containerLayer.opacity = (float)itemOpacity;

        CGPoint center = CGPointZero;
        if (isHorizontal) {
            CGFloat regionStart = CGRectGetMaxX(localMsg) + 1.0;
            CGFloat regionEnd = box.size.width - MAX(5.0, inset * 0.8);
            CGFloat regionW = MAX(avatarDia, regionEnd - regionStart);
            CGFloat step = regionW / (CGFloat)count;
            center = CGPointMake(round(regionStart + step * ((CGFloat)i + 0.5)),
                                 round(CGRectGetMidY(localMsg)));
        } else {
            CGFloat regionTop = CGRectGetMinY(localMsg) - 1.0;
            CGFloat regionBot = MAX(5.0, inset * 0.8);
            CGFloat regionH = MAX(avatarDia, regionTop - regionBot);
            CGFloat step = regionH / (CGFloat)count;
            center = CGPointMake(round(CGRectGetMidX(localMsg)),
                                 round(regionTop - step * ((CGFloat)i + 0.5)));
        }

        CGRect avBounds = CGRectMake(0, 0, avatarDia, avatarDia);
        slot.containerLayer.bounds = avBounds;
        slot.containerLayer.position = center;
        slot.containerLayer.contentsScale = self.backingScale;

        slot.photoLayer.frame = avBounds;
        slot.photoLayer.cornerRadius = avatarDia * 0.5;
        slot.photoLayer.contentsScale = self.backingScale;

        slot.rimLayer.frame = avBounds;
        slot.rimLayer.cornerRadius = avatarDia * 0.5;
        slot.rimLayer.contentsScale = self.backingScale;

        // Crisp Apple red dot perched on top-right rim of circular portrait (matching Image 1)
        CGFloat dotX = avatarDia - dotDia * 0.84;
        CGFloat dotY = avatarDia - dotDia * 0.84;
        slot.unreadDotLayer.frame = CGRectMake(round(dotX), round(dotY), dotDia, dotDia);
        slot.unreadDotLayer.cornerRadius = dotDia * 0.5;
        slot.unreadDotLayer.contentsScale = self.backingScale;

        slot.hitRectLocal = CGRectMake(center.x - avatarDia * 0.5,
                                       center.y - avatarDia * 0.5,
                                       avatarDia,
                                       avatarDia);
    }
    [self updateSlotInteractionVisuals];
}

- (NSInteger)avatarIndexAtLocalPoint:(CGPoint)localPoint {
    if (self.hidden || self.revealProgress < 0.35) return -1;
    NSUInteger count = MIN(self.threads.count, self.slots.count);
    for (NSUInteger i = 0; i < count; ++i) {
        CGRect r = self.slots[i].hitRectLocal;
        if (!CGRectIsEmpty(r) && CGRectContainsPoint(CGRectInset(r, -3.0, -3.0), localPoint)) {
            return (NSInteger)i;
        }
    }
    return -1;
}

- (CGRect)avatarFrameInSuperlayerForIndex:(NSInteger)index {
    if (index < 0 || (NSUInteger)index >= self.slots.count) return CGRectZero;
    CGRect localR = self.slots[(NSUInteger)index].hitRectLocal;
    if (CGRectIsEmpty(localR)) return CGRectZero;
    return CGRectOffset(localR, self.frame.origin.x, self.frame.origin.y);
}

@end
