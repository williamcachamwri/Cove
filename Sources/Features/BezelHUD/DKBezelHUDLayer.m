#import "DKBezelHUDLayer.h"
#import <CoreText/CoreText.h>
#import <math.h>

static const CGFloat kDKBezelEarFullWidth = 286.0;
static const CGFloat kDKBezelEarMinWidth = 212.0;
static const CGFloat kDKBezelEarFullHeight = 36.0;
static const CGFloat kDKDigitSlotWidth = 8.8;
static const CGFloat kDKDigitSlotHeight = 18.0;
static const double kDKDigitRollDuration = 0.24;

static NSDictionary<NSString *, id<CAAction>> *DKNoAnimActions(void) {
    static NSDictionary<NSString *, id<CAAction>> *dict = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        dict = @{
            @"bounds": NSNull.null,
            @"position": NSNull.null,
            @"frame": NSNull.null,
            @"opacity": NSNull.null,
            @"hidden": NSNull.null,
            @"transform": NSNull.null,
            @"sublayerTransform": NSNull.null,
            @"contents": NSNull.null,
            @"contentsScale": NSNull.null,
            @"backgroundColor": NSNull.null,
            @"borderColor": NSNull.null,
            @"cornerRadius": NSNull.null,
            @"path": NSNull.null,
            @"fillColor": NSNull.null,
            @"strokeColor": NSNull.null,
            @"strokeEnd": NSNull.null,
            @"lineWidth": NSNull.null,
            @"string": NSNull.null,
            @"foregroundColor": NSNull.null,
        };
    });
    return dict;
}

static CGFloat DKClampCG(CGFloat v, CGFloat lo, CGFloat hi) {
    if (isnan(v) || isinf(v)) return lo;
    return fmin(hi, fmax(lo, v));
}

static NSAttributedString *DKAttributedHUDText(NSString *text,
                                               NSFont *font,
                                               NSColor *color,
                                               NSTextAlignment align) {
    NSMutableParagraphStyle *ps = [[NSMutableParagraphStyle alloc] init];
    ps.alignment = align;
    ps.lineBreakMode = NSLineBreakByClipping;
    return [[NSAttributedString alloc] initWithString:(text ?: @"")
                                           attributes:@{
                                               NSFontAttributeName: font,
                                               NSForegroundColorAttributeName: color,
                                               NSParagraphStyleAttributeName: ps,
                                           }];
}

#pragma mark - Per-Digit Clipped Vertical Rolling Odometer Slot

@interface DKBezelDigitSlot : NSObject
@property (nonatomic, strong) CALayer *containerLayer;
@property (nonatomic, strong) CAGradientLayer *edgeFadeMask;
@property (nonatomic, strong) CATextLayer *currentTextLayer;
@property (nonatomic, strong) CATextLayer *outgoingTextLayer;
@property (nonatomic, copy) NSString *currentGlyph;
@property (nonatomic, copy) NSString *outgoingGlyph;
@property (nonatomic, assign) double rollProgress;   // 1.0 = settled, 0..1 = rolling
@property (nonatomic, assign) BOOL rollingUp;        // YES = old goes up (+Y), new rises from below (-Y -> 0)
@end

@implementation DKBezelDigitSlot

- (instancetype)init {
    self = [super init];
    if (self) {
        _currentGlyph = @"";
        _outgoingGlyph = @"";
        _rollProgress = 1.0;

        _containerLayer = [CALayer layer];
        _containerLayer.masksToBounds = YES;
        _containerLayer.actions = DKNoAnimActions();

        // Subtle top/bottom edge alpha mask gives digits the exact smooth roll-in/out softness
        _edgeFadeMask = [CAGradientLayer layer];
        _edgeFadeMask.colors = @[
            (__bridge id)[NSColor colorWithWhite:1.0 alpha:0.0].CGColor,
            (__bridge id)[NSColor colorWithWhite:1.0 alpha:1.0].CGColor,
            (__bridge id)[NSColor colorWithWhite:1.0 alpha:1.0].CGColor,
            (__bridge id)[NSColor colorWithWhite:1.0 alpha:0.0].CGColor,
        ];
        _edgeFadeMask.locations = @[@0.0, @0.16, @0.84, @1.0];
        _edgeFadeMask.startPoint = CGPointMake(0.5, 0.0);
        _edgeFadeMask.endPoint = CGPointMake(0.5, 1.0);
        _edgeFadeMask.actions = DKNoAnimActions();
        _containerLayer.mask = _edgeFadeMask;

        _outgoingTextLayer = [CATextLayer layer];
        _outgoingTextLayer.alignmentMode = kCAAlignmentCenter;
        _outgoingTextLayer.wrapped = NO;
        _outgoingTextLayer.truncationMode = kCATruncationNone;
        _outgoingTextLayer.opacity = 0.0f;
        _outgoingTextLayer.actions = DKNoAnimActions();

        _currentTextLayer = [CATextLayer layer];
        _currentTextLayer.alignmentMode = kCAAlignmentCenter;
        _currentTextLayer.wrapped = NO;
        _currentTextLayer.truncationMode = kCATruncationNone;
        _currentTextLayer.opacity = 1.0f;
        _currentTextLayer.actions = DKNoAnimActions();

        [_containerLayer addSublayer:_outgoingTextLayer];
        [_containerLayer addSublayer:_currentTextLayer];
    }
    return self;
}

@end

#pragma mark - DKBezelHUDLayer

@interface DKBezelHUDLayer ()
@property (nonatomic, assign, readwrite) DKSystemHUDKind currentKind;
@property (nonatomic, assign, readwrite) float targetValue;
@property (nonatomic, assign, readwrite) float displayedValue;
@property (nonatomic, assign, readwrite) BOOL muted;
@property (nonatomic, assign, readwrite) BOOL bluetoothOutput;
@property (nonatomic, assign, readwrite) NSInteger displayedPercent;
@property (nonatomic, assign, readwrite) CGFloat sunRotationRadians;
@property (nonatomic, assign, readwrite) CGRect progressTrackFrame;
@property (nonatomic, assign) CGFloat backingScale;

// Content wrapper (scales/fades softly with revealProgress)
@property (nonatomic, strong) CALayer *contentLayer;

// Icon container + specialized animated sublayers
@property (nonatomic, strong) CALayer *iconContainerLayer;

// Volume speaker + 3 independent acoustic wave arcs + mute slash + Bluetooth headphones
@property (nonatomic, strong) CALayer *volumeIconGroup;
@property (nonatomic, strong) CAShapeLayer *speakerConeLayer;
@property (nonatomic, strong) NSArray<CAShapeLayer *> *speakerWaveLayers;
@property (nonatomic, strong) CALayer *headphonesLayer;
@property (nonatomic, strong) CAShapeLayer *muteSlashLayer;

