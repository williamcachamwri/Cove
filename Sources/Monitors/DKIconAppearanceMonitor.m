#import "DKIconAppearanceMonitor.h"
#import <QuartzCore/QuartzCore.h>
#import <CoreImage/CoreImage.h>
#import <dlfcn.h>
#import <math.h>
#import <objc/message.h>
#import <stdatomic.h>

NSNotificationName const DKIconAppearanceDidChangeNotification = @"DKIconAppearanceDidChangeNotification";
NSNotificationName const DKGlassAppearanceDidChangeNotification = @"DKGlassAppearanceDidChangeNotification";
NSString * const DKIconAppearanceGlassOnlyKey = @"glassOnly";
NSString * const DKIconAppearanceFoldersOnlyKey = @"foldersOnly";

#pragma mark - ARC-Safe Private SPI Protocols (SkyLight / IconServices / IconFoundation)

@protocol DKSLSIconAppearanceConfigurationSPI <NSObject>
+ (nullable id<DKSLSIconAppearanceConfigurationSPI>)fetchCurrentIconAppearanceConfiguration;
@property (nonatomic, readonly) uint32_t iconAppearanceTheme;
@property (nonatomic, readonly) uint32_t iconTintColorName;
@property (nonatomic, readonly, nullable) CGColorRef otherIconTintColor;
@property (nonatomic, readonly) uint32_t appearanceTheme;
@optional
@property (nonatomic, readonly, nullable) CGColorRef resolvedIconTintColor;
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

#pragma mark - Cached CGImage Wrapper

@interface DKCachedCGImage : NSObject
@property (nonatomic, readonly) CGImageRef cgImage;
- (instancetype)initWithCGImage:(CGImageRef)cgImage;
@end

@implementation DKCachedCGImage
- (instancetype)initWithCGImage:(CGImageRef)cgImage {
    self = [super init];
    if (self) {
        _cgImage = CGImageRetain(cgImage);
    }
    return self;
}
- (void)dealloc {
    if (_cgImage) {
        CGImageRelease(_cgImage);
        _cgImage = NULL;
    }
}
@end

#pragma mark - Dynamic Framework & Symbol Loading

typedef NSNotificationCenter * _Nullable (*DKSLSCoordinatedCenterFn)(void);
typedef dispatch_block_t _Nullable (*DKSLSCopyContinuationBlockFn)(void);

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

static NSString * _Nullable DKResolveSkyLightStringConstant(const char *symbolName) {
    void *sl = DKLoadSkyLightHandle();
    if (!sl || !symbolName) return nil;
    void *sym = dlsym(sl, symbolName);
    if (!sym) return nil;
    CFTypeRef ref = *(CFTypeRef *)sym;
    if (ref && CFGetTypeID(ref) == CFStringGetTypeID()) {
        return [(__bridge NSString *)ref copy];
    }
    return nil;
}

