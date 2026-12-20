#import "DKOnboardingWindowController.h"
#import <ApplicationServices/ApplicationServices.h>
#import <QuartzCore/QuartzCore.h>

static const NSInteger DKOnboardingStepCount = 5;

#pragma mark - Visual Schematic Layout Option Card (Atoll LayoutSelectionView 1:1)

@interface DKOnboardingLayoutCardView : NSView
@property (nonatomic, assign) BOOL fullStudio;
@property (nonatomic, assign) BOOL selected;
@property (nonatomic, copy) void (^onSelect)(BOOL fullStudio);
@end

@implementation DKOnboardingLayoutCardView

- (instancetype)initWithFrame:(NSRect)frame fullStudio:(BOOL)fullStudio {
    self = [super initWithFrame:frame];
    if (self) {
        _fullStudio = fullStudio;
        self.wantsLayer = YES;
        self.layer.cornerRadius = 11.0;
        self.layer.cornerCurve = kCACornerCurveContinuous;
    }
    return self;
}

- (void)setSelected:(BOOL)selected {
    _selected = selected;
    [self setNeedsDisplay:YES];
}

- (void)mouseDown:(NSEvent *)event {
    (void)event;
    if (self.onSelect) self.onSelect(self.fullStudio);
}

- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    BOOL dark = [[self.effectiveAppearance bestMatchFromAppearancesWithNames:@[NSAppearanceNameDarkAqua, NSAppearanceNameAqua]]
                 isEqualToString:NSAppearanceNameDarkAqua];
    NSRect bounds = self.bounds;
    NSRect cardR = NSInsetRect(bounds, 1.5, 1.5);
    NSBezierPath *cardPath = [NSBezierPath bezierPathWithRoundedRect:cardR xRadius:11.0 yRadius:11.0];
    [(dark ? [NSColor colorWithWhite:1.0 alpha:0.06] : [NSColor colorWithWhite:1.0 alpha:0.84]) setFill];
    [cardPath fill];

    // Schematic desktop wallpaper preview box (Atoll style)
    NSRect previewR = NSMakeRect(12, bounds.size.height - 96, bounds.size.width - 24, 84);
    NSBezierPath *pvPath = [NSBezierPath bezierPathWithRoundedRect:previewR xRadius:8.0 yRadius:8.0];
    [NSGraphicsContext saveGraphicsState];
    [pvPath addClip];

    NSGradient *wall = self.fullStudio
        ? [[NSGradient alloc] initWithStartingColor:[NSColor colorWithSRGBRed:0.07 green:0.32 blue:0.52 alpha:1.0]
                                        endingColor:[NSColor colorWithSRGBRed:0.04 green:0.13 blue:0.24 alpha:1.0]]
        : [[NSGradient alloc] initWithStartingColor:[NSColor colorWithSRGBRed:0.16 green:0.22 blue:0.34 alpha:1.0]
                                        endingColor:[NSColor colorWithSRGBRed:0.09 green:0.11 blue:0.17 alpha:1.0]];
    [wall drawInRect:previewR angle:270.0];

    // Mini menu bar strip at top of preview
    [[NSColor colorWithWhite:1.0 alpha:0.14] setFill];
    NSRectFill(NSMakeRect(previewR.origin.x, NSMaxY(previewR) - 9, previewR.size.width, 9));

    // Floating Liquid Glass Dock capsule inside preview
    CGFloat dockW = self.fullStudio ? (previewR.size.width - 20.0) : (previewR.size.width - 54.0);
    CGFloat dockH = 22.0;
    NSRect dockR = NSMakeRect(NSMidX(previewR) - dockW * 0.5, previewR.origin.y + 8.0, dockW, dockH);
    NSBezierPath *dockP = [NSBezierPath bezierPathWithRoundedRect:dockR xRadius:7.0 yRadius:7.0];
    [[NSColor colorWithWhite:1.0 alpha:0.22] setFill];
    [dockP fill];
    dockP.lineWidth = 0.75;
    [[NSColor colorWithWhite:1.0 alpha:0.42] setStroke];
    [dockP stroke];

    CGFloat ix = dockR.origin.x + 6.0;
    CGFloat iy = dockR.origin.y + 4.0;
    if (self.fullStudio) {
        // Finder tile
        [[NSColor colorWithSRGBRed:0.22 green:0.65 blue:1.0 alpha:0.95] setFill];
        [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(ix, iy, 14, 14) xRadius:3.5 yRadius:3.5] fill];
        ix += 17.0;

        // Messages pill wrapping green icon + 2 circular avatars with red dots!
        NSRect msgPill = NSMakeRect(ix - 2, iy - 1.5, 42, 17);
        [[NSColor colorWithWhite:1.0 alpha:0.20] setFill];
        [[NSBezierPath bezierPathWithRoundedRect:msgPill xRadius:5.0 yRadius:5.0] fill];
        [[NSColor colorWithSRGBRed:0.20 green:0.84 blue:0.36 alpha:0.98] setFill];
        [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(ix, iy, 13, 14) xRadius:3.5 yRadius:3.5] fill];
        for (int a = 0; a < 2; ++a) {
            NSRect av = NSMakeRect(ix + 15.5 + a * 11.5, iy + 2.0, 10, 10);
            [(a == 0 ? [NSColor colorWithSRGBRed:0.35 green:0.64 blue:0.88 alpha:1.0]
                     : [NSColor colorWithSRGBRed:0.88 green:0.55 blue:0.42 alpha:1.0]) setFill];
            [[NSBezierPath bezierPathWithOvalInRect:av] fill];
            [[NSColor colorWithSRGBRed:1.0 green:0.23 blue:0.19 alpha:1.0] setFill];
            [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(NSMaxX(av) - 3.2, NSMaxY(av) - 3.2, 3.6, 3.6)] fill];
        }
        ix += 44.0;

        // Mini Player capsule
        NSRect mpR = NSMakeRect(ix, iy - 0.5, 56, 15);
        [[NSColor colorWithSRGBRed:0.42 green:0.32 blue:0.65 alpha:0.75] setFill];
        [[NSBezierPath bezierPathWithRoundedRect:mpR xRadius:4.5 yRadius:4.5] fill];
        [[NSColor colorWithWhite:1.0 alpha:0.85] setFill];
        [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(ix + 2.5, iy + 1.5, 11, 11) xRadius:2.5 yRadius:2.5] fill];
        [[NSColor colorWithWhite:1.0 alpha:0.72] setFill];
        NSRectFill(NSMakeRect(ix + 16.5, iy + 8.5, 24, 2.0));
        NSRectFill(NSMakeRect(ix + 16.5, iy + 3.5, 18, 2.0));
        ix += 60.0;

        // Trailing Safari + Trash tiles
        [[NSColor colorWithSRGBRed:0.96 green:0.38 blue:0.35 alpha:0.95] setFill];
        [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(ix, iy, 14, 14) xRadius:3.5 yRadius:3.5] fill];
        [[NSColor colorWithWhite:0.88 alpha:0.88] setFill];
        [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(ix + 18, iy, 14, 14) xRadius:3.5 yRadius:3.5] fill];
    } else {
        NSArray<NSColor *> *cols = @[
            [NSColor colorWithSRGBRed:0.22 green:0.65 blue:1.0 alpha:0.95],
            [NSColor colorWithSRGBRed:0.20 green:0.84 blue:0.36 alpha:0.95],
            [NSColor colorWithSRGBRed:1.0  green:0.62 blue:0.15 alpha:0.95],
            [NSColor colorWithSRGBRed:0.96 green:0.34 blue:0.42 alpha:0.95],
            [NSColor colorWithSRGBRed:0.42 green:0.44 blue:0.96 alpha:0.95],
            [NSColor colorWithWhite:0.86 alpha:0.88],
        ];
        for (NSUInteger i = 0; i < cols.count; ++i) {
            [cols[i] setFill];
            [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(ix + i * 19.0, iy, 14, 14) xRadius:3.5 yRadius:3.5] fill];
        }
    }
    [NSGraphicsContext restoreGraphicsState];

    // Title & subtitle below preview
    NSString *title = self.fullStudio ? NSLocalizedString(@"Full Studio", nil) : NSLocalizedString(@"Pure Classic", nil);
    NSString *sub = self.fullStudio
        ? NSLocalizedString(@"Mini Player + Messages Pill + Genie", nil)
        : NSLocalizedString(@"Minimal Liquid Glass Dock + Genie", nil);
    NSDictionary *tAttr = @{
        NSFontAttributeName: [NSFont systemFontOfSize:13.0 weight:NSFontWeightSemibold],
        NSForegroundColorAttributeName: NSColor.labelColor,
    };
    NSDictionary *sAttr = @{
        NSFontAttributeName: [NSFont systemFontOfSize:11.0 weight:NSFontWeightRegular],
        NSForegroundColorAttributeName: NSColor.secondaryLabelColor,
    };
    [title drawAtPoint:NSMakePoint(12, 26) withAttributes:tAttr];
    [sub drawAtPoint:NSMakePoint(12, 10) withAttributes:sAttr];

    // Checkmark indicator bottom-right
    NSString *chkSym = self.selected ? @"checkmark.circle.fill" : @"circle";
    NSImage *chkImg = [NSImage imageWithSystemSymbolName:chkSym accessibilityDescription:title];
    if (chkImg) {
        NSImageSymbolConfiguration *cfg = [NSImageSymbolConfiguration configurationWithPointSize:16.0 weight:NSFontWeightMedium];
        NSImage *styled = [chkImg imageWithSymbolConfiguration:cfg];
        NSRect ir = NSMakeRect(bounds.size.width - 28, 22, 18, 18);
        [NSGraphicsContext saveGraphicsState];
        [(self.selected ? NSColor.controlAccentColor : NSColor.tertiaryLabelColor) set];
        [styled drawInRect:ir fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1.0];
        [NSGraphicsContext restoreGraphicsState];
    }

    // Selection ring (Atoll 2.5pt accent stroke when selected)
    cardPath.lineWidth = self.selected ? 2.5 : 0.75;
    [(self.selected ? NSColor.controlAccentColor : (dark ? [NSColor colorWithWhite:1.0 alpha:0.14] : [NSColor colorWithWhite:0.0 alpha:0.10])) setStroke];
    [cardPath stroke];
}

