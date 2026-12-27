#import <AppKit/AppKit.h>
#import <QuartzCore/QuartzCore.h>
#import "DKTypes.h"

NS_ASSUME_NONNULL_BEGIN

// A living scene painted inside (and just above) the Dock floor.
// Every motion is a Core Animation timeline or emitter, so it runs in the
// render server: the app's CPU stays idle while the scene moves.
@interface DKDockThemeScene : CALayer

@property (nonatomic, readonly) DKDockFinish finish;
// Body art is clipped to this layer. Callers mask it with the floor path.
@property (nonatomic, strong, readonly) CALayer *bodyLayer;
// Decorations that rise above the Dock's top edge (never clipped).
@property (nonatomic, strong, readonly) CALayer *edgeLayer;
// Particles, edge art and timelines. Widget pills stay static.
@property (nonatomic, assign) BOOL decorated;
@property (nonatomic, assign) BOOL paused;

- (instancetype)initWithFinish:(DKDockFinish)finish;
// bounds is the Dock floor; bodyHeight may be taller when a bezel ear rises out of it.
- (void)layoutInBounds:(CGRect)bounds bodyHeight:(CGFloat)bodyHeight orientation:(DKOrientation)orientation scale:(CGFloat)scale;
// Pointer over the Dock, in the scene's coordinates. Each theme answers it
// (stems part, water ripples, pines shake, city windows wake up).
- (void)pointerMovedTo:(CGPoint)point active:(BOOL)active;

// Shared procedural textures (deterministic, cached).
+ (nullable NSImage *)textureNamed:(NSString *)name;
// Theme palette used by indicators, Settings previews and icon grading.
+ (NSColor *)accentColorForFinish:(DKDockFinish)finish;
+ (BOOL)finishIsDark:(DKDockFinish)finish;
// Subtle color grade applied to app icons so they belong to the scene.
+ (nullable NSArray *)iconFiltersForFinish:(DKDockFinish)finish;

@end

NS_ASSUME_NONNULL_END
