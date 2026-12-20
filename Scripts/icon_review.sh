#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

ICON_BUNDLE="${2:-Icon/AppIcon.icon}"
OUT_SHEET="${1:-build/icon_review_sheet.png}"
mkdir -p "$(dirname "$OUT_SHEET")"

ICTOOL=""
for cand in \
  "/Applications/Xcode.app/Contents/Applications/Icon Composer.app/Contents/Executables/ictool" \
  "/Applications/Xcode-beta.app/Contents/Applications/Icon Composer.app/Contents/Executables/ictool"; do
  if [[ -x "$cand" ]]; then
    ICTOOL="$cand"
    break
  fi
done
if [[ -z "$ICTOOL" ]]; then
  echo "ictool not found" >&2
  exit 1
fi

TMP_DIR=$(mktemp -d)
trap 'rm -rf "$TMP_DIR"' EXIT

# Render all 4 macOS Liquid Glass looks at 256pt (512px @2x) plus 32pt & 16pt small-size checks
"$ICTOOL" "$ICON_BUNDLE" --export-image --output-file "$TMP_DIR/default_256.png" --platform macOS --rendition Default --width 256 --height 256 --scale 2
"$ICTOOL" "$ICON_BUNDLE" --export-image --output-file "$TMP_DIR/dark_256.png"    --platform macOS --rendition Dark    --width 256 --height 256 --scale 2
"$ICTOOL" "$ICON_BUNDLE" --export-image --output-file "$TMP_DIR/tinted_256.png"  --platform macOS --rendition TintedDark --width 256 --height 256 --scale 2
"$ICTOOL" "$ICON_BUNDLE" --export-image --output-file "$TMP_DIR/clear_256.png"   --platform macOS --rendition ClearDark  --width 256 --height 256 --scale 2
"$ICTOOL" "$ICON_BUNDLE" --export-image --output-file "$TMP_DIR/default_32.png"  --platform macOS --rendition Default --width 32  --height 32  --scale 2
"$ICTOOL" "$ICON_BUNDLE" --export-image --output-file "$TMP_DIR/default_16.png"  --platform macOS --rendition Default --width 16  --height 16  --scale 2

# Composite contact sheet using pure Objective-C one-shot tool (zero Swift, zero external deps)
cat <<'OBJC' > "$TMP_DIR/compose.m"
#import <AppKit/AppKit.h>

int main(int argc, const char *argv[]) {
    if (argc < 3) return 1;
    @autoreleasepool {
        NSString *dir = [NSString stringWithUTF8String:argv[1]];
        NSString *outPath = [NSString stringWithUTF8String:argv[2]];

        CGFloat W = 1120, H = 560;
        NSBitmapImageRep *rep = [[NSBitmapImageRep alloc]
            initWithBitmapDataPlanes:NULL pixelsWide:(NSInteger)W pixelsHigh:(NSInteger)H
            bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO
            colorSpaceName:NSCalibratedRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
        NSGraphicsContext *ctx = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
        [NSGraphicsContext saveGraphicsState];
        [NSGraphicsContext setCurrentContext:ctx];

        // Split light/dark neutral wallpaper canvas so Clear & Dark & Default all read honestly
        [[NSColor colorWithSRGBRed:0.93 green:0.94 blue:0.96 alpha:1.0] setFill];
        NSRectFill(NSMakeRect(0, 0, 280, H));
        [[NSColor colorWithSRGBRed:0.11 green:0.12 blue:0.15 alpha:1.0] setFill];
        NSRectFill(NSMakeRect(280, 0, W - 280, H));

        NSArray *cards = @[
            @[@"default_256.png", @"Default (Light)", @(YES)],
            @[@"dark_256.png",    @"Dark",            @(NO)],
            @[@"tinted_256.png",  @"Tinted",          @(NO)],
            @[@"clear_256.png",   @"Clear",           @(NO)],
        ];
        for (NSUInteger i = 0; i < cards.count; ++i) {
            NSImage *img = [[NSImage alloc] initWithContentsOfFile:[dir stringByAppendingPathComponent:cards[i][0]]];
            CGFloat cx = i * 280.0 + 30.0;
            [img drawInRect:NSMakeRect(cx, 260, 220, 220) fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1.0];
            BOOL isLight = [cards[i][2] boolValue];
            NSDictionary *attrs = @{
                NSFontAttributeName: [NSFont systemFontOfSize:16 weight:NSFontWeightSemibold],
                NSForegroundColorAttributeName: isLight ? [NSColor colorWithWhite:0.12 alpha:1.0] : [NSColor colorWithWhite:0.94 alpha:1.0],
            };
            NSString *lbl = cards[i][1];
            NSSize ls = [lbl sizeWithAttributes:attrs];
            [lbl drawAtPoint:NSMakePoint(i * 280.0 + (280.0 - ls.width) * 0.5, 224) withAttributes:attrs];
        }

        // Bottom strip: true-scale 64pt, 32pt, 16pt legibility check on light & dark
        NSImage *i256 = [[NSImage alloc] initWithContentsOfFile:[dir stringByAppendingPathComponent:@"default_256.png"]];
        NSImage *i32  = [[NSImage alloc] initWithContentsOfFile:[dir stringByAppendingPathComponent:@"default_32.png"]];
        NSImage *i16  = [[NSImage alloc] initWithContentsOfFile:[dir stringByAppendingPathComponent:@"default_16.png"]];
        [i256 drawInRect:NSMakeRect(42,  92, 64, 64) fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1.0];
        [i32  drawInRect:NSMakeRect(134, 108, 32, 32) fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1.0];
        [i16  drawInRect:NSMakeRect(194, 116, 16, 16) fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1.0];

        [i256 drawInRect:NSMakeRect(340, 92, 64, 64) fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1.0];
        [i32  drawInRect:NSMakeRect(432, 108, 32, 32) fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1.0];
        [i16  drawInRect:NSMakeRect(492, 116, 16, 16) fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1.0];

        NSDictionary *smallAttrs = @{
            NSFontAttributeName: [NSFont systemFontOfSize:13 weight:NSFontWeightMedium],
            NSForegroundColorAttributeName: [NSColor colorWithWhite:0.72 alpha:1.0],
        };
        [@"Small-size legibility check: 64pt · 32pt · 16pt (macOS 27 Liquid Glass)" drawAtPoint:NSMakePoint(340, 44) withAttributes:smallAttrs];

        [NSGraphicsContext restoreGraphicsState];
        NSData *png = [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
        [png writeToFile:outPath atomically:YES];
    }
    return 0;
}
OBJC
xcrun clang -fobjc-arc -framework AppKit "$TMP_DIR/compose.m" -o "$TMP_DIR/compose"
"$TMP_DIR/compose" "$TMP_DIR" "$OUT_SHEET"
echo "Wrote icon review contact sheet -> $OUT_SHEET"
