#import "DKWindowPreviewController.h"
#import "DKGenieOverlayController.h"
#import <ApplicationServices/ApplicationServices.h>
#import <QuartzCore/QuartzCore.h>
#import <dlfcn.h>
#import <math.h>

typedef AXError (*DKPreviewAXGetWindowFn)(AXUIElementRef element, CGWindowID *outWindowID);

static DKPreviewAXGetWindowFn DKPreviewResolveAXGetWindowFn(void) {
    static DKPreviewAXGetWindowFn sFn = NULL;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        sFn = (DKPreviewAXGetWindowFn)dlsym(RTLD_DEFAULT, "_AXUIElementGetWindow");
    });
    return sFn;
}

static CGWindowID DKPreviewWindowIDFromAX(AXUIElementRef axWin) {
    if (!axWin) return kCGNullWindowID;
    DKPreviewAXGetWindowFn fn = DKPreviewResolveAXGetWindowFn();
    if (!fn) return kCGNullWindowID;
    CGWindowID wid = kCGNullWindowID;
    if (fn(axWin, &wid) == kAXErrorSuccess) {
        return wid;
    }
    return kCGNullWindowID;
}

static NSString * _Nullable DKPreviewAXString(AXUIElementRef el, CFStringRef attr) {
    if (!el) return nil;
    CFTypeRef val = NULL;
    if (AXUIElementCopyAttributeValue(el, attr, &val) != kAXErrorSuccess || !val) return nil;
    NSString *s = (CFGetTypeID(val) == CFStringGetTypeID()) ? [(__bridge NSString *)val copy] : nil;
    CFRelease(val);
    return s;
}

static BOOL DKPreviewAXBool(AXUIElementRef el, CFStringRef attr) {
    if (!el) return NO;
    CFTypeRef val = NULL;
    if (AXUIElementCopyAttributeValue(el, attr, &val) != kAXErrorSuccess || !val) return NO;
    BOOL b = (CFGetTypeID(val) == CFBooleanGetTypeID()) ? CFBooleanGetValue((CFBooleanRef)val) : NO;
    CFRelease(val);
    return b;
}

typedef uint32_t DKPreviewSLSConnID;
typedef DKPreviewSLSConnID (*DKPreviewSLSMainConnFn)(void);
typedef CFArrayRef (*DKPreviewSLSCopyManagedDisplaySpacesFn)(DKPreviewSLSConnID cid);
typedef CFArrayRef (*DKPreviewSLSCopySpacesForWindowsFn)(DKPreviewSLSConnID cid, uint32_t mask, CFArrayRef wids);

static NSDictionary<NSNumber *, NSString *> *DKPreviewSpaceBadgesForWindowIDs(NSArray<NSNumber *> *windowIDs) {
    if (windowIDs.count == 0) return @{};
    static DKPreviewSLSMainConnFn sMainConn = NULL;
    static DKPreviewSLSCopyManagedDisplaySpacesFn sCopyDisplaySpaces = NULL;
    static DKPreviewSLSCopySpacesForWindowsFn sCopySpacesForWins = NULL;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        void *sl = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY);
        if (sl) {
            sMainConn = (DKPreviewSLSMainConnFn)(dlsym(sl, "SLSMainConnectionID") ?: dlsym(sl, "CGSMainConnectionID"));
            sCopyDisplaySpaces = (DKPreviewSLSCopyManagedDisplaySpacesFn)(dlsym(sl, "SLSCopyManagedDisplaySpaces") ?: dlsym(sl, "CGSCopyManagedDisplaySpaces"));
            sCopySpacesForWins = (DKPreviewSLSCopySpacesForWindowsFn)(dlsym(sl, "SLSCopySpacesForWindows") ?: dlsym(sl, "CGSCopySpacesForWindows"));
        }
    });
    if (!sMainConn || !sCopyDisplaySpaces || !sCopySpacesForWins) return @{};
    DKPreviewSLSConnID cid = sMainConn();
    if (!cid) return @{};

    CFArrayRef displaysRef = sCopyDisplaySpaces(cid);
    if (!displaysRef) return @{};
    NSArray<NSDictionary *> *displays = (__bridge NSArray<NSDictionary *> *)displaysRef;

    NSMutableSet<NSNumber *> *currentSpaceIDs = [NSMutableSet set];
    NSMutableDictionary<NSNumber *, NSString *> *labelBySpaceID = [NSMutableDictionary dictionary];
    for (NSDictionary *d in displays) {
        NSDictionary *curD = d[@"Current Space"];
        uint64_t curSID = [curD[@"ManagedSpaceID"] unsignedLongLongValue] ?: [curD[@"id64"] unsignedLongLongValue];
        if (curSID != 0) [currentSpaceIDs addObject:@(curSID)];

        NSArray<NSDictionary *> *rawSpaces = d[@"Spaces"];
        NSInteger desktopNum = 0;
        for (NSDictionary *sd in rawSpaces) {
            uint64_t sid = [sd[@"ManagedSpaceID"] unsignedLongLongValue] ?: [sd[@"id64"] unsignedLongLongValue];
            if (sid == 0) continue;
            BOOL isFS = ([sd[@"type"] integerValue] == 4);
            if (!isFS) {
                desktopNum++;
                labelBySpaceID[@(sid)] = [NSString stringWithFormat:@"Desktop %ld", (long)desktopNum];
            } else {
                labelBySpaceID[@(sid)] = NSLocalizedString(@"Full Screen", nil);
            }
        }
    }
    CFRelease(displaysRef);

    NSMutableDictionary<NSNumber *, NSString *> *badges = [NSMutableDictionary dictionary];
    for (NSNumber *wn in windowIDs) {
        CFArrayRef spacesRef = sCopySpacesForWins(cid, 0x7u, (__bridge CFArrayRef)@[wn]);
        if (!spacesRef) continue;
        NSArray<NSNumber *> *wSpaces = (__bridge NSArray<NSNumber *> *)spacesRef;
        BOOL onCurrent = NO;
        NSString *otherLabel = nil;
        for (NSNumber *sid in wSpaces) {
            if ([currentSpaceIDs containsObject:sid]) {
                onCurrent = YES;
                break;
            }
            if (!otherLabel && labelBySpaceID[sid]) {
                otherLabel = labelBySpaceID[sid];
            }
        }
        CFRelease(spacesRef);
        if (!onCurrent && otherLabel.length > 0) {
            badges[wn] = otherLabel;
        }
    }
    return badges;
}

#pragma mark - Horizontal ScrollView (Hidden Scrollers + Vertical-to-Horizontal Wheel)

@interface DKPreviewHorizontalScrollView : NSScrollView
@end

@implementation DKPreviewHorizontalScrollView

