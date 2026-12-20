#import "DKAppGroupController.h"
#import "DKGlassFloorView.h"
#import "DKTrashMonitor.h"
#import <AppKit/NSGlassEffectView.h>
#import <QuartzCore/QuartzCore.h>
#import <math.h>

static NSImage *DKGroupResolveAppIcon(DKTileRecord *rec) {
    if (!rec) return [NSImage imageNamed:NSImageNameApplicationIcon];
    if ([rec.bundleIdentifier isEqualToString:@"com.apple.iCal"]) {
        return [DKTrashMonitor calendarIconForDate:NSDate.date size:128.0];
    }
    if (rec.path.length > 0 && [NSFileManager.defaultManager fileExistsAtPath:rec.path]) {
        return [NSWorkspace.sharedWorkspace iconForFile:rec.path];
    }
    if (rec.bundleIdentifier.length > 0) {
        NSURL *u = [NSWorkspace.sharedWorkspace URLForApplicationWithBundleIdentifier:rec.bundleIdentifier];
        if (u) return [NSWorkspace.sharedWorkspace iconForFile:u.path];
    }
    return [NSImage imageNamed:NSImageNameApplicationIcon];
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

#pragma mark - Style 1: 1:1 Image 1 Frosted Liquid Glass App Sub-Card

@interface DKGroupGlassCardView : NSView
@property (nonatomic, strong) DKTileRecord *record;
@property (nonatomic, assign) NSUInteger globalIndex;
@property (nonatomic, assign) BOOL dark;
@property (nonatomic, assign) BOOL hovered;
@property (nonatomic, assign) BOOL pressed;
@property (nonatomic, assign) NSPoint mouseDownScreenPt;
@property (nonatomic, assign) BOOL draggedOut;

@property (nonatomic, strong) CAGradientLayer *fillGrad;
@property (nonatomic, strong) CALayer *rimLayer;
@property (nonatomic, strong) NSImageView *iconView;
@property (nonatomic, strong) NSTextField *titleField;
@property (nonatomic, strong, nullable) CALayer *runningDot;

@property (nonatomic, copy, nullable) void (^onActivate)(DKTileRecord *rec);
@property (nonatomic, copy, nullable) void (^onRemove)(NSUInteger idx, BOOL pinBack);
@end

@implementation DKGroupGlassCardView

- (instancetype)initWithFrame:(NSRect)frame
                       record:(DKTileRecord *)record
                  globalIndex:(NSUInteger)globalIndex
                         dark:(BOOL)dark {
    self = [super initWithFrame:frame];
    if (self) {
        _record = record;
        _globalIndex = globalIndex;
        _dark = dark;

        self.wantsLayer = YES;
        self.layer.masksToBounds = NO;

        // Translucent frosted glass tile surface matching Image 1's luminous rounded sub-cards
        _fillGrad = [CAGradientLayer layer];
        _fillGrad.frame = self.bounds;
        _fillGrad.cornerRadius = 18.0;
        _fillGrad.cornerCurve = kCACornerCurveContinuous;
        _fillGrad.startPoint = CGPointMake(0.15, 1.0);
        _fillGrad.endPoint = CGPointMake(0.85, 0.0);
        _fillGrad.borderWidth = 0.75;
        [self.layer addSublayer:_fillGrad];

        _rimLayer = [CALayer layer];
        _rimLayer.frame = CGRectInset(self.bounds, 0.75, 0.75);
        _rimLayer.cornerRadius = 17.25;
        _rimLayer.cornerCurve = kCACornerCurveContinuous;
        _rimLayer.borderWidth = 0.5;
        _rimLayer.backgroundColor = NSColor.clearColor.CGColor;
        [self.layer addSublayer:_rimLayer];

        // Top-left crisp app icon (44x44pt, exact 1:1 Image 1 card proportions)
        CGFloat iconSz = 44.0;
        _iconView = [[NSImageView alloc] initWithFrame:NSMakeRect(16.0, frame.size.height - 16.0 - iconSz, iconSz, iconSz)];
        _iconView.image = DKGroupResolveAppIcon(record);
        _iconView.imageScaling = NSImageScaleProportionallyUpOrDown;
        _iconView.wantsLayer = YES;
        _iconView.layer.shadowColor = NSColor.blackColor.CGColor;
        _iconView.layer.shadowOpacity = 0.24f;
        _iconView.layer.shadowRadius = 7.0;
        _iconView.layer.shadowOffset = CGSizeMake(0.0, -3.0);
        [self addSubview:_iconView];

        // Subtle luminous running indicator dot at top-right if member app is active
        if (DKGroupIsAppRunning(record)) {
            _runningDot = [CALayer layer];
            _runningDot.frame = CGRectMake(frame.size.width - 21.0, frame.size.height - 21.0, 5.5, 5.5);
            _runningDot.cornerRadius = 2.75;
            _runningDot.backgroundColor = [NSColor colorWithWhite:1.0 alpha:0.86].CGColor;
            _runningDot.shadowColor = NSColor.whiteColor.CGColor;
            _runningDot.shadowOpacity = 0.55f;
            _runningDot.shadowRadius = 3.0;
            _runningDot.shadowOffset = CGSizeZero;
            [self.layer addSublayer:_runningDot];
        }

        // Bottom-left crisp app name (exact 1:1 Image 1 layout: Calendar / Keynote / Linear / Notes...)
        NSShadow *txtShadow = [[NSShadow alloc] init];
        txtShadow.shadowColor = [NSColor colorWithWhite:0.0 alpha:0.32];
        txtShadow.shadowOffset = NSMakeSize(0.0, -1.0);
        txtShadow.shadowBlurRadius = 3.0;

        NSMutableParagraphStyle *ps = [[NSMutableParagraphStyle alloc] init];
        ps.alignment = NSTextAlignmentLeft;
        ps.lineBreakMode = NSLineBreakByTruncatingTail;

        NSString *title = DKGroupDisplayTitleForRecord(record);
        NSAttributedString *attr = [[NSAttributedString alloc] initWithString:title attributes:@{
            NSFontAttributeName: [NSFont systemFontOfSize:13.5 weight:NSFontWeightMedium],
            NSForegroundColorAttributeName: [NSColor colorWithWhite:1.0 alpha:0.96],
            NSShadowAttributeName: txtShadow,
            NSParagraphStyleAttributeName: ps,
        }];
        _titleField = [NSTextField labelWithAttributedString:attr];
        _titleField.frame = NSMakeRect(16.0, 14.0, frame.size.width - 28.0, 20.0);
        [self addSubview:_titleField];

        [self applyVisualStateAnimated:NO];

        NSTrackingArea *ta = [[NSTrackingArea alloc] initWithRect:self.bounds
                                                          options:NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways | NSTrackingInVisibleRect
                                                            owner:self
                                                         userInfo:nil];
        [self addTrackingArea:ta];
    }
    return self;
}

- (BOOL)acceptsFirstMouse:(nullable NSEvent *)event { (void)event; return YES; }

- (void)applyVisualStateAnimated:(BOOL)animated {
    CGFloat topAlpha = self.hovered ? (self.dark ? 0.28 : 0.40) : (self.dark ? 0.16 : 0.24);
    CGFloat botAlpha = self.hovered ? (self.dark ? 0.14 : 0.22) : (self.dark ? 0.06 : 0.10);
    if (self.pressed) {
        topAlpha += 0.06;
    }

    NSArray *colors = @[
        (__bridge id)[NSColor colorWithWhite:1.0 alpha:topAlpha].CGColor,
        (__bridge id)[NSColor colorWithWhite:1.0 alpha:botAlpha].CGColor,
    ];
    CGColorRef borderCol = [NSColor colorWithWhite:1.0 alpha:self.hovered ? 0.56 : 0.34].CGColor;
    CGColorRef innerCol  = [NSColor colorWithWhite:1.0 alpha:self.hovered ? 0.22 : 0.10].CGColor;

    CGFloat targetScale = self.pressed ? 0.962 : (self.hovered ? 1.032 : 1.0);
    CGPoint center = CGPointMake(NSMidX(self.frame), NSMidY(self.frame));
    (void)center;

    [CATransaction begin];
    [CATransaction setAnimationDuration:animated ? 0.14 : 0.0];
    self.fillGrad.colors = colors;
    self.fillGrad.borderColor = borderCol;
    self.rimLayer.borderColor = innerCol;

    // Scale cleanly around card center
    CATransform3D xf = CATransform3DIdentity;
    if (fabs(targetScale - 1.0) > 1e-3) {
        CGFloat cx = CGRectGetWidth(self.bounds) * 0.5;
        CGFloat cy = CGRectGetHeight(self.bounds) * 0.5;
        xf = CATransform3DTranslate(xf, cx, cy, 0.0);
        xf = CATransform3DScale(xf, targetScale, targetScale, 1.0);
        xf = CATransform3DTranslate(xf, -cx, -cy, 0.0);
    }
    self.layer.transform = xf;
    [CATransaction commit];
}

- (void)mouseEntered:(NSEvent *)event {
    (void)event;
    self.hovered = YES;
    [NSCursor.pointingHandCursor set];
    [self applyVisualStateAnimated:YES];
}

- (void)mouseExited:(NSEvent *)event {
    (void)event;
    self.hovered = NO;
    self.pressed = NO;
    [NSCursor.arrowCursor set];
    [self applyVisualStateAnimated:YES];
}

- (void)mouseDown:(NSEvent *)event {
    self.pressed = YES;
    self.draggedOut = NO;
    self.mouseDownScreenPt = [self.window convertPointToScreen:event.locationInWindow];
    [self applyVisualStateAnimated:YES];
}

- (void)mouseDragged:(NSEvent *)event {
    if (!self.pressed || self.draggedOut) return;
    NSPoint sp = [self.window convertPointToScreen:event.locationInWindow];
    if (!NSPointInRect(sp, NSInsetRect(self.window.frame, -14.0, -14.0))) {
        self.draggedOut = YES;
        self.pressed = NO;
        [self applyVisualStateAnimated:YES];
        if (self.onRemove) {
            self.onRemove(self.globalIndex, YES);
        }
    }
}

- (void)mouseUp:(NSEvent *)event {
    BOOL wasPressed = self.pressed;
    self.pressed = NO;
    [self applyVisualStateAnimated:YES];
    if (self.draggedOut) {
        self.draggedOut = NO;
        return;
    }
    NSPoint local = [self convertPoint:event.locationInWindow fromView:nil];
    if (wasPressed && NSPointInRect(local, self.bounds) && self.onActivate) {
        self.onActivate(self.record);
    }
}

- (void)rightMouseDown:(NSEvent *)event {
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

#pragma mark - Style 1 Root Container (Handles Scroll/Swipe Paging)

@interface DKGroupGlassRootView : NSView
@property (nonatomic, copy, nullable) void (^onStepPage)(NSInteger delta);
@property (nonatomic, assign) CGFloat accumScrollX;
@property (nonatomic, assign) BOOL scrollDidFlip;
@end

@implementation DKGroupGlassRootView

- (void)scrollWheel:(NSEvent *)event {
    if (!self.onStepPage) return;
    if (event.phase == NSEventPhaseBegan || event.phase == NSEventPhaseMayBegin) {
        self.accumScrollX = 0.0;
        self.scrollDidFlip = NO;
    }
    if (fabs(event.scrollingDeltaX) > fabs(event.scrollingDeltaY) && fabs(event.scrollingDeltaX) > 1.0) {
        self.accumScrollX += event.scrollingDeltaX;
        if (!self.scrollDidFlip && fabs(self.accumScrollX) >= 34.0) {
            self.scrollDidFlip = YES;
            NSInteger delta = (self.accumScrollX < 0.0) ? 1 : -1;
            self.onStepPage(delta);
        }
    }
    if (event.phase == NSEventPhaseEnded || event.phase == NSEventPhaseCancelled) {
        self.accumScrollX = 0.0;
        self.scrollDidFlip = NO;
    }
}

@end

#pragma mark - Style 2: 1:1 Image 2 Radial Arc Fan (Spoke Beams + Angled Icons + Beak Title Pill)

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
@property (nonatomic, copy) NSString *groupTitle;
@property (nonatomic, assign) NSInteger currentPage;
@property (nonatomic, assign) NSInteger totalPages;
@property (nonatomic, assign) NSRect titlePillRect;
@property (nonatomic, assign) NSRect prevPageRect;
@property (nonatomic, assign) NSRect nextPageRect;
@property (nonatomic, strong) CAShapeLayer *pillBeakLayer;
@property (nonatomic, strong) CATextLayer *pillTextLayer;
@property (nonatomic, strong, nullable) CALayer *pagerContainerLayer;
@property (nonatomic, assign) CGFloat accumScrollX;
@property (nonatomic, assign) BOOL scrollDidFlip;

@property (nonatomic, copy, nullable) void (^onActivate)(DKTileRecord *rec);
@property (nonatomic, copy, nullable) void (^onStepPage)(NSInteger delta);
@property (nonatomic, copy, nullable) void (^onClickEmpty)(void);
@property (nonatomic, copy, nullable) void (^onRemove)(NSUInteger idx, BOOL pinBack);

- (nullable DKRadialSpokeItem *)spokeAtLocalPoint:(NSPoint)local;
- (BOOL)isInteractiveAtLocalPoint:(NSPoint)local;
- (void)updateHoverAtLocalPoint:(NSPoint)local;
@end

@implementation DKGroupRadialCanvasView

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        _spokes = [NSMutableArray array];
        self.wantsLayer = YES;
        self.layer.masksToBounds = NO;
    }
    return self;
}