static NSString * _Nullable DKClearIconBlendModeName(void) {
    static NSString *name = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        // kCAFilterClearIconBlendMode was introduced in macOS 27 QuartzCore; macOS 26 Tahoe
        // uses kCAFilterScreenBlendMode instead. Do NOT probe via [CAFilter filterWithName:]
        // because CAFilter accepts arbitrary unknown strings and returns a non-nil object.
        void *qc = dlopen("/System/Library/Frameworks/QuartzCore.framework/QuartzCore", RTLD_LAZY);
        void *sym = qc ? dlsym(qc, "kCAFilterClearIconBlendMode") : NULL;
        if (sym) {
            CFTypeRef ref = *(CFTypeRef *)sym;
            if (ref && CFGetTypeID(ref) == CFStringGetTypeID()) {
                name = [(__bridge NSString *)ref copy];
            }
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

static CGFloat DKReadLiveGlassTintAmount(void) {
    CFPreferencesAppSynchronize(kCFPreferencesAnyApplication);
    CFPropertyListRef val = CFPreferencesCopyAppValue(CFSTR("NSGlassTintAmount"), kCFPreferencesAnyApplication);
    CGFloat amount = 0.0;
    if (val) {
        if (CFGetTypeID(val) == CFNumberGetTypeID()) {
            double d = 0.0;
            if (CFNumberGetValue((CFNumberRef)val, kCFNumberDoubleType, &d)) {
                amount = (CGFloat)fmin(1.0, fmax(0.0, d));
            }
        } else if (CFGetTypeID(val) == CFStringGetTypeID()) {
            double d = [(__bridge NSString *)val doubleValue];
            amount = (CGFloat)fmin(1.0, fmax(0.0, d));
        }
        CFRelease(val);
    }
    return amount;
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

static NSString *DKColorHexKey(NSColor * _Nullable color) {
    if (!color) return @"none";
    NSColor *s = [color colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    if (!s) return @"none";
    unsigned r = (unsigned)lround(fmin(1.0, fmax(0.0, s.redComponent)) * 255.0);
    unsigned g = (unsigned)lround(fmin(1.0, fmax(0.0, s.greenComponent)) * 255.0);
    unsigned b = (unsigned)lround(fmin(1.0, fmax(0.0, s.blueComponent)) * 255.0);
    return [NSString stringWithFormat:@"%02x%02x%02x", r, g, b];
}

static BOOL DKSystemAccentIsMulticolor(void) {
    CFPreferencesAppSynchronize(kCFPreferencesAnyApplication);
    CFPropertyListRef val = CFPreferencesCopyAppValue(CFSTR("AppleAccentColor"), kCFPreferencesAnyApplication);
    if (!val) return YES;
    CFRelease(val);
    return NO;
}

static BOOL DKPathIsFolderNotBundle(NSString *path) {
    if (path.length == 0) return NO;
    if ([path.pathExtension.lowercaseString isEqualToString:@"app"]) return NO;
    BOOL isDir = NO;
    if (![NSFileManager.defaultManager fileExistsAtPath:path isDirectory:&isDir] || !isDir) {
        return NO;
    }
    return ![NSWorkspace.sharedWorkspace isFilePackageAtPath:path];
}

#pragma mark - DKIconAppearanceMonitor

@interface DKIconAppearanceMonitor () {
    _Atomic uint64_t _prewarmGeneration;
}
@property (nonatomic, assign, readwrite) DKIconAppearanceStyle style;
@property (nonatomic, assign, readwrite) uint32_t rawIconAppearanceTheme;
@property (nonatomic, assign, readwrite) uint32_t rawIconTintColorName;
@property (nonatomic, assign, readwrite) uint32_t rawAppearanceTheme;
@property (nonatomic, assign, readwrite) uint32_t changeCount;
@property (nonatomic, assign, readwrite) CGFloat glassTintAmount;
@property (nonatomic, assign, readwrite) BOOL isTintColorMulticolor;
@property (nonatomic, strong, readwrite, nullable) NSColor *tintColor;
@property (nonatomic, strong, readwrite, nullable) NSColor *folderTintColor;

@property (nonatomic, assign) BOOL started;
@property (nonatomic, strong, nullable) NSNotificationCenter *slsCenter;
@property (nonatomic, copy, nullable) NSString *slsIconNotifName;
@property (nonatomic, copy, nullable) NSString *slsGlassNotifName;
@property (nonatomic, strong) NSCache<NSString *, DKCachedCGImage *> *imageCache;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSMutableSet<NSString *> *> *cacheKeysByPath;
@property (nonatomic, strong) NSLock *cacheIndexLock;
@property (nonatomic, strong) dispatch_queue_t prewarmQueue;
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
        _backingScaleFactor = NSThread.isMainThread ? NSScreen.mainScreen.backingScaleFactor : 2.0;
        if (_backingScaleFactor <= 0.0) _backingScaleFactor = 2.0;
        _style = DKIconAppearanceStyleDefaultLight;
        _rawIconAppearanceTheme = 1;
        _rawIconTintColorName = 0;
        _rawAppearanceTheme = 0;
        _glassTintAmount = DKReadLiveGlassTintAmount();
        _isTintColorMulticolor = YES;

        _imageCache = [[NSCache alloc] init];
        _imageCache.countLimit = 480;
        _cacheKeysByPath = [NSMutableDictionary dictionary];
        _cacheIndexLock = [[NSLock alloc] init];
        dispatch_queue_attr_t attr = dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_CONCURRENT,
                                                                            QOS_CLASS_USER_INTERACTIVE,
                                                                            0);
        _prewarmQueue = dispatch_queue_create("com.william.cove.icon-prewarm", attr);
        atomic_init(&_prewarmGeneration, 0);
    }
    return self;
}

- (void)dealloc {
    [self stop];
}

#pragma mark - Exact Dock.app Mapping Tables (0x100169f48..0x10016ab50)

+ (BOOL)systemSupportsIconAppearance {
    DKEnsureIconFrameworksLoaded();
    return NSClassFromString(@"SLSIconAppearanceConfiguration") != Nil;
}

+ (BOOL)supportsClearIconBlendMode {
    return DKClearIconBlendModeName() != nil;
}

+ (nullable NSString *)compositingFilterNameForStyle:(DKIconAppearanceStyle)style
                          supportsClearIconBlendMode:(BOOL)supportsClear {
    switch (style) {
        case DKIconAppearanceStyleClearLight:
        case DKIconAppearanceStyleClearDark:
        case DKIconAppearanceStyleTintedLight:
            if (supportsClear) {
                return DKClearIconBlendModeName() ?: @"clearIconBlendMode";
            }
            // macOS 26 Tahoe Dock.app uses kCAFilterScreenBlendMode for Clear & Tinted glass icons.
            return DKScreenBlendModeName();
        case DKIconAppearanceStyleTintedDark:
            return DKScreenBlendModeName();
        case DKIconAppearanceStyleDefaultLight:
        case DKIconAppearanceStyleDefaultDark:
        default:
            return nil;
    }
}

+ (uint32_t)fallbackIconAppearanceThemeForDarkAppearance:(BOOL)dark
                            supportsSystemIconAppearance:(BOOL)supported {
    // macOS 14 & 15 have no Dark/Clear/Tinted system app icon themes: icons remain standard Default Light (1).
    if (!supported) return 1;
    return dark ? 2 : 1;
}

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
    if ([ifColorCls instancesRespondToSelector:@selector(initWithSystemColor:appearance:contrast:vibrancy:)]) {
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
    return (style & 1) ? 1 : 0;
}

+ (NSInteger)descriptorAppearanceVariantForStyle:(DKIconAppearanceStyle)style
                                forGlassBackdrop:(BOOL)forGlassBackdrop {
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
    if (forGlassBackdrop && style >= DKIconAppearanceStyleClearLight) {
        return 1;
    }
    return 0;
}

+ (BOOL)transitionNeedsGlassOnlyFromStyle:(DKIconAppearanceStyle)oldStyle
                                  toStyle:(DKIconAppearanceStyle)newStyle {
    // Exact Dock.app iconAppearanceDidChange:glassOnlyNeedsToChange: optimization:
    // ClearLight (2), ClearDark (3), and TintedLight (4) all use identical clearIconBlendMode
    // foreground glyphs (appearanceVariant=3, bg=1, tint=nil). Only the live NSGlassEffectView
    // backdrop tintColor and light/dark scheme change!
    BOOL oldIsClearGlyph = (oldStyle == DKIconAppearanceStyleClearLight ||
                            oldStyle == DKIconAppearanceStyleClearDark ||
                            oldStyle == DKIconAppearanceStyleTintedLight);
    BOOL newIsClearGlyph = (newStyle == DKIconAppearanceStyleClearLight ||
                            newStyle == DKIconAppearanceStyleClearDark ||
                            newStyle == DKIconAppearanceStyleTintedLight);
    return oldIsClearGlyph && newIsClearGlyph;
}

#pragma mark - Computed Properties (Exact 0x10016a764..0x10016acaa)

- (BOOL)supportsSystemIconAppearance {
    return [DKIconAppearanceMonitor systemSupportsIconAppearance];
}

- (BOOL)isDarkIconAppearance {
    return (self.style & 1) != 0;
}

- (BOOL)requiresGlassBackground {
    return self.style >= DKIconAppearanceStyleClearLight;
}

- (BOOL)glassUsesDarkColorScheme {
    return (self.style & 1) != 0;
}

- (nullable NSColor *)glassTintColor {
    if (self.style == DKIconAppearanceStyleTintedLight) {
        return self.tintColor;
    }
    return nil;
}

- (nullable NSString *)iconCompositingFilterName {
    return [DKIconAppearanceMonitor compositingFilterNameForStyle:self.style
                                       supportsClearIconBlendMode:[DKIconAppearanceMonitor supportsClearIconBlendMode]];
}

- (BOOL)allowsColorMatchingForGlassIcon {
    return !(self.style == DKIconAppearanceStyleClearLight ||
             self.style == DKIconAppearanceStyleClearDark ||
             self.style == DKIconAppearanceStyleTintedLight);
}

- (BOOL)prefersHighDynamicRangeForGlassIcon {
    return (self.style == DKIconAppearanceStyleTintedDark);
}

#pragma mark - Observation & Coordinated Instant Refresh

- (void)start {
    if (self.started) return;
    self.started = YES;
    [self refreshNow];

    // 1. Primary macOS 26/27 SkyLight coordinated local notification center (exact Dock.app 0x100169064)
    void *sl = DKLoadSkyLightHandle();
    if (sl) {
        DKSLSCoordinatedCenterFn getCenter = (DKSLSCoordinatedCenterFn)dlsym(sl, "SLSCoordinatedLocalNotificationCenter");
        NSNotificationCenter *center = getCenter ? getCenter() : nil;
        if (center && [center isKindOfClass:[NSNotificationCenter class]]) {
            self.slsCenter = center;
            NSString *iconNotif = DKResolveSkyLightStringConstant("kSLSCoordinatedIconAppearanceConfigurationChangeNotificationName");
            NSString *glassNotif = DKResolveSkyLightStringConstant("kSLSCoordinatedGlassAppearanceSettingsChangeNotificationName");
            if (iconNotif.length > 0) {
                self.slsIconNotifName = iconNotif;
                [center addObserver:self
                           selector:@selector(handleCoordinatedIconNotification:)
                               name:iconNotif
                             object:nil];
            }
            if (glassNotif.length > 0) {
                self.slsGlassNotifName = glassNotif;
                [center addObserver:self
                           selector:@selector(handleCoordinatedGlassNotification:)
                               name:glassNotif
                             object:nil];
            }
        }
    }

    // 2. Distributed & local system appearance/accent notifications
    NSDistributedNotificationCenter *dnc = NSDistributedNotificationCenter.defaultCenter;
    [dnc addObserver:self selector:@selector(handleDistributedAppearanceNotification:) name:@"AppleInterfaceThemeChangedNotification" object:nil];
    [dnc addObserver:self selector:@selector(handleDistributedAppearanceNotification:) name:@"AppleColorPreferencesChangedNotification" object:nil];
    [dnc addObserver:self selector:@selector(handleDistributedAppearanceNotification:) name:@"AppleAquaColorVariantChanged" object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self
                                           selector:@selector(handleDistributedAppearanceNotification:)
                                               name:NSSystemColorsDidChangeNotification
                                             object:nil];
}

- (void)stop {
    if (!self.started) return;
    self.started = NO;
    atomic_fetch_add(&_prewarmGeneration, 1);
    if (self.slsCenter) {
        if (self.slsIconNotifName) {
            [self.slsCenter removeObserver:self name:self.slsIconNotifName object:nil];
        }
        if (self.slsGlassNotifName) {
            [self.slsCenter removeObserver:self name:self.slsGlassNotifName object:nil];
        }
    }
    self.slsCenter = nil;
    self.slsIconNotifName = nil;
    self.slsGlassNotifName = nil;
    [NSDistributedNotificationCenter.defaultCenter removeObserver:self];
    [NSNotificationCenter.defaultCenter removeObserver:self name:NSSystemColorsDidChangeNotification object:nil];
}

- (void)recoverAfterSystemWake {
    [self processIconAppearanceChangeWithContinuation:nil];
    [self processGlassAppearanceChangeWithContinuation:nil];
}

- (nullable dispatch_block_t)copySkyLightContinuationBlock {
    void *sl = DKLoadSkyLightHandle();
    if (!sl) return nil;
    DKSLSCopyContinuationBlockFn fn = (DKSLSCopyContinuationBlockFn)dlsym(sl, "SLSCopyCoordinatedDistributedNotificationContinuationBlock");
    return fn ? fn() : nil;
}

- (void)handleCoordinatedIconNotification:(NSNotification *)note {
    (void)note;
    // Capture SkyLight continuation block synchronously on delivery thread (exact 0x1001693b4)
    dispatch_block_t cont = [self copySkyLightContinuationBlock];
    if (NSThread.isMainThread) {
        [self processIconAppearanceChangeWithContinuation:cont];
    } else {
        __weak typeof(self) weakSelf = self;
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) s = weakSelf;
            if (!s) {
                if (cont) cont();
                return;
            }
            [s processIconAppearanceChangeWithContinuation:cont];
        });
    }
}

