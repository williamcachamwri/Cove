#import "DKMessagesPillLayer.h"
#import "DKIconAppearanceMonitor.h"
#import <math.h>

static CGImageRef _Nullable DKCreateMessagesAppIconCGImage(CGFloat scale) {
    NSString *appPath = [NSWorkspace.sharedWorkspace URLForApplicationWithBundleIdentifier:@"com.apple.MobileSMS"].path;
    if (appPath.length == 0 || ![NSFileManager.defaultManager fileExistsAtPath:appPath]) {
        appPath = @"/System/Applications/Messages.app";
    }
    BOOL appExists = [NSFileManager.defaultManager fileExistsAtPath:appPath];
    if (appExists) {
        DKIconAppearanceMonitor *iconMon = DKIconAppearanceMonitor.sharedMonitor;
        CGImageRef styled = [iconMon copyCGImageForFilePath:appPath size:128.0 forGlassBackdrop:NO];
        if (styled) return styled;
    }
    NSImage *icon = appExists ? [NSWorkspace.sharedWorkspace iconForFile:appPath] : nil;
    if (!icon) {
        icon = [NSImage imageWithSystemSymbolName:@"message.fill" accessibilityDescription:@"Messages"];
    }
    if (!icon) return NULL;
    NSRect proposed = NSMakeRect(0.0, 0.0, 128.0, 128.0);
    NSAffineTransform *tx = [NSAffineTransform transform];
    [tx scaleBy:(scale >= 1.5 ? 2.0 : 1.0)];
    CGImageRef cg = [icon CGImageForProposedRect:&proposed context:nil hints:@{ NSImageHintCTM: tx }];
    if (!cg) cg = [icon CGImageForProposedRect:&proposed context:nil hints:nil];
    return cg ? CGImageRetain(cg) : NULL;
}

static inline CGFloat DKMsgClamp(CGFloat v, CGFloat lo, CGFloat hi) {
    return (v < lo) ? lo : ((v > hi) ? hi : v);
}

static inline CGFloat DKMsgSmoothstep(CGFloat edge0, CGFloat edge1, CGFloat x) {
    CGFloat t = DKMsgClamp((x - edge0) / MAX(0.0001, edge1 - edge0), 0.0, 1.0);
    return t * t * (3.0 - 2.0 * t);
}

