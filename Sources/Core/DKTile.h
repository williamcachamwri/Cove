#import <AppKit/AppKit.h>
#import <QuartzCore/QuartzCore.h>
#import "DKTypes.h"
#import "DKAnimatedProperty.h"
#import "DKPreferences.h"
#import "DKIconAppearanceMonitor.h"

NS_ASSUME_NONNULL_BEGIN

// Mirrors DOCKIndicatorLayer (0x10000ab48)
@interface DKIndicatorLayer : CALayer
@property (nonatomic, assign) DKIndicatorTier tier;
- (void)updateIndicatorForTileSize:(float)tileSize darkAppearance:(BOOL)dark activeFrontmost:(BOOL)activeFrontmost;
@end

// Mirrors DOCKProgressLayer (0x100048af8 / 0x100048c7c)
@interface DKProgressLayer : CALayer
@property (nonatomic, assign) float progress; // 0..1 or -2.0f hidden/empty sentinel
@property (nonatomic, assign) BOOL isRTL;
- (void)updateAppearanceDark:(BOOL)dark;
@end

// Mirrors ECStatusLabelLayer (notification badge pill, 27.2.1 @ 0x1000a1ae0)
@interface DKStatusLabelLayer : CALayer
@property (nonatomic, copy, nullable) NSString *text;
+ (NSColor *)badgeBackgroundColorForStyle:(DKIconAppearanceStyle)style
                                tintColor:(nullable NSColor *)tintColor
                           darkAppearance:(BOOL)dark
                             highContrast:(BOOL)highContrast
                       reduceTransparency:(BOOL)reduceTransparency
                             outTextColor:(NSColor * _Nullable * _Nullable)outTextColor;
- (void)updateAppearanceForStyle:(DKIconAppearanceStyle)style
                       tintColor:(nullable NSColor *)tintColor
                  darkAppearance:(BOOL)dark
                    highContrast:(BOOL)highContrast
              reduceTransparency:(BOOL)reduceTransparency;
- (void)layoutForTileSize:(CGFloat)tileSize scale:(CGFloat)scale;
@end

// Mirrors DOCKTileLayer (0x10007e348 / 0x10007faf0)
@interface DKTileLayer : CALayer
@property (nonatomic, strong, readonly) CALayer *contentLayer;
@property (nonatomic, strong, readonly) CALayer *imageLayer;
@property (nonatomic, strong, readonly) DKIndicatorLayer *indicatorLayer;
@property (nonatomic, strong, readonly) DKProgressLayer *progressLayer;
@property (nonatomic, strong, readonly) DKStatusLabelLayer *statusLabelLayer;
@property (nonatomic, strong, readonly) CALayer *separatorLineLayer;

@property (nonatomic, assign) BOOL showsIndicator;
@property (nonatomic, assign) BOOL glassRipple;
// Drives the running-indicator material (filament, etched, ink, ringed dot).
@property (nonatomic, assign) DKDockFinish dockFinish;
@property (nonatomic, assign) CGFloat indicatorLift;
@property (nonatomic, assign) BOOL activeFrontmost;
@property (nonatomic, assign) BOOL dimmedForHiddenApp;
@property (nonatomic, assign) BOOL pressed;
@property (nonatomic, assign) BOOL mergeTargetHighlighted;
@property (nonatomic, assign) BOOL pixelSlotHighlighted;
@property (nonatomic, assign) BOOL isSeparator;
@property (nonatomic, assign) BOOL isSpacer;
@property (nonatomic, assign) DKOrientation orientation;
@property (nonatomic, assign) CGFloat floorThickness;

- (void)setIconImage:(nullable NSImage *)image;
- (void)showSpringLoadProgressForDuration:(NSTimeInterval)duration;
- (void)clearSpringLoadProgress;
// Exact 0x10007faf0 press transform (scale + lift along orientation normal)
- (void)setPressScale:(CGFloat)scale liftFraction:(CGFloat)liftFraction orientation:(DKOrientation)orientation;
- (void)setPressedDimmed:(BOOL)pressed animated:(BOOL)animated;
- (void)layoutForTileRect:(CGRect)rect tileInset:(CGFloat)inset baseTileSize:(float)baseTileSize orientation:(DKOrientation)orientation darkAppearance:(BOOL)dark scale:(CGFloat)scale;
@end

