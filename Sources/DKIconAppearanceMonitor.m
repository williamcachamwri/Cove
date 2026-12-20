#import "DKIconAppearanceMonitor.h"
#import <QuartzCore/QuartzCore.h>
#import <CoreImage/CoreImage.h>
#import <dlfcn.h>
#import <math.h>

NSNotificationName const DKIconAppearanceDidChangeNotification = @"DKIconAppearanceDidChangeNotification";

#pragma mark - ARC-Safe Private SPI Protocols (SkyLight / IconServices / IconFoundation)

@protocol DKSLSIconAppearanceConfigurationSPI <NSObject>
+ (nullable id<DKSLSIconAppearanceConfigurationSPI>)fetchCurrentIconAppearanceConfiguration;
@property (nonatomic, readonly) uint32_t iconAppearanceTheme;
@property (nonatomic, readonly) uint32_t iconTintColorName;
@property (nonatomic, readonly, nullable) CGColorRef otherIconTintColor;
@property (nonatomic, readonly) uint32_t appearanceTheme;
@end

@protocol DKIFColorSPI <NSObject>
- (nullable instancetype)initWithCGColor:(CGColorRef)cgColor;
- (nullable instancetype)initWithSystemColor:(NSInteger)systemColor
                                  appearance:(NSInteger)appearance
                                    contrast:(NSInteger)contrast
                                    vibrancy:(NSInteger)vibrancy;
@property (nonatomic, readonly, nullable) CGColorRef cgColor;
@end

@protocol DKISImageDescriptorSPI <NSObject>
@property (nonatomic, assign) CGSize size;
@property (nonatomic, assign) CGFloat scale;
@property (nonatomic, assign) NSInteger appearance;
@property (nonatomic, assign) NSInteger appearanceVariant;
@property (nonatomic, assign) NSInteger background;
@property (nonatomic, strong, nullable) id tintColor;
@end

@protocol DKISImageSPI <NSObject>
@property (nonatomic, readonly, nullable) CGImageRef CGImage;
@property (nonatomic, readonly) BOOL placeholder;
@end

@protocol DKISIconSPI <NSObject>
- (nullable instancetype)initWithURL:(NSURL *)url;
- (nullable instancetype)initWithType:(NSString *)type;
- (void)prepareImagesForImageDescriptors:(NSArray *)descriptors;
- (nullable id<DKISImageSPI>)imageForImageDescriptor:(id)descriptor;
@end

#pragma mark - Dynamic Framework & Symbol Loading

typedef NSNotificationCenter * _Nullable (*DKSLSCoordinatedCenterFn)(void);

static void *DKLoadSkyLightHandle(void) {
    static void *handle = NULL;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        handle = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY);
    });
    return handle;
}

static void DKEnsureIconFrameworksLoaded(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        (void)DKLoadSkyLightHandle();
        dlopen("/System/Library/PrivateFrameworks/IconServices.framework/IconServices", RTLD_LAZY);
        dlopen("/System/Library/PrivateFrameworks/IconFoundation.framework/IconFoundation", RTLD_LAZY);
    });
}

static NSString * _Nullable DKClearIconBlendModeName(void) {
    static NSString *name = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        void *qc = dlopen("/System/Library/Frameworks/QuartzCore.framework/QuartzCore", RTLD_LAZY);
        void *sym = qc ? dlsym(qc, "kCAFilterClearIconBlendMode") : NULL;
        if (sym) {
            CFTypeRef ref = *(CFTypeRef *)sym;
            if (ref && CFGetTypeID(ref) == CFStringGetTypeID()) {
                name = [(__bridge NSString *)ref copy];
            }
        }
        if (!name) {
            name = @"clearIconBlendMode";
        }
    });
    return name;
}

static NSString * _Nullable DKScreenBlendModeName(void) {
    static NSString *name = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        void *qc = dlopen("/System/Library/Frameworks/QuartzCore.framework/QuartzCore", RTLD_LAZY);
        void *sym = qc ? dlsym(qc, "kCAFilterScreenBlendMode") : NULL;
        if (sym) {
            CFTypeRef ref = *(CFTypeRef *)sym;
            if (ref && CFGetTypeID(ref) == CFStringGetTypeID()) {
                name = [(__bridge NSString *)ref copy];
            }
        }
        if (!name) {
            name = @"screenBlendMode";
        }
    });
    return name;
}

