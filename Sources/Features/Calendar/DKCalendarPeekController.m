#import "DKCalendarPeekController.h"
#import <EventKit/EventKit.h>
#import <QuartzCore/QuartzCore.h>
#import <math.h>

@implementation DKCalendarEventSummary
@end

@implementation DKCalendarMonthCell
@end

static NSString *DKCalendarDayKey(NSInteger year, NSInteger month, NSInteger day) {
    return [NSString stringWithFormat:@"%04ld-%02ld-%02ld", (long)year, (long)month, (long)day];
}

static NSString *DKCalendarDayKeyForDate(NSDate *date, NSCalendar *cal) {
    NSDateComponents *dc = [cal components:(NSCalendarUnitYear | NSCalendarUnitMonth | NSCalendarUnitDay) fromDate:date];
    return DKCalendarDayKey(dc.year, dc.month, dc.day);
}

static NSColor *DKCalendarRedColor(BOOL dark) {
    return dark
        ? [NSColor colorWithSRGBRed:1.00 green:0.27 blue:0.23 alpha:1.0]
        : [NSColor colorWithSRGBRed:0.95 green:0.22 blue:0.18 alpha:1.0];
}

static NSColor *DKCalendarPrimaryInk(BOOL dark) {
    return dark
        ? [NSColor colorWithWhite:1.0 alpha:0.95]
        : [NSColor colorWithWhite:0.08 alpha:0.90];
}

static NSColor *DKCalendarSecondaryInk(BOOL dark) {
    return dark
        ? [NSColor colorWithWhite:1.0 alpha:0.54]
        : [NSColor colorWithWhite:0.10 alpha:0.50];
}

static NSColor *DKCalendarMutedInk(BOOL dark) {
    return dark
        ? [NSColor colorWithWhite:1.0 alpha:0.28]
        : [NSColor colorWithWhite:0.10 alpha:0.26];
}

static NSShadow *DKCalendarSoftLegibilityShadow(BOOL dark) {
    NSShadow *sh = [[NSShadow alloc] init];
    sh.shadowColor = dark ? [NSColor colorWithWhite:0.0 alpha:0.28] : [NSColor colorWithWhite:1.0 alpha:0.24];
    sh.shadowOffset = NSMakeSize(0.0, -0.5);
    sh.shadowBlurRadius = 1.6;
    return sh;
}

#pragma mark - Minimal Hoverable Glyph Button (Zero Boxed Clutter)

@interface DKCalendarQuietButton : NSView
@property (nonatomic, copy) NSString *symbolName;
@property (nonatomic, copy) NSString *fallbackGlyph;
@property (nonatomic, assign) CGFloat pointSize;
@property (nonatomic, assign) BOOL darkAppearance;
@property (nonatomic, assign) BOOL accented;
@property (nonatomic, assign) BOOL hovered;
@property (nonatomic, assign) BOOL pressed;
@property (nonatomic, strong) CALayer *hoverDiscLayer;
@property (nonatomic, strong) NSImageView *iconView;
@property (nonatomic, copy, nullable) void (^onClick)(void);
@end

@implementation DKCalendarQuietButton