- (BOOL)isOpaque { return NO; }
- (BOOL)acceptsFirstMouse:(nullable NSEvent *)event { (void)event; return YES; }

- (nullable DKRadialSpokeItem *)spokeAtLocalPoint:(NSPoint)local {
    for (NSInteger i = (NSInteger)self.spokes.count - 1; i >= 0; --i) {
        DKRadialSpokeItem *sp = self.spokes[(NSUInteger)i];
        CGPoint c = (sp == self.hoveredSpoke) ? sp.hoverCenter : sp.settledCenter;
        if (hypot(local.x - c.x, local.y - c.y) <= 32.0) {
            return sp;
        }
    }
    return nil;
}

- (BOOL)isInteractiveAtLocalPoint:(NSPoint)local {
    if ([self spokeAtLocalPoint:local] != nil) return YES;
    if (!NSIsEmptyRect(self.titlePillRect) && NSPointInRect(local, NSInsetRect(self.titlePillRect, -4.0, -4.0))) {
        return YES;
    }
    if (self.totalPages > 1) {
        if (NSPointInRect(local, NSInsetRect(self.prevPageRect, -6.0, -6.0)) ||
            NSPointInRect(local, NSInsetRect(self.nextPageRect, -6.0, -6.0))) {
            return YES;
        }
    }
    return NO;
}