// Mirrors Tile & subclasses (DOCKFileTile, DOCKProcessTile, DOCKFolderTile, DOCKTrashTile, DOCKWindowTile, DOCKSeparatorTile)
@interface DKTile : NSObject

@property (nonatomic, copy) NSString *identifier;
@property (nonatomic, assign) DKTileKind kind;
@property (nonatomic, copy) NSString *label;
@property (nonatomic, copy, nullable) NSString *secondaryLabel;
@property (nonatomic, copy, nullable) NSString *path;
@property (nonatomic, copy, nullable) NSString *bundleIdentifier;
@property (nonatomic, copy, nullable) NSString *urlString;

// Running / process state
@property (nonatomic, assign) pid_t processPID;
@property (nonatomic, assign) BOOL running;
@property (nonatomic, assign) BOOL activeFrontmost;
@property (nonatomic, assign) BOOL hiddenApp;
@property (nonatomic, assign) BOOL notResponding;
@property (nonatomic, assign) BOOL alreadyForceQuit;
@property (nonatomic, assign) BOOL launching;
@property (nonatomic, assign) BOOL pinned;
@property (nonatomic, assign) BOOL isFinder;
@property (nonatomic, assign) BOOL broken;   // DOCKFileTile convertToBroken/convertFromBroken (? missing target)
@property (nonatomic, assign) BOOL exiting;  // Animating 500ms Dock.app death/eviction collapse prior to removal

// Stack / folder preferences
@property (nonatomic, assign) DKStackShowAs showAs;
@property (nonatomic, assign) DKStackDisplayAs displayAs;
@property (nonatomic, assign) DKStackSortBy sortBy;
@property (nonatomic, assign) NSInteger recentsListType;
@property (nonatomic, copy, nullable) NSArray<NSURL *> * (^recentApplicationURLsProvider)(void);
@property (nonatomic, assign) BOOL smallSpacer;

// App Group metadata (for DKTileKindAppGroup)
@property (nonatomic, copy) NSArray<DKTileRecord *> *groupItems;
@property (nonatomic, assign) DKAppGroupOpenStyle groupStyle;
@property (nonatomic, assign) BOOL festiveFinderEnabled;

// Minimized window metadata (for DKTileKindMinimizedWindow)
@property (nonatomic, assign) uint32_t windowID;
@property (nonatomic, assign) pid_t windowOwnerPID;
@property (nonatomic, strong, nullable) NSImage *windowThumbnail;
@property (nonatomic, strong, nullable) NSImage *appBadgeIcon;
@property (nonatomic, assign) BOOL hiddenForMinimizeAnimation;
@property (nonatomic, assign) float minimizeRevealOpacity;

// Status badge & progress
@property (nonatomic, copy, nullable) NSString *statusLabel;
@property (nonatomic, assign) float progress; // < 0 means hidden

// Animated properties matching Apple's Tile ivars
@property (nonatomic, assign) DKFloatAnim scaleAnim;
@property (nonatomic, assign) DKFloatAnim blendAnim;
@property (nonatomic, assign) DKFloatAnim squeezeAnim;
@property (nonatomic, assign) DKFloatAnim positionUnitAnim;
@property (nonatomic, assign) DKFloatAnim pressScaleAnim;
@property (nonatomic, assign) DKFloatRectAnim rectAnim;

// Bounce state matching Tile._bouncing / _bounceEnding / _bounceStop / _notifyBounce
@property (nonatomic, assign) DKBounceMode bounceMode;
@property (nonatomic, assign) double bounceStartMs;
@property (nonatomic, assign) double bounceMaxDurationMs;
@property (nonatomic, assign) BOOL bounceStopRequested;
@property (nonatomic, assign) float bounceHeight; // 0..1

