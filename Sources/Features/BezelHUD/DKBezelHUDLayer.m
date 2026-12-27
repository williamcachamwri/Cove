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
@property (nonatomic, assign, readwrite) BOOL activeFlag;
@property (nonatomic, strong, readwrite, nullable) NSURL *currentActionFileURL;
@property (nonatomic, assign, readwrite) NSInteger displayedPercent;
@property (nonatomic, assign, readwrite) CGFloat sunRotationRadians;
@property (nonatomic, assign, readwrite) CGFloat sunRayLength;
@property (nonatomic, assign, readwrite) CGRect progressTrackFrame;
@property (nonatomic, assign, readwrite) CGRect actionPillFrame;
@property (nonatomic, assign) CGFloat backingScale;
@property (nonatomic, assign) BOOL showNumericControls;
@property (nonatomic, assign) BOOL actionPillInteractive;
@property (nonatomic, assign) CGFloat lastBuiltSunRayLen;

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

// Brightness 8-ray elongating sun (core disc + rotating 8-ray ring: sun.min dots <-> sun.max rays 1:1 Atoll!)
@property (nonatomic, strong) CALayer *brightnessIconGroup;
@property (nonatomic, strong) CAShapeLayer *sunCoreLayer;
@property (nonatomic, strong) CALayer *sunRaysRotatingLayer;
@property (nonatomic, strong) NSArray<CAShapeLayer *> *sunRayLayers;

// Keyboard backlight icon
@property (nonatomic, strong) CALayer *backlightIconGroup;
@property (nonatomic, strong) CAShapeLayer *backlightBaseLayer;
@property (nonatomic, strong) NSArray<CAShapeLayer *> *backlightRayLayers;

// System Event / Live Activity symbol icon + Mic orange dot + Download circular progress ring
@property (nonatomic, strong) CALayer *eventIconGroup;
@property (nonatomic, strong) CALayer *eventSymbolLayer;
@property (nonatomic, strong) CALayer *micLiveDotLayer;
@property (nonatomic, strong) CAShapeLayer *downloadRingTrackLayer;
@property (nonatomic, strong) CAShapeLayer *downloadRingFillLayer;
@property (nonatomic, copy) NSString *currentEventSymbolName;
@property (nonatomic, strong, nullable) NSColor *currentEventSymbolTint;

// Right-side badge / interactive action pill ("VI", "ON", "Connected", "Mute", "Drop Shelf")
@property (nonatomic, strong) CALayer *badgePillLayer;
@property (nonatomic, strong) CATextLayer *badgeTextLayer;
@property (nonatomic, copy) NSString *currentBadgeText;

// Title text
@property (nonatomic, strong) CATextLayer *titleLayer;
@property (nonatomic, copy) NSString *currentTitleText;