@end

#pragma mark - Atoll Grouped Card View

@interface DKOnboardingCardView : NSView
@end
@implementation DKOnboardingCardView
- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    BOOL dark = [[self.effectiveAppearance bestMatchFromAppearancesWithNames:@[NSAppearanceNameDarkAqua, NSAppearanceNameAqua]]
                 isEqualToString:NSAppearanceNameDarkAqua];
    NSRect r = NSInsetRect(self.bounds, 0.5, 0.5);
    NSBezierPath *p = [NSBezierPath bezierPathWithRoundedRect:r xRadius:11.0 yRadius:11.0];
    [(dark ? [NSColor colorWithWhite:1.0 alpha:0.06] : [NSColor colorWithWhite:1.0 alpha:0.78]) setFill];
    [p fill];
    p.lineWidth = 0.75;
    [(dark ? [NSColor colorWithWhite:1.0 alpha:0.12] : [NSColor colorWithWhite:0.0 alpha:0.09]) setStroke];
    [p stroke];
}
@end

#pragma mark - DKOnboardingWindowController

@interface DKOnboardingWindowController ()
@property (nonatomic, weak, readwrite) DKDockBarController *dockController;
@property (nonatomic, assign, readwrite) NSInteger currentStep;
@property (nonatomic, assign) BOOL selectedFullStudio;
@property (nonatomic, strong) NSView *stageContainer;
@property (nonatomic, strong, nullable) NSView *activeStepView;
@property (nonatomic, strong) NSButton *backButton;
@property (nonatomic, strong) NSButton *nextButton;
@property (nonatomic, strong) NSArray<CALayer *> *dotLayers;
@property (nonatomic, strong) NSView *dotsHost;
@end

