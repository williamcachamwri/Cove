#import "DKWeatherPeekController.h"
#import <QuartzCore/QuartzCore.h>
#import <math.h>

static NSColor *DKWeatherPrimaryInk(BOOL dark) {
    return dark
        ? [NSColor colorWithWhite:1.0 alpha:0.95]
        : [NSColor colorWithWhite:0.08 alpha:0.90];
}

static NSColor *DKWeatherSecondaryInk(BOOL dark) {
    return dark
        ? [NSColor colorWithWhite:1.0 alpha:0.56]
        : [NSColor colorWithWhite:0.10 alpha:0.52];
}

static NSColor *DKWeatherMutedInk(BOOL dark) {
    return dark
        ? [NSColor colorWithWhite:1.0 alpha:0.30]
        : [NSColor colorWithWhite:0.10 alpha:0.28];
}

static NSColor *DKWeatherRainTint(BOOL dark) {
    return dark
        ? [NSColor colorWithSRGBRed:0.40 green:0.82 blue:1.00 alpha:0.96]
        : [NSColor colorWithSRGBRed:0.05 green:0.48 blue:0.88 alpha:0.94];
}

static NSShadow *DKWeatherSoftLegibilityShadow(BOOL dark) {
    NSShadow *sh = [[NSShadow alloc] init];
    sh.shadowColor = dark ? [NSColor colorWithWhite:0.0 alpha:0.28] : [NSColor colorWithWhite:1.0 alpha:0.24];
    sh.shadowOffset = NSMakeSize(0.0, -0.5);
    sh.shadowBlurRadius = 1.6;
    return sh;
}

static NSImage * _Nullable DKWeatherMulticolorSymbol(NSString *symbolName, CGFloat pointSize) {
    NSString *name = (symbolName.length > 0) ? symbolName : @"cloud.sun.fill";
    NSImage *img = [NSImage imageWithSystemSymbolName:name accessibilityDescription:name];
    if (!img) {
        img = [NSImage imageWithSystemSymbolName:@"cloud.sun.fill" accessibilityDescription:@"Weather"];
    }
    if (!img) return nil;
    NSImageSymbolConfiguration *sizeCfg = [NSImageSymbolConfiguration configurationWithPointSize:pointSize weight:NSFontWeightMedium];
    NSImageSymbolConfiguration *colorCfg = [NSImageSymbolConfiguration configurationPreferringMulticolor];
    return [img imageWithSymbolConfiguration:[sizeCfg configurationByApplyingConfiguration:colorCfg]] ?: img;
}

#pragma mark - Quiet Circular Hover Glyph Button (1:1 DKCalendarQuietButton)

@interface DKWeatherQuietButton : NSView
@property (nonatomic, copy) NSString *symbolName;
@property (nonatomic, assign) CGFloat pointSize;
@property (nonatomic, assign) BOOL darkAppearance;
@property (nonatomic, assign) BOOL hovered;
@property (nonatomic, assign) BOOL pressed;
@property (nonatomic, strong) CALayer *hoverDiscLayer;
@property (nonatomic, strong) NSImageView *iconView;
@property (nonatomic, copy, nullable) void (^onClick)(void);
@end

@implementation DKWeatherQuietButton

- (instancetype)initWithFrame:(NSRect)frame
                   symbolName:(NSString *)symbolName
                    pointSize:(CGFloat)pointSize
               darkAppearance:(BOOL)dark {
    self = [super initWithFrame:frame];
    if (self) {
        _symbolName = [symbolName copy];
        _pointSize = pointSize;
        _darkAppearance = dark;
        self.wantsLayer = YES;
        self.layer.masksToBounds = NO;

        CGFloat d = MIN(frame.size.width, frame.size.height);
        _hoverDiscLayer = [CALayer layer];
        _hoverDiscLayer.frame = CGRectMake((frame.size.width - d) * 0.5, (frame.size.height - d) * 0.5, d, d);
        _hoverDiscLayer.cornerRadius = d * 0.5;
        _hoverDiscLayer.opacity = 0.0f;
        [self.layer addSublayer:_hoverDiscLayer];

        _iconView = [[NSImageView alloc] initWithFrame:self.bounds];
        _iconView.imageScaling = NSImageScaleNone;
        [self addSubview:_iconView];
        [self refreshAppearance];

        NSTrackingArea *ta = [[NSTrackingArea alloc] initWithRect:self.bounds
                                                          options:NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways | NSTrackingInVisibleRect
                                                            owner:self
                                                         userInfo:nil];
        [self addTrackingArea:ta];
    }
    return self;
}

- (BOOL)acceptsFirstMouse:(nullable NSEvent *)event { (void)event; return YES; }

- (void)refreshAppearance {
    NSImageSymbolConfiguration *cfg = [NSImageSymbolConfiguration configurationWithPointSize:self.pointSize weight:NSFontWeightSemibold];
    NSImage *img = [NSImage imageWithSystemSymbolName:self.symbolName accessibilityDescription:self.symbolName];
    if (img) {
        img = [img imageWithSymbolConfiguration:cfg];
        img.template = YES;
        self.iconView.image = img;
    }
    self.iconView.contentTintColor = self.hovered ? DKWeatherPrimaryInk(self.darkAppearance) : DKWeatherSecondaryInk(self.darkAppearance);
    self.hoverDiscLayer.backgroundColor = self.darkAppearance
        ? [NSColor colorWithWhite:1.0 alpha:(self.pressed ? 0.18 : 0.11)].CGColor
        : [NSColor colorWithWhite:0.0 alpha:(self.pressed ? 0.12 : 0.07)].CGColor;
    self.hoverDiscLayer.opacity = (self.hovered || self.pressed) ? 1.0f : 0.0f;
}

- (void)mouseEntered:(NSEvent *)event { (void)event; self.hovered = YES; [NSCursor.pointingHandCursor set]; [self refreshAppearance]; }
- (void)mouseExited:(NSEvent *)event  { (void)event; self.hovered = NO; self.pressed = NO; [NSCursor.arrowCursor set]; [self refreshAppearance]; }
- (void)mouseDown:(NSEvent *)event    { (void)event; self.pressed = YES; [self refreshAppearance]; }
- (void)mouseUp:(NSEvent *)event {
    BOOL wasPressed = self.pressed;
    self.pressed = NO;
    [self refreshAppearance];
    NSPoint local = [self convertPoint:event.locationInWindow fromView:nil];
    if (wasPressed && NSPointInRect(local, NSInsetRect(self.bounds, -4.0, -4.0)) && self.onClick) {
        self.onClick();
    }
}