// Brightness 8-dot sun (core disc + smoothly rotating 8-dot ray ring)
@property (nonatomic, strong) CALayer *brightnessIconGroup;
@property (nonatomic, strong) CAShapeLayer *sunCoreLayer;
@property (nonatomic, strong) CALayer *sunRaysRotatingLayer;
@property (nonatomic, strong) NSArray<CAShapeLayer *> *sunDotLayers;

// Keyboard backlight icon
@property (nonatomic, strong) CALayer *backlightIconGroup;
@property (nonatomic, strong) CAShapeLayer *backlightBaseLayer;
@property (nonatomic, strong) NSArray<CAShapeLayer *> *backlightRayLayers;

// Title text
@property (nonatomic, strong) CATextLayer *titleLayer;
@property (nonatomic, copy) NSString *currentTitleText;

// Compact rounded capsule progress bar
@property (nonatomic, strong) CALayer *progressTrackLayer;
@property (nonatomic, strong) CALayer *progressFillLayer;

// 3-column Rolling Odometer digit counter (hundreds, tens, ones)
@property (nonatomic, strong) NSArray<DKBezelDigitSlot *> *digitSlots;
@property (nonatomic, assign) NSInteger targetPercent;
@property (nonatomic, assign) BOOL hasInitializedValue;

// 120Hz Physics & Animation state
@property (nonatomic, assign) double valueSpringPos;
@property (nonatomic, assign) double valueSpringVel;
@property (nonatomic, assign) double iconKickXPos;
@property (nonatomic, assign) double iconKickXVel;
@property (nonatomic, assign) double iconPulseScalePos;
@property (nonatomic, assign) double iconPulseScaleVel;
@property (nonatomic, assign) double muteSlashPos;
@property (nonatomic, assign) double muteSlashTarget;
@property (nonatomic, assign) double sunAnglePos;
@property (nonatomic, assign) double sunAngleVel;
@property (nonatomic, assign) double sunAngleTarget;
@property (nonatomic, assign) double limitBumpPos;
@property (nonatomic, assign) double limitBumpVel;
@property (nonatomic, assign) double barThicknessPos;   // 0 = normal 5.5pt, 1 = hover/drag 6.8pt
@property (nonatomic, assign) double titleFadePos;      // 0..1 crossfade on kind/mute title switch
@end

@implementation DKBezelHUDLayer {
    double _waveOpacityPos[3];
    double _waveScalePos[3];
    double _waveScaleVel[3];
}

+ (CGFloat)preferredEarWidthForDockWidth:(CGFloat)dockWidth {
    CGFloat maxAllowed = MAX(140.0, dockWidth - 76.0);
    return MIN(kDKBezelEarFullWidth, MAX(MIN(kDKBezelEarMinWidth, maxAllowed), MIN(kDKBezelEarFullWidth, maxAllowed)));
}

+ (CGFloat)preferredEarHeight {
    return kDKBezelEarFullHeight;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        self.masksToBounds = YES;
        self.actions = DKNoAnimActions();
        _backingScale = 2.0;
        _darkAppearance = YES;
        _currentKind = DKSystemHUDKindVolume;
        _currentTitleText = @"Volume";
        _iconPulseScalePos = 1.0;
        _titleFadePos = 1.0;

        _contentLayer = [CALayer layer];
        _contentLayer.actions = DKNoAnimActions();
        [self addSublayer:_contentLayer];

        [self buildIconLayers];
        [self buildTitleLayer];
        [self buildProgressBarLayers];
        [self buildDigitSlotLayers];
        [self updateIconPalette];
        [self updateProgressBarColors];
    }
    return self;
}

#pragma mark - Layer Construction

