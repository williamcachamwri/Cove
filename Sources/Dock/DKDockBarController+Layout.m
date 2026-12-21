#import "DKDockBarController+Private.h"

@implementation DKDockBarController (Layout)

#pragma mark - Master Frame Update & Render (Mirrors DockBar.updateWithContext)

- (void)onDisplayLinkTick:(CADisplayLink *)link {
    (void)link;
    [self renderFrameAtMs:CACurrentMediaTime() * 1000.0];
}

- (void)relayoutImmediate {
    [self renderFrameAtMs:CACurrentMediaTime() * 1000.0];
}

- (void)renderFrameAtMs:(double)nowMs {
    NSScreen *screen = [self targetScreen];
    if (!screen) return;

    CGFloat scale = screen.backingScaleFactor;
    if (scale <= 0.0) scale = NSScreen.mainScreen.backingScaleFactor;
    if (scale <= 0.0) scale = 2.0;
    DKIconAppearanceMonitor *iconMon = DKIconAppearanceMonitor.sharedMonitor;
    if (iconMon.backingScaleFactor != scale) {
        iconMon.backingScaleFactor = scale;
        [self.model refreshAllIcons];
    }

    double nowSec = nowMs / 1000.0;
    double dt = (self.lastFrameTimeSec > 0.0) ? (nowSec - self.lastFrameTimeSec) : (1.0 / 60.0);
    if (dt < 0.001 || dt > 0.05) dt = 1.0 / 60.0;
    self.lastFrameTimeSec = nowSec;

    BOOL anyAnimating = NO;
    if (!DKFloatAnimUpdate([self fishAnimPtr], nowMs)) anyAnimating = YES;
    if (!DKFloatAnimUpdate([self autoHideAnimPtr], nowMs)) anyAnimating = YES;

    // Advance silky critically-damped 2nd-order spring for Mini Player reveal / collapse (zero overshoot, zero jitter!)
    if (fabs(self.miniPlayerSpringPos - self.miniPlayerTarget) > 0.0008 || fabs(self.miniPlayerSpringVel) > 0.002) {
        BOOL opening = (self.miniPlayerTarget > 0.5);
        double stiffness = opening ? 210.0 : 185.0;
        double damping   = opening ? 28.5  : 28.0; // critically damped: silky smooth glide with zero back-and-forth jitter
        double subDt = dt / 4.0;
        for (int step = 0; step < 4; ++step) {
            double force = -stiffness * (self.miniPlayerSpringPos - self.miniPlayerTarget) - damping * self.miniPlayerSpringVel;
            self.miniPlayerSpringVel += force * subDt;
            self.miniPlayerSpringPos += self.miniPlayerSpringVel * subDt;
        }
        if (self.miniPlayerSpringPos < 0.0) {
            self.miniPlayerSpringPos = 0.0;
            if (self.miniPlayerTarget <= 0.001) self.miniPlayerSpringVel = 0.0;
        } else if (self.miniPlayerSpringPos > 1.0) {
            self.miniPlayerSpringPos = 1.0;
            if (self.miniPlayerTarget >= 0.999) self.miniPlayerSpringVel = 0.0;
        }
        if (fabs(self.miniPlayerSpringPos - self.miniPlayerTarget) < 0.0012 && fabs(self.miniPlayerSpringVel) < 0.003) {
            self.miniPlayerSpringPos = self.miniPlayerTarget;
            self.miniPlayerSpringVel = 0.0;
        } else {
            anyAnimating = YES;
        }
    }

    // Passive Mini Player visual ticks (marquee scroll, 1s timestamp, scrub bar) are decoupled from
    // the 120Hz full-Dock layout loop so playing music never forces 120fps Dock geometry rebuilds!
    BOOL miniPlayerNeedsVisualTick = [self.miniPlayerLayer tickVisualsWithDeltaSeconds:dt];
    self.lastMiniPlayerVisualTickSec = nowSec;

    // Advance critically-damped spring for inline Messages unread avatars pill
    if (fabs(self.messagesPillSpringPos - self.messagesPillTarget) > 0.0008 || fabs(self.messagesPillSpringVel) > 0.002) {
        BOOL opening = (self.messagesPillTarget > 0.5);
        double stiffness = opening ? 210.0 : 185.0;
        double damping   = opening ? 28.5  : 28.0;
        double subDt = dt / 4.0;
        for (int step = 0; step < 4; ++step) {
            double force = -stiffness * (self.messagesPillSpringPos - self.messagesPillTarget) - damping * self.messagesPillSpringVel;
            self.messagesPillSpringVel += force * subDt;
            self.messagesPillSpringPos += self.messagesPillSpringVel * subDt;
        }
        if (self.messagesPillSpringPos < 0.0) {
            self.messagesPillSpringPos = 0.0;
            if (self.messagesPillTarget <= 0.001) self.messagesPillSpringVel = 0.0;
        } else if (self.messagesPillSpringPos > 1.0) {
            self.messagesPillSpringPos = 1.0;
            if (self.messagesPillTarget >= 0.999) self.messagesPillSpringVel = 0.0;
        }
        if (fabs(self.messagesPillSpringPos - self.messagesPillTarget) < 0.0012 && fabs(self.messagesPillSpringVel) < 0.003) {
            self.messagesPillSpringPos = self.messagesPillTarget;
            self.messagesPillSpringVel = 0.0;
        } else {
            anyAnimating = YES;
        }
    }

    // Advance critically-damped spring for inline Calendar Liquid Glass capsule
    if (fabs(self.calendarPillSpringPos - self.calendarPillTarget) > 0.0008 || fabs(self.calendarPillSpringVel) > 0.002) {
        BOOL opening = (self.calendarPillTarget > 0.5);
        double stiffness = opening ? 210.0 : 185.0;
        double damping   = opening ? 28.5  : 28.0;
        double subDt = dt / 4.0;
        for (int step = 0; step < 4; ++step) {
            double force = -stiffness * (self.calendarPillSpringPos - self.calendarPillTarget) - damping * self.calendarPillSpringVel;
            self.calendarPillSpringVel += force * subDt;
            self.calendarPillSpringPos += self.calendarPillSpringVel * subDt;
        }
        if (self.calendarPillSpringPos < 0.0) {
            self.calendarPillSpringPos = 0.0;
            if (self.calendarPillTarget <= 0.001) self.calendarPillSpringVel = 0.0;
        } else if (self.calendarPillSpringPos > 1.0) {
            self.calendarPillSpringPos = 1.0;
            if (self.calendarPillTarget >= 0.999) self.calendarPillSpringVel = 0.0;
        }
        if (fabs(self.calendarPillSpringPos - self.calendarPillTarget) < 0.0012 && fabs(self.calendarPillSpringVel) < 0.003) {
            self.calendarPillSpringPos = self.calendarPillTarget;
            self.calendarPillSpringVel = 0.0;
        } else {
            anyAnimating = YES;
        }
    }

    // Advance critically-damped spring for inline Weather Liquid Glass pill
    if (fabs(self.weatherPillSpringPos - self.weatherPillTarget) > 0.0008 || fabs(self.weatherPillSpringVel) > 0.002) {
        BOOL opening = (self.weatherPillTarget > 0.5);
        double stiffness = opening ? 210.0 : 185.0;
        double damping   = opening ? 28.5  : 28.0;
        double subDt = dt / 4.0;
        for (int step = 0; step < 4; ++step) {
            double force = -stiffness * (self.weatherPillSpringPos - self.weatherPillTarget) - damping * self.weatherPillSpringVel;
            self.weatherPillSpringVel += force * subDt;
            self.weatherPillSpringPos += self.weatherPillSpringVel * subDt;
        }
        if (self.weatherPillSpringPos < 0.0) {
            self.weatherPillSpringPos = 0.0;
            if (self.weatherPillTarget <= 0.001) self.weatherPillSpringVel = 0.0;
        } else if (self.weatherPillSpringPos > 1.0) {
            self.weatherPillSpringPos = 1.0;
            if (self.weatherPillTarget >= 0.999) self.weatherPillSpringVel = 0.0;
        }
        if (fabs(self.weatherPillSpringPos - self.weatherPillTarget) < 0.0012 && fabs(self.weatherPillSpringVel) < 0.003) {
            self.weatherPillSpringPos = self.weatherPillTarget;
            self.weatherPillSpringVel = 0.0;
        } else {
            anyAnimating = YES;
        }
    }

    // Advance critically-damped spring for live external drag-to-pin gap opening
    if (fabs(self.externalDragGapSpringPos - self.externalDragGapTarget) > 0.0008 || fabs(self.externalDragGapSpringVel) > 0.002) {
        double stiffness = 240.0;
        double damping   = 30.0;
        double subDt = dt / 4.0;
        for (int step = 0; step < 4; ++step) {
            double force = -stiffness * (self.externalDragGapSpringPos - self.externalDragGapTarget) - damping * self.externalDragGapSpringVel;
            self.externalDragGapSpringVel += force * subDt;
            self.externalDragGapSpringPos += self.externalDragGapSpringVel * subDt;
        }
        if (self.externalDragGapSpringPos < 0.0) {
            self.externalDragGapSpringPos = 0.0;
            if (self.externalDragGapTarget <= 0.001) self.externalDragGapSpringVel = 0.0;
        } else if (self.externalDragGapSpringPos > 1.0) {
            self.externalDragGapSpringPos = 1.0;
            if (self.externalDragGapTarget >= 0.999) self.externalDragGapSpringVel = 0.0;
        }
        if (fabs(self.externalDragGapSpringPos - self.externalDragGapTarget) < 0.0012 && fabs(self.externalDragGapSpringVel) < 0.003) {
            self.externalDragGapSpringPos = self.externalDragGapTarget;
            self.externalDragGapSpringVel = 0.0;
            if (self.externalDragGapTarget <= 0.001) {
                self.externalDragGapActive = NO;
            }
        } else {
            anyAnimating = YES;
        }
    }

    // Advance crisp organic spring for Dock-anchored Liquid Glass Bezel HUD ear
    if (fabs(self.bezelHUDSpringPos - self.bezelHUDTarget) > 0.0008 || fabs(self.bezelHUDSpringVel) > 0.002) {
        BOOL opening = (self.bezelHUDTarget > 0.5);
        double stiffness = opening ? 360.0 : 275.0;
        double damping   = opening ? 29.0  : 28.0;
        double subDt = dt / 4.0;
        for (int step = 0; step < 4; ++step) {
            double force = -stiffness * (self.bezelHUDSpringPos - self.bezelHUDTarget) - damping * self.bezelHUDSpringVel;
            self.bezelHUDSpringVel += force * subDt;
            self.bezelHUDSpringPos += self.bezelHUDSpringVel * subDt;
        }
        if (self.bezelHUDSpringPos < 0.0) {
            self.bezelHUDSpringPos = 0.0;
            if (self.bezelHUDTarget <= 0.001) self.bezelHUDSpringVel = 0.0;
        } else if (self.bezelHUDSpringPos > 1.0) {
            self.bezelHUDSpringPos = 1.0;
            if (self.bezelHUDTarget >= 0.999) self.bezelHUDSpringVel = 0.0;
        }
        if (fabs(self.bezelHUDSpringPos - self.bezelHUDTarget) < 0.0012 && fabs(self.bezelHUDSpringVel) < 0.003) {
            self.bezelHUDSpringPos = self.bezelHUDTarget;
            self.bezelHUDSpringVel = 0.0;
        } else {
            anyAnimating = YES;
        }
    }
    if (self.bezelHUDSpringPos > 0.004 || self.bezelHUDTarget > 0.5) {
        if ([self.bezelHUDLayer tickVisualsWithDeltaSeconds:dt]) {
            anyAnimating = YES;
        }
        if (self.bezelStandaloneHUDLayer && !self.bezelStandaloneHUDLayer.hidden) {
            if ([self.bezelStandaloneHUDLayer tickVisualsWithDeltaSeconds:dt]) {
                anyAnimating = YES;
            }
        }
    }

    // Pause live 1-second Clock updates while asleep/locked or completely auto-hidden to keep 0% idle CPU
    [self.model setLiveClockPaused:(self.systemAsleepOrLocked || self.autoHideAnim.now >= 0.99f)];

    NSArray<DKTile *> *tiles = self.model.allTiles;
    size_t count = tiles.count;
    if (count == 0) return;

    DKPreferences *prefs = self.model.preferences;
    BOOL includeMiniPlayer = prefs.showMiniPlayer && (self.miniPlayerSpringPos > 0.002 || self.miniPlayerTarget > 0.5);
    float mpSqueeze = (float)fmin(1.0, fmax(0.0, self.miniPlayerSpringPos));

    BOOL includeDragGap = (self.externalDragGapActive || self.externalDragGapSpringPos > 0.004) &&
                          (self.externalDragGapIndex <= count);
    float dragGapSqueeze = (float)fmin(1.0, fmax(0.0, self.externalDragGapSpringPos));
    float dragGapUnits = includeDragGap ? dragGapSqueeze : 0.0f;
    size_t dragGapIdx = includeDragGap ? (size_t)self.externalDragGapIndex : SIZE_MAX;

    NSUInteger msgTileIdx = NSNotFound;
    NSUInteger calTileIdx = NSNotFound;
    NSUInteger weatherTileIdx = NSNotFound;
    float baseSteadyUnits = dragGapUnits;
    for (NSUInteger i = 0; i < count; ++i) {
        DKTile *t = tiles[i];
        baseSteadyUnits += t.scaleAnim.to * t.squeezeAnim.to;
        if (msgTileIdx == NSNotFound && [t.bundleIdentifier isEqualToString:@"com.apple.MobileSMS"]) {
            msgTileIdx = i;
        }
        if (calTileIdx == NSNotFound && [self isCalendarTile:t]) {
            calTileIdx = i;
        }
        if (weatherTileIdx == NSNotFound && [self isWeatherTile:t]) {
            weatherTileIdx = i;
        }
    }
    NSUInteger msgAvatarCount = self.messagesPillLayer.threads.count > 0
        ? self.messagesPillLayer.threads.count
        : self.lastMessagesDisplayedCount;
    BOOL includeMessagesPill = prefs.showMessagesPill &&
                               (msgTileIdx != NSNotFound || prefs.messagesPillDockIndex >= 0) &&
                               (msgAvatarCount > 0) &&
                               (self.messagesPillSpringPos > 0.002 || self.messagesPillTarget > 0.5);
    BOOL messagesPillStandalone = includeMessagesPill && ((msgTileIdx == NSNotFound) || (prefs.messagesPillDockIndex >= 0));
    BOOL suppressMsgTile = messagesPillStandalone && (msgTileIdx != NSNotFound);
    float msgSqueeze = (float)fmin(1.0, fmax(0.0, self.messagesPillSpringPos));

    BOOL includeCalendarPill = (self.calendarPillSpringPos > 0.002 || self.calendarPillTarget > 0.5);
    BOOL calendarPillStandalone = includeCalendarPill && ((calTileIdx == NSNotFound) || (prefs.calendarPillDockIndex >= 0));
    BOOL suppressCalTile = calendarPillStandalone && (calTileIdx != NSNotFound);
    float calSqueeze = (float)fmin(1.0, fmax(0.0, self.calendarPillSpringPos));

    BOOL includeWeatherPill = (self.weatherPillSpringPos > 0.002 || self.weatherPillTarget > 0.5);
    BOOL weatherPillStandalone = includeWeatherPill && ((weatherTileIdx == NSNotFound) || (prefs.weatherPillDockIndex >= 0));
    BOOL suppressWeatherTile = weatherPillStandalone && (weatherTileIdx != NSNotFound);
    float weatherSqueeze = (float)fmin(1.0, fmax(0.0, self.weatherPillSpringPos));

    if (suppressMsgTile) {
        baseSteadyUnits -= tiles[msgTileIdx].scaleAnim.to * tiles[msgTileIdx].squeezeAnim.to;
    }
    if (suppressCalTile) {
        baseSteadyUnits -= tiles[calTileIdx].scaleAnim.to * tiles[calTileIdx].squeezeAnim.to;
    }
    if (suppressWeatherTile) {
        baseSteadyUnits -= tiles[weatherTileIdx].scaleAnim.to * tiles[weatherTileIdx].squeezeAnim.to;
    }

    BOOL useNativeGlass = self.floorView.usesNativeGlassEffectView;
    CGFloat screenPrimary = (prefs.orientation == DKOrientationBottom) ? screen.frame.size.width : screen.frame.size.height;
    float prefCalScale = 0.0f, prefWeatherScale = 0.0f;
    if (prefs.orientation == DKOrientationBottom && (includeCalendarPill || includeWeatherPill)) {
        DKFloorInsets estInsets = DKComputeInsetsAndTileSize(prefs.tileSize, useNativeGlass);
        float estEffTileF = estInsets.effectiveTileSize;
        float roughUnits = baseSteadyUnits + 2.0f +
                           (includeMiniPlayer ? DK_MINI_PLAYER_SCALE_H : 0.0f) +
                           (includeMessagesPill ? ((float)MIN((NSUInteger)3, MAX((NSUInteger)1, msgAvatarCount)) * 0.96f + 0.28f + (messagesPillStandalone ? 1.0f : 0.0f)) : 0.0f) +
                           (includeCalendarPill ? (calendarPillStandalone ? (DK_CALENDAR_PILL_SCALE_H + 0.95f) : DK_CALENDAR_PILL_SCALE_H) : 0.0f) +
                           (includeWeatherPill ? (weatherPillStandalone ? (DK_WEATHER_PILL_SCALE_H + 0.95f) : DK_WEATHER_PILL_SCALE_H) : 0.0f);
        if (roughUnits > 0.0f && roughUnits * estEffTileF > (float)screenPrimary + 12.0f) {
            estEffTileF = fmaxf(DK_TILE_SIZE_MIN, ((float)screenPrimary + 12.0f) / roughUnits);
            float baseTile = fmaxf(12.0f, estEffTileF - 2.0f * estInsets.tileInset);
            estInsets = DKComputeInsetsAndTileSize(baseTile, useNativeGlass);
        }
        CGFloat estEffTile = MAX(20.0, (CGFloat)estEffTileF);
        if (includeCalendarPill) {
            CGFloat calW = [self.calendarPillLayer preferredHorizontalWidthForTileSize:estEffTile
                                                                           tileInset:estInsets.tileInset
                                                                          standalone:calendarPillStandalone];
            prefCalScale = (float)(calW / estEffTile);
        }
        if (includeWeatherPill) {
            CGFloat wW = [self.weatherPillLayer preferredHorizontalWidthForTileSize:estEffTile
                                                                        tileInset:estInsets.tileInset
                                                                       standalone:weatherPillStandalone];
            prefWeatherScale = (float)(wW / estEffTile);
        }
    }
    float mpScale = 0.0f, msgScale = 0.0f, calBaseScale = 0.0f, weatherBaseScale = 0.0f;
    [DKDockBarController computeResponsivePillScalesForScreenPrimary:screenPrimary
                                                     desiredTileSize:prefs.tileSize
                                                       baseTileUnits:baseSteadyUnits
                                                         orientation:prefs.orientation
                                                   includeMiniPlayer:includeMiniPlayer
                                                 includeMessagesPill:includeMessagesPill
                                                      msgAvatarCount:msgAvatarCount
                                                 includeCalendarPill:includeCalendarPill
                                              calendarPillStandalone:calendarPillStandalone
                                                  includeWeatherPill:includeWeatherPill
                                               weatherPillStandalone:weatherPillStandalone
                                                   preferredCalScale:prefCalScale
                                               preferredWeatherScale:prefWeatherScale
                                                          outMPScale:&mpScale
                                                         outMsgScale:&msgScale
                                                         outCalScale:&calBaseScale
                                                     outWeatherScale:&weatherBaseScale];
    if (messagesPillStandalone) {
        msgScale += 1.0f; // Integrated Messages.app icon inside the standalone capsule
    }
    float mpLiveUnits = includeMiniPlayer ? (mpScale * mpSqueeze) : 0.0f;
    float msgLiveUnits = includeMessagesPill ? (msgScale * msgSqueeze) : 0.0f;
    float calLiveUnits = includeCalendarPill ? (calBaseScale * calSqueeze) : 0.0f;
    float weatherLiveUnits = includeWeatherPill ? (weatherBaseScale * weatherSqueeze) : 0.0f;
    self.lastMPUnits = mpLiveUnits;
    self.lastMsgUnits = msgLiveUnits;
    self.lastCalUnits = calLiveUnits;
    self.lastWeatherUnits = weatherLiveUnits;

    // Resolve user-draggable Dock insertion indices for standalone widget pills (Messages, Calendar, Weather, Mini Player)
    NSUInteger sepIdx = [tiles indexOfObject:self.model.mainSeparatorTile];
    size_t defaultPreSepIdx = (sepIdx != NSNotFound) ? (size_t)sepIdx : (count > 1 ? count - 1 : count);
    size_t maxInsertIdx = count;

    size_t (^resolveStandaloneIdx)(NSInteger) = ^size_t(NSInteger prefIdx) {
        if (prefIdx < 0) return defaultPreSepIdx;
        size_t clamped = (size_t)prefIdx;
        if (clamped < 1 && count > 1) clamped = 1;
        if (clamped > maxInsertIdx) clamped = maxInsertIdx;
        return clamped;
    };

    NSArray<NSString *> *pillOrder = prefs.widgetPillOrder;
    NSUInteger (^orderRankForKey)(NSString *) = ^NSUInteger(NSString *key) {
        NSUInteger idx = [pillOrder indexOfObject:key];
        return (idx != NSNotFound) ? idx : 99;
    };

    typedef struct DKStandalonePillSlot {
        DKDraggedWidgetPill kind;
        size_t insertIdx;
        NSUInteger orderRank;
        float scale;
        float squeeze;
        float liveUnits;
    } DKStandalonePillSlot;

    DKStandalonePillSlot standaloneSlots[4];
    size_t standaloneCount = 0;

    if (includeMessagesPill && messagesPillStandalone) {
        size_t idx = resolveStandaloneIdx(prefs.messagesPillDockIndex);
        self.lastMsgStandaloneInsertIdx = idx;
        standaloneSlots[standaloneCount++] = (DKStandalonePillSlot){
            DKDraggedWidgetPillMessages, idx, orderRankForKey(@"messages"), msgScale, msgSqueeze, msgLiveUnits
        };
    } else {
        self.lastMsgStandaloneInsertIdx = NSNotFound;
    }
    if (includeCalendarPill && calendarPillStandalone) {
        size_t idx = resolveStandaloneIdx(prefs.calendarPillDockIndex);
        self.lastCalStandaloneInsertIdx = idx;
        standaloneSlots[standaloneCount++] = (DKStandalonePillSlot){
            DKDraggedWidgetPillCalendar, idx, orderRankForKey(@"calendar"), calBaseScale, calSqueeze, calLiveUnits
        };
    } else {
        self.lastCalStandaloneInsertIdx = NSNotFound;
    }
    if (includeWeatherPill && weatherPillStandalone) {
        size_t idx = resolveStandaloneIdx(prefs.weatherPillDockIndex);
        self.lastWeatherStandaloneInsertIdx = idx;
        standaloneSlots[standaloneCount++] = (DKStandalonePillSlot){
            DKDraggedWidgetPillWeather, idx, orderRankForKey(@"weather"), weatherBaseScale, weatherSqueeze, weatherLiveUnits
        };
    } else {
        self.lastWeatherStandaloneInsertIdx = NSNotFound;
    }
    if (includeMiniPlayer) {
        size_t idx = resolveStandaloneIdx(prefs.miniPlayerDockIndex);
        self.lastMPInsertIdx = idx;
        standaloneSlots[standaloneCount++] = (DKStandalonePillSlot){
            DKDraggedWidgetPillMiniPlayer, idx, orderRankForKey(@"miniplayer"), mpScale, mpSqueeze, mpLiveUnits
        };
    } else {
        self.lastMPInsertIdx = NSNotFound;
    }

    // Insertion-sort up to 4 standalone pills by (insertIdx, widgetPillOrder rank)
    for (size_t a = 1; a < standaloneCount; ++a) {
        DKStandalonePillSlot keySlot = standaloneSlots[a];
        size_t b = a;
        while (b > 0 && (standaloneSlots[b - 1].insertIdx > keySlot.insertIdx ||
                         (standaloneSlots[b - 1].insertIdx == keySlot.insertIdx &&
                          standaloneSlots[b - 1].orderRank > keySlot.orderRank))) {
            standaloneSlots[b] = standaloneSlots[b - 1];
            b--;
        }
        standaloneSlots[b] = keySlot;
    }

    size_t suppressedCount = (suppressMsgTile ? 1 : 0) + (suppressCalTile ? 1 : 0) + (suppressWeatherTile ? 1 : 0);
    size_t totalSlots = (count - suppressedCount) + (includeMiniPlayer ? 1 : 0) + (includeMessagesPill ? 1 : 0) + (includeCalendarPill ? 1 : 0) + (includeWeatherPill ? 1 : 0) + (includeDragGap ? 1 : 0);

    DKTileLayoutInput *inputs = (DKTileLayoutInput *)calloc(totalSlots, sizeof(DKTileLayoutInput));
    DKTileLayoutOutput *outputs = (DKTileLayoutOutput *)calloc(totalSlots, sizeof(DKTileLayoutOutput));
    if (!inputs || !outputs) {
        free(inputs);
        free(outputs);
        return;
    }

    size_t slot = 0;
    float extraUnitsSoFar = 0.0f;
    float trailingUnitPos = 0.0f;
    for (size_t i = 0; i < count; ++i) {
        if (includeDragGap && i == dragGapIdx) {
            DKTile *refTile = tiles[i];
            inputs[slot].scale = 1.0f;
            inputs[slot].squeeze = dragGapSqueeze;
            inputs[slot].positionUnit = refTile.positionUnitAnim.now + extraUnitsSoFar;
            inputs[slot].bounceHeight = 0.0f;
            inputs[slot].notifyBounce = false;
            inputs[slot].fixedCrossSize = false;
            slot++;
            extraUnitsSoFar += dragGapUnits;
        }
        for (size_t sp = 0; sp < standaloneCount; ++sp) {
            if (standaloneSlots[sp].insertIdx != i) continue;
            DKTile *refTile = tiles[i];
            float insertUnitPos = refTile.positionUnitAnim.now + extraUnitsSoFar;
            inputs[slot].scale = standaloneSlots[sp].scale;
            inputs[slot].squeeze = standaloneSlots[sp].squeeze;
            inputs[slot].positionUnit = insertUnitPos;
            inputs[slot].bounceHeight = 0.0f;
            inputs[slot].notifyBounce = false;
            inputs[slot].fixedCrossSize = true;
            slot++;
            extraUnitsSoFar += standaloneSlots[sp].liveUnits;
        }
        DKTile *t = tiles[i];
        if ([t tickAnimationsAtMs:nowMs]) {
            anyAnimating = YES;
        }
        BOOL suppressedTile = (suppressMsgTile && i == (size_t)msgTileIdx) ||
                              (suppressCalTile && i == (size_t)calTileIdx) ||
                              (suppressWeatherTile && i == (size_t)weatherTileIdx);
        float liveW = t.scaleAnim.now * t.squeezeAnim.now;
        float steadyW = t.scaleAnim.to * t.squeezeAnim.to;
        if (suppressedTile) {
            // Tile is hosted inside its standalone Dock pill elsewhere; remove its 1-unit footprint cleanly.
            extraUnitsSoFar -= steadyW;
            continue;
        }
        float tilePosUnit = t.positionUnitAnim.now + extraUnitsSoFar;
        trailingUnitPos = tilePosUnit + liveW;
        inputs[slot].scale = t.scaleAnim.now;
        inputs[slot].squeeze = t.squeezeAnim.now;
        inputs[slot].positionUnit = tilePosUnit;
        inputs[slot].bounceHeight = t.bounceHeight;
        inputs[slot].notifyBounce = (t.bounceMode == DKBounceModeInformational || t.bounceMode == DKBounceModeCritical);
        inputs[slot].fixedCrossSize = false;
        slot++;
        // Seamless 0.0px-jump offset for growing (350ms launch) & shrinking (500ms death/evict) tiles
        extraUnitsSoFar += (liveW - steadyW);

        if (includeMessagesPill && !messagesPillStandalone && i == (size_t)msgTileIdx) {
            float msgAvPos = trailingUnitPos;
            inputs[slot].scale = msgScale;
            inputs[slot].squeeze = msgSqueeze;
            inputs[slot].positionUnit = msgAvPos;
            inputs[slot].bounceHeight = 0.0f;
            inputs[slot].notifyBounce = false;
            inputs[slot].fixedCrossSize = true;
            slot++;
            extraUnitsSoFar += msgLiveUnits;
            trailingUnitPos += msgLiveUnits;
        }
        if (includeCalendarPill && !calendarPillStandalone && i == (size_t)calTileIdx) {
            float calPos = trailingUnitPos;
            inputs[slot].scale = calBaseScale;
            inputs[slot].squeeze = calSqueeze;
            inputs[slot].positionUnit = calPos;
            inputs[slot].bounceHeight = 0.0f;
            inputs[slot].notifyBounce = false;
            inputs[slot].fixedCrossSize = true;
            slot++;
            extraUnitsSoFar += calLiveUnits;
            trailingUnitPos += calLiveUnits;
        }
        if (includeWeatherPill && !weatherPillStandalone && i == (size_t)weatherTileIdx) {
            float wPos = trailingUnitPos;
            inputs[slot].scale = weatherBaseScale;
            inputs[slot].squeeze = weatherSqueeze;
            inputs[slot].positionUnit = wPos;
            inputs[slot].bounceHeight = 0.0f;
            inputs[slot].notifyBounce = false;
            inputs[slot].fixedCrossSize = true;
            slot++;
            extraUnitsSoFar += weatherLiveUnits;
            trailingUnitPos += weatherLiveUnits;
        }
    }
    if (count == 0) trailingUnitPos = extraUnitsSoFar;
    if (includeDragGap && dragGapIdx == count) {
        inputs[slot].scale = 1.0f;
        inputs[slot].squeeze = dragGapSqueeze;
        inputs[slot].positionUnit = trailingUnitPos;
        inputs[slot].fixedCrossSize = false;
        slot++;
        trailingUnitPos += dragGapUnits;
        extraUnitsSoFar += dragGapUnits;
    }
    for (size_t sp = 0; sp < standaloneCount; ++sp) {
        if (standaloneSlots[sp].insertIdx != count) continue;
        inputs[slot].scale = standaloneSlots[sp].scale;
        inputs[slot].squeeze = standaloneSlots[sp].squeeze;
        inputs[slot].positionUnit = trailingUnitPos;
        inputs[slot].fixedCrossSize = true;
        slot++;
        extraUnitsSoFar += standaloneSlots[sp].liveUnits;
        trailingUnitPos += standaloneSlots[sp].liveUnits;
    }

    NSRect sf = screen.frame;
    DKLayoutParams lp;
    lp.orientation = prefs.orientation;
    lp.screenX = (float)sf.origin.x;
    lp.screenY = (float)sf.origin.y;
    lp.screenWidth = (float)sf.size.width;
    lp.screenHeight = (float)sf.size.height;
    lp.desiredTileSize = prefs.tileSize;
    lp.actualLargeSize = prefs.largeSize;
    lp.magnificationOn = prefs.magnification && !NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
    BOOL frozen = self.isMagnificationFrozen;
    NSPoint effectiveMouse = frozen ? self.frozenMouseScreenPt : self.lastScreenMouse;
    lp.fishNow = self.fishAnim.now;
    lp.cursorPrimary = (prefs.orientation == DKOrientationBottom) ? (float)effectiveMouse.x : (float)effectiveMouse.y;
    lp.cursorValid = frozen ? (self.fishAnim.now > 0.001f) : (self.pointerInsideDock || (self.fishAnim.now > 0.001f));
    lp.autoHideNow = self.autoHideAnim.now;
    lp.modernGlass = self.floorView.usesNativeGlassEffectView;
    lp.isRTL = (NSApp.userInterfaceLayoutDirection == NSUserInterfaceLayoutDirectionRightToLeft);

    DKLayoutResult res;
    DKLayoutSolve(&lp, inputs, totalSlots, outputs, &res);
    self.lastLayout = res;

    // Position transparent host window if frame changed
    NSRect winRect = NSMakeRect(
        floor(res.windowFrame.x0),
        floor(res.windowFrame.y0),
        ceil(DKFloatRectWidth(res.windowFrame)),
        ceil(DKFloatRectHeight(res.windowFrame))
    );
    if (!NSEqualRects(self.dockWindow.frame, winRect)) {
        [self.dockWindow setFrame:winRect display:NO];
    }

    // Compute animation-free, fisheye-free steady-state centers in local dockWindow coords for every tile
    // so live drag-reorder & widget-pill reorder never ping-pong or flicker while neighbors slide!
    {
        BOOL isHoriz = (prefs.orientation == DKOrientationBottom);
        BOOL primaryInc = (isHoriz && !lp.isRTL);
        CGFloat stageSpan = isHoriz ? sf.size.width : sf.size.height;
        CGFloat stageOrigin = isHoriz ? sf.origin.x : sf.origin.y;
        CGFloat stageCenter = stageOrigin + 0.5 * stageSpan;
        CGFloat barLeft = stageCenter - 0.5 * (CGFloat)res.barWidth;
        CGFloat barRight = barLeft + (CGFloat)res.barWidth;
        CGFloat winOriginPrimary = isHoriz ? winRect.origin.x : winRect.origin.y;

        NSMutableArray<NSNumber *> *steadyCenters = [NSMutableArray arrayWithCapacity:count];
        double steadyU = 0.0;
        for (size_t i = 0; i < count; ++i) {
            if (includeDragGap && i == dragGapIdx) {
                steadyU += (double)dragGapUnits;
            }
            for (size_t sp = 0; sp < standaloneCount; ++sp) {
                if (standaloneSlots[sp].insertIdx == i) {
                    steadyU += (double)standaloneSlots[sp].liveUnits;
                }
            }
            DKTile *st = tiles[i];
            BOOL isSup = (suppressMsgTile && i == (size_t)msgTileIdx) ||
                         (suppressCalTile && i == (size_t)calTileIdx) ||
                         (suppressWeatherTile && i == (size_t)weatherTileIdx);
            if (isSup) {
                [steadyCenters addObject:@(-1e9)];
                continue;
            }
            double span = (double)(st.scaleAnim.to * st.squeezeAnim.to);
            if (includeMessagesPill && !messagesPillStandalone && i == (size_t)msgTileIdx) {
                span += (double)msgLiveUnits;
            }
            if (includeCalendarPill && !calendarPillStandalone && i == (size_t)calTileIdx) {
                span += (double)calLiveUnits;
            }
            if (includeWeatherPill && !weatherPillStandalone && i == (size_t)weatherTileIdx) {
                span += (double)weatherLiveUnits;
            }
            double midU = steadyU + 0.5 * span;
            CGFloat localCenter = primaryInc
                ? (CGFloat)(barLeft + midU * (double)res.tileSize - winOriginPrimary)
                : (CGFloat)(barRight - midU * (double)res.tileSize - winOriginPrimary);
            [steadyCenters addObject:@(localCenter)];
            steadyU += span;
        }
        self.lastSteadyTileCenters = steadyCenters;
        self.lastSteadyPrimaryIncreasing = primaryInc;
    }

    // Update Liquid Glass floor view in host-local coordinates
    NSRect localFloor = NSMakeRect(
        res.floorFrame.x0 - winRect.origin.x,
        res.floorFrame.y0 - winRect.origin.y,
        DKFloatRectWidth(res.floorFrame),
        DKFloatRectHeight(res.floorFrame)
    );

    self.lastLocalDockBaseFloorRect = localFloor;

    BOOL dark = [self isDarkAppearance];
    // Exact ModernFloorLayer (26.7.4 @ 0x1001aca74 & 27.2.1 @ 0x1000ea3b8):
    // Dock floor forces dark Liquid Glass in ALL Clear & Tinted icon modes (even on Light Mode).
    BOOL floorDark = useNativeGlass
        ? [DKIconAppearanceMonitor requiresDarkGlassFloorForStyle:iconMon.style darkDock:dark]
        : dark;

    CGFloat earProgress = (CGFloat)fmin(1.0, fmax(0.0, self.bezelHUDSpringPos));
    BOOL useFusedFloorEar = (earProgress > 0.004 &&
                             prefs.orientation == DKOrientationBottom &&
                             self.autoHideAnim.now < 0.35f);

    [CATransaction begin];
    [CATransaction setDisableActions:YES];

    self.floorView.darkAppearance = floorDark;
    self.floorView.cornerRadius = res.floorCornerRadius;
    if (useFusedFloorEar) {
        CGFloat earW = [DKBezelHUDLayer preferredEarWidthForDockWidth:localFloor.size.width];
        CGFloat earH = [DKBezelHUDLayer preferredEarHeight] * earProgress;
        CGFloat earFillet = 13.0 * MIN(1.0, earProgress * 1.45);
        CGFloat earTopR = 13.0 * MIN(1.0, earProgress * 1.35);
        NSRect fusedFloor = NSMakeRect(localFloor.origin.x,
                                       localFloor.origin.y,
                                       localFloor.size.width,
                                       localFloor.size.height + earH);
        self.floorView.bezelEarStandaloneMode = NO;
        self.floorView.bezelEarCenterX = localFloor.size.width * 0.5;
        self.floorView.bezelEarWidth = earW;
        self.floorView.bezelEarHeight = earH;
        self.floorView.bezelEarCornerRadius = earTopR;
        self.floorView.bezelEarFilletRadius = earFillet;
        self.floorView.frame = fusedFloor;

        CGRect earRect = CGRectMake(localFloor.origin.x + (localFloor.size.width - earW) * 0.5,
                                    NSMaxY(localFloor),
                                    earW,
                                    earH);
        self.bezelHUDCurrentFrame = earRect;
        self.bezelHUDLayer.revealProgress = earProgress;
        [self.bezelHUDLayer layoutForEarRect:earRect darkAppearance:floorDark scale:scale];
    } else {
        self.floorView.bezelEarStandaloneMode = NO;
        self.floorView.bezelEarHeight = 0.0;
        self.floorView.frame = localFloor;
        self.bezelHUDCurrentFrame = CGRectZero;
        self.bezelHUDLayer.revealProgress = 0.0;
        self.bezelHUDLayer.hidden = YES;
    }
    [self updateStandaloneBezelHUDWithProgress:earProgress
                                        screen:screen
                                darkAppearance:floorDark
                                         scale:scale
                                     useFused:useFusedFloorEar];
    self.widgetGlassHostView.frame = self.hostView.bounds;
    self.hostView.tilesOverlayView.frame = self.hostView.bounds;

    size_t outIdx = 0;
    BOOL laidOutMiniPlayer = NO;
    BOOL laidOutMessagesPill = NO;
    BOOL laidOutCalendarPill = NO;
    BOOL laidOutWeatherPill = NO;
    BOOL useLiveGlassIcons = useNativeGlass && iconMon.requiresGlassBackground;
    NSMutableSet<NSString *> *activeGroupTileIDs = useNativeGlass ? [NSMutableSet set] : nil;
    NSMutableSet<NSString *> *activeIconGlassIDs = useLiveGlassIcons ? [NSMutableSet set] : nil;
    for (size_t i = 0; i < count; ++i) {
        if (includeDragGap && i == dragGapIdx) {
            outIdx++; // Skip empty live drag-to-pin gap slot
        }
        for (size_t sp = 0; sp < standaloneCount; ++sp) {
            if (standaloneSlots[sp].insertIdx != i) continue;
            DKFloatRect sfr = outputs[outIdx].frame;
            CGRect localSlotRect = CGRectMake(
                sfr.x0 - winRect.origin.x,
                sfr.y0 - winRect.origin.y,
                DKFloatRectWidth(sfr),
                DKFloatRectHeight(sfr)
            );
            if (standaloneSlots[sp].kind == DKDraggedWidgetPillMessages) {
                self.messagesPillCurrentFrame = localSlotRect;
                self.messagesPillLayer.standaloneMode = YES;
                self.messagesPillLayer.revealProgress = (CGFloat)self.messagesPillSpringPos;
                [self.messagesPillLayer layoutForPillRect:localSlotRect
                                        messagesTileFrame:CGRectZero
                                                tileInset:outputs[outIdx].tileInset
                                              orientation:prefs.orientation
                                           darkAppearance:floorDark
                                                    scale:scale];
                if (self.draggedWidgetPill == DKDraggedWidgetPillMessages) {
                    self.messagesPillLayer.opacity *= 0.24f;
                }
                laidOutMessagesPill = YES;
            } else if (standaloneSlots[sp].kind == DKDraggedWidgetPillCalendar) {
                self.calendarPillCurrentFrame = localSlotRect;
                self.calendarPillLayer.standaloneMode = YES;
                self.calendarPillLayer.revealProgress = (CGFloat)self.calendarPillSpringPos;
                [self.calendarPillLayer layoutForPillRect:localSlotRect
                                        calendarTileFrame:CGRectZero
                                                tileInset:outputs[outIdx].tileInset
                                              orientation:prefs.orientation
                                           darkAppearance:floorDark
                                                    scale:scale];
                if (self.draggedWidgetPill == DKDraggedWidgetPillCalendar) {
                    self.calendarPillLayer.opacity *= 0.24f;
                }
                laidOutCalendarPill = YES;
            } else if (standaloneSlots[sp].kind == DKDraggedWidgetPillWeather) {
                self.weatherPillCurrentFrame = localSlotRect;
                self.weatherPillLayer.standaloneMode = YES;
                self.weatherPillLayer.revealProgress = (CGFloat)self.weatherPillSpringPos;
                [self.weatherPillLayer layoutForPillRect:localSlotRect
                                        weatherTileFrame:CGRectZero
                                               tileInset:outputs[outIdx].tileInset
                                             orientation:prefs.orientation
                                          darkAppearance:floorDark
                                                   scale:scale];
                if (self.draggedWidgetPill == DKDraggedWidgetPillWeather) {
                    self.weatherPillLayer.opacity *= 0.24f;
                }
                laidOutWeatherPill = YES;
            } else if (standaloneSlots[sp].kind == DKDraggedWidgetPillMiniPlayer) {
                self.miniPlayerCurrentFrame = localSlotRect;
                self.miniPlayerLayer.revealProgress = (CGFloat)self.miniPlayerSpringPos;
                [self.miniPlayerLayer layoutForCardRect:localSlotRect
                                              tileInset:outputs[outIdx].tileInset
                                            orientation:prefs.orientation
                                         darkAppearance:floorDark
                                                  scale:scale];
                if (self.draggedWidgetPill == DKDraggedWidgetPillMiniPlayer) {
                    self.miniPlayerLayer.opacity *= 0.24f;
                }
                laidOutMiniPlayer = YES;
            }
            outIdx++;
        }

        DKTile *t = tiles[i];
        BOOL suppressedTile = (suppressMsgTile && i == (size_t)msgTileIdx) ||
                              (suppressCalTile && i == (size_t)calTileIdx) ||
                              (suppressWeatherTile && i == (size_t)weatherTileIdx);
        if (suppressedTile) {
            t.currentFrame = CGRectZero;
            t.layer.hidden = YES;
            if (t.identifier) {
                self.iconGlassViews[t.identifier].hidden = YES;
            }
            continue;
        }
        t.layer.hidden = NO;
        DKFloatRect fr = outputs[outIdx].frame;
        CGRect localTileRect = CGRectMake(
            fr.x0 - winRect.origin.x,
            fr.y0 - winRect.origin.y,
            DKFloatRectWidth(fr),
            DKFloatRectHeight(fr)
        );
        t.currentFrame = localTileRect;
        t.layer.showsIndicator = prefs.showProcessIndicators && t.running && !t.exiting &&
                                 (t.kind == DKTileKindApplication || t.kind == DKTileKindAppGroup);
        t.layer.activeFrontmost = t.activeFrontmost;
        t.layer.opacity = (t == self.draggedTile) ? 0.18f : t.blendAnim.now;

        CGFloat tileInsetVal = outputs[outIdx].tileInset;
        CGFloat floorCross = (prefs.orientation == DKOrientationBottom)
            ? DKFloatRectHeight(res.floorFrame)
            : DKFloatRectWidth(res.floorFrame);
        t.layer.floorThickness = floorCross;
        [t.layer layoutForTileRect:localTileRect
                         tileInset:tileInsetVal
                      baseTileSize:res.tileSize
                       orientation:prefs.orientation
                    darkAppearance:floorDark
                             scale:scale];

        float ps = prefs.enablePressScale ? t.pressScaleAnim.now : 1.0f;
        float liftFrac = (prefs.enablePressScale && ps > 1.0f) ? (ps - 1.0f) * 0.4f : 0.0f;
        if (prefs.enablePressScale) {
            [t.layer setPressScale:ps liftFraction:liftFrac orientation:prefs.orientation];
        } else {
            [t.layer setPressScale:1.0 liftFraction:0.0 orientation:prefs.orientation];
        }

        // Sync live 1:1 Image 2 Liquid Glass squircle underneath each App Group Dock tile's 2x2 icons
        if (useNativeGlass && t.kind == DKTileKindAppGroup && t.identifier.length > 0) {
            t.layer.imageLayer.hidden = NO;
            if (!t.usesExternalLiquidGlass) {
                t.usesExternalLiquidGlass = YES;
                [t refreshIconForDarkAppearance:dark trashFull:NO];
            }
            [activeGroupTileIDs addObject:t.identifier];
            DKGlassFloorView *gv = self.appGroupGlassViews[t.identifier];
            if (!gv) {
                gv = [[DKGlassFloorView alloc] initWithFrame:NSZeroRect];
                gv.glassStyle = DKGlassStyleLiquidSquircle;
                [self.widgetGlassHostView addSubview:gv];
                self.appGroupGlassViews[t.identifier] = gv;
            }
            CGFloat iconInset = MIN(tileInsetVal, MIN(localTileRect.size.width, localTileRect.size.height) * 0.15);
            CGRect iconRect = CGRectInset(localTileRect, iconInset, iconInset);
            CGFloat iconSide = MIN(iconRect.size.width, iconRect.size.height);
            CGFloat mergeMul = t.layer.mergeTargetHighlighted ? 1.12 : 1.0;
            CGFloat pocketSide = iconSide * (412.0 / 512.0) * (CGFloat)ps * mergeMul;
            CGFloat cx = CGRectGetMidX(iconRect);
            CGFloat cy = CGRectGetMidY(iconRect);
            if (fabsf(liftFrac) > 1e-4f) {
                if (prefs.orientation == DKOrientationBottom) cy += liftFrac * localTileRect.size.height;
                else if (prefs.orientation == DKOrientationLeft) cx += liftFrac * localTileRect.size.width;
                else cx -= liftFrac * localTileRect.size.width;
            }
            CGRect pocketFrame = CGRectMake(cx - pocketSide * 0.5, cy - pocketSide * 0.5, pocketSide, pocketSide);
            gv.darkAppearance = iconMon.requiresGlassBackground ? iconMon.glassUsesDarkColorScheme : dark;
            gv.glassTintColor = iconMon.glassTintColor;
            gv.cornerRadius = pocketSide * (94.0 / 412.0);
            gv.frame = NSRectFromCGRect(pocketFrame);
            gv.alphaValue = t.layer.opacity;
            gv.hidden = (pocketSide < 6.0 || t.layer.opacity <= 0.01f);
        } else if (useLiveGlassIcons && t.glassForegroundIcon && t.identifier.length > 0) {
            // Exact 1:1 macOS 26 Dock.app live Clear / Tinted Liquid Glass app icon (0x1000a0f90..0x1000a1560):
            // NSGlassEffectView (variant=3, cornerRadius=0.26*w, inset=round(0.09765625*side)-0.5) +
            // sibling foreground CALayer composited via kCAFilterClearIconBlendMode / kCAFilterScreenBlendMode.
            [activeIconGlassIDs addObject:t.identifier];
            DKGlassFloorView *igv = self.iconGlassViews[t.identifier];
            if (!igv) {
                igv = [[DKGlassFloorView alloc] initWithFrame:NSZeroRect];
                igv.glassStyle = DKGlassStyleAppIcon;
                [self.widgetGlassHostView addSubview:igv];
                self.iconGlassViews[t.identifier] = igv;
            }
            CGFloat iconInset = MIN(tileInsetVal, MIN(localTileRect.size.width, localTileRect.size.height) * 0.15);
            CGRect iconRect = CGRectInset(localTileRect, iconInset, iconInset);
            CGFloat mergeMul = t.layer.mergeTargetHighlighted ? 1.12 : 1.0;
            CGFloat iconSide = MIN(iconRect.size.width, iconRect.size.height) * (CGFloat)ps * mergeMul;
            CGFloat glassPad = [DKIconAppearanceMonitor glassSquircleInsetForIconSide:iconSide backingScale:scale];
            CGFloat glassSide = MAX(4.0, iconSide - 2.0 * glassPad);
            CGFloat cx = CGRectGetMidX(iconRect);
            CGFloat cy = CGRectGetMidY(iconRect);
            if (fabsf(liftFrac) > 1e-4f) {
                if (prefs.orientation == DKOrientationBottom) cy += liftFrac * localTileRect.size.height;
                else if (prefs.orientation == DKOrientationLeft) cx += liftFrac * localTileRect.size.width;
                else cx -= liftFrac * localTileRect.size.width;
            }
            CGRect glassFrame = CGRectMake(cx - glassSide * 0.5, cy - glassSide * 0.5, glassSide, glassSide);
            igv.darkAppearance = iconMon.glassUsesDarkColorScheme;
            igv.glassTintColor = iconMon.glassTintColor;
            igv.cornerRadius = glassSide * 0.26;
            igv.frame = NSRectFromCGRect(glassFrame);
            CGFloat combinedAlpha = (CGFloat)t.layer.opacity * (CGFloat)t.layer.imageLayer.opacity;
            igv.alphaValue = combinedAlpha;
            igv.hidden = (glassSide < 6.0 || combinedAlpha <= 0.01);

            CGImageRef fgCG = t.glassForegroundCGImage;
            [igv setAppIconForegroundImage:fgCG
                         compositingFilter:iconMon.iconCompositingFilterName
                       allowsColorMatching:iconMon.allowsColorMatchingForGlassIcon
                        prefersHighDynamic:iconMon.prefersHighDynamicRangeForGlassIcon
                               iconPadding:glassPad];
            igv.appIconPressed = t.layer.pressed;
            t.layer.imageLayer.hidden = (fgCG != NULL);
        } else {
            t.layer.imageLayer.hidden = NO;
        }
        outIdx++;

        if (includeMessagesPill && !messagesPillStandalone && i == (size_t)msgTileIdx) {
            DKFloatRect afr = outputs[outIdx].frame;
            CGRect localAvRect = CGRectMake(
                afr.x0 - winRect.origin.x,
                afr.y0 - winRect.origin.y,
                DKFloatRectWidth(afr),
                DKFloatRectHeight(afr)
            );
            CGRect pillUnion = CGRectUnion(localTileRect, localAvRect);
            self.messagesPillCurrentFrame = pillUnion;
            self.messagesPillLayer.standaloneMode = NO;
            self.messagesPillLayer.revealProgress = (CGFloat)self.messagesPillSpringPos;
            [self.messagesPillLayer layoutForPillRect:pillUnion
                                    messagesTileFrame:localTileRect
                                            tileInset:outputs[outIdx].tileInset
                                          orientation:prefs.orientation
                                       darkAppearance:floorDark
                                                scale:scale];
            laidOutMessagesPill = YES;
            outIdx++;
        }

        if (includeCalendarPill && !calendarPillStandalone && i == (size_t)calTileIdx) {
            DKFloatRect cfr = outputs[outIdx].frame;
            CGRect localCalSlot = CGRectMake(
                cfr.x0 - winRect.origin.x,
                cfr.y0 - winRect.origin.y,
                DKFloatRectWidth(cfr),
                DKFloatRectHeight(cfr)
            );
            CGRect pillUnion = CGRectUnion(localTileRect, localCalSlot);
            self.calendarPillCurrentFrame = pillUnion;
            self.calendarPillLayer.standaloneMode = NO;
            self.calendarPillLayer.revealProgress = (CGFloat)self.calendarPillSpringPos;
            [self.calendarPillLayer layoutForPillRect:pillUnion
                                    calendarTileFrame:localTileRect
                                            tileInset:outputs[outIdx].tileInset
                                          orientation:prefs.orientation
                                       darkAppearance:floorDark
                                                scale:scale];
            laidOutCalendarPill = YES;
            outIdx++;
        }

        if (includeWeatherPill && !weatherPillStandalone && i == (size_t)weatherTileIdx) {
            DKFloatRect wfr = outputs[outIdx].frame;
            CGRect localWeatherSlot = CGRectMake(
                wfr.x0 - winRect.origin.x,
                wfr.y0 - winRect.origin.y,
                DKFloatRectWidth(wfr),
                DKFloatRectHeight(wfr)
            );
            CGRect pillUnion = CGRectUnion(localTileRect, localWeatherSlot);
            self.weatherPillCurrentFrame = pillUnion;
            self.weatherPillLayer.standaloneMode = NO;
            self.weatherPillLayer.revealProgress = (CGFloat)self.weatherPillSpringPos;
            [self.weatherPillLayer layoutForPillRect:pillUnion
                                    weatherTileFrame:localTileRect
                                           tileInset:outputs[outIdx].tileInset
                                         orientation:prefs.orientation
                                      darkAppearance:floorDark
                                               scale:scale];
            laidOutWeatherPill = YES;
            outIdx++;
        }
    }
    if (includeDragGap && dragGapIdx == count) {
        outIdx++;
    }
    for (size_t sp = 0; sp < standaloneCount; ++sp) {
        if (standaloneSlots[sp].insertIdx != count) continue;
        DKFloatRect sfr = outputs[outIdx].frame;
        CGRect localSlotRect = CGRectMake(
            sfr.x0 - winRect.origin.x,
            sfr.y0 - winRect.origin.y,
            DKFloatRectWidth(sfr),
            DKFloatRectHeight(sfr)
        );
        if (standaloneSlots[sp].kind == DKDraggedWidgetPillMessages) {
            self.messagesPillCurrentFrame = localSlotRect;
            self.messagesPillLayer.standaloneMode = YES;
            self.messagesPillLayer.revealProgress = (CGFloat)self.messagesPillSpringPos;
            [self.messagesPillLayer layoutForPillRect:localSlotRect
                                    messagesTileFrame:CGRectZero
                                            tileInset:outputs[outIdx].tileInset
                                          orientation:prefs.orientation
                                       darkAppearance:floorDark
                                                scale:scale];
            if (self.draggedWidgetPill == DKDraggedWidgetPillMessages) self.messagesPillLayer.opacity *= 0.24f;
            laidOutMessagesPill = YES;
        } else if (standaloneSlots[sp].kind == DKDraggedWidgetPillCalendar) {
            self.calendarPillCurrentFrame = localSlotRect;
            self.calendarPillLayer.standaloneMode = YES;
            self.calendarPillLayer.revealProgress = (CGFloat)self.calendarPillSpringPos;
            [self.calendarPillLayer layoutForPillRect:localSlotRect
                                    calendarTileFrame:CGRectZero
                                            tileInset:outputs[outIdx].tileInset
                                          orientation:prefs.orientation
                                       darkAppearance:floorDark
                                                scale:scale];
            if (self.draggedWidgetPill == DKDraggedWidgetPillCalendar) self.calendarPillLayer.opacity *= 0.24f;
            laidOutCalendarPill = YES;
        } else if (standaloneSlots[sp].kind == DKDraggedWidgetPillWeather) {
            self.weatherPillCurrentFrame = localSlotRect;
            self.weatherPillLayer.standaloneMode = YES;
            self.weatherPillLayer.revealProgress = (CGFloat)self.weatherPillSpringPos;
            [self.weatherPillLayer layoutForPillRect:localSlotRect
                                    weatherTileFrame:CGRectZero
                                           tileInset:outputs[outIdx].tileInset
                                         orientation:prefs.orientation
                                      darkAppearance:floorDark
                                               scale:scale];
            if (self.draggedWidgetPill == DKDraggedWidgetPillWeather) self.weatherPillLayer.opacity *= 0.24f;
            laidOutWeatherPill = YES;
        } else if (standaloneSlots[sp].kind == DKDraggedWidgetPillMiniPlayer) {
            self.miniPlayerCurrentFrame = localSlotRect;
            self.miniPlayerLayer.revealProgress = (CGFloat)self.miniPlayerSpringPos;
            [self.miniPlayerLayer layoutForCardRect:localSlotRect
                                          tileInset:outputs[outIdx].tileInset
                                        orientation:prefs.orientation
                                     darkAppearance:floorDark
                                              scale:scale];
            if (self.draggedWidgetPill == DKDraggedWidgetPillMiniPlayer) self.miniPlayerLayer.opacity *= 0.24f;
            laidOutMiniPlayer = YES;
        }
        outIdx++;
    }

    if (!laidOutMiniPlayer) {
        self.miniPlayerCurrentFrame = CGRectZero;
        self.miniPlayerLayer.revealProgress = 0.0;
        self.miniPlayerLayer.hidden = YES;
    }
    if (!laidOutMessagesPill) {
        self.messagesPillCurrentFrame = CGRectZero;
        self.messagesPillLayer.revealProgress = 0.0;
        self.messagesPillLayer.hidden = YES;
    }
    if (!laidOutCalendarPill) {
        self.calendarPillCurrentFrame = CGRectZero;
        self.calendarPillLayer.revealProgress = 0.0;
        self.calendarPillLayer.hidden = YES;
    }
    if (!laidOutWeatherPill) {
        self.weatherPillCurrentFrame = CGRectZero;
        self.weatherPillLayer.revealProgress = 0.0;
        self.weatherPillLayer.hidden = YES;
    }

    // Sync live 1:1 Image 2 Liquid Glass capsules for Messages pill, Calendar pill & Mini Player, and prune removed App Groups
    if (self.messagesGlassView) {
        CGRect msgBox = self.messagesPillLayer.capsuleFrameInSuperlayer;
        BOOL showMsgGlass = laidOutMessagesPill && !self.messagesPillLayer.hidden &&
                            msgBox.size.width >= 6.0 && msgBox.size.height >= 6.0;
        self.messagesGlassView.hidden = !showMsgGlass;
        if (showMsgGlass) {
            self.messagesGlassView.darkAppearance = floorDark;
            self.messagesGlassView.cornerRadius = self.messagesPillLayer.capsuleCornerRadius;
            self.messagesGlassView.frame = NSRectFromCGRect(msgBox);
            self.messagesGlassView.alphaValue = self.messagesPillLayer.opacity;
        }
    }
    if (self.calendarGlassView) {
        CGRect calBox = self.calendarPillLayer.capsuleFrameInSuperlayer;
        BOOL showCalGlass = laidOutCalendarPill && !self.calendarPillLayer.hidden &&
                            calBox.size.width >= 6.0 && calBox.size.height >= 6.0;
        self.calendarGlassView.hidden = !showCalGlass;
        if (showCalGlass) {
            self.calendarGlassView.darkAppearance = floorDark;
            self.calendarGlassView.cornerRadius = self.calendarPillLayer.capsuleCornerRadius;
            self.calendarGlassView.frame = NSRectFromCGRect(calBox);
            self.calendarGlassView.alphaValue = self.calendarPillLayer.opacity;
        }
    }
    if (self.weatherGlassView) {
        CGRect wBox = self.weatherPillLayer.capsuleFrameInSuperlayer;
        BOOL showWeatherGlass = laidOutWeatherPill && !self.weatherPillLayer.hidden &&
                                wBox.size.width >= 6.0 && wBox.size.height >= 6.0;
        self.weatherGlassView.hidden = !showWeatherGlass;
        if (showWeatherGlass) {
            self.weatherGlassView.darkAppearance = floorDark;
            self.weatherGlassView.cornerRadius = self.weatherPillLayer.capsuleCornerRadius;
            self.weatherGlassView.frame = NSRectFromCGRect(wBox);
            self.weatherGlassView.alphaValue = self.weatherPillLayer.opacity;
        }
    }
    if (self.miniPlayerGlassView) {
        CGRect mpBox = self.miniPlayerLayer.cardFrameInSuperlayer;
        BOOL showMpGlass = laidOutMiniPlayer && !self.miniPlayerLayer.hidden &&
                           mpBox.size.width >= 6.0 && mpBox.size.height >= 6.0;
        self.miniPlayerGlassView.hidden = !showMpGlass;
        if (showMpGlass) {
            self.miniPlayerGlassView.darkAppearance = floorDark;
            self.miniPlayerGlassView.cornerRadius = self.miniPlayerLayer.cardCornerRadius;
            self.miniPlayerGlassView.frame = NSRectFromCGRect(mpBox);
            self.miniPlayerGlassView.alphaValue = self.miniPlayerLayer.opacity;
        }
    }
    if (useNativeGlass && self.appGroupGlassViews.count > 0) {
        for (NSString *existingID in [self.appGroupGlassViews.allKeys copy]) {
            if (![activeGroupTileIDs containsObject:existingID]) {
                [self.appGroupGlassViews[existingID] removeFromSuperview];
                [self.appGroupGlassViews removeObjectForKey:existingID];
            }
        }
    }
    if (self.iconGlassViews.count > 0) {
        for (NSString *existingID in [self.iconGlassViews.allKeys copy]) {
            if (!activeIconGlassIDs || ![activeIconGlassIDs containsObject:existingID]) {
                [self.iconGlassViews[existingID] removeFromSuperview];
                [self.iconGlassViews removeObjectForKey:existingID];
            }
        }
    }

    [CATransaction commit];

    // Sync exact local hit rect + dynamic WindowServer click-through AFTER fresh tile frames are laid out
    NSRect screenHit = [self dockInteractiveScreenRect];
    self.hostView.interactiveHitRect = NSIsEmptyRect(screenHit)
        ? NSZeroRect
        : NSOffsetRect(screenHit, -winRect.origin.x, -winRect.origin.y);
    self.hostView.bezelHUDHitRect = (self.bezelHUDSpringPos > 0.12 && !CGRectIsEmpty(self.bezelHUDCurrentFrame))
        ? NSRectFromCGRect(self.bezelHUDCurrentFrame)
        : NSZeroRect;
    [self syncDockWindowMouseCaptureForScreenPoint:NSEvent.mouseLocation];

    // Keep tooltip pinned to hovered tile, hovered unread Messages avatar, or vertical Mini Player
    if (self.hoveredMessagesAvatarIndex >= 0 &&
        (NSUInteger)self.hoveredMessagesAvatarIndex < self.messagesPillLayer.threads.count &&
        self.messagesPillSpringPos > 0.5 && !self.isMagnificationFrozen && !self.draggedTile && !self.stackController.isExpanded && self.autoHideAnim.now < 0.2f) {
        DKUnreadMessageThread *th = self.messagesPillLayer.threads[(NSUInteger)self.hoveredMessagesAvatarIndex];
        CGRect avLocal = [self.messagesPillLayer avatarFrameInSuperlayerForIndex:self.hoveredMessagesAvatarIndex];
        NSRect screenAv = NSOffsetRect(NSRectFromCGRect(avLocal), winRect.origin.x, winRect.origin.y);
        [self.labelWindow showLabel:th.displayName
                     secondaryLabel:th.previewText
                        forTileRect:screenAv
                        orientation:prefs.orientation
                             screen:screen];
    } else if (self.pointerInsideMiniPlayer && self.miniPlayerSpringPos > 0.5 && !self.isMagnificationFrozen && !self.draggedTile && !self.stackController.isExpanded && self.autoHideAnim.now < 0.2f) {
        if (prefs.orientation == DKOrientationBottom) {
            [self.labelWindow hideTooltip];
        } else {
            DKNowPlayingSnapshot *snap = self.nowPlayingMonitor.currentSnapshot;
            if (snap.displayTitle.length > 0) {
                NSString *singleLine = (snap.artist.length > 0 && ![snap.artist isEqualToString:snap.displayTitle])
                    ? [NSString stringWithFormat:@"%@ — %@", snap.displayTitle, snap.artist]
                    : snap.displayTitle;
                NSRect screenMp = NSOffsetRect(self.miniPlayerCurrentFrame, winRect.origin.x, winRect.origin.y);
                [self.labelWindow showLabel:singleLine
                             secondaryLabel:nil
                                forTileRect:screenMp
                                orientation:prefs.orientation
                                     screen:screen];
            }
        }
    } else if (self.hoveredTile && self.pointerInsideDock && !self.isMagnificationFrozen && !self.draggedTile && !self.stackController.isExpanded && !self.appGroupController.isExpanded && !self.windowPreviewController.isVisible && !self.calendarPeekController.isVisible && !self.weatherPeekController.isVisible && self.autoHideAnim.now < 0.2f) {
        NSRect screenTile = NSOffsetRect(self.hoveredTile.currentFrame, winRect.origin.x, winRect.origin.y);
        NSString *tooltipLabel = self.hoveredTile.label;
        if (self.hoveredTile.kind == DKTileKindAppGroup && tooltipLabel.length == 0) {
            tooltipLabel = NSLocalizedString(@"App Group", nil);
        }
        [self.labelWindow showLabel:tooltipLabel
                     secondaryLabel:self.hoveredTile.secondaryLabel
                        forTileRect:screenTile
                        orientation:prefs.orientation
                             screen:screen];
    } else if (self.windowPreviewController.isVisible || self.calendarPeekController.isVisible || self.weatherPeekController.isVisible || self.stackController.isExpanded) {
        [self.labelWindow hideTooltip];
    }

    free(inputs);
    free(outputs);

    // Prune any unpinned/recent tiles whose 500ms Dock.app death collapse just finished
    if ([self.model hasExitingTiles]) {
        if ([self.model pruneCompletedExitingTilesAtMs:nowMs]) {
            [self syncTileSublayers];
            anyAnimating = YES;
        } else {
            anyAnimating = YES;
        }
    }

    if (!anyAnimating) {
        [self sleepAnimationLoopIfIdle];
        if (miniPlayerNeedsVisualTick && !self.systemAsleepOrLocked) {
            [self syncMiniPlayerVisualTimer];
        } else {
            [self stopMiniPlayerVisualTimer];
        }
    } else {
        [self stopMiniPlayerVisualTimer];
    }
}