@end

#pragma mark - Quiet Footer Link Button (1:1 DKCalendarPillButton)

@interface DKWeatherFooterButton : NSView
@property (nonatomic, assign) BOOL darkAppearance;
@property (nonatomic, assign) BOOL hovered;
@property (nonatomic, assign) BOOL pressed;
@property (nonatomic, strong) CALayer *bgLayer;
@property (nonatomic, strong) NSTextField *labelField;
@property (nonatomic, copy, nullable) void (^onClick)(void);
@end

@implementation DKWeatherFooterButton

- (instancetype)initWithFrame:(NSRect)frame title:(NSString *)title darkAppearance:(BOOL)dark {
    self = [super initWithFrame:frame];
    if (self) {
        _darkAppearance = dark;
        self.wantsLayer = YES;

        _bgLayer = [CALayer layer];
        _bgLayer.frame = self.bounds;
        _bgLayer.cornerRadius = 6.0;
        _bgLayer.cornerCurve = kCACornerCurveContinuous;
        [self.layer addSublayer:_bgLayer];

        _labelField = [NSTextField labelWithString:title];
        _labelField.font = [NSFont systemFontOfSize:9.5 weight:NSFontWeightMedium];
        _labelField.alignment = NSTextAlignmentLeft;
        _labelField.lineBreakMode = NSLineBreakByTruncatingTail;
        _labelField.frame = NSMakeRect(3.0, floor((frame.size.height - 13.0) * 0.5), frame.size.width - 6.0, 13.0);
        [self addSubview:_labelField];
        [self refreshAppearance];

        NSTrackingArea *ta = [[NSTrackingArea alloc] initWithRect:self.bounds
                                                          options:NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways | NSTrackingInVisibleRect
                                                            owner:self
                                                         userInfo:nil];
        [self addTrackingArea:ta];
    }
    return self;
}

- (BOOL)acceptsFirstMouse:(nullable NSEvent *)event { (void)event; return YES; }

- (void)refreshAppearance {
    BOOL dark = self.darkAppearance;
    self.bgLayer.backgroundColor = dark
        ? [NSColor colorWithWhite:1.0 alpha:(self.hovered ? 0.09 : 0.0)].CGColor
        : [NSColor colorWithWhite:0.0 alpha:(self.hovered ? 0.06 : 0.0)].CGColor;
    self.labelField.textColor = self.hovered ? DKWeatherPrimaryInk(dark) : DKWeatherSecondaryInk(dark);
}

- (void)mouseEntered:(NSEvent *)event { (void)event; self.hovered = YES; [NSCursor.pointingHandCursor set]; [self refreshAppearance]; }
- (void)mouseExited:(NSEvent *)event  { (void)event; self.hovered = NO; self.pressed = NO; [NSCursor.arrowCursor set]; [self refreshAppearance]; }
- (void)mouseDown:(NSEvent *)event    { (void)event; self.pressed = YES; [self refreshAppearance]; }
- (void)mouseUp:(NSEvent *)event {
    BOOL wasPressed = self.pressed;
    self.pressed = NO;
    [self refreshAppearance];
    NSPoint local = [self convertPoint:event.locationInWindow fromView:nil];
    if (wasPressed && NSPointInRect(local, NSInsetRect(self.bounds, -2.0, -2.0)) && self.onClick) {
        self.onClick();
    }
}

@end

#pragma mark - Daily Forecast Row with Apple Weather Thermal Range Bar

@interface DKWeatherDailyRowView : NSView
@property (nonatomic, strong) CALayer *hoverPillLayer;
@property (nonatomic, copy, nullable) void (^onActivate)(void);
@end

@implementation DKWeatherDailyRowView

