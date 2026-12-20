#import "DKAppGroupController.h"
#import "DKGlassFloorView.h"
#import "DKTrashMonitor.h"
#import "DKIconAppearanceMonitor.h"
#import <QuartzCore/QuartzCore.h>
#import <math.h>

// Always resolves an explicit high-resolution (256x256px) CGImageRef so icons in both
// the 3x3 Liquid Glass Grid AND tangentially rotated Radial Arc stay ultra-razor-sharp on Retina
// and follow macOS 26 Dark / Clear / Tinted icon appearance 1:1!
static CGImageRef _Nullable DKGroupResolveHighResCGImage(DKTileRecord *rec, CGFloat pxSize) {
    NSImage *ic = nil;
    DKIconAppearanceMonitor *iconMon = DKIconAppearanceMonitor.sharedMonitor;
    if (!rec) {
        ic = [NSImage imageNamed:NSImageNameApplicationIcon];
    } else if ([rec.bundleIdentifier isEqualToString:@"com.apple.iCal"]) {
        ic = [DKTrashMonitor calendarIconForDate:NSDate.date size:pxSize];
    } else if ([rec.bundleIdentifier isEqualToString:@"com.apple.clock"]) {
        ic = [DKTrashMonitor clockIconForDate:NSDate.date size:pxSize darkAppearance:YES];
    } else if (rec.path.length > 0 && [NSFileManager.defaultManager fileExistsAtPath:rec.path]) {
        CGImageRef styledCG = [iconMon copyCGImageForFilePath:rec.path size:pxSize forGlassBackdrop:NO];
        if (styledCG) return styledCG;
        ic = [NSWorkspace.sharedWorkspace iconForFile:rec.path];
    } else if (rec.bundleIdentifier.length > 0) {
        NSURL *u = [NSWorkspace.sharedWorkspace URLForApplicationWithBundleIdentifier:rec.bundleIdentifier];
        if (u) {
            CGImageRef styledCG = [iconMon copyCGImageForFilePath:u.path size:pxSize forGlassBackdrop:NO];
            if (styledCG) return styledCG;
            ic = [NSWorkspace.sharedWorkspace iconForFile:u.path];
        }
    }
    if (!ic) ic = [NSImage imageNamed:NSImageNameApplicationIcon];
    if (!ic) return NULL;

    // Request an exact pxSize x pxSize bitmap representation (never NSWorkspace's default 32pt rep!)
    NSRect proposed = NSMakeRect(0.0, 0.0, pxSize, pxSize);
    CGImageRef cg = [ic CGImageForProposedRect:&proposed
                                       context:nil
                                         hints:@{ NSImageHintInterpolation: @(NSImageInterpolationHigh) }];
    if (cg && CGImageGetWidth(cg) >= (size_t)(pxSize * 0.75)) {
        CGImageRetain(cg);
        return cg;
    }

    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
                                                                    pixelsWide:(NSInteger)pxSize
                                                                    pixelsHigh:(NSInteger)pxSize
                                                                 bitsPerSample:8
                                                               samplesPerPixel:4
                                                                      hasAlpha:YES
                                                                      isPlanar:NO
                                                                colorSpaceName:NSCalibratedRGBColorSpace
                                                                   bytesPerRow:0
                                                                  bitsPerPixel:0];
    if (!rep) return NULL;
    NSGraphicsContext *gc = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
    [NSGraphicsContext saveGraphicsState];
    [NSGraphicsContext setCurrentContext:gc];
    gc.imageInterpolation = NSImageInterpolationHigh;
    [ic drawInRect:NSMakeRect(0.0, 0.0, pxSize, pxSize)
          fromRect:NSZeroRect
         operation:NSCompositingOperationSourceOver
          fraction:1.0];
    [NSGraphicsContext restoreGraphicsState];
    CGImageRef out = rep.CGImage;
    if (out) CGImageRetain(out);
    return out;
}

static BOOL DKGroupIsAppRunning(DKTileRecord *rec) {
    if (!rec) return NO;
    if (rec.bundleIdentifier.length > 0) {
        NSArray<NSRunningApplication *> *apps = [NSRunningApplication runningApplicationsWithBundleIdentifier:rec.bundleIdentifier];
        for (NSRunningApplication *a in apps) {
            if (!a.isTerminated) return YES;
        }
    }
    return NO;
}

static NSString *DKGroupDisplayTitleForRecord(DKTileRecord *rec) {
    if (rec.label.length > 0) return rec.label;
    if (rec.path.length > 0) {
        NSString *dn = [NSFileManager.defaultManager displayNameAtPath:rec.path];
        if (dn.length > 0) return dn;
        return rec.path.lastPathComponent.stringByDeletingPathExtension ?: @"App";
    }
    return @"App";
}

#pragma mark - Style 1: 1:1 Image 2 Pure Floating Retina App Icon Cell (Zero Cluttered Box!)

@interface DKGroupIconCellView : NSView <NSDraggingDestination>
@property (nonatomic, strong) DKTileRecord *record;
@property (nonatomic, assign) NSUInteger globalIndex;
@property (nonatomic, assign) BOOL hovered;
@property (nonatomic, assign) BOOL pressed;
@property (nonatomic, assign) BOOL dropHighlighted;
@property (nonatomic, assign) BOOL reordering;
@property (nonatomic, assign) NSPoint mouseDownScreenPt;
@property (nonatomic, assign) NSPoint reorderGrabOffset;
@property (nonatomic, assign) NSRect restFrame;
@property (nonatomic, assign) BOOL draggedOut;

@property (nonatomic, strong) CALayer *iconLayer;
@property (nonatomic, strong, nullable) CALayer *runningDot;
@property (nonatomic, strong, nullable) DKStatusLabelLayer *badgeLayer;

- (void)setBadgeText:(nullable NSString *)text scale:(CGFloat)scale;

@property (nonatomic, copy, nullable) void (^onActivate)(DKTileRecord *rec);
@property (nonatomic, copy, nullable) void (^onRemove)(NSUInteger idx, BOOL pinBack);
@property (nonatomic, copy, nullable) void (^onDropFiles)(DKTileRecord *rec, NSArray<NSURL *> *urls);
@property (nonatomic, copy, nullable) void (^onReorderBegan)(DKGroupIconCellView *cell);
@property (nonatomic, copy, nullable) BOOL (^onReorderMoved)(DKGroupIconCellView *cell, NSPoint screenPt);
@property (nonatomic, copy, nullable) void (^onReorderEnded)(DKGroupIconCellView *cell, BOOL cancelled);
@property (nonatomic, copy, nullable) void (^onHoverChanged)(DKGroupIconCellView *cell, BOOL hovered);
@end

@implementation DKGroupIconCellView

- (instancetype)initWithFrame:(NSRect)frame
                       record:(DKTileRecord *)record
                  globalIndex:(NSUInteger)globalIndex
                        scale:(CGFloat)scale {
    self = [super initWithFrame:frame];
    if (self) {
        _record = record;
        _globalIndex = globalIndex;
        _restFrame = frame;

        self.wantsLayer = YES;
        self.layer.masksToBounds = NO;
        [self registerForDraggedTypes:@[NSPasteboardTypeFileURL]];

        CGFloat w = frame.size.width;
        CGFloat h = frame.size.height;
        CGFloat iconSz = MIN(w, h);

        _iconLayer = [CALayer layer];
        _iconLayer.bounds = CGRectMake(0.0, 0.0, iconSz, iconSz);
        _iconLayer.position = CGPointMake(w * 0.5, h * 0.5);
        _iconLayer.contentsGravity = kCAGravityResizeAspect;
        _iconLayer.contentsScale = scale;
        _iconLayer.minificationFilter = kCAFilterTrilinear;
        _iconLayer.magnificationFilter = kCAFilterLinear;
        _iconLayer.allowsEdgeAntialiasing = YES;
        _iconLayer.shadowColor = NSColor.blackColor.CGColor;
        _iconLayer.shadowOpacity = 0.28f;
        _iconLayer.shadowRadius = 8.0;
        _iconLayer.shadowOffset = CGSizeMake(0.0, -4.0);

        CGImageRef cg = DKGroupResolveHighResCGImage(record, 256.0);
        if (cg) {
            _iconLayer.contents = (__bridge id)cg;
            CGImageRelease(cg);
        }
        [self.layer addSublayer:_iconLayer];

        // Subtle luminous running indicator dot centered cleanly below running icons
        if (DKGroupIsAppRunning(record)) {
            _runningDot = [CALayer layer];
            _runningDot.frame = CGRectMake((w - 4.5) * 0.5, -6.5, 4.5, 4.5);
            _runningDot.cornerRadius = 2.25;
            _runningDot.backgroundColor = [NSColor colorWithWhite:1.0 alpha:0.92].CGColor;
            _runningDot.shadowColor = NSColor.blackColor.CGColor;
            _runningDot.shadowOpacity = 0.35f;
            _runningDot.shadowRadius = 2.0;
            _runningDot.shadowOffset = CGSizeZero;
            [self.layer addSublayer:_runningDot];
        }

        NSTrackingArea *ta = [[NSTrackingArea alloc] initWithRect:self.bounds
                                                          options:NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways | NSTrackingInVisibleRect
                                                            owner:self
                                                         userInfo:nil];
        [self addTrackingArea:ta];
    }
    return self;
}

- (void)setBadgeText:(nullable NSString *)text scale:(CGFloat)scale {
    if (text.length == 0) {
        self.badgeLayer.hidden = YES;
        self.badgeLayer.text = nil;
        return;
    }
    if (!self.badgeLayer) {
        DKStatusLabelLayer *bl = [[DKStatusLabelLayer alloc] init];
        [self.iconLayer addSublayer:bl];
        self.badgeLayer = bl;
    }
    self.badgeLayer.text = text;
    CGFloat iconSz = MIN(self.iconLayer.bounds.size.width, self.iconLayer.bounds.size.height);
    [self.badgeLayer layoutForTileSize:iconSz scale:(scale >= 1.0 ? scale : 2.0)];
    CGSize bs = self.badgeLayer.bounds.size;
    self.badgeLayer.position = CGPointMake(
        CGRectGetMaxX(self.iconLayer.bounds) - bs.width * 0.34,
        CGRectGetMaxY(self.iconLayer.bounds) - bs.height * 0.34
    );
}

- (BOOL)acceptsFirstMouse:(nullable NSEvent *)event { (void)event; return YES; }

- (void)applyVisualStateAnimated:(BOOL)animated {
    CGFloat targetScale = self.dropHighlighted ? 1.15 : (self.reordering ? 1.12 : (self.pressed ? 0.91 : (self.hovered ? 1.11 : 1.0)));
    CGFloat targetOpacity = self.pressed && !self.reordering ? 0.78f : 1.0f;
    [CATransaction begin];
    [CATransaction setAnimationDuration:animated ? 0.14 : 0.0];
    [CATransaction setAnimationTimingFunction:[CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut]];
    self.iconLayer.transform = CATransform3DMakeScale(targetScale, targetScale, 1.0);
    self.iconLayer.opacity = (float)targetOpacity;
    self.iconLayer.shadowOpacity = (self.hovered || self.reordering || self.dropHighlighted) ? 0.42f : 0.28f;
    self.iconLayer.shadowRadius = (self.hovered || self.reordering || self.dropHighlighted) ? 13.0 : 8.0;
    self.iconLayer.borderWidth = self.dropHighlighted ? 2.0 : 0.0;
    self.iconLayer.borderColor = self.dropHighlighted ? [NSColor colorWithWhite:1.0 alpha:0.88].CGColor : NULL;
    self.iconLayer.cornerRadius = self.dropHighlighted ? 16.0 : 0.0;
    [CATransaction commit];
}

- (NSArray<NSURL *> *)fileURLsFromDraggingInfo:(id<NSDraggingInfo>)sender {
    NSPasteboard *pb = sender.draggingPasteboard;
    if (!pb) return @[];
    NSDictionary *opts = @{ NSPasteboardURLReadingFileURLsOnlyKey: @YES };
    NSArray<NSURL *> *urls = [pb readObjectsForClasses:@[NSURL.class] options:opts];
    return [urls isKindOfClass:[NSArray class]] ? urls : @[];
}

- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)sender {
    NSArray<NSURL *> *urls = [self fileURLsFromDraggingInfo:sender];
    if (urls.count == 0) return NSDragOperationNone;
    self.dropHighlighted = YES;
    [self applyVisualStateAnimated:YES];
    if (self.onHoverChanged) self.onHoverChanged(self, YES);
    return NSDragOperationGeneric;
}