@property (nonatomic, strong) CAShapeLayer *ruler;
@property (nonatomic, strong) CALayer *pointerMark;
@property (nonatomic, strong) CALayer *pendingRange;
@property (nonatomic) CGFloat pointerFraction;
@property (nonatomic) CGFloat titleWidth;
@property (nonatomic) CGSize badgeSize;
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
        _currentBadgeText = @"";
        _currentEventSymbolName = @"";
        _showNumericControls = YES;
        _lastBuiltSunRayLen = -1.0;
        _iconPulseScalePos = 1.0;
        _titleFadePos = 1.0;

        _contentLayer = [CALayer layer];
        _contentLayer.actions = DKNoAnimActions();
        [self addSublayer:_contentLayer];

        [self buildIconLayers];
        [self buildTitleLayer];
        [self buildProgressBarLayers];
        [self buildDigitSlotLayers];
        [self buildBadgePillLayer];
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

    // 2. Brightness icon group — 1:1 Atoll elongating 8-ray sun (sun.min crisp dots -> sun.max radiating rays!)
    _brightnessIconGroup = [CALayer layer];
    _brightnessIconGroup.hidden = YES;
    _brightnessIconGroup.actions = DKNoAnimActions();
    [_iconContainerLayer addSublayer:_brightnessIconGroup];

    _sunCoreLayer = [CAShapeLayer layer];
    _sunCoreLayer.frame = CGRectMake(0.0, 0.0, 18.0, 18.0);
    _sunCoreLayer.anchorPoint = CGPointMake(0.5, 0.5);
    _sunCoreLayer.position = CGPointMake(9.0, 9.0);
    _sunCoreLayer.actions = DKNoAnimActions();
    CGPathRef corePath = CGPathCreateWithEllipseInRect(CGRectMake(5.75, 5.75, 6.5, 6.5), NULL);
    _sunCoreLayer.path = corePath;
    CGPathRelease(corePath);
    [_brightnessIconGroup addSublayer:_sunCoreLayer];

    _sunRaysRotatingLayer = [CALayer layer];
    _sunRaysRotatingLayer.frame = CGRectMake(0.0, 0.0, 18.0, 18.0);
    _sunRaysRotatingLayer.position = CGPointMake(9.0, 9.0);
    _sunRaysRotatingLayer.actions = DKNoAnimActions();
    [_brightnessIconGroup addSublayer:_sunRaysRotatingLayer];

    NSMutableArray<CAShapeLayer *> *rays = [NSMutableArray arrayWithCapacity:8];
    for (int i = 0; i < 8; ++i) {
        CAShapeLayer *ray = [CAShapeLayer layer];
        ray.frame = CGRectMake(0.0, 0.0, 18.0, 18.0);
        ray.fillColor = nil;
        ray.lineWidth = 1.90;
        ray.lineCap = kCALineCapRound;
        ray.actions = DKNoAnimActions();
        [_sunRaysRotatingLayer addSublayer:ray];
        [rays addObject:ray];
    }
    _sunRayLayers = rays;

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

    // 4. Unified System Event & Live Activity icon group (SF Symbol + Mic orange dot + Download ring)
    _eventIconGroup = [CALayer layer];
    _eventIconGroup.hidden = YES;
    _eventIconGroup.actions = DKNoAnimActions();
    [_iconContainerLayer addSublayer:_eventIconGroup];

    _downloadRingTrackLayer = [CAShapeLayer layer];
    _downloadRingTrackLayer.frame = CGRectMake(0.0, 0.0, 18.0, 18.0);
    _downloadRingTrackLayer.fillColor = nil;
    _downloadRingTrackLayer.lineWidth = 1.8;
    _downloadRingTrackLayer.hidden = YES;
    _downloadRingTrackLayer.actions = DKNoAnimActions();
    CGMutablePathRef ringPath = CGPathCreateMutable();
    CGPathAddArc(ringPath, NULL, 9.0, 9.0, 7.4, M_PI_2, M_PI_2 - 2.0 * M_PI, true);
    _downloadRingTrackLayer.path = ringPath;
    [_eventIconGroup addSublayer:_downloadRingTrackLayer];

    _downloadRingFillLayer = [CAShapeLayer layer];
    _downloadRingFillLayer.frame = CGRectMake(0.0, 0.0, 18.0, 18.0);
    _downloadRingFillLayer.fillColor = nil;
    _downloadRingFillLayer.lineWidth = 1.85;
    _downloadRingFillLayer.lineCap = kCALineCapRound;
    _downloadRingFillLayer.strokeStart = 0.0;
    _downloadRingFillLayer.strokeEnd = 0.0;
    _downloadRingFillLayer.hidden = YES;
    _downloadRingFillLayer.actions = DKNoAnimActions();
    _downloadRingFillLayer.path = ringPath;
    CGPathRelease(ringPath);
    [_eventIconGroup addSublayer:_downloadRingFillLayer];

    _eventSymbolLayer = [CALayer layer];
    _eventSymbolLayer.contentsGravity = kCAGravityResizeAspect;
    _eventSymbolLayer.actions = DKNoAnimActions();
    [_eventIconGroup addSublayer:_eventSymbolLayer];

    _micLiveDotLayer = [CALayer layer];
    _micLiveDotLayer.cornerRadius = 2.5;
    _micLiveDotLayer.backgroundColor = [NSColor colorWithSRGBRed:1.0 green:0.62 blue:0.04 alpha:1.0].CGColor;
    _micLiveDotLayer.hidden = YES;
    _micLiveDotLayer.actions = DKNoAnimActions();
    [_eventIconGroup addSublayer:_micLiveDotLayer];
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
    _pendingRange = [CALayer layer];
    _pendingRange.actions = DKNoAnimActions();
    _pendingRange.opacity = 0.42;
    [_progressTrackLayer addSublayer:_pendingRange];
    [_progressTrackLayer addSublayer:_progressFillLayer];

    _ruler = [CAShapeLayer layer];
    _ruler.actions = DKNoAnimActions();
    _ruler.lineCap = kCALineCapRound;
    _ruler.fillColor = nil;
    [_contentLayer addSublayer:_ruler];
    _pointerMark = [CALayer layer];
    _pointerMark.actions = DKNoAnimActions();
    _pointerMark.cornerRadius = 1;
    [_contentLayer addSublayer:_pointerMark];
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

- (void)buildBadgePillLayer {
    _badgePillLayer = [CALayer layer];
    _badgePillLayer.cornerRadius = 7.0;
    _badgePillLayer.cornerCurve = kCACornerCurveContinuous;
    _badgePillLayer.hidden = YES;
    _badgePillLayer.actions = DKNoAnimActions();
    [_contentLayer addSublayer:_badgePillLayer];

    _badgeTextLayer = [CATextLayer layer];
    _badgeTextLayer.alignmentMode = kCAAlignmentCenter;
    _badgeTextLayer.wrapped = NO;
    _badgeTextLayer.truncationMode = kCATruncationNone;
    _badgeTextLayer.actions = DKNoAnimActions();
    [_badgePillLayer addSublayer:_badgeTextLayer];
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

static CGImageRef _Nullable DKRenderCrispSymbolCGImage(NSImage *img, NSColor *tint, CGFloat boxSidePt, CGFloat insetPt, CGFloat scale) {
    if (!img || !tint || boxSidePt <= 1.0) return NULL;
    CGFloat sc = MAX(2.0, scale);
    NSInteger px = (NSInteger)ceil(boxSidePt * sc);
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
                                                                    pixelsWide:px
                                                                    pixelsHigh:px
                                                                 bitsPerSample:8
                                                               samplesPerPixel:4
                                                                      hasAlpha:YES
                                                                      isPlanar:NO
                                                                colorSpaceName:NSCalibratedRGBColorSpace
                                                                   bytesPerRow:0
                                                                  bitsPerPixel:0];
    if (!rep) return NULL;
    rep.size = NSMakeSize(boxSidePt, boxSidePt);

    NSGraphicsContext *ctx = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
    if (!ctx) return NULL;
    [NSGraphicsContext saveGraphicsState];
    NSGraphicsContext.currentContext = ctx;
    ctx.imageInterpolation = NSImageInterpolationHigh;

    CGFloat maxSide = MAX(2.0, boxSidePt - 2.0 * insetPt);
    NSSize nat = img.size;
    CGFloat drawW = maxSide;
    CGFloat drawH = maxSide;
    if (nat.width > 0.1 && nat.height > 0.1) {
        CGFloat fit = MIN(maxSide / nat.width, maxSide / nat.height);
        drawW = nat.width * fit;
        drawH = nat.height * fit;
    }
    NSRect dst = NSMakeRect((boxSidePt - drawW) * 0.5, (boxSidePt - drawH) * 0.5, drawW, drawH);
    [img drawInRect:dst fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1.0];
    [tint setFill];
    NSRectFillUsingOperation(NSMakeRect(0.0, 0.0, boxSidePt, boxSidePt), NSCompositingOperationSourceIn);

    [NSGraphicsContext restoreGraphicsState];
    return rep.CGImage;
}

