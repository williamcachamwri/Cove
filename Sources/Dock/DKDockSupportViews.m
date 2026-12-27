#import "DKDockBarController+Private.h"

#pragma mark - Poof Cloud Removal Window

void DKShowPoofAtScreenPoint(NSPoint screenPt) {
    if (NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) {
        return;
    }
    CGFloat sz = 88.0;
    NSPanel *poof = [[NSPanel alloc] initWithContentRect:NSMakeRect(screenPt.x - sz * 0.5, screenPt.y - sz * 0.5, sz, sz)
                                               styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
                                                 backing:NSBackingStoreBuffered
                                                   defer:NO];
    poof.opaque = NO;
    poof.backgroundColor = NSColor.clearColor;
    poof.ignoresMouseEvents = YES;
    poof.level = kCGDockWindowLevel + 5;

    NSView *v = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, sz, sz)];
    v.wantsLayer = YES;
    poof.contentView = v;

    // 7 puff lobes expanding radially & fading out over 360ms
    for (int i = 0; i < 7; ++i) {
        double ang = (double)i * (2.0 * M_PI / 7.0);
        CALayer *puff = [CALayer layer];
        CGFloat d = (i == 0) ? 30.0 : 22.0;
        puff.bounds = CGRectMake(0, 0, d, d);
        puff.cornerRadius = d * 0.5;
        puff.backgroundColor = [NSColor colorWithWhite:0.94 alpha:0.82].CGColor;
        puff.position = CGPointMake(sz * 0.5, sz * 0.5);
        [v.layer addSublayer:puff];

        CGFloat dist = (i == 0) ? 0.0 : 24.0;
        CGPoint dst = CGPointMake(sz * 0.5 + cos(ang) * dist, sz * 0.5 + sin(ang) * dist);

        CABasicAnimation *pos = [CABasicAnimation animationWithKeyPath:@"position"];
        pos.fromValue = [NSValue valueWithPoint:puff.position];
        pos.toValue = [NSValue valueWithPoint:dst];
        pos.duration = 0.34;
        pos.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];

        CABasicAnimation *sc = [CABasicAnimation animationWithKeyPath:@"transform.scale"];
        sc.fromValue = @0.45;
        sc.toValue = @1.55;
        sc.duration = 0.34;

        CABasicAnimation *op = [CABasicAnimation animationWithKeyPath:@"opacity"];
        op.fromValue = @0.85;
        op.toValue = @0.0;
        op.duration = 0.34;

        CAAnimationGroup *grp = [CAAnimationGroup animation];
        grp.animations = @[pos, sc, op];
        grp.duration = 0.34;
        grp.fillMode = kCAFillModeForwards;
        grp.removedOnCompletion = NO;
        [puff addAnimation:grp forKey:@"poof"];
    }

    [poof orderFrontRegardless];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(380 * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
        [poof orderOut:nil];
    });
}


#pragma mark - Dock rim reflection

// Two tapered glints on the screen-facing rim. The wider, dimmer reflection
// trails the focal point. Pressing parts the pair, releasing joins it again.
// The paths are built once. Only transforms and opacity change during a sweep.
@implementation DKDockReflectionLayer {
    CAShapeLayer *_crest;
    CAShapeLayer *_wake;
    DKSpringState _center;
    DKSpringState _reveal;
    DKSpringState _split;
    DKOrientation _edge;
}

static CAShapeLayer *DKRimGlint(void) {
    CAShapeLayer *layer = [CAShapeLayer layer];
    layer.fillColor = NSColor.whiteColor.CGColor;
    layer.bounds = CGRectMake(0, 0, 80, 4);
    CGMutablePathRef path = CGPathCreateMutable();
    CGPathMoveToPoint(path, NULL, 0, 1);
    CGPathAddCurveToPoint(path, NULL, 30, 1, 27, 3, 40, 3);
    CGPathAddCurveToPoint(path, NULL, 53, 3, 50, 1, 80, 1);
    CGPathAddCurveToPoint(path, NULL, 50, 0.8, 30, 0.8, 0, 1);
    CGPathCloseSubpath(path);
    layer.path = path;
    CGPathRelease(path);
    return layer;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        self.hidden = YES;
        self.zPosition = -2;
        _wake = DKRimGlint();
        _crest = DKRimGlint();
        [self addSublayer:_wake];
        [self addSublayer:_crest];
    }
    return self;
}

