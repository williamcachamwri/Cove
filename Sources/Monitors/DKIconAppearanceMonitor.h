#import <AppKit/AppKit.h>
#import "DKTypes.h"

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSNotificationName const DKIconAppearanceDidChangeNotification;
FOUNDATION_EXPORT NSNotificationName const DKGlassAppearanceDidChangeNotification;
// Boolean NSNumber in DKIconAppearanceDidChangeNotification userInfo: YES when app foreground
// bg=1 glass glyphs did not change (e.g. ClearLight <-> TintedLight or TintedLight color changes).
FOUNDATION_EXPORT NSString * const DKIconAppearanceGlassOnlyKey;
// Boolean NSNumber in userInfo: YES when only folder/tint colors changed (not base app icons).
FOUNDATION_EXPORT NSString * const DKIconAppearanceFoldersOnlyKey;

// Exact 1:1 enum matching macOS 26/27 DockCore.IconAppearance.style (0x100169f48..0x10016acaa).
typedef NS_ENUM(uint8_t, DKIconAppearanceStyle) {
    DKIconAppearanceStyleDefaultLight = 0,
    DKIconAppearanceStyleDefaultDark  = 1,
    DKIconAppearanceStyleClearLight   = 2,
    DKIconAppearanceStyleClearDark    = 3,
    DKIconAppearanceStyleTintedLight  = 4,
    DKIconAppearanceStyleTintedDark   = 5,
};

// Capability-driven macOS Dock visual era resolved from runtime symbols instead of fragile OS version checks.
typedef NS_ENUM(uint8_t, DKDockVisualEra) {
    DKDockVisualEraClassic = 0, // macOS 14 Sonoma / 15 Sequoia (6-layer FloorLayer, classic cartouche, legacy ISImageDescriptor)
    DKDockVisualEraTahoe26 = 1, // macOS 26 Tahoe (ModernFloorLayer, ScreenBlendMode, 10-asset Trash, no NSGlassTintAmount)
    DKDockVisualEraMacOS27 = 2, // macOS 27+ (ClearIconBlendMode, NSGlassTintAmount default 0.5, HDR headroom, press scale)
};

// Mirrors DockCore.SystemIconAppearanceMonitor + DockCore.IconAppearance 1:1.
// Reads SLSIconAppearanceConfiguration from SkyLight, observes live changes via
// SLSCoordinatedLocalNotificationCenter (both IconAppearance AND GlassAppearance Clear/Tinted)
// with SkyLight coordinated continuation blocks, and renders icons through IconServices
// (ISIcon + ISImageDescriptor + IFColor) backed by a canonical thread-safe NSCache and
// generation-stamped multi-core parallel pre-warming for instantaneous (<1ms cached) switching.
@interface DKIconAppearanceMonitor : NSObject

@property (class, nonatomic, readonly) DKIconAppearanceMonitor *sharedMonitor;

// Set from the active Dock display on the main thread; icon prewarming reads it concurrently.
@property (atomic, assign) CGFloat backingScaleFactor;

@property (nonatomic, assign, readonly) DKIconAppearanceStyle style;
@property (nonatomic, assign, readonly) uint32_t rawIconAppearanceTheme;
@property (nonatomic, assign, readonly) uint32_t rawIconTintColorName;
@property (nonatomic, assign, readonly) uint32_t rawAppearanceTheme;
@property (nonatomic, assign, readonly) uint32_t changeCount;
@property (nonatomic, assign, readonly) CGFloat glassTintAmount;

@property (nonatomic, assign, readonly) BOOL supportsSystemIconAppearance;
@property (nonatomic, assign, readonly) BOOL isDarkIconAppearance;
@property (nonatomic, assign, readonly) BOOL requiresGlassBackground;
@property (nonatomic, assign, readonly) BOOL requiresDarkGlassBackground;
@property (nonatomic, assign, readonly) BOOL glassUsesDarkColorScheme;
@property (nonatomic, assign, readonly) BOOL isTintColorMulticolor;

// Active icon tint color (non-nil only in TintedLight / TintedDark, exact 0x10016a68c).
@property (nonatomic, strong, readonly, nullable) NSColor *tintColor;
// Resolved folder/mitigated tint color (active in all modes unless multicolor, exact 0x10016a6c8).
@property (nonatomic, strong, readonly, nullable) NSColor *folderTintColor;
// Live glass backdrop tint color (non-nil ONLY in TintedLight, exact 0x10016a868).
@property (nonatomic, strong, readonly, nullable) NSColor *glassTintColor;

// Foreground icon CALayer compositing properties (exact 0x10016ac54 & 0x1000a1048..0x1000a10c8).
@property (nonatomic, copy, readonly, nullable) NSString *iconCompositingFilterName;
@property (nonatomic, assign, readonly) BOOL allowsColorMatchingForGlassIcon;
@property (nonatomic, assign, readonly) BOOL prefersHighDynamicRangeForGlassIcon;

@property (nonatomic, copy, nullable) void (^onChange)(DKIconAppearanceMonitor *monitor);

// Pure mapping helpers mirroring Dock.app disassembly (exposed for deterministic regression testing).
+ (BOOL)systemSupportsIconAppearance;
+ (BOOL)supportsClearIconBlendMode;
+ (BOOL)systemSupportsGlassTintAmount;
+ (DKDockVisualEra)eraForNativeGlass:(BOOL)nativeGlass
                systemIconAppearance:(BOOL)iconAppearance
                  clearIconBlendMode:(BOOL)clearBlend
                    glassTintSetting:(BOOL)hasGlassTintSetting;