static BOOL DKColorsApproximatelyEqual(NSColor * _Nullable a, NSColor * _Nullable b) {
    if (a == b) return YES;
    if (!a || !b) return NO;
    NSColor *sa = [a colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    NSColor *sb = [b colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    if (!sa || !sb) return [a isEqual:b];
    return fabs(sa.redComponent - sb.redComponent) < 0.004 &&
           fabs(sa.greenComponent - sb.greenComponent) < 0.004 &&
           fabs(sa.blueComponent - sb.blueComponent) < 0.004 &&
           fabs(sa.alphaComponent - sb.alphaComponent) < 0.004;
}

static BOOL DKSystemAccentIsMulticolor(void) {
    // macOS stores AppleAccentColor in global domain only when a non-multicolor accent is picked.
    CFPropertyListRef val = CFPreferencesCopyAppValue(CFSTR("AppleAccentColor"), kCFPreferencesAnyApplication);
    if (!val) return YES;
    CFRelease(val);
    return NO;
}

#pragma mark - DKIconAppearanceMonitor

@interface DKIconAppearanceMonitor ()
@property (nonatomic, assign, readwrite) DKIconAppearanceStyle style;
@property (nonatomic, assign, readwrite) uint32_t rawIconAppearanceTheme;
@property (nonatomic, assign, readwrite) uint32_t rawIconTintColorName;
@property (nonatomic, assign, readwrite) uint32_t rawAppearanceTheme;
@property (nonatomic, assign, readwrite) uint32_t changeCount;
@property (nonatomic, assign, readwrite) BOOL isTintColorMulticolor;
@property (nonatomic, strong, readwrite, nullable) NSColor *tintColor;
@property (nonatomic, strong, readwrite, nullable) NSColor *folderTintColor;

@property (nonatomic, assign) BOOL started;
@property (nonatomic, strong, nullable) NSNotificationCenter *slsCenter;
@property (nonatomic, copy, nullable) NSString *slsNotificationName;
@property (nonatomic, assign) BOOL pendingCoalescedRefresh;
@end

@implementation DKIconAppearanceMonitor

+ (DKIconAppearanceMonitor *)sharedMonitor {
    static DKIconAppearanceMonitor *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[DKIconAppearanceMonitor alloc] init];
        [instance refreshNow];
    });
    return instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        DKEnsureIconFrameworksLoaded();
        _style = DKIconAppearanceStyleDefaultLight;
        _rawIconAppearanceTheme = 1;
        _rawIconTintColorName = 0;
        _rawAppearanceTheme = 0;
        _isTintColorMulticolor = YES;
    }
    return self;
}

- (void)dealloc {
    [self stop];
}

#pragma mark - Exact Dock.app Mapping Tables (0x100169f48..0x10016ab50)

+ (DKIconAppearanceStyle)styleForIconAppearanceTheme:(uint32_t)iconAppearanceTheme
                                     appearanceTheme:(uint32_t)appearanceTheme {
    // Exact jump table at 0x100029d78 (Dock.app 0x100169f48..0x100169fc8):
    BOOL dark = (appearanceTheme != 0);
    switch (iconAppearanceTheme) {
        case 0: // Default Automatic
            return dark ? DKIconAppearanceStyleDefaultDark : DKIconAppearanceStyleDefaultLight;
        case 1: // Default Light
            return DKIconAppearanceStyleDefaultLight;
        case 2: // Dark
            return DKIconAppearanceStyleDefaultDark;
        case 3: // Clear Automatic
            return dark ? DKIconAppearanceStyleClearDark : DKIconAppearanceStyleClearLight;
        case 4: // Clear Light
            return DKIconAppearanceStyleClearLight;
        case 5: // Clear Dark
            return DKIconAppearanceStyleClearDark;
        case 6: // Tinted Automatic
            return dark ? DKIconAppearanceStyleTintedDark : DKIconAppearanceStyleTintedLight;
        case 7: // Tinted Light
            return DKIconAppearanceStyleTintedLight;
        case 8: // Tinted Dark
            return DKIconAppearanceStyleTintedDark;
        default:
            return DKIconAppearanceStyleDefaultLight;
    }
}

