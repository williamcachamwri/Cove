#import "DKMinimizeStage.h"
#import "DKGenieEffect.h"
#import "DKWindowCapture.h"
#import <QuartzCore/QuartzCore.h>
#import <dlfcn.h>

typedef CGImageRef (*DKCGWindowListCreateImageFn)(CGRect screenBounds,
                                                  CGWindowListOption listOption,
                                                  CGWindowID relativeToWindow,
                                                  CGWindowImageOption imageOption);

// CGWindowListCreateImage is marked unavailable for direct calls in the macOS 26 SDK but still
// ships in CoreGraphics; resolve it the same way DKGenieOverlayController already does.
static DKCGWindowListCreateImageFn DKResolveCreateImage(void) {
    static DKCGWindowListCreateImageFn sFn = NULL;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        sFn = (DKCGWindowListCreateImageFn)dlsym(RTLD_DEFAULT, "CGWindowListCreateImage");
    });
    return sFn;
}

static const double kDKStageCaptureTimeoutSec = 0.55;

#pragma mark - Per-display capture record

@interface DKStageScreen : NSObject
@property (nonatomic, assign) CGDirectDisplayID displayID;
@property (nonatomic, assign) NSRect screenFrame;       // AppKit coordinates (excluding menu bar)
@property (nonatomic, assign) CGRect screenQuartz;      // Quartz coordinates (excluding menu bar)
@property (nonatomic, assign) CGRect fullDisplayQuartz; // Full display Quartz bounds for SCK sourceRect
@property (nonatomic, assign) CGFloat scale;
@property (nonatomic, strong, nullable) id belowImage;  // CGImageRef held by ARC
@property (nonatomic, strong, nullable) id aboveImage;
@property (nonatomic, strong, nullable) id patchImage;
@property (nonatomic, assign) CGRect patchRectQuartz;
@property (nonatomic, assign) CGRect holeRectQuartz;
@property (nonatomic, strong, nullable) NSPanel *panel;
@property (nonatomic, strong, nullable) NSView *rootView;
@end

@implementation DKStageScreen
@end

#pragma mark - DKMinimizeStage

@interface DKMinimizeStage ()
@property (nonatomic, copy) NSArray<DKStageScreen *> *screens;
@property (nonatomic, assign, readwrite, getter=isPresented) BOOL presented;
@end

@implementation DKMinimizeStage

+ (BOOL)isAvailable {
    return [DKWindowCapture isAnyCaptureAvailable];
}

+ (void)prewarm {
    [DKWindowCapture prewarm];
}

+ (CGRect)quartzRectForScreenFrame:(NSRect)screenFrame primaryScreenHeight:(CGFloat)primaryHeight {
    return CGRectMake(screenFrame.origin.x,
                      primaryHeight - (screenFrame.origin.y + screenFrame.size.height),
                      screenFrame.size.width,
                      screenFrame.size.height);
}

+ (CGRect)layerRectForQuartzRect:(CGRect)rectQuartz inScreenQuartz:(CGRect)screenQuartz {
    return CGRectMake(rectQuartz.origin.x - screenQuartz.origin.x,
                      screenQuartz.size.height - (rectQuartz.origin.y - screenQuartz.origin.y) - rectQuartz.size.height,
                      rectQuartz.size.width,
                      rectQuartz.size.height);
}