- (NSDragOperation)draggingUpdated:(id<NSDraggingInfo>)sender {
    return ([self fileURLsFromDraggingInfo:sender].count > 0) ? NSDragOperationGeneric : NSDragOperationNone;
}

- (void)draggingExited:(id<NSDraggingInfo>)sender {
    (void)sender;
    self.dropHighlighted = NO;
    [self applyVisualStateAnimated:YES];
    if (self.onHoverChanged) self.onHoverChanged(self, NO);
}

- (BOOL)performDragOperation:(id<NSDraggingInfo>)sender {
    self.dropHighlighted = NO;
    [self applyVisualStateAnimated:YES];
    if (self.onHoverChanged) self.onHoverChanged(self, NO);
    NSArray<NSURL *> *urls = [self fileURLsFromDraggingInfo:sender];
    if (urls.count == 0) return NO;
    if (self.onDropFiles) {
        self.onDropFiles(self.record, urls);
        return YES;
    }
    return NO;
}

- (void)mouseEntered:(NSEvent *)event {
    (void)event;
    if (self.reordering) return;
    self.hovered = YES;
    [NSCursor.pointingHandCursor set];
    [self applyVisualStateAnimated:YES];
    if (self.onHoverChanged) self.onHoverChanged(self, YES);
}

- (void)mouseExited:(NSEvent *)event {
    (void)event;
    if (self.reordering) return;
    self.hovered = NO;
    self.pressed = NO;
    [NSCursor.arrowCursor set];
    [self applyVisualStateAnimated:YES];
    if (self.onHoverChanged) self.onHoverChanged(self, NO);
}

- (void)mouseDown:(NSEvent *)event {
    self.pressed = YES;
    self.draggedOut = NO;
    self.reordering = NO;
    self.mouseDownScreenPt = [self.window convertPointToScreen:event.locationInWindow];
    NSPoint localInSuper = [self.superview convertPoint:event.locationInWindow fromView:nil];
    self.reorderGrabOffset = NSMakePoint(localInSuper.x - self.frame.origin.x,
                                         localInSuper.y - self.frame.origin.y);
    [self applyVisualStateAnimated:YES];
}

- (void)mouseDragged:(NSEvent *)event {
    if (!self.pressed || self.draggedOut) return;
    NSPoint sp = [self.window convertPointToScreen:event.locationInWindow];
    CGFloat dragDist = hypot(sp.x - self.mouseDownScreenPt.x, sp.y - self.mouseDownScreenPt.y);
    if (!self.reordering && dragDist >= 8.0) {
        self.reordering = YES;
        self.layer.zPosition = 40.0;
        [self applyVisualStateAnimated:YES];
        if (self.onHoverChanged) self.onHoverChanged(self, NO);
        if (self.onReorderBegan) self.onReorderBegan(self);
    }
    if (self.reordering && self.onReorderMoved) {
        BOOL handedOff = self.onReorderMoved(self, sp);
        if (handedOff) {
            self.draggedOut = YES;
            self.pressed = NO;
            self.reordering = NO;
            self.layer.zPosition = 0.0;
            [self applyVisualStateAnimated:NO];
        }
    }
}

- (void)mouseUp:(NSEvent *)event {
    BOOL wasPressed = self.pressed;
    BOOL wasReordering = self.reordering;
    self.pressed = NO;
    self.reordering = NO;
    self.layer.zPosition = 0.0;
    [self applyVisualStateAnimated:YES];
    if (self.draggedOut) {
        self.draggedOut = NO;
        return;
    }
    if (wasReordering) {
        if (self.onReorderEnded) self.onReorderEnded(self, NO);
        return;
    }
    NSPoint local = [self convertPoint:event.locationInWindow fromView:nil];
    if (wasPressed && NSPointInRect(local, NSInsetRect(self.bounds, -4.0, -4.0)) && self.onActivate) {
        self.onActivate(self.record);
    }
}

- (void)rightMouseDown:(NSEvent *)event {
    if (self.onHoverChanged) self.onHoverChanged(self, NO);
    NSMenu *menu = [[NSMenu alloc] initWithTitle:DKGroupDisplayTitleForRecord(self.record)];
    NSMenuItem *openIt = [[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"Open", nil)
                                                    action:@selector(menuOpenApp:)
                                             keyEquivalent:@""];
    openIt.target = self;
    [menu addItem:openIt];
    [menu addItem:NSMenuItem.separatorItem];

    NSMenuItem *moveOut = [[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"Move Out to Dock", nil)
                                                     action:@selector(menuMoveOutToDock:)
                                              keyEquivalent:@""];
    moveOut.target = self;
    [menu addItem:moveOut];

    NSMenuItem *remIt = [[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"Remove from Group", nil)
                                                   action:@selector(menuRemoveFromGroup:)
                                            keyEquivalent:@""];
    remIt.target = self;
    [menu addItem:remIt];

    [NSMenu popUpContextMenu:menu withEvent:event forView:self];
}

- (void)menuOpenApp:(id)sender         { (void)sender; if (self.onActivate) self.onActivate(self.record); }
- (void)menuMoveOutToDock:(id)sender   { (void)sender; if (self.onRemove) self.onRemove(self.globalIndex, YES); }
- (void)menuRemoveFromGroup:(id)sender { (void)sender; if (self.onRemove) self.onRemove(self.globalIndex, NO); }

@end

#pragma mark - Style 1 Root Container (Smooth Paged Horizontal Scroll with Rubber-Band & Snap)

static CGFloat DKRubberBandClamp(CGFloat value, CGFloat minVal, CGFloat maxVal, CGFloat range) {
    if (value < minVal) {
        CGFloat over = minVal - value;
        return minVal - (over * range) / (over + range);
    }
    if (value > maxVal) {
        CGFloat over = value - maxVal;
        return maxVal + (over * range) / (over + range);
    }
    return value;
}

@interface DKGroupGlassRootView : NSView
@property (nonatomic, assign) NSInteger totalPages;
@property (nonatomic, assign) NSInteger currentPage;
@property (nonatomic, assign) CGFloat pageWidth;
@property (nonatomic, assign) BOOL isDraggingScroll;
@property (nonatomic, assign) BOOL scrollAxisLocked;
@property (nonatomic, assign) BOOL scrollIsHorizontal;
@property (nonatomic, assign) CGFloat dragOffsetX;
@property (nonatomic, assign) CGFloat velocityX;
@property (nonatomic, assign) NSTimeInterval lastScrollTimestamp;
@property (nonatomic, assign) NSTimeInterval lastDiscreteStepTime;
@property (nonatomic, copy, nullable) CGFloat (^onScrollGestureBegan)(void);
@property (nonatomic, copy, nullable) void (^onScrollDragChanged)(CGFloat tx);
@property (nonatomic, copy, nullable) void (^onScrollGestureEnded)(NSInteger targetPage, CGFloat velocityX);
@property (nonatomic, copy, nullable) void (^onStepPage)(NSInteger delta);
@end

@implementation DKGroupGlassRootView

- (void)scrollWheel:(NSEvent *)event {
    if (self.totalPages <= 1 || self.pageWidth <= 1.0) return;

    // Discrete (notched) mouse wheel: step cleanly 1 page at a time with short debounce
    if (!event.hasPreciseScrollingDeltas) {
        CGFloat dx = (fabs(event.scrollingDeltaX) >= fabs(event.scrollingDeltaY))
            ? event.scrollingDeltaX
            : -event.scrollingDeltaY;
        if (fabs(dx) < 0.25) return;
        NSTimeInterval now = event.timestamp;
        if ((now - self.lastDiscreteStepTime) < 0.22) return;
        self.lastDiscreteStepTime = now;
        NSInteger delta = (dx < 0.0) ? 1 : -1;
        if (self.onStepPage) self.onStepPage(delta);
        return;
    }

    // Ignore macOS inertia momentum phase so a single flick snaps cleanly 1 page at a time
    // instead of coasting past the detent or double-flipping pages.
    if (event.momentumPhase != NSEventPhaseNone) {
        return;
    }

    CGFloat minX = -(CGFloat)(self.totalPages - 1) * self.pageWidth;
    CGFloat maxX = 0.0;

    if (event.phase == NSEventPhaseBegan || event.phase == NSEventPhaseMayBegin) {
        self.isDraggingScroll = NO;
        self.scrollAxisLocked = NO;
        self.scrollIsHorizontal = NO;
        self.velocityX = 0.0;
        self.lastScrollTimestamp = event.timestamp;
        self.dragOffsetX = -(CGFloat)self.currentPage * self.pageWidth;
        return;
    }

    if (event.phase == NSEventPhaseChanged) {
        CGFloat dx = event.scrollingDeltaX;
        CGFloat dy = event.scrollingDeltaY;

        if (!self.scrollAxisLocked) {
            if (fabs(dx) < 0.8 && fabs(dy) < 0.8) return;
            self.scrollAxisLocked = YES;
            self.scrollIsHorizontal = (fabs(dx) >= fabs(dy) * 0.75);
            if (self.scrollIsHorizontal) {
                self.isDraggingScroll = YES;
                if (self.onScrollGestureBegan) {
                    self.dragOffsetX = self.onScrollGestureBegan();
                } else {
                    self.dragOffsetX = -(CGFloat)self.currentPage * self.pageWidth;
                }
                self.lastScrollTimestamp = event.timestamp;
            }
        }
        if (!self.scrollIsHorizontal) return;

        NSTimeInterval dt = event.timestamp - self.lastScrollTimestamp;
        self.lastScrollTimestamp = event.timestamp;
        if (dt > 0.001 && dt < 0.25) {
            CGFloat instV = dx / (CGFloat)dt;
            self.velocityX = self.velocityX * 0.35 + instV * 0.65;
        }

        // Apply slight resistance only beyond the first/last page edges (iOS rubber-band)
        self.dragOffsetX += dx;
        CGFloat visualTx = DKRubberBandClamp(self.dragOffsetX, minX, maxX, 76.0);
        if (self.onScrollDragChanged) {
            self.onScrollDragChanged(visualTx);
        }
        return;
    }

    if (event.phase == NSEventPhaseEnded || event.phase == NSEventPhaseCancelled) {
        if (!self.isDraggingScroll) {
            self.scrollAxisLocked = NO;
            self.scrollIsHorizontal = NO;
            return;
        }
        BOOL cancelled = (event.phase == NSEventPhaseCancelled);
        self.isDraggingScroll = NO;
        self.scrollAxisLocked = NO;
        self.scrollIsHorizontal = NO;

        NSInteger targetPage = self.currentPage;
        if (!cancelled) {
            CGFloat clampedX = MAX(minX, MIN(maxX, self.dragOffsetX));
            CGFloat pageFloat = -clampedX / self.pageWidth;
            CGFloat relFromStart = pageFloat - (CGFloat)self.currentPage;

            // Fast flick snaps cleanly by 1 discrete page (iOS detent feel)
            if (self.velocityX < -210.0) {
                targetPage = self.currentPage + 1;
            } else if (self.velocityX > 210.0) {
                targetPage = self.currentPage - 1;
            } else if (relFromStart >= 0.24) {
                targetPage = (NSInteger)ceil(pageFloat);
            } else if (relFromStart <= -0.24) {
                targetPage = (NSInteger)floor(pageFloat);
            } else {
                targetPage = (NSInteger)llround(pageFloat);
            }
            targetPage = MAX(0, MIN(self.totalPages - 1, targetPage));
        }
        if (self.onScrollGestureEnded) {
            self.onScrollGestureEnded(targetPage, self.velocityX);
        }
        self.velocityX = 0.0;
    }
}

@end

#pragma mark - Style 2: Ultra-Sharp Radial Arc Fan (Tapered Beams + 256px Retina Icons + Native Cove Tooltip)

@interface DKRadialSpokeItem : NSObject
@property (nonatomic, strong) DKTileRecord *record;
@property (nonatomic, assign) NSUInteger globalIndex;
@property (nonatomic, assign) double angleRad;
@property (nonatomic, assign) CGFloat radius;
@property (nonatomic, assign) CGPoint settledCenter;
@property (nonatomic, assign) CGPoint hoverCenter;
@property (nonatomic, assign) double iconRotationRad;
@property (nonatomic, strong) CALayer *iconLayer;
@property (nonatomic, strong, nullable) CALayer *runningDotLayer;
@property (nonatomic, strong) CAGradientLayer *beamGradientLayer;
@property (nonatomic, strong) CAShapeLayer *beamMaskLayer;
@end

@implementation DKRadialSpokeItem
@end