- (void)scrollWheel:(NSEvent *)event {
    if (event.hasPreciseScrollingDeltas) {
        if (fabs(event.scrollingDeltaX) >= fabs(event.scrollingDeltaY)) {
            [super scrollWheel:event];
            return;
        }
        CGFloat dy = event.scrollingDeltaY;
        if (fabs(dy) > 0.01) {
            NSClipView *clip = self.contentView;
            NSView *doc = self.documentView;
            if (clip && doc) {
                CGFloat maxX = MAX(0.0, doc.frame.size.width - clip.bounds.size.width);
                NSPoint pt = clip.bounds.origin;
                pt.x = MAX(0.0, MIN(maxX, pt.x - dy));
                [clip scrollToPoint:pt];
                [self reflectScrolledClipView:clip];
                return;
            }
        }
    } else if (fabs(event.deltaY) > 0.01 && fabs(event.deltaX) < 0.01) {
        NSClipView *clip = self.contentView;
        NSView *doc = self.documentView;
        if (clip && doc) {
            CGFloat maxX = MAX(0.0, doc.frame.size.width - clip.bounds.size.width);
            NSPoint pt = clip.bounds.origin;
            pt.x = MAX(0.0, MIN(maxX, pt.x - event.deltaY * 24.0));
            [clip scrollToPoint:pt];
            [self reflectScrolledClipView:clip];
            return;
        }
    }
    [super scrollWheel:event];
}

@end

static NSImage *DKPreviewDownscaleCGImage(CGImageRef src, CGFloat maxPxW, CGFloat maxPxH) {
    if (!src) return nil;
    size_t w = CGImageGetWidth(src);
    size_t h = CGImageGetHeight(src);
    if (w == 0 || h == 0) return nil;
    CGFloat scale = MIN(1.0, MIN(maxPxW / (CGFloat)w, maxPxH / (CGFloat)h));
    size_t tw = MAX((size_t)2, (size_t)llround((double)w * scale));
    size_t th = MAX((size_t)2, (size_t)llround((double)h * scale));

    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(NULL, tw, th, 8, 0, cs,
                                             kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Host);
    CGColorSpaceRelease(cs);
    if (!ctx) {
        return [[NSImage alloc] initWithCGImage:src size:NSMakeSize(w * 0.5, h * 0.5)];
    }
    CGContextSetInterpolationQuality(ctx, kCGInterpolationHigh);
    CGContextDrawImage(ctx, CGRectMake(0, 0, (CGFloat)tw, (CGFloat)th), src);
    CGImageRef scaled = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    if (!scaled) {
        return [[NSImage alloc] initWithCGImage:src size:NSMakeSize(w * 0.5, h * 0.5)];
    }
    NSImage *img = [[NSImage alloc] initWithCGImage:scaled size:NSMakeSize((CGFloat)tw * 0.5, (CGFloat)th * 0.5)];
    CGImageRelease(scaled);
    return img;
}

static NSImage *DKPreviewFallbackWindowCardImage(NSImage * _Nullable appIcon, NSSize sz, BOOL dark) {
    NSImage *img = [NSImage imageWithSize:sz flipped:NO drawingHandler:^BOOL(NSRect dstRect) {
        NSGradient *grad = dark
            ? [[NSGradient alloc] initWithStartingColor:[NSColor colorWithCalibratedWhite:0.17 alpha:1.0]
                                            endingColor:[NSColor colorWithCalibratedWhite:0.11 alpha:1.0]]
            : [[NSGradient alloc] initWithStartingColor:[NSColor colorWithCalibratedWhite:0.98 alpha:1.0]
                                            endingColor:[NSColor colorWithCalibratedWhite:0.91 alpha:1.0]];
        [grad drawInRect:dstRect angle:270.0];

        NSRect barRect = NSMakeRect(0, dstRect.size.height - 20.0, dstRect.size.width, 20.0);
        [(dark ? [NSColor colorWithCalibratedWhite:1.0 alpha:0.05] : [NSColor colorWithCalibratedWhite:0.0 alpha:0.04]) setFill];
        NSRectFillUsingOperation(barRect, NSCompositingOperationSourceOver);

        NSColor *dots[3] = {
            [NSColor colorWithCalibratedRed:1.0 green:0.37 blue:0.34 alpha:0.80],
            [NSColor colorWithCalibratedRed:1.0 green:0.74 blue:0.18 alpha:0.80],
            [NSColor colorWithCalibratedRed:0.16 green:0.79 blue:0.25 alpha:0.80],
        };
        for (int i = 0; i < 3; ++i) {
            [dots[i] setFill];
            [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(9.0 + i * 10.0, dstRect.size.height - 13.0, 6.0, 6.0)] fill];
        }

        if (appIcon) {
            CGFloat icSz = 48.0;
            NSRect icRect = NSMakeRect((dstRect.size.width - icSz) * 0.5,
                                       (dstRect.size.height - 20.0 - icSz) * 0.5,
                                       icSz, icSz);
            [appIcon drawInRect:icRect fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:0.95];
        }
        return YES;
    }];
    return img;
}

static CGSize DKPreviewCardThumbnailSizeForInfo(DKPreviewWindowInfo *info) {
    const CGFloat targetH = 140.0;
    CGFloat aspect = 1.58; // classic MacBook 16:10 default
    if (info.thumbnail && info.thumbnail.size.width > 10.0 && info.thumbnail.size.height > 10.0) {
        aspect = info.thumbnail.size.width / info.thumbnail.size.height;
    } else if (info.quartzBounds.size.width > 40.0 && info.quartzBounds.size.height > 40.0) {
        aspect = info.quartzBounds.size.width / info.quartzBounds.size.height;
    }
    CGFloat w = round(targetH * aspect);
    w = MAX(172.0, MIN(264.0, w));
    return CGSizeMake(w, targetH);
}

@implementation DKPreviewWindowInfo
@end

#pragma mark - Sleek Corner Close Pill (macOS Crimson on Hover)

@interface DKPreviewCloseButton : NSView
@property (nonatomic, assign) BOOL hovered;
@property (nonatomic, copy, nullable) void (^onPress)(void);
@property (nonatomic, strong) NSImageView *glyphView;
@end

@implementation DKPreviewCloseButton

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        self.wantsLayer = YES;
        self.layer.cornerRadius = frameRect.size.height * 0.5;
        self.layer.borderWidth = 0.5;
        self.layer.shadowColor = NSColor.blackColor.CGColor;
        self.layer.shadowOpacity = 0.35f;
        self.layer.shadowRadius = 4.0;
        self.layer.shadowOffset = CGSizeMake(0.0, -1.0);

        NSImageSymbolConfiguration *cfg = [NSImageSymbolConfiguration configurationWithPointSize:9.0 weight:NSFontWeightBold];
        NSImage *xImg = [[NSImage imageWithSystemSymbolName:@"xmark" accessibilityDescription:@"Close Window"]
                         imageWithSymbolConfiguration:cfg];
        _glyphView = [[NSImageView alloc] initWithFrame:NSInsetRect(self.bounds, 4.5, 4.5)];
        _glyphView.image = xImg;
        _glyphView.imageScaling = NSImageScaleProportionallyDown;
        _glyphView.contentTintColor = NSColor.whiteColor;
        [self addSubview:_glyphView];

        NSTrackingArea *ta = [[NSTrackingArea alloc] initWithRect:self.bounds
                                                          options:NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways | NSTrackingInVisibleRect
                                                            owner:self
                                                         userInfo:nil];
        [self addTrackingArea:ta];
        [self refreshStyle];
    }
    return self;
}

