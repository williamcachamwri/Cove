#import "DockTestScene.h"
#include <assert.h>

static NSEvent *key(unsigned short code, NSString *text, NSEventModifierFlags flags, double time) {
    return [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:flags
                           timestamp:time windowNumber:0 context:nil characters:text
         charactersIgnoringModifiers:text isARepeat:NO keyCode:code];
}

static void testReflection(void) {
    for (int edge = DKOrientationBottom; edge <= DKOrientationRight; ++edge) {
        for (int hz = 60; hz <= 120; hz += 60) {
            DKDockReflectionLayer *layer = [DKDockReflectionLayer layer];
            CGRect floor = edge == DKOrientationBottom ? CGRectMake(5, 5, 620, 74) : CGRectMake(5, 5, 74, 620);
            for (int phase = 0; phase < 4; ++phase) {
                CGRect anchor = phase == 0 ? CGRectMake(25, 25, 56, 56) : CGRectMake(342, 342, 84, 84);
                if (phase == 3) anchor = CGRectZero;
                BOOL moving = YES;
                for (int i = 0; moving && i < hz; ++i) {
                    moving = [layer advanceInFloor:floor cornerRadius:22 anchorRect:anchor orientation:edge
                                          pressed:phase == 1 dark:YES scale:2 delta:i == 3 ? 0.092 : 1.0 / hz];
                    assert(CGRectContainsPoint(CGRectInset(floor, -1, -1), layer.position));
                    assert(isfinite(layer.opacity) && layer.opacity >= 0 && layer.opacity <= 1);
                }
                assert(!moving && layer.hidden == (phase == 3));
                if (phase == 1 || phase == 2) {
                    CGFloat center = edge == DKOrientationBottom ? layer.position.x : layer.position.y;
                    assert(fabs(center - 384) < 0.1);
                    assert((layer.sublayers.lastObject.position.x > 0) == (phase == 1));
                }
            }
        }
    }
}

static void testTooltip(DKTestDock *dock) {
    DKLabelWindow *panel = dock.labelWindow;
    NSRect tile = NSMakeRect(452, 10, 54, 54);
    [panel showLabel:@"Maps" secondaryLabel:nil forTileRect:tile orientation:DKOrientationBottom screen:dock.targetScreen];
    NSRect original = panel.frame;
    assert(panel.subtitleField.hidden && original.size.height > 0);
    tile.origin.x += 60;
    [panel showLabel:@"Maps" secondaryLabel:nil forTileRect:tile orientation:DKOrientationBottom screen:dock.targetScreen];
    assert(NSEqualRects(panel.frame, NSOffsetRect(original, 60, 0)));
    [panel showLabel:@"Maps" secondaryLabel:@"Directions to the office" forTileRect:tile
         orientation:DKOrientationLeft screen:dock.targetScreen];
    assert(!panel.subtitleField.hidden && NSHeight(panel.frame) > NSHeight(original));
    assert(NSMinX(panel.frame) > NSMaxX(tile));
    [panel showLabel:@"Maps" secondaryLabel:nil forTileRect:tile orientation:DKOrientationRight screen:dock.targetScreen];
    assert(panel.subtitleField.hidden && !panel.subtitleField.stringValue.length);
    assert(NSEqualSizes(panel.frame.size, original.size) && NSMaxX(panel.frame) < NSMinX(tile));
    [panel hideTooltip];
}