+ (nullable NSColor *)resolvedColorForTintColorName:(uint32_t)tintColorName
                                     otherTintColor:(nullable CGColorRef)otherTintColor
                                     darkAppearance:(BOOL)darkAppearance
                                    outIsMulticolor:(nullable BOOL *)outIsMulticolor {
    DKEnsureIconFrameworksLoaded();
    if (outIsMulticolor) *outIsMulticolor = NO;

    // Exact jump table at 0x100029d9c (Dock.app 0x10016a094..0x10016a3e8):
    // 0 = Automatic/Accent, 1 = Control Accent Enclosure, 2..9 = IFColor systemColor, 10 = otherIconTintColor.
    if (tintColorName == 0) {
        if (outIsMulticolor) *outIsMulticolor = DKSystemAccentIsMulticolor();
        NSColor *accent = [NSColor.controlAccentColor colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
        return accent ?: [NSColor colorWithSRGBRed:0.0 green:0.533 blue:1.0 alpha:1.0];
    }
    if (tintColorName == 1) {
        NSColor *accent = [NSColor.controlAccentColor colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
        return accent ?: [NSColor colorWithSRGBRed:0.0 green:0.533 blue:1.0 alpha:1.0];
    }
    if (tintColorName == 10) {
        if (otherTintColor) {
            NSColor *c = [NSColor colorWithCGColor:otherTintColor];
            if (c) return [c colorUsingColorSpace:NSColorSpace.sRGBColorSpace] ?: c;
        }
        return [NSColor colorWithWhite:1.0 alpha:1.0];
    }

    // Map tintColorName 2..9 -> IFColor systemColor enum (exact 0x10016a0f0..0x10016a29c):
    NSInteger ifSystemColor = -1;
    switch (tintColorName) {
        case 2: ifSystemColor = 0;  break; // Red
        case 3: ifSystemColor = 1;  break; // Orange
        case 4: ifSystemColor = 2;  break; // Yellow
        case 5: ifSystemColor = 3;  break; // Green
        case 6: ifSystemColor = 7;  break; // Blue
        case 7: ifSystemColor = 9;  break; // Purple
        case 8: ifSystemColor = 10; break; // Pink
        case 9: ifSystemColor = 13; break; // Graphite
        default:
            return [NSColor colorWithWhite:1.0 alpha:1.0];
    }

    Class ifColorCls = NSClassFromString(@"IFColor");
    if (ifColorCls) {
        id<DKIFColorSPI> ifc = [(id<DKIFColorSPI>)[ifColorCls alloc]
            initWithSystemColor:ifSystemColor
                     appearance:(darkAppearance ? 1 : 0)
                       contrast:0
                       vibrancy:0];
        if (ifc && [ifc respondsToSelector:@selector(cgColor)]) {
            CGColorRef cg = ifc.cgColor;
            if (cg) {
                NSColor *nsc = [NSColor colorWithCGColor:cg];
                if (nsc) return [nsc colorUsingColorSpace:NSColorSpace.sRGBColorSpace] ?: nsc;
            }
        }
    }

    // Calibrated sRGB fallback matching macOS 26 IFColor values if IconFoundation is unavailable
    switch (tintColorName) {
        case 2: return [NSColor colorWithSRGBRed:1.000 green:0.220 blue:0.235 alpha:1.0];
        case 3: return [NSColor colorWithSRGBRed:1.000 green:0.553 blue:0.157 alpha:1.0];
        case 4: return [NSColor colorWithSRGBRed:1.000 green:0.800 blue:0.000 alpha:1.0];
        case 5: return [NSColor colorWithSRGBRed:0.204 green:0.780 blue:0.349 alpha:1.0];
        case 6: return [NSColor colorWithSRGBRed:0.000 green:0.533 blue:1.000 alpha:1.0];
        case 7: return [NSColor colorWithSRGBRed:0.796 green:0.188 blue:0.878 alpha:1.0];
        case 8: return [NSColor colorWithSRGBRed:1.000 green:0.176 blue:0.333 alpha:1.0];
        case 9: return [NSColor colorWithSRGBRed:0.557 green:0.557 blue:0.576 alpha:1.0];
        default: return [NSColor colorWithWhite:1.0 alpha:1.0];
    }
}

+ (NSInteger)descriptorAppearanceForStyle:(DKIconAppearanceStyle)style {
    // Exact lookup table 0x100262a88: Light(0) for {0,2,4}, Dark(1) for {1,3,5}.
    return (style & 1) ? 1 : 0;
}

+ (NSInteger)descriptorAppearanceVariantForStyle:(DKIconAppearanceStyle)style
                                forGlassBackdrop:(BOOL)forGlassBackdrop {
    // Exact lookup table 0x100262ab0 + 0x10016aa6c:
    // mitigatedIconDescription: 0,0 -> 0; 2,3 -> 3; 4,5 -> 2.
    // iconDescription (glass):  style == 4 (TintedLight) overrides variant to 3 (Clear)!
    switch (style) {
        case DKIconAppearanceStyleDefaultLight:
        case DKIconAppearanceStyleDefaultDark:
            return 0;
        case DKIconAppearanceStyleClearLight:
        case DKIconAppearanceStyleClearDark:
            return 3;
        case DKIconAppearanceStyleTintedLight:
            return forGlassBackdrop ? 3 : 2;
        case DKIconAppearanceStyleTintedDark:
            return 2;
    }
    return 0;
}

+ (NSInteger)descriptorBackgroundForStyle:(DKIconAppearanceStyle)style
                         forGlassBackdrop:(BOOL)forGlassBackdrop {
    // Exact 0x10016aaa4..0x10016aac8: iconDescription sets background=1 for styles 2..5.
    if (forGlassBackdrop && style >= DKIconAppearanceStyleClearLight) {
        return 1;
    }
    return 0;
}

#pragma mark - Computed Properties (Exact 0x10016a764..0x10016acaa)

- (BOOL)isDarkIconAppearance {
    return (self.style & 1) != 0;
}

- (BOOL)requiresGlassBackground {
    // Exact 0x10016a7b0: style > 1
    return self.style >= DKIconAppearanceStyleClearLight;
}

- (BOOL)glassUsesDarkColorScheme {
    // Exact 0x10016abec: style & 1
    return (self.style & 1) != 0;
}

- (nullable NSColor *)glassTintColor {
    // Exact 0x10016a868: returns tintColor ONLY for style == TintedLight (4)
    if (self.style == DKIconAppearanceStyleTintedLight) {
        return self.tintColor;
    }
    return nil;
}

- (nullable NSString *)iconCompositingFilterName {
    // Exact 0x10016ac54..0x10016aca4:
    // styles 2,3,4 -> kCAFilterClearIconBlendMode; style 5 -> kCAFilterScreenBlendMode; 0,1 -> nil.
    switch (self.style) {
        case DKIconAppearanceStyleClearLight:
        case DKIconAppearanceStyleClearDark:
        case DKIconAppearanceStyleTintedLight:
            return DKClearIconBlendModeName();
        case DKIconAppearanceStyleTintedDark:
            return DKScreenBlendModeName();
        case DKIconAppearanceStyleDefaultLight:
        case DKIconAppearanceStyleDefaultDark:
        default:
            return nil;
    }
}

- (BOOL)allowsColorMatchingForGlassIcon {
    // Exact 0x1000a1048..0x1000a10c8: NO when clearIconBlendMode is active, YES otherwise.
    return !(self.style == DKIconAppearanceStyleClearLight ||
             self.style == DKIconAppearanceStyleClearDark ||
             self.style == DKIconAppearanceStyleTintedLight);
}

- (BOOL)prefersHighDynamicRangeForGlassIcon {
    // Exact 0x1000a10a0..0x1000a10bc: ConstrainedHigh when glass + !clearIconBlendMode (TintedDark).
    return (self.style == DKIconAppearanceStyleTintedDark);
}

#pragma mark - Observation & Refresh

- (void)start {
    if (self.started) return;
    self.started = YES;
    [self refreshNow];

    // 1. Primary macOS 26/27 SkyLight coordinated notification center (exact 0x100169064)
    void *sl = DKLoadSkyLightHandle();
    if (sl) {
        DKSLSCoordinatedCenterFn getCenter = (DKSLSCoordinatedCenterFn)dlsym(sl, "SLSCoordinatedLocalNotificationCenter");
        void *nameSym = dlsym(sl, "kSLSCoordinatedIconAppearanceConfigurationChangeNotificationName");
        NSNotificationCenter *center = getCenter ? getCenter() : nil;
        NSString *notifName = nil;
        if (nameSym) {
            CFTypeRef ref = *(CFTypeRef *)nameSym;
            if (ref && CFGetTypeID(ref) == CFStringGetTypeID()) {
                notifName = [(__bridge NSString *)ref copy];
            }
        }
        if (center && [center isKindOfClass:[NSNotificationCenter class]] && notifName.length > 0) {
            self.slsCenter = center;
            self.slsNotificationName = notifName;
            [center addObserver:self
                       selector:@selector(handleSystemIconAppearanceNotification:)
                           name:notifName
                         object:nil];
        }
    }

    // 2. Distributed theme & accent color notifications (covers Light/Dark Auto & Accent changes)
    NSDistributedNotificationCenter *dnc = NSDistributedNotificationCenter.defaultCenter;
    [dnc addObserver:self
            selector:@selector(handleSystemIconAppearanceNotification:)
                name:@"AppleInterfaceThemeChangedNotification"
              object:nil];
    [dnc addObserver:self
            selector:@selector(handleSystemIconAppearanceNotification:)
                name:@"AppleColorPreferencesChangedNotification"
              object:nil];
    [dnc addObserver:self
            selector:@selector(handleSystemIconAppearanceNotification:)
                name:@"AppleAquaColorVariantChanged"
              object:nil];
}

- (void)stop {
    if (!self.started) return;
    self.started = NO;
    if (self.slsCenter && self.slsNotificationName) {
        [self.slsCenter removeObserver:self name:self.slsNotificationName object:nil];
    }
    self.slsCenter = nil;
    self.slsNotificationName = nil;
    [NSDistributedNotificationCenter.defaultCenter removeObserver:self];
}

- (void)handleSystemIconAppearanceNotification:(NSNotification *)note {
    (void)note;
    if (self.pendingCoalescedRefresh) return;
    self.pendingCoalescedRefresh = YES;
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) s = weakSelf;
        if (!s) return;
        s.pendingCoalescedRefresh = NO;
        BOOL changed = [s refreshNow];
        if (changed) {
            if (s.onChange) s.onChange(s);
            [NSNotificationCenter.defaultCenter postNotificationName:DKIconAppearanceDidChangeNotification object:s];
        }
    });
}