- (BOOL)advanceInFloor:(CGRect)floor
          cornerRadius:(CGFloat)radius
            anchorRect:(CGRect)anchor
           orientation:(DKOrientation)orientation
               pressed:(BOOL)pressed
                  dark:(BOOL)dark
                 scale:(CGFloat)scale
                 delta:(double)dt {
    BOOL horizontal = orientation == DKOrientationBottom;
    BOOL show = !CGRectIsEmpty(anchor);
    CGFloat start = (horizontal ? CGRectGetMinX(floor) : CGRectGetMinY(floor)) + radius;
    CGFloat end = (horizontal ? CGRectGetMaxX(floor) : CGRectGetMaxY(floor)) - radius;
    if (end - start < 8 || (!show && (self.hidden || _edge != orientation))) {
        self.hidden = YES;
        return NO;
    }
    CGFloat target = show ? (horizontal ? CGRectGetMidX(anchor) : CGRectGetMidY(anchor)) : _center.pos;
    target = MIN(end, MAX(start, target));
    if (self.hidden || _edge != orientation) {
        _edge = orientation;
        _center = (DKSpringState){target, 0};
        _reveal = _split = (DKSpringState){0, 0};
        self.hidden = NO;
    }
    BOOL settled = DKSpringStepSubstepped(&_center, target, 1450, 72, dt, false);
    if (fabs(_center.pos - target) < 0.08 && fabs(_center.vel) < 3) {
        _center = (DKSpringState){target, 0};
        settled = YES;
    }
    if (!DKSpringStepSubstepped(&_reveal, show ? 1 : 0, 780, 43, dt, true)) settled = NO;
    if (!DKSpringStepSubstepped(&_split, pressed && show ? 1 : 0, 960, 41, dt, true)) settled = NO;
    if (!show && _reveal.pos == 0) {
        self.hidden = YES;
        return NO;
    }

    CGFloat center = MIN(end, MAX(start, _center.pos));
    CGFloat span = horizontal ? CGRectGetHeight(floor) : CGRectGetWidth(floor);
    CGFloat width = MIN(82, span * 0.93) * (0.52 + 0.48 * _reveal.pos);
    CGFloat lag = MAX(-width * 0.32, MIN(width * 0.32, _center.vel * 0.009));
    CGFloat split = width * 0.23 * _split.pos;
    CGFloat rim = horizontal ? CGRectGetMinY(floor) :
        (orientation == DKOrientationLeft ? CGRectGetMinX(floor) : CGRectGetMaxX(floor));
    self.position = horizontal ? CGPointMake(center, rim) : CGPointMake(rim, center);
    self.opacity = (float)(_reveal.pos * (dark ? 0.87 : 0.74));
    self.affineTransform = horizontal ? CGAffineTransformIdentity :
        CGAffineTransformMake(0, 1, orientation == DKOrientationLeft ? 1 : -1, 0, 0, 0);
    _crest.contentsScale = _wake.contentsScale = scale;
    _wake.opacity = 0.32 + 0.46 * _split.pos;
    CGFloat core = MIN(end - start, width * (0.84 - 0.33 * _split.pos));
    CGFloat trail = MIN(end - start, width * (1.32 - 0.76 * _split.pos) + fabs(lag));
    CGFloat x1 = MIN(end - core * 0.5, MAX(start + core * 0.5, center + split));
    CGFloat x2 = MIN(end - trail * 0.5, MAX(start + trail * 0.5, center - split - lag));
    _crest.position = CGPointMake(x1 - center, 2.0);
    _wake.position = CGPointMake(x2 - center, 2.3);
    _crest.affineTransform = CGAffineTransformMakeScale(core / 80, 0.8);
    _wake.affineTransform = CGAffineTransformMakeScale(trail / 80, 1.05);
    return !settled;
}

@end

#pragma mark - Interactive Dock Host View

