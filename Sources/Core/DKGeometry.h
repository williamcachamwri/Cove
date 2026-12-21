#ifndef DK_GEOMETRY_H
#define DK_GEOMETRY_H

#include "DKTypes.h"
#include <stdbool.h>
#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

// Modern Liquid Glass insets computed by 0x100078598
typedef struct DKFloorInsets {
    float tileInset;
    float distanceBottom;
    float distanceTop;
    float distanceSides;
    float effectiveTileSize; // desiredTileSize + 2 * tileInset
} DKFloorInsets;

// Per-tile input to the 6-stage Apple Dock layout solver
typedef struct DKTileLayoutInput {
    float scale;         // 1.0 normal tile, 0.45 separator, 1.0 spacer, 3.25 inline mini player
    float squeeze;       // 0..1 insertion/removal squeeze animation
    float positionUnit;  // animated cumulative unit offset along bar (from 0x100011268)
    float bounceHeight;  // 0..1 normalized parabolic bounce height
    bool  notifyBounce;  // true = attention bounce (peeks over autohide), false = launch bounce
    bool  fixedCrossSize;// true = keep cross-axis thickness fixed at tileSize (e.g. wide mini player)
} DKTileLayoutInput;

// Per-tile output rect in AppKit screen coordinates (origin bottom-left)
typedef struct DKTileLayoutOutput {
    DKFloatRect frame;      // icon slot rect (warped + bounced + autohide-shifted)
    float       visualSize; // warped tile size along primary axis
    float       tileInset;  // icon inner padding from 0x100078598
} DKTileLayoutOutput;

// Master Dock layout parameters & outputs (AppKit screen coordinates: origin bottom-left)
typedef struct DKLayoutParams {
    DKOrientation orientation;
    float screenX;
    float screenY;
    float screenWidth;
    float screenHeight;
    float desiredTileSize;    // user tilesize preference (16..128)
    float actualLargeSize;    // user largesize preference (16..128)
    bool  magnificationOn;
    float fishNow;            // 0..1 animated fisheye strength
    float cursorPrimary;      // mouse x (bottom) or y (left/right) in screen coords
    bool  cursorValid;
    float autoHideNow;        // 0 = fully visible, 1 = fully hidden
    bool  modernGlass;        // true on macOS 27 Liquid Glass (0x100114acc != 0)
    bool  isRTL;
} DKLayoutParams;

typedef struct DKLayoutResult {
    DKFloorInsets insets;
    float tileSize;           // clamped effective tile size
    float largeSize;          // actualLargeSize + 2 * tileInset
    float fishSize;           // fSize * tileSize = 3.0 * tileSize
    float fishCenter;         // clamped cursor along [barLeft, barRight]
    float realScale;          // exact integrated sine amplitude (0x100011aa8)
    float currentFish;        // (largeSize - tileSize) * fishNow
    float barWidth;           // unwarped totalUnits * tileSize
    float barLeft;            // unwarped bar start along primary axis
    float barRight;           // unwarped bar end along primary axis
    float autoHideOffset;     // exact off-screen travel distance (0x100077ef4)
    float floorCornerRadius;  // exact ModernFloorLayer (26+) or Legacy FloorLayer (14/15) corner radius
    DKFloatRect floorFrame;   // warped floating Liquid Glass capsule rect (screen coords)
    DKFloatRect windowFrame;  // generous transparent host window frame enclosing max bounce/mag
} DKLayoutResult;

// Exact 0x100078598: insets and effective tileSize for desiredTileSize
DKFloorInsets DKComputeInsetsAndTileSize(float desiredTileSize, bool modernGlass);

// Exact 0x1000ea2b4..0x1000ea310: ModernFloorLayer corner radius table (macOS 26+)
float DKModernFloorCornerRadius(float tileSize);

// Exact macOS 14.6 (0x10017333c) & 15.8 (0x1002707e0) classic FloorLayer corner radius: round(tileSize * 5/16)
float DKLegacyFloorCornerRadius(float tileSize);

// Exact 0x10005bf08: fisheye animation duration in ms
double DKFisheyeDurationMs(float targetTileSize, float tileSize, float currentFish, bool dragging);

// Exact 0x10005c03c / 0x10005c314: autohide reveal/hide duration in ms
double DKAutoHideDurationMs(float currentOffset, float targetOffset, float autoHideSpeed);

// Exact 0x100077ef4: autohide translation distance in points
float DKAutoHideOffset(const DKFloorInsets *insets, float tileSize, float autoHideNow);

// Exact 0x100011a64..0x100011ac8: fisheye realScale amplitude
float DKComputeRealScale(float tileSize, float largeSize, float fishSize, float fishNow, bool magnificationOn);

// Exact 0x100011c2c..0x100011ca4: continuous monotonic coordinate warp F(x)
float DKWarpCoord(float x, float fishCenter, float fishSize, float realScale);

// Inverse warp (binary search on monotonic DKWarpCoord) for exact drag-slot mapping
float DKUnwarpCoord(float warpedX, float fishCenter, float fishSize, float realScale);

// Full 6-stage DockBar layout solver matching 0x10001149c..0x100012a60
void DKLayoutSolve(
    const DKLayoutParams *params,
    const DKTileLayoutInput *tiles,
    size_t tileCount,
    DKTileLayoutOutput *outTiles,
    DKLayoutResult *outResult
);

// Exact 0x10002dbc0..0x10002dc0c: launch bounce normalized height [0..1]
float DKBounceEvaluateLaunch(double elapsedMs, float halfPeriodMs);

// Exact 0x10002dc3c..0x10002dda8: 3-bounce damped attention physics (500ms@1.0, 326ms@0.5, 212ms@0.25)
// Returns normalized height [0..1] and writes cycleDone=true when one 3-bounce volley finishes.
float DKBounceEvaluateAttention(double elapsedMs, double cyclePeriodMs, bool *outInRest);

// Exact 0x100012138..0x1000122c0: bounce lift distance in points
float DKBounceLiftPoints(float bounceHeight, float tileSize, bool notifyBounce, float autoHideNow, float autoHideOffset);

// Exact 0x10000ab48: indicator dot tier
DKIndicatorTier DKIndicatorTierForSize(float tileSize);

// Exact 0x100048c7c: progress fill width (sentinel -2.0f -> 0, min height-1)
float DKProgressFillWidth(float progress, float trackWidth, float trackHeight, bool *outVisible);

// Exact 0x100072230..0x10007232c: Stack Fan item placement along R=3000pt circular arc
typedef struct DKFanItemLayout {
    double centerX;  // relative to fan origin
    double centerY;
    double angleRad; // Z-rotation in radians (-atan(y / (3000 - dx)))
    double iconSize;
} DKFanItemLayout;

size_t DKStackFanComputeLayout(
    size_t itemCount,
    double availableHeight,
    double iconSize,
    double itemSpacing,
    bool curveRight, // false = curve left (near right edge), true = curve right
    DKFanItemLayout *outItems,
    size_t maxOutItems
);

// Exact 0x10001b4d4..0x10001b6f4: Stack Grid layout solver
typedef struct DKGridLayoutMetrics {
    int columns;
    int rows;
    double cellSize;
    double iconSize;
    double gridWidth;
    double gridHeight;
    bool scrollable;
} DKGridLayoutMetrics;

DKGridLayoutMetrics DKStackGridComputeLayout(
    size_t itemCount,
    double stageWidth,
    double stageHeight,
    int preferredSizeStep // -1 for default 128pt, else 80 + step*16 clamped [80, 512]
);

#ifdef __cplusplus
}
#endif

#endif // DK_GEOMETRY_H