- (BOOL)refreshNow {
    DKEnsureIconFrameworksLoaded();
    Class slsCls = NSClassFromString(@"SLSIconAppearanceConfiguration");
    if (slsCls && [slsCls respondsToSelector:@selector(fetchCurrentIconAppearanceConfiguration)]) {
        id<DKSLSIconAppearanceConfigurationSPI> cfg = [(Class<DKSLSIconAppearanceConfigurationSPI>)slsCls fetchCurrentIconAppearanceConfiguration];
        if (cfg) {
            uint32_t iTheme = cfg.iconAppearanceTheme;
            uint32_t tName = cfg.iconTintColorName;
            CGColorRef other = cfg.otherIconTintColor;
            uint32_t aTheme = cfg.appearanceTheme;
            return [self applyStateWithIconAppearanceTheme:iTheme
                                             tintColorName:tName
                                            otherTintColor:other
                                           appearanceTheme:aTheme];
        }
    }

    // Fallback on pre-macOS-26 systems: follow system Dark/Light mode
    NSAppearance *app = NSApp.effectiveAppearance;
    BOOL dark = app && [[app bestMatchFromAppearancesWithNames:@[NSAppearanceNameDarkAqua, NSAppearanceNameAqua]]
                        isEqualToString:NSAppearanceNameDarkAqua];
    return [self applyStateWithIconAppearanceTheme:(dark ? 2 : 1)
                                     tintColorName:0
                                    otherTintColor:NULL
                                   appearanceTheme:(dark ? 1 : 0)];
}