@implementation DKTilesOverlayView
- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        self.wantsLayer = YES;
        self.layer.masksToBounds = NO;
        self.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    }
    return self;
}
- (BOOL)isOpaque { return NO; }
- (nullable NSView *)hitTest:(NSPoint)point { (void)point; return nil; }
@end

@implementation DKDockHostView

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        self.wantsLayer = YES;
        self.layer.masksToBounds = NO;
        _tilesOverlayView = [[DKTilesOverlayView alloc] initWithFrame:self.bounds];
        // Dock themes grade app icons with Core Image filters on their layers.
        _tilesOverlayView.layerUsesCoreImageFilters = YES;
        [self registerForDraggedTypes:@[NSPasteboardTypeFileURL, NSPasteboardTypeURL]];
    }
    return self;
}

- (CALayer *)tilesContainerLayer {
    return self.tilesOverlayView.layer;
}

- (BOOL)isOpaque { return NO; }
- (BOOL)acceptsFirstMouse:(nullable NSEvent *)event { (void)event; return YES; }

- (nullable NSView *)hitTest:(NSPoint)point {
    // Pass clicks through transparent empty area above/around the Dock bar,
    // while covering the full enlarged icon height during magnification/bounce
    // and strictly the Dock-anchored Bezel HUD ear when active.
    BOOL inBezelHUD = (!NSIsEmptyRect(self.bezelHUDHitRect) && NSPointInRect(point, self.bezelHUDHitRect));
    if (!inBezelHUD) {
        if (!NSIsEmptyRect(self.interactiveHitRect)) {
            if (!NSPointInRect(point, self.interactiveHitRect)) {
                return nil;
            }
        } else if (self.floorHitView) {
            NSRect hitZone = NSInsetRect(self.floorHitView.frame, -12.0, -32.0);
            if (!NSPointInRect(point, hitZone)) {
                return nil;
            }
        }
    }
    return [super hitTest:point];
}

- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    for (NSTrackingArea *ta in self.trackingAreas) {
        [self removeTrackingArea:ta];
    }
    NSTrackingArea *area = [[NSTrackingArea alloc] initWithRect:self.bounds
                                                        options:NSTrackingMouseEnteredAndExited | NSTrackingMouseMoved | NSTrackingActiveAlways | NSTrackingInVisibleRect
                                                          owner:self
                                                       userInfo:nil];
    [self addTrackingArea:area];
}

- (void)mouseMoved:(NSEvent *)event {
    NSPoint sp = [self.window convertPointToScreen:event.locationInWindow];
    [self.delegate dockViewMouseMovedAtScreenPoint:sp];
}

- (void)mouseEntered:(NSEvent *)event {
    NSPoint sp = [self.window convertPointToScreen:event.locationInWindow];
    [self.delegate dockViewMouseMovedAtScreenPoint:sp];
}

- (void)mouseExited:(NSEvent *)event {
    (void)event;
    [self.delegate dockViewMouseExited];
}

- (void)mouseDown:(NSEvent *)event { [self.delegate dockViewMouseDown:event]; }
- (void)mouseDragged:(NSEvent *)event { [self.delegate dockViewMouseDragged:event]; }
- (void)mouseUp:(NSEvent *)event { [self.delegate dockViewMouseUp:event]; }
- (void)rightMouseDown:(NSEvent *)event { [self.delegate dockViewRightMouseDown:event]; }
- (void)scrollWheel:(NSEvent *)event { [self.delegate dockViewScrollWheel:event]; }

- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)sender { return [self.delegate dockViewDraggingUpdated:sender]; }
- (NSDragOperation)draggingUpdated:(id<NSDraggingInfo>)sender { return [self.delegate dockViewDraggingUpdated:sender]; }
- (void)draggingExited:(id<NSDraggingInfo>)sender { [self.delegate dockViewDraggingExited:sender]; }
- (BOOL)performDragOperation:(id<NSDraggingInfo>)sender { return [self.delegate dockViewPerformDragOperation:sender]; }

- (BOOL)acceptsFirstResponder { return YES; }
- (void)keyDown:(NSEvent *)event {
    if (![self.delegate dockViewHandleKeyDown:event]) {
        [super keyDown:event];
    }
}