- (void)handleCoordinatedGlassNotification:(NSNotification *)note {
    (void)note;
    dispatch_block_t cont = [self copySkyLightContinuationBlock];
    if (NSThread.isMainThread) {
        [self processGlassAppearanceChangeWithContinuation:cont];
    } else {
        __weak typeof(self) weakSelf = self;
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) s = weakSelf;
            if (!s) {
                if (cont) cont();
                return;
            }
            [s processGlassAppearanceChangeWithContinuation:cont];
        });
    }
}

- (void)handleDistributedAppearanceNotification:(NSNotification *)note {
    (void)note;
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) s = weakSelf;
        if (!s) return;
        [s processIconAppearanceChangeWithContinuation:nil];
        [s processGlassAppearanceChangeWithContinuation:nil];
    });
}

- (void)processGlassAppearanceChangeWithContinuation:(nullable dispatch_block_t)continuation {
    CGFloat nextAmt = DKReadLiveGlassTintAmount();
    BOOL changed = fabs(nextAmt - self.glassTintAmount) > 0.005;
    self.glassTintAmount = nextAmt;
    if (changed || continuation != nil) {
        [NSNotificationCenter.defaultCenter postNotificationName:DKGlassAppearanceDidChangeNotification object:self];
    }
    if (continuation) {
        continuation();
    }
}

