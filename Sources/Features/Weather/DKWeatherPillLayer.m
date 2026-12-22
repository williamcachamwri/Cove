#import "DKWeatherPillLayer.h"
#import "DKIconAppearanceMonitor.h"
#import <math.h>

static inline CGFloat DKWeatherPillClamp(CGFloat v, CGFloat lo, CGFloat hi) {
    return (v < lo) ? lo : ((v > hi) ? hi : v);
}

static inline CGFloat DKWeatherPillSmoothstep(CGFloat edge0, CGFloat edge1, CGFloat x) {
    CGFloat t = DKWeatherPillClamp((x - edge0) / MAX(0.0001, edge1 - edge0), 0.0, 1.0);
    return t * t * (3.0 - 2.0 * t);
}

static CGImageRef _Nullable DKWeatherCopyStyledAppIconCGImage(CGFloat scale) CF_RETURNS_RETAINED {
    NSString *appPath = [NSWorkspace.sharedWorkspace URLForApplicationWithBundleIdentifier:@"com.apple.weather"].path;
    if (appPath.length == 0 || ![NSFileManager.defaultManager fileExistsAtPath:appPath]) {
        appPath = @"/System/Applications/Weather.app";
    }
    BOOL appExists = [NSFileManager.defaultManager fileExistsAtPath:appPath];
    if (appExists) {
        DKIconAppearanceMonitor *iconMon = DKIconAppearanceMonitor.sharedMonitor;
        CGImageRef styled = [iconMon copyCGImageForFilePath:appPath size:128.0 forGlassBackdrop:NO];
        if (styled) return styled;
    }

    NSImage *icon = appExists ? [NSWorkspace.sharedWorkspace iconForFile:appPath] : nil;
    if (!icon) {
        icon = [NSImage imageWithSystemSymbolName:@"cloud.sun.fill" accessibilityDescription:@"Weather"];
    }
    if (!icon) return NULL;

    CGFloat side = 128.0;
    NSRect proposed = NSMakeRect(0.0, 0.0, side, side);
    NSAffineTransform *tx = [NSAffineTransform transform];
    [tx scaleBy:(scale >= 1.5 ? 2.0 : 1.0)];
    CGImageRef cg = [icon CGImageForProposedRect:&proposed context:nil hints:@{ NSImageHintCTM: tx }];
    if (!cg) {
        cg = [icon CGImageForProposedRect:&proposed context:nil hints:nil];
    }
    return cg ? CGImageRetain(cg) : NULL;
}

static NSString *DKWeatherShortCityName(NSString *city) {
    if (city.length == 0) return NSLocalizedString(@"Local", nil);
    if ([city hasSuffix:@" City"] && city.length > 6) {
        return [city substringToIndex:city.length - 5];
    }
    return city;
}

@interface DKWeatherPillLayer ()
@property (nonatomic, strong) CALayer *capsuleLayer;
@property (nonatomic, strong) CALayer *contentLayer;
@property (nonatomic, strong) CALayer *hoverBackdropLayer;
@property (nonatomic, strong) CALayer *standaloneIconLayer;
@property (nonatomic, strong) CAGradientLayer *thermalBarLayer;
@property (nonatomic, strong) CALayer *thermalDotLayer;
@property (nonatomic, strong) CATextLayer *titleLayer;
@property (nonatomic, strong) CATextLayer *subtitleLayer;
@property (nonatomic, assign) CGRect contentHitRectLocal;
@property (nonatomic, assign) BOOL darkAppearance;
@property (nonatomic, assign) CGFloat backingScale;
@property (nonatomic, assign) BOOL rainHighlighted;
@property (nonatomic, assign) BOOL hasLoadedStandaloneIcon;
@property (nonatomic, assign) uint32_t lastIconAppearanceChangeCount;
@property (nonatomic, assign) CGFloat lastStandaloneIconScale;
@property (nonatomic, assign, readwrite) CGRect capsuleFrameInSuperlayer;
@property (nonatomic, assign, readwrite) CGFloat capsuleCornerRadius;
@property (nonatomic, copy, readwrite) NSString *displayedPrimaryLine;
@property (nonatomic, copy, readwrite) NSString *displayedSecondaryLine;
@end

@implementation DKWeatherPillLayer