- (BOOL)isAccessibilityElement { return NO; }
- (NSAccessibilityRole)accessibilityRole { return NSAccessibilityListRole; }
- (NSAccessibilitySubrole)accessibilitySubrole { return @"AXDockList"; }
- (NSString *)accessibilityLabel { return @"Dock"; }
- (NSArray *)accessibilityChildren { return [self.delegate dockViewAccessibilityChildren] ?: @[]; }
- (id)accessibilityFocusedUIElement { return [self.delegate dockViewAccessibilityFocusedElement] ?: [super accessibilityFocusedUIElement]; }

@end


@implementation DKStandaloneBezelContentView

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        self.wantsLayer = YES;
        self.layer.masksToBounds = NO;
    }
    return self;
}

- (BOOL)isOpaque { return NO; }
- (BOOL)acceptsFirstMouse:(nullable NSEvent *)event { (void)event; return YES; }

- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    for (NSTrackingArea *ta in self.trackingAreas) {
        [self removeTrackingArea:ta];
    }
    NSTrackingArea *area = [[NSTrackingArea alloc] initWithRect:self.bounds
                                                        options:NSTrackingMouseEnteredAndExited | NSTrackingMouseMoved | NSTrackingActiveAlways | NSTrackingInVisibleRect
                                                          owner:self
                                                       userInfo:nil];
    [self addTrackingArea:area];
}

- (void)mouseEntered:(NSEvent *)event {
    NSPoint localPt = event.locationInWindow;
    NSPoint screenPt = [self.window convertPointToScreen:localPt];
    [self.delegate standaloneBezelMouseMovedAtLocalPoint:localPt screenPoint:screenPt];
}

- (void)mouseMoved:(NSEvent *)event {
    NSPoint localPt = event.locationInWindow;
    NSPoint screenPt = [self.window convertPointToScreen:localPt];
    [self.delegate standaloneBezelMouseMovedAtLocalPoint:localPt screenPoint:screenPt];
}

- (void)mouseExited:(NSEvent *)event {
    (void)event;
    [self.delegate standaloneBezelMouseExited];
}

- (void)mouseDown:(NSEvent *)event { [self.delegate standaloneBezelMouseDown:event]; }
- (void)mouseDragged:(NSEvent *)event { [self.delegate standaloneBezelMouseDragged:event]; }
- (void)mouseUp:(NSEvent *)event { [self.delegate standaloneBezelMouseUp:event]; }

@end


@implementation DKTileAccessibilityElement

- (instancetype)initWithTile:(DKTile *)tile controller:(DKDockBarController *)controller {
    self = [super init];
    if (self) {
        _tile = tile;
        _controller = controller;
        self.accessibilityParent = controller.dockWindow.contentView;
    }
    return self;
}

- (NSAccessibilityRole)accessibilityRole {
    DKTile *t = self.tile;
    if (!t) return NSAccessibilityUnknownRole;
    if (t.kind == DKTileKindSeparator || t.kind == DKTileKindRecentSeparator || t.kind == DKTileKindSpacer) {
        return NSAccessibilitySplitterRole;
    }
    return @"AXDockItem";
}

- (NSAccessibilitySubrole)accessibilitySubrole {
    DKTile *t = self.tile;
    if (!t) return nil;
    switch (t.kind) {
        case DKTileKindApplication:
        case DKTileKindRecentApp:       return @"AXApplicationDockItem";
        case DKTileKindFolder:
        case DKTileKindAppGroup:        return @"AXFolderDockItem";
        case DKTileKindTrash:           return @"AXTrashDockItem";
        case DKTileKindMinimizedWindow: return @"AXMinimizedWindowDockItem";
        case DKTileKindFile:            return @"AXFileDockItem";
        case DKTileKindURL:             return @"AXURLDockItem";
        case DKTileKindSeparator:
        case DKTileKindRecentSeparator:
        case DKTileKindSpacer:          return @"AXSeparatorDockItem";
        default:                        return nil;
    }
}

- (NSString *)accessibilityTitle {
    return self.tile.label ?: @"";
}

- (NSString *)accessibilityLabel {
    DKTile *t = self.tile;
    if (!t) return @"";
    if (t.statusLabel.length > 0) {
        return [NSString stringWithFormat:@"%@, %@", t.label ?: @"", t.statusLabel];
    }
    return t.label ?: @"";
}