- (void)updatePillTitleText:(NSString *)text {
    if (!self.pillTextLayer || !self.pillBeakLayer) return;
    NSString *display = (text.length > 0) ? text : (self.groupTitle ?: @"App Group");
    NSFont *font = [NSFont systemFontOfSize:14.0 weight:NSFontWeightMedium];
    NSSize txtSz = [display sizeWithAttributes:@{ NSFontAttributeName: font }];
    CGFloat pillW = MAX(92.0, MIN(220.0, ceil(txtSz.width) + 32.0));
    CGFloat pillH = 34.0;
    CGFloat beakH = 7.0;
    CGFloat beakW = 14.0;
    CGFloat cx = self.anchorPt.x;
    CGFloat botY = self.anchorPt.y + 34.0;

    // Keep pill safely inside canvas width
    if (cx - pillW * 0.5 < 10.0) cx = 10.0 + pillW * 0.5;
    if (cx + pillW * 0.5 > CGRectGetWidth(self.bounds) - 10.0) cx = CGRectGetWidth(self.bounds) - 10.0 - pillW * 0.5;

    CGFloat x0 = round(cx - pillW * 0.5);
    CGFloat y0 = round(botY + beakH);
    CGFloat r = 10.0;
    CGFloat tipX = MIN(x0 + pillW - r - beakW * 0.5, MAX(x0 + r + beakW * 0.5, self.anchorPt.x));

    // Rounded callout rectangle with smooth downward triangular beak (exact 1:1 Image 2 "Productivity")
    CGMutablePathRef path = CGPathCreateMutable();
    CGPathMoveToPoint(path, NULL, x0 + r, y0);
    CGPathAddLineToPoint(path, NULL, tipX - beakW * 0.5, y0);
    CGPathAddLineToPoint(path, NULL, tipX, y0 - beakH);
    CGPathAddLineToPoint(path, NULL, tipX + beakW * 0.5, y0);
    CGPathAddArcToPoint(path, NULL, x0 + pillW, y0, x0 + pillW, y0 + pillH, r);
    CGPathAddArcToPoint(path, NULL, x0 + pillW, y0 + pillH, x0, y0 + pillH, r);
    CGPathAddArcToPoint(path, NULL, x0, y0 + pillH, x0, y0, r);
    CGPathAddArcToPoint(path, NULL, x0, y0, x0 + pillW, y0, r);
    CGPathCloseSubpath(path);

    [CATransaction begin];
    [CATransaction setAnimationDuration:0.12];
    self.pillBeakLayer.path = path;
    self.pillTextLayer.string = display;
    self.pillTextLayer.frame = CGRectMake(x0 + 12.0, y0 + floor((pillH - 18.0) * 0.5) - 0.5, pillW - 24.0, 18.0);
    [CATransaction commit];
    CGPathRelease(path);

    self.titlePillRect = NSMakeRect(x0, y0 - beakH, pillW, pillH + beakH);
}