static NSString *DKShortContactName(NSString *raw) {
    NSString *trimmed = [raw stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (trimmed.length == 0) return @"Message";
    // For email addresses, keep the local name before '@'
    NSRange at = [trimmed rangeOfString:@"@"];
    if (at.location != NSNotFound && at.location > 0) {
        trimmed = [trimmed substringToIndex:at.location];
    }
    // Keep concise first name so the caption fits crisply under the circular avatar
    NSRange sp = [trimmed rangeOfString:@" "];
    if (sp.location != NSNotFound && sp.location >= 2 && sp.location <= 12) {
        return [trimmed substringToIndex:sp.location];
    }
    return trimmed;
}

@interface DKMessagesAvatarSlot : NSObject
@property (nonatomic, strong) CALayer *columnLayer;
@property (nonatomic, strong) CALayer *hoverBackdropLayer;
@property (nonatomic, strong) CALayer *avatarContainerLayer;
@property (nonatomic, strong) CALayer *photoLayer;
@property (nonatomic, strong) CALayer *rimLayer;
@property (nonatomic, strong) CALayer *unreadDotLayer;
@property (nonatomic, strong) CATextLayer *nameLayer;
@property (nonatomic, assign) CGRect hitRectLocal;
@end

@implementation DKMessagesAvatarSlot
@end

@interface DKMessagesPillLayer ()
@property (nonatomic, strong) CALayer *capsuleLayer;
@property (nonatomic, strong) CALayer *standaloneIconLayer;
@property (nonatomic, strong) NSArray<DKMessagesAvatarSlot *> *slots;
@property (nonatomic, assign) CGRect standaloneIconHitRectLocal;
@property (nonatomic, assign) BOOL hasLoadedStandaloneIcon;
@property (nonatomic, assign) uint32_t lastIconAppearanceChangeCount;
@property (nonatomic, assign) CGFloat lastStandaloneIconScale;
@property (nonatomic, assign) BOOL darkAppearance;
@property (nonatomic, assign) CGFloat backingScale;
@property (nonatomic, assign, readwrite) CGRect capsuleFrameInSuperlayer;
@property (nonatomic, assign, readwrite) CGFloat capsuleCornerRadius;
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
        _capsuleLayer.masksToBounds = YES;
        _capsuleLayer.borderWidth = 0.75;
        [self addSublayer:_capsuleLayer];

        _standaloneIconLayer = [CALayer layer];
        _standaloneIconLayer.contentsGravity = kCAGravityResizeAspect;
        _standaloneIconLayer.hidden = YES;
        _standaloneIconLayer.actions = @{
            @"bounds": NSNull.null,
            @"position": NSNull.null,
            @"frame": NSNull.null,
            @"opacity": NSNull.null,
        };
        [_capsuleLayer addSublayer:_standaloneIconLayer];

        NSMutableArray<DKMessagesAvatarSlot *> *arr = [NSMutableArray arrayWithCapacity:3];
        for (NSInteger i = 0; i < 3; ++i) {
            DKMessagesAvatarSlot *slot = [[DKMessagesAvatarSlot alloc] init];

            CALayer *col = [CALayer layer];
            col.masksToBounds = NO;
            col.hidden = YES;

            CALayer *hoverBg = [CALayer layer];
            hoverBg.cornerCurve = kCACornerCurveContinuous;
            hoverBg.cornerRadius = 9.0;
            hoverBg.opacity = 0.0f;
            [col addSublayer:hoverBg];

            CALayer *cont = [CALayer layer];
            cont.masksToBounds = NO;
            cont.shadowColor = NSColor.blackColor.CGColor;
            cont.shadowOpacity = 0.22f;
            cont.shadowRadius = 2.8;
            cont.shadowOffset = CGSizeMake(0.0, -0.8);
            [col addSublayer:cont];

            CALayer *photo = [CALayer layer];
            photo.masksToBounds = YES;
            photo.contentsGravity = kCAGravityResizeAspectFill;
            [cont addSublayer:photo];

            CALayer *rim = [CALayer layer];
            rim.borderWidth = 0.75;
            rim.backgroundColor = NSColor.clearColor.CGColor;
            [cont addSublayer:rim];

            CALayer *dot = [CALayer layer];
            dot.backgroundColor = [NSColor colorWithSRGBRed:1.0 green:0.231 blue:0.188 alpha:1.0].CGColor;
            dot.borderWidth = 1.0;
            dot.borderColor = [NSColor colorWithWhite:0.08 alpha:0.42].CGColor;
            dot.shadowColor = NSColor.blackColor.CGColor;
            dot.shadowOpacity = 0.25f;
            dot.shadowRadius = 1.5;
            dot.shadowOffset = CGSizeMake(0.0, -0.5);
            [cont addSublayer:dot];

            CATextLayer *nameLbl = [CATextLayer layer];
            nameLbl.alignmentMode = kCAAlignmentCenter;
            nameLbl.truncationMode = kCATruncationEnd;
            nameLbl.wrapped = NO;
            [col addSublayer:nameLbl];

            [_capsuleLayer addSublayer:col];
            slot.columnLayer = col;
            slot.hoverBackdropLayer = hoverBg;
            slot.avatarContainerLayer = cont;
            slot.photoLayer = photo;
            slot.rimLayer = rim;
            slot.unreadDotLayer = dot;
            slot.nameLayer = nameLbl;
            [arr addObject:slot];
        }
        _slots = [arr copy];
        [self updateAppearanceColors];
    }
    return self;
}

static CGImageRef _Nullable DKCreateRedactedMessageAvatarCGImage(BOOL dark) {
    NSImage *sym = [NSImage imageWithSystemSymbolName:@"message.fill" accessibilityDescription:@"New Message"];
    NSImage *img = [NSImage imageWithSize:NSMakeSize(64.0, 64.0) flipped:NO drawingHandler:^BOOL(NSRect dstRect) {
        [(dark ? [NSColor colorWithWhite:0.30 alpha:0.95] : [NSColor colorWithWhite:0.78 alpha:0.95]) setFill];
        [[NSBezierPath bezierPathWithOvalInRect:dstRect] fill];
        if (sym) {
            NSImageSymbolConfiguration *cfg = [NSImageSymbolConfiguration configurationWithPointSize:24.0 weight:NSFontWeightMedium];
            NSImage *tinted = [sym imageWithSymbolConfiguration:cfg] ?: sym;
            [tinted drawInRect:NSInsetRect(dstRect, 18.0, 18.0) fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:0.85];
        }
        return YES;
    }];
    CGImageRef cg = [img CGImageForProposedRect:NULL context:nil hints:nil];
    return cg ? CGImageRetain(cg) : NULL;
}

