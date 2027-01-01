#import <AppKit/AppKit.h>
#import <QuartzCore/QuartzCore.h>
#import <assert.h>
#import <stdio.h>
#import "DKGlassFloorView.h"
#import "DKTile.h"
#import "DKTrashMonitor.h"
#import "DKIconAppearanceMonitor.h"
#import "DKCalendarPillLayer.h"
#import "DKDockBarController.h"
#import "DKDockBarController+Private.h"
#import "DKGenieOverlayController.h"
#import "DKMinimizeStage.h"
#import "DKWindowMinimizeManager.h"
#import "CoveSwiftUI-Swift.h"

@interface DKWeatherPillLayer (TestInspection)
@property (nonatomic, strong, readonly) CALayer *standaloneIconLayer;
@property (nonatomic, strong, readonly) CATextLayer *titleLayer;
@property (nonatomic, strong, readonly) CATextLayer *subtitleLayer;
@end

@interface DKCalendarPillLayer (TestInspection)
@property (nonatomic, strong, readonly) CATextLayer *titleLayer;
@property (nonatomic, strong, readonly) CATextLayer *subtitleLayer;
@property (nonatomic, strong, readonly) CALayer *accentBarLayer;
@end

@interface DKMessagesPillLayer (TestInspection)
@property (nonatomic, strong, readonly) NSArray *slots;
@end

@interface DKMiniPlayerLayer (TestInspection)
@property (nonatomic, strong, readonly) CALayer *artworkContainer;
@property (nonatomic, strong, readonly) CALayer *marqueeClipLayer;
@property (nonatomic, strong, readonly) CATextLayer *timeLabelLayer;
@property (nonatomic, strong, readonly) CALayer *prevBgLayer;
@property (nonatomic, strong, readonly) CALayer *playBgLayer;
@property (nonatomic, strong, readonly) CALayer *nextBgLayer;
@property (nonatomic, strong, readonly) CALayer *likeBgLayer;
@end

@interface DKDockBarController (TooltipTestInspection)
@property (nonatomic, strong, readonly) DKLabelWindow *labelWindow;
- (void)dockViewMouseMovedAtScreenPoint:(NSPoint)screenPt;
@end

static NSSplitView *settingsSplitView(NSView *root) {
    if ([root isKindOfClass:NSSplitView.class]) return (NSSplitView *)root;
    for (NSView *child in root.subviews) {
        NSSplitView *split = settingsSplitView(child);
        if (split) return split;
    }
    return nil;
}

static void testSettingsFitWindow(NSWindow *window) {
    // A wide form can push both the sidebar and the last preview outside the window.
    [window setContentSize:NSMakeSize(700, 520)];
    [window orderBack:nil];
    for (NSInteger tab = 0; tab < 9; ++tab) {
        [CoveSettingsBridge.shared selectTabIndex:tab];
        [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.06]];
        NSView *root = window.contentView;
        [root layoutSubtreeIfNeeded];
        NSSplitView *split = settingsSplitView(root);
        assert(split && split.arrangedSubviews.count >= 2);
        NSRect bounds = [split convertRect:split.bounds toView:root];
        assert(NSMinX(bounds) >= -1 && NSMaxX(bounds) <= NSWidth(root.bounds) + 1);
    }
    [window orderOut:nil];
}

// Force both accessibility modes without modifying the user's display settings.
@interface DKTestTheme : DKDockThemeScene
@property (nonatomic) BOOL testReduceMotion;
@end
@implementation DKTestTheme
- (BOOL)reduceMotion { return self.testReduceMotion; }
@end

static NSUInteger inspectScene(CALayer *layer, NSMutableSet<NSString *> *paintings, BOOL still) {
    if (still) assert(layer.animationKeys.count == 0 && ![layer isKindOfClass:CAEmitterLayer.class]);
    if (layer.name && layer.contents) [paintings addObject:layer.name];
    NSUInteger count = 1;
    for (CALayer *child in layer.sublayers) count += inspectScene(child, paintings, still);
    return count;
}

static void testDockThemes(void) {
    NSArray<NSArray<NSString *> *> *art = @[
        @[@"Alps", @"Aurora", @"Chalet"], @[@"Garden", @"Blossoms", @"Monarch"],
        @[@"Sun", @"Rain", @"Express"], @[@"Sail", @"Swell", @"Surf", @"ReefFish"],
        @[@"Strata", @"Grove", @"Honey", @"CrystalBlock"]
    ];
    for (DKDockFinish finish = DKDockFinishSnow; finish <= DKDockFinishMinecraft; ++finish) {
        DKTestTheme *scene = [[DKTestTheme alloc] initWithFinish:finish];
        scene.decorated = YES;
        for (DKOrientation edge = DKOrientationBottom; edge <= DKOrientationRight; ++edge) {
            BOOL vertical = edge != DKOrientationBottom;
            CGRect floor = CGRectMake(0, 0, vertical ? 66 : 800, vertical ? 800 : 66);
            [scene layoutInBounds:floor bodyHeight:floor.size.height orientation:edge scale:2];
            assert(scene.edgeLayer.bounds.size.width == 800 && scene.edgeLayer.bounds.size.height == 66);
            assert(CGRectEqualToRect(scene.bodyLayer.bounds, floor));
            NSMutableSet<NSString *> *seen = [NSMutableSet set];
            [scene pointerMovedTo:CGPointMake(400, 33) active:YES];
            inspectScene(scene, seen, NO);
            for (NSString *name in art[finish - 1]) assert([seen containsObject:name]);
            [scene pointerMovedTo:CGPointZero active:NO];
            CALayer *landmark = scene.edgeLayer.sublayers.firstObject;
            // Magnification changes floor length continuously. Keep the original clock and scenery.
            CGRect expanded = CGRectInset(floor, vertical ? 0 : -55, vertical ? -55 : 0);
            [scene layoutInBounds:expanded bodyHeight:expanded.size.height orientation:edge scale:2];
            assert(scene.edgeLayer.sublayers.firstObject == landmark);
            scene.paused = YES;
            NSUInteger frozen = inspectScene(scene, seen, NO);
            [scene pointerMovedTo:CGPointMake(88, 44) active:YES];
            assert(scene.speed == 0 && inspectScene(scene, seen, NO) == frozen);
            scene.paused = NO;
            assert(scene.speed == 1);
        }
        scene.testReduceMotion = YES;
        [scene layoutInBounds:CGRectMake(0, 0, 400, 66) bodyHeight:83 orientation:DKOrientationBottom scale:1];
        [scene pointerMovedTo:CGPointMake(80, 20) active:YES];
        NSMutableSet *stillArt = [NSMutableSet set];
        inspectScene(scene, stillArt, YES);
        assert([stillArt containsObject:art[finish - 1].firstObject]);
        scene.decorated = NO;
        [scene layoutInBounds:CGRectMake(0, 0, 160, 54) bodyHeight:54 orientation:DKOrientationBottom scale:1];
        assert(scene.edgeLayer.sublayers.count == 0);
        inspectScene(scene, stillArt, YES);
    }
    DKTileLayer *tile = [DKTileLayer layer];
    tile.dockFinish = DKDockFinishMinecraft;
    tile.showsIndicator = YES;
    NSUInteger initial = tile.contentLayer.sublayers.count;
    [tile layoutForTileRect:CGRectMake(0, 0, 56, 56) tileInset:2 baseTileSize:56
                orientation:DKOrientationBottom darkAppearance:YES scale:2];
    tile.pixelSlotHighlighted = YES;
    assert(tile.contentLayer.sublayers.count == initial + 1);
    assert(tile.indicatorLayer.cornerRadius == 0);
    CALayer *slot = nil;
    for (CALayer *child in tile.contentLayer.sublayers) {
        if ([child.name isEqualToString:@"Block selection"]) slot = child;
    }
    assert(slot && slot.sublayers.count == 1);
    for (int frame = 0; frame < 180; ++frame) {
        CGFloat size = 68 + 12 * sin(frame * 0.1);
        [tile layoutForTileRect:CGRectMake(0, 0, size, size) tileInset:2 baseTileSize:56
                    orientation:DKOrientationBottom darkAppearance:YES scale:2];
        [slot layoutIfNeeded];
        assert(CGRectEqualToRect(slot.frame, tile.contentLayer.bounds));
        assert(CGRectEqualToRect(slot.sublayers.firstObject.frame, CGRectInset(slot.bounds, 1.5, 1.5)));
    }
    tile.dockFinish = DKDockFinishGlass;
    assert(!tile.pixelSlotHighlighted && tile.contentLayer.sublayers.count == initial);
    printf("  Dock theme artwork, orientation, hover, pause, Reduce Motion and tile cleanup passed\n");
}

