#import "DKStackController.h"
#import "DKGeometry.h"
#import "DKActions.h"
#import "DKGlassFloorView.h"
#import <Quartz/Quartz.h>
#import <QuickLookThumbnailing/QuickLookThumbnailing.h>
#import <QuartzCore/QuartzCore.h>
#import <math.h>

static NSString *DKStackLabelForURL(NSURL *url) {
    if (!url.isFileURL && url.host.length > 0) return url.host;
    return url.lastPathComponent ?: url.absoluteString ?: @"";
}

static NSImage *DKStackIconForURL(NSURL *url) {
    return url.isFileURL && url.path.length > 0
        ? [NSWorkspace.sharedWorkspace iconForFile:url.path] : [NSImage imageNamed:NSImageNameNetwork];
}

#pragma mark - Shared Async QuickLook Thumbnail Cache

static NSCache<NSString *, NSImage *> *DKStackThumbCache(void) {
    static NSCache<NSString *, NSImage *> *cache = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        cache = [[NSCache alloc] init];
        cache.countLimit = 240;
    });
    return cache;
}

static NSString *DKStackThumbCacheKey(NSURL *url, CGFloat ptSize) {
    NSDate *modDate = nil;
    [url getResourceValue:&modDate forKey:NSURLContentModificationDateKey error:nil];
    long long ts = modDate ? (long long)llround(modDate.timeIntervalSince1970) : 0;
    return [NSString stringWithFormat:@"%@|%lld|%d", url.path ?: @"", ts, (int)llround(ptSize)];
}

static void DKStackRequestQuickLookThumbnail(NSURL *url, CGFloat ptSize, void (^completion)(NSImage * _Nullable image)) {
    if (!url || !url.isFileURL || !completion) return;
    NSString *key = DKStackThumbCacheKey(url, ptSize);
    NSImage *cached = [DKStackThumbCache() objectForKey:key];
    if (cached) {
        completion(cached);
        return;
    }

    CGFloat scale = NSScreen.mainScreen.backingScaleFactor ?: 2.0;
    QLThumbnailGenerationRequest *req = [[QLThumbnailGenerationRequest alloc]
        initWithFileAtURL:url
                     size:CGSizeMake(ptSize, ptSize)
                    scale:scale
      representationTypes:QLThumbnailGenerationRequestRepresentationTypeAll];
    req.iconMode = YES;

    [QLThumbnailGenerator.sharedGenerator generateBestRepresentationForRequest:req
                                                             completionHandler:^(QLThumbnailRepresentation * _Nullable rep, NSError * _Nullable error) {
        (void)error;
        NSImage *img = rep ? rep.NSImage : nil;
        if (img) {
            [DKStackThumbCache() setObject:img forKey:key];
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(img);
        });
    }];
}

#pragma mark - Exact 1:1 Dock.app Circular Arc CGPathAppliers (0x100065854 & 0x100065898)

typedef struct {
    CGMutablePathRef dstPath;
    CGPoint exactTarget;
} DKFanExpandPathCtx;

static void DKFanExpandPathApplier(void *info, const CGPathElement *el) {
    DKFanExpandPathCtx *ctx = (DKFanExpandPathCtx *)info;
    if (el->type == kCGPathElementMoveToPoint) {
        CGPathMoveToPoint(ctx->dstPath, NULL, el->points[0].x, el->points[0].y);
    } else if (el->type == kCGPathElementAddCurveToPoint) {
        CGPathAddCurveToPoint(ctx->dstPath, NULL,
                              el->points[0].x, el->points[0].y,
                              el->points[1].x, el->points[1].y,
                              ctx->exactTarget.x, ctx->exactTarget.y);
    }
}

typedef struct {
    CGMutablePathRef dstPath;
    CGPoint exactStart;
} DKFanCollapsePathCtx;

static void DKFanCollapsePathApplier(void *info, const CGPathElement *el) {
    DKFanCollapsePathCtx *ctx = (DKFanCollapsePathCtx *)info;
    if (el->type == kCGPathElementMoveToPoint) {
        CGPathMoveToPoint(ctx->dstPath, NULL, ctx->exactStart.x, ctx->exactStart.y);
    } else if (el->type == kCGPathElementAddCurveToPoint) {
        CGPathAddCurveToPoint(ctx->dstPath, NULL,
                              el->points[0].x, el->points[0].y,
                              el->points[1].x, el->points[1].y,
                              el->points[2].x, el->points[2].y);
    }
}

static NSImage *DKRenderOpenInFinderCircleIcon(BOOL dark) {
    CGFloat dim = 128.0;
    return [NSImage imageWithSize:NSMakeSize(dim, dim) flipped:NO drawingHandler:^BOOL(NSRect dst) {
        NSRect discRect = NSInsetRect(dst, 5.0, 5.0);

        NSBezierPath *circle = [NSBezierPath bezierPathWithOvalInRect:discRect];
        if (dark) {
            [[NSColor colorWithSRGBRed:0.20 green:0.26 blue:0.34 alpha:0.80] setFill];
        } else {
            [[NSColor colorWithSRGBRed:0.93 green:0.95 blue:0.98 alpha:0.92] setFill];
        }
        [circle fill];

        // Crisp subtle outer dark rim + inner light hairline matching Apple Dock.app "Open in Finder" badge
        circle.lineWidth = 2.2;
        if (dark) {
            [[NSColor colorWithWhite:0.04 alpha:0.78] setStroke];
        } else {
            [[NSColor colorWithWhite:0.0 alpha:0.22] setStroke];
        }
        [circle stroke];

        NSBezierPath *innerRim = [NSBezierPath bezierPathWithOvalInRect:NSInsetRect(discRect, 1.8, 1.8)];
        innerRim.lineWidth = 1.2;
        [[NSColor colorWithWhite:1.0 alpha:dark ? 0.22 : 0.72] setStroke];
        [innerRim stroke];

        // Clean curved right-turn arrow glyph matching Dock.app's exact Open in Finder badge
        NSImageSymbolConfiguration *cfg = [NSImageSymbolConfiguration configurationWithPointSize:52.0 weight:NSFontWeightMedium];
        NSImage *sym = [[NSImage imageWithSystemSymbolName:@"arrowshape.turn.up.right.fill" accessibilityDescription:@"Open in Finder"]
                        imageWithSymbolConfiguration:cfg];
        if (sym) {
            NSImage *tinted = [NSImage imageWithSize:sym.size flipped:NO drawingHandler:^BOOL(NSRect r) {
                [sym drawInRect:r fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1.0];
                [(dark ? [NSColor colorWithWhite:0.98 alpha:0.96] : [NSColor colorWithWhite:0.12 alpha:0.92]) setFill];
                NSRectFillUsingOperation(r, NSCompositingOperationSourceAtop);
                return YES;
            }];
            NSSize s = tinted.size;
            CGFloat maxS = 58.0;
            CGFloat sc = MIN(maxS / MAX(1.0, s.width), maxS / MAX(1.0, s.height));
            CGFloat dw = s.width * sc;
            CGFloat dh = s.height * sc;
            [tinted drawInRect:NSMakeRect((dim - dw) * 0.5 + 2.0, (dim - dh) * 0.5 + 2.0, dw, dh)
                      fromRect:NSZeroRect
                     operation:NSCompositingOperationSourceOver
                      fraction:1.0];
        }
        return YES;
    }];
}

#pragma mark - 1:1 Apple Dock.app DOCKStackFanItemLayer (Pure CALayer: Icon + Rotating Label Pill)

@interface DKFanItemLayer : CALayer
@property (nonatomic, strong) NSURL *fileURL;
@property (nonatomic, copy) NSString *displayTitle;
@property (nonatomic, assign) BOOL isOpenInFinder;
@property (nonatomic, assign) BOOL isRTL;
@property (nonatomic, assign) BOOL dark;
@property (nonatomic, assign) NSUInteger itemIndex;
@property (nonatomic, assign) double targetAngleRad;
@property (nonatomic, assign) CGPoint targetPosition;
@property (nonatomic, assign) BOOL highlighted;
@property (nonatomic, strong, nullable) NSImage *currentImage;

@property (nonatomic, strong) CALayer *imageLayer;
@property (nonatomic, strong) CALayer *textBackgroundLayer;
@property (nonatomic, strong) CALayer *textInnerRimLayer;
@property (nonatomic, strong) CATextLayer *textLayer;
@end

@implementation DKFanItemLayer

static const CGFloat kDKFanMaxPillW = 248.0;
static const CGFloat kDKFanPillH    = 27.0;
static const CGFloat kDKFanPillGap  = 6.0; // Tight native Dock.app spacing between tilted label pill and icon (0x100042dec)

- (instancetype)initWithURL:(NSURL *)url
                      title:(NSString *)title
                placeholder:(NSImage *)placeholder
                   slotSize:(CGFloat)slotSize
                      isRTL:(BOOL)isRTL
             isOpenInFinder:(BOOL)isOpenInFinder
                       dark:(BOOL)dark
                      scale:(CGFloat)scale {
    self = [super init];
    if (self) {
        _fileURL = url;
        _displayTitle = [title copy];
        _isOpenInFinder = isOpenInFinder;
        _isRTL = isRTL;
        _dark = dark;
        _currentImage = placeholder;

        self.bounds = CGRectMake(0.0, 0.0, slotSize, slotSize);
        self.anchorPoint = CGPointMake(0.5, 0.5);
        self.masksToBounds = NO;
        self.contentsScale = scale;

        // 1. Icon / QuickLook thumbnail layer (exact 0.875 * slotSize from 0x100042e4c)
        CGFloat iconDim = round(slotSize * DK_FAN_ICON_RATIO);
        CGFloat inset = floor((slotSize - iconDim) * 0.5);
        _imageLayer = [CALayer layer];
        _imageLayer.frame = CGRectMake(inset, inset, iconDim, iconDim);
        _imageLayer.contentsGravity = kCAGravityResizeAspect;
        _imageLayer.contentsScale = scale;
        _imageLayer.contents = placeholder;
        _imageLayer.shadowColor = NSColor.blackColor.CGColor;
        _imageLayer.shadowOpacity = 0.30f;
        _imageLayer.shadowRadius = 7.0;
        _imageLayer.shadowOffset = CGSizeMake(0.0, -3.0);
        [self addSublayer:_imageLayer];

        // 2. Rotating rounded-rectangle label pill (exact DOCKStackFanItemLayer::_setText: + layoutSublayers)
        //    Anchored at (1.0, 0.5) at x = -5.0pt in LTR so it rotates seamlessly WITH the icon AND
        //    unfurls outward from the icon edge during expand (Scale 1e-5 -> Identity)!
        NSFont *font = [NSFont systemFontOfSize:13.0 weight:NSFontWeightMedium];
        NSSize txtSz = [title sizeWithAttributes:@{ NSFontAttributeName: font }];
        CGFloat pillW = MIN(kDKFanMaxPillW, MAX(60.0, ceil(txtSz.width) + 24.0));
        CGFloat pillH = kDKFanPillH;

        _textBackgroundLayer = [CALayer layer];
        _textBackgroundLayer.bounds = CGRectMake(0.0, 0.0, pillW, pillH);
        _textBackgroundLayer.anchorPoint = CGPointMake(isRTL ? 0.0 : 1.0, 0.5);
        _textBackgroundLayer.position = CGPointMake(isRTL ? (slotSize + kDKFanPillGap) : -kDKFanPillGap, slotSize * 0.5);
        _textBackgroundLayer.cornerRadius = 5.5; // crisp macOS rounded-rect label pill matching Dock.app screenshot
        _textBackgroundLayer.cornerCurve = kCACornerCurveContinuous;
        _textBackgroundLayer.contentsScale = scale;
        _textBackgroundLayer.borderWidth = 1.0;
        _textBackgroundLayer.shadowColor = NSColor.blackColor.CGColor;
        _textBackgroundLayer.shadowOpacity = 0.28f;
        _textBackgroundLayer.shadowRadius = 6.0;
        _textBackgroundLayer.shadowOffset = CGSizeMake(0.0, -2.0);

        _textInnerRimLayer = [CALayer layer];
        _textInnerRimLayer.frame = CGRectInset(_textBackgroundLayer.bounds, 1.0, 1.0);
        _textInnerRimLayer.cornerRadius = 4.5;
        _textInnerRimLayer.cornerCurve = kCACornerCurveContinuous;
        _textInnerRimLayer.borderWidth = 0.5;
        _textInnerRimLayer.backgroundColor = NSColor.clearColor.CGColor;
        [_textBackgroundLayer addSublayer:_textInnerRimLayer];

        [self applyPillAppearanceHighlighted:NO];
        [self addSublayer:_textBackgroundLayer];

        _textLayer = [CATextLayer layer];
        _textLayer.contentsScale = scale;
        _textLayer.string = title;
        _textLayer.font = (__bridge CFTypeRef)font;
        _textLayer.fontSize = 13.0;
        _textLayer.alignmentMode = kCAAlignmentCenter;
        _textLayer.truncationMode = kCATruncationMiddle;
        _textLayer.foregroundColor = dark
            ? [NSColor colorWithWhite:0.97 alpha:0.95].CGColor
            : [NSColor colorWithWhite:0.08 alpha:0.94].CGColor;
        _textLayer.frame = CGRectMake(10.0, floor((pillH - 16.0) * 0.5), pillW - 20.0, 16.0);
        [_textBackgroundLayer addSublayer:_textLayer];

        // Upgrade asynchronously to razor-sharp QuickLook thumbnail (photos, PDFs, videos, documents)
        if (!isOpenInFinder && url.isFileURL) {
            __weak typeof(self) weakSelf = self;
            DKStackRequestQuickLookThumbnail(url, 128.0, ^(NSImage * _Nullable qlImg) {
                __strong typeof(weakSelf) s = weakSelf;
                if (!s || !qlImg) return;
                s.currentImage = qlImg;
                [CATransaction begin];
                [CATransaction setAnimationDuration:0.12];
                s.imageLayer.contents = qlImg;
                [CATransaction commit];
            });
        }
    }
    return self;
}