#pragma mark - Hit Testing

- (nullable DKTile *)tileAtLocalPoint:(NSPoint)localPt {
    for (DKTile *t in self.model.allTiles) {
        if (NSPointInRect(localPt, t.currentFrame)) {
            return t;
        }
    }
    return nil;
}

- (BOOL)isLocalPointInFloor:(NSPoint)localPt {
    NSRect baseFloor = NSIsEmptyRect(self.lastLocalDockBaseFloorRect) ? self.floorView.frame : self.lastLocalDockBaseFloorRect;
    if (NSPointInRect(localPt, baseFloor)) return YES;
    if (self.bezelHUDSpringPos > 0.12 && !CGRectIsEmpty(self.bezelHUDCurrentFrame) &&
        CGRectContainsPoint(self.bezelHUDCurrentFrame, localPt)) {
        return YES;
    }
    return NO;
}


#pragma mark - Responsive Multi-Pill Scale Compression

+ (void)computeResponsivePillScalesForScreenPrimary:(CGFloat)screenPrimary
                                    desiredTileSize:(float)desiredTileSize
                                      baseTileUnits:(float)baseTileUnits
                                        orientation:(DKOrientation)orientation
                                  includeMiniPlayer:(BOOL)includeMiniPlayer
                                includeMessagesPill:(BOOL)includeMessagesPill
                                     msgAvatarCount:(NSUInteger)msgAvatarCount
                                includeCalendarPill:(BOOL)includeCalendarPill
                             calendarPillStandalone:(BOOL)calendarPillStandalone
                                         outMPScale:(float *)outMPScale
                                        outMsgScale:(float *)outMsgScale
                                        outCalScale:(float *)outCalScale {
    [self computeResponsivePillScalesForScreenPrimary:screenPrimary
                                      desiredTileSize:desiredTileSize
                                        baseTileUnits:baseTileUnits
                                          orientation:orientation
                                    includeMiniPlayer:includeMiniPlayer
                                  includeMessagesPill:includeMessagesPill
                                       msgAvatarCount:msgAvatarCount
                                  includeCalendarPill:includeCalendarPill
                               calendarPillStandalone:calendarPillStandalone
                                   includeWeatherPill:NO
                                weatherPillStandalone:NO
                                           outMPScale:outMPScale
                                          outMsgScale:outMsgScale
                                          outCalScale:outCalScale
                                      outWeatherScale:NULL];
}