- (void)buildIconLayers {
    _iconContainerLayer = [CALayer layer];
    _iconContainerLayer.actions = DKNoAnimActions();
    [_contentLayer addSublayer:_iconContainerLayer];

    // 1. Volume icon group (18x18 coordinate system)
    _volumeIconGroup = [CALayer layer];
    _volumeIconGroup.actions = DKNoAnimActions();
    [_iconContainerLayer addSublayer:_volumeIconGroup];

    _speakerConeLayer = [CAShapeLayer layer];
    _speakerConeLayer.actions = DKNoAnimActions();
    // Crisp Apple-style rounded speaker silhouette in 18x18 (Y-up)
    CGMutablePathRef cone = CGPathCreateMutable();
    CGPathMoveToPoint(cone, NULL, 1.8, 6.6);
    CGPathAddLineToPoint(cone, NULL, 4.7, 6.6);
    CGPathAddLineToPoint(cone, NULL, 8.2, 3.6);
    CGPathAddQuadCurveToPoint(cone, NULL, 9.2, 2.9, 9.2, 4.0);
    CGPathAddLineToPoint(cone, NULL, 9.2, 14.0);
    CGPathAddQuadCurveToPoint(cone, NULL, 9.2, 15.1, 8.2, 14.4);
    CGPathAddLineToPoint(cone, NULL, 4.7, 11.4);
    CGPathAddLineToPoint(cone, NULL, 1.8, 11.4);
    CGPathAddQuadCurveToPoint(cone, NULL, 1.0, 11.4, 1.0, 10.6);
    CGPathAddLineToPoint(cone, NULL, 1.0, 7.4);
    CGPathAddQuadCurveToPoint(cone, NULL, 1.0, 6.6, 1.8, 6.6);
    CGPathCloseSubpath(cone);
    _speakerConeLayer.path = cone;
    CGPathRelease(cone);
    [_volumeIconGroup addSublayer:_speakerConeLayer];

    // 3 independent curved sound-wave arcs radiating from speaker aperture (9.4, 9.0)
    const CGFloat radii[3] = { 2.8, 5.1, 7.4 };
    const CGFloat halfAngles[3] = { 0.56, 0.70, 0.80 }; // radians (~32°, ~40°, ~46°)
    NSMutableArray<CAShapeLayer *> *waves = [NSMutableArray arrayWithCapacity:3];
    for (int i = 0; i < 3; ++i) {
        CAShapeLayer *w = [CAShapeLayer layer];
        w.frame = CGRectMake(0.0, 0.0, 18.0, 18.0);
        w.anchorPoint = CGPointMake(9.4 / 18.0, 0.5);
        w.position = CGPointMake(9.4, 9.0);
        w.fillColor = nil;
        w.lineWidth = 1.6;
        w.lineCap = kCALineCapRound;
        w.actions = DKNoAnimActions();
        CGMutablePathRef wp = CGPathCreateMutable();
        CGPathAddArc(wp, NULL, 9.4, 9.0, radii[i], -halfAngles[i], halfAngles[i], false);
        w.path = wp;
        CGPathRelease(wp);
        [_volumeIconGroup addSublayer:w];
        [waves addObject:w];
        _waveOpacityPos[i] = 1.0;
        _waveScalePos[i] = 1.0;
        _waveScaleVel[i] = 0.0;
    }
    _speakerWaveLayers = waves;

    _headphonesLayer = [CALayer layer];
    _headphonesLayer.contentsGravity = kCAGravityResizeAspect;
    _headphonesLayer.hidden = YES;
    _headphonesLayer.actions = DKNoAnimActions();
    [_volumeIconGroup addSublayer:_headphonesLayer];

    _muteSlashLayer = [CAShapeLayer layer];
    _muteSlashLayer.fillColor = nil;
    _muteSlashLayer.lineWidth = 1.75;
    _muteSlashLayer.lineCap = kCALineCapRound;
    _muteSlashLayer.strokeStart = 0.0;
    _muteSlashLayer.strokeEnd = 0.0;
    _muteSlashLayer.actions = DKNoAnimActions();
    CGMutablePathRef sp = CGPathCreateMutable();
    CGPathMoveToPoint(sp, NULL, 2.2, 15.6);
    CGPathAddLineToPoint(sp, NULL, 15.8, 2.4);
    _muteSlashLayer.path = sp;
    CGPathRelease(sp);
    [_volumeIconGroup addSublayer:_muteSlashLayer];

    // 2. Brightness icon group — 1:1 minimalist dotted-ray sun matching reference Image 2!
    _brightnessIconGroup = [CALayer layer];
    _brightnessIconGroup.hidden = YES;
    _brightnessIconGroup.actions = DKNoAnimActions();
    [_iconContainerLayer addSublayer:_brightnessIconGroup];

    _sunCoreLayer = [CAShapeLayer layer];
    _sunCoreLayer.actions = DKNoAnimActions();
    CGPathRef corePath = CGPathCreateWithEllipseInRect(CGRectMake(5.5, 5.5, 7.0, 7.0), NULL);
    _sunCoreLayer.path = corePath;
    CGPathRelease(corePath);
    [_brightnessIconGroup addSublayer:_sunCoreLayer];

    _sunRaysRotatingLayer = [CALayer layer];
    _sunRaysRotatingLayer.frame = CGRectMake(0.0, 0.0, 18.0, 18.0);
    _sunRaysRotatingLayer.position = CGPointMake(9.0, 9.0);
    _sunRaysRotatingLayer.actions = DKNoAnimActions();
    [_brightnessIconGroup addSublayer:_sunRaysRotatingLayer];

    NSMutableArray<CAShapeLayer *> *dots = [NSMutableArray arrayWithCapacity:8];
    CGPathRef dotPath = CGPathCreateWithEllipseInRect(CGRectMake(-1.05, -1.05, 2.1, 2.1), NULL);
    for (int i = 0; i < 8; ++i) {
        CAShapeLayer *dot = [CAShapeLayer layer];
        dot.path = dotPath;
        dot.actions = DKNoAnimActions();
        [_sunRaysRotatingLayer addSublayer:dot];
        [dots addObject:dot];
    }
    CGPathRelease(dotPath);
    _sunDotLayers = dots;

    // 3. Keyboard backlight icon group
    _backlightIconGroup = [CALayer layer];
    _backlightIconGroup.hidden = YES;
    _backlightIconGroup.actions = DKNoAnimActions();
    [_iconContainerLayer addSublayer:_backlightIconGroup];

    _backlightBaseLayer = [CAShapeLayer layer];
    _backlightBaseLayer.fillColor = nil;
    _backlightBaseLayer.lineWidth = 1.65;
    _backlightBaseLayer.lineCap = kCALineCapRound;
    _backlightBaseLayer.actions = DKNoAnimActions();
    CGMutablePathRef bp = CGPathCreateMutable();
    CGPathMoveToPoint(bp, NULL, 2.5, 4.8);
    CGPathAddLineToPoint(bp, NULL, 15.5, 4.8);
    CGPathMoveToPoint(bp, NULL, 6.2, 4.8);
    CGPathAddArc(bp, NULL, 9.0, 4.8, 2.8, M_PI, 0.0, true);
    _backlightBaseLayer.path = bp;
    CGPathRelease(bp);
    [_backlightIconGroup addSublayer:_backlightBaseLayer];

    const CGFloat kbAngles[5] = { 0.45, 0.98, M_PI_2, M_PI - 0.98, M_PI - 0.45 };
    NSMutableArray<CAShapeLayer *> *kbRays = [NSMutableArray arrayWithCapacity:5];
    for (int i = 0; i < 5; ++i) {
        CAShapeLayer *r = [CAShapeLayer layer];
        r.fillColor = nil;
        r.lineWidth = 1.5;
        r.lineCap = kCALineCapRound;
        r.actions = DKNoAnimActions();
        CGFloat a = kbAngles[i];
        CGMutablePathRef rp = CGPathCreateMutable();
        CGPathMoveToPoint(rp, NULL, 9.0 + cos(a) * 5.2, 4.8 + sin(a) * 5.2);
        CGPathAddLineToPoint(rp, NULL, 9.0 + cos(a) * 7.8, 4.8 + sin(a) * 7.8);
        r.path = rp;
        CGPathRelease(rp);
        [_backlightIconGroup addSublayer:r];
        [kbRays addObject:r];
    }
    _backlightRayLayers = kbRays;
}

- (void)buildTitleLayer {
    _titleLayer = [CATextLayer layer];
    _titleLayer.alignmentMode = kCAAlignmentLeft;
    _titleLayer.wrapped = NO;
    _titleLayer.truncationMode = kCATruncationEnd;
    _titleLayer.actions = DKNoAnimActions();
    [_contentLayer addSublayer:_titleLayer];
}

- (void)buildProgressBarLayers {
    _progressTrackLayer = [CALayer layer];
    _progressTrackLayer.cornerCurve = kCACornerCurveContinuous;
    _progressTrackLayer.masksToBounds = YES;
    _progressTrackLayer.actions = DKNoAnimActions();
    [_contentLayer addSublayer:_progressTrackLayer];

    _progressFillLayer = [CALayer layer];
    _progressFillLayer.cornerCurve = kCACornerCurveContinuous;
    _progressFillLayer.actions = DKNoAnimActions();
    [_progressTrackLayer addSublayer:_progressFillLayer];
}

