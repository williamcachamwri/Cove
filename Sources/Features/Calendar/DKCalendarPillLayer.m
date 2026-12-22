#import "DKCalendarPillLayer.h"
#import "DKTrashMonitor.h"
#import <math.h>

static inline CGFloat DKCalPillClamp(CGFloat v, CGFloat lo, CGFloat hi) {
    return (v < lo) ? lo : ((v > hi) ? hi : v);
}

static inline CGFloat DKCalPillSmoothstep(CGFloat edge0, CGFloat edge1, CGFloat x) {
    CGFloat t = DKCalPillClamp((x - edge0) / MAX(0.0001, edge1 - edge0), 0.0, 1.0);
    return t * t * (3.0 - 2.0 * t);
}

@interface DKCalendarPillLayer ()
@property (nonatomic, strong) CALayer *capsuleLayer;
@property (nonatomic, strong) CALayer *contentLayer;
@property (nonatomic, strong) CALayer *hoverBackdropLayer;
@property (nonatomic, strong) CALayer *standaloneIconLayer;
@property (nonatomic, strong) CALayer *accentBarLayer;
@property (nonatomic, strong) CATextLayer *titleLayer;
@property (nonatomic, strong) CATextLayer *subtitleLayer;
@property (nonatomic, assign) CGRect contentHitRectLocal;
@property (nonatomic, assign) BOOL darkAppearance;
@property (nonatomic, assign) CGFloat backingScale;
@property (nonatomic, assign) BOOL subtitleHighlighted;
@property (nonatomic, assign, readwrite) CGRect capsuleFrameInSuperlayer;
@property (nonatomic, assign, readwrite) CGFloat capsuleCornerRadius;
@property (nonatomic, strong, readwrite, nullable) DKCalendarEventSummary *activeEvent;
@property (nonatomic, copy, readwrite) NSString *displayedTitle;
@property (nonatomic, copy, readwrite) NSString *displayedSubtitle;
@end

@implementation DKCalendarPillLayer

- (instancetype)init {
    self = [super init];
    if (self) {
        _todayEvents = @[];
        _referenceDate = NSDate.date;
        _showCountdown = YES;
        _backingScale = 2.0;
        _displayedTitle = @"";
        _displayedSubtitle = @"";
        self.masksToBounds = NO;

        NSDictionary *noAnim = @{
            @"bounds": NSNull.null,
            @"position": NSNull.null,
            @"frame": NSNull.null,
            @"cornerRadius": NSNull.null,
            @"opacity": NSNull.null,
        };

        _capsuleLayer = [CALayer layer];
        _capsuleLayer.cornerCurve = kCACornerCurveContinuous;
        _capsuleLayer.masksToBounds = YES;
        _capsuleLayer.actions = noAnim;
        [self addSublayer:_capsuleLayer];

        _contentLayer = [CALayer layer];
        _contentLayer.masksToBounds = NO;
        _contentLayer.actions = noAnim;
        [_capsuleLayer addSublayer:_contentLayer];

        _hoverBackdropLayer = [CALayer layer];
        _hoverBackdropLayer.cornerCurve = kCACornerCurveContinuous;
        _hoverBackdropLayer.cornerRadius = 9.0;
        _hoverBackdropLayer.opacity = 0.0f;
        [_contentLayer addSublayer:_hoverBackdropLayer];

        _standaloneIconLayer = [CALayer layer];
        _standaloneIconLayer.contentsGravity = kCAGravityResizeAspect;
        _standaloneIconLayer.hidden = YES;
        _standaloneIconLayer.actions = noAnim;
        [_contentLayer addSublayer:_standaloneIconLayer];

        _accentBarLayer = [CALayer layer];
        _accentBarLayer.cornerRadius = 1.25;
        _accentBarLayer.hidden = YES;
        _accentBarLayer.actions = noAnim;
        [_contentLayer addSublayer:_accentBarLayer];

        _titleLayer = [CATextLayer layer];
        _titleLayer.alignmentMode = kCAAlignmentLeft;
        _titleLayer.truncationMode = kCATruncationEnd;
        _titleLayer.wrapped = NO;
        _titleLayer.actions = noAnim;
        [_contentLayer addSublayer:_titleLayer];

        _subtitleLayer = [CATextLayer layer];
        _subtitleLayer.alignmentMode = kCAAlignmentLeft;
        _subtitleLayer.truncationMode = kCATruncationEnd;
        _subtitleLayer.wrapped = NO;
        _subtitleLayer.actions = noAnim;
        [_contentLayer addSublayer:_subtitleLayer];

        [self updateAppearanceColors];
        [self recomputeSummaryText];
    }
    return self;
}