+ (void)computeResponsivePillScalesForScreenPrimary:(CGFloat)screenPrimary
                                    desiredTileSize:(float)desiredTileSize
                                      baseTileUnits:(float)baseTileUnits
                                        orientation:(DKOrientation)orientation
                                  includeMiniPlayer:(BOOL)includeMiniPlayer
                                includeMessagesPill:(BOOL)includeMessagesPill
                                     msgAvatarCount:(NSUInteger)msgAvatarCount
                                includeCalendarPill:(BOOL)includeCalendarPill
                             calendarPillStandalone:(BOOL)calendarPillStandalone
                                 includeWeatherPill:(BOOL)includeWeatherPill
                              weatherPillStandalone:(BOOL)weatherPillStandalone
                                         outMPScale:(float *)outMPScale
                                        outMsgScale:(float *)outMsgScale
                                        outCalScale:(float *)outCalScale
                                    outWeatherScale:(float * _Nullable)outWeatherScale {
    [self computeResponsivePillScalesForScreenPrimary:screenPrimary
                                      desiredTileSize:desiredTileSize
                                        baseTileUnits:baseTileUnits
                                          orientation:orientation
                                    includeMiniPlayer:includeMiniPlayer
                                  includeMessagesPill:includeMessagesPill
                                       msgAvatarCount:msgAvatarCount
                                  includeCalendarPill:includeCalendarPill
                               calendarPillStandalone:calendarPillStandalone
                                   includeWeatherPill:includeWeatherPill
                                weatherPillStandalone:weatherPillStandalone
                                    preferredCalScale:0.0f
                                preferredWeatherScale:0.0f
                                           outMPScale:outMPScale
                                          outMsgScale:outMsgScale
                                          outCalScale:outCalScale
                                      outWeatherScale:outWeatherScale];
}

