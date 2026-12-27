#import "DKDockPerformanceRun.h"
#import "DKDockBarController+Private.h"
#import <mach/mach.h>
#import <sys/resource.h>

typedef struct {
    double wall, cpu, footprint;
    uint64_t ticks;
} DKReading;

static DKReading DKReadProcess(DKDockBarController *dock) {
    struct rusage usage = {0};
    task_vm_info_data_t vm = {0};
    mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
    double cpu = NAN, footprint = NAN;
    if (getrusage(RUSAGE_SELF, &usage) == 0) {
        cpu = usage.ru_utime.tv_sec + usage.ru_stime.tv_sec +
              (usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) * 1e-6;
    }
    if (task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&vm, &count) == KERN_SUCCESS) {
        footprint = vm.phys_footprint / 1048576.0;
    }
    return (DKReading){CACurrentMediaTime(), cpu, footprint, dock.completedDisplayTicks};
}

static NSString *DKSummary(DKReading start, DKReading end, double peak) {
    double duration = end.wall - start.wall;
    return [NSString stringWithFormat:@"%.1f s · %.1f FPS · %.1f%% CPU\n%.1f MiB memory · %.1f MiB peak",
            duration, (end.ticks - start.ticks) / duration, 100 * (end.cpu - start.cpu) / duration,
            end.footprint, peak];
}

// Allocated only on request. No continuous logging, global input injection or
// extra display link. Count completed Dock callbacks, excluding immediate layouts.
@implementation DKDockPerformanceRun {
    __weak DKDockBarController *_dock;
    NSTimer *_sampleTimer;
    NSTimer *_sweepTimer;
    DKReading _start;
    double _peak;
    BOOL _automatic;
    NSString *_idle;
    NSPoint _lastPointer;
    NSUInteger _movingSamples, _samples;
    double _deadline;
}

static DKDockPerformanceRun *currentRun;

+ (void)showForDock:(DKDockBarController *)dock {
    if (currentRun || !dock.displayLink || !dock.dockWindow.isVisible) {
        NSBeep();
        return;
    }
    NSAlert *prompt = [NSAlert new];
    prompt.messageText = @"Measure Dock performance";
    prompt.informativeText = @"Keep the pointer away from the Dock for a 4-second baseline. Automatic Sweep moves the highlight across the live Dock for 10 seconds. With My Mouse, wait for the beep, then move continuously along the Dock for 10 seconds.";
    [prompt addButtonWithTitle:@"Automatic Sweep"];
    [prompt addButtonWithTitle:@"My Mouse"];
    [prompt addButtonWithTitle:@"Cancel"];
    NSModalResponse choice = [prompt runModal];
    if (choice != NSAlertFirstButtonReturn && choice != NSAlertSecondButtonReturn) return;
    currentRun = [DKDockPerformanceRun new];
    currentRun->_dock = dock;
    currentRun->_automatic = choice == NSAlertFirstButtonReturn;
    [currentRun performSelector:@selector(beginBaseline) withObject:nil afterDelay:1];
}

- (void)beginBaseline {
    _start = DKReadProcess(_dock);
    _peak = _start.footprint;
    _deadline = _start.wall + 4;
    _sampleTimer = [NSTimer scheduledTimerWithTimeInterval:0.2 target:self selector:@selector(sample:)
                                                  userInfo:nil repeats:YES];
}

- (void)sweep:(NSTimer *)timer {
    DKDockBarController *dock = _dock;
    if (dock.isSystemAsleepOrLocked || !dock.dockWindow.isVisible || NSEvent.pressedMouseButtons ||
        dock.draggedTile || dock.contextMenuOpen || dock.keyboardFocusActive) {
        [self finish:nil];
        return;
    }
    // Feed the same hover handler as the global monitor. Do not warp the
    // system cursor, post mouse events or click anything on the desktop.
    NSRect floor = [dock.dockWindow convertRectToScreen:dock.lastLocalDockBaseFloorRect];
    // Constant speed avoids dwelling at the ends and opening a preview.
    double phase = fmod(CACurrentMediaTime() - _start.wall, 2.0);
    double offset = 0.88 * (fabs(phase - 1.0) - 0.5);
    NSPoint p = NSMakePoint(NSMidX(floor), NSMidY(floor));
    if (dock.model.preferences.orientation == DKOrientationBottom) p.x += NSWidth(floor) * offset;
    else p.y += NSHeight(floor) * offset;
    [dock handleGlobalMouseMoved:p];
}

- (void)sample:(NSTimer *)timer {
    DKDockBarController *dock = _dock;
    DKReading now = DKReadProcess(dock);
    if (!dock || dock.systemAsleepOrLocked || !dock.dockWindow.isVisible || now.wall > _deadline + 1) {
        [self finish:nil];
        return;
    }
    _peak = fmax(_peak, now.footprint);
    if (_idle) {
        _samples++;
        if (dock.pointerInsideDock && !NSEqualPoints(_lastPointer, dock.lastScreenMouse)) _movingSamples++;
        _lastPointer = dock.lastScreenMouse;
    }
    if (now.wall < _deadline) return;
    if (!_idle) {
        _idle = DKSummary(_start, now, _peak);
        if (_automatic) {
            if ([dock effectiveAutoHideEnabled]) [dock startAutoShow];
            _sweepTimer = [NSTimer scheduledTimerWithTimeInterval:1.0/120 target:self selector:@selector(sweep:)
                                                        userInfo:nil repeats:YES];
        } else {
            NSBeep();
        }
        _start = DKReadProcess(dock);
        _peak = _start.footprint;
        _lastPointer = dock.lastScreenMouse;
        _deadline = _start.wall + 10;
        return;
    }
    NSString *summary = [NSString stringWithFormat:@"Baseline\n%@\n\n%@\n%@\nMoving over Dock in %lu/%lu samples\n\nGlass Ripple %@ · Magnification %@\n%lu tiles · display up to %ld Hz\n\nFPS counts Dock display-link updates. CPU is relative to one core. Memory is Cove’s physical footprint sampled every 0.2 seconds.",
                         _idle, _automatic ? @"Automatic sweep" : @"Mouse", DKSummary(_start, now, _peak),
                         (unsigned long)_movingSamples, (unsigned long)_samples,
                         dock.reflectionLayer && !dock.reflectionLayer.hidden ? @"visible" : @"inactive",
                         dock.model.preferences.magnification ? @"on" : @"off",
                         (unsigned long)dock.model.allTiles.count, (long)dock.dockWindow.screen.maximumFramesPerSecond];
    [self finish:summary];
}

- (void)finish:(NSString *)summary {
    [_sampleTimer invalidate];
    [_sweepTimer invalidate];
    if (_sweepTimer && !_dock.systemAsleepOrLocked) {
        [_dock handleGlobalMouseMoved:NSEvent.mouseLocation];
    }
    currentRun = nil;
    if (!summary) return;
    NSURL *cache = [NSFileManager.defaultManager URLsForDirectory:NSCachesDirectory inDomains:NSUserDomainMask].firstObject;
    if (cache) [summary writeToURL:[cache URLByAppendingPathComponent:@"com.william.cove-last-measurement.txt"]
                        atomically:YES encoding:NSUTF8StringEncoding error:nil];
    NSAlert *results = [NSAlert new];
    results.messageText = @"Dock performance";
    results.informativeText = summary;
    [results addButtonWithTitle:@"Done"];
    [results runModal];
}

@end