- (void)refreshStyle {
    if (self.hovered) {
        self.layer.backgroundColor = [NSColor colorWithSRGBRed:1.0 green:0.373 blue:0.341 alpha:0.98].CGColor; // authentic macOS #FF5F57
        self.layer.borderColor = [NSColor colorWithWhite:1.0 alpha:0.32].CGColor;
    } else {
        self.layer.backgroundColor = [NSColor colorWithWhite:0.08 alpha:0.72].CGColor;
        self.layer.borderColor = [NSColor colorWithWhite:1.0 alpha:0.24].CGColor;
    }
}

- (void)mouseEntered:(NSEvent *)event {
    (void)event;
    self.hovered = YES;
    [self refreshStyle];
    [NSCursor.pointingHandCursor set];
}

- (void)mouseExited:(NSEvent *)event {
    (void)event;
    self.hovered = NO;
    [self refreshStyle];
}

- (void)mouseDown:(NSEvent *)event {
    (void)event;
    if (self.onPress) self.onPress();
}

@end

#pragma mark - Edge-to-Edge Retina Window Preview Item (Zero Nested Boxes)

@interface DKPreviewCardView : NSView
@property (nonatomic, strong) DKPreviewWindowInfo *info;
@property (nonatomic, assign) BOOL dark;
@property (nonatomic, assign) BOOL cardHovered;
@property (nonatomic, assign) CGSize thumbSize;
@property (nonatomic, strong) NSView *thumbShadowHost;
@property (nonatomic, strong) NSView *thumbClipView;
@property (nonatomic, strong) NSImageView *thumbImageView;
@property (nonatomic, strong) NSImageView *appIconView;
@property (nonatomic, strong) NSTextField *titleField;
@property (nonatomic, strong, nullable) NSImageView *minimizedGlyphView;
@property (nonatomic, strong) DKPreviewCloseButton *closeButton;
@property (nonatomic, copy, nullable) void (^onSelect)(DKPreviewWindowInfo *info);
@property (nonatomic, copy, nullable) void (^onClose)(DKPreviewWindowInfo *info);
@end

@implementation DKPreviewCardView

static const CGFloat kDKPreviewHeaderH   = 20.0;
static const CGFloat kDKPreviewHeaderGap = 6.0;

- (instancetype)initWithInfo:(DKPreviewWindowInfo *)info thumbSize:(CGSize)thumbSize dark:(BOOL)dark {
    CGFloat totalW = thumbSize.width;
    CGFloat totalH = thumbSize.height + kDKPreviewHeaderGap + kDKPreviewHeaderH;
    self = [super initWithFrame:NSMakeRect(0, 0, totalW, totalH)];
    if (self) {
        _info = info;
        _dark = dark;
        _thumbSize = thumbSize;
        self.wantsLayer = YES;
        self.layer.masksToBounds = NO;

        // Clean full-width minimal header directly above the thumbnail
        CGFloat headerY = thumbSize.height + kDKPreviewHeaderGap;
        _appIconView = [[NSImageView alloc] initWithFrame:NSMakeRect(2.0, headerY + 2.5, 15.0, 15.0)];
        _appIconView.image = info.appIcon;
        _appIconView.imageScaling = NSImageScaleProportionallyUpOrDown;
        [self addSubview:_appIconView];

        CGFloat rightReserve = info.minimized ? 20.0 : 4.0;
        NSString *displayTitle = (info.title.length > 0) ? info.title : (info.appName ?: @"Window");
        _titleField = [NSTextField labelWithString:displayTitle];
        _titleField.font = [NSFont systemFontOfSize:12.0 weight:NSFontWeightMedium];
        _titleField.textColor = dark ? [NSColor colorWithWhite:0.96 alpha:0.94] : [NSColor colorWithWhite:0.10 alpha:0.92];
        _titleField.lineBreakMode = NSLineBreakByTruncatingTail;
        _titleField.maximumNumberOfLines = 1;
        _titleField.frame = NSMakeRect(22.0, headerY + 1.5, MAX(40.0, totalW - 22.0 - rightReserve), 17.0);
        [self addSubview:_titleField];

        if (info.minimized) {
            NSImageSymbolConfiguration *mcfg = [NSImageSymbolConfiguration configurationWithPointSize:10.0 weight:NSFontWeightSemibold];
            NSImage *mImg = [[NSImage imageWithSystemSymbolName:@"arrow.down.right.and.arrow.up.left" accessibilityDescription:@"Minimized"]
                             imageWithSymbolConfiguration:mcfg];
            _minimizedGlyphView = [[NSImageView alloc] initWithFrame:NSMakeRect(totalW - 16.0, headerY + 3.0, 14.0, 14.0)];
            _minimizedGlyphView.image = mImg;
            _minimizedGlyphView.contentTintColor = dark
                ? [NSColor colorWithWhite:0.86 alpha:0.65]
                : [NSColor colorWithWhite:0.25 alpha:0.65];
            [self addSubview:_minimizedGlyphView];
        }

        // Shadow host -> edge-to-edge clipped Retina window screenshot (ZERO gray well box!)
        NSRect thumbRect = NSMakeRect(0.0, 0.0, thumbSize.width, thumbSize.height);
        _thumbShadowHost = [[NSView alloc] initWithFrame:thumbRect];
        _thumbShadowHost.wantsLayer = YES;
        _thumbShadowHost.layer.masksToBounds = NO;
        _thumbShadowHost.layer.shadowColor = NSColor.blackColor.CGColor;
        _thumbShadowHost.layer.shadowOpacity = dark ? 0.42f : 0.22f;
        _thumbShadowHost.layer.shadowRadius = 9.0;
        _thumbShadowHost.layer.shadowOffset = CGSizeMake(0.0, -3.5);
        [self addSubview:_thumbShadowHost];

        _thumbClipView = [[NSView alloc] initWithFrame:_thumbShadowHost.bounds];
        _thumbClipView.wantsLayer = YES;
        _thumbClipView.layer.cornerRadius = 10.0;
        _thumbClipView.layer.cornerCurve = kCACornerCurveContinuous;
        _thumbClipView.layer.masksToBounds = YES;
        _thumbClipView.layer.borderWidth = 0.5;
        _thumbClipView.layer.borderColor = dark
            ? [NSColor colorWithWhite:1.0 alpha:0.16].CGColor
            : [NSColor colorWithWhite:0.0 alpha:0.14].CGColor;
        [_thumbShadowHost addSubview:_thumbClipView];

        _thumbImageView = [[NSImageView alloc] initWithFrame:_thumbClipView.bounds];
        _thumbImageView.imageScaling = NSImageScaleAxesIndependently;
        _thumbImageView.imageAlignment = NSImageAlignCenter;
        _thumbImageView.image = info.thumbnail ?: DKPreviewFallbackWindowCardImage(info.appIcon, thumbSize, dark);
        [_thumbClipView addSubview:_thumbImageView];

        NSString *badgeText = info.spaceBadge.length > 0
            ? info.spaceBadge
            : (info.minimized ? NSLocalizedString(@"Minimized", nil) : nil);
        if (badgeText.length > 0) {
            NSFont *bf = [NSFont systemFontOfSize:9.5 weight:NSFontWeightSemibold];
            NSSize bsz = [badgeText sizeWithAttributes:@{ NSFontAttributeName: bf }];
            CGFloat bw = MIN(thumbSize.width - 16.0, ceil(bsz.width) + 12.0);
            CGFloat bh = 16.0;
            NSView *pill = [[NSView alloc] initWithFrame:NSMakeRect(7.0, 7.0, bw, bh)];
            pill.wantsLayer = YES;
            pill.layer.cornerRadius = bh * 0.5;
            pill.layer.backgroundColor = [NSColor colorWithWhite:0.06 alpha:0.74].CGColor;
            pill.layer.borderWidth = 0.5;
            pill.layer.borderColor = [NSColor colorWithWhite:1.0 alpha:0.22].CGColor;
            NSTextField *bl = [NSTextField labelWithString:badgeText];
            bl.font = bf;
            bl.textColor = [NSColor colorWithWhite:0.97 alpha:0.95];
            bl.alignment = NSTextAlignmentCenter;
            bl.lineBreakMode = NSLineBreakByTruncatingTail;
            bl.frame = NSMakeRect(4.0, 1.5, MAX(8.0, bw - 8.0), 13.0);
            [pill addSubview:bl];
            [_thumbClipView addSubview:pill];
        }

        // Hover-only compact corner close pill tucked cleanly inside top-right of thumbnail
        __weak typeof(self) weakSelf = self;
        _closeButton = [[DKPreviewCloseButton alloc] initWithFrame:NSMakeRect(thumbSize.width - 27.0, thumbSize.height - 27.0, 20.0, 20.0)];
        _closeButton.alphaValue = 0.0;
        _closeButton.onPress = ^{
            __strong typeof(weakSelf) s = weakSelf;
            if (s && s.onClose) s.onClose(s.info);
        };
        [_thumbShadowHost addSubview:_closeButton];

        NSTrackingArea *ta = [[NSTrackingArea alloc] initWithRect:self.bounds
                                                          options:NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways | NSTrackingInVisibleRect
                                                            owner:self
                                                         userInfo:nil];
        [self addTrackingArea:ta];
    }
    return self;
}

