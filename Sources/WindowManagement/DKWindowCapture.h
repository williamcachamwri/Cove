#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// Native macOS 14+ ScreenCaptureKit window & display-excluding-windows capture pipeline
// with a short-TTL (1.5s) cached SCShareableContent snapshot and automatic zero-regression
// fallback to SLSHWCaptureWindowList / CGWindowListCreateImage via dlsym on error or > 90ms timeout.
@interface DKWindowCapture : NSObject

+ (BOOL)isScreenCaptureKitAvailable;
+ (BOOL)isAnyCaptureAvailable;
+ (void)prewarm;

// Captures a single window at crisp Retina resolution. Returns a retained CGImageRef (caller releases).
+ (nullable CGImageRef)copyWindowImageForWindowID:(CGWindowID)windowID CF_RETURNS_RETAINED;

// Captures a display (or display-relative crop rect) excluding the specified CGWindowIDs using
// ScreenCaptureKit's SCContentFilter(display:excludingWindows:). Returns NULL on error or timeout
// so callers can fall back to CGWindowListCreateImage.
+ (nullable CGImageRef)copyDisplayImageForDisplayID:(CGDirectDisplayID)displayID
                                     cropRectQuartz:(CGRect)cropRectQuartz
                                displayQuartzBounds:(CGRect)displayQuartzBounds
                                              scale:(CGFloat)scale
                                 excludingWindowIDs:(nullable NSArray<NSNumber *> *)excludedWindowIDs CF_RETURNS_RETAINED;

@end

NS_ASSUME_NONNULL_END
