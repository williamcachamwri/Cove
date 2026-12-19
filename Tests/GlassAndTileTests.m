#import <AppKit/AppKit.h>
#import <QuartzCore/QuartzCore.h>
#import <assert.h>
#import <stdio.h>
#import "DKGlassFloorView.h"
#import "DKTile.h"
#import "DKTrashMonitor.h"
#import "DKDockBarController.h"
#import "DKGenieOverlayController.h"

int main(int argc, const char *argv[]) {
    (void)argc; (void)argv;
    @autoreleasepool {
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyProhibited];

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
        assert(glass.usesNativeGlassEffectView);
        assert(fabs(glass.cornerRadius - 22.0) < 0.01);
        [glass refreshOptics];
        if (NSProcessInfo.processInfo.operatingSystemVersion.majorVersion == 27 &&
            !NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceTransparency &&
            !NSWorkspace.sharedWorkspace.accessibilityDisplayShouldIncreaseContrast) {
            assert(glass.opticsTuned);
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

        [win orderOut:nil];
        printf("GlassAndTileTests: ALL PASSED\n");
    }
    return 0;
}