- (void)updateHeadphonesGlyph {
    NSImage *img = [NSImage imageWithSystemSymbolName:@"headphones" accessibilityDescription:nil];
    if (!img) return;
    NSImageSymbolConfiguration *cfg = [NSImageSymbolConfiguration configurationWithPointSize:14.0 weight:NSFontWeightSemibold];
    img = [img imageWithSymbolConfiguration:cfg] ?: img;
    CGFloat sc = MAX(2.0, self.backingScale);
    CGImageRef cg = DKRenderCrispSymbolCGImage(img, self.primaryForegroundColor, 18.0, 1.0, sc);
    self.headphonesLayer.contents = (__bridge id)cg;
    self.headphonesLayer.contentsScale = sc;
}

- (void)updateEventSymbolGlyph {
    if (self.currentEventSymbolName.length == 0) {
        self.eventSymbolLayer.contents = nil;
        return;
    }
    NSImage *img = [NSImage imageWithSystemSymbolName:self.currentEventSymbolName accessibilityDescription:nil];
    if (!img && [self.currentEventSymbolName isEqualToString:@"airpodspro"]) {
        img = [NSImage imageWithSystemSymbolName:@"headphones" accessibilityDescription:nil];
    }
    if (!img) return;
    BOOL insideRing = (self.currentKind == DKSystemHUDKindDownloadActivity && !self.activeFlag);
    CGFloat ptSz = insideRing ? 9.5 : 14.0;
    NSImageSymbolConfiguration *cfg = [NSImageSymbolConfiguration configurationWithPointSize:ptSz weight:NSFontWeightSemibold];
    img = [img imageWithSymbolConfiguration:cfg] ?: img;
    NSColor *tint = self.currentEventSymbolTint ?: self.primaryForegroundColor;
    CGFloat sc = MAX(2.0, self.backingScale);
    CGFloat inset = insideRing ? 4.2 : 1.0;
    CGImageRef cg = DKRenderCrispSymbolCGImage(img, tint, 18.0, inset, sc);
    self.eventSymbolLayer.contents = (__bridge id)cg;
    self.eventSymbolLayer.contentsScale = sc;
}

- (void)updateBadgePillStyling {
    if (self.currentBadgeText.length == 0) {
        self.badgePillLayer.hidden = YES;
        return;
    }
    self.badgePillLayer.hidden = NO;
    NSColor *bg = nil;
    NSColor *fg = self.primaryForegroundColor;
    BOOL hover = self.actionPillInteractive && self.actionPillHovered;

    if (self.currentKind == DKSystemHUDKindMicActivity) {
        if (self.muted) {
            bg = [NSColor colorWithSRGBRed:1.0 green:0.27 blue:0.23 alpha:(hover ? 0.42 : 0.28)];
            fg = [NSColor colorWithSRGBRed:1.0 green:0.54 blue:0.50 alpha:1.0];
        } else {
            bg = [NSColor colorWithSRGBRed:1.0 green:0.62 blue:0.04 alpha:(hover ? 0.36 : 0.22)];
            fg = self.darkAppearance
                ? [NSColor colorWithSRGBRed:1.0 green:0.78 blue:0.34 alpha:1.0]
                : [NSColor colorWithSRGBRed:0.74 green:0.42 blue:0.0 alpha:1.0];
        }
    } else if (self.currentKind == DKSystemHUDKindDownloadActivity && self.activeFlag) {
        bg = [NSColor colorWithSRGBRed:0.20 green:0.78 blue:0.35 alpha:(hover ? 0.38 : 0.22)];
        fg = self.darkAppearance
            ? [NSColor colorWithSRGBRed:0.52 green:0.95 blue:0.62 alpha:1.0]
            : [NSColor colorWithSRGBRed:0.08 green:0.52 blue:0.20 alpha:1.0];
    } else if (self.currentKind == DKSystemHUDKindCapsLock && self.activeFlag) {
        bg = [NSColor colorWithSRGBRed:0.24 green:0.60 blue:1.0 alpha:0.28];
        fg = self.darkAppearance
            ? [NSColor colorWithSRGBRed:0.64 green:0.84 blue:1.0 alpha:1.0]
            : [NSColor colorWithSRGBRed:0.05 green:0.36 blue:0.82 alpha:1.0];
    } else {
        bg = self.darkAppearance
            ? [NSColor colorWithWhite:1.0 alpha:(hover ? 0.24 : 0.15)]
            : [NSColor colorWithWhite:0.0 alpha:(hover ? 0.16 : 0.09)];
        fg = self.darkAppearance
            ? [NSColor colorWithWhite:1.0 alpha:0.92]
            : [NSColor colorWithWhite:0.08 alpha:0.86];
    }
    self.badgePillLayer.backgroundColor = bg.CGColor;
    self.badgePillLayer.borderWidth = hover ? 0.75 : 0.5;
    self.badgePillLayer.borderColor = (self.darkAppearance
        ? [NSColor colorWithWhite:1.0 alpha:(hover ? 0.32 : 0.16)]
        : [NSColor colorWithWhite:0.0 alpha:(hover ? 0.18 : 0.10)]).CGColor;

    NSFont *font = [NSFont systemFontOfSize:11.0 weight:NSFontWeightSemibold];
    self.badgeTextLayer.string = DKAttributedHUDText(self.currentBadgeText, font, fg, NSTextAlignmentCenter);
}