@implementation DKOnboardingWindowController

- (instancetype)initWithDockController:(DKDockBarController *)dockController {
    NSRect frame = NSMakeRect(0, 0, 580, 640);
    NSWindow *win = [[NSWindow alloc] initWithContentRect:frame
                                                styleMask:NSWindowStyleMaskTitled |
                                                          NSWindowStyleMaskClosable |
                                                          NSWindowStyleMaskFullSizeContentView
                                                  backing:NSBackingStoreBuffered
                                                    defer:NO];
    self = [super initWithWindow:win];
    if (self) {
        _dockController = dockController;
        _currentStep = 0;
        _selectedFullStudio = YES;

        win.title = @"Welcome to Cove";
        win.titlebarAppearsTransparent = YES;
        win.titleVisibility = NSWindowTitleHidden;
        win.movableByWindowBackground = YES;
        win.releasedWhenClosed = NO;

        [self buildChrome];
        [self goToStep:0 animated:NO];

        [NSNotificationCenter.defaultCenter addObserver:self
                                               selector:@selector(appDidBecomeActive:)
                                                   name:NSApplicationDidBecomeActiveNotification
                                                 object:nil];
    }
    return self;
}

- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];
}

- (void)appDidBecomeActive:(NSNotification *)note {
    (void)note;
    if (self.window.isVisible && self.currentStep == 1) {
        // Live-refresh Accessibility / Screen Recording / Full Disk Access badges when user returns!
        [self goToStep:1 animated:NO];
    }
}

- (NSFont *)roundedFontOfSize:(CGFloat)pt weight:(NSFontWeight)w {
    NSFont *f = [NSFont systemFontOfSize:pt weight:w];
    NSFontDescriptor *d = [f.fontDescriptor fontDescriptorWithDesign:NSFontDescriptorSystemDesignRounded];
    return d ? ([NSFont fontWithDescriptor:d size:pt] ?: f) : f;
}

- (void)buildChrome {
    NSVisualEffectView *bg = [[NSVisualEffectView alloc] initWithFrame:NSMakeRect(0, 0, 580, 640)];
    bg.material = NSVisualEffectMaterialUnderWindowBackground;
    bg.blendingMode = NSVisualEffectBlendingModeBehindWindow;
    bg.state = NSVisualEffectStateActive;
    bg.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    self.window.contentView = bg;

    // Sliding step stage (top 572pt)
    NSView *stage = [[NSView alloc] initWithFrame:NSMakeRect(0, 68, 580, 572)];
    stage.wantsLayer = YES;
    stage.layer.masksToBounds = YES;
    [bg addSubview:stage];
    self.stageContainer = stage;

    // Footer bar (bottom 68pt, Atoll Back / Pill-Dots / Primary CTA)
    NSBox *sep = [[NSBox alloc] initWithFrame:NSMakeRect(0, 68, 580, 1)];
    sep.boxType = NSBoxSeparator;
    [bg addSubview:sep];

    NSButton *backBtn = [NSButton buttonWithTitle:NSLocalizedString(@"Back", nil) target:self action:@selector(backClicked:)];
    backBtn.bezelStyle = NSBezelStyleRounded;
    backBtn.controlSize = NSControlSizeLarge;
    backBtn.frame = NSMakeRect(24, 18, 92, 32);
    [bg addSubview:backBtn];
    self.backButton = backBtn;

    NSButton *nextBtn = [NSButton buttonWithTitle:NSLocalizedString(@"Get Started", nil) target:self action:@selector(nextClicked:)];
    nextBtn.bezelStyle = NSBezelStyleRounded;
    nextBtn.controlSize = NSControlSizeLarge;
    nextBtn.keyEquivalent = @"\r";
    if (@available(macOS 11.0, *)) {
        nextBtn.hasDestructiveAction = NO;
    }
    nextBtn.bezelColor = NSColor.controlAccentColor;
    nextBtn.frame = NSMakeRect(580 - 24 - 134, 18, 134, 32);
    [bg addSubview:nextBtn];
    self.nextButton = nextBtn;

    // Atoll animated pill-dot progress indicator centered in footer
    NSView *dotsHost = [[NSView alloc] initWithFrame:NSMakeRect(220, 26, 140, 16)];
    dotsHost.wantsLayer = YES;
    [bg addSubview:dotsHost];
    self.dotsHost = dotsHost;

    NSMutableArray<CALayer *> *dots = [NSMutableArray arrayWithCapacity:DKOnboardingStepCount];
    for (NSInteger i = 0; i < DKOnboardingStepCount; ++i) {
        CALayer *dot = [CALayer layer];
        dot.cornerRadius = 3.0;
        [dotsHost.layer addSublayer:dot];
        [dots addObject:dot];
    }
    self.dotLayers = dots;
}