+ (void)computeResponsivePillScalesForScreenPrimary:(CGFloat)screenPrimary
                                    desiredTileSize:(float)desiredTileSize
                                      baseTileUnits:(float)baseTileUnits
                                        orientation:(DKOrientation)orientation
                                  includeMiniPlayer:(BOOL)includeMiniPlayer
                                includeMessagesPill:(BOOL)includeMessagesPill
                                     msgAvatarCount:(NSUInteger)msgAvatarCount
                                includeCalendarPill:(BOOL)includeCalendarPill
                             calendarPillStandalone:(BOOL)calendarPillStandalone
                                 includeWeatherPill:(BOOL)includeWeatherPill
                              weatherPillStandalone:(BOOL)weatherPillStandalone
                                  preferredCalScale:(float)preferredCalScale
                              preferredWeatherScale:(float)preferredWeatherScale
                                         outMPScale:(float *)outMPScale
                                        outMsgScale:(float *)outMsgScale
                                        outCalScale:(float *)outCalScale
                                    outWeatherScale:(float * _Nullable)outWeatherScale {
    float mpScale = (orientation == DKOrientationBottom) ? DK_MINI_PLAYER_SCALE_H : DK_MINI_PLAYER_SCALE_V;
    float msgScale = (float)MIN((NSUInteger)3, MAX((NSUInteger)1, msgAvatarCount)) * 0.96f + 0.28f;
    float defaultCalScale = (orientation == DKOrientationBottom)
        ? (calendarPillStandalone ? (DK_CALENDAR_PILL_SCALE_H + 0.95f) : DK_CALENDAR_PILL_SCALE_H)
        : DK_CALENDAR_PILL_SCALE_V;
    float defaultWeatherScale = (orientation == DKOrientationBottom)
        ? (weatherPillStandalone ? (DK_WEATHER_PILL_SCALE_H + 0.95f) : DK_WEATHER_PILL_SCALE_H)
        : DK_WEATHER_PILL_SCALE_V;
    float calScale = (orientation == DKOrientationBottom && preferredCalScale > 0.1f) ? preferredCalScale : defaultCalScale;
    float weatherScale = (orientation == DKOrientationBottom && preferredWeatherScale > 0.1f) ? preferredWeatherScale : defaultWeatherScale;

    // Smooth continuous compression when multiple inline pills compete with many pinned apps on
    // compact displays (13"/14" MacBook), preserving comfortable app tile size instead of crushing icons.
    if (orientation == DKOrientationBottom && screenPrimary > 320.0) {
        float naturalPillUnits = (includeMiniPlayer ? mpScale : 0.0f) +
                                 (includeMessagesPill ? msgScale : 0.0f) +
                                 (includeCalendarPill ? calScale : 0.0f) +
                                 (includeWeatherPill ? weatherScale : 0.0f);
        if (naturalPillUnits > 0.1f) {
            float comfortableTilePx = fmaxf(38.0f, desiredTileSize * 0.78f);
            float availUnits = ((float)screenPrimary - 40.0f) / comfortableTilePx;
            float totalUnits = baseTileUnits + naturalPillUnits;
            if (totalUnits > availUnits) {
                float excess = totalUnits - availUnits;
                float t = fminf(1.0f, fmaxf(0.0f, excess / 4.5f));
                if (includeMiniPlayer) {
                    mpScale = DK_MINI_PLAYER_SCALE_H - (DK_MINI_PLAYER_SCALE_H - 2.38f) * t;
                }
                if (includeCalendarPill) {
                    float minCal = (preferredCalScale > 0.1f)
                        ? fminf(calScale, calendarPillStandalone ? 2.75f : 1.90f)
                        : (calendarPillStandalone ? 2.40f : 1.58f);
                    calScale = calScale - (calScale - minCal) * t;
                }
                if (includeWeatherPill) {
                    float minW = (preferredWeatherScale > 0.1f)
                        ? fminf(weatherScale, weatherPillStandalone ? 2.85f : 1.95f)
                        : (weatherPillStandalone ? 2.40f : 1.58f);
                    weatherScale = weatherScale - (weatherScale - minW) * t;
                }
                if (includeMessagesPill && msgAvatarCount >= 2 && t > 0.50f) {
                    float mt = (t - 0.50f) * 2.0f;
                    float tightened = 0.96f - 0.12f * mt;
                    msgScale = (float)MIN((NSUInteger)3, msgAvatarCount) * tightened + 0.24f;
                }
            }
        }
    }

    if (outMPScale) *outMPScale = mpScale;
    if (outMsgScale) *outMsgScale = msgScale;
    if (outCalScale) *outCalScale = calScale;
    if (outWeatherScale) *outWeatherScale = weatherScale;
}