- (instancetype)initWithFrame:(NSRect)frame
                   symbolName:(NSString *)symbolName
                fallbackGlyph:(NSString *)fallbackGlyph
                    pointSize:(CGFloat)pointSize
               darkAppearance:(BOOL)dark {
    self = [super initWithFrame:frame];
    if (self) {
        _symbolName = [symbolName copy];
        _fallbackGlyph = [fallbackGlyph copy];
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

- (void)setAccented:(BOOL)accented {
    _accented = accented;
    [self refreshAppearance];
}

- (void)refreshAppearance {
    NSImageSymbolConfiguration *cfg = [NSImageSymbolConfiguration configurationWithPointSize:self.pointSize weight:NSFontWeightSemibold];
    NSImage *img = [NSImage imageWithSystemSymbolName:self.symbolName accessibilityDescription:self.fallbackGlyph];
    if (img) {
        img = [img imageWithSymbolConfiguration:cfg];
        img.template = YES;
        self.iconView.image = img;
    }
    if (self.accented) {
        self.iconView.contentTintColor = DKCalendarRedColor(self.darkAppearance);
    } else if (self.hovered) {
        self.iconView.contentTintColor = DKCalendarPrimaryInk(self.darkAppearance);
    } else {
        self.iconView.contentTintColor = DKCalendarSecondaryInk(self.darkAppearance);
    }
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

#pragma mark - Day Cell View

@interface DKCalendarDayCellView : NSView
@property (nonatomic, strong) DKCalendarMonthCell *cellModel;
@property (nonatomic, strong, nullable) NSColor *eventDotColor;
@property (nonatomic, assign) BOOL darkAppearance;
@property (nonatomic, assign) BOOL hovered;
@property (nonatomic, strong) CALayer *discLayer;
@property (nonatomic, strong) CALayer *dotLayer;
@property (nonatomic, strong) NSTextField *dayLabel;
@property (nonatomic, copy, nullable) void (^onSelect)(NSDate *date);
@property (nonatomic, copy, nullable) void (^onDoubleClick)(NSDate *date);
@end

@implementation DKCalendarDayCellView

- (instancetype)initWithFrame:(NSRect)frame darkAppearance:(BOOL)dark {
    self = [super initWithFrame:frame];
    if (self) {
        _darkAppearance = dark;
        self.wantsLayer = YES;
        self.layer.masksToBounds = NO;

        CGFloat w = frame.size.width;
        CGFloat discSz = 20.0;
        _discLayer = [CALayer layer];
        _discLayer.frame = CGRectMake(round((w - discSz) * 0.5), 4.0, discSz, discSz);
        _discLayer.cornerRadius = discSz * 0.5;
        _discLayer.actions = @{ @"backgroundColor": NSNull.null, @"opacity": NSNull.null };
        [self.layer addSublayer:_discLayer];

        _dotLayer = [CALayer layer];
        _dotLayer.frame = CGRectMake(round((w - 3.0) * 0.5), 0.5, 3.0, 3.0);
        _dotLayer.cornerRadius = 1.5;
        _dotLayer.hidden = YES;
        _dotLayer.actions = @{ @"backgroundColor": NSNull.null, @"hidden": NSNull.null };
        [self.layer addSublayer:_dotLayer];

        _dayLabel = [NSTextField labelWithString:@""];
        _dayLabel.alignment = NSTextAlignmentCenter;
        _dayLabel.font = [NSFont monospacedDigitSystemFontOfSize:11.0 weight:NSFontWeightMedium];
        _dayLabel.frame = NSMakeRect(0.0, 6.5, w, 15.0);
        _dayLabel.shadow = DKCalendarSoftLegibilityShadow(dark);
        [self addSubview:_dayLabel];

        NSTrackingArea *ta = [[NSTrackingArea alloc] initWithRect:self.bounds
                                                          options:NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways | NSTrackingInVisibleRect
                                                            owner:self
                                                         userInfo:nil];
        [self addTrackingArea:ta];
    }
    return self;
}

- (BOOL)acceptsFirstMouse:(nullable NSEvent *)event { (void)event; return YES; }

- (void)configureWithCell:(DKCalendarMonthCell *)cell
            eventDotColor:(nullable NSColor *)dotColor
           darkAppearance:(BOOL)dark {
    self.cellModel = cell;
    self.eventDotColor = dotColor;
    self.darkAppearance = dark;
    self.dayLabel.stringValue = [NSString stringWithFormat:@"%ld", (long)cell.day];
    [self refreshVisuals];
}

- (void)refreshVisuals {
    DKCalendarMonthCell *c = self.cellModel;
    if (!c) return;
    BOOL dark = self.darkAppearance;

    if (c.isToday) {
        self.discLayer.backgroundColor = DKCalendarRedColor(dark).CGColor;
        self.discLayer.opacity = 1.0f;
        self.dayLabel.font = [NSFont monospacedDigitSystemFontOfSize:11.0 weight:NSFontWeightBold];
        self.dayLabel.textColor = NSColor.whiteColor;
    } else if (c.isSelected) {
        self.discLayer.backgroundColor = dark
            ? [NSColor colorWithWhite:1.0 alpha:0.22].CGColor
            : [NSColor colorWithWhite:0.0 alpha:0.13].CGColor;
        self.discLayer.opacity = 1.0f;
        self.dayLabel.font = [NSFont monospacedDigitSystemFontOfSize:11.0 weight:NSFontWeightSemibold];
        self.dayLabel.textColor = DKCalendarPrimaryInk(dark);
    } else if (self.hovered) {
        self.discLayer.backgroundColor = dark
            ? [NSColor colorWithWhite:1.0 alpha:0.11].CGColor
            : [NSColor colorWithWhite:0.0 alpha:0.07].CGColor;
        self.discLayer.opacity = 1.0f;
        self.dayLabel.font = [NSFont monospacedDigitSystemFontOfSize:11.0 weight:NSFontWeightMedium];
        self.dayLabel.textColor = c.inDisplayedMonth ? DKCalendarPrimaryInk(dark) : DKCalendarSecondaryInk(dark);
    } else {
        self.discLayer.opacity = 0.0f;
        self.dayLabel.font = [NSFont monospacedDigitSystemFontOfSize:11.0 weight:NSFontWeightMedium];
        self.dayLabel.textColor = c.inDisplayedMonth ? DKCalendarPrimaryInk(dark) : DKCalendarMutedInk(dark);
    }

    if (self.eventDotColor) {
        self.dotLayer.hidden = NO;
        self.dotLayer.backgroundColor = (c.inDisplayedMonth ? self.eventDotColor : [self.eventDotColor colorWithAlphaComponent:0.45]).CGColor;
    } else {
        self.dotLayer.hidden = YES;
    }
}

- (void)mouseEntered:(NSEvent *)event { (void)event; self.hovered = YES; [NSCursor.pointingHandCursor set]; [self refreshVisuals]; }
- (void)mouseExited:(NSEvent *)event  { (void)event; self.hovered = NO; [NSCursor.arrowCursor set]; [self refreshVisuals]; }
- (void)mouseDown:(NSEvent *)event {
    if (!self.cellModel.date) return;
    if (event.clickCount >= 2 && self.onDoubleClick) {
        self.onDoubleClick(self.cellModel.date);
    } else if (self.onSelect) {
        self.onSelect(self.cellModel.date);
    }
}

@end

#pragma mark - Agenda Row View

@interface DKCalendarAgendaRowView : NSView
@property (nonatomic, strong) DKCalendarEventSummary *eventItem;
@property (nonatomic, assign) BOOL darkAppearance;
@property (nonatomic, assign) BOOL hovered;
@property (nonatomic, strong) CALayer *hoverPillLayer;
@property (nonatomic, copy, nullable) void (^onActivate)(DKCalendarEventSummary *item);
@end

@implementation DKCalendarAgendaRowView

- (instancetype)initWithFrame:(NSRect)frame
                    eventItem:(DKCalendarEventSummary *)item
                    timeLabel:(NSString *)timeLabel
               darkAppearance:(BOOL)dark {
    self = [super initWithFrame:frame];
    if (self) {
        _eventItem = item;
        _darkAppearance = dark;
        self.wantsLayer = YES;

        _hoverPillLayer = [CALayer layer];
        _hoverPillLayer.frame = self.bounds;
        _hoverPillLayer.cornerRadius = 7.0;
        _hoverPillLayer.cornerCurve = kCACornerCurveContinuous;
        _hoverPillLayer.backgroundColor = dark
            ? [NSColor colorWithWhite:1.0 alpha:0.10].CGColor
            : [NSColor colorWithWhite:0.0 alpha:0.07].CGColor;
        _hoverPillLayer.opacity = 0.0f;
        [self.layer addSublayer:_hoverPillLayer];

        NSColor *barColor = item.calendarColor ?: [NSColor colorWithSRGBRed:0.04 green:0.52 blue:1.00 alpha:1.0];
        CALayer *bar = [CALayer layer];
        bar.frame = CGRectMake(3.0, 5.0, 2.5, MAX(12.0, frame.size.height - 10.0));
        bar.cornerRadius = 1.25;
        bar.backgroundColor = barColor.CGColor;
        [self.layer addSublayer:bar];

        NSTextField *titleFld = [NSTextField labelWithString:(item.title.length > 0 ? item.title : NSLocalizedString(@"Untitled Event", nil))];
        titleFld.font = [NSFont systemFontOfSize:11.0 weight:NSFontWeightMedium];
        titleFld.textColor = DKCalendarPrimaryInk(dark);
        titleFld.lineBreakMode = NSLineBreakByTruncatingTail;
        titleFld.maximumNumberOfLines = 1;
        titleFld.shadow = DKCalendarSoftLegibilityShadow(dark);
        titleFld.frame = NSMakeRect(10.0, 14.0, frame.size.width - 13.0, 14.0);
        [self addSubview:titleFld];

        NSTextField *timeFld = [NSTextField labelWithString:(timeLabel ?: @"")];
        timeFld.font = [NSFont monospacedDigitSystemFontOfSize:9.5 weight:NSFontWeightRegular];
        timeFld.textColor = DKCalendarSecondaryInk(dark);
        timeFld.lineBreakMode = NSLineBreakByTruncatingTail;
        timeFld.maximumNumberOfLines = 1;
        timeFld.frame = NSMakeRect(10.0, 2.0, frame.size.width - 13.0, 12.0);
        [self addSubview:timeFld];

        NSTrackingArea *ta = [[NSTrackingArea alloc] initWithRect:self.bounds
                                                          options:NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways | NSTrackingInVisibleRect
                                                            owner:self
                                                         userInfo:nil];
        [self addTrackingArea:ta];
    }
    return self;
}

- (BOOL)acceptsFirstMouse:(nullable NSEvent *)event { (void)event; return YES; }
- (void)mouseEntered:(NSEvent *)event { (void)event; self.hovered = YES; [NSCursor.pointingHandCursor set]; self.hoverPillLayer.opacity = 1.0f; }
- (void)mouseExited:(NSEvent *)event  { (void)event; self.hovered = NO; [NSCursor.arrowCursor set]; self.hoverPillLayer.opacity = 0.0f; }
- (void)mouseUp:(NSEvent *)event {
    NSPoint local = [self convertPoint:event.locationInWindow fromView:nil];
    if (NSPointInRect(local, self.bounds) && self.onActivate) {
        self.onActivate(self.eventItem);
    }
}

@end

#pragma mark - Understated Frosted Action Pill (Permission / Footer Link)

@interface DKCalendarPillButton : NSView
@property (nonatomic, assign) BOOL darkAppearance;
@property (nonatomic, assign) BOOL hovered;
@property (nonatomic, assign) BOOL pressed;
@property (nonatomic, assign) BOOL subtleTextOnly;
@property (nonatomic, strong) CALayer *bgLayer;
@property (nonatomic, strong) NSTextField *labelField;
@property (nonatomic, copy, nullable) void (^onClick)(void);
@end

@implementation DKCalendarPillButton

- (instancetype)initWithFrame:(NSRect)frame
                        title:(NSString *)title
               subtleTextOnly:(BOOL)subtleTextOnly
               darkAppearance:(BOOL)dark {
    self = [super initWithFrame:frame];
    if (self) {
        _darkAppearance = dark;
        _subtleTextOnly = subtleTextOnly;
        self.wantsLayer = YES;

        _bgLayer = [CALayer layer];
        _bgLayer.frame = self.bounds;
        _bgLayer.cornerRadius = subtleTextOnly ? 6.0 : (frame.size.height * 0.5);
        _bgLayer.cornerCurve = kCACornerCurveContinuous;
        [self.layer addSublayer:_bgLayer];

        _labelField = [NSTextField labelWithString:title];
        _labelField.font = [NSFont systemFontOfSize:(subtleTextOnly ? 9.5 : 10.5)
                                             weight:(subtleTextOnly ? NSFontWeightMedium : NSFontWeightSemibold)];
        _labelField.alignment = subtleTextOnly ? NSTextAlignmentLeft : NSTextAlignmentCenter;
        _labelField.lineBreakMode = NSLineBreakByTruncatingTail;
        CGFloat textH = subtleTextOnly ? 13.0 : 14.0;
        _labelField.frame = NSMakeRect(subtleTextOnly ? 3.0 : 6.0,
                                       floor((frame.size.height - textH) * 0.5),
                                       frame.size.width - (subtleTextOnly ? 6.0 : 12.0),
                                       textH);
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
    if (self.subtleTextOnly) {
        self.bgLayer.backgroundColor = dark
            ? [NSColor colorWithWhite:1.0 alpha:(self.hovered ? 0.09 : 0.0)].CGColor
            : [NSColor colorWithWhite:0.0 alpha:(self.hovered ? 0.06 : 0.0)].CGColor;
        self.labelField.textColor = self.hovered ? DKCalendarPrimaryInk(dark) : DKCalendarSecondaryInk(dark);
    } else {
        CGFloat alpha = self.pressed ? 0.24 : (self.hovered ? 0.20 : 0.14);
        self.bgLayer.backgroundColor = dark
            ? [NSColor colorWithWhite:1.0 alpha:alpha].CGColor
            : [NSColor colorWithWhite:0.0 alpha:(alpha * 0.72)].CGColor;
        self.labelField.textColor = DKCalendarPrimaryInk(dark);
    }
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

#pragma mark - Root Tracking & Horizontal Month-Swipe View

@interface DKCalendarRootView : NSView
@property (nonatomic, assign) CGFloat accumScrollX;
@property (nonatomic, assign) BOOL scrollDidStep;
@property (nonatomic, assign) NSTimeInterval lastDiscreteStepTime;
@property (nonatomic, copy, nullable) void (^onPointerEntered)(void);
@property (nonatomic, copy, nullable) void (^onPointerExited)(void);
@property (nonatomic, copy, nullable) void (^onStepMonth)(NSInteger delta);
@end

@implementation DKCalendarRootView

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

- (void)mouseEntered:(NSEvent *)event {
    (void)event;
    if (self.onPointerEntered) self.onPointerEntered();
}

- (void)mouseExited:(NSEvent *)event {
    (void)event;
    if (self.onPointerExited) self.onPointerExited();
}

- (void)scrollWheel:(NSEvent *)event {
    if (!self.onStepMonth) return;
    if (!event.hasPreciseScrollingDeltas) {
        CGFloat dx = (fabs(event.scrollingDeltaX) >= fabs(event.scrollingDeltaY))
            ? event.scrollingDeltaX
            : -event.scrollingDeltaY;
        if (fabs(dx) < 0.25) return;
        if ((event.timestamp - self.lastDiscreteStepTime) < 0.24) return;
        self.lastDiscreteStepTime = event.timestamp;
        self.onStepMonth((dx < 0.0) ? 1 : -1);
        return;
    }
    if (event.momentumPhase != NSEventPhaseNone) return;
    if (event.phase == NSEventPhaseBegan || event.phase == NSEventPhaseMayBegin) {
        self.accumScrollX = 0.0;
        self.scrollDidStep = NO;
    }
    if (fabs(event.scrollingDeltaX) > fabs(event.scrollingDeltaY) && fabs(event.scrollingDeltaX) > 0.8) {
        self.accumScrollX += event.scrollingDeltaX;
        if (!self.scrollDidStep && fabs(self.accumScrollX) >= 32.0) {
            self.scrollDidStep = YES;
            self.onStepMonth((self.accumScrollX < 0.0) ? 1 : -1);
        }
    }
    if (event.phase == NSEventPhaseEnded || event.phase == NSEventPhaseCancelled) {
        self.accumScrollX = 0.0;
        self.scrollDidStep = NO;
    }
}

@end

#pragma mark - DKCalendarPeekController

@interface DKCalendarPeekController ()
@property (nonatomic, assign, readwrite) BOOL visible;
@property (nonatomic, weak, readwrite, nullable) DKTile *activeTile;
@property (nonatomic, assign, readwrite) BOOL pointerInsidePanel;
@property (nonatomic, assign, readwrite) NSInteger displayedYear;
@property (nonatomic, assign, readwrite) NSInteger displayedMonth;
@property (nonatomic, strong, readwrite, nullable) NSDate *selectedDate;

@property (nonatomic, strong, nullable) NSPanel *panel;
@property (nonatomic, weak, nullable) DKGlassFloorView *glassView;
@property (nonatomic, weak, nullable) NSView *contentOverlay;
@property (nonatomic, weak, nullable) NSTextField *monthTitleField;
@property (nonatomic, weak, nullable) NSTextField *yearTitleField;
@property (nonatomic, weak, nullable) DKCalendarQuietButton *todayDotButton;
@property (nonatomic, strong) NSMutableArray<DKCalendarDayCellView *> *dayCellViews;
@property (nonatomic, weak, nullable) NSTextField *agendaHeaderField;
@property (nonatomic, weak, nullable) NSTextField *agendaSublineField;
@property (nonatomic, weak, nullable) NSView *agendaListHost;
@property (nonatomic, weak, nullable) DKCalendarPillButton *footerButton;

@property (nonatomic, assign) NSRect anchorRect;
@property (nonatomic, assign) DKOrientation orientation;
@property (nonatomic, strong, nullable) NSScreen *screen;
@property (nonatomic, strong) NSDate *referenceToday;
@property (nonatomic, assign) BOOL usingMockEvents;
@property (nonatomic, strong) NSDictionary<NSString *, NSArray<DKCalendarEventSummary *> *> *eventsByDayKey;
@property (nonatomic, strong, nullable) EKEventStore *eventStore;
@property (nonatomic, strong) dispatch_queue_t fetchQueue;
@property (nonatomic, assign) uint64_t fetchGeneration;
@property (nonatomic, assign) uint64_t todayFetchGeneration;
@property (nonatomic, assign) BOOL inlineMonitoringActive;
@property (nonatomic, copy, readwrite) NSArray<DKCalendarEventSummary *> *todayEvents;
@property (nonatomic, copy, nullable) NSArray<DKCalendarEventSummary *> *injectedTestEvents;
@property (nonatomic, strong, nullable) NSTimer *inlineRefreshTimer;
@property (nonatomic, strong, nullable) id globalClickMonitor;
@property (nonatomic, strong, nullable) id localKeyMonitor;
@end

@implementation DKCalendarPeekController

- (instancetype)init {
    self = [super init];
    if (self) {
        _dayCellViews = [NSMutableArray arrayWithCapacity:42];
        _eventsByDayKey = @{};
        _todayEvents = @[];
        _referenceToday = NSDate.date;
        _showCountdown = YES;
        NSString *lang = [NSLocale.currentLocale objectForKey:NSLocaleLanguageCode];
        _showLunarDate = [lang.lowercaseString isEqualToString:@"vi"];
        _fetchQueue = dispatch_queue_create("com.william.cove.calendar-peek", DISPATCH_QUEUE_SERIAL);
    }
    return self;
}

- (void)dealloc {
    [self stopInlineMonitoring];
    [NSNotificationCenter.defaultCenter removeObserver:self];
    [self dismissAnimated:NO];
}

- (BOOL)hasInjectedTestEvents {
    return self.injectedTestEvents != nil;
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

#pragma mark - Pure Calendar Helpers (Unit-Testable)

+ (NSArray<DKCalendarMonthCell *> *)monthGridForYear:(NSInteger)year
                                               month:(NSInteger)month
                                        firstWeekday:(NSUInteger)firstWeekday
                                               today:(NSDate *)today
                                        selectedDate:(NSDate *)selectedDate {
    NSCalendar *cal = [[NSCalendar alloc] initWithCalendarIdentifier:NSCalendarIdentifierGregorian];
    cal.timeZone = NSTimeZone.localTimeZone;
    NSUInteger safeFirst = (firstWeekday >= 1 && firstWeekday <= 7) ? firstWeekday : 1;
    cal.firstWeekday = safeFirst;

    NSDateComponents *firstComp = [[NSDateComponents alloc] init];
    firstComp.year = year;
    firstComp.month = month;
    firstComp.day = 1;
    firstComp.hour = 12;
    NSDate *firstOfMonth = [cal dateFromComponents:firstComp] ?: today;

    NSInteger firstWday = [cal component:NSCalendarUnitWeekday fromDate:firstOfMonth];
    NSInteger leadingDays = ((firstWday - (NSInteger)safeFirst) + 7) % 7;

    NSDate *gridStart = [cal dateByAddingUnit:NSCalendarUnitDay value:-leadingDays toDate:firstOfMonth options:0] ?: firstOfMonth;
    NSString *todayKey = DKCalendarDayKeyForDate(today, cal);
    NSString *selKey = DKCalendarDayKeyForDate(selectedDate ?: today, cal);

    NSMutableArray<DKCalendarMonthCell *> *cells = [NSMutableArray arrayWithCapacity:42];
    for (NSInteger i = 0; i < 42; ++i) {
        NSDate *d = [cal dateByAddingUnit:NSCalendarUnitDay value:i toDate:gridStart options:0] ?: gridStart;
        NSDateComponents *dc = [cal components:(NSCalendarUnitYear | NSCalendarUnitMonth | NSCalendarUnitDay) fromDate:d];
        NSString *k = DKCalendarDayKey(dc.year, dc.month, dc.day);

        DKCalendarMonthCell *cell = [[DKCalendarMonthCell alloc] init];
        cell.date = d;
        cell.day = dc.day;
        cell.month = dc.month;
        cell.year = dc.year;
        cell.inDisplayedMonth = (dc.year == year && dc.month == month);
        cell.isToday = [k isEqualToString:todayKey];
        cell.isSelected = [k isEqualToString:selKey];
        [cells addObject:cell];
    }
    return cells;
}

+ (nullable NSString *)lunarDateStringForDate:(NSDate *)date locale:(NSLocale *)locale {
    return [self lunarDateStringForDate:date locale:locale forceDisplay:NO];
}

+ (nullable NSString *)lunarDateStringForDate:(NSDate *)date
                                       locale:(NSLocale *)locale
                                 forceDisplay:(BOOL)forceDisplay {
    if (!date || !locale) return nil;
    NSString *lang = [locale objectForKey:NSLocaleLanguageCode];
    BOOL isVi = [lang.lowercaseString isEqualToString:@"vi"];
    if (!forceDisplay && !isVi) {
        return nil;
    }
    NSCalendar *lunar = [[NSCalendar alloc] initWithCalendarIdentifier:NSCalendarIdentifierChinese];
    if (!lunar) return nil;
    lunar.timeZone = NSTimeZone.localTimeZone;
    NSDateComponents *dc = [lunar components:(NSCalendarUnitMonth | NSCalendarUnitDay) fromDate:date];
    if (dc.day == NSDateComponentUndefined || dc.month == NSDateComponentUndefined) return nil;
    if (isVi) {
        if (dc.isLeapMonth) {
            return [NSString stringWithFormat:@"Âm lịch %ld/%ld nhuận", (long)dc.day, (long)dc.month];
        }
        return [NSString stringWithFormat:@"Âm lịch %ld/%ld", (long)dc.day, (long)dc.month];
    }
    if (dc.isLeapMonth) {
        return [NSString stringWithFormat:@"Lunar %ld/%ld (Leap)", (long)dc.day, (long)dc.month];
    }
    return [NSString stringWithFormat:@"Lunar %ld/%ld", (long)dc.day, (long)dc.month];
}

+ (nullable NSString *)countdownStringFromDate:(NSDate *)now
                                  toEventStart:(NSDate *)start
                                      eventEnd:(NSDate *)end {
    if (!now || !start || !end) return nil;
    NSTimeInterval toEnd = [end timeIntervalSinceDate:now];
    if (toEnd <= 0.0) return nil;
    NSTimeInterval toStart = [start timeIntervalSinceDate:now];
    if (toStart <= 0.0) {
        return NSLocalizedString(@"Now", nil);
    }
    if (toStart > 24.0 * 3600.0) return nil;
    NSInteger mins = (NSInteger)ceil(toStart / 60.0);
    if (mins < 60) {
        return [NSString stringWithFormat:@"in %ldm", (long)MAX(1, mins)];
    }
    NSInteger hrs = mins / 60;
    NSInteger rem = mins % 60;
    if (rem == 0) {
        return [NSString stringWithFormat:@"in %ldh", (long)hrs];
    }
    return [NSString stringWithFormat:@"in %ldh %ldm", (long)hrs, (long)rem];
}

+ (nullable NSURL *)extractMeetingURLFromEventURL:(nullable NSURL *)url
                                         location:(nullable NSString *)location
                                            notes:(nullable NSString *)notes {
    if (url && ([url.scheme.lowercaseString isEqualToString:@"https"] || [url.scheme.lowercaseString isEqualToString:@"http"])) {
        return url;
    }
    NSArray<NSString *> *sources = @[
        location ?: @"",
        notes ?: @"",
    ];
    NSDataDetector *det = [NSDataDetector dataDetectorWithTypes:NSTextCheckingTypeLink error:nil];
    if (!det) return nil;
    for (NSString *text in sources) {
        if (text.length == 0) continue;
        NSArray<NSTextCheckingResult *> *matches = [det matchesInString:text options:0 range:NSMakeRange(0, MIN((NSUInteger)4096, text.length))];
        for (NSTextCheckingResult *m in matches) {
            NSURL *u = m.URL;
            NSString *scheme = u.scheme.lowercaseString;
            if (![scheme isEqualToString:@"https"] && ![scheme isEqualToString:@"http"]) continue;
            NSString *host = u.host.lowercaseString ?: @"";
            if ([host containsString:@"zoom.us"] ||
                [host containsString:@"meet.google.com"] ||
                [host containsString:@"teams.microsoft.com"] ||
                [host containsString:@"webex.com"] ||
                [host containsString:@"facetime.apple.com"]) {
                return u;
            }
        }
    }
    return nil;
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
        if (event.keyCode == 123) { // Left arrow -> previous month
            [s stepMonthBy:-1];
            return nil;
        }
        if (event.keyCode == 124) { // Right arrow -> next month
            [s stepMonthBy:1];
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

#pragma mark - EventKit Access & Fetching

+ (BOOL)hasCalendarAccess {
    EKAuthorizationStatus st = [EKEventStore authorizationStatusForEntityType:EKEntityTypeEvent];
    if (@available(macOS 14.0, *)) {
        return (st == EKAuthorizationStatusFullAccess);
    }
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    return (st == EKAuthorizationStatusAuthorized);
#pragma clang diagnostic pop
}

+ (BOOL)isCalendarAccessDenied {
    EKAuthorizationStatus st = [EKEventStore authorizationStatusForEntityType:EKEntityTypeEvent];
    return (st == EKAuthorizationStatusDenied || st == EKAuthorizationStatusRestricted);
}

+ (void)requestCalendarAccessWithCompletion:(nullable void (^)(BOOL granted))completion {
    if ([self hasCalendarAccess]) {
        if (completion) completion(YES);
        return;
    }
    if ([self isCalendarAccessDenied]) {
        NSURL *prefsURL = [NSURL URLWithString:@"x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars"];
        if (prefsURL) {
            [NSWorkspace.sharedWorkspace openURL:prefsURL];
        }
        if (completion) completion(NO);
        return;
    }
    EKEventStore *store = [[EKEventStore alloc] init];
    if (@available(macOS 14.0, *)) {
        [store requestFullAccessToEventsWithCompletion:^(BOOL granted, NSError * _Nullable error) {
            (void)error;
            dispatch_async(dispatch_get_main_queue(), ^{
                if (completion) completion(granted);
            });
        }];
    } else if (completion) {
        completion(NO);
    }
}

+ (NSArray<DKCalendarEventSummary *> *)samplePreviewEventsForDate:(NSDate *)referenceDate {
    NSDate *now = referenceDate ?: NSDate.date;

    DKCalendarEventSummary *e1 = [[DKCalendarEventSummary alloc] init];
    e1.title = @"Product Design Sync";
    e1.startDate = [now dateByAddingTimeInterval:18.0 * 60.0];
    e1.endDate = [now dateByAddingTimeInterval:63.0 * 60.0];
    e1.calendarColor = [NSColor colorWithSRGBRed:0.04 green:0.52 blue:1.00 alpha:1.0];
    e1.meetingURL = [NSURL URLWithString:@"https://meet.google.com/cove-demo-sync"];

    DKCalendarEventSummary *e2 = [[DKCalendarEventSummary alloc] init];
    e2.title = @"CoreGraphics Perf Review";
    e2.startDate = [now dateByAddingTimeInterval:135.0 * 60.0];
    e2.endDate = [now dateByAddingTimeInterval:180.0 * 60.0];
    e2.calendarColor = [NSColor colorWithSRGBRed:0.20 green:0.78 blue:0.35 alpha:1.0];

    DKCalendarEventSummary *e3 = [[DKCalendarEventSummary alloc] init];
    e3.title = @"Ship Cove Release";
    e3.startDate = [now dateByAddingTimeInterval:260.0 * 60.0];
    e3.endDate = [now dateByAddingTimeInterval:305.0 * 60.0];
    e3.calendarColor = [NSColor colorWithSRGBRed:1.00 green:0.58 blue:0.00 alpha:1.0];

    return @[e1, e2, e3];
}

- (BOOL)hasCalendarReadAccess {
    return [DKCalendarPeekController hasCalendarAccess];
}

- (void)ensureEventStore {
    if (self.eventStore) return;
    self.eventStore = [[EKEventStore alloc] init];
    [NSNotificationCenter.defaultCenter addObserver:self
                                           selector:@selector(eventStoreDidChange:)
                                               name:EKEventStoreChangedNotification
                                             object:self.eventStore];
}

- (void)eventStoreDidChange:(NSNotification *)note {
    (void)note;
    if (self.visible && !self.usingMockEvents) {
        [self reloadLiveEventsForDisplayedMonth];
    }
    if (self.inlineMonitoringActive && !self.injectedTestEvents) {
        [self refreshTodayEventsNow];
    }
}

- (void)startInlineMonitoring {
    if (self.inlineMonitoringActive) return;
    self.inlineMonitoringActive = YES;
    if ([self hasCalendarReadAccess]) {
        [self ensureEventStore];
    }
    [self refreshTodayEventsNow];
    [self.inlineRefreshTimer invalidate];
    __weak typeof(self) weakSelf = self;
    self.inlineRefreshTimer = [NSTimer scheduledTimerWithTimeInterval:30.0 repeats:YES block:^(NSTimer * _Nonnull timer) {
        (void)timer;
        __strong typeof(weakSelf) s = weakSelf;
        if (!s || !s.inlineMonitoringActive) return;
        if (s.injectedTestEvents) {
            if (s.onTodayEventsUpdated) s.onTodayEventsUpdated(s.todayEvents);
        } else {
            [s refreshTodayEventsNow];
        }
    }];
}

- (void)stopInlineMonitoring {
    self.inlineMonitoringActive = NO;
    [self.inlineRefreshTimer invalidate];
    self.inlineRefreshTimer = nil;
    self.todayFetchGeneration++;
}

- (void)injectTestTodayEvents:(nullable NSArray<DKCalendarEventSummary *> *)events {
    self.injectedTestEvents = events ? [events copy] : nil;
    if (events) {
        self.todayEvents = [events copy];
        if (self.onTodayEventsUpdated) {
            self.onTodayEventsUpdated(self.todayEvents);
        }
        if (self.visible) {
            self.usingMockEvents = YES;
            self.eventsByDayKey = [self indexEventsByDayKey:events];
            [self refreshMonthGrid];
            [self refreshAgendaColumn];
        }
    } else {
        self.usingMockEvents = NO;
        [self refreshTodayEventsNow];
        if (self.visible) {
            [self reloadLiveEventsForDisplayedMonth];
        }
    }
}

- (void)refreshTodayEventsNow {
    if (self.injectedTestEvents) {
        self.todayEvents = [self.injectedTestEvents copy];
        if (self.onTodayEventsUpdated) {
            self.onTodayEventsUpdated(self.todayEvents);
        }
        return;
    }
    if (![self hasCalendarReadAccess]) {
        self.todayEvents = @[];
        if (self.onTodayEventsUpdated) {
            self.onTodayEventsUpdated(@[]);
        }
        return;
    }
    [self ensureEventStore];

    NSCalendar *cal = NSCalendar.currentCalendar;
    NSDate *now = NSDate.date;
    NSDate *startDay = [cal startOfDayForDate:now];
    NSDate *endDay = [cal dateByAddingUnit:NSCalendarUnitDay value:1 toDate:startDay options:0];
    if (!startDay || !endDay) return;

    uint64_t gen = ++self.todayFetchGeneration;
    EKEventStore *store = self.eventStore;
    __weak typeof(self) weakSelf = self;
    dispatch_async(self.fetchQueue, ^{
        NSPredicate *pred = [store predicateForEventsWithStartDate:startDay endDate:endDay calendars:nil];
        NSArray<EKEvent *> *raw = [store eventsMatchingPredicate:pred] ?: @[];
        NSMutableArray<DKCalendarEventSummary *> *summaries = [NSMutableArray arrayWithCapacity:raw.count];
        for (EKEvent *ek in raw) {
            if (!ek.startDate || !ek.endDate) continue;
            DKCalendarEventSummary *sum = [[DKCalendarEventSummary alloc] init];
            sum.title = ek.title ?: NSLocalizedString(@"Untitled Event", nil);
            sum.startDate = ek.startDate;
            sum.endDate = ek.endDate;
            sum.allDay = ek.isAllDay;
            sum.eventIdentifier = ek.eventIdentifier;
            if (ek.calendar.CGColor) {
                sum.calendarColor = [NSColor colorWithCGColor:ek.calendar.CGColor];
            }
            sum.meetingURL = [DKCalendarPeekController extractMeetingURLFromEventURL:ek.URL
                                                                            location:ek.location
                                                                               notes:ek.notes];
            [summaries addObject:sum];
        }
        [summaries sortUsingComparator:^NSComparisonResult(DKCalendarEventSummary *a, DKCalendarEventSummary *b) {
            if (a.isAllDay != b.isAllDay) return a.isAllDay ? NSOrderedAscending : NSOrderedDescending;
            return [a.startDate compare:b.startDate];
        }];
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) s = weakSelf;
            if (!s || s.injectedTestEvents || s.todayFetchGeneration != gen) return;
            s.todayEvents = summaries;
            if (s.onTodayEventsUpdated) {
                s.onTodayEventsUpdated(s.todayEvents);
            }
        });
    });
}

- (void)requestCalendarAccessFromUserClick {
    __weak typeof(self) weakSelf = self;
    [DKCalendarPeekController requestCalendarAccessWithCompletion:^(BOOL granted) {
        __strong typeof(weakSelf) s = weakSelf;
        if (!s) return;
        if (granted) {
            [s ensureEventStore];
            if (s.visible) [s reloadLiveEventsForDisplayedMonth];
            [s refreshTodayEventsNow];
        } else if (s.visible) {
            [s refreshAgendaColumn];
        }
    }];
}

- (NSDictionary<NSString *, NSArray<DKCalendarEventSummary *> *> *)indexEventsByDayKey:(NSArray<DKCalendarEventSummary *> *)events {
    NSCalendar *cal = NSCalendar.currentCalendar;
    NSMutableDictionary<NSString *, NSMutableArray<DKCalendarEventSummary *> *> *map = [NSMutableDictionary dictionary];
    for (DKCalendarEventSummary *ev in events) {
        if (!ev.startDate) continue;
        NSDate *dayCursor = [cal startOfDayForDate:ev.startDate];
        NSDate *endLimit = ev.endDate ?: ev.startDate;
        // Multi-day spans cap at 14 days so pathological recurring spans stay bounded
        for (NSInteger step = 0; step < 14; ++step) {
            NSString *key = DKCalendarDayKeyForDate(dayCursor, cal);
            NSMutableArray *arr = map[key];
            if (!arr) {
                arr = [NSMutableArray array];
                map[key] = arr;
            }
            [arr addObject:ev];
            NSDate *nextDay = [cal dateByAddingUnit:NSCalendarUnitDay value:1 toDate:dayCursor options:0];
            if (!nextDay || [nextDay compare:endLimit] != NSOrderedAscending) break;
            dayCursor = nextDay;
        }
    }
    NSMutableDictionary<NSString *, NSArray<DKCalendarEventSummary *> *> *sortedOut = [NSMutableDictionary dictionaryWithCapacity:map.count];
    for (NSString *k in map) {
        NSArray *sorted = [map[k] sortedArrayUsingComparator:^NSComparisonResult(DKCalendarEventSummary *a, DKCalendarEventSummary *b) {
            if (a.isAllDay != b.isAllDay) return a.isAllDay ? NSOrderedAscending : NSOrderedDescending;
            return [a.startDate compare:b.startDate];
        }];
        sortedOut[k] = sorted;
    }
    return sortedOut;
}

- (void)reloadLiveEventsForDisplayedMonth {
    if (self.usingMockEvents) return;
    if (![self hasCalendarReadAccess]) {
        self.eventsByDayKey = @{};
        [self refreshMonthGrid];
        [self refreshAgendaColumn];
        return;
    }
    [self ensureEventStore];

    NSInteger year = self.displayedYear;
    NSInteger month = self.displayedMonth;
    NSUInteger firstWday = NSCalendar.currentCalendar.firstWeekday;
    NSArray<DKCalendarMonthCell *> *cells = [DKCalendarPeekController monthGridForYear:year
                                                                                 month:month
                                                                          firstWeekday:firstWday
                                                                                 today:self.referenceToday
                                                                          selectedDate:(self.selectedDate ?: self.referenceToday)];
    NSDate *firstDay = cells.firstObject.date;
    NSDate *lastDay = cells.lastObject.date;
    if (!firstDay || !lastDay) return;

    NSCalendar *cal = NSCalendar.currentCalendar;
    NSDate *startRange = [cal startOfDayForDate:firstDay];
    NSDate *endRange = [cal dateByAddingUnit:NSCalendarUnitDay value:1 toDate:[cal startOfDayForDate:lastDay] options:0];
    if (!startRange || !endRange) return;

    uint64_t gen = ++self.fetchGeneration;
    EKEventStore *store = self.eventStore;
    __weak typeof(self) weakSelf = self;
    dispatch_async(self.fetchQueue, ^{
        NSPredicate *pred = [store predicateForEventsWithStartDate:startRange endDate:endRange calendars:nil];
        NSArray<EKEvent *> *raw = [store eventsMatchingPredicate:pred] ?: @[];
        NSMutableArray<DKCalendarEventSummary *> *summaries = [NSMutableArray arrayWithCapacity:raw.count];
        for (EKEvent *ek in raw) {
            if (!ek.startDate || !ek.endDate) continue;
            DKCalendarEventSummary *sum = [[DKCalendarEventSummary alloc] init];
            sum.title = ek.title ?: NSLocalizedString(@"Untitled Event", nil);
            sum.startDate = ek.startDate;
            sum.endDate = ek.endDate;
            sum.allDay = ek.isAllDay;
            sum.eventIdentifier = ek.eventIdentifier;
            if (ek.calendar.CGColor) {
                sum.calendarColor = [NSColor colorWithCGColor:ek.calendar.CGColor];
            }
            sum.meetingURL = [DKCalendarPeekController extractMeetingURLFromEventURL:ek.URL
                                                                            location:ek.location
                                                                               notes:ek.notes];
            [summaries addObject:sum];
        }
        NSDictionary<NSString *, NSArray<DKCalendarEventSummary *> *> *indexed = [weakSelf indexEventsByDayKey:summaries];
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) s = weakSelf;
            if (!s || !s.visible || s.usingMockEvents || s.fetchGeneration != gen) return;
            s.eventsByDayKey = indexed ?: @{};
            [s refreshMonthGrid];
            [s refreshAgendaColumn];
        });
    });
}

#pragma mark - Open Calendar / Event Actions

- (void)openCalendarApplication {
    NSURL *appURL = [NSWorkspace.sharedWorkspace URLForApplicationWithBundleIdentifier:@"com.apple.iCal"];
    if (!appURL) {
        appURL = [NSURL fileURLWithPath:@"/System/Applications/Calendar.app"];
    }
    NSWorkspaceOpenConfiguration *cfg = [NSWorkspaceOpenConfiguration configuration];
    cfg.activates = YES;
    [self dismissAnimated:YES];
    [NSWorkspace.sharedWorkspace openApplicationAtURL:appURL configuration:cfg completionHandler:nil];
}

- (void)openEventItem:(DKCalendarEventSummary *)item {
    BOOL masked = self.privacyShieldActive && ((NSEvent.modifierFlags & NSEventModifierFlagOption) == 0);
    if (!masked && item.meetingURL) {
        [self dismissAnimated:YES];
        [NSWorkspace.sharedWorkspace openURL:item.meetingURL];
        return;
    }
    [self openCalendarApplication];
}

#pragma mark - Present & Build 1:1 App Group Liquid Glass Panel

- (void)showForTile:(nullable DKTile *)tile
   anchorScreenRect:(NSRect)tileScreenRect
        orientation:(DKOrientation)orientation
             screen:(NSScreen *)screen {
    [self showForTile:tile
     anchorScreenRect:tileScreenRect
          orientation:orientation
               screen:screen
        referenceDate:NSDate.date
           mockEvents:self.injectedTestEvents];
}

- (void)showForTile:(nullable DKTile *)tile
   anchorScreenRect:(NSRect)tileScreenRect
        orientation:(DKOrientation)orientation
             screen:(NSScreen *)screen
      referenceDate:(NSDate *)referenceDate
         mockEvents:(nullable NSArray<DKCalendarEventSummary *> *)mockEvents {
    if (!screen) return;

    NSDate *today = referenceDate ?: NSDate.date;
    self.referenceToday = today;
    self.usingMockEvents = (mockEvents != nil);
    self.activeTile = tile;
    self.anchorRect = tileScreenRect;
    self.orientation = orientation;
    self.screen = screen;

    NSCalendar *cal = NSCalendar.currentCalendar;
    NSDateComponents *dc = [cal components:(NSCalendarUnitYear | NSCalendarUnitMonth | NSCalendarUnitDay) fromDate:today];
    self.displayedYear = dc.year;
    self.displayedMonth = dc.month;
    self.selectedDate = today;

    if (mockEvents) {
        self.eventsByDayKey = [self indexEventsByDayKey:mockEvents];
    } else {
        self.eventsByDayKey = @{};
    }

    if (self.panel) {
        [self.panel orderOut:nil];
        self.panel = nil;
    }

    const CGFloat panelW = 368.0;
    const CGFloat panelH = 228.0;
    // Matches DKAppGroupController's ~14.5% continuous squircle radius for exact 1:1 Liquid Glass bevel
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

    DKCalendarRootView *root = [[DKCalendarRootView alloc] initWithFrame:NSMakeRect(0.0, 0.0, panelW, panelH)];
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
    root.onStepMonth = ^(NSInteger delta) {
        [weakSelf stepMonthBy:delta];
    };
    p.contentView = root;

    // 1:1 Clone of DKAppGroupController's Liquid Glass Squircle (NSGlassEffectView + DKGlassStyleLiquidSquircle)
    DKGlassFloorView *glass = [[DKGlassFloorView alloc] initWithFrame:root.bounds];
    glass.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    glass.glassStyle = DKGlassStyleLiquidSquircle;
    glass.darkAppearance = dark;
    glass.cornerRadius = outerRadius;
    [root addSubview:glass];
    self.glassView = glass;

    // Pure transparent content overlay with zero artificial CAD stroke border
    NSView *overlay = [[NSView alloc] initWithFrame:root.bounds];
    overlay.wantsLayer = YES;
    overlay.layer.cornerRadius = outerRadius;
    overlay.layer.cornerCurve = kCACornerCurveContinuous;
    overlay.layer.masksToBounds = YES;
    overlay.layer.backgroundColor = NSColor.clearColor.CGColor;
    overlay.layer.borderWidth = 0.0;
    [root addSubview:overlay positioned:NSWindowAbove relativeTo:glass];
    self.contentOverlay = overlay;

    [self buildContentInOverlay:overlay darkAppearance:dark];
    [self refreshMonthGrid];
    [self refreshAgendaColumn];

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
        [root.layer addAnimation:bloom forKey:@"dkCalendarBloom"];
    } else {
        [p orderFrontRegardless];
    }

    dispatch_async(dispatch_get_main_queue(), ^{
        [glass refreshOptics];
    });

    [self installMonitors];
    if (!self.usingMockEvents) {
        [self reloadLiveEventsForDisplayedMonth];
    }
    if (self.onVisibilityChanged) {
        self.onVisibilityChanged(YES);
    }
}

- (void)buildContentInOverlay:(NSView *)overlay darkAppearance:(BOOL)dark {
    const CGFloat leftX = 16.0;
    const CGFloat leftW = 196.0; // 7 columns * 28pt
    const CGFloat dividerX = 220.0;
    const CGFloat rightX = 228.0;
    const CGFloat rightW = overlay.bounds.size.width - rightX - 16.0; // 124pt
    const CGFloat panelH = overlay.bounds.size.height;

    __weak typeof(self) weakSelf = self;

    // 1. Left Zone Header: Red Month + Quiet Year + Minimal < • >
    NSTextField *monthFld = [NSTextField labelWithString:@""];
    monthFld.font = [NSFont systemFontOfSize:13.5 weight:NSFontWeightSemibold];
    monthFld.textColor = DKCalendarRedColor(dark);
    monthFld.shadow = DKCalendarSoftLegibilityShadow(dark);
    monthFld.frame = NSMakeRect(leftX + 3.0, panelH - 35.0, 96.0, 18.0);
    [overlay addSubview:monthFld];
    self.monthTitleField = monthFld;

    NSTextField *yearFld = [NSTextField labelWithString:@""];
    yearFld.font = [NSFont monospacedDigitSystemFontOfSize:12.5 weight:NSFontWeightRegular];
    yearFld.textColor = DKCalendarSecondaryInk(dark);
    yearFld.frame = NSMakeRect(leftX + 86.0, panelH - 34.5, 48.0, 17.0);
    [overlay addSubview:yearFld];
    self.yearTitleField = yearFld;

    CGFloat btnY = panelH - 35.0;
    DKCalendarQuietButton *prevBtn = [[DKCalendarQuietButton alloc] initWithFrame:NSMakeRect(leftX + leftW - 56.0, btnY, 18.0, 18.0)
                                                                       symbolName:@"chevron.left"
                                                                    fallbackGlyph:@"<"
                                                                        pointSize:9.5
                                                                   darkAppearance:dark];
    prevBtn.onClick = ^{ [weakSelf stepMonthBy:-1]; };
    [overlay addSubview:prevBtn];

    DKCalendarQuietButton *todayBtn = [[DKCalendarQuietButton alloc] initWithFrame:NSMakeRect(leftX + leftW - 37.0, btnY, 18.0, 18.0)
                                                                        symbolName:@"circle.fill"
                                                                     fallbackGlyph:@"•"
                                                                         pointSize:5.0
                                                                    darkAppearance:dark];
    todayBtn.onClick = ^{ [weakSelf jumpToToday]; };
    [overlay addSubview:todayBtn];
    self.todayDotButton = todayBtn;

    DKCalendarQuietButton *nextBtn = [[DKCalendarQuietButton alloc] initWithFrame:NSMakeRect(leftX + leftW - 18.0, btnY, 18.0, 18.0)
                                                                       symbolName:@"chevron.right"
                                                                    fallbackGlyph:@">"
                                                                        pointSize:9.5
                                                                   darkAppearance:dark];
    nextBtn.onClick = ^{ [weakSelf stepMonthBy:1]; };
    [overlay addSubview:nextBtn];

    // 2. Weekday Row (follows NSCalendar.currentCalendar.firstWeekday)
    NSCalendar *cal = NSCalendar.currentCalendar;
    NSArray<NSString *> *symbols = cal.veryShortStandaloneWeekdaySymbols;
    if (symbols.count != 7) {
        symbols = @[@"S", @"M", @"T", @"W", @"T", @"F", @"S"];
    }
    NSUInteger firstIdx = (cal.firstWeekday >= 1 && cal.firstWeekday <= 7) ? (cal.firstWeekday - 1) : 0;
    const CGFloat cellW = 28.0;
    const CGFloat cellH = 25.0;
    CGFloat weekdayY = panelH - 55.0;
    for (NSUInteger col = 0; col < 7; ++col) {
        NSString *sym = symbols[(firstIdx + col) % 7];
        NSTextField *wf = [NSTextField labelWithString:sym.uppercaseString];
        wf.alignment = NSTextAlignmentCenter;
        wf.font = [NSFont systemFontOfSize:9.5 weight:NSFontWeightSemibold];
        wf.textColor = DKCalendarSecondaryInk(dark);
        wf.frame = NSMakeRect(leftX + col * cellW, weekdayY, cellW, 13.0);
        [overlay addSubview:wf];
    }

    // 3. 6x7 Day Matrix (42 cells)
    [self.dayCellViews removeAllObjects];
    CGFloat gridTopY = weekdayY - 4.0;
    for (NSUInteger i = 0; i < 42; ++i) {
        NSUInteger row = i / 7;
        NSUInteger col = i % 7;
        CGFloat cx = leftX + col * cellW;
        CGFloat cy = gridTopY - (CGFloat)(row + 1) * cellH;
        DKCalendarDayCellView *cellV = [[DKCalendarDayCellView alloc] initWithFrame:NSMakeRect(cx, cy, cellW, cellH)
                                                                     darkAppearance:dark];
        cellV.onSelect = ^(NSDate *date) {
            [weakSelf selectDate:date];
        };
        cellV.onDoubleClick = ^(NSDate *date) {
            (void)date;
            [weakSelf openCalendarApplication];
        };
        [overlay addSubview:cellV];
        [self.dayCellViews addObject:cellV];
    }

    // 4. Subtle 1px optical vertical hairline
    CALayer *divider = [CALayer layer];
    divider.frame = CGRectMake(dividerX, 18.0, 1.0, panelH - 36.0);
    divider.backgroundColor = dark
        ? [NSColor colorWithWhite:1.0 alpha:0.13].CGColor
        : [NSColor colorWithWhite:0.0 alpha:0.10].CGColor;
    [overlay.layer addSublayer:divider];

    // 5. Right Zone Header + Compact + Button
    NSTextField *agTitle = [NSTextField labelWithString:@""];
    agTitle.font = [NSFont systemFontOfSize:12.0 weight:NSFontWeightSemibold];
    agTitle.textColor = DKCalendarPrimaryInk(dark);
    agTitle.lineBreakMode = NSLineBreakByTruncatingTail;
    agTitle.shadow = DKCalendarSoftLegibilityShadow(dark);
    agTitle.frame = NSMakeRect(rightX, panelH - 34.0, rightW - 22.0, 16.0);
    [overlay addSubview:agTitle];
    self.agendaHeaderField = agTitle;

    DKCalendarQuietButton *addBtn = [[DKCalendarQuietButton alloc] initWithFrame:NSMakeRect(rightX + rightW - 18.0, panelH - 35.0, 18.0, 18.0)
                                                                      symbolName:@"plus"
                                                                   fallbackGlyph:@"+"
                                                                       pointSize:10.5
                                                                  darkAppearance:dark];
    addBtn.onClick = ^{ [weakSelf openCalendarApplication]; };
    [overlay addSubview:addBtn];

    NSTextField *agSub = [NSTextField labelWithString:@""];
    agSub.font = [NSFont monospacedDigitSystemFontOfSize:10.0 weight:NSFontWeightMedium];
    agSub.textColor = DKCalendarSecondaryInk(dark);
    agSub.lineBreakMode = NSLineBreakByTruncatingTail;
    agSub.frame = NSMakeRect(rightX, panelH - 50.0, rightW, 13.0);
    [overlay addSubview:agSub];
    self.agendaSublineField = agSub;

    // 6. Right Zone Event List Host
    NSView *listHost = [[NSView alloc] initWithFrame:NSMakeRect(rightX - 2.0, 38.0, rightW + 4.0, panelH - 94.0)];
    listHost.wantsLayer = YES;
    [overlay addSubview:listHost];
    self.agendaListHost = listHost;

    // 7. Right Zone Quiet Footer (Lunar date on Vietnamese locale, or Open Calendar)
    DKCalendarPillButton *footer = [[DKCalendarPillButton alloc] initWithFrame:NSMakeRect(rightX - 3.0, 15.0, rightW + 4.0, 19.0)
                                                                         title:NSLocalizedString(@"Open Calendar ↗", nil)
                                                                subtleTextOnly:YES
                                                                darkAppearance:dark];
    footer.onClick = ^{ [weakSelf openCalendarApplication]; };
    [overlay addSubview:footer];
    self.footerButton = footer;
}

#pragma mark - UI Refresh

- (void)refreshMonthGrid {
    if (!self.monthTitleField || !self.yearTitleField) return;
    BOOL dark = [self isDarkAppearance];
    NSCalendar *cal = NSCalendar.currentCalendar;

    NSDateComponents *mc = [[NSDateComponents alloc] init];
    mc.year = self.displayedYear;
    mc.month = self.displayedMonth;
    mc.day = 1;
    mc.hour = 12;
    NSDate *firstDate = [cal dateFromComponents:mc] ?: self.referenceToday;

    NSDateFormatter *mf = [[NSDateFormatter alloc] init];
    mf.locale = NSLocale.currentLocale;
    mf.dateFormat = @"MMMM";
    NSString *monthStr = [mf stringFromDate:firstDate] ?: @"";
    if (monthStr.length > 0) {
        monthStr = [[[monthStr substringToIndex:1] capitalizedStringWithLocale:NSLocale.currentLocale]
                    stringByAppendingString:[monthStr substringFromIndex:1]];
    }
    const CGFloat maxMonthW = 92.0;
    NSSize msz = [monthStr sizeWithAttributes:@{ NSFontAttributeName: self.monthTitleField.font }];
    if (ceil(msz.width) > maxMonthW) {
        mf.dateFormat = @"MMM";
        NSString *shortMonth = [mf stringFromDate:firstDate] ?: monthStr;
        if (shortMonth.length > 0) {
            monthStr = [[[shortMonth substringToIndex:1] capitalizedStringWithLocale:NSLocale.currentLocale]
                        stringByAppendingString:[shortMonth substringFromIndex:1]];
        }
        msz = [monthStr sizeWithAttributes:@{ NSFontAttributeName: self.monthTitleField.font }];
    }
    self.monthTitleField.lineBreakMode = NSLineBreakByTruncatingTail;
    self.monthTitleField.stringValue = monthStr;
    CGFloat clampedMW = MIN(maxMonthW, ceil(msz.width) + 2.0);
    NSRect mfr = self.monthTitleField.frame;
    mfr.size.width = clampedMW;
    self.monthTitleField.frame = mfr;

    NSString *yearStr = [NSString stringWithFormat:@"%ld", (long)self.displayedYear];
    self.yearTitleField.stringValue = yearStr;
    NSRect yfr = self.yearTitleField.frame;
    yfr.origin.x = NSMaxX(mfr) + 4.0;
    yfr.size.width = 40.0;
    self.yearTitleField.frame = yfr;

    NSDateComponents *todayDC = [cal components:(NSCalendarUnitYear | NSCalendarUnitMonth | NSCalendarUnitDay) fromDate:self.referenceToday];
    NSDateComponents *selDC = [cal components:(NSCalendarUnitYear | NSCalendarUnitMonth | NSCalendarUnitDay) fromDate:(self.selectedDate ?: self.referenceToday)];
    BOOL isViewingToday = (self.displayedYear == todayDC.year &&
                           self.displayedMonth == todayDC.month &&
                           selDC.year == todayDC.year &&
                           selDC.month == todayDC.month &&
                           selDC.day == todayDC.day);
    self.todayDotButton.accented = !isViewingToday;

    NSArray<DKCalendarMonthCell *> *cells = [DKCalendarPeekController monthGridForYear:self.displayedYear
                                                                                 month:self.displayedMonth
                                                                          firstWeekday:cal.firstWeekday
                                                                                 today:self.referenceToday
                                                                          selectedDate:(self.selectedDate ?: self.referenceToday)];
    for (NSUInteger i = 0; i < MIN(cells.count, self.dayCellViews.count); ++i) {
        DKCalendarMonthCell *cell = cells[i];
        NSString *key = DKCalendarDayKey(cell.year, cell.month, cell.day);
        NSArray<DKCalendarEventSummary *> *dayEvents = self.eventsByDayKey[key];
        NSColor *dotColor = nil;
        if (dayEvents.count > 0) {
            dotColor = dayEvents.firstObject.calendarColor ?: [NSColor colorWithSRGBRed:0.04 green:0.52 blue:1.00 alpha:1.0];
        }
        [self.dayCellViews[i] configureWithCell:cell eventDotColor:dotColor darkAppearance:dark];
    }
}

- (void)refreshAgendaColumn {
    if (!self.agendaListHost || !self.agendaHeaderField || !self.agendaSublineField) return;
    BOOL dark = [self isDarkAppearance];
    NSCalendar *cal = NSCalendar.currentCalendar;
    NSDate *sel = self.selectedDate ?: self.referenceToday;

    // Header date title
    NSString *selKey = DKCalendarDayKeyForDate(sel, cal);
    NSString *todayKey = DKCalendarDayKeyForDate(self.referenceToday, cal);
    NSDate *tomorrow = [cal dateByAddingUnit:NSCalendarUnitDay value:1 toDate:self.referenceToday options:0];
    NSString *tomorrowKey = tomorrow ? DKCalendarDayKeyForDate(tomorrow, cal) : @"";

    if ([selKey isEqualToString:todayKey]) {
        self.agendaHeaderField.stringValue = NSLocalizedString(@"Today", nil);
    } else if ([selKey isEqualToString:tomorrowKey]) {
        self.agendaHeaderField.stringValue = NSLocalizedString(@"Tomorrow", nil);
    } else {
        NSDateFormatter *df = [[NSDateFormatter alloc] init];
        df.locale = NSLocale.currentLocale;
        [df setLocalizedDateFormatFromTemplate:@"MMMd"];
        self.agendaHeaderField.stringValue = [df stringFromDate:sel] ?: @"";
    }

    NSArray<DKCalendarEventSummary *> *events = self.eventsByDayKey[selKey] ?: @[];

    // Subline: upcoming countdown on Today (when enabled), else localized weekday
    NSString *countdown = nil;
    if (self.showCountdown && [selKey isEqualToString:todayKey]) {
        for (DKCalendarEventSummary *ev in events) {
            if (ev.isAllDay) continue;
            NSString *cd = [DKCalendarPeekController countdownStringFromDate:self.referenceToday
                                                                toEventStart:ev.startDate
                                                                    eventEnd:ev.endDate];
            if (cd.length > 0) {
                countdown = cd;
                break;
            }
        }
    }
    if (countdown.length > 0) {
        self.agendaSublineField.stringValue = [NSString stringWithFormat:@"Next · %@", countdown];
        self.agendaSublineField.textColor = DKCalendarRedColor(dark);
    } else {
        NSDateFormatter *wf = [[NSDateFormatter alloc] init];
        wf.locale = NSLocale.currentLocale;
        wf.dateFormat = @"EEEE";
        NSString *wday = [wf stringFromDate:sel] ?: @"";
        if (wday.length > 0) {
            wday = [[[wday substringToIndex:1] capitalizedStringWithLocale:NSLocale.currentLocale]
                    stringByAppendingString:[wday substringFromIndex:1]];
        }
        self.agendaSublineField.stringValue = wday;
        self.agendaSublineField.textColor = DKCalendarSecondaryInk(dark);
    }

    // Footer: Lunar date when enabled, otherwise Open Calendar
    NSString *lunar = self.showLunarDate
        ? [DKCalendarPeekController lunarDateStringForDate:sel locale:NSLocale.currentLocale forceDisplay:YES]
        : nil;
    self.footerButton.labelField.stringValue = (lunar.length > 0)
        ? lunar
        : NSLocalizedString(@"Open Calendar ↗", nil);

    // Populate Agenda body
    for (NSView *sub in [self.agendaListHost.subviews copy]) {
        [sub removeFromSuperview];
    }

    CGFloat hostW = self.agendaListHost.bounds.size.width;
    CGFloat hostH = self.agendaListHost.bounds.size.height;
    __weak typeof(self) weakSelf = self;

    if (!self.usingMockEvents && ![self hasCalendarReadAccess]) {
        EKAuthorizationStatus st = [EKEventStore authorizationStatusForEntityType:EKEntityTypeEvent];
        BOOL denied = (st == EKAuthorizationStatusDenied || st == EKAuthorizationStatusRestricted);

        NSTextField *msg = [NSTextField wrappingLabelWithString:denied
            ? NSLocalizedString(@"Calendar access is off in Privacy Settings.", nil)
            : NSLocalizedString(@"Allow Calendar access to see your schedule here.", nil)];
        msg.font = [NSFont systemFontOfSize:10.5 weight:NSFontWeightRegular];
        msg.textColor = DKCalendarSecondaryInk(dark);
        msg.frame = NSMakeRect(2.0, hostH - 64.0, hostW - 4.0, 44.0);
        [self.agendaListHost addSubview:msg];

        DKCalendarPillButton *btn = [[DKCalendarPillButton alloc] initWithFrame:NSMakeRect(2.0, hostH - 94.0, hostW - 6.0, 24.0)
                                                                          title:denied
                                                                              ? NSLocalizedString(@"Open Settings", nil)
                                                                              : NSLocalizedString(@"Enable Calendar", nil)
                                                                 subtleTextOnly:NO
                                                                 darkAppearance:dark];
        btn.onClick = ^{ [weakSelf requestCalendarAccessFromUserClick]; };
        [self.agendaListHost addSubview:btn];
        return;
    }

    if (events.count == 0) {
        NSTextField *empty = [NSTextField labelWithString:NSLocalizedString(@"No Events", nil)];
        empty.font = [NSFont systemFontOfSize:11.5 weight:NSFontWeightMedium];
        empty.textColor = DKCalendarMutedInk(dark);
        empty.frame = NSMakeRect(2.0, round(hostH * 0.50), hostW - 4.0, 16.0);
        [self.agendaListHost addSubview:empty];
        return;
    }

    NSDateFormatter *tf = [[NSDateFormatter alloc] init];
    tf.locale = NSLocale.currentLocale;
    tf.dateStyle = NSDateFormatterNoStyle;
    tf.timeStyle = NSDateFormatterShortStyle;

    const NSUInteger maxVisible = (events.count > 4) ? 3 : 4;
    const CGFloat rowH = 30.0;
    const CGFloat rowGap = 3.0;
    NSUInteger showCount = MIN(maxVisible, events.count);
    CGFloat lowestRowY = hostH;
    BOOL maskForPrivacy = self.privacyShieldActive && ((NSEvent.modifierFlags & NSEventModifierFlagOption) == 0);
    for (NSUInteger i = 0; i < showCount; ++i) {
        DKCalendarEventSummary *ev = events[i];
        DKCalendarEventSummary *displayEv = ev;
        if (maskForPrivacy) {
            DKCalendarEventSummary *masked = [[DKCalendarEventSummary alloc] init];
            NSString *cd = (!ev.isAllDay && self.showCountdown)
                ? [DKCalendarPeekController countdownStringFromDate:self.referenceToday toEventStart:ev.startDate eventEnd:ev.endDate]
                : nil;
            masked.title = (cd.length > 0) ? [NSString stringWithFormat:@"Busy • %@", cd] : NSLocalizedString(@"Busy", nil);
            masked.startDate = ev.startDate;
            masked.endDate = ev.endDate;
            masked.allDay = ev.isAllDay;
            masked.calendarColor = ev.calendarColor;
            masked.meetingURL = nil; // Hide private meeting URLs while screen sharing
            masked.eventIdentifier = ev.eventIdentifier;
            displayEv = masked;
        }
        NSString *timeStr = ev.isAllDay
            ? NSLocalizedString(@"All-day", nil)
            : [NSString stringWithFormat:@"%@ – %@", [tf stringFromDate:ev.startDate] ?: @"", [tf stringFromDate:ev.endDate] ?: @""];
        CGFloat ry = hostH - (CGFloat)(i + 1) * rowH - (CGFloat)i * rowGap;
        lowestRowY = ry;
        DKCalendarAgendaRowView *rowV = [[DKCalendarAgendaRowView alloc] initWithFrame:NSMakeRect(0.0, ry, hostW, rowH)
                                                                             eventItem:displayEv
                                                                             timeLabel:timeStr
                                                                        darkAppearance:dark];
        rowV.onActivate = ^(DKCalendarEventSummary *item) {
            [weakSelf openEventItem:item];
        };
        [self.agendaListHost addSubview:rowV];
    }

    if (events.count > showCount) {
        NSUInteger extra = events.count - showCount;
        NSTextField *more = [NSTextField labelWithString:[NSString stringWithFormat:@"+%lu more", (unsigned long)extra]];
        more.font = [NSFont systemFontOfSize:9.5 weight:NSFontWeightMedium];
        more.textColor = DKCalendarSecondaryInk(dark);
        more.frame = NSMakeRect(10.0, MAX(2.0, lowestRowY - 18.0), hostW - 12.0, 13.0);
        [self.agendaListHost addSubview:more];
    }
}

#pragma mark - Navigation & Dismiss

- (void)stepMonthBy:(NSInteger)delta {
    if (delta == 0) return;
    NSCalendar *cal = NSCalendar.currentCalendar;
    NSDateComponents *mc = [[NSDateComponents alloc] init];
    mc.year = self.displayedYear;
    mc.month = self.displayedMonth;
    mc.day = 1;
    mc.hour = 12;
    NSDate *curFirst = [cal dateFromComponents:mc] ?: self.referenceToday;
    NSDate *nextFirst = [cal dateByAddingUnit:NSCalendarUnitMonth value:delta toDate:curFirst options:0];
    if (!nextFirst) return;
    NSDateComponents *nc = [cal components:(NSCalendarUnitYear | NSCalendarUnitMonth) fromDate:nextFirst];
    self.displayedYear = nc.year;
    self.displayedMonth = nc.month;
    [self refreshMonthGrid];
    if (!self.usingMockEvents) {
        [self reloadLiveEventsForDisplayedMonth];
    }
}

- (void)selectDate:(NSDate *)date {
    if (!date) return;
    self.selectedDate = date;
    NSCalendar *cal = NSCalendar.currentCalendar;
    NSDateComponents *dc = [cal components:(NSCalendarUnitYear | NSCalendarUnitMonth) fromDate:date];
    BOOL monthChanged = (dc.year != self.displayedYear || dc.month != self.displayedMonth);
    if (monthChanged) {
        self.displayedYear = dc.year;
        self.displayedMonth = dc.month;
    }
    [self refreshMonthGrid];
    [self refreshAgendaColumn];
    if (monthChanged && !self.usingMockEvents) {
        [self reloadLiveEventsForDisplayedMonth];
    }
}

- (void)jumpToToday {
    [self selectDate:self.referenceToday];
}

- (void)dismiss {
    [self dismissAnimated:NO];
}

- (void)dismissAnimated:(BOOL)animated {
    BOOL wasVisible = self.visible;
    NSPanel *p = self.panel;
    DKOrientation orient = self.orientation;

    [self removeMonitors];
    self.fetchGeneration++;
    self.visible = NO;
    self.pointerInsidePanel = NO;
    self.activeTile = nil;
    self.panel = nil;
    self.glassView = nil;
    self.contentOverlay = nil;
    [self.dayCellViews removeAllObjects];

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