static void testKeyboard(DKTestDock *dock) {
    NSArray<DKTile *> *items = dock.model.allTiles;
    items[1].label = @"Safari";
    items[2].label = @"Settings";
    items[3].label = @"Thư viện";
    items[1].running = NO;
    items[2].running = YES;
    [dock focusDockWithKeyboard];
    assert(dock.dockWindow.canBecomeKeyWindow && dock.focusedTile == items.firstObject);
    assert([dock handleKeyboardEvent:key(1, @"s", 0, 1)] && dock.focusedTile == items[1]);
    assert([dock handleKeyboardEvent:key(1, @"s", 0, 1.1)] && dock.focusedTile == items[2]);
    assert([dock handleKeyboardEvent:key(14, @"e", 0, 1.2)] && [dock.typeAhead isEqual:@"se"]);
    assert([dock handleKeyboardEvent:key(51, @"", 0, 1.3)] && [dock.typeAhead isEqual:@"s"]);
    assert([dock handleKeyboardEvent:key(17, @"t", 0, 3)]);
    assert([dock handleKeyboardEvent:key(4, @"h", 0, 3.1)]);
    assert([dock handleKeyboardEvent:key(32, @"u", 0, 3.2)] && dock.focusedTile == items[3]);
    assert(![dock handleKeyboardEvent:key(1, @"s", NSEventModifierFlagCommand, 3.3)]);
    assert([dock handleKeyboardEvent:key(48, @"", NSEventModifierFlagShift, 4)] && dock.focusedTile == items[2]);
    assert([dock handleKeyboardEvent:key(48, @"", 0, 4.1)] && dock.focusedTile == items[3]);
    dock.model.preferences.orientation = DKOrientationLeft;
    [dock relayoutImmediate];
    assert([dock handleKeyboardEvent:key(115, @"", 0, 5)]);
    assert([dock handleKeyboardEvent:key(125, @"", NSEventModifierFlagOption, 5.1)] && dock.focusedTile == items[2]);
    dock.model.preferences.autohide = YES;
    [dock startAutoHide];
    dock.model.preferences.autohide = NO;
    assert(!dock.autoHideAnim.active);
    [dock relayoutImmediate];
    assert(CGRectEqualToRect(dock.keyboardFocusRingLayer.frame, CGRectInset(items[2].currentFrame, -3, -3)));
    assert([dock handleKeyboardEvent:key(53, @"", 0, 6)]);
    assert(!dock.keyboardFocusActive && !dock.dockWindow.canBecomeKeyWindow && !dock.typeAhead);

    // Both mouse monitors receive the same event. Measure motion from the
    // keyboard handoff, even when the global monitor sampled the point first.
    [dock focusDockWithKeyboard];
    NSPoint point = [dock.dockWindow convertPointToScreen:NSMakePoint(NSMidX(items[1].currentFrame), NSMidY(items[1].currentFrame))];
    dock.pointerAtKeyboardFocus = point;
    [dock handleGlobalMouseMoved:NSMakePoint(point.x, point.y + 3)];
    assert(dock.keyboardFocusActive);
    [dock handleGlobalMouseMoved:NSMakePoint(point.x, point.y + 14)];
    assert(!dock.keyboardFocusActive);
    [dock dockViewMouseExited];
}

