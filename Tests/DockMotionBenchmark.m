// Measures main-thread layout and tooltip work, not GPU frame time or display FPS.
// Scripts/build.sh Release benchmark
#import "DockTestScene.h"

static int compareTimes(const void *a, const void *b) {
    double x = *(const double *)a, y = *(const double *)b;
    return (x > y) - (x < y);
}

static void measure(DKDockBarController *dock, BOOL labels) {
    enum { samples = 480 };
    double times[samples];
    NSArray<DKTile *> *tiles = dock.model.allTiles;
    NSRect screen = dock.targetScreen.frame;
    double now = CACurrentMediaTime() * 1000;
    for (int i = -60; i < samples; ++i) {
        @autoreleasepool {
            CGFloat x = NSMidX(screen) + sin(i * M_PI / 120) * dock.lastLayout.barWidth * 0.32;
            dock.lastScreenMouse = NSMakePoint(x, NSMinY(screen) + 24);
            dock.hoveredTile = labels ? [dock tileAtLocalPoint:[dock.dockWindow convertPointFromScreen:dock.lastScreenMouse]] : nil;
            double start = CACurrentMediaTime();
            [dock renderFrameAtMs:now];
            double elapsed = CACurrentMediaTime() - start;
            if (i >= 0) times[i] = elapsed * 1e6;
            now += 1000.0 / 120;
        }
    }
    [dock.labelWindow hideTooltip];
    qsort(times, samples, sizeof(double), compareTimes);
    printf("%lu tiles, %s: median %.1f us, p95 %.1f us\n", (unsigned long)tiles.count,
           labels ? "moving label" : "fisheye", times[samples / 2], times[samples * 95 / 100]);
}

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
        DKPreferences *prefs = [[DKPreferences alloc] initWithDomain:NSUUID.UUID.UUIDString];
        [prefs populateFallbackDefaults];
        prefs.persistentOthers = @[];
        prefs.autohide = NO;
        prefs.magnification = YES;
        prefs.glassRipple = NO;
        prefs.tileSize = 54;
        prefs.largeSize = 96;
        prefs.showCalendarWidget = prefs.showWeatherWidget = NO;
        DKTrashMonitor *trash = [[DKTrashMonitor alloc] initWithTrashPath:NSTemporaryDirectory() readSystemDockFlag:NO];
        DKDockModel *model = [[DKDockModel alloc] initWithPreferences:prefs trashMonitor:trash observeSystem:NO];
        DKDockBarController *dock = [[DKTestDock alloc] initWithModel:model];

        [dock syncTileSublayers];
        [dock relayoutImmediate];
        NSArray<DKTile *> *tiles = model.allTiles;

        for (DKTile *t in tiles) {
            if (t.kind != DKTileKindApplication) continue;
            t.running = YES;
            t.statusLabel = @"12";
        }
        dock.pointerInsideDock = YES;
        DKFloatAnimSetImmediate([dock fishAnimPtr], 1.0);
        measure(dock, NO);
        measure(dock, YES);
        prefs.glassRipple = YES;
        printf("Glass Ripple enabled\n");
        measure(dock, YES);
        [dock stop];
    }
}