- (void)setTodayEvents:(NSArray<DKCalendarEventSummary *> *)todayEvents {
    _todayEvents = [todayEvents copy] ?: @[];
    [self recomputeSummaryText];
}

- (void)setReferenceDate:(NSDate *)referenceDate {
    _referenceDate = referenceDate ?: NSDate.date;
    [self recomputeSummaryText];
}

- (void)setHasCalendarAccess:(BOOL)hasCalendarAccess {
    if (_hasCalendarAccess == hasCalendarAccess) return;
    _hasCalendarAccess = hasCalendarAccess;
    [self recomputeSummaryText];
}

- (void)setShowCountdown:(BOOL)showCountdown {
    if (_showCountdown == showCountdown) return;
    _showCountdown = showCountdown;
    [self recomputeSummaryText];
}

- (void)setShowLunarDate:(BOOL)showLunarDate {
    if (_showLunarDate == showLunarDate) return;
    _showLunarDate = showLunarDate;
    [self recomputeSummaryText];
}

- (void)setHovered:(BOOL)hovered {
    if (_hovered == hovered) return;
    _hovered = hovered;
    [self updateInteractionVisuals];
}

- (void)setPressed:(BOOL)pressed {
    if (_pressed == pressed) return;
    _pressed = pressed;
    [self updateInteractionVisuals];
}

- (void)setUsesExternalLiquidGlass:(BOOL)usesExternalLiquidGlass {
    if (_usesExternalLiquidGlass == usesExternalLiquidGlass) return;
    _usesExternalLiquidGlass = usesExternalLiquidGlass;
    [self updateAppearanceColors];
}

- (void)setPrivacyShieldActive:(BOOL)privacyShieldActive {
    if (_privacyShieldActive == privacyShieldActive) return;
    _privacyShieldActive = privacyShieldActive;
    [self recomputeSummaryText];
}

- (void)setTemporarilyUnmasked:(BOOL)temporarilyUnmasked {
    if (_temporarilyUnmasked == temporarilyUnmasked) return;
    _temporarilyUnmasked = temporarilyUnmasked;
    [self recomputeSummaryText];
}

