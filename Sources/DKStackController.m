#import "DKStackController.h"
#import "DKGeometry.h"
#import "DKActions.h"
#import "DKGlassFloorView.h"
#import <QuickLookThumbnailing/QuickLookThumbnailing.h>
#import <QuartzCore/QuartzCore.h>
#import <math.h>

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

#pragma mark - 1:1 Apple Dock Fan Item View (Tilted QuickLook Card + Horizontal Glass Pill + Drag-Out)

@interface DKFanItemView : NSView <NSDraggingSource>
@property (nonatomic, strong) NSURL *fileURL;
@property (nonatomic, assign) BOOL isOpenInFinder;
@property (nonatomic, assign) BOOL dark;
@property (nonatomic, assign) BOOL labelOnLeft;
@property (nonatomic, assign) double angleRad;
@property (nonatomic, assign) CGFloat iconSize;
@property (nonatomic, strong) NSView *iconContainer;
@property (nonatomic, strong) NSImageView *iconView;
@property (nonatomic, strong) DKGlassFloorView *pillBg;
@property (nonatomic, strong) NSTextField *labelField;
@property (nonatomic, assign) BOOL highlighted;
@property (nonatomic, assign) NSPoint mouseDownPt;
@property (nonatomic, assign) BOOL dragStarted;
@property (nonatomic, assign) NSUInteger itemIndex;
@property (nonatomic, copy, nullable) void (^onClick)(NSURL *url, BOOL openInFinder);
@property (nonatomic, copy, nullable) void (^onHoverChanged)(NSUInteger idx, BOOL entered);
@property (nonatomic, copy, nullable) void (^onDragOutStarted)(void);
@end

@implementation DKFanItemView

static const CGFloat kDKFanMaxPillW = 248.0;
static const CGFloat kDKFanPillH    = 26.0;

- (instancetype)initWithURL:(NSURL *)url
                      title:(NSString *)title
                placeholder:(NSImage *)placeholder
                   iconSize:(CGFloat)iconSize
                   angleRad:(double)angleRad
                labelOnLeft:(BOOL)labelOnLeft
             isOpenInFinder:(BOOL)isOpenInFinder
                       dark:(BOOL)dark {
    CGFloat gap = (CGFloat)DK_FAN_LABEL_GAP;
    CGFloat totalW = iconSize + gap + kDKFanMaxPillW + 8.0;
    CGFloat totalH = MAX(iconSize + 8.0, kDKFanPillH + 8.0);

    self = [super initWithFrame:NSMakeRect(0, 0, totalW, totalH)];
    if (self) {
        _fileURL = url;
        _isOpenInFinder = isOpenInFinder;
        _dark = dark;
        _labelOnLeft = labelOnLeft;
        _angleRad = angleRad;
        _iconSize = iconSize;
        self.wantsLayer = YES;
        self.layer.masksToBounds = NO;

        CGFloat iconX = labelOnLeft ? (kDKFanMaxPillW + gap + 4.0) : 4.0;
        CGFloat iconY = (totalH - iconSize) * 0.5;

        // Tilted icon container matching DOCKStackFanItemLayer::layoutSublayers (0.875 slot ratio + drop shadow)
        _iconContainer = [[NSView alloc] initWithFrame:NSMakeRect(iconX, iconY, iconSize, iconSize)];
        _iconContainer.wantsLayer = YES;
        _iconContainer.layer.masksToBounds = NO;
        _iconContainer.layer.shadowColor = NSColor.blackColor.CGColor;
        _iconContainer.layer.shadowOpacity = 0.28f;
        _iconContainer.layer.shadowRadius = 7.0;
        _iconContainer.layer.shadowOffset = CGSizeMake(0.0, -3.0);
        [self addSubview:_iconContainer];

        _iconView = [[NSImageView alloc] initWithFrame:_iconContainer.bounds];
        _iconView.image = placeholder;
        _iconView.imageScaling = NSImageScaleProportionallyUpOrDown;
        _iconView.imageAlignment = NSImageAlignCenter;
        if (isOpenInFinder) {
            _iconContainer.layer.cornerRadius = 12.0;
            _iconContainer.layer.cornerCurve = kCACornerCurveContinuous;
            _iconContainer.layer.backgroundColor = dark
                ? [NSColor colorWithWhite:0.18 alpha:0.86].CGColor
                : [NSColor colorWithWhite:0.96 alpha:0.92].CGColor;
            _iconContainer.layer.borderWidth = 0.5;
            _iconContainer.layer.borderColor = dark
                ? [NSColor colorWithWhite:1.0 alpha:0.20].CGColor
                : [NSColor colorWithWhite:0.0 alpha:0.12].CGColor;
            _iconView.frame = NSInsetRect(_iconContainer.bounds, 11.0, 11.0);
            _iconView.contentTintColor = dark ? [NSColor colorWithWhite:0.95 alpha:0.92] : [NSColor colorWithWhite:0.12 alpha:0.88];
        }
        [_iconContainer addSubview:_iconView];

        // Exact DOCKStackFanItemLayer::_setText: horizontal Liquid Glass pill (13pt font, 13pt radius, -15pt gap)
        NSFont *font = [NSFont systemFontOfSize:13.0 weight:isOpenInFinder ? NSFontWeightMedium : NSFontWeightRegular];
        NSSize sz = [title sizeWithAttributes:@{ NSFontAttributeName: font }];
        CGFloat fitW = MIN(kDKFanMaxPillW, MAX(60.0, ceil(sz.width) + 32.0));
        CGFloat pillX = labelOnLeft ? (iconX - gap - fitW) : (iconX + iconSize + gap);
        CGFloat pillY = (totalH - kDKFanPillH) * 0.5;

        _pillBg = [[DKGlassFloorView alloc] initWithFrame:NSMakeRect(pillX, pillY, fitW, kDKFanPillH)];
        _pillBg.glassStyle = DKGlassStyleTooltipPill;
        _pillBg.cornerRadius = (CGFloat)DK_FAN_LABEL_CORNER_RADIUS;
        _pillBg.darkAppearance = dark;
        [self addSubview:_pillBg];

        _labelField = [NSTextField labelWithString:title];
        _labelField.font = font;
        _labelField.textColor = dark ? [NSColor colorWithWhite:0.98 alpha:0.95] : [NSColor colorWithWhite:0.08 alpha:0.94];
        _labelField.alignment = NSTextAlignmentCenter;
        _labelField.lineBreakMode = NSLineBreakByTruncatingMiddle;
        _labelField.maximumNumberOfLines = 1;
        _labelField.frame = NSMakeRect(pillX + 8.0, (totalH - 17.0) * 0.5, fitW - 16.0, 17.0);
        [self addSubview:_labelField positioned:NSWindowAbove relativeTo:_pillBg];

        [self applyRestingTilt];

        NSTrackingArea *ta = [[NSTrackingArea alloc] initWithRect:self.bounds
                                                          options:NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways | NSTrackingInVisibleRect
                                                            owner:self
                                                         userInfo:nil];
        [self addTrackingArea:ta];

        // Upgrade asynchronously to razor-sharp QuickLook thumbnail (images, PDFs, videos, docs)
        if (!isOpenInFinder && url.isFileURL) {
            __weak typeof(self) weakSelf = self;
            DKStackRequestQuickLookThumbnail(url, 128.0, ^(NSImage * _Nullable qlImg) {
                __strong typeof(weakSelf) s = weakSelf;
                if (!s || !qlImg) return;
                [NSAnimationContext runAnimationGroup:^(NSAnimationContext *ctx) {
                    ctx.duration = 0.14;
                    s.iconView.image = qlImg;
                }];
            });
        }
    }
    return self;
}

