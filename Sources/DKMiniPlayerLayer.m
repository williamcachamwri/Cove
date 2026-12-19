#import "DKMiniPlayerLayer.h"
#import <CoreText/CoreText.h>
#import <math.h>

static CGFloat DKClampCG(CGFloat v, CGFloat lo, CGFloat hi) {
    return (v < lo) ? lo : ((v > hi) ? hi : v);
}

static CGFloat DKSmoothstep(CGFloat edge0, CGFloat edge1, CGFloat x) {
    if (edge1 <= edge0) return (x >= edge1) ? 1.0 : 0.0;
    CGFloat t = DKClampCG((x - edge0) / (edge1 - edge0), 0.0, 1.0);
    return t * t * (3.0 - 2.0 * t);
}

static NSString *DKFormatMediaTime(double seconds) {
    if (!isfinite(seconds) || seconds < 0.0) seconds = 0.0;
    long total = (long)floor(seconds + 0.05);
    long hrs = total / 3600;
    long mins = (total % 3600) / 60;
    long secs = total % 60;
    if (hrs > 0) {
        return [NSString stringWithFormat:@"%ld:%02ld:%02ld", hrs, mins, secs];
    }
    return [NSString stringWithFormat:@"%ld:%02ld", mins, secs];
}

static CGImageRef _Nullable DKCreateSymbolCGImage(NSString *symbolName,
                                                  CGFloat pointSize,
                                                  NSFontWeight weight,
                                                  NSColor *tintColor,
                                                  CGFloat scale) {
    NSImage *sym = [NSImage imageWithSystemSymbolName:symbolName accessibilityDescription:nil];
    if (!sym) return nil;
    NSImageSymbolConfiguration *cfg = [NSImageSymbolConfiguration configurationWithPointSize:pointSize
                                                                                      weight:weight];
    NSImage *configured = [sym imageWithSymbolConfiguration:cfg] ?: sym;
    NSSize sz = configured.size;
    if (sz.width < 1.0 || sz.height < 1.0) sz = NSMakeSize(pointSize, pointSize);

    CGFloat pxW = ceil(sz.width * scale);
    CGFloat pxH = ceil(sz.height * scale);
    if (pxW < 2.0 || pxH < 2.0) return nil;

    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(NULL, (size_t)pxW, (size_t)pxH, 8, 0, cs,
                                             kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Host);
    CGColorSpaceRelease(cs);
    if (!ctx) return nil;

    NSGraphicsContext *nsCtx = [NSGraphicsContext graphicsContextWithCGContext:ctx flipped:NO];
    [NSGraphicsContext saveGraphicsState];
    [NSGraphicsContext setCurrentContext:nsCtx];
    CGContextScaleCTM(ctx, scale, scale);

    NSRect drawRect = NSMakeRect(0, 0, sz.width, sz.height);
    [configured drawInRect:drawRect fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1.0];
    [tintColor setFill];
    NSRectFillUsingOperation(drawRect, NSCompositingOperationSourceAtop);

    [NSGraphicsContext restoreGraphicsState];
    CGImageRef out = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    return out;
}

static CGImageRef _Nullable DKCreateCrispArtworkCGImage(NSImage * _Nullable image, CGFloat targetPx) {
    if (!image) return nil;
    NSRect proposed = NSMakeRect(0, 0, targetPx, targetPx);
    CGImageRef cg = [image CGImageForProposedRect:&proposed context:nil hints:@{
        NSImageHintCTM: [NSAffineTransform transform]
    }];
    if (cg && CGImageGetWidth(cg) >= 64) {
        return CGImageRetain(cg);
    }
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(NULL, (size_t)targetPx, (size_t)targetPx, 8, 0, cs,
                                             kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Host);
    CGColorSpaceRelease(cs);
    if (!ctx) return NULL;
    NSGraphicsContext *nsCtx = [NSGraphicsContext graphicsContextWithCGContext:ctx flipped:NO];
    [NSGraphicsContext saveGraphicsState];
    [NSGraphicsContext setCurrentContext:nsCtx];
    [image drawInRect:NSMakeRect(0, 0, targetPx, targetPx) fromRect:NSZeroRect operation:NSCompositingOperationCopy fraction:1.0];
    [NSGraphicsContext restoreGraphicsState];
    CGImageRef out = CGBitmapContextCreateImage(ctx);