@interface DKGroupRadialCanvasView : NSView
@property (nonatomic, strong) NSMutableArray<DKRadialSpokeItem *> *spokes;
@property (nonatomic, weak, nullable) DKRadialSpokeItem *hoveredSpoke;
@property (nonatomic, weak, nullable) DKRadialSpokeItem *pressedSpoke;
@property (nonatomic, assign) CGPoint anchorPt;
@property (nonatomic, assign) NSInteger currentPage;
@property (nonatomic, assign) NSInteger totalPages;
@property (nonatomic, assign) NSRect prevPageRect;
@property (nonatomic, assign) NSRect nextPageRect;
@property (nonatomic, strong, nullable) CALayer *pagerContainerLayer;
@property (nonatomic, assign) CGFloat accumScrollX;
@property (nonatomic, assign) BOOL scrollDidFlip;

@property (nonatomic, copy, nullable) void (^onActivate)(DKTileRecord *rec);
@property (nonatomic, copy, nullable) void (^onStepPage)(NSInteger delta);
@property (nonatomic, copy, nullable) void (^onClickEmpty)(void);
@property (nonatomic, copy, nullable) void (^onRemove)(NSUInteger idx, BOOL pinBack);
@property (nonatomic, copy, nullable) void (^onHoverSpoke)(DKRadialSpokeItem * _Nullable spoke);

- (nullable DKRadialSpokeItem *)spokeAtLocalPoint:(NSPoint)local;
- (BOOL)isInteractiveAtLocalPoint:(NSPoint)local;
- (void)updateHoverAtLocalPoint:(NSPoint)local;
@end

@implementation DKGroupRadialCanvasView

- (instancetype)initWithFrame:(NSRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.wantsLayer = YES;
        self.layer.masksToBounds = NO;
        _spokes = [NSMutableArray array];
    }
    return self;
}

- (BOOL)isOpaque { return NO; }
- (BOOL)acceptsFirstMouse:(nullable NSEvent *)event { (void)event; return YES; }

- (nullable DKRadialSpokeItem *)spokeAtLocalPoint:(NSPoint)local {
    DKRadialSpokeItem *best = nil;
    CGFloat bestDist = 38.0;
    for (DKRadialSpokeItem *sp in self.spokes) {
        CGPoint c = (sp == self.hoveredSpoke) ? sp.hoverCenter : sp.settledCenter;
        CGFloat d = hypot(local.x - c.x, local.y - c.y);
        if (d < bestDist) {
            bestDist = d;
            best = sp;
        }
    }
    return best;
}

- (BOOL)isInteractiveAtLocalPoint:(NSPoint)local {
    if ([self spokeAtLocalPoint:local] != nil) return YES;
    if (self.totalPages > 1) {
        if (NSPointInRect(local, NSInsetRect(self.prevPageRect, -6.0, -6.0)) ||
            NSPointInRect(local, NSInsetRect(self.nextPageRect, -6.0, -6.0))) {
            return YES;
        }
    }
    return NO;
}

- (void)applySpokeHover:(DKRadialSpokeItem *)sp hovered:(BOOL)hovered {
    if (!sp) return;
    [CATransaction begin];
    [CATransaction setAnimationDuration:0.16];
    [CATransaction setAnimationTimingFunction:[CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut]];
    sp.iconLayer.position = hovered ? sp.hoverCenter : sp.settledCenter;
    CATransform3D rot = CATransform3DMakeRotation(sp.iconRotationRad, 0.0, 0.0, 1.0);
    CGFloat sc = hovered ? 1.15 : 1.0;
    sp.iconLayer.transform = CATransform3DScale(rot, sc, sc, 1.0);
    sp.iconLayer.shadowOpacity = hovered ? 0.44f : 0.30f;
    sp.iconLayer.shadowRadius = hovered ? 12.0 : 8.0;
    sp.iconLayer.zPosition = hovered ? 14.0 : 4.0;
    sp.beamGradientLayer.colors = @[
        (__bridge id)[NSColor colorWithSRGBRed:0.90 green:0.95 blue:1.0 alpha:hovered ? 0.44 : 0.26].CGColor,
        (__bridge id)[NSColor colorWithSRGBRed:0.78 green:0.88 blue:1.0 alpha:hovered ? 0.14 : 0.05].CGColor,
    ];
    [CATransaction commit];
}

- (void)updateHoverAtLocalPoint:(NSPoint)local {
    DKRadialSpokeItem *hit = [self spokeAtLocalPoint:local];
    if (hit != self.hoveredSpoke) {
        DKRadialSpokeItem *prev = self.hoveredSpoke;
        self.hoveredSpoke = hit;
        if (prev) [self applySpokeHover:prev hovered:NO];
        if (hit) {
            [self applySpokeHover:hit hovered:YES];
            [NSCursor.pointingHandCursor set];
        } else {
            if ([self isInteractiveAtLocalPoint:local]) {
                [NSCursor.pointingHandCursor set];
            } else {
                [NSCursor.arrowCursor set];
            }
        }
        if (self.onHoverSpoke) {
            self.onHoverSpoke(hit);
        }
    }
}

- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    for (NSTrackingArea *ta in self.trackingAreas) [self removeTrackingArea:ta];
    NSTrackingArea *ta = [[NSTrackingArea alloc] initWithRect:self.bounds
                                                      options:NSTrackingMouseMoved | NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways | NSTrackingInVisibleRect
                                                        owner:self
                                                     userInfo:nil];
    [self addTrackingArea:ta];
}

- (void)mouseMoved:(NSEvent *)event {
    [self updateHoverAtLocalPoint:[self convertPoint:event.locationInWindow fromView:nil]];
}

- (void)clearHoverState {
    if (self.hoveredSpoke) {
        DKRadialSpokeItem *prev = self.hoveredSpoke;
        self.hoveredSpoke = nil;
        [self applySpokeHover:prev hovered:NO];
        if (self.onHoverSpoke) self.onHoverSpoke(nil);
    }
    [NSCursor.arrowCursor set];
}

- (void)mouseExited:(NSEvent *)event {
    (void)event;
    [self clearHoverState];
}

- (void)mouseDown:(NSEvent *)event {
    NSPoint local = [self convertPoint:event.locationInWindow fromView:nil];
    if (self.totalPages > 1) {
        if (NSPointInRect(local, NSInsetRect(self.prevPageRect, -6.0, -6.0))) {
            if (self.onStepPage) self.onStepPage(-1);
            return;
        }
        if (NSPointInRect(local, NSInsetRect(self.nextPageRect, -6.0, -6.0))) {
            if (self.onStepPage) self.onStepPage(1);
            return;
        }
    }
    self.pressedSpoke = [self spokeAtLocalPoint:local];
    if (!self.pressedSpoke && self.onClickEmpty) {
        self.onClickEmpty();
    }
}

- (void)mouseUp:(NSEvent *)event {
    DKRadialSpokeItem *pressed = self.pressedSpoke;
    self.pressedSpoke = nil;
    if (!pressed) return;
    NSPoint local = [self convertPoint:event.locationInWindow fromView:nil];
    if ([self spokeAtLocalPoint:local] == pressed && self.onActivate) {
        self.onActivate(pressed.record);
    }
}

- (void)rightMouseDown:(NSEvent *)event {
    NSPoint local = [self convertPoint:event.locationInWindow fromView:nil];
    DKRadialSpokeItem *sp = [self spokeAtLocalPoint:local];
    if (!sp) return;
    if (self.onHoverSpoke) self.onHoverSpoke(nil);
    NSMenu *menu = [[NSMenu alloc] initWithTitle:DKGroupDisplayTitleForRecord(sp.record)];
    NSMenuItem *openIt = [[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"Open", nil) action:@selector(radialMenuOpen:) keyEquivalent:@""];
    openIt.target = self;
    openIt.representedObject = sp;
    [menu addItem:openIt];
    [menu addItem:NSMenuItem.separatorItem];
    NSMenuItem *moveOut = [[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"Move Out to Dock", nil) action:@selector(radialMenuMoveOut:) keyEquivalent:@""];
    moveOut.target = self;
    moveOut.representedObject = sp;
    [menu addItem:moveOut];
    NSMenuItem *remIt = [[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"Remove from Group", nil) action:@selector(radialMenuRemove:) keyEquivalent:@""];
    remIt.target = self;
    remIt.representedObject = sp;
    [menu addItem:remIt];
    [NSMenu popUpContextMenu:menu withEvent:event forView:self];
}

- (void)radialMenuOpen:(NSMenuItem *)sender {
    DKRadialSpokeItem *sp = sender.representedObject;
    if (sp && self.onActivate) self.onActivate(sp.record);
}
- (void)radialMenuMoveOut:(NSMenuItem *)sender {
    DKRadialSpokeItem *sp = sender.representedObject;
    if (sp && self.onRemove) self.onRemove(sp.globalIndex, YES);
}
- (void)radialMenuRemove:(NSMenuItem *)sender {
    DKRadialSpokeItem *sp = sender.representedObject;
    if (sp && self.onRemove) self.onRemove(sp.globalIndex, NO);
}

- (void)scrollWheel:(NSEvent *)event {
    if (self.totalPages <= 1 || !self.onStepPage) return;
    if (event.phase == NSEventPhaseBegan || event.phase == NSEventPhaseMayBegin) {
        self.accumScrollX = 0.0;
        self.scrollDidFlip = NO;
    }
    if (fabs(event.scrollingDeltaX) > fabs(event.scrollingDeltaY) && fabs(event.scrollingDeltaX) > 1.0) {
        self.accumScrollX += event.scrollingDeltaX;
        if (!self.scrollDidFlip && fabs(self.accumScrollX) >= 34.0) {
            self.scrollDidFlip = YES;
            self.onStepPage((self.accumScrollX < 0.0) ? 1 : -1);
        }
    }
    if (event.phase == NSEventPhaseEnded || event.phase == NSEventPhaseCancelled) {
        self.accumScrollX = 0.0;
        self.scrollDidFlip = NO;
    }
}

@end

#pragma mark - DKAppGroupController

@interface DKAppGroupController ()
@property (nonatomic, assign, readwrite) BOOL expanded;
@property (nonatomic, weak, readwrite, nullable) DKTile *activeTile;
@property (nonatomic, assign, readwrite) DKAppGroupOpenStyle activeStyle;
@property (nonatomic, assign, readwrite) NSInteger currentPage;
@property (nonatomic, assign, readwrite) NSInteger totalPages;
@property (nonatomic, strong, nullable) NSPanel *panel;
@property (nonatomic, weak, nullable) DKGroupGlassRootView *glassRootView;
@property (nonatomic, weak, nullable) NSView *gridHostView;
@property (nonatomic, weak, nullable) NSView *pageDotsHostView;
@property (nonatomic, assign) CGFloat gridPageWidth;
@property (nonatomic, assign) CGFloat gridSidePadding;
@property (nonatomic, assign) CGFloat gridOriginYInRoot;
@property (nonatomic, assign) CGFloat gridContentHeight;
@property (nonatomic, assign) CGFloat currentTrackOffsetX;
@property (nonatomic, assign) uint64_t snapGeneration;
@property (nonatomic, assign) BOOL isScrollAnimatingOrDragging;
@property (nonatomic, strong, nullable) NSMutableArray<DKGroupIconCellView *> *gridCells;
@property (nonatomic, weak, nullable) DKGroupIconCellView *reorderingCell;
@property (nonatomic, assign) NSUInteger reorderFromIndex;
@property (nonatomic, assign) NSUInteger reorderTargetIndex;
@property (nonatomic, strong, nullable) CAGradientLayer *leftEdgeGlowLayer;
@property (nonatomic, strong, nullable) CAGradientLayer *rightEdgeGlowLayer;
@property (nonatomic, strong, nullable) NSTimer *edgeFlipTimer;
@property (nonatomic, assign) NSInteger pendingEdgeFlipDir;
@property (nonatomic, weak, nullable) DKGroupRadialCanvasView *radialCanvas;
@property (nonatomic, assign) NSRect anchorRect;
@property (nonatomic, assign) DKOrientation orientation;
@property (nonatomic, strong, nullable) NSScreen *screen;
@property (nonatomic, assign) DKAppGroupOpenStyle lastDefaultStyle;
@property (nonatomic, strong, nullable) id globalClickMonitor;
@property (nonatomic, strong, nullable) id localKeyMonitor;
@property (nonatomic, strong, nullable) id radialMouseGlobalMonitor;
@property (nonatomic, strong, nullable) id radialMouseLocalMonitor;
@end

