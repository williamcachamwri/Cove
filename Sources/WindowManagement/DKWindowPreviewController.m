#import "DKWindowPreviewController.h"
#import "DKGenieOverlayController.h"
#import "DKGlassFloorView.h"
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

#pragma mark - Horizontal ScrollView (Hidden Scrollers + Vertical-to-Horizontal Wheel + Edge Fade)

@interface DKPreviewHorizontalScrollView : NSScrollView
@property (nonatomic, strong) CAGradientLayer *edgeFadeMask;
@property (nonatomic, assign) BOOL fadeLeft;
@property (nonatomic, assign) BOOL fadeRight;
- (void)updateEdgeFadeMask;
@end

@implementation DKPreviewHorizontalScrollView

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        self.wantsLayer = YES;
        _edgeFadeMask = [CAGradientLayer layer];
        _edgeFadeMask.startPoint = CGPointMake(0.0, 0.5);
        _edgeFadeMask.endPoint = CGPointMake(1.0, 0.5);
        _edgeFadeMask.actions = @{ @"bounds": NSNull.null, @"position": NSNull.null, @"frame": NSNull.null, @"locations": NSNull.null, @"colors": NSNull.null };
        self.contentView.postsBoundsChangedNotifications = YES;
        [NSNotificationCenter.defaultCenter addObserver:self
                                               selector:@selector(clipBoundsDidChange:)
                                                   name:NSViewBoundsDidChangeNotification
                                                 object:self.contentView];
    }
    return self;
}

- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];
}

- (void)clipBoundsDidChange:(NSNotification *)note {
    (void)note;
    [self updateEdgeFadeMask];
}

- (void)layout {
    [super layout];
    [self updateEdgeFadeMask];
}

- (void)updateEdgeFadeMask {
    NSClipView *clip = self.contentView;
    NSView *doc = self.documentView;
    if (!clip || !doc || self.bounds.size.width < 12.0) return;

    CGFloat maxX = MAX(0.0, doc.frame.size.width - clip.bounds.size.width);
    if (maxX <= 1.0) {
        if (self.layer.mask != nil) self.layer.mask = nil;
        return;
    }

    CGFloat curX = clip.bounds.origin.x;
    BOOL needLeft = (curX > 2.0);
    BOOL needRight = (curX < maxX - 2.0);
    CGFloat fadeFrac = MIN(0.12, 18.0 / MAX(1.0, self.bounds.size.width));

    self.edgeFadeMask.frame = self.bounds;
    if (!needLeft && !needRight) {
        if (self.layer.mask != nil) self.layer.mask = nil;
        return;
    }
    CGColorRef clearC = [NSColor colorWithWhite:1.0 alpha:0.0].CGColor;
    CGColorRef solidC = [NSColor colorWithWhite:1.0 alpha:1.0].CGColor;
    if (needLeft && needRight) {
        self.edgeFadeMask.colors = @[(__bridge id)clearC, (__bridge id)solidC, (__bridge id)solidC, (__bridge id)clearC];
        self.edgeFadeMask.locations = @[@0.0, @(fadeFrac), @(1.0 - fadeFrac), @1.0];
    } else if (needLeft) {
        self.edgeFadeMask.colors = @[(__bridge id)clearC, (__bridge id)solidC, (__bridge id)solidC];
        self.edgeFadeMask.locations = @[@0.0, @(fadeFrac), @1.0];
    } else {
        self.edgeFadeMask.colors = @[(__bridge id)solidC, (__bridge id)solidC, (__bridge id)clearC];
        self.edgeFadeMask.locations = @[@0.0, @(1.0 - fadeFrac), @1.0];
    }
    if (self.layer.mask != self.edgeFadeMask) {
        self.layer.mask = self.edgeFadeMask;
    }
}