- (void)layoutSublayers {
    [super layoutSublayers];
    CGFloat w = CGRectGetWidth(self.bounds);
    CGFloat h = CGRectGetHeight(self.bounds);
    CGFloat iconDim = round(w * DK_FAN_ICON_RATIO);
    CGFloat insetX = floor((w - iconDim) * 0.5);
    CGFloat insetY = floor((h - iconDim) * 0.5);
    self.imageLayer.frame = CGRectMake(insetX, insetY, iconDim, iconDim);
    self.textBackgroundLayer.position = CGPointMake(self.isRTL ? (w + kDKFanPillGap) : -kDKFanPillGap, h * 0.5);
}

- (void)applyPillAppearanceHighlighted:(BOOL)highlighted {
    if (highlighted) {
        self.textBackgroundLayer.backgroundColor = self.dark
            ? [NSColor colorWithSRGBRed:0.20 green:0.30 blue:0.44 alpha:0.90].CGColor
            : [NSColor colorWithSRGBRed:0.15 green:0.48 blue:0.96 alpha:0.92].CGColor;
        self.textBackgroundLayer.borderColor = self.dark
            ? [NSColor colorWithWhite:0.04 alpha:0.78].CGColor
            : [NSColor colorWithWhite:0.0 alpha:0.22].CGColor;
        self.textInnerRimLayer.borderColor = self.dark
            ? [NSColor colorWithWhite:1.0 alpha:0.32].CGColor
            : [NSColor colorWithWhite:1.0 alpha:0.50].CGColor;
        self.textLayer.foregroundColor = NSColor.whiteColor.CGColor;
    } else {
        self.textBackgroundLayer.backgroundColor = self.dark
            ? [NSColor colorWithSRGBRed:0.13 green:0.17 blue:0.22 alpha:0.78].CGColor
            : [NSColor colorWithSRGBRed:0.95 green:0.96 blue:0.98 alpha:0.90].CGColor;
        self.textBackgroundLayer.borderColor = self.dark
            ? [NSColor colorWithWhite:0.02 alpha:0.74].CGColor
            : [NSColor colorWithWhite:0.0 alpha:0.20].CGColor;
        self.textInnerRimLayer.borderColor = self.dark
            ? [NSColor colorWithWhite:1.0 alpha:0.14].CGColor
            : [NSColor colorWithWhite:1.0 alpha:0.65].CGColor;
        self.textLayer.foregroundColor = self.dark
            ? [NSColor colorWithWhite:0.96 alpha:0.94].CGColor
            : [NSColor colorWithWhite:0.10 alpha:0.94].CGColor;
    }
}

- (void)setHighlighted:(BOOL)highlighted {
    if (_highlighted == highlighted) return;
    _highlighted = highlighted;
    [CATransaction begin];
    [CATransaction setAnimationDuration:0.10];
    [self applyPillAppearanceHighlighted:highlighted];
    self.imageLayer.transform = highlighted
        ? CATransform3DMakeScale(1.06, 1.06, 1.0)
        : CATransform3DIdentity;
    [CATransaction commit];
}

// Accurate rotated hit-test covering both the square icon and the attached tilted text pill
- (BOOL)containsPointInSuperlayer:(CGPoint)ptInSuper {
    if (!self.superlayer) return NO;
    CGPoint local = [self convertPoint:ptInSuper fromLayer:self.superlayer];
    if (CGRectContainsPoint(CGRectInset(self.bounds, -2.0, -2.0), local)) {
        return YES;
    }
    CGRect pillRect = self.textBackgroundLayer.frame;
    return CGRectContainsPoint(CGRectInset(pillRect, -2.0, -2.0), local);
}

@end

#pragma mark - Interactive Fan Canvas View (Handles Rotated Hit-Testing & NSDraggingSource Drag-Out)

@interface DKFanCanvasView : NSView <NSDraggingSource>
@property (nonatomic, strong) NSMutableArray<DKFanItemLayer *> *itemLayers;
@property (nonatomic, weak, nullable) DKFanItemLayer *hoveredItem;
@property (nonatomic, weak, nullable) DKFanItemLayer *pressedItem;
@property (nonatomic, assign) NSPoint mouseDownPt;
@property (nonatomic, assign) BOOL dragStarted;
@property (nonatomic, copy, nullable) void (^onEnter)(void);
@property (nonatomic, copy, nullable) void (^onExit)(void);
@property (nonatomic, copy, nullable) void (^onHoverIndex)(NSInteger idx);
@property (nonatomic, copy, nullable) void (^onClickItem)(DKFanItemLayer *item);
@property (nonatomic, copy, nullable) void (^onClickEmpty)(void);
@property (nonatomic, copy, nullable) void (^onDragOutStarted)(void);
- (nullable DKFanItemLayer *)itemLayerAtLocalPoint:(NSPoint)pt;
- (void)updateHoverAtLocalPoint:(NSPoint)local;
@end

@implementation DKFanCanvasView

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        _itemLayers = [NSMutableArray array];
        self.wantsLayer = YES;
        self.layer.masksToBounds = NO;
    }
    return self;
}

- (BOOL)isOpaque { return NO; }
- (BOOL)acceptsFirstMouse:(nullable NSEvent *)event { (void)event; return YES; }

- (nullable DKFanItemLayer *)itemLayerAtLocalPoint:(NSPoint)pt {
    // Check top-to-bottom in visual z-order
    for (NSInteger i = (NSInteger)self.itemLayers.count - 1; i >= 0; --i) {
        DKFanItemLayer *it = self.itemLayers[(NSUInteger)i];
        if ([it containsPointInSuperlayer:pt]) {
            return it;
        }
    }
    return nil;
}

- (nullable NSView *)hitTest:(NSPoint)point {
    // Pass clicks through empty transparent canvas around the curved fan!
    NSPoint local = [self convertPoint:point fromView:self.superview];
    return [self itemLayerAtLocalPoint:local] ? self : nil;
}

- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    for (NSTrackingArea *ta in self.trackingAreas) {
        [self removeTrackingArea:ta];
    }
    NSTrackingArea *ta = [[NSTrackingArea alloc] initWithRect:self.bounds
                                                      options:NSTrackingMouseEnteredAndExited | NSTrackingMouseMoved | NSTrackingActiveAlways | NSTrackingInVisibleRect
                                                        owner:self
                                                     userInfo:nil];
    [self addTrackingArea:ta];
}

- (void)updateHoverAtLocalPoint:(NSPoint)local {
    DKFanItemLayer *hit = [self itemLayerAtLocalPoint:local];
    if (hit != self.hoveredItem) {
        self.hoveredItem.highlighted = NO;
        self.hoveredItem = hit;
        self.hoveredItem.highlighted = YES;
        if (hit) {
            [NSCursor.pointingHandCursor set];
            if (self.onHoverIndex) self.onHoverIndex((NSInteger)hit.itemIndex);
        } else {
            [NSCursor.arrowCursor set];
            if (self.onHoverIndex) self.onHoverIndex(-1);
        }
    }
}

- (void)mouseEntered:(NSEvent *)event {
    if (self.onEnter) self.onEnter();
    [self updateHoverAtLocalPoint:[self convertPoint:event.locationInWindow fromView:nil]];
}

- (void)mouseMoved:(NSEvent *)event {
    [self updateHoverAtLocalPoint:[self convertPoint:event.locationInWindow fromView:nil]];
}

- (void)mouseExited:(NSEvent *)event {
    (void)event;
    self.hoveredItem.highlighted = NO;
    self.hoveredItem = nil;
    [NSCursor.arrowCursor set];
    if (self.onExit) self.onExit();
}

- (void)mouseDown:(NSEvent *)event {
    NSPoint local = [self convertPoint:event.locationInWindow fromView:nil];
    self.mouseDownPt = event.locationInWindow;
    self.dragStarted = NO;
    self.pressedItem = [self itemLayerAtLocalPoint:local];
    if (!self.pressedItem && self.onClickEmpty) {
        self.onClickEmpty();
    }
}

- (void)mouseDragged:(NSEvent *)event {
    DKFanItemLayer *item = self.pressedItem;
    if (!item || self.dragStarted || item.isOpenInFinder || !item.fileURL.isFileURL) return;
    CGFloat dist = hypot(event.locationInWindow.x - self.mouseDownPt.x,
                         event.locationInWindow.y - self.mouseDownPt.y);
    if (dist < 5.0) return;

    self.dragStarted = YES;
    NSDraggingItem *di = [[NSDraggingItem alloc] initWithPasteboardWriter:item.fileURL];
    NSImage *dragImg = item.currentImage ?: [NSWorkspace.sharedWorkspace iconForFile:item.fileURL.path];
    CGRect dragFrame = CGRectMake(item.targetPosition.x - 28.0, item.targetPosition.y - 28.0, 56.0, 56.0);
    [di setDraggingFrame:NSRectFromCGRect(dragFrame) contents:dragImg];
    [self beginDraggingSessionWithItems:@[di] event:event source:self];
    if (self.onDragOutStarted) {
        self.onDragOutStarted();
    }
}

- (void)mouseUp:(NSEvent *)event {
    DKFanItemLayer *pressed = self.pressedItem;
    self.pressedItem = nil;
    if (self.dragStarted) {
        self.dragStarted = NO;
        return;
    }
    NSPoint local = [self convertPoint:event.locationInWindow fromView:nil];
    DKFanItemLayer *upItem = [self itemLayerAtLocalPoint:local];
    if (pressed && upItem == pressed && self.onClickItem) {
        self.onClickItem(pressed);
    }
}

- (NSDragOperation)draggingSession:(NSDraggingSession *)session sourceOperationMaskForDraggingContext:(NSDraggingContext)context {
    (void)session;
    return (context == NSDraggingContextOutsideApplication)
        ? (NSDragOperationCopy | NSDragOperationMove | NSDragOperationLink)
        : NSDragOperationCopy;
}