+ (NSArray<DKStageScreen *> *)currentScreenRecordsForExcludedRect:(CGRect)excludedRect
                                                    dockPatchRect:(CGRect)dockPatchRect {
    NSArray<NSScreen *> *screens = NSScreen.screens;
    if (screens.count == 0) return @[];
    CGFloat primaryH = screens.firstObject.frame.size.height;
    NSMutableArray<DKStageScreen *> *out = [NSMutableArray arrayWithCapacity:screens.count];
    for (NSScreen *s in screens) {
        NSRect fullFrame = s.frame;
        CGRect fullQuartz = [self quartzRectForScreenFrame:fullFrame primaryScreenHeight:primaryH];
        // Scope DKMinimizeStage strictly to displays intersecting union(excludedRect, dockPatchRect)
        // so uninvolved secondary/external monitors experience ZERO capture and ZERO frame freeze.
        if (!DKMinimizeStageScreenIntersectsScope(fullQuartz, excludedRect, dockPatchRect)) {
            continue;
        }
        NSRect frame = fullFrame;
        // Leave the live menu bar uncovered so activating/restoring an app never double-exposes
        // the translucent macOS menu bar over a frozen snapshot of the previous app's menu bar.
        CGFloat menuBarH = floor(MAX(0.0, NSMaxY(frame) - NSMaxY(s.visibleFrame)));
        if (menuBarH > 0.0 && menuBarH < 96.0 && frame.size.height > menuBarH + 64.0) {
            frame.size.height -= menuBarH;
        }
        DKStageScreen *rec = [[DKStageScreen alloc] init];
        NSNumber *num = s.deviceDescription[@"NSScreenNumber"];
        rec.displayID = num ? (CGDirectDisplayID)num.unsignedIntValue : CGMainDisplayID();
        rec.screenFrame = frame;
        rec.screenQuartz = [self quartzRectForScreenFrame:frame primaryScreenHeight:primaryH];
        rec.fullDisplayQuartz = fullQuartz;
        rec.scale = s.backingScaleFactor > 0.0 ? s.backingScaleFactor : 2.0;
        [out addObject:rec];
    }
    return out;
}

+ (nullable instancetype)captureExcludingWindowID:(CGWindowID)excludedWID
                                     excludedRect:(CGRect)excludedRect
                                     dockWindowID:(CGWindowID)dockWindowID
                                    dockPatchRect:(CGRect)dockPatchRect {
    NSArray<NSNumber *> *excluded = (excludedWID != kCGNullWindowID) ? @[ @(excludedWID) ] : @[];
    return [self captureExcludingWindowIDs:excluded
                              excludedRect:excludedRect
                              dockWindowID:dockWindowID
                             dockPatchRect:dockPatchRect];
}

+ (nullable instancetype)captureExcludingWindowIDs:(nullable NSArray<NSNumber *> *)excludedWIDs
                                      excludedRect:(CGRect)excludedRect
                                      dockWindowID:(CGWindowID)dockWindowID
                                     dockPatchRect:(CGRect)dockPatchRect {
    BOOL hasSCK = [DKWindowCapture isScreenCaptureKitAvailable];
    DKCGWindowListCreateImageFn ci = DKResolveCreateImage();
    if ((!hasSCK && !ci) || !CGPreflightScreenCaptureAccess()) return nil;

    // NSScreen is read on the main thread (cheap); the captures themselves run on the caller's queue.
    __block NSArray<DKStageScreen *> *records = nil;
    if ([NSThread isMainThread]) {
        records = [self currentScreenRecordsForExcludedRect:excludedRect dockPatchRect:dockPatchRect];
    } else {
        dispatch_sync(dispatch_get_main_queue(), ^{
            records = [self currentScreenRecordsForExcludedRect:excludedRect dockPatchRect:dockPatchRect];
        });
    }
    if (records.count == 0) return nil;

    CGWindowID primaryExcludedWID = (excludedWIDs.count == 1)
        ? (CGWindowID)excludedWIDs.firstObject.unsignedIntValue
        : kCGNullWindowID;
    NSMutableArray<NSNumber *> *sckExcludes = [NSMutableArray array];
    for (NSNumber *n in excludedWIDs) {
        if ((CGWindowID)n.unsignedIntValue != kCGNullWindowID) [sckExcludes addObject:n];
    }
    if (dockWindowID != kCGNullWindowID) {
        [sckExcludes addObject:@(dockWindowID)];
    }

    const CGWindowImageOption imgOpt = kCGWindowImageBestResolution;
    dispatch_group_t group = dispatch_group_create();
    dispatch_queue_t q = dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0);

    for (DKStageScreen *rec in records) {
        CGRect sq = rec.screenQuartz;

        dispatch_group_async(group, q, ^{
            // Primary path (macOS 14+): single-pass native ScreenCaptureKit excluding target window(s) + Dock!
            if (hasSCK) {
                CGImageRef sckImg = [DKWindowCapture copyDisplayImageForDisplayID:rec.displayID
                                                                   cropRectQuartz:sq
                                                              displayQuartzBounds:rec.fullDisplayQuartz
                                                                            scale:rec.scale
                                                               excludingWindowIDs:sckExcludes];
                if (sckImg) {
                    rec.belowImage = CFBridgingRelease(sckImg);
                    return;
                }
            }
            if (!ci) return;

            // Zero-regression fallback via CGWindowListCreateImage when SCK is unavailable or times out (>90ms)
            BOOL excluding = (primaryExcludedWID != kCGNullWindowID);
            CGImageRef belowImg = excluding
                ? ci(sq, kCGWindowListOptionOnScreenBelowWindow, primaryExcludedWID, imgOpt)
                : ci(sq, kCGWindowListOptionOnScreenOnly, kCGNullWindowID, imgOpt);
            if (belowImg) rec.belowImage = CFBridgingRelease(belowImg);

            if (excluding) {
                CGImageRef aboveImg = ci(sq, kCGWindowListOptionOnScreenAboveWindow, primaryExcludedWID, imgOpt);
                if (aboveImg) rec.aboveImage = CFBridgingRelease(aboveImg);
            }

            CGRect patch = CGRectIntersection(CGRectIntegral(dockPatchRect), sq);
            if (dockWindowID != kCGNullWindowID && !CGRectIsNull(patch) && !CGRectIsEmpty(patch)) {
                rec.patchRectQuartz = patch;
                CGRect hole = excluding ? CGRectIntersection(patch, CGRectIntegral(excludedRect)) : CGRectNull;
                rec.holeRectQuartz = (CGRectIsNull(hole) || CGRectIsEmpty(hole)) ? CGRectZero : hole;
                CGImageRef patchImg = ci(patch, kCGWindowListOptionOnScreenBelowWindow, dockWindowID, imgOpt);
                if (patchImg) rec.patchImage = CFBridgingRelease(patchImg);
            }
        });
    }

    long timedOut = dispatch_group_wait(group, dispatch_time(DISPATCH_TIME_NOW,
                                                             (int64_t)(kDKStageCaptureTimeoutSec * NSEC_PER_SEC)));
    if (timedOut != 0) return nil;
    for (DKStageScreen *rec in records) {
        if (!rec.belowImage) return nil;
        CGImageRef below = (__bridge CGImageRef)rec.belowImage;
        // A capture that is far smaller than the display means the window server refused part of it.
        if ((double)CGImageGetWidth(below) < rec.screenQuartz.size.width * 0.9) return nil;
        // The patch is an optimisation of the dock band only: drop it rather than fail the stage.
        if (!rec.patchImage) rec.patchRectQuartz = CGRectZero;
    }

    DKMinimizeStage *stage = [[DKMinimizeStage alloc] init];
    stage.screens = records;
    return stage;
}