- (void)scrollWheel:(NSEvent *)event {
    if (event.hasPreciseScrollingDeltas) {
        if (fabs(event.scrollingDeltaX) >= fabs(event.scrollingDeltaY)) {
            [super scrollWheel:event];
            [self updateEdgeFadeMask];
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
                [self updateEdgeFadeMask];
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
            [self updateEdgeFadeMask];
            return;
        }
    }
    [super scrollWheel:event];
    [self updateEdgeFadeMask];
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

static const CGFloat DKPreviewHeight = 140;
static const CGFloat DKPreviewInset = 5;
static const CGFloat DKPreviewRadius = 9;

static CGSize DKPreviewCardThumbnailSizeForInfo(DKPreviewWindowInfo *info, BOOL single) {
    const CGFloat targetH = DKPreviewHeight;
    CGFloat aspect = 1.58; // classic MacBook 16:10 default
    if (info.thumbnail && info.thumbnail.size.width > 10.0 && info.thumbnail.size.height > 10.0) {
        aspect = info.thumbnail.size.width / info.thumbnail.size.height;
    } else if (info.quartzBounds.size.width > 40.0 && info.quartzBounds.size.height > 40.0) {
        aspect = info.quartzBounds.size.width / info.quartzBounds.size.height;
    }
    CGFloat w = round(targetH * aspect);
    if (single && w > 264) return CGSizeMake(264, MAX(64, round(264 / aspect)));
    w = MAX(96.0, MIN(264.0, w));
    return CGSizeMake(w, targetH);
}

@implementation DKPreviewWindowInfo
@end

#pragma mark - Window preview

// The Dock icon already identifies the app. Reserve a caption only when it
// distinguishes windows or conveys information that the snapshot cannot.
static BOOL DKNeedsCaption(DKPreviewWindowInfo *info) {
    return info.minimized || info.spaceBadge.length ||
        (info.title.length && ![info.title isEqualToString:info.appName]);
}

@interface DKPreviewClosePillButton : NSButton
@property (nonatomic, assign) BOOL pointerHovering;
@end

@implementation DKPreviewClosePillButton

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        self.bordered = NO;
        self.imagePosition = NSImageOnly;
        self.wantsLayer = YES;
        self.layer.cornerRadius = frameRect.size.height * 0.5;
        self.layer.borderWidth = 0.5;
        self.layer.shadowColor = NSColor.blackColor.CGColor;
        self.layer.shadowOpacity = 0.28f;
        self.layer.shadowRadius = 3.5;
        self.layer.shadowOffset = CGSizeMake(0.0, -1.0);
        [self updateVisualStyle];
        [self addTrackingArea:[[NSTrackingArea alloc] initWithRect:self.bounds
            options:NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways | NSTrackingInVisibleRect
            owner:self userInfo:nil]];
    }
    return self;
}

- (void)updateVisualStyle {
    if (self.pointerHovering) {
        self.layer.backgroundColor = [NSColor colorWithSRGBRed:1.0 green:0.23 blue:0.19 alpha:0.94].CGColor;
        self.layer.borderColor = [NSColor colorWithWhite:1.0 alpha:0.30].CGColor;
    } else {
        self.layer.backgroundColor = [NSColor colorWithWhite:0.10 alpha:0.68].CGColor;
        self.layer.borderColor = [NSColor colorWithWhite:1.0 alpha:0.22].CGColor;
    }
}

- (void)mouseEntered:(NSEvent *)event {
    (void)event;
    self.pointerHovering = YES;
    [self updateVisualStyle];
}

- (void)mouseExited:(NSEvent *)event {
    (void)event;
    self.pointerHovering = NO;
    [self updateVisualStyle];
}

@end

@interface DKPreviewCardView : NSView
@property (nonatomic, strong) DKPreviewWindowInfo *info;
@property (nonatomic, strong) NSImageView *thumbImageView;
@property (nonatomic, strong) CALayer *thumbRimLayer;
@property (nonatomic, strong, nullable) NSTextField *captionField;
@property (nonatomic, assign) NSRect snapshotFrame;
@property (nonatomic, assign) BOOL darkAppearance;
@property (nonatomic, assign) BOOL cardHovered;
@property (nonatomic, strong) DKPreviewClosePillButton *closeButton;
@property (nonatomic, copy, nullable) void (^onSelect)(DKPreviewWindowInfo *info);
@property (nonatomic, copy, nullable) void (^onClose)(DKPreviewWindowInfo *info);
@end

@implementation DKPreviewCardView