#pragma mark - Exact Dock.app Separator Drag-Resize & Interactive Bounds

+ (float)minimumInteractiveTileSizeWithInlinePills:(BOOL)hasInlinePills {
    // Stock Dock.app allows 16pt for plain icons, while Cove enforces a crisp minimum floor
    // (28pt standard, 40pt when rich inline pills are active) so avatars, text & controls never crush.
    return hasInlinePills ? 40.0f : 28.0f;
}

+ (float)maximumFitTileSizeForScreenPrimary:(CGFloat)screenPrimary
                                 totalUnits:(float)totalUnits
                                modernGlass:(BOOL)modernGlass {
    if (screenPrimary <= 100.0 || totalUnits <= 0.1f) {
        return DK_TILE_SIZE_MAX;
    }
    // Mirrors Dock.app DKLayoutSolve (0x100011638..0x100011690): maxSpan = stageSpan + 12, paddedUnits = totalUnits + 2
    float paddedUnits = totalUnits + 2.0f;
    float maxSpan = (float)screenPrimary + 12.0f;
    float maxEff = fminf(DK_TILE_SIZE_MAX, maxSpan / paddedUnits);
    DKFloorInsets approx = DKComputeInsetsAndTileSize(fmaxf(12.0f, maxEff - 2.0f), modernGlass);
    float maxDesired = floorf(maxEff - 2.0f * approx.tileInset);
    return fminf(DK_TILE_SIZE_MAX, fmaxf(DK_TILE_SIZE_MIN, maxDesired));
}