- (void)updateThumbnailImage:(NSImage *)image {
    if (!image) return;
    self.info.thumbnail = image;
    [NSAnimationContext runAnimationGroup:^(NSAnimationContext *ctx) {
        ctx.duration = 0.14;
        self.thumbImageView.image = image;
    }];
}

- (void)mouseEntered:(NSEvent *)event {
    (void)event;
    self.cardHovered = YES;
    [NSCursor.pointingHandCursor set];
    [NSAnimationContext runAnimationGroup:^(NSAnimationContext *ctx) {
        ctx.duration = 0.12;
        self.closeButton.animator.alphaValue = 1.0;
    }];
    [CATransaction begin];
    [CATransaction setAnimationDuration:0.12];
    self.thumbShadowHost.layer.transform = CATransform3DMakeTranslation(0.0, 1.5, 0.0);
    self.thumbClipView.layer.borderWidth = 1.5;
    self.thumbClipView.layer.borderColor = self.dark
        ? [NSColor colorWithWhite:1.0 alpha:0.62].CGColor
        : [NSColor.controlAccentColor colorWithAlphaComponent:0.86].CGColor;
    [CATransaction commit];
}

- (void)mouseExited:(NSEvent *)event {
    (void)event;
    self.cardHovered = NO;
    [NSCursor.arrowCursor set];
    [NSAnimationContext runAnimationGroup:^(NSAnimationContext *ctx) {
        ctx.duration = 0.14;
        self.closeButton.animator.alphaValue = 0.0;
    }];
    [CATransaction begin];
    [CATransaction setAnimationDuration:0.14];
    self.thumbShadowHost.layer.transform = CATransform3DIdentity;
    self.thumbClipView.layer.borderWidth = 0.5;
    self.thumbClipView.layer.borderColor = self.dark
        ? [NSColor colorWithWhite:1.0 alpha:0.16].CGColor
        : [NSColor colorWithWhite:0.0 alpha:0.14].CGColor;
    [CATransaction commit];
}

- (void)mouseDown:(NSEvent *)event {
    NSPoint localInShadow = [self.thumbShadowHost convertPoint:event.locationInWindow fromView:nil];
    if (NSPointInRect(localInShadow, self.closeButton.frame)) {
        return; // handled by closeButton
    }
    if (self.onSelect) {
        self.onSelect(self.info);
    }
}

- (void)otherMouseUp:(NSEvent *)event {
    if (event.buttonNumber == 2 && self.onClose) {
        self.onClose(self.info);
        return;
    }
    [super otherMouseUp:event];
}

@end

#pragma mark - Tracking Strip Container

@interface DKPreviewStripRootView : NSView
@property (nonatomic, copy, nullable) void (^onEnter)(void);
@property (nonatomic, copy, nullable) void (^onExit)(void);
@end

@implementation DKPreviewStripRootView

- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    for (NSTrackingArea *ta in self.trackingAreas) {
        [self removeTrackingArea:ta];
    }
    NSTrackingArea *ta = [[NSTrackingArea alloc] initWithRect:self.bounds
                                                      options:NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways | NSTrackingInVisibleRect
                                                        owner:self
                                                     userInfo:nil];
    [self addTrackingArea:ta];
}

- (void)mouseEntered:(NSEvent *)event {
    (void)event;
    if (self.onEnter) self.onEnter();
}

- (void)mouseExited:(NSEvent *)event {
    (void)event;
    if (self.onExit) self.onExit();
}

@end

#pragma mark - DKWindowPreviewController

@interface DKWindowPreviewController ()
@property (nonatomic, assign, readwrite, getter=isVisible) BOOL visible;
@property (nonatomic, weak, readwrite, nullable) DKTile *activeTile;
@property (nonatomic, assign, readwrite) BOOL pointerInsidePreview;
@property (nonatomic, strong, nullable) NSPanel *panel;
@property (nonatomic, strong) NSMutableArray<DKPreviewWindowInfo *> *windows;
@property (nonatomic, strong) NSMutableDictionary<NSNumber *, DKPreviewCardView *> *cardByWindowID;
@property (nonatomic, assign) NSRect anchorRect;
@property (nonatomic, assign) DKOrientation orientation;
@property (nonatomic, strong, nullable) NSScreen *screen;
@property (nonatomic, strong) dispatch_queue_t captureQueue;
@property (nonatomic, assign) NSUInteger sessionToken;
@property (nonatomic, strong, nullable) id globalClickMonitor;
@property (nonatomic, strong, nullable) id localKeyMonitor;
@end