- (NSRect)accessibilityFrame {
    DKTile *t = self.tile;
    DKDockBarController *c = self.controller;
    if (!t || !c || !c.dockWindow) return NSZeroRect;
    NSRect wf = c.dockWindow.frame;
    return NSOffsetRect(t.currentFrame, wf.origin.x, wf.origin.y);
}

- (id)accessibilityValue {
    DKTile *t = self.tile;
    if (!t) return nil;
    if (t.progress >= 0.0f && t.progress < 1.0f) {
        return @(t.progress);
    }
    return t.statusLabel;
}

- (BOOL)isAccessibilityEnabled { return self.tile != nil; }

- (BOOL)isAccessibilityFocused {
    DKDockBarController *c = self.controller;
    return (c && c.isKeyboardFocusActive && c.focusedTile == self.tile);
}

- (BOOL)accessibilityPerformPress {
    DKTile *t = self.tile;
    DKDockBarController *c = self.controller;
    if (!t || !c) return NO;
    [c.actions performPrimaryActionForTile:t modifierFlags:0];
    return YES;
}

- (BOOL)accessibilityPerformShowMenu {
    DKTile *t = self.tile;
    DKDockBarController *c = self.controller;
    if (!t || !c) return NO;
    NSMenu *menu = [c.actions contextMenuForTile:t];
    if (!menu) return NO;
    NSRect wf = c.dockWindow.frame;
    NSPoint pt = NSMakePoint(NSMidX(t.currentFrame), NSMaxY(t.currentFrame) + 6.0);
    [menu popUpMenuPositioningItem:nil atLocation:NSMakePoint(pt.x, pt.y) inView:c.dockWindow.contentView];
    (void)wf;
    return YES;
}

- (NSArray *)accessibilityAttributeNames {
    NSMutableArray *names = [NSMutableArray arrayWithArray:(@[
        NSAccessibilityRoleAttribute,
        NSAccessibilitySubroleAttribute,
        NSAccessibilityTitleAttribute,
        NSAccessibilityDescriptionAttribute,
        NSAccessibilityParentAttribute,
        NSAccessibilityEnabledAttribute,
        NSAccessibilityFocusedAttribute,
        @"AXStatusLabel",
        @"AXIsApplicationRunning",
        @"AXProgressValue",
    ])];
    return names;
}

- (id)accessibilityAttributeValue:(NSAccessibilityAttributeName)attribute {
    DKTile *t = self.tile;
    if ([attribute isEqualToString:@"AXIsApplicationRunning"]) {
        return @(t ? t.running : NO);
    }
    if ([attribute isEqualToString:@"AXStatusLabel"]) {
        return t.statusLabel;
    }
    if ([attribute isEqualToString:@"AXProgressValue"]) {
        if (t && t.progress >= 0.0f && t.progress < 1.0f) return @(t.progress);
        return nil;
    }
    if ([attribute isEqualToString:NSAccessibilityTitleAttribute]) return [self accessibilityTitle];
    if ([attribute isEqualToString:NSAccessibilityDescriptionAttribute]) return [self accessibilityLabel];
    if ([attribute isEqualToString:NSAccessibilityRoleAttribute]) return [self accessibilityRole];
    if ([attribute isEqualToString:NSAccessibilitySubroleAttribute]) return [self accessibilitySubrole];
    if ([attribute isEqualToString:NSAccessibilityEnabledAttribute]) return @([self isAccessibilityEnabled]);
    if ([attribute isEqualToString:NSAccessibilityFocusedAttribute]) return @([self isAccessibilityFocused]);
    if ([attribute isEqualToString:NSAccessibilityParentAttribute]) return self.accessibilityParent;
    return nil;
}

@end

// Mirrors Dock.app's DOCKDownloadDirectory NSProgress file-URL subscriber so folder
// stacks (e.g. ~/Downloads) display aggregate download progress cleanly.
static void *kDKFolderProgressKVOContext = &kDKFolderProgressKVOContext;


@implementation DKFolderProgressTracker