- (void)applySpokeHover:(DKRadialSpokeItem *)sp hovered:(BOOL)hovered {
    if (!sp) return;
    BOOL reduceMotion = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
    CGPoint dstPos = hovered ? sp.hoverCenter : sp.settledCenter;
    CGFloat sc = hovered ? 1.15 : 1.0;
    CATransform3D dstXform = CATransform3DConcat(
        CATransform3DMakeScale(sc, sc, 1.0),
        CATransform3DMakeRotation(sp.iconRotationRad, 0.0, 0.0, 1.0)
    );

    if (!reduceMotion) {
        CASpringAnimation *posAnim = [CASpringAnimation animationWithKeyPath:@"position"];
        posAnim.fromValue = [NSValue valueWithPoint:NSPointFromCGPoint(sp.iconLayer.presentationLayer ? sp.iconLayer.presentationLayer.position : sp.iconLayer.position)];
        posAnim.toValue = [NSValue valueWithPoint:NSPointFromCGPoint(dstPos)];
        posAnim.stiffness = 380.0;
        posAnim.damping = 24.0;
        posAnim.duration = posAnim.settlingDuration;

        CASpringAnimation *xfAnim = [CASpringAnimation animationWithKeyPath:@"transform"];
        xfAnim.fromValue = [NSValue valueWithCATransform3D:sp.iconLayer.presentationLayer ? sp.iconLayer.presentationLayer.transform : sp.iconLayer.transform];
        xfAnim.toValue = [NSValue valueWithCATransform3D:dstXform];
        xfAnim.stiffness = 380.0;
        xfAnim.damping = 24.0;
        xfAnim.duration = xfAnim.settlingDuration;

        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        sp.iconLayer.position = dstPos;
        sp.iconLayer.transform = dstXform;
        sp.iconLayer.zPosition = hovered ? 12.0 : 4.0;
        [CATransaction commit];

        [sp.iconLayer addAnimation:posAnim forKey:@"dkHoverPos"];
        [sp.iconLayer addAnimation:xfAnim forKey:@"dkHoverXf"];
    } else {
        sp.iconLayer.position = dstPos;
        sp.iconLayer.transform = dstXform;
        sp.iconLayer.zPosition = hovered ? 12.0 : 4.0;
    }

    // Brighten the translucent light ray behind the hovered spoke icon
    [CATransaction begin];
    [CATransaction setAnimationDuration:0.14];
    sp.beamGradientLayer.colors = @[
        (__bridge id)[NSColor colorWithSRGBRed:0.86 green:0.93 blue:1.0 alpha:hovered ? 0.42 : 0.24].CGColor,
        (__bridge id)[NSColor colorWithSRGBRed:0.74 green:0.84 blue:1.0 alpha:hovered ? 0.14 : 0.05].CGColor,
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
            [self updatePillTitleText:DKGroupDisplayTitleForRecord(hit.record)];
            [NSCursor.pointingHandCursor set];
        } else {
            [self updatePillTitleText:self.groupTitle];
            if ([self isInteractiveAtLocalPoint:local]) {
                [NSCursor.pointingHandCursor set];
            } else {
                [NSCursor.arrowCursor set];
            }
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
        [self updatePillTitleText:self.groupTitle];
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
    if (!self.pressedSpoke && !NSPointInRect(local, self.titlePillRect) && self.onClickEmpty) {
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
    if (clamped == self.currentPage) return;
    NSInteger dir = (clamped > self.currentPage) ? 1 : -1;
    self.currentPage = clamped;

    if (self.activeStyle == DKAppGroupOpenStyleRadialArc && self.orientation == DKOrientationBottom) {
        [self.panel orderOut:nil];
        self.panel = nil;
        self.radialCanvas = nil;
        [self showRadialArcPage:clamped animated:animated];
    } else {
        [self.panel orderOut:nil];
        self.panel = nil;
        [self showGlassGridPage:clamped slideDirection:dir animated:animated];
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

    [self removeMonitors];
    self.expanded = NO;
    self.activeTile = nil;
    self.panel = nil;
    self.radialCanvas = nil;

    if (p) {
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
                canvas.pillBeakLayer.opacity = 0.0f;
                canvas.pillTextLayer.opacity = 0.0f;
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

#pragma mark - Style 1 Implementation: 1:1 Image 1 Liquid Glass Tile Grid (9 apps/page)

- (void)showGlassGridPage:(NSInteger)page slideDirection:(NSInteger)slideDir animated:(BOOL)animated {
    DKTile *groupTile = self.activeTile;
    NSScreen *screen = self.screen;
    if (!groupTile || !screen) return;

    NSArray<DKTileRecord *> *allItems = groupTile.groupItems ?: @[];
    NSUInteger startIdx = (NSUInteger)MAX(0, page) * DK_APP_GROUP_PAGE_SIZE;
    NSUInteger sliceLen = (startIdx < allItems.count) ? MIN((NSUInteger)DK_APP_GROUP_PAGE_SIZE, allItems.count - startIdx) : 0;
    NSArray<DKTileRecord *> *pageItems = (sliceLen > 0) ? [allItems subarrayWithRange:NSMakeRange(startIdx, sliceLen)] : @[];

    // Exact balanced grid matching Image 1 (4x2 for 7-8 apps) and iOS 3x3 for 9 apps/page!
    NSUInteger n = pageItems.count;
    NSUInteger cols = 1;
    NSUInteger rows = 1;
    if (n == 0) {
        cols = 2; rows = 1;
    } else if (n <= 4) {
        cols = n; rows = 1;
    } else if (n <= 6) {
        cols = 3; rows = 2;
    } else if (n <= 8) {
        cols = 4; rows = 2;
    } else {
        cols = 3; rows = 3;
    }

    const CGFloat cardW = 132.0;
    const CGFloat cardH = 114.0;
    const CGFloat gap = 8.0;
    const CGFloat pad = 12.0;
    const CGFloat pagerH = (self.totalPages > 1) ? 26.0 : 0.0;

    CGFloat gridW = cols * cardW + (cols > 1 ? (cols - 1) * gap : 0.0);
    CGFloat gridH = rows * cardH + (rows > 1 ? (rows - 1) * gap : 0.0);
    CGFloat panelW = ceil(gridW + 2.0 * pad);
    CGFloat panelH = ceil(gridH + 2.0 * pad + pagerH);

    NSRect vf = screen.visibleFrame;
    CGFloat x = 0.0, y = 0.0;
    if (self.orientation == DKOrientationBottom) {
        x = round(NSMidX(self.anchorRect) - panelW * 0.5);
        y = round(NSMaxY(self.anchorRect) + 20.0);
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
    __weak typeof(self) weakSelf = self;
    root.onStepPage = ^(NSInteger delta) {
        __strong typeof(weakSelf) s = weakSelf;
        if (s) [s goToPage:s.currentPage + delta animated:YES];
    };
    p.contentView = root;

    // 1:1 Image 1 Outer Liquid Glass squircle (real macOS 26/27 NSGlassEffectView + luminous crystal bevel)
    CGFloat outerRadius = 28.0;
    NSView *backdropView = nil;
    if (@available(macOS 26.0, *)) {
        NSGlassEffectView *gv = [[NSGlassEffectView alloc] initWithFrame:root.bounds];
        gv.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        gv.style = NSGlassEffectViewStyleClear;
        gv.cornerRadius = outerRadius;
        if (@available(macOS 27.0, *)) {
            gv.effectIsInteractive = NO;
        }
        [root addSubview:gv];
        backdropView = gv;
    } else {
        NSVisualEffectView *vev = [[NSVisualEffectView alloc] initWithFrame:root.bounds];
        vev.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        vev.material = dark ? NSVisualEffectMaterialHUDWindow : NSVisualEffectMaterialPopover;
        vev.blendingMode = NSVisualEffectBlendingModeBehindWindow;
        vev.state = NSVisualEffectStateActive;
        vev.wantsLayer = YES;
        vev.layer.cornerRadius = outerRadius;
        vev.layer.cornerCurve = kCACornerCurveContinuous;
        vev.layer.masksToBounds = YES;
        [root addSubview:vev];
        backdropView = vev;
    }

    // Airy crystal-clear overlay carrying the frosted sub-cards (ZERO opaque charcoal mud!)
    // plus a luminous specular top-to-bottom glass rim matching Image 1's thick crystal bezel.
    NSView *contentOverlay = [[NSView alloc] initWithFrame:root.bounds];
    contentOverlay.wantsLayer = YES;
    contentOverlay.layer.cornerRadius = outerRadius;
    contentOverlay.layer.cornerCurve = kCACornerCurveContinuous;
    contentOverlay.layer.masksToBounds = YES;
    contentOverlay.layer.backgroundColor = NSColor.clearColor.CGColor;

    CAGradientLayer *sheen = [CAGradientLayer layer];
    sheen.frame = contentOverlay.bounds;
    sheen.cornerRadius = outerRadius;
    sheen.cornerCurve = kCACornerCurveContinuous;
    sheen.startPoint = CGPointMake(0.15, 1.0);
    sheen.endPoint = CGPointMake(0.85, 0.0);
    sheen.colors = @[
        (__bridge id)[NSColor colorWithSRGBRed:0.96 green:0.98 blue:1.0 alpha:dark ? 0.14 : 0.24].CGColor,
        (__bridge id)[NSColor colorWithSRGBRed:0.86 green:0.92 blue:1.0 alpha:dark ? 0.05 : 0.10].CGColor,
        (__bridge id)[NSColor colorWithSRGBRed:0.92 green:0.96 blue:1.0 alpha:dark ? 0.10 : 0.18].CGColor,
    ];
    [contentOverlay.layer addSublayer:sheen];

    contentOverlay.layer.borderWidth = 1.25;
    contentOverlay.layer.borderColor = [NSColor colorWithWhite:1.0 alpha:dark ? 0.44 : 0.72].CGColor;
    [root addSubview:contentOverlay positioned:NSWindowAbove relativeTo:backdropView];

    // Cards grid container (positioned above optional iOS page dots bar)
    NSView *gridHost = [[NSView alloc] initWithFrame:NSMakeRect(pad, pad + pagerH, gridW, gridH)];
    gridHost.wantsLayer = YES;
    gridHost.layer.masksToBounds = NO;
    [contentOverlay addSubview:gridHost];

    if (n == 0) {
        NSTextField *empty = [NSTextField labelWithString:NSLocalizedString(@"Empty Group — Drag apps here or edit in Settings", nil)];
        empty.font = [NSFont systemFontOfSize:12.5 weight:NSFontWeightMedium];
        empty.textColor = [NSColor colorWithWhite:1.0 alpha:0.82];
        empty.alignment = NSTextAlignmentCenter;
        empty.frame = NSMakeRect(8.0, (gridH - 20.0) * 0.5, gridW - 16.0, 20.0);
        [gridHost addSubview:empty];
    } else {
        for (NSUInteger i = 0; i < n; ++i) {
            NSUInteger col = i % cols;
            NSUInteger row = i / cols;
            CGFloat cx = col * (cardW + gap);
            CGFloat cy = gridH - (row + 1) * cardH - row * gap;

            DKGroupGlassCardView *card = [[DKGroupGlassCardView alloc] initWithFrame:NSMakeRect(cx, cy, cardW, cardH)
                                                                              record:pageItems[i]
                                                                         globalIndex:startIdx + i
                                                                                dark:dark];
            card.onActivate = ^(DKTileRecord *rec) {
                __strong typeof(weakSelf) s = weakSelf;
                if (!s) return;
                [s dismissAnimated:YES];
                if (s.onLaunchAppRecord) s.onLaunchAppRecord(rec);
            };
            card.onRemove = ^(NSUInteger idx, BOOL pinBack) {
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
                    [s showGlassGridPage:s.currentPage slideDirection:0 animated:NO];
                }
            };
            [gridHost addSubview:card];

            // Subtle tactile staggered spring reveal on initial open
            BOOL reduceMotion = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
            if (animated && slideDir == 0 && !reduceMotion) {
                CFTimeInterval delay = 0.012 * (double)i;
                CASpringAnimation *pop = [CASpringAnimation animationWithKeyPath:@"transform.scale"];
                pop.fromValue = @0.86;
                pop.toValue = @1.0;
                pop.stiffness = 380.0;
                pop.damping = 26.0;
                pop.beginTime = CACurrentMediaTime() + delay;
                pop.fillMode = kCAFillModeBackwards;
                pop.duration = pop.settlingDuration;
                [card.layer addAnimation:pop forKey:@"dkCardPop"];
            }
        }
    }

    // Crisp iOS page indicator dots when > 9 apps (> 1 page)
    if (self.totalPages > 1) {
        CGFloat dotSz = 6.5;
        CGFloat dotGap = 8.0;
        CGFloat dotsW = self.totalPages * dotSz + (self.totalPages - 1) * dotGap;
        CGFloat startX = round((panelW - dotsW) * 0.5);
        CGFloat dotY = round((pagerH + pad * 0.5 - dotSz) * 0.5) + 3.0;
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
            dot.backgroundColor = [NSColor colorWithWhite:1.0 alpha:(pg == page) ? 0.96 : 0.34].CGColor;
            [dotBtn.layer addSublayer:dot];
            [contentOverlay addSubview:dotBtn];
        }
    }

    self.panel = p;
    self.expanded = YES;

    BOOL reduceMotion = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
    if (animated && !reduceMotion) {
        if (slideDir != 0) {
            // Smooth horizontal spring slide between pages (iOS folder swipe feel!)
            [p orderFrontRegardless];
            CASpringAnimation *slide = [CASpringAnimation animationWithKeyPath:@"transform.translation.x"];
            slide.fromValue = @(slideDir * 44.0);
            slide.toValue = @0.0;
            slide.stiffness = 380.0;
            slide.damping = 30.0;
            slide.duration = slide.settlingDuration;
            [gridHost.layer addAnimation:slide forKey:@"dkPageSlide"];
        } else {
            // Morphing spring bloom out of the Dock group tile
            NSRect startFrame = targetFrame;
            if (self.orientation == DKOrientationBottom) startFrame.origin.y -= 16.0;
            else if (self.orientation == DKOrientationLeft) startFrame.origin.x -= 16.0;
            else startFrame.origin.x += 16.0;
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
            bloom.fromValue = @0.90;
            bloom.toValue = @1.0;
            bloom.stiffness = 360.0;
            bloom.damping = 26.0;
            bloom.duration = bloom.settlingDuration;
            [root.layer addAnimation:bloom forKey:@"dkBloom"];
        }
    } else {
        [p orderFrontRegardless];
    }

    // Tune native macOS 27 Liquid Glass optics using the luminous Cartouche/Popover profile
    // plus soft frosted crystal diffusion (matches Image 1: silky blurred wallpaper + sharp prism rim!)
    if (@available(macOS 26.0, *)) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (backdropView.layer) {
                [DKGlassFloorView tuneGlassOpticsInLayerTree:backdropView.layer darkAppearance:dark style:DKGlassStyleTooltipPill];
                DKTuneGlassGridFrostRecursive(backdropView.layer);
            }
        });
    }

    [self installMonitors];
}

static void DKTuneGlassGridFrostRecursive(CALayer *layer) {
    if ([NSStringFromClass(layer.class) isEqualToString:@"CABackdropLayer"]) {
        NSArray *filters = layer.filters;
        for (NSUInteger i = 0; i < filters.count; ++i) {
            NSObject *f = filters[i];
            if ([f respondsToSelector:NSSelectorFromString(@"type")] &&
                [f respondsToSelector:NSSelectorFromString(@"inputKeys")] &&
                [[f valueForKey:@"type"] isEqual:@"glassBackground"]) {
                NSObject *copy = [f mutableCopy];
                NSArray *keys = [copy valueForKey:@"inputKeys"];
                NSDictionary *frost = @{
                    @"inputBlurRadius": @12.0,
                    @"inputBlurOpacity0": @0.78,
                    @"inputBlurOpacity1": @0.78,
                    @"inputBlurOpacity2": @0.78,
                    @"inputBlurOpacity3": @0.78,
                    @"inputBlurFillBlurRadius": @10.0,
                };
                for (NSString *k in frost) {
                    if ([keys containsObject:k]) {
                        [copy setValue:frost[k] forKey:k];
                    }
                }
                NSMutableArray *rep = [filters mutableCopy];
                rep[i] = copy;
                layer.filters = rep;
                return;
            }
        }
    }
    for (CALayer *sub in layer.sublayers) {
        DKTuneGlassGridFrostRecursive(sub);
    }
}

- (void)pageDotClicked:(NSButton *)sender {
    [self goToPage:sender.tag animated:YES];
}

#pragma mark - Style 2 Implementation: 1:1 Image 2 Curved Radial Arc + Light Fan Beams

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

    // Dynamic arc radius so 1..9 icons always have generous air gap and zero Dock overlap
    CGFloat radius = (n <= 5) ? 182.0 : (182.0 + (CGFloat)(n - 5) * 11.0);
    CGFloat iconSz = 56.0;

    // Exact 1:1 Image 2 graceful upward-rightward sweep (rightmost icon stays cleanly above the title pill
    // and well clear of the Dock bar: 112° -> 34° for 5 apps; symmetrically mirrored near right screen edge).
    BOOL mirrorLeft = (anchorCX + radius + iconSz > NSMaxX(sf) - 10.0);
    double centerDeg = mirrorLeft ? (n <= 5 ? 107.0 : 100.0) : (n <= 5 ? 73.0 : 80.0);
    double stepDeg = (n <= 1) ? 0.0 : MIN(19.5, MAX(12.2, 98.0 / (double)MAX((NSUInteger)2, n - 1)));
    double halfSpanDeg = 0.5 * stepDeg * (double)(n > 0 ? n - 1 : 0);

    // Generous transparent click-through canvas enclosing the Dock anchor + entire radial fan + title pill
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
    // Empty sky around the radial arc starts click-through so apps underneath remain 100% clickable!
    p.ignoresMouseEvents = YES;
    p.level = kCGDockWindowLevel + 4;
    p.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces |
                           NSWindowCollectionBehaviorTransient |
                           NSWindowCollectionBehaviorFullScreenAuxiliary;

    DKGroupRadialCanvasView *canvas = [[DKGroupRadialCanvasView alloc] initWithFrame:NSMakeRect(0, 0, panelW, panelH)];
    canvas.anchorPt = anchorPt;
    canvas.groupTitle = (groupTile.label.length > 0) ? groupTile.label : NSLocalizedString(@"App Group", nil);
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
    p.contentView = canvas;
    self.radialCanvas = canvas;

    CGFloat scale = screen.backingScaleFactor ?: 2.0;
    BOOL reduceMotion = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;

    [CATransaction begin];
    [CATransaction setDisableActions:YES];

    // 1. Build radial light beams + tangentially tilted app icons (1:1 Image 2)
    double halfBeamAngleRad = (MAX(12.0, stepDeg) * 0.44) * M_PI / 180.0;
    for (NSUInteger i = 0; i < n; ++i) {
        // Order left-to-right across the arc (higher angle = left, lower angle = right)
        double deg = centerDeg + halfSpanDeg - (double)i * stepDeg;
        double rad = deg * M_PI / 180.0;
        CGPoint settled = CGPointMake(round(anchorPt.x + radius * cos(rad)),
                                      round(anchorPt.y + radius * sin(rad)));
        CGPoint hoverPt = CGPointMake(round(anchorPt.x + (radius + 11.0) * cos(rad)),
                                      round(anchorPt.y + (radius + 11.0) * sin(rad)));
        double rotRad = rad - M_PI_2; // tangent tilt along circular arc (exact Image 2 look!)

        // Translucent tapered fan ray wedge radiating from Dock anchor out to the icon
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
            (__bridge id)[NSColor colorWithSRGBRed:0.88 green:0.94 blue:1.0 alpha:0.28].CGColor,
            (__bridge id)[NSColor colorWithSRGBRed:0.76 green:0.86 blue:1.0 alpha:0.06].CGColor,
        ];
        beamGrad.startPoint = CGPointMake(settled.x / MAX(1.0, panelW), settled.y / MAX(1.0, panelH));
        beamGrad.endPoint   = CGPointMake(anchorPt.x / MAX(1.0, panelW), anchorPt.y / MAX(1.0, panelH));
        beamGrad.zPosition = 1.0;
        [canvas.layer addSublayer:beamGrad];

        // Crisp 56x56pt app icon rotated tangentially along the radial arc
        NSImage *ic = DKGroupResolveAppIcon(pageItems[i]);
        CALayer *icLayer = [CALayer layer];
        icLayer.bounds = CGRectMake(0.0, 0.0, iconSz, iconSz);
        icLayer.position = settled;
        icLayer.contentsGravity = kCAGravityResizeAspect;
        icLayer.contentsScale = scale;
        icLayer.contents = ic;
        icLayer.transform = CATransform3DMakeRotation(rotRad, 0.0, 0.0, 1.0);
        icLayer.shadowColor = NSColor.blackColor.CGColor;
        icLayer.shadowOpacity = 0.30f;
        icLayer.shadowRadius = 8.0;
        icLayer.shadowOffset = CGSizeMake(0.0, -4.0);
        icLayer.zPosition = 4.0;

        CALayer *runDot = nil;
        if (DKGroupIsAppRunning(pageItems[i])) {
            runDot = [CALayer layer];
            runDot.frame = CGRectMake((iconSz - 5.0) * 0.5, -8.0, 5.0, 5.0);
            runDot.cornerRadius = 2.5;
            runDot.backgroundColor = [NSColor colorWithWhite:1.0 alpha:0.92].CGColor;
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

    // 2. Dark frosted title callout pill with downward beak (exact 1:1 Image 2 "Productivity")
    CAShapeLayer *pillBeak = [CAShapeLayer layer];
    pillBeak.fillColor = [NSColor colorWithSRGBRed:0.13 green:0.17 blue:0.30 alpha:0.90].CGColor;
    pillBeak.strokeColor = [NSColor colorWithWhite:1.0 alpha:0.20].CGColor;
    pillBeak.lineWidth = 0.75;
    pillBeak.shadowColor = NSColor.blackColor.CGColor;
    pillBeak.shadowOpacity = 0.32f;
    pillBeak.shadowRadius = 10.0;
    pillBeak.shadowOffset = CGSizeMake(0.0, -3.0);
    pillBeak.zPosition = 20.0;
    [canvas.layer addSublayer:pillBeak];
    canvas.pillBeakLayer = pillBeak;

    NSFont *pillFont = [NSFont systemFontOfSize:14.0 weight:NSFontWeightMedium];
    CATextLayer *pillText = [CATextLayer layer];
    pillText.contentsScale = scale;
    pillText.font = (__bridge CFTypeRef)pillFont;
    pillText.fontSize = 14.0;
    pillText.alignmentMode = kCAAlignmentCenter;
    pillText.truncationMode = kCATruncationEnd;
    pillText.foregroundColor = [NSColor colorWithWhite:0.98 alpha:0.96].CGColor;
    pillText.zPosition = 21.0;
    [canvas.layer addSublayer:pillText];
    canvas.pillTextLayer = pillText;

    [canvas updatePillTitleText:canvas.groupTitle];

    // Optional compact page dots pill when > 9 apps (> 1 page)
    if (self.totalPages > 1) {
        CGFloat pgW = 78.0;
        CGFloat pgH = 22.0;
        CGFloat pgX = round(NSMidX(canvas.titlePillRect) - pgW * 0.5);
        CGFloat pgY = round(NSMaxY(canvas.titlePillRect) + 6.0);
        CALayer *pgBg = [CALayer layer];
        pgBg.frame = CGRectMake(pgX, pgY, pgW, pgH);
        pgBg.cornerRadius = 11.0;
        pgBg.backgroundColor = [NSColor colorWithSRGBRed:0.13 green:0.17 blue:0.30 alpha:0.84].CGColor;
        pgBg.borderWidth = 0.5;
        pgBg.borderColor = [NSColor colorWithWhite:1.0 alpha:0.18].CGColor;
        pgBg.zPosition = 20.0;

        NSFont *pgFont = [NSFont systemFontOfSize:11.0 weight:NSFontWeightSemibold];
        CATextLayer *pgTxt = [CATextLayer layer];
        pgTxt.contentsScale = scale;
        pgTxt.font = (__bridge CFTypeRef)pgFont;
        pgTxt.fontSize = 11.0;
        pgTxt.alignmentMode = kCAAlignmentCenter;
        pgTxt.foregroundColor = [NSColor colorWithWhite:0.95 alpha:0.92].CGColor;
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

        CABasicAnimation *pillOp = [CABasicAnimation animationWithKeyPath:@"opacity"];
        pillOp.fromValue = @0.0;
        pillOp.toValue = @1.0;
        pillOp.duration = 0.16;
        [pillBeak addAnimation:pillOp forKey:@"dkPillOp"];
        [pillText addAnimation:pillOp forKey:@"dkPillTxtOp"];
    }

    [self installMonitors];
    [self updateRadialMousePassthroughAtScreenPoint:NSEvent.mouseLocation];
}

@end