- (void)recomputeSummaryText {
    NSDate *now = self.referenceDate ?: NSDate.date;
    DKCalendarEventSummary *chosen = nil;

    // Pick the first ongoing or upcoming timed event; fall back to an all-day event today.
    for (DKCalendarEventSummary *ev in self.todayEvents) {
        if (ev.isAllDay) continue;
        if (ev.endDate && [ev.endDate timeIntervalSinceDate:now] > 0.0) {
            chosen = ev;
            break;
        }
    }
    if (!chosen) {
        for (DKCalendarEventSummary *ev in self.todayEvents) {
            if (ev.isAllDay) {
                chosen = ev;
                break;
            }
        }
    }
    self.activeEvent = chosen;

    if (chosen) {
        BOOL maskForPrivacy = (self.privacyShieldActive && !self.temporarilyUnmasked);
        if (chosen.isAllDay) {
            self.displayedTitle = maskForPrivacy
                ? NSLocalizedString(@"Busy", nil)
                : ((chosen.title.length > 0) ? chosen.title : NSLocalizedString(@"Untitled Event", nil));
            self.displayedSubtitle = NSLocalizedString(@"All-day", nil);
            self.subtitleHighlighted = NO;
        } else {
            NSDateFormatter *tf = [[NSDateFormatter alloc] init];
            tf.locale = NSLocale.currentLocale;
            tf.dateStyle = NSDateFormatterNoStyle;
            tf.timeStyle = NSDateFormatterShortStyle;
            NSString *startStr = [tf stringFromDate:chosen.startDate] ?: @"";
            NSString *cd = self.showCountdown
                ? [DKCalendarPeekController countdownStringFromDate:now toEventStart:chosen.startDate eventEnd:chosen.endDate]
                : nil;
            if (maskForPrivacy) {
                self.displayedTitle = (cd.length > 0)
                    ? [NSString stringWithFormat:@"Busy • %@", cd]
                    : NSLocalizedString(@"Busy", nil);
                NSString *endStr = [tf stringFromDate:chosen.endDate] ?: @"";
                self.displayedSubtitle = (startStr.length > 0 && endStr.length > 0)
                    ? [NSString stringWithFormat:@"%@ – %@", startStr, endStr]
                    : startStr;
                NSTimeInterval toStart = [chosen.startDate timeIntervalSinceDate:now];
                self.subtitleHighlighted = (cd.length > 0 && ([cd isEqualToString:NSLocalizedString(@"Now", nil)] || toStart <= 60.0 * 60.0));
            } else {
                self.displayedTitle = (chosen.title.length > 0) ? chosen.title : NSLocalizedString(@"Untitled Event", nil);
                if (cd.length > 0) {
                    if ([cd isEqualToString:NSLocalizedString(@"Now", nil)]) {
                        NSString *endStr = [tf stringFromDate:chosen.endDate] ?: @"";
                        self.displayedSubtitle = (endStr.length > 0)
                            ? [NSString stringWithFormat:@"Now · %@", endStr]
                            : NSLocalizedString(@"Now", nil);
                        self.subtitleHighlighted = YES;
                    } else {
                        NSTimeInterval toStart = [chosen.startDate timeIntervalSinceDate:now];
                        self.displayedSubtitle = (startStr.length > 0)
                            ? [NSString stringWithFormat:@"%@ · %@", startStr, cd]
                            : cd;
                        self.subtitleHighlighted = (toStart <= 60.0 * 60.0);
                    }
                } else {
                    NSString *endStr = [tf stringFromDate:chosen.endDate] ?: @"";
                    self.displayedSubtitle = (endStr.length > 0)
                        ? [NSString stringWithFormat:@"%@ – %@", startStr, endStr]
                        : startStr;
                    self.subtitleHighlighted = NO;
                }
            }
        }
        NSColor *barC = chosen.calendarColor ?: [NSColor colorWithSRGBRed:0.04 green:0.52 blue:1.00 alpha:1.0];
        self.accentBarLayer.backgroundColor = barC.CGColor;
        self.accentBarLayer.hidden = NO;
    } else {
        NSDateFormatter *df = [[NSDateFormatter alloc] init];
        df.locale = NSLocale.currentLocale;
        [df setLocalizedDateFormatFromTemplate:@"EEEMMMd"];
        NSString *dateStr = [df stringFromDate:now] ?: @"Today";
        if (dateStr.length > 0) {
            dateStr = [[[dateStr substringToIndex:1] capitalizedStringWithLocale:NSLocale.currentLocale]
                       stringByAppendingString:[dateStr substringFromIndex:1]];
        }
        self.displayedTitle = dateStr;
        if (!self.hasCalendarAccess) {
            self.displayedSubtitle = NSLocalizedString(@"Enable Calendar →", nil);
            self.subtitleHighlighted = YES;
        } else {
            NSString *lunar = self.showLunarDate
                ? [DKCalendarPeekController lunarDateStringForDate:now locale:NSLocale.currentLocale forceDisplay:YES]
                : nil;
            self.displayedSubtitle = (lunar.length > 0) ? lunar : NSLocalizedString(@"No more events", nil);
            self.subtitleHighlighted = NO;
        }
        self.accentBarLayer.hidden = YES;
    }

    self.titleLayer.string = self.displayedTitle;
    self.subtitleLayer.string = self.displayedSubtitle;
    [self updateAppearanceColors];
}