static CALayer *DKStageImageLayer(id image, CGRect frame, CGFloat scale) {
    CALayer *layer = [CALayer layer];
    layer.frame = frame;
    layer.contents = image;
    layer.contentsScale = scale;
    layer.contentsGravity = kCAGravityResize;
    layer.magnificationFilter = kCAFilterNearest;
    layer.minificationFilter = kCAFilterNearest;
    layer.opaque = NO;
    layer.edgeAntialiasingMask = 0;
    return layer;
}

- (void)present {
    if (self.presented) return;
    self.presented = YES;

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    for (DKStageScreen *rec in self.screens) {
        NSRect frame = rec.screenFrame;
        NSPanel *panel = [[NSPanel alloc] initWithContentRect:frame
                                                    styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
                                                      backing:NSBackingStoreBuffered
                                                        defer:NO];
        panel.opaque = YES;
        panel.backgroundColor = NSColor.blackColor;
        panel.hasShadow = NO;
        panel.ignoresMouseEvents = YES;
        panel.releasedWhenClosed = NO;
        panel.hidesOnDeactivate = NO;
        panel.animationBehavior = NSWindowAnimationBehaviorNone;
        // One level under the Dock window: above every normal/floating window, below Cove's own dock
        // (kCGDockWindowLevel + 1) and the genie overlay (kCGDockWindowLevel + 12).
        panel.level = (NSWindowLevel)(CGWindowLevelForKey(kCGDockWindowLevelKey) - 1);
        panel.collectionBehavior = (NSWindowCollectionBehaviorCanJoinAllSpaces |
                                    NSWindowCollectionBehaviorStationary |
                                    NSWindowCollectionBehaviorFullScreenAuxiliary |
                                    NSWindowCollectionBehaviorIgnoresCycle);

        NSView *root = [[NSView alloc] initWithFrame:NSMakeRect(0.0, 0.0, frame.size.width, frame.size.height)];
        root.wantsLayer = YES;
        root.layer.backgroundColor = NSColor.blackColor.CGColor;
        root.layer.masksToBounds = YES;

        CGRect full = CGRectMake(0.0, 0.0, frame.size.width, frame.size.height);
        [root.layer addSublayer:DKStageImageLayer(rec.belowImage, full, rec.scale)];
        if (rec.aboveImage) {
            [root.layer addSublayer:DKStageImageLayer(rec.aboveImage, full, rec.scale)];
        }
        if (rec.patchImage && !CGRectIsEmpty(rec.patchRectQuartz)) {
            CGRect pr = [DKMinimizeStage layerRectForQuartzRect:rec.patchRectQuartz inScreenQuartz:rec.screenQuartz];
            CALayer *patch = DKStageImageLayer(rec.patchImage, pr, rec.scale);
            if (!CGRectIsEmpty(rec.holeRectQuartz)) {
                // Never paint the dock-free patch over the window that is being removed from the still.
                CGRect hole = [DKMinimizeStage layerRectForQuartzRect:rec.holeRectQuartz
                                                       inScreenQuartz:rec.patchRectQuartz];
                CAShapeLayer *mask = [CAShapeLayer layer];
                mask.frame = CGRectMake(0.0, 0.0, pr.size.width, pr.size.height);
                CGMutablePathRef path = CGPathCreateMutable();
                CGPathAddRect(path, NULL, mask.frame);
                CGPathAddRect(path, NULL, hole);
                mask.path = path;
                mask.fillRule = kCAFillRuleEvenOdd;
                CGPathRelease(path);
                patch.mask = mask;
            }
            [root.layer addSublayer:patch];
        }

        panel.contentView = root;
        rec.panel = panel;
        rec.rootView = root;
        [panel orderFrontRegardless];
    }
    [CATransaction commit];
    [CATransaction flush];
}