- (void)processIconAppearanceChangeWithContinuation:(nullable dispatch_block_t)continuation {
    DKIconAppearanceStyle prevStyle = self.style;
    BOOL prevGlassOnlyCapable = (prevStyle == DKIconAppearanceStyleClearLight ||
                                 prevStyle == DKIconAppearanceStyleClearDark ||
                                 prevStyle == DKIconAppearanceStyleTintedLight);
    (void)prevGlassOnlyCapable;
    BOOL changed = [self refreshNow];
    if (changed) {
        BOOL glassOnly = [DKIconAppearanceMonitor transitionNeedsGlassOnlyFromStyle:prevStyle toStyle:self.style];
        BOOL foldersOnly = (prevStyle == self.style) &&
                           (self.style == DKIconAppearanceStyleDefaultLight ||
                            self.style == DKIconAppearanceStyleDefaultDark ||
                            self.style == DKIconAppearanceStyleClearLight ||
                            self.style == DKIconAppearanceStyleClearDark);
        NSDictionary *info = @{
            DKIconAppearanceGlassOnlyKey: @(glassOnly),
            DKIconAppearanceFoldersOnlyKey: @(foldersOnly),
        };
        if (self.onChange) self.onChange(self);
        [NSNotificationCenter.defaultCenter postNotificationName:DKIconAppearanceDidChangeNotification
                                                          object:self
                                                        userInfo:info];
    }
    if (continuation) {
        continuation();
    }
}