- (void)applyRestingTilt {
    NSRect f = self.iconContainer.frame;
    self.iconContainer.layer.anchorPoint = CGPointMake(0.5, 0.5);
    self.iconContainer.layer.position = CGPointMake(NSMidX(f), NSMidY(f));
    self.iconContainer.layer.transform = CATransform3DMakeRotation(self.angleRad, 0.0, 0.0, 1.0);
}

- (void)setHighlighted:(BOOL)highlighted {
    if (_highlighted == highlighted) return;
    _highlighted = highlighted;

    [CATransaction begin];
    [CATransaction setAnimationDuration:0.12];
    CATransform3D rot = CATransform3DMakeRotation(self.angleRad, 0.0, 0.0, 1.0);
    self.iconContainer.layer.transform = highlighted ? CATransform3DScale(rot, 1.08, 1.08, 1.0) : rot;
    self.iconContainer.layer.shadowOpacity = highlighted ? 0.40f : 0.28f;
    self.pillBg.layer.borderColor = highlighted
        ? [NSColor.controlAccentColor colorWithAlphaComponent:0.88].CGColor
        : NSColor.clearColor.CGColor;
    self.pillBg.layer.borderWidth = highlighted ? 1.25 : 0.0;
    [CATransaction commit];
}

- (void)mouseEntered:(NSEvent *)event {
    (void)event;
    self.highlighted = YES;
    [NSCursor.pointingHandCursor set];
    if (self.onHoverChanged) self.onHoverChanged(self.itemIndex, YES);
}

- (void)mouseExited:(NSEvent *)event {
    (void)event;
    self.highlighted = NO;
    [NSCursor.arrowCursor set];
    if (self.onHoverChanged) self.onHoverChanged(self.itemIndex, NO);
}

- (void)mouseDown:(NSEvent *)event {
    self.mouseDownPt = event.locationInWindow;
    self.dragStarted = NO;
}