- (void)refreshSlotDisplayContent {
    CGImageRef redactedCG = self.privacyShieldActive ? DKCreateRedactedMessageAvatarCGImage(self.darkAppearance) : NULL;
    for (NSUInteger i = 0; i < self.slots.count; ++i) {
        DKMessagesAvatarSlot *slot = self.slots[i];
        if (i < _threads.count) {
            DKUnreadMessageThread *th = _threads[i];
            if (self.privacyShieldActive) {
                slot.photoLayer.contents = (__bridge id)redactedCG;
                slot.nameLayer.string = NSLocalizedString(@"New Message", nil);
            } else {
                NSImage *img = th.avatarImage;
                CGImageRef cg = [img CGImageForProposedRect:NULL context:nil hints:nil];
                slot.photoLayer.contents = (__bridge id)cg;
                slot.nameLayer.string = DKShortContactName(th.displayName);
            }
        } else {
            slot.photoLayer.contents = nil;
            slot.nameLayer.string = @"";
        }
    }
    if (redactedCG) CGImageRelease(redactedCG);
}

- (void)setThreads:(NSArray<DKUnreadMessageThread *> *)threads {
    _threads = [threads copy] ?: @[];
    [self refreshSlotDisplayContent];
}

- (void)setPrivacyShieldActive:(BOOL)privacyShieldActive {
    if (_privacyShieldActive == privacyShieldActive) return;
    _privacyShieldActive = privacyShieldActive;
    [self refreshSlotDisplayContent];
}

- (NSString *)displayedNameForThreadAtIndex:(NSUInteger)index {
    if (index >= self.threads.count) return @"";
    if (self.privacyShieldActive) {
        return NSLocalizedString(@"New Message", nil);
    }
    return self.threads[index].displayName ?: @"";
}