@implementation DKAppGroupController

- (void)dealloc {
    [self dismissAnimated:NO];
}

- (NSRect)panelFrame {
    return self.panel ? self.panel.frame : NSZeroRect;
}

- (BOOL)panelIgnoresMouseEvents {
    return self.panel ? self.panel.ignoresMouseEvents : YES;
}

- (BOOL)isDarkAppearance {
    NSAppearance *app = NSApp.effectiveAppearance;
    return [[app bestMatchFromAppearancesWithNames:@[NSAppearanceNameDarkAqua, NSAppearanceNameAqua]]
            isEqualToString:NSAppearanceNameDarkAqua];
}

- (void)clearTooltip {
    if (self.onHoverTooltip) {
        self.onHoverTooltip(nil, NSZeroRect, nil);
    }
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
    if (self.radialMouseGlobalMonitor) {
        [NSEvent removeMonitor:self.radialMouseGlobalMonitor];
        self.radialMouseGlobalMonitor = nil;
    }
    if (self.radialMouseLocalMonitor) {
        [NSEvent removeMonitor:self.radialMouseLocalMonitor];
        self.radialMouseLocalMonitor = nil;
    }
}

- (void)installMonitors {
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
    self.localKeyMonitor = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown
                                                                 handler:^NSEvent * _Nullable(NSEvent *event) {
        __strong typeof(weakSelf) s = weakSelf;
        if (!s || !s.expanded) return event;
        if (event.keyCode == 53) { // Escape
            [s dismissAnimated:YES];
            return nil;
        }
        if (s.totalPages > 1) {
            if (event.keyCode == 123) { // Left arrow
                [s goToPage:s.currentPage - 1 animated:YES];
                return nil;
            } else if (event.keyCode == 124) { // Right arrow
                [s goToPage:s.currentPage + 1 animated:YES];
                return nil;
            }
        }
        return event;
    }];
    if (self.activeStyle == DKAppGroupOpenStyleRadialArc && !self.radialMouseGlobalMonitor) {
        NSEventMask mm = NSEventMaskMouseMoved | NSEventMaskLeftMouseDragged;
        self.radialMouseGlobalMonitor = [NSEvent addGlobalMonitorForEventsMatchingMask:mm handler:^(NSEvent *event) {
            (void)event;
            [weakSelf updateRadialMousePassthroughAtScreenPoint:NSEvent.mouseLocation];
        }];
        self.radialMouseLocalMonitor = [NSEvent addLocalMonitorForEventsMatchingMask:mm handler:^NSEvent * _Nullable(NSEvent *event) {
            [weakSelf updateRadialMousePassthroughAtScreenPoint:NSEvent.mouseLocation];
            return event;
        }];
    }
}

- (void)updateRadialMousePassthroughAtScreenPoint:(NSPoint)screenPt {
    if (!self.expanded || self.activeStyle != DKAppGroupOpenStyleRadialArc || !self.panel || !self.radialCanvas) {
        return;
    }
    DKGroupRadialCanvasView *canvas = self.radialCanvas;
    if (canvas.pressedSpoke != nil) {
        if (self.panel.ignoresMouseEvents) self.panel.ignoresMouseEvents = NO;
        return;
    }
    BOOL interactive = NO;
    if (NSPointInRect(screenPt, self.panel.frame)) {
        NSPoint local = [self.panel convertPointFromScreen:screenPt];
        interactive = [canvas isInteractiveAtLocalPoint:local];
        [canvas updateHoverAtLocalPoint:local];
    } else if (canvas.hoveredSpoke) {
        [canvas clearHoverState];
    }
    BOOL shouldIgnore = !interactive;
    if (self.panel.ignoresMouseEvents != shouldIgnore) {
        self.panel.ignoresMouseEvents = shouldIgnore;
    }
}

- (void)toggleGroupTile:(DKTile *)groupTile
       anchorScreenRect:(NSRect)tileScreenRect
            orientation:(DKOrientation)orientation
                 screen:(NSScreen *)screen
           defaultStyle:(DKAppGroupOpenStyle)defaultStyle {
    if (self.expanded && self.activeTile == groupTile) {
        [self dismissAnimated:YES];
        return;
    }
    [self openGroupTile:groupTile
       anchorScreenRect:tileScreenRect
            orientation:orientation
                 screen:screen
           defaultStyle:defaultStyle];
}

- (void)openGroupTile:(DKTile *)groupTile
     anchorScreenRect:(NSRect)tileScreenRect
          orientation:(DKOrientation)orientation
               screen:(NSScreen *)screen
         defaultStyle:(DKAppGroupOpenStyle)defaultStyle {
    [self dismissAnimated:NO];
    if (!groupTile || groupTile.kind != DKTileKindAppGroup || !screen) return;

    DKAppGroupOpenStyle resolved = (groupTile.groupStyle != DKAppGroupOpenStyleDefault)
        ? groupTile.groupStyle
        : ((defaultStyle == DKAppGroupOpenStyleRadialArc) ? DKAppGroupOpenStyleRadialArc : DKAppGroupOpenStyleGlassGrid);

    NSUInteger count = groupTile.groupItems.count;
    self.activeTile = groupTile;
    self.activeStyle = resolved;
    self.anchorRect = tileScreenRect;
    self.orientation = orientation;
    self.screen = screen;
    self.lastDefaultStyle = defaultStyle;
    self.totalPages = MAX((NSInteger)1, (NSInteger)((count + DK_APP_GROUP_PAGE_SIZE - 1) / DK_APP_GROUP_PAGE_SIZE));
    self.currentPage = 0;

    if (resolved == DKAppGroupOpenStyleRadialArc && orientation == DKOrientationBottom) {
        [self showRadialArcPage:0 animated:YES];
    } else {
        [self showGlassGridPage:0 slideDirection:0 animated:YES];
    }
}

- (void)goToPage:(NSInteger)page animated:(BOOL)animated {
    if (!self.expanded || !self.activeTile || self.totalPages <= 1) return;
    NSInteger clamped = MAX(0, MIN(self.totalPages - 1, page));
    BOOL changed = (clamped != self.currentPage);
    self.currentPage = clamped;
    if (self.glassRootView) {
        self.glassRootView.currentPage = clamped;
        self.glassRootView.totalPages = self.totalPages;
    }
    if (changed) {
        [self clearTooltip];
    }

    if (self.activeStyle == DKAppGroupOpenStyleRadialArc && self.orientation == DKOrientationBottom) {
        if (!changed) return;
        [self.panel orderOut:nil];
        self.panel = nil;
        self.radialCanvas = nil;
        [self showRadialArcPage:clamped animated:animated];
    } else if (self.panel && self.gridHostView && self.gridPageWidth > 1.0) {
        // Keep the 3x3 Liquid Glass squircle completely stationary while smoothly snapping the side-by-side page track!
        [self snapGlassTrackToPage:clamped velocityX:0.0 animated:animated];
        [self updatePageDotsActivePage:clamped animated:animated];
    } else if (changed) {
        [self.panel orderOut:nil];
        self.panel = nil;
        self.glassRootView = nil;
        self.gridHostView = nil;
        self.pageDotsHostView = nil;
        [self showGlassGridPage:clamped slideDirection:0 animated:animated];
    }
}

- (void)dismiss {
    [self dismissAnimated:NO];
}

