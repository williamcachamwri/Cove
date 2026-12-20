#import "DKWindowPreviewController.h"
#import "DKGlassFloorView.h"
#import "DKGenieOverlayController.h"
#import <ApplicationServices/ApplicationServices.h>
#import <QuartzCore/QuartzCore.h>
#import <dlfcn.h>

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

static NSImage *DKPreviewFallbackWindowCardImage(NSImage * _Nullable appIcon, BOOL dark) {
    NSSize sz = NSMakeSize(192.0, 108.0);
    NSImage *img = [NSImage imageWithSize:sz flipped:NO drawingHandler:^BOOL(NSRect dstRect) {
        NSBezierPath *bg = [NSBezierPath bezierPathWithRoundedRect:dstRect xRadius:8.0 yRadius:8.0];
        if (dark) {
            [[NSColor colorWithCalibratedWhite:0.15 alpha:0.92] setFill];
        } else {
            [[NSColor colorWithCalibratedWhite:0.96 alpha:0.94] setFill];
        }
        [bg fill];

        // Subtle miniature macOS titlebar strip with 3 traffic dots
        NSRect barRect = NSMakeRect(0, dstRect.size.height - 18.0, dstRect.size.width, 18.0);
        if (dark) {
            [[NSColor colorWithCalibratedWhite:1.0 alpha:0.06] setFill];
        } else {
            [[NSColor colorWithCalibratedWhite:0.0 alpha:0.045] setFill];
        }
        NSRectFillUsingOperation(barRect, NSCompositingOperationSourceOver);

        NSColor *dots[3] = {
            [NSColor colorWithCalibratedRed:1.0 green:0.37 blue:0.34 alpha:0.75],
            [NSColor colorWithCalibratedRed:1.0 green:0.74 blue:0.18 alpha:0.75],
            [NSColor colorWithCalibratedRed:0.16 green:0.79 blue:0.25 alpha:0.75],
        };
        for (int i = 0; i < 3; ++i) {
            [dots[i] setFill];
            [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(8.0 + i * 9.0, dstRect.size.height - 12.0, 5.5, 5.5)] fill];
        }

        if (appIcon) {
            CGFloat icSz = 42.0;
            NSRect icRect = NSMakeRect((dstRect.size.width - icSz) * 0.5,
                                       (dstRect.size.height - 18.0 - icSz) * 0.5,
                                       icSz, icSz);
            [appIcon drawInRect:icRect fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:0.94];
        }
        return YES;
    }];
    return img;
}

@implementation DKPreviewWindowInfo
@end

#pragma mark - Close Circle Button

@interface DKPreviewCloseButton : NSView
@property (nonatomic, assign) BOOL hovered;
@property (nonatomic, assign) BOOL dark;
@property (nonatomic, copy, nullable) void (^onPress)(void);
@property (nonatomic, strong) NSImageView *glyphView;
@end

@implementation DKPreviewCloseButton

