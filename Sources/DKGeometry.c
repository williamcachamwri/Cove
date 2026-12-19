#include "DKGeometry.h"
#include <math.h>
#include <string.h>

DKFloorInsets DKComputeInsetsAndTileSize(float desiredTileSize, bool modernGlass) {
    // Exact disassembly of 0x100078598..0x100078778
    DKFloorInsets r;
    float inset, distBottom, sidesBase, topBase;

    if (modernGlass) {
        if (desiredTileSize > 127.0f) {
            inset = 3.0f;
            distBottom = 10.0f;
            sidesBase = 12.0f;
            topBase = 12.0f;
        } else if (desiredTileSize > 47.0f) {
            inset = 2.0f;
            distBottom = 10.0f;
            sidesBase = 10.0f;
            topBase = 10.0f;
        } else {
            inset = 1.0f;
            distBottom = 7.0f;
            topBase = 7.0f;
            sidesBase = (desiredTileSize > 31.0f) ? 4.0f : 7.0f;
        }
    } else {
        if (desiredTileSize > 127.0f) {
            inset = 3.0f;
            distBottom = 10.0f;
            sidesBase = 6.0f;
            topBase = 6.0f;
        } else if (desiredTileSize > 47.0f) {
            inset = 2.0f;
            distBottom = 10.0f;
            sidesBase = 5.0f;
            topBase = 5.0f;
        } else if (desiredTileSize > 31.0f) {
            inset = 1.0f;
            distBottom = 7.0f;
            sidesBase = 4.0f;
            topBase = 4.0f;
        } else {
            inset = 1.0f;
            distBottom = 7.0f;
            sidesBase = (desiredTileSize > 23.0f) ? 4.0f : 3.0f;
            topBase = sidesBase;
        }
    }

    r.tileInset = inset;
    r.distanceBottom = distBottom;
    r.distanceSides = sidesBase - inset;
    r.distanceTop = topBase - 2.0f * inset;
    r.effectiveTileSize = desiredTileSize + 2.0f * inset;
    return r;
}

float DKModernFloorCornerRadius(float tileSize) {
    // Exact disassembly of -[_TtC8DockCore16ModernFloorLayer ...] @ 0x1000ea2b4..0x1000ea310
    if (tileSize > 127.0f) {
        return 48.0f;
    } else if (tileSize > 63.0f) {
        return 28.0f;
    } else if (tileSize > 47.0f) {
        return 22.0f;
    } else if (tileSize > 31.0f) {
        return 15.0f;
    }
    return 12.0f;
}

double DKFisheyeDurationMs(float targetTileSize, float tileSize, float currentFish, bool dragging) {
    // Exact disassembly of 0x10005bf08..0x10005bf9c
    if (dragging) {
        return (double)DK_MOVE_SPEED_MS;
    }
    double delta = fabs((double)targetTileSize - (double)(tileSize + currentFish));
    return floor(log(1.0 + 0.5 * delta) * (double)DK_FISH_SPEED_MS + 1.0);
}

double DKAutoHideDurationMs(float currentOffset, float targetOffset, float autoHideSpeed) {
    // Exact disassembly of -[DockBar startAutoShow] (0x10005c0f8) & -[DockBar startAutoHide] (0x10005c364)
    double delta = fabs((double)currentOffset - (double)targetOffset);
    double speed = (autoHideSpeed > 0.0f) ? (double)autoHideSpeed : 60.0;
    return floor(log(1.0 + 0.5 * delta) + 1.0) * speed;
}

float DKAutoHideOffset(const DKFloorInsets *insets, float tileSize, float autoHideNow) {
    // Exact disassembly of 0x100077ef4..0x100077f64
    double total = (double)insets->distanceTop + (double)tileSize + (double)insets->distanceBottom + 10.0;
    return (float)(total * (double)autoHideNow);
}

float DKComputeRealScale(float tileSize, float largeSize, float fishSize, float fishNow, bool magnificationOn) {
    // Exact disassembly of 0x100011a08..0x100011ad0
    if (!magnificationOn || largeSize <= tileSize || fishSize <= 0.0f || fishNow <= 0.0f) {
        return 0.0f;
    }
    double halfDelta = 0.5 * (double)(largeSize - tileSize);
    double arg = (0.5 * (double)tileSize * M_PI) / (2.0 * (double)fishSize);
    double denom = sin(arg);
    if (fabs(denom) < 1e-9) {
        return 0.0f;
    }
    return (float)((halfDelta / denom) * (double)fishNow);
}

float DKWarpCoord(float x, float fishCenter, float fishSize, float realScale) {
    // Exact disassembly of 0x100011c2c..0x100011ca4
    if (realScale == 0.0f || fishSize <= 0.0f) {
        return x;
    }
    float d = x - fishCenter;
    if (d <= -fishSize) {
        return x - realScale;
    }
    if (d >= fishSize) {
        return x + realScale;
    }
    float angle = (d * (float)M_PI) / (2.0f * fishSize);
    return x + realScale * sinf(angle);
}

float DKUnwarpCoord(float warpedX, float fishCenter, float fishSize, float realScale) {
    if (realScale == 0.0f || fishSize <= 0.0f) {
        return warpedX;
    }
    float lo = warpedX - realScale - 1.0f;
    float hi = warpedX + realScale + 1.0f;
    for (int i = 0; i < 24; ++i) {
        float mid = 0.5f * (lo + hi);
        float w = DKWarpCoord(mid, fishCenter, fishSize, realScale);
        if (w < warpedX) {
            lo = mid;
        } else {
            hi = mid;
        }
    }
    return 0.5f * (lo + hi);
}