- (instancetype)initWithFrame:(NSRect)frame
                        entry:(DKWeatherDayEntry *)entry
                      weekMin:(double)weekMin
                      weekMax:(double)weekMax
                 currentTempC:(double)currentTempC
                     tempUnit:(DKWeatherTempUnit)unit
               darkAppearance:(BOOL)dark {
    self = [super initWithFrame:frame];
    if (self) {
        self.wantsLayer = YES;
        self.layer.masksToBounds = NO;

        _hoverPillLayer = [CALayer layer];
        _hoverPillLayer.frame = self.bounds;
        _hoverPillLayer.cornerRadius = 7.0;
        _hoverPillLayer.cornerCurve = kCACornerCurveContinuous;
        _hoverPillLayer.backgroundColor = dark
            ? [NSColor colorWithWhite:1.0 alpha:0.09].CGColor
            : [NSColor colorWithWhite:0.0 alpha:0.06].CGColor;
        _hoverPillLayer.opacity = 0.0f;
        [self.layer addSublayer:_hoverPillLayer];

        CGFloat h = frame.size.height;
        CGFloat w = frame.size.width;

        // 1. Day label ("Today", "Tue", ...)
        NSTextField *dayFld = [NSTextField labelWithString:(entry.dayLabel ?: @"")];
        dayFld.font = [NSFont systemFontOfSize:11.0 weight:(entry.isToday ? NSFontWeightSemibold : NSFontWeightMedium)];
        dayFld.textColor = DKWeatherPrimaryInk(dark);
        dayFld.shadow = DKWeatherSoftLegibilityShadow(dark);
        dayFld.frame = NSMakeRect(4.0, floor((h - 14.0) * 0.5), 39.0, 14.0);
        [self addSubview:dayFld];

        // 2. Multicolor SF Symbol
        NSImageView *iconV = [[NSImageView alloc] initWithFrame:NSMakeRect(44.0, floor((h - 18.0) * 0.5), 18.0, 18.0)];
        iconV.imageScaling = NSImageScaleProportionallyUpOrDown;
        iconV.image = DKWeatherMulticolorSymbol(entry.symbolName, 12.5);
        [self addSubview:iconV];

        // 3. Low temp (right-aligned monospaced secondary)
        NSString *loStr = [DKWeatherMonitor formattedTemperatureFromCelsius:entry.lowTempC unit:unit];
        NSTextField *loFld = [NSTextField labelWithString:loStr];
        loFld.alignment = NSTextAlignmentRight;
        loFld.font = [NSFont monospacedDigitSystemFontOfSize:10.5 weight:NSFontWeightMedium];
        loFld.textColor = DKWeatherSecondaryInk(dark);
        loFld.frame = NSMakeRect(64.0, floor((h - 14.0) * 0.5), 25.0, 14.0);
        [self addSubview:loFld];

        // 4. High temp (pinned right)
        NSString *hiStr = [DKWeatherMonitor formattedTemperatureFromCelsius:entry.highTempC unit:unit];
        NSTextField *hiFld = [NSTextField labelWithString:hiStr];
        hiFld.alignment = NSTextAlignmentRight;
        hiFld.font = [NSFont monospacedDigitSystemFontOfSize:10.5 weight:NSFontWeightSemibold];
        hiFld.textColor = DKWeatherPrimaryInk(dark);
        hiFld.shadow = DKWeatherSoftLegibilityShadow(dark);
        hiFld.frame = NSMakeRect(w - 29.0, floor((h - 14.0) * 0.5), 25.0, 14.0);
        [self addSubview:hiFld];

        // 5. Authentic Apple Weather proportional thermal-spectrum bar
        CGFloat barX = 94.0;
        CGFloat barW = MAX(24.0, (w - 33.0) - barX);
        CGFloat barH = 4.0;
        CGFloat barY = floor((h - barH) * 0.5);

        CALayer *track = [CALayer layer];
        track.frame = CGRectMake(barX, barY, barW, barH);
        track.cornerRadius = barH * 0.5;
        track.backgroundColor = dark
            ? [NSColor colorWithWhite:1.0 alpha:0.14].CGColor
            : [NSColor colorWithWhite:0.0 alpha:0.10].CGColor;
        [self.layer addSublayer:track];

        double span = MAX(1.0, weekMax - weekMin);
        double loFrac = fmin(1.0, fmax(0.0, (entry.lowTempC - weekMin) / span));
        double hiFrac = fmin(1.0, fmax(loFrac + 0.08, (entry.highTempC - weekMin) / span));
        CGFloat segX = barX + round(barW * loFrac);
        CGFloat segW = MAX(6.0, round(barW * (hiFrac - loFrac)));
        if (segX + segW > barX + barW) segW = (barX + barW) - segX;

        CAGradientLayer *fill = [CAGradientLayer layer];
        fill.frame = CGRectMake(segX, barY, segW, barH);
        fill.cornerRadius = barH * 0.5;
        fill.startPoint = CGPointMake(0.0, 0.5);
        fill.endPoint = CGPointMake(1.0, 0.5);
        double midC = (entry.lowTempC + entry.highTempC) * 0.5;
        fill.colors = @[
            (__bridge id)[DKWeatherMonitor thermalColorForCelsius:entry.lowTempC].CGColor,
            (__bridge id)[DKWeatherMonitor thermalColorForCelsius:midC].CGColor,
            (__bridge id)[DKWeatherMonitor thermalColorForCelsius:entry.highTempC].CGColor,
        ];
        [self.layer addSublayer:fill];

        // Today live temperature indicator dot on the range bar (signature macOS Weather detail)
        if (entry.isToday) {
            double curFrac = fmin(hiFrac, fmax(loFrac, (currentTempC - weekMin) / span));
            CGFloat dotD = 5.5;
            CGFloat dotCX = barX + barW * curFrac;
            CALayer *dot = [CALayer layer];
            dot.frame = CGRectMake(dotCX - dotD * 0.5, barY + (barH - dotD) * 0.5, dotD, dotD);
            dot.cornerRadius = dotD * 0.5;
            dot.backgroundColor = NSColor.whiteColor.CGColor;
            dot.borderColor = [NSColor colorWithWhite:0.0 alpha:0.42].CGColor;
            dot.borderWidth = 0.85;
            [self.layer addSublayer:dot];
        }

        NSTrackingArea *ta = [[NSTrackingArea alloc] initWithRect:self.bounds
                                                          options:NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways | NSTrackingInVisibleRect
                                                            owner:self
                                                         userInfo:nil];
        [self addTrackingArea:ta];
    }
    return self;
}

- (BOOL)acceptsFirstMouse:(nullable NSEvent *)event { (void)event; return YES; }
- (void)mouseEntered:(NSEvent *)event { (void)event; [NSCursor.pointingHandCursor set]; self.hoverPillLayer.opacity = 1.0f; }
- (void)mouseExited:(NSEvent *)event  { (void)event; [NSCursor.arrowCursor set]; self.hoverPillLayer.opacity = 0.0f; }
- (void)mouseUp:(NSEvent *)event {
    NSPoint local = [self convertPoint:event.locationInWindow fromView:nil];
    if (NSPointInRect(local, self.bounds) && self.onActivate) {
        self.onActivate();
    }
}

@end

#pragma mark - Root Pointer Tracking View

@interface DKWeatherRootView : NSView
@property (nonatomic, copy, nullable) void (^onPointerEntered)(void);
@property (nonatomic, copy, nullable) void (^onPointerExited)(void);
@end

@implementation DKWeatherRootView

- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    for (NSTrackingArea *ta in self.trackingAreas) {
        [self removeTrackingArea:ta];
    }
    NSTrackingArea *area = [[NSTrackingArea alloc] initWithRect:self.bounds
                                                        options:NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways | NSTrackingInVisibleRect
                                                          owner:self
                                                       userInfo:nil];
    [self addTrackingArea:area];
}

- (void)mouseEntered:(NSEvent *)event { (void)event; if (self.onPointerEntered) self.onPointerEntered(); }
- (void)mouseExited:(NSEvent *)event  { (void)event; if (self.onPointerExited) self.onPointerExited(); }

@end

#pragma mark - DKWeatherPeekController