- (void)applyIconAppearanceTheme:(uint32_t)iconAppearanceTheme
                   tintColorName:(uint32_t)tintColorName
                  otherTintColor:(nullable CGColorRef)otherTintColor
                 appearanceTheme:(uint32_t)appearanceTheme {
    [self applyStateWithIconAppearanceTheme:iconAppearanceTheme
                              tintColorName:tintColorName
                             otherTintColor:otherTintColor
                            appearanceTheme:appearanceTheme];
}

- (BOOL)applyStateWithIconAppearanceTheme:(uint32_t)iconAppearanceTheme
                            tintColorName:(uint32_t)tintColorName
                           otherTintColor:(nullable CGColorRef)otherTintColor
                          appearanceTheme:(uint32_t)appearanceTheme {
    DKIconAppearanceStyle nextStyle = [DKIconAppearanceMonitor styleForIconAppearanceTheme:iconAppearanceTheme
                                                                           appearanceTheme:appearanceTheme];
    BOOL darkApp = (appearanceTheme != 0);
    BOOL isMulti = NO;
    NSColor *resolved = [DKIconAppearanceMonitor resolvedColorForTintColorName:tintColorName
                                                                otherTintColor:otherTintColor
                                                                darkAppearance:darkApp
                                                               outIsMulticolor:&isMulti];

    // Exact 0x10016a68c..0x10016a6e8:
    // - tintColor is active only for TintedLight (4) & TintedDark (5)
    // - folderTintColor (mitigatedIconDescription) is active for Tinted OR whenever !isMulti
    BOOL isTinted = (nextStyle == DKIconAppearanceStyleTintedLight || nextStyle == DKIconAppearanceStyleTintedDark);
    NSColor *nextTint = isTinted ? resolved : nil;
    NSColor *nextFolderTint = (isTinted || !isMulti) ? resolved : nil;

    BOOL changed = (nextStyle != self.style) ||
                   (iconAppearanceTheme != self.rawIconAppearanceTheme) ||
                   (tintColorName != self.rawIconTintColorName) ||
                   (appearanceTheme != self.rawAppearanceTheme) ||
                   (isMulti != self.isTintColorMulticolor) ||
                   !DKColorsApproximatelyEqual(nextTint, self.tintColor) ||
                   !DKColorsApproximatelyEqual(nextFolderTint, self.folderTintColor);

    self.style = nextStyle;
    self.rawIconAppearanceTheme = iconAppearanceTheme;
    self.rawIconTintColorName = tintColorName;
    self.rawAppearanceTheme = appearanceTheme;
    self.isTintColorMulticolor = isMulti;
    self.tintColor = nextTint;
    self.folderTintColor = nextFolderTint;
    if (changed) {
        self.changeCount += 1;
    }
    return changed;
}