- (BOOL)refreshNow {
    DKEnsureIconFrameworksLoaded();
    self.glassTintAmount = DKReadLiveGlassTintAmount();

    Class slsCls = NSClassFromString(@"SLSIconAppearanceConfiguration");
    if (slsCls && [slsCls respondsToSelector:@selector(fetchCurrentIconAppearanceConfiguration)]) {
        id<DKSLSIconAppearanceConfigurationSPI> cfg = [(Class<DKSLSIconAppearanceConfigurationSPI>)slsCls fetchCurrentIconAppearanceConfiguration];
        if ([cfg respondsToSelector:@selector(iconAppearanceTheme)] &&
            [cfg respondsToSelector:@selector(iconTintColorName)] &&
            [cfg respondsToSelector:@selector(appearanceTheme)]) {
            uint32_t iTheme = cfg.iconAppearanceTheme;
            uint32_t tName = cfg.iconTintColorName;
            CGColorRef other = [cfg respondsToSelector:@selector(otherIconTintColor)] ? cfg.otherIconTintColor : NULL;
            uint32_t aTheme = cfg.appearanceTheme;
            CGColorRef resolved = NULL;
            if ([cfg respondsToSelector:@selector(resolvedIconTintColor)]) {
                resolved = cfg.resolvedIconTintColor;
            }
            return [self applyStateWithIconAppearanceTheme:iTheme
                                             tintColorName:tName
                                            otherTintColor:other
                                             resolvedColor:resolved
                                           appearanceTheme:aTheme];
        }
    }

    NSAppearance *app = NSApp.effectiveAppearance;
    BOOL dark = app && [[app bestMatchFromAppearancesWithNames:@[NSAppearanceNameDarkAqua, NSAppearanceNameAqua]]
                        isEqualToString:NSAppearanceNameDarkAqua];
    uint32_t fallbackTheme = [DKIconAppearanceMonitor fallbackIconAppearanceThemeForDarkAppearance:dark
                                                                      supportsSystemIconAppearance:self.supportsSystemIconAppearance];
    return [self applyStateWithIconAppearanceTheme:fallbackTheme
                                     tintColorName:0
                                    otherTintColor:NULL
                                     resolvedColor:NULL
                                   appearanceTheme:(dark ? 1 : 0)];
}

- (void)applyIconAppearanceTheme:(uint32_t)iconAppearanceTheme
                   tintColorName:(uint32_t)tintColorName
                  otherTintColor:(nullable CGColorRef)otherTintColor
                 appearanceTheme:(uint32_t)appearanceTheme {
    [self applyStateWithIconAppearanceTheme:iconAppearanceTheme
                              tintColorName:tintColorName
                             otherTintColor:otherTintColor
                              resolvedColor:NULL
                            appearanceTheme:appearanceTheme];
}

- (BOOL)applyStateWithIconAppearanceTheme:(uint32_t)iconAppearanceTheme
                            tintColorName:(uint32_t)tintColorName
                           otherTintColor:(nullable CGColorRef)otherTintColor
                            resolvedColor:(nullable CGColorRef)resolvedColor
                          appearanceTheme:(uint32_t)appearanceTheme {
    DKIconAppearanceStyle nextStyle = [DKIconAppearanceMonitor styleForIconAppearanceTheme:iconAppearanceTheme
                                                                           appearanceTheme:appearanceTheme];
    BOOL darkApp = (appearanceTheme != 0);
    BOOL isMulti = NO;
    NSColor *resolved = nil;

    // Prefer WindowServer's exact resolvedIconTintColor for Automatic/Custom color choices so custom
    // color-wheel picks and dynamic wallpaper accents match Dock.app 1000000% identically.
    if (resolvedColor && (tintColorName == 0 || tintColorName == 1 || tintColorName == 10)) {
        NSColor *c = [NSColor colorWithCGColor:resolvedColor];
        if (c) resolved = [c colorUsingColorSpace:NSColorSpace.sRGBColorSpace] ?: c;
        if (tintColorName == 0) isMulti = DKSystemAccentIsMulticolor();
    }
    if (!resolved) {
        resolved = [DKIconAppearanceMonitor resolvedColorForTintColorName:tintColorName
                                                           otherTintColor:otherTintColor
                                                           darkAppearance:darkApp
                                                          outIsMulticolor:&isMulti];
    }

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
        atomic_fetch_add(&_prewarmGeneration, 1);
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
    if ([bundleID isEqualToString:@"com.apple.iCal"] ||
        [bundleID isEqualToString:@"com.apple.clock"]) {
        return NO;
    }
    return YES;
}