@interface DKWeatherPeekController ()
@property (nonatomic, assign, readwrite) BOOL visible;
@property (nonatomic, weak, readwrite, nullable) DKTile *activeTile;
@property (nonatomic, assign, readwrite) BOOL pointerInsidePanel;
@property (nonatomic, strong, readwrite, nullable) DKWeatherSnapshot *displayedSnapshot;

@property (nonatomic, strong, nullable) NSPanel *panel;
@property (nonatomic, weak, nullable) DKGlassFloorView *glassView;
@property (nonatomic, weak, nullable) NSView *contentOverlay;
@property (nonatomic, assign) NSRect anchorRect;
@property (nonatomic, assign) DKOrientation orientation;
@property (nonatomic, strong, nullable) NSScreen *screen;
@property (nonatomic, strong, nullable) id globalClickMonitor;
@property (nonatomic, strong, nullable) id localKeyMonitor;
@end

@implementation DKWeatherPeekController

- (instancetype)init {
    self = [super init];
    if (self) {
        _tempUnit = DKWeatherTempUnitAuto;
    }
    return self;
}

- (void)dealloc {
    [self dismissAnimated:NO];
}

- (NSRect)panelFrame {
    return self.panel ? self.panel.frame : NSZeroRect;
}

- (BOOL)usesNativeGlassEffectView {
    return self.glassView ? self.glassView.usesNativeGlassEffectView : NO;
}

- (DKGlassStyle)glassStyle {
    return self.glassView ? self.glassView.glassStyle : DKGlassStyleLiquidSquircle;
}

- (BOOL)isDarkAppearance {
    NSAppearance *app = NSApp.effectiveAppearance;
    return [[app bestMatchFromAppearancesWithNames:@[NSAppearanceNameDarkAqua, NSAppearanceNameAqua]]
            isEqualToString:NSAppearanceNameDarkAqua];
}

#pragma mark - Monitors & Pointer Bridge

- (void)removeMonitors {
    if (self.globalClickMonitor) {
        [NSEvent removeMonitor:self.globalClickMonitor];
        self.globalClickMonitor = nil;
    }
    if (self.localKeyMonitor) {
        [NSEvent removeMonitor:self.localKeyMonitor];
        self.localKeyMonitor = nil;
    }
}

- (void)installMonitors {
    if (self.globalClickMonitor) return;
    __weak typeof(self) weakSelf = self;
    self.globalClickMonitor = [NSEvent addGlobalMonitorForEventsMatchingMask:(NSEventMaskLeftMouseDown | NSEventMaskRightMouseDown)
                                                                     handler:^(NSEvent *event) {
        (void)event;
        __strong typeof(weakSelf) s = weakSelf;
        if (!s || !s.visible) return;
        NSPoint loc = NSEvent.mouseLocation;
        if (!s.panel || !NSPointInRect(loc, s.panel.frame)) {
            [s dismissAnimated:YES];
        }
    }];
    self.localKeyMonitor = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown
                                                                 handler:^NSEvent * _Nullable(NSEvent *event) {
        __strong typeof(weakSelf) s = weakSelf;
        if (!s || !s.visible) return event;
        if (event.keyCode == 53) { // Escape
            [s dismissAnimated:YES];
            return nil;
        }
        return event;
    }];
}

- (BOOL)containsOrBridgesScreenPoint:(NSPoint)screenPt {
    if (!self.visible || !self.panel) return NO;
    NSRect pf = self.panel.frame;
    if (NSPointInRect(screenPt, NSInsetRect(pf, -8.0, -8.0))) {
        return YES;
    }
    if (NSIsEmptyRect(self.anchorRect)) return NO;

    NSRect bridge = NSZeroRect;
    if (self.orientation == DKOrientationBottom) {
        CGFloat minX = MIN(NSMinX(pf), NSMinX(self.anchorRect)) - 14.0;
        CGFloat maxX = MAX(NSMaxX(pf), NSMaxX(self.anchorRect)) + 14.0;
        CGFloat minY = MIN(NSMinY(self.anchorRect), NSMinY(pf));
        CGFloat maxY = MAX(NSMaxY(self.anchorRect), NSMinY(pf) + 10.0);
        bridge = NSMakeRect(minX, minY, MAX(0.0, maxX - minX), MAX(0.0, maxY - minY));
    } else if (self.orientation == DKOrientationLeft) {
        CGFloat minX = MIN(NSMinX(self.anchorRect), NSMinX(pf));
        CGFloat maxX = MAX(NSMaxX(self.anchorRect), NSMinX(pf) + 10.0);
        CGFloat minY = MIN(NSMinY(pf), NSMinY(self.anchorRect)) - 14.0;
        CGFloat maxY = MAX(NSMaxY(pf), NSMaxY(self.anchorRect)) + 14.0;
        bridge = NSMakeRect(minX, minY, MAX(0.0, maxX - minX), MAX(0.0, maxY - minY));
    } else {
        CGFloat minX = MIN(NSMaxX(pf) - 10.0, NSMinX(self.anchorRect));
        CGFloat maxX = MAX(NSMaxX(pf), NSMaxX(self.anchorRect));
        CGFloat minY = MIN(NSMinY(pf), NSMinY(self.anchorRect)) - 14.0;
        CGFloat maxY = MAX(NSMaxY(pf), NSMaxY(self.anchorRect)) + 14.0;
        bridge = NSMakeRect(minX, minY, MAX(0.0, maxX - minX), MAX(0.0, maxY - minY));
    }
    return NSPointInRect(screenPt, bridge);
}

- (void)openWeatherApplication {
    [self dismissAnimated:YES];
    [DKWeatherMonitor openWeatherApplication];
}

#pragma mark - Present & Build 1:1 Calendar Liquid Glass Panel