@end

#pragma mark - 1:1 Apple Dock Grid Cell View (QuickLook Card + Hover Highlight + Drag-Out)

@interface DKGridCellView : NSView <NSDraggingSource>
@property (nonatomic, strong) NSURL *fileURL;
@property (nonatomic, assign) BOOL isDirectory;
@property (nonatomic, assign) BOOL dark;
@property (nonatomic, strong) NSView *hoverBg;
@property (nonatomic, strong) NSImageView *iconView;
@property (nonatomic, strong) NSTextField *nameField;
@property (nonatomic, assign) NSPoint mouseDownPt;
@property (nonatomic, assign) BOOL dragStarted;
@property (nonatomic, assign) BOOL selected;
@property (nonatomic, copy, nullable) void (^onHover)(NSURL * _Nullable url, BOOL entering);
@property (nonatomic, copy, nullable) void (^onSelect)(NSURL *url, BOOL isDir);
@property (nonatomic, copy, nullable) void (^onDragOutStarted)(void);
@end

@implementation DKGridCellView

- (instancetype)initWithFrame:(NSRect)frame url:(NSURL *)url iconSize:(CGFloat)iconSize dark:(BOOL)dark {
    self = [super initWithFrame:frame];
    if (self) {
        _fileURL = url;
        _dark = dark;
        NSNumber *isDirNum = nil;
        if (url.isFileURL) [url getResourceValue:&isDirNum forKey:NSURLIsDirectoryKey error:NULL];
        _isDirectory = isDirNum.boolValue && ![url.pathExtension.lowercaseString isEqualToString:@"app"];

        self.wantsLayer = YES;

        _hoverBg = [[NSView alloc] initWithFrame:NSInsetRect(self.bounds, 4.0, 4.0)];
        _hoverBg.wantsLayer = YES;
        _hoverBg.layer.cornerRadius = 12.0;
        _hoverBg.layer.cornerCurve = kCACornerCurveContinuous;
        _hoverBg.layer.backgroundColor = NSColor.clearColor.CGColor;
        _hoverBg.layer.borderWidth = 0.5;
        _hoverBg.layer.borderColor = NSColor.clearColor.CGColor;
        [self addSubview:_hoverBg];

        CGFloat icSz = MIN(iconSize, MIN(frame.size.width - 18.0, frame.size.height - 34.0));
        _iconView = [[NSImageView alloc] initWithFrame:NSMakeRect((frame.size.width - icSz) * 0.5, frame.size.height - icSz - 8.0, icSz, icSz)];
        _iconView.image = DKStackIconForURL(url);
        _iconView.imageScaling = NSImageScaleProportionallyUpOrDown;
        _iconView.imageAlignment = NSImageAlignCenter;
        _iconView.wantsLayer = YES;
        _iconView.layer.shadowColor = NSColor.blackColor.CGColor;
        _iconView.layer.shadowOpacity = 0.22f;
        _iconView.layer.shadowRadius = 6.0;
        _iconView.layer.shadowOffset = CGSizeMake(0.0, -2.5);
        [self addSubview:_iconView];

        _nameField = [NSTextField labelWithString:DKStackLabelForURL(url)];
        _nameField.font = [NSFont systemFontOfSize:11.5 weight:NSFontWeightRegular];
        _nameField.textColor = dark ? [NSColor colorWithWhite:0.96 alpha:0.94] : [NSColor colorWithWhite:0.08 alpha:0.92];
        _nameField.alignment = NSTextAlignmentCenter;
        _nameField.lineBreakMode = NSLineBreakByTruncatingMiddle;
        _nameField.maximumNumberOfLines = 1;
        _nameField.frame = NSMakeRect(6.0, 7.0, frame.size.width - 12.0, 16.0);
        [self addSubview:_nameField];

        NSTrackingArea *ta = [[NSTrackingArea alloc] initWithRect:self.bounds
                                                          options:NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways | NSTrackingInVisibleRect
                                                            owner:self
                                                         userInfo:nil];
        [self addTrackingArea:ta];

        __weak typeof(self) weakSelf = self;
        DKStackRequestQuickLookThumbnail(url, MAX(128.0, icSz * 1.5), ^(NSImage * _Nullable qlImg) {
            __strong typeof(weakSelf) s = weakSelf;
            if (!s || !qlImg) return;
            [NSAnimationContext runAnimationGroup:^(NSAnimationContext *ctx) {
                ctx.duration = 0.14;
                s.iconView.image = qlImg;
            }];
        });
    }
    return self;
}

- (void)refreshHighlightVisual {
    if (self.selected) {
        self.hoverBg.layer.backgroundColor = self.dark
            ? [NSColor colorWithWhite:1.0 alpha:0.16].CGColor
            : [NSColor colorWithWhite:0.0 alpha:0.10].CGColor;
        self.hoverBg.layer.borderColor = [NSColor.controlAccentColor colorWithAlphaComponent:0.75].CGColor;
    } else {
        self.hoverBg.layer.backgroundColor = NSColor.clearColor.CGColor;
        self.hoverBg.layer.borderColor = NSColor.clearColor.CGColor;
    }
}

- (void)setSelected:(BOOL)selected {
    if (_selected == selected) return;
    _selected = selected;
    [self refreshHighlightVisual];
}

- (void)mouseEntered:(NSEvent *)event {
    (void)event;
    [NSCursor.pointingHandCursor set];
    self.hoverBg.layer.backgroundColor = self.dark
        ? [NSColor colorWithWhite:1.0 alpha:0.12].CGColor
        : [NSColor colorWithWhite:0.0 alpha:0.075].CGColor;
    self.hoverBg.layer.borderColor = self.dark
        ? [NSColor colorWithWhite:1.0 alpha:0.16].CGColor
        : [NSColor colorWithWhite:0.0 alpha:0.09].CGColor;
    if (self.onHover) self.onHover(self.fileURL, YES);
}

- (void)mouseExited:(NSEvent *)event {
    (void)event;
    [NSCursor.arrowCursor set];
    [self refreshHighlightVisual];
    if (self.onHover) self.onHover(self.fileURL, NO);
}

- (void)mouseDown:(NSEvent *)event {
    self.mouseDownPt = event.locationInWindow;
    self.dragStarted = NO;
}

- (void)mouseDragged:(NSEvent *)event {
    if (self.dragStarted || !self.fileURL.isFileURL) return;
    CGFloat dist = hypot(event.locationInWindow.x - self.mouseDownPt.x,
                         event.locationInWindow.y - self.mouseDownPt.y);
    if (dist < 5.0) return;

    self.dragStarted = YES;
    NSDraggingItem *di = [[NSDraggingItem alloc] initWithPasteboardWriter:self.fileURL];
    NSImage *dragImg = self.iconView.image ?: [NSWorkspace.sharedWorkspace iconForFile:self.fileURL.path];
    [di setDraggingFrame:self.iconView.frame contents:dragImg];
    [self beginDraggingSessionWithItems:@[di] event:event source:self];
    if (self.onDragOutStarted) {
        self.onDragOutStarted();
    }
}

- (void)mouseUp:(NSEvent *)event {
    if (self.dragStarted) {
        self.dragStarted = NO;
        return;
    }
    NSPoint local = [self convertPoint:event.locationInWindow fromView:nil];
    if (NSPointInRect(local, self.bounds) && self.onSelect) {
        self.onSelect(self.fileURL, self.isDirectory);
    }
}

- (NSDragOperation)draggingSession:(NSDraggingSession *)session sourceOperationMaskForDraggingContext:(NSDraggingContext)context {
    (void)session;
    return (context == NSDraggingContextOutsideApplication)
        ? (NSDragOperationCopy | NSDragOperationMove | NSDragOperationLink)
        : NSDragOperationCopy;
}

@end

#pragma mark - Tracking Root View for Grid Panel

@interface DKStackTrackingRootView : NSView
@property (nonatomic, copy, nullable) void (^onEnter)(void);
@property (nonatomic, copy, nullable) void (^onExit)(void);
@end

@implementation DKStackTrackingRootView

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

#pragma mark - DKStackController

@interface DKStackController () <QLPreviewPanelDataSource, QLPreviewPanelDelegate>
@property (nonatomic, assign, readwrite) BOOL expanded;
@property (nonatomic, assign, readwrite) BOOL openedByHover;
@property (nonatomic, assign, readwrite) BOOL pointerInsideStack;
@property (nonatomic, weak, readwrite, nullable) DKTile *activeTile;
@property (nonatomic, strong, nullable) NSPanel *panel;
@property (nonatomic, weak, nullable) DKFanCanvasView *fanCanvasView;
@property (nonatomic, strong, nullable) id globalClickMonitor;
@property (nonatomic, strong, nullable) id localKeyMonitor;
@property (nonatomic, strong, nullable) id fanMouseGlobalMonitor;
@property (nonatomic, strong, nullable) id fanMouseLocalMonitor;
@property (nonatomic, strong) NSMutableArray<NSString *> *drillStack;
@property (nonatomic, strong) NSMutableArray<DKFanItemLayer *> *fanLayers;
@property (nonatomic, assign) BOOL activeModeIsFan;
@property (nonatomic, assign) BOOL fanCurveRight;
@property (nonatomic, assign) CGPoint fanBaseCenterInPanel;
@property (nonatomic, assign) CGFloat fanCollapsedTileSize;
@property (nonatomic, assign) NSInteger selectedFanIndex;
@property (nonatomic, assign) NSRect anchorRect;
@property (nonatomic, assign) DKOrientation orientation;
@property (nonatomic, strong, nullable) NSScreen *screen;
// Grid type-to-filter & QuickLook state
@property (nonatomic, copy) NSArray<NSURL *> *gridAllItems;
@property (nonatomic, copy) NSArray<NSURL *> *gridFilteredItems;
@property (nonatomic, copy, readwrite) NSString *gridFilterQuery;
@property (nonatomic, assign) NSInteger selectedGridIndex;
@property (nonatomic, strong, nullable) NSURL *hoveredGridURL;
@property (nonatomic, weak, nullable) NSScrollView *gridScrollView;
@property (nonatomic, weak, nullable) NSTextField *gridCountField;
@property (nonatomic, weak, nullable) NSView *gridSearchPillView;
@property (nonatomic, weak, nullable) NSTextField *gridSearchLabel;
@property (nonatomic, strong) NSMutableArray<DKGridCellView *> *gridCellViews;
@property (nonatomic, assign) int gridCols;
@property (nonatomic, assign) CGFloat gridCellSize;
@property (nonatomic, assign) CGFloat gridIconSize;
@property (nonatomic, assign) CGFloat gridContentW;
@property (nonatomic, assign) CGFloat gridVisibleH;
@property (nonatomic, assign) BOOL gridDark;
@property (nonatomic, assign) BOOL ownsQuickLookPanel;
@property (nonatomic, strong, nullable) NSURL *quickLookURL;
@end

@implementation DKStackController

- (instancetype)init {
    self = [super init];
    if (self) {
        _drillStack = [NSMutableArray array];
        _fanLayers = [NSMutableArray array];
        _gridCellViews = [NSMutableArray array];
        _gridAllItems = @[];
        _gridFilteredItems = @[];
        _gridFilterQuery = @"";
        _selectedFanIndex = -1;
        _selectedGridIndex = -1;
    }
    return self;
}

- (NSArray<NSURL *> *)displayedGridURLs {
    return self.gridFilteredItems ?: @[];
}