@implementation DKWindowPreviewController

- (instancetype)init {
    self = [super init];
    if (self) {
        _windows = [NSMutableArray array];
        _cardByWindowID = [NSMutableDictionary dictionary];
        _captureQueue = dispatch_queue_create("com.william.cove.window-preview-capture", DISPATCH_QUEUE_SERIAL);
    }
    return self;
}

- (void)dealloc {
    [self dismissAnimated:NO];
}

- (NSRect)panelFrame {
    return self.panel ? self.panel.frame : NSZeroRect;
}

- (NSUInteger)displayedCardCount {
    return self.windows.count;
}

#pragma mark - Window Enumeration

+ (NSArray<DKPreviewWindowInfo *> *)enumerateWindowsForPID:(pid_t)pid
                                                   appName:(NSString *)appName
                                                   appIcon:(nullable NSImage *)appIcon
                                           minimizeManager:(nullable DKWindowMinimizeManager *)minimizeManager {
    if (pid <= 0) return @[];

    NSMutableArray<DKPreviewWindowInfo *> *result = [NSMutableArray array];
    NSMutableSet<NSNumber *> *seenWIDs = [NSMutableSet set];
    NSMutableDictionary<NSNumber *, NSString *> *axTitleByWID = [NSMutableDictionary dictionary];
    NSMutableSet<NSNumber *> *axMinimizedWIDs = [NSMutableSet set];
    NSMutableArray<DKPreviewWindowInfo *> *axOnlyWindows = [NSMutableArray array];

    if (AXIsProcessTrusted()) {
        AXUIElementRef appEl = AXUIElementCreateApplication(pid);
        AXUIElementSetMessagingTimeout(appEl, 0.08f);
        CFTypeRef winsVal = NULL;
        if (AXUIElementCopyAttributeValue(appEl, kAXWindowsAttribute, &winsVal) == kAXErrorSuccess && winsVal) {
            if (CFGetTypeID(winsVal) == CFArrayGetTypeID()) {
                CFArrayRef arr = (CFArrayRef)winsVal;
                CFIndex n = MIN(CFArrayGetCount(arr), (CFIndex)12);
                for (CFIndex i = 0; i < n; ++i) {
                    AXUIElementRef w = (AXUIElementRef)CFArrayGetValueAtIndex(arr, i);
                    NSString *subrole = DKPreviewAXString(w, kAXSubroleAttribute);
                    if (subrole.length > 0 &&
                        ![subrole isEqualToString:@"AXStandardWindow"] &&
                        ![subrole isEqualToString:@"AXDialog"]) {
                        continue;
                    }
                    CGWindowID wid = DKPreviewWindowIDFromAX(w);
                    if (wid == kCGNullWindowID) continue;
                    NSString *title = DKPreviewAXString(w, kAXTitleAttribute);
                    if (title.length > 0) {
                        axTitleByWID[@(wid)] = title;
                    }
                    BOOL isMin = DKPreviewAXBool(w, kAXMinimizedAttribute);
                    if (isMin) {
                        [axMinimizedWIDs addObject:@(wid)];
                    }
                    DKPreviewWindowInfo *axInfo = [[DKPreviewWindowInfo alloc] init];
                    axInfo.windowID = wid;
                    axInfo.ownerPID = pid;
                    axInfo.title = title.length > 0 ? title : (appName ?: @"Window");
                    axInfo.appName = appName ?: @"";
                    axInfo.appIcon = appIcon;
                    axInfo.minimized = isMin;
                    [axOnlyWindows addObject:axInfo];
                }
            }
            CFRelease(winsVal);
        }
        CFRelease(appEl);
    }

    // Skip windows currently minimized/parked in Cove so they render with their cached pre-minimize
    // Retina snapshot + minimized badge and restore via Cove's Reverse Metal Genie on click!
    NSMutableSet<NSNumber *> *coveMinimizedWIDs = [NSMutableSet set];
    if (minimizeManager) {
        for (DKMinimizedWindowEntry *e in [minimizeManager entriesForPID:pid]) {
            [coveMinimizedWIDs addObject:@(e.windowID)];
        }
    }

    CFArrayRef cgList = CGWindowListCopyWindowInfo(
        kCGWindowListOptionOnScreenOnly | kCGWindowListExcludeDesktopElements,
        kCGNullWindowID
    );
    if (cgList) {
        NSArray<NSDictionary *> *cgWins = (__bridge NSArray<NSDictionary *> *)cgList;
        for (NSDictionary *w in cgWins) {
            if ([w[(id)kCGWindowOwnerPID] intValue] != pid) continue;
            if ([w[(id)kCGWindowLayer] integerValue] != 0) continue;
            if ([w[(id)kCGWindowAlpha] doubleValue] < 0.05) continue;
            CGRect r = CGRectZero;
            if (w[(id)kCGWindowBounds]) {
                CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)w[(id)kCGWindowBounds], &r);
            }
            if (r.size.width < 110.0 || r.size.height < 70.0) continue;

            CGWindowID wid = [w[(id)kCGWindowNumber] unsignedIntValue];
            if (wid == kCGNullWindowID || [seenWIDs containsObject:@(wid)] || [coveMinimizedWIDs containsObject:@(wid)]) continue;
            [seenWIDs addObject:@(wid)];

            NSString *cgName = w[(id)kCGWindowName];
            NSString *title = axTitleByWID[@(wid)];
            if (title.length == 0) title = cgName;
            if (title.length == 0) title = appName ?: @"Window";

            DKPreviewWindowInfo *info = [[DKPreviewWindowInfo alloc] init];
            info.windowID = wid;
            info.ownerPID = pid;
            info.title = title;
            info.appName = appName ?: @"";
            info.quartzBounds = r;
            info.minimized = [axMinimizedWIDs containsObject:@(wid)];
            info.appIcon = appIcon;
            [result addObject:info];
            if (result.count >= 8) break;
        }
        CFRelease(cgList);
    }

    if (minimizeManager && result.count < 8) {
        NSArray<DKMinimizedWindowEntry *> *minEntries = [minimizeManager entriesForPID:pid];
        for (DKMinimizedWindowEntry *e in minEntries) {
            if ([seenWIDs containsObject:@(e.windowID)]) continue;
            [seenWIDs addObject:@(e.windowID)];
            DKPreviewWindowInfo *info = [[DKPreviewWindowInfo alloc] init];
            info.windowID = e.windowID;
            info.ownerPID = pid;
            info.title = e.windowTitle.length > 0 ? e.windowTitle : (e.appName ?: appName ?: @"Window");
            info.appName = e.appName ?: appName ?: @"";
            info.quartzBounds = e.originalQuartzRect;
            info.minimized = YES;
            info.spaceBadge = NSLocalizedString(@"Minimized", nil);
            info.thumbnail = e.thumbnailImage;
            info.appIcon = e.appIcon ?: appIcon;
            [result addObject:info];
            if (result.count >= 16) break;
        }
    }

    for (DKPreviewWindowInfo *axInfo in axOnlyWindows) {
        if (result.count >= 16) break;
        if ([seenWIDs containsObject:@(axInfo.windowID)]) continue;
        [seenWIDs addObject:@(axInfo.windowID)];
        if (axInfo.minimized) axInfo.spaceBadge = NSLocalizedString(@"Minimized", nil);
        [result addObject:axInfo];
    }

    // Populate non-current Space pill badges ("Desktop 2", "Full Screen") via SkyLight
    NSMutableArray<NSNumber *> *nonMinWIDs = [NSMutableArray array];
    for (DKPreviewWindowInfo *info in result) {
        if (!info.minimized && info.windowID != kCGNullWindowID) {
            [nonMinWIDs addObject:@(info.windowID)];
        }
    }
    NSDictionary<NSNumber *, NSString *> *spaceBadges = DKPreviewSpaceBadgesForWindowIDs(nonMinWIDs);
    for (DKPreviewWindowInfo *info in result) {
        if (info.minimized) {
            info.spaceBadge = NSLocalizedString(@"Minimized", nil);
        } else if (spaceBadges[@(info.windowID)]) {
            info.spaceBadge = spaceBadges[@(info.windowID)];
        }
    }

    return result;
}