- (void)showForTile:(nullable DKTile *)tile
   anchorScreenRect:(NSRect)tileScreenRect
        orientation:(DKOrientation)orientation
             screen:(NSScreen *)screen
           snapshot:(nullable DKWeatherSnapshot *)snapshot {
    if (!screen) return;

    self.activeTile = tile;
    self.anchorRect = tileScreenRect;
    self.orientation = orientation;
    self.screen = screen;
    self.displayedSnapshot = snapshot;

    if (self.panel) {
        [self.panel orderOut:nil];
        self.panel = nil;
    }

    const CGFloat panelW = 446.0;
    const CGFloat panelH = 236.0;
    // Exact 1:1 continuous squircle bevel radius matching DKCalendarPeekController & DKAppGroupController
    const CGFloat outerRadius = 32.0;

    NSRect vf = screen.visibleFrame;
    CGFloat x = 0.0, y = 0.0;
    if (orientation == DKOrientationBottom) {
        x = round(NSMidX(tileScreenRect) - panelW * 0.5);
        y = round(NSMaxY(tileScreenRect) + 18.0);
    } else if (orientation == DKOrientationLeft) {
        x = round(NSMaxX(tileScreenRect) + 18.0);
        y = round(NSMidY(tileScreenRect) - panelH * 0.5);
    } else {
        x = round(NSMinX(tileScreenRect) - 18.0 - panelW);
        y = round(NSMidY(tileScreenRect) - panelH * 0.5);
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

    DKWeatherRootView *root = [[DKWeatherRootView alloc] initWithFrame:NSMakeRect(0.0, 0.0, panelW, panelH)];
    root.wantsLayer = YES;
    root.layer.masksToBounds = NO;
    __weak typeof(self) weakSelf = self;
    root.onPointerEntered = ^{
        __strong typeof(weakSelf) s = weakSelf;
        if (!s) return;
        s.pointerInsidePanel = YES;
        if (s.onPointerEntered) s.onPointerEntered();
    };
    root.onPointerExited = ^{
        __strong typeof(weakSelf) s = weakSelf;
        if (!s) return;
        s.pointerInsidePanel = NO;
        if (s.onPointerExited) s.onPointerExited();
    };
    p.contentView = root;

    // 1:1 Clone of DKCalendarPeekController & DKAppGroupController Liquid Glass Squircle
    DKGlassFloorView *glass = [[DKGlassFloorView alloc] initWithFrame:root.bounds];
    glass.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    glass.glassStyle = DKGlassStyleLiquidSquircle;
    glass.darkAppearance = dark;
    glass.cornerRadius = outerRadius;
    [root addSubview:glass];
    self.glassView = glass;

    NSView *overlay = [[NSView alloc] initWithFrame:root.bounds];
    overlay.wantsLayer = YES;
    overlay.layer.cornerRadius = outerRadius;
    overlay.layer.cornerCurve = kCACornerCurveContinuous;
    overlay.layer.masksToBounds = YES;
    overlay.layer.backgroundColor = NSColor.clearColor.CGColor;
    overlay.layer.borderWidth = 0.0;
    [root addSubview:overlay positioned:NSWindowAbove relativeTo:glass];
    self.contentOverlay = overlay;

    [self rebuildContentInOverlay:overlay darkAppearance:dark];

    self.panel = p;
    self.visible = YES;
    self.pointerInsidePanel = NO;

    BOOL reduceMotion = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
    if (!reduceMotion) {
        NSRect startFrame = targetFrame;
        if (orientation == DKOrientationBottom) startFrame.origin.y -= 14.0;
        else if (orientation == DKOrientationLeft) startFrame.origin.x -= 14.0;
        else startFrame.origin.x += 14.0;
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
        bloom.fromValue = @0.88;
        bloom.toValue = @1.0;
        bloom.stiffness = 360.0;
        bloom.damping = 25.0;
        bloom.duration = bloom.settlingDuration;
        [root.layer addAnimation:bloom forKey:@"dkWeatherBloom"];
    } else {
        [p orderFrontRegardless];
    }

    dispatch_async(dispatch_get_main_queue(), ^{
        [glass refreshOptics];
    });

    [self installMonitors];
    if (self.onVisibilityChanged) {
        self.onVisibilityChanged(YES);
    }
}

- (void)updateWithSnapshot:(nullable DKWeatherSnapshot *)snapshot {
    self.displayedSnapshot = snapshot;
    if (!self.visible || !self.contentOverlay) return;
    [self rebuildContentInOverlay:self.contentOverlay darkAppearance:[self isDarkAppearance]];
}

- (void)rebuildContentInOverlay:(NSView *)overlay darkAppearance:(BOOL)dark {
    for (NSView *sub in [overlay.subviews copy]) {
        [sub removeFromSuperview];
    }
    for (CALayer *subL in [overlay.layer.sublayers copy]) {
        [subL removeFromSuperlayer];
    }

    const CGFloat panelW = overlay.bounds.size.width;
    const CGFloat panelH = overlay.bounds.size.height;
    const CGFloat leftX = 18.0;
    const CGFloat leftW = 206.0;
    const CGFloat dividerX = 236.0;
    const CGFloat rightX = 248.0;
    const CGFloat rightW = panelW - rightX - 18.0;

    __weak typeof(self) weakSelf = self;
    DKWeatherSnapshot *snap = self.displayedSnapshot;

    // 1. Subtle 1px optical vertical hairline (exact Calendar divider rhythm)
    CALayer *vDivider = [CALayer layer];
    vDivider.frame = CGRectMake(dividerX, 18.0, 1.0, panelH - 36.0);
    vDivider.backgroundColor = dark
        ? [NSColor colorWithWhite:1.0 alpha:0.13].CGColor
        : [NSColor colorWithWhite:0.0 alpha:0.10].CGColor;
    [overlay.layer addSublayer:vDivider];

    // 2. Left Zone Header: Location pin + City Name + Quiet Refresh Button
    NSImageView *pinView = [[NSImageView alloc] initWithFrame:NSMakeRect(leftX, panelH - 32.5, 11.0, 11.0)];
    NSImage *pinImg = [NSImage imageWithSystemSymbolName:@"location.fill" accessibilityDescription:@"Location"];
    if (pinImg) {
        pinImg = [pinImg imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:9.0 weight:NSFontWeightSemibold]];
        pinImg.template = YES;
        pinView.image = pinImg;
        pinView.contentTintColor = snap.usingCustomCity ? DKWeatherSecondaryInk(dark) : DKWeatherRainTint(dark);
    }
    [overlay addSubview:pinView];

    NSString *cityTitle = (snap.cityName.length > 0) ? snap.cityName : NSLocalizedString(@"Loading Weather…", nil);
    NSTextField *cityFld = [NSTextField labelWithString:cityTitle];
    cityFld.font = [NSFont systemFontOfSize:13.0 weight:NSFontWeightSemibold];
    cityFld.textColor = DKWeatherPrimaryInk(dark);
    cityFld.lineBreakMode = NSLineBreakByTruncatingTail;
    cityFld.shadow = DKWeatherSoftLegibilityShadow(dark);
    cityFld.frame = NSMakeRect(leftX + 15.0, panelH - 35.0, leftW - 38.0, 18.0);
    [overlay addSubview:cityFld];

    DKWeatherQuietButton *refreshBtn = [[DKWeatherQuietButton alloc] initWithFrame:NSMakeRect(leftX + leftW - 18.0, panelH - 35.0, 18.0, 18.0)
                                                                        symbolName:@"arrow.clockwise"
                                                                         pointSize:9.5
                                                                    darkAppearance:dark];
    refreshBtn.onClick = ^{
        __strong typeof(weakSelf) s = weakSelf;
        if (s && s.onRequestRefresh) s.onRequestRefresh();
    };
    [overlay addSubview:refreshBtn];

    if (!snap) {
        BOOL needsLoc = self.locationAuthorizationRequired;
        if (needsLoc) {
            cityFld.stringValue = NSLocalizedString(@"Location Required", nil);
        }
        NSString *emptyMsg = needsLoc
            ? NSLocalizedString(@"Grant Location Services or pick a Custom City in Settings. Cove never sends your IP to third parties.", nil)
            : NSLocalizedString(@"Fetching current forecast from your location…", nil);
        NSTextField *empty = [NSTextField wrappingLabelWithString:emptyMsg];
        empty.font = [NSFont systemFontOfSize:11.0 weight:NSFontWeightRegular];
        empty.textColor = DKWeatherSecondaryInk(dark);
        empty.frame = NSMakeRect(leftX, panelH * 0.34, leftW, 64.0);
        [overlay addSubview:empty];

        if (needsLoc) {
            DKWeatherFooterButton *allowBtn = [[DKWeatherFooterButton alloc] initWithFrame:NSMakeRect(leftX - 3.0, 14.0, 140.0, 19.0)
                                                                                     title:NSLocalizedString(@"Allow Location…", nil)
                                                                            darkAppearance:dark];
            allowBtn.onClick = ^{
                [DKWeatherMonitor requestLocationAccessWithCompletion:^(BOOL granted) {
                    if (granted && weakSelf.onRequestRefresh) {
                        weakSelf.onRequestRefresh();
                    }
                }];
            };
            [overlay addSubview:allowBtn];
        }

        NSTextField *rHdr = [NSTextField labelWithString:NSLocalizedString(@"5-DAY FORECAST", nil)];
        rHdr.font = [NSFont systemFontOfSize:9.5 weight:NSFontWeightSemibold];
        rHdr.textColor = DKWeatherSecondaryInk(dark);
        rHdr.frame = NSMakeRect(rightX, panelH - 33.0, rightW, 14.0);
        [overlay addSubview:rHdr];

        DKWeatherFooterButton *footer = [[DKWeatherFooterButton alloc] initWithFrame:NSMakeRect(rightX - 3.0, 14.0, 120.0, 19.0)
                                                                               title:NSLocalizedString(@"Open Weather ↗", nil)
                                                                      darkAppearance:dark];
        footer.onClick = ^{ [weakSelf openWeatherApplication]; };
        [overlay addSubview:footer];
        return;
    }

    // 3. Left Zone Hero Block: Multicolor Sky Symbol + 34pt Light Temp + Stacked Condition / Feels / H-L
    NSImageView *heroIcon = [[NSImageView alloc] initWithFrame:NSMakeRect(leftX - 1.0, panelH - 84.0, 38.0, 38.0)];
    heroIcon.imageScaling = NSImageScaleProportionallyUpOrDown;
    heroIcon.image = DKWeatherMulticolorSymbol(snap.symbolName, 26.0);
    [overlay addSubview:heroIcon];

    NSString *tempStr = [DKWeatherMonitor formattedTemperatureFromCelsius:snap.currentTempC unit:self.tempUnit];
    NSFont *heroTempFont = [NSFont monospacedDigitSystemFontOfSize:34.0 weight:NSFontWeightLight];
    NSSize tempSz = [tempStr sizeWithAttributes:@{ NSFontAttributeName: heroTempFont }];
    CGFloat tempW = ceil(tempSz.width) + 2.0;
    CGFloat tempX = leftX + 41.0;

    NSTextField *heroTempFld = [NSTextField labelWithString:tempStr];
    heroTempFld.font = heroTempFont;
    heroTempFld.textColor = DKWeatherPrimaryInk(dark);
    heroTempFld.shadow = DKWeatherSoftLegibilityShadow(dark);
    heroTempFld.frame = NSMakeRect(tempX, panelH - 86.0, tempW, 41.0);
    [overlay addSubview:heroTempFld];

    CGFloat metaX = tempX + tempW + 8.0;
    CGFloat metaW = MAX(42.0, (leftX + leftW) - metaX);

    NSTextField *condFld = [NSTextField labelWithString:(snap.conditionName ?: @"")];
    condFld.font = [NSFont systemFontOfSize:11.0 weight:NSFontWeightSemibold];
    condFld.textColor = DKWeatherPrimaryInk(dark);
    condFld.lineBreakMode = NSLineBreakByTruncatingTail;
    condFld.shadow = DKWeatherSoftLegibilityShadow(dark);
    condFld.frame = NSMakeRect(metaX, panelH - 61.0, metaW, 14.0);
    [overlay addSubview:condFld];

    NSString *feelsStr = [NSString stringWithFormat:@"Feels %@",
                          [DKWeatherMonitor formattedTemperatureFromCelsius:snap.apparentTempC unit:self.tempUnit]];
    NSTextField *feelsFld = [NSTextField labelWithString:feelsStr];
    feelsFld.font = [NSFont monospacedDigitSystemFontOfSize:9.5 weight:NSFontWeightRegular];
    feelsFld.textColor = DKWeatherSecondaryInk(dark);
    feelsFld.lineBreakMode = NSLineBreakByTruncatingTail;
    feelsFld.frame = NSMakeRect(metaX, panelH - 74.0, metaW, 13.0);
    [overlay addSubview:feelsFld];

    NSString *hlStr = [NSString stringWithFormat:@"H:%@  L:%@",
                       [DKWeatherMonitor formattedTemperatureFromCelsius:snap.highTempC unit:self.tempUnit],
                       [DKWeatherMonitor formattedTemperatureFromCelsius:snap.lowTempC unit:self.tempUnit]];
    NSTextField *hlFld = [NSTextField labelWithString:hlStr];
    hlFld.font = [NSFont monospacedDigitSystemFontOfSize:9.5 weight:NSFontWeightMedium];
    hlFld.textColor = DKWeatherSecondaryInk(dark);
    hlFld.lineBreakMode = NSLineBreakByTruncatingTail;
    hlFld.frame = NSMakeRect(metaX, panelH - 86.5, metaW, 13.0);
    [overlay addSubview:hlFld];

    // 4. Subtle 1px horizontal divider above 5-hour strip
    CALayer *hDiv1 = [CALayer layer];
    hDiv1.frame = CGRectMake(leftX, panelH - 99.0, leftW, 1.0);
    hDiv1.backgroundColor = dark
        ? [NSColor colorWithWhite:1.0 alpha:0.11].CGColor
        : [NSColor colorWithWhite:0.0 alpha:0.08].CGColor;
    [overlay.layer addSublayer:hDiv1];

    // 5. 5-Hour Forecast Strip (compact, crisp, zero clutter)
    NSUInteger hourCount = MIN((NSUInteger)5, snap.hourlyEntries.count);
    if (hourCount > 0) {
        CGFloat colW = floor(leftW / (CGFloat)hourCount);
        CGFloat stripBottom = 50.0;
        for (NSUInteger i = 0; i < hourCount; ++i) {
            DKWeatherHourEntry *he = snap.hourlyEntries[i];
            CGFloat cx = leftX + (CGFloat)i * colW;

            NSTextField *hLbl = [NSTextField labelWithString:(he.hourLabel ?: @"")];
            hLbl.alignment = NSTextAlignmentCenter;
            hLbl.font = [NSFont monospacedDigitSystemFontOfSize:9.5 weight:(i == 0 ? NSFontWeightSemibold : NSFontWeightMedium)];
            hLbl.textColor = (i == 0) ? DKWeatherPrimaryInk(dark) : DKWeatherSecondaryInk(dark);
            hLbl.frame = NSMakeRect(cx, stripBottom + 60.0, colW, 13.0);
            [overlay addSubview:hLbl];

            NSImageView *hIcon = [[NSImageView alloc] initWithFrame:NSMakeRect(cx + floor((colW - 18.0) * 0.5), stripBottom + 36.0, 18.0, 18.0)];
            hIcon.imageScaling = NSImageScaleProportionallyUpOrDown;
            hIcon.image = DKWeatherMulticolorSymbol(he.symbolName, 13.0);
            [overlay addSubview:hIcon];

            if (he.precipitationProbability >= 20) {
                NSTextField *popLbl = [NSTextField labelWithString:[NSString stringWithFormat:@"%ld%%", (long)he.precipitationProbability]];
                popLbl.alignment = NSTextAlignmentCenter;
                popLbl.font = [NSFont monospacedDigitSystemFontOfSize:8.5 weight:NSFontWeightSemibold];
                popLbl.textColor = DKWeatherRainTint(dark);
                popLbl.frame = NSMakeRect(cx, stripBottom + 21.0, colW, 11.0);
                [overlay addSubview:popLbl];
            }

            NSTextField *tLbl = [NSTextField labelWithString:[DKWeatherMonitor formattedTemperatureFromCelsius:he.temperatureC unit:self.tempUnit]];
            tLbl.alignment = NSTextAlignmentCenter;
            tLbl.font = [NSFont monospacedDigitSystemFontOfSize:11.0 weight:NSFontWeightSemibold];
            tLbl.textColor = DKWeatherPrimaryInk(dark);
            tLbl.shadow = DKWeatherSoftLegibilityShadow(dark);
            tLbl.frame = NSMakeRect(cx, stripBottom + 4.0, colW, 14.0);
            [overlay addSubview:tLbl];
        }
    }

    // 6. Subtle 1px horizontal divider above micro-telemetry footer
    CALayer *hDiv2 = [CALayer layer];
    hDiv2.frame = CGRectMake(leftX, 42.0, leftW, 1.0);
    hDiv2.backgroundColor = dark
        ? [NSColor colorWithWhite:1.0 alpha:0.10].CGColor
        : [NSColor colorWithWhite:0.0 alpha:0.07].CGColor;
    [overlay.layer addSublayer:hDiv2];

    // 7. Quiet Micro-Telemetry Footer: UV · Humidity · Wind
    BOOL usesF = [DKWeatherMonitor usesFahrenheitForUnit:self.tempUnit locale:nil];
    NSString *windStr = usesF
        ? [NSString stringWithFormat:@"%.0f mph", snap.windSpeedKmh * 0.621371]
        : [NSString stringWithFormat:@"%.0f km/h", snap.windSpeedKmh];
    NSArray<NSDictionary *> *metrics = @[
        @{ @"sym": @"sun.max.fill", @"txt": [NSString stringWithFormat:@"UV %.0f", snap.uvIndex] },
        @{ @"sym": @"drop.fill",    @"txt": [NSString stringWithFormat:@"%ld%%", (long)snap.humidityPercent] },
        @{ @"sym": @"wind",         @"txt": windStr },
    ];
    CGFloat mColW = floor(leftW / 3.0);
    for (NSUInteger i = 0; i < metrics.count; ++i) {
        CGFloat mx = leftX + (CGFloat)i * mColW;
        NSImageView *mIcon = [[NSImageView alloc] initWithFrame:NSMakeRect(mx, 18.0, 11.0, 11.0)];
        NSImage *mi = [NSImage imageWithSystemSymbolName:metrics[i][@"sym"] accessibilityDescription:@""];
        if (mi) {
            mi = [mi imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:8.5 weight:NSFontWeightMedium]];
            mi.template = YES;
            mIcon.image = mi;
            mIcon.contentTintColor = DKWeatherSecondaryInk(dark);
        }
        [overlay addSubview:mIcon];

        NSTextField *mTxt = [NSTextField labelWithString:metrics[i][@"txt"]];
        mTxt.font = [NSFont monospacedDigitSystemFontOfSize:9.5 weight:NSFontWeightMedium];
        mTxt.textColor = DKWeatherSecondaryInk(dark);
        mTxt.frame = NSMakeRect(mx + 14.0, 17.0, mColW - 14.0, 13.0);
        [overlay addSubview:mTxt];
    }

    // 8. Right Zone Header: 5-DAY FORECAST + quiet unit tag
    NSTextField *rHdr = [NSTextField labelWithString:NSLocalizedString(@"5-DAY FORECAST", nil)];
    rHdr.font = [NSFont systemFontOfSize:9.5 weight:NSFontWeightSemibold];
    rHdr.textColor = DKWeatherSecondaryInk(dark);
    rHdr.frame = NSMakeRect(rightX + 3.0, panelH - 33.0, rightW - 26.0, 14.0);
    [overlay addSubview:rHdr];

    NSTextField *unitLbl = [NSTextField labelWithString:[DKWeatherMonitor unitSymbolForUnit:self.tempUnit]];
    unitLbl.alignment = NSTextAlignmentRight;
    unitLbl.font = [NSFont monospacedDigitSystemFontOfSize:9.5 weight:NSFontWeightMedium];
    unitLbl.textColor = DKWeatherMutedInk(dark);
    unitLbl.frame = NSMakeRect(rightX + rightW - 24.0, panelH - 33.0, 22.0, 14.0);
    [overlay addSubview:unitLbl];

    // 9. Right Zone 5-Day Forecast Rows with Proportional Apple Weather Thermal Bars
    NSUInteger dayCount = MIN((NSUInteger)5, snap.dailyEntries.count);
    double weekMin = snap.lowTempC;
    double weekMax = snap.highTempC;
    for (NSUInteger i = 0; i < dayCount; ++i) {
        DKWeatherDayEntry *d = snap.dailyEntries[i];
        if (d.lowTempC < weekMin) weekMin = d.lowTempC;
        if (d.highTempC > weekMax) weekMax = d.highTempC;
    }
    if (snap.currentTempC < weekMin) weekMin = snap.currentTempC;
    if (snap.currentTempC > weekMax) weekMax = snap.currentTempC;

    const CGFloat rowH = 29.0;
    const CGFloat rowGap = 2.0;
    const CGFloat topRowY = panelH - 42.0;
    for (NSUInteger i = 0; i < dayCount; ++i) {
        DKWeatherDayEntry *d = snap.dailyEntries[i];
        CGFloat ry = topRowY - (CGFloat)(i + 1) * rowH - (CGFloat)i * rowGap;
        DKWeatherDailyRowView *rowV = [[DKWeatherDailyRowView alloc] initWithFrame:NSMakeRect(rightX - 2.0, ry, rightW + 4.0, rowH)
                                                                             entry:d
                                                                           weekMin:weekMin
                                                                           weekMax:weekMax
                                                                      currentTempC:snap.currentTempC
                                                                          tempUnit:self.tempUnit
                                                                    darkAppearance:dark];
        rowV.onActivate = ^{
            [weakSelf openWeatherApplication];
        };
        [overlay addSubview:rowV];
    }

    // 10. Right Zone Quiet Footer (Open Weather + subtle updated time)
    DKWeatherFooterButton *footer = [[DKWeatherFooterButton alloc] initWithFrame:NSMakeRect(rightX - 3.0, 14.0, 114.0, 19.0)
                                                                           title:NSLocalizedString(@"Open Weather ↗", nil)
                                                                  darkAppearance:dark];
    footer.onClick = ^{ [weakSelf openWeatherApplication]; };
    [overlay addSubview:footer];

    if (snap.fetchedAt) {
        NSDateFormatter *tf = [[NSDateFormatter alloc] init];
        tf.locale = NSLocale.currentLocale;
        tf.dateStyle = NSDateFormatterNoStyle;
        tf.timeStyle = NSDateFormatterShortStyle;
        NSString *tStr = snap.sampleData ? @"Preview" : ([tf stringFromDate:snap.fetchedAt] ?: @"");
        NSTextField *upFld = [NSTextField labelWithString:tStr];
        upFld.alignment = NSTextAlignmentRight;
        upFld.font = [NSFont monospacedDigitSystemFontOfSize:9.0 weight:NSFontWeightRegular];
        upFld.textColor = DKWeatherMutedInk(dark);
        upFld.frame = NSMakeRect(rightX + rightW - 58.0, 17.0, 56.0, 13.0);
        [overlay addSubview:upFld];
    }
}