- (void)updateFooterForStep:(NSInteger)step animated:(BOOL)animated {
    self.backButton.hidden = (step == 0);
    if (step == 0) {
        self.nextButton.title = NSLocalizedString(@"Get Started", nil);
    } else if (step == DKOnboardingStepCount - 1) {
        self.nextButton.title = NSLocalizedString(@"Finish", nil);
    } else {
        self.nextButton.title = NSLocalizedString(@"Continue", nil);
    }

    // Center the 5 capsules (active = 20x6 blue pill, inactive = 6x6 muted dot, 7pt spacing)
    CGFloat totalW = 20.0 + (DKOnboardingStepCount - 1) * 6.0 + (DKOnboardingStepCount - 1) * 7.0;
    CGFloat x = floor((NSWidth(self.dotsHost.bounds) - totalW) * 0.5);

    [CATransaction begin];
    [CATransaction setAnimationDuration:(animated && !NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) ? 0.24 : 0.0];
    [CATransaction setAnimationTimingFunction:[CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut]];
    for (NSInteger i = 0; i < DKOnboardingStepCount; ++i) {
        BOOL active = (i == step);
        CGFloat w = active ? 20.0 : 6.0;
        CALayer *d = self.dotLayers[(NSUInteger)i];
        d.frame = CGRectMake(x, 5.0, w, 6.0);
        d.backgroundColor = active
            ? NSColor.controlAccentColor.CGColor
            : [NSColor.secondaryLabelColor colorWithAlphaComponent:0.35].CGColor;
        x += w + 7.0;
    }
    [CATransaction commit];
}

#pragma mark - Step Builders

- (NSView *)buildHeroHeaderWithSymbol:(nullable NSString *)symbolName
                                color:(nullable NSColor *)color
                              appIcon:(BOOL)useAppIcon
                                title:(NSString *)title
                             subtitle:(NSString *)subtitle
                               inView:(NSView *)v
                                 outY:(CGFloat *)outNextY {
    CGFloat topY = 532.0; // AppKit bottom-up coords inside 572pt stage
    if (useAppIcon) {
        NSImageView *iv = [[NSImageView alloc] initWithFrame:NSMakeRect((580 - 84) * 0.5, topY - 84, 84, 84)];
        iv.image = NSApp.applicationIconImage;
        iv.imageScaling = NSImageScaleProportionallyUpOrDown;
        [v addSubview:iv];
        topY -= 98.0;
    } else if (symbolName.length > 0) {
        NSView *tile = [[NSView alloc] initWithFrame:NSMakeRect((580 - 60) * 0.5, topY - 60, 60, 60)];
        tile.wantsLayer = YES;
        tile.layer.cornerRadius = 15.0;
        tile.layer.cornerCurve = kCACornerCurveContinuous;
        tile.layer.backgroundColor = [(color ?: NSColor.controlAccentColor) colorWithAlphaComponent:0.16].CGColor;
        tile.layer.borderWidth = 0.75;
        tile.layer.borderColor = [(color ?: NSColor.controlAccentColor) colorWithAlphaComponent:0.30].CGColor;
        [v addSubview:tile];

        NSImageView *iv = [[NSImageView alloc] initWithFrame:NSMakeRect(13, 13, 34, 34)];
        NSImage *sym = [NSImage imageWithSystemSymbolName:symbolName accessibilityDescription:title];
        NSImageSymbolConfiguration *cfg = [NSImageSymbolConfiguration configurationWithPointSize:25.0 weight:NSFontWeightMedium];
        iv.image = [sym imageWithSymbolConfiguration:cfg];
        iv.contentTintColor = color ?: NSColor.controlAccentColor;
        [tile addSubview:iv];
        topY -= 74.0;
    }

    NSTextField *t = [NSTextField labelWithString:title];
    t.font = [self roundedFontOfSize:26.0 weight:NSFontWeightBold];
    t.alignment = NSTextAlignmentCenter;
    t.frame = NSMakeRect(40, topY - 32, 500, 32);
    [v addSubview:t];
    topY -= 40.0;

    NSTextField *sub = [NSTextField wrappingLabelWithString:subtitle];
    sub.font = [NSFont systemFontOfSize:13.0 weight:NSFontWeightRegular];
    sub.textColor = NSColor.secondaryLabelColor;
    sub.alignment = NSTextAlignmentCenter;
    sub.frame = NSMakeRect(70, topY - 38, 440, 38);
    [v addSubview:sub];
    topY -= 54.0;

    if (outNextY) *outNextY = topY;
    return v;
}