#pragma mark - Canonical NSCache & Multi-Core Parallel IconServices Engine

- (nullable CGImageRef)copyCGImageForFilePath:(NSString *)path
                                         size:(CGFloat)ptSize
                                        style:(DKIconAppearanceStyle)style
                                    tintColor:(nullable NSColor *)tintColor
                              folderTintColor:(nullable NSColor *)folderTintColor
                             forGlassBackdrop:(BOOL)forGlassBackdrop CF_RETURNS_RETAINED {
    if (path.length == 0) return NULL;
    DKEnsureIconFrameworksLoaded();

    CGFloat side = MAX(32.0, round(ptSize));
    CGFloat scale = self.backingScaleFactor;
    if (scale <= 0.0) scale = 2.0;
    NSInteger appVal = [DKIconAppearanceMonitor descriptorAppearanceForStyle:style];
    NSInteger varVal = [DKIconAppearanceMonitor descriptorAppearanceVariantForStyle:style
                                                                   forGlassBackdrop:forGlassBackdrop];
    NSInteger bgVal  = [DKIconAppearanceMonitor descriptorBackgroundForStyle:style
                                                            forGlassBackdrop:forGlassBackdrop];

    // Canonicalize tintColor so cache entries are shared maximally:
    // - ClearLight/ClearDark/TintedLight bg=1 glyphs NEVER depend on tint color!
    // - Non-folder .app icons in Default/Dark/Clear modes NEVER depend on folderTintColor!
    BOOL isTinted = (style == DKIconAppearanceStyleTintedLight || style == DKIconAppearanceStyleTintedDark);
    NSColor *effectiveTint = nil;
    if (forGlassBackdrop) {
        effectiveTint = (style == DKIconAppearanceStyleTintedDark) ? tintColor : nil;
    } else if (isTinted) {
        effectiveTint = tintColor;
    } else if (folderTintColor && DKPathIsFolderNotBundle(path)) {
        effectiveTint = folderTintColor;
    }

    BOOL useLegacyDescriptor = (!self.supportsSystemIconAppearance && style == DKIconAppearanceStyleDefaultLight);
    NSInteger legacyBgStyle = (useLegacyDescriptor && self.rawAppearanceTheme != 0) ? 1 : 0;

    // For clearIconBlendMode bg=1 glyphs (var=3, bg=1), app=0 and app=1 produce identical luminance
    // maps, so ClearLight, ClearDark, and TintedLight share ONE single cached CGImage per app!
    NSInteger cacheAppVal = useLegacyDescriptor ? legacyBgStyle : ((bgVal == 1 && varVal == 3) ? 0 : appVal);
    NSString *tintKey = useLegacyDescriptor ? @"legacy" : DKColorHexKey(effectiveTint);
    NSString *cacheKey = [NSString stringWithFormat:@"%@|%ld|%g|%ld|%ld|%ld|%@",
                          path, (long)side, (double)scale, (long)cacheAppVal, (long)varVal, (long)bgVal, tintKey];

    DKCachedCGImage *cached = [self.imageCache objectForKey:cacheKey];
    if (cached && cached.cgImage) {
        CGImageRetain(cached.cgImage);
        return cached.cgImage;
    }

    CGImageRef resultCG = NULL;
    Class isIconCls = NSClassFromString(@"ISIcon");
    Class descCls = NSClassFromString(@"ISImageDescriptor");
    if (isIconCls &&
        [descCls instancesRespondToSelector:@selector(setSize:)] &&
        [descCls instancesRespondToSelector:@selector(setScale:)]) {
        NSURL *url = [NSURL fileURLWithPath:path];
        // Resolve .app firmlinks/symlinks (e.g. /Applications/Safari.app -> Preboot Cryptex)
        // so IconServices never stamps a symlink alias arrow onto system app icons.
        if ([path.pathExtension.lowercaseString isEqualToString:@"app"]) {
            NSURL *resolvedURL = [url URLByResolvingSymlinksInPath];
            if (resolvedURL) url = resolvedURL;
        }
        // ISIcon is a class cluster: [ISIcon alloc] returns ISIconFactory, so test
        // respondsToSelector: on the allocated/initialized object rather than
        // [ISIcon instancesRespondToSelector:].
        id allocIcon = [isIconCls alloc];
        id<DKISIconSPI> icon = [allocIcon respondsToSelector:@selector(initWithURL:)]
            ? [(id<DKISIconSPI>)allocIcon initWithURL:url]
            : nil;
        id<DKISImageDescriptorSPI> desc = [[descCls alloc] init];
        if (icon && desc && [icon respondsToSelector:@selector(imageForImageDescriptor:)]) {
            desc.size = CGSizeMake(side, side);
            desc.scale = scale;
            if (useLegacyDescriptor) {
                // macOS 14/15 Dock.app (0x10005577c..0x1000557a4) configures ISImageDescriptor
                // only with size, scale, and backgroundStyle (0 = light, 1 = dark).
                SEL bgStyleSel = NSSelectorFromString(@"setBackgroundStyle:");
                if ([desc respondsToSelector:bgStyleSel]) {
                    ((void (*)(id, SEL, NSInteger))objc_msgSend)(desc, bgStyleSel, legacyBgStyle);
                }
            } else {
                if ([desc respondsToSelector:@selector(setAppearance:)]) {
                    desc.appearance = appVal;
                }
                if ([desc respondsToSelector:@selector(setAppearanceVariant:)]) {
                    desc.appearanceVariant = varVal;
                }
                if (bgVal != 0 && [desc respondsToSelector:@selector(setBackground:)]) {
                    desc.background = bgVal;
                }
                if (effectiveTint && [desc respondsToSelector:@selector(setTintColor:)]) {
                    Class ifColorCls = NSClassFromString(@"IFColor");
                    if ([ifColorCls instancesRespondToSelector:@selector(initWithCGColor:)]) {
                        id<DKIFColorSPI> ifColor = [(id<DKIFColorSPI>)[ifColorCls alloc] initWithCGColor:effectiveTint.CGColor];
                        if (ifColor) desc.tintColor = ifColor;
                    }
                }
            }
            if ([icon respondsToSelector:@selector(prepareImagesForImageDescriptors:)]) {
                [icon prepareImagesForImageDescriptors:@[desc]];
            }
            id<DKISImageSPI> isImg = [icon imageForImageDescriptor:desc];
            CGImageRef cg = (isImg && [isImg respondsToSelector:@selector(CGImage)]) ? isImg.CGImage : NULL;
            if (cg && CGImageGetWidth(cg) > 0 && CGImageGetHeight(cg) > 0) {
                resultCG = CGImageRetain(cg);
            }
        }
    }

    if (!resultCG) {
        NSImage *wsImg = [NSWorkspace.sharedWorkspace iconForFile:path];
        if (wsImg) {
            NSRect proposed = NSMakeRect(0.0, 0.0, side, side);
            NSAffineTransform *transform = [NSAffineTransform transform];
            [transform scaleBy:scale];
            CGImageRef cg = [wsImg CGImageForProposedRect:&proposed
                                                  context:nil
                                                    hints:@{ NSImageHintCTM: transform }];
            if (!cg) {
                cg = [wsImg CGImageForProposedRect:&proposed context:nil hints:nil];
            }
            if (cg) resultCG = CGImageRetain(cg);
        }
    }

    if (resultCG) {
        DKCachedCGImage *wrap = [[DKCachedCGImage alloc] initWithCGImage:resultCG];
        [self.imageCache setObject:wrap forKey:cacheKey];
        [self.cacheIndexLock lock];
        NSMutableSet<NSString *> *keys = self.cacheKeysByPath[path];
        if (!keys) {
            keys = [NSMutableSet set];
            self.cacheKeysByPath[path] = keys;
        }
        [keys addObject:cacheKey];
        [self.cacheIndexLock unlock];
    }
    return resultCG;
}

