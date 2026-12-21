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

float DKLegacyFloorCornerRadius(float tileSize) {
    // Exact disassembly of Dock 14.6 (0x10017333c) & 15.8 (0x1002707e0) FloorLayer:
    // round(tileSize * 0.3125) (5/16 of tileSize, continuous curve, no 18pt cap).
    float r = roundf(tileSize * 0.3125f);
    if (r < 4.0f) {
        r = 4.0f;
    }
    return r;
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

typedef struct DKRigidInterval {
    float x0;
    float x1;
    float w;
} DKRigidInterval;

static float DKCollapseWithRigids(float px, const DKRigidInterval *rigids, size_t count) {
    float collapsed = px;
    for (size_t k = 0; k < count; ++k) {
        if (px >= rigids[k].x1) {
            collapsed -= rigids[k].w;
        } else if (px > rigids[k].x0) {
            collapsed -= (px - rigids[k].x0);
        }
    }
    return collapsed;
}

static float DKWarpWithRigids(float px,
                              float collapsedFishCenter,
                              float fishSize,
                              float realScale,
                              const DKRigidInterval *rigids,
                              size_t count) {
    if (count == 0) {
        return DKWarpCoord(px, collapsedFishCenter, fishSize, realScale);
    }
    float collapsedX = DKCollapseWithRigids(px, rigids, count);
    float warped = DKWarpCoord(collapsedX, collapsedFishCenter, fishSize, realScale);
    // Re-insert exact unwarped rigid spans passed so far (0.0px seams, 0% stretching)
    for (size_t k = 0; k < count; ++k) {
        if (px >= rigids[k].x1) {
            warped += rigids[k].w;
        } else if (px > rigids[k].x0) {
            warped += (px - rigids[k].x0);
        }
    }
    return warped;
}

void DKLayoutSolve(
    const DKLayoutParams *params,
    const DKTileLayoutInput *tiles,
    size_t tileCount,
    DKTileLayoutOutput *outTiles,
    DKLayoutResult *outResult
) {
    memset(outResult, 0, sizeof(*outResult));

    bool isHorizontal = (params->orientation == DKOrientationBottom);
    float stageSpan = isHorizontal ? params->screenWidth : params->screenHeight;
    float stageOrigin = isHorizontal ? params->screenX : params->screenY;
    float stageCenter = stageOrigin + 0.5f * stageSpan;

    // 1. Compute total tile units (from 0x1000115d0..0x100011620)
    float totalUnits = 0.0f;
    for (size_t i = 0; i < tileCount; ++i) {
        totalUnits += tiles[i].scale * tiles[i].squeeze;
    }
    float paddedUnits = totalUnits + 2.0f;
    float maxSpan = stageSpan + 12.0f;

    // 2. Clamp tileSize to stageSpan and compute insets (from 0x100011638..0x100011690)
    float desired = params->desiredTileSize;
    if (desired < DK_TILE_SIZE_MIN) desired = DK_TILE_SIZE_MIN;
    if (desired > DK_TILE_SIZE_MAX) desired = DK_TILE_SIZE_MAX;

    DKFloorInsets insets = DKComputeInsetsAndTileSize(desired, params->modernGlass);
    float tileSize = insets.effectiveTileSize;
    if (paddedUnits > 0.0f && paddedUnits * tileSize > maxSpan) {
        tileSize = maxSpan / paddedUnits;
        if (tileSize < DK_TILE_SIZE_MIN) {
            tileSize = DK_TILE_SIZE_MIN;
        }
        // Re-run inset tier check with clamped tileSize (matching 0x10001168c)
        float baseTile = tileSize - 2.0f * insets.tileInset;
        if (baseTile < 12.0f) baseTile = 12.0f;
        DKFloorInsets clampedInsets = DKComputeInsetsAndTileSize(baseTile, params->modernGlass);
        insets = clampedInsets;
        insets.effectiveTileSize = tileSize;
    }

    float largeSize = params->actualLargeSize + 2.0f * insets.tileInset;
    if (largeSize < tileSize) {
        largeSize = tileSize;
    }

    // Unwarped bar span & bounds (from 0x1000116b4..0x100011708)
    float barWidth = totalUnits * tileSize;
    float barLeft = stageCenter - 0.5f * barWidth;
    float barRight = barLeft + barWidth;

    // 3. Fisheye center, fishSize, realScale, currentFish (from 0x1000119dc..0x100011b38)
    float fishCenter = stageCenter;
    if (params->cursorValid) {
        fishCenter = params->cursorPrimary;
        if (fishCenter < barLeft) fishCenter = barLeft;
        if (fishCenter > barRight) fishCenter = barRight;
    }

    float fishSize = DK_FISHEYE_RADIUS_TILES * tileSize;
    float fishNow = params->fishNow;
    if (fishNow < 0.0f) fishNow = 0.0f;
    if (fishNow > 1.0f) fishNow = 1.0f;

    float realScale = DKComputeRealScale(tileSize, largeSize, fishSize, fishNow, params->magnificationOn);
    float currentFish = (params->magnificationOn && largeSize > tileSize) ? ((largeSize - tileSize) * fishNow) : 0.0f;

    // 4. Autohide offset (from 0x100077ef4)
    float autoHideNow = params->autoHideNow;
    if (autoHideNow < 0.0f) autoHideNow = 0.0f;
    if (autoHideNow > 1.0f) autoHideNow = 1.0f;
    float autoHideOffset = DKAutoHideOffset(&insets, tileSize, autoHideNow);

    // 5. Floor rect & warped bar boundaries (from 0x100012770..0x100012a60 & ModernFloorLayer 0x1000ea27c)
    // Preserve rigid width for EVERY fixedCrossSize card (Messages pill + inline Mini Player) by collapsing
    // all rigid intervals out of the fisheye domain so NONE ever stretch on hover while keeping 0.0px seams.
    DKRigidInterval rigids[8];
    size_t rigidCount = 0;
    for (size_t i = 0; i < tileCount && rigidCount < 8; ++i) {
        if (tiles[i].fixedCrossSize) {
            float uw = tiles[i].scale * tiles[i].squeeze;
            if (uw > 0.0f) {
                double orig, end;
                if ((isHorizontal && params->isRTL) || !isHorizontal) {
                    orig = (double)barRight - (double)(tiles[i].positionUnit + uw) * (double)tileSize;
                    end  = (double)barRight - (double)tiles[i].positionUnit * (double)tileSize;
                } else {
                    orig = (double)barLeft + (double)tiles[i].positionUnit * (double)tileSize;
                    end  = (double)barLeft + (double)(tiles[i].positionUnit + uw) * (double)tileSize;
                }
                float rx0 = (float)orig;
                float rx1 = (float)end;
                rigids[rigidCount++] = (DKRigidInterval){ rx0, rx1, rx1 - rx0 };
            }
        }
    }
    // Sort ascending by x0 (tiny N <= 8 insertion sort)
    for (size_t i = 1; i < rigidCount; ++i) {
        DKRigidInterval key = rigids[i];
        size_t j = i;
        while (j > 0 && rigids[j - 1].x0 > key.x0) {
            rigids[j] = rigids[j - 1];
            --j;
        }
        rigids[j] = key;
    }
    float collapsedFishCenter = DKCollapseWithRigids(fishCenter, rigids, rigidCount);

    #define DK_WARP_RIGID(px) DKWarpWithRigids((px), collapsedFishCenter, fishSize, realScale, rigids, rigidCount)

    float warpedBarLeft = DK_WARP_RIGID(barLeft) - insets.distanceSides;
    float warpedBarRight = DK_WARP_RIGID(barRight) + insets.distanceSides;
    // Clamp floor within screen bounds with small safety margin
    float minFloorEdge = stageOrigin + DK_FLOOR_EDGE_GAP;
    float maxFloorEdge = stageOrigin + stageSpan - DK_FLOOR_EDGE_GAP;
    if (warpedBarRight - warpedBarLeft <= maxFloorEdge - minFloorEdge) {
        if (warpedBarLeft < minFloorEdge) {
            float shift = minFloorEdge - warpedBarLeft;
            warpedBarLeft += shift;
            warpedBarRight += shift;
        } else if (warpedBarRight > maxFloorEdge) {
            float shift = warpedBarRight - maxFloorEdge;
            warpedBarLeft -= shift;
            warpedBarRight -= shift;
        }
    }

    float floorThickness = insets.distanceBottom + tileSize + insets.distanceTop;
    float edgeGap = DK_FLOOR_EDGE_GAP;
    DKFloatRect floorFrame;

    if (params->orientation == DKOrientationBottom) {
        // AppKit coordinates: y increases UPWARD from screenY
        float y0 = params->screenY + edgeGap - autoHideOffset;
        float y1 = y0 + floorThickness;
        floorFrame = (DKFloatRect){ warpedBarLeft, y0, warpedBarRight, y1 };
    } else if (params->orientation == DKOrientationLeft) {
        float x0 = params->screenX + edgeGap - autoHideOffset;
        float x1 = x0 + floorThickness;
        floorFrame = (DKFloatRect){ x0, warpedBarLeft, x1, warpedBarRight };
    } else {
        // Right edge
        float x1 = params->screenX + params->screenWidth - edgeGap + autoHideOffset;
        float x0 = x1 - floorThickness;
        floorFrame = (DKFloatRect){ x0, warpedBarLeft, x1, warpedBarRight };
    }

    // 6. Per-tile warped rects & bounce lift (from 0x100011b68 + Tile.updateRect 0x100012088)
    for (size_t i = 0; i < tileCount; ++i) {
        const DKTileLayoutInput *inT = &tiles[i];
        float unitWidth = inT->scale * inT->squeeze;
        // Slot bounds in unwarped primary coords (computed in double so adjacent tile seams match bit-for-bit)
        double dx0, dx1;
        if ((isHorizontal && params->isRTL) || !isHorizontal) {
            // RTL horizontal docks and vertical docks (first item at TOP, higher AppKit Y)
            dx0 = (double)barRight - (double)(inT->positionUnit + unitWidth) * (double)tileSize;
            dx1 = (double)barRight - (double)inT->positionUnit * (double)tileSize;
        } else {
            dx0 = (double)barLeft + (double)inT->positionUnit * (double)tileSize;
            dx1 = (double)barLeft + (double)(inT->positionUnit + unitWidth) * (double)tileSize;
        }
        float x0 = (float)dx0;
        float x1 = (float)dx1;

        float wx0 = DK_WARP_RIGID(x0);
        float wx1 = DK_WARP_RIGID(x1);
        float warpedWidth = wx1 - wx0;
        if (warpedWidth < 0.0f) warpedWidth = 0.0f;

        // Cross-axis size for a normal square tile matches its warped size (scaled by unitWidth == 1),
        // while narrow separators and wide fixed-height cards (inline Mini Player) keep base tileSize height.
        float crossSize = (inT->fixedCrossSize || inT->scale < 0.99f) ? tileSize : warpedWidth;
        float lift = DKBounceLiftPoints(inT->bounceHeight, crossSize, inT->notifyBounce, autoHideNow, autoHideOffset);

        DKFloatRect tf;
        if (params->orientation == DKOrientationBottom) {
            float ty0 = params->screenY + edgeGap + insets.distanceBottom - autoHideOffset + lift;
            float ty1 = ty0 + crossSize;
            tf = (DKFloatRect){ wx0, ty0, wx1, ty1 };
        } else if (params->orientation == DKOrientationLeft) {
            float tx0 = params->screenX + edgeGap + insets.distanceBottom - autoHideOffset + lift;
            float tx1 = tx0 + crossSize;
            tf = (DKFloatRect){ tx0, wx0, tx1, wx1 };
        } else {
            float tx1 = params->screenX + params->screenWidth - edgeGap - insets.distanceBottom + autoHideOffset - lift;
            float tx0 = tx1 - crossSize;
            tf = (DKFloatRect){ tx0, wx0, tx1, wx1 };
        }

        if (outTiles) {
            outTiles[i].frame = tf;
            outTiles[i].visualSize = warpedWidth;
            outTiles[i].tileInset = insets.tileInset;
        }
    }
    #undef DK_WARP_RIGID

    // Compute generous transparent host window frame enclosing max magnification + bounce + tooltips
    float maxBounceExtra = 6.0f + 0.2f * (largeSize - 8.0f) + largeSize + 40.0f;
    float maxCross = edgeGap + insets.distanceBottom + largeSize + insets.distanceTop + maxBounceExtra;
    float maxHalfExtra = realScale + insets.distanceSides + largeSize + 48.0f;
    DKFloatRect winFrame;
    if (params->orientation == DKOrientationBottom) {
        float wLeft = barLeft - maxHalfExtra;
        float wRight = barRight + maxHalfExtra;
        if (wLeft < params->screenX) wLeft = params->screenX;
        if (wRight > params->screenX + params->screenWidth) wRight = params->screenX + params->screenWidth;
        winFrame = (DKFloatRect){ wLeft, params->screenY, wRight, params->screenY + maxCross };
    } else if (params->orientation == DKOrientationLeft) {
        float wBot = barLeft - maxHalfExtra;
        float wTop = barRight + maxHalfExtra;
        if (wBot < params->screenY) wBot = params->screenY;
        if (wTop > params->screenY + params->screenHeight) wTop = params->screenY + params->screenHeight;
        winFrame = (DKFloatRect){ params->screenX, wBot, params->screenX + maxCross, wTop };
    } else {
        float wBot = barLeft - maxHalfExtra;
        float wTop = barRight + maxHalfExtra;
        if (wBot < params->screenY) wBot = params->screenY;
        if (wTop > params->screenY + params->screenHeight) wTop = params->screenY + params->screenHeight;
        float rx = params->screenX + params->screenWidth;
        winFrame = (DKFloatRect){ rx - maxCross, wBot, rx, wTop };
    }

    outResult->insets = insets;
    outResult->tileSize = tileSize;
    outResult->largeSize = largeSize;
    outResult->fishSize = fishSize;
    outResult->fishCenter = fishCenter;
    outResult->realScale = realScale;
    outResult->currentFish = currentFish;
    outResult->barWidth = barWidth;
    outResult->barLeft = barLeft;
    outResult->barRight = barRight;
    outResult->autoHideOffset = autoHideOffset;
    // Exact 0x1000ea2b4 (macOS 26+ ModernFloorLayer) vs 0x10017333c/0x1002707e0 (macOS 14/15 FloorLayer)
    float baseForRadius = tileSize - 2.0f * insets.tileInset;
    float floorR = params->modernGlass
        ? DKModernFloorCornerRadius(baseForRadius)
        : DKLegacyFloorCornerRadius(tileSize);
    float maxFloorR = 0.5f * floorThickness;
    if (floorR > maxFloorR) {
        floorR = maxFloorR;
    }
    outResult->floorCornerRadius = floorR;
    outResult->floorFrame = floorFrame;
    outResult->windowFrame = winFrame;
}

float DKBounceEvaluateLaunch(double elapsedMs, float halfPeriodMs) {
    // Exact disassembly of -[Tile updateBouncing] @ 0x10002dbc0..0x10002dc0c
    if (elapsedMs < 0.0 || halfPeriodMs <= 0.0f) {
        return 0.0f;
    }
    double period = 2.0 * (double)halfPeriodMs;
    double rem = fmod(elapsedMs + (double)halfPeriodMs, period);
    float t = (float)rem;
    float x = (t > halfPeriodMs) ? (2.0f * halfPeriodMs - t) : t;
    float h = 1.0f - (x * x) / (halfPeriodMs * halfPeriodMs);
    return (h < 0.0f) ? 0.0f : h;
}

float DKBounceEvaluateAttention(double elapsedMs, double cyclePeriodMs, bool *outInRest) {
    // Exact disassembly of -[Tile updateBouncing] @ 0x10002dc3c..0x10002dda8
    // 3 damped parabolic bounces:
    //   1: 500ms @ amplitude 1.0
    //   2: 326ms @ amplitude 0.5
    //   3: 212ms @ amplitude 0.25
    // followed by rest until cyclePeriodMs (default ~2000ms)
    if (outInRest) *outInRest = false;
    if (elapsedMs < 0.0) {
        return 0.0f;
    }
    double period = (cyclePeriodMs >= 1038.0) ? cyclePeriodMs : 2000.0;
    float s = (float)fmod(elapsedMs, period);

    float dur = 0.0f;
    double amp = 0.0;
    if (s <= 500.0f) {
        dur = 500.0f;
        amp = 1.0;
    } else if ((s -= 500.0f) <= 326.0f) {
        dur = 326.0f;
        amp = 0.5;
    } else if ((s -= 326.0f) <= 212.0f) {
        dur = 212.0f;
        amp = 0.25;
    } else {
        if (outInRest) *outInRest = true;
        return 0.0f;
    }

    float halfDur = 0.5f * dur;
    float shifted = fmodf(s + halfDur, dur);
    float x = (shifted > halfDur) ? (dur - shifted) : shifted;
    double h = (1.0 - ((double)x * (double)x) / ((double)halfDur * (double)halfDur)) * amp;
    return (h < 0.0) ? 0.0f : (float)h;
}

float DKBounceLiftPoints(float bounceHeight, float tileSize, bool notifyBounce, float autoHideNow, float autoHideOffset) {
    // Exact disassembly of -[Tile updateRect] @ 0x100012138..0x1000122c0
    if (bounceHeight <= 0.0f) {
        return 0.0f;
    }
    if (!notifyBounce) {
        float amp = 6.0f + 0.2f * (tileSize - 8.0f);
        return bounceHeight * (amp * (1.0f - autoHideNow));
    } else {
        float amp = 1.0f + tileSize;
        return bounceHeight * (autoHideOffset + amp * (1.0f - autoHideNow));
    }
}

DKIndicatorTier DKIndicatorTierForSize(float tileSize) {
    // Exact disassembly of -[DOCKIndicatorLayer updateIndicatorForSize:] @ 0x10000ab48
    return (tileSize >= DK_INDICATOR_SIZE_THRESHOLD) ? DKIndicatorTierNormal : DKIndicatorTierCompact;
}

float DKProgressFillWidth(float progress, float trackWidth, float trackHeight, bool *outVisible) {
    // Exact disassembly of -[DOCKProgressLayer layoutSublayers] @ 0x100048c7c..0x100048dbc
    if (progress == -2.0f) {
        progress = 0.0f;
    }
    if (progress > 1.0f) {
        progress = 1.0f;
    }
    if (progress < 0.0f) {
        progress = 0.0f;
    }
    double w = ceil((double)trackWidth * (double)progress);
    if (w < 1.0) {
        if (outVisible) *outVisible = false;
        return 0.0f;
    }
    if (outVisible) *outVisible = true;
    double minCapsule = (double)trackHeight - 1.0;
    if (w < minCapsule) {
        w = minCapsule;
    }
    if (w > (double)trackWidth) {
        w = (double)trackWidth;
    }
    return (float)w;
}

size_t DKStackFanComputeLayout(
    size_t itemCount,
    double availableHeight,
    double iconSize,
    double itemSpacing,
    bool curveRight,
    DKFanItemLayout *outItems,
    size_t maxOutItems
) {
    // Exact disassembly of -[DOCKStackFanLayer layout] @ 0x100072230..0x10007232c
    // Circular arc radius R = 3000.0 pt (R^2 = 9,000,000)
    // dx(y) = 3000 - floor(sqrt(9,000,000 - y^2))
    // angle(y) = -atan(y / (3000 - dx))
    if (itemCount == 0 || iconSize <= 0.0 || availableHeight <= iconSize) {
        return 0;
    }
    double step = iconSize + itemSpacing;
    size_t maxByHeight = (size_t)floor((availableHeight - 20.0) / step);
    if (maxByHeight < 1) maxByHeight = 1;
    if (maxByHeight > 10) maxByHeight = 10; // Apple Fan caps around ~10 items + "Open in Finder"

    size_t count = itemCount;
    if (count > maxByHeight) count = maxByHeight;
    if (count > maxOutItems) count = maxOutItems;

    const double R = DK_FAN_ARC_RADIUS;
    const double R2 = R * R;

    for (size_t i = 0; i < count; ++i) {
        double y = (double)i * step + 0.5 * iconSize;
        double under = R2 - y * y;
        if (under < 0.0) under = 0.0;
        double dx = R - floor(sqrt(under));
        double angle = -atan(y / (R - dx));

        outItems[i].centerX = curveRight ? dx : -dx;
        outItems[i].centerY = y;
        outItems[i].angleRad = curveRight ? angle : -angle;
        outItems[i].iconSize = iconSize;
    }
    return count;
}

DKGridLayoutMetrics DKStackGridComputeLayout(
    size_t itemCount,
    double stageWidth,
    double stageHeight,
    int preferredSizeStep
) {
    // Exact disassembly of -[DOCKStackGridLayer _sizeForStage:] @ 0x10001b4d4..0x10001b6f4
    DKGridLayoutMetrics m;
    memset(&m, 0, sizeof(m));
    if (itemCount == 0 || stageWidth <= 0.0 || stageHeight <= 0.0) {
        return m;
    }

    double pref = (preferredSizeStep == -1)
        ? DK_GRID_DEFAULT_ICON_SIZE
        : (DK_GRID_MIN_ICON_SIZE + (double)(preferredSizeStep * 16));
    if (pref < DK_GRID_MIN_ICON_SIZE) pref = DK_GRID_MIN_ICON_SIZE;
    if (pref > DK_GRID_MAX_ICON_SIZE) pref = DK_GRID_MAX_ICON_SIZE;

    double cell = pref + DK_GRID_CELL_PADDING;
    int maxCells = (int)floor((stageWidth / cell) * (stageHeight / cell));
    if (maxCells < 1) maxCells = 1;

    int visible = ((int)itemCount > maxCells) ? maxCells : (int)itemCount;
    int cols = (int)ceil(sqrt((double)visible));
    if (cols < 1) cols = 1;
    int rows = (int)ceil((double)visible / (double)cols);
    int rem = visible % cols;
    if (rem != 0 && rem < rows) {
        cols += 1;
        rows = (int)ceil((double)visible / (double)cols);
    }

    int fitCell = (int)floor(stageWidth / (double)cols);
    if ((double)(rows * fitCell) > stageHeight) {
        fitCell = (int)floor(stageHeight / (double)rows);
    }
    double maxAllowedCell = cell;
    double chosenCell = (double)fitCell;
    if (chosenCell > maxAllowedCell) chosenCell = maxAllowedCell;
    if (chosenCell < 72.0) chosenCell = 72.0;

    m.columns = cols;
    m.rows = rows;
    m.cellSize = floor(chosenCell);
    m.iconSize = m.cellSize - DK_GRID_CELL_PADDING;
    if (m.iconSize < 32.0) m.iconSize = 32.0;
    m.gridWidth = m.columns * m.cellSize;
    m.gridHeight = m.rows * m.cellSize;
    m.scrollable = ((int)itemCount > cols * rows);
    return m;
}