- (void)dismissAnimated:(BOOL)animated {
    BOOL wasExpanded = self.expanded;
    DKAppGroupOpenStyle wasStyle = self.activeStyle;
    DKGroupRadialCanvasView *canvas = self.radialCanvas;
    NSPanel *p = self.panel;

    [self clearTooltip];
    [self cancelEdgeFlipTimerAndGlows];
    [self removeMonitors];
    self.expanded = NO;
    self.activeTile = nil;
    self.panel = nil;
    self.glassRootView = nil;
    self.gridHostView = nil;
    self.pageDotsHostView = nil;
    self.leftEdgeGlowLayer = nil;
    self.rightEdgeGlowLayer = nil;
    self.reorderingCell = nil;
    self.gridPageWidth = 0.0;
    self.currentTrackOffsetX = 0.0;
    self.snapGeneration++;
    self.isScrollAnimatingOrDragging = NO;
    self.radialCanvas = nil;

    if (p) {
        p.ignoresMouseEvents = YES;
        BOOL reduceMotion = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
        if (animated && !reduceMotion && wasExpanded) {
            if (wasStyle == DKAppGroupOpenStyleRadialArc && canvas && canvas.spokes.count > 0) {
                const double dur = 0.18;
                CAMediaTimingFunction *easeIn = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseIn];
                [CATransaction begin];
                [CATransaction setAnimationDuration:dur];
                [CATransaction setAnimationTimingFunction:easeIn];
                [CATransaction setCompletionBlock:^{
                    [p orderOut:nil];
                }];
                for (DKRadialSpokeItem *sp in canvas.spokes) {
                    CABasicAnimation *pos = [CABasicAnimation animationWithKeyPath:@"position"];
                    pos.fromValue = [NSValue valueWithPoint:NSPointFromCGPoint(sp.iconLayer.presentationLayer ? sp.iconLayer.presentationLayer.position : sp.iconLayer.position)];
                    pos.toValue = [NSValue valueWithPoint:NSPointFromCGPoint(canvas.anchorPt)];
                    pos.duration = dur;
                    pos.timingFunction = easeIn;

                    CABasicAnimation *sc = [CABasicAnimation animationWithKeyPath:@"transform"];
                    sc.fromValue = [NSValue valueWithCATransform3D:sp.iconLayer.presentationLayer ? sp.iconLayer.presentationLayer.transform : sp.iconLayer.transform];
                    sc.toValue = [NSValue valueWithCATransform3D:CATransform3DMakeScale(0.25, 0.25, 1.0)];
                    sc.duration = dur;
                    sc.timingFunction = easeIn;

                    CABasicAnimation *op = [CABasicAnimation animationWithKeyPath:@"opacity"];
                    op.fromValue = @1.0;
                    op.toValue = @0.0;
                    op.duration = dur;

                    sp.iconLayer.position = canvas.anchorPt;
                    sp.iconLayer.opacity = 0.0f;
                    sp.beamGradientLayer.opacity = 0.0f;
                    [sp.iconLayer addAnimation:pos forKey:@"dkClosePos"];
                    [sp.iconLayer addAnimation:sc forKey:@"dkCloseSc"];
                    [sp.iconLayer addAnimation:op forKey:@"dkCloseOp"];
                }
                if (canvas.pagerContainerLayer) canvas.pagerContainerLayer.opacity = 0.0f;
                [CATransaction commit];
            } else {
                [NSAnimationContext runAnimationGroup:^(NSAnimationContext *ctx) {
                    ctx.duration = 0.15;
                    ctx.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseIn];
                    p.animator.alphaValue = 0.0;
                    NSRect f = p.frame;
                    f.origin.y -= 8.0;
                    [p.animator setFrame:f display:YES];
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

- (void)refreshDisplayedBadges {
    if (!self.expanded || !self.badgeProvider) return;
    CGFloat scale = self.panel.backingScaleFactor > 0 ? self.panel.backingScaleFactor : 2.0;
    for (DKGroupIconCellView *cell in self.gridCells) {
        [cell setBadgeText:self.badgeProvider(cell.record) scale:scale];
    }
}

#pragma mark - Style 1 Implementation: 1:1 Image 2 Fixed 3x3 Liquid Glass Squircle (9 apps/page)

+ (NSUInteger)crossPageTargetIndexForPointInGrid:(NSPoint)ptInGrid
                                      gridHeight:(CGFloat)gridHeight
                                            page:(NSInteger)page
                                      totalCount:(NSUInteger)totalCount
                                        iconSize:(CGFloat)iconSize
                                             gap:(CGFloat)gap {
    if (totalCount == 0) return 0;
    NSInteger clampedPage = MAX(0, page);
    CGFloat step = MAX(1.0, iconSize + gap);
    NSInteger col = (NSInteger)floor(ptInGrid.x / step);
    NSInteger row = (NSInteger)floor((gridHeight - ptInGrid.y) / step);
    if (col < 0) col = 0;
    if (col > 2) col = 2;
    if (row < 0) row = 0;
    if (row > 2) row = 2;
    NSUInteger candidate = (NSUInteger)clampedPage * DK_APP_GROUP_PAGE_SIZE + (NSUInteger)(row * 3 + col);
    if (candidate >= totalCount) {
        candidate = totalCount - 1;
    }
    return candidate;
}

- (void)cancelEdgeFlipTimerAndGlows {
    [self.edgeFlipTimer invalidate];
    self.edgeFlipTimer = nil;
    self.pendingEdgeFlipDir = 0;
    [self setEdgeGlowDirection:0];
}

- (void)setEdgeGlowDirection:(NSInteger)dir {
    [CATransaction begin];
    [CATransaction setAnimationDuration:0.16];
    [CATransaction setAnimationTimingFunction:[CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut]];
    self.leftEdgeGlowLayer.opacity = (dir < 0) ? 0.28f : 0.0f;
    self.rightEdgeGlowLayer.opacity = (dir > 0) ? 0.28f : 0.0f;
    [CATransaction commit];
}

- (void)reflowCellsForCrossPageDragCell:(DKGroupIconCellView *)draggedCell {
    DKTile *gt = self.activeTile;
    if (!gt || !draggedCell) return;
    NSUInteger totalCount = gt.groupItems.count;
    if (totalCount == 0) return;

    const NSUInteger cols = 3;
    const CGFloat iconSz = 74.0;
    const CGFloat gap = 6.0;
    const CGFloat step = iconSz + gap;
    const CGFloat gridH = self.gridContentHeight;

    NSPoint centerInRoot = NSMakePoint(NSMidX(draggedCell.frame), NSMidY(draggedCell.frame));
    NSPoint ptInGrid = NSMakePoint(centerInRoot.x - self.gridSidePadding,
                                   centerInRoot.y - self.gridOriginYInRoot);
    NSUInteger nextGlobal = [DKAppGroupController crossPageTargetIndexForPointInGrid:ptInGrid
                                                                          gridHeight:gridH
                                                                                page:self.currentPage
                                                                          totalCount:totalCount
                                                                            iconSize:iconSz
                                                                                 gap:gap];
    if (nextGlobal == self.reorderTargetIndex) return;
    self.reorderTargetIndex = nextGlobal;

    [NSAnimationContext runAnimationGroup:^(NSAnimationContext * _Nonnull ctx) {
        ctx.duration = 0.17;
        ctx.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
        for (DKGroupIconCellView *other in self.gridCells) {
            if (other == draggedCell) continue;
            NSUInteger visualIdx = other.globalIndex;
            if (self.reorderFromIndex < self.reorderTargetIndex) {
                if (other.globalIndex > self.reorderFromIndex && other.globalIndex <= self.reorderTargetIndex) {
                    visualIdx = other.globalIndex - 1;
                }
            } else if (self.reorderFromIndex > self.reorderTargetIndex) {
                if (other.globalIndex >= self.reorderTargetIndex && other.globalIndex < self.reorderFromIndex) {
                    visualIdx = other.globalIndex + 1;
                }
            }
            NSUInteger vPg = visualIdx / DK_APP_GROUP_PAGE_SIZE;
            NSUInteger vLocal = visualIdx % DK_APP_GROUP_PAGE_SIZE;
            NSUInteger vCol = vLocal % cols;
            NSUInteger vRow = vLocal / cols;
            CGFloat vOriginX = (CGFloat)vPg * self.gridPageWidth + self.gridSidePadding;
            NSRect tf = NSMakeRect(vOriginX + vCol * step,
                                   gridH - (vRow + 1) * iconSz - vRow * gap,
                                   iconSz,
                                   iconSz);
            other.animator.frame = tf;
        }
    } completionHandler:nil];
}

- (void)scheduleEdgeFlipInDirection:(NSInteger)dir delay:(NSTimeInterval)delay {
    if (dir == 0) {
        [self cancelEdgeFlipTimerAndGlows];
        return;
    }
    if (self.pendingEdgeFlipDir == dir && self.edgeFlipTimer != nil) {
        return;
    }
    [self.edgeFlipTimer invalidate];
    self.edgeFlipTimer = nil;
    self.pendingEdgeFlipDir = dir;
    [self setEdgeGlowDirection:dir];

    __weak typeof(self) weakSelf = self;
    self.edgeFlipTimer = [NSTimer scheduledTimerWithTimeInterval:delay repeats:NO block:^(NSTimer * _Nonnull timer) {
        (void)timer;
        __strong typeof(weakSelf) s = weakSelf;
        if (!s || !s.expanded || !s.reorderingCell) return;
        s.edgeFlipTimer = nil;
        NSInteger nextPage = s.currentPage + dir;
        if (nextPage < 0 || nextPage >= s.totalPages) {
            [s cancelEdgeFlipTimerAndGlows];
            return;
        }
        s.currentPage = nextPage;
        if (s.glassRootView) {
            s.glassRootView.currentPage = nextPage;
        }
        [s snapGlassTrackToPage:nextPage velocityX:0.0 animated:YES];
        [s updatePageDotsActivePage:nextPage animated:YES];
        [s reflowCellsForCrossPageDragCell:s.reorderingCell];

        // Allow continuous stepping across 3+ pages if pointer stays on the edge
        NSInteger further = nextPage + dir;
        if (further >= 0 && further < s.totalPages) {
            s.pendingEdgeFlipDir = 0;
            [s scheduleEdgeFlipInDirection:dir delay:0.54];
        } else {
            s.pendingEdgeFlipDir = 0;
            [s setEdgeGlowDirection:0];
        }
    }];
}

- (CGFloat)presentationTrackOffsetX {
    CALayer *layer = self.gridHostView.layer;
    if (!layer) return self.currentTrackOffsetX;
    CALayer *pres = layer.presentationLayer;
    if (pres) {
        return pres.transform.m41;
    }
    return layer.transform.m41;
}

- (void)applyTrackOffsetXImmediate:(CGFloat)tx {
    CALayer *layer = self.gridHostView.layer;
    if (!layer) return;
    self.snapGeneration++;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [layer removeAnimationForKey:@"dkPageSnap"];
    layer.transform = CATransform3DMakeTranslation(tx, 0.0, 0.0);
    [CATransaction commit];
    self.currentTrackOffsetX = tx;

    if (self.gridPageWidth > 1.0 && self.totalPages > 1) {
        NSInteger previewPage = MAX(0, MIN(self.totalPages - 1, (NSInteger)llround(-tx / self.gridPageWidth)));
        [self updatePageDotsActivePage:previewPage animated:YES];
    }
}

- (void)snapGlassTrackToPage:(NSInteger)page
                   velocityX:(CGFloat)velocityX
                    animated:(BOOL)animated {
    CALayer *layer = self.gridHostView.layer;
    if (!layer || self.gridPageWidth <= 1.0) return;

    CGFloat targetX = -(CGFloat)page * self.gridPageWidth;
    CGFloat fromX = [self presentationTrackOffsetX];
    BOOL reduceMotion = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;

    if (!animated || reduceMotion || fabs(targetX - fromX) < 0.5) {
        self.isScrollAnimatingOrDragging = NO;
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        [layer removeAnimationForKey:@"dkPageSnap"];
        layer.transform = CATransform3DMakeTranslation(targetX, 0.0, 0.0);
        [CATransaction commit];
        self.currentTrackOffsetX = targetX;
        return;
    }

    // Critically damped iOS-style detent spring (crisp stop, zero sloppy wobble!)
    CGFloat distance = targetX - fromX;
    CGFloat normV = 0.0;
    if (fabs(distance) > 1.0) {
        normV = MAX(-14.0, MIN(14.0, velocityX / fabs(distance)));
        if (distance < 0.0) normV = -normV;
    }

    CASpringAnimation *snap = [CASpringAnimation animationWithKeyPath:@"transform.translation.x"];
    snap.fromValue = @(fromX);
    snap.toValue = @(targetX);
    snap.mass = 1.0;
    snap.stiffness = 380.0;
    snap.damping = 34.0;
    snap.initialVelocity = normV;
    snap.duration = MIN(0.55, snap.settlingDuration);

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    layer.transform = CATransform3DMakeTranslation(targetX, 0.0, 0.0);
    [CATransaction commit];
    self.currentTrackOffsetX = targetX;

    [layer removeAnimationForKey:@"dkPageSnap"];
    uint64_t gen = ++self.snapGeneration;
    self.isScrollAnimatingOrDragging = YES;
    [CATransaction begin];
    __weak typeof(self) weakSelf = self;
    [CATransaction setCompletionBlock:^{
        __strong typeof(weakSelf) s = weakSelf;
        if (s && s.snapGeneration == gen && (!s.glassRootView || !s.glassRootView.isDraggingScroll)) {
            s.isScrollAnimatingOrDragging = NO;
        }
    }];
    [layer addAnimation:snap forKey:@"dkPageSnap"];
    [CATransaction commit];
}

- (void)populateAllPagesInTrackHost:(NSView *)trackHost
                          pageWidth:(CGFloat)pageWidth
                        sidePadding:(CGFloat)pad
                           animated:(BOOL)animated
                        initialPage:(NSInteger)initialPage {
    DKTile *groupTile = self.activeTile;
    NSScreen *screen = self.screen;
    if (!trackHost || !groupTile || !screen) return;

    for (NSView *sub in [trackHost.subviews copy]) {
        [sub removeFromSuperview];
    }
    self.gridCells = [NSMutableArray array];
    self.gridSidePadding = pad;
    self.reorderingCell = nil;

    NSArray<DKTileRecord *> *allItems = groupTile.groupItems ?: @[];
    const NSUInteger cols = 3;
    const CGFloat iconSz = 74.0;
    const CGFloat gap = 6.0;
    const CGFloat gridH = trackHost.bounds.size.height;
    CGFloat scale = screen.backingScaleFactor ?: 2.0;
    BOOL reduceMotion = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
    __weak typeof(self) weakSelf = self;

    if (allItems.count == 0) {
        NSTextField *empty = [NSTextField labelWithString:NSLocalizedString(@"Empty Group", nil)];
        empty.font = [NSFont systemFontOfSize:13.0 weight:NSFontWeightMedium];
        empty.textColor = [NSColor colorWithWhite:1.0 alpha:0.85];
        empty.alignment = NSTextAlignmentCenter;
        empty.frame = NSMakeRect(4.0, (gridH - 20.0) * 0.5, pageWidth - 8.0, 20.0);
        [trackHost addSubview:empty];
        return;
    }

    for (NSInteger pg = 0; pg < self.totalPages; ++pg) {
        NSUInteger startIdx = (NSUInteger)pg * DK_APP_GROUP_PAGE_SIZE;
        NSUInteger sliceLen = (startIdx < allItems.count) ? MIN((NSUInteger)DK_APP_GROUP_PAGE_SIZE, allItems.count - startIdx) : 0;
        CGFloat pageOriginX = (CGFloat)pg * pageWidth + pad;

        for (NSUInteger i = 0; i < sliceLen; ++i) {
            NSUInteger col = i % cols;
            NSUInteger row = i / cols;
            CGFloat cx = pageOriginX + col * (iconSz + gap);
            CGFloat cy = gridH - (row + 1) * iconSz - row * gap;

            DKGroupIconCellView *cell = [[DKGroupIconCellView alloc] initWithFrame:NSMakeRect(cx, cy, iconSz, iconSz)
                                                                            record:allItems[startIdx + i]
                                                                       globalIndex:startIdx + i
                                                                             scale:scale];
            if (self.badgeProvider) {
                [cell setBadgeText:self.badgeProvider(allItems[startIdx + i]) scale:scale];
            }
            cell.onActivate = ^(DKTileRecord *rec) {
                __strong typeof(weakSelf) s = weakSelf;
                if (!s || s.isScrollAnimatingOrDragging || s.reorderingCell != nil) return;
                [s dismissAnimated:YES];
                if (s.onLaunchAppRecord) s.onLaunchAppRecord(rec);
            };
            cell.onDropFiles = ^(DKTileRecord *rec, NSArray<NSURL *> *urls) {
                __strong typeof(weakSelf) s = weakSelf;
                if (!s || urls.count == 0) return;
                if (s.onDropFilesOntoApp) s.onDropFilesOntoApp(rec, urls);
            };
            cell.onReorderBegan = ^(DKGroupIconCellView *c) {
                __strong typeof(weakSelf) s = weakSelf;
                if (!s || !s.glassRootView || !c.window) return;
                s.reorderingCell = c;
                s.reorderFromIndex = c.globalIndex;
                s.reorderTargetIndex = c.globalIndex;
                s.isScrollAnimatingOrDragging = YES;
                [s clearTooltip];
                [s cancelEdgeFlipTimerAndGlows];

                // Reparent the dragged icon above the scrolling track so edge-dwell page flips
                // glide smoothly underneath the floating icon exactly like iOS folders!
                CGFloat tx = [s presentationTrackOffsetX];
                NSRect baseInRoot = [s.glassRootView convertRect:c.frame fromView:c.superview];
                NSRect frameInRoot = NSOffsetRect(baseInRoot, tx, 0.0);
                NSPoint downInWin = [c.window convertPointFromScreen:c.mouseDownScreenPt];
                NSPoint downInRoot = [s.glassRootView convertPoint:downInWin fromView:nil];
                c.reorderGrabOffset = NSMakePoint(downInRoot.x - frameInRoot.origin.x,
                                                  downInRoot.y - frameInRoot.origin.y);
                [s.glassRootView addSubview:c positioned:NSWindowAbove relativeTo:nil];
                c.frame = frameInRoot;
            };
            cell.onReorderMoved = ^BOOL(DKGroupIconCellView *c, NSPoint screenPt) {
                __strong typeof(weakSelf) s = weakSelf;
                if (!s || s.reorderingCell != c || !c.window || !s.glassRootView) return NO;

                NSPoint inWin = [c.window convertPointFromScreen:screenPt];
                NSPoint inRoot = [s.glassRootView convertPoint:inWin fromView:nil];
                NSRect nf = c.frame;
                nf.origin.x = inRoot.x - c.reorderGrabOffset.x;
                nf.origin.y = inRoot.y - c.reorderGrabOffset.y;
                c.frame = nf;

                CGFloat pW = s.glassRootView.bounds.size.width;
                CGFloat pH = s.glassRootView.bounds.size.height;
                BOOL canFlipLeft = (s.currentPage > 0);
                BOOL canFlipRight = (s.currentPage + 1 < s.totalPages);

                // Dragging clearly outside the squircle smoothly hands off to live Dock drag-out
                // (while keeping generous left/right pockets when adjacent pages exist to flip to).
                BOOL farVert = (inRoot.y < -32.0 || inRoot.y > pH + 32.0);
                BOOL farLeft = (inRoot.x < (canFlipLeft ? -44.0 : -24.0));
                BOOL farRight = (inRoot.x > (canFlipRight ? (pW + 44.0) : (pW + 24.0)));
                if (farVert || farLeft || farRight) {
                    [s cancelEdgeFlipTimerAndGlows];
                    DKTile *gt = s.activeTile;
                    NSUInteger fromIdx = s.reorderFromIndex;
                    DKTileRecord *rec = c.record;
                    s.reorderingCell = nil;
                    s.isScrollAnimatingOrDragging = NO;
                    if (gt && rec && s.onBeginDragOutAppAtIndex) {
                        return s.onBeginDragOutAppAtIndex(gt, fromIdx, rec, screenPt);
                    }
                    if (gt && s.onRemoveAppAtIndex) {
                        s.onRemoveAppAtIndex(gt, fromIdx, YES);
                        return YES;
                    }
                    return NO;
                }

                // iOS-style inner left/right edge dwell flips pages while holding the dragged icon
                BOOL inVertBand = (inRoot.y >= -18.0 && inRoot.y <= pH + 18.0);
                BOOL inLeftEdge = inVertBand && canFlipLeft && (inRoot.x <= 26.0);
                BOOL inRightEdge = inVertBand && canFlipRight && (inRoot.x >= pW - 26.0);
                if (inLeftEdge) {
                    [s scheduleEdgeFlipInDirection:-1 delay:0.36];
                } else if (inRightEdge) {
                    [s scheduleEdgeFlipInDirection:1 delay:0.36];
                } else {
                    [s cancelEdgeFlipTimerAndGlows];
                }

                [s reflowCellsForCrossPageDragCell:c];
                return NO;
            };
            cell.onReorderEnded = ^(DKGroupIconCellView *c, BOOL cancelled) {
                __strong typeof(weakSelf) s = weakSelf;
                if (!s) return;
                [s cancelEdgeFlipTimerAndGlows];
                NSUInteger fromIdx = s.reorderFromIndex;
                NSUInteger toIdx = s.reorderTargetIndex;
                s.reorderingCell = nil;
                s.isScrollAnimatingOrDragging = NO;
                DKTile *gt = s.activeTile;
                if (!cancelled && gt && fromIdx != toIdx && toIdx < gt.groupItems.count) {
                    if (s.onMoveAppInGroup) {
                        s.onMoveAppInGroup(gt, fromIdx, toIdx);
                    }
                    if (s.gridHostView) {
                        [s populateAllPagesInTrackHost:s.gridHostView
                                             pageWidth:s.gridPageWidth
                                           sidePadding:s.gridSidePadding
                                              animated:NO
                                           initialPage:s.currentPage];
                        [s snapGlassTrackToPage:s.currentPage velocityX:0.0 animated:NO];
                    }
                } else {
                    // Return reparented cell cleanly back onto the track before springing home
                    if (c && s.gridHostView && c.superview != s.gridHostView) {
                        CGFloat tx = [s presentationTrackOffsetX];
                        NSRect backInTrack = [s.gridHostView convertRect:NSOffsetRect(c.frame, -tx, 0.0) fromView:c.superview];
                        [s.gridHostView addSubview:c positioned:NSWindowAbove relativeTo:nil];
                        c.frame = backInTrack;
                    }
                    [NSAnimationContext runAnimationGroup:^(NSAnimationContext * _Nonnull ctx) {
                        ctx.duration = 0.16;
                        ctx.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
                        for (DKGroupIconCellView *other in s.gridCells) {
                            other.animator.frame = other.restFrame;
                        }
                    } completionHandler:nil];
                }
            };
            cell.onRemove = ^(NSUInteger idx, BOOL pinBack) {
                __strong typeof(weakSelf) s = weakSelf;
                DKTile *gt = s.activeTile;
                if (!s || !gt) return;
                if (s.onRemoveAppAtIndex) s.onRemoveAppAtIndex(gt, idx, pinBack);
                if (gt.groupItems.count == 0) {
                    [s dismissAnimated:YES];
                } else {
                    NSInteger oldTotal = s.totalPages;
                    s.totalPages = MAX((NSInteger)1, (NSInteger)((gt.groupItems.count + DK_APP_GROUP_PAGE_SIZE - 1) / DK_APP_GROUP_PAGE_SIZE));
                    if (s.currentPage >= s.totalPages) s.currentPage = s.totalPages - 1;
                    if (oldTotal == s.totalPages && s.gridHostView) {
                        [s populateAllPagesInTrackHost:s.gridHostView
                                             pageWidth:s.gridPageWidth
                                           sidePadding:pad
                                              animated:NO
                                           initialPage:s.currentPage];
                        [s snapGlassTrackToPage:s.currentPage velocityX:0.0 animated:NO];
                        [s rebuildPageDotsInHost:s.pageDotsHostView activePage:s.currentPage];
                    } else {
                        [s.panel orderOut:nil];
                        s.panel = nil;
                        s.glassRootView = nil;
                        s.gridHostView = nil;
                        s.pageDotsHostView = nil;
                        [s showGlassGridPage:s.currentPage slideDirection:0 animated:NO];
                    }
                }
            };
            cell.onHoverChanged = ^(DKGroupIconCellView *c, BOOL hovered) {
                __strong typeof(weakSelf) s = weakSelf;
                if (!s || !s.onHoverTooltip) return;
                if (hovered && !s.isScrollAnimatingOrDragging && c.window) {
                    NSRect inWin = [c convertRect:c.bounds toView:nil];
                    NSRect inScr = [c.window convertRectToScreen:inWin];
                    s.onHoverTooltip(DKGroupDisplayTitleForRecord(c.record), inScr, s.screen);
                } else {
                    s.onHoverTooltip(nil, NSZeroRect, nil);
                }
            };
            [trackHost addSubview:cell];
            [self.gridCells addObject:cell];

            if (animated && pg == initialPage && !reduceMotion) {
                CFTimeInterval delay = 0.012 * (double)i;
                CASpringAnimation *pop = [CASpringAnimation animationWithKeyPath:@"transform.scale"];
                pop.fromValue = @0.80;
                pop.toValue = @1.0;
                pop.stiffness = 380.0;
                pop.damping = 25.0;
                pop.beginTime = CACurrentMediaTime() + delay;
                pop.fillMode = kCAFillModeBackwards;
                pop.duration = pop.settlingDuration;
                [cell.iconLayer addAnimation:pop forKey:@"dkIconPop"];
            }
        }
    }
}

- (void)updatePageDotsActivePage:(NSInteger)page animated:(BOOL)animated {
    NSView *dotsHost = self.pageDotsHostView;
    if (!dotsHost || self.totalPages <= 1) return;
    [CATransaction begin];
    [CATransaction setAnimationDuration:animated ? 0.16 : 0.0];
    [CATransaction setAnimationTimingFunction:[CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut]];
    for (NSView *sub in dotsHost.subviews) {
        if (![sub isKindOfClass:[NSButton class]]) continue;
        CALayer *dot = sub.layer.sublayers.firstObject;
        if (!dot) continue;
        BOOL active = (sub.tag == page);
        dot.backgroundColor = [NSColor colorWithWhite:1.0 alpha:active ? 0.96 : 0.34].CGColor;
        dot.transform = active ? CATransform3DMakeScale(1.16, 1.16, 1.0) : CATransform3DIdentity;
    }
    [CATransaction commit];
}

- (void)rebuildPageDotsInHost:(nullable NSView *)dotsHost activePage:(NSInteger)page {
    if (!dotsHost) return;
    for (NSView *sub in [dotsHost.subviews copy]) {
        [sub removeFromSuperview];
    }
    if (self.totalPages <= 1) return;

    CGFloat dotSz = 6.0;
    CGFloat dotGap = 7.5;
    CGFloat dotsW = self.totalPages * dotSz + (self.totalPages - 1) * dotGap;
    CGFloat startX = round((dotsHost.bounds.size.width - dotsW) * 0.5);
    CGFloat dotY = round((dotsHost.bounds.size.height - dotSz) * 0.5);
    for (NSInteger pg = 0; pg < self.totalPages; ++pg) {
        NSButton *dotBtn = [[NSButton alloc] initWithFrame:NSMakeRect(startX + pg * (dotSz + dotGap) - 3.0, dotY - 3.0, dotSz + 6.0, dotSz + 6.0)];
        dotBtn.bordered = NO;
        dotBtn.title = @"";
        dotBtn.tag = pg;
        dotBtn.target = self;
        dotBtn.action = @selector(pageDotClicked:);
        dotBtn.wantsLayer = YES;
        CALayer *dot = [CALayer layer];
        dot.frame = CGRectMake(3.0, 3.0, dotSz, dotSz);
        dot.cornerRadius = dotSz * 0.5;
        BOOL active = (pg == page);
        dot.backgroundColor = [NSColor colorWithWhite:1.0 alpha:active ? 0.96 : 0.34].CGColor;
        dot.transform = active ? CATransform3DMakeScale(1.16, 1.16, 1.0) : CATransform3DIdentity;
        [dotBtn.layer addSublayer:dot];
        [dotsHost addSubview:dotBtn];
    }
}

- (void)showGlassGridPage:(NSInteger)page slideDirection:(NSInteger)slideDir animated:(BOOL)animated {
    DKTile *groupTile = self.activeTile;
    NSScreen *screen = self.screen;
    if (!groupTile || !screen) return;

    // ALWAYS preserve the full iOS 3x3 square Liquid Glass folder grid (even with 1 app on a page!)
    const NSUInteger cols = 3;
    const NSUInteger rows = 3;

    // macOS .icns bitmaps include ~10% outer transparent icon grid margin (824/1024),
    // so iconSz=74, gap=6, pad=14 yields an exact 20pt visual margin & 20pt visual gap matching Image 2!
    const CGFloat iconSz = 74.0;
    const CGFloat gap = 6.0;
    const CGFloat pad = 14.0;
    const CGFloat pagerH = (self.totalPages > 1) ? 18.0 : 0.0;

    CGFloat gridW = cols * iconSz + (cols - 1) * gap;
    CGFloat gridH = rows * iconSz + (rows - 1) * gap;
    CGFloat panelW = ceil(gridW + 2.0 * pad);
    CGFloat panelH = ceil(gridH + 2.0 * pad + pagerH);
    CGFloat outerRadius = MIN(38.0, MIN(panelW, panelH) * 0.24);

    NSRect vf = screen.visibleFrame;
    CGFloat x = 0.0, y = 0.0;
    if (self.orientation == DKOrientationBottom) {
        x = round(NSMidX(self.anchorRect) - panelW * 0.5);
        y = round(NSMaxY(self.anchorRect) + 18.0);
    } else if (self.orientation == DKOrientationLeft) {
        x = round(NSMaxX(self.anchorRect) + 18.0);
        y = round(NSMidY(self.anchorRect) - panelH * 0.5);
    } else {
        x = round(NSMinX(self.anchorRect) - 18.0 - panelW);
        y = round(NSMidY(self.anchorRect) - panelH * 0.5);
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
    p.level = kCGDockWindowLevel + 4;
    p.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces |
                           NSWindowCollectionBehaviorTransient |
                           NSWindowCollectionBehaviorFullScreenAuxiliary;

    BOOL dark = [self isDarkAppearance];
    p.appearance = [NSAppearance appearanceNamed:dark ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua];

    DKGroupGlassRootView *root = [[DKGroupGlassRootView alloc] initWithFrame:NSMakeRect(0, 0, panelW, panelH)];
    root.wantsLayer = YES;
    root.layer.masksToBounds = NO;
    root.totalPages = self.totalPages;
    root.currentPage = page;
    root.pageWidth = panelW;
    __weak typeof(self) weakSelf = self;
    root.onScrollGestureBegan = ^CGFloat{
        __strong typeof(weakSelf) s = weakSelf;
        if (!s) return 0.0;
        s.isScrollAnimatingOrDragging = YES;
        [s clearTooltip];
        CGFloat liveX = [s presentationTrackOffsetX];
        [s applyTrackOffsetXImmediate:liveX];
        return liveX;
    };
    root.onScrollDragChanged = ^(CGFloat tx) {
        __strong typeof(weakSelf) s = weakSelf;
        if (!s) return;
        [s applyTrackOffsetXImmediate:tx];
    };
    root.onScrollGestureEnded = ^(NSInteger targetPage, CGFloat velocityX) {
        __strong typeof(weakSelf) s = weakSelf;
        if (!s) return;
        s.currentPage = targetPage;
        if (s.glassRootView) s.glassRootView.currentPage = targetPage;
        [s updatePageDotsActivePage:targetPage animated:YES];
        [s snapGlassTrackToPage:targetPage velocityX:velocityX animated:YES];
    };
    root.onStepPage = ^(NSInteger delta) {
        __strong typeof(weakSelf) s = weakSelf;
        if (s) [s goToPage:s.currentPage + delta animated:YES];
    };
    p.contentView = root;
    self.glassRootView = root;

    // 1:1 Image 2 Thick-Bevel Prismatic Liquid Glass Squircle (shared DKGlassStyleLiquidSquircle!)
    DKGlassFloorView *glassView = [[DKGlassFloorView alloc] initWithFrame:root.bounds];
    glassView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    glassView.glassStyle = DKGlassStyleLiquidSquircle;
    glassView.darkAppearance = dark;
    glassView.cornerRadius = outerRadius;
    [root addSubview:glassView];

    // Pure transparent icon host: ZERO flat 1px CAD border — let NSGlassEffectView's native
    // CASDFKeyFillHighlightEffect + glassBackground refraction render the organic 3D glass bezel!
    NSView *contentOverlay = [[NSView alloc] initWithFrame:root.bounds];
    contentOverlay.wantsLayer = YES;
    contentOverlay.layer.cornerRadius = outerRadius;
    contentOverlay.layer.cornerCurve = kCACornerCurveContinuous;
    contentOverlay.layer.masksToBounds = YES;
    contentOverlay.layer.backgroundColor = NSColor.clearColor.CGColor;
    contentOverlay.layer.borderWidth = 0.0;
    [root addSubview:contentOverlay positioned:NSWindowAbove relativeTo:glassView];

    // Clipped full-width viewport spanning the vertical padding so top/bottom hover pops,
    // running dots, and soft shadows are never clipped while pages glide behind the curved bezel.
    CGFloat vpBottom = pagerH;
    CGFloat vpHeight = panelH - pagerH;
    NSView *gridViewport = [[NSView alloc] initWithFrame:NSMakeRect(0.0, vpBottom, panelW, vpHeight)];
    gridViewport.wantsLayer = YES;
    gridViewport.layer.masksToBounds = YES;
    [contentOverlay addSubview:gridViewport];

    CGFloat trackW = (CGFloat)MAX(1, self.totalPages) * panelW;
    NSView *gridTrack = [[NSView alloc] initWithFrame:NSMakeRect(0.0, pad, trackW, gridH)];
    gridTrack.wantsLayer = YES;
    gridTrack.layer.masksToBounds = NO;
    [gridViewport addSubview:gridTrack];
    self.gridHostView = gridTrack;
    self.gridPageWidth = panelW;
    self.gridOriginYInRoot = vpBottom + pad;
    self.gridContentHeight = gridH;
    self.currentTrackOffsetX = -(CGFloat)page * panelW;
    self.isScrollAnimatingOrDragging = NO;
    gridTrack.layer.transform = CATransform3DMakeTranslation(self.currentTrackOffsetX, 0.0, 0.0);

    // Subtle translucent edge-flip glow layers (pure white light gradient, hidden until dragging near page edge)
    CAGradientLayer *leftGlow = [CAGradientLayer layer];
    leftGlow.frame = CGRectMake(0.0, vpBottom, 26.0, vpHeight);
    leftGlow.startPoint = CGPointMake(0.0, 0.5);
    leftGlow.endPoint = CGPointMake(1.0, 0.5);
    leftGlow.colors = @[
        (__bridge id)[NSColor colorWithWhite:1.0 alpha:0.65].CGColor,
        (__bridge id)[NSColor colorWithWhite:1.0 alpha:0.0].CGColor,
    ];
    leftGlow.opacity = 0.0f;
    [contentOverlay.layer addSublayer:leftGlow];
    self.leftEdgeGlowLayer = leftGlow;

    CAGradientLayer *rightGlow = [CAGradientLayer layer];
    rightGlow.frame = CGRectMake(panelW - 26.0, vpBottom, 26.0, vpHeight);
    rightGlow.startPoint = CGPointMake(1.0, 0.5);
    rightGlow.endPoint = CGPointMake(0.0, 0.5);
    rightGlow.colors = @[
        (__bridge id)[NSColor colorWithWhite:1.0 alpha:0.65].CGColor,
        (__bridge id)[NSColor colorWithWhite:1.0 alpha:0.0].CGColor,
    ];
    rightGlow.opacity = 0.0f;
    [contentOverlay.layer addSublayer:rightGlow];
    self.rightEdgeGlowLayer = rightGlow;

    NSView *dotsHost = [[NSView alloc] initWithFrame:NSMakeRect(0.0, 4.0, panelW, pagerH + pad * 0.4)];
    dotsHost.wantsLayer = YES;
    [contentOverlay addSubview:dotsHost];
    self.pageDotsHostView = dotsHost;

    [self populateAllPagesInTrackHost:gridTrack
                            pageWidth:panelW
                          sidePadding:pad
                             animated:(animated && slideDir == 0)
                          initialPage:page];
    [self rebuildPageDotsInHost:dotsHost activePage:page];

    self.panel = p;
    self.expanded = YES;

    BOOL reduceMotion = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
    if (animated && !reduceMotion) {
        if (slideDir != 0) {
            [p orderFrontRegardless];
        } else {
            NSRect startFrame = targetFrame;
            if (self.orientation == DKOrientationBottom) startFrame.origin.y -= 14.0;
            else if (self.orientation == DKOrientationLeft) startFrame.origin.x -= 14.0;
            else startFrame.origin.x += 14.0;
            p.alphaValue = 0.0;
            [p setFrame:startFrame display:NO];
            [p orderFrontRegardless];

            [NSAnimationContext runAnimationGroup:^(NSAnimationContext *ctx) {
                ctx.duration = 0.22;
                ctx.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
                p.animator.alphaValue = 1.0;
                [p.animator setFrame:targetFrame display:YES];
            }];

            CASpringAnimation *bloom = [CASpringAnimation animationWithKeyPath:@"transform.scale"];
            bloom.fromValue = @0.88;
            bloom.toValue = @1.0;
            bloom.stiffness = 360.0;
            bloom.damping = 25.0;
            bloom.duration = bloom.settlingDuration;
            [root.layer addAnimation:bloom forKey:@"dkBloom"];
        }
    } else {
        [p orderFrontRegardless];
    }

    dispatch_async(dispatch_get_main_queue(), ^{
        [glassView refreshOptics];
    });

    [self installMonitors];
}

- (void)pageDotClicked:(NSButton *)sender {
    [self goToPage:sender.tag animated:YES];
}

#pragma mark - Style 2 Implementation: Razor-Sharp Curved Radial Arc + Native Cove Hover Tooltip

- (void)showRadialArcPage:(NSInteger)page animated:(BOOL)animated {
    DKTile *groupTile = self.activeTile;
    NSScreen *screen = self.screen;
    if (!groupTile || !screen) return;

    NSArray<DKTileRecord *> *allItems = groupTile.groupItems ?: @[];
    NSUInteger startIdx = (NSUInteger)MAX(0, page) * DK_APP_GROUP_PAGE_SIZE;
    NSUInteger sliceLen = (startIdx < allItems.count) ? MIN((NSUInteger)DK_APP_GROUP_PAGE_SIZE, allItems.count - startIdx) : 0;
    NSArray<DKTileRecord *> *pageItems = (sliceLen > 0) ? [allItems subarrayWithRange:NSMakeRange(startIdx, sliceLen)] : @[];

    NSUInteger n = pageItems.count;
    NSRect sf = screen.frame;
    CGFloat anchorCX = round(NSMidX(self.anchorRect));
    CGFloat anchorCY = round(NSMidY(self.anchorRect));

    CGFloat radius = (n <= 5) ? 176.0 : (176.0 + (CGFloat)(n - 5) * 11.0);
    CGFloat iconSz = 58.0;

    BOOL mirrorLeft = (anchorCX + radius + iconSz > NSMaxX(sf) - 10.0);
    double centerDeg = mirrorLeft ? (n <= 5 ? 107.0 : 100.0) : (n <= 5 ? 73.0 : 80.0);
    double stepDeg = (n <= 1) ? 0.0 : MIN(19.5, MAX(12.2, 98.0 / (double)MAX((NSUInteger)2, n - 1)));
    double halfSpanDeg = 0.5 * stepDeg * (double)(n > 0 ? n - 1 : 0);

    CGFloat leftExtent   = radius + iconSz + 52.0;
    CGFloat rightExtent  = radius + iconSz + 52.0;
    CGFloat bottomExtent = 44.0;
    CGFloat topExtent    = radius + iconSz + 56.0;

    CGFloat panelX = round(anchorCX - leftExtent);
    CGFloat panelY = round(anchorCY - bottomExtent);
    CGFloat panelW = ceil(leftExtent + rightExtent);
    CGFloat panelH = ceil(bottomExtent + topExtent);

    if (panelX < sf.origin.x) {
        panelW -= (sf.origin.x - panelX);
        panelX = sf.origin.x;
    }
    if (panelX + panelW > NSMaxX(sf)) panelW = NSMaxX(sf) - panelX;
    if (panelY < sf.origin.y) {
        panelH -= (sf.origin.y - panelY);
        panelY = sf.origin.y;
    }
    if (panelY + panelH > NSMaxY(sf)) panelH = NSMaxY(sf) - panelY;

    CGPoint anchorPt = CGPointMake(round(anchorCX - panelX), round(anchorCY - panelY));

    NSPanel *p = [[NSPanel alloc] initWithContentRect:NSMakeRect(panelX, panelY, panelW, panelH)
                                            styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
                                              backing:NSBackingStoreBuffered
                                                defer:NO];
    p.opaque = NO;
    p.backgroundColor = NSColor.clearColor;
    p.hasShadow = NO;
    p.ignoresMouseEvents = YES;
    p.level = kCGDockWindowLevel + 4;
    p.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces |
                           NSWindowCollectionBehaviorTransient |
                           NSWindowCollectionBehaviorFullScreenAuxiliary;

    DKGroupRadialCanvasView *canvas = [[DKGroupRadialCanvasView alloc] initWithFrame:NSMakeRect(0, 0, panelW, panelH)];
    canvas.anchorPt = anchorPt;
    canvas.currentPage = page;
    canvas.totalPages = self.totalPages;
    __weak typeof(self) weakSelf = self;
    canvas.onActivate = ^(DKTileRecord *rec) {
        __strong typeof(weakSelf) s = weakSelf;
        if (!s) return;
        [s dismissAnimated:YES];
        if (s.onLaunchAppRecord) s.onLaunchAppRecord(rec);
    };
    canvas.onStepPage = ^(NSInteger delta) {
        __strong typeof(weakSelf) s = weakSelf;
        if (s) [s goToPage:s.currentPage + delta animated:YES];
    };
    canvas.onClickEmpty = ^{
        [weakSelf dismissAnimated:YES];
    };
    canvas.onRemove = ^(NSUInteger idx, BOOL pinBack) {
        __strong typeof(weakSelf) s = weakSelf;
        DKTile *gt = s.activeTile;
        if (!s || !gt) return;
        if (s.onRemoveAppAtIndex) s.onRemoveAppAtIndex(gt, idx, pinBack);
        if (gt.groupItems.count == 0) {
            [s dismissAnimated:YES];
        } else {
            s.totalPages = MAX((NSInteger)1, (NSInteger)((gt.groupItems.count + DK_APP_GROUP_PAGE_SIZE - 1) / DK_APP_GROUP_PAGE_SIZE));
            if (s.currentPage >= s.totalPages) s.currentPage = s.totalPages - 1;
            [s.panel orderOut:nil];
            s.panel = nil;
            s.radialCanvas = nil;
            [s showRadialArcPage:s.currentPage animated:NO];
        }
    };
    canvas.onHoverSpoke = ^(DKRadialSpokeItem * _Nullable spoke) {
        __strong typeof(weakSelf) s = weakSelf;
        if (!s || !s.onHoverTooltip) return;
        if (spoke && s.panel) {
            CGPoint c = spoke.hoverCenter;
            NSRect localRect = NSMakeRect(c.x - iconSz * 0.5, c.y - iconSz * 0.5, iconSz, iconSz);
            NSRect scrRect = [s.panel convertRectToScreen:localRect];
            s.onHoverTooltip(DKGroupDisplayTitleForRecord(spoke.record), scrRect, s.screen);
        } else {
            s.onHoverTooltip(nil, NSZeroRect, nil);
        }
    };
    p.contentView = canvas;
    self.radialCanvas = canvas;

    CGFloat scale = screen.backingScaleFactor ?: 2.0;
    BOOL reduceMotion = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;

    [CATransaction begin];
    [CATransaction setDisableActions:YES];

    // 1. Build luminous radial fan beams + 256px supersampled Retina rotated app icons!
    double halfBeamAngleRad = (MAX(12.0, stepDeg) * 0.44) * M_PI / 180.0;
    for (NSUInteger i = 0; i < n; ++i) {
        double deg = centerDeg + halfSpanDeg - (double)i * stepDeg;
        double rad = deg * M_PI / 180.0;
        CGPoint settled = CGPointMake(round(anchorPt.x + radius * cos(rad)),
                                      round(anchorPt.y + radius * sin(rad)));
        CGPoint hoverPt = CGPointMake(round(anchorPt.x + (radius + 11.0) * cos(rad)),
                                      round(anchorPt.y + (radius + 11.0) * sin(rad)));
        double rotRad = rad - M_PI_2;

        CGFloat innerR = 30.0;
        CGFloat outerR = radius - 6.0;
        CGMutablePathRef wedge = CGPathCreateMutable();
        CGPathMoveToPoint(wedge, NULL, anchorPt.x + innerR * cos(rad - halfBeamAngleRad * 0.42),
                                       anchorPt.y + innerR * sin(rad - halfBeamAngleRad * 0.42));
        CGPathAddLineToPoint(wedge, NULL, anchorPt.x + outerR * cos(rad - halfBeamAngleRad),
                                          anchorPt.y + outerR * sin(rad - halfBeamAngleRad));
        CGPathAddArc(wedge, NULL, anchorPt.x, anchorPt.y, outerR, rad - halfBeamAngleRad, rad + halfBeamAngleRad, false);
        CGPathAddLineToPoint(wedge, NULL, anchorPt.x + innerR * cos(rad + halfBeamAngleRad * 0.42),
                                          anchorPt.y + innerR * sin(rad + halfBeamAngleRad * 0.42));
        CGPathCloseSubpath(wedge);

        CAShapeLayer *beamMask = [CAShapeLayer layer];
        beamMask.path = wedge;
        CGPathRelease(wedge);

        CAGradientLayer *beamGrad = [CAGradientLayer layer];
        beamGrad.frame = canvas.bounds;
        beamGrad.mask = beamMask;
        beamGrad.colors = @[
            (__bridge id)[NSColor colorWithSRGBRed:0.90 green:0.95 blue:1.0 alpha:0.26].CGColor,
            (__bridge id)[NSColor colorWithSRGBRed:0.78 green:0.88 blue:1.0 alpha:0.05].CGColor,
        ];
        beamGrad.startPoint = CGPointMake(settled.x / MAX(1.0, panelW), settled.y / MAX(1.0, panelH));
        beamGrad.endPoint   = CGPointMake(anchorPt.x / MAX(1.0, panelW), anchorPt.y / MAX(1.0, panelH));
        beamGrad.zPosition = 1.0;
        [canvas.layer addSublayer:beamGrad];

        // 4x supersampled 256x256px CGImage backing + trilinear filtering + edge antialiasing -> ultra-sharp!
        CALayer *icLayer = [CALayer layer];
        icLayer.bounds = CGRectMake(0.0, 0.0, iconSz, iconSz);
        icLayer.position = settled;
        icLayer.contentsGravity = kCAGravityResizeAspect;
        icLayer.contentsScale = scale;
        icLayer.minificationFilter = kCAFilterTrilinear;
        icLayer.magnificationFilter = kCAFilterLinear;
        icLayer.allowsEdgeAntialiasing = YES;
        icLayer.shouldRasterize = NO;
        CGImageRef cgIcon = DKGroupResolveHighResCGImage(pageItems[i], 256.0);
        if (cgIcon) {
            icLayer.contents = (__bridge id)cgIcon;
            CGImageRelease(cgIcon);
        }
        icLayer.transform = CATransform3DMakeRotation(rotRad, 0.0, 0.0, 1.0);
        icLayer.shadowColor = NSColor.blackColor.CGColor;
        icLayer.shadowOpacity = 0.30f;
        icLayer.shadowRadius = 8.0;
        if (self.badgeProvider) {
            NSString *bText = self.badgeProvider(pageItems[i]);
            if (bText.length > 0) {
                DKStatusLabelLayer *bl = [[DKStatusLabelLayer alloc] init];
                bl.text = bText;
                [bl layoutForTileSize:iconSz scale:scale];
                CGSize bs = bl.bounds.size;
                bl.position = CGPointMake(iconSz - bs.width * 0.34, iconSz - bs.height * 0.34);
                [icLayer addSublayer:bl];
            }
        }
        icLayer.shadowOffset = CGSizeMake(0.0, -4.0);
        icLayer.zPosition = 4.0;

        CALayer *runDot = nil;
        if (DKGroupIsAppRunning(pageItems[i])) {
            runDot = [CALayer layer];
            runDot.frame = CGRectMake((iconSz - 5.0) * 0.5, -8.0, 5.0, 5.0);
            runDot.cornerRadius = 2.5;
            runDot.backgroundColor = [NSColor colorWithWhite:1.0 alpha:0.94].CGColor;
            [icLayer addSublayer:runDot];
        }
        [canvas.layer addSublayer:icLayer];

        DKRadialSpokeItem *sp = [[DKRadialSpokeItem alloc] init];
        sp.record = pageItems[i];
        sp.globalIndex = startIdx + i;
        sp.angleRad = rad;
        sp.radius = radius;
        sp.settledCenter = settled;
        sp.hoverCenter = hoverPt;
        sp.iconRotationRad = rotRad;
        sp.iconLayer = icLayer;
        sp.runningDotLayer = runDot;
        sp.beamGradientLayer = beamGrad;
        sp.beamMaskLayer = beamMask;
        [canvas.spokes addObject:sp];
    }

    // 2. Clean translucent crystal-glass page switcher ONLY when > 9 apps (> 1 page)
    //    (NO custom dark "App Group" title pill — Cove's own Liquid Glass hover tooltip handles titles!)
    if (self.totalPages > 1) {
        CGFloat pgW = 74.0;
        CGFloat pgH = 22.0;
        CGFloat pgX = round(anchorPt.x - pgW * 0.5);
        CGFloat pgY = round(anchorPt.y + 44.0);
        CALayer *pgBg = [CALayer layer];
        pgBg.frame = CGRectMake(pgX, pgY, pgW, pgH);
        pgBg.cornerRadius = 11.0;
        pgBg.backgroundColor = [NSColor colorWithWhite:1.0 alpha:0.18].CGColor;
        pgBg.borderWidth = 0.75;
        pgBg.borderColor = [NSColor colorWithWhite:1.0 alpha:0.36].CGColor;
        pgBg.zPosition = 20.0;

        NSFont *pgFont = [NSFont systemFontOfSize:11.0 weight:NSFontWeightSemibold];
        CATextLayer *pgTxt = [CATextLayer layer];
        pgTxt.contentsScale = scale;
        pgTxt.font = (__bridge CFTypeRef)pgFont;
        pgTxt.fontSize = 11.0;
        pgTxt.alignmentMode = kCAAlignmentCenter;
        pgTxt.foregroundColor = [NSColor colorWithWhite:1.0 alpha:0.96].CGColor;
        pgTxt.string = [NSString stringWithFormat:@"‹  %ld / %ld  ›", (long)(page + 1), (long)self.totalPages];
        pgTxt.frame = CGRectMake(4.0, 3.0, pgW - 8.0, 15.0);
        [pgBg addSublayer:pgTxt];
        [canvas.layer addSublayer:pgBg];
        canvas.pagerContainerLayer = pgBg;
        canvas.prevPageRect = NSMakeRect(pgX, pgY, pgW * 0.5, pgH);
        canvas.nextPageRect = NSMakeRect(pgX + pgW * 0.5, pgY, pgW * 0.5, pgH);
    }

    [CATransaction commit];

    self.panel = p;
    self.expanded = YES;
    [p orderFrontRegardless];

    // 3. Silky mechanical fan-unfold CASpringAnimation along each spoke's radial vector!
    if (animated && !reduceMotion) {
        CFTimeInterval baseTime = CACurrentMediaTime();
        for (NSUInteger i = 0; i < canvas.spokes.count; ++i) {
            DKRadialSpokeItem *sp = canvas.spokes[i];
            CFTimeInterval delay = 0.018 * (double)i;

            CASpringAnimation *pos = [CASpringAnimation animationWithKeyPath:@"position"];
            pos.fromValue = [NSValue valueWithPoint:NSPointFromCGPoint(anchorPt)];
            pos.toValue = [NSValue valueWithPoint:NSPointFromCGPoint(sp.settledCenter)];
            pos.stiffness = 320.0;
            pos.damping = 23.0;
            pos.beginTime = baseTime + delay;
            pos.fillMode = kCAFillModeBackwards;
            pos.duration = pos.settlingDuration;

            CASpringAnimation *xf = [CASpringAnimation animationWithKeyPath:@"transform"];
            xf.fromValue = [NSValue valueWithCATransform3D:CATransform3DMakeScale(0.28, 0.28, 1.0)];
            xf.toValue = [NSValue valueWithCATransform3D:CATransform3DMakeRotation(sp.iconRotationRad, 0.0, 0.0, 1.0)];
            xf.stiffness = 320.0;
            xf.damping = 24.0;
            xf.beginTime = baseTime + delay;
            xf.fillMode = kCAFillModeBackwards;
            xf.duration = xf.settlingDuration;

            CABasicAnimation *op = [CABasicAnimation animationWithKeyPath:@"opacity"];
            op.fromValue = @0.0;
            op.toValue = @1.0;
            op.duration = 0.14;
            op.beginTime = baseTime + delay;
            op.fillMode = kCAFillModeBackwards;

            CABasicAnimation *beamOp = [CABasicAnimation animationWithKeyPath:@"opacity"];
            beamOp.fromValue = @0.0;
            beamOp.toValue = @1.0;
            beamOp.duration = 0.22;
            beamOp.beginTime = baseTime + delay + 0.02;
            beamOp.fillMode = kCAFillModeBackwards;

            [sp.iconLayer addAnimation:pos forKey:@"dkFanPos"];
            [sp.iconLayer addAnimation:xf forKey:@"dkFanXf"];
            [sp.iconLayer addAnimation:op forKey:@"dkFanOp"];
            [sp.beamGradientLayer addAnimation:beamOp forKey:@"dkBeamOp"];
        }
    }

    [self installMonitors];
    [self updateRadialMousePassthroughAtScreenPoint:NSEvent.mouseLocation];
}

@end
