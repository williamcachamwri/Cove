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