- (nullable NSString *)displayedPreviewTextForThreadAtIndex:(NSUInteger)index {
    if (index >= self.threads.count) return nil;
    if (self.privacyShieldActive) {
        return nil;
    }
    return self.threads[index].previewText;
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

- (void)setUsesExternalLiquidGlass:(BOOL)usesExternalLiquidGlass {
    if (_usesExternalLiquidGlass == usesExternalLiquidGlass) return;
    _usesExternalLiquidGlass = usesExternalLiquidGlass;
    [self updateAppearanceColors];
}

- (void)updateAppearanceColors {
    if (self.usesExternalLiquidGlass) {
        self.capsuleLayer.backgroundColor = NSColor.clearColor.CGColor;
        self.capsuleLayer.borderWidth = 0.0;
        self.capsuleLayer.borderColor = NSColor.clearColor.CGColor;
    } else if (self.darkAppearance) {
        self.capsuleLayer.backgroundColor = [NSColor colorWithWhite:1.0 alpha:0.085].CGColor;
        self.capsuleLayer.borderWidth = 0.5;
        self.capsuleLayer.borderColor = [NSColor colorWithWhite:1.0 alpha:0.22].CGColor;
    } else {
        self.capsuleLayer.backgroundColor = [NSColor colorWithWhite:1.0 alpha:0.28].CGColor;
        self.capsuleLayer.borderWidth = 0.5;
        self.capsuleLayer.borderColor = [NSColor colorWithWhite:1.0 alpha:0.50].CGColor;
    }
    CGColorRef rimC = self.darkAppearance
        ? [NSColor colorWithWhite:1.0 alpha:0.22].CGColor
        : [NSColor colorWithWhite:1.0 alpha:0.58].CGColor;
    CGColorRef hoverC = self.darkAppearance
        ? [NSColor colorWithWhite:1.0 alpha:0.13].CGColor
        : [NSColor colorWithWhite:0.0 alpha:0.07].CGColor;
    CGColorRef textC = self.darkAppearance
        ? [NSColor colorWithWhite:1.0 alpha:0.90].CGColor
        : [NSColor colorWithWhite:0.08 alpha:0.86].CGColor;

    for (DKMessagesAvatarSlot *slot in self.slots) {
        slot.rimLayer.borderColor = rimC;
        slot.hoverBackdropLayer.backgroundColor = hoverC;
        slot.nameLayer.foregroundColor = textC;
    }
}

- (void)updateSlotInteractionVisuals {
    CGFloat p = self.revealProgress;
    CGFloat baseScale = 0.84 + 0.16 * DKMsgSmoothstep(0.10, 0.90, p);
    [CATransaction begin];
    [CATransaction setAnimationDuration:0.14];
    for (NSUInteger i = 0; i < self.slots.count; ++i) {
        DKMessagesAvatarSlot *slot = self.slots[i];
        BOOL hovered = ((NSInteger)i == self.hoveredAvatarIndex);
        BOOL pressed = ((NSInteger)i == self.pressedAvatarIndex);
        CGFloat mul = pressed ? 0.94 : (hovered ? 1.05 : 1.0);
        slot.avatarContainerLayer.transform = CATransform3DMakeScale(baseScale * mul, baseScale * mul, 1.0);
        slot.hoverBackdropLayer.opacity = (hovered || pressed) ? 1.0f : 0.0f;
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
        self.capsuleFrameInSuperlayer = CGRectZero;
        self.capsuleCornerRadius = 0.0;
        return;
    }
    self.hidden = NO;
    self.opacity = (float)DKMsgSmoothstep(0.02, 0.35, p);

    BOOL isHorizontal = (orientation == DKOrientationBottom);
    CGFloat pad = MAX(2.0, round(inset * 0.45));
    CGFloat vOut = pad * 0.10;
    CGRect box;
    if (isHorizontal) {
        CGFloat leftIn, rightIn;
        if (self.standaloneMode || CGRectIsEmpty(messagesTileRect)) {
            CGFloat edgeIn = MIN(4.5, pillRect.size.width * 0.12);
            leftIn = edgeIn;
            rightIn = edgeIn;
        } else {
            BOOL iconOnLeft = (CGRectGetMidX(messagesTileRect) <= CGRectGetMidX(pillRect));
            CGFloat iconIn = MIN(2.5, pillRect.size.width * 0.08);
            CGFloat tailIn = MIN(4.5, pillRect.size.width * 0.12);
            leftIn = iconOnLeft ? iconIn : tailIn;
            rightIn = iconOnLeft ? tailIn : iconIn;
        }
        box = CGRectMake(pillRect.origin.x + leftIn,
                         pillRect.origin.y - vOut,
                         MAX(12.0, pillRect.size.width - leftIn - rightIn),
                         pillRect.size.height + 2.0 * vOut);
    } else {
        CGFloat botIn, topIn;
        if (self.standaloneMode || CGRectIsEmpty(messagesTileRect)) {
            CGFloat edgeIn = MIN(4.5, pillRect.size.height * 0.12);
            botIn = edgeIn;
            topIn = edgeIn;
        } else {
            BOOL iconOnTop = (CGRectGetMidY(messagesTileRect) >= CGRectGetMidY(pillRect));
            CGFloat iconIn = MIN(2.5, pillRect.size.height * 0.08);
            CGFloat tailIn = MIN(4.5, pillRect.size.height * 0.12);
            topIn = iconOnTop ? iconIn : tailIn;
            botIn = iconOnTop ? tailIn : iconIn;
        }
        box = CGRectMake(pillRect.origin.x - vOut,
                         pillRect.origin.y + botIn,
                         pillRect.size.width + 2.0 * vOut,
                         MAX(12.0, pillRect.size.height - botIn - topIn));
    }

    self.bounds = CGRectMake(0, 0, box.size.width, box.size.height);
    self.position = CGPointMake(CGRectGetMidX(box), CGRectGetMidY(box));
    self.contentsScale = self.backingScale;

    self.capsuleLayer.frame = self.bounds;
    self.capsuleLayer.contentsScale = self.backingScale;
    CGFloat minDim = MIN(box.size.width, box.size.height);
    CGFloat radius = round(MIN(minDim * 0.5, DKMsgClamp(minDim * 0.28, 8.0, 18.0)));
    self.capsuleLayer.cornerRadius = radius;
    self.capsuleFrameInSuperlayer = box;
    self.capsuleCornerRadius = radius;

    NSUInteger count = MIN(self.threads.count, self.slots.count);
    CGRect localMsg = CGRectOffset(messagesTileRect, -box.origin.x, -box.origin.y);

    CGFloat fontSz = round(DKMsgClamp(minDim * 0.165, 8.0, 10.0) * 2.0) * 0.5;
    CGFloat nameH = ceil(fontSz * 1.25);
    NSFont *captionFont = [NSFont systemFontOfSize:fontSz weight:NSFontWeightMedium];

    if (isHorizontal) {
        CGFloat rightMargin = MAX(4.0, round(inset * 0.85));
        CGFloat regionStart = 6.0;
        if (!self.standaloneMode && !CGRectIsEmpty(messagesTileRect)) {
            regionStart = CGRectGetMaxX(localMsg) + 3.0;
            self.standaloneIconLayer.hidden = YES;
            self.standaloneIconHitRectLocal = CGRectZero;
        } else {
            CGFloat icSz = floor(MIN(56.0, MAX(14.0, box.size.height - 4.0)));
            CGFloat icX = 3.0;
            CGFloat icY = floor((box.size.height - icSz) * 0.5);
            self.standaloneIconLayer.hidden = NO;
            self.standaloneIconLayer.frame = CGRectMake(icX, icY, icSz, icSz);
            self.standaloneIconLayer.contentsScale = self.backingScale;
            self.standaloneIconHitRectLocal = self.standaloneIconLayer.frame;
            uint32_t appearanceGen = DKIconAppearanceMonitor.sharedMonitor.changeCount;
            if (!self.hasLoadedStandaloneIcon ||
                self.lastIconAppearanceChangeCount != appearanceGen ||
                fabs(self.lastStandaloneIconScale - self.backingScale) > 0.1) {
                CGImageRef cg = DKCreateMessagesAppIconCGImage(self.backingScale);
                self.standaloneIconLayer.contents = (__bridge id)cg;
                if (cg) CGImageRelease(cg);
                self.hasLoadedStandaloneIcon = YES;
                self.lastIconAppearanceChangeCount = appearanceGen;
                self.lastStandaloneIconScale = self.backingScale;
            }
            regionStart = icX + icSz + 4.0;
        }
        CGFloat regionEnd = box.size.width - rightMargin;
        CGFloat regionW = MAX(12.0, regionEnd - regionStart);
        CGFloat colGap = (box.size.height < 36.0) ? 2.5 : 4.0;
        CGFloat cellW = MAX(12.0, (regionW - colGap * (CGFloat)(count > 1 ? (count - 1) : 0)) / (CGFloat)count);

        CGFloat vPad = MAX(3.5, MIN(5.0, floor(box.size.height * 0.10)));
        CGFloat colH = MAX(10.0, box.size.height - 2.0 * vPad);
        BOOL showName = (cellW >= 28.0 && box.size.height >= 44.0 && colH >= (nameH + 20.0));

        // Strictly bound avatar diameter inside BOTH colH (with or without name) AND cellW
        // with balanced top/bottom breathing room so circles and unread dots never kiss the capsule rim!
        CGFloat maxDiaFromH = showName ? MAX(10.0, colH - nameH - 3.0) : MAX(10.0, colH - 5.0);
        CGFloat maxDiaFromW = MAX(10.0, cellW - (showName ? 6.0 : 5.0));
        CGFloat avatarDia = floor(MIN(38.0, MIN(maxDiaFromH, maxDiaFromW)));
        if (avatarDia < 10.0) avatarDia = 10.0;
        CGFloat dotDia = round(DKMsgClamp(avatarDia * 0.25, 5.5, 9.5));

        for (NSUInteger i = 0; i < self.slots.count; ++i) {
            DKMessagesAvatarSlot *slot = self.slots[i];
            if (i >= count) {
                slot.columnLayer.hidden = YES;
                slot.hitRectLocal = CGRectZero;
                continue;
            }
            CGFloat itemOpacity = DKMsgSmoothstep(0.12 + (CGFloat)i * 0.08, 0.60 + (CGFloat)i * 0.10, p);
            slot.columnLayer.hidden = (itemOpacity <= 0.01);
            slot.columnLayer.opacity = (float)itemOpacity;

            CGFloat colX = round(regionStart + (CGFloat)i * (cellW + colGap));
            CGRect colFrame = CGRectMake(colX, vPad, cellW, colH);
            slot.columnLayer.frame = colFrame;
            slot.columnLayer.contentsScale = self.backingScale;

            slot.hoverBackdropLayer.frame = slot.columnLayer.bounds;
            slot.hoverBackdropLayer.contentsScale = self.backingScale;

            CGFloat avCenterX = colFrame.size.width * 0.5;
            CGFloat avCenterY;
            CGFloat nameY = 0.0;
            if (showName) {
                CGFloat stackH = avatarDia + 2.0 + nameH;
                nameY = floor((colH - stackH) * 0.5);
                avCenterY = nameY + nameH + 2.0 + avatarDia * 0.5;
            } else {
                avCenterY = colH * 0.5;
            }

            CGRect avBounds = CGRectMake(0, 0, avatarDia, avatarDia);
            slot.avatarContainerLayer.bounds = avBounds;
            slot.avatarContainerLayer.position = CGPointMake(round(avCenterX), round(avCenterY));
            slot.avatarContainerLayer.contentsScale = self.backingScale;

            slot.photoLayer.frame = avBounds;
            slot.photoLayer.cornerRadius = avatarDia * 0.5;
            slot.photoLayer.contentsScale = self.backingScale;

            slot.rimLayer.frame = avBounds;
            slot.rimLayer.cornerRadius = avatarDia * 0.5;
            slot.rimLayer.contentsScale = self.backingScale;

            // Keep unread dot cleanly tucked on top-right rim with breathing room inside the capsule
            CGFloat dotX = avatarDia - dotDia * 0.94;
            CGFloat dotY = avatarDia - dotDia * 0.94;
            slot.unreadDotLayer.frame = CGRectMake(round(dotX), round(dotY), dotDia, dotDia);
            slot.unreadDotLayer.cornerRadius = dotDia * 0.5;
            slot.unreadDotLayer.contentsScale = self.backingScale;

            slot.nameLayer.font = (__bridge CFTypeRef)captionFont;
            slot.nameLayer.fontSize = fontSz;
            slot.nameLayer.contentsScale = self.backingScale;
            slot.nameLayer.hidden = !showName;
            slot.nameLayer.frame = CGRectMake(1.0, nameY, MAX(10.0, colFrame.size.width - 2.0), nameH);

            slot.hitRectLocal = colFrame;
        }
    } else {
        // Vertical Dock adaptation (Left / Right)
        CGFloat botMargin = MAX(4.0, round(inset * 0.85));
        CGFloat regionTop;
        if (!self.standaloneMode && !CGRectIsEmpty(messagesTileRect)) {
            regionTop = CGRectGetMinY(localMsg) - 3.0;
            self.standaloneIconLayer.hidden = YES;
            self.standaloneIconHitRectLocal = CGRectZero;
        } else {
            CGFloat icSz = floor(MIN(52.0, MAX(14.0, box.size.width - 4.0)));
            CGFloat icX = floor((box.size.width - icSz) * 0.5);
            CGFloat icY = box.size.height - icSz - 3.0;
            self.standaloneIconLayer.hidden = NO;
            self.standaloneIconLayer.frame = CGRectMake(icX, icY, icSz, icSz);
            self.standaloneIconLayer.contentsScale = self.backingScale;
            self.standaloneIconHitRectLocal = self.standaloneIconLayer.frame;
            uint32_t appearanceGen = DKIconAppearanceMonitor.sharedMonitor.changeCount;
            if (!self.hasLoadedStandaloneIcon ||
                self.lastIconAppearanceChangeCount != appearanceGen ||
                fabs(self.lastStandaloneIconScale - self.backingScale) > 0.1) {
                CGImageRef cg = DKCreateMessagesAppIconCGImage(self.backingScale);
                self.standaloneIconLayer.contents = (__bridge id)cg;
                if (cg) CGImageRelease(cg);
                self.hasLoadedStandaloneIcon = YES;
                self.lastIconAppearanceChangeCount = appearanceGen;
                self.lastStandaloneIconScale = self.backingScale;
            }
            regionTop = icY - 3.0;
        }
        CGFloat regionH = MAX(12.0, regionTop - botMargin);
        CGFloat cellH = MAX(12.0, regionH / (CGFloat)count);
        CGFloat hPad = MAX(2.0, MIN(3.5, floor(box.size.width * 0.08)));
        CGFloat colW = MAX(10.0, box.size.width - 2.0 * hPad);
        BOOL showName = (cellH >= (nameH + 22.0) && colW >= 28.0);
        CGFloat maxDiaFromH = showName ? MAX(10.0, cellH - nameH - 4.0) : MAX(10.0, cellH - 3.0);
        CGFloat maxDiaFromW = MAX(10.0, colW - 4.0);
        CGFloat avatarDia = floor(MIN(38.0, MIN(maxDiaFromH, maxDiaFromW)));
        if (avatarDia < 10.0) avatarDia = 10.0;
        CGFloat dotDia = round(DKMsgClamp(avatarDia * 0.26, 5.5, 10.0));

        for (NSUInteger i = 0; i < self.slots.count; ++i) {
            DKMessagesAvatarSlot *slot = self.slots[i];
            if (i >= count) {
                slot.columnLayer.hidden = YES;
                slot.hitRectLocal = CGRectZero;
                continue;
            }
            CGFloat itemOpacity = DKMsgSmoothstep(0.12 + (CGFloat)i * 0.08, 0.60 + (CGFloat)i * 0.10, p);
            slot.columnLayer.hidden = (itemOpacity <= 0.01);
            slot.columnLayer.opacity = (float)itemOpacity;

            CGFloat cellY = round(regionTop - (CGFloat)(i + 1) * cellH);
            CGRect colFrame = CGRectMake(hPad, cellY, colW, cellH);
            slot.columnLayer.frame = colFrame;
            slot.columnLayer.contentsScale = self.backingScale;
            slot.hoverBackdropLayer.frame = slot.columnLayer.bounds;

            CGFloat avCenterY;
            CGFloat baseY = 0.0;
            if (showName) {
                CGFloat stackH = avatarDia + 2.0 + nameH;
                baseY = floor((cellH - stackH) * 0.5);
                avCenterY = baseY + nameH + 2.0 + avatarDia * 0.5;
            } else {
                avCenterY = cellH * 0.5;
            }

            CGRect avBounds = CGRectMake(0, 0, avatarDia, avatarDia);
            slot.avatarContainerLayer.bounds = avBounds;
            slot.avatarContainerLayer.position = CGPointMake(round(colFrame.size.width * 0.5), round(avCenterY));
            slot.avatarContainerLayer.contentsScale = self.backingScale;

            slot.photoLayer.frame = avBounds;
            slot.photoLayer.cornerRadius = avatarDia * 0.5;
            slot.photoLayer.contentsScale = self.backingScale;
            slot.rimLayer.frame = avBounds;
            slot.rimLayer.cornerRadius = avatarDia * 0.5;
            slot.rimLayer.contentsScale = self.backingScale;

            slot.unreadDotLayer.frame = CGRectMake(round(avatarDia - dotDia * 0.88), round(avatarDia - dotDia * 0.88), dotDia, dotDia);
            slot.unreadDotLayer.cornerRadius = dotDia * 0.5;
            slot.unreadDotLayer.contentsScale = self.backingScale;

            slot.nameLayer.font = (__bridge CFTypeRef)captionFont;
            slot.nameLayer.fontSize = fontSz;
            slot.nameLayer.contentsScale = self.backingScale;
            slot.nameLayer.hidden = !showName;
            slot.nameLayer.frame = CGRectMake(1.0, baseY, MAX(10.0, colFrame.size.width - 2.0), nameH);

            slot.hitRectLocal = colFrame;
        }
    }

    [self updateSlotInteractionVisuals];
}

- (NSInteger)avatarIndexAtLocalPoint:(CGPoint)localPoint {
    if (self.hidden || self.revealProgress < 0.35) return -1;
    NSUInteger count = MIN(self.threads.count, self.slots.count);
    for (NSUInteger i = 0; i < count; ++i) {
        CGRect r = self.slots[i].hitRectLocal;
        if (!CGRectIsEmpty(r) && CGRectContainsPoint(r, localPoint)) {
            return (NSInteger)i;
        }
    }
    return -1;
}

- (BOOL)containsIconHitLocalPoint:(CGPoint)localPoint {
    if (self.hidden || self.revealProgress < 0.35 || !self.standaloneMode || CGRectIsEmpty(self.standaloneIconHitRectLocal)) {
        return NO;
    }
    return CGRectContainsPoint(self.standaloneIconHitRectLocal, localPoint);
}

- (CGRect)avatarFrameInSuperlayerForIndex:(NSInteger)index {
    if (index < 0 || (NSUInteger)index >= self.slots.count) return CGRectZero;
    CGRect localR = self.slots[(NSUInteger)index].hitRectLocal;
    if (CGRectIsEmpty(localR)) return CGRectZero;
    return CGRectOffset(localR, self.frame.origin.x, self.frame.origin.y);
}

@end