- (void)updateIconPalette {
    CGColorRef fg = self.primaryForegroundColor.CGColor;
    self.speakerConeLayer.fillColor = fg;
    for (CAShapeLayer *w in self.speakerWaveLayers) {
        w.strokeColor = fg;
    }
    self.muteSlashLayer.strokeColor = fg;
    self.sunCoreLayer.fillColor = fg;
    for (CAShapeLayer *ray in self.sunRayLayers) {
        ray.strokeColor = fg;
    }
    self.backlightBaseLayer.strokeColor = fg;
    for (CAShapeLayer *r in self.backlightRayLayers) {
        r.strokeColor = fg;
    }
    self.downloadRingTrackLayer.strokeColor = (self.darkAppearance
        ? [NSColor colorWithWhite:1.0 alpha:0.20]
        : [NSColor colorWithWhite:0.0 alpha:0.15]).CGColor;
    self.downloadRingFillLayer.strokeColor = [NSColor colorWithSRGBRed:0.26 green:0.68 blue:1.0 alpha:1.0].CGColor;
    [self updateHeadphonesGlyph];
    [self updateEventSymbolGlyph];
    [self updateBadgePillStyling];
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
    } else if (self.currentKind == DKSystemHUDKindBattery) {
        if (self.activeFlag) {
            fill = [NSColor colorWithSRGBRed:0.22 green:0.82 blue:0.42 alpha:1.0]; // Emerald MagSafe charging
        } else if (self.targetValue <= 0.105f) {
            fill = [NSColor colorWithSRGBRed:1.0 green:0.27 blue:0.23 alpha:1.0]; // Critical red
        } else if (self.targetValue <= 0.205f) {
            fill = [NSColor colorWithSRGBRed:0.98 green:0.76 blue:0.24 alpha:1.0]; // Low battery amber
        } else {
            fill = [NSColor colorWithSRGBRed:0.46 green:0.78 blue:0.49 alpha:1.0];
        }
    } else if (self.currentKind == DKSystemHUDKindBluetooth) {
        fill = (self.targetValue <= 0.205f)
            ? [NSColor colorWithSRGBRed:0.98 green:0.76 blue:0.24 alpha:1.0]
            : [NSColor colorWithSRGBRed:0.34 green:0.72 blue:1.0 alpha:1.0];
    } else if (self.currentKind == DKSystemHUDKindDownloadActivity ||
               self.currentKind == DKSystemHUDKindCustomActivity) {
        fill = self.activeFlag
            ? [NSColor colorWithSRGBRed:0.22 green:0.82 blue:0.42 alpha:1.0]
            : [NSColor colorWithSRGBRed:0.26 green:0.68 blue:1.0 alpha:1.0];
    } else {
        fill = self.darkAppearance
            ? [NSColor colorWithSRGBRed:0.86 green:0.92 blue:1.00 alpha:0.96]
            : [NSColor colorWithSRGBRed:0.22 green:0.48 blue:0.94 alpha:0.95];
    }
    self.progressFillLayer.backgroundColor = fill.CGColor;
    self.pendingRange.backgroundColor = fill.CGColor;
    self.ruler.strokeColor = self.primaryForegroundColor.CGColor;
    self.pointerMark.backgroundColor = self.primaryForegroundColor.CGColor;
    self.pointerMark.borderWidth = 0.5;
    self.pointerMark.borderColor = (self.darkAppearance ? NSColor.blackColor : NSColor.whiteColor).CGColor;
}

- (void)updateTitleAttributedString {
    NSFont *font = [NSFont systemFontOfSize:13 weight:NSFontWeightMedium];
    NSColor *color = (self.currentKind == DKSystemHUDKindVolume && self.muted)
        ? (self.darkAppearance ? [NSColor colorWithWhite:1.0 alpha:0.64] : [NSColor colorWithWhite:0.10 alpha:0.58])
        : self.primaryForegroundColor;
    self.titleWidth = ceil([self.currentTitleText sizeWithAttributes:@{NSFontAttributeName: font}].width);
    self.titleLayer.string = DKAttributedHUDText(self.currentTitleText, font, color, NSTextAlignmentLeft);
}

