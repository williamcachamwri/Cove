#import <AppKit/AppKit.h>
#import <CoreGraphics/CoreGraphics.h>
#import "DKGenieEffect.h"

NS_ASSUME_NONNULL_BEGIN

@protocol MTLTexture;

// Specification for one animation inside a synchronized batch (all start on the exact same VSync).
@interface DKGenieAnimationSpec : NSObject
@property (nonatomic, strong, nullable) id<MTLTexture> preparedTexture;
@property (nonatomic, assign, nullable) CGImageRef windowImage; // non-owning; caller keeps alive across playBatchAnimations:
@property (nonatomic, assign) CGRect srcRectQuartz;
@property (nonatomic, copy) CGRect (^dstRectProvider)(void);
@property (nonatomic, assign) DKOrientation orientation;
@property (nonatomic, assign) DKMinimizeEffect effect;
@property (nonatomic, assign) BOOL minimizing;
@property (nonatomic, assign) BOOL fadeOutAtEnd;
@property (nonatomic, assign) double durationMs;
@property (nonatomic, copy, nullable) void (^onProgress)(float progress);
@property (nonatomic, copy, nullable) void (^completion)(void);
@end

// Live GPU-accelerated 120fps Genie / Scale / Suck overlay renderer (pure Objective-C + Metal).
// Renders Dock.app's exact WAGenieAnimation / WASuckAnimation / Scale mesh on a transparent,
// click-through full-screen overlay window covering the target NSScreen.
@interface DKGenieOverlayController : NSObject

// Crisp Retina window snapshot via SkyLight SLSHWCaptureWindowList (frameless 2x, ~16ms)
// with graceful fallback to CGWindowListCreateImage. Returns a retained CGImageRef (caller releases).
+ (nullable CGImageRef)copyWindowSnapshotForWindowID:(CGWindowID)windowID CF_RETURNS_RETAINED;

// Thread-safe: uploads a CGImage snapshot into a mipmapped Metal texture on a background queue
// so the main thread spends 0ms decoding/uploading textures on Frame 0.
- (nullable id<MTLTexture>)prepareTextureFromCGImage:(CGImageRef)image;

// Coordinate conversion helpers between AppKit (bottom-left Y-up) and Quartz (top-left Y-down)
+ (CGRect)quartzRectFromAppKitRect:(NSRect)appKitRect;
+ (NSRect)appKitRectFromQuartzRect:(CGRect)quartzRect;

// Plays a minimize (minimizing=YES: t 0->1) or unminimize (minimizing=NO: t 1->0) animation.
// srcRectQuartz: original full window frame in Quartz global coordinates.
// dstRectProvider: called every frame on main thread to retrieve the live Dock tile rect in Quartz coords.
// onFirstFrame: invoked right after Frame 0 is committed so callers can hide the real window with 0ms flash.
// onProgress: optional per-frame progress callback [0..1] (used to cross-fade the tile thumbnail cleanly).
// durationMs: exact duration in ms (Genie 500ms / Scale 200ms / Suck 400ms; 10x Shift, 2x Control).
// completion: invoked once on main thread right when the animation settles.
- (void)playAnimationWithWindowImage:(CGImageRef)windowImage
                       srcRectQuartz:(CGRect)srcRectQuartz
                dstRectQuartzProvider:(CGRect (^)(void))dstRectProvider
                         orientation:(DKOrientation)orientation
                              effect:(DKMinimizeEffect)effect
                          minimizing:(BOOL)minimizing
                        fadeOutAtEnd:(BOOL)fadeOutAtEnd
                          durationMs:(double)durationMs
                        onFirstFrame:(nullable void (^)(void))onFirstFrame
                          onProgress:(nullable void (^)(float progress))onProgress
                          completion:(nullable void (^)(void))completion;

// Starts 1 or more animations on the exact same Metal frame & start timestamp (zero stagger,
// single nextDrawable call) so multi-window restore matches native Dock.app simultaneous Genie.
- (void)playBatchAnimations:(NSArray<DKGenieAnimationSpec *> *)specs
               onFirstFrame:(nullable void (^)(void))onFirstFrame;

// Cancels all running animations and hides overlay windows cleanly.
- (void)cancelAll;

// Offscreen Metal render helper for unit tests & frame-by-frame visual verification.
- (nullable NSImage *)renderDebugFrameWithWindowImage:(CGImageRef)windowImage
                                        srcRectQuartz:(CGRect)srcRectQuartz
                                        dstRectQuartz:(CGRect)dstRectQuartz
                                            direction:(DKMinimizeDirection)direction
                                               effect:(DKMinimizeEffect)effect
                                             progress:(float)progress
                                           canvasRect:(CGRect)canvasQuartz
                                                scale:(CGFloat)scale;

@end

NS_ASSUME_NONNULL_END