- (nullable CGImageRef)copyCGImageForFilePath:(NSString *)path
                                         size:(CGFloat)ptSize
                             forGlassBackdrop:(BOOL)forGlassBackdrop {
    return [self copyCGImageForFilePath:path
                                   size:ptSize
                                  style:self.style
                              tintColor:self.tintColor
                        folderTintColor:self.folderTintColor
                       forGlassBackdrop:forGlassBackdrop];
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

- (void)prewarmIconsForFilePaths:(NSArray<NSString *> *)paths
                            size:(CGFloat)ptSize
                      completion:(nullable void (^)(void))completion {
    if (paths.count == 0) {
        if (completion) completion();
        return;
    }
    uint64_t myGen = atomic_load(&_prewarmGeneration);
    DKIconAppearanceStyle snapStyle = self.style;
    NSColor *snapTint = self.tintColor;
    NSColor *snapFolderTint = self.folderTintColor;
    BOOL needsGlass = (snapStyle >= DKIconAppearanceStyleClearLight);
    NSArray<NSString *> *uniquePaths = [[NSSet setWithArray:paths] allObjects];

    __weak typeof(self) weakSelf = self;
    dispatch_async(self.prewarmQueue, ^{
        __strong typeof(weakSelf) s = weakSelf;
        if (!s || atomic_load(&s->_prewarmGeneration) != myGen) return;

        dispatch_apply(uniquePaths.count, dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0), ^(size_t idx) {
            if (atomic_load(&s->_prewarmGeneration) != myGen) return;
            NSString *p = uniquePaths[idx];
            if (p.length == 0) return;
            CGImageRef mit = [s copyCGImageForFilePath:p
                                                  size:ptSize
                                                 style:snapStyle
                                             tintColor:snapTint
                                       folderTintColor:snapFolderTint
                                      forGlassBackdrop:NO];
            if (mit) CGImageRelease(mit);
            if (needsGlass && atomic_load(&s->_prewarmGeneration) == myGen && !DKPathIsFolderNotBundle(p)) {
                CGImageRef gl = [s copyCGImageForFilePath:p
                                                     size:ptSize
                                                    style:snapStyle
                                                tintColor:snapTint
                                          folderTintColor:snapFolderTint
                                         forGlassBackdrop:YES];
                if (gl) CGImageRelease(gl);
            }
        });

        if (atomic_load(&s->_prewarmGeneration) == myGen && completion) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (atomic_load(&s->_prewarmGeneration) == myGen) {
                    completion();
                }
            });
        }
    });
}