- (void)buildDigitSlotLayers {
    NSMutableArray<DKBezelDigitSlot *> *slots = [NSMutableArray arrayWithCapacity:3];
    for (int i = 0; i < 3; ++i) {
        DKBezelDigitSlot *slot = [[DKBezelDigitSlot alloc] init];
        [_contentLayer addSublayer:slot.containerLayer];
        [slots addObject:slot];
    }
    _digitSlots = slots;
}

#pragma mark - Color & Symbol Styling

- (NSColor *)primaryForegroundColor {
    return self.darkAppearance
        ? [NSColor colorWithWhite:1.0 alpha:0.94]
        : [NSColor colorWithWhite:0.06 alpha:0.90];
}

- (NSColor *)numericForegroundColor {
    return self.darkAppearance
        ? [NSColor colorWithWhite:1.0 alpha:0.80]
        : [NSColor colorWithWhite:0.08 alpha:0.76];
}

- (void)updateHeadphonesGlyph {
    NSImage *img = [NSImage imageWithSystemSymbolName:@"headphones" accessibilityDescription:nil];
    if (!img) return;
    NSImageSymbolConfiguration *cfg = [NSImageSymbolConfiguration configurationWithPointSize:14.0 weight:NSFontWeightSemibold];
    img = [img imageWithSymbolConfiguration:cfg] ?: img;
    CGFloat sc = MAX(1.0, self.backingScale);
    NSSize sz = NSMakeSize(18.0, 18.0);
    NSImage *tinted = [NSImage imageWithSize:sz flipped:NO drawingHandler:^BOOL(NSRect dst) {
        NSRect iconRect = NSInsetRect(dst, 1.0, 1.0);
        [img drawInRect:iconRect fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1.0];
        [[self primaryForegroundColor] setFill];
        NSRectFillUsingOperation(dst, NSCompositingOperationSourceIn);
        return YES;
    }];
    CGImageRef cg = [tinted CGImageForProposedRect:NULL context:nil hints:@{ NSImageHintCTM: [NSAffineTransform transform] }];
    self.headphonesLayer.contents = (__bridge id)cg;
    self.headphonesLayer.contentsScale = sc;
}

- (void)updateIconPalette {
    CGColorRef fg = self.primaryForegroundColor.CGColor;
    self.speakerConeLayer.fillColor = fg;
    for (CAShapeLayer *w in self.speakerWaveLayers) {
        w.strokeColor = fg;
    }
    self.muteSlashLayer.strokeColor = fg;
    self.sunCoreLayer.fillColor = fg;
    for (CAShapeLayer *dot in self.sunDotLayers) {
        dot.fillColor = fg;
    }
    self.backlightBaseLayer.strokeColor = fg;
    for (CAShapeLayer *r in self.backlightRayLayers) {
        r.strokeColor = fg;
    }
    [self updateHeadphonesGlyph];
    [self updateTitleAttributedString];
    [self refreshDigitAttributedStrings];
}

- (void)updateProgressBarColors {
    self.progressTrackLayer.backgroundColor = self.darkAppearance
        ? [NSColor colorWithWhite:1.0 alpha:0.17].CGColor
        : [NSColor colorWithWhite:0.0 alpha:0.13].CGColor;

    NSColor *fill = nil;
    if (self.currentKind == DKSystemHUDKindVolume) {
        fill = self.muted
            ? [NSColor colorWithSRGBRed:0.56 green:0.59 blue:0.63 alpha:0.65]
            : [NSColor colorWithSRGBRed:0.46 green:0.78 blue:0.49 alpha:1.0]; // Exact sage-mint green (Image 1)
    } else if (self.currentKind == DKSystemHUDKindBrightness) {
        fill = [NSColor colorWithSRGBRed:0.96 green:0.80 blue:0.34 alpha:1.0]; // Exact warm luminous amber (Image 2)
    } else {
        fill = self.darkAppearance
            ? [NSColor colorWithSRGBRed:0.86 green:0.92 blue:1.00 alpha:0.96]
            : [NSColor colorWithSRGBRed:0.22 green:0.48 blue:0.94 alpha:0.95];
    }
    self.progressFillLayer.backgroundColor = fill.CGColor;
}

- (void)updateTitleAttributedString {
    NSFont *font = [NSFont systemFontOfSize:13.5 weight:NSFontWeightSemibold];
    NSColor *color = (self.currentKind == DKSystemHUDKindVolume && self.muted)
        ? (self.darkAppearance ? [NSColor colorWithWhite:1.0 alpha:0.64] : [NSColor colorWithWhite:0.10 alpha:0.58])
        : self.primaryForegroundColor;
    self.titleLayer.string = DKAttributedHUDText(self.currentTitleText, font, color, NSTextAlignmentLeft);
}

- (void)refreshDigitAttributedStrings {
    NSFont *font = [NSFont monospacedDigitSystemFontOfSize:13.0 weight:NSFontWeightBold];
    NSColor *color = (self.currentKind == DKSystemHUDKindVolume && self.muted)
        ? (self.darkAppearance ? [NSColor colorWithWhite:1.0 alpha:0.45] : [NSColor colorWithWhite:0.10 alpha:0.45])
        : self.numericForegroundColor;
    for (DKBezelDigitSlot *slot in self.digitSlots) {
        slot.currentTextLayer.string = DKAttributedHUDText(slot.currentGlyph, font, color, NSTextAlignmentCenter);
        slot.outgoingTextLayer.string = DKAttributedHUDText(slot.outgoingGlyph, font, color, NSTextAlignmentCenter);
    }
}

#pragma mark - Deterministic Inspection Helpers

- (NSString *)displayedTitle {
    return self.currentTitleText ?: @"";
}

- (NSString *)displayedNumericString {
    NSMutableString *s = [NSMutableString stringWithCapacity:3];
    for (DKBezelDigitSlot *slot in self.digitSlots) {
        if (slot.currentGlyph.length > 0) [s appendString:slot.currentGlyph];
    }
    return (s.length > 0) ? s : @"0";
}

- (BOOL)isRollingDigits {
    for (DKBezelDigitSlot *slot in self.digitSlots) {
        if (slot.rollProgress < 0.999) return YES;
    }
    return NO;
}

#pragma mark - Event Ingestion & Rolling Digit Transitions