- (instancetype)initWithFrame:(NSRect)frameRect dark:(BOOL)dark {
    self = [super initWithFrame:frameRect];
    if (self) {
        _dark = dark;
        self.wantsLayer = YES;
        self.layer.cornerRadius = frameRect.size.height * 0.5;
        self.layer.borderWidth = 0.5;

        NSImageSymbolConfiguration *cfg = [NSImageSymbolConfiguration configurationWithPointSize:9.0 weight:NSFontWeightBold];
        NSImage *xImg = [[NSImage imageWithSystemSymbolName:@"xmark" accessibilityDescription:@"Close Window"]
                         imageWithSymbolConfiguration:cfg];
        _glyphView = [[NSImageView alloc] initWithFrame:NSInsetRect(self.bounds, 4.0, 4.0)];
        _glyphView.image = xImg;
        _glyphView.imageScaling = NSImageScaleProportionallyDown;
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
        self.layer.backgroundColor = [NSColor colorWithCalibratedRed:0.92 green:0.26 blue:0.24 alpha:0.92].CGColor;
        self.layer.borderColor = [NSColor colorWithWhite:1.0 alpha:0.25].CGColor;
        self.glyphView.contentTintColor = NSColor.whiteColor;
    } else if (self.dark) {
        self.layer.backgroundColor = [NSColor colorWithWhite:1.0 alpha:0.14].CGColor;
        self.layer.borderColor = [NSColor colorWithWhite:1.0 alpha:0.16].CGColor;
        self.glyphView.contentTintColor = [NSColor colorWithWhite:0.95 alpha:0.86];
    } else {
        self.layer.backgroundColor = [NSColor colorWithWhite:0.0 alpha:0.10].CGColor;
        self.layer.borderColor = [NSColor colorWithWhite:0.0 alpha:0.10].CGColor;
        self.glyphView.contentTintColor = [NSColor colorWithWhite:0.12 alpha:0.84];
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
    if (self.onPress) {
        self.onPress();
    }
}

@end

#pragma mark - Single Window Preview Card

@interface DKPreviewCardView : NSView
@property (nonatomic, strong) DKPreviewWindowInfo *info;
@property (nonatomic, assign) BOOL dark;
@property (nonatomic, assign) BOOL cardHovered;
@property (nonatomic, strong) NSView *hoverPlate;
@property (nonatomic, strong) NSView *thumbWell;
@property (nonatomic, strong) NSImageView *thumbImageView;
@property (nonatomic, strong) NSImageView *appIconView;
@property (nonatomic, strong) NSTextField *titleField;
@property (nonatomic, strong, nullable) NSTextField *minimizedBadge;
@property (nonatomic, strong) DKPreviewCloseButton *closeButton;
@property (nonatomic, copy, nullable) void (^onSelect)(DKPreviewWindowInfo *info);
@property (nonatomic, copy, nullable) void (^onClose)(DKPreviewWindowInfo *info);
@end

@implementation DKPreviewCardView

static const CGFloat kDKPreviewCardWidth  = 212.0;
static const CGFloat kDKPreviewCardHeight = 148.0;

- (instancetype)initWithInfo:(DKPreviewWindowInfo *)info dark:(BOOL)dark {
    self = [super initWithFrame:NSMakeRect(0, 0, kDKPreviewCardWidth, kDKPreviewCardHeight)];
    if (self) {
        _info = info;
        _dark = dark;
        self.wantsLayer = YES;
        self.layer.masksToBounds = NO;

        // Hover highlight plate
        _hoverPlate = [[NSView alloc] initWithFrame:self.bounds];
        _hoverPlate.wantsLayer = YES;
        _hoverPlate.layer.cornerRadius = 13.0;
        _hoverPlate.layer.cornerCurve = kCACornerCurveContinuous;
        _hoverPlate.layer.backgroundColor = NSColor.clearColor.CGColor;
        _hoverPlate.layer.borderWidth = 0.5;
        _hoverPlate.layer.borderColor = NSColor.clearColor.CGColor;
        [self addSubview:_hoverPlate];

        // Header row: 14pt app icon + single-line title + hover-only close button
        CGFloat headerY = kDKPreviewCardHeight - 25.0;
        _appIconView = [[NSImageView alloc] initWithFrame:NSMakeRect(9.0, headerY + 2.0, 15.0, 15.0)];
        _appIconView.image = info.appIcon;
        _appIconView.imageScaling = NSImageScaleProportionallyUpOrDown;
        [self addSubview:_appIconView];

        NSString *displayTitle = (info.title.length > 0) ? info.title : (info.appName ?: @"Window");
        _titleField = [NSTextField labelWithString:displayTitle];
        _titleField.font = [NSFont systemFontOfSize:11.5 weight:NSFontWeightMedium];
        _titleField.textColor = dark ? [NSColor colorWithWhite:0.96 alpha:0.94] : [NSColor colorWithWhite:0.08 alpha:0.92];
        _titleField.lineBreakMode = NSLineBreakByTruncatingTail;
        _titleField.maximumNumberOfLines = 1;
        _titleField.frame = NSMakeRect(28.0, headerY + 1.0, kDKPreviewCardWidth - 54.0, 17.0);
        [self addSubview:_titleField];

        __weak typeof(self) weakSelf = self;
        _closeButton = [[DKPreviewCloseButton alloc] initWithFrame:NSMakeRect(kDKPreviewCardWidth - 25.0, headerY + 1.0, 18.0, 18.0) dark:dark];
        _closeButton.alphaValue = 0.0;
        _closeButton.onPress = ^{
            __strong typeof(weakSelf) s = weakSelf;
            if (s && s.onClose) s.onClose(s.info);
        };
        [self addSubview:_closeButton];

        // Thumbnail stage (196 x 110pt)
        NSRect wellRect = NSMakeRect(8.0, 8.0, kDKPreviewCardWidth - 16.0, 110.0);
        _thumbWell = [[NSView alloc] initWithFrame:wellRect];
        _thumbWell.wantsLayer = YES;
        _thumbWell.layer.cornerRadius = 9.0;
        _thumbWell.layer.cornerCurve = kCACornerCurveContinuous;
        _thumbWell.layer.masksToBounds = YES;
        _thumbWell.layer.backgroundColor = dark
            ? [NSColor colorWithWhite:0.0 alpha:0.22].CGColor
            : [NSColor colorWithWhite:0.0 alpha:0.05].CGColor;
        _thumbWell.layer.borderWidth = 0.5;
        _thumbWell.layer.borderColor = dark
            ? [NSColor colorWithWhite:1.0 alpha:0.14].CGColor
            : [NSColor colorWithWhite:0.0 alpha:0.10].CGColor;
        [self addSubview:_thumbWell];

        _thumbImageView = [[NSImageView alloc] initWithFrame:NSInsetRect(_thumbWell.bounds, 2.0, 2.0)];
        _thumbImageView.imageScaling = NSImageScaleProportionallyUpOrDown;
        _thumbImageView.imageAlignment = NSImageAlignCenter;
        _thumbImageView.image = info.thumbnail ?: DKPreviewFallbackWindowCardImage(info.appIcon, dark);
        [_thumbWell addSubview:_thumbImageView];

        if (info.minimized) {
            NSTextField *badge = [NSTextField labelWithString:@"Minimized"];
            badge.font = [NSFont systemFontOfSize:9.5 weight:NSFontWeightSemibold];
            badge.textColor = NSColor.whiteColor;
            badge.wantsLayer = YES;
            badge.layer.backgroundColor = [NSColor colorWithWhite:0.08 alpha:0.72].CGColor;
            badge.layer.cornerRadius = 6.0;
            badge.alignment = NSTextAlignmentCenter;
            badge.frame = NSMakeRect(6.0, 6.0, 62.0, 15.0);
            [_thumbWell addSubview:badge];
            _minimizedBadge = badge;
        }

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
    self.hoverPlate.layer.backgroundColor = self.dark
        ? [NSColor colorWithWhite:1.0 alpha:0.11].CGColor
        : [NSColor colorWithWhite:0.0 alpha:0.065].CGColor;
    self.hoverPlate.layer.borderColor = self.dark
        ? [NSColor colorWithWhite:1.0 alpha:0.18].CGColor
        : [NSColor colorWithWhite:0.0 alpha:0.10].CGColor;
}

- (void)mouseExited:(NSEvent *)event {
    (void)event;
    self.cardHovered = NO;
    [NSCursor.arrowCursor set];
    [NSAnimationContext runAnimationGroup:^(NSAnimationContext *ctx) {
        ctx.duration = 0.14;
        self.closeButton.animator.alphaValue = 0.0;
    }];
    self.hoverPlate.layer.backgroundColor = NSColor.clearColor.CGColor;
    self.hoverPlate.layer.borderColor = NSColor.clearColor.CGColor;
}

- (void)mouseDown:(NSEvent *)event {
    NSPoint local = [self convertPoint:event.locationInWindow fromView:nil];
    if (NSPointInRect(local, self.closeButton.frame)) {
        return; // handled by closeButton
    }
    if (self.onSelect) {
        self.onSelect(self.info);
    }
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

    // 1. Query Accessibility for accurate window titles & off-Space windows (short timeout to never stall)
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

    // 2. Live on-screen standard windows from WindowServer (ordered front-to-back)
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
            if (wid == kCGNullWindowID || [seenWIDs containsObject:@(wid)]) continue;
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

    // 3. Append Cove-minimized windows for this PID (carry crisp Retina thumbnails already)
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
            info.thumbnail = e.thumbnailImage;
            info.appIcon = e.appIcon ?: appIcon;
            [result addObject:info];
            if (result.count >= 8) break;
        }
    }

    // 4. Append any remaining AX windows (e.g. windows on another Space)
    for (DKPreviewWindowInfo *axInfo in axOnlyWindows) {
        if (result.count >= 8) break;
        if ([seenWIDs containsObject:@(axInfo.windowID)]) continue;
        [seenWIDs addObject:@(axInfo.windowID)];
        [result addObject:axInfo];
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
    CGFloat gap = 8.0;
    NSUInteger visibleCols = MIN((NSUInteger)4, count);
    CGFloat maxAllowedW = MAX(kDKPreviewCardWidth + 2.0 * pad, vf.size.width - 32.0);
    CGFloat contentW = count * kDKPreviewCardWidth + (count > 1 ? (count - 1) * gap : 0.0);
    CGFloat visibleW = MIN(maxAllowedW - 2.0 * pad, visibleCols * kDKPreviewCardWidth + (visibleCols > 1 ? (visibleCols - 1) * gap : 0.0));
    BOOL scrollable = (contentW > visibleW + 1.0);
    CGFloat panelW = ceil(visibleW + 2.0 * pad);
    CGFloat panelH = ceil(kDKPreviewCardHeight + 2.0 * pad + (scrollable ? 8.0 : 0.0));

    CGFloat x = 0.0, y = 0.0;
    CGFloat dockGap = 12.0;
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
    DKPreviewStripRootView *root = [[DKPreviewStripRootView alloc] initWithFrame:NSMakeRect(0, 0, panelW, panelH)];
    root.wantsLayer = YES;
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

    DKGlassFloorView *glass = [[DKGlassFloorView alloc] initWithFrame:root.bounds];
    glass.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    glass.glassStyle = DKGlassStyleTooltipPill;
    glass.cornerRadius = 20.0;
    glass.darkAppearance = dark;
    [root addSubview:glass];

    NSView *cardsHost = nil;
    if (scrollable) {
        NSScrollView *sv = [[NSScrollView alloc] initWithFrame:NSMakeRect(pad, pad, visibleW, kDKPreviewCardHeight + 8.0)];
        sv.drawsBackground = NO;
        sv.hasHorizontalScroller = YES;
        sv.hasVerticalScroller = NO;
        sv.autohidesScrollers = YES;
        NSView *doc = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, contentW, kDKPreviewCardHeight)];
        sv.documentView = doc;
        [root addSubview:sv positioned:NSWindowAbove relativeTo:glass];
        cardsHost = doc;
    } else {
        NSView *holder = [[NSView alloc] initWithFrame:NSMakeRect(pad, pad, contentW, kDKPreviewCardHeight)];
        [root addSubview:holder positioned:NSWindowAbove relativeTo:glass];
        cardsHost = holder;
    }

    [self.cardByWindowID removeAllObjects];
    for (NSUInteger i = 0; i < count; ++i) {
        DKPreviewWindowInfo *info = self.windows[i];
        DKPreviewCardView *card = [[DKPreviewCardView alloc] initWithInfo:info dark:dark];
        card.frame = NSMakeRect(i * (kDKPreviewCardWidth + gap), 0.0, kDKPreviewCardWidth, kDKPreviewCardHeight);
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
        if (self.orientation == DKOrientationBottom) startFrame.origin.y -= 7.0;
        else if (self.orientation == DKOrientationLeft) startFrame.origin.x -= 7.0;
        else startFrame.origin.x += 7.0;

        self.panel.alphaValue = 0.0;
        [self.panel setFrame:startFrame display:NO];
        [self.panel orderFrontRegardless];
        [NSAnimationContext runAnimationGroup:^(NSAnimationContext *ctx) {
            ctx.duration = 0.16;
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
            NSImage *thumb = DKPreviewDownscaleCGImage(cg, 420.0, 260.0);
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

    // Immediately remove card from strip so feedback is crisp and instant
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
    // Bridge corridor between Dock tile anchor and preview strip so cursor never drops it mid-travel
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