+ (NSArray<NSURL *> *)filterURLs:(NSArray<NSURL *> *)urls matchingQuery:(nullable NSString *)query {
    if (urls.count == 0) return @[];
    NSString *trimmed = [query stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (trimmed.length == 0) return [urls copy];

    NSMutableArray<NSURL *> *prefixMatches = [NSMutableArray array];
    NSMutableArray<NSURL *> *substringMatches = [NSMutableArray array];
    NSStringCompareOptions opts = NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch;
    for (NSURL *u in urls) {
        NSString *name = DKStackLabelForURL(u);
        NSRange r = [name rangeOfString:trimmed options:opts range:NSMakeRange(0, name.length) locale:NSLocale.currentLocale];
        if (r.location == NSNotFound) continue;
        if (r.location == 0) {
            [prefixMatches addObject:u];
        } else {
            [substringMatches addObject:u];
        }
    }
    [prefixMatches addObjectsFromArray:substringMatches];
    return prefixMatches;
}

#pragma mark - QuickLook (Space) Preview Integration

- (nullable NSURL *)activeQuickLookCandidateURL {
    if (self.activeModeIsFan) {
        if (self.selectedFanIndex >= 0 && (NSUInteger)self.selectedFanIndex < self.fanLayers.count) {
            DKFanItemLayer *item = self.fanLayers[(NSUInteger)self.selectedFanIndex];
            if (!item.isOpenInFinder && item.fileURL.isFileURL) return item.fileURL;
        }
        if (self.fanCanvasView.hoveredItem && !self.fanCanvasView.hoveredItem.isOpenInFinder) {
            return self.fanCanvasView.hoveredItem.fileURL;
        }
        return nil;
    }
    if (self.hoveredGridURL && self.hoveredGridURL.isFileURL) {
        return self.hoveredGridURL;
    }
    if (self.selectedGridIndex >= 0 && (NSUInteger)self.selectedGridIndex < self.gridFilteredItems.count) {
        NSURL *u = self.gridFilteredItems[(NSUInteger)self.selectedGridIndex];
        return u.isFileURL ? u : nil;
    }
    return self.gridFilteredItems.firstObject.isFileURL ? self.gridFilteredItems.firstObject : nil;
}

- (void)closeQuickLookIfOwned {
    if (!self.ownsQuickLookPanel) return;
    self.ownsQuickLookPanel = NO;
    self.quickLookURL = nil;
    if ([QLPreviewPanel sharedPreviewPanelExists]) {
        QLPreviewPanel *ql = [QLPreviewPanel sharedPreviewPanel];
        if (ql.dataSource == self) ql.dataSource = nil;
        if (ql.delegate == self) ql.delegate = nil;
        if (ql.isVisible) {
            [ql orderOut:nil];
        }
    }
}

- (void)updateQuickLookIfVisible {
    if (!self.ownsQuickLookPanel || ![QLPreviewPanel sharedPreviewPanelExists]) return;
    QLPreviewPanel *ql = [QLPreviewPanel sharedPreviewPanel];
    if (!ql.isVisible) {
        self.ownsQuickLookPanel = NO;
        return;
    }
    NSURL *next = [self activeQuickLookCandidateURL];
    if (next && ![next isEqual:self.quickLookURL]) {
        self.quickLookURL = next;
        [ql reloadData];
    }
}

- (BOOL)toggleQuickLookForCurrentItem {
    if (self.ownsQuickLookPanel && [QLPreviewPanel sharedPreviewPanelExists] && [QLPreviewPanel sharedPreviewPanel].isVisible) {
        [self closeQuickLookIfOwned];
        return YES;
    }
    NSURL *u = [self activeQuickLookCandidateURL];
    if (!u || !u.isFileURL) return NO;
    self.quickLookURL = u;
    self.ownsQuickLookPanel = YES;
    QLPreviewPanel *ql = [QLPreviewPanel sharedPreviewPanel];
    ql.dataSource = self;
    ql.delegate = self;
    [ql reloadData];
    [ql makeKeyAndOrderFront:nil];
    return YES;
}

- (NSInteger)numberOfPreviewItemsInPreviewPanel:(QLPreviewPanel *)panel {
    (void)panel;
    return self.quickLookURL ? 1 : 0;
}

- (id<QLPreviewItem>)previewPanel:(QLPreviewPanel *)panel previewItemAtIndex:(NSInteger)index {
    (void)panel; (void)index;
    return self.quickLookURL;
}

- (BOOL)previewPanel:(QLPreviewPanel *)panel handleEvent:(NSEvent *)event {
    (void)panel;
    if (event.type == NSEventTypeKeyDown) {
        if (event.keyCode == 49 || event.keyCode == 53) { // Space or Escape closes QuickLook
            [self closeQuickLookIfOwned];
            return YES;
        }
    }
    return NO;
}

- (void)dealloc {
    [self dismissAnimated:NO];
}

- (NSRect)panelFrame {
    return self.panel ? self.panel.frame : NSZeroRect;
}

- (BOOL)panelIgnoresMouseEvents {
    return self.panel ? self.panel.ignoresMouseEvents : YES;
}

- (void)updateFanMousePassthroughAtScreenPoint:(NSPoint)screenPt {
    if (!self.expanded || !self.activeModeIsFan || !self.panel || !self.fanCanvasView) {
        return;
    }
    DKFanCanvasView *canvas = self.fanCanvasView;
    if (canvas.pressedItem != nil || canvas.dragStarted) {
        if (self.panel.ignoresMouseEvents) {
            self.panel.ignoresMouseEvents = NO;
        }
        return;
    }
    NSRect pf = self.panel.frame;
    BOOL overItem = NO;
    if (NSPointInRect(screenPt, pf)) {
        NSPoint local = [self.panel convertPointFromScreen:screenPt];
        overItem = ([canvas itemLayerAtLocalPoint:local] != nil);
        if (overItem) {
            [canvas updateHoverAtLocalPoint:local];
        } else if (canvas.hoveredItem) {
            canvas.hoveredItem.highlighted = NO;
            canvas.hoveredItem = nil;
            [NSCursor.arrowCursor set];
        }
    } else if (canvas.hoveredItem) {
        canvas.hoveredItem.highlighted = NO;
        canvas.hoveredItem = nil;
        [NSCursor.arrowCursor set];
    }
    BOOL shouldIgnore = !overItem;
    if (self.panel.ignoresMouseEvents != shouldIgnore) {
        self.panel.ignoresMouseEvents = shouldIgnore;
    }
}

- (BOOL)isDarkAppearance {
    NSAppearance *app = NSApp.effectiveAppearance;
    return [[app bestMatchFromAppearancesWithNames:@[NSAppearanceNameDarkAqua, NSAppearanceNameAqua]]
            isEqualToString:NSAppearanceNameDarkAqua];
}

- (void)pinActiveStack {
    self.openedByHover = NO;
}

- (BOOL)containsOrBridgesScreenPoint:(NSPoint)screenPt {
    if (!self.expanded || !self.panel) return NO;
    NSRect pf = self.panel.frame;
    if (NSPointInRect(screenPt, NSInsetRect(pf, -10.0, -10.0))) {
        return YES;
    }
    NSRect bridge = NSUnionRect(self.anchorRect, pf);
    return NSPointInRect(screenPt, NSInsetRect(bridge, -10.0, -10.0));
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
    if (self.fanMouseGlobalMonitor) {
        [NSEvent removeMonitor:self.fanMouseGlobalMonitor];
        self.fanMouseGlobalMonitor = nil;
    }
    if (self.fanMouseLocalMonitor) {
        [NSEvent removeMonitor:self.fanMouseLocalMonitor];
        self.fanMouseLocalMonitor = nil;
    }
}

- (void)dismiss {
    [self dismissAnimated:NO];
}

- (void)dismissAnimated:(BOOL)animated {
    BOOL wasExpanded = self.expanded;
    BOOL wasFan = self.activeModeIsFan;
    NSArray<DKFanItemLayer *> *layersToCollapse = [self.fanLayers copy];
    CGPoint basePt = self.fanBaseCenterInPanel;
    BOOL curveRight = self.fanCurveRight;
    CGFloat collapsedSz = MAX(32.0, self.fanCollapsedTileSize);

    [self closeQuickLookIfOwned];
    [self removeMonitors];
    [self.drillStack removeAllObjects];
    [self.fanLayers removeAllObjects];
    [self.gridCellViews removeAllObjects];
    self.gridAllItems = @[];
    self.gridFilteredItems = @[];
    self.gridFilterQuery = @"";
    self.selectedFanIndex = -1;
    self.selectedGridIndex = -1;
    self.hoveredGridURL = nil;
    self.activeTile = nil;
    self.expanded = NO;
    self.openedByHover = NO;
    self.pointerInsideStack = NO;
    self.activeModeIsFan = NO;

    NSPanel *p = self.panel;
    self.panel = nil;
    self.fanCanvasView = nil;

    if (p) {
        BOOL reduceMotion = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
        if (animated && !reduceMotion && wasExpanded) {
            if (wasFan && layersToCollapse.count > 0) {
                // Exact 1:1 DOCKStackFanAnimator::collapse: (0x100064d90..0x100065520):
                // Reverse CGPathAddArc along R=3000 circle back into Dock tile center while rotating back to 0
                // and folding textBackgroundLayer smoothly into the icon edge!
                const double dur = DK_FAN_EXPAND_DURATION;
                const double R = DK_FAN_ARC_RADIUS;
                CAMediaTimingFunction *timing = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
                CGFloat circleCX = curveRight ? (basePt.x + R) : (basePt.x - R);
                CGFloat circleCY = basePt.y;
                double endAngle = curveRight ? M_PI : 0.0;

                [CATransaction begin];
                [CATransaction setAnimationDuration:dur];
                [CATransaction setAnimationTimingFunction:timing];
                [CATransaction setCompletionBlock:^{
                    [p orderOut:nil];
                }];

                CGFloat collapsedScale = MAX(0.5, MIN(1.0, collapsedSz / DK_FAN_SLOT_HEIGHT));
                CATransform3D collapsedTransform = CATransform3DMakeScale(collapsedScale, collapsedScale, 1.0);

                for (DKFanItemLayer *item in layersToCollapse) {
                    CALayer *pres = item.presentationLayer ?: item;
                    CGPoint curPos = pres.position;
                    CATransform3D curXform = pres.transform;
                    float curOp = pres.opacity;
                    double startAngle = atan2(curPos.y - circleCY, curPos.x - circleCX);

                    CGMutablePathRef rawArc = CGPathCreateMutable();
                    CGPathAddArc(rawArc, NULL, circleCX, circleCY, R, startAngle, endAngle, !curveRight);

                    DKFanCollapsePathCtx pctx = { CGPathCreateMutable(), curPos };
                    CGPathApply(rawArc, &pctx, DKFanCollapsePathApplier);
                    CGPathRelease(rawArc);

                    CAKeyframeAnimation *posAnim = [CAKeyframeAnimation animationWithKeyPath:@"position"];
                    posAnim.path = pctx.dstPath;
                    posAnim.duration = dur;
                    posAnim.timingFunction = timing;
                    CGPathRelease(pctx.dstPath);

                    CABasicAnimation *rotAnim = [CABasicAnimation animationWithKeyPath:@"transform"];
                    rotAnim.fromValue = [NSValue valueWithCATransform3D:curXform];
                    rotAnim.toValue = [NSValue valueWithCATransform3D:collapsedTransform];
                    rotAnim.duration = dur;
                    rotAnim.timingFunction = timing;

                    // Exact 0x10006508c..0x100065148: label pill folds into icon edge (Identity -> Scale(1e-5))
                    CALayer *pillPres = item.textBackgroundLayer.presentationLayer ?: item.textBackgroundLayer;
                    CABasicAnimation *pillScale = [CABasicAnimation animationWithKeyPath:@"transform"];
                    pillScale.fromValue = [NSValue valueWithCATransform3D:pillPres.transform];
                    pillScale.toValue = [NSValue valueWithCATransform3D:CATransform3DMakeScale(1e-5, 1e-5, 1.0)];
                    pillScale.duration = dur;
                    pillScale.timingFunction = timing;

                    CABasicAnimation *pillOp = [CABasicAnimation animationWithKeyPath:@"opacity"];
                    pillOp.fromValue = @(pillPres.opacity);
                    pillOp.toValue = @0.0;
                    pillOp.duration = dur * 0.65;
                    pillOp.timingFunction = timing;

                    // Exact 0x1000651d8..0x10006520c: item fades smoothly over final 2/3 of collapse
                    CABasicAnimation *itemOp = [CABasicAnimation animationWithKeyPath:@"opacity"];
                    itemOp.fromValue = @(curOp);
                    itemOp.toValue = @0.0;
                    itemOp.beginTime = CACurrentMediaTime() + (dur / 3.0);
                    itemOp.duration = (2.0 * dur) / 3.0;
                    itemOp.fillMode = kCAFillModeBoth;
                    itemOp.removedOnCompletion = NO;

                    [CATransaction begin];
                    [CATransaction setDisableActions:YES];
                    item.position = basePt;
                    item.transform = collapsedTransform;
                    item.textBackgroundLayer.transform = CATransform3DMakeScale(1e-5, 1e-5, 1.0);
                    item.textBackgroundLayer.opacity = 0.0f;
                    [CATransaction commit];

                    [item addAnimation:posAnim forKey:@"position"];
                    [item addAnimation:rotAnim forKey:@"transform"];
                    [item addAnimation:itemOp forKey:@"opacity"];
                    [item.textBackgroundLayer addAnimation:pillScale forKey:@"transform"];
                    [item.textBackgroundLayer addAnimation:pillOp forKey:@"opacity"];
                }

                [CATransaction commit];
            } else {
                [NSAnimationContext runAnimationGroup:^(NSAnimationContext *ctx) {
                    ctx.duration = 0.14;
                    ctx.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseIn];
                    p.animator.alphaValue = 0.0;
                } completionHandler:^{
                    [p orderOut:nil];
                }];
            }
        } else {
            [p orderOut:nil];
        }
    }

    if (wasExpanded && self.onDismiss) {
        self.onDismiss();
    }
}