- (void)setTargetNumericPercent:(NSInteger)percent
                     direction:(NSInteger)direction
                      animated:(BOOL)animated {
    NSInteger clamped = MAX(0, MIN(100, percent));
    NSInteger prev = self.targetPercent;
    self.targetPercent = clamped;
    self.displayedPercent = clamped;

    NSString *newStr = [NSString stringWithFormat:@"%ld", (long)clamped];
    NSString *glyphs[3] = { @"", @"", @"" };
    NSUInteger len = newStr.length;
    for (NSUInteger i = 0; i < len && i < 3; ++i) {
        NSUInteger slotIdx = 3 - len + i;
        glyphs[slotIdx] = [newStr substringWithRange:NSMakeRange(i, 1)];
    }

    BOOL rollUp = (clamped > prev) || (clamped == prev && direction >= 0);
    BOOL reduceMotion = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
    BOOL doRoll = animated && self.hasInitializedValue && !reduceMotion;

    for (NSUInteger i = 0; i < 3; ++i) {
        DKBezelDigitSlot *slot = self.digitSlots[i];
        NSString *nextGlyph = glyphs[i];
        if (![slot.currentGlyph isEqualToString:nextGlyph]) {
            if (doRoll) {
                slot.outgoingGlyph = slot.currentGlyph;
                slot.currentGlyph = nextGlyph;
                slot.rollingUp = rollUp;
                slot.rollProgress = 0.0;
            } else {
                slot.outgoingGlyph = @"";
                slot.currentGlyph = nextGlyph;
                slot.rollProgress = 1.0;
            }
        }
    }
    [self refreshDigitAttributedStrings];
}

- (void)applyEvent:(DKSystemHUDEvent *)event animated:(BOOL)animated {
    if (!event) return;
    BOOL kindChanged = (!self.hasInitializedValue || self.currentKind != event.kind);
    float prevTarget = self.targetValue;
    BOOL prevMuted = self.muted;

    self.currentKind = event.kind;
    self.muted = (event.kind == DKSystemHUDKindVolume) ? event.muted : NO;
    self.bluetoothOutput = (event.kind == DKSystemHUDKindVolume) ? event.bluetoothOutput : NO;
    self.targetValue = (self.muted && event.kind == DKSystemHUDKindVolume) ? 0.0f : (float)DKClampCG(event.value, 0.0, 1.0);

    NSString *nextTitle = @"Volume";
    if (event.kind == DKSystemHUDKindVolume) {
        nextTitle = self.muted ? NSLocalizedString(@"Muted", nil) : NSLocalizedString(@"Volume", nil);
    } else if (event.kind == DKSystemHUDKindBrightness) {
        nextTitle = NSLocalizedString(@"Brightness", nil);
    } else {
        nextTitle = NSLocalizedString(@"Backlight", nil);
    }
    if (![self.currentTitleText isEqualToString:nextTitle]) {
        self.currentTitleText = nextTitle;
        self.titleFadePos = animated ? 0.25 : 1.0;
        [self updateTitleAttributedString];
    }

    // Show matching icon group
    self.volumeIconGroup.hidden = (event.kind != DKSystemHUDKindVolume);
    self.brightnessIconGroup.hidden = (event.kind != DKSystemHUDKindBrightness);
    self.backlightIconGroup.hidden = (event.kind != DKSystemHUDKindKeyboardBacklight);
    self.speakerConeLayer.hidden = self.bluetoothOutput;
    for (CAShapeLayer *w in self.speakerWaveLayers) {
        w.hidden = self.bluetoothOutput;
    }
    self.headphonesLayer.hidden = !self.bluetoothOutput;

    NSInteger pct = (NSInteger)llround((double)self.targetValue * 100.0);
    NSInteger dir = event.direction;
    if (dir == 0 && self.hasInitializedValue && !kindChanged) {
        if (self.targetValue > prevTarget + 0.002f) dir = 1;
        else if (self.targetValue < prevTarget - 0.002f) dir = -1;
    }

    BOOL shouldAnimateRoll = animated && !kindChanged;
    [self setTargetNumericPercent:pct direction:dir animated:shouldAnimateRoll];

    BOOL reduceMotion = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
    if (!animated || kindChanged || reduceMotion) {
        self.valueSpringPos = (double)self.targetValue;
        self.valueSpringVel = 0.0;
        self.displayedValue = self.targetValue;
        self.muteSlashTarget = self.muted ? 1.0 : 0.0;
        self.muteSlashPos = self.muteSlashTarget;
        self.sunAngleTarget = -(double)self.targetValue * (2.0 * M_PI / 3.0);
        self.sunAnglePos = self.sunAngleTarget;
        self.sunAngleVel = 0.0;
        self.sunRotationRadians = (CGFloat)self.sunAnglePos;
        const float thresholds[3] = { 0.01f, 0.33f, 0.66f };
        for (int i = 0; i < 3; ++i) {
            BOOL on = (!self.muted && self.targetValue > thresholds[i]);
            _waveOpacityPos[i] = on ? 1.0 : 0.0;
            _waveScalePos[i] = on ? 1.0 : 0.55;
            _waveScaleVel[i] = 0.0;
        }
    } else {
        // Trigger crisp physical impulses matching 1:1 macOS / Atoll Volume & Brightness feedback!
        self.muteSlashTarget = self.muted ? 1.0 : 0.0;
        self.sunAngleTarget = -(double)self.targetValue * (2.0 * M_PI / 3.0);

        if (event.kind == DKSystemHUDKindVolume) {
            if (self.muted != prevMuted) {
                self.iconKickXVel += self.muted ? -24.0 : 28.0;
                self.iconPulseScaleVel += self.muted ? -1.4 : 2.2;
            } else if (dir > 0) {
                self.iconKickXVel += 34.0;
                self.iconPulseScaleVel += 1.9;
            } else if (dir < 0) {
                self.iconKickXVel -= 26.0;
                self.iconPulseScaleVel -= 1.3;
            }
            const float thresholds[3] = { 0.01f, 0.33f, 0.66f };
            for (int i = 0; i < 3; ++i) {
                BOOL wasOn = (!prevMuted && prevTarget > thresholds[i]);
                BOOL nowOn = (!self.muted && self.targetValue > thresholds[i]);
                if (nowOn && !wasOn) {
                    _waveScaleVel[i] += 5.2; // Fresh acoustic ripple outward
                } else if (nowOn && dir > 0) {
                    _waveScaleVel[i] += 1.6 + 0.5 * (double)i;
                }
            }
        } else if (event.kind == DKSystemHUDKindBrightness) {
            self.iconPulseScaleVel += (dir >= 0) ? 2.1 : -1.4;
        } else {
            self.iconPulseScaleVel += (dir >= 0) ? 1.8 : -1.2;
        }

        if (event.limitBump) {
            self.limitBumpVel += (dir >= 0) ? 58.0 : -58.0;
        }
    }

    self.hasInitializedValue = YES;
    [self updateProgressBarColors];
    [self applyVisualTransforms];
}

#pragma mark - 120Hz Physics & Visual Tick