#pragma mark - Presentation & Layout

- (BOOL)isDarkAppearance {
    NSAppearance *app = NSApp.effectiveAppearance;
    return [[app bestMatchFromAppearancesWithNames:@[NSAppearanceNameDarkAqua, NSAppearanceNameAqua]]
            isEqualToString:NSAppearanceNameDarkAqua];
}

- (void)showPreviewForTile:(DKTile *)tile
          anchorScreenRect:(NSRect)tileScreenRect
               orientation:(DKOrientation)orientation
                    screen:(NSScreen *)screen
           minimizeManager:(nullable DKWindowMinimizeManager *)minimizeManager {
    if (!tile || !tile.running || tile.processPID <= 0) {
        [self dismissAnimated:YES];
        return;
    }
    NSArray<DKPreviewWindowInfo *> *wins = [DKWindowPreviewController enumerateWindowsForPID:tile.processPID
                                                                                     appName:tile.label ?: @""
                                                                                     appIcon:tile.icon
                                                                             minimizeManager:minimizeManager];
    if (wins.count == 0) {
        [self dismissAnimated:YES];
        return;
    }
    [self showPreviewForTile:tile anchorScreenRect:tileScreenRect orientation:orientation screen:screen windows:wins];
}

- (void)showPreviewForTile:(DKTile *)tile
          anchorScreenRect:(NSRect)tileScreenRect
               orientation:(DKOrientation)orientation
                    screen:(NSScreen *)screen
                   windows:(NSArray<DKPreviewWindowInfo *> *)windows {
    if (!tile || windows.count == 0 || !screen) {
        [self dismissAnimated:NO];
        return;
    }

    BOOL wasVisible = self.visible;
    self.sessionToken += 1;
    NSUInteger token = self.sessionToken;

    self.activeTile = tile;
    self.anchorRect = tileScreenRect;
    self.orientation = orientation;
    self.screen = screen;
    [self.windows setArray:windows];
    [self.cardByWindowID removeAllObjects];

    [self rebuildPanelAnimated:!wasVisible sessionToken:token];
    [self installMonitors];
    [self startAsyncThumbnailsForSession:token];

    if (!wasVisible) {
        self.visible = YES;
        if (self.onVisibilityChanged) self.onVisibilityChanged(YES);
    }
}