int main(int argc, const char *argv[]) {
    (void)argc; (void)argv;
    @autoreleasepool {
        [NSApplication sharedApplication];
        testDockThemes();
        [NSApp setActivationPolicy:NSApplicationActivationPolicyProhibited];

        const CGRect notchedScreen = CGRectMake(0, 0, 1512, 982);
        const CGRect externalScreen = CGRectMake(1512, -98, 1920, 1080);
        assert([DKDockBarController windowBounds:CGRectMake(0, 37, 1512, 945)
                          coversFullscreenStageOnScreenQuartz:notchedScreen topSafeInset:37 menuBarHeight:24
                              isAXFullScreen:1 hasVisibleDesktopLayerOnScreen:NO]);
        assert([DKDockBarController windowBounds:externalScreen
                          coversFullscreenStageOnScreenQuartz:externalScreen topSafeInset:0 menuBarHeight:0
                              isAXFullScreen:1 hasVisibleDesktopLayerOnScreen:NO]);
        assert(![DKDockBarController windowBounds:externalScreen
                           coversFullscreenStageOnScreenQuartz:externalScreen topSafeInset:0 menuBarHeight:0
                               isAXFullScreen:0 hasVisibleDesktopLayerOnScreen:NO]);
        assert(![DKDockBarController windowBounds:CGRectMake(0, 37, 1512, 945)
                           coversFullscreenStageOnScreenQuartz:notchedScreen topSafeInset:37 menuBarHeight:24
                               isAXFullScreen:-1 hasVisibleDesktopLayerOnScreen:YES]);

        // 1. Verify native NSGlassEffectView in pure Objective-C DKGlassFloorView
        [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
        NSPanel *win = [[NSPanel alloc] initWithContentRect:NSMakeRect(-2000, -2000, 420, 74)
                                                  styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
                                                    backing:NSBackingStoreBuffered
                                                      defer:NO];
        win.opaque = NO;
        win.backgroundColor = NSColor.clearColor;
        DKGlassFloorView *glass = [[DKGlassFloorView alloc] initWithFrame:NSMakeRect(0, 0, 420, 74)];
        glass.cornerRadius = 22.0;
        win.contentView = glass;
        [win orderFrontRegardless];
        [win displayIfNeeded];
        [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.20]];
        BOOL expectedNativeGlass = NSClassFromString(@"NSGlassEffectView") != Nil;
        assert(glass.usesNativeGlassEffectView == expectedNativeGlass);
        assert(fabs(glass.cornerRadius - 22.0) < 0.01);
        {
            NSUInteger original = glass.subviews.count;
            assert(glass.dockFinish == DKDockFinishGlass);
            glass.dockFinish = DKDockFinishSnow;
            [glass layoutSubtreeIfNeeded];
            assert(glass.subviews.count == original + 1);
            NSView *overlay = glass.subviews.lastObject;
            assert([overlay hitTest:NSMakePoint(12, 12)] == nil);
            glass.dockFinish = DKDockFinishBloom;
            assert(glass.subviews.lastObject == overlay);
            assert([DKGlassFloorView grainTextureForFinish:DKDockFinishBloom] != nil);
            glass.dockFinish = DKDockFinishTide;
            assert(glass.subviews.lastObject == overlay);
            assert([DKGlassFloorView finishHidesSystemGlass:DKDockFinishBloom]);
            assert(![DKGlassFloorView finishHidesSystemGlass:DKDockFinishTide]);
            glass.dockFinish = DKDockFinishDusk;
            assert(glass.subviews.lastObject == overlay);
            assert(glass.subviews.count == original + 1);
            glass.dockFinish = DKDockFinishGlass;
            assert(glass.subviews.count == original);
        }
        [glass refreshOptics];
        if (expectedNativeGlass &&
            !NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceTransparency &&
            !NSWorkspace.sharedWorkspace.accessibilityDisplayShouldIncreaseContrast) {
            assert(glass.opticsTuned);
        }
        if (expectedNativeGlass) {
            NSView *nativeGlass = glass.subviews.firstObject;
            assert([nativeGlass respondsToSelector:NSSelectorFromString(@"style")]);
            assert([[nativeGlass valueForKey:@"style"] integerValue] == 1);
        }
        {
            DKLabelWindow *shadowProbe = [[DKLabelWindow alloc] init];
            assert(shadowProbe.hasShadow == (!expectedNativeGlass ||
                NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceTransparency));
        }
        if (!expectedNativeGlass) {
            NSUInteger materialIndex = NSNotFound;
            NSUInteger rimIndex = NSNotFound;
            NSUInteger visibleBorderRims = 0;
            for (NSUInteger i = 0; i < glass.subviews.count; ++i) {
                NSView *subview = glass.subviews[i];
                if ([subview isKindOfClass:NSVisualEffectView.class]) materialIndex = i;
                for (CALayer *layer in subview.layer.sublayers) {
                    if (!layer.hidden && layer.borderWidth >= 0.5) {
                        assert([subview hitTest:NSMakePoint(12.0, 12.0)] == nil);
                        rimIndex = i;
                        visibleBorderRims++;
                    }
                }
            }
            assert(materialIndex != NSNotFound && rimIndex != NSNotFound && rimIndex > materialIndex);
            assert(visibleBorderRims >= 2); // Exact macOS 14/15 FloorLayer _outerRimLayer + _innerRimLayer
            // Classic macOS 14/15 floor has exact FloorLayer shadow (opacity=0.25, radius=20.0); tooltip pill does not.
            assert(fabs(glass.layer.shadowOpacity - 0.25f) < 0.01f);
            assert(fabs(glass.layer.shadowRadius - 20.0) < 0.01);
            assert(glass.layer.shadowPath != NULL);
            glass.glassStyle = DKGlassStyleTooltipPill;
            assert(glass.layer.shadowOpacity == 0.0f && glass.layer.shadowPath == NULL);
            glass.glassStyle = DKGlassStyleDockFloor;
            assert(fabs(glass.layer.shadowOpacity - 0.25f) < 0.01f && glass.layer.shadowPath != NULL);
        }
        printf("  DKGlassFloorView nativeGlass=%d opticsTuned=%d\n", glass.usesNativeGlassEffectView, glass.opticsTuned);

        // 2. Verify DKTileLayer across 120 press/release & badge/progress/indicator cycles
        DKTile *tile = [[DKTile alloc] initWithKind:DKTileKindApplication];
        tile.label = @"Safari";
        tile.running = YES;
        tile.statusLabel = @"42";
        tile.progress = 0.65f;
        NSImage *calIcon = [DKTrashMonitor calendarIconForDate:NSDate.date size:256.0];
        assert(calIcon != nil && calIcon.size.width == 256.0);
        [tile.layer setIconImage:calIcon];
        tile.layer.showsIndicator = YES;
        tile.layer.activeFrontmost = YES;

        // 2b. Verify real macOS app icon extracts crisp high-res backing image (>= 256px, not blurry 64px)
        NSImage *safariIcon = [NSWorkspace.sharedWorkspace iconForFile:@"/System/Library/CoreServices/Finder.app"];
        [tile.layer setIconImage:safariIcon];
        CGImageRef extractedCG = (__bridge CGImageRef)tile.layer.imageLayer.contents;
        assert(extractedCG != NULL);
        assert(CGImageGetWidth(extractedCG) >= 256);
        assert(CGImageGetHeight(extractedCG) >= 256);

        // 2c. Verify launch bounce & attention bounce progression and smooth landing
        // CI VMs often report Reduce Motion = ON, in which case Cove (correctly) never starts bounces.
        if (!NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) {
            [tile startLaunchBounceAtMs:1000.0];
            assert([tile updateBounceAtMs:1350.0] == YES);
            assert(tile.bounceHeight > 0.99f);
            [tile requestStopBounceAtMs:1400.0];
            assert([tile updateBounceAtMs:1650.0] == YES);
            assert([tile updateBounceAtMs:1705.0] == NO);
            assert(tile.bounceHeight == 0.0f);

            [tile startAttentionBounceCritical:YES atMs:2000.0];
            assert([tile updateBounceAtMs:2250.0] == YES);
            assert(tile.bounceHeight > 0.99f); // 1st bounce peak at 250ms
            assert([tile updateBounceAtMs:2663.0] == YES);
            assert(tile.bounceHeight > 0.45f && tile.bounceHeight < 0.55f); // 2nd damped bounce peak
            [tile requestStopBounceAtMs:2700.0];
            assert([tile updateBounceAtMs:3100.0] == NO); // lands cleanly in rest phase
            assert(tile.bounceHeight == 0.0f);
        } else {
            [tile startLaunchBounceAtMs:1000.0];
            assert([tile updateBounceAtMs:1350.0] == NO); // Reduce Motion suppresses bounce entirely
            assert(tile.bounceHeight == 0.0f);
        }

        // 2c-bis. Verify Apps/Launchpad/Mission Control/Finder suppress launch bounce (0x100015048..0x10001517c)
        DKTile *appsTile = [[DKTile alloc] initWithKind:DKTileKindApplication];
        appsTile.bundleIdentifier = @"com.apple.apps.launcher";
        appsTile.path = @"/System/Applications/Apps.app";
        assert(appsTile.suppressesLaunchBounce == YES);
        assert(tile.suppressesLaunchBounce == NO);

        // 2d. Verify DKLabelWindow tooltip fits Vietnamese text without clipping
        DKLabelWindow *tooltip = [[DKLabelWindow alloc] init];
        NSString *viTitle = @"Cài đặt hệ thống";
        NSScreen *scr = NSScreen.mainScreen ?: NSScreen.screens.firstObject;
        if (scr) {
            [tooltip showLabel:viTitle
                secondaryLabel:nil
                   forTileRect:NSMakeRect(400, 10, 56, 56)
                   orientation:DKOrientationBottom
                        screen:scr];
            NSSize renderedSz = [viTitle sizeWithAttributes:@{ NSFontAttributeName: tooltip.titleField.font }];
            assert(tooltip.titleField.frame.size.width >= renderedSz.width);
            assert(tooltip.frame.size.width >= renderedSz.width + 24.0);
            [tooltip hideTooltip];
        }

        [tile.layer setIconImage:calIcon];

        for (int i = 0; i < 120; ++i) {
            DKOrientation o = (DKOrientation)(i % 3);
            BOOL dark = (i % 2 == 0);
            [tile.layer layoutForTileRect:CGRectMake(0, 0, 58, 58)
                                tileInset:2.0
                             baseTileSize:(i % 2 == 0 ? 58.0f : 28.0f)
                              orientation:o
                           darkAppearance:dark
                                    scale:2.0];
            [tile.layer setPressedDimmed:(i % 2 == 0) animated:NO];
            [tile.layer setPressScale:(i % 2 == 0 ? 1.2 : 1.0) liftFraction:(i % 2 == 0 ? 0.08 : 0.0) orientation:o];
        }
        assert(tile.layer.statusLabelLayer.hidden == NO);
        assert(tile.layer.progressLayer.hidden == NO);
        assert(tile.layer.indicatorLayer.tier == DKIndicatorTierCompact); // last iteration used 28.0f (< 33.0f)

        // 2e. Verify indicator dot stays strictly inside the Dock floor margin on small & medium tiles
        [tile.layer layoutForTileRect:CGRectMake(0, 0, 44, 44)
                            tileInset:1.0
                         baseTileSize:41.0f
                          orientation:DKOrientationBottom
                       darkAppearance:YES
                                scale:2.0];
        // distanceBottom = 7.0pt for <=47pt tiles; dot radius = 2.0pt -> |y| + 2.0 must be <= 5.0pt (2pt+ clear of floor edge)
        assert(tile.layer.indicatorLayer.position.y < 0.0 && fabs(tile.layer.indicatorLayer.position.y) <= 2.5);
        [tile.layer layoutForTileRect:CGRectMake(0, 0, 62, 62)
                            tileInset:2.0
                         baseTileSize:58.0f
                          orientation:DKOrientationBottom
                       darkAppearance:YES
                                scale:2.0];
        // distanceBottom = 10.0pt for >47pt tiles; dot center at -3.5 -> 4.5pt clear of floor edge
        assert(tile.layer.indicatorLayer.position.y < 0.0 && fabs(tile.layer.indicatorLayer.position.y) <= 4.0);

        // 3. Verify DKTrashMonitor empty -> full -> empty state transitions on isolated temp dir
        NSString *tmpTrash = [NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"dk-trash-%@", NSUUID.UUID.UUIDString]];
        [NSFileManager.defaultManager createDirectoryAtPath:tmpTrash withIntermediateDirectories:YES attributes:nil error:nil];

        DKTrashMonitor *tm = [[DKTrashMonitor alloc] initWithTrashPath:tmpTrash readSystemDockFlag:NO];
        [tm refreshNow];
        assert(!tm.isTrashFull);

        NSString *f = [tmpTrash stringByAppendingPathComponent:@"sample.txt"];
        [@"hello" writeToFile:f atomically:YES encoding:NSUTF8StringEncoding error:nil];
        [tm refreshNow];
        assert(tm.isTrashFull);

        [NSFileManager.defaultManager removeItemAtPath:f error:nil];
        [tm refreshNow];
        assert(!tm.isTrashFull);

        [NSFileManager.defaultManager removeItemAtPath:tmpTrash error:nil];

        // 4. Verify native trash icons load without crashing (light + dark, empty + full)
        NSImage *teL = [DKTrashMonitor trashIconForFull:NO darkAppearance:NO];
        NSImage *tfD = [DKTrashMonitor trashIconForFull:YES darkAppearance:YES];
        assert(teL.size.width > 0 && tfD.size.width > 0);

        // 5. Verify right-click / 2-finger context-menu freeze locks mid-scale magnification
        //    even after cursor leaves the Dock, then smoothly un-scales upon menu close.
        NSString *testDomain = [NSString stringWithFormat:@"com.dockclone.freeze-test.%@", NSUUID.UUID.UUIDString];
        DKPreferences *prefs = [[DKPreferences alloc] initWithDomain:testDomain];
        prefs.orientation = DKOrientationBottom;
        prefs.tileSize = 54.0f;
        prefs.largeSize = 96.0f;
        prefs.magnification = YES;
        prefs.autohide = NO;
        [prefs populateFallbackDefaults];
        DKDockModel *model = [[DKDockModel alloc] initWithPreferences:prefs trashMonitor:tm observeSystem:NO];
        DKDockBarController *ctrl = [[DKDockBarController alloc] initWithModel:model];
        [ctrl relayoutImmediate];

        if (scr && model.allTiles.count > 2 && !NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) {
            DKTile *targetTile = model.allTiles[1];
            NSRect winF = ctrl.dockWindow.frame;
            NSPoint tileScreenPt = NSMakePoint(winF.origin.x + NSMidX(targetTile.currentFrame),
                                               winF.origin.y + NSMidY(targetTile.currentFrame));

            // Enter hover -> starts magnification ramp
            [ctrl reconcilePointerAtScreenPoint:tileScreenPt];
            [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.06]];
            [ctrl relayoutImmediate];

            // Freeze right mid-scale (simulating 2-finger touchpad tap / right-click)
            [ctrl beginContextMenuFreezeForTile:targetTile atScreenPoint:tileScreenPt];
            assert(ctrl.isMagnificationFrozen);
            float frozenFish = ctrl.currentFishStrength;
            float frozenCenter = ctrl.currentFishCenter;
            assert(frozenFish > 0.05f);

            // Simulate pointer leaving Dock completely while menu is still open
            NSPoint farAway = NSMakePoint(scr.frame.origin.x + 10.0, NSMaxY(scr.frame) - 10.0);
            [ctrl reconcilePointerAtScreenPoint:farAway];
            [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.12]];
            [ctrl relayoutImmediate];

            // Must remain 100% frozen at exact captured scale & center!
            assert(ctrl.isMagnificationFrozen);
            assert(fabsf(ctrl.currentFishStrength - frozenFish) < 1e-4f);
            assert(fabsf(ctrl.currentFishCenter - frozenCenter) < 1e-3f);

            // Dismiss context menu -> unfreezes cleanly and begins shrinking back down
            [ctrl endContextMenuFreeze];
            assert(!ctrl.isMagnificationFrozen);
            [ctrl reconcilePointerAtScreenPoint:farAway];
            [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.35]];
            [ctrl relayoutImmediate];
            assert(ctrl.currentFishStrength < frozenFish);
            printf("  Freeze test passed: frozenFish=%.3f -> unfrozenFish=%.3f\n", frozenFish, ctrl.currentFishStrength);

            // 6. Verify universal MediaRemoteAdapter JSON parsing (including isLiked),
            //    Like button toggle, smooth spring show, directional track switch, and smooth hide!
            NSString *sampleJSON = @"{\"type\":\"data\",\"payload\":{\"playing\":true,\"isLiked\":true,\"title\":\"HOW TO BUILD A ROCKET\",\"artist\":\"Antigravity Beats\",\"album\":\"Liquid Glass\",\"bundleIdentifier\":\"com.spotify.client\",\"durationMicros\":215000000,\"elapsedTimeMicros\":12000000,\"playbackRate\":1.0}}";
            DKNowPlayingSnapshot *parsed = [DKNowPlayingMonitor snapshotFromAdapterJSONLine:sampleJSON];
            assert(parsed != nil);
            assert(parsed.playing == YES);
            assert(parsed.favorite == YES);
            assert([parsed.title isEqualToString:@"HOW TO BUILD A ROCKET"]);
            assert([parsed.artist isEqualToString:@"Antigravity Beats"]);
            assert([parsed.preferredBundleIdentifier isEqualToString:@"com.spotify.client"]);
            assert(fabs(parsed.duration - 215.0) < 0.01);

            // Initially hidden (0pt width when nothing is playing)
            assert(ctrl.miniPlayerRevealProgress < 0.01);
            assert(CGRectGetWidth(ctrl.miniPlayerCurrentFrame) < 1.0);

            // Start playback -> smoothly springs open to full inline card width
            parsed.artworkImage = calIcon;
            [ctrl.nowPlayingMonitor injectTestSnapshot:parsed direction:1];
            for (int f = 0; f < 50; ++f) {
                [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.015]];
                [ctrl relayoutImmediate];
            }
            assert(ctrl.miniPlayerRevealProgress > 0.90);
            assert(CGRectGetWidth(ctrl.miniPlayerCurrentFrame) > 100.0);
            CGFloat shownWidth = CGRectGetWidth(ctrl.miniPlayerCurrentFrame);

            // Toggle Like heart button state cleanly
            assert(ctrl.nowPlayingMonitor.currentSnapshot.favorite == YES);
            [ctrl.nowPlayingMonitor toggleFavorite];
            assert(ctrl.nowPlayingMonitor.currentSnapshot.favorite == NO);
            [ctrl.nowPlayingMonitor toggleFavorite];
            assert(ctrl.nowPlayingMonitor.currentSnapshot.favorite == YES);

            // 7. Verify Minimized Window Tile (DOCKWindowTile), non-dimming invariants,
            //    aspect-fitted thumbnail rect, and 2-pass Metal Genie offscreen render!
            assert(prefs.showHidden == NO);
            DKTile *finderTile = model.finderTile;
            assert(finderTile != nil);
            assert(finderTile.layer.dimmedForHiddenApp == NO);
            [model setPID:12345 hiddenByMinimize:YES];
            finderTile.processPID = 12345;
            [model setPID:12345 hiddenByMinimize:YES];
            assert(finderTile.layer.dimmedForHiddenApp == NO);
            [model setPID:12345 hiddenByMinimize:NO];

            CGRect wideNorm = [DKTile minimizedThumbnailNormalizedRectForSourceSize:CGSizeMake(1600, 900)];
            assert(wideNorm.size.width > wideNorm.size.height);
            assert(wideNorm.origin.x >= 0.0 && wideNorm.origin.y >= 0.0);
            assert(CGRectGetMaxX(wideNorm) <= 1.0 && CGRectGetMaxY(wideNorm) <= 1.0);

            DKTile *minTile = [model addOrUpdateMinimizedWindowTileWithWindowID:99991
                                                                       ownerPID:1
                                                               bundleIdentifier:@"com.apple.finder"
                                                                          title:@"Documents"
                                                                      thumbnail:calIcon
                                                                        appIcon:calIcon
                                                           hiddenWhileAnimating:YES
                                                                       animated:NO];
            assert(minTile != nil && minTile.kind == DKTileKindMinimizedWindow);
            assert(minTile.icon != nil && minTile.icon.size.width >= 200.0);
            assert(minTile.layer.imageLayer.opacity < 0.01f);
            minTile.minimizeRevealOpacity = 0.55f;
            assert(fabsf(minTile.layer.imageLayer.opacity - 0.55f) < 0.01f);
            minTile.minimizeRevealOpacity = 1.0f;
            assert(fabsf(minTile.layer.imageLayer.opacity - 1.0f) < 0.01f);
            assert([model minimizedWindowTileForWindowID:99991] == minTile);
            assert([model removeMinimizedWindowTileWithWindowID:99991 animated:NO] == YES);
            assert([model minimizedWindowTileForWindowID:99991] == nil);

            DKGenieOverlayController *genie = [[DKGenieOverlayController alloc] init];
            NSRect calR = NSMakeRect(0, 0, 256, 256);
            CGImageRef calCG = [calIcon CGImageForProposedRect:&calR context:nil hints:nil];
            assert(calCG != NULL);
            NSImage *genieFrame = [genie renderDebugFrameWithWindowImage:calCG
                                                           srcRectQuartz:CGRectMake(200, 120, 640, 420)
                                                           dstRectQuartz:CGRectMake(920, 820, 56, 56)
                                                               direction:DKMinimizeDirectionBottom
                                                                  effect:DKMinimizeEffectGenie
                                                                progress:0.45f
                                                              canvasRect:CGRectMake(0, 0, 1280, 900)
                                                                   scale:1.0];
            assert(genieFrame != nil && genieFrame.size.width > 1000.0);
            printf("  Genie Metal offscreen render + DOCKWindowTile test passed (%.0fx%.0f)\n",
                   genieFrame.size.width, genieFrame.size.height);

            // Switch track smoothly -> stays open & updates metadata
            DKNowPlayingSnapshot *track2 = [parsed copy];
            track2.title = @"Starlight Symphony (Extended Mix)";
            track2.artist = @"macOS 27 Orchestra";
            [ctrl.nowPlayingMonitor injectTestSnapshot:track2 direction:1];
            for (int f = 0; f < 15; ++f) {
                [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.015]];
                [ctrl relayoutImmediate];
            }
            assert(ctrl.miniPlayerRevealProgress > 0.92);
            assert([ctrl.miniPlayerLayer.snapshot.title isEqualToString:@"Starlight Symphony (Extended Mix)"]);

            // Pause playback -> MUST STAY VISIBLE (never hide on pause!)
            DKNowPlayingSnapshot *pausedTrack = [track2 copy];
            pausedTrack.playing = NO;
            pausedTrack.playbackRate = 0.0;
            [ctrl.nowPlayingMonitor injectTestSnapshot:pausedTrack direction:1];
            for (int f = 0; f < 30; ++f) {
                [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.016]];
                [ctrl relayoutImmediate];
            }
            assert(ctrl.miniPlayerRevealProgress > 0.92);
            assert(CGRectGetWidth(ctrl.miniPlayerCurrentFrame) > 150.0);

            // Brief transient nil gap during track skip (0.3s < 2.8s grace) -> MUST STAY VISIBLE & smooth-switch!
            [ctrl.nowPlayingMonitor injectTestSnapshot:nil direction:1];
            for (int f = 0; f < 18; ++f) {
                [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.016]];
                [ctrl relayoutImmediate];
            }
            assert(ctrl.miniPlayerRevealProgress > 0.92);

            DKNowPlayingSnapshot *track3 = [track2 copy];
            track3.title = @"Midnight Liquid Glass";
            track3.playing = YES;
            track3.playbackRate = 1.0;
            [ctrl.nowPlayingMonitor injectTestSnapshot:track3 direction:1];
            for (int f = 0; f < 15; ++f) {
                [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.016]];
                [ctrl relayoutImmediate];
            }
            assert(ctrl.miniPlayerRevealProgress > 0.92);
            assert([ctrl.miniPlayerLayer.snapshot.title isEqualToString:@"Midnight Liquid Glass"]);

            // Genuine empty session past grace delay -> smoothly collapses back to 0pt
            ctrl.miniPlayerEmptyGraceDelay = 0.25;
            [ctrl.nowPlayingMonitor injectTestSnapshot:nil direction:1];
            for (int f = 0; f < 75; ++f) {
                [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.016]];
                [ctrl relayoutImmediate];
            }
            assert(ctrl.miniPlayerRevealProgress < 0.05);
            assert(CGRectGetWidth(ctrl.miniPlayerCurrentFrame) < 1.0);
            printf("  MiniPlayer lifecycle test passed: hidden(0pt) -> shown(%.1fpt) -> paused(kept) -> gap-switched(no-flicker) -> collapsed(%.3f)\n",
                   shownWidth, ctrl.miniPlayerRevealProgress);

            // 8. Verify inline Messages unread avatars pill lifecycle (expand, hit-test, collapse)
            DKTileRecord *msgRec = [[DKTileRecord alloc] init];
            msgRec.kind = DKTileKindApplication;
            msgRec.path = @"/System/Applications/Messages.app";
            msgRec.bundleIdentifier = @"com.apple.MobileSMS";
            msgRec.label = @"Messages";
            NSMutableArray<DKTileRecord *> *withMsg = [prefs.persistentApps mutableCopy];
            [withMsg insertObject:msgRec atIndex:0];
            prefs.persistentApps = withMsg;
            [model rebuildFromPreferences];
            [ctrl relayoutImmediate];

            assert(ctrl.messagesPillRevealProgress < 0.01);
            [ctrl.messagesMonitor injectTestThreads:[DKMessagesMonitor samplePreviewThreads]];
            for (int f = 0; f < 50; ++f) {
                [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.015]];
                [ctrl relayoutImmediate];
            }
            assert(ctrl.messagesPillRevealProgress > 0.90);
            assert(CGRectGetWidth(ctrl.messagesPillCurrentFrame) > 80.0);
            CGRect av0 = [ctrl.messagesPillLayer avatarFrameInSuperlayerForIndex:0];
            assert(!CGRectIsEmpty(av0));
            CGPoint av0Local = CGPointMake(CGRectGetMidX(av0) - ctrl.messagesPillLayer.frame.origin.x,
                                           CGRectGetMidY(av0) - ctrl.messagesPillLayer.frame.origin.y);
            assert([ctrl.messagesPillLayer avatarIndexAtLocalPoint:av0Local] == 0);
            [ctrl.messagesMonitor injectTestThreads:@[]];
            for (int f = 0; f < 50; ++f) {
                [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.015]];
                [ctrl relayoutImmediate];
            }
            assert(ctrl.messagesPillRevealProgress < 0.05);
            printf("  Messages unread avatars pill test passed\n");

            // 9. Verify multi-rigid DKLayoutSolve: BOTH Messages pill AND Mini Player stay 100% rigid (0pt stretch!)
            //    even when hovering right next to either widget at peak magnification!
            DKNowPlayingSnapshot *rigidSnap = [parsed copy];
            rigidSnap.playing = YES;
            [ctrl.nowPlayingMonitor injectTestSnapshot:rigidSnap direction:1];
            [ctrl.messagesMonitor injectTestThreads:[DKMessagesMonitor samplePreviewThreads]];
            for (int f = 0; f < 55; ++f) {
                [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.015]];
                [ctrl relayoutImmediate];
            }
            CGFloat mpWidthUnmag = CGRectGetWidth(ctrl.miniPlayerCurrentFrame);
            CGFloat msgWidthUnmag = CGRectGetWidth(ctrl.messagesPillCurrentFrame);
            assert(mpWidthUnmag > 120.0 && msgWidthUnmag > 90.0);

            // Hover tile adjacent to Mini Player -> Mini Player width MUST NOT stretch!
            NSPoint nearMP = NSMakePoint(ctrl.dockWindow.frame.origin.x + CGRectGetMinX(ctrl.miniPlayerCurrentFrame) - 18.0,
                                         ctrl.dockWindow.frame.origin.y + CGRectGetMidY(ctrl.miniPlayerCurrentFrame));
            [ctrl reconcilePointerAtScreenPoint:nearMP];
            for (int f = 0; f < 25; ++f) {
                [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.016]];
                [ctrl relayoutImmediate];
            }
            CGFloat mpWidthMag = CGRectGetWidth(ctrl.miniPlayerCurrentFrame);
            assert(fabs(mpWidthMag - mpWidthUnmag) < 1.5);
            [ctrl.nowPlayingMonitor injectTestSnapshot:nil direction:1];
            [ctrl.messagesMonitor injectTestThreads:@[]];
            printf("  Multi-rigid hover lock test passed: MP unmag=%.1fpt vs mag=%.1fpt\n", mpWidthUnmag, mpWidthMag);

            // 10. Verify SwiftUI Settings & Onboarding bridges across all 9 tabs & steps
            NSWindow *sWin = [CoveSettingsBridge.shared createForTestingWithDockController:ctrl];
            assert(sWin != nil);
            assert(sWin.titlebarAppearsTransparent == NO);
            assert(sWin.toolbarStyle == NSWindowToolbarStyleUnified);
            testSettingsFitWindow(sWin);
            NSWindow *oWin = [CoveOnboardingBridge.shared createForTestingWithDockController:ctrl];
            assert(oWin != nil);
            assert(oWin.isMovable == YES);
            assert(oWin.isMovableByWindowBackground == YES);
            assert(oWin.contentView.mouseDownCanMoveWindow == YES);
            [CoveOnboardingBridge.shared jumpToStepForTesting:-1]; // Pure B&W Welcome aurora beat
            for (NSInteger step = 0; step < 5; ++step) {
                [CoveOnboardingBridge.shared jumpToStepForTesting:step];
            }
            // Verify integrated ZApps launcher tile placement beside Finder + toggle preference
            [model ensureAppsLauncherTileBesideFinder];
            assert(model.allTiles.count >= 2);
            assert(model.allTiles[0].isFinder == YES);
            NSString *besideFinderBID = model.allTiles[1].bundleIdentifier ?: @"";
            assert([besideFinderBID isEqualToString:@"com.apple.apps.launcher"] ||
                   [besideFinderBID isEqualToString:@"com.apple.launchpad.launcher"]);
            assert(ctrl.zappsController != nil);
            printf("  SwiftUI Settings (9 tabs), Onboarding (B&W Welcome + 5 draggable steps incl. ZApps) & ZApps beside Finder test passed\n");

            // 11. Verify Hover Window Preview (Live Exposé strip) lifecycle & pointer bridge
            NSScreen *sc = NSScreen.mainScreen ?: NSScreen.screens.firstObject;
            DKTile *appTile = model.allTiles.firstObject;
            assert(appTile != nil && sc != nil);
            NSRect tileScr = NSOffsetRect(appTile.currentFrame, ctrl.dockWindow.frame.origin.x, ctrl.dockWindow.frame.origin.y);
            DKPreviewWindowInfo *w1 = [[DKPreviewWindowInfo alloc] init];
            w1.windowID = 9001;
            w1.ownerPID = NSProcessInfo.processInfo.processIdentifier;
            w1.title = @"Design Spec.pdf";
            w1.appName = appTile.label ?: @"Preview";
            w1.appIcon = appTile.icon;
            DKPreviewWindowInfo *w2 = [[DKPreviewWindowInfo alloc] init];
            w2.windowID = 9002;
            w2.ownerPID = NSProcessInfo.processInfo.processIdentifier;
            w2.title = @"Release Notes";
            w2.appName = appTile.label ?: @"Preview";
            w2.appIcon = appTile.icon;
            w2.minimized = YES;

            [ctrl.windowPreviewController showPreviewForTile:appTile
                                            anchorScreenRect:tileScr
                                                 orientation:DKOrientationBottom
                                                      screen:sc
                                                     windows:@[w1, w2]];
            assert(ctrl.windowPreviewController.isVisible == YES);
            assert(ctrl.windowPreviewController.displayedCardCount == 2);
            NSRect prevFrame = ctrl.windowPreviewController.panelFrame;
            assert(prevFrame.size.width > 400.0 && prevFrame.size.height > 140.0);
            NSPoint bridgeMid = NSMakePoint(NSMidX(prevFrame), NSMinY(prevFrame) - 4.0);
            assert([ctrl.windowPreviewController containsOrBridgesScreenPoint:bridgeMid] == YES);
            [ctrl.windowPreviewController dismissAnimated:NO];
            assert(ctrl.windowPreviewController.isVisible == NO);
            printf("  Hover Window Preview Exposé strip test passed (2 cards, %.0fx%.0fpt)\n", prevFrame.size.width, prevFrame.size.height);

            // 12. Verify Transient Drop Shelf lifecycle (empty -> add + dedupe -> remove -> auto-vanish)
            NSString *shelfTmp = [NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"cove-shelf-%@", NSUUID.UUID.UUIDString]];
            [NSFileManager.defaultManager createDirectoryAtPath:shelfTmp withIntermediateDirectories:YES attributes:nil error:nil];
            NSURL *f1 = [NSURL fileURLWithPath:[shelfTmp stringByAppendingPathComponent:@"photo.png"]];
            NSURL *f2 = [NSURL fileURLWithPath:[shelfTmp stringByAppendingPathComponent:@"spec.pdf"]];
            [@"png" writeToURL:f1 atomically:YES encoding:NSUTF8StringEncoding error:nil];
            [@"pdf" writeToURL:f2 atomically:YES encoding:NSUTF8StringEncoding error:nil];

            [ctrl.dropShelfController presentEmptyDropZone];
            assert(ctrl.dropShelfController.isVisible == YES);
            assert(ctrl.dropShelfController.itemCount == 0);
            [ctrl.dropShelfController addFileURLs:@[f1, f2, f1]]; // duplicate f1 ignored
            assert(ctrl.dropShelfController.itemCount == 2);
            [ctrl.dropShelfController removeFileURL:f1];
            assert(ctrl.dropShelfController.itemCount == 1);
            [ctrl.dropShelfController removeFileURL:f2];
            assert(ctrl.dropShelfController.itemCount == 0);
            assert(ctrl.dropShelfController.isVisible == NO);
            [NSFileManager.defaultManager removeItemAtPath:shelfTmp error:nil];
            printf("  Transient Drop Shelf lifecycle test passed (empty -> 2 items -> dedupe -> auto-vanish)\n");

            // 13. Verify 1:1 Smart Stack Fan & Grid hover-open -> pin -> dismiss
            NSString *stackTmp = [NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"cove-stack-%@", NSUUID.UUID.UUIDString]];
            [NSFileManager.defaultManager createDirectoryAtPath:stackTmp withIntermediateDirectories:YES attributes:nil error:nil];
            for (int k = 1; k <= 4; ++k) {
                NSURL *u = [NSURL fileURLWithPath:[stackTmp stringByAppendingPathComponent:[NSString stringWithFormat:@"item%d.txt", k]]];
                [@"hello" writeToURL:u atomically:YES encoding:NSUTF8StringEncoding error:nil];
            }
            DKTileRecord *dirRec = [[DKTileRecord alloc] init];
            dirRec.kind = DKTileKindFolder;
            dirRec.path = stackTmp;
            dirRec.label = @"Downloads";
            dirRec.showAs = DKStackShowAsFan;
            DKTile *dirTile = [DKTile tileFromRecord:dirRec];
            [ctrl.stackController openStackForTile:dirTile
                                  anchorScreenRect:NSMakeRect(NSMaxX(sc.visibleFrame) - 120.0, sc.visibleFrame.origin.y + 8.0, 56.0, 56.0)
                                       orientation:DKOrientationBottom
                                            screen:sc
                                     pinnedByClick:NO];
            assert(ctrl.stackController.isExpanded == YES);
            assert(ctrl.stackController.openedByHover == YES);
            [ctrl.stackController pinActiveStack];
            assert(ctrl.stackController.openedByHover == NO);
            assert(ctrl.stackController.panelFrame.size.height > 200.0);
            [ctrl.stackController dismissAnimated:NO];
            assert(ctrl.stackController.isExpanded == NO);

            dirTile.showAs = DKStackShowAsGrid;
            [ctrl.stackController openStackForTile:dirTile
                                  anchorScreenRect:NSMakeRect(NSMaxX(sc.visibleFrame) - 120.0, sc.visibleFrame.origin.y + 8.0, 56.0, 56.0)
                                       orientation:DKOrientationBottom
                                            screen:sc
                                     pinnedByClick:YES];
            assert(ctrl.stackController.isExpanded == YES);
            assert(ctrl.stackController.panelFrame.size.width >= 300.0);
            [ctrl.stackController dismissAnimated:NO];
            [NSFileManager.defaultManager removeItemAtPath:stackTmp error:nil];
            printf("  Smart Stack 1:1 Fan & Grid hover/pin lifecycle test passed\n");

            // 14. Verify Auto-Hide Dock ON/OFF toggle + popup guard
            [ctrl setAutoHideEnabled:YES];
            assert(prefs.autohide == YES);
            [ctrl toggleAutoHide];
            assert(prefs.autohide == NO);
            [ctrl setAutoHideEnabled:YES];
            assert(prefs.autohide == YES);
            [ctrl setAutoHideEnabled:NO];
            assert(prefs.autohide == NO);
            printf("  Auto-Hide Dock ON/OFF lifecycle test passed\n");

            // 15. Verify Dock & Fan click-through so transparent host margins NEVER steal clicks from other apps
            [ctrl relayoutImmediate];
            NSRect dockWinF = ctrl.dockWindow.frame;
            NSRect dockHitF = [ctrl dockInteractiveScreenRect];
            assert(dockWinF.size.height > dockHitF.size.height + 60.0);

            // Pointer in the transparent zone ABOVE the visible Dock glass (e.g. Qishui/Safari bottom bar!)
            NSPoint aboveGlass = NSMakePoint(NSMidX(dockHitF), NSMaxY(dockHitF) + 45.0);
            assert(NSPointInRect(aboveGlass, dockWinF));
            [ctrl syncDockWindowMouseCaptureForScreenPoint:aboveGlass];
            assert(ctrl.dockWindow.ignoresMouseEvents == YES);

            // Pointer beside the Dock glass (left edge of dockWindow outside floorFrame)
            NSPoint leftOfGlass = NSMakePoint(NSMinX(dockHitF) - 24.0, NSMidY(dockHitF));
            [ctrl syncDockWindowMouseCaptureForScreenPoint:leftOfGlass];
            assert(ctrl.dockWindow.ignoresMouseEvents == YES);

            // Pointer ON the visible Dock glass -> immediately captures clicks
            NSPoint insideGlass = NSMakePoint(NSMidX(dockHitF), NSMidY(dockHitF));
            [ctrl syncDockWindowMouseCaptureForScreenPoint:insideGlass];
            assert(ctrl.dockWindow.ignoresMouseEvents == NO);

            // Even while magnification is frozen (Fan/Preview/ContextMenu), moving above glass restores click-through!
            [ctrl beginContextMenuFreezeForTile:nil atScreenPoint:insideGlass];
            // Context menu itself holds capture until closed, then exiting restores passthrough immediately
            [ctrl endContextMenuFreeze];
            [ctrl syncDockWindowMouseCaptureForScreenPoint:aboveGlass];
            assert(ctrl.dockWindow.ignoresMouseEvents == YES);

            // Fan panel empty sky MUST pass clicks through (ignoresMouseEvents == YES)
            NSString *fanClickTmp = [NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"cove-fan-pt-%@", NSUUID.UUID.UUIDString]];
            [NSFileManager.defaultManager createDirectoryAtPath:fanClickTmp withIntermediateDirectories:YES attributes:nil error:nil];
            [@"a" writeToFile:[fanClickTmp stringByAppendingPathComponent:@"doc.txt"] atomically:YES encoding:NSUTF8StringEncoding error:nil];
            DKTileRecord *fanRec = [[DKTileRecord alloc] init];
            fanRec.kind = DKTileKindFolder;
            fanRec.path = fanClickTmp;
            fanRec.label = @"TestFan";
            fanRec.showAs = DKStackShowAsFan;
            DKTile *fanTile = [DKTile tileFromRecord:fanRec];
            [ctrl.stackController openStackForTile:fanTile
                                  anchorScreenRect:NSMakeRect(NSMaxX(sc.visibleFrame) - 120.0, sc.visibleFrame.origin.y + 8.0, 56.0, 56.0)
                                       orientation:DKOrientationBottom
                                            screen:sc
                                     pinnedByClick:YES];
            NSRect fanPF = ctrl.stackController.panelFrame;
            // Top-left empty corner of the Fan bounding panel must be click-through!
            [ctrl.stackController updateFanMousePassthroughAtScreenPoint:NSMakePoint(NSMinX(fanPF) + 8.0, NSMaxY(fanPF) - 8.0)];
            assert(ctrl.stackController.panelIgnoresMouseEvents == YES);
            [ctrl.stackController dismissAnimated:NO];
            [NSFileManager.defaultManager removeItemAtPath:fanClickTmp error:nil];
            printf("  Dock & Fan click-through passthrough test passed (winH=%.0fpt, interactiveH=%.0fpt)\n",
                   dockWinF.size.height, dockHitF.size.height);

            // 16. Verify multi-window 1px outer-corner off-screen parking geometry (single + dual monitors)
            CGRect sampleWin = CGRectMake(200.0, 120.0, 900.0, 620.0);
            NSArray<NSValue *> *singleMon = @[ [NSValue valueWithRect:NSMakeRect(0.0, 0.0, 1680.0, 1050.0)] ];
            CGPoint parkSingle = [DKWindowMinimizeManager computeOffscreenParkPointForWindowRect:sampleWin screensQuartz:singleMon];
            assert(fabs(parkSingle.x - 1679.0) < 0.5);
            assert(fabs(parkSingle.y - 1049.0) < 0.5);

            // Dual horizontal displays: must park off the OUTER right edge of Display 2 (NEVER spilling onto Display 2!)
            NSArray<NSValue *> *dualHoriz = @[
                [NSValue valueWithRect:NSMakeRect(0.0, 0.0, 1680.0, 1050.0)],
                [NSValue valueWithRect:NSMakeRect(1680.0, 0.0, 2560.0, 1440.0)],
            ];
            CGPoint parkDual = [DKWindowMinimizeManager computeOffscreenParkPointForWindowRect:sampleWin screensQuartz:dualHoriz];
            assert(fabs(parkDual.x - 4239.0) < 0.5);
            assert(fabs(parkDual.y - 1439.0) < 0.5);
            printf("  Multi-window off-screen parking geometry test passed (single=(%.0f,%.0f), dual=(%.0f,%.0f))\n",
                   parkSingle.x, parkSingle.y, parkDual.x, parkDual.y);

            // 17. Verify App Groups (Glass Grid 9/page paging + Radial Arc click-through) & Festive Finder icon
            NSMutableArray<DKTileRecord *> *grpApps = [NSMutableArray array];
            NSArray<NSString *> *sysApps = @[
                @"/System/Applications/Notes.app",
                @"/System/Applications/Calendar.app",
                @"/System/Applications/Reminders.app",
                @"/System/Applications/Mail.app",
                @"/System/Applications/Photos.app",
                @"/System/Applications/Maps.app",
                @"/System/Applications/Music.app",
                @"/System/Applications/TextEdit.app",
                @"/System/Applications/Calculator.app",
                @"/System/Applications/Preview.app",
                @"/System/Applications/Safari.app",
            ];
            for (NSString *sp in sysApps) {
                DKTileRecord *ar = [[DKTileRecord alloc] init];
                ar.kind = DKTileKindApplication;
                ar.path = sp;
                ar.label = [[sp lastPathComponent] stringByDeletingPathExtension];
                [grpApps addObject:ar];
            }
            DKTile *grpTile = [model createAppGroupNamed:@"Productivity" withApps:grpApps atPinnedIndex:0 style:DKAppGroupOpenStyleDefault];
            assert(grpTile != nil && grpTile.icon != nil && grpTile.icon.size.width > 10.0);
            [ctrl relayoutImmediate];
            NSRect grpScr = NSOffsetRect(grpTile.currentFrame, ctrl.dockWindow.frame.origin.x, ctrl.dockWindow.frame.origin.y);

            // Hovering an App Group tile must immediately dismiss lingering hover previews and display
            // the group's custom name in Cove's Liquid Glass tooltip, updating live when renamed.
            [ctrl.windowPreviewController showPreviewForTile:appTile
                                            anchorScreenRect:tileScr
                                                 orientation:DKOrientationBottom
                                                      screen:sc
                                                     windows:@[w1]];
            assert(ctrl.windowPreviewController.isVisible == YES);
            NSPoint grpCenter = NSMakePoint(NSMidX(grpScr), NSMidY(grpScr));
            [ctrl dockViewMouseMovedAtScreenPoint:grpCenter];
            assert(ctrl.windowPreviewController.isVisible == NO);
            assert(ctrl.labelWindow.isVisible == YES);
            assert([ctrl.labelWindow.titleField.stringValue isEqualToString:@"Productivity"]);

            assert([model renameGroupTile:grpTile toName:@"Creative Studio"] == YES);
            assert([grpTile.label isEqualToString:@"Creative Studio"]);
            assert([ctrl.labelWindow.titleField.stringValue isEqualToString:@"Creative Studio"]);
            DKTileRecord *renamedRec = [grpTile toRecord];
            assert([renamedRec.label isEqualToString:@"Creative Studio"]);
            [ctrl.labelWindow hideTooltip];

            // Style 1: Glass Grid (11 apps -> 2 pages of 9 + 2, ALWAYS fixed iOS 3x3 Liquid Glass squircle!)
            [ctrl.appGroupController openGroupTile:grpTile
                                  anchorScreenRect:grpScr
                                       orientation:DKOrientationBottom
                                            screen:sc
                                      defaultStyle:DKAppGroupOpenStyleGlassGrid];
            assert(ctrl.appGroupController.isExpanded == YES);
            assert(ctrl.appGroupController.activeStyle == DKAppGroupOpenStyleGlassGrid);
            assert(ctrl.appGroupController.totalPages == 2);
            assert(ctrl.appGroupController.currentPage == 0);
            NSRect gridPF = ctrl.appGroupController.panelFrame;
            assert(fabs(gridPF.size.width - gridPF.size.height) < 28.0);
            // Verify Cove's native Liquid Glass tooltip window sits above App Group overlay & fires on hover
            DKLabelWindow *tipProbe = [[DKLabelWindow alloc] init];
            assert(tipProbe.level > kCGDockWindowLevel + 4);
            assert(ctrl.appGroupController.onHoverTooltip != nil);
            ctrl.appGroupController.onHoverTooltip(@"Notes", NSMakeRect(NSMinX(gridPF) + 20.0, NSMaxY(gridPF) - 80.0, 74.0, 74.0), sc);
            ctrl.appGroupController.onHoverTooltip(nil, NSZeroRect, nil);
            // Flipping to Page 2 (only 2 apps!) MUST keep exact same fixed 3x3 Liquid Glass frame!
            [ctrl.appGroupController goToPage:1 animated:NO];
            assert(ctrl.appGroupController.currentPage == 1);
            assert(NSEqualRects(ctrl.appGroupController.panelFrame, gridPF));
            [ctrl.appGroupController dismissAnimated:NO];
            assert(ctrl.appGroupController.isExpanded == NO);

            // Even a brand-new 1-app group MUST open at the full 3x3 square Liquid Glass grid!
            DKTile *singleAppGrp = [model createAppGroupNamed:@"Solo" withApps:@[grpApps.firstObject] atPinnedIndex:0 style:DKAppGroupOpenStyleGlassGrid];
            assert(singleAppGrp != nil);
            [ctrl relayoutImmediate];
            if (ctrl.floorView.usesNativeGlassEffectView) {
                assert(singleAppGrp.usesExternalLiquidGlass == YES);
                assert(ctrl.messagesPillLayer.usesExternalLiquidGlass == YES);
                assert(ctrl.miniPlayerLayer.usesExternalLiquidGlass == YES);
            }
            [ctrl.appGroupController openGroupTile:singleAppGrp
                                  anchorScreenRect:grpScr
                                       orientation:DKOrientationBottom
                                            screen:sc
                                      defaultStyle:DKAppGroupOpenStyleGlassGrid];
            NSRect soloPF = ctrl.appGroupController.panelFrame;
            assert(fabs(soloPF.size.width - gridPF.size.width) < 1.0);
            assert(fabs(soloPF.size.width - soloPF.size.height) < 1.0);
            [ctrl.appGroupController dismissAnimated:NO];
            assert([model removeTile:singleAppGrp]);

            // Style 2: Radial Arc (curved fan + empty sky click-through)
            [ctrl.appGroupController openGroupTile:grpTile
                                  anchorScreenRect:grpScr
                                       orientation:DKOrientationBottom
                                            screen:sc
                                      defaultStyle:DKAppGroupOpenStyleRadialArc];
            assert(ctrl.appGroupController.isExpanded == YES);
            assert(ctrl.appGroupController.activeStyle == DKAppGroupOpenStyleRadialArc);
            NSRect arcPF = ctrl.appGroupController.panelFrame;
            [ctrl.appGroupController updateRadialMousePassthroughAtScreenPoint:NSMakePoint(NSMinX(arcPF) + 4.0, NSMaxY(arcPF) - 4.0)];
            assert(ctrl.appGroupController.panelIgnoresMouseEvents == YES);
            [ctrl.appGroupController dismissAnimated:NO];
            assert([model removeTile:grpTile]);

            // Festive Finder icon renders crisp Santa hat & scarf + toggles cleanly
            NSImage *baseFinder = [NSWorkspace.sharedWorkspace iconForFile:@"/System/Library/CoreServices/Finder.app"];
            NSImage *festiveImg = [DKTile renderFestiveFinderIconFromBase:baseFinder];
            assert(festiveImg != nil && festiveImg.size.width >= 200.0);
            assert(model.finderTile.festiveFinderEnabled == YES);
            prefs.festiveFinderIcon = NO;
            [ctrl actionsDidChangeDockPreferences:ctrl.actions];
            assert(model.finderTile.festiveFinderEnabled == NO);
            prefs.festiveFinderIcon = YES;
            [ctrl actionsDidChangeDockPreferences:ctrl.actions];
            assert(model.finderTile.festiveFinderEnabled == YES);
            printf("  App Groups (Glass Grid 9/page + Radial Arc click-through) & Festive Finder tests passed\n");

            // 18. Verify Dock.app 1:1 press-and-hold (popup-delay = 0.50s) menu timer + drag cancellation + live CGSEventIsAppUnresponsive
            assert(fabs([ctrl menuPopupInterval] - 0.50) < 0.01);
            assert([ctrl hasPendingLongPressMenuTimer] == NO);
            DKTile *holdTarget = model.allTiles.firstObject;
            assert(holdTarget != nil && !CGRectIsEmpty(holdTarget.currentFrame));
            NSPoint localMid = NSMakePoint(CGRectGetMidX(holdTarget.currentFrame), CGRectGetMidY(holdTarget.currentFrame));
            NSEvent *downEv = [NSEvent mouseEventWithType:NSEventTypeLeftMouseDown
                                                 location:localMid
                                            modifierFlags:0
                                                timestamp:CACurrentMediaTime()
                                             windowNumber:ctrl.dockWindow.windowNumber
                                                  context:nil
                                              eventNumber:1
                                               clickCount:1
                                                 pressure:1.0];
            [ctrl.dockWindow.contentView mouseDown:downEv];
            assert([ctrl hasPendingLongPressMenuTimer] == YES);
            // Dragging > 5pt (Dock.app Chebyshev threshold) cancels hold-menu timer immediately
            NSEvent *dragEv = [NSEvent mouseEventWithType:NSEventTypeLeftMouseDragged
                                                 location:NSMakePoint(localMid.x + 8.0, localMid.y)
                                            modifierFlags:0
                                                timestamp:CACurrentMediaTime() + 0.05
                                             windowNumber:ctrl.dockWindow.windowNumber
                                                  context:nil
                                              eventNumber:2
                                               clickCount:1
                                                 pressure:1.0];
            [ctrl.dockWindow.contentView mouseDragged:dragEv];
            assert([ctrl hasPendingLongPressMenuTimer] == NO);
            NSEvent *upEv = [NSEvent mouseEventWithType:NSEventTypeLeftMouseUp
                                               location:NSMakePoint(localMid.x + 8.0, localMid.y)
                                          modifierFlags:0
                                              timestamp:CACurrentMediaTime() + 0.08
                                           windowNumber:ctrl.dockWindow.windowNumber
                                                context:nil
                                            eventNumber:3
                                             clickCount:1
                                               pressure:0.0];
            [ctrl.dockWindow.contentView mouseUp:upEv];
            assert([ctrl hasPendingLongPressMenuTimer] == NO);

            // Live CGSEventIsAppUnresponsive probe on responsive current process must return NO safely
            assert([DKSystemObserver isProcessUnresponsiveForPID:NSProcessInfo.processInfo.processIdentifier] == NO);
            printf("  Long-press hold menu (0.50s / 5pt drag cancel) & CGSEventIsAppUnresponsive probe test passed\n");

            // 19. Verify #3 live AXProgressValue sync, #4 minimized summaries delegate, and #6 App Group drag/drop callbacks
            DKTile *progTile = nil;
            for (DKTile *t in model.allTiles) {
                if (t.kind == DKTileKindApplication && t.bundleIdentifier.length > 0) {
                    progTile = t;
                    break;
                }
            }
            assert(progTile != nil);
            [ctrl systemObserver:ctrl.systemObserver
                didUpdateProgressByBundleID:@{ progTile.bundleIdentifier: @(0.42f) }
                                    byTitle:@{}];
            assert(fabsf(progTile.progress - 0.42f) < 0.01f);
            assert(progTile.layer.progressLayer.hidden == NO);
            // Completion (>= 1.0) and invalid/NaN values must hide progress cleanly
            [ctrl systemObserver:ctrl.systemObserver
                didUpdateProgressByBundleID:@{ progTile.bundleIdentifier: @(1.0f) }
                                    byTitle:@{}];
            assert(progTile.progress < 0.0f);
            assert(progTile.layer.progressLayer.hidden == YES);
            [ctrl systemObserver:ctrl.systemObserver
                didUpdateProgressByBundleID:@{ progTile.bundleIdentifier: @(NAN) }
                                    byTitle:@{}];
            assert(progTile.progress < 0.0f);
            assert(progTile.layer.progressLayer.hidden == YES);
            [ctrl systemObserver:ctrl.systemObserver
                didUpdateProgressByBundleID:@{}
                                    byTitle:@{}];
            assert([ctrl actions:ctrl.actions minimizedWindowSummariesForPID:999999].count == 0);
            assert(ctrl.appGroupController.onMoveAppInGroup != nil);
            assert(ctrl.appGroupController.onDropFilesOntoApp != nil);
            printf("  Live AXProgressValue sync, minimized menu delegate & App Group callbacks test passed\n");

            // 20. Verify #1 Springing prefs, #2 Eject media asset, and #3 AXDockList + Keyboard Focus (Control+F3)
            assert(ctrl.springingDelay >= 0.15 && ctrl.springingDelay <= 2.0);
            NSImage *ejectIc = [DKTrashMonitor ejectIconForDarkAppearance:YES];
            assert(ejectIc != nil && ejectIc.size.width > 0.0);

            NSView *hostV = ctrl.dockWindow.contentView;
            assert([hostV.accessibilityRole isEqualToString:NSAccessibilityListRole]);
            assert([hostV.accessibilitySubrole isEqualToString:@"AXDockList"]);
            NSArray *axKids = hostV.accessibilityChildren;
            assert(axKids.count >= 2);
            BOOL sawAppAX = NO, sawTrashAX = NO;
            for (id el in axKids) {
                NSString *sr = [el accessibilitySubrole];
                if ([sr isEqualToString:@"AXApplicationDockItem"]) {
                    sawAppAX = YES;
                    #pragma clang diagnostic push
                    #pragma clang diagnostic ignored "-Wdeprecated-declarations"
                    id runningVal = [el accessibilityAttributeValue:@"AXIsApplicationRunning"];
                    #pragma clang diagnostic pop
                    assert([runningVal isKindOfClass:[NSNumber class]]);
                } else if ([sr isEqualToString:@"AXTrashDockItem"]) {
                    sawTrashAX = YES;
                }
            }
            assert(sawAppAX && sawTrashAX);

            [ctrl focusDockWithKeyboard];
            assert(ctrl.isKeyboardFocusActive == YES);
            id firstFocused = hostV.accessibilityFocusedUIElement;
            assert(firstFocused != nil);
            NSEvent *rightKey = [NSEvent keyEventWithType:NSEventTypeKeyDown
                                                 location:NSZeroPoint
                                            modifierFlags:0
                                                timestamp:CACurrentMediaTime()
                                             windowNumber:ctrl.dockWindow.windowNumber
                                                  context:nil
                                               characters:@""
                              charactersIgnoringModifiers:@""
                                                isARepeat:NO
                                                  keyCode:124];
            assert([ctrl handleKeyboardEvent:rightKey] == YES);
            id secondFocused = hostV.accessibilityFocusedUIElement;
            assert(secondFocused != nil && secondFocused != firstFocused);
            NSEvent *leftKey = [NSEvent keyEventWithType:NSEventTypeKeyDown
                                                location:NSZeroPoint
                                           modifierFlags:0
                                               timestamp:CACurrentMediaTime()
                                            windowNumber:ctrl.dockWindow.windowNumber
                                                 context:nil
                                              characters:@""
                             charactersIgnoringModifiers:@""
                                               isARepeat:NO
                                                 keyCode:123];
            assert([ctrl handleKeyboardEvent:leftKey] == YES);
            assert(hostV.accessibilityFocusedUIElement == firstFocused);
            NSEvent *escKey = [NSEvent keyEventWithType:NSEventTypeKeyDown
                                               location:NSZeroPoint
                                          modifierFlags:0
                                              timestamp:CACurrentMediaTime()
                                           windowNumber:ctrl.dockWindow.windowNumber
                                                context:nil
                                             characters:@""
                            charactersIgnoringModifiers:@""
                                              isARepeat:NO
                                                keyCode:53];
            assert([ctrl handleKeyboardEvent:escKey] == YES);
            assert(ctrl.isKeyboardFocusActive == NO);
            printf("  Spring-loading prefs, Eject asset, AXDockList & Keyboard Focus (arrows/Esc) test passed\n");

            // 21. DKMinimizeStage: pure geometry + (when Screen Recording is granted) a real capture -> present -> dismiss
            //     lifecycle. A stage hides the stock Dock's own minimize animation, so a stuck panel would be fatal.
            CGRect q = [DKMinimizeStage quartzRectForScreenFrame:NSMakeRect(0, 0, 1680, 1050) primaryScreenHeight:1050];
            assert(CGRectEqualToRect(q, CGRectMake(0, 0, 1680, 1050)));
            // secondary display above the primary: AppKit y=1050 -> Quartz y=-height
            CGRect q2 = [DKMinimizeStage quartzRectForScreenFrame:NSMakeRect(100, 1050, 1920, 1080) primaryScreenHeight:1050];
            assert(CGRectEqualToRect(q2, CGRectMake(100, -1080, 1920, 1080)));
            // a 200x100 rect at the bottom-left of a 1680x1050 screen sits at layer y=0
            CGRect lr = [DKMinimizeStage layerRectForQuartzRect:CGRectMake(0, 950, 200, 100) inScreenQuartz:CGRectMake(0, 0, 1680, 1050)];
            assert(CGRectEqualToRect(lr, CGRectMake(0, 0, 200, 100)));
            CGRect lr2 = [DKMinimizeStage layerRectForQuartzRect:CGRectMake(120, 40, 300, 200) inScreenQuartz:CGRectMake(100, 0, 1920, 1080)];
            assert(CGRectEqualToRect(lr2, CGRectMake(20, 840, 300, 200)));
            if ([DKMinimizeStage isAvailable]) {
                NSWindow *probe = [[NSWindow alloc] initWithContentRect:NSMakeRect(220, 220, 320, 200)
                                                              styleMask:NSWindowStyleMaskTitled
                                                                backing:NSBackingStoreBuffered
                                                                  defer:NO];
                [probe orderFrontRegardless];
                [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.15]];
                CGRect probeQ = [DKGenieOverlayController quartzRectFromAppKitRect:probe.frame];
                __block DKMinimizeStage *captured = nil;
                for (int attempt = 0; attempt < 3 && captured == nil; ++attempt) {
                    if (attempt > 0) {
                        [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.25]];
                    }
                    dispatch_semaphore_t done = dispatch_semaphore_create(0);
                    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
                        captured = [DKMinimizeStage captureExcludingWindowID:(CGWindowID)probe.windowNumber
                                                                excludedRect:probeQ
                                                                dockWindowID:kCGNullWindowID
                                                               dockPatchRect:CGRectZero];
                        dispatch_semaphore_signal(done);
                    });
                    while (dispatch_semaphore_wait(done, DISPATCH_TIME_NOW) != 0) {
                        [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
                    }
                }
                assert(captured != nil);
                assert(captured.presented == NO);
                [captured present];
                assert(captured.presented == YES);
                [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
                [captured dismiss];
                assert(captured.presented == NO);
                [captured dismiss]; // idempotent
                [probe orderOut:nil];
                printf("  DKMinimizeStage geometry + live capture/present/dismiss test passed\n");
            } else {
                printf("  DKMinimizeStage geometry test passed (Screen Recording not granted: live capture skipped)\n");
            }
            DKMinimizedWindowEntry *flagEntry = [[DKMinimizedWindowEntry alloc] init];
            assert(flagEntry.minimizedByAX == NO && flagEntry.pendingAXMinimize == NO);

            // 22. Synchronized multi-window batch Genie (6 concurrent animations with background-prepared
            //     Metal textures, single Frame-0 callback, dynamic vertexRing capacity) & tight Dock cover rect.
            {
                [ctrl.dockWindow orderFrontRegardless];
                [ctrl relayoutImmediate];
                CGRect dockCoverQ = [ctrl windowMinimizeManagerDockCoverRectQuartz:ctrl.windowMinimizeManager];
                [ctrl.dockWindow orderOut:nil];
                assert(dockCoverQ.size.width > 40.0 && dockCoverQ.size.height > 20.0);
                assert(dockCoverQ.size.height < ctrl.dockWindow.frame.size.height);

                CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
                CGContextRef bctx = CGBitmapContextCreate(NULL, 640, 420, 8, 640 * 4, cs,
                                                          kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);
                CGColorSpaceRelease(cs);
                CGContextSetRGBFillColor(bctx, 0.25, 0.55, 0.95, 1.0);
                CGContextFillRect(bctx, CGRectMake(0, 0, 640, 420));
                CGImageRef sampleImg = CGBitmapContextCreateImage(bctx);
                CGContextRelease(bctx);
                assert(sampleImg != NULL);

                DKGenieOverlayController *batchOverlay = [[DKGenieOverlayController alloc] init];
                __block NSMutableArray *preparedTexs = [NSMutableArray arrayWithCapacity:6];
                dispatch_semaphore_t texDone = dispatch_semaphore_create(0);
                dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0), ^{
                    for (int i = 0; i < 6; ++i) {
                        id<MTLTexture> tx = [batchOverlay prepareTextureFromCGImage:sampleImg];
                        if (tx) [preparedTexs addObject:tx];
                    }
                    dispatch_semaphore_signal(texDone);
                });
                while (dispatch_semaphore_wait(texDone, DISPATCH_TIME_NOW) != 0) {
                    [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.005]];
                }
                assert(preparedTexs.count == 6);

                __block int firstFrameCount = 0;
                __block int completedCount = 0;
                NSMutableArray<DKGenieAnimationSpec *> *specs = [NSMutableArray arrayWithCapacity:6];
                for (int i = 0; i < 6; ++i) {
                    DKGenieAnimationSpec *sp = [[DKGenieAnimationSpec alloc] init];
                    sp.preparedTexture = preparedTexs[i];
                    sp.srcRectQuartz = CGRectMake(120 + i * 90, 140 + i * 35, 320, 210);
                    sp.dstRectProvider = ^CGRect{ return CGRectMake(720, 960, 44, 44); };
                    sp.orientation = DKOrientationBottom;
                    sp.effect = DKMinimizeEffectGenie;
                    sp.minimizing = NO;
                    sp.fadeOutAtEnd = YES;
                    sp.durationMs = 90.0;
                    sp.completion = ^{ completedCount++; };
                    [specs addObject:sp];
                }
                [batchOverlay playBatchAnimations:specs onFirstFrame:^{
                    firstFrameCount++;
                }];
                NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:1.0];
                while ((completedCount < 6 || firstFrameCount < 1) && [deadline timeIntervalSinceNow] > 0.0) {
                    [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
                }
                assert(firstFrameCount == 1);
                assert(completedCount == 6);
                [batchOverlay cancelAll];
                CGImageRelease(sampleImg);
                printf("  Synchronized 6-window batch Genie & tight Dock cover rect test passed\n");
            }

            // 23. App Group iOS cross-page drag geometry & drag-out callback + Liquid Glass Calendar Quick-Peek
            {
                assert(ctrl.appGroupController.onBeginDragOutAppAtIndex != nil);
                const CGFloat gH = 3.0 * 74.0 + 2.0 * 6.0; // 234pt
                // Page 0 top-left -> index 0; bottom-right -> index 8
                assert([DKAppGroupController crossPageTargetIndexForPointInGrid:NSMakePoint(10.0, gH - 10.0)
                                                                     gridHeight:gH
                                                                           page:0
                                                                     totalCount:11
                                                                       iconSize:74.0
                                                                            gap:6.0] == 0);
                assert([DKAppGroupController crossPageTargetIndexForPointInGrid:NSMakePoint(200.0, 10.0)
                                                                     gridHeight:gH
                                                                           page:0
                                                                     totalCount:11
                                                                       iconSize:74.0
                                                                            gap:6.0] == 8);
                // Page 1 top-left -> index 9; top-middle -> index 10; past count clamps to 10
                assert([DKAppGroupController crossPageTargetIndexForPointInGrid:NSMakePoint(10.0, gH - 10.0)
                                                                     gridHeight:gH
                                                                           page:1
                                                                     totalCount:11
                                                                       iconSize:74.0
                                                                            gap:6.0] == 9);
                assert([DKAppGroupController crossPageTargetIndexForPointInGrid:NSMakePoint(200.0, 10.0)
                                                                     gridHeight:gH
                                                                           page:1
                                                                     totalCount:11
                                                                       iconSize:74.0
                                                                            gap:6.0] == 10);

                // Calendar Quick-Peek pure helpers: leap year Feb 2024 (29 days), Sunday vs Monday firstWeekday
                NSCalendar *greg = [[NSCalendar alloc] initWithCalendarIdentifier:NSCalendarIdentifierGregorian];
                NSDateComponents *refC = [[NSDateComponents alloc] init];
                refC.year = 2024; refC.month = 2; refC.day = 29; refC.hour = 10; refC.minute = 0;
                NSDate *leapDay = [greg dateFromComponents:refC];
                NSArray<DKCalendarMonthCell *> *sunCells = [DKCalendarPeekController monthGridForYear:2024
                                                                                                month:2
                                                                                         firstWeekday:1
                                                                                                today:leapDay
                                                                                         selectedDate:leapDay];
                assert(sunCells.count == 42);
                // Feb 1, 2024 was Thursday (index 4 on Sun-first grid; index 3 on Mon-first grid)
                assert(sunCells[4].day == 1 && sunCells[4].inDisplayedMonth == YES);
                assert(sunCells[4 + 28].day == 29 && sunCells[4 + 28].isToday == YES && sunCells[4 + 28].isSelected == YES);
                NSArray<DKCalendarMonthCell *> *monCells = [DKCalendarPeekController monthGridForYear:2024
                                                                                                month:2
                                                                                         firstWeekday:2
                                                                                                today:leapDay
                                                                                         selectedDate:leapDay];
                assert(monCells.count == 42);
                assert(monCells[3].day == 1 && monCells[3].inDisplayedMonth == YES);

                // Vietnamese lunar date helper & countdown & meeting URL extraction
                NSString *viLunar = [DKCalendarPeekController lunarDateStringForDate:leapDay locale:[NSLocale localeWithLocaleIdentifier:@"vi_VN"]];
                assert(viLunar != nil && [viLunar hasPrefix:@"Âm lịch "]);
                assert([DKCalendarPeekController lunarDateStringForDate:leapDay locale:[NSLocale localeWithLocaleIdentifier:@"en_US"]] == nil);

                assert([[DKCalendarPeekController countdownStringFromDate:leapDay
                                                             toEventStart:[leapDay dateByAddingTimeInterval:-300]
                                                                 eventEnd:[leapDay dateByAddingTimeInterval:1200]] isEqualToString:@"Now"]);
                assert([[DKCalendarPeekController countdownStringFromDate:leapDay
                                                             toEventStart:[leapDay dateByAddingTimeInterval:15 * 60]
                                                                 eventEnd:[leapDay dateByAddingTimeInterval:45 * 60]] isEqualToString:@"in 15m"]);
                assert([[DKCalendarPeekController countdownStringFromDate:leapDay
                                                             toEventStart:[leapDay dateByAddingTimeInterval:150 * 60]
                                                                 eventEnd:[leapDay dateByAddingTimeInterval:180 * 60]] isEqualToString:@"in 2h 30m"]);
                assert([DKCalendarPeekController countdownStringFromDate:leapDay
                                                            toEventStart:[leapDay dateByAddingTimeInterval:-3600]
                                                                eventEnd:[leapDay dateByAddingTimeInterval:-60]] == nil);

                NSURL *zoomU = [DKCalendarPeekController extractMeetingURLFromEventURL:nil
                                                                              location:@"Join: https://us05web.zoom.us/j/123456789"
                                                                                 notes:nil];
                assert(zoomU != nil && [zoomU.host containsString:@"zoom.us"]);

                // Live 1:1 Liquid Glass Calendar Quick-Peek presentation with deterministic mockEvents (zero TCC dialog!)
                DKCalendarEventSummary *ev1 = [[DKCalendarEventSummary alloc] init];
                ev1.title = @"Design Review";
                ev1.startDate = [leapDay dateByAddingTimeInterval:30 * 60];
                ev1.endDate = [leapDay dateByAddingTimeInterval:75 * 60];
                ev1.calendarColor = [NSColor systemBlueColor];
                ev1.meetingURL = zoomU;

                NSRect calAnchor = NSMakeRect(NSMinX(sc.frame) + 420.0, NSMinY(sc.frame) + 12.0, 56.0, 56.0);
                [ctrl.calendarPeekController showForTile:nil
                                        anchorScreenRect:calAnchor
                                             orientation:DKOrientationBottom
                                                  screen:sc
                                           referenceDate:leapDay
                                              mockEvents:@[ev1]];
                assert(ctrl.calendarPeekController.isVisible == YES);
                assert(ctrl.calendarPeekController.glassStyle == DKGlassStyleLiquidSquircle);
                assert(ctrl.calendarPeekController.usesNativeGlassEffectView == ctrl.floorView.usesNativeGlassEffectView);
                assert(ctrl.calendarPeekController.displayedYear == 2024);
                assert(ctrl.calendarPeekController.displayedMonth == 2);

                NSRect calPF = ctrl.calendarPeekController.panelFrame;
                assert(calPF.size.width > 340.0 && calPF.size.height > 210.0);
                assert([ctrl.calendarPeekController containsOrBridgesScreenPoint:NSMakePoint(NSMidX(calPF), NSMidY(calPF))] == YES);
                assert([ctrl.calendarPeekController containsOrBridgesScreenPoint:NSMakePoint(NSMidX(calAnchor), NSMaxY(calAnchor) + 8.0)] == YES);
                assert([ctrl.calendarPeekController containsOrBridgesScreenPoint:NSMakePoint(NSMaxX(calPF) + 220.0, NSMaxY(calPF) + 220.0)] == NO);

                [ctrl.calendarPeekController stepMonthBy:1];
                assert(ctrl.calendarPeekController.displayedYear == 2024 && ctrl.calendarPeekController.displayedMonth == 3);
                [ctrl.calendarPeekController jumpToToday];
                assert(ctrl.calendarPeekController.displayedYear == 2024 && ctrl.calendarPeekController.displayedMonth == 2);

                [ctrl.calendarPeekController dismissAnimated:NO];
                assert(ctrl.calendarPeekController.isVisible == NO);

                // 24. Verify Inline Dock Calendar Pill (Liquid Glass), Permission probes, and macOS 26 Glass App Icons
                (void)[ctrl.messagesMonitor probeFullDiskAccess];
                (void)[DKCalendarPeekController hasCalendarAccess];
                NSArray<DKCalendarEventSummary *> *sampleEvs = [DKCalendarPeekController samplePreviewEventsForDate:leapDay];
                assert(sampleEvs.count >= 2);

                prefs.showCalendarWidget = YES;
                prefs.calendarDisplayStyle = DKCalendarDisplayStyleInlineDock;
                prefs.calendarShowCountdown = YES;
                prefs.calendarShowLunarDate = YES;
                [ctrl.calendarPeekController injectTestTodayEvents:sampleEvs];
                [ctrl actionsDidChangeDockPreferences:ctrl.actions];
                for (int f = 0; f < 45; ++f) {
                    [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.016]];
                    [ctrl relayoutImmediate];
                }
                CGFloat calPillW = CGRectGetWidth(ctrl.calendarPillCurrentFrame);
                assert(calPillW > 95.0);
                assert(ctrl.calendarPillLayer.usesExternalLiquidGlass == ctrl.floorView.usesNativeGlassEffectView);
                assert(ctrl.calendarPillLayer.hidden == NO);

                // Switch back to Hover Popover -> inline calendar pill collapses cleanly
                prefs.calendarDisplayStyle = DKCalendarDisplayStylePopover;
                [ctrl actionsDidChangeDockPreferences:ctrl.actions];
                for (int f = 0; f < 45; ++f) {
                    [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.016]];
                    [ctrl relayoutImmediate];
                }
                assert(ctrl.calendarPillLayer.hidden == YES);
                [ctrl.calendarPeekController injectTestTodayEvents:nil];

                // Live macOS 26 Clear & Tinted Liquid Glass App Icon rendering pipeline in DKDockBarController
                DKIconAppearanceMonitor *iconMon = DKIconAppearanceMonitor.sharedMonitor;
                [iconMon applyIconAppearanceTheme:7 tintColorName:6 otherTintColor:NULL appearanceTheme:1]; // Tinted Light Blue
                [model refreshAllIcons];
                [ctrl relayoutImmediate];
                BOOL sawGlassForeground = NO;
                for (DKTile *t in model.allTiles) {
                    if (t.glassForegroundIcon != nil) {
                        sawGlassForeground = YES;
                        if (ctrl.floorView.usesNativeGlassEffectView) {
                            assert(t.layer.imageLayer.hidden == YES);
                        }
                        break;
                    }
                }
                if (ctrl.floorView.usesNativeGlassEffectView) assert(sawGlassForeground == YES);

                // Switch back to Default Light -> glass views pruned & normal imageLayer restored
                [iconMon applyIconAppearanceTheme:1 tintColorName:9 otherTintColor:NULL appearanceTheme:1];
                [model refreshAllIcons];
                [ctrl relayoutImmediate];
                for (DKTile *t in model.allTiles) {
                    assert(t.glassForegroundIcon == nil);
                    assert(t.layer.imageLayer.hidden == NO);
                }
                [iconMon refreshNow];
                [model refreshAllIcons];

                // 25. Verify #1 Sleep/Wake recovery, #4 App Group aggregated badges + per-cell badges, & #7 responsive pill compression
                // 25a. Feature #7: Responsive 3-pill compression (uncrowded wide vs compact 13" MacBook)
                float wideMP = 0.0f, wideMsg = 0.0f, wideCal = 0.0f;
                [DKDockBarController computeResponsivePillScalesForScreenPrimary:2560.0
                                                                 desiredTileSize:56.0f
                                                                   baseTileUnits:14.0f
                                                                     orientation:DKOrientationBottom
                                                               includeMiniPlayer:YES
                                                             includeMessagesPill:YES
                                                                  msgAvatarCount:2
                                                             includeCalendarPill:YES
                                                          calendarPillStandalone:NO
                                                                      outMPScale:&wideMP
                                                                     outMsgScale:&wideMsg
                                                                     outCalScale:&wideCal];
                assert(fabsf(wideMP - DK_MINI_PLAYER_SCALE_H) < 0.01f);
                assert(fabsf(wideCal - DK_CALENDAR_PILL_SCALE_H) < 0.01f);

                float tightMP = 0.0f, tightMsg = 0.0f, tightCal = 0.0f;
                [DKDockBarController computeResponsivePillScalesForScreenPrimary:1280.0
                                                                 desiredTileSize:56.0f
                                                                   baseTileUnits:24.0f
                                                                     orientation:DKOrientationBottom
                                                               includeMiniPlayer:YES
                                                             includeMessagesPill:YES
                                                                  msgAvatarCount:3
                                                             includeCalendarPill:YES
                                                          calendarPillStandalone:NO
                                                                      outMPScale:&tightMP
                                                                     outMsgScale:&tightMsg
                                                                     outCalScale:&tightCal];
                assert(tightMP < wideMP && tightMP >= 2.24f);
                assert(tightCal < wideCal && tightCal >= 1.57f);
                assert(tightMsg < wideMsg + 1.0f);

                // 25b. Feature #4: App Group iOS-style aggregated red badge + Messages fallback + per-cell badge provider + group progress
                DKTileRecord *bgMail = [[DKTileRecord alloc] init];
                bgMail.kind = DKTileKindApplication; bgMail.bundleIdentifier = @"com.test.badge.mail"; bgMail.label = @"MailMock"; bgMail.pinned = YES;
                DKTileRecord *bgSlack = [[DKTileRecord alloc] init];
                bgSlack.kind = DKTileKindApplication; bgSlack.bundleIdentifier = @"com.test.badge.slack"; bgSlack.label = @"SlackMock"; bgSlack.pinned = YES;
                DKTileRecord *bgMsg = [[DKTileRecord alloc] init];
                bgMsg.kind = DKTileKindApplication; bgMsg.bundleIdentifier = @"com.apple.MobileSMS"; bgMsg.label = @"Messages"; bgMsg.pinned = YES;
                DKTile *badgeGrp = [model createAppGroupNamed:@"Social"
                                                     withApps:@[bgMail, bgSlack, bgMsg]
                                                atPinnedIndex:0
                                                        style:DKAppGroupOpenStyleGlassGrid];
                assert(badgeGrp != nil);

                DKUnreadMessageThread *uTh = [[DKUnreadMessageThread alloc] init];
                uTh.chatGUID = @"iMessage;-;+15550001111";
                uTh.handleID = @"+15550001111";
                uTh.displayName = @"Alex";
                uTh.unreadCount = 2;
                [ctrl.messagesMonitor injectTestThreads:@[uTh]];
                [ctrl systemObserver:ctrl.systemObserver
            didUpdateBadgesByBundleID:@{ @"com.test.badge.mail": @"4", @"com.test.badge.slack": @"12" }
                              byTitle:@{}];
                // 4 + 12 + 2 (Messages direct fallback) == 18!
                assert([badgeGrp.statusLabel isEqualToString:@"18"]);
                assert(ctrl.appGroupController.badgeProvider != nil);
                assert([ctrl.appGroupController.badgeProvider(bgMail) isEqualToString:@"4"]);
                assert([ctrl.appGroupController.badgeProvider(bgMsg) isEqualToString:@"2"]);

                // >99 cap -> "99+" and App Group aggregate progress (0.4 + 0.8) / 2 = 0.6
                [ctrl systemObserver:ctrl.systemObserver
            didUpdateBadgesByBundleID:@{ @"com.test.badge.mail": @"80", @"com.test.badge.slack": @"35" }
                              byTitle:@{}];
                assert([badgeGrp.statusLabel isEqualToString:@"99+"]);
                [ctrl systemObserver:ctrl.systemObserver
          didUpdateProgressByBundleID:@{ @"com.test.badge.mail": @(0.4f), @"com.test.badge.slack": @(0.8f) }
                              byTitle:@{}];
                assert(fabsf(badgeGrp.progress - 0.6f) < 0.01f);

                // Clean up test badges/group
                [ctrl systemObserver:ctrl.systemObserver didUpdateBadgesByBundleID:@{} byTitle:@{}];
                [ctrl systemObserver:ctrl.systemObserver didUpdateProgressByBundleID:@{} byTitle:@{}];
                [ctrl.messagesMonitor injectTestThreads:@[]];
                assert([model removeTile:badgeGrp] == YES);

                // 25c. Feature #1: Sleep / Wake / Lock-Screen recovery lifecycle (incl. systemObserver idle pause)
                [ctrl handleSystemWillSleep:nil];
                assert(ctrl.isSystemAsleepOrLocked == YES);
                assert(ctrl.systemObserver.isPaused == YES);
                [ctrl handleSystemDidWake:nil];
                assert(ctrl.isSystemAsleepOrLocked == NO);
                NSDate *wakeDL = [NSDate dateWithTimeIntervalSinceNow:1.0];
                while (ctrl.systemObserver.isPaused && [wakeDL timeIntervalSinceNow] > 0) {
                    [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
                }
                assert(ctrl.systemObserver.isPaused == NO);

                // 26. Regression: DKGlassStyleAppIcon foreground subview MUST sit strictly ABOVE NSGlassEffectView
                //     (never behind CABackdropLayer), honor tintColor across Clear/Tinted Light/Dark without
                //     effectiveAppearance clobbering, keep Trash untinted, and eliminate blue bleed on custom icons.
                {
                    CGColorSpaceRef rcs = CGColorSpaceCreateDeviceRGB();
                    CGContextRef rctx = CGBitmapContextCreate(NULL, 64, 64, 8, 64 * 4, rcs,
                                                              kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
                    CGContextSetRGBFillColor(rctx, 0.05, 0.45, 0.98, 1.0);
                    CGContextFillRect(rctx, CGRectMake(0, 0, 32, 64));
                    CGContextSetRGBFillColor(rctx, 0.92, 0.14, 0.16, 1.0);
                    CGContextFillRect(rctx, CGRectMake(32, 0, 32, 64));
                    CGImageRef sampleIconCG = CGBitmapContextCreateImage(rctx);
                    CGContextRelease(rctx);
                    CGColorSpaceRelease(rcs);
                    assert(sampleIconCG != NULL);

                    DKGlassFloorView *igv = [[DKGlassFloorView alloc] initWithFrame:NSMakeRect(0, 0, 48, 48)];
                    igv.glassStyle = DKGlassStyleAppIcon;
                    igv.darkAppearance = NO;
                    NSColor *blueTint = [NSColor colorWithSRGBRed:0.0 green:0.533 blue:1.0 alpha:1.0];
                    igv.glassTintColor = blueTint;
                    [igv setAppIconForegroundImage:sampleIconCG
                                 compositingFilter:(expectedNativeGlass ? @"clearIconBlendMode" : nil)
                               allowsColorMatching:NO
                                prefersHighDynamic:NO
                                       iconPadding:5.0];
                    [igv layout];

                    assert(igv.subviews.count >= 2);
                    NSInteger glassIdx = -1;
                    NSInteger fgIdx = -1;
                    NSView *glassSub = nil;
                    NSView *fgSub = nil;
                    for (NSUInteger si = 0; si < igv.subviews.count; ++si) {
                        NSView *sv = igv.subviews[si];
                        if ([NSStringFromClass(sv.class) containsString:@"GlassEffect"] ||
                            [sv isKindOfClass:[NSVisualEffectView class]]) {
                            glassIdx = (NSInteger)si;
                            glassSub = sv;
                        } else if (sv.layer.contents != nil) {
                            fgIdx = (NSInteger)si;
                            fgSub = sv;
                        }
                    }
                    assert(glassIdx >= 0 && fgIdx > glassIdx);
                    assert(fgSub != nil && fgSub.hidden == NO);
                    assert(NSEqualRects(fgSub.frame, NSMakeRect(-5.0, -5.0, 58.0, 58.0)));
                    assert([fgSub hitTest:NSMakePoint(12.0, 12.0)] == nil);

                    if (igv.usesNativeGlassEffectView && [glassSub respondsToSelector:NSSelectorFromString(@"tintColor")]) {
                        NSColor *tLit = [glassSub valueForKey:@"tintColor"];
                        assert(tLit != nil);
                        // ClearDark -> automatic obsidian tint when glassTintColor is nil
                        igv.glassTintColor = nil;
                        igv.darkAppearance = YES;
                        NSColor *tObs = [glassSub valueForKey:@"tintColor"];
                        assert(tObs != nil);
                        // ClearLight -> clear untinted glass, and effectiveAppearance must NOT clobber darkAppearance=NO
                        igv.darkAppearance = NO;
                        assert([glassSub valueForKey:@"tintColor"] == nil);
                        igv.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
                        [igv viewDidChangeEffectiveAppearance];
                        assert(igv.darkAppearance == NO);
                        assert([glassSub valueForKey:@"tintColor"] == nil);
                    }

                    // Clearing foreground image hides the foreground view cleanly
                    [igv setAppIconForegroundImage:NULL compositingFilter:nil allowsColorMatching:YES prefersHighDynamic:NO iconPadding:0.0];
                    assert(fgSub.hidden == YES && fgSub.layer.contents == nil);

                    // Festive Finder / custom artwork in ClearLight & ClearDark must have ZERO blue/red hue bleed
                    NSImage *biColorImg = [[NSImage alloc] initWithCGImage:sampleIconCG size:NSMakeSize(128, 128)];
                    [iconMon applyIconAppearanceTheme:4 tintColorName:6 otherTintColor:NULL appearanceTheme:0]; // Clear Light
                    NSImage *clearCustom = [iconMon styledCustomIconFromImage:biColorImg size:128.0];
                    NSRect cp = NSMakeRect(0, 0, 128, 128);
                    CGImageRef clearCG = [clearCustom CGImageForProposedRect:&cp context:nil hints:nil];
                    assert(clearCG != NULL);
                    size_t cw = CGImageGetWidth(clearCG), ch = CGImageGetHeight(clearCG);
                    unsigned char *px = calloc(cw * ch * 4, 1);
                    CGColorSpaceRef srgbCS = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
                    CGContextRef sctx = CGBitmapContextCreate(px, cw, ch, 8, cw * 4, srgbCS,
                                                              kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
                    CGContextDrawImage(sctx, CGRectMake(0, 0, cw, ch), clearCG);
                    CGContextRelease(sctx);
                    CGColorSpaceRelease(srgbCS);
                    size_t leftOff = ((ch / 2) * cw + (cw / 4)) * 4;
                    int deltaRB = abs((int)px[leftOff] - (int)px[leftOff + 2]);
                    assert(deltaRB < 26); // Neutral silver/grey, ZERO bright blue bleed!
                    free(px);

                    // Trash icon must NEVER be tinted in TintedLight / TintedDark modes
                    [iconMon applyIconAppearanceTheme:7 tintColorName:8 otherTintColor:NULL appearanceTheme:0]; // Tinted Light Pink
                    [model.trashTile refreshIconForDarkAppearance:NO trashFull:NO];
                    assert(model.trashTile.icon != nil);
                    CGImageRef trashCG = [model.trashTile.icon CGImageForProposedRect:&cp context:nil hints:nil];
                    assert(trashCG != NULL);
                    size_t tw = CGImageGetWidth(trashCG), th = CGImageGetHeight(trashCG);
                    unsigned char *tpx = calloc(tw * th * 4, 1);
                    CGColorSpaceRef tCS = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
                    CGContextRef tctx = CGBitmapContextCreate(tpx, tw, th, 8, tw * 4, tCS,
                                                              kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
                    CGContextDrawImage(tctx, CGRectMake(0, 0, tw, th), trashCG);
                    CGContextRelease(tctx);
                    CGColorSpaceRelease(tCS);
                    double sumR = 0.0, sumG = 0.0;
                    size_t opaqueCnt = 0;
                    for (size_t k = 0; k < tw * th; ++k) {
                        if (tpx[k * 4 + 3] > 200) {
                            sumR += tpx[k * 4];
                            sumG += tpx[k * 4 + 1];
                            opaqueCnt++;
                        }
                    }
                    free(tpx);
                    assert(opaqueCnt > 0);
                    assert(fabs((sumR - sumG) / (double)opaqueCnt) < 20.0); // Untinted neutral basket, NOT pink!

                    // Safari symlink resolution must not crash or fail
                    if ([NSFileManager.defaultManager fileExistsAtPath:@"/Applications/Safari.app"]) {
                        CGImageRef safCG = [iconMon copyCGImageForFilePath:@"/Applications/Safari.app" size:128.0 forGlassBackdrop:YES];
                        assert(safCG != NULL);
                        CGImageRelease(safCG);
                    }

                    [iconMon refreshNow];
                    [model refreshAllIcons];
                    CGImageRelease(sampleIconCG);
                }

                // 27. Verify Weather engine (WMO->SF Symbol, thermal ramp, Open-Meteo JSON), Liquid Glass Pill,
                //     1:1 Calendar Liquid Glass Popover, 4-pill responsive compression & sleep/wake pause
                {
                    // 27a. WeatherKit WMO mapping & thermal ramp + clean degree formatting (zero "°C" suffix)
                    assert([[DKWeatherMonitor symbolNameForWMOCode:0 isDaylight:YES] isEqualToString:@"sun.max.fill"]);
                    assert([[DKWeatherMonitor symbolNameForWMOCode:0 isDaylight:NO] isEqualToString:@"moon.stars.fill"]);
                    assert([[DKWeatherMonitor symbolNameForWMOCode:2 isDaylight:YES] isEqualToString:@"cloud.sun.fill"]);
                    assert([[DKWeatherMonitor symbolNameForWMOCode:63 isDaylight:YES] isEqualToString:@"cloud.rain.fill"]);
                    assert([[DKWeatherMonitor symbolNameForWMOCode:95 isDaylight:YES] isEqualToString:@"cloud.bolt.rain.fill"]);
                    assert([[DKWeatherMonitor conditionNameForWMOCode:2] isEqualToString:@"Partly Cloudy"]);
                    assert([[DKWeatherMonitor formattedTemperatureFromCelsius:30.4 unit:DKWeatherTempUnitCelsius] isEqualToString:@"30°"]);
                    assert([[DKWeatherMonitor formattedTemperatureFromCelsius:0.0 unit:DKWeatherTempUnitFahrenheit] isEqualToString:@"32°"]);
                    assert(![[DKWeatherMonitor formattedTemperatureFromCelsius:30.0 unit:DKWeatherTempUnitCelsius] containsString:@"C"]);
                    NSColor *coldC = [[DKWeatherMonitor thermalColorForCelsius:0.0] colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
                    NSColor *hotC = [[DKWeatherMonitor thermalColorForCelsius:36.0] colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
                    assert(coldC.blueComponent > coldC.redComponent);
                    assert(hotC.redComponent > hotC.blueComponent);

                    // 27b. Open-Meteo forecast JSON parser
                    NSString *sampleJSON = @"{"
                        "\"timezone\":\"Asia/Ho_Chi_Minh\","
                        "\"current\":{\"time\":\"2026-12-21T14:00\",\"temperature_2m\":30.6,\"apparent_temperature\":33.2,\"relative_humidity_2m\":65,\"is_day\":1,\"weather_code\":2,\"wind_speed_10m\":12.4},"
                        "\"hourly\":{\"time\":[\"2026-12-21T14:00\",\"2026-12-21T15:00\",\"2026-12-21T16:00\",\"2026-12-21T17:00\",\"2026-12-21T18:00\"],"
                        "\"temperature_2m\":[30.6,31.4,30.1,28.8,27.5],\"weather_code\":[2,1,80,61,2],\"precipitation_probability\":[15,10,45,60,20],\"is_day\":[1,1,1,1,0]},"
                        "\"daily\":{\"time\":[\"2026-12-21\",\"2026-12-22\",\"2026-12-23\",\"2026-12-24\",\"2026-12-25\"],"
                        "\"weather_code\":[2,80,63,1,0],\"temperature_2m_max\":[33.0,32.0,30.0,33.5,34.0],\"temperature_2m_min\":[25.0,24.0,23.0,24.0,25.0],\"uv_index_max\":[7.5,6.0,5.0,8.0,9.0],\"precipitation_probability_max\":[20,55,75,10,5]}"
                    "}";
                    DKWeatherSnapshot *parsedW = [DKWeatherMonitor parseOpenMeteoJSON:[sampleJSON dataUsingEncoding:NSUTF8StringEncoding]
                                                                             cityName:@"Ho Chi Minh City"
                                                                           regionName:@"Vietnam"
                                                                             latitude:10.8231
                                                                            longitude:106.6297
                                                                      usingCustomCity:NO
                                                                        referenceDate:nil];
                    assert(parsedW != nil);
                    assert([parsedW.cityName isEqualToString:@"Ho Chi Minh City"]);
                    assert(fabs(parsedW.currentTempC - 30.6) < 0.01);
                    assert(parsedW.humidityPercent == 65);
                    assert(parsedW.hourlyEntries.count == 5);
                    assert(parsedW.dailyEntries.count == 5);
                    assert(parsedW.dailyEntries.firstObject.isToday == YES);
                    assert(fabs(parsedW.highTempC - 33.0) < 0.01);
                    assert(fabs(parsedW.lowTempC - 25.0) < 0.01);

                    // Malformed JSON fails safely without crashing
                    assert([DKWeatherMonitor parseOpenMeteoJSON:[@"{bad" dataUsingEncoding:NSUTF8StringEncoding]
                                                       cityName:@"Test" regionName:nil latitude:0 longitude:0 usingCustomCity:NO referenceDate:nil] == nil);

                    // 27c. Inline Liquid Glass Weather Dock Pill lifecycle + hit-test + Popover mode switch
                    prefs.showWeatherWidget = YES;
                    prefs.weatherDisplayStyle = DKWeatherDisplayStyleInlineDock;
                    prefs.weatherTempUnit = DKWeatherTempUnitCelsius;
                    [ctrl.weatherMonitor injectTestSnapshot:parsedW];
                    [ctrl actionsDidChangeDockPreferences:ctrl.actions];
                    for (int f = 0; f < 60; ++f) {
                        [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.016]];
                        [ctrl relayoutImmediate];
                    }
                    assert(ctrl.weatherPillRevealProgress > 0.92);
                    assert(CGRectGetWidth(ctrl.weatherPillCurrentFrame) > 100.0);
                    assert([ctrl.weatherPillLayer.displayedPrimaryLine isEqualToString:@"31° · Partly Cloudy"]);
                    assert([ctrl.weatherPillLayer.displayedSecondaryLine containsString:@"Ho Chi Minh"]);
                    assert([ctrl.weatherPillLayer containsContentHitLocalPoint:CGPointMake(CGRectGetWidth(ctrl.weatherPillLayer.bounds) * 0.75,
                                                                                           CGRectGetHeight(ctrl.weatherPillLayer.bounds) * 0.5)] == YES);

                    // 27c2. Equal vertical height between Mini Player & Weather Pill + movable Dock pill repositioning
                    DKNowPlayingSnapshot *mpAlignSnap = [[DKNowPlayingSnapshot alloc] init];
                    mpAlignSnap.title = @"Height Check";
                    mpAlignSnap.artist = @"Cove";
                    mpAlignSnap.playing = YES;
                    mpAlignSnap.playbackRate = 1.0;
                    [ctrl.nowPlayingMonitor injectTestSnapshot:mpAlignSnap direction:1];
                    for (int f = 0; f < 60; ++f) {
                        [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.016]];
                        [ctrl relayoutImmediate];
                    }
                    CGFloat wCapH = CGRectGetHeight(ctrl.weatherPillLayer.capsuleFrameInSuperlayer);
                    CGFloat mpCardH = CGRectGetHeight(ctrl.miniPlayerLayer.cardFrameInSuperlayer);
                    assert(wCapH > 30.0 && mpCardH > 30.0);
                    assert(fabs(wCapH - mpCardH) < 1.5);

                    // Adjacent pills (Weather + Mini Player at default pre-separator slot) must never touch or fuse
                    CGRect wAdjCap = ctrl.weatherPillLayer.capsuleFrameInSuperlayer;
                    CGRect mpAdjCard = ctrl.miniPlayerLayer.cardFrameInSuperlayer;
                    CGFloat wMpGap = CGRectGetMinX(mpAdjCard) - CGRectGetMaxX(wAdjCap);
                    assert(wMpGap >= 7.0);

                    // Adjacent Calendar + Weather + Mini Player all maintain strict positive separation
                    prefs.showCalendarWidget = YES;
                    prefs.calendarDisplayStyle = DKCalendarDisplayStyleInlineDock;
                    [ctrl actionsDidChangeDockPreferences:ctrl.actions];
                    for (int f = 0; f < 50; ++f) {
                        [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.016]];
                        [ctrl relayoutImmediate];
                    }
                    CGRect calAdjCap = ctrl.calendarPillLayer.capsuleFrameInSuperlayer;
                    wAdjCap = ctrl.weatherPillLayer.capsuleFrameInSuperlayer;
                    mpAdjCard = ctrl.miniPlayerLayer.cardFrameInSuperlayer;
                    assert(!CGRectIntersectsRect(calAdjCap, wAdjCap));
                    assert(!CGRectIntersectsRect(wAdjCap, mpAdjCard));
                    if (CGRectGetMaxX(calAdjCap) <= CGRectGetMinX(wAdjCap) + 2.0) {
                        assert((CGRectGetMinX(wAdjCap) - CGRectGetMaxX(calAdjCap)) >= 6.0);
                    }
                    prefs.calendarDisplayStyle = DKCalendarDisplayStylePopover;
                    [ctrl actionsDidChangeDockPreferences:ctrl.actions];

                    // Dynamic text-fit width prevents trailing truncation on multi-digit negative temps & longer cities
                    DKWeatherSnapshot *shortCitySnap = [[DKWeatherSnapshot alloc] init];
                    shortCitySnap.cityName = @"Tokyo";
                    shortCitySnap.currentTempC = 18.0;
                    shortCitySnap.highTempC = 20.0;
                    shortCitySnap.lowTempC = 12.0;
                    shortCitySnap.conditionName = @"Clear";
                    shortCitySnap.precipitationProbability = 0;
                    DKWeatherPillLayer *measurePill = [[DKWeatherPillLayer alloc] init];
                    measurePill.tempUnit = DKWeatherTempUnitCelsius;
                    measurePill.snapshot = shortCitySnap;
                    CGFloat tokyoW = [measurePill preferredHorizontalWidthForTileSize:60.0 tileInset:2.0 standalone:YES];

                    DKWeatherSnapshot *chongqingSnap = [[DKWeatherSnapshot alloc] init];
                    chongqingSnap.cityName = @"Chongqing";
                    chongqingSnap.currentTempC = -10.0;
                    chongqingSnap.highTempC = -10.0;
                    chongqingSnap.lowTempC = -17.0;
                    chongqingSnap.conditionName = @"Clear";
                    chongqingSnap.precipitationProbability = 0;
                    measurePill.snapshot = chongqingSnap;
                    CGFloat chongqingW = [measurePill preferredHorizontalWidthForTileSize:60.0 tileInset:2.0 standalone:YES];
                    assert(chongqingW > tokyoW + 10.0);
                    measurePill.standaloneMode = YES;
                    measurePill.revealProgress = 1.0;
                    [measurePill layoutForPillRect:CGRectMake(0, 0, chongqingW, 60.0)
                                  weatherTileFrame:CGRectZero
                                         tileInset:2.0
                                       orientation:DKOrientationBottom
                                    darkAppearance:YES
                                             scale:2.0];
                    assert([measurePill.displayedSecondaryLine isEqualToString:@"Chongqing · H:-10° L:-17°"]);

                    // Standalone Weather pill icon follows DKIconAppearanceMonitor style changes (not permanently cached)
                    [iconMon applyIconAppearanceTheme:1 tintColorName:0 otherTintColor:NULL appearanceTheme:0];
                    [measurePill layoutForPillRect:CGRectMake(0, 0, chongqingW, 60.0)
                                  weatherTileFrame:CGRectZero
                                         tileInset:2.0
                                       orientation:DKOrientationBottom
                                    darkAppearance:NO
                                             scale:2.0];
                    id weatherIconLight = measurePill.standaloneIconLayer.contents;
                    assert(weatherIconLight != nil);
                    [iconMon applyIconAppearanceTheme:2 tintColorName:0 otherTintColor:NULL appearanceTheme:1];
                    [measurePill layoutForPillRect:CGRectMake(0, 0, chongqingW, 60.0)
                                  weatherTileFrame:CGRectZero
                                         tileInset:2.0
                                       orientation:DKOrientationBottom
                                    darkAppearance:YES
                                             scale:2.0];
                    id weatherIconDark = measurePill.standaloneIconLayer.contents;
                    assert(weatherIconDark != nil);
                    if (iconMon.supportsSystemIconAppearance &&
                        [NSFileManager.defaultManager fileExistsAtPath:@"/System/Applications/Weather.app"]) {
                        assert(weatherIconLight != weatherIconDark);
                    }
                    [iconMon refreshNow];

                    // Reposition Mini Player to index 1 (left of Weather at index 3) -> verify actual screen X ordering
                    assert([ctrl moveWidgetPillWithKey:@"miniplayer" toDockIndex:1] == YES);
                    assert([ctrl moveWidgetPillWithKey:@"weather" toDockIndex:3] == YES);
                    assert(CGRectGetMinX(ctrl.miniPlayerCurrentFrame) < CGRectGetMinX(ctrl.weatherPillCurrentFrame));
                    // Swap to right side -> Weather now left of Mini Player
                    assert([ctrl moveWidgetPillWithKey:@"weather" toDockIndex:1] == YES);
                    assert([ctrl moveWidgetPillWithKey:@"miniplayer" toDockIndex:3] == YES);
                    assert(CGRectGetMinX(ctrl.weatherPillCurrentFrame) < CGRectGetMinX(ctrl.miniPlayerCurrentFrame));
                    // A solitary trailing slot, then two contiguous trailing standalone slots.
                    NSInteger trailingIndex = (NSInteger)model.allTiles.count;
                    assert([ctrl moveWidgetPillWithKey:@"miniplayer" toDockIndex:trailingIndex] == YES);
                    assert(!CGRectIsEmpty(ctrl.miniPlayerCurrentFrame));
                    assert(CGRectGetMinX(ctrl.miniPlayerCurrentFrame) > CGRectGetMaxX(model.allTiles.lastObject.currentFrame) - 1.0);
                    assert([ctrl moveWidgetPillWithKey:@"weather" toDockIndex:trailingIndex] == YES);
                    CGRect trailingMP = ctrl.miniPlayerCurrentFrame;
                    CGRect trailingWeather = ctrl.weatherPillCurrentFrame;
                    assert(!CGRectIsEmpty(trailingMP) && !CGRectIsEmpty(trailingWeather));
                    CGFloat lastTileRight = CGRectGetMaxX(model.allTiles.lastObject.currentFrame);
                    assert(CGRectGetMinX(trailingMP) > lastTileRight - 1.0);
                    assert(CGRectGetMinX(trailingWeather) > lastTileRight - 1.0);
                    assert(!CGRectIntersectsRect(trailingMP, trailingWeather));

                    // Reset pill indices and clear test Now Playing snapshot
                    assert([ctrl moveWidgetPillWithKey:@"miniplayer" toDockIndex:-1] == YES);
                    assert([ctrl moveWidgetPillWithKey:@"weather" toDockIndex:-1] == YES);
                    ctrl.miniPlayerEmptyGraceDelay = 0.05;
                    [ctrl.nowPlayingMonitor injectTestSnapshot:nil direction:1];
                    for (int f = 0; f < 40; ++f) {
                        [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.016]];
                        [ctrl relayoutImmediate];
                    }

                    // 27d. 1:1 Calendar Liquid Glass Weather Popover (DKGlassStyleLiquidSquircle + pointer bridge)
                    [ctrl presentWeatherPeekForTile:nil];
                    assert(ctrl.weatherPeekController.isVisible == YES);
                    assert(ctrl.weatherPeekController.glassStyle == DKGlassStyleLiquidSquircle);
                    NSRect wpFrame = ctrl.weatherPeekController.panelFrame;
                    assert(wpFrame.size.width >= 440.0 && wpFrame.size.height >= 230.0);
                    assert([ctrl.weatherPeekController containsOrBridgesScreenPoint:NSMakePoint(NSMidX(wpFrame), NSMidY(wpFrame))] == YES);
                    [ctrl.weatherPeekController dismissAnimated:NO];
                    assert(ctrl.weatherPeekController.isVisible == NO);

                    // 27e. Switching to Popover mode smoothly collapses inline Weather Pill
                    prefs.weatherDisplayStyle = DKWeatherDisplayStylePopover;
                    [ctrl actionsDidChangeDockPreferences:ctrl.actions];
                    for (int f = 0; f < 70; ++f) {
                        [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.016]];
                        [ctrl relayoutImmediate];
                    }
                    assert(ctrl.weatherPillRevealProgress < 0.05);

                    // 27f. 4-pill responsive compression (Mini Player + Messages + Calendar + Weather)
                    float w4MP = 0.0f, w4Msg = 0.0f, w4Cal = 0.0f, w4W = 0.0f;
                    [DKDockBarController computeResponsivePillScalesForScreenPrimary:1280.0
                                                                     desiredTileSize:56.0f
                                                                       baseTileUnits:22.0f
                                                                         orientation:DKOrientationBottom
                                                                   includeMiniPlayer:YES
                                                                 includeMessagesPill:YES
                                                                      msgAvatarCount:2
                                                                 includeCalendarPill:YES
                                                              calendarPillStandalone:YES
                                                                  includeWeatherPill:YES
                                                               weatherPillStandalone:YES
                                                                          outMPScale:&w4MP
                                                                         outMsgScale:&w4Msg
                                                                         outCalScale:&w4Cal
                                                                     outWeatherScale:&w4W];
                    assert(w4W < (DK_WEATHER_PILL_SCALE_H + 0.95f) && w4W >= 2.39f);

                    // 27g. Privacy hardening: coarse 0.01-deg coordinate quantization, WeatherKit entitlement probe,
                    //      and zero IP geolocation network requests when Location Services isn't granted
                    assert(fabs([DKWeatherMonitor quantizeCoordinateForPrivacy:10.823145] - 10.82) < 1e-6);
                    assert(fabs([DKWeatherMonitor quantizeCoordinateForPrivacy:-122.4194] - (-122.42)) < 1e-6);
                    assert([DKWeatherMonitor isAppleWeatherKitEntitled] == NO);
                    if (![DKWeatherMonitor hasLocationAccess]) {
                        DKWeatherMonitor *privMon = [[DKWeatherMonitor alloc] init];
                        [privMon start];
                        assert(privMon.isFetching == NO);
                        assert(privMon.locationAuthorizationRequired == YES);
                        [privMon stop];
                    }

                    // 27h. Sleep pauses weatherMonitor cleanly
                    [ctrl handleSystemWillSleep:nil];
                    assert(ctrl.weatherMonitor.isPaused == YES);
                    [ctrl handleSystemDidWake:nil];
                    [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.20]];
                    [ctrl.weatherMonitor injectTestSnapshot:nil];
                    printf("  Weather engine (WeatherKit/coarse-grid/zero-IP/WMO/thermal), Liquid Glass Pill, 2-column Popover & 4-pill compression tests passed\n");
                }

                // 28. Verify macOS 14-27 parity: forced Dark Glass Floor, era-calibrated tooltip & Stack Grid,
                //     CAFilter multiplyColor press-darken (regular + live glass), & exact separator span
                {
                    // 28a. Era-calibrated DKLabelWindow tooltip dimensions & corner radius
                    assert(fabs([DKLabelWindow minimumHeightForNativeGlass:YES] - 26.0) < 1e-4);
                    assert(fabs([DKLabelWindow minimumHeightForNativeGlass:NO] - 24.0) < 1e-4);
                    assert(fabs([DKLabelWindow preferredCornerRadiusForHeight:26.0 hasSubtitle:NO nativeGlass:YES] - 13.0) < 1e-4);
                    assert(fabs([DKLabelWindow preferredCornerRadiusForHeight:24.0 hasSubtitle:NO nativeGlass:NO] - 4.0) < 1e-4);

                    // 28b. CAFilter kCAFilterMultiplyColor(0.4) press-darken on DKTileLayer (zero opacity fade)
                    DKTileLayer *pressProbe = [[DKTileLayer alloc] init];
                    [pressProbe setPressedDimmed:YES animated:NO];
                    assert(pressProbe.pressed == YES);
                    if (NSClassFromString(@"CAFilter") != Nil) {
                        assert(pressProbe.imageLayer.filters.count == 1);
                        assert([[pressProbe.imageLayer.filters.firstObject valueForKey:@"name"] isEqualToString:@"darken"]);
                        assert(fabs(pressProbe.imageLayer.opacity - 1.0f) < 1e-4);
                    }
                    [pressProbe setPressedDimmed:NO animated:NO];
                    assert(pressProbe.pressed == NO);
                    assert(pressProbe.imageLayer.filters.count == 0);

                    // 28c. Live glass icon appIconPressed applies CAFilter even if set before foreground image
                    DKGlassFloorView *pressGlass = [[DKGlassFloorView alloc] initWithFrame:NSMakeRect(0, 0, 48, 48)];
                    pressGlass.glassStyle = DKGlassStyleAppIcon;
                    pressGlass.appIconPressed = YES;
                    CGColorSpaceRef pcs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
                    CGContextRef pctx = CGBitmapContextCreate(NULL, 32, 32, 8, 32 * 4, pcs,
                                                              kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
                    CGContextSetRGBFillColor(pctx, 1.0, 1.0, 1.0, 1.0);
                    CGContextFillRect(pctx, CGRectMake(0, 0, 32, 32));
                    CGImageRef pImg = CGBitmapContextCreateImage(pctx);
                    CGContextRelease(pctx);
                    CGColorSpaceRelease(pcs);
                    [pressGlass setAppIconForegroundImage:pImg compositingFilter:nil allowsColorMatching:YES prefersHighDynamic:NO iconPadding:4.0];
                    NSView *pressFg = nil;
                    for (NSView *sv in pressGlass.subviews) {
                        if (sv.layer.contents != nil) { pressFg = sv; break; }
                    }
                    assert(pressFg != nil);
                    if (NSClassFromString(@"CAFilter") != Nil) {
                        assert(pressFg.layer.filters.count == 1);
                        assert([[pressFg.layer.filters.firstObject valueForKey:@"name"] isEqualToString:@"darken"]);
                    }
                    pressGlass.appIconPressed = NO;
                    assert(pressFg.layer.filters.count == 0);
                    CGImageRelease(pImg);

                    // 28d. Exact Dock.app separator length: floorThickness - 2 * ceil(floorThickness * 0.125)
                    DKTileLayer *sepLayer = [[DKTileLayer alloc] init];
                    sepLayer.isSeparator = YES;
                    sepLayer.floorThickness = 72.0;
                    [sepLayer layoutForTileRect:CGRectMake(0, 0, 16, 60)
                                      tileInset:2.0
                                   baseTileSize:56.0f
                                    orientation:DKOrientationBottom
                                 darkAppearance:YES
                                          scale:2.0];
                    CGFloat expectedSepH = 72.0 - 2.0 * ceil(72.0 * 0.125); // 72 - 18 = 54pt
                    assert(fabs(CGRectGetHeight(sepLayer.separatorLineLayer.frame) - expectedSepH) < 0.5);

                    // 28e. Forced Dark Glass Floor when ClearLight / TintedLight is active under Light Mode
                    if (expectedNativeGlass) {
                        DKIconAppearanceMonitor *iMon = DKIconAppearanceMonitor.sharedMonitor;
                        NSAppearance *savedWinApp = ctrl.dockWindow.appearance;
                        BOOL savedDark = model.darkAppearance;
                        ctrl.dockWindow.appearance = [NSAppearance appearanceNamed:NSAppearanceNameAqua];
                        model.darkAppearance = NO;
                        [iMon applyIconAppearanceTheme:4 tintColorName:0 otherTintColor:NULL appearanceTheme:0]; // ClearLight
                        [ctrl relayoutImmediate];
                        assert(ctrl.floorView.darkAppearance == YES);
                        [iMon applyIconAppearanceTheme:7 tintColorName:6 otherTintColor:NULL appearanceTheme:0]; // TintedLight
                        [ctrl relayoutImmediate];
                        assert(ctrl.floorView.darkAppearance == YES);
                        [iMon applyIconAppearanceTheme:1 tintColorName:0 otherTintColor:NULL appearanceTheme:0]; // DefaultLight
                        [ctrl relayoutImmediate];
                        assert(ctrl.floorView.darkAppearance == NO);
                        ctrl.dockWindow.appearance = savedWinApp;
                        model.darkAppearance = savedDark;
                        [iMon refreshNow];
                        [ctrl relayoutImmediate];
                    }

                    // 28f. Stack Grid panel uses DKGlassFloorView (r=26pt) on macOS 26/27 & NSVisualEffectView (r=16pt) on 14/15
                    NSString *gridTmp = [NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"cove-grid-glass-%@", NSUUID.UUID.UUIDString]];
                    [NSFileManager.defaultManager createDirectoryAtPath:gridTmp withIntermediateDirectories:YES attributes:nil error:nil];
                    [@"sample" writeToFile:[gridTmp stringByAppendingPathComponent:@"doc.txt"] atomically:YES encoding:NSUTF8StringEncoding error:nil];
                    DKTileRecord *gRec = [[DKTileRecord alloc] init];
                    gRec.kind = DKTileKindFolder;
                    gRec.path = gridTmp;
                    gRec.label = @"GridGlass";
                    gRec.showAs = DKStackShowAsGrid;
                    DKTile *gTile = [DKTile tileFromRecord:gRec];
                    [ctrl.stackController openStackForTile:gTile
                                          anchorScreenRect:NSMakeRect(NSMaxX(sc.visibleFrame) - 120.0, sc.visibleFrame.origin.y + 8.0, 56.0, 56.0)
                                               orientation:DKOrientationBottom
                                                    screen:sc
                                             pinnedByClick:YES];
                    assert(ctrl.stackController.isExpanded == YES);
                    NSWindow *gridWin = nil;
                    NSRect gpFrame = ctrl.stackController.panelFrame;
                    for (NSWindow *w in NSApp.windows) {
                        if (fabs(NSMinX(w.frame) - NSMinX(gpFrame)) < 1.0 &&
                            fabs(NSWidth(w.frame) - NSWidth(gpFrame)) < 1.0 &&
                            fabs(NSHeight(w.frame) - NSHeight(gpFrame)) < 1.0) {
                            gridWin = w;
                            break;
                        }
                    }
                    assert(gridWin != nil);
                    BOOL foundExpectedGridBg = NO;
                    for (NSView *sv in gridWin.contentView.subviews) {
                        if (expectedNativeGlass && [sv isKindOfClass:DKGlassFloorView.class]) {
                            DKGlassFloorView *gv = (DKGlassFloorView *)sv;
                            assert(gv.glassStyle == DKGlassStyleLiquidSquircle);
                            assert(fabs(gv.cornerRadius - 26.0) < 0.1);
                            foundExpectedGridBg = YES;
                        } else if (!expectedNativeGlass && [sv isKindOfClass:NSVisualEffectView.class]) {
                            assert(fabs(sv.layer.cornerRadius - 16.0) < 0.1);
                            foundExpectedGridBg = YES;
                        }
                    }
                    assert(foundExpectedGridBg == YES);
                    [ctrl.stackController dismissAnimated:NO];
                    [NSFileManager.defaultManager removeItemAtPath:gridTmp error:nil];

                    printf("  macOS 14-27 parity tests passed (Dark Glass Floor, tooltips, Stack Grid r=26, multiplyColor press, separator span)\n");
                }

                // 29. Verify exact Dock.app resize bounds (28pt standard / 40pt inline-pill floor, screen-fit ceiling,
                //     Option-drag 16pt snap) AND compact inline pill non-overflow / non-overlap invariants
                {
                    // 29a. Dock separator resize bounds & Option-drag 16pt snapping
                    assert(fabsf([DKDockBarController minimumInteractiveTileSizeWithInlinePills:NO] - 28.0f) < 0.01f);
                    assert(fabsf([DKDockBarController minimumInteractiveTileSizeWithInlinePills:YES] - 40.0f) < 0.01f);

                    float clampedNoPills = [DKDockBarController clampedInteractiveResizeTileSizeForRawSize:16.0f
                                                                                            hasInlinePills:NO
                                                                                             screenPrimary:1512.0
                                                                                                totalUnits:14.0f
                                                                                               modernGlass:YES
                                                                                                optionHeld:NO];
                    assert(fabsf(clampedNoPills - 28.0f) < 0.01f);

                    float clampedWithPills = [DKDockBarController clampedInteractiveResizeTileSizeForRawSize:16.0f
                                                                                              hasInlinePills:YES
                                                                                               screenPrimary:1512.0
                                                                                                  totalUnits:18.0f
                                                                                                 modernGlass:YES
                                                                                                  optionHeld:NO];
                    assert(fabsf(clampedWithPills - 40.0f) < 0.01f);

                    // Screen-fit upper bound on a crowded 1280pt screen (30 units)
                    float maxFit1280 = [DKDockBarController maximumFitTileSizeForScreenPrimary:1280.0
                                                                                    totalUnits:30.0f
                                                                                   modernGlass:YES];
                    assert(maxFit1280 >= 28.0f && maxFit1280 < 50.0f);
                    float clampedBig = [DKDockBarController clampedInteractiveResizeTileSizeForRawSize:128.0f
                                                                                        hasInlinePills:YES
                                                                                         screenPrimary:1280.0
                                                                                            totalUnits:30.0f
                                                                                           modernGlass:YES
                                                                                            optionHeld:NO];
                    assert(fabsf(clampedBig - maxFit1280) < 0.01f);

                    // Option-drag snaps cleanly to 16pt multiples within [effMin, effMax]
                    float snapped58 = [DKDockBarController clampedInteractiveResizeTileSizeForRawSize:58.0f
                                                                                       hasInlinePills:YES
                                                                                        screenPrimary:1920.0
                                                                                           totalUnits:16.0f
                                                                                          modernGlass:YES
                                                                                           optionHeld:YES];
                    assert(fabsf(snapped58 - 48.0f) < 0.01f);
                    float snapped72 = [DKDockBarController clampedInteractiveResizeTileSizeForRawSize:72.0f
                                                                                       hasInlinePills:YES
                                                                                        screenPrimary:1920.0
                                                                                           totalUnits:16.0f
                                                                                          modernGlass:YES
                                                                                           optionHeld:YES];
                    assert(fabsf(snapped72 - 64.0f) < 0.01f);

                    // 29b. Compact DKMessagesPillLayer non-overflow invariants (26pt, 34pt, 44pt, 56pt)
                    DKMessagesPillLayer *msgCompact = [[DKMessagesPillLayer alloc] init];
                    msgCompact.revealProgress = 1.0;
                    NSMutableArray<DKUnreadMessageThread *> *threeThreads = [NSMutableArray array];
                    for (NSInteger ti = 0; ti < 3; ++ti) {
                        DKUnreadMessageThread *th = [[DKUnreadMessageThread alloc] init];
                        th.chatGUID = [NSString stringWithFormat:@"iMessage;-;chat-%ld", (long)ti];
                        th.handleID = [NSString stringWithFormat:@"alex%ld@example.com", (long)ti];
                        th.displayName = [NSString stringWithFormat:@"Alex %ld", (long)ti];
                        th.previewText = @"Hello";
                        th.unreadCount = 1;
                        th.avatarImage = calIcon;
                        [threeThreads addObject:th];
                    }
                    msgCompact.threads = threeThreads;
                    CGFloat testHeights[] = { 26.0, 34.0, 44.0, 56.0 };
                    for (size_t hi = 0; hi < 4; ++hi) {
                        CGFloat h = testHeights[hi];
                        CGRect tileR = CGRectMake(0.0, 0.0, h, h);
                        CGRect pillR = CGRectMake(0.0, 0.0, h * 4.0, h);
                        [msgCompact layoutForPillRect:pillR
                                    messagesTileFrame:tileR
                                            tileInset:2.0
                                          orientation:DKOrientationBottom
                                       darkAppearance:YES
                                                scale:2.0];
                        for (NSInteger si = 0; si < 3; ++si) {
                            id slotObj = msgCompact.slots[(NSUInteger)si];
                            CALayer *col = [slotObj valueForKey:@"columnLayer"];
                            CALayer *av = [slotObj valueForKey:@"avatarContainerLayer"];
                            CATextLayer *nm = [slotObj valueForKey:@"nameLayer"];
                            assert(col.hidden == NO);
                            CGFloat colH = CGRectGetHeight(col.frame);
                            assert(CGRectGetMinY(av.frame) >= -0.25);
                            assert(CGRectGetMaxY(av.frame) <= colH + 0.25);
                            if (h < 40.0) {
                                assert(nm.hidden == YES);
                            } else if (h >= 50.0) {
                                assert(nm.hidden == NO);
                                assert(CGRectGetMinY(nm.frame) >= -0.25);
                                assert(CGRectGetMaxY(nm.frame) <= CGRectGetMinY(av.frame) + 0.5);
                            }
                        }
                    }

                    // 29c. Compact DKMiniPlayerLayer non-overflow & zero title/button overlap (26pt, 34pt, 44pt, 56pt)
                    DKMiniPlayerLayer *mpCompact = [[DKMiniPlayerLayer alloc] init];
                    mpCompact.revealProgress = 1.0;
                    DKNowPlayingSnapshot *mpSnap = [[DKNowPlayingSnapshot alloc] init];
                    mpSnap.title = @"#记事本陈慧琳 Classic Mix";
                    mpSnap.artist = @"WXM";
                    mpSnap.playing = YES;
                    mpSnap.duration = 210.0;
                    mpSnap.elapsedTime = 64.0;
                    mpSnap.playbackRate = 1.0;
                    mpSnap.artworkImage = calIcon;
                    [mpCompact applySnapshot:mpSnap trackChanged:YES direction:0 animated:NO];
                    for (size_t hi = 0; hi < 4; ++hi) {
                        CGFloat h = testHeights[hi];
                        CGRect cardR = CGRectMake(0.0, 0.0, MAX(120.0, h * 3.1), h);
                        [mpCompact layoutForCardRect:cardR
                                           tileInset:2.0
                                         orientation:DKOrientationBottom
                                      darkAppearance:YES
                                               scale:2.0];
                        CGFloat fullH = CGRectGetHeight(mpCompact.bounds);
                        assert(CGRectGetMinY(mpCompact.artworkContainer.frame) >= -0.25);
                        assert(CGRectGetMaxY(mpCompact.artworkContainer.frame) <= fullH + 0.25);
                        assert(mpCompact.playBgLayer.hidden == NO);
                        assert(CGRectGetMinY(mpCompact.playBgLayer.frame) >= -0.25);
                        assert(CGRectGetMaxY(mpCompact.playBgLayer.frame) <= fullH + 0.25);
                        if (fullH < 42.0) {
                            // Ultra-compact single-row mode: controls sit strictly to the right of title, no timestamp
                            assert(mpCompact.timeLabelLayer.hidden == YES);
                            assert(!CGRectIntersectsRect(mpCompact.marqueeClipLayer.frame, mpCompact.playBgLayer.frame));
                            if (!mpCompact.prevBgLayer.hidden) {
                                assert(!CGRectIntersectsRect(mpCompact.marqueeClipLayer.frame, mpCompact.prevBgLayer.frame));
                            }
                            if (!mpCompact.nextBgLayer.hidden) {
                                assert(!CGRectIntersectsRect(mpCompact.marqueeClipLayer.frame, mpCompact.nextBgLayer.frame));
                            }
                        } else {
                            // Standard 2-row mode: controls strictly below marquee title, zero overlap!
                            assert(CGRectGetMaxY(mpCompact.playBgLayer.frame) <= CGRectGetMinY(mpCompact.marqueeClipLayer.frame) + 0.5);
                            assert(CGRectGetMaxY(mpCompact.marqueeClipLayer.frame) <= fullH + 0.25);
                        }
                    }

                    // 29d. Compact DKCalendarPillLayer & DKWeatherPillLayer geometry + real pixel rasterization check
                    DKCalendarPillLayer *calCompact = [[DKCalendarPillLayer alloc] init];
                    calCompact.revealProgress = 1.0;
                    calCompact.hasCalendarAccess = YES;
                    calCompact.referenceDate = NSDate.date;
                    DKCalendarEventSummary *ev = [[DKCalendarEventSummary alloc] init];
                    ev.title = @"Aviation Law";
                    ev.startDate = [NSDate dateWithTimeIntervalSinceNow:1800.0];
                    ev.endDate = [NSDate dateWithTimeIntervalSinceNow:5400.0];
                    ev.calendarColor = NSColor.systemBlueColor;
                    calCompact.todayEvents = @[ev];

                    DKWeatherPillLayer *wCompact = [[DKWeatherPillLayer alloc] init];
                    wCompact.revealProgress = 1.0;
                    DKWeatherSnapshot *wSnap = [[DKWeatherSnapshot alloc] init];
                    wSnap.cityName = @"Ho Chi Minh";
                    wSnap.currentTempC = 29.0;
                    wSnap.conditionName = @"Partly Cloudy";
                    wSnap.lowTempC = 25.0;
                    wSnap.highTempC = 33.0;
                    wCompact.snapshot = wSnap;

                    for (size_t hi = 0; hi < 4; ++hi) {
                        CGFloat h = testHeights[hi];
                        CGRect tileR = CGRectMake(0.0, 0.0, h, h);
                        CGRect pillR = CGRectMake(0.0, 0.0, MAX(120.0, h * 3.1), h);
                        [calCompact layoutForPillRect:pillR
                                    calendarTileFrame:tileR
                                            tileInset:2.0
                                          orientation:DKOrientationBottom
                                       darkAppearance:YES
                                                scale:2.0];
                        CGFloat calH = CGRectGetHeight(calCompact.bounds);
                        assert(calCompact.titleLayer.hidden == NO);
                        assert(CGRectGetMinY(calCompact.titleLayer.frame) >= -0.25);
                        assert(CGRectGetMaxY(calCompact.titleLayer.frame) <= calH + 0.25);
                        if (!calCompact.subtitleLayer.hidden) {
                            assert(CGRectGetMinY(calCompact.subtitleLayer.frame) >= -0.25);
                            assert(CGRectGetMaxY(calCompact.subtitleLayer.frame) <= CGRectGetMinY(calCompact.titleLayer.frame) + 0.5);
                        }

                        // Rasterize DKCalendarPillLayer into an offscreen bitmap to prove white text pixels draw!
                        if (hi == 1 || hi == 2) {
                            size_t bw = (size_t)ceil(CGRectGetWidth(calCompact.bounds) * 2.0);
                            size_t bh = (size_t)ceil(CGRectGetHeight(calCompact.bounds) * 2.0);
                            CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
                            CGContextRef ctx = CGBitmapContextCreate(NULL, bw, bh, 8, bw * 4, cs,
                                                                     kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
                            CGColorSpaceRelease(cs);
                            assert(ctx != NULL);
                            CGContextScaleCTM(ctx, 2.0, 2.0);
                            [calCompact renderInContext:ctx];
                            const uint8_t *px = (const uint8_t *)CGBitmapContextGetData(ctx);
                            size_t brightTextPx = 0;
                            size_t startX = (size_t)MAX(0.0, floor(CGRectGetMinX(calCompact.titleLayer.frame) * 2.0));
                            for (size_t y = 0; y < bh; ++y) {
                                for (size_t x = startX; x < bw; ++x) {
                                    const uint8_t *p = px + (y * bw + x) * 4;
                                    if (p[3] > 60 && ((int)p[0] + (int)p[1] + (int)p[2]) > 360) {
                                        brightTextPx++;
                                    }
                                }
                            }
                            CGContextRelease(ctx);
                            assert(brightTextPx > 25);
                        }

                        [wCompact layoutForPillRect:pillR
                                   weatherTileFrame:tileR
                                          tileInset:2.0
                                        orientation:DKOrientationBottom
                                     darkAppearance:YES
                                              scale:2.0];
                        CGFloat wH = CGRectGetHeight(wCompact.bounds);
                        assert(wCompact.titleLayer.hidden == NO);
                        assert(CGRectGetMinY(wCompact.titleLayer.frame) >= -0.25);
                        assert(CGRectGetMaxY(wCompact.titleLayer.frame) <= wH + 0.25);
                        if (!wCompact.subtitleLayer.hidden) {
                            assert(CGRectGetMinY(wCompact.subtitleLayer.frame) >= -0.25);
                            assert(CGRectGetMaxY(wCompact.subtitleLayer.frame) <= CGRectGetMinY(wCompact.titleLayer.frame) + 0.5);
                        }
                    }

                    printf("  Dock resize bounds (28/40pt floor, screen-fit, Option 16pt snap) & compact inline pill non-overflow/raster tests passed\n");
                }

                // 30. Verify anti-ping-pong steady-state drag-reorder hysteresis, moving Calendar & Messages pills
                //     freely past the separator with zero duplicate icons, and live Settings Recents toggle
                {
                    // 30a. Mathematically ping-pong-free steady-state reorder hysteresis (LTR horizontal + vertical)
                    CGFloat centersH[6] = { 25.0, 75.0, 125.0, 175.0, 225.0, 275.0 };
                    CGFloat hyst = 7.0;
                    // Inside deadband (180 <= 175 + 7) -> stays at 2
                    assert([DKDockBarController steadyDragReorderTargetIndexForCurrentIndex:2 pointerPrimary:180.0
                                                                                slotCenters:centersH count:6 minIndex:1 maxIndex:5
                                                                                 hysteresis:hyst primaryIncreasing:YES] == 2);
                    // Crosses 175 + 7 = 182 -> cleanly moves to 3
                    assert([DKDockBarController steadyDragReorderTargetIndexForCurrentIndex:2 pointerPrimary:183.0
                                                                                slotCenters:centersH count:6 minIndex:1 maxIndex:5
                                                                                 hysteresis:hyst primaryIncreasing:YES] == 3);
                    // Post-swap at index 3 (neighbor now at index 2 center=125): staying at 183 or wiggling back to 120 NEVER bounces!
                    assert([DKDockBarController steadyDragReorderTargetIndexForCurrentIndex:3 pointerPrimary:183.0
                                                                                slotCenters:centersH count:6 minIndex:1 maxIndex:5
                                                                                 hysteresis:hyst primaryIncreasing:YES] == 3);
                    assert([DKDockBarController steadyDragReorderTargetIndexForCurrentIndex:3 pointerPrimary:120.0
                                                                                slotCenters:centersH count:6 minIndex:1 maxIndex:5
                                                                                 hysteresis:hyst primaryIncreasing:YES] == 3);
                    // Crossing 125 - 7 = 118 cleanly moves back to 2
                    assert([DKDockBarController steadyDragReorderTargetIndexForCurrentIndex:3 pointerPrimary:117.0
                                                                                slotCenters:centersH count:6 minIndex:1 maxIndex:5
                                                                                 hysteresis:hyst primaryIncreasing:YES] == 2);
                    // Suppressed slot (-1e9) is skipped smoothly
                    CGFloat centersSup[5] = { 25.0, 75.0, -1e9, 125.0, 175.0 };
                    assert([DKDockBarController steadyDragReorderTargetIndexForCurrentIndex:1 pointerPrimary:135.0
                                                                                slotCenters:centersSup count:5 minIndex:1 maxIndex:4
                                                                                 hysteresis:hyst primaryIncreasing:YES] == 3);
                    // Vertical Dock (top-to-bottom: decreasing Y = increasing index)
                    CGFloat centersV[4] = { 300.0, 250.0, 200.0, 150.0 };
                    assert([DKDockBarController steadyDragReorderTargetIndexForCurrentIndex:1 pointerPrimary:195.0
                                                                                slotCenters:centersV count:4 minIndex:1 maxIndex:3
                                                                                 hysteresis:hyst primaryIncreasing:NO] == 1);
                    assert([DKDockBarController steadyDragReorderTargetIndexForCurrentIndex:1 pointerPrimary:192.0
                                                                                slotCenters:centersV count:4 minIndex:1 maxIndex:3
                                                                                 hysteresis:hyst primaryIncreasing:NO] == 2);

                    // 30b. Calendar & Messages pills can move past mainSeparatorTile into the right section with zero duplicate icons
                    prefs.showCalendarWidget = YES;
                    prefs.calendarDisplayStyle = DKCalendarDisplayStyleInlineDock;
                    prefs.showMessagesPill = YES;
                    [ctrl actionsDidChangeDockPreferences:ctrl.actions];
                    [ctrl.messagesMonitor injectTestThreads:[DKMessagesMonitor samplePreviewThreads]];
                    for (int f = 0; f < 55; ++f) {
                        [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.015]];
                        [ctrl relayoutImmediate];
                    }
                    NSInteger rightSlot = (NSInteger)model.allTiles.count;
                    assert([ctrl moveWidgetPillWithKey:@"calendar" toDockIndex:rightSlot] == YES);
                    assert([ctrl moveWidgetPillWithKey:@"messages" toDockIndex:rightSlot] == YES);
                    [ctrl relayoutImmediate];
                    DKTile *pinnedCal = [model tileForBundleIdentifier:@"com.apple.iCal"];
                    DKTile *pinnedMsg = [model tileForBundleIdentifier:@"com.apple.MobileSMS"];
                    assert(ctrl.calendarPillLayer.standaloneMode == YES);
                    assert(ctrl.messagesPillLayer.standaloneMode == YES);
                    if (pinnedCal) assert(pinnedCal.layer.hidden == YES);
                    if (pinnedMsg) assert(pinnedMsg.layer.hidden == YES);
                    assert(!CGRectIsEmpty(ctrl.calendarPillCurrentFrame));
                    assert(!CGRectIsEmpty(ctrl.messagesPillCurrentFrame));
                    assert(CGRectGetMinX(ctrl.calendarPillCurrentFrame) > CGRectGetMaxX(model.mainSeparatorTile.currentFrame) - 1.0);
                    assert(CGRectGetMinX(ctrl.messagesPillCurrentFrame) > CGRectGetMaxX(model.mainSeparatorTile.currentFrame) - 1.0);
                    assert(!CGRectIntersectsRect(ctrl.calendarPillCurrentFrame, ctrl.messagesPillCurrentFrame));

                    // Reset back to attached (-1) and verify pinned tiles reappear cleanly
                    assert([ctrl moveWidgetPillWithKey:@"calendar" toDockIndex:-1] == YES);
                    assert([ctrl moveWidgetPillWithKey:@"messages" toDockIndex:-1] == YES);
                    [ctrl relayoutImmediate];
                    if (pinnedCal) assert(pinnedCal.layer.hidden == NO);
                    if (pinnedMsg) assert(pinnedMsg.layer.hidden == NO);
                    [ctrl.messagesMonitor injectTestThreads:@[]];

                    // 30c. Live Settings toggle for "Show Suggested and Recent Apps" hides/shows Recent tiles immediately
                    prefs.showRecents = YES;
                    [ctrl actionsDidChangeDockPreferences:ctrl.actions];
                    double recMs = CACurrentMediaTime() * 1000.0;
                    [model simulateUnpinnedAppWillLaunchWithBundleID:@"com.example.recent.toggle"
                                                                path:@"/Applications/RecentToggle.app"
                                                               label:@"RecentToggle"
                                                                 pid:55443
                                                                atMs:recMs];
                    [model simulateUnpinnedAppDidLaunchWithPID:55443 bundleID:@"com.example.recent.toggle"];
                    [model simulateUnpinnedAppDidTerminateWithPID:55443 bundleID:@"com.example.recent.toggle" atMs:recMs + 100.0];
                    BOOL (^hasRecentTile)(void) = ^BOOL {
                        for (DKTile *t in model.allTiles) {
                            if (t.kind == DKTileKindRecentApp && [t.bundleIdentifier isEqualToString:@"com.example.recent.toggle"]) {
                                return YES;
                            }
                        }
                        return NO;
                    };
                    assert(hasRecentTile() == YES);
                    prefs.showRecents = NO;
                    [ctrl actionsDidChangeDockPreferences:ctrl.actions];
                    assert(hasRecentTile() == NO);
                    prefs.showRecents = YES;
                    [ctrl actionsDidChangeDockPreferences:ctrl.actions];
                    assert(hasRecentTile() == YES);

                    printf("  Anti-ping-pong drag reorder, Calendar/Messages cross-separator move & live Recents toggle tests passed\n");
                }

                // 31. Dock-Anchored Liquid Glass Bezel HUD (Unified Path, Rolling Digits, Sun/Speaker Motion, Click-Through & Auto-Dismiss)
                {
                    // 31a. Unified Dock + Inverted-Notch Ear CGPath geometry & standalone bottom-bezel path
                    CGPathRef fusedPath = [DKGlassFloorView createUnifiedDockPathForSize:CGSizeMake(600.0, 96.0)
                                                                              dockHeight:60.0
                                                                        dockCornerRadius:22.0
                                                                              earCenterX:300.0
                                                                                earWidth:292.0
                                                                               earHeight:36.0
                                                                         earCornerRadius:13.0
                                                                         earFilletRadius:13.0];
                    assert(fusedPath != NULL);
                    CGRect fusedBox = CGPathGetBoundingBox(fusedPath);
                    assert(fabs(fusedBox.size.width - 600.0) < 0.5);
                    assert(fabs(fusedBox.size.height - 96.0) < 0.5);
                    CGPathRelease(fusedPath);

                    CGPathRef flatPath = [DKGlassFloorView createUnifiedDockPathForSize:CGSizeMake(600.0, 60.0)
                                                                             dockHeight:60.0
                                                                       dockCornerRadius:22.0
                                                                             earCenterX:300.0
                                                                               earWidth:292.0
                                                                              earHeight:0.0
                                                                        earCornerRadius:13.0
                                                                        earFilletRadius:13.0];
                    assert(flatPath != NULL);
                    CGRect flatBox = CGPathGetBoundingBox(flatPath);
                    assert(fabs(flatBox.size.height - 60.0) < 0.5);
                    CGPathRelease(flatPath);

                    CGPathRef standalonePath = [DKGlassFloorView createStandaloneBezelNotchPathForSize:CGSizeMake(316.0, 36.0)
                                                                                       topCornerRadius:13.0
                                                                                          filletRadius:12.0];
                    assert(standalonePath != NULL);
                    CGRect sbBox = CGPathGetBoundingBox(standalonePath);
                    assert(fabs(sbBox.size.width - 316.0) < 0.5);
                    assert(fabs(sbBox.size.height - 36.0) < 0.5);
                    CGPathRelease(standalonePath);

                    // 31b. DKBezelHUDLayer rolling digits, muted transition, sun rotation, and scrub bar hit math
                    DKBezelHUDLayer *hudLayer = [[DKBezelHUDLayer alloc] init];
                    hudLayer.revealProgress = 1.0;
                    [hudLayer layoutForEarRect:CGRectMake(0.0, 0.0, 292.0, 36.0) darkAppearance:YES scale:2.0];

                    DKSystemHUDEvent *v84 = [[DKSystemHUDEvent alloc] init];
                    v84.kind = DKSystemHUDKindVolume;
                    v84.value = 0.84f;
                    v84.direction = 1;
                    [hudLayer applyEvent:v84 animated:NO];
                    assert([hudLayer.displayedTitle isEqualToString:@"Volume"]);
                    assert([hudLayer.displayedNumericString isEqualToString:@"84"]);
                    assert(hudLayer.displayedPercent == 84);

                    DKSystemHUDEvent *v85 = [[DKSystemHUDEvent alloc] init];
                    v85.kind = DKSystemHUDKindVolume;
                    v85.value = 0.85f;
                    v85.direction = 1;
                    [hudLayer applyEvent:v85 animated:YES];
                    if (!NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) {
                        assert(hudLayer.isRollingDigits == YES);
                    }
                    for (int t = 0; t < 40; ++t) {
                        [hudLayer tickVisualsWithDeltaSeconds:1.0 / 60.0];
                    }
                    assert(hudLayer.isRollingDigits == NO);
                    assert([hudLayer.displayedNumericString isEqualToString:@"85"]);

                    DKSystemHUDEvent *mutedEv = [[DKSystemHUDEvent alloc] init];
                    mutedEv.kind = DKSystemHUDKindVolume;
                    mutedEv.value = 0.0f;
                    mutedEv.muted = YES;
                    mutedEv.direction = -1;
                    [hudLayer applyEvent:mutedEv animated:YES];
                    assert([hudLayer.displayedTitle isEqualToString:@"Muted"]);
                    assert([hudLayer.displayedNumericString isEqualToString:@"0"]);

                    DKSystemHUDEvent *b35 = [[DKSystemHUDEvent alloc] init];
                    b35.kind = DKSystemHUDKindBrightness;
                    b35.value = 0.35f;
                    b35.direction = 1;
                    [hudLayer applyEvent:b35 animated:NO];
                    assert([hudLayer.displayedTitle isEqualToString:@"Brightness"]);
                    assert([hudLayer.displayedNumericString isEqualToString:@"35"]);
                    CGFloat sunRot35 = hudLayer.sunRotationRadians;

                    DKSystemHUDEvent *b75 = [[DKSystemHUDEvent alloc] init];
                    b75.kind = DKSystemHUDKindBrightness;
                    b75.value = 0.75f;
                    b75.direction = 1;
                    [hudLayer applyEvent:b75 animated:YES];
                    for (int t = 0; t < 60; ++t) {
                        [hudLayer tickVisualsWithDeltaSeconds:1.0 / 60.0];
                    }
                    assert([hudLayer.displayedNumericString isEqualToString:@"75"]);
                    assert(fabs(hudLayer.sunRotationRadians) > fabs(sunRot35) + 0.35);

                    CGRect barFrame = hudLayer.progressTrackFrame;
                    assert(barFrame.size.width >= 40.0);
                    CGPoint barLeft = CGPointMake(CGRectGetMinX(barFrame), CGRectGetMidY(barFrame));
                    CGPoint barMid = CGPointMake(CGRectGetMidX(barFrame), CGRectGetMidY(barFrame));
                    CGPoint barRight = CGPointMake(CGRectGetMaxX(barFrame), CGRectGetMidY(barFrame));
                    assert([hudLayer containsProgressBarLocalPoint:barMid] == YES);
                    assert(fabsf([hudLayer progressFractionAtLocalPoint:barLeft] - 0.0f) < 0.02f);
                    assert(fabsf([hudLayer progressFractionAtLocalPoint:barMid] - 0.5f) < 0.02f);
                    assert(fabsf([hudLayer progressFractionAtLocalPoint:barRight] - 1.0f) < 0.02f);

                    // 31c. Full DKDockBarController fused Liquid Glass ear expand -> precision click-through -> auto-dismiss
                    prefs.orientation = DKOrientationBottom;
                    prefs.autohide = NO;
                    prefs.showBezelHUD = YES;
                    [ctrl actionsDidChangeDockPreferences:ctrl.actions];
                    ctrl.bezelHUDDismissDelay = 0.55;
                    [ctrl relayoutImmediate];
                    CGFloat baseFloorH = ctrl.floorView.frame.size.height;
                    assert(ctrl.floorView.bezelEarHeight < 0.5);

                    [ctrl previewBezelHUDKind:DKSystemHUDKindVolume value:0.85f muted:NO direction:1];
                    for (int f = 0; f < 40; ++f) {
                        [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.008]];
                        [ctrl relayoutImmediate];
                        if (ctrl.bezelHUDRevealProgress > 0.90) break;
                    }
                    assert(ctrl.bezelHUDRevealProgress > 0.85);
                    assert(ctrl.floorView.bezelEarHeight > 28.0);
                    assert(ctrl.floorView.frame.size.height > baseFloorH + 28.0);
                    assert(!ctrl.bezelHUDLayer.hidden);
                    assert([ctrl.bezelHUDLayer.displayedNumericString isEqualToString:@"85"]);
                    assert(!CGRectIsEmpty(ctrl.bezelHUDCurrentFrame));

                    // Precision click-through: empty transparent air left of the 292pt ear must NEVER capture mouse!
                    NSPoint emptyAirLocal = NSMakePoint(ctrl.floorView.frame.origin.x + 12.0,
                                                        CGRectGetMidY(ctrl.bezelHUDCurrentFrame));
                    if (emptyAirLocal.x < CGRectGetMinX(ctrl.bezelHUDCurrentFrame) - 8.0) {
                        NSPoint emptyAirScreen = [ctrl.dockWindow convertPointToScreen:emptyAirLocal];
                        assert([ctrl shouldDockWindowCaptureMouseAtScreenPoint:emptyAirScreen] == NO);
                    }
                    NSPoint earCenterLocal = NSMakePoint(CGRectGetMidX(ctrl.bezelHUDCurrentFrame),
                                                         CGRectGetMidY(ctrl.bezelHUDCurrentFrame));
                    NSPoint earCenterScreen = [ctrl.dockWindow convertPointToScreen:earCenterLocal];
                    assert([ctrl shouldDockWindowCaptureMouseAtScreenPoint:earCenterScreen] == YES);

                    // Wait for auto-dismiss timer + collapse spring to return Dock floor seamlessly back to flat height
                    NSDate *collapseDL = [NSDate dateWithTimeIntervalSinceNow:2.5];
                    while ((ctrl.bezelHUDRevealProgress >= 0.01 || ctrl.floorView.bezelEarHeight >= 0.5) && [collapseDL timeIntervalSinceNow] > 0) {
                        [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.015]];
                        [ctrl relayoutImmediate];
                    }
                    assert(ctrl.bezelHUDRevealProgress < 0.05);
                    assert(ctrl.floorView.bezelEarHeight < 0.5);
                    assert(ctrl.bezelHUDLayer.hidden == YES);
                    assert(fabs(ctrl.floorView.frame.size.height - baseFloorH) < 1.5);

                    // Disabling showBezelHUD must suppress incoming events cleanly
                    prefs.showBezelHUD = NO;
                    [ctrl actionsDidChangeDockPreferences:ctrl.actions];
                    [ctrl.systemHUDMonitor injectTestEventOfKind:DKSystemHUDKindBrightness value:0.50f muted:NO direction:1];
                    [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
                    [ctrl relayoutImmediate];
                    assert(ctrl.bezelHUDRevealProgress < 0.05);
                    assert(ctrl.floorView.bezelEarHeight < 0.5);

                    prefs.showBezelHUD = YES;
                    [ctrl actionsDidChangeDockPreferences:ctrl.actions];
                    printf("  Dock-anchored Liquid Glass Bezel HUD (path, roll digits, sun/speaker motion, click-through & lifecycle) tests passed\n");
                }

                // 32. Trash drop target (files + .app bundles, generous end-cap hit zone & anti-Trash App Group guard)
                {
                    [ctrl relayoutImmediate];
                    DKTile *trash = model.trashTile;
                    assert(trash != nil && !CGRectIsEmpty(trash.currentFrame));
                    NSPoint trashCenter = NSMakePoint(CGRectGetMidX(trash.currentFrame), CGRectGetMidY(trash.currentFrame));
                    NSPoint trashRightCap = NSMakePoint(CGRectGetMaxX(trash.currentFrame) + 12.0, CGRectGetMidY(trash.currentFrame));

                    // Trash drop zone covers Trash tile + right floor end-cap and NEVER merges with App Groups
                    assert([ctrl isLocalPointInTrashDropZone:trashCenter] == YES);
                    assert([ctrl isLocalPointInTrashDropZone:trashRightCap] == YES);
                    DKTile *someApp = nil;
                    for (DKTile *t in model.allTiles) {
                        if (t.kind == DKTileKindApplication && !t.isFinder) { someApp = t; break; }
                    }
                    assert(someApp != nil);
                    assert([ctrl mergeCandidateForDraggedTile:someApp atLocalPoint:trashCenter] == nil);
                    assert([ctrl mergeCandidateForDraggedTile:trash atLocalPoint:NSMakePoint(CGRectGetMidX(someApp.currentFrame), CGRectGetMidY(someApp.currentFrame))] == nil);

                    // Dropping an external .app bundle OR regular file onto Trash resolves to trashTile (NEVER nil/pin!)
                    NSURL *extApp = [NSURL fileURLWithPath:@"/Applications/DummyTest.app"];
                    NSURL *extDoc = [NSURL fileURLWithPath:@"/tmp/dummy.txt"];
                    assert([ctrl dropTargetTileForFileURLs:@[extApp] atLocalPoint:trashCenter allAppBundles:YES allVolumes:NO] == trash);
                    assert([ctrl dropTargetTileForFileURLs:@[extApp] atLocalPoint:trashRightCap allAppBundles:YES allVolumes:NO] == trash);
                    assert([ctrl dropTargetTileForFileURLs:@[extDoc] atLocalPoint:trashCenter allAppBundles:NO allVolumes:NO] == trash);
                    [ctrl setTrashDropTargetActive:YES isInternalDrag:NO commandHeld:NO];
                    assert(trash.layer.mergeTargetHighlighted == NO);
                    [ctrl setTrashDropTargetActive:NO isInternalDrag:NO commandHeld:NO];
                    printf("  Trash drop zone & anti-Trash App Group guard tests passed\n");
                }

                // 33. Brightness Sun Ray Elongation (1:1 Atoll), System Event Helpers & 2-Layer Priority Scheduler
                {
                    // 33a. Continuous 8-ray sun elongation (sun.min dots -> sun.max radiating rays)
                    DKBezelHUDLayer *sunLayer = [[DKBezelHUDLayer alloc] init];
                    sunLayer.revealProgress = 1.0;
                    [sunLayer layoutForEarRect:CGRectMake(0.0, 0.0, 292.0, 36.0) darkAppearance:YES scale:2.0];

                    DKSystemHUDEvent *bLow = [[DKSystemHUDEvent alloc] init];
                    bLow.kind = DKSystemHUDKindBrightness;
                    bLow.value = 0.08f;
                    [sunLayer applyEvent:bLow animated:NO];
                    CGFloat rayLow = sunLayer.sunRayLength;
                    assert(rayLow < 0.25);

                    DKSystemHUDEvent *bMid = [[DKSystemHUDEvent alloc] init];
                    bMid.kind = DKSystemHUDKindBrightness;
                    bMid.value = 0.52f;
                    [sunLayer applyEvent:bMid animated:NO];
                    CGFloat rayMid = sunLayer.sunRayLength;
                    assert(rayMid > rayLow + 0.8 && rayMid < 2.2);

                    DKSystemHUDEvent *bHigh = [[DKSystemHUDEvent alloc] init];
                    bHigh.kind = DKSystemHUDKindBrightness;
                    bHigh.value = 0.96f;
                    [sunLayer applyEvent:bHigh animated:NO];
                    CGFloat rayHigh = sunLayer.sunRayLength;
                    assert(rayHigh > 2.65 && rayHigh > rayMid + 0.6);

                    // 33b. Pure Input Source & Partial Download classification helpers
                    assert([[DKSystemHUDMonitor shortLanguageCodeForInputSourceID:@"com.apple.inputmethod.VietnameseIM.VietnameseTelex"
                                                                    localizedName:@"Vietnamese Telex"
                                                                        languages:@[@"vi"]] isEqualToString:@"VI"]);
                    assert([[DKSystemHUDMonitor shortLanguageCodeForInputSourceID:@"com.apple.keylayout.ABC"
                                                                    localizedName:@"ABC"
                                                                        languages:@[@"en"]] isEqualToString:@"EN"]);
                    assert([DKSystemHUDMonitor isPartialDownloadFilename:@"Archive.zip.crdownload"] == YES);
                    assert([DKSystemHUDMonitor isPartialDownloadFilename:@"Cove-1.6.dmg.download"] == YES);
                    assert([DKSystemHUDMonitor isPartialDownloadFilename:@"Notes.pdf"] == NO);
                    assert([DKSystemHUDMonitor isPartialDownloadFilename:@".hidden.part"] == NO);
                    assert([[DKSystemHUDMonitor displayFilenameForPartialDownload:@"Cove-1.6.dmg.download"] isEqualToString:@"Cove-1.6.dmg"]);

                    // 33c. 2-Layer Priority Scheduler: Layer 2 Live Mic -> Layer 1 Volume yields -> returns to Live Mic -> Download precedence -> Drop Shelf handoff
                    prefs.orientation = DKOrientationBottom;
                    prefs.autohide = NO;
                    prefs.showBezelHUD = YES;
                    prefs.bezelHUDLiveMic = YES;
                    prefs.bezelHUDDownloadsActivity = YES;
                    [ctrl actionsDidChangeDockPreferences:ctrl.actions];
                    ctrl.bezelHUDDismissDelay = 0.30;
                    [ctrl relayoutImmediate];

                    DKSystemHUDEvent *micOn = [[DKSystemHUDEvent alloc] init];
                    micOn.kind = DKSystemHUDKindMicActivity;
                    micOn.titleText = @"Mic Active";
                    micOn.subtitleBadge = @"Mute";
                    micOn.activeFlag = YES;
                    micOn.muted = NO;
                    micOn.hasNumericValue = NO;
                    micOn.persistent = YES;
                    [ctrl.systemHUDMonitor injectTestSystemEvent:micOn];
                    for (int f = 0; f < 30; ++f) {
                        [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.008]];
                        [ctrl relayoutImmediate];
                    }
                    assert(ctrl.bezelHUDRevealProgress > 0.85);
                    assert([ctrl.bezelHUDLayer.displayedTitle isEqualToString:@"Mic Active"]);
                    assert([ctrl.bezelHUDLayer.displayedBadgeText isEqualToString:@"Mute"]);
                    assert(!CGRectIsEmpty(ctrl.bezelHUDLayer.actionPillFrame));
                    // Verify GPU CABasicAnimation keeps CPU tick idle once settled (0% idle CPU!)
                    for (int t = 0; t < 45; ++t) {
                        [ctrl.bezelHUDLayer tickVisualsWithDeltaSeconds:1.0 / 60.0];
                    }
                    assert([ctrl.bezelHUDLayer tickVisualsWithDeltaSeconds:1.0 / 60.0] == NO);

                    // Layer 1 transient Volume interrupts Layer 2 Mic immediately
                    [ctrl previewBezelHUDKind:DKSystemHUDKindVolume value:0.82f muted:NO direction:1];
                    [ctrl relayoutImmediate];
                    assert([ctrl.bezelHUDLayer.displayedTitle isEqualToString:@"Volume"]);
                    assert([ctrl.bezelHUDLayer.displayedNumericString isEqualToString:@"82"]);

                    // Once Volume transient expires, Notch MUST smoothly return to Layer 2 Mic (NEVER retract!)
                    for (int f = 0; f < 45; ++f) {
                        [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.012]];
                        [ctrl relayoutImmediate];
                    }
                    assert(ctrl.bezelHUDRevealProgress > 0.85);
                    assert([ctrl.bezelHUDLayer.displayedTitle isEqualToString:@"Mic Active"]);

                    // Clicking Mic Mute pill toggles mic muted state cleanly
                    [ctrl.systemHUDMonitor toggleInputMicMute];
                    [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.02]];
                    [ctrl relayoutImmediate];
                    assert([ctrl.bezelHUDLayer.displayedTitle isEqualToString:@"Mic Muted"]);
                    assert([ctrl.bezelHUDLayer.displayedBadgeText isEqualToString:@"Unmute"]);

                    // Layer 2 Finder/Download activity takes precedence over Layer 2 Mic while active
                    [ctrl.systemHUDMonitor updateFinderCopyProgress:0.45 active:YES];
                    [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.02]];
                    [ctrl relayoutImmediate];
                    assert([ctrl.bezelHUDLayer.displayedTitle isEqualToString:@"Finder Transfer"]);
                    assert([ctrl.bezelHUDLayer.displayedNumericString isEqualToString:@"45"]);

                    // Stop Mic and finish Download with Drop Shelf handoff URL
                    DKSystemHUDEvent *micOff = [[DKSystemHUDEvent alloc] init];
                    micOff.kind = DKSystemHUDKindMicActivity;
                    micOff.activeFlag = NO;
                    micOff.persistent = NO;
                    micOff.displayDuration = 0.0;
                    [ctrl.systemHUDMonitor injectTestSystemEvent:micOff];

                    NSURL *doneURL = [NSURL fileURLWithPath:@"/System/Applications/Calculator.app"];
                    DKSystemHUDEvent *dlDone = [[DKSystemHUDEvent alloc] init];
                    dlDone.kind = DKSystemHUDKindDownloadActivity;
                    dlDone.titleText = @"Calculator.app";
                    dlDone.subtitleBadge = @"Drop Shelf";
                    dlDone.activeFlag = YES;
                    dlDone.hasNumericValue = NO;
                    dlDone.persistent = NO;
                    dlDone.displayDuration = 2.0;
                    dlDone.actionFileURL = doneURL;
                    [ctrl.systemHUDMonitor injectTestSystemEvent:dlDone];
                    for (int f = 0; f < 15; ++f) {
                        [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.008]];
                        [ctrl relayoutImmediate];
                    }
                    assert([ctrl.bezelHUDLayer.displayedTitle isEqualToString:@"Calculator.app"]);
                    assert([ctrl.bezelHUDLayer.displayedBadgeText isEqualToString:@"Drop Shelf"]);
                    CGRect pillLocal = ctrl.bezelHUDLayer.actionPillFrame;
                    assert(!CGRectIsEmpty(pillLocal));
                    CGPoint pillMidLocal = CGPointMake(CGRectGetMidX(pillLocal), CGRectGetMidY(pillLocal));
                    assert([ctrl.bezelHUDLayer containsActionPillLocalPoint:pillMidLocal] == YES);

                    // Simulate clicking the "Drop Shelf" pill on the Dock Notch
                    NSPoint winPt = NSMakePoint(ctrl.bezelHUDCurrentFrame.origin.x + pillMidLocal.x,
                                                ctrl.bezelHUDCurrentFrame.origin.y + pillMidLocal.y);
                    NSEvent *clickEv = [NSEvent mouseEventWithType:NSEventTypeLeftMouseDown
                                                          location:winPt
                                                     modifierFlags:0
                                                         timestamp:CACurrentMediaTime()
                                                      windowNumber:ctrl.dockWindow.windowNumber
                                                           context:nil
                                                       eventNumber:1
                                                        clickCount:1
                                                          pressure:1.0];
                    [ctrl dockViewMouseDown:clickEv];
                    assert([ctrl.dropShelfController.heldURLs containsObject:doneURL]);
                    [ctrl.dropShelfController clearAllItems];
                    [ctrl.dropShelfController dismissAnimated:NO];

                    // Wait for Notch to collapse back cleanly now that both Layer 2 activities are stopped
                    for (int f = 0; f < 55; ++f) {
                        [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.012]];
                        [ctrl relayoutImmediate];
                    }
                    assert(ctrl.bezelHUDRevealProgress < 0.05);
                    assert(ctrl.bezelHUDLayer.hidden == YES);
                    printf("  Sun ray elongation, system event helpers, 2-layer HUD scheduler & Drop Shelf handoff tests passed\n");
                }

                // 32. Menu-bar (LSUIElement / Accessory) Settings minimize interception & tile materialization
                {
                    // 32a. Floating/modal Settings window layers (0..10) & AX subroles are recognized
                    assert([DKWindowMinimizeManager isMinimizableWindowLayer:0] == YES);
                    assert([DKWindowMinimizeManager isMinimizableWindowLayer:3] == YES);  // NSFloatingWindowLevel
                    assert([DKWindowMinimizeManager isMinimizableWindowLayer:8] == YES);  // NSModalPanelWindowLevel
                    assert([DKWindowMinimizeManager isMinimizableWindowLayer:10] == YES);
                    assert([DKWindowMinimizeManager isMinimizableWindowLayer:-1] == NO);
                    assert([DKWindowMinimizeManager isMinimizableWindowLayer:11] == NO);
                    assert([DKWindowMinimizeManager isMinimizableWindowLayer:19] == NO);  // DKMinimizeStage level
                    assert([DKWindowMinimizeManager isMinimizableWindowLayer:20] == NO);  // kCGDockWindowLevel
                    assert([DKWindowMinimizeManager isMinimizableWindowLayer:25] == NO);  // NSStatusWindowLevel
                    assert([DKWindowMinimizeManager isMinimizableWindowLayer:101] == NO); // NSPopUpMenuWindowLevel

                    assert([DKWindowMinimizeManager isMinimizableAXSubrole:nil] == YES);
                    assert([DKWindowMinimizeManager isMinimizableAXSubrole:@""] == YES);
                    assert([DKWindowMinimizeManager isMinimizableAXSubrole:@"AXStandardWindow"] == YES);
                    assert([DKWindowMinimizeManager isMinimizableAXSubrole:@"AXDialog"] == YES);
                    assert([DKWindowMinimizeManager isMinimizableAXSubrole:@"AXFloatingWindow"] == YES);
                    assert([DKWindowMinimizeManager isMinimizableAXSubrole:@"AXSystemFloatingWindow"] == YES);
                    assert([DKWindowMinimizeManager isMinimizableAXSubrole:@"AXUtilityWindow"] == YES);
                    assert([DKWindowMinimizeManager isMinimizableAXSubrole:@"AXUnknown"] == NO);
                    assert([DKWindowMinimizeManager isMinimizableAXSubrole:@"AXSheet"] == NO);

                    BOOL savedMinToApp = ctrl.model.preferences.minimizeToApplication;

                    // 32b. Accessory menu-bar app (NO Dock icon) with minimizeToApplication=YES MUST
                    //      still materialize dedicated minimized window thumbnail tiles (never vanish into Trash)
                    ctrl.model.preferences.minimizeToApplication = YES;
                    DKMinimizedWindowEntry *accEntry1 = [[DKMinimizedWindowEntry alloc] init];
                    accEntry1.windowID = 98001;
                    accEntry1.ownerPID = 49001;
                    accEntry1.bundleIdentifier = @"com.example.menubar.accessory";
                    accEntry1.appName = @"MenuBarApp";
                    accEntry1.windowTitle = @"Settings";
                    accEntry1.originalQuartzRect = CGRectMake(300, 200, 720, 540);
                    assert([ctrl shouldUseMinimizedWindowTileForEntry:accEntry1] == YES);
                    assert([ctrl windowMinimizeManager:ctrl.windowMinimizeManager minimizesIntoAppTileForEntry:accEntry1] == NO);
                    [ctrl windowMinimizeManager:ctrl.windowMinimizeManager didAddEntry:accEntry1 animated:NO];
                    assert([ctrl.model minimizedWindowTileForWindowID:98001] != nil);

                    // Second Settings/secondary window for the same Accessory app MUST ALSO materialize
                    // a minimized tile (the first DKTileKindMinimizedWindow must not fool tileForBundleIdentifier:)
                    DKMinimizedWindowEntry *accEntry2 = [[DKMinimizedWindowEntry alloc] init];
                    accEntry2.windowID = 98002;
                    accEntry2.ownerPID = 49001;
                    accEntry2.bundleIdentifier = @"com.example.menubar.accessory";
                    accEntry2.appName = @"MenuBarApp";
                    accEntry2.windowTitle = @"Shortcuts";
                    accEntry2.originalQuartzRect = CGRectMake(340, 240, 640, 480);
                    assert([ctrl shouldUseMinimizedWindowTileForEntry:accEntry2] == YES);
                    assert([ctrl windowMinimizeManager:ctrl.windowMinimizeManager minimizesIntoAppTileForEntry:accEntry2] == NO);
                    [ctrl windowMinimizeManager:ctrl.windowMinimizeManager didAddEntry:accEntry2 animated:NO];
                    assert([ctrl.model minimizedWindowTileForWindowID:98002] != nil);
                    [ctrl windowMinimizeManager:ctrl.windowMinimizeManager didRemoveEntryWithWindowID:98001 animated:NO];
                    [ctrl windowMinimizeManager:ctrl.windowMinimizeManager didRemoveEntryWithWindowID:98002 animated:NO];

                    // 32c. Menu-bar app promotes Regular -> Accessory AFTER minimizing its Settings window:
                    //      with minimizeToApplication=NO the minimized tile is preserved;
                    //      with minimizeToApplication=YES the minimized tile is immediately materialized even
                    //      while the dying unpinned Dock icon is still in exitingMiddleTiles!
                    const pid_t promoPID = 49002;
                    NSString *promoBID = @"com.example.menubar.promoted";
                    [ctrl.model handleApplicationBecameForegroundWithPID:promoPID
                                                        bundleIdentifier:promoBID
                                                                    path:@"/Applications/Safari.app"
                                                                   label:@"PromoApp"
                                                       doNotAddToRecents:YES
                                                                    atMs:1000.0];
                    assert([ctrl activeDockAppTileForPID:promoPID bundleIdentifier:promoBID] != nil);

                    DKMinimizedWindowEntry *promoEntry = [[DKMinimizedWindowEntry alloc] init];
                    promoEntry.windowID = 98003;
                    promoEntry.ownerPID = promoPID;
                    promoEntry.bundleIdentifier = promoBID;
                    promoEntry.appName = @"PromoApp";
                    promoEntry.windowTitle = @"Preferences";
                    promoEntry.originalQuartzRect = CGRectMake(260, 180, 760, 560);
                    promoEntry.minimizedByAX = YES;
                    // Under minimizeToApplication=YES while Regular, it minimizes into the running app icon
                    assert([ctrl shouldUseMinimizedWindowTileForEntry:promoEntry] == NO);
                    NSMutableArray *mgrEntries = [ctrl.windowMinimizeManager valueForKey:@"entries"];
                    [mgrEntries addObject:promoEntry];
                    [ctrl windowMinimizeManager:ctrl.windowMinimizeManager didAddEntry:promoEntry animated:NO];
                    assert([ctrl.model minimizedWindowTileForWindowID:98003] == nil);

                    // App now demotes Regular -> Accessory: unpinned tile enters exitingMiddleTiles,
                    // and Cove MUST immediately materialize the minimized thumbnail tile!
                    [ctrl.model handleApplicationBecameBackgroundWithPID:promoPID
                                                        bundleIdentifier:promoBID
                                                                    atMs:1200.0];
                    assert([ctrl activeDockAppTileForPID:promoPID bundleIdentifier:promoBID] == nil);
                    assert([ctrl.model minimizedWindowTileForWindowID:98003] != nil);

                    // Clean up promoted entry and verify minimizeToApplication=NO also preserves tile on demote
                    [mgrEntries removeObject:promoEntry];
                    [ctrl windowMinimizeManager:ctrl.windowMinimizeManager didRemoveEntryWithWindowID:98003 animated:NO];

                    ctrl.model.preferences.minimizeToApplication = NO;
                    [ctrl.model handleApplicationBecameForegroundWithPID:promoPID
                                                        bundleIdentifier:promoBID
                                                                    path:@"/Applications/Safari.app"
                                                                   label:@"PromoApp"
                                                       doNotAddToRecents:YES
                                                                    atMs:2000.0];
                    [ctrl windowMinimizeManager:ctrl.windowMinimizeManager didAddEntry:promoEntry animated:NO];
                    assert([ctrl.model minimizedWindowTileForWindowID:98003] != nil);
                    [ctrl.model handleApplicationBecameBackgroundWithPID:promoPID
                                                        bundleIdentifier:promoBID
                                                                    atMs:2200.0];
                    assert([ctrl.model minimizedWindowTileForWindowID:98003] != nil);
                    [ctrl windowMinimizeManager:ctrl.windowMinimizeManager didRemoveEntryWithWindowID:98003 animated:NO];

                    // 32d. Cove's own CoveSettingsWindow intercepts miniaturize: in-process (never touches stock Dock.app!)
                    NSWindow *coveSettingsWin = [[CoveSettingsBridge shared] createForTestingWithDockController:ctrl];
                    [coveSettingsWin setFrame:NSMakeRect(220, 220, 800, 620) display:NO];
                    [coveSettingsWin orderFront:nil];
                    assert(coveSettingsWin.isVisible == YES);
                    assert(coveSettingsWin.windowNumber > 0);
                    CGWindowID settingsWID = (CGWindowID)coveSettingsWin.windowNumber;

                    // Trigger native miniaturize: (same path as yellow button, Cmd+M, titlebar double-click, Window->Minimize)
                    [coveSettingsWin miniaturize:nil];
                    assert(coveSettingsWin.isMiniaturized == NO);
                    assert(coveSettingsWin.isVisible == NO);
                    DKMinimizedWindowEntry *selfEntry = [ctrl.windowMinimizeManager entryForWindowID:settingsWID];
                    assert(selfEntry != nil);
                    assert(selfEntry.hiddenBySelfWindow == YES);
                    assert(selfEntry.selfWindow == coveSettingsWin);
                    assert([ctrl.model minimizedWindowTileForWindowID:settingsWID] != nil);

                    // Restore via DKWindowMinimizeManager -> entry & tile removed, CoveSettingsWindow visible again
                    BOOL restoredSelf = [ctrl.windowMinimizeManager restoreMinimizedWindowWithID:settingsWID
                                                                                       shiftHeld:NO
                                                                                     controlHeld:NO];
                    assert(restoredSelf == YES);
                    assert([ctrl.windowMinimizeManager entryForWindowID:settingsWID] == nil);
                    assert([ctrl.model minimizedWindowTileForWindowID:settingsWID] == nil);
                    assert(coveSettingsWin.isVisible == YES);

                    // Re-minimize and verify removeMinimizedEntryForInProcessWindow: cleans up cleanly
                    [coveSettingsWin miniaturize:nil];
                    assert([ctrl.windowMinimizeManager entryForWindowID:settingsWID] != nil);
                    [ctrl.windowMinimizeManager removeMinimizedEntryForInProcessWindow:coveSettingsWin animated:NO];
                    assert([ctrl.windowMinimizeManager entryForWindowID:settingsWID] == nil);
                    assert([ctrl.model minimizedWindowTileForWindowID:settingsWID] == nil);
                    [coveSettingsWin orderOut:nil];

                    ctrl.model.preferences.minimizeToApplication = savedMinToApp;
                    printf("  Menu-bar Settings minimize interception, Accessory tile materialization & CoveSettingsWindow in-process tests passed\n");
                }

                // 33. Task 10: NSGlassEffectView _setPath: capability guard, standalone Bezel Notch
                //     ignoresMouseEvents & bottom-edge non-collision offset, Privacy Shield redaction,
                //     Stack Grid type-to-filter + 2-stage Escape, and cove://notch/activity live pill.
                {
                    // 33a. DKGlassFloorView supportsUnifiedBezelEar under fallback (YES) vs mock native view without _setPath: (NO)
                    DKGlassFloorView *probeGlass = [[DKGlassFloorView alloc] initWithFrame:NSMakeRect(0, 0, 300, 70)];
                    [probeGlass setGlassViewForTesting:nil usesNative:NO];
                    assert([probeGlass supportsUnifiedBezelEar] == YES);

                    NSView *mockNativeWithoutSetPath = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 300, 70)];
                    [probeGlass setGlassViewForTesting:mockNativeWithoutSetPath usesNative:YES];
                    assert([probeGlass supportsUnifiedBezelEar] == NO);

                    CGPathRef testPath = CGPathCreateWithRoundedRect(CGRectMake(0, 0, 300, 70), 20.0, 20.0, NULL);
                    assert(DKSetGlassEffectPath(mockNativeWithoutSetPath, testPath) == NO);
                    CGPathRelease(testPath);

                    // Verify live controller does NOT inflate floorView height when supportsUnifiedBezelEar == NO
                    // and seamlessly falls back to bezelStandaloneWindow flush with floor top.
                    NSString *guardSuite = [NSString stringWithFormat:@"com.william.cove.guard.%@", NSUUID.UUID.UUIDString];
                    DKPreferences *gp = [[DKPreferences alloc] initWithDomain:guardSuite];
                    gp.orientation = DKOrientationBottom;
                    gp.tileSize = 54.0f;
                    gp.autohide = NO;
                    gp.showBezelHUD = YES;
                    [gp populateFallbackDefaults];
                    DKDockModel *gm = [[DKDockModel alloc] initWithPreferences:gp trashMonitor:tm observeSystem:NO];
                    DKDockBarController *gctrl = [[DKDockBarController alloc] initWithModel:gm];
                    [gctrl relayoutImmediate];
                    CGFloat baseFloorH = gctrl.lastLocalDockBaseFloorRect.size.height;
                    assert(baseFloorH > 40.0);

                    NSView *mockFloorGlass = [[NSView alloc] initWithFrame:gctrl.floorView.bounds];
                    [gctrl.floorView setGlassViewForTesting:mockFloorGlass usesNative:YES];
                    assert([gctrl.floorView supportsUnifiedBezelEar] == NO);

                    gctrl.bezelHUDDismissDelay = 10.0;
                    [gctrl previewBezelHUDKind:DKSystemHUDKindVolume value:0.72f muted:NO direction:1];
                    for (int f = 0; f < 40; ++f) {
                        [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.015]];
                        [gctrl relayoutImmediate];
                    }
                    assert(gctrl.bezelHUDRevealProgress > 0.85);
                    assert(gctrl.floorView.frame.size.height <= baseFloorH + 1.5);
                    assert(gctrl.bezelStandaloneWindow != nil && gctrl.bezelStandaloneWindow.isVisible);
                    assert(gctrl.bezelStandaloneWindow.ignoresMouseEvents == NO);
                    NSRect baseFloorScreen = NSOffsetRect(gctrl.lastLocalDockBaseFloorRect,
                                                          gctrl.dockWindow.frame.origin.x,
                                                          gctrl.dockWindow.frame.origin.y);
                    assert(fabs(gctrl.bezelStandaloneWindow.frame.origin.y - floor(NSMaxY(baseFloorScreen))) <= 2.5);

                    // 33b. Standalone Bezel Notch when auto-hidden on Bottom floats >= 8pt above screen origin.y
                    //      AND toggles ignoresMouseEvents cleanly between interactive (Volume) vs passive (CapsLock) vs hidden.
                    gp.autohide = YES;
                    DKFloatAnimInit([gctrl autoHideAnimPtr], 1.0f, DKAnimCurveCosine);
                    gctrl.autoHideRevealed = NO;
                    [gctrl relayoutImmediate];
                    assert(gctrl.bezelStandaloneWindow.isVisible);
                    assert(gctrl.bezelStandaloneWindow.ignoresMouseEvents == NO);
                    assert(gctrl.bezelStandaloneWindow.frame.origin.y >= floor(scr.frame.origin.y) + 8.0 - 0.5);

                    DKSystemHUDEvent *capsEv = [[DKSystemHUDEvent alloc] init];
                    capsEv.kind = DKSystemHUDKindCapsLock;
                    capsEv.titleText = @"Caps Lock";
                    capsEv.subtitleBadge = @"ON";
                    capsEv.activeFlag = YES;
                    capsEv.hasNumericValue = NO;
                    capsEv.displayDuration = 10.0;
                    [gctrl.systemHUDMonitor injectTestSystemEvent:capsEv];
                    [gctrl relayoutImmediate];
                    assert(gctrl.bezelStandaloneWindow.isVisible);
                    assert(gctrl.bezelStandaloneWindow.ignoresMouseEvents == YES);

                    // Scriptable cove://notch/activity live pill set & clear
                    [gctrl setBezelHUDVisible:NO];
                    gctrl.showingTransientBezelEvent = NO;
                    for (int f = 0; f < 45; ++f) {
                        [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.015]];
                        [gctrl relayoutImmediate];
                    }
                    assert(gctrl.bezelStandaloneWindow.ignoresMouseEvents == YES);
                    assert([gctrl handleCoveURL:[NSURL URLWithString:@"cove://notch/activity?id=build1&title=Compiling%20Cove&progress=0.65"]]);
                    for (int f = 0; f < 40; ++f) {
                        [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.015]];
                        [gctrl relayoutImmediate];
                    }
                    assert(gctrl.bezelHUDRevealProgress > 0.80);
                    assert(gctrl.bezelStandaloneHUDLayer.currentKind == DKSystemHUDKindCustomActivity);
                    assert([gctrl handleCoveURL:[NSURL URLWithString:@"cove://notch/activity?id=build1&progress=clear"]]);

                    // 33c. Privacy Shield redaction on DKMessagesPillLayer & DKCalendarPillLayer
                    DKUnreadMessageThread *secretTh = [[DKUnreadMessageThread alloc] init];
                    secretTh.chatGUID = @"iMessage;-;secret@example.com";
                    secretTh.displayName = @"Alice Secret";
                    secretTh.previewText = @"OTP code 998877";
                    secretTh.unreadCount = 3;
                    gctrl.messagesPillLayer.threads = @[secretTh];
                    gctrl.messagesPillLayer.privacyShieldActive = YES;
                    assert([[gctrl.messagesPillLayer displayedNameForThreadAtIndex:0] isEqualToString:@"New Message"]);
                    assert([gctrl.messagesPillLayer displayedPreviewTextForThreadAtIndex:0] == nil);
                    gctrl.messagesPillLayer.privacyShieldActive = NO;
                    assert([[gctrl.messagesPillLayer displayedNameForThreadAtIndex:0] isEqualToString:@"Alice Secret"]);
                    assert([[gctrl.messagesPillLayer displayedPreviewTextForThreadAtIndex:0] isEqualToString:@"OTP code 998877"]);

                    NSDate *nowRef = [NSDate date];
                    DKCalendarEventSummary *secretEv = [[DKCalendarEventSummary alloc] init];
                    secretEv.title = @"Confidential Board Meeting";
                    secretEv.startDate = [nowRef dateByAddingTimeInterval:12.0 * 60.0];
                    secretEv.endDate = [nowRef dateByAddingTimeInterval:42.0 * 60.0];
                    secretEv.allDay = NO;
                    gctrl.calendarPillLayer.referenceDate = nowRef;
                    gctrl.calendarPillLayer.hasCalendarAccess = YES;
                    gctrl.calendarPillLayer.showCountdown = YES;
                    gctrl.calendarPillLayer.todayEvents = @[secretEv];
                    gctrl.calendarPillLayer.privacyShieldActive = YES;
                    gctrl.calendarPillLayer.temporarilyUnmasked = NO;
                    [gctrl.calendarPillLayer layoutForPillRect:CGRectMake(0, 0, 220, 56)
                                             calendarTileFrame:CGRectZero
                                                     tileInset:2.0
                                                   orientation:DKOrientationBottom
                                                darkAppearance:YES
                                                         scale:2.0];
                    assert([gctrl.calendarPillLayer.displayedTitle containsString:@"Busy"]);
                    assert(![gctrl.calendarPillLayer.displayedTitle containsString:@"Confidential Board Meeting"]);
                    assert([gctrl.calendarPillLayer.displayedTitle containsString:@"in "] ||
                           [gctrl.calendarPillLayer.displayedSubtitle containsString:@"in "]);
                    // Holding Option unmasks on demand
                    gctrl.calendarPillLayer.temporarilyUnmasked = YES;
                    [gctrl.calendarPillLayer layoutForPillRect:CGRectMake(0, 0, 220, 56)
                                             calendarTileFrame:CGRectZero
                                                     tileInset:2.0
                                                   orientation:DKOrientationBottom
                                                darkAppearance:YES
                                                         scale:2.0];
                    assert([gctrl.calendarPillLayer.displayedTitle isEqualToString:@"Confidential Board Meeting"]);

                    // 33d. Stack Grid instant type-to-filter & two-stage Escape state machine
                    NSString *stackTmp = [NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"cove-stack-filter-%@", NSUUID.UUID.UUIDString]];
                    [NSFileManager.defaultManager createDirectoryAtPath:stackTmp withIntermediateDirectories:YES attributes:nil error:nil];
                    [@"1" writeToFile:[stackTmp stringByAppendingPathComponent:@"QuarterlyReport.pdf"] atomically:YES encoding:NSUTF8StringEncoding error:nil];
                    [@"2" writeToFile:[stackTmp stringByAppendingPathComponent:@"HolidayPhoto.png"] atomically:YES encoding:NSUTF8StringEncoding error:nil];
                    [@"3" writeToFile:[stackTmp stringByAppendingPathComponent:@"QuarterlyBudget.xlsx"] atomically:YES encoding:NSUTF8StringEncoding error:nil];

                    NSArray<NSURL *> *rawList = @[
                        [NSURL fileURLWithPath:[stackTmp stringByAppendingPathComponent:@"QuarterlyReport.pdf"]],
                        [NSURL fileURLWithPath:[stackTmp stringByAppendingPathComponent:@"HolidayPhoto.png"]],
                        [NSURL fileURLWithPath:[stackTmp stringByAppendingPathComponent:@"QuarterlyBudget.xlsx"]],
                    ];
                    NSArray<NSURL *> *filtered = [DKStackController filterURLs:rawList matchingQuery:@"quarter"];
                    assert(filtered.count == 2);
                    assert([DKStackController filterURLs:rawList matchingQuery:@"photo"].count == 1);
                    assert([DKStackController filterURLs:rawList matchingQuery:@""].count == 3);

                    DKTileRecord *stRec = [[DKTileRecord alloc] init];
                    stRec.kind = DKTileKindFolder;
                    stRec.path = stackTmp;
                    stRec.label = @"FilterTest";
                    stRec.showAs = DKStackShowAsGrid;
                    stRec.sortBy = DKStackSortByName;
                    DKTile *stTile = [DKTile tileFromRecord:stRec];
                    [gctrl.stackController openStackForTile:stTile
                                           anchorScreenRect:NSMakeRect(400, 12, 56, 56)
                                                orientation:DKOrientationBottom
                                                     screen:scr
                                              pinnedByClick:YES];
                    assert(gctrl.stackController.isExpanded == YES);
                    assert(gctrl.stackController.displayedGridURLs.count == 3);
                    assert([gctrl.stackController handleGridFilterKeyDownCharacter:@"p" keyCode:35]);
                    assert([gctrl.stackController handleGridFilterKeyDownCharacter:@"h" keyCode:4]);
                    assert([gctrl.stackController.gridFilterQuery isEqualToString:@"ph"]);
                    assert(gctrl.stackController.displayedGridURLs.count == 1);
                    // First Escape clears active filter query while keeping Grid Stack open!
                    assert([gctrl.stackController handleGridFilterKeyDownCharacter:@"\x1b" keyCode:53]);
                    assert(gctrl.stackController.gridFilterQuery.length == 0);
                    assert(gctrl.stackController.isExpanded == YES);
                    assert(gctrl.stackController.displayedGridURLs.count == 3);
                    // Second Escape dismisses the Grid Stack!
                    assert([gctrl.stackController handleGridFilterKeyDownCharacter:@"\x1b" keyCode:53]);
                    assert(gctrl.stackController.isExpanded == NO);

                    [NSFileManager.defaultManager removeItemAtPath:stackTmp error:nil];
                    [gctrl stop];
                    [NSUserDefaults.standardUserDefaults removePersistentDomainForName:guardSuite];
                    printf("  Glass _setPath: guard, standalone Bezel Notch, Privacy Shield, Stack Grid filter & cove://notch tests passed\n");
                }

                printf("  Sleep/Wake recovery, App Group badges/progress, Icon glass z-order/Trash/Finder & Responsive 3-pill tests passed\n");
            }
        }
        [ctrl stop];
        [NSUserDefaults.standardUserDefaults removePersistentDomainForName:testDomain];

        [win orderOut:nil];
        printf("GlassAndTileTests: ALL PASSED\n");
    }
    return 0;
}
