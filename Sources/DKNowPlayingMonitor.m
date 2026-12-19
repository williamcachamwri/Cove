#import "DKNowPlayingMonitor.h"
#import <ApplicationServices/ApplicationServices.h>
#import <CoreGraphics/CoreGraphics.h>
#import <math.h>
#import <string.h>

typedef Boolean (*DKMRSendCommandFn)(int32_t command, CFDictionaryRef _Nullable options);
typedef void (*DKMRSetElapsedTimeFn)(double elapsedSeconds);

static NSString *DKTrimmedString(id _Nullable obj) {
    if (![obj isKindOfClass:[NSString class]]) return @"";
    return [(NSString *)obj stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
}

static double DKNumberOrZero(id _Nullable obj) {
    if ([obj respondsToSelector:@selector(doubleValue)]) {
        double v = [obj doubleValue];
        return isfinite(v) ? v : 0.0;
    }
    return 0.0;
}

static void DKExtractArtworkPalette(NSImage * _Nullable image, NSColor * _Nullable *outPrimary, NSColor * _Nullable *outSecondary) {
    if (outPrimary) *outPrimary = nil;
    if (outSecondary) *outSecondary = nil;
    if (!image) return;
    CGImageRef cg = [image CGImageForProposedRect:NULL context:nil hints:nil];
    if (!cg) return;

    enum { dim = 14 };
    uint8_t pixels[dim * dim * 4];
    memset(pixels, 0, sizeof(pixels));
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(pixels, dim, dim, 8, dim * 4, cs,
                                             kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(cs);
    if (!ctx) return;

    CGContextSetInterpolationQuality(ctx, kCGInterpolationLow);
    CGContextDrawImage(ctx, CGRectMake(0, 0, dim, dim), cg);
    CGContextRelease(ctx);

    double rSum = 0.0, gSum = 0.0, bSum = 0.0, wSum = 0.0;
    double rRight = 0.0, gRight = 0.0, bRight = 0.0, wRight = 0.0;
    for (size_t y = 0; y < dim; ++y) {
        for (size_t x = 0; x < dim; ++x) {
            size_t i = y * dim + x;
            double a = pixels[i * 4 + 3] / 255.0;
            if (a < 0.25) continue;
            double r = (pixels[i * 4 + 0] / 255.0) / a;
            double g = (pixels[i * 4 + 1] / 255.0) / a;
            double b = (pixels[i * 4 + 2] / 255.0) / a;
            double maxC = fmax(r, fmax(g, b));
            double minC = fmin(r, fmin(g, b));
            double sat = (maxC > 0.001) ? ((maxC - minC) / maxC) : 0.0;
            double lum = 0.299 * r + 0.587 * g + 0.114 * b;
            // Favor vibrant mid-tone colors (like the rich purple/violet in anime/album covers)
            double midBoost = 1.0 - fabs(lum - 0.45);
            double weight = (0.18 + sat * 3.0) * fmax(0.25, midBoost);
            rSum += r * weight;
            gSum += g * weight;
            bSum += b * weight;
            wSum += weight;
            if (x >= dim / 2) {
                // Sample right edge of artwork so the gradient blends seamlessly off the feathered right side
                rRight += r * (0.4 + sat * 1.8);
                gRight += g * (0.4 + sat * 1.8);
                bRight += b * (0.4 + sat * 1.8);
                wRight += (0.4 + sat * 1.8);
            }
        }
    }
    if (wSum < 0.001) return;
    CGFloat pr = (CGFloat)fmin(1.0, fmax(0.0, rSum / wSum));
    CGFloat pg = (CGFloat)fmin(1.0, fmax(0.0, gSum / wSum));
    CGFloat pb = (CGFloat)fmin(1.0, fmax(0.0, bSum / wSum));
    NSColor *primary = [NSColor colorWithSRGBRed:pr green:pg blue:pb alpha:1.0];

    CGFloat sr = (wRight > 0.001) ? (CGFloat)fmin(1.0, fmax(0.0, rRight / wRight)) : pr * 0.65;
    CGFloat sg = (wRight > 0.001) ? (CGFloat)fmin(1.0, fmax(0.0, gRight / wRight)) : pg * 0.65;
    CGFloat sb = (wRight > 0.001) ? (CGFloat)fmin(1.0, fmax(0.0, bRight / wRight)) : pb * 0.65;
    // Deepen slightly so white bold title & controls always pop crisply
    NSColor *secondary = [NSColor colorWithSRGBRed:sr * 0.62 green:sg * 0.62 blue:sb * 0.68 alpha:1.0];

    if (outPrimary) *outPrimary = primary;
    if (outSecondary) *outSecondary = secondary;
}

#pragma mark - DKNowPlayingSnapshot

@interface DKNowPlayingSnapshot ()
@property (nonatomic, assign) BOOL favoriteWasExplicit;
@end

@implementation DKNowPlayingSnapshot

- (instancetype)init {
    self = [super init];
    if (self) {
        _title = @"";
        _artist = @"";
        _album = @"";
        _refreshedAt = CFAbsoluteTimeGetCurrent();
    }
    return self;
}

- (id)copyWithZone:(nullable NSZone *)zone {
    DKNowPlayingSnapshot *c = [[DKNowPlayingSnapshot allocWithZone:zone] init];
    c.title = self.title;
    c.artist = self.artist;
    c.album = self.album;
    c.bundleIdentifier = self.bundleIdentifier;
    c.parentBundleIdentifier = self.parentBundleIdentifier;
    c.contentItemIdentifier = self.contentItemIdentifier;
    c.processIdentifier = self.processIdentifier;
    c.playing = self.playing;
    c.favorite = self.favorite;
    c.duration = self.duration;
    c.elapsedTime = self.elapsedTime;
    c.playbackRate = self.playbackRate;
    c.refreshedAt = self.refreshedAt;
    c.artworkData = self.artworkData;
    c.artworkImage = self.artworkImage;
    c.dominantColor = self.dominantColor;
    c.secondaryColor = self.secondaryColor;
    return c;
}

- (double)interpolatedElapsedTime {
    double base = fmax(0.0, self.elapsedTime);
    if (self.playing && self.playbackRate > 0.0 && self.refreshedAt > 0.0) {
        double dt = CFAbsoluteTimeGetCurrent() - self.refreshedAt;
        if (dt > 0.0 && dt < 3600.0) {
            base += dt * self.playbackRate;
        }
    }
    if (self.duration > 0.0 && base > self.duration) {
        base = self.duration;
    }
    return base;
}

- (NSString *)trackIdentityKey {
    return [NSString stringWithFormat:@"%@|%@|%@|%@",
            self.preferredBundleIdentifier ?: @"",
            self.title ?: @"",
            self.artist ?: @"",
            self.contentItemIdentifier ?: @""];
}

- (NSString *)displayTitle {
    if (self.title.length > 0) return self.title;
    if (self.artist.length > 0) return self.artist;
    if (self.album.length > 0) return self.album;
    return @"";
}

- (nullable NSString *)preferredBundleIdentifier {
    if (self.parentBundleIdentifier.length > 0) return self.parentBundleIdentifier;
    if (self.bundleIdentifier.length > 0) return self.bundleIdentifier;
    return nil;
}

- (BOOL)hasVisibleMetadata {
    return self.title.length > 0 || self.artist.length > 0 || self.album.length > 0 || self.artworkData.length > 0;
}

- (BOOL)isEquivalentToSnapshot:(nullable DKNowPlayingSnapshot *)other {
    if (!other) return NO;
    if (self.playing != other.playing) return NO;
    if (self.favorite != other.favorite) return NO;
    if (![self.title isEqualToString:other.title]) return NO;
    if (![self.artist isEqualToString:other.artist]) return NO;
    if (![self.album isEqualToString:other.album]) return NO;
    NSString *b1 = self.preferredBundleIdentifier ?: @"";
    NSString *b2 = other.preferredBundleIdentifier ?: @"";
    if (![b1 isEqualToString:b2]) return NO;
    NSString *c1 = self.contentItemIdentifier ?: @"";
    NSString *c2 = other.contentItemIdentifier ?: @"";
    if (![c1 isEqualToString:c2]) return NO;
    if (self.artworkData.length != other.artworkData.length) return NO;
    if (self.artworkData.length > 0 && ![self.artworkData isEqualToData:other.artworkData]) return NO;
    if (fabs(self.duration - other.duration) > 0.5) return NO;
    if (fabs(self.elapsedTime - other.elapsedTime) > 1.2) return NO;
    return YES;
}

@end