- (void)rebuildPanelAnimated:(BOOL)animateIn sessionToken:(NSUInteger)token {
    (void)token;
    NSUInteger count = self.windows.count;
    if (count == 0) {
        [self dismissAnimated:YES];
        return;
    }

    NSRect vf = self.screen.visibleFrame;
    CGFloat pad = 10.0;
    CGFloat gap = 10.0;
    CGFloat cardH = 140.0 + kDKPreviewHeaderGap + kDKPreviewHeaderH;

    NSMutableArray<NSValue *> *cardSizes = [NSMutableArray arrayWithCapacity:count];
    CGFloat totalContentW = 0.0;
    for (NSUInteger i = 0; i < count; ++i) {
        CGSize tsz = DKPreviewCardThumbnailSizeForInfo(self.windows[i]);
        [cardSizes addObject:[NSValue valueWithSize:tsz]];
        totalContentW += tsz.width;
        if (i + 1 < count) totalContentW += gap;
    }

    CGFloat maxAllowedW = MAX(240.0, floor(vf.size.width * 0.90));
    CGFloat visibleW = MIN(maxAllowedW - 2.0 * pad, totalContentW);
    BOOL scrollable = (totalContentW > visibleW + 1.0);
    CGFloat panelW = ceil(visibleW + 2.0 * pad);
    CGFloat panelH = ceil(cardH + 2.0 * pad);

    CGFloat x = 0.0, y = 0.0;
    CGFloat dockGap = 10.0;
    if (self.orientation == DKOrientationBottom) {
        x = round(NSMidX(self.anchorRect) - panelW * 0.5);
        y = round(NSMaxY(self.anchorRect) + dockGap);
    } else if (self.orientation == DKOrientationLeft) {
        x = round(NSMaxX(self.anchorRect) + dockGap);
        y = round(NSMidY(self.anchorRect) - panelH * 0.5);
    } else {
        x = round(NSMinX(self.anchorRect) - dockGap - panelW);
        y = round(NSMidY(self.anchorRect) - panelH * 0.5);
    }

    if (x < vf.origin.x + 12.0) x = vf.origin.x + 12.0;
    if (x + panelW > NSMaxX(vf) - 12.0) x = NSMaxX(vf) - 12.0 - panelW;
    if (y < vf.origin.y + 12.0) y = vf.origin.y + 12.0;
    if (y + panelH > NSMaxY(vf) - 12.0) y = NSMaxY(vf) - 12.0 - panelH;

    NSRect targetFrame = NSMakeRect(x, y, panelW, panelH);

    if (!self.panel) {
        NSPanel *p = [[NSPanel alloc] initWithContentRect:targetFrame
                                                styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
                                                  backing:NSBackingStoreBuffered
                                                    defer:NO];
        p.opaque = NO;
        p.backgroundColor = NSColor.clearColor;
        p.hasShadow = YES;
        p.level = kCGDockWindowLevel + 4;
        p.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces |
                               NSWindowCollectionBehaviorTransient |
                               NSWindowCollectionBehaviorFullScreenAuxiliary;
        self.panel = p;
    } else {
        [self.panel setFrame:targetFrame display:NO];
    }

    BOOL dark = [self isDarkAppearance];
    self.panel.appearance = [NSAppearance appearanceNamed:dark ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua];
    DKPreviewStripRootView *root = [[DKPreviewStripRootView alloc] initWithFrame:NSMakeRect(0, 0, panelW, panelH)];
    root.wantsLayer = YES;
    root.layer.masksToBounds = NO;
    __weak typeof(self) weakSelf = self;
    root.onEnter = ^{
        __strong typeof(weakSelf) s = weakSelf;
        if (!s) return;
        s.pointerInsidePreview = YES;
        if (s.onPointerEntered) s.onPointerEntered();
    };
    root.onExit = ^{
        __strong typeof(weakSelf) s = weakSelf;
        if (!s) return;
        s.pointerInsidePreview = NO;
        if (s.onPointerExited) s.onPointerExited();
    };

    // Single crisp native macOS frosted glass surface (deep obsidian Menu vibrancy in Dark Mode,
    // airy Popover vibrancy in Light Mode — zero wavy warping, zero nested gray boxes)
    NSVisualEffectView *bg = [[NSVisualEffectView alloc] initWithFrame:root.bounds];
    bg.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    bg.material = dark ? NSVisualEffectMaterialMenu : NSVisualEffectMaterialPopover;
    bg.blendingMode = NSVisualEffectBlendingModeBehindWindow;
    bg.state = NSVisualEffectStateActive;
    bg.wantsLayer = YES;
    bg.layer.cornerRadius = 16.0;
    bg.layer.cornerCurve = kCACornerCurveContinuous;
    bg.layer.masksToBounds = YES;
    bg.layer.borderWidth = 0.5;
    bg.layer.borderColor = dark
        ? [NSColor colorWithWhite:1.0 alpha:0.15].CGColor
        : [NSColor colorWithWhite:0.0 alpha:0.10].CGColor;
    [root addSubview:bg];

    NSView *cardsHost = nil;
    if (scrollable) {
        DKPreviewHorizontalScrollView *sv = [[DKPreviewHorizontalScrollView alloc] initWithFrame:NSMakeRect(pad, pad, visibleW, cardH)];
        sv.drawsBackground = NO;
        sv.hasHorizontalScroller = NO;
        sv.hasVerticalScroller = NO;
        sv.horizontalScrollElasticity = NSScrollElasticityAllowed;
        sv.verticalScrollElasticity = NSScrollElasticityNone;
        NSView *doc = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, totalContentW, cardH)];
        sv.documentView = doc;
        [root addSubview:sv positioned:NSWindowAbove relativeTo:bg];
        cardsHost = doc;
    } else {
        NSView *holder = [[NSView alloc] initWithFrame:NSMakeRect(pad, pad, totalContentW, cardH)];
        holder.wantsLayer = YES;
        holder.layer.masksToBounds = NO;
        [root addSubview:holder positioned:NSWindowAbove relativeTo:bg];
        cardsHost = holder;
    }

    [self.cardByWindowID removeAllObjects];
    CGFloat cursorX = 0.0;
    for (NSUInteger i = 0; i < count; ++i) {
        DKPreviewWindowInfo *info = self.windows[i];
        CGSize tsz = [cardSizes[i] sizeValue];
        DKPreviewCardView *card = [[DKPreviewCardView alloc] initWithInfo:info thumbSize:tsz dark:dark];
        card.frame = NSMakeRect(cursorX, 0.0, card.frame.size.width, card.frame.size.height);
        cursorX += card.frame.size.width + gap;
        card.onSelect = ^(DKPreviewWindowInfo *selected) {
            [weakSelf activateWindowInfo:selected];
        };
        card.onClose = ^(DKPreviewWindowInfo *closing) {
            [weakSelf closeWindowInfo:closing];
        };
        [cardsHost addSubview:card];
        self.cardByWindowID[@(info.windowID)] = card;
    }

    self.panel.contentView = root;

    BOOL reduceMotion = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
    if (animateIn && !reduceMotion) {
        NSRect startFrame = targetFrame;
        if (self.orientation == DKOrientationBottom) startFrame.origin.y -= 6.0;
        else if (self.orientation == DKOrientationLeft) startFrame.origin.x -= 6.0;
        else startFrame.origin.x += 6.0;

        self.panel.alphaValue = 0.0;
        [self.panel setFrame:startFrame display:NO];
        [self.panel orderFrontRegardless];
        [NSAnimationContext runAnimationGroup:^(NSAnimationContext *ctx) {
            ctx.duration = 0.15;
            ctx.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
            self.panel.animator.alphaValue = 1.0;
            [self.panel.animator setFrame:targetFrame display:YES];
        }];
    } else {
        self.panel.alphaValue = 1.0;
        [self.panel setFrame:targetFrame display:YES];
        [self.panel orderFrontRegardless];
    }
}

- (void)startAsyncThumbnailsForSession:(NSUInteger)token {
    if (!CGPreflightScreenCaptureAccess()) {
        return;
    }
    NSArray<DKPreviewWindowInfo *> *snapshotList = [self.windows copy];
    __weak typeof(self) weakSelf = self;
    dispatch_async(self.captureQueue, ^{
        for (DKPreviewWindowInfo *info in snapshotList) {
            if (info.thumbnail != nil || info.windowID == kCGNullWindowID) continue;
            __strong typeof(weakSelf) s = weakSelf;
            if (!s) return;
            CGImageRef cg = [DKGenieOverlayController copyWindowSnapshotForWindowID:info.windowID];
            if (!cg) continue;
            NSImage *thumb = DKPreviewDownscaleCGImage(cg, 560.0, 320.0);
            CGImageRelease(cg);
            if (!thumb) continue;
            CGWindowID wid = info.windowID;
            dispatch_async(dispatch_get_main_queue(), ^{
                __strong typeof(weakSelf) ms = weakSelf;
                if (!ms || !ms.visible || ms.sessionToken != token) return;
                DKPreviewCardView *card = ms.cardByWindowID[@(wid)];
                [card updateThumbnailImage:thumb];
            });
        }
    });
}

#pragma mark - Window Actions (Focus Exact Window / Close Exact Window)