- (NSView *)buildStepView:(NSInteger)step {
    NSView *v = [[NSView alloc] initWithFrame:self.stageContainer.bounds];
    v.wantsLayer = YES;
    CGFloat y = 0.0;

    if (step == 0) {
        // Step 0: Atoll WelcomeView 1:1
        [self buildHeroHeaderWithSymbol:nil color:nil appIcon:YES
                                  title:NSLocalizedString(@"Welcome to Cove", nil)
                               subtitle:NSLocalizedString(@"A native macOS Liquid Glass Dock crafted in pure C & Objective-C — fast, tactile, and seamlessly integrated.", nil)
                                 inView:v outY:&y];

        struct { NSString *sym; CGFloat r, g, b; NSString *title; NSString *desc; } feats[] = {
            { @"sparkles",       1.00, 0.62, 0.04, @"1:1 Metal Genie, Scale & Suck",  @"GPU minimize physics with zero double animations." },
            { @"music.note",     1.00, 0.22, 0.37, @"Inline Now Playing Mini Player", @"Auto-reveals for Apple Music, Spotify, SodaMusic & web." },
            { @"message.fill",   0.19, 0.82, 0.35, @"Unread Messages Avatars Pill",   @"Unread contact portraits right beside Messages on the Dock." },
            { @"dock.rectangle", 0.04, 0.52, 1.00, @"True macOS Liquid Glass Optics", @"Authentic refractive glass capsule, fisheye wave & Stacks." },
        };

        CGFloat rowY = y - 48.0;
        for (size_t i = 0; i < 4; ++i) {
            NSColor *c = [NSColor colorWithSRGBRed:feats[i].r green:feats[i].g blue:feats[i].b alpha:1.0];
            NSView *badge = [[NSView alloc] initWithFrame:NSMakeRect(66, rowY + 6, 36, 36)];
            badge.wantsLayer = YES;
            badge.layer.cornerRadius = 9.0;
            badge.layer.cornerCurve = kCACornerCurveContinuous;
            badge.layer.backgroundColor = [c colorWithAlphaComponent:0.16].CGColor;
            [v addSubview:badge];

            NSImageView *iv = [[NSImageView alloc] initWithFrame:NSMakeRect(8, 8, 20, 20)];
            NSImage *sym = [NSImage imageWithSystemSymbolName:feats[i].sym accessibilityDescription:feats[i].title];
            iv.image = [sym imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:15.0 weight:NSFontWeightSemibold]];
            iv.contentTintColor = c;
            [badge addSubview:iv];

            NSTextField *ft = [NSTextField labelWithString:NSLocalizedString(feats[i].title, nil)];
            ft.font = [NSFont systemFontOfSize:13.5 weight:NSFontWeightSemibold];
            ft.frame = NSMakeRect(116, rowY + 23, 412, 18);
            [v addSubview:ft];

            NSTextField *fd = [NSTextField labelWithString:NSLocalizedString(feats[i].desc, nil)];
            fd.font = [NSFont systemFontOfSize:12.0 weight:NSFontWeightRegular];
            fd.textColor = NSColor.secondaryLabelColor;
            fd.lineBreakMode = NSLineBreakByTruncatingTail;
            fd.frame = NSMakeRect(116, rowY + 4, 412, 17);
            [v addSubview:fd];

            rowY -= 60.0;
        }
    } else if (step == 1) {
        // Step 1: Atoll PermissionsRequestView 1:1
        [self buildHeroHeaderWithSymbol:@"lock.shield.fill"
                                  color:[NSColor colorWithSRGBRed:0.37 green:0.36 blue:0.90 alpha:1.0]
                                appIcon:NO
                                  title:NSLocalizedString(@"Grant Permissions", nil)
                               subtitle:NSLocalizedString(@"Cove never disables SIP or patches system binaries. Grant these standard macOS permissions to unlock every feature.", nil)
                                 inView:v outY:&y];

        DKOnboardingCardView *card = [[DKOnboardingCardView alloc] initWithFrame:NSMakeRect(50, y - 224, 480, 214)];
        [v addSubview:card];

        BOOL axOK = AXIsProcessTrusted();
        BOOL scOK = CGPreflightScreenCaptureAccess();
        BOOL fdaOK = self.dockController.messagesMonitor.hasFullDiskAccess;

        struct { NSString *title; NSString *sub; BOOL ok; SEL sel; } perms[] = {
            { @"Accessibility",    @"Intercepts minimize cleanly & controls Mini Player Like", axOK,  @selector(grantAccessibility:) },
            { @"Screen Recording", @"Captures sharp 2x Retina textures for Genie minimize",   scOK,  @selector(grantScreenRecording:) },
            { @"Full Disk Access", @"Optional — reads unread Messages threads (read-only)",    fdaOK, @selector(grantFullDiskAccess:) },
        };

        CGFloat ry = 214.0 - 70.0;
        for (size_t i = 0; i < 3; ++i) {
            if (i > 0) {
                NSBox *div = [[NSBox alloc] initWithFrame:NSMakeRect(16, ry + 70, 448, 1)];
                div.boxType = NSBoxSeparator;
                [card addSubview:div];
            }
            NSTextField *pt = [NSTextField labelWithString:NSLocalizedString(perms[i].title, nil)];
            pt.font = [NSFont systemFontOfSize:13.5 weight:NSFontWeightSemibold];
            pt.frame = NSMakeRect(16, ry + 36, 316, 18);
            [card addSubview:pt];

            NSTextField *ps = [NSTextField labelWithString:NSLocalizedString(perms[i].sub, nil)];
            ps.font = [NSFont systemFontOfSize:11.5 weight:NSFontWeightRegular];
            ps.textColor = NSColor.secondaryLabelColor;
            ps.frame = NSMakeRect(16, ry + 15, 316, 17);
            [card addSubview:ps];

            if (perms[i].ok) {
                NSView *pill = [[NSView alloc] initWithFrame:NSMakeRect(480 - 102, ry + 22, 86, 26)];
                pill.wantsLayer = YES;
                pill.layer.cornerRadius = 13.0;
                pill.layer.backgroundColor = [[NSColor colorWithSRGBRed:0.19 green:0.82 blue:0.35 alpha:1.0] colorWithAlphaComponent:0.18].CGColor;
                [card addSubview:pill];

                NSImageView *ck = [[NSImageView alloc] initWithFrame:NSMakeRect(9, 6, 14, 14)];
                ck.image = [NSImage imageWithSystemSymbolName:@"checkmark.circle.fill" accessibilityDescription:@"Allowed"];
                ck.contentTintColor = [NSColor colorWithSRGBRed:0.19 green:0.82 blue:0.35 alpha:1.0];
                [pill addSubview:ck];

                NSTextField *ok = [NSTextField labelWithString:NSLocalizedString(@"Allowed", nil)];
                ok.font = [NSFont systemFontOfSize:11.5 weight:NSFontWeightSemibold];
                ok.textColor = [NSColor colorWithSRGBRed:0.19 green:0.82 blue:0.35 alpha:1.0];
                ok.frame = NSMakeRect(27, 5, 54, 16);
                [pill addSubview:ok];
            } else {
                NSButton *btn = [NSButton buttonWithTitle:NSLocalizedString(@"Grant", nil) target:self action:perms[i].sel];
                btn.bezelStyle = NSBezelStyleRounded;
                btn.frame = NSMakeRect(480 - 94, ry + 20, 78, 28);
                [card addSubview:btn];
            }
            ry -= 71.0;
        }

        NSTextField *note = [NSTextField labelWithString:NSLocalizedString(@"You can continue now and enable optional permissions anytime in Settings.", nil)];
        note.font = [NSFont systemFontOfSize:11.5 weight:NSFontWeightRegular];
        note.textColor = NSColor.tertiaryLabelColor;
        note.alignment = NSTextAlignmentCenter;
        note.frame = NSMakeRect(50, y - 260, 480, 18);
        [v addSubview:note];
    } else if (step == 2) {
        // Step 2: Atoll LayoutSelectionView 1:1 (Two visual schematic cards + Live Position picker)
        [self buildHeroHeaderWithSymbol:@"rectangle.3.group.fill"
                                  color:[NSColor colorWithSRGBRed:0.05 green:0.56 blue:0.76 alpha:1.0]
                                appIcon:NO
                                  title:NSLocalizedString(@"Choose Your Layout", nil)
                               subtitle:NSLocalizedString(@"Pick a starting preset and screen edge. Every option can be fine-tuned later in Cove Settings.", nil)
                                 inView:v outY:&y];

        DKOnboardingLayoutCardView *studioCard = [[DKOnboardingLayoutCardView alloc] initWithFrame:NSMakeRect(54, y - 166, 228, 152) fullStudio:YES];
        DKOnboardingLayoutCardView *classicCard = [[DKOnboardingLayoutCardView alloc] initWithFrame:NSMakeRect(298, y - 166, 228, 152) fullStudio:NO];
        studioCard.selected = self.selectedFullStudio;
        classicCard.selected = !self.selectedFullStudio;

        __weak typeof(self) weakSelf = self;
        __weak DKOnboardingLayoutCardView *wStudio = studioCard;
        __weak DKOnboardingLayoutCardView *wClassic = classicCard;
        void (^pick)(BOOL) = ^(BOOL fullStudio) {
            __strong typeof(weakSelf) s = weakSelf;
            if (!s) return;
            s.selectedFullStudio = fullStudio;
            wStudio.selected = fullStudio;
            wClassic.selected = !fullStudio;
            DKPreferences *p = s.dockController.model.preferences;
            p.showMiniPlayer = fullStudio;
            p.showMessagesPill = fullStudio;
            [p save];
            [s.dockController actionsDidChangeDockPreferences:s.dockController.actions];
        };
        studioCard.onSelect = pick;
        classicCard.onSelect = pick;
        [v addSubview:studioCard];
        [v addSubview:classicCard];

        DKOnboardingCardView *posCard = [[DKOnboardingCardView alloc] initWithFrame:NSMakeRect(54, y - 236, 472, 54)];
        [v addSubview:posCard];
        NSTextField *pl = [NSTextField labelWithString:NSLocalizedString(@"Dock Position", nil)];
        pl.font = [NSFont systemFontOfSize:13.0 weight:NSFontWeightMedium];
        pl.frame = NSMakeRect(16, 18, 180, 18);
        [posCard addSubview:pl];

        DKPreferences *p = self.dockController.model.preferences;
        NSSegmentedControl *seg = [NSSegmentedControl segmentedControlWithLabels:@[
            NSLocalizedString(@"Left", nil),
            NSLocalizedString(@"Bottom", nil),
            NSLocalizedString(@"Right", nil),
        ] trackingMode:NSSegmentSwitchTrackingSelectOne target:self action:@selector(onboardingPositionChanged:)];
        seg.selectedSegment = (p.orientation == DKOrientationLeft) ? 0 : (p.orientation == DKOrientationRight ? 2 : 1);
        seg.frame = NSMakeRect(472 - 226, 14, 210, 26);
        [posCard addSubview:seg];
    } else if (step == 3) {
        // Step 3: Clean Stock Dock Handoff (honest & SIP-safe)
        [self buildHeroHeaderWithSymbol:@"macwindow.on.rectangle"
                                  color:[NSColor colorWithSRGBRed:0.04 green:0.52 blue:1.0 alpha:1.0]
                                appIcon:NO
                                  title:NSLocalizedString(@"Clean Desktop Handoff", nil)
                               subtitle:NSLocalizedString(@"For a clean, single-Dock desktop without overlap, turn on Auto-Hide for Apple's built-in Dock in System Settings.", nil)
                                 inView:v outY:&y];

        DKOnboardingCardView *card = [[DKOnboardingCardView alloc] initWithFrame:NSMakeRect(54, y - 186, 472, 174)];
        [v addSubview:card];

        NSArray<NSString *> *stepsText = @[
            NSLocalizedString(@"1. Open System Settings → Desktop & Dock.", nil),
            NSLocalizedString(@"2. Turn on \"Automatically hide and show the Dock\".", nil),
            NSLocalizedString(@"3. Cove stays right where you placed it — with zero duplicate minimize animations.", nil),
        ];
        CGFloat sy = 132.0;
        for (NSString *line in stepsText) {
            NSTextField *l = [NSTextField wrappingLabelWithString:line];
            l.font = [NSFont systemFontOfSize:13.0 weight:NSFontWeightRegular];
            l.textColor = NSColor.labelColor;
            l.frame = NSMakeRect(18, sy, 436, 34);
            [card addSubview:l];
            sy -= 38.0;
        }

        NSButton *openSys = [NSButton buttonWithTitle:NSLocalizedString(@"Open Desktop & Dock Settings", nil)
                                               target:self
                                               action:@selector(openSystemDockSettings:)];
        openSys.bezelStyle = NSBezelStyleRounded;
        openSys.controlSize = NSControlSizeLarge;
        openSys.frame = NSMakeRect((580 - 246) * 0.5, y - 242, 246, 32);
        [v addSubview:openSys];
    } else {
        // Step 4: Atoll OnboardingFinishView 1:1
        [self buildHeroHeaderWithSymbol:@"checkmark.circle.fill"
                                  color:[NSColor colorWithSRGBRed:0.19 green:0.82 blue:0.35 alpha:1.0]
                                appIcon:NO
                                  title:NSLocalizedString(@"You're All Set!", nil)
                               subtitle:NSLocalizedString(@"Cove is ready on your desktop. Right-click the Dock separator or press ⌘, anytime to customize.", nil)
                                 inView:v outY:&y];

        DKPreferences *p = self.dockController.model.preferences;
        DKOnboardingCardView *card = [[DKOnboardingCardView alloc] initWithFrame:NSMakeRect(70, y - 166, 440, 152)];
        [v addSubview:card];

        NSString *posStr = (p.orientation == DKOrientationLeft) ? @"Left" : (p.orientation == DKOrientationRight ? @"Right" : @"Bottom");
        NSString *effStr = (p.minimizeEffect == DKMinimizeEffectScale) ? @"Scale" : (p.minimizeEffect == DKMinimizeEffectSuck ? @"Suck" : @"Genie");
        NSArray<NSArray<NSString *> *> *summary = @[
            @[NSLocalizedString(@"Position", nil),        posStr],
            @[NSLocalizedString(@"Minimize Effect", nil), effStr],
            @[NSLocalizedString(@"Mini Player", nil),     p.showMiniPlayer ? @"On" : @"Off"],
            @[NSLocalizedString(@"Messages Pill", nil),   p.showMessagesPill ? @"On" : @"Off"],
        ];
        CGFloat ry = 114.0;
        for (NSUInteger i = 0; i < summary.count; ++i) {
            if (i > 0) {
                NSBox *div = [[NSBox alloc] initWithFrame:NSMakeRect(16, ry + 36, 408, 1)];
                div.boxType = NSBoxSeparator;
                [card addSubview:div];
            }
            NSTextField *k = [NSTextField labelWithString:summary[i][0]];
            k.font = [NSFont systemFontOfSize:13.0 weight:NSFontWeightMedium];
            k.frame = NSMakeRect(16, ry + 8, 220, 18);
            [card addSubview:k];

            NSTextField *val = [NSTextField labelWithString:summary[i][1]];
            val.font = [NSFont systemFontOfSize:13.0 weight:NSFontWeightRegular];
            val.textColor = NSColor.secondaryLabelColor;
            val.alignment = NSTextAlignmentRight;
            val.frame = NSMakeRect(240, ry + 8, 184, 18);
            [card addSubview:val];
            ry -= 37.0;
        }

        NSButton *openSet = [NSButton buttonWithTitle:NSLocalizedString(@"Customize in Settings", nil)
                                               target:self
                                               action:@selector(finishAndOpenSettings:)];
        openSet.bezelStyle = NSBezelStyleRounded;
        openSet.controlSize = NSControlSizeLarge;
        openSet.frame = NSMakeRect((580 - 208) * 0.5, y - 222, 208, 32);
        [v addSubview:openSet];
    }

    return v;
}