#pragma mark - Live Glass Eligibility

- (BOOL)shouldUseLiveGlassBackdropForTileKind:(DKTileKind)kind
                             bundleIdentifier:(nullable NSString *)bundleID
                                     isBroken:(BOOL)isBroken
                                festiveFinder:(BOOL)festiveFinder {
    if (!self.requiresGlassBackground || isBroken) return NO;
    if (kind != DKTileKindApplication && kind != DKTileKindRecentApp) return NO;
    if (festiveFinder && [bundleID isEqualToString:@"com.apple.finder"]) return NO;
    // Live Calendar & Live Clock render custom dynamic faces directly (glass-aware in DKTrashMonitor).
    if ([bundleID isEqualToString:@"com.apple.iCal"] ||
        [bundleID isEqualToString:@"com.apple.clock"]) {
        return NO;
    }
    return YES;
}

#pragma mark - IconServices Rendering (Exact Dock.app 0x10003dfc8 Pipeline)

- (nullable id<DKISImageDescriptorSPI>)buildDescriptorWithPointSize:(CGFloat)ptSize
                                                              scale:(CGFloat)scale
                                                   forGlassBackdrop:(BOOL)forGlassBackdrop {
    DKEnsureIconFrameworksLoaded();
    Class descCls = NSClassFromString(@"ISImageDescriptor");
    if (!descCls) return nil;

    id<DKISImageDescriptorSPI> desc = [[descCls alloc] init];
    if (!desc) return nil;

    CGFloat side = MAX(32.0, ptSize);
    desc.size = CGSizeMake(side, side);
    desc.scale = (scale >= 1.0) ? scale : 2.0;

    NSInteger appVal = [DKIconAppearanceMonitor descriptorAppearanceForStyle:self.style];
    NSInteger varVal = [DKIconAppearanceMonitor descriptorAppearanceVariantForStyle:self.style
                                                                   forGlassBackdrop:forGlassBackdrop];
    NSInteger bgVal  = [DKIconAppearanceMonitor descriptorBackgroundForStyle:self.style
                                                            forGlassBackdrop:forGlassBackdrop];

    if ([desc respondsToSelector:@selector(setAppearance:)]) {
        desc.appearance = appVal;
    }
    if ([desc respondsToSelector:@selector(setAppearanceVariant:)]) {
        desc.appearanceVariant = varVal;
    }
    if (bgVal != 0 && [desc respondsToSelector:@selector(setBackground:)]) {
        desc.background = bgVal;
    }

    NSColor *tint = forGlassBackdrop ? self.tintColor : self.folderTintColor;
    if (tint && [desc respondsToSelector:@selector(setTintColor:)]) {
        Class ifColorCls = NSClassFromString(@"IFColor");
        if (ifColorCls) {
            id<DKIFColorSPI> ifColor = [(id<DKIFColorSPI>)[ifColorCls alloc] initWithCGColor:tint.CGColor];
            if (ifColor) {
                desc.tintColor = ifColor;
            }
        }
    }
    return desc;
}