// Computed layout frame (in host window coordinates)
@property (nonatomic, assign) CGRect currentFrame;

// Visual representation
@property (nonatomic, strong, nullable) NSImage *icon;
// Foreground glass-blended glyph image (IconServices iconDescription bg=1) used when
// macOS 26 Clear / Tinted icon appearance renders on top of a live NSGlassEffectView.
@property (nonatomic, strong, nullable) NSImage *glassForegroundIcon;
// Borrowed; stays valid until the foreground image changes or the tile is deallocated.
@property (nonatomic, assign, readonly, nullable) CGImageRef glassForegroundCGImage;
@property (nonatomic, strong, readonly) DKTileLayer *layer;
@property (nonatomic, assign) BOOL usesExternalLiquidGlass;

- (instancetype)initWithKind:(DKTileKind)kind;
+ (instancetype)tileFromRecord:(DKTileRecord *)record;
- (DKTileRecord *)toRecord;

// Bounce lifecycle (exact 0x10002d9f4 semantics)
- (void)startLaunchBounceAtMs:(double)nowMs;
- (void)startAttentionBounceCritical:(BOOL)critical atMs:(double)nowMs;
- (void)requestStopBounceAtMs:(double)nowMs;
- (void)cancelBounceImmediately;
// Returns YES while still bouncing
- (BOOL)updateBounceAtMs:(double)nowMs;

// Press scale (exact 0x10002e544 / 0x10002e600)
- (void)beginPressScaleAtMs:(double)nowMs;
- (void)endPressScaleAtMs:(double)nowMs;

// Position & scale animation helpers
- (void)animatePositionUnitTo:(float)unit atMs:(double)nowMs durationMs:(double)durationMs;
- (void)setPositionUnitImmediate:(float)unit;
- (void)setScaleImmediate:(float)scale;
- (void)animateScaleFrom:(float)fromScale to:(float)toScale atMs:(double)nowMs durationMs:(double)durationMs;
- (void)animateScaleTo:(float)toScale atMs:(double)nowMs durationMs:(double)durationMs;
- (void)setBlendImmediate:(float)blend;
- (void)animateBlendFrom:(float)fromBlend to:(float)toBlend atMs:(double)nowMs durationMs:(double)durationMs;
- (void)animateBlendTo:(float)toBlend atMs:(double)nowMs durationMs:(double)durationMs;
- (void)setSqueezeImmediate:(float)squeeze;
- (void)animateSqueezeTo:(float)squeeze atMs:(double)nowMs durationMs:(double)durationMs;

// Exact Dock.app unpinned launch (350ms 0.1->1.0 scale + 0->1 alpha) & death collapse (500ms ->0)
- (void)beginUnpinnedLaunchAnimationAtMs:(double)nowMs;
- (void)beginDeathCollapseAnimationAtMs:(double)nowMs;

// Advances all active DKFloatAnim/DKFloatRectAnim + bounce; returns YES if still animating
- (BOOL)tickAnimationsAtMs:(double)nowMs;

// Helper predicates
- (BOOL)isDraggable;
- (BOOL)isRemovable;
- (BOOL)acceptsFileDrop;
- (BOOL)suppressesLaunchBounce;
- (void)refreshIconForDarkAppearance:(BOOL)dark trashFull:(BOOL)trashFull;
+ (CGRect)minimizedThumbnailNormalizedRectForSourceSize:(CGSize)srcSize;
+ (NSImage *)renderFestiveFinderIconFromBase:(NSImage *)baseIcon;
+ (NSImage *)renderBrokenTileIconForDarkAppearance:(BOOL)dark;
+ (NSImage *)renderAppGroupIconForItems:(NSArray<DKTileRecord *> *)items darkAppearance:(BOOL)dark;
+ (NSImage *)renderAppGroupIconForItems:(NSArray<DKTileRecord *> *)items
                         darkAppearance:(BOOL)dark
                   includeGlassBackdrop:(BOOL)includeBackdrop;

@end

NS_ASSUME_NONNULL_END