- (instancetype)initWithInfo:(DKPreviewWindowInfo *)info
                   thumbSize:(CGSize)size
               captionHeight:(CGFloat)caption
              darkAppearance:(BOOL)dark {
    self = [super initWithFrame:NSMakeRect(0, 0, size.width, size.height + caption)];
    if (!self) return nil;
    _info = info;
    _darkAppearance = dark;
    self.wantsLayer = YES;
    NSString *title = info.title.length ? info.title : (info.appName ?: @"Window");
    NSMutableArray<NSString *> *parts = [NSMutableArray arrayWithObject:title];
    if (info.minimized) [parts addObject:NSLocalizedString(@"Minimized", nil)];
    if (info.spaceBadge.length && ![parts containsObject:info.spaceBadge]) [parts addObject:info.spaceBadge];
    NSString *label = [parts componentsJoinedByString:@" · "];
    self.accessibilityLabel = label;
    if (caption > 0) {
        NSTextField *text = [NSTextField labelWithString:label];
        text.font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize weight:NSFontWeightMedium];
        text.textColor = dark ? [NSColor colorWithWhite:1.0 alpha:0.86] : [NSColor colorWithWhite:0.08 alpha:0.84];
        text.alignment = NSTextAlignmentCenter;
        text.lineBreakMode = NSLineBreakByTruncatingMiddle;
        text.maximumNumberOfLines = 1;
        text.frame = NSMakeRect(4, 1, size.width - 8, caption - 5);
        [self addSubview:text];
        _captionField = text;
    }

    NSRect frame = NSMakeRect(0, caption, size.width, size.height);
    _snapshotFrame = frame;
    _thumbImageView = [[NSImageView alloc] initWithFrame:frame];
    _thumbImageView.wantsLayer = YES;
    _thumbImageView.layer.cornerCurve = kCACornerCurveContinuous;
    _thumbImageView.layer.cornerRadius = DKPreviewRadius;
    _thumbImageView.layer.masksToBounds = YES;
    _thumbImageView.imageAlignment = NSImageAlignCenter;
    _thumbImageView.imageScaling = NSImageScaleProportionallyUpOrDown;
    _thumbImageView.accessibilityLabel = label;
    [self addSubview:_thumbImageView];

    // Crisp hairline rim + hover focus highlight overlay (prevents Dark Mode windows melting into dark glass)
    _thumbRimLayer = [CALayer layer];
    _thumbRimLayer.frame = NSRectToCGRect(frame);
    _thumbRimLayer.cornerCurve = kCACornerCurveContinuous;
    _thumbRimLayer.cornerRadius = DKPreviewRadius;
    _thumbRimLayer.backgroundColor = NSColor.clearColor.CGColor;
    [self.layer addSublayer:_thumbRimLayer];

    if (info.thumbnail) {
        [self updateThumbnailImage:info.thumbnail];
    } else {
        // Capture may be delayed or unavailable. Keep the placeholder honest.
        _thumbImageView.frame = NSMakeRect(NSMidX(frame) - 22, NSMidY(frame) - 22, 44, 44);
        _thumbImageView.image = info.appIcon ?: [NSImage imageWithSystemSymbolName:@"macwindow" accessibilityDescription:title];
    }
    [self applyBorderAndHoverStyle];

    // Top-right close pill: avoids colliding with the window thumbnail's top-left traffic lights
    NSImage *glyph = [NSImage imageWithSystemSymbolName:@"xmark" accessibilityDescription:@"Close Window"];
    _closeButton = [[DKPreviewClosePillButton alloc] initWithFrame:NSMakeRect(NSMaxX(frame) - 25.0, NSMaxY(frame) - 25.0, 20.0, 20.0)];
    _closeButton.image = glyph;
    _closeButton.target = self;
    _closeButton.action = @selector(closePreviewWindow:);
    _closeButton.symbolConfiguration = [NSImageSymbolConfiguration configurationWithPointSize:9.5 weight:NSFontWeightBold];
    _closeButton.contentTintColor = NSColor.whiteColor;
    _closeButton.alphaValue = 0;
    [self addSubview:_closeButton];
    [self addTrackingArea:[[NSTrackingArea alloc] initWithRect:self.bounds
        options:NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways | NSTrackingInVisibleRect
        owner:self userInfo:nil]];
    return self;
}

- (void)applyBorderAndHoverStyle {
    BOOL hasSnapshot = (self.info.thumbnail != nil);
    if (self.cardHovered) {
        self.thumbRimLayer.borderWidth = 1.5;
        self.thumbRimLayer.borderColor = self.darkAppearance
            ? [NSColor colorWithWhite:1.0 alpha:0.56].CGColor
            : [NSColor colorWithWhite:0.08 alpha:0.34].CGColor;
        self.thumbRimLayer.backgroundColor = self.darkAppearance
            ? [NSColor colorWithWhite:1.0 alpha:0.045].CGColor
            : [NSColor colorWithWhite:1.0 alpha:0.08].CGColor;
        self.captionField.textColor = self.darkAppearance
            ? [NSColor colorWithWhite:1.0 alpha:0.98]
            : [NSColor colorWithWhite:0.04 alpha:0.96];
    } else {
        self.thumbRimLayer.borderWidth = hasSnapshot ? 0.5 : 0.0;
        self.thumbRimLayer.borderColor = self.darkAppearance
            ? [NSColor colorWithWhite:1.0 alpha:0.18].CGColor
            : [NSColor colorWithWhite:0.0 alpha:0.11].CGColor;
        self.thumbRimLayer.backgroundColor = NSColor.clearColor.CGColor;
        self.captionField.textColor = self.darkAppearance
            ? [NSColor colorWithWhite:1.0 alpha:0.84]
            : [NSColor colorWithWhite:0.08 alpha:0.82];
    }
}