- (void)holdSnapshot:(CGImageRef)image atQuartzRect:(CGRect)rectQuartz {
    if (!image || !self.presented) return;
    for (DKStageScreen *rec in self.screens) {
        if (!rec.rootView) continue;
        CGRect inter = CGRectIntersection(rectQuartz, rec.screenQuartz);
        if (CGRectIsNull(inter) || CGRectIsEmpty(inter)) continue;
        // Only the display that owns most of the window hosts the hold layer.
        if (inter.size.width * inter.size.height < rectQuartz.size.width * rectQuartz.size.height * 0.5) continue;
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        CGRect lr = [DKMinimizeStage layerRectForQuartzRect:rectQuartz inScreenQuartz:rec.screenQuartz];
        CALayer *hold = DKStageImageLayer((__bridge id)image, lr, rec.scale);
        double expectedW = lr.size.width * rec.scale;
        double expectedH = lr.size.height * rec.scale;
        BOOL exactPx = (fabs((double)CGImageGetWidth(image) - expectedW) <= 2.5 &&
                        fabs((double)CGImageGetHeight(image) - expectedH) <= 2.5);
        hold.magnificationFilter = exactPx ? kCAFilterNearest : kCAFilterLinear;
        hold.minificationFilter = exactPx ? kCAFilterNearest : kCAFilterLinear;
        hold.contentsGravity = kCAGravityResize;
        [rec.rootView.layer addSublayer:hold];
        [CATransaction commit];
        [CATransaction flush];
        return;
    }
}

- (void)dismiss {
    if (!self.presented) {
        self.screens = @[];
        return;
    }
    self.presented = NO;
    for (DKStageScreen *rec in self.screens) {
        [rec.panel orderOut:nil];
        rec.panel.contentView = nil;
        rec.panel = nil;
        rec.rootView = nil;
        rec.belowImage = nil;
        rec.aboveImage = nil;
        rec.patchImage = nil;
    }
    self.screens = @[];
}

- (void)dealloc {
    // Panels must be torn down on the main thread; a stage that is still presented when it is
    // released is a programming error, but never leave a full-screen panel behind.
    NSArray<DKStageScreen *> *screens = _screens;
    if (screens.count > 0 && _presented) {
        dispatch_async(dispatch_get_main_queue(), ^{
            for (DKStageScreen *rec in screens) {
                [rec.panel orderOut:nil];
            }
        });
    }
}

@end