- (instancetype)initWithFolderPath:(NSString *)folderPath
                          onChange:(void (^)(NSString *path, float progress))onChange {
    self = [super init];
    if (self) {
        _folderPath = [folderPath copy];
        _activeProgresses = [NSMutableSet set];
        _onChange = [onChange copy];
        NSURL *folderURL = [NSURL fileURLWithPath:folderPath isDirectory:YES];
        __weak typeof(self) weakSelf = self;
        _subscriber = [NSProgress addSubscriberForFileURL:folderURL
                                    withPublishingHandler:^NSProgressUnpublishingHandler _Nullable(NSProgress * _Nonnull progress) {
            dispatch_async(dispatch_get_main_queue(), ^{
                __strong typeof(weakSelf) s = weakSelf;
                if (!s || s.stopped) return;
                [s attachProgress:progress];
            });
            return ^{
                dispatch_async(dispatch_get_main_queue(), ^{
                    __strong typeof(weakSelf) s = weakSelf;
                    if (!s || s.stopped) return;
                    [s detachProgress:progress];
                });
            };
        }];
    }
    return self;
}

- (void)dealloc {
    [self stop];
}

- (void)attachProgress:(NSProgress *)progress {
    if (!progress || [self.activeProgresses containsObject:progress]) return;
    [self.activeProgresses addObject:progress];
    [progress addObserver:self forKeyPath:@"fractionCompleted" options:NSKeyValueObservingOptionNew context:kDKFolderProgressKVOContext];
    [progress addObserver:self forKeyPath:@"finished" options:NSKeyValueObservingOptionNew context:kDKFolderProgressKVOContext];
    [progress addObserver:self forKeyPath:@"cancelled" options:NSKeyValueObservingOptionNew context:kDKFolderProgressKVOContext];
    [self emitAggregate];
}

- (void)detachProgress:(NSProgress *)progress {
    if (!progress || ![self.activeProgresses containsObject:progress]) return;
    [self.activeProgresses removeObject:progress];
    [progress removeObserver:self forKeyPath:@"fractionCompleted" context:kDKFolderProgressKVOContext];
    [progress removeObserver:self forKeyPath:@"finished" context:kDKFolderProgressKVOContext];
    [progress removeObserver:self forKeyPath:@"cancelled" context:kDKFolderProgressKVOContext];
    [self emitAggregate];
}

- (void)observeValueForKeyPath:(nullable NSString *)keyPath
                      ofObject:(nullable id)object
                        change:(nullable NSDictionary<NSKeyValueChangeKey,id> *)change
                       context:(nullable void *)context {
    if (context != kDKFolderProgressKVOContext) {
        [super observeValueForKeyPath:keyPath ofObject:object change:change context:context];
        return;
    }
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) s = weakSelf;
        if (!s || s.stopped) return;
        [s emitAggregate];
    });
}

- (void)emitAggregate {
    if (self.stopped || !self.onChange) return;
    double sum = 0.0;
    NSUInteger activeCount = 0;
    for (NSProgress *p in [self.activeProgresses copy]) {
        if (p.isCancelled || p.isFinished) continue;
        double f = p.fractionCompleted;
        if (isnan(f) || isinf(f) || f < 0.0) continue;
        if (f >= 1.0) continue;
        sum += f;
        activeCount++;
    }
    float out = (activeCount > 0) ? (float)(sum / (double)activeCount) : -2.0f;
    self.onChange(self.folderPath, out);
}

- (void)stop {
    if (self.stopped) return;
    self.stopped = YES;
    self.onChange = nil;
    if (self.subscriber) {
        [NSProgress removeSubscriber:self.subscriber];
        self.subscriber = nil;
    }
    NSArray<NSProgress *> *all = [self.activeProgresses allObjects];
    [self.activeProgresses removeAllObjects];
    for (NSProgress *p in all) {
        [p removeObserver:self forKeyPath:@"fractionCompleted" context:kDKFolderProgressKVOContext];
        [p removeObserver:self forKeyPath:@"finished" context:kDKFolderProgressKVOContext];
        [p removeObserver:self forKeyPath:@"cancelled" context:kDKFolderProgressKVOContext];
    }
}

@end