+ (DKDockVisualEra)currentVisualEra;
+ (CGFloat)defaultGlassTintAmountForEra:(DKDockVisualEra)era;
+ (BOOL)requiresDarkGlassBackgroundForStyle:(DKIconAppearanceStyle)style;
+ (BOOL)requiresDarkGlassFloorForStyle:(DKIconAppearanceStyle)style darkDock:(BOOL)darkDock;
+ (CGFloat)glassSquircleInsetForIconSide:(CGFloat)iconSide backingScale:(CGFloat)scale;
+ (BOOL)clockShowsSecondHand;
+ (nullable NSString *)compositingFilterNameForStyle:(DKIconAppearanceStyle)style
                          supportsClearIconBlendMode:(BOOL)supportsClear;
+ (uint32_t)fallbackIconAppearanceThemeForDarkAppearance:(BOOL)dark
                            supportsSystemIconAppearance:(BOOL)supported;
+ (DKIconAppearanceStyle)styleForIconAppearanceTheme:(uint32_t)iconAppearanceTheme
                                     appearanceTheme:(uint32_t)appearanceTheme;
+ (nullable NSColor *)resolvedColorForTintColorName:(uint32_t)tintColorName
                                     otherTintColor:(nullable CGColorRef)otherTintColor
                                     darkAppearance:(BOOL)darkAppearance
                                    outIsMulticolor:(nullable BOOL *)outIsMulticolor;
+ (NSInteger)descriptorAppearanceForStyle:(DKIconAppearanceStyle)style;
+ (NSInteger)descriptorAppearanceVariantForStyle:(DKIconAppearanceStyle)style
                                forGlassBackdrop:(BOOL)forGlassBackdrop;
+ (NSInteger)descriptorBackgroundForStyle:(DKIconAppearanceStyle)style
                         forGlassBackdrop:(BOOL)forGlassBackdrop;
+ (BOOL)transitionNeedsGlassOnlyFromStyle:(DKIconAppearanceStyle)oldStyle
                                  toStyle:(DKIconAppearanceStyle)newStyle;

// Lifecycle
- (void)start;
- (void)stop;
- (BOOL)refreshNow;
- (void)recoverAfterSystemWake;

// Programmatic override for unit tests (does not modify system preferences).
- (void)applyIconAppearanceTheme:(uint32_t)iconAppearanceTheme
                   tintColorName:(uint32_t)tintColorName
                  otherTintColor:(nullable CGColorRef)otherTintColor
                 appearanceTheme:(uint32_t)appearanceTheme;

// Returns YES if this tile should render on a live Liquid Glass app-icon backdrop (Dock.app 0x1000a0f90).
- (BOOL)shouldUseLiveGlassBackdropForTileKind:(DKTileKind)kind
                             bundleIdentifier:(nullable NSString *)bundleID
                                     isBroken:(BOOL)isBroken
                                festiveFinder:(BOOL)festiveFinder;

// Renders a crisp Retina icon for a filesystem path via IconServices using exact Dock.app descriptors
// with canonical NSCache lookup for sub-millisecond switches.
- (nullable NSImage *)iconForFilePath:(NSString *)path
                                 size:(CGFloat)ptSize
                     forGlassBackdrop:(BOOL)forGlassBackdrop;

- (nullable CGImageRef)copyCGImageForFilePath:(NSString *)path
                                         size:(CGFloat)ptSize
                             forGlassBackdrop:(BOOL)forGlassBackdrop CF_RETURNS_RETAINED;

// Genuine Apple IconServices live Calendar (CUIKIcon) & Clock (ISLayeredIcon clock.base) renderers.
// Returns NULL if the private framework/asset is unavailable so callers can fall back cleanly.
- (nullable CGImageRef)copyCalendarCGImageForDate:(NSDate *)date
                                             size:(CGFloat)ptSize
                                 forGlassBackdrop:(BOOL)forGlassBackdrop CF_RETURNS_RETAINED;
- (nullable NSImage *)calendarIconForDate:(NSDate *)date
                                     size:(CGFloat)ptSize
                         forGlassBackdrop:(BOOL)forGlassBackdrop;

- (nullable CGImageRef)copyClockCGImageForDate:(NSDate *)date
                                          size:(CGFloat)ptSize
                                showSecondHand:(BOOL)showSecondHand
                              forGlassBackdrop:(BOOL)forGlassBackdrop CF_RETURNS_RETAINED;
- (nullable NSImage *)clockIconForDate:(NSDate *)date
                                  size:(CGFloat)ptSize
                        showSecondHand:(BOOL)showSecondHand
                      forGlassBackdrop:(BOOL)forGlassBackdrop;

// Parallel generation-stamped multi-core pre-render into cache; calls completion on main queue
// only if no newer appearance change superseded this generation.
- (void)prewarmIconsForFilePaths:(NSArray<NSString *> *)paths
                            size:(CGFloat)ptSize
                      completion:(nullable void (^)(void))completion;

// Quiet startup background warm-up for Dark & Clear styles so the first user switch is instant (<1ms).
- (void)prewarmCommonStylesInBackgroundForPaths:(NSArray<NSString *> *)paths
                                           size:(CGFloat)ptSize;

// Cache invalidation (e.g. when a folder's custom emoji/color or contents change live).
- (void)invalidateCacheForFilePath:(NSString *)path;
- (void)invalidateAllCachedIcons;

// Adapts custom-drawn icons (e.g., Festive Finder) so they harmonize with Clear & Tinted icon styles.
- (NSImage *)styledCustomIconFromImage:(NSImage *)baseImage
                                  size:(CGFloat)ptSize;

@end

NS_ASSUME_NONNULL_END