- (nullable CGImageRef)copyCGImageForFilePath:(NSString *)path
                                         size:(CGFloat)ptSize
                             forGlassBackdrop:(BOOL)forGlassBackdrop {
    if (path.length == 0) return NULL;
    DKEnsureIconFrameworksLoaded();

    Class isIconCls = NSClassFromString(@"ISIcon");
    if (isIconCls) {
        NSURL *url = [NSURL fileURLWithPath:path];
        id<DKISIconSPI> icon = [(id<DKISIconSPI>)[isIconCls alloc] initWithURL:url];
        id<DKISImageDescriptorSPI> desc = [self buildDescriptorWithPointSize:ptSize
                                                                       scale:2.0
                                                            forGlassBackdrop:forGlassBackdrop];
        if (icon && desc) {
            if ([icon respondsToSelector:@selector(prepareImagesForImageDescriptors:)]) {
                [icon prepareImagesForImageDescriptors:@[desc]];
            }
            id<DKISImageSPI> isImg = [icon imageForImageDescriptor:desc];
            CGImageRef cg = (isImg && [isImg respondsToSelector:@selector(CGImage)]) ? isImg.CGImage : NULL;
            if (cg && CGImageGetWidth(cg) > 0 && CGImageGetHeight(cg) > 0) {
                CGImageRetain(cg);
                return cg;
            }
        }
    }

    // Safe fallback via NSWorkspace
    NSImage *wsImg = [NSWorkspace.sharedWorkspace iconForFile:path];
    if (!wsImg) return NULL;
    NSRect proposed = NSMakeRect(0.0, 0.0, ptSize, ptSize);
    NSAffineTransform *scale2x = [NSAffineTransform transform];
    [scale2x scaleBy:2.0];
    CGImageRef cg = [wsImg CGImageForProposedRect:&proposed
                                          context:nil
                                            hints:@{ NSImageHintCTM: scale2x }];
    if (!cg) {
        cg = [wsImg CGImageForProposedRect:&proposed context:nil hints:nil];
    }
    if (cg) CGImageRetain(cg);
    return cg;
}