- (void)installDismissMonitors {
    if (self.globalClickMonitor) return;
    __weak typeof(self) weakSelf = self;
    self.globalClickMonitor = [NSEvent addGlobalMonitorForEventsMatchingMask:NSEventMaskLeftMouseDown | NSEventMaskRightMouseDown
                                                                     handler:^(NSEvent *event) {
        (void)event;
        __strong typeof(weakSelf) s = weakSelf;
        if (!s || !s.expanded) return;
        NSPoint loc = NSEvent.mouseLocation;
        if (!s.panel || s.panel.ignoresMouseEvents || !NSPointInRect(loc, s.panel.frame)) {
            [s dismissAnimated:YES];
        }
    }];
    if (self.activeModeIsFan && !self.fanMouseGlobalMonitor) {
        NSEventMask mmMask = NSEventMaskMouseMoved | NSEventMaskLeftMouseDragged;
        self.fanMouseGlobalMonitor = [NSEvent addGlobalMonitorForEventsMatchingMask:mmMask handler:^(NSEvent *event) {
            (void)event;
            [weakSelf updateFanMousePassthroughAtScreenPoint:NSEvent.mouseLocation];
        }];
        self.fanMouseLocalMonitor = [NSEvent addLocalMonitorForEventsMatchingMask:mmMask handler:^NSEvent * _Nullable(NSEvent *event) {
            [weakSelf updateFanMousePassthroughAtScreenPoint:NSEvent.mouseLocation];
            return event;
        }];
    }
    self.localKeyMonitor = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown
                                                                 handler:^NSEvent * _Nullable(NSEvent *event) {
        __strong typeof(weakSelf) s = weakSelf;
        if (!s || !s.expanded) return event;
        NSEventModifierFlags mods = event.modifierFlags & NSEventModifierFlagDeviceIndependentFlagsMask;
        BOOL hasCmdOrCtrl = ((mods & (NSEventModifierFlagCommand | NSEventModifierFlagControl)) != 0);

        // Space (keyCode 49) toggles macOS QuickLook preview for hovered/selected item
        if (event.keyCode == 49 && !hasCmdOrCtrl && (s.activeModeIsFan || s.gridFilterQuery.length == 0)) {
            if ([s toggleQuickLookForCurrentItem]) {
                return nil;
            }
        }

        if (!s.activeModeIsFan) {
            // Grid keyboard navigation + live type-to-filter + 2-stage Escape
            if (event.keyCode == 123 || event.keyCode == 124 || event.keyCode == 125 || event.keyCode == 126) {
                if (s.gridFilteredItems.count > 0) {
                    NSInteger cols = MAX(1, s.gridCols);
                    NSInteger maxIdx = (NSInteger)s.gridFilteredItems.count - 1;
                    NSInteger cur = (s.selectedGridIndex < 0) ? 0 : s.selectedGridIndex;
                    if (event.keyCode == 123) cur = MAX(0, cur - 1);
                    else if (event.keyCode == 124) cur = MIN(maxIdx, cur + 1);
                    else if (event.keyCode == 126) cur = MAX(0, cur - cols);
                    else if (event.keyCode == 125) cur = MIN(maxIdx, cur + cols);
                    [s selectGridItemAtIndex:cur];
                }
                return nil;
            }
            if (event.keyCode == 36 && s.selectedGridIndex >= 0 && (NSUInteger)s.selectedGridIndex < s.gridFilteredItems.count) {
                NSURL *u = s.gridFilteredItems[(NSUInteger)s.selectedGridIndex];
                NSNumber *isDirNum = nil;
                if (u.isFileURL) [u getResourceValue:&isDirNum forKey:NSURLIsDirectoryKey error:NULL];
                BOOL isDir = isDirNum.boolValue && ![u.pathExtension.lowercaseString isEqualToString:@"app"];
                if (isDir) {
                    [s drillIntoFolderPath:u.path];
                } else {
                    [s dismissAnimated:YES];
                    [NSWorkspace.sharedWorkspace openURL:u];
                }
                return nil;
            }
            if (!hasCmdOrCtrl && [s handleGridFilterKeyDownCharacter:event.charactersIgnoringModifiers keyCode:event.keyCode]) {
                return nil;
            }
        }

        if (event.keyCode == 53) { // Escape
            if (s.ownsQuickLookPanel) {
                [s closeQuickLookIfOwned];
            } else {
                [s dismissAnimated:YES];
            }
            return nil;
        }
        if (s.activeModeIsFan && s.fanLayers.count > 0) {
            if (event.keyCode == 126) { // Up arrow
                NSInteger next = (s.selectedFanIndex < 0) ? 0 : MIN((NSInteger)s.fanLayers.count - 1, s.selectedFanIndex + 1);
                [s selectFanRowAtIndex:next];
                return nil;
            } else if (event.keyCode == 125) { // Down arrow
                NSInteger next = (s.selectedFanIndex <= 0) ? 0 : (s.selectedFanIndex - 1);
                [s selectFanRowAtIndex:next];
                return nil;
            } else if (event.keyCode == 36 && s.selectedFanIndex >= 0 && (NSUInteger)s.selectedFanIndex < s.fanLayers.count) {
                DKFanItemLayer *item = s.fanLayers[(NSUInteger)s.selectedFanIndex];
                NSURL *u = item.fileURL;
                [s dismissAnimated:YES];
                if (u) [NSWorkspace.sharedWorkspace openURL:u];
                return nil;
            }
        }
        return event;
    }];
}

- (void)selectFanRowAtIndex:(NSInteger)idx {
    self.selectedFanIndex = idx;
    for (NSUInteger i = 0; i < self.fanLayers.count; ++i) {
        self.fanLayers[i].highlighted = ((NSInteger)i == idx);
    }
    [self updateQuickLookIfVisible];
}

- (void)selectGridItemAtIndex:(NSInteger)idx {
    self.selectedGridIndex = idx;
    for (NSUInteger i = 0; i < self.gridCellViews.count; ++i) {
        self.gridCellViews[i].selected = ((NSInteger)i == idx);
    }
    [self updateQuickLookIfVisible];
}

- (BOOL)handleGridFilterKeyDownCharacter:(nullable NSString *)chars keyCode:(unsigned short)keyCode {
    if (!self.expanded || self.activeModeIsFan) return NO;
    // Two-stage Escape: 1st clears active filter query; 2nd dismisses Stack cleanly.
    if (keyCode == 53) {
        if (self.ownsQuickLookPanel) {
            [self closeQuickLookIfOwned];
            return YES;
        }
        if (self.gridFilterQuery.length > 0) {
            self.gridFilterQuery = @"";
            [self applyGridFilterAndRefresh];
            return YES;
        }
        [self dismissAnimated:YES];
        return YES;
    }
    // Backspace (keyCode 51) edits active filter query
    if (keyCode == 51) {
        if (self.gridFilterQuery.length > 0) {
            NSRange lastChar = [self.gridFilterQuery rangeOfComposedCharacterSequenceAtIndex:self.gridFilterQuery.length - 1];
            self.gridFilterQuery = [self.gridFilterQuery substringToIndex:lastChar.location];
            [self applyGridFilterAndRefresh];
            return YES;
        }
        return NO;
    }
    // Printable character appends to live filter query
    if (chars.length > 0) {
        unichar ch = [chars characterAtIndex:0];
        if (ch >= 0x20 && ch != 0x7F && !(ch >= 0xF700 && ch <= 0xF8FF)) {
            if (ch == ' ' && self.gridFilterQuery.length == 0) {
                return NO; // leading Space triggers QuickLook instead of filtering by space
            }
            self.gridFilterQuery = [self.gridFilterQuery stringByAppendingString:chars];
            [self applyGridFilterAndRefresh];
            return YES;
        }
    }
    return NO;
}

- (void)applyGridFilterAndRefresh {
    self.gridFilteredItems = [DKStackController filterURLs:self.gridAllItems matchingQuery:self.gridFilterQuery];
    self.selectedGridIndex = (self.gridFilteredItems.count > 0 && self.gridFilterQuery.length > 0) ? 0 : -1;
    self.hoveredGridURL = nil;

    BOOL hasQuery = (self.gridFilterQuery.length > 0);
    self.gridSearchPillView.hidden = !hasQuery;
    if (hasQuery) {
        self.gridSearchLabel.stringValue = [NSString stringWithFormat:@"%@", self.gridFilterQuery];
    }
    if (self.gridCountField) {
        NSUInteger n = self.gridFilteredItems.count;
        self.gridCountField.stringValue = (n == 1) ? @"1 item" : [NSString stringWithFormat:@"%lu items", (unsigned long)n];
    }
    [self rebuildGridDocumentView];
    [self updateQuickLookIfVisible];
}

- (void)clearGridFilterClicked:(id)sender {
    (void)sender;
    if (self.gridFilterQuery.length > 0) {
        self.gridFilterQuery = @"";
        [self applyGridFilterAndRefresh];
    }
}