static void testDock(DKTestDock *dock) {
    DKPreferences *prefs = dock.model.preferences;
    [dock syncTileSublayers];
    NSArray<DKTile *> *snapshot = dock.model.allTiles;
    assert(snapshot == dock.model.allTiles && snapshot.count >= 5);
    DKTile *tile = snapshot[2];
    tile.activeFrontmost = tile.running = YES;
    tile.statusLabel = @"1";
    BOOL motion = !NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
    BOOL transparent = !NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceTransparency;
    for (int edge = DKOrientationBottom; edge <= DKOrientationRight; ++edge) {
        prefs.orientation = edge;
        prefs.glassRipple = NO;
        [dock relayoutImmediate];
        dock.pointerInsideDock = YES;
        dock.hoveredTile = tile;
        dock.lastScreenMouse = [dock.dockWindow convertPointToScreen:NSMakePoint(NSMidX(tile.currentFrame), NSMidY(tile.currentFrame))];
        [dock relayoutImmediate];
        CGRect frame = tile.currentFrame;
        NSRect hit = [dock dockInteractiveScreenRect];
        assert(!dock.reflectionLayer && !dock.lastSteadyTileCenters);
        assert(tile.layer.indicatorLayer.bounds.size.width == tile.layer.indicatorLayer.bounds.size.height);
        prefs.glassRipple = YES;
        [dock relayoutImmediate];
        assert(CGRectEqualToRect(frame, tile.currentFrame) && NSEqualRects(hit, [dock dockInteractiveScreenRect]));
        assert((dock.reflectionLayer != nil) == (motion && transparent));
        if (motion) {
            CGSize dot = tile.layer.indicatorLayer.bounds.size;
            assert(edge == DKOrientationBottom ? dot.width > dot.height : dot.height > dot.width);
            CGPoint start = tile.layer.indicatorLayer.position;
            [tile startLaunchBounceAtMs:1000];
            [dock renderFrameAtMs:1350];
            CGPoint end = tile.layer.indicatorLayer.position;
            assert(fabs(frame.origin.x + start.x - tile.currentFrame.origin.x - end.x) < 0.01);
            assert(fabs(frame.origin.y + start.y - tile.currentFrame.origin.y - end.y) < 0.01);
            [tile cancelBounceImmediately];
        }
        [dock syncTileSublayers];
        if (dock.reflectionLayer) assert(dock.reflectionLayer.superlayer == dock.hostView.tilesContainerLayer);
    }
    tile.statusLabel = @"1234";
    [dock relayoutImmediate];
    CGFloat width = tile.layer.statusLabelLayer.bounds.size.width;
    tile.statusLabel = @"2";
    [dock relayoutImmediate];
    assert(tile.layer.statusLabelLayer.bounds.size.width < width);
    CALayer *text = tile.layer.statusLabelLayer.sublayers.firstObject;
    assert(([text animationForKey:@"transition"] != nil) == motion);
    dock.springingEnabled = YES;
    [dock updateSpringLoadingForTile:tile atScreenPoint:NSZeroPoint];
    CALayer *halo = tile.layer.contentLayer.sublayers.firstObject;
    assert(([halo.sublayers.lastObject animationForKey:@"dkSpringLoad"] != nil) == motion);
    [dock cancelSpringLoading];
    assert(!halo.sublayers.count);
    prefs.glassRipple = NO;
    [dock relayoutImmediate];
    assert(![text animationForKey:@"transition"]);
    prefs.glassRipple = YES;
    dock.hoveredTile = nil;
    dock.pointerInsideDock = NO;
    DKWindowPreviewController *preview = dock.windowPreviewController;
    DKPreviewWindowInfo *window = [DKPreviewWindowInfo new];
    window.appName = window.title = @"Notes";
    window.windowID = 1;
    window.thumbnail = [[NSImage alloc] initWithSize:NSMakeSize(240, 140)];
    NSRect anchor = NSMakeRect(720, 10, 54, 54);
    void (^present)(NSArray *) = ^(NSArray *items) {
        [preview showPreviewForTile:tile anchorScreenRect:anchor orientation:DKOrientationBottom
                             screen:dock.targetScreen windows:items];
    };
    present(@[window]);
    present(@[window]); // Reuse the panel without the entrance animation.
    assert(NSEqualSizes(preview.panelFrame.size, NSMakeSize(250, 150)));
    window.title = @"Project notes";
    present(@[window]);
    assert(NSHeight(preview.panelFrame) == 171);
    window.thumbnail = [[NSImage alloc] initWithSize:NSMakeSize(480, 160)];
    present(@[window]);
    assert(NSHeight(preview.panelFrame) == 119);
    DKPreviewWindowInfo *portrait = [DKPreviewWindowInfo new];
    portrait.windowID = 2;
    portrait.appName = portrait.title = @"Notes";
    portrait.thumbnail = [[NSImage alloc] initWithSize:NSMakeSize(100, 140)];
    present(@[portrait]);
    assert(NSWidth(preview.panelFrame) == 110);
    present(@[portrait, window]);
    assert(preview.displayedCardCount == 2 && NSHeight(preview.panelFrame) == 171);
    portrait.thumbnail = nil;
    portrait.windowID = 0;
    portrait.minimized = YES;
    present(@[portrait]);
    assert(NSHeight(preview.panelFrame) == 171);
    [preview dismissAnimated:NO];
    testTooltip(dock);
    testKeyboard(dock);

    // A drag needs stable centers, a normal frame does not. Cross the inline
    // scratch capacity and verify an older composition remains intact.
    NSMutableArray *spacers = [NSMutableArray array];
    for (int i = 0; i < 72; ++i) {
        DKTileRecord *record = [DKTileRecord new];
        record.kind = DKTileKindSpacer;
        [spacers addObject:record];
    }
    prefs.persistentApps = spacers;
    [dock.model rebuildFromPreferences];
    dock.draggedWidgetPill = DKDraggedWidgetPillCalendar;
    [dock relayoutImmediate];
    assert(snapshot.count < 64 && dock.model.allTiles.count == 75);
    assert(dock.lastSteadyTileCenters.length == 75 * sizeof(CGFloat));
    const CGFloat *centers = dock.lastSteadyTileCenters.bytes;
    assert(centers[0] > centers[1] && centers[1] > centers[2]);
    dock.draggedWidgetPill = DKDraggedWidgetPillNone;
    [dock relayoutImmediate];
    assert(!dock.lastSteadyTileCenters);
}