- (nullable NSImage *)iconForFilePath:(NSString *)path
                                 size:(CGFloat)ptSize
                     forGlassBackdrop:(BOOL)forGlassBackdrop {
    CGImageRef cg = [self copyCGImageForFilePath:path size:ptSize forGlassBackdrop:forGlassBackdrop];
    if (!cg) {
        return path.length > 0 ? [NSWorkspace.sharedWorkspace iconForFile:path] : nil;
    }
    CGFloat logical = MAX(32.0, ptSize);
    NSImage *img = [[NSImage alloc] initWithCGImage:cg size:NSMakeSize(logical, logical)];
    CGImageRelease(cg);
    return img;
}

#pragma mark - Custom Icon Adaptation (Festive Finder / Custom Artwork in Clear & Tinted Modes)

- (NSImage *)styledCustomIconFromImage:(NSImage *)baseImage size:(CGFloat)ptSize {
    if (!baseImage) return baseImage;
    if (self.style == DKIconAppearanceStyleDefaultLight || self.style == DKIconAppearanceStyleDefaultDark) {
        return baseImage;
    }

    CGFloat dim = MAX(128.0, ptSize);
    NSRect proposed = NSMakeRect(0.0, 0.0, dim, dim);
    NSAffineTransform *scale2x = [NSAffineTransform transform];
    [scale2x scaleBy:2.0];
    CGImageRef srcCG = [baseImage CGImageForProposedRect:&proposed
                                                 context:nil
                                                   hints:@{ NSImageHintCTM: scale2x }];
    if (!srcCG) srcCG = [baseImage CGImageForProposedRect:&proposed context:nil hints:nil];
    if (!srcCG) return baseImage;

    CIImage *ci = [CIImage imageWithCGImage:srcCG];
    if (!ci) return baseImage;

    BOOL isDark = self.isDarkIconAppearance;
    BOOL isTinted = (self.style == DKIconAppearanceStyleTintedLight || self.style == DKIconAppearanceStyleTintedDark);
    NSColor *tint = isTinted
        ? (self.tintColor ?: [NSColor colorWithSRGBRed:0.55 green:0.55 blue:0.58 alpha:1.0])
        : (isDark ? [NSColor colorWithSRGBRed:0.64 green:0.66 blue:0.70 alpha:1.0]
                  : [NSColor colorWithSRGBRed:0.86 green:0.88 blue:0.92 alpha:1.0]);
    NSColor *srgb = [tint colorUsingColorSpace:NSColorSpace.sRGBColorSpace] ?: tint;

    CIFilter *mono = [CIFilter filterWithName:@"CIColorMonochrome"];
    [mono setValue:ci forKey:kCIInputImageKey];
    [mono setValue:[CIColor colorWithRed:srgb.redComponent green:srgb.greenComponent blue:srgb.blueComponent alpha:1.0]
            forKey:kCIInputColorKey];
    [mono setValue:@(isTinted ? 0.92 : 0.88) forKey:kCIInputIntensityKey];
    CIImage *outCI = mono.outputImage ?: ci;

    if (isDark) {
        CIFilter *ctrl = [CIFilter filterWithName:@"CIColorControls"];
        [ctrl setValue:outCI forKey:kCIInputImageKey];
        [ctrl setValue:@(-0.18) forKey:kCIInputBrightnessKey];
        [ctrl setValue:@(1.12) forKey:kCIInputContrastKey];
        if (ctrl.outputImage) outCI = ctrl.outputImage;
    }

    static CIContext *sharedCIContext = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        sharedCIContext = [CIContext contextWithOptions:@{ kCIContextUseSoftwareRenderer: @NO }];
    });
    CGImageRef outCG = [sharedCIContext createCGImage:outCI fromRect:ci.extent];
    if (!outCG) return baseImage;

    NSImage *result = [[NSImage alloc] initWithCGImage:outCG size:NSMakeSize(dim, dim)];
    CGImageRelease(outCG);
    return result;
}

@end