- (void)rebuildGridDocumentView {
    NSScrollView *scroll = self.gridScrollView;
    if (!scroll) return;
    [self.gridCellViews removeAllObjects];

    NSArray<NSURL *> *items = self.gridFilteredItems ?: @[];
    int cols = MAX(1, self.gridCols);
    CGFloat cellSz = MAX(40.0, self.gridCellSize);
    CGFloat contentW = MAX(200.0, self.gridContentW);
    CGFloat visibleGridH = MAX(100.0, self.gridVisibleH);
    int totalRows = (int)ceil((double)MAX((size_t)1, items.count) / (double)cols);
    CGFloat docH = MAX(visibleGridH, totalRows * cellSz);
    scroll.hasVerticalScroller = (docH > visibleGridH + 1.0);

    NSView *doc = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, contentW, docH)];
    if (items.count == 0) {
        NSString *msg = (self.gridFilterQuery.length > 0)
            ? [NSString stringWithFormat:@"No matches for “%@”", self.gridFilterQuery]
            : NSLocalizedString(@"Empty Folder", nil);
        NSTextField *empty = [NSTextField labelWithString:msg];
        empty.font = [NSFont systemFontOfSize:13.0 weight:NSFontWeightMedium];
        empty.textColor = NSColor.secondaryLabelColor;
        empty.alignment = NSTextAlignmentCenter;
        empty.frame = NSMakeRect(0, (docH - 20.0) * 0.5, contentW, 20.0);
        [doc addSubview:empty];
    } else {
        __weak typeof(self) weakSelf = self;
        for (NSUInteger i = 0; i < items.count; ++i) {
            int col = (int)(i % (NSUInteger)cols);
            int row = (int)(i / (NSUInteger)cols);
            CGFloat cx = col * cellSz;
            CGFloat cy = docH - (row + 1) * cellSz;
            DKGridCellView *cell = [[DKGridCellView alloc] initWithFrame:NSMakeRect(cx, cy, cellSz, cellSz)
                                                                     url:items[i]
                                                                iconSize:self.gridIconSize
                                                                    dark:self.gridDark];
            cell.selected = ((NSInteger)i == self.selectedGridIndex);
            cell.onHover = ^(NSURL * _Nullable u, BOOL entering) {
                __strong typeof(weakSelf) s = weakSelf;
                if (!s) return;
                if (entering) {
                    s.hoveredGridURL = u;
                    [s updateQuickLookIfVisible];
                } else if (u && [s.hoveredGridURL isEqual:u]) {
                    s.hoveredGridURL = nil;
                }
            };
            cell.onSelect = ^(NSURL *url, BOOL isDir) {
                __strong typeof(weakSelf) s = weakSelf;
                if (!s) return;
                if (isDir) {
                    [s drillIntoFolderPath:url.path];
                } else {
                    [s dismissAnimated:YES];
                    [NSWorkspace.sharedWorkspace openURL:url];
                }
            };
            cell.onDragOutStarted = ^{
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(80 * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
                    [weakSelf dismissAnimated:YES];
                });
            };
            [doc addSubview:cell];
            [self.gridCellViews addObject:cell];
        }
    }
    scroll.documentView = doc;
    [doc scrollPoint:NSMakePoint(0, docH)];
}

- (void)toggleStackForTile:(DKTile *)tile
          anchorScreenRect:(NSRect)tileScreenRect
               orientation:(DKOrientation)orientation
                    screen:(NSScreen *)screen {
    if (self.expanded && self.activeTile == tile) {
        if (self.openedByHover) {
            [self pinActiveStack];
            return;
        }
        [self dismissAnimated:YES];
        return;
    }
    [self openStackForTile:tile
          anchorScreenRect:tileScreenRect
               orientation:orientation
                    screen:screen
             pinnedByClick:YES];
}

- (void)openStackForTile:(DKTile *)tile
        anchorScreenRect:(NSRect)tileScreenRect
             orientation:(DKOrientation)orientation
                  screen:(NSScreen *)screen
           pinnedByClick:(BOOL)pinnedByClick {
    if (self.expanded && self.activeTile == tile) {
        if (pinnedByClick) self.openedByHover = NO;
        return;
    }
    [self dismissAnimated:NO];
    if (!tile || (tile.recentsListType == 0 && tile.path.length == 0) || !screen) return;

    self.activeTile = tile;
    self.openedByHover = !pinnedByClick;
    self.anchorRect = tileScreenRect;
    self.orientation = orientation;
    self.screen = screen;
    [self.drillStack removeAllObjects];
    NSString *path = tile.path ?: @"";
    [self.drillStack addObject:path];

    NSArray<NSURL *> *contents = [DKActions resolvedItemsForStackTile:tile];
    DKStackShowAs effectiveMode = tile.showAs;
    if (effectiveMode == DKStackShowAsAutomatic) {
        if (orientation == DKOrientationBottom && contents.count > 0 && contents.count <= 9) {
            effectiveMode = DKStackShowAsFan;
        } else {
            effectiveMode = DKStackShowAsGrid;
        }
    }

    if (effectiveMode == DKStackShowAsList) {
        if (pinnedByClick) {
            [self showListMenuForPath:path contents:contents sortBy:tile.sortBy anchorRect:tileScreenRect];
        } else {
            [self showGridPanelForPath:path contents:contents anchorRect:tileScreenRect orientation:orientation screen:screen];
        }
    } else if (effectiveMode == DKStackShowAsFan && orientation == DKOrientationBottom &&
               (path.length > 0 || contents.count > 0)) {
        [self showFanPanelForPath:path contents:contents anchorRect:tileScreenRect screen:screen];
    } else {
        [self showGridPanelForPath:path contents:contents anchorRect:tileScreenRect orientation:orientation screen:screen];
    }
}

#pragma mark - List Mode (Cascading NSMenu)

- (NSMenu *)buildMenuForFolder:(NSString *)path
                        items:(NSArray<NSURL *> *)items
                       sortBy:(DKStackSortBy)sortBy
                        depth:(NSInteger)depth {
    NSMenu *menu = [[NSMenu alloc] initWithTitle:path.length > 0 ? path.lastPathComponent : self.activeTile.label];

    NSUInteger limit = MIN((NSUInteger)60, items.count);
    for (NSUInteger i = 0; i < limit; ++i) {
        NSURL *url = items[i];
        NSMenuItem *it = [[NSMenuItem alloc] initWithTitle:DKStackLabelForURL(url)
                                                    action:@selector(openMenuItemURL:)
                                             keyEquivalent:@""];
        it.target = self;
        it.representedObject = url;
        NSImage *ic = [DKStackIconForURL(url) copy];
        ic.size = NSMakeSize(16, 16);
        it.image = ic;

        NSNumber *isDir = nil;
        if (url.isFileURL) [url getResourceValue:&isDir forKey:NSURLIsDirectoryKey error:NULL];
        if (isDir.boolValue && ![url.pathExtension.lowercaseString isEqualToString:@"app"] && depth < 3) {
            it.submenu = [self buildMenuForFolder:url.path items:[DKActions sortedContentsOfFolderAtPath:url.path sortBy:sortBy]
                                           sortBy:sortBy depth:depth + 1];
        }
        [menu addItem:it];
    }
    if (items.count == 0) {
        NSMenuItem *empty = [[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"Empty Folder", nil) action:nil keyEquivalent:@""];
        empty.enabled = NO;
        [menu addItem:empty];
    }
    if (path.length > 0) {
        [menu addItem:NSMenuItem.separatorItem];
        NSMenuItem *openFinder = [[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"Open in Finder", nil)
                                                            action:@selector(openMenuItemURL:)
                                                     keyEquivalent:@""];
        openFinder.target = self;
        openFinder.representedObject = [NSURL fileURLWithPath:path];
        [menu addItem:openFinder];
    }
    return menu;
}

- (void)openMenuItemURL:(NSMenuItem *)sender {
    NSURL *url = sender.representedObject;
    if ([url isKindOfClass:[NSURL class]]) {
        [NSWorkspace.sharedWorkspace openURL:url];
    }
}

- (void)showListMenuForPath:(NSString *)path contents:(NSArray<NSURL *> *)contents sortBy:(DKStackSortBy)sortBy anchorRect:(NSRect)anchorRect {
    NSMenu *menu = [self buildMenuForFolder:path items:contents sortBy:sortBy depth:0];
    NSPoint pt = NSMakePoint(NSMinX(anchorRect), NSMaxY(anchorRect) + 8.0);
    [menu popUpMenuPositioningItem:nil atLocation:pt inView:nil];
}

#pragma mark - 1:1 Apple Dock.app Fan Mode (DOCKStackFanLayer + DOCKStackFanItemLayer + DOCKStackFanAnimator)