- (void)updateThumbnailImage:(NSImage *)image {
    if (!image) return;
    self.info.thumbnail = image;
    self.thumbImageView.frame = self.snapshotFrame;
    self.thumbImageView.image = image;
    [self applyBorderAndHoverStyle];
}

- (void)setHovered:(BOOL)hovered {
    self.cardHovered = hovered;
    [CATransaction begin];
    [CATransaction setAnimationDuration:NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion ? 0.0 : 0.12];
    [self applyBorderAndHoverStyle];
    [CATransaction commit];
    [NSAnimationContext runAnimationGroup:^(NSAnimationContext *ctx) {
        ctx.duration = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion ? 0 : 0.12;
        self.closeButton.animator.alphaValue = hovered ? 1 : 0;
    }];
}

- (void)mouseEntered:(NSEvent *)event { (void)event; [self setHovered:YES]; }
- (void)mouseExited:(NSEvent *)event { (void)event; [self setHovered:NO]; }
- (void)closePreviewWindow:(id)sender {
    (void)sender;
    if (self.onClose) self.onClose(self.info);
}

- (void)mouseDown:(NSEvent *)event {
    (void)event;
    if (self.onSelect) self.onSelect(self.info);
}

- (void)otherMouseUp:(NSEvent *)event {
    if (event.buttonNumber == 2) { // Middle-click closes previewed window immediately
        if (self.onClose) self.onClose(self.info);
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

    // Populate non-current Space labels ("Desktop 2", "Full Screen") via SkyLight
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
    CGFloat pad = DKPreviewInset;
    CGFloat gap = 6;
    CGFloat caption = count > 1 || DKNeedsCaption(self.windows.firstObject) ? 21 : 0;
    CGFloat cardH = DKPreviewHeight + caption;

    NSMutableArray<NSValue *> *cardSizes = [NSMutableArray arrayWithCapacity:count];
    CGFloat totalContentW = 0.0;
    for (NSUInteger i = 0; i < count; ++i) {
        CGSize tsz = DKPreviewCardThumbnailSizeForInfo(self.windows[i], count == 1);
        if (count == 1) cardH = tsz.height + caption;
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

    CGFloat outerRadius = DKPreviewRadius + pad;
    DKGlassFloorView *glassBg = [[DKGlassFloorView alloc] initWithFrame:root.bounds];
    glassBg.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    glassBg.glassStyle = DKGlassStyleLiquidSquircle;
    glassBg.darkAppearance = dark;
    glassBg.cornerRadius = outerRadius;
    [root addSubview:glassBg];

    NSView *overlay = [[NSView alloc] initWithFrame:root.bounds];
    overlay.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    overlay.wantsLayer = YES;
    overlay.layer.cornerRadius = outerRadius;
    overlay.layer.cornerCurve = kCACornerCurveContinuous;
    overlay.layer.masksToBounds = YES;
    overlay.layer.backgroundColor = NSColor.clearColor.CGColor;
    if (NSWorkspace.sharedWorkspace.accessibilityDisplayShouldIncreaseContrast) {
        overlay.layer.borderWidth = 1;
        overlay.layer.borderColor = NSColor.separatorColor.CGColor;
    }
    [root addSubview:overlay positioned:NSWindowAbove relativeTo:glassBg];

    NSView *cardsHost = nil;
    DKPreviewHorizontalScrollView *scrollView = nil;
    if (scrollable) {
        DKPreviewHorizontalScrollView *sv = [[DKPreviewHorizontalScrollView alloc] initWithFrame:NSMakeRect(pad, pad, visibleW, cardH)];
        sv.drawsBackground = NO;
        sv.hasHorizontalScroller = NO;
        sv.hasVerticalScroller = NO;
        sv.horizontalScrollElasticity = NSScrollElasticityAllowed;
        sv.verticalScrollElasticity = NSScrollElasticityNone;
        NSView *doc = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, totalContentW, cardH)];
        sv.documentView = doc;
        [overlay addSubview:sv];
        cardsHost = doc;
        scrollView = sv;
    } else {
        NSView *holder = [[NSView alloc] initWithFrame:NSMakeRect(pad, pad, totalContentW, cardH)];
        holder.wantsLayer = YES;
        holder.layer.masksToBounds = NO;
        [overlay addSubview:holder];
        cardsHost = holder;
    }

    [self.cardByWindowID removeAllObjects];
    CGFloat cursorX = 0.0;
    for (NSUInteger i = 0; i < count; ++i) {
        DKPreviewWindowInfo *info = self.windows[i];
        CGSize tsz = [cardSizes[i] sizeValue];
        DKPreviewCardView *card = [[DKPreviewCardView alloc] initWithInfo:info
                                                                thumbSize:tsz
                                                            captionHeight:caption
                                                           darkAppearance:dark];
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
    [scrollView updateEdgeFadeMask];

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