#pragma mark - Dismiss

- (void)dismiss {
    [self dismissAnimated:NO];
}

- (void)dismissAnimated:(BOOL)animated {
    BOOL wasVisible = self.visible;
    NSPanel *p = self.panel;
    DKOrientation orient = self.orientation;

    [self removeMonitors];
    self.visible = NO;
    self.pointerInsidePanel = NO;
    self.activeTile = nil;
    self.panel = nil;
    self.glassView = nil;
    self.contentOverlay = nil;

    if (p) {
        p.ignoresMouseEvents = YES;
        BOOL reduceMotion = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
        if (animated && !reduceMotion && wasVisible) {
            [NSAnimationContext runAnimationGroup:^(NSAnimationContext *ctx) {
                ctx.duration = 0.15;
                ctx.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseIn];
                p.animator.alphaValue = 0.0;
                NSRect f = p.frame;
                if (orient == DKOrientationBottom) f.origin.y -= 8.0;
                else if (orient == DKOrientationLeft) f.origin.x -= 8.0;
                else f.origin.x += 8.0;
                [p.animator setFrame:f display:YES];
            } completionHandler:^{
                [p orderOut:nil];
            }];
        } else {
            [p orderOut:nil];
        }
    }

    if (wasVisible && self.onVisibilityChanged) {
        self.onVisibilityChanged(NO);
    }
}

@end