- (void)updateAppearanceColors {
    if (self.usesExternalLiquidGlass) {
        self.capsuleLayer.backgroundColor = NSColor.clearColor.CGColor;
        self.capsuleLayer.borderWidth = 0.0;
        self.capsuleLayer.borderColor = NSColor.clearColor.CGColor;
    } else if (self.darkAppearance) {
        self.capsuleLayer.backgroundColor = [NSColor colorWithWhite:1.0 alpha:0.11].CGColor;
        self.capsuleLayer.borderWidth = 0.75;
        self.capsuleLayer.borderColor = [NSColor colorWithWhite:1.0 alpha:0.20].CGColor;
    } else {
        self.capsuleLayer.backgroundColor = [NSColor colorWithWhite:1.0 alpha:0.32].CGColor;
        self.capsuleLayer.borderWidth = 0.75;
        self.capsuleLayer.borderColor = [NSColor colorWithWhite:1.0 alpha:0.50].CGColor;
    }

    self.hoverBackdropLayer.backgroundColor = self.darkAppearance
        ? [NSColor colorWithWhite:1.0 alpha:(self.pressed ? 0.13 : 0.075)].CGColor
        : [NSColor colorWithWhite:0.0 alpha:(self.pressed ? 0.09 : 0.048)].CGColor;

    self.titleLayer.foregroundColor = self.darkAppearance
        ? [NSColor colorWithWhite:1.0 alpha:0.95].CGColor
        : [NSColor colorWithWhite:0.08 alpha:0.90].CGColor;

    if (self.subtitleHighlighted) {
        self.subtitleLayer.foregroundColor = self.darkAppearance
            ? [NSColor colorWithSRGBRed:1.00 green:0.34 blue:0.30 alpha:0.98].CGColor
            : [NSColor colorWithSRGBRed:0.92 green:0.20 blue:0.16 alpha:0.96].CGColor;
    } else {
        self.subtitleLayer.foregroundColor = self.darkAppearance
            ? [NSColor colorWithWhite:1.0 alpha:0.60].CGColor
            : [NSColor colorWithWhite:0.10 alpha:0.54].CGColor;
    }
}

- (void)updateInteractionVisuals {
    [CATransaction begin];
    [CATransaction setAnimationDuration:0.14];
    self.hoverBackdropLayer.opacity = (self.hovered || self.pressed) ? 1.0f : 0.0f;
    self.contentLayer.opacity = self.pressed ? 0.84f : 1.0f;
    [CATransaction commit];
}

- (NSAttributedString *)attributedTitleWithFont:(NSFont *)titleFont {
    NSColor *titleColor = self.darkAppearance
        ? [NSColor colorWithWhite:1.0 alpha:0.95]
        : [NSColor colorWithWhite:0.08 alpha:0.90];
    return [[NSAttributedString alloc] initWithString:(self.displayedTitle ?: @"")
                                           attributes:@{
        NSFontAttributeName: titleFont,
        NSForegroundColorAttributeName: titleColor,
    }];
}

- (NSAttributedString *)attributedSubtitleWithFont:(NSFont *)subFont {
    NSColor *subColor;
    if (self.subtitleHighlighted) {
        subColor = self.darkAppearance
            ? [NSColor colorWithSRGBRed:1.00 green:0.34 blue:0.30 alpha:0.98]
            : [NSColor colorWithSRGBRed:0.92 green:0.20 blue:0.16 alpha:0.96];
    } else {
        subColor = self.darkAppearance
            ? [NSColor colorWithWhite:1.0 alpha:0.62]
            : [NSColor colorWithWhite:0.10 alpha:0.56];
    }
    return [[NSAttributedString alloc] initWithString:(self.displayedSubtitle ?: @"")
                                           attributes:@{
        NSFontAttributeName: subFont,
        NSForegroundColorAttributeName: subColor,
    }];
}

- (CGFloat)preferredHorizontalWidthForTileSize:(CGFloat)effectiveTileSize
                                     tileInset:(CGFloat)inset
                                    standalone:(BOOL)standalone {
    CGFloat eff = MAX(32.0, effectiveTileSize);
    CGFloat pad = MAX(2.0, round(inset * 0.45));
    CGFloat boxH = eff + pad * 0.20;
    CGFloat titleFontSz = round(DKCalPillClamp(boxH * 0.20, 10.0, 12.5) * 2.0) * 0.5;
    CGFloat subFontSz = round(DKCalPillClamp(boxH * 0.17, 9.0, 10.5) * 2.0) * 0.5;
    NSFont *titleFont = [NSFont systemFontOfSize:titleFontSz weight:NSFontWeightSemibold];
    NSFont *subFont = [NSFont monospacedDigitSystemFontOfSize:subFontSz weight:NSFontWeightMedium];

    CGFloat titleW = ceil([[self attributedTitleWithFont:titleFont] size].width);
    CGFloat subW = ceil([[self attributedSubtitleWithFont:subFont] size].width);
    CGFloat neededTextW = MAX(titleW, subW) + 6.0;
    CGFloat rightMargin = MAX(11.0, round(inset * 1.10));
    CGFloat barOffset = !self.accentBarLayer.hidden ? 8.0 : 2.0;

    if (standalone) {
        CGFloat icSz = floor(DKCalPillClamp(boxH - 4.0, 28.0, 56.0));
        CGFloat icX = 3.0;
        CGFloat totalW = 4.5 + icX + icSz + 4.0 + barOffset + neededTextW + rightMargin + 4.5;
        CGFloat minW = MAX(eff * 2.95, 160.0);
        CGFloat maxW = MAX(eff * 4.45, 252.0);
        return DKCalPillClamp(ceil(totalW), minW, maxW);
    } else {
        CGFloat extW = 1.5 + barOffset + neededTextW + rightMargin + 7.0;
        CGFloat minW = MAX(eff * 2.05, 118.0);
        CGFloat maxW = MAX(eff * 3.55, 202.0);
        return DKCalPillClamp(ceil(extW), minW, maxW);
    }
}