- (void)activateWindowInfo:(DKPreviewWindowInfo *)info {
    if (!info) return;
    [self dismissAnimated:NO];

    if (info.minimized && self.onRestoreMinimizedWindow) {
        if (self.onRestoreMinimizedWindow(info.windowID)) {
            return;
        }
    }

    pid_t pid = info.ownerPID;
    CGWindowID targetWID = info.windowID;
    if (pid <= 0) return;

    NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
    if (app.isHidden) {
        [app unhide];
    }
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    [app activateWithOptions:NSApplicationActivateIgnoringOtherApps];
#pragma clang diagnostic pop

    if (AXIsProcessTrusted()) {
        AXUIElementRef appEl = AXUIElementCreateApplication(pid);
        AXUIElementSetMessagingTimeout(appEl, 0.2f);
        AXUIElementSetAttributeValue(appEl, kAXFrontmostAttribute, kCFBooleanTrue);

        CFTypeRef winsVal = NULL;
        if (AXUIElementCopyAttributeValue(appEl, kAXWindowsAttribute, &winsVal) == kAXErrorSuccess && winsVal) {
            if (CFGetTypeID(winsVal) == CFArrayGetTypeID()) {
                CFArrayRef arr = (CFArrayRef)winsVal;
                CFIndex n = CFArrayGetCount(arr);
                for (CFIndex i = 0; i < n; ++i) {
                    AXUIElementRef w = (AXUIElementRef)CFArrayGetValueAtIndex(arr, i);
                    if (DKPreviewWindowIDFromAX(w) == targetWID) {
                        if (DKPreviewAXBool(w, kAXMinimizedAttribute)) {
                            AXUIElementSetAttributeValue(w, kAXMinimizedAttribute, kCFBooleanFalse);
                        }
                        AXUIElementSetAttributeValue(w, kAXMainAttribute, kCFBooleanTrue);
                        AXUIElementPerformAction(w, kAXRaiseAction);
                        break;
                    }
                }
            }
            CFRelease(winsVal);
        }
        CFRelease(appEl);
    }
}

- (void)closeWindowInfo:(DKPreviewWindowInfo *)info {
    if (!info) return;
    pid_t pid = info.ownerPID;
    CGWindowID targetWID = info.windowID;

    if (pid > 0 && AXIsProcessTrusted()) {
        AXUIElementRef appEl = AXUIElementCreateApplication(pid);
        AXUIElementSetMessagingTimeout(appEl, 0.2f);
        CFTypeRef winsVal = NULL;
        if (AXUIElementCopyAttributeValue(appEl, kAXWindowsAttribute, &winsVal) == kAXErrorSuccess && winsVal) {
            if (CFGetTypeID(winsVal) == CFArrayGetTypeID()) {
                CFArrayRef arr = (CFArrayRef)winsVal;
                CFIndex n = CFArrayGetCount(arr);
                for (CFIndex i = 0; i < n; ++i) {
                    AXUIElementRef w = (AXUIElementRef)CFArrayGetValueAtIndex(arr, i);
                    if (DKPreviewWindowIDFromAX(w) == targetWID) {
                        CFTypeRef closeBtn = NULL;
                        if (AXUIElementCopyAttributeValue(w, kAXCloseButtonAttribute, &closeBtn) == kAXErrorSuccess && closeBtn) {
                            AXUIElementPerformAction((AXUIElementRef)closeBtn, kAXPressAction);
                            CFRelease(closeBtn);
                        }
                        break;
                    }
                }
            }
            CFRelease(winsVal);
        }
        CFRelease(appEl);
    }

    if (info.minimized && self.onCloseMinimizedWindow) {
        self.onCloseMinimizedWindow(targetWID);
    }

    NSUInteger idx = [self.windows indexOfObjectPassingTest:^BOOL(DKPreviewWindowInfo *obj, NSUInteger i, BOOL *stop) {
        (void)i; (void)stop;
        return obj.windowID == targetWID;
    }];
    if (idx != NSNotFound) {
        [self.windows removeObjectAtIndex:idx];
    }
    if (self.windows.count == 0) {
        [self dismissAnimated:YES];
    } else {
        [self rebuildPanelAnimated:NO sessionToken:self.sessionToken];
    }
}

#pragma mark - Pointer Bridge & Dismiss

- (BOOL)containsOrBridgesScreenPoint:(NSPoint)screenPt {
    if (!self.visible || !self.panel) return NO;
    NSRect pf = self.panel.frame;
    if (NSPointInRect(screenPt, NSInsetRect(pf, -10.0, -10.0))) {
        return YES;
    }
    NSRect bridge = NSUnionRect(self.anchorRect, pf);
    if (self.orientation == DKOrientationBottom) {
        CGFloat minX = MIN(NSMinX(self.anchorRect), NSMinX(pf)) - 12.0;
        CGFloat maxX = MAX(NSMaxX(self.anchorRect), NSMaxX(pf)) + 12.0;
        bridge = NSMakeRect(minX, NSMinY(self.anchorRect), maxX - minX, NSMaxY(pf) - NSMinY(self.anchorRect));
    } else {
        bridge = NSInsetRect(bridge, -10.0, -10.0);
    }
    return NSPointInRect(screenPt, bridge);
}

- (void)installMonitors {
    if (self.globalClickMonitor) return;
    __weak typeof(self) weakSelf = self;
    self.globalClickMonitor = [NSEvent addGlobalMonitorForEventsMatchingMask:NSEventMaskLeftMouseDown | NSEventMaskRightMouseDown
                                                                     handler:^(NSEvent *event) {
        (void)event;
        __strong typeof(weakSelf) s = weakSelf;
        if (!s || !s.visible) return;
        NSPoint loc = NSEvent.mouseLocation;
        if (!s.panel || !NSPointInRect(loc, s.panel.frame)) {
            [s dismissAnimated:YES];
        }
    }];
    self.localKeyMonitor = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown
                                                                 handler:^NSEvent * _Nullable(NSEvent *event) {
        if (event.keyCode == 53) { // Escape
            [weakSelf dismissAnimated:YES];
            return nil;
        }
        return event;
    }];
}

- (void)removeMonitors {
    if (self.globalClickMonitor) {
        [NSEvent removeMonitor:self.globalClickMonitor];
        self.globalClickMonitor = nil;
    }
    if (self.localKeyMonitor) {
        [NSEvent removeMonitor:self.localKeyMonitor];
        self.localKeyMonitor = nil;
    }
}

- (void)dismiss {
    [self dismissAnimated:NO];
}

- (void)dismissAnimated:(BOOL)animated {
    BOOL wasVisible = self.visible;
    self.sessionToken += 1;
    [self removeMonitors];
    self.pointerInsidePreview = NO;
    self.activeTile = nil;
    self.visible = NO;
    [self.windows removeAllObjects];
    [self.cardByWindowID removeAllObjects];

    NSPanel *p = self.panel;
    self.panel = nil;

    if (p) {
        BOOL reduceMotion = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
        if (animated && !reduceMotion && wasVisible) {
            [NSAnimationContext runAnimationGroup:^(NSAnimationContext *ctx) {
                ctx.duration = 0.13;
                ctx.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseIn];
                p.animator.alphaValue = 0.0;
            } completionHandler:^{
                [p orderOut:nil];
            }];
        } else {
            [p orderOut:nil];
        }
    }

    if (wasVisible && self.onVisibilityChanged) {
        self.onVisibilityChanged(NO);
    }
}

@end