- (void)prewarmCommonStylesInBackgroundForPaths:(NSArray<NSString *> *)paths size:(CGFloat)ptSize {
    if (paths.count == 0 || !self.supportsSystemIconAppearance) return;
    NSArray<NSString *> *uniquePaths = [[NSSet setWithArray:paths] allObjects];
    NSColor *snapFolderTint = self.folderTintColor;
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        __strong typeof(weakSelf) s = weakSelf;
        if (!s) return;
        for (NSString *p in uniquePaths) {
            if (p.length == 0) continue;
            // Warm DefaultDark (bg=0) and Clear/TintedLight (bg=1 + bg=0) so first click is <1ms!
            CGImageRef d1 = [s copyCGImageForFilePath:p size:ptSize style:DKIconAppearanceStyleDefaultDark tintColor:nil folderTintColor:snapFolderTint forGlassBackdrop:NO];
            if (d1) CGImageRelease(d1);
            if (!DKPathIsFolderNotBundle(p)) {
                CGImageRef c1 = [s copyCGImageForFilePath:p size:ptSize style:DKIconAppearanceStyleClearLight tintColor:nil folderTintColor:nil forGlassBackdrop:YES];
                if (c1) CGImageRelease(c1);
            }
            CGImageRef c0 = [s copyCGImageForFilePath:p size:ptSize style:DKIconAppearanceStyleClearLight tintColor:nil folderTintColor:snapFolderTint forGlassBackdrop:NO];
            if (c0) CGImageRelease(c0);
        }
    });
}

- (void)invalidateCacheForFilePath:(NSString *)path {
    if (path.length == 0) return;
    [self.cacheIndexLock lock];
    NSSet<NSString *> *keys = [self.cacheKeysByPath[path] copy];
    [self.cacheKeysByPath removeObjectForKey:path];
    [self.cacheIndexLock unlock];
    for (NSString *k in keys) {
        [self.imageCache removeObjectForKey:k];
    }
}

- (void)invalidateAllCachedIcons {
    [self.cacheIndexLock lock];
    [self.cacheKeysByPath removeAllObjects];
    [self.cacheIndexLock unlock];
    [self.imageCache removeAllObjects];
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
        : (isDark ? [NSColor colorWithSRGBRed:0.62 green:0.65 blue:0.70 alpha:1.0]
                  : [NSColor colorWithSRGBRed:0.86 green:0.88 blue:0.92 alpha:1.0]);
    NSColor *srgb = [tint colorUsingColorSpace:NSColorSpace.sRGBColorSpace] ?: tint;

    // Fully desaturate first so vibrant blues/reds never bleed through in Clear or Tinted modes,
    // and lift shadow detail slightly so dark red hat/scarf folds remain legible.
    CIFilter *desat = [CIFilter filterWithName:@"CIColorControls"];
    [desat setValue:ci forKey:kCIInputImageKey];
    [desat setValue:@0.0 forKey:kCIInputSaturationKey];
    [desat setValue:@(isDark ? -0.06 : 0.14) forKey:kCIInputBrightnessKey];
    [desat setValue:@(isDark ? 1.06 : 0.96) forKey:kCIInputContrastKey];
    CIImage *outCI = desat.outputImage ?: ci;

    if (isDark) {
        CIFilter *shadowLift = [CIFilter filterWithName:@"CIHighlightShadowAdjust"];
        [shadowLift setValue:outCI forKey:kCIInputImageKey];
        [shadowLift setValue:@0.22 forKey:@"inputShadowAmount"];
        if (shadowLift.outputImage) outCI = shadowLift.outputImage;
    }

    CIFilter *mono = [CIFilter filterWithName:@"CIColorMonochrome"];
    [mono setValue:outCI forKey:kCIInputImageKey];
    [mono setValue:[CIColor colorWithRed:srgb.redComponent green:srgb.greenComponent blue:srgb.blueComponent alpha:1.0]
            forKey:kCIInputColorKey];
    [mono setValue:@1.0 forKey:kCIInputIntensityKey];
    if (mono.outputImage) outCI = mono.outputImage;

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