- (void)layoutForPillRect:(CGRect)pillRect
        calendarTileFrame:(CGRect)calendarTileRect
                tileInset:(CGFloat)inset
              orientation:(DKOrientation)orientation
           darkAppearance:(BOOL)dark
                    scale:(CGFloat)scale {
    BOOL appearanceChanged = (self.darkAppearance != dark);
    self.darkAppearance = dark;
    self.backingScale = MAX(1.0, scale);
    if (appearanceChanged) {
        [self updateAppearanceColors];
    }

    CGFloat p = DKCalPillClamp(self.revealProgress, 0.0, 1.0);
    if (p <= 0.002 || pillRect.size.width < 12.0 || pillRect.size.height < 12.0) {
        self.opacity = 0.0f;
        self.hidden = YES;
        self.capsuleFrameInSuperlayer = CGRectZero;
        self.capsuleCornerRadius = 0.0;
        self.contentHitRectLocal = CGRectZero;
        return;
    }
    self.hidden = NO;
    self.opacity = (float)DKCalPillSmoothstep(0.02, 0.35, p);

    BOOL isHorizontal = (orientation == DKOrientationBottom);
    CGFloat pad = MAX(2.0, round(inset * 0.45));
    CGFloat vOut = pad * 0.10;
    CGRect box;
    if (isHorizontal) {
        CGFloat leftIn, rightIn;
        if (self.standaloneMode || CGRectIsEmpty(calendarTileRect)) {
            CGFloat edgeIn = MIN(4.5, pillRect.size.width * 0.12);
            leftIn = edgeIn;
            rightIn = edgeIn;
        } else {
            BOOL iconOnLeft = (CGRectGetMidX(calendarTileRect) <= CGRectGetMidX(pillRect));
            CGFloat iconIn = MIN(2.5, pillRect.size.width * 0.08);
            CGFloat tailIn = MIN(4.5, pillRect.size.width * 0.12);
            leftIn = iconOnLeft ? iconIn : tailIn;
            rightIn = iconOnLeft ? tailIn : iconIn;
        }
        box = CGRectMake(pillRect.origin.x + leftIn,
                         pillRect.origin.y - vOut,
                         MAX(12.0, pillRect.size.width - leftIn - rightIn),
                         pillRect.size.height + 2.0 * vOut);
    } else {
        CGFloat botIn, topIn;
        if (self.standaloneMode || CGRectIsEmpty(calendarTileRect)) {
            CGFloat edgeIn = MIN(4.5, pillRect.size.height * 0.12);
            botIn = edgeIn;
            topIn = edgeIn;
        } else {
            BOOL iconOnTop = (CGRectGetMidY(calendarTileRect) >= CGRectGetMidY(pillRect));
            CGFloat iconIn = MIN(2.5, pillRect.size.height * 0.08);
            CGFloat tailIn = MIN(4.5, pillRect.size.height * 0.12);
            topIn = iconOnTop ? iconIn : tailIn;
            botIn = iconOnTop ? tailIn : iconIn;
        }
        box = CGRectMake(pillRect.origin.x - vOut,
                         pillRect.origin.y + botIn,
                         pillRect.size.width + 2.0 * vOut,
                         MAX(12.0, pillRect.size.height - botIn - topIn));
    }

    self.bounds = CGRectMake(0.0, 0.0, box.size.width, box.size.height);
    self.position = CGPointMake(CGRectGetMidX(box), CGRectGetMidY(box));
    self.contentsScale = self.backingScale;

    self.capsuleLayer.frame = self.bounds;
    self.capsuleLayer.contentsScale = self.backingScale;
    CGFloat minDim = MIN(box.size.width, box.size.height);
    CGFloat radius = round(MIN(minDim * 0.5, DKCalPillClamp(minDim * 0.28, 8.0, 18.0)));
    self.capsuleLayer.cornerRadius = radius;
    self.capsuleFrameInSuperlayer = box;
    self.capsuleCornerRadius = radius;

    self.contentLayer.frame = self.bounds;
    self.contentLayer.contentsScale = self.backingScale;
    CGFloat textReveal = DKCalPillSmoothstep(0.18, 0.78, p);
    self.titleLayer.opacity = (float)textReveal;
    self.subtitleLayer.opacity = (float)textReveal;
    self.accentBarLayer.opacity = (float)textReveal;

    CGFloat titleFontSz = round(DKCalPillClamp(minDim * 0.21, 9.0, 12.5) * 2.0) * 0.5;
    CGFloat subFontSz = round(DKCalPillClamp(minDim * 0.175, 8.0, 10.5) * 2.0) * 0.5;
    NSFont *titleFont = [NSFont systemFontOfSize:titleFontSz weight:NSFontWeightSemibold];
    NSFont *subFont = [NSFont monospacedDigitSystemFontOfSize:subFontSz weight:NSFontWeightMedium];
    CGFloat titleH = ceil(titleFontSz * 1.34);
    CGFloat subH = ceil(subFontSz * 1.30);

    self.titleLayer.string = [self attributedTitleWithFont:titleFont];
    self.titleLayer.contentsScale = self.backingScale;
    self.subtitleLayer.string = [self attributedSubtitleWithFont:subFont];
    self.subtitleLayer.contentsScale = self.backingScale;

    if (isHorizontal) {
        CGFloat regionStart = 8.0;
        if (!self.standaloneMode && !CGRectIsEmpty(calendarTileRect)) {
            CGRect localCal = CGRectOffset(calendarTileRect, -box.origin.x, -box.origin.y);
            regionStart = CGRectGetMaxX(localCal) + 4.0;
            self.standaloneIconLayer.hidden = YES;
        } else {
            CGFloat icSz = floor(MIN(56.0, MAX(14.0, box.size.height - 4.0)));
            CGFloat icX = 3.0;
            CGFloat icY = floor((box.size.height - icSz) * 0.5);
            self.standaloneIconLayer.hidden = NO;
            self.standaloneIconLayer.frame = CGRectMake(icX, icY, icSz, icSz);
            self.standaloneIconLayer.contentsScale = self.backingScale;
            NSImage *calImg = [DKTrashMonitor calendarIconForDate:(self.referenceDate ?: NSDate.date) size:128.0];
            CGImageRef cg = [calImg CGImageForProposedRect:NULL context:nil hints:nil];
            self.standaloneIconLayer.contents = (__bridge id)cg;
            regionStart = icX + icSz + 4.0;
        }

        CGFloat rightMargin = MAX(8.0, round(inset * 1.10));
        CGFloat regionW = MAX(10.0, box.size.width - regionStart - rightMargin);
        CGRect hitRect = self.standaloneMode
            ? self.bounds
            : CGRectMake(regionStart - 3.0, 2.0, regionW + 6.0, MAX(12.0, box.size.height - 4.0));
        self.contentHitRectLocal = hitRect;
        self.hoverBackdropLayer.frame = self.bounds;
        self.hoverBackdropLayer.cornerRadius = radius;
        self.hoverBackdropLayer.contentsScale = self.backingScale;

        BOOL hasBar = !self.accentBarLayer.hidden;
        CGFloat textX = regionStart + (hasBar ? 7.5 : 2.0);
        CGFloat textW = MAX(8.0, (regionStart + regionW) - textX);
        BOOL showTitle = (textW >= 20.0 && box.size.height >= 16.0);
        CGFloat stackGap = (box.size.height < 42.0) ? 1.0 : 2.0;
        CGFloat stackH = titleH + stackGap + subH;
        BOOL showSub = (showTitle && textW >= 24.0 && box.size.height >= 34.0 && stackH <= (box.size.height - 4.0));

        if (hasBar) {
            CGFloat targetBarH = showSub ? (stackH + 2.0) : (titleH + 2.0);
            CGFloat maxBarH = MAX(8.0, box.size.height - 8.0);
            CGFloat barH = MIN(MAX(10.0, targetBarH), maxBarH);
            CGFloat barY = floor((box.size.height - barH) * 0.5);
            self.accentBarLayer.frame = CGRectMake(regionStart + 1.0, barY, 2.5, barH);
            self.accentBarLayer.contentsScale = self.backingScale;
        }

        self.titleLayer.alignmentMode = kCAAlignmentLeft;
        self.subtitleLayer.alignmentMode = kCAAlignmentLeft;
        if (showSub) {
            CGFloat stackY = floor((box.size.height - stackH) * 0.5);
            self.titleLayer.frame = CGRectMake(textX, stackY + subH + stackGap, textW, titleH);
            self.subtitleLayer.frame = CGRectMake(textX, stackY, textW, subH);
        } else {
            CGFloat singleY = floor((box.size.height - titleH) * 0.5);
            self.titleLayer.frame = CGRectMake(textX, singleY, textW, titleH);
            self.subtitleLayer.frame = CGRectZero;
        }
        self.titleLayer.hidden = !showTitle;
        self.subtitleLayer.hidden = !showSub;
    } else {
        // Vertical Dock adaptation (Left / Right)
        self.standaloneIconLayer.hidden = YES;
        self.accentBarLayer.hidden = YES;
        CGFloat regionTop = (!self.standaloneMode && !CGRectIsEmpty(calendarTileRect))
            ? (CGRectGetMinY(CGRectOffset(calendarTileRect, -box.origin.x, -box.origin.y)) - 3.0)
            : (box.size.height - 8.0);
        CGFloat botMargin = MAX(5.0, round(inset * 0.85));
        CGFloat regionH = MAX(14.0, regionTop - botMargin);
        CGRect hitRect = self.standaloneMode
            ? self.bounds
            : CGRectMake(2.0, botMargin, MAX(12.0, box.size.width - 4.0), regionH);
        self.contentHitRectLocal = hitRect;
        self.hoverBackdropLayer.frame = self.bounds;
        self.hoverBackdropLayer.cornerRadius = radius;

        CGFloat stackH = titleH + 2.0 + subH;
        BOOL showTitle = (regionH >= 16.0);
        BOOL showSub = (regionH >= MAX(32.0, stackH + 4.0));
        self.titleLayer.alignmentMode = kCAAlignmentCenter;
        self.subtitleLayer.alignmentMode = kCAAlignmentCenter;
        if (showSub) {
            CGFloat stackY = floor(botMargin + (regionH - stackH) * 0.5);
            self.titleLayer.frame = CGRectMake(5.0, stackY + subH + 2.0, MAX(10.0, box.size.width - 10.0), titleH);
            self.subtitleLayer.frame = CGRectMake(5.0, stackY, MAX(10.0, box.size.width - 10.0), subH);
        } else {
            CGFloat singleY = floor(botMargin + (regionH - titleH) * 0.5);
            self.titleLayer.frame = CGRectMake(5.0, singleY, MAX(10.0, box.size.width - 10.0), titleH);
            self.subtitleLayer.frame = CGRectZero;
        }
        self.titleLayer.hidden = !showTitle;
        self.subtitleLayer.hidden = !showSub;
    }

    [self updateInteractionVisuals];
}

- (BOOL)containsContentHitLocalPoint:(CGPoint)localPoint {
    if (self.hidden || self.revealProgress < 0.35 || CGRectIsEmpty(self.contentHitRectLocal)) {
        return NO;
    }
    return CGRectContainsPoint(self.contentHitRectLocal, localPoint);
}

- (BOOL)containsIconHitLocalPoint:(CGPoint)localPoint {
    if (self.hidden || self.revealProgress < 0.35 || !self.standaloneMode || self.standaloneIconLayer.hidden) {
        return NO;
    }
    return CGRectContainsPoint(self.standaloneIconLayer.frame, localPoint);
}

@end