- (BOOL)tickVisualsWithDeltaSeconds:(double)dt {
    if (dt < 0.001) dt = 1.0 / 120.0;
    if (dt > 0.05) dt = 0.05;

    BOOL active = NO;
    double subDt = dt / 4.0;

    // 1. Progress fill spring
    if (fabs(self.valueSpringPos - (double)self.targetValue) > 0.0006 || fabs(self.valueSpringVel) > 0.002) {
        for (int s = 0; s < 4; ++s) {
            double f = -340.0 * (self.valueSpringPos - (double)self.targetValue) - 31.0 * self.valueSpringVel;
            self.valueSpringVel += f * subDt;
            self.valueSpringPos += self.valueSpringVel * subDt;
        }
        self.valueSpringPos = DKClampCG(self.valueSpringPos, 0.0, 1.0);
        if (fabs(self.valueSpringPos - (double)self.targetValue) < 0.0008 && fabs(self.valueSpringVel) < 0.003) {
            self.valueSpringPos = (double)self.targetValue;
            self.valueSpringVel = 0.0;
        } else {
            active = YES;
        }
        self.displayedValue = (float)self.valueSpringPos;
    }

    // 2. Icon horizontal acoustic kick spring (target = 0)
    if (fabs(self.iconKickXPos) > 0.02 || fabs(self.iconKickXVel) > 0.05) {
        for (int s = 0; s < 4; ++s) {
            double f = -420.0 * self.iconKickXPos - 26.0 * self.iconKickXVel;
            self.iconKickXVel += f * subDt;
            self.iconKickXPos += self.iconKickXVel * subDt;
        }
        self.iconKickXPos = DKClampCG(self.iconKickXPos, -3.2, 3.2);
        if (fabs(self.iconKickXPos) < 0.02 && fabs(self.iconKickXVel) < 0.05) {
            self.iconKickXPos = 0.0;
            self.iconKickXVel = 0.0;
        } else {
            active = YES;
        }
    }

    // 3. Icon elastic pulse scale spring (target = 1.0)
    if (fabs(self.iconPulseScalePos - 1.0) > 0.002 || fabs(self.iconPulseScaleVel) > 0.01) {
        for (int s = 0; s < 4; ++s) {
            double f = -380.0 * (self.iconPulseScalePos - 1.0) - 24.0 * self.iconPulseScaleVel;
            self.iconPulseScaleVel += f * subDt;
            self.iconPulseScalePos += self.iconPulseScaleVel * subDt;
        }
        self.iconPulseScalePos = DKClampCG(self.iconPulseScalePos, 0.84, 1.18);
        if (fabs(self.iconPulseScalePos - 1.0) < 0.002 && fabs(self.iconPulseScaleVel) < 0.01) {
            self.iconPulseScalePos = 1.0;
            self.iconPulseScaleVel = 0.0;
        } else {
            active = YES;
        }
    }

    // 4. Speaker 3-wave independent opacity & radial ripple springs
    const float thresholds[3] = { 0.01f, 0.33f, 0.66f };
    for (int i = 0; i < 3; ++i) {
        BOOL on = (!self.muted && self.targetValue > thresholds[i]);
        double targetOp = on ? 1.0 : 0.0;
        double targetSc = on ? 1.0 : 0.55;
        if (fabs(_waveOpacityPos[i] - targetOp) > 0.005) {
            double rate = on ? 14.0 : 18.0;
            _waveOpacityPos[i] += (targetOp - _waveOpacityPos[i]) * fmin(1.0, dt * rate);
            if (fabs(_waveOpacityPos[i] - targetOp) < 0.008) _waveOpacityPos[i] = targetOp;
            else active = YES;
        }
        if (fabs(_waveScalePos[i] - targetSc) > 0.003 || fabs(_waveScaleVel[i]) > 0.01) {
            for (int s = 0; s < 4; ++s) {
                double f = -360.0 * (_waveScalePos[i] - targetSc) - 22.0 * _waveScaleVel[i];
                _waveScaleVel[i] += f * subDt;
                _waveScalePos[i] += _waveScaleVel[i] * subDt;
            }
            _waveScalePos[i] = DKClampCG(_waveScalePos[i], 0.45, 1.32);
            if (fabs(_waveScalePos[i] - targetSc) < 0.003 && fabs(_waveScaleVel[i]) < 0.01) {
                _waveScalePos[i] = targetSc;
                _waveScaleVel[i] = 0.0;
            } else {
                active = YES;
            }
        }
    }

    // 5. Mute slash draw-on transition
    if (fabs(self.muteSlashPos - self.muteSlashTarget) > 0.005) {
        self.muteSlashPos += (self.muteSlashTarget - self.muteSlashPos) * fmin(1.0, dt * 16.0);
        if (fabs(self.muteSlashPos - self.muteSlashTarget) < 0.008) {
            self.muteSlashPos = self.muteSlashTarget;
        } else {
            active = YES;
        }
    }

    // 6. Sun dotted-ray smooth rotation spring
    if (fabs(self.sunAnglePos - self.sunAngleTarget) > 0.002 || fabs(self.sunAngleVel) > 0.005) {
        for (int s = 0; s < 4; ++s) {
            double f = -260.0 * (self.sunAnglePos - self.sunAngleTarget) - 26.0 * self.sunAngleVel;
            self.sunAngleVel += f * subDt;
            self.sunAnglePos += self.sunAngleVel * subDt;
        }
        if (fabs(self.sunAnglePos - self.sunAngleTarget) < 0.002 && fabs(self.sunAngleVel) < 0.005) {
            self.sunAnglePos = self.sunAngleTarget;
            self.sunAngleVel = 0.0;
        } else {
            active = YES;
        }
        self.sunRotationRadians = (CGFloat)self.sunAnglePos;
    }

    // 7. Elastic limit bump spring (target = 0)
    if (fabs(self.limitBumpPos) > 0.02 || fabs(self.limitBumpVel) > 0.05) {
        for (int s = 0; s < 4; ++s) {
            double f = -440.0 * self.limitBumpPos - 26.0 * self.limitBumpVel;
            self.limitBumpVel += f * subDt;
            self.limitBumpPos += self.limitBumpVel * subDt;
        }
        self.limitBumpPos = DKClampCG(self.limitBumpPos, -4.5, 4.5);
        if (fabs(self.limitBumpPos) < 0.02 && fabs(self.limitBumpVel) < 0.05) {
            self.limitBumpPos = 0.0;
            self.limitBumpVel = 0.0;
        } else {
            active = YES;
        }
    }

    // 8. Bar interactive thickness ease
    double targetThick = self.barInteractiveActive ? 1.0 : 0.0;
    if (fabs(self.barThicknessPos - targetThick) > 0.005) {
        self.barThicknessPos += (targetThick - self.barThicknessPos) * fmin(1.0, dt * 16.0);
        if (fabs(self.barThicknessPos - targetThick) < 0.008) self.barThicknessPos = targetThick;
        else active = YES;
    }

    // 9. Title fade-in settle
    if (self.titleFadePos < 0.995) {
        self.titleFadePos = fmin(1.0, self.titleFadePos + dt * 5.2);
        if (self.titleFadePos < 0.995) active = YES;
    }

    // 10. Per-digit vertical odometer roll progress
    for (DKBezelDigitSlot *slot in self.digitSlots) {
        if (slot.rollProgress < 1.0) {
            slot.rollProgress = fmin(1.0, slot.rollProgress + dt / kDKDigitRollDuration);
            if (slot.rollProgress < 1.0) {
                active = YES;
            } else {
                slot.outgoingGlyph = @"";
                slot.outgoingTextLayer.opacity = 0.0f;
            }
        }
    }

    [self applyVisualTransforms];
    return active;
}