- (instancetype)init {
    self = [super init];
    if (self) {
        _tempUnit = DKWeatherTempUnitAuto;
        _backingScale = 2.0;
        _displayedPrimaryLine = @"Weather";
        _displayedSecondaryLine = @"Updating…";
        self.masksToBounds = NO;

        NSDictionary *noAnim = @{
            @"bounds": NSNull.null,
            @"position": NSNull.null,
            @"frame": NSNull.null,
            @"cornerRadius": NSNull.null,
            @"opacity": NSNull.null,
            @"colors": NSNull.null,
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

        // Native /System/Applications/Weather.app icon (shown in standalone mode when Weather.app isn't pinned)
        _standaloneIconLayer = [CALayer layer];
        _standaloneIconLayer.contentsGravity = kCAGravityResizeAspect;
        _standaloneIconLayer.hidden = YES;
        _standaloneIconLayer.actions = noAnim;
        [_contentLayer addSublayer:_standaloneIconLayer];

        // Signature live thermal-spectrum 2.5pt bar + current-temp indicator dot
        _thermalBarLayer = [CAGradientLayer layer];
        _thermalBarLayer.cornerRadius = 1.25;
        _thermalBarLayer.startPoint = CGPointMake(0.5, 0.0); // bottom = daily low
        _thermalBarLayer.endPoint = CGPointMake(0.5, 1.0);   // top = daily high
        _thermalBarLayer.actions = noAnim;
        [_contentLayer addSublayer:_thermalBarLayer];

        _thermalDotLayer = [CALayer layer];
        _thermalDotLayer.backgroundColor = NSColor.whiteColor.CGColor;
        _thermalDotLayer.borderColor = [NSColor colorWithWhite:0.0 alpha:0.45].CGColor;
        _thermalDotLayer.borderWidth = 0.75;
        _thermalDotLayer.cornerRadius = 2.25;
        _thermalDotLayer.actions = noAnim;
        [_contentLayer addSublayer:_thermalDotLayer];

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
        [self recomputeDisplayContent];
    }
    return self;
}

- (void)setSnapshot:(nullable DKWeatherSnapshot *)snapshot {
    _snapshot = snapshot;
    [self recomputeDisplayContent];
}

- (void)setTempUnit:(DKWeatherTempUnit)tempUnit {
    if (_tempUnit == tempUnit) return;
    _tempUnit = tempUnit;
    [self recomputeDisplayContent];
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

- (void)setLocationAuthorizationRequired:(BOOL)locationAuthorizationRequired {
    if (_locationAuthorizationRequired == locationAuthorizationRequired) return;
    _locationAuthorizationRequired = locationAuthorizationRequired;
    [self recomputeDisplayContent];
}

- (void)recomputeDisplayContent {
    DKWeatherSnapshot *s = self.snapshot;
    if (!s) {
        self.displayedPrimaryLine = NSLocalizedString(@"Weather", nil);
        self.displayedSecondaryLine = self.locationAuthorizationRequired
            ? NSLocalizedString(@"Allow Location", nil)
            : NSLocalizedString(@"Updating…", nil);
        self.rainHighlighted = NO;
        self.thermalBarLayer.colors = @[
            (__bridge id)[DKWeatherMonitor thermalColorForCelsius:16.0].CGColor,
            (__bridge id)[DKWeatherMonitor thermalColorForCelsius:24.0].CGColor,
        ];
        self.thermalDotLayer.hidden = YES;
    } else {
        NSString *tempStr = [DKWeatherMonitor formattedTemperatureFromCelsius:s.currentTempC unit:self.tempUnit];
        NSString *cond = s.conditionName.length > 0 ? s.conditionName : @"";
        self.displayedPrimaryLine = (cond.length > 0)
            ? [NSString stringWithFormat:@"%@ · %@", tempStr, cond]
            : tempStr;

        NSString *city = DKWeatherShortCityName(s.cityName);
        if (s.precipitationProbability >= 35) {
            self.displayedSecondaryLine = [NSString stringWithFormat:@"%@ · %ld%% rain", city, (long)s.precipitationProbability];
            self.rainHighlighted = YES;
        } else {
            NSString *hiStr = [DKWeatherMonitor formattedTemperatureFromCelsius:s.highTempC unit:self.tempUnit];
            NSString *loStr = [DKWeatherMonitor formattedTemperatureFromCelsius:s.lowTempC unit:self.tempUnit];
            self.displayedSecondaryLine = [NSString stringWithFormat:@"%@ · H:%@ L:%@", city, hiStr, loStr];
            self.rainHighlighted = NO;
        }

        double lo = MIN(s.lowTempC, s.currentTempC);
        double hi = MAX(s.highTempC, s.currentTempC);
        double mid = (lo + hi) * 0.5;
        self.thermalBarLayer.colors = @[
            (__bridge id)[DKWeatherMonitor thermalColorForCelsius:lo].CGColor,
            (__bridge id)[DKWeatherMonitor thermalColorForCelsius:mid].CGColor,
            (__bridge id)[DKWeatherMonitor thermalColorForCelsius:hi].CGColor,
        ];
        self.thermalDotLayer.hidden = NO;
    }
    [self updateAppearanceColors];
}

- (NSAttributedString *)attributedPrimaryTextWithFontSize:(CGFloat)fontSize {
    NSFont *numFont = [NSFont monospacedDigitSystemFontOfSize:fontSize weight:NSFontWeightSemibold];
    NSFont *condFont = [NSFont systemFontOfSize:MAX(9.5, fontSize - 0.5) weight:NSFontWeightMedium];
    NSColor *primaryColor = self.darkAppearance
        ? [NSColor colorWithWhite:1.0 alpha:0.96]
        : [NSColor colorWithWhite:0.08 alpha:0.92];
    NSColor *condColor = self.darkAppearance
        ? [NSColor colorWithWhite:1.0 alpha:0.80]
        : [NSColor colorWithWhite:0.08 alpha:0.74];

    DKWeatherSnapshot *s = self.snapshot;
    if (!s) {
        return [[NSAttributedString alloc] initWithString:self.displayedPrimaryLine
                                               attributes:@{ NSFontAttributeName: numFont, NSForegroundColorAttributeName: primaryColor }];
    }

    NSString *tempStr = [DKWeatherMonitor formattedTemperatureFromCelsius:s.currentTempC unit:self.tempUnit];
    NSMutableAttributedString *attr = [[NSMutableAttributedString alloc] initWithString:tempStr
                                                                             attributes:@{
        NSFontAttributeName: numFont,
        NSForegroundColorAttributeName: primaryColor,
    }];
    if (s.conditionName.length > 0) {
        NSAttributedString *rest = [[NSAttributedString alloc] initWithString:[NSString stringWithFormat:@" · %@", s.conditionName]
                                                                   attributes:@{
            NSFontAttributeName: condFont,
            NSForegroundColorAttributeName: condColor,
        }];
        [attr appendAttributedString:rest];
    }
    return attr;
}

- (NSAttributedString *)attributedSecondaryText:(NSString *)text font:(NSFont *)subFont {
    NSColor *subColor;
    if (self.rainHighlighted) {
        subColor = self.darkAppearance
            ? [NSColor colorWithSRGBRed:0.42 green:0.82 blue:1.00 alpha:0.98]
            : [NSColor colorWithSRGBRed:0.04 green:0.46 blue:0.86 alpha:0.96];
    } else {
        subColor = self.darkAppearance
            ? [NSColor colorWithWhite:1.0 alpha:0.62]
            : [NSColor colorWithWhite:0.10 alpha:0.56];
    }
    return [[NSAttributedString alloc] initWithString:(text ?: @"")
                                           attributes:@{
        NSFontAttributeName: subFont,
        NSForegroundColorAttributeName: subColor,
    }];
}

- (void)applyStyledPrimaryTextWithFontSize:(CGFloat)fontSize {
    self.titleLayer.string = [self attributedPrimaryTextWithFontSize:fontSize];
}

- (CGFloat)preferredHorizontalWidthForTileSize:(CGFloat)effectiveTileSize
                                     tileInset:(CGFloat)inset
                                    standalone:(BOOL)standalone {
    CGFloat eff = MAX(32.0, effectiveTileSize);
    CGFloat pad = MAX(2.0, round(inset * 0.45));
    CGFloat boxH = eff + pad * 0.20;
    CGFloat titleFontSz = round(DKWeatherPillClamp(boxH * 0.205, 10.0, 12.5) * 2.0) * 0.5;
    CGFloat subFontSz = round(DKWeatherPillClamp(boxH * 0.17, 9.0, 10.5) * 2.0) * 0.5;
    NSFont *subFont = [NSFont monospacedDigitSystemFontOfSize:subFontSz weight:NSFontWeightMedium];

    CGFloat titleW = ceil([[self attributedPrimaryTextWithFontSize:titleFontSz] size].width);
    CGFloat subW = ceil([[self attributedSecondaryText:self.displayedSecondaryLine font:subFont] size].width);
    CGFloat neededTextW = MAX(titleW, subW) + 6.0;
    CGFloat rightMargin = MAX(11.0, round(inset * 1.10));

    if (standalone) {
        CGFloat icSz = floor(DKWeatherPillClamp(boxH - 4.0, 28.0, 56.0));
        CGFloat icX = 3.0;
        // 4.5pt left + 4.5pt right outer capsule inset guarantees clean separation between adjacent pills
        CGFloat totalW = 4.5 + icX + icSz + 4.0 + 9.0 + neededTextW + rightMargin + 4.5;
        CGFloat minW = MAX(eff * 3.10, 168.0);
        CGFloat maxW = MAX(eff * 4.55, 258.0);
        return DKWeatherPillClamp(ceil(totalW), minW, maxW);
    } else {
        // Attached extension slot beyond the live Weather app icon tile (leftInset=2.5, rightInset=4.5)
        CGFloat extW = 1.5 + 9.0 + neededTextW + rightMargin + 7.0;
        CGFloat minW = MAX(eff * 2.20, 122.0);
        CGFloat maxW = MAX(eff * 3.65, 208.0);
        return DKWeatherPillClamp(ceil(extW), minW, maxW);
    }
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

    if (self.rainHighlighted) {
        self.subtitleLayer.foregroundColor = self.darkAppearance
            ? [NSColor colorWithSRGBRed:0.42 green:0.82 blue:1.00 alpha:0.98].CGColor
            : [NSColor colorWithSRGBRed:0.04 green:0.46 blue:0.86 alpha:0.96].CGColor;
    } else {
        self.subtitleLayer.foregroundColor = self.darkAppearance
            ? [NSColor colorWithWhite:1.0 alpha:0.60].CGColor
            : [NSColor colorWithWhite:0.10 alpha:0.54].CGColor;
    }
    self.subtitleLayer.string = self.displayedSecondaryLine;
}

- (void)updateInteractionVisuals {
    [CATransaction begin];
    [CATransaction setAnimationDuration:0.14];
    self.hoverBackdropLayer.opacity = (self.hovered || self.pressed) ? 1.0f : 0.0f;
    self.contentLayer.opacity = self.pressed ? 0.84f : 1.0f;
    [CATransaction commit];
}

- (void)layoutForPillRect:(CGRect)pillRect
         weatherTileFrame:(CGRect)weatherTileRect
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

    CGFloat p = DKWeatherPillClamp(self.revealProgress, 0.0, 1.0);
    if (p <= 0.002 || pillRect.size.width < 12.0 || pillRect.size.height < 12.0) {
        self.opacity = 0.0f;
        self.hidden = YES;
        self.capsuleFrameInSuperlayer = CGRectZero;
        self.capsuleCornerRadius = 0.0;
        self.contentHitRectLocal = CGRectZero;
        return;
    }
    self.hidden = NO;
    self.opacity = (float)DKWeatherPillSmoothstep(0.02, 0.35, p);

    BOOL isHorizontal = (orientation == DKOrientationBottom);
    CGFloat pad = MAX(2.0, round(inset * 0.45));
    CGFloat vOut = pad * 0.10;
    CGRect box;
    if (isHorizontal) {
        CGFloat leftIn, rightIn;
        if (self.standaloneMode || CGRectIsEmpty(weatherTileRect)) {
            CGFloat edgeIn = MIN(4.5, pillRect.size.width * 0.12);
            leftIn = edgeIn;
            rightIn = edgeIn;
        } else {
            BOOL iconOnLeft = (CGRectGetMidX(weatherTileRect) <= CGRectGetMidX(pillRect));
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
        if (self.standaloneMode || CGRectIsEmpty(weatherTileRect)) {
            CGFloat edgeIn = MIN(4.5, pillRect.size.height * 0.12);
            botIn = edgeIn;
            topIn = edgeIn;
        } else {
            BOOL iconOnTop = (CGRectGetMidY(weatherTileRect) >= CGRectGetMidY(pillRect));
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
    CGFloat radius = round(MIN(minDim * 0.5, DKWeatherPillClamp(minDim * 0.28, 8.0, 18.0)));
    self.capsuleLayer.cornerRadius = radius;
    self.capsuleFrameInSuperlayer = box;
    self.capsuleCornerRadius = radius;

    self.contentLayer.frame = self.bounds;
    self.contentLayer.contentsScale = self.backingScale;
    CGFloat textReveal = DKWeatherPillSmoothstep(0.18, 0.78, p);
    self.titleLayer.opacity = (float)textReveal;
    self.subtitleLayer.opacity = (float)textReveal;
    self.thermalBarLayer.opacity = (float)textReveal;
    self.thermalDotLayer.opacity = (float)textReveal;

    CGFloat titleFontSz = round(DKWeatherPillClamp(minDim * 0.21, 9.0, 12.5) * 2.0) * 0.5;
    CGFloat subFontSz = round(DKWeatherPillClamp(minDim * 0.175, 8.0, 10.5) * 2.0) * 0.5;
    NSFont *subFont = [NSFont monospacedDigitSystemFontOfSize:subFontSz weight:NSFontWeightMedium];
    CGFloat titleH = ceil(titleFontSz * 1.34);
    CGFloat subH = ceil(subFontSz * 1.30);

    [self applyStyledPrimaryTextWithFontSize:titleFontSz];
    self.titleLayer.contentsScale = self.backingScale;
    self.subtitleLayer.contentsScale = self.backingScale;

    if (isHorizontal) {
        CGFloat regionStart = 8.0;
        if (!self.standaloneMode && !CGRectIsEmpty(weatherTileRect)) {
            CGRect localWeather = CGRectOffset(weatherTileRect, -box.origin.x, -box.origin.y);
            regionStart = CGRectGetMaxX(localWeather) + 4.0;
            self.standaloneIconLayer.hidden = YES;
        } else {
            // Match live Dock icon optical squircle size 1:1 (macOS icons carry ~9.76% canvas padding)
            CGFloat icSz = floor(MIN(56.0, MAX(14.0, box.size.height - 4.0)));
            CGFloat icX = 3.0;
            CGFloat icY = floor((box.size.height - icSz) * 0.5);
            self.standaloneIconLayer.hidden = NO;
            self.standaloneIconLayer.frame = CGRectMake(icX, icY, icSz, icSz);
            self.standaloneIconLayer.contentsScale = self.backingScale;
            uint32_t iconGen = DKIconAppearanceMonitor.sharedMonitor.changeCount;
            if (!self.hasLoadedStandaloneIcon ||
                self.lastIconAppearanceChangeCount != iconGen ||
                fabs(self.lastStandaloneIconScale - self.backingScale) > 0.01) {
                CGImageRef cg = DKWeatherCopyStyledAppIconCGImage(self.backingScale);
                if (cg) {
                    self.standaloneIconLayer.contents = (__bridge id)cg;
                    CGImageRelease(cg);
                }
                self.hasLoadedStandaloneIcon = YES;
                self.lastIconAppearanceChangeCount = iconGen;
                self.lastStandaloneIconScale = self.backingScale;
            }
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

        CGFloat textX = regionStart + 9.0;
        CGFloat textW = MAX(8.0, (regionStart + regionW) - textX);

        // Fit secondary line cleanly without awkwardly clipping city names at the trailing edge
        NSString *fittedSub = self.displayedSecondaryLine;
        if (self.snapshot) {
            NSAttributedString *fullAttr = [self attributedSecondaryText:fittedSub font:subFont];
            if (ceil(fullAttr.size.width) > textW) {
                NSString *shortCity = DKWeatherShortCityName(self.snapshot.cityName);
                NSString *hiStr = [DKWeatherMonitor formattedTemperatureFromCelsius:self.snapshot.highTempC unit:self.tempUnit];
                NSString *loStr = [DKWeatherMonitor formattedTemperatureFromCelsius:self.snapshot.lowTempC unit:self.tempUnit];
                NSString *compact = self.rainHighlighted
                    ? [NSString stringWithFormat:@"%@ · %ld%%", shortCity, (long)self.snapshot.precipitationProbability]
                    : [NSString stringWithFormat:@"%@ · %@/%@", shortCity, hiStr, loStr];
                if (ceil([[self attributedSecondaryText:compact font:subFont] size].width) <= textW) {
                    fittedSub = compact;
                } else {
                    fittedSub = shortCity;
                }
            }
        }
        self.subtitleLayer.string = [self attributedSecondaryText:fittedSub font:subFont];

        BOOL showTitle = (textW >= 20.0 && box.size.height >= 16.0);
        CGFloat stackGap = (box.size.height < 42.0) ? 1.0 : 2.0;
        CGFloat stackH = titleH + stackGap + subH;
        BOOL showSub = (showTitle && textW >= 24.0 && box.size.height >= 34.0 && stackH <= (box.size.height - 4.0));

        CGFloat targetBarH = showSub ? (stackH + 2.0) : (titleH + 2.0);
        CGFloat maxBarH = MAX(8.0, box.size.height - 8.0);
        CGFloat barH = MIN(MAX(10.0, targetBarH), maxBarH);
        CGFloat barY = floor((box.size.height - barH) * 0.5);
        CGFloat barX = regionStart + 1.5;
        self.thermalBarLayer.hidden = !showTitle;
        self.thermalBarLayer.frame = CGRectMake(barX, barY, 2.5, barH);
        self.thermalBarLayer.contentsScale = self.backingScale;

        if (self.snapshot && !self.thermalBarLayer.hidden) {
            double lo = MIN(self.snapshot.lowTempC, self.snapshot.currentTempC);
            double hi = MAX(self.snapshot.highTempC, self.snapshot.currentTempC);
            double frac = (hi - lo > 0.2) ? ((self.snapshot.currentTempC - lo) / (hi - lo)) : 0.5;
            frac = DKWeatherPillClamp(frac, 0.08, 0.92);
            CGFloat dotD = DKWeatherPillClamp(barH * 0.20, 3.0, 4.5);
            CGFloat dotCenterY = barY + barH * frac;
            self.thermalDotLayer.hidden = NO;
            self.thermalDotLayer.frame = CGRectMake(barX + 1.25 - dotD * 0.5, dotCenterY - dotD * 0.5, dotD, dotD);
            self.thermalDotLayer.contentsScale = self.backingScale;
        } else {
            self.thermalDotLayer.hidden = YES;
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
        self.thermalBarLayer.hidden = YES;
        self.thermalDotLayer.hidden = YES;
        CGFloat regionTop = (!self.standaloneMode && !CGRectIsEmpty(weatherTileRect))
            ? (CGRectGetMinY(CGRectOffset(weatherTileRect, -box.origin.x, -box.origin.y)) - 3.0)
            : (box.size.height - 8.0);
        CGFloat botMargin = MAX(5.0, round(inset * 0.85));
        CGFloat regionH = MAX(14.0, regionTop - botMargin);
        CGRect hitRect = self.standaloneMode
            ? self.bounds
            : CGRectMake(2.0, botMargin, MAX(12.0, box.size.width - 4.0), regionH);
        self.contentHitRectLocal = hitRect;
        self.hoverBackdropLayer.frame = self.bounds;
        self.hoverBackdropLayer.cornerRadius = radius;

        NSString *compactTemp = self.snapshot
            ? [DKWeatherMonitor formattedTemperatureFromCelsius:self.snapshot.currentTempC unit:self.tempUnit]
            : @"--°";
        NSFont *compactFont = [NSFont monospacedDigitSystemFontOfSize:titleFontSz weight:NSFontWeightSemibold];
        NSColor *ink = self.darkAppearance
            ? [NSColor colorWithWhite:1.0 alpha:0.95]
            : [NSColor colorWithWhite:0.08 alpha:0.90];
        self.titleLayer.string = [[NSAttributedString alloc] initWithString:compactTemp
                                                                 attributes:@{ NSFontAttributeName: compactFont, NSForegroundColorAttributeName: ink }];
        self.subtitleLayer.string = [self attributedSecondaryText:(self.snapshot.conditionName ?: @"Weather") font:subFont];

        CGFloat stackH = titleH + 2.0 + subH;
        BOOL showTitle = (regionH >= 16.0);
        BOOL showSub = (regionH >= MAX(32.0, stackH + 4.0));
        self.titleLayer.alignmentMode = kCAAlignmentCenter;
        self.subtitleLayer.alignmentMode = kCAAlignmentCenter;
        if (showSub) {
            CGFloat stackY = floor(botMargin + (regionH - stackH) * 0.5);
            self.titleLayer.frame = CGRectMake(4.0, stackY + subH + 2.0, MAX(10.0, box.size.width - 8.0), titleH);
            self.subtitleLayer.frame = CGRectMake(4.0, stackY, MAX(10.0, box.size.width - 8.0), subH);
        } else {
            CGFloat singleY = floor(botMargin + (regionH - titleH) * 0.5);
            self.titleLayer.frame = CGRectMake(4.0, singleY, MAX(10.0, box.size.width - 8.0), titleH);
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

@end
