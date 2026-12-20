#import "DKDockBarController.h"
#import "DKGeometry.h"
#import "DKGenieOverlayController.h"
#import "DKAnimatedProperty.h"
#import <QuartzCore/QuartzCore.h>
#import <objc/message.h>
#import <math.h>

#pragma mark - Poof Cloud Removal Window

static void DKShowPoofAtScreenPoint(NSPoint screenPt) {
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

#pragma mark - Interactive Dock Host View

@class DKDockHostView;

@protocol DKDockHostViewDelegate <NSObject>
- (void)dockViewMouseMovedAtScreenPoint:(NSPoint)screenPt;
- (void)dockViewMouseExited;
- (void)dockViewMouseDown:(NSEvent *)event;
- (void)dockViewMouseDragged:(NSEvent *)event;
- (void)dockViewMouseUp:(NSEvent *)event;
- (void)dockViewRightMouseDown:(NSEvent *)event;
- (void)dockViewScrollWheel:(NSEvent *)event;
- (NSDragOperation)dockViewDraggingUpdated:(id<NSDraggingInfo>)sender;
- (void)dockViewDraggingExited:(id<NSDraggingInfo>)sender;
- (BOOL)dockViewPerformDragOperation:(id<NSDraggingInfo>)sender;
@end

// Dedicated NSView sitting strictly ABOVE DKGlassFloorView in AppKit's view z-order
// so NSGlassEffectView's CABackdropLayer NEVER samples or refracts the Dock icons.
@interface DKTilesOverlayView : NSView
@end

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

@interface DKDockHostView : NSView <NSDraggingDestination>
@property (nonatomic, weak, nullable) id<DKDockHostViewDelegate> delegate;
@property (nonatomic, strong) DKTilesOverlayView *tilesOverlayView;
@property (nonatomic, readonly) CALayer *tilesContainerLayer;
@property (nonatomic, weak, nullable) NSView *floorHitView;
@property (nonatomic, assign) NSRect interactiveHitRect;
@end

@implementation DKDockHostView

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        self.wantsLayer = YES;
        self.layer.masksToBounds = NO;
        _tilesOverlayView = [[DKTilesOverlayView alloc] initWithFrame:self.bounds];
        [self registerForDraggedTypes:@[NSPasteboardTypeFileURL]];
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
    // while covering the full enlarged icon height during magnification/bounce.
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

@end