- (void)showFanPanelForPath:(NSString *)path
                   contents:(NSArray<NSURL *> *)contents
                 anchorRect:(NSRect)anchorRect
                     screen:(NSScreen *)screen {
    NSRect sf = screen.frame;
    NSRect vf = screen.visibleFrame;

    // Exact Dock.app constants from arm64e disassembly:
    //   slotHeight = 64pt (expandedFrameForStage: 0x100071fa0 -> 1/64)
    //   R = 3000pt circular arc (0x100072230 / 0x1000647e0)
    //   LTR always curves RIGHT (+dx) with tilted labels on LEFT (0x1000648a0..0x1000648d8)
    const double R = DK_FAN_ARC_RADIUS;
    const double R2 = R * R;
    const double slotSize = DK_FAN_SLOT_HEIGHT;
    const BOOL isRTL = (NSApp.userInterfaceLayoutDirection == NSUserInterfaceLayoutDirectionRightToLeft);

    // Base anchor is the exact center of the Dock folder tile!
    CGFloat anchorCenterX = round(NSMidX(anchorRect));
    CGFloat anchorCenterY = round(NSMidY(anchorRect));
    CGFloat collapsedTileSz = MAX(36.0, MIN(72.0, round(anchorRect.size.width)));

    double availAboveAnchor = MAX(180.0, NSMaxY(vf) - anchorCenterY - 44.0);
    size_t maxViewable = (size_t)MAX(1.0, MIN(10.0, floor((availAboveAnchor - slotSize * 0.5) / slotSize)));
    size_t finderRows = path.length > 0 ? 1 : 0;
    size_t fileSlots = MIN(contents.count, maxViewable - finderRows);
    size_t totalRows = fileSlots + finderRows; // + top "Open in Finder" / "N more in Finder…" circle node

    // Exact Apple Dock.app arc coordinates measured directly from anchorCenterY so EVERY item lies
    // strictly on the SAME R=3000 circle passing through (anchorCenterX, anchorCenterY)!
    // Item 0 sits right above the Dock folder tile (y_0 = collapsedTileSz * 0.5 + slotSize * 0.5 + 14pt).
    double y0 = floor(collapsedTileSz * 0.5 + slotSize * 0.5 + 14.0);
    double maxY = y0 + (double)(totalRows - 1) * slotSize;
    double maxDX = R - floor(sqrt(MAX(0.0, R2 - maxY * maxY)));

    // Exact Dock.app LTR direction: ALWAYS curve RIGHT (+dx) with tilted labels on LEFT so Stacks
    // positioned near the right edge of the Dock (like Downloads beside Trash) keep all 248pt labels
    // comfortably toward screen center! Flip ONLY for RTL or when the anchor is pinned to the far left edge.
    BOOL curveRight = !isRTL;
    if (curveRight && (anchorCenterX < NSMinX(sf) + 200.0)) {
        curveRight = NO;
    } else if (!curveRight && (anchorCenterX > NSMaxX(sf) - 200.0)) {
        curveRight = YES;
    }
    BOOL labelOnRight = !curveRight;

    // If a crowded Dock pushes Downloads very close to the right display edge, cap visible items
    // so the gentle +dx right arc still clears the display edge cleanly without flipping labels off-screen.
    if (curveRight) {
        while (totalRows > 2 && (anchorCenterX + maxDX + slotSize * 0.5 + 8.0 > NSMaxX(sf))) {
            totalRows -= 1;
            fileSlots = totalRows - 1;
            maxY = y0 + (double)(totalRows - 1) * slotSize;
            maxDX = R - floor(sqrt(MAX(0.0, R2 - maxY * maxY)));
        }
    } else {
        while (totalRows > 2 && (anchorCenterX - maxDX - slotSize * 0.5 - 8.0 < NSMinX(sf))) {
            totalRows -= 1;
            fileSlots = totalRows - 1;
            maxY = y0 + (double)(totalRows - 1) * slotSize;
            maxDX = R - floor(sqrt(MAX(0.0, R2 - maxY * maxY)));
        }
    }

    // Generous transparent canvas enclosing the Dock anchor + entire curved arc + tilted pills
    CGFloat leftExtent  = labelOnRight ? (CGFloat)(maxDX + slotSize + 36.0) : (CGFloat)(kDKFanMaxPillW + kDKFanPillGap + slotSize + 44.0);
    CGFloat rightExtent = labelOnRight ? (CGFloat)(kDKFanMaxPillW + kDKFanPillGap + slotSize + 44.0) : (CGFloat)(maxDX + slotSize + 36.0);
    CGFloat bottomExtent = ceil(collapsedTileSz * 0.5 + 16.0);
    CGFloat topExtent = ceil(maxY + slotSize + 44.0);

    CGFloat panelX = round(anchorCenterX - leftExtent);
    CGFloat panelY = round(anchorCenterY - bottomExtent);
    CGFloat panelW = ceil(leftExtent + rightExtent);
    CGFloat panelH = ceil(bottomExtent + topExtent);

    // Clamp panel safely inside display bounds while keeping basePt locked to exact Dock folder center
    if (panelX < sf.origin.x) {
        CGFloat diff = sf.origin.x - panelX;
        panelX = sf.origin.x;
        leftExtent -= diff;
    }
    if (panelX + panelW > NSMaxX(sf)) {
        panelW = NSMaxX(sf) - panelX;
    }
    if (panelY < sf.origin.y) {
        CGFloat diff = sf.origin.y - panelY;
        panelY = sf.origin.y;
        bottomExtent -= diff;
    }
    if (panelY + panelH > NSMaxY(sf)) {
        panelH = NSMaxY(sf) - panelY;
    }

    CGPoint basePt = CGPointMake(round(anchorCenterX - panelX), round(anchorCenterY - panelY));

    NSPanel *p = [[NSPanel alloc] initWithContentRect:NSMakeRect(panelX, panelY, panelW, panelH)
                                            styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
                                              backing:NSBackingStoreBuffered
                                                defer:NO];
    p.opaque = NO;
    p.backgroundColor = NSColor.clearColor;
    p.hasShadow = NO;
    // Empty transparent canvas around the curved Fan arc starts click-through so apps underneath
    // remain interactive and clicking empty sky dismisses the Fan cleanly!
    p.ignoresMouseEvents = YES;
    p.level = kCGDockWindowLevel + 3;
    p.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces |
                           NSWindowCollectionBehaviorTransient |
                           NSWindowCollectionBehaviorFullScreenAuxiliary;

    DKFanCanvasView *canvas = [[DKFanCanvasView alloc] initWithFrame:NSMakeRect(0, 0, panelW, panelH)];
    __weak typeof(self) weakSelf = self;
    canvas.onEnter = ^{
        __strong typeof(weakSelf) s = weakSelf;
        if (!s) return;
        s.pointerInsideStack = YES;
        if (s.onPointerEntered) s.onPointerEntered();
    };
    canvas.onExit = ^{
        __strong typeof(weakSelf) s = weakSelf;
        if (!s) return;
        s.pointerInsideStack = NO;
        if (s.onPointerExited) s.onPointerExited();
    };
    canvas.onHoverIndex = ^(NSInteger idx) {
        __strong typeof(weakSelf) s = weakSelf;
        if (s) {
            s.selectedFanIndex = idx;
            [s updateQuickLookIfVisible];
        }
    };
    canvas.onClickItem = ^(DKFanItemLayer *item) {
        NSURL *clickedURL = item.fileURL;
        [weakSelf dismissAnimated:YES];
        if (clickedURL) {
            [NSWorkspace.sharedWorkspace openURL:clickedURL];
        }
    };
    canvas.onClickEmpty = ^{
        [weakSelf dismissAnimated:YES];
    };
    canvas.onDragOutStarted = ^{
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(80 * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
            [weakSelf dismissAnimated:YES];
        });
    };
    p.contentView = canvas;
    self.fanCanvasView = canvas;

    BOOL dark = [self isDarkAppearance];
    BOOL reduceMotion = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
    CGFloat scale = screen.backingScaleFactor ?: 2.0;

    [self.fanLayers removeAllObjects];
    self.activeModeIsFan = YES;
    self.fanCurveRight = curveRight;
    self.fanBaseCenterInPanel = basePt;
    self.fanCollapsedTileSize = collapsedTileSz;

    CGFloat collapsedScale = MAX(0.5, MIN(1.0, collapsedTileSz / (CGFloat)slotSize));
    CATransform3D collapsedTransform = CATransform3DMakeScale(collapsedScale, collapsedScale, 1.0);

    // Step 1: Build all pure CALayer items at their collapsed Dock-tile starting state (0x1000644a0..0x100064724)
    [CATransaction begin];
    [CATransaction setDisableActions:YES];

    for (size_t i = 0; i < totalRows; ++i) {
        BOOL isFinderRow = finderRows > 0 && i == totalRows - 1;
        NSURL *u = isFinderRow ? [NSURL fileURLWithPath:path] : contents[i];
        NSString *title = isFinderRow
            ? (contents.count > fileSlots
               ? [NSString stringWithFormat:NSLocalizedString(@"%lu more in Finder…", nil), (unsigned long)(contents.count - fileSlots)]
               : NSLocalizedString(@"Open in Finder", nil))
            : DKStackLabelForURL(u);
        NSImage *placeholder = isFinderRow
            ? DKRenderOpenInFinderCircleIcon(dark)
            : DKStackIconForURL(u);

        // Exact DOCKStackFanLayer::layout + DOCKStackFanAnimator::expand: arc math (0x100064868..0x100064930)
        double y = y0 + (double)i * slotSize;
        double under = MAX(0.0, R2 - y * y);
        double dx = R - floor(sqrt(under));
        double rawAngle = atan(y / (R - dx));
        double angle = curveRight ? -rawAngle : rawAngle;

        CGPoint targetPos = CGPointMake(
            floor(curveRight ? (basePt.x + dx) : (basePt.x - dx)),
            floor(basePt.y + y)
        );

        DKFanItemLayer *item = [[DKFanItemLayer alloc] initWithURL:u
                                                             title:title
                                                       placeholder:placeholder
                                                          slotSize:(CGFloat)slotSize
                                                             isRTL:labelOnRight
                                                    isOpenInFinder:isFinderRow
                                                              dark:dark
                                                             scale:scale];
        item.itemIndex = i;
        item.targetAngleRad = angle;
        item.targetPosition = targetPos;
        item.zPosition = (CGFloat)(totalRows - i); // bottom-most item sits cleanly above upper items during fan bloom

        if (reduceMotion) {
            item.position = targetPos;
            item.transform = CATransform3DMakeRotation(angle, 0.0, 0.0, 1.0);
            item.opacity = 1.0f;
            item.textBackgroundLayer.transform = CATransform3DIdentity;
            item.textBackgroundLayer.opacity = 1.0f;
        } else {
            // Exact collapsed start state inside the Dock folder icon!
            item.position = basePt;
            item.transform = collapsedTransform;
            item.opacity = 0.0f;
            item.textBackgroundLayer.transform = CATransform3DMakeScale(1e-5, 1e-5, 1.0);
            item.textBackgroundLayer.opacity = 0.0f;
        }

        [canvas.layer addSublayer:item];
        [canvas.itemLayers addObject:item];
        [self.fanLayers addObject:item];
    }

    [CATransaction commit];

    self.panel = p;
    self.expanded = YES;
    [p orderFrontRegardless];

    // Step 2: Drive exact 1:1 DOCKStackFanAnimator::expand: with EXPLICIT synchronized CAAnimations!
    // Position sweeps along exact CGPathAddArc(R=3000) while explicit transform scales collapsedScale -> 1.0
    // AND rotates 0 -> angle in 100% mathematical lockstep with the circle normal from frame 0 to completion!
    if (!reduceMotion) {
        const double dur = DK_FAN_EXPAND_DURATION;
        CAMediaTimingFunction *timing = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
        CAMediaTimingFunction *fadeTiming = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
        CGFloat circleCX = curveRight ? (basePt.x + R) : (basePt.x - R);
        CGFloat circleCY = basePt.y;
        double startAngle = curveRight ? M_PI : 0.0;

        [CATransaction begin];
        [CATransaction setDisableActions:YES];

        for (DKFanItemLayer *item in self.fanLayers) {
            CGPoint tgt = item.targetPosition;
            double endAngle = atan2(tgt.y - circleCY, tgt.x - circleCX);
            CATransform3D targetTransform = CATransform3DMakeRotation(item.targetAngleRad, 0.0, 0.0, 1.0);

            CGMutablePathRef rawArc = CGPathCreateMutable();
            CGPathAddArc(rawArc, NULL, circleCX, circleCY, R, startAngle, endAngle, curveRight);

            DKFanExpandPathCtx pctx = { CGPathCreateMutable(), tgt };
            CGPathApply(rawArc, &pctx, DKFanExpandPathApplier);
            CGPathRelease(rawArc);

            CAKeyframeAnimation *posAnim = [CAKeyframeAnimation animationWithKeyPath:@"position"];
            posAnim.path = pctx.dstPath;
            posAnim.duration = dur;
            posAnim.timingFunction = timing;
            CGPathRelease(pctx.dstPath);

            CABasicAnimation *rotAnim = [CABasicAnimation animationWithKeyPath:@"transform"];
            rotAnim.fromValue = [NSValue valueWithCATransform3D:collapsedTransform];
            rotAnim.toValue = [NSValue valueWithCATransform3D:targetTransform];
            rotAnim.duration = dur;
            rotAnim.timingFunction = timing;

            CABasicAnimation *itemOp = [CABasicAnimation animationWithKeyPath:@"opacity"];
            itemOp.fromValue = @0.0;
            itemOp.toValue = @1.0;
            itemOp.duration = dur * 0.30;
            itemOp.timingFunction = fadeTiming;

            // Exact 0x100064a8c..0x100064b0c: tilted pill unfurls smoothly out of the icon edge
            CABasicAnimation *pillScale = [CABasicAnimation animationWithKeyPath:@"transform"];
            pillScale.fromValue = [NSValue valueWithCATransform3D:CATransform3DMakeScale(1e-5, 1e-5, 1.0)];
            pillScale.toValue = [NSValue valueWithCATransform3D:CATransform3DIdentity];
            pillScale.duration = dur;
            pillScale.timingFunction = timing;

            CABasicAnimation *pillOp = [CABasicAnimation animationWithKeyPath:@"opacity"];
            pillOp.fromValue = @0.0;
            pillOp.toValue = @1.0;
            pillOp.duration = dur * 0.85;
            pillOp.timingFunction = timing;

            // Set final model values cleanly with implicit actions disabled, then attach explicit animations
            item.position = tgt;
            item.transform = targetTransform;
            item.opacity = 1.0f;
            item.textBackgroundLayer.transform = CATransform3DIdentity;
            item.textBackgroundLayer.opacity = 1.0f;

            [item addAnimation:posAnim forKey:@"position"];
            [item addAnimation:rotAnim forKey:@"transform"];
            [item addAnimation:itemOp forKey:@"opacity"];
            [item.textBackgroundLayer addAnimation:pillScale forKey:@"transform"];
            [item.textBackgroundLayer addAnimation:pillOp forKey:@"opacity"];
        }

        [CATransaction commit];
    }

    [self installDismissMonitors];
    [self updateFanMousePassthroughAtScreenPoint:NSEvent.mouseLocation];
}

#pragma mark - 1:1 Apple Dock Grid Mode (DOCKStackGridLayer._sizeForStage: + QuickLook + Drag-Out)