#pragma mark - Navigation & Transitions (36pt Atoll Horizontal Slide + Opacity)

- (void)showOnboardingFromStart {
    self.selectedFullStudio = self.dockController.model.preferences.showMiniPlayer;
    [self goToStep:0 animated:NO];
    [self.window center];
    [NSApp activate];
    [self showWindow:nil];
    [self.window makeKeyAndOrderFront:nil];
}

- (void)goToStep:(NSInteger)step animated:(BOOL)animated {
    step = MIN(DKOnboardingStepCount - 1, MAX(0, step));
    NSInteger oldStep = self.currentStep;
    self.currentStep = step;
    [self updateFooterForStep:step animated:animated];

    NSView *nextView = [self buildStepView:step];
    NSView *oldView = self.activeStepView;
    self.activeStepView = nextView;

    BOOL reduceMotion = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
    if (!animated || !oldView) {
        [oldView removeFromSuperview];
        nextView.frame = self.stageContainer.bounds;
        [self.stageContainer addSubview:nextView];
        return;
    }

    CGFloat dir = (step >= oldStep) ? 1.0 : -1.0;
    CGFloat slide = reduceMotion ? 0.0 : (36.0 * dir);
    NSRect full = self.stageContainer.bounds;
    nextView.frame = NSOffsetRect(full, slide, 0.0);
    nextView.alphaValue = 0.0;
    [self.stageContainer addSubview:nextView];

    [NSAnimationContext runAnimationGroup:^(NSAnimationContext * _Nonnull ctx) {
        ctx.duration = 0.26;
        ctx.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
        oldView.animator.frame = NSOffsetRect(full, -slide, 0.0);
        oldView.animator.alphaValue = 0.0;
        nextView.animator.frame = full;
        nextView.animator.alphaValue = 1.0;
    } completionHandler:^{
        [oldView removeFromSuperview];
    }];
}