static void testNotchControls(void) {
    DKBezelHUDLayer *hud = [DKBezelHUDLayer layer];
    hud.revealProgress = 1;
    DKSystemHUDEvent *event = [DKSystemHUDEvent new];
    for (NSNumber *kind in @[@(DKSystemHUDKindBrightness), @(DKSystemHUDKindVolume), @(DKSystemHUDKindKeyboardBacklight)]) {
        event.kind = kind.integerValue;
        event.value = 0.72;
        [hud applyEvent:event animated:NO];
        for (NSNumber *width in @[@140, @212, @286]) {
            CGRect bounds = CGRectMake(0, 0, width.doubleValue, 36);
            [hud layoutForEarRect:bounds darkAppearance:width.intValue == 286 scale:2];
            CGRect track = hud.progressTrackFrame;
            assert(CGRectContainsRect(bounds, track) && track.size.width >= 40);
            if (event.kind == DKSystemHUDKindBrightness && width.intValue == 286) assert(track.size.width >= 90);
            CGPoint mid = CGPointMake(CGRectGetMidX(track), CGRectGetMidY(track));
            [hud trackBarAtLocalPoint:mid dragging:NO];
            assert(hud.barInteractiveActive && fabs([hud progressFractionAtLocalPoint:mid] - 0.5) < 0.001);
            for (int i = 0; i < 90; i++) [hud tickVisualsWithDeltaSeconds:1.0/120];
            [hud layoutForEarRect:bounds darkAppearance:NO scale:1];
            assert(CGRectEqualToRect(track, hud.progressTrackFrame));
            assert(fabs(hud.targetValue - 0.72) < 0.001);
            [hud trackBarAtLocalPoint:CGPointZero dragging:NO];
            assert(!hud.barInteractiveActive);
            for (int i = 0; i < 90; i++) [hud tickVisualsWithDeltaSeconds:1.0/60];
            assert(![hud tickVisualsWithDeltaSeconds:1.0/60]);
        }
    }
    event.kind = DKSystemHUDKindMicActivity;
    [hud applyEvent:event animated:NO];
    [hud layoutForEarRect:CGRectMake(0, 0, 286, 36) darkAppearance:YES scale:2];
    assert(CGRectIsEmpty(hud.progressTrackFrame) && !CGRectIsEmpty(hud.actionPillFrame));
}

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
        testReflection();
        testNotchControls();
        NSString *domain = NSUUID.UUID.UUIDString;
        DKPreferences *prefs = [[DKPreferences alloc] initWithDomain:domain];
        assert(prefs.glassRipple);
        prefs.glassRipple = NO;
        [prefs save];
        prefs.glassRipple = YES;
        [prefs load];
        assert(!prefs.glassRipple);
        // Existing installations predate this setting. Missing means enabled.
        NSUserDefaults *defaults = [[NSUserDefaults alloc] initWithSuiteName:domain];
        [defaults removeObjectForKey:@"glass-ripple"];
        [prefs load];
        assert(prefs.glassRipple);
        [prefs save];
        prefs.glassRipple = NO;
        [prefs load];
        assert(prefs.glassRipple);
        NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:domain];
        assert([prefs saveCurrentStateAsProfileNamed:@"Ripple" atPath:path]);
        assert([prefs switchToProfileNamed:@"Default" atPath:path]);
        prefs.glassRipple = NO;
        assert([prefs switchToProfileNamed:@"Ripple" atPath:path] && prefs.glassRipple);
        assert([prefs switchToProfileNamed:@"Default" atPath:path] && !prefs.glassRipple);
        [NSFileManager.defaultManager removeItemAtPath:path error:nil];
        [NSUserDefaults.standardUserDefaults removePersistentDomainForName:domain];
        [prefs populateFallbackDefaults];
        prefs.persistentOthers = @[];
        prefs.autohide = NO;
        prefs.showCalendarWidget = prefs.showWeatherWidget = NO;
        DKTrashMonitor *trash = [[DKTrashMonitor alloc] initWithTrashPath:NSTemporaryDirectory() readSystemDockFlag:NO];
        DKDockModel *model = [[DKDockModel alloc] initWithPreferences:prefs trashMonitor:trash observeSystem:NO];
        DKTestDock *dock = [[DKTestDock alloc] initWithModel:model];
        testDock(dock);
        [dock stop];
        puts("DockMotionTests: ALL PASSED");
    }
    return 0;
}