- (void)showGridPanelForPath:(NSString *)path
                    contents:(NSArray<NSURL *> *)contents
                  anchorRect:(NSRect)anchorRect
                 orientation:(DKOrientation)orientation
                      screen:(NSScreen *)screen {
    NSRect vf = screen.visibleFrame;
    double maxStageW = MIN(760.0, vf.size.width * 0.72);
    double maxStageH = MIN(520.0, vf.size.height * 0.65);

    DKGridLayoutMetrics gm = DKStackGridComputeLayout(MAX((size_t)1, contents.count), maxStageW, maxStageH, 1);
    CGFloat headerH = 40.0;
    CGFloat footerH = 34.0;
    CGFloat pad = 16.0;

    CGFloat contentW = MAX(300.0, gm.gridWidth);
    CGFloat visibleGridH = MIN(maxStageH, gm.gridHeight);
    CGFloat panelW = ceil(contentW + 2.0 * pad);
    CGFloat panelH = ceil(visibleGridH + headerH + footerH + 2.0 * pad);

    CGFloat x = 0.0, y = 0.0;
    if (orientation == DKOrientationBottom) {
        x = round(NSMidX(anchorRect) - panelW * 0.5);
        y = round(NSMaxY(anchorRect) + 12.0);
    } else if (orientation == DKOrientationLeft) {
        x = round(NSMaxX(anchorRect) + 12.0);
        y = round(NSMidY(anchorRect) - panelH * 0.5);
    } else {
        x = round(NSMinX(anchorRect) - 12.0 - panelW);
        y = round(NSMidY(anchorRect) - panelH * 0.5);
    }

    if (x < vf.origin.x + 12.0) x = vf.origin.x + 12.0;
    if (x + panelW > NSMaxX(vf) - 12.0) x = NSMaxX(vf) - 12.0 - panelW;
    if (y < vf.origin.y + 12.0) y = vf.origin.y + 12.0;
    if (y + panelH > NSMaxY(vf) - 12.0) y = NSMaxY(vf) - 12.0 - panelH;

    NSRect targetFrame = NSMakeRect(x, y, panelW, panelH);

    NSPanel *p = [[NSPanel alloc] initWithContentRect:targetFrame
                                            styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
                                              backing:NSBackingStoreBuffered
                                                defer:NO];
    p.opaque = NO;
    p.backgroundColor = NSColor.clearColor;
    p.hasShadow = YES;
    p.level = kCGDockWindowLevel + 3;
    p.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces |
                           NSWindowCollectionBehaviorTransient |
                           NSWindowCollectionBehaviorFullScreenAuxiliary;

    BOOL dark = [self isDarkAppearance];
    p.appearance = [NSAppearance appearanceNamed:dark ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua];

    DKStackTrackingRootView *root = [[DKStackTrackingRootView alloc] initWithFrame:NSMakeRect(0, 0, panelW, panelH)];
    root.wantsLayer = YES;
    __weak typeof(self) weakSelf = self;
    root.onEnter = ^{
        __strong typeof(weakSelf) s = weakSelf;
        if (!s) return;
        s.pointerInsideStack = YES;
        if (s.onPointerEntered) s.onPointerEntered();
    };
    root.onExit = ^{
        __strong typeof(weakSelf) s = weakSelf;
        if (!s) return;
        s.pointerInsideStack = NO;
        if (s.onPointerExited) s.onPointerExited();
    };
    p.contentView = root;

    // Exact Dock.app Stack Grid backdrop per macOS era:
    // - macOS 26/27: ECCartoucheGlassLayerController size=2 (Liquid Glass, cornerRadius = 26.0pt)
    // - macOS 14/15: ECCartoucheBackdropLayerController (NSVisualEffectView, cornerRadius = 16.0pt)
    if (NSClassFromString(@"NSGlassEffectView") != Nil) {
        DKGlassFloorView *glassBg = [[DKGlassFloorView alloc] initWithFrame:root.bounds];
        glassBg.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        glassBg.glassStyle = DKGlassStyleLiquidSquircle;
        glassBg.darkAppearance = dark;
        glassBg.cornerRadius = 26.0;
        p.hasShadow = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceTransparency;
        [root addSubview:glassBg];
    } else {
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
    }

    if (self.drillStack.count > 1) {
        NSButton *backBtn = [NSButton buttonWithTitle:@"←" target:self action:@selector(drillBackClicked:)];
        backBtn.bezelStyle = NSBezelStyleRecessed;
        backBtn.frame = NSMakeRect(pad, panelH - headerH - 2.0, 34.0, 24.0);
        [root addSubview:backBtn];
    }

    NSTextField *titleFld = [NSTextField labelWithString:(path.length > 0 ? path.lastPathComponent : self.activeTile.label) ?: @""];
    titleFld.font = [NSFont systemFontOfSize:14.0 weight:NSFontWeightSemibold];
    titleFld.textColor = dark ? [NSColor colorWithWhite:0.98 alpha:0.94] : [NSColor colorWithWhite:0.08 alpha:0.94];
    titleFld.alignment = NSTextAlignmentCenter;
    titleFld.frame = NSMakeRect(pad + 40.0, panelH - headerH, panelW - 2.0 * (pad + 40.0), 22.0);
    [root addSubview:titleFld];

    NSString *countText = (contents.count == 1)
        ? @"1 item"
        : [NSString stringWithFormat:@"%lu items", (unsigned long)contents.count];
    NSTextField *cntFld = [NSTextField labelWithString:countText];
    cntFld.font = [NSFont systemFontOfSize:11.0 weight:NSFontWeightMedium];
    cntFld.textColor = dark ? [NSColor colorWithWhite:0.86 alpha:0.55] : [NSColor colorWithWhite:0.20 alpha:0.55];
    cntFld.alignment = NSTextAlignmentRight;
    cntFld.frame = NSMakeRect(panelW - pad - 72.0, panelH - headerH + 2.0, 72.0, 18.0);
    [root addSubview:cntFld];
    self.gridCountField = cntFld;

    // Compact translucent search pill displayed at top of Grid popover while typing to filter
    CGFloat pillW = MIN(220.0, panelW - 2.0 * (pad + 44.0));
    NSView *searchPill = [[NSView alloc] initWithFrame:NSMakeRect((panelW - pillW) * 0.5, panelH - headerH - 2.0, pillW, 24.0)];
    searchPill.wantsLayer = YES;
    searchPill.layer.cornerRadius = 12.0;
    searchPill.layer.backgroundColor = dark
        ? [NSColor colorWithWhite:0.14 alpha:0.88].CGColor
        : [NSColor colorWithWhite:0.96 alpha:0.92].CGColor;
    searchPill.layer.borderWidth = 0.5;
    searchPill.layer.borderColor = [NSColor.controlAccentColor colorWithAlphaComponent:0.55].CGColor;
    searchPill.hidden = YES;

    NSImageSymbolConfiguration *scfg = [NSImageSymbolConfiguration configurationWithPointSize:10.5 weight:NSFontWeightMedium];
    NSImageView *magView = [[NSImageView alloc] initWithFrame:NSMakeRect(8.0, 5.0, 14.0, 14.0)];
    magView.image = [[NSImage imageWithSystemSymbolName:@"magnifyingglass" accessibilityDescription:@"Filter"] imageWithSymbolConfiguration:scfg];
    magView.contentTintColor = dark ? [NSColor colorWithWhite:0.90 alpha:0.75] : [NSColor colorWithWhite:0.20 alpha:0.75];
    [searchPill addSubview:magView];

    NSTextField *searchLbl = [NSTextField labelWithString:@""];
    searchLbl.font = [NSFont systemFontOfSize:11.5 weight:NSFontWeightMedium];
    searchLbl.textColor = dark ? [NSColor colorWithWhite:0.98 alpha:0.95] : [NSColor colorWithWhite:0.08 alpha:0.95];
    searchLbl.lineBreakMode = NSLineBreakByTruncatingHead;
    searchLbl.frame = NSMakeRect(26.0, 4.0, MAX(40.0, pillW - 50.0), 16.0);
    [searchPill addSubview:searchLbl];

    NSButton *clrBtn = [NSButton buttonWithImage:[[NSImage imageWithSystemSymbolName:@"xmark.circle.fill" accessibilityDescription:@"Clear Filter"] imageWithSymbolConfiguration:scfg]
                                          target:self
                                          action:@selector(clearGridFilterClicked:)];
    clrBtn.bordered = NO;
    clrBtn.contentTintColor = dark ? [NSColor colorWithWhite:0.85 alpha:0.65] : [NSColor colorWithWhite:0.25 alpha:0.65];
    clrBtn.frame = NSMakeRect(pillW - 22.0, 4.0, 16.0, 16.0);
    [searchPill addSubview:clrBtn];
    [root addSubview:searchPill];
    self.gridSearchPillView = searchPill;
    self.gridSearchLabel = searchLbl;

    int cols = MAX(1, gm.columns);
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(pad, footerH + pad * 0.5, contentW, visibleGridH)];
    scroll.drawsBackground = NO;
    scroll.autohidesScrollers = YES;
    [root addSubview:scroll];

    self.gridAllItems = [contents copy];
    self.gridFilteredItems = [contents copy];
    self.gridFilterQuery = @"";
    self.selectedGridIndex = -1;
    self.hoveredGridURL = nil;
    self.gridScrollView = scroll;
    self.gridCols = cols;
    self.gridCellSize = gm.cellSize;
    self.gridIconSize = gm.iconSize;
    self.gridContentW = contentW;
    self.gridVisibleH = visibleGridH;
    self.gridDark = dark;
    [self rebuildGridDocumentView];

    NSButton *openBtn = [NSButton buttonWithTitle:NSLocalizedString(@"Open in Finder", nil)
                                           target:self
                                           action:@selector(openCurrentGridFolder:)];
    openBtn.bordered = NO;
    openBtn.font = [NSFont systemFontOfSize:12.0 weight:NSFontWeightMedium];
    openBtn.contentTintColor = dark ? [NSColor colorWithWhite:0.94 alpha:0.88] : [NSColor colorWithWhite:0.12 alpha:0.86];
    openBtn.wantsLayer = YES;
    openBtn.layer.cornerRadius = 11.0;
    openBtn.layer.backgroundColor = dark
        ? [NSColor colorWithWhite:1.0 alpha:0.10].CGColor
        : [NSColor colorWithWhite:0.0 alpha:0.06].CGColor;
    openBtn.frame = NSMakeRect((panelW - 136.0) * 0.5, 9.0, 136.0, 23.0);
    if (path.length > 0) [root addSubview:openBtn];

    self.activeModeIsFan = NO;
    self.panel = p;
    self.expanded = YES;

    BOOL reduceMotion = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
    if (!reduceMotion) {
        NSRect startFrame = targetFrame;
        if (orientation == DKOrientationBottom) startFrame.origin.y -= 8.0;
        else if (orientation == DKOrientationLeft) startFrame.origin.x -= 8.0;
        else startFrame.origin.x += 8.0;
        p.alphaValue = 0.0;
        [p setFrame:startFrame display:NO];
        [p orderFrontRegardless];
        [NSAnimationContext runAnimationGroup:^(NSAnimationContext *ctx) {
            ctx.duration = 0.17;
            ctx.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
            p.animator.alphaValue = 1.0;
            [p.animator setFrame:targetFrame display:YES];
        }];
    } else {
        [p orderFrontRegardless];
    }
    [self installDismissMonitors];
    [self updateFanMousePassthroughAtScreenPoint:NSEvent.mouseLocation];
}

- (void)drillIntoFolderPath:(NSString *)subPath {
    if (!self.activeTile || subPath.length == 0) return;
    self.openedByHover = NO;
    [self.drillStack addObject:subPath];
    [self.panel orderOut:nil];
    self.panel = nil;
    NSArray<NSURL *> *contents = [DKActions sortedContentsOfFolderAtPath:subPath sortBy:self.activeTile.sortBy];
    [self showGridPanelForPath:subPath contents:contents anchorRect:self.anchorRect orientation:self.orientation screen:self.screen];
}

- (void)drillBackClicked:(id)sender {
    (void)sender;
    if (self.drillStack.count <= 1 || !self.activeTile) return;
    [self.drillStack removeLastObject];
    NSString *prev = self.drillStack.lastObject;
    [self.panel orderOut:nil];
    self.panel = nil;
    NSArray<NSURL *> *contents = prev.length > 0
        ? [DKActions sortedContentsOfFolderAtPath:prev sortBy:self.activeTile.sortBy]
        : [DKActions resolvedItemsForStackTile:self.activeTile];
    [self showGridPanelForPath:prev contents:contents anchorRect:self.anchorRect orientation:self.orientation screen:self.screen];
}

- (void)openCurrentGridFolder:(id)sender {
    (void)sender;
    NSString *path = self.drillStack.lastObject;
    [self dismissAnimated:YES];
    if (path.length > 0) {
        [NSWorkspace.sharedWorkspace openURL:[NSURL fileURLWithPath:path]];
    }
}

@end