#pragma mark - Layout & Visual Transform Application

- (void)applyVisualTransforms {
    // Speaker icon & 3 waves
    float speakerAlpha = (self.currentKind == DKSystemHUDKindVolume && self.muted) ? 0.58f : 1.0f;
    self.speakerConeLayer.opacity = speakerAlpha;
    self.headphonesLayer.opacity = speakerAlpha;
    for (int i = 0; i < 3; ++i) {
        CAShapeLayer *w = self.speakerWaveLayers[(NSUInteger)i];
        w.opacity = (float)DKClampCG(_waveOpacityPos[i], 0.0, 1.0);
        CGFloat sc = (CGFloat)_waveScalePos[i];
        w.transform = CATransform3DMakeScale(sc, sc, 1.0);
    }
    self.muteSlashLayer.strokeEnd = (CGFloat)DKClampCG(self.muteSlashPos, 0.0, 1.0);
    self.muteSlashLayer.opacity = (self.muteSlashPos > 0.01) ? 1.0f : 0.0f;

    // Brightness dotted-ray sun (smooth rotation + subtle breathing ray orbit)
    CGFloat orbitR = 5.9 + 1.05 * (CGFloat)DKClampCG(self.valueSpringPos, 0.0, 1.0);
    for (int i = 0; i < 8; ++i) {
        CGFloat a = (CGFloat)i * (M_PI / 4.0);
        CAShapeLayer *dot = self.sunDotLayers[(NSUInteger)i];
        dot.position = CGPointMake(9.0 + cos(a) * orbitR, 9.0 + sin(a) * orbitR);
        dot.opacity = (float)(0.58 + 0.42 * DKClampCG(self.valueSpringPos, 0.0, 1.0));
    }
    self.sunRaysRotatingLayer.transform = CATransform3DMakeRotation((CGFloat)self.sunAnglePos, 0.0, 0.0, 1.0);
    CGFloat sunScale = (CGFloat)(0.92 + 0.12 * DKClampCG(self.valueSpringPos, 0.0, 1.0));
    self.brightnessIconGroup.transform = CATransform3DMakeScale(sunScale, sunScale, 1.0);

    // Keyboard backlight rays intensity
    for (int i = 0; i < 5; ++i) {
        CAShapeLayer *r = self.backlightRayLayers[(NSUInteger)i];
        r.opacity = (float)(0.25 + 0.75 * DKClampCG(self.valueSpringPos, 0.0, 1.0));
    }

    // Combined icon impulse transform (horizontal kick + scale pulse)
    CATransform3D iconT = CATransform3DMakeTranslation((CGFloat)self.iconKickXPos, 0.0, 0.0);
    iconT = CATransform3DScale(iconT, (CGFloat)self.iconPulseScalePos, (CGFloat)self.iconPulseScalePos, 1.0);
    self.iconContainerLayer.transform = iconT;

    // Title opacity
    self.titleLayer.opacity = (float)DKClampCG(self.titleFadePos, 0.0, 1.0);

    // Compact rounded capsule progress bar + elastic limit bump
    CGRect tr = self.progressTrackFrame;
    if (tr.size.width > 4.0) {
        CGFloat barH = 5.2 + 1.2 * (CGFloat)self.barThicknessPos;
        CGFloat barY = floor(CGRectGetMidY(tr) - barH * 0.5);
        CGFloat bumpX = (CGFloat)self.limitBumpPos;
        CGRect liveTrack = CGRectMake(tr.origin.x + bumpX * 0.45, barY, tr.size.width, barH);
        self.progressTrackLayer.frame = liveTrack;
        self.progressTrackLayer.cornerRadius = barH * 0.5;

        CGFloat frac = (CGFloat)DKClampCG(self.valueSpringPos, 0.0, 1.0);
        CGFloat fillW = (frac > 0.002) ? MAX(barH, round(liveTrack.size.width * frac)) : 0.0;
        fillW = MIN(liveTrack.size.width, fillW);
        self.progressFillLayer.frame = CGRectMake(0.0, 0.0, fillW, barH);
        self.progressFillLayer.cornerRadius = barH * 0.5;
        self.progressFillLayer.opacity = (frac > 0.002) ? 1.0f : 0.0f;
    }

    // Per-digit vertical rolling odometer offsets & edge fades
    for (DKBezelDigitSlot *slot in self.digitSlots) {
        CGFloat slotH = slot.containerLayer.bounds.size.height;
        CGFloat slotW = slot.containerLayer.bounds.size.width;
        if (slotH < 2.0 || slotW < 2.0) continue;

        double p = DKClampCG(slot.rollProgress, 0.0, 1.0);
        // Smooth cubic ease-out
        double eased = 1.0 - pow(1.0 - p, 3.0);
        CGFloat travel = 13.0;
        CGFloat dirSign = slot.rollingUp ? 1.0 : -1.0;

        // Current (incoming) digit rolls from -dirSign * travel -> 0
        CGFloat curY = (CGFloat)((1.0 - eased) * (-dirSign * travel));
        CGFloat curScale = (CGFloat)(0.86 + 0.14 * eased);
        slot.currentTextLayer.frame = CGRectMake(0.0, floor((slotH - 16.0) * 0.5) + curY, slotW, 16.0);
        slot.currentTextLayer.opacity = (float)((slot.currentGlyph.length > 0) ? eased : 0.0);
        slot.currentTextLayer.transform = CATransform3DMakeScale(curScale, curScale, 1.0);

        if (p < 0.999 && slot.outgoingGlyph.length > 0) {
            CGFloat outY = (CGFloat)(eased * (dirSign * travel));
            CGFloat outScale = (CGFloat)(1.0 - 0.14 * eased);
            slot.outgoingTextLayer.frame = CGRectMake(0.0, floor((slotH - 16.0) * 0.5) + outY, slotW, 16.0);
            slot.outgoingTextLayer.opacity = (float)(1.0 - eased);
            slot.outgoingTextLayer.transform = CATransform3DMakeScale(outScale, outScale, 1.0);
        } else {
            slot.outgoingTextLayer.opacity = 0.0f;
        }
    }
}