#pragma mark - Actions

- (void)backClicked:(id)sender {
    (void)sender;
    if (self.currentStep > 0) {
        [self goToStep:self.currentStep - 1 animated:YES];
    }
}

- (void)nextClicked:(id)sender {
    (void)sender;
    if (self.currentStep < DKOnboardingStepCount - 1) {
        [self goToStep:self.currentStep + 1 animated:YES];
    } else {
        [self completeOnboardingOpeningSettings:NO];
    }
}

- (void)finishAndOpenSettings:(id)sender {
    (void)sender;
    [self completeOnboardingOpeningSettings:YES];
}

- (void)completeOnboardingOpeningSettings:(BOOL)openSettings {
    self.dockController.model.preferences.hasCompletedOnboarding = YES;
    [self.dockController.model.preferences save];
    [self.window orderOut:nil];
    if (self.onFinish) {
        self.onFinish(openSettings);
    }
}

- (void)onboardingPositionChanged:(NSSegmentedControl *)sender {
    DKPreferences *p = self.dockController.model.preferences;
    if (sender.selectedSegment == 0) p.orientation = DKOrientationLeft;
    else if (sender.selectedSegment == 2) p.orientation = DKOrientationRight;
    else p.orientation = DKOrientationBottom;
    [p save];
    [self.dockController actionsDidChangeDockPreferences:self.dockController.actions];
}

- (void)grantAccessibility:(id)sender {
    (void)sender;
    NSDictionary *opts = @{ (__bridge id)kAXTrustedCheckOptionPrompt: @YES };
    AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef)opts);
    [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:@"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"]];
}

- (void)grantScreenRecording:(id)sender {
    (void)sender;
    CGRequestScreenCaptureAccess();
    [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:@"x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"]];
}

- (void)grantFullDiskAccess:(id)sender {
    (void)sender;
    [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:@"x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles"]];
}

- (void)openSystemDockSettings:(id)sender {
    (void)sender;
    [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:@"x-apple.systempreferences:com.apple.Desktop-Settings.extension"]];
}

@end