+ (float)clampedInteractiveResizeTileSizeForRawSize:(float)rawSize
                                     hasInlinePills:(BOOL)hasInlinePills
                                      screenPrimary:(CGFloat)screenPrimary
                                         totalUnits:(float)totalUnits
                                        modernGlass:(BOOL)modernGlass
                                         optionHeld:(BOOL)optionHeld {
    float minDesired = [self minimumInteractiveTileSizeWithInlinePills:hasInlinePills];
    float maxFit = [self maximumFitTileSizeForScreenPrimary:screenPrimary
                                                 totalUnits:totalUnits
                                                modernGlass:modernGlass];
    // Never force minDesired above what physically fits on a narrow screen with many apps.
    float effMin = fminf(minDesired, maxFit);
    float effMax = fmaxf(effMin, fminf(DK_TILE_SIZE_MAX, maxFit));

    // Exact Dock 15.8 / 26.7 / 27.2 -[DockBarMouseEventHandler _handleResizeDockEvent:type:] (0x100083374):
    // floorf(clamp(rawSize, min, max)), and Option-drag snaps to 16pt increments (floor(s / 16) * 16).
    float clamped = floorf(fminf(effMax, fmaxf(effMin, rawSize)));
    if (optionHeld) {
        float snapped = floorf(clamped / 16.0f) * 16.0f;
        clamped = fminf(effMax, fmaxf(effMin, snapped));
    }
    return clamped;
}

@end