- (void)layoutForEarRect:(CGRect)earRect
          darkAppearance:(BOOL)darkAppearance
                   scale:(CGFloat)backingScale {
    CGFloat sc = (backingScale > 0.0) ? backingScale : 2.0;
    BOOL appearanceChanged = (self.darkAppearance != darkAppearance) || (fabs(self.backingScale - sc) > 0.01);
    self.darkAppearance = darkAppearance;
    self.backingScale = sc;

    CGFloat rev = DKClampCG(self.revealProgress, 0.0, 1.0);
    if (rev <= 0.01 || earRect.size.width < 40.0 || earRect.size.height < 6.0) {
        self.hidden = YES;
        self.frame = earRect;
        return;
    }

    self.hidden = NO;
    self.frame = earRect;
    self.contentsScale = sc;

    // Content fades in smoothly once ear clears ~28% height so text never clips awkwardly while emerging
    CGFloat contentAlpha = DKClampCG((rev - 0.22) / 0.62, 0.0, 1.0);
    CGFloat contentLift = (1.0 - contentAlpha) * -5.0;
    CGFloat contentScale = 0.95 + 0.05 * contentAlpha;
    self.contentLayer.frame = CGRectMake(0.0, 0.0, earRect.size.width, earRect.size.height);
    self.contentLayer.opacity = (float)contentAlpha;
    CATransform3D ct = CATransform3DMakeTranslation(0.0, contentLift, 0.0);
    ct = CATransform3DScale(ct, contentScale, contentScale, 1.0);
    self.contentLayer.transform = ct;

    CGFloat W = earRect.size.width;
    CGFloat H = earRect.size.height;
    CGFloat midY = floor(H * 0.5) - 0.5;
    CGFloat sidePad = (W >= 256.0) ? 17.0 : 12.0;

    // Left: 18x18 animated icon
    CGFloat iconSide = 18.0;
    CGRect iconRect = CGRectMake(sidePad, floor(midY - iconSide * 0.5), iconSide, iconSide);
    self.iconContainerLayer.frame = iconRect;
    self.volumeIconGroup.frame = CGRectMake(0.0, 0.0, iconSide, iconSide);
    self.speakerConeLayer.frame = CGRectMake(0.0, 0.0, iconSide, iconSide);
    self.speakerConeLayer.contentsScale = sc;
    for (CAShapeLayer *w in self.speakerWaveLayers) {
        w.contentsScale = sc;
    }
    self.headphonesLayer.frame = CGRectMake(0.0, 0.0, iconSide, iconSide);
    self.headphonesLayer.contentsScale = sc;
    self.muteSlashLayer.frame = CGRectMake(0.0, 0.0, iconSide, iconSide);
    self.muteSlashLayer.contentsScale = sc;

    self.brightnessIconGroup.frame = CGRectMake(0.0, 0.0, iconSide, iconSide);
    self.sunCoreLayer.frame = CGRectMake(0.0, 0.0, iconSide, iconSide);
    self.sunCoreLayer.contentsScale = sc;
    for (CAShapeLayer *dot in self.sunDotLayers) {
        dot.contentsScale = sc;
    }

    self.backlightIconGroup.frame = CGRectMake(0.0, 0.0, iconSide, iconSide);
    self.backlightBaseLayer.frame = CGRectMake(0.0, 0.0, iconSide, iconSide);
    self.backlightBaseLayer.contentsScale = sc;
    for (CAShapeLayer *r in self.backlightRayLayers) {
        r.contentsScale = sc;
    }

    // Right: 3-column Rolling Odometer counter (right-aligned)
    CGFloat digitsTotalW = kDKDigitSlotWidth * 3.0;
    CGFloat digitsRight = W - sidePad;
    CGFloat digitsLeft = digitsRight - digitsTotalW;
    for (NSUInteger i = 0; i < 3; ++i) {
        DKBezelDigitSlot *slot = self.digitSlots[i];
        CGRect sr = CGRectMake(digitsLeft + (CGFloat)i * kDKDigitSlotWidth,
                               floor(midY - kDKDigitSlotHeight * 0.5),
                               kDKDigitSlotWidth,
                               kDKDigitSlotHeight);
        slot.containerLayer.frame = sr;
        slot.edgeFadeMask.frame = slot.containerLayer.bounds;
        slot.currentTextLayer.contentsScale = sc;
        slot.outgoingTextLayer.contentsScale = sc;
    }

    // Compact rounded capsule progress bar left of the digits (matches Image 1 & 2!)
    CGFloat barGapToDigits = (W >= 256.0) ? 7.0 : 6.0;
    CGFloat barW = (W >= 256.0) ? 48.0 : MAX(34.0, floor(W * 0.18));
    CGFloat barX = digitsLeft - barGapToDigits - barW;
    self.progressTrackFrame = CGRectMake(barX, floor(midY - 2.6), barW, 5.2);

    // Label between icon and progress bar
    CGFloat titleX = CGRectGetMaxX(iconRect) + 10.0;
    CGFloat titleW = MAX(32.0, barX - titleX - 10.0);
    self.titleLayer.frame = CGRectMake(titleX, floor(midY - 8.5), titleW, 17.5);
    self.titleLayer.contentsScale = sc;

    if (appearanceChanged) {
        [self updateIconPalette];
        [self updateProgressBarColors];
    }
    [self applyVisualTransforms];
}

#pragma mark - Interactive Scrub Bar Hit Testing

- (BOOL)containsProgressBarLocalPoint:(CGPoint)localPt {
    if (self.hidden || self.revealProgress < 0.45) return NO;
    CGRect tr = self.progressTrackFrame;
    if (tr.size.width < 8.0) return NO;
    CGRect generousHit = CGRectInset(tr, -8.0, -12.0);
    return CGRectContainsPoint(generousHit, localPt);
}

- (float)progressFractionAtLocalPoint:(CGPoint)localPt {
    CGRect tr = self.progressTrackFrame;
    if (tr.size.width <= 1.0) return self.targetValue;
    CGFloat raw = (localPt.x - tr.origin.x) / tr.size.width;
    return (float)DKClampCG(raw, 0.0, 1.0);
}

@end