- (void)refreshDigitAttributedStrings {
    NSFont *font = [NSFont monospacedDigitSystemFontOfSize:13.0 weight:NSFontWeightSemibold];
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

- (NSString *)displayedBadgeText {
    return self.currentBadgeText ?: @"";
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
    self.muted = (event.kind == DKSystemHUDKindVolume || event.kind == DKSystemHUDKindMicActivity) ? event.muted : NO;
    self.bluetoothOutput = (event.kind == DKSystemHUDKindVolume || event.kind == DKSystemHUDKindBluetooth) ? event.bluetoothOutput : NO;
    self.activeFlag = event.activeFlag;
    self.currentActionFileURL = event.actionFileURL;
    self.targetValue = (self.muted && event.kind == DKSystemHUDKindVolume) ? 0.0f : (float)DKClampCG(event.value, 0.0, 1.0);

    BOOL isHardwareSlider = (event.kind == DKSystemHUDKindVolume ||
                             event.kind == DKSystemHUDKindBrightness ||
                             event.kind == DKSystemHUDKindKeyboardBacklight);
    BOOL wantNumeric = isHardwareSlider || event.hasNumericValue;
    if (event.kind == DKSystemHUDKindDownloadActivity && event.activeFlag) {
        wantNumeric = NO; // Completed download replaces bar with clickable "Drop Shelf" action pill!
    }
    self.showNumericControls = wantNumeric;

    NSString *nextTitle = event.titleText;
    if (nextTitle.length == 0) {
        switch (event.kind) {
            case DKSystemHUDKindVolume:
                nextTitle = self.muted ? NSLocalizedString(@"Muted", nil) : NSLocalizedString(@"Volume", nil);
                break;
            case DKSystemHUDKindBrightness:
                nextTitle = NSLocalizedString(@"Brightness", nil);
                break;
            case DKSystemHUDKindKeyboardBacklight:
                nextTitle = NSLocalizedString(@"Backlight", nil);
                break;
            case DKSystemHUDKindInputSource:
                nextTitle = NSLocalizedString(@"Input", nil);
                break;
            case DKSystemHUDKindCapsLock:
                nextTitle = NSLocalizedString(@"Caps Lock", nil);
                break;
            case DKSystemHUDKindBluetooth:
                nextTitle = NSLocalizedString(@"Bluetooth", nil);
                break;
            case DKSystemHUDKindBattery:
                nextTitle = event.activeFlag ? NSLocalizedString(@"Charging", nil) : NSLocalizedString(@"Battery", nil);
                break;
            case DKSystemHUDKindMicActivity:
                nextTitle = self.muted ? NSLocalizedString(@"Mic Muted", nil) : NSLocalizedString(@"Mic Active", nil);
                break;
            case DKSystemHUDKindDownloadActivity:
                nextTitle = event.activeFlag ? NSLocalizedString(@"Downloaded", nil) : NSLocalizedString(@"Downloading", nil);
                break;
            case DKSystemHUDKindCustomActivity:
                nextTitle = NSLocalizedString(@"Activity", nil);
                break;
        }
    }
    if (![self.currentTitleText isEqualToString:nextTitle]) {
        self.currentTitleText = nextTitle;
        self.titleFadePos = animated ? 0.25 : 1.0;
        [self updateTitleAttributedString];
    }

    // Configure right-side badge / clickable action pill
    NSString *nextBadge = @"";
    BOOL pillInteractive = NO;
    if (!wantNumeric) {
        if (event.subtitleBadge.length > 0) {
            nextBadge = event.subtitleBadge;
        } else if (event.kind == DKSystemHUDKindCapsLock) {
            nextBadge = event.activeFlag ? @"ON" : @"OFF";
        } else if (event.kind == DKSystemHUDKindBluetooth) {
            nextBadge = event.activeFlag ? NSLocalizedString(@"Connected", nil) : NSLocalizedString(@"Disconnected", nil);
        } else if (event.kind == DKSystemHUDKindMicActivity) {
            nextBadge = self.muted ? NSLocalizedString(@"Unmute", nil) : NSLocalizedString(@"Mute", nil);
        } else if (event.kind == DKSystemHUDKindDownloadActivity && event.activeFlag) {
            nextBadge = NSLocalizedString(@"Drop Shelf", nil);
        }
        pillInteractive = (event.kind == DKSystemHUDKindMicActivity) ||
                          (event.kind == DKSystemHUDKindDownloadActivity && event.activeFlag && event.actionFileURL != nil);
    }
    if (![self.currentBadgeText isEqualToString:nextBadge]) {
        self.badgeSize = [nextBadge sizeWithAttributes:@{NSFontAttributeName:
            [NSFont systemFontOfSize:11 weight:NSFontWeightSemibold]}];
    }
    self.currentBadgeText = nextBadge;
    self.actionPillInteractive = pillInteractive;
    if (!pillInteractive) {
        self.actionPillHovered = NO;
    }

    // Show matching icon group & SF Symbol for System Events / Live Activities
    self.volumeIconGroup.hidden = (event.kind != DKSystemHUDKindVolume);
    self.brightnessIconGroup.hidden = (event.kind != DKSystemHUDKindBrightness);
    self.backlightIconGroup.hidden = (event.kind != DKSystemHUDKindKeyboardBacklight);
    BOOL isEventKind = !isHardwareSlider;
    self.eventIconGroup.hidden = !isEventKind;
    self.downloadRingTrackLayer.hidden = !(event.kind == DKSystemHUDKindDownloadActivity && !event.activeFlag);
    self.downloadRingFillLayer.hidden = !(event.kind == DKSystemHUDKindDownloadActivity && !event.activeFlag);
    BOOL micBreathing = (event.kind == DKSystemHUDKindMicActivity && !self.muted);
    self.micLiveDotLayer.hidden = !micBreathing;
    if (micBreathing && !NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) {
        if (![self.micLiveDotLayer animationForKey:@"micBreathingPulse"]) {
            CABasicAnimation *pulse = [CABasicAnimation animationWithKeyPath:@"opacity"];
            pulse.fromValue = @1.0;
            pulse.toValue = @0.38;
            pulse.duration = 0.95;
            pulse.autoreverses = YES;
            pulse.repeatCount = HUGE_VALF;
            pulse.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
            [self.micLiveDotLayer addAnimation:pulse forKey:@"micBreathingPulse"];
        }
    } else {
        [self.micLiveDotLayer removeAnimationForKey:@"micBreathingPulse"];
        self.micLiveDotLayer.opacity = 1.0f;
    }

    if (isEventKind) {
        NSString *sym = @"sparkle";
        NSColor *tint = nil;
        switch (event.kind) {
            case DKSystemHUDKindInputSource:
                sym = @"globe";
                tint = self.primaryForegroundColor;
                break;
            case DKSystemHUDKindCapsLock:
                sym = event.activeFlag ? @"capslock.fill" : @"capslock";
                tint = event.activeFlag
                    ? [NSColor colorWithSRGBRed:0.42 green:0.74 blue:1.0 alpha:1.0]
                    : [NSColor colorWithWhite:(self.darkAppearance ? 1.0 : 0.1) alpha:0.55];
                break;
            case DKSystemHUDKindBluetooth:
                sym = @"airpodspro";
                tint = event.activeFlag
                    ? [NSColor colorWithSRGBRed:0.38 green:0.76 blue:1.0 alpha:1.0]
                    : [NSColor colorWithWhite:(self.darkAppearance ? 1.0 : 0.1) alpha:0.52];
                break;
            case DKSystemHUDKindBattery:
                if (event.activeFlag) {
                    sym = @"bolt.fill";
                    tint = [NSColor colorWithSRGBRed:0.22 green:0.84 blue:0.44 alpha:1.0];
                } else if (self.targetValue <= 0.105f) {
                    sym = @"battery.0percent";
                    tint = [NSColor colorWithSRGBRed:1.0 green:0.27 blue:0.23 alpha:1.0];
                } else if (self.targetValue <= 0.205f) {
                    sym = @"battery.25percent";
                    tint = [NSColor colorWithSRGBRed:0.98 green:0.76 blue:0.24 alpha:1.0];
                } else {
                    sym = @"battery.75percent";
                    tint = self.primaryForegroundColor;
                }
                break;
            case DKSystemHUDKindMicActivity:
                sym = self.muted ? @"mic.slash.fill" : @"mic.fill";
                tint = self.muted
                    ? [NSColor colorWithSRGBRed:1.0 green:0.36 blue:0.32 alpha:0.95]
                    : [NSColor colorWithSRGBRed:1.0 green:0.62 blue:0.04 alpha:1.0];
                break;
            case DKSystemHUDKindDownloadActivity:
                sym = event.activeFlag ? @"checkmark.circle.fill" : @"arrow.down";
                tint = event.activeFlag
                    ? [NSColor colorWithSRGBRed:0.22 green:0.84 blue:0.44 alpha:1.0]
                    : [NSColor colorWithSRGBRed:0.38 green:0.76 blue:1.0 alpha:1.0];
                break;
            case DKSystemHUDKindCustomActivity:
                sym = event.activeFlag ? @"checkmark.circle.fill" : @"bolt.horizontal.circle.fill";
                tint = event.activeFlag
                    ? [NSColor colorWithSRGBRed:0.22 green:0.84 blue:0.44 alpha:1.0]
                    : [NSColor colorWithSRGBRed:0.42 green:0.74 blue:1.0 alpha:1.0];
                break;
            default:
                break;
        }
        self.currentEventSymbolName = sym;
        self.currentEventSymbolTint = tint;
        [self updateEventSymbolGlyph];
    }

    self.speakerConeLayer.hidden = self.bluetoothOutput;
    for (CAShapeLayer *w in self.speakerWaveLayers) {
        w.hidden = self.bluetoothOutput;
    }
    self.headphonesLayer.hidden = !self.bluetoothOutput;
    [self updateBadgePillStyling];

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

    if (kindChanged || !isHardwareSlider) {
        self.barInteractiveActive = NO;
        self.barThicknessPos = 0;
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
    if (self.barThicknessPos != targetThick && NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) {
        self.barThicknessPos = targetThick;
    } else if (fabs(self.barThicknessPos - targetThick) > 0.005) {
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

    // Brightness elongating 8-ray sun (1:1 Atoll sun.min crisp dots -> sun.max radiating rays + smooth rotation!)
    CGFloat brightFrac = (CGFloat)DKClampCG(self.valueSpringPos, 0.0, 1.0);
    // Smoothstep across 0.08..0.96 so low brightness stays crisp circular dots (sun.min)
    // and higher brightness continuously elongates all 8 rays outward into rounded sunbeams (sun.max)!
    CGFloat t = DKClampCG((brightFrac - 0.08) / 0.88, 0.0, 1.0);
    CGFloat smoothT = t * t * (3.0 - 2.0 * t);
    CGFloat rayLen = 0.05 + 2.80 * smoothT; // 0.05pt dot -> 2.85pt full sun ray
    CGFloat innerR = 5.05 + 0.25 * smoothT;
    CGFloat outerR = innerR + rayLen;
    self.sunRayLength = rayLen;

    if (self.currentKind == DKSystemHUDKindBrightness && fabs(rayLen - self.lastBuiltSunRayLen) > 0.012) {
        self.lastBuiltSunRayLen = rayLen;
        for (int i = 0; i < 8; ++i) {
            CGFloat a = (CGFloat)i * (M_PI / 4.0);
            CGFloat ca = cos(a);
            CGFloat sa = sin(a);
            CGMutablePathRef rp = CGPathCreateMutable();
            CGPathMoveToPoint(rp, NULL, 9.0 + ca * innerR, 9.0 + sa * innerR);
            CGPathAddLineToPoint(rp, NULL, 9.0 + ca * outerR, 9.0 + sa * outerR);
            self.sunRayLayers[(NSUInteger)i].path = rp;
            CGPathRelease(rp);
        }
    }
    float rayAlpha = (float)(0.68 + 0.32 * brightFrac);
    for (int i = 0; i < 8; ++i) {
        self.sunRayLayers[(NSUInteger)i].opacity = rayAlpha;
    }
    self.sunRaysRotatingLayer.transform = CATransform3DMakeRotation((CGFloat)self.sunAnglePos, 0.0, 0.0, 1.0);
    CGFloat coreScale = 0.88 + 0.14 * brightFrac;
    self.sunCoreLayer.transform = CATransform3DMakeScale(coreScale, coreScale, 1.0);
    self.brightnessIconGroup.transform = CATransform3DIdentity;

    // Download circular ring progress
    if (self.currentKind == DKSystemHUDKindDownloadActivity && !self.activeFlag) {
        self.downloadRingFillLayer.strokeEnd = MAX(0.06, brightFrac);
    }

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
    CGFloat focus = self.barThicknessPos;
    self.pointerMark.hidden = !self.showNumericControls || focus <= 0 || tr.size.width < 8;
    self.ruler.hidden = self.pointerMark.hidden || tr.size.width < 60;
    self.progressTrackLayer.hidden = !self.showNumericControls || tr.size.width <= 4;
    if (!self.progressTrackLayer.hidden) {
        CGFloat barH = 4.5 + 2.5 * self.barThicknessPos;
        CGFloat barY = CGRectGetMidY(tr) - barH * 0.5;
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

        // The faint interval is the distance remaining to the requested level.
        // It collapses with the existing spring, including during reversals.
        CGFloat goal = self.targetValue * tr.size.width;
        CGFloat distance = fabs(goal - fillW);
        self.pendingRange.hidden = distance < 1 || fabs(frac - self.targetValue) < 0.005;
        if (!self.pendingRange.hidden) {
            self.pendingRange.frame = CGRectMake(MIN(goal, fillW), 0, distance, barH);
            self.pendingRange.cornerRadius = barH * 0.5;
        }
        if (!self.pointerMark.hidden) {
            self.ruler.opacity = 0.65 * focus;
            self.ruler.position = CGPointMake(CGRectGetMidX(tr), CGRectGetMidY(tr) - 5 - 2 * focus);
            self.pointerMark.opacity = focus;
            CGFloat x = tr.origin.x + self.pointerFraction * tr.size.width;
            self.pointerMark.frame = CGRectMake(x - 1.5, CGRectGetMidY(tr) - 6, 3, 12);
        }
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

    if (appearanceChanged) {
        [self updateIconPalette];
        [self updateProgressBarColors];
    }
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
    self.contentLayer.bounds = (CGRect){CGPointZero, earRect.size};
    self.contentLayer.position = CGPointMake(earRect.size.width / 2, earRect.size.height / 2);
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
    self.iconContainerLayer.bounds = (CGRect){CGPointZero, iconRect.size};
    self.iconContainerLayer.position = CGPointMake(CGRectGetMidX(iconRect), CGRectGetMidY(iconRect));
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
    self.sunCoreLayer.bounds = CGRectMake(0.0, 0.0, iconSide, iconSide);
    self.sunCoreLayer.position = CGPointMake(iconSide * 0.5, iconSide * 0.5);
    self.sunCoreLayer.contentsScale = sc;
    for (CAShapeLayer *ray in self.sunRayLayers) {
        ray.contentsScale = sc;
    }

    self.backlightIconGroup.frame = CGRectMake(0.0, 0.0, iconSide, iconSide);
    self.backlightBaseLayer.frame = CGRectMake(0.0, 0.0, iconSide, iconSide);
    self.backlightBaseLayer.contentsScale = sc;
    for (CAShapeLayer *r in self.backlightRayLayers) {
        r.contentsScale = sc;
    }

    self.eventIconGroup.frame = CGRectMake(0.0, 0.0, iconSide, iconSide);
    self.eventSymbolLayer.frame = CGRectMake(0.0, 0.0, iconSide, iconSide);
    self.eventSymbolLayer.contentsScale = sc;
    self.downloadRingTrackLayer.contentsScale = sc;
    self.downloadRingFillLayer.contentsScale = sc;
    self.micLiveDotLayer.frame = CGRectMake(iconSide - 4.5, iconSide - 4.5, 5.0, 5.0);

    // Right side: either Numeric Controls (progress bar + rolling odometer digits) OR crisp Badge / Action Pill!
    CGFloat rightOccupiedLeft = W - sidePad;
    if (self.showNumericControls) {
        self.badgePillLayer.hidden = YES;
        self.actionPillFrame = CGRectZero;

        CGFloat digitsTotalW = kDKDigitSlotWidth * 3.0;
        CGFloat digitsRight = W - sidePad;
        CGFloat digitsLeft = digitsRight - digitsTotalW;
        for (NSUInteger i = 0; i < 3; ++i) {
            DKBezelDigitSlot *slot = self.digitSlots[i];
            slot.containerLayer.hidden = NO;
            CGRect sr = CGRectMake(digitsLeft + (CGFloat)i * kDKDigitSlotWidth,
                                   floor(midY - kDKDigitSlotHeight * 0.5),
                                   kDKDigitSlotWidth,
                                   kDKDigitSlotHeight);
            slot.containerLayer.frame = sr;
            slot.edgeFadeMask.frame = slot.containerLayer.bounds;
            slot.currentTextLayer.contentsScale = sc;
            slot.outgoingTextLayer.contentsScale = sc;
        }

        // Keep one stable scrub mapping across hover, mute and digit changes.
        CGFloat end = floor(digitsLeft - 9);
        CGFloat label = self.currentKind == DKSystemHUDKindVolume ? MAX(52, self.titleWidth) : self.titleWidth;
        CGFloat room = end - CGRectGetMaxX(iconRect) - 8 - label - 14;
        CGFloat barW = MIN(112, MAX(W >= 256 ? 62 : 40, room));
        if (W < 188) barW = MAX(0, end - CGRectGetMaxX(iconRect) - 10);
        CGFloat barX = end - barW;
        self.progressTrackFrame = CGRectMake(barX, midY - 2.25, barW, 4.5);
        if (self.ruler.bounds.size.width != barW || self.ruler.contentsScale != sc || !self.ruler.path) {
            self.ruler.bounds = CGRectMake(0, 0, barW, 4);
            self.ruler.contentsScale = sc;
            self.ruler.lineWidth = 1 / sc;
            CGMutablePathRef ticks = CGPathCreateMutable();
            for (int i = 0; i <= 16; ++i) {
                CGFloat x = round(i * barW * sc / 16) / sc;
                CGPathMoveToPoint(ticks, NULL, x, 4);
                CGPathAddLineToPoint(ticks, NULL, x, i % 4 == 0 ? 0 : 2.5);
            }
            self.ruler.path = ticks;
            CGPathRelease(ticks);
        }
        rightOccupiedLeft = barX;
    } else {
        self.progressTrackFrame = CGRectZero;
        for (DKBezelDigitSlot *slot in self.digitSlots) {
            slot.containerLayer.hidden = YES;
        }
        if (self.currentBadgeText.length > 0) {
            self.badgePillLayer.hidden = NO;
            NSSize bsz = self.badgeSize;
            CGFloat pillW = MIN(MIN(92, MAX(0, W - sidePad - CGRectGetMaxX(iconRect) - 8)), MAX(34.0, ceil(bsz.width) + 16.0));
            CGFloat pillH = 20.0;
            CGFloat pillX = round(W - sidePad - pillW);
            CGFloat pillY = floor(midY - pillH * 0.5);
            CGRect pf = CGRectMake(pillX, pillY, pillW, pillH);
            self.badgePillLayer.frame = pf;
            self.badgeTextLayer.frame = CGRectMake(3.0, floor((pillH - ceil(bsz.height)) * 0.5) - 0.5, MAX(12.0, pillW - 6.0), ceil(bsz.height) + 1.5);
            self.badgeTextLayer.contentsScale = sc;
            self.actionPillFrame = self.actionPillInteractive ? pf : CGRectZero;
            rightOccupiedLeft = pillX;
        } else {
            self.badgePillLayer.hidden = YES;
            self.actionPillFrame = CGRectZero;
        }
    }

    // Label between icon and right control
    CGFloat titleX = CGRectGetMaxX(iconRect) + 8.0;
    CGFloat titleW = MAX(0, rightOccupiedLeft - titleX - 10.0);
    self.titleLayer.hidden = titleW < 30;
    self.titleLayer.frame = CGRectMake(titleX, floor(midY - 8.5), titleW, 17.5);
    self.titleLayer.contentsScale = sc;

    [self applyVisualTransforms];
}

#pragma mark - Interactive Scrub Bar & Action Pill Hit Testing

- (void)trackBarAtLocalPoint:(CGPoint)point dragging:(BOOL)dragging {
    self.barInteractiveActive = dragging || [self containsProgressBarLocalPoint:point];
    if (self.barInteractiveActive) self.pointerFraction = [self progressFractionAtLocalPoint:point];
}

- (BOOL)hasInteractiveControl {
    if (self.hidden) return NO;
    if (self.currentKind == DKSystemHUDKindVolume ||
        self.currentKind == DKSystemHUDKindBrightness ||
        self.currentKind == DKSystemHUDKindKeyboardBacklight) {
        return self.showNumericControls;
    }
    if (self.actionPillInteractive && self.currentBadgeText.length > 0) {
        return YES;
    }
    return NO;
}

- (BOOL)containsProgressBarLocalPoint:(CGPoint)localPt {
    if (self.hidden || self.revealProgress < 0.45 || !self.showNumericControls) return NO;
    // Allow interactive scrub only for direct hardware sliders (Volume / Brightness / Backlight)
    if (self.currentKind != DKSystemHUDKindVolume &&
        self.currentKind != DKSystemHUDKindBrightness &&
        self.currentKind != DKSystemHUDKindKeyboardBacklight) {
        return NO;
    }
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

- (BOOL)containsActionPillLocalPoint:(CGPoint)localPt {
    if (self.hidden || self.revealProgress < 0.45 || !self.actionPillInteractive) return NO;
    CGRect pf = self.actionPillFrame;
    if (pf.size.width < 8.0) return NO;
    return CGRectContainsPoint(CGRectInset(pf, -6.0, -6.0), localPt);
}

- (void)setActionPillHovered:(BOOL)actionPillHovered {
    if (_actionPillHovered == actionPillHovered) return;
    _actionPillHovered = actionPillHovered;
    [self updateBadgePillStyling];
}

@end