- (void)mouseDragged:(NSEvent *)event {
    if (self.dragStarted || self.isOpenInFinder || !self.fileURL.isFileURL) return;
    CGFloat dist = hypot(event.locationInWindow.x - self.mouseDownPt.x,
                         event.locationInWindow.y - self.mouseDownPt.y);
    if (dist < 5.0) return;

    self.dragStarted = YES;
    NSDraggingItem *di = [[NSDraggingItem alloc] initWithPasteboardWriter:self.fileURL];
    NSImage *dragImg = self.iconView.image ?: [NSWorkspace.sharedWorkspace iconForFile:self.fileURL.path];
    [di setDraggingFrame:self.iconContainer.frame contents:dragImg];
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
    if (NSPointInRect(local, NSInsetRect(self.bounds, -4.0, -4.0)) && self.onClick) {
        self.onClick(self.fileURL, self.isOpenInFinder);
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
        [url getResourceValue:&isDirNum forKey:NSURLIsDirectoryKey error:nil];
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
        _iconView.image = [NSWorkspace.sharedWorkspace iconForFile:url.path];
        _iconView.imageScaling = NSImageScaleProportionallyUpOrDown;
        _iconView.imageAlignment = NSImageAlignCenter;
        _iconView.wantsLayer = YES;
        _iconView.layer.shadowColor = NSColor.blackColor.CGColor;
        _iconView.layer.shadowOpacity = 0.22f;
        _iconView.layer.shadowRadius = 6.0;
        _iconView.layer.shadowOffset = CGSizeMake(0.0, -2.5);
        [self addSubview:_iconView];

        _nameField = [NSTextField labelWithString:url.lastPathComponent ?: @""];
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

        // Crisp async QuickLook thumbnail (PDFs, photos, Keynote, video frames, docs)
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

- (void)mouseEntered:(NSEvent *)event {
    (void)event;
    [NSCursor.pointingHandCursor set];
    self.hoverBg.layer.backgroundColor = self.dark
        ? [NSColor colorWithWhite:1.0 alpha:0.12].CGColor
        : [NSColor colorWithWhite:0.0 alpha:0.075].CGColor;
    self.hoverBg.layer.borderColor = self.dark
        ? [NSColor colorWithWhite:1.0 alpha:0.16].CGColor
        : [NSColor colorWithWhite:0.0 alpha:0.09].CGColor;
}

- (void)mouseExited:(NSEvent *)event {
    (void)event;
    [NSCursor.arrowCursor set];
    self.hoverBg.layer.backgroundColor = NSColor.clearColor.CGColor;
    self.hoverBg.layer.borderColor = NSColor.clearColor.CGColor;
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

#pragma mark - Tracking Root View for Stack Panel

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

@interface DKStackController ()
@property (nonatomic, assign, readwrite) BOOL expanded;
@property (nonatomic, assign, readwrite) BOOL openedByHover;
@property (nonatomic, assign, readwrite) BOOL pointerInsideStack;
@property (nonatomic, weak, readwrite, nullable) DKTile *activeTile;
@property (nonatomic, strong, nullable) NSPanel *panel;
@property (nonatomic, strong, nullable) id globalClickMonitor;
@property (nonatomic, strong, nullable) id localKeyMonitor;
@property (nonatomic, strong) NSMutableArray<NSString *> *drillStack;
@property (nonatomic, strong) NSMutableArray<DKFanItemView *> *fanRows;
@property (nonatomic, assign) BOOL activeModeIsFan;
@property (nonatomic, assign) BOOL fanCurveRight;
@property (nonatomic, assign) CGPoint fanOriginInPanel;
@property (nonatomic, assign) NSInteger selectedFanIndex;
@property (nonatomic, assign) NSRect anchorRect;
@property (nonatomic, assign) DKOrientation orientation;
@property (nonatomic, strong, nullable) NSScreen *screen;
@property (nonatomic, assign) NSUInteger panelToken;
@end

@implementation DKStackController

- (instancetype)init {
    self = [super init];
    if (self) {
        _drillStack = [NSMutableArray array];
        _fanRows = [NSMutableArray array];
        _selectedFanIndex = -1;
    }
    return self;
}

- (void)dealloc {
    [self dismissAnimated:NO];
}

- (NSRect)panelFrame {
    return self.panel ? self.panel.frame : NSZeroRect;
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
}

- (void)dismiss {
    [self dismissAnimated:NO];
}

- (void)dismissAnimated:(BOOL)animated {
    BOOL wasExpanded = self.expanded;
    BOOL wasFan = self.activeModeIsFan;
    NSArray<DKFanItemView *> *rowsToCollapse = [self.fanRows copy];
    CGPoint originPt = self.fanOriginInPanel;
    BOOL curveRight = self.fanCurveRight;

    self.panelToken += 1;
    [self removeMonitors];
    [self.drillStack removeAllObjects];
    [self.fanRows removeAllObjects];
    self.selectedFanIndex = -1;
    self.activeTile = nil;
    self.expanded = NO;
    self.openedByHover = NO;
    self.pointerInsideStack = NO;
    self.activeModeIsFan = NO;

    NSPanel *p = self.panel;
    self.panel = nil;

    if (p) {
        BOOL reduceMotion = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
        if (animated && !reduceMotion && wasExpanded) {
            if (wasFan && rowsToCollapse.count > 0) {
                // Exact DOCKStackFanAnimator::collapse: reverse R=3000 circular arc back into Dock tile!
                double dur = DK_FAN_COLLAPSE_DURATION;
                CAMediaTimingFunction *easeIn = [CAMediaTimingFunction functionWithControlPoints:0.42f :0.0f :1.0f :1.0f];
                const double R = DK_FAN_ARC_RADIUS;

                for (DKFanItemView *row in rowsToCollapse) {
                    // Fade horizontal label pill out rapidly first (0.09s matching 0x1000651c0)
                    CABasicAnimation *pillOut = [CABasicAnimation animationWithKeyPath:@"opacity"];
                    pillOut.fromValue = @(row.pillBg.layer.opacity);
                    pillOut.toValue = @0.0;
                    pillOut.duration = 0.09;
                    pillOut.fillMode = kCAFillModeForwards;
                    pillOut.removedOnCompletion = NO;
                    [row.pillBg.layer addAnimation:pillOut forKey:@"dkFanPillOut"];
                    [row.labelField.layer addAnimation:pillOut forKey:@"dkFanLblOut"];

                    // Reverse circular arc back to Dock folder anchor
                    CGPoint curPos = row.layer.position;
                    CGPoint dstPos = CGPointMake(originPt.x - (NSMidX(row.iconContainer.frame) - row.bounds.size.width * 0.5),
                                                 originPt.y - (NSMidY(row.iconContainer.frame) - row.bounds.size.height * 0.5));
                    CGFloat circleCX = curveRight ? (dstPos.x + R) : (dstPos.x - R);
                    CGFloat circleCY = dstPos.y;
                    double startAng = atan2(curPos.y - circleCY, curPos.x - circleCX);
                    double endAng = atan2(dstPos.y - circleCY, dstPos.x - circleCX);

                    CGMutablePathRef path = CGPathCreateMutable();
                    CGPathAddArc(path, NULL, circleCX, circleCY, R, startAng, endAng, !curveRight);

                    CAKeyframeAnimation *arcPos = [CAKeyframeAnimation animationWithKeyPath:@"position"];
                    arcPos.path = path;
                    arcPos.duration = dur;
                    arcPos.timingFunction = easeIn;
                    arcPos.fillMode = kCAFillModeForwards;
                    arcPos.removedOnCompletion = NO;
                    CGPathRelease(path);

                    CABasicAnimation *sc = [CABasicAnimation animationWithKeyPath:@"transform"];
                    sc.fromValue = [NSValue valueWithCATransform3D:row.iconContainer.layer.transform];
                    sc.toValue = [NSValue valueWithCATransform3D:CATransform3DMakeScale(0.24, 0.24, 1.0)];
                    sc.duration = dur;
                    sc.timingFunction = easeIn;
                    sc.fillMode = kCAFillModeForwards;
                    sc.removedOnCompletion = NO;

                    CABasicAnimation *op = [CABasicAnimation animationWithKeyPath:@"opacity"];
                    op.fromValue = @1.0;
                    op.toValue = @0.0;
                    op.duration = dur;
                    op.timingFunction = easeIn;
                    op.fillMode = kCAFillModeForwards;
                    op.removedOnCompletion = NO;

                    [row.layer addAnimation:arcPos forKey:@"dkFanArcCollapse"];
                    [row.layer addAnimation:op forKey:@"dkFanOpCollapse"];
                    [row.iconContainer.layer addAnimation:sc forKey:@"dkFanScaleCollapse"];
                }

                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((dur + 0.02) * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    [p orderOut:nil];
                });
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
        if (!s.panel || !NSPointInRect(loc, s.panel.frame)) {
            [s dismissAnimated:YES];
        }
    }];
    self.localKeyMonitor = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown
                                                                 handler:^NSEvent * _Nullable(NSEvent *event) {
        __strong typeof(weakSelf) s = weakSelf;
        if (!s || !s.expanded) return event;
        if (event.keyCode == 53) { // Escape
            [s dismissAnimated:YES];
            return nil;
        }
        if (s.activeModeIsFan && s.fanRows.count > 0) {
            if (event.keyCode == 126) { // Up arrow
                NSInteger next = (s.selectedFanIndex < 0) ? 0 : MIN((NSInteger)s.fanRows.count - 1, s.selectedFanIndex + 1);
                [s selectFanRowAtIndex:next];
                return nil;
            } else if (event.keyCode == 125) { // Down arrow
                NSInteger next = (s.selectedFanIndex <= 0) ? 0 : (s.selectedFanIndex - 1);
                [s selectFanRowAtIndex:next];
                return nil;
            } else if (event.keyCode == 36 && s.selectedFanIndex >= 0 && (NSUInteger)s.selectedFanIndex < s.fanRows.count) {
                DKFanItemView *row = s.fanRows[(NSUInteger)s.selectedFanIndex];
                NSURL *u = row.fileURL;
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
    for (NSUInteger i = 0; i < self.fanRows.count; ++i) {
        self.fanRows[i].highlighted = ((NSInteger)i == idx);
    }
}

- (void)toggleStackForTile:(DKTile *)tile
          anchorScreenRect:(NSRect)tileScreenRect
               orientation:(DKOrientation)orientation
                    screen:(NSScreen *)screen {
    if (self.expanded && self.activeTile == tile) {
        if (self.openedByHover) {
            // Clicking an already hover-opened stack pins it cleanly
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
    if (!tile || tile.path.length == 0 || !screen) return;

    self.activeTile = tile;
    self.openedByHover = !pinnedByClick;
    self.anchorRect = tileScreenRect;
    self.orientation = orientation;
    self.screen = screen;
    [self.drillStack removeAllObjects];
    [self.drillStack addObject:tile.path];

    NSArray<NSURL *> *contents = [DKActions sortedContentsOfFolderAtPath:tile.path sortBy:tile.sortBy];
    DKStackShowAs effectiveMode = tile.showAs;
    if (effectiveMode == DKStackShowAsAutomatic) {
        // Match Apple Dock.app Automatic heuristic: Fan for concise bottom stacks (<= 9 items), Grid otherwise
        if (orientation == DKOrientationBottom && contents.count > 0 && contents.count <= 9) {
            effectiveMode = DKStackShowAsFan;
        } else {
            effectiveMode = DKStackShowAsGrid;
        }
    }

    if (effectiveMode == DKStackShowAsList) {
        if (pinnedByClick) {
            [self showListMenuForPath:tile.path sortBy:tile.sortBy anchorRect:tileScreenRect];
        } else {
            // Hovering a List-configured stack gracefully previews as QuickLook Grid rather than blocking modal menu
            [self showGridPanelForPath:tile.path contents:contents anchorRect:tileScreenRect orientation:orientation screen:screen];
        }
    } else if (effectiveMode == DKStackShowAsFan && orientation == DKOrientationBottom) {
        [self showFanPanelForPath:tile.path contents:contents anchorRect:tileScreenRect screen:screen];
    } else {
        [self showGridPanelForPath:tile.path contents:contents anchorRect:tileScreenRect orientation:orientation screen:screen];
    }
}

#pragma mark - List Mode (Cascading NSMenu)

- (NSMenu *)buildMenuForFolder:(NSString *)path sortBy:(DKStackSortBy)sortBy depth:(NSInteger)depth {
    NSMenu *menu = [[NSMenu alloc] initWithTitle:path.lastPathComponent];
    NSArray<NSURL *> *items = [DKActions sortedContentsOfFolderAtPath:path sortBy:sortBy];

    NSUInteger limit = MIN((NSUInteger)60, items.count);
    for (NSUInteger i = 0; i < limit; ++i) {
        NSURL *url = items[i];
        NSMenuItem *it = [[NSMenuItem alloc] initWithTitle:url.lastPathComponent
                                                    action:@selector(openMenuItemURL:)
                                             keyEquivalent:@""];
        it.target = self;
        it.representedObject = url;
        NSImage *ic = [NSWorkspace.sharedWorkspace iconForFile:url.path];
        ic.size = NSMakeSize(16, 16);
        it.image = ic;

        NSNumber *isDir = nil;
        [url getResourceValue:&isDir forKey:NSURLIsDirectoryKey error:nil];
        if (isDir.boolValue && ![url.pathExtension.lowercaseString isEqualToString:@"app"] && depth < 3) {
            it.submenu = [self buildMenuForFolder:url.path sortBy:sortBy depth:depth + 1];
        }
        [menu addItem:it];
    }
    if (items.count == 0) {
        NSMenuItem *empty = [[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"Empty Folder", nil) action:nil keyEquivalent:@""];
        empty.enabled = NO;
        [menu addItem:empty];
    }
    [menu addItem:NSMenuItem.separatorItem];
    NSMenuItem *openFinder = [[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"Open in Finder", nil)
                                                        action:@selector(openMenuItemURL:)
                                                 keyEquivalent:@""];
    openFinder.target = self;
    openFinder.representedObject = [NSURL fileURLWithPath:path];
    [menu addItem:openFinder];
    return menu;
}

- (void)openMenuItemURL:(NSMenuItem *)sender {
    NSURL *url = sender.representedObject;
    if ([url isKindOfClass:[NSURL class]]) {
        [NSWorkspace.sharedWorkspace openURL:url];
    }
}

- (void)showListMenuForPath:(NSString *)path sortBy:(DKStackSortBy)sortBy anchorRect:(NSRect)anchorRect {
    NSMenu *menu = [self buildMenuForFolder:path sortBy:sortBy depth:0];
    NSPoint pt = NSMakePoint(NSMinX(anchorRect), NSMaxY(anchorRect) + 8.0);
    [menu popUpMenuPositioningItem:nil atLocation:pt inView:nil];
}

#pragma mark - 1:1 Apple Dock Fan Mode (DOCKStackFanLayer + DOCKStackFanAnimator CGPathAddArc)

- (void)showFanPanelForPath:(NSString *)path
                   contents:(NSArray<NSURL *> *)contents
                 anchorRect:(NSRect)anchorRect
                     screen:(NSScreen *)screen {
    NSRect vf = screen.visibleFrame;
    double availH = MAX(180.0, NSMaxY(vf) - NSMaxY(anchorRect) - 28.0);

    // Exact Dock.app constants: 64pt slot height (expandedFrameForStage: 1/64), 0.875 * 64 = 56pt icon
    double slotHeight = DK_FAN_SLOT_HEIGHT;
    double iconSize = round(slotHeight * DK_FAN_ICON_RATIO); // 56pt
    double spacing = slotHeight - iconSize;                  // 8pt

    // Curve left when folder is on right half of screen (classic Downloads side), else curve right
    BOOL curveRight = (NSMidX(anchorRect) < NSMidX(vf));
    BOOL labelOnLeft = !curveRight;

    DKFanItemLayout layouts[14];
    size_t maxViewable = (size_t)MAX(1.0, MIN(11.0, floor(availH / slotHeight)));
    size_t desiredSlots = MIN(maxViewable, contents.count + 1);
    size_t showCount = DKStackFanComputeLayout(desiredSlots, availH, iconSize, spacing, curveRight, layouts, 14);
    if (showCount == 0) {
        [NSWorkspace.sharedWorkspace openURL:[NSURL fileURLWithPath:path]];
        return;
    }

    size_t fileSlots = (showCount > 1) ? MIN(contents.count, showCount - 1) : 0;
    size_t totalRows = fileSlots + 1; // + "X more in Finder" / "Open in Finder" at top of arc

    CGFloat rowW = iconSize + (CGFloat)DK_FAN_LABEL_GAP + kDKFanMaxPillW + 8.0;
    CGFloat maxArcDX = 0.0;
    for (size_t i = 0; i < totalRows; ++i) {
        maxArcDX = MAX(maxArcDX, (CGFloat)fabs(layouts[i].centerX));
    }

    CGFloat sidePad = 24.0;
    CGFloat bottomPad = 14.0;
    CGFloat panelW = ceil(rowW + maxArcDX + 2.0 * sidePad);
    CGFloat panelH = ceil((CGFloat)layouts[totalRows - 1].centerY + iconSize * 0.5 + bottomPad + 24.0);

    // Align bottom-most item's icon center directly above the Dock folder tile center
    CGFloat baseRowX = labelOnLeft ? (panelW - rowW - sidePad) : sidePad;
    CGFloat iconOffsetInsideRow = labelOnLeft ? (kDKFanMaxPillW + (CGFloat)DK_FAN_LABEL_GAP + 4.0 + iconSize * 0.5) : (4.0 + iconSize * 0.5);
    CGFloat baseIconCenterX = baseRowX + iconOffsetInsideRow;

    CGFloat panelX = round(NSMidX(anchorRect) - baseIconCenterX);
    if (panelX < vf.origin.x + 8.0) panelX = vf.origin.x + 8.0;
    if (panelX + panelW > NSMaxX(vf) - 8.0) panelX = NSMaxX(vf) - 8.0 - panelW;
    CGFloat panelY = round(NSMaxY(anchorRect) + 6.0);

    NSPanel *p = [[NSPanel alloc] initWithContentRect:NSMakeRect(panelX, panelY, panelW, panelH)
                                            styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
                                              backing:NSBackingStoreBuffered
                                                defer:NO];
    p.opaque = NO;
    p.backgroundColor = NSColor.clearColor;
    p.hasShadow = NO;
    p.level = kCGDockWindowLevel + 3;
    p.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces |
                           NSWindowCollectionBehaviorTransient |
                           NSWindowCollectionBehaviorFullScreenAuxiliary;

    DKStackTrackingRootView *root = [[DKStackTrackingRootView alloc] initWithFrame:NSMakeRect(0, 0, panelW, panelH)];
    root.wantsLayer = YES;
    root.layer.masksToBounds = NO;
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

    BOOL dark = [self isDarkAppearance];
    BOOL reduceMotion = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
    [self.fanRows removeAllObjects];
    self.activeModeIsFan = YES;
    self.fanCurveRight = curveRight;
    self.fanOriginInPanel = CGPointMake(baseIconCenterX, -18.0); // originates right inside Dock folder icon

    const double R = DK_FAN_ARC_RADIUS;
    const double expandDur = DK_FAN_EXPAND_DURATION;
    CAMediaTimingFunction *arcCurve = [CAMediaTimingFunction functionWithControlPoints:0.22f :1.0f :0.36f :1.0f];

    // Add from top to bottom in subview z-order so bottom (closest) items overlap cleanly on top during animation
    for (size_t i = 0; i < totalRows; ++i) {
        BOOL isFinderRow = (i == totalRows - 1);
        NSURL *u = isFinderRow ? [NSURL fileURLWithPath:path] : contents[i];
        NSString *title = isFinderRow
            ? (contents.count > fileSlots
               ? [NSString stringWithFormat:NSLocalizedString(@"%lu more in Finder…", nil), (unsigned long)(contents.count - fileSlots)]
               : NSLocalizedString(@"Open in Finder", nil))
            : u.lastPathComponent;

        NSImage *placeholder = nil;
        if (isFinderRow) {
            NSImageSymbolConfiguration *symCfg = [NSImageSymbolConfiguration configurationWithPointSize:28.0 weight:NSFontWeightRegular];
            placeholder = [[NSImage imageWithSystemSymbolName:@"arrow.up.forward.app.fill" accessibilityDescription:@"Open in Finder"]
                           imageWithSymbolConfiguration:symCfg]
                          ?: [NSWorkspace.sharedWorkspace iconForFile:path];
        } else {
            placeholder = [NSWorkspace.sharedWorkspace iconForFile:u.path];
        }

        DKFanItemView *row = [[DKFanItemView alloc] initWithURL:u
                                                          title:title
                                                    placeholder:placeholder
                                                       iconSize:iconSize
                                                       angleRad:layouts[i].angleRad
                                                    labelOnLeft:labelOnLeft
                                                 isOpenInFinder:isFinderRow
                                                           dark:dark];
        row.itemIndex = i;
        row.onClick = ^(NSURL *clickedURL, BOOL openInFinder) {
            (void)openInFinder;
            [weakSelf dismissAnimated:YES];
            [NSWorkspace.sharedWorkspace openURL:clickedURL];
        };
        row.onHoverChanged = ^(NSUInteger idx, BOOL entered) {
            __strong typeof(weakSelf) s = weakSelf;
            if (!s) return;
            if (entered) s.selectedFanIndex = (NSInteger)idx;
        };
        row.onDragOutStarted = ^{
            // Collapse fan cleanly once user starts dragging a file out so target apps stay unobstructed
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(80 * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
                [weakSelf dismissAnimated:YES];
            });
        };

        CGFloat x = baseRowX + (CGFloat)layouts[i].centerX;
        CGFloat y = bottomPad + (CGFloat)layouts[i].centerY - row.frame.size.height * 0.5;
        row.frame = NSMakeRect(round(x), round(y), row.frame.size.width, row.frame.size.height);

        // Set explicit centered layer anchor so CAKeyframeAnimation along CGPathAddArc moves row cleanly
        row.layer.anchorPoint = CGPointMake(0.5, 0.5);
        row.layer.position = CGPointMake(NSMidX(row.frame), NSMidY(row.frame));
        [root addSubview:row];
        [self.fanRows addObject:row];

        if (!reduceMotion) {
            // Exact DOCKStackFanAnimator::expand: CGPathAddArc circular arc from Dock folder tile to arc slot!
            CGPoint targetPos = row.layer.position;
            CGPoint startPos = CGPointMake(baseIconCenterX - (iconOffsetInsideRow - row.frame.size.width * 0.5),
                                           self.fanOriginInPanel.y);

            CGFloat circleCX = curveRight ? (startPos.x + R) : (startPos.x - R);
            CGFloat circleCY = startPos.y;
            double startAng = atan2(startPos.y - circleCY, startPos.x - circleCX);
            double endAng = atan2(targetPos.y - circleCY, targetPos.x - circleCX);

            CGMutablePathRef arcPath = CGPathCreateMutable();
            CGPathAddArc(arcPath, NULL, circleCX, circleCY, R, startAng, endAng, curveRight);

            CAKeyframeAnimation *posAnim = [CAKeyframeAnimation animationWithKeyPath:@"position"];
            posAnim.path = arcPath;
            posAnim.duration = expandDur;
            posAnim.timingFunction = arcCurve;
            CGPathRelease(arcPath);

            CABasicAnimation *rotScale = [CABasicAnimation animationWithKeyPath:@"transform"];
            rotScale.fromValue = [NSValue valueWithCATransform3D:CATransform3DMakeScale(0.32, 0.32, 1.0)];
            rotScale.toValue = [NSValue valueWithCATransform3D:CATransform3DMakeRotation(layouts[i].angleRad, 0.0, 0.0, 1.0)];
            rotScale.duration = expandDur;
            rotScale.timingFunction = arcCurve;

            CABasicAnimation *fade = [CABasicAnimation animationWithKeyPath:@"opacity"];
            fade.fromValue = @0.0;
            fade.toValue = @1.0;
            fade.duration = expandDur * 0.72;
            fade.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];

            [row.layer addAnimation:posAnim forKey:@"dkFanArcOut"];
            [row.layer addAnimation:fade forKey:@"dkFanFadeOut"];
            [row.iconContainer.layer addAnimation:rotScale forKey:@"dkFanTiltOut"];

            // Delayed bloom on the horizontal glass text pill (matching Dock.app extended pill fade)
            CABasicAnimation *pillFade = [CABasicAnimation animationWithKeyPath:@"opacity"];
            pillFade.fromValue = @0.0;
            pillFade.toValue = @1.0;
            pillFade.beginTime = CACurrentMediaTime() + 0.055;
            pillFade.duration = 0.14;
            pillFade.fillMode = kCAFillModeBackwards;
            [row.pillBg.layer addAnimation:pillFade forKey:@"dkFanPillIn"];
            [row.labelField.layer addAnimation:pillFade forKey:@"dkFanLblIn"];
        }
    }

    self.panel = p;
    self.expanded = YES;
    [p orderFrontRegardless];
    [self installDismissMonitors];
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

    DKGridLayoutMetrics gm = DKStackGridComputeLayout(MAX((size_t)1, contents.count), maxStageW, maxStageH, 1); // 96pt icons + 28pt padding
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

    DKGlassFloorView *glass = [[DKGlassFloorView alloc] initWithFrame:root.bounds];
    glass.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    glass.glassStyle = DKGlassStyleTooltipPill;
    glass.cornerRadius = 22.0;
    glass.darkAppearance = dark;
    [root addSubview:glass];

    // Header: folder title + Go-Back button when drilled into subfolder (DOCKStackGoBackButtonLayer)
    if (self.drillStack.count > 1) {
        NSButton *backBtn = [NSButton buttonWithTitle:@"←" target:self action:@selector(drillBackClicked:)];
        backBtn.bezelStyle = NSBezelStyleRecessed;
        backBtn.frame = NSMakeRect(pad, panelH - headerH - 2.0, 34.0, 24.0);
        [root addSubview:backBtn];
    }

    NSTextField *titleFld = [NSTextField labelWithString:path.lastPathComponent ?: @""];
    titleFld.font = [NSFont systemFontOfSize:14.0 weight:NSFontWeightSemibold];
    titleFld.textColor = dark ? [NSColor colorWithWhite:0.98 alpha:0.94] : [NSColor colorWithWhite:0.08 alpha:0.94];
    titleFld.alignment = NSTextAlignmentCenter;
    titleFld.frame = NSMakeRect(pad + 40.0, panelH - headerH, panelW - 2.0 * (pad + 40.0), 22.0);
    [root addSubview:titleFld];

    // Subtle item count on right side of header
    NSString *countText = (contents.count == 1)
        ? @"1 item"
        : [NSString stringWithFormat:@"%lu items", (unsigned long)contents.count];
    NSTextField *cntFld = [NSTextField labelWithString:countText];
    cntFld.font = [NSFont systemFontOfSize:11.0 weight:NSFontWeightMedium];
    cntFld.textColor = dark ? [NSColor colorWithWhite:0.86 alpha:0.55] : [NSColor colorWithWhite:0.20 alpha:0.55];
    cntFld.alignment = NSTextAlignmentRight;
    cntFld.frame = NSMakeRect(panelW - pad - 72.0, panelH - headerH + 2.0, 72.0, 18.0);
    [root addSubview:cntFld];

    // Scrollable grid document
    int cols = MAX(1, gm.columns);
    int totalRows = (int)ceil((double)MAX((size_t)1, contents.count) / (double)cols);
    CGFloat docH = MAX(visibleGridH, totalRows * gm.cellSize);

    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(pad, footerH + pad * 0.5, contentW, visibleGridH)];
    scroll.drawsBackground = NO;
    scroll.hasVerticalScroller = (docH > visibleGridH + 1.0);
    scroll.autohidesScrollers = YES;

    NSView *doc = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, contentW, docH)];
    if (contents.count == 0) {
        NSTextField *empty = [NSTextField labelWithString:NSLocalizedString(@"Empty Folder", nil)];
        empty.font = [NSFont systemFontOfSize:13.0 weight:NSFontWeightMedium];
        empty.textColor = NSColor.secondaryLabelColor;
        empty.alignment = NSTextAlignmentCenter;
        empty.frame = NSMakeRect(0, (docH - 20.0) * 0.5, contentW, 20.0);
        [doc addSubview:empty];
    } else {
        for (NSUInteger i = 0; i < contents.count; ++i) {
            int col = (int)(i % (NSUInteger)cols);
            int row = (int)(i / (NSUInteger)cols);
            CGFloat cx = col * gm.cellSize;
            CGFloat cy = docH - (row + 1) * gm.cellSize;
            DKGridCellView *cell = [[DKGridCellView alloc] initWithFrame:NSMakeRect(cx, cy, gm.cellSize, gm.cellSize)
                                                                     url:contents[i]
                                                                iconSize:gm.iconSize
                                                                    dark:dark];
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
        }
    }
    scroll.documentView = doc;
    [doc scrollPoint:NSMakePoint(0, docH)];
    [root addSubview:scroll];

    // Footer: Open in Finder pill button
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
    [root addSubview:openBtn];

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
    NSArray<NSURL *> *contents = [DKActions sortedContentsOfFolderAtPath:prev sortBy:self.activeTile.sortBy];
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
