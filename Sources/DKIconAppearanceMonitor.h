#import <AppKit/AppKit.h>
#import "DKTypes.h"

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSNotificationName const DKIconAppearanceDidChangeNotification;

// Exact 1:1 enum matching macOS 26/27 DockCore.IconAppearance.style (0x100169f48..0x10016acaa).
typedef NS_ENUM(uint8_t, DKIconAppearanceStyle) {
    DKIconAppearanceStyleDefaultLight = 0,
    DKIconAppearanceStyleDefaultDark  = 1,
    DKIconAppearanceStyleClearLight   = 2,
    DKIconAppearanceStyleClearDark    = 3,
    DKIconAppearanceStyleTintedLight  = 4,
    DKIconAppearanceStyleTintedDark   = 5,
};

// Mirrors DockCore.SystemIconAppearanceMonitor + DockCore.IconAppearance 1:1.
// Reads SLSIconAppearanceConfiguration from SkyLight, observes live changes via
// SLSCoordinatedLocalNotificationCenter (kSLSCoordinatedIconAppearanceConfigurationChangeNotificationName)
// plus distributed appearance/accent notifications, and renders icons through
// IconServices (ISIcon + ISImageDescriptor + IFColor) matching Dock.app's exact
// iconDescription (live Liquid Glass) and mitigatedIconDescription (standalone/folders).
@interface DKIconAppearanceMonitor : NSObject

@property (class, nonatomic, readonly) DKIconAppearanceMonitor *sharedMonitor;

@property (nonatomic, assign, readonly) DKIconAppearanceStyle style;
@property (nonatomic, assign, readonly) uint32_t rawIconAppearanceTheme;
@property (nonatomic, assign, readonly) uint32_t rawIconTintColorName;
@property (nonatomic, assign, readonly) uint32_t rawAppearanceTheme;
@property (nonatomic, assign, readonly) uint32_t changeCount;

@property (nonatomic, assign, readonly) BOOL isDarkIconAppearance;
@property (nonatomic, assign, readonly) BOOL requiresGlassBackground;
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

// Lifecycle
- (void)start;
- (void)stop;
- (BOOL)refreshNow;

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

// Renders a crisp Retina icon for a filesystem path via IconServices using exact Dock.app descriptors.
// When forGlassBackdrop is YES and requiresGlassBackground is YES, builds iconDescription (bg=1)
// intended to composite via iconCompositingFilterName on top of a live NSGlassEffectView.
// Otherwise builds mitigatedIconDescription (bg=0), including folderTintColor for Folders.
- (nullable NSImage *)iconForFilePath:(NSString *)path
                                 size:(CGFloat)ptSize
                     forGlassBackdrop:(BOOL)forGlassBackdrop;

- (nullable CGImageRef)copyCGImageForFilePath:(NSString *)path
                                         size:(CGFloat)ptSize
                             forGlassBackdrop:(BOOL)forGlassBackdrop CF_RETURNS_RETAINED;

// Adapts custom-drawn icons (e.g., Festive Finder) so they harmonize with Clear & Tinted icon styles.
- (NSImage *)styledCustomIconFromImage:(NSImage *)baseImage
                                  size:(CGFloat)ptSize;

@end

NS_ASSUME_NONNULL_END
